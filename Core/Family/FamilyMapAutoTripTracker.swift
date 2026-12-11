import CoreLocation
import CoreMotion
import Foundation

/// Auto trip segment from real movement (no mandatory Start button).
/// Starts when speed stays high; ends after sustained stop (dwell), not a few GPS hits.
/// In-transit dwell survives traffic lights; at-place (quiet zone) closes sooner at home.
///
/// Phase B: pre-trip buffer + earlier GPS + denser samples + short-gap stitch
/// so distance is not cut at the start of a drive.
@MainActor
enum FamilyMapAutoTripTracker {
    /// Slightly lower than before so departure-watch GPS can open the trip sooner.
    private static let movingSpeedKmh: Double = 15
    private static let stopSpeedKmh: Double = 6
    private static let movingHitsToStartDefault = 2
    /// Owner choice: ~3 min stop in transit (lights / gas) before ending the trip.
    private static let stopDwellInTransitSeconds: TimeInterval = 180
    /// Faster close when parked in quiet zone (home / school privacy bubble).
    private static let stopDwellAtPlaceSeconds: TimeInterval = 75
    /// Align with track-store dedupe (~25 m) — was 40 m (lost mid-trip meters).
    private static let minSampleGapMeters: CLLocationDistance = 25
    /// P0.4 RCA: SLC/cell fixes are often ±100–500 m; still reject ±kilometre coarse.
    private static let maxSampleAccuracyMeters: CLLocationAccuracy = 150
    /// During an open trip, accept slightly coarser fixes so gaps don’t erase km.
    private static let maxActiveTripAccuracyMeters: CLLocationAccuracy = 200
    /// iOS pauses updates on parking → no «slow» fixes ever arrive; close the trip at its last real fix.
    /// Aligned with ~3 min dwell so background silence does not stretch push to 20–60 min.
    static let staleTripGapSeconds: TimeInterval = 210
    /// Reopen previous trip if we move again soon after a false/early close.
    private static let stitchWindowSeconds: TimeInterval = 12 * 60
    private static let stitchMaxGapMeters: CLLocationDistance = 500
    private static let stitchAnchorKey = "trip_auto_stitch_anchor_v1"
    private static let maxPreTripPoints = 40

    private static var movingHits = 0
    private static var stoppedSince: Date?
    private static var lastSample: CLLocation?
    private static var preTripBuffer: [CLLocation] = []

    private struct StitchAnchor: Codable {
        var tripId: String
        var endedAt: Date
        var lat: Double
        var lon: Double
    }

    static func note(location: CLLocation) {
        let auth = LocationManager.shared.authorizationStatus
        closeStaleTripIfNeeded(now: location.timestamp)

        let accuracyCap = DrivingTripTrackStore.activeTripId == nil
            ? maxSampleAccuracyMeters
            : maxActiveTripAccuracyMeters
        if location.horizontalAccuracy < 0 || location.horizontalAccuracy > accuracyCap {
            print(
                "TRIP_AUTO drop accuracy=±\(Int(location.horizontalAccuracy))m " +
                "auth=\(auth.rawValue) active=\(DrivingTripTrackStore.activeTripId ?? "nil")"
            )
            return
        }
        guard FamilyMapQuietZoneStore.allowsFamilyShare(location) else {
            // At-place: quiet zone. End trip after shorter dwell when parked inside.
            if DrivingTripTrackStore.activeTripId == nil,
               location.speed >= 0, location.speed * 3.6 <= stopSpeedKmh {
                LocationManager.shared.armTripDepartureIfNeeded(at: location)
            }
            if let tripId = DrivingTripTrackStore.activeTripId,
               location.speed >= 0, location.speed * 3.6 <= stopSpeedKmh {
                movingHits = 0
                noteStopped(at: location.timestamp)
                if dwellReached(atPlace: true, now: location.timestamp) {
                    let stopAt = stoppedSince ?? location.timestamp
                    print(
                        "TRIP_TIMING stop_at=\(iso(stopAt)) finalize_at=\(iso(location.timestamp)) " +
                        "reason=dwell_at_place dwell=\(Int(dwellSeconds(now: location.timestamp)))s id=\(tripId)"
                    )
                    finalize(tripId: tripId)
                }
            } else {
                clearStopped()
            }
            print("TRIP_AUTO quiet-zone pause active=\(DrivingTripTrackStore.activeTripId ?? "nil")")
            TripPhoneHandlingMonitor.note(location: location)
            return
        }

        // GPS often reports speed=0/-1 while moving (SLC / cell). Prefer instrumented speed when
        // valid; otherwise derive from displacement. Cap teleports (SLC jumps) so they never
        // open a fake trip.
        let speedKmh: Double
        if location.speed >= 0, location.speed * 3.6 >= 1 {
            speedKmh = location.speed * 3.6
        } else if let last = lastSample {
            let dt = location.timestamp.timeIntervalSince(last.timestamp)
            guard dt > 0.8 else { return }
            let derived = (location.distance(from: last) / dt) * 3.6
            if derived > 160 {
                print("TRIP_AUTO drop teleport speed=\(Int(derived)) dt=\(Int(dt))s")
                lastSample = location
                return
            }
            speedKmh = derived
        } else {
            lastSample = location
            bufferPreTrip(location)
            return
        }

        if speedKmh >= movingSpeedKmh {
            movingHits += 1
            clearStopped()
            bufferPreTrip(location)
            let hitsNeeded = LocationManager.shared.isDepartureWatchRunning
                ? 1
                : movingHitsToStartDefault
            if DrivingTripTrackStore.activeTripId == nil, movingHits >= hitsNeeded {
                startTrip(at: location, speedKmh: speedKmh, auth: auth)
            } else if let tripId = DrivingTripTrackStore.activeTripId {
                // App relaunched mid-trip (region/SLC wake) → GPS mode is not on yet.
                LocationManager.shared.ensureTripTracking()
                maybeAppend(tripId: tripId, location: location)
            }
        } else if speedKmh <= stopSpeedKmh {
            movingHits = 0
            noteStopped(at: location.timestamp)
            if DrivingTripTrackStore.activeTripId == nil {
                LocationManager.shared.armTripDepartureIfNeeded(at: location)
                // Still buffer while departure watch is warm (leaving parking).
                if LocationManager.shared.isDepartureWatchRunning {
                    bufferPreTrip(location)
                }
            }
            if let tripId = DrivingTripTrackStore.activeTripId,
               dwellReached(atPlace: false, now: location.timestamp) {
                let stopAt = stoppedSince ?? location.timestamp
                print(
                    "TRIP_TIMING stop_at=\(iso(stopAt)) finalize_at=\(iso(location.timestamp)) " +
                    "reason=dwell_in_transit dwell=\(Int(dwellSeconds(now: location.timestamp)))s id=\(tripId)"
                )
                DrivingTripTrackStore.append(tripId: tripId, location: location)
                finalize(tripId: tripId)
            }
        } else {
            movingHits = 0
            clearStopped()
            if DrivingTripTrackStore.activeTripId == nil {
                bufferPreTrip(location)
            }
            if let tripId = DrivingTripTrackStore.activeTripId {
                maybeAppend(tripId: tripId, location: location)
            }
        }

        lastSample = location
        if DrivingTripTrackStore.activeTripId != nil {
            TripPhoneHandlingMonitor.note(location: location)
        }
    }

    // MARK: - Start / stitch / pre-buffer

    private static func startTrip(at location: CLLocation, speedKmh: Double, auth: CLAuthorizationStatus) {
        let member = FamilyDrivingTripLedger.currentDeviceMember()
        if tryStitch(at: location, member: member, speedKmh: speedKmh, auth: auth) {
            return
        }

        let tripId = "auto_\(Int(Date().timeIntervalSince1970))"
        var seed = preTripBuffer
        seed.append(location)
        preTripBuffer.removeAll(keepingCapacity: true)
        DrivingTripTrackStore.begin(tripId: tripId, locations: seed)
        FamilyDrivingTripLedger.beginMeta(
            tripId: tripId,
            memberId: member.id,
            memberName: member.name
        )
        LocationManager.shared.boostAccuracyForActiveTrip()
        TripPhoneHandlingMonitor.begin(tripId: tripId)
        let pts = DrivingTripTrackStore.load(tripId: tripId).count
        print(
            "TRIP_AUTO start id=\(tripId) member=\(member.id)/\(member.name) " +
            "speed=\(Int(speedKmh)) auth=\(auth.rawValue) seed_points=\(pts) " +
            "pretrip=\(seed.count)"
        )
    }

    /// If the last trip ended minutes ago and we are still near its end — reopen it.
    @discardableResult
    private static func tryStitch(
        at location: CLLocation,
        member: (id: String, name: String),
        speedKmh: Double,
        auth: CLAuthorizationStatus
    ) -> Bool {
        guard let anchor = loadStitchAnchor() else { return false }
        let age = location.timestamp.timeIntervalSince(anchor.endedAt)
        guard age >= 0, age <= stitchWindowSeconds else {
            clearStitchAnchor()
            return false
        }
        let end = CLLocation(latitude: anchor.lat, longitude: anchor.lon)
        let gap = location.distance(from: end)
        guard gap <= stitchMaxGapMeters else {
            print("TRIP_AUTO stitch skip gap=\(Int(gap))m > \(Int(stitchMaxGapMeters))m")
            clearStitchAnchor()
            return false
        }
        let existingPoints = DrivingTripTrackStore.load(tripId: anchor.tripId)
        guard existingPoints.count >= 2 else {
            clearStitchAnchor()
            return false
        }

        let startedAt = FamilyDrivingTripLedger.report(id: anchor.tripId)?.startTime
            ?? FamilyDrivingTripLedger.loadMeta(tripId: anchor.tripId)?.startedAt
            ?? existingPoints.first?.t
            ?? anchor.endedAt.addingTimeInterval(-age)
        // Drop prior finalize from ledger; points stay; re-finalize later as one trip.
        FamilyDrivingTripLedger.removeReportKeepingTrack(id: anchor.tripId)
        DrivingTripTrackStore.reactivate(tripId: anchor.tripId)
        FamilyDrivingTripLedger.beginMeta(
            tripId: anchor.tripId,
            memberId: member.id,
            memberName: member.name,
            at: startedAt
        )
        DrivingTripTrackStore.append(tripId: anchor.tripId, location: location)
        for buffered in preTripBuffer {
            DrivingTripTrackStore.append(tripId: anchor.tripId, location: buffered)
        }
        preTripBuffer.removeAll(keepingCapacity: true)
        LocationManager.shared.boostAccuracyForActiveTrip()
        TripPhoneHandlingMonitor.begin(tripId: anchor.tripId)
        clearStitchAnchor()
        print(
            "TRIP_AUTO stitch reopen id=\(anchor.tripId) gap=\(Int(gap))m " +
            "age=\(Int(age))s speed=\(Int(speedKmh)) auth=\(auth.rawValue) " +
            "points=\(DrivingTripTrackStore.load(tripId: anchor.tripId).count)"
        )
        return true
    }

    private static func bufferPreTrip(_ location: CLLocation) {
        guard DrivingTripTrackStore.activeTripId == nil else { return }
        if let last = preTripBuffer.last, location.distance(from: last) < 15 {
            preTripBuffer[preTripBuffer.count - 1] = location
            return
        }
        preTripBuffer.append(location)
        if preTripBuffer.count > maxPreTripPoints {
            preTripBuffer.removeFirst(preTripBuffer.count - maxPreTripPoints)
        }
    }

    private static func noteStopped(at date: Date) {
        if stoppedSince == nil {
            stoppedSince = date
        }
    }

    private static func clearStopped() {
        stoppedSince = nil
    }

    private static func dwellSeconds(now: Date) -> TimeInterval {
        guard let since = stoppedSince else { return 0 }
        return now.timeIntervalSince(since)
    }

    private static func dwellReached(atPlace: Bool, now: Date) -> Bool {
        let need = atPlace ? stopDwellAtPlaceSeconds : stopDwellInTransitSeconds
        return dwellSeconds(now: now) >= need
    }

    private static func finalize(tripId: String) {
        let points = DrivingTripTrackStore.load(tripId: tripId)
        let parked = points.last.map {
            CLLocation(latitude: $0.latitude, longitude: $0.longitude)
        }
        let metrics = DrivingTripAnalyzer.analyze(points: points)
        print(
            "TRIP_AUTO finalize id=\(tripId) points=\(points.count) " +
            "km≈\(String(format: "%.2f", metrics.distanceKm)) " +
            "vmax≈\(Int(metrics.maxSpeedKmh))"
        )
        let saved = FamilyDrivingTripLedger.finalizeActiveTrip(tripId: tripId, end: nil)
        // Only stitch real saved trips (not noise dropped under min km/duration).
        if saved != nil, let parked {
            saveStitchAnchor(
                StitchAnchor(
                    tripId: tripId,
                    endedAt: points.last?.t ?? Date(),
                    lat: parked.coordinate.latitude,
                    lon: parked.coordinate.longitude
                )
            )
        } else {
            clearStitchAnchor()
        }
        LocationManager.shared.endTripTracking(parkedAt: parked)
        movingHits = 0
        clearStopped()
        preTripBuffer.removeAll(keepingCapacity: true)
    }

    private static func closeStaleTripIfNeeded(now: Date) {
        guard let tripId = DrivingTripTrackStore.activeTripId,
              let lastFix = DrivingTripTrackStore.load(tripId: tripId).last?.t,
              now.timeIntervalSince(lastFix) > staleTripGapSeconds else { return }
        let gap = Int(now.timeIntervalSince(lastFix))
        print(
            "TRIP_TIMING stop_at=\(iso(lastFix)) finalize_at=\(iso(now)) " +
            "reason=stale gap=\(gap)s id=\(tripId)"
        )
        finalize(tripId: tripId)
        lastSample = nil
    }

    /// Foreground / SLC / BG wake — close stale trip without waiting for a new GPS sample.
    @MainActor
    static func closeStaleTripsOnWake(now: Date = Date()) {
        closeStaleTripIfNeeded(now: now)
    }

    /// Confirmed home/school arrival — end open trip promptly (engine already off).
    @MainActor
    static func finalizeOnPlaceArrivalIfNeeded() {
        guard let tripId = DrivingTripTrackStore.activeTripId else { return }
        let points = DrivingTripTrackStore.load(tripId: tripId)
        let lastT = points.last?.t ?? Date()
        print(
            "TRIP_TIMING stop_at=\(iso(lastT)) finalize_at=\(iso(Date())) " +
            "reason=place_arrival id=\(tripId)"
        )
        finalize(tripId: tripId)
        lastSample = nil
    }

    private static func iso(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    private static func maybeAppend(tripId: String, location: CLLocation) {
        if let last = lastSample, location.distance(from: last) < minSampleGapMeters {
            return
        }
        DrivingTripTrackStore.append(tripId: tripId, location: location)
        let n = DrivingTripTrackStore.load(tripId: tripId).count
        if n == 2 || n % 10 == 0 {
            let km = DrivingTripAnalyzer.analyze(points: DrivingTripTrackStore.load(tripId: tripId)).distanceKm
            print("TRIP_AUTO append id=\(tripId) points=\(n) km≈\(String(format: "%.2f", km))")
        }
    }

    // MARK: - Stitch persistence

    private static func saveStitchAnchor(_ anchor: StitchAnchor) {
        if let data = try? JSONEncoder().encode(anchor) {
            UserDefaults.standard.set(data, forKey: stitchAnchorKey)
        }
    }

    private static func loadStitchAnchor() -> StitchAnchor? {
        guard let data = UserDefaults.standard.data(forKey: stitchAnchorKey),
              let anchor = try? JSONDecoder().decode(StitchAnchor.self, from: data) else {
            return nil
        }
        return anchor
    }

    private static func clearStitchAnchor() {
        UserDefaults.standard.removeObject(forKey: stitchAnchorKey)
    }
}

/// One map dot per stretch faster than 90 km/h. Not a road-sign limit.
enum TripSpeedMarks {
    static let thresholdKmh = 90.0

    struct Hit {
        let coordinate: CLLocationCoordinate2D
        let at: Date
        let kmh: Double
    }

    static func hits(in points: [DrivingRoutePoint]) -> [Hit] {
        var stretch: [Hit] = []
        var out: [Hit] = []
        func flush() {
            defer { stretch.removeAll() }
            guard stretch.count >= 2, let peak = stretch.max(by: { $0.kmh < $1.kmh }) else { return }
            out.append(peak)
        }
        for point in points {
            guard let v = point.v, v >= 0, let t = point.t else { continue }
            let kmh = v * 3.6
            if kmh >= thresholdKmh {
                stretch.append(Hit(coordinate: point.coordinate, at: t, kmh: kmh))
            } else {
                flush()
            }
        }
        flush()
        return out
    }

    static func violations(in points: [DrivingRoutePoint]) -> [DrivingViolation] {
        hits(in: points).map { hit in
            DrivingViolation(
                type: .speedExceeded,
                timestamp: hit.at,
                description: "",
                severity: hit.kmh >= 120 ? .high : .medium
            )
        }
    }
}

/// Counts a phone picked up and moved during a moving trip. Does not see the open app.
enum TripPhoneHandlingMonitor {
    private struct Stored: Codable {
        let t: TimeInterval
        let lat: Double
        let lon: Double
    }

    private static let manager = CMMotionManager()
    private static let motionQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.name = "aladdin.trip.phone"
        return queue
    }()
    private static let lock = NSLock()
    private static let storeKey = "trip_phone_handled_v1"
    private static var tripId: String?
    private static var speedKmh: Double = 0
    private static var coordinate = CLLocationCoordinate2D()
    private static var hasCoordinate = false
    private static var handlingSince: Date?
    private static var lastMark: Date?
    private static var pending: [String: [Stored]] = [:]
    private static var didLoad = false

    static func begin(tripId: String) {
        lock.lock()
        self.tripId = tripId
        handlingSince = nil
        lock.unlock()
        startMotion()
    }

    static func note(location: CLLocation) {
        let kmh = location.speed >= 0 ? location.speed * 3.6 : 0
        lock.lock()
        speedKmh = kmh
        coordinate = location.coordinate
        hasCoordinate = true
        if tripId == nil {
            tripId = DrivingTripTrackStore.activeTripId
        }
        let shouldRun = tripId != nil
        lock.unlock()
        if shouldRun { startMotion() }
    }

    static func consume(tripId: String) -> [DrivingViolation] {
        stopMotion()
        lock.lock()
        loadIfNeeded()
        let rows = pending.removeValue(forKey: tripId) ?? []
        if self.tripId == tripId { self.tripId = nil }
        persist()
        lock.unlock()
        return rows.map { row in
            DrivingViolation(
                type: .phoneHandled,
                timestamp: Date(timeIntervalSince1970: row.t),
                description: "",
                severity: .medium
            )
        }
    }

    static func discard(tripId: String) {
        _ = consume(tripId: tripId)
    }

    private static func startMotion() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 0.2
        manager.startDeviceMotionUpdates(to: motionQueue) { motion, _ in
            guard let motion else { return }
            let accel = motion.userAcceleration
            let magnitude = sqrt(accel.x * accel.x + accel.y * accel.y + accel.z * accel.z)
            let spin = motion.rotationRate
            let rotation = sqrt(spin.x * spin.x + spin.y * spin.y + spin.z * spin.z)
            let now = Date()
            lock.lock()
            defer { lock.unlock() }
            guard let id = tripId, hasCoordinate, speedKmh >= 15 else {
                handlingSince = nil
                return
            }
            let inHand = magnitude >= 0.35 && rotation >= 1
            if !inHand {
                handlingSince = nil
                return
            }
            if handlingSince == nil { handlingSince = now }
            guard let since = handlingSince, now.timeIntervalSince(since) >= 1.5 else { return }
            if let lastMark, now.timeIntervalSince(lastMark) < 60 { return }
            lastMark = now
            handlingSince = nil
            loadIfNeeded()
            pending[id, default: []].append(
                Stored(t: now.timeIntervalSince1970, lat: coordinate.latitude, lon: coordinate.longitude)
            )
            persist()
        }
    }

    private static func stopMotion() {
        if manager.isDeviceMotionActive {
            manager.stopDeviceMotionUpdates()
        }
        lock.lock()
        handlingSince = nil
        lock.unlock()
    }

    private static func loadIfNeeded() {
        guard !didLoad else { return }
        didLoad = true
        guard let data = UserDefaults.standard.data(forKey: storeKey),
              let decoded = try? JSONDecoder().decode([String: [Stored]].self, from: data) else { return }
        pending = decoded
    }

    private static func persist() {
        guard let data = try? JSONEncoder().encode(pending) else { return }
        UserDefaults.standard.set(data, forKey: storeKey)
    }
}

import CoreLocation
import Foundation

/// GPS track for a trip segment (auto from movement or optional record).
/// Samples are real CLLocations — never invent mid-points. Not an all-day trail at rest.
enum DrivingTripTrackStore {
    private static let activeKey = "driving_trip_track_active_id_v1"
    private static let pointsPrefix = "driving_trip_track_points_v1_"
    private static let maxPoints = 400

    static var activeTripId: String? {
        get {
            let v = UserDefaults.standard.string(forKey: activeKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return v.isEmpty ? nil : v
        }
        set {
            if let newValue, !newValue.isEmpty {
                UserDefaults.standard.set(newValue, forKey: activeKey)
            } else {
                UserDefaults.standard.removeObject(forKey: activeKey)
            }
        }
    }

    static func begin(tripId: String, start: CLLocationCoordinate2D) {
        activeTripId = tripId
        replace(tripId: tripId, points: [
            DrivingRoutePoint(latitude: start.latitude, longitude: start.longitude)
        ])
    }

    static func begin(tripId: String, location: CLLocation) {
        begin(tripId: tripId, locations: [location])
    }

    /// Seed a trip with buffered pre-start fixes (departure watch), then keep sampling.
    static func begin(tripId: String, locations: [CLLocation]) {
        activeTripId = tripId
        var pts: [DrivingRoutePoint] = []
        for loc in locations {
            let p = point(from: loc)
            guard p.isValid else { continue }
            if let last = pts.last {
                let d = CLLocation(latitude: last.latitude, longitude: last.longitude)
                    .distance(from: CLLocation(latitude: p.latitude, longitude: p.longitude))
                if d < 15 { continue }
            }
            pts.append(p)
        }
        if pts.isEmpty, let last = locations.last {
            pts = [point(from: last)].filter(\.isValid)
        }
        replace(tripId: tripId, points: pts)
    }

    /// Resume an existing track after a short stop (segment stitch).
    static func reactivate(tripId: String) {
        guard !load(tripId: tripId).isEmpty else { return }
        activeTripId = tripId
    }

    static func append(tripId: String, coordinate: CLLocationCoordinate2D) {
        append(tripId: tripId, point: DrivingRoutePoint(latitude: coordinate.latitude, longitude: coordinate.longitude))
    }

    static func append(tripId: String, location: CLLocation) {
        append(tripId: tripId, point: point(from: location))
    }

    private static func append(tripId: String, point: DrivingRoutePoint) {
        guard point.isValid else { return }
        var pts = load(tripId: tripId)
        if let last = pts.last {
            let d = CLLocation(latitude: last.latitude, longitude: last.longitude)
                .distance(from: CLLocation(latitude: point.latitude, longitude: point.longitude))
            if d < 25 { return }
        }
        pts.append(point)
        if pts.count > maxPoints {
            pts = Array(pts.suffix(maxPoints))
        }
        replace(tripId: tripId, points: pts)
    }

    private static func point(from location: CLLocation) -> DrivingRoutePoint {
        DrivingRoutePoint(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            t: location.timestamp,
            v: location.speed >= 0 && location.speedAccuracy >= 0 && location.speedAccuracy <= 5
                ? location.speed
                : nil
        )
    }

    static func finish(tripId: String, end: CLLocationCoordinate2D?) {
        if let end, CLLocationCoordinate2DIsValid(end) {
            append(tripId: tripId, coordinate: end)
        }
        if activeTripId == tripId {
            activeTripId = nil
        }
    }

    static func load(tripId: String) -> [DrivingRoutePoint] {
        guard let data = UserDefaults.standard.data(forKey: pointsPrefix + tripId),
              let pts = try? JSONDecoder().decode([DrivingRoutePoint].self, from: data) else {
            return []
        }
        return pts.filter(\.isValid)
    }

    static func mergeInto(_ report: DrivingReport) -> DrivingReport {
        if report.hasGPSTrack { return report }
        let local = load(tripId: report.id)
        guard local.count >= 2 else { return report }
        return report.withRoutePoints(local)
    }

    private static func replace(tripId: String, points: [DrivingRoutePoint]) {
        if let data = try? JSONEncoder().encode(points) {
            UserDefaults.standard.set(data, forKey: pointsPrefix + tripId)
        }
    }

    /// Drop stored polyline for a trip (explicit delete only — never on modal dismiss).
    static func remove(tripId: String) {
        UserDefaults.standard.removeObject(forKey: pointsPrefix + tripId)
        if activeTripId == tripId {
            activeTripId = nil
        }
    }
}

import Foundation
import CoreLocation
import UIKit

/// fsl-05 / geo-01 / geo-03 — живые события геозон (enter/exit), не GPS-трек.
struct GeofenceDayEvent: Codable, Equatable, Identifiable {
    let id: String
    let time: String
    let action: String
    let isArrival: Bool
    let regionName: String
    let createdAt: Date
}

/// Journal row after UI coalesce (repeatCount > 1 = duplicates at same minute).
struct GeofenceDayEventDisplay: Identifiable, Equatable {
    var id: String
    let time: String
    let action: String
    let isArrival: Bool
    let regionName: String
    var createdAt: Date
    var repeatCount: Int
}

enum GeofenceEventStore {
    private static let key = "aladdin_geofence_day_events_v1"
    /// geo-03: храним до 7 суток enter/exit (не линию маршрута).
    private static let retentionDays = 7
    private static let maxEvents = 200

    static func todayEvents() -> [GeofenceDayEvent] {
        events(lastDays: 1)
    }

    /// События за последние `days` календарных суток (включая сегодня).
    static func events(lastDays: Int) -> [GeofenceDayEvent] {
        purgeOlderThanRetention()
        let days = max(1, lastDays)
        let cal = Calendar.current
        let start = cal.startOfDay(for: cal.date(byAdding: .day, value: -(days - 1), to: Date()) ?? Date())
        return load()
            .filter { $0.createdAt >= start }
            .sorted { $0.createdAt > $1.createdAt }
    }

    static func asLocationEvents() -> [LocationEvent] {
        todayEvents().map {
            LocationEvent(
                time: $0.time,
                action: $0.action,
                status: $0.isArrival ? .arrival : .departure
            )
        }
    }

    /// Flip-flop + same-direction spam window (GPS jitter at fence edge).
    /// Hybrid 2026-12: 15 min (was 4) — fewer «пришёл/ушёл» at fence edge.
    private static let hysteresisSeconds: TimeInterval = 15 * 60
    /// Confirm enter/exit after staying that way (reduces 1-minute flip-flops).
    private static let dwellConfirmSeconds: TimeInterval = 75
    private static let lastEventPrefix = "geofence_last_event_v3_"
    /// Place-name (+ coarse geo) dedupe — catches duplicate regions labeled «Моё место».
    private static let lastPlacePrefix = "geofence_last_place_v1_"
    private static var pendingConfirmTasks: [String: Task<Void, Never>] = [:]

    /// Clear local journal points for today only (confirm in UI). Does not touch push history / server.
    @discardableResult
    static func clearToday() -> Int {
        let cal = Calendar.current
        let start = cal.startOfDay(for: Date())
        guard let end = cal.date(byAdding: .day, value: 1, to: start) else { return 0 }
        var all = load()
        let before = all.count
        all.removeAll { $0.createdAt >= start && $0.createdAt < end }
        let removed = before - all.count
        guard removed > 0 else { return 0 }
        save(all)
        NotificationCenter.default.post(name: .geofenceDayEventsDidChange, object: nil)
        return removed
    }

    /// UI coalesce: same minute + direction + place name → one row (repeatCount).
    static func coalescedForDisplay(_ events: [GeofenceDayEvent]) -> [GeofenceDayEventDisplay] {
        guard !events.isEmpty else { return [] }
        let sorted = events.sorted { $0.createdAt < $1.createdAt }
        var out: [GeofenceDayEventDisplay] = []
        for e in sorted {
            if let last = out.last,
               last.time == e.time,
               last.isArrival == e.isArrival,
               last.regionName.caseInsensitiveCompare(e.regionName) == .orderedSame {
                out[out.count - 1].repeatCount += 1
                out[out.count - 1].createdAt = e.createdAt
                out[out.count - 1].id = e.id
            } else {
                out.append(
                    GeofenceDayEventDisplay(
                        id: e.id,
                        time: e.time,
                        action: e.action,
                        isArrival: e.isArrival,
                        regionName: e.regionName,
                        createdAt: e.createdAt,
                        repeatCount: 1
                    )
                )
            }
        }
        return out
    }

    /// Entry from CoreLocation — schedules dwell confirm, then commits once.
    @MainActor
    static func record(
        regionIdentifier: String,
        isArrival: Bool,
        localization: LocalizationManager = .shared
    ) {
        purgeOlderThanRetention()

        // Q10: ignore poor GPS accuracy (jitter spam).
        if let loc = LocationManager.shared.currentLocation {
            let acc = loc.horizontalAccuracy
            if acc < 0 || acc > 80 {
                print("ℹ️ GeofenceEventStore: skip bad accuracy=\(Int(acc))m region=\(regionIdentifier)")
                return
            }
        }

        // Cancel opposite / superseded pending confirm for this region.
        let pendingKey = regionIdentifier
        pendingConfirmTasks[pendingKey]?.cancel()
        pendingConfirmTasks[pendingKey] = Task { @MainActor in
            let wantedArrival = isArrival
            try? await Task.sleep(nanoseconds: UInt64(dwellConfirmSeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }

            if let region = LocationManager.shared.monitoredRegions[regionIdentifier],
               let loc = LocationManager.shared.currentLocation {
                let inside = region.contains(loc.coordinate)
                if inside != wantedArrival {
                    print(
                        "ℹ️ GeofenceEventStore: dwell cancel \(regionIdentifier) " +
                        "wanted=\(wantedArrival ? "in" : "out") now=\(inside ? "in" : "out")"
                    )
                    pendingConfirmTasks[pendingKey] = nil
                    return
                }
            }

            commitConfirmed(
                regionIdentifier: regionIdentifier,
                isArrival: wantedArrival,
                localization: localization
            )
            pendingConfirmTasks[pendingKey] = nil
        }
        print(
            "ℹ️ GeofenceEventStore: dwell arm \(regionIdentifier) " +
            "\(isArrival ? "in" : "out") +\(Int(dwellConfirmSeconds))s"
        )
    }

    @MainActor
    private static func commitConfirmed(
        regionIdentifier: String,
        isArrival: Bool,
        localization: LocalizationManager
    ) {
        let resolved = resolveGeofenceName(regionId: regionIdentifier, localization: localization)
        let name = resolved.displayName
        let geoBucket = coarseGeoBucket(resolved.coordinate)

        // Hysteresis: skip opposite OR same-direction bounce within window (per region id).
        let hystKey = "\(lastEventPrefix)\(regionIdentifier)"
        let defaults = UserDefaults.standard
        if shouldSkipByHysteresis(defaults: defaults, key: hystKey, isArrival: isArrival) {
            return
        }
        // Place+geo dedupe: duplicate fences with same label «Моё место» near same coords.
        let placeKey = "\(lastPlacePrefix)\(normalizedPlaceKey(name))_\(geoBucket)"
        if shouldSkipByHysteresis(defaults: defaults, key: placeKey, isArrival: isArrival) {
            print("ℹ️ GeofenceEventStore: place+geo dedupe name=\(name) bucket=\(geoBucket)")
            return
        }
        let stamp = "\(Date().timeIntervalSince1970)|\(isArrival ? "in" : "out")"
        defaults.set(stamp, forKey: hystKey)
        defaults.set(stamp, forKey: placeKey)

        let formatter = DateFormatter()
        formatter.locale = localization.locale
        formatter.dateFormat = "HH:mm"
        let time = formatter.string(from: Date())
        let eventId = UUID().uuidString

        let action = actionLine(name: name, isArrival: isArrival, localization: localization)

        var events = load()
        events.append(
            GeofenceDayEvent(
                id: eventId,
                time: time,
                action: action,
                isArrival: isArrival,
                regionName: name,
                createdAt: Date()
            )
        )
        if events.count > maxEvents {
            events = Array(events.suffix(maxEvents))
        }
        save(events)

        // QA-05 A: if settings had no place name — reverse-geocode street and rewrite event.
        if resolved.needsStreetFallback, let coord = resolved.coordinate {
            Task { @MainActor in
                let loc = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
                if let street = await GeofenceGeocodingService.shared.reverseGeocodeAddressLine(for: loc),
                   !street.isEmpty {
                    rewriteEventName(eventId: eventId, name: street, isArrival: isArrival, localization: localization)
                }
            }
        }

        if isArrival, isSchoolName(name, localization: localization) {
            FamilyShieldWeekDigestStore.recordSchoolArrival()
        }

        // Trip often ends when arriving home — don't wait for silent GPS.
        if isArrival {
            FamilyMapAutoTripTracker.finalizeOnPlaceArrivalIfNeeded()
        }

        // W5 hybrid: local banner for every place enter/exit (not only home/school).
        let pushTitleKey: String
        let pushBodyKey: String
        let typeKey: String
        if isArrival {
            if isSchoolName(name, localization: localization) {
                pushTitleKey = "geofence_school_push_title"
                pushBodyKey = "geofence_school_push_body"
                typeKey = "geofence_school_arrival"
            } else if isHomeName(name, localization: localization) {
                pushTitleKey = "geofence_home_push_title"
                pushBodyKey = "geofence_home_push_body"
                typeKey = "geofence_home_arrival"
                ShareArrivedHomeOffer.noteHomeArrivalIfEligible()
            } else {
                pushTitleKey = "geofence_place_push_title"
                pushBodyKey = "geofence_place_arrived_body"
                typeKey = "geofence_place_arrival"
            }
        } else {
            if isSchoolName(name, localization: localization) {
                pushTitleKey = "geofence_place_push_title"
                pushBodyKey = "geofence_place_left_body"
                typeKey = "geofence_school_departure"
            } else if isHomeName(name, localization: localization) {
                pushTitleKey = "geofence_place_push_title"
                pushBodyKey = "geofence_place_left_body"
                typeKey = "geofence_home_departure"
            } else {
                pushTitleKey = "geofence_place_push_title"
                pushBodyKey = "geofence_place_left_body"
                typeKey = "geofence_place_departure"
            }
        }

        // Phase A: user pause (this place / all places) — still record event; skip banners + parent push.
        let placePushMuted = PlaceNotifyMuteStore.isPlacePushMuted(regionId: regionIdentifier)

        // Q10/Q12: throttle local banner separately (was spam on fence jitter). Soft/API keep own keys.
        if !placePushMuted,
           GeofenceFamilyBridge.shouldLocalBanner(
            regionId: regionIdentifier,
            isArrival: isArrival
           ) {
            let person = GeofenceFamilyBridge.personDisplayName(localization: localization)
            let body: String = {
                // Place templates: person + place. Home/school arrival: person only.
                switch pushBodyKey {
                case "geofence_place_arrived_body", "geofence_place_left_body":
                    return String(
                        format: localization.localized(pushBodyKey),
                        person,
                        name
                    )
                default:
                    return String(
                        format: localization.localized(pushBodyKey),
                        person
                    )
                }
            }()
            let correlation = "geofence-\(regionIdentifier)-\(isArrival ? "in" : "out")-\(Int(Date().timeIntervalSince1970 / 600))"
            NotificationManager.shared.sendLocalNotification(
                title: localization.localized(pushTitleKey),
                body: body,
                category: .family,
                userInfo: [
                    "type": typeKey,
                    "event_id": correlation,
                    "correlation_id": correlation,
                    "region_id": regionIdentifier,
                    "place_name": name,
                    "deepLink": "aladdin://family/location",
                    "priority": "high",
                    "display_name": person
                ],
                delay: 0.2
            )
        }

        // Soft chat (throttled) + dedicated parent APNs path (L4 — needs server deploy GO).
        if !placePushMuted {
            Task { @MainActor in
                GeofenceFamilyBridge.softNotifyFamilyIfNeeded(
                    placeName: name,
                    isArrival: isArrival,
                    regionId: regionIdentifier,
                    localization: localization
                )
                GeofenceFamilyBridge.notifyParentsViaAPIIfNeeded(
                    placeName: name,
                    isArrival: isArrival,
                    regionId: regionIdentifier,
                    eventType: typeKey,
                    localization: localization
                )
            }
        }

        NotificationCenter.default.post(name: .geofenceDayEventsDidChange, object: nil)
    }

    private static func shouldSkipByHysteresis(
        defaults: UserDefaults,
        key: String,
        isArrival: Bool
    ) -> Bool {
        guard let raw = defaults.string(forKey: key) else { return false }
        let parts = raw.split(separator: "|", maxSplits: 1)
        guard parts.count == 2, let ts = Double(parts[0]) else { return false }
        let wasArrival = parts[1] == "in"
        let age = Date().timeIntervalSince1970 - ts
        guard age < hysteresisSeconds else { return false }
        if wasArrival == isArrival {
            print("ℹ️ GeofenceEventStore: same-direction dedupe key=\(key) age=\(Int(age))s")
        } else {
            print("ℹ️ GeofenceEventStore: hysteresis skip key=\(key) \(isArrival ? "in" : "out") age=\(Int(age))s")
        }
        return true
    }

    private static func normalizedPlaceKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// ~110 m grid — same fence / duplicate region near identical spot.
    private static func coarseGeoBucket(_ coordinate: CLLocationCoordinate2D?) -> String {
        guard let c = coordinate, CLLocationCoordinate2DIsValid(c) else { return "nogeo" }
        let lat = (c.latitude * 1000).rounded() / 1000
        let lon = (c.longitude * 1000).rounded() / 1000
        return String(format: "%.3f_%.3f", lat, lon)
    }

    private static func isSchoolName(_ name: String, localization: LocalizationManager) -> Bool {
        let school = localization.localized("geofences_school").lowercased()
        let n = name.lowercased()
        return n.contains(school) || n.contains("школ") || n.contains("school")
    }

    private static func isHomeName(_ name: String, localization: LocalizationManager) -> Bool {
        let home = localization.localized("geofences_home").lowercased()
        let n = name.lowercased()
        return n.contains(home) || n.contains("дом") || n.contains("home")
    }

    private struct ResolvedPlaceName {
        let displayName: String
        let needsStreetFallback: Bool
        let coordinate: CLLocationCoordinate2D?
    }

    private static func actionLine(
        name: String,
        isArrival: Bool,
        localization: LocalizationManager
    ) -> String {
        if isArrival {
            if isSchoolName(name, localization: localization) {
                return localization.localized("location_arrived_school")
            }
            if isHomeName(name, localization: localization) {
                return localization.localized("location_returned_home")
            }
            return String(format: localization.localized("location_arrived_named"), name)
        }
        if isSchoolName(name, localization: localization) {
            return localization.localized("location_left_school")
        }
        if isHomeName(name, localization: localization) {
            return localization.localized("location_left_home")
        }
        return String(format: localization.localized("location_left_named"), name)
    }

    private static func rewriteEventName(
        eventId: String,
        name: String,
        isArrival: Bool,
        localization: LocalizationManager
    ) {
        var events = load()
        guard let idx = events.firstIndex(where: { $0.id == eventId }) else { return }
        let old = events[idx]
        events[idx] = GeofenceDayEvent(
            id: old.id,
            time: old.time,
            action: actionLine(name: name, isArrival: isArrival, localization: localization),
            isArrival: old.isArrival,
            regionName: name,
            createdAt: old.createdAt
        )
        save(events)
        NotificationCenter.default.post(name: .geofenceDayEventsDidChange, object: nil)
    }

    /// QA-05 A: place name from settings → address → reverse-geocode street (async).
    /// Never push the raw «Геозона» label when a softer fallback exists («Моё место»).
    private static func resolveGeofenceName(
        regionId: String,
        localization: LocalizationManager
    ) -> ResolvedPlaceName {
        let generic = localization.localized("family_geofence")
        let softFallback = localization.localized("geofences_current_place_name")
        let coords = GeofenceGeocodingService.loadStoredCoordinatesMap()
        let geofencesKey = "geofences_settings"
        if let data = UserDefaults.standard.data(forKey: geofencesKey),
           let decoded = try? JSONDecoder().decode([GeofenceItemCodable].self, from: data),
           let match = decoded.first(where: {
               $0.id.uuidString.caseInsensitiveCompare(regionId) == .orderedSame
           }) {
            let trimmedName = match.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let looksGeneric = trimmedName.isEmpty
                || trimmedName.caseInsensitiveCompare(generic) == .orderedSame
                || trimmedName.lowercased() == "geofence"
                || trimmedName.lowercased() == "геозона"
            if !looksGeneric {
                return ResolvedPlaceName(
                    displayName: trimmedName,
                    needsStreetFallback: false,
                    coordinate: coords[match.id]
                )
            }
            let trimmedAddress = match.address.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedAddress.isEmpty {
                return ResolvedPlaceName(
                    displayName: trimmedAddress,
                    needsStreetFallback: false,
                    coordinate: coords[match.id]
                )
            }
            return ResolvedPlaceName(
                displayName: softFallback,
                needsStreetFallback: coords[match.id] != nil,
                coordinate: coords[match.id]
            )
        }
        // Region id may already be a human label from older builds.
        if !regionId.isEmpty,
           UUID(uuidString: regionId) == nil,
           regionId.caseInsensitiveCompare(generic) != .orderedSame {
            return ResolvedPlaceName(displayName: regionId, needsStreetFallback: false, coordinate: nil)
        }
        return ResolvedPlaceName(displayName: softFallback, needsStreetFallback: false, coordinate: nil)
    }

    /// Write only on change: reads run inside SwiftUI `body`, and on iOS ≤16 any UserDefaults
    /// write re-invalidates every `@AppStorage` view → infinite layout loop (watchdog kill).
    private static func purgeOlderThanRetention() {
        let cal = Calendar.current
        guard let cutoff = cal.date(byAdding: .day, value: -retentionDays, to: Date()) else { return }
        let start = cal.startOfDay(for: cutoff)
        let all = load()
        let kept = all.filter { $0.createdAt >= start }
        guard kept.count != all.count else { return }
        save(kept)
    }

    private static func load() -> [GeofenceDayEvent] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([GeofenceDayEvent].self, from: data) else {
            return []
        }
        return decoded
    }

    private static func save(_ events: [GeofenceDayEvent]) {
        guard let data = try? JSONEncoder().encode(events) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}

extension Notification.Name {
    static let geofenceDayEventsDidChange = Notification.Name("geofenceDayEventsDidChange")
    static let familyPresenceDidChange = Notification.Name("familyPresenceDidChange")
    static let shareArrivedHomeOffer = ShareArrivedHomeOffer.offerNotification
}

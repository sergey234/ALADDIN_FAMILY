import Foundation

/// Phase A — pause place / driving push banners for a chosen duration.
enum PlaceNotifyMuteScope: String, Codable, CaseIterable, Identifiable {
    case allPlaces
    case driving
    /// One geofence region id (UUID string from CoreLocation).
    case onePlace

    var id: String { rawValue }
}

enum PlaceNotifyMutePreset: String, CaseIterable, Identifiable {
    case hour1
    case endOfDay
    case days2
    case week
    case month
    case custom
    case clear

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .hour1: return "place_mute_1h"
        case .endOfDay: return "place_mute_today"
        case .days2: return "place_mute_2d"
        case .week: return "place_mute_week"
        case .month: return "place_mute_month"
        case .custom: return "place_mute_custom"
        case .clear: return "place_mute_clear"
        }
    }

    /// `custom` returns nil — caller supplies date. `clear` returns distantPast sentinel via store.clear.
    func untilDate(from now: Date = Date(), calendar: Calendar = .current) -> Date? {
        switch self {
        case .hour1:
            return now.addingTimeInterval(3600)
        case .endOfDay:
            let start = calendar.startOfDay(for: now)
            return calendar.date(byAdding: .day, value: 1, to: start)
        case .days2:
            return now.addingTimeInterval(2 * 24 * 3600)
        case .week:
            return now.addingTimeInterval(7 * 24 * 3600)
        case .month:
            return calendar.date(byAdding: .month, value: 1, to: now)
        case .custom, .clear:
            return nil
        }
    }
}

struct PlaceNotifyMuteRecord: Codable, Equatable {
    var scope: PlaceNotifyMuteScope
    /// Required when scope == .onePlace
    var placeId: String?
    var until: Date
    var createdAt: Date
}

enum PlaceNotifyMuteStore {
    private static let defaultsKey = "place_notify_mute_records_v1"
    private static let lock = NSLock()

    static func isPushMuted(
        scope: PlaceNotifyMuteScope,
        placeId: String? = nil,
        now: Date = Date()
    ) -> Bool {
        pruneExpired(now: now)
        let records = load()
        for r in records where r.until > now {
            switch r.scope {
            case .allPlaces:
                if scope == .allPlaces || scope == .onePlace { return true }
            case .driving:
                if scope == .driving { return true }
            case .onePlace:
                if scope == .onePlace,
                   let want = placeId?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !want.isEmpty,
                   r.placeId == want {
                    return true
                }
            }
        }
        return false
    }

    /// Geofence local banner + parent path should call this.
    static func isPlacePushMuted(regionId: String, now: Date = Date()) -> Bool {
        if isPushMuted(scope: .allPlaces, now: now) { return true }
        return isPushMuted(scope: .onePlace, placeId: regionId, now: now)
    }

    static func isDrivingPushMuted(now: Date = Date()) -> Bool {
        isPushMuted(scope: .driving, now: now)
    }

    static func apply(
        scope: PlaceNotifyMuteScope,
        placeId: String? = nil,
        preset: PlaceNotifyMutePreset,
        customUntil: Date? = nil,
        now: Date = Date()
    ) {
        if preset == .clear {
            clear(scope: scope, placeId: placeId)
            return
        }
        let until: Date? = {
            if preset == .custom { return customUntil }
            return preset.untilDate(from: now)
        }()
        guard let until, until > now else { return }
        var records = load().filter { !$0.matches(scope: scope, placeId: placeId) }
        records.append(
            PlaceNotifyMuteRecord(
                scope: scope,
                placeId: scope == .onePlace ? placeId : nil,
                until: until,
                createdAt: now
            )
        )
        save(records)
        NotificationCenter.default.post(name: .placeNotifyMuteDidChange, object: nil)
    }

    static func clear(scope: PlaceNotifyMuteScope, placeId: String? = nil) {
        let next = load().filter { !$0.matches(scope: scope, placeId: placeId) }
        save(next)
        NotificationCenter.default.post(name: .placeNotifyMuteDidChange, object: nil)
    }

    static func activeUntil(
        scope: PlaceNotifyMuteScope,
        placeId: String? = nil,
        now: Date = Date()
    ) -> Date? {
        pruneExpired(now: now)
        return load()
            .filter { $0.matches(scope: scope, placeId: placeId) && $0.until > now }
            .map(\.until)
            .max()
    }

    static func parseRegionId(fromEventId eventId: String?) -> String? {
        guard let eventId, eventId.hasPrefix("geofence-") else { return nil }
        // geofence-{regionId}-{in|out}-{bucket}
        let parts = eventId.split(separator: "-")
        guard parts.count >= 4 else { return nil }
        // region UUID has dashes — reassemble middle
        // Format: geofence-<uuid>-in|out-<ts>
        if let range = eventId.range(of: "geofence-"),
           let dirIn = eventId.range(of: "-in-"),
           range.upperBound < dirIn.lowerBound {
            return String(eventId[range.upperBound..<dirIn.lowerBound])
        }
        if let range = eventId.range(of: "geofence-"),
           let dirOut = eventId.range(of: "-out-"),
           range.upperBound < dirOut.lowerBound {
            return String(eventId[range.upperBound..<dirOut.lowerBound])
        }
        return nil
    }

    // MARK: - Persistence

    private static func load() -> [PlaceNotifyMuteRecord] {
        lock.lock()
        defer { lock.unlock() }
        guard let data = UserDefaults.standard.data(forKey: defaultsKey) else { return [] }
        return (try? JSONDecoder().decode([PlaceNotifyMuteRecord].self, from: data)) ?? []
    }

    private static func save(_ records: [PlaceNotifyMuteRecord]) {
        lock.lock()
        defer { lock.unlock() }
        if let data = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    private static func pruneExpired(now: Date) {
        let kept = load().filter { $0.until > now }
        save(kept)
    }
}

private extension PlaceNotifyMuteRecord {
    func matches(scope: PlaceNotifyMuteScope, placeId: String?) -> Bool {
        guard self.scope == scope else { return false }
        if scope == .onePlace {
            return self.placeId == placeId
        }
        return true
    }
}

extension Notification.Name {
    static let placeNotifyMuteDidChange = Notification.Name("PlaceNotifyMuteDidChange")
}

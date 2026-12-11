import Foundation

/// UX-36 W5 + WAVE3 L4 — local UN + soft family-chat + dedicated parent APNs (server).
enum GeofenceFamilyBridge {
    private static let throttleSeconds: TimeInterval = 30 * 60
    private static let throttlePrefix = "geofence_family_bridge_throttle_v1_"
    private static let localBannerPrefix = "geofence_local_banner_throttle_v1_"
    /// Local UN banner: 10 min per place+direction (anti-jitter spam).
    private static let localBannerSeconds: TimeInterval = 10 * 60
    private static let apiThrottlePrefix = "geofence_family_api_throttle_v1_"
    /// Dedicated APNs path: shorter than chat soft (5 min) so parent gets timely alert.
    private static let apiThrottleSeconds: TimeInterval = 5 * 60

    /// Returns true if this place+direction is outside the soft-notify throttle window.
    static func shouldSoftNotify(
        regionId: String,
        isArrival: Bool,
        now: Date = Date(),
        defaults: UserDefaults = .standard
    ) -> Bool {
        let throttleKey = "\(throttlePrefix)\(regionId)_\(isArrival ? "in" : "out")"
        let last = defaults.double(forKey: throttleKey)
        if last > 0, now.timeIntervalSince1970 - last < throttleSeconds {
            return false
        }
        defaults.set(now.timeIntervalSince1970, forKey: throttleKey)
        return true
    }

    /// Q10/Q12: local banner throttle (separate from chat soft / API).
    static func shouldLocalBanner(
        regionId: String,
        isArrival: Bool,
        now: Date = Date(),
        defaults: UserDefaults = .standard
    ) -> Bool {
        let key = "\(localBannerPrefix)\(regionId)_\(isArrival ? "in" : "out")"
        let last = defaults.double(forKey: key)
        if last > 0, now.timeIntervalSince1970 - last < localBannerSeconds {
            return false
        }
        defaults.set(now.timeIntervalSince1970, forKey: key)
        return true
    }

    /// Soft-notify family via chat (existing push pipeline). Throttled per place+direction.
    /// Family chat mirror must use E2EE envelope v2 on prod.
    @MainActor
    static func softNotifyFamilyIfNeeded(
        placeName: String,
        isArrival: Bool,
        regionId: String,
        localization: LocalizationManager = .shared,
        api: APIService? = nil
    ) {
        guard shouldSoftNotify(regionId: regionId, isArrival: isArrival) else { return }

        let displayName = Self.currentDisplayName(localization: localization)
        let templateKey = isArrival ? "geofence_family_chat_arrived" : "geofence_family_chat_left"
        let message = String(
            format: localization.localized(templateKey),
            displayName,
            placeName
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return }

        let service = api ?? APIService.shared
        Task {
            _ = await FamilyAutoAlertSender.send(
                FamilyAutoAlertEvent(
                    kind: .urgentSignal,
                    displayName: displayName,
                    legacyPlaintext: message
                ),
                localization: localization,
                api: service
            )
        }
    }

    /// Phase C — trip ended: family chat soft path + APNs API (MAIN deploy for `/trip-event`).
    @MainActor
    static func notifyParentsTripEndedIfNeeded(
        report: DrivingReport,
        displayName: String,
        localization: LocalizationManager = .shared,
        api: APIService? = nil
    ) {
        let throttleKey = "family_trip_parent_push_\(report.id)"
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: throttleKey) { return }
        defaults.set(true, forKey: throttleKey)

        let km = report.distance
        let vmax = Int(report.maxSpeed.rounded())
        let chat = String(
            format: localization.localized("family_trip_ended_family_chat"),
            displayName,
            km,
            vmax
        )
        let service = api ?? APIService.shared
        Task {
            _ = await FamilyAutoAlertSender.send(
                FamilyAutoAlertEvent(
                    kind: .urgentSignal,
                    displayName: displayName,
                    reason: chat,
                    legacyPlaintext: chat
                ),
                localization: localization,
                api: service
            )
        }
        service.postFamilyTripEnded(
            tripId: report.id,
            displayName: displayName,
            distanceKm: km,
            maxSpeedKmh: vmax,
            memberId: report.userId
        ) { result in
            if case .failure(let error) = result {
                print("⚠️ GeofenceFamilyBridge: trip-event API failed: \(error.localizedDescription)")
            } else {
                print("✅ GeofenceFamilyBridge: trip-event notified parents trip=\(report.id)")
            }
        }
    }

    /// WAVE3 L4 — POST /api/family/geofence-event → parent APNs (deploy required on MAIN).
    @MainActor
    static func notifyParentsViaAPIIfNeeded(
        placeName: String,
        isArrival: Bool,
        regionId: String,
        eventType: String,
        localization: LocalizationManager = .shared,
        api: APIService? = nil,
        defaults: UserDefaults = .standard
    ) {
        let throttleKey = "\(apiThrottlePrefix)\(regionId)_\(isArrival ? "in" : "out")"
        let now = Date().timeIntervalSince1970
        let last = defaults.double(forKey: throttleKey)
        if last > 0, now - last < apiThrottleSeconds {
            return
        }
        defaults.set(now, forKey: throttleKey)

        let displayName = currentDisplayName(localization: localization)
        let service = api ?? APIService.shared
        service.postFamilyGeofenceEvent(
            placeName: placeName,
            isArrival: isArrival,
            regionId: regionId,
            eventType: eventType,
            displayName: displayName
        ) { result in
            if case .failure(let error) = result {
                print("⚠️ GeofenceFamilyBridge: geofence-event API failed: \(error.localizedDescription)")
            }
        }
    }

    /// WAVE3 G — «Срочный сигнал семье».
    /// Family chat mirror must use E2EE envelope v2; primary special endpoint stays in FamilyUrgentSignalService.
    @MainActor
    static func notifyParentsUrgentSignal(
        reason: String,
        localization: LocalizationManager = .shared,
        api: APIService? = nil
    ) {
        let service = api ?? APIService.shared
        let displayName = currentDisplayName(localization: localization)
        Task {
            _ = await FamilyAutoAlertSender.send(
                FamilyAutoAlertEvent(
                    kind: .urgentSignal,
                    displayName: displayName,
                    reason: reason
                ),
                localization: localization,
                api: service
            )
        }
    }

    /// Name for place/trip family alerts (profile → member → «Вы» only if empty).
    static func personDisplayName(localization: LocalizationManager = .shared) -> String {
        currentDisplayName(localization: localization)
    }

    private static func currentDisplayName(localization: LocalizationManager) -> String {
        let device = FamilyDrivingTripLedger.currentDeviceMember()
        let you = localization.localized("where_phone_you")
        func usable(_ raw: String) -> String? {
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, !t.hasPrefix("MEM_"), t.lowercased() != "me" else { return nil }
            if t.caseInsensitiveCompare(you) == .orderedSame { return nil }
            return t
        }
        if let n = usable(device.name) { return n }
        let defaults = UserDefaults.standard
        if let n = usable(defaults.string(forKey: "user_display_name") ?? "") { return n }
        if let n = usable(defaults.string(forKey: "user_name") ?? "") { return n }
        return you
    }
}

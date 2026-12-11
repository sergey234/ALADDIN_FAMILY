import Foundation
import UserNotifications

/// Q3 — weekly driving digest push (anti-spam). Local-first; server week_id later.
enum DrivingWeekDigestStore {
    static let notificationId = "driving_week_digest_v1"
    static let notificationType = "driving_week_digest"
    static let optInKey = "driving_week_digest_opt_in_v1"
    private static let lastSentWeekKey = "driving_week_digest_sent_week_v1"
    private static let seenInAppWeekKey = "driving_week_digest_seen_in_app_week_v1"

    static var isOptedIn: Bool {
        get { UserDefaults.standard.bool(forKey: optInKey) }
        set { UserDefaults.standard.set(newValue, forKey: optInKey) }
    }

    /// Mark that user already opened driving reports this week → skip push for same week_id.
    static func markSeenInApp(now: Date = Date(), calendar: Calendar = .current) {
        UserDefaults.standard.set(weekId(now: now, calendar: calendar), forKey: seenInAppWeekKey)
    }

    static func scheduleIfNeeded(localization: LocalizationManager = .shared) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional else { return }

            center.removePendingNotificationRequests(withIdentifiers: [notificationId])
            guard isOptedIn else { return }

            // One-shot next Sunday (not forever-repeat) — reschedule on each open.
            guard let next = nextSundayTen(from: Date()) else { return }
            let content = UNMutableNotificationContent()
            content.title = localization.localized("driving_week_digest_push_title")
            content.body = localization.localized("driving_week_digest_push_body")
            content.sound = .default
            content.userInfo = [
                "type": notificationType,
                "deepLink": "aladdin://family/driving",
                "week_id": weekId(now: next, calendar: .current),
            ]
            let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: next)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            let request = UNNotificationRequest(identifier: notificationId, content: content, trigger: trigger)
            center.add(request, withCompletionHandler: nil)
        }
    }

    /// Peek gates without stamping (didReceive / background).
    static func canDeliver(
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Bool {
        guard isOptedIn else { return false }
        let wid = weekId(now: now, calendar: calendar)
        if UserDefaults.standard.string(forKey: lastSentWeekKey) == wid { return false }
        if UserDefaults.standard.string(forKey: seenInAppWeekKey) == wid { return false }
        let hour = calendar.component(.hour, from: now)
        if hour >= 22 || hour < 8 { return false }
        let trips = FamilyDrivingTripLedger.reports(memberId: nil, period: "week")
        return !trips.isEmpty
    }

    /// Call from notification delegate: deliver only if anti-spam gates pass; stamps week_id.
    @discardableResult
    static func shouldDeliverNow(
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Bool {
        guard canDeliver(now: now, calendar: calendar) else { return false }
        UserDefaults.standard.set(weekId(now: now, calendar: calendar), forKey: lastSentWeekKey)
        return true
    }

    /// User tapped a digest that already fired in background — open reports, stamp week.
    static func handleUserOpenFromPush(now: Date = Date(), calendar: Calendar = .current) {
        markSeenInApp(now: now, calendar: calendar)
        UserDefaults.standard.set(weekId(now: now, calendar: calendar), forKey: lastSentWeekKey)
    }

    private static func nextSundayTen(from now: Date, calendar: Calendar = .current) -> Date? {
        var cal = calendar
        cal.firstWeekday = 1
        let hour = 10
        let todayStart = cal.startOfDay(for: now)
        guard let thisSunday = cal.nextDate(
            after: todayStart.addingTimeInterval(-1),
            matching: DateComponents(hour: hour, minute: 0, weekday: 1),
            matchingPolicy: .nextTime,
            direction: .forward
        ) else { return nil }
        if thisSunday > now { return thisSunday }
        return cal.date(byAdding: .day, value: 7, to: thisSunday)
    }

    private static func weekId(now: Date, calendar: Calendar = .current) -> String {
        let week = calendar.component(.weekOfYear, from: now)
        let year = calendar.component(.yearForWeekOfYear, from: now)
        return "\(year)-W\(week)"
    }
}

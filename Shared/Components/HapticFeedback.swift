import UIKit

/// Haptic Feedback Helper
/// Round2 S10: reuse everywhere for chips / scroll-spy / toggles — no mass rewrite.
typealias SelectionHaptic = HapticFeedback

struct HapticFeedback {
    private static let lock = NSLock()
    private static var lastSelection: TimeInterval = 0
    private static var lastNotification: TimeInterval = 0
    private static var lastImpact: TimeInterval = 0

    /// Легкая вибрация для выбора
    static func selection() {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        if now - lastSelection < PerformanceBudget.hapticMinIntervalSelection {
            lock.unlock()
            return
        }
        lastSelection = now
        lock.unlock()
        let generator = UISelectionFeedbackGenerator()
        generator.selectionChanged()
    }

    /// Средняя вибрация для уведомлений
    static func notification(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        if now - lastNotification < PerformanceBudget.hapticMinIntervalNotification {
            lock.unlock()
            return
        }
        lastNotification = now
        lock.unlock()
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(type)
    }

    /// Сильная вибрация для воздействия
    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        if now - lastImpact < PerformanceBudget.hapticMinIntervalImpact {
            lock.unlock()
            return
        }
        lastImpact = now
        lock.unlock()
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.prepare()
        generator.impactOccurred()
    }
}

/// One soft/light tap when the app becomes active (cold start + return from background).
/// Shared by SimpleHome + Main so whichever home is root still buzzes.
enum HomeEntryHaptic {
    private static let lock = NSLock()
    private static var armedForSession = false

    /// Call on `scenePhase == .background` (or willResignActive) so next foreground can fire again.
    static func resetForNextForeground() {
        lock.lock()
        armedForSession = false
        lock.unlock()
    }

    /// Fire once per foreground session. Safe to call from App + home screens.
    /// - Parameter reduceMotion: soft instead of light when Reduce Motion is on.
    /// - Parameter blocked: e.g. a covering sheet where Start historically skipped haptic.
    static func playIfNeeded(reduceMotion: Bool, blocked: Bool = false) {
        guard !blocked else { return }
        guard UIApplication.shared.applicationState == .active else { return }

        lock.lock()
        if armedForSession {
            lock.unlock()
            return
        }
        armedForSession = true
        lock.unlock()

        // Next runloop: Taptic Engine + first frame ready (avoids silent cold-start).
        DispatchQueue.main.async {
            guard UIApplication.shared.applicationState == .active else {
                resetForNextForeground()
                return
            }
            HapticFeedback.impact(reduceMotion ? .soft : .light)
        }
    }
}

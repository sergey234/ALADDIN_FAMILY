import SwiftUI

extension CompanionUsageBanner {
    struct UsageChipDescriptor: Equatable {
        let icon: String
        let label: String
        let tint: Color
        let accessibilityLabel: String
    }

    /// Короткая метка для immersive chip rail (только warn/limit).
    static func usageChipDescriptor(
        usage: CompanionUsageSnapshot?,
        localizationManager: LocalizationManager
    ) -> UsageChipDescriptor? {
        guard let usage else { return nil }
        if usage.messageLimitReached {
            let title = localizationManager.localized("companion_usage_msg_limit_title")
            let body = localizationManager.localized("companion_usage_msg_limit_body")
            return UsageChipDescriptor(
                icon: "exclamationmark.octagon.fill",
                label: title,
                tint: .red,
                accessibilityLabel: "\(title). \(body)"
            )
        }
        if usage.voiceLimitReached {
            let title = localizationManager.localized("companion_usage_voice_limit_title")
            return UsageChipDescriptor(
                icon: "mic.slash.fill",
                label: title,
                tint: .orange,
                accessibilityLabel: title
            )
        }
        // No remaining-count chips (owner GO).
        return nil
    }
}

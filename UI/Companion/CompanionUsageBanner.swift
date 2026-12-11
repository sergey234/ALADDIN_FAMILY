import SwiftUI

/// Hero message hard-limit banner (no remaining-count soft warnings).
struct CompanionUsageBanner: View {
    @EnvironmentObject private var localizationManager: LocalizationManager
    @EnvironmentObject private var navigationManager: NavigationManager
    let usage: CompanionUsageSnapshot?

    var body: some View {
        if let banner = bannerContent {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: banner.icon)
                        .foregroundStyle(banner.tint)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(banner.title)
                            .font(.subheadline.bold())
                        Text(banner.message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                if banner.offersTariffs {
                    Button {
                        navigationManager.navigateTo(.tariffs)
                    } label: {
                        Text(localizationManager.localized("tariffs_purchase_button"))
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(banner.tint)
                    .accessibilityIdentifier("companion_usage_limit_tariffs_cta")
                }
            }
            .padding(12)
            .background(banner.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(banner.tint.opacity(0.35), lineWidth: 1)
            )
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(banner.title). \(banner.message)")
        }
    }

    private var bannerContent: BannerModel? {
        guard let usage else { return nil }
        if usage.messageLimitReached {
            return BannerModel(
                icon: "exclamationmark.octagon.fill",
                tint: .red,
                title: localizationManager.localized("companion_usage_msg_limit_title"),
                message: localizationManager.localized("companion_usage_msg_limit_body"),
                offersTariffs: true
            )
        }
        if usage.voiceLimitReached {
            return BannerModel(
                icon: "mic.slash.fill",
                tint: .orange,
                title: localizationManager.localized("companion_usage_voice_limit_title"),
                message: localizationManager.localized("companion_usage_voice_limit_body"),
                offersTariffs: false
            )
        }
        // Soft remaining-count warnings intentionally disabled (owner GO).
        return nil
    }

    private struct BannerModel {
        let icon: String
        let tint: Color
        let title: String
        let message: String
        let offersTariffs: Bool
    }
}

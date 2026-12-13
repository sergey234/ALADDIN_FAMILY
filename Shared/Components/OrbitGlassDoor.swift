import SwiftUI
import UIKit

/// Shared frosted-glass door used by Aladdin start orbit and Main Orbit (Variant C).
/// Recipe matches `SimpleHomeScreen.hybridGlassDoor`: material + white veil + rim + optional art.
struct OrbitGlassDoor: View {
    let title: String
    /// VoiceOver / full product name when `title` is a short orbit label.
    let accessibilityTitle: String
    let accessibilityHint: String
    let identifier: String
    let size: CGFloat
    /// Max width for the single-line title (chord budget from MainOrbitBlock).
    let labelMaxWidth: CGFloat
    let imageName: String?
    let systemImage: String
    let aliveIcon: AliveIconID?
    let badgeText: String?
    let pulsePhase: Double
    let reduceMotion: Bool
    let pulseEnabled: Bool
    let action: () -> Void

    init(
        title: String,
        accessibilityTitle: String? = nil,
        accessibilityHint: String,
        identifier: String,
        size: CGFloat = 76,
        labelMaxWidth: CGFloat? = nil,
        imageName: String? = nil,
        systemImage: String,
        aliveIcon: AliveIconID? = nil,
        badgeText: String? = nil,
        pulsePhase: Double = 0,
        reduceMotion: Bool,
        pulseEnabled: Bool = true,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.accessibilityTitle = accessibilityTitle ?? title
        self.accessibilityHint = accessibilityHint
        self.identifier = identifier
        self.size = size
        self.labelMaxWidth = labelMaxWidth ?? (size + 44)
        self.imageName = imageName
        self.systemImage = systemImage
        self.aliveIcon = aliveIcon
        self.badgeText = badgeText
        self.pulsePhase = pulsePhase
        self.reduceMotion = reduceMotion
        self.pulseEnabled = pulseEnabled
        self.action = action
    }

    /// Point size tracks door diameter so optical scale is visible on titles, not only disks.
    private var labelFontSize: CGFloat {
        min(16, max(13, (size * 0.27).rounded()))
    }

    var body: some View {
        Button {
            HapticFeedback.impact(reduceMotion ? .soft : .light)
            action()
        } label: {
            // Layout box is exactly the circle. Title is an overlay so ZStack/orbit
            // `.offset` / `.position` centers the glyph on the ring — not the
            // circle+label midpoint (that looked like doors “sliding” off-orbit).
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                Circle()
                    .fill(Color.white.opacity(0.10))
                Circle()
                    .stroke(Color.white.opacity(0.40), lineWidth: 1.5)

                doorArt
                    .frame(width: size * 0.88, height: size * 0.88)
                    .clipShape(Circle())
                    .accessibilityHidden(true)

                if let badgeText, !badgeText.isEmpty {
                    Text(badgeText)
                        .font(.system(size: 14))
                        .offset(x: size * 0.32, y: -size * 0.32)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
            .shadow(color: Color.black.opacity(0.25), radius: 8, y: 4)
            .decorativePulse(delay: pulsePhase, isEnabled: pulseEnabled && !reduceMotion)
            .overlay(alignment: .top) {
                // Font scales with door disk (fixed `.caption` looked unchanged at optical 1.13).
                // Design door 76 → ~15pt; SE optical ~55 → ~14pt (was caption ~12).
                Text(title)
                    .font(.system(size: labelFontSize, design: .serif).weight(.semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                    .allowsTightening(true)
                    .frame(maxWidth: labelMaxWidth)
                    .offset(y: size + 6)
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(.plain)
        .frame(width: size, height: size)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityHint(accessibilityHint)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private var doorArt: some View {
        if let imageName, UIImage(named: imageName) != nil {
            Image(imageName)
                .resizable()
                .scaledToFit()
        } else if let aliveIcon {
            AliveGlyph(id: aliveIcon, size: size * 0.42) {
                Image(systemName: systemImage)
                    .font(.system(size: size * 0.32, weight: .semibold))
                    .foregroundColor(.secondaryGold)
            }
        } else {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.32, weight: .semibold))
                .foregroundColor(.secondaryGold)
        }
    }
}

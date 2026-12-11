import SwiftUI
import UIKit

/// One orbital destination on Main (Variant C).
struct MainOrbitDoorSpec: Identifiable {
    let id: String
    let titleKey: String
    let hintKey: String
    let systemImage: String
    let aliveIcon: AliveIconID?
    let imageName: String?
    let badgeText: String?
    let action: () -> Void
}

/// Main home orbit: gold ring, family hero hub, glass doors, finger rotation (DragGesture).
struct MainOrbitBlock: View {
    let doors: [MainOrbitDoorSpec]
    let slotsUsed: Int
    let slotsMax: Int
    let antivirusEnabled: Bool
    let reduceMotion: Bool
    let onHubTap: () -> Void

    @EnvironmentObject private var localizationManager: LocalizationManager
    @State private var orbitRotationDegrees: Double = 0
    @State private var dragStartRotation: Double = 0
    @GestureState private var isDraggingOrbit = false

    /// Door path diameter ≈ 2 × doorRadius (doors sit on the ring).
    private static let ringSize: CGFloat = 356
    /// Match Start hero slot exactly — cutout fills the circle, no letterbox bands.
    private static let hubSize: CGFloat = 254
    private static let doorSize: CGFloat = 76
    /// Clear of hub radius 127 + half door 38 + gap.
    private static let doorRadius: CGFloat = 178
    private static let blockHeight: CGFloat = 470
    /// Same optical nudge as SimpleHome `hybridHeroYNudge`.
    private static let hubArtYNudge: CGFloat = -14
    /// Zoom past transparent PNG padding so art meets the circle edge (Start “сплошной” look).
    private static let hubArtFillScale: CGFloat = 1.16

    /// Static hub only (design spec §2) — not Start carousel.
    /// Owner pick 2026-12-11: Start R03 (mom+child+shield firewall) over cropped FamilyWalk.
    /// Prefer dedicated CapCut hub when shipped; never landscape H17 in a circle.
    private static let hubAssetCandidates: [String] = [
        "MainOrbit_Hub_FamilyShield",
        "SimpleHome_Hero_R03_ShieldFirewall",
        "SimpleHome_Hero_5811",
        "SimpleHome_Hero_R02_FamilyWalk"
    ]

    var body: some View {
        ZStack {
            Circle()
                .stroke(
                    reduceMotion
                        ? Color.white.opacity(0.14)
                        : Color.secondaryGold.opacity(0.28),
                    lineWidth: reduceMotion ? 1 : 1.5
                )
                .frame(width: Self.ringSize, height: Self.ringSize)
                .allowsHitTesting(false)

            hubView

            ForEach(Array(doors.enumerated()), id: \.element.id) { index, door in
                let rest = restOffset(for: index, count: doors.count)
                let offset = rotatedOffset(rest: rest, degrees: orbitRotationDegrees)
                OrbitGlassDoor(
                    title: localizationManager.localized(door.titleKey),
                    accessibilityHint: localizationManager.localized(door.hintKey),
                    identifier: door.id,
                    size: Self.doorSize,
                    imageName: door.imageName,
                    systemImage: door.systemImage,
                    aliveIcon: door.aliveIcon,
                    badgeText: door.badgeText,
                    pulsePhase: Double(index) * 0.12,
                    reduceMotion: reduceMotion,
                    pulseEnabled: !isDraggingOrbit
                ) {
                    AnalyticsManager.shared.trackEvent(
                        "main_orbit_door_tap",
                        parameters: ["door": door.id]
                    )
                    door.action()
                }
                .offset(offset)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.blockHeight)
        .contentShape(Rectangle())
        // simultaneous so vertical ScrollView still works; angle updates only when |dx| dominates.
        .simultaneousGesture(orbitDragGesture)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("main_orbit_block")
    }

    // MARK: - Hub

    private var hubView: some View {
        let hubTitle = localizationManager.localized(
            "main_orbit_hub_slots_fmt",
            slotsUsed,
            slotsMax
        )
        // No slots chip on the art (Start-style). «N из M» remains on the family card under the orbit.
        return Button {
            HapticFeedback.impact(reduceMotion ? .soft : .light)
            AnalyticsManager.shared.trackEvent("main_orbit_hub_tap", parameters: [:])
            onHubTap()
        } label: {
            // Same stack as SimpleHome `hybridOrbitHeroView`: soft disk + fit+zoom cutout + thin gold ring.
            // Transparent PNG shows StormMesh through — no opaque “stamp” gaps top/bottom.
            ZStack {
                Circle()
                    .fill(Color.black.opacity(0.22))
                    .frame(width: Self.hubSize, height: Self.hubSize)
                heroImage
                    .frame(width: Self.hubSize, height: Self.hubSize)
                    .clipShape(Circle())
                Circle()
                    .stroke(Color.secondaryGold.opacity(0.28), lineWidth: 1.5)
                    .frame(width: Self.hubSize, height: Self.hubSize)
            }
        }
        .buttonStyle(.plain)
        .shadow(color: Color.black.opacity(0.35), radius: 14, y: 8)
        // Soft breath like Start doors (not image carousel — hub stays one static scene).
        .decorativePulse(delay: 0.15, isEnabled: !isDraggingOrbit && !reduceMotion)
        .accessibilityIdentifier("main_orbit_hero")
        .accessibilityLabel(localizationManager.localized("main_orbit_hub_a11y"))
        .accessibilityValue(hubTitle)
    }

    @ViewBuilder
    private var heroImage: some View {
        if let name = Self.hubAssetCandidates.first(where: { UIImage(named: $0) != nil }),
           let img = UIImage(named: name) {
            // Start recipe: scaledToFit in the circle, then zoom so transparent padding
            // does not leave empty bands above/below the characters.
            Image(uiImage: img)
                .resizable()
                .scaledToFit()
                .scaleEffect(Self.hubArtFillScale)
                .offset(y: Self.hubArtYNudge)
                .frame(width: Self.hubSize, height: Self.hubSize)
                .clipped()
        } else {
            Circle()
                .fill(Color.secondaryGold.opacity(0.18))
                .overlay(
                    Image(systemName: "person.3.fill")
                        .font(.title2)
                        .foregroundColor(.secondaryGold.opacity(0.8))
                )
        }
    }

    // MARK: - Geometry

    private func restOffset(for index: Int, count: Int) -> CGSize {
        guard count > 0 else { return .zero }
        // Start from top (-90° in standard math / 12 o'clock), clockwise.
        // Keep Double throughout — CGFloat×Darwin.cos is ambiguous on CI Xcode.
        let angle = (-Double.pi / 2) + (2 * Double.pi * Double(index) / Double(count))
        let r = Double(Self.doorRadius)
        return CGSize(width: r * Darwin.cos(angle), height: r * Darwin.sin(angle))
    }

    private func rotatedOffset(rest: CGSize, degrees: Double) -> CGSize {
        let extra = degrees * Double.pi / 180
        guard abs(extra) > 0.0001 else { return rest }
        let radius = hypot(Double(rest.width), Double(rest.height))
        guard radius > 1 else { return rest }
        let base = atan2(Double(rest.height), Double(rest.width))
        let a = base + extra
        return CGSize(width: radius * Darwin.cos(a), height: radius * Darwin.sin(a))
    }

    private var orbitDragGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($isDraggingOrbit) { _, state, _ in
                state = true
            }
            .onChanged { value in
                // Prefer horizontal / tangential motion; ignore mostly-vertical (scroll).
                // No HapticFeedback here — continuous drag must not buzz (§13).
                let dx = value.translation.width
                let dy = value.translation.height
                guard abs(dx) >= abs(dy) * 0.65 else { return }
                // Map horizontal drag to degrees (clockwise when dragging right on top arc).
                let delta = Double(dx) * 0.35
                orbitRotationDegrees = dragStartRotation + delta
            }
            .onEnded { value in
                // No snap haptic on P0 (optional selection() only if product asks later).
                let dx = value.translation.width
                let dy = value.translation.height
                if abs(dx) >= abs(dy) * 0.65 {
                    dragStartRotation = orbitRotationDegrees
                }
            }
    }

}

/// Wide glass CTA under orbit → Aladdin start (SimpleHome).
struct MainOrbitStartCTA: View {
    let reduceMotion: Bool
    let action: () -> Void

    @EnvironmentObject private var localizationManager: LocalizationManager

    var body: some View {
        Button {
            HapticFeedback.impact(reduceMotion ? .soft : .light)
            AnalyticsManager.shared.trackEvent("main_orbit_start_cta_tap", parameters: [:])
            action()
        } label: {
            HStack(spacing: 12) {
                AliveGlyph(id: .menu, size: 28) {
                    Image(systemName: "sparkles")
                        .font(.title3.weight(.semibold))
                        .foregroundColor(.secondaryGold)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(localizationManager.localized("main_orbit_start_cta_title"))
                        .font(AladdinFamilyType.body(weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(localizationManager.localized("main_orbit_start_cta_subtitle"))
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.78))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.secondaryGold)
            }
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.m)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 52)
            .background(
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(Capsule().fill(Color.white.opacity(0.08)))
                    .overlay(Capsule().stroke(Color.secondaryGold.opacity(0.45), lineWidth: 1.5))
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("main_orbit_start_cta")
        .accessibilityLabel(localizationManager.localized("main_orbit_start_cta_a11y"))
        .accessibilityHint(localizationManager.localized("main_orbit_start_cta_subtitle"))
    }
}

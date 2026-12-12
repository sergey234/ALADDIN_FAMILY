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

/// Preference so parents can react to measured orbit width (SE vs Pro).
struct MainOrbitWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 390
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// Main home orbit: gold ring, family hero hub (face only), glass doors, finger rotation (A1).
struct MainOrbitBlock: View {
    let doors: [MainOrbitDoorSpec]
    let reduceMotion: Bool

    @EnvironmentObject private var localizationManager: LocalizationManager
    @State private var orbitRotationDegrees: Double = 0
    @State private var dragStartRotation: Double = 0
    /// `nil` = undecided; `true` = rotate orbit; `false` = leave vertical to ScrollView.
    @State private var orbitDragIsHorizontal: Bool? = nil
    /// Last finger angle (radians) around orbit center — angular drag, not raw dx.
    @State private var lastOrbitDragAngle: Double? = nil
    @GestureState private var isDraggingOrbit = false
    /// Start unset so first paint waits for a real width (avoids 390→actual radius morph).
    @State private var measuredWidth: CGFloat = 0
    @State private var layoutReady = false

    /// Design reference (iPhone 14/15-class width). SE scales down via GeometryReader.
    private static let designDoorRadius: CGFloat = 178
    private static let designHubSize: CGFloat = 254
    private static let designDoorSize: CGFloat = 76
    private static let designRingSize: CGFloat = 356
    /// Same optical nudge as SimpleHome `hybridHeroYNudge` (scaled with layout).
    private static let hubArtYNudgeDesign: CGFloat = -14
    /// Zoom past transparent PNG padding so art meets the circle edge (Start “сплошной” look).
    private static let hubArtFillScale: CGFloat = 1.16
    /// Minimum clear gap between hub rim and door rim (pt) after scale.
    private static let minHubDoorGap: CGFloat = 10
    /// Extra half-width budget for door title under the circle (SE / NY body labels).
    private static let labelHalfPad: CGFloat = 42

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
        // Width from preference only (no GeometryReader layout root).
        // Doors use `.position` on the circle center; pulse off until layoutReady so
        // `decorativePulse`’s `.animation` cannot morph offsets between width samples.
        let widthForLayout = measuredWidth > 1 ? measuredWidth : 390
        let live = Self.layoutMetrics(forWidth: widthForLayout)
        let cx = widthForLayout * 0.5
        let cy = live.blockHeight * 0.5

        ZStack {
            Circle()
                .stroke(
                    reduceMotion
                        ? Color.white.opacity(0.14)
                        : Color.secondaryGold.opacity(0.28),
                    lineWidth: reduceMotion ? 1 : 1.5
                )
                .frame(width: live.ringSize, height: live.ringSize)
                .position(x: cx, y: cy)
                .allowsHitTesting(false)

            hubView(hubSize: live.hubSize, artYNudge: live.hubArtYNudge)
                .position(x: cx, y: cy)

            ForEach(Array(doors.enumerated()), id: \.element.id) { index, door in
                let rest = restOffset(
                    for: index,
                    count: doors.count,
                    doorRadius: live.doorRadius
                )
                let offset = rotatedOffset(rest: rest, degrees: orbitRotationDegrees)
                OrbitGlassDoor(
                    title: localizationManager.localized(door.titleKey),
                    accessibilityHint: localizationManager.localized(door.hintKey),
                    identifier: door.id,
                    size: live.doorSize,
                    imageName: door.imageName,
                    systemImage: door.systemImage,
                    aliveIcon: door.aliveIcon,
                    badgeText: door.badgeText,
                    pulsePhase: Double(index) * 0.12,
                    reduceMotion: reduceMotion,
                    pulseEnabled: layoutReady && !isDraggingOrbit
                ) {
                    AnalyticsManager.shared.trackEvent(
                        "main_orbit_door_tap",
                        parameters: ["door": door.id]
                    )
                    door.action()
                }
                .position(x: cx + offset.width, y: cy + offset.height)
            }
        }
        .frame(width: widthForLayout, height: live.blockHeight, alignment: .center)
        .frame(maxWidth: .infinity)
        .opacity(layoutReady ? 1 : 0)
        .animation(nil, value: measuredWidth)
        .animation(nil, value: live.doorRadius)
        .animation(nil, value: orbitRotationDegrees)
        .simultaneousGesture(orbitDragGesture)
        .background(
            GeometryReader { geo in
                Color.clear.preference(
                    key: MainOrbitWidthKey.self,
                    value: geo.size.width
                )
            }
        )
        .onPreferenceChange(MainOrbitWidthKey.self) { newWidth in
            let w = max(newWidth, 1)
            var t = Transaction(animation: nil)
            t.disablesAnimations = true
            withTransaction(t) {
                let delta = abs(measuredWidth - w)
                measuredWidth = w
                // Ignore sub-point noise; mark ready once we have a stable width.
                if !layoutReady, delta < 0.5 || measuredWidth > 1 {
                    layoutReady = true
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("main_orbit_block")
    }

    /// Fit doors inside the phone width (SE ~320: shrink; wide phones: keep design size).
    /// Enforces: (1) door+label inside screen half-width (2) hub/door rims do not overlap.
    private static func layoutMetrics(forWidth width: CGFloat) -> (
        doorRadius: CGFloat,
        hubSize: CGFloat,
        doorSize: CGFloat,
        ringSize: CGFloat,
        blockHeight: CGFloat,
        hubArtYNudge: CGFloat
    ) {
        let safe = max(280, width)
        let maxEdge = safe * 0.5 - 4
        // Door center + half door + label pad must stay inside screen.
        let neededHalf = designDoorRadius + designDoorSize * 0.5 + labelHalfPad
        var scale = min(1, maxEdge / neededHalf)
        var doorRadius = (designDoorRadius * scale).rounded()
        var hubSize = (designHubSize * scale).rounded()
        var doorSize = max(52, (designDoorSize * scale).rounded())

        // Hard edge clamp: door disk + title budget must stay inside half-width.
        for _ in 0..<6 {
            let edge = doorRadius + doorSize * 0.5 + labelHalfPad
            guard edge > maxEdge else { break }
            let overflow = edge - maxEdge
            doorRadius = max(92, doorRadius - CGFloat(Darwin.ceil(Double(overflow))))
            if doorRadius + doorSize * 0.5 + labelHalfPad > maxEdge {
                doorSize = max(48, doorSize - 2)
            }
            hubSize = min(hubSize, doorRadius * 1.35).rounded()
        }

        // Ensure hub rim + door rim do not collide (SE 7-door crowding).
        for _ in 0..<4 {
            let needGap = hubSize * 0.5 + doorSize * 0.5 + minHubDoorGap
            guard doorRadius < needGap else { break }
            hubSize = max(
                108,
                (doorRadius - doorSize * 0.5 - minHubDoorGap) * 2
            ).rounded()
            if doorRadius < hubSize * 0.5 + doorSize * 0.5 + minHubDoorGap {
                doorSize = max(46, doorSize - 2)
            }
        }

        // Re-assert edge after gap shrink (doorSize may have changed).
        while doorRadius + doorSize * 0.5 + labelHalfPad > maxEdge, doorRadius > 92 {
            doorRadius -= 1
        }
        while doorRadius + doorSize * 0.5 + labelHalfPad > maxEdge, doorSize > 46 {
            doorSize -= 1
        }
        // Hard cap for NY body labels (labelHalfPad 42) — shrink door then radius on SE.
        while doorRadius + doorSize * 0.5 + labelHalfPad > maxEdge, doorSize > 46 {
            doorSize -= 1
        }
        while doorRadius + doorSize * 0.5 + labelHalfPad > maxEdge, doorRadius > 88 {
            doorRadius -= 1
        }
        hubSize = min(hubSize, max(108, (doorRadius - doorSize * 0.5 - minHubDoorGap) * 2)).rounded()

        let ringSize = max(doorRadius * 2 - 8, (designRingSize * (doorRadius / designDoorRadius)).rounded())
        let blockHeight = (doorRadius * 2 + doorSize + 52).rounded()
        let hubArtYNudge = (hubArtYNudgeDesign * (hubSize / designHubSize)).rounded()
        return (doorRadius, hubSize, doorSize, ringSize, blockHeight, hubArtYNudge)
    }

    // MARK: - Hub (face of family — no tap)

    private func hubView(hubSize: CGFloat, artYNudge: CGFloat) -> some View {
        // Decorative only: scroll passes through; family actions live on the card below.
        ZStack {
            Circle()
                .fill(Color.black.opacity(0.22))
                .frame(width: hubSize, height: hubSize)
            heroImage(hubSize: hubSize, artYNudge: artYNudge)
                .frame(width: hubSize, height: hubSize)
                .clipShape(Circle())
            Circle()
                .stroke(Color.secondaryGold.opacity(0.28), lineWidth: 1.5)
                .frame(width: hubSize, height: hubSize)
        }
        .allowsHitTesting(false)
        .shadow(color: Color.black.opacity(0.35), radius: 14, y: 8)
        .decorativePulse(
            delay: 0.15,
            isEnabled: layoutReady && !isDraggingOrbit && !reduceMotion
        )
        .accessibilityHidden(true)
        .accessibilityIdentifier("main_orbit_hero")
    }

    @ViewBuilder
    private func heroImage(hubSize: CGFloat, artYNudge: CGFloat) -> some View {
        if let name = Self.hubAssetCandidates.first(where: { UIImage(named: $0) != nil }),
           let img = UIImage(named: name) {
            // Start recipe: scaledToFit in the circle, then zoom so transparent padding
            // does not leave empty bands above/below the characters.
            Image(uiImage: img)
                .resizable()
                .scaledToFit()
                .scaleEffect(Self.hubArtFillScale)
                .offset(y: artYNudge)
                .frame(width: hubSize, height: hubSize)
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

    private func restOffset(for index: Int, count: Int, doorRadius: CGFloat) -> CGSize {
        guard count > 0 else { return .zero }
        // Start from top (-90° in standard math / 12 o'clock), clockwise.
        // Keep Double throughout — CGFloat×Darwin.cos is ambiguous on CI Xcode.
        let angle = (-Double.pi / 2) + (2 * Double.pi * Double(index) / Double(count))
        let r = Double(doorRadius)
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
                let dx = value.translation.width
                let dy = value.translation.height
                if orbitDragIsHorizontal == nil {
                    let dist = hypot(dx, dy)
                    guard dist >= 10 else { return }
                    // Lock once: mostly vertical → page scroll; else orbit (angular).
                    orbitDragIsHorizontal = abs(dx) >= abs(dy) * 1.05
                }
                guard orbitDragIsHorizontal == true else { return }

                // Angular delta around orbit center — finger along the arc moves
                // the ring the same way on top and bottom (raw +dx failed on lower arc).
                let w = measuredWidth > 1 ? measuredWidth : 390
                let live = Self.layoutMetrics(forWidth: w)
                let cx = Double(w * 0.5)
                let cy = Double(live.blockHeight * 0.5)
                let angle = Darwin.atan2(
                    Double(value.location.y) - cy,
                    Double(value.location.x) - cx
                )
                if let last = lastOrbitDragAngle {
                    var delta = angle - last
                    if delta > Double.pi { delta -= 2 * Double.pi }
                    if delta < -Double.pi { delta += 2 * Double.pi }
                    // SwiftUI y-down: positive atan2 delta matches clockwise door layout.
                    orbitRotationDegrees += delta * 180 / Double.pi
                }
                lastOrbitDragAngle = angle
            }
            .onEnded { value in
                if orbitDragIsHorizontal == true {
                    dragStartRotation = orbitRotationDegrees
                    AnalyticsManager.shared.trackEvent(
                        "main_orbit_rotate",
                        parameters: ["degrees": Int(orbitRotationDegrees.rounded())]
                    )
                }
                orbitDragIsHorizontal = nil
                lastOrbitDragAngle = nil
                _ = value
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
                        .font(AladdinFamilyType.caption(weight: .semibold))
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

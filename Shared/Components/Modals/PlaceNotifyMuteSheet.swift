import SwiftUI

/// Shared pause sheet — places / one place / driving. Dark navy cards like Notifications inbox.
struct PlaceNotifyMuteSheet: View {
    let initialScope: PlaceNotifyMuteScope
    let placeId: String?
    let placeName: String?

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var localizationManager: LocalizationManager
    @State private var scope: PlaceNotifyMuteScope
    @State private var showCustomDate = false
    @State private var customDate = Calendar.current.date(byAdding: .day, value: 3, to: Date()) ?? Date()

    init(
        initialScope: PlaceNotifyMuteScope = .allPlaces,
        placeId: String? = nil,
        placeName: String? = nil
    ) {
        self.initialScope = initialScope
        self.placeId = placeId
        self.placeName = placeName
        _scope = State(initialValue: initialScope)
    }

    var body: some View {
        NavigationView {
            ZStack {
                Color.backgroundDark.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        Text(localizationManager.localized("place_mute_title"))
                            .font(AladdinFamilyType.title3(weight: .bold))
                            .foregroundColor(.white)

                        if let placeName, !placeName.isEmpty, scope == .onePlace {
                            Text(placeName)
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.7))
                                .lineLimit(2)
                        }

                        scopeChips

                        if let until = PlaceNotifyMuteStore.activeUntil(scope: effectiveScope, placeId: placeId) {
                            Text(
                                String(
                                    format: localizationManager.localized("place_mute_until_fmt"),
                                    Self.shortDate(until)
                                )
                            )
                            .font(.caption)
                            .foregroundColor(.secondaryGold)
                        }

                        VStack(spacing: 8) {
                            ForEach(presetRows, id: \.self) { preset in
                                Button {
                                    apply(preset)
                                } label: {
                                    HStack {
                                        Text(localizationManager.localized(preset.titleKey))
                                            .font(.body.weight(.semibold))
                                            .foregroundColor(.white)
                                        Spacer()
                                        Image(systemName: preset == .clear ? "bell.fill" : "pause.circle.fill")
                                            .foregroundColor(.secondaryGold)
                                    }
                                    .padding(14)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(Color.white.opacity(0.08))
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if showCustomDate {
                            DatePicker(
                                "",
                                selection: $customDate,
                                in: Date()...,
                                displayedComponents: [.date, .hourAndMinute]
                            )
                            .datePickerStyle(.compact)
                            .labelsHidden()
                            .padding(.vertical, 4)

                            Button {
                                PlaceNotifyMuteStore.apply(
                                    scope: effectiveScope,
                                    placeId: placeId,
                                    preset: .custom,
                                    customUntil: customDate
                                )
                                HapticFeedback.notification(.success)
                                dismiss()
                            } label: {
                                Text(localizationManager.localized("common_done"))
                                    .font(.body.weight(.bold))
                                    .foregroundColor(.backgroundDark)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(Color.secondaryGold)
                                    .cornerRadius(10)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(Spacing.l)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(localizationManager.localized("common_cancel")) {
                        dismiss()
                    }
                    .foregroundColor(.secondaryGold)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var effectiveScope: PlaceNotifyMuteScope {
        if scope == .onePlace, (placeId ?? "").isEmpty {
            return .allPlaces
        }
        return scope
    }

    private var presetRows: [PlaceNotifyMutePreset] {
        [.hour1, .endOfDay, .days2, .week, .month, .custom, .clear]
    }

    private var scopeChips: some View {
        HStack(spacing: 8) {
            if placeId != nil {
                scopeChip(.onePlace, titleKey: "place_mute_this")
            }
            scopeChip(.allPlaces, titleKey: "place_mute_all")
            scopeChip(.driving, titleKey: "place_mute_driving")
        }
    }

    private func scopeChip(_ value: PlaceNotifyMuteScope, titleKey: String) -> some View {
        let on = scope == value
        return Button {
            scope = value
            HapticFeedback.selection()
        } label: {
            Text(localizationManager.localized(titleKey))
                .font(.caption.weight(.semibold))
                .foregroundColor(on ? Color.backgroundDark : .white)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    Capsule().fill(on ? Color.secondaryGold : Color.white.opacity(0.12))
                )
        }
        .buttonStyle(.plain)
    }

    private func apply(_ preset: PlaceNotifyMutePreset) {
        if preset == .custom {
            showCustomDate = true
            return
        }
        PlaceNotifyMuteStore.apply(
            scope: effectiveScope,
            placeId: placeId,
            preset: preset
        )
        HapticFeedback.notification(.success)
        dismiss()
    }

    private static func shortDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = .current
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: date)
    }
}

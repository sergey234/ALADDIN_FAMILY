import SwiftUI

/**
 * 👨‍👩‍👧‍👦 Family Notification Settings Modal
 * Модальное окно для настроек семейных уведомлений
 * Компонент: family_notification_manager
 */

struct FamilyNotificationSettingsModal: View {
    
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var localizationManager: LocalizationManager
    private let configurationService = ComponentConfigurationService.shared
    private let toastManager = ToastManager.shared
    
    @State private var channels: [String: Bool] = ["push": true, "email": false, "sms": false]
    @State private var frequency: String = "instant" // instant, daily, weekly
    @State private var quietHoursStart: String = "22:00"
    @State private var quietHoursEnd: String = "08:00"
    @State private var messageTemplates: [String: String] = [:]
    @State private var topicPriorities: [String: Int] = ["security": 1, "activity": 2, "rewards": 3]
    @State private var showPlaceMuteSheet = false
    @State private var placeMuteInitialScope: PlaceNotifyMuteScope = .allPlaces
    @State private var muteStatusTick = 0
    
    var body: some View {
        NavigationView {
            ZStack {
                LinearGradient.backgroundGradient
                    .ignoresSafeArea()
                
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: Spacing.l) {
                        // Channels
                        channelsSection

                        placeAndDrivingMuteSection
                        
                        // Frequency
                        frequencySection
                        
                        // Quiet Hours
                        quietHoursSection
                        
                        // Message Templates
                        templatesSection
                        
                        // Topic Priorities
                        prioritiesSection
                        
                        // Save Button
                        saveButton
                    }
                    .padding(Spacing.m)
                }
            }
            .navigationTitle(localizationManager.localized("component.family_notification_manager.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(localizationManager.localized("common_cancel")) {
                        dismiss()
                    }
                }
            }
        }
        .onAppear {
            loadSettings()
        }
        .onReceive(NotificationCenter.default.publisher(for: .placeNotifyMuteDidChange)) { _ in
            muteStatusTick &+= 1
        }
        .sheet(isPresented: $showPlaceMuteSheet) {
            PlaceNotifyMuteSheet(initialScope: placeMuteInitialScope)
                .environmentObject(localizationManager)
        }
    }

    private var placeAndDrivingMuteSection: some View {
        let _ = muteStatusTick
        return VStack(alignment: .leading, spacing: Spacing.m) {
            Text(localizationManager.localized("place_mute_settings_title"))
                .font(.title3)
                .foregroundColor(.textPrimary)

            Button {
                HapticFeedback.selection()
                placeMuteInitialScope = .allPlaces
                showPlaceMuteSheet = true
            } label: {
                muteManageRow(
                    title: localizationManager.localized("place_mute_settings_places"),
                    detail: PlaceNotifyMuteStore.activeUntil(scope: .allPlaces).map {
                        String(
                            format: localizationManager.localized("place_mute_active_fmt"),
                            Self.muteShortDate($0)
                        )
                    } ?? localizationManager.localized("place_mute_settings_places_sub")
                )
            }
            .buttonStyle(.plain)

            Button {
                HapticFeedback.selection()
                placeMuteInitialScope = .driving
                showPlaceMuteSheet = true
            } label: {
                muteManageRow(
                    title: localizationManager.localized("place_mute_settings_driving"),
                    detail: PlaceNotifyMuteStore.activeUntil(scope: .driving).map {
                        String(
                            format: localizationManager.localized("place_mute_active_fmt"),
                            Self.muteShortDate($0)
                        )
                    } ?? localizationManager.localized("place_mute_settings_driving_sub")
                )
            }
            .buttonStyle(.plain)
        }
        .padding(Spacing.m)
        .background(
            RoundedRectangle(cornerRadius: CornerRadius.large)
                .fill(Color.backgroundMedium.opacity(0.3))
        )
    }

    private func muteManageRow(title: String, detail: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundColor(.textPrimary)
                Text(detail)
                    .font(.caption)
                    .foregroundColor(.textSecondary)
            }
            Spacer()
            Text(localizationManager.localized("place_mute_settings_manage"))
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondaryGold)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.white.opacity(0.06))
        )
    }

    private static func muteShortDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = .current
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: date)
    }
    
    // MARK: - Sections
    
    private var channelsSection: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(localizationManager.localized("family_notifications_channels_title"))
                    .font(.title3)
                .foregroundColor(.textPrimary)
            
            VStack(spacing: Spacing.s) {
                Toggle(isOn: Binding(
                    get: { channels["push"] ?? false },
                    set: { channels["push"] = $0 }
                )) {
                    Text(localizationManager.localized("family_notifications_channel_push"))
                        .foregroundColor(.textPrimary)
                }
                .tint(.secondaryGold)
                Toggle(isOn: Binding(
                    get: { channels["email"] ?? false },
                    set: { channels["email"] = $0 }
                )) {
                    Text(localizationManager.localized("family_notifications_channel_email"))
                        .foregroundColor(.textPrimary)
                }
                .tint(.secondaryGold)
                Toggle(isOn: Binding(
                    get: { channels["sms"] ?? false },
                    set: { channels["sms"] = $0 }
                )) {
                    Text(localizationManager.localized("family_notifications_channel_sms"))
                        .foregroundColor(.textPrimary)
                }
                .tint(.secondaryGold)
            }
        }
        .padding(Spacing.m)
        .background(
            RoundedRectangle(cornerRadius: CornerRadius.large)
                .fill(Color.backgroundMedium.opacity(0.3))
        )
    }
    
    private var frequencySection: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(localizationManager.localized("family_notifications_frequency_title"))
                    .font(.title3)
                .foregroundColor(.textPrimary)
            
            // Q14: readable chips on dark — inactive light; active dark on white.
            HStack(spacing: Spacing.s) {
                frequencyChip("instant", title: localizationManager.localized("family_notifications_frequency_instant"))
                frequencyChip("daily", title: localizationManager.localized("family_notifications_frequency_daily"))
                frequencyChip("weekly", title: localizationManager.localized("family_notifications_frequency_weekly"))
            }
        }
        .padding(Spacing.m)
        .background(
            RoundedRectangle(cornerRadius: CornerRadius.large)
                .fill(Color.backgroundMedium.opacity(0.3))
        )
    }
    
    private func frequencyChip(_ id: String, title: String) -> some View {
        let selected = frequency == id
        return Button {
            HapticFeedback.selection()
            frequency = id
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundColor(selected ? Color.backgroundDark : Color.white.opacity(0.90))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(
                    Capsule()
                        .fill(selected ? Color.white : Color.white.opacity(0.14))
                )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("family_notifications_frequency_\(id)")
    }

    private var quietHoursSection: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(localizationManager.localized("family_notifications_quiet_hours_title"))
                    .font(.title3)
                .foregroundColor(.textPrimary)
            
            VStack(spacing: Spacing.s) {
                HStack {
                    Text(localizationManager.localized("family_notifications_quiet_hours_start"))
                        .font(.body)
                        .foregroundColor(.textPrimary)
                    Spacer()
                    TextField("22:00", text: $quietHoursStart)
                        .keyboardType(.numbersAndPunctuation)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 80)
                }
                
                HStack {
                    Text(localizationManager.localized("family_notifications_quiet_hours_end"))
                        .font(.body)
                        .foregroundColor(.textPrimary)
                    Spacer()
                    TextField("08:00", text: $quietHoursEnd)
                        .keyboardType(.numbersAndPunctuation)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 80)
                }
            }
        }
        .padding(Spacing.m)
        .background(
            RoundedRectangle(cornerRadius: CornerRadius.large)
                .fill(Color.backgroundMedium.opacity(0.3))
        )
    }
    
    private var templatesSection: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(localizationManager.localized("family_notifications_templates_title"))
                    .font(.title3)
                .foregroundColor(.textPrimary)
            
            VStack(spacing: Spacing.s) {
                ForEach(["security", "activity", "rewards"], id: \.self) { topic in
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(localizationManager.localized("family_notifications_template_\(topic)"))
                            .font(.body)
                            .foregroundColor(.textPrimary)
                        TextField(
                            localizationManager.localized("family_notifications_template_placeholder"),
                            text: Binding(
                                get: { messageTemplates[topic] ?? "" },
                                set: { messageTemplates[topic] = $0 }
                            )
                        )
                        .textFieldStyle(.roundedBorder)
                    }
                }
            }
        }
        .padding(Spacing.m)
        .background(
            RoundedRectangle(cornerRadius: CornerRadius.large)
                .fill(Color.backgroundMedium.opacity(0.3))
        )
    }
    
    private var prioritiesSection: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(localizationManager.localized("family_notifications_priorities_title"))
                    .font(.title3)
                .foregroundColor(.textPrimary)
            
            VStack(spacing: Spacing.s) {
                ForEach(["security", "activity", "rewards"], id: \.self) { topic in
                    HStack {
                        Text(localizationManager.localized("family_notifications_priority_\(topic)"))
                            .font(.body)
                            .foregroundColor(.textPrimary)
                        Spacer()
                        Stepper(
                            "",
                            value: Binding(
                                get: { topicPriorities[topic] ?? 1 },
                                set: { topicPriorities[topic] = $0 }
                            ),
                            in: 1...5
                        )
                    }
                }
            }
        }
        .padding(Spacing.m)
        .background(
            RoundedRectangle(cornerRadius: CornerRadius.large)
                .fill(Color.backgroundMedium.opacity(0.3))
        )
    }
    
    private var saveButton: some View {
        Button(action: saveSettings) {
            Text(localizationManager.localized("common_save"))
                .font(.bodyBold)
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding()
                .background(Color.primaryBlue)
                .cornerRadius(CornerRadius.medium)
        }
    }
    
    // MARK: - Methods
    
    // ✅ Загрузка настроек при открытии
    private func loadSettings() {
        SyncEngine.shared.publish(domain: .settings, operation: "family_notifications_modal_load_start", state: .syncing)
        Task {
            do {
                let config = try await configurationService.getConfiguration(for: "family_notification_manager")
                if let settings = config.additionalSettings {
                    if let value = settings["channels"]?.value as? [String: Bool] {
                        channels = value
                    }
                    if let value = settings["frequency"]?.value as? String {
                        frequency = value
                    }
                    if let value = settings["quietHoursStart"]?.value as? String {
                        quietHoursStart = value
                    }
                    if let value = settings["quietHoursEnd"]?.value as? String {
                        quietHoursEnd = value
                    }
                    if let value = settings["messageTemplates"]?.value as? [String: String] {
                        messageTemplates = value
                    }
                    if let value = settings["topicPriorities"]?.value as? [String: Int] {
                        topicPriorities = value
                    }
                }
                SyncEngine.shared.publish(domain: .settings, operation: "family_notifications_modal_load_complete", state: .synced)
            } catch {
                print("⚠️ FamilyNotificationSettingsModal: Ошибка загрузки настроек: \(error)")
                SyncEngine.shared.publish(domain: .settings, operation: "family_notifications_modal_load_local", state: .local)
            }
        }
    }
    
    // ✅ Сохранение настроек через ComponentConfigurationService
    private func saveSettings() {
        SyncEngine.shared.publish(domain: .settings, operation: "family_notifications_modal_save_start", state: .syncing)
        Task {
            do {
                // Получить текущий статус компонента
                let isComponentEnabled = await MainActor.run {
                    ComponentStatusService.shared.getComponentEnabledStatus(componentId: "family_notification_manager")
                }
                
                let config = ComponentConfiguration(
                    isEnabled: isComponentEnabled,
                    priority: .normal,
                    additionalSettings: [
                        "channels": AnyCodable(channels),
                        "frequency": AnyCodable(frequency),
                        "quietHoursStart": AnyCodable(quietHoursStart),
                        "quietHoursEnd": AnyCodable(quietHoursEnd),
                        "messageTemplates": AnyCodable(messageTemplates),
                        "topicPriorities": AnyCodable(topicPriorities)
                    ]
                )
                
                try await configurationService.saveConfiguration(
                    componentId: "family_notification_manager",
                    configuration: config
                )
                
                await MainActor.run {
                    SecuritySettingsFeedback.saved(toast: toastManager)
                    dismiss()
                }
                SyncEngine.shared.publish(domain: .settings, operation: "family_notifications_modal_save_complete", state: .synced)
            } catch {
                await MainActor.run {
                    SecuritySettingsFeedback.savedLocal(toast: toastManager)
                    dismiss()
                }
                SyncEngine.shared.publish(domain: .settings, operation: "family_notifications_modal_save_error", state: .error(error.localizedDescription))
            }
        }
    }
}


import SwiftUI
import UIKit

/**
 * 🔔 Notification Settings Screen
 * Экран настроек уведомлений
 * Управление типами и настройками уведомлений
 */

struct NotificationSettingsScreen: View {
    
    // MARK: - Properties
    
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var navigationManager: NavigationManager
    @EnvironmentObject private var notificationManager: NotificationManager
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    // ✅ ИСПРАВЛЕНО: Заменено @State на @AppStorage для всех 12 тумблеров
    @AppStorage("notification_security_enabled") private var securityEnabled: Bool = true
    @AppStorage("notification_family_enabled") private var familyEnabled: Bool = true
    @AppStorage("notification_network_protection_enabled") private var networkProtectionEnabled: Bool = true
    @AppStorage("notification_ai_enabled") private var aiEnabled: Bool = true
    @AppStorage("notification_bypass_enabled") private var bypassEnabled: Bool = true
    @AppStorage("notification_sound_enabled") private var soundEnabled: Bool = true
    @AppStorage("notification_badge_enabled") private var badgeEnabled: Bool = true
    @AppStorage("notification_quiet_mode_enabled") private var quietModeEnabled: Bool = false
    @AppStorage("notification_important_only_mode") private var importantOnlyMode: Bool = false
    @AppStorage("notification_do_not_disturb_mode") private var doNotDisturbMode: Bool = false
    @AppStorage("notification_high_priority_only") private var highPriorityOnly: Bool = false
    @AppStorage("notification_quiet_hours_enabled") private var quietHoursEnabled: Bool = false
    
    // Дополнительные настройки (не тумблеры, но нужны для сохранения)
    @AppStorage("notification_quiet_hours_start") private var quietHoursStart: String = "22:00"
    @AppStorage("notification_quiet_hours_end") private var quietHoursEnd: String = "08:00"
    @AppStorage("notification_max_per_hour") private var maxNotificationsPerHour: Int = 10
    @AppStorage("notification_max_per_hour_enabled") private var maxNotificationsPerHourEnabled: Bool = false
    
    // doNotDisturbUntil сохраняется через UserDefaults как timestamp
    @State private var doNotDisturbUntil: Date? = nil
    @State private var showPlaceMuteSheet = false
    @State private var placeMuteInitialScope: PlaceNotifyMuteScope = .allPlaces
    @State private var muteStatusTick = 0
    
    private func setDoNotDisturbUntil(_ date: Date?) {
        doNotDisturbUntil = date
        if let date = date {
            UserDefaults.standard.set(date.timeIntervalSince1970, forKey: "notification_do_not_disturb_until")
        } else {
            UserDefaults.standard.removeObject(forKey: "notification_do_not_disturb_until")
        }
        syncToNotificationManager()
    }
    
    private func loadDoNotDisturbUntil() {
        let timestamp = UserDefaults.standard.double(forKey: "notification_do_not_disturb_until")
        if timestamp > 0 {
            doNotDisturbUntil = Date(timeIntervalSince1970: timestamp)
        } else {
            doNotDisturbUntil = nil
        }
    }
    
    // MARK: - Body
    
    var body: some View {
        ZStack {
            // Background
            StormMeshBackground(variant: .neutral)
                .ignoresSafeArea()
            
            VStack(spacing: 0) {
                // Navigation Bar
                ALADDINNavigationBar(
                    title: localizationManager.localized("notification_settings_nav_title"),
                    subtitle: localizationManager.localized("notification_settings_nav_subtitle"),
                    showBackButton: true,
                    showProfileButton: false,
                    showListButton: false,
                    onBack: {
                        // ✅ ГИБРИДНЫЙ ПОДХОД: dismiss() как основной механизм + синхронизация NavigationManager
                        // dismiss() - использует встроенный механизм SwiftUI, работает надёжно
                        dismiss()
                        
                        // Дополнительно синхронизируем NavigationManager для корректной работы стека
                        DispatchQueue.main.async {
                            if navigationManager.canGoBack {
                                navigationManager.goBack()
                            }
                        }
                    }
                )
                
                // Settings List
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 20) {
                        // First screen: why silent + test (was easy to miss at the bottom)
                        notificationDeliveryHelpSection

                        // Notification Types
                        notificationTypesSection

                        // Phase A — places / driving pause (history still written)
                        placeAndDrivingMuteSection
                        
                        // Sound & Badge
                        soundAndBadgeSection
                        
                        // Новые режимы
                        advancedModesSection
                        
                        // Quiet Hours
                        quietHoursSection

#if DEBUG
                        // QA тест-секция для проверки end-to-end цепочки уведомлений
                        qaSmokeSection
                        realProductScenariosSection
                        preflightChecklistSection
#endif
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 20)
                    .padding(.bottom, 40)
                }
            }
        }
        .onAppear {
            // ✅ ИСПРАВЛЕНО: Загружаем настройки из NotificationManager и синхронизируем с @AppStorage
            let loadedSettings = notificationManager.notificationSettings
            
            // Загружаем doNotDisturbUntil из UserDefaults
            loadDoNotDisturbUntil()
            
            // Синхронизируем только если значения в UserDefaults пустые (первый запуск)
            if UserDefaults.standard.object(forKey: "notification_security_enabled") == nil {
                securityEnabled = loadedSettings.securityEnabled
                familyEnabled = loadedSettings.familyEnabled
                networkProtectionEnabled = loadedSettings.networkProtectionEnabled
                aiEnabled = loadedSettings.aiEnabled
                bypassEnabled = loadedSettings.bypassEnabled
                soundEnabled = loadedSettings.soundEnabled
                badgeEnabled = loadedSettings.badgeEnabled
                quietModeEnabled = loadedSettings.quietModeEnabled
                importantOnlyMode = loadedSettings.importantOnlyMode
                doNotDisturbMode = loadedSettings.doNotDisturbMode
                doNotDisturbUntil = loadedSettings.doNotDisturbUntil
                highPriorityOnly = loadedSettings.highPriorityOnly
                quietHoursEnabled = loadedSettings.quietHoursEnabled
                quietHoursStart = loadedSettings.quietHoursStart
                quietHoursEnd = loadedSettings.quietHoursEnd
                maxNotificationsPerHour = loadedSettings.maxNotificationsPerHour ?? 10
                maxNotificationsPerHourEnabled = loadedSettings.maxNotificationsPerHour != nil
            }
            
            // Синхронизируем обратно в NotificationManager
            syncToNotificationManager()
        }
        .onChange(of: securityEnabled) { _ in syncToNotificationManager() }
        .onChange(of: familyEnabled) { _ in syncToNotificationManager() }
        .onChange(of: networkProtectionEnabled) { _ in syncToNotificationManager() }
        .onChange(of: aiEnabled) { _ in syncToNotificationManager() }
        .onChange(of: bypassEnabled) { _ in syncToNotificationManager() }
        .onChange(of: soundEnabled) { _ in syncToNotificationManager() }
        .onChange(of: badgeEnabled) { _ in syncToNotificationManager() }
        .onChange(of: quietModeEnabled) { _ in syncToNotificationManager() }
        .onChange(of: importantOnlyMode) { _ in syncToNotificationManager() }
        .onChange(of: doNotDisturbMode) { _ in syncToNotificationManager() }
        .onChange(of: highPriorityOnly) { _ in syncToNotificationManager() }
        .onChange(of: quietHoursEnabled) { _ in syncToNotificationManager() }
        .onChange(of: quietHoursStart) { _ in syncToNotificationManager() }
        .onChange(of: quietHoursEnd) { _ in syncToNotificationManager() }
        .onChange(of: maxNotificationsPerHour) { _ in syncToNotificationManager() }
        .onChange(of: maxNotificationsPerHourEnabled) { _ in syncToNotificationManager() }
        .onDisappear {
            // Финальное сохранение при закрытии
            syncToNotificationManager()
        }
        .onReceive(NotificationCenter.default.publisher(for: .placeNotifyMuteDidChange)) { _ in
            muteStatusTick &+= 1
        }
        .sheet(isPresented: $showPlaceMuteSheet) {
            PlaceNotifyMuteSheet(initialScope: placeMuteInitialScope)
                .environmentObject(localizationManager)
        }
    }

    // MARK: - Places / driving mute (Phase A)

    private var placeAndDrivingMuteSection: some View {
        let _ = muteStatusTick
        return VStack(alignment: .leading, spacing: 16) {
            Text(localizationManager.localized("place_mute_settings_title"))
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)

            VStack(spacing: 12) {
                muteStatusRow(
                    title: localizationManager.localized("place_mute_settings_places"),
                    subtitle: placesMuteSubtitle,
                    icon: "mappin.and.ellipse"
                ) {
                    placeMuteInitialScope = .allPlaces
                    showPlaceMuteSheet = true
                }

                muteStatusRow(
                    title: localizationManager.localized("place_mute_settings_driving"),
                    subtitle: drivingMuteSubtitle,
                    icon: "car.fill"
                ) {
                    placeMuteInitialScope = .driving
                    showPlaceMuteSheet = true
                }
            }
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.white.opacity(0.1))
        )
    }

    private var placesMuteSubtitle: String {
        if let until = PlaceNotifyMuteStore.activeUntil(scope: .allPlaces) {
            return String(
                format: localizationManager.localized("place_mute_active_fmt"),
                Self.muteShortDate(until)
            )
        }
        return localizationManager.localized("place_mute_settings_places_sub")
    }

    private var drivingMuteSubtitle: String {
        if let until = PlaceNotifyMuteStore.activeUntil(scope: .driving) {
            return String(
                format: localizationManager.localized("place_mute_active_fmt"),
                Self.muteShortDate(until)
            )
        }
        return localizationManager.localized("place_mute_settings_driving_sub")
    }

    private func muteStatusRow(
        title: String,
        subtitle: String,
        icon: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            HapticFeedback.selection()
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 20))
                    .foregroundColor(.secondaryGold)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.semibold))
                        .foregroundColor(.white)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.7))
                        .multilineTextAlignment(.leading)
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
        .buttonStyle(.plain)
    }

    private static func muteShortDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = .current
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: date)
    }
    
    // MARK: - Notification Types Section
    
    private var notificationTypesSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(localizationManager.localized("notification_settings_types_title"))
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)
            
            VStack(spacing: 12) {
                NotificationToggle(
                    title: localizationManager.localized("notification_type_security_title"),
                    subtitle: localizationManager.localized("notification_type_security_subtitle"),
                    icon: "🛡️",
                    isOn: $securityEnabled
                )
                
                NotificationToggle(
                    title: localizationManager.localized("notification_type_family_title"),
                    subtitle: localizationManager.localized("notification_type_family_subtitle"),
                    icon: "👨‍👩‍👧‍👦",
                    isOn: $familyEnabled
                )
                
                NotificationToggle(
                    title: localizationManager.localized("notification_type_ai_title"),
                    subtitle: localizationManager.localized("notification_type_ai_subtitle"),
                    icon: "🤖",
                    isOn: $aiEnabled
                )
                
                NotificationToggle(
                    title: localizationManager.localized("notification_type_bypass_title"),
                    subtitle: localizationManager.localized("notification_type_bypass_subtitle"),
                    icon: "🚨",
                    isOn: $bypassEnabled
                )
            }
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.white.opacity(0.1))
        )
    }
    
    // MARK: - Sound & Badge Section
    
    private var soundAndBadgeSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(localizationManager.localized("notification_settings_sound_badge_title"))
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)
            
            VStack(spacing: 12) {
                NotificationToggle(
                    title: localizationManager.localized("notification_sound_title"),
                    subtitle: localizationManager.localized("notification_sound_subtitle"),
                    icon: "🔊",
                    isOn: $soundEnabled
                )
                
                NotificationToggle(
                    title: localizationManager.localized("notification_badge_title"),
                    subtitle: localizationManager.localized("notification_badge_subtitle"),
                    icon: "🔴",
                    isOn: $badgeEnabled
                )
                
                // Тихий режим
                NotificationToggle(
                    title: localizationManager.localized("notification_quiet_mode_title"),
                    subtitle: localizationManager.localized("notification_quiet_mode_subtitle"),
                    icon: "🔇",
                    isOn: $quietModeEnabled
                )
            }
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.white.opacity(0.1))
        )
    }
    
    // MARK: - Advanced Modes Section
    
    private var advancedModesSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(localizationManager.localized("notification_settings_advanced_modes_title"))
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)
            
            VStack(spacing: 12) {
                // Режим "Только важные"
                NotificationToggle(
                    title: localizationManager.localized("notification_important_only_title"),
                    subtitle: localizationManager.localized("notification_important_only_subtitle"),
                    icon: "🎯",
                    isOn: $importantOnlyMode
                )
                
                // Режим "Не беспокоить"
                VStack(alignment: .leading, spacing: 8) {
                    NotificationToggle(
                        title: localizationManager.localized("notification_dnd_title"),
                        subtitle: localizationManager.localized("notification_dnd_subtitle"),
                        icon: "🔕",
                        isOn: $doNotDisturbMode
                    )
                    
                    if doNotDisturbMode {
                        DatePicker(
                            localizationManager.localized("notification_dnd_until"),
                            selection: Binding(
                                get: { doNotDisturbUntil ?? Date().addingTimeInterval(3600) },
                                set: { setDoNotDisturbUntil($0) }
                            ),
                            displayedComponents: [.date, .hourAndMinute]
                        )
                        .datePickerStyle(.compact)
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color.white.opacity(0.2))
                        )
                    }
                }
                
                // Только высокий приоритет
                NotificationToggle(
                    title: localizationManager.localized("notification_high_priority_title"),
                    subtitle: localizationManager.localized("notification_high_priority_subtitle"),
                    icon: "⭐",
                    isOn: $highPriorityOnly
                )
                
                // Ограничение частоты
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .center, spacing: 12) {
                        Text(localizationManager.localized("notification_settings_rate_limit_title"))
                            .font(.system(size: 16, weight: .medium))
                            .foregroundColor(.white)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                        
                        Spacer()
                        
                        // ✅ УНИФИЦИРОВАНО: Используем ALADDINToggle с размером 40 для соответствия дизайну карточек родительского контроля
                        ALADDINToggle(isOn: Binding(
                            get: { maxNotificationsPerHourEnabled },
                            set: { enabled in
                                maxNotificationsPerHourEnabled = enabled
                                if !enabled {
                                    maxNotificationsPerHour = 0
                                } else if maxNotificationsPerHour == 0 {
                                    maxNotificationsPerHour = 10
                                }
                            }
                        ), size: 40)
                    }
                    
                    if maxNotificationsPerHourEnabled && maxNotificationsPerHour > 0 {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(String(format: localizationManager.localized("notification_rate_limit_value"), maxNotificationsPerHour))
                                .font(.system(size: 12))
                                .foregroundColor(.white.opacity(0.8))
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.leading)
                            
                            Stepper(
                                "",
                                value: $maxNotificationsPerHour,
                                in: 1...60,
                                step: 1
                            )
                            .labelsHidden()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color.white.opacity(0.1))
                        )
                    }
                }
            }
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.white.opacity(0.1))
        )
    }
    
    // MARK: - Quiet Hours Section
    
    private var quietHoursSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(localizationManager.localized("notification_settings_quiet_hours_title"))
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)
            
            VStack(spacing: 12) {
                NotificationToggle(
                    title: localizationManager.localized("notification_quiet_hours_enable_title"),
                    subtitle: localizationManager.localized("notification_quiet_hours_enable_subtitle"),
                    icon: "🌙",
                    isOn: $quietHoursEnabled
                )
                
                if quietHoursEnabled {
                    VStack(spacing: 8) {
                        DatePicker(
                            localizationManager.localized("notification_settings_quiet_hours_start"),
                            selection: Binding(
                                get: { Self.dateFromQuietTimeString(quietHoursStart) },
                                set: { quietHoursStart = Self.quietTimeString(from: $0) }
                            ),
                            displayedComponents: .hourAndMinute
                        )
                        .datePickerStyle(.compact)
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color.white.opacity(0.2))
                        )
                        .accessibilityIdentifier("notification_quiet_hours_start_picker")

                        DatePicker(
                            localizationManager.localized("notification_settings_quiet_hours_end"),
                            selection: Binding(
                                get: { Self.dateFromQuietTimeString(quietHoursEnd) },
                                set: { quietHoursEnd = Self.quietTimeString(from: $0) }
                            ),
                            displayedComponents: .hourAndMinute
                        )
                        .datePickerStyle(.compact)
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color.white.opacity(0.2))
                        )
                        .accessibilityIdentifier("notification_quiet_hours_end_picker")
                    }
                    .padding(.top, 8)
                }
            }
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.white.opacity(0.1))
        )
    }

    // MARK: - Delivery help (why “on but silent”)

    private var notificationDeliveryHelpSection: some View {
        let checks: [(String, Bool)] = [
            (localizationManager.localized("notification_help_check_ios"), notificationManager.isAuthorized),
            (localizationManager.localized("notification_help_check_dnd"), !doNotDisturbMode),
            (localizationManager.localized("notification_help_check_important"), !importantOnlyMode),
            (localizationManager.localized("notification_help_check_quiet"), !quietHoursEnabled),
            (localizationManager.localized("notification_help_check_quiet_mode"), !quietModeEnabled),
        ]

        return VStack(alignment: .leading, spacing: 12) {
            Text(localizationManager.localized("notification_help_title"))
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(.white)

            Text(localizationManager.localized("notification_help_subtitle"))
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)

            ForEach(Array(checks.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 8) {
                    Image(systemName: item.1 ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundColor(item.1 ? .green : .orange)
                    Text(item.0)
                        .font(.system(size: 14))
                        .foregroundColor(.white)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Button {
                HapticFeedback.impact(.light)
                notificationManager.sendSoftTestNotification()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "bell.badge")
                    Text(localizationManager.localized("notification_help_test_button"))
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.blue.opacity(0.65))
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("notification_help_test_button")
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.white.opacity(0.1))
        )
    }

#if DEBUG
    private var qaSmokeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("QA Smoke — user kinds (без VPN)")
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(.white)

            Text("Только typeKey для семьи. VPN/«защита сети» в матрице нет. Каждый баннер → NotificationManager.")
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)

            userNeededNotNeededLists

            if doNotDisturbMode || importantOnlyMode || highPriorityOnly {
                Text("Сейчас фильтры ON — часть баннеров может не показаться. Для smoke выключите DND / Important / High priority.")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                HapticFeedback.impact(.medium)
                notificationManager.sendQATestThreatNotification()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text("Сгенерировать тестовую угрозу")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.red.opacity(0.65))
                )
            }
            .buttonStyle(.plain)

            Button {
                HapticFeedback.impact(.medium)
                NotificationSmokeKind.fireAllSequentially(gapSeconds: 2.5)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "square.stack.3d.up.fill")
                    Text("Прогнать все \(NotificationSmokeKind.allCases.count) типов (по 2.5 сек)")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.purple.opacity(0.65))
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("notification_smoke_fire_all")

            ForEach(NotificationSmokeKind.allCases) { kind in
                Button {
                    HapticFeedback.selection()
                    kind.fireSmoke()
                } label: {
                    HStack {
                        Text("#\(kind.number) \(kind.localizedTitle(localizationManager))\(kind.isUserFacing ? "" : " · DEBUG")")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.white)
                            .multilineTextAlignment(.leading)
                        Spacer()
                        Text(kind.typeKey)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(.white.opacity(0.55))
                    }
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("notification_smoke_\(kind.rawValue)")
            }
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.white.opacity(0.1))
        )
    }

    private var userNeededNotNeededLists: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Нужно пользователям (\(NotificationSmokeKind.userFacingKinds.count))")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.green.opacity(0.95))
            Text(NotificationSmokeKind.userFacingKinds.map { "\($0.number).\($0.typeKey)" }.joined(separator: " · "))
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.white.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)

            Text("Не в user matrix")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.orange.opacity(0.95))
            Text("soft_test (только диагностика) · VPN/network_protection — убраны · APNs remote — отдельный этап · biometric toggle — не семейное событие")
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.black.opacity(0.25))
        )
    }

    private var realProductScenariosSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Реальные сценарии (прод-путь)")
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(.white)

            Text("Не smoke-матрица: вызывают те же API, что продукт (WindDown / чат / ScanScheduler → NotificationManager).")
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)

            Button {
                HapticFeedback.impact(.light)
                Task {
                    await WindDownScheduler.shared.fireTestNotification()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "moon.zzz.fill")
                    Text("1. Перед сном (как «Проверить напоминание»)")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.indigo.opacity(0.65))
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("notification_real_wind_down")

            Button {
                HapticFeedback.impact(.light)
                PushNotificationService.shared.sendChatNotification(
                    message: "Проверка прод-пути семейного чата",
                    sender: "QA",
                    familyId: nil
                )
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "bubble.left.and.bubble.right.fill")
                    Text("2. Семейный чат → PushNotificationService → NM")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.teal.opacity(0.65))
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("notification_real_family_chat")

            Button {
                HapticFeedback.impact(.light)
                // Same product API ScanScheduler uses after unify (avoid target/scope coupling).
                notificationManager.sendAntivirusScanCompleteNotification(threatsFound: 1)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "shield.lefthalf.filled")
                    Text("3. Антивирус скан (итог) → NM")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.orange.opacity(0.65))
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("notification_real_scan_complete")
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.white.opacity(0.1))
        )
    }

    private var preflightChecklistSection: some View {
        let checks: [(String, Bool)] = [
            ("Разрешение iOS Notifications", notificationManager.isAuthorized),
            ("Do Not Disturb выключен", !doNotDisturbMode),
            ("Important Only выключен", !importantOnlyMode),
            ("High Priority Only выключен", !highPriorityOnly),
            ("Rate Limit выключен", !maxNotificationsPerHourEnabled),
            ("Quiet Hours выключены", !quietHoursEnabled)
        ]
        let allPassed = checks.allSatisfy { $0.1 }

        return VStack(alignment: .leading, spacing: 12) {
            Text("Preflight перед E2E")
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(.white)

            Text("Перед проверкой цепочки убедитесь, что все пункты зелёные.")
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.8))

            ForEach(Array(checks.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 8) {
                    Image(systemName: item.1 ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundColor(item.1 ? .green : .red)
                    Text(item.0)
                        .font(.system(size: 14))
                        .foregroundColor(.white)
                }
            }

            HStack(spacing: 8) {
                Circle()
                    .fill(allPassed ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)
                Text(allPassed ? "Готово к E2E smoke" : "Есть блокирующие настройки")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white.opacity(0.9))
            }
            .padding(.top, 4)

            if !notificationManager.isAuthorized {
                Button {
                    HapticFeedback.impact(.light)
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    Text("Открыть настройки iOS")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 10)
                                .fill(Color.blue.opacity(0.7))
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.white.opacity(0.1))
        )
    }
#endif
    
    // MARK: - Helper Methods
    
    /// Синхронизирует @AppStorage значения с NotificationManager
    private func syncToNotificationManager() {
        var updatedSettings = NotificationSettings()
        updatedSettings.securityEnabled = securityEnabled
        updatedSettings.familyEnabled = familyEnabled
        updatedSettings.networkProtectionEnabled = networkProtectionEnabled
        updatedSettings.aiEnabled = aiEnabled
        updatedSettings.bypassEnabled = bypassEnabled
        updatedSettings.soundEnabled = soundEnabled
        updatedSettings.badgeEnabled = badgeEnabled
        updatedSettings.quietModeEnabled = quietModeEnabled
        updatedSettings.importantOnlyMode = importantOnlyMode
        updatedSettings.doNotDisturbMode = doNotDisturbMode
        updatedSettings.doNotDisturbUntil = doNotDisturbUntil
        updatedSettings.highPriorityOnly = highPriorityOnly
        updatedSettings.quietHoursEnabled = quietHoursEnabled
        updatedSettings.quietHoursStart = quietHoursStart
        updatedSettings.quietHoursEnd = quietHoursEnd
        updatedSettings.maxNotificationsPerHour = maxNotificationsPerHourEnabled ? maxNotificationsPerHour : nil
        
        notificationManager.updateNotificationSettings(updatedSettings)
    }

    /// QA-02: DatePicker ↔ "HH:mm" storage.
    private static func quietTimeString(from date: Date) -> String {
        let cal = Calendar.current
        let h = cal.component(.hour, from: date)
        let m = cal.component(.minute, from: date)
        return String(format: "%02d:%02d", h, m)
    }

    private static func dateFromQuietTimeString(_ raw: String) -> Date {
        let parts = raw.split(separator: ":").compactMap { Int($0) }
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = parts.first ?? 22
        comps.minute = parts.count > 1 ? parts[1] : 0
        return Calendar.current.date(from: comps) ?? Date()
    }
    
}

// MARK: - Notification Toggle

struct NotificationToggle: View {
    let title: String
    let subtitle: String
    let icon: String
    @Binding var isOn: Bool
    
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(icon)
                .font(.system(size: 20))
                .frame(width: 28, alignment: .leading)
            
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.white)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                    .allowsTightening(false)
                
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.7))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                    .allowsTightening(false)
            }
            
            Spacer(minLength: 8)
            
            // ✅ УНИФИЦИРОВАНО: Используем ALADDINToggle с размером 40 для соответствия дизайну карточек родительского контроля
            ALADDINToggle(isOn: $isOn, size: 40)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Preview

#if DEBUG
struct NotificationSettingsScreen_Previews: PreviewProvider {
    static var previews: some View {
        NotificationSettingsScreen()
            .environmentObject(NotificationManager.shared)
    }
}
#endif

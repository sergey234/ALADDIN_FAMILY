import SwiftUI
import Combine

// Master Logger for UI logging
private let logger = MasterLogger.shared

// AppCoordinator is accessed via shared instance

// Spacing is imported from Shared/Styles/Spacing.swift

typealias Language = String

/// ⚙️ Settings Screen - MVVM ВЕРСИЯ БЕЗ КРАШЕЙ
/// Экран настроек - управление приложением и профилем
/// Источник дизайна: /mobile/wireframes/05_settings_screen.html
struct SettingsScreen: View {
    private enum HomeChatDefaultMode: String, CaseIterable {
        case family
        case ai
        case last
        case smart

        func localizedTitle(_ localizationManager: LocalizationManager) -> String {
            switch self {
            case .family: return localizationManager.localized("settings_home_chat_mode_family")
            case .ai: return localizationManager.localized("settings_home_chat_mode_ai")
            case .last: return localizationManager.localized("settings_home_chat_mode_last")
            case .smart: return localizationManager.localized("settings_home_chat_mode_smart")
            }
        }
    }

    @StateObject private var viewModel: SettingsViewModel
    /// Singleton: только наблюдаем, не владеем через @StateObject (избегаем лишних objectWillChange / lock contention).
    @ObservedObject private var syncEngine = SyncEngine.shared
    @EnvironmentObject private var navigationManager: NavigationManager
    @EnvironmentObject private var localizationManager: LocalizationManager
    @State private var showVoiceNotesScreen: Bool = false
    @State private var showCallsHubScreen: Bool = false

    #if DEBUG
    @State private var showCrashLogsView: Bool = false
    #endif
    @State private var showConsentManageSheet: Bool = false
    @AppStorage("home_chat_default_mode") private var homeChatDefaultModeRaw: String = HomeChatDefaultMode.last.rawValue
    @AppStorage(AppConfig.UserDefaultsKeys.aiDataSharingEnabled) private var aiDataSharingEnabled: Bool = false
    @AppStorage("personal_data_consent_accepted") private var consentAcceptedStorage: Bool = false
    @AppStorage("personal_data_consent_date") private var consentDateStorage: String = ""
    /// Icons A/B preview: legacy | aliveBlue | aliveBlack (wave1 G1).
    @AppStorage(AliveIconDiscStyle.storageKey) private var iconDiscStyleRaw: String = AliveIconDiscStyle.defaultStyle.rawValue
    @State private var showConsentRevokeAlert: Bool = false

    // ✅ BUILD 100: Убран testLogger из struct - логирование перемещено в .onAppear
    // Это предотвращает избыточное логирование при пересоздании View

    // Конструктор с dependency injection
    init(viewModel: SettingsViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    // Удобный конструктор для создания с mock сервисами
    init() {
        let viewModel = SettingsViewModel()
        _viewModel = StateObject(wrappedValue: viewModel)
    }
    
    // MARK: - Environment

    @Environment(\.dismiss) private var dismiss

    private var settingsSyncState: SyncState {
        syncEngine.latestStateByDomain[.settings] ?? .idle
    }

    private var settingsSyncStatusTitle: String {
        settingsSyncState.localizedTitle(using: localizationManager)
    }

    private var settingsSyncStatusColor: Color {
        settingsSyncState.statusColor
    }

    // MARK: - UI Sections

    private var navigationHeader: some View {
        ALADDINNavigationBar(
            title: viewModel.localizedStrings.settingsTitle,
            subtitle: viewModel.localizedStrings.settingsSubtitle,
            showBackButton: true,
            onBack: {
                // Стек: Main → Simple → Settings → Назад = Simple (не форсировать Main).
                navigationManager.goBackToPreviousScreen(reason: "settings_back")
            }
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(viewModel.localizedStrings.settingsAccessibilityNavbar)
    }
    
    private var profileSection: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(viewModel.localizedStrings.profileSection)
                .font(AladdinFamilyType.title2())
                .foregroundColor(.textPrimary)
                .padding(.bottom, Spacing.xs)
                .accessibilityAddTraits(.isHeader)

            // Profile Card
            VStack(spacing: Spacing.m) {
                    // Avatar and Name
            HStack(spacing: Spacing.m) {
                        ZStack {
                Circle()
                                .fill(Color.blue.opacity(0.2))
                    .frame(width: 60, height: 60)

                        Text(userInitial)
                                .font(.title)
                                .fontWeight(.bold)
                                .foregroundColor(.blue)
                        }
                        .accessibilityLabel(viewModel.localizedStrings.profileAvatarAccessibility)
                
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(userName)
                                .font(.headline)
                                .foregroundColor(.textPrimary)
                                .accessibilityLabel(String(format: viewModel.localizedStrings.profileNameAccessibilityFormat, userName))
                    
                    Text(userAlias)
                                .font(.subheadline)
                                .foregroundColor(.textSecondary)
                                .accessibilityLabel(String(format: viewModel.localizedStrings.profileEmailAccessibilityFormat, userAlias))

                            Text(viewModel.localizedStrings.profileStatus)
                        .font(.caption)
                                .foregroundColor(.textSecondary)
                                .accessibilityLabel(String(format: viewModel.localizedStrings.profileStatusAccessibilityFormat, viewModel.localizedStrings.profileStatus))
                }
                
                Spacer()
                    }
                
                    // Edit Button
                Button(action: {
                        HapticFeedback.selection()
                        print("🧪 DIRECT PRINT: Edit Profile button tapped")
                        logger.buttonTap("Edit Profile", screen: "Settings")
                        print("🧪 DIRECT PRINT: Logger called for Edit Profile")
                        viewModel.showProfileEdit = true
                    }) {
                        HStack {
                            Text(viewModel.localizedStrings.settingsProfileEditAccessibility)
                                .fontWeight(.medium)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .foregroundColor(.textSecondary)
                        }
                        .foregroundColor(.textPrimary)
                        .padding(.vertical, Spacing.s)
                    }
                    .accessibilityLabel(viewModel.localizedStrings.settingsProfileEditAccessibility)
                }
            .padding(Spacing.m)
            .stormGlassCard(cornerRadius: 12)
        }
    }

    private var userInitial: String {
        viewModel.displayName.isEmpty ? "?" : String(viewModel.displayName.prefix(1).uppercased())
    }

    private var userName: String {
        viewModel.displayName.isEmpty ? viewModel.localizedStrings.profileNamePlaceholder : viewModel.displayName
    }

    private var userAlias: String {
        viewModel.displayAlias.isEmpty ? viewModel.localizedStrings.profileEmailPlaceholder : viewModel.displayAlias
    }

    private var securitySection: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(viewModel.localizedStrings.securitySection)
                .font(AladdinFamilyType.title2())
                .foregroundColor(.textPrimary)
                .padding(.bottom, Spacing.xs)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                if !AppStoreBuildPolicy.isAppStoreBuild {
                    settingRow(
                        icon: "shield.fill",
                        title: viewModel.localizedStrings.networkProtectionProtection,
                        subtitle: viewModel.localizedStrings.networkProtectionProtectionSubtitle,
                        isEnabled: $viewModel.isNetworkProtectionEnabled
                    )

                    Divider()
                }

                // Biometric Auth
                settingRow(
                    icon: "faceid",
                    title: viewModel.localizedStrings.biometricAuth,
                    subtitle: viewModel.localizedStrings.biometricAuthSubtitle,
                    isEnabled: $viewModel.isBiometricEnabled,
                    isBiometric: true
                )
                
                Divider()

                settingRow(
                    icon: "brain.head.profile",
                    title: localizationManager.localized("ai_data_sharing_title"),
                    subtitle: localizationManager.localized("ai_data_sharing_subtitle_extended"),
                    isEnabled: $aiDataSharingEnabled
                )

                Divider()

                // Protection Level
                            HStack {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(viewModel.localizedStrings.protectionLevel)
                            .font(.headline)
                            .foregroundColor(.textPrimary)

                        Text(String(format: viewModel.localizedStrings.settingsProtectionLevelValueFormat, Int(viewModel.cachedProtectionLevel)))
                            .font(.subheadline)
                            .foregroundColor(.textSecondary)

                        Text(viewModel.cachedProtectionLevelText)
                            .font(.caption)
                            .foregroundColor(viewModel.cachedProtectionColor)
                    }

                    Spacer()
                                
                                Button(action: {
                        HapticFeedback.selection()
                        viewModel.showProtectionExplanation = true
                                }) {
                                    Image(systemName: "info.circle")
                            .foregroundColor(.textSecondary)
                    }
                }
                .padding(Spacing.m)
                .accessibilityLabel(viewModel.localizedStrings.settingsProtectionLevelAccessibility)

                Divider()

                appNavigationRow(
                    icon: "gearshape.2.fill",
                    title: viewModel.localizedStrings.settingsAdvancedSettings,
                    subtitle: localizationManager.localized("settings_advanced_subtitle")
                ) {
                    logger.buttonTap("Advanced Protection", screen: "Settings")
                    viewModel.showAdvancedProtection = true
                }
            }
            .stormGlassCard(cornerRadius: 12)
        }
    }

    private var notificationsSection: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(viewModel.localizedStrings.notificationsSection)
                .font(AladdinFamilyType.title2())
                .foregroundColor(.textPrimary)
                .padding(.bottom, Spacing.xs)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                settingRow(
                    icon: "bell.fill",
                    title: viewModel.localizedStrings.pushNotifications,
                    subtitle: viewModel.localizedStrings.pushNotificationsSubtitle,
                    isEnabled: $viewModel.securityEnabled
                )

                Divider()

                settingRow(
                    icon: "speaker.wave.2.fill",
                    title: viewModel.localizedStrings.soundNotifications,
                    subtitle: viewModel.localizedStrings.soundNotificationsSubtitle,
                    isEnabled: $viewModel.soundEnabled
                )

                Divider()

                // Prod: one entry → NotificationSettingsScreen (toggles + one soft-test).
                // QA Smoke / fire-all / real scenarios stay #if DEBUG inside that screen — not deleted.
                appNavigationRow(
                    icon: "bell.badge.fill",
                    title: localizationManager.localized("settings_notification_details_title"),
                    subtitle: localizationManager.localized("settings_notification_details_subtitle")
                ) {
                    logger.buttonTap("Open Notification Settings", screen: "Settings")
                    navigationManager.navigateToNotificationSettings()
                }
            }
            .stormGlassCard(cornerRadius: 12)
        }
    }

    private var appSection: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(viewModel.localizedStrings.appSection)
                .font(AladdinFamilyType.title2())
                .foregroundColor(.textPrimary)
                .padding(.bottom, Spacing.xs)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                appNavigationRow(
                    icon: "globe",
                    title: viewModel.localizedStrings.language,
                    subtitle: viewModel.languageSubtitle
                ) {
                    logger.buttonTap("Language Settings", screen: "Settings")
                    viewModel.showLanguageSettings = true
                }

                Divider()

                appNavigationRow(
                    icon: SFSymbolCompat.joinDevice,
                    title: viewModel.localizedStrings.settingsJoinDeviceTitle,
                    subtitle: viewModel.localizedStrings.settingsJoinDeviceSubtitle
                ) {
                    logger.buttonTap("Join family device", screen: "Settings")
                    navigationManager.navigateTo(.joinDevice)
                }

                Divider()

                appNavigationRow(
                    icon: SFSymbolCompat.voiceNotes,
                    title: localizationManager.localized("voice_notes_title"),
                    subtitle: localizationManager.localized("voice_notes_settings_entry_subtitle")
                ) {
                    logger.buttonTap("Open Voice Notes", screen: "Settings")
                    showVoiceNotesScreen = true
                }

                Divider()

                appNavigationRow(
                    icon: "phone.fill",
                    title: localizationManager.localized("calls_hub_title"),
                    subtitle: localizationManager.localized("calls_hub_settings_subtitle")
                ) {
                    logger.buttonTap("Open Calls Hub", screen: "Settings")
                    showCallsHubScreen = true
                }

                Divider()

                VStack(alignment: .leading, spacing: Spacing.s) {
                    HStack(spacing: Spacing.s) {
                        Image(systemName: "paintpalette.fill")
                            .font(.system(size: 16))
                            .foregroundColor(.primaryBlue)
                            .frame(width: 24, height: 24, alignment: .leading)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(localizationManager.localized("settings_icon_style_preview_title"))
                                .font(.body.weight(.semibold))
                                .foregroundColor(.textPrimary)
                            Text(localizationManager.localized("settings_icon_style_preview_subtitle"))
                                .font(.caption)
                                .foregroundColor(.textSecondary)
                        }
                        Spacer(minLength: 0)
                    }
                    // P3: custom chips — system segmented unreadable on storm glass.
                    // Unrolled (no ForEach): CI Archive resolves ForEach(allCases) to Binding<C> and fails.
                    HStack(spacing: Spacing.xs) {
                        iconDiscStyleChip(.legacy)
                        iconDiscStyleChip(.aliveBlue)
                        iconDiscStyleChip(.aliveBlack)
                    }
                    .accessibilityIdentifier("settings_icon_disc_style_picker")
                }
                .padding(.horizontal, Spacing.m)
                .padding(.vertical, Spacing.s)

                Divider()

                settingRow(
                    icon: "exclamationmark.shield.fill",
                    title: localizationManager.localized("calls_safety_prompt_toggle"),
                    subtitle: localizationManager.localized("calls_safety_prompt_toggle_subtitle"),
                    isEnabled: Binding(
                        get: { AppConfig.isPostCallSafetyPromptEnabled },
                        set: { newValue in
                            logger.toggleChanged("PostCallSafety", newValue: newValue, screen: "Settings")
                            UserDefaults.standard.set(newValue, forKey: AppConfig.UserDefaultsKeys.postCallSafetyPromptEnabled)
                        }
                    ),
                    titleSingleLine: true,
                    subtitleSingleLine: true
                )
                .accessibilityIdentifier("calls_safety_prompt_toggle")
                .accessibilityHint(localizationManager.localized("calls_safety_prompt_toggle_a11y_hint"))

                Divider()

                VStack(spacing: Spacing.s) {
                    HStack(spacing: Spacing.s) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.system(size: 16))
                            .foregroundColor(.primaryBlue)
                            .frame(width: 24, height: 24, alignment: .leading)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(localizationManager.localized("settings_home_chat_default_title"))
                                .font(.body)
                                .foregroundColor(.textPrimary)
                            Text(localizationManager.localized("settings_home_chat_default_subtitle"))
                                .font(.caption)
                                .foregroundColor(.textSecondary)
                                .lineLimit(2)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, Spacing.m)
                    .padding(.top, Spacing.s)

                    // P3: same light-on-dark chips as icon style (system segmented unreadable here).
                    HStack(spacing: Spacing.xs) {
                        ForEach(HomeChatDefaultMode.allCases, id: \.rawValue) { mode in
                            let selected = (HomeChatDefaultMode(rawValue: homeChatDefaultModeRaw) ?? .last) == mode
                            Button {
                                HapticFeedback.selection()
                                homeChatDefaultModeRaw = mode.rawValue
                            } label: {
                                Text(mode.localizedTitle(localizationManager))
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                    .foregroundColor(selected ? .black : .white.opacity(0.92))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: CornerRadius.small)
                                            .fill(selected ? Color.secondaryGold.opacity(0.95) : Color.white.opacity(0.12))
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(mode.localizedTitle(localizationManager))
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, Spacing.m)
                    .padding(.bottom, Spacing.s)
                    .accessibilityIdentifier("settings_home_chat_default_picker")
                }

                Divider()

                appNavigationRow(
                    icon: "arrow.clockwise",
                    title: viewModel.localizedStrings.updates,
                    subtitle: viewModel.updatesSubtitle
                ) {
                    logger.buttonTap("Check Updates", screen: "Settings")
                    viewModel.checkForUpdates()
                }

                Divider()

                appNavigationRow(
                    icon: viewModel.selectedPositioningSystem.icon,
                    title: viewModel.localizedStrings.positioningSystemTitle,
                    subtitle: viewModel.positioningSystemSubtitle
                ) {
                    VisualLogger.shared.log(
                        "🛰️ Open Positioning System Picker",
                        level: .info,
                        category: "SETTINGS.POSITIONING"
                    )
                    viewModel.showPositioningSystemPicker = true
                }
            }
            .stormGlassCard(cornerRadius: 12)
        }
    }
    
    private var systemComponentsSection: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack {
                Text(viewModel.localizedStrings.systemComponentsTitle)
                    .font(AladdinFamilyType.title2())
                    .foregroundColor(.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                
                Spacer()
                
                if viewModel.isLoadingComponents {
                    ProgressView()
                        .scaleEffect(0.8)
                } else {
                Button(action: {
                        HapticFeedback.impact(.light)
                        viewModel.loadComponents()
                }) {
                    Image(systemName: "arrow.clockwise")
                            .foregroundColor(.blue)
                            .rotationEffect(.degrees(viewModel.isLoadingComponents ? 360 : 0))
                            .animation(viewModel.isLoadingComponents ? Animation.linear(duration: 1).repeatForever(autoreverses: false) : .default, value: viewModel.isLoadingComponents)
                    }
                    .disabled(viewModel.isLoadingComponents)
                }
            }
            .padding(.bottom, Spacing.xs)

            if let error = viewModel.componentsError {
                HStack {
                    Text(error)
                        .foregroundColor(.red)
                        .font(.caption)
                    Spacer()
                    Button(viewModel.localizedStrings.retry) {
                        HapticFeedback.impact(.light)
                        viewModel.loadComponents()
                    }
                    .foregroundColor(.blue)
                    .font(.caption)
                }
                .padding(Spacing.m)
                .background(Color.red.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            } else if viewModel.components.isEmpty {
                Text(viewModel.localizedStrings.systemComponentsEmpty)
                    .foregroundColor(.textSecondary)
                    .padding(Spacing.m)
                    .frame(maxWidth: .infinity, alignment: .center)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(viewModel.components, id: \.componentId) { component in
                        ComponentRow(
                            component: component,
                            description: viewModel.localizedStrings.systemComponentDescription
                        ) {
                            viewModel.toggleComponent(component)
                        }
                    }
                }
                .stormGlassCard(cornerRadius: 12)
            }
        }
        .onAppear {
            if viewModel.isAdmin && viewModel.components.isEmpty {
                viewModel.loadComponents()
            }
        }
    }

    private var additionalSection: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(viewModel.localizedStrings.additionalSection)
                .font(AladdinFamilyType.title2())
                .foregroundColor(.textPrimary)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, Spacing.xs)

            VStack(spacing: 0) {
                appNavigationRow(
                    icon: "questionmark.circle.fill",
                    title: viewModel.localizedStrings.helpSupport,
                    subtitle: viewModel.localizedStrings.helpSupportSubtitle
                ) {
                    viewModel.showSupportScreen = true
                }

                Divider()

                appNavigationRow(
                    icon: "sparkles",
                    title: localizationManager.localized("support_ask_assistant"),
                    subtitle: localizationManager.localized("support_ask_assistant_subtitle")
                ) {
                    openSupportAssistantURL()
                }
                .accessibilityIdentifier("settings_ask_assistant_row")

                Divider()

                // Политика конфиденциальности
                settingsButton(
                    "lock.doc",
                    viewModel.localizedStrings.privacyPolicy,
                    viewModel.localizedStrings.privacyPolicySubtitle
                ) {
                    viewModel.showPrivacyPolicy = true
                }

                // Условия использования
                settingsButton(
                    "doc.plaintext",
                    viewModel.localizedStrings.termsOfService,
                    viewModel.localizedStrings.termsOfServiceSubtitle
                ) {
                    viewModel.showTermsOfService = true
                }

                // Согласие на обработку персональных данных (отдельный sheet, не PrivacyPolicy)
                settingsButton(
                    "hand.raised.fill",
                    viewModel.localizedStrings.settingsConsentPersonalData,
                    viewModel.consentAccepted ? viewModel.localizedStrings.settingsConsentGranted : viewModel.localizedStrings.settingsConsentManage
                ) {
                    showConsentManageSheet = true
                }

                // Поделиться приложением
                settingsButton(
                    "square.and.arrow.up",
                    viewModel.localizedStrings.shareApp,
                    viewModel.localizedStrings.shareAppSubtitle
                ) {
                    viewModel.showShareSheet = true
                }

                settingsButton(
                    "star.fill",
                    localizationManager.localized("settings_rate_app_title"),
                    localizationManager.localized("settings_rate_app_subtitle")
                ) {
                    AppStoreReviewPrompt.openWriteReviewPage()
                }
                .accessibilityIdentifier("settings_rate_app_row")

                Divider()

                #if DEBUG
                // Crash logs — DEBUG only (hidden from Release / App Store users)
                settingsButton(
                    "ladybug.fill",
                    viewModel.localizedStrings.settingsDiagnosticsTitle,
                    viewModel.localizedStrings.settingsDiagnosticsSubtitle
                ) {
                    showCrashLogsView = true
                }
                #endif

            }
            .stormGlassCard(cornerRadius: 12)
        }
    }

    // MARK: - Body
        
        var body: some View {
        ZStack {
            // Фон — Storm Mesh neutral light (Batch 3, режим C)
            StormMeshBackground(variant: .neutral)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(viewModel.localizedStrings.settingsAccessibilityBackground)

            VStack(spacing: 0) {
                // Навигационная панель
                navigationHeader

                HStack {
                    Spacer()
                    Text(settingsSyncStatusTitle)
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(settingsSyncStatusColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(settingsSyncStatusColor.opacity(0.15))
                        .clipShape(Capsule())
                }
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.top, Spacing.xs)

                // Основной контент
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: Spacing.l) {
                        // Profile Section
                        profileSection

                        // Security Section
                        securitySection

                        // Notifications Section
                        notificationsSection

                        // App Section
                        appSection

                        // System Components (только для админов)
                        if viewModel.isAdmin {
                            systemComponentsSection
                        }

                        // Additional Section
                        additionalSection


                        // Отступ снизу
                        Spacer(minLength: 100)
                    }
                    .padding(.horizontal, Spacing.screenPadding)
                    .padding(.bottom, Spacing.xxl)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(viewModel.localizedStrings.settingsAccessibilityList)
            }
        }
        .navigationBarHidden(true)
        .onAppear {
            logger.screenLoad("SettingsScreen")
            viewModel.initializeView()
        }
        .sheet(isPresented: $viewModel.showProfileEdit) {
            ProfileEditView()
                .environmentObject(localizationManager)
                .aladdinSheetPresentation()
        }
        .sheet(isPresented: $viewModel.showLanguageSettings) {
            LanguageSettingsScreen()
                .aladdinSheetPresentation()
        }
        .sheet(isPresented: $viewModel.showSupportScreen) {
            SupportScreen()
                .aladdinSheetPresentation()
        }
        .sheet(isPresented: $viewModel.showPrivacyPolicy) {
            PrivacyPolicyScreen()
                .aladdinSheetPresentation()
        }
        .sheet(isPresented: $showConsentManageSheet, onDismiss: {
            viewModel.consentAccepted = consentAcceptedStorage
        }) {
            SettingsConsentManageSheet(
                consentAccepted: $consentAcceptedStorage,
                consentDate: $consentDateStorage,
                showRevokeAlert: $showConsentRevokeAlert
            )
            .environmentObject(localizationManager)
            .aladdinSheetPresentation()
        }
        .sheet(isPresented: $viewModel.showTermsOfService) {
            TermsOfServiceScreen()
                .aladdinSheetPresentation()
        }
        .sheet(isPresented: $viewModel.showShareSheet) {
            ShareSheet(activityItems: [
                viewModel.localizedStrings.settingsShareMessage,
                InviteOGComposer.renderOGImage(avatar: ProfileImageManager.shared.loadProfileImage(for: .main))
            ])
                .aladdinSheetPresentation()
        }
        #if DEBUG
        .sheet(isPresented: $showCrashLogsView) {
            CrashLogsView()
                .aladdinSheetPresentation()
        }
        #endif
        .sheet(isPresented: $viewModel.showProtectionExplanation) {
            ProtectionLevelExplanationModal(isPresented: $viewModel.showProtectionExplanation, currentTariff: viewModel.currentTariff)
                .aladdinSheetPresentation()
        }
        .sheet(isPresented: $viewModel.showAdvancedProtection) {
            AdvancedProtectionSettingsScreen()
                .environmentObject(navigationManager)
                .environmentObject(localizationManager)
                .aladdinSheetPresentation()
        }
        .sheet(isPresented: $viewModel.showProtectionHistory) {
            ProtectionLevelHistoryModal(isPresented: $viewModel.showProtectionHistory)
                .aladdinSheetPresentation()
        }
        .sheet(isPresented: $viewModel.showEmergencyContacts) {
            EmergencyContactsView()
                .aladdinSheetPresentation()
        }
        .sheet(isPresented: $viewModel.showEmergencyNotifications) {
            EmergencyNotificationsView()
                .aladdinSheetPresentation()
        }
        .sheet(isPresented: $viewModel.showVoiceControl) {
            VoiceControlView()
                .aladdinSheetPresentation()
        }
        .sheet(isPresented: $viewModel.showChildProtectionCompliance) {
            ComplianceView(section: .childProtection)
                .aladdinSheetPresentation()
        }
        .sheet(isPresented: $viewModel.showDataProtectionCompliance) {
            ComplianceView(section: .dataProtection)
                .aladdinSheetPresentation()
        }
        .sheet(isPresented: $viewModel.showPositioningSystemPicker) {
            PositioningSystemPickerView(
                selectedSystem: $viewModel.selectedPositioningSystem,
                currentSystem: viewModel.currentPositioningSystem,
                currentRegion: viewModel.currentRegionName
            )
            .aladdinSheetPresentation()
        }
        .sheet(isPresented: $showVoiceNotesScreen) {
            VoiceNotesScreen()
                .aladdinSheetPresentation()
        }
        .sheet(isPresented: $showCallsHubScreen) {
            CallsHubScreen(isPresented: $showCallsHubScreen)
                .environmentObject(localizationManager)
                .environmentObject(navigationManager)
                .aladdinSheetPresentation()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("NavigateToVoiceDayRecap"))) { _ in
            showVoiceNotesScreen = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .navigateToVoiceNotes)) { _ in
            showVoiceNotesScreen = true
        }
        .onAppear {
            if UserDefaults.standard.bool(forKey: VoiceDayRecapService.pendingOpenKey) {
                showVoiceNotesScreen = true
            }
            if VoiceSafetyNowStore.consumePendingOpen() {
                showVoiceNotesScreen = true
            }
        }
    }

    // MARK: - Helper Functions

    private func openSupportAssistantURL() {
        guard let url = URL(string: AppConfig.supportAssistantURL) else { return }
        UIApplication.shared.open(url)
    }

    private func percentText(_ value: Int) -> String {
        "\(value)%"
    }

    /// Icon style chip (Классика / Золото / Иконки). No ForEach(allCases) — CI Archive picks Binding overload.
    private func iconDiscStyleChip(_ style: AliveIconDiscStyle) -> some View {
        let selected = iconDiscStyleRaw == style.rawValue
        return Button {
            HapticFeedback.selection()
            iconDiscStyleRaw = style.rawValue
        } label: {
            Text(localizationManager.localized(style.titleKey))
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundColor(selected ? .black : .white.opacity(0.92))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: CornerRadius.small)
                        .fill(selected ? Color.secondaryGold.opacity(0.95) : Color.white.opacity(0.12))
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(localizationManager.localized(style.titleKey))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func appNavigationRow(
        icon: String,
        title: String,
        subtitle: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: {
            HapticFeedback.impact(.light)
            action()
        }) {
            HStack(spacing: Spacing.s) {
                Image(systemName: icon)
                    .font(.system(size: 16))
                    .foregroundColor(.primaryBlue)
                    .frame(width: 24, height: 24, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)

                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(title)
                        .font(.body)
                        .foregroundColor(.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)

                    Text(subtitle)
                        .font(.caption)
                        .foregroundColor(.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.textSecondary.opacity(0.6))
            }
            .padding(Spacing.m)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(subtitle)")
        .accessibilityAddTraits(.isButton)
    }

    private func settingsButton(_ icon: String, _ title: String, _ subtitle: String, action: @escaping () -> Void) -> some View {
        appNavigationRow(icon: icon, title: title, subtitle: subtitle, action: action)
    }

    private func settingRow(
        icon: String,
        title: String,
        subtitle: String,
        isEnabled: Binding<Bool>,
        isBiometric: Bool = false,
        titleSingleLine: Bool = false,
        subtitleSingleLine: Bool = false
    ) -> some View {
        let binding: Binding<Bool> = isBiometric
            ? Binding(
                get: { isEnabled.wrappedValue },
                set: { newValue in
                    logger.toggleChanged("Biometric", newValue: newValue, screen: "Settings")
                    VisualLogger.shared.log(
                        "🔄 Biometric = \(newValue)",
                        level: .info,
                        category: "SETTINGS.UI"
                    )
                    isEnabled.wrappedValue = newValue
                    viewModel.handleBiometricToggle(newValue)
                }
            )
            : isEnabled

        return HStack(spacing: Spacing.s) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundColor(.primaryBlue)
                .frame(width: 24, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)

            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title)
                    .font(.body)
                    .foregroundColor(.textPrimary)
                    .lineLimit(titleSingleLine ? 1 : nil)
                    .minimumScaleFactor(titleSingleLine ? 0.72 : 1)
                    .allowsTightening(titleSingleLine)
                    .fixedSize(horizontal: false, vertical: true)

                Text(subtitle)
                    .font(.caption)
                    .foregroundColor(.textSecondary)
                    .lineLimit(subtitleSingleLine ? 1 : 2)
                    .minimumScaleFactor(subtitleSingleLine ? 0.75 : 1)
                    .allowsTightening(subtitleSingleLine)
            }

            Spacer(minLength: Spacing.xs)

            Toggle("", isOn: binding)
                .labelsHidden()
                .onChange(of: binding.wrappedValue) { newValue in
                    // Логируем в mini-log для видимости
                    VisualLogger.shared.log(
                        "🔄 \(title) = \(newValue)",
                        level: .info,
                        category: "SETTINGS.UI"
                    )
                }
        }
        .padding(Spacing.m)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), включено")
    }

    @ViewBuilder
    private func protectionActionButton(title: String, icon: String, foreground: Color, background: Color, action: @escaping () -> Void) -> some View {
        Button(action: {
            HapticFeedback.impact(.light)
            action()
        }) {
            // Важно: фиксируем "контентную" высоту кнопки, чтобы сетка 3-х кнопок выглядела ровно
            // на разных размерах экранов (SE ↔ Pro Max), и чтобы 2 строки текста не "плясали".
            VStack(spacing: Spacing.xs) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .frame(height: 18)

                let displayTitle = title.contains("\n") ? title : title.uppercased()
                Text(displayTitle)
                    .font(.caption.bold())
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.85)
                    .allowsTightening(true)
                    // Не даём словам "ломаться" по слогам и держим предсказуемую высоту:
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 28, maxHeight: 28, alignment: .center)
            }
            .frame(height: 18 + Spacing.xs + 28, alignment: .center)
            .foregroundColor(foreground)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.s)
            .background(
                RoundedRectangle(cornerRadius: CornerRadius.medium)
                    .fill(background)
                    .overlay(
                        RoundedRectangle(cornerRadius: CornerRadius.medium)
                            .stroke(Color.white.opacity(0.2), lineWidth: 0.5)
                    )
            )
        }
    }

    private struct ComponentRow: View {
        let component: SettingsComponentStatus
        let description: String
        let onToggle: () -> Void

        var body: some View {
            HStack {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(component.componentId.capitalized)
                        .font(.headline)
                        .foregroundColor(.textPrimary)

                    Text(description)
                        .font(.caption)
                        .foregroundColor(.textSecondary)
                }

                Spacer()

                Toggle("", isOn: Binding(
                    get: { component.isEnabled },
                    set: { newValue in
                        logger.toggleChanged("Component: \(component.componentId)", newValue: newValue, screen: "Settings")
                        onToggle()
                    }
                ))
                .labelsHidden()
            }
            .padding(Spacing.m)
        }
    }
}
/// Отдельный sheet согласия ПД (не PrivacyPolicyScreen).
private struct SettingsConsentManageSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var localizationManager: LocalizationManager
    @Binding var consentAccepted: Bool
    @Binding var consentDate: String
    @Binding var showRevokeAlert: Bool

    var body: some View {
        NavigationView {
            ZStack {
                StormMeshBackground(variant: .legal)
                    .ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        HStack(spacing: Spacing.m) {
                            Image(systemName: consentAccepted ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .font(.system(size: 28))
                                .foregroundColor(consentAccepted ? .green : .red)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(
                                    consentAccepted
                                    ? localizationManager.localized("profile_consent_provided")
                                    : localizationManager.localized("profile_consent_not_provided")
                                )
                                .font(.bodyBold)
                                .foregroundColor(.textPrimary)
                                if consentAccepted, !consentDate.isEmpty {
                                    Text("\(localizationManager.localized("profile_consent_date")) \(consentDate)")
                                        .font(.caption)
                                        .foregroundColor(.textSecondary)
                                }
                            }
                            Spacer()
                        }
                        .padding(Spacing.m)
                        .stormGlassCard(cornerRadius: CornerRadius.medium)

                        Button {
                            HapticFeedback.selection()
                            URLHelper.openWebsite(urlString: "https://aladdin-ai.ru/consent.html", tariffId: nil)
                        } label: {
                            settingsConsentRow(
                                icon: "doc.text",
                                title: localizationManager.localized("profile_consent_view")
                            )
                        }

                        Button {
                            HapticFeedback.selection()
                            URLHelper.openWebsite(urlString: "https://aladdin-ai.ru/privacy.html", tariffId: nil)
                        } label: {
                            settingsConsentRow(
                                icon: "lock.shield",
                                title: localizationManager.localized("profile_consent_privacy_policy")
                            )
                        }

                        if consentAccepted {
                            Button {
                                HapticFeedback.notification(.warning)
                                showRevokeAlert = true
                            } label: {
                                HStack {
                                    Image(systemName: "xmark.circle")
                                        .foregroundColor(.red)
                                    Text(localizationManager.localized("profile_consent_revoke"))
                                        .foregroundColor(.red)
                                    Spacer()
                                }
                                .padding(Spacing.m)
                                .background(Color.red.opacity(0.12))
                                .cornerRadius(CornerRadius.medium)
                            }
                        } else {
                            Text(localizationManager.localized("profile_consent_required_description"))
                                .font(.caption)
                                .foregroundColor(.textSecondary)
                                .padding(Spacing.m)
                                .stormGlassCard(cornerRadius: CornerRadius.medium)
                        }
                    }
                    .padding(Spacing.screenPadding)
                }
            }
            .navigationTitle(localizationManager.localized("settings_consent_sheet_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localizationManager.localized("edit_profile_cancel")) {
                        HapticFeedback.selection()
                        dismiss()
                    }
                }
            }
            .alert(localizationManager.localized("profile_consent_revoke_title"), isPresented: $showRevokeAlert) {
                Button(localizationManager.localized("profile_consent_revoke_cancel"), role: .cancel) {
                    HapticFeedback.selection()
                }
                Button(localizationManager.localized("profile_consent_revoke_confirm"), role: .destructive) {
                    HapticFeedback.notification(.warning)
                    consentAccepted = false
                    consentDate = ""
                }
            } message: {
                Text(localizationManager.localized("profile_consent_revoke_message"))
            }
        }
    }

    private func settingsConsentRow(icon: String, title: String) -> some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: icon)
                .foregroundColor(.primaryBlue)
            Text(title)
                .font(.body)
                .foregroundColor(.textPrimary)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundColor(.textSecondary)
        }
        .padding(Spacing.m)
        .stormGlassCard(cornerRadius: CornerRadius.medium)
    }
}

// MARK: - Preview
struct SettingsScreen_Previews: PreviewProvider {
    static var previews: some View {
        // Создаем mock ViewModel для preview
        let mockViewModel = SettingsViewModel()
        SettingsScreen(viewModel: mockViewModel)
            .environmentObject(NavigationManager())
            .environmentObject(LocalizationManager.shared)
    }
}

// MARK: - Mock Services for Preview
class MockNavigationService {
    func navigateTo(_ screen: NavigationManager.ALADDINScreen) {}
}

class MockLocalizationService: LocalizationService {
    var currentLanguage: Language = "russian"
    var languageChanged: AnyPublisher<Language, Never> {
        Just("russian").eraseToAnyPublisher()
    }

    func localized(_ key: String) -> String { key }
    func localized(_ key: String, _ arguments: CVarArg...) -> String { key }
}

class MockNotificationService {
    var notificationSettings = NotificationSettings()

    func saveSettings() {}
    func requestAuthorization() async -> Bool { true }
    func sendLocalNotification(title: String, body: String, userInfo: [AnyHashable : Any]?) {}
    func updateNotificationSettings(_ settings: NotificationSettings) {}
}

class MockSecurityService {
    var biometricAuthAvailable: Bool = true
    func authenticateWithBiometrics() async -> Bool { true }
}

class MockTariffService {
    var currentTariff = "standard"
    func createCard(localizationService: Any) -> Any {
        return "mock card"
    }
}

// ✅ ПРОДАКШН: Mock сервисы удалены - используются только реальные сервисы



// MARK: - Preview Support (iOS 17+ only)
// Note: Preview functionality available in Xcode 15+ with iOS 17+
// For iOS 15.2 compatibility, previews are disabled

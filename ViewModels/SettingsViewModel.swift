import SwiftUI
import Combine
import UIKit
import LocalAuthentication

// Master Logger for UI logging
private let logger = MasterLogger.shared

// Temporary protocols and implementations for compilation
protocol ProtectionFeaturesService {
    var features: [String] { get set }
    func loadFeatures()
    func toggleFeature(_ featureId: String, enabled: Bool)
    func getFeaturesForLevel(_ level: Int) -> [String]
}

protocol ToastService {
    func showToast(message: String, type: String, duration: TimeInterval)
    func hideToast()
}

protocol ProtectionHistoryService {
    var history: [String] { get }
    func addRecord(level: Int, reason: String, timestamp: Date)
    func getRecentRecords(limit: Int) -> [String]
    func clearHistory()
}

// Temporary implementations for compilation
// ✅ ПРОДАКШН: Mock сервисы удалены - используются только реальные сервисы

// Local TariffType enum for compilation
// Import TariffType from TariffsScreen for compatibility
// We'll use TariffType instead of creating duplicate enum

protocol NavigationService {
    func navigateTo(_ screen: NavigationManager.ALADDINScreen)
}

protocol LocalizationService {
    var currentLanguage: Language { get }
    func localized(_ key: String) -> String
}

protocol NotificationService {
    var notificationSettings: NotificationSettings { get set }
    func saveSettings()
    func requestAuthorization() async -> Bool
    func sendLocalNotification(title: String, body: String, userInfo: [AnyHashable: Any]?)
    func updateNotificationSettings(_ settings: NotificationSettings)
}

protocol SecurityService {
    var biometricAuthAvailable: Bool { get }
    func authenticateWithBiometrics() async -> Bool
}

private final class SecurityServiceAdapter: SecurityService {
    var biometricAuthAvailable: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }

    func authenticateWithBiometrics() async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            return false
        }

        do {
            return try await context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: LocalizationManager.shared.localized("biometric_auth_reason")
            )
        } catch {
            return false
        }
    }
}

protocol TariffService {
    var currentTariff: TariffType { get }
}

protocol SettingsAPIService {
    func getComponentsList(completion: @escaping (Result<[ComponentStatus], Error>) -> Void)
    func enableComponent(componentId: String) async throws -> ComponentStatus
    func disableComponent(componentId: String) async throws -> ComponentStatus
}

protocol PositioningService {
    var currentSystem: PositioningSystem { get }
    var selectedSystem: PositioningSystem { get set }
    func saveSelectedSystem(_ system: PositioningSystem)
}

// MARK: - LocalizedStrings wrapper for LocalizationManager
struct LocalizedStrings {
    private let localizationManager = LocalizationManager.shared
    
    // Navigation & Common
    var settingsTitle: String { localizationManager.localized("settings_title") }
    var settingsSubtitle: String { localizationManager.localized("settings_subtitle") }
    var settingsAccessibilityBackground: String { localizationManager.localized("settings_accessibility_background") }
    var settingsAccessibilityList: String { localizationManager.localized("settings_accessibility_list") }
    var settingsAccessibilityNavbar: String { localizationManager.localized("settings_accessibility_navbar") }

    // Profile Section
    var profileSection: String { localizationManager.localized("profile_section") }
    var profileNamePlaceholder: String { localizationManager.localized("profile_name") }
    var profileEmailPlaceholder: String { localizationManager.localized("profile_email") }
    var profileStatus: String { localizationManager.localized("profile_status_active") }
    var profileAvatarAccessibility: String { localizationManager.localized("settings_profile_avatar_accessibility") }
    var profileNameAccessibilityFormat: String { localizationManager.localized("settings_profile_name_accessibility") }
    var profileEmailAccessibilityFormat: String { localizationManager.localized("settings_profile_email_accessibility") }
    var profileStatusAccessibilityFormat: String { localizationManager.localized("settings_profile_status_accessibility") }
    var settingsProfileEditAccessibility: String { localizationManager.localized("settings_profile_edit") }

    // Security Section
    var securitySection: String { localizationManager.localized("security_section") }
    var networkProtectionProtection: String { localizationManager.localized("network_protection_protection") }
    var networkProtectionProtectionSubtitle: String { localizationManager.localized("network_protection_protection_subtitle") }
    var biometricAuth: String { localizationManager.localized("biometric_auth") }
    var biometricAuthSubtitle: String { localizationManager.localized("biometric_auth_subtitle") }
    var protectionLevel: String { localizationManager.localized("protection_level") }
    var settingsProtectionLevelValueFormat: String { localizationManager.localized("settings_protection_level_value_format") }
    var settingsProtectionLevel: String { localizationManager.localized("settings_protection_level") }
    var settingsProtectionHistory: String { localizationManager.localized("settings_protection_history") }
    var settingsAdvancedSettings: String { localizationManager.localized("settings_advanced_settings") }
    var settingsImproveProtection: String { localizationManager.localized("settings_improve_protection") }
    var settingsProtectionLevelAccessibility: String { localizationManager.localized("settings_protection_level_accessibility") }

    // Protection level texts
    var protectionLevelLow: String { localizationManager.localized("settings_protection_level_low") }
    var protectionLevelMedium: String { localizationManager.localized("settings_protection_level_medium") }
    var protectionLevelHigh: String { localizationManager.localized("settings_protection_level_high") }
    var protectionLevelMaximum: String { localizationManager.localized("settings_protection_level_maximum") }

    // Notifications Section
    var notificationsSection: String { localizationManager.localized("notifications_section") }
    var pushNotifications: String { localizationManager.localized("push_notifications") }
    var pushNotificationsSubtitle: String { localizationManager.localized("push_notifications_subtitle") }
    var soundNotifications: String { localizationManager.localized("sound_notifications") }
    var soundNotificationsSubtitle: String { localizationManager.localized("sound_notifications_subtitle") }

    // App Section
    var appSection: String { localizationManager.localized("app_section") }
    var language: String { localizationManager.localized("language") }
    var languageSubtitle: String { localizationManager.localized("language_subtitle_select") }
    var settingsJoinDeviceTitle: String { localizationManager.localized("settings_join_device_title") }
    var settingsJoinDeviceSubtitle: String { localizationManager.localized("settings_join_device_subtitle") }
    var darkTheme: String { localizationManager.localized("dark_theme") }
    var updates: String { localizationManager.localized("updates") }
    var updatesSubtitle: String {
        String(format: localizationManager.localized("updates_subtitle_fmt"), AppConfig.appVersion)
    }
    var positioningSystemTitle: String { localizationManager.localized("positioning_system_title") }

    // System Components
    var systemComponentsTitle: String { localizationManager.localized("system_components_title") }
    var retry: String { localizationManager.localized("system_components_retry") }
    var systemComponentsEmpty: String { localizationManager.localized("system_components_empty") }
    var systemComponentsLastUpdate: String { localizationManager.localized("system_components_last_update") }
    var systemComponentDescription: String { localizationManager.localized("system_component_description") }

    // Additional Section
    var additionalSection: String { localizationManager.localized("additional_section") }
    var helpSupport: String { localizationManager.localized("help_support") }
    var helpSupportSubtitle: String { localizationManager.localized("help_support_subtitle") }
    var privacyPolicy: String { localizationManager.localized("privacy_policy") }
    var privacyPolicySubtitle: String { localizationManager.localized("privacy_policy_subtitle") }
    var termsOfService: String { localizationManager.localized("terms_of_service") }
    var termsOfServiceSubtitle: String { localizationManager.localized("terms_of_service_subtitle") }
    var shareApp: String { localizationManager.localized("share_app") }
    var shareAppSubtitle: String { localizationManager.localized("share_app_subtitle") }
    var settingsShareMessage: String {
        let template = localizationManager.localized("referral_text_template")
        let code = Self.friendInviteCode()
        if template.contains("{CODE}") {
            return template.replacingOccurrences(of: "{CODE}", with: code)
        }
        return template
    }

    /// Same stored friend code the referral screen shares. Never the old fixed ALADDIN-SH2024 line.
    private static func friendInviteCode() -> String {
        if let cached = UserDefaults.standard.string(forKey: "referral_code")?
            .trimmingCharacters(in: .whitespacesAndNewlines), !cached.isEmpty {
            return cached
        }
        let device = (UIDevice.current.identifierForVendor?.uuidString ?? "LOCAL")
            .replacingOccurrences(of: "-", with: "")
        let suffix = String(device.suffix(6)).uppercased()
        let code = "ALADDIN\(suffix)"
        UserDefaults.standard.set(code, forKey: "referral_code")
        return code
    }
    var settingsDiagnosticsTitle: String { localizationManager.localized("settings_diagnostics_title") }
    var settingsDiagnosticsSubtitle: String { localizationManager.localized("settings_diagnostics_subtitle") }

    // Personal Data Consent
    var settingsConsentPersonalData: String { localizationManager.localized("settings_consent_personal_data") }
    var settingsConsentGranted: String { localizationManager.localized("settings_consent_granted") }
    var settingsConsentManage: String { localizationManager.localized("settings_consent_manage") }

    // Biometric notifications
    var biometricEnabled: String { localizationManager.localized("settings_biometric_enabled") }
    var biometricDisabled: String { localizationManager.localized("settings_biometric_disabled") }
    var biometricEnableFailed: String { localizationManager.localized("settings_biometric_enable_failed") }
    var biometricUnavailable: String { localizationManager.localized("settings_biometric_unavailable") }
}

class SettingsViewModel: ObservableObject {

    // MARK: - Published Properties (23 @State variables migrated from View)

    // Network & Security
    @Published var isNetworkProtectionEnabled: Bool = true
    @Published var isBiometricEnabled: Bool = false

    // Profile Data
    @Published var displayName: String = ""
    @Published var displayAlias: String = ""

    // Notifications
    @Published var isNotificationsEnabled: Bool = true
    @Published var securityEnabled: Bool = false
    @Published var soundEnabled: Bool = false

    // UI State - Modals
    @Published var showProfileEdit: Bool = false
    @Published var showLanguageSettings: Bool = false
    @Published var showSupportScreen: Bool = false
    @Published var showPrivacyPolicy: Bool = false
    @Published var showTermsOfService: Bool = false
    @Published var showShareSheet: Bool = false
    @Published var showProtectionExplanation: Bool = false
    @Published var showAdvancedProtection: Bool = false
    @Published var showProtectionHistory: Bool = false
    @Published var showEmergencyContacts: Bool = false
    @Published var showEmergencyNotifications: Bool = false
    @Published var showVoiceControl: Bool = false
    @Published var showChildProtectionCompliance: Bool = false
    @Published var showDataProtectionCompliance: Bool = false
    @Published var showPositioningSystemPicker: Bool = false

    // App Settings
    @Published var selectedTheme: ThemeMode = .light

    // Protection Level (computed from tariff)
    @Published var cachedProtectionLevel: Double = 25.0
    @Published var cachedProtectionLevelText: String = ""
    @Published var cachedProtectionColor: Color = .red

    // Personal Data Consent
    @Published var consentAccepted: Bool = false

    // System Components
    @Published var components: [SettingsComponentStatus] = []
    @Published var isLoadingComponents: Bool = false
    @Published var componentsError: String? = nil

    // Positioning System
    @Published var selectedPositioningSystem: PositioningSystem = .auto
    var currentPositioningSystem: PositioningSystem { .gps }
    var currentRegionName: String { "Russia" }

    var languageSubtitle: String { localizedStrings.languageSubtitle }

    var updatesSubtitle: String { localizedStrings.updatesSubtitle }

    var positioningSystemSubtitle: String {
        selectedPositioningSystem.localizedDisplayName(LocalizationManager.shared)
    }

    // Initialization flag
    @Published var isInitializing: Bool = false

    // ✅ BUILD 96: Кешированное значение для предотвращения рекурсии
    @Published private var _isAdmin: Bool = false

    // MARK: - Computed Properties

    var isAdmin: Bool {
        return _isAdmin
    }
    
    // ✅ BUILD 96: Асинхронная загрузка для предотвращения рекурсии
    private func loadIsAdmin() {
        Task { @MainActor in
            let userRole = UserDefaults.standard.string(forKey: "user_role") ?? "user"
            _isAdmin = userRole == "admin" || userRole == "administrator"
        }
    }

    var currentTariff: TariffType {
        if let service = tariffService {
            return service.currentTariff
        }
        if let raw = UserDefaults.standard.string(forKey: "current_tariff_type"),
           let tariff = TariffType(rawValue: raw) {
            return tariff
        }
        return .free
    }

    // MARK: - Dependencies

    var localizedStrings: LocalizedStrings

    // Service dependencies (initialized in DI constructor)
    private var navigationService: NavigationService!
    private var localizationService: LocalizationService!
    private var notificationService: NotificationService!
    private var securityService: SecurityService!
    private var tariffService: TariffService!
    private var apiService: SettingsAPIService!
    private var positioningService: PositioningService!
    private var featuresService: ProtectionFeaturesService!
    private var toastService: ToastService!
    private var historyService: ProtectionHistoryService!

    // MARK: - Initialization

    init() {
        // Default constructor with default localized strings for preview/testing
        localizedStrings = LocalizedStrings()
        // ✅ ПРОДАКШН: Все сервисы должны быть переданы через DI
        navigationService = nil
        localizationService = nil
        notificationService = nil
        securityService = SecurityServiceAdapter()
        tariffService = nil
        apiService = nil
        positioningService = nil
        featuresService = nil  // ✅ Реальный сервис будет передан через DI
        toastService = nil      // ✅ Реальный сервис будет передан через DI
        historyService = nil    // ✅ Реальный сервис будет передан через DI
        loadInitialState()
        setupBindings()
        loadIsAdmin()  // ✅ BUILD 96: Загружаем isAdmin асинхронно
    }

    // Constructor with dependency injection
    init(
        navigationService: NavigationService,
        localizationService: LocalizationService,
        notificationService: NotificationService,
        securityService: SecurityService,
        tariffService: TariffService,
        apiService: SettingsAPIService,
        positioningService: PositioningService,
        featuresService: ProtectionFeaturesService,
        toastService: ToastService,
        historyService: ProtectionHistoryService
    ) {
        self.navigationService = navigationService
        self.localizationService = localizationService
        self.notificationService = notificationService
        self.securityService = securityService
        self.tariffService = tariffService
        self.apiService = apiService
        self.positioningService = positioningService
        self.featuresService = featuresService
        self.toastService = toastService
        self.historyService = historyService

        // Initialize localized strings with defaults (TODO: use real localization)
        localizedStrings = LocalizedStrings()
        loadInitialState()
        setupBindings()
    }

    // MARK: - Reactive Bindings

    private func setupBindings() {
        // Sync notification settings
        if notificationService != nil {
            $isNotificationsEnabled
                .dropFirst()
                .debounce(for: .milliseconds(200), scheduler: DispatchQueue.main)
                .sink { [weak self] enabled in
                    var settings = self?.notificationService.notificationSettings
                    settings?.familyEnabled = enabled
                    settings?.networkProtectionEnabled = enabled
                    settings?.aiEnabled = enabled
                    settings?.bypassEnabled = enabled
                    if let settings = settings {
                        self?.notificationService.updateNotificationSettings(settings)
                        self?.notificationService.saveSettings()
                    }
                }
                .store(in: &cancellables)

        }

        // Push / звук: один debounced POST на пару тумблеров (fix-settings-02).
        Publishers.CombineLatest(
            $securityEnabled.dropFirst(),
            $soundEnabled.dropFirst()
        )
        .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
        .sink { [weak self] security, sound in
            guard let self, !self.suppressRemoteNotificationServerLoop else { return }
            var settings = NotificationManager.shared.notificationSettings
            settings.securityEnabled = security
            settings.soundEnabled = sound
            NotificationManager.shared.updateNotificationSettings(settings)
            Task { @MainActor in
                NotificationAppSettingsSync.shared.schedulePushAfterLocalChange()
            }
        }
        .store(in: &cancellables)

        // Sync "Network Protection" toggle with existing network protection settings profile.
        // В текущем контракте Settings-тумблер мапится на `antivirusEnabled` внутри network settings.
        $isNetworkProtectionEnabled
            .dropFirst()
            .debounce(for: .milliseconds(200), scheduler: DispatchQueue.main)
            .sink { [weak self] enabled in
                self?.syncNetworkProtectionToggleToServer(enabled: enabled)
            }
            .store(in: &cancellables)

        // Sync consent
        $consentAccepted
            .dropFirst()
            .sink { accepted in
                // ✅ BUILD 96: Асинхронная установка для предотвращения рекурсии
                Task { @MainActor in
                    UserDefaults.standard.set(accepted, forKey: "personal_data_consent_accepted")
                }
            }
            .store(in: &cancellables)

        // Sync biometric enabled state
        $isBiometricEnabled
            .dropFirst()
            .sink { enabled in
                // ✅ BUILD 96: Асинхронная установка для предотвращения рекурсии
                Task { @MainActor in
                    UserDefaults.standard.set(enabled, forKey: "biometricEnabled")
                }
            }
            .store(in: &cancellables)

        // Light-only: debounce to avoid main-thread storms during Settings scroll/layout.
        $selectedTheme
            .dropFirst()
            .debounce(for: .milliseconds(200), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor in
                    UserDefaults.standard.set(ThemeMode.light.rawValue, forKey: "selected_theme")
                }
                self?.applyTheme(.light)
            }
            .store(in: &cancellables)

        // Persist positioning system selection and keep current region mapping updated.
        $selectedPositioningSystem
            .dropFirst()
            .debounce(for: .milliseconds(200), scheduler: DispatchQueue.main)
            .sink { [weak self] system in
                self?.positioningService?.saveSelectedSystem(system)
                VisualLogger.shared.log(
                    "🛰️ Positioning persisted = \(system.rawValue)",
                    level: .success,
                    category: "SETTINGS.POSITIONING"
                )
            }
            .store(in: &cancellables)
    }

    // MARK: - Private Properties

    private var cancellables = Set<AnyCancellable>()
    private let settingsNetworkVerifyGetFlag = "enable_settings_network_verify_get"
    /// Не отправлять PATCH на сервер и не debounce, пока применяем ответ `GET /api/settings/notifications`.
    private var suppressRemoteNotificationServerLoop = false

    // MARK: - Initial State Loading

    private func loadInitialState() {
        displayName = UserDefaults.standard.string(forKey: "profile_name") ?? ""
        displayAlias = UserDefaults.standard.string(forKey: "profile_alias") ?? ""
        consentAccepted = UserDefaults.standard.bool(forKey: "personal_data_consent_accepted")
        isBiometricEnabled = UserDefaults.standard.bool(forKey: "biometricEnabled")

        selectedTheme = .light
        UserDefaults.standard.set(ThemeMode.light.rawValue, forKey: "selected_theme")
        Task { @MainActor [weak self] in
            self?.applyTheme(.light)
        }

        if let positioningService = positioningService {
            selectedPositioningSystem = positioningService.selectedSystem
        }

        // Совместимость: берём значение из network settings профиля.
        isNetworkProtectionEnabled = UserDefaults.standard.object(forKey: "antivirusEnabled") as? Bool ?? true

        // Пуш / звук на главном экране настроек — зеркалим `NotificationManager` (UserDefaults "notificationSettings").
        // Без этого тумблеры остаются false (дефолт @Published) и не сохраняются, если `notificationService == nil`.
        syncNotificationTogglesFromManager()
    }

    /// Подтягивает «Push-уведомления» и «Звуковые уведомления» из единого источника правды.
    func syncNotificationTogglesFromManager() {
        let s = NotificationManager.shared.notificationSettings
        securityEnabled = s.securityEnabled
        soundEnabled = s.soundEnabled
    }

    /// Конец bootstrap (pull с сервера или ошибка) — снова разрешаем PATCH (fix-settings-01).
    func finishNotificationSettingsBootstrap() {
        suppressRemoteNotificationServerLoop = false
    }

    /// Применить удалённые настройки (сервер при открытии экрана имеет приоритет над локальным кэшем тумблеров).
    func applyRemoteNotificationAppSettings(masterEnabled: Bool, pushEnabled: Bool, soundEnabled serverSound: Bool) {
        let push = masterEnabled && pushEnabled
        let sound = masterEnabled && serverSound
        suppressRemoteNotificationServerLoop = true
        securityEnabled = push
        soundEnabled = sound
        var settings = NotificationManager.shared.notificationSettings
        settings.securityEnabled = push
        settings.soundEnabled = sound
        NotificationManager.shared.updateNotificationSettings(settings)
        suppressRemoteNotificationServerLoop = false
    }

    // MARK: - Public Methods

    func initializeView() {
        guard !isInitializing else { return }
        isInitializing = true

        // Откладываем пачку @Published с main, чтобы не пересекаться с SwiftUI layout (watchdog 0x8BADF00D).
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isInitializing = false }

            self.suppressRemoteNotificationServerLoop = true
            self.syncNotificationTogglesFromManager()
            print("✅ SettingsViewModel: MVVM initialization successful")

            self.initializeNotifications()

            if self.isAdmin {
                self.loadComponents()
            }

            self.initializeProtectionLevel()
            NotificationAppSettingsSync.shared.pullFromServer(into: self)
        }
    }

    func toggleBiometric() {
        logger.buttonTap("Biometric Toggle", screen: "Settings")
        Task {
            if securityService != nil {
                let success = await securityService.authenticateWithBiometrics()
                if success {
                    isBiometricEnabled.toggle()
                    logger.toggleChanged("Biometric", newValue: isBiometricEnabled, screen: "Settings")
                    UserDefaults.standard.set(isBiometricEnabled, forKey: "biometricEnabled")

                    if isBiometricEnabled {
                        notificationService?.sendLocalNotification(
                            title: localizedStrings.biometricEnabled,
                            body: "",
                            userInfo: nil
                        )
                        print("✅ Biometric enabled")
                    } else {
                        notificationService?.sendLocalNotification(
                            title: localizedStrings.biometricDisabled,
                            body: "",
                            userInfo: nil
                        )
                        print("❌ Biometric disabled")
                    }
                } else {
                    notificationService?.sendLocalNotification(
                        title: localizedStrings.biometricEnableFailed,
                        body: "",
                        userInfo: nil
                    )
                }
            } else {
                // Fallback for mock services
                isBiometricEnabled.toggle()
                UserDefaults.standard.set(isBiometricEnabled, forKey: "biometricEnabled")
            }
        }
    }


    func initializeProtectionLevel() {
        let tariff = currentTariff
        // Calculate protection level based on tariff (real function counts)
        switch tariff {
        case .trial:
            cachedProtectionLevel = 14.0  // 20/142 ≈ 14% (trial имеет меньше функций)
            cachedProtectionLevelText = localizedStrings.protectionLevelLow
            cachedProtectionColor = .gray
        case .free:
            cachedProtectionLevel = 18.0  // 26/142 ≈ 18%
            cachedProtectionLevelText = localizedStrings.protectionLevelLow
            cachedProtectionColor = .red
        case .personal:
            cachedProtectionLevel = 49.0  // 69/142 ≈ 49%
            cachedProtectionLevelText = localizedStrings.protectionLevelMedium
            cachedProtectionColor = .orange
        case .family:
            cachedProtectionLevel = 90.0  // 128/142 ≈ 90%
            cachedProtectionLevelText = localizedStrings.protectionLevelMaximum
            cachedProtectionColor = .green
        case .premium:
            cachedProtectionLevel = 100.0  // 142/142 = 100%
            cachedProtectionLevelText = localizedStrings.protectionLevelMaximum
            cachedProtectionColor = .green
        }
    }

    func loadComponents() {
        guard isAdmin else { return }
        
        // ✅ ЭТАП 3: Проверка токена перед загрузкой компонентов
        guard AppConfig.authToken != nil else {
            print("⚠️ SettingsViewModel: Токен отсутствует, пропускаем загрузку компонентов")
            componentsError = "Требуется авторизация для загрузки компонентов."
            isLoadingComponents = false
            // Отправляем уведомление о необходимости логина
            NotificationCenter.default.post(
                name: NSNotification.Name("SessionExpired"),
                object: nil,
                userInfo: ["message": "Требуется авторизация. Войдите в аккаунт для загрузки компонентов."]
            )
            return
        }
        
        isLoadingComponents = true
        componentsError = nil

        if apiService != nil {
            // Use real API service
            apiService.getComponentsList { [weak self] result in
                DispatchQueue.main.async {
                    switch result {
                    case .success(let components):
                        self?.components = components.map {
                            SettingsComponentStatus(componentId: $0.componentId, isEnabled: $0.isEnabled)
                        }
                    case .failure(let error):
                        // ✅ ЭТАП 3: Обработка unauthorized
                        let networkError = NetworkError.from(error)
                        if case .unauthorized(let message) = networkError {
                            let errorMessage = message ?? "Сессия истекла. Пожалуйста, войдите снова."
                            self?.componentsError = errorMessage
                            // Отправляем уведомление о необходимости логина
                            NotificationCenter.default.post(
                                name: NSNotification.Name("SessionExpired"),
                                object: nil,
                                userInfo: ["message": errorMessage]
                            )
                        } else {
                            self?.componentsError = error.localizedDescription
                        }
                    }
                    self?.isLoadingComponents = false
                }
            }
        } else {
            // Mock implementation for testing
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                self.components = [
                    SettingsComponentStatus(componentId: "emergency", isEnabled: true),
                    SettingsComponentStatus(componentId: "notification", isEnabled: false),
                    SettingsComponentStatus(componentId: "voice", isEnabled: true)
                ]
                self.isLoadingComponents = false
            }
        }
    }

    func toggleComponent(_ component: SettingsComponentStatus) {
        logger.buttonTap("Component Toggle: \(component.componentId)", screen: "Settings")
        guard isAdmin else {
            logger.warn("Component toggle attempted without admin rights", function: #function)
            return
        }
        if let index = components.firstIndex(where: { $0.componentId == component.componentId }) {
            components[index].isEnabled.toggle()
            SyncEngine.shared.publish(
                domain: .settings,
                operation: "component_toggle",
                state: .pending,
                metadata: [
                    "componentId": component.componentId,
                    "enabled": components[index].isEnabled ? "true" : "false"
                ]
            )
            logger.toggleChanged("Component \(component.componentId)", newValue: components[index].isEnabled, screen: "Settings")
        } else {
            logger.error("Component \(component.componentId) not found for toggling")
        }
    }

    func updateProfile(name: String, alias: String) {
        displayName = name
        displayAlias = alias
        UserDefaults.standard.set(name, forKey: "profile_name")
        UserDefaults.standard.set(alias, forKey: "profile_alias")
    }

    @MainActor
    func checkForUpdates() {
        print("✅ Checking for updates...")
        // Prod: open App Store search for ALADDIN (numeric App Store id not yet in repo SSOT).
        // When Store id is known, prefer itms-apps://apps.apple.com/app/idXXXXXXXX.
        guard let url = URL(string: "https://apps.apple.com/search?term=ALADDIN%20Family") else {
            ToastManager.shared.showError(
                LocalizationManager.shared.localized("settings_updates_failed")
            )
            return
        }
        UIApplication.shared.open(url, options: [:]) { ok in
            print(ok
                  ? "✅ Settings: App Store search opened"
                  : "⚠️ Settings: App Store open failed")
        }
        let msg = LocalizationManager.shared.localized("settings_updates_opening")
        ToastManager.shared.showInfo(msg)
        toastService?.showToast(message: msg, type: "info", duration: 2.5)
    }

    func handleBiometricToggle(_ enabled: Bool) {
        print("🔐 Биометрический переключатель изменён: \(enabled)")

        // Проверяем доступность биометрии перед включением
        guard let securityService = securityService,
              securityService.biometricAuthAvailable || !enabled else {
            print("⚠️ Биометрия недоступна на этом устройстве")
            isBiometricEnabled = false // Reactive binding автоматически сохранит в UserDefaults

            // Show toast if available
            if let toastService = toastService {
                toastService.showToast(
                    message: localizedStrings.biometricUnavailable,
                    type: "error",
                    duration: 3.0
                )
            }
            return
        }

        if enabled {
            Task { @MainActor in
                let authenticated = await securityService.authenticateWithBiometrics()
                guard authenticated else {
                    print("⚠️ Биометрия не подтверждена пользователем")
                    self.isBiometricEnabled = false
                    self.toastService?.showToast(
                        message: self.localizedStrings.biometricEnableFailed,
                        type: "error",
                        duration: 3.0
                    )
                    return
                }

                self.isBiometricEnabled = true
                self.toastService?.showToast(
                    message: self.localizedStrings.biometricEnabled,
                    type: "success",
                    duration: 2.0
                )
            }
            return
        }

        // Устанавливаем состояние (reactive binding автоматически сохранит в UserDefaults)
        isBiometricEnabled = false

        // Показываем подтверждение
        if let toastService = toastService {
            toastService.showToast(
                message: localizedStrings.biometricDisabled,
                type: "success",
                duration: 2.0
            )
        }
    }
}

// MARK: - Supporting Types
struct SettingsComponentStatus {
    let componentId: String
    var isEnabled: Bool
}

enum ThemeMode: String, CaseIterable {
    case light = "light"
    case dark = "dark"
    case system = "system"

    var displayName: String {
        let localizationManager = LocalizationManager.shared
        switch self {
        case .light: return localizationManager.localized("theme_light_display")
        case .dark: return localizationManager.localized("theme_dark_display")
        case .system: return localizationManager.localized("theme_system_display")
        }
    }

    var icon: String {
        switch self {
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        case .system: return "gear"
        }
    }
}

// MARK: - Theme Management
extension SettingsViewModel {
    func cycleTheme() {
        selectedTheme = .light
    }

    private func applyTheme(_ theme: ThemeMode) {
        _ = theme
        let style: UIUserInterfaceStyle = .light

        // Мгновенно применяем внешний вид ко всем окнам.
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .forEach { $0.overrideUserInterfaceStyle = style }

        VisualLogger.shared.log(
            "🎨 Theme applied = \(theme.rawValue)",
            level: .success,
            category: "SETTINGS.THEME"
        )
    }

    private func syncNetworkProtectionToggleToServer(enabled: Bool) {
        SyncEngine.shared.publish(
            domain: .settings,
            operation: "network_protection_toggle_start",
            state: .syncing,
            metadata: ["antivirusEnabled": enabled ? "true" : "false"]
        )
        VisualLogger.shared.log(
            "🌐 Settings networkProtection API start (antivirusEnabled=\(enabled))",
            level: .info,
            category: "SETTINGS.API"
        )

        // Локально сохраняем сразу для согласованности с NetworkProtectionSettingsView
        UserDefaults.standard.set(enabled, forKey: "antivirusEnabled")

        let autoSelectServer = UserDefaults.standard.object(forKey: "network_protection_auto_select_server") as? Bool ?? true
        let autoConnectWiFi = UserDefaults.standard.object(forKey: "network_protection_auto_connect_wifi") as? Bool ?? true
        let autoConnectMobile = UserDefaults.standard.object(forKey: "network_protection_auto_connect_mobile") as? Bool ?? false
        let killSwitch = UserDefaults.standard.object(forKey: "network_protection_kill_switch") as? Bool ?? true
        let dnsLeakProtection = UserDefaults.standard.object(forKey: "network_protection_dns_leak_protection") as? Bool ?? true
        let batteryOptimizationEnabled = UserDefaults.standard.object(forKey: "network_protection_battery_optimization") as? Bool ?? true

        Task { @MainActor in
            APIService.shared.updateNetworkProtectionSettings(
                autoSelectServer: autoSelectServer,
                autoConnectWiFi: autoConnectWiFi,
                autoConnectMobile: autoConnectMobile,
                killSwitch: killSwitch,
                dnsLeakProtection: dnsLeakProtection,
                batteryOptimizationEnabled: batteryOptimizationEnabled,
                antivirusEnabled: enabled
            ) { result in
                switch result {
                case .success:
                    SyncEngine.shared.publish(
                        domain: .settings,
                        operation: "network_protection_toggle_success",
                        state: .synced,
                        metadata: ["antivirusEnabled": enabled ? "true" : "false"]
                    )
                    VisualLogger.shared.log(
                        "✅ Settings networkProtection synced (antivirusEnabled=\(enabled))",
                        level: .success,
                        category: "SETTINGS.API"
                    )
                    self.runNetworkProtectionVerifyGetIfEnabled(expectedAntivirusEnabled: enabled)
                case .failure(let error):
                    SyncEngine.shared.publish(
                        domain: .settings,
                        operation: "network_protection_toggle_error",
                        state: .error(error.localizedDescription)
                    )
                    VisualLogger.shared.log(
                        "❌ Settings networkProtection sync failed: \(error.localizedDescription)",
                        level: .error,
                        category: "SETTINGS.API"
                    )
                }
            }
        }
    }

    private func runNetworkProtectionVerifyGetIfEnabled(expectedAntivirusEnabled: Bool) {
        let isVerifyEnabled = UserDefaults.standard.bool(forKey: settingsNetworkVerifyGetFlag)
        guard isVerifyEnabled else { return }

        VisualLogger.shared.log(
            "🧪 SETTINGS RC verify GET start",
            level: .info,
            category: "SETTINGS.API"
        )

        Task { @MainActor in
            APIService.shared.getNetworkProtectionSettings { result in
                switch result {
                case .success(let settings):
                    let ok = settings.antivirusEnabled == expectedAntivirusEnabled
                    VisualLogger.shared.log(
                        ok
                            ? "✅ SETTINGS RC verify GET ok (antivirusEnabled=\(settings.antivirusEnabled))"
                            : "⚠️ SETTINGS RC verify GET mismatch (expected=\(expectedAntivirusEnabled), actual=\(settings.antivirusEnabled))",
                        level: ok ? .success : .warning,
                        category: "SETTINGS.API"
                    )
                case .failure(let error):
                    VisualLogger.shared.log(
                        "❌ SETTINGS RC verify GET failed: \(error.localizedDescription)",
                        level: .error,
                        category: "SETTINGS.API"
                    )
                }
            }
        }
    }
}

// MARK: - Notification Initialization
extension SettingsViewModel {
    func initializeNotifications() {
        Task {
            let granted = await NotificationManager.shared.requestAuthorizationIfNeeded()
            logNotificationAuthResult(granted)
        }
    }

    private func logNotificationAuthResult(_ granted: Bool) {
        if granted {
            print("🔔 Разрешение на уведомления получено")
        } else {
            print("🔕 Разрешение на уведомления отклонено")
        }
    }
}

// Mock services are defined in SettingsScreen file

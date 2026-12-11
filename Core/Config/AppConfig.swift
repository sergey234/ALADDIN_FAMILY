import Foundation
import Security

/// Compile-time contract for the binary submitted to App Store Review.
///
/// Keep non-App-Store distribution code in the repository, but make restricted
/// features unreachable in the signed App Store binary.
enum AppStoreBuildPolicy {
    #if APP_STORE_BUILD
    static let isAppStoreBuild = true
    static let allowsAlternativePayments = false
    /// Bypass / Safe Sites (DNS) card on Family — entitlement `dns-settings` is in ALADDIN.entitlements + TF profile.
    static let allowsSmartDNS = true
    /// WAVE3 A1 — owner GO 2026-10-17: Family Controls Distribution Assigned + profiles.
    static let allowsSystemFamilyControls = true
    /// WAVE3 G — «Срочный сигнал семье» (HealthKit / motion); portal HealthKit on App ID required for CI profile.
    static let allowsHealthKitIntegration = true
    /// WAVE3 D1 — flip to true together with `critical-alerts` in ALADDIN.entitlements once `VX53USXWCJ` is Assigned and APP profile regenerated.
    static let allowsCriticalAlerts = false
    /// WAVE3 E1 — Communication Notifications enabled on App ID (owner GO build 10).
    static let allowsCommunicationNotifications = true
    /// WAVE3 F2 — system Content Filter (no Packet Tunnel). Portal C3 done 2026-10-17; appex `ai.aladdin.ContentFilter`.
    static let allowsSystemContentFilter = true
    #else
    static let isAppStoreBuild = false
    static let allowsAlternativePayments = true
    static let allowsSmartDNS = true
    static let allowsSystemFamilyControls = true
    static let allowsHealthKitIntegration = true
    static let allowsCriticalAlerts = false
    static let allowsCommunicationNotifications = true
    static let allowsSystemContentFilter = true
    #endif
}

/**
 * ⚙️ App Config
 * Конфигурация приложения
 * Настройки для подключения к Python backend
 */

struct AppConfig {
    
    // MARK: - API Configuration
    
    /// Окружения API
    enum Environment {
        case development
        case staging
        case production
        
        var baseURL: String {
            switch self {
            case .development:
                return "https://aladdin-ai.ru"  // Используем payment_service
            case .staging:
                return "https://aladdin-ai.ru"  // Используем payment_service
            case .production:
                return "https://aladdin-ai.ru"  // Используем payment_service
            }
        }
    }
    
    /// Текущее окружение
    static let currentEnvironment: Environment = {
        #if DEBUG
        return .development
        #else
        return .production
        #endif
    }()
    
    /**
     * URL вашего Python backend
     * ВАЖНО: Измените на свой реальный URL!
     */
    static let apiBaseURL: String = currentEnvironment.baseURL

    /// WebSocket URL для companion voice (`?token=` ephemeral).
    static func companionVoiceWebSocketURL(token: String) -> URL? {
        var base = apiBaseURL
        if base.hasPrefix("https://") {
            base = "wss://" + base.dropFirst("https://".count)
        } else if base.hasPrefix("http://") {
            base = "ws://" + base.dropFirst("http://".count)
        }
        let encoded = token.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? token
        return URL(string: "\(base)\(Endpoint.aiVoiceRealtime)?token=\(encoded)")
    }
    
    /// Использовать Mock API вместо реального (только для DEBUG)
    /// ✅ ИСПРАВЛЕНО: Продакшен использует реальный API
    static let useMockAPI: Bool = {
        #if DEBUG && USE_MOCK_FOR_DEVELOPMENT
        return true  // Только для разработки с флагом USE_MOCK_FOR_DEVELOPMENT
        #else
        return false // Продакшен использует реальный API
        #endif
    }()
    
    /// Режим съёмки скриншотов (принудительно включает русский язык)
    static let screenshotMode: Bool = false
    
    /// Показывать отладочные оверлеи
    static let showDebugOverlays: Bool = false

    // MARK: - Content manifest (G1 / G3)

    /// В **Release** (после W1-3): при `true` манифест без валидной ECDSA P-256 подписи не применяется.  
    /// См. `docs/CONTENT_MANIFEST_SIGNATURE_POLICY_G3.md`, `docs/ADR-CONTENT-PERSISTENCE-G1.md`.
    static let contentManifestRequireValidSignature: Bool = {
        #if DEBUG
        return false
        #else
        return true
        #endif
    }()

    /// Лимит байт под `Application Support/ContentPayloads` (G2 / W1-2). `0` — без eviction.
    static let contentPayloadDiskCacheMaxBytes: Int = 250 * 1024 * 1024

    /// Минимальная плотность каталога: сколько элементов контента должно быть в каждой категории.
    static let contentCatalogMinItemsPerCategory: Int = 3

    /// Base64 raw P-256 публичный ключ для проверки подписи манифеста; `Info.plist` `CONTENT_MANIFEST_SIGNING_PUBLIC_KEY_BASE64`.
    static var contentManifestSigningPublicKeyBase64: String {
        let raw = Bundle.main.object(forInfoDictionaryKey: "CONTENT_MANIFEST_SIGNING_PUBLIC_KEY_BASE64") as? String
        return raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
    
    // ✅ ИСПРАВЛЕНИЕ #5: Метод для безопасной проверки доступности API
    static func isAPIURLValid() -> Bool {
        guard !apiBaseURL.isEmpty else { return false }
        // Если localhost в DEBUG режиме - всегда возвращаем true (будет ошибка при запросе, но не краш)
        #if DEBUG
        return true
        #else
        return apiBaseURL.hasPrefix("https://")
        #endif
    }
    
    // MARK: - Auth
    
    /// In-memory auth token cache. `nil` = cold; `.some(optional)` = warmed (token may be absent).
    /// Mitigates 8BADF00D: SwiftUI body/layout must not hit `SecItemCopyMatching` on every read.
    private static let authTokenLock = NSLock()
    private static var authTokenCached: String?? = nil

    #if DEBUG
    /// How many times authToken filled from Keychain/legacy (cold path).
    private(set) static var authTokenKeychainFillCount: Int = 0

    /// Unit tests only — reset memory cache + fill counter.
    static func resetAuthTokenCacheForTests() {
        authTokenLock.lock()
        authTokenCached = nil
        authTokenKeychainFillCount = 0
        authTokenLock.unlock()
    }
    #endif

    /// Warm cache once at launch (deferred bootstrap / init). Safe to call repeatedly.
    static func warmAuthTokenCache() {
        authTokenLock.lock()
        let alreadyWarm = authTokenCached != nil
        authTokenLock.unlock()
        guard !alreadyWarm else { return }
        _ = loadAuthTokenFromStoreFillingCache()
    }

    private static func loadAuthTokenFromStoreFillingCache() -> String? {
        #if DEBUG
        if Thread.isMainThread {
            print("⚠️ AppConfig.authToken: Keychain fill on main — prefer warmAuthTokenCache() before UI body")
        }
        authTokenLock.lock()
        authTokenKeychainFillCount += 1
        authTokenLock.unlock()
        #endif

        var value: String? = KeychainManager.shared.loadString(forKey: .authToken)
        if value == nil,
           let legacy = UserDefaults.standard.string(forKey: AppConfig.UserDefaultsKeys.authToken) {
            KeychainManager.shared.save(legacy, forKey: .authToken)
            UserDefaults.standard.removeObject(forKey: AppConfig.UserDefaultsKeys.authToken)
            value = legacy
        }

        authTokenLock.lock()
        authTokenCached = .some(value)
        authTokenLock.unlock()
        return value
    }

    /**
     * Токен авторизации (если есть)
     * Хранится в Keychain; горячий путь читает память после `warmAuthTokenCache()` / set.
     * Легаси-копия в UserDefaults при первом cold-fill переносится в Keychain.
     */
    static var authToken: String? {
        get {
            authTokenLock.lock()
            if let warmed = authTokenCached {
                authTokenLock.unlock()
                return warmed
            }
            authTokenLock.unlock()
            return loadAuthTokenFromStoreFillingCache()
        }
        set {
            authTokenLock.lock()
            authTokenCached = .some(newValue)
            authTokenLock.unlock()
            if let token = newValue {
                KeychainManager.shared.save(token, forKey: .authToken)
                UserDefaults.standard.removeObject(forKey: AppConfig.UserDefaultsKeys.authToken)
            } else {
                KeychainManager.shared.delete(forKey: .authToken)
                UserDefaults.standard.removeObject(forKey: AppConfig.UserDefaultsKeys.authToken)
            }
        }
    }
    
    // MARK: - App Info
    
    static let appVersion = "1.0.3"
    static let buildNumber = "41"
    /// Маркер совместимости с контрактом API (см. `docs/P0_API_CONTRACTS.md`). Поднимать при ломающих изменениях сервера.
    static let apiContractVersion = "2026.05.10"
    /// Минимальный CFBundleVersion клиента, ожидаемый для текущего прод-контракта (ручной bump при breaking changes).
    static let minimumClientBuildForApiContract = "41"
    static let bundleIdentifier = "ai.aladdin"
    static let appName = "ALADDIN"
    static let appDisplayName = "ALADDIN - AI Защита Семьи"
    /// Apple ID в App Store Connect (ALADDIN AI · SAUDAPAYDI). Lookup: `bundleId=ai.aladdin`.
    static let appStoreID = "6809577681"
    /// Страница приложения в App Store (https — для шаринга / браузера).
    static var appStoreProductURL: URL {
        URL(string: "https://apps.apple.com/app/id\(appStoreID)")!
    }
    /// Форма отзыва в **приложении** App Store (`itms-apps` — не Safari).
    /// На Simulator App Store нет → open упадёт / Safari «недействителен»; проверять на устройстве.
    static var appStoreWriteReviewURL: URL {
        URL(string: "itms-apps://itunes.apple.com/app/id\(appStoreID)?action=write-review")!
    }
    /// HTTPS-вариант той же страницы отзыва (fallback / копирование ссылки).
    static var appStoreWriteReviewHTTPSURL: URL {
        URL(string: "https://apps.apple.com/app/id\(appStoreID)?action=write-review")!
    }

    /// Маркетинговое имя в шапке/онбординге: ключ `app.name` в `Localizable.strings` (сейчас «ALADDIN AI»). Если таблица не подхватилась, не показываем сырой ключ `app.name`.
    static var localizedAppMarketingName: String {
        Bundle.main.localizedString(forKey: "app.name", value: "ALADDIN AI", table: nil)
    }

    /// Подзаголовок под логотипом: ключ `app.tagline` в `Localizable.strings`.
    static var localizedAppMarketingTagline: String {
        Bundle.main.localizedString(forKey: "app.tagline", value: "AI Family Protection", table: nil)
    }

    // MARK: - Support (Telegram)

    /// Имя бота поддержки **без** `@`. Задаётся ключом `SUPPORT_TELEGRAM_BOT_USERNAME` в Info.plist; если ключ пуст — используется официальный бот @AladdinchatAI_bot.
    static var supportTelegramBotUsername: String {
        let raw = (Bundle.main.object(forInfoDictionaryKey: "SUPPORT_TELEGRAM_BOT_USERNAME") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        if !trimmed.isEmpty { return trimmed }
        return "AladdinchatAI_bot"
    }

    /// Параметр `start` для deep link (Telegram: `A-Za-z0-9_`, до 64 символов) — бот может связать тикет с билдом/временем.
    static func supportTelegramStartToken() -> String {
        let ts = Int(Date().timeIntervalSince1970)
        let raw = "ios\(buildNumber)_\(ts)"
        let filtered = raw.filter { $0.isLetter || $0.isNumber || $0 == "_" }
        let base = filtered.isEmpty ? "ios" : filtered
        return String(base.prefix(64))
    }
    
    // MARK: - API Endpoints
    
    enum Endpoint {
        // Network Protection
        static let networkProtectionStatus = "/api/network-protection/status"
        static let networkProtectionConnect = "/api/network-protection/connect"
        static let networkProtectionDisconnect = "/api/network-protection/disconnect"
        static let networkProtectionServers = "/api/network-protection/servers"
        static let networkProtectionSettings = "/api/network-protection/settings"
        static let networkProtectionConfig = "/api/network-protection/config"
        static let networkProtectionStats = "/api/network-protection/stats"
        
        // Family
        static let createFamily = "/api/family/create"
        static let joinFamily = "/api/family/join"
        static let familyInviteCreate = "/api/family/invite/create"
        static let familyInvitePreflight = "/api/family/invite/preflight"
        static let recoverFamily = "/api/family/recover"
        static let loginByRecoveryCode = "/api/auth/login-by-recovery-code"
        static let familyMembers = "/api/family/members"
        static let addFamilyMember = "/api/family/add"
        static let removeFamilyMember = "/api/family/remove"
        static let memberProfile = "/api/family/member"
        static let familyStats = "/api/family/stats"
        static let familyReconcile = "/api/family/reconcile"
        static let familySafeWord = "/api/family/safe-word"
        static let familySafeWordVerify = "/api/family/safe-word/verify"
        static let familyHabitReminders = "/api/family/habit-reminders"
        static let familySharedList = "/api/family/list"
        static let familyChallenges = "/api/family/challenges"
        static let familyIncidents = "/api/family/incidents"
        static let familyImOk = "/api/family/im-ok"
        static let familyUrgentSignal = "/api/family/urgent-signal"
        static let familyPresence = "/api/family/presence"
        static let promoRedeem = "/api/promo/redeem"
        /// WAVE3 L4 — child device reports geofence enter/exit → parent APNs
        static let familyGeofenceEvent = "/api/family/geofence-event"
        /// Phase C — member finished a trip → parent APNs (MAIN deploy required)
        static let familyTripEvent = "/api/family/trip-event"
        /// Last place signal and last shared point for the family. One row per person.
        static let familyWherePhone = "/api/family/where-phone"
        static let familyWherePhonePoint = "/api/family/where-phone/point"
        static let familyLocationHistory = "/api/family/location-history"

        // Family Chat
        static let familyChatMessages = "/api/family/chat/messages"
        static let familyChatSend = "/api/family/chat/send"
        // E1.2 E2EE key directory
        static let familyChatE2EEKeysRegister = "/api/family/chat/e2ee/keys/register"
        static let familyChatE2EEKeys = "/api/family/chat/e2ee/keys"
        static let familyChatE2EEKeysDevice = "/api/family/chat/e2ee/keys/device"
        static let familyChatE2EESenderKeysDistribute = "/api/family/chat/e2ee/sender-keys/distribute"
        static let familyChatE2EESenderKeys = "/api/family/chat/e2ee/sender-keys"
        static let familyChatE2EEKeysRevoke = "/api/family/chat/e2ee/keys/revoke"
        static let familyChatUploadMediaCiphertext = "/api/family/chat/upload-media-ciphertext"
        
        // Components (42 components API)
        static let componentStatus = "/api/components/status"
        static let componentStatusBatch = "/api/components/batch/status"  // 🚀 Batch endpoint для оптимизации
        static let componentEnable = "/api/components/enable"
        static let componentDisable = "/api/components/disable"
        // Конфигурация конкретного компонента: GET/POST /api/components/configuration/{component_id}
        static let componentConfiguration = "/api/components/configuration"
        static let componentBulkUpdate = "/api/components/bulk-update"  // Массовое обновление компонентов
        static let componentsList = "/api/components/list"  // ✅ ЗАДАЧА 22: Список всех компонентов
        static let componentsHealth = "/api/components/health"  // ✅ ЗАДАЧА 22: Общее здоровье компонентов
        
        // Analytics
        static let analytics = "/api/analytics"
        static let threats = "/api/analytics/threats"
        static let topThreats = "/api/analytics/top-threats"

        // ✅ ЗАДАЧА 65: Metrics upload endpoint
        static let metricsUpload = "/api/metrics/upload"

        // Component Reports
        // Driving Reports
        static let drivingReports = "/api/reports/driving"
        static let drivingStats = "/api/reports/driving/stats"
        static let drivingExport = "/api/reports/driving/export"
        
        // MARK: Explicit Security API (B1 canonical — docs/IOS_EXPLICIT_API_MATRIX.md)

        // Antifake (B2-01)
        static let antifakeCheckText = "/api/antifake/check/text"
        static let antifakeCheckUrl = "/api/antifake/check/url"
        /// Free “where does this link go”. No login. The page is not opened.
        static let publicLinkPreview = "/api/public/link-preview"
        static let antifakeCheckAudio = "/api/antifake/check/audio"
        static let antifakeCheckVideo = "/api/antifake/check/video"
        static let antifakeCheckDocument = "/api/antifake/check/document"
        static let antifakeCallAnalyze = "/api/antifake/call/analyze"
        static func antifakeJob(id: String) -> String { "/api/antifake/jobs/\(id)" }
        static let antifakeMetrics = "/api/antifake/metrics"
        static let antifakeQuota = "/api/antifake/quota"
        static let antifakeCallDirectory = "/api/antifake/call-directory"
        static let antifakeSettings = "/api/antifake/settings"
        static let antifakeReport = "/api/antifake/report"
        static let antifakeAppeal = "/api/antifake/appeal"
        static let antifakeFeedback = "/api/antifake/feedback"
        static let antifakeWhitelist = "/api/antifake/whitelist"
        static let antifakeFamilyPushToken = "/api/antifake/family/push-token"
        static let antifakeFamilyReports = "/api/antifake/family/reports"
        static let antifakeFamilyShareVerdict = "/api/antifake/family/share-verdict"
        static let antifakeFamilyCDStatus = "/api/antifake/family/cd-status"

        // Dark Web Monitoring (explicit B1-02)
        static let darkWebLeaks = "/api/darkweb/leaks"
        static let darkWebLeaksList = "/api/darkweb/leaks"
        static let darkWebStats = "/api/darkweb/stats"
        static let darkWebScans = "/api/darkweb/scans"
        static let darkWebResolve = "/api/darkweb/resolve"
        static let darkWebScanStart = "/api/darkweb/scan/start"
        /// Alias → canonical `/api/darkweb/scan/start` (legacy name kept for call sites)
        static let darkWebScanSecure = "/api/darkweb/scan/start"
        /// Fast check path on explicit router
        static let darkWebScanFast = "/api/darkweb/check"

        // Identity Theft (explicit B1-03)
        static let identityTheftAttempts = "/api/identity-theft/attempts"
        static let identityTheftStats = "/api/identity-theft/stats"
        static let identityTheftDetect = "/api/identity-theft/detect"
        static let identityTheftMonitorCredit = "/api/identity-theft/monitor/credit"
        static let identityTheftCheckFraud = "/api/identity-theft/check/fraud"
        static let identityTheftAllow = "/api/identity-theft/allow"
        static let identityTheftBlock = "/api/identity-theft/block"
        /// Legacy-only until SEC-06-P2; may 404 on explicit stack
        static let identityTheftWhitelist = "/api/identity-theft/whitelist"

        // Location Bubble + Data Cleanup (explicit B1-04/05)
        static let locationStats = "/api/location-bubble/stats"
        static let locationRequests = "/api/location-bubble/requests"
        static let locationAllow = "/api/location-bubble/allow"
        static let locationBlock = "/api/location-bubble/block"
        static let locationUpdateAccuracy = "/api/location-bubble/update-accuracy"
        static let locationBubbleSettings = "/api/location-bubble/settings"
        static let dataCleanupStats = "/api/data-cleanup/stats"
        static let dataCleanupRecords = "/api/data-cleanup/records"
        static let dataCleanupStart = "/api/data-cleanup/start"

        // Parental Monitoring (explicit B1-10)
        static let parentalMonitoringDetail = "/api/parental-control/monitoring/detail"
        static let parentalMonitoringEvents = "/api/parental-control/monitoring/events"

        // Mobile Security (explicit B1-09)
        static let mobileAppLock = "/api/mobile/app_lock"
        static let mobileBiometric = "/api/mobile/biometric"
        static let mobileSecurityCheck = "/api/mobile/security/check"
        static let mobileScan = "/api/mobile/scan"

        // Phishing (B5-03)
        static let phishingSensitivity = "/api/phishing/sensitivity"

        // Privacy Reports (anti-tracker — legacy, no explicit B1 yet)
        static let antiTrackerStats = "/api/reports/privacy/tracker/stats"
        static let topTrackers = "/api/reports/privacy/tracker/top"
        static let trackerWhitelist = "/api/reports/privacy/tracker/whitelist"

        // AI Categories
        static let aiCategoriesStats = "/api/reports/ai-categories/stats"
        static let aiCategoryReports = "/api/reports/ai-categories/reports"
        static let aiCategoriesAllow = "/api/reports/ai-categories/allow"
        static let aiCategoriesBlock = "/api/reports/ai-categories/block"
        
        // AI Assistant
        static let aiChat = "/api/ai/chat"
        static let aiSendMessage = "/api/ai/message"

        // AI Assistant (новые endpoints для полной интеграции)
        static let aiAssistantChat = "/api/ai/assistant/chat"
        static let aiAssistantStream = "/api/ai/assistant/stream"        // ✅ Новый SSE streaming endpoint для токенов
        static let aiAssistantHistory = "/api/ai/assistant/history"
        static let aiAssistantFeedback = "/api/ai/assistant/feedback"
        static let aiAssistantCapabilities = "/api/ai/assistant/capabilities"
        static let aiAssistantAnalyzeThreat = "/api/ai/assistant/analyze_threat"
        static let aiAssistantRecommendations = "/api/ai/assistant/recommendations"
        static let aiAssistantReportIncident = "/api/ai/assistant/report_incident"
        static let aiAssistantSecurityTips = "/api/ai/assistant/security_tips"

        /// Telegram AI bot — iOS «Подключить Telegram» (JWT → 6-char `/link` code).
        static let telegramLinkCode = "/api/telegram/link-code"

        // AI Family Companion (Aladdin / Unicorn) — see docs/GROK_COMPANION_ARCHITECTURE_FOR_ALADDIN.md
        static let aiCompanionCharacters = "/api/ai/companion/characters"
        static let aiCompanionDomains = "/api/ai/companion/domains"
        static let aiCompanionWorkspaces = "/api/ai/companion/workspaces"
        static let aiCompanionCogs = "/api/ai/companion/cogs"
        static let aiCompanionMediaImage = "/api/ai/companion/media/image"
        static let aiCompanionMediaVideo = "/api/ai/companion/media/video"
        static let aiCompanionState = "/api/ai/companion/state"
        static let aiCompanionChat = "/api/ai/companion/chat"
        static let aiCompanionStream = "/api/ai/companion/stream"
        static let aiCompanionConsent = "/api/ai/companion/consent"
        static let aiCompanionMemory = "/api/ai/companion/memory"
        static let aiCompanionMemoryExport = "/api/ai/companion/memory/export"
        static let aiCompanionProfile = "/api/ai/companion/profile"
        static let aiCompanionTeenSettings = "/api/ai/companion/profile/teen-settings"
        static let aiCompanionFeedback = "/api/ai/companion/feedback"
        static let aiCompanionCosmetics = "/api/ai/companion/cosmetics"
        static let aiCompanionLegal = "/api/ai/companion/legal"
        static let aiCompanionThreads = "/api/ai/companion/threads"
        static func aiCompanionThreadMessages(threadId: String) -> String {
            "/api/ai/companion/threads/\(threadId)/messages"
        }

        // AI Platform (shared infra — Family + future Adult app)
        static let aiPlatformCapabilities = "/api/ai/platform/capabilities"
        static let aiCompanionCapabilities = "/api/ai/companion/capabilities"
        static let aiCompanionTTS = "/api/ai/companion/tts"
        static let aiCompanionSTT = "/api/ai/companion/stt"
        static let aiCompanionAnalytics = "/api/ai/companion/analytics"
        static let aiPlatformChat = "/api/ai/platform/chat"
        static let aiPlatformThreads = "/api/ai/platform/threads"
        static let aiPlatformProfile = "/api/ai/platform/profile"
        static let aiVoiceEphemeralToken = "/api/ai/voice/ephemeral-token"
        static let aiVoiceRealtime = "/api/ai/voice/realtime"

        // Wellness (Phase 1 — emotional support hub)
        static let wellnessPillars = "/api/wellness/pillars"
        static let wellnessSessionPillar = "/api/wellness/session/pillar"
        static let wellnessSessionEnd = "/api/wellness/session/end"
        static let wellnessEscalationLevel = "/api/wellness/escalation/level"
        static let wellnessReferral = "/api/wellness/referral"
        static let wellnessCrisisStatus = "/api/wellness/crisis/status"
        static let wellnessCrisisOpen = "/api/wellness/crisis/open"
        static let wellnessConsent = "/api/wellness/consent"
        static let wellnessCheckin = "/api/wellness/checkin"
        static let wellnessCheckinToday = "/api/wellness/checkin/today"
        static let wellnessJournal = "/api/wellness/journal"
        static let wellnessTriggersStatus = "/api/wellness/triggers/status"
        static let wellnessNudgeIdleDismiss = "/api/wellness/nudges/idle/dismiss"
        static let wellnessSettings = "/api/wellness/settings"
        static let wellnessParentShare = "/api/wellness/settings/parent-share"
        static let wellnessPhqLiteSchema = "/api/wellness/assessments/phq-lite/schema"
        static let wellnessPhqLiteSubmit = "/api/wellness/assessments/phq-lite/submit"
        static let wellnessPhq9Schema = "/api/wellness/assessments/phq-9/schema"
        static let wellnessPhq9Submit = "/api/wellness/assessments/phq-9/submit"
        static let wellnessGad7Schema = "/api/wellness/assessments/gad-7/schema"
        static let wellnessGad7Submit = "/api/wellness/assessments/gad-7/submit"
        static let wellnessMbiLiteSchema = "/api/wellness/assessments/mbi-lite/schema"
        static let wellnessMbiLiteSubmit = "/api/wellness/assessments/mbi-lite/submit"
        static let wellnessOutcomesDismissPrompt = "/api/wellness/outcomes/dismiss-prompt"
        static let wellnessReflectiveModes = "/api/wellness/reflective/modes"
        static let wellnessTraumaCheck = "/api/wellness/trauma/check"
        static let wellnessAlliance = "/api/wellness/alliance"
        static let wellnessHubCopy = "/api/wellness/hub/copy"
        static let wellnessWeeklyMeaning = "/api/wellness/weekly-meaning"
        static let wellnessWeeklyMeaningDismiss = "/api/wellness/weekly-meaning/dismiss"
        static let wellnessStreaks = "/api/wellness/streaks"
        static let wellnessTogetherSession = "/api/wellness/together/session"
        static let wellnessClinicianExport = "/api/wellness/export/clinician"
        static let wellnessFamilyThemes = "/api/wellness/family/themes"
        static let wellnessParentPlaybook = "/api/wellness/parent/playbook"
        static let wellnessExportPdfLabels = "/api/wellness/export/pdf-labels"
        static let wellnessWidgetCopy = "/api/wellness/widget/copy"
        static let wellnessPremiumEligibility = "/api/wellness/premium/eligibility"
        static let wellnessValuesCard = "/api/wellness/humanistic/values-card"
        static let wellnessSleepStories = "/api/wellness/sleep/stories"
        static let wellnessSeasonalPlaybooks = "/api/wellness/seasonal/playbooks"
        static let wellnessFamilyTalkPrompts = "/api/wellness/family/talk-prompts"
        static let wellnessHabits = "/api/wellness/habits"
        static let wellnessExamPlan = "/api/wellness/exam-plan"
        static let wellnessSocialGoalsDismiss = "/api/wellness/social-goals/dismiss"
        static let wellnessTogetherActivity = "/api/wellness/together/activity"
        static let familyElderlyFallAlert = "/api/family/elderly/fall-alert"
        static let familyElderlyScamCallAlert = "/api/family/elderly/scam-call-alert"
        static let wellnessStudentMode = "/api/wellness/profile/student-mode"
        static let wellnessDetoxChallenge = "/api/wellness/detox/challenge"
        static let wellnessDetoxChallengeStart = "/api/wellness/detox/challenge/start"
        static let wellnessDetoxChallengeDay = "/api/wellness/detox/challenge/day"
        static let wellnessPsychLibraryManifest = "/api/wellness/psych-library/manifest"
        static let wellnessPillarRive = "/api/wellness/pillar/rive"
        static let wellnessErrorsCatalog = "/api/wellness/errors/catalog"
        static let wellnessSessionSuggestPillar = "/api/wellness/session/suggest-pillar"
        static let wellnessSessionLoop = "/api/wellness/session/loop"
        static let wellnessSessionRecap = "/api/wellness/session/recap"
        static let wellnessExercisesCatalog = "/api/wellness/exercises/catalog"
        static let wellnessExercisesActive = "/api/wellness/exercises/active"
        static let wellnessExercisesStart = "/api/wellness/exercises/start"
        static let wellnessTimeline = "/api/wellness/timeline"
        static let wellnessOutcomes = "/api/wellness/outcomes"
        static let wellnessDreams = "/api/wellness/dreams"

        static func wellnessExerciseStep(_ id: Int) -> String {
            "/api/wellness/exercises/\(id)/step"
        }

        // ✅ ГЕЙМИФИКАЦИЯ: Gamification endpoints (30 endpoints)
        // Баланс единорогов (4 endpoints)
        static let gamificationBalance = "/api/gamification/balance"
        // OpenAPI exposes balance operations on base endpoint and /{userId}
        static let gamificationBalanceAdd = "/api/gamification/balance"
        static let gamificationBalanceSubtract = "/api/gamification/balance"
        /// List of balance operations (see `docs/API_DOCUMENTATION_NEW_ENDPOINTS.md`).
        static let gamificationBalanceHistory = "/api/gamification/balance/history"
        
        // Награды (6 endpoints)
        static let gamificationRewards = "/api/gamification/rewards"
        static let gamificationRewardsClaim = "/api/gamification/rewards/claim"
        static let gamificationRewardsHistory = "/api/gamification/rewards/history"
        static let gamificationRewardsGive = "/api/gamification/rewards/give"
        static let gamificationRewardsShop = "/api/gamification/rewards/shop"
        static let gamificationRewardsPurchase = "/api/gamification/rewards/purchase"

        // Достижения (5 endpoints)
        static let gamificationAchievements = "/api/gamification/achievements"
        static let gamificationAchievementsUnlock = "/api/gamification/achievements/unlock"
        static let gamificationAchievementsProgress = "/api/gamification/achievements/progress"
        static let gamificationAchievement = "/api/gamification/achievements" // /{achievementId}
        static let gamificationAchievementsClaim = "/api/gamification/achievements/claim"

        // Турниры (6 endpoints)
        static let gamificationTournaments = "/api/gamification/tournaments"
        static let gamificationTournamentsJoin = "/api/gamification/tournaments/join"
        static let gamificationTournament = "/api/gamification/tournaments" // /{tournamentId}
        static let gamificationTournamentsLeaderboard = "/api/gamification/tournaments/leaderboard"
        static let gamificationTournamentsLeave = "/api/gamification/tournaments/leave"
        static let gamificationTournamentsHistory = "/api/gamification/tournaments/history"

        // Настройки игр (4 endpoints)
        static let gamificationSettings = "/api/gamification/settings"
        static let gamificationSettingsUpdate = "/api/gamification/settings/update"
        static let gamificationSettingsNotifications = "/api/gamification/settings/notifications"
        static let gamificationSettingsNotificationsUpdate = "/api/gamification/settings/notifications/update"

        // Прогресс игр (5 endpoints)
        static let gamificationProgress = "/api/gamification/progress"
        static let gamificationProgressUpdate = "/api/gamification/progress/update"
        static let gamificationProgressStats = "/api/gamification/progress/stats"
        static let gamificationProgressLevel = "/api/gamification/progress/level"
        static let gamificationProgressReset = "/api/gamification/progress/reset"
        
        // ✅ РОДИТЕЛЬСКИЙ КОНТРОЛЬ: Parental Control Sync endpoints (20 endpoints)
        // Настройки (5 endpoints)
        static let parentalControlSettings = "/api/parental-control/settings" // /{familyId}
        static let parentalControlSettingsUpdate = "/api/parental-control/settings/update"
        static let parentalControlSettingsHistory = "/api/parental-control/settings/history"
        static let parentalControlSettingsSync = "/api/parental-control/settings/sync"
        static let parentalControlSettingsConflicts = "/api/parental-control/settings/conflicts"
        
        // Лимиты времени (4 endpoints)
        /// WAVE 2: child POST / parent GET Screen Time usage aggregates (no opaque tokens).
        static let parentalControlScreenTimeUsage = "/api/parental-control/screen-time/usage"
        static let parentalControlTimeLimits = "/api/parental-control/time-limits" // /{childId}
        static let parentalControlTimeLimitsUpdate = "/api/parental-control/time-limits/update"
        static let parentalControlTimeLimitsHistory = "/api/parental-control/time-limits/history"
        static let parentalControlTimeLimitsReset = "/api/parental-control/time-limits/reset"
        
        // Расписания (4 endpoints)
        static let parentalControlSchedules = "/api/parental-control/schedules" // /{childId}
        static let parentalControlSchedulesUpdate = "/api/parental-control/schedules/update"
        static let parentalControlSchedulesHistory = "/api/parental-control/schedules/history"
        static let parentalControlSchedulesDelete = "/api/parental-control/schedules/delete"
        
        // Геозоны (4 endpoints)
        static let parentalControlGeofences = "/api/parental-control/geofences" // /{childId}
        static let parentalControlGeofencesAdd = "/api/parental-control/geofences/add"
        static let parentalControlGeofencesUpdate = "/api/parental-control/geofences/update"
        static let parentalControlGeofencesDelete = "/api/parental-control/geofences" // /{geofenceId}
        
        // Блокировки приложений (3 endpoints)
        static let parentalControlAppBlocks = "/api/parental-control/app-blocks" // /{childId}
        static let parentalControlAppBlocksUpdate = "/api/parental-control/app-blocks/update"
        static let parentalControlAppBlocksSync = "/api/parental-control/app-blocks/sync"
        
        // Parental Control (старые endpoints - оставляем для обратной совместимости)
        // ✅ ИСПРАВЛЕНО: Убрали /api/ из начала, т.к. baseURL уже содержит /api
        static let parentalControl = "/api/parental/control"
        static let applyBlocking = "/api/v1/parental-control/blocking"
        static let applyRules = "/api/v1/parental-control/rules"
        static let getAccessRequests = "/api/v1/parental-control/access-requests"
        static let handleAccessRequest = "/api/v1/parental-control/access-requests"
        static let getStats = "/api/parental-control/stats"
        static let updateLimits = "/api/parental/limits"
        static let blockDevice = "/api/parental/block"
        
        // User (старые endpoints - оставляем для обратной совместимости)
        static let profile = "/api/user/profile"
        static let updateProfile = "/api/user/update"
        static let changePassword = "/api/user/password"
        static let deleteAccount = "/api/user/delete"
        static let twoFactorStatus = "/api/user/2fa/status"
        static let twoFactorUpdate = "/api/user/2fa/update"
        
        // ✅ ЭТАП 2: Профиль пользователя (5 endpoints)
        static let userProfileSync = "/api/user/profile/sync"
        static let userProfileUpdate = "/api/user/profile/update"
        static let userProfileHistory = "/api/user/profile/history"
        static let userProfilePrivacy = "/api/user/profile/privacy"
        static let userProfilePrivacyUpdate = "/api/user/profile/privacy/update"
        
        // ✅ ЭТАП 2: Тарифы и подписки (8 endpoints)
        static let subscriptionSync = "/api/subscription/sync"
        static let subscriptionUpdate = "/api/subscription/update"
        static let subscriptionPurchaseHistory = "/api/subscription/purchase-history"
        static let subscriptionStatus = "/api/subscription/status"
        static let subscriptionStatusUpdate = "/api/subscription/status/update"
        static let subscriptionAutoRenewal = "/api/subscription/auto-renewal"
        static let subscriptionAutoRenewalUpdate = "/api/subscription/auto-renewal/update"
        static let subscriptionCancel = "/api/subscription/cancel"
        static let subscriptionEventsBatch = "/api/subscription/events/batch"
        
        // ✅ ЭТАП 2: Настройки приложения (10 endpoints)
        static let appSettingsSync = "/api/settings/sync"
        static let appSettingsUpdate = "/api/settings/update"
        static let appSettingsTheme = "/api/settings/theme"
        static let appSettingsThemeUpdate = "/api/settings/theme/update"
        static let appSettingsLanguage = "/api/settings/language"
        static let appSettingsLanguageUpdate = "/api/settings/language/update"
        static let appSettingsNotifications = "/api/settings/notifications"
        static let appSettingsNotificationsUpdate = "/api/settings/notifications/update"
        static let appSettingsBiometry = "/api/settings/biometry"
        static let appSettingsBiometryUpdate = "/api/settings/biometry/update"
        
        // ✅ ЭТАП 2: Геолокация и геозоны (7 endpoints)
        static let locationGeofencesSync = "/api/location/geofences/sync"
        static let locationGeofencesUpdate = "/api/location/geofences/update"
        static let locationGeofencesDelete = "/api/location/geofences" // /{geofenceId}
        static let locationMovementHistory = "/api/location/movement-history"
        static let locationMovementHistoryUpdate = "/api/location/movement-history/update"
        static let locationStatus = "/api/location/status"
        static let locationStatusUpdate = "/api/location/status/update"
        
        // ✅ ЭТАП 2: Семейный чат (офлайн) (3 endpoints)
        static let chatOfflineMessagesSync = "/api/chat/offline-messages/sync"
        static let chatOfflineMessagesSend = "/api/chat/offline-messages/send"
        static let chatOfflineMessagesResolveConflicts = "/api/chat/offline-messages/resolve-conflicts"
        
        // ✅ ЭТАП 3: Офлайн хранилище (5 endpoints)
        static let offlineStorageSync = "/api/offline-storage/sync"
        static let offlineStorageData = "/api/offline-storage/data"
        static let offlineStorageDataUpdate = "/api/offline-storage/data/update"
        static let offlineStorageDataDelete = "/api/offline-storage/data" // /{dataId}
        static let offlineStorageResolveConflicts = "/api/offline-storage/resolve-conflicts"
        
        // ✅ ЭТАП 3: Crash Detection (4 endpoints)
        static let crashDetectionSync = "/api/crash-detection/sync"
        static let crashDetectionReport = "/api/crash-detection/report"
        static let crashDetectionNotifications = "/api/crash-detection/notifications"
        static let crashDetectionNotificationsSend = "/api/crash-detection/notifications/send"
        
        // ✅ ЭТАП 3: Интерфейс для пожилых (4 endpoints)
        static let elderlyMedicationsSync = "/api/elderly/medications/sync"
        static let elderlyMedicationsUpdate = "/api/elderly/medications/update"
        static let elderlyAppointmentsSync = "/api/elderly/appointments/sync"
        static let elderlyAppointmentsUpdate = "/api/elderly/appointments/update"
        static let elderlyBloodPressureSync = "/api/elderly/blood-pressure/sync"
        static let elderlyBloodPressureUpdate = "/api/elderly/blood-pressure/update"

        // Content sync (Phase 2 / Phase 9)
        static let contentManifest = "/api/content/manifest"
        static let contentDelta = "/api/content/delta"
        
        // Notifications
        static let notifications = "/api/notifications"
        static let markRead = "/api/notifications/read"
        
        // Devices — см. `DeviceResponse` в APIModels: список GET и ответ POST (опц. pairing_token / short_pin, см. openapi misc-other-compat).
        static let devices = "/api/devices"
        static let devicesBind = "/api/devices/bind"
        static let deviceRegister = "/api/auth/register-device"
        static let deviceDetail = "/api/devices" // /devices/{deviceId}
        static let deviceSettings = "/api/devices" // /devices/{deviceId}/settings
        
        // Auth
        static let login = "/api/auth/login"
        static let logout = "/api/auth/logout"
        static let register = "/api/auth/register"
        static let authRefresh = "/api/auth/refresh"
        static let authApple = "/api/auth/apple"
        static let authMagicLinkRequest = "/api/auth/magic-link/request"
        static let authMagicLinkConsume = "/api/auth/magic-link/consume"
        static let authForgotPassword = "/api/auth/forgot_password"
        static let registerDevice = "/api/auth/register-device"
        static let registerDeviceTrial = "/api/auth/register-device-trial"
        
        // ✅ ЗАДАЧА 25: Roadside Assistance
        static let roadsideCall = "/api/roadside-assistance/call"
        static let roadsideStatus = "/api/roadside-assistance/status/{request_id}"
        static let roadsideCancel = "/api/roadside-assistance/cancel/{request_id}"
        static let roadsideHistory = "/api/roadside-assistance/history"
        
        // Subscription
        static let tariffs = "/api/subscription/tariffs"
        static let subscribe = "/api/subscription/subscribe"
        static let cancelSubscription = "/api/subscription/cancel"
        static let activateSubscription = "/api/subscription/activate"
        static let activationVerify = "/api/subscription/activation/verify"
        static let activationActivate = "/api/subscription/activation/activate"
        
        // Protection
        static let protectionSettings = "/api/protection/settings"
        static let protectionStatus = "/api/protection/status"
        static let threatScenarios = "/api/protection/threat-scenarios"
        static let protectionEnable = "/api/protection/enable"
        static let protectionDisable = "/api/protection/disable"
        static let protectionStats = "/api/protection/stats"
        static let protectionSync = "/api/protection/sync"
        
        // Protection Threats & Quarantine (Antivirus)
        // Используем /api/malware/ так как эти эндпоинты уже есть на сервере
        static let malwareThreats = "/api/malware/threats"
        static let malwareThreatsByStatus = "/api/malware/threats"  // Используем query параметр ?status=
        static let malwareQuarantineAction = "/api/malware/quarantine/action"
        static let malwareQuickScan = "/api/malware/scan"
        /// Загрузка файла на серверное сканирование (канонический путь бэкенда; при отсутствии — 404, клиент обрабатывает мягко)
        static let malwareFileScan = "/api/antivirus/scan"
        
        // Альтернативные пути (если будут созданы)
        static let protectionThreats = "/api/protection/threats"
        static let protectionThreatsByStatus = "/api/protection/threats"
        static let protectionQuarantineAction = "/api/protection/quarantine/action"
        
        // Referral
        static let referralCode = "/api/referral/code"
        static let referralStats = "/api/referral/stats"
        static let referralHistory = "/api/referral/history"
        static let referralRewards = "/api/referral/rewards"
        // Family Invite Pro (Вариант A)
        static let referralAOverview = "/api/referral/a/overview"
        static let referralALedger = "/api/referral/a/ledger"
        static let referralAApply = "/api/referral/a/apply"
        static let referralAAttach = "/api/referral/a/attach"

        // Crash Detection
        static let crashDetectionSetup = "/api/crash-detection/setup"
        static let crashDetectionAlert = "/api/crash-detection/alert"
        static let crashDetectionStart = "/api/crash-detection/start"
        static let crashDetectionStop = "/api/crash-detection/stop"
        static let crashDetectionData = "/api/crash-detection/data"
        static let crashDetectionStatus = "/api/crash-detection/status"
        static let crashDetectionSettingsUpdate = "/api/crash-detection/settings/update"
        static let crashDetectionHistory = "/api/crash-detection/history"

        // System Management
        static let systemHealth = "/api/system/health"
        static let systemInfo = "/api/system/info"
        static let systemMetrics = "/api/system/metrics"
        static let systemStatus = "/api/system/status"
        static let systemBackup = "/api/system/backup"
        static let systemBackupStatus = "/api/system/backup/status"

        // Notifications
        static let notificationsCategories = "/api/notifications/categories"
        static let notificationsBulkMarkRead = "/api/notifications/bulk-mark-read"
        static let notificationsArchive = "/api/notifications/archive"
        static let notificationsStats = "/api/notifications/stats"

        // Location & Privacy
        static let locationBubble = "/api/location-bubble/generate"
        static let locationSend = "/api/reports/privacy/location/send"
        static let geofences = "/api/v1/parental-control/location/geofences"
        static let geofenceTrack = "/api/v1/parental-control/location/track"
        static let locationReport = "/api/parental-control/location/report"
        static let dnsConfig = "/api/parental-control/dns-config"
        static let parentalStats = "/api/parental-control/stats"

        // Driving Reports
        static let drivingStart = "/api/reports/driving/start"
        static let drivingEnd = "/api/reports/driving/end"
        
        // IoT Security (6 endpoints)
        static let iotStatus = "/api/iot/status/{homeId}"
        static let iotDevices = "/api/iot/devices/{homeId}"
        static let iotThreats = "/api/iot/threats/{homeId}"
        static let iotDeviceBlock = "/api/iot/device/{deviceId}/block"
        static let iotDeviceUnblock = "/api/iot/device/{deviceId}/unblock"
        static let iotScan = "/api/iot/scan/{homeId}"
        static let iotFix = "/api/iot/fix/{threatId}"
        
        // Payments (2 endpoints)
        static let paymentsQRCreate = "/api/payments/qr/create"
        static let paymentsQRStatus = "/api/payments/qr/status/test"
    }
    
    // MARK: - Feature Flags
    
    static let isNetworkProtectionEnabled = true
    static let isAIEnabled = true
    /// Family Chat UI + APIs. Off on mainland China App Store (`CHN`) — ASC security assessment.
    static var isFamilyChatAvailable: Bool {
        !ChinaMainlandCompliance.restrictsEncryptedChatAndAIGC
    }
    /// Companion (AIGC heroes / chat / generation). Off on mainland China storefront.
    static var isCompanionAvailable: Bool {
        !ChinaMainlandCompliance.restrictsEncryptedChatAndAIGC
    }
    /// In-app AI Assistant chatbot. Off on mainland China storefront (AIGC).
    static var isAIAssistantAvailable: Bool {
        !ChinaMainlandCompliance.restrictsEncryptedChatAndAIGC
    }
    /// E1.4 — новые текстовые сообщения Family Chat шифруются (envelope v2).
    /// Also false when Family Chat is hidden for China mainland compliance.
    static var isFamilyChatE2EEEnabled: Bool {
        isFamilyChatAvailable
    }
    static let isParentalControlEnabled = true
    static let isAnalyticsEnabled = true
    
    // MARK: - Payment Configuration
    
    /**
     * Проверка региона пользователя
     * Если Россия → используем QR оплату
     * Если не Россия → используем IAP (App Store)
     */
    static var isRussianRegion: Bool {
        return Locale.current.regionCode == "RU"
    }
    
    /**
     * Включить альтернативные способы оплаты (QR-коды)
     * В России IAP недоступен → используем QR оплату
     * Для остальных стран → используем IAP (App Store)
     * 
     * ✅ ИСПРАВЛЕНО: Использовать QR оплату ТОЛЬКО для России
     * Для соответствия Guideline 3.1.1 IAP должен быть доступен для всех стран кроме России
     */
    static var useAlternativePayments: Bool {
        AppStoreBuildPolicy.allowsAlternativePayments && isRussianRegion
    }
    
    /**
     * Использовать IAP (In-App Purchase через App Store)
     */
    static var useIAP: Bool {
        return !useAlternativePayments
    }
    
    /**
     * API ключ для бэкенда (замените на свой!)
     */
    static let apiKey = "YOUR_SECURE_API_KEY"
    
    /**
     * Базовый URL для backward compatibility
     */
    static var baseURL: String {
        return apiBaseURL
    }
    
    // MARK: - Debug
    
    static let isDebugMode: Bool = {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }()
    
    static let logLevel: LogLevel = isDebugMode ? .verbose : .error
    
    enum LogLevel {
        case verbose, info, warning, error, none
    }
}

// MARK: - Constants Extension

extension AppConfig {
    
    // MARK: - UserDefaults Keys
    
    /// Ключи для UserDefaults
    struct UserDefaultsKeys {
        static let authToken = "authToken"
        static let familyId = "family_id"
        static let currentUserRole = "current_user_role"
        static let consentAccepted = "consent_accepted"
        static let consentDate = "consent_date"
        static let consentVersion = "consent_version"
        static let appLanguage = "appLanguage"
        /// Явный выбор языка на шаге 0 онбординга (отличить от эвристики/дефолта).
        static let hasChosenLanguageOnce = "hasChosenLanguageOnce"
        static let hasCompletedOnboarding = "hasCompletedOnboarding"
        /// Старый флаг карточки после онбординга. Больше не читается, только стирается.
        static let pendingAppStoreReviewPrompt = "pending_app_store_review_prompt"
        /// Старый флаг «уже спросили после онбординга». Больше не читается, только стирается.
        static let hasAskedAppStoreReviewAfterOnboarding = "has_asked_app_store_review_after_onboarding"
        /// Первый запуск главной с новым правилом оценки (unix time).
        static let appStoreReviewFirstOpenAt = "app_store_review_first_open_at"
        /// Календарные дни, когда открывали главную (`YYYY-MM-DD`).
        static let appStoreReviewUsageDays = "app_store_review_usage_days"
        /// Unix time наших вызовов системного окна оценки.
        static let appStoreReviewAttemptDates = "app_store_review_attempt_dates"
        /// После добавления устройства на другом экране — при следующем показе главной принудительно обновить дашборд.
        static let pendingMainDashboardDevicesRefresh = "pending_main_dashboard_devices_refresh"
        /// После изменения локального ростера (`FamilyMembersUpdated`) — не откладывать `GET /api/family/stats` из‑за 8s throttle / TTL главной.
        static let pendingMainFamilyStatsRefresh = "pending_main_family_stats_refresh"
        /// Последняя известная `version` ответа `GET /api/settings/notifications` (оптимистичная синхронизация).
        static let notificationAppSettingsRemoteVersion = "notification_app_settings_remote_version"
        /// Локальный POST не дошёл — повторить при `didBecomeActive`.
        static let notificationAppSettingsSyncPending = "notification_app_settings_sync_pending"
        /// Токен из `aladdin://bind?token=` / Universal Link, если пришёл до завершения онбординга или до открытия экрана присоединения.
        static let pendingDeviceBindToken = "pending_device_bind_token"
        /// Magic-link токен для auth-потока (может прийти до завершения onboarding).
        static let pendingMagicAuthToken = "pending_magic_auth_token"
        /// Рубильник серверного сканирования Dark Web (`false` = UI и API-вызовы скана отключены). По умолчанию включено.
        static let darkWebServerScanEnabled = "dark_web_server_scan_enabled"
        /// P0: opt-in отправки текста вопросов на сервер AI (по умолчанию выключено).
        static let aiDataSharingEnabled = "ai_data_sharing_enabled"
        /// AIL: adaptive immersive hero on Companion «Главное» (default on).
        static let companionHeroImmersiveLayoutEnabled = "companion_hero_immersive_layout_enabled"
        /// Черновик из диктофона → AI Помощник.
        static let pendingAIAssistantDraftMessage = "pending_ai_assistant_draft_message"
        /// Post-call notification tapped → open Antifake call tab (af-4-03).
        static let pendingAntifakePostCallCheck = "pending_antifake_post_call_check"
        /// E-05: user toggle for post-call reminder push (default on).
        static let antifakePostCallReminderEnabled = "antifake_post_call_reminder_enabled"
        /// E-08: last post-call push timestamp (cooldown 15 min).
        static let antifakePostCallLastPushAt = "antifake_post_call_last_push_at"
        /// E-07: last caller id entered on call check.
        static let antifakeLastCallerId = "antifake_last_caller_id"
        static let antifakeLastDisplayName = "antifake_last_display_name"
        /// N-05: one-time consent before first media upload to server.
        static let antifakeMediaUploadConsentGiven = "antifake_media_upload_consent_given"
        /// Dream journal first-visit coachmark (ux-6-05).
        static let wellnessDreamJournalCoachmarkSeen = "wellness_dream_journal_coachmark_seen"
        /// fws-03: opened Antifake Hub from «before transfer» CTA.
        static let antifakeTransferCheckEntry = "antifake_transfer_check_entry_v1"
        /// fws-06 — cached voice fraud threshold (%).
        static let antifakeVoiceFraudThresholdPercent = "antifake_voice_fraud_threshold_percent_v1"
        /// Calls memory hub — post-call after sheet.
        static let pendingCallsAfterSheet = "pending_calls_after_sheet"
        static let callsPrepArmed = "calls_prep_armed"
        static let callsPrepGoal = "calls_prep_goal"
        static let callsPrepWantMic = "calls_prep_want_mic"
        /// Phase 0 spike: pending | green | yellow | red
        static let callsSpikeResult = "calls_spike_result"
        /// Post-call red/green safety prompt for all users (default on).
        static let postCallSafetyPromptEnabled = "post_call_safety_prompt_enabled"
        /// Last time red/green safety UI was shown (cooldown).
        static let postCallSafetyLastShownAt = "post_call_safety_last_shown_at"
        /// Safety UI armed while app was backgrounded (Phone.app) — show on next `.active`.
        static let pendingPostCallSafetyPrompt = "pending_post_call_safety_prompt"
    }

    /// Opt-in: облачный AI-ассистент (текст уходит на aladdin-ai.ru после redact).
    static var isAIDataSharingEnabled: Bool {
        UserDefaults.standard.bool(forKey: UserDefaultsKeys.aiDataSharingEnabled)
    }

    /// E-05: post-call antifake reminder (default enabled).
    static var isAntifakePostCallReminderEnabled: Bool {
        if UserDefaults.standard.object(forKey: UserDefaultsKeys.antifakePostCallReminderEnabled) != nil {
            return UserDefaults.standard.bool(forKey: UserDefaultsKeys.antifakePostCallReminderEnabled)
        }
        return true
    }

    /// Red/green «просили деньги / всё спокойно» after Phone/FaceTime CallKit end (default on for everyone).
    static var isPostCallSafetyPromptEnabled: Bool {
        if UserDefaults.standard.object(forKey: UserDefaultsKeys.postCallSafetyPromptEnabled) != nil {
            return UserDefaults.standard.bool(forKey: UserDefaultsKeys.postCallSafetyPromptEnabled)
        }
        return true
    }

    /// AIL §6.2b: adaptive hero layout (standard / focused / immersive). `false` → только 0.56/0.28.
    static var heroImmersiveLayoutEnabled: Bool {
        if UserDefaults.standard.object(forKey: UserDefaultsKeys.companionHeroImmersiveLayoutEnabled) != nil {
            return UserDefaults.standard.bool(forKey: UserDefaultsKeys.companionHeroImmersiveLayoutEnabled)
        }
        return true
    }

    /// Продуктовый рубильник: серверные POST сканирования Dark Web (`/api/darkweb/scan/*`, `/api/darkweb/check`).
    /// Выключить: `UserDefaults.standard.set(false, forKey: UserDefaultsKeys.darkWebServerScanEnabled)`.
    static var isDarkWebServerScanEnabled: Bool {
        if UserDefaults.standard.object(forKey: UserDefaultsKeys.darkWebServerScanEnabled) != nil {
            return UserDefaults.standard.bool(forKey: UserDefaultsKeys.darkWebServerScanEnabled)
        }
        return true
    }

    /// Локальный кэш положения тумблеров компонентов на экране «Защита сети», пока нет синхронизации с API (гость или офлайн). Это не mock API.
    enum NetworkProtectionComponentToggleStorage {
        private static let v1KeyPrefix = "np_component_toggle_v1_"
        private static let legacyKeyPrefix = "demo_component_"

        static func storageKey(componentId: String) -> String {
            "\(v1KeyPrefix)\(componentId)_enabled"
        }

        private static func legacyKey(componentId: String) -> String {
            "\(legacyKeyPrefix)\(componentId)_enabled"
        }

        /// Читает v1-ключ; при отсутствии переносит значение из устаревшего префикса `demo_component_`.
        static func readBool(componentId: String) -> Bool {
            let ud = UserDefaults.standard
            let key = storageKey(componentId: componentId)
            if ud.object(forKey: key) != nil {
                return ud.bool(forKey: key)
            }
            let old = legacyKey(componentId: componentId)
            if ud.object(forKey: old) != nil {
                let value = ud.bool(forKey: old)
                ud.set(value, forKey: key)
                ud.removeObject(forKey: old)
                return value
            }
            return false
        }

        static func writeBool(_ value: Bool, componentId: String) {
            let ud = UserDefaults.standard
            ud.set(value, forKey: storageKey(componentId: componentId))
            ud.removeObject(forKey: legacyKey(componentId: componentId))
        }
    }
    
    // MARK: - Network Configuration
    
    /// Настройки сети
    struct Network {
        static let requestTimeout: TimeInterval = 30.0
        static let resourceTimeout: TimeInterval = 60.0
        static let waitsForConnectivity = true
    }
    
    // MARK: - Consent & Privacy
    
    /// Настройки согласий и приватности
    struct Consent {
        static let currentVersion = "2.0"
    }
    
    // MARK: - Support Contact Information
    
    /// Контактная информация для поддержки
    struct Support {
        /// Телефон поддержки (отображаемый формат)
        static let supportPhone = "+7 (927) 005-15-77"
        
        /// URL для Telegram бота поддержки (@AladdinchatAI_bot — см. SUPPORT_TELEGRAM_BOT_USERNAME).
        static let supportTelegramURL = "https://t.me/AladdinchatAI_bot"

        /// Deep-link: сразу открыть ИИ-помощника поддержки в том же боте (`/start help_ai`).
        static let supportAssistantURL = "https://t.me/AladdinchatAI_bot?start=help_ai"
        
        /// ✅ ИЗМЕНЕНИЕ: Email заменён на AI ассистента
        /// Вместо email пользователи могут отправлять пожелания и рекомендации через AI ассистента в приложении
        /// AI ассистент открывается через NavigationManager.navigateTo(.aiAssistant)
    }
    
    /// Телефон поддержки (для удобства)
    static var supportPhone: String {
        return Support.supportPhone
    }
    
    /// URL Telegram поддержки (для удобства)
    static var supportTelegramURL: String {
        return Support.supportTelegramURL
    }

    /// URL ИИ-помощника поддержки (deep-link в бота)
    static var supportAssistantURL: String {
        return Support.supportAssistantURL
    }
    
    /// URL сайта для подписки
    static let subscriptionWebsiteURL = "https://aladdin-ai.ru"
    
    /// URL центра помощи поддержки
    static let supportHelpCenterURL = "https://aladdin-ai.ru/help-faq.html"
    
    /// URL FAQ поддержки
    static let supportFAQURL = "https://aladdin-ai.ru/help-faq.html"

    /// Antifake на сайте (текст · голос · видео без установки app)
    static let antifakeWebURL = "https://aladdin-ai.ru/antifake.html"

    /// Ограничения iOS и золотая середина app + сайт
    static let iosLimitsHelpURL = "https://aladdin-ai.ru/help/ios-limits.html"

    /// Пошаговое включение Call Filter
    static let callFilterHelpURL = "https://aladdin-ai.ru/help/call-filter.html"

    /// Боты — пересылка на проверку
    static let botsHelpURL = "https://aladdin-ai.ru/help/bots.html"

    /// Отчёты об утечках (Aura-style)
    static let antifakeReportsURL = "https://aladdin-ai.ru/antifake/reports.html"
    
    /// ✅ DEPRECATED: Email больше не используется
    /// Используйте AI ассистента вместо email для отправки пожеланий и рекомендаций
    @available(*, deprecated, message: "Используйте AI ассистента вместо email")
    static var supportEmail: String {
        return "support@aladdin.family" // Оставлено для обратной совместимости
    }
    
}


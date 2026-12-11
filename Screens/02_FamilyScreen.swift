import SwiftUI
import UIKit
import CoreLocation
import MapKit
import UserNotifications

// Master Logger for UI logging
private let logger = MasterLogger.shared

/// Один sheet: сначала оффер, затем форма добавления устройства без промежуточного dismiss (устраняет гонки двух `.sheet`).
private struct PostAdminDevicePending: Identifiable, Equatable {
    let memberId: String
    let displayName: String
    var id: String { memberId }
}

struct FamilyScreen: View {
    @EnvironmentObject private var navigationManager: NavigationManager
    @EnvironmentObject private var localizationManager: LocalizationManager
    @EnvironmentObject private var subscriptionManager: SubscriptionManager // For single-source family limits
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var syncEngine = SyncEngine.shared
    
    // ✅ ИСПРАВЛЕНИЕ #7: Убрали @State showAddMemberModal - теперь используем NavigationManager
    // @State private var showAddMemberModal = false
    @State private var showParentalSettingsModal = false
    @State private var showInvitationGuideModal: Bool = false
    @State private var showPostRegistrationDeviceGuide: Bool = false
    /// После admin-add: один координатор sheet (оффер → AddDeviceView).
    @State private var postAdminDevicePending: PostAdminDevicePending? = nil
    @State private var removeMemberErrorMessage: String? = nil
    @State private var removeMemberSuccessMessage: String? = nil
    /// Дружелюбное сообщение при 409 на загрузке списка (несовпадение сохранённой семьи и аккаунта).
    @State private var familySyncContextBanner: String? = nil
    @State private var pendingRemovalMember: FamilyMemberData? = nil
    @State private var deletingMemberIds: Set<String> = []
    /// fsl-15 – перерисовка карточек после «я в порядке»
    @State private var presenceRefreshTick: Int = 0
    // Quick-add sheet was removed; we use navigation to AddMemberOptionsScreen
    
    // UserDefaults ключи для участников семьи
    private let familyMembersKey = "family_members_list"
    private let currentUserRoleKey = "current_user_role"
    private let currentUserNameKey = "current_user_name"
    private let familyMemberSeededKey = "family_member_seeded_once"
    private let familyAdditionOrderKey = "family_addition_order"  // ✅ Stable addition order: new members ALWAYS at bottom. Preserved across syncs.
    private let postRegistrationDeviceNudgePendingKey = "post_registration_device_nudge_pending"
    private let postRegistrationDeviceNudgeLastShownKey = "post_registration_device_nudge_last_shown_ts"
    private let postRegistrationDeviceNudgeCooldown: TimeInterval = 6 * 60 * 60

    // Computed property for stable addition order (persisted across app restarts and syncs)
    private var familyAdditionOrder: [String] {
        get {
            UserDefaults.standard.stringArray(forKey: familyAdditionOrderKey) ?? []
        }
        set {
            UserDefaults.standard.set(newValue, forKey: familyAdditionOrderKey)
            UserDefaults.standard.synchronize()
            VisualLogger.shared.log("📋 FAMILY ORDER updated: \(newValue.count) entries [\(newValue.joined(separator: ","))]", level: .debug, category: "FAMILY")
        }
    }
    
    // Динамический список участников семьи (до 10 человек)
    @State private var familyMembers: [FamilyMemberData] = []
    @State private var isFamilyLoadInProgress: Bool = false
    @State private var isFamilySyncInProgress: Bool = false
    @State private var isFamilyIdentityRepairing: Bool = false
    // ✅ NEW: Debounce protection against sub-second save/reload cycles (main fix for infinite loop)
    @State private var lastFamilyOperationTime: Date = .distantPast
    @State private var lastCoalescedFamilySyncAt: Date = .distantPast
    @State private var coalescedFamilySyncGeneration: UInt = 0
    // ✅ OPTIMIZATION: Cached admin status to prevent expensive computed property spam on every render
    @State private var isCurrentUserCreator: Bool = true
    @State private var isCurrentUserParent: Bool = true
    // Последний набор server-идентификаторов из /api/family/members
    @State private var serverMemberIdsLatest: Set<String> = []
    @State private var optimisticallyRemovedIds: Set<String> = []
    // Лимиты семьи (обновляются из заголовков ответа /api/family/members)
    // Legacy for compatibility; primary source is now subscriptionManager.currentFamilyLimit
    @AppStorage("family_limit") private var familyLimit: Int = 0
    @AppStorage("family_remaining") private var familyRemaining: Int = 0
    // Banner for sync status during partial subset
    @State private var showSyncBanner: Bool = false
    @State private var showClearLocalFamilyCacheConfirmation: Bool = false
    // Lightweight log de-duplication
    @State private var lastLogTimestamps: [String: TimeInterval] = [:]
    @State private var notSeenCounters: [String: Int] = [:]
    private let maxNotSeenConsecutiveSyncs: Int = 3
    // Ретраи для частичных ответов сервера при синхронизации
    @State private var partialSyncRetryCount: Int = 0
    private let maxPartialSyncRetries: Int = 3
    @State private var isFamilyRosterHydrating = false
    
    // Новые состояния для родительского контроля (7 карточек)
    @State private var showContentBlockModal: Bool = false
    @State private var showTimeControlModalNew: Bool = false
    @State private var showMonitoringModalNew: Bool = false
    @State private var showLocationModal: Bool = false
    @State private var showWherePhone: Bool = false
    @State private var showFamilyGroups: Bool = false
    @State private var showLeaveFamilyConfirm: Bool = false
    @State private var leaveFamilyBanner: String? = nil
    /// Pay-pains S3: вар.1 – три окна ПК, полная сетка по «Показать все».
    @State private var payPainsShowAllParentalCards: Bool = false
    /// Pay-pains S5: блок «Вместе» свёрнут по умолчанию.
    @State private var payPainsTogetherExpanded: Bool = false
    /// Pay-pains S1: мастер пустой семьи можно закрыть вручную.
    @State private var payPainsMasterDismissed: Bool = false
    @State private var showReportsModal: Bool = false
    @State private var showAdditionalModal: Bool = false
    @State private var showBypassProtectionModal: Bool = false
    @State private var showFamilyNotificationSettings: Bool = false
    @State private var showReferralScreen: Bool = false
    
    // Состояния для карточек (сохранение через @AppStorage)
    @AppStorage("family_content_block_enabled") private var isContentBlockEnabled: Bool = true
    @AppStorage("family_time_control_enabled") private var isTimeControlEnabled: Bool = true
    @AppStorage("family_monitoring_enabled") private var isMonitoringEnabled: Bool = true
    @AppStorage("family_location_enabled") private var isLocationEnabled: Bool = true
    @AppStorage("family_reports_enabled") private var isReportsEnabled: Bool = true
    @AppStorage("family_additional_enabled") private var isAdditionalEnabled: Bool = true
    @AppStorage("family_bypass_protection_enabled") private var isBypassProtectionEnabled: Bool = true
    @AppStorage("parental_selected_child_id") private var familyBypassSelectedChildId: String = ""
    @AppStorage("parental_selected_child") private var familyBypassLegacyChild: String = ""
    
    // Данные для карточек (из wireframe)
    
    @State private var timeRemaining: String = LocalizationManager.shared.localized("family_time_remaining_placeholder")
    @State private var timeSchedules: Int = 3
    
    @State private var monitoringWebsites: Int = 342
    @State private var monitoringApps: Int = 28
    
    @State private var locationStatus: String = LocalizationManager.shared.localized("parental_location_home")
    @State private var locationLastUpdate: String = LocalizationManager.shared.localized("family_location_last_update_placeholder")
    @State private var locationWarnings: Int = 2
    
    @State private var reportsToday: Bool = true
    @State private var reportsAlerts: Int = 2
    
    @State private var additionalRequests: Int = 2
    @State private var additionalProtection: Bool = true
    
    // State for the bypass protection card
    @State private var bypassAttemptsToday: Int = 0
    @State private var bypassAttemptsWeek: Int = 0
    @State private var bypassAttemptsBlocked: Int = 0
    @State private var bypassDetectionActive: Int = 3  // обновляется из UserDefaults (тогглы антиобхода)
    
    @State private var unicornBalance: Int = 245
    
    // ✅ BUILD 96: Кешированное значение для предотвращения рекурсии
    @State private var cachedParentalRules: ParentalControlRules? = nil
    
    // Computed property для получения актуального баланса из UserDefaults
    private var currentUnicornBalance: Int {
        UnicornRewardsStore.readBalance(for: UnicornRewardsStore.resolveActiveChildId())
    }

    private var effectiveQuotaUsedForUI: Int {
        subscriptionManager.effectiveFamilyQuotaUsed(localRosterCount: familyMembers.count)
    }

    /// Единая проверка лимита тарифа для тулбара, кнопки «Добавить» и AddMoreMemberCard (без `let` внутри ViewBuilder).
    private var canAddFamilyMemberUnderTariff: Bool {
        let currentCount = max(familyMembers.count, effectiveQuotaUsedForUI)
        return subscriptionManager.canAddFamilyMember(currentCount: currentCount).allowed
    }

    /// Подсказка, если тариф позволяет больше участников, а с сервера пришёл одиночный ростер и у пользователя нет прав управления (часто child).
    private var incompleteFamilyServerDataBannerText: String? {
        guard familyMembers.count == 1 else { return nil }
        guard subscriptionManager.familyQuotaSnapshot.max > 1 else { return nil }
        guard !canManageFamilyRoster else { return nil }
        return localizationManager.localized("family.incomplete_server_roster_hint")
    }
    
    // MARK: - Log dedup helper
    private func logOnce(_ key: String, ttl: TimeInterval, _ block: () -> Void) {
        let now = Date().timeIntervalSince1970
        let last = lastLogTimestamps[key] ?? 0
        if now - last >= ttl {
            lastLogTimestamps[key] = now
            block()
        }
    }
    
    // ✅ BUILD 96: Асинхронная загрузка для предотвращения рекурсии
    private func loadParentalRules() {
        Task { @MainActor in
            cachedParentalRules = ParentalControlRules(
                websiteBlocking: UserDefaults.standard.bool(forKey: "parental_website_blocking"),
                appBlocking: UserDefaults.standard.bool(forKey: "parental_app_blocking"),
                searchBlocking: UserDefaults.standard.bool(forKey: "parental_search_blocking"),
                safesearch: UserDefaults.standard.bool(forKey: "parental_safesearch"),
                screenTimeLimit: nil,
                bedtimeStart: nil,
                bedtimeEnd: nil,
                appLimits: nil,
                geofences: nil
            )
        }
    }

    private var familyBypassEffectiveChildId: String {
        let trimmedId = familyBypassSelectedChildId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedId.isEmpty { return trimmedId }
        return familyBypassLegacyChild.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Карточка «Защита от обхода»: сервер – источник истины; при сбое API – локальный журнал `ParentalControlManager`.
    private func refreshBypassCardFromServer() {
        let raw = familyBypassEffectiveChildId
        let childKey: String? = raw.isEmpty ? nil : raw
        ParentalControlManager.shared.getBypassStats(childId: childKey) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let stats):
                    bypassAttemptsToday = stats.today
                    bypassAttemptsWeek = stats.week
                    bypassAttemptsBlocked = stats.blocked
                case .failure:
                    let local = ParentalControlManager.shared.localBypassAggregates(for: childKey)
                    bypassAttemptsToday = local.today
                    bypassAttemptsWeek = local.week
                    bypassAttemptsBlocked = local.blocked
                }
            }
        }
    }

    private func refreshBypassDetectorsActiveCount() {
        func triStateBool(forKey key: String) -> Bool {
            if UserDefaults.standard.object(forKey: key) == nil { return true }
            return UserDefaults.standard.bool(forKey: key)
        }
        var n = 0
        if triStateBool(forKey: "bypass_incognito_enabled") { n += 1 }
        if triStateBool(forKey: "bypass_tor_enabled") { n += 1 }
        if triStateBool(forKey: "bypass_proxy_enabled") { n += 1 }
        bypassDetectionActive = n
    }
    
    // MARK: - Navigation Helper
    
    private func navigateToMemberScreen(role: FamilyMemberCard.FamilyRole) {
        // Prevent duplicate navigation calls
        if lastFamilyOperationTime.timeIntervalSinceNow > -0.5 {
            print("⚠️ [FamilyScreen] Navigation debounced - too soon after previous action")
            return
        }
        lastFamilyOperationTime = Date()
        // ✅ ШАГ 1: При переходе в профиль родителя/ребёнка – сохраняем информацию для принудительного обновления при возврате
        print("🚨 navigateToMemberScreen triggered for \(role) — will force refresh on return")
        UserDefaults.standard.set(true, forKey: "needs_family_refresh_on_return")
        UserDefaults.standard.synchronize()

        // Navigate based on role
        let targetScreen: NavigationManager.ALADDINScreen
        switch role {
        case .parent:
            targetScreen = .parentalControl
        case .child:
            targetScreen = .childInterface
        case .teenager:
            targetScreen = .childInterface
        case .elderly:
            targetScreen = .elderlyInterface
        }
        
        print("🚨 navigateToMemberScreen: invoking navigationManager.navigateTo(\(targetScreen))")
        navigationManager.navigateTo(targetScreen)
    }

    private func evaluatePostAdminAddDeviceOffer() {
        let rawId = (UserDefaults.standard.string(forKey: FamilyLocalStore.pendingPostAdminAddDeviceMemberIdKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawId.isEmpty else { return }
        guard postAdminDevicePending == nil else { return }

        let rawName = (UserDefaults.standard.string(forKey: FamilyLocalStore.pendingPostAdminAddDeviceMemberNameKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = rawName.isEmpty
            ? (localizationManager.currentLanguage == .russian ? "Новый участник" : "New member")
            : rawName

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
            VisualLogger.shared.log(
                "📣 POST_ADMIN_ADD_DEVICE offer scheduled",
                level: .info,
                category: "ONBOARDING"
            )
            postAdminDevicePending = PostAdminDevicePending(memberId: rawId, displayName: displayName)
        }
    }

    private func clearPendingPostAdminAddDeviceKeys() {
        UserDefaults.standard.removeObject(forKey: FamilyLocalStore.pendingPostAdminAddDeviceMemberIdKey)
        UserDefaults.standard.removeObject(forKey: FamilyLocalStore.pendingPostAdminAddDeviceMemberNameKey)
        UserDefaults.standard.synchronize()
    }

    private func evaluatePostRegistrationDeviceGuide() {
        let defaults = UserDefaults.standard
        let adminOfferPending = !(defaults.string(forKey: FamilyLocalStore.pendingPostAdminAddDeviceMemberIdKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if adminOfferPending { return }

        guard defaults.bool(forKey: postRegistrationDeviceNudgePendingKey) else { return }

        // После первого успешного расширения семьи подсказка больше не нужна.
        if familyMembers.count > 1 {
            defaults.set(false, forKey: postRegistrationDeviceNudgePendingKey)
            defaults.synchronize()
            return
        }

        let now = Date().timeIntervalSince1970
        let lastShown = defaults.double(forKey: postRegistrationDeviceNudgeLastShownKey)
        if lastShown > 0, (now - lastShown) < postRegistrationDeviceNudgeCooldown {
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            VisualLogger.shared.log(
                "📣 DEVICE_NUDGE shown (post-registration)",
                level: .info,
                category: "ONBOARDING"
            )
            showPostRegistrationDeviceGuide = true
        }
    }

    private func routePostRegistrationDeviceGuideCTA() {
        let role = UserDefaults.standard.string(forKey: currentUserRoleKey) ?? ""

        if canManageFamilyRoster {
            VisualLogger.shared.log(
                "🧭 DEVICE_NUDGE route: devices tab (manager role)",
                level: .info,
                category: "ONBOARDING"
            )
            navigationManager.navigateTo(.devices)
            return
        }

        if role == FamilyRole.child.rawValue || role == FamilyRole.teenager.rawValue {
            VisualLogger.shared.log(
                "🧭 DEVICE_NUDGE route: qrCode (child/teen)",
                level: .info,
                category: "ONBOARDING"
            )
            navigationManager.navigateTo(.qrCode)
            return
        }

        if role == FamilyRole.elderly.rawValue {
            VisualLogger.shared.log(
                "🧭 DEVICE_NUDGE route: invitationCode (elderly)",
                level: .info,
                category: "ONBOARDING"
            )
            navigationManager.navigateTo(.invitationCode)
            return
        }

        VisualLogger.shared.log(
            "🧭 DEVICE_NUDGE route: devices tab (fallback)",
            level: .info,
            category: "ONBOARDING"
        )
        navigationManager.navigateTo(.devices)
    }
    
    // MARK: - Family Members Management

    private func hasCachedMembersInStorage() -> Bool {
        guard FamilyLocalStore.validatePersistedRosterAgainstCurrentFamily(),
              let savedData = UserDefaults.standard.data(forKey: familyMembersKey),
              let decoded = try? JSONDecoder().decode([FamilyMemberData].self, from: savedData) else {
            return false
        }
        return !deduplicateFamilyMembers(decoded).isEmpty
    }

    /// Синхронная гидратация из UserDefaults до первого кадра – убирает flash «Список пуст» при 1 member в кэше.
    private func hydrateFamilyMembersFromStorageImmediate() {
        UserDefaults.standard.synchronize()
        guard FamilyLocalStore.validatePersistedRosterAgainstCurrentFamily() else {
            if familyMembers.isEmpty { isFamilyRosterHydrating = false }
            return
        }
        guard let savedData = UserDefaults.standard.data(forKey: familyMembersKey),
              let decoded = try? JSONDecoder().decode([FamilyMemberData].self, from: savedData),
              !decoded.isEmpty else {
            isFamilyRosterHydrating = false
            return
        }
        let deduped = deduplicateFamilyMembers(decoded)
        if familyMembers.isEmpty {
            familyMembers = deduped
            #if DEBUG
            print("✅ [hydrateFamilyMembersFromStorageImmediate] \(deduped.count) member(s) from UserDefaults")
            #endif
        }
        isFamilyRosterHydrating = false
    }
    
    // Загрузка участников семьи из UserDefaults и синхронизация с API
    private func loadFamilyMembers() {
        guard !isFamilyLoadInProgress else {
            print("⚠️ [loadFamilyMembers] Загрузка уже выполняется, пропускаем повторный вызов")
            return
        }
        isFamilyLoadInProgress = true
        isFamilyRosterHydrating = familyMembers.isEmpty && hasCachedMembersInStorage()
        defer {
            isFamilyLoadInProgress = false
            isFamilyRosterHydrating = false
        }

        logger.business("Loading family members from storage")
        // ✅ КРИТИЧЕСКОЕ ИСПРАВЛЕНИЕ: Синхронизируем UserDefaults перед чтением
        UserDefaults.standard.synchronize()

        // Кэш ростера мог остаться от другой семьи / экрана чата при пустом `family_id` – иначе на 1–5 с показывается «чужой» ребёнок, пока не придёт sync.
        if !FamilyLocalStore.validatePersistedRosterAgainstCurrentFamily() {
            familyMembers = []
        }
        
        // ✅ OPTIMIZATION: Update admin status early
        updateAdminStatus()
        
        // 1) Гидратация из кэша ПЕРЕД API: раньше вызывали sync (async) и сразу читали UD – пока sync не
        //    завершился, диск часто содержал старый список и перетирал in-memory список после add (новый участник пропадал).
        // 2) Не «сжимаем» список из UserDefaults, если в памяти уже больше участников (save мог отложиться из-за debounce).
        if let savedData = UserDefaults.standard.data(forKey: familyMembersKey),
           let decoded = try? JSONDecoder().decode([FamilyMemberData].self, from: savedData),
           !decoded.isEmpty {
            let deduped = deduplicateFamilyMembers(decoded)
            let currentIds = Set(familyMembers.map { $0.id })
            let loadedIds = Set(deduped.map { $0.id })
            let cacheNotStaleVersusMemory = familyMembers.isEmpty || deduped.count >= familyMembers.count
            if cacheNotStaleVersusMemory && currentIds != loadedIds {
                familyMembers = deduped
                print("✅ Loaded family members from UserDefaults (deduped): \(familyMembers.count)")
            } else if cacheNotStaleVersusMemory && currentIds == loadedIds {
                print("🔄 Loaded family members: список не изменился (\(familyMembers.count) участников), пропускаем обновление")
            } else {
                #if DEBUG
                print("⚠️ [loadFamilyMembers] Skipped applying UserDefaults cache (would shrink \(familyMembers.count) → \(deduped.count)); waiting for API sync")
                #endif
            }
        }

        // Auto-heal stale persisted quota snapshot: empty roster with non-zero used.
        if familyMembers.isEmpty,
           subscriptionManager.familyQuotaSnapshot.source == .persistedCache,
           subscriptionManager.familyQuotaSnapshot.used > 0 {
            UserDefaults.standard.set(0, forKey: "family_roster_used_last")
            UserDefaults.standard.set(0, forKey: "family_remaining")
            UserDefaults.standard.synchronize()
            MetricsService.shared.trackUserAction(
                action: "quota_vs_roster_mismatch",
                parameters: [
                    "condition": "roster_empty_used_gt_zero",
                    "used": subscriptionManager.familyQuotaSnapshot.used,
                    "max": subscriptionManager.familyQuotaSnapshot.max
                ]
            )
            VisualLogger.shared.log("🩹 FAMILY AUTO-HEAL: reset stale persisted quota used to 0 (empty roster)", level: .warning, category: "FAMILY")
        }
        
        if FamilyLocalStore.clearPhantomLocalRosterIfNeeded(members: &familyMembers) {
            VisualLogger.shared.log(
                "🧹 FAMILY: cleared phantom local roster before sync (no server family_id)",
                level: .warning,
                category: "FAMILY"
            )
        }

        // 2) Синхронизация с сервером (источник истины после merge в syncFamilyMembersFromAPI)
        syncFamilyMembersFromAPI()
        
        // 2. Если нет сохранённых данных - создать карточку текущего пользователя
        // ✅ ИСПРАВЛЕНИЕ: Не перезаписываем, если уже есть участники
        if familyMembers.isEmpty {
            let hasServerFamilyId = !FamilyLocalStore.loadPersistedFamilyId()
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasSeededMember = UserDefaults.standard.bool(forKey: familyMemberSeededKey)
            let hasJWT = FamilyLocalStore.hasAuthenticatedJWT()
            let yourMemberId = (UserDefaults.standard.string(forKey: "your_member_id") ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let hasYourMemberId = !yourMemberId.isEmpty
            guard !hasServerFamilyId, !hasSeededMember, !hasJWT, !hasYourMemberId else {
                print("ℹ️ [loadFamilyMembers] Seed пропущен (hasServerFamilyId=\(hasServerFamilyId), hasSeededMember=\(hasSeededMember), hasJWT=\(hasJWT), hasYourMemberId=\(hasYourMemberId))")
                return
            }

            // Без `family_id` на сервере это только плейсхолдер «владелец устройства» – всегда родитель.
            // Иначе случайный `current_user_role=child` (детский режим / старый UD) рисовал «ребёнка» в блоке «Участники семьи».
            let userName = UserDefaults.standard.string(forKey: currentUserNameKey) ?? localizationManager.localized("family_you")
            let role: FamilyMemberCard.FamilyRole = .parent
            familyMembers = [
                FamilyMemberData(
                    name: userName,
                    role: role,
                    avatar: getAvatarForRole(role),
                    status: .protected,
                    threatsBlocked: 0,
                    lastActive: localizationManager.localized("family_now")
                )
            ]
            print("✅ Created default family placeholder (parent): \(userName)")
            
            // Сохраняем созданный список только если он был пуст
            saveFamilyMembers()
            UserDefaults.standard.set(true, forKey: familyMemberSeededKey)
        }
    }

    /// Ручная очистка локального кэша списка участников (кнопка под блоком «Участники семьи»). Семья на сервере не удаляется.
    private func performClearLocalFamilyRosterCacheAndReload() {
        FamilyLocalStore.clearLocalFamilyRosterCacheForManualReset()
        applyLocalFamilyResetAndForceReload(
            logMessage: "🧹 FAMILY: user cleared local roster cache (manual soft reset)"
        )
    }

    /// Полный локальный reset family-контекста на устройстве (без JWT/trial/subscription).
    private func performFullLocalFamilyContextResetAndReload() {
        FamilyLocalStore.clearLocalFamilyContextForManualReset()
        applyLocalFamilyResetAndForceReload(
            logMessage: "🧨 FAMILY: user performed full local family context reset"
        )
    }

    private func applyLocalFamilyResetAndForceReload(logMessage: String) {
        familyMembers.removeAll()
        notSeenCounters.removeAll()
        serverMemberIdsLatest = []
        VisualLogger.shared.log(logMessage, level: .info, category: "FAMILY")

        // Force subscription sync after reset so quota snapshot is immediately re-aligned with backend.
        Task { @MainActor in
            await SubscriptionManager.shared.forceSync()
            loadFamilyMembers()
        }
    }

    /// Лёгкая перезагрузка только из локального storage без API sync.
    /// Нужна после локального добавления участника, чтобы UI обновлялся мгновенно.
    // ✅ FIXED: reloadFamilyMembersFromStorageOnly – now respects guards and only cleans if needed
    private func reloadFamilyMembersFromStorageOnly() {
        let now = Date()
        guard !isFamilyLoadInProgress && !isFamilySyncInProgress && now.timeIntervalSince(lastFamilyOperationTime) >= 0.3 else {
            #if DEBUG
            print("⚠️ [reloadFamilyMembersFromStorageOnly] Skipped (in progress or debounced)")
            #endif
            return
        }
        lastFamilyOperationTime = now

        if !FamilyLocalStore.validatePersistedRosterAgainstCurrentFamily() {
            familyMembers = []
            return
        }

        guard let savedData = UserDefaults.standard.data(forKey: familyMembersKey),
              let decoded = try? JSONDecoder().decode([FamilyMemberData].self, from: savedData) else {
            return
        }

        let deduped = deduplicateFamilyMembers(decoded)
        if deduped.count != familyMembers.count || familyMembers.isEmpty {
            familyMembers = deduped
            cleanupFamilyMembers(serverIds: serverMemberIdsLatest)
            #if DEBUG
            print("✅ [reloadFamilyMembersFromStorageOnly] Loaded \(familyMembers.count) family members after cleanup")
            #endif
        } else {
            #if DEBUG
            print("🔄 [reloadFamilyMembersFromStorageOnly] No change in storage, skipping reload")
            #endif
        }
    }

    /// fam-7: явный repair по текущему ростеру на экране + уведомление (перезагрузка storage и отложенный GET).
    private func runFamilyIdentityRepairFromCurrentRoster() {
        guard !familyMembers.isEmpty else { return }
        guard !isFamilyIdentityRepairing else { return }
        isFamilyIdentityRepairing = true
        FamilyLocalStore.repairFamilyIdentityFromLocalRoster(familyMembers)
        UserDefaults.standard.synchronize()
        FamilyLocalStore.notifyFamilyMembersUpdated()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            isFamilyIdentityRepairing = false
            updateAdminStatus()
        }
    }
    
    // ✅ ИСПРАВЛЕНИЕ ПРОБЛЕМЫ #2: Синхронизация участников семьи с сервером
    private func syncFamilyMembersFromAPI() {
        guard !isFamilySyncInProgress else {
            print("⚠️ [syncFamilyMembersFromAPI] Синхронизация уже выполняется, пропускаем повторный вызов")
            return
        }

        // Синхронизация с сервером даже при пустом family_id (JWT + X-Family-Context: none).
        isFamilySyncInProgress = true
        syncEngine.publish(domain: .family, operation: "family_sync_start", state: .syncing)
        print("🔄 [syncFamilyMembersFromAPI] Начинаем синхронизацию участников семьи с сервером")
        VisualLogger.shared.log("🔄 FAMILY SYNC: start", level: .info, category: "FAMILY")
        let apiService = APIService.shared
        
        apiService.getFamilyMembersWithSyncContext { result in
            DispatchQueue.main.async {
                defer { self.isFamilySyncInProgress = false }
                switch result {
                case .success(let syncContext):
                    let members = syncContext.members
                    let familyId = FamilyLocalStore.loadPersistedFamilyId()
                    let skipCrossFamilyMerge = syncContext.shouldReplaceLocalMembersInsteadOfMerge
                    if skipCrossFamilyMerge {
                        VisualLogger.shared.log(
                            "🛡️ FAMILY SYNC: skip local↔server merge (409 recovery=\(syncContext.recoveredFromFamilyContextConflict), family before/after: «\(syncContext.familyIdSnapshotBeforeFetch)» → «\(syncContext.familyIdSnapshotAfterFetch)»)",
                            level: .warning,
                            category: "FAMILY"
                        )
                    }
                    self.familySyncContextBanner = nil
                    let serverIds = members.map { $0.id }
                    let localIdsBefore = self.familyMembers.map { $0.id }
                    let localCount = localIdsBefore.count
                    let serverCount = members.count
                    
                    // ✅ EXPLICIT DESYNC DETECTION (no more silent masking)
                    if localCount != serverCount {
                        VisualLogger.shared.log("⚠️ FAMILY_DESYNC detected: local=\(localCount), server=\(serverCount). Missing on server: \(Set(localIdsBefore).subtracting(Set(serverIds)))", level: .warning, category: "FAMILY")
                    }
                    
                    print("✅ [syncFamilyMembersFromAPI] Получено \(serverCount) участников с сервера (local was \(localCount))")
                    VisualLogger.shared.log("✅ FAMILY SYNC: server=\(serverCount), local=\(localCount)", level: .success, category: "FAMILY")
                    let serverIdsStr = serverIds.joined(separator: ", ")
                    let localIdsBeforeStr = localIdsBefore.joined(separator: ", ")
                    VisualLogger.shared.log("🧩 IDs server: \(serverIdsStr)", level: .debug, category: "FAMILY")
                    VisualLogger.shared.log("🧩 IDs local(before): \(localIdsBeforeStr)", level: .debug, category: "FAMILY")
                    // Сохраняем последний набор серверных ID для валидации удаления
                    self.serverMemberIdsLatest = Set(serverIds)
                    FamilyLocalStore.reconcileYourMemberIdAfterFamilyMembersResponse(
                        serverResponseIds: serverIds,
                        inMemoryRoster: self.familyMembers
                    )
                    
                    // Обновление счётчиков not-seen теперь выполняется НИЖЕ и только при полном ответе, не при partial subset

                    // Не перетираем локальный непустой список пустым серверным ответом,
                    // но phantom UUID placeholder (без MEM_*) при fid=none – удаляем.
                    if members.isEmpty && !self.familyMembers.isEmpty {
                        if FamilyLocalStore.clearPhantomLocalRosterIfNeeded(members: &self.familyMembers) {
                            VisualLogger.shared.log(
                                "🧹 FAMILY SYNC: server empty — dropped phantom local roster",
                                level: .warning,
                                category: "FAMILY"
                            )
                            self.saveFamilyMembers(allowDuringFamilySync: true)
                            DispatchQueue.main.async {
                                FamilyLocalStore.notifyFamilyMembersUpdated()
                            }
                        } else {
                            print("ℹ️ [syncFamilyMembersFromAPI] Сервер вернул 0, локально есть \(self.familyMembers.count) — сохраняем локальный список")
                            VisualLogger.shared.log("ℹ️ FAMILY SYNC: server empty while local non-empty — keep local", level: .warning, category: "FAMILY")
                            return
                        }
                    }
                    
                    // Защита от частичных ответов сервера:
                    // если сервер прислал меньше участников, чем локально, не "усыхаем" список,
                    // а объединяем (merge) и оставляем максимум информации, пока не придёт полный ответ.
                    // После 409 / смены канонического family_id не смешиваем две семьи (B+C).
                    let localBefore = skipCrossFamilyMerge ? [] : self.familyMembers

                    // Захватываем localizationManager до замыкания map
                    let locManager = self.localizationManager
                    
                    // Преобразуем FamilyMemberResponse в FamilyMemberData
                    let convertedMembers: [FamilyMemberData] = members.map { member in
                        // Определяем роль
                        let normalizedRole = member.role.lowercased()
                        let role: FamilyMemberCard.FamilyRole
                        let parentLabels = Set(["parent", locManager.localized("family_role_parent_label").lowercased()])
                        let childLabels = Set([
                            "child",
                            "young_adult", "youngadult", "young-adult", "adult_child", "adultchild",
                            "kid", "kids", "school",
                            locManager.localized("family_role_child_label").lowercased()
                        ])
                        let teenLabels = Set(["teenager", "teen", locManager.localized("family_role_teen_label").lowercased()])
                        let elderlyLabels = Set(["elderly", "grandparent", locManager.localized("family_role_elderly_label").lowercased()])
                        
                        switch normalizedRole {
                        case _ where parentLabels.contains(normalizedRole):
                            role = .parent
                        case _ where childLabels.contains(normalizedRole):
                            role = .child
                        case _ where teenLabels.contains(normalizedRole):
                            role = .teenager
                        case _ where elderlyLabels.contains(normalizedRole):
                            role = .elderly
                        default:
                            // Unknown role: keep under parental care only if ST eligibility says supervised
                            role = FamilyScreenTimeEligibility.isSupervisedMember(role: normalizedRole)
                                ? .child
                                : .parent
                        }
                        
                        // Получаем аватар для роли
                        let avatar: String
                        switch role {
                        case .parent: avatar = "👨"
                        case .child: avatar = "👧"
                        case .teenager: avatar = "🧒"
                        case .elderly: avatar = "👵"
                        }
                        
                        // Преобразуем статус из API в ProtectionStatus
                        let protectionStatus: FamilyMemberCard.ProtectionStatus
                        switch (member.status ?? "protected").lowercased() {
                        case "protected":
                            protectionStatus = .protected
                        case "warning":
                            protectionStatus = .warning
                        case "danger":
                            protectionStatus = .danger
                        case "offline":
                            protectionStatus = .offline
                        default:
                            protectionStatus = .protected // По умолчанию защищён
                        }
                        
                        return FamilyMemberData(
                            id: member.id,
                            serverMemberId: member.id,
                            localOnly: false,
                            name: member.name,
                            role: role,
                            avatar: avatar,
                            status: protectionStatus,
                            threatsBlocked: member.threatsBlocked ?? 0,
                            lastActive: member.lastActive ?? ""
                        )
                    }

                    // ✅ SIMPLIFIED MERGE: локальные записи (в т.ч. только локальные id), затем перезапись данными сервера по ключу MEM_*.
                    // Не подменяем роль «первого в списке» на .parent – это давало детям роль родителя после сортировки и ломало delete/isMe.
                    var mergedById: [String: FamilyMemberData] = [:]
                    if skipCrossFamilyMerge {
                        for item in convertedMembers {
                            let key = item.serverMemberId ?? item.id
                            mergedById[key] = item
                        }
                    } else {
                        for item in localBefore {
                            let key = item.serverMemberId ?? item.id
                            mergedById[key] = item
                        }
                        for item in convertedMembers {
                            let key = item.serverMemberId ?? item.id
                            mergedById[key] = item
                        }
                    }
                    
                    var mergedMembers = Array(mergedById.values)
                    
                    // ✅ STABLE ORDER using persisted familyAdditionOrder (new members ALWAYS at BOTTOM across syncs/restarts)
                    // Prioritizes additionOrder, falls back to current local order for robustness
                    let additionOrder = self.familyAdditionOrder
                    let localOrder = localBefore.map { $0.id }
                    mergedMembers.sort { (a, b) in
                        let indexA = additionOrder.firstIndex(of: a.id) ?? localOrder.firstIndex(of: a.id) ?? Int.max
                        let indexB = additionOrder.firstIndex(of: b.id) ?? localOrder.firstIndex(of: b.id) ?? Int.max
                        if indexA == Int.max && indexB == Int.max {
                            return false // New members (not in order) stay at the END (stable)
                        }
                        return indexA < indexB
                    }
                    VisualLogger.shared.log("📋 FAMILY ORDER: sorted using additionOrder(\(additionOrder.count)) + local(\(localOrder.count))", level: .debug, category: "FAMILY")

                    let serverIdSet = Set(convertedMembers.map { $0.id })
                    let localIdSet = Set(localBefore.map { $0.id })
                    let hasKnownServerMembers = localBefore.contains { ($0.serverMemberId != nil) || $0.id.hasPrefix("MEM_") }
                    let storedFid = familyId.trimmingCharacters(in: .whitespacesAndNewlines)
                    let lastResolved = (UserDefaults.standard.string(forKey: FamilyLocalStore.lastResolvedFamilyIdKey) ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let syncFlags = FamilyRosterSyncMergePolicy.computeFlags(
                        serverIds: serverIdSet,
                        localIds: localIdSet,
                        serverListNonEmpty: !convertedMembers.isEmpty,
                        storedFamilyId: storedFid,
                        lastResolvedFamilyId: lastResolved
                    )
                    let isServerSubset = syncFlags.isServerSubset
                    let serverFamilyContextConfirmed = syncFlags.serverFamilyContextConfirmed
                    let effectivePartialSubset = syncFlags.effectivePartialSubset
                    if serverFamilyContextConfirmed && isServerSubset {
                        VisualLogger.shared.log(
                            "🛡️ FAMILY SYNC: server returned fewer ids than local while family context matches — keeping merged roster (no server-only prune; GET may be transient/partial)",
                            level: .warning,
                            category: "FAMILY"
                        )
                    }

                    if effectivePartialSubset {
                        print("⚠️ [syncFamilyMembersFromAPI] Частичный ответ сервера (\(serverIdSet.count) < \(localIdSet.count)). Сохраняем ВСЕХ известных участников с serverId.")
                        VisualLogger.shared.log("⚠️ FAMILY SYNC: partial server subset (server \(serverIdSet.count) < local \(localIdSet.count)). KEEPING known members", level: .warning, category: "FAMILY")
                    }

                    // Обновляем только при реальном изменении
                    let oldIds = Set(self.familyMembers.map { $0.id })
                    let newIds = Set(mergedMembers.map { $0.id })
                    
                    let currentRetryCount = UserDefaults.standard.integer(forKey: "family_sync_partial_retry_count")
                    let parentOrElderMissingFromServer = localBefore.contains { m in
                        guard m.role == .parent || m.role == .elderly else { return false }
                        let keys: [String] = [m.id, m.serverMemberId]
                            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                        guard !keys.isEmpty else { return false }
                        return !keys.contains { serverIdSet.contains($0) }
                    }
                    let mergePick = FamilyRosterSyncMergePolicy.chooseFinalSource(
                        flags: syncFlags,
                        partialRetryCount: currentRetryCount,
                        hasKnownServerMembersInLocal: hasKnownServerMembers,
                        localParentOrElderMissingFromServer: parentOrElderMissingFromServer
                    )
                    var finalMembers = mergePick.source == .merged ? mergedMembers : convertedMembers
                    var mergeOutcome = mergePick.mergeOutcome
                    if mergeOutcome == "server_truth_after_retries_no_known_server_ids" {
                        VisualLogger.shared.log("⚠️ FAMILY SYNC: accepting server truth after 3 retries (NO known server IDs)", level: .warning, category: "FAMILY")
                    } else if mergeOutcome == "keep_merged_partial_subset" {
                        print("🛡️ [partial subset] Защита сработала: сохраняем \(mergedMembers.count) участников вместо \(convertedMembers.count) от сервера")
                    }

                    // 🔥 НОВОЕ: Агрессивная дедупликация ВСЕГДА (даже при partial subset) – теперь local=9 → ~2
                    // Это ключевой фикс: partial subset больше не оставляет 9 дублей.
                    finalMembers = self.deduplicateFamilyMembers(finalMembers)
                    let finalIds = Set(finalMembers.map { $0.id })

                    // FINAL v3: Apply merged server+local list, then cleanup (must bypass sync guards – this runs while isFamilySyncInProgress).
                    let finalAfterCleanup = self.deduplicateFamilyMembers(finalMembers)
                    self.familyMembers = finalAfterCleanup
                    self.cleanupFamilyMembers(serverIds: serverIdSet, allowDuringFamilySync: true)
                    self.saveFamilyMembers(allowDuringFamilySync: true)

                    let rosterFamilyId = familyId.trimmingCharacters(in: .whitespacesAndNewlines)
                    ProfileManager.shared.syncChildRosterFromServer(
                        members: members,
                        familyId: rosterFamilyId.isEmpty ? nil : rosterFamilyId,
                        removeMissingServerLinkedChildren: FamilyRosterSyncMergePolicy.shouldRemoveMissingServerLinkedChildren(
                            serverMemberIds: members.map(\.id),
                            localMemberIds: localBefore.map(\.id)
                        )
                    )
                    if let summary = ProfileManager.shared.lastChildRosterReconcileSummary {
                        VisualLogger.shared.log("🔄 FAMILY/UI roster reconcile: \(summary)", level: .info, category: "FAMILY")
                    }
                    
                    let localIdsAfter = self.familyMembers.map { $0.id }
                    VisualLogger.shared.log("💾 FAMILY SYNC: saved merged+deduped+cleaned members (\(localIdsAfter.count))", level: .success, category: "FAMILY")
                    let localIdsAfterStr = localIdsAfter.joined(separator: ", ")
                    VisualLogger.shared.log("🧩 IDs local(after): \(localIdsAfterStr)", level: .debug, category: "FAMILY")

                    // ✅ PROD FIX: Улучшенная защита от исчезновения (partial subset). 
                    // Никогда не позволяем notSeenCounters "съедать" известных участников с serverMemberId.
                    // Сбрасываем retryCount после addFamilyMember (см. ниже).
                    if effectivePartialSubset && currentRetryCount < self.maxPartialSyncRetries {
                        // Show non-intrusive sync banner while waiting for full server list
                        if !showSyncBanner { showSyncBanner = true }
                        
                        UserDefaults.standard.set(currentRetryCount + 1, forKey: "family_sync_partial_retry_count")
                        // Exponential backoff: 1.5s, 3.0s, 6.0s
                        let delays: [Double] = [1.5, 3.0, 6.0]
                        let delay = delays[min(currentRetryCount, delays.count - 1)]
                        logOnce("FAMILY_SYNC_RETRY_\(currentRetryCount + 1)", ttl: delay) {
                            let delayStr = String(format: "%.1f", delay)
                            VisualLogger.shared.log("🔁 FAMILY SYNC: retry after partial subset (\(currentRetryCount + 1)/\(self.maxPartialSyncRetries)) in \(delayStr)s", level: .warning, category: "FAMILY")
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                            self.syncFamilyMembersFromAPI()
                        }
                    } else {
                        // Полный ответ ИЛИ после максимума ретраев – сбрасываем счётчик и баннер
                        UserDefaults.standard.set(0, forKey: "family_sync_partial_retry_count")
                        if showSyncBanner { 
                            showSyncBanner = false 
                            print("✅ [syncFamilyMembersFromAPI] Синхронизация завершена — баннер скрыт")
                        }
                        
                        // ✅ SOFTENED: notSeenCounters no longer aggressively prunes members with serverMemberId
                        // This prevents "magical" disappearance of locally created members
                        var updatedCounters = self.notSeenCounters
                        for member in self.familyMembers {
                            let memberIds = [member.id, member.serverMemberId].compactMap { $0 }
                            if memberIds.contains(where: { serverIdSet.contains($0) || $0.hasPrefix("MEM_") }) {
                                updatedCounters[member.id] = 0
                                if let sid = member.serverMemberId {
                                    updatedCounters[sid] = 0
                                }
                            } else {
                                // Max 1 instead of 3+ to reduce pruning
                                let current = updatedCounters[member.id] ?? 0
                                updatedCounters[member.id] = min(current + 1, 1)
                            }
                        }
                        self.notSeenCounters = updatedCounters
                        
                        // ✅ NO MORE AGGRESSIVE CLEANUP on every sync - only if clearly stale
                        let beforeCount = self.familyMembers.count
                        self.familyMembers.removeAll { (self.notSeenCounters[$0.id] ?? 0) >= self.maxNotSeenConsecutiveSyncs }
                        if self.familyMembers.count != beforeCount {
                            self.saveFamilyMembers(allowDuringFamilySync: true)
                            print("🧹 [syncFamilyMembersFromAPI] Удалены фантомные участники (not seen >= \(self.maxNotSeenConsecutiveSyncs))")
                            VisualLogger.shared.log("🧹 PRUNED \(beforeCount - self.familyMembers.count) stale members", level: .warning, category: "FAMILY")
                        } else {
                            print("🛡️ [syncFamilyMembersFromAPI] notSeenCounters сброшены, pruning предотвращён (count=\(self.familyMembers.count))")
                        }
                    }

                    FamilyLocalStore.reconcileYourMemberIdAfterFamilyMembersResponse(
                        serverResponseIds: members.map(\.id),
                        inMemoryRoster: self.familyMembers
                    )

                    let snapFlags = FamilySyncDebugSnapshot.Flags(
                        skipCrossFamilyMerge: skipCrossFamilyMerge,
                        effectivePartialSubset: effectivePartialSubset,
                        isServerSubset: isServerSubset,
                        serverFamilyContextConfirmed: serverFamilyContextConfirmed,
                        mergeOutcome: mergeOutcome,
                        partialRetryCountAtDecision: currentRetryCount,
                        storedFamilyId: familyId.trimmingCharacters(in: .whitespacesAndNewlines),
                        lastResolvedFamilyId: (UserDefaults.standard.string(forKey: FamilyLocalStore.lastResolvedFamilyIdKey) ?? "")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                    FamilySyncDebugSnapshot.writeAfterFamilyMembersSync(
                        serverMembers: members,
                        localBefore: localBefore,
                        localAfter: self.familyMembers,
                        flags: snapFlags
                    )

                    print("✅ [syncFamilyMembersFromAPI] Синхронизация завершена: \(convertedMembers.count) участников сохранено")
                    VisualLogger.shared.log("✅ FAMILY SYNC: completed", level: .success, category: "FAMILY")
                    UserDefaults.standard.set(0, forKey: "family_sync_partial_retry_count")
                    self.syncEngine.publish(
                        domain: .family,
                        operation: "family_sync_complete",
                        state: .synced,
                        metadata: ["memberCount": String(convertedMembers.count)]
                    )
                    self.updateAdminStatus()  // ✅ OPTIMIZATION: Refresh cached admin status after sync
                    self.clearDeleteButtonCache(reason: "after_sync")  // Invalidate only after real data change
                    // Broadcast after sync flag clears – save during sync skips notify to avoid CPU loop.
                    DispatchQueue.main.async {
                        FamilyLocalStore.notifyFamilyMembersUpdated()
                    }
                    
                case .failure(let error):
                    print("❌ [syncFamilyMembersFromAPI] Ошибка синхронизации: \(error.localizedDescription)")
                    let net = NetworkError.from(error)
                    if net.isFamilyMembersContextConflict {
                        UserDefaults.standard.removeObject(forKey: FamilyLocalStore.lastResolvedFamilyIdKey)
                        self.familySyncContextBanner = self.localizationManager.currentLanguage == .russian
                            ? "Данные семьи на устройстве не совпали с вашим аккаунтом. Закройте и снова откройте раздел «Семья» или выйдите и войдите в приложение."
                            : "The family data on this device didn’t match your account. Close and reopen Family, or sign out and sign in again."
                        VisualLogger.shared.log("⚠️ FAMILY SYNC: 409 context conflict — showing user banner", level: .warning, category: "FAMILY")
                    } else {
                        VisualLogger.shared.log("❌ FAMILY SYNC: error \(error.localizedDescription)", level: .error, category: "FAMILY")
                    }
                    self.syncEngine.publish(
                        domain: .family,
                        operation: "family_sync_error",
                        state: .error(error.localizedDescription)
                    )
                    // При ошибке продолжаем использовать локальные данные
                }
            }
        }
    }
    
    // ✅ UPDATED: Uses single source of truth from SubscriptionManager.canAddFamilyMember
    // Eliminates bypass and ensures consistent enforcement across all flows
    private func addFamilyMember(_ member: FamilyMemberData) {
        let currentCount = max(familyMembers.count, effectiveQuotaUsedForUI)
        let (allowed, message, _) = subscriptionManager.canAddFamilyMember(currentCount: currentCount)

        if !allowed {
            print("🚫 [addFamilyMember] Tariff limit reached (\(currentCount)/\(subscriptionManager.familyQuotaSnapshot.max)). \(message ?? "")")
            VisualLogger.shared.log("🚫 TARIFF LIMIT: reached \(currentCount)/\(subscriptionManager.familyQuotaSnapshot.max) — block add", level: .warning, category: "FAMILY")
            // TODO: Show user-facing alert with upgrade option (handled in UI layer)
            return
        }

        guard canManageFamilyRoster else {
            print("🚫 [addFamilyMember] Blocked — only parents may add members to the roster")
            VisualLogger.shared.log("🚫 FAMILY ADD: denied — canManageFamilyRoster=false", level: .warning, category: "FAMILY")
            return
        }

        // Improved duplicate check using canonical logic (your_member_id or serverId) – fixes infinite self-duplicates
        let myMemberId = UserDefaults.standard.string(forKey: "your_member_id") ?? ""
        let isDuplicate = familyMembers.contains { existingMember in
            let sameCanonical = (existingMember.id == member.id || 
                                (existingMember.serverMemberId != nil && existingMember.serverMemberId == member.serverMemberId) ||
                                (!myMemberId.isEmpty && (existingMember.id == myMemberId || existingMember.serverMemberId == myMemberId) &&
                                 (member.id == myMemberId || member.serverMemberId == myMemberId)))
            return sameCanonical || (existingMember.name.lowercased() == member.name.lowercased() && existingMember.role == member.role)
        }
        
        if !isDuplicate {
            // ✅ Важное улучшение: если участник уже имеет serverMemberId – используем его
            var memberToAdd = member
            if memberToAdd.serverMemberId == nil && memberToAdd.id.hasPrefix("MEM_") {
                memberToAdd.serverMemberId = memberToAdd.id
            }
            
            familyMembers.append(memberToAdd)
            
            // ✅ STABLE ORDER: Append new member ID to persisted additionOrder (ensures it stays at BOTTOM)
            var currentOrder = familyAdditionOrder
            if !currentOrder.contains(memberToAdd.id) {
                currentOrder.append(memberToAdd.id)
                // Use direct UserDefaults write to avoid mutating computed property from non-mutating context
                UserDefaults.standard.set(currentOrder, forKey: familyAdditionOrderKey)
                UserDefaults.standard.synchronize()
                VisualLogger.shared.log("📋 FAMILY ORDER: appended new member \(memberToAdd.name) (id=\(memberToAdd.id)) — now at bottom", level: .info, category: "FAMILY")
            }
            
            saveFamilyMembers(allowDuringFamilySync: true)
            print("✅ Added new family member: \(memberToAdd.name) (\(memberToAdd.role)) [serverId=\(memberToAdd.serverMemberId ?? "pending")]")
            VisualLogger.shared.log("➕ FAMILY ADD(local): \(memberToAdd.name) [\(memberToAdd.role)] serverId=\(memberToAdd.serverMemberId ?? "pending")", level: .info, category: "FAMILY")

            // ✅ PROD FIX: Сбрасываем счётчики notSeenCounters + retry count для нового участника
            // Это предотвращает исчезновение сразу после добавления
            notSeenCounters[memberToAdd.id] = 0
            if let serverId = memberToAdd.serverMemberId {
                notSeenCounters[serverId] = 0
            }
            UserDefaults.standard.set(0, forKey: "family_sync_partial_retry_count")
            UserDefaults.standard.synchronize()
            // saveNotSeenCounters() встроено в saveFamilyMembers() – вызываем его ниже

            // Локальное сохранение оставляем как кэш для мгновенного UI,
            // затем сразу дожимаем серверную запись и повторный fetch.
            Task {
                // Быстрая проверка контекста авторизации/семьи, чтобы не отправлять запрос в неверном контексте
                let currentToken = AppConfig.authToken
                let currentFamilyId = FamilyLocalStore.loadPersistedFamilyId()
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard let _ = currentToken, !currentFamilyId.isEmpty,
                      !member.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    await MainActor.run {
                        print("⚠️ [addFamilyMember] Пропускаем серверный add: нет валидного токена/семьи или пустое имя")
                        VisualLogger.shared.log("⚠️ FAMILY ADD(server): skipped — invalid token/familyId or empty name", level: .warning, category: "FAMILY")
                    }
                    return
                }
                do {
                    let roleToSend = serverRole(for: member.role)
                    VisualLogger.shared.log("➡️ FAMILY ADD(debug): familyId=\(currentFamilyId) name=\(member.name) role=\(roleToSend)", level: .info, category: "FAMILY")
                    let resp = try await APIService.shared.addFamilyMember(name: member.name, role: roleToSend)
                    await MainActor.run {
                        // ✅ PROD FIX: Помечаем admin-add + СБРАСЫВАЕМ retry count (ключевой фикс исчезновения)
                        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "admin_add_recent_ts")
                        UserDefaults.standard.set(0, forKey: "family_sync_partial_retry_count")
                        UserDefaults.standard.synchronize()
                        
                        // Обновляем локальный элемент serverMemberId и подменяем id, если нужно (через копию массива)
                        var arr = self.familyMembers
                        if let idx = arr.firstIndex(where: { $0.name == member.name && $0.role == member.role && (($0.serverMemberId == nil) || !$0.id.hasPrefix("MEM_")) }) {
                            var updated = arr[idx]
                            updated.serverMemberId = resp.id
                            if !updated.id.hasPrefix("MEM_") {
                                updated.id = resp.id
                            }
                            arr[idx] = updated
                            self.familyMembers = arr
                            self.saveFamilyMembers(allowDuringFamilySync: true)
                            VisualLogger.shared.log("✅ FAMILY ADD(local map): bound server id \(resp.id) to \(member.name)", level: .success, category: "FAMILY")
                        }
                        print("✅ [addFamilyMember] Участник добавлен на сервер, запускаем синхронизацию (retry=0)")
                        VisualLogger.shared.log("✅ FAMILY ADD(server): \(member.name) — success, syncing... (partial_retry_reset)", level: .success, category: "FAMILY")
                        syncFamilyMembersFromAPI()
                    }
                } catch {
                    await MainActor.run {
                        print("⚠️ [addFamilyMember] Локально добавлено, но сервер не подтвердил: \(error.localizedDescription)")
                        VisualLogger.shared.log("❌ FAMILY ADD(server): failed \(error.localizedDescription)", level: .error, category: "FAMILY")
                    }
                }
            }
        } else {
            print("⚠️ Family member already exists: \(member.name) (\(member.role))")
            VisualLogger.shared.log("ℹ️ FAMILY ADD(local): duplicate \(member.name) — skipped", level: .info, category: "FAMILY")
        }
    }

    // Quick add flow removed; using navigation to AddMemberOptionsScreen
    
    // ✅ НОВАЯ ФУНКЦИЯ: Удаление участника семьи
    private func requestRemoveFamilyMember(_ member: FamilyMemberData) {
        removeMemberErrorMessage = nil
        VisualLogger.shared.log("🗑️ REMOVE TAP: request for \(member.name) id=\(member.id)", level: .info, category: "FAMILY")
        removeMemberSuccessMessage = nil

        // Блокируем удаление для локальных-only участников, которых ещё нет на сервере
        if (member.localOnly ?? false) || (member.serverMemberId == nil && !member.id.hasPrefix("MEM_")) {
            VisualLogger.shared.log("ℹ️ FAMILY REMOVE: pending member tapped. Wait for server sync.", level: .info, category: "FAMILY")
            removeMemberErrorMessage = localizationManager.currentLanguage == .russian
                ? "Этот участник ещё не синхронизирован с сервером. Подождите подтверждения и повторите."
                : "This member is not yet synchronized with the server. Please try again after sync."
            return
        }

        guard canManageFamilyRoster else {
            removeMemberErrorMessage = localizationManager.currentLanguage == .russian
                ? "Удалять участников могут только родители (до двух родительских аккаунтов в семье)."
                : "Only parent accounts (up to two per family) can remove members."
            return
        }

        let myMemberId = UserDefaults.standard.string(forKey: "your_member_id")
        if let myMemberId = myMemberId, !myMemberId.isEmpty, (member.serverMemberId == myMemberId || member.id == myMemberId) {
            removeMemberErrorMessage = localizationManager.currentLanguage == .russian
                ? "Нельзя удалить самого себя из семьи."
                : "You cannot remove yourself from family."
            return
        }

        if member.role == .parent {
            let parentCount = familyMembers.filter { $0.role == .parent }.count
            if parentCount <= 1 {
                removeMemberErrorMessage = localizationManager.currentLanguage == .russian
                    ? "Нельзя удалить последнего администратора."
                    : "Cannot remove the last administrator."
                return
            }
        }

        // Разрешаем удаление, если у участника есть serverMemberId или корректный MEM_* id,
        // даже если последний серверный список ещё не подтянулся.
        let hasServerId = (member.serverMemberId != nil) || member.id.hasPrefix("MEM_")
        if !hasServerId {
            self.syncFamilyMembersFromAPI()
            removeMemberErrorMessage = localizationManager.currentLanguage == .russian
                ? "Данные ещё синхронизируются. Обновите список семьи и повторите."
                : "Data is still synchronizing. Refresh family list and try again."
            return
        }

        pendingRemovalMember = member
        VisualLogger.shared.log("🗑️ REMOVE DIALOG: opened for \(member.name) id=\(member.id)", level: .info, category: "FAMILY")
    }

    private func removeFamilyMember(_ member: FamilyMemberData) {
        logger.business("Removing family member: \(member.name)")
        // Проверяем, что пользователь является администратором или родителем
        guard canManageFamilyRoster else {
            print("⚠️ Only parent/elderly roster roles can remove family members")
            return
        }
        if deletingMemberIds.contains(member.id) {
            return
        }
        deletingMemberIds.insert(member.id)
        
        print("🗑️ [removeFamilyMember] Начало удаления: \(member.name) (ID: \(member.id))")
        print("🗑️ [removeFamilyMember] Текущее количество участников: \(familyMembers.count)")
        let memberToRemove = member
        
        // Оптимистическое скрытие карточки + удаляем через API (асинхронно, не блокируем UI)
        Task {
            let apiService = APIService.shared
            // Диагностика: покажем актуальный набор server IDs рядом с выбранным
            let currentServerIds = Array(serverMemberIdsLatest).sorted()
            let serverIdsString = currentServerIds.joined(separator: ", ")
            VisualLogger.shared.log("🧩 REMOVE DIAG: chosen=\(member.id) serverIds=\(serverIdsString)", level: .debug, category: "FAMILY")
            // Оптимистически скрываем карточку
            await MainActor.run { optimisticallyRemovedIds.insert(memberToRemove.id) }
            let memberId = await resolveServerMemberIdForRemoval(memberToRemove, apiService: apiService)
            guard let memberId = memberId else {
                await MainActor.run {
                    // Откат + FINAL v3: cleanup after failed resolve (remove local-only dups)
                    optimisticallyRemovedIds.remove(memberToRemove.id)
                    self.cleanupFamilyMembers(serverIds: self.serverMemberIdsLatest)
                    removeMemberErrorMessage = localizationManager.currentLanguage == .russian
                        ? "Не удалось определить ID участника на сервере. Список очищен от дублей."
                        : "Could not resolve server member ID. Duplicates cleaned."
                    HapticFeedback.notification(.warning)
                    deletingMemberIds.remove(memberToRemove.id)
                }
                return
            }
            print("🗑️ [removeFamilyMember] Отправка запроса на удаление через API: \(memberId)")
            
            do {
                let _ = try await apiService.removeFamilyMember(
                    memberId,
                    source: "ui_trash_button",
                    reason: "admin_remove_member"
                )
                await MainActor.run {
                    print("✅ [removeFamilyMember] Успешно удален через API: \(memberToRemove.name)")
                    familyMembers.removeAll { $0.id == memberToRemove.id }
                    optimisticallyRemovedIds.remove(memberToRemove.id)
                    saveFamilyMembers()
                    HapticFeedback.notification(.success)
                    removeMemberErrorMessage = nil
                    removeMemberSuccessMessage = localizationManager.currentLanguage == .russian
                        ? "Участник удален."
                        : "Member removed."
                    // Production-safe: после реального удаления принудительно обновляем Family-блок на MainScreen
                    NotificationCenter.default.post(name: NSNotification.Name("MainFamilyStatsForceRefresh"), object: nil)
                    
                    // Важное исправление: удаляем из deletingMemberIds ДО синхронизации, 
                    // чтобы исключить конфликт с "isServerSubset" защитой.
                    deletingMemberIds.remove(memberToRemove.id)
                    
                    // Авто-ресинк после успешного удаления (правило 5)
                    self.syncFamilyMembersFromAPI()
                    // Дополнительная проверка - убеждаемся что участник не вернулся
                    if familyMembers.contains(where: { $0.id == memberToRemove.id }) {
                        print("⚠️ [removeFamilyMember] Участник все еще в списке, удаляем повторно")
                        familyMembers.removeAll { $0.id == memberToRemove.id }
                        saveFamilyMembers()
                    }
                }
            } catch {
                await MainActor.run {
                    let errorMsg = error.localizedDescription
                    print("❌ [removeFamilyMember] Ошибка при удалении через API: \(errorMsg)")
                    let lower = errorMsg.lowercased()
                    let isSelfRemoval = lower.contains("self-removal") || lower.contains("self removal")
                    
                    // ✅ Self-removal: не портим локальный ростер – откатываем optimistic и тянем правду с сервера.
                    if isSelfRemoval {
                        optimisticallyRemovedIds.remove(memberToRemove.id)
                        VisualLogger.shared.log(
                            "🛡️ REMOVE self-removal отказ сервера — откат optimistic, sync+reconcile your_member_id",
                            level: .warning,
                            category: "FAMILY"
                        )
                        self.reconcileOrSyncAfterRemove()
                        removeMemberErrorMessage = localizationManager.currentLanguage == .russian
                            ? "Сервер считает этого участника вашей учётной записью. Список обновлён – удаление другого профиля выполняйте с того устройства или обратитесь в поддержку."
                            : "The server treats this member as your account. Refresh the list; remove another profile from that device or contact support."
                        HapticFeedback.notification(.warning)
                        deletingMemberIds.remove(memberToRemove.id)
                        return
                    }
                    
                    // ✅ RESILIENT HANDLING: 404 = member not on server → just remove locally, no full cleanup
                    let isNotFound = errorMsg.contains("404") || errorMsg.lowercased().contains("not found")
                    
                    if isNotFound {
                        print("🛠️ [removeFamilyMember] 404 detected - member exists only locally. Removing locally only.")
                        VisualLogger.shared.log("🛠️ REMOVE 404: \(memberToRemove.name) (\(memberToRemove.id)) - removing locally only (no full cleanup)", level: .warning, category: "FAMILY")
                    } else {
                        VisualLogger.shared.log("❌ REMOVE FAILED: \(memberToRemove.name) - \(errorMsg)", level: .error, category: "FAMILY")
                    }
                    
                    // Always remove locally on error (optimistic + resilient)
                    familyMembers.removeAll { $0.id == memberToRemove.id || $0.serverMemberId == memberToRemove.id }
                    optimisticallyRemovedIds.remove(memberToRemove.id)
                    
                    // Save the cleaned state
                    saveFamilyMembers()
                    
                    // Call reconcile (new resilient flow)
                    self.reconcileOrSyncAfterRemove()
                    
                    removeMemberErrorMessage = isNotFound 
                        ? (localizationManager.currentLanguage == .russian ? "Участник удалён локально (сервер не нашёл запись). Синхронизация запущена." : "Member removed locally (not found on server). Sync started.")
                        : (localizationManager.currentLanguage == .russian ? "Ошибка удаления. Список обновлён локально." : "Removal error. List updated locally.")
                    
                    HapticFeedback.notification(.warning)
                    deletingMemberIds.remove(memberToRemove.id)
                }
            }
        }
    }

    private func reconcileOrSyncAfterRemove() {
        VisualLogger.shared.log("🔄 RECONCILE/SYNC: family maintenance (reconcile + refresh)", level: .info, category: "FAMILY")
        
        let familyId = FamilyLocalStore.loadPersistedFamilyId()
        let apiService = APIService.shared
        
        apiService.reconcileFamily(familyId: familyId) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let body):
                    VisualLogger.shared.log("✅ RECONCILE ok familyId=\(body.familyId) total=\(body.total) fixed=\(body.fixedStatuses)", level: .success, category: "FAMILY")
                    self.syncFamilyMembersFromAPI()
                case .failure(let error):
                    VisualLogger.shared.log("⚠️ RECONCILE failed: \(error.localizedDescription). Falling back to sync", level: .warning, category: "FAMILY")
                    self.syncFamilyMembersFromAPI()
                }
            }
        }
    }
    
    private func checkForDesyncAndReconcile() {
        let localCount = familyMembers.count
        if localCount > 0 {
            VisualLogger.shared.log("🔍 Desync check onAppear (local=\(localCount))", level: .debug, category: "FAMILY")
            reconcileOrSyncAfterRemove()
        }
    }

    private func scheduleCoalescedFamilySync(delay: TimeInterval = 0.8, minInterval: TimeInterval = 8.0) {
        let now = Date()
        guard !isFamilySyncInProgress else { return }
        guard now.timeIntervalSince(lastCoalescedFamilySyncAt) >= minInterval else { return }
        lastCoalescedFamilySyncAt = now
        coalescedFamilySyncGeneration &+= 1
        let generation = coalescedFamilySyncGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard generation == self.coalescedFamilySyncGeneration else { return }
            guard !self.isFamilySyncInProgress else { return }
            self.syncFamilyMembersFromAPI()
        }
    }

    private func resolveServerMemberIdForRemoval(_ member: FamilyMemberData, apiService: APIService) async -> String? {
        let myMemberId = UserDefaults.standard.string(forKey: "your_member_id") ?? ""
        
        // 0) Быстрый путь: serverMemberId или MEM_* – обязательно сверяем с your_member_id (иначе сервер вернёт Self-removal).
        if let sid = member.serverMemberId?.trimmingCharacters(in: .whitespacesAndNewlines), !sid.isEmpty {
            if !myMemberId.isEmpty, sid == myMemberId {
                print("❌ [resolve] SELF-REMOVAL BLOCKED (serverMemberId == your_member_id) for \(member.name)")
                return nil
            }
            print("🗑️ [resolve] Using direct serverMemberId: \(sid) for \(member.name)")
            return sid
        }
        if member.id.hasPrefix("MEM_") {
            if !myMemberId.isEmpty, member.id == myMemberId {
                print("❌ [resolve] SELF-REMOVAL BLOCKED (id == your_member_id) for \(member.name)")
                return nil
            }
            print("🗑️ [resolve] Using MEM_* ID: \(member.id) for \(member.name)")
            return member.id
        }
        
        // Self-removal protection (moved earlier, but double-check)
        if !myMemberId.isEmpty && (member.id == myMemberId || member.serverMemberId == myMemberId) {
            print("❌ [resolve] SELF-REMOVAL BLOCKED for \(member.name)")
            return nil
        }
        
        // 1) Use latest server list or fetch fresh
        let localCandidates = [member.serverMemberId, member.id]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != myMemberId } // exclude self

        do {
            let serverMembers = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[FamilyMemberResponse], Error>) in
                apiService.getFamilyMembers { result in
                    continuation.resume(with: result)
                }
            }

            await MainActor.run {
                let serverIds = Set(serverMembers.map { $0.id })
                self.serverMemberIdsLatest = serverIds
                // Trigger dedup after fresh server data
                self.familyMembers = self.deduplicateFamilyMembers(self.familyMembers)
            }

            let normalizedName = member.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let desiredRoles = member.role == .teenager ? Set(["teenager", "teen"]) : Set([member.role.rawValue.lowercased()])

            // 2) Прямое совпадение по ID (самое надежное)
            if let byCandidate = serverMembers.first(where: { localCandidates.contains($0.id) }) {
                print("🗑️ [resolve] Matched by candidate ID: \(byCandidate.id)")
                return byCandidate.id
            }

            // 3) Fallback by name+role (less reliable with duplicates, but dedup should prevent)
            if let byNameAndRole = serverMembers.first(where: { item in
                let itemName = item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let itemRole = item.role.lowercased()
                return itemName == normalizedName && desiredRoles.contains(itemRole)
            }) {
                print("🗑️ [resolve] Matched by name+role: \(byNameAndRole.id) for \(member.name)")
                return byNameAndRole.id
            }
            
            // 4) Last resort: any server ID that matches canonical from dedup
            if let canonicalMatch = serverMembers.first(where: { $0.id == member.id || $0.id == member.serverMemberId }) {
                return canonicalMatch.id
            }
            
            print("⚠️ [resolve] No matching ID found for \(member.name). Server has \(serverMembers.count) members. Triggering full sync.")
            await MainActor.run { self.syncFamilyMembersFromAPI() }
        } catch {
            print("❌ [resolveServerMemberIdForRemoval] Error: \(error.localizedDescription)")
            // On error (e.g. 404 context), force dedup and sync
            await MainActor.run {
                self.familyMembers = self.deduplicateFamilyMembers(self.familyMembers)
                self.syncFamilyMembersFromAPI()
            }
        }

        return nil
    }
    
    // Сохранение участников семьи в UserDefaults
    // ✅ FIXED: saveFamilyMembers – reduced logging + debounce protection
    // No more excessive synchronize() or prints on every call. This was flooding console + blocking UI.
    private func saveFamilyMembers(allowDuringFamilySync: Bool = false) {
        // Strong guard against re-entrancy + debounce (minimum 300ms between operations)
        let now = Date()
        let syncBusy = isFamilySyncInProgress && !allowDuringFamilySync
        let debounced = !allowDuringFamilySync && now.timeIntervalSince(lastFamilyOperationTime) < 0.3
        if isFamilyLoadInProgress || syncBusy || debounced {
            #if DEBUG
            if now.timeIntervalSince(lastFamilyOperationTime) < 0.3 {
                print("⏳ [saveFamilyMembers] Debounce: too soon since last operation")
            } else {
                print("⚠️ [saveFamilyMembers] Already in progress, skipping")
            }
            #endif
            return
        }

        lastFamilyOperationTime = now
        clearDeleteButtonCache(reason: "saveFamilyMembers")  // Invalidate cache after any save
        lastFamilyOperationTime = now

        #if DEBUG
        logger.business("Saving \(familyMembers.count) family members to storage")
        #endif

        // Deduplicate before saving
        let deduped = deduplicateFamilyMembers(familyMembers)
        if deduped.count != familyMembers.count {
            #if DEBUG
            print("🧹 [saveFamilyMembers] Deduplicated: \(familyMembers.count) → \(deduped.count)")
            #endif
            familyMembers = deduped
        }

        guard let encoded = try? JSONEncoder().encode(familyMembers) else {
            print("❌ Failed to encode family members")
            return
        }

        UserDefaults.standard.set(encoded, forKey: familyMembersKey)
        let fid = FamilyLocalStore.loadPersistedFamilyId().trimmingCharacters(in: .whitespacesAndNewlines)
        FamilyLocalStore.persistRosterSnapshotFamilyId(fid)
        // Persist not-seen counters
        if let countersData = try? JSONEncoder().encode(notSeenCounters) {
            UserDefaults.standard.set(countersData, forKey: "family_not_seen_counters")
        }

        // synchronize() ONLY when necessary – moved here from cleanup to reduce spam
        UserDefaults.standard.synchronize()

        #if DEBUG
        print("✅ Stored \(familyMembers.count) family members in UserDefaults")
        #endif

        // Notify other screens; skip during server sync – we already mutated `familyMembers` in memory.
        if !allowDuringFamilySync {
            FamilyLocalStore.notifyFamilyMembersUpdated()
        }
    }
    
    // 🔥 FINAL v3: Агрессивная дедупликация + cleanup – server truth всегда
    // Seed при 0 → 1 (current as .parent). Force role=.parent for creator. Удаляет local-only IDs.
    // Решает "4 вместо 3", role=child/elderly для current user, "no changes skip save", extra MEM_*.
    private func deduplicateFamilyMembers(_ members: [FamilyMemberData]) -> [FamilyMemberData] {
        let myMemberId = UserDefaults.standard.string(forKey: "your_member_id") ?? ""
        var canonicalMap: [String: FamilyMemberData] = [:]
        
        for member in members {
            var canonicalKey = member.id
            if let sid = member.serverMemberId?.trimmingCharacters(in: .whitespacesAndNewlines), !sid.isEmpty {
                canonicalKey = sid
            } else if !myMemberId.isEmpty && (member.id == myMemberId || (member.serverMemberId == myMemberId)) {
                canonicalKey = myMemberId
            }
            
            if let existing = canonicalMap[canonicalKey] {
                let isCurrentUserEntry = !myMemberId.isEmpty && (member.id == myMemberId || member.serverMemberId == myMemberId || canonicalKey == myMemberId)
                if isCurrentUserEntry {
                    let preferNew = (member.role == .parent && existing.role != .parent) ||
                                   (member.serverMemberId != nil && existing.serverMemberId == nil) ||
                                   member.id.hasPrefix("MEM_") || !(member.localOnly ?? false)
                    if preferNew {
                        canonicalMap[canonicalKey] = member
                        print("🧹 [dedup] Updated CURRENT USER entry: \(member.name) (role=\(member.role), serverId=\(member.serverMemberId ?? "nil"))")
                        continue
                    }
                } else if (member.serverMemberId != nil && existing.serverMemberId == nil) {
                    canonicalMap[canonicalKey] = member
                }
                continue
            }
            canonicalMap[canonicalKey] = member
        }
        
        let deduped = Array(canonicalMap.values)
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        
        if deduped.count < members.count {
            let keptCurrent = deduped.first(where: { $0.isCurrentUser })?.name ?? "unknown"
            print("🧹 [deduplicateFamilyMembers] Removed \(members.count - deduped.count) duplicates. Kept \(deduped.count) (current user: \(keptCurrent))")
            VisualLogger.shared.log("🧹 DEDUP: removed \(members.count - deduped.count) dups → \(deduped.count) (current=\(keptCurrent))", level: .success, category: "FAMILY")
        }
        return deduped
    }
    
    // ✅ FINAL SIMPLIFIED: cleanupFamilyMembers – no more magic, only explicit desync handling
    // This replaces complex notSeenCounters + aggressive pruning with simple, predictable logic.
    private func cleanupFamilyMembers(serverIds: Set<String> = [], allowDuringFamilySync: Bool = false) {
        // Strong debounce - prevent cascade calls
        let now = Date()
        let syncBusy = isFamilySyncInProgress && !allowDuringFamilySync
        let debounced = !allowDuringFamilySync && now.timeIntervalSince(lastFamilyOperationTime) < 0.5
        if isFamilyLoadInProgress || syncBusy || debounced {
            return
        }
        lastFamilyOperationTime = now

        let beforeCount = familyMembers.count
        var cleaned = deduplicateFamilyMembers(familyMembers)
        let myMemberId = UserDefaults.standard.string(forKey: FamilyLocalStore.yourMemberIdUserDefaultsKey) ?? ""

        // Simple local-only cleanup - only if we have fresh server list
        if !serverIds.isEmpty {
            cleaned.removeAll { member in
                let id = member.serverMemberId ?? member.id
                let isKnownOnServer = serverIds.contains(id)
                return !isKnownOnServer && (member.localOnly == true) && id != myMemberId
            }
        }

        let hasRealChanges = cleaned.count != beforeCount

        if hasRealChanges {
            familyMembers = cleaned
            saveFamilyMembers(allowDuringFamilySync: allowDuringFamilySync)
            VisualLogger.shared.log("🧹 CLEANUP: \(beforeCount) → \(cleaned.count) members (real changes applied)", level: .info, category: "FAMILY")
        } else {
            VisualLogger.shared.log("🛡️ CLEANUP: no changes needed (already clean)", level: .debug, category: "FAMILY")
        }

        updateAdminStatus()  // ✅ OPTIMIZATION: Refresh admin status after cleanup

        // Reset counters (only once) - no more aggressive pruning
        notSeenCounters.removeAll()
        UserDefaults.standard.set(0, forKey: "family_sync_partial_retry_count")
        
        // ✅ STABLE ORDER: Sync additionOrder with current cleaned list (prune deleted members, keep new at end)
        let currentIds = familyMembers.map { $0.id }
        var updatedOrder = familyAdditionOrder.filter { currentIds.contains($0) }
        for id in currentIds where !updatedOrder.contains(id) {
            updatedOrder.append(id)
        }
        if updatedOrder != familyAdditionOrder {
            // Use direct UserDefaults write to avoid mutating computed property from non-mutating context
            UserDefaults.standard.set(updatedOrder, forKey: familyAdditionOrderKey)
            UserDefaults.standard.synchronize()
            VisualLogger.shared.log("📋 FAMILY ORDER synced after cleanup: \(updatedOrder.count) entries", level: .debug, category: "FAMILY")
        }
    }
    
    // Вспомогательная функция для получения аватара по роли
    private func getAvatarForRole(_ role: FamilyMemberCard.FamilyRole) -> String {
        switch role {
        case .parent: return "👨"
        case .child: return "👧"
        case .teenager: return "🧒"
        case .elderly: return "👵"
        }
    }

    private func serverRole(for role: FamilyMemberCard.FamilyRole) -> String {
        switch role {
        case .parent:
            return "parent"
        case .child:
            return "child"
        case .teenager:
            return "child"
        case .elderly:
            return "elderly"
        }
    }
    
    // ✅ OPTIMIZED: Cached admin status + delete button cache (prevents spam calls)
    // isCurrentUserCreator/isCurrentUserParent updated ONLY in updateAdminStatus()
    // deleteButtonCache prevents canShowDeleteButton() from running 20-50x per render
    private func updateAdminStatus() {
        let familyId = FamilyLocalStore.loadPersistedFamilyId()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let myMemberId = UserDefaults.standard.string(forKey: "your_member_id") ?? ""
        let isFirstRegistration = UserDefaults.standard.bool(forKey: AppConfig.UserDefaultsKeys.hasCompletedOnboarding) == false

        // Invalidate delete button cache ONLY when admin status actually changes (optimization)
        // This prevents cache thrashing on every onAppear/sync

        var newIsCreator = true
        var newIsParent = true

        // ✅ GOLDEN RULE FOR PROD: First registered user is ALWAYS creator + parent
        // This eliminates the root cause of desync (creator saved as child)
        if isFirstRegistration || familyMembers.isEmpty || familyId.isEmpty {
            newIsCreator = true
            newIsParent = true
            print("👑 FIRST REGISTRATION: Forcing isCurrentUserCreator=true and isCurrentUserParent=true")
        } else if !myMemberId.isEmpty && !familyMembers.isEmpty {
            let myInRoster = familyMembers.contains { $0.id == myMemberId || ($0.serverMemberId != nil && $0.serverMemberId == myMemberId) }
            if !myInRoster {
                newIsCreator = false
                newIsParent = false
                #if DEBUG
                print("👤 [updateAdminStatus] your_member_id не найден в ростере — сброс creator/parent до resync")
                #endif
            } else if let creatorStored = FamilyLocalStore.currentFamilyCreatorMemberId(), !creatorStored.isEmpty {
                newIsCreator = (myMemberId == creatorStored)
                newIsParent = FamilyRosterAccess.canManageRoster(members: familyMembers)
            } else {
                // Без сохранённого creator_id не используем «первый в списке» – порядок после сортировки недетерминирован и ломал роли/кнопки.
                newIsCreator = false
                newIsParent = FamilyRosterAccess.canManageRoster(members: familyMembers)
            }
        } else {
            // Fallback: check role from UserDefaults
            if let roleString = UserDefaults.standard.string(forKey: currentUserRoleKey) {
                let normalized = roleString.lowercased()
                newIsParent = normalized.contains("parent") || normalized.contains("родител")
                newIsCreator = newIsParent
            }
        }

        // Update only if changed to minimize @State updates + cache thrashing
        var statusChanged = false
        if isCurrentUserCreator != newIsCreator {
            isCurrentUserCreator = newIsCreator
            statusChanged = true
            #if DEBUG
            print("👤 [updateAdminStatus] isCurrentUserCreator = \(newIsCreator) (myMemberId=\(myMemberId.prefix(8)))")
            #endif
        }
        if isCurrentUserParent != newIsParent {
            isCurrentUserParent = newIsParent
            statusChanged = true
            #if DEBUG
            print("👤 [updateAdminStatus] isCurrentUserParent = \(newIsParent)")
            #endif
        }

        if statusChanged {
            clearDeleteButtonCache(reason: "admin_status_changed")
        }
    }

    // Legacy computed properties for backward compatibility during transition
    private var isFamilyCreator: Bool {
        isCurrentUserCreator
    }

    private var isUserParent: Bool {
        isCurrentUserParent
    }

    /// Добавление/удаление участников: серверный gate (`X-Actor-Can-Manage-Roster`) + локальная политика.
    private var canManageFamilyRoster: Bool {
        guard !FamilyLocalStore.isLikelyStaleFamilyContextForCurrentAccount(members: familyMembers) else {
            return false
        }
        if UserDefaults.standard.object(forKey: "family_actor_can_manage_roster_last") != nil {
            return UserDefaults.standard.bool(forKey: "family_actor_can_manage_roster_last")
        }
        return FamilyAccessPolicy.hasPermission(.manageAppProfiles, members: familyMembers)
    }

    private var needsCreateFamilyOnServer: Bool {
        FamilyLocalStore.needsServerFamilyCreation(members: familyMembers)
    }

    private func navigateToAddOrCreateFamily() {
        HapticFeedback.impact(.medium)
        if needsCreateFamilyOnServer {
            navigationManager.openFamilyConnect(mode: .doors)
        } else {
            navigationManager.openFamilyConnect(mode: .full)
        }
    }

    /// Family Sharing операции отделены от app-level профилей:
    /// доступ разрешён только parent-профилю (не elderly/child/teen).
    private var canManageFamilySharing: Bool {
        FamilyAccessPolicy.hasPermission(.manageFamilySharing, members: familyMembers)
    }

    private var familyMembersAsResponse: [FamilyMemberResponse] {
        familyMembers.map { member in
            FamilyMemberResponse(
                id: member.serverMemberId ?? member.id,
                name: member.name,
                role: member.role.rawValue,
                avatar: member.avatar,
                status: member.status.rawValue,
                threatsBlocked: member.threatsBlocked,
                lastActive: member.lastActive,
                devices: nil
            )
        }
    }

    private var shouldShowRosterConflictBanner: Bool {
        canManageFamilySharing && ProfileManager.shared.lastChildRosterConflictCount > 0
    }

    @ViewBuilder
    private var rosterConflictResolutionBanner: some View {
        if shouldShowRosterConflictBanner {
            let ru = localizationManager.currentLanguage == .russian
            VStack(alignment: .leading, spacing: 8) {
                Text(localizationManager.localized("family_roster_sync_conflict_title"))
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white)
                Text(ProfileManager.shared.lastChildRosterReconcileSummary ?? (ru
                    ? "Обнаружены конкурирующие изменения между устройствами."
                    : "Competing cross-device updates were detected."))
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button(localizationManager.localized("family_roster_use_server")) {
                        _ = ProfileManager.shared.resolveChildRosterConflicts(
                            members: familyMembersAsResponse,
                            familyId: FamilyLocalStore.loadPersistedFamilyId(),
                            prefer: .serverWins,
                            removeMissingServerLinkedChildren: true
                        )
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 10)
                    .background(Color.orange.opacity(0.35))
                    .cornerRadius(8)

                    Button(localizationManager.localized("family_roster_keep_local")) {
                        _ = ProfileManager.shared.resolveChildRosterConflicts(
                            members: familyMembersAsResponse,
                            familyId: FamilyLocalStore.loadPersistedFamilyId(),
                            prefer: .localWins,
                            removeMissingServerLinkedChildren: true
                        )
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 10)
                    .background(Color.blue.opacity(0.35))
                    .cornerRadius(8)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.24))
            .cornerRadius(10)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.orange.opacity(0.5), lineWidth: 1)
            )
        }
    }

    /// Краткий баннер: правило и текущее состояние (ваш id в списке / роль / можно ли управлять составом).
    @ViewBuilder
    private var familyRosterRulesInfoBanner: some View {
        let myId = UserDefaults.standard.string(forKey: FamilyLocalStore.yourMemberIdUserDefaultsKey) ?? ""
        let parents = FamilyRosterAccess.parentRoleCount(in: familyMembers)
        let roleLabel: String = {
            guard let me = familyMembers.first(where: { $0.id == myId || $0.serverMemberId == myId }) else {
                return localizationManager.localized("family_roster_not_in_list")
            }
            switch me.role {
            case .parent: return localizationManager.localized("family_role_parent_label")
            case .elderly: return localizationManager.localized("family_role_elderly_label")
            case .child: return localizationManager.localized("family_role_child_label")
            case .teenager: return localizationManager.localized("family_role_teen_label")
            }
        }()
        let rosterYesNo = canManageFamilyRoster
            ? localizationManager.localized("family_roster_yes")
            : localizationManager.localized("family_roster_no")
        let sharingState = canManageFamilySharing
            ? localizationManager.localized("family_roster_family_sharing_ok")
            : localizationManager.localized("family_roster_family_sharing_no")
        VStack(alignment: .leading, spacing: 6) {
            Text(localizationManager.localized("family_roster_who_can_manage_title"))
                .font(.caption.weight(.semibold))
                .foregroundColor(Color.secondaryGold)
            Text(localizationManager.localized("family_roster_who_can_manage_body"))
                .font(.caption2)
                .foregroundColor(.white.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
            Divider().background(Color.white.opacity(0.2))
            Text(localizationManager.localized("family_roster_on_this_device"))
                .font(.caption.weight(.semibold))
                .foregroundColor(Color.secondaryGold)
            Text(
                "\(localizationManager.localized("family_roster_device_id_prefix")) \(myId.isEmpty ? "–" : String(myId.prefix(14)))… · \(localizationManager.localized("family_roster_device_role_prefix")) \(roleLabel) · \(localizationManager.localized("family_roster_device_parents_count")) \(parents) · \(localizationManager.localized("family_roster_device_can_manage")) \(rosterYesNo)"
            )
                .font(.caption2)
                .foregroundColor(.white.opacity(0.78))
                .fixedSize(horizontal: false, vertical: true)
            Text("\(localizationManager.localized("family_roster_family_sharing_line")) \(sharingState)")
                .font(.caption2)
                .foregroundColor(.white.opacity(0.72))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.secondaryGold.opacity(0.35), lineWidth: 1)
        )
    }

    // ✅ CACHE for canShowDeleteButton - prevents massive spam during renders/syncs
    @State private var deleteButtonCache: [String: Bool] = [:]
    @State private var lastDeleteButtonLogTime: [String: Date] = [:]  // Prevents repeated VisualLogger spam

    private func clearDeleteButtonCache(reason: String = "manual") {
        if !deleteButtonCache.isEmpty {
            deleteButtonCache.removeAll()
            lastDeleteButtonLogTime.removeAll()
            #if DEBUG
            print("🧹 [clearDeleteButtonCache] Cache cleared (\(familyMembers.count) members). Reason: \(reason)")
            #endif
        }
    }
    
    // Проверяем, новая ли это семья (1 участник или меньше)
    private var isNewFamily: Bool {
        return familyMembers.count <= 1
    }
    
    // Old computed property removed - now uses cached @State via legacy wrapper above
    // (This duplication was causing the build error)
    
    // Получаем список детей из familyMembers (для использования в модальных окнах)
    private var childrenNames: [String] {
        familyMembers
            .filter { member in
                member.role == .child || member.role == .teenager
            }
            .map { $0.name }
    }
    
    // ✅ Sync: number of children for the family protection card
    private var childrenCount: Int {
        familyMembers.filter { member in
            member.role == .child || member.role == .teenager
        }.count
    }
    
    // MARK: - Visibility rules for delete (trash) button
    // Удаление из UI: только родитель/пожилой (canManageFamilyRoster). «Себя» определяем только по совпадению с your_member_id – без флага «создатель» для чужой строки.

    /// Создатель семьи для правил удаления: `family_creator_member_id` с `createFamily`, иначе первый родитель/пожилой в списке (join без creator в API).
    private func resolvedFamilyCreatorMemberForDeletionRules() -> FamilyMemberData? {
        if let cid = FamilyLocalStore.currentFamilyCreatorMemberId() {
            if let m = familyMembers.first(where: { $0.id == cid || $0.serverMemberId == cid }) {
                return m
            }
        }
        return familyMembers.first(where: { $0.role == .parent || $0.role == .elderly })
    }

    private func canShowDeleteButton(for member: FamilyMemberData) -> Bool {
        let key = member.serverMemberId ?? member.id

        // ✅ CACHE HIT - massive reduction in calls (was 20-50x per render)
        if let cached = deleteButtonCache[key] {
            return cached
        }

        let isAdmin = canManageFamilyRoster
        let myMemberId = UserDefaults.standard.string(forKey: FamilyLocalStore.yourMemberIdUserDefaultsKey) ?? ""

        // Для логов: совпадение с серверным создателем семьи (не влияет на isMe после фикса).
        let isCreator: Bool
        if let creatorMember = resolvedFamilyCreatorMemberForDeletionRules() {
            isCreator = (creatorMember.id == member.id || creatorMember.serverMemberId == member.serverMemberId)
                && (member.role == .parent || member.role == .elderly)
        } else {
            isCreator = false
        }

        let isMe = (member.id == myMemberId) || (member.serverMemberId == myMemberId)

        let hasServerId = (member.serverMemberId != nil) || member.id.hasPrefix("MEM_") || member.id.count > 8
        let otherMembersExist = familyMembers.count > 1 ||
                               familyMembers.filter({ !($0.id == myMemberId || ($0.serverMemberId != nil && $0.serverMemberId == myMemberId)) }).count > 0

        let result = isAdmin && !isMe && hasServerId && otherMembersExist

        // Cache the result
        deleteButtonCache[key] = result

        // ✅ DEBOUNCED LOGGING: Both console print and VisualLogger now respect 2s cooldown per key
        let shouldLog = lastDeleteButtonLogTime[key] == nil ||
                        Date().timeIntervalSince(lastDeleteButtonLogTime[key] ?? Date.distantPast) >= 2.0

        if shouldLog {
            lastDeleteButtonLogTime[key] = Date()

            // Console print (DEBUG only) - now also debounced
            #if DEBUG
            let logPrefix = result ? "✅" : "⚠️"
            let statusText = result ? "VISIBLE" : "HIDDEN"
            print("\(logPrefix) [canShowDeleteButton] 🗑️ DELETE BUTTON \(statusText): \(member.name) | isMe=\(isMe) | admin=\(isAdmin) | cacheKey=\(key.prefix(8)) | isCreator=\(isCreator)")
            #endif

            // VisualLogger (production friendly)
            let level: VisualLogger.LogLevel = result ? .success : .warning
            VisualLogger.shared.log(
                "🗑️ DELETE BUTTON \(result ? "VISIBLE" : "HIDDEN"): \(member.name) | admin=\(isAdmin) | isMe=\(isMe) | creator=\(isCreator)",
                level: level,
                category: "FAMILY"
            )
        }

        return result
    }
    
    // Получаем имя первого ребенка (для дефолтного значения)
    private var firstChildName: String {
        childrenNames.first ?? ""
    }

    private var familySyncState: SyncState {
        syncEngine.latestStateByDomain[.family] ?? .idle
    }

    private var familySyncStatusTitle: String {
        familySyncState.localizedTitle(using: localizationManager)
    }

    private var familySyncStatusColor: Color {
        familySyncState.statusColor
    }
    
    var body: some View {
        ZStack {
            // Фон – Storm Mesh family light (Batch 1c, режим C)
            StormMeshBackground(variant: .family)
            
            VStack(spacing: 0) {
                // Header
                HStack {
                    Button(action: {
                        logger.buttonTap("Back", screen: "Family")
                        VisualLogger.shared.log("⬅️ Back button tapped on FamilyScreen", level: .info, category: "NAVIGATION")
                        print("🔙 [FamilyScreen] Back — goBackToPreviousScreen")
                        navigationManager.goBackToPreviousScreen(reason: "Family.onBack")
                    }) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundColor(.white)
                            .frame(width: 44, height: 44)
                            .background(Color.white.opacity(0.1))
                            .clipShape(Circle())
                    }
                    .accessibilityIdentifier("family_nav_back")
                    .accessibilityLabel(localizationManager.localized("family_back_button_label"))
                    .accessibilityHint(localizationManager.localized("family_back_button_hint"))
                    
                    Spacer()
                    
                    Text(localizationManager.localized("family_title"))
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(Color(red: 0.96, green: 0.62, blue: 0.04))
                        .accessibilityLabel(localizationManager.localized("family_header_accessibility"))
                        .accessibilityAddTraits(.isHeader)
                    
                    Spacer()
                    
                    HStack(spacing: 10) {
                        // Кнопка настроек уведомлений
                        Button(action: {
                            logger.buttonTap("Family Notification Settings", screen: "Family")
                            showFamilyNotificationSettings = true
                        }) {
                            Image(systemName: "bell.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(Color(red: 0.04, green: 0.07, blue: 0.16))
                                .frame(width: 40, height: 40)
                                .background(Color(red: 0.96, green: 0.62, blue: 0.04))
                                .clipShape(Circle())
                        }
                        .accessibilityLabel(localizationManager.localized("family_notification_settings"))
                        
                        // Toolbar «+»: родитель/пожилой (в т.ч. fallback по роли при рассинх id); тариф – на экране добавления или алерт при жёстком лимите
                        Button(action: {
                            logger.buttonTap("Add Member", screen: "Family")
                            guard canManageFamilyRoster || needsCreateFamilyOnServer else {
                                HapticFeedback.notification(.warning)
                                VisualLogger.shared.log("🚫 FAMILY ADD toolbar: canManageFamilyRoster=false", level: .warning, category: "FAMILY")
                                return
                            }
                            navigateToAddOrCreateFamily()
                        }) {
                            Image(systemName: "plus")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(Color(red: 0.04, green: 0.07, blue: 0.16))
                                .frame(width: 40, height: 40)
                                .background(Color(red: 0.96, green: 0.62, blue: 0.04))
                                .clipShape(Circle())
                                .opacity((canManageFamilyRoster || needsCreateFamilyOnServer) ? 1 : 0.35)
                        }
                        .accessibilityLabel(localizationManager.localized("add_member_accessibility"))
                        .accessibilityHint(localizationManager.localized("add_member_accessibility_hint"))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 20)

                HStack {
                    Spacer()
                    Text(familySyncStatusTitle)
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(familySyncStatusColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(familySyncStatusColor.opacity(0.15))
                        .clipShape(Capsule())
                }
                .padding(.horizontal, 20)
                .padding(.top, 6)

                if FamilyLocalStore.needsFamilyIdentityRepairHeuristic(
                    members: familyMembers,
                    canManageAppProfiles: canManageFamilyRoster
                ) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(Color.orange)
                            .font(.system(size: 18, weight: .semibold))
                        VStack(alignment: .leading, spacing: 8) {
                            Text(localizationManager.localized("family_identity_repair_banner_title"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.white)
                            Text(localizationManager.localized("family_identity_repair_banner_body"))
                                .font(.caption2)
                                .foregroundColor(.white.opacity(0.88))
                                .fixedSize(horizontal: false, vertical: true)
                            Button(action: {
                                runFamilyIdentityRepairFromCurrentRoster()
                            }) {
                                HStack(spacing: 6) {
                                    if isFamilyIdentityRepairing {
                                        ProgressView()
                                            .progressViewStyle(CircularProgressViewStyle(tint: .orange))
                                            .scaleEffect(0.85)
                                    }
                                    Text(localizationManager.localized("family_identity_repair_button"))
                                        .font(.caption.weight(.semibold))
                                }
                                .foregroundColor(.orange)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color.white.opacity(0.95))
                                .cornerRadius(8)
                            }
                            .disabled(isFamilyIdentityRepairing || familyMembers.isEmpty)
                            .buttonStyle(.plain)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background(Color.orange.opacity(0.22))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.orange.opacity(0.45), lineWidth: 1)
                    )
                    .cornerRadius(12)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(
                        localizationManager.localized("family_identity_repair_banner_title")
                            + ". "
                            + localizationManager.localized("family_identity_repair_banner_body")
                            + ". "
                            + localizationManager.localized("family_identity_repair_button")
                    )
                }
                
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 20) {
                        // Family Overview
                        VStack(spacing: 20) {
                            Text(localizationManager.localized("family_protection_title"))
                                .font(.h3)
                                .foregroundColor(Color.secondaryGold)
                                .accessibilityLabel(localizationManager.localized("family_protection_accessibility"))
                                .accessibilityAddTraits(.isHeader)
                            
                            // Improved stats: capacity "X of Y (Plan)" + progress – same SSOT as Main (`effectiveFamilyDisplay`).
                            let display2 = subscriptionManager.effectiveFamilyDisplay(localRosterCount: familyMembers.count)
                            let currentCount2 = display2.slotsUsed
                            let limit2 = display2.slotsMax
                            let capacityText2 = localizationManager.localized(
                                "family_member_capacity_with_plan_fmt",
                                currentCount2,
                                limit2
                            )
                            let progress = limit2 > 0 ? Double(currentCount2) / Double(limit2) : 0.0

                            HStack(spacing: 15) {
                                StatItem(
                                    icon: "👥",
                                    value: capacityText2,
                                    label: localizationManager.localized("family_members_label")
                                )
                                .accessibilityElement(children: .combine)
                                .accessibilityLabel(
                                    String(
                                        format: localizationManager.localized("family_members_accessibility_fmt"),
                                        capacityText2
                                    )
                                )
                                
                                StatItem(
                                    icon: "👶",
                                    value: "\(childrenCount)",
                                    label: "\(childrenCount == 1 ? localizationManager.localized("family_child") : childrenCount == 0 ? localizationManager.localized("family_no_children") : localizationManager.localized("family_children"))"
                                )
                                .accessibilityElement(children: .combine)
                                .accessibilityLabel(
                                    localizationManager.localized(
                                        childrenCount == 1 ? "family_child_stats_accessibility" : "family_children_stats_accessibility",
                                        childrenCount
                                    )
                                )
                                
                                StatItem(icon: "🛡️", value: "100%", label: localizationManager.localized("family_protection"))
                                    .accessibilityElement(children: .combine)
                                    .accessibilityLabel(localizationManager.localized("family_protection_stats_accessibility"))
                            }
                            .accessibilityElement(children: .contain)
                            .accessibilityLabel(localizationManager.localized("family_statistics_accessibility"))
                            
                            // Same SSOT as Main chip – never show 1/1 while Main shows 1/3 (or vice versa).
                            let display3 = subscriptionManager.effectiveFamilyDisplay(localRosterCount: familyMembers.count)
                            let currentCount3 = display3.slotsUsed
                            let limit3 = display3.slotsMax
                            let capacityText3 = localizationManager.localized(
                                "family_member_capacity_with_plan_fmt",
                                currentCount3,
                                limit3
                            )

                            Group {
                                if !canManageFamilyRoster {
                                    VStack(spacing: 6) {
                                        Text(localizationManager.localized("family_add_member"))
                                            .font(.system(size: 16, weight: .bold))
                                            .foregroundColor(.white.opacity(0.38))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 12)
                                            .background(
                                                LinearGradient(
                                                    colors: [Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.35), Color(red: 0.85, green: 0.47, blue: 0.02).opacity(0.35)],
                                                    startPoint: .leading,
                                                    endPoint: .trailing
                                                )
                                            )
                                            .clipShape(Capsule())
                                        Text(localizationManager.localized("family_add_member_denied_caption"))
                                            .font(.caption)
                                            .foregroundColor(.white.opacity(0.75))
                                            .multilineTextAlignment(.center)
                                    }
                                } else if canAddFamilyMemberUnderTariff {
                                    Button(action: {
                                        navigateToAddOrCreateFamily()
                                    }) {
                                        Text(localizationManager.localized("family_add_member"))
                                            .font(.system(size: 16, weight: .bold))
                                            .foregroundColor(.white)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 12)
                                            .background(
                                                LinearGradient(
                                                    colors: [Color(red: 0.96, green: 0.62, blue: 0.04), Color(red: 0.85, green: 0.47, blue: 0.02)],
                                                    startPoint: .leading,
                                                    endPoint: .trailing
                                                )
                                            )
                                            .clipShape(Capsule())
                                    }
                                } else {
                                    VStack(spacing: 8) {
                                        Text(localizationManager.localized("family_add_member"))
                                            .font(.system(size: 16, weight: .bold))
                                            .foregroundColor(.white.opacity(0.4))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 12)
                                            .background(
                                                LinearGradient(
                                                    colors: [Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.4), Color(red: 0.85, green: 0.47, blue: 0.02).opacity(0.4)],
                                                    startPoint: .leading,
                                                    endPoint: .trailing
                                                )
                                            )
                                            .clipShape(Capsule())
                                        Text(String(
                                            format: localizationManager.localized("family_add_limit_reached_capacity_fmt"),
                                            capacityText3
                                        ))
                                            .font(.caption)
                                            .foregroundColor(.secondaryGold)
                                            .multilineTextAlignment(.center)
                                        Button(localizationManager.localized("family_add_view_tariffs")) {
                                            navigationManager.navigateTo(.tariffs)
                                        }
                                        .font(.system(size: 14, weight: .semibold))
                                        // S80: dark ink on gold – not pure black wash on family list.
                                        .foregroundColor(Color(red: 0.04, green: 0.07, blue: 0.16))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(Color.secondaryGold)
                                        .clipShape(Capsule())
                                    }
                                }
                            }
                            .accessibilityLabel(localizationManager.localized("add_member_accessibility"))
                            .accessibilityHint(localizationManager.localized("add_member_accessibility_hint"))
                        }
                        .padding(25)
                        .aladdinProductCard(cornerRadius: 20)
                        .overlay(
                            RoundedRectangle(cornerRadius: 20)
                                .stroke(Color.secondaryGold.opacity(0.4), lineWidth: 2)
                        )

                        Button(action: {
                            navigateToAddOrCreateFamily()
                        }) {
                            HStack(alignment: .center, spacing: 14) {
                                AliveGlyph(id: .famInvite, size: 32) {
                                    Image(systemName: "person.badge.plus")
                                        .font(.system(size: 28, weight: .semibold))
                                        .foregroundColor(.secondaryGold)
                                }
                                .frame(width: 48, height: 48)
                                .background(Circle().fill(Color.secondaryGold.opacity(0.16)))

                                VStack(alignment: .leading, spacing: 5) {
                                    Text(localizationManager.localized("family_invite_card_title"))
                                        .font(.system(size: 16, weight: .bold))
                                        .foregroundColor(.white)
                                    Text(localizationManager.localized("family_invite_card_body"))
                                        .font(.caption)
                                        .foregroundColor(.white.opacity(0.78))
                                        .fixedSize(horizontal: false, vertical: true)
                                }

                                Spacer(minLength: 0)

                                Image(systemName: "chevron.right")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(.white.opacity(0.55))
                            }
                            .padding(16)
                            .background(Color.white.opacity(0.10))
                            .cornerRadius(16)
                            .overlay(
                                RoundedRectangle(cornerRadius: 16)
                                    .stroke(Color.secondaryGold.opacity(0.35), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(!canManageFamilyRoster || !canAddFamilyMemberUnderTariff)
                        .opacity((canManageFamilyRoster && canAddFamilyMemberUnderTariff) ? 1 : 0.55)
                        .accessibilityIdentifier("family_invite_card")
                        .accessibilityLabel(localizationManager.localized("family_invite_card_title"))
                        .accessibilityHint(localizationManager.localized("family_invite_card_body"))
                        
                        // Family Members
                        VStack(alignment: .leading, spacing: 20) {
                            Text(localizationManager.localized("family_members_title"))
                                .font(.h3)
                                .foregroundColor(Color.secondaryGold)
                                .accessibilityLabel(localizationManager.localized("family_members_title"))
                                .accessibilityAddTraits(.isHeader)

                            rosterConflictResolutionBanner
                            
                            // ✅ ИСПРАВЛЕНИЕ: Всегда показываем карточки участников когда они есть
                            // WelcomeCardForCreator показывается только если список ПУСТ
                            if !familyMembers.isEmpty {
                                // ✅ ИСПРАВЛЕНИЕ: Заменяем LazyVGrid на VStack для исправления touch events
                                VStack(spacing: 8) {
                                    // Баннер о скрытых локальных записях (C10)
                                    let hiddenCount = familyMembers.filter { (notSeenCounters[$0.id] ?? 0) >= maxNotSeenConsecutiveSyncs }.count
                                    if hiddenCount > 0 {
                                        Text(localizationManager.currentLanguage == .russian
                                             ? "Скрыто \(hiddenCount) локальных записей. Обновите список."
                                             : "\(hiddenCount) local entries hidden. Please refresh.")
                                            .font(.footnote)
                                            .foregroundColor(.white.opacity(0.8))
                                            .padding(.vertical, 6)
                                            .frame(maxWidth: .infinity)
                                            .background(Color.orange.opacity(0.2))
                                            .cornerRadius(8)
                                    }
                                    ForEach(familyMembers.filter { !optimisticallyRemovedIds.contains($0.id) }) { member in
                                        FamilyMemberCard(
                                            name: member.name,
                                            role: member.role,
                                            avatar: member.avatar,
                                            status: member.status,
                                            threatsBlocked: member.threatsBlocked,
                                            lastActive: member.lastActive,
                                            action: {
                                                self.navigateToMemberScreen(role: member.role)
                                            },
                                            onDelete: {
                                                requestRemoveFamilyMember(member)
                                            },
                                            showDeleteButton: canShowDeleteButton(for: member),
                                            isDeleteDisabled: {
                                                let hasServerId = (member.serverMemberId != nil) || member.id.hasPrefix("MEM_")
                                                return deletingMemberIds.contains(member.id) || !hasServerId
                                            }(),
                                            originBadge: ((member.localOnly ?? false) || (member.serverMemberId == nil && !member.id.hasPrefix("MEM_"))) ? "local" : "server",
                                            // ✅ FINAL v3: Use canonical ID for uniqueness to prevent duplicate renders
                                            memberId: member.serverMemberId ?? member.id,
                                            softPresenceLine: {
                                                _ = presenceRefreshTick
                                                return FamilyPresenceStore.softLine(
                                                    matchingIds: [
                                                        member.serverMemberId ?? "",
                                                        member.id,
                                                        member.canonicalId
                                                    ],
                                                    displayName: member.name,
                                                    localization: localizationManager
                                                )
                                            }(),
                                            softPresenceUrgent: {
                                                _ = presenceRefreshTick
                                                return FamilyPresenceStore.isNeedHelpUrgent(
                                                    matchingIds: [
                                                        member.serverMemberId ?? "",
                                                        member.id,
                                                        member.canonicalId
                                                    ],
                                                    displayName: member.name
                                                )
                                            }()
                                        )
                                        .environmentObject(localizationManager)
                                        // Гарантируем, что при видимой кнопке удаления хиты проходят
                                        .allowsHitTesting(true)
                                        .contentShape(Rectangle())
                                        .zIndex(1)
                                        .id(member.serverMemberId ?? member.id)  // FINAL v3: Prevent duplicate cards in ForEach
                                        .contextMenu {
                                            // Показываем меню только для администраторов и родителей
                                            if canShowDeleteButton(for: member) {
                                                Button(role: .destructive) {
                                                    requestRemoveFamilyMember(member)
                                                } label: {
                                                    Label(localizationManager.localized("family_remove_member"), systemImage: "trash")
                                                }
                                            }
                                        }
                                    }
                                    
                                    // Updated: AddMoreMemberCard now respects tariff limit via shared guard (no more <10 bypass)
                                    if canAddFamilyMemberUnderTariff && canManageFamilyRoster {
                                        AddMoreMemberCard {
                                            navigateToAddOrCreateFamily()
                                        }
                                        .environmentObject(localizationManager)
                                    }
                                    
                                    // ✅ ШАГ 4: Кнопка "Обновить список" + баннер синхронизации (UX-комфорт)
                                    if showSyncBanner {
                                        HStack {
                                            ProgressView()
                                                .scaleEffect(0.8)
                                            Text(localizationManager.localized("family_sync_banner_loading"))
                                                .font(.caption)
                                                .foregroundColor(.white.opacity(0.7))
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(Color.blue.opacity(0.2))
                                        .cornerRadius(12)
                                    }
                                    
                                    Button(action: {
                                        logger.buttonTap("Refresh Family List", screen: "Family")
                                        print("🔄 Пользователь нажал 'Обновить список семьи'")
                                        VisualLogger.shared.log("🔄 USER TRIGGERED: Manual family sync", level: .info, category: "FAMILY")
                                        loadFamilyMembers()
                                    }) {
                                        HStack(spacing: 6) {
                                            Image(systemName: "arrow.clockwise.circle.fill")
                                                .font(.system(size: 16))
                                            Text(localizationManager.localized("family_sync_refresh_button"))
                                                .font(.system(size: 14, weight: .medium))
                                        }
                                        .foregroundColor(.white.opacity(0.9))
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 10)
                                        .background(
                                            LinearGradient(
                                                colors: [Color.white.opacity(0.15), Color.white.opacity(0.05)],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            )
                                        )
                                        .cornerRadius(20)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 20)
                                                .stroke(Color.white.opacity(0.3), lineWidth: 1)
                                        )
                                    }
                                    
                                    Button {
                                        showClearLocalFamilyCacheConfirmation = true
                                    } label: {
                                        Text(localizationManager.localized("family_clear_local_cache_button"))
                                            .font(.caption)
                                            .foregroundColor(.white.opacity(0.65))
                                            .underline()
                                            .padding(.top, 4)
                                            .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.plain)
                                    .confirmationDialog(
                                        localizationManager.localized("family_clear_local_cache_title"),
                                        isPresented: $showClearLocalFamilyCacheConfirmation,
                                        titleVisibility: .visible
                                    ) {
                                        Button(localizationManager.localized("family_soft_reset_local_list"), role: .destructive) {
                                            performClearLocalFamilyRosterCacheAndReload()
                                        }
                                        Button(localizationManager.localized("family_full_local_family_reset"), role: .destructive) {
                                            performFullLocalFamilyContextResetAndReload()
                                        }
                                        Button(localizationManager.localized("common_cancel"), role: .cancel) {}
                                    } message: {
                                        Text(
                                            localizationManager.currentLanguage == .russian
                                            ? "Выберите режим: мягкий сброс очищает только локальный список и счетчики. Полный локальный сброс дополнительно очищает локальный family context (family_id/role/your_member_id) на этом устройстве. Серверная семья, JWT, trial и подписка не изменяются."
                                            : "Choose mode: soft reset clears only local list and counters. Full local reset also clears local family context (family_id/role/your_member_id) on this device. Server family, JWT, trial and subscription are not changed."
                                        )
                                    }
                                }
                            }
                            // Пустое состояние – CTA «Создать семью» или «Добавить первого участника»
                            else if isFamilyRosterHydrating
                                || isFamilyLoadInProgress
                                || isFamilySyncInProgress
                                || (familyMembers.isEmpty && hasCachedMembersInStorage()) {
                                VStack(spacing: Spacing.m) {
                                    ProgressView()
                                        .tint(.secondaryGold)
                                    Text(localizationManager.localized("family_members_loading"))
                                        .font(.subheadline)
                                        .foregroundColor(.white.opacity(0.7))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, Spacing.l)
                            }
                            else {
                                VStack(spacing: Spacing.m) {
                                    Text("👨‍👩‍👧‍👦")
                                        .font(.system(size: 48))
                                        .opacity(0.5)
                                    
                                    Text(localizationManager.localized("family_no_members"))
                                        .font(.subheadline)
                                        .foregroundColor(.white.opacity(0.7))

                                    if needsCreateFamilyOnServer {
                                        Text(localizationManager.localized("family_create_family_prompt"))
                                            .font(.caption)
                                            .foregroundColor(.white.opacity(0.65))
                                            .multilineTextAlignment(.center)
                                    }
                                    
                                    if needsCreateFamilyOnServer
                                        || canManageFamilyRoster {
                                        Button(action: {
                                            navigateToAddOrCreateFamily()
                                        }) {
                                            Text(localizationManager.localized(
                                                needsCreateFamilyOnServer
                                                    ? "add_member_create_family"
                                                    : "family_add_first_member"
                                            ))
                                                .font(.subheadline)
                                                .fontWeight(.semibold)
                                                .foregroundColor(.secondaryGold)
                                                .padding(.vertical, Spacing.s)
                                                .padding(.horizontal, Spacing.m)
                                                .background(Color.secondaryGold.opacity(0.1))
                                                .cornerRadius(CornerRadius.medium)
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: CornerRadius.medium)
                                                        .stroke(Color.secondaryGold.opacity(0.3), lineWidth: 1)
                                                )
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .padding(Spacing.l)
                            }
                        }
                        .padding(25)
                        .aladdinProductCard(cornerRadius: 20)
                        .overlay(
                            RoundedRectangle(cornerRadius: 20)
                                .stroke(Color.secondaryGold.opacity(0.4), lineWidth: 2)
                        )
                        
                        // Pay-pains S1: мастер пустой семьи (не стена карточек).
                        if PayPainsUIFlags.usesNewPayPainsFamily,
                           familyMembers.isEmpty,
                           !payPainsMasterDismissed,
                           !isFamilyRosterHydrating,
                           !isFamilyLoadInProgress {
                            payPainsEmptyFamilyMaster
                        }

                        if PayPainsUIFlags.usesNewPayPainsFamily {
                            // S2: ПК под участниками. Пустая семья + мастер – без стены карточек (S1).
                            let showPayPainsShelves = !familyMembers.isEmpty || payPainsMasterDismissed
                            if showPayPainsShelves {
                                if canManageFamilyRoster {
                                    parentalControlsSection
                                }
                                if !familyMembers.isEmpty {
                                    payPainsCalmSection
                                    payPainsWhereSection
                                    payPainsTogetherSection
                                }
                            }
                        } else {
                            // Legacy порядок (до pay-pains)
                            if !familyMembers.isEmpty {
                                FamilyDayStripView(onOpenTimeRules: { showTimeControlModalNew = true })
                                    .environmentObject(localizationManager)
                                FamilyShieldWeekDigestCard()
                                    .environmentObject(localizationManager)
                                FamilySafeWordCard(members: familyMembers)
                                    .environmentObject(localizationManager)
                                    .environmentObject(navigationManager)
                                FamilySecondHandPackCard(members: familyMembers)
                                    .environmentObject(localizationManager)
                                    .environmentObject(navigationManager)
                                FamilyIncidentFeedView(members: familyMembers)
                                    .environmentObject(localizationManager)
                                FamilyHabitRemindersSection(members: familyMembers)
                                    .environmentObject(localizationManager)
                                FamilyChallengesSection(members: familyMembers)
                                    .environmentObject(localizationManager)
                                Button {
                                    HapticFeedback.selection()
                                    navigationManager.navigateTo(.familyList)
                                } label: {
                                    HStack {
                                        AliveGlyph(id: .famMembers, size: 28) {
                                            Image(systemName: "checklist")
                                                .foregroundColor(.secondaryGold)
                                        }
                                        Text(localizationManager.localized("family_list_title"))
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundColor(.white)
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption)
                                            .foregroundColor(.white.opacity(0.55))
                                    }
                                    .padding()
                                    .aladdinProductCard(cornerRadius: 12)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("family_open_list")

                                Button {
                                    HapticFeedback.impact(.light)
                                    showWherePhone = true
                                } label: {
                                    HStack {
                                        Image(systemName: "location.circle.fill")
                                        Text(localizationManager.localized("where_phone_open"))
                                            .font(.subheadline.weight(.semibold))
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption)
                                    }
                                    .padding()
                                    .aladdinProductCard(cornerRadius: 12)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("family_where_phone")
                            }

                            if canManageFamilyRoster {
                                parentalControlsSection
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 100)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(localizationManager.localized("family_content_accessibility"))
            }
            // ✅ ИСПРАВЛЕНИЕ: Убираем последний Spacer, который может перекрывать карточки
            // Spacer()  // ЗАКОММЕНТИРОВАНО
        }
        // ✅ ИСПРАВЛЕНИЕ #5: Убрали sheet модал - теперь используем NavigationManager + AddMemberOptionsScreen
        // Это обеспечивает стабильную работу и правильную навигацию "Назад"
        // .sheet(isPresented: $showAddMemberModal) {
        //     AddMemberOptionsModal(isPresented: $showAddMemberModal)
        //         .environmentObject(navigationManager)
        //         .environmentObject(localizationManager)
        // }
        // Новые модалы для родительского контроля (7 карточек)
        .sheet(isPresented: $showContentBlockModal) {
            FamilyContentBlockModal(isPresented: $showContentBlockModal, isEnabled: $isContentBlockEnabled)
                .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showTimeControlModalNew) {
            FamilyTimeControlModal(isPresented: $showTimeControlModalNew, isEnabled: $isTimeControlEnabled)
                .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showMonitoringModalNew) {
            FamilyMonitoringModal(isPresented: $showMonitoringModalNew, isEnabled: $isMonitoringEnabled)
                .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showLocationModal) {
            FamilyLocationModal(isPresented: $showLocationModal, isEnabled: $isLocationEnabled)
                .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showWherePhone, onDismiss: {
            FamilyPushDeepLink.clearMapPendingOnDismiss(reason: "family_where_dismiss")
        }) {
            WhereIsPhoneScreen(isPresented: $showWherePhone)
                .environmentObject(localizationManager)
                .environmentObject(navigationManager)
        }
        .sheet(isPresented: $showFamilyGroups) {
            FamilyGroupsModal(isPresented: $showFamilyGroups)
                .environmentObject(localizationManager)
        }
        .onReceive(NotificationCenter.default.publisher(for: FamilyPushDeepLink.navigateToFamilyMapName)) { _ in
            if FamilyPushDeepLink.takeMapPresentationIfNeeded(reason: "family_notify") != nil {
                showWherePhone = true
            }
        }
        .sheet(isPresented: $showReportsModal) {
            FamilyReportsModal(isPresented: $showReportsModal, isEnabled: $isReportsEnabled)
                .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showAdditionalModal) {
            FamilyAdditionalModal(isPresented: $showAdditionalModal, isEnabled: $isAdditionalEnabled)
                .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showFamilyNotificationSettings) {
            FamilyNotificationSettingsModal()
                .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showReferralScreen) {
            ReferralScreen()
                .environmentObject(localizationManager)
                .environmentObject(navigationManager)
        }
        .sheet(isPresented: $showBypassProtectionModal) {
            FamilyBypassProtectionModal(
                isPresented: $showBypassProtectionModal,
                isEnabled: $isBypassProtectionEnabled
            )
            .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showParentalSettingsModal) {
            FamilyParentalControlSettingsModal(isPresented: $showParentalSettingsModal)
                .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showPostRegistrationDeviceGuide) {
            // P6: no white system sheet void – StormMesh + glass card (Удобный режим).
            ZStack {
                StormMeshBackground(variant: .neutral)
                PostRegistrationDeviceGuideModal(
                    onAddDevice: {
                        let now = Date().timeIntervalSince1970
                        UserDefaults.standard.set(now, forKey: postRegistrationDeviceNudgeLastShownKey)
                        UserDefaults.standard.synchronize()
                        VisualLogger.shared.log(
                            "👉 DEVICE_NUDGE CTA open devices tapped",
                            level: .info,
                            category: "ONBOARDING"
                        )
                        showPostRegistrationDeviceGuide = false
                        routePostRegistrationDeviceGuideCTA()
                    },
                    onLater: {
                        let now = Date().timeIntervalSince1970
                        UserDefaults.standard.set(now, forKey: postRegistrationDeviceNudgeLastShownKey)
                        UserDefaults.standard.synchronize()
                        VisualLogger.shared.log(
                            "⏰ DEVICE_NUDGE later tapped",
                            level: .info,
                            category: "ONBOARDING"
                        )
                        showPostRegistrationDeviceGuide = false
                    }
                )
                .padding(.horizontal, Spacing.l)
            }
            .environmentObject(localizationManager)
        }
        .sheet(item: $postAdminDevicePending, onDismiss: {
            // Свайп вниз или системное закрытие: как «Позже» – не оставляем зависшие pending-ключи.
            clearPendingPostAdminAddDeviceKeys()
        }) { pending in
            PostAdminAddDeviceCoordinatorSheet(
                pending: pending,
                onCloseFlow: {
                    VisualLogger.shared.log(
                        "✅ POST_ADMIN_ADD_DEVICE flow closed",
                        level: .info,
                        category: "ONBOARDING"
                    )
                    clearPendingPostAdminAddDeviceKeys()
                    postAdminDevicePending = nil
                },
                onNavigateDevicesTab: {
                    VisualLogger.shared.log(
                        "👉 POST_ADMIN_ADD_DEVICE CTA open devices tab",
                        level: .info,
                        category: "ONBOARDING"
                    )
                    clearPendingPostAdminAddDeviceKeys()
                    postAdminDevicePending = nil
                    navigationManager.navigateTo(.devices)
                }
            )
            .environmentObject(localizationManager)
            .environmentObject(navigationManager)
        }
        // Removed quick add sheet; using navigation flow instead
        .overlay(alignment: .bottom) {
            if let message = removeMemberErrorMessage, !message.isEmpty {
                Text(message)
                    .font(.footnote)
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color.dangerRed.opacity(0.92))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .shadow(radius: 6)
                    .padding(.bottom, 18)
                    .onTapGesture { removeMemberErrorMessage = nil }
            }
        }
        .overlay(alignment: .bottom) {
            if let message = removeMemberSuccessMessage, !message.isEmpty {
                Text(message)
                    .font(.footnote)
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color.green.opacity(0.92))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .shadow(radius: 6)
                    .padding(.bottom, 62)
                    .onTapGesture { removeMemberSuccessMessage = nil }
            }
        }
        .overlay(alignment: .bottom) {
            if let message = familySyncContextBanner, !message.isEmpty {
                Text(message)
                    .font(.footnote)
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(Color.orange.opacity(0.94))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .shadow(radius: 6)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 106)
                    .onTapGesture { familySyncContextBanner = nil }
            }
        }
        .overlay(alignment: .bottom) {
            if let hint = incompleteFamilyServerDataBannerText, !hint.isEmpty {
                Text(hint)
                    .font(.footnote)
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(Color.purple.opacity(0.92))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .shadow(radius: 6)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 150)
            }
        }
        .confirmationDialog(
            localizationManager.localized("family_remove_member"),
            isPresented: Binding(
                get: { pendingRemovalMember != nil },
                set: { isPresented in
                    if !isPresented { pendingRemovalMember = nil }
                }
            ),
            titleVisibility: .visible
        ) {
            if let member = pendingRemovalMember {
                Button(
                    localizationManager.currentLanguage == .russian
                        ? "Удалить \(member.name)"
                        : "Remove \(member.name)",
                    role: .destructive
                ) {
                    let target = member
                    pendingRemovalMember = nil
                    VisualLogger.shared.log("🗑️ REMOVE DIALOG: confirm tapped for \(target.name) id=\(target.id)", level: .info, category: "FAMILY")
                    VisualLogger.shared.log("🗑️ REMOVE GATE: bypassed (simplified flow)", level: .info, category: "FAMILY")
                    removeFamilyMember(target)
                }
            }
            Button(localizationManager.localized("common_cancel"), role: .cancel) {
                pendingRemovalMember = nil
            }
        } message: {
            if let member = pendingRemovalMember {
                Text(
                    localizationManager.currentLanguage == .russian
                        ? "Подтвердите удаление участника \(member.name)."
                        : "Confirm removing member \(member.name)."
                )
            }
        }
        // ✅ Пересоздаём View при изменении языка для обновления всех текстов
        .id("family_lang_\(localizationManager.currentLanguage.rawValue)")
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            // ✅ ИСПРАВЛЕНИЕ: Обновляем только баланс, список участников не перезагружаем
            // чтобы не потерять добавленных участников и не запускать цикл повторных GET /family/members
            unicornBalance = UnicornRewardsStore.readBalance(for: UnicornRewardsStore.resolveActiveChildId())
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("FamilyMembersUpdated"))) { _ in
            // Reload local cache only – do NOT schedule API sync here (was causing sync→save→notify CPU loop).
            guard !isFamilyLoadInProgress && !isFamilySyncInProgress else {
                #if DEBUG
                print("🔄 [FamilyMembersUpdated] Skipping reload - already in progress")
                #endif
                return
            }
            reloadFamilyMembersFromStorageOnly()
            if familyMembers.count > 1 {
                UserDefaults.standard.set(false, forKey: postRegistrationDeviceNudgePendingKey)
                UserDefaults.standard.synchronize()
            }
        }
        .onAppear {
            logger.screenLoad("FamilyScreen")
            hydrateFamilyMembersFromStorageImmediate()
            Task { await FamilyImOkService.refreshPresenceFromServer() }
            presenceRefreshTick += 1
            // Не сбрасываем admin_add_mode сразу: ждём подтверждения сервера или таймаут
            let addTs = UserDefaults.standard.double(forKey: "admin_add_recent_ts")
            let nowTs = Date().timeIntervalSince1970
            if addTs == 0 || (nowTs - addTs) > 60.0 {
                UserDefaults.standard.set(false, forKey: "admin_add_mode")
                UserDefaults.standard.synchronize()
            }

            // ✅ ШАГ 1 + ШАГ 3: Принудительное обновление + проверка роли админа при каждом появлении экрана
            let needsRefresh = UserDefaults.standard.bool(forKey: "needs_family_refresh_on_return")
            if needsRefresh {
                print("🔄 [FamilyScreen.onAppear] Принудительное обновление списка после возврата из профиля")
                UserDefaults.standard.set(false, forKey: "needs_family_refresh_on_return")
                loadFamilyMembers()  // Полная перезагрузка + синхронизация
            } else if familyMembers.isEmpty {
                print("🔄 [FamilyScreen.onAppear] Список пуст, загружаем участников")
                loadFamilyMembers()
            } else {
                print("🔄 [FamilyScreen.onAppear] Список уже загружен (\(familyMembers.count) участников). Проверяем статус админа...")
                // Лёгкая фоновая синхронизация для актуальности delete button и canManageFamilyRoster
                scheduleCoalescedFamilySync()
            }
            updateAdminStatus()  // ✅ OPTIMIZATION: Update cached admin status once on appear
            clearDeleteButtonCache(reason: "onAppear")  // Clear only on major screen updates
            loadParentalRules()  // ✅ BUILD 96: Загружаем ParentalControlRules асинхронно
            refreshParentalControlDemoStrings()
            evaluatePostRegistrationDeviceGuide()
            evaluatePostAdminAddDeviceOffer()
            refreshBypassCardFromServer()
            refreshBypassDetectorsActiveCount()
        }
        .onReceive(NotificationCenter.default.publisher(for: .familyPresenceDidChange)) { _ in
            presenceRefreshTick += 1
        }
        .onChange(of: familyBypassSelectedChildId) { _ in
            refreshBypassCardFromServer()
            refreshBypassDetectorsActiveCount()
        }
        // ✅ ИСПРАВЛЕНИЕ #6: Убрали onChange для showAddMemberModal - теперь используем NavigationManager
        // При возврате с AddMemberOptionsScreen список обновится автоматически через onAppear
        // .onChange(of: showAddMemberModal) { newValue in
        //     if !newValue {
        //         print("🔄 [FamilyScreen] Модал добавления закрыт, обновляем список участников")
        //     }
        // }
    }
}

/// Внутри одного sheet: оффер → форма `AddDeviceView` с тем же `memberId` / именем (без второго модального окна).
private struct PostAdminAddDeviceCoordinatorSheet: View {
    @EnvironmentObject private var localizationManager: LocalizationManager

    let pending: PostAdminDevicePending
    let onCloseFlow: () -> Void
    let onNavigateDevicesTab: () -> Void

    @State private var showAddDeviceForm: Bool = false

    var body: some View {
        // Same pattern as post-reg device guide: no white system sheet void.
        ZStack {
            StormMeshBackground(variant: .neutral)
            Group {
                if showAddDeviceForm {
                    AddDeviceView(
                        preselectedOwnerMemberId: pending.memberId,
                        preselectedOwnerDisplayName: pending.displayName,
                        onDeviceAdded: {
                            UserDefaults.standard.set(true, forKey: AppConfig.UserDefaultsKeys.pendingMainDashboardDevicesRefresh)
                            NotificationCenter.default.post(name: NSNotification.Name("FamilyDevicesDidChange"), object: nil)
                            onCloseFlow()
                        }
                    )
                    .environmentObject(localizationManager)
                } else {
                    PostAdminAddDeviceOfferSheet(
                        memberDisplayName: pending.displayName,
                        onAddDevice: {
                            VisualLogger.shared.log(
                                "👉 POST_ADMIN_ADD_DEVICE CTA add_device tapped",
                                level: .info,
                                category: "ONBOARDING"
                            )
                            showAddDeviceForm = true
                        },
                        onOpenDevicesTab: onNavigateDevicesTab,
                        onLater: {
                            VisualLogger.shared.log(
                                "⏰ POST_ADMIN_ADD_DEVICE later tapped",
                                level: .info,
                                category: "ONBOARDING"
                            )
                            onCloseFlow()
                        }
                    )
                    .environmentObject(localizationManager)
                }
            }
        }
    }
}

/// Предложение сразу после admin-add: зарегистрировать устройство для только что добавленного участника.
/// Family Settings style: backgroundDark + NY/gold title, readable secondary «Позже».
private struct PostAdminAddDeviceOfferSheet: View {
    @EnvironmentObject private var localizationManager: LocalizationManager
    let memberDisplayName: String
    let onAddDevice: () -> Void
    let onOpenDevicesTab: () -> Void
    let onLater: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(localizationManager.localized("post_admin_add_device_offer_title"))
                .font(AladdinFamilyType.title2())
                .foregroundColor(.secondaryGold)
                .accessibilityAddTraits(.isHeader)

            Text(String(format: localizationManager.localized("post_admin_add_device_offer_subtitle"), memberDisplayName))
                .font(.body)
                .foregroundColor(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: Spacing.s) {
                Button {
                    HapticFeedback.impact(.light)
                    onAddDevice()
                } label: {
                    Text(localizationManager.localized("post_admin_add_device_offer_primary"))
                        .font(.bodyBold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.secondaryGold)
                        .foregroundColor(.backgroundDark)
                        .cornerRadius(CornerRadius.medium)
                }
                .accessibilityLabel(localizationManager.localized("post_admin_add_device_offer_primary"))

                Button {
                    HapticFeedback.impact(.light)
                    onOpenDevicesTab()
                } label: {
                    Text(localizationManager.localized("post_admin_add_device_offer_open_devices"))
                        .font(.bodyBold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .foregroundColor(.secondaryGold)
                        .background(Color.clear)
                        .overlay(
                            RoundedRectangle(cornerRadius: CornerRadius.medium)
                                .stroke(Color.secondaryGold.opacity(0.7), lineWidth: 1.5)
                        )
                }
                .accessibilityLabel(localizationManager.localized("post_admin_add_device_offer_open_devices"))

                Button {
                    HapticFeedback.selection()
                    onLater()
                } label: {
                    Text(localizationManager.localized("post_admin_add_device_offer_secondary"))
                        .font(.body.weight(.semibold))
                        .underline(true, color: Color.secondaryGold.opacity(0.85))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .foregroundColor(.white)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(localizationManager.localized("post_admin_add_device_offer_secondary"))
                .accessibilityIdentifier("post_admin_add_device_later")
            }
        }
        .padding(Spacing.l)
        .background(
            RoundedRectangle(cornerRadius: CornerRadius.large)
                .fill(Color.backgroundDark)
                .overlay(
                    RoundedRectangle(cornerRadius: CornerRadius.large)
                        .stroke(Color.secondaryGold.opacity(0.4), lineWidth: 1.2)
                )
        )
        .padding(Spacing.l)
    }
}

private struct PostRegistrationDeviceGuideModal: View {
    @EnvironmentObject private var localizationManager: LocalizationManager
    let onAddDevice: () -> Void
    let onLater: () -> Void

    var body: some View {
        // W13: title/steps light on glass (match W12 / post-reg StormMesh).
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(localizationManager.localized("post_reg_device_title"))
                .font(AladdinFamilyType.title2())
                .foregroundColor(.white)
                .accessibilityAddTraits(.isHeader)

            Text(localizationManager.localized("post_reg_device_subtitle"))
                .font(AladdinFamilyType.subheadline())
                .foregroundColor(.white.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: Spacing.s) {
                Text("1. \(localizationManager.localized("post_reg_device_step_1"))")
                Text("2. \(localizationManager.localized("post_reg_device_step_2"))")
                Text("3. \(localizationManager.localized("post_reg_device_step_3"))")
            }
            .font(AladdinFamilyType.body())
            .foregroundColor(.white.opacity(0.92))

            HStack(spacing: Spacing.s) {
                Button {
                    HapticFeedback.impact(.light)
                    onLater()
                } label: {
                    Text(localizationManager.localized("post_reg_device_later"))
                        .font(AladdinFamilyType.body(weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.secondaryGold.opacity(0.22))
                        .foregroundColor(.secondaryGold)
                        .overlay(
                            RoundedRectangle(cornerRadius: CornerRadius.medium)
                                .stroke(Color.secondaryGold.opacity(0.55), lineWidth: 1)
                        )
                        .cornerRadius(CornerRadius.medium)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(localizationManager.localized("post_reg_device_later"))

                Button {
                    HapticFeedback.impact(.light)
                    onAddDevice()
                } label: {
                    Text(localizationManager.localized("post_reg_device_add_now"))
                        .font(AladdinFamilyType.body(weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            LinearGradient(
                                colors: [Color.primaryBlue, Color.primaryBlue.opacity(0.88)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .foregroundColor(.white)
                        .cornerRadius(CornerRadius.medium)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(localizationManager.localized("post_reg_device_add_now"))
            }
        }
        .padding(Spacing.l)
        .stormGlassCard(cornerRadius: CornerRadius.large)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(localizationManager.localized("post_reg_device_title"))
    }
}

// MARK: - Parental Controls Section

extension FamilyScreen {

    /// Демо-строки карточек родительского контроля – всегда из `localizationManager`, не из «замороженного» init `@State`.
    fileprivate func refreshParentalControlDemoStrings() {
        timeRemaining = localizationManager.localized("family_time_remaining_placeholder")
        locationStatus = localizationManager.localized("parental_location_home")
        locationLastUpdate = localizationManager.localized("family_location_last_update_placeholder")
    }
    
    // MARK: - Pay-pains Family shelves (S1 / S2 / S5)

    private var payPainsEmptyFamilyMaster: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(localizationManager.localized("pay_pains_family_master_title"))
                .font(.h3)
                .foregroundColor(Color.secondaryGold)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: Spacing.s) {
                Text(localizationManager.localized("pay_pains_family_master_step1"))
                Text(localizationManager.localized("pay_pains_family_master_step2"))
                Text(localizationManager.localized("pay_pains_family_master_step3"))
                Text(localizationManager.localized("pay_pains_family_master_step4"))
            }
            .font(.subheadline)
            .foregroundColor(.white.opacity(0.85))

            HStack(spacing: Spacing.m) {
                Button {
                    navigateToAddOrCreateFamily()
                } label: {
                    Text(localizationManager.localized("pay_pains_family_master_cta"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Spacing.s)
                        .background(Color.secondaryGold.opacity(0.35))
                        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.medium))
                }
                .buttonStyle(.plain)

                Button {
                    payPainsMasterDismissed = true
                } label: {
                    Text(localizationManager.localized("onboarding_skip"))
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.65))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(Spacing.m)
        .aladdinProductCard(cornerRadius: CornerRadius.large)
        .accessibilityIdentifier("pay_pains_family_master")
    }

    private var payPainsCalmSection: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(localizationManager.localized("pay_pains_family_calm_title"))
                .font(.h3)
                .foregroundColor(Color.secondaryGold)
                .accessibilityAddTraits(.isHeader)

            FamilySafeWordCard(members: familyMembers)
                .environmentObject(localizationManager)
                .environmentObject(navigationManager)
            FamilySecondHandPackCard(members: familyMembers)
                .environmentObject(localizationManager)
                .environmentObject(navigationManager)
        }
        .padding(Spacing.m)
        .aladdinProductCard(cornerRadius: CornerRadius.large)
    }

    private var payPainsWhereSection: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(localizationManager.localized("pay_pains_family_where_title"))
                .font(.h3)
                .foregroundColor(Color.secondaryGold)
                .accessibilityAddTraits(.isHeader)

            Button {
                HapticFeedback.impact(.light)
                showWherePhone = true
            } label: {
                HStack {
                    Image(systemName: "location.circle.fill")
                        .foregroundColor(Color.secondaryGold)
                    Text(localizationManager.localized("where_phone_open"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.55))
                }
                .padding()
                .background(Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("family_where_phone")
        }
        .padding(Spacing.m)
        .aladdinProductCard(cornerRadius: CornerRadius.large)
    }

    private var payPainsTogetherSection: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    payPainsTogetherExpanded.toggle()
                }
            } label: {
                HStack {
                    Text(localizationManager.localized("pay_pains_family_together_title"))
                        .font(.h3)
                        .foregroundColor(Color.secondaryGold)
                    Spacer()
                    Text(localizationManager.localized("pay_pains_family_together_expand"))
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.65))
                    Image(systemName: payPainsTogetherExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Color.secondaryGold)
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("pay_pains_family_together")

            if payPainsTogetherExpanded {
                FamilyDayStripView(onOpenTimeRules: { showTimeControlModalNew = true })
                    .environmentObject(localizationManager)
                FamilyShieldWeekDigestCard()
                    .environmentObject(localizationManager)
                FamilyIncidentFeedView(members: familyMembers)
                    .environmentObject(localizationManager)
                FamilyHabitRemindersSection(members: familyMembers)
                    .environmentObject(localizationManager)
                FamilyChallengesSection(members: familyMembers)
                    .environmentObject(localizationManager)
                Button {
                    navigationManager.navigateTo(.familyList)
                } label: {
                    HStack {
                        AliveGlyph(id: .famMembers, size: 28) {
                            Image(systemName: "checklist")
                        }
                        Text(localizationManager.localized("family_list_title"))
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                    }
                    .padding()
                    .background(Color.white.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("family_open_list")

                if AppConfig.isFamilyChatAvailable {
                    Button {
                        HapticFeedback.impact(.light)
                        navigationManager.navigateTo(.familyChat)
                    } label: {
                        HStack {
                            AliveGlyph(id: .famChat, size: 28) {
                                Image(systemName: "message.fill")
                            }
                            Text(localizationManager.localized("pay_pains_menu_family_chat"))
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                        }
                        .foregroundColor(.textPrimary)
                        .padding()
                        .background(Color.white.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("family_open_chat")
                }

                Button {
                    HapticFeedback.impact(.light)
                    showFamilyGroups = true
                } label: {
                    HStack {
                        AliveGlyph(id: .famGroups, size: 28) {
                            Image(systemName: "person.3.fill")
                        }
                        Text(localizationManager.localized("family_groups_title"))
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                    }
                    .foregroundColor(.textPrimary)
                    .padding()
                    .background(Color.white.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("family_open_groups")

                // S46 – leave family on this device (not group labels; not self-remove API).
                Button {
                    HapticFeedback.notification(.warning)
                    showLeaveFamilyConfirm = true
                } label: {
                    HStack {
                        Image(systemName: "rectangle.portrait.and.arrow.right")
                        Text(localizationManager.localized("family_leave_title"))
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                    }
                    .foregroundColor(.dangerRed)
                    .padding()
                    .background(Color.dangerRed.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("family_leave_button")

                if let leaveFamilyBanner, !leaveFamilyBanner.isEmpty {
                    Text(leaveFamilyBanner)
                        .font(.caption)
                        .foregroundColor(.secondaryGold)
                        .accessibilityIdentifier("family_leave_banner")
                }
            }
        }
        .padding(Spacing.m)
        .aladdinProductCard(cornerRadius: CornerRadius.large)
        .confirmationDialog(
            localizationManager.localized("family_leave_title"),
            isPresented: $showLeaveFamilyConfirm,
            titleVisibility: .visible
        ) {
            Button(localizationManager.localized("family_leave_confirm"), role: .destructive) {
                FamilyLocalStore.leaveFamilyOnThisDevice()
                FamilyMapShareSessionStore.endSession()
                familyMembers = []
                leaveFamilyBanner = localizationManager.localized("family_leave_done")
                HapticFeedback.notification(.success)
            }
            Button(localizationManager.localized("family_leave_cancel"), role: .cancel) {}
        } message: {
            Text(localizationManager.localized("family_leave_body"))
        }
    }

    private func payPainsPrimaryPCWindow(
        icon: String,
        title: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: {
            HapticFeedback.impact(.light)
            action()
        }) {
            VStack(spacing: Spacing.s) {
                Text(icon)
                    .font(.system(size: 28))
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, minHeight: 96)
            .padding(Spacing.s)
            .background(Color.white.opacity(0.10))
            .clipShape(RoundedRectangle(cornerRadius: CornerRadius.medium))
            .overlay(
                RoundedRectangle(cornerRadius: CornerRadius.medium)
                    .stroke(Color.secondaryGold.opacity(0.35), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var parentalControlsSection: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack {
                Text(
                    PayPainsUIFlags.usesNewPayPainsFamily
                        ? localizationManager.localized("pay_pains_family_pc_title")
                        : localizationManager.localized("family_parental_control")
                )
                    // D1.5: serif на ключевом заголовке Семьи при новом UI; иначе прежний .h3.
                    .font(
                        PayPainsUIFlags.usesNewPayPainsFamily
                            ? Font.system(.title3, design: .serif).weight(.bold)
                            : .h3
                    )
                    .foregroundColor(Color.secondaryGold)
                    .accessibilityAddTraits(.isHeader)

                Spacer()

                Button(action: {
                    HapticFeedback.impact(.light)
                    showParentalSettingsModal = true
                }) {
                    if PayPainsUIFlags.usesNewPayPainsFamily {
                        // S10: одна шестерёнка, hit ≥44
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(Color.secondaryGold)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    } else {
                        HStack(spacing: Spacing.xs) {
                            Image(systemName: "gearshape.fill")
                                .font(.system(size: 16))
                                .foregroundColor(Color.secondaryGold)
                            Text(localizationManager.localized("family_settings"))
                                .font(.caption)
                                .fontWeight(.semibold)
                                .foregroundColor(Color.secondaryGold)
                        }
                        .padding(.horizontal, Spacing.s)
                        .padding(.vertical, Spacing.xs)
                        .background(
                            RoundedRectangle(cornerRadius: CornerRadius.small)
                                .fill(Color.secondaryGold.opacity(0.15))
                                .overlay(
                                    RoundedRectangle(cornerRadius: CornerRadius.small)
                                        .stroke(Color.secondaryGold.opacity(0.3), lineWidth: 1)
                                )
                        )
                    }
                }
                .accessibilityLabel(localizationManager.localized("family_parental_settings_accessibility"))
            }

            if PayPainsUIFlags.usesNewPayPainsFamily && !payPainsShowAllParentalCards {
                // S3 вар.1: три окна + «Показать все»
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.s), count: 3),
                    spacing: Spacing.s
                ) {
                    payPainsPrimaryPCWindow(
                        icon: "🔒",
                        title: localizationManager.localized("pay_pains_family_pc_sites"),
                        action: { showContentBlockModal = true }
                    )
                    payPainsPrimaryPCWindow(
                        icon: "⏱️",
                        title: localizationManager.localized("pay_pains_family_pc_time"),
                        action: { showTimeControlModalNew = true }
                    )
                    payPainsPrimaryPCWindow(
                        icon: "📍",
                        title: localizationManager.localized("pay_pains_family_pc_where_phone"),
                        action: {
                            showWherePhone = true
                        }
                    )
                }

                Button {
                    AnalyticsManager.shared.trackEvent("pay_pains_pc_show_all")
                    if UIAccessibility.isReduceMotionEnabled {
                        payPainsShowAllParentalCards = true
                    } else {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            payPainsShowAllParentalCards = true
                        }
                    }
                } label: {
                    Text(localizationManager.localized("pay_pains_family_pc_show_all"))
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.white.opacity(0.7))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("pay_pains_family_pc_show_all")
            } else {
                if PayPainsUIFlags.usesNewPayPainsFamily {
                    Button {
                        if UIAccessibility.isReduceMotionEnabled {
                            payPainsShowAllParentalCards = false
                        } else {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                payPainsShowAllParentalCards = false
                            }
                        }
                    } label: {
                        Text(localizationManager.localized("pay_pains_family_pc_show_less"))
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.white.opacity(0.7))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }

            // Сетка 2x3 - НОВЫЕ КАРТОЧКИ (S4: все 7 на месте)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.s), count: 2), spacing: Spacing.s) {
                // 1. Блокировка контента
                FamilyParentalControlCard(
                    icon: "🔒",
                    aliveIcon: .parentalContentBlock,
                    title: localizationManager.localized("parental_content_block"),
                    statusBadge: isContentBlockEnabled
                        ? localizationManager.localized("family_content_block_card_badge_on")
                        : localizationManager.localized("family_content_block_card_badge_off"),
                    statusText: isContentBlockEnabled
                        ? localizationManager.localized("family_content_block_card_status_on")
                        : localizationManager.localized("family_content_block_card_status_off"),
                    metric: localizationManager.localized("family_content_block_card_metric_hint"),
                    cardColor: .red.opacity(0.2),
                    borderColor: .red.opacity(0.4),
                    badgeColor: .successGreen,
                    isEnabled: Binding(
                        get: { isContentBlockEnabled },
                        set: { newValue in
                            isContentBlockEnabled = newValue
                            VisualLogger.shared.log("🔄 family_content_block_enabled = \(newValue)", level: .info, category: "PARENTAL.UI")
                        }
                    ),
                    action: { showContentBlockModal = true }
                )
                .environmentObject(localizationManager)
                
                // 2. Управление временем
                FamilyParentalControlCard(
                    icon: "⏱️",
                    aliveIcon: .parentalTime,
                    title: localizationManager.localized("parental_time_control"),
                    statusBadge: "⏳",
                    statusText: "⏳ \(timeRemaining)",
                    metric: "\(timeSchedules) \(localizationManager.localized("parental_schedules"))",
                    cardColor: .blue.opacity(0.2),
                    borderColor: .blue.opacity(0.4),
                    badgeColor: .warningOrange,
                    isEnabled: Binding(
                        get: { isTimeControlEnabled },
                        set: { newValue in
                            isTimeControlEnabled = newValue
                            VisualLogger.shared.log("🔄 family_time_control_enabled = \(newValue)", level: .info, category: "PARENTAL.UI")
                        }
                    ),
                    action: { showTimeControlModalNew = true }
                )
                .environmentObject(localizationManager)
                
                // 3. Мониторинг
                FamilyParentalControlCard(
                    icon: "👀",
                    aliveIcon: .parentalMonitor,
                    title: localizationManager.localized("parental_monitoring"),
                    statusBadge: "4/5",
                    statusText: "📊 \(monitoringWebsites) \(localizationManager.localized("parental_sites"))",
                    metric: "\(monitoringApps) \(localizationManager.localized("parental_apps"))",
                    cardColor: .purple.opacity(0.2),
                    borderColor: .purple.opacity(0.4),
                    badgeColor: .successGreen,
                    isEnabled: Binding(
                        get: { isMonitoringEnabled },
                        set: { newValue in
                            isMonitoringEnabled = newValue
                            VisualLogger.shared.log("🔄 family_monitoring_enabled = \(newValue)", level: .info, category: "PARENTAL.UI")
                        }
                    ),
                    action: { showMonitoringModalNew = true }
                )
                .environmentObject(localizationManager)
                
                // 4. Геолокация
                FamilyParentalControlCard(
                    icon: "📍",
                    aliveIcon: .parentalGeo,
                    title: localizationManager.localized("parental_geofence"),
                    statusBadge: "🏠",
                    statusText: "🏠 \(locationStatus.isEmpty ? localizationManager.localized("parental_location_home") : locationStatus)",
                    metric: localizationManager.localized("parental_location_accuracy_50m") + " • " + locationLastUpdate,
                    cardColor: .green.opacity(0.2),
                    borderColor: .green.opacity(0.4),
                    badgeColor: .successGreen,
                    isEnabled: Binding(
                        get: { isLocationEnabled },
                        set: { newValue in
                            isLocationEnabled = newValue
                            VisualLogger.shared.log("🔄 family_location_enabled = \(newValue)", level: .info, category: "PARENTAL.UI")
                        }
                    ),
                    action: { showLocationModal = true }
                )
                .environmentObject(localizationManager)
                
                // 5. Отчёты
                FamilyParentalControlCard(
                    icon: "📊",
                    aliveIcon: .parentalReports,
                    title: localizationManager.localized("parental_reports"),
                    statusBadge: "⚠️ \(reportsAlerts)",
                    statusText: reportsToday ? "📅 \(localizationManager.localized("parental_reports_today"))" : "📅 \(localizationManager.localized("parental_reports_week"))",
                    metric: "\(reportsAlerts) \(localizationManager.localized("parental_alerts"))",
                    cardColor: .orange.opacity(0.2),
                    borderColor: .orange.opacity(0.4),
                    badgeColor: .dangerRed,
                    isEnabled: Binding(
                        get: { isReportsEnabled },
                        set: { newValue in
                            isReportsEnabled = newValue
                            VisualLogger.shared.log("🔄 family_reports_enabled = \(newValue)", level: .info, category: "PARENTAL.UI")
                        }
                    ),
                    action: { showReportsModal = true }
                )
                .environmentObject(localizationManager)
                
                // 6. Дополнительно
                FamilyParentalControlCard(
                    icon: "⚙️",
                    aliveIcon: .settings,
                    title: localizationManager.localized("parental_additional"),
                    statusBadge: "✋ \(additionalRequests)",
                    statusText: "✋ \(additionalRequests) \(localizationManager.localized("parental_requests"))",
                    metric: additionalProtection ? "🛡️ \(localizationManager.localized("parental_protection_on"))" : "🛡️ \(localizationManager.localized("parental_protection_off"))",
                    cardColor: .gray.opacity(0.2),
                    borderColor: .gray.opacity(0.4),
                    badgeColor: .warningOrange,
                    isEnabled: Binding(
                        get: { isAdditionalEnabled },
                        set: { newValue in
                            isAdditionalEnabled = newValue
                            VisualLogger.shared.log("🔄 family_additional_enabled = \(newValue)", level: .info, category: "PARENTAL.UI")
                        }
                    ),
                    action: { showAdditionalModal = true }
                )
                .environmentObject(localizationManager)
                
                if AppStoreBuildPolicy.allowsSmartDNS {
                    FamilyParentalControlCard(
                        icon: "🚨",
                        aliveIcon: .parentalBypass,
                        title: localizationManager.localized("parental_bypass_protection"),
                        statusBadge: bypassAttemptsToday > 0
                            ? "🚨 \(bypassAttemptsToday)"
                            : (DNSProtectionManager.shared.runtimeState == .active
                                ? localizationManager.localized("parental_dns_secure")
                                : localizationManager.localized("parental_dns_off")),
                        statusText: localizationManager.localized(DNSProtectionManager.shared.runtimeState.localizationKey),
                        metric: "\(bypassDetectionActive)/3 \(localizationManager.localized("parental_detection_active"))",
                        cardColor: Color.warningOrange.opacity(0.2),
                        borderColor: Color.warningOrange.opacity(0.4),
                        badgeColor: bypassAttemptsToday > 0 ? .dangerRed : .successGreen,
                        isEnabled: Binding(
                            get: { isBypassProtectionEnabled },
                            set: { newValue in
                                if newValue {
                                    DNSProtectionManager.shared.enableProtection()
                                } else {
                                    DNSProtectionManager.shared.disableProtection()
                                }
                                isBypassProtectionEnabled = newValue
                                VisualLogger.shared.log("🔄 family_bypass_protection_enabled = \(newValue)", level: .info, category: "PARENTAL.UI")
                            }
                        ),
                        action: { showBypassProtectionModal = true }
                    )
                    .environmentObject(localizationManager)
                }
            }
            } // end else: full 7-card grid (S4)
            
            // Разделитель и заголовок для геймификации
            VStack(spacing: Spacing.s) {
                Divider()
                    .background(Color.secondaryGold.opacity(0.3))
                    .padding(.vertical, Spacing.m)
                
                if FamilyAccessPolicy.isCaregiver(members: familyMembers) {
                    Button(action: {
                        HapticFeedback.impact(.medium)
                        FamilyReferralAnalytics.track(.inviteTap, parameters: ["source": "family"])
                        showReferralScreen = true
                    }) {
                        HStack(spacing: Spacing.m) {
                            Text("🎁")
                                .font(.system(size: 36))
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                Text(localizationManager.localized("family_invite_cta_title"))
                                    .font(.bodyBold)
                                    .foregroundColor(.textPrimary)
                                Text(localizationManager.localized("family_invite_cta_subtitle"))
                                    .font(.caption)
                                    .foregroundColor(.textSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 14))
                                .foregroundColor(.textTertiary)
                        }
                        .padding(Spacing.m)
                        .aladdinProductCard(cornerRadius: CornerRadius.large)
                    }
                    .buttonStyle(PlainButtonStyle())
                    .padding(.bottom, Spacing.s)
                }

                HStack {
                    Text(localizationManager.localized("family_gamification"))
                        .font(.h3)
                        .foregroundColor(Color.secondaryGold)
                        .accessibilityAddTraits(.isHeader)
                    
                    Spacer()
                }
            }
            .padding(.top, Spacing.s)
            
            // Reward card (full width)
            // ✅ Fixed: card spans full width, text fits on a single line
            // ✅ Unified entry: always navigate to ChildRewardsScreen
            Button(action: {
                HapticFeedback.impact(.medium)
                logger.buttonTap("Open Game from Family", screen: "Family")
                navigationManager.navigateTo(.childRewards)
            }) {
                HStack(spacing: Spacing.m) {
                    // Large unicorn icon on the left
                    Text("🦄")
                        .font(.system(size: 40))
                    
                    // Localized child reward title expands to full width
                    Text(localizationManager.localized("family_child_reward"))
                        .font(.bodyBold)
                        .foregroundColor(Color.secondaryGold)
                        .lineLimit(1)
                        .minimumScaleFactor(0.9) // Немного уменьшаем шрифт если не влезает
                        .frame(maxWidth: .infinity, alignment: .leading) // Text takes maximum width
                    
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14))
                        .foregroundColor(.textTertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading) // Карточка на всю ширину
                .padding(Spacing.m)
                .background(Color.secondaryGold.opacity(0.18))
                .overlay(
                    RoundedRectangle(cornerRadius: CornerRadius.large)
                        .stroke(Color.secondaryGold.opacity(0.55), lineWidth: 2)
                )
                .clipShape(RoundedRectangle(cornerRadius: CornerRadius.large))
            }
            .buttonStyle(PlainButtonStyle())
            .cardShadow()
            .id("rewardsCard_\(currentUnicornBalance)") // Принудительное обновление при изменении баланса
        }
        .padding(Spacing.m)
        .aladdinProductCard(cornerRadius: CornerRadius.large)
        .overlay(
            RoundedRectangle(cornerRadius: CornerRadius.large)
                .stroke(Color.secondaryGold.opacity(0.3), lineWidth: 1)
        )
    }
}

// MARK: - Family Parental Control Card Component

struct FamilyParentalControlCard: View {
    let icon: String
    var aliveIcon: AliveIconID? = nil
    let title: String
    let statusBadge: String
    let statusText: String
    let metric: String
    let cardColor: Color
    let borderColor: Color
    let badgeColor: Color
    @Binding var isEnabled: Bool
    let action: () -> Void
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    var body: some View {
        VStack(spacing: 4) {
            Button(action: {
                HapticFeedback.impact(.medium)
                action()
            }) {
                VStack(spacing: 4) {
                // Badge в верхнем правом углу
                HStack {
                Spacer()
                    Text(statusBadge)
                        .font(.captionSmall)
                        .fontWeight(.bold)
                        .foregroundColor(badgeColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(badgeColor.opacity(0.2))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(badgeColor.opacity(0.5), lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .frame(height: 20)
                
                // Иконка (уменьшена) – Wave C AliveGlyph / Classic emoji
                Group {
                    if let aliveIcon {
                        AliveGlyph(id: aliveIcon, size: 28) {
                            Text(icon)
                                .font(.system(size: 28))
                        }
                    } else {
                        Text(icon)
                            .font(.system(size: 28))
                    }
                }
                .frame(height: 32)
                .accessibilityHidden(true)
                
                // Название (меньший шрифт, больше места)
                Text(title)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundColor(.textPrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .frame(minHeight: 32)
                    .fixedSize(horizontal: false, vertical: true)
                
                // Статус
                Text(statusText)
                    .font(.captionSmall)
                    .foregroundColor(.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .frame(height: 14)
                
                // Метрика
                Text(metric)
                    .font(.captionSmall)
                    .foregroundColor(.textTertiary)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .frame(height: 14)
                }
            }
            .buttonStyle(PlainButtonStyle())

            Spacer(minLength: 4)

            // Отдельная зона toggle, чтобы не конфликтовать с тапом по карточке
            HStack(spacing: 4) {
                Circle()
                    .fill(isEnabled ? Color.successGreen : Color.textTertiary)
                    .frame(width: 8, height: 8)

                Text(isEnabled ? localizationManager.localized("toggle_on") : localizationManager.localized("toggle_off"))
                    .font(.captionSmall)
                    .fontWeight(.bold)
                    .foregroundColor(isEnabled ? .successGreen : .textTertiary)
                    .frame(width: 24)

                Button(action: {
                    withAnimation(.easeInOut(duration: 0.3)) {
                        isEnabled.toggle()
                    }
                    HapticFeedback.impact(.medium)
                }) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(isEnabled ? Color.secondaryGold : Color.backgroundMedium)
                            .frame(width: 40, height: 24)

                        Circle()
                            .fill(Color.white)
                            .frame(width: 20, height: 20)
                            .shadow(color: Color.black.opacity(0.2), radius: 3, x: 0, y: 2)
                            .offset(x: isEnabled ? 8 : -8)
                    }
                }
                .buttonStyle(PlainButtonStyle())
            }
            .frame(height: 24)
        }
        .frame(minHeight: 190)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
        .background(cardColor)
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.medium))
        // Ободок только если включено (без захода на toggle)
        .overlay(
            RoundedRectangle(cornerRadius: CornerRadius.medium)
                .stroke(
                    isEnabled ? Color.secondaryGold.opacity(0.5) : Color.clear,
                    lineWidth: isEnabled ? 2 : 0
                )
        )
        .buttonStyle(PlainButtonStyle())
        .cardShadow()
    }
}

// MARK: - Content Block Item Component

struct FamilyContentBlockItem: View {
    let icon: String
    let title: String
    let description: String
    @Binding var isEnabled: Bool
    
    var body: some View {
        HStack(spacing: Spacing.m) {
            // Иконка
            Text(icon)
                .font(.system(size: 28))
                .frame(width: 40, height: 40)
            
            // Информация
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.bodyBold)
                    .foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
                
                Text(description)
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
            
            Spacer(minLength: 8)
            
            // Toggle без ободков - используем кастомный без padding
            Button(action: {
                withAnimation(.easeInOut(duration: 0.3)) {
                    isEnabled.toggle()
                }
                HapticFeedback.impact(.medium)
            }) {
                ZStack {
                    RoundedRectangle(cornerRadius: 15)
                        .fill(isEnabled ? Color.secondaryGold : Color.backgroundMedium)
                        .frame(width: 50, height: 30)
                    
                    Circle()
                        .fill(Color.white)
                        .frame(width: 26, height: 26)
                        .shadow(color: Color.black.opacity(0.2), radius: 4, x: 0, y: 2)
                        .offset(x: isEnabled ? 10 : -10)
                }
            }
            .buttonStyle(PlainButtonStyle())
        }
        .padding(Spacing.m)
        .background(Color.backgroundMedium.opacity(0.2))
        .cornerRadius(CornerRadius.medium)
        // Убрали белый ободок - теперь только фон
    }
}

// MARK: - Config Button Item Component

struct FamilyConfigButtonItem: View {
    let icon: String
    let title: String
    let description: String
    let buttonTitle: String
    let action: () -> Void
    
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .top, spacing: Spacing.m) {
                Text(icon)
                    .font(.system(size: 28))
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.bodyBold)
                        .foregroundColor(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(description)
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            Button(action: {
                HapticFeedback.impact(.medium)
                action()
            }) {
                Text(buttonTitle)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundColor(.secondaryGold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Spacing.xs)
                    .background(Color.secondaryGold.opacity(0.2))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.secondaryGold.opacity(0.5), lineWidth: 1)
                    )
                    .cornerRadius(8)
            }
        }
        .padding(Spacing.m)
        .background(Color.backgroundMedium.opacity(0.2))
        .cornerRadius(CornerRadius.medium)
    }
}

// MARK: - Badge Item Component

struct FamilyBadgeItem: View {
    let icon: String
    let title: String
    let description: String
    let badgeText: String
    let badgeColor: Color
    let action: () -> Void
    
    var body: some View {
        Button(action: {
            HapticFeedback.impact(.medium)
            action()
        }) {
            HStack(spacing: Spacing.m) {
                // Иконка
                Text(icon)
                    .font(.system(size: 28))
                    .frame(width: 40, height: 40)
                
                // Информация
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.bodyBold)
                        .foregroundColor(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    
                    Text(description)
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }
                
                Spacer(minLength: 8)
                
                // Badge
                Text(badgeText)
                    .font(.captionSmall)
                    .fontWeight(.bold)
                    .foregroundColor(badgeColor)
                    .padding(.horizontal, Spacing.s)
                    .padding(.vertical, 4)
                    .background(badgeColor.opacity(0.2))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(badgeColor.opacity(0.5), lineWidth: 1)
                    )
                    .cornerRadius(8)
            }
            .padding(Spacing.m)
            .background(Color.backgroundMedium.opacity(0.2))
            .cornerRadius(CornerRadius.medium)
        }
        .buttonStyle(PlainButtonStyle())
    }
}

// MARK: - Action Button Item Component

struct FamilyActionButtonItem: View {
    let icon: String
    let title: String
    let description: String
    let buttonTitle: String
    let action: () -> Void
    
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .top, spacing: Spacing.m) {
                Text(icon)
                    .font(.system(size: 28))
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.bodyBold)
                        .foregroundColor(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(description)
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            Button(action: {
                HapticFeedback.impact(.medium)
                action()
            }) {
                Text(buttonTitle)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundColor(.dangerRed)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Spacing.xs)
                    .background(Color.dangerRed.opacity(0.2))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.dangerRed.opacity(0.5), lineWidth: 1)
                    )
                    .cornerRadius(8)
            }
        }
        .padding(Spacing.m)
        .background(Color.backgroundMedium.opacity(0.2))
        .cornerRadius(CornerRadius.medium)
    }
}

struct FamilyTimeControlModal: View {
    @Binding var isPresented: Bool
    @Binding var isEnabled: Bool
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    // Состояния для детальных модалов настроек
    @State private var showScreenTimeSettings = false
    @State private var showScheduleSettings = false
    @State private var showSleepTimeSettings = false
    @State private var showAppLimitsSettings = false
    @State private var showChildScreenTimeSetup = false
    
    // Настройки времени с сохранением в UserDefaults (storage keys may be English; UI always localizes)
    @AppStorage("parental_screen_time_limit") private var screenTimeLimit: String = "3h/day"
    @AppStorage("parental_screen_time_remaining") private var screenTimeRemaining: String = ""
    @AppStorage("parental_schedule_weekdays") private var scheduleWeekdays: String = "15:00-18:00"
    @AppStorage("parental_schedule_weekends") private var scheduleWeekends: String = "10:00-20:00"
    @AppStorage("parental_bedtime_start") private var bedtimeStart: String = "22:00"
    @AppStorage("parental_bedtime_end") private var bedtimeEnd: String = "07:00"
    @AppStorage("parental_instagram_limit") private var instagramLimit: String = "30 min"
    @AppStorage("parental_tiktok_limit") private var tiktokLimit: String = "20 min"
    
    // Статистика – только если есть реальные данные в UserDefaults (без mock fallback)
    @State private var hasRealTimeStats = false
    @State private var totalTimeUsedLabel = ""
    @State private var totalTimeLimitLabel = ""
    /// Per-app rows: Instagram, TikTok, WhatsApp, Telegram, YouTube, VK, OK, Discord, Games…
    @State private var appStatRows: [(name: String, used: String, limit: String)] = []
    
    private var screenTimeDescription: String {
        let limit = ParentalScreenTimeFormat.display(stored: screenTimeLimit, localization: localizationManager)
        let remainingRaw = screenTimeRemaining.trimmingCharacters(in: .whitespacesAndNewlines)
        if remainingRaw.isEmpty {
            return "\(localizationManager.localized("family_screen_time_now")) \(limit)"
        }
        let remaining = ParentalScreenTimeFormat.displayDuration(stored: remainingRaw, localization: localizationManager)
        return "\(localizationManager.localized("family_screen_time_now")) \(limit) (\(localizationManager.localized("family_screen_time_remaining")) \(remaining))"
    }
    
    private var appLimitsDescription: String {
        let records = ScreenTimeAppLimitsBridge.loadRecords()
        let parts = records.prefix(4).map { rec in
            let lim = ParentalScreenTimeFormat.formatMinutes(rec.limitMinutes, localization: localizationManager)
            return "\(rec.displayName) \(lim)"
        }
        if records.count > 4 {
            return parts.joined(separator: ", ") + "…"
        }
        if parts.isEmpty {
            let ig = ParentalScreenTimeFormat.displayDuration(stored: instagramLimit, localization: localizationManager)
            let tt = ParentalScreenTimeFormat.displayDuration(stored: tiktokLimit, localization: localizationManager)
            return "\(localizationManager.localized("family_instagram")) \(ig), \(localizationManager.localized("family_tiktok")) \(tt)"
        }
        return parts.joined(separator: ", ")
    }
    
    var body: some View {
        FamilyModalBaseView(
            title: "⏱️ \(localizationManager.localized("family_time_management"))",
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.m) {
                // 1. Экранное время
                FamilyConfigButtonItem(
                    icon: "📱",
                    title: localizationManager.localized("family_screen_time"),
                    description: screenTimeDescription,
                    buttonTitle: localizationManager.localized("family_configure"),
                    action: { showScreenTimeSettings = true }
                )
                
                // 2. Расписание доступа
                FamilyConfigButtonItem(
                    icon: "📅",
                    title: localizationManager.localized("family_schedule_access"),
                    description: "\(localizationManager.localized("family_weekdays_short")) \(scheduleWeekdays), \(localizationManager.localized("family_weekends_short")) \(scheduleWeekends)",
                    buttonTitle: localizationManager.localized("family_configure"),
                    action: { showScheduleSettings = true }
                )
                
                // 3. Время сна
                FamilyConfigButtonItem(
                    icon: "🌙",
                    title: localizationManager.localized("family_bedtime"),
                    description: "\(localizationManager.localized("family_bedtime_block")) \(bedtimeStart) - \(bedtimeEnd)",
                    buttonTitle: localizationManager.localized("family_configure"),
                    action: { showSleepTimeSettings = true }
                )
                
                // 4. Лимиты по приложениям
                FamilyConfigButtonItem(
                    icon: "⏰",
                    title: localizationManager.localized("family_app_limits"),
                    description: appLimitsDescription,
                    buttonTitle: localizationManager.localized("family_configure"),
                    action: { showAppLimitsSettings = true }
                )
                
                Divider()
                    .background(Color.white.opacity(0.2))
                    .padding(.vertical, Spacing.s)
                
                // Статистика (реальные данные или честный empty)
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text(localizationManager.localized("family_statistics_today"))
                        .font(.bodyBold)
                        .foregroundColor(.secondaryGold)
                    
                    if hasRealTimeStats {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(localizationManager.localized("family_total_time"))
                                    .font(.caption)
                                    .foregroundColor(.textSecondary)
                                Spacer()
                                Text("\(totalTimeUsedLabel) / \(totalTimeLimitLabel)")
                                    .font(.bodyBold)
                                    .foregroundColor(.textPrimary)
                            }
                            ForEach(Array(appStatRows.enumerated()), id: \.offset) { _, row in
                                HStack {
                                    Text(localizedAppLabel(row.name))
                                        .font(.caption)
                                        .foregroundColor(.textSecondary)
                                    Spacer()
                                    Text("\(row.used) / \(row.limit)")
                                        .font(.bodyBold)
                                        .foregroundColor(.textPrimary)
                                }
                            }
                        }
                    } else {
                        Text(localizationManager.localized("family_statistics_today_empty"))
                            .font(.caption)
                            .foregroundColor(.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button {
                            showChildScreenTimeSetup = true
                        } label: {
                            Text(localizationManager.localized("screen_time_parent_open_on_child"))
                                .font(.caption)
                                .foregroundColor(.secondaryGold)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(.top, 4)
                    }
                }
                .padding(Spacing.m)
                .background(Color.backgroundMedium.opacity(0.3))
                .cornerRadius(CornerRadius.medium)
            }
        }
        // Детальные модалы настроек
        .sheet(isPresented: $showChildScreenTimeSetup) {
            ChildScreenTimeSetupView()
                .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showScreenTimeSettings) {
            ScreenTimeSettingsModal(isPresented: $showScreenTimeSettings)
                .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showScheduleSettings) {
            ScheduleSettingsModal(isPresented: $showScheduleSettings)
                .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showSleepTimeSettings) {
            SleepTimeSettingsModal(isPresented: $showSleepTimeSettings)
                .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showAppLimitsSettings) {
            AppLimitsSettingsModal(isPresented: $showAppLimitsSettings)
                .environmentObject(localizationManager)
        }
        .onAppear {
            // Загружаем статистику при открытии модала
            loadTimeStatistics()
        }
        .withVisualLogger()
    }
    
    /// Usage stats: DeviceActivity / store / server – all tracked apps; never invent mock minutes.
    private func loadTimeStatistics() {
        Task {
            let fromDevice = await ParentalControlManager.shared.fetchRealScreenTimeStats()
            await MainActor.run {
                applyTimeStatistics(deviceRows: fromDevice)
            }
        }
    }

    private func localizedAppLabel(_ name: String) -> String {
        switch name.lowercased() {
        case "instagram": return localizationManager.localized("family_instagram")
        case "tiktok": return localizationManager.localized("family_tiktok")
        case "whatsapp": return localizationManager.localized("family_whatsapp")
        case "telegram": return localizationManager.localized("family_telegram")
        case "youtube": return localizationManager.localized("family_youtube")
        case "vk": return localizationManager.localized("family_vk")
        case "odnoklassniki": return localizationManager.localized("family_odnoklassniki")
        case "discord": return localizationManager.localized("family_discord")
        case "games": return localizationManager.localized("family_games")
        default: return name
        }
    }

    private func applyTimeStatistics(deviceRows: [AppUsageStatistics]) {
        let loc = localizationManager
        let records = ScreenTimeAppLimitsBridge.loadRecords()
        let tracked = records.isEmpty ? ScreenTimeUsageStore.trackedAppNames : records.map(\.displayName)

        if !deviceRows.isEmpty {
            let totalSeconds = deviceRows.reduce(0.0) { $0 + $1.timeSpent }
            let totalMin = Int(totalSeconds / 60)
            totalTimeUsedLabel = ParentalScreenTimeFormat.formatMinutes(totalMin, localization: loc)
            totalTimeLimitLabel = ParentalScreenTimeFormat.display(stored: screenTimeLimit, localization: loc)
            let apps: [ScreenTimeUsageStore.AppMinute] = deviceRows.map {
                ScreenTimeUsageStore.AppMinute(
                    tokenHash: $0.appName.lowercased(),
                    displayName: $0.appName,
                    seconds: Int($0.timeSpent),
                    limitSeconds: nil
                )
            }
            appStatRows = tracked.map { name in
                let usedMin = ScreenTimeUsageStore.matchSeconds(in: apps, forDisplayName: name) / 60
                let limitMin = records.first { $0.displayName.lowercased() == name.lowercased() }?.limitMinutes
                    ?? (name.lowercased() == "tiktok" ? 20 : 30)
                return (
                    name: name,
                    used: ParentalScreenTimeFormat.formatMinutes(usedMin, localization: loc),
                    limit: ParentalScreenTimeFormat.formatMinutes(limitMin, localization: loc)
                )
            }
            hasRealTimeStats = true
            let payload = ScreenTimeUsageStore.buildParentalTimeStatsPayload(
                source: "device_activity",
                totalSeconds: Int(totalSeconds),
                apps: apps
            )
            ScreenTimeUsageStore.applyServerPayload(payload)
            return
        }

        guard let stats = ScreenTimeUsageStore.loadParentalTimeStats(),
              let used = stats["totalTimeUsed"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !used.isEmpty,
              stats["source"] == "device_activity" || stats["source"] == "server" else {
            hasRealTimeStats = false
            appStatRows = []
            return
        }
        totalTimeUsedLabel = ParentalScreenTimeFormat.displayDuration(stored: used, localization: loc)
        totalTimeLimitLabel = ParentalScreenTimeFormat.displayDuration(
            stored: stats["totalTimeLimit"] ?? screenTimeLimit,
            localization: loc
        )
        let csv = stats["trackedAppsCSV"]?.split(separator: ",").map(String.init) ?? tracked
        appStatRows = csv.map { name in
            let usedKey = ScreenTimeUsageStore.statsKeyUsed(name)
            let limitKey = ScreenTimeUsageStore.statsKeyLimit(name)
            let usedStored = stats[usedKey]
                ?? (name.lowercased() == "instagram" ? stats["instagramUsed"] : nil)
                ?? (name.lowercased() == "tiktok" ? stats["tiktokUsed"] : nil)
                ?? "0 min"
            let limitStored = stats[limitKey]
                ?? (name.lowercased() == "instagram" ? stats["instagramLimitStat"] : nil)
                ?? (name.lowercased() == "tiktok" ? stats["tiktokLimitStat"] : nil)
                ?? "30 min"
            return (
                name: name,
                used: ParentalScreenTimeFormat.displayDuration(stored: usedStored, localization: loc),
                limit: ParentalScreenTimeFormat.displayDuration(stored: limitStored, localization: loc)
            )
        }
        hasRealTimeStats = true
    }
}

/// Compact time picker on a light capsule so HH:mm stays readable on dark family modals.
private struct FamilyHighContrastTimePicker: View {
    @Binding var selection: Date
    
    var body: some View {
        DatePicker("", selection: $selection, displayedComponents: .hourAndMinute)
            .datePickerStyle(.compact)
            .labelsHidden()
            .tint(Color.secondaryGold)
            .colorScheme(.light)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: CornerRadius.medium)
                    .fill(Color.white.opacity(0.94))
            )
            .accessibilityLabel(Text(selection, style: .time))
    }
}

private enum FamilyDefaultClock {
    static func timeInterval(hour: Int, minute: Int) -> Double {
        let date = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
        return date.timeIntervalSince1970
    }

    static func hhmm(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    /// Persist summary strings read by FamilyTimeControlModal / FamilyDayStrip.
    static func persistScheduleSummary(
        weekdayStart: Date,
        weekdayEnd: Date,
        weekendStart: Date,
        weekendEnd: Date
    ) {
        let defaults = UserDefaults.standard
        defaults.set("\(hhmm(weekdayStart))-\(hhmm(weekdayEnd))", forKey: "parental_schedule_weekdays")
        defaults.set("\(hhmm(weekendStart))-\(hhmm(weekendEnd))", forKey: "parental_schedule_weekends")
    }

    static func persistBedtimeSummary(start: Date, end: Date) {
        let defaults = UserDefaults.standard
        defaults.set(hhmm(start), forKey: "parental_bedtime_start")
        defaults.set(hhmm(end), forKey: "parental_bedtime_end")
    }

    static func persistScreenTimeLimitMinutes(_ minutes: Double) {
        let hours = max(1, Int((minutes / 60.0).rounded()))
        UserDefaults.standard.set(
            ParentalScreenTimeFormat.storageValue(hours: hours),
            forKey: "parental_screen_time_limit"
        )
        // Usage unknown until DeviceActivity report – do not invent remaining.
        UserDefaults.standard.set("", forKey: "parental_screen_time_remaining")
    }

    static func persistAppLimitSummary(app: String, limitMinutes: Double) {
        let blob = "\(Int(limitMinutes)) min"
        switch app.lowercased() {
        case "instagram":
            UserDefaults.standard.set(blob, forKey: "parental_instagram_limit")
        case "tiktok":
            UserDefaults.standard.set(blob, forKey: "parental_tiktok_limit")
        default:
            break
        }
    }
}

// MARK: - Local network layers (Smart DNS / Safari CB on parent device, int-12 / int-13)

private struct FamilyNetworkLayersLocalStatusBlock: View {
    @ObservedObject private var dnsManager = DNSProtectionManager.shared
    @ObservedObject private var contentBlockerManager = ContentBlockerManager.shared
    @EnvironmentObject private var localizationManager: LocalizationManager

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(localizationManager.localized("family_modal_network_layers_title"))
                .font(.bodyBold)
                .foregroundColor(.secondaryGold)

            Text(localizationManager.localized("family_modal_network_layers_scope"))
                .font(.caption)
                .foregroundColor(.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Text(localizationManager.localized("main_family_safari_cb_status", safariShortLabel))
                .font(.caption)
                .foregroundColor(.textPrimary)
                .accessibilityIdentifier("browse_safari_blocker_status")

            if !contentBlockerManager.isEnabled {
                Text(localizationManager.localized("browse_safari_how_to_enable"))
                    .font(.caption)
                    .foregroundColor(.secondaryGold)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("browse_safari_how_to_enable")
            }
        }
        .padding(Spacing.m)
        .background(Color.backgroundMedium.opacity(0.3))
        .cornerRadius(CornerRadius.medium)
        .onAppear {
            if AppStoreBuildPolicy.allowsSmartDNS {
                dnsManager.loadStatus()
            }
            Task {
                await contentBlockerManager.checkBlockingStatus()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name.networkLayerIndicatorsRefresh)) { _ in
            if AppStoreBuildPolicy.allowsSmartDNS {
                dnsManager.loadStatus()
            }
            Task {
                await contentBlockerManager.checkBlockingStatus()
            }
        }
    }

    private var dnsShortLabel: String {
        dnsManager.isEnabled
            ? localizationManager.localized("main_toggle_short_on")
            : localizationManager.localized("main_toggle_short_off")
    }

    private var safariShortLabel: String {
        contentBlockerManager.isEnabled
            ? localizationManager.localized("main_toggle_short_on")
            : localizationManager.localized("main_toggle_short_off")
    }
}

struct FamilyMonitoringModal: View {
    @Binding var isPresented: Bool
    @Binding var isEnabled: Bool
    @EnvironmentObject private var localizationManager: LocalizationManager
    @EnvironmentObject private var navigationManager: NavigationManager
    
    @AppStorage("parental_selected_child_id") private var selectedChildId: String = ""
    @AppStorage("parental_selected_child") private var legacySelectedChild: String = ""
    
    // Состояния для toggle-элементов с сохранением в UserDefaults
    @AppStorage("parental_messages_monitoring") private var isMessagesMonitoringEnabled: Bool = false
    @AppStorage("parental_screenshots_enabled") private var isScreenshotsEnabled: Bool = false
    
    // Состояния для детальных модалов просмотра
    @State private var showBrowserHistory = false
    @State private var showAppHistory = false
    @State private var showContacts = false
    
    @State private var browserSitesCount: Int = 0
    @State private var appsUsedCount: Int = 0
    @State private var contactsCount: Int = 0
    
    @State private var topSite: String = "–"
    @State private var topSiteVisits: Int = 0
    @State private var topApp: String = "–"
    @State private var topAppTime: String = "–"
    @State private var activeContacts: Int = 0
    
    @State private var isLoadingMonitoringDetail = false
    @State private var parentalMonitoringSyncTask: Task<Void, Never>?
    @State private var isApplyingParentalMonitoringSettings = false
    
    private var effectiveChildId: String {
        if !selectedChildId.isEmpty { return selectedChildId }
        return legacySelectedChild
    }
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("family_monitoring_modal_title"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.m) {
                // 1. История браузера - Badge Item (кликабельный)
                FamilyBadgeItem(
                    icon: "🌐",
                    title: localizationManager.localized("family_browser_history"),
                    description: "\(browserSitesCount) \(localizationManager.localized("family_sites")) \(localizationManager.localized("family_per_week"))",
                    badgeText: localizationManager.localized("family_active_badge"),
                    badgeColor: .successGreen,
                    action: { showBrowserHistory = true }
                )
                
                // 2. История приложений - Badge Item (кликабельный)
                FamilyBadgeItem(
                    icon: "📲",
                    title: localizationManager.localized("family_app_history"),
                    description: "\(appsUsedCount) \(localizationManager.localized("family_apps")) \(localizationManager.localized("family_used"))",
                    badgeText: localizationManager.localized("family_active_badge"),
                    badgeColor: .successGreen,
                    action: { showAppHistory = true }
                )
                
                // 3. Мониторинг сообщений - Toggle Item
                FamilyContentBlockItem(
                    icon: "💬",
                    title: localizationManager.localized("family_message_monitoring"),
                    description: localizationManager.localized("family_message_monitoring_desc"),
                    isEnabled: $isMessagesMonitoringEnabled
                )
                
                // 4. Просмотр контактов - Badge Item (кликабельный)
                FamilyBadgeItem(
                    icon: "👥",
                    title: localizationManager.localized("family_contacts_view"),
                    description: localizationManager.localized("family_contacts_desc"),
                    badgeText: localizationManager.localized("family_active_badge"),
                    badgeColor: .successGreen,
                    action: { showContacts = true }
                )
                
                // 5. Скриншоты экрана - Toggle Item
                FamilyContentBlockItem(
                    icon: "📸",
                    title: localizationManager.localized("family_screenshots"),
                    description: localizationManager.localized("family_screenshots_desc"),
                    isEnabled: $isScreenshotsEnabled
                )

                FamilyNetworkLayersLocalStatusBlock()
                    .environmentObject(localizationManager)

                Divider()
                    .background(Color.white.opacity(0.2))
                    .padding(.vertical, Spacing.s)

                FamilyChildThreatCoverageView()
                    .environmentObject(localizationManager)
                    .environmentObject(navigationManager)
                
                Divider()
                    .background(Color.white.opacity(0.2))
                    .padding(.vertical, Spacing.s)
                
                // Статистика
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text(localizationManager.localized("family_statistics_week_detailed"))
                        .font(.bodyBold)
                        .foregroundColor(.secondaryGold)
                    
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(localizationManager.localized("family_top_site"))
                                .font(.caption)
                                .foregroundColor(.textSecondary)
                            Spacer()
                            Text("\(topSite) (\(topSiteVisits) \(localizationManager.localized("family_visits")))")
                                .font(.bodyBold)
                                .foregroundColor(.textPrimary)
                        }
                        
                        HStack {
                            Text(localizationManager.localized("family_top_app"))
                                .font(.caption)
                                .foregroundColor(.textSecondary)
                            Spacer()
                            Text("\(topApp) (\(topAppTime))")
                                .font(.bodyBold)
                                .foregroundColor(.textPrimary)
                        }
                        
                        HStack {
                            Text(localizationManager.localized("family_contacts"))
                                .font(.caption)
                                .foregroundColor(.textSecondary)
                            Spacer()
                            Text("\(activeContacts) \(localizationManager.localized("family_active"))")
                                .font(.bodyBold)
                                .foregroundColor(.textPrimary)
                        }
                    }
                }
                .padding(Spacing.m)
                .background(Color.backgroundMedium.opacity(0.3))
                .cornerRadius(CornerRadius.medium)
            }
        }
        // Детальные модалы просмотра (создадим полноценные ниже)
        .sheet(isPresented: $showBrowserHistory) {
            BrowserHistoryDetailModal(
                isPresented: $showBrowserHistory,
                childId: effectiveChildId.isEmpty ? nil : effectiveChildId
            )
            .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showAppHistory) {
            AppHistoryDetailModal(
                isPresented: $showAppHistory,
                childId: effectiveChildId.isEmpty ? nil : effectiveChildId
            )
            .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showContacts) {
            ContactsDetailModal(
                isPresented: $showContacts,
                childId: effectiveChildId.isEmpty ? nil : effectiveChildId
            )
            .environmentObject(localizationManager)
        }
        .onAppear {
            refreshMonitoringSummaryFromServer()
            loadParentalMonitoringTogglesFromServerForModal()
        }
        .onChange(of: selectedChildId) { _ in
            refreshMonitoringSummaryFromServer()
            loadParentalMonitoringTogglesFromServerForModal()
        }
        .onChange(of: isMessagesMonitoringEnabled) { _ in
            scheduleParentalMonitoringSyncFromFamilyModal()
        }
        .onChange(of: isScreenshotsEnabled) { _ in
            scheduleParentalMonitoringSyncFromFamilyModal()
        }
        // UI-логи parental toggles централизованы в AdvancedProtectionSettingsScreen,
        // чтобы не дублировать одинаковые записи в mini-log.
        .withVisualLogger()
    }

    private func loadParentalMonitoringTogglesFromServerForModal() {
        Task { @MainActor in
            isApplyingParentalMonitoringSettings = true
            let flags = await ComponentConfigurationService.shared.loadParentalMonitoringTogglesFromServer()
            if let m = flags.messages { isMessagesMonitoringEnabled = m }
            if let s = flags.screenshots { isScreenshotsEnabled = s }
            isApplyingParentalMonitoringSettings = false
        }
    }

    private func scheduleParentalMonitoringSyncFromFamilyModal() {
        guard !isApplyingParentalMonitoringSettings else { return }
        parentalMonitoringSyncTask?.cancel()
        parentalMonitoringSyncTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            await syncParentalMonitoringTogglesToServerFromFamilyModal()
        }
    }

    @MainActor
    private func syncParentalMonitoringTogglesToServerFromFamilyModal() async {
        do {
            try await ComponentConfigurationService.shared.saveParentalMonitoringTogglesToServer(
                messagesEnabled: isMessagesMonitoringEnabled,
                screenshotsEnabled: isScreenshotsEnabled
            )
        } catch {
            // Ошибка уже в логах компонента; модалка не блокирует UX.
        }
    }
    
    private func refreshMonitoringSummaryFromServer() {
        guard !isLoadingMonitoringDetail else { return }
        isLoadingMonitoringDetail = true
        let cid = effectiveChildId.isEmpty ? nil : effectiveChildId
        ParentalControlManager.shared.getMonitoringDetail(childId: cid) { result in
            DispatchQueue.main.async {
                isLoadingMonitoringDetail = false
                switch result {
                case .success(let detail):
                    let s = detail.summary
                    browserSitesCount = s.browserSitesWeek
                    appsUsedCount = s.appsUsedWeek
                    contactsCount = s.contactsActive
                    activeContacts = s.contactsActive
                    if let first = detail.topSites.first {
                        topSite = first.site
                        topSiteVisits = first.visits
                    } else {
                        topSite = "–"
                        topSiteVisits = 0
                    }
                    if let app = detail.topApps.first {
                        topApp = app.name
                        topAppTime = formatMonitoringUsageMinutes(app.usageMinutes)
                    } else {
                        topApp = "–"
                        topAppTime = "–"
                    }
                case .failure:
                    break
                }
            }
        }
    }
    
    private func formatMonitoringUsageMinutes(_ minutes: Int) -> String {
        let h = minutes / 60
        let m = minutes % 60
        let hourUnit = localizationManager.localized("analytics_hour")
        let minuteUnit = localizationManager.localized("analytics_min")
        if h == 0 { return "\(m) \(minuteUnit)" }
        if m == 0 { return "\(h) \(hourUnit)" }
        return "\(h) \(hourUnit) \(m) \(minuteUnit)"
    }
}

struct FamilyLocationModal: View {
    @Binding var isPresented: Bool
    @Binding var isEnabled: Bool
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    // ✅ ИНТЕГРАЦИЯ LocationManager
    @StateObject private var locationManager = LocationManager.shared
    
    // API сервис для загрузки данных
    private let apiService = APIService.shared
    
    // Состояния для toggle-элементов с сохранением в UserDefaults
    @AppStorage("parental_location_enabled") private var isLocationEnabledState: Bool = true
    @AppStorage("parental_sos_enabled") private var isSOSEnabled: Bool = true
    
    // Состояния для детальных модалов
    @State private var showGeofencesSettings = false
    @State private var showLocationHistory = false
    
    // Данные (загружаются из API и UserDefaults)
    @State private var locationStatus: String = ""
    @State private var locationLastUpdate: String = ""
    @State private var geofencesCount: Int = 2
    @State private var geofencesList: String = ""
    @State private var isLoadingLocationData: Bool = false
    @State private var locationPermissionBlocked = false
    @State private var showLocationPermissionAlert = false
    
    // Статистика событий сегодня (загружается из UserDefaults)
    @State private var todayEvents: [LocationEvent] = []
    
    // Ключ для статистики геолокации
    private let statsKey = "parental_location_stats"
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("family_location"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.m) {
                // 1. Местоположение - Toggle Item
                FamilyContentBlockItem(
                    icon: "📍",
                    title: localizationManager.localized("family_location"),
                    description: locationPermissionBlocked
                        ? localizationManager.localized("family_location_permission_denied")
                        : "\(locationStatus) • \(locationLastUpdate)",
                    isEnabled: $isLocationEnabledState
                )

                if locationPermissionBlocked {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Text(localizationManager.localized("family_location_open_settings"))
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondaryGold)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                
                // 2. Геозоны - Config Button Item
                FamilyConfigButtonItem(
                    icon: "🗺️",
                    title: localizationManager.localized("family_geofences"),
                    description: "\(geofencesCount) \(localizationManager.localized("family_active_colon")) \(geofencesList)",
                    buttonTitle: localizationManager.localized("family_configure"),
                    action: { showGeofencesSettings = true }
                )
                
                // 3. История перемещений - Config Button Item
                FamilyConfigButtonItem(
                    icon: "📜",
                    title: localizationManager.localized("family_movement_history"),
                    description: localizationManager.localized("family_movement_desc"),
                    buttonTitle: localizationManager.localized("family_view"),
                    action: { showLocationHistory = true }
                )
                
                // 4. Кнопка SOS - Toggle Item
                FamilyContentBlockItem(
                    icon: "🆘",
                    title: localizationManager.localized("family_sos_button"),
                    description: localizationManager.localized("family_sos_desc"),
                    isEnabled: $isSOSEnabled
                )

                // Точность геозоны – аккуратно ниже кнопки SOS
                Text("\(localizationManager.localized("parental_location_accuracy_50m"))"
                     + (locationLastUpdate.isEmpty ? "" : " • \(locationLastUpdate)"))
                    .font(.captionSmall)
                    .foregroundColor(.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Spacing.s)
                
                Divider()
                    .background(Color.white.opacity(0.2))
                    .padding(.vertical, Spacing.s)
                
                // Статистика
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text(localizationManager.localized("family_statistics_today_detailed"))
                        .font(.bodyBold)
                        .foregroundColor(.secondaryGold)

                    if todayEvents.isEmpty {
                        Text(localizationManager.localized("location_events_empty_live"))
                            .font(.caption)
                            .foregroundColor(.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        ForEach(todayEvents) { event in
                            HStack {
                                Text("• \(event.time) - \(event.action)")
                                    .font(.caption)
                                    .foregroundColor(.textSecondary)
                                Spacer()
                                Text(event.status.icon)
                                    .font(.caption)
                            }
                        }
                    }
                }
                .padding(Spacing.m)
                .background(Color.backgroundMedium.opacity(0.3))
                .cornerRadius(CornerRadius.medium)
            }
        }
        .sheet(isPresented: $showGeofencesSettings) {
            GeofencesSettingsModal(isPresented: $showGeofencesSettings)
                .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showLocationHistory) {
            LocationHistoryDetailModal(isPresented: $showLocationHistory)
                .environmentObject(localizationManager)
        }
        .id("location_modal_lang_\(localizationManager.currentLanguage.rawValue)")
        .onAppear {
            refreshLocationPermissionUX()
            setupLocationServices()
            loadLocationStatistics()
        }
        .onReceive(NotificationCenter.default.publisher(for: .geofenceDayEventsDidChange)) { _ in
            todayEvents = GeofenceEventStore.asLocationEvents()
        }
        .onChange(of: locationManager.authorizationStatus) { _ in
            refreshLocationPermissionUX()
        }
        .onChange(of: isLocationEnabledState) { newValue in
            VisualLogger.shared.log(
                "🔄 family_location_enabled = \(newValue)",
                level: .info,
                category: "PARENTAL.UI"
            )
            print("✅ Geolocation: \(newValue ? "ON" : "OFF")")
            if newValue {
                // ✅ ИНТЕГРАЦИЯ: Запуск мониторинга при включении
                setupLocationServices()
            } else {
                // ✅ ИНТЕГРАЦИЯ: Остановка мониторинга при выключении
                locationManager.stopSignificantLocationChanges()
            }
        }
        .onChange(of: isSOSEnabled) { newValue in
            VisualLogger.shared.log(
                "🔄 family_sos_enabled = \(newValue)",
                level: .info,
                category: "PARENTAL.UI"
            )
            print("✅ SOS button: \(newValue ? "ON" : "OFF")")
        }
        .withVisualLogger()
        .alert(
            localizationManager.localized("family_location_permission_alert_title"),
            isPresented: $showLocationPermissionAlert
        ) {
            Button(localizationManager.localized("family_location_open_settings")) {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button(localizationManager.localized("common_cancel"), role: .cancel) {}
        } message: {
            Text(localizationManager.localized("family_location_permission_alert_body"))
        }
    }

    private func refreshLocationPermissionUX() {
        switch locationManager.authorizationStatus {
        case .denied, .restricted:
            locationPermissionBlocked = true
            locationStatus = localizationManager.localized("family_location_permission_denied")
            locationLastUpdate = localizationManager.localized("family_location_open_settings_hint")
        case .notDetermined:
            locationPermissionBlocked = false
        default:
            locationPermissionBlocked = false
        }
    }
    
    // ✅ ИНТЕГРАЦИЯ: Настройка LocationManager
    private func setupLocationServices() {
        print("📍 FamilyLocationModal: Настройка LocationManager...")
        refreshLocationPermissionUX()

        switch locationManager.authorizationStatus {
        case .denied, .restricted:
            showLocationPermissionAlert = true
            return
        case .notDetermined:
            locationManager.requestAuthorization(always: false)
            return
        default:
            break
        }
        
        // WAVE3 L12 – Always только из экрана мест (consent / CTA), не при открытии Location modal.
        
        // Запуск Significant-Change Location Service
        if isLocationEnabledState && locationManager.hasRequiredAuthorization(forBackground: true) {
            locationManager.startSignificantLocationChanges()
            print("✅ FamilyLocationModal: Significant-Change запущен")
        }
        
        // Загрузка и мониторинг геозон
        loadAndMonitorGeofences()
    }
    
    // ✅ ИНТЕГРАЦИЯ: Загрузка и мониторинг геозон
    private func loadAndMonitorGeofences() {
        Task { @MainActor in
            await GeofenceMonitoringBootstrap.reloadIfNeeded(
                locationManager: locationManager,
                requestAlwaysUpgrade: false
            )
            print("✅ FamilyLocationModal: bootstrap monitoring done")
        }
    }
    
    // Загрузка статистики геолокации из UserDefaults и API
    private func loadLocationStatistics() {
        print("🔍 FamilyLocationModal: Загрузка статистики геолокации...")

        locationStatus = localizationManager.localized("family_location_waiting_gps")
        locationLastUpdate = "–"
        refreshGeofencesSummaryFromStore()

        // Живой GPS + город (reverse geocode) + «рядом с Домом» при совпадении зоны
        Task {
            refreshLocationPermissionUX()
            guard !locationPermissionBlocked else { return }
            do {
                let currentLocation = try await locationManager.getCurrentLocation()
                let lat = currentLocation.coordinate.latitude
                let lon = currentLocation.coordinate.longitude
                print("✅ FamilyLocationModal: Текущее местоположение: \(lat), \(lon)")

                let city = await GeofenceGeocodingService.shared.reverseGeocodeLocality(for: currentLocation)
                let nearName = GeofenceGeocodingService.shared.nearestConfiguredPlaceName(to: currentLocation)

                var parts: [String] = [String(format: "📍 %.4f, %.4f", lat, lon)]
                if let city, !city.isEmpty {
                    parts.append(city)
                }
                if let nearName, !nearName.isEmpty {
                    parts.append(
                        String(format: localizationManager.localized("family_location_near_fmt"), nearName)
                    )
                }
                let line = parts.joined(separator: " · ")

                await MainActor.run {
                    self.locationStatus = line
                    self.locationLastUpdate = String(
                        format: localizationManager.localized("family_min_ago_format"),
                        0
                    )
                    var stats = UserDefaults.standard.dictionary(forKey: self.statsKey) ?? [:]
                    stats["locationStatus"] = line
                    stats["locationLastUpdate"] = self.locationLastUpdate
                    UserDefaults.standard.set(stats, forKey: self.statsKey)
                }
            } catch let error as LocationManagerError {
                await MainActor.run {
                    // ProdQA S21: keep last good coords/city if we already had them – never say «unavailable» over a known fix.
                    if !self.applyCachedLocationStatusIfAny() {
                        self.locationStatus = error.localizedDescription
                        self.locationLastUpdate = localizationManager.localized("family_location_unavailable_hint")
                    }
                    if case .authorizationDenied = error {
                        self.locationPermissionBlocked = true
                        self.showLocationPermissionAlert = true
                    }
                }
                print("⚠️ FamilyLocationModal: \(error.localizedDescription)")
            } catch let error as CLError {
                await MainActor.run {
                    if !self.applyCachedLocationStatusIfAny() {
                        self.locationStatus = localizationManager.localized("family_location_unavailable_hint")
                        self.locationLastUpdate = error.code == .locationUnknown
                            ? localizationManager.localized("family_location_signal_weak_hint")
                            : error.localizedDescription
                    }
                }
                print("⚠️ FamilyLocationModal: CLError \(error.code.rawValue): \(error.localizedDescription)")
            } catch {
                await MainActor.run {
                    if !self.applyCachedLocationStatusIfAny() {
                        self.locationStatus = localizationManager.localized("family_location_unavailable_hint")
                        self.locationLastUpdate = error.localizedDescription
                    }
                }
                print("⚠️ FamilyLocationModal: Ошибка получения местоположения: \(error.localizedDescription)")
            }
        }

        loadLocationDataFromAPI()
        todayEvents = GeofenceEventStore.asLocationEvents()
    }

    /// Returns true if a previous good GPS/city line was restored (S21).
    @discardableResult
    private func applyCachedLocationStatusIfAny() -> Bool {
        let stats = UserDefaults.standard.dictionary(forKey: statsKey) ?? [:]
        guard let cached = stats["locationStatus"] as? String else { return false }
        let trimmed = cached.trimmingCharacters(in: .whitespacesAndNewlines)
        // Accept only lines that look like a real fix (coords or city), not permission errors.
        let looksLikeFix = trimmed.contains("📍") || trimmed.contains(",") || trimmed.count > 8
        let looksLikeError = trimmed.localizedCaseInsensitiveContains("недоступ")
            || trimmed.localizedCaseInsensitiveContains("unavail")
            || trimmed.localizedCaseInsensitiveContains("denied")
        guard looksLikeFix, !looksLikeError else { return false }
        locationStatus = trimmed
        if let upd = stats["locationLastUpdate"] as? String, !upd.isEmpty {
            locationLastUpdate = upd
        } else {
            locationLastUpdate = localizationManager.localized("family_location_stale_hint")
        }
        return true
    }

    /// Real saved places only – no Lenin/Pushkin demo names.
    private func refreshGeofencesSummaryFromStore() {
        let key = "geofences_settings"
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([GeofenceItemCodable].self, from: data) else {
            geofencesCount = 0
            geofencesList = localizationManager.localized("geofences_empty_list_hint")
            return
        }
        let real = decoded.filter {
            !GeofenceGeocodingService.isDemoPlaceholderAddress($0.address, localization: localizationManager)
        }
        geofencesCount = real.count
        if real.isEmpty {
            geofencesList = localizationManager.localized("geofences_empty_list_hint")
        } else {
            geofencesList = real.map(\.name).joined(separator: ", ")
        }
    }
    
    /// Загрузка данных геолокации из API
    private func loadLocationDataFromAPI() {
        guard !isLoadingLocationData else { return }
        
        isLoadingLocationData = true
        print("🔍 FamilyLocationModal: Загрузка данных геолокации из API...")
        
        // Загружаем статистику геолокации
        apiService.getLocationStats { result in
            DispatchQueue.main.async {
                self.isLoadingLocationData = false
                
                switch result {
                case .success(let stats):
                    print("✅ FamilyLocationModal: Данные геолокации загружены из API")
                    // Обновляем данные из API (если есть реальные данные)
                    // TODO: Интегрировать реальные данные из stats
                    _ = stats  // Используем для будущей интеграции
                    
                case .failure(let error):
                    print("⚠️ FamilyLocationModal: Ошибка загрузки данных из API: \(error.localizedDescription)")
                    // Используем данные из UserDefaults (fallback)
                }
            }
        }
        
        // Загружаем запросы местоположения
        apiService.getLocationRequests(limit: 10) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let requests):
                    print("✅ FamilyLocationModal: Загружено \(requests.count) запросов местоположения")
                    // TODO: Обработать запросы и обновить UI
                    
                case .failure(let error):
                    print("⚠️ FamilyLocationModal: Ошибка загрузки запросов: \(error.localizedDescription)")
                }
            }
        }
    }
}

// MARK: - Location Event Model

// Models moved to global APIModels.swift

struct FamilyReportsModal: View {
    @Binding var isPresented: Bool
    @Binding var isEnabled: Bool
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    // Выбранный ребёнок для загрузки статистики (новый ID + legacy fallback)
    @AppStorage("parental_selected_child_id") private var selectedChildId: String = ""
    @AppStorage("parental_selected_child") private var legacySelectedChild: String = ""
    
    // Список детей (динамический)
    @State private var children: [String] = []
    
    // Состояния для детальных модалов просмотра
    @State private var showWeeklyReport = false
    @State private var showSuspiciousActivity = false
    @State private var showTopSites = false
    @State private var showTopApps = false
    @State private var showUsageHours = false
    @State private var showBypassAttempts = false
    @State private var isExportingReport = false
    @State private var showReportShareSheet = false
    @State private var exportedReportURL: URL?
    @State private var exportErrorMessage: String?
    
    @State private var suspiciousActivityCount: Int = 0
    @State private var bypassAttemptsCount: Int = 0
    
    // Статистика предупреждений (загружается из UserDefaults)
    @State private var warnings: [ReportWarning] = []
    
    // Ключ для статистики отчётов
    private let statsKey = "parental_reports_stats"
    
    private var effectiveChildId: String {
        if !selectedChildId.isEmpty { return selectedChildId }
        return legacySelectedChild
    }
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("reports_title"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.m) {
                // 1. Еженедельный отчёт - Config Button Item
                FamilyConfigButtonItem(
                    icon: "📅",
                    title: localizationManager.localized("family_weekly_report"),
                    description: localizationManager.localized("family_weekly_report_desc"),
                    buttonTitle: localizationManager.localized("family_view"),
                    action: { showWeeklyReport = true }
                )

                FamilyConfigButtonItem(
                    icon: "📄",
                    title: localizationManager.localized("family_monitoring_export_pdf"),
                    description: localizationManager.localized("family_monitoring_export_pdf_desc"),
                    buttonTitle: isExportingReport
                        ? localizationManager.localized("family_monitoring_export_in_progress")
                        : localizationManager.localized("family_monitoring_export_pdf_button"),
                    action: { exportMonitoringPDF() }
                )
                
                // 2. Подозрительная активность - Badge Item
                FamilyBadgeItem(
                    icon: "⚠️",
                    title: localizationManager.localized("family_suspicious_activity_title"),
                    description: "\(suspiciousActivityCount) \(localizationManager.localized("family_new")) \(localizationManager.localized("family_warnings"))",
                    badgeText: "\(suspiciousActivityCount)",
                    badgeColor: .dangerRed,
                    action: { showSuspiciousActivity = true }
                )
                
                // 3. Top-5 сайтов - Config Button Item
                FamilyConfigButtonItem(
                    icon: "🌐",
                    title: localizationManager.localized("family_top_5_sites"),
                    description: localizationManager.localized("family_top_sites_desc"),
                    buttonTitle: localizationManager.localized("family_view"),
                    action: { showTopSites = true }
                )
                
                // 4. Top-5 приложений - Config Button Item
                FamilyConfigButtonItem(
                    icon: "📱",
                    title: localizationManager.localized("family_top_5_apps"),
                    description: localizationManager.localized("family_usage_by_time"),
                    buttonTitle: localizationManager.localized("family_view"),
                    action: { showTopApps = true }
                )
                
                // 5. Пиковые часы активности - Config Button Item
                FamilyConfigButtonItem(
                    icon: "📊",
                    title: localizationManager.localized("reports_peak_hours"),
                    description: localizationManager.localized("reports_peak_hours_desc"),
                    buttonTitle: localizationManager.localized("reports_view"),
                    action: { showUsageHours = true }
                )
                
                // 6. Попытки обхода блокировок - Badge Item
                FamilyBadgeItem(
                    icon: "🛡️",
                    title: localizationManager.localized("reports_bypass_attempts"),
                    description: localizationManager.localized("reports_bypass_attempts_desc"),
                    badgeText: "\(bypassAttemptsCount)",
                    badgeColor: .successGreen,
                    action: { showBypassAttempts = true }
                )

                FamilyNetworkLayersLocalStatusBlock()
                    .environmentObject(localizationManager)
                
                Divider()
                    .background(Color.white.opacity(0.2))
                    .padding(.vertical, Spacing.s)
                
                // Статистика предупреждений
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text(localizationManager.localized("family_suspicious_activity"))
                        .font(.bodyBold)
                        .foregroundColor(.secondaryGold)
                    
                    ForEach(warnings) { warning in
                        HStack {
                            Text("• \(warning.text)")
                                .font(.caption)
                                .foregroundColor(warning.color)
                            Spacer()
                        }
                    }
                }
                .padding(Spacing.m)
                .background(Color.backgroundMedium.opacity(0.3))
                .cornerRadius(CornerRadius.medium)
            }
        }
        .sheet(isPresented: $showWeeklyReport) {
            WeeklyReportDetailModal(
                isPresented: $showWeeklyReport,
                childId: effectiveChildId.isEmpty ? nil : effectiveChildId
            )
            .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showSuspiciousActivity) {
            SuspiciousActivityDetailModal(
                isPresented: $showSuspiciousActivity,
                childId: effectiveChildId.isEmpty ? nil : effectiveChildId
            )
            .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showTopSites) {
            TopSitesDetailModal(
                isPresented: $showTopSites,
                childId: effectiveChildId.isEmpty ? nil : effectiveChildId
            )
            .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showTopApps) {
            TopAppsDetailModal(
                isPresented: $showTopApps,
                childId: effectiveChildId.isEmpty ? nil : effectiveChildId
            )
            .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showUsageHours) {
            UsageHoursDetailModal(
                isPresented: $showUsageHours,
                childId: effectiveChildId.isEmpty ? nil : effectiveChildId
            )
            .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showBypassAttempts) {
            BypassAttemptsDetailModal(isPresented: $showBypassAttempts)
                .environmentObject(localizationManager)
        }
        .id("reports_modal_lang_\(localizationManager.currentLanguage.rawValue)")
        .onAppear {
            loadChildren()
            if selectedChildId.isEmpty && !legacySelectedChild.isEmpty {
                selectedChildId = legacySelectedChild
            }
            // Загружаем статистику при открытии модала
            loadReportsStatistics()
        }
        .onChange(of: selectedChildId) { _ in
            loadReportsStatistics()
        }
        .sheet(isPresented: $showReportShareSheet, onDismiss: { exportedReportURL = nil }) {
            if let exportedReportURL {
                ShareSheet(activityItems: [exportedReportURL])
            }
        }
        .alert(
            localizationManager.localized("family_monitoring_export_failed_title"),
            isPresented: Binding(
                get: { exportErrorMessage != nil },
                set: { if !$0 { exportErrorMessage = nil } }
            )
        ) {
            Button(localizationManager.localized("common_ok"), role: .cancel) {}
        } message: {
            Text(exportErrorMessage ?? "")
        }
        .withVisualLogger()
    }
    
    private func exportMonitoringPDF() {
        guard !isExportingReport else { return }
        isExportingReport = true
        let cid = effectiveChildId.isEmpty ? nil : effectiveChildId
        ParentalControlManager.shared.getMonitoringDetail(childId: cid) { result in
            DispatchQueue.main.async {
                isExportingReport = false
                switch result {
                case .success(let detail):
                    let labels = ParentalMonitoringReportLabels(
                        reportTitle: localizationManager.localized("family_monitoring_export_pdf"),
                        generatedLabel: localizationManager.localized("family_monitoring_export_generated"),
                        summarySectionTitle: localizationManager.localized("family_statistics_week_detailed"),
                        browserSitesLabel: localizationManager.localized("family_monitoring_browser_total_sites"),
                        appsUsedLabel: localizationManager.localized("family_apps"),
                        contactsActiveLabel: localizationManager.localized("family_contacts"),
                        screenTimeLabel: localizationManager.localized("family_screen_time"),
                        websitesBlockedLabel: localizationManager.localized("family_blocked_attempts"),
                        threatsBlockedLabel: localizationManager.localized("family_suspicious_activity_title"),
                        topSitesSectionTitle: localizationManager.localized("family_top_5_sites"),
                        topAppsSectionTitle: localizationManager.localized("family_top_5_apps"),
                        suspiciousSectionTitle: localizationManager.localized("family_suspicious_activity")
                    )
                    if let url = ParentalControlReportsManager.shared.exportMonitoringDetailToPDF(detail, labels: labels) {
                        exportedReportURL = url
                        showReportShareSheet = true
                    } else {
                        exportErrorMessage = localizationManager.localized("family_monitoring_export_failed_generic")
                    }
                case .failure(let error):
                    exportErrorMessage = String(
                        format: localizationManager.localized("family_monitoring_export_failed_format"),
                        error.localizedDescription
                    )
                }
            }
        }
    }
    
    // Загрузка списка детей из family_members_list
    private func loadChildren() {
        guard let savedData = UserDefaults.standard.data(forKey: "family_members_list"),
              let decoded = try? JSONDecoder().decode([FamilyMemberData].self, from: savedData) else {
            children = []
            return
        }
        
        children = decoded
            .filter { member in
                member.role == .child || member.role == .teenager
            }
            .map { $0.name }
    }
    
    // Загрузка статистики отчётов из UserDefaults и API
    private func loadReportsStatistics() {
        if let stats = UserDefaults.standard.dictionary(forKey: statsKey) {
            bypassAttemptsCount = stats["bypassAttemptsCount"] as? Int ?? 0
        }
        
        let cid = effectiveChildId.isEmpty ? nil : effectiveChildId
        ParentalControlManager.shared.getMonitoringDetail(childId: cid) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let detail):
                    suspiciousActivityCount = detail.suspicious.count
                    warnings = detail.suspicious.prefix(5).map { row in
                        ReportWarning(
                            text: row.text,
                            color: row.level == "high" ? .dangerRed : .warningOrange
                        )
                    }
                    var cachedStats = UserDefaults.standard.dictionary(forKey: self.statsKey) ?? [:]
                    cachedStats["suspiciousActivityCount"] = detail.suspicious.count
                    UserDefaults.standard.set(cachedStats, forKey: self.statsKey)
                case .failure:
                    suspiciousActivityCount = 0
                    warnings = []
                }
            }
        }
        
        let manager = ParentalControlManager.shared
        manager.getBypassStats(childId: effectiveChildId) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let stats):
                    self.bypassAttemptsCount = stats.week
                    var cachedStats = UserDefaults.standard.dictionary(forKey: self.statsKey) ?? [:]
                    cachedStats["bypassAttemptsCount"] = stats.week
                    UserDefaults.standard.set(cachedStats, forKey: self.statsKey)
                case .failure(let error):
                    print("⚠️ Failed to load bypass statistics: \(error.localizedDescription)")
                    let local = ParentalControlManager.shared.localBypassAggregates(
                        for: effectiveChildId.isEmpty ? nil : effectiveChildId
                    )
                    self.bypassAttemptsCount = local.week
                    var cachedStats = UserDefaults.standard.dictionary(forKey: self.statsKey) ?? [:]
                    cachedStats["bypassAttemptsCount"] = local.week
                    UserDefaults.standard.set(cachedStats, forKey: self.statsKey)
                }
            }
        }
    }
}

// MARK: - Report Warning Model

// ReportWarning moved to global APIModels.swift

struct FamilyAdditionalModal: View {
    @Binding var isPresented: Bool
    @Binding var isEnabled: Bool
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    // Состояния для toggle-элементов с сохранением в UserDefaults
    @AppStorage("parental_homework_mode") private var isHomeworkModeEnabled: Bool = false
    
    // Состояния для детальных модалов
    @State private var showRemoteLockConfirmation = false
    @State private var showRemoteWipeConfirmation = false
    @State private var showAccessRequests = false
    @State private var showYouTubeSettings = false
    
    @State private var accessRequestsCount: Int = 0
    @State private var deviceName: String = ""
    @State private var deviceStatus: String = ""
    @State private var deviceBattery: String = ""
    @State private var requests: [AccessRequest] = []
    @AppStorage("parental_selected_child_id") private var selectedChildId: String = ""
    
    private let statsKey = "parental_additional_stats"
    
    private var effectiveFamilyId: String {
        let fid = FamilyLocalStore.loadPersistedFamilyId().trimmingCharacters(in: .whitespacesAndNewlines)
        return fid.isEmpty ? "" : fid
    }
    
    private var effectiveChildId: String? {
        let id = selectedChildId.trimmingCharacters(in: .whitespacesAndNewlines)
        return id.isEmpty ? nil : id
    }
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("additional_title"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.m) {
                // 1. Удалённая блокировка - Action Button Item
                FamilyActionButtonItem(
                    icon: "🔒",
                    title: localizationManager.localized("remote_lock_title"),
                    description: localizationManager.localized("remote_lock_desc"),
                    buttonTitle: localizationManager.localized("remote_lock_confirm"),
                    action: { showRemoteLockConfirmation = true }
                )
                
                // 2. Удаление данных - Action Button Item
                FamilyActionButtonItem(
                    icon: "🗑️",
                    title: localizationManager.localized("data_deletion_title"),
                    description: localizationManager.localized("data_deletion_desc"),
                    buttonTitle: localizationManager.localized("data_deletion_button"),
                    action: { showRemoteWipeConfirmation = true }
                )
                
                // 3. Запросы доступа - Badge Item
                FamilyBadgeItem(
                    icon: "✋",
                    title: localizationManager.localized("family_access_requests"),
                    description: "\(accessRequestsCount) \(localizationManager.localized("family_access_requests_count"))",
                    badgeText: "\(accessRequestsCount)",
                    badgeColor: .warningOrange,
                    action: { showAccessRequests = true }
                )
                
                // 4. YouTube фильтрация - Config Button Item
                FamilyConfigButtonItem(
                    icon: "📺",
                    title: localizationManager.localized("family_youtube_filtering"),
                    description: localizationManager.localized("family_age_restriction"),
                    buttonTitle: localizationManager.localized("family_configure"),
                    action: {
                        VisualLogger.shared.log("⚙️ Open YouTube settings", level: .info, category: "PARENTAL.UI")
                        showYouTubeSettings = true
                    }
                )
                
                // 5. Режим "Homework mode" - Toggle Item
                FamilyContentBlockItem(
                    icon: "📚",
                    title: localizationManager.localized("family_homework_mode"),
                    description: localizationManager.localized("family_homework_desc"),
                    isEnabled: $isHomeworkModeEnabled
                )
                
                Divider()
                    .background(Color.white.opacity(0.2))
                    .padding(.vertical, Spacing.s)
                
                // Статистика запросов
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text(localizationManager.localized("family_access_requests"))
                        .font(.bodyBold)
                        .foregroundColor(.secondaryGold)
                    
                    ForEach(requests) { request in
                        HStack {
                            Text("• \(localizationManager.localized("family_unlock")) \(request.app) (\(request.time))")
                                .font(.caption)
                                .foregroundColor(.textSecondary)
                            Spacer()
                        }
                    }
                }
                .padding(Spacing.m)
                .background(Color.backgroundMedium.opacity(0.3))
                .cornerRadius(CornerRadius.medium)
            }
        }
        .sheet(isPresented: $showRemoteLockConfirmation) {
            RemoteLockConfirmationModal(isPresented: $showRemoteLockConfirmation, deviceName: deviceName, deviceStatus: deviceStatus, deviceBattery: deviceBattery)
                .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showRemoteWipeConfirmation) {
            RemoteWipeConfirmationModal(isPresented: $showRemoteWipeConfirmation)
                .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showAccessRequests) {
            AccessRequestsModal(isPresented: $showAccessRequests, requests: $requests)
                .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showYouTubeSettings) {
            YouTubeSettingsModal(isPresented: $showYouTubeSettings)
                .environmentObject(localizationManager)
        }
        .id("additional_modal_lang_\(localizationManager.currentLanguage.rawValue)")
        .onAppear {
            // Загружаем статистику при открытии модала
            loadAdditionalStatistics()
        }
        .onChange(of: isHomeworkModeEnabled) { newValue in
            VisualLogger.shared.log(
                "🔄 homework_mode_enabled = \(newValue)",
                level: .info,
                category: "PARENTAL.UI"
            )
            syncHomeworkModeToServer(enabled: newValue)
        }
        .withVisualLogger()
    }
    
    private func syncHomeworkModeToServer(enabled: Bool) {
        let familyId = effectiveFamilyId
        guard !familyId.isEmpty else { return }
        // Homework mode → app blocking + content filter for selected child (server sync).
        ParentalControlManager.shared.saveSettingsToServer(
            familyId: familyId,
            childId: effectiveChildId,
            isContentFilterEnabled: enabled ? true : nil,
            isAppBlockingEnabled: enabled,
            allowedApps: enabled ? ["Books", "Schoolwork", "Classroom", "Safari"] : nil
        ) { result in
            DispatchQueue.main.async {
                switch result {
                case .success:
                    VisualLogger.shared.log("✅ homework synced to server", level: .success, category: "PARENTAL.API")
                case .failure(let error):
                    VisualLogger.shared.log(
                        "⚠️ homework sync failed: \(error.localizedDescription)",
                        level: .warning,
                        category: "PARENTAL.API"
                    )
                }
            }
        }
    }
    
    private func loadAdditionalStatistics() {
        deviceName = localizationManager.localized("remote_lock_device_unknown")
        deviceStatus = localizationManager.localized("remote_lock_status_unknown")
        deviceBattery = localizationManager.localized("remote_lock_battery_unknown")
        accessRequestsCount = 0
        requests = []
        
        // Prefer real selected-child label from roster (no Alexey mock).
        if let childId = effectiveChildId {
            let members = FamilyLocalStore.loadPersistedMembers()
            if let member = members.first(where: {
                $0.id == childId || $0.canonicalId == childId || $0.serverMemberId == childId
            }) {
                let name = member.name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty {
                    deviceName = name
                }
                // status/lastActive – лучший локальный сигнал без mock батареи.
                deviceStatus = member.lastActive.isEmpty
                    ? localizationManager.localized("remote_lock_status_unknown")
                    : member.lastActive
            }
        }
        
        if let stats = UserDefaults.standard.dictionary(forKey: statsKey) {
            if let name = stats["deviceName"] as? String, !name.isEmpty,
               !name.localizedCaseInsensitiveContains("Alexey") {
                deviceName = name
            }
            if let status = stats["deviceStatus"] as? String, !status.isEmpty {
                deviceStatus = status
            }
            if let battery = stats["deviceBattery"] as? String, !battery.isEmpty, battery != "67%" {
                deviceBattery = battery
            }
        }
        
        ParentalControlManager.shared.getAccessRequests(childId: effectiveChildId) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let apiRequests):
                    requests = apiRequests.map {
                        AccessRequest(app: $0.app, time: $0.time, reason: $0.reason, limit: $0.limit)
                    }
                    accessRequestsCount = requests.count
                case .failure:
                    requests = []
                    accessRequestsCount = 0
                }
            }
        }
    }
}

// MARK: - Access Request Model

struct AccessRequest: Identifiable {
    let id = UUID()
    let app: String
    let time: String
    let reason: String
    let limit: String
}

// MARK: - Family Modal Base View

struct FamilyModalBaseView<Content: View>: View {
    let title: String
    @Binding var isPresented: Bool
    let content: Content
    
    init(title: String, isPresented: Binding<Bool>, @ViewBuilder content: () -> Content) {
        self.title = title
        self._isPresented = isPresented
        self.content = content()
    }
    
    var body: some View {
        ZStack {
            // S18 Snowball – family modal chrome
            AladdinSnowballPalette.canvasGradient
                .ignoresSafeArea()
            StormMeshBackground(variant: .family)
                .opacity(0.18)
            
            VStack(spacing: 0) {
                // Header
                HStack {
                    Text(title)
                        .font(.h2)
                        .foregroundColor(.textPrimary)
                    
                    Spacer()
                    
                    Button(action: {
                        HapticFeedback.impact(.light)
                        isPresented = false
                    }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 28))
                            .foregroundColor(.textSecondary)
                    }
                }
                .padding(Spacing.m)
                .background(
                    RoundedRectangle(cornerRadius: 0)
                        .fill(Color.backgroundMedium.opacity(0.5))
                )
                
                // Content
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: Spacing.m) {
                        content
                    }
                    .padding(Spacing.m)
                }
            }
        }
    }
}

// MARK: - Supporting Views

struct ControlCard: View {
    let icon: String
    let title: String
    let info: String
    let status: ControlStatus
    let action: () -> Void
    
    enum ControlStatus {
        case green, red
    }
    
    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                HStack(spacing: 4) {
                    Text(icon)
                        .font(.system(size: 16))
                    
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color(red: 0.96, green: 0.62, blue: 0.04))
                }
                
                Text(info)
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.9))
                
                Spacer()
                
                Text(status == .green ? "🟢" : "🔴")
                    .font(.system(size: 28))
                    .animation(.easeInOut(duration: 0.3), value: status)
            }
            .frame(height: 90)
            .frame(maxWidth: .infinity)
            .padding(8)
            .background(Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.1))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color(red: 0.96, green: 0.62, blue: 0.04), lineWidth: 2)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(PlainButtonStyle())
    }
}

// MARK: - Modals

struct AddMemberModal: View {
    @Binding var isPresented: Bool
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    var body: some View {
        VStack(spacing: 20) {
            Text(localizationManager.localized("family_add_member_title"))
                .font(.title2)
                .foregroundColor(.white)
            
            Text(localizationManager.localized("family_scan_qr_code"))
                .foregroundColor(.gray)
                .multilineTextAlignment(.center)
            
            Button(localizationManager.localized("family_close")) {
                isPresented = false
            }
            .padding()
            .background(Color.blue)
            .foregroundColor(.white)
            .clipShape(Capsule())
        }
        .padding()
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

struct RewardsModal: View {
    @Binding var isPresented: Bool
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    var body: some View {
        VStack(spacing: 20) {
            Text(localizationManager.localized("family_rewards_modal_title"))
                .font(.title2)
                .foregroundColor(Color.secondaryGold)
            
            Text(localizationManager.localized("family_unicorn_balance_format", 245))
                .foregroundColor(.gray)
            
            Button(localizationManager.localized("family_close")) {
                isPresented = false
            }
            .padding()
            .background(Color.blue)
            .foregroundColor(.white)
            .clipShape(Capsule())
        }
        .padding()
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

// MARK: - Detailed Modals

// MARK: 1. Подтверждения (приоритетные)

struct RemoteLockConfirmationModal: View {
    @Binding var isPresented: Bool
    let deviceName: String
    let deviceStatus: String
    let deviceBattery: String
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    @State private var showSuccess = false
    @State private var isLocking = false
    @State private var lockError: String?
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("remote_lock_title"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.l) {
                // Предупреждение
                VStack(spacing: Spacing.m) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 48))
                        .foregroundColor(.warningOrange)
                    
                    Text(localizationManager.localized("remote_lock_warning"))
                        .font(.bodyBold)
                        .foregroundColor(.textPrimary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    
                    Text(localizationManager.localized("remote_lock_desc"))
                        .font(.caption)
                        .foregroundColor(.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }
                .padding(Spacing.l)
                .background(Color.warningOrange.opacity(0.1))
                .cornerRadius(CornerRadius.large)
                
                // Информация об устройстве
                VStack(alignment: .leading, spacing: Spacing.m) {
                    Text(localizationManager.localized("remote_lock_device_info"))
                        .font(.bodyBold)
                        .foregroundColor(.secondaryGold)
                    
                    HStack {
                        Text(localizationManager.localized("remote_lock_device"))
                            .font(.body)
                            .foregroundColor(.textSecondary)
                        Spacer()
                        Text(deviceName)
                            .font(.bodyBold)
                            .foregroundColor(.textPrimary)
                    }
                    
                    HStack {
                        Text(localizationManager.localized("remote_lock_status"))
                            .font(.body)
                            .foregroundColor(.textSecondary)
                        Spacer()
                        Text(deviceStatus)
                            .font(.bodyBold)
                            .foregroundColor(.successGreen)
                    }
                    
                    HStack {
                        Text(localizationManager.localized("remote_lock_battery"))
                            .font(.body)
                            .foregroundColor(.textSecondary)
                        Spacer()
                        Text(deviceBattery)
                            .font(.bodyBold)
                            .foregroundColor(.textPrimary)
                    }
                }
                .padding(Spacing.m)
                .background(Color.backgroundMedium.opacity(0.3))
                .cornerRadius(CornerRadius.medium)
                
                // Действия
                if showSuccess {
                    VStack(spacing: Spacing.m) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 64))
                            .foregroundColor(.successGreen)
                        
                        Text(localizationManager.localized("remote_lock_success"))
                            .font(.bodyBold)
                            .foregroundColor(.successGreen)
                    }
                    .padding(Spacing.l)
                } else {
                    VStack(spacing: Spacing.m) {
                        if let lockError {
                            Text(lockError)
                                .font(.caption)
                                .foregroundColor(.dangerRed)
                                .multilineTextAlignment(.center)
                        }
                        
                        Button(action: {
                            HapticFeedback.impact(.heavy)
                            attemptRemoteLock()
                        }) {
                            if isLocking {
                                ProgressView()
                                    .frame(maxWidth: .infinity)
                                    .padding(Spacing.m)
                            } else {
                                Text(localizationManager.localized("remote_lock_confirm"))
                                    .font(.bodyBold)
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(Spacing.m)
                                    .background(Color.dangerRed)
                                    .cornerRadius(CornerRadius.medium)
                            }
                        }
                        .disabled(isLocking)
                        
                        Button(action: {
                            HapticFeedback.impact(.light)
                            isPresented = false
                        }) {
                            Text(localizationManager.localized("edit_profile_cancel"))
                                .font(.body)
                                .foregroundColor(.textSecondary)
                                .frame(maxWidth: .infinity)
                                .padding(Spacing.m)
                                .background(Color.backgroundMedium.opacity(0.5))
                                .cornerRadius(CornerRadius.medium)
                        }
                    }
                }
            }
        }
        .id("remote_lock_lang_\(localizationManager.currentLanguage.rawValue)")
    }
    
    private func attemptRemoteLock() {
        isLocking = true
        lockError = nil
        // Best path without APNs lock: push parental settings (app blocking) for selected child.
        // True full-screen lock still needs child device + FamilyControls / push command (prod-ux-20).
        let familyId = FamilyLocalStore.loadPersistedFamilyId().trimmingCharacters(in: .whitespacesAndNewlines)
        let childId = UserDefaults.standard.string(forKey: "parental_selected_child_id")?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let childOrNil = (childId?.isEmpty == false) ? childId : nil
        
        guard !familyId.isEmpty else {
            isLocking = false
            lockError = localizationManager.localized("remote_lock_failed")
            return
        }
        
        ParentalControlManager.shared.saveSettingsToServer(
            familyId: familyId,
            childId: childOrNil,
            isContentFilterEnabled: true,
            isAppBlockingEnabled: true
        ) { result in
            DispatchQueue.main.async {
                isLocking = false
                switch result {
                case .success:
                    withAnimation { showSuccess = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        isPresented = false
                    }
                case .failure:
                    lockError = localizationManager.localized("remote_lock_failed")
                }
            }
        }
    }
}

struct RemoteWipeConfirmationModal: View {
    @Binding var isPresented: Bool
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    @State private var showSuccess = false
    @State private var confirmationText = ""
    @State private var isConfirmationValid = false
    
    private var confirmTextRequired: String {
        localizationManager.localized("data_deletion_confirm_keyword").uppercased()
    }
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("data_deletion_title"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.l) {
                // Критическое предупреждение
                VStack(spacing: Spacing.m) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 80))
                        .foregroundColor(.dangerRed)
                    
                    Text(localizationManager.localized("data_deletion_danger"))
                        .font(.system(size: 32, weight: .bold))
                        .foregroundColor(.dangerRed)
                    
                    Text(localizationManager.localized("data_deletion_desc"))
                        .font(.body)
                        .foregroundColor(.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }
                .padding(Spacing.l)
                .background(Color.dangerRed.opacity(0.15))
                .cornerRadius(CornerRadius.large)
                
                // Подтверждение
                VStack(alignment: .leading, spacing: Spacing.m) {
                    Text(localizationManager.localized("data_deletion_confirm"))
                        .font(.body)
                        .foregroundColor(.textSecondary)
                    
                    TextField(localizationManager.localized("data_deletion_placeholder"), text: $confirmationText)
                        .font(.body)
                        .foregroundColor(.textPrimary)
                        .padding(Spacing.m)
                        .background(Color.backgroundMedium.opacity(0.5))
                        .cornerRadius(CornerRadius.medium)
                        .autocapitalization(.allCharacters)
                        .onChange(of: confirmationText) { newValue in
                            isConfirmationValid = newValue.uppercased() == confirmTextRequired
                        }
                }
                .padding(Spacing.m)
                .background(Color.backgroundMedium.opacity(0.3))
                .cornerRadius(CornerRadius.medium)
                
                // Действия
                if showSuccess {
                    VStack(spacing: Spacing.m) {
                        Image(systemName: "trash.fill")
                            .font(.system(size: 64))
                            .foregroundColor(.dangerRed)
                        
                        Text(localizationManager.localized("data_deletion_deleting"))
                            .font(.bodyBold)
                            .foregroundColor(.dangerRed)
                    }
                    .padding(Spacing.l)
                } else {
                    VStack(spacing: Spacing.m) {
                        Button(action: {
                            HapticFeedback.impact(.heavy)
                            performLocalDataWipe()
                        }) {
                            Text(localizationManager.localized("data_deletion_button"))
                                .font(.bodyBold)
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(Spacing.m)
                                .background(isConfirmationValid ? Color.dangerRed : Color.dangerRed.opacity(0.5))
                                .cornerRadius(CornerRadius.medium)
                        }
                        .disabled(!isConfirmationValid || showSuccess)
                        
                        Button(action: {
                            HapticFeedback.impact(.light)
                            isPresented = false
                        }) {
                            Text(localizationManager.localized("edit_profile_cancel"))
                                .font(.body)
                                .foregroundColor(.textSecondary)
                                .frame(maxWidth: .infinity)
                                .padding(Spacing.m)
                                .background(Color.backgroundMedium.opacity(0.5))
                                .cornerRadius(CornerRadius.medium)
                        }
                    }
                }
            }
        }
        .id("data_deletion_lang_\(localizationManager.currentLanguage.rawValue)")
    }
    
    private func performLocalDataWipe() {
        withAnimation { showSuccess = true }
        // Same local wipe path as Profile → delete account (UserDefaults + Keychain.clearAll).
        // Does NOT wipe the whole iPhone and does NOT remote-wipe the child's phone.
        StorageManager.shared.clearAllData()
        AntifakePrivacyWipe.wipeAllLocalData()
        AppConfig.authToken = nil
        NotificationCenter.default.post(name: NSNotification.Name("UserAccountDeleted"), object: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            isPresented = false
        }
    }
}

// MARK: 2. Запросы доступа

struct AccessRequestsModal: View {
    @Binding var isPresented: Bool
    @Binding var requests: [AccessRequest]
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    // Manager для обработки запросов
    @ObservedObject private var manager = ParentalControlManager.shared
    @State private var processingRequestId: String?
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("family_access_requests_modal_title"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.m) {
                if requests.isEmpty {
                    VStack(spacing: Spacing.m) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 64))
                            .foregroundColor(.successGreen)
                        
                        Text(localizationManager.localized("family_no_new_requests"))
                            .font(.bodyBold)
                            .foregroundColor(.textPrimary)
                        
                        Text(localizationManager.localized("family_all_requests_processed"))
                            .font(.body)
                            .foregroundColor(.textSecondary)
                    }
                    .padding(Spacing.xl)
                } else {
                    ForEach(requests) { request in
                        VStack(alignment: .leading, spacing: Spacing.m) {
                            HStack {
                                Text(request.app)
                                    .font(.bodyBold)
                                    .foregroundColor(.textPrimary)
                                
                                Spacer()
                                
                                Text(request.time)
                                    .font(.caption)
                                    .foregroundColor(.textSecondary)
                            }
                            
                            Text(request.reason)
                                .font(.body)
                                .foregroundColor(.textSecondary)
                                .lineLimit(2)
                            
                            Text(request.limit)
                                .font(.caption)
                                .foregroundColor(.warningOrange)
                            
                            Divider()
                            
                            HStack(spacing: Spacing.m) {
                                Button(action: {
                                    handleAccessRequest(requestId: request.id.uuidString, action: "accept")
                                }) {
                                    Text(localizationManager.localized("family_request_approve"))
                                        .font(.bodyBold)
                                        .foregroundColor(.white)
                                        .frame(maxWidth: .infinity)
                                        .padding(Spacing.s)
                                        .background(processingRequestId == request.id.uuidString ? Color.gray : Color.successGreen)
                                        .cornerRadius(CornerRadius.small)
                                }
                                .disabled(processingRequestId == request.id.uuidString || manager.isLoading)
                                
                                Button(action: {
                                    handleAccessRequest(requestId: request.id.uuidString, action: "reject")
                                }) {
                                    Text(localizationManager.localized("family_request_reject"))
                                        .font(.bodyBold)
                                        .foregroundColor(.white)
                                        .frame(maxWidth: .infinity)
                                        .padding(Spacing.s)
                                        .background(processingRequestId == request.id.uuidString ? Color.gray : Color.dangerRed)
                                        .cornerRadius(CornerRadius.small)
                                }
                                .disabled(processingRequestId == request.id.uuidString || manager.isLoading)
                            }
                        }
                        .padding(Spacing.m)
                        .background(Color.backgroundMedium.opacity(0.3))
                        .cornerRadius(CornerRadius.medium)
                    }
                }
            }
        }
        .onAppear {
            // Загружаем запросы из API при открытии
            loadAccessRequests()
        }
    }
    
    // Загрузка запросов доступа из API
    private func loadAccessRequests() {
        manager.getAccessRequests { result in
            switch result {
            case .success(let apiRequests):
                // Конвертируем API ответы в локальные модели
                requests = apiRequests.map { apiRequest in
                    AccessRequest(
                        app: apiRequest.app,
                        time: apiRequest.time,
                        reason: apiRequest.reason,
                        limit: apiRequest.limit
                    )
                }
                print("✅ Loaded \(requests.count) access requests")
            case .failure(let error):
                print("❌ Failed to load access requests: \(error.localizedDescription)")
                DispatchQueue.main.async { requests = [] }
            }
        }
    }
    
    // Обработка запроса доступа
    private func handleAccessRequest(requestId: String, action: String) {
        HapticFeedback.impact(.medium)
        processingRequestId = requestId
        
        manager.handleAccessRequest(requestId: requestId, action: action) { (success: Bool, error: String?) in
            DispatchQueue.main.async {
                processingRequestId = nil
                
                if success {
                    // Удаляем запрос из списка после успешной обработки
                    withAnimation {
                        requests.removeAll { $0.id.uuidString == requestId }
                    }
                    print("✅ Request \(requestId) \(action == "accept" ? "approved" : "rejected")")
                } else {
                    print("❌ Failed to process request: \(error ?? "Unknown error")")
                }
            }
        }
    }
}

// MARK: 3. История браузера

struct BrowserHistoryDetailModal: View {
    @Binding var isPresented: Bool
    var childId: String? = nil
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    @State private var browserHistory: [BrowserHistoryItem] = []
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("family_monitoring_browser_title"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.m) {
                // Статистика
                HStack(spacing: Spacing.m) {
                    VStack(alignment: .leading) {
                        Text(localizationManager.localized("family_monitoring_browser_total_sites"))
                            .font(.caption)
                            .foregroundColor(.textSecondary)
                        Text("\(browserHistory.count)")
                            .font(.h3)
                            .foregroundColor(.secondaryGold)
                    }
                    
                    Spacer()
                    
                    VStack(alignment: .trailing) {
                        Text(localizationManager.localized("family_monitoring_browser_total_time"))
                            .font(.caption)
                            .foregroundColor(.textSecondary)
                        Text(formatDuration(totalBrowserDuration.hours, minutes: totalBrowserDuration.minutes))
                            .font(.h3)
                            .foregroundColor(.secondaryGold)
                    }
                }
                .padding(Spacing.m)
                .background(Color.backgroundMedium.opacity(0.3))
                .cornerRadius(CornerRadius.medium)
                
                // Топ-5 сайтов
                Text(localizationManager.localized("family_monitoring_browser_top_week"))
                    .font(.bodyBold)
                    .foregroundColor(.secondaryGold)
                    .frame(maxWidth: .infinity, alignment: .leading)
                
                ForEach(Array(browserHistory.enumerated()), id: \.element.id) { index, item in
                    HStack(spacing: Spacing.m) {
                        // Номер
                        Text("\(index + 1)")
                            .font(.bodyBold)
                            .foregroundColor(.secondaryGold)
                            .frame(width: 32, height: 32)
                            .background(Color.secondaryGold.opacity(0.2))
                            .cornerRadius(16)
                        
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.site)
                                .font(.bodyBold)
                                .foregroundColor(.textPrimary)
                            
                            HStack(spacing: Spacing.s) {
                                Text("\(item.visits) \(localizationManager.localized("family_monitoring_browser_visits"))")
                                    .font(.caption)
                                    .foregroundColor(.textSecondary)
                                
                                Text("•")
                                    .font(.caption)
                                    .foregroundColor(.textSecondary)
                                
                                Text(formatDuration(item.hours, minutes: item.minutes))
                                    .font(.caption)
                                    .foregroundColor(.textSecondary)
                            }
                            
                            Text(localizationManager.localized(item.categoryKey))
                                .font(.captionSmall)
                                .foregroundColor(item.color)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(item.color.opacity(0.2))
                                .cornerRadius(8)
                        }
                        
                        Spacer()
                    }
                    .padding(Spacing.m)
                    .background(Color.backgroundMedium.opacity(0.3))
                    .cornerRadius(CornerRadius.medium)
                }
            }
        }
        .id("family_monitoring_browser_lang_\(localizationManager.currentLanguage.rawValue)")
        .onAppear {
            loadBrowserHistoryFromServer()
        }
    }
    
    private func browserCategoryKey(for apiCategory: String) -> String {
        switch apiCategory.lowercased() {
        case "video": return "family_monitoring_browser_category_video"
        case "social": return "family_monitoring_browser_category_social"
        case "search": return "family_monitoring_browser_category_search"
        default: return "family_monitoring_browser_category_search"
        }
    }
    
    private func browserCategoryColor(for apiCategory: String) -> Color {
        switch apiCategory.lowercased() {
        case "video": return .red
        case "social": return .purple
        case "search": return .blue
        default: return .blue
        }
    }
    
    private func loadBrowserHistoryFromServer() {
        ParentalControlManager.shared.getMonitoringDetail(childId: childId) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let detail):
                    browserHistory = detail.browserHistory.map { row in
                        BrowserHistoryItem(
                            site: row.site,
                            visits: row.visits,
                            hours: row.hours,
                            minutes: row.minutes,
                            categoryKey: browserCategoryKey(for: row.category),
                            color: browserCategoryColor(for: row.category)
                        )
                    }
                case .failure:
                    browserHistory = []
                }
            }
        }
    }
    
    private var totalBrowserDuration: (hours: Int, minutes: Int) {
        let totalMinutes = browserHistory.reduce(0) { partialResult, item in
            partialResult + (item.hours * 60) + item.minutes
        }
        return (hours: totalMinutes / 60, minutes: totalMinutes % 60)
    }
    
    private func formatDuration(_ hours: Int, minutes: Int) -> String {
        let hourUnit = localizationManager.localized("analytics_hour")
        let minuteUnit = localizationManager.localized("analytics_min")
        
        if hours == 0 {
            return "\(minutes) \(minuteUnit)"
        }
        
        if minutes == 0 {
            return "\(hours) \(hourUnit)"
        }
        
        return "\(hours) \(hourUnit) \(minutes) \(minuteUnit)"
    }
}

struct BrowserHistoryItem: Identifiable {
    let id: UUID
    let site: String
    let visits: Int
    let hours: Int
    let minutes: Int
    let categoryKey: String
    let color: Color
    
    init(id: UUID = UUID(), site: String, visits: Int, hours: Int, minutes: Int, categoryKey: String, color: Color) {
        self.id = id
        self.site = site
        self.visits = visits
        self.hours = hours
        self.minutes = minutes
        self.categoryKey = categoryKey
        self.color = color
    }
}

// MARK: 4. История приложений

struct AppHistoryDetailModal: View {
    @Binding var isPresented: Bool
    var childId: String? = nil
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    @State private var appHistory: [AppHistoryItem] = []
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("app_history_title"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.m) {
                // Статистика
                HStack(spacing: Spacing.m) {
                    VStack(alignment: .leading) {
                        Text(localizationManager.localized("app_history_total_apps"))
                            .font(.caption)
                            .foregroundColor(.textSecondary)
                        Text("\(appHistory.count)")
                            .font(.h3)
                            .foregroundColor(.secondaryGold)
                    }
                    
                    Spacer()
                    
                    VStack(alignment: .trailing) {
                        Text(localizationManager.localized("app_history_limit_exceeded"))
                            .font(.caption)
                            .foregroundColor(.textSecondary)
                        Text("\(appHistory.filter { $0.exceeded }.count)")
                            .font(.h3)
                            .foregroundColor(.dangerRed)
                    }
                }
                .padding(Spacing.m)
                .background(Color.backgroundMedium.opacity(0.3))
                .cornerRadius(CornerRadius.medium)
                
                // Топ-5 приложений
                Text(localizationManager.localized("app_history_top_5_week"))
                    .font(.bodyBold)
                    .foregroundColor(.secondaryGold)
                    .frame(maxWidth: .infinity, alignment: .leading)
                
                ForEach(Array(appHistory.enumerated()), id: \.element.id) { index, item in
                    HStack(spacing: Spacing.m) {
                        // Номер
                        Text("\(index + 1)")
                            .font(.bodyBold)
                            .foregroundColor(.secondaryGold)
                            .frame(width: 32, height: 32)
                            .background(Color.secondaryGold.opacity(0.2))
                            .cornerRadius(16)
                        
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.app)
                                .font(.bodyBold)
                                .foregroundColor(.textPrimary)
                            
                            HStack(spacing: Spacing.s) {
                                Text(formatDurationFromMinutes(item.usageMinutes))
                                    .font(.caption)
                                    .foregroundColor(.textSecondary)
                                
                                Text("•")
                                    .font(.caption)
                                    .foregroundColor(.textSecondary)
                                
                                Text(formatLimit(item.limitMinutes))
                                    .font(.caption)
                                    .foregroundColor(.textSecondary)
                            }
                            
                            if item.exceeded, let exceededByMinutes = item.exceededByMinutes {
                                HStack {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.captionSmall)
                                        .foregroundColor(.dangerRed)
                                    
                                    Text("\(localizationManager.localized("app_history_exceeded_by")) \(formatDurationFromMinutes(exceededByMinutes))")
                                        .font(.captionSmall)
                                        .foregroundColor(.dangerRed)
                                        .fontWeight(.semibold)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.dangerRed.opacity(0.2))
                                .cornerRadius(8)
                            } else {
                                HStack {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.captionSmall)
                                        .foregroundColor(.successGreen)
                                    
                                    Text(localizationManager.localized("app_history_within_limit"))
                                        .font(.captionSmall)
                                        .foregroundColor(.successGreen)
                                        .fontWeight(.semibold)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.successGreen.opacity(0.2))
                                .cornerRadius(8)
                            }
                        }
                        
                        Spacer()
                    }
                    .padding(Spacing.m)
                    .background(item.exceeded ? Color.dangerRed.opacity(0.1) : Color.backgroundMedium.opacity(0.3))
                    .cornerRadius(CornerRadius.medium)
                    .overlay(
                        RoundedRectangle(cornerRadius: CornerRadius.medium)
                            .stroke(item.exceeded ? Color.dangerRed.opacity(0.5) : Color.clear, lineWidth: 2)
                    )
                }
            }
        }
        .id("app_history_lang_\(localizationManager.currentLanguage.rawValue)")
        .onAppear {
            loadAppHistoryFromServer()
        }
    }
    
    private func loadAppHistoryFromServer() {
        ParentalControlManager.shared.getMonitoringDetail(childId: childId) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let detail):
                    appHistory = detail.appHistory.map { row in
                        let exceededBy: Int? = {
                            guard row.limitMinutes > 0, row.usageMinutes > row.limitMinutes else { return nil }
                            return row.usageMinutes - row.limitMinutes
                        }()
                        return AppHistoryItem(
                            app: row.name,
                            usageMinutes: row.usageMinutes,
                            limitMinutes: row.limitMinutes,
                            exceeded: row.exceeded,
                            exceededByMinutes: exceededBy,
                            color: appHistoryColor(for: row.name)
                        )
                    }
                case .failure:
                    appHistory = []
                }
            }
        }
    }
    
    private func appHistoryColor(for name: String) -> Color {
        let lower = name.lowercased()
        if lower.contains("instagram") { return .purple }
        if lower.contains("tiktok") { return .black }
        if lower.contains("youtube") { return .red }
        if lower.contains("whatsapp") { return .green }
        if lower.contains("vk") { return .blue }
        return .blue
    }
    
    private func formatDurationFromMinutes(_ minutes: Int) -> String {
        let hours = minutes / 60
        let remainingMinutes = minutes % 60
        return formatDuration(hours: hours, minutes: remainingMinutes)
    }
    
    private func formatDuration(hours: Int, minutes: Int) -> String {
        let hourUnit = localizationManager.localized("analytics_hour")
        let minuteUnit = localizationManager.localized("analytics_min")
        
        if hours == 0 {
            return "\(minutes) \(minuteUnit)"
        }
        
        if minutes == 0 {
            return "\(hours) \(hourUnit)"
        }
        
        return "\(hours) \(hourUnit) \(minutes) \(minuteUnit)"
    }
    
    private func formatLimit(_ minutes: Int) -> String {
        localizationManager.localized("app_history_limit_format", minutes)
    }
}

struct AppHistoryItem: Identifiable {
    let id: UUID
    let app: String
    let usageMinutes: Int
    let limitMinutes: Int
    let exceeded: Bool
    let exceededByMinutes: Int?
    let color: Color
    
    init(id: UUID = UUID(), app: String, usageMinutes: Int, limitMinutes: Int, exceeded: Bool, exceededByMinutes: Int?, color: Color) {
        self.id = id
        self.app = app
        self.usageMinutes = usageMinutes
        self.limitMinutes = limitMinutes
        self.exceeded = exceeded
        self.exceededByMinutes = exceededByMinutes
        self.color = color
    }
}

// MARK: 5. Контакты

struct ContactsDetailModal: View {
    @Binding var isPresented: Bool
    var childId: String? = nil
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    @State private var contacts: [ContactItem] = []
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("family_contacts_view"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.m) {
                // Статистика
                HStack(spacing: Spacing.m) {
                    VStack(alignment: .leading) {
                        Text(localizationManager.localized("family_contacts_total"))
                            .font(.caption)
                            .foregroundColor(.textSecondary)
                        Text("\(contacts.count)")
                            .font(.h3)
                            .foregroundColor(.secondaryGold)
                    }
                    
                    Spacer()
                    
                    VStack(alignment: .trailing) {
                        Text(localizationManager.localized("family_messages_title"))
                            .font(.caption)
                            .foregroundColor(.textSecondary)
                        Text("\(contacts.reduce(0) { $0 + $1.messages })")
                            .font(.h3)
                            .foregroundColor(.secondaryGold)
                    }
                }
                .padding(Spacing.m)
                .background(Color.backgroundMedium.opacity(0.3))
                .cornerRadius(CornerRadius.medium)
                
                // Топ-5 контактов
                if contacts.isEmpty {
                    EmptyStateView(
                        icon: "👥",
                        title: localizationManager.localized("family_contacts_empty_title"),
                        description: localizationManager.localized("family_contacts_empty_description"),
                        actionTitle: nil,
                        action: nil
                    )
                    .padding()
                } else {
                    Text(localizationManager.localized("family_top_5_contacts"))
                        .font(.bodyBold)
                        .foregroundColor(.secondaryGold)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    
                    ForEach(Array(contacts.enumerated()), id: \.element.id) { index, contact in
                    HStack(spacing: Spacing.m) {
                        // Номер
                        Text("\(index + 1)")
                            .font(.bodyBold)
                            .foregroundColor(.secondaryGold)
                            .frame(width: 32, height: 32)
                            .background(Color.secondaryGold.opacity(0.2))
                            .cornerRadius(16)
                        
                        VStack(alignment: .leading, spacing: 4) {
                            Text(contact.name)
                                .font(.bodyBold)
                                .foregroundColor(.textPrimary)
                            
                            HStack(spacing: Spacing.s) {
                                    Text(localizationManager.localized("family_messages_format", contact.messages))
                                    .font(.caption)
                                    .foregroundColor(.textSecondary)
                                
                                Text("•")
                                    .font(.caption)
                                    .foregroundColor(.textSecondary)
                                
                                    Text(localizationManager.localized("family_calls_format", contact.calls))
                                    .font(.caption)
                                    .foregroundColor(.textSecondary)
                            }
                            
                                Text("\(localizationManager.localized("family_last_contact_prefix")) \(contact.lastContact)")
                                .font(.captionSmall)
                                .foregroundColor(contact.color)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(contact.color.opacity(0.2))
                                .cornerRadius(8)
                        }
                        
                        Spacer()
                    }
                    .padding(Spacing.m)
                    .background(Color.backgroundMedium.opacity(0.3))
                    .cornerRadius(CornerRadius.medium)
                    }
                }
            }
        }
        .onAppear {
            loadContacts()
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            loadContacts() // Синхронизируем при изменении данных
        }
    }
    
    private func loadContacts() {
        ParentalControlManager.shared.getMonitoringDetail(childId: childId) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let detail):
                    if !detail.contacts.isEmpty {
                        contacts = detail.contacts.map { row in
                            let last = row.lastContact.trimmingCharacters(in: .whitespacesAndNewlines)
                            return ContactItem(
                                name: row.name,
                                messages: row.messages,
                                calls: row.calls,
                                lastContact: last.isEmpty ? localizationManager.localized("family_last_contact_recently") : last,
                                color: .successGreen
                            )
                        }
                        return
                    }
                case .failure:
                    break
                }
                loadContactsFromLocalCacheOnly()
            }
        }
    }
    
    private func loadContactsFromLocalCacheOnly() {
        if let savedData = UserDefaults.standard.data(forKey: "child_family_contacts_list"),
           let decoded = try? JSONDecoder().decode([ChildFamilyContact].self, from: savedData),
           !decoded.isEmpty {
            contacts = decoded.prefix(5).map { contact in
                ContactItem(
                    name: contact.name,
                    messages: 0,
                    calls: 0,
                    lastContact: localizationManager.localized("family_last_contact_recently"),
                    color: .successGreen
                )
            }
            return
        }
        
        if let savedData = UserDefaults.standard.data(forKey: "family_members_list"),
           let decoded = try? JSONDecoder().decode([FamilyMemberData].self, from: savedData),
           !decoded.isEmpty {
            contacts = decoded.prefix(5).map { member in
                ContactItem(
                    name: member.name,
                    messages: 0,
                    calls: 0,
                    lastContact: localizationManager.localized("family_last_contact_recently"),
                    color: .successGreen
                )
            }
            return
        }
        
        contacts = []
    }
}

struct ContactItem: Identifiable {
    let id: UUID
    let name: String
    let messages: Int
    let calls: Int
    let lastContact: String
    let color: Color
    
    init(id: UUID = UUID(), name: String, messages: Int, calls: Int, lastContact: String, color: Color) {
        self.id = id
        self.name = name
        self.messages = messages
        self.calls = calls
        self.lastContact = lastContact
        self.color = color
    }
}

// MARK: 6. Остальные настройки и просмотры

// MARK: Настройки времени

struct ScreenTimeSettingsModal: View {
    @Binding var isPresented: Bool
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    // Сохранение настроек в UserDefaults
    @AppStorage("screen_time_weekday_limit") private var weekdayLimit: Double = 120 // минуты
    @AppStorage("screen_time_weekend_limit") private var weekendLimit: Double = 180 // минуты
    @AppStorage("screen_time_is_weekday_selected") private var isWeekdaySelected = true
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("screen_time_settings_title"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.l) {
                // Выбор режима
                HStack(spacing: Spacing.m) {
                    Button(action: {
                        HapticFeedback.impact(.medium)
                        isWeekdaySelected = true
                        VisualLogger.shared.log(
                            "🔄 screen_time_mode = weekdays",
                            level: .info,
                            category: "ADVANCED.UI"
                        )
                    }) {
                        Text(localizationManager.localized("screen_time_weekdays"))
                            .font(.bodyBold)
                            .foregroundColor(isWeekdaySelected ? .white : .textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(Spacing.m)
                            .background(isWeekdaySelected ? Color.secondaryGold : Color.backgroundMedium.opacity(0.5))
                            .cornerRadius(CornerRadius.medium)
                    }
                    
                    Button(action: {
                        HapticFeedback.impact(.medium)
                        isWeekdaySelected = false
                        VisualLogger.shared.log(
                            "🔄 screen_time_mode = weekends",
                            level: .info,
                            category: "ADVANCED.UI"
                        )
                    }) {
                        Text(localizationManager.localized("screen_time_weekends"))
                            .font(.bodyBold)
                            .foregroundColor(!isWeekdaySelected ? .white : .textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(Spacing.m)
                            .background(!isWeekdaySelected ? Color.secondaryGold : Color.backgroundMedium.opacity(0.5))
                            .cornerRadius(CornerRadius.medium)
                    }
                }
                
                // Ползунок лимита
                VStack(alignment: .leading, spacing: Spacing.m) {
                    HStack {
                        Text(localizationManager.localized("screen_time_limit"))
                            .font(.bodyBold)
                            .foregroundColor(.textPrimary)
                        
                        Spacer()
                        
                        Text("\(Int(isWeekdaySelected ? weekdayLimit : weekendLimit)) \(localizationManager.localized("screen_time_limit_min"))")
                            .font(.bodyBold)
                            .foregroundColor(.secondaryGold)
                    }
                    
                    Slider(value: isWeekdaySelected ? $weekdayLimit : $weekendLimit, in: 30...480, step: 15) {
                        Text(localizationManager.localized("screen_time_limit"))
                    }
                    .tint(.secondaryGold)
                    
                    HStack {
                        Text("30 \(localizationManager.localized("screen_time_limit_min"))")
                            .font(.caption)
                            .foregroundColor(.textSecondary)
                        
                        Spacer()
                        
                        Text("8 \(localizationManager.localized("analytics_hour"))")
                            .font(.caption)
                            .foregroundColor(.textSecondary)
                    }
                }
                .padding(Spacing.m)
                .background(Color.backgroundMedium.opacity(0.3))
                .cornerRadius(CornerRadius.medium)
                
                // Рекомендации
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text("💡 \(localizationManager.localized("screen_time_recommendations"))")
                        .font(.bodyBold)
                        .foregroundColor(.secondaryGold)
                    
                    VStack(alignment: .leading, spacing: 6) {
                        Text(localizationManager.localized("screen_time_children_6_10"))
                            .font(.body)
                            .foregroundColor(.textSecondary)
                        
                        Text(localizationManager.localized("screen_time_teens"))
                            .font(.body)
                            .foregroundColor(.textSecondary)
                    }
                }
                .padding(Spacing.m)
                .background(Color.secondaryGold.opacity(0.1))
                .cornerRadius(CornerRadius.medium)
                
                Button(action: {
                    HapticFeedback.impact(.medium)
                    let activeMinutes = isWeekdaySelected ? weekdayLimit : weekendLimit
                    FamilyDefaultClock.persistScreenTimeLimitMinutes(activeMinutes)
                    VisualLogger.shared.log(
                        "✅ screen_time saved weekdays=\(Int(weekdayLimit))min weekends=\(Int(weekendLimit))min → summary",
                        level: .info,
                        category: "ADVANCED.UI"
                    )
                    isPresented = false
                }) {
                    Text(localizationManager.localized("screen_time_save"))
                        .font(.bodyBold)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(Spacing.m)
                        .background(Color.secondaryGold)
                        .cornerRadius(CornerRadius.medium)
                }
            }
        }
        .id("screen_time_settings_lang_\(localizationManager.currentLanguage.rawValue)")
        .onChange(of: weekdayLimit) { newValue in
            VisualLogger.shared.log(
                "🎚️ screen_time_weekday_limit = \(Int(newValue)) min",
                level: .info,
                category: "ADVANCED.UI"
            )
            FamilyDefaultClock.persistScreenTimeLimitMinutes(newValue)
        }
        .onChange(of: weekendLimit) { newValue in
            VisualLogger.shared.log(
                "🎚️ screen_time_weekend_limit = \(Int(newValue)) min",
                level: .info,
                category: "ADVANCED.UI"
            )
            if !isWeekdaySelected {
                FamilyDefaultClock.persistScreenTimeLimitMinutes(newValue)
            }
        }
        .withVisualLogger()
    }
}

struct ScheduleSettingsModal: View {
    @Binding var isPresented: Bool
    @EnvironmentObject private var localizationManager: LocalizationManager
    private let configurationService = ComponentConfigurationService.shared
    
    // ✅ Динамический DateFormatter – локаль зависит от языка приложения (для корректного отображения времени)
    private var timeFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        let lang = UserDefaults.standard.string(forKey: AppConfig.UserDefaultsKeys.appLanguage) ?? "ru"
        formatter.locale = Locale(identifier: lang == "ru" ? "ru_RU" : "en_US")
        return formatter
    }
    
    // Сохранение дат через TimeInterval в UserDefaults
    @AppStorage("schedule_weekday_start") private var weekdayStartInterval: Double = 0
    @AppStorage("schedule_weekday_end") private var weekdayEndInterval: Double = 0
    @AppStorage("schedule_weekend_start") private var weekendStartInterval: Double = 0
    @AppStorage("schedule_weekend_end") private var weekendEndInterval: Double = 0
    @AppStorage("schedule_is_weekday_selected") private var isWeekdaySelected = true
    
    // Вычисляемые свойства для работы с Date
    private var weekdayStart: Binding<Date> {
        Binding(
            get: {
                weekdayStartInterval == 0 ? Date() : Date(timeIntervalSince1970: weekdayStartInterval)
            },
            set: { weekdayStartInterval = $0.timeIntervalSince1970 }
        )
    }
    
    private var weekdayEnd: Binding<Date> {
        Binding(
            get: {
                weekdayEndInterval == 0 ? Date() : Date(timeIntervalSince1970: weekdayEndInterval)
            },
            set: { weekdayEndInterval = $0.timeIntervalSince1970 }
        )
    }
    
    private var weekendStart: Binding<Date> {
        Binding(
            get: {
                weekendStartInterval == 0 ? Date() : Date(timeIntervalSince1970: weekendStartInterval)
            },
            set: { weekendStartInterval = $0.timeIntervalSince1970 }
        )
    }
    
    private var weekendEnd: Binding<Date> {
        Binding(
            get: {
                weekendEndInterval == 0 ? Date() : Date(timeIntervalSince1970: weekendEndInterval)
            },
            set: { weekendEndInterval = $0.timeIntervalSince1970 }
        )
    }
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("schedule_settings_title"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.l) {
                // Выбор режима
                HStack(spacing: Spacing.m) {
                    Button(action: {
                        HapticFeedback.impact(.medium)
                        isWeekdaySelected = true
                    }) {
                        Text(localizationManager.localized("screen_time_weekdays"))
                            .font(.bodyBold)
                            .foregroundColor(isWeekdaySelected ? .white : .textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(Spacing.m)
                            .background(isWeekdaySelected ? Color.secondaryGold : Color.backgroundMedium.opacity(0.5))
                            .cornerRadius(CornerRadius.medium)
                    }
                    
                    Button(action: {
                        HapticFeedback.impact(.medium)
                        isWeekdaySelected = false
                    }) {
                        Text(localizationManager.localized("screen_time_weekends"))
                            .font(.bodyBold)
                            .foregroundColor(!isWeekdaySelected ? .white : .textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(Spacing.m)
                            .background(!isWeekdaySelected ? Color.secondaryGold : Color.backgroundMedium.opacity(0.5))
                            .cornerRadius(CornerRadius.medium)
                    }
                }
                
                // Время начала и окончания (светлая капсула – цифры читаемы на тёмном фоне)
                VStack(spacing: Spacing.m) {
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        Text(localizationManager.localized("schedule_access_from"))
                            .font(.bodyBold)
                            .foregroundColor(.textPrimary)
                        
                        FamilyHighContrastTimePicker(selection: isWeekdaySelected ? weekdayStart : weekendStart)
                    }
                    
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        Text(localizationManager.localized("schedule_access_to"))
                            .font(.bodyBold)
                            .foregroundColor(.textPrimary)
                        
                        FamilyHighContrastTimePicker(selection: isWeekdaySelected ? weekdayEnd : weekendEnd)
                    }
                }
                .padding(Spacing.m)
                .background(Color.backgroundMedium.opacity(0.3))
                .cornerRadius(CornerRadius.medium)
                
                Button(action: {
                    HapticFeedback.impact(.medium)
                    FamilyDefaultClock.persistScheduleSummary(
                        weekdayStart: weekdayStart.wrappedValue,
                        weekdayEnd: weekdayEnd.wrappedValue,
                        weekendStart: weekendStart.wrappedValue,
                        weekendEnd: weekendEnd.wrappedValue
                    )
                    print("✅ Schedule saved: weekdays \(timeFormatter.string(from: weekdayStart.wrappedValue)) - \(timeFormatter.string(from: weekdayEnd.wrappedValue)), weekends \(timeFormatter.string(from: weekendStart.wrappedValue)) - \(timeFormatter.string(from: weekendEnd.wrappedValue))")
                    Task {
                        await syncScheduleSettingsToServer()
                        await MainActor.run { isPresented = false }
                    }
                }) {
                    Text(localizationManager.localized("schedule_save"))
                        .font(.bodyBold)
            .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(Spacing.m)
                        .background(Color.secondaryGold)
                        .cornerRadius(CornerRadius.medium)
                }
            }
        }
        .id("schedule_settings_lang_\(localizationManager.currentLanguage.rawValue)")
        .onAppear {
            // Канон UI: будни 15:00–18:00, выходные 10:00–20:00 (не «сейчас»)
            if weekdayStartInterval == 0 {
                weekdayStartInterval = FamilyDefaultClock.timeInterval(hour: 15, minute: 0)
            }
            if weekdayEndInterval == 0 {
                weekdayEndInterval = FamilyDefaultClock.timeInterval(hour: 18, minute: 0)
            }
            if weekendStartInterval == 0 {
                weekendStartInterval = FamilyDefaultClock.timeInterval(hour: 10, minute: 0)
            }
            if weekendEndInterval == 0 {
                weekendEndInterval = FamilyDefaultClock.timeInterval(hour: 20, minute: 0)
            }
            FamilyDefaultClock.persistScheduleSummary(
                weekdayStart: weekdayStart.wrappedValue,
                weekdayEnd: weekdayEnd.wrappedValue,
                weekendStart: weekendStart.wrappedValue,
                weekendEnd: weekendEnd.wrappedValue
            )
        }
        .withVisualLogger()
    }

    @MainActor
    private func syncScheduleSettingsToServer() async {
        FamilyDefaultClock.persistScheduleSummary(
            weekdayStart: weekdayStart.wrappedValue,
            weekdayEnd: weekdayEnd.wrappedValue,
            weekendStart: weekendStart.wrappedValue,
            weekendEnd: weekendEnd.wrappedValue
        )
        let payload: [String: AnyCodable] = [
            "scheduleWeekdayStart": AnyCodable(weekdayStartInterval),
            "scheduleWeekdayEnd": AnyCodable(weekdayEndInterval),
            "scheduleWeekendStart": AnyCodable(weekendStartInterval),
            "scheduleWeekendEnd": AnyCodable(weekendEndInterval),
            "scheduleIsWeekdaySelected": AnyCodable(isWeekdaySelected)
        ]
        VisualLogger.shared.log(
            "🔵 ADVANCED.API schedule POST start",
            level: .info,
            category: "ADVANCED.API"
        )
        do {
            let existing = try? await configurationService.getConfiguration(for: "parental_control_bot")
            var merged = existing?.additionalSettings ?? [:]
            payload.forEach { merged[$0.key] = $0.value }
            let config = ComponentConfiguration(isEnabled: true, priority: .normal, additionalSettings: merged)
            try await configurationService.saveConfiguration(componentId: "parental_control_bot", configuration: config)
            VisualLogger.shared.log("✅ ADVANCED.API schedule POST ok", level: .info, category: "ADVANCED.API")
        } catch {
            VisualLogger.shared.log("❌ ADVANCED.API schedule POST failed: \(error.localizedDescription)", level: .error, category: "ADVANCED.API")
        }
    }
}

struct SleepTimeSettingsModal: View {
    @Binding var isPresented: Bool
    @EnvironmentObject private var localizationManager: LocalizationManager
    private let configurationService = ComponentConfigurationService.shared
    
    // ✅ Динамический DateFormatter – локаль зависит от языка приложения
    private var timeFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        let lang = UserDefaults.standard.string(forKey: AppConfig.UserDefaultsKeys.appLanguage) ?? "ru"
        formatter.locale = Locale(identifier: lang == "ru" ? "ru_RU" : "en_US")
        return formatter
    }
    
    // Сохранение дат через TimeInterval в UserDefaults
    @AppStorage("sleep_bedtime_start") private var bedtimeStartInterval: Double = 0
    @AppStorage("sleep_bedtime_end") private var bedtimeEndInterval: Double = 0
    @AppStorage("sleep_emergency_calls_enabled") private var isEmergencyCallsEnabled = true
    
    // Вычисляемые свойства для работы с Date
    private var bedtimeStart: Binding<Date> {
        Binding(
            get: {
                bedtimeStartInterval == 0 ? Date() : Date(timeIntervalSince1970: bedtimeStartInterval)
            },
            set: { bedtimeStartInterval = $0.timeIntervalSince1970 }
        )
    }
    
    private var bedtimeEnd: Binding<Date> {
        Binding(
            get: {
                bedtimeEndInterval == 0 ? Date() : Date(timeIntervalSince1970: bedtimeEndInterval)
            },
            set: { bedtimeEndInterval = $0.timeIntervalSince1970 }
        )
    }
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("bedtime_settings_title"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.l) {
                // Время сна (светлая капсула – цифры читаемы на тёмном фоне)
                VStack(spacing: Spacing.m) {
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        Text(localizationManager.localized("bedtime_block_from"))
                            .font(.bodyBold)
                            .foregroundColor(.textPrimary)
                        
                        FamilyHighContrastTimePicker(selection: bedtimeStart)
                    }
                    
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        Text(localizationManager.localized("bedtime_block_to"))
                            .font(.bodyBold)
                            .foregroundColor(.textPrimary)
                        
                        FamilyHighContrastTimePicker(selection: bedtimeEnd)
                    }
                }
                .padding(Spacing.m)
                .background(Color.backgroundMedium.opacity(0.3))
                .cornerRadius(CornerRadius.medium)
                
                // Экстренные вызовы
                FamilyContentBlockItem(
                    icon: "🆘",
                    title: localizationManager.localized("bedtime_emergency_calls"),
                    description: localizationManager.localized("bedtime_emergency_calls_desc"),
                    isEnabled: $isEmergencyCallsEnabled
                )
                
                Button(action: {
                    HapticFeedback.impact(.medium)
                    FamilyDefaultClock.persistBedtimeSummary(
                        start: bedtimeStart.wrappedValue,
                        end: bedtimeEnd.wrappedValue
                    )
                    print("✅ Bedtime saved: \(timeFormatter.string(from: bedtimeStart.wrappedValue)) - \(timeFormatter.string(from: bedtimeEnd.wrappedValue)), emergency calls \(isEmergencyCallsEnabled ? "ON" : "OFF")")
                    Task {
                        await syncSleepSettingsToServer()
                        await MainActor.run { isPresented = false }
                    }
                }) {
                    Text(localizationManager.localized("bedtime_save"))
                        .font(.bodyBold)
                .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(Spacing.m)
                        .background(Color.secondaryGold)
                        .cornerRadius(CornerRadius.medium)
                }
            }
        }
        .id("bedtime_settings_lang_\(localizationManager.currentLanguage.rawValue)")
        .onAppear {
            // Канон UI: сон 22:00–07:00 (не «сейчас»)
            if bedtimeStartInterval == 0 {
                bedtimeStartInterval = FamilyDefaultClock.timeInterval(hour: 22, minute: 0)
            }
            if bedtimeEndInterval == 0 {
                bedtimeEndInterval = FamilyDefaultClock.timeInterval(hour: 7, minute: 0)
            }
            FamilyDefaultClock.persistBedtimeSummary(
                start: bedtimeStart.wrappedValue,
                end: bedtimeEnd.wrappedValue
            )
        }
        .onChange(of: isEmergencyCallsEnabled) { newValue in
            VisualLogger.shared.log(
                "🔄 sleep_emergency_calls_enabled = \(newValue)",
                level: .info,
                category: "ADVANCED.UI"
            )
            print("✅ Emergency calls: \(newValue ? "ON" : "OFF")")
        }
        .withVisualLogger()
    }

    @MainActor
    private func syncSleepSettingsToServer() async {
        FamilyDefaultClock.persistBedtimeSummary(
            start: bedtimeStart.wrappedValue,
            end: bedtimeEnd.wrappedValue
        )
        let payload: [String: AnyCodable] = [
            "sleepBedtimeStart": AnyCodable(bedtimeStartInterval),
            "sleepBedtimeEnd": AnyCodable(bedtimeEndInterval),
            "sleepEmergencyCallsEnabled": AnyCodable(isEmergencyCallsEnabled)
        ]
        VisualLogger.shared.log(
            "🔵 ADVANCED.API sleep POST start",
            level: .info,
            category: "ADVANCED.API"
        )
        do {
            let existing = try? await configurationService.getConfiguration(for: "parental_control_bot")
            var merged = existing?.additionalSettings ?? [:]
            payload.forEach { merged[$0.key] = $0.value }
            let config = ComponentConfiguration(isEnabled: true, priority: .normal, additionalSettings: merged)
            try await configurationService.saveConfiguration(componentId: "parental_control_bot", configuration: config)
            VisualLogger.shared.log("✅ ADVANCED.API sleep POST ok", level: .info, category: "ADVANCED.API")
        } catch {
            VisualLogger.shared.log("❌ ADVANCED.API sleep POST failed: \(error.localizedDescription)", level: .error, category: "ADVANCED.API")
        }
    }
}

struct AppLimitsSettingsModal: View {
    @Binding var isPresented: Bool
    @EnvironmentObject private var localizationManager: LocalizationManager
    private let configurationService = ComponentConfigurationService.shared
    @State private var showChildScreenTimeSetup = false
    
    // Сохранение лимитов приложений в UserDefaults
    private let limitsKey = "app_limits_settings"
    
    // ✅ Динамический DateFormatter – локаль зависит от языка приложения
    private var timeFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        let lang = UserDefaults.standard.string(forKey: AppConfig.UserDefaultsKeys.appLanguage) ?? "ru"
        formatter.locale = Locale(identifier: lang == "ru" ? "ru_RU" : "en_US")
        return formatter
    }
    
    @State private var appLimits: [AppLimitItem] = []
    
    // Загрузка лимитов: bridge (tokenHash) + legacy name keys
    private func loadAppLimits() {
        let palette: [String: Color] = [
            "instagram": .purple, "tiktok": .black, "whatsapp": .green,
            "telegram": .blue, "youtube": .red, "vk": .blue,
            "discord": .indigo, "games": .pink
        ]
        let fromBridge = ScreenTimeAppLimitsBridge.loadRecords().map { rec in
            AppLimitItem(
                app: rec.displayName,
                limit: Double(rec.limitMinutes),
                color: palette[rec.displayName.lowercased()] ?? .secondaryGold,
                tokenHash: rec.tokenHash
            )
        }
        appLimits = fromBridge
        Task { @MainActor in
            var updated = appLimits
            for index in updated.indices {
                let app = updated[index].app
                let appKey = "app_\(app.lowercased().replacingOccurrences(of: " ", with: "_"))_time_limit"
                if UserDefaults.standard.object(forKey: appKey) != nil {
                    let savedLimit = UserDefaults.standard.double(forKey: appKey)
                    if savedLimit > 0 { updated[index].limit = savedLimit }
                }
                if updated[index].tokenHash == nil {
                    updated[index].tokenHash = ScreenTimeAppLimitsBridge.tokenHash(forDisplayName: app)
                }
            }
            appLimits = updated
        }
    }
    
    // Сохранение лимитов + tokenHash в App Group bridge
    private func saveAppLimits() {
        let records = appLimits.map {
            ScreenTimeAppLimitsBridge.Record(
                displayName: $0.app,
                limitMinutes: Int($0.limit),
                tokenHash: $0.tokenHash ?? ScreenTimeAppLimitsBridge.tokenHash(forDisplayName: $0.app)
            )
        }
        ScreenTimeAppLimitsBridge.saveRecords(records)
        let codable = appLimits.map {
            AppLimitItemCodable(app: $0.app, limit: $0.limit, colorHex: "", tokenHash: $0.tokenHash)
        }
        if let encoded = try? JSONEncoder().encode(codable) {
            UserDefaults.standard.set(encoded, forKey: limitsKey)
        }
    }
    
    // ✅ ИСПРАВЛЕНО: Автоматическое сохранение лимита для конкретного приложения
    private func saveAppLimitForApp(app: String, limit: Double) {
        // Сохраняем в UserDefaults с динамическим ключом для каждого приложения
        let appKey = "app_\(app.lowercased().replacingOccurrences(of: " ", with: "_"))_time_limit"
        UserDefaults.standard.set(limit, forKey: appKey)
        
        // Также обновляем общий массив и сохраняем его
        if let index = appLimits.firstIndex(where: { $0.app == app }) {
            appLimits[index].limit = limit
        }
        saveAppLimits()
        FamilyDefaultClock.persistAppLimitSummary(app: app, limitMinutes: limit)
        // Always visible in Xcode console (VisualLogger may be filtered out)
        let mins = Int(limit)
        print("🎚️ SCREEN_TIME app_limit saved: \(app) = \(mins) min/day key=\(appKey)")
        VisualLogger.shared.log(
            "🎚️ app_limit_\(app) = \(mins) min/day",
            level: .info,
            category: "SCREEN_TIME"
        )
    }
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("app_limits_title"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.m) {
                if !AppStoreBuildPolicy.allowsSystemFamilyControls {
                    Text(localizationManager.localized("screen_time_fc_gated_banner"))
                        .font(.caption)
                        .foregroundColor(.warningOrange)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(localizationManager.localized("app_limits_token_hint"))
                    .font(.caption)
                    .foregroundColor(.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(localizationManager.localized("app_limits_shield_parent_honesty"))
                    .font(.caption2)
                    .foregroundColor(.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if appLimits.allSatisfy({ $0.tokenHash == nil }) {
                    Text(localizationManager.localized("app_limits_unbound_honesty"))
                        .font(.caption2)
                        .foregroundColor(.warningOrange)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if ScreenTimeUsageStore.load()?.isStale == true {
                    Text(localizationManager.localized("screen_time_stats_stale"))
                        .font(.caption2)
                        .foregroundColor(.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Button {
                    showChildScreenTimeSetup = true
                } label: {
                    Text(localizationManager.localized("screen_time_parent_open_on_child"))
                        .font(.captionBold)
                        .foregroundColor(.secondaryGold)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                ForEach($appLimits) { $limit in
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        HStack {
                            Text(limit.app)
                                .font(.bodyBold)
                                .foregroundColor(.textPrimary)
                            
                            Spacer()
                            
                            if limit.tokenHash != nil {
                                Text("🔗")
                                    .font(.caption2)
                                    .accessibilityLabel(localizationManager.localized("app_limits_token_bound"))
                            }
                            
                            Text("\(Int(limit.limit)) \(localizationManager.localized("app_limits_min_per_day"))")
                                .font(.bodyBold)
                                .foregroundColor(.secondaryGold)
                        }
                        
                        // ✅ ИСПРАВЛЕНО: Используем Binding с автоматическим сохранением в UserDefaults
                        Slider(value: Binding(
                            get: { limit.limit },
                            set: { newValue in
                                limit.limit = newValue
                                // Автоматическое сохранение при изменении слайдера (локально; без API)
                                saveAppLimitForApp(app: limit.app, limit: newValue)
                            }
                        ), in: 5...120, step: 5) {
                            Text(limit.app)
                        }
                        .tint(limit.color)
                        
                        HStack {
                            Text(localizationManager.localized("app_limits_5_min"))
                                .font(.caption)
                                .foregroundColor(.textSecondary)
                            
                            Spacer()
                            
                            Text(localizationManager.localized("app_limits_2_hours"))
                                .font(.caption)
                                .foregroundColor(.textSecondary)
                        }
                    }
                    .padding(Spacing.m)
                    .background(Color.backgroundMedium.opacity(0.3))
                    .cornerRadius(CornerRadius.medium)
                }
                
                Button(action: {
                    HapticFeedback.impact(.medium)
                    saveAppLimits()
                    print("✅ App limits saved: \(appLimits.count) apps")
                    Task {
                        await syncAppLimitsToServer()
                        await MainActor.run { isPresented = false }
                    }
                }) {
                    Text(localizationManager.localized("app_limits_save_all"))
                        .font(.bodyBold)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(Spacing.m)
                        .background(Color.secondaryGold)
                        .cornerRadius(CornerRadius.medium)
                }
            }
        }
        .id("app_limits_lang_\(localizationManager.currentLanguage.rawValue)")
        .sheet(isPresented: $showChildScreenTimeSetup) {
            ChildScreenTimeSetupView()
                .environmentObject(localizationManager)
        }
        .onAppear {
            loadAppLimits()
        }
        .withVisualLogger()
    }

    @MainActor
    private func syncAppLimitsToServer() async {
        // Names + minutes only over the wire (token hashes stay on-device in App Group).
        let serializableLimits = appLimits.map { ["app": $0.app, "limit": $0.limit] as [String: Any] }
        let payload: [String: AnyCodable] = [
            "appLimits": AnyCodable(serializableLimits)
        ]
        VisualLogger.shared.log(
            "🔵 ADVANCED.API appLimits POST start count=\(appLimits.count)",
            level: .info,
            category: "ADVANCED.API"
        )
        do {
            let existing = try? await configurationService.getConfiguration(for: "parental_control_bot")
            var merged = existing?.additionalSettings ?? [:]
            payload.forEach { merged[$0.key] = $0.value }
            let config = ComponentConfiguration(isEnabled: true, priority: .normal, additionalSettings: merged)
            try await configurationService.saveConfiguration(componentId: "parental_control_bot", configuration: config)
            VisualLogger.shared.log("✅ ADVANCED.API appLimits POST ok", level: .info, category: "ADVANCED.API")
        } catch {
            VisualLogger.shared.log("❌ ADVANCED.API appLimits POST failed: \(error.localizedDescription)", level: .error, category: "ADVANCED.API")
        }
    }
}

// Вспомогательная структура для Codable
// AppLimit models moved to global APIModels.swift

// MARK: Геолокация

struct GeofencesSettingsModal: View {
    @Binding var isPresented: Bool
    /// S30 – optional prefill from map chips (home/school/work/other).
    var preferredNameKey: String? = nil
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    // Сохранение геозон в UserDefaults
    private let geofencesKey = "geofences_settings"
    
    @State private var geofences: [GeofenceItem] = []
    
    @State private var showAddForm = false
    @State private var newGeofenceName = ""
    @State private var newGeofenceAddress = ""
    @State private var newGeofenceRadius: Double = 100
    @State private var isResolvingPlace = false
    /// WAVE3 L6 – GPS pin from “use current location” (avoids geocode miss on coord fallback).
    @State private var pendingSetupCoordinate: CLLocationCoordinate2D? = nil
    /// L16 A3 – «Мои места для семьи»
    @State private var adultSelfShareEnabled = GeofenceAdultSelfShareStore.isEnabled
    @State private var showValidationAlert = false
    @State private var validationAlertMessage = ""
    @State private var placesConsentAccepted = GeofencePlacesConsentStore.hasAccepted
    @State private var placesNotificationStatusMessage: String?
    @State private var placesNotificationsAuthorized = false
    @StateObject private var addressSearch = PlaceAddressSearchCompleter()
    /// Avoid re-query after picking a suggestion (onChange would re-fire completer).
    @State private var suppressAddressSearchSync = false
    @ObservedObject private var locationManager = LocationManager.shared
    @State private var noShowSchedules: [GeofenceNoShowSchedule] = []
    @State private var showNoShowEditor = false
    @State private var noShowPlaceName = ""
    @State private var noShowTime = Calendar.current.date(
        bySettingHour: 8, minute: 30, second: 0, of: Date()
    ) ?? Date()
    /// Calendar weekday ints; default Mon–Fri (2…6)
    @State private var noShowWeekdays: Set<Int> = [2, 3, 4, 5, 6]
    /// Grace after expected time before soft push (15 or 30).
    @State private var noShowGraceMinutes: Int = 15
    @State private var editingNoShowId: UUID?

    private var noShowPlacePresets: [String] {
        let fromGeofences = geofences.map(\.name)
        let presets = [
            localizationManager.localized("geofences_home"),
            localizationManager.localized("geofences_school"),
            localizationManager.localized("geofence_noshow_place_friends"),
            localizationManager.localized("geofence_noshow_place_club"),
            localizationManager.localized("geofence_noshow_place_disco"),
            localizationManager.localized("geofence_noshow_place_custom")
        ]
        var seen = Set<String>()
        return (fromGeofences + presets).filter { seen.insert($0).inserted }
    }

    // Загрузка геозон из UserDefaults – без демо «ул. Ленина / Пушкина»
    private func loadGeofences() {
        placesConsentAccepted = GeofencePlacesConsentStore.hasAccepted
        noShowSchedules = GeofenceNoShowMonitor.loadSchedules()
        if let data = UserDefaults.standard.data(forKey: geofencesKey),
           let decoded = try? JSONDecoder().decode([GeofenceItemCodable].self, from: data) {
            let mapped = decoded.map {
                GeofenceItem(id: $0.id, name: $0.name, address: $0.address, radius: $0.radius, isActive: $0.isActive)
            }
            let real = mapped.filter {
                !GeofenceGeocodingService.isDemoPlaceholderAddress($0.address, localization: localizationManager)
            }
            geofences = real
            // Persist cleanup if we stripped demo seeds
            if real.count != mapped.count {
                saveGeofences()
            }
        } else {
            geofences = []
        }
    }
    
    // Сохранение геозон в UserDefaults
    private func saveGeofences() {
        guard GeofencePlacesConsentStore.hasAccepted else { return }
        let codable = geofences.map {
            GeofenceItemCodable(id: $0.id, name: $0.name, address: $0.address, radius: $0.radius, isActive: $0.isActive)
        }
        if let encoded = try? JSONEncoder().encode(codable) {
            UserDefaults.standard.set(encoded, forKey: geofencesKey)
        }
        Task { @MainActor in
            await GeofenceMonitoringBootstrap.reloadIfNeeded(
                locationManager: locationManager,
                requestAlwaysUpgrade: false
            )
        }
    }

    private func acceptPlacesConsent() {
        GeofencePlacesConsentStore.accept()
        placesConsentAccepted = true
        HapticFeedback.notification(.success)
        // L12 progressive: When In Use first, then Always explain card (not silent Always).
        switch locationManager.authorizationStatus {
        case .notDetermined:
            locationManager.requestAuthorization(always: false)
        case .authorizedWhenInUse, .authorizedAlways:
            break
        case .denied, .restricted:
            break
        default:
            break
        }
        // W5: APNs / local banners need notification permission too.
        Task { @MainActor in
            _ = await NotificationManager.shared.requestAuthorizationIfNeeded()
        }
        saveGeofences()
        GeofenceNoShowMonitor.resyncCalendarTriggers()
    }

    private func placeStatusText(for item: GeofenceItem) -> String {
        let key = GeofenceMonitoringBootstrap.placeStatusKey(
            for: item,
            locationManager: locationManager
        )
        return localizationManager.localized(key)
    }

    /// F8 quick chip: open add form prefilled with home/school if missing.
    private func frequentPlaceChip(titleKey: String, name: String) -> some View {
        let exists = geofences.contains {
            $0.name.caseInsensitiveCompare(name) == .orderedSame
        }
        return Button {
            if exists {
                HapticFeedback.selection()
                return
            }
            newGeofenceName = name
            newGeofenceAddress = ""
            newGeofenceRadius = 100
            pendingSetupCoordinate = nil
            showAddForm = true
            HapticFeedback.impact(.light)
        } label: {
            Text(localizationManager.localized(titleKey))
                .font(.caption.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundColor(exists ? .textSecondary : .secondaryGold)
                .padding(.horizontal, Spacing.s)
                .padding(.vertical, Spacing.s)
                .frame(maxWidth: .infinity)
                .background(Color.white.opacity(exists ? 0.06 : 0.12))
                .cornerRadius(CornerRadius.medium)
        }
        .buttonStyle(.plain)
        .disabled(exists)
        .accessibilityIdentifier("pay_pains_frequent_\(titleKey)")
    }
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("geofences_title"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.m) {
                if placesConsentAccepted && geofences.isEmpty && !showAddForm {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(localizationManager.localized("map_places_frequent_title"))
                            .font(.bodyBold)
                            .foregroundColor(.textPrimary)
                        Text(localizationManager.localized("map_places_frequent_empty"))
                            .font(.caption)
                            .foregroundColor(.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(localizationManager.localized("geofences_empty_body"))
                            .font(.caption)
                            .foregroundColor(.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(Spacing.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.10))
                    .cornerRadius(CornerRadius.medium)
                    .accessibilityIdentifier("geofences_empty_state")
                }

                // geo-04 – согласие: уведомления о местах, не слежка
                if !placesConsentAccepted {
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        Text(localizationManager.localized("geofence_consent_title"))
                            .font(.bodyBold)
                            .foregroundColor(.textPrimary)
                        Text(localizationManager.localized("geofence_consent_body"))
                            .font(.caption)
                            .foregroundColor(.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button(action: acceptPlacesConsent) {
                            Text(localizationManager.localized("geofence_consent_accept"))
                                .font(.bodyBold)
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, Spacing.s)
                                .background(Color.primaryBlue)
                                .cornerRadius(CornerRadius.medium)
                        }
                        .accessibilityIdentifier("geofence_places_consent_accept")
                    }
                    .padding(Spacing.m)
                    .background(Color.backgroundMedium.opacity(0.35))
                    .cornerRadius(CornerRadius.medium)
                }

                // L16 A3 – взрослый: «Мои места для семьи»
                if placesConsentAccepted {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Toggle(isOn: $adultSelfShareEnabled) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(localizationManager.localized("geofence_adult_share_title"))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(.textPrimary)
                                Text(localizationManager.localized("geofence_adult_share_body"))
                                    .font(.caption)
                                    .foregroundColor(.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .tint(.secondaryGold)
                        .accessibilityIdentifier("geofence_adult_self_share")
                        .onChange(of: adultSelfShareEnabled) { on in
                            GeofenceAdultSelfShareStore.setEnabled(on)
                            Task {
                                await GeofenceMonitoringBootstrap.reloadIfNeeded(
                                    locationManager: locationManager,
                                    requestAlwaysUpgrade: false
                                )
                            }
                        }
                    }
                    .padding(Spacing.m)
                    .background(Color.white.opacity(0.10))
                    .cornerRadius(CornerRadius.medium)
                }

                // WAVE3 G – Срочный сигнал семье + D1 Critical Alerts
                if AppStoreBuildPolicy.allowsHealthKitIntegration {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Toggle(isOn: Binding(
                            get: { FamilyUrgentSignalService.shared.isOptedIn },
                            set: { FamilyUrgentSignalService.shared.isOptedIn = $0 }
                        )) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(localizationManager.localized("family_urgent_signal_toggle"))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(.textPrimary)
                                Text(localizationManager.localized("family_urgent_signal_toggle_footer"))
                                    .font(.caption)
                                    .foregroundColor(.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .tint(.secondaryGold)
                        .accessibilityIdentifier("family_urgent_signal_toggle")

                        if AppStoreBuildPolicy.allowsCriticalAlerts {
                            Toggle(isOn: Binding(
                                get: { FamilyCriticalAlertsService.shared.isOptedIn },
                                set: { newValue in
                                    Task {
                                        await FamilyCriticalAlertsService.shared.setOptedIn(newValue)
                                    }
                                }
                            )) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(localizationManager.localized("family_critical_alerts_toggle"))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(.textPrimary)
                                    Text(localizationManager.localized("family_critical_alerts_footer"))
                                        .font(.caption)
                                        .foregroundColor(.textSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .tint(.secondaryGold)
                            .accessibilityIdentifier("family_critical_alerts_toggle")

                            if let hint = FamilyCriticalAlertsService.shared.lastStatusMessage, !hint.isEmpty {
                                Text(hint)
                                    .font(.caption2)
                                    .foregroundColor(.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        Button {
                            HapticFeedback.notification(.warning)
                            Task {
                                await FamilyUrgentSignalService.shared.sendUrgentSignal(reason: "manual")
                            }
                        } label: {
                            Text(localizationManager.localized("family_urgent_signal_send_now"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, Spacing.s)
                                .background(Color.red.opacity(0.85))
                                .cornerRadius(CornerRadius.medium)
                        }
                        .accessibilityIdentifier("family_urgent_signal_send")
                    }
                    .padding(Spacing.m)
                    .background(Color.white.opacity(0.10))
                    .cornerRadius(CornerRadius.medium)
                }

                // Существующие геозоны
                ForEach($geofences) { $geofence in
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        HStack {
                            Text(geofence.name)
                                .font(.bodyBold)
                                .foregroundColor(.textPrimary)
                            
                            Spacer()
                            
                            Button(action: {
                                HapticFeedback.impact(.medium)
                                VisualLogger.shared.log(
                                    "🗑️ geofence_remove name=\(geofence.name)",
                                    level: .info,
                                    category: "PARENTAL.UI"
                                )
                                geofences.removeAll { $0.id == geofence.id }
                                saveGeofences()
                            }) {
                                Image(systemName: "trash")
                                    .font(.body)
                                    .foregroundColor(.dangerRed)
                            }
                        }
                        
                        Text(geofence.address)
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(.textPrimary)
                            .lineLimit(3)
                            .minimumScaleFactor(0.85)
                            .fixedSize(horizontal: false, vertical: true)

                        Text(placeStatusText(for: geofence))
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondaryGold)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("geofence_place_status")
                        
                        HStack {
                            Text(localizationManager.localized("geofences_radius"))
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.9))
                            
                            Text("\(Int(geofence.radius)) \(localizationManager.localized("geofences_radius_m"))")
                                .font(.caption)
                                .foregroundColor(.secondaryGold)
                                .fontWeight(.semibold)
                        }
                    }
                    .padding(Spacing.m)
                    .background(Color.white.opacity(0.12))
                    .cornerRadius(CornerRadius.medium)
                }

                if placesConsentAccepted {
                    familyPathChecklistCard
                }

                // F8 / S30: частые точки – дом/школа/работа/другое + адресный поиск в форме
                if placesConsentAccepted,
                   locationManager.authorizationStatus == .authorizedAlways
                    || locationManager.authorizationStatus == .authorizedWhenInUse {
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        Text(localizationManager.localized("map_places_frequent_title"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.textPrimary)
                        Text(localizationManager.localized("pay_pains_frequent_places_body"))
                            .font(.caption)
                            .foregroundColor(.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: Spacing.s) {
                            frequentPlaceChip(
                                titleKey: "map_places_suggest_home",
                                name: localizationManager.localized("map_places_suggest_home")
                            )
                            frequentPlaceChip(
                                titleKey: "map_places_suggest_school",
                                name: localizationManager.localized("map_places_suggest_school")
                            )
                            frequentPlaceChip(
                                titleKey: "map_places_suggest_work",
                                name: localizationManager.localized("map_places_suggest_work")
                            )
                            frequentPlaceChip(
                                titleKey: "map_places_suggest_other",
                                name: localizationManager.localized("map_places_suggest_other")
                            )
                        }
                    }
                    .padding(Spacing.m)
                    .background(Color.white.opacity(0.10))
                    .cornerRadius(CornerRadius.medium)
                    .accessibilityIdentifier("pay_pains_frequent_places")
                }

                if placesConsentAccepted, let status = placesNotificationStatusMessage {
                    Text(status)
                        .font(.caption)
                        .foregroundColor(.secondaryGold)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, Spacing.m)
                        .accessibilityIdentifier("geofence_notifications_status")
                }
                
                // Форма добавления
                if showAddForm {
                    VStack(spacing: Spacing.m) {
                        // Кастомный placeholder: SwiftUI `prompt` на dark часто остаётся tertiary/нечитаемым.
                        ZStack(alignment: .leading) {
                            if newGeofenceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Text(localizationManager.localized("map_places_name_placeholder"))
                                    .font(.body)
                                    .foregroundColor(Color.textTertiary)
                            }
                            TextField("", text: $newGeofenceName)
                                .font(.body)
                                .textFieldStyle(.plain)
                                .foregroundColor(Color.shyamInk)
                                .accentColor(.secondaryGold)
                        }
                        .padding(Spacing.m)
                        .background(Color.shyamMoon)
                        .overlay(
                            RoundedRectangle(cornerRadius: CornerRadius.medium)
                                .stroke(Color.secondaryGold.opacity(0.45), lineWidth: 1)
                        )
                        .cornerRadius(CornerRadius.medium)
                        
                        // S30 – адрес + MKLocalSearchCompleter подсказки
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            ZStack(alignment: .topLeading) {
                                if newGeofenceAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    Text(localizationManager.localized("map_places_search_placeholder"))
                                        .font(.body)
                                        .foregroundColor(Color.textTertiary)
                                        .padding(.top, 8)
                                        .padding(.leading, 5)
                                }
                                TextEditor(text: $newGeofenceAddress)
                                    .font(.body)
                                    .foregroundColor(Color.shyamInk)
                                    .accentColor(.secondaryGold)
                                    .frame(minHeight: 64)
                                    .wellnessScrollContentBackgroundHidden()
                                    .background(Color.clear)
                                    .onChange(of: newGeofenceAddress) { newValue in
                                        guard !suppressAddressSearchSync else { return }
                                        addressSearch.query = newValue
                                    }
                            }
                            .padding(.horizontal, Spacing.m - 4)
                            .padding(.vertical, Spacing.s)
                            .background(Color.shyamMoon)
                            .overlay(
                                RoundedRectangle(cornerRadius: CornerRadius.medium)
                                    .stroke(Color.secondaryGold.opacity(0.45), lineWidth: 1)
                            )
                            .cornerRadius(CornerRadius.medium)

                            let trimmedQuery = newGeofenceAddress.trimmingCharacters(in: .whitespacesAndNewlines)
                            if trimmedQuery.count < 2 {
                                Text(localizationManager.localized("map_places_search_hint"))
                                    .font(.caption)
                                    .foregroundColor(.textSecondary)
                            } else if addressSearch.appearsOffline {
                                Text(localizationManager.localized("map_places_search_offline"))
                                    .font(.caption)
                                    .foregroundColor(.dangerRed)
                            } else if !addressSearch.isSearching && addressSearch.results.isEmpty {
                                Text(localizationManager.localized("map_places_search_empty"))
                                    .font(.caption)
                                    .foregroundColor(.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            if !addressSearch.results.isEmpty {
                                let suggestions = Array(addressSearch.results.prefix(6))
                                VStack(spacing: 0) {
                                    ForEach(Array(suggestions.enumerated()), id: \.offset) { index, completion in
                                        Button {
                                            Task { await selectAddressSuggestion(completion) }
                                        } label: {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(completion.title)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundColor(Color.shyamInk)
                                                    .multilineTextAlignment(.leading)
                                                if !completion.subtitle.isEmpty {
                                                    Text(completion.subtitle)
                                                        .font(.caption)
                                                        .foregroundColor(Color.textTertiary)
                                                        .multilineTextAlignment(.leading)
                                                }
                                            }
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.horizontal, Spacing.m)
                                            .padding(.vertical, Spacing.s)
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(isResolvingPlace)
                                        if index < suggestions.count - 1 {
                                            Divider().background(Color.secondaryGold.opacity(0.25))
                                        }
                                    }
                                }
                                .background(Color.shyamMoon.opacity(0.95))
                                .overlay(
                                    RoundedRectangle(cornerRadius: CornerRadius.medium)
                                        .stroke(Color.secondaryGold.opacity(0.35), lineWidth: 1)
                                )
                                .cornerRadius(CornerRadius.medium)
                                .accessibilityIdentifier("map_places_search_suggestions")
                            }
                        }

                        Button {
                            Task { await fillAddressFromCurrentLocation() }
                        } label: {
                            HStack(spacing: Spacing.xs) {
                                Image(systemName: "location.fill")
                                Text(localizationManager.localized("map_places_use_map_pin"))
                                    .font(.caption.weight(.bold))
                            }
                            .foregroundColor(.secondaryGold)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .disabled(isResolvingPlace)
                        .accessibilityIdentifier("geofences_use_current_location")
                        
                        VStack(alignment: .leading, spacing: Spacing.s) {
                            HStack {
                                Text(localizationManager.localized("geofences_radius"))
                                    .font(.bodyBold)
                                    .foregroundColor(.white)
                                
                                Spacer()
                                
                                Text("\(Int(newGeofenceRadius)) \(localizationManager.localized("geofences_radius_m"))")
                                    .font(.bodyBold)
                                    .foregroundColor(.secondaryGold)
                            }
                            
                            Slider(value: $newGeofenceRadius, in: 80...500, step: 10) {
                                Text(localizationManager.localized("geofences_radius"))
                            }
                            .tint(.secondaryGold)
                            .onChange(of: newGeofenceRadius) { newValue in
                                print("GEOFENCE_RADIUS_UI value=\(Int(newValue))")
                                VisualLogger.shared.log(
                                    "🎚️ geofence_radius = \(Int(newValue)) m",
                                    level: .info,
                                    category: "PARENTAL.UI"
                                )
                            }
                        }
                        .padding(Spacing.m)
                        .background(Color.backgroundMedium.opacity(0.3))
                        .cornerRadius(CornerRadius.medium)
                        
                        HStack(spacing: Spacing.m) {
                            Button(action: {
                                HapticFeedback.impact(.medium)
                                showAddForm = false
                                addressSearch.reset()
                                pendingSetupCoordinate = nil
                            }) {
                                Text(localizationManager.localized("edit_profile_cancel"))
                                    .font(.body.weight(.semibold))
                                    .foregroundColor(Color.white.opacity(0.88))
                                    .frame(maxWidth: .infinity)
                                    .padding(Spacing.m)
                                    .background(Color.white.opacity(0.14))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: CornerRadius.medium)
                                            .stroke(Color.white.opacity(0.35), lineWidth: 1)
                                    )
                                    .cornerRadius(CornerRadius.medium)
                            }
                            .disabled(isResolvingPlace)
                            
                            Button(action: {
                                Task { await addGeofenceWithResolvedCoords() }
                            }) {
                                Text(
                                    localizationManager.localized(
                                        isResolvingPlace ? "geofences_resolving_coords" : "map_places_save_cta"
                                    )
                                )
                                    .font(.bodyBold)
            .foregroundColor(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(Spacing.m)
                                    .background(Color.secondaryGold)
                                    .cornerRadius(CornerRadius.medium)
                            }
                            .disabled(isResolvingPlace)
                        }
                    }
                    .padding(Spacing.m)
                    .background(Color.secondaryGold.opacity(0.1))
                    .cornerRadius(CornerRadius.medium)
                } else if placesConsentAccepted {
                    Button(action: {
                        HapticFeedback.impact(.medium)
                        showAddForm = true
                    }) {
                        HStack {
                            Image(systemName: "plus.circle.fill")
                                .font(.body)
                                .foregroundColor(.secondaryGold)
                            
                            Text(localizationManager.localized("geofences_add_geofence"))
                                .font(.bodyBold)
                                .foregroundColor(.secondaryGold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(Spacing.m)
                        .background(Color.secondaryGold.opacity(0.2))
                        .cornerRadius(CornerRadius.medium)
                        .overlay(
                            RoundedRectangle(cornerRadius: CornerRadius.medium)
                                .stroke(Color.secondaryGold.opacity(0.5), lineWidth: 1)
                        )
                    }
                }

                // geo-02 – No Show: место + время + дни
                if placesConsentAccepted {
                    noShowSection
                }
            }
        }
        .id("geofences_lang_\(localizationManager.currentLanguage.rawValue)")
        .onAppear {
            loadGeofences()
            adultSelfShareEnabled = GeofenceAdultSelfShareStore.isEnabled
            GeofenceNoShowMonitor.checkDue(localization: localizationManager)
            GeofenceNoShowMonitor.resyncCalendarTriggers()
            applyPreferredNameIfNeeded()
            Task {
                await GeofenceMonitoringBootstrap.reloadIfNeeded(
                    locationManager: locationManager,
                    requestAlwaysUpgrade: false
                )
            }
        }
        .alert(localizationManager.localized("family_validation_check_fields"), isPresented: $showValidationAlert) {
            Button(localizationManager.currentLanguage == .russian ? "OK" : "OK", role: .cancel) {}
        } message: {
            Text(validationAlertMessage)
        }
        .withVisualLogger()
    }

    /// Three plain checks + Settings / notifications links (no English “Always”).
    private var familyPathChecklistCard: some View {
        let locationOK = locationManager.authorizationStatus == .authorizedAlways
        return VStack(alignment: .leading, spacing: Spacing.s) {
            Text(localizationManager.localized("family_path_checklist_title"))
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.textPrimary)
            Text(localizationManager.localized("family_path_checklist_subtitle"))
                .font(.caption)
                .foregroundColor(.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            familyPathCheckRow(
                done: locationOK,
                title: localizationManager.localized("family_path_check_location"),
                cta: localizationManager.localized(
                    locationManager.authorizationStatus == .authorizedWhenInUse
                        ? "geofence_always_button_allow"
                        : "family_path_check_location_cta"
                ),
                accessibilityId: "family_path_check_location"
            ) {
                if locationManager.authorizationStatus == .authorizedWhenInUse {
                    locationManager.requestAlwaysUpgradeIfEligible()
                } else if locationManager.authorizationStatus == .notDetermined {
                    locationManager.requestAuthorization(always: false)
                } else if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }

            familyPathCheckRow(
                done: placesNotificationsAuthorized,
                title: localizationManager.localized("family_path_check_notifications"),
                cta: localizationManager.localized("family_path_check_notifications_cta"),
                accessibilityId: "geofence_why_no_push_enable"
            ) {
                Task { @MainActor in
                    await enablePlacesNotificationsFromChecklist()
                }
            }

            HStack(alignment: .top, spacing: Spacing.s) {
                Image(systemName: "circle")
                    .font(.caption.weight(.bold))
                    .foregroundColor(.textTertiary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(localizationManager.localized("family_path_check_internet"))
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.textPrimary)
                    Text(localizationManager.localized("family_path_check_internet_hint"))
                        .font(.caption2)
                        .foregroundColor(.textSecondary)
                }
            }
            .accessibilityIdentifier("family_path_check_internet")

            if locationManager.authorizationStatus != .authorizedAlways {
                Text(localizationManager.localized("geofence_always_teen_body"))
                    .font(.caption2)
                    .foregroundColor(.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("geofence_always_teen_body")
            }
        }
        .padding(Spacing.m)
        .background(Color.secondaryGold.opacity(0.12))
        .cornerRadius(CornerRadius.medium)
        .accessibilityIdentifier("family_path_checklist")
        .task {
            await refreshPlacesNotificationCheckmark()
        }
    }

    private func familyPathCheckRow(
        done: Bool,
        title: String,
        cta: String,
        accessibilityId: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .top, spacing: Spacing.s) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.caption.weight(.bold))
                .foregroundColor(done ? .secondaryGold : .textTertiary)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if !done {
                    Button(action: action) {
                        Text(cta)
                            .font(.caption.weight(.bold))
                            .foregroundColor(.secondaryGold)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(accessibilityId)
                }
            }
        }
    }

    @MainActor
    private func enablePlacesNotificationsFromChecklist() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            let granted = await NotificationManager.shared.requestAuthorization()
            placesNotificationStatusMessage = localizationManager.localized(
                granted ? "geofence_notifications_enabled_now" : "geofence_notifications_permission_denied"
            )
            if granted {
                ToastManager.shared.showSuccess(localizationManager.localized("geofence_notifications_enabled_now"))
            }
        case .denied:
            placesNotificationStatusMessage = localizationManager.localized("geofence_notifications_open_settings_hint")
            if let url = URL(string: UIApplication.openSettingsURLString) {
                _ = await UIApplication.shared.open(url)
            }
        default:
            placesNotificationStatusMessage = localizationManager.localized("geofence_notifications_already_on")
            ToastManager.shared.showSuccess(
                localizationManager.localized("geofence_notifications_already_on")
            )
        }
        await refreshPlacesNotificationCheckmark()
    }

    @MainActor
    private func refreshPlacesNotificationCheckmark() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        placesNotificationsAuthorized = (settings.authorizationStatus == .authorized
            || settings.authorizationStatus == .provisional
            || settings.authorizationStatus == .ephemeral)
    }

    private func applyPreferredNameIfNeeded() {
        guard placesConsentAccepted,
              let key = preferredNameKey,
              !key.isEmpty else { return }
        if key == "map_places_suggest_other" {
            newGeofenceName = ""
        } else {
            newGeofenceName = localizationManager.localized(key)
        }
        newGeofenceAddress = ""
        newGeofenceRadius = 100
        pendingSetupCoordinate = nil
        addressSearch.reset()
        showAddForm = true
    }

    /// S30 – pick Apple Maps suggestion → real address + pin for save.
    @MainActor
    private func selectAddressSuggestion(_ completion: MKLocalSearchCompletion) async {
        isResolvingPlace = true
        defer { isResolvingPlace = false }
        do {
            let resolved = try await addressSearch.resolve(completion)
            suppressAddressSearchSync = true
            newGeofenceAddress = resolved.address
            pendingSetupCoordinate = resolved.coordinate
            if newGeofenceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                newGeofenceName = resolved.title
            }
            addressSearch.clearResults()
            addressSearch.query = ""
            HapticFeedback.notification(.success)
            VisualLogger.shared.log(
                "✅ place_completer_pick title=\(resolved.title)",
                level: .info,
                category: "PARENTAL.UI"
            )
            DispatchQueue.main.async {
                suppressAddressSearchSync = false
            }
        } catch {
            validationAlertMessage = localizationManager.localized("geofences_geocode_failed")
            showValidationAlert = true
        }
    }

    /// WAVE3 L6 – geocode (or refuse) before save; no silent places without coords.
    @MainActor
    private func addGeofenceWithResolvedCoords() async {
        HapticFeedback.impact(.medium)
        let trimmedName = newGeofenceName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAddress = newGeofenceAddress.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedName.isEmpty, !trimmedAddress.isEmpty else {
            print("GEOFENCE_SAVE_FAIL reason=name_or_address_empty")
            validationAlertMessage = localizationManager.localized("geofences_name_address_required")
            showValidationAlert = true
            return
        }
        guard !GeofenceGeocodingService.isDemoPlaceholderAddress(trimmedAddress, localization: localizationManager) else {
            print("GEOFENCE_SAVE_FAIL reason=demo_placeholder_address")
            validationAlertMessage = localizationManager.localized("geofences_demo_address_blocked")
            showValidationAlert = true
            return
        }

        isResolvingPlace = true
        defer { isResolvingPlace = false }

        let clampedRadius = max(80, newGeofenceRadius)
        let item = GeofenceItem(name: trimmedName, address: trimmedAddress, radius: clampedRadius)
        do {
            let center: CLLocationCoordinate2D
            if let pinned = pendingSetupCoordinate {
                GeofenceGeocodingService.shared.storeCoordinate(pinned, for: item)
                center = pinned
            } else {
                center = try await GeofenceGeocodingService.shared.resolveAndStore(for: item)
            }
            geofences.append(item)
            GeofencePlacesCloudSync.upsertPlace(
                item,
                latitude: center.latitude,
                longitude: center.longitude
            )
            print(
                "GEOFENCE_SAVE_OK name=\(trimmedName) radius=\(Int(clampedRadius)) lat=\(center.latitude) lon=\(center.longitude)"
            )
            VisualLogger.shared.log(
                "➕ geofence_add name=\(trimmedName) radius=\(Int(clampedRadius)) lat=\(center.latitude)",
                level: .info,
                category: "PARENTAL.UI"
            )
            newGeofenceName = ""
            newGeofenceAddress = ""
            newGeofenceRadius = 100
            pendingSetupCoordinate = nil
            addressSearch.reset()
            showAddForm = false
            saveGeofences()
        } catch {
            print("GEOFENCE_SAVE_FAIL reason=geocode_failed name=\(trimmedName)")
            validationAlertMessage = localizationManager.localized("geofences_geocode_failed")
            showValidationAlert = true
            VisualLogger.shared.log(
                "⚠️ geofence_geocode_failed name=\(trimmedName)",
                level: .warning,
                category: "PARENTAL.UI"
            )
        }
    }

    /// WAVE3 L6/L14 – pin from current GPS with precise accuracy for setup only.
    @MainActor
    private func fillAddressFromCurrentLocation() async {
        isResolvingPlace = true
        defer { isResolvingPlace = false }
        do {
            if locationManager.authorizationStatus == .notDetermined {
                locationManager.requestAuthorization(always: false)
            }
            let location = try await locationManager.getCurrentLocationForPlaceSetup()
            pendingSetupCoordinate = location.coordinate
            suppressAddressSearchSync = true
            if let line = await GeofenceGeocodingService.shared.reverseGeocodeAddressLine(for: location) {
                newGeofenceAddress = line
            } else {
                newGeofenceAddress = String(
                    format: localizationManager.localized("geofences_coords_fallback_fmt"),
                    location.coordinate.latitude,
                    location.coordinate.longitude
                )
            }
            addressSearch.clearResults()
            addressSearch.query = ""
            if newGeofenceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                newGeofenceName = localizationManager.localized("geofences_current_place_name")
            }
            HapticFeedback.notification(.success)
            DispatchQueue.main.async {
                suppressAddressSearchSync = false
            }
        } catch {
            validationAlertMessage = localizationManager.localized("geofences_current_location_failed")
            showValidationAlert = true
        }
    }

    @ViewBuilder
    private var noShowSection: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(localizationManager.localized("geofence_noshow_section_title"))
                .font(.bodyBold)
                .foregroundColor(.textPrimary)
            Text(localizationManager.localized("geofence_noshow_section_hint"))
                .font(.caption)
                .foregroundColor(.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(localizationManager.localized("geofence_noshow_roles_hint"))
                .font(.caption2)
                .foregroundColor(.textSecondary.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)

            ForEach(noShowSchedules) { schedule in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(schedule.placeName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.textPrimary)
                        Text(
                            String(
                                format: "%02d:%02d · +%d %@",
                                schedule.hour,
                                schedule.minute,
                                schedule.graceMinutes,
                                localizationManager.currentLanguage == .russian ? "мин" : "min"
                            )
                        )
                            .font(.caption)
                            .foregroundColor(.textPrimary.opacity(0.85))
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { schedule.enabled },
                        set: { newValue in
                            if let idx = noShowSchedules.firstIndex(where: { $0.id == schedule.id }) {
                                noShowSchedules[idx].enabled = newValue
                                GeofenceNoShowMonitor.saveSchedules(noShowSchedules)
                            }
                        }
                    ))
                    .labelsHidden()
                }
                .padding(Spacing.s)
                .background(Color.white.opacity(0.12))
                .cornerRadius(CornerRadius.medium)
                .contentShape(Rectangle())
                .onTapGesture {
                    beginEditNoShow(schedule)
                }
                .contextMenu {
                    Button(role: .destructive) {
                        noShowSchedules.removeAll { $0.id == schedule.id }
                        GeofenceNoShowMonitor.saveSchedules(noShowSchedules)
                    } label: {
                        Label(localizationManager.localized("common_delete"), systemImage: "trash")
                    }
                }
            }

            if showNoShowEditor {
                noShowEditorForm
            } else {
                Button {
                    HapticFeedback.impact(.light)
                    beginAddNoShow()
                } label: {
                    Label(localizationManager.localized("geofence_noshow_add"), systemImage: "clock.badge.exclamationmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.secondaryGold)
                }
                .accessibilityIdentifier("geofence_noshow_add")
            }
        }
        .padding(Spacing.m)
        .background(Color.white.opacity(0.08))
        .cornerRadius(CornerRadius.medium)
    }

    @ViewBuilder
    private var noShowEditorForm: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(localizationManager.localized("geofence_noshow_pick_place"))
                .font(.caption.weight(.semibold))
                .foregroundColor(.textPrimary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.xs) {
                    ForEach(noShowPlacePresets, id: \.self) { place in
                        let isCustomChip = place == localizationManager.localized("geofence_noshow_place_custom")
                        let selected = isCustomChip
                            ? !noShowPlacePresets.filter { $0 != place }.contains(noShowPlaceName)
                            : noShowPlaceName == place
                        Button {
                            if isCustomChip {
                                if noShowPlacePresets.filter({ $0 != place }).contains(noShowPlaceName) {
                                    noShowPlaceName = ""
                                }
                            } else {
                                noShowPlaceName = place
                            }
                        } label: {
                            Text(place)
                                .font(.caption.weight(.semibold))
                                .foregroundColor(selected ? .backgroundDark : .secondaryGold)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(selected ? Color.secondaryGold : Color.secondaryGold.opacity(0.18))
                                .cornerRadius(8)
                        }
                    }
                }
            }

            TextField(localizationManager.localized("geofences_name_placeholder"), text: $noShowPlaceName)
                .font(.body)
                .textFieldStyle(.plain)
                .foregroundColor(Color.shyamInk)
                .accentColor(.secondaryGold)
                .padding(Spacing.s)
                .background(Color.shyamMoon)
                .cornerRadius(CornerRadius.medium)

            Text(localizationManager.localized("geofence_noshow_pick_time"))
                .font(.caption.weight(.semibold))
                .foregroundColor(.textPrimary)
            DatePicker("", selection: $noShowTime, displayedComponents: .hourAndMinute)
                .labelsHidden()
                .tint(.secondaryGold)

            Text(localizationManager.localized("geofence_noshow_grace_label"))
                .font(.caption.weight(.semibold))
                .foregroundColor(.textPrimary)
            HStack(spacing: Spacing.xs) {
                ForEach([15, 30], id: \.self) { mins in
                    Button {
                        noShowGraceMinutes = mins
                    } label: {
                        Text(
                            localizationManager.localized(
                                mins == 15 ? "geofence_noshow_grace_15" : "geofence_noshow_grace_30"
                            )
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundColor(noShowGraceMinutes == mins ? .backgroundDark : .secondaryGold)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(noShowGraceMinutes == mins ? Color.secondaryGold : Color.secondaryGold.opacity(0.18))
                        .cornerRadius(8)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("geofence_noshow_grace_\(mins)")
                }
            }

            Text(localizationManager.localized("geofence_noshow_weekdays"))
                .font(.caption.weight(.semibold))
                .foregroundColor(.textPrimary)
            HStack(spacing: 6) {
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { index, symbol in
                    let weekday = index + 1 // Calendar: 1=Sun
                    Button {
                        if noShowWeekdays.contains(weekday) {
                            noShowWeekdays.remove(weekday)
                        } else {
                            noShowWeekdays.insert(weekday)
                        }
                    } label: {
                        Text(symbol)
                            .font(.caption2.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .foregroundColor(noShowWeekdays.contains(weekday) ? .backgroundDark : .textPrimary)
                            .background(noShowWeekdays.contains(weekday) ? Color.secondaryGold : Color.white.opacity(0.12))
                            .cornerRadius(8)
                    }
                }
            }

            HStack(spacing: Spacing.m) {
                Button {
                    showNoShowEditor = false
                    editingNoShowId = nil
                } label: {
                    Text(localizationManager.localized("geofence_noshow_cancel"))
                        .font(.body)
                        .foregroundColor(.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(Spacing.s)
                        .background(Color.white.opacity(0.1))
                        .cornerRadius(CornerRadius.medium)
                }
                Button {
                    saveNoShowEditor()
                } label: {
                    Text(localizationManager.localized("geofence_noshow_save"))
                        .font(.bodyBold)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(Spacing.s)
                        .background(Color.secondaryGold)
                        .cornerRadius(CornerRadius.medium)
                }
            }
        }
        .padding(Spacing.s)
        .background(Color.secondaryGold.opacity(0.1))
        .cornerRadius(CornerRadius.medium)
    }

    private var weekdaySymbols: [String] {
        let symbols = Calendar.current.veryShortWeekdaySymbols
        return symbols.isEmpty ? ["S", "M", "T", "W", "T", "F", "S"] : symbols
    }

    private func beginAddNoShow() {
        editingNoShowId = nil
        noShowPlaceName = geofences.first(where: {
            $0.name.localizedCaseInsensitiveContains(localizationManager.localized("geofences_school"))
        })?.name ?? localizationManager.localized("geofences_school")
        noShowTime = Calendar.current.date(bySettingHour: 8, minute: 30, second: 0, of: Date()) ?? Date()
        noShowWeekdays = [2, 3, 4, 5, 6]
        noShowGraceMinutes = 15
        showNoShowEditor = true
    }

    private func beginEditNoShow(_ schedule: GeofenceNoShowSchedule) {
        editingNoShowId = schedule.id
        noShowPlaceName = schedule.placeName
        noShowTime = Calendar.current.date(
            bySettingHour: schedule.hour, minute: schedule.minute, second: 0, of: Date()
        ) ?? Date()
        if let days = schedule.weekdays, !days.isEmpty {
            noShowWeekdays = Set(days)
        } else {
            noShowWeekdays = [1, 2, 3, 4, 5, 6, 7]
        }
        noShowGraceMinutes = GeofenceNoShowSchedule.clampGrace(schedule.graceMinutes)
        showNoShowEditor = true
    }

    private func saveNoShowEditor() {
        let trimmed = noShowPlaceName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let cal = Calendar.current
        let hour = cal.component(.hour, from: noShowTime)
        let minute = cal.component(.minute, from: noShowTime)
        let days = noShowWeekdays.isEmpty ? nil : Array(noShowWeekdays).sorted()
        let grace = GeofenceNoShowSchedule.clampGrace(noShowGraceMinutes)
        if let id = editingNoShowId, let idx = noShowSchedules.firstIndex(where: { $0.id == id }) {
            noShowSchedules[idx].placeName = trimmed
            noShowSchedules[idx].hour = hour
            noShowSchedules[idx].minute = minute
            noShowSchedules[idx].weekdays = days
            noShowSchedules[idx].graceMinutes = grace
        } else {
            noShowSchedules.append(
                GeofenceNoShowSchedule(
                    placeName: trimmed,
                    hour: hour,
                    minute: minute,
                    enabled: true,
                    weekdays: days,
                    graceMinutes: grace
                )
            )
        }
        // Ensure place exists in geofences list when custom name chosen
        if !geofences.contains(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            showAddForm = true
            newGeofenceName = trimmed
        }
        GeofenceNoShowMonitor.saveSchedules(noShowSchedules)
        showNoShowEditor = false
        editingNoShowId = nil
        HapticFeedback.notification(.success)
    }
}

// Вспомогательная структура для Codable
// Geofence models moved to global GeofenceModels.swift

struct LocationHistoryDetailModal: View {
    @Binding var isPresented: Bool
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    @State private var locationHistory: [LocationHistoryItem] = []
    @State private var frequentPlaces: [FrequentPlace] = []
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("location_history_30d_title"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.l) {
                Text(localizationManager.localized("location_history_30d_subtitle"))
                    .font(.subheadline)
                    .foregroundColor(.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                // Частые места – только при реальной статистике (не фейковые «32 визита»)
                if !frequentPlaces.isEmpty {
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        Text(localizationManager.localized("location_frequent_places"))
                            .font(.bodyBold)
                            .foregroundColor(.secondaryGold)
                        
                        ForEach(frequentPlaces) { place in
                            HStack {
                                Text(place.name)
                                    .font(.bodyBold)
                                    .foregroundColor(.textPrimary)
                                
                                Spacer()
                                
                                Text("\(place.visits) \(localizationManager.localized("location_visits"))")
                                    .font(.body)
                                    .foregroundColor(.textSecondary)
                            }
                            .padding(Spacing.m)
                            .background(Color.backgroundMedium.opacity(0.3))
                            .cornerRadius(CornerRadius.medium)
                        }
                    }
                    
                    Divider()
                }
                
                // geo-03 – события мест за 7 дней (не GPS-трек)
                VStack(alignment: .leading, spacing: Spacing.m) {
                    Text(localizationManager.localized("location_events_7d"))
                        .font(.bodyBold)
                        .foregroundColor(.secondaryGold)

                    if locationHistory.isEmpty {
                        Text(localizationManager.localized("location_events_empty_live"))
                            .font(.caption)
                            .foregroundColor(.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(Spacing.m)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.backgroundMedium.opacity(0.3))
                            .cornerRadius(CornerRadius.medium)
                    } else {
                        ForEach(locationHistory) { item in
                            HStack(spacing: Spacing.m) {
                                Text(item.icon)
                                    .font(.system(size: 32))
                                
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.action)
                                        .font(.bodyBold)
                                        .foregroundColor(.textPrimary)
                                    
                                    Text(item.location)
                                        .font(.caption)
                                        .foregroundColor(.textSecondary)
                                }
                                
                                Spacer()
                                
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(item.dayLabel)
                                        .font(.caption2)
                                        .foregroundColor(.textSecondary)
                                    Text(item.time)
                                        .font(.caption)
                                        .foregroundColor(.textSecondary)
                                }
                            }
                            .padding(Spacing.m)
                            .background(Color.backgroundMedium.opacity(0.3))
                            .cornerRadius(CornerRadius.medium)
                        }
                    }
                }
            }
        }
        .id("location_history_lang_\(localizationManager.currentLanguage.rawValue)")
        .onAppear {
            loadLocationData()
        }
    }
    
    private func loadLocationData() {
        // geo-03 – enter/exit до 7 дней; без демо-ленты
        let dayFmt = DateFormatter()
        dayFmt.locale = localizationManager.locale
        dayFmt.dateStyle = .short
        dayFmt.timeStyle = .none

        let live = GeofenceEventStore.events(lastDays: 7)
        locationHistory = live.map { event in
            LocationHistoryItem(
                time: event.time,
                dayLabel: dayFmt.string(from: event.createdAt),
                location: event.regionName,
                action: event.action,
                icon: event.isArrival ? "✅" : "🚶"
            )
        }
        // F8: частые места только из настоящих приходов, не фейковые «32 визита»
        let alwaysOK = LocationManager.shared.authorizationStatus == .authorizedAlways
        if alwaysOK {
            var counts: [String: Int] = [:]
            for event in live where event.isArrival {
                let name = event.regionName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { continue }
                counts[name, default: 0] += 1
            }
            frequentPlaces = counts
                .sorted { $0.value > $1.value }
                .prefix(5)
                .map { FrequentPlace(name: $0.key, visits: $0.value, color: .secondaryGold) }
        } else {
            frequentPlaces = []
        }
    }
}

struct LocationHistoryItem: Identifiable {
    let id = UUID()
    let time: String
    let dayLabel: String
    let location: String
    let action: String
    let icon: String
}

struct FrequentPlace: Identifiable {
    let id = UUID()
    let name: String
    let visits: Int
    let color: Color
}

// MARK: Отчёты

struct WeeklyReportDetailModal: View {
    @Binding var isPresented: Bool
    /// Child id for weekly reports query; `nil` uses the token account.
    var childId: String? = nil
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    @State private var reports: [ParentalReportItem] = []
    @State private var isLoading = true
    @State private var loadError: String?
    
    var body: some View {
        FamilyModalBaseView(
            title: "📅 \(localizationManager.localized("family_weekly_report"))",
            isPresented: $isPresented
        ) {
            Group {
                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Spacing.l)
                } else if let loadError {
                    Text(loadError)
                        .font(.body)
                        .foregroundColor(.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(Spacing.m)
                } else if let latest = reports.first {
                    weeklyReportDetailBody(latest: latest)
                } else {
                    VStack(spacing: Spacing.s) {
                        Text(localizationManager.localized("family_reports_empty_title"))
                            .font(.bodyBold)
                            .foregroundColor(.textPrimary)
                            .multilineTextAlignment(.center)
                        Text(localizationManager.localized("family_reports_empty_hint_jwt"))
                            .font(.caption)
                            .foregroundColor(.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(Spacing.m)
                }
            }
        }
        .onAppear {
            fetchWeeklyReports()
        }
    }
    
    private var emDash: String { "–" }
    
    private func weeklyReportDetailBody(latest: ParentalReportItem) -> some View {
        let content = latest.content
        let extraKeys = content.keys.filter { !knownWeeklyContentKeys.contains($0) }.sorted()
        let extraLines: [String] = extraKeys.compactMap { kvLine(key: $0, value: content[$0]?.value) }
        return VStack(alignment: .leading, spacing: Spacing.m) {
            Text(latest.createdAt.formatted(date: .abbreviated, time: .shortened))
                .font(.caption)
                .foregroundColor(.textTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
            
            ReportStatCard(
                icon: "🌐",
                title: localizationManager.localized("family_web_activity"),
                value: weeklyValue(
                    scalar: firstScalarString(in: content, keys: ["sites_count", "web_sites_count", "total_sites", "sites", "web_sites"]),
                    suffix: localizationManager.localized("family_sites")
                ),
                color: .blue
            )
            ReportStatCard(
                icon: "📱",
                title: localizationManager.localized("family_applications"),
                value: weeklyValue(
                    scalar: firstScalarString(in: content, keys: ["apps_count", "applications_count", "apps", "applications"]),
                    suffix: localizationManager.localized("family_apps")
                ),
                color: .purple
            )
            ReportStatCard(
                icon: "⏰",
                title: localizationManager.localized("family_screen_time"),
                value: screenTimeDisplay(content) ?? emDash,
                color: .orange
            )
            ReportStatCard(
                icon: "🚫",
                title: localizationManager.localized("family_blocked_attempts"),
                value: weeklyValue(
                    scalar: firstScalarString(in: content, keys: ["blocked_attempts", "blocked_count", "blocked", "blocks"]),
                    suffix: localizationManager.localized("family_attempts")
                ),
                color: .red
            )
            ReportStatCard(
                icon: "📍",
                title: localizationManager.localized("family_movements"),
                value: weeklyValue(
                    scalar: firstScalarString(in: content, keys: ["movements", "location_events", "locations_count"]),
                    suffix: localizationManager.localized("family_events")
                ),
                color: .green
            )
            ReportStatCard(
                icon: "⚠️",
                title: localizationManager.localized("family_warnings_new"),
                value: weeklyValue(
                    scalar: firstScalarString(in: content, keys: ["warnings_count", "warnings", "suspicious_count", "new_warnings"]),
                    suffix: localizationManager.localized("family_new")
                ),
                color: .warningOrange
            )
            
            if !extraLines.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text(localizationManager.localized("family_statistics_week_detailed"))
                        .font(.captionBold)
                        .foregroundColor(.textSecondary)
                    ForEach(Array(extraLines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.caption)
                            .foregroundColor(.textTertiary)
                    }
                }
                .padding(Spacing.s)
                .background(Color.backgroundMedium.opacity(0.2))
                .cornerRadius(CornerRadius.small)
            }
        }
    }
    
    private var knownWeeklyContentKeys: Set<String> {
        [
            "sites_count", "web_sites_count", "total_sites", "sites", "web_sites",
            "apps_count", "applications_count", "apps", "applications",
            "screen_time", "screenTime", "total_screen_time", "screen_time_hours", "screen_time_minutes", "hours", "minutes",
            "blocked_attempts", "blocked_count", "blocked", "blocks",
            "movements", "location_events", "locations_count",
            "warnings_count", "warnings", "suspicious_count", "new_warnings"
        ]
    }
    
    private func weeklyValue(scalar: String?, suffix: String) -> String {
        guard let scalar, !scalar.isEmpty else { return emDash }
        return "\(scalar) \(suffix)"
    }
    
    private func screenTimeDisplay(_ content: [String: AnyCodable]) -> String? {
        if let s = firstScalarString(in: content, keys: ["screen_time", "screenTime", "total_screen_time"]), !s.isEmpty {
            return s
        }
        let hours = firstInt(in: content, keys: ["screen_time_hours", "hours"])
        let minutes = firstInt(in: content, keys: ["screen_time_minutes", "minutes"])
        if hours != nil || minutes != nil {
            return "\(hours ?? 0)h \(minutes ?? 0)m"
        }
        return nil
    }
    
    private func firstScalarString(in content: [String: AnyCodable], keys: [String]) -> String? {
        for key in keys {
            guard let any = content[key]?.value else { continue }
            if let i = any as? Int { return String(i) }
            if let d = any as? Double { return String(Int(d)) }
            if let s = any as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return s }
            if let b = any as? Bool { return b ? "1" : "0" }
        }
        return nil
    }
    
    private func firstInt(in content: [String: AnyCodable], keys: [String]) -> Int? {
        for key in keys {
            guard let any = content[key]?.value else { continue }
            if let i = any as? Int { return i }
            if let d = any as? Double { return Int(d) }
            if let s = any as? String, let v = Int(s.trimmingCharacters(in: .whitespaces)) { return v }
        }
        return nil
    }
    
    private func kvLine(key: String, value: Any?) -> String? {
        guard let value else { return nil }
        if let arr = value as? [Any] { return "\(key): \(arr.count) items" }
        if let dict = value as? [String: Any] { return "\(key): \(dict.count) keys" }
        return "\(key): \(value)"
    }
    
    private func fetchWeeklyReports() {
        isLoading = true
        loadError = nil
        APIService.shared.getWeeklyReports(childId: childId) { result in
            DispatchQueue.main.async {
                isLoading = false
                switch result {
                case .success(let items):
                    reports = items.sorted { $0.createdAt > $1.createdAt }
                case .failure(let error):
                    loadError = error.localizedDescription
                }
            }
        }
    }
}

struct ReportStatCard: View {
    let icon: String
    let title: String
    let value: String
    let color: Color
    
    var body: some View {
        HStack(spacing: Spacing.m) {
            Text(icon)
                .font(.system(size: 32))
                .frame(width: 50, height: 50)
                .background(color.opacity(0.2))
                .cornerRadius(25)
            
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.body)
                    .foregroundColor(.textSecondary)
                
                Text(value)
                    .font(.bodyBold)
                    .foregroundColor(.textPrimary)
            }
            
            Spacer()
        }
        .padding(Spacing.m)
        .background(Color.backgroundMedium.opacity(0.3))
        .cornerRadius(CornerRadius.medium)
    }
}

struct SuspiciousActivityDetailModal: View {
    @Binding var isPresented: Bool
    var childId: String? = nil
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    @State private var warnings: [SuspiciousWarning] = []
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("family_suspicious_activity_title"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.m) {
                if warnings.isEmpty {
                    Text(localizationManager.localized("parental_usage_no_data"))
                        .font(.body)
                        .foregroundColor(.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(Spacing.m)
                }
                ForEach(warnings) { warning in
                    HStack(spacing: Spacing.m) {
                        Image(systemName: warning.level == .high ? "exclamationmark.triangle.fill" : "exclamationmark.circle.fill")
                            .font(.system(size: 24))
                            .foregroundColor(warning.level == .high ? .dangerRed : .warningOrange)
                        
                        VStack(alignment: .leading, spacing: 4) {
                            Text(warning.text)
                                .font(.body)
                                .foregroundColor(.textPrimary)
                            
                            Text(warning.time.isEmpty ? "–" : warning.time)
                                .font(.caption)
                                .foregroundColor(.textSecondary)
                        }
                        
                        Spacer()
                    }
                    .padding(Spacing.m)
                    .background(warning.level == .high ? Color.dangerRed.opacity(0.1) : Color.warningOrange.opacity(0.1))
                    .cornerRadius(CornerRadius.medium)
                    .overlay(
                        RoundedRectangle(cornerRadius: CornerRadius.medium)
                            .stroke(warning.level == .high ? Color.dangerRed.opacity(0.5) : Color.warningOrange.opacity(0.5), lineWidth: 2)
                    )
                }
            }
        }
        .id("suspicious_activity_lang_\(localizationManager.currentLanguage.rawValue)")
        .onAppear {
            loadSuspiciousFromServer()
        }
    }
    
    private func loadSuspiciousFromServer() {
        ParentalControlManager.shared.getMonitoringDetail(childId: childId) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let detail):
                    warnings = detail.suspicious.map { row in
                        let lvl: SuspiciousWarning.WarningLevel = row.level == "high" ? .high : .medium
                        return SuspiciousWarning(text: row.text, level: lvl, time: row.time)
                    }
                case .failure:
                    warnings = []
                }
            }
        }
    }
}

struct SuspiciousWarning: Identifiable {
    let id: UUID
    let text: String
    let level: WarningLevel
    let time: String
    
    enum WarningLevel {
        case high, medium
    }
    
    init(id: UUID = UUID(), text: String, level: WarningLevel, time: String) {
        self.id = id
        self.text = text
        self.level = level
        self.time = time
    }
}

struct TopSitesDetailModal: View {
    @Binding var isPresented: Bool
    var childId: String? = nil
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    @State private var topSites: [TopSiteItem] = []
    @State private var isLoading = true
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("top_sites_title"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.m) {
                if isLoading {
                    ProgressView()
                        .padding(Spacing.l)
                } else if topSites.isEmpty {
                    VStack(spacing: Spacing.s) {
                        Text(localizationManager.localized("top_sites_empty_title"))
                            .font(.bodyBold)
                            .foregroundColor(.textPrimary)
                            .multilineTextAlignment(.center)
                        Text(localizationManager.localized("top_sites_empty_hint"))
                            .font(.caption)
                            .foregroundColor(.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(Spacing.m)
                } else {
                    ForEach(Array(topSites.enumerated()), id: \.element.id) { index, site in
                        HStack(spacing: Spacing.m) {
                            Text("\(index + 1)")
                                .font(.bodyBold)
                                .foregroundColor(.secondaryGold)
                                .frame(width: 32, height: 32)
                                .background(Color.secondaryGold.opacity(0.2))
                                .cornerRadius(16)
                            
                            VStack(alignment: .leading, spacing: 4) {
                                Text(site.site)
                                    .font(.bodyBold)
                                    .foregroundColor(.textPrimary)
                                
                                HStack(spacing: Spacing.s) {
                                        Text("\(site.visits) \(localizationManager.localized("top_sites_visits"))")
                                        .font(.caption)
                                        .foregroundColor(.textSecondary)
                                    
                                    Text("•")
                                        .font(.caption)
                                        .foregroundColor(.textSecondary)
                                    
                                        Text(formatDuration(hours: site.hours, minutes: site.minutes))
                                        .font(.caption)
                                        .foregroundColor(.textSecondary)
                                }
                                
                                    Text(localizationManager.localized(site.categoryKey))
                                    .font(.captionSmall)
                                        .foregroundColor(site.color)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(site.color.opacity(0.2))
                                    .cornerRadius(8)
                            }
                            
                            Spacer()
                        }
                        .padding(Spacing.m)
                        .background(Color.backgroundMedium.opacity(0.3))
                        .cornerRadius(CornerRadius.medium)
                    }
                }
            }
        }
        .id("top_sites_lang_\(localizationManager.currentLanguage.rawValue)")
        .onAppear {
            loadTopSites()
        }
    }
    
    private func topSitesCategoryKey(for apiCategory: String) -> String {
        switch apiCategory.lowercased() {
        case "video": return "top_sites_category_video"
        case "social": return "top_sites_category_social"
        case "search": return "top_sites_category_search"
        default: return "top_sites_category_search"
        }
    }
    
    private func topSitesCategoryColor(for apiCategory: String) -> Color {
        switch apiCategory.lowercased() {
        case "video": return .red
        case "social": return .purple
        case "search": return .blue
        default: return .blue
        }
    }
    
    private func loadTopSites() {
        isLoading = true
        ParentalControlManager.shared.getMonitoringDetail(childId: childId) { result in
            DispatchQueue.main.async {
                isLoading = false
                switch result {
                case .success(let detail):
                    topSites = detail.topSites.map { row in
                        TopSiteItem(
                            site: row.site,
                            visits: row.visits,
                            hours: row.hours,
                            minutes: row.minutes,
                            categoryKey: topSitesCategoryKey(for: row.category),
                            color: topSitesCategoryColor(for: row.category)
                        )
                    }
                case .failure:
                    topSites = []
                }
            }
        }
    }
    
    private func formatDuration(hours: Int, minutes: Int) -> String {
        let hourUnit = localizationManager.localized("analytics_hour")
        let minuteUnit = localizationManager.localized("analytics_min")
        
        if hours == 0 {
            return "\(minutes) \(minuteUnit)"
        }
        
        if minutes == 0 {
            return "\(hours) \(hourUnit)"
        }
        
        return "\(hours) \(hourUnit) \(minutes) \(minuteUnit)"
    }
}

struct TopSiteItem: Identifiable {
    let id: UUID
    let site: String
    let visits: Int
    let hours: Int
    let minutes: Int
    let categoryKey: String
    let color: Color
    
    init(id: UUID = UUID(), site: String, visits: Int, hours: Int, minutes: Int, categoryKey: String, color: Color) {
        self.id = id
        self.site = site
        self.visits = visits
        self.hours = hours
        self.minutes = minutes
        self.categoryKey = categoryKey
        self.color = color
    }
}

struct TopAppsDetailModal: View {
    @Binding var isPresented: Bool
    var childId: String? = nil
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    @State private var topApps: [TopAppItem] = []
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("top_apps_title"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.m) {
                ForEach(Array(topApps.enumerated()), id: \.element.id) { index, app in
                    HStack(spacing: Spacing.m) {
                        Text("\(index + 1)")
                            .font(.bodyBold)
                            .foregroundColor(.secondaryGold)
                            .frame(width: 32, height: 32)
                            .background(Color.secondaryGold.opacity(0.2))
                            .cornerRadius(16)
                        
                        VStack(alignment: .leading, spacing: 4) {
                            Text(app.app)
                                .font(.bodyBold)
                                .foregroundColor(.textPrimary)
                            
                            HStack(spacing: Spacing.s) {
                                Text(formatDurationFromMinutes(app.usageMinutes))
                                    .font(.caption)
                                    .foregroundColor(.textSecondary)
                                
                                Text("•")
                                    .font(.caption)
                                    .foregroundColor(.textSecondary)
                                
                                Text("\(localizationManager.localized("top_apps_limit")) \(formatLimit(app.limitMinutes))")
                                    .font(.caption)
                                    .foregroundColor(.textSecondary)
                            }
                            
                            if app.exceeded {
                                HStack {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.captionSmall)
                                        .foregroundColor(.dangerRed)
                                    
                                    Text(localizationManager.localized("top_apps_exceeded"))
                                        .font(.captionSmall)
                                        .foregroundColor(.dangerRed)
                                        .fontWeight(.semibold)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.dangerRed.opacity(0.2))
                                .cornerRadius(8)
                            }
                        }
                        
                        Spacer()
                    }
                    .padding(Spacing.m)
                    .background(app.exceeded ? Color.dangerRed.opacity(0.1) : Color.backgroundMedium.opacity(0.3))
                    .cornerRadius(CornerRadius.medium)
                    .overlay(
                        RoundedRectangle(cornerRadius: CornerRadius.medium)
                            .stroke(app.exceeded ? Color.dangerRed.opacity(0.5) : Color.clear, lineWidth: 2)
                    )
                }
            }
        }
        .id("top_apps_lang_\(localizationManager.currentLanguage.rawValue)")
        .onAppear {
            loadTopApps()
        }
    }
    
    private func loadTopApps() {
        ParentalControlManager.shared.getMonitoringDetail(childId: childId) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let detail):
                    topApps = detail.topApps.map { row in
                        TopAppItem(
                            app: row.name,
                            usageMinutes: row.usageMinutes,
                            limitMinutes: row.limitMinutes,
                            exceeded: row.exceeded,
                            color: topAppsRowColor(for: row.name)
                        )
                    }
                case .failure:
                    topApps = []
                }
            }
        }
    }
    
    private func topAppsRowColor(for name: String) -> Color {
        let lower = name.lowercased()
        if lower.contains("instagram") { return .purple }
        if lower.contains("tiktok") { return .black }
        if lower.contains("youtube") { return .red }
        if lower.contains("whatsapp") { return .green }
        if lower.contains("vk") { return .blue }
        return .blue
    }
    
    private func formatDurationFromMinutes(_ minutes: Int) -> String {
        let hours = minutes / 60
        let remainingMinutes = minutes % 60
        let hourUnit = localizationManager.localized("analytics_hour")
        let minuteUnit = localizationManager.localized("analytics_min")
        
        if hours == 0 {
            return "\(remainingMinutes) \(minuteUnit)"
        }
        
        if remainingMinutes == 0 {
            return "\(hours) \(hourUnit)"
        }
        
        return "\(hours) \(hourUnit) \(remainingMinutes) \(minuteUnit)"
    }
    
    private func formatLimit(_ minutes: Int) -> String {
        String(format: localizationManager.localized("top_apps_limit_value"), minutes)
    }
}

struct TopAppItem: Identifiable {
    let id: UUID
    let app: String
    let usageMinutes: Int
    let limitMinutes: Int
    let exceeded: Bool
    let color: Color
    
    init(id: UUID = UUID(), app: String, usageMinutes: Int, limitMinutes: Int, exceeded: Bool, color: Color) {
        self.id = id
        self.app = app
        self.usageMinutes = usageMinutes
        self.limitMinutes = limitMinutes
        self.exceeded = exceeded
        self.color = color
    }
}

struct UsageHoursDetailModal: View {
    @Binding var isPresented: Bool
    var childId: String? = nil
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    @State private var usageHours: [UsageHourItem] = []
    @State private var isLoading = true
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("peak_hours_title"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.m) {
                if isLoading {
                    ProgressView()
                        .padding(Spacing.l)
                } else if usageHours.isEmpty {
                    VStack(spacing: Spacing.s) {
                        Text(localizationManager.localized("peak_hours_empty_title"))
                            .font(.bodyBold)
                            .foregroundColor(.textPrimary)
                            .multilineTextAlignment(.center)
                        Text(localizationManager.localized("peak_hours_empty_hint"))
                            .font(.caption)
                            .foregroundColor(.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(Spacing.m)
                } else {
                    ForEach(usageHours) { item in
                        VStack(alignment: .leading, spacing: Spacing.s) {
                            HStack {
                                Text(item.hour)
                                    .font(.bodyBold)
                                    .foregroundColor(.textPrimary)
                                
                                Spacer()
                                
                                Text("\(item.usage)%")
                                    .font(.bodyBold)
                                    .foregroundColor(item.color)
                            }
                            
                            GeometryReader { geometry in
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(Color.backgroundMedium.opacity(0.3))
                                        .frame(height: 20)
                                    
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(item.color)
                                        .frame(width: geometry.size.width * CGFloat(item.usage) / 100, height: 20)
                                }
                            }
                            .frame(height: 20)
                        }
                        .padding(Spacing.m)
                        .background(Color.backgroundMedium.opacity(0.3))
                        .cornerRadius(CornerRadius.medium)
                    }
                }
            }
        }
        .id("peak_hours_lang_\(localizationManager.currentLanguage.rawValue)")
        .onAppear {
            loadPeakHoursFromServer()
        }
    }
    
    private func loadPeakHoursFromServer() {
        isLoading = true
        ParentalControlManager.shared.getMonitoringDetail(childId: childId) { result in
            DispatchQueue.main.async {
                isLoading = false
                switch result {
                case .success(let detail):
                    usageHours = detail.peakHours.map { row in
                        let pct = max(0, min(100, row.usagePercent))
                        let level: UsageHourItem.UsageLevel
                        let color: Color
                        switch pct {
                        case ..<25:
                            level = .low
                            color = .blue
                        case ..<50:
                            level = .medium
                            color = .green
                        case ..<75:
                            level = .high
                            color = .orange
                        default:
                            level = .veryHigh
                            color = .red
                        }
                        return UsageHourItem(hour: row.label, usage: pct, level: level, color: color)
                    }
                case .failure:
                    usageHours = []
                }
            }
        }
    }
}

struct UsageHourItem: Identifiable {
    let id: UUID
    let hour: String
    let usage: Int
    let level: UsageLevel
    let color: Color
    
    enum UsageLevel {
        case low, medium, high, veryHigh
    }
    
    init(id: UUID = UUID(), hour: String, usage: Int, level: UsageLevel, color: Color) {
        self.id = id
        self.hour = hour
        self.usage = usage
        self.level = level
        self.color = color
    }
}

struct BypassAttemptsDetailModal: View {
    @Binding var isPresented: Bool
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    @ObservedObject private var manager = ParentalControlManager.shared
    @AppStorage("parental_selected_child_id") private var selectedChildId: String = ""
    @AppStorage("parental_selected_child") private var legacySelectedChild: String = ""
    
    // Список детей (динамический)
    @State private var children: [String] = []
    
    // Статистика (загружается через API)
    @State private var today: Int = 0
    @State private var week: Int = 0
    @State private var blocked: Int = 0
    @State private var incognitoCount: Int = 0
    @State private var torCount: Int = 0
    @State private var proxyCount: Int = 0
    @State private var isLoading: Bool = true
    
    private var effectiveChildId: String {
        if !selectedChildId.isEmpty { return selectedChildId }
        return legacySelectedChild
    }
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("bypass_attempts_title"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.m) {
                if isLoading {
                    ProgressView()
                        .padding(Spacing.l)
                } else if today == 0 && week == 0 && blocked == 0 && incognitoCount == 0 && torCount == 0 && proxyCount == 0 {
                    VStack(spacing: Spacing.s) {
                        Text(localizationManager.localized("bypass_empty_title"))
                            .font(.bodyBold)
                            .foregroundColor(.textPrimary)
                            .multilineTextAlignment(.center)
                        Text(localizationManager.localized("bypass_empty_hint"))
                            .font(.caption)
                            .foregroundColor(.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(Spacing.m)
                } else {
                    // Общая статистика
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        Text(localizationManager.localized("bypass_stats"))
                            .font(.bodyBold)
                            .foregroundColor(.secondaryGold)
                        
                        HStack(spacing: Spacing.m) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(localizationManager.localized("bypass_attempts_today"))
                                    .font(.caption)
                                    .foregroundColor(.textSecondary)
                                Text("\(today)")
                                    .font(.bodyBold)
                                    .foregroundColor(.textPrimary)
                            }
                            
                            Spacer()
                            
                            VStack(alignment: .trailing, spacing: 4) {
                                Text(localizationManager.localized("bypass_attempts_week"))
                                    .font(.caption)
                                    .foregroundColor(.textSecondary)
                                Text("\(week)")
                                    .font(.bodyBold)
                                    .foregroundColor(.warningOrange)
                            }
                        }
                        
                        HStack {
                            Text(localizationManager.localized("bypass_blocked"))
                                .font(.caption)
                                .foregroundColor(.textSecondary)
                            Spacer()
                            Text("\(blocked)")
                                .font(.bodyBold)
                                .foregroundColor(.successGreen)
                        }
                    }
                    .padding(Spacing.m)
                    .background(Color.backgroundMedium.opacity(0.3))
                    .cornerRadius(CornerRadius.medium)
                    
                    // Детализация по типам
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        Text(localizationManager.localized("bypass_details"))
                            .font(.bodyBold)
                            .foregroundColor(.secondaryGold)
                        
                        // Скрытый режим
                        BypassTypeCard(
                            icon: "🕶️",
                            title: localizationManager.localized("bypass_incognito_type"),
                            count: incognitoCount,
                            color: .warningOrange
                        )
                        .environmentObject(localizationManager)
                        
                        // Tor
                        BypassTypeCard(
                            icon: "🧅",
                            title: localizationManager.localized("bypass_tor_type"),
                            count: torCount,
                            color: .dangerRed
                        )
                        .environmentObject(localizationManager)
                        
                        // Proxy
                        BypassTypeCard(
                            icon: "🔀",
                            title: localizationManager.localized("bypass_proxy_type"),
                            count: proxyCount,
                            color: .infoBlue
                        )
                        .environmentObject(localizationManager)
                    }
                    .padding(Spacing.m)
                    .background(Color.backgroundMedium.opacity(0.3))
                    .cornerRadius(CornerRadius.medium)
                }
            }
        }
        .id("bypass_attempts_detail_lang_\(localizationManager.currentLanguage.rawValue)")
        .onAppear {
            loadBypassStatistics()
        }
        .onChange(of: selectedChildId) { _ in
            loadBypassStatistics()
        }
    }
    
    private func loadBypassStatistics() {
        isLoading = true
        manager.getBypassStats(childId: effectiveChildId) { result in
            DispatchQueue.main.async {
                self.isLoading = false
                switch result {
                case .success(let stats):
                    self.today = stats.today
                    self.week = stats.week
                    self.blocked = stats.blocked
                    self.incognitoCount = stats.incognito
                    self.torCount = stats.tor
                    self.proxyCount = stats.proxy
                case .failure(let error):
                    print("⚠️ Failed to load bypass statistics: \(error.localizedDescription)")
                    let local = manager.localBypassAggregates(
                        for: effectiveChildId.isEmpty ? nil : effectiveChildId
                    )
                    today = local.today
                    week = local.week
                    blocked = local.blocked
                    incognitoCount = local.incognito
                    torCount = local.tor
                    proxyCount = local.proxy
                }
            }
        }
    }
}

// MARK: - Bypass Type Card Component

struct BypassTypeCard: View {
    let icon: String
    let title: String
    let count: Int
    let color: Color
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    var body: some View {
        HStack(spacing: Spacing.m) {
            Text(icon)
                .font(.system(size: 32))
                .frame(width: 50, height: 50)
                .background(color.opacity(0.2))
                .cornerRadius(25)
            
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.bodyBold)
                    .foregroundColor(.textPrimary)
                
                Text("\(count) \(localizationManager.localized("bypass_attempts_count"))")
                    .font(.caption)
                    .foregroundColor(.textSecondary)
            }
            
            Spacer()
            
            Text("\(count)")
                .font(.title3)
                .foregroundColor(color)
                .bold()
        }
        .padding(Spacing.m)
        .background(Color.backgroundMedium.opacity(0.2))
        .cornerRadius(CornerRadius.medium)
        .overlay(
            RoundedRectangle(cornerRadius: CornerRadius.medium)
                .stroke(color.opacity(0.5), lineWidth: 2)
        )
    }
}

// BypassAttempt (старая версия для модалов) - переименована для избежания конфликта с ParentalControlManager.BypassAttempt
struct BypassAttemptOld: Identifiable {
    let id = UUID()
    let method: String
    let count: Int
    let lastTime: String
    let color: Color
}

// MARK: YouTube настройки

struct YouTubeSettingsModal: View {
    @Binding var isPresented: Bool
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    // Сохранение настроек YouTube в UserDefaults
    @AppStorage("youtube_safe_mode") private var isSafeModeEnabled = true
    @AppStorage("youtube_age_restriction_enabled") private var isAgeRestrictionEnabled = true
    @AppStorage("youtube_age_restriction") private var ageRestriction = 12
    @AppStorage("youtube_time_limit") private var timeLimit: Double = 45
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("youtube_settings_title"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.l) {
                // Безопасный режим
                FamilyContentBlockItem(
                    icon: "🛡️",
                    title: localizationManager.localized("youtube_safe_mode"),
                    description: localizationManager.localized("youtube_safe_mode_desc"),
                    isEnabled: $isSafeModeEnabled
                )
                
                // Возрастные ограничения
                VStack(alignment: .leading, spacing: Spacing.m) {
                    HStack {
                        Text(localizationManager.localized("youtube_age_restriction"))
                            .font(.bodyBold)
                            .foregroundColor(.textPrimary)
                        
                        Spacer()
                        
                        Toggle("", isOn: $isAgeRestrictionEnabled)
                            .labelsHidden()
                            .tint(.secondaryGold)
                    }
                    
                    if isAgeRestrictionEnabled {
                        VStack(alignment: .leading, spacing: Spacing.s) {
                            Text(String(format: localizationManager.localized("youtube_age_restriction_value"), ageRestriction))
                                .font(.body)
                                .foregroundColor(.textSecondary)
                            
                            Text(localizationManager.localized("youtube_age_restriction_desc"))
                                .font(.caption)
                                .foregroundColor(.textSecondary)
                        }
                    }
                }
                .padding(Spacing.m)
                .background(Color.backgroundMedium.opacity(0.3))
                .cornerRadius(CornerRadius.medium)
                
                // Лимит времени
                VStack(alignment: .leading, spacing: Spacing.m) {
                    HStack {
                        Text(localizationManager.localized("youtube_time_limit"))
                            .font(.bodyBold)
                            .foregroundColor(.textPrimary)
                        
                        Spacer()
                        
                        Text("\(Int(timeLimit)) \(localizationManager.localized("youtube_time_limit_value"))")
                            .font(.bodyBold)
                            .foregroundColor(.secondaryGold)
                    }
                    
                    Slider(value: $timeLimit, in: 15...120, step: 15) {
                        Text(localizationManager.localized("youtube_time_limit"))
                    }
                    .tint(.secondaryGold)
                }
                .padding(Spacing.m)
                .background(Color.backgroundMedium.opacity(0.3))
                .cornerRadius(CornerRadius.medium)
                
                Button(action: {
                    HapticFeedback.impact(.medium)
                    syncYouTubeSettingsToServer()
                    VisualLogger.shared.log(
                        "💾 youtube_settings_save safeMode=\(isSafeModeEnabled) ageEnabled=\(isAgeRestrictionEnabled) age=\(ageRestriction) limit=\(Int(timeLimit))",
                        level: .success,
                        category: "PARENTAL.UI"
                    )
                    isPresented = false
                }) {
                    Text(localizationManager.localized("youtube_save"))
                        .font(.bodyBold)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(Spacing.m)
                        .background(Color.secondaryGold)
                        .cornerRadius(CornerRadius.medium)
                }
            }
        }
        .id("youtube_settings_lang_\(localizationManager.currentLanguage.rawValue)")
        .onChange(of: isSafeModeEnabled) { newValue in
            VisualLogger.shared.log(
                "🔄 youtube_safe_mode = \(newValue)",
                level: .info,
                category: "PARENTAL.UI"
            )
            syncYouTubeSettingsToServer()
        }
        .onChange(of: isAgeRestrictionEnabled) { newValue in
            VisualLogger.shared.log(
                "🔄 youtube_age_restriction_enabled = \(newValue)",
                level: .info,
                category: "PARENTAL.UI"
            )
        }
        .onChange(of: ageRestriction) { newValue in
            VisualLogger.shared.log(
                "🔄 youtube_age_restriction = \(newValue)+",
                level: .info,
                category: "PARENTAL.UI"
            )
            print("✅ YouTube Age Restriction: \(newValue)+")
        }
        .onChange(of: timeLimit) { newValue in
            VisualLogger.shared.log(
                "🎚️ youtube_time_limit = \(Int(newValue)) min/day",
                level: .info,
                category: "PARENTAL.UI"
            )
            if Int(newValue) % 15 == 0 {
                syncYouTubeSettingsToServer()
            }
        }
        .withVisualLogger()
    }
    
    private func syncYouTubeSettingsToServer() {
        let familyId = FamilyLocalStore.loadPersistedFamilyId().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !familyId.isEmpty else { return }
        let childId = UserDefaults.standard.string(forKey: "parental_selected_child_id")?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let childOrNil = (childId?.isEmpty == false) ? childId : nil
        let blocked: [String]? = isSafeModeEnabled
            ? ["youtube.com", "m.youtube.com", "youtu.be", "www.youtube.com"]
            : []
        ParentalControlManager.shared.saveSettingsToServer(
            familyId: familyId,
            childId: childOrNil,
            isContentFilterEnabled: isSafeModeEnabled || isAgeRestrictionEnabled,
            blockedWebsites: blocked
        ) { result in
            if case .failure(let error) = result {
                VisualLogger.shared.log(
                    "⚠️ youtube sync failed: \(error.localizedDescription)",
                    level: .warning,
                    category: "PARENTAL.API"
                )
            }
        }
        if let child = childOrNil, isSafeModeEnabled || isAgeRestrictionEnabled {
            ParentalControlManager.shared.saveTimeLimitsToServer(
                childId: child,
                dailyLimitMinutes: Int(timeLimit)
            ) { _ in }
        }
    }
}

// MARK: - Parental Control Settings Modal

struct FamilyParentalControlSettingsModal: View {
    @Binding var isPresented: Bool
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    // Manager для применения правил
    @ObservedObject private var manager = ParentalControlManager.shared
    
    // Выбор ребёнка: server ID (для API) + name (только для отображения)
    @AppStorage("parental_selected_child_id") private var selectedChildId: String = ""
    @AppStorage("parental_selected_child_name") private var selectedChildName: String = ""
    // Legacy key: раньше здесь часто хранилось имя, теперь сохраняем ID для совместимости
    @AppStorage("parental_selected_child") private var legacySelectedChild: String = ""
    
    // Список детей (динамический): ID + имя
    @State private var children: [ChildOption] = []
    private let apiService = APIService.shared
    
    private struct ChildOption: Identifiable, Equatable {
        let id: String
        let name: String
    }
    
    // Уровень защиты по возрасту
    enum AgeGroup: String, CaseIterable {
        case toddler
        case school
        case teen
        case adult
        
        var titleKey: String {
            switch self {
            case .toddler: return "family_age_group_toddler"
            case .school: return "family_age_group_school"
            case .teen: return "family_age_group_teen"
            case .adult: return "family_age_group_adult"
            }
        }
        
        var descriptionKey: String {
            switch self {
            case .toddler: return "family_age_group_toddler_desc"
            case .school: return "family_age_group_school_desc"
            case .teen: return "family_age_group_teen_desc"
            case .adult: return "family_age_group_adult_desc"
            }
        }
        
        static func fromStoredValue(_ value: String) -> AgeGroup {
            if let direct = AgeGroup(rawValue: value) {
                return direct
            }
            let manager = LocalizationManager.shared
            let normalized = value.lowercased()
            let ru = manager.translations[.russian] ?? [:]
            let en = manager.translations[.english] ?? [:]
            let toddlerLabels = Set([
                "1-6",
                ru["family_age_group_toddler"]?.lowercased(),
                en["family_age_group_toddler"]?.lowercased(),
                ru["family_for_1_6"]?.lowercased(),
                en["family_for_1_6"]?.lowercased()
            ].compactMap { $0 })
            let schoolLabels = Set([
                "7-13",
                ru["family_age_group_school"]?.lowercased(),
                en["family_age_group_school"]?.lowercased(),
                ru["family_for_7_13"]?.lowercased(),
                en["family_for_7_13"]?.lowercased()
            ].compactMap { $0 })
            let teenLabels = Set([
                "14-17",
                ru["family_age_group_teen"]?.lowercased(),
                en["family_age_group_teen"]?.lowercased(),
                ru["family_for_14_17"]?.lowercased(),
                en["family_for_14_17"]?.lowercased()
            ].compactMap { $0 })
            let adultLabels = Set([
                "18+",
                ru["family_age_group_adult"]?.lowercased(),
                en["family_age_group_adult"]?.lowercased(),
                ru["family_for_18_plus"]?.lowercased(),
                en["family_for_18_plus"]?.lowercased()
            ].compactMap { $0 })
            if toddlerLabels.contains(normalized) { return .toddler }
            if schoolLabels.contains(normalized) { return .school }
            if teenLabels.contains(normalized) { return .teen }
            if adultLabels.contains(normalized) { return .adult }
            return .school
        }
    }
    
    // Сохранение возраста в UserDefaults
    @AppStorage("parental_age_group") private var selectedAgeGroupRaw: String = AgeGroup.school.rawValue
    
    // Вычисляемое свойство для работы с enum
    private var selectedAgeGroup: AgeGroup {
        get {
            AgeGroup.fromStoredValue(selectedAgeGroupRaw)
        }
        set {
            selectedAgeGroupRaw = newValue.rawValue
        }
    }
    
    // Автоматические правила с сохранением в UserDefaults
    @AppStorage("parental_automated_rules_enabled") private var isAutomatedRulesEnabled: Bool = true // По умолчанию ВКЛЮЧЕНЫ
    @State private var showAutomatedRulesModal = false
    
    // Применение правил при изменении возраста
    private func applyAgeBasedRules() {
        guard isAutomatedRulesEnabled else { return }
        VisualLogger.shared.log(
            "🔵 AUTO RULES apply start child=\(selectedChildName) age=\(selectedAgeGroup.rawValue)",
            level: .info,
            category: "PARENTAL.API"
        )
        
        // Сохраняем настройки в UserDefaults
        let rules: [String: Any] = [
            "selectedChildId": selectedChildId,
            "selectedChildName": selectedChildName,
            "ageGroup": selectedAgeGroup.rawValue,
            "isEnabled": isAutomatedRulesEnabled,
            "appliedDate": Date().timeIntervalSince1970
        ]
        
        // Сохраняем через UserDefaults
        UserDefaults.standard.set(rules, forKey: "parental_control_rules_\(selectedChildId)")
        
        // Логируем применение правил
        print("✅ Rules applied for \(selectedChildName) [\(selectedChildId)], age group: \(selectedAgeGroup.rawValue)")
        
        // ✅ BUILD 96: Используем значения по умолчанию для предотвращения рекурсии
        // В этой функции (FamilyParentalControlSettingsModal) нет доступа к cachedParentalRules из FamilyScreen
        // Используем прямые значения из UserDefaults асинхронно
        let parentalRules = ParentalControlRules(
            websiteBlocking: false,
            appBlocking: false,
            searchBlocking: false,
            safesearch: false,
            screenTimeLimit: nil,
            bedtimeStart: nil,
            bedtimeEnd: nil,
            appLimits: nil,
            geofences: nil
        )
        
        // ✅ BUILD 96: Загружаем значения асинхронно для предотвращения рекурсии
        Task { @MainActor in
            let loadedRules = ParentalControlRules(
                websiteBlocking: UserDefaults.standard.bool(forKey: "parental_website_blocking"),
                appBlocking: UserDefaults.standard.bool(forKey: "parental_app_blocking"),
                searchBlocking: UserDefaults.standard.bool(forKey: "parental_search_blocking"),
                safesearch: UserDefaults.standard.bool(forKey: "parental_safesearch"),
                screenTimeLimit: nil,
                bedtimeStart: nil,
                bedtimeEnd: nil,
                appLimits: nil,
                geofences: nil
            )
            // Используем загруженные правила для применения через API
            // (parentalRules уже используется ниже, поэтому это для будущего использования)
            _ = loadedRules
        }
        
        // Преобразуем возрастную группу в формат API
        let ageGroupString: String = {
            switch selectedAgeGroup {
            case .toddler: return "1-6"
            case .school: return "7-13"
            case .teen: return "14-17"
            case .adult: return "18+"
            }
        }()
        
        manager.applyRules(
            childId: selectedChildId,
            ageGroup: ageGroupString,
            rules: parentalRules
        ) { success, error in
            if success {
                print("✅ Rules applied via API for \(selectedChildName) [\(selectedChildId)]")
                VisualLogger.shared.log(
                    "✅ AUTO RULES apply ok child=\(selectedChildName) age=\(ageGroupString)",
                    level: .success,
                    category: "PARENTAL.API"
                )
            } else {
                print("⚠️ Failed to apply rules: \(error ?? "Unknown error")")
                VisualLogger.shared.log(
                    "❌ AUTO RULES apply failed: \(error ?? "Unknown error")",
                    level: .error,
                    category: "PARENTAL.API"
                )
            }
        }
    }
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("family_parental_settings_title"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.m) {
                // 1. Выбор ребёнка
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text(localizationManager.localized("family_select_child"))
                         .font(.bodyBold)
                         .foregroundColor(.textPrimary)
                     
                    Picker(localizationManager.localized("family_child"), selection: $selectedChildId) {
                        ForEach(children) { child in
                            Text(
                                FamilyMemberDisplayNameFormatter.displayName(
                                    storedName: child.name,
                                    role: .child,
                                    localization: localizationManager
                                )
                            ).tag(child.id)
                        }
                    }
                    .pickerStyle(.segmented)
                    .tint(Color.secondaryGold)
                }
                .padding(Spacing.m)
                .background(Color.backgroundMedium.opacity(0.3))
                .cornerRadius(CornerRadius.medium)
                
                // 2. Уровень защиты по возрасту
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text(localizationManager.localized("family_protection_level"))
                         .font(.bodyBold)
                         .foregroundColor(.textPrimary)
                     
                    Picker(localizationManager.localized("family_age_restrictions"), selection: Binding(
                         get: { selectedAgeGroup },
                         set: { newValue in
                             selectedAgeGroupRaw = newValue.rawValue
                         }
                     )) {
                         ForEach(AgeGroup.allCases, id: \.self) { age in
                             Text(localizationManager.localized(age.titleKey)).tag(age)
                         }
                     }
                    .pickerStyle(.menu)
                    .tint(Color.secondaryGold)
                    .onChange(of: selectedAgeGroupRaw) { _ in
                        // Автоматически применяем правила при изменении возраста
                        applyAgeBasedRules()
                    }
                    
                    Text(localizationManager.localized(selectedAgeGroup.descriptionKey))
                        .font(.caption)
                        .foregroundColor(.textSecondary)
                        .padding(.top, Spacing.xs)
                }
                .padding(Spacing.m)
                .background(Color.backgroundMedium.opacity(0.3))
                .cornerRadius(CornerRadius.medium)

                CompanionParentConsentSection()

                CompanionMemoryManagementSection()

                CompanionPersonalitySection()

                // ProdQA S06 – parent custom blocked sites
                ParentalCustomBlockedSitesSection()
                    .environmentObject(localizationManager)
                
                // 3. Автоматические правила
                FamilyConfigButtonItem(
                    icon: "🤖",
                    title: localizationManager.localized("family_auto_rules_title"),
                    description: isAutomatedRulesEnabled ? localizationManager.localized("family_auto_rules_enabled_desc") : localizationManager.localized("family_auto_rules_disabled_desc"),
                    buttonTitle: localizationManager.localized("family_configure"),
                    action: { showAutomatedRulesModal = true }
                )
                
                Divider()
                    .background(Color.white.opacity(0.2))
                    .padding(.vertical, Spacing.s)
                
                // Информация
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text(localizationManager.localized("family_how_it_works"))
                         .font(.bodyBold)
                         .foregroundColor(.secondaryGold)
                     
                    Text(localizationManager.localized("family_auto_rules"))
                         .font(.caption)
                         .foregroundColor(.textSecondary)
                 }
                .padding(Spacing.m)
                .background(Color.secondaryGold.opacity(0.1))
                .cornerRadius(CornerRadius.medium)
                
                // Кнопка применения правил
                if isAutomatedRulesEnabled {
                    Button(action: {
                        HapticFeedback.impact(.medium)
                        VisualLogger.shared.log(
                            "🟡 AUTO RULES manual apply tapped",
                            level: .info,
                            category: "PARENTAL.UI"
                        )
                        applyAgeBasedRules()
                    }) {
                        Text(localizationManager.localized("family_apply_rules"))
                            .font(.bodyBold)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(Spacing.m)
                    }
                    .padding(.top, Spacing.s)
                }
            }
        }
        .onAppear {
            // ✅ ЗАГРУЗКА ДЕТЕЙ: Загружаем список детей при открытии модала
            loadChildren()
            
            // Применяем правила при открытии модала (если уже включены)
            if isAutomatedRulesEnabled {
                applyAgeBasedRules()
            }
        }
        .onChange(of: selectedChildId) { _ in
            syncSelectedChildName()
            VisualLogger.shared.log(
                "🔄 auto_rules_child = \(selectedChildName)",
                level: .info,
                category: "PARENTAL.UI"
            )
            // Применяем правила при смене ребёнка
            if isAutomatedRulesEnabled {
                applyAgeBasedRules()
            }
        }
        .onChange(of: isAutomatedRulesEnabled) { newValue in
            VisualLogger.shared.log(
                "🔄 parental_automated_rules_enabled = \(newValue)",
                level: .info,
                category: "PARENTAL.UI"
            )
            if newValue {
                // Применяем правила при включении
                applyAgeBasedRules()
            }
            print("✅ Automated rules: \(newValue ? "ON" : "OFF")")
        }
        .sheet(isPresented: $showAutomatedRulesModal) {
            AutomatedRulesModal(isPresented: $showAutomatedRulesModal, isEnabled: $isAutomatedRulesEnabled, ageGroup: selectedAgeGroup) {
                // Обновляем правила при изменении в модале автоматических правил
                applyAgeBasedRules()
            }
            .environmentObject(localizationManager)
        }
        .withVisualLogger()
    }
    
    // ✅ ГИБРИД: сначала кэш (быстро), потом сервер (актуально)
    private func loadChildren() {
        guard let savedData = UserDefaults.standard.data(forKey: "family_members_list"),
              let decoded = try? JSONDecoder().decode([FamilyMemberData].self, from: savedData) else {
            children = []
            print("⚠️ Нет данных о детях в UserDefaults")
            loadChildrenFromServer()
            return
        }
        
        children = decoded
            .filter { member in
                member.role == .child || member.role == .teenager
            }
            .map { ChildOption(id: $0.serverMemberId ?? $0.id, name: $0.name) }
        
        print("✅ Загружено детей: \(children.count)")
        
        // Миграция legacy значения: если там было имя, пытаемся найти и заменить на ID
        if !legacySelectedChild.isEmpty, UUID(uuidString: legacySelectedChild) == nil {
            if let byName = children.first(where: { $0.name == legacySelectedChild }) {
                selectedChildId = byName.id
            }
        }
        
        // Если выбранный ребёнок не в списке, выбираем первого
        if !children.isEmpty && !children.map({ $0.id }).contains(selectedChildId) {
            selectedChildId = children.first?.id ?? ""
        }
        
        syncSelectedChildName()
        loadChildrenFromServer()
    }
    
    private func loadChildrenFromServer() {
        apiService.getFamilyMembers { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let members):
                    let serverChildren = members
                        .filter { $0.role.lowercased() == "child" || $0.role.lowercased() == "teenager" }
                        .map { ChildOption(id: $0.id, name: $0.name) }
                    
                    guard !serverChildren.isEmpty else { return }
                    self.children = serverChildren
                    
                    if !self.children.map({ $0.id }).contains(self.selectedChildId) {
                        self.selectedChildId = self.children.first?.id ?? ""
                    }
                    self.syncSelectedChildName()
                case .failure(let error):
                    print("⚠️ Не удалось обновить список детей с сервера: \(error.localizedDescription)")
                }
            }
        }
    }
    
    private func syncSelectedChildName() {
        if let child = children.first(where: { $0.id == selectedChildId }) {
            selectedChildName = child.name
        }
        // Для обратной совместимости: старый ключ теперь хранит ID
        legacySelectedChild = selectedChildId
    }
}

// MARK: - Automated Rules Modal

struct AutomatedRulesModal: View {
    @Binding var isPresented: Bool
    @Binding var isEnabled: Bool
    let ageGroup: FamilyParentalControlSettingsModal.AgeGroup
    var onRulesChanged: (() -> Void)? = nil
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    // Состояния для правил
    @State private var showAgeBasedFilteringExplanation = false
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("family_auto_rules_modal_title"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.m) {
                // Toggle включения правил
                FamilyContentBlockItem(
                    icon: "🤖",
                    title: localizationManager.localized("family_auto_rules_title"),
                    description: isEnabled ? localizationManager.localized("family_auto_rules_enabled_desc") : localizationManager.localized("family_auto_rules_disabled_desc"),
                    isEnabled: $isEnabled
                )
                .onChange(of: isEnabled) { newValue in
                    // Применяем правила при изменении toggle
                    print("✅ AutomatedRulesModal: rules \(newValue ? "ENABLED" : "DISABLED")")
                    VisualLogger.shared.log(
                        "🔄 automated_rules_modal_enabled = \(newValue)",
                        level: .info,
                        category: "PARENTAL.UI"
                    )
                    if newValue {
                        onRulesChanged?()
                    }
                }
                
                if isEnabled {
                    Divider()
                        .background(Color.white.opacity(0.2))
                        .padding(.vertical, Spacing.s)
                    
                    // Правило 1: Фильтрация контента по возрасту (с объяснением)
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        HStack {
                            Text(localizationManager.localized("family_content_filtering"))
                                .font(.bodyBold)
                                .foregroundColor(.textPrimary)
                            
                            Spacer()
                            
                            Button(action: {
                                HapticFeedback.impact(.light)
                                showAgeBasedFilteringExplanation.toggle()
                            }) {
                                Image(systemName: showAgeBasedFilteringExplanation ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 14))
                                    .foregroundColor(.secondaryGold)
                            }
                        }
                        
                        if showAgeBasedFilteringExplanation {
                            ageBasedFilteringExplanation
                        }
                    }
                    .padding(Spacing.m)
                    .background(Color.backgroundMedium.opacity(0.3))
                    .cornerRadius(CornerRadius.medium)
                }
            }
        }
        .onAppear {
            // Логируем текущее состояние при открытии
            print("✅ AutomatedRulesModal opened: age group \(ageGroup.rawValue), rules state \(isEnabled ? "ON" : "OFF")")
            VisualLogger.shared.log(
                "⚙️ AutomatedRulesModal opened age=\(ageGroup.rawValue) enabled=\(isEnabled)",
                level: .info,
                category: "PARENTAL.UI"
            )
        }
        .withVisualLogger()
    }
    
    private var ageBasedFilteringExplanation: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Divider()
                .background(Color.white.opacity(0.2))
                .padding(.vertical, Spacing.xs)
            
            switch ageGroup {
            case .toddler:
                Text(localizationManager.localized("family_for_1_6"))
                    .font(.bodyBold)
                    .foregroundColor(.textPrimary)
                
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text(localizationManager.localized("family_rules_1_6_youtube"))
                         .font(.caption)
                         .foregroundColor(.textSecondary)
                    Text(localizationManager.localized("family_rules_1_6_cartoons"))
                         .font(.caption)
                         .foregroundColor(.textSecondary)
                    Text(localizationManager.localized("family_rules_1_6_games"))
                         .font(.caption)
                         .foregroundColor(.textSecondary)
                    Text(localizationManager.localized("family_rules_1_6_social"))
                         .font(.caption)
                         .foregroundColor(.dangerRed)
                    Text(localizationManager.localized("family_rules_1_6_messengers"))
                         .font(.caption)
                         .foregroundColor(.dangerRed)
                }
                .font(.caption)
                .foregroundColor(.textSecondary)
                
            case .school:
                Text(localizationManager.localized("family_for_7_13"))
                     .font(.bodyBold)
                     .foregroundColor(.secondaryGold)
                 
                 VStack(alignment: .leading, spacing: 4) {
                     Text(localizationManager.localized("family_rules_7_13_youtube"))
                          .font(.caption)
                          .foregroundColor(.textSecondary)
                     Text(localizationManager.localized("family_rules_7_13_cartoons"))
                          .font(.caption)
                          .foregroundColor(.textSecondary)
                     Text(localizationManager.localized("family_rules_7_13_games"))
                          .font(.caption)
                          .foregroundColor(.textSecondary)
                     Text(localizationManager.localized("family_rules_7_13_social"))
                          .font(.caption)
                          .foregroundColor(.dangerRed)
                     Text(localizationManager.localized("family_rules_7_13_messengers"))
                          .font(.caption)
                          .foregroundColor(.successGreen)
                  }

            case .teen:
                Text(localizationManager.localized("family_for_14_17"))
                    .font(.bodyBold)
                    .foregroundColor(.secondaryGold)
                
                VStack(alignment: .leading, spacing: 4) {
                    Text(localizationManager.localized("family_rules_14_17_youtube"))
                         .font(.caption)
                         .foregroundColor(.textSecondary)
                    Text(localizationManager.localized("family_rules_14_17_cartoons"))
                         .font(.caption)
                         .foregroundColor(.textSecondary)
                    Text(localizationManager.localized("family_rules_14_17_games"))
                         .font(.caption)
                         .foregroundColor(.textSecondary)
                    Text(localizationManager.localized("family_rules_14_17_social"))
                         .font(.caption)
                         .foregroundColor(.successGreen)
                    Text(localizationManager.localized("family_rules_14_17_messengers"))
                         .font(.caption)
                         .foregroundColor(.successGreen)
                 }

            case .adult:
                Text(localizationManager.localized("family_for_18_plus"))
                    .font(.bodyBold)
                    .foregroundColor(.successGreen)
                
                VStack(alignment: .leading, spacing: 4) {
                    Text(localizationManager.localized("family_rules_18_youtube"))
                         .font(.caption)
                         .foregroundColor(.textSecondary)
                    Text(localizationManager.localized("family_rules_18_cartoons"))
                         .font(.caption)
                         .foregroundColor(.textSecondary)
                    Text(localizationManager.localized("family_rules_18_games"))
                         .font(.caption)
                         .foregroundColor(.textSecondary)
                    Text(localizationManager.localized("family_rules_18_social"))
                         .font(.caption)
                         .foregroundColor(.successGreen)
                    Text(localizationManager.localized("family_rules_18_messengers"))
                         .font(.caption)
                         .foregroundColor(.successGreen)
                 }
            }
        }
        .padding(.top, Spacing.xs)
    }
}

// MARK: - Family Member Data Model

// FamilyMemberData moved to global APIModels.swift

// Codable Extensions removed

// MARK: - Family Bypass Protection Modal

struct FamilyBypassProtectionModal: View {
    @Binding var isPresented: Bool
    @Binding var isEnabled: Bool
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    // Manager для обработки защиты от обхода
    @ObservedObject private var manager = ParentalControlManager.shared
    // Manager для включения/выключения Smart DNS профиля
    @ObservedObject private var dnsProtectionManager = DNSProtectionManager.shared
    
    // Выбранный ребёнок (новый ID + legacy fallback)
    @AppStorage("parental_selected_child_id") private var selectedChildId: String = ""
    @AppStorage("parental_selected_child") private var legacySelectedChild: String = ""
    
    // Список детей (динамический)
    @State private var children: [String] = []
    
    // Состояния для 3 переключателей с сохранением в UserDefaults
    @AppStorage("bypass_incognito_enabled") private var isIncognitoDetectionEnabled: Bool = true
    @AppStorage("bypass_tor_enabled") private var isTorDetectionEnabled: Bool = true
    @AppStorage("bypass_proxy_enabled") private var isProxyDetectionEnabled: Bool = true
    
    // Статистика
    @State private var attemptsToday: Int = 0
    @State private var attemptsWeek: Int = 0
    @State private var attemptsBlocked: Int = 0
    
    // Детализация по типам
    @State private var incognitoAttempts: Int = 0
    @State private var torAttempts: Int = 0
    @State private var proxyAttempts: Int = 0
    
    private var effectiveChildId: String {
        if !selectedChildId.isEmpty { return selectedChildId }
        return legacySelectedChild
    }

    /// Параметр для `/dns/config`: UUID или серверный `MEM_…` (как в прод-логах); иначе – без `childId`.
    private var dnsConfigChildId: String? {
        DNSProtectionManager.dnsConfigQueryChildId(from: effectiveChildId)
    }

    private func localizedSmartDNSFailureMessage() -> String {
        let raw = (dnsProtectionManager.lastError ?? "").lowercased()
        if raw.contains("конфигурация dns пуста")
            || raw.contains("ошибка получения конфига")
            || raw.contains("dns configuration") {
            return localizationManager.localized("bypass_smart_dns_reason_no_config")
        }
        if raw.contains("ipc failed")
            || raw.contains("neconfigurationerrordomain")
            || raw.contains("connection invalid")
            || raw.contains("nehelper") {
            return localizationManager.localized("bypass_smart_dns_reason_ipc_failed")
        }
        if raw.contains("не удалось сохранить профиль ios")
            || raw.contains("savetopreferences")
            || raw.contains("save to preferences") {
            return localizationManager.localized("bypass_smart_dns_reason_ios_save")
        }
        if let err = dnsProtectionManager.lastError?.trimmingCharacters(in: .whitespacesAndNewlines), !err.isEmpty {
            return String(format: localizationManager.localized("bypass_smart_dns_reason_detail"), err)
        }
        return localizationManager.localized("bypass_smart_dns_reason_generic")
    }
    
    var body: some View {
        FamilyModalBaseView(
            title: localizationManager.localized("bypass_protection_title"),
            isPresented: $isPresented
        ) {
            VStack(spacing: Spacing.m) {
                // 1. Incognito detection toggle
                FamilyContentBlockItem(
                    icon: "🕶️",
                    title: localizationManager.localized("bypass_incognito_detection"),
                    description: localizationManager.localized("bypass_incognito_desc"),
                    isEnabled: $isIncognitoDetectionEnabled
                )
                
                // 2. Детекция Tor
                FamilyContentBlockItem(
                    icon: "🧅",
                    title: localizationManager.localized("bypass_tor_detection"),
                    description: localizationManager.localized("bypass_tor_desc"),
                    isEnabled: $isTorDetectionEnabled
                )
                
                // 3. Детекция Proxy
                FamilyContentBlockItem(
                    icon: "🔀",
                    title: localizationManager.localized("bypass_proxy_detection"),
                    description: localizationManager.localized("bypass_proxy_desc"),
                    isEnabled: $isProxyDetectionEnabled
                )
                
                if AppStoreBuildPolicy.allowsSmartDNS {
                    FamilyContentBlockItem(
                        icon: "🌐",
                        title: localizationManager.localized("bypass_smart_dns_title"),
                        description: localizationManager.localized(dnsProtectionManager.runtimeState.localizationKey),
                        isEnabled: Binding(
                            get: { dnsProtectionManager.isEnabled },
                            set: { newValue in
                                if newValue {
                                    dnsProtectionManager.enableProtection(childId: dnsConfigChildId)
                                } else {
                                    dnsProtectionManager.disableProtection()
                                }
                            }
                        )
                    )

                    if dnsProtectionManager.runtimeState == .inactive {
                        Text(localizationManager.localized("bypass_smart_dns_desc"))
                            .font(.caption2)
                            .foregroundColor(.white.opacity(0.68))
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, Spacing.m)
                    }

                    if shouldShowSmartDNSSettingsGuide {
                        smartDNSSettingsGuide
                    }

                    if !dnsProtectionManager.isEnabled,
                       let errRaw = dnsProtectionManager.lastError?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !errRaw.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(localizationManager.localized("bypass_smart_dns_debug_label"))
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.warningOrange)
                            Text(localizedSmartDNSFailureMessage())
                                .font(.caption)
                                .foregroundColor(.warningOrange.opacity(0.95))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Spacing.m)
                    }
                }

                Divider()
                    .background(Color.white.opacity(0.2))
                    .padding(.vertical, Spacing.s)
                
                // Статистика
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text(localizationManager.localized("bypass_stats_week"))
                        .font(.bodyBold)
                        .foregroundColor(.secondaryGold)
                    
                    HStack(spacing: Spacing.m) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(localizationManager.localized("bypass_attempts_today"))
                                .font(.caption)
                                .foregroundColor(.textSecondary)
                            Text("\(attemptsToday)")
                                .font(.bodyBold)
                                .foregroundColor(.textPrimary)
                        }
                    }
                    
                    HStack {
                        Text(localizationManager.localized("bypass_blocked"))
                            .font(.caption)
                            .foregroundColor(.textSecondary)
                        Spacer()
                        Text("\(attemptsBlocked)")
                            .font(.bodyBold)
                            .foregroundColor(.successGreen)
                    }
                    
                    // Детализация по типам (с заменой названий)
                    VStack(spacing: Spacing.xs) {
                        HStack {
                            Text(localizationManager.localized("bypass_incognito_type"))
                                .font(.caption)
                                .foregroundColor(.textSecondary)
                            Spacer()
                            Text("\(incognitoAttempts)")
                                .font(.caption)
                                .foregroundColor(.textPrimary)
                        }
                        
                        HStack {
                            Text(localizationManager.localized("bypass_tor_type"))
                                .font(.caption)
                                .foregroundColor(.textSecondary)
                            Spacer()
                            Text("\(torAttempts)")
                                .font(.caption)
                                .foregroundColor(.textPrimary)
                        }
                        
                        HStack {
                            Text(localizationManager.localized("bypass_proxy_type"))
                                .font(.caption)
                                .foregroundColor(.textSecondary)
                            Spacer()
                            Text("\(proxyAttempts)")
                                .font(.caption)
                                .foregroundColor(.textPrimary)
                        }
                    }
                    .padding(.top, Spacing.s)

                    // Статистика за неделю – ниже детального блока
                    HStack {
                        Text(localizationManager.localized("bypass_attempts_week"))
                            .font(.caption)
                            .foregroundColor(.textSecondary)
                        Spacer()
                        Text("\(attemptsWeek)")
                            .font(.bodyBold)
                            .foregroundColor(.warningOrange)
                    }
                    .padding(.top, Spacing.xs)
                }
                .padding(Spacing.m)
                .background(Color.backgroundMedium.opacity(0.3))
                .cornerRadius(CornerRadius.medium)
            }
        }
        .id("bypass_protection_lang_\(localizationManager.currentLanguage.rawValue)")
        .onAppear {
            loadBypassStatistics()
            if AppStoreBuildPolicy.allowsSmartDNS {
                dnsProtectionManager.loadStatus()
            }
        }
        .onChange(of: selectedChildId) { _ in
            loadBypassStatistics()
            if AppStoreBuildPolicy.allowsSmartDNS {
                dnsProtectionManager.loadStatus()
            }
        }
        .onChange(of: isIncognitoDetectionEnabled) { newValue in
            VisualLogger.shared.log(
                "🔄 bypass_incognito_enabled = \(newValue)",
                level: .info,
                category: "PARENTAL.UI"
            )
            applyBypassProtection()
        }
        .onChange(of: isTorDetectionEnabled) { newValue in
            VisualLogger.shared.log(
                "🔄 bypass_tor_enabled = \(newValue)",
                level: .info,
                category: "PARENTAL.UI"
            )
            applyBypassProtection()
        }
        .onChange(of: isProxyDetectionEnabled) { newValue in
            VisualLogger.shared.log(
                "🔄 bypass_proxy_enabled = \(newValue)",
                level: .info,
                category: "PARENTAL.UI"
            )
            applyBypassProtection()
        }
        .withVisualLogger()
    }

    private var shouldShowSmartDNSSettingsGuide: Bool {
        dnsProtectionManager.runtimeState == .needsSystemEnable
            || dnsProtectionManager.runtimeState == .simulatorPreview
    }

    @ViewBuilder
    private var smartDNSSettingsGuide: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(localizationManager.localized("bypass_smart_dns_guide_title"))
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondaryGold)
            Text(localizationManager.localized("bypass_smart_dns_guide_step_1"))
            Text(localizationManager.localized("bypass_smart_dns_guide_step_2"))
            Text(localizationManager.localized("bypass_smart_dns_guide_step_3"))
            Text(localizationManager.localized("bypass_smart_dns_guide_limit"))
                .foregroundColor(.white.opacity(0.58))

            Button {
                openSmartDNSSettings()
            } label: {
                Label(
                    localizationManager.localized("bypass_smart_dns_open_settings"),
                    systemImage: "gearshape.fill"
                )
                .font(.caption.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundColor(.secondaryGold)
            .accessibilityIdentifier("smart_dns_open_settings")
        }
        .font(.caption2)
        .foregroundColor(.white.opacity(0.76))
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Spacing.m)
        .accessibilityIdentifier("smart_dns_settings_guide")
    }

    private func openSmartDNSSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
    
    private func loadBypassStatistics() {
        // Загружаем статистику из API через manager
        manager.getBypassStats(childId: effectiveChildId) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let stats):
                    self.attemptsToday = stats.today
                    self.attemptsWeek = stats.week
                    self.attemptsBlocked = stats.blocked
                    self.incognitoAttempts = stats.incognito
                    self.torAttempts = stats.tor
                    self.proxyAttempts = stats.proxy
                case .failure(let error):
                    print("⚠️ Failed to load bypass statistics: \(error.localizedDescription)")
                    let local = manager.localBypassAggregates(
                        for: effectiveChildId.isEmpty ? nil : effectiveChildId
                    )
                    attemptsToday = local.today
                    attemptsWeek = local.week
                    attemptsBlocked = local.blocked
                    incognitoAttempts = local.incognito
                    torAttempts = local.tor
                    proxyAttempts = local.proxy
                }
            }
        }
    }
    
    private func applyBypassProtection() {
        // Применяем настройки защиты от обхода через API
        manager.applyBypassProtection(
            childId: effectiveChildId,
            incognito: isIncognitoDetectionEnabled,
            tor: isTorDetectionEnabled,
            proxy: isProxyDetectionEnabled
        ) { success, errorMessage in
            DispatchQueue.main.async {
                if success {
                    print("✅ Bypass protection applied: Incognito=\(self.isIncognitoDetectionEnabled), Tor=\(self.isTorDetectionEnabled), Proxy=\(self.isProxyDetectionEnabled)")
                    // Обновляем статистику после применения
                    self.loadBypassStatistics()
                } else {
                    print("❌ Failed to apply bypass protection: \(errorMessage ?? "Unknown error")")
                }
            }
        }
    }
}

struct FamilyRolesHelpView: View {
    @EnvironmentObject private var localizationManager: LocalizationManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 14) {
                    Text(localizationManager.localized("family_roles_help_title"))
                        .font(.headline)
                        .foregroundColor(.textPrimary)
                    Text(localizationManager.localized("family_roles_help_body_roles"))
                        .font(.body)
                        .foregroundColor(.textSecondary)
                    Text(localizationManager.localized("family_roles_help_body_apple_sharing"))
                        .font(.body)
                        .foregroundColor(.textSecondary)
                }
                .padding(Spacing.m)
            }
            .background(StormMeshBackground(variant: .family))
            .navigationTitle(localizationManager.localized("family_roles_profiles_title"))
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(localizationManager.localized("companion_conversation_done")) { dismiss() }
                }
            }
        }
    }
}

struct FamilyScreen_Previews: PreviewProvider {
    static var previews: some View {
        FamilyScreen()
    }
}

import SwiftUI
import UIKit

// ✅ BUILD 112: Оптимизация - используем статические ссылки вместо computed properties
// Master Logger for screen logging
private let logger = MasterLogger.shared
// Visual Logger for on-screen display
private let visualLogger = VisualLogger.shared

// ✅ BUILD 99 КРИТИЧЕСКОЕ ИСПРАВЛЕНИЕ: Глобальные флаги для защиты от рекурсии
// @State не работает при пересоздании View, поэтому используем глобальные флаги с NSLock
private var isUpdatingExpirationTextGlobal: Bool = false
private let expirationTextUpdateLock = NSLock()

struct MainScreen: View {
    private enum HomeChatDestination: String, CaseIterable {
        case family
        case ai
    }
    private enum HomeChatDefaultMode: String, CaseIterable {
        case family
        case ai
        case last
        case smart
    }

    @State private var aiQuestion: String = ""
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var mainViewModel: MainViewModel
    @State private var hasAppeared = false
    @EnvironmentObject private var subscriptionManager: SubscriptionManager
    @EnvironmentObject private var localizationManager: LocalizationManager
    @EnvironmentObject private var navigationManager: NavigationManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.sizeCategory) private var sizeCategory
    @AppStorage(AliveIconDiscStyle.storageKey) private var iconDiscStyleRaw: String = AliveIconDiscStyle.defaultStyle.rawValue
    @State private var profileImage: UIImage? = nil
    @AppStorage("subscription_expires_at_iso") private var subscriptionExpiresAtIso: String = ""
    @AppStorage("antivirusEnabled") private var antivirusEnabled = true
    /// Green orbit dot = last opened door (not antivirus). Default: Safety.
    @AppStorage("main_orbit_last_door_id") private var lastOrbitDoorId: String = "main_orbit_door_safety"
    @AppStorage("home_chat_destination") private var homeChatDestinationRaw: String = HomeChatDestination.family.rawValue
    @AppStorage("home_chat_default_mode") private var homeChatDefaultModeRaw: String = HomeChatDefaultMode.last.rawValue
    @AppStorage("home_chat_last_family_activity_at") private var lastFamilyActivityAt: Double = 0
    @AppStorage("home_chat_last_ai_activity_at") private var lastAIActivityAt: Double = 0
    // ✅ ИСПРАВЛЕНИЕ BUILD 92: Используем @AppStorage для onboarding вместо UserDefaults.standard
    // Это безопасно, так как мы НЕ используем его в .id() или computed properties
    @AppStorage(AppConfig.UserDefaultsKeys.hasCompletedOnboarding) private var hasCompletedOnboarding: Bool = false
    
    // ✅ ИСПРАВЛЕНИЕ BUILD 91+: Кешированное значение для предотвращения рекурсии
    // Вместо computed property используем @State, который обновляется только при изменении subscriptionExpiresAtIso
    @State private var cachedExpirationText: String? = nil
    
    // ✅ BUILD 100: Рефакторинг - используем DateFormatterService вместо статических форматтеров
    // Централизованное управление форматтерами предотвращает рекурсию и упрощает поддержку
    private let dateFormatterService = DateFormatterService.shared
    
    // ✅ BUILD 99: Защита от рекурсии теперь через глобальный флаг (см. выше)
    // @State не работает при пересоздании View, поэтому используем глобальный флаг
    
    var body: some View {
        ZStack {
            // Фон — Storm Mesh hub (Batch 1a)
            StormMeshBackground(variant: .hub)
            
            VStack(spacing: 0) {
                // ✅ УДАЛЕНО: Декораторы времени и заряда/сети - они больше не нужны
                // Заголовок - логотип слева, профиль справа
                // SE bug: wide NY title + 2×44 circles overflowed HStack → both disks clipped.
                HStack(spacing: 8) {
                    // Q1: слева всегда логотип приложения (не аватар профиля).
                    Group {
                        if UIImage(named: "app_icon") != nil || UIImage(named: "AppIcon") != nil {
                            Image("app_icon")
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: mainHeaderAvatarSize, height: mainHeaderAvatarSize)
                                .clipShape(Circle())
                                .overlay(
                                    Circle()
                                        .stroke(Color.secondaryGold, lineWidth: 2)
                                )
                        } else {
                            Circle()
                                .fill(Color.secondaryGold.opacity(0.2))
                                .frame(width: mainHeaderAvatarSize, height: mainHeaderAvatarSize)
                                .overlay(
                                    Text("🦄")
                                        .font(.system(size: mainHeaderAvatarSize * 0.5))
                                )
                                .overlay(
                                    Circle()
                                        .stroke(Color.secondaryGold, lineWidth: 2)
                                )
                        }
                    }
                    .shadow(color: Color.secondaryGold.opacity(0.35), radius: 3, y: 1)
                    .layoutPriority(2)
                    .accessibilityLabel("Логотип ALADDIN")

                    VStack(alignment: .leading, spacing: 2) {
                        Text(localizationManager.localized("main_aladdin_title"))
                            .font(AladdinFamilyType.title3(weight: .bold))
                            .foregroundColor(.secondaryGold)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .allowsTightening(true)
                            .shadow(color: Color.secondaryGold.opacity(0.35), radius: 4)
                            .dynamicTypeSize(.medium ... .large)
                            .accessibilityLabel("Название приложения ALADDIN")

                        Text(localizationManager.localized("main_ai_protection"))
                            .font(AladdinFamilyType.caption(weight: .medium))
                            .foregroundColor(.white.opacity(0.7))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .dynamicTypeSize(.small ... .medium)
                            .accessibilityLabel("Описание: AI Защита семьи")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(0)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("ALADDIN - AI Защита семьи")

                    // Кнопка профиля - ПРАВЫЙ УГОЛ (через NavigationManager)
                    Button(action: {
                        HapticFeedback.impact(.light)
                        navigationManager.navigateTo(.profile)
                    }) {
                        ZStack {
                            Circle()
                                .fill(Color.secondaryGold)
                                .frame(width: mainHeaderAvatarSize, height: mainHeaderAvatarSize)

                            if let profileImage = profileImage {
                                Image(uiImage: profileImage)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                                    .frame(width: mainHeaderAvatarSize, height: mainHeaderAvatarSize)
                                    .clipShape(Circle())
                                    .overlay(
                                        Circle()
                                            .stroke(Color.secondaryGold, lineWidth: 2)
                                    )
                            } else {
                                AliveGlyph(id: .profile, size: mainHeaderAvatarSize * 0.64) {
                                    Text("👤")
                                        .font(.system(size: mainHeaderAvatarSize * 0.4, weight: .bold))
                                        .foregroundColor(.white)
                                }
                            }
                        }
                        .shadow(color: Color.secondaryGold.opacity(0.3), radius: 3, y: 1)
                    }
                    .layoutPriority(2)
                    .accessibilityIdentifier("main_nav_profile")
                    .accessibilityLabel("Открыть профиль")
                    .accessibilityHint("Нажмите для перехода в профиль пользователя")
                }
                .frame(maxWidth: .infinity)
                // Visible gutters on SE — disks must stay fully on-screen.
                .padding(.horizontal, mainHeaderHorizontalPadding)
                .padding(.bottom, 20)
                
                homeContent
                if (AliveIconDiscStyle(rawValue: iconDiscStyleRaw) ?? AliveIconDiscStyle.defaultStyle) != .legacy {
                    legacyBottomBar
                }
            }
        }
        .task {
            // ✅ BUILD 99: Заменено .onAppear на .task для предотвращения повторных вызовов при обновлении View
            // ✅ КРИТИЧНО: Логирование для TestFlight (работает в RELEASE)
            let startTime = Date()
            let logPrefix = "🔍 MainScreen.task"
            
            // Важно: не используем глобальный флаг, иначе после добавления пользователей
            // повторный вход на MainScreen может не вызвать mainViewModel.onAppear() и оставить 0/Free.
            
            // Сохраняем в UserDefaults для получения после краша
            var debugLog: [String] = []
            debugLog.append("\(logPrefix) START - \(Date())")
            
            // ✅ ИСПРАВЛЕНИЕ: Предотвращаем двойной вызов onAppear (дополнительная защита)
            guard !hasAppeared else {
                let message = "\(logPrefix) Повторный вызов пропущен (hasAppeared)"
                print("⚠️ \(message)")
                debugLog.append("⚠️ \(message)")
                // ✅ ИСПРАВЛЕНИЕ BUILD 92: Сохраняем логи асинхронно (копируем массив для безопасности)
                let logCopy = debugLog
                Task {
                    saveDebugLog(logCopy)
                }
                return
            }
            hasAppeared = true
            debugLog.append("✅ hasAppeared установлен в true")

            // ✅ BUILD 110: Удален logger.screenLoad для абсолютной тишины на старте
            debugLog.append("✅ logger.screenLoad пропущен (BUILD 110)")

            // ✅ ИСПРАВЛЕНИЕ BUILD 92: Используем @AppStorage вместо UserDefaults.standard
            // Это безопасно, так как мы НЕ используем его в .id() или computed properties
            // Источник истины — UserDefaults (как NavigationManager.init), не только @AppStorage:
            // после NavigationLink→Настройки→Назад @AppStorage может отставать и ошибочно кидать на онбординг.
            let onboardingDoneUD = UserDefaults.standard.bool(forKey: AppConfig.UserDefaultsKeys.hasCompletedOnboarding)
            if onboardingDoneUD && !hasCompletedOnboarding {
                hasCompletedOnboarding = true
            }
            debugLog.append("✅ onboardingDone AppStorage=\(hasCompletedOnboarding) UD=\(onboardingDoneUD)")
            if !onboardingDoneUD {
                let message = "Onboarding not completed (UserDefaults), redirecting back"
                debugLog.append("⚠️ \(message)")
                let logCopy = debugLog
                Task {
                    saveDebugLog(logCopy)
                }
                navigationManager.currentScreen = .onboarding
                return
            }

            // ✅ ИСПРАВЛЕНИЕ BUILD 92: УБРАНО чтение UserDefaults в onAppear - может вызывать рекурсию с @AppStorage
            // Member ID проверка перенесена в отдельную функцию, вызываемую асинхронно

            debugLog.append("✅ Загрузка profileImage...")
            loadProfileImage()
            debugLog.append("✅ profileImage загружен")

            // ✅ ВЫЗОВ onAppear MainViewModel для автоматической загрузки данных из API
            debugLog.append("✅ Вызов mainViewModel.onAppear()...")
            mainViewModel.onAppear()
            debugLog.append("✅ mainViewModel.onAppear() завершен")
            
            // ✅ BUILD 100: Асинхронное обновление кеша expiration text для предотвращения рекурсии
            // Читаем значение один раз и передаем в функцию, чтобы избежать повторного чтения @AppStorage
            // Sync intentionally happens via .onAppear/.scenePhase to avoid duplicate startup bursts.
            let currentExpiresAt = subscriptionExpiresAtIso
            await updateExpirationTextCache(from: currentExpiresAt)
            debugLog.append("✅ cachedExpirationText инициализирован")
            
            let duration = Date().timeIntervalSince(startTime)
            debugLog.append("✅ \(logPrefix) COMPLETE - Duration: \(String(format: "%.3f", duration))s")
            // ✅ ИСПРАВЛЕНИЕ BUILD 92: Сохраняем логи асинхронно, чтобы избежать рекурсии с @AppStorage (копируем массив для безопасности)
            let logCopy = debugLog
            Task {
                saveDebugLog(logCopy)
            }

            // Системная оценка: не раньше 21 дня и не в онбординге.
            await AppStoreReviewPrompt.considerSystemPromptFromQuietScreen()
        }
        .onAppear {
            HomeEntryHaptic.playIfNeeded(reduceMotion: reduceMotion)
            // perf-1-01: subscription sync отложен — не блокирует первый кадр (.task уже вызвал onAppear).
            guard hasAppeared else { return }
            Task {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                await subscriptionManager.syncSubscriptionOnMainScreenAppear()
                mainViewModel.requestRefreshDebounced()
            }
        }
        .onChange(of: scenePhase) { newPhase in
            if newPhase == .background {
                HomeEntryHaptic.resetForNextForeground()
            } else if newPhase == .active {
                HomeEntryHaptic.playIfNeeded(reduceMotion: reduceMotion)
                Task { await subscriptionManager.syncSubscriptionOnMainScreenAppear() }
                mainViewModel.requestRefreshDebounced()
            }
        }
        .onChange(of: localizationManager.currentLanguage) { _ in
            Task { await updateExpirationTextCache(from: subscriptionExpiresAtIso) }
        }
        // ✅ ИСПРАВЛЕНИЕ BUILD 92: УБРАН .id() с localizationManager - может вызывать рекурсию с @AppStorage
        // localizationManager.currentLanguage читает из UserDefaults, что может вызвать рекурсию
        // View будет обновляться автоматически через @EnvironmentObject
    }
    
    // MARK: - Profile Image Management
    
    private func loadProfileImage() {
        // ✅ BUILD 113: Абсолютная детоксикация. 
        // Удалены все вызовы visualLogger.log и print, которые могут вызвать рекурсию при старте.
        
        // ШАГ 1: Проверка на Main Thread (важно для UI)
        if !Thread.isMainThread {
            DispatchQueue.main.async {
                self.loadProfileImage()
            }
            return
        }
        
        // ШАГ 2: Загрузка изображения через Singleton
        let image = ProfileImageManager.shared.loadProfileImage(for: .main)
        
        if let image = image {
            profileImage = image
        }
    }
    
    // MARK: - Debug Logging для TestFlight
    
    /// Сохраняет debug логи в UserDefaults для получения после краша
    private func saveDebugLog(_ logs: [String]) {
        let key = "main_screen_debug_log"
        let logText = logs.joined(separator: "\n")
        
        // Сохраняем текущий лог
        UserDefaults.standard.set(logText, forKey: key)
        
        // Добавляем к истории (последние 5 запусков)
        var history = UserDefaults.standard.stringArray(forKey: "\(key)_history") ?? []
        history.append(logText)
        if history.count > 5 {
            history.removeFirst()
        }
        UserDefaults.standard.set(history, forKey: "\(key)_history")
        UserDefaults.standard.synchronize()
        
        // Также сохраняем в файл для TestFlight
        saveDebugLogToFile(logs)
    }
    
    /// Сохраняет debug логи в файл (работает в RELEASE/TestFlight)
    private func saveDebugLogToFile(_ logs: [String]) {
        guard let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return
        }
        
        let logFile = documentsPath.appendingPathComponent("main_screen_debug_log.txt")
        let logText = logs.joined(separator: "\n")
        
        do {
            try logText.write(to: logFile, atomically: true, encoding: .utf8)
            UserDefaults.standard.set(logFile.path, forKey: "main_screen_debug_log_file_path")
            UserDefaults.standard.synchronize()
        } catch {
            // Игнорируем ошибки записи файла
        }
    }
    
    /// Сохраняет логи инициализации MainScreen
    private func saveInitDebugLog(_ logs: [String]) {
        let key = "main_screen_init_debug_log"
        let logText = logs.joined(separator: "\n")
        UserDefaults.standard.set(logText, forKey: key)
        
        // Добавляем к истории
        var history = UserDefaults.standard.stringArray(forKey: "\(key)_history") ?? []
        history.append(logText)
        if history.count > 5 {
            history.removeFirst()
        }
        UserDefaults.standard.set(history, forKey: "\(key)_history")
        UserDefaults.standard.synchronize()
    }
    
    /// Сохраняет логи body MainScreen
    private func saveBodyDebugLog(_ logs: [String]) {
        let key = "main_screen_body_debug_log"
        let logText = logs.joined(separator: "\n")
        UserDefaults.standard.set(logText, forKey: key)
        
        // Добавляем к истории
        var history = UserDefaults.standard.stringArray(forKey: "\(key)_history") ?? []
        history.append(logText)
        if history.count > 5 {
            history.removeFirst()
        }
        UserDefaults.standard.set(history, forKey: "\(key)_history")
        UserDefaults.standard.synchronize()
    }
    
    /// Сохраняет логи loadProfileImage
    private func saveLoadProfileImageDebugLog(_ logs: [String]) {
        let key = "main_screen_load_profile_image_debug_log"
        let logText = logs.joined(separator: "\n")
        UserDefaults.standard.set(logText, forKey: key)
        
        // Добавляем к истории
        var history = UserDefaults.standard.stringArray(forKey: "\(key)_history") ?? []
        history.append(logText)
        if history.count > 5 {
            history.removeFirst()
        }
        UserDefaults.standard.set(history, forKey: "\(key)_history")
        UserDefaults.standard.synchronize()
    }
    
    /// Прежняя полоса для «Золото» и «Иконки». «Классика» рисует новые кнопки на корне.
    private var legacyBottomBar: some View {
        HStack(spacing: 0) {
            legacyTab(titleKey: "main_tab_game", glyph: .unicorn, fallback: "🦄", identifier: "main_tab_game") {
                navigationManager.navigateTo(.childRewards)
            }
            legacyTab(titleKey: "main_tab_aladdin_kids", glyph: .kids, fallback: "✨", identifier: "main_tab_aladdin_kids") {
                navigationManager.navigateTo(.childInterface)
            }
            legacyTab(titleKey: "main_tab_notifications", glyph: .notif, fallback: "🔔", identifier: "main_tab_notifications") {
                navigationManager.navigateTo(.notifications)
            }
            legacyTab(titleKey: "main_tab_profile", glyph: .profile, fallback: "👤", identifier: "main_tab_profile") {
                navigationManager.navigateTo(.profile)
            }
            legacyTab(titleKey: "main_tab_devices", glyph: .devices, fallback: "📱", identifier: "main_tab_devices") {
                navigationManager.navigateTo(.devices)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 2)
        .aladdinProductCard(cornerRadius: 20)
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
    }

    private func legacyTab(
        titleKey: String,
        glyph: AliveIconID,
        fallback: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: {
            HapticFeedback.impact(.light)
            action()
        }) {
            VStack(spacing: 4) {
                AliveGlyph(id: glyph, size: 28) {
                    Text(fallback)
                        .font(.system(size: 20))
                }
                Text(localizationManager.localized(titleKey))
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(localizationManager.localized(titleKey))
    }

    // MARK: - Home Content
    
    private var homeContent: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(spacing: Spacing.l) {
                if sizeCategory.isAccessibilityCategory {
                    mainOrbitA11yFallbackList
                } else {
                    MainOrbitBlock(
                        doors: mainOrbitDoorSpecs,
                        reduceMotion: reduceMotion,
                        layoutWidth: mainOrbitLayoutWidth
                    )
                    .environmentObject(localizationManager)

                    MainOrbitStartCTA(reduceMotion: reduceMotion) {
                        navigationManager.navigateToSimpleHome()
                    }
                    .environmentObject(localizationManager)
                }

                        // FAMILY статус - большая карточка (side gutters via parent padding)
                        VStack(spacing: 12) {
                            // Заголовок с капсулой статуса
                            HStack(alignment: .top) {
                                Text("👨‍👩‍👧‍👦")
                                    .font(.system(size: 18))
                                
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(localizationManager.localized("main_family_header_title"))
                                        .font(AladdinFamilyType.body(weight: .bold))
                                        .foregroundColor(.black)
                                    // Чип слотов: «N из M» — только из effectiveFamilyDisplay (W-pre-A).
                                    let familyDisplay = subscriptionManager.effectiveFamilyDisplay()
                                    Text(
                                        localizationManager.localized(
                                            "main_family_header_member_slots",
                                            familyDisplay.slotsUsed,
                                            familyDisplay.slotsMax
                                        )
                                    )
                                    .font(AladdinFamilyType.caption2(weight: .semibold))
                                    .foregroundColor(.black.opacity(0.88))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(
                                        Capsule()
                                            .fill(Color.black.opacity(0.14))
                                    )
                                    .id("family_tariff_chip_\(subscriptionManager.subscriptionDisplayEpoch)_\(tariffRowViewIdentity)")
                                    .accessibilityLabel(
                                        localizationManager.localized(
                                            "main_family_header_member_slots",
                                            familyDisplay.slotsUsed,
                                            familyDisplay.slotsMax
                                        )
                                    )
                                }
                                
                                Spacer()

                                // Капсула = статус защиты семьи (API), не путать с тарифом подписи ниже.
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(localizationManager.localized("main_family_protection_badge_caption"))
                                        .font(AladdinFamilyType.caption2(weight: .medium))
                                        .foregroundColor(.black.opacity(0.55))
                                        .minimumScaleFactor(0.85)
                                        .multilineTextAlignment(.trailing)
                                        .accessibilityHidden(true)

                                    FamilyStatusBadge(
                                        status: mainViewModel.familyProtectionStatus,
                                        localizationManager: localizationManager,
                                        action: {
                                            HapticFeedback.impact(reduceMotion ? .soft : .light)
                                            navigationManager.navigateTo(.family)
                                        }
                                    )
                                }
                                .accessibilityElement(children: .combine)
                                .accessibilityLabel(
                                    "\(localizationManager.localized("main_family_protection_badge_caption")). \(localizationManager.localized(mainViewModel.familyProtectionStatus.titleLocalizationKey))"
                                )
                            }
                            .onAppear {
                                // ✅ BUILD 115: Восстановлена отладка ID пользователя из бэкапа
                                let memberId = UserDefaults.standard.string(forKey: "your_member_id")
                                logger.business("🔍 MainScreen: Проверка ID пользователя")
                                logger.business("   - your_member_id = \(memberId ?? "nil")")
                                if let id = memberId, !id.isEmpty {
                                    logger.business("✅ MainScreen: ID найден и будет отображен: \(id)")
                                } else {
                                    logger.business("⚠️ MainScreen: ID не найден в UserDefaults!")
                                    logger.business("   - ID будет отображаться только после регистрации/присоединения к семье")
                                }
                            }
                            
                            // Информация о семье — слоты/тариф из effectiveFamilyDisplay (W-pre-A).
                            let familyDisplayBody = subscriptionManager.effectiveFamilyDisplay()
                            VStack(alignment: .leading, spacing: 3) {
                                // SSOT: 2nd %d = real devices (DevicesScreen / FamilyDevicesCountStore),
                                // NOT slotsMax (that is the «1 из 3» chip — caused false «Устройств: 3»).
                                Text(localizationManager.localized(
                                    "main_family_info",
                                    mainViewModel.familyMembers,
                                    mainViewModel.devicesProtected
                                ))
                                    .font(AladdinFamilyType.caption(weight: .regular))
                                    .foregroundColor(.black)
                                
                                // Сообщение статуса (из API или fallback)
                                Text(localizationManager.localized(mainViewModel.familyProtectionStatus.messageLocalizationKey))
                                    .font(AladdinFamilyType.caption(weight: .regular))
                                    .foregroundColor(.black)
                                
                                Text(localizationManager.localized("main_family_network_protection_info", mainViewModel.threatsBlocked))
                                    .font(AladdinFamilyType.caption(weight: .regular))
                                    .foregroundColor(.black)

                                // Подпись тарифа (канон): цвет карточки + эта строка; слоты — чип в шапке.
                                // QA-T01: pending → «Проверяем тариф…» — never paint Базовый as final.
                                Text(
                                    "\(localizationManager.localized("main_family_tariff_label")) \(currentTariffDisplayName)"
                                )
                                    .font(AladdinFamilyType.caption(weight: .bold))
                                    .foregroundColor(.black)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .accessibilityIdentifier(
                                        subscriptionManager.isTariffDisplayPending
                                            ? "main_family_tariff_pending"
                                            : "main_family_tariff_label"
                                    )
                                    .id("tariff_\(subscriptionManager.subscriptionDisplayEpoch)_\(tariffRowViewIdentity)")

                                // Variant 1: member ID under tariff — one line, full width, copyable.
                                familyMemberIdCopyRow

                                if !subscriptionManager.isTariffDisplayPending,
                                   let days = familyDisplayBody.trialDaysRemaining {
                                    Text(localizationManager.localized("main_family_trial_days_left", days))
                                        .font(AladdinFamilyType.caption(weight: .semibold))
                                        .foregroundColor(.black.opacity(0.85))
                                }

                                if !subscriptionManager.isTariffDisplayPending,
                                   subscriptionManager.shouldShowTrialEndedBanner {
                                    HStack(alignment: .top, spacing: 6) {
                                        Text(localizationManager.localized("main_family_trial_ended_banner"))
                                            .font(AladdinFamilyType.caption(weight: .semibold))
                                            .foregroundColor(.black)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Spacer(minLength: 4)
                                        Button(localizationManager.localized("main_family_trial_ended_dismiss")) {
                                            subscriptionManager.dismissTrialEndedBanner()
                                        }
                                        .font(AladdinFamilyType.caption(weight: .bold))
                                        .foregroundColor(.black.opacity(0.7))
                                    }
                                    .padding(6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(Color.black.opacity(0.12))
                                    )
                                    .accessibilityIdentifier("main_family_trial_ended_banner")
                                }

                                if familyDisplayBody.isOverCapacity {
                                    Text(localizationManager.localized(
                                        "main_family_over_capacity_banner",
                                        familyDisplayBody.slotsUsed,
                                        familyDisplayBody.slotsMax
                                    ))
                                    .font(AladdinFamilyType.caption(weight: .semibold))
                                    .foregroundColor(.black)
                                    .padding(6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(Color.black.opacity(0.12))
                                    )
                                    .accessibilityIdentifier("main_family_over_capacity_banner")
                                }

                                // P0.7 TR: W-pre-D restore CTA — honest date from recoverableTrialEndDate
                                // («Вернуть пробный до {date}»). NOT family seats strip. Prefer date over «ещё N дней».
                                if !subscriptionManager.isTariffDisplayPending,
                                   subscriptionManager.canRestoreRecoverableTrial,
                                   let end = subscriptionManager.recoverableTrialEndDate {
                                    Button {
                                        Task { @MainActor in
                                            await SubscriptionManager.shared.activateTrialIfNeeded()
                                            if SubscriptionManager.shared.getCurrentLevel() == .trial {
                                                SubscriptionManager.shared.clearRecoverableTrialMarker()
                                            }
                                        }
                                    } label: {
                                        Text(localizationManager.localized(
                                            "main_family_restore_trial_cta",
                                            dateFormatterService.formatDisplayDate(end)
                                        ))
                                        .font(AladdinFamilyType.caption(weight: .bold))
                                        .foregroundColor(.secondaryGold)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .accessibilityLabel(
                                            localizationManager.localized(
                                                "main_family_restore_trial_cta",
                                                dateFormatterService.formatDisplayDate(end)
                                            )
                                        )
                                    }
                                    .buttonStyle(PlainButtonStyle())
                                    .accessibilityIdentifier("main_family_restore_trial_cta")
                                } else if subscriptionManager.familyTrialAvailable {
                                    Button {
                                        Task { @MainActor in
                                            await SubscriptionManager.shared.startServerConfirmedFamilyTrial()
                                        }
                                    } label: {
                                        Text(localizationManager.localized("main_family_start_trial_cta"))
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundColor(.secondaryGold)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .buttonStyle(PlainButtonStyle())
                                    .disabled(subscriptionManager.isLoading)
                                    .accessibilityIdentifier("main_family_start_trial_cta")
                                }

                                // Device QA 2026-11-15: removed visible «QA: цвет trial · slots SSOT» —
                                // debug-only noise on green family card (slots still via SSOT internally).

                                // Не показываем «до …» на чистом Бесплатном (stale ISO от старого trial).
                                if familyDisplayBody.level != .free,
                                   let expirationText = cachedExpirationText {
                                    Text("\(localizationManager.localized("main_family_subscription_valid_until")) \(expirationText)")
                                        .font(AladdinFamilyType.caption(weight: .regular))
                                        .foregroundColor(.black)
                                }
                            }

                            VoiceSafetyNowChip {
                                VoiceSafetyNowStore.markPendingOpen()
                                NotificationCenter.default.post(name: .navigateToVoiceNotes, object: nil)
                            }
                            .environmentObject(localizationManager)
                            
                            // Кнопки действий — стеклянно-золотой язык (§15)
                            HStack(spacing: 8) {
                                Button(action: {
                                    HapticFeedback.impact(reduceMotion ? .soft : .light)
                                    navigationManager.navigateTo(.family)
                                }) {
                                    Text(localizationManager.localized("main_family_manage"))
                                        .font(AladdinFamilyType.subheadline(weight: .bold))
                                        .foregroundColor(.secondaryGold)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 36)
                                        .background(
                                            RoundedRectangle(cornerRadius: CornerRadius.small, style: .continuous)
                                                .fill(.ultraThinMaterial)
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: CornerRadius.small, style: .continuous)
                                                        .fill(Color.black.opacity(0.55))
                                                )
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: CornerRadius.small, style: .continuous)
                                                        .stroke(Color.secondaryGold.opacity(0.55), lineWidth: 1.5)
                                                )
                                        )
                                }
                                .accessibilityIdentifier("main_nav_family_manage")
                                
                                Button(action: {
                                    HapticFeedback.impact(reduceMotion ? .soft : .light)
                                    // Та же семья: помечаем admin-add, чтобы createFamily() вызвал addFamilyMember, а не family/create
                                    let fid = (FamilyLocalStore.loadPersistedFamilyId() ?? "")
                                        .trimmingCharacters(in: .whitespacesAndNewlines)
                                    if !fid.isEmpty {
                                        UserDefaults.standard.set(true, forKey: "admin_add_mode")
                                        UserDefaults.standard.synchronize()
                                    }
                                    navigationManager.openFamilyConnect(mode: .full)
                                }) {
                                    Text(localizationManager.localized("main_family_add_member"))
                                        .font(AladdinFamilyType.subheadline(weight: .bold))
                                        .foregroundColor(.secondaryGold)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 36)
                                        .background(
                                            RoundedRectangle(cornerRadius: CornerRadius.small, style: .continuous)
                                                .fill(.ultraThinMaterial)
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: CornerRadius.small, style: .continuous)
                                                        .fill(Color.black.opacity(0.55))
                                                )
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: CornerRadius.small, style: .continuous)
                                                        .stroke(Color.secondaryGold.opacity(0.55), lineWidth: 1.5)
                                                )
                                        )
                                }
                            }
                        }
                        .padding(Spacing.s)
                        .background(
                            RoundedRectangle(cornerRadius: CornerRadius.large, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [currentTariffColor, currentTariffColor.opacity(0.85)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                // Matte glass like Start CTA / orbit doors (tariff color still shows through).
                                .overlay(
                                    RoundedRectangle(cornerRadius: CornerRadius.large, style: .continuous)
                                        .fill(.ultraThinMaterial)
                                        .opacity(0.42)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: CornerRadius.large, style: .continuous)
                                        .fill(Color.white.opacity(0.08))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: CornerRadius.large, style: .continuous)
                                        .stroke(Color.secondaryGold.opacity(0.78), lineWidth: 2)
                                )
                        )
                        // Tight shadow so gold stroke doesn't look edge-flush on SE.
                        .shadow(color: currentTariffColor.opacity(0.28), radius: 6, x: 0, y: 3)
                        // Тот же epoch, что у строки тарифа: на девайсе SwiftUI иначе не пересобирает градиент/тень по `currentTariffColor`.
                        .id("family_tariff_card_\(subscriptionManager.subscriptionDisplayEpoch)_\(tariffRowViewIdentity)")
                        .accessibilityIdentifier("main_family_status_card")
                        

            }
            // Minimal but visible L/R gutters (Family card + Start CTA + orbit). SE must not go edge-to-edge.
            .padding(.horizontal, mainHomeContentHorizontalPadding)
            .padding(.top, Spacing.m)
            .padding(.bottom, Spacing.xl)
        }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Основной контент приложения")
                // Production-safe: обновляем Family stats/тариф сразу после подтверждённого удаления участника
                .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("MainFamilyStatsForceRefresh"))) { _ in
                    // Debounce через orchestrator ViewModel (коалесим внешние триггеры)
                    mainViewModel.refreshFamilyMembersCountFromStorage()
                    mainViewModel.requestRefreshDebounced()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("FamilyMembersUpdated"))) { _ in
                    subscriptionManager.refreshFamilyQuotaDisplayFromLocalRoster()
                    mainViewModel.requestRefreshDebounced()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("FamilyDevicesDidChange"))) { _ in
                    // Один коалесцированный проход дашборда (внутри уже есть GET /api/devices).
                    mainViewModel.requestRefreshDebounced()
                }
                // QA-09 A: SSOT count from DevicesScreen / refresh — keep Main badge aligned.
                .onReceive(NotificationCenter.default.publisher(for: FamilyDevicesCountStore.didChange)) { note in
                    if let count = note.userInfo?["count"] as? Int, count >= 0 {
                        mainViewModel.devicesProtected = count
                    } else {
                        mainViewModel.refreshDevicesCountFromAPI()
                    }
                }
                .onAppear {
                    mainViewModel.refreshDevicesCountFromAPI()
                }
                // ✅ NEW: React to tariff changes from TariffsScreen, SubscriptionManager, or forceSync
                .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("SubscriptionUpdated"))) { notification in
                    if let level = notification.userInfo?["level"] as? String {
                        print("🔄 [MainScreen] Received SubscriptionUpdated notification: \(level)")
                    }
                    mainViewModel.requestRefreshDebounced()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("tariffPurchased"))) { notification in
                    print("🎉 [MainScreen] Received tariffPurchased notification - forcing tariff refresh")
                    if let tariffType = notification.userInfo?["tariff"] as? String {
                        print("   Tariff: \(tariffType)")
                    }
                    mainViewModel.requestRefreshDebounced()
                }
                .onChange(of: subscriptionManager.currentSubscription) { _ in
                    mainViewModel.requestRefreshDebounced()
                }
                .id("main_lang_\(localizationManager.currentLanguage.rawValue)")
    }

    /// Prefer Alive / optically-centered orbit art; never gold CapCut `MainOrbit_Door_Settings` etc.
    private func mainOrbitDoorArt(scenes: [String], glyph: String) -> String {
        for name in scenes where UIImage(named: name) != nil {
            return name
        }
        return glyph
    }

    /// Home content L/R gutters (orbit, Start CTA, Family card).
    /// Wide-sim canon (2026-12-13): air around header / Start / Family — not edge-flush.
    /// Builds 46–50: 16/20/24 looked like 0 on SE because orbit self-width ate padding.
    /// Floor 32 is actually visible on 375pt; orbit width is parent-computed (`mainOrbitLayoutWidth`).
    private var mainHomeContentHorizontalPadding: CGFloat {
        max(Spacing.screenPadding, 32)
    }

    /// Header logo / profile disks — extra inset for gold stroke + glow vs SE bezel.
    private var mainHeaderHorizontalPadding: CGFloat {
        max(Spacing.screenPadding + 8, 36)
    }

    /// Padded content width for the orbit. Orbit must not measure/propose width itself.
    /// Optical +13% is inside `MainOrbitBlock.orbitOpticalScale` — this width (and 32/36 gutters) stay.
    private var mainOrbitLayoutWidth: CGFloat {
        max(280, UIScreen.main.bounds.width - (mainHomeContentHorizontalPadding * 2))
    }

    private var mainHeaderAvatarSize: CGFloat {
        UIScreen.main.bounds.width <= 390 ? 40 : 44
    }

    private func orbitLastDoorBadge(for doorId: String) -> String? {
        lastOrbitDoorId == doorId ? "🟢" : nil
    }

    private func markOrbitDoorOpened(_ doorId: String) {
        lastOrbitDoorId = doorId
    }

    /// Copyable member ID under tariff (one line, no wrap).
    @ViewBuilder
    private var familyMemberIdCopyRow: some View {
        let memberId = (UserDefaults.standard.string(forKey: "your_member_id") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !memberId.isEmpty {
            Button {
                UIPasteboard.general.string = memberId
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                logger.business("Member ID copied: \(memberId)")
            } label: {
                HStack(spacing: 6) {
                    Text("\(localizationManager.localized("main_family_user_id")) \(memberId)")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(.black.opacity(0.88))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .allowsTightening(true)
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.black.opacity(0.7))
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.black.opacity(0.10))
                )
            }
            .buttonStyle(PlainButtonStyle())
            .accessibilityIdentifier("main_family_member_id_copy")
            .accessibilityLabel("\(localizationManager.localized("main_family_user_id")) \(memberId)")
            .accessibilityHint(localizationManager.localized("common_copy"))
            .accessibilityAddTraits(.isButton)
        }
    }

    /// Orbit doors for Main Variant C (gated set; angles recomputed in MainOrbitBlock).
    private var mainOrbitDoorSpecs: [MainOrbitDoorSpec] {
        var doors: [MainOrbitDoorSpec] = [
            MainOrbitDoorSpec(
                id: "main_orbit_door_safety",
                titleKey: "main_orbit_door_safety",
                accessibilityTitleKey: "main_orbit_door_safety_a11y",
                hintKey: "main_orbit_door_safety_hint",
                systemImage: "shield.fill",
                aliveIcon: .protect,
                imageName: mainOrbitDoorArt(
                    scenes: ["SimpleHome_Door_Check", "ICON_G1_A04_Protect_Glyph"],
                    glyph: "ICON_G1_A04_Protect_Glyph"
                ),
                badgeText: orbitLastDoorBadge(for: "main_orbit_door_safety"),
                action: {
                    markOrbitDoorOpened("main_orbit_door_safety")
                    navigationManager.navigateTo(.networkProtection)
                }
            ),
            MainOrbitDoorSpec(
                id: "main_orbit_door_tariffs",
                titleKey: "main_orbit_door_tariffs",
                accessibilityTitleKey: "main_orbit_door_tariffs_a11y",
                hintKey: "main_orbit_door_tariffs_hint",
                systemImage: "diamond.fill",
                aliveIcon: .tariff,
                // Optically centered lock+key (Option A) — not raw H16 mass shift.
                imageName: mainOrbitDoorArt(
                    scenes: ["MainOrbit_Door_Plans", "ICON_ALIVE_HERO_H16_GoldLock", "ICON_G1_A05_Tariff_Glyph"],
                    glyph: "ICON_G1_A05_Tariff_Glyph"
                ),
                badgeText: orbitLastDoorBadge(for: "main_orbit_door_tariffs"),
                action: {
                    markOrbitDoorOpened("main_orbit_door_tariffs")
                    navigationManager.navigateTo(.tariffs)
                }
            ),
            MainOrbitDoorSpec(
                id: "main_orbit_door_analytics",
                titleKey: "main_orbit_door_analytics",
                accessibilityTitleKey: "main_orbit_door_analytics_a11y",
                hintKey: "main_orbit_door_analytics_hint",
                systemImage: "chart.bar.fill",
                aliveIcon: .analytics,
                imageName: mainOrbitDoorArt(
                    scenes: ["ICON_ALIVE_HERO_H14_CalendarPencil", "ICON_G1_M03_Analytics_Glyph"],
                    glyph: "ICON_G1_M03_Analytics_Glyph"
                ),
                badgeText: orbitLastDoorBadge(for: "main_orbit_door_analytics"),
                action: {
                    markOrbitDoorOpened("main_orbit_door_analytics")
                    navigationManager.navigateTo(.analytics)
                }
            ),
            MainOrbitDoorSpec(
                id: "main_orbit_door_settings",
                titleKey: "main_orbit_door_settings",
                accessibilityTitleKey: "main_orbit_door_settings_a11y",
                hintKey: "main_orbit_door_settings_hint",
                systemImage: "gearshape.fill",
                aliveIcon: .settings,
                // Alive gear scene — not orange star glyph (owner 2026-12-12 QA).
                imageName: mainOrbitDoorArt(
                    scenes: [
                        "MainOrbit_Door_Settings_Alive",
                        "ICON_G1_M04_Settings_Black",
                        "ICON_G1_M04_Settings_Glyph"
                    ],
                    glyph: "ICON_G1_M04_Settings_Black"
                ),
                badgeText: orbitLastDoorBadge(for: "main_orbit_door_settings"),
                action: {
                    markOrbitDoorOpened("main_orbit_door_settings")
                    navigationManager.navigateTo(.settings)
                }
            )
        ]
        if AppConfig.isFamilyChatAvailable {
            doors.append(
                MainOrbitDoorSpec(
                    id: "main_orbit_door_family_chat",
                    titleKey: "main_orbit_door_family_chat",
                    accessibilityTitleKey: "main_orbit_door_family_chat_a11y",
                    hintKey: "main_orbit_door_family_chat_hint",
                    systemImage: "bubble.left.and.bubble.right.fill",
                    aliveIcon: .famChat,
                    imageName: mainOrbitDoorArt(
                        scenes: [
                            "MainOrbit_Door_FamilyChat_Alive",
                            "ICON_ALIVE_HERO_CheckFamily",
                            "ICON_G1_F02_Chat_Glyph"
                        ],
                        glyph: "ICON_G1_F02_Chat_Glyph"
                    ),
                    badgeText: orbitLastDoorBadge(for: "main_orbit_door_family_chat"),
                    action: {
                        markOrbitDoorOpened("main_orbit_door_family_chat")
                        navigationManager.navigateTo(.familyChat)
                    }
                )
            )
        }
        if AppConfig.isAIAssistantAvailable {
            doors.append(
                MainOrbitDoorSpec(
                    id: "main_orbit_door_ai_chat",
                    titleKey: "main_orbit_door_ai_chat",
                    accessibilityTitleKey: "main_orbit_door_ai_chat_a11y",
                    hintKey: "main_orbit_door_ai_chat_hint",
                    systemImage: "sparkles",
                    aliveIcon: .check,
                    imageName: mainOrbitDoorArt(
                        scenes: [
                            "MainOrbit_Door_AIChat_Alive",
                            "ICON_ALIVE_HERO_CheckScam",
                            "ICON_G1_A07_Check_Glyph"
                        ],
                        glyph: "ICON_ALIVE_HERO_CheckScam"
                    ),
                    badgeText: orbitLastDoorBadge(for: "main_orbit_door_ai_chat"),
                    action: {
                        markOrbitDoorOpened("main_orbit_door_ai_chat")
                        navigationManager.navigateTo(.aiAssistant)
                    }
                )
            )
        }
        if AppConfig.isCompanionAvailable {
            doors.append(
                MainOrbitDoorSpec(
                    id: "main_orbit_door_ai_friends",
                    titleKey: "main_orbit_door_ai_friends",
                    accessibilityTitleKey: "main_orbit_door_ai_friends_a11y",
                    hintKey: "main_orbit_door_ai_friends_hint",
                    systemImage: "person.2.wave.2.fill",
                    aliveIcon: .aiFriends,
                    // Variant 1: people silhouettes — not a second lamp (owner 2026-12-12).
                    imageName: mainOrbitDoorArt(
                        scenes: [
                            "MainOrbit_Door_AIFriends_People",
                            "ICON_G1_M01_AIFriends_Glyph"
                        ],
                        glyph: "ICON_G1_M01_AIFriends_Glyph"
                    ),
                    badgeText: orbitLastDoorBadge(for: "main_orbit_door_ai_friends"),
                    action: {
                        markOrbitDoorOpened("main_orbit_door_ai_friends")
                        UserDefaults.standard.set(true, forKey: "companion_senior_entry")
                        CompanionHeroRouter.markUserOverride(characterId: "aladdin")
                        navigationManager.navigateToCompanionHome(returnTo: .main)
                    }
                )
            )
        }
        return doors
    }

    /// Large Dynamic Type: list of glass rows instead of crowded orbit.
    private var mainOrbitA11yFallbackList: some View {
        VStack(spacing: Spacing.m) {
            ForEach(mainOrbitDoorSpecs) { door in
                Button {
                    HapticFeedback.impact(reduceMotion ? .soft : .light)
                    door.action()
                } label: {
                    HStack(spacing: Spacing.m) {
                        ZStack {
                            Circle()
                                .fill(.ultraThinMaterial)
                                .frame(width: 52, height: 52)
                            Circle()
                                .fill(Color.white.opacity(0.10))
                                .frame(width: 52, height: 52)
                            Circle()
                                .stroke(Color.white.opacity(0.28), lineWidth: 1.5)
                                .frame(width: 52, height: 52)
                            if let aliveIcon = door.aliveIcon {
                                AliveGlyph(id: aliveIcon, size: 26) {
                                    Image(systemName: door.systemImage)
                                        .foregroundColor(.secondaryGold)
                                }
                            } else {
                                Image(systemName: door.systemImage)
                                    .font(.title3.weight(.semibold))
                                    .foregroundColor(.secondaryGold)
                            }
                        }
                        Text(localizationManager.localized(door.accessibilityTitleKey))
                            .font(.headline)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right")
                            .foregroundColor(.secondaryGold)
                    }
                    .padding(Spacing.m)
                    .background(
                        RoundedRectangle(cornerRadius: CornerRadius.large, style: .continuous)
                            .fill(.ultraThinMaterial)
                            .overlay(
                                RoundedRectangle(cornerRadius: CornerRadius.large, style: .continuous)
                                    .stroke(Color.secondaryGold.opacity(0.35), lineWidth: 1.5)
                            )
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(door.id)
                .accessibilityLabel(localizationManager.localized(door.accessibilityTitleKey))
                .accessibilityHint(localizationManager.localized(door.hintKey))
            }
            MainOrbitStartCTA(reduceMotion: reduceMotion) {
                navigationManager.navigateToSimpleHome()
            }
            .environmentObject(localizationManager)
        }
        .accessibilityIdentifier("main_orbit_a11y_fallback")
    }

    /// Стабильный идентификатор строки тарифа: при смене уровня/триала/языка SwiftUI пересобирает блок (важно для девайса после async `forceSync`).
    private var tariffRowViewIdentity: String {
        let level = subscriptionManager.getCurrentLevel()
        let trialOn = subscriptionManager.trialStatus?.isActive == true
        let pending = subscriptionManager.isTariffDisplayPending
        let lang = localizationManager.currentLanguage.rawValue
        return "\(level.rawValue)|trial:\(trialOn)|pending:\(pending)|\(lang)"
    }

    /// Лимит слотов для UI — только таблица тарифа через SSOT (не snapshot.max).
    private var familySlotLimitForCurrentTariff: Int {
        subscriptionManager.effectiveFamilyDisplay().slotsMax
    }
    
    private var currentTariffDisplayName: String {
        // QA-T01: until server/cache truth — never show Базовый as the answer.
        if subscriptionManager.isTariffDisplayPending {
            let pending = localizationManager.localized("main_family_tariff_checking")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return pending.isEmpty ? "…" : pending
        }
        // W-pre-A: тот же level, что и «N из M».
        let level = subscriptionManager.effectiveFamilyDisplay().level
        let key: String
        switch level {
        case .trial: key = "tariffs_trial"
        case .free: key = "tariffs_free"
        case .personal: key = "tariffs_personal"
        case .family: key = "tariffs_family"
        case .premium: key = "tariffs_premium"
        }
        let localized = localizationManager.localized(key).trimmingCharacters(in: .whitespacesAndNewlines)
        if !localized.isEmpty { return localized }
        // Fallback: если словарь/ключ временно недоступен — не оставляем пустую подпись на главной.
        return level.displayName
    }

    // Helper to get tariff color for UI accent — SSOT: TariffAccentPalette / ALADDIN_SHYAM_COLOR_CANON
    private var currentTariffColor: Color {
        TariffAccentPalette.color(for: subscriptionManager.effectiveFamilyDisplay().level)
    }

    // Helper for SF Symbols icon based on current tariff level
    private func tariffIconForCurrentLevel() -> String {
        let level = subscriptionManager.effectiveFamilyDisplay().level
        switch level {
        case .free, .trial: return "shield.fill"
        case .personal: return "person.fill"
        case .family: return "person.2.fill"
        case .premium: return "crown.fill"
        }
    }

    // ✅ BUILD 100: Старые статические форматтеры удалены
    // Теперь используется DateFormatterService для всех операций форматирования дат
    // Это предотвращает рекурсию и упрощает поддержку кода
    
    // ✅ ИСПРАВЛЕНИЕ BUILD 92: Функция для обновления кеша БЕЗ чтения @AppStorage напрямую
    // Принимает значение как параметр, чтобы избежать рекурсии через @AppStorage
    // ✅ BUILD 99: Функция сделана асинхронной для предотвращения блокировки main thread и рекурсии
    private func updateExpirationTextCache(from isoString: String) async {
        // ✅ BUILD 99 КРИТИЧЕСКОЕ ИСПРАВЛЕНИЕ: Глобальный флаг с NSLock для защиты от рекурсии
        // @State не работает при пересоздании View, поэтому используем глобальный флаг
        let callId = UUID().uuidString
        print("🔍 [MainScreen] updateExpirationTextCache START - \(callId) - \(Date())")
        
        expirationTextUpdateLock.lock()
        guard !isUpdatingExpirationTextGlobal else {
            expirationTextUpdateLock.unlock()
            print("⚠️ [MainScreen] updateExpirationTextCache уже выполняется, пропускаем - \(callId)")
            return
        }
        isUpdatingExpirationTextGlobal = true
        expirationTextUpdateLock.unlock()
        
        defer {
            expirationTextUpdateLock.lock()
            isUpdatingExpirationTextGlobal = false
            expirationTextUpdateLock.unlock()
            print("✅ [MainScreen] updateExpirationTextCache COMPLETE - \(callId) - \(Date())")
        }
        
        guard !isoString.isEmpty else {
            await MainActor.run {
                cachedExpirationText = nil
            }
            return
        }
        
        // ✅ BUILD 100 КРИТИЧЕСКОЕ ИСПРАВЛЕНИЕ: Используем DateFormatterService вместо старого кода
        // DateFormatterService использует статический Calendar и предотвращает рекурсию
        // Это исправляет краш в background thread (Thread 7)
        let formattedText = await MainActor.run {
            dateFormatterService.formatExpirationDate(
                from: isoString,
                language: localizationManager.currentLanguage
            )
        }
        
        await MainActor.run {
            cachedExpirationText = formattedText
        }
    }
    
    // MARK: - Navigation Button Content
    
    private func navButtonContent(icon: String, label: String, isActive: Bool = false) -> some View {
        VStack(spacing: 2) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundColor(isActive ? .white : .white.opacity(0.7))
            
            Text(label)
                .font(.system(size: 8, weight: .bold))
                .foregroundColor(isActive ? .white : .white.opacity(0.7))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }

    private func applyHomeChatDefaultModeIfNeeded() {
        let mode = HomeChatDefaultMode(rawValue: homeChatDefaultModeRaw) ?? .last
        switch mode {
        case .family:
            homeChatDestinationRaw = HomeChatDestination.family.rawValue
        case .ai:
            homeChatDestinationRaw = HomeChatDestination.ai.rawValue
        case .last:
            break
        case .smart:
            let now = Date().timeIntervalSince1970
            let familyIsFresh = (now - lastFamilyActivityAt) <= 10 * 60
            let aiIsFresh = (now - lastAIActivityAt) <= 10 * 60

            if familyIsFresh && (lastFamilyActivityAt >= lastAIActivityAt + 30) {
                homeChatDestinationRaw = HomeChatDestination.family.rawValue
            } else if aiIsFresh && (lastAIActivityAt >= lastFamilyActivityAt + 30) {
                homeChatDestinationRaw = HomeChatDestination.ai.rawValue
            }
        }
    }
}

// MARK: - Family Status Badge

struct FamilyStatusBadge: View {
    let status: FamilyProtectionStatus
    let localizationManager: LocalizationManager
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                // Иконка
                Image(systemName: status.iconName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(status.iconColor)
                
                // Текст статуса
                Text(localizationManager.localized(status.titleLocalizationKey))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(status.iconColor)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(status.color.opacity(0.2))
            )
        }
        .buttonStyle(PlainButtonStyle())
    }
}

// MARK: - FamilyProtectionStatus Extension

extension FamilyProtectionStatus {
    var iconColor: Color {
        switch self {
        case .active: return Color(red: 0.04, green: 0.55, blue: 0.28) // #0A8C47
        case .paused: return Color(red: 0.43, green: 0.45, blue: 0.52) // #6E7484
        case .attention: return Color(red: 0.88, green: 0.55, blue: 0.16) // #E08F29
        case .critical: return Color(red: 0.88, green: 0.26, blue: 0.27) // #E04345
        case .networkUnavailable: return Color(red: 0.12, green: 0.43, blue: 0.84) // #1F6ED6
        }
    }
}

struct MainScreen_Previews: PreviewProvider {
    static var previews: some View {
        MainScreen()
            .environmentObject(MainViewModel())
            .environmentObject(NavigationManager())
            .environmentObject(LocalizationManager.shared)
            .environmentObject(SubscriptionManager.shared)
    }
}

struct Previews_01_MainScreen_LibraryContent: LibraryContentProvider {
    var views: [LibraryItem] {
        LibraryItem(/*@START_MENU_TOKEN@*/Text("•")/*@END_MENU_TOKEN@*/)
    }
}

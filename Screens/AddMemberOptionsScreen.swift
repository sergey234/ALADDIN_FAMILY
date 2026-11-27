import SwiftUI

/**
 * 👨‍👩‍👧‍👦 Add Member Options Screen
 * Экран выбора способа добавления члена семьи
 * 
 * Варианты:
 * 1. Создать новую семью (MainScreenWithRegistration)
 * 2. Сканировать QR-код (QRScannerModal)
 * 3. Ввести код приглашения (InvitationCodeInputModal)
 */

struct AddMemberOptionsScreen: View {
    
    // MARK: - Properties
    
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var navigationManager: NavigationManager
    @EnvironmentObject private var localizationManager: LocalizationManager
    @EnvironmentObject private var subscriptionManager: SubscriptionManager // Single source for tariff limits
    @State private var isProcessingCreateFamily: Bool = false // ✅ Защита от двойного клика

    /// Уже есть **подтверждённая** семья на устройстве — первый сценарий ведёт в addFamilyMember (через admin_add_mode), а не в family/create.
    private var hasExistingFamilyOnDevice: Bool {
        !FamilyLocalStore.needsServerFamilyCreation(members: cachedFamilyMembersForRoster)
    }

    /// Число участников для баннера лимита (из кэша).
    private var cachedFamilyMemberCount: Int {
        guard let data = UserDefaults.standard.data(forKey: FamilyLocalStore.familyMembersKey),
              let list = try? JSONDecoder().decode([FamilyMemberData].self, from: data) else { return 0 }
        return list.count
    }

    /// Ростер из UserDefaults (как на FamilyScreen) — для проверки прав до «добавить в текущую семью».
    private var cachedFamilyMembersForRoster: [FamilyMemberData] {
        guard let data = UserDefaults.standard.data(forKey: FamilyLocalStore.familyMembersKey),
              let list = try? JSONDecoder().decode([FamilyMemberData].self, from: data) else { return [] }
        return list
    }

    /// Тот же критерий, что `canManageFamilyRoster` на экране семьи (серверный gate + локальная политика).
    private var canManageFamilyRosterFromCache: Bool {
        guard !FamilyLocalStore.isLikelyStaleFamilyContextForCurrentAccount(members: cachedFamilyMembersForRoster) else {
            return false
        }
        if UserDefaults.standard.object(forKey: "family_actor_can_manage_roster_last") != nil {
            return UserDefaults.standard.bool(forKey: "family_actor_can_manage_roster_last")
        }
        return FamilyRosterAccess.canManageRoster(
            members: cachedFamilyMembersForRoster,
            myMemberId: UserDefaults.standard.string(forKey: FamilyLocalStore.yourMemberIdUserDefaultsKey),
            currentUserRoleFallback: UserDefaults.standard.string(forKey: "current_user_role")
        )
    }
    
    // Temporary states for navigation (will be removed in next cleanup)
    @State private var showCreateFamily: Bool = false
    @State private var showQRScanner: Bool = false
    @State private var showCodeInput: Bool = false
    @State private var showFamilyInviteShare: Bool = false
    @State private var connectMode: NavigationManager.FamilyConnectMode = .full
    @State private var doorStep: DoorStep = .choose
    @State private var completesOnboarding = false
    @State private var didCaptureConnectMode = false

    private var shownMode: NavigationManager.FamilyConnectMode {
        didCaptureConnectMode ? connectMode : navigationManager.familyConnectMode
    }

    private var shownCompletesOnboarding: Bool {
        didCaptureConnectMode ? completesOnboarding : navigationManager.familyDoorCompletesOnboarding
    }

    private enum DoorStep {
        case choose
        case join
    }
    
    // MARK: - Body
    
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                StormMeshBackground(variant: .family)

                VStack(spacing: 0) {
                    // Кнопка назад — отступ с учётом safe area (Dynamic Island / чёлка)
                    HStack {
                        Button(action: {
                            if shownMode == .doors, doorStep == .join {
                                doorStep = .choose
                            } else {
                                navigationManager.goBack()
                            }
                        }) {
                            HStack {
                                Image(systemName: "chevron.left")
                                    .foregroundColor(.white)
                                Text(localizationManager.localized("common_back"))
                                    .foregroundColor(.white)
                            }
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, max(20, proxy.safeAreaInsets.top + 12))
                    .padding(.bottom, 8)

                    if shownMode == .doors {
                        doorChooser
                    } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 16) {
                            // Заголовок + Limit Banner (consistent with FamilyScreen)
                            VStack(spacing: 8) {
                                Text(localizationManager.localized("connect_device_title"))
                                    .font(.system(size: 24, weight: .bold))
                                    .foregroundColor(.white)

                                Text(localizationManager.localized("connect_device_body_a"))
                                    .font(.subheadline)
                                    .foregroundColor(.white.opacity(0.9))
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.top, 8)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 4)
                            .frame(maxWidth: .infinity)
                            .padding(14)
                            .stormGlassCard(cornerRadius: 14)
                            .overlay(
                                RoundedRectangle(cornerRadius: 14)
                                    .stroke(Color.secondaryGold.opacity(0.85), lineWidth: 1.5)
                            )

                            VStack(alignment: .leading, spacing: 8) {
                                Text(localizationManager.localized("invite_center_choose_flow_title"))
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(.white)
                                Text(localizationManager.localized("invite_center_choose_flow_desc"))
                                    .font(.system(size: 13))
                                    .foregroundColor(.white.opacity(0.78))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.white.opacity(0.08))
                            .cornerRadius(12)

                            // Limit banner + tariffs CTA (qa-18) — cards stay visible (qa-20).
                            let currentCount = cachedFamilyMemberCount
                            let (canAddHere, limitMessage, _) = subscriptionManager.canAddFamilyMember(currentCount: currentCount)
                            if !canAddHere, let msg = limitMessage {
                                VStack(spacing: 10) {
                                    Text(msg)
                                        .font(.caption)
                                        .foregroundColor(Color(red: 1.0, green: 0.84, blue: 0.35))
                                        .multilineTextAlignment(.center)
                                    Button(localizationManager.localized("family_add_view_tariffs")) {
                                        navigationManager.navigateTo(.tariffs)
                                    }
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(.black)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 8)
                                    .background(Color(red: 1.0, green: 0.84, blue: 0.35))
                                    .cornerRadius(10)
                                }
                                .padding()
                                .frame(maxWidth: .infinity)
                                .background(Color.orange.opacity(0.18))
                                .cornerRadius(12)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(Color.orange.opacity(0.55), lineWidth: 1)
                                )
                            }

                            // Варианты добавления
                            VStack(spacing: 12) {
                                if !hasExistingFamilyOnDevice {
                                    sectionLabel("family_section_new")
                                }
                                // Вариант 1: новая семья ИЛИ добавление в текущую — только родитель/пожилой в ростере (QR/код ниже доступны всем для присоединения).
                                VStack(alignment: .leading, spacing: 6) {
                                    optionButton(
                                        icon: "plus.circle.fill",
                                        title: localizationManager.localized(
                                            hasExistingFamilyOnDevice ? "add_member_to_current_family" : "add_member_create_family"
                                        ),
                                        description: localizationManager.localized(
                                            hasExistingFamilyOnDevice ? "add_member_to_current_family_desc" : "add_member_create_family_desc"
                                        ),
                                        color: .secondaryGold,
                                        goldAccent: true, // QA16 B1
                                        enabled: (!hasExistingFamilyOnDevice || canManageFamilyRosterFromCache) && canAddHere
                                    ) {
                                        // ✅ FIXED: Pure navigation - no internal modals
                                        guard !isProcessingCreateFamily else {
                                            print("⚠️ AddMemberOptionsScreen: Already processing create family, ignoring duplicate tap")
                                            return
                                        }

                                        isProcessingCreateFamily = true
                                        if hasExistingFamilyOnDevice {
                                            UserDefaults.standard.set(true, forKey: "admin_add_mode")
                                            UserDefaults.standard.synchronize()
                                            print("✅ AddMemberOptionsScreen: admin_add_mode ON → registration flow uses addFamilyMember for current family")
                                        } else {
                                            FamilyLocalStore.prepareCreateFamilyFlow()
                                            print("✅ AddMemberOptionsScreen: create-family flow → POST /api/family/create")
                                        }
                                        // W11-A: skip «Семья под защитой» / second «+ Добавить семью» → consent immediately.
                                        UserDefaults.standard.set(true, forKey: "family_registration_auto_start")
                                        UserDefaults.standard.synchronize()

                                        navigationManager.navigateTo(.mainWithRegistration)

                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                                            isProcessingCreateFamily = false
                                        }
                                    }
                                    if hasExistingFamilyOnDevice, !canManageFamilyRosterFromCache {
                                        Text(localizationManager.localized("add_member_admin_only_notice"))
                                            .font(.caption2)
                                            .foregroundColor(.orange.opacity(0.95))
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }

                                if hasExistingFamilyOnDevice {
                                    VStack(alignment: .leading, spacing: 6) {
                                        optionButton(
                                            icon: "qrcode",
                                            title: localizationManager.localized("family_invite_person_primary_title"),
                                            description: localizationManager.localized("family_invite_person_primary_desc"),
                                            color: Color(red: 0.35, green: 0.75, blue: 1.0),
                                            enabled: canManageFamilyRosterFromCache && canAddHere
                                        ) {
                                            showFamilyInviteShare = true
                                        }
                                        if !canManageFamilyRosterFromCache {
                                            Text(localizationManager.localized("add_member_admin_only_notice"))
                                                .font(.caption2)
                                                .foregroundColor(.orange.opacity(0.95))
                                                .fixedSize(horizontal: false, vertical: true)
                                        } else if !canAddHere {
                                            Text(localizationManager.localized("family_invite_full_hint"))
                                                .font(.caption2)
                                                .foregroundColor(Color(red: 1.0, green: 0.84, blue: 0.35))
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                }

                                // Вариант 2: присоединение к уже существующей семье
                                sectionLabel("family_section_existing")
                                optionButton(
                                    icon: "qrcode.viewfinder",
                                    title: localizationManager.localized("add_member_scan_qr"),
                                    description: localizationManager.localized("add_member_scan_qr_desc"),
                                    color: Color(red: 0.35, green: 0.65, blue: 1.0)
                                ) {
                                    navigationManager.navigateTo(.qrCode)
                                }

                                // Вариант 3: Ввести код приглашения (зелёный — всегда виден)
                                optionButton(
                                    icon: "textformat.123",
                                    title: localizationManager.localized("add_member_enter_code"),
                                    description: localizationManager.localized("add_member_enter_code_desc"),
                                    color: Color(red: 0.35, green: 0.85, blue: 0.55)
                                ) {
                                    navigationManager.navigateTo(.invitationCode)
                                }

                                optionButton(
                                    icon: "iphone",
                                    title: localizationManager.localized("invite_center_pair_device_title"),
                                    description: localizationManager.localized("invite_center_pair_device_desc"),
                                    color: Color(red: 0.55, green: 0.55, blue: 1.0)
                                ) {
                                    navigationManager.navigateTo(.joinDevice)
                                }

                                optionButton(
                                    icon: "gift.fill",
                                    title: localizationManager.localized("invite_center_friend_referral_title"),
                                    description: localizationManager.localized("invite_center_friend_referral_desc"),
                                    color: Color(red: 1.0, green: 0.55, blue: 0.72)
                                ) {
                                    navigationManager.navigateTo(.referral)
                                }
                            }

                            // Текст о конфиденциальности — светлый на storm background
                            VStack(spacing: 8) {
                                HStack {
                                    Image(systemName: "lock.shield.fill")
                                        .font(.system(size: 16))
                                        .foregroundColor(Color(red: 0.55, green: 0.78, blue: 1.0))
                                    Text(localizationManager.localized("add_member_privacy_title"))
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(.white)
                                }

                                Text(localizationManager.localized("add_member_privacy_text"))
                                    .font(.system(size: 12))
                                    .foregroundColor(.white.opacity(0.78))
                                    .multilineTextAlignment(.center)
                            }
                            .padding(16)
                            .background(Color.white.opacity(0.08))
                            .cornerRadius(12)
                            .padding(.bottom, 10)
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 16)
                    }

                    // QA16 I2: Отмена зафиксирована внизу VStack — не safeAreaInset (плавала по скроллу).
                    Button(localizationManager.localized("add_member_cancel")) {
                        navigationManager.goBack()
                    }
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.white.opacity(0.9))
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(Color.white.opacity(0.12))
                    .cornerRadius(12)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, max(10, proxy.safeAreaInsets.bottom))
                    .accessibilityIdentifier("add_member_cancel_fixed")
                    }
                }
                .id("add_member_screen_lang_\(localizationManager.currentLanguage.rawValue)")
            }
        }
        .onAppear {
            captureConnectModeIfNeeded()
        }
        // ✅ FIXED: Removed all internal .fullScreenCover and .sheet to prevent "single sheet is supported" warning
        // Now uses pure NavigationManager navigation (no nested presentation)
        .onChange(of: showCreateFamily) { newValue in
            if newValue {
                // Navigate instead of using fullScreenCover
                showCreateFamily = false
                navigationManager.navigateTo(.mainWithRegistration)
            }
        }
        .onChange(of: showQRScanner) { newValue in
            if newValue {
                showQRScanner = false
                navigationManager.navigateTo(.qrCode)
            }
        }
        .onChange(of: showCodeInput) { newValue in
            if newValue {
                showCodeInput = false
                navigationManager.navigateTo(.invitationCode)
            }
        }
        .sheet(isPresented: $showFamilyInviteShare) {
            FamilyInviteShareModal(
                familyId: FamilyLocalStore.loadPersistedFamilyId() ?? ""
            )
            .environmentObject(localizationManager)
        }
    }
    
    // MARK: - Navigation Helpers
    
    // Simplified - most navigation now happens directly via NavigationManager
    private func checkRoleAndNavigate() {
        print("✅ [AddMemberOptionsScreen] Registration completed - navigating to family")
        dismiss()
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            if navigationManager.navigationStack.isEmpty {
                navigationManager.navigationStack = [NavigationManager.homeEntryScreen()]
            }
            navigationManager.navigateTo(.family)
        }
    }
    
    // MARK: - Two doors

    private var doorChooser: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 16) {
                VStack(spacing: 8) {
                    Text(localizationManager.localized(doorStep == .join ? "family_door_join_title" : "family_door_title"))
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                    Text(localizationManager.localized(doorStep == .join ? "family_door_join_desc" : "family_door_subtitle"))
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.9))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity)
                .stormGlassCard(cornerRadius: 14)
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(Color.secondaryGold.opacity(0.85), lineWidth: 1.5)
                )

                if doorStep == .choose {
                    optionButton(
                        icon: "plus.circle.fill",
                        title: localizationManager.localized("add_member_create_family"),
                        description: localizationManager.localized("add_member_create_family_desc"),
                        color: .secondaryGold,
                        goldAccent: true
                    ) {
                        commitDoorChoice {
                            guard !isProcessingCreateFamily else { return }
                            isProcessingCreateFamily = true
                            FamilyLocalStore.prepareCreateFamilyFlow()
                            UserDefaults.standard.set(true, forKey: "family_registration_auto_start")
                            UserDefaults.standard.synchronize()
                            navigationManager.navigateTo(.mainWithRegistration)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                                isProcessingCreateFamily = false
                            }
                        }
                    }
                    .accessibilityIdentifier("family_door_create")

                    optionButton(
                        icon: "person.badge.plus",
                        title: localizationManager.localized("family_door_join_title"),
                        description: localizationManager.localized("family_door_join_desc"),
                        color: Color(red: 0.35, green: 0.65, blue: 1.0)
                    ) {
                        doorStep = .join
                    }
                    .accessibilityIdentifier("family_door_join")
                } else {
                    optionButton(
                        icon: "qrcode.viewfinder",
                        title: localizationManager.localized("family_door_by_qr"),
                        description: localizationManager.localized("add_member_scan_qr_desc"),
                        color: Color(red: 0.35, green: 0.65, blue: 1.0)
                    ) {
                        commitDoorChoice {
                            navigationManager.navigateTo(.qrCode)
                        }
                    }
                    .accessibilityIdentifier("family_door_qr")

                    optionButton(
                        icon: "textformat.123",
                        title: localizationManager.localized("family_door_by_code"),
                        description: localizationManager.localized("add_member_enter_code_desc"),
                        color: Color(red: 0.35, green: 0.85, blue: 0.55)
                    ) {
                        commitDoorChoice {
                            navigationManager.navigateTo(.invitationCode)
                        }
                    }
                    .accessibilityIdentifier("family_door_code")
                }

                if shownCompletesOnboarding, doorStep == .choose {
                    Button(localizationManager.localized("recovery_option_backup")) {
                        NotificationCenter.default.post(name: .showOnboardingBackupRecovery, object: nil)
                        navigationManager.goBack()
                    }
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.white.opacity(0.9))
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(Color.white.opacity(0.12))
                    .cornerRadius(12)
                    .accessibilityIdentifier("family_door_backup")
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
    }

    private func sectionLabel(_ key: String) -> some View {
        Text(localizationManager.localized(key))
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
    }

    private func captureConnectModeIfNeeded() {
        guard !didCaptureConnectMode else { return }
        didCaptureConnectMode = true
        connectMode = navigationManager.familyConnectMode
        completesOnboarding = navigationManager.familyDoorCompletesOnboarding
        navigationManager.familyConnectMode = .full
        navigationManager.familyDoorCompletesOnboarding = false
    }

    private func commitDoorChoice(_ action: () -> Void) {
        if completesOnboarding {
            let existing = (UserDefaults.standard.string(forKey: "current_user_role") ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if existing.lowercased() != "parent" {
                UserDefaults.standard.set("parent", forKey: "current_user_role")
            }
            UserDefaults.standard.set(true, forKey: AppConfig.UserDefaultsKeys.hasCompletedOnboarding)
            navigationManager.navigationStack.removeAll { $0 == .onboarding }
            if navigationManager.navigationStack.isEmpty {
                navigationManager.navigationStack = [NavigationManager.homeEntryScreen()]
            }
        }
        action()
    }

    // MARK: - Option Button

    private func optionButton(
        icon: String,
        title: String,
        description: String,
        color: Color,
        goldAccent: Bool = false,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: {
            guard enabled else {
                HapticFeedback.notification(.warning)
                return
            }
            HapticFeedback.impact(.medium)
            action()
        }) {
            HStack(spacing: 16) {
                Image(systemName: icon)
                    .font(.system(size: 28))
                    .foregroundColor(color)
                    .frame(width: 50, height: 50)
                    .background(
                        Circle()
                            .fill(color.opacity(0.15))
                    )
                
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.white)
                    
                    Text(description)
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.78))
                }
                
                Spacer()
                
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.white.opacity(0.55))
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(
                        goldAccent
                            ? Color.secondaryGold.opacity(0.14)
                            : Color.white.opacity(0.10)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(
                                color.opacity(goldAccent ? 0.95 : 0.65),
                                lineWidth: goldAccent ? 2 : 1.5
                            )
                    )
            )
            .opacity(enabled ? 1 : 0.48)
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityHint(enabled ? "" : localizationManager.localized("family_add_limit_reached_a11y"))
    }
}

// MARK: - Preview

struct AddMemberOptionsScreen_Previews: PreviewProvider {
    static var previews: some View {
        AddMemberOptionsScreen()
            .environmentObject(NavigationManager())
            .environmentObject(LocalizationManager())
    }
}

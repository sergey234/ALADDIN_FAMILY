import SwiftUI
import Foundation
import UIKit

// Master Logger for UI logging
private let logger = MasterLogger.shared

/// 👤 Profile Screen
/// Экран профиля пользователя
/// Источник дизайна: /mobile/wireframes/11_profile_screen.html
struct ProfileScreen: View {
    
    // MARK: - State
    
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var navigationManager: NavigationManager
    @EnvironmentObject private var localizationManager: LocalizationManager
    @EnvironmentObject private var mainViewModel: MainViewModel
    @EnvironmentObject private var subscriptionManager: SubscriptionManager
    @StateObject private var tariffManager = TariffManager.shared
    @State private var showImagePicker: Bool = false
    @State private var selectedImage: UIImage?
    @State private var pendingCropImage: UIImage?
    @State private var showAvatarCrop: Bool = false
    @State private var showTwoFactor: Bool = false
    @State private var showActiveSessions: Bool = false
    @State private var showDeleteAccount: Bool = false
    @State private var showEditProfile: Bool = false
    /// Сброс пароля показываем с родителя: второй `.sheet` внутри уже открытого листа редактирования часто не появляется (SwiftUI).
    @State private var showPasswordResetSheet: Bool = false
    @State private var showAdultSafetyInstructions: Bool = false
    @State private var showReferralScreen: Bool = false
    @State private var registrationDate: String = ""
    @AppStorage("profile_name") private var profileName: String = ""
    @AppStorage("profile_alias") private var profileAlias: String = ""
    
    // ✅ Согласие на обработку ПДн (152-ФЗ)
    @AppStorage("personal_data_consent_accepted") private var consentAccepted: Bool = false
    @AppStorage("personal_data_consent_date") private var consentDate: String = ""
    /// Тот же источник, что у главной (семейная карточка), чтобы дата в профиле не расходилась с MainScreen.
    @AppStorage("subscription_expires_at_iso") private var subscriptionExpiresAtIso: String = ""
    @State private var showConsentRevokeAlert: Bool = false
    @State private var isFamilyIdentityRepairingProfile: Bool = false
    @State private var familyIdentityRepairStamp: Int = 0
    
    // MARK: - Computed Properties
    
    /// Название текущего тарифа для отображения
    private var currentTariffDisplayName: String {
        // QA-T01: same pending gate as Main — never flash Basic before server truth.
        if subscriptionManager.isTariffDisplayPending {
            let pending = localizationManager.localized("main_family_tariff_checking")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return pending.isEmpty ? "…" : pending
        }
        switch subscriptionManager.getCurrentLevel() {
        case .trial:
            return localizationManager.localized("tariffs_trial")
        case .free:
            return localizationManager.localized("tariffs_free")
        case .personal:
            return localizationManager.localized("tariffs_personal")
        case .family:
            return localizationManager.localized("tariffs_family")
        case .premium:
            return localizationManager.localized("tariffs_premium")
        }
    }

    /// Цвет капсулы тарифа — тот же канон Шьям, что на главной.
    private var profileTariffAccent: Color {
        TariffAccentPalette.color(for: subscriptionManager.getCurrentLevel())
    }

    private var cachedFamilyMembersForRepair: [FamilyMemberData] {
        guard let data = UserDefaults.standard.data(forKey: FamilyLocalStore.familyMembersKey),
              let decoded = try? JSONDecoder().decode([FamilyMemberData].self, from: data) else {
            return []
        }
        return decoded
    }

    private var needsFamilyIdentityRepairOnProfile: Bool {
        let members = cachedFamilyMembersForRepair
        guard !members.isEmpty else { return false }
        let canManage = FamilyAccessPolicy.canManageAppProfiles(members: members)
        return FamilyLocalStore.needsFamilyIdentityRepairHeuristic(members: members, canManageAppProfiles: canManage)
    }
    
    // MARK: - Body
    
    var body: some View {
        ZStack {
            // Фон — Storm Mesh neutral light (Batch 3, режим C)
            StormMeshBackground(variant: .neutral)
            
            VStack(spacing: 0) {
                // Навигационная панель (как в других экранах)
                ALADDINNavigationBar(
                    title: localizationManager.localized("profile_title"),
                    subtitle: localizationManager.localized("profile_subtitle"),
                    showBackButton: true,
                    onBack: {
                        // Haptic: ALADDINNavigationBar back (no double-fire).
                        logger.buttonTap("Back", screen: "Profile")
                        navigationManager.goBackToPreviousScreen(reason: "Profile.onBack")
                    }
                )
                
                // Кнопка редактирования профиля (вместо кнопки в header)
                HStack {
                    Spacer()
                    Button(action: {
                        logger.buttonTap("Edit Profile", screen: "Profile")
                        showEditProfile = true
                    }) {
                        Image(systemName: "pencil")
                            .foregroundColor(Color.secondaryGold)
                            .font(.system(size: 18))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .aladdinTapFeedback(.light)
                    .padding(.trailing)
                }
                
                // Основной контент
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: Spacing.l) {
                        // Шапка профиля
                        profileHeader
                        
                        // Статистика (данные с главной / MainViewModel)
                        profileStats
                        if let err = mainViewModel.errorMessage, !err.isEmpty {
                            Text(err)
                                .font(.caption)
                                .foregroundColor(.orange)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, Spacing.screenPadding)
                        }

                        familyInviteSection
                        
                        // Информация
                        profileInfo

                        familyIdentityRepairSection
                        
                        // Безопасность
                        securitySection
                        
                        // Согласие на обработку ПДн (152-ФЗ)
                        consentSection
                        
                        // Друзья и бонусы
                        friendsAndBonusSection
                        
                        // Spacer
                        Spacer()
                            .frame(height: Spacing.xxl)
                    }
                    .padding(.top, Spacing.s)
                }
            }
        }
        .navigationBarHidden(true)
        .onAppear {
            loadRegistrationDate()
            loadProfileImage()
            mainViewModel.requestRefreshDebounced()
            Task {
                // ProdQA S26: force subscription + dates on open (no hours of pending sync).
                await subscriptionManager.syncSubscriptionOnMainScreenAppear()
                await subscriptionManager.refreshSubscriptionStatus()
                await MainActor.run { loadRegistrationDate() }
            }
        }
        .sheet(isPresented: $showImagePicker) {
            ProfileImagePicker(selectedImage: $pendingCropImage)
        }
        .sheet(isPresented: $showAvatarCrop) {
            if let pendingCropImage {
                AvatarCropEditor(
                    image: pendingCropImage,
                    onCommit: { cropped in
                        selectedImage = cropped
                        saveProfileImage(cropped)
                        showAvatarCrop = false
                        self.pendingCropImage = nil
                        HapticFeedback.selection()
                    },
                    onCancel: {
                        showAvatarCrop = false
                        self.pendingCropImage = nil
                    }
                )
                .environmentObject(localizationManager)
            }
        }
        .onChange(of: pendingCropImage) { img in
            guard img != nil else { return }
            showAvatarCrop = true
        }
        .onChange(of: selectedImage) { newImage in
            if let image = newImage {
                saveProfileImage(image)
            }
        }
        .sheet(isPresented: $showTwoFactor) {
            TwoFactorAuthView(isPresented: $showTwoFactor)
                .environmentObject(navigationManager)
                .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showActiveSessions) {
            ActiveSessionsView(isPresented: $showActiveSessions)
                .environmentObject(navigationManager)
                .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showDeleteAccount) {
            DeleteAccountView(isPresented: $showDeleteAccount)
                .environmentObject(navigationManager)
                .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showEditProfile) {
            // S47 — ProfileEditView already wires AvatarCropEditor (not the stub EditProfileView).
            ProfileEditView()
                .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showAdultSafetyInstructions) {
            AdultSafetyInstructionsModal(isPresented: $showAdultSafetyInstructions)
                .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showReferralScreen) {
            ReferralScreen()
                .environmentObject(localizationManager)
                .environmentObject(navigationManager)
        }
        // ✅ Пересоздаём View при изменении языка для обновления всех текстов
        .id("profile_lang_\(localizationManager.currentLanguage.rawValue)")
    }
    
    // MARK: - Profile Header
    
    private var profileHeader: some View {
        VStack(spacing: Spacing.l) {
            // Большой аватар
            Button(action: {
                HapticFeedback.impact(.light)
                showImagePicker = true
            }) {
                ZStack {
                    Circle()
                        .fill(Color.backgroundMedium)
                        .frame(width: 100, height: 100)
                    
                    if let selectedImage = selectedImage {
                        Image(uiImage: selectedImage)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 100, height: 100)
                            .clipShape(Circle())
                    } else {
                        Text("👨")
                            .font(.system(size: 60))
                    }
                    
                    // Иконка редактирования
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Circle()
                                .fill(Color.secondaryGold)
                                .frame(width: 30, height: 30)
                                .overlay(
                                    Image(systemName: "camera.fill")
                                        .font(.system(size: 14))
                                        .foregroundColor(Color.backgroundDark)
                                )
                        }
                    }
                }
            }
            
            // Имя и email
            VStack(spacing: Spacing.xs) {
                Text(profileName.isEmpty ? localizationManager.localized("profile_name_placeholder") : profileName)
                    .font(.title2)
                    .foregroundColor(.white)
                
                Text(profileAlias.isEmpty ? localizationManager.localized("profile_email_placeholder") : profileAlias)
                    .font(.body)
                    .foregroundColor(.textSecondary)
            }
            
            // Статус подписки: все тарифы (включая free) + дата регистрации + срок/пояснение
            VStack(alignment: .leading, spacing: Spacing.s) {
                HStack(spacing: Spacing.s) {
                    Text("⭐")
                        .font(.system(size: 20))
                    Text(currentTariffDisplayName)
                        .font(.body.bold())
                        .foregroundColor(profileTariffAccent)
                }
                Text(SubscriptionProfileCaption.memberSinceLine(
                    isRussian: localizationManager.currentLanguage == .russian
                ))
                .font(.caption)
                .foregroundColor(.white.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("profile_member_since")
                if let formattedExpiry = SubscriptionProfileCaption.subscriptionExpiryFormatted(
                    tier: tariffManager.currentTariff,
                    trialStatus: subscriptionManager.trialStatus,
                    subscriptionExpiresAtIso: subscriptionExpiresAtIso,
                    currentSubscriptionExpiresAt: subscriptionManager.currentSubscription?.expiresAt,
                    language: localizationManager.currentLanguage
                ) {
                    Text("\(localizationManager.localized("profile_subscription_valid_until_prefix")) \(formattedExpiry)")
                        .font(.caption)
                        .foregroundColor(.textSecondary)
                } else {
                    Text(localizationManager.localized(
                        SubscriptionProfileCaption.subscriptionExpiryPlaceholderKey(tier: tariffManager.currentTariff)
                    ))
                        .font(.caption)
                        .foregroundColor(.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.l)
            .padding(.vertical, Spacing.s)
            .background(
                RoundedRectangle(cornerRadius: 20)
                    .fill(profileTariffAccent.opacity(0.22))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20)
                            .stroke(profileTariffAccent.opacity(0.55), lineWidth: 1)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 20))
            .onTapGesture {
                HapticFeedback.impact(.light)
                navigationManager.navigateTo(.tariffs)
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("profile_tariff_capsule")
            .id("profile_tariff_capsule_\(subscriptionManager.subscriptionDisplayEpoch)_\(tariffManager.currentTariff.rawValue)")
        }
    }
    
    // MARK: - Profile Stats
    
    private var profileStats: some View {
        HStack(spacing: Spacing.m) {
            Button {
                navigationManager.navigateTo(.analytics)
            } label: {
                statCard(icon: "🛡️", value: profileStatString(for: mainViewModel.threatsBlocked), label: localizationManager.localized("profile_threats_blocked"))
            }
            .aladdinTapFeedback(.light)
            .accessibilityIdentifier("profile_stat_threats")

            Button {
                navigationManager.navigateTo(.family)
            } label: {
                statCard(icon: "👥", value: profileStatString(for: mainViewModel.familyMembers), label: localizationManager.localized("profile_family_members"))
            }
            .aladdinTapFeedback(.light)
            .accessibilityIdentifier("profile_stat_family")

            Button {
                navigationManager.navigateTo(.devices)
            } label: {
                statCard(icon: "📱", value: profileStatString(for: mainViewModel.devicesProtected), label: localizationManager.localized("profile_devices"))
            }
            .aladdinTapFeedback(.light)
            .accessibilityIdentifier("profile_stat_devices")
        }
        .padding(.horizontal, Spacing.screenPadding)
    }

    /// Показывает «—», пока ни разу не успели подтянуть дашборд и идёт загрузка (избегаем ложных нулей при первом открытии).
    private func profileStatString(for value: Int) -> String {
        if mainViewModel.isLoading, mainViewModel.lastUpdateTime == nil {
            return "—"
        }
        return "\(value)"
    }
    
    private func statCard(icon: String, value: String, label: String) -> some View {
        // W8: one-line labels, scale instead of mid-word cut («Устройст ва» / «Угроз…»).
        VStack(spacing: Spacing.s) {
            Text(icon)
                .font(.system(size: 28))
            
            Text(value)
                .font(.title2)
                .foregroundColor(.textPrimary)
            
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundColor(.white.opacity(0.82))
                .multilineTextAlignment(.center)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .allowsTightening(true)
        }
        .frame(maxWidth: .infinity)
        .padding(Spacing.m)
        .stormGlassCard(cornerRadius: CornerRadius.medium)
    }
    
    // MARK: - Profile Info
    
    private var profileInfo: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            sectionTitle(localizationManager.localized("profile_personal_info_title"))
            
            VStack(spacing: Spacing.s) {
                infoRow(icon: "person", label: localizationManager.localized("profile_name"), value: profileName.isEmpty ? "" : profileName, optional: profileName.isEmpty)
                infoRow(icon: "envelope", label: localizationManager.localized("profile_email"), value: profileAlias.isEmpty ? "" : profileAlias, optional: profileAlias.isEmpty)
                
                // ✅ НОВОЕ: ID пользователя с кнопкой копирования
                if let memberId = UserDefaults.standard.string(forKey: "your_member_id"), !memberId.isEmpty {
                    Button(action: {
                        UIPasteboard.general.string = memberId
                        HapticFeedback.notification(.success)
                    }) {
                        HStack(spacing: Spacing.m) {
                            Image(systemName: "number")
                                .font(.system(size: 20))
                                .foregroundColor(.primaryBlue)
                                .frame(width: 24)
                            
                            VStack(alignment: .leading, spacing: Spacing.xs) {
                                Text(localizationManager.localized("profile_user_id"))
                                    .font(.caption)
                                    .foregroundColor(.textSecondary)
                                
                                HStack(spacing: 4) {
                                    Text(memberId)
                                        .font(.body)
                                        .foregroundColor(.textPrimary)
                                    
                                    Image(systemName: "doc.on.doc")
                                        .font(.system(size: 12))
                                        .foregroundColor(.primaryBlue)
                                }
                            }
                            
                            Spacer()
                        }
                        .padding(Spacing.m)
                        .stormGlassCard(cornerRadius: CornerRadius.medium)
                    }
                    .buttonStyle(PlainButtonStyle())
                }
                
                infoRow(
                    icon: "calendar",
                    label: localizationManager.localized("profile_member_since_label"),
                    value: registrationDate.isEmpty
                        ? localizationManager.localized("profile_registration_pending_sync")
                        : registrationDate
                )
            }
            .padding(.horizontal, Spacing.screenPadding)
        }
    }

    @ViewBuilder
    private var familyIdentityRepairSection: some View {
        if needsFamilyIdentityRepairOnProfile {
            VStack(alignment: .leading, spacing: Spacing.s) {
                sectionTitle(localizationManager.localized("family_identity_repair_section_title"))
                VStack(alignment: .leading, spacing: Spacing.m) {
                    Text(localizationManager.localized("family_identity_repair_section_body"))
                        .font(.caption)
                        .foregroundColor(.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(action: {
                        HapticFeedback.impact(.medium)
                        runFamilyIdentityRepairFromProfile()
                    }) {
                        HStack(spacing: Spacing.m) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 18))
                                .foregroundColor(.primaryBlue)
                            Text(localizationManager.localized("family_identity_repair_button"))
                                .font(.body)
                                .foregroundColor(.textPrimary)
                            Spacer()
                            if isFamilyIdentityRepairingProfile {
                                ProgressView()
                                    .scaleEffect(0.9)
                            }
                        }
                        .padding(Spacing.m)
                        .stormGlassCard(cornerRadius: CornerRadius.medium)
                    }
                    .buttonStyle(PlainButtonStyle())
                    .disabled(isFamilyIdentityRepairingProfile)
                }
                .padding(.horizontal, Spacing.screenPadding)
            }
            .id(familyIdentityRepairStamp)
        }
    }

    private func runFamilyIdentityRepairFromProfile() {
        let members = cachedFamilyMembersForRepair
        guard !members.isEmpty else { return }
        guard !isFamilyIdentityRepairingProfile else { return }
        isFamilyIdentityRepairingProfile = true
        FamilyLocalStore.repairFamilyIdentityFromLocalRoster(members)
        UserDefaults.standard.synchronize()
        FamilyLocalStore.notifyFamilyMembersUpdated()
        familyIdentityRepairStamp += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            isFamilyIdentityRepairingProfile = false
            familyIdentityRepairStamp += 1
        }
    }
    
    // MARK: - Security Section
    
    private var securitySection: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            sectionTitle(localizationManager.localized("profile_security_title"))
            
            VStack(spacing: Spacing.s) {
                securityButton(icon: "🛡️", title: localizationManager.localized("profile_safety_instructions"), action: { showAdultSafetyInstructions = true })
                securityButton(icon: "📱", title: localizationManager.localized("profile_two_factor_auth"), action: { showTwoFactor = true })
                securityButton(icon: "🔑", title: localizationManager.localized("profile_active_sessions"), action: { showActiveSessions = true })
                securityButton(icon: "🗑️", title: localizationManager.localized("profile_delete_account"), color: .red, action: { showDeleteAccount = true })
            }
            .padding(.horizontal, Spacing.screenPadding)
        }
    }
    
    // MARK: - Consent Section (152-ФЗ)
    
    private var consentSection: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            sectionTitle(localizationManager.localized("profile_consent_title"))
            
            VStack(spacing: Spacing.s) {
                // Статус согласия
                HStack(spacing: Spacing.m) {
                    Image(systemName: consentAccepted ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .font(.system(size: 24))
                        .foregroundColor(consentAccepted ? .green : .red)
                    
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(consentAccepted ? localizationManager.localized("profile_consent_provided") : localizationManager.localized("profile_consent_not_provided"))
                            .font(.bodyBold)
                            .foregroundColor(.textPrimary)
                        
                        if consentAccepted, !consentDate.isEmpty {
                            Text("\(localizationManager.localized("profile_consent_date")) \(formatConsentDate(consentDate))")
                                .font(.caption)
                                .foregroundColor(.textSecondary)
                        }
                    }
                    
                    Spacer()
                }
                .padding(Spacing.m)
                .stormGlassCard(cornerRadius: CornerRadius.medium)
                
                // Кнопки действий
                if consentAccepted {
                    // Просмотр документов
                    Button(action: {
                        HapticFeedback.selection()
                        URLHelper.openWebsite(urlString: "https://aladdin-ai.ru/consent.html", tariffId: nil)
                    }) {
                        HStack(spacing: Spacing.m) {
                            Image(systemName: "doc.text")
                                .font(.system(size: 18))
                                .foregroundColor(.primaryBlue)
                            
                            Text(localizationManager.localized("profile_consent_view"))
                                .font(.body)
                                .foregroundColor(.textPrimary)
                            
                            Spacer()
                            
                            Image(systemName: "chevron.right")
                                .font(.system(size: 14))
                                .foregroundColor(.textSecondary)
                        }
                        .padding(Spacing.m)
                        .stormGlassCard(cornerRadius: CornerRadius.medium)
                    }
                    
                    Button(action: {
                        HapticFeedback.selection()
                        URLHelper.openWebsite(urlString: "https://aladdin-ai.ru/privacy.html", tariffId: nil)
                    }) {
                        HStack(spacing: Spacing.m) {
                            Image(systemName: "lock.shield")
                                .font(.system(size: 18))
                                .foregroundColor(.primaryBlue)
                            
                            Text(localizationManager.localized("profile_consent_privacy_policy"))
                                .font(.body)
                                .foregroundColor(.textPrimary)
                            
                            Spacer()
                            
                            Image(systemName: "chevron.right")
                                .font(.system(size: 14))
                                .foregroundColor(.textSecondary)
                        }
                        .padding(Spacing.m)
                        .stormGlassCard(cornerRadius: CornerRadius.medium)
                    }
                    
                    // Отзыв согласия
                    Button(action: {
                        HapticFeedback.notification(.warning)
                        showConsentRevokeAlert = true
                    }) {
                        HStack(spacing: Spacing.m) {
                            Image(systemName: "xmark.circle")
                                .font(.system(size: 18))
                                .foregroundColor(.red)
                            
                            Text(localizationManager.localized("profile_consent_revoke"))
                                .font(.body)
                                .foregroundColor(.red)
                            
                            Spacer()
                        }
                        .padding(Spacing.m)
                        .background(
                            RoundedRectangle(cornerRadius: CornerRadius.medium)
                                .fill(Color.red.opacity(0.1))
                        )
                    }
                } else {
                    Text(localizationManager.localized("profile_consent_required_description"))
                        .font(.caption)
                        .foregroundColor(.textSecondary)
                        .padding(Spacing.m)
                        .stormGlassCard(cornerRadius: CornerRadius.medium)
                }
            }
            .padding(.horizontal, Spacing.screenPadding)
        }
        .alert(localizationManager.localized("profile_consent_revoke_title"), isPresented: $showConsentRevokeAlert) {
            Button(localizationManager.localized("profile_consent_revoke_cancel"), role: .cancel) {
                HapticFeedback.selection()
            }
            Button(localizationManager.localized("profile_consent_revoke_confirm"), role: .destructive) {
                HapticFeedback.notification(.warning)
                consentAccepted = false
                consentDate = ""
                // TODO: Отправить запрос на сервер об отзыве согласия
            }
        } message: {
            Text(localizationManager.localized("profile_consent_revoke_message"))
        }
    }
    
    // ✅ ИСПРАВЛЕНИЕ BUILD 90: Статические форматтеры для предотвращения рекурсии
    private static let isoDateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        return formatter
    }()
    
    private static let consentDateFormatterRU: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.locale = Locale(identifier: "ru_RU")
        return formatter
    }()
    
    private static let consentDateFormatterEN: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.locale = Locale(identifier: "en_US")
        return formatter
    }()
    
    private func formatConsentDate(_ dateString: String) -> String {
        if let date = Self.isoDateFormatter.date(from: dateString) {
            // ✅ Используем статические форматтеры вместо создания новых каждый раз
            let displayFormatter = localizationManager.currentLanguage == .russian 
                ? Self.consentDateFormatterRU 
                : Self.consentDateFormatterEN
            return displayFormatter.string(from: date)
        }
        return dateString
    }
    
    // MARK: - Invite Sections
    
    @ViewBuilder
    private var familyInviteSection: some View {
        // Family only: invite (caregiver) + join by FAM/QR (everyone). No promo/referral here.
        VStack(alignment: .leading, spacing: Spacing.s) {
            sectionTitle(localizationManager.localized("profile_family_invite_section_title"))

            VStack(spacing: Spacing.s) {
                if FamilyAccessPolicy.isCaregiver() {
                    Button(action: {
                        HapticFeedback.impact(.medium)
                        FamilyReferralAnalytics.track(.inviteTap, parameters: ["source": "profile_family_top"])
                        navigationManager.openFamilyConnect(mode: .full)
                    }) {
                        profileActionCard(
                            icon: "👨‍👩‍👧‍👦",
                            title: localizationManager.localized("profile_invite_family_members"),
                            subtitle: localizationManager.localized("profile_invite_family_members_desc")
                        )
                    }
                }

                Button(action: {
                    HapticFeedback.impact(.medium)
                    navigationManager.navigateTo(.invitationCode)
                }) {
                    profileActionCard(
                        icon: "🔑",
                        title: localizationManager.localized("profile_join_family"),
                        subtitle: localizationManager.localized("profile_join_family_desc")
                    )
                }

                Button(action: {
                    HapticFeedback.impact(.medium)
                    navigationManager.navigateTo(.qrCode)
                }) {
                    profileActionCard(
                        icon: "📷",
                        title: localizationManager.localized("profile_join_by_qr"),
                        subtitle: localizationManager.localized("add_member_scan_qr_desc")
                    )
                }
                .accessibilityIdentifier("profile_join_by_qr")
            }
            .padding(.horizontal, Spacing.screenPadding)
        }
    }

    private var friendsAndBonusSection: some View {
        // Growth only: referral (share your code) + team promo (redeem ALADDIN code). Not family FAM.
        VStack(alignment: .leading, spacing: Spacing.s) {
            sectionTitle(localizationManager.localized("profile_friends_bonus_section_title"))

            VStack(spacing: Spacing.s) {
                if FamilyAccessPolicy.isCaregiver() {
                    Button(action: {
                        HapticFeedback.selection()
                        FamilyReferralAnalytics.track(.inviteTap, parameters: ["source": "profile_referral"])
                        showReferralScreen = true
                    }) {
                        profileActionCard(
                            icon: "🎁",
                            title: localizationManager.localized("profile_invite_friends"),
                            subtitle: localizationManager.localized("profile_invite_discount")
                        )
                    }
                }

                Button(action: {
                    HapticFeedback.impact(.light)
                    navigationManager.navigateTo(.promoActivation)
                }) {
                    profileActionCard(
                        icon: "🎟️",
                        title: localizationManager.localized("profile_activate_promo"),
                        subtitle: localizationManager.localized("profile_activate_promo_desc")
                    )
                }
            }
            .padding(.horizontal, Spacing.screenPadding)
        }
    }

    private func profileActionCard(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: Spacing.m) {
            Text(icon)
                .font(.system(size: 24))

            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title)
                    .font(.bodyBold)
                    .foregroundColor(.textPrimary)

                Text(subtitle)
                    .font(.caption)
                    .foregroundColor(.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.system(size: 14))
                .foregroundColor(.textSecondary)
        }
        .padding(Spacing.m)
        .stormGlassCard(cornerRadius: CornerRadius.medium)
    }
    
    // MARK: - Helper Views
    
    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.h3)
            .foregroundColor(.textPrimary)
            .padding(.horizontal, Spacing.screenPadding)
    }
    
    private func infoRow(icon: String, label: String, value: String, optional: Bool = false) -> some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: icon)
                .font(.system(size: 20))
                .foregroundColor(.primaryBlue)
                .frame(width: 24)
            
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(label)
                    .font(.caption)
                    .foregroundColor(.textSecondary)
                
                if value.isEmpty && optional {
                    Text(localizationManager.localized("profile_not_specified"))
                        .font(.body)
                        .foregroundColor(.textSecondary)
                        .italic()
                } else {
                    Text(value)
                        .font(.body)
                        .foregroundColor(.textPrimary)
                }
            }
            
            Spacer()
        }
        .padding(Spacing.m)
        .stormGlassCard(cornerRadius: CornerRadius.medium)
    }
    
    private func securityButton(icon: String, title: String, color: Color = .textPrimary, action: @escaping () -> Void = {}) -> some View {
        Button(action: {
            HapticFeedback.impact(.light)
            action()
        }) {
            HStack(spacing: Spacing.m) {
                Text(icon)
                    .font(.system(size: 24))
                
                Text(title)
                    .font(.body)
                    .foregroundColor(color)
                
                Spacer()
                
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(color)
            }
                        .padding(Spacing.m)
                        .stormGlassCard(cornerRadius: CornerRadius.medium)
        }
        .buttonStyle(PlainButtonStyle())
    }
    
    // MARK: - Load Registration Date
    
    private func loadRegistrationDate() {
        // W6 + S26 — never invent "today"; freeze JWT/trial/server ASAP so UI is not stuck on pending.
        let isRussian = localizationManager.currentLanguage == .russian
        if let tokenIssued = subscriptionManager.currentToken?.issuedAt {
            _ = AccountRegistrationDateStore.captureIfNeeded(tokenIssued)
        }
        if let trialStart = subscriptionManager.trialStatus?.startDate {
            _ = AccountRegistrationDateStore.captureIfNeeded(trialStart)
        }
        if let formatted = AccountRegistrationDateStore.displayString(isRussian: isRussian) {
            registrationDate = formatted
            return
        }
        registrationDate = ""
        APIService.shared.getUserProfile { result in
            DispatchQueue.main.async {
                if case .success(let profile) = result {
                    _ = AccountRegistrationDateStore.captureFromServerString(profile.registrationDate)
                }
                if let tokenIssued = self.subscriptionManager.currentToken?.issuedAt {
                    _ = AccountRegistrationDateStore.captureIfNeeded(tokenIssued)
                }
                if let formatted = AccountRegistrationDateStore.displayString(isRussian: isRussian) {
                    self.registrationDate = formatted
                }
            }
        }
    }
    
    // MARK: - Profile Image Management
    
    private func loadProfileImage() {
        selectedImage = ProfileImageManager.shared.loadProfileImage(for: .main)
    }
    
    private func saveProfileImage(_ image: UIImage) {
        logger.business("Saving profile image")
        _ = ProfileImageManager.shared.saveProfileImage(image, for: .main)
    }
}

// MARK: - Image Picker

struct ProfileImagePicker: UIViewControllerRepresentable {
    @Binding var selectedImage: UIImage?
    @Environment(\.dismiss) private var dismiss
    
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.delegate = context.coordinator
        picker.sourceType = .photoLibrary
        return picker
    }
    
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: ProfileImagePicker
        
        init(_ parent: ProfileImagePicker) {
            self.parent = parent
        }
        
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey : Any]) {
            if let image = info[.originalImage] as? UIImage {
                parent.selectedImage = image
            }
            parent.dismiss()
        }
        
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

// MARK: - Modal Views

struct TwoFactorAuthView: View {
    @Binding var isPresented: Bool
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    var body: some View {
        NavigationView {
            Form {
                // Honest UX: TOTP not shipped — Soon + disabled (no fake enable).
                HStack {
                    Text(localizationManager.localized("profile_2fa_enable"))
                    Spacer()
                    Text(localizationManager.localized("profile_2fa_soon"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.secondary.opacity(0.15))
                        .clipShape(Capsule())
                }
                Toggle(localizationManager.localized("profile_2fa_enable"), isOn: .constant(false))
                    .disabled(true)
                    .opacity(0.45)
                Text(localizationManager.localized("profile_2fa_soon_body"))
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
            .padding()
            .navigationTitle(localizationManager.localized("profile_2fa_title"))
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(localizationManager.localized("profile_2fa_done")) {
            HapticFeedback.selection()
            isPresented = false
        }
                }
            }
            .id("2fa_lang_\(localizationManager.currentLanguage.rawValue)")
        }
    }
}

struct ActiveSessionsView: View {
    @Binding var isPresented: Bool
    @EnvironmentObject private var navigationManager: NavigationManager
    @EnvironmentObject private var localizationManager: LocalizationManager

    @State private var familyDevices: [DeviceResponse] = []
    @State private var isLoading = false
    @State private var softError: String?
    @State private var devicePendingRemove: DeviceResponse?
    @State private var isRemoving = false

    /// Real device marketing name when available; never a hardcoded “iPhone 13”.
    private var thisDeviceLabel: String {
        let model = UIDevice.current.model // e.g. "iPhone"
        let name = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, name.count <= 40 {
            return name
        }
        return model.isEmpty
            ? localizationManager.localized("active_sessions_this_device")
            : model
    }

    /// Other family protection devices (no GPS). Current phone is shown separately.
    private var otherFamilyDevices: [DeviceResponse] {
        let localName = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return familyDevices.filter { device in
            let n = device.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !localName.isEmpty, n == localName { return false }
            return true
        }
    }
    
    var body: some View {
        NavigationView {
            List {
                if let softError, !softError.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(softError)
                                .font(.caption)
                                .foregroundColor(.orange)
                            Button(localizationManager.localized("active_sessions_retry")) {
                                HapticFeedback.impact(.light)
                                loadFamilyDevices()
                            }
                            .font(.caption.weight(.semibold))
                            .accessibilityIdentifier("active_sessions_retry")
                        }
                    }
                }

                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(thisDeviceLabel)
                                .font(.headline)
                            Spacer()
                            Text(localizationManager.localized("active_sessions_current_badge"))
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.green)
                        }
                        Text(localizationManager.localized("active_sessions_this_device_hint"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(.vertical, 4)
                    .accessibilityIdentifier("active_sessions_current_device")
                } header: {
                    Text(localizationManager.localized("active_sessions_section_this_device"))
                }

                Section {
                    if isLoading && familyDevices.isEmpty {
                        HStack {
                            ProgressView()
                            Text(localizationManager.localized("active_sessions_loading"))
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                    } else if otherFamilyDevices.isEmpty {
                        Text(localizationManager.localized("active_sessions_family_empty"))
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .padding(.vertical, 4)
                    } else {
                        ForEach(otherFamilyDevices) { device in
                            familyDeviceRow(device)
                        }
                    }
                } header: {
                    Text(localizationManager.localized("active_sessions_section_family"))
                } footer: {
                    Text(localizationManager.localized("active_sessions_apple_privacy_note"))
                        .font(.caption2)
                }
            }
            .navigationTitle(localizationManager.localized("active_sessions_title"))
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(localizationManager.localized("active_sessions_done")) {
            HapticFeedback.selection()
            isPresented = false
        }
                }
            }
            .id("active_sessions_lang_\(localizationManager.currentLanguage.rawValue)")
            .onAppear { loadFamilyDevices() }
            .refreshable { loadFamilyDevices() }
            .alert(
                localizationManager.localized("active_sessions_sign_out_title"),
                isPresented: Binding(
                    get: { devicePendingRemove != nil },
                    set: { if !$0 { devicePendingRemove = nil } }
                )
            ) {
                Button(localizationManager.localized("active_sessions_logout"), role: .destructive) {
                    HapticFeedback.notification(.warning)
                    if let device = devicePendingRemove {
                        confirmSignOut(device)
                    }
                }
                Button(localizationManager.localized("active_sessions_done"), role: .cancel) {
                    HapticFeedback.selection()
                    devicePendingRemove = nil
                }
            } message: {
                Text(localizationManager.localized("active_sessions_sign_out_message"))
            }
            .disabled(isRemoving)
        }
    }

    @ViewBuilder
    private func familyDeviceRow(_ device: DeviceResponse) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: deviceTypeSymbol(device.type))
                .foregroundColor(.secondary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(device.name.isEmpty
                     ? localizationManager.localized("active_sessions_device_name_default")
                     : device.name)
                    .font(.headline)
                Text(familyDeviceSubtitle(device))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button(localizationManager.localized("active_sessions_logout")) {
                HapticFeedback.notification(.warning)
                devicePendingRemove = device
            }
            .font(.caption.weight(.semibold))
            .foregroundColor(.red)
            .accessibilityIdentifier("active_sessions_sign_out_\(device.id)")
        }
        .padding(.vertical, 4)
    }

    private func familyDeviceSubtitle(_ device: DeviceResponse) -> String {
        let typeLabel = humanDeviceType(device.type)
        let last = formattedLastActive(device.lastActive)
        let owner = device.owner.trimmingCharacters(in: .whitespacesAndNewlines)
        if owner.isEmpty {
            return "\(typeLabel) · \(last)"
        }
        return "\(typeLabel) · \(owner) · \(last)"
    }

    private func humanDeviceType(_ raw: String) -> String {
        switch raw.lowercased() {
        case "iphone": return "iPhone"
        case "ipad": return "iPad"
        case "mac", "macos": return "Mac"
        case "android": return "Android"
        default:
            return localizationManager.localized("active_sessions_device_type_generic")
        }
    }

    private func deviceTypeSymbol(_ raw: String) -> String {
        switch raw.lowercased() {
        case "iphone": return "iphone"
        case "ipad": return "ipad"
        case "mac", "macos": return "laptopcomputer"
        case "android": return "smartphone"
        default: return "desktopcomputer"
        }
    }

    private func formattedLastActive(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return localizationManager.localized("active_sessions_last_active_unknown")
        }
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let date = isoFrac.date(from: trimmed) ?? iso.date(from: trimmed) {
            return DateFormatterService.shared.formatDateTime(date)
        }
        return trimmed
    }

    private func loadFamilyDevices() {
        isLoading = true
        softError = nil
        APIService.shared.getDevices { result in
            DispatchQueue.main.async {
                isLoading = false
                switch result {
                case .success(let list):
                    // Real family devices only — never invent “iPhone 13” rows. No GPS fields shown.
                    familyDevices = list
                    var seen = Set<String>()
                    let deduped = list.filter { seen.insert($0.id).inserted }.count
                    FamilyDevicesCountStore.publish(count: deduped)
                case .failure:
                    familyDevices = []
                    softError = localizationManager.localized("active_sessions_load_failed")
                }
            }
        }
    }

    private func confirmSignOut(_ device: DeviceResponse) {
        devicePendingRemove = nil
        isRemoving = true
        Task { @MainActor in
            let allowed = await ParentSessionGate.confirmSensitiveAction()
            guard allowed else {
                isRemoving = false
                softError = localizationManager.localized("active_sessions_gate_denied")
                return
            }
            APIService.shared.removeDevice(deviceId: device.id) { result in
                DispatchQueue.main.async {
                    isRemoving = false
                    switch result {
                    case .success:
                        familyDevices.removeAll { $0.id == device.id }
                        NotificationCenter.default.post(name: NSNotification.Name("FamilyDevicesDidChange"), object: nil)
                    case .failure:
                        softError = localizationManager.localized("active_sessions_sign_out_failed")
                    }
                }
            }
        }
    }
}

struct DeleteAccountView: View {
    @Binding var isPresented: Bool
    @EnvironmentObject private var navigationManager: NavigationManager
    @EnvironmentObject private var localizationManager: LocalizationManager
    @State private var confirmText: String = ""
    @State private var isDeleting: Bool = false
    @State private var errorMessage: String? = nil
    @State private var showSuccessAlert: Bool = false
    @State private var showFinalConfirm: Bool = false
    @FocusState private var isConfirmFieldFocused: Bool

    /// Accept both RU and EN keywords so App Review / language mismatch never blocks delete.
    private static let acceptedKeywords: Set<String> = ["УДАЛИТЬ", "DELETE"]

    private var normalizedConfirmText: String {
        confirmText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
    }

    private var isConfirmationValid: Bool {
        Self.acceptedKeywords.contains(normalizedConfirmText)
    }

    private var preferredConfirmKeyword: String {
        localizationManager.currentLanguage == .russian ? "УДАЛИТЬ" : "DELETE"
    }
    
    var body: some View {
        NavigationView {
            Form {
                Section(header: Text(localizationManager.localized("profile_delete_warning"))) {
                    Text(localizationManager.localized("profile_delete_message"))
                        .foregroundColor(.red)
                }
                Section(header: Text(localizationManager.localized("profile_delete_confirm"))) {
                    TextField(localizationManager.localized("delete_account_confirm_placeholder"), text: $confirmText)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled(true)
                        .textContentType(.none)
                        .disabled(isDeleting)
                        .focused($isConfirmFieldFocused)
                        .submitLabel(.done)
                        .onSubmit {
                            if isConfirmationValid { deleteAccount() }
                        }
                    Text(localizationManager.localized("profile_delete_confirm_text"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    HStack(spacing: 6) {
                        Image(systemName: isConfirmationValid ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(isConfirmationValid ? .green : .secondary)
                        Text(
                            isConfirmationValid
                                ? localizationManager.localized("delete_account_confirm_ready")
                                : localizationManager.localized("delete_account_confirm_hint", preferredConfirmKeyword)
                        )
                        .font(.caption)
                        .foregroundColor(isConfirmationValid ? .green : .secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                
                if let errorMessage = errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundColor(.red)
                            .font(.caption)
                    }
                }

                Section {
                    Button(role: .destructive) {
                        HapticFeedback.notification(.warning)
                        isConfirmFieldFocused = false
                        showFinalConfirm = true
                    } label: {
                        HStack {
                            Spacer()
                            if isDeleting {
                                ProgressView()
                                    .progressViewStyle(CircularProgressViewStyle())
                            } else {
                                Text(localizationManager.localized("delete_account_button"))
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(!isConfirmationValid || isDeleting)
                    .opacity(isConfirmationValid && !isDeleting ? 1.0 : 0.45)
                    .accessibilityIdentifier("delete_account_confirm_button")
                    .id("deleteAccountCTA")
                }
            }
            .navigationTitle(localizationManager.localized("delete_account_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(localizationManager.localized("delete_account_cancel")) {
                        HapticFeedback.selection()
                        isPresented = false
                    }
                    .disabled(isDeleting)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(localizationManager.localized("delete_account_keyboard_done")) {
                        HapticFeedback.selection()
                        isConfirmFieldFocused = false
                    }
                }
            }
            .id("delete_account_lang_\(localizationManager.currentLanguage.rawValue)")
            .onAppear {
                isConfirmFieldFocused = true
            }
            .onChange(of: isConfirmationValid) { valid in
                if valid {
                    isConfirmFieldFocused = false
                }
            }
            .confirmationDialog(
                localizationManager.localized("delete_account_final_title"),
                isPresented: $showFinalConfirm,
                titleVisibility: .visible
            ) {
                Button(localizationManager.localized("delete_account_final_confirm"), role: .destructive) {
                    HapticFeedback.notification(.error)
                    deleteAccount()
                }
                Button(localizationManager.localized("delete_account_cancel"), role: .cancel) {
                    HapticFeedback.selection()
                }
            } message: {
                Text(localizationManager.localized("delete_account_final_message"))
            }
            .alert(localizationManager.localized("delete_account_success_title"), isPresented: $showSuccessAlert) {
                Button("OK") {
                    HapticFeedback.notification(.success)
                    handleAccountDeleted()
                }
            } message: {
                Text(localizationManager.localized("delete_account_success_message"))
            }
        }
    }
    
    // MARK: - Delete Account Logic
    
    private func deleteAccount() {
        guard isConfirmationValid else {
            errorMessage = localizationManager.localized("delete_account_confirm_hint", preferredConfirmKeyword)
            return
        }
        
        isDeleting = true
        errorMessage = nil
        isConfirmFieldFocused = false
        
        let apiService = APIService.shared
        // Prefer language keyword for logs/server body; both are accepted client-side.
        let code = Self.acceptedKeywords.contains(normalizedConfirmText)
            ? normalizedConfirmText
            : preferredConfirmKeyword
        apiService.deleteAccount(confirmationCode: code) { [self] result in
            DispatchQueue.main.async {
                isDeleting = false
                
                switch result {
                case .success(let response):
                    if response.success {
                        // Успешное удаление
                        clearLocalData()
                        showSuccessAlert = true
                    } else {
                        if response.error == "gateway_envelope" {
                            errorMessage = localizationManager.localized("delete_account_error_gateway")
                        } else {
                            errorMessage = response.message ?? localizationManager.localized("delete_account_error_generic")
                        }
                    }
                    
                case .failure(let error):
                    // Обработка ошибок
                    if let networkError = error as? NetworkError {
                        switch networkError {
                        case .unauthorized:
                            errorMessage = localizationManager.localized("delete_account_error_unauthorized")
                        case .internalServerError(let message), .badGateway(let message), .serviceUnavailable(let message):
                            errorMessage = message ?? localizationManager.localized("delete_account_error_server")
                        case .noConnection, .timeout, .serverUnavailable, .dnsResolutionFailed:
                            errorMessage = localizationManager.localized("delete_account_error_network")
                        default:
                            errorMessage = networkError.localizedDescription.isEmpty ? localizationManager.localized("delete_account_error_generic") : networkError.localizedDescription
                        }
                    } else {
                        errorMessage = error.localizedDescription
                    }
                }
            }
        }
    }
    
    private func clearLocalData() {
        // Очистка локальных данных
        StorageManager.shared.clearAllData()
        AntifakePrivacyWipe.wipeAllLocalData()
        
        // Очистка токена авторизации
        AppConfig.authToken = nil
        
        // Очистка кэша (если есть)
        // CacheManager очищается через StorageManager.clearAllData()
        
        print("✅ DeleteAccountView: Все локальные данные очищены")
    }
    
    private func handleAccountDeleted() {
        // Закрываем модальное окно
        isPresented = false
        
        // Корень входа (SimpleHome / Main) — без вспышки старой сетки.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            navigationManager.reset()
            
            // Отправляем уведомление о удалении аккаунта (для обработки в AppDelegate или главном экране)
            NotificationCenter.default.post(name: NSNotification.Name("UserAccountDeleted"), object: nil)
        }
    }
}

struct EditProfileView: View {
    @Binding var isPresented: Bool
    @EnvironmentObject private var navigationManager: NavigationManager
    @EnvironmentObject private var localizationManager: LocalizationManager
    @AppStorage("profile_name") private var storedName: String = ""
    @AppStorage("profile_alias") private var storedAlias: String = ""
    @State private var name: String = ""
    @State private var alias: String = ""
    @State private var showPasswordResetSheet = false
    
    var body: some View {
        NavigationView {
            Form {
                Section(header: Text(localizationManager.localized("edit_profile_photo"))) {
                    Button(action: {
                        HapticFeedback.selection()
                        // TODO: Реализовать выбор фото
                    }) {
                        HStack {
                            Image(systemName: "person.circle.fill")
                                .font(.system(size: 60))
                                .foregroundColor(.gray)
                            Text(localizationManager.localized("edit_profile_photo_hint"))
                                .font(.body)
                                .foregroundColor(.primary)
                            Spacer()
                        }
                    }
                }
                
                Section(header: Text(localizationManager.localized("edit_profile_info"))) {
                    TextField(localizationManager.localized("edit_profile_name"), text: $name)
                    TextField(localizationManager.localized("edit_profile_email"), text: $alias)
                }
                
                Section {
                    Button(localizationManager.localized("edit_profile_reset_password")) {
                        HapticFeedback.impact(.light)
                        showPasswordResetSheet = true
                    }
                    .foregroundColor(.blue)
                }
                
                Section {
                    Button(localizationManager.localized("edit_profile_save")) {
                        HapticFeedback.impact(.medium)
                        saveProfile()
                    }
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity)
                }
                .padding()
            }
            .navigationTitle(localizationManager.localized("edit_profile_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(localizationManager.localized("edit_profile_cancel")) {
                        HapticFeedback.selection()
                        isPresented = false
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(localizationManager.localized("edit_profile_save")) {
                        HapticFeedback.impact(.medium)
                        saveProfile()
                    }
                }
            }
            .onAppear {
                name = storedName
                alias = storedAlias
            }
            .sheet(isPresented: $showPasswordResetSheet) {
                PasswordResetSheet(initialEmail: PasswordResetEmailResolver.resolved(storedAlias: alias))
                    .environmentObject(localizationManager)
            }
            .id("edit_profile_lang_\(localizationManager.currentLanguage.rawValue)")
        }
    }
    
    // MARK: - Save Profile
    
    private func saveProfile() {
        storedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        storedAlias = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        isPresented = false
    }
}

// MARK: - Adult Safety Instructions Modal

struct AdultSafetyInstructionsModal: View {
    @Binding var isPresented: Bool
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    var body: some View {
        NavigationView {
            ZStack {
                StormMeshBackground(variant: .neutral)
                ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: Spacing.l) {
                    Text(localizationManager.localized("profile_safety_reminder"))
                        .font(.system(size: 28, weight: .bold))
                        .foregroundColor(.textPrimary)
                    
                    // Защита от мошенников
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        Text(localizationManager.localized("profile_dont_trust_calls"))
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(.textPrimary)
                        
                        Text(localizationManager.localized("profile_dont_trust_authorities"))
                            .font(.system(size: 16))
                            .foregroundColor(.textPrimary)
                            .padding(.vertical, Spacing.xs)
                        
                        Text(localizationManager.localized("profile_dont_trust_services"))
                            .font(.system(size: 16))
                            .foregroundColor(.textPrimary)
                            .padding(.vertical, Spacing.xs)
                        
                        Text(localizationManager.localized("profile_correct_behavior"))
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(Color.secondaryGold)
                            .padding(.top, Spacing.s)
                        
                        Text(localizationManager.localized("profile_safety_rules"))
                            .font(.system(size: 16))
                            .foregroundColor(.textPrimary)
                    }
                    .padding(Spacing.m)
                    .stormGlassCard(cornerRadius: CornerRadius.medium)
                    
                    // Опасные ссылки
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        Text(localizationManager.localized("profile_dangerous_links"))
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(.textPrimary)
                        
                        Text(localizationManager.localized("profile_dont_click"))
                            .font(.system(size: 16))
                            .foregroundColor(.textPrimary)
                            .padding(.vertical, Spacing.xs)
                        
                        Text(localizationManager.localized("profile_correct_behavior"))
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(Color.secondaryGold)
                            .padding(.top, Spacing.s)
                        
                        Text(localizationManager.localized("profile_link_safety"))
                            .font(.system(size: 16))
                            .foregroundColor(.textPrimary)
                    }
                    .padding(Spacing.m)
                    .stormGlassCard(cornerRadius: CornerRadius.medium)
                    
                    // Защита детей
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        Text(localizationManager.localized("profile_child_protection"))
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(.textPrimary)
                        
                        Text(localizationManager.localized("profile_device_control"))
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(Color.secondaryGold)
                            .padding(.top, Spacing.s)
                        
                        Text(localizationManager.localized("profile_device_rules"))
                            .font(.system(size: 16))
                            .foregroundColor(.textPrimary)
                            .padding(.vertical, Spacing.xs)
                        
                        Text(localizationManager.localized("profile_communication"))
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(Color.secondaryGold)
                            .padding(.top, Spacing.s)
                        
                        Text(localizationManager.localized("profile_communication_rules"))
                            .font(.system(size: 16))
                            .foregroundColor(.textPrimary)
                            .padding(.vertical, Spacing.xs)
                    }
                    .padding(Spacing.m)
                    .stormGlassCard(cornerRadius: CornerRadius.medium)
                    
                    // Финансовая безопасность
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        Text(localizationManager.localized("profile_financial_safety"))
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(.textPrimary)
                        
                        Text(localizationManager.localized("profile_financial_rules"))
                            .font(.system(size: 16))
                            .foregroundColor(.textPrimary)
                            .padding(.vertical, Spacing.xs)
                    }
                    .padding(Spacing.m)
                    .stormGlassCard(cornerRadius: CornerRadius.medium)
                    
                    // Экстренные ситуации
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        Text(localizationManager.localized("profile_emergency"))
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(.textPrimary)
                        
                        Text(localizationManager.localized("profile_emergency_rules"))
                            .font(.system(size: 16))
                            .foregroundColor(.textPrimary)
                            .padding(.vertical, Spacing.xs)
                    }
                    .padding(Spacing.m)
                    .stormGlassCard(cornerRadius: CornerRadius.medium)
                }
                .padding()
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .modifier(StormHiddenNavBarModifier())
            .aladdinToolbar { safetyDoneToolbar }
        }
    }

    private var safetyDoneToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigationBarTrailing) {
            Button(localizationManager.localized("profile_safety_done")) {
                HapticFeedback.selection()
                isPresented = false
            }
        }
    }
}

// MARK: - Preview

struct ProfileScreen_Previews: PreviewProvider {
    static var previews: some View {
        ProfileScreen()
            .environmentObject(MainViewModel())
            .environmentObject(NavigationManager())
            .environmentObject(LocalizationManager.shared)
            .environmentObject(SubscriptionManager.shared)
    }
}




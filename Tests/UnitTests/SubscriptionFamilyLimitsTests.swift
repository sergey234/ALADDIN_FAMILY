import XCTest
@testable import ALADDIN

@MainActor
final class SubscriptionFamilyLimitsTests: XCTestCase {
    
    var subscriptionManager: SubscriptionManager!
    
    override func setUpWithError() throws {
        try super.setUpWithError()
        subscriptionManager = SubscriptionManager.shared
        // Reset for clean tests
        UserDefaults.standard.removeObject(forKey: "family_limit")
        UserDefaults.standard.removeObject(forKey: "family_remaining")
        UserDefaults.standard.removeObject(forKey: "family_roster_used_last")
        UserDefaults.standard.removeObject(forKey: "family_quota_source_last")
        UserDefaults.standard.removeObject(forKey: "family_quota_family_id_last")
        UserDefaults.standard.removeObject(forKey: FamilyLocalStore.familyIdKey)
        UserDefaults.standard.removeObject(forKey: FamilyLocalStore.lastResolvedFamilyIdKey)
        UserDefaults.standard.removeObject(forKey: FamilyLocalStore.yourMemberIdUserDefaultsKey)
        UserDefaults.standard.removeObject(forKey: "current_user_role")
        UserDefaults.standard.removeObject(forKey: "debug_qa_local_trial_override_v1")
        // Reset in-memory Hybrid-B snapshot (singleton) to tariffFallback free=1.
        let reset = SubscriptionStatus(
            level: .free,
            isActive: true,
            expiresAt: nil,
            trialInfo: nil,
            limits: SubscriptionLimits.freeLimits,
            components: [],
            lastUpdated: Date()
        )
        subscriptionManager.updateSubscriptionStatus(reset)
    }
    
    override func tearDownWithError() throws {
        UserDefaults.standard.removeObject(forKey: "family_limit")
        UserDefaults.standard.removeObject(forKey: "family_remaining")
        UserDefaults.standard.removeObject(forKey: "family_roster_used_last")
        UserDefaults.standard.removeObject(forKey: "family_quota_source_last")
        UserDefaults.standard.removeObject(forKey: "family_quota_family_id_last")
        UserDefaults.standard.removeObject(forKey: FamilyLocalStore.familyIdKey)
        UserDefaults.standard.removeObject(forKey: FamilyLocalStore.lastResolvedFamilyIdKey)
        UserDefaults.standard.removeObject(forKey: FamilyLocalStore.yourMemberIdUserDefaultsKey)
        UserDefaults.standard.removeObject(forKey: "current_user_role")
        UserDefaults.standard.removeObject(forKey: "debug_qa_local_trial_override_v1")
        subscriptionManager = nil
        try super.tearDownWithError()
    }
    
    func testFamilyMemberLimitForAllTiers() {
        XCTAssertEqual(subscriptionManager.familyMemberLimit(for: .free), 4)
        XCTAssertEqual(subscriptionManager.familyMemberLimit(for: .trial), 6)
        XCTAssertEqual(subscriptionManager.familyMemberLimit(for: .personal), 4)
        XCTAssertEqual(subscriptionManager.familyMemberLimit(for: .family), 6)
        XCTAssertEqual(subscriptionManager.familyMemberLimit(for: .premium), 15)
    }
    
    func testCanAddFamilyMemberUnderLimit() {
        // Use direct method without full status (to avoid initializer issues)
        // Simulate by calling update (it sets limit to 3 for .trial)
        let testStatus = SubscriptionStatus(
            level: .trial,
            isActive: true,
            expiresAt: Date().addingTimeInterval(86400),
            trialInfo: nil,
            limits: SubscriptionLimits.trialLimits,
            components: [],
            lastUpdated: Date()
        )
        subscriptionManager.updateSubscriptionStatus(testStatus)
        
        let (allowed, message, upgradeSuggested) = subscriptionManager.canAddFamilyMember(currentCount: 2)
        XCTAssertTrue(allowed, "Should allow adding when under limit")
        XCTAssertNil(message)
        XCTAssertFalse(upgradeSuggested)
    }
    
    func testCanAddFamilyMemberAtLimit() {
        let testStatus = SubscriptionStatus(
            level: .trial,
            isActive: true,
            expiresAt: nil,
            trialInfo: nil,
            limits: SubscriptionLimits.trialLimits,
            components: [],
            lastUpdated: Date()
        )
        subscriptionManager.updateSubscriptionStatus(testStatus)
        
        let (allowed, message, upgrade) = subscriptionManager.canAddFamilyMember(currentCount: 6)
        XCTAssertFalse(allowed)
        XCTAssertNotNil(message)
        XCTAssertTrue(upgrade)
        XCTAssertTrue(message!.contains("6"))
    }
    
    func testCanAddFamilyMemberFreeTier() {
        let testStatus = SubscriptionStatus(
            level: .free,
            isActive: true,
            expiresAt: nil,
            trialInfo: nil,
            limits: SubscriptionLimits.freeLimits,
            components: [],
            lastUpdated: Date()
        )
        subscriptionManager.updateSubscriptionStatus(testStatus)
        
        XCTAssertTrue(subscriptionManager.canAddFamilyMember(currentCount: 3).0)
        let (allowed, _, _) = subscriptionManager.canAddFamilyMember(currentCount: 4)
        XCTAssertFalse(allowed) // At limit for free
    }

    /// JWT may still report `free` while trial dates are active — roster cap must be the trial cap (6), not free (4).
    func testFreePlanWithActiveTrialInfoUsesTrialFamilyCap() {
        let trial = TrialInfo(
            startDate: Date().addingTimeInterval(-86_400),
            endDate: Date().addingTimeInterval(86_400 * 7),
            durationDays: 14
        )
        XCTAssertTrue(trial.isActive)
        let testStatus = SubscriptionStatus(
            level: .free,
            isActive: true,
            expiresAt: nil,
            trialInfo: trial,
            limits: SubscriptionLimits.freeLimits,
            components: [],
            lastUpdated: Date()
        )
        subscriptionManager.updateSubscriptionStatus(testStatus)
        XCTAssertEqual(subscriptionManager.currentFamilyLimit, 6)
        let (allowed, _, _) = subscriptionManager.canAddFamilyMember(currentCount: 5)
        XCTAssertTrue(allowed)
    }
    
    func testPublishedPropertiesUpdateOnSubscriptionChange() {
        let testStatus = SubscriptionStatus(
            level: .family,
            isActive: true,
            expiresAt: nil,
            trialInfo: nil,
            limits: SubscriptionLimits.familyLimits,
            components: [],
            lastUpdated: Date()
        )
        
        subscriptionManager.updateSubscriptionStatus(testStatus)
        
        XCTAssertEqual(subscriptionManager.currentFamilyLimit, 6)
        XCTAssertGreaterThanOrEqual(subscriptionManager.currentFamilyRemaining, 5)
    }

    func testCanAddFamilyMemberIgnoresStalePersistedUsedWhenCurrentCountIsLower() {
        let testStatus = SubscriptionStatus(
            level: .trial,
            isActive: true,
            expiresAt: nil,
            trialInfo: nil,
            limits: SubscriptionLimits.trialLimits,
            components: [],
            lastUpdated: Date()
        )
        subscriptionManager.updateSubscriptionStatus(testStatus)
        XCTAssertEqual(subscriptionManager.currentFamilyLimit, 6)

        UserDefaults.standard.set(6, forKey: "family_roster_used_last")
        UserDefaults.standard.set(FamilyQuotaSource.persistedCache.rawValue, forKey: "family_quota_source_last")
        UserDefaults.standard.synchronize()

        let (allowed, message, upgrade) = subscriptionManager.canAddFamilyMember(currentCount: 0)
        XCTAssertTrue(allowed, "Persisted stale used should not block add when current roster is empty")
        XCTAssertNil(message)
        XCTAssertFalse(upgrade)
    }

    func testClearLocalFamilyRosterCacheForManualResetKeepsAuthAndTrialDataIntact() {
        UserDefaults.standard.set("FAM_123", forKey: FamilyLocalStore.familyIdKey)
        UserDefaults.standard.set("MEM_123", forKey: FamilyLocalStore.yourMemberIdUserDefaultsKey)
        UserDefaults.standard.set(3, forKey: "family_limit")
        UserDefaults.standard.set(0, forKey: "family_remaining")
        UserDefaults.standard.set(3, forKey: "family_roster_used_last")
        UserDefaults.standard.set(FamilyQuotaSource.persistedCache.rawValue, forKey: "family_quota_source_last")
        UserDefaults.standard.set("FAM_123", forKey: "family_quota_family_id_last")
        UserDefaults.standard.set("token-placeholder", forKey: "auth_token")
        UserDefaults.standard.set("trial-placeholder", forKey: "trial_status")
        UserDefaults.standard.synchronize()

        FamilyLocalStore.clearLocalFamilyRosterCacheForManualReset()

        XCTAssertEqual(UserDefaults.standard.string(forKey: FamilyLocalStore.familyIdKey), "FAM_123")
        XCTAssertEqual(UserDefaults.standard.string(forKey: FamilyLocalStore.yourMemberIdUserDefaultsKey), "MEM_123")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "auth_token"), "token-placeholder")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "trial_status"), "trial-placeholder")
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "family_roster_used_last"), 0)
    }

    func testClearLocalFamilyContextForManualResetDoesNotTouchAuthAndTrialData() {
        UserDefaults.standard.set("FAM_999", forKey: FamilyLocalStore.familyIdKey)
        UserDefaults.standard.set("MEM_999", forKey: FamilyLocalStore.yourMemberIdUserDefaultsKey)
        UserDefaults.standard.set("parent", forKey: "current_user_role")
        UserDefaults.standard.set("jwt-keep", forKey: "auth_token")
        UserDefaults.standard.set("trial-keep", forKey: "trial_status")
        UserDefaults.standard.synchronize()

        FamilyLocalStore.clearLocalFamilyContextForManualReset()

        XCTAssertNil(UserDefaults.standard.string(forKey: FamilyLocalStore.familyIdKey))
        XCTAssertNil(UserDefaults.standard.string(forKey: FamilyLocalStore.yourMemberIdUserDefaultsKey))
        XCTAssertNil(UserDefaults.standard.string(forKey: "current_user_role"))
        XCTAssertEqual(UserDefaults.standard.string(forKey: "auth_token"), "jwt-keep")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "trial_status"), "trial-keep")
    }

    // MARK: - Hybrid-B lock (serverStats > DEBUG inflate; real trial may raise)

#if DEBUG
    func testServerStatsBlocksDebugQALocalTrialInflate() {
        UserDefaults.standard.set("FAM_HYBRID_B", forKey: FamilyLocalStore.familyIdKey)
        UserDefaults.standard.set(true, forKey: "debug_qa_local_trial_override_v1")
        UserDefaults.standard.synchronize()

        let stats = FamilyStatsResponse(
            totalMembers: 1,
            totalDevices: 0,
            totalThreats: 0,
            protectionLevel: 80,
            familyStatus: "protected",
            familyStatusMessage: nil,
            familyRosterUsed: 1,
            familyRosterMax: 1,
            ownerSubscriptionTier: "free"
        )
        subscriptionManager.applyFamilyRosterQuotaFromFamilyStats(stats)
        XCTAssertEqual(subscriptionManager.familyQuotaSnapshot.source, .serverStats)
        XCTAssertEqual(subscriptionManager.currentFamilyLimit, 1)

        let trial = TrialInfo(
            startDate: Date().addingTimeInterval(-86_400),
            endDate: Date().addingTimeInterval(86_400 * 7),
            durationDays: 14
        )
        let status = SubscriptionStatus(
            level: .free,
            isActive: true,
            expiresAt: nil,
            trialInfo: trial,
            limits: SubscriptionLimits.freeLimits,
            components: [],
            lastUpdated: Date()
        )
        subscriptionManager.updateSubscriptionStatus(status)

        XCTAssertEqual(subscriptionManager.currentFamilyLimit, 1, "Hybrid-B: DEBUG QA trial must not inflate server free=1 → 3")
        XCTAssertEqual(subscriptionManager.familyQuotaSnapshot.source, .serverStats)
        let (allowed, message, upgrade) = subscriptionManager.canAddFamilyMember(currentCount: 1)
        XCTAssertFalse(allowed)
        XCTAssertTrue(upgrade)
        XCTAssertNotNil(message)
        XCTAssertTrue(message!.contains("1/1"), "Limit message must show server capacity, got: \(message!)")
    }
#endif

    /// Stats with a tier resolve «Проверяем тариф…»; trial CTA only for free owner with trialAvailable.
    func testFamilyStatsTierResolvesPendingAndGatesTrialCTA() {
        UserDefaults.standard.set("FAM_TRIAL_GATE", forKey: FamilyLocalStore.familyIdKey)
        let stats = FamilyStatsResponse(
            totalMembers: 1,
            totalDevices: 0,
            totalThreats: 0,
            protectionLevel: 95,
            familyStatus: "protected",
            familyStatusMessage: nil,
            familyRosterUsed: 1,
            familyRosterMax: 3,
            ownerSubscriptionTier: "trial",
            trialAvailable: true
        )
        subscriptionManager.applyFamilyRosterQuotaFromFamilyStats(stats)
        XCTAssertTrue(subscriptionManager.hasResolvedSubscriptionFromServer)
        XCTAssertFalse(subscriptionManager.familyTrialAvailable, "Active trial tier must never show start-trial CTA")
    }

    func testFamilyStatsDecodesTrialAvailableOptional() throws {
        let base = #"{"totalMembers":1,"totalDevices":0,"totalThreats":0,"protectionLevel":95,"familyRosterUsed":1,"familyRosterMax":1,"ownerSubscriptionTier":"free""#
        let withFlag = try JSONDecoder().decode(FamilyStatsResponse.self, from: Data((base + #","trialAvailable":true}"#).utf8))
        let legacy = try JSONDecoder().decode(FamilyStatsResponse.self, from: Data((base + "}").utf8))
        XCTAssertEqual(withFlag.trialAvailable, true)
        XCTAssertNil(legacy.trialAvailable)
    }

    /// Real local trial + stale stats free=1 → keep server gate (no optimistic unlock → 409 1/1).
    func testRealTrialDoesNotInflateStaleServerFreeCap() {
        UserDefaults.standard.set("FAM_HYBRID_TRIAL", forKey: FamilyLocalStore.familyIdKey)
        UserDefaults.standard.removeObject(forKey: "debug_qa_local_trial_override_v1")
        UserDefaults.standard.synchronize()

        let trial = TrialInfo(
            startDate: Date().addingTimeInterval(-86_400),
            endDate: Date().addingTimeInterval(86_400 * 9),
            durationDays: 14
        )
        let status = SubscriptionStatus(
            level: .trial,
            isActive: true,
            expiresAt: nil,
            trialInfo: trial,
            limits: SubscriptionLimits.trialLimits,
            components: [],
            lastUpdated: Date()
        )
        subscriptionManager.updateSubscriptionStatus(status)

        let stats = FamilyStatsResponse(
            totalMembers: 1,
            totalDevices: 0,
            totalThreats: 0,
            protectionLevel: 80,
            familyStatus: "protected",
            familyStatusMessage: nil,
            familyRosterUsed: 1,
            familyRosterMax: 1,
            ownerSubscriptionTier: "free"
        )
        subscriptionManager.applyFamilyRosterQuotaFromFamilyStats(stats)

        XCTAssertEqual(subscriptionManager.currentFamilyLimit, 1, "Snapshot keeps serverStats max=1")
        let display = subscriptionManager.effectiveFamilyDisplay(localRosterCount: 1)
        XCTAssertEqual(display.slotsMax, 6, "Chip M follows trial tariff (6), not stale server 1")
        XCTAssertEqual(display.level, .trial)
        let (allowed, _, _) = subscriptionManager.canAddFamilyMember(currentCount: 1)
        XCTAssertFalse(allowed, "Add-gate still min(server=1, tariff=6) — must not unlock")
    }

    /// Free label must never show server leftover max=6 on the chip.
    func testFreeDisplayClampsStaleServerMaxSix() {
        UserDefaults.standard.set("FAM_FREE_DRIFT", forKey: FamilyLocalStore.familyIdKey)
        UserDefaults.standard.synchronize()
        let free = SubscriptionStatus(
            level: .free,
            isActive: true,
            expiresAt: nil,
            trialInfo: nil,
            limits: SubscriptionLimits.freeLimits,
            components: [],
            lastUpdated: Date()
        )
        subscriptionManager.updateSubscriptionStatus(free)
        let stats = FamilyStatsResponse(
            totalMembers: 2,
            totalDevices: 0,
            totalThreats: 0,
            protectionLevel: 80,
            familyStatus: "protected",
            familyStatusMessage: nil,
            familyRosterUsed: 2,
            familyRosterMax: 6,
            ownerSubscriptionTier: "free"
        )
        subscriptionManager.applyFamilyRosterQuotaFromFamilyStats(stats)
        let display = subscriptionManager.effectiveFamilyDisplay(localRosterCount: 2)
        XCTAssertEqual(display.level, .free)
        XCTAssertEqual(display.slotsMax, 4, "Free chip must be 4, not stale server 6")
        XCTAssertEqual(subscriptionManager.rosterSlotsLimitForAdd(), 4)
        XCTAssertFalse(subscriptionManager.canAddFamilyMember(currentCount: 4).0)
    }

    /// After server heal returns trial max=3, add is allowed at used=1.
    func testServerTrialStatsMaxThreeAllowsAdd() {
        UserDefaults.standard.set("FAM_HYBRID_TRIAL_OK", forKey: FamilyLocalStore.familyIdKey)
        UserDefaults.standard.removeObject(forKey: "debug_qa_local_trial_override_v1")
        UserDefaults.standard.synchronize()

        let trial = TrialInfo(
            startDate: Date().addingTimeInterval(-86_400),
            endDate: Date().addingTimeInterval(86_400 * 9),
            durationDays: 14
        )
        let status = SubscriptionStatus(
            level: .trial,
            isActive: true,
            expiresAt: nil,
            trialInfo: trial,
            limits: SubscriptionLimits.trialLimits,
            components: [],
            lastUpdated: Date()
        )
        subscriptionManager.updateSubscriptionStatus(status)

        let stats = FamilyStatsResponse(
            totalMembers: 1,
            totalDevices: 0,
            totalThreats: 0,
            protectionLevel: 80,
            familyStatus: "protected",
            familyStatusMessage: nil,
            familyRosterUsed: 1,
            familyRosterMax: 3,
            ownerSubscriptionTier: "trial"
        )
        subscriptionManager.applyFamilyRosterQuotaFromFamilyStats(stats)

        XCTAssertEqual(subscriptionManager.currentFamilyLimit, 3)
        let display = subscriptionManager.effectiveFamilyDisplay(localRosterCount: 1)
        XCTAssertEqual(display.slotsMax, 6, "Chip follows trial tariff=6")
        let (allowed, _, _) = subscriptionManager.canAddFamilyMember(currentCount: 1)
        XCTAssertTrue(allowed, "Add-gate min(server=3, tariff=6) allows add when only 1 used")
    }

    func testParseFamilyRosterFullCapacityFrom409Detail() {
        let parsed = APIService.parseFamilyRosterFullCapacity(from: "family_roster_full|3/3|trial")
        XCTAssertEqual(parsed?.used, 3)
        XCTAssertEqual(parsed?.max, 3)
        XCTAssertNil(APIService.parseFamilyRosterFullCapacity(from: "context mismatch"))
    }

    func testPaidUpgradeMayOverwriteServerStatsOptimistically() {
        UserDefaults.standard.set("FAM_HYBRID_PAID", forKey: FamilyLocalStore.familyIdKey)
        UserDefaults.standard.synchronize()

        let stats = FamilyStatsResponse(
            totalMembers: 1,
            totalDevices: 0,
            totalThreats: 0,
            protectionLevel: 80,
            familyStatus: "protected",
            familyStatusMessage: nil,
            familyRosterUsed: 1,
            familyRosterMax: 1,
            ownerSubscriptionTier: "free"
        )
        subscriptionManager.applyFamilyRosterQuotaFromFamilyStats(stats)
        XCTAssertEqual(subscriptionManager.currentFamilyLimit, 1)

        let paid = SubscriptionStatus(
            level: .family,
            isActive: true,
            expiresAt: nil,
            trialInfo: nil,
            limits: SubscriptionLimits.familyLimits,
            components: [],
            lastUpdated: Date()
        )
        subscriptionManager.updateSubscriptionStatus(paid)
        XCTAssertEqual(subscriptionManager.currentFamilyLimit, 6)
        let (allowed, _, _) = subscriptionManager.canAddFamilyMember(currentCount: 1)
        XCTAssertTrue(allowed)
    }

    func testRosterLimitMessageUsesUsedOverMax() {
        UserDefaults.standard.set("FAM_MSG", forKey: FamilyLocalStore.familyIdKey)
        let stats = FamilyStatsResponse(
            totalMembers: 1,
            totalDevices: 0,
            totalThreats: 0,
            protectionLevel: 80,
            familyStatus: "protected",
            familyStatusMessage: nil,
            familyRosterUsed: 1,
            familyRosterMax: 1,
            ownerSubscriptionTier: "free"
        )
        subscriptionManager.applyFamilyRosterQuotaFromFamilyStats(stats)
        // Free tariff clamp: add-gate limit = min(server 1, free 4) = 1 → message 1/1
        let msg = subscriptionManager.familyRosterLimitReachedUserMessage()
        XCTAssertTrue(msg.contains("1/1"), msg)
        XCTAssertEqual(subscriptionManager.effectiveFamilyDisplay(localRosterCount: 1).slotsMax, 4)
    }

#if DEBUG
    func testDebugQALocalTrialOverrideDoesNotInflateTariffFallbackCap() {
        UserDefaults.standard.set(true, forKey: "debug_qa_local_trial_override_v1")
        let trial = TrialInfo(
            startDate: Date(),
            endDate: Date().addingTimeInterval(86_400 * 14),
            durationDays: 14
        )
        let status = SubscriptionStatus(
            level: .free,
            isActive: true,
            expiresAt: nil,
            trialInfo: trial,
            limits: SubscriptionLimits.freeLimits,
            components: [],
            lastUpdated: Date()
        )
        subscriptionManager.updateSubscriptionStatus(status)
        XCTAssertEqual(
            subscriptionManager.currentFamilyLimit,
            TariffEntitlements.familyMemberLimit(.free),
            "DEBUG QA trial paints UI only; tariffFallback cap stays the free cap"
        )
        XCTAssertTrue(subscriptionManager.showsDebugQALocalTrialBanner)
    }
#endif
}
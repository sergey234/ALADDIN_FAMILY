import SwiftUI

/// 🔔 Notifications Screen - НОВАЯ ВЕРСИЯ БЕЗ ОШИБОК
/// Экран уведомлений - список всех уведомлений
/// Источник дизайна: /mobile/wireframes/08_notifications_screen.html
struct NotificationsScreen: View {
    // MARK: - State
    
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var navigationManager: NavigationManager
    @EnvironmentObject private var localizationManager: LocalizationManager
    @StateObject private var viewModel = NotificationsViewModel()
    @StateObject private var notificationManager = NotificationManager.shared
    @State private var selectedFilter: NotificationFilter = .all
    @State private var expandedFilter: NotificationFilter? = nil
    /// P1.4 S17 Life360-parity chrome: Советы / Предложения / Уведомления / Все
    @State private var inboxChrome: InboxChromeFilter = .all
    /// QA-03 A: tap → full text sheet.
    @State private var detailNotification: NotificationsViewModel.AppNotification?
    /// Phase A: swipe → pause place / driving banners.
    @State private var muteSheetPayload: PlaceMuteSheetPayload?
    /// When presented as map envelope sheet — close sheet (stay on map). Nil = root stack goBack.
    var onClose: (() -> Void)? = nil

    private struct PlaceMuteSheetPayload: Identifiable {
        let id = UUID()
        let scope: PlaceNotifyMuteScope
        let placeId: String?
        let placeName: String?
    }

    private enum InboxChromeFilter: String, CaseIterable, Identifiable {
        case all, notifications, offers
        var id: String { rawValue }
        var titleKey: String {
            switch self {
            case .offers: return "inbox_filter_offers"
            case .notifications: return "inbox_filter_notifications"
            case .all: return "inbox_filter_all"
            }
        }
        var mappedFilter: NotificationFilter {
            switch self {
            case .offers: return .success
            case .notifications: return .unread
            case .all: return .all
            }
        }
    }
    
    // MARK: - Body
    
    var body: some View {
        ZStack {
            // Фон — Storm Mesh neutral light (Batch 4)
            StormMeshBackground(variant: .neutral)
                .accessibilityElement()
                .accessibilityLabel(localizationManager.localized("notifications_background"))
            
            VStack(spacing: 0) {
                // Навигационная панель
                navigationHeader
                
                // Основной контент
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 16) {
                        // Статистика уведомлений
                        notificationStats

                        inboxChromeChips
                        
                        // Фильтры
                        notificationFilters
                        
                        // Список уведомлений
                        notificationList

#if DEBUG
                        pipelineHealthSection
#endif
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 32)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(localizationManager.localized("notifications_list"))
            }
        }
        .navigationBarHidden(true)
        .id("notifications_lang_\(localizationManager.currentLanguage.rawValue)")
        .sheet(item: $detailNotification) { item in
            NavigationView {
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        Text(item.localizedTitle(localizationManager))
                            .font(AladdinFamilyType.title3())
                            .foregroundColor(.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(NotificationsViewModel.relativeTime(for: item.timestamp))
                            .font(.caption)
                            .foregroundColor(.textSecondary)
                        Text(item.localizedMessage(localizationManager))
                            .font(.body)
                            .foregroundColor(.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(Spacing.l)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(StormMeshBackground(variant: .neutral).ignoresSafeArea())
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button(localizationManager.localized("common_done")) {
                            HapticFeedback.selection()
                            detailNotification = nil
                        }
                    }
                }
            }
        }
        .sheet(item: $muteSheetPayload) { payload in
            PlaceNotifyMuteSheet(
                initialScope: payload.scope,
                placeId: payload.placeId,
                placeName: payload.placeName
            )
            .environmentObject(localizationManager)
        }
        .task {
            // Подключаем callback для push-уведомлений
            notificationManager.onNotificationReceived = { notification in
                Task { @MainActor in
                    await viewModel.addNotificationFromPush(notification)
                }
            }
            
            // Загружаем уведомления при открытии экрана
            await viewModel.loadNotifications()
            notificationManager.refreshRuntimeDiagnostics()
        }
    }
    
    // MARK: - Navigation Header
    
    private var navigationHeader: some View {
        ALADDINNavigationBar(
            title: localizationManager.localized("notifications_title"),
            subtitle: localizationManager.localized("notifications_unread_count", viewModel.unreadCount),
            showBackButton: true,
            showProfileButton: false,
            showListButton: false,
            rightButtons: [
                .init(icon: "trash", accessibilityLabel: localizationManager.localized("notifications_clear_all")) {
                    viewModel.clearAll()
                }
            ],
            onBack: {
                if let onClose {
                    onClose()
                } else {
                    navigationManager.goBackToPreviousScreen(reason: "Notifications.onBack")
                }
            }
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(localizationManager.localized("notifications_nav_panel"))
    }
    
    // MARK: - Notification Stats
    
    private var notificationStats: some View {
        VStack(spacing: 12) {
            Text(localizationManager.localized("notifications_statistics"))
                .font(.title2)
                .foregroundColor(.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)

            Text(localizationManager.localized("notifications_statistics_online_hint"))
                .font(.caption)
                .foregroundColor(.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let syncAt = viewModel.lastSuccessfulSyncAt {
                Text(localizationManager.localized(
                    "notifications_feed_last_refresh_caption",
                    NotificationsViewModel.relativeTime(for: syncAt)
                ))
                .font(.caption2)
                .foregroundColor(.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            
            HStack(spacing: 12) {
                statCard(
                    icon: "bell.fill",
                    title: localizationManager.localized("notifications_total"),
                    value: "\(viewModel.notifications.count)",
                    color: .blue
                )
                
                statCard(
                    icon: "bell.badge.fill",
                    title: localizationManager.localized("notifications_unread"),
                    value: "\(viewModel.unreadCount)",
                    color: .orange
                )
                
                statCard(
                    icon: "shield.fill",
                    title: localizationManager.localized("notifications_stat_threat_typed"),
                    value: "\(threatCount)",
                    color: .red
                )
            }
        }
        .padding(16)
        .stormGlassCard(cornerRadius: CornerRadius.large)
    }
    
    private var inboxChromeChips: some View {
        let items = Array(InboxChromeFilter.allCases)
        return HStack(spacing: 8) {
            ForEach(items) { item in
                inboxChromeChip(item)
            }
        }
        .accessibilityIdentifier("notifications_inbox_chrome")
    }

    private func inboxChromeChip(_ chrome: InboxChromeFilter) -> some View {
        let selected = inboxChrome == chrome
        return Button {
            HapticFeedback.selection()
            inboxChrome = chrome
            selectedFilter = chrome.mappedFilter
            expandedFilter = chrome.mappedFilter
        } label: {
            Text(localizationManager.localized(chrome.titleKey))
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundColor(selected ? Color.backgroundDark : Color.textPrimary)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 44)
                .padding(.horizontal, 8)
                .background(
                    Capsule()
                        .fill(selected ? Color.secondaryGold : Color.backgroundMedium.opacity(0.55))
                )
                .overlay(
                    Capsule()
                        .stroke(Color.secondaryGold, lineWidth: selected ? 0 : 1.5)
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - Notification Filters
    
    private var notificationFilters: some View {
        VStack(spacing: 12) {
            Text(localizationManager.localized("notifications_filters"))
                .font(.title2)
                .foregroundColor(.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            
            VStack(spacing: 8) {
                ForEach(NotificationFilter.allCases, id: \.self) { filter in
                    notificationFilterCard(filter: filter)
                }
            }
        }
        .padding(16)
        .stormGlassCard(cornerRadius: CornerRadius.large)
    }
    
    // MARK: - Notification Filter Card (Accordion)
    
    private func notificationFilterCard(filter: NotificationFilter) -> some View {
        VStack(spacing: 0) {
            Button(action: {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                    if expandedFilter == filter {
                        expandedFilter = nil
                    } else {
                        expandedFilter = filter
                        selectedFilter = filter
                    }
                }
                HapticFeedback.selection()
            }) {
                HStack(spacing: 12) {
                    Text(filter.emoji)
                        .font(.system(size: 28))
                    
                    VStack(alignment: .leading, spacing: 4) {
                        Text(filter.localizedTitle(localizationManager))
                            .font(.bodyBold)
                            .foregroundColor(.textPrimary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                        
                        Text(filter.localizedSubtitle(localizationManager))
                            .font(.caption)
                            .foregroundColor(.textSecondary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                    }
                    
                    Spacer()
                    
                    // Счетчик
                    Text("\(filterCount(for: filter))")
                        .font(.bodyBold)
                        .foregroundColor(filter.color)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(filter.color.opacity(0.2))
                        )
                    
                    Image(systemName: expandedFilter == filter ? "chevron.up" : "chevron.down")
                        .foregroundColor(.secondaryGold)
                        .font(.headline)
                        .frame(width: 24)
                }
                .padding(Spacing.m)
            }
            
            // Краткий список уведомлений при раскрытии
            if expandedFilter == filter {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Divider()
                        .background(Color.textTertiary)
                    
                    let previewNotifications = viewModel.getPreviewNotifications(for: filter)
                    
                    if previewNotifications.isEmpty {
                        Text(localizationManager.localized("notifications_no_notifications"))
                            .font(.body)
                            .foregroundColor(.textSecondary)
                            .padding(.horizontal, Spacing.m)
                            .padding(.bottom, Spacing.s)
                    } else {
                        ForEach(Array(previewNotifications.prefix(3)), id: \.id) { appNotification in
                            Button(action: {
                                HapticFeedback.selection()
                                viewModel.markAsRead(appNotification)
                                detailNotification = appNotification
                            }) {
                                HStack(spacing: 8) {
                                    Text(appNotification.icon)
                                        .font(.system(size: 20))
                                    
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(appNotification.localizedTitle(localizationManager))
                                            .font(.body)
                                            .foregroundColor(.textPrimary)
                                            .lineLimit(2)
                                            .fixedSize(horizontal: false, vertical: true)
                                        
                                        Text(appNotification.localizedMessage(localizationManager))
                                            .font(.caption)
                                            .foregroundColor(.textSecondary)
                                            .lineLimit(2)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    
                                    Spacer()
                                    
                                    Text(NotificationsViewModel.relativeTime(for: appNotification.timestamp))
                                        .font(.caption2)
                                        .foregroundColor(.textTertiary)
                                    
                                    if !appNotification.isRead {
                                        Circle()
                                            .fill(filter.color)
                                            .frame(width: 6, height: 6)
                                    }
                                }
                                .padding(.horizontal, Spacing.m)
                                .padding(.vertical, Spacing.s)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(Color.backgroundMedium.opacity(0.3))
                                )
                            }
                            .buttonStyle(PlainButtonStyle())
                        }
                        
                        if filterCount(for: filter) > 3 {
                            Button(action: {
                                HapticFeedback.selection()
                                // Уже фильтруем - список внизу обновится автоматически
                            }) {
                                HStack {
                                    Text(localizationManager.localized("notifications_show_all", filterCount(for: filter)))
                                        .font(.caption)
                                        .foregroundColor(.secondaryGold)
                                    
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundColor(.secondaryGold)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, Spacing.s)
                            }
                            .buttonStyle(PlainButtonStyle())
                        }
                    }
                }
                .padding(.horizontal, Spacing.m)
                .padding(.bottom, Spacing.m)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .stormGlassCard(cornerRadius: CornerRadius.large)
        .overlay(
            RoundedRectangle(cornerRadius: CornerRadius.large)
                .stroke(expandedFilter == filter ? filter.color.opacity(0.5) : Color.secondaryGold.opacity(0.3), lineWidth: expandedFilter == filter ? 2 : 1)
        )
    }
    
    // MARK: - Notification List
    
    private var notificationList: some View {
        VStack(spacing: 12) {
            HStack {
                Text(localizationManager.localized("notifications_notifications_title"))
                    .font(.title2)
                    .foregroundColor(.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                
                Spacer()
                
                Text(localizationManager.localized("notifications_count_from", viewModel.filteredNotifications(for: selectedFilter).count, viewModel.notifications.count))
                    .font(.caption)
                    .foregroundColor(.textSecondary)
            }
            
            if let lastSync = viewModel.lastSuccessfulSyncAt {
                Text(String(format: localizationManager.localized("notifications_last_sync_fmt"), NotificationsViewModel.relativeTime(for: lastSync)))
                    .font(.caption2)
                    .foregroundColor(.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            
            if viewModel.isLoading {
                ProgressView(localizationManager.localized("notifications_loading"))
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            } else if viewModel.errorMessage != nil {
                VStack(alignment: .leading, spacing: 8) {
                    Text(localizationManager.localized("notifications_load_failed"))
                        .font(.bodyBold)
                        .foregroundColor(.dangerRed)
                    Text(localizationManager.localized("notifications_load_failed_human"))
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.9))
                    Button(localizationManager.localized("notifications_retry")) {
                        HapticFeedback.impact(.light)
                        Task { await viewModel.loadNotifications() }
                    }
                    .font(.caption)
                    .foregroundColor(.secondaryGold)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.warningOrange.opacity(0.15))
                )
            } else if viewModel.filteredNotifications(for: selectedFilter).isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "tray.fill")
                        .font(.system(size: 72, weight: .light))
                        .foregroundColor(.secondaryGold)
                        .frame(width: 88, height: 88)
                        .accessibilityHidden(true)
                    Text(localizationManager.localized("inbox_empty_title"))
                        .font(.bodyBold)
                        .foregroundColor(.textPrimary)
                    Text(
                        selectedFilter == .all
                        ? localizationManager.localized("inbox_empty_body")
                        : localizationManager.localized("notifications_empty_filter_body")
                    )
                    .font(.caption)
                    .foregroundColor(.textSecondary)
                    .multilineTextAlignment(.center)
                }
                .padding(16)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color.backgroundMedium.opacity(0.4))
                )
                .accessibilityIdentifier("notifications_inbox_empty")
            }
            
            // List (not LazyVStack) so swipeActions work for place/trip mute.
            List {
                ForEach(viewModel.filteredNotifications(for: selectedFilter)) { appNotification in
                    NotificationCard(
                        notification: appNotification.toNotification(localizationManager: localizationManager),
                        onTap: {
                            viewModel.markAsRead(appNotification)
                            detailNotification = appNotification
                            handleNotificationTap(appNotification)
                        }
                    )
                    .environmentObject(localizationManager)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if let payload = mutePayload(for: appNotification) {
                            Button {
                                HapticFeedback.selection()
                                muteSheetPayload = payload
                            } label: {
                                Label(
                                    localizationManager.localized("place_mute_swipe"),
                                    systemImage: "bell.slash.fill"
                                )
                            }
                            .tint(Color.secondaryGold)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollDisabled(true)
            .frame(minHeight: CGFloat(max(viewModel.filteredNotifications(for: selectedFilter).count, 1)) * 96)
            .background(Color.clear)
        }
        .padding(16)
        .stormGlassCard(cornerRadius: CornerRadius.large)
    }
    
    // MARK: - Helper Views
    
    private func statCard(icon: String, title: String, value: String, color: Color) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 24))
                .foregroundColor(color)
            
            Text(value)
                .font(.title)
                .foregroundColor(.textPrimary)
            
            Text(title)
                .font(.caption)
                .foregroundColor(.textSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(color.opacity(0.18))
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(value)")
    }
    
    // MARK: - Computed Properties
    
    private var threatCount: Int {
        viewModel.notifications.filter { $0.kind == .threat }.count
    }
    
    private func filterCount(for filter: NotificationFilter) -> Int {
        viewModel.filterCount(for: filter)
    }

#if DEBUG
    private var pipelineHealthSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Notifications Pipeline Health")
                .font(.title3)
                .foregroundColor(.primary)

            healthRow("Delegate owner", notificationManager.delegateOwnerLabel)
            healthRow("iOS authorized", notificationManager.isAuthorized ? "yes" : "no")
            healthRow("Pending local requests", "\(notificationManager.pendingRequestsCount)")
            healthRow("Delivered notifications", "\(notificationManager.deliveredNotificationsCount)")
            healthRow("Fetched notifications", "\(viewModel.notifications.count)")
            healthRow("Unread count", "\(viewModel.unreadCount)")
            healthRow("Last sync", viewModel.lastSuccessfulSyncAt.map { NotificationsViewModel.relativeTime(for: $0) } ?? "never")
            healthRow("Last error", viewModel.errorMessage ?? "none")

            Button("Refresh health snapshot") {
                HapticFeedback.selection()
                notificationManager.refreshRuntimeDiagnostics()
            }
            .font(.caption)
            .foregroundColor(.secondaryGold)
        }
        .padding(16)
        .stormGlassCard(cornerRadius: CornerRadius.large)
    }

    private func healthRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .font(.caption)
                .foregroundColor(.textSecondary)
            Spacer()
            Text(value)
                .font(.caption)
                .foregroundColor(.textPrimary)
        }
    }
#endif
    
    // MARK: - Place / trip mute (Phase A)

    private func mutePayload(for notification: NotificationsViewModel.AppNotification) -> PlaceMuteSheetPayload? {
        let type = notification.rawType.lowercased()
        if type == "family_trip_ended" {
            return PlaceMuteSheetPayload(scope: .driving, placeId: nil, placeName: nil)
        }
        guard type.hasPrefix("geofence_") else { return nil }
        let regionId = notification.metadata["region_id"]
            ?? PlaceNotifyMuteStore.parseRegionId(fromEventId: notification.metadata["event_id"])
            ?? PlaceNotifyMuteStore.parseRegionId(fromEventId: notification.correlationId)
        let placeName = notification.metadata["place_name"]
        if let regionId, !regionId.isEmpty {
            return PlaceMuteSheetPayload(scope: .onePlace, placeId: regionId, placeName: placeName)
        }
        return PlaceMuteSheetPayload(scope: .allPlaces, placeId: nil, placeName: placeName)
    }

    // MARK: - Notification Navigation
    
    /**
     * Обработка нажатия на уведомление - навигация к соответствующему экрану
     */
    private func handleNotificationTap(_ notification: NotificationsViewModel.AppNotification) {
        HapticFeedback.selection()

        // R10 / S52 — family pushes from inbox → map/family, not SimpleHome.
        var userInfo: [AnyHashable: Any] = ["type": notification.rawType]
        for (key, value) in notification.metadata {
            userInfo[key] = value
        }
        if let actionURL = notification.actionURL, !actionURL.isEmpty {
            userInfo["deepLink"] = actionURL
        }
        if FamilyPushDeepLink.enqueueFromUserInfo(userInfo) {
            navigationManager.navigateTo(.family)
            return
        }
        
        switch notification.kind {
        case .threat:
            navigationManager.navigateTo(.threatProtection)
            
        case .success:
            let titleLower = notification.title.lowercased()
            let messageLower = notification.message.lowercased()
            if titleLower.contains("protection") || titleLower.contains("защита") ||
               messageLower.contains("protection") || messageLower.contains("защита") {
                navigationManager.navigateTo(.networkProtection)
            }
            
        case .warning:
            navigationManager.navigateTo(.analytics)
            
        case .info:
            break
            
        case .bypassAttempt:
            navigationManager.navigateTo(.parentalControl)
        }
    }
}

// MARK: - Notification Card

struct NotificationCard: View {
    let notification: NotificationItem
    let onTap: () -> Void
    @EnvironmentObject private var localizationManager: LocalizationManager
    
    var body: some View {
        Button(action: {
            HapticFeedback.selection()
            onTap()
        }) {
            HStack(spacing: 12) {
                // Иконка уведомления
                Text(notification.icon)
                    .font(.system(size: 24))
                    .frame(width: 40, height: 40)
                    .background(
                        Circle()
                            .fill(notification.type.color.opacity(0.1))
                    )
                    .accessibilityLabel(localizationManager.localized("notifications_notification_type", notification.type.localizedName()))
                
                // Содержимое уведомления
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(notification.title)
                            .font(.body.weight(.bold))
                            .foregroundColor(.white)
                            .multilineTextAlignment(.leading)
                        
                        if !notification.isRead {
                            Circle()
                                .fill(Color.blue)
                                .frame(width: 8, height: 8)
                                .accessibilityLabel(localizationManager.localized("notifications_unread_badge"))
                        }
                        
                        Spacer()
                    }
                    
                    Text(notification.message)
                        .font(.body)
                        .foregroundColor(.white.opacity(0.9))
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                    
                    // ProdQA S13: hide technical correlation IDs from family UI (long-press copy later if needed).
                    
                    Text(notification.time)
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.7))
                }
                
                Spacer()
                
                // Стрелка
                Image(systemName: "chevron.right")
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(notification.isRead ? Color.gray.opacity(0.3).opacity(0.3) : Color.blue.opacity(0.05))
            )
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(localizationManager.localized("notifications_notification_full", notification.title, notification.message, notification.time))
        .accessibilityAddTraits(notification.isRead ? [] : .isSelected)
    }
}

// MARK: - Notification Models
// Notification и NotificationType теперь находятся в Core/Models/NotificationModels.swift

// MARK: - Preview

struct NotificationsScreen_Previews: PreviewProvider {
    static var previews: some View {
        NotificationsScreen()
    }
}

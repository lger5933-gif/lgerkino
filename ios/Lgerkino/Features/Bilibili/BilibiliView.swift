import SwiftUI

/// Pure ad-free native Bilibili cinema hub — zero splash ads, zero commercial feed clutter.
/// Features Wbi recommendations, video-only dynamics, followed/popular bangumi, favorites,
/// watch later, cloud history, dedicated search, QR/Cookie Keychain auth & Angel Live cookie sharing.
struct BilibiliView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var activeFeed: BiliFeedTab = .recommend
    @State private var showingAuthSheet = false
    @State private var showingSearchSheet = false
    @State private var selectedDetailTarget: BiliDetailTarget?
    @Namespace private var feedNamespace

    // Feed State
    @State private var recommendItems: [BiliVideoCard] = []
    @State private var recommendPage: Int = 1

    @State private var dynamicItems: [BiliVideoCard] = []
    @State private var dynamicOffset: String?
    @State private var dynamicHasMore: Bool = false

    @State private var followedBangumi: [BiliBangumiCard] = []
    @State private var popularBangumi: [BiliBangumiCard] = []
    @State private var bangumiPage: Int = 1

    @State private var favoriteFolders: [BiliFavoriteFolder] = []
    @State private var selectedFolderId: Int64?
    @State private var favoriteItems: [BiliVideoCard] = []
    @State private var favoritePage: Int = 1
    @State private var favoriteHasMore: Bool = false

    @State private var watchLaterItems: [BiliVideoCard] = []

    @State private var historyItems: [BiliVideoCard] = []
    @State private var historyMax: Int64 = 0
    @State private var historyViewAt: Int64 = 0
    @State private var historyHasMore: Bool = false

    @State private var isLoading: Bool = false
    @State private var isLoadingMore: Bool = false
    @State private var errorMessage: String?
    @State private var didInitialBootstrap: Bool = false
    @State private var viewportWidth: CGFloat = 393

    private var bili: BilibiliClient { container.bilibiliClient }

    private var videoGridColumns: [GridItem] {
        let hPad = KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular)
        let count = KinoLayoutMetrics.wideCardColumnCount(forWidth: max(280, viewportWidth - hPad * 2))
        return KinoLayoutMetrics.gridColumns(count: count, spacing: 12)
    }

    private var bangumiGridColumns: [GridItem] {
        let hPad = KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular)
        let count = KinoLayoutMetrics.posterColumnCount(forWidth: max(280, viewportWidth - hPad * 2))
        return KinoLayoutMetrics.gridColumns(count: count, spacing: 12)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: KinoTheme.Spacing.lg) {
                topBar
                feedFilterBar

                if !bili.isAuthenticated {
                    guestHandshakeBanner
                }

                activeFeedContent
            }
            .padding(.horizontal, KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular))
            .padding(.top, 12)
            .padding(.bottom, horizontalSizeClass == .regular ? 36 : KinoTheme.Spacing.floatingDockClearance)
        }
        .readViewportWidth($viewportWidth)
        .refreshable {
            await loadFeed(activeFeed, reset: true)
        }
        .background(ObsidianBackdrop(accentIntensity: 0.7))
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: Binding(
            get: { selectedDetailTarget != nil },
            set: { if !$0 { selectedDetailTarget = nil } }
        )) {
            if let target = selectedDetailTarget {
                BilibiliDetailView(target: target)
            }
        }
        .sheet(isPresented: $showingAuthSheet, onDismiss: {
            Task {
                await loadFeed(activeFeed, reset: true)
            }
        }) {
            BilibiliAuthSheet()
        }
        .sheet(isPresented: $showingSearchSheet) {
            BilibiliSearchSheet { target in
                selectedDetailTarget = target
            }
        }
        .task {
            guard !didInitialBootstrap else { return }
            didInitialBootstrap = true
            _ = try? await bili.refreshAccountAndWbiKeys()
            await loadFeed(activeFeed, reset: true)
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("Bilibili")
                        .font(KinoTheme.Typography.pageTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    KinoTelemetryBadge("纯净版", tone: .amber)
                }
                Text("无广告 · Wbi 4K HDR DASH · Protobuf 弹幕")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
            }

            Spacer(minLength: 6)

            // Dedicated Bilibili Search Button
            Button {
                KinoHaptics.shared.tap()
                showingSearchSheet = true
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .frame(width: 36, height: 36)
                    .kinoGlassCard(cornerRadius: 18, tintOpacity: 0.72)
            }
            .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))

            // Account Avatar / QR Login Pill
            Button {
                KinoHaptics.shared.tap()
                showingAuthSheet = true
            } label: {
                HStack(spacing: 7) {
                    if let prof = bili.profile, bili.isAuthenticated {
                        KinoPosterImage(urlString: prof.face, cornerRadius: 11, placeholderIcon: "person.crop.circle")
                            .frame(width: 22, height: 22)
                            .clipShape(Circle())
                        Text(prof.uname)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                            .lineLimit(1)
                            .frame(maxWidth: 86)
                    } else {
                        Image(systemName: "qrcode")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(KinoTheme.Palette.amber)
                        Text("扫码登录")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                    }
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .kinoGlassCard(
                    cornerRadius: KinoTheme.Radius.pill,
                    tintOpacity: 0.74,
                    highlighted: bili.isAuthenticated
                )
            }
            .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
        }
    }

    // MARK: - Feed Filter Pills

    private var feedFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(BiliFeedTab.allCases) { feed in
                    KinoFilterPill(
                        title: feed.rawValue,
                        isSelected: activeFeed == feed,
                        namespace: feedNamespace,
                        matchID: "biliFeed"
                    ) {
                        withAnimation(KinoTheme.Motion.pillGlide) {
                            activeFeed = feed
                        }
                        Task { await loadFeedIfNeeded(feed) }
                    }
                }
            }
        }
    }

    // MARK: - Guest Handshake Banner

    private var guestHandshakeBanner: some View {
        KinoAmbientGlowCard(accent: KinoTheme.Palette.amber) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        KinoTelemetryBadge("KEYCHAIN 互通", tone: .amber, showDot: true)
                        KinoTelemetryBadge("解锁 4K/HDR & B站直播", tone: .neutral)
                    }
                    Text("扫码登录解锁 4K 影音与原画直播")
                        .font(KinoTheme.Typography.cardTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Text("凭证仅存本机 Keychain，自动同步至 Angel Live 哔哩哔哩插件。")
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                Spacer(minLength: 4)
                KinoAmberButton("登录", icon: "qrcode.viewfinder") {
                    showingAuthSheet = true
                }
            }
            .padding(14)
        }
    }

    // MARK: - Active Feed Renderer

    @ViewBuilder
    private var activeFeedContent: some View {
        if activeFeed.requiresLogin && !bili.isAuthenticated {
            loginRequiredCard(for: activeFeed)
        } else if isLoading && isCurrentFeedEmpty {
            HStack(spacing: 10) {
                ProgressView().tint(KinoTheme.Palette.amber)
                Text("正在加载 \(activeFeed.rawValue)…")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 52)
        } else if let errorMessage, isCurrentFeedEmpty {
            VStack(spacing: 12) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 24))
                    .foregroundStyle(KinoTheme.Palette.amber)
                Text(errorMessage)
                    .font(KinoTheme.Typography.body)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .multilineTextAlignment(.center)
                KinoGlassButton("重试", icon: "arrow.clockwise") {
                    Task { await loadFeed(activeFeed, reset: true) }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(24)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.72)
        } else {
            switch activeFeed {
            case .recommend:
                videoGridSection(
                    title: "首页推荐",
                    badge: "\(recommendItems.count) 条纯净视频",
                    items: recommendItems,
                    canLoadMore: !recommendItems.isEmpty
                )
            case .dynamics:
                videoGridSection(
                    title: "关注动态 · 仅视频",
                    badge: "\(dynamicItems.count) 条",
                    items: dynamicItems,
                    canLoadMore: dynamicHasMore
                )
            case .bangumi:
                bangumiSection
            case .favorites:
                favoritesSection
            case .watchLater:
                videoGridSection(
                    title: "稍后再看",
                    badge: "\(watchLaterItems.count) 条",
                    items: watchLaterItems,
                    canLoadMore: false
                )
            case .history:
                videoGridSection(
                    title: "B 站云端历史",
                    badge: "\(historyItems.count) 条",
                    items: historyItems,
                    canLoadMore: historyHasMore
                )
            }
        }
    }

    private func loginRequiredCard(for feed: BiliFeedTab) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "person.badge.key.fill")
                .font(.system(size: 28))
                .foregroundStyle(KinoTheme.Palette.amber)
            Text("登录 Bilibili 查看「\(feed.rawValue)」")
                .font(KinoTheme.Typography.sectionTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
            Text("支持 iPad 直接扫码、单机 iPhone 保存二维码识别，或手动粘贴 Cookie 导入。")
                .font(KinoTheme.Typography.body)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .multilineTextAlignment(.center)
            KinoAmberButton("立即扫码 / Cookie 登录", icon: "qrcode") {
                showingAuthSheet = true
            }
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.72)
    }

    private func videoGridSection(
        title: String,
        badge: String,
        items: [BiliVideoCard],
        canLoadMore: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            KinoSectionHeader(title, badge: badge)

            if items.isEmpty {
                Text("暂无内容，下拉可刷新")
                    .font(KinoTheme.Typography.body)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 36)
            } else {
                LazyVGrid(columns: videoGridColumns, spacing: 14) {
                    ForEach(items) { card in
                        Button {
                            KinoHaptics.shared.tap()
                            openCard(card)
                        } label: {
                            BilibiliVideoGridCard(card: card)
                        }
                        .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                    }
                }

                if canLoadMore {
                    HStack {
                        Spacer()
                        KinoGlassButton(isLoadingMore ? "加载中…" : "加载更多", icon: "arrow.down.circle") {
                            guard !isLoadingMore else { return }
                            Task { await loadFeed(activeFeed, reset: false) }
                        }
                        Spacer()
                    }
                    .padding(.top, 8)
                }
            }
        }
    }

    private var bangumiSection: some View {
        VStack(alignment: .leading, spacing: KinoTheme.Spacing.lg) {
            if !followedBangumi.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    KinoSectionHeader("我的追番", badge: "\(followedBangumi.count) 部")
                    LazyVGrid(columns: bangumiGridColumns, spacing: 12) {
                        ForEach(followedBangumi) { item in
                            Button {
                                KinoHaptics.shared.tap()
                                selectedDetailTarget = .bangumi(seasonId: item.seasonId, epId: item.epId, title: item.title, cover: item.cover)
                            } label: {
                                BilibiliBangumiGridCard(card: item)
                            }
                            .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                KinoSectionHeader("热门番剧", badge: "\(popularBangumi.count) 部")
                LazyVGrid(columns: bangumiGridColumns, spacing: 12) {
                    ForEach(popularBangumi) { item in
                        Button {
                            KinoHaptics.shared.tap()
                            selectedDetailTarget = .bangumi(seasonId: item.seasonId, epId: item.epId, title: item.title, cover: item.cover)
                        } label: {
                            BilibiliBangumiGridCard(card: item)
                        }
                        .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                    }
                }

                if !popularBangumi.isEmpty {
                    HStack {
                        Spacer()
                        KinoGlassButton(isLoadingMore ? "加载中…" : "加载更多番剧", icon: "arrow.down.circle") {
                            guard !isLoadingMore else { return }
                            Task { await loadFeed(.bangumi, reset: false) }
                        }
                        Spacer()
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !favoriteFolders.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(favoriteFolders) { folder in
                            let selected = folder.id == selectedFolderId
                            Button {
                                KinoHaptics.shared.selection()
                                selectedFolderId = folder.id
                                Task { await loadFavoriteFolder(folder.id, reset: true) }
                            } label: {
                                HStack(spacing: 5) {
                                    Text(folder.title)
                                        .font(KinoTheme.Typography.metaMedium)
                                    Text("\(folder.mediaCount)")
                                        .font(KinoTheme.Typography.telemetry)
                                        .opacity(0.75)
                                }
                                .foregroundStyle(selected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.72, highlighted: selected)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            videoGridSection(
                title: favoriteFolders.first(where: { $0.id == selectedFolderId })?.title ?? "我的收藏夹",
                badge: "\(favoriteItems.count) 条",
                items: favoriteItems,
                canLoadMore: favoriteHasMore
            )
        }
    }

    // MARK: - Helpers & Loading Logic

    private var isCurrentFeedEmpty: Bool {
        switch activeFeed {
        case .recommend: return recommendItems.isEmpty
        case .dynamics: return dynamicItems.isEmpty
        case .bangumi: return followedBangumi.isEmpty && popularBangumi.isEmpty
        case .favorites: return favoriteItems.isEmpty
        case .watchLater: return watchLaterItems.isEmpty
        case .history: return historyItems.isEmpty
        }
    }

    private func openCard(_ card: BiliVideoCard) {
        if card.isBangumi {
            selectedDetailTarget = .bangumi(seasonId: card.seasonId, epId: card.epId, title: card.title, cover: card.cover)
        } else {
            selectedDetailTarget = .video(bvid: card.bvid, initialCard: card)
        }
    }

    private func loadFeedIfNeeded(_ feed: BiliFeedTab) async {
        let shouldLoad: Bool
        switch feed {
        case .recommend: shouldLoad = recommendItems.isEmpty
        case .dynamics: shouldLoad = dynamicItems.isEmpty
        case .bangumi: shouldLoad = popularBangumi.isEmpty && followedBangumi.isEmpty
        case .favorites: shouldLoad = favoriteItems.isEmpty
        case .watchLater: shouldLoad = watchLaterItems.isEmpty
        case .history: shouldLoad = historyItems.isEmpty
        }
        if shouldLoad {
            await loadFeed(feed, reset: true)
        }
    }

    private func loadFeed(_ feed: BiliFeedTab, reset: Bool) async {
        if feed.requiresLogin && !bili.isAuthenticated {
            return
        }
        errorMessage = nil
        if reset {
            isLoading = true
        } else {
            isLoadingMore = true
        }
        defer {
            isLoading = false
            isLoadingMore = false
        }

        do {
            switch feed {
            case .recommend:
                let targetPage = reset ? 1 : recommendPage + 1
                let items = try await bili.fetchRecommendations(page: targetPage)
                recommendPage = targetPage
                if reset {
                    recommendItems = items
                } else {
                    let existing = Set(recommendItems.map(\.id))
                    recommendItems.append(contentsOf: items.filter { !existing.contains($0.id) })
                }

            case .dynamics:
                let res = try await bili.fetchVideoDynamics(offset: reset ? nil : dynamicOffset)
                dynamicOffset = res.nextOffset
                dynamicHasMore = res.hasMore
                if reset {
                    dynamicItems = res.items
                } else {
                    let existing = Set(dynamicItems.map(\.id))
                    dynamicItems.append(contentsOf: res.items.filter { !existing.contains($0.id) })
                }

            case .bangumi:
                if reset {
                    bangumiPage = 1
                    async let popularTask = bili.fetchPopularBangumi(page: 1)
                    if bili.isAuthenticated {
                        followedBangumi = (try? await bili.fetchFollowedBangumi(page: 1)) ?? []
                    } else {
                        followedBangumi = []
                    }
                    popularBangumi = try await popularTask
                } else {
                    let nextPage = bangumiPage + 1
                    let more = try await bili.fetchPopularBangumi(page: nextPage)
                    bangumiPage = nextPage
                    let existing = Set(popularBangumi.map(\.id))
                    popularBangumi.append(contentsOf: more.filter { !existing.contains($0.id) })
                }

            case .favorites:
                if reset || favoriteFolders.isEmpty {
                    let folders = try await bili.fetchFavoriteFolders()
                    favoriteFolders = folders
                    if selectedFolderId == nil || !folders.contains(where: { $0.id == selectedFolderId }) {
                        selectedFolderId = folders.first?.id
                    }
                }
                if let fid = selectedFolderId {
                    await loadFavoriteFolder(fid, reset: reset)
                }

            case .watchLater:
                watchLaterItems = try await bili.fetchWatchLater()

            case .history:
                let res = try await bili.fetchCloudHistory(
                    maxCursor: reset ? 0 : historyMax,
                    viewAt: reset ? 0 : historyViewAt
                )
                historyMax = res.nextMax
                historyViewAt = res.nextViewAt
                historyHasMore = res.hasMore
                if reset {
                    historyItems = res.items
                } else {
                    let existing = Set(historyItems.map(\.id))
                    historyItems.append(contentsOf: res.items.filter { !existing.contains($0.id) })
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadFavoriteFolder(_ folderId: Int64, reset: Bool) async {
        let nextPage = reset ? 1 : favoritePage + 1
        do {
            let res = try await bili.fetchFavoriteVideos(folderId: folderId, page: nextPage)
            favoritePage = nextPage
            favoriteHasMore = res.hasMore
            if reset {
                favoriteItems = res.items
            } else {
                let existing = Set(favoriteItems.map(\.id))
                favoriteItems.append(contentsOf: res.items.filter { !existing.contains($0.id) })
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

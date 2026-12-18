import SwiftUI

/// Pure ad-free native Bilibili cinema hub — zero splash ads, zero commercial feed clutter.
/// Features Wbi recommendations, video-only dynamics, followed/popular bangumi, favorites,
/// watch later, cloud history, dedicated search, QR/Cookie Keychain auth & Angel Live cookie sharing.
struct BilibiliView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var bili: BilibiliClient
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dismiss) private var dismiss

    var popToRootTrigger: Int = 0
    var isEmbedded: Bool = false
    var onOpenDetail: ((BiliDetailTarget) -> Void)? = nil
    var onOpenSearch: (() -> Void)? = nil

    private enum BiliRoute: Hashable {
        case search
        case detail(BiliDetailTarget)
    }

    @State private var navPath: [BiliRoute] = []
    @StateObject private var searchSession = BilibiliSearchSession()
    @State private var activeFeed: BiliFeedTab = .recommend
    @State private var showingAuthSheet = false
    @Namespace private var feedNamespace

    // Feed State
    @State private var recommendItems: [BiliVideoCard] = []
    @State private var recommendPage: Int = 0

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
        Group {
            if isEmbedded {
                bilibiliScrollBody
            } else {
                NavigationStack(path: $navPath) {
                    bilibiliScrollBody
                        .navigationDestination(for: BiliRoute.self) { route in
                            switch route {
                            case .search:
                                BilibiliSearchView(session: searchSession) { target in
                                    navPath.append(.detail(target))
                                }
                            case .detail(let target):
                                BilibiliDetailView(target: target)
                            }
                        }
                }
            }
        }
        .onChange(of: popToRootTrigger) { _ in
            if !navPath.isEmpty {
                navPath.removeAll()
            }
        }
        .sheet(isPresented: $showingAuthSheet, onDismiss: {
            Task {
                await loadFeed(activeFeed, reset: true)
            }
        }) {
            BilibiliAuthSheet()
                .environmentObject(container)
                .environmentObject(bili)
                .environment(\.kinoGlassTheme, container.glassTheme)
        }
        .task {
            guard !didInitialBootstrap else { return }
            didInitialBootstrap = true
            _ = try? await bili.refreshAccountAndWbiKeys()
            await loadFeed(activeFeed, reset: true)
        }
    }

    private var bilibiliScrollBody: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: KinoTheme.Spacing.lg) {
                topBar
                feedFilterBar

                if !bili.isAuthenticated {
                    guestHandshakeBanner
                }

                activeFeedContent
            }
            .padding(.horizontal, KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular))
            .padding(.top, 10)
            .kinoDockClearance(sidebar: 52, extra: 26)
        }
        .kinoSoftScrollEdge()
        .kinoPageEntrance(offsetY: 8)
        .readViewportWidth($viewportWidth)
        .refreshable {
            // Run in an unstructured Task: SwiftUI cancels the refresh gesture's own task as soon as a state change
            // re-renders the ScrollView, which aborted the requests (URLError -999) and made pull-to-refresh look dead.
            await Task { @MainActor in
                await loadFeed(activeFeed, reset: true)
            }.value
        }
        .background(ObsidianBackdrop(accentIntensity: 0.7))
        .kinoRestoreNavigationPop(showNavigationBar: false)
    }

    private func pushBiliDetail(_ target: BiliDetailTarget) {
        if let onOpenDetail {
            onOpenDetail(target)
        } else {
            navPath.append(.detail(target))
        }
    }

    private func pushBiliSearch() {
        if let onOpenSearch {
            onOpenSearch()
        } else {
            navPath.append(.search)
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 10) {
            if isEmbedded {
                Button {
                    KinoHaptics.shared.tap()
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .frame(width: 34, height: 34)
                        .kinoLiquidGlass(interactive: true, in: Circle())
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
            }

            Text("Bilibili")
                .font(KinoTheme.Typography.pageTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)

            Spacer(minLength: 6)

            // Dedicated Bilibili Search Button (liveBlur: false inside ScrollView for locked 120Hz scrolling)
            Button {
                KinoHaptics.shared.tap()
                pushBiliSearch()
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .frame(width: 36, height: 36)
                    .kinoGlassCard(cornerRadius: 18, tintOpacity: 0.68, liveBlur: false)
            }
            .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))

            // Account Avatar / QR Login Pill
            Button {
                KinoHaptics.shared.tap()
                showingAuthSheet = true
            } label: {
                HStack(spacing: 7) {
                    if let prof = bili.profile, bili.isAuthenticated {
                        KinoPosterImage(urlString: prof.face, cornerRadius: 11, placeholderIcon: "person.crop.circle", maxPixelSize: 160)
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
                        Text("登录")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7.5)
                .kinoGlassCard(
                    cornerRadius: KinoTheme.Radius.pill,
                    tintOpacity: 0.68,
                    highlighted: bili.isAuthenticated,
                    liveBlur: false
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

    // MARK: - Guest Login Banner

    private var guestHandshakeBanner: some View {
        HStack(spacing: 12) {
            Text("Bilibili 账号")
                .font(KinoTheme.Typography.cardTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
            Spacer(minLength: 4)
            KinoAmberButton("登录", icon: "qrcode.viewfinder") {
                showingAuthSheet = true
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.68)
    }

    // MARK: - Active Feed Renderer

    @ViewBuilder
    private var activeFeedContent: some View {
        if activeFeed.requiresLogin && !bili.isAuthenticated {
            loginRequiredCard(for: activeFeed)
        } else if isLoading && isCurrentFeedEmpty {
            LazyVGrid(columns: videoGridColumns, spacing: 14) {
                ForEach(0..<6, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 8) {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(KinoTheme.Palette.surfaceElevated.opacity(0.65))
                            .aspectRatio(16 / 9, contentMode: .fit)
                            .kinoShimmer()
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                            .frame(height: 11)
                            .kinoShimmer()
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.white.opacity(0.05))
                            .frame(width: 72, height: 9)
                    }
                }
            }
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
                    title: "推荐",
                    badge: nil,
                    items: recommendItems,
                    canLoadMore: !recommendItems.isEmpty
                )
            case .dynamics:
                videoGridSection(
                    title: "动态",
                    badge: nil,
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
                .font(.system(size: 26))
                .foregroundStyle(KinoTheme.Palette.amber)
            Text(feed.rawValue)
                .font(KinoTheme.Typography.sectionTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
            KinoAmberButton("登录", icon: "qrcode") {
                showingAuthSheet = true
            }
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.72)
    }

    private func videoGridSection(
        title: String,
        badge: String?,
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
                    LazyVGrid(columns: bangumiGridColumns, spacing: 16) {
                        ForEach(followedBangumi) { item in
                            Button {
                                KinoHaptics.shared.tap()
                                pushBiliDetail(.bangumi(seasonId: item.seasonId, epId: item.epId, title: item.title, cover: item.cover))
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
                LazyVGrid(columns: bangumiGridColumns, spacing: 16) {
                    ForEach(popularBangumi) { item in
                        Button {
                            KinoHaptics.shared.tap()
                            pushBiliDetail(.bangumi(seasonId: item.seasonId, epId: item.epId, title: item.title, cover: item.cover))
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
            pushBiliDetail(.bangumi(seasonId: card.seasonId, epId: card.epId, title: card.title, cover: card.cover))
        } else {
            pushBiliDetail(.video(bvid: card.bvid, initialCard: card))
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
                // `fresh_idx` must advance on every refresh too, otherwise Bilibili returns the same batch
                // and pull-to-refresh appears to do nothing.
                let targetPage = recommendPage + 1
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
            if Self.isCancellation(error) { return }
            errorMessage = error.localizedDescription
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled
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
            if Self.isCancellation(error) { return }
            errorMessage = error.localizedDescription
        }
    }
}

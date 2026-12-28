import SwiftUI

/// Pure ad-free native Bilibili cinema hub — zero splash ads, zero commercial feed clutter.
/// Features Wbi recommendations, video-only dynamics, followed/popular bangumi, favorites,
/// watch later, cloud history, dedicated search, QR/Cookie Keychain auth & Angel Live cookie sharing.
struct BilibiliView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
        case creatorSpace(mid: Int64, name: String, face: String)
    }

    @State private var navPath: [BiliRoute] = []
    @StateObject private var searchSession = BilibiliSearchSession()
    @State private var activeFeed: BiliFeedTab = .recommend
    @State private var showingAuthSheet = false
    @State private var sheetCreatorTarget: BiliDynamicPortalUP?
    @Namespace private var feedNamespace

    // Feed State
    @State private var recommendItems: [BiliVideoCard] = []
    @State private var recommendPage: Int = 0

    @State private var dynamicPortalUPs: [BiliDynamicPortalUP] = []
    @State private var selectedDynamicUPMid: Int64? = nil
    @State private var dynamicFilter: BiliDynamicFeedFilter = .all
    @State private var richDynamicItems: [BiliDynamicItem] = []
    @State private var dynamicOffset: String?
    @State private var dynamicHasMore: Bool = false
    @State private var dynamicToast: String?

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
                                BilibiliDetailView(target: target) {
                                    if !navPath.isEmpty {
                                        navPath.removeLast()
                                    }
                                }
                            case .creatorSpace(let mid, let name, let face):
                                BilibiliCreatorSpaceView(
                                    mid: mid,
                                    initialName: name,
                                    initialFace: face,
                                    onSelectVideo: { nextTarget in
                                        navPath.append(.detail(nextTarget))
                                    }
                                )
                            }
                        }
                }
            }
        }
        .sheet(item: $sheetCreatorTarget) { up in
            NavigationStack {
                BilibiliCreatorSpaceView(
                    mid: up.mid,
                    initialName: up.uname,
                    initialFace: up.face,
                    onSelectVideo: { nextTarget in
                        sheetCreatorTarget = nil
                        pushBiliDetail(nextTarget)
                    }
                )
                .environmentObject(container)
                .environmentObject(bili)
                .environment(\.kinoGlassTheme, container.glassTheme)
                .environment(\.kinoAccentPalette, container.accentPalette)
            }
        }
        .onChange(of: popToRootTrigger) { _ in
            if !navPath.isEmpty {
                navPath.removeAll()
            }
        }
        .onAppear {
            if !isEmbedded {
                container.setTabNavigationDepth(navPath.count, for: .bilibili)
            }
        }
        .onChange(of: navPath) { newPath in
            if !isEmbedded {
                container.setTabNavigationDepth(newPath.count, for: .bilibili)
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
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(BiliFeedTab.allCases) { feed in
                        KinoFilterPill(
                            title: feed.rawValue,
                            isSelected: activeFeed == feed,
                            namespace: feedNamespace,
                            matchID: "biliFeed"
                        ) {
                            activeFeed = feed
                            Task { await loadFeedIfNeeded(feed) }
                        }
                        .id(feed)
                    }
                }
                .animation(reduceMotion ? nil : KinoTheme.Motion.glide, value: activeFeed)
            }
            .onAppear { proxy.scrollTo(activeFeed, anchor: .center) }
            .onChange(of: activeFeed) { feed in
                withAnimation(reduceMotion ? nil : KinoTheme.Motion.glide) {
                    proxy.scrollTo(feed, anchor: .center)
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
                    KinoWideSkeletonCard()
                }
            }
        } else if let errorMessage, isCurrentFeedEmpty {
            KinoEmptyState(
                systemImage: "wifi.exclamationmark",
                title: "内容暂时无法加载",
                subtitle: errorMessage,
                actionTitle: "重试"
            ) {
                Task { await loadFeed(activeFeed, reset: true) }
            }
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
                dynamicsFollowingSection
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
                KinoEmptyState(
                    systemImage: "play.tv",
                    title: "暂无内容",
                    subtitle: "下拉即可刷新最新推荐视频"
                )
            } else {
                LazyVGrid(columns: videoGridColumns, spacing: 14) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { idx, card in
                        Button {
                            KinoHaptics.shared.tap()
                            openCard(card)
                        } label: {
                            BilibiliVideoGridCard(card: card)
                        }
                        .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                        .kinoStaggeredReveal(index: idx)
                        .onAppear {
                            let nextSlice = items.dropFirst(idx + 1).prefix(4).map(\.cover).filter { !$0.isEmpty }
                            if !nextSlice.isEmpty {
                                KinoImageCache.shared.prefetch(urls: nextSlice, maxPixelSize: 480)
                            }
                        }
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
                            .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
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
        case .dynamics: return richDynamicItems.isEmpty
        case .bangumi: return followedBangumi.isEmpty && popularBangumi.isEmpty
        case .favorites: return favoriteItems.isEmpty
        case .watchLater: return watchLaterItems.isEmpty
        case .history: return historyItems.isEmpty
        }
    }

    private func openCreatorSpace(mid: Int64, name: String, face: String) {
        guard mid > 0 else { return }
        if isEmbedded {
            sheetCreatorTarget = BiliDynamicPortalUP(mid: mid, uname: name, face: face)
        } else {
            navPath.append(.creatorSpace(mid: mid, name: name, face: face))
        }
    }

    // MARK: - Official-Style Following / Dynamic Page

    private var dynamicsFollowingSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 1. Horizontal Followed-UP Avatar Row (mirrors official Bilibili Following page)
            if !dynamicPortalUPs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        // "全部" filter avatar
                        Button {
                            KinoHaptics.shared.selection()
                            guard selectedDynamicUPMid != nil else { return }
                            selectedDynamicUPMid = nil
                            Task { await loadFeed(.dynamics, reset: true) }
                        } label: {
                            VStack(spacing: 6) {
                                ZStack {
                                    Circle()
                                        .fill(selectedDynamicUPMid == nil ? KinoTheme.Palette.amber.opacity(0.22) : KinoTheme.Palette.surfaceElevated)
                                        .frame(width: 50, height: 50)
                                        .overlay {
                                            Circle()
                                                .strokeBorder(
                                                    selectedDynamicUPMid == nil ? KinoTheme.Palette.amber : KinoTheme.Palette.hairline,
                                                    lineWidth: selectedDynamicUPMid == nil ? 1.8 : 0.7
                                                )
                                        }
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundStyle(selectedDynamicUPMid == nil ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                                }
                                Text("全部")
                                    .font(.system(size: 11, weight: selectedDynamicUPMid == nil ? .semibold : .regular))
                                    .foregroundStyle(selectedDynamicUPMid == nil ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                                    .lineLimit(1)
                            }
                            .frame(width: 58)
                        }
                        .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))

                        ForEach(dynamicPortalUPs) { up in
                            let isSelected = selectedDynamicUPMid == up.mid
                            Button {
                                KinoHaptics.shared.selection()
                                if isSelected {
                                    openCreatorSpace(mid: up.mid, name: up.uname, face: up.face)
                                } else {
                                    selectedDynamicUPMid = up.mid
                                    Task { await loadFeed(.dynamics, reset: true) }
                                }
                            } label: {
                                VStack(spacing: 6) {
                                    ZStack(alignment: .topTrailing) {
                                        KinoPosterImage(urlString: up.face, cornerRadius: 25, placeholderIcon: "person.circle", maxPixelSize: 160)
                                            .frame(width: 50, height: 50)
                                            .clipShape(Circle())
                                            .overlay {
                                                Circle()
                                                    .strokeBorder(
                                                        isSelected
                                                            ? KinoTheme.Palette.amber
                                                            : (up.isLive ? KinoTheme.Palette.bilibiliPink : KinoTheme.Palette.hairline),
                                                        lineWidth: (isSelected || up.isLive) ? 2.0 : 0.7
                                                    )
                                            }

                                        if up.isLive {
                                            Text("LIVE")
                                                .font(.system(size: 7.5, weight: .heavy))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 4)
                                                .padding(.vertical, 1.5)
                                                .background(KinoTheme.Palette.bilibiliPink, in: Capsule())
                                                .offset(x: 4, y: -2)
                                        } else if up.hasUpdate {
                                            Circle()
                                                .fill(KinoTheme.Palette.bilibiliPink)
                                                .frame(width: 9, height: 9)
                                                .overlay(Circle().stroke(KinoTheme.Palette.canvas, lineWidth: 1.5))
                                                .offset(x: 1, y: 1)
                                        }
                                    }

                                    Text(up.uname)
                                        .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                                        .foregroundStyle(isSelected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                                        .lineLimit(1)
                                }
                                .frame(width: 58)
                            }
                            .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            // 2. Dynamic Type Sub-Tabs (全部 / 视频 / 追番) + Selected UP quick space jump
            HStack(spacing: 8) {
                ForEach(BiliDynamicFeedFilter.allCases) { tab in
                    let selected = dynamicFilter == tab
                    Button {
                        KinoHaptics.shared.selection()
                        guard dynamicFilter != tab else { return }
                        dynamicFilter = tab
                        Task { await loadFeed(.dynamics, reset: true) }
                    } label: {
                        Text(tab.title)
                            .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.65, highlighted: selected)
                    }
                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                }

                Spacer(minLength: 4)

                if let mid = selectedDynamicUPMid,
                   let up = dynamicPortalUPs.first(where: { $0.mid == mid }) {
                    Button {
                        KinoHaptics.shared.tap()
                        openCreatorSpace(mid: up.mid, name: up.uname, face: up.face)
                    } label: {
                        HStack(spacing: 4) {
                            Text("TA 的主页")
                                .font(.system(size: 11.5, weight: .medium))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        .foregroundStyle(KinoTheme.Palette.amberBright)
                    }
                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                }
            }

            if let dynamicToast {
                Text(dynamicToast)
                    .font(KinoTheme.Typography.metaMedium)
                    .foregroundStyle(KinoTheme.Palette.amberBright)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.72, highlighted: true)
            }

            // 3. Official-Style Vertical Timeline Cards
            if richDynamicItems.isEmpty {
                Text("暂无动态，下拉可刷新")
                    .font(KinoTheme.Typography.body)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 36)
            } else {
                LazyVStack(spacing: 14) {
                    ForEach(richDynamicItems) { item in
                        dynamicTimelineCard(item)
                    }
                }

                if dynamicHasMore {
                    HStack {
                        Spacer()
                        KinoGlassButton(isLoadingMore ? "加载中…" : "加载更多", icon: "arrow.down.circle") {
                            guard !isLoadingMore else { return }
                            Task { await loadFeed(.dynamics, reset: false) }
                        }
                        Spacer()
                    }
                    .padding(.top, 8)
                }
            }
        }
    }

    private func dynamicTimelineCard(_ item: BiliDynamicItem) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            // Author Header
            HStack(spacing: 10) {
                Button {
                    KinoHaptics.shared.tap()
                    openCreatorSpace(mid: item.authorMid, name: item.authorName, face: item.authorFace)
                } label: {
                    HStack(spacing: 10) {
                        KinoPosterImage(urlString: item.authorFace, cornerRadius: 19, placeholderIcon: "person.circle", maxPixelSize: 160)
                            .frame(width: 38, height: 38)
                            .clipShape(Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.authorName)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                                .lineLimit(1)
                            let metaText = [item.pubTime, item.pubAction].filter { !$0.isEmpty }.joined(separator: " · ")
                            if !metaText.isEmpty {
                                Text(metaText)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(KinoTheme.Palette.textTertiary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))

                Spacer()

                if let card = item.videoCard, !card.bvid.isEmpty {
                    Button {
                        Task { await handleDynamicWatchLater(bvid: card.bvid) }
                    } label: {
                        Image(systemName: "clock.badge.plus")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                    .accessibilityLabel("加入稍后再看")
                }
            }

            // Dynamic Text
            if !item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(item.text)
                    .font(.system(size: 14))
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .lineSpacing(3)
                    .lineLimit(6)
            }

            // Main Video Attachment
            if let card = item.videoCard {
                dynamicVideoAttachment(card)
            }

            // Main Photo Grid Attachment
            if !item.images.isEmpty {
                dynamicImageGrid(item.images)
            }

            // Forwarded / Reposted Original Dynamic
            if item.origText != nil || item.origVideoCard != nil || !item.origImages.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    if let origAuthor = item.origAuthorName, !origAuthor.isEmpty {
                        Button {
                            if let omid = item.origAuthorMid {
                                openCreatorSpace(mid: omid, name: origAuthor, face: "")
                            }
                        } label: {
                            Text("@\(origAuthor)")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(KinoTheme.Palette.amberBright)
                        }
                        .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                    }
                    if let origText = item.origText, !origText.isEmpty {
                        Text(origText)
                            .font(.system(size: 13))
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .lineLimit(4)
                    }
                    if let origCard = item.origVideoCard {
                        dynamicVideoAttachment(origCard)
                    }
                    if !item.origImages.isEmpty {
                        dynamicImageGrid(item.origImages)
                    }
                }
                .padding(11)
                .background(KinoTheme.Palette.surfaceElevated.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            // Bottom Action Bar (Forward / Comment / Like)
            HStack(spacing: 0) {
                HStack(spacing: 5) {
                    Image(systemName: "arrowshape.turn.up.right")
                        .font(.system(size: 12.5))
                    Text(item.forwardCount > 0 ? BiliNumberFormatter.compact(item.forwardCount) : "转发")
                        .font(.system(size: 12))
                }
                .foregroundStyle(KinoTheme.Palette.textTertiary)
                .frame(maxWidth: .infinity)

                Button {
                    if let card = item.videoCard ?? item.origVideoCard {
                        KinoHaptics.shared.tap()
                        openCard(card)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "text.bubble")
                            .font(.system(size: 12.5))
                        Text(item.commentCount > 0 ? BiliNumberFormatter.compact(item.commentCount) : "评论")
                            .font(.system(size: 12))
                    }
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))

                Button {
                    Task { await handleToggleDynamicLike(item) }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: item.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                            .font(.system(size: 12.5))
                        Text(item.likeCount > 0 ? BiliNumberFormatter.compact(item.likeCount) : "赞")
                            .font(.system(size: 12))
                    }
                    .foregroundStyle(item.isLiked ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
            }
            .padding(.top, 2)
        }
        .padding(14)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.72)
    }

    private func dynamicVideoAttachment(_ card: BiliVideoCard) -> some View {
        Button {
            KinoHaptics.shared.tap()
            openCard(card)
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                Color.clear
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay {
                        KinoPosterImage(urlString: card.cover, cornerRadius: 0, placeholderIcon: "play.tv", maxPixelSize: 800, showBorder: false)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .overlay(alignment: .bottom) {
                        HStack(spacing: 10) {
                            if card.viewCount > 0 {
                                Label(BiliNumberFormatter.compact(card.viewCount), systemImage: "play.square")
                                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            }
                            if card.danmuCount > 0 {
                                Label(BiliNumberFormatter.compact(card.danmuCount), systemImage: "text.bubble")
                                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            }
                            Spacer()
                            if !card.formattedDuration.isEmpty {
                                Text(card.formattedDuration)
                                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            }
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(
                            LinearGradient(
                                colors: [Color.clear, Color.black.opacity(0.72)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.5)
                    }

                Text(card.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
    }

    private func dynamicImageGrid(_ images: [String]) -> some View {
        let cols = images.count == 1 ? 1 : (images.count == 2 || images.count == 4 ? 2 : 3)
        let grid = Array(repeating: GridItem(.flexible(), spacing: 6), count: cols)
        return LazyVGrid(columns: grid, spacing: 6) {
            ForEach(Array(images.prefix(9).enumerated()), id: \.offset) { _, url in
                Color.clear
                    .aspectRatio(images.count == 1 ? 16 / 10 : 1, contentMode: .fit)
                    .overlay {
                        KinoPosterImage(urlString: url, cornerRadius: 0, placeholderIcon: "photo", maxPixelSize: 640, showBorder: false)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }

    private func handleToggleDynamicLike(_ item: BiliDynamicItem) async {
        do {
            let nextLiked = try await bili.toggleDynamicLike(dynamicId: item.id, currentlyLiked: item.isLiked)
            if let idx = richDynamicItems.firstIndex(where: { $0.id == item.id }) {
                richDynamicItems[idx].isLiked = nextLiked
                richDynamicItems[idx].likeCount = max(0, richDynamicItems[idx].likeCount + (nextLiked ? 1 : -1))
            }
            KinoHaptics.shared.tap()
        } catch {
            showDynamicToast(error.localizedDescription)
        }
    }

    private func handleDynamicWatchLater(bvid: String) async {
        do {
            try await bili.addToWatchLater(bvid: bvid)
            KinoHaptics.shared.tap()
            showDynamicToast("已加入稍后再看")
        } catch {
            showDynamicToast(error.localizedDescription)
        }
    }

    private func showDynamicToast(_ text: String) {
        withAnimation(reduceMotion ? nil : KinoTheme.Motion.standard) {
            dynamicToast = text
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await MainActor.run {
                if dynamicToast == text {
                    withAnimation(reduceMotion ? nil : KinoTheme.Motion.standard) {
                        dynamicToast = nil
                    }
                }
            }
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
        case .dynamics: shouldLoad = richDynamicItems.isEmpty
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
                if reset && dynamicPortalUPs.isEmpty {
                    dynamicPortalUPs = (try? await bili.fetchDynamicPortal()) ?? []
                }
                let res = try await bili.fetchRichDynamics(
                    filter: dynamicFilter,
                    hostMid: selectedDynamicUPMid,
                    offset: reset ? nil : dynamicOffset
                )
                dynamicOffset = res.nextOffset
                dynamicHasMore = res.hasMore
                if reset {
                    richDynamicItems = res.items
                } else {
                    let existing = Set(richDynamicItems.map(\.id))
                    richDynamicItems.append(contentsOf: res.items.filter { !existing.contains($0.id) })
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

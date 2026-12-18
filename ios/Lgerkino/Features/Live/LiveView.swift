import SwiftUI

/// Live Center (直播):
/// 1. Following (关注) — Cross-platform followed streamers with platform filter, live status refresh, and 1-tap watch.
/// 2. Platforms (平台) — Angel Live platform plugins (Bilibili / Douyin / Douyu / Huya) with 1-tap follow on cards.
/// 3. IPTV (IPTV) — M3U / M3U8 / TVBox TXT channels with favorites & EPG.
struct LiveView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    enum LiveMode: String, CaseIterable, Identifiable {
        case following = "关注"
        case platforms = "平台"
        case iptv = "IPTV"
        var id: String { rawValue }
    }

    @State private var mode: LiveMode = .platforms

    // Following state
    @State private var selectedFollowPlatform: String = "__ALL__"
    @State private var followLiveStatus: [String: Bool] = [:]
    @State private var isRefreshingFollowed: Bool = false

    // Angel Live state
    @State private var selectedPluginKey: String = ""
    @State private var categories: [AngelLiveCategory] = []
    @State private var selectedCategoryId: String = ""
    @State private var selectedSubCategoryId: String = ""
    @State private var rooms: [AngelLiveRoom] = []
    @State private var roomPage: Int = 1
    @State private var hasMoreRooms: Bool = true
    @State private var isLoadingCategories: Bool = false
    @State private var isLoadingRooms: Bool = false
    @State private var isLoadingMoreRooms: Bool = false
    /// First page per "plugin|category": shown instantly on switch, then refreshed in the background.
    @State private var roomCache: [String: [AngelLiveRoom]] = [:]
    @State private var didPrewarmPlatforms: Bool = false
    @State private var resolvingRoomTitle: String?
    @State private var angelError: String?
    @State private var angelSearchKeyword: String = ""
    @State private var isAngelSearchActive: Bool = false

    // IPTV state
    @State private var selectedIPTVSourceId: String = ""
    @State private var selectedIPTVGroup: String = "__ALL__"
    @State private var iptvSearchKeyword: String = ""
    @State private var iptvError: String?

    // Sheets
    @State private var showingAngelConfig: Bool = false
    @State private var showingIPTVManager: Bool = false
    @State private var showingSyncBackup: Bool = false
    @State private var viewportWidth: CGFloat = 393
    @State private var didSelectInitialMode: Bool = false

    @Namespace private var modeNamespace
    @Namespace private var platformNamespace
    @Namespace private var followPlatformNamespace
    @Namespace private var groupNamespace

    private var enabledPlugins: [AngelLivePluginMeta] {
        container.store.enabledAngelLivePlugins
    }

    private var activePlugin: AngelLivePluginMeta? {
        enabledPlugins.first { $0.key == selectedPluginKey } ?? enabledPlugins.first
    }

    private var enabledIPTVSources: [LiveSourceItem] {
        container.store.liveSources.filter(\.enabled)
    }

    private var followedStreamers: [FollowedLiveStreamer] {
        container.store.followedLiveStreamers
    }

    private var activeCategory: AngelLiveCategory? {
        categories.first { $0.id == selectedCategoryId } ?? categories.first
    }

    private var roomGridColumns: [GridItem] {
        let hPad = KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular)
        let count = KinoLayoutMetrics.wideCardColumnCount(forWidth: max(280, viewportWidth - hPad * 2))
        return KinoLayoutMetrics.gridColumns(count: count, spacing: 12)
    }

    private var iptvGridColumns: [GridItem] {
        let hPad = KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular)
        let count = KinoLayoutMetrics.listColumnCount(forWidth: max(280, viewportWidth - hPad * 2))
        return KinoLayoutMetrics.gridColumns(count: count, spacing: 10)
    }

    var body: some View {
        ZStack {
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: KinoTheme.Spacing.lg) {
                    headerAndModeSwitcher

                    switch mode {
                    case .following:
                        followingSection
                    case .platforms:
                        angelLiveSection
                    case .iptv:
                        iptvSection
                    }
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
                let currentMode = mode
                await Task { @MainActor in
                    switch currentMode {
                    case .following:
                        await refreshFollowedLiveStatuses()
                    case .platforms:
                        await reloadCurrentAngelPlugin(forceSyncCategories: true)
                    case .iptv:
                        await reloadActiveIPTVSource(force: true)
                    }
                }.value
            }
            .background(ObsidianBackdrop(accentIntensity: 0.78))

            if let resolvingTitle = resolvingRoomTitle {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        KinoIrisLoader()
                            .tint(KinoTheme.Palette.amber)
                        Text("正在进入「\(resolvingTitle)」…")
                            .font(KinoTheme.Typography.metaMedium)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.84, highlighted: true)
                    .padding(.bottom, horizontalSizeClass == .regular ? 34 : 114)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .sheet(isPresented: $showingAngelConfig) {
            AngelLiveConfigSheet()
                .environmentObject(container)
                .environment(\.kinoGlassTheme, container.glassTheme)
        }
        .sheet(isPresented: $showingIPTVManager) {
            IPTVSourceManagerSheet()
                .environmentObject(container)
                .environment(\.kinoGlassTheme, container.glassTheme)
        }
        .sheet(isPresented: $showingSyncBackup) {
            SyncAndBackupSheet()
                .environmentObject(container)
                .environment(\.kinoGlassTheme, container.glassTheme)
        }
        .task(id: container.storeRevision) {
            reconcileSelections()
            if !didSelectInitialMode {
                didSelectInitialMode = true
                if !followedStreamers.isEmpty {
                    mode = .following
                }
            }
            if mode == .following && !followedStreamers.isEmpty && followLiveStatus.isEmpty && !isRefreshingFollowed {
                await refreshFollowedLiveStatuses()
            } else if mode == .platforms && rooms.isEmpty && activePlugin != nil && !isLoadingCategories && !isLoadingRooms {
                await reloadCurrentAngelPlugin(forceSyncCategories: false)
            } else if mode == .iptv && container.iptvService.activeData == nil && !selectedIPTVSourceId.isEmpty {
                await reloadActiveIPTVSource(force: false)
            }
        }
        .onChange(of: mode) { newMode in
            reconcileSelections()
            Task {
                switch newMode {
                case .following:
                    if !followedStreamers.isEmpty && followLiveStatus.isEmpty {
                        await refreshFollowedLiveStatuses()
                    }
                case .platforms:
                    if rooms.isEmpty && activePlugin != nil {
                        await reloadCurrentAngelPlugin(forceSyncCategories: false)
                    }
                case .iptv:
                    if container.iptvService.activeData?.sourceId != selectedIPTVSourceId && !selectedIPTVSourceId.isEmpty {
                        await reloadActiveIPTVSource(force: false)
                    }
                }
            }
        }
    }

    // MARK: - Minimal Header & Mode Switcher

    private var headerAndModeSwitcher: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("直播")
                    .font(KinoTheme.Typography.pageTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)

                Spacer(minLength: 6)

                if mode == .following && !followedStreamers.isEmpty {
                    Button {
                        KinoHaptics.shared.tap()
                        Task { await refreshFollowedLiveStatuses() }
                    } label: {
                        Group {
                            if isRefreshingFollowed {
                                KinoIrisLoader()
                                    .scaleEffect(0.7)
                                    .tint(KinoTheme.Palette.amber)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(KinoTheme.Palette.amberBright)
                            }
                        }
                        .frame(width: 34, height: 34)
                        .kinoGlassCard(cornerRadius: 17, tintOpacity: 0.65)
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
                }

                Button {
                    KinoHaptics.shared.tap()
                    if mode == .iptv {
                        showingIPTVManager = true
                    } else {
                        showingAngelConfig = true
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: mode == .iptv ? "antenna.radiowaves.left.and.right" : "slider.horizontal.3")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(mode == .iptv ? "直播源" : "插件")
                            .font(KinoTheme.Typography.metaMedium)
                    }
                    .foregroundStyle(KinoTheme.Palette.amberBright)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.68, highlighted: true, liveBlur: false)
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
            }

            HStack(spacing: 4) {
                ForEach(LiveMode.allCases) { item in
                    let isSelected = mode == item
                    Button {
                        KinoHaptics.shared.selection()
                        withAnimation(KinoTheme.Motion.pillGlide) {
                            mode = item
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(item.rawValue)
                                .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                            if item == .following && !followedStreamers.isEmpty {
                                Text("\(followedStreamers.count)")
                                    .font(KinoTheme.Typography.micro.monospacedDigit())
                                    .foregroundStyle(isSelected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textTertiary)
                            }
                        }
                        .foregroundStyle(isSelected ? KinoTheme.Palette.textPrimary : KinoTheme.Palette.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8.5)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(KinoTheme.Palette.amberGlow.opacity(0.8))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(KinoTheme.Palette.amberStroke, lineWidth: 0.65)
                                    }
                                    .matchedGeometryEffect(id: "liveModeSwitch", in: modeNamespace)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .kinoGlassCard(cornerRadius: 13, tintOpacity: 0.60)
        }
    }

    // MARK: - Mode 0: Cross-Platform Following (关注)

    private var followedPlatforms: [(id: String, name: String)] {
        var seen = Set<String>()
        var result: [(String, String)] = []
        for s in followedStreamers {
            let key = s.platform.lowercased()
            if seen.insert(key).inserted {
                result.append((key, s.platformName))
            }
        }
        return result
    }

    private var filteredFollowedStreamers: [FollowedLiveStreamer] {
        let base: [FollowedLiveStreamer]
        if selectedFollowPlatform == "__ALL__" {
            base = followedStreamers
        } else {
            base = followedStreamers.filter { $0.platform.lowercased() == selectedFollowPlatform }
        }
        return base.sorted { lhs, rhs in
            let lLive = followLiveStatus[lhs.id] == true
            let rLive = followLiveStatus[rhs.id] == true
            if lLive != rLive { return lLive }
            return lhs.followedAt > rhs.followedAt
        }
    }

    @ViewBuilder
    private var followingSection: some View {
        if followedStreamers.isEmpty {
            VStack(spacing: 14) {
                Image(systemName: "heart")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(KinoTheme.Palette.amber.opacity(0.85))
                Text("暂无关注")
                    .font(KinoTheme.Typography.sectionTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                KinoAmberButton("浏览平台", icon: "dot.radiowaves.left.and.right") {
                    withAnimation(KinoTheme.Motion.pillGlide) {
                        mode = .platforms
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 34)
            .padding(.horizontal, 20)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.65)
        } else {
            if followedPlatforms.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        KinoFilterPill(
                            title: "全部",
                            isSelected: selectedFollowPlatform == "__ALL__",
                            namespace: followPlatformNamespace,
                            matchID: "followPlatform"
                        ) {
                            withAnimation(KinoTheme.Motion.pillGlide) {
                                selectedFollowPlatform = "__ALL__"
                            }
                        }
                        ForEach(followedPlatforms, id: \.id) { plat in
                            KinoFilterPill(
                                title: plat.name,
                                icon: platformIcon(for: plat.id),
                                isSelected: selectedFollowPlatform == plat.id,
                                namespace: followPlatformNamespace,
                                matchID: "followPlatform"
                            ) {
                                withAnimation(KinoTheme.Motion.pillGlide) {
                                    selectedFollowPlatform = plat.id
                                }
                            }
                        }
                    }
                }
            }

            if let err = angelError {
                angelErrorCard(err)
            }

            LazyVGrid(columns: roomGridColumns, spacing: 12) {
                ForEach(filteredFollowedStreamers) { streamer in
                    followedStreamerCard(streamer)
                }
            }
        }
    }

    private func followedStreamerCard(_ streamer: FollowedLiveStreamer) -> some View {
        let liveState = followLiveStatus[streamer.id]
        return VStack(alignment: .leading, spacing: 7) {
            Button {
                Task { await openFollowedStreamer(streamer) }
            } label: {
                ZStack {
                    KinoPosterImage(
                        urlString: streamer.roomCover.isEmpty ? streamer.userHeadImg : streamer.roomCover,
                        cornerRadius: KinoTheme.Radius.small,
                        placeholderIcon: "play.tv"
                    )
                    .aspectRatio(16 / 9, contentMode: .fill)
                    .clipped()

                    VStack {
                        HStack {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(liveState == false ? KinoTheme.Palette.textTertiary : KinoTheme.Palette.liveRed)
                                    .frame(width: 5.5, height: 5.5)
                                Text(streamer.platformName)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Color.white)
                            }
                            .padding(.horizontal, 7.5)
                            .padding(.vertical, 3.5)
                            .background(Color.black.opacity(0.72), in: Capsule())
                            .overlay {
                                Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
                            }

                            Spacer()

                            if let liveState {
                                Text(liveState ? "直播中" : "未开播")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(liveState ? KinoTheme.Palette.onlineGreen : Color.white.opacity(0.84))
                                    .padding(.horizontal, 7.5)
                                    .padding(.vertical, 3.5)
                                    .background(Color.black.opacity(0.72), in: Capsule())
                                    .overlay {
                                        Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
                                    }
                            }
                        }
                        .padding(7)
                        Spacer()
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: KinoTheme.Radius.small, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: KinoTheme.Radius.small, style: .continuous)
                        .strokeBorder(
                            liveState == true ? KinoTheme.Palette.amberStroke : KinoTheme.Palette.hairline,
                            lineWidth: liveState == true ? 0.8 : 0.5
                        )
                }
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))

            HStack(spacing: 6) {
                Button {
                    Task { await openFollowedStreamer(streamer) }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(streamer.roomTitle.isEmpty ? streamer.userName : streamer.roomTitle)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            if !streamer.userHeadImg.isEmpty {
                                KinoPosterImage(
                                    urlString: streamer.userHeadImg,
                                    cornerRadius: 9,
                                    placeholderIcon: "person.fill",
                                    maxPixelSize: 160
                                )
                                .frame(width: 18, height: 18)
                                .clipShape(Circle())
                            }
                            Text(streamer.userName)
                                .font(KinoTheme.Typography.meta)
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)

                Button {
                    KinoHaptics.shared.soft()
                    withAnimation(KinoTheme.Motion.standard) {
                        container.store.removeFollowedLiveStreamer(id: streamer.id)
                    }
                } label: {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.liveRed)
                        .frame(width: 30, height: 30)
                        .kinoGlassCard(cornerRadius: 15, tintOpacity: 0.55)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("取消关注")
            }
        }
    }

    // MARK: - Mode 1: Angel Live Platform Plugins

    @ViewBuilder
    private var angelLiveSection: some View {
        if enabledPlugins.isEmpty {
            angelLiveOnboardingCard
        } else {
            angelPlatformPills
            angelSearchBar
            if !isAngelSearchActive {
                angelCategoryStrips
            }
            if let err = angelError {
                angelErrorCard(err)
            }
            angelRoomGridSection
        }
    }

    private var angelLiveOnboardingCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("尚未配置平台直播插件")
                .font(KinoTheme.Typography.sectionTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)

            HStack(spacing: 10) {
                KinoAmberButton("配置插件", icon: "puzzlepiece.extension.fill") {
                    showingAngelConfig = true
                }
                KinoGlassButton("同步备份", icon: "square.and.arrow.down") {
                    showingSyncBackup = true
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.68)
    }

    private var angelPlatformPills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(enabledPlugins) { plugin in
                    KinoFilterPill(
                        title: plugin.platformName,
                        icon: platformIcon(for: plugin.platform),
                        isSelected: activePlugin?.key == plugin.key,
                        namespace: platformNamespace,
                        matchID: "angelPlatform"
                    ) {
                        guard selectedPluginKey != plugin.key else { return }
                        KinoHaptics.shared.selection()
                        selectedPluginKey = plugin.key
                        isAngelSearchActive = false
                        angelSearchKeyword = ""
                        angelError = nil
                        // React immediately: drop the previous platform's rooms; cached rooms of the new platform
                        // appear as soon as its categories resolve (usually from cache, i.e. instantly).
                        rooms = []
                        categories = []
                        isLoadingRooms = true
                        Task { await reloadCurrentAngelPlugin(forceSyncCategories: false) }
                    }
                }
            }
        }
    }

    private var angelSearchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(KinoTheme.Palette.textSecondary)

            TextField("搜索 \(activePlugin?.platformName ?? "当前平台") 主播或直播间…", text: $angelSearchKeyword)
                .font(KinoTheme.Typography.body)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .submitLabel(.search)
                .onSubmit {
                    Task { await executeAngelSearch() }
                }

            if !angelSearchKeyword.isEmpty || isAngelSearchActive {
                Button {
                    KinoHaptics.shared.soft()
                    angelSearchKeyword = ""
                    isAngelSearchActive = false
                    Task { await loadAngelRooms(page: 1, append: false) }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                }
                .buttonStyle(.plain)
            }

            if !angelSearchKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    Task { await executeAngelSearch() }
                } label: {
                    Text("搜索")
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(KinoTheme.Palette.amberBright)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(KinoTheme.Palette.amberGlow, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.64)
    }

    @ViewBuilder
    private var angelCategoryStrips: some View {
        if isLoadingCategories && categories.isEmpty {
            HStack(spacing: 8) {
                KinoIrisLoader()
                    .tint(KinoTheme.Palette.amber)
                    .scaleEffect(0.85)
                Text("加载分区…")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
            }
            .padding(.vertical, 4)
        } else if !categories.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(categories) { cat in
                            let isSelected = activeCategory?.id == cat.id
                            Button {
                                KinoHaptics.shared.selection()
                                selectedCategoryId = cat.id
                                selectedSubCategoryId = cat.subList.first?.id ?? cat.id
                                Task { await loadAngelRooms(page: 1, append: false) }
                            } label: {
                                Text(cat.title)
                                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.58, highlighted: isSelected)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if let subs = activeCategory?.subList, subs.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(subs) { sub in
                                let isSubSelected = selectedSubCategoryId == sub.id
                                Button {
                                    KinoHaptics.shared.selection()
                                    selectedSubCategoryId = sub.id
                                    Task { await loadAngelRooms(page: 1, append: false) }
                                } label: {
                                    Text(sub.title)
                                        .font(.system(size: 11.5, weight: isSubSelected ? .semibold : .regular))
                                        .foregroundStyle(isSubSelected ? KinoTheme.Palette.textPrimary : KinoTheme.Palette.textTertiary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background {
                                            Capsule()
                                                .fill(isSubSelected ? Color.white.opacity(0.10) : Color.clear)
                                        }
                                        .overlay {
                                            Capsule()
                                                .strokeBorder(isSubSelected ? KinoTheme.Palette.hairlineStrong : KinoTheme.Palette.hairline.opacity(0.6), lineWidth: 0.5)
                                        }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    private func angelErrorCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(KinoTheme.Palette.amber)
                Text(message)
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
            }
            HStack(spacing: 10) {
                if message.contains("Cookie") || message.contains("登录") {
                    KinoAmberButton("配置 Cookie", icon: "key.fill") {
                        showingAngelConfig = true
                    }
                }
                KinoGlassButton("重试", icon: "arrow.clockwise") {
                    Task {
                        if mode == .following {
                            await refreshFollowedLiveStatuses()
                        } else {
                            await reloadCurrentAngelPlugin(forceSyncCategories: false)
                        }
                    }
                }
            }
        }
        .padding(14)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72, highlighted: true)
    }

    private var angelRoomGridSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            let subTitle = activeCategory?.subList.first(where: { $0.id == selectedSubCategoryId })?.title
            let sectionTitle = isAngelSearchActive
                ? "搜索：\(angelSearchKeyword)"
                : (subTitle ?? activePlugin?.platformName ?? "热门直播")

            KinoSectionHeader(sectionTitle)

            if isLoadingRooms && rooms.isEmpty {
                LazyVGrid(columns: roomGridColumns, spacing: 12) {
                    ForEach(0..<(horizontalSizeClass == .regular ? 6 : 4), id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 8) {
                            RoundedRectangle(cornerRadius: KinoTheme.Radius.small, style: .continuous)
                                .fill(KinoTheme.Palette.surfaceElevated.opacity(0.65))
                                .aspectRatio(16 / 9, contentMode: .fit)
                                .kinoShimmer()
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.white.opacity(0.08))
                                .frame(height: 14)
                                .kinoShimmer()
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.white.opacity(0.04))
                                .frame(width: 90, height: 11)
                        }
                    }
                }
            } else if rooms.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "tv.slash")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                    Text(isAngelSearchActive ? "未找到相关直播间" : "暂无开播房间")
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.62)
            } else {
                LazyVGrid(columns: roomGridColumns, spacing: 12) {
                    ForEach(rooms) { room in
                        liveRoomCard(room)
                    }
                }

                if hasMoreRooms && !isAngelSearchActive {
                    HStack {
                        Spacer()
                        KinoGlassButton(
                            isLoadingMoreRooms ? "加载中…" : "加载更多",
                            icon: isLoadingMoreRooms ? "arrow.triangle.2.circlepath" : "chevron.down"
                        ) {
                            Task { await loadAngelRooms(page: roomPage + 1, append: true) }
                        }
                        .disabled(isLoadingMoreRooms)
                        Spacer()
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    private func liveRoomCard(_ room: AngelLiveRoom) -> some View {
        let isFollowed = container.store.isLiveStreamerFollowed(platform: room.platform, roomId: room.roomId)
        return VStack(alignment: .leading, spacing: 7) {
            Button {
                Task { await openAngelLiveRoom(room) }
            } label: {
                ZStack {
                    KinoPosterImage(
                        urlString: room.roomCover,
                        cornerRadius: KinoTheme.Radius.small,
                        placeholderIcon: "play.tv"
                    )
                    .aspectRatio(16 / 9, contentMode: .fill)
                    .clipped()

                    VStack {
                        HStack {
                            HStack(spacing: 4) {
                                // Static crisp dot inside dense live-room grids (avoids 20+ concurrent infinite CoreAnimation loops during scroll).
                                Circle()
                                    .fill(KinoTheme.Palette.liveRed)
                                    .frame(width: 5.5, height: 5.5)
                                Text("LIVE")
                                    .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                    .foregroundStyle(Color.white)
                            }
                            .padding(.horizontal, 7.5)
                            .padding(.vertical, 3.5)
                            .background(Color.black.opacity(0.72), in: Capsule())
                            .overlay {
                                Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
                            }

                            Spacer()

                            if let watched = room.liveWatchedCount, !watched.isEmpty {
                                HStack(spacing: 3) {
                                    Image(systemName: "flame.fill")
                                        .font(.system(size: 8.5))
                                        .foregroundStyle(KinoTheme.Palette.amber)
                                    Text(watched)
                                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(Color.white)
                                }
                                .padding(.horizontal, 7.5)
                                .padding(.vertical, 3.5)
                                .background(Color.black.opacity(0.72), in: Capsule())
                                .overlay {
                                    Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
                                }
                            }
                        }
                        .padding(7)

                        Spacer()
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: KinoTheme.Radius.small, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: KinoTheme.Radius.small, style: .continuous)
                        .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.5)
                }
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))

            HStack(spacing: 6) {
                Button {
                    Task { await openAngelLiveRoom(room) }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(room.roomTitle)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            if !room.userHeadImg.isEmpty {
                                KinoPosterImage(
                                    urlString: room.userHeadImg,
                                    cornerRadius: 9,
                                    placeholderIcon: "person.fill",
                                    maxPixelSize: 160
                                )
                                .frame(width: 18, height: 18)
                                .clipShape(Circle())
                            } else {
                                Circle()
                                    .fill(KinoTheme.Palette.surfaceElevated)
                                    .frame(width: 18, height: 18)
                                    .overlay {
                                        Image(systemName: "person.fill")
                                            .font(.system(size: 9))
                                            .foregroundStyle(KinoTheme.Palette.textTertiary)
                                    }
                            }

                            Text(room.userName)
                                .font(KinoTheme.Typography.meta)
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)

                Button {
                    KinoHaptics.shared.selection()
                    _ = container.store.toggleFollowLiveStreamer(room)
                } label: {
                    Image(systemName: isFollowed ? "heart.fill" : "heart")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(isFollowed ? KinoTheme.Palette.liveRed : KinoTheme.Palette.textTertiary)
                        .frame(width: 30, height: 30)
                        .kinoGlassCard(cornerRadius: 15, tintOpacity: 0.52, highlighted: isFollowed)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isFollowed ? "取消关注" : "关注主播")
            }
        }
    }

    // MARK: - Mode 2: IPTV Channels

    @ViewBuilder
    private var iptvSection: some View {
        if enabledIPTVSources.isEmpty {
            iptvOnboardingCard
        } else {
            iptvSourceStrip
            iptvSearchBar
            iptvGroupPills
            if let err = iptvError ?? container.iptvService.lastError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(KinoTheme.Palette.amber)
                    Text(err)
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Spacer()
                }
                .padding(12)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.72, highlighted: true)
            }
            iptvChannelListSection
        }
    }

    private var iptvOnboardingCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("尚未添加 IPTV 直播源")
                .font(KinoTheme.Typography.sectionTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)

            HStack(spacing: 10) {
                KinoAmberButton("添加直播源", icon: "plus.circle.fill") {
                    showingIPTVManager = true
                }
                KinoGlassButton("同步备份", icon: "square.and.arrow.down") {
                    showingSyncBackup = true
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.68)
    }

    private var iptvSourceStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(enabledIPTVSources) { src in
                    let active = selectedIPTVSourceId == src.id
                    Button {
                        KinoHaptics.shared.selection()
                        selectedIPTVSourceId = src.id
                        selectedIPTVGroup = "__ALL__"
                        Task { await reloadActiveIPTVSource(force: false) }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: src.origin == .local ? "doc.text" : "dot.radiowaves.left.and.right")
                                .font(.system(size: 11.5))
                            Text(src.name)
                                .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                        }
                        .foregroundStyle(active ? KinoTheme.Palette.textPrimary : KinoTheme.Palette.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: active ? 0.76 : 0.58, highlighted: active)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var iptvSearchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13.5))
                .foregroundStyle(KinoTheme.Palette.textSecondary)

            TextField("筛选频道…", text: $iptvSearchKeyword)
                .font(KinoTheme.Typography.body)
                .foregroundStyle(KinoTheme.Palette.textPrimary)

            if !iptvSearchKeyword.isEmpty {
                Button {
                    iptvSearchKeyword = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.64)
    }

    private var iptvGroupPills: some View {
        let groups = container.iptvService.activeData?.groups ?? []
        let favCount = container.store.liveFavorites.count

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                KinoFilterPill(
                    title: favCount > 0 ? "收藏 (\(favCount))" : "收藏",
                    icon: "star.fill",
                    isSelected: selectedIPTVGroup == "__FAV__",
                    namespace: groupNamespace,
                    matchID: "iptvGroup"
                ) {
                    selectedIPTVGroup = "__FAV__"
                }

                KinoFilterPill(
                    title: "全部",
                    isSelected: selectedIPTVGroup == "__ALL__",
                    namespace: groupNamespace,
                    matchID: "iptvGroup"
                ) {
                    selectedIPTVGroup = "__ALL__"
                }

                ForEach(groups, id: \.self) { group in
                    KinoFilterPill(
                        title: group,
                        isSelected: selectedIPTVGroup == group,
                        namespace: groupNamespace,
                        matchID: "iptvGroup"
                    ) {
                        selectedIPTVGroup = group
                    }
                }
            }
        }
    }

    private var filteredIPTVChannels: [LiveChannel] {
        let query = iptvSearchKeyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if selectedIPTVGroup == "__FAV__" {
            let favChannels = container.store.liveFavorites.map { fav in
                LiveChannel(
                    id: fav.id,
                    name: fav.channelName,
                    group: fav.group,
                    logo: fav.logo,
                    lines: fav.lines
                )
            }
            guard !query.isEmpty else { return favChannels }
            return favChannels.filter {
                $0.name.lowercased().contains(query) || $0.group.lowercased().contains(query)
            }
        }

        let base = container.iptvService.activeData?.channels ?? []
        return base.filter { ch in
            let matchesGroup = selectedIPTVGroup == "__ALL__" || ch.group == selectedIPTVGroup
            let matchesQuery = query.isEmpty
                || ch.name.lowercased().contains(query)
                || ch.group.lowercased().contains(query)
            return matchesGroup && matchesQuery
        }
    }

    private var iptvChannelListSection: some View {
        let channels = filteredIPTVChannels

        return VStack(alignment: .leading, spacing: 10) {
            KinoSectionHeader(
                selectedIPTVGroup == "__FAV__" ? "收藏频道" : (selectedIPTVGroup == "__ALL__" ? "全部频道" : selectedIPTVGroup)
            )

            if container.iptvService.isLoading && channels.isEmpty {
                HStack(spacing: 10) {
                    KinoIrisLoader().tint(KinoTheme.Palette.amber)
                    Text("加载频道中…")
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 32)
            } else if channels.isEmpty {
                Text(selectedIPTVGroup == "__FAV__" ? "暂无收藏频道" : "暂无匹配频道")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.62)
            } else {
                LazyVGrid(columns: iptvGridColumns, spacing: 10) {
                    ForEach(channels) { channel in
                        iptvChannelRow(channel)
                    }
                }
            }
        }
    }

    private func iptvChannelRow(_ channel: LiveChannel) -> some View {
        let sourceId = container.iptvService.activeData?.sourceId ?? selectedIPTVSourceId
        let sourceName = container.iptvService.activeData?.sourceName ?? "IPTV"
        let isFav = container.store.isLiveFavorited(sourceId: sourceId, channelName: channel.name)
        let epg = container.iptvService.activeEPG.currentAndNext(for: channel)

        return HStack(spacing: 12) {
            Button {
                openIPTVChannel(channel, sourceId: sourceId, sourceName: sourceName, epgNow: epg?.current?.title)
            } label: {
                HStack(spacing: 12) {
                    if let logo = channel.logo, !logo.isEmpty {
                        KinoPosterImage(urlString: logo, cornerRadius: 9, placeholderIcon: "tv", maxPixelSize: 160)
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(KinoTheme.Palette.surfaceElevated)
                            .frame(width: 44, height: 44)
                            .overlay {
                                Text(String(channel.name.prefix(2)))
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(KinoTheme.Palette.amberBright)
                            }
                            .overlay {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.5)
                            }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(channel.name)
                                .font(KinoTheme.Typography.cardTitle)
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                                .lineLimit(1)

                            if channel.lines.count > 1 {
                                KinoTelemetryBadge("\(channel.lines.count)线", tone: .amber)
                            }
                        }

                        if let current = epg?.current {
                            let progress = min(1, max(0.03, current.progress(at: Date())))
                            Text(current.title)
                                .font(KinoTheme.Typography.micro)
                                .foregroundStyle(KinoTheme.Palette.amberBright)
                                .lineLimit(1)
                            ZStack(alignment: .leading) {
                                Capsule().fill(KinoTheme.Palette.surfaceElevated)
                                Capsule()
                                    .fill(KinoTheme.Palette.amber)
                                    .scaleEffect(x: progress, y: 1, anchor: .leading)
                            }
                            .frame(height: 2.5)
                        } else {
                            Text(channel.group)
                                .font(KinoTheme.Typography.micro)
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)
                }
            }
            .buttonStyle(.plain)

            Button {
                KinoHaptics.shared.selection()
                if selectedIPTVGroup == "__FAV__" {
                    container.store.removeLiveFavorite(id: channel.id)
                } else {
                    _ = container.store.toggleLiveFavorite(channel: channel, sourceId: sourceId, sourceName: sourceName)
                }
            } label: {
                Image(systemName: isFav || selectedIPTVGroup == "__FAV__" ? "star.fill" : "star")
                    .font(.system(size: 15))
                    .foregroundStyle(isFav || selectedIPTVGroup == "__FAV__" ? KinoTheme.Palette.amber : KinoTheme.Palette.textTertiary)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.65)
    }

    // MARK: - Actions & Loaders

    private func reconcileSelections() {
        if enabledPlugins.first(where: { $0.key == selectedPluginKey }) == nil {
            selectedPluginKey = enabledPlugins.first?.key ?? ""
        }
        if enabledIPTVSources.first(where: { $0.id == selectedIPTVSourceId }) == nil {
            if let lastId = container.store.lastLiveSourceId,
               enabledIPTVSources.contains(where: { $0.id == lastId }) {
                selectedIPTVSourceId = lastId
            } else {
                selectedIPTVSourceId = enabledIPTVSources.first?.id ?? ""
            }
        }
    }

    private func resolvedPluginKey(for streamer: FollowedLiveStreamer) -> String {
        if enabledPlugins.contains(where: { $0.key == streamer.pluginKey }) {
            return streamer.pluginKey
        }
        if let matched = enabledPlugins.first(where: { $0.platform.lowercased() == streamer.platform.lowercased() }) {
            return matched.key
        }
        return streamer.pluginKey
    }

    private func refreshFollowedLiveStatuses() async {
        let targets = followedStreamers
        guard !targets.isEmpty else { return }
        isRefreshingFollowed = true
        defer { isRefreshingFollowed = false }

        for streamer in targets {
            let pKey = resolvedPluginKey(for: streamer)
            let snap = await container.angelLiveManager.fetchFollowedRoomSnapshot(
                pluginKey: pKey,
                roomId: streamer.roomId,
                userId: streamer.userId,
                userName: streamer.userName
            )
            if let isLive = snap.isLive {
                followLiveStatus[streamer.id] = isLive
            }
            if let fresh = snap.room {
                container.store.updateFollowedStreamerSnapshot(from: fresh)
            }
        }
    }

    private func openFollowedStreamer(_ streamer: FollowedLiveStreamer) async {
        let pKey = resolvedPluginKey(for: streamer)
        let room = streamer.asAngelLiveRoom(resolvedPluginKey: pKey)
        await openAngelLiveRoom(room)
    }

    private func reloadCurrentAngelPlugin(forceSyncCategories: Bool) async {
        guard let plugin = activePlugin else {
            categories = []
            rooms = []
            isLoadingRooms = false
            return
        }
        if forceSyncCategories {
            container.angelLiveManager.invalidateCategoryCache(pluginKey: plugin.key)
            try? await container.angelLiveManager.syncSource(id: plugin.sourceId, force: false)
        }

        isLoadingCategories = true
        angelError = nil

        do {
            let loadedCats = try await container.angelLiveManager.getCategories(pluginKey: plugin.key)
            // The user may have switched platform meanwhile: never let a stale answer overwrite the new one.
            guard activePlugin?.key == plugin.key else { return }
            isLoadingCategories = false
            categories = loadedCats
            if let firstCat = loadedCats.first {
                selectedCategoryId = firstCat.id
                selectedSubCategoryId = firstCat.subList.first?.id ?? firstCat.id
                await loadAngelRooms(page: 1, append: false)
            } else {
                rooms = []
                isLoadingRooms = false
            }
        } catch {
            guard activePlugin?.key == plugin.key else { return }
            isLoadingCategories = false
            isLoadingRooms = false
            angelError = error.localizedDescription
            categories = []
            rooms = []
        }
        prewarmOtherPlatformsIfNeeded()
    }

    private func roomCacheKey(pluginKey: String, categoryId: String) -> String {
        "\(pluginKey)|\(categoryId)"
    }

    private var currentRoomCategoryId: String {
        selectedSubCategoryId.isEmpty ? selectedCategoryId : selectedSubCategoryId
    }

    private func loadAngelRooms(page: Int, append: Bool) async {
        guard let plugin = activePlugin else { return }
        let catId = currentRoomCategoryId
        guard !catId.isEmpty else {
            isLoadingRooms = false
            return
        }
        let cacheKey = roomCacheKey(pluginKey: plugin.key, categoryId: catId)
        let cached = roomCache[cacheKey] ?? []

        if append {
            isLoadingMoreRooms = true
        } else {
            angelError = nil
            rooms = cached
            isLoadingRooms = cached.isEmpty
        }

        do {
            let fetched = try await container.angelLiveManager.getRooms(
                pluginKey: plugin.key,
                categoryId: catId,
                parentId: selectedCategoryId,
                page: page
            )
            guard activePlugin?.key == plugin.key, currentRoomCategoryId == catId else { return }
            if append {
                var existingIds = Set(rooms.map(\.id))
                let fresh = fetched.filter { existingIds.insert($0.id).inserted }
                rooms.append(contentsOf: fresh)
                hasMoreRooms = !fresh.isEmpty
                isLoadingMoreRooms = false
            } else {
                rooms = fetched
                roomCache[cacheKey] = fetched
                hasMoreRooms = fetched.count >= 12
                isLoadingRooms = false
            }
            roomPage = page
        } catch {
            guard activePlugin?.key == plugin.key, currentRoomCategoryId == catId else { return }
            isLoadingRooms = false
            isLoadingMoreRooms = false
            // Keep showing cached rooms on a refresh failure; only surface the error when nothing is on screen.
            if rooms.isEmpty {
                angelError = error.localizedDescription
            }
        }
    }

    /// After the first platform is on screen, quietly load the other platforms' categories and first page,
    /// one at a time, so a later switch shows content immediately.
    private func prewarmOtherPlatformsIfNeeded() {
        guard !didPrewarmPlatforms else { return }
        didPrewarmPlatforms = true
        let others = Array(enabledPlugins.filter { $0.key != activePlugin?.key }.prefix(4))
        guard !others.isEmpty else { return }
        let manager = container.angelLiveManager
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            for plugin in others {
                guard let cats = try? await manager.getCategories(pluginKey: plugin.key),
                      let first = cats.first else { continue }
                let catId = first.subList.first?.id ?? first.id
                let key = roomCacheKey(pluginKey: plugin.key, categoryId: catId)
                guard roomCache[key] == nil else { continue }
                if let fetched = try? await manager.getRooms(
                    pluginKey: plugin.key,
                    categoryId: catId,
                    parentId: first.id,
                    page: 1
                ), !fetched.isEmpty {
                    roomCache[key] = fetched
                }
            }
        }
    }

    private func executeAngelSearch() async {
        guard let plugin = activePlugin else { return }
        let kw = angelSearchKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else {
            isAngelSearchActive = false
            await loadAngelRooms(page: 1, append: false)
            return
        }

        isAngelSearchActive = true
        isLoadingRooms = true
        angelError = nil
        defer { isLoadingRooms = false }

        do {
            rooms = try await container.angelLiveManager.searchRooms(pluginKey: plugin.key, keyword: kw, page: 1)
            hasMoreRooms = false
        } catch {
            angelError = error.localizedDescription
            rooms = []
        }
    }

    private func openAngelLiveRoom(_ room: AngelLiveRoom) async {
        guard resolvingRoomTitle == nil else { return }
        KinoHaptics.shared.tap()
        resolvingRoomTitle = room.roomTitle.isEmpty ? room.userName : room.roomTitle
        angelError = nil
        defer { resolvingRoomTitle = nil }

        do {
            let routes = try await container.angelLiveManager.getPlayback(
                pluginKey: room.pluginKey,
                roomId: room.roomId,
                userId: room.userId
            )
            guard let firstRoute = routes.first,
                  let firstQuality = firstRoute.qualitys.first,
                  let streamURL = URL(string: firstQuality.url) else {
                throw AngelLiveError.emptyPlaybackRoutes
            }

            if container.store.isLiveStreamerFollowed(platform: room.platform, roomId: room.roomId) {
                container.store.updateFollowedStreamerSnapshot(from: room)
            }

            let preferredEngine: PlayerEnginePreference =
                firstQuality.url.lowercased().contains(".flv") ? .ffmpeg : .auto

            let request = PlaybackMediaRequest(
                id: "angel::\(room.pluginKey)::\(room.roomId)",
                title: room.roomTitle,
                subtitle: "\(room.platformName) · \(room.userName) · \(firstQuality.title)",
                url: streamURL,
                headers: firstQuality.headers ?? [:],
                isLive: true,
                preferredEngine: preferredEngine,
                liveContext: .angelLive(
                    pluginKey: room.pluginKey,
                    platform: room.platform,
                    platformName: room.platformName,
                    roomId: room.roomId,
                    userId: room.userId,
                    anchorName: room.userName,
                    routes: routes,
                    activeRouteIndex: 0,
                    activeQualityIndex: 0
                )
            )
            container.presentPlayer(request: request)
        } catch {
            KinoHaptics.shared.error()
            angelError = error.localizedDescription
        }
    }

    private func reloadActiveIPTVSource(force: Bool) async {
        guard !selectedIPTVSourceId.isEmpty else { return }
        iptvError = nil
        do {
            _ = try await container.iptvService.loadSource(id: selectedIPTVSourceId, force: force)
        } catch {
            iptvError = error.localizedDescription
        }
    }

    private func openIPTVChannel(
        _ channel: LiveChannel,
        sourceId: String,
        sourceName: String,
        epgNow: String?
    ) {
        guard let firstLine = channel.lines.first,
              let url = URL(string: firstLine.url) else {
            KinoHaptics.shared.error()
            iptvError = "频道「\(channel.name)」播放地址无效"
            return
        }

        container.store.selectLastLiveChannel(channel.id)
        let subParts = [sourceName, channel.group, epgNow].compactMap { $0 }.filter { !$0.isEmpty }
        let request = PlaybackMediaRequest(
            id: "iptv::\(sourceId)::\(channel.id)",
            title: channel.name,
            subtitle: subParts.joined(separator: " · "),
            url: url,
            headers: firstLine.headers ?? [:],
            isLive: true,
            preferredEngine: firstLine.url.lowercased().contains(".flv") ? .ffmpeg : .auto,
            liveContext: .iptv(
                sourceId: sourceId,
                sourceName: sourceName,
                channelId: channel.id,
                channelName: channel.name,
                group: channel.group,
                lines: channel.lines,
                activeLineIndex: 0,
                epgNowTitle: epgNow
            )
        )
        container.presentPlayer(request: request)
    }

    private func platformIcon(for platform: String) -> String {
        switch platform.lowercased() {
        case "bilibili": return "play.tv"
        case "douyin": return "music.note.tv"
        case "douyu": return "flame"
        case "huya": return "bolt.fill"
        default: return "dot.radiowaves.left.and.right"
        }
    }
}

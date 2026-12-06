import SwiftUI

/// Live Center (直播中心) — Phase 3 full production implementation:
/// 1. Angel Live Platform Plugins (Bilibili / Douyin / Douyu / Huya) running natively via JavaScriptCore
///    with category & sub-category pills, inline live search, 16:9 adaptive room grid, multi-CDN/quality playback & WebSocket danmu.
/// 2. IPTV Channels (M3U / M3U8 / TVBox TXT) with group pills, favorites, live EPG now/next preview & multi-line playback.
struct LiveView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    enum LiveMode: String, CaseIterable, Identifiable {
        case platforms = "平台直播"
        case iptv = "IPTV 频道"
        var id: String { rawValue }
    }

    @State private var mode: LiveMode = .platforms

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

    @Namespace private var modeNamespace
    @Namespace private var platformNamespace
    @Namespace private var groupNamespace

    private var enabledPlugins: [AngelLivePluginMeta] {
        container.store.enabledAngelLivePlugins
    }

    private var activePlugin: AngelLivePluginMeta? {
        enabledPlugins.first { $0.key == selectedPluginKey } ?? enabledPlugins.first
    }

    private var activeCategory: AngelLiveCategory? {
        categories.first { $0.id == selectedCategoryId } ?? categories.first
    }

    private var enabledIPTVSources: [LiveSourceItem] {
        container.store.liveSources.filter(\.enabled)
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
                VStack(alignment: .leading, spacing: KinoTheme.Spacing.lg) {
                    headerAndModeSwitcher

                    if mode == .platforms {
                        angelLiveSection
                    } else {
                        iptvSection
                    }
                }
                .padding(.horizontal, KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular))
                .padding(.top, 12)
                .padding(.bottom, horizontalSizeClass == .regular ? 36 : KinoTheme.Spacing.floatingDockClearance)
            }
            .readViewportWidth($viewportWidth)
            .refreshable {
                if mode == .platforms {
                    await reloadCurrentAngelPlugin(forceSyncCategories: true)
                } else {
                    await reloadActiveIPTVSource(force: true)
                }
            }
            .background(ObsidianBackdrop(accentIntensity: 0.78))
            .toolbar(.hidden, for: .navigationBar)

            // Resolving live stream overlay pill
            if let resolvingTitle = resolvingRoomTitle {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        ProgressView()
                            .tint(KinoTheme.Palette.amber)
                        Text("正在解析「\(resolvingTitle)」高清线路…")
                            .font(KinoTheme.Typography.metaMedium)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.88, highlighted: true)
                    .padding(.bottom, horizontalSizeClass == .regular ? 34 : 114)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .sheet(isPresented: $showingAngelConfig) {
            AngelLiveConfigSheet()
                .environmentObject(container)
        }
        .sheet(isPresented: $showingIPTVManager) {
            IPTVSourceManagerSheet()
                .environmentObject(container)
        }
        .sheet(isPresented: $showingSyncBackup) {
            SyncAndBackupSheet()
                .environmentObject(container)
        }
        .task(id: container.storeRevision) {
            reconcileSelections()
            if mode == .platforms && rooms.isEmpty && activePlugin != nil && !isLoadingCategories && !isLoadingRooms {
                await reloadCurrentAngelPlugin(forceSyncCategories: false)
            } else if mode == .iptv && container.iptvService.activeData == nil && !selectedIPTVSourceId.isEmpty {
                await reloadActiveIPTVSource(force: false)
            }
        }
        .onChange(of: mode) { newMode in
            reconcileSelections()
            Task {
                if newMode == .platforms {
                    if rooms.isEmpty && activePlugin != nil {
                        await reloadCurrentAngelPlugin(forceSyncCategories: false)
                    }
                } else {
                    if container.iptvService.activeData?.sourceId != selectedIPTVSourceId && !selectedIPTVSourceId.isEmpty {
                        await reloadActiveIPTVSource(force: false)
                    }
                }
            }
        }
    }

    // MARK: - Header & Mode Switcher

    private var headerAndModeSwitcher: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("直播中心")
                        .font(KinoTheme.Typography.pageTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Text(mode == .platforms ? "Angel Live 端侧插件 · 实时 WebSocket 弹幕" : "IPTV M3U/TXT · 多线秒切与 EPG")
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }

                Spacer(minLength: 6)

                Button {
                    KinoHaptics.shared.tap()
                    if mode == .platforms {
                        showingAngelConfig = true
                    } else {
                        showingIPTVManager = true
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: mode == .platforms ? "puzzlepiece.extension" : "antenna.radiowaves.left.and.right")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(mode == .platforms ? "插件配置" : "直播源")
                            .font(KinoTheme.Typography.metaMedium)
                    }
                    .foregroundStyle(KinoTheme.Palette.amberBright)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.72, highlighted: true)
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
            }

            // Obsidian Glass Segmented Mode Switcher
            HStack(spacing: 4) {
                ForEach(LiveMode.allCases) { item in
                    let isSelected = mode == item
                    Button {
                        KinoHaptics.shared.selection()
                        withAnimation(KinoTheme.Motion.pillGlide) {
                            mode = item
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(item.rawValue)
                                .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                            if item == .platforms && !enabledPlugins.isEmpty {
                                Text("\(enabledPlugins.count)")
                                    .font(KinoTheme.Typography.micro.monospacedDigit())
                                    .foregroundStyle(isSelected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textTertiary)
                            } else if item == .iptv && !enabledIPTVSources.isEmpty {
                                Text("\(enabledIPTVSources.count)")
                                    .font(KinoTheme.Typography.micro.monospacedDigit())
                                    .foregroundStyle(isSelected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textTertiary)
                            }
                        }
                        .foregroundStyle(isSelected ? KinoTheme.Palette.textPrimary : KinoTheme.Palette.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(KinoTheme.Palette.surfaceElevated)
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
            .kinoGlassCard(cornerRadius: 13, tintOpacity: 0.66)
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
        KinoAmbientGlowCard(accent: KinoTheme.Palette.liveRed) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    KinoTelemetryBadge("ANGEL LIVE · JSCORE", tone: .live, showDot: true)
                    Spacer()
                    KinoTelemetryBadge("零 JIT 原生沙盒", tone: .amber)
                }

                Text("接入平台直播插件生态")
                    .font(KinoTheme.Typography.sectionTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)

                Text("原生运行与桌面端完全一致的 Angel Live 插件仓库（哔哩哔哩、抖音、斗鱼、虎牙），支持 SHA-256 校验、ZIP 热更新、多 CDN/画质秒切与 WebSocket 实时弹幕。")
                    .font(KinoTheme.Typography.body)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .lineSpacing(3)

                HStack(spacing: 10) {
                    KinoAmberButton("配置插件仓库", icon: "puzzlepiece.extension.fill") {
                        showingAngelConfig = true
                    }
                    KinoGlassButton("导入桌面端备份", icon: "square.and.arrow.down") {
                        showingSyncBackup = true
                    }
                }
            }
            .padding(18)
        }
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
                        selectedPluginKey = plugin.key
                        isAngelSearchActive = false
                        angelSearchKeyword = ""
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
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.68)
    }

    @ViewBuilder
    private var angelCategoryStrips: some View {
        if isLoadingCategories && categories.isEmpty {
            HStack(spacing: 8) {
                ProgressView()
                    .tint(KinoTheme.Palette.amber)
                    .scaleEffect(0.85)
                Text("正在从插件加载分区目录…")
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
                                    .background {
                                        Capsule()
                                            .fill(isSelected ? KinoTheme.Palette.amberGlow : KinoTheme.Palette.surface)
                                    }
                                    .overlay {
                                        Capsule()
                                            .strokeBorder(isSelected ? KinoTheme.Palette.amberStroke : KinoTheme.Palette.hairline, lineWidth: 0.5)
                                    }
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
                                                .fill(isSubSelected ? KinoTheme.Palette.surfaceElevated : Color.clear)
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
                    KinoAmberButton("配置平台 Cookie", icon: "key.fill") {
                        showingAngelConfig = true
                    }
                }
                KinoGlassButton("重试", icon: "arrow.clockwise") {
                    Task { await reloadCurrentAngelPlugin(forceSyncCategories: false) }
                }
            }
        }
        .padding(14)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.78, highlighted: true)
    }

    private var angelRoomGridSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            let subTitle = activeCategory?.subList.first(where: { $0.id == selectedSubCategoryId })?.title
            let sectionTitle = isAngelSearchActive
                ? "搜索结果：\(angelSearchKeyword)"
                : (subTitle ?? activePlugin?.platformName ?? "热门直播间")

            KinoSectionHeader(
                sectionTitle,
                badge: isLoadingRooms ? "加载中…" : "\(rooms.count) 间"
            )

            if isLoadingRooms && rooms.isEmpty {
                LazyVGrid(columns: roomGridColumns, spacing: 12) {
                    ForEach(0..<(horizontalSizeClass == .regular ? 6 : 4), id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 8) {
                            RoundedRectangle(cornerRadius: KinoTheme.Radius.small, style: .continuous)
                                .fill(KinoTheme.Palette.surfaceElevated)
                                .aspectRatio(16 / 9, contentMode: .fit)
                            RoundedRectangle(cornerRadius: 4)
                                .fill(KinoTheme.Palette.surface)
                                .frame(height: 14)
                            RoundedRectangle(cornerRadius: 4)
                                .fill(KinoTheme.Palette.surface)
                                .frame(width: 90, height: 11)
                        }
                    }
                }
            } else if rooms.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "tv.slash")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                    Text(isAngelSearchActive ? "未找到匹配的直播间" : "当前分区暂无正在开播的房间")
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.65)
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
                            isLoadingMoreRooms ? "加载更多中…" : "加载更多直播间",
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
        Button {
            Task { await openAngelLiveRoom(room) }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                ZStack {
                    KinoPosterImage(
                        urlString: room.roomCover,
                        cornerRadius: KinoTheme.Radius.small,
                        placeholderIcon: "play.tv"
                    )
                    .aspectRatio(16 / 9, contentMode: .fill)
                    .clipped()

                    // Subtle bottom gradient for badge legibility
                    VStack {
                        HStack {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(KinoTheme.Palette.liveRed)
                                    .frame(width: 5.5, height: 5.5)
                                Text("LIVE")
                                    .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.62), in: Capsule())

                            Spacer()

                            if let watched = room.liveWatchedCount, !watched.isEmpty {
                                HStack(spacing: 3) {
                                    Image(systemName: "flame.fill")
                                        .font(.system(size: 8.5))
                                        .foregroundStyle(KinoTheme.Palette.amber)
                                    Text(watched)
                                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.black.opacity(0.62), in: Capsule())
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

                Text(room.roomTitle)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if !room.userHeadImg.isEmpty {
                        KinoPosterImage(
                            urlString: room.userHeadImg,
                            cornerRadius: 9,
                            placeholderIcon: "person.fill"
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

                    Spacer(minLength: 0)
                }
            }
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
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
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.78, highlighted: true)
            }
            iptvChannelListSection
        }
    }

    private var iptvOnboardingCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                KinoTelemetryBadge("M3U / TXT / EPG", tone: .amber)
                Spacer()
                KinoTelemetryBadge("多线秒切", tone: .online, showDot: true)
            }

            Text("IPTV 频道中心")
                .font(KinoTheme.Typography.sectionTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)

            Text("支持远程订阅链接、本地 M3U/TXT 歌单导入、分组筛选、频道收藏以及 XMLTV EPG 节目单预览。导入桌面端 cinema-store.json 或刷新 TVBox 订阅时将自动同步全部 IPTV 源。")
                .font(KinoTheme.Typography.body)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .lineSpacing(3)

            HStack(spacing: 10) {
                KinoAmberButton("添加 IPTV 源", icon: "plus.circle.fill") {
                    showingIPTVManager = true
                }
                KinoGlassButton("导入桌面端备份", icon: "square.and.arrow.down") {
                    showingSyncBackup = true
                }
            }
        }
        .padding(18)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.72)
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
                            if let count = src.channelCount, count > 0 {
                                Text("\(count)")
                                    .font(KinoTheme.Typography.micro.monospacedDigit())
                                    .foregroundStyle(active ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textTertiary)
                            }
                        }
                        .foregroundStyle(active ? KinoTheme.Palette.textPrimary : KinoTheme.Palette.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: active ? 0.8 : 0.6, highlighted: active)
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

            TextField("筛选频道名称或分组…", text: $iptvSearchKeyword)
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
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.68)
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
                    title: "全部频道",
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
        let epgCount = container.iptvService.activeEPG.channelCount

        return VStack(alignment: .leading, spacing: 10) {
            KinoSectionHeader(
                selectedIPTVGroup == "__FAV__" ? "收藏频道" : (selectedIPTVGroup == "__ALL__" ? "全部频道" : selectedIPTVGroup),
                badge: epgCount > 0 ? "\(channels.count) 台 · EPG 已就绪" : "\(channels.count) 台"
            )

            if container.iptvService.isLoading && channels.isEmpty {
                HStack(spacing: 10) {
                    ProgressView().tint(KinoTheme.Palette.amber)
                    Text("正在拉取并解析 IPTV 歌单…")
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 32)
            } else if channels.isEmpty {
                Text(selectedIPTVGroup == "__FAV__" ? "还没有收藏的 IPTV 频道，点击频道右侧星标即可加入收藏。" : "当前筛选下暂无频道")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.66)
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
                        KinoPosterImage(urlString: logo, cornerRadius: 9, placeholderIcon: "tv")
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
                                KinoTelemetryBadge("\(channel.lines.count) 线", tone: .amber)
                            }
                        }

                        if let current = epg?.current {
                            HStack(spacing: 6) {
                                Text("正在播：\(current.title)")
                                    .font(KinoTheme.Typography.micro)
                                    .foregroundStyle(KinoTheme.Palette.amberBright)
                                    .lineLimit(1)
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(KinoTheme.Palette.surfaceElevated)
                                    Capsule()
                                        .fill(KinoTheme.Palette.amber)
                                        .frame(width: max(4, geo.size.width * current.progress(at: Date())))
                                }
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
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.70)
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

    private func reloadCurrentAngelPlugin(forceSyncCategories: Bool) async {
        guard let plugin = activePlugin else {
            categories = []
            rooms = []
            return
        }
        if forceSyncCategories {
            try? await container.angelLiveManager.syncSource(id: plugin.sourceId, force: false)
        }

        isLoadingCategories = true
        angelError = nil
        defer { isLoadingCategories = false }

        do {
            let loadedCats = try await container.angelLiveManager.getCategories(pluginKey: plugin.key)
            categories = loadedCats
            if let firstCat = loadedCats.first {
                selectedCategoryId = firstCat.id
                selectedSubCategoryId = firstCat.subList.first?.id ?? firstCat.id
                await loadAngelRooms(page: 1, append: false)
            } else {
                rooms = []
            }
        } catch {
            angelError = error.localizedDescription
            categories = []
            rooms = []
        }
    }

    private func loadAngelRooms(page: Int, append: Bool) async {
        guard let plugin = activePlugin else { return }
        let catId = selectedSubCategoryId.isEmpty ? selectedCategoryId : selectedSubCategoryId
        guard !catId.isEmpty else { return }

        if append {
            isLoadingMoreRooms = true
        } else {
            isLoadingRooms = true
            angelError = nil
        }
        defer {
            isLoadingRooms = false
            isLoadingMoreRooms = false
        }

        do {
            let fetched = try await container.angelLiveManager.getRooms(
                pluginKey: plugin.key,
                categoryId: catId,
                parentId: selectedCategoryId,
                page: page
            )
            if append {
                var existingIds = Set(rooms.map(\.id))
                let fresh = fetched.filter { existingIds.insert($0.id).inserted }
                rooms.append(contentsOf: fresh)
                hasMoreRooms = !fresh.isEmpty
            } else {
                rooms = fetched
                hasMoreRooms = fetched.count >= 12
            }
            roomPage = page
        } catch {
            angelError = error.localizedDescription
            if !append { rooms = [] }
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
        resolvingRoomTitle = room.roomTitle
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

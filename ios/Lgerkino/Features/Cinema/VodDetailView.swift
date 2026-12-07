import SwiftUI

/// Immersive Cinema Detail & Series-Tracking view:
/// - Blurred poster atmosphere header + crisp 2:3 floating poster & metadata
/// - Auto-resume CTA from `LocalStore.history` + Favorite toggle + Per-show Memory (intro/outro skip & speed)
/// - Multi-route switcher (`$$$` routes) + high-density Episode Grid with sort toggle & 50-episode range pills
/// - Seamless stream resolution (`TVBoxClient.resolvePlayURL`) into `FullScreenPlayerView`
struct VodDetailView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let item: VodItem

    @State private var detail: VodDetail?
    @State private var isLoadingDetail: Bool = true
    @State private var detailError: String?

    @State private var selectedRouteIndex: Int = 0
    @State private var isAscendingOrder: Bool = true
    @State private var selectedRangeIndex: Int = 0
    @State private var isSynopsisExpanded: Bool = false

    @State private var isResolvingPlayURL: Bool = false
    @State private var playError: String?
    @State private var missingCloudProvider: CloudDriveProvider?
    @State private var showingMemorySheet: Bool = false
    @State private var showingConfigCenter: Bool = false
    @State private var catPawWebsiteURL: IdentifiedURL?
    @State private var didTrackDetailPush: Bool = false

    private struct IdentifiedURL: Identifiable {
        let id = UUID()
        let url: URL
    }

    private let rangeChunkSize = 50

    private var showId: String { item.id }

    private var activeSite: SiteConfig? {
        container.store.site(for: item.siteId) ?? container.activeSite
    }

    private var watchHistory: WatchHistoryItem? {
        container.store.historyItem(for: showId)
    }

    private var isFavorited: Bool {
        container.store.isFavorited(showId: showId)
    }

    private var showMemory: ShowPlaybackMemory {
        container.store.showMemory(for: showId)
    }

    private var routes: [PlayRoute] {
        detail?.routes ?? []
    }

    private var currentRoute: PlayRoute? {
        guard routes.indices.contains(selectedRouteIndex) else { return routes.first }
        return routes[selectedRouteIndex]
    }

    private var episodeColumns: [GridItem] {
        let count = horizontalSizeClass == .regular ? 6 : 4
        return Array(repeating: GridItem(.flexible(), spacing: 9), count: count)
    }

    var body: some View {
        ZStack {
            ObsidianBackdrop(accentIntensity: 0.85)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: KinoTheme.Spacing.lg) {
                    heroHeader
                    primaryActionRow
                    synopsisCard
                    routesAndEpisodesSection
                }
                .frame(maxWidth: 1080, alignment: .leading)
                .padding(.horizontal, horizontalSizeClass == .regular ? 28 : 16)
                .padding(.top, 12)
                .padding(.bottom, 48)
                .frame(maxWidth: .infinity)
            }

            if isResolvingPlayURL {
                resolvingOverlay
            }
        }
        .navigationTitle(detail?.vodName ?? item.vodName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    KinoHaptics.shared.tap()
                    showingMemorySheet = true
                } label: {
                    Image(systemName: "slider.horizontal.below.rectangle")
                        .foregroundStyle(hasCustomMemory ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                }
            }
        }
        .sheet(isPresented: $showingMemorySheet) {
            ShowMemoryEditorSheet(showId: showId, showTitle: detail?.vodName ?? item.vodName)
                .environmentObject(container)
        }
        .sheet(isPresented: $showingConfigCenter) {
            ConfigCenterSheet(
                initialTab: .cloudDrives,
                initialProvider: missingCloudProvider
            )
            .environmentObject(container)
        }
        #if canImport(WebKit) && canImport(UIKit)
        .sheet(item: $catPawWebsiteURL) { wrapper in
            CatPawConfigWebSheet(
                title: detail?.vodName ?? item.vodName,
                bundleURL: container.activeSite.flatMap { $0.baseUrl.flatMap(URL.init(string:)) },
                initialDirectURL: wrapper.url
            )
        }
        #endif
        .alert(missingCloudProvider != nil ? "请先挂载本地网盘" : "无法起播该剧集", isPresented: Binding(
            get: { playError != nil },
            set: { if !$0 { playError = nil } }
        )) {
            if missingCloudProvider != nil {
                Button("前往配置中心挂载") {
                    playError = nil
                    showingConfigCenter = true
                }
            }
            Button("好的", role: .cancel) {
                playError = nil
                missingCloudProvider = nil
            }
        } message: {
            Text(playError ?? "")
        }
        .task(id: item.id) {
            await loadDetail(forceRefresh: false)
        }
        .onAppear {
            if !didTrackDetailPush {
                didTrackDetailPush = true
                container.pushDetailView()
            }
        }
        .onDisappear {
            if didTrackDetailPush {
                didTrackDetailPush = false
                container.popDetailView()
            }
        }
    }

    private var hasCustomMemory: Bool {
        showMemory.introSkipSeconds > 0 || showMemory.outroSkipSeconds > 0 || abs(showMemory.preferredSpeed - 1.0) > 0.05
    }

    // MARK: - Blurred Atmosphere Poster Header

    private var heroHeader: some View {
        let activePic = (detail?.vodPic.isEmpty == false ? detail?.vodPic : nil) ?? item.vodPic
        let activeName = (detail?.vodName.isEmpty == false ? detail?.vodName : nil) ?? item.vodName
        let activeRemarks = detail?.vodRemarks ?? item.vodRemarks
        let activeYear = detail?.vodYear ?? item.vodYear
        let activeArea = detail?.vodArea ?? item.vodArea
        let activeType = detail?.typeName ?? item.typeName

        return ZStack(alignment: .bottomLeading) {
            GeometryReader { geo in
                KinoPosterImage(urlString: activePic, cornerRadius: KinoTheme.Radius.large)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .blur(radius: 28)
                    .scaleEffect(1.2)
                    .opacity(0.45)
            }

            LinearGradient(
                colors: [
                    Color(hex: 0x0B0C10).opacity(0.30),
                    Color(hex: 0x0B0C10).opacity(0.84),
                    Color(hex: 0x090A0D).opacity(0.96)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            HStack(alignment: .bottom, spacing: 16) {
                KinoPosterImage(urlString: activePic, cornerRadius: KinoTheme.Radius.small)
                    .frame(
                        width: horizontalSizeClass == .regular ? 132 : 104,
                        height: horizontalSizeClass == .regular ? 194 : 154
                    )
                    .shadow(color: Color.black.opacity(0.55), radius: 14, x: 0, y: 8)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        KinoTelemetryBadge(item.siteName, tone: .amber)
                        if let remarks = activeRemarks, !remarks.isEmpty {
                            KinoTelemetryBadge(remarks, tone: .online)
                        }
                    }

                    Text(activeName)
                        .font(.system(size: horizontalSizeClass == .regular ? 24 : 20, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    let tags = [activeYear, activeArea, activeType].compactMap { $0 }.filter { !$0.isEmpty }
                    if !tags.isEmpty {
                        Text(tags.joined(separator: " · "))
                            .font(KinoTheme.Typography.metaMedium)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                    }

                    if let director = detail?.vodDirector, !director.isEmpty {
                        Text("导演：\(director)")
                            .font(KinoTheme.Typography.meta)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .lineLimit(1)
                    }

                    if let actor = detail?.vodActor, !actor.isEmpty {
                        Text("主演：\(actor)")
                            .font(KinoTheme.Typography.meta)
                            .foregroundStyle(KinoTheme.Palette.textTertiary)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(18)
        }
        .frame(minHeight: horizontalSizeClass == .regular ? 230 : 196)
        .overlay {
            RoundedRectangle(cornerRadius: KinoTheme.Radius.large, style: .continuous)
                .strokeBorder(KinoTheme.Palette.glassRimGradient, lineWidth: 0.75)
        }
        .clipShape(RoundedRectangle(cornerRadius: KinoTheme.Radius.large, style: .continuous))
    }

    // MARK: - Primary Action Bar (Resume / Favorite / Show Memory)

    private var primaryActionRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    playPrimaryAction()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 13.5, weight: .semibold))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(primaryPlayTitle)
                                .font(.system(size: 14, weight: .semibold))
                                .lineLimit(1)
                            if let sub = primaryPlaySubtitle {
                                Text(sub)
                                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                    .opacity(0.78)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Color(hex: 0x0B0C10))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .frame(maxWidth: .infinity)
                    .background {
                        RoundedRectangle(cornerRadius: KinoTheme.Radius.medium, style: .continuous)
                            .fill(KinoTheme.Palette.amberButtonGradient)
                            .shadow(color: KinoTheme.Palette.amber.opacity(0.28), radius: 12, x: 0, y: 6)
                    }
                }
                .buttonStyle(KinoPressButtonStyle())
                .disabled(routes.isEmpty)
                .opacity(routes.isEmpty ? 0.55 : 1.0)

                // Favorite toggle button
                Button {
                    KinoHaptics.shared.tap()
                    let target = detail?.asVodItem ?? item
                    _ = container.store.toggleFavorite(from: target)
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: isFavorited ? "star.fill" : "star")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(isFavorited ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                        Text(isFavorited ? "已收藏" : "收藏")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(isFavorited ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                    }
                    .frame(width: 68, height: 48)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.78, highlighted: isFavorited)
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))

                // Per-show memory button (intro/outro skip & speed)
                Button {
                    KinoHaptics.shared.tap()
                    showingMemorySheet = true
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "forward.end.alt")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(hasCustomMemory ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                        Text("跳片头")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(hasCustomMemory ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                    }
                    .frame(width: 68, height: 48)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.78, highlighted: hasCustomMemory)
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
            }

            if hasCustomMemory {
                HStack(spacing: 8) {
                    if showMemory.introSkipSeconds > 0 {
                        KinoTelemetryBadge("跳过片头 \(Int(showMemory.introSkipSeconds))s", tone: .amber)
                    }
                    if showMemory.outroSkipSeconds > 0 {
                        KinoTelemetryBadge("跳过片尾 \(Int(showMemory.outroSkipSeconds))s", tone: .amber)
                    }
                    if abs(showMemory.preferredSpeed - 1.0) > 0.05 {
                        KinoTelemetryBadge(String(format: "记忆倍速 %.2gx", showMemory.preferredSpeed), tone: .online)
                    }
                }
            }
        }
    }

    private var primaryPlayTitle: String {
        if let hist = watchHistory {
            return "继续播放 · \(hist.episodeName)"
        }
        if let firstEp = currentRoute?.episodes.first {
            return "立即播放 · \(firstEp.name)"
        }
        return isLoadingDetail ? "正在解析片源..." : "暂无播放线路"
    }

    private var primaryPlaySubtitle: String? {
        guard let hist = watchHistory, hist.position > 2 else { return nil }
        return "续播 \(PlayerTimeFormatter.format(hist.position)) / \(PlayerTimeFormatter.format(hist.duration)) · \(hist.routeName)"
    }

    // MARK: - Synopsis Card

    private var synopsisCard: some View {
        let synopsis = detail?.cleanSynopsis ?? (item.vodContent ?? "正在加载简介...")
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("剧情简介")
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Spacer()
                Button {
                    withAnimation(KinoTheme.Motion.standard) {
                        isSynopsisExpanded.toggle()
                    }
                } label: {
                    Text(isSynopsisExpanded ? "收起" : "展开")
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(KinoTheme.Palette.amber)
                }
            }

            Text(synopsis)
                .font(KinoTheme.Typography.body)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .lineSpacing(4)
                .lineLimit(isSynopsisExpanded ? nil : 3)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)
    }

    // MARK: - Multi-Route Selector & Episode Grid

    private var routesAndEpisodesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if isLoadingDetail && detail == nil {
                HStack(spacing: 10) {
                    ProgressView()
                        .tint(KinoTheme.Palette.amber)
                    Text("正在拉取剧集与多线路信息...")
                        .font(KinoTheme.Typography.body)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                .padding(22)
                .frame(maxWidth: .infinity)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.7)
            } else if let webURL = CatPawBundleHelper.extractLocalWebsiteURL(from: detail?.vodContent ?? item.vodContent),
                      routes.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    KinoTelemetryBadge("CATPAWOPEN 内置配置页面", tone: .amber, showDot: true)
                    Text("检测到猫源内置配置中心地址，点击下方即可在 App 内直接打开网页配置（网盘登录 / Token / 弹幕）。")
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    KinoAmberButton("打开猫源内置配置页面", icon: "globe") {
                        catPawWebsiteURL = IdentifiedURL(url: webURL)
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.84, highlighted: true)
            } else if let detailError, routes.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("详情加载失败")
                        .font(KinoTheme.Typography.cardTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Text(detailError)
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        KinoAmberButton("重新加载", icon: "arrow.clockwise") {
                            Task { await loadDetail(forceRefresh: true) }
                        }
                        KinoGlassButton("配置中心", icon: "externaldrive.badge.checkmark") {
                            missingCloudProvider = nil
                            showingConfigCenter = true
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.76)
            } else if !routes.isEmpty {
                // Route selector bar
                VStack(alignment: .leading, spacing: 10) {
                    KinoSectionHeader("播放线路", badge: "\(routes.count) 条")

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(routes.enumerated()), id: \.offset) { idx, route in
                                let selected = idx == selectedRouteIndex
                                let cloudProvider = route.episodes.first.flatMap { CloudDriveProvider.detect(fromURL: $0.url) }
                                    ?? CloudDriveProvider.detect(fromRouteName: route.name)
                                let cloudMounted = cloudProvider.map { container.store.cloudDriveConfig.isConfigured($0) }
                                Button {
                                    KinoHaptics.shared.selection()
                                    withAnimation(KinoTheme.Motion.standard) {
                                        selectedRouteIndex = idx
                                        selectedRangeIndex = 0
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        if let cloudMounted {
                                            Circle()
                                                .fill(cloudMounted ? KinoTheme.Palette.onlineGreen : KinoTheme.Palette.amber)
                                                .frame(width: 6, height: 6)
                                        }
                                        Text(route.name)
                                            .font(.system(size: 13, weight: selected ? .semibold : .medium))
                                        Text("\(route.episodes.count)")
                                            .font(KinoTheme.Typography.micro)
                                            .opacity(0.75)
                                    }
                                    .foregroundStyle(selected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 8)
                                    .kinoGlassCard(
                                        cornerRadius: KinoTheme.Radius.pill,
                                        tintOpacity: selected ? 0.85 : 0.65,
                                        highlighted: selected
                                    )
                                }
                                .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                            }
                        }
                    }
                }

                // Episode grid
                if let route = currentRoute {
                    episodesGrid(for: route)
                }
            }
        }
    }

    private func episodesGrid(for route: PlayRoute) -> some View {
        let ordered = isAscendingOrder ? route.episodes : Array(route.episodes.reversed())
        let totalChunks = max(1, Int(ceil(Double(ordered.count) / Double(rangeChunkSize))))
        let safeChunkIdx = min(selectedRangeIndex, totalChunks - 1)
        let startIdx = safeChunkIdx * rangeChunkSize
        let endIdx = min(ordered.count, startIdx + rangeChunkSize)
        let slice = Array(ordered[startIdx..<endIdx])

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                KinoSectionHeader("选集", badge: "共 \(route.episodes.count) 集")
                Spacer()
                Button {
                    KinoHaptics.shared.selection()
                    withAnimation(KinoTheme.Motion.standard) {
                        isAscendingOrder.toggle()
                        selectedRangeIndex = 0
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isAscendingOrder ? "arrow.up.arrow.down" : "arrow.down.arrow.up")
                            .font(.system(size: 11, weight: .semibold))
                        Text(isAscendingOrder ? "正序" : "倒序")
                            .font(KinoTheme.Typography.metaMedium)
                    }
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.7)
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
            }

            // Range pills when > 50 episodes
            if totalChunks > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(0..<totalChunks, id: \.self) { chunk in
                            let lo = chunk * rangeChunkSize + 1
                            let hi = min(ordered.count, (chunk + 1) * rangeChunkSize)
                            let isSel = chunk == safeChunkIdx
                            Button {
                                KinoHaptics.shared.selection()
                                selectedRangeIndex = chunk
                            } label: {
                                Text("\(lo)-\(hi)")
                                    .font(KinoTheme.Typography.telemetry)
                                    .foregroundStyle(isSel ? Color(hex: 0x0B0C10) : KinoTheme.Palette.textSecondary)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 5)
                                    .background {
                                        Capsule(style: .continuous)
                                            .fill(
                                                isSel
                                                    ? AnyShapeStyle(KinoTheme.Palette.amberButtonGradient)
                                                    : AnyShapeStyle(KinoTheme.Palette.surfaceElevated)
                                            )
                                    }
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
                        }
                    }
                }
            }

            LazyVGrid(columns: episodeColumns, spacing: 9) {
                ForEach(slice) { ep in
                    let isLastWatched = watchHistory?.routeIndex == selectedRouteIndex
                        && watchHistory?.episodeIndex == ep.index
                    Button {
                        startPlayback(routeIndex: selectedRouteIndex, episodeIndex: ep.index)
                    } label: {
                        HStack(spacing: 4) {
                            if isLastWatched {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 9))
                                    .foregroundStyle(KinoTheme.Palette.amberBright)
                            }
                            Text(ep.name)
                                .font(.system(size: 12.5, weight: isLastWatched ? .semibold : .medium))
                                .foregroundStyle(isLastWatched ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 10)
                        .kinoGlassCard(
                            cornerRadius: KinoTheme.Radius.small,
                            tintOpacity: isLastWatched ? 0.88 : 0.68,
                            highlighted: isLastWatched
                        )
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.95))
                }
            }
        }
    }

    private var resolvingOverlay: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                    .tint(KinoTheme.Palette.amber)
                    .scaleEffect(1.1)
                Text("正在解析高清直链...")
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 20)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.88, highlighted: true)
        }
    }

    // MARK: - Detail Loading & Stream Resolution

    private func loadDetail(forceRefresh: Bool) async {
        guard let site = activeSite else {
            isLoadingDetail = false
            detailError = "找不到该影片所属的点播站点（\(item.siteName)），请检查订阅源是否已启用。"
            return
        }

        isLoadingDetail = true
        detailError = nil

        do {
            let fetched = try await container.tvboxClient.fetchDetail(
                site: site,
                vodId: item.vodId,
                fallbackItem: item,
                forceRefresh: forceRefresh
            )
            detail = fetched
            isLoadingDetail = false

            // Auto-select previously watched route if present in history
            if let hist = watchHistory {
                if fetched.routes.indices.contains(hist.routeIndex) {
                    selectedRouteIndex = hist.routeIndex
                } else if let idx = fetched.routes.firstIndex(where: { $0.name == hist.routeName }) {
                    selectedRouteIndex = idx
                }
            }
        } catch {
            isLoadingDetail = false
            detailError = error.localizedDescription
        }
    }

    private func playPrimaryAction() {
        guard !routes.isEmpty else { return }
        if let hist = watchHistory {
            let rIdx = routes.indices.contains(hist.routeIndex) ? hist.routeIndex : selectedRouteIndex
            let epIdx = routes[rIdx].episodes.indices.contains(hist.episodeIndex) ? hist.episodeIndex : 0
            startPlayback(routeIndex: rIdx, episodeIndex: epIdx)
        } else {
            startPlayback(routeIndex: selectedRouteIndex, episodeIndex: 0)
        }
    }

    private func startPlayback(routeIndex: Int, episodeIndex: Int) {
        guard let site = activeSite,
              routes.indices.contains(routeIndex),
              routes[routeIndex].episodes.indices.contains(episodeIndex) else { return }

        let route = routes[routeIndex]
        let episode = route.episodes[episodeIndex]
        let needsLazyToken = site.subscriptionType == .catvod
            || site.apiType == 3
            || site.apiType == 4
            || site.apiType == 10
            || site.apiType == 11
            || site.apiType == 13
            || site.apiType == 14
            || !TVBoxClient.isDirectMediaURL(episode.url)
            || CloudPanPlayToken.parse(episode.url) != nil
            || CloudShareLink.parse(urlString: episode.url) != nil

        isResolvingPlayURL = true
        playError = nil
        missingCloudProvider = nil

        Task {
            do {
                let resolved = try await container.tvboxClient.resolvePlayURL(
                    site: site,
                    flag: route.name,
                    rawEpisodeURL: episode.url
                )
                guard let finalURL = TVBoxClient.playableURL(from: resolved.url, site: site),
                      !resolved.url.isEmpty else {
                    throw TVBoxClientError.playURLNotFound
                }

                // Map all episodes in this route so HUD episode picker & auto-next work seamlessly
                let playbackEpisodes: [PlaybackEpisode] = route.episodes.map { ep in
                    let epURL = TVBoxClient.playableURL(from: ep.url, site: site) ?? finalURL
                    return PlaybackEpisode(
                        id: "\(route.name)-\(ep.index)",
                        title: ep.name,
                        url: ep.index == episodeIndex ? finalURL : epURL,
                        headers: ep.index == episodeIndex ? (resolved.headers ?? [:]) : [:],
                        rawPlayToken: needsLazyToken ? ep.url : nil
                    )
                }

                // Compute resume position (only resume if same episode and not already at >=95% completion)
                var startTime: TimeInterval = 0
                if let hist = watchHistory,
                   hist.routeIndex == routeIndex,
                   hist.episodeIndex == episodeIndex,
                   hist.position > 5,
                   (hist.duration <= 0 || hist.position < hist.duration * 0.95) {
                    startTime = hist.position
                }

                let memory = container.store.showMemory(for: showId)
                let initialSpeed: Float
                if container.rememberSpeedAcrossEpisodes {
                    initialSpeed = Float(memory.preferredSpeed > 0.4 ? memory.preferredSpeed : (watchHistory?.speed ?? 1.0))
                } else {
                    initialSpeed = 1.0
                }

                let activeDetail = detail
                let vodName = (activeDetail?.vodName.isEmpty == false ? activeDetail?.vodName : nil) ?? item.vodName
                let vodPic = (activeDetail?.vodPic.isEmpty == false ? activeDetail?.vodPic : nil) ?? item.vodPic

                let ctx = VodPlaybackContext(
                    showId: showId,
                    siteId: site.id,
                    siteName: site.name,
                    vodId: item.vodId,
                    vodName: vodName,
                    vodPic: vodPic,
                    vodRemarks: activeDetail?.vodRemarks ?? item.vodRemarks,
                    routeName: route.name,
                    routeIndex: routeIndex,
                    danmuUrl: resolved.danmu ?? activeDetail?.danmuUrl
                )

                let request = PlaybackMediaRequest(
                    id: "\(showId)::\(routeIndex)::\(episodeIndex)",
                    title: vodName,
                    subtitle: "\(episode.name) · \(route.name)",
                    url: finalURL,
                    headers: resolved.headers ?? [:],
                    isLive: false,
                    startTime: startTime,
                    introSkipSeconds: memory.introSkipSeconds,
                    outroSkipSeconds: memory.outroSkipSeconds,
                    initialPlaybackRate: initialSpeed,
                    preferredEngine: .auto,
                    danmuKeyword: vodName,
                    episodes: playbackEpisodes,
                    currentEpisodeIndex: episodeIndex,
                    vodContext: ctx
                )

                await MainActor.run {
                    isResolvingPlayURL = false
                    container.presentPlayer(request: request)
                }
            } catch let cloudErr as CloudDriveError {
                await MainActor.run {
                    isResolvingPlayURL = false
                    missingCloudProvider = cloudErr.missingProvider
                    playError = cloudErr.localizedDescription
                }
            } catch {
                await MainActor.run {
                    isResolvingPlayURL = false
                    missingCloudProvider = nil
                    playError = error.localizedDescription
                }
            }
        }
    }
}

// MARK: - Per-Show Playback Memory Editor (Intro/Outro Skip & Speed)

private struct ShowMemoryEditorSheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss

    let showId: String
    let showTitle: String

    @State private var introSkip: Double = 0
    @State private var outroSkip: Double = 0
    @State private var preferredSpeed: Double = 1.0

    private let skipPresets: [Double] = [0, 30, 60, 90, 120, 150]
    private let speedPresets: [Double] = [0.75, 1.0, 1.25, 1.5, 2.0]

    var body: some View {
        NavigationStack {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.7)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 4) {
                            KinoTelemetryBadge("SERIES MEMORY", tone: .amber, showDot: true)
                            Text(showTitle)
                                .font(KinoTheme.Typography.sectionTitle)
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                            Text("该剧专属配置，自动同步至 WebDAV 并在连播下一集时生效。")
                                .font(KinoTheme.Typography.meta)
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                        }

                        // Intro Skip
                        skipCard(
                            title: "自动跳过片头",
                            subtitle: "新剧集起播时自动空降至指定秒数",
                            value: $introSkip,
                            range: 0...240
                        )

                        // Outro Skip
                        skipCard(
                            title: "自动跳过片尾并连播",
                            subtitle: "距片尾剩余该时长时无缝切换下一集",
                            value: $outroSkip,
                            range: 0...240
                        )

                        // Per-show speed
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("本剧记忆倍速")
                                    .font(KinoTheme.Typography.cardTitle)
                                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                                Spacer()
                                Text(String(format: "%.2gx", preferredSpeed))
                                    .font(KinoTheme.Typography.telemetry)
                                    .foregroundStyle(KinoTheme.Palette.amberBright)
                            }

                            HStack(spacing: 8) {
                                ForEach(speedPresets, id: \.self) { sp in
                                    let sel = abs(preferredSpeed - sp) < 0.02
                                    Button {
                                        KinoHaptics.shared.selection()
                                        preferredSpeed = sp
                                    } label: {
                                        Text(String(format: "%.2gx", sp))
                                            .font(KinoTheme.Typography.telemetry)
                                            .foregroundStyle(sel ? Color(hex: 0x0B0C10) : KinoTheme.Palette.textSecondary)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 8)
                                            .background {
                                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                    .fill(sel ? AnyShapeStyle(KinoTheme.Palette.amberButtonGradient) : AnyShapeStyle(KinoTheme.Palette.surfaceElevated))
                                            }
                                    }
                                    .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                                }
                            }
                        }
                        .padding(16)
                        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.76)

                        KinoAmberButton("保存追剧记忆", icon: "checkmark.circle.fill") {
                            let updated = ShowPlaybackMemory(
                                showId: showId,
                                preferredSpeed: preferredSpeed,
                                introSkipSeconds: introSkip,
                                outroSkipSeconds: outroSkip
                            )
                            container.store.updateShowMemory(updated)
                            KinoHaptics.shared.success()
                            dismiss()
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .padding(20)
                }
            }
            .navigationTitle("追剧记忆设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            let existing = container.store.showMemory(for: showId)
            introSkip = existing.introSkipSeconds
            outroSkip = existing.outroSkipSeconds
            preferredSpeed = existing.preferredSpeed
        }
    }

    private func skipCard(
        title: String,
        subtitle: String,
        value: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(KinoTheme.Typography.cardTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Text(subtitle)
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                Spacer()
                Text(value.wrappedValue > 0 ? "\(Int(value.wrappedValue))s" : "关闭")
                    .font(KinoTheme.Typography.telemetry)
                    .foregroundStyle(value.wrappedValue > 0 ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textTertiary)
            }

            Slider(value: value, in: range, step: 5)
                .tint(KinoTheme.Palette.amber)

            HStack(spacing: 6) {
                ForEach(skipPresets, id: \.self) { sec in
                    let sel = abs(value.wrappedValue - sec) < 0.5
                    Button {
                        KinoHaptics.shared.selection()
                        value.wrappedValue = sec
                    } label: {
                        Text(sec == 0 ? "关闭" : "\(Int(sec))s")
                            .font(.system(size: 11.5, weight: sel ? .semibold : .medium).monospacedDigit())
                            .foregroundStyle(sel ? Color(hex: 0x0B0C10) : KinoTheme.Palette.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(sel ? AnyShapeStyle(KinoTheme.Palette.amberButtonGradient) : AnyShapeStyle(KinoTheme.Palette.surfaceElevated))
                            }
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
                }
            }
        }
        .padding(16)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.76)
    }
}

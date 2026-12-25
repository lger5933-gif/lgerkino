import SwiftUI

/// Unified Global Search (全源并发聚合搜索) across TVBox/MacCMS/T4/CatVod VOD sites,
/// Angel Live platform plugins, and Bilibili videos + bangumi.
/// Supports streaming partial results, per-source timeout circuit-breaker telemetry,
/// source exclusion management, BV-code direct jump, and iPad Split View adaptive grids.
struct SearchView: View {
    @Environment(\.kinoGlassTheme) private var glassTheme
    @Environment(\.kinoAccentPalette) private var accentPalette
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var aggregator: SearchAggregator
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var popToRootTrigger: Int = 0

    private enum SearchRoute: Hashable {
        case vod(VodDetailRoute)
        case bilibili(BiliDetailTarget)
        case discover(DiscoverItem)
    }

    @State private var navPath: [SearchRoute] = []
    @State private var viewportWidth: CGFloat = 393
    @State private var query: String = ""
    @State private var scope: GlobalSearchScope = .all
    @State private var encyclopediaMatch: DiscoverItem?
    @State private var encyclopediaTask: Task<Void, Never>?
    @State private var showingExclusionSheet: Bool = false
    @State private var exclusionSnapshotBeforeSheet: Set<String> = []
    @State private var customModeSnapshotBeforeSheet: Bool = false
    @State private var resolvingLiveTitle: String?
    @State private var liveLaunchError: String?

    @FocusState private var isSearchFocused: Bool
    @Namespace private var scopeNamespace

    private var visibleGroups: [SearchSourceGroup] {
        aggregator.groups(for: scope)
    }

    var body: some View {
        NavigationStack(path: $navPath) {
            let hPad = KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular)
            let contentWidth = max(280, viewportWidth - hPad * 2)

            ZStack {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: KinoTheme.Spacing.lg) {
                        header
                        frostedSearchField
                        scopeBar

                        if !aggregator.activeQuery.isEmpty {
                            streamingTelemetryStrip
                        }

                        if let bvid = aggregator.directBvidMatch, (scope == .all || scope == .bilibili) {
                            directBvidBanner(bvid: bvid)
                        }

                        if let match = encyclopediaMatch, !aggregator.activeQuery.isEmpty, (scope == .all || scope == .vod) {
                            encyclopediaHeaderCard(match)
                        }

                        if aggregator.activeQuery.isEmpty {
                            recentSearchesSection
                        } else if visibleGroups.isEmpty {
                            emptyOrLoadingResultsCard
                        } else {
                            streamingResultsList(contentWidth: contentWidth)
                        }
                    }
                    .padding(.horizontal, hPad)
                    .padding(.top, 10)
                    .kinoDockClearance(sidebar: 52, extra: 26)
                }
                .kinoPageEntrance(offsetY: 8)

                if let resolvingTitle = resolvingLiveTitle {
                    liveResolvingOverlay(title: resolvingTitle)
                }
            }
            .readViewportWidth($viewportWidth)
            .background(ObsidianBackdrop(accentIntensity: 0.68))
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: SearchRoute.self) { route in
                switch route {
                case .vod(let vodRoute):
                    VodDetailView(item: vodRoute.item, initialAlternatives: vodRoute.initialAlternatives)
                case .bilibili(let target):
                    BilibiliDetailView(target: target)
                case .discover(let item):
                    DiscoverDetailView(item: item)
                }
            }
        }
        .onChange(of: popToRootTrigger) { _ in
            if !navPath.isEmpty {
                navPath.removeAll()
            }
        }
        .onAppear {
            container.setTabNavigationDepth(navPath.count, for: .search)
        }
        .onChange(of: navPath) { newPath in
            container.setTabNavigationDepth(newPath.count, for: .search)
        }
        .sheet(isPresented: $showingExclusionSheet, onDismiss: {
            let changed = aggregator.excludedSourceIds != exclusionSnapshotBeforeSheet
                || aggregator.hasCustomSourceSelection != customModeSnapshotBeforeSheet
            if changed && !aggregator.activeQuery.isEmpty {
                aggregator.search(keyword: aggregator.activeQuery, scope: scope)
            }
        }) {
            SearchSourceExclusionSheet()
                .environmentObject(container)
                .environmentObject(aggregator)
                .environment(\.kinoGlassTheme, container.glassTheme)
        }
        .alert("无法进入直播间", isPresented: Binding(
            get: { liveLaunchError != nil },
            set: { if !$0 { liveLaunchError = nil } }
        )) {
            Button("好的", role: .cancel) { liveLaunchError = nil }
        } message: {
            Text(liveLaunchError ?? "")
        }
        .onAppear {
            if query.isEmpty && !aggregator.activeQuery.isEmpty {
                query = aggregator.activeQuery
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Text("搜索")
                .font(KinoTheme.Typography.pageTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)

            Spacer(minLength: 8)

            Button {
                KinoHaptics.shared.tap()
                exclusionSnapshotBeforeSheet = aggregator.excludedSourceIds
                customModeSnapshotBeforeSheet = aggregator.hasCustomSourceSelection
                showingExclusionSheet = true
            } label: {
                let activeCount = aggregator.activeSourceCount(for: scope)
                let isCustom = aggregator.isUsingCustomSourceSelection
                HStack(spacing: 5) {
                    Image(systemName: isCustom ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(isCustom ? "已选 \(activeCount) 源" : "搜索源")
                        .font(KinoTheme.Typography.metaMedium)
                }
                .foregroundStyle(
                    isCustom
                        ? KinoTheme.Palette.amberBright
                        : KinoTheme.Palette.textSecondary
                )
                .padding(.horizontal, 12)
                .padding(.vertical, 7.5)
                .kinoGlassCard(
                    cornerRadius: KinoTheme.Radius.pill,
                    tintOpacity: 0.65,
                    highlighted: isCustom
                )
            }
            .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
        }
    }

    // MARK: - Frosted Obsidian Search Field

    private var frostedSearchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(isSearchFocused ? KinoTheme.Palette.amber : KinoTheme.Palette.textSecondary)

            TextField(
                "",
                text: $query,
                prompt: Text("片名 / 演员 / 主播 / 番剧 / BV 号")
                    .foregroundColor(KinoTheme.Palette.textTertiary)
            )
            .font(.system(size: 15, weight: .regular))
            .foregroundStyle(KinoTheme.Palette.textPrimary)
            .focused($isSearchFocused)
            .submitLabel(.search)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .onSubmit {
                submitQuery()
            }

            if aggregator.isSearching {
                Button {
                    KinoHaptics.shared.soft()
                    aggregator.cancelSearch()
                } label: {
                    HStack(spacing: 4) {
                        KinoIrisLoader()
                            .scaleEffect(0.75)
                            .tint(KinoTheme.Palette.amber)
                        Text("停止")
                            .font(KinoTheme.Typography.micro)
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(KinoTheme.Palette.amberGlow, in: Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
            } else if !query.isEmpty {
                Button {
                    KinoHaptics.shared.soft()
                    query = ""
                    aggregator.resetResults()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                .buttonStyle(.plain)

                Button {
                    submitQuery()
                } label: {
                    Text("搜索")
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(Color(hex: 0x0B0C10))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(KinoTheme.Palette.amberButtonGradient, in: Capsule(style: .continuous))
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .kinoGlassCard(
            cornerRadius: KinoTheme.Radius.medium,
            tintOpacity: 0.74,
            highlighted: isSearchFocused
        )
        .animation(KinoTheme.Motion.standard, value: isSearchFocused)
    }

    // MARK: - Scope Filter Bar

    private var scopeBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(GlobalSearchScope.allCases) { item in
                    let count = aggregator.hitCount(for: item)
                    let label = (!aggregator.activeQuery.isEmpty && count > 0)
                        ? "\(item.rawValue) · \(count)"
                        : item.rawValue

                    KinoFilterPill(
                        title: label,
                        isSelected: scope == item,
                        namespace: scopeNamespace,
                        matchID: "globalSearchScope"
                    ) {
                        withAnimation(KinoTheme.Motion.pillGlide) {
                            scope = item
                        }
                        if !aggregator.activeQuery.isEmpty && item != .all {
                            // If user narrows to a scope not yet queried or already queried in .all, keep instant filter
                            let hasScopeProgress = aggregator.sourceProgress.contains { $0.kind.scope == item }
                            if !hasScopeProgress {
                                aggregator.search(keyword: aggregator.activeQuery, scope: item)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Compact Search Status Strip

    private var streamingTelemetryStrip: some View {
        let relevantProgress = scope == .all
            ? aggregator.sourceProgress
            : aggregator.sourceProgress.filter { $0.kind.scope == scope }
        let completed = relevantProgress.filter { $0.status.isTerminal }.count
        let total = relevantProgress.count
        let hits = aggregator.hitCount(for: scope)

        return HStack(spacing: 8) {
            if aggregator.isSearching {
                KinoIrisLoader()
                    .scaleEffect(0.7)
                    .tint(KinoTheme.Palette.amber)
                Text("检索中 \(completed)/\(total)")
                    .font(KinoTheme.Typography.metaMedium)
                    .foregroundStyle(KinoTheme.Palette.amberBright)
            } else {
                Text("共 \(hits) 条结果")
                    .font(KinoTheme.Typography.metaMedium)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
            }

            Spacer()

            if !aggregator.isSearching {
                Button {
                    KinoHaptics.shared.tap()
                    aggregator.search(keyword: aggregator.activeQuery, scope: scope)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.amberBright)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.58)
    }

    // MARK: - Direct BV Code Shortcut

    private func directBvidBanner(bvid: String) -> some View {
        Button {
            KinoHaptics.shared.confirm()
            navPath.append(.bilibili(.video(bvid: bvid, initialCard: nil)))
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "bolt.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(KinoTheme.Palette.amber)

                Text("直达 Bilibili · \(bvid)")
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(KinoTheme.Palette.amberBright)
            }
            .padding(14)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72, highlighted: true)
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.98, triggerHaptic: false))
    }

    // MARK: - Grouped Streaming Results

    private func streamingResultsList(contentWidth: CGFloat) -> some View {
        LazyVStack(alignment: .leading, spacing: KinoTheme.Spacing.lg) {
            ForEach(visibleGroups) { group in
                VStack(alignment: .leading, spacing: 10) {
                    groupHeader(group)

                    switch group.kind {
                    case .vod:
                        let cols = KinoLayoutMetrics.posterColumnCount(forWidth: contentWidth)
                        LazyVGrid(columns: KinoLayoutMetrics.gridColumns(count: cols, spacing: 11), spacing: 14) {
                            ForEach(group.items) { item in
                                if case .vod(let vod) = item {
                                    vodCard(vod)
                                }
                            }
                        }

                    case .live:
                        let cols = KinoLayoutMetrics.wideCardColumnCount(forWidth: contentWidth)
                        LazyVGrid(columns: KinoLayoutMetrics.gridColumns(count: cols, spacing: 12), spacing: 14) {
                            ForEach(group.items) { item in
                                if case .live(let room) = item {
                                    liveRoomCard(room)
                                }
                            }
                        }

                    case .bilibiliVideo:
                        let cols = KinoLayoutMetrics.wideCardColumnCount(forWidth: contentWidth)
                        LazyVGrid(columns: KinoLayoutMetrics.gridColumns(count: cols, spacing: 12), spacing: 14) {
                            ForEach(group.items) { item in
                                if case .bilibiliVideo(let card) = item {
                                    biliVideoCard(card)
                                }
                            }
                        }

                    case .bilibiliBangumi:
                        let cols = KinoLayoutMetrics.posterColumnCount(forWidth: contentWidth)
                        LazyVGrid(columns: KinoLayoutMetrics.gridColumns(count: cols, spacing: 11), spacing: 14) {
                            ForEach(group.items) { item in
                                if case .bilibiliBangumi(let card) = item {
                                    biliBangumiCard(card)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func groupHeader(_ group: SearchSourceGroup) -> some View {
        HStack(spacing: 8) {
            Text(group.sourceName)
                .font(KinoTheme.Typography.sectionTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .lineLimit(1)

            KinoTelemetryBadge(group.kind.badgeTitle, tone: badgeTone(for: group.kind))
            KinoTelemetryBadge("\(group.items.count) 条 · \(group.latencyMs)ms", tone: .neutral)

            Spacer()

            Menu {
                Button(role: .destructive) {
                    KinoHaptics.shared.tap()
                    withAnimation(KinoTheme.Motion.standard) {
                        aggregator.setSourceExcluded(group.sourceId, excluded: true)
                    }
                } label: {
                    Label("在聚合搜索中排除此源", systemImage: "eye.slash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 16))
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
                    .padding(.leading, 4)
            }
        }
    }

    private func badgeTone(for kind: SearchSourceKind) -> KinoTelemetryBadge.Tone {
        switch kind {
        case .vod: return .amber
        case .live: return .live
        case .bilibiliVideo, .bilibiliBangumi: return .online
        }
    }

    // MARK: - Result Cards

    private func vodCard(_ vod: VodItem) -> some View {
        Button {
            KinoHaptics.shared.tap()
            let alternatives = matchingVodAlternatives(for: vod)
            navPath.append(.vod(VodDetailRoute(item: vod, initialAlternatives: alternatives)))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .bottomLeading) {
                    KinoPosterImage(
                        urlString: vod.vodPic,
                        cornerRadius: KinoTheme.Radius.small,
                        placeholderIcon: "film"
                    )
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)

                    if let remarks = vod.vodRemarks, !remarks.isEmpty {
                        Text(remarks)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.74), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .padding(6)
                    }
                }

                Text(vod.vodName)
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .lineLimit(1)

                Text([vod.vodYear, vod.typeName, vod.siteName].compactMap { $0 }.filter { !$0.isEmpty }.prefix(2).joined(separator: " · "))
                    .font(KinoTheme.Typography.micro)
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
    }

    private func matchingVodAlternatives(for vod: VodItem) -> [VodItem] {
        var result: [VodItem] = [vod]
        var seenSites: Set<String> = [vod.siteId]
        for group in aggregator.groups where group.kind == .vod {
            for item in group.items {
                if case .vod(let cand) = item,
                   !seenSites.contains(cand.siteId),
                   VodSourceAggregator.matchScore(candidate: cand, targetTitle: vod.vodName, targetYear: vod.vodYear) >= 65 {
                    seenSites.insert(cand.siteId)
                    result.append(cand)
                }
            }
        }
        return result
    }

    private func liveRoomCard(_ room: AngelLiveRoom) -> some View {
        let isFollowed = container.store.isLiveStreamerFollowed(platform: room.platform, roomId: room.roomId)
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                Task { await launchLiveRoom(room) }
            } label: {
                ZStack(alignment: .topLeading) {
                    KinoPosterImage(
                        urlString: room.roomCover.isEmpty ? room.userHeadImg : room.roomCover,
                        cornerRadius: KinoTheme.Radius.small,
                        placeholderIcon: "dot.radiowaves.left.and.right"
                    )
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)

                    HStack(spacing: 4) {
                        Circle()
                            .fill(KinoTheme.Palette.liveRed)
                            .frame(width: 6, height: 6)
                        Text(room.platformName)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.white)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(Color.black.opacity(0.74), in: Capsule(style: .continuous))
                    .padding(7)

                    if let watched = room.liveWatchedCount, !watched.isEmpty {
                        VStack {
                            Spacer()
                            HStack {
                                Spacer()
                                Text(watched)
                                    .font(KinoTheme.Typography.telemetry)
                                    .foregroundStyle(Color.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2.5)
                                    .background(Color.black.opacity(0.74), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                    .padding(6)
                            }
                        }
                    }
                }
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))

            HStack(spacing: 6) {
                Button {
                    Task { await launchLiveRoom(room) }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(room.roomTitle)
                            .font(KinoTheme.Typography.cardTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                            .lineLimit(1)

                        Text(room.userName)
                            .font(KinoTheme.Typography.meta)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .lineLimit(1)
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
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.62)
    }

    private func biliVideoCard(_ card: BiliVideoCard) -> some View {
        Button {
            KinoHaptics.shared.tap()
            navPath.append(.bilibili(.video(bvid: card.bvid, initialCard: card)))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .bottomTrailing) {
                    KinoPosterImage(
                        urlString: card.cover,
                        cornerRadius: KinoTheme.Radius.small,
                        placeholderIcon: "play.rectangle"
                    )
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)

                    if !card.formattedDuration.isEmpty {
                        Text(card.formattedDuration)
                            .font(KinoTheme.Typography.telemetry)
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(Color.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .padding(6)
                    }
                }

                Text(card.title)
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                HStack(spacing: 6) {
                    Text(card.authorName)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if card.viewCount > 0 {
                        Text("\(card.formattedViews)播放")
                            .font(KinoTheme.Typography.telemetry)
                    }
                }
                .font(KinoTheme.Typography.micro)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
            }
            .padding(8)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.66)
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
    }

    private func biliBangumiCard(_ card: BiliBangumiCard) -> some View {
        Button {
            KinoHaptics.shared.tap()
            navPath.append(.bilibili(.bangumi(seasonId: card.seasonId, epId: nil, title: card.title, cover: card.cover)))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    KinoPosterImage(
                        urlString: card.cover,
                        cornerRadius: KinoTheme.Radius.small,
                        placeholderIcon: "sparkles.tv"
                    )
                    .aspectRatio(3.0 / 4.0, contentMode: .fit)

                    if let score = card.score, !score.isEmpty {
                        Text("\(score)分")
                            .font(KinoTheme.Typography.telemetry)
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .padding(6)
                    }
                }

                Text(card.title)
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .lineLimit(1)

                Text(card.indexShow.isEmpty ? (card.badge ?? "番剧") : card.indexShow)
                    .font(KinoTheme.Typography.micro)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
    }

    // MARK: - Idle & Empty States

    private var recentSearchesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            KinoSectionHeader(
                "最近搜索",
                actionTitle: aggregator.recentQueries.isEmpty ? nil : "清空"
            ) {
                KinoHaptics.shared.soft()
                withAnimation(KinoTheme.Motion.standard) {
                    aggregator.clearRecentQueries()
                }
            }

            if !aggregator.recentQueries.isEmpty {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 118), spacing: 8)],
                    alignment: .leading,
                    spacing: 8
                ) {
                    ForEach(aggregator.recentQueries, id: \.self) { term in
                        HStack(spacing: 4) {
                            Button {
                                KinoHaptics.shared.selection()
                                query = term
                                submitQuery()
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "clock")
                                        .font(.system(size: 11))
                                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                                    Text(term)
                                        .font(KinoTheme.Typography.metaMedium)
                                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)

                            Button {
                                KinoHaptics.shared.soft()
                                withAnimation(KinoTheme.Motion.standard) {
                                    aggregator.removeRecentQuery(term)
                                }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(KinoTheme.Palette.textTertiary)
                                    .padding(3)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.64)
                    }
                }
            }
        }
    }

    private var emptyOrLoadingResultsCard: some View {
        VStack(spacing: 12) {
            if aggregator.isSearching {
                KinoIrisLoader()
                    .tint(KinoTheme.Palette.amber)
                    .scaleEffect(1.05)
                Text("正在搜索「\(aggregator.activeQuery)」…")
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
            } else if aggregator.activeSourceCount(for: scope) == 0 {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(KinoTheme.Palette.amber)
                Text("当前未勾选任何搜索源")
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Button {
                    KinoHaptics.shared.tap()
                    exclusionSnapshotBeforeSheet = aggregator.excludedSourceIds
                    customModeSnapshotBeforeSheet = aggregator.hasCustomSourceSelection
                    showingExclusionSheet = true
                } label: {
                    Text("去选择搜索源")
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(KinoTheme.Palette.amber, in: Capsule(style: .continuous))
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
            } else {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
                Text("暂无匹配结果")
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .padding(.horizontal, 20)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.62)
    }

    private func liveResolvingOverlay(title: String) -> some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 12) {
                KinoIrisLoader().tint(KinoTheme.Palette.amber)
                Text("正在解析直播流…")
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Text(title)
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .lineLimit(1)
            }
            .padding(22)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.88, highlighted: true)
        }
    }

    // MARK: - Encyclopedia Aggregated Head Card (Douban / TMDB Metadata Match)

    private func encyclopediaHeaderCard(_ item: DiscoverItem) -> some View {
        Button {
            KinoHaptics.shared.tap()
            navPath.append(.discover(item))
        } label: {
            HStack(alignment: .top, spacing: 14) {
                KinoPosterImage(
                    urlString: item.posterURL,
                    cornerRadius: 10,
                    placeholderIcon: item.mediaType == .anime ? "sparkles.tv" : "film",
                    maxPixelSize: 320,
                    fallbackTitle: item.title
                )
                .frame(width: 68, height: 100)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text("影视百科")
                            .font(KinoTheme.Typography.monoMeta(size: 9.5, weight: .bold))
                            .foregroundStyle(Color(hex: 0xFAF6EE))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(accentPalette.primary, in: Capsule())
                        if let yr = item.year {
                            Text(String(yr))
                                .font(KinoTheme.Typography.monoMeta(size: 10.5))
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(KinoTheme.Palette.textTertiary)
                    }

                    Text(item.title)
                        .font(KinoTheme.Typography.editorialTitle(size: 16.5, weight: .bold))
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .lineLimit(1)

                    let badges = DiscoverRatingValue.compact(from: item.ratings)
                    if !badges.isEmpty {
                        KinoRatingBadgeRow(values: badges, size: 10.5, onPicture: false)
                    }

                    if !item.overview.isEmpty {
                        Text(item.overview)
                            .font(.system(size: 12))
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .lineLimit(2)
                    } else if !item.subtitle.isEmpty {
                        Text(item.subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .lineLimit(2)
                    }
                }
            }
            .padding(12)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.78, highlighted: true)
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.98, triggerHaptic: false))
    }

    // MARK: - Actions

    private func submitQuery() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSearchFocused = false
        KinoHaptics.shared.confirm()
        aggregator.search(keyword: trimmed, scope: scope)

        // Concurrently resolve Douban/TMDB encyclopedia header card for this query
        encyclopediaTask?.cancel()
        encyclopediaMatch = nil
        encyclopediaTask = Task {
            let hits = await container.discoverService.searchCatalog(
                query: trimmed,
                tmdbToken: container.tmdbToken,
                baseURL: container.tmdbCustomBaseURL,
                imageBaseURL: container.tmdbCustomImageBaseURL
            )
            guard !Task.isCancelled else { return }
            if let first = hits.first {
                withAnimation(KinoTheme.Motion.reveal) {
                    encyclopediaMatch = first
                }
            }
        }
    }

    private func launchLiveRoom(_ room: AngelLiveRoom) async {
        guard resolvingLiveTitle == nil else { return }
        KinoHaptics.shared.tap()
        resolvingLiveTitle = room.roomTitle
        defer { resolvingLiveTitle = nil }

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
            liveLaunchError = error.localizedDescription
        }
    }
}

// MARK: - Search Source Exclusion Management Sheet

private struct SearchSourceExclusionSheet: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var aggregator: SearchAggregator
    @Environment(\.dismiss) private var dismiss

    @State private var filterText: String = ""

    var body: some View {
        let descriptors = aggregator.allConfigurableSources()
        let trimmedFilter = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filteredDescriptors = trimmedFilter.isEmpty
            ? descriptors
            : descriptors.filter {
                $0.name.localizedCaseInsensitiveContains(trimmedFilter)
                    || $0.subtitle.localizedCaseInsensitiveContains(trimmedFilter)
            }
        let grouped = Dictionary(grouping: filteredDescriptors, by: { $0.kind.scope })
        let activeTotal = aggregator.activeSourceCount(for: .all)
        let enabledCount = descriptors.filter { !aggregator.isSourceExcluded($0.id) }.count

        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: KinoTheme.Spacing.md) {
                    // Honest mode summary + 1-tap bulk controls
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: aggregator.isUsingCustomSourceSelection ? "checkmark.seal.fill" : "sparkles")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(KinoTheme.Palette.amber)

                            if aggregator.isUsingCustomSourceSelection {
                                Text("自定义检索 · 将严格搜索已勾选的 \(activeTotal) 个源")
                                    .font(KinoTheme.Typography.metaMedium)
                                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                            } else {
                                Text("默认检索 · B站/直播 + 前 \(aggregator.config.maxVodSitesPerSearch) 个影视源（共 \(activeTotal) 源）")
                                    .font(KinoTheme.Typography.metaMedium)
                                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                            }
                        }

                        HStack(spacing: 8) {
                            quickActionPill(title: "全不选", icon: "xmark.circle") {
                                KinoHaptics.shared.selection()
                                aggregator.excludeAllConfigurableSources()
                            }

                            quickActionPill(title: "全部开启 (\(descriptors.count))", icon: "checkmark.circle") {
                                KinoHaptics.shared.selection()
                                aggregator.enableAllConfigurableSources()
                            }

                            if aggregator.isUsingCustomSourceSelection {
                                quickActionPill(title: "恢复默认", icon: "arrow.counterclockwise") {
                                    KinoHaptics.shared.selection()
                                    aggregator.restoreAllExcludedSources()
                                }
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)

                    if descriptors.count > 8 {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(KinoTheme.Palette.textTertiary)
                            TextField(
                                "",
                                text: $filterText,
                                prompt: Text("筛选搜索源名称…").foregroundColor(KinoTheme.Palette.textTertiary)
                            )
                            .font(.system(size: 14))
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            if !filterText.isEmpty {
                                Button {
                                    filterText = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 14))
                                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.65)
                    }

                    ForEach([GlobalSearchScope.bilibili, .live, .vod], id: \.self) { groupScope in
                        if let items = grouped[groupScope], !items.isEmpty {
                            let groupEnabledCount = items.filter { !aggregator.isSourceExcluded($0.id) }.count
                            let allGroupEnabled = groupEnabledCount == items.count

                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .center) {
                                    KinoSectionHeader(groupScope.rawValue, badge: "\(groupEnabledCount)/\(items.count)")
                                    Spacer()
                                    Button {
                                        KinoHaptics.shared.selection()
                                        aggregator.setSourcesEnabled(items.map(\.id), enabled: !allGroupEnabled)
                                    } label: {
                                        Text(allGroupEnabled ? "清空本类" : "全选本类")
                                            .font(KinoTheme.Typography.micro)
                                            .foregroundStyle(KinoTheme.Palette.amberBright)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 4.5)
                                            .background(KinoTheme.Palette.amberGlow, in: Capsule(style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }

                                VStack(spacing: 0) {
                                    ForEach(Array(items.enumerated()), id: \.element.id) { idx, src in
                                        let isEnabled = !aggregator.isSourceExcluded(src.id)
                                        Button {
                                            KinoHaptics.shared.selection()
                                            aggregator.setSourceExcluded(src.id, excluded: isEnabled)
                                        } label: {
                                            HStack(spacing: 12) {
                                                Image(systemName: isEnabled ? "checkmark.circle.fill" : "circle")
                                                    .font(.system(size: 19, weight: .semibold))
                                                    .foregroundStyle(isEnabled ? KinoTheme.Palette.amber : KinoTheme.Palette.textTertiary)

                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(src.name)
                                                        .font(KinoTheme.Typography.cardTitle)
                                                        .foregroundStyle(isEnabled ? KinoTheme.Palette.textPrimary : KinoTheme.Palette.textTertiary)
                                                        .lineLimit(1)
                                                    Text(src.subtitle)
                                                        .font(KinoTheme.Typography.micro)
                                                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                                                        .lineLimit(1)
                                                }
                                                Spacer()
                                            }
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 11)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)

                                        if idx < items.count - 1 {
                                            Rectangle()
                                                .fill(KinoTheme.Palette.hairlineSubtle)
                                                .frame(height: 0.5)
                                                .padding(.horizontal, 14)
                                        }
                                    }
                                }
                                .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(ObsidianBackdrop(accentIntensity: 0.5))
            .navigationTitle("搜索源 (\(enabledCount)/\(descriptors.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(KinoTheme.Palette.amber)
                }
            }
        }
        .kinoThemedColorScheme()
    }

    private func quickActionPill(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(title)
                    .font(KinoTheme.Typography.micro)
            }
            .foregroundStyle(KinoTheme.Palette.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(KinoTheme.Palette.surfaceElevated, in: Capsule(style: .continuous))
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.6)
            }
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
    }
}

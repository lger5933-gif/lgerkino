import SwiftUI

/// Unified Global Search (全源并发聚合搜索) across TVBox/MacCMS/T4/CatVod VOD sites,
/// Angel Live platform plugins, and Bilibili videos + bangumi.
/// Supports streaming partial results, per-source timeout circuit-breaker telemetry,
/// source exclusion management, BV-code direct jump, and iPad Split View adaptive grids.
struct SearchView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var query: String = ""
    @State private var scope: GlobalSearchScope = .all
    @State private var selectedVodForDetail: VodItem?
    @State private var selectedBiliTarget: BiliDetailTarget?
    @State private var showingExclusionSheet: Bool = false
    @State private var resolvingLiveTitle: String?
    @State private var liveLaunchError: String?

    @FocusState private var isSearchFocused: Bool
    @Namespace private var scopeNamespace

    private var aggregator: SearchAggregator {
        container.searchAggregator
    }

    private var visibleGroups: [SearchSourceGroup] {
        aggregator.groups(for: scope)
    }

    var body: some View {
        GeometryReader { geo in
            let containerWidth = geo.size.width
            let hPad = KinoLayoutMetrics.horizontalPadding(forWidth: containerWidth, isRegular: horizontalSizeClass == .regular)
            let contentWidth = max(280, containerWidth - hPad * 2)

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

                        if aggregator.activeQuery.isEmpty {
                            recentSearchesSection
                            activeSourcesOverviewCard
                        } else if visibleGroups.isEmpty {
                            emptyOrLoadingResultsCard
                        } else {
                            streamingResultsList(contentWidth: contentWidth)
                        }
                    }
                    .padding(.horizontal, hPad)
                    .padding(.top, 12)
                    .padding(.bottom, horizontalSizeClass == .regular ? 36 : KinoTheme.Spacing.floatingDockClearance)
                }

                if let resolvingTitle = resolvingLiveTitle {
                    liveResolvingOverlay(title: resolvingTitle)
                }
            }
            .background(ObsidianBackdrop(accentIntensity: 0.68))
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: Binding(
                get: { selectedVodForDetail != nil },
                set: { if !$0 { selectedVodForDetail = nil } }
            )) {
                if let item = selectedVodForDetail {
                    VodDetailView(item: item)
                }
            }
            .navigationDestination(isPresented: Binding(
                get: { selectedBiliTarget != nil },
                set: { if !$0 { selectedBiliTarget = nil } }
            )) {
                if let target = selectedBiliTarget {
                    BilibiliDetailView(target: target)
                }
            }
            .sheet(isPresented: $showingExclusionSheet) {
                SearchSourceExclusionSheet()
                    .environmentObject(container)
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
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("聚合搜索")
                    .font(KinoTheme.Typography.pageTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Text("并发流式检索影视站点 · Angel Live 直播 · Bilibili")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
            }

            Spacer(minLength: 8)

            Button {
                KinoHaptics.shared.tap()
                showingExclusionSheet = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(aggregator.excludedSourceIds.isEmpty ? "搜索源" : "已排除 \(aggregator.excludedSourceIds.count)")
                        .font(KinoTheme.Typography.metaMedium)
                }
                .foregroundStyle(
                    aggregator.excludedSourceIds.isEmpty
                        ? KinoTheme.Palette.textSecondary
                        : KinoTheme.Palette.amberBright
                )
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .kinoGlassCard(
                    cornerRadius: KinoTheme.Radius.pill,
                    tintOpacity: 0.72,
                    highlighted: !aggregator.excludedSourceIds.isEmpty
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
                        ProgressView()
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

    // MARK: - Live Streaming Source Telemetry

    private var streamingTelemetryStrip: some View {
        let relevantProgress = scope == .all
            ? aggregator.sourceProgress
            : aggregator.sourceProgress.filter { $0.kind.scope == scope }
        let completed = relevantProgress.filter { $0.status.isTerminal }.count
        let total = relevantProgress.count
        let hits = aggregator.hitCount(for: scope)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if aggregator.isSearching {
                    KinoTelemetryBadge("并发检索 \(completed)/\(total)", tone: .amber, showDot: true)
                } else {
                    KinoTelemetryBadge("已完成 \(completed)/\(total) 源", tone: .online, showDot: true)
                }

                KinoTelemetryBadge("命中 \(hits) 条", tone: .neutral)

                if aggregator.timedOutSourceCount > 0 {
                    KinoTelemetryBadge("\(aggregator.timedOutSourceCount) 慢站已熔断", tone: .live)
                }

                Spacer()

                if !aggregator.isSearching {
                    Button {
                        KinoHaptics.shared.tap()
                        aggregator.search(keyword: aggregator.activeQuery, scope: scope)
                    } label: {
                        Label("重试", systemImage: "arrow.clockwise")
                            .font(KinoTheme.Typography.micro)
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                    }
                    .buttonStyle(.plain)
                }
            }

            if !relevantProgress.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(relevantProgress) { prog in
                            sourceProgressChip(prog)
                        }
                    }
                }
            }
        }
        .padding(12)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.68)
    }

    private func sourceProgressChip(_ prog: SearchSourceProgress) -> some View {
        let dotColor: Color
        switch prog.status {
        case .searching:
            dotColor = KinoTheme.Palette.amber
        case .succeeded(let count, _):
            dotColor = count > 0 ? KinoTheme.Palette.onlineGreen : KinoTheme.Palette.textTertiary
        case .timedOut:
            dotColor = KinoTheme.Palette.liveRed
        case .failed:
            dotColor = KinoTheme.Palette.warningAmber
        case .skipped:
            dotColor = KinoTheme.Palette.textTertiary
        }

        return HStack(spacing: 5) {
            Circle()
                .fill(dotColor)
                .frame(width: 6, height: 6)
            Text(prog.sourceName)
                .font(KinoTheme.Typography.micro)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .lineLimit(1)
            Text(prog.status.shortTelemetry)
                .font(KinoTheme.Typography.telemetry)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(KinoTheme.Palette.surfaceElevated.opacity(0.85), in: Capsule(style: .continuous))
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.5)
        }
    }

    // MARK: - Direct BV Code Shortcut

    private func directBvidBanner(bvid: String) -> some View {
        Button {
            KinoHaptics.shared.confirm()
            selectedBiliTarget = .video(bvid: bvid, initialCard: nil)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "bolt.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(KinoTheme.Palette.amber)

                VStack(alignment: .leading, spacing: 2) {
                    Text("直达 Bilibili 视频 · \(bvid)")
                        .font(KinoTheme.Typography.cardTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Text("已识别 BV 编号，点按立即加载 4K HDR DASH 详情页")
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(KinoTheme.Palette.amberBright)
            }
            .padding(14)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.78, highlighted: true)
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
            selectedVodForDetail = vod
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
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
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

    private func liveRoomCard(_ room: AngelLiveRoom) -> some View {
        Button {
            Task { await launchLiveRoom(room) }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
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
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(Color.black.opacity(0.72), in: Capsule(style: .continuous))
                    .padding(7)

                    if let watched = room.liveWatchedCount, !watched.isEmpty {
                        VStack {
                            Spacer()
                            HStack {
                                Spacer()
                                Text(watched)
                                    .font(KinoTheme.Typography.telemetry)
                                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2.5)
                                    .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                    .padding(6)
                            }
                        }
                    }
                }

                Text(room.roomTitle)
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .lineLimit(1)

                Text(room.userName)
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .lineLimit(1)
            }
            .padding(8)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.66)
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
    }

    private func biliVideoCard(_ card: BiliVideoCard) -> some View {
        Button {
            KinoHaptics.shared.tap()
            selectedBiliTarget = .video(bvid: card.bvid, initialCard: card)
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
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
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
            selectedBiliTarget = .bangumi(seasonId: card.seasonId, epId: nil, title: card.title, cover: card.cover)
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

            if aggregator.recentQueries.isEmpty {
                Text("输入片名、番剧、直播主播或 BV 号，即可全源并发检索")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
                    .padding(.vertical, 6)
            } else {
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

    private var activeSourcesOverviewCard: some View {
        let vodCount = container.store.mergedSites(includeHidden: false).filter { !$0.isUtilityStub && $0.searchable }.count
        let liveCount = container.store.enabledAngelLivePlugins.filter { $0.installed == true && $0.supportsSearch != false }.count
        let excludedCount = aggregator.excludedSourceIds.count

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                KinoTelemetryBadge("STREAMING AGGREGATOR", tone: .amber, showDot: true)
                Spacer()
                KinoTelemetryBadge("并发上限 \(aggregator.config.maxConcurrentSources) · 超时熔断", tone: .neutral)
            }

            HStack(spacing: 10) {
                sourceCountPill(icon: "film", title: "影视站点", value: "\(vodCount)")
                sourceCountPill(icon: "dot.radiowaves.left.and.right", title: "直播插件", value: "\(liveCount)")
                sourceCountPill(icon: "play.rectangle.on.rectangle", title: "Bilibili", value: container.bilibiliClient.isAuthenticated ? "已登录" : "游客")
            }

            if excludedCount > 0 {
                HStack {
                    Text("当前已排除 \(excludedCount) 个搜索源")
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                    Spacer()
                    Button("管理排除列表") {
                        showingExclusionSheet = true
                    }
                    .font(KinoTheme.Typography.metaMedium)
                    .foregroundStyle(KinoTheme.Palette.amberBright)
                }
            }
        }
        .padding(16)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.72)
    }

    private func sourceCountPill(icon: String, title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11.5))
                    .foregroundStyle(KinoTheme.Palette.amber)
                Text(title)
                    .font(KinoTheme.Typography.micro)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
            }
            Text(value)
                .font(KinoTheme.Typography.telemetryLarge)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(KinoTheme.Palette.surfaceElevated.opacity(0.75), in: RoundedRectangle(cornerRadius: KinoTheme.Radius.small, style: .continuous))
    }

    private var emptyOrLoadingResultsCard: some View {
        VStack(spacing: 12) {
            if aggregator.isSearching {
                ProgressView()
                    .tint(KinoTheme.Palette.amber)
                    .scaleEffect(1.1)
                Text("正在并发检索「\(aggregator.activeQuery)」…")
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Text("高速响应站点将优先流式呈现，慢站超过阈值自动熔断")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .multilineTextAlignment(.center)
            } else {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
                Text("当前分类暂无匹配结果")
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Text("可切换顶部分类胶囊、检查是否排除了目标站点，或尝试更精简的关键词。")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .padding(.horizontal, 20)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.68)
    }

    private func liveResolvingOverlay(title: String) -> some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView().tint(KinoTheme.Palette.amber)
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

    // MARK: - Actions

    private func submitQuery() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSearchFocused = false
        KinoHaptics.shared.confirm()
        aggregator.search(keyword: trimmed, scope: scope)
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
    @Environment(\.dismiss) private var dismiss

    private var aggregator: SearchAggregator {
        container.searchAggregator
    }

    var body: some View {
        let descriptors = aggregator.allConfigurableSources()
        let grouped = Dictionary(grouping: descriptors, by: { $0.kind.scope })

        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: KinoTheme.Spacing.lg) {
                    Text("关闭慢站或低相关度站点后，聚合搜索将自动跳过这些源，显著提升响应速度并降低耗电。")
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)

                    ForEach([GlobalSearchScope.bilibili, .live, .vod], id: \.self) { groupScope in
                        if let items = grouped[groupScope], !items.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                KinoSectionHeader(groupScope.rawValue, badge: "\(items.count) 源")

                                VStack(spacing: 0) {
                                    ForEach(Array(items.enumerated()), id: \.element.id) { idx, src in
                                        let isEnabled = !aggregator.isSourceExcluded(src.id)
                                        HStack(spacing: 12) {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(src.name)
                                                    .font(KinoTheme.Typography.cardTitle)
                                                    .foregroundStyle(isEnabled ? KinoTheme.Palette.textPrimary : KinoTheme.Palette.textTertiary)
                                                Text(src.subtitle)
                                                    .font(KinoTheme.Typography.micro)
                                                    .foregroundStyle(KinoTheme.Palette.textTertiary)
                                            }
                                            Spacer()
                                            Toggle("", isOn: Binding(
                                                get: { !aggregator.isSourceExcluded(src.id) },
                                                set: { enabled in
                                                    KinoHaptics.shared.selection()
                                                    aggregator.setSourceExcluded(src.id, excluded: !enabled)
                                                }
                                            ))
                                            .labelsHidden()
                                            .tint(KinoTheme.Palette.amber)
                                        }
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 11)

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
            .navigationTitle("聚合搜索源管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !aggregator.excludedSourceIds.isEmpty {
                        Button("全部启用") {
                            KinoHaptics.shared.confirm()
                            aggregator.restoreAllExcludedSources()
                        }
                        .foregroundStyle(KinoTheme.Palette.amberBright)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        dismiss()
                    }
                    .foregroundStyle(KinoTheme.Palette.amber)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

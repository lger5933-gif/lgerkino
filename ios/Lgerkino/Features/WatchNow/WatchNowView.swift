import SwiftUI

// MARK: - Unified Cross-Source Watch Now Models & Aggregator

public enum WatchNowSourceKind: String, Codable, Hashable, Sendable {
    case vod
    case bilibili
    case cloudDrive
    case live
}

public struct WatchNowEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: WatchNowSourceKind
    public let title: String
    public let episodeLabel: String
    public let sourceName: String
    public let posterURL: String
    public let position: Double
    public let duration: Double
    public let updatedAt: Double
    public let vodHistoryItem: WatchHistoryItem?
    public let biliCard: BiliVideoCard?

    public var progressFraction: Double {
        guard duration > 0 else { return 0 }
        return min(max(position / duration, 0), 1)
    }

    public var progressPercentText: String {
        "\(Int((progressFraction * 100).rounded()))%"
    }

    public var resumeTimeText: String {
        guard position > 0 else { return "从头开始" }
        let total = Int(position.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "从 %d:%02d:%02d 继续播放", h, m, s)
        }
        return String(format: "从 %02d:%02d 继续播放", m, s)
    }
}

public enum WatchNowAggregator {
    /// Merges VOD, Cloud Drive, and Bilibili watch history into a unified Up-Next list sorted by `updatedAt` descending.
    public static func mergeUpNext(
        vodHistory: [WatchHistoryItem],
        biliHistory: [BiliVideoCard],
        limit: Int = 5
    ) -> [WatchNowEntry] {
        var entries: [WatchNowEntry] = []

        for item in vodHistory {
            // Skip nearly-finished items unless duration is unknown
            if item.duration > 0 && item.progressFraction >= 0.96 {
                continue
            }
            let isCloud = item.siteId.hasPrefix("cloud:") || item.siteName.contains("网盘") || item.siteName.contains("WebDAV")
            entries.append(
                WatchNowEntry(
                    id: "vod:\(item.id)",
                    kind: isCloud ? .cloudDrive : .vod,
                    title: item.vodName,
                    episodeLabel: item.episodeName,
                    sourceName: item.siteName.isEmpty ? "点播片源" : item.siteName,
                    posterURL: item.vodPic,
                    position: item.position,
                    duration: item.duration,
                    updatedAt: item.updatedAt,
                    vodHistoryItem: item,
                    biliCard: nil
                )
            )
        }

        for card in biliHistory {
            let viewAtMs = card.pubDate > 1_000_000_000_000 ? card.pubDate : card.pubDate * 1000
            let dur = Double(max(0, card.durationSeconds))
            let pos = Double(max(0, card.progressSeconds ?? 0))
            entries.append(
                WatchNowEntry(
                    id: "bili:\(card.bvid)",
                    kind: .bilibili,
                    title: card.title,
                    episodeLabel: card.authorName.isEmpty ? "Bilibili" : card.authorName,
                    sourceName: "哔哩哔哩",
                    posterURL: card.cover,
                    position: pos,
                    duration: dur,
                    updatedAt: viewAtMs > 0 ? viewAtMs : 1,
                    vodHistoryItem: nil,
                    biliCard: card
                )
            )
        }

        let sorted = entries.sorted { $0.updatedAt > $1.updatedAt }
        if limit > 0 {
            return Array(sorted.prefix(limit))
        }
        return sorted
    }
}

// MARK: - Watch Now Home View (Warm Paper Editorial Cinema Redesign)

struct WatchNowView: View {
    @Environment(\.kinoGlassTheme) private var rawGlassTheme
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var bili: BilibiliClient
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.kinoAccentPalette) private var accentPalette

    var popToRootTrigger: Int = 0

    private var glassTheme: KinoGlassTheme { rawGlassTheme.resolved(for: colorScheme) }

    private enum Route: Hashable {
        case vodDetail(VodDetailRoute)
        case biliDetail(BiliDetailTarget)
        case biliSearch
        case cinema
        case bilibili
        case offlineDownloads
        case cloudFiles
    }

    @State private var navPath: [Route] = []
    @State private var viewportWidth: CGFloat = 393
    @State private var selectedHeroIndex: Int = 0
    @State private var biliRecentHistory: [BiliVideoCard] = []
    @State private var showingConfigCenter: Bool = false
    @StateObject private var embeddedBiliSearchSession = BilibiliSearchSession()

    private var upNextEntries: [WatchNowEntry] {
        WatchNowAggregator.mergeUpNext(
            vodHistory: container.store.history,
            biliHistory: biliRecentHistory,
            limit: 6
        )
    }

    private var safeHeroIndex: Int {
        guard !upNextEntries.isEmpty else { return 0 }
        return min(max(0, selectedHeroIndex), upNextEntries.count - 1)
    }

    private var activeHeroEntry: WatchNowEntry? {
        guard !upNextEntries.isEmpty else { return nil }
        return upNextEntries[safeHeroIndex]
    }

    private var primaryInk: Color { KinoTheme.Palette.textPrimary }
    private var secondaryInk: Color { KinoTheme.Palette.textSecondary }
    private var tertiaryInk: Color { KinoTheme.Palette.textTertiary }

    private var cardSurface: Color {
        switch glassTheme {
        case .daylight: return Color(hex: 0xFCFBF7)
        case .translucent: return Color.white.opacity(0.12)
        case .obsidian: return Color(hex: 0x1E1C19)
        }
    }

    private var cardStroke: Color {
        switch glassTheme {
        case .daylight: return Color(hex: 0x3A2E22).opacity(0.10)
        case .translucent: return Color.white.opacity(0.22)
        case .obsidian: return Color(hex: 0xF5EFE6).opacity(0.10)
        }
    }

    private var cardShadow: Color {
        glassTheme == .daylight
            ? Color(hex: 0x2B2118).opacity(0.08)
            : Color.black.opacity(0.32)
    }

    var body: some View {
        NavigationStack(path: $navPath) {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.75)

                ScrollView(showsIndicators: false) {
                    let hPad = KinoLayoutMetrics.horizontalPadding(
                        forWidth: viewportWidth,
                        isRegular: horizontalSizeClass == .regular
                    )

                    LazyVStack(alignment: .leading, spacing: 26) {
                        editorialTopBar
                            .padding(.horizontal, hPad)
                            .padding(.top, horizontalSizeClass == .regular ? 18 : 10)

                        if upNextEntries.isEmpty {
                            emptyHeroCard
                                .padding(.horizontal, hPad)
                        } else {
                            upNextFeatureSection(hPad: hPad)
                        }

                        quickAtelierShortcuts(hPad: hPad)

                        if !container.store.history.isEmpty {
                            continueWatchingShelf(hPad: hPad)
                        }

                        if !container.store.favorites.isEmpty || !container.store.liveFavorites.isEmpty {
                            favoritesShelf(hPad: hPad)
                        }

                        pinnedSourcesShelf(hPad: hPad)
                    }
                    .kinoDockClearance(sidebar: 52, extra: 34)
                }
                .refreshable {
                    await Task { @MainActor in
                        await refreshWatchNow()
                    }.value
                }
                .kinoSoftScrollEdge()
            }
            .kinoPageEntrance(offsetY: 8)
            .readViewportWidth($viewportWidth)
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .vodDetail(let payload):
                    VodDetailView(item: payload.item, initialAlternatives: payload.initialAlternatives)
                case .biliDetail(let target):
                    BilibiliDetailView(target: target)
                case .biliSearch:
                    BilibiliSearchView(session: embeddedBiliSearchSession) { target in
                        navPath.append(.biliDetail(target))
                    }
                case .cinema:
                    CinemaView(isEmbedded: true) { payload in
                        navPath.append(.vodDetail(payload))
                    }
                case .bilibili:
                    BilibiliView(
                        isEmbedded: true,
                        onOpenDetail: { target in
                            navPath.append(.biliDetail(target))
                        },
                        onOpenSearch: {
                            navPath.append(.biliSearch)
                        }
                    )
                case .offlineDownloads:
                    OfflineDownloadsView()
                case .cloudFiles:
                    CloudFilesBrowserView()
                }
            }
            .sheet(isPresented: $showingConfigCenter) {
                ConfigCenterSheet(initialTab: .cloudDrives)
                    .environmentObject(container)
                    .environment(\.kinoGlassTheme, container.glassTheme)
                    .environment(\.kinoAccentPalette, container.accentPalette)
            }
            .onChange(of: popToRootTrigger) { _ in
                if !navPath.isEmpty {
                    navPath.removeAll()
                }
            }
            .task(id: bili.isAuthenticated) {
                if bili.isAuthenticated {
                    if let res = try? await bili.fetchCloudHistory() {
                        biliRecentHistory = Array(res.items.prefix(6))
                    }
                } else {
                    biliRecentHistory = []
                }
            }
        }
    }

    private func refreshWatchNow() async {
        guard bili.isAuthenticated else {
            biliRecentHistory = []
            return
        }
        if let res = try? await bili.fetchCloudHistory() {
            biliRecentHistory = Array(res.items.prefix(6))
        }
    }

    // MARK: - Editorial Header

    private var editorialTopBar: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 3) {
                Text("LGERKINO · PRIVATE CINEMA")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .tracking(1.3)
                    .foregroundStyle(tertiaryInk)

                Text("现在观看")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(primaryInk)
            }

            Spacer()

            Menu {
                if let active = activeHeroEntry, let vodHist = active.vodHistoryItem {
                    Button(role: .destructive) {
                        KinoHaptics.shared.tap()
                        container.store.removeHistory(id: vodHist.id)
                    } label: {
                        Label("从待播清单移除", systemImage: "trash")
                    }
                }
                if !container.store.history.isEmpty {
                    Button(role: .destructive) {
                        KinoHaptics.shared.tap()
                        container.store.clearHistory()
                    } label: {
                        Label("清空观影历史", systemImage: "xmark.bin")
                    }
                }
                Button {
                    KinoHaptics.shared.tap()
                    navPath.append(.cinema)
                } label: {
                    Label("打开全部片源", systemImage: "film.stack")
                }
                Button {
                    KinoHaptics.shared.tap()
                    navPath.append(.bilibili)
                } label: {
                    Label("进入 Bilibili 专区", systemImage: "play.tv")
                }
                Button {
                    KinoHaptics.shared.tap()
                    showingConfigCenter = true
                } label: {
                    Label("配置中心", systemImage: "slider.horizontal.3")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(primaryInk)
                    .frame(width: 38, height: 38)
                    .background(cardSurface, in: Circle())
                    .overlay {
                        Circle().strokeBorder(cardStroke, lineWidth: 0.7)
                    }
                    .shadow(color: cardShadow, radius: 8, x: 0, y: 3)
            }
            .accessibilityLabel("更多操作")
        }
    }

    // MARK: - Framed Archival Up-Next Hero Card

    private func upNextFeatureSection(hPad: CGFloat) -> some View {
        let isRegular = horizontalSizeClass == .regular
        let imageHeight: CGFloat = isRegular ? 240 : 196
        let pagerHeight: CGFloat = isRegular ? 404 : 362

        return VStack(alignment: .leading, spacing: 10) {
            TabView(selection: $selectedHeroIndex) {
                ForEach(Array(upNextEntries.enumerated()), id: \.element.id) { index, entry in
                    upNextEditorialCard(entry: entry, imageHeight: imageHeight)
                        .padding(.horizontal, hPad)
                        .padding(.vertical, 4)
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: pagerHeight)

            if upNextEntries.count > 1 {
                HStack(spacing: 6) {
                    Spacer()
                    ForEach(0..<upNextEntries.count, id: \.self) { idx in
                        Capsule(style: .continuous)
                            .fill(idx == safeHeroIndex ? accentPalette.primary : tertiaryInk.opacity(0.32))
                            .frame(width: idx == safeHeroIndex ? 18 : 5.5, height: 5.5)
                            .animation(KinoTheme.Motion.snappy, value: safeHeroIndex)
                    }
                    Spacer()
                }
            }
        }
    }

    private func upNextEditorialCard(entry: WatchNowEntry, imageHeight: CGFloat) -> some View {
        let episode = KinoEpisodeTitle.clean(entry.episodeLabel)
        let sourceTag = entry.kind == .bilibili ? "哔哩哔哩" : entry.sourceName

        return VStack(alignment: .leading, spacing: 0) {
            // 16:9 clean artwork window — no giant overlaid typography
            Button {
                KinoHaptics.shared.tap()
                openWatchNowEntry(entry)
            } label: {
                ZStack(alignment: .bottom) {
                    KinoPosterImage(
                        urlString: KinoHeroArtwork.highResPoster(entry.posterURL),
                        cornerRadius: 0,
                        placeholderIcon: entry.kind == .bilibili ? "play.tv" : "film",
                        maxPixelSize: 960,
                        showBorder: false
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: imageHeight)
                    .clipped()

                    // Restrained bottom vignette only for progress rail legibility
                    LinearGradient(
                        colors: [Color.clear, Color(hex: 0x1A1510).opacity(0.56)],
                        startPoint: UnitPoint(x: 0.5, y: 0.58),
                        endPoint: .bottom
                    )
                    .frame(height: imageHeight)
                    .allowsHitTesting(false)

                    // Top floating source & progress chips
                    VStack {
                        HStack {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(entry.kind == .bilibili ? KinoTheme.Palette.bilibiliPink : accentPalette.primary)
                                    .frame(width: 6, height: 6)
                                Text(sourceTag)
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color(hex: 0x1C1814).opacity(0.68), in: Capsule(style: .continuous))

                            Spacer()

                            if entry.duration > 0 {
                                Text(entry.progressPercentText)
                                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.94))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4.5)
                                    .background(Color(hex: 0x1C1814).opacity(0.64), in: Capsule(style: .continuous))
                            }
                        }
                        .padding(12)

                        Spacer()

                        if entry.duration > 0 {
                            GeometryReader { barGeo in
                                ZStack(alignment: .leading) {
                                    Capsule(style: .continuous)
                                        .fill(Color.white.opacity(0.30))
                                    Capsule(style: .continuous)
                                        .fill(accentPalette.primary)
                                        .frame(width: max(8, barGeo.size.width * entry.progressFraction))
                                }
                            }
                            .frame(height: 3.5)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 10)
                        }
                    }
                    .frame(height: imageHeight)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Editorial warm-paper info & CTA block
            VStack(alignment: .leading, spacing: 8) {
                Text(entry.title)
                    .font(.system(size: 17.5, weight: .semibold))
                    .foregroundStyle(primaryInk)
                    .lineLimit(2)
                    .lineSpacing(2)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 6) {
                    if !episode.isEmpty {
                        Text(episode)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(secondaryInk)
                            .lineLimit(1)
                    }
                    if !episode.isEmpty && entry.duration > 0 {
                        Text("·")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(tertiaryInk)
                    }
                    Text(entry.resumeTimeText)
                        .font(.system(size: 12, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(tertiaryInk)
                        .lineLimit(1)
                }

                HStack(spacing: 10) {
                    Button {
                        KinoHaptics.shared.tap()
                        openWatchNowEntry(entry)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 12.5, weight: .bold))
                            Text("继续播放")
                                .font(.system(size: 14.5, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(
                            Capsule(style: .continuous)
                                .fill(accentPalette.primary)
                        )
                        .shadow(color: accentPalette.primary.opacity(0.28), radius: 8, x: 0, y: 4)
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))

                    if upNextEntries.count > 1 {
                        Button {
                            KinoHaptics.shared.selection()
                            withAnimation(KinoTheme.Motion.snappy) {
                                selectedHeroIndex = (safeHeroIndex + 1) % upNextEntries.count
                            }
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(secondaryInk)
                                .frame(width: 42, height: 42)
                                .background(
                                    KinoTheme.Palette.canvasRecessed,
                                    in: Circle()
                                )
                                .overlay {
                                    Circle().strokeBorder(cardStroke, lineWidth: 0.6)
                                }
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
                        .accessibilityLabel("切换下一条待播")
                    }
                }
                .padding(.top, 2)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .background(cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(cardStroke, lineWidth: 0.7)
        }
        .shadow(color: cardShadow, radius: 14, x: 0, y: 6)
    }

    private var emptyHeroCard: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(accentPalette.primary.opacity(0.12))
                    .frame(width: 56, height: 56)
                Image(systemName: "play.tv.fill")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(accentPalette.primary)
            }

            VStack(spacing: 6) {
                Text("开启你的私人影院")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(primaryInk)

                Text("观看点播剧集、Bilibili 4K 或网盘原盘后，进度会自动汇入待播清单")
                    .font(.system(size: 13.5))
                    .foregroundStyle(secondaryInk)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .padding(.horizontal, 12)
            }

            HStack(spacing: 10) {
                Button {
                    KinoHaptics.shared.tap()
                    navPath.append(.cinema)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "film.stack")
                            .font(.system(size: 13, weight: .semibold))
                        Text("浏览片源")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 11)
                    .background(accentPalette.primary, in: Capsule(style: .continuous))
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))

                Button {
                    KinoHaptics.shared.tap()
                    navPath.append(.bilibili)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play.tv")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Bilibili")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(primaryInk)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .background(KinoTheme.Palette.canvasRecessed, in: Capsule(style: .continuous))
                    .overlay {
                        Capsule(style: .continuous).strokeBorder(cardStroke, lineWidth: 0.6)
                    }
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 20)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(cardStroke, lineWidth: 0.7)
        }
        .shadow(color: cardShadow, radius: 12, x: 0, y: 5)
    }

    // MARK: - Quick Atelier Shortcuts

    private func quickAtelierShortcuts(hPad: CGFloat) -> some View {
        HStack(spacing: 10) {
            atelierShortcutTile(icon: "film.stack", title: "片源", tint: accentPalette.primary) {
                navPath.append(.cinema)
            }
            atelierShortcutTile(icon: "play.tv", title: "B站", tint: KinoTheme.Palette.bilibiliPink) {
                navPath.append(.bilibili)
            }
            atelierShortcutTile(icon: "externaldrive.connected.to.line.below", title: "网盘", tint: Color(hex: 0x5B7EA6)) {
                navPath.append(.cloudFiles)
            }
            atelierShortcutTile(icon: "arrow.down.circle", title: "离线", tint: KinoTheme.Palette.onlineGreen) {
                navPath.append(.offlineDownloads)
            }
        }
        .padding(.horizontal, hPad)
    }

    private func atelierShortcutTile(
        icon: String,
        title: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            KinoHaptics.shared.tap()
            action()
        } label: {
            VStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 34, height: 34)
                    .background(tint.opacity(glassTheme == .daylight ? 0.12 : 0.18), in: Circle())

                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(primaryInk)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(cardStroke, lineWidth: 0.65)
            }
            .shadow(color: cardShadow.opacity(0.65), radius: 6, x: 0, y: 2)
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
    }

    // MARK: - Continue Watching Shelf

    private func continueWatchingShelf(hPad: CGFloat) -> some View {
        let cardWidth: CGFloat = horizontalSizeClass == .regular ? 260 : 216
        let cardHeight: CGFloat = cardWidth * 9 / 16

        return VStack(alignment: .leading, spacing: 12) {
            shelfHeader(title: "继续观看", trailingText: "足迹") {
                container.selectTab(.library)
            }
            .padding(.horizontal, hPad)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 13) {
                    ForEach(container.store.history.prefix(16)) { hist in
                        let isFav = container.store.isFavorited(showId: hist.id)
                        Button {
                            KinoHaptics.shared.tap()
                            navPath.append(.vodDetail(VodDetailRoute(item: hist.asVodItem)))
                        } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                ZStack(alignment: .bottomLeading) {
                                    KinoPosterImage(
                                        urlString: hist.vodPic,
                                        cornerRadius: 14,
                                        maxPixelSize: 480,
                                        showBorder: true
                                    )
                                    .frame(width: cardWidth, height: cardHeight)

                                    LinearGradient(
                                        colors: [Color.clear, Color(hex: 0x1A1510).opacity(0.68)],
                                        startPoint: UnitPoint(x: 0.5, y: 0.45),
                                        endPoint: .bottom
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .allowsHitTesting(false)

                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack(spacing: 5) {
                                            if isFav {
                                                Image(systemName: "heart.fill")
                                                    .font(.system(size: 9.5, weight: .bold))
                                                    .foregroundStyle(accentPalette.bright)
                                            }
                                            Text(KinoEpisodeTitle.clean(hist.episodeName))
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(Color.white.opacity(0.95))
                                                .lineLimit(1)
                                            Spacer(minLength: 4)
                                            Text("\(Int((hist.progressFraction * 100).rounded()))%")
                                                .font(KinoTheme.Typography.progressMetric)
                                                .foregroundStyle(Color.white.opacity(0.86))
                                        }
                                        GeometryReader { bar in
                                            ZStack(alignment: .leading) {
                                                Capsule(style: .continuous)
                                                    .fill(Color.white.opacity(0.28))
                                                Capsule(style: .continuous)
                                                    .fill(accentPalette.primary)
                                                    .frame(width: max(5, bar.size.width * hist.progressFraction))
                                            }
                                        }
                                        .frame(height: 3)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.bottom, 9)
                                }
                                .frame(width: cardWidth, height: cardHeight)
                                .shadow(color: cardShadow.opacity(0.8), radius: 8, x: 0, y: 3)

                                Text(hist.vodName)
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(primaryInk)
                                    .lineLimit(1)

                                Text(hist.siteName)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(secondaryInk)
                                    .lineLimit(1)
                            }
                            .frame(width: cardWidth, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
                        .contextMenu {
                            Button {
                                _ = container.store.toggleFavorite(from: hist.asVodItem)
                            } label: {
                                Label(isFav ? "取消收藏" : "收藏", systemImage: isFav ? "heart.slash" : "heart")
                            }
                            Button(role: .destructive) {
                                container.store.removeHistory(id: hist.id)
                            } label: {
                                Label("从继续观看移除", systemImage: "trash")
                            }
                        }
                    }
                }
                .padding(.horizontal, hPad)
            }
        }
    }

    // MARK: - Favorites Shelf (VOD + Live Unified)

    private func favoritesShelf(hPad: CGFloat) -> some View {
        let cardWidth: CGFloat = horizontalSizeClass == .regular ? 136 : 112
        let cardHeight: CGFloat = cardWidth * 1.44

        return VStack(alignment: .leading, spacing: 12) {
            shelfHeader(title: "我的收藏", trailingText: "全部") {
                container.selectTab(.library)
            }
            .padding(.horizontal, hPad)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(container.store.favorites.prefix(16)) { fav in
                        VStack(alignment: .leading, spacing: 6) {
                            KinoPosterImage(
                                urlString: fav.vodPic,
                                cornerRadius: 12,
                                maxPixelSize: 360,
                                showBorder: true
                            )
                            .frame(width: cardWidth, height: cardHeight)
                            .shadow(color: cardShadow.opacity(0.75), radius: 7, x: 0, y: 3)

                            Text(fav.vodName)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(primaryInk)
                                .lineLimit(1)

                            Text(fav.siteName)
                                .font(.system(size: 11))
                                .foregroundStyle(secondaryInk)
                                .lineLimit(1)
                        }
                        .frame(width: cardWidth, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            KinoHaptics.shared.tap()
                            navPath.append(.vodDetail(VodDetailRoute(item: fav.asVodItem)))
                        }
                    }

                    ForEach(container.store.liveFavorites.prefix(8)) { liveFav in
                        VStack(alignment: .leading, spacing: 6) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(KinoTheme.Palette.canvasRecessed)
                                KinoPosterImage(
                                    urlString: liveFav.logo ?? "",
                                    cornerRadius: 12,
                                    placeholderIcon: "dot.radiowaves.left.and.right",
                                    maxPixelSize: 320,
                                    showBorder: true
                                )
                            }
                            .frame(width: cardWidth, height: cardHeight)
                            .shadow(color: cardShadow.opacity(0.75), radius: 7, x: 0, y: 3)

                            Text(liveFav.channelName)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(primaryInk)
                                .lineLimit(1)

                            Text("直播 · \(liveFav.sourceName)")
                                .font(.system(size: 11))
                                .foregroundStyle(secondaryInk)
                                .lineLimit(1)
                        }
                        .frame(width: cardWidth, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            KinoHaptics.shared.tap()
                            container.selectTab(.live)
                        }
                    }
                }
                .padding(.horizontal, hPad)
            }
        }
    }

    // MARK: - Frequent Sources Shelf

    private func pinnedSourcesShelf(hPad: CGFloat) -> some View {
        let sites = container.store.mergedSites(includeHidden: false).filter { !$0.isUtilityStub }

        return VStack(alignment: .leading, spacing: 12) {
            shelfHeader(title: "常看片源", trailingText: "全部") {
                navPath.append(.cinema)
            }
            .padding(.horizontal, hPad)

            if !sites.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(sites.prefix(12)) { site in
                            Button {
                                KinoHaptics.shared.selection()
                                container.isCinemaAggregatedMode = false
                                container.selectSite(site)
                                navPath.append(.cinema)
                            } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(accentPalette.primary)
                                        .frame(width: 6, height: 6)
                                    Text(site.name)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(primaryInk)
                                }
                                .padding(.horizontal, 13)
                                .padding(.vertical, 8.5)
                                .background(cardSurface, in: Capsule(style: .continuous))
                                .overlay {
                                    Capsule(style: .continuous).strokeBorder(cardStroke, lineWidth: 0.65)
                                }
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                        }
                    }
                    .padding(.horizontal, hPad)
                }
            }
        }
    }

    private func shelfHeader(title: String, trailingText: String? = nil, action: @escaping () -> Void) -> some View {
        Button {
            KinoHaptics.shared.tap()
            action()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(title)
                    .font(.system(size: 18.5, weight: .bold))
                    .foregroundStyle(primaryInk)
                Spacer()
                HStack(spacing: 3) {
                    if let trailingText {
                        Text(trailingText)
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(secondaryInk)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func openWatchNowEntry(_ entry: WatchNowEntry) {
        switch entry.kind {
        case .vod, .cloudDrive:
            if let item = entry.vodHistoryItem?.asVodItem {
                navPath.append(.vodDetail(VodDetailRoute(item: item)))
            }
        case .bilibili:
            if let card = entry.biliCard {
                navPath.append(.biliDetail(.video(bvid: card.bvid, initialCard: card)))
            }
        case .live:
            container.selectTab(.live)
        }
    }
}

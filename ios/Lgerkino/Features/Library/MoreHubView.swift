import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Self-Contained Editorial Passport Tokens & Helpers

private enum PassportPalette {
    /// Warm rice paper (light) / Obsidian darkroom (dark)
    static let canvas = KinoDynamicColor.make(dark: 0x0F0E0D, light: 0xF5F1E8)
    /// Archival ticket surface (light) / Elevated obsidian (dark)
    static let paper = KinoDynamicColor.make(dark: 0x1A1816, light: 0xFBF9F4)
    /// Subtle recessed paper tone
    static let recessed = KinoDynamicColor.make(dark: 0x24211E, light: 0xEDE7DC)
    /// Unified icon & primary ink: warm charcoal (light) / warm ivory (dark)
    static let ink = KinoDynamicColor.make(dark: 0xF4F0E8, light: 0x1F1C19)
    /// Muted ink: warm gray (light) / warm stone (dark)
    static let inkMuted = KinoDynamicColor.make(dark: 0xA8A095, light: 0x7D756D)
    /// Faint archival ink
    static let inkFaint = KinoDynamicColor.make(dark: 0x6F6860, light: 0xA49B91)
    /// Default soul accent: Cinnabar Terracotta
    static let cinnabar = KinoDynamicColor.make(dark: 0xDC6B4E, light: 0xB84A32)
    /// Soft cinnabar tint
    static let cinnabarWash = KinoDynamicColor.make(dark: 0xDC6B4E, darkOpacity: 0.14, light: 0xB84A32, lightOpacity: 0.08)
    /// Hairline frame strokes
    static let hairline = KinoDynamicColor.make(dark: 0xF4F0E8, darkOpacity: 0.10, light: 0x1F1C19, lightOpacity: 0.10)
    static let hairlineSubtle = KinoDynamicColor.make(dark: 0xF4F0E8, darkOpacity: 0.06, light: 0x1F1C19, lightOpacity: 0.07)
    static let hairlineStrong = KinoDynamicColor.make(dark: 0xF4F0E8, darkOpacity: 0.18, light: 0x1F1C19, lightOpacity: 0.16)
    /// Subtle contact shadow for archival ticket
    static let ticketShadow = KinoDynamicColor.make(dark: 0x000000, darkOpacity: 0.34, light: 0x1F1C19, lightOpacity: 0.06)
}

private enum PassportType {
    static func serifTitle(size: CGFloat) -> Font {
        #if canImport(UIKit)
        let candidates = ["STSongti-SC-Bold", "Songti SC", "SourceHanSerifSC-SemiBold", "NotoSerifSC-SemiBold"]
        for name in candidates {
            if UIFont(name: name, size: size) != nil {
                return .custom(name, size: size)
            }
        }
        #endif
        return .system(size: size, weight: .semibold, design: .serif)
    }

    static func mono(size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced).monospacedDigit()
    }
}

private struct PassportBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack(alignment: .top) {
            PassportPalette.canvas
            RadialGradient(
                colors: [
                    (colorScheme == .dark
                        ? Color(hex: 0xDC6B4E, opacity: 0.07)
                        : Color(hex: 0xB84A32, opacity: 0.03)),
                    Color.clear
                ],
                center: UnitPoint(x: 0.78, y: -0.04),
                startRadius: 12,
                endRadius: 420
            )
            .allowsHitTesting(false)
        }
        .ignoresSafeArea()
    }
}

private struct PassportCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(PassportPalette.paper)
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(PassportPalette.hairline, lineWidth: 0.5)
            }
            .shadow(color: PassportPalette.ticketShadow, radius: 6, x: 0, y: 2)
    }
}

private extension View {
    func passportCard(cornerRadius: CGFloat = 16) -> some View {
        modifier(PassportCardModifier(cornerRadius: cornerRadius))
    }
}

private struct PassportDashedRule: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

private struct PassportCollageItem: Identifiable {
    let id: String
    let urlString: String
    let placeholderIcon: String
}

// MARK: - MoreHubView (片源 & 个人策展护照)

/// Sources & Cultural Archive Hub (片源) — Features the Monthly Film & Music Curatorial Passport Card,
/// Cinema/Bilibili/Music/Cloud portals, Cloud/Sync Config, Theme & Dock Customizer (4/5-slot resilient),
/// and playback/storage preferences.
struct MoreHubView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var popToRootTrigger: Int = 0

    private enum Route: Hashable {
        case cinema
        case bilibili
        case biliSearch
        case vodDetail(VodDetailRoute)
        case biliDetail(BiliDetailTarget)
        case offlineDownloads
        case cloudFiles
        case localAndCloudMusic

        var hidesRootDock: Bool {
            switch self {
            case .vodDetail, .biliDetail, .biliSearch:
                return true
            case .cinema, .bilibili, .offlineDownloads, .cloudFiles, .localAndCloudMusic:
                return false
            }
        }
    }

    @State private var navPath: [Route] = []
    @StateObject private var embeddedBiliSearchSession = BilibiliSearchSession()
    @State private var viewportWidth: CGFloat = 393
    @State private var cacheSizeLabel: String = "计算中…"
    @State private var cacheCleaned: Bool = false

    @State private var showingHistorySheet: Bool = false
    @State private var showingFavoritesSheet: Bool = false
    @State private var showingSyncCenter: Bool = false
    @State private var showingSourceManager: Bool = false
    @State private var showingDanmuConfig: Bool = false
    @State private var showingAngelLiveConfig: Bool = false
    @State private var showingIPTVManager: Bool = false
    @State private var showingConfigCenter: Bool = false
    @State private var configCenterTab: ConfigCenterSheet.ConfigTab = .cloudDrives

    private let holdSpeedOptions: [Double] = [1.5, 2.0, 2.5, 3.0]

    private var issueStampText: String {
        let components = Calendar.current.dateComponents([.year, .month], from: Date())
        let year = components.year ?? 2026
        let month = components.month ?? 12
        return String(format: "ARCHIVE · %04d.%02d", year, month)
    }

    var body: some View {
        NavigationStack(path: $navPath) {
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 20) {
                    header
                    curatorialPassportCard
                    contentGroup
                    managementCard
                    playbackPreferencesCard
                    appearanceSection
                    dockCustomizerSection
                    storageCard
                }
                .frame(maxWidth: 1080, alignment: .leading)
                .padding(.horizontal, KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular))
                .padding(.top, 12)
                .kinoDockClearance(sidebar: 52, extra: 34)
                .frame(maxWidth: .infinity)
            }
            .kinoSoftScrollEdge()
            .kinoPageEntrance(offsetY: 8)
            .readViewportWidth($viewportWidth)
            .background(PassportBackdrop())
            .navigationDestination(for: Route.self) { route in
                switch route {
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
                case .biliSearch:
                    BilibiliSearchView(session: embeddedBiliSearchSession) { target in
                        navPath.append(.biliDetail(target))
                    }
                case .vodDetail(let payload):
                    VodDetailView(item: payload.item, initialAlternatives: payload.initialAlternatives)
                case .biliDetail(let target):
                    BilibiliDetailView(target: target)
                case .offlineDownloads:
                    OfflineDownloadsView()
                case .cloudFiles:
                    CloudFilesBrowserView()
                case .localAndCloudMusic:
                    LocalAndCloudMusicView()
                }
            }
            .onChange(of: popToRootTrigger) { _ in
                if !navPath.isEmpty {
                    navPath.removeAll()
                }
            }
            .onAppear {
                container.setTabNavigationDepth(navPath.filter(\.hidesRootDock).count, for: .library)
            }
            .onChange(of: navPath) { newPath in
                container.setTabNavigationDepth(newPath.filter(\.hidesRootDock).count, for: .library)
            }
            .task {
                cacheCleaned = false
                let sizeText = await Task.detached(priority: .utility) {
                    KinoImageCache.shared.formattedDiskCacheSize()
                }.value
                cacheSizeLabel = sizeText
            }
            .sheet(isPresented: $showingHistorySheet) {
                WatchHistorySheet()
                    .environmentObject(container)
                    .environment(\.kinoGlassTheme, container.glassTheme)
                    .environment(\.kinoAccentPalette, container.accentPalette)
            }
            .sheet(isPresented: $showingFavoritesSheet) {
                FavoritesSheet()
                    .environmentObject(container)
                    .environment(\.kinoGlassTheme, container.glassTheme)
                    .environment(\.kinoAccentPalette, container.accentPalette)
            }
            .sheet(isPresented: $showingSyncCenter) {
                SyncAndBackupSheet()
                    .environmentObject(container)
                    .environment(\.kinoGlassTheme, container.glassTheme)
                    .environment(\.kinoAccentPalette, container.accentPalette)
            }
            .sheet(isPresented: $showingSourceManager) {
                SourceManagerSheet()
                    .environmentObject(container)
                    .environment(\.kinoGlassTheme, container.glassTheme)
                    .environment(\.kinoAccentPalette, container.accentPalette)
            }
            .sheet(isPresented: $showingDanmuConfig) {
                DanmuConfigSheet()
                    .environmentObject(container)
                    .environment(\.kinoGlassTheme, container.glassTheme)
                    .environment(\.kinoAccentPalette, container.accentPalette)
            }
            .sheet(isPresented: $showingAngelLiveConfig) {
                AngelLiveConfigSheet()
                    .environmentObject(container)
                    .environment(\.kinoGlassTheme, container.glassTheme)
                    .environment(\.kinoAccentPalette, container.accentPalette)
            }
            .sheet(isPresented: $showingIPTVManager) {
                IPTVSourceManagerSheet()
                    .environmentObject(container)
                    .environment(\.kinoGlassTheme, container.glassTheme)
                    .environment(\.kinoAccentPalette, container.accentPalette)
            }
            .sheet(isPresented: $showingConfigCenter) {
                ConfigCenterSheet(
                    initialTab: configCenterTab,
                    onOpenSyncCenter: { showingSyncCenter = true },
                    onOpenSourceManager: { showingSourceManager = true }
                )
                .environmentObject(container)
                .environment(\.kinoGlassTheme, container.glassTheme)
                .environment(\.kinoAccentPalette, container.accentPalette)
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("片源")
                .font(PassportType.serifTitle(size: 32))
                .foregroundStyle(PassportPalette.ink)
            Spacer()
            Text("v\(container.telemetry.appVersion) · \(container.telemetry.buildNumber)")
                .font(PassportType.mono(size: 10.5, weight: .regular))
                .foregroundStyle(PassportPalette.inkFaint)
        }
    }

    // MARK: - Monthly Film & Music Curatorial Passport Card

    private var passportCollageItems: [PassportCollageItem] {
        var result: [PassportCollageItem] = []
        var seenURLs = Set<String>()

        let musicStore = container.musicCoordinator.store
        let candidateTracks = musicStore.favoriteTracks + musicStore.historyTracks
        for track in candidateTracks {
            guard result.count < 3 else { break }
            if let url = track.artworkURL?.trimmingCharacters(in: .whitespacesAndNewlines),
               !url.isEmpty,
               seenURLs.insert(url).inserted {
                result.append(PassportCollageItem(id: "m-\(track.id)", urlString: url, placeholderIcon: "music.note"))
            }
        }

        if result.count < 3 {
            let sortedHistory = container.store.history.sorted { $0.updatedAt > $1.updatedAt }
            for item in sortedHistory {
                guard result.count < 3 else { break }
                let url = item.vodPic.trimmingCharacters(in: .whitespacesAndNewlines)
                if !url.isEmpty, seenURLs.insert(url).inserted {
                    result.append(PassportCollageItem(id: "f-\(item.id)", urlString: url, placeholderIcon: "film"))
                }
            }
        }

        return result
    }

    private var formattedListeningMetric: (value: String, unit: String) {
        let historyTracks = container.musicCoordinator.store.historyTracks
        guard !historyTracks.isEmpty else {
            return ("0", "首听过")
        }
        let totalSeconds = historyTracks.reduce(0.0) { partial, track in
            partial + (track.duration > 0 ? track.duration : 210.0)
        }
        let totalMinutes = Int((totalSeconds / 60.0).rounded())
        if totalMinutes >= 60 {
            let hours = totalSeconds / 3600.0
            return (String(format: "%.1f", hours), "小时 · \(historyTracks.count) 首")
        }
        return ("\(max(1, totalMinutes))", "分钟 · \(historyTracks.count) 首")
    }

    private var passportLatestSubtitle: String {
        if let recentFilm = container.store.history.max(by: { $0.updatedAt < $1.updatedAt }) {
            return "最近观影 · \(recentFilm.vodName)"
        }
        if let recentTrack = container.musicCoordinator.store.historyTracks.first {
            return "最近聆听 · \(recentTrack.title)"
        }
        return "尚未留下本月观影与听歌记录"
    }

    private var curatorialPassportCard: some View {
        let collage = passportCollageItems
        let listenMetric = formattedListeningMetric
        let watchedCount = container.store.history.count
        let favCount = container.store.favorites.count

        return VStack(spacing: 0) {
            // Top archival ticket stamp bar
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(PassportPalette.cinnabar)
                        .frame(width: 5, height: 5)
                    Text(issueStampText)
                        .font(PassportType.mono(size: 10.5, weight: .semibold))
                        .tracking(0.8)
                        .foregroundStyle(PassportPalette.ink)
                }

                Spacer()

                Text("CURATORIAL PASS")
                    .font(PassportType.mono(size: 9.5, weight: .medium))
                    .tracking(1.1)
                    .foregroundStyle(PassportPalette.inkFaint)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            // Dashed archival perforation line with side punch-out notches
            ZStack {
                PassportDashedRule()
                    .stroke(PassportPalette.hairlineStrong, style: StrokeStyle(lineWidth: 0.6, dash: [4, 4]))
                    .frame(height: 1)
                    .padding(.horizontal, 14)

                HStack {
                    Circle()
                        .fill(PassportPalette.canvas)
                        .frame(width: 10, height: 10)
                        .overlay {
                            Circle().strokeBorder(PassportPalette.hairline, lineWidth: 0.5)
                        }
                        .offset(x: -5)
                    Spacer()
                    Circle()
                        .fill(PassportPalette.canvas)
                        .frame(width: 10, height: 10)
                        .overlay {
                            Circle().strokeBorder(PassportPalette.hairline, lineWidth: 0.5)
                        }
                        .offset(x: 5)
                }
            }
            .frame(height: 10)

            // Main ticket body: Left album/film collage + Right tabular mono metrics
            HStack(alignment: .center, spacing: 16) {
                Button {
                    KinoHaptics.shared.tap()
                    showingHistorySheet = true
                } label: {
                    passportCollageWall(collage)
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                .accessibilityLabel("查看观影足迹")

                VStack(alignment: .leading, spacing: 10) {
                    // Listening metric
                    Button {
                        KinoHaptics.shared.tap()
                        container.enterMusicMode()
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(listenMetric.value)
                                .font(PassportType.mono(size: 20, weight: .semibold))
                                .foregroundStyle(PassportPalette.ink)
                            Text(listenMetric.unit)
                                .font(.system(size: 11, weight: .regular))
                                .foregroundStyle(PassportPalette.inkMuted)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Image(systemName: "waveform")
                                .font(.system(size: 10.5))
                                .foregroundStyle(PassportPalette.inkFaint)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Rectangle()
                        .fill(PassportPalette.hairlineSubtle)
                        .frame(height: 0.5)

                    // Film history & Favorites side-by-side tabular mono metrics
                    HStack(spacing: 16) {
                        Button {
                            KinoHaptics.shared.tap()
                            showingHistorySheet = true
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(watchedCount)")
                                    .font(PassportType.mono(size: 18, weight: .semibold))
                                    .foregroundStyle(PassportPalette.ink)
                                Text("观影足迹")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(PassportPalette.inkMuted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Rectangle()
                            .fill(PassportPalette.hairlineSubtle)
                            .frame(width: 0.5, height: 28)

                        Button {
                            KinoHaptics.shared.tap()
                            showingFavoritesSheet = true
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(favCount)")
                                    .font(PassportType.mono(size: 18, weight: .semibold))
                                    .foregroundStyle(favCount > 0 ? PassportPalette.cinnabar : PassportPalette.ink)
                                Text("收藏档案")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(PassportPalette.inkMuted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            // Bottom archival stub footer
            Rectangle()
                .fill(PassportPalette.hairlineSubtle)
                .frame(height: 0.5)
                .padding(.horizontal, 16)

            HStack(spacing: 8) {
                Text(passportLatestSubtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(PassportPalette.inkMuted)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Button {
                    KinoHaptics.shared.tap()
                    showingHistorySheet = true
                } label: {
                    HStack(spacing: 3) {
                        Text("足迹")
                            .font(.system(size: 11.5, weight: .medium))
                        Image(systemName: "arrow.right")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .foregroundStyle(PassportPalette.cinnabar)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(PassportPalette.paper)
        }
        .overlay {
            // Double archival ticket frame (outer 0.5pt + inner inset 0.5pt)
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(PassportPalette.hairlineStrong, lineWidth: 0.5)
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(PassportPalette.hairlineSubtle, lineWidth: 0.5)
                        .padding(4)
                }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: PassportPalette.ticketShadow, radius: 8, x: 0, y: 3)
    }

    /// Overlapping album/film cover collage with a subtle vinyl groove motif peeking behind.
    private func passportCollageWall(_ items: [PassportCollageItem]) -> some View {
        ZStack(alignment: .leading) {
            // Subtle vinyl disc motif peeking from behind right edge
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(hex: 0x2A2623), Color(hex: 0x151311)],
                            center: .center,
                            startRadius: 8,
                            endRadius: 34
                        )
                    )
                Circle()
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                    .padding(7)
                Circle()
                    .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5)
                    .padding(13)
                Circle()
                    .fill(PassportPalette.cinnabar)
                    .frame(width: 14, height: 14)
                Circle()
                    .fill(PassportPalette.paper)
                    .frame(width: 3.5, height: 3.5)
            }
            .frame(width: 66, height: 66)
            .offset(x: 34, y: 2)

            if items.isEmpty {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(PassportPalette.recessed)
                    .frame(width: 66, height: 66)
                    .overlay {
                        Image(systemName: "opticaldisc")
                            .font(.system(size: 22, weight: .light))
                            .foregroundStyle(PassportPalette.inkMuted)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(PassportPalette.hairline, lineWidth: 0.5)
                    }
            } else {
                ForEach(Array(items.enumerated().reversed()), id: \.element.id) { index, item in
                    let offsetX = CGFloat(index) * 14
                    let offsetY = CGFloat(index) * -3
                    let rotation = Double(index) * -5.0
                    KinoPosterImage(
                        urlString: item.urlString,
                        cornerRadius: 7,
                        placeholderIcon: item.placeholderIcon,
                        maxPixelSize: 200,
                        showBorder: false
                    )
                    .frame(width: 62, height: 62)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(PassportPalette.paper, lineWidth: 1.5)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(PassportPalette.hairline, lineWidth: 0.5)
                    }
                    .shadow(color: Color.black.opacity(0.14), radius: 4, x: 1, y: 2)
                    .rotationEffect(.degrees(rotation))
                    .offset(x: offsetX, y: offsetY)
                }
            }
        }
        .frame(width: 102, height: 76, alignment: .leading)
    }

    // MARK: - Content Group

    private var contentGroup: some View {
        let siteCount = container.store.mergedSites(includeHidden: false).count
        let offlineCount = OfflineDownloadManager.shared.records.count
        let localMusicCount = container.musicCoordinator.store.localImportedTracks.count
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("内容馆藏", eyebrow: "COLLECTION")
            VStack(spacing: 0) {
                settingsButtonRow(icon: "music.note", title: "切换到音乐模式", value: "独立黑胶软件") {
                    container.enterMusicMode()
                }
                rowDivider
                settingsButtonRow(icon: "music.note.list", title: "本地与网盘音乐", value: localMusicCount > 0 ? "\(localMusicCount) 首" : nil) {
                    navPath.append(.localAndCloudMusic)
                }
                rowDivider
                settingsButtonRow(icon: "film.stack", title: "片源货架", value: siteCount > 0 ? "\(siteCount)" : nil) {
                    navPath.append(.cinema)
                }
                rowDivider
                settingsButtonRow(icon: "play.tv", title: "Bilibili", value: nil) {
                    navPath.append(.bilibili)
                }
                rowDivider
                settingsButtonRow(icon: "folder", title: "网盘文件", value: nil) {
                    navPath.append(.cloudFiles)
                }
                rowDivider
                settingsButtonRow(icon: "arrow.down.circle", title: "离线缓存", value: offlineCount > 0 ? "\(offlineCount)" : nil) {
                    navPath.append(.offlineDownloads)
                }
            }
            .passportCard()
        }
    }

    // MARK: - Sources & Sync

    private var managementCard: some View {
        let siteCount = container.store.mergedSites(includeHidden: false).count
        let mountedCount = container.store.cloudDriveConfig.totalMountedCount
        let pluginCount = container.store.enabledAngelLivePlugins.count
        let liveCount = container.store.liveSources.filter(\.enabled).count

        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("片源与同步", eyebrow: "SOURCES")

            VStack(spacing: 0) {
                settingsButtonRow(icon: "slider.horizontal.3", title: "配置中心", value: mountedCount > 0 ? "\(mountedCount)" : nil) {
                    configCenterTab = .cloudDrives
                    showingConfigCenter = true
                }
                rowDivider
                settingsButtonRow(icon: "server.rack", title: "点播订阅与站点", value: siteCount > 0 ? "\(siteCount)" : nil) {
                    showingSourceManager = true
                }
                rowDivider
                settingsButtonRow(icon: "puzzlepiece.extension", title: "直播插件", value: pluginCount > 0 ? "\(pluginCount)" : nil) {
                    showingAngelLiveConfig = true
                }
                rowDivider
                settingsButtonRow(icon: "antenna.radiowaves.left.and.right", title: "IPTV 直播源", value: liveCount > 0 ? "\(liveCount)" : nil) {
                    showingIPTVManager = true
                }
                rowDivider
                settingsButtonRow(icon: "icloud", title: "iCloud 同步与账号", value: container.iCloudSyncService.accountProfile?.displayName ?? container.iCloudSyncService.activeMode.shortBadge) {
                    showingSyncCenter = true
                }
            }
            .passportCard()
        }
    }

    // MARK: - Playback Preferences

    private var playbackPreferencesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("播放偏好", eyebrow: "PLAYBACK")

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    settingsIcon("hare")
                    Text("长按倍速")
                        .font(.system(size: 14))
                        .foregroundStyle(PassportPalette.ink)
                    Spacer()
                    Picker("长按倍速", selection: $container.preferredHoldSpeed) {
                        ForEach(holdSpeedOptions, id: \.self) { speed in
                            Text(String(format: "%.1fx", speed)).tag(speed)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(PassportPalette.cinnabar)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)

                rowDivider

                toggleRow(icon: "pip.enter", title: "退后台自动画中画", isOn: $container.autoEnterPiP)
                rowDivider
                toggleRow(icon: "forward.end", title: "自动连播下一集", isOn: $container.autoPlayNextEpisode)
                rowDivider
                toggleRow(icon: "speedometer", title: "跨集记忆播放倍速", isOn: $container.rememberSpeedAcrossEpisodes)
                rowDivider
                toggleRow(icon: "iphone.radiowaves.left.and.right", title: "触感反馈", isOn: $container.hapticsEnabled)
                rowDivider
                settingsButtonRow(icon: "captions.bubble", title: "弹幕渲染参数", value: nil) {
                    showingDanmuConfig = true
                }
            }
            .passportCard()

            sectionTitle("画质与补帧", eyebrow: "DISPLAY")
                .padding(.top, 10)

            VStack(spacing: 0) {
                toggleRow(icon: "waveform.path.ecg", title: "120Hz ProMotion 高刷", isOn: $container.proMotion120HzEnabled)
                rowDivider
                toggleRow(icon: "sparkles.tv", title: "智能补帧（30/60fps 自适应）", isOn: $container.smartFrameInterpolation60FPS)
                rowDivider
                toggleRow(icon: "wand.and.stars", title: "原生画质增强 (超分/锐化)", isOn: $container.nativeQualityEnhancement)
                rowDivider
                HStack(spacing: 12) {
                    settingsIcon("sun.max")
                    Text("SDR 转 HLG HDR")
                        .font(.system(size: 14))
                        .foregroundStyle(PassportPalette.ink)
                    Spacer()
                    Picker(
                        "SDR 转 HLG HDR",
                        selection: Binding<VideoHDRStrength?>(
                            get: { container.sdrToHDREnabled ? container.hdrEnhancementStrength : nil },
                            set: { chosen in
                                if let chosen {
                                    container.hdrEnhancementStrength = chosen
                                    container.sdrToHDREnabled = true
                                } else {
                                    container.sdrToHDREnabled = false
                                }
                            }
                        )
                    ) {
                        Text("关闭").tag(VideoHDRStrength?.none)
                        ForEach(VideoHDRStrength.allCases) { strength in
                            Text("强度 · \(strength.title)").tag(Optional(strength))
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(PassportPalette.cinnabar)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
            }
            .passportCard()

            Text("轻量补帧：24fps 补到 30fps（约等于 1.25 倍速的流畅度），只合成一半的帧，更省电不发热。需 iOS 26 及以上的受支持设备，建议同时关闭 SDR 转 HDR。")
                .font(.system(size: 11.5))
                .foregroundStyle(PassportPalette.inkFaint)
                .padding(.horizontal, 4)
        }
    }

    // MARK: - Appearance

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("外观", eyebrow: "APPEARANCE")
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    settingsIcon("circle.lefthalf.filled")
                    Text("界面材质")
                        .font(.system(size: 14))
                        .foregroundStyle(PassportPalette.ink)
                    Spacer(minLength: 8)
                    Picker("界面材质", selection: Binding<KinoGlassTheme>(
                        get: { container.glassTheme },
                        set: { theme in
                            KinoHaptics.shared.selection()
                            withAnimation(.easeInOut(duration: 0.3)) {
                                container.glassTheme = theme
                            }
                        }
                    )) {
                        ForEach(KinoGlassTheme.allCases) { theme in
                            Text(theme.displayName).tag(theme)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 204)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                rowDivider

                HStack(spacing: 12) {
                    settingsIcon("paintpalette")
                    Text("主题色")
                        .font(.system(size: 14))
                        .foregroundStyle(PassportPalette.ink)
                    Spacer(minLength: 8)
                    HStack(spacing: 8) {
                        ForEach(KinoAccentPalette.allCases) { palette in
                            let isSelected = container.accentPalette == palette
                            Button {
                                KinoHaptics.shared.selection()
                                withAnimation(KinoTheme.Motion.snappy) {
                                    container.accentPalette = palette
                                }
                            } label: {
                                Circle()
                                    .fill(
                                        LinearGradient(
                                            colors: [palette.bright, palette.primary, palette.deep],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: 19, height: 19)
                                    .padding(3)
                                    .overlay {
                                        Circle()
                                            .strokeBorder(isSelected ? PassportPalette.ink : Color.clear, lineWidth: 1.4)
                                    }
                                    .contentShape(Circle())
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.9, triggerHaptic: false))
                            .accessibilityLabel(palette.displayName)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .passportCard()
        }
    }

    // MARK: - Navigation (startup page + resilient 4/5-slot dock customizer)

    private var dockCustomizerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle("导航", eyebrow: "NAVIGATION")
                Spacer()
                Button("恢复默认底栏") {
                    KinoHaptics.shared.tap()
                    container.resetDockTabs()
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(PassportPalette.cinnabar)
            }

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    settingsIcon("house")
                    Text("启动页面")
                        .font(.system(size: 14))
                        .foregroundStyle(PassportPalette.ink)
                    Spacer()
                    Picker("启动页面", selection: Binding<AppTab>(
                        get: { container.startupTab },
                        set: { container.setStartupTab($0) }
                    )) {
                        ForEach(AppTab.startupTabOptions) { tab in
                            Text(tab.title).tag(tab)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(PassportPalette.cinnabar)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                rowDivider

                HStack(spacing: 8) {
                    ForEach(Array(container.dockTabs.enumerated()), id: \.offset) { index, tab in
                        Menu {
                            ForEach(AppTab.cinemaTabs) { candidate in
                                Button {
                                    container.replaceDockSlot(at: index, with: candidate)
                                } label: {
                                    Label(candidate.title, systemImage: candidate.systemImage)
                                }
                            }
                        } label: {
                            VStack(spacing: 5) {
                                Image(systemName: tab.selectedSystemImage)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(PassportPalette.ink)
                                Text(tab.title)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(PassportPalette.inkMuted)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(PassportPalette.recessed.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(PassportPalette.hairline, lineWidth: 0.5)
                            }
                        }
                    }
                }
                .padding(12)

                Text("点按底栏任一位置，可替换为其他页面（当前 \(container.dockTabs.count) 槽位）")
                    .font(.system(size: 11.5))
                    .foregroundStyle(PassportPalette.inkFaint)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
            }
            .passportCard()
        }
    }

    // MARK: - Storage & Cache

    private var storageCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("存储与缓存", eyebrow: "STORAGE")

            HStack(spacing: 12) {
                settingsIcon("internaldrive")
                VStack(alignment: .leading, spacing: 2) {
                    Text("海报与流媒体缓存")
                        .font(.system(size: 14))
                        .foregroundStyle(PassportPalette.ink)
                    Text(cacheCleaned ? "已清理" : "磁盘占用 \(cacheSizeLabel)")
                        .font(PassportType.mono(size: 11, weight: .regular))
                        .foregroundStyle(PassportPalette.inkMuted)
                }
                Spacer()
                Button {
                    KinoHaptics.shared.tap()
                    container.performFullMemoryAndCacheCleanup()
                    cacheSizeLabel = "0 KB"
                    cacheCleaned = true
                } label: {
                    Text("一键清理")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color(hex: 0xFBF9F4))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7.5)
                        .background(PassportPalette.cinnabar, in: Capsule(style: .continuous))
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
            }
            .padding(16)
            .passportCard()
        }
    }

    // MARK: - Shared Editorial Row Helpers (Monochromatic Warm-Charcoal Icons)

    private func sectionTitle(_ text: String, eyebrow: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(text)
                .font(.system(size: 15.5, weight: .semibold))
                .foregroundStyle(PassportPalette.ink)
            Text(eyebrow)
                .font(PassportType.mono(size: 9.5, weight: .medium))
                .tracking(1.0)
                .foregroundStyle(PassportPalette.inkFaint)
        }
        .padding(.horizontal, 2)
    }

    private func settingsButtonRow(icon: String, title: String, value: String?, action: @escaping () -> Void) -> some View {
        Button {
            KinoHaptics.shared.tap()
            action()
        } label: {
            HStack(spacing: 12) {
                settingsIcon(icon)
                Text(title)
                    .font(.system(size: 14))
                    .foregroundStyle(PassportPalette.ink)
                Spacer()
                if let value {
                    Text(value)
                        .font(PassportType.mono(size: 11, weight: .regular))
                        .foregroundStyle(PassportPalette.inkMuted)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(PassportPalette.inkFaint)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.99, triggerHaptic: false))
    }

    private func toggleRow(icon: String, title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            settingsIcon(icon)
            Text(title)
                .font(.system(size: 14))
                .foregroundStyle(PassportPalette.ink)
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(PassportPalette.cinnabar)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    /// Quiet luxury monochromatic icon — NO rainbow or filled accent square background.
    private func settingsIcon(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 14.5, weight: .regular))
            .foregroundStyle(PassportPalette.ink.opacity(0.82))
            .frame(width: 24, height: 24, alignment: .center)
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(PassportPalette.hairlineSubtle)
            .frame(height: 0.5)
            .padding(.leading, 52)
    }
}

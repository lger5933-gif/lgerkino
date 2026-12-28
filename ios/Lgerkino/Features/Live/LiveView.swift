import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Self-Contained Editorial Live Tokens & Helpers

private enum LiveEditorialPalette {
    /// Warm rice paper (light) / Obsidian darkroom (dark)
    static let canvas = KinoDynamicColor.make(dark: 0x0F0E0D, light: 0xF5F1E8)
    /// Archival ivory mat surface (light) / Elevated obsidian (dark)
    static let matSurface = KinoDynamicColor.make(dark: 0x1A1816, light: 0xFBF9F4)
    /// Recessed warm fill for subtle chips & skeletons
    static let recessed = KinoDynamicColor.make(dark: 0x24211E, light: 0xEDE7DC)
    /// Unified icon & primary ink: warm charcoal (light) / warm ivory (dark)
    static let ink = KinoDynamicColor.make(dark: 0xF4F0E8, light: 0x1F1C19)
    /// Muted ink: warm gray (light) / warm stone (dark)
    static let inkMuted = KinoDynamicColor.make(dark: 0xA8A095, light: 0x686058)
    /// Faint ink for placeholders & disabled states
    static let inkFaint = KinoDynamicColor.make(dark: 0x958B81, light: 0x736B63)
    /// Default soul accent: Cinnabar Terracotta
    static let cinnabar = KinoDynamicColor.make(dark: 0xDC6B4E, light: 0xB84A32)
    /// Soft cinnabar wash for micro-capsules
    static let cinnabarWash = KinoDynamicColor.make(dark: 0xDC6B4E, darkOpacity: 0.16, light: 0xB84A32, lightOpacity: 0.10)
    /// Subtle cinnabar stroke
    static let cinnabarStroke = KinoDynamicColor.make(dark: 0xDC6B4E, darkOpacity: 0.36, light: 0xB84A32, lightOpacity: 0.28)
    /// Crisp 0.5pt editorial hairline
    static let hairline = KinoDynamicColor.make(dark: 0xF4F0E8, darkOpacity: 0.10, light: 0x1F1C19, lightOpacity: 0.10)
    /// Stronger hairline for active outlines
    static let hairlineStrong = KinoDynamicColor.make(dark: 0xF4F0E8, darkOpacity: 0.20, light: 0x1F1C19, lightOpacity: 0.18)
    /// Subtle mat contact shadow
    static let matShadow = KinoDynamicColor.make(dark: 0x000000, darkOpacity: 0.32, light: 0x1F1C19, lightOpacity: 0.06)
    /// Matte charcoal badge scrim over thumbnails
    static let badgeScrim = Color(hex: 0x141210, opacity: 0.68)
    /// Restrained online dot
    static let onlineMoss = Color(hex: 0x5BA37E)
}

private enum LiveEditorialType {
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

    static func monoMeta(size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced).monospacedDigit()
    }
}

private enum LiveEditorialFormat {
    /// Formats raw viewer counts like "662341", "12500", "66.2万", "1.2K", "66.20万" into crisp short strings ("66.2万", "65.1万").
    static func viewerCount(_ raw: String?) -> String {
        guard let raw else { return "" }
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "人观看", with: "")
            .replacingOccurrences(of: "人气", with: "")
            .replacingOccurrences(of: "热度", with: "")
            .replacingOccurrences(of: "人", with: "")

        guard !cleaned.isEmpty else { return "" }

        if cleaned.hasSuffix("亿") {
            let numPart = String(cleaned.dropLast())
            if let value = Double(numPart) {
                return compactUnit(value, unit: "亿")
            }
            return cleaned
        }

        if cleaned.hasSuffix("万") {
            let numPart = String(cleaned.dropLast())
            if let value = Double(numPart) {
                return compactUnit(value, unit: "万")
            }
            return cleaned
        }

        let upper = cleaned.uppercased()
        if upper.hasSuffix("M"), let value = Double(String(upper.dropLast())) {
            return compactUnit(value * 100.0, unit: "万")
        }
        if upper.hasSuffix("K"), let value = Double(String(upper.dropLast())) {
            let count = value * 1_000.0
            return count >= 10_000 ? compactUnit(count / 10_000.0, unit: "万") : "\(Int(count.rounded()))"
        }

        if let value = Double(cleaned) {
            if value >= 100_000_000 {
                return compactUnit(value / 100_000_000.0, unit: "亿")
            } else if value >= 10_000 {
                return compactUnit(value / 10_000.0, unit: "万")
            } else if value >= 0 {
                return "\(Int(value.rounded()))"
            }
        }

        return cleaned
    }

    private static func compactUnit(_ value: Double, unit: String) -> String {
        let rounded = (value * 10.0).rounded() / 10.0
        if rounded == rounded.rounded() && rounded >= 100 {
            return "\(Int(rounded))\(unit)"
        }
        let formatted = String(format: "%.1f", rounded)
        if formatted.hasSuffix(".0") {
            return "\(String(formatted.dropLast(2)))\(unit)"
        }
        return "\(formatted)\(unit)"
    }
}

private struct LiveEditorialBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack(alignment: .top) {
            LiveEditorialPalette.canvas
            RadialGradient(
                colors: [
                    (colorScheme == .dark
                        ? Color(hex: 0xDC6B4E, opacity: 0.08)
                        : Color(hex: 0xB84A32, opacity: 0.035)),
                    Color.clear
                ],
                center: UnitPoint(x: 0.22, y: -0.05),
                startRadius: 10,
                endRadius: 420
            )
            .allowsHitTesting(false)
        }
        .ignoresSafeArea()
    }
}

private struct LiveMattedFrame<Content: View>: View {
    let cornerRadius: CGFloat
    let innerCornerRadius: CGFloat
    let isHighlighted: Bool
    @ViewBuilder let content: () -> Content

    init(
        cornerRadius: CGFloat = 10,
        innerCornerRadius: CGFloat = 6,
        isHighlighted: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.innerCornerRadius = innerCornerRadius
        self.isHighlighted = isHighlighted
        self.content = content
    }

    var body: some View {
        content()
            .clipShape(RoundedRectangle(cornerRadius: innerCornerRadius, style: .continuous))
            .padding(4)
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(LiveEditorialPalette.matSurface)
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        isHighlighted ? LiveEditorialPalette.cinnabarStroke : LiveEditorialPalette.hairline,
                        lineWidth: isHighlighted ? 0.75 : 0.5
                    )
            }
            .shadow(color: LiveEditorialPalette.matShadow, radius: 6, x: 0, y: 2)
    }
}

// MARK: - LiveView

/// Live Center (直播) — Editorial 2.5-layer compression:
/// Layer 1: Serif title + micro-buttons (expandable search & plugin/IPTV config).
/// Layer 2: Lightweight cinnabar underline tab strip (关注 / 平台广场 / IPTV).
/// Layer 2.5: Single-line Smart Tuner Bar (platform/source Menu dropdown + horizontal categories with sub-category Menus).
struct LiveView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var container: AppContainer
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.kinoAccentPalette) private var accentPalette

    enum LiveMode: String, CaseIterable, Identifiable {
        case following = "关注"
        case platforms = "平台广场"
        case iptv = "IPTV"
        var id: String { rawValue }
    }

    @State private var mode: LiveMode = .platforms

    // Following state
    @State private var selectedFollowPlatform: String = "__ALL__"
    @State private var followLiveStatus: [String: Bool] = [:]
    @State private var isRefreshingFollowed: Bool = false
    @State private var followSearchKeyword: String = ""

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
    @Environment(\.kinoIsTabActive) private var tabActive
    @State private var liveLaunchID = UUID()
    private func cancelLiveLaunch() {
        liveLaunchID = UUID()
        resolvingRoomTitle = nil
    }
    @State private var resolvingRoomTitle: String?
    @State private var roomRequest = UUID()
    @State private var categoryRequest = UUID()
    @State private var submittedKeyword = ""
    @State private var angelError: String?
    @State private var angelSearchKeyword: String = ""
    @State private var isAngelSearchActive: Bool = false

    // IPTV state
    @State private var selectedIPTVSourceId: String = ""
    @State private var selectedIPTVGroup: String = "__ALL__"
    @State private var iptvSearchKeyword: String = ""
    @State private var iptvError: String?

    // Expandable search bar
    @State private var isSearchExpanded: Bool = false
    @FocusState private var isSearchFieldFocused: Bool

    // Sheets
    @State private var showingAngelConfig: Bool = false
    @State private var showingIPTVManager: Bool = false
    @State private var showingSyncBackup: Bool = false
    @State private var viewportWidth: CGFloat = 393
    @State private var didSelectInitialMode: Bool = false

    @Namespace private var modeUnderlineNamespace

    private var enabledPlugins: [AngelLivePluginMeta] {
        container.store.enabledAngelLivePlugins
    }

    private var activePlugin: AngelLivePluginMeta? {
        enabledPlugins.first { $0.key == selectedPluginKey } ?? enabledPlugins.first
    }

    private var enabledIPTVSources: [LiveSourceItem] {
        container.store.liveSources.filter(\.enabled)
    }

    private var activeIPTVSource: LiveSourceItem? {
        enabledIPTVSources.first { $0.id == selectedIPTVSourceId } ?? enabledIPTVSources.first
    }

    private var followedStreamers: [FollowedLiveStreamer] {
        container.store.followedLiveStreamers
    }

    private var activeCategory: AngelLiveCategory? {
        categories.first { $0.id == selectedCategoryId } ?? categories.first
    }

    private var effectiveContentWidth: CGFloat {
        let hPad = KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular)
        let capped = horizontalSizeClass == .regular ? min(viewportWidth, 1320) : viewportWidth
        return max(280, capped - hPad * 2)
    }

    private var roomGridColumns: [GridItem] {
        let count = KinoLayoutMetrics.wideCardColumnCount(forWidth: effectiveContentWidth)
        return KinoLayoutMetrics.gridColumns(count: count, spacing: horizontalSizeClass == .regular ? 16 : 14)
    }

    private var iptvGridColumns: [GridItem] {
        let count = KinoLayoutMetrics.listColumnCount(forWidth: effectiveContentWidth)
        return KinoLayoutMetrics.gridColumns(count: count, spacing: horizontalSizeClass == .regular ? 12 : 10)
    }

    private var shouldShowSearchBar: Bool {
        if isSearchExpanded { return true }
        switch mode {
        case .following:
            return !followSearchKeyword.isEmpty
        case .platforms:
            return isAngelSearchActive || !angelSearchKeyword.isEmpty
        case .iptv:
            return !iptvSearchKeyword.isEmpty
        }
    }

    var body: some View {
        ZStack {
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 16) {
                    editorialChromeHeader

                    switch mode {
                    case .following:
                        followingSection
                    case .platforms:
                        angelLiveSection
                    case .iptv:
                        iptvSection
                    }
                }
                .frame(maxWidth: 1320, alignment: .leading)
                .padding(.horizontal, KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular))
                .padding(.top, 12)
                .kinoDockClearance(sidebar: 52, extra: 28)
                .frame(maxWidth: .infinity)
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
            .background(LiveEditorialBackdrop())

            if let resolvingTitle = resolvingRoomTitle {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        KinoIrisLoader()
                            .tint(accentPalette.bright)
                        Button("取消") { cancelLiveLaunch() }.foregroundStyle(accentPalette.bright)
                        Text("正在进入「\(resolvingTitle)」…")
                            .font(KinoTheme.Typography.metaMedium)
                            .foregroundStyle(LiveEditorialPalette.ink)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .background(LiveEditorialPalette.matSurface, in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(accentPalette.stroke, lineWidth: 0.7)
                    }
                    .shadow(color: LiveEditorialPalette.matShadow, radius: 10, x: 0, y: 4)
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
            } else if mode == .iptv && container.iptvService.activeData?.sourceId != selectedIPTVSourceId && !selectedIPTVSourceId.isEmpty {
                await reloadActiveIPTVSource(force: false)
            }
        }
        .onDisappear { cancelLiveLaunch() }
        .onChange(of: tabActive) { if !$0 { cancelLiveLaunch() } }
        .onChange(of: mode) { newMode in
            cancelLiveLaunch()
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

    // MARK: - Layer 1 + Layer 2: Editorial Header & Underline Tab Strip

    private var editorialChromeHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Layer 1: Serif Title + Micro-Buttons
            HStack(alignment: .center, spacing: 8) {
                Text("直播")
                    .font(LiveEditorialType.serifTitle(size: 32))
                    .foregroundStyle(LiveEditorialPalette.ink)

                Spacer(minLength: 8)

                if mode == .following && !followedStreamers.isEmpty {
                    editorialMicroButton(
                        isLoading: isRefreshingFollowed,
                        systemImage: "arrow.clockwise",
                        accessibilityLabel: "刷新开播状态"
                    ) {
                        Task { await refreshFollowedLiveStatuses() }
                    }
                }

                editorialMicroButton(
                    systemImage: isSearchExpanded ? "xmark" : "magnifyingglass",
                    isActive: shouldShowSearchBar,
                    accessibilityLabel: isSearchExpanded ? "收起搜索" : "搜索直播"
                ) {
                    toggleSearchBar()
                }

                editorialMicroButton(
                    systemImage: mode == .iptv ? "antenna.radiowaves.left.and.right" : "slider.horizontal.3",
                    accessibilityLabel: mode == .iptv ? "管理 IPTV 直播源" : "配置直播插件"
                ) {
                    if mode == .iptv {
                        showingIPTVManager = true
                    } else {
                        showingAngelConfig = true
                    }
                }
            }

            // Expandable Search Bar (hidden by default so Layer 1 stays quiet; capped cleanly on iPad)
            if shouldShowSearchBar {
                expandableSearchBar
                    .frame(maxWidth: horizontalSizeClass == .regular ? 460 : .infinity, alignment: .leading)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .opacity.combined(with: .offset(y: -8)),
                        removal: .opacity
                    ))
            }

            // Layer 2: Single-line Cinnabar Underline Tab Strip
            VStack(spacing: 0) {
                HStack(spacing: 24) {
                    ForEach(LiveMode.allCases) { item in
                        let isSelected = mode == item
                        Button {
                            KinoHaptics.shared.selection()
                            withAnimation(reduceMotion ? nil : KinoTheme.Motion.pillGlide) {
                                mode = item
                            }
                        } label: {
                            VStack(spacing: 8) {
                                HStack(spacing: 4) {
                                    Text(item.rawValue)
                                        .font(.system(size: 14.5, weight: isSelected ? .semibold : .regular))
                                    if item == .following && !followedStreamers.isEmpty {
                                        Text("(\(followedStreamers.count))")
                                            .font(LiveEditorialType.monoMeta(size: 11.5, weight: isSelected ? .semibold : .regular))
                                            .foregroundStyle(isSelected ? accentPalette.bright : LiveEditorialPalette.inkMuted)
                                    }
                                }
                                .foregroundStyle(isSelected ? LiveEditorialPalette.ink : LiveEditorialPalette.inkMuted)

                                ZStack {
                                    Color.clear.frame(height: 2)
                                    if isSelected {
                                        Capsule()
                                            .fill(accentPalette.bright)
                                            .frame(height: 2)
                                            .matchedGeometryEffect(id: "liveUnderline", in: modeUnderlineNamespace)
                                    }
                                }
                            }
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(minWidth: 44, minHeight: 44, alignment: .bottom)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                    Spacer(minLength: 0)
                }

                Rectangle()
                    .fill(LiveEditorialPalette.hairline)
                    .frame(height: 0.5)
            }
        }
    }

    private func editorialMicroButton(
        isLoading: Bool = false,
        systemImage: String,
        isActive: Bool = false,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            KinoHaptics.shared.tap()
            action()
        } label: {
            Group {
                if isLoading {
                    KinoIrisLoader()
                        .scaleEffect(0.66)
                        .tint(accentPalette.bright)
                } else {
                    Image(systemName: systemImage)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(isActive ? accentPalette.bright : LiveEditorialPalette.ink)
                }
            }
            .frame(width: 34, height: 34)
            .background(LiveEditorialPalette.matSurface, in: Circle())
            .overlay {
                Circle().strokeBorder(
                    isActive ? accentPalette.stroke : LiveEditorialPalette.hairline,
                    lineWidth: 0.5
                )
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.93, triggerHaptic: false))
        .accessibilityLabel(accessibilityLabel)
    }

    private func toggleSearchBar() {
        withAnimation(reduceMotion ? nil : KinoTheme.Motion.standard) {
            if isSearchExpanded {
                isSearchExpanded = false
                isSearchFieldFocused = false
                switch mode {
                case .following:
                    followSearchKeyword = ""
                case .platforms:
                    if isAngelSearchActive || !angelSearchKeyword.isEmpty {
                        angelSearchKeyword = ""
                        isAngelSearchActive = false
                        Task { await loadAngelRooms(page: 1, append: false) }
                    }
                case .iptv:
                    iptvSearchKeyword = ""
                }
            } else {
                isSearchExpanded = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    isSearchFieldFocused = true
                }
            }
        }
    }

    @ViewBuilder
    private var expandableSearchBar: some View {
        switch mode {
        case .following:
            editorialSearchField(
                placeholder: "筛选已关注主播或房间…",
                text: $followSearchKeyword,
                onSubmit: {},
                onClear: { followSearchKeyword = "" }
            )
        case .platforms:
            editorialSearchField(
                placeholder: "搜索 \(activePlugin?.platformName ?? "当前平台") 主播或直播间…",
                text: $angelSearchKeyword,
                showSubmitButton: true,
                onSubmit: { Task { await executeAngelSearch() } },
                onClear: {
                    angelSearchKeyword = ""
                    isAngelSearchActive = false
                    Task { await loadAngelRooms(page: 1, append: false) }
                }
            )
        case .iptv:
            editorialSearchField(
                placeholder: "筛选频道名称或分组…",
                text: $iptvSearchKeyword,
                onSubmit: {},
                onClear: { iptvSearchKeyword = "" }
            )
        }
    }

    private func editorialSearchField(
        placeholder: String,
        text: Binding<String>,
        showSubmitButton: Bool = false,
        onSubmit: @escaping () -> Void,
        onClear: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(LiveEditorialPalette.inkMuted)

            TextField(placeholder, text: text)
                .font(.system(size: 13.5))
                .foregroundStyle(LiveEditorialPalette.ink)
                .focused($isSearchFieldFocused)
                .submitLabel(.search)
                .onSubmit(onSubmit)

            if !text.wrappedValue.isEmpty {
                Button {
                    KinoHaptics.shared.soft()
                    onClear()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(LiveEditorialPalette.inkFaint)
                }
                .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
            }

            if showSubmitButton && !text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    KinoHaptics.shared.tap()
                    isSearchFieldFocused = false
                    onSubmit()
                } label: {
                    Text("搜索")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(accentPalette.bright)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(accentPalette.glow, in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(accentPalette.stroke, lineWidth: 0.5)
                        }
                }
                .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .kinoLiquidGlass(in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
        let byPlatform: [FollowedLiveStreamer]
        if selectedFollowPlatform == "__ALL__" {
            byPlatform = followedStreamers
        } else {
            byPlatform = followedStreamers.filter { $0.platform.lowercased() == selectedFollowPlatform }
        }
        let query = followSearchKeyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base: [FollowedLiveStreamer]
        if query.isEmpty {
            base = byPlatform
        } else {
            base = byPlatform.filter {
                $0.userName.lowercased().contains(query)
                    || $0.roomTitle.lowercased().contains(query)
                    || $0.platformName.lowercased().contains(query)
            }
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
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(LiveEditorialPalette.inkMuted)
                Text("暂无关注主播")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(LiveEditorialPalette.ink)
                Text("在平台广场长按任意直播间即可加入关注")
                    .font(.system(size: 12))
                    .foregroundStyle(LiveEditorialPalette.inkMuted)
                Button {
                    KinoHaptics.shared.tap()
                    withAnimation(reduceMotion ? nil : KinoTheme.Motion.pillGlide) {
                        mode = .platforms
                    }
                } label: {
                    Text("浏览平台广场")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(accentPalette.bright)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(accentPalette.glow, in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(accentPalette.stroke, lineWidth: 0.6)
                        }
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                .padding(.top, 2)
            }
            .frame(maxWidth: horizontalSizeClass == .regular ? 560 : .infinity)
            .padding(.vertical, 42)
            .padding(.horizontal, 20)
            .background(LiveEditorialPalette.matSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(LiveEditorialPalette.hairline, lineWidth: 0.5)
            }
            .frame(maxWidth: .infinity, alignment: horizontalSizeClass == .regular ? .leading : .center)
        } else {
            // Single-line compact platform filter when multiple platforms are followed
            if followedPlatforms.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        tunerTextChip(
                            title: "全部",
                            isSelected: selectedFollowPlatform == "__ALL__"
                        ) {
                            withAnimation(reduceMotion ? nil : KinoTheme.Motion.pillGlide) {
                                selectedFollowPlatform = "__ALL__"
                            }
                        }
                        ForEach(followedPlatforms, id: \.id) { plat in
                            tunerTextChip(
                                title: plat.name,
                                isSelected: selectedFollowPlatform == plat.id
                            ) {
                                withAnimation(reduceMotion ? nil : KinoTheme.Motion.pillGlide) {
                                    selectedFollowPlatform = plat.id
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            if let err = angelError {
                angelErrorCard(err)
            }

            if filteredFollowedStreamers.isEmpty {
                Text("未找到匹配的关注主播")
                    .font(.system(size: 13))
                    .foregroundStyle(LiveEditorialPalette.inkMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
                    .background(LiveEditorialPalette.matSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(LiveEditorialPalette.hairline, lineWidth: 0.5)
                    }
            } else {
                LazyVGrid(columns: roomGridColumns, spacing: 18) {
                    ForEach(filteredFollowedStreamers) { streamer in
                        followedStreamerCard(streamer)
                    }
                }
            }
        }
    }

    private func followedStreamerCard(_ streamer: FollowedLiveStreamer) -> some View {
        let liveState = followLiveStatus[streamer.id]
        return Button {
            Task { await openFollowedStreamer(streamer) }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                LiveMattedFrame(isHighlighted: liveState == true) {
                    ZStack {
                        KinoPosterImage(
                            urlString: streamer.roomCover.isEmpty ? streamer.userHeadImg : streamer.roomCover,
                            cornerRadius: 6,
                            placeholderIcon: "play.tv",
                            showBorder: false
                        )
                        .aspectRatio(16 / 9, contentMode: .fill)
                        .clipped()

                        VStack {
                            HStack(spacing: 6) {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(liveState == false ? LiveEditorialPalette.inkFaint : accentPalette.bright)
                                        .frame(width: 5, height: 5)
                                    Text(streamer.platformName)
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(Color(hex: 0xF5F1E8))
                                }
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 3)
                                .background(LiveEditorialPalette.badgeScrim, in: Capsule())

                                Spacer()

                                HStack(spacing: 3.5) {
                                    Image(systemName: "heart.fill")
                                        .font(.system(size: 7.5, weight: .semibold))
                                        .foregroundStyle(Color(hex: 0xDC6B4E))
                                    if let liveState {
                                        Text(liveState ? "直播中" : "未开播")
                                            .font(LiveEditorialType.monoMeta(size: 9.5, weight: .medium))
                                            .foregroundStyle(liveState ? LiveEditorialPalette.onlineMoss : Color(hex: 0xF5F1E8, opacity: 0.78))
                                    }
                                }
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 3)
                                .background(LiveEditorialPalette.badgeScrim, in: Capsule())
                            }
                            .padding(6)
                            Spacer()
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(streamer.roomTitle.isEmpty ? streamer.userName : streamer.roomTitle)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(LiveEditorialPalette.ink)
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        if !streamer.userHeadImg.isEmpty {
                            KinoPosterImage(
                                urlString: streamer.userHeadImg,
                                cornerRadius: 8,
                                placeholderIcon: "person.fill",
                                maxPixelSize: 160,
                                showBorder: false
                            )
                            .frame(width: 15, height: 15)
                            .clipShape(Circle())
                        }
                        Text(streamer.userName)
                            .font(.system(size: 11.5))
                            .foregroundStyle(LiveEditorialPalette.inkMuted)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.975, triggerHaptic: false))
        .contextMenu {
            Button {
                Task { await openFollowedStreamer(streamer) }
            } label: {
                Label("进入直播间", systemImage: "play.fill")
            }

            Button(role: .destructive) {
                KinoHaptics.shared.soft()
                withAnimation(reduceMotion ? nil : KinoTheme.Motion.standard) {
                    container.store.removeFollowedLiveStreamer(id: streamer.id)
                }
            } label: {
                Label("取消关注", systemImage: "heart.slash")
            }
        }
    }

    // MARK: - Mode 1: Angel Live Platform Plugins (Layer 2.5 Smart Tuner Bar)

    @ViewBuilder
    private var angelLiveSection: some View {
        if enabledPlugins.isEmpty {
            angelLiveOnboardingCard
        } else {
            if !isAngelSearchActive {
                angelSmartTunerBar
            } else {
                activeSearchStatusStrip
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
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(LiveEditorialPalette.ink)

            HStack(spacing: 10) {
                Button {
                    KinoHaptics.shared.tap()
                    showingAngelConfig = true
                } label: {
                    Label("配置插件", systemImage: "puzzlepiece.extension")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color(hex: 0xFBF9F4))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8.5)
                        .background(accentPalette.actionGradient, in: Capsule())
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))

                Button {
                    KinoHaptics.shared.tap()
                    showingSyncBackup = true
                } label: {
                    Label("同步备份", systemImage: "square.and.arrow.down")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(LiveEditorialPalette.ink)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8.5)
                        .background(LiveEditorialPalette.matSurface, in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(LiveEditorialPalette.hairlineStrong, lineWidth: 0.5)
                        }
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
            }
        }
        .padding(18)
        .frame(maxWidth: horizontalSizeClass == .regular ? 560 : .infinity, alignment: .leading)
        .background(LiveEditorialPalette.matSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(LiveEditorialPalette.hairline, lineWidth: 0.5)
        }
    }

    /// Single horizontal line merging platform dropdown Menu + 0.5pt divider + concise scrollable categories with sub-category Menus.
    private var angelSmartTunerBar: some View {
        HStack(spacing: 10) {
            // Far left: Cinnabar micro-capsule platform dropdown
            Menu {
                ForEach(enabledPlugins) { plugin in
                    Button {
                        switchAngelPlugin(to: plugin)
                    } label: {
                        if activePlugin?.key == plugin.key {
                            Label(plugin.platformName, systemImage: "checkmark")
                        } else {
                            Label(plugin.platformName, systemImage: platformIcon(for: plugin.platform))
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(activePlugin?.platformName ?? "平台")
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(accentPalette.bright)
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(accentPalette.glow, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(accentPalette.stroke, lineWidth: 0.6)
                }
                .fixedSize(horizontal: true, vertical: false)
            }

            // Crisp 0.5pt vertical hairline separator
            Rectangle()
                .fill(LiveEditorialPalette.hairlineStrong)
                .frame(width: 0.5, height: 16)

            // Horizontally scrolling primary categories; categories with subList reveal sleek Menu dropdown
            if isLoadingCategories && categories.isEmpty {
                HStack(spacing: 6) {
                    KinoIrisLoader()
                        .tint(accentPalette.bright)
                        .scaleEffect(0.68)
                    Text("分区加载中…")
                        .font(.system(size: 12))
                        .foregroundStyle(LiveEditorialPalette.inkMuted)
                }
                Spacer(minLength: 0)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(categories) { cat in
                            categoryTunerItem(cat)
                        }
                    }
                    .padding(.vertical, 3)
                    .padding(.trailing, 4)
                }
            }
        }
        .frame(minHeight: 30)
    }

    @ViewBuilder
    private func categoryTunerItem(_ cat: AngelLiveCategory) -> some View {
        let isSelected = activeCategory?.id == cat.id
        if cat.subList.count > 1 {
            let activeSubTitle = isSelected
                ? cat.subList.first(where: { $0.id == selectedSubCategoryId })?.title
                : nil
            let displayTitle: String = {
                if let activeSubTitle, !activeSubTitle.isEmpty, activeSubTitle != cat.title {
                    return activeSubTitle
                }
                return cat.title
            }()
            Menu {
                ForEach(cat.subList) { sub in
                    Button {
                        KinoHaptics.shared.selection()
                        selectedCategoryId = cat.id
                        selectedSubCategoryId = sub.id
                        Task { await loadAngelRooms(page: 1, append: false) }
                    } label: {
                        if isSelected && selectedSubCategoryId == sub.id {
                            Label(sub.title, systemImage: "checkmark")
                        } else {
                            Text(sub.title)
                        }
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    Text(displayTitle)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(isSelected ? accentPalette.bright : LiveEditorialPalette.inkFaint)
                }
                .foregroundStyle(isSelected ? LiveEditorialPalette.ink : LiveEditorialPalette.inkMuted)
                .padding(.vertical, 4)
                .overlay(alignment: .bottom) {
                    if isSelected {
                        Capsule()
                            .fill(accentPalette.bright)
                            .frame(width: 14, height: 1.5)
                            .offset(y: 2)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }
        } else {
            tunerTextChip(title: cat.title, isSelected: isSelected) {
                KinoHaptics.shared.selection()
                selectedCategoryId = cat.id
                selectedSubCategoryId = cat.subList.first?.id ?? cat.id
                Task { await loadAngelRooms(page: 1, append: false) }
            }
        }
    }

    private func tunerTextChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? LiveEditorialPalette.ink : LiveEditorialPalette.inkMuted)
                .lineLimit(1)
                .padding(.vertical, 4)
                .overlay(alignment: .bottom) {
                    if isSelected {
                        Capsule()
                            .fill(accentPalette.bright)
                            .frame(width: 14, height: 1.5)
                            .offset(y: 2)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
    }

    private var activeSearchStatusStrip: some View {
        HStack(spacing: 8) {
            Text("搜索 · \(submittedKeyword)")
                .font(LiveEditorialType.monoMeta(size: 11.5))
                .foregroundStyle(LiveEditorialPalette.inkMuted)
                .lineLimit(1)
            Spacer()
            Button {
                KinoHaptics.shared.soft()
                angelSearchKeyword = ""
                isAngelSearchActive = false
                isSearchExpanded = false
                Task { await loadAngelRooms(page: 1, append: false) }
            } label: {
                Text("返回分区")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(accentPalette.bright)
            }
            .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
        }
    }

    private func switchAngelPlugin(to plugin: AngelLivePluginMeta) {
        guard selectedPluginKey != plugin.key else { return }
        KinoHaptics.shared.selection()
        cancelLiveLaunch()
        roomRequest = UUID()
        isLoadingMoreRooms = false
        selectedPluginKey = plugin.key
        isAngelSearchActive = false
        angelSearchKeyword = ""
        angelError = nil
        rooms = []
        categories = []
        isLoadingRooms = true
        Task { await reloadCurrentAngelPlugin(forceSyncCategories: false) }
    }

    private func angelErrorCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(accentPalette.bright)
                Text(message)
                    .font(.system(size: 12.5))
                    .foregroundStyle(LiveEditorialPalette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
            }
            HStack(spacing: 10) {
                if message.contains("Cookie") || message.contains("登录") {
                    Button {
                        KinoHaptics.shared.tap()
                        showingAngelConfig = true
                    } label: {
                        Text("配置 Cookie")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color(hex: 0xFBF9F4))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(accentPalette.actionGradient, in: Capsule())
                    }
                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                }
                Button {
                    KinoHaptics.shared.tap()
                    Task {
                        if mode == .following {
                            await refreshFollowedLiveStatuses()
                        } else if isAngelSearchActive {
                            angelSearchKeyword = submittedKeyword
                            await executeAngelSearch()
                        } else {
                            await reloadCurrentAngelPlugin(forceSyncCategories: false)
                        }
                    }
                } label: {
                    Text("重试")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(LiveEditorialPalette.ink)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(LiveEditorialPalette.recessed, in: Capsule())
                }
                .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
            }
        }
        .padding(14)
        .background(LiveEditorialPalette.matSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(accentPalette.stroke, lineWidth: 0.6)
        }
    }

    private var angelRoomGridSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isLoadingRooms && rooms.isEmpty {
                LazyVGrid(columns: roomGridColumns, spacing: 18) {
                    ForEach(0..<(horizontalSizeClass == .regular ? 6 : 4), id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 8) {
                            LiveMattedFrame {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(LiveEditorialPalette.recessed)
                                    .aspectRatio(16 / 9, contentMode: .fit)
                                    .kinoShimmer()
                            }
                            RoundedRectangle(cornerRadius: 3)
                                .fill(LiveEditorialPalette.recessed)
                                .frame(height: 13)
                                .kinoShimmer()
                            RoundedRectangle(cornerRadius: 3)
                                .fill(LiveEditorialPalette.recessed.opacity(0.7))
                                .frame(width: 84, height: 10)
                        }
                    }
                }
            } else if rooms.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "tv.slash")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(LiveEditorialPalette.inkFaint)
                    Text(isAngelSearchActive ? "未找到相关直播间" : "暂无开播房间")
                        .font(.system(size: 13))
                        .foregroundStyle(LiveEditorialPalette.inkMuted)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
                .background(LiveEditorialPalette.matSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(LiveEditorialPalette.hairline, lineWidth: 0.5)
                }
            } else {
                LazyVGrid(columns: roomGridColumns, spacing: 18) {
                    ForEach(rooms) { room in
                        liveRoomCard(room)
                    }
                }

                if hasMoreRooms {
                    HStack {
                        Spacer()
                        Button {
                            KinoHaptics.shared.tap()
                            Task {
                                if isAngelSearchActive { await executeAngelSearch(append: true) }
                                else { await loadAngelRooms(page: roomPage + 1, append: true) }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                if isLoadingMoreRooms {
                                    KinoIrisLoader()
                                        .scaleEffect(0.65)
                                        .tint(accentPalette.bright)
                                } else {
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 10.5, weight: .semibold))
                                }
                                Text(isLoadingMoreRooms ? "加载中…" : "加载更多")
                                    .font(.system(size: 12.5, weight: .medium))
                            }
                            .foregroundStyle(LiveEditorialPalette.inkMuted)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 9)
                            .background(LiveEditorialPalette.matSurface, in: Capsule())
                            .overlay {
                                Capsule().strokeBorder(LiveEditorialPalette.hairline, lineWidth: 0.5)
                            }
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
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
        let formattedCount = LiveEditorialFormat.viewerCount(room.liveWatchedCount)

        return Button {
            Task { await openAngelLiveRoom(room) }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                LiveMattedFrame(isHighlighted: isFollowed) {
                    ZStack {
                        KinoPosterImage(
                            urlString: room.roomCover,
                            cornerRadius: 6,
                            placeholderIcon: "play.tv",
                            showBorder: false
                        )
                        .aspectRatio(16 / 9, contentMode: .fill)
                        .clipped()

                        VStack {
                            HStack(spacing: 6) {
                                // Restrained LIVE micro-badge with breathing pulse dot & dynamic accent
                                HStack(spacing: 3.5) {
                                    KinoPulseDot(color: accentPalette.primary, size: 5)
                                    Text("LIVE")
                                        .font(LiveEditorialType.monoMeta(size: 9, weight: .semibold))
                                        .foregroundStyle(Color(hex: 0xF5F1E8))
                                }
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 3)
                                .background(LiveEditorialPalette.badgeScrim, in: Capsule())

                                Spacer()

                                // Viewer count (rolling numeric transition) + tiny restrained heart ONLY when followed
                                if !formattedCount.isEmpty || isFollowed {
                                    HStack(spacing: 4) {
                                        if isFollowed {
                                            Image(systemName: "heart.fill")
                                                .font(.system(size: 7.5, weight: .semibold))
                                                .foregroundStyle(accentPalette.bright)
                                        }
                                        if !formattedCount.isEmpty {
                                            KinoRollingNumber(
                                                formattedCount,
                                                font: LiveEditorialType.monoMeta(size: 9.5, weight: .medium),
                                                color: Color(hex: 0xF5F1E8)
                                            )
                                        }
                                    }
                                    .padding(.horizontal, 6.5)
                                    .padding(.vertical, 3)
                                    .background(LiveEditorialPalette.badgeScrim, in: Capsule())
                                }
                            }
                            .padding(6)

                            Spacer()
                        }
                    }
                }

                // Full-width clean caption without bulky heart button
                VStack(alignment: .leading, spacing: 4) {
                    Text(room.roomTitle)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(LiveEditorialPalette.ink)
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        if !room.userHeadImg.isEmpty {
                            KinoPosterImage(
                                urlString: room.userHeadImg,
                                cornerRadius: 8,
                                placeholderIcon: "person.fill",
                                maxPixelSize: 160,
                                showBorder: false
                            )
                            .frame(width: 15, height: 15)
                            .clipShape(Circle())
                        } else {
                            Circle()
                                .fill(LiveEditorialPalette.recessed)
                                .frame(width: 15, height: 15)
                                .overlay {
                                    Image(systemName: "person.fill")
                                        .font(.system(size: 7.5))
                                        .foregroundStyle(LiveEditorialPalette.inkFaint)
                                }
                        }

                        Text(room.userName)
                            .font(.system(size: 11.5))
                            .foregroundStyle(LiveEditorialPalette.inkMuted)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.975, triggerHaptic: false))
        .contextMenu {
            Button {
                Task { await openAngelLiveRoom(room) }
            } label: {
                Label("进入直播间", systemImage: "play.fill")
            }

            Button {
                KinoHaptics.shared.selection()
                _ = container.store.toggleFollowLiveStreamer(room)
            } label: {
                Label(isFollowed ? "取消关注" : "关注主播", systemImage: isFollowed ? "heart.slash" : "heart")
            }
        }
    }

    // MARK: - Mode 2: IPTV Channels (Compressed Smart Tuner Bar)

    @ViewBuilder
    private var iptvSection: some View {
        if enabledIPTVSources.isEmpty {
            iptvOnboardingCard
        } else {
            iptvSmartTunerBar
            if let err = iptvError ?? container.iptvService.lastError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 13))
                        .foregroundStyle(accentPalette.bright)
                    Text(err)
                        .font(.system(size: 12.5))
                        .foregroundStyle(LiveEditorialPalette.ink)
                    Spacer()
                }
                .padding(12)
                .background(LiveEditorialPalette.matSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(accentPalette.stroke, lineWidth: 0.6)
                }
            }
            iptvChannelListSection
        }
    }

    private var iptvOnboardingCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("尚未添加 IPTV 直播源")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(LiveEditorialPalette.ink)

            HStack(spacing: 10) {
                Button {
                    KinoHaptics.shared.tap()
                    showingIPTVManager = true
                } label: {
                    Label("添加直播源", systemImage: "plus")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color(hex: 0xFBF9F4))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8.5)
                        .background(accentPalette.actionGradient, in: Capsule())
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))

                Button {
                    KinoHaptics.shared.tap()
                    showingSyncBackup = true
                } label: {
                    Label("同步备份", systemImage: "square.and.arrow.down")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(LiveEditorialPalette.ink)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8.5)
                        .background(LiveEditorialPalette.matSurface, in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(LiveEditorialPalette.hairlineStrong, lineWidth: 0.5)
                        }
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
            }
        }
        .padding(18)
        .frame(maxWidth: horizontalSizeClass == .regular ? 560 : .infinity, alignment: .leading)
        .background(LiveEditorialPalette.matSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(LiveEditorialPalette.hairline, lineWidth: 0.5)
        }
    }

    /// Single horizontal line combining IPTV source Menu dropdown + hairline + group tabs.
    private var iptvSmartTunerBar: some View {
        let groups = container.iptvService.activeData?.sourceId == selectedIPTVSourceId ? (container.iptvService.activeData?.groups ?? []) : []
        let favCount = container.store.liveFavorites.count

        return HStack(spacing: 10) {
            Menu {
                ForEach(enabledIPTVSources) { src in
                    Button {
                        KinoHaptics.shared.selection()
                        selectedIPTVSourceId = src.id
                        selectedIPTVGroup = "__ALL__"
                        Task { await reloadActiveIPTVSource(force: false) }
                    } label: {
                        if selectedIPTVSourceId == src.id {
                            Label(src.name, systemImage: "checkmark")
                        } else {
                            Label(src.name, systemImage: src.origin == .local ? "doc.text" : "dot.radiowaves.left.and.right")
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(activeIPTVSource?.name ?? "直播源")
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(accentPalette.bright)
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(accentPalette.glow, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(accentPalette.stroke, lineWidth: 0.6)
                }
                .fixedSize(horizontal: true, vertical: false)
            }

            Rectangle()
                .fill(LiveEditorialPalette.hairlineStrong)
                .frame(width: 0.5, height: 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    tunerTextChip(
                        title: favCount > 0 ? "收藏 (\(favCount))" : "收藏",
                        isSelected: selectedIPTVGroup == "__FAV__"
                    ) {
                        KinoHaptics.shared.selection()
                        selectedIPTVGroup = "__FAV__"
                    }

                    tunerTextChip(
                        title: "全部",
                        isSelected: selectedIPTVGroup == "__ALL__"
                    ) {
                        KinoHaptics.shared.selection()
                        selectedIPTVGroup = "__ALL__"
                    }

                    ForEach(groups, id: \.self) { group in
                        tunerTextChip(
                            title: group,
                            isSelected: selectedIPTVGroup == group
                        ) {
                            KinoHaptics.shared.selection()
                            selectedIPTVGroup = group
                        }
                    }
                }
                .padding(.vertical, 3)
            }
        }
        .frame(minHeight: 30)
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

        let base = container.iptvService.activeData?.sourceId == selectedIPTVSourceId ? (container.iptvService.activeData?.channels ?? []) : []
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
            if container.iptvService.isLoading && channels.isEmpty {
                HStack(spacing: 10) {
                    KinoIrisLoader().tint(accentPalette.bright)
                    Text("加载频道中…")
                        .font(.system(size: 12.5))
                        .foregroundStyle(LiveEditorialPalette.inkMuted)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
            } else if channels.isEmpty {
                Text(selectedIPTVGroup == "__FAV__" ? "暂无收藏频道" : "暂无匹配频道")
                    .font(.system(size: 13))
                    .foregroundStyle(LiveEditorialPalette.inkMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(LiveEditorialPalette.matSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(LiveEditorialPalette.hairline, lineWidth: 0.5)
                    }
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
                        KinoPosterImage(urlString: logo, cornerRadius: 8, placeholderIcon: "tv", maxPixelSize: 160, showBorder: false)
                            .frame(width: 42, height: 42)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(LiveEditorialPalette.hairline, lineWidth: 0.5)
                            }
                    } else {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(LiveEditorialPalette.recessed)
                            .frame(width: 42, height: 42)
                            .overlay {
                                Text(String(channel.name.prefix(2)))
                                    .font(LiveEditorialType.monoMeta(size: 12, weight: .semibold))
                                    .foregroundStyle(LiveEditorialPalette.ink)
                            }
                            .overlay {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(LiveEditorialPalette.hairline, lineWidth: 0.5)
                            }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(channel.name)
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(LiveEditorialPalette.ink)
                                .lineLimit(1)

                            if channel.lines.count > 1 {
                                Text("\(channel.lines.count)线")
                                    .font(LiveEditorialType.monoMeta(size: 9.5))
                                    .foregroundStyle(LiveEditorialPalette.inkMuted)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .overlay {
                                        Capsule().strokeBorder(LiveEditorialPalette.hairlineStrong, lineWidth: 0.5)
                                    }
                            }
                        }

                        if let current = epg?.current {
                            let progress = min(1, max(0.03, current.progress(at: Date())))
                            Text(current.title)
                                .font(.system(size: 11))
                                .foregroundStyle(accentPalette.bright)
                                .lineLimit(1)
                            ZStack(alignment: .leading) {
                                Capsule().fill(LiveEditorialPalette.recessed)
                                Capsule()
                                    .fill(accentPalette.bright)
                                    .scaleEffect(x: progress, y: 1, anchor: .leading)
                            }
                            .frame(height: 2)
                        } else {
                            Text(channel.group)
                                .font(.system(size: 11))
                                .foregroundStyle(LiveEditorialPalette.inkMuted)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)
                }
            }
            .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))

            Button {
                KinoHaptics.shared.selection()
                if selectedIPTVGroup == "__FAV__" {
                    container.store.removeLiveFavorite(id: channel.id)
                } else {
                    _ = container.store.toggleLiveFavorite(channel: channel, sourceId: sourceId, sourceName: sourceName)
                }
            } label: {
                Image(systemName: isFav || selectedIPTVGroup == "__FAV__" ? "star.fill" : "star")
                    .font(.system(size: 13.5))
                    .foregroundStyle(isFav || selectedIPTVGroup == "__FAV__" ? accentPalette.bright : LiveEditorialPalette.inkFaint)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
            .accessibilityLabel(isFav || selectedIPTVGroup == "__FAV__" ? "取消收藏频道" : "收藏频道")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(LiveEditorialPalette.matSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(LiveEditorialPalette.hairline, lineWidth: 0.5)
        }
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

        // 4-way concurrent TaskGroup refresh (4x faster status sync for followed streamers)
        let manager = container.angelLiveManager
        let resolvedJobs: [(FollowedLiveStreamer, String)] = targets.map { ($0, resolvedPluginKey(for: $0)) }
        var updates: [(String, Bool?, AngelLiveRoom?)] = []

        await withTaskGroup(of: (String, Bool?, AngelLiveRoom?).self) { group in
            let maxConcurrent = 4
            var nextIdx = 0
            while nextIdx < min(maxConcurrent, resolvedJobs.count) {
                let (streamer, pKey) = resolvedJobs[nextIdx]
                nextIdx += 1
                group.addTask {
                    let snap = await manager.fetchFollowedRoomSnapshot(
                        pluginKey: pKey,
                        roomId: streamer.roomId,
                        userId: streamer.userId,
                        userName: streamer.userName
                    )
                    return (streamer.id, snap.isLive, snap.room)
                }
            }
            while let res = await group.next() {
                if Task.isCancelled {
                    group.cancelAll()
                    break
                }
                updates.append(res)
                if nextIdx < resolvedJobs.count {
                    let (streamer, pKey) = resolvedJobs[nextIdx]
                    nextIdx += 1
                    group.addTask {
                        let snap = await manager.fetchFollowedRoomSnapshot(
                            pluginKey: pKey,
                            roomId: streamer.roomId,
                            userId: streamer.userId,
                            userName: streamer.userName
                        )
                        return (streamer.id, snap.isLive, snap.room)
                    }
                }
            }
        }

        for (id, isLive, freshRoom) in updates {
            if let isLive {
                followLiveStatus[id] = isLive
            }
            if let freshRoom {
                container.store.updateFollowedStreamerSnapshot(from: freshRoom)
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
        if isAngelSearchActive {
            await executeAngelSearch()
            return
        }
        let categoryID = UUID()
        categoryRequest = categoryID
        if forceSyncCategories {
            container.angelLiveManager.invalidateCategoryCache(pluginKey: plugin.key)
            try? await container.angelLiveManager.syncSource(id: plugin.sourceId, force: false)
        }

        guard categoryRequest == categoryID, activePlugin?.key == plugin.key else { return }
        isLoadingCategories = true
        angelError = nil

        do {
            let loadedCats = try await container.angelLiveManager.getCategories(pluginKey: plugin.key)
            // The user may have switched platform meanwhile: never let a stale answer overwrite the new one.
            guard categoryRequest == categoryID, activePlugin?.key == plugin.key else { return }
            isLoadingCategories = false
            categories = loadedCats
            guard !isAngelSearchActive else { return }
            if let firstCat = loadedCats.first {
                selectedCategoryId = firstCat.id
                selectedSubCategoryId = firstCat.subList.first?.id ?? firstCat.id
                await loadAngelRooms(page: 1, append: false)
            } else {
                rooms = []
                isLoadingRooms = false
            }
        } catch {
            guard categoryRequest == categoryID, activePlugin?.key == plugin.key else { return }
            isLoadingCategories = false
            guard !isAngelSearchActive else { return }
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
        guard !isAngelSearchActive, !append || (!isLoadingRooms && !isLoadingMoreRooms) else { return }
        let token = UUID()
        roomRequest = token
        let catId = currentRoomCategoryId
        guard !catId.isEmpty else {
            if !isLoadingCategories && categories.isEmpty { await reloadCurrentAngelPlugin(forceSyncCategories: false) }
            isLoadingRooms = false
            return
        }
        let cacheKey = roomCacheKey(pluginKey: plugin.key, categoryId: catId)
        let cached = roomCache[cacheKey] ?? []

        if append {
            isLoadingMoreRooms = true
        } else {
            angelError = nil
            isLoadingMoreRooms = false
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
            guard roomRequest == token, activePlugin?.key == plugin.key, currentRoomCategoryId == catId else { return }
            if append {
                var existingIds = Set(rooms.map(\.id))
                let fresh = fetched.filter { existingIds.insert($0.id).inserted }
                rooms.append(contentsOf: fresh)
                hasMoreRooms = !fresh.isEmpty
                isLoadingMoreRooms = false
            } else {
                rooms = fetched
                roomCache[cacheKey] = fetched
                hasMoreRooms = !fetched.isEmpty
                isLoadingRooms = false
            }
            roomPage = page
        } catch {
            guard roomRequest == token, activePlugin?.key == plugin.key, currentRoomCategoryId == catId else { return }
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

    private func executeAngelSearch(append: Bool = false) async {
        guard let plugin = activePlugin, !append || (!isLoadingMoreRooms && !isLoadingRooms) else { return }
        let kw = append ? submittedKeyword : angelSearchKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else {
            isAngelSearchActive = false
            await loadAngelRooms(page: 1, append: false)
            return
        }
        let token = UUID()
        roomRequest = token
        let page = append ? roomPage + 1 : 1
        submittedKeyword = kw
        isAngelSearchActive = true
        isLoadingRooms = !append
        isLoadingMoreRooms = append
        angelError = nil
        if !append { rooms = []; hasMoreRooms = false }
        defer {
            if roomRequest == token { isLoadingRooms = false; isLoadingMoreRooms = false }
        }
        do {
            let hits = try await container.angelLiveManager.searchRooms(pluginKey: plugin.key, keyword: kw, page: page)
            guard !Task.isCancelled, roomRequest == token, activePlugin?.key == plugin.key, isAngelSearchActive else { return }
            var ids = Set(rooms.map(\.id))
            let fresh = hits.filter { ids.insert($0.id).inserted }
            rooms.append(contentsOf: fresh)
            roomPage = page
            hasMoreRooms = !fresh.isEmpty
        } catch {
            guard !Task.isCancelled, roomRequest == token, isAngelSearchActive else { return }
            angelError = error.localizedDescription
        }
    }

    private func openAngelLiveRoom(_ room: AngelLiveRoom) async {
        guard resolvingRoomTitle == nil else { return }
        KinoHaptics.shared.tap()
        resolvingRoomTitle = room.roomTitle.isEmpty ? room.userName : room.roomTitle
        angelError = nil
        let launch = UUID()
        liveLaunchID = launch
        defer { if liveLaunchID == launch { resolvingRoomTitle = nil } }

        do {
            let routes = try await container.angelLiveManager.getPlayback(
                pluginKey: room.pluginKey,
                roomId: room.roomId,
                userId: room.userId
            )
            guard liveLaunchID == launch, tabActive, !Task.isCancelled else { return }
            guard let choice = LiveStreamSelection.firstPlayable(routes) else {
                throw AngelLiveError.emptyPlaybackRoutes
            }
            let firstQuality = routes[choice.route].qualitys[choice.quality]
            let streamURL = choice.url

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
                    activeRouteIndex: choice.route,
                    activeQualityIndex: choice.quality
                )
            )
            container.presentPlayer(request: request)
        } catch {
            guard liveLaunchID == launch, tabActive, !Task.isCancelled else { return }
            KinoHaptics.shared.error()
            angelError = error.localizedDescription
        }
    }

    private func reloadActiveIPTVSource(force: Bool) async {
        guard !selectedIPTVSourceId.isEmpty else { return }
        let source = selectedIPTVSourceId
        iptvError = nil
        do {
            _ = try await container.iptvService.loadSource(id: selectedIPTVSourceId, force: force)
        } catch {
            guard source == selectedIPTVSourceId, !Task.isCancelled, !(error is CancellationError) else { return }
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

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Dual-device adaptive root navigation architecture:
/// - Persistent lazy-mounted per-tab views eliminate view-tree destruction during window switching.
/// - iPad Landscape / Wide Split View: Translucent floating frosted-glass Sidebar / Slim Rail.
/// - iPhone & iPad Portrait/Compact: Ultra-slim Floating Glass Dock.
struct AdaptiveRootView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.kinoGlassTheme) private var glassTheme
    @Environment(\.kinoAccentPalette) private var accentPalette

    @State private var isSidebarCompactRail: Bool = false
    @State private var isSidebarOrbMode: Bool = false
    @State private var visitedTabs: Set<AppTab> = []
    @State private var popToRootCounters: [AppTab: Int] = [:]
    @State private var isKeyboardVisible: Bool = false
    @Namespace private var dockNamespace
    @Namespace private var sidebarNamespace

    var body: some View {
        GeometryReader { geo in
            #if canImport(UIKit)
            let isPadIdiom = UIDevice.current.userInterfaceIdiom == .pad
            #else
            let isPadIdiom = false
            #endif
            let useSidebar = isPadIdiom && KinoLayoutMetrics.shouldUseSidebarShell(
                isRegular: horizontalSizeClass == .regular,
                windowWidth: geo.size.width
            )

            ZStack {
                if container.appMode == .music {
                    MusicModeRootView(coordinator: container.musicCoordinator)
                        .transition(.opacity)
                } else {
                    KinoTheme.Palette.canvas.ignoresSafeArea()

                    if useSidebar {
                        iPadGlassSplitShell(windowWidth: geo.size.width)
                    } else {
                        compactFloatingDockShell(windowWidth: geo.size.width, bottomSafeArea: geo.safeAreaInsets.bottom)
                    }
                }
            }
            .animation(.easeInOut(duration: 0.28), value: container.appMode)
            .onAppear {
                // Also evaluate on launch: previously the rail only updated on a later width change.
                syncSidebarRail(width: geo.size.width, isPad: isPadIdiom, animated: false)
            }
            .onChange(of: geo.size.width) { newWidth in
                syncSidebarRail(width: newWidth, isPad: isPadIdiom, animated: true)
            }
        }
        #if canImport(UIKit)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            if !isKeyboardVisible { isKeyboardVisible = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            if isKeyboardVisible { isKeyboardVisible = false }
        }
        #endif
        .onAppear {
            visitedTabs.insert(container.selectedTab)
        }
        .onChange(of: container.selectedTab) { tab in
            if !visitedTabs.contains(tab) {
                visitedTabs.insert(tab)
            }
        }
        .background {
            // Hardware keyboard shortcuts for iPad Magic Keyboard
            Group {
                Button("") { if container.dockTabs.indices.contains(0) { selectOrPop(container.dockTabs[0]) } }.keyboardShortcut("1", modifiers: .command)
                Button("") { if container.dockTabs.indices.contains(1) { selectOrPop(container.dockTabs[1]) } }.keyboardShortcut("2", modifiers: .command)
                Button("") { if container.dockTabs.indices.contains(2) { selectOrPop(container.dockTabs[2]) } }.keyboardShortcut("3", modifiers: .command)
                Button("") { if container.dockTabs.indices.contains(3) { selectOrPop(container.dockTabs[3]) } }.keyboardShortcut("4", modifiers: .command)
                Button("") { if container.dockTabs.indices.contains(4) { selectOrPop(container.dockTabs[4]) } }.keyboardShortcut("5", modifiers: .command)
                Button("") { selectOrPop(.search) }.keyboardShortcut("f", modifiers: .command)
            }
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .fullScreenCover(item: $container.activePlaybackRequest) { request in
            FullScreenPlayerView(request: request)
                .environmentObject(container)
                // Daylight glass inside the always-dark player made white text sit on white cards.
                .environment(\.kinoGlassTheme, container.glassTheme.resolved(for: .dark))
                .environment(\.kinoAccentPalette, container.accentPalette)
                // The cinema player is always dark, whatever the app theme.
                .environment(\.colorScheme, .dark)
                .preferredColorScheme(.dark)
        }
    }

    private func syncSidebarRail(width: CGFloat, isPad: Bool, animated: Bool) {
        guard isPad, horizontalSizeClass == .regular else { return }
        let autoRail = width >= 660 && width < 840
        guard autoRail != isSidebarCompactRail else { return }
        if animated {
            withAnimation(KinoTheme.Motion.standard) { isSidebarCompactRail = autoRail }
        } else {
            isSidebarCompactRail = autoRail
        }
    }

    private func selectOrPop(_ tab: AppTab) {
        if container.selectedTab == tab {
            KinoHaptics.shared.selection()
            popToRootCounters[tab, default: 0] &+= 1
        } else {
            if !visitedTabs.contains(tab) {
                visitedTabs.insert(tab)
            }
            withAnimation(KinoTheme.Motion.pillGlide) {
                container.selectTab(tab)
            }
        }
    }

    // MARK: - Persistent Multi-Tab Stage (Zero View Destruction on Switch)

    private func persistentTabStage(contentWidth: CGFloat? = nil) -> some View {
        ZStack {
            ForEach(AppTab.allCases) { tab in
                if visitedTabs.contains(tab) || container.selectedTab == tab {
                    let isActive = container.selectedTab == tab
                    tabRootView(for: tab, popCounter: popToRootCounters[tab, default: 0])
                        .environment(\.kinoIsTabActive, isActive)
                        .environment(\.kinoOverrideViewportWidth, isActive ? contentWidth : nil)
                        .opacity(isActive ? 1 : 0)
                        .offset(y: isActive ? 0 : 6)
                        .allowsHitTesting(isActive)
                        .accessibilityHidden(!isActive)
                        .zIndex(isActive ? 1 : 0)
                        .animation(KinoTheme.Motion.pageTransition, value: isActive)
                }
            }
        }
    }

    @ViewBuilder
    private func tabRootView(for tab: AppTab, popCounter: Int) -> some View {
        switch tab {
        case .watchNow:
            WatchNowView(popToRootTrigger: popCounter)
        case .discover:
            DiscoverView(popToRootTrigger: popCounter)
        case .cinema:
            CinemaView(popToRootTrigger: popCounter)
        case .live:
            LiveView()
        case .bilibili:
            BilibiliView(popToRootTrigger: popCounter)
        case .search:
            SearchView(popToRootTrigger: popCounter)
        case .library:
            MoreHubView(popToRootTrigger: popCounter)
        }
    }

    // MARK: - iPhone & iPad Portrait / Split-View Floating Dock Shell

    private func compactFloatingDockShell(windowWidth: CGFloat, bottomSafeArea: CGFloat) -> some View {
        let isCenteredIsland = windowWidth >= 500
        // Devices without a home indicator (iPhone SE, Home-button iPads) have no bottom safe area:
        // lift the dock off the screen edge there instead of 4pt.
        let hasHomeIndicator = bottomSafeArea > 0
        let dockBottomPadding: CGFloat = hasHomeIndicator ? (isCenteredIsland ? 10 : 4) : 12
        let showDock = container.isRootTabBarVisible && !isKeyboardVisible
        // Generous clearance: dock (56) + bottom padding + 46pt safe breathing room so bottom rows never sit under the bar.
        let chromeInset: CGFloat = container.isRootTabBarVisible ? 56 + dockBottomPadding + 46 : 0
        return ZStack(alignment: .bottom) {
            persistentTabStage()
                .environment(\.kinoBottomChromeInset, chromeInset)

            if showDock {
                // Soft bottom canvas fade veil so scrolling text/posters dissolve cleanly behind the floating bar.
                LinearGradient(
                    stops: [
                        .init(color: KinoTheme.Palette.canvas.opacity(0.0), location: 0.0),
                        .init(color: KinoTheme.Palette.canvas.opacity(0.76), location: 0.50),
                        .init(color: KinoTheme.Palette.canvas.opacity(0.96), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 68 + dockBottomPadding + max(bottomSafeArea, 18))
                .frame(maxWidth: .infinity)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
                .transition(.opacity)

                FloatingGlassDock(
                    tabs: container.dockTabs,
                    selectedTab: container.selectedTab,
                    accentPalette: container.accentPalette,
                    namespace: dockNamespace,
                    isWideIsland: isCenteredIsland,
                    onSelect: { tab in
                        selectOrPop(tab)
                    }
                )
                .frame(maxWidth: isCenteredIsland ? 420 : .infinity)
                .padding(.horizontal, isCenteredIsland ? 0 : 16)
                .padding(.bottom, dockBottomPadding)
                .ignoresSafeArea(.keyboard, edges: .bottom)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(KinoTheme.Motion.standard, value: showDock)
        // Tab content now follows the keyboard (search fields / results are no longer covered);
        // the dock hides while typing instead of floating over the keyboard.
    }

    // MARK: - iPad Regular Floating Glass Sidebar Shell

    private func iPadGlassSplitShell(windowWidth: CGFloat) -> some View {
        let sidebarWidth = isSidebarOrbMode
            ? 0
            : KinoLayoutMetrics.sidebarWidth(windowWidth: windowWidth, compact: isSidebarCompactRail)
        let contentWidth = max(0, windowWidth - sidebarWidth)

        return ZStack(alignment: .leading) {
            persistentTabStage(contentWidth: contentWidth)
                .frame(width: contentWidth)
                .frame(maxHeight: .infinity)
                .padding(.leading, sidebarWidth)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                // The content grid commits once to its final width. Only the
                // sidebar's compositing layer animates through intermediate
                // frames, so LazyVGrid never rebuilds dozens of times.
                .transaction { transaction in
                    transaction.animation = nil
                }
                .zIndex(1)

            if isSidebarOrbMode {
                VStack {
                    Spacer()
                    HStack {
                        Button {
                            KinoHaptics.shared.selection()
                            withAnimation(KinoTheme.Motion.standard) {
                                isSidebarOrbMode = false
                                isSidebarCompactRail = false
                            }
                        } label: {
                            Image(systemName: "sidebar.left")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(accentPalette.bright)
                                .frame(width: 48, height: 48)
                                .kinoLiquidGlass(
                                    tint: Color(hex: 0x0B101C).opacity(0.52),
                                    interactive: true,
                                    in: Circle()
                                )
                                .shadow(color: .black.opacity(0.34), radius: 14, y: 7)
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.94))
                        .accessibilityLabel("展开侧边栏")
                        Spacer()
                    }
                    .padding(.leading, 16)
                    .padding(.bottom, 16)
                }
                .zIndex(3)
                .transition(.opacity.combined(with: .scale(scale: 0.82)))
            } else {
                iPadSidebar
                    .frame(width: sidebarWidth)
                    .frame(maxHeight: .infinity)
                    .zIndex(2)
                    .transition(.opacity)
            }
        }
        .animation(KinoTheme.Motion.standard, value: sidebarWidth)
    }

    private var iPadSidebar: some View {
        let isTranslucent = glassTheme.isLightGlass
        return VStack(alignment: .leading, spacing: 0) {
            // One stable view tree. The label collapses through frame/opacity
            // instead of replacing the header with a different branch.
            HStack(spacing: isSidebarCompactRail ? 2 : 9) {
                KinoBrandMark(size: 28)
                    .frame(width: isSidebarCompactRail ? 28 : 40, height: 40)

                Text("Lgerkino")
                    .font(.system(size: 16.5, weight: .semibold))
                    .tracking(0.2)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .lineLimit(1)
                    .frame(maxWidth: isSidebarCompactRail ? 0 : .infinity, alignment: .leading)
                    .clipped()
                    .opacity(isSidebarCompactRail ? 0 : 1)

                Button {
                    KinoHaptics.shared.selection()
                    withAnimation(KinoTheme.Motion.standard) {
                        isSidebarCompactRail.toggle()
                    }
                } label: {
                    Image(systemName: isSidebarCompactRail ? "sidebar.left" : "sidebar.leading")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .frame(width: isSidebarCompactRail ? 20 : 26, height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isSidebarCompactRail ? "展开侧边栏" : "折叠侧边栏")

                if !isSidebarCompactRail {
                    Button {
                        KinoHaptics.shared.selection()
                        withAnimation(KinoTheme.Motion.standard) {
                            isSidebarOrbMode = true
                        }
                    } label: {
                        Image(systemName: "circle.grid.2x2")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(KinoTheme.Palette.textTertiary)
                            .frame(width: 26, height: 28)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("最小化为悬浮球")
                    .transition(.opacity)
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, 6)
            .padding(.top, 16)
            .padding(.bottom, 12)

            Rectangle()
                .fill(isTranslucent ? Color.white.opacity(0.14) : KinoTheme.Palette.hairline)
                .frame(height: 0.5)
                .padding(.horizontal, 10)
                .padding(.bottom, 12)

            // Navigation items
            ScrollView(showsIndicators: false) {
                VStack(spacing: 5) {
                    ForEach(container.dockTabs) { tab in
                        iPadSidebarRow(tab: tab)
                    }
                }
                .padding(.horizontal, 10)
            }

            Spacer(minLength: 10)

            // Clean Theme Toggle (Dark Glass / Translucent Glass)
            Button {
                withAnimation(.easeInOut(duration: 0.3)) {
                    container.toggleGlassTheme()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: container.glassTheme.iconName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(KinoTheme.Palette.amberBright)
                        .frame(width: 38, height: 36)

                    Text(container.glassTheme.displayName)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .lineLimit(1)

                    Spacer(minLength: 0)

                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                }
                .frame(maxWidth: isSidebarCompactRail ? 48 : .infinity)
                .clipped()
                .opacity(1)
                .kinoGlassCard(cornerRadius: 12, tintOpacity: 0.58)
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
            .padding(.horizontal, 10)
            .padding(.bottom, 16)
        }
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Rectangle().fill(
                    isTranslucent
                        ? Color.white.opacity(0.06)
                        : Color(hex: 0x07090F).opacity(0.56)
                )
                LinearGradient(
                    colors: [
                        Color.white.opacity(isTranslucent ? 0.12 : 0.05),
                        Color.clear
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
            .ignoresSafeArea()
        }
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isTranslucent ? 0.28 : 0.14),
                            Color.white.opacity(isTranslucent ? 0.12 : 0.05),
                            Color.white.opacity(isTranslucent ? 0.20 : 0.09)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 0.6)
                .ignoresSafeArea()
        }
    }

    private func iPadSidebarRow(tab: AppTab) -> some View {
        let isSelected = container.selectedTab == tab
        let isTranslucent = glassTheme.isLightGlass
        return Button {
            selectOrPop(tab)
        } label: {
            HStack(spacing: 0) {
                Image(systemName: isSelected ? tab.selectedSystemImage : tab.systemImage)
                    .font(.system(size: 16, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? accentPalette.bright : KinoTheme.Palette.textSecondary)
                    .frame(width: 52, height: 42)

                Text(tab.title)
                    .font(.system(size: 14, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? KinoTheme.Palette.textPrimary : KinoTheme.Palette.textSecondary)
                    .lineLimit(1)
                    .frame(maxWidth: isSidebarCompactRail ? 0 : .infinity, alignment: .leading)
                    .padding(.leading, isSidebarCompactRail ? 0 : 4)
                    .opacity(isSidebarCompactRail ? 0 : 1)
                    .clipped()
            }
            .frame(height: isSidebarCompactRail ? 54 : 42)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            isTranslucent
                                ? Color.white.opacity(0.14)
                                : accentPalette.glow.opacity(0.88)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(
                                    LinearGradient(
                                        colors: [
                                            accentPalette.bright.opacity(isTranslucent ? 0.62 : 0.48),
                                            Color.white.opacity(isTranslucent ? 0.24 : 0.08)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 0.75
                                )
                        }
                        .matchedGeometryEffect(id: "sidebarActive", in: sidebarNamespace)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Silky Floating Liquid Glass Dock

private struct FloatingGlassDock: View {
    @Environment(\.kinoGlassTheme) private var rawGlassTheme
    @Environment(\.colorScheme) private var dockScheme

    let tabs: [AppTab]
    let selectedTab: AppTab
    let accentPalette: KinoAccentPalette
    let namespace: Namespace.ID
    var isWideIsland: Bool = false
    let onSelect: (AppTab) -> Void

    /// Finger-tracking index while the user drags across the dock (system tab-bar behaviour).
    @State private var scrubIndex: Int?
    @State private var scrubStartIndex: Int?
    @State private var dockWidth: CGFloat = 0

    private var glassTheme: KinoGlassTheme { rawGlassTheme.resolved(for: dockScheme) }
    /// One spring for every pill movement: critically-damped enough to never wobble, fast enough to feel direct.
    private static let glide = Animation.spring(response: 0.34, dampingFraction: 0.82)

    var body: some View {
        let isTranslucent = glassTheme.isLightGlass
        let selectedIndex = tabs.firstIndex(of: selectedTab) ?? 0
        let highlighted = scrubIndex ?? selectedIndex
        let isScrubbing = scrubIndex != nil
        KinoGlassGroup(spacing: 6) {
            HStack(spacing: isWideIsland ? 6 : 2) {
                ForEach(Array(tabs.enumerated()), id: \.offset) { idx, tab in
                    let isOn = idx == highlighted
                    Button {
                        onSelect(tab)
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: isOn ? tab.selectedSystemImage : tab.systemImage)
                                .font(.system(size: 16.5, weight: isOn ? .semibold : .regular))
                                .scaleEffect(isOn ? (isScrubbing ? 1.16 : 1.08) : 1.0)
                                .frame(height: 19)

                            Text(tab.title)
                                .font(.system(size: 9.5, weight: isOn ? .semibold : .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(isOn ? accentPalette.bright : KinoTheme.Palette.ink.opacity(0.92))
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background {
                            if isOn {
                                Capsule(style: .continuous)
                                    .fill(pillFill(isTranslucent: isTranslucent, scrubbing: isScrubbing))
                                    .overlay {
                                        Capsule(style: .continuous)
                                            .strokeBorder(pillRim(isTranslucent: isTranslucent), lineWidth: 0.5)
                                    }
                                    .padding(.horizontal, isScrubbing ? 1 : 4)
                                    .padding(.vertical, isScrubbing ? 0 : 3)
                                    .matchedGeometryEffect(id: "dockPill", in: namespace)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(idx == selectedIndex ? .isSelected : [])
                }
            }
            .animation(Self.glide, value: highlighted)
            .animation(Self.glide, value: isScrubbing)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background {
                GeometryReader { geo in
                    Color.clear
                        .onAppear { dockWidth = geo.size.width }
                        .onChange(of: geo.size.width) { dockWidth = $0 }
                }
            }
            .simultaneousGesture(scrubGesture)
            .background {
                if glassTheme == .daylight {
                    Capsule(style: .continuous)
                        .fill(.thickMaterial)
                        .overlay {
                            Capsule(style: .continuous)
                                .fill(Color(hex: 0xFAF7F0).opacity(0.88))
                        }
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(Color(hex: 0x3A2E22).opacity(0.11), lineWidth: 0.7)
                        }
                } else {
                    Capsule(style: .continuous)
                        .fill(.regularMaterial)
                        .overlay {
                            Capsule(style: .continuous)
                                .fill(Color(hex: 0x1B1916).opacity(glassTheme == .translucent ? 0.58 : 0.84))
                        }
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(Color(hex: 0xF5EFE6).opacity(0.16), lineWidth: 0.65)
                        }
                }
            }
            .clipShape(Capsule(style: .continuous))
            .shadow(
                color: Color(hex: 0x2B2118).opacity(glassTheme == .daylight ? 0.11 : 0.36),
                radius: 16, x: 0, y: 6
            )
        }
    }

    private var scrubGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .local)
            .onChanged { value in
                guard dockWidth > 16, !tabs.isEmpty else { return }
                let inner = dockWidth - 16
                let x = min(max(0, value.location.x - 8), inner - 0.5)
                let idx = min(tabs.count - 1, max(0, Int(x / (inner / CGFloat(tabs.count)))))
                if scrubStartIndex == nil {
                    let startX = min(max(0, value.startLocation.x - 8), inner - 0.5)
                    scrubStartIndex = min(tabs.count - 1, max(0, Int(startX / (inner / CGFloat(tabs.count)))))
                }
                if scrubIndex != idx {
                    if scrubIndex != nil { KinoHaptics.shared.selection() }
                    scrubIndex = idx
                }
            }
            .onEnded { _ in
                // Only commit when the finger ended on a different tab than it started on; a drag that
                // returns to its start tab is delivered as a normal tap by that tab's Button.
                if let idx = scrubIndex, let start = scrubStartIndex, idx != start,
                   tabs.indices.contains(idx), tabs[idx] != selectedTab {
                    onSelect(tabs[idx])
                }
                scrubIndex = nil
                scrubStartIndex = nil
            }
    }

    private func pillFill(isTranslucent: Bool, scrubbing: Bool) -> Color {
        if glassTheme == .daylight {
            return Color(hex: 0x3A2E22).opacity(scrubbing ? 0.11 : 0.075)
        }
        return Color(hex: 0xF5EFE6).opacity(scrubbing ? 0.22 : (isTranslucent ? 0.18 : 0.12))
    }

    private func pillRim(isTranslucent: Bool) -> Color {
        glassTheme == .daylight ? Color(hex: 0xFFFDF8).opacity(0.82) : Color(hex: 0xF5EFE6).opacity(isTranslucent ? 0.24 : 0.14)
    }
}

/// iOS 26 Liquid Glass already renders its own depth & shadow; stacking a large blurred shadow under it
/// costs an offscreen pass every frame and makes the dock look heavier than system bars.
private struct DockDepthModifier: ViewModifier {
    let theme: KinoGlassTheme

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
        } else {
            content.shadow(
                color: Color.black.opacity(theme == .daylight ? 0.10 : (theme.isLightGlass ? 0.14 : 0.32)),
                radius: 18, x: 0, y: 8
            )
        }
    }
}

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
                        .allowsHitTesting(isActive)
                        .accessibilityHidden(!isActive)
                        .zIndex(isActive ? 1 : 0)
                        .animation(.easeOut(duration: 0.16), value: isActive)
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
        case .music:
            MusicModeRootView(coordinator: container.musicCoordinator)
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
        let horizontalInset: CGFloat = isCenteredIsland ? 0 : 16
        let resolvedDockWidth = isCenteredIsland
            ? min(420, max(260, windowWidth - 32))
            : max(260, windowWidth - horizontalInset * 2)
        let showDock = container.isRootTabBarVisible && !isKeyboardVisible
        let showsMiniVinylReserve = showDock && container.selectedTab != .music && container.musicCoordinator.currentTrack != nil
        // Generous clearance: dock (58) + bottom padding + optional 44pt micro-vinyl capsule + breathing room.
        let chromeInset: CGFloat = container.isRootTabBarVisible
            ? 58 + dockBottomPadding + 38 + (showsMiniVinylReserve ? 52 : 0)
            : 0
        return ZStack(alignment: .bottom) {
            persistentTabStage()
                .environment(\.kinoBottomChromeInset, chromeInset)

            // Anti-bleed 72pt bottom progressive blur + alpha gradient mask feathering scrolling content under the dock.
            if showDock {
                BottomProgressiveDockScrim(bottomSafeArea: bottomSafeArea)
                    .transition(.opacity)
            }

            if showDock {
                VStack(spacing: 8) {
                    if let resumeTrack = container.musicResumePromptTrack {
                        MusicResumeToast(
                            track: resumeTrack,
                            onResume: {
                                withAnimation(KinoTheme.Motion.standard) {
                                    container.resumeMusicAfterVideo()
                                }
                            },
                            onDismiss: {
                                withAnimation(KinoTheme.Motion.snappy) {
                                    container.dismissMusicResumePrompt()
                                }
                            }
                        )
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    if container.selectedTab != .music {
                        MicroVinylCapsuleHost(
                            coordinator: container.musicCoordinator,
                            namespace: dockNamespace,
                            onOpenMusic: {
                                withAnimation(KinoTheme.Motion.standard) {
                                    selectOrPop(.music)
                                }
                            }
                        )
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    FloatingGlassDock(
                        tabs: container.dockTabs,
                        selectedTab: container.selectedTab,
                        accentPalette: container.accentPalette,
                        namespace: dockNamespace,
                        dockWidth: resolvedDockWidth,
                        isWideIsland: isCenteredIsland,
                        onSelect: { tab in
                            selectOrPop(tab)
                        }
                    )
                }
                .frame(maxWidth: isCenteredIsland ? 420 : .infinity)
                .padding(.horizontal, horizontalInset)
                .padding(.bottom, dockBottomPadding)
                .ignoresSafeArea(.keyboard, edges: .bottom)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let resumeTrack = container.musicResumePromptTrack {
                MusicResumeToast(
                    track: resumeTrack,
                    onResume: {
                        withAnimation(KinoTheme.Motion.standard) {
                            container.resumeMusicAfterVideo()
                        }
                    },
                    onDismiss: {
                        withAnimation(KinoTheme.Motion.snappy) {
                            container.dismissMusicResumePrompt()
                        }
                    }
                )
                .padding(.horizontal, horizontalInset)
                .padding(.bottom, max(16, bottomSafeArea + 8))
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(KinoTheme.Motion.standard, value: showDock)
        .animation(KinoTheme.Motion.standard, value: container.musicResumePromptTrack?.id)
        .animation(KinoTheme.Motion.standard, value: container.selectedTab)
        // Tab content follows the keyboard; the dock hides while typing instead of floating over it.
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

            if let resumeTrack = container.musicResumePromptTrack {
                VStack {
                    Spacer()
                    MusicResumeToast(
                        track: resumeTrack,
                        onResume: {
                            withAnimation(KinoTheme.Motion.standard) {
                                container.resumeMusicAfterVideo()
                            }
                        },
                        onDismiss: {
                            withAnimation(KinoTheme.Motion.snappy) {
                                container.dismissMusicResumePrompt()
                            }
                        }
                    )
                    .padding(.leading, sidebarWidth + 24)
                    .padding(.trailing, 24)
                    .padding(.bottom, 22)
                }
                .zIndex(4)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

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
                                    tint: Color(hex: 0x1A1816).opacity(0.52),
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

            if !isSidebarCompactRail && container.selectedTab != .music {
                MicroVinylCapsuleHost(
                    coordinator: container.musicCoordinator,
                    namespace: sidebarNamespace,
                    onOpenMusic: {
                        withAnimation(KinoTheme.Motion.standard) {
                            selectOrPop(.music)
                        }
                    }
                )
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
                .transition(.opacity)
            }

            // Clean Theme Toggle (Dark Glass / Translucent Glass / Warm Paper)
            Button {
                withAnimation(.easeInOut(duration: 0.3)) {
                    container.toggleGlassTheme()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: container.glassTheme.iconName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(KinoTheme.Palette.vermilion)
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
                    glassTheme == .daylight
                        ? Color(hex: 0xF5F1E8).opacity(0.76)
                        : (isTranslucent ? Color.white.opacity(0.06) : Color(hex: 0x0F0E0D).opacity(0.66))
                )
                LinearGradient(
                    colors: [
                        Color.white.opacity(glassTheme == .daylight ? 0.36 : (isTranslucent ? 0.12 : 0.04)),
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
                    glassTheme == .daylight
                        ? Color(hex: 0x1F1C19).opacity(0.08)
                        : Color.white.opacity(isTranslucent ? 0.22 : 0.10)
                )
                .frame(width: 0.5)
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

// MARK: - Crystal-Clear Floating Liquid Glass Dock (iOS 26 Native Liquid Glass + 120Hz iOS 16-18 Fallback)

private struct FloatingGlassDock: View {
    @Environment(\.kinoGlassTheme) private var rawGlassTheme
    @Environment(\.colorScheme) private var dockScheme

    let tabs: [AppTab]
    let selectedTab: AppTab
    let accentPalette: KinoAccentPalette
    let namespace: Namespace.ID
    let dockWidth: CGFloat
    var isWideIsland: Bool = false
    let onSelect: (AppTab) -> Void

    /// Finger-tracking index while the user drags across the dock (native iOS 26 liquid lens scrub).
    @State private var scrubIndex: Int?
    @State private var scrubStartIndex: Int?

    private var glassTheme: KinoGlassTheme { rawGlassTheme.resolved(for: dockScheme) }
    /// Critically-damped glide spring for fluid, bounce-free pill transitions.
    private static let glide = Animation.spring(response: 0.30, dampingFraction: 0.82)

    var body: some View {
        let isDaylight = glassTheme == .daylight
        let isTranslucent = glassTheme == .translucent
        let selectedIndex = tabs.firstIndex(of: selectedTab) ?? 0
        let highlighted = scrubIndex ?? selectedIndex
        let isScrubbing = scrubIndex != nil

        KinoGlassGroup(spacing: 8) {
            HStack(spacing: isWideIsland ? 6 : 2) {
                ForEach(Array(tabs.enumerated()), id: \.offset) { idx, tab in
                    let isOn = idx == highlighted
                    Button {
                        onSelect(tab)
                    } label: {
                        VStack(spacing: 2.5) {
                            Image(systemName: isOn ? tab.selectedSystemImage : tab.systemImage)
                                .font(.system(size: 18, weight: isOn ? .semibold : .medium))
                                .scaleEffect(isOn ? (isScrubbing ? 1.14 : 1.04) : 1.0)
                                .frame(height: 22)

                            Text(tab.title)
                                .font(.system(size: 9.5, weight: isOn ? .semibold : .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(
                            isOn
                                ? activeForeground(isDaylight: isDaylight)
                                : inactiveForeground(isDaylight: isDaylight)
                        )
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background {
                            if isOn {
                                activePillLens(
                                    isDaylight: isDaylight,
                                    isTranslucent: isTranslucent,
                                    scrubbing: isScrubbing
                                )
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
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .simultaneousGesture(scrubGesture)
            .modifier(
                LiquidGlassDockChromeModifier(
                    glassTheme: glassTheme,
                    isScrubbing: isScrubbing
                )
            )
        }
    }

    @ViewBuilder
    private func activePillLens(isDaylight: Bool, isTranslucent: Bool, scrubbing: Bool) -> some View {
        let capsule = Capsule(style: .continuous)
        if #available(iOS 26.0, *) {
            if scrubbing {
                // Magnifying refractive liquid lens that swells cleanly above the bar while scrubbing across tabs.
                capsule
                    .fill(Color.clear)
                    .glassEffect(Glass.clear.interactive(), in: capsule)
                    .scaleEffect(x: 1.08, y: 1.18)
                    .matchedGeometryEffect(id: "dockPill", in: namespace)
                    .glassEffectID("dockScrubLens", in: namespace)
            } else {
                capsule
                    .fill(pillFill(isDaylight: isDaylight, isTranslucent: isTranslucent, scrubbing: false))
                    .overlay {
                        capsule
                            .strokeBorder(pillRimGradient(isDaylight: isDaylight, isTranslucent: isTranslucent), lineWidth: 0.6)
                    }
                    .padding(.horizontal, 2)
                    .padding(.vertical, 1)
                    .matchedGeometryEffect(id: "dockPill", in: namespace)
            }
        } else {
            capsule
                .fill(pillFill(isDaylight: isDaylight, isTranslucent: isTranslucent, scrubbing: scrubbing))
                .overlay {
                    capsule
                        .strokeBorder(pillRimGradient(isDaylight: isDaylight, isTranslucent: isTranslucent), lineWidth: scrubbing ? 0.9 : 0.6)
                }
                .scaleEffect(x: scrubbing ? 1.07 : 1.0, y: scrubbing ? 1.15 : 1.0)
                .padding(.horizontal, scrubbing ? 0 : 2)
                .padding(.vertical, scrubbing ? 0 : 1)
                .matchedGeometryEffect(id: "dockPill", in: namespace)
        }
    }

    private func activeForeground(isDaylight: Bool) -> Color {
        isDaylight ? accentPalette.deep : accentPalette.bright
    }

    private func inactiveForeground(isDaylight: Bool) -> Color {
        isDaylight ? Color(hex: 0x1F1C19).opacity(0.68) : Color(hex: 0xF4F0E8).opacity(0.72)
    }

    private var scrubGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .local)
            .onChanged { value in
                guard dockWidth > 16, !tabs.isEmpty else { return }
                let inner = dockWidth - 12
                let x = min(max(0, value.location.x - 6), inner - 0.5)
                let idx = min(tabs.count - 1, max(0, Int(x / (inner / CGFloat(tabs.count)))))
                if scrubStartIndex == nil {
                    let startX = min(max(0, value.startLocation.x - 6), inner - 0.5)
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

    private func pillFill(isDaylight: Bool, isTranslucent: Bool, scrubbing: Bool) -> Color {
        if isDaylight {
            return Color(hex: 0x1F1C19).opacity(scrubbing ? 0.09 : 0.055)
        }
        return Color(hex: 0xF4F0E8).opacity(scrubbing ? 0.18 : (isTranslucent ? 0.16 : 0.11))
    }

    private func pillRimGradient(isDaylight: Bool, isTranslucent: Bool) -> LinearGradient {
        if isDaylight {
            return LinearGradient(
                colors: [Color.white.opacity(0.65), Color(hex: 0x1F1C19).opacity(0.08), Color.white.opacity(0.45)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        return LinearGradient(
            colors: [
                Color.white.opacity(isTranslucent ? 0.36 : 0.24),
                Color.white.opacity(0.06),
                Color.white.opacity(isTranslucent ? 0.20 : 0.12)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

// MARK: - Bottom 72pt Anti-Bleed Progressive Blur + Alpha Gradient Mask

/// Feathers scrolling text/posters smoothly before they enter the floating dock so typography never bleeds through.
private struct BottomProgressiveDockScrim: View {
    @Environment(\.kinoGlassTheme) private var rawGlassTheme
    @Environment(\.colorScheme) private var colorScheme
    let bottomSafeArea: CGFloat

    private var glassTheme: KinoGlassTheme { rawGlassTheme.resolved(for: colorScheme) }

    var body: some View {
        let isDaylight = glassTheme == .daylight
        let canvasTint = isDaylight ? Color(hex: 0xF5F1E8) : Color(hex: 0x0F0E0D)
        let totalHeight = 72 + max(0, bottomSafeArea)

        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black.opacity(0.45), location: 0.42),
                            .init(color: .black.opacity(0.88), location: 0.78),
                            .init(color: .black, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }

            LinearGradient(
                stops: [
                    .init(color: canvasTint.opacity(0.0), location: 0.0),
                    .init(color: canvasTint.opacity(isDaylight ? 0.48 : 0.40), location: 0.55),
                    .init(color: canvasTint.opacity(isDaylight ? 0.86 : 0.80), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .frame(height: totalHeight)
        .frame(maxWidth: .infinity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .ignoresSafeArea(edges: .bottom)
    }
}

// MARK: - Cross-Domain 44pt Micro-Vinyl Capsule

/// Isolated observer host so `MusicPlayerCoordinator` publishes never re-render the entire root shell.
private struct MicroVinylCapsuleHost: View {
    @ObservedObject var coordinator: MusicPlayerCoordinator
    let namespace: Namespace.ID
    let onOpenMusic: () -> Void

    var body: some View {
        if let track = coordinator.currentTrack {
            MicroVinylCapsule(
                track: track,
                isPlaying: coordinator.isPlaying,
                clock: coordinator.clock,
                onTogglePlayPause: { coordinator.togglePlayPause() },
                onTapOpen: onOpenMusic
            )
        }
    }
}

private struct MicroVinylCapsule: View {
    @Environment(\.kinoGlassTheme) private var rawGlassTheme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.kinoAccentPalette) private var accentPalette

    let track: MusicTrack
    let isPlaying: Bool
    let clock: MusicPlaybackClock
    let onTogglePlayPause: () -> Void
    let onTapOpen: () -> Void

    private var glassTheme: KinoGlassTheme { rawGlassTheme.resolved(for: colorScheme) }

    var body: some View {
        let isDaylight = glassTheme == .daylight
        let capsule = Capsule(style: .continuous)

        HStack(spacing: 10) {
            MicroSpinningVinylThumb(urlString: track.artworkURL, isPlaying: isPlaying)
                .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 1) {
                Text(track.title)
                    .font(KinoTheme.Typography.editorialTitle(size: 13, weight: .semibold))
                    .foregroundStyle(isDaylight ? Color(hex: 0x1F1C19) : Color(hex: 0xF4F0E8))
                    .lineLimit(1)

                Text(track.artistDisplay)
                    .font(KinoTheme.Typography.monoMeta(size: 10, weight: .regular))
                    .foregroundStyle(isDaylight ? Color(hex: 0x7D756D) : Color(hex: 0xA8A095))
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Button {
                onTogglePlayPause()
            } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isDaylight ? Color(hex: 0x1F1C19) : Color(hex: 0xF4F0E8))
                    .frame(width: 32, height: 32)
                    .contentShape(Circle())
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.90, triggerHaptic: false))
            .accessibilityLabel(isPlaying ? "暂停音乐" : "播放音乐")
        }
        .padding(.leading, 7)
        .padding(.trailing, 8)
        .frame(height: 44)
        .overlay(alignment: .bottom) {
            MicroVinylProgressLine(clock: clock, tint: accentPalette.bright)
                .padding(.horizontal, 18)
        }
        .contentShape(capsule)
        .onTapGesture {
            onTapOpen()
        }
        .background {
            ZStack {
                capsule.fill(.ultraThinMaterial)
                capsule.fill(
                    isDaylight
                        ? Color(hex: 0xFBF9F4).opacity(0.68)
                        : Color(hex: 0x1A1816).opacity(0.66)
                )
                // Inner top highlight: 0.5pt white @ 65%
                capsule.inset(by: 0.5).strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isDaylight ? 0.65 : 0.28),
                            Color.white.opacity(0.06),
                            Color.clear
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.5
                )
                // Outer micro-border: 0.5pt warm charcoal @ 8% (light) / subtle light (dark)
                capsule.strokeBorder(
                    isDaylight
                        ? Color(hex: 0x1F1C19).opacity(0.08)
                        : Color(hex: 0xF4F0E8).opacity(0.14),
                    lineWidth: 0.5
                )
            }
            .clipShape(capsule)
        }
        #if canImport(UIKit)
        .background {
            KinoStaticCapsuleShadow(
                opacity: isDaylight ? 0.08 : 0.24,
                radius: 10,
                yOffset: 4
            )
        }
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityHint("轻点进入声乐页面")
    }
}

/// Isolated 16Hz cinnabar progress hairline along the bottom edge of the micro-vinyl capsule.
private struct MicroVinylProgressLine: View {
    @ObservedObject var clock: MusicPlaybackClock
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let fraction = CGFloat(min(1, max(0, clock.progress)))
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(tint.opacity(0.16))
                    .frame(height: 1)
                Capsule(style: .continuous)
                    .fill(tint)
                    .frame(width: max(0, geo.size.width * fraction), height: 1)
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .frame(height: 2)
        .allowsHitTesting(false)
    }
}

/// Smooth GPU rotation for the 30pt micro-vinyl sleeve that pauses immediately when playback stops.
private struct MicroSpinningVinylThumb: View {
    let urlString: String?
    let isPlaying: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isPlaying)) { context in
            let angle = isPlaying
                ? Angle.degrees(context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 12.0) * 30.0)
                : .zero

            ZStack {
                Circle()
                    .fill(Color(hex: 0x1A1816))

                if let urlString, !urlString.isEmpty {
                    KinoPosterImage(
                        urlString: urlString,
                        cornerRadius: 15,
                        placeholderIcon: "music.note",
                        maxPixelSize: 120,
                        showBorder: false
                    )
                    .clipShape(Circle())
                    .padding(1.5)
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color(hex: 0xF4F0E8).opacity(0.75))
                }

                // Subtle center spindle hole
                Circle()
                    .fill(Color(hex: 0xFBF9F4).opacity(0.88))
                    .frame(width: 5, height: 5)
                Circle()
                    .fill(Color(hex: 0x1F1C19))
                    .frame(width: 2, height: 2)
            }
            .overlay {
                Circle()
                    .strokeBorder(Color(hex: 0x1F1C19).opacity(0.16), lineWidth: 0.5)
            }
            .rotationEffect(angle)
        }
    }
}

// MARK: - Subtle Audio Resume Toast ("继续听《歌名》")

private struct MusicResumeToast: View {
    @Environment(\.kinoGlassTheme) private var rawGlassTheme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.kinoAccentPalette) private var accentPalette

    let track: MusicTrack
    let onResume: () -> Void
    let onDismiss: () -> Void

    private var glassTheme: KinoGlassTheme { rawGlassTheme.resolved(for: colorScheme) }

    var body: some View {
        let isDaylight = glassTheme == .daylight
        let capsule = Capsule(style: .continuous)

        HStack(spacing: 8) {
            Button(action: onResume) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(accentPalette.bright)
                        .frame(width: 6, height: 6)

                    Text("继续听《\(track.title)》")
                        .font(KinoTheme.Typography.editorialTitle(size: 12.5, weight: .medium))
                        .foregroundStyle(isDaylight ? Color(hex: 0x1F1C19) : Color(hex: 0xF4F0E8))
                        .lineLimit(1)

                    Image(systemName: "play.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(accentPalette.bright)
                }
            }
            .buttonStyle(.plain)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(isDaylight ? Color(hex: 0x7D756D) : Color(hex: 0xA8A095))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提示")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background {
            ZStack {
                capsule.fill(.ultraThinMaterial)
                capsule.fill(isDaylight ? Color(hex: 0xFBF9F4).opacity(0.86) : Color(hex: 0x1A1816).opacity(0.86))
                capsule.inset(by: 0.5).strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(isDaylight ? 0.65 : 0.24), Color.clear],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.5
                )
                capsule.strokeBorder(
                    isDaylight ? Color(hex: 0x1F1C19).opacity(0.08) : Color(hex: 0xF4F0E8).opacity(0.14),
                    lineWidth: 0.5
                )
            }
            .clipShape(capsule)
        }
        .shadow(color: Color(hex: 0x1F1C19).opacity(isDaylight ? 0.08 : 0.28), radius: 10, y: 4)
    }
}

/// GPU-native Liquid Glass capsule surface for the bottom floating dock.
/// - iOS 26+: Real WindowServer `.glassEffect(.clear/.regular)` with optical refraction and zero SwiftUI offscreen shadow pass.
/// - iOS 16-18: Crystal-clear `.ultraThinMaterial` with double micro-border and pre-pathed `KinoStaticCapsuleShadow` (zero scroll hitching).
private struct LiquidGlassDockChromeModifier: ViewModifier {
    let glassTheme: KinoGlassTheme
    let isScrubbing: Bool

    func body(content: Content) -> some View {
        let capsule = Capsule(style: .continuous)
        if #available(iOS 26.0, *) {
            let baseGlass: Glass = {
                switch glassTheme {
                case .daylight:
                    return Glass.regular.tint(Color(hex: 0xFBF9F4).opacity(0.28)).interactive()
                case .translucent:
                    return Glass.clear.interactive()
                case .obsidian:
                    return Glass.clear.tint(Color(hex: 0x1A1816).opacity(0.24)).interactive()
                }
            }()
            content
                .glassEffect(baseGlass, in: capsule)
                .overlay {
                    capsule.strokeBorder(
                        glassTheme == .daylight
                            ? Color(hex: 0x1F1C19).opacity(0.08)
                            : Color(hex: 0xF4F0E8).opacity(0.14),
                        lineWidth: 0.5
                    )
                }
        } else {
            let isDaylight = glassTheme == .daylight
            let isTranslucent = glassTheme == .translucent
            content
                .background {
                    ZStack {
                        capsule.fill(.ultraThinMaterial)

                        if isDaylight {
                            capsule.fill(Color(hex: 0xFBF9F4).opacity(0.62))
                        } else if isTranslucent {
                            capsule.fill(Color.white.opacity(0.08))
                        } else {
                            capsule.fill(Color(hex: 0x1A1816).opacity(0.56))
                        }

                        // Subtle curved top-edge liquid meniscus glaze.
                        capsule.fill(
                            LinearGradient(
                                stops: [
                                    .init(color: Color.white.opacity(isDaylight ? 0.36 : 0.14), location: 0.0),
                                    .init(color: Color.clear, location: 0.45)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                        // Double micro-border 1: inner top edge highlight (0.5pt #FFFFFF @ 65% on light).
                        capsule.inset(by: 0.5).strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(isDaylight ? 0.65 : (isTranslucent ? 0.48 : 0.30)),
                                    Color.white.opacity(isDaylight ? 0.08 : 0.04),
                                    Color.clear
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.5
                        )

                        // Double micro-border 2: outer hairline (0.5pt #1F1C19 @ 8% on light / subtle light on dark).
                        capsule.strokeBorder(
                            isDaylight
                                ? Color(hex: 0x1F1C19).opacity(0.08)
                                : Color(hex: 0xF4F0E8).opacity(isTranslucent ? 0.22 : 0.14),
                            lineWidth: 0.5
                        )
                    }
                    .clipShape(capsule)
                }
                #if canImport(UIKit)
                .background {
                    // Explicit CALayer.shadowPath behind the material: zero offscreen alpha-mask shadow pass during 120Hz scroll.
                    KinoStaticCapsuleShadow(
                        opacity: isDaylight ? 0.09 : 0.28,
                        radius: isScrubbing ? 18 : 14,
                        yOffset: 6
                    )
                }
                #endif
        }
    }
}

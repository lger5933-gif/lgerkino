import SwiftUI
import Combine
#if canImport(UIKit)
import UIKit
#endif

/// Dual-device adaptive root navigation architecture:
/// - Persistent lazy-mounted per-tab views eliminate view-tree destruction during window switching.
/// - iPad Landscape / Wide Split View: Translucent floating frosted-glass Sidebar / Slim Rail.
/// - iPhone & iPad Portrait/Compact: Ultra-slim Floating Glass Dock.
struct AdaptiveRootView: View {
    @ObservedObject var selection: AppContainer.TabSelection
    @EnvironmentObject private var container: AppContainer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var musicPlaying = false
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
            .animation(KinoMotion.resolve(KinoTheme.Motion.cinemaFade, reduceMotion: reduceMotion), value: container.appMode)
            .onAppear {
                // Also evaluate on launch: previously the rail only updated on a later width change.
                syncSidebarRail(width: geo.size.width, isPad: isPadIdiom, animated: false)
            }
            .onChange(of: geo.size.width) { newWidth in
                syncSidebarRail(width: newWidth, isPad: isPadIdiom, animated: true)
            }
        }
        #if canImport(UIKit)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
            // Ignore zero-height / iPad hardware-keyboard shortcut bars that shouldn't hide the dock.
            if let endFrame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect {
                let screenH = UIScreen.main.bounds.height
                let isSoftwareKeyboard = endFrame.height > 60 && endFrame.minY < screenH - 10
                guard isSoftwareKeyboard else { return }
            }
            if !isKeyboardVisible { isKeyboardVisible = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            if isKeyboardVisible { isKeyboardVisible = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
            if isKeyboardVisible { isKeyboardVisible = false }
        }
        #endif
        .onChange(of: container.activePlaybackRequest == nil) { isDismissed in
            // Returning from (or presenting) fullscreen video must never leave a stale keyboard flag hiding the dock.
            if isKeyboardVisible {
                isKeyboardVisible = false
            }
            if isDismissed {
                container.reconcileTabBarVisibilityAfterPlayerDismiss()
            }
        }
        .onAppear {
            visitedTabs.insert(selection.value)
        }
        .onChange(of: container.appMode) { mode in
            // Music replaces the cinema subtree. Its old mounted tabs no longer
            // exist, so returning must only construct the visible tab.
            if mode == .music { visitedTabs = [selection.value] }
        }
        .onChange(of: selection.value) { tab in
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
        .onReceive(container.musicCoordinator.$isPlaying.removeDuplicates()) { playing in
            musicPlaying = playing
        }
        .overlay(alignment: .top) {
            StoreSaveWarning(store: container.store)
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
            withAnimation(reduceMotion ? nil : KinoTheme.Motion.standard) { isSidebarCompactRail = autoRail }
        } else {
            isSidebarCompactRail = autoRail
        }
    }

    private func selectOrPop(_ tab: AppTab) {
        if selection.value == tab {
            KinoHaptics.shared.selection()
            popToRootCounters[tab, default: 0] &+= 1
        } else {
            container.selectTab(tab)
        }
    }

    // MARK: - Persistent Multi-Tab Stage (Zero View Destruction on Switch)

    private func persistentTabStage(contentWidth: CGFloat? = nil) -> some View {
        ZStack {
            ForEach(AppTab.cinemaTabs) { tab in
                if visitedTabs.contains(tab) || selection.value == tab {
                    let isActive = selection.value == tab
                    tabRootView(for: tab, popCounter: popToRootCounters[tab, default: 0])
                        .environment(\.kinoIsTabActive, isActive)
                        .environment(\.kinoOverrideViewportWidth, contentWidth)
                        .opacity(isActive ? 1 : 0)
                        .allowsHitTesting(isActive)
                        .accessibilityHidden(!isActive)
                        .zIndex(isActive ? 1 : 0)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.115), value: isActive)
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
        let hasAccessory = musicPlaying || container.musicResumePromptTrack != nil
        // Reserve room for the 44pt mini player and its inter-item gap only when present.
        let chromeInset: CGFloat = container.isRootTabBarVisible
            ? 58 + dockBottomPadding + 16 + (hasAccessory ? 52 : 0)
            : 0
        return ZStack(alignment: .bottom) {
            persistentTabStage(contentWidth: windowWidth)
                .environment(\.kinoBottomChromeInset, chromeInset)
                .zIndex(0)

            // Anti-bleed 72pt bottom progressive blur + alpha gradient mask feathering scrolling content under the dock.
            BottomProgressiveDockScrim(bottomSafeArea: bottomSafeArea)
                .opacity(showDock ? 1 : 0)
                .animation(.easeOut(duration: 0.16), value: showDock)
                .allowsHitTesting(false)
                .zIndex(10)

            // Keep FloatingGlassDock stably mounted above the tab stage (zIndex 20) instead of tearing it down
            // via conditional `.transition` so landscape fullscreen player dismissal + rotation can never drop it.
            VStack(spacing: 8) {
                if showDock {
                    if let resumeTrack = container.musicResumePromptTrack {
                        MusicResumeToast(
                            track: resumeTrack,
                            onResume: {
                                KinoHaptics.shared.tap()
                                container.resumeMusicAfterVideo()
                            },
                            onDismiss: {
                                container.dismissMusicResumePrompt()
                            }
                        )
                        .transition(reduceMotion ? .opacity : .offset(y: 12).combined(with: .opacity))
                    } else if musicPlaying {
                        MicroVinylCapsuleHost(
                            coordinator: container.musicCoordinator,
                            namespace: dockNamespace,
                            onOpenMusic: {
                                container.enterMusicMode()
                            }
                        )
                        .transition(reduceMotion ? .opacity : .offset(y: 12).combined(with: .opacity))
                    }
                }

                FloatingGlassDock(
                    tabs: container.dockTabs,
                    selectedTab: selection.value,
                    accentPalette: container.accentPalette,
                    namespace: dockNamespace,
                    dockWidth: resolvedDockWidth,
                    isWideIsland: isCenteredIsland,
                    onSelect: { tab in
                        selectOrPop(tab)
                    }
                )
                .frame(maxWidth: isCenteredIsland ? 420 : .infinity)
            }
            .padding(.horizontal, horizontalInset)
            .padding(.bottom, dockBottomPadding)
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .opacity(showDock ? 1 : 0)
            .offset(y: showDock || reduceMotion ? 0 : 24)
            .allowsHitTesting(showDock)
            .accessibilityHidden(!showDock)
            .zIndex(20)
            .animation(KinoMotion.resolve(KinoTheme.Motion.control, reduceMotion: reduceMotion), value: showDock)
            .animation(KinoMotion.resolve(KinoTheme.Motion.glide, reduceMotion: reduceMotion), value: hasAccessory)
            .animation(KinoMotion.resolve(KinoTheme.Motion.control, reduceMotion: reduceMotion), value: container.musicResumePromptTrack?.id)
        }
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

            if isSidebarOrbMode {
                VStack {
                    Spacer()
                    HStack {
                        Button {
                            KinoHaptics.shared.selection()
                            withAnimation(reduceMotion ? nil : KinoTheme.Motion.standard) {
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
                        .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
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
        .animation(reduceMotion ? nil : KinoTheme.Motion.standard, value: sidebarWidth)
    }

    private var iPadSidebar: some View {
        let isTranslucent = glassTheme.isLightGlass
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                if !isSidebarCompactRail {
                    KinoBrandMark(size: 28)
                        .accessibilityHidden(true)
                    Text("Lgerkino")
                        .font(.system(size: 16.5, weight: .semibold))
                        .tracking(0.2)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 5)
                }

                Button {
                    KinoHaptics.shared.selection()
                    withAnimation(reduceMotion ? nil : KinoTheme.Motion.standard) {
                        isSidebarCompactRail.toggle()
                    }
                } label: {
                    Group {
                        if isSidebarCompactRail {
                            KinoBrandMark(size: 28)
                                .overlay(alignment: .bottomTrailing) {
                                    Image(systemName: "chevron.forward.circle.fill")
                                        .font(.system(size: 14, weight: .semibold))
                                        .symbolRenderingMode(.palette)
                                        .foregroundStyle(KinoTheme.Palette.surface, accentPalette.bright)
                                        .offset(x: 5, y: 4)
                                }
                        } else {
                            Image(systemName: "sidebar.leading")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                        }
                    }
                    .frame(width: isSidebarCompactRail ? 52 : 44, height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                .accessibilityLabel(isSidebarCompactRail ? "展开侧边栏" : "折叠侧边栏")

                if !isSidebarCompactRail {
                    Button {
                        KinoHaptics.shared.selection()
                        withAnimation(reduceMotion ? nil : KinoTheme.Motion.standard) {
                            isSidebarOrbMode = true
                        }
                    } label: {
                        Image(systemName: "circle.grid.2x2")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                    .accessibilityLabel("最小化为悬浮球")
                    .transition(.opacity)
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, isSidebarCompactRail ? 10 : 6)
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

            // Clean Theme Toggle (Dark Glass / Translucent Glass / Warm Paper)
            Button {
                withAnimation(reduceMotion ? nil : KinoTheme.Motion.control) {
                    container.toggleGlassTheme()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: container.glassTheme.iconName)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(accentPalette.bright)
                        .frame(width: 44, height: 44)
                    if !isSidebarCompactRail {
                        Text(container.glassTheme.displayName)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.left.arrow.right")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .padding(.trailing, 12)
                    }
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .kinoGlassCard(cornerRadius: 12, tintOpacity: 0.58)
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
            .accessibilityLabel("切换主题")
            .accessibilityValue(container.glassTheme.displayName)
            .padding(.horizontal, 10)
            .padding(.bottom, 16)
        }
        .background {
            Color.clear.kinoLiquidGlass(in: Rectangle())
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
        let isSelected = selection.value == tab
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
            .frame(height: isSidebarCompactRail ? 54 : 44)
            .background {
                if isSelected {
                    Color.clear
                        .kinoLiquidGlass(tint: accentPalette.primary.opacity(0.22), interactive: true,
                                         in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .matchedGeometryEffect(id: "sidebarActive", in: sidebarNamespace)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
        .animation(reduceMotion ? nil : KinoTheme.Motion.glide, value: isSelected)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Crystal-Clear Floating Liquid Glass Dock (iOS 26 Native Liquid Glass + 120Hz iOS 16-18 Fallback)

private struct FloatingGlassDock: View {
    @Environment(\.kinoGlassTheme) private var rawGlassTheme
    @Environment(\.colorScheme) private var dockScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var direction
    @Environment(\.colorSchemeContrast) private var contrast

    let tabs: [AppTab]
    let selectedTab: AppTab
    let accentPalette: KinoAccentPalette
    let namespace: Namespace.ID
    let dockWidth: CGFloat
    var isWideIsland: Bool = false
    let onSelect: (AppTab) -> Void

    /// Finger-tracking index while the user drags across the dock (native iOS 26 liquid lens scrub).
    @GestureState private var scrubIndex: Int?

    private var glassTheme: KinoGlassTheme { rawGlassTheme.resolved(for: dockScheme) }
    /// Unified glide curve respecting Reduce Motion.
    private var glideAnim: Animation? { reduceMotion ? nil : (scrubIndex == nil ? KinoTheme.Motion.glide : KinoTheme.Motion.tap) }
    private var spacing: CGFloat { isWideIsland ? 6 : 2 }

    var body: some View {
        let isDaylight = glassTheme == .daylight
        let selectedIndex = tabs.firstIndex(of: selectedTab) ?? -1
        let highlightedTab = KinoLayoutMetrics.highlightedTab(tabs, selected: selectedTab, preview: scrubIndex)
        let highlighted = highlightedTab.flatMap { tabs.firstIndex(of: $0) } ?? -1
        let isScrubbing = scrubIndex != nil && !reduceMotion

        HStack(spacing: spacing) {
            ForEach(Array(tabs.enumerated()), id: \.element.id) { idx, tab in
                let isOn = tab == highlightedTab
                Button {
                    onSelect(tab)
                } label: {
                    VStack(spacing: 2.5) {
                        Image(systemName: isOn ? tab.selectedSystemImage : tab.systemImage)
                            .font(.system(size: 18, weight: isOn ? .semibold : .medium))
                            .scaleEffect(isOn && !reduceMotion ? (isScrubbing ? 1.08 : 1.04) : 1.0)
                            .frame(height: 22)

                        Text(tab.title)
                            .font(.system(size: 10.5, weight: isOn ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(
                        isOn
                            ? accentPalette.bright
                            : inactiveForeground(isDaylight: isDaylight)
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(idx == selectedIndex ? .isSelected : [])
            }
        }
        .background {
            KinoGlassSelectionRail(count: tabs.count, active: highlighted, spacing: spacing) {
                activePillLens(scrubbing: isScrubbing)
            }
        }
        .animation(glideAnim, value: highlighted)
        .animation(glideAnim, value: isScrubbing)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .simultaneousGesture(scrubGesture)
        .onChange(of: scrubIndex) { index in
            if let index, index != selectedIndex { KinoHaptics.shared.selection() }
        }
        .background { Color.clear.kinoLiquidGlass(in: Capsule()) }
    }

    @ViewBuilder
    private func activePillLens(scrubbing: Bool) -> some View {
        let capsule = Capsule(style: .continuous)
        Color.clear
            .kinoLiquidGlass(tint: accentPalette.primary.opacity(scrubbing ? 0.16 : 0.22), interactive: true, in: capsule)
            .kinoGlassEffectID("dockScrubLens", in: namespace)
            .scaleEffect(x: scrubbing ? 1.06 : 1.0, y: scrubbing ? 1.14 : 1.0)
    }

    private func inactiveForeground(isDaylight: Bool) -> Color {
        let ink = isDaylight ? Color(hex: 0x1F1C19) : Color(hex: 0xF4F0E8)
        return ink.opacity(contrast == .increased ? 1 : 0.78)
    }

    private func slot(at x: CGFloat) -> Int? {
        KinoLayoutMetrics.dockIndex(x: x, width: dockWidth, count: tabs.count,
                                    spacing: spacing, rtl: direction == .rightToLeft)
    }

    // GestureState also clears the highlight when the system interrupts a drag.
    private var scrubGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .local)
            .updating($scrubIndex) { value, index, _ in
                index = KinoLayoutMetrics.acceptsSelectionDrag(value.translation) ? slot(at: value.location.x) : nil
            }
            .onEnded { value in
                guard KinoLayoutMetrics.acceptsSelectionDrag(value.translation),
                      let start = slot(at: value.startLocation.x), let end = slot(at: value.location.x),
                      end != start, tabs[end] != selectedTab else { return }
                onSelect(tabs[end])
            }
    }


}

// MARK: - Bottom 72pt Zero-Offscreen-Blur Static Feather Scrim (120Hz ProMotion)

/// Feathers scrolling text/posters smoothly before they enter the floating dock using a pure
/// multi-stop alpha gradient (zero per-frame `.ultraThinMaterial` + `.mask` offscreen compositing).
private struct BottomProgressiveDockScrim: View {
    @Environment(\.kinoGlassTheme) private var rawGlassTheme
    @Environment(\.colorScheme) private var colorScheme
    let bottomSafeArea: CGFloat

    private var glassTheme: KinoGlassTheme { rawGlassTheme.resolved(for: colorScheme) }

    var body: some View {
        let isDaylight = glassTheme == .daylight
        let canvasTint = isDaylight ? Color(hex: 0xF5F1E8) : Color(hex: 0x0F0E0D)
        let totalHeight = 76 + max(0, bottomSafeArea)

        LinearGradient(
            stops: [
                .init(color: canvasTint.opacity(0.0), location: 0.0),
                .init(color: canvasTint.opacity(isDaylight ? 0.28 : 0.24), location: 0.30),
                .init(color: canvasTint.opacity(isDaylight ? 0.72 : 0.68), location: 0.62),
                .init(color: canvasTint.opacity(isDaylight ? 0.94 : 0.92), location: 0.86),
                .init(color: canvasTint.opacity(isDaylight ? 0.98 : 0.98), location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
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
            Button(action: onTapOpen) {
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
                            .foregroundStyle(isDaylight ? Color(hex: 0x686058) : Color(hex: 0xA8A095))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.98, triggerHaptic: false))
            .accessibilityHint("打开音乐播放器")

            Button {
                onTogglePlayPause()
            } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isDaylight ? Color(hex: 0x1F1C19) : Color(hex: 0xF4F0E8))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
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
        .kinoLiquidGlass(interactive: true, in: capsule)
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

/// Smooth GPU rotation for the 30pt micro-vinyl sleeve that pauses immediately when playback stops or app backgrounds.
private struct MicroSpinningVinylThumb: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    let urlString: String?
    let isPlaying: Bool

    var body: some View {
        let shouldAnimate = isPlaying && scenePhase == .active && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !shouldAnimate)) { context in
            let angle = shouldAnimate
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
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(isDaylight ? Color(hex: 0x686058) : Color(hex: 0xA8A095))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提示")
        }
        .padding(.leading, 16)
        .padding(.trailing, 2)
        .kinoLiquidGlass(interactive: true, in: capsule)
    }
}

private struct StoreSaveWarning: View {
    @ObservedObject var store: LocalStore

    var body: some View {
        if store.saveFailed || store.syncSettingsSaveFailed {
            Button { store.retryPendingWrites() } label: {
                Label("未能保存本机更改，请检查剩余空间并轻点重试", systemImage: "exclamationmark.triangle")
                    .font(.footnote.weight(.medium))
                    .padding(12)
                    .kinoLiquidGlass(interactive: true, in: RoundedRectangle(cornerRadius: 14))
            }
            .padding(.horizontal)
        }
    }
}

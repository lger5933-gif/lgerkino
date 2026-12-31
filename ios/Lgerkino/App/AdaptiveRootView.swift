import SwiftUI
import Combine
#if canImport(UIKit)
import UIKit
#endif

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
                        compactTabs(windowWidth: geo.size.width)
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

    private func compactTabs(windowWidth: CGFloat) -> some View {
        let visible = container.isRootTabBarVisible && !isKeyboardVisible
        // A shortcut or saved startup page may point outside the four configured tabs.
        let tabs = container.dockTabs + (container.dockTabs.contains(selection.value) ? [] : [selection.value])
        return TabView(selection: Binding(get: { selection.value }, set: { selectOrPop($0) })) {
            ForEach(tabs) { tab in
                tabRootView(for: tab, popCounter: popToRootCounters[tab, default: 0])
                    .environment(\.kinoIsTabActive, selection.value == tab)
                    .environment(\.kinoOverrideViewportWidth, windowWidth)
                    .environment(\.kinoBottomChromeInset, 0)
                    .kinoSoftScrollEdge(edges: .bottom)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if visible && selection.value == tab {
                            musicAccessory
                        }
                    }
                    .toolbar(visible ? .visible : .hidden, for: .tabBar)
                    .tabItem { Label(tab.title, systemImage: tab.systemImage) }
                    .tag(tab)
            }
        }
        .tint(accentPalette.primary)
    }

    @ViewBuilder private var musicAccessory: some View {
        if let track = container.musicResumePromptTrack {
            MusicResumeToast(track: track, onResume: {
                KinoHaptics.shared.tap()
                container.resumeMusicAfterVideo()
            }, onDismiss: { container.dismissMusicResumePrompt() })
            .padding(.horizontal, 16)
        } else if musicPlaying {
            MicroVinylCapsuleHost(coordinator: container.musicCoordinator, namespace: dockNamespace,
                                  onOpenMusic: { container.enterMusicMode() })
                .padding(.horizontal, 16)
        }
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
                    RoundedRectangle(cornerRadius: 12).fill(accentPalette.primary.opacity(0.18))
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
        sleeve
            .rotationEffect(.degrees(spinning ? 360 : 0))
            .animation(spinning ? .linear(duration: 12).repeatForever(autoreverses: false) : nil, value: spinning)
            .onAppear { spinning = shouldAnimate }
            .onChange(of: shouldAnimate) { spinning = $0 }
            .onDisappear { spinning = false }
    }

    @State private var spinning = false

    private var sleeve: some View {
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
            .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(isDaylight ? Color(hex: 0x686058) : Color(hex: 0xA8A095))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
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

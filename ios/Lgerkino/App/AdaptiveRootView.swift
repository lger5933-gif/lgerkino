import SwiftUI

/// Dual-device adaptive root navigation architecture:
/// - Persistent lazy-mounted per-tab views eliminate view-tree destruction during window switching.
/// - iPad Landscape / Wide Split View: Translucent floating frosted-glass Sidebar / Slim Rail.
/// - iPhone & iPad Portrait/Compact: Ultra-slim Floating Glass Dock.
struct AdaptiveRootView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.kinoGlassTheme) private var glassTheme

    @State private var isSidebarCompactRail: Bool = false
    @State private var visitedTabs: Set<AppTab> = [.cinema]
    @State private var popToRootCounters: [AppTab: Int] = [:]
    @Namespace private var dockNamespace
    @Namespace private var sidebarNamespace

    var body: some View {
        GeometryReader { geo in
            let useSidebar = KinoLayoutMetrics.shouldUseSidebarShell(
                isRegular: horizontalSizeClass == .regular,
                windowWidth: geo.size.width
            )

            ZStack {
                KinoTheme.Palette.canvas.ignoresSafeArea()

                if useSidebar {
                    iPadGlassSplitShell(windowWidth: geo.size.width)
                } else {
                    compactFloatingDockShell(windowWidth: geo.size.width)
                }
            }
            .onChange(of: geo.size.width) { newWidth in
                if horizontalSizeClass == .regular {
                    let autoRail = newWidth >= 660 && newWidth < 840
                    if autoRail != isSidebarCompactRail {
                        withAnimation(KinoTheme.Motion.standard) {
                            isSidebarCompactRail = autoRail
                        }
                    }
                }
            }
        }
        .onChange(of: container.selectedTab) { tab in
            if !visitedTabs.contains(tab) {
                visitedTabs.insert(tab)
            }
        }
        .background {
            // Hardware keyboard shortcuts for iPad Magic Keyboard
            Group {
                Button("") { selectOrPop(.cinema) }.keyboardShortcut("1", modifiers: .command)
                Button("") { selectOrPop(.live) }.keyboardShortcut("2", modifiers: .command)
                Button("") { selectOrPop(.bilibili) }.keyboardShortcut("3", modifiers: .command)
                Button("") { selectOrPop(.search) }.keyboardShortcut("4", modifiers: .command)
                Button("") { selectOrPop(.library) }.keyboardShortcut("5", modifiers: .command)
                Button("") { selectOrPop(.search) }.keyboardShortcut("f", modifiers: .command)
            }
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .fullScreenCover(item: $container.activePlaybackRequest) { request in
            FullScreenPlayerView(request: request)
                .environmentObject(container)
                .environment(\.kinoGlassTheme, container.glassTheme)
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

    private var persistentTabStage: some View {
        ZStack {
            ForEach(AppTab.allCases) { tab in
                if visitedTabs.contains(tab) || container.selectedTab == tab {
                    let isActive = container.selectedTab == tab
                    tabRootView(for: tab, popCounter: popToRootCounters[tab, default: 0])
                        .opacity(isActive ? 1 : 0)
                        .allowsHitTesting(isActive)
                        .accessibilityHidden(!isActive)
                        .zIndex(isActive ? 1 : 0)
                }
            }
        }
        .animation(.easeOut(duration: 0.12), value: container.selectedTab)
    }

    @ViewBuilder
    private func tabRootView(for tab: AppTab, popCounter: Int) -> some View {
        switch tab {
        case .cinema:
            CinemaView(popToRootTrigger: popCounter)
        case .live:
            LiveView()
        case .bilibili:
            BilibiliView(popToRootTrigger: popCounter)
        case .search:
            SearchView(popToRootTrigger: popCounter)
        case .library:
            LibraryView()
        }
    }

    // MARK: - iPhone & iPad Portrait / Split-View Floating Dock Shell

    private func compactFloatingDockShell(windowWidth: CGFloat) -> some View {
        let isCenteredIsland = windowWidth >= 500
        return ZStack(alignment: .bottom) {
            persistentTabStage

            if container.isRootTabBarVisible {
                FloatingGlassDock(
                    selectedTab: container.selectedTab,
                    namespace: dockNamespace,
                    isWideIsland: isCenteredIsland,
                    onSelect: { tab in
                        selectOrPop(tab)
                    }
                )
                .frame(maxWidth: isCenteredIsland ? 396 : .infinity)
                .padding(.horizontal, isCenteredIsland ? 0 : 18)
                .padding(.bottom, isCenteredIsland ? 10 : 4)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(KinoTheme.Motion.standard, value: container.isRootTabBarVisible)
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }

    // MARK: - iPad Regular Floating Glass Sidebar Shell

    private func iPadGlassSplitShell(windowWidth: CGFloat) -> some View {
        let sidebarWidth: CGFloat = isSidebarCompactRail ? 72 : (windowWidth >= 1140 ? 214 : 196)
        return HStack(spacing: 0) {
            iPadSidebar
                .frame(width: sidebarWidth)
                .zIndex(2)

            persistentTabStage
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .zIndex(1)
        }
    }

    private var iPadSidebar: some View {
        let isTranslucent = glassTheme == .translucent
        return VStack(alignment: isSidebarCompactRail ? .center : .leading, spacing: 0) {
            // Minimal Brand Header + Rail Collapse Toggle
            if isSidebarCompactRail {
                VStack(spacing: 12) {
                    KinoBrandMark(size: 30)
                    Button {
                        KinoHaptics.shared.selection()
                        withAnimation(KinoTheme.Motion.standard) {
                            isSidebarCompactRail = false
                        }
                    } label: {
                        Image(systemName: "sidebar.left")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .frame(width: 30, height: 30)
                            .kinoGlassCard(cornerRadius: 15, tintOpacity: 0.55)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 18)
                .padding(.bottom, 14)
            } else {
                HStack(spacing: 10) {
                    KinoBrandMark(size: 28)
                    Text("Lgerkino")
                        .font(.system(size: 16.5, weight: .semibold))
                        .tracking(0.2)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Spacer(minLength: 4)

                    Button {
                        KinoHaptics.shared.selection()
                        withAnimation(KinoTheme.Motion.standard) {
                            isSidebarCompactRail = true
                        }
                    } label: {
                        Image(systemName: "sidebar.leading")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .frame(width: 28, height: 28)
                            .kinoGlassCard(cornerRadius: 14, tintOpacity: 0.55)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("折叠侧边栏")
                }
                .padding(.horizontal, 14)
                .padding(.top, 18)
                .padding(.bottom, 14)
            }

            Rectangle()
                .fill(isTranslucent ? Color.white.opacity(0.14) : KinoTheme.Palette.hairline)
                .frame(height: 0.5)
                .padding(.horizontal, isSidebarCompactRail ? 12 : 14)
                .padding(.bottom, 12)

            // Navigation items
            ScrollView(showsIndicators: false) {
                VStack(spacing: 5) {
                    ForEach(AppTab.allCases) { tab in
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
                Group {
                    if isSidebarCompactRail {
                        Image(systemName: container.glassTheme.iconName)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                            .frame(width: 38, height: 36)
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: container.glassTheme.iconName)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(KinoTheme.Palette.amberBright)
                            Text(container.glassTheme.displayName)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                            Spacer()
                            Image(systemName: "arrow.left.arrow.right")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(KinoTheme.Palette.textTertiary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                    }
                }
                .kinoGlassCard(cornerRadius: 12, tintOpacity: 0.58)
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
            .padding(.horizontal, isSidebarCompactRail ? 12 : 10)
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
        let isTranslucent = glassTheme == .translucent
        return Button {
            selectOrPop(tab)
        } label: {
            Group {
                if isSidebarCompactRail {
                    VStack(spacing: 3.5) {
                        Image(systemName: isSelected ? tab.selectedSystemImage : tab.systemImage)
                            .font(.system(size: 16.5, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                        Text(tab.title)
                            .font(.system(size: 9.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textTertiary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                } else {
                    HStack(spacing: 11) {
                        Image(systemName: isSelected ? tab.selectedSystemImage : tab.systemImage)
                            .font(.system(size: 15.5, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                            .frame(width: 22)

                        Text(tab.title)
                            .font(.system(size: 14, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? KinoTheme.Palette.textPrimary : KinoTheme.Palette.textSecondary)
                            .lineLimit(1)

                        Spacer(minLength: 4)
                    }
                    .padding(.vertical, 10)
                    .padding(.horizontal, 12)
                }
            }
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            isTranslucent
                                ? Color.white.opacity(0.14)
                                : KinoTheme.Palette.amberGlow.opacity(0.82)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(
                                    LinearGradient(
                                        colors: [
                                            KinoTheme.Palette.amberBright.opacity(isTranslucent ? 0.62 : 0.48),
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

// MARK: - Silky Floating Frosted Glass Dock

private struct FloatingGlassDock: View {
    @Environment(\.kinoGlassTheme) private var glassTheme

    let selectedTab: AppTab
    let namespace: Namespace.ID
    var isWideIsland: Bool = false
    let onSelect: (AppTab) -> Void

    var body: some View {
        let isTranslucent = glassTheme == .translucent
        HStack(spacing: isWideIsland ? 6 : 2) {
            ForEach(AppTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    onSelect(tab)
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: isSelected ? tab.selectedSystemImage : tab.systemImage)
                            .font(.system(size: 16.5, weight: isSelected ? .semibold : .regular))
                            .scaleEffect(isSelected ? 1.10 : 1.0)
                            .animation(KinoTheme.Motion.bouncy, value: isSelected)
                            .frame(height: 19)

                        Text(tab.title)
                            .font(.system(size: 9.5, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary.opacity(0.86))
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .overlay(alignment: .bottom) {
                        if isSelected {
                            Capsule(style: .continuous)
                                .fill(KinoTheme.Palette.amberBright)
                                .frame(width: 14, height: 2.2)
                                .padding(.bottom, 2)
                                .matchedGeometryEffect(id: "dockDot", in: namespace)
                        }
                    }
                    .background {
                        if isSelected {
                            Capsule(style: .continuous)
                                .fill(
                                    isTranslucent
                                        ? Color.white.opacity(0.16)
                                        : KinoTheme.Palette.amber.opacity(0.14)
                                )
                                .overlay {
                                    Capsule(style: .continuous)
                                        .strokeBorder(
                                            KinoTheme.Palette.amberBright.opacity(isTranslucent ? 0.50 : 0.34),
                                            lineWidth: 0.6
                                        )
                                }
                                .padding(.horizontal, 4)
                                .padding(.vertical, 3)
                                .matchedGeometryEffect(id: "dockPill", in: namespace)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background {
            ZStack {
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                Capsule(style: .continuous)
                    .fill(
                        isTranslucent
                            ? Color.white.opacity(0.10)
                            : Color(hex: 0x090C12).opacity(0.56)
                    )
                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isTranslucent ? 0.18 : 0.09),
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                Capsule(style: .continuous)
                    .strokeBorder(KinoTheme.Palette.glassRim(for: glassTheme), lineWidth: isTranslucent ? 0.8 : 0.65)
            }
            .shadow(color: Color.black.opacity(isTranslucent ? 0.30 : 0.55), radius: 20, x: 0, y: 10)
        }
    }
}

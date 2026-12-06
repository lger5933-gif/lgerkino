import SwiftUI

/// Dual-device adaptive root navigation architecture:
/// - iPhone & iPad Portrait/Split View: Ultra-slim Floating Obsidian Glass Dock (auto-hides on pushed detail pages; centered VisionOS island on iPad portrait).
/// - iPad Landscape / Wide Split View: Refined collapsible Obsidian Sidebar / Slim Rail with `⌘1~⌘5` shortcuts.
struct AdaptiveRootView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var isSidebarCompactRail: Bool = false
    @Namespace private var dockNamespace
    @Namespace private var sidebarNamespace

    var body: some View {
        GeometryReader { geo in
            let useSidebar = KinoLayoutMetrics.shouldUseSidebarShell(
                isRegular: horizontalSizeClass == .regular,
                windowWidth: geo.size.width
            )

            Group {
                if useSidebar {
                    iPadSplitShell(windowWidth: geo.size.width)
                } else {
                    compactFloatingDockShell(windowWidth: geo.size.width)
                }
            }
            .onChange(of: geo.size.width) { newWidth in
                if horizontalSizeClass == .regular {
                    let target: NavigationSplitViewVisibility = newWidth >= 900 ? .all : .automatic
                    if columnVisibility != target {
                        columnVisibility = target
                    }
                    // Automatically use slim icon rail in tighter iPad split-view widths (660..<860)
                    let autoRail = newWidth >= 660 && newWidth < 840
                    if autoRail != isSidebarCompactRail {
                        withAnimation(KinoTheme.Motion.standard) {
                            isSidebarCompactRail = autoRail
                        }
                    }
                }
            }
        }
        .background(ObsidianBackdrop())
        .background {
            // Hardware keyboard shortcuts for iPad Magic Keyboard (⌘1~⌘5 tabs, ⌘F global search)
            Group {
                Button("") { container.selectTab(.cinema) }.keyboardShortcut("1", modifiers: .command)
                Button("") { container.selectTab(.live) }.keyboardShortcut("2", modifiers: .command)
                Button("") { container.selectTab(.bilibili) }.keyboardShortcut("3", modifiers: .command)
                Button("") { container.selectTab(.search) }.keyboardShortcut("4", modifiers: .command)
                Button("") { container.selectTab(.library) }.keyboardShortcut("5", modifiers: .command)
                Button("") { container.selectTab(.search) }.keyboardShortcut("f", modifiers: .command)
            }
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .fullScreenCover(item: $container.activePlaybackRequest) { request in
            FullScreenPlayerView(request: request)
                .environmentObject(container)
        }
    }

    // MARK: - iPhone & iPad Portrait / Split-View Floating Dock Shell

    private func compactFloatingDockShell(windowWidth: CGFloat) -> some View {
        let isCenteredIsland = windowWidth >= 500
        return ZStack(alignment: .bottom) {
            NavigationStack {
                destinationView(for: container.selectedTab)
            }
            .id(container.selectedTab)
            .transition(.opacity.animation(KinoTheme.Motion.cinemaFade))

            if container.isRootTabBarVisible {
                FloatingObsidianDock(
                    selectedTab: container.selectedTab,
                    namespace: dockNamespace,
                    isWideIsland: isCenteredIsland,
                    onSelect: { tab in
                        withAnimation(KinoTheme.Motion.pillGlide) {
                            container.selectTab(tab)
                        }
                    }
                )
                .frame(maxWidth: isCenteredIsland ? 396 : .infinity)
                .padding(.horizontal, isCenteredIsland ? 0 : 18)
                .padding(.bottom, isCenteredIsland ? 10 : 2)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(KinoTheme.Motion.standard, value: container.isRootTabBarVisible)
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }

    // MARK: - iPad Regular SplitView Shell (Collapsible Slim Rail + Refined Sidebar)

    private func iPadSplitShell(windowWidth: CGFloat) -> some View {
        let sidebarWidth: CGFloat = isSidebarCompactRail ? 76 : (windowWidth >= 1140 ? 228 : 208)
        return NavigationSplitView(columnVisibility: $columnVisibility) {
            iPadSidebar
                .navigationSplitViewColumnWidth(
                    min: isSidebarCompactRail ? 72 : 196,
                    ideal: sidebarWidth,
                    max: isSidebarCompactRail ? 82 : 248
                )
                .toolbar(.hidden, for: .navigationBar)
        } detail: {
            NavigationStack {
                destinationView(for: container.selectedTab)
            }
            .id(container.selectedTab)
            .background(ObsidianBackdrop())
        }
        .navigationSplitViewStyle(.balanced)
    }

    private var iPadSidebar: some View {
        ZStack {
            KinoTheme.Palette.canvasRecessed
                .ignoresSafeArea()

            RadialGradient(
                colors: [KinoTheme.Palette.amber.opacity(0.07), Color.clear],
                center: .topLeading,
                startRadius: 6,
                endRadius: 210
            )
            .ignoresSafeArea()

            VStack(alignment: isSidebarCompactRail ? .center : .leading, spacing: 0) {
                // Brand header + Rail toggle
                if isSidebarCompactRail {
                    VStack(spacing: 12) {
                        KinoBrandMark(size: 32)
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
                                .background(KinoTheme.Palette.surfaceElevated.opacity(0.7), in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 18)
                    .padding(.bottom, 14)
                } else {
                    HStack(spacing: 10) {
                        KinoBrandMark(size: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Lgerkino")
                                .font(.system(size: 16.5, weight: .semibold))
                                .tracking(0.2)
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                            Text("IPADOS CINEMA")
                                .font(.system(size: 9.5, weight: .semibold))
                                .tracking(1.0)
                                .foregroundStyle(KinoTheme.Palette.amber.opacity(0.85))
                        }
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
                                .background(KinoTheme.Palette.surfaceElevated.opacity(0.7), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("折叠为精简导航轨")
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 18)
                    .padding(.bottom, 14)
                }

                Rectangle()
                    .fill(KinoTheme.Palette.hairline)
                    .frame(height: 0.5)
                    .padding(.horizontal, isSidebarCompactRail ? 12 : 14)
                    .padding(.bottom, 10)

                // Navigation items
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 4) {
                        ForEach(Array(AppTab.allCases.enumerated()), id: \.element.id) { idx, tab in
                            iPadSidebarRow(tab: tab, shortcutIndex: idx + 1)
                        }
                    }
                    .padding(.horizontal, isSidebarCompactRail ? 10 : 10)
                }

                Spacer(minLength: 10)

                // Ultra-clean bottom status indicator
                if isSidebarCompactRail {
                    VStack(spacing: 6) {
                        Circle()
                            .fill(container.activeSite != nil ? KinoTheme.Palette.onlineGreen : KinoTheme.Palette.amber)
                            .frame(width: 6, height: 6)
                        Text("\(container.telemetry.maxRefreshRate)Hz")
                            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(KinoTheme.Palette.textTertiary)
                    }
                    .padding(.vertical, 10)
                    .padding(.horizontal, 8)
                    .kinoGlassCard(cornerRadius: 12, tintOpacity: 0.65)
                    .padding(.bottom, 14)
                } else {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(container.activeSite != nil ? KinoTheme.Palette.onlineGreen : KinoTheme.Palette.amber)
                            .frame(width: 6, height: 6)
                            .shadow(color: (container.activeSite != nil ? KinoTheme.Palette.onlineGreen : KinoTheme.Palette.amber).opacity(0.8), radius: 3)
                        Text(container.activeSite?.name ?? "未选点播站")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(container.telemetry.maxRefreshRate)Hz")
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(KinoTheme.Palette.amber.opacity(0.9))
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .kinoGlassCard(cornerRadius: 12, tintOpacity: 0.68)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 14)
                }
            }
        }
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(KinoTheme.Palette.hairline)
                .frame(width: 0.5)
                .ignoresSafeArea()
        }
    }

    private func iPadSidebarRow(tab: AppTab, shortcutIndex: Int) -> some View {
        let isSelected = container.selectedTab == tab
        return Button {
            withAnimation(KinoTheme.Motion.pillGlide) {
                container.selectTab(tab)
            }
        } label: {
            Group {
                if isSidebarCompactRail {
                    VStack(spacing: 3) {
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
                    HStack(spacing: 10) {
                        Capsule(style: .continuous)
                            .fill(isSelected ? KinoTheme.Palette.amberBright : Color.clear)
                            .frame(width: 2.5, height: 16)
                            .shadow(color: isSelected ? KinoTheme.Palette.amber.opacity(0.8) : .clear, radius: 4)

                        Image(systemName: isSelected ? tab.selectedSystemImage : tab.systemImage)
                            .font(.system(size: 15, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                            .frame(width: 20)

                        Text(tab.title)
                            .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? KinoTheme.Palette.textPrimary : KinoTheme.Palette.textSecondary)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        Text("⌘\(shortcutIndex)")
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(isSelected ? KinoTheme.Palette.amber.opacity(0.8) : KinoTheme.Palette.textTertiary.opacity(0.6))
                    }
                    .padding(.vertical, 9)
                    .padding(.horizontal, 9)
                }
            }
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(KinoTheme.Palette.amberGlow.opacity(0.65))
                        .overlay {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(KinoTheme.Palette.amberStroke.opacity(0.7), lineWidth: 0.6)
                        }
                        .matchedGeometryEffect(id: "sidebarActive", in: sidebarNamespace)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Destination Routing

    @ViewBuilder
    private func destinationView(for tab: AppTab) -> some View {
        switch tab {
        case .cinema:
            CinemaView()
        case .live:
            LiveView()
        case .bilibili:
            BilibiliView()
        case .search:
            SearchView()
        case .library:
            LibraryView()
        }
    }
}

// MARK: - Ultra-Slim Floating Obsidian Razor Glass Dock

private struct FloatingObsidianDock: View {
    let selectedTab: AppTab
    let namespace: Namespace.ID
    var isWideIsland: Bool = false
    let onSelect: (AppTab) -> Void

    var body: some View {
        HStack(spacing: isWideIsland ? 6 : 2) {
            ForEach(AppTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    onSelect(tab)
                } label: {
                    VStack(spacing: 2.5) {
                        ZStack {
                            if isSelected {
                                Circle()
                                    .fill(KinoTheme.Palette.amber.opacity(0.18))
                                    .frame(width: 28, height: 22)
                                    .blur(radius: 6)
                                    .matchedGeometryEffect(id: "dockHalo", in: namespace)
                            }
                            Image(systemName: isSelected ? tab.selectedSystemImage : tab.systemImage)
                                .font(.system(size: 16, weight: isSelected ? .semibold : .regular))
                                .scaleEffect(isSelected ? 1.05 : 1.0)
                        }
                        .frame(height: 19)

                        Text(tab.title)
                            .font(.system(size: 9.5, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)

                        // Delicate luminous warm amber ember indicator bar
                        Capsule(style: .continuous)
                            .fill(isSelected ? KinoTheme.Palette.amberBright : Color.clear)
                            .frame(width: isSelected ? 14 : 4, height: 2)
                            .shadow(color: isSelected ? KinoTheme.Palette.amber.opacity(0.95) : .clear, radius: 4)
                            .matchedGeometryEffect(id: isSelected ? "dockEmber" : "dockOff-\(tab.rawValue)", in: namespace, isSource: isSelected)
                    }
                    .foregroundStyle(isSelected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary.opacity(0.85))
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .background {
            ZStack {
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                Capsule(style: .continuous)
                    .fill(KinoTheme.Palette.canvas.opacity(0.78))
                Capsule(style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.16),
                                Color.white.opacity(0.05),
                                KinoTheme.Palette.amber.opacity(0.10)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.6
                    )
            }
            .shadow(color: Color.black.opacity(0.55), radius: 18, x: 0, y: 8)
        }
    }
}

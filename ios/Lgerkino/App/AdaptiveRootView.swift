import SwiftUI

/// Dual-device root navigation architecture:
/// - iPhone / Compact width: Floating Obsidian Frosted Glass Dock with gliding Warm Amber pill.
/// - iPad / Regular width: Native `NavigationSplitView` with custom Obsidian Glass Sidebar.
struct AdaptiveRootView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var columnVisibility: NavigationSplitViewVisibility = .all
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
                    iPhoneFloatingDockShell
                }
            }
            .onChange(of: geo.size.width) { newWidth in
                if horizontalSizeClass == .regular {
                    let target: NavigationSplitViewVisibility = newWidth >= 940 ? .all : .automatic
                    if columnVisibility != target {
                        columnVisibility = target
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

    // MARK: - iPhone Compact Shell

    private var iPhoneFloatingDockShell: some View {
        ZStack(alignment: .bottom) {
            NavigationStack {
                destinationView(for: container.selectedTab)
            }
            .id(container.selectedTab)
            .transition(.opacity.animation(KinoTheme.Motion.cinemaFade))

            FloatingObsidianDock(
                selectedTab: container.selectedTab,
                namespace: dockNamespace,
                onSelect: { tab in
                    withAnimation(KinoTheme.Motion.pillGlide) {
                        container.selectTab(tab)
                    }
                }
            )
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }

    // MARK: - iPad Regular SplitView Shell

    private func iPadSplitShell(windowWidth: CGFloat) -> some View {
        let idealSidebar: CGFloat = windowWidth >= 1100 ? 272 : 244
        return NavigationSplitView(columnVisibility: $columnVisibility) {
            iPadSidebar
                .navigationSplitViewColumnWidth(min: 224, ideal: idealSidebar, max: 296)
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

            // Subtle warm amber top-left radiance
            RadialGradient(
                colors: [KinoTheme.Palette.amber.opacity(0.08), Color.clear],
                center: .topLeading,
                startRadius: 8,
                endRadius: 240
            )
            .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 0) {
                // Brand header
                HStack(spacing: 12) {
                    KinoBrandMark(size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Lgerkino")
                            .font(.system(size: 18, weight: .semibold))
                            .tracking(0.3)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        Text("CINEMA · \(container.telemetry.deviceCategory.uppercased())")
                            .font(KinoTheme.Typography.micro)
                            .tracking(1.1)
                            .foregroundStyle(KinoTheme.Palette.amber.opacity(0.88))
                    }
                    Spacer()

                    Button {
                        KinoHaptics.shared.selection()
                        withAnimation(KinoTheme.Motion.pillGlide) {
                            container.selectTab(.search)
                        }
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(
                                container.selectedTab == .search
                                    ? KinoTheme.Palette.amberBright
                                    : KinoTheme.Palette.textSecondary
                            )
                            .frame(width: 30, height: 30)
                            .background(KinoTheme.Palette.surfaceElevated.opacity(0.85), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 18)
                .padding(.top, 22)
                .padding(.bottom, 20)

                Rectangle()
                    .fill(KinoTheme.Palette.hairline)
                    .frame(height: 0.5)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)

                // Navigation items
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 6) {
                        ForEach(AppTab.allCases) { tab in
                            iPadSidebarRow(tab: tab)
                        }
                    }
                    .padding(.horizontal, 12)
                }

                Spacer(minLength: 12)

                // Bottom industrial telemetry pill
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        KinoTelemetryBadge(
                            "\(container.telemetry.maxRefreshRate)Hz",
                            tone: container.telemetry.maxRefreshRate >= 120 ? .amber : .neutral,
                            showDot: true
                        )
                        Spacer()
                        KinoTelemetryBadge("v\(container.telemetry.appVersion)", tone: .online)
                    }
                    Text("全能聚合影院 · V1 正式版")
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(container.activeSite?.name ?? "未选点播站")
                            .font(KinoTheme.Typography.micro)
                            .foregroundStyle(KinoTheme.Palette.textTertiary)
                            .lineLimit(1)
                        Spacer()
                        if container.bilibiliClient.isAuthenticated {
                            Text("B站已登录")
                                .font(KinoTheme.Typography.micro)
                                .foregroundStyle(KinoTheme.Palette.onlineGreen)
                        }
                    }
                }
                .padding(14)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)
                .padding(.horizontal, 12)
                .padding(.bottom, 16)
            }
        }
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(KinoTheme.Palette.hairline)
                .frame(width: 0.5)
                .ignoresSafeArea()
        }
    }

    private func iPadSidebarRow(tab: AppTab) -> some View {
        let isSelected = container.selectedTab == tab
        return Button {
            withAnimation(KinoTheme.Motion.pillGlide) {
                container.selectTab(tab)
            }
        } label: {
            HStack(spacing: 12) {
                // Active left amber hairline indicator
                Capsule(style: .continuous)
                    .fill(isSelected ? KinoTheme.Palette.amber : Color.clear)
                    .frame(width: 3, height: 20)
                    .shadow(color: isSelected ? KinoTheme.Palette.amber.opacity(0.65) : .clear, radius: 5)

                Image(systemName: isSelected ? tab.selectedSystemImage : tab.systemImage)
                    .font(.system(size: 16, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                    .frame(width: 22)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(tab.title)
                        .font(.system(size: 14.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? KinoTheme.Palette.textPrimary : KinoTheme.Palette.textSecondary)
                    Text(tab.subtitle)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 10)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: KinoTheme.Radius.medium, style: .continuous)
                        .fill(KinoTheme.Palette.amberGlow.opacity(0.75))
                        .overlay {
                            RoundedRectangle(cornerRadius: KinoTheme.Radius.medium, style: .continuous)
                                .strokeBorder(KinoTheme.Palette.amberStroke, lineWidth: 0.7)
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

// MARK: - iPhone Custom Floating Obsidian Glass Dock

private struct FloatingObsidianDock: View {
    let selectedTab: AppTab
    let namespace: Namespace.ID
    let onSelect: (AppTab) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(AppTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    onSelect(tab)
                } label: {
                    VStack(spacing: 3.5) {
                        Image(systemName: isSelected ? tab.selectedSystemImage : tab.systemImage)
                            .font(.system(size: 17.5, weight: isSelected ? .semibold : .regular))
                            .scaleEffect(isSelected ? 1.04 : 1.0)
                        Text(tab.title)
                            .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background {
                        if isSelected {
                            Capsule(style: .continuous)
                                .fill(KinoTheme.Palette.amberGlow)
                                .overlay {
                                    Capsule(style: .continuous)
                                        .strokeBorder(KinoTheme.Palette.amberStroke, lineWidth: 0.7)
                                }
                                .matchedGeometryEffect(id: "floatingDockActive", in: namespace)
                        }
                    }
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .background {
            ZStack {
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                Capsule(style: .continuous)
                    .fill(KinoTheme.Palette.surface.opacity(0.76))
                Capsule(style: .continuous)
                    .strokeBorder(KinoTheme.Palette.glassRimGradient, lineWidth: 0.75)
            }
            .shadow(color: Color.black.opacity(0.62), radius: 22, x: 0, y: 10)
            .shadow(color: KinoTheme.Palette.amber.opacity(0.06), radius: 14, x: 0, y: 0)
        }
    }
}

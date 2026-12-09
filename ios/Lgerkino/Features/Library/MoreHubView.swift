import SwiftUI

/// More & Settings Hub (更多) — Houses Cinema/Bilibili quick portals, Cloud/Sync Config,
/// 6-theme Accent Palette & Glass Theme switcher, 5-slot Dock Customizer, and playback/storage preferences.
struct MoreHubView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.kinoAccentPalette) private var accentPalette

    var popToRootTrigger: Int = 0

    private enum Route: Hashable {
        case cinema
        case bilibili
        case vodDetail(VodDetailRoute)
        case biliDetail(BiliDetailTarget)
        case offlineDownloads
        case cloudFiles
    }

    @State private var navPath: [Route] = []
    @State private var viewportWidth: CGFloat = 393
    @State private var cacheSizeLabel: String = KinoImageCache.shared.formattedDiskCacheSize()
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

    var body: some View {
        NavigationStack(path: $navPath) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: KinoTheme.Spacing.lg) {
                    header
                    hubPortalsGrid
                    quickLibraryCards
                    appearanceSection
                    startupPageSection
                    dockCustomizerSection
                    managementCard
                    playbackPreferencesCard
                    storageCard
                }
                .frame(maxWidth: 1080, alignment: .leading)
                .padding(.horizontal, KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular))
                .padding(.top, 10)
                .padding(.bottom, horizontalSizeClass == .regular ? 36 : KinoTheme.Spacing.floatingDockClearance + 14)
                .frame(maxWidth: .infinity)
            }
            .readViewportWidth($viewportWidth)
            .background(ObsidianBackdrop(accentIntensity: 0.85))
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .cinema:
                    CinemaView(isEmbedded: true) { payload in
                        navPath.append(.vodDetail(payload))
                    }
                case .bilibili:
                    BilibiliView(isEmbedded: true) { target in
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
                }
            }
            .onChange(of: popToRootTrigger) { _ in
                if !navPath.isEmpty {
                    navPath.removeAll()
                }
            }
            .onAppear {
                cacheSizeLabel = KinoImageCache.shared.formattedDiskCacheSize()
                cacheCleaned = false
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
        HStack(spacing: 10) {
            Text("更多")
                .font(KinoTheme.Typography.pageTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)

            Spacer()

            Text("v\(container.telemetry.appVersion) (\(container.telemetry.buildNumber))")
                .font(KinoTheme.Typography.telemetry)
                .foregroundStyle(KinoTheme.Palette.textTertiary)
        }
    }

    // MARK: - Quick Portals (Cinema, Bilibili, Cloud/Config, Sync)

    private var hubPortalsGrid: some View {
        let cols = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        return LazyVGrid(columns: cols, spacing: 12) {
            portalCard(
                icon: "film.stack.fill",
                title: "片源货架",
                subtitle: "TVBox · CatVod · T4",
                tint: accentPalette.primary
            ) {
                navPath.append(.cinema)
            }

            portalCard(
                icon: "play.tv.fill",
                title: "Bilibili 专区",
                subtitle: "4K · 弹幕 · 番剧",
                tint: Color(hex: 0xFB7299)
            ) {
                navPath.append(.bilibili)
            }

            portalCard(
                icon: "folder.badge.person.crop",
                title: "网盘文件",
                subtitle: "Alist · WebDAV 直览",
                tint: Color(hex: 0x38BDF8)
            ) {
                navPath.append(.cloudFiles)
            }

            portalCard(
                icon: "arrow.down.circle.fill",
                title: "离线缓存",
                subtitle: "\(OfflineDownloadManager.shared.records.count) 个任务 · 导出",
                tint: Color(hex: 0xA78BFA)
            ) {
                navPath.append(.offlineDownloads)
            }

            portalCard(
                icon: "externaldrive.connected.to.line.below.fill",
                title: "配置与网盘",
                subtitle: "挂载网盘 · 猫源设置",
                tint: Color(hex: 0x3B82F6)
            ) {
                configCenterTab = .cloudDrives
                showingConfigCenter = true
            }

            portalCard(
                icon: "arrow.triangle.2.circlepath.circle.fill",
                title: "双端同步",
                subtitle: "LAN · Gist · WebDAV",
                tint: Color(hex: 0x10B981)
            ) {
                showingSyncCenter = true
            }
        }
    }

    private func portalCard(
        icon: String,
        title: String,
        subtitle: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            KinoHaptics.shared.tap()
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 38, height: 38)
                    .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(13)
            .kinoLiquidGlass(interactive: true, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
    }

    // MARK: - History & Favorites

    private var quickLibraryCards: some View {
        HStack(spacing: 12) {
            Button {
                KinoHaptics.shared.tap()
                showingHistorySheet = true
            } label: {
                statEntryCard(
                    icon: "clock.arrow.circlepath",
                    title: "观影历史",
                    value: "\(container.store.history.count)"
                )
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))

            Button {
                KinoHaptics.shared.tap()
                showingFavoritesSheet = true
            } label: {
                statEntryCard(
                    icon: "star.fill",
                    title: "收藏片单",
                    value: "\(container.store.favorites.count)"
                )
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
        }
    }

    private func statEntryCard(icon: String, title: String, value: String) -> some View {
        KinoAmbientGlowCard(accent: accentPalette.primary) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accentPalette.bright)
                        .frame(width: 32, height: 32)
                        .background(accentPalette.glow.opacity(0.9), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(value)
                        .font(.system(size: 23, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Text(title)
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Appearance (Glass Mode + 6 Accent Palettes)

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("外观与主题色")
                .font(KinoTheme.Typography.sectionTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)

            HStack(spacing: 10) {
                ForEach(KinoGlassTheme.allCases) { theme in
                    let isSelected = container.glassTheme == theme
                    Button {
                        KinoHaptics.shared.selection()
                        withAnimation(.easeInOut(duration: 0.3)) {
                            container.glassTheme = theme
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: theme.iconName)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(isSelected ? accentPalette.bright : KinoTheme.Palette.textSecondary)
                            Text(theme.displayName)
                                .font(.system(size: 14, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? accentPalette.bright : KinoTheme.Palette.textPrimary)
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(accentPalette.primary)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity)
                        .kinoGlassCard(
                            cornerRadius: KinoTheme.Radius.medium,
                            tintOpacity: isSelected ? 0.78 : 0.58,
                            highlighted: isSelected
                        )
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(KinoAccentPalette.allCases) { palette in
                        let isSelected = container.accentPalette == palette
                        Button {
                            KinoHaptics.shared.selection()
                            withAnimation(KinoTheme.Motion.snappy) {
                                container.accentPalette = palette
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(
                                        LinearGradient(
                                            colors: [palette.bright, palette.primary, palette.deep],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: 18, height: 18)
                                    .overlay {
                                        if isSelected {
                                            Circle().strokeBorder(.white, lineWidth: 1.5)
                                        }
                                    }

                                Text(palette.displayName)
                                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? palette.bright : KinoTheme.Palette.textPrimary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .kinoLiquidGlass(
                                tint: isSelected ? palette.primary : nil,
                                interactive: true,
                                in: Capsule(style: .continuous)
                            )
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                    }
                }
            }
        }
    }

    // MARK: - Startup Page Selector

    private var startupPageSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("启动页面")
                    .font(KinoTheme.Typography.sectionTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Spacer()
                Text("默认进入：\(container.startupTab.title)")
                    .font(KinoTheme.Typography.metaMedium)
                    .foregroundStyle(accentPalette.bright)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(AppTab.startupTabOptions) { tab in
                        let isSelected = container.startupTab == tab
                        Button {
                            withAnimation(KinoTheme.Motion.snappy) {
                                container.setStartupTab(tab)
                            }
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: isSelected ? tab.selectedSystemImage : tab.systemImage)
                                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? accentPalette.bright : KinoTheme.Palette.textSecondary)

                                Text(tab.title)
                                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? accentPalette.bright : KinoTheme.Palette.textPrimary)
                            }
                            .padding(.horizontal, 13)
                            .padding(.vertical, 9)
                            .kinoLiquidGlass(
                                tint: isSelected ? accentPalette.primary : nil,
                                interactive: true,
                                in: Capsule(style: .continuous)
                            )
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                    }
                }
            }
        }
    }

    // MARK: - 5-Slot Bottom Dock Customizer

    private var dockCustomizerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("底栏导航自定义")
                    .font(KinoTheme.Typography.sectionTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Spacer()
                Button("恢复默认") {
                    container.resetDockTabs()
                }
                .font(KinoTheme.Typography.metaMedium)
                .foregroundStyle(accentPalette.bright)
            }

            HStack(spacing: 8) {
                ForEach(Array(container.dockTabs.enumerated()), id: \.offset) { index, tab in
                    Menu {
                        ForEach(AppTab.allCases) { candidate in
                            Button {
                                container.replaceDockSlot(at: index, with: candidate)
                            } label: {
                                Label(candidate.title, systemImage: candidate.systemImage)
                            }
                        }
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: tab.selectedSystemImage)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(accentPalette.bright)
                            Text(tab.title)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                                .lineLimit(1)
                            Text("槽位 \(index + 1)")
                                .font(.system(size: 9))
                                .foregroundStyle(KinoTheme.Palette.textTertiary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .kinoGlassCard(cornerRadius: 12, tintOpacity: 0.60)
                    }
                }
            }
        }
    }

    // MARK: - Sources & Configuration

    private var managementCard: some View {
        let siteCount = container.store.mergedSites(includeHidden: false).count
        let mountedCount = container.store.cloudDriveConfig.totalMountedCount
        let pluginCount = container.store.enabledAngelLivePlugins.count
        let liveCount = container.store.liveSources.filter(\.enabled).count

        return VStack(alignment: .leading, spacing: 12) {
            Text("配置与片源")
                .font(KinoTheme.Typography.sectionTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)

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
            }
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.72)
        }
    }

    // MARK: - Playback Preferences

    private var playbackPreferencesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("播放偏好")
                .font(KinoTheme.Typography.sectionTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    settingsIcon("hare")
                    Text("长按倍速")
                        .font(KinoTheme.Typography.body)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Spacer()
                    Picker("长按倍速", selection: $container.preferredHoldSpeed) {
                        ForEach(holdSpeedOptions, id: \.self) { speed in
                            Text(String(format: "%.1fx", speed)).tag(speed)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(accentPalette.bright)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                rowDivider

                toggleRow(icon: "pip.enter", title: "退后台自动画中画", isOn: $container.autoEnterPiP)
                rowDivider
                toggleRow(icon: "forward.end.fill", title: "自动连播下一集", isOn: $container.autoPlayNextEpisode)
                rowDivider
                toggleRow(icon: "speedometer", title: "跨集记忆播放倍速", isOn: $container.rememberSpeedAcrossEpisodes)
                rowDivider
                toggleRow(icon: "waveform.path.ecg", title: "120Hz ProMotion 高刷适配", isOn: $container.proMotion120HzEnabled)
                rowDivider
                toggleRow(icon: "sparkles.tv", title: "智能补帧 60fps", isOn: $container.smartFrameInterpolation60FPS)
                rowDivider
                toggleRow(icon: "wand.and.stars", title: "原生画质增强 (超分/锐化)", isOn: $container.nativeQualityEnhancement)
                rowDivider
                HStack(spacing: 12) {
                    settingsIcon("sun.max.fill")
                    Text("SDR 转 HLG HDR")
                        .font(KinoTheme.Typography.body)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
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
                    .tint(accentPalette.bright)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                rowDivider
                toggleRow(icon: "iphone.radiowaves.left.and.right", title: "触感反馈", isOn: $container.hapticsEnabled)
                rowDivider
                settingsButtonRow(icon: "captions.bubble", title: "弹幕渲染参数", value: nil) {
                    showingDanmuConfig = true
                }
            }
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.72)
        }
    }

    // MARK: - Storage & Cache

    private var storageCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("存储与缓存")
                .font(KinoTheme.Typography.sectionTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)

            HStack(spacing: 12) {
                settingsIcon("internaldrive")
                VStack(alignment: .leading, spacing: 2) {
                    Text("海报与流媒体缓存")
                        .font(KinoTheme.Typography.body)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Text(cacheCleaned ? "已清理" : "磁盘占用 \(cacheSizeLabel)")
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                Spacer()
                Button {
                    KinoHaptics.shared.tap()
                    container.performFullMemoryAndCacheCleanup()
                    cacheSizeLabel = KinoImageCache.shared.formattedDiskCacheSize()
                    cacheCleaned = true
                } label: {
                    Text("一键清理")
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(accentPalette.primary.opacity(0.85), in: Capsule(style: .continuous))
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
            }
            .padding(16)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.72)
        }
    }

    // MARK: - Shared Row Helpers

    private func settingsButtonRow(icon: String, title: String, value: String?, action: @escaping () -> Void) -> some View {
        Button {
            KinoHaptics.shared.tap()
            action()
        } label: {
            HStack(spacing: 12) {
                settingsIcon(icon)
                Text(title)
                    .font(KinoTheme.Typography.body)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Spacer()
                if let value {
                    Text(value)
                        .font(KinoTheme.Typography.telemetry)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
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
                .font(KinoTheme.Typography.body)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(accentPalette.primary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func settingsIcon(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(accentPalette.bright)
            .frame(width: 28, height: 28)
            .background(accentPalette.glow.opacity(0.8), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(KinoTheme.Palette.hairlineSubtle)
            .frame(height: 0.5)
            .padding(.leading, 56)
    }
}

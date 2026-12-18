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
        case biliSearch
        case vodDetail(VodDetailRoute)
        case biliDetail(BiliDetailTarget)
        case offlineDownloads
        case cloudFiles
        case localAndCloudMusic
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

    var body: some View {
        NavigationStack(path: $navPath) {
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: KinoTheme.Spacing.lg) {
                    header
                    quickLibraryCards
                    contentGroup
                    playbackPreferencesCard
                    managementCard
                    appearanceSection
                    dockCustomizerSection
                    storageCard
                }
                .frame(maxWidth: 1080, alignment: .leading)
                .padding(.horizontal, KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular))
                .padding(.top, 10)
                .kinoDockClearance(sidebar: 52, extra: 34)
                .frame(maxWidth: .infinity)
            }
            .kinoSoftScrollEdge()
            .kinoPageEntrance(offsetY: 8)
            .readViewportWidth($viewportWidth)
            .background(ObsidianBackdrop(accentIntensity: 0.85))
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
        VStack(alignment: .leading, spacing: 4) {
            Text("更多")
                .font(KinoTheme.Typography.pageTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
            Text("Lgerkino v\(container.telemetry.appVersion) (\(container.telemetry.buildNumber))")
                .font(KinoTheme.Typography.telemetry)
                .foregroundStyle(KinoTheme.Palette.textTertiary)
        }
    }

    // MARK: - Content (one list instead of six portal cards duplicated elsewhere)

    private var contentGroup: some View {
        let siteCount = container.store.mergedSites(includeHidden: false).count
        let offlineCount = OfflineDownloadManager.shared.records.count
        let localMusicCount = container.musicCoordinator.store.localImportedTracks.count
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("内容")
            VStack(spacing: 0) {
                settingsButtonRow(icon: "music.note", title: "听歌模式", value: "极简手绘播放器") {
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
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.72)
        }
    }

    // MARK: - History & Favorites

    private var quickLibraryCards: some View {
        let history = container.store.history.sorted { $0.updatedAt > $1.updatedAt }
        let recent = Array(history.prefix(4))
        return HStack(alignment: .top, spacing: 12) {
            Button {
                KinoHaptics.shared.tap()
                showingHistorySheet = true
            } label: {
                HStack(spacing: 14) {
                    posterFan(recent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("观影足迹")
                            .font(KinoTheme.Typography.cardTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        Text(recent.first.map { "最近 · \($0.vodName)" } ?? "还没有观看记录")
                            .font(KinoTheme.Typography.meta)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .lineLimit(1)
                        Text("\(history.count) 部")
                            .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(accentPalette.bright)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                }
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.72)
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))

            Button {
                KinoHaptics.shared.tap()
                showingFavoritesSheet = true
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accentPalette.bright)
                        .frame(width: 32, height: 32)
                        .background(accentPalette.glow.opacity(0.9), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    Spacer(minLength: 0)
                    Text("\(container.store.favorites.count)")
                        .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Text("收藏")
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                .padding(14)
                .frame(width: 96, height: 112, alignment: .leading)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.72)
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
        }
    }

    /// Up to four recent posters fanned like a hand of cards.
    private func posterFan(_ items: [WatchHistoryItem]) -> some View {
        let step: CGFloat = 16
        let width: CGFloat = 50 + step * CGFloat(max(0, items.count - 1))
        return ZStack(alignment: .leading) {
            if items.isEmpty {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(KinoTheme.Palette.surfaceElevated)
                    .frame(width: 50, height: 72)
                    .overlay {
                        Image(systemName: "film")
                            .font(.system(size: 16, weight: .light))
                            .foregroundStyle(KinoTheme.Palette.textTertiary)
                    }
            }
            ForEach(Array(items.enumerated().reversed()), id: \.element.id) { index, item in
                KinoPosterImage(urlString: item.vodPic, cornerRadius: 8, placeholderIcon: "film", maxPixelSize: 200)
                    .frame(width: 50, height: 72)
                    .shadow(color: Color.black.opacity(0.18), radius: 4, x: 1, y: 2)
                    .rotationEffect(.degrees(Double(index) * 4))
                    .offset(x: step * CGFloat(index))
            }
        }
        .frame(width: width, height: 84, alignment: .leading)
    }

    // MARK: - Appearance

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("外观")
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    settingsIcon("circle.lefthalf.filled")
                    Text("玻璃风格")
                        .font(KinoTheme.Typography.body)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Spacer(minLength: 8)
                    Picker("玻璃风格", selection: Binding<KinoGlassTheme>(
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
                        .font(KinoTheme.Typography.body)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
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
                                    .frame(width: 20, height: 20)
                                    .padding(3)
                                    .overlay {
                                        Circle()
                                            .strokeBorder(isSelected ? Color.white.opacity(0.92) : Color.clear, lineWidth: 1.6)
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
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.72)
        }
    }

    // MARK: - Navigation (startup page + 5-slot dock)

    private var dockCustomizerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionTitle("导航")
                Spacer()
                Button("恢复默认底栏") {
                    KinoHaptics.shared.tap()
                    container.resetDockTabs()
                }
                .font(KinoTheme.Typography.metaMedium)
                .foregroundStyle(accentPalette.bright)
            }

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    settingsIcon("house")
                    Text("启动页面")
                        .font(KinoTheme.Typography.body)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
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
                    .tint(accentPalette.bright)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                rowDivider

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
                            VStack(spacing: 5) {
                                Image(systemName: tab.selectedSystemImage)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(accentPalette.bright)
                                Text(tab.title)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
                .padding(12)

                Text("点按底栏任一位置，可替换为其他页面")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
            }
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.72)
        }
    }

    // MARK: - Sources & Configuration

    private var managementCard: some View {
        let siteCount = container.store.mergedSites(includeHidden: false).count
        let mountedCount = container.store.cloudDriveConfig.totalMountedCount
        let pluginCount = container.store.enabledAngelLivePlugins.count
        let liveCount = container.store.liveSources.filter(\.enabled).count

        return VStack(alignment: .leading, spacing: 12) {
            Text("片源与同步")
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
                rowDivider
                settingsButtonRow(icon: "icloud.fill", title: "iCloud 同步与账号", value: container.iCloudSyncService.accountProfile?.displayName ?? container.iCloudSyncService.activeMode.shortBadge) {
                    showingSyncCenter = true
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
                toggleRow(icon: "iphone.radiowaves.left.and.right", title: "触感反馈", isOn: $container.hapticsEnabled)
                rowDivider
                settingsButtonRow(icon: "captions.bubble", title: "弹幕渲染参数", value: nil) {
                    showingDanmuConfig = true
                }
            }
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.72)

            sectionTitle("画质与补帧")
                .padding(.top, 10)

            VStack(spacing: 0) {
                toggleRow(icon: "waveform.path.ecg", title: "120Hz ProMotion 高刷", isOn: $container.proMotion120HzEnabled)
                rowDivider
                toggleRow(icon: "sparkles.tv", title: "智能补帧（30/60fps 自适应）", isOn: $container.smartFrameInterpolation60FPS)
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
            }
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.72)

            Text("轻量补帧：24fps 补到 30fps（约等于 1.25 倍速的流畅度），只合成一半的帧，更省电不发热。需 iOS 26 及以上的受支持设备，建议同时关闭 SDR 转 HDR。")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textTertiary)
                .padding(.horizontal, 4)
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
                    cacheSizeLabel = "0 KB"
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

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(KinoTheme.Typography.sectionTitle)
            .foregroundStyle(KinoTheme.Palette.textPrimary)
    }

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

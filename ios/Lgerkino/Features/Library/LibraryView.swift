import SwiftUI

/// Library & System Console (我的) — provides live Watch History & Favorites sheets,
/// VOD Subscription & Site Manager, desktop `cinema-store.json` lossless import/export,
/// WebDAV cloud sync, Danmu server/block-word manager, hardware telemetry, and playback preferences.
struct LibraryView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var keychainCheckState: KeychainCheckState = .idle
    @State private var cacheSizeLabel: String = KinoImageCache.shared.formattedDiskCacheSize()
    @State private var cacheCleanupToast: String?
    @State private var viewportWidth: CGFloat = 393

    @State private var showingHistorySheet: Bool = false
    @State private var showingFavoritesSheet: Bool = false
    @State private var showingSyncCenter: Bool = false
    @State private var showingSourceManager: Bool = false
    @State private var showingDanmuConfig: Bool = false
    @State private var showingAngelLiveConfig: Bool = false
    @State private var showingIPTVManager: Bool = false
    @State private var showingConfigCenter: Bool = false
    @State private var showingPlayerLab: Bool = false
    @State private var configCenterTab: ConfigCenterSheet.ConfigTab = .cloudDrives
    @State private var configCenterProvider: CloudDriveProvider? = nil

    private enum KeychainCheckState: Equatable {
        case idle
        case verified(String)
        case failed(String)
    }

    private let holdSpeedOptions: [Double] = [1.5, 2.0, 2.5, 3.0]

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: KinoTheme.Spacing.lg) {
                header
                configCenterSection
                quickLibraryCards
                if viewportWidth >= 760 {
                    HStack(alignment: .top, spacing: 16) {
                        ecosystemModulesCard
                            .frame(maxWidth: .infinity, alignment: .top)
                        tactileAndPlaybackPreferences
                            .frame(maxWidth: .infinity, alignment: .top)
                    }
                } else {
                    ecosystemModulesCard
                    tactileAndPlaybackPreferences
                }
                deviceTelemetryConsole
            }
            .frame(maxWidth: 1120, alignment: .leading)
            .padding(.horizontal, KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular))
            .padding(.top, 12)
            .padding(.bottom, horizontalSizeClass == .regular ? 36 : KinoTheme.Spacing.floatingDockClearance)
            .frame(maxWidth: .infinity)
        }
        .readViewportWidth($viewportWidth)
        .onAppear {
            cacheSizeLabel = KinoImageCache.shared.formattedDiskCacheSize()
        }
        .background(ObsidianBackdrop(accentIntensity: 0.85))
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showingHistorySheet) {
            WatchHistorySheet()
                .environmentObject(container)
        }
        .sheet(isPresented: $showingFavoritesSheet) {
            FavoritesSheet()
                .environmentObject(container)
        }
        .sheet(isPresented: $showingSyncCenter) {
            SyncAndBackupSheet()
                .environmentObject(container)
        }
        .sheet(isPresented: $showingSourceManager) {
            SourceManagerSheet()
                .environmentObject(container)
        }
        .sheet(isPresented: $showingDanmuConfig) {
            DanmuConfigSheet()
                .environmentObject(container)
        }
        .sheet(isPresented: $showingAngelLiveConfig) {
            AngelLiveConfigSheet()
                .environmentObject(container)
        }
        .sheet(isPresented: $showingIPTVManager) {
            IPTVSourceManagerSheet()
                .environmentObject(container)
        }
        .sheet(isPresented: $showingPlayerLab) {
            PlayerLabSheet()
                .environmentObject(container)
        }
        .sheet(isPresented: $showingConfigCenter) {
            ConfigCenterSheet(
                initialTab: configCenterTab,
                initialProvider: configCenterProvider,
                onOpenSyncCenter: {
                    showingSyncCenter = true
                },
                onOpenSourceManager: {
                    showingSourceManager = true
                }
            )
            .environmentObject(container)
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 14) {
            KinoBrandMark(size: 46)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("Lgerkino")
                        .font(KinoTheme.Typography.pageTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    KinoTelemetryBadge("v\(container.telemetry.appVersion)", tone: .amber)
                }
                Text("自用聚合影院 · 曜石黑工业版")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
            }

            Spacer()
        }
    }

    // MARK: - History & Favorites Entry Cards

    private var quickLibraryCards: some View {
        let historyCount = container.store.history.count
        let favCount = container.store.favorites.count
        let lastTitle = container.store.history.first?.vodName ?? "支持 cinema-store.json"

        return HStack(spacing: 12) {
            Button {
                KinoHaptics.shared.tap()
                showingHistorySheet = true
            } label: {
                statEntryCard(
                    icon: "clock.arrow.circlepath",
                    title: "观影历史",
                    value: "\(historyCount)",
                    caption: lastTitle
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
                    value: "\(favCount)",
                    caption: favCount > 0 ? "WebDAV 自动合并" : "点击管理收藏影片"
                )
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
        }
    }

    private func statEntryCard(icon: String, title: String, value: String, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(KinoTheme.Palette.amber)
                Spacer()
                Text(value)
                    .font(KinoTheme.Typography.telemetryLarge)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Text(caption)
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .lineLimit(1)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)
    }

    // MARK: - Ecosystem Management Rows

    private var ecosystemModulesCard: some View {
        let subCount = container.store.subscriptions.count
        let siteCount = container.store.mergedSites(includeHidden: false).count
        let gistReady = container.store.gistSyncConfig.isConfigured
        let webdavReady = container.store.webdavConfig.isConfigured
        let syncTag = gistReady ? "GITHUB" : (webdavReady ? "WEBDAV" : "局域网")
        let syncDetail = container.store.gistSyncConfig.lastSyncSummary
            ?? container.store.webdavConfig.lastSyncSummary
            ?? "局域网免账号直连 · GitHub 私有云 · WebDAV"
        let mountedCount = container.store.cloudDriveConfig.totalMountedCount
        let danmuServerCount = container.store.danmuSettings.servers.filter(\.enabled).count

        return VStack(alignment: .leading, spacing: 12) {
            KinoSectionHeader("片源配置与双端同步")

            VStack(spacing: 0) {
                Button {
                    KinoHaptics.shared.tap()
                    configCenterTab = .cloudDrives
                    configCenterProvider = nil
                    showingConfigCenter = true
                } label: {
                    moduleRow(
                        icon: "slider.horizontal.3",
                        title: "配置中心（网盘登录 / 网页配置）",
                        detail: mountedCount > 0 ? "已配置 \(mountedCount) 项网盘或挂载片库 · 支持局域网网页推送" : "网页一键登录夸克/UC/阿里/百度 · 局域网扫码配置",
                        tag: mountedCount > 0 ? "\(mountedCount) 项" : "去配置",
                        tagTone: mountedCount > 0 ? .online : .amber,
                        showChevron: true
                    )
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.99, triggerHaptic: false))

                telemetryDivider.padding(.horizontal, 16)

                Button {
                    KinoHaptics.shared.tap()
                    showingSyncCenter = true
                } label: {
                    moduleRow(
                        icon: "iphone.and.arrow.forward",
                        title: "手机 ↔ 平板同步中心",
                        detail: syncDetail,
                        tag: syncTag,
                        tagTone: (gistReady || webdavReady) ? .online : .amber,
                        showChevron: true
                    )
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.99, triggerHaptic: false))

                telemetryDivider.padding(.horizontal, 16)

                Button {
                    KinoHaptics.shared.tap()
                    showingSourceManager = true
                } label: {
                    moduleRow(
                        icon: "server.rack",
                        title: "点播订阅与直连站点",
                        detail: subCount > 0 ? "\(subCount) 个订阅 · \(siteCount) 个可用点播站点" : "TVBox 多仓 / 加密源 / 苹果CMS / 批量文本",
                        tag: siteCount > 0 ? "\(siteCount) 站" : "去配置",
                        tagTone: siteCount > 0 ? .online : .amber,
                        showChevron: true
                    )
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.99, triggerHaptic: false))

                telemetryDivider.padding(.horizontal, 16)

                Button {
                    KinoHaptics.shared.tap()
                    showingDanmuConfig = true
                } label: {
                    moduleRow(
                        icon: "text.bubble",
                        title: "120Hz 弹幕源与屏蔽词",
                        detail: "\(danmuServerCount) 个弹幕接口 · \(container.store.danmuSettings.blockWords.count) 条屏蔽规则",
                        tag: "READY",
                        tagTone: .online,
                        showChevron: true
                    )
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.99, triggerHaptic: false))

                telemetryDivider.padding(.horizontal, 16)

                Button {
                    KinoHaptics.shared.tap()
                    showingAngelLiveConfig = true
                } label: {
                    let pluginCount = container.store.enabledAngelLivePlugins.count
                    moduleRow(
                        icon: "puzzlepiece.extension",
                        title: "Angel Live 插件仓库",
                        detail: pluginCount > 0 ? "\(pluginCount) 个平台插件就绪 · Keychain 凭证隔离" : "ZIP 热更新 · JavaScriptCore 原生沙盒",
                        tag: pluginCount > 0 ? "\(pluginCount) 插件" : "去配置",
                        tagTone: pluginCount > 0 ? .online : .amber,
                        showChevron: true
                    )
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.99, triggerHaptic: false))

                telemetryDivider.padding(.horizontal, 16)

                Button {
                    KinoHaptics.shared.tap()
                    showingIPTVManager = true
                } label: {
                    let liveCount = container.store.liveSources.filter(\.enabled).count
                    moduleRow(
                        icon: "dot.radiowaves.left.and.right",
                        title: "IPTV 直播源与 EPG",
                        detail: liveCount > 0 ? "\(liveCount) 个启用歌单 · \(container.store.liveFavorites.count) 个收藏频道" : "远程 M3U/TXT 订阅 · 本地文件导入",
                        tag: liveCount > 0 ? "\(liveCount) 源" : "去配置",
                        tagTone: liveCount > 0 ? .online : .amber,
                        showChevron: true
                    )
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.99, triggerHaptic: false))
            }
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.72)
        }
    }

    private func moduleRow(
        icon: String,
        title: String,
        detail: String,
        tag: String,
        tagTone: KinoTelemetryBadge.Tone,
        showChevron: Bool
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(KinoTheme.Palette.amber)
                .frame(width: 34, height: 34)
                .background(KinoTheme.Palette.amberGlow.opacity(0.7), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Text(detail)
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)
            KinoTelemetryBadge(tag, tone: tagTone)
            if showChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }

    // MARK: - Interactive Preferences & Haptics Lab

    private var tactileAndPlaybackPreferences: some View {
        VStack(alignment: .leading, spacing: 12) {
            KinoSectionHeader("播放与触感偏好", badge: "本地持久化")

            VStack(spacing: 14) {
                Toggle(isOn: $container.autoPlayNextEpisode) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("自动连播下一集")
                            .font(KinoTheme.Typography.cardTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        Text("播完当前集或触发跳过片尾时无缝续接下一集")
                            .font(KinoTheme.Typography.meta)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                    }
                }
                .tint(KinoTheme.Palette.amber)

                telemetryDivider

                Toggle(isOn: $container.rememberSpeedAcrossEpisodes) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("按剧记忆播放倍速")
                            .font(KinoTheme.Typography.cardTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        Text("不同剧集独立记住倍速并同步至 WebDAV")
                            .font(KinoTheme.Typography.meta)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                    }
                }
                .tint(KinoTheme.Palette.amber)

                telemetryDivider

                Toggle(isOn: $container.autoEnterPiP) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("退后台自动进入画中画 (PiP)")
                            .font(KinoTheme.Typography.cardTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        Text("切回桌面或切换 App 时平滑缩小为悬浮小窗")
                            .font(KinoTheme.Typography.meta)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                    }
                }
                .tint(KinoTheme.Palette.amber)

                telemetryDivider

                Toggle(isOn: $container.hapticsEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("克制工业触感反馈 (Haptics)")
                            .font(KinoTheme.Typography.cardTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        Text("切栏、长按倍速锁与关键动作轻震提示")
                            .font(KinoTheme.Typography.meta)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                    }
                }
                .tint(KinoTheme.Palette.amber)

                telemetryDivider

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("单指长按临时倍速")
                            .font(KinoTheme.Typography.cardTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        Spacer()
                        Text(String(format: "%.1fx", container.preferredHoldSpeed))
                            .font(KinoTheme.Typography.telemetry)
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                    }

                    HStack(spacing: 8) {
                        ForEach(holdSpeedOptions, id: \.self) { speed in
                            let selected = abs(container.preferredHoldSpeed - speed) < 0.01
                            Button {
                                KinoHaptics.shared.lockEngage()
                                withAnimation(KinoTheme.Motion.standard) {
                                    container.preferredHoldSpeed = speed
                                }
                            } label: {
                                Text(String(format: "%.1fx", speed))
                                    .font(KinoTheme.Typography.telemetry)
                                    .foregroundStyle(selected ? Color(hex: 0x0B0C10) : KinoTheme.Palette.textSecondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background {
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .fill(selected ? AnyShapeStyle(KinoTheme.Palette.amberButtonGradient) : AnyShapeStyle(KinoTheme.Palette.surfaceElevated))
                                    }
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                        }
                    }
                }

                if container.hapticsEnabled {
                    telemetryDivider
                    HStack(spacing: 8) {
                        Text("触感试按")
                            .font(KinoTheme.Typography.meta)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                        Spacer()
                        hapticChip("轻选") { KinoHaptics.shared.selection() }
                        hapticChip("按键") { KinoHaptics.shared.tap() }
                        hapticChip("倍速锁") { KinoHaptics.shared.lockEngage() }
                        hapticChip("完成") { KinoHaptics.shared.success() }
                    }
                }
            }
            .padding(16)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.72)
        }
    }

    private func hapticChip(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(KinoTheme.Typography.metaMedium)
                .foregroundStyle(KinoTheme.Palette.amberBright)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(KinoTheme.Palette.amberGlow, in: Capsule(style: .continuous))
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(KinoTheme.Palette.amberStroke, lineWidth: 0.5)
                }
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
    }

    // MARK: - Live Hardware & Keychain Telemetry Console

    private var deviceTelemetryConsole: some View {
        KinoAmbientGlowCard(accent: KinoTheme.Palette.amber) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    KinoTelemetryBadge("HARDWARE TELEMETRY", tone: .amber, showDot: true)
                    Spacer()
                    KinoTelemetryBadge(
                        "\(container.telemetry.maxRefreshRate)Hz",
                        tone: container.telemetry.maxRefreshRate >= 120 ? .online : .neutral,
                        showDot: true
                    )
                }

                VStack(spacing: 10) {
                    telemetryRow(label: "运行系统", value: "\(container.telemetry.systemVersion) (\(container.telemetry.deviceCategory))")
                    telemetryDivider
                    telemetryRow(label: "屏幕逻辑分辨率", value: container.telemetry.screenPointsDescription)
                    telemetryDivider
                    telemetryRow(label: "显示刷新率上限", value: "\(container.telemetry.maxRefreshRate) FPS · \(container.telemetry.maxRefreshRate >= 120 ? "ProMotion 就绪" : "标准刷新")")
                    telemetryDivider
                    telemetryRow(label: "温控与解码策略", value: "\(PlaybackThermalPolicy.thermalStateDescription()) · \(PlaybackThermalPolicy.resolve(isLive: false).statusLabel)")
                    telemetryDivider
                    telemetryRow(label: "图片与临时缓存", value: cacheSizeLabel)
                    telemetryDivider
                    telemetryRow(label: "Bundle ID", value: container.telemetry.bundleIdentifier)
                    telemetryDivider
                    telemetryRow(label: "架构约束", value: "单 Target · 零付费权限 · 零 JIT")
                }

                HStack(spacing: 10) {
                    KinoGlassButton("验证 Keychain", icon: "key.fill") {
                        runKeychainSelfTest()
                    }

                    KinoGlassButton("释放缓存", icon: "sparkles") {
                        container.performFullMemoryAndCacheCleanup()
                        cacheSizeLabel = KinoImageCache.shared.formattedDiskCacheSize()
                        KinoHaptics.shared.success()
                        withAnimation(KinoTheme.Motion.standard) {
                            cacheCleanupToast = "已释放缓存与空闲 JS 运行时"
                        }
                    }

                    KinoGlassButton("播放器实验", icon: "waveform.and.magnifyingglass") {
                        showingPlayerLab = true
                    }

                    Spacer(minLength: 4)
                }
                .padding(.top, 2)

                if keychainCheckState != .idle || cacheCleanupToast != nil {
                    HStack(spacing: 8) {
                        switch keychainCheckState {
                        case .idle:
                            EmptyView()
                        case .verified(let msg):
                            KinoTelemetryBadge(msg, tone: .online, showDot: true)
                        case .failed(let msg):
                            KinoTelemetryBadge(msg, tone: .live, showDot: true)
                        }
                        if let toast = cacheCleanupToast {
                            KinoTelemetryBadge(toast, tone: .amber, showDot: true)
                        }
                        Spacer()
                    }
                }
            }
            .padding(18)
        }
    }

    private func telemetryRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
            Spacer(minLength: 12)
            Text(value)
                .font(KinoTheme.Typography.telemetry)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private var telemetryDivider: some View {
        Rectangle()
            .fill(KinoTheme.Palette.hairlineSubtle)
            .frame(height: 0.5)
    }

    // MARK: - Yingxia-Style Sources & Local Config Center Hero (片源与配置中心)

    private var configCenterSection: some View {
        let cfg = container.store.cloudDriveConfig
        let subCount = container.store.subscriptions.count
        let siteCount = container.store.mergedSites(includeHidden: false).count
        let mountedCount = cfg.totalMountedCount
        let mountedDrives = cfg.mountedDrives.filter(\.isConfigured)
        let columnsCount = viewportWidth >= 760 ? 8 : 4

        return VStack(alignment: .leading, spacing: 12) {
            KinoSectionHeader(
                "片源与配置中心",
                subtitle: "网页一键登录网盘 · 局域网网页配置 · 手机↔平板同步",
                badge: mountedCount > 0 ? "已配置 \(mountedCount) 项" : "立即配置",
                actionTitle: "完整配置"
            ) {
                KinoHaptics.shared.tap()
                configCenterTab = .cloudDrives
                configCenterProvider = nil
                showingConfigCenter = true
            }

            VStack(alignment: .leading, spacing: 14) {
                // Live Sources & Accounts telemetry summary strip (inspired by Yingxia LibraryHero)
                HStack(spacing: 8) {
                    configSummaryPill(value: "\(subCount)", label: "订阅源") {
                        showingSourceManager = true
                    }
                    configSummaryPill(value: "\(siteCount)", label: "可用站点") {
                        showingSourceManager = true
                    }
                    configSummaryPill(value: "\(cfg.configuredProvidersCount)", label: "已登网盘") {
                        configCenterTab = .cloudDrives
                        configCenterProvider = nil
                        showingConfigCenter = true
                    }
                    configSummaryPill(value: "\(mountedDrives.count)", label: "挂载片库") {
                        configCenterTab = .mountedLibs
                        configCenterProvider = nil
                        showingConfigCenter = true
                    }
                }

                // 1. Primary quick actions (Config Center / LAN Web Config Page / Add Source)
                HStack(spacing: 8) {
                    KinoAmberButton("网盘网页登录", icon: "person.crop.circle.badge.checkmark") {
                        configCenterTab = .cloudDrives
                        configCenterProvider = nil
                        showingConfigCenter = true
                    }
                    .frame(maxWidth: .infinity)

                    KinoGlassButton("网页配置页面", icon: "qrcode") {
                        configCenterTab = .lanWebConfig
                        configCenterProvider = nil
                        showingConfigCenter = true
                    }
                }

                telemetryDivider

                // 2. 8 Cloud Drive Credentials quick-config grid
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columnsCount),
                    spacing: 8
                ) {
                    ForEach(CloudDriveProvider.allCases) { provider in
                        let isReady = cfg.isConfigured(provider)
                        Button {
                            KinoHaptics.shared.tap()
                            configCenterTab = .cloudDrives
                            configCenterProvider = provider
                            showingConfigCenter = true
                        } label: {
                            VStack(spacing: 6) {
                                ZStack(alignment: .topTrailing) {
                                    Image(systemName: provider.iconName)
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundStyle(isReady ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                                    Circle()
                                        .fill(isReady ? KinoTheme.Palette.onlineGreen : Color.white.opacity(0.16))
                                        .frame(width: 7, height: 7)
                                        .offset(x: 7, y: -3)
                                }
                                Text(provider.shortName)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(isReady ? KinoTheme.Palette.textPrimary : KinoTheme.Palette.textSecondary)
                                    .lineLimit(1)
                                Text(isReady ? "已登录" : "去登录")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(isReady ? KinoTheme.Palette.onlineGreen : KinoTheme.Palette.amber.opacity(0.88))
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .kinoGlassCard(
                                cornerRadius: KinoTheme.Radius.small,
                                tintOpacity: isReady ? 0.84 : 0.62,
                                highlighted: isReady
                            )
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                    }
                }

                telemetryDivider

                // 3. Mounted Alist / OpenList / WebDAV Media Libraries
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("本地挂载网盘片库（Alist / WebDAV）")
                            .font(KinoTheme.Typography.metaMedium)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                        Spacer()
                        Button {
                            KinoHaptics.shared.tap()
                            configCenterTab = .mountedLibs
                            showingConfigCenter = true
                        } label: {
                            Label("添加挂载", systemImage: "plus.circle.fill")
                                .font(KinoTheme.Typography.micro)
                                .foregroundStyle(KinoTheme.Palette.amberBright)
                        }
                    }

                    if mountedDrives.isEmpty {
                        Text("可挂载个人 Alist / OpenList 或 WebDAV 网盘，直接显示在「影院」片源中原生播放。")
                            .font(KinoTheme.Typography.meta)
                            .foregroundStyle(KinoTheme.Palette.textTertiary)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(mountedDrives) { drive in
                                    Button {
                                        let site = drive.toSiteConfig(order: -100)
                                        container.selectSite(site)
                                        container.selectTab(.cinema)
                                    } label: {
                                        HStack(spacing: 6) {
                                            Circle()
                                                .fill(drive.enabled ? KinoTheme.Palette.onlineGreen : KinoTheme.Palette.textTertiary)
                                                .frame(width: 6, height: 6)
                                            Text(drive.name)
                                                .font(KinoTheme.Typography.metaMedium)
                                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                                            KinoTelemetryBadge(drive.kind.badgeTitle, tone: .amber)
                                        }
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 7)
                                        .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.8, highlighted: drive.enabled)
                                    }
                                    .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                                }
                            }
                        }
                    }
                }
            }
            .padding(16)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.78, highlighted: true)
        }
    }

    private func configSummaryPill(value: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            KinoHaptics.shared.tap()
            action()
        } label: {
            VStack(spacing: 2) {
                Text(value)
                    .font(.system(size: 16, weight: .bold).monospacedDigit())
                    .foregroundStyle(KinoTheme.Palette.amberBright)
                Text(label)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.68)
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
    }

    // MARK: - Keychain Self-Test

    private func runKeychainSelfTest() {
        let probeKey = "lgerkino.selftest.probe"
        let probeValue = "ok-\(Int(Date().timeIntervalSince1970))"
        do {
            try container.keychain.setString(probeValue, for: probeKey)
            let readBack = try container.keychain.string(for: probeKey)
            try container.keychain.delete(for: probeKey)
            if readBack == probeValue {
                KinoHaptics.shared.success()
                withAnimation(KinoTheme.Motion.standard) {
                    keychainCheckState = .verified("Keychain 读写正常")
                }
            } else {
                KinoHaptics.shared.error()
                keychainCheckState = .failed("校验不一致")
            }
        } catch {
            KinoHaptics.shared.error()
            keychainCheckState = .failed("权限异常")
        }
    }
}

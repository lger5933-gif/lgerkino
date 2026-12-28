import SwiftUI

/// Library & Settings (我的) — Clean functional hub for history, favorites, appearance, sources, sync & playback preferences.
struct LibraryView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var cacheSizeLabel: String = "计算中…"
    @State private var cacheCleaned: Bool = false
    @State private var viewportWidth: CGFloat = 393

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
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: KinoTheme.Spacing.lg) {
                header
                LibrarySaveRetry(store: container.store)
                quickLibraryCards
                appearanceCard

                if viewportWidth >= 760 {
                    HStack(alignment: .top, spacing: 16) {
                        managementCard
                            .frame(maxWidth: .infinity, alignment: .top)
                        playbackPreferencesCard
                            .frame(maxWidth: .infinity, alignment: .top)
                    }
                } else {
                    managementCard
                    playbackPreferencesCard
                }

                storageCard
            }
            .frame(maxWidth: 1080, alignment: .leading)
            .padding(.horizontal, KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular))
            .padding(.top, 10)
            .kinoDockClearance(sidebar: 36, extra: 0)
            .frame(maxWidth: .infinity)
        }
        .kinoSoftScrollEdge()
        .readViewportWidth($viewportWidth)
        .task {
            cacheCleaned = false
            let sizeText = await Task.detached(priority: .utility) {
                KinoImageCache.shared.formattedDiskCacheSize()
            }.value
            cacheSizeLabel = sizeText
        }
        .background(ObsidianBackdrop(accentIntensity: 0.85))
        .sheet(isPresented: $showingHistorySheet) {
            WatchHistorySheet()
                .environmentObject(container)
                .environment(\.kinoGlassTheme, container.glassTheme)
        }
        .sheet(isPresented: $showingFavoritesSheet) {
            FavoritesSheet()
                .environmentObject(container)
                .environment(\.kinoGlassTheme, container.glassTheme)
        }
        .sheet(isPresented: $showingSyncCenter) {
            SyncAndBackupSheet()
                .environmentObject(container)
                .environment(\.kinoGlassTheme, container.glassTheme)
        }
        .sheet(isPresented: $showingSourceManager) {
            SourceManagerSheet()
                .environmentObject(container)
                .environment(\.kinoGlassTheme, container.glassTheme)
        }
        .sheet(isPresented: $showingDanmuConfig) {
            DanmuConfigSheet()
                .environmentObject(container)
                .environment(\.kinoGlassTheme, container.glassTheme)
        }
        .sheet(isPresented: $showingAngelLiveConfig) {
            AngelLiveConfigSheet()
                .environmentObject(container)
                .environment(\.kinoGlassTheme, container.glassTheme)
        }
        .sheet(isPresented: $showingIPTVManager) {
            IPTVSourceManagerSheet()
                .environmentObject(container)
                .environment(\.kinoGlassTheme, container.glassTheme)
        }
        .sheet(isPresented: $showingConfigCenter) {
            ConfigCenterSheet(
                initialTab: configCenterTab,
                onOpenSyncCenter: {
                    showingSyncCenter = true
                },
                onOpenSourceManager: {
                    showingSourceManager = true
                }
            )
            .environmentObject(container)
            .environment(\.kinoGlassTheme, container.glassTheme)
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            Text("我的")
                .font(KinoTheme.Typography.pageTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)

            Spacer()

            Text("v\(container.telemetry.appVersion)")
                .font(KinoTheme.Typography.telemetry)
                .foregroundStyle(KinoTheme.Palette.textTertiary)
        }
    }

    // MARK: - History & Favorites

    private var quickLibraryCards: some View {
        let historyCount = container.store.history.count
        let favCount = container.store.favorites.count

        return HStack(spacing: 12) {
            Button {
                KinoHaptics.shared.tap()
                showingHistorySheet = true
            } label: {
                statEntryCard(
                    icon: "clock.arrow.circlepath",
                    title: "观影历史",
                    value: "\(historyCount)"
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
                    value: "\(favCount)"
                )
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
        }
    }

    private func statEntryCard(icon: String, title: String, value: String) -> some View {
        KinoAmbientGlowCard(accent: KinoTheme.Palette.amber) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.amberBright)
                        .frame(width: 36, height: 36)
                        .background(KinoTheme.Palette.amberGlow.opacity(0.85), in: Circle())
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(value)
                        .font(.system(size: 24, weight: .bold).monospacedDigit())
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Text(title)
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Appearance Switcher (Dark Obsidian Glass / Translucent Glass)

    private var appearanceCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("外观")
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
                        HStack(spacing: 10) {
                            themePreviewSwatch(for: theme)
                            Text(theme.displayName)
                                .font(.system(size: 14, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 16))
                                    .foregroundStyle(KinoTheme.Palette.amber)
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
        }
    }

    private func themePreviewSwatch(for theme: KinoGlassTheme) -> some View {
        ZStack {
            if theme == .daylight {
                LinearGradient(
                    colors: [Color(hex: 0xFBF8F4), Color(hex: 0xE4E8F0)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.white.opacity(0.85))
                    .padding(4)
            } else if theme == .translucent {
                LinearGradient(
                    colors: [Color(hex: 0x568AC2), Color(hex: 0x263B58)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.white.opacity(0.28))
                    .padding(4)
            } else {
                LinearGradient(
                    colors: [Color(hex: 0x161E30), Color(hex: 0x050609)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .padding(4)
            }
        }
        .frame(width: 28, height: 28)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(theme == .daylight ? Color.black.opacity(0.10) : Color.white.opacity(theme == .translucent ? 0.45 : 0.20), lineWidth: 0.6)
        }
    }

    // MARK: - Core Configuration List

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
                Button {
                    KinoHaptics.shared.tap()
                    configCenterTab = .cloudDrives
                    showingConfigCenter = true
                } label: {
                    settingsRow(
                        icon: "slider.horizontal.3",
                        title: "配置中心",
                        value: mountedCount > 0 ? "\(mountedCount)" : nil
                    )
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.99, triggerHaptic: false))

                rowDivider

                Button {
                    KinoHaptics.shared.tap()
                    showingSourceManager = true
                } label: {
                    settingsRow(
                        icon: "server.rack",
                        title: "片源站点",
                        value: siteCount > 0 ? "\(siteCount)" : nil
                    )
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.99, triggerHaptic: false))

                rowDivider

                Button {
                    KinoHaptics.shared.tap()
                    showingAngelLiveConfig = true
                } label: {
                    settingsRow(
                        icon: "puzzlepiece.extension",
                        title: "直播插件",
                        value: pluginCount > 0 ? "\(pluginCount)" : nil
                    )
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.99, triggerHaptic: false))

                rowDivider

                Button {
                    KinoHaptics.shared.tap()
                    showingIPTVManager = true
                } label: {
                    settingsRow(
                        icon: "dot.radiowaves.left.and.right",
                        title: "IPTV",
                        value: liveCount > 0 ? "\(liveCount)" : nil
                    )
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.99, triggerHaptic: false))

                rowDivider

                Button {
                    KinoHaptics.shared.tap()
                    showingDanmuConfig = true
                } label: {
                    settingsRow(
                        icon: "text.bubble",
                        title: "弹幕",
                        value: nil
                    )
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.99, triggerHaptic: false))

                rowDivider

                Button {
                    KinoHaptics.shared.tap()
                    showingSyncCenter = true
                } label: {
                    settingsRow(
                        icon: "arrow.triangle.2.circlepath",
                        title: "iCloud 同步",
                        value: nil
                    )
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.99, triggerHaptic: false))
            }
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.65)
        }
    }

    private func settingsRow(icon: String, title: String, value: String?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(KinoTheme.Palette.amber)
                .frame(width: 32, height: 32)
                .background(KinoTheme.Palette.amberGlow.opacity(0.65), in: Circle())

            Text(title)
                .font(KinoTheme.Typography.cardTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)

            Spacer(minLength: 8)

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
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    // MARK: - Playback Preferences

    private var playbackPreferencesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("播放设置")
                .font(KinoTheme.Typography.sectionTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)

            VStack(spacing: 12) {
                Toggle("自动连播", isOn: $container.autoPlayNextEpisode)
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .tint(KinoTheme.Palette.amber)

                rowDivider

                Toggle("记住倍速", isOn: $container.rememberSpeedAcrossEpisodes)
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .tint(KinoTheme.Palette.amber)

                rowDivider

                Toggle("自动画中画", isOn: $container.autoEnterPiP)
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .tint(KinoTheme.Palette.amber)

                rowDivider

                Toggle("触感反馈", isOn: $container.hapticsEnabled)
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .tint(KinoTheme.Palette.amber)

                rowDivider

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("长按倍速")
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
                                            .fill(selected ? AnyShapeStyle(KinoTheme.Palette.amberButtonGradient) : AnyShapeStyle(Color.white.opacity(0.08)))
                                    }
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                        }
                    }
                }
            }
            .padding(16)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.65)
        }
    }

    // MARK: - Storage Cleanup

    private var storageCard: some View {
        Button {
            container.performFullMemoryAndCacheCleanup()
            cacheSizeLabel = KinoImageCache.shared.formattedDiskCacheSize()
            KinoHaptics.shared.success()
            withAnimation(KinoTheme.Motion.standard) {
                cacheCleaned = true
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "trash")
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(KinoTheme.Palette.amber)
                    .frame(width: 32, height: 32)
                    .background(KinoTheme.Palette.amberGlow.opacity(0.65), in: Circle())

                Text("清理缓存")
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)

                Spacer()

                Text(cacheCleaned ? "已清理" : cacheSizeLabel)
                    .font(KinoTheme.Typography.telemetry)
                    .foregroundStyle(cacheCleaned ? KinoTheme.Palette.onlineGreen : KinoTheme.Palette.textSecondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.65)
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.99, triggerHaptic: false))
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(KinoTheme.Palette.hairlineSubtle)
            .frame(height: 0.5)
            .padding(.horizontal, 16)
    }
}

private struct LibrarySaveRetry: View {
    @ObservedObject var store: LocalStore

    var body: some View {
        if store.saveFailed {
            Button { store.persist(immediate: true) } label: {
                Label("本地更改未保存，点此重试", systemImage: "arrow.clockwise")
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .kinoGlassCard(cornerRadius: 14)
            }
            .buttonStyle(KinoPressButtonStyle())
        }
    }
}

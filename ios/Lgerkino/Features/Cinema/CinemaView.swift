import SwiftUI

/// Cinema (点播) root view — SWR-cached live VOD discovery featuring:
/// - Site switcher capsule (TVBox / MacCMS / T4 / Remote CatVod)
/// - Immersive Hero Spotlight backed by real featured films (or onboarding hero when unconfigured)
/// - Live Continue Watching strip synced with `LocalStore.history`
/// - Dynamic Category pills + collapsible multi-dimensional Filter drawer
/// - Adaptive 3-col (iPhone) / 5-col (iPad) poster grid with infinite scroll pagination
struct CinemaView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var categories: [CategoryItem] = []
    @State private var filtersByType: [String: [FilterGroup]] = [:]
    @State private var selectedCategoryId: String = "__HOME__"
    @State private var activeFilters: [String: String] = [:]
    @State private var showFilterPanel: Bool = false

    @State private var homeItems: [VodItem] = []
    @State private var categoryItems: [VodItem] = []
    @State private var currentPage: Int = 1
    @State private var totalPages: Int = 1
    @State private var heroIndex: Int = 0

    @State private var isLoading: Bool = false
    @State private var isRefreshingSWR: Bool = false
    @State private var isLoadingMore: Bool = false
    @State private var fromCacheBadge: Bool = false
    @State private var errorMessage: String?
    @State private var loadedSiteId: String?

    @State private var showingSitePicker: Bool = false
    @State private var showingSourceManager: Bool = false
    @State private var showingSyncCenter: Bool = false
    @State private var showingPlayerLab: Bool = false
    @State private var showingConfigCenter: Bool = false
    @State private var catPawWebsiteTarget: CatPawWebsiteTarget?
    @State private var selectedVodForDetail: VodItem?
    @State private var viewportWidth: CGFloat = 393

    private struct CatPawWebsiteTarget: Identifiable {
        let id = UUID()
        let title: String
        let bundleURL: URL?
        let directURL: URL?
    }

    @Namespace private var categoryNamespace

    private var gridColumns: [GridItem] {
        let hPad = KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular)
        let count = KinoLayoutMetrics.posterColumnCount(forWidth: max(280, viewportWidth - hPad * 2))
        return KinoLayoutMetrics.gridColumns(count: count, spacing: 12)
    }

    private var displayedItems: [VodItem] {
        selectedCategoryId == "__HOME__" ? homeItems : categoryItems
    }

    private var currentFilterGroups: [FilterGroup] {
        guard selectedCategoryId != "__HOME__" else { return [] }
        return filtersByType[selectedCategoryId] ?? []
    }

    private var heroCandidates: [VodItem] {
        let withPic = homeItems.filter { !$0.vodPic.isEmpty }
        return Array((withPic.isEmpty ? homeItems : withPic).prefix(5))
    }

    private var activeSiteLabel: String {
        container.activeSite?.name ?? "配置点播源"
    }

    private var detectedCatPawWebsiteURL: URL? {
        for cat in categories {
            if let url = CatPawBundleHelper.extractLocalWebsiteURL(from: cat.typeName) {
                return url
            }
        }
        for item in displayedItems {
            if let url = CatPawBundleHelper.extractLocalWebsiteURL(from: item.vodContent)
                ?? CatPawBundleHelper.extractLocalWebsiteURL(from: item.vodRemarks) {
                return url
            }
        }
        return nil
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: KinoTheme.Spacing.lg) {
                topBar

                if let active = container.activeSite,
                   CatPawBundleHelper.isConfigCenterSite(active) || detectedCatPawWebsiteURL != nil {
                    catPawConfigBannerCard(site: active, directURL: detectedCatPawWebsiteURL)
                }

                if !container.store.localLoopbackCatVodSubscriptions.isEmpty,
                   let active = container.activeSite,
                   active.subscriptionType == .catvod,
                   LocalStore.isLoopbackAddress(active.baseUrl) {
                    loopbackCatVodAlertStrip
                }

                if container.activeSite == nil {
                    onboardingHeroCard
                } else if let hero = currentHeroItem {
                    liveHeroSpotlightCard(item: hero)
                } else {
                    onboardingHeroCard
                }

                continueWatchingSection

                if container.activeSite != nil {
                    categoryAndFilterSection
                    posterContentSection
                } else {
                    emptySiteGuidanceCard
                }
            }
            .padding(.horizontal, KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular))
            .padding(.top, 10)
            .padding(.bottom, horizontalSizeClass == .regular ? 36 : KinoTheme.Spacing.floatingDockClearance)
        }
        .readViewportWidth($viewportWidth)
        .refreshable {
            await reloadActiveSite(forceRefresh: true)
        }
        .background(ObsidianBackdrop())
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: Binding(
            get: { selectedVodForDetail != nil },
            set: { if !$0 { selectedVodForDetail = nil } }
        )) {
            if let item = selectedVodForDetail {
                VodDetailView(item: item)
            }
        }
        .sheet(isPresented: $showingSitePicker) {
            SitePickerSheet(
                onOpenSourceManager: {
                    showingSourceManager = true
                },
                onOpenConfigCenter: {
                    showingConfigCenter = true
                }
            )
            .environmentObject(container)
        }
        .sheet(isPresented: $showingSourceManager) {
            SourceManagerSheet()
                .environmentObject(container)
        }
        .sheet(isPresented: $showingSyncCenter) {
            SyncAndBackupSheet()
                .environmentObject(container)
        }
        .sheet(isPresented: $showingPlayerLab) {
            PlayerLabSheet()
                .environmentObject(container)
        }
        .sheet(isPresented: $showingConfigCenter) {
            ConfigCenterSheet(
                onOpenSyncCenter: {
                    showingSyncCenter = true
                },
                onOpenSourceManager: {
                    showingSourceManager = true
                }
            )
            .environmentObject(container)
        }
        #if canImport(WebKit) && canImport(UIKit)
        .sheet(item: $catPawWebsiteTarget) { target in
            CatPawConfigWebSheet(
                title: target.title,
                bundleURL: target.bundleURL,
                initialDirectURL: target.directURL
            )
        }
        #endif
        .task(id: "\(container.activeSite?.id ?? "")|\(container.activeSite?.baseUrl ?? "")") {
            await reloadActiveSite(forceRefresh: false)
        }
    }

    private var currentHeroItem: VodItem? {
        guard !heroCandidates.isEmpty else { return nil }
        return heroCandidates[heroIndex % heroCandidates.count]
    }

    // MARK: - Top Site Switcher Bar

    private var topBar: some View {
        let mountedCount = container.store.cloudDriveConfig.totalMountedCount
        return HStack(spacing: 10) {
            if horizontalSizeClass != .regular {
                KinoBrandMark(size: 32)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Lgerkino")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Text(container.activeSite?.subscriptionName ?? "自用聚合影院")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            // Prominent Config Center entry right on Cinema top bar (like Yingxia's quick sources/config access)
            Button {
                KinoHaptics.shared.tap()
                showingConfigCenter = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.amberBright)
                    Text(mountedCount > 0 ? "配置(\(mountedCount))" : "配置")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.78, highlighted: mountedCount == 0)
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
            .accessibilityLabel("打开配置中心")

            // Site selector capsule
            Button {
                KinoHaptics.shared.tap()
                let hasAnySites = !container.store.mergedSites(includeHidden: false).isEmpty
                    || container.store.document.cachedSites.values.contains(where: { !$0.isEmpty })
                if !hasAnySites {
                    showingSourceManager = true
                } else {
                    showingSitePicker = true
                }
            } label: {
                HStack(spacing: 6) {
                    if isRefreshingSWR || isLoading {
                        ProgressView()
                            .scaleEffect(0.65)
                            .tint(KinoTheme.Palette.amber)
                    } else {
                        Circle()
                            .fill(container.activeSite != nil ? KinoTheme.Palette.onlineGreen : KinoTheme.Palette.amber)
                            .frame(width: 6, height: 6)
                            .shadow(
                                color: (container.activeSite != nil ? KinoTheme.Palette.onlineGreen : KinoTheme.Palette.amber).opacity(0.8),
                                radius: 3
                            )
                    }
                    Text(activeSiteLabel)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.74)
            }
            .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
        }
    }

    // MARK: - Live Hero Spotlight Card

    private func liveHeroSpotlightCard(item: VodItem) -> some View {
        ZStack(alignment: .bottomLeading) {
            // Atmospheric blurred poster backdrop
            GeometryReader { geo in
                KinoPosterImage(urlString: item.vodPic, cornerRadius: KinoTheme.Radius.large)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .blur(radius: 26)
                    .scaleEffect(1.18)
                    .opacity(0.42)
            }

            LinearGradient(
                colors: [
                    Color(hex: 0x0B0C10).opacity(0.28),
                    Color(hex: 0x0B0C10).opacity(0.84),
                    Color(hex: 0x090A0D).opacity(0.96)
                ],
                startPoint: .topTrailing,
                endPoint: .bottomLeading
            )

            HStack(alignment: .bottom, spacing: 16) {
                KinoPosterImage(urlString: item.vodPic, cornerRadius: KinoTheme.Radius.small)
                    .frame(
                        width: horizontalSizeClass == .regular ? 124 : 96,
                        height: horizontalSizeClass == .regular ? 182 : 142
                    )
                    .shadow(color: Color.black.opacity(0.55), radius: 14, x: 0, y: 8)

                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 6) {
                        KinoTelemetryBadge("SPOTLIGHT", tone: .amber, showDot: true)
                        if let remarks = item.vodRemarks, !remarks.isEmpty {
                            KinoTelemetryBadge(remarks, tone: .neutral)
                        }
                        if let year = item.vodYear, !year.isEmpty {
                            KinoTelemetryBadge(year, tone: .neutral)
                        }
                    }

                    Text(item.vodName)
                        .font(horizontalSizeClass == .regular ? KinoTheme.Typography.heroTitle : .system(size: 20, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .lineLimit(2)

                    if let subtitle = heroMetaLine(item) {
                        Text(subtitle)
                            .font(KinoTheme.Typography.meta)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .lineLimit(2)
                    }

                    HStack(spacing: 8) {
                        KinoAmberButton(
                            (container.activeSite.map(CatPawBundleHelper.isConfigCenterSite) == true || item.vodId.lowercased().contains("config-center"))
                                ? "打开配置页面"
                                : "立即观看",
                            icon: (container.activeSite.map(CatPawBundleHelper.isConfigCenterSite) == true || item.vodId.lowercased().contains("config-center"))
                                ? "globe"
                                : "play.fill"
                        ) {
                            openVodOrConfig(item)
                        }

                        if heroCandidates.count > 1 {
                            KinoGlassButton("换一部", icon: "sparkles") {
                                withAnimation(KinoTheme.Motion.standard) {
                                    heroIndex = (heroIndex + 1) % heroCandidates.count
                                }
                            }
                        }
                    }
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(18)
        }
        .frame(minHeight: horizontalSizeClass == .regular ? 228 : 196)
        .overlay {
            RoundedRectangle(cornerRadius: KinoTheme.Radius.large, style: .continuous)
                .strokeBorder(KinoTheme.Palette.glassRimGradient, lineWidth: 0.75)
        }
        .clipShape(RoundedRectangle(cornerRadius: KinoTheme.Radius.large, style: .continuous))
        .shadow(color: Color.black.opacity(0.45), radius: 22, x: 0, y: 12)
        .onTapGesture {
            KinoHaptics.shared.tap()
            openVodOrConfig(item)
        }
    }

    private func heroMetaLine(_ item: VodItem) -> String? {
        var parts: [String] = []
        if let type = item.typeName, !type.isEmpty { parts.append(type) }
        if let area = item.vodArea, !area.isEmpty { parts.append(area) }
        if let actor = item.vodActor, !actor.isEmpty { parts.append(actor) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: - Onboarding Hero Card (When Unconfigured)

    private var onboardingHeroCard: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: KinoTheme.Radius.large, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(hex: 0x1D202A),
                            Color(hex: 0x12141B),
                            Color(hex: 0x0B0C10)
                        ],
                        startPoint: .topTrailing,
                        endPoint: .bottomLeading
                    )
                )
                .overlay(alignment: .topTrailing) {
                    RadialGradient(
                        colors: [
                            KinoTheme.Palette.amber.opacity(0.24),
                            KinoTheme.Palette.amber.opacity(0.05),
                            Color.clear
                        ],
                        center: .topTrailing,
                        startRadius: 12,
                        endRadius: 260
                    )
                }
                .overlay(alignment: .topTrailing) {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.06), lineWidth: 1)
                        .frame(width: 210, height: 210)
                        .overlay {
                            Circle()
                                .inset(by: 24)
                                .strokeBorder(KinoTheme.Palette.amber.opacity(0.14), lineWidth: 0.75)
                        }
                        .offset(x: 62, y: -56)
                }

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    KinoTelemetryBadge("OBSIDIAN CINEMA", tone: .amber, showDot: true)
                    KinoTelemetryBadge("\(container.telemetry.maxRefreshRate)Hz HDR", tone: .neutral)
                    KinoTelemetryBadge("iPHONE ↔ iPAD", tone: .online)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("沉浸私享放映室")
                        .font(KinoTheme.Typography.heroTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)

                    Text("完全脱离电脑：添加 TVBox 单仓/多仓、苹果CMS 直连或批量片源即刻观影，支持手机与平板局域网直连或云端自动同步。")
                        .font(KinoTheme.Typography.body)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 10) {
                    KinoAmberButton("添加点播源", icon: "plus.circle") {
                        showingSourceManager = true
                    }
                    KinoGlassButton("配置中心", icon: "slider.horizontal.3") {
                        showingConfigCenter = true
                    }
                    KinoGlassButton("双端同步", icon: "arrow.triangle.2.circlepath") {
                        showingSyncCenter = true
                    }
                }
                .padding(.top, 2)
            }
            .padding(20)
        }
        .frame(minHeight: horizontalSizeClass == .regular ? 236 : 220)
        .overlay {
            RoundedRectangle(cornerRadius: KinoTheme.Radius.large, style: .continuous)
                .strokeBorder(KinoTheme.Palette.glassRimGradient, lineWidth: 0.75)
        }
        .clipShape(RoundedRectangle(cornerRadius: KinoTheme.Radius.large, style: .continuous))
        .shadow(color: Color.black.opacity(0.45), radius: 22, x: 0, y: 12)
    }

    // MARK: - Live Continue Watching Strip

    @ViewBuilder
    private var continueWatchingSection: some View {
        let items = container.store.history
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                KinoSectionHeader("继续观看", badge: "\(items.count) 部记录", actionTitle: "全部历史") {
                    container.selectTab(.library)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(items.prefix(12)) { hist in
                            continueWatchingCard(hist)
                        }
                    }
                }
            }
        }
    }

    private func continueWatchingCard(_ hist: WatchHistoryItem) -> some View {
        Button {
            KinoHaptics.shared.tap()
            selectedVodForDetail = hist.asVodItem
        } label: {
            HStack(spacing: 11) {
                KinoPosterImage(urlString: hist.vodPic, cornerRadius: 8)
                    .frame(width: 62, height: 90)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        KinoTelemetryBadge(hist.routeName, tone: .amber)
                        if abs(hist.speed - 1.0) > 0.05 {
                            KinoTelemetryBadge(String(format: "%.2gx", hist.speed), tone: .neutral)
                        }
                    }

                    Text(hist.vodName)
                        .font(KinoTheme.Typography.cardTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .lineLimit(1)

                    Text("\(hist.episodeName) · \(PlayerTimeFormatter.format(hist.position)) / \(PlayerTimeFormatter.format(hist.duration))")
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .lineLimit(1)

                    // Warm amber precision progress bar
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule(style: .continuous)
                                .fill(Color.white.opacity(0.08))
                            Capsule(style: .continuous)
                                .fill(KinoTheme.Palette.amberButtonGradient)
                                .frame(width: max(10, geo.size.width * hist.progressFraction))
                                .shadow(color: KinoTheme.Palette.amber.opacity(0.6), radius: 3)
                        }
                    }
                    .frame(height: 3.5)
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(11)
            .frame(width: 266, height: 112)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.74)
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.975, triggerHaptic: false))
    }

    // MARK: - Category Filter Bar & Multi-Dimensional Filter Drawer

    private var categoryAndFilterSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        KinoFilterPill(
                            title: "推荐",
                            isSelected: selectedCategoryId == "__HOME__",
                            namespace: categoryNamespace,
                            matchID: "cinemaCategory"
                        ) {
                            selectCategory("__HOME__")
                        }

                        ForEach(categories) { cat in
                            KinoFilterPill(
                                title: cat.typeName,
                                isSelected: selectedCategoryId == cat.typeId,
                                namespace: categoryNamespace,
                                matchID: "cinemaCategory"
                            ) {
                                selectCategory(cat.typeId)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }

                if !currentFilterGroups.isEmpty {
                    Button {
                        KinoHaptics.shared.selection()
                        withAnimation(KinoTheme.Motion.standard) {
                            showFilterPanel.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "line.3.horizontal.decrease")
                                .font(.system(size: 12, weight: .semibold))
                            if !activeFilters.isEmpty {
                                Text("\(activeFilters.count)")
                                    .font(KinoTheme.Typography.micro)
                            }
                        }
                        .foregroundStyle(
                            (!activeFilters.isEmpty || showFilterPanel)
                                ? KinoTheme.Palette.amberBright
                                : KinoTheme.Palette.textSecondary
                        )
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .kinoGlassCard(
                            cornerRadius: KinoTheme.Radius.pill,
                            tintOpacity: 0.78,
                            highlighted: !activeFilters.isEmpty || showFilterPanel
                        )
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
                }
            }

            if showFilterPanel && !currentFilterGroups.isEmpty {
                filterDrawerPanel
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var filterDrawerPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(currentFilterGroups) { group in
                HStack(alignment: .center, spacing: 10) {
                    Text(group.name)
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .frame(width: 44, alignment: .leading)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(group.value) { opt in
                                let isSelected = (activeFilters[group.key] ?? "") == opt.v
                                Button {
                                    KinoHaptics.shared.selection()
                                    if opt.v.isEmpty || isSelected {
                                        activeFilters.removeValue(forKey: group.key)
                                    } else {
                                        activeFilters[group.key] = opt.v
                                    }
                                    Task {
                                        await loadCategoryPage(typeId: selectedCategoryId, page: 1, reset: true)
                                    }
                                } label: {
                                    Text(opt.n)
                                        .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                                        .foregroundStyle(isSelected ? Color(hex: 0x0B0C10) : KinoTheme.Palette.textSecondary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background {
                                            Capsule(style: .continuous)
                                                .fill(
                                                    isSelected
                                                        ? AnyShapeStyle(KinoTheme.Palette.amberButtonGradient)
                                                        : AnyShapeStyle(KinoTheme.Palette.surfaceElevated)
                                                )
                                        }
                                }
                                .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.78)
    }

    // MARK: - Adaptive Poster Grid

    private var posterContentSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            let sectionTitle = selectedCategoryId == "__HOME__"
                ? "最新片库"
                : (categories.first(where: { $0.typeId == selectedCategoryId })?.typeName ?? "分类片库")

            KinoSectionHeader(
                sectionTitle,
                subtitle: errorMessage != nil ? nil : (fromCacheBadge ? "SWR 缓存秒开 · 后台同步中" : "\(displayedItems.count) 部影片"),
                badge: fromCacheBadge ? "SWR" : (selectedCategoryId != "__HOME__" ? "P\(currentPage)/\(max(totalPages, currentPage))" : nil),
                actionTitle: "刷新"
            ) {
                Task { await reloadActiveSite(forceRefresh: true) }
            }

            if let errorMessage, displayedItems.isEmpty {
                errorStateCard(message: errorMessage)
            } else if isLoading && displayedItems.isEmpty {
                skeletonGrid
            } else if displayedItems.isEmpty {
                emptyResultsCard
            } else {
                LazyVGrid(columns: gridColumns, spacing: 14) {
                    ForEach(Array(displayedItems.enumerated()), id: \.element.id) { index, vod in
                        posterCard(vod)
                            .onAppear {
                                if selectedCategoryId != "__HOME__",
                                   index >= displayedItems.count - 4,
                                   !isLoadingMore,
                                   currentPage < totalPages {
                                    Task {
                                        await loadCategoryPage(typeId: selectedCategoryId, page: currentPage + 1, reset: false)
                                    }
                                }
                            }
                    }
                }

                if isLoadingMore {
                    HStack {
                        Spacer()
                        ProgressView()
                            .tint(KinoTheme.Palette.amber)
                        Text("加载更多...")
                            .font(KinoTheme.Typography.meta)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                        Spacer()
                    }
                    .padding(.vertical, 12)
                }
            }
        }
    }

    private func openVodOrConfig(_ vod: VodItem) {
        if vod.vodId.lowercased().hasPrefix("msearch:") {
            container.triggerVodSearch(keyword: vod.vodName)
            return
        }
        if let active = container.activeSite,
           (CatPawBundleHelper.isConfigCenterSite(active)
            || vod.vodId.lowercased().contains("config-center")
            || CatPawBundleHelper.extractLocalWebsiteURL(from: vod.vodContent) != nil) {
            let direct = CatPawBundleHelper.extractLocalWebsiteURL(from: vod.vodContent) ?? detectedCatPawWebsiteURL
            let bundle = active.baseUrl.flatMap(URL.init(string:))
            catPawWebsiteTarget = CatPawWebsiteTarget(
                title: active.name,
                bundleURL: bundle,
                directURL: direct
            )
            return
        }
        selectedVodForDetail = vod
    }

    private func catPawConfigBannerCard(site: SiteConfig, directURL: URL?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                KinoTelemetryBadge("CATPAWOPEN 内置配置中心", tone: .amber, showDot: true)
                Spacer()
                KinoTelemetryBadge("/website", tone: .online)
            }
            Text("当前站点为猫源自带「配置中心」，点击下方按钮即可在本机直接打开完整网页配置界面（网盘扫码登录、Token、弹幕、优先线路），所有设置自动保存。")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            KinoAmberButton("立即打开猫源配置页面", icon: "globe") {
                catPawWebsiteTarget = CatPawWebsiteTarget(
                    title: site.name,
                    bundleURL: site.baseUrl.flatMap(URL.init(string:)),
                    directURL: directURL
                )
            }
            .frame(maxWidth: .infinity)
        }
        .padding(15)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.86, highlighted: true)
    }

    private func posterCard(_ vod: VodItem) -> some View {
        Button {
            KinoHaptics.shared.tap()
            openVodOrConfig(vod)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    KinoPosterImage(urlString: vod.vodPic, cornerRadius: KinoTheme.Radius.small)
                        .aspectRatio(2 / 3, contentMode: .fit)

                    if let remarks = vod.vodRemarks, !remarks.isEmpty {
                        Text(remarks)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.72), in: Capsule(style: .continuous))
                            .padding(5)
                    }
                }

                Text(vod.vodName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .lineLimit(1)

                if let meta = vod.vodYear ?? vod.typeName ?? vod.vodArea, !meta.isEmpty {
                    Text(meta)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                        .lineLimit(1)
                }
            }
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
    }

    private var skeletonGrid: some View {
        LazyVGrid(columns: gridColumns, spacing: 14) {
            ForEach(0..<(horizontalSizeClass == .regular ? 10 : 6), id: \.self) { _ in
                VStack(alignment: .leading, spacing: 7) {
                    RoundedRectangle(cornerRadius: KinoTheme.Radius.small, style: .continuous)
                        .fill(KinoTheme.Palette.surfaceElevated)
                        .aspectRatio(2 / 3, contentMode: .fit)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                        .frame(height: 11)
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Color.white.opacity(0.04))
                        .frame(width: 48, height: 8)
                }
            }
        }
    }

    private var loopbackCatVodAlertStrip: some View {
        HStack(spacing: 10) {
            Image(systemName: "trash.slash.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(KinoTheme.Palette.amberBright)

            VStack(alignment: .leading, spacing: 2) {
                Text("旧版电脑端 127.0.0.1 订阅已不可用")
                    .font(KinoTheme.Typography.metaMedium)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Text("手机与平板无需电脑端，建议一键移除后添加移动端直连片源")
                    .font(KinoTheme.Typography.micro)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
            }

            Spacer(minLength: 6)

            Button {
                KinoHaptics.shared.success()
                _ = container.store.removeAllLoopbackCatVodSubscriptions()
            } label: {
                Text("一键移除")
                    .font(KinoTheme.Typography.metaMedium)
                    .foregroundStyle(Color(hex: 0x0B0C10))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(KinoTheme.Palette.amberButtonGradient, in: Capsule(style: .continuous))
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.84, highlighted: true)
    }

    private func errorStateCard(message: String) -> some View {
        let isLoopbackError = message.contains("127.0.0.1") || message.contains("CatVod")
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(KinoTheme.Palette.amber)
                Text("站点加载受阻")
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
            }
            Text(message)
                .font(KinoTheme.Typography.body)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                if isLoopbackError {
                    KinoAmberButton("清理并添加直连源", icon: "plus.circle") {
                        _ = container.store.removeAllLoopbackCatVodSubscriptions()
                        showingSourceManager = true
                    }
                    KinoGlassButton("切换站点", icon: "arrow.left.arrow.right") {
                        showingSitePicker = true
                    }
                } else {
                    KinoAmberButton("强制重试", icon: "arrow.clockwise") {
                        Task { await reloadActiveSite(forceRefresh: true) }
                    }
                    KinoGlassButton("切换站点", icon: "arrow.left.arrow.right") {
                        showingSitePicker = true
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.78)
    }

    private var emptyResultsCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "film.stack")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(KinoTheme.Palette.textTertiary)
            Text("当前分类暂无片源")
                .font(KinoTheme.Typography.cardTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
            Text("可以尝试切换上方分类、重置筛选条件，或切换到其他点播站点。")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.65)
    }

    private var emptySiteGuidanceCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            KinoSectionHeader("快速上手纯移动端影院", badge: "脱离电脑")

            VStack(spacing: 10) {
                guideStepRow(num: "01", title: "添加本地直连 / 网盘点播源", detail: "支持 TVBox 单仓/多仓/加密源、玩偶等网盘站、苹果CMS、T4 与 JS 源") {
                    showingSourceManager = true
                }
                guideStepRow(num: "02", title: "在配置中心挂载本地网盘", detail: "填入夸克 / UC / 阿里云盘 / 115 凭证，或挂载 Alist / WebDAV 片库") {
                    showingConfigCenter = true
                }
                guideStepRow(num: "03", title: "手机 ↔ 平板一键同步", detail: "同 Wi-Fi 免账号局域网直连或云端同步，网盘挂载与订阅一并同步到平板") {
                    showingSyncCenter = true
                }
            }
        }
    }

    private func guideStepRow(num: String, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(num)
                    .font(KinoTheme.Typography.telemetry)
                    .foregroundStyle(KinoTheme.Palette.amberBright)
                    .frame(width: 34, height: 34)
                    .background(KinoTheme.Palette.amberGlow, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(KinoTheme.Palette.amberStroke, lineWidth: 0.6)
                    }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(KinoTheme.Typography.cardTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Text(detail)
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
            }
            .padding(14)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.985))
    }

    // MARK: - Data Loading Logic (SWR Cache + Silent Revalidate)

    private func selectCategory(_ typeId: String) {
        withAnimation(KinoTheme.Motion.pillGlide) {
            selectedCategoryId = typeId
            activeFilters = [:]
            showFilterPanel = false
        }
        if typeId != "__HOME__" {
            Task {
                await loadCategoryPage(typeId: typeId, page: 1, reset: true)
            }
        }
    }

    private func reloadActiveSite(forceRefresh: Bool) async {
        guard let site = container.activeSite else {
            loadedSiteId = nil
            categories = []
            filtersByType = [:]
            homeItems = []
            categoryItems = []
            errorMessage = nil
            return
        }

        let switchedSite = loadedSiteId != site.id
        loadedSiteId = site.id
        selectedCategoryId = "__HOME__"
        activeFilters = [:]
        showFilterPanel = false
        errorMessage = nil
        heroIndex = 0

        // Step 1: Instant SWR cached display if available; otherwise clear stale items from any previously selected site
        if !forceRefresh, let cached = await container.tvboxClient.cachedHome(for: site.id) {
            categories = cached.categories
            filtersByType = cached.filters
            homeItems = cached.list
            categoryItems = []
            fromCacheBadge = true
            isRefreshingSWR = true
            isLoading = false
        } else {
            if switchedSite || homeItems.isEmpty {
                categories = []
                filtersByType = [:]
                homeItems = []
                categoryItems = []
            }
            isLoading = true
            fromCacheBadge = false
            isRefreshingSWR = false
        }

        // Step 2: Background / foreground live fetch
        do {
            let live = try await container.tvboxClient.fetchHome(site: site, forceRefresh: forceRefresh)
            guard container.activeSite?.id == site.id else { return }
            categories = live.categories
            filtersByType = live.filters
            homeItems = live.list
            fromCacheBadge = false
            isLoading = false
            isRefreshingSWR = false

            // Some TVBox/CatVod sites only return categories on `home` and expect first category fetch
            if live.list.isEmpty, let firstCat = live.categories.first {
                selectedCategoryId = firstCat.typeId
                await loadCategoryPage(typeId: firstCat.typeId, page: 1, reset: true)
            }
        } catch {
            guard container.activeSite?.id == site.id else { return }
            isLoading = false
            isRefreshingSWR = false
            if homeItems.isEmpty {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func loadCategoryPage(typeId: String, page: Int, reset: Bool) async {
        guard let site = container.activeSite else { return }
        if reset {
            isLoading = true
            errorMessage = nil
        } else {
            isLoadingMore = true
        }

        do {
            let res = try await container.tvboxClient.fetchCategory(
                site: site,
                typeId: typeId,
                page: page,
                filters: activeFilters
            )
            guard container.activeSite?.id == site.id && selectedCategoryId == typeId else { return }
            if reset {
                categoryItems = res.list
            } else {
                let existingIds = Set(categoryItems.map(\.id))
                let deduped = res.list.filter { !existingIds.contains($0.id) }
                categoryItems.append(contentsOf: deduped)
            }
            currentPage = res.page
            totalPages = max(res.pagecount, res.page)
            isLoading = false
            isLoadingMore = false
        } catch {
            guard container.activeSite?.id == site.id else { return }
            isLoading = false
            isLoadingMore = false
            if reset {
                errorMessage = error.localizedDescription
            }
        }
    }
}

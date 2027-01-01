import SwiftUI

/// Cinema (影院) root view featuring:
/// - Dedicated value-based `NavigationStack(path:)` (eliminates stale detail navigation re-triggers)
/// - Unified 4K / multi-source aggregation mode ("全部聚合") + single-site browsing mode
/// - Continue Watching strip synced with `LocalStore.history`
/// - Dynamic Category pills + collapsible multi-dimensional Filter drawer
/// - Adaptive poster grid with infinite scroll pagination
struct CinemaView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.kinoGlassTheme) private var glassTheme
    @Environment(\.kinoAccentPalette) private var accentPalette
    @EnvironmentObject private var container: AppContainer
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dismiss) private var dismiss

    var popToRootTrigger: Int = 0
    var isEmbedded: Bool = false
    var onOpenDetail: ((VodDetailRoute) -> Void)? = nil

    @Namespace private var localPosters
    var parentPosters: Namespace.ID? = nil
    private var posters: Namespace.ID { parentPosters ?? localPosters }
    @State private var navPath: [VodDetailRoute] = []

    // Single-site state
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

    // Aggregated multi-source state
    @State private var aggregatedItems: [AggregatedVodItem] = []
    @State private var selectedAggSourceFilterId: String = "__ALL__"
    @State private var selectedAggGenreTag: String = "全部"

    private static let aggregatedGenreTags: [String] = ["全部", "电影", "剧集", "动漫", "综艺", "纪录片"]

    @State private var isLoading: Bool = false
    @State private var isRefreshingSWR: Bool = false
    @State private var isLoadingMore: Bool = false
    @State private var homeRequest = UUID()
    @State private var pageRequest = UUID()
    @State private var pageError: String?
    @State private var refreshNotice: String?
    @State private var errorMessage: String?
    @State private var loadedKey: String?

    @State private var showingSitePicker: Bool = false
    @State private var showingSourceManager: Bool = false
    @State private var showingSyncCenter: Bool = false
    @State private var showingConfigCenter: Bool = false
    @State private var catPawWebsiteTarget: CatPawWebsiteTarget?
    @State private var viewportWidth: CGFloat = 393

    private struct CatPawWebsiteTarget: Identifiable {
        let id = UUID()
        let title: String
        let bundleURL: URL?
        let directURL: URL?
    }

    @Namespace private var categoryNamespace

    private var allVisibleSites: [SiteConfig] {
        container.store.mergedSites(includeHidden: false)
    }

    private var prioritizedSites: [SiteConfig] {
        VodSourceAggregator.prioritizedAggregationSites(from: allVisibleSites, limit: 10)
    }

    private var isAggregatedActive: Bool {
        container.isCinemaAggregatedMode && prioritizedSites.count > 1
    }

    private var effectiveContentWidth: CGFloat {
        let hPad = KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular)
        let capped = horizontalSizeClass == .regular ? min(viewportWidth, 1320) : viewportWidth
        return max(280, capped - hPad * 2)
    }

    private var gridColumns: [GridItem] {
        let count = KinoLayoutMetrics.posterColumnCount(forWidth: effectiveContentWidth)
        return KinoLayoutMetrics.gridColumns(count: count, spacing: horizontalSizeClass == .regular ? 14 : 12)
    }

    private var displayedSingleSiteItems: [VodItem] {
        selectedCategoryId == "__HOME__" ? homeItems : categoryItems
    }

    private var displayedAggregatedItems: [AggregatedVodItem] {
        var list: [AggregatedVodItem]
        if selectedAggSourceFilterId == "__ALL__" {
            list = aggregatedItems
        } else {
            list = aggregatedItems.filter { entry in
                entry.sources.contains(where: { $0.siteId == selectedAggSourceFilterId })
            }
        }
        guard selectedAggGenreTag != "全部" else { return list }
        let matched = list.filter { entry in
            let meta = ((entry.primary.typeName ?? "") + " " + (entry.primary.vodRemarks ?? "")).lowercased()
            switch selectedAggGenreTag {
            case "电影": return meta.contains("电影") || meta.contains("片") && !meta.contains("纪录")
            case "剧集": return meta.contains("剧") || meta.contains("连续") || meta.contains("集")
            case "动漫": return meta.contains("动漫") || meta.contains("番") || meta.contains("动画")
            case "综艺": return meta.contains("综艺") || meta.contains("真人秀")
            case "纪录片": return meta.contains("纪录")
            default: return true
            }
        }
        return matched.isEmpty ? list : matched
    }

    private var currentFilterGroups: [FilterGroup] {
        guard !isAggregatedActive, selectedCategoryId != "__HOME__" else { return [] }
        return filtersByType[selectedCategoryId] ?? []
    }

    private var heroCandidates: [VodDetailRoute] {
        if isAggregatedActive {
            let withPic = aggregatedItems.filter { !$0.primary.vodPic.isEmpty }
            return Array((withPic.isEmpty ? aggregatedItems : withPic).prefix(5)).map {
                VodDetailRoute(item: $0.primary, initialAlternatives: $0.sources)
            }
        } else {
            let withPic = homeItems.filter { !$0.vodPic.isEmpty }
            return Array((withPic.isEmpty ? homeItems : withPic).prefix(5)).map {
                VodDetailRoute(item: $0)
            }
        }
    }

    private var detectedCatPawWebsiteURL: URL? {
        guard !isAggregatedActive else { return nil }
        for cat in categories {
            if let url = CatPawBundleHelper.extractLocalWebsiteURL(from: cat.typeName) {
                return url
            }
        }
        for item in displayedSingleSiteItems {
            if let url = CatPawBundleHelper.extractLocalWebsiteURL(from: item.vodContent)
                ?? CatPawBundleHelper.extractLocalWebsiteURL(from: item.vodRemarks) {
                return url
            }
        }
        return nil
    }

    private var reloadTaskID: String {
        if isAggregatedActive {
            let ids = prioritizedSites.map(\.id).joined(separator: ",")
            return "AGG|\(ids)"
        }
        return "SITE|\(container.activeSite?.id ?? "")|\(container.activeSite?.baseUrl ?? "")"
    }

    var body: some View {
        Group {
            if isEmbedded {
                cinemaScrollBody
            } else {
                NavigationStack(path: $navPath) {
                    cinemaScrollBody
                        .navigationDestination(for: VodDetailRoute.self) { route in
                            VodDetailView(item: route.item, initialAlternatives: route.initialAlternatives)
                                .kinoPosterDestination(route.posterSource, in: posters, reduced: reduceMotion)
                        }
                }
            }
        }
        .onChange(of: popToRootTrigger) { _ in
            if !navPath.isEmpty {
                navPath.removeAll()
            }
        }
        .onAppear {
            if !isEmbedded {
                container.setTabNavigationDepth(navPath.count, for: .cinema)
            }
        }
        .onChange(of: navPath) { newPath in
            if !isEmbedded {
                container.setTabNavigationDepth(newPath.count, for: .cinema)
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
            .environment(\.kinoGlassTheme, container.glassTheme)
        }
        .sheet(isPresented: $showingSourceManager) {
            SourceManagerSheet()
                .environmentObject(container)
                .environment(\.kinoGlassTheme, container.glassTheme)
        }
        .sheet(isPresented: $showingSyncCenter) {
            SyncAndBackupSheet()
                .environmentObject(container)
                .environment(\.kinoGlassTheme, container.glassTheme)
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
            .environment(\.kinoGlassTheme, container.glassTheme)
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
        .task(id: reloadTaskID) {
            await reloadContent(forceRefresh: false)
        }
    }

    // MARK: - Extracted Cinema Scroll Body (Supports Standalone Tab & Embedded Push)

    private var cinemaScrollBody: some View {
        let visibleSites = allVisibleSites
        let prioritized = VodSourceAggregator.prioritizedAggregationSites(from: visibleSites, limit: 10)
        let aggregatedActive = container.isCinemaAggregatedMode && prioritized.count > 1
        let catPawURL = aggregatedActive ? nil : detectedCatPawWebsiteURL
        let hPad = KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular)

        return ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: KinoTheme.Spacing.lg) {
                topBar(allSites: visibleSites, aggregatedActive: aggregatedActive)

                if !aggregatedActive,
                   let active = container.activeSite,
                   CatPawBundleHelper.isConfigCenterSite(active) || catPawURL != nil {
                    catPawConfigBannerCard(site: active, directURL: catPawURL)
                }

                if !container.store.localLoopbackCatVodSubscriptions.isEmpty,
                   let active = container.activeSite,
                   active.subscriptionType == .catvod,
                   LocalStore.isLoopbackAddress(active.baseUrl) {
                    loopbackCatVodAlertStrip
                }

                if container.activeSite == nil && prioritized.isEmpty {
                    emptySiteCard
                } else if !heroCandidates.isEmpty {
                    heroSpotlightCarousel
                }

                if let notice = refreshNotice {
                    Button {
                        Task { await reloadContent(forceRefresh: true) }
                    } label: {
                        Label(notice, systemImage: "arrow.clockwise")
                            .font(.footnote).frame(maxWidth: .infinity, minHeight: 44)
                    }
                }

                continueWatchingSection

                if container.activeSite != nil || !prioritized.isEmpty {
                    if aggregatedActive {
                        aggregatedSourceFilterBar(sites: prioritized)
                        aggregatedPosterSection
                    } else {
                        categoryAndFilterSection
                        singleSitePosterSection
                    }
                }
            }
            .frame(maxWidth: 1320, alignment: .leading)
            .padding(.horizontal, hPad)
            .padding(.top, 10)
            .kinoDockClearance(sidebar: 52, extra: 26)
            .frame(maxWidth: .infinity)
        }
        .kinoSoftScrollEdge()
        .kinoPageEntrance(offsetY: 8)
        .readViewportWidth($viewportWidth)
        .refreshable {
            // Run in an unstructured Task: SwiftUI cancels the refresh gesture's own task as soon as a state change
            // re-renders the ScrollView, which aborted the requests (URLError -999) and made pull-to-refresh look dead.
            await Task { @MainActor in
                await reloadContent(forceRefresh: true)
            }.value
        }
        .background(ObsidianBackdrop())
        .kinoRestoreNavigationPop(showNavigationBar: false)
    }

    private func pushVodDetail(_ route: VodDetailRoute) {
        if let onOpenDetail {
            onOpenDetail(route)
        } else {
            navPath.append(route)
        }
    }

    // MARK: - Minimal Top Bar

    private func topBar(allSites: [SiteConfig], aggregatedActive: Bool) -> some View {
        let mountedCount = container.store.cloudDriveConfig.totalMountedCount
        let sourceLabel = aggregatedActive ? "全部聚合" : (container.activeSite?.name ?? "添加片源")
        return HStack(spacing: 10) {
            if isEmbedded {
                Button {
                    KinoHaptics.shared.tap()
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .frame(width: 34, height: 34)
                        .kinoLiquidGlass(interactive: true, in: Circle())
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
            } else if horizontalSizeClass != .regular {
                KinoBrandMark(size: 30)
            }

            Text("影院")
                .font(KinoTheme.Typography.pageTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)

            Spacer(minLength: 6)

            // Config Center button (liveBlur: false inside ScrollView for locked 120Hz scrolling)
            Button {
                KinoHaptics.shared.tap()
                showingConfigCenter = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.amberBright)
                    Text(mountedCount > 0 ? "配置(\(mountedCount))" : "配置")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.72, highlighted: mountedCount == 0, liveBlur: true)
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
            .accessibilityLabel("打开配置中心")

            // Source / Aggregation switcher capsule
            Button {
                KinoHaptics.shared.tap()
                let hasAnySites = !allSites.isEmpty
                    || container.store.document.cachedSites.values.contains(where: { !$0.isEmpty })
                if !hasAnySites {
                    showingSourceManager = true
                } else {
                    showingSitePicker = true
                }
            } label: {
                HStack(spacing: 6) {
                    if isRefreshingSWR || isLoading {
                        KinoIrisLoader()
                            .scaleEffect(0.65)
                            .tint(KinoTheme.Palette.amber)
                    } else if aggregatedActive {
                        Image(systemName: "square.stack.3d.up.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                    } else {
                        Circle()
                            .fill(container.activeSite != nil ? KinoTheme.Palette.onlineGreen : KinoTheme.Palette.amber)
                            .frame(width: 6, height: 6)
                    }
                    Text(sourceLabel)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.72, highlighted: aggregatedActive, liveBlur: true)
            }
            .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
        }
    }

    // MARK: - Full-Bleed Swipeable Cinema Premiere Hero Carousel

    private var heroSpotlightCarousel: some View {
        let candidates = heroCandidates
        let isRegularWide = horizontalSizeClass == .regular && effectiveContentWidth >= 600
        let cardHeight: CGFloat = isRegularWide
            ? min(376, max(276, (effectiveContentWidth * 0.31).rounded()))
            : 326

        return VStack(spacing: 0) {
            TabView(selection: $heroIndex) {
                ForEach(KinoIndexed(candidates), id: \.element.item.id) { idx, route in
                    premiereHeroSlide(route: route, height: cardHeight, isRegularWide: isRegularWide)
                        .tag(idx)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: cardHeight)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.22),
                                Color.white.opacity(0.06),
                                Color.white.opacity(0.03),
                                Color.white.opacity(0.10)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
            }

            if candidates.count > 1 {
                HStack(spacing: 0) {
                    ForEach(candidates.indices, id: \.self) { idx in
                        let current = heroIndex == idx
                        Button {
                            guard !current else { return }
                            KinoHaptics.shared.selection()
                            withAnimation(reduceMotion ? nil : KinoTheme.Motion.glide) { heroIndex = idx }
                        } label: {
                            Capsule()
                                .fill(current ? accentPalette.bright : KinoTheme.Palette.textSecondary.opacity(0.38))
                                .frame(width: current ? 22 : 6, height: 6)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                        .accessibilityLabel("第 \(idx + 1) 张，\(candidates[idx].item.vodName)")
                        .accessibilityAddTraits(current ? .isSelected : [])
                    }
                }
                .animation(reduceMotion ? nil : KinoTheme.Motion.glide, value: heroIndex)
                .frame(maxWidth: .infinity)
            }
        }
        .onChange(of: candidates.count) { count in
            if heroIndex >= count { heroIndex = 0 }
        }
    }

    @ViewBuilder
    private func premiereHeroSlide(route: VodDetailRoute, height: CGFloat, isRegularWide: Bool) -> some View {
        let item = route.item
        let isConfigEntry = !isAggregatedActive
            && (container.activeSite.map(CatPawBundleHelper.isConfigCenterSite) == true
                || item.vodId.lowercased().contains("config-center"))

        if isRegularWide {
            // iPad widescreen split premiere showcase: blurred ambient backdrop + crisp 2:3 framed poster + editorial copy
            let posterHeight = max(190, height - 44)
            let posterWidth = (posterHeight * 2 / 3).rounded()
            ZStack(alignment: .leading) {
                KinoAmbientArtwork(urlString: item.vodPic, blurRadius: 26, opacity: 0.72)
                    .frame(maxWidth: .infinity, maxHeight: height)

                LinearGradient(
                    stops: [
                        .init(color: Color(hex: 0x050608).opacity(0.68), location: 0.0),
                        .init(color: Color(hex: 0x050608).opacity(0.46), location: 0.45),
                        .init(color: Color(hex: 0x050608).opacity(0.86), location: 1.0)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .allowsHitTesting(false)

                HStack(alignment: .center, spacing: 26) {
                    KinoPosterImage(
                        urlString: item.vodPic,
                        cornerRadius: 14,
                        maxPixelSize: 640,
                        showBorder: true
                    )
                    .frame(width: posterWidth, height: posterHeight)
                    .shadow(color: Color.black.opacity(0.48), radius: 18, x: 0, y: 10)

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            if route.initialAlternatives.count > 1 {
                                Text("\(route.initialAlternatives.count) 源")
                                    .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                                    .foregroundStyle(Color(hex: 0x0A0B0E))
                                    .padding(.horizontal, 8.5)
                                    .padding(.vertical, 4)
                                    .background(KinoTheme.Palette.amberButtonGradient, in: Capsule(style: .continuous))
                            }
                            if let remarks = item.vodRemarks, !remarks.isEmpty {
                                Text(remarks)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(Color.white)
                                    .lineLimit(1)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Color.black.opacity(0.62), in: Capsule()).environment(\.colorScheme, .dark)
                                    .overlay {
                                        Capsule(style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
                                    }
                            }
                            if let year = item.vodYear, !year.isEmpty {
                                Text(year)
                                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                    .foregroundStyle(Color.white.opacity(0.90))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.black.opacity(0.62), in: Capsule()).environment(\.colorScheme, .dark)
                            }
                        }

                        Text(item.vodName)
                            .font(KinoTheme.Typography.editorialTitle(size: 28, weight: .bold))
                            .tracking(0.2)
                            .foregroundStyle(KinoTheme.Palette.onMediaPrimary)
                            .lineLimit(2)

                        if let subtitle = heroMetaLine(item) {
                            Text(subtitle)
                                .font(.system(size: 13, weight: .regular))
                                .foregroundStyle(KinoTheme.Palette.onMediaSecondary)
                                .lineLimit(1)
                        }

                        if let blurb = item.vodContent?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !blurb.isEmpty,
                           blurb != "暂无剧情简介" {
                            Text(blurb)
                                .font(.system(size: 12.5))
                                .foregroundStyle(KinoTheme.Palette.onMediaSecondary.opacity(0.88))
                                .lineLimit(2)
                                .lineSpacing(3)
                        }

                        HStack(spacing: 10) {
                            KinoAmberButton(
                                isConfigEntry ? "打开配置" : "立即观看",
                                icon: "play.fill"
                            ) {
                                openVodOrConfig(item, alternatives: route.initialAlternatives)
                            }

                            Button {
                                KinoHaptics.shared.tap()
                                openVodOrConfig(item, alternatives: route.initialAlternatives)
                            } label: {
                                Text("查看详情")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(KinoTheme.Palette.onMediaPrimary)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .background(Color.white.opacity(0.14), in: Capsule(style: .continuous))
                                    .overlay {
                                        Capsule(style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.6)
                                    }
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
                        }
                        .padding(.top, 4)
                    }
                    .frame(maxWidth: 560, alignment: .leading)

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 22)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                KinoHaptics.shared.tap()
                openVodOrConfig(item, alternatives: route.initialAlternatives)
            }
        } else {
            ZStack(alignment: .bottomLeading) {
                // Crisp full-bleed movie artwork (downsampled to 960px off-main-thread — zero live blur jank!)
                KinoPosterImage(
                    urlString: item.vodPic,
                    cornerRadius: 0,
                    maxPixelSize: 960,
                    showBorder: false
                )
                .frame(maxWidth: .infinity, maxHeight: height)

                // Cinematic top + bottom editorial scrim blending seamlessly into Obsidian canvas
                LinearGradient(
                    stops: [
                        .init(color: Color(hex: 0x050608).opacity(0.32), location: 0.0),
                        .init(color: Color.clear, location: 0.28),
                        .init(color: Color(hex: 0x050608).opacity(0.55), location: 0.58),
                        .init(color: Color(hex: 0x050608).opacity(0.95), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)

                // Subtle warm projector rim glow at bottom-left corner
                RadialGradient(
                    colors: [KinoTheme.Palette.amber.opacity(0.14), Color.clear],
                    center: .bottomLeading,
                    startRadius: 10,
                    endRadius: 240
                )
                .allowsHitTesting(false)

                // Top-left floating editorial badges
                VStack {
                    HStack(spacing: 6) {
                        if route.initialAlternatives.count > 1 {
                            Text("\(route.initialAlternatives.count) 源")
                                .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(Color(hex: 0x0A0B0E))
                                .padding(.horizontal, 8.5)
                                .padding(.vertical, 4)
                                .background(KinoTheme.Palette.amberButtonGradient, in: Capsule(style: .continuous))
                        }
                        if let remarks = item.vodRemarks, !remarks.isEmpty {
                            Text(remarks)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Color.white)
                                .lineLimit(1)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Color.black.opacity(0.62), in: Capsule()).environment(\.colorScheme, .dark)
                                .overlay {
                                    Capsule(style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
                                }
                        }
                        if let year = item.vodYear, !year.isEmpty {
                            Text(year)
                                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(Color.white.opacity(0.90))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.black.opacity(0.62), in: Capsule()).environment(\.colorScheme, .dark)
                        }
                        Spacer()
                    }
                    .padding(16)
                    Spacer()
                }
                .allowsHitTesting(false)

                // Bottom editorial title & primary CTA (always high-contrast on dark scrim even in Warm Paper)
                VStack(alignment: .leading, spacing: 8) {
                    Text(item.vodName)
                        .font(KinoTheme.Typography.editorialTitle(size: 23, weight: .bold))
                        .tracking(0.2)
                        .foregroundStyle(KinoTheme.Palette.onMediaPrimary)
                        .lineLimit(2)

                    if let subtitle = heroMetaLine(item) {
                        Text(subtitle)
                            .font(.system(size: 12.5, weight: .regular))
                            .foregroundStyle(KinoTheme.Palette.onMediaSecondary)
                            .lineLimit(1)
                    }

                    HStack(spacing: 10) {
                        KinoAmberButton(
                            isConfigEntry ? "打开配置" : "立即观看",
                            icon: "play.fill"
                        ) {
                            openVodOrConfig(item, alternatives: route.initialAlternatives)
                        }

                        Button {
                            KinoHaptics.shared.tap()
                            openVodOrConfig(item, alternatives: route.initialAlternatives)
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                                .frame(width: 38, height: 38)
                                .kinoLiquidGlass(interactive: true, in: Circle())
                                .overlay {
                                    Circle().strokeBorder(Color.white.opacity(0.20), lineWidth: 0.6)
                                }
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.92, triggerHaptic: false))
                    }
                    .padding(.top, 4)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 18)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                KinoHaptics.shared.tap()
                openVodOrConfig(item, alternatives: route.initialAlternatives)
            }
        }
    }

    private func heroMetaLine(_ item: VodItem) -> String? {
        var parts: [String] = []
        if let type = item.typeName, !type.isEmpty { parts.append(type) }
        if let area = item.vodArea, !area.isEmpty { parts.append(area) }
        if let actor = item.vodActor, !actor.isEmpty { parts.append(actor) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: - Clean Empty State Card

    private var emptySiteCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("尚未添加片源")
                .font(KinoTheme.Typography.sectionTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)

            HStack(spacing: 10) {
                KinoAmberButton("添加点播源", icon: "plus.circle") {
                    showingSourceManager = true
                }
                KinoGlassButton("配置中心", icon: "slider.horizontal.3") {
                    showingConfigCenter = true
                }
                KinoGlassButton("同步", icon: "arrow.triangle.2.circlepath") {
                    showingSyncCenter = true
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.70)
    }

    // MARK: - Live Continue Watching Strip

    @ViewBuilder
    private var continueWatchingSection: some View {
        let items = container.store.history
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                KinoSectionHeader("继续观看", actionTitle: "全部") {
                    container.selectTab(.library)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(items.prefix(12)) { hist in
                            continueWatchingCard(hist)
                        }
                    }
                }
            }
        }
    }

    private func continueWatchingCard(_ hist: WatchHistoryItem) -> some View {
        let cardWidth: CGFloat = horizontalSizeClass == .regular
            ? min(308, max(232, ((effectiveContentWidth - 24) / 3.35).rounded()))
            : 212
        let cardHeight: CGFloat = horizontalSizeClass == .regular
            ? (cardWidth * 9 / 16).rounded()
            : 122

        return Button {
            KinoHaptics.shared.tap()
            pushVodDetail(VodDetailRoute(item: hist.asVodItem))
        } label: {
            ZStack(alignment: .bottomLeading) {
                KinoPosterImage(
                    urlString: hist.vodPic,
                    cornerRadius: 0,
                    maxPixelSize: 480,
                    showBorder: false
                )
                .frame(width: cardWidth, height: cardHeight)

                // Deep editorial scrim for sharp text contrast
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.12), location: 0.0),
                        .init(color: Color(hex: 0x06070A).opacity(0.50), location: 0.48),
                        .init(color: Color(hex: 0x06070A).opacity(0.94), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // Top badges & crisp play glyph
                VStack {
                    HStack {
                        if abs(hist.speed - 1.0) > 0.05 {
                            Text(String(format: "%.2gx", hist.speed))
                                .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(KinoTheme.Palette.amberBright)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 3)
                                .background(Color.black.opacity(0.62), in: Capsule()).environment(\.colorScheme, .dark)
                        }
                        Spacer()
                        Image(systemName: "play.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .kinoLiquidGlass(tint: .black.opacity(0.18), interactive: true, in: Circle())
                            .environment(\.colorScheme, .dark)
                    }
                    .padding(10)
                    Spacer()
                }

                // Bottom title, remaining-time mono metadata & 3pt accent progress line
                let remainingMins = max(1, Int(ceil(max(0, hist.duration - hist.position) / 60.0)))
                let timeCaption = hist.duration > 60
                    ? "\(hist.episodeName) · 剩 \(remainingMins) 分钟"
                    : "\(hist.episodeName) · \(PlayerTimeFormatter.format(hist.position))"

                VStack(alignment: .leading, spacing: 5) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(hist.vodName)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(KinoTheme.Palette.onMediaPrimary)
                            .lineLimit(1)

                        Text(timeCaption)
                            .font(.system(size: 11, weight: .medium, design: .monospaced).monospacedDigit())
                            .foregroundStyle(KinoTheme.Palette.onMediaSecondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 11)

                    ZStack(alignment: .leading) {
                        Rectangle()
                            .fill(Color.white.opacity(0.18))
                        Rectangle()
                            .fill(KinoTheme.Palette.accentButtonGradient(for: accentPalette))
                            .frame(width: max(12, cardWidth * hist.progressFraction))
                    }
                    .frame(height: 3)
                }
            }
            .frame(width: cardWidth, height: cardHeight)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.20), Color.white.opacity(0.05)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.6
                    )
            }
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
        .contextMenu {
            Button(role: .destructive) {
                container.store.removeHistory(id: hist.id)
            } label: {
                Label("移除观看记录", systemImage: "trash")
            }
        }
    }

    // MARK: - Aggregated Mode Source Filter & Grid

    private func aggregatedSourceFilterBar(sites: [SiteConfig]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Self.aggregatedGenreTags, id: \.self) { tag in
                        KinoFilterPill(title: tag, isSelected: selectedAggGenreTag == tag, horizontalInset: 12) {
                            withAnimation(reduceMotion ? nil : KinoTheme.Motion.control) {
                                selectedAggGenreTag = tag
                            }
                        }
                    }
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    KinoFilterPill(
                        title: "全部",
                        isSelected: selectedAggSourceFilterId == "__ALL__",
                        namespace: categoryNamespace,
                        matchID: "aggSource"
                    ) {
                        withAnimation(reduceMotion ? nil : KinoTheme.Motion.pillGlide) {
                            selectedAggSourceFilterId = "__ALL__"
                        }
                    }

                    ForEach(sites) { site in
                        KinoFilterPill(
                            title: site.name,
                            isSelected: selectedAggSourceFilterId == site.id,
                            namespace: categoryNamespace,
                            matchID: "aggSource"
                        ) {
                            withAnimation(reduceMotion ? nil : KinoTheme.Motion.pillGlide) {
                                selectedAggSourceFilterId = site.id
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var aggregatedPosterSection: some View {
        let items = displayedAggregatedItems
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("最新片库")
                    .font(KinoTheme.Typography.sectionTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Spacer()
                Button {
                    KinoHaptics.shared.tap()
                    Task { await reloadContent(forceRefresh: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.amber)
                        .frame(width: 30, height: 30)
                        .kinoGlassCard(cornerRadius: 15, tintOpacity: 0.6)
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
            }

            if isLoading && items.isEmpty {
                skeletonGrid
            } else if items.isEmpty, let errorMessage {
                errorStateCard(message: errorMessage)
            } else if items.isEmpty {
                emptyResultsCard
            } else {
                LazyVGrid(columns: gridColumns, spacing: 14) {
                    ForEach(items) { entry in
                        let displayItem: VodItem = {
                            if selectedAggSourceFilterId != "__ALL__",
                               let exact = entry.sources.first(where: { $0.siteId == selectedAggSourceFilterId }) {
                                return exact
                            }
                            return entry.primary
                        }()
                        posterCard(displayItem, sourceCount: entry.sourceCount, alternatives: entry.sources)
                    }
                }
            }
        }
    }

    // MARK: - Single-Site Category Filter Bar & Grid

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
                        withAnimation(reduceMotion ? nil : KinoTheme.Motion.standard) {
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
                            tintOpacity: 0.72,
                            highlighted: !activeFilters.isEmpty || showFilterPanel
                        )
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
                }
            }

            if showFilterPanel && !currentFilterGroups.isEmpty {
                filterDrawerPanel
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -8)))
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
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)
    }

    private var singleSitePosterSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            let sectionTitle = selectedCategoryId == "__HOME__"
                ? "最新片库"
                : (categories.first(where: { $0.typeId == selectedCategoryId })?.typeName ?? "分类片库")

            HStack {
                Text(sectionTitle)
                    .font(KinoTheme.Typography.sectionTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Spacer()
                Button {
                    KinoHaptics.shared.tap()
                    Task { await reloadContent(forceRefresh: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.amber)
                        .frame(width: 30, height: 30)
                        .kinoGlassCard(cornerRadius: 15, tintOpacity: 0.6)
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
            }

            if let errorMessage, displayedSingleSiteItems.isEmpty {
                errorStateCard(message: errorMessage)
            } else if isLoading && displayedSingleSiteItems.isEmpty {
                skeletonGrid
            } else if displayedSingleSiteItems.isEmpty {
                emptyResultsCard
            } else {
                LazyVGrid(columns: gridColumns, spacing: 14) {
                    ForEach(KinoIndexed(displayedSingleSiteItems), id: \.element.id) { index, vod in
                        posterCard(vod, sourceCount: 1, alternatives: [vod])
                            .onAppear {
                                if selectedCategoryId != "__HOME__",
                                   index >= displayedSingleSiteItems.count - 4,
                                   !isLoadingMore, !isLoading, pageError == nil,
                                   currentPage < totalPages {
                                    Task {
                                        await loadCategoryPage(typeId: selectedCategoryId, page: currentPage + 1, reset: false)
                                    }
                                }
                            }
                    }
                }

                if let pageError {
                    VStack(spacing: 8) {
                        Text(pageError).font(.footnote).foregroundStyle(KinoTheme.Palette.textSecondary)
                        Button("重新加载第 \(currentPage + 1) 页") {
                            Task { await loadCategoryPage(typeId: selectedCategoryId, page: currentPage + 1, reset: false) }
                        }
                        .buttonStyle(.bordered)
                    }.frame(maxWidth: .infinity)
                } else if isLoadingMore {
                    HStack {
                        Spacer()
                        KinoIrisLoader()
                            .tint(KinoTheme.Palette.amber)
                        Spacer()
                    }
                    .padding(.vertical, 12)
                }
            }
        }
    }

    private func openVodOrConfig(_ vod: VodItem, alternatives: [VodItem] = [], posterSource: String? = nil) {
        if vod.vodId.lowercased().hasPrefix("msearch:") {
            container.triggerVodSearch(keyword: vod.vodName)
            return
        }
        if !isAggregatedActive,
           let active = container.activeSite,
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
        var route = VodDetailRoute(item: vod, initialAlternatives: alternatives)
        route.posterSource = posterSource
        pushVodDetail(route)
    }

    private func catPawConfigBannerCard(site: SiteConfig, directURL: URL?) -> some View {
        HStack(spacing: 12) {
            Text(site.name)
                .font(KinoTheme.Typography.cardTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
            Spacer()
            KinoAmberButton("打开配置页面", icon: "globe") {
                catPawWebsiteTarget = CatPawWebsiteTarget(
                    title: site.name,
                    bundleURL: site.baseUrl.flatMap(URL.init(string:)),
                    directURL: directURL
                )
            }
        }
        .padding(14)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.78, highlighted: true)
    }

    private func posterCard(_ vod: VodItem, sourceCount: Int, alternatives: [VodItem]) -> some View {
        let hasTopBadges = sourceCount > 1 || !(vod.vodRemarks?.isEmpty ?? true)
        return Button {
            KinoHaptics.shared.tap()
            openVodOrConfig(vod, alternatives: alternatives, posterSource: "cinema|" + vod.id)
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                ZStack(alignment: .top) {
                    // Single clip pass for image + subtle top vignette + hairline border (eliminates double clip & dual gradients per grid cell).
                    KinoPosterImage(urlString: vod.vodPic, cornerRadius: 0, maxPixelSize: 460, showBorder: false, fallbackTitle: vod.vodName)
                        .aspectRatio(2 / 3, contentMode: .fit)

                    if hasTopBadges {
                        LinearGradient(
                            colors: [Color.black.opacity(0.36), Color.clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 36)
                        .allowsHitTesting(false)

                        HStack(spacing: 4) {
                            if sourceCount > 1 {
                                Text("\(sourceCount)源")
                                    .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                    .foregroundStyle(Color(hex: 0x0A0B0E))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2.5)
                                    .background(KinoTheme.Palette.amberButtonGradient, in: Capsule(style: .continuous))
                            }
                            Spacer()
                            if let remarks = vod.vodRemarks, !remarks.isEmpty {
                                Text(remarks)
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(Color.white)
                                    .lineLimit(1)
                                    .padding(.horizontal, 6.5)
                                    .padding(.vertical, 2.5)
                                    .background(Color.black.opacity(0.62), in: Capsule()).environment(\.colorScheme, .dark)
                            }
                        }
                        .padding(6)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.6)
                }

                .kinoPosterSource("cinema|" + vod.id, in: posters, reduced: reduceMotion)

                KinoPosterTitle(title: vod.vodName, ink: KinoTheme.Palette.textPrimary)
                let facts = [vod.vodYear, vod.typeName, vod.vodArea, vod.siteName]
                    .compactMap { $0 }.filter { !$0.isEmpty }.prefix(2)
                Text(facts.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
    }

    private var skeletonGrid: some View {
        LazyVGrid(columns: gridColumns, spacing: 14) {
            ForEach(0..<(horizontalSizeClass == .regular ? 12 : 6), id: \.self) { _ in
                VStack(alignment: .leading, spacing: 7) {
                    RoundedRectangle(cornerRadius: KinoTheme.Radius.small, style: .continuous)
                        .fill(KinoTheme.Palette.surfaceElevated.opacity(0.65))
                        .aspectRatio(2 / 3, contentMode: .fit)
                        .kinoShimmer()
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                        .frame(height: 11)
                        .kinoShimmer()
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Color.white.opacity(0.04))
                        .frame(width: 48, height: 8)
                }
            }
        }
    }

    private var loopbackCatVodAlertStrip: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(KinoTheme.Palette.amberBright)

            Text("旧版 127.0.0.1 订阅不可用")
                .font(KinoTheme.Typography.metaMedium)
                .foregroundStyle(KinoTheme.Palette.textPrimary)

            Spacer(minLength: 6)

            Button {
                KinoHaptics.shared.success()
                _ = container.store.removeAllLoopbackCatVodSubscriptions()
            } label: {
                Text("移除")
                    .font(KinoTheme.Typography.metaMedium)
                    .foregroundStyle(KinoTheme.Palette.ink)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .kinoLiquidGlass(tint: .red.opacity(0.18), interactive: true, in: Capsule())
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.78, highlighted: true)
    }

    private func errorStateCard(message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(message)
                .font(KinoTheme.Typography.body)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                KinoAmberButton("重试", icon: "arrow.clockwise") {
                    Task { await reloadContent(forceRefresh: true) }
                }
                KinoGlassButton("切换站点", icon: "arrow.left.arrow.right") {
                    showingSitePicker = true
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)
    }

    private var emptyResultsCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "film.stack")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(KinoTheme.Palette.textTertiary)
            Text("暂无片源")
                .font(KinoTheme.Typography.cardTitle)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.62)
    }

    // MARK: - Data Loading Logic

    private func selectCategory(_ typeId: String) {
        refreshNotice = nil
        pageRequest = UUID()
        isLoadingMore = false
        isLoading = false
        pageError = nil
        errorMessage = nil
        categoryItems = []
        withAnimation(reduceMotion ? nil : KinoTheme.Motion.pillGlide) {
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

    private func reloadContent(forceRefresh: Bool) async {
        refreshNotice = nil
        if forceRefresh, !isAggregatedActive, selectedCategoryId != "__HOME__", loadedKey == reloadTaskID {
            await loadCategoryPage(typeId: selectedCategoryId, page: 1, reset: true, retainVisible: true)
            return
        }
        if isAggregatedActive {
            await reloadAggregatedHome(forceRefresh: forceRefresh)
        } else {
            await reloadActiveSite(forceRefresh: forceRefresh)
        }
    }

    private func reloadAggregatedHome(forceRefresh: Bool) async {
        let token = UUID()
        homeRequest = token
        pageRequest = UUID()
        let sites = allVisibleSites
        let key = reloadTaskID
        if loadedKey != key {
            aggregatedItems = []
            loadedKey = key
            selectedAggSourceFilterId = "__ALL__"
            heroIndex = 0
        }
        errorMessage = nil

        if !forceRefresh {
            let cached = await container.vodSourceAggregator.cachedAggregatedHome(sites: sites)
            guard token == homeRequest, isAggregatedActive, key == reloadTaskID else { return }
            if !cached.isEmpty {
                aggregatedItems = cached
                isRefreshingSWR = true
                isLoading = false
            } else {
                isLoading = aggregatedItems.isEmpty
            }
        } else {
            isLoading = aggregatedItems.isEmpty
            isRefreshingSWR = !aggregatedItems.isEmpty
        }

        let merged = await container.vodSourceAggregator.fetchAggregatedHome(
            sites: sites,
            forceRefresh: forceRefresh
        ) { partial in
            guard token == homeRequest, isAggregatedActive, key == reloadTaskID else { return }
            // A single fast source must not collapse a populated grid while refreshing.
            guard aggregatedItems.isEmpty || (!isRefreshingSWR && aggregatedItems != partial) else { return }
            aggregatedItems = partial
            isLoading = false
        }
        guard token == homeRequest, isAggregatedActive, key == reloadTaskID else { return }
        if !merged.isEmpty {
            if merged != aggregatedItems { aggregatedItems = merged }
        } else if !aggregatedItems.isEmpty {
            refreshNotice = "刷新失败，已保留上次片单。轻点重试"
        } else if !sites.isEmpty {
            errorMessage = "已启用的站点没有返回影片，请重试或切换站点。"
        }
        isLoading = false
        isRefreshingSWR = false
    }

    private func reloadActiveSite(forceRefresh: Bool) async {
        let token = UUID()
        homeRequest = token
        pageRequest = UUID()
        pageError = nil
        isLoadingMore = false
        guard let site = container.activeSite else {
            loadedKey = nil
            categories = []
            filtersByType = [:]
            homeItems = []
            categoryItems = []
            errorMessage = nil
            return
        }

        let key = reloadTaskID
        let switchedSite = loadedKey != key
        loadedKey = key
        selectedCategoryId = "__HOME__"
        activeFilters = [:]
        showFilterPanel = false
        errorMessage = nil
        heroIndex = 0

        if !forceRefresh, let cached = await container.tvboxClient.cachedHome(for: site.id) {
            guard homeRequest == token, !isAggregatedActive, key == reloadTaskID else { return }
            categories = cached.categories
            filtersByType = cached.filters
            homeItems = cached.list
            categoryItems = []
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
            isRefreshingSWR = false
        }

        do {
            let live = try await container.tvboxClient.fetchHome(site: site, forceRefresh: forceRefresh)
            guard token == homeRequest, !isAggregatedActive, container.activeSite?.id == site.id else { return }
            if live.list.isEmpty && live.categories.isEmpty {
                isLoading = false
                isRefreshingSWR = false
                if homeItems.isEmpty {
                    errorMessage = "站点没有返回影片或分类，请重试或切换站点。"
                } else {
                    refreshNotice = "站点暂时没有返回影片，已保留上次片单。轻点重试"
                }
                return
            }
            categories = live.categories
            filtersByType = live.filters
            homeItems = live.list
            isLoading = false
            isRefreshingSWR = false

            if selectedCategoryId == "__HOME__", live.list.isEmpty, let firstCat = live.categories.first {
                selectedCategoryId = firstCat.typeId
                await loadCategoryPage(typeId: firstCat.typeId, page: 1, reset: true)
            }
        } catch {
            guard token == homeRequest, !isAggregatedActive, container.activeSite?.id == site.id else { return }
            isLoading = false
            isRefreshingSWR = false
            if homeItems.isEmpty {
                errorMessage = error.localizedDescription
            } else {
                refreshNotice = "刷新失败，已保留上次片单。轻点重试"
            }
        }
    }

    private func loadCategoryPage(typeId: String, page: Int, reset: Bool, retainVisible: Bool = false) async {
        guard let site = container.activeSite, !isAggregatedActive, selectedCategoryId == typeId,
              reset || (!isLoading && !isLoadingMore && page == currentPage + 1) else { return }
        let token = UUID()
        pageRequest = token
        pageError = nil
        if reset {
            refreshNotice = nil
            if !retainVisible { categoryItems = [] }
            isLoadingMore = false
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
            guard pageRequest == token, container.activeSite?.id == site.id && selectedCategoryId == typeId else { return }
            if reset { categoryItems = [] }
            var existingIDs = Set(categoryItems.map(\.id))
            let fresh = res.list.filter { existingIDs.insert($0.id).inserted }
            categoryItems.append(contentsOf: fresh)
            currentPage = max(page, res.page)
            totalPages = fresh.isEmpty ? currentPage : max(res.pagecount, currentPage)
            isLoading = false
            isLoadingMore = false
        } catch {
            guard pageRequest == token, container.activeSite?.id == site.id, selectedCategoryId == typeId else { return }
            isLoading = false
            isLoadingMore = false
            if reset && !categoryItems.isEmpty {
                refreshNotice = "分类刷新失败，已保留上次片单。轻点重试"
            } else if reset {
                errorMessage = error.localizedDescription
            } else { pageError = "未能加载更多影片，请检查网络后重试。" }
        }
    }
}

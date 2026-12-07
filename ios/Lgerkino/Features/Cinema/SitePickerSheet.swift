import SwiftUI

/// Obsidian frosted-glass subscription & site switcher sheet.
/// Lets the user directly switch between subscriptions (订阅配置) and pick a single VOD site
/// (e.g. 玩偶4K) without popping up any search bar or keyboard.
struct SitePickerSheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss

    let onOpenSourceManager: () -> Void
    var onOpenConfigCenter: (() -> Void)? = nil

    @State private var selectedSubscriptionId: String?

    private var subscriptionsWithSites: [SubscriptionItem] {
        container.store.subscriptions.filter { sub in
            !(container.store.document.cachedSites[sub.id] ?? []).isEmpty
        }
    }

    private var allVisibleSites: [SiteConfig] {
        container.store.mergedSites(includeHidden: false)
    }

    private var activeSubscriptionId: String? {
        if let selectedSubscriptionId {
            return selectedSubscriptionId
        }
        return container.activeSite?.subscriptionId ?? subscriptionsWithSites.first?.id
    }

    private var displayedSites: [SiteConfig] {
        guard let subId = activeSubscriptionId else {
            return allVisibleSites
        }
        let raw = container.store.document.cachedSites[subId] ?? []
        let sub = container.store.subscriptions.first(where: { $0.id == subId })
        let subRuntime = sub?.runtimeUrl?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let resolved: [SiteConfig] = raw.compactMap { site in
            var copy = site
            if let pref = container.store.document.sitePreferences[site.id] {
                copy.hidden = pref.hidden
                copy.order = pref.order
            }
            if sub?.type == .catvod, !subRuntime.isEmpty {
                copy.baseUrl = subRuntime
            } else if (copy.baseUrl ?? "").isEmpty, !subRuntime.isEmpty {
                copy.baseUrl = subRuntime
            }
            return copy.hidden ? nil : copy
        }
        return resolved.sorted { lhs, rhs in
            if lhs.order != rhs.order { return lhs.order < rhs.order }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private var recentSites: [SiteConfig] {
        let byId = Dictionary(uniqueKeysWithValues: allVisibleSites.map { ($0.id, $0) })
        return container.store.recentSiteIds.compactMap { byId[$0] }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.7)

                if allVisibleSites.isEmpty && subscriptionsWithSites.isEmpty {
                    emptyState
                } else {
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 18) {
                            if allVisibleSites.count > 1 {
                                aggregatedModeCard
                            }

                            if subscriptionsWithSites.count > 1 {
                                subscriptionSwitcherSection
                            }

                            if !recentSites.isEmpty {
                                recentSection
                            }

                            sitesSection
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                        .padding(.bottom, 28)
                    }
                }
            }
            .navigationTitle("切换点播源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if let onOpenConfigCenter {
                        Button {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                onOpenConfigCenter()
                            }
                        } label: {
                            Text("配置")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                        }
                    }
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            onOpenSourceManager()
                        }
                    } label: {
                        Label("管理订阅", systemImage: "slider.horizontal.3")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                    }
                }
            }
            .onAppear {
                if selectedSubscriptionId == nil {
                    selectedSubscriptionId = container.activeSite?.subscriptionId ?? subscriptionsWithSites.first?.id
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Aggregated Multi-Source Option

    private var aggregatedModeCard: some View {
        let isAggregated = container.isCinemaAggregatedMode
        let prioritizedCount = VodSourceAggregator.prioritizedAggregationSites(from: allVisibleSites, limit: 12).count
        return Button {
            container.selectAggregatedCinemaMode()
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(isAggregated ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                    .frame(width: 34, height: 34)
                    .background(
                        (isAggregated ? KinoTheme.Palette.amberGlow : KinoTheme.Palette.surfaceElevated),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text("全部聚合")
                        .font(KinoTheme.Typography.cardTitle)
                        .foregroundStyle(isAggregated ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                    Text("合并 \(prioritizedCount) 个片源，进入影片可直接切换播放源")
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if isAggregated {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(KinoTheme.Palette.amber)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .kinoGlassCard(
                cornerRadius: KinoTheme.Radius.medium,
                tintOpacity: isAggregated ? 0.80 : 0.62,
                highlighted: isAggregated
            )
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
    }

    // MARK: - Subscription Config Switcher

    private var subscriptionSwitcherSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            KinoSectionHeader("订阅配置", badge: "\(subscriptionsWithSites.count) 组")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(subscriptionsWithSites) { sub in
                        let isSelected = activeSubscriptionId == sub.id
                        let isCurrentActiveSub = container.activeSite?.subscriptionId == sub.id
                        Button {
                            KinoHaptics.shared.selection()
                            withAnimation(KinoTheme.Motion.standard) {
                                selectedSubscriptionId = sub.id
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(isCurrentActiveSub ? KinoTheme.Palette.onlineGreen : (sub.enabled ? KinoTheme.Palette.amber : KinoTheme.Palette.textTertiary))
                                    .frame(width: 6, height: 6)
                                Text(sub.name)
                                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .kinoGlassCard(
                                cornerRadius: KinoTheme.Radius.pill,
                                tintOpacity: isSelected ? 0.86 : 0.68,
                                highlighted: isSelected
                            )
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                    }
                }
            }
        }
    }

    // MARK: - Recent Sites

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            KinoSectionHeader("最近使用", badge: "\(recentSites.count)")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(recentSites) { site in
                        let isSelected = !container.isCinemaAggregatedMode && container.activeSite?.id == site.id
                        Button {
                            container.selectSite(site)
                            dismiss()
                        } label: {
                            HStack(spacing: 6) {
                                if isSelected {
                                    Circle()
                                        .fill(KinoTheme.Palette.amber)
                                        .frame(width: 6, height: 6)
                                }
                                Text(site.name)
                                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .kinoGlassCard(
                                cornerRadius: KinoTheme.Radius.pill,
                                tintOpacity: isSelected ? 0.85 : 0.68,
                                highlighted: isSelected
                            )
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                    }
                }
            }
        }
    }

    // MARK: - Sites for Selected Subscription

    private var sitesSection: some View {
        let activeSubName = subscriptionsWithSites.first(where: { $0.id == activeSubscriptionId })?.name
        return VStack(alignment: .leading, spacing: 10) {
            KinoSectionHeader(
                activeSubName ?? "可用站点",
                badge: "\(displayedSites.count) 站"
            )

            LazyVStack(spacing: 8) {
                ForEach(displayedSites) { site in
                    let isSelected = !container.isCinemaAggregatedMode && container.activeSite?.id == site.id
                    Button {
                        container.selectSite(site)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: siteIconName(site))
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(isSelected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                                .frame(width: 32, height: 32)
                                .background(
                                    (isSelected ? KinoTheme.Palette.amberGlow : KinoTheme.Palette.surfaceElevated),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )

                            VStack(alignment: .leading, spacing: 2) {
                                Text(site.name)
                                    .font(KinoTheme.Typography.cardTitle)
                                    .foregroundStyle(isSelected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(site.subscriptionName)
                                        .font(KinoTheme.Typography.meta)
                                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                                        .lineLimit(1)
                                    if let badge = siteTypeBadge(site) {
                                        Text("· \(badge)")
                                            .font(KinoTheme.Typography.micro)
                                            .foregroundStyle(KinoTheme.Palette.amber.opacity(0.88))
                                    }
                                }
                            }

                            Spacer(minLength: 8)

                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 17))
                                    .foregroundStyle(KinoTheme.Palette.amber)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .kinoGlassCard(
                            cornerRadius: KinoTheme.Radius.medium,
                            tintOpacity: isSelected ? 0.84 : 0.66,
                            highlighted: isSelected
                        )
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "server.rack")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(KinoTheme.Palette.amber.opacity(0.8))
            Text("尚未配置任何点播站点")
                .font(KinoTheme.Typography.sectionTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
            Text("你可以直接添加 TVBox 单仓/多仓、苹果CMS 直连链接或批量文本片源，也支持从另一台 iPhone / iPad 一键同步。")
                .font(KinoTheme.Typography.body)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            KinoAmberButton("前往配置订阅源", icon: "plus.circle.fill") {
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    onOpenSourceManager()
                }
            }
            .padding(.top, 4)
            Spacer()
        }
    }

    private func siteIconName(_ site: SiteConfig) -> String {
        if CatPawBundleHelper.isConfigCenterSite(site) {
            return "slider.horizontal.3"
        }
        if site.apiType == 14 {
            return "cpu"
        }
        if site.apiType == 10 || site.apiType == 11 {
            return "externaldrive.fill.badge.checkmark"
        }
        if site.apiType == 13 {
            return "icloud.and.arrow.down"
        }
        if site.apiType == 3 {
            return "chevron.left.forwardslash.chevron.right"
        }
        return "globe"
    }

    private func siteTypeBadge(_ site: SiteConfig) -> String? {
        switch site.apiType {
        case 0: return "XML"
        case 3: return "JS"
        case 4: return "T4"
        case 10: return "Alist"
        case 11: return "WebDAV"
        case 12: return "AppYS"
        case 13: return "网盘站"
        case 14: return CatPawBundleHelper.isConfigCenterSite(site) ? "配置中心" : "猫源"
        default:
            return site.subscriptionType == .catvod ? "CatVod" : nil
        }
    }
}

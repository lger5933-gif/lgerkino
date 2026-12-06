import SwiftUI

/// Obsidian frosted-glass site switcher sheet supporting Recent Sites, instant filtering,
/// subscription grouping, and quick navigation to Source Management.
struct SitePickerSheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss

    let onOpenSourceManager: () -> Void
    var onOpenConfigCenter: (() -> Void)? = nil

    @State private var searchText: String = ""

    private var allVisibleSites: [SiteConfig] {
        container.store.mergedSites(includeHidden: false)
    }

    private var recentSites: [SiteConfig] {
        let byId = Dictionary(uniqueKeysWithValues: allVisibleSites.map { ($0.id, $0) })
        return container.store.recentSiteIds.compactMap { byId[$0] }
    }

    private var filteredSites: [SiteConfig] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return allVisibleSites }
        return allVisibleSites.filter {
            $0.name.lowercased().contains(q)
                || $0.subscriptionName.lowercased().contains(q)
                || $0.key.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.7)

                VStack(spacing: 14) {
                    searchBar
                        .padding(.horizontal, 16)
                        .padding(.top, 8)

                    if allVisibleSites.isEmpty {
                        emptyState
                    } else {
                        ScrollView(showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 18) {
                                if searchText.isEmpty && !recentSites.isEmpty {
                                    recentSection
                                }
                                allSitesSection
                            }
                            .padding(.horizontal, 16)
                            .padding(.bottom, 28)
                        }
                    }
                }
            }
            .navigationTitle("切换点播站点")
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
                        Label("管理源", systemImage: "slider.horizontal.3")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(KinoTheme.Palette.textSecondary)
            TextField("搜索站点名称或订阅...", text: $searchText)
                .font(KinoTheme.Typography.body)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.78)
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            KinoSectionHeader("最近使用", badge: "\(recentSites.count)")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(recentSites) { site in
                        let isSelected = container.activeSite?.id == site.id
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

    private var allSitesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            KinoSectionHeader("全部可用站点", badge: "\(filteredSites.count) 站")

            LazyVStack(spacing: 8) {
                ForEach(filteredSites) { site in
                    let isSelected = container.activeSite?.id == site.id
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

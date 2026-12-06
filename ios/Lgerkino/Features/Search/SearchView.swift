import SwiftUI

/// Unified Global Search (全源并发聚合搜索) across TVBox/CatVod, Angel Live rooms, and Bilibili.
struct SearchView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    enum SearchScope: String, CaseIterable, Identifiable {
        case all = "全部"
        case vod = "影视"
        case live = "直播"
        case bilibili = "B站"
        var id: String { rawValue }
    }

    @State private var query: String = ""
    @State private var scope: SearchScope = .all
    @State private var recentQueries: [String] = ["星际穿越 4K", "进击的巨人", "英雄联盟直播", "黑神话 纪录片"]
    @FocusState private var isSearchFocused: Bool
    @Namespace private var scopeNamespace

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: KinoTheme.Spacing.lg) {
                header
                frostedSearchField
                scopeBar
                recentSearchesSection
                engineCapabilitiesCard
            }
            .padding(.horizontal, horizontalSizeClass == .regular ? 28 : 16)
            .padding(.top, 12)
            .padding(.bottom, horizontalSizeClass == .regular ? 36 : KinoTheme.Spacing.floatingDockClearance)
        }
        .background(ObsidianBackdrop(accentIntensity: 0.65))
        .toolbar(.hidden, for: .navigationBar)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("聚合搜索")
                .font(KinoTheme.Typography.pageTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
            Text("一次输入，并发检索影视站点 · 直播间 · Bilibili")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
        }
    }

    private var frostedSearchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(isSearchFocused ? KinoTheme.Palette.amber : KinoTheme.Palette.textSecondary)

            TextField("", text: $query, prompt: Text("片名 / 演员 / 直播间 / BV 号").foregroundColor(KinoTheme.Palette.textTertiary))
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .focused($isSearchFocused)
                .submitLabel(.search)
                .onSubmit {
                    submitQuery()
                }

            if !query.isEmpty {
                Button {
                    KinoHaptics.shared.soft()
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .kinoGlassCard(
            cornerRadius: KinoTheme.Radius.medium,
            tintOpacity: 0.72,
            highlighted: isSearchFocused
        )
        .animation(KinoTheme.Motion.standard, value: isSearchFocused)
    }

    private var scopeBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SearchScope.allCases) { item in
                    KinoFilterPill(
                        title: item.rawValue,
                        isSelected: scope == item,
                        namespace: scopeNamespace,
                        matchID: "searchScope"
                    ) {
                        withAnimation(KinoTheme.Motion.pillGlide) {
                            scope = item
                        }
                    }
                }
            }
        }
    }

    private var recentSearchesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            KinoSectionHeader("最近搜索", actionTitle: recentQueries.isEmpty ? nil : "清空") {
                withAnimation(KinoTheme.Motion.standard) {
                    recentQueries.removeAll()
                }
            }

            if recentQueries.isEmpty {
                Text("暂无搜索记录")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
                    .padding(.vertical, 6)
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 112), spacing: 8)],
                    alignment: .leading,
                    spacing: 8
                ) {
                    ForEach(recentQueries, id: \.self) { term in
                        Button {
                            KinoHaptics.shared.selection()
                            query = term
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "clock")
                                    .font(.system(size: 11))
                                    .foregroundStyle(KinoTheme.Palette.textTertiary)
                                Text(term)
                                    .font(KinoTheme.Typography.metaMedium)
                                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.62)
                        }
                        .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                    }
                }
            }
        }
    }

    private var engineCapabilitiesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                KinoTelemetryBadge("STREAMING AGGREGATOR", tone: .amber, showDot: true)
                Spacer()
                KinoTelemetryBadge("超时熔断保护", tone: .neutral)
            }

            Text("并发流式检索管线")
                .font(KinoTheme.Typography.sectionTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)

            Text("在 Phase 5 聚合搜索就绪后，结果将按站点响应速度流式呈现，支持独立超时熔断、慢站自动跳过与站点排除记忆。")
                .font(KinoTheme.Typography.body)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .lineSpacing(3)
        }
        .padding(18)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.70)
    }

    private func submitQuery() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        KinoHaptics.shared.confirm()
        withAnimation(KinoTheme.Motion.standard) {
            recentQueries.removeAll { $0 == trimmed }
            recentQueries.insert(trimmed, at: 0)
            if recentQueries.count > 8 {
                recentQueries = Array(recentQueries.prefix(8))
            }
        }
    }
}

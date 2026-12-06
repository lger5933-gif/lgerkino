import SwiftUI

/// Dedicated Bilibili search sheet supporting Video / Bangumi / UP User scopes and Wbi sort ordering.
struct BilibiliSearchSheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let onSelectTarget: (BiliDetailTarget) -> Void

    @State private var query: String = ""
    @State private var scope: BiliSearchScope = .video
    @State private var order: BiliSearchOrder = .totalrank
    @State private var videoResults: [BiliVideoCard] = []
    @State private var bangumiResults: [BiliBangumiCard] = []
    @State private var userResults: [BiliSearchUserItem] = []
    @State private var currentPage: Int = 1
    @State private var isSearching = false
    @State private var errorMessage: String?
    @Namespace private var scopeNamespace

    private var bili: BilibiliClient { container.bilibiliClient }

    private var gridColumns: [GridItem] {
        let count = horizontalSizeClass == .regular ? 3 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 12), count: count)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.72)

                VStack(spacing: 12) {
                    searchInputBar
                    scopeAndOrderBar

                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 14) {
                            if isSearching && currentResultsEmpty {
                                HStack(spacing: 10) {
                                    ProgressView().tint(KinoTheme.Palette.amber)
                                    Text("正在检索 Bilibili…")
                                        .font(KinoTheme.Typography.meta)
                                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 48)
                            } else if let errorMessage {
                                Text(errorMessage)
                                    .font(KinoTheme.Typography.body)
                                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(24)
                                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.72)
                            } else if currentResultsEmpty {
                                VStack(spacing: 10) {
                                    Image(systemName: "magnifyingglass")
                                        .font(.system(size: 26, weight: .light))
                                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                                    Text("输入关键词搜索 B 站视频、番剧或 UP 主")
                                        .font(KinoTheme.Typography.body)
                                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 52)
                            } else {
                                resultsContent
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 32)
                    }
                }
                .padding(.top, 10)
            }
            .navigationTitle("Bilibili 搜索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
            }
        }
    }

    private var currentResultsEmpty: Bool {
        switch scope {
        case .video: return videoResults.isEmpty
        case .bangumi: return bangumiResults.isEmpty
        case .user: return userResults.isEmpty
        }
    }

    private var searchInputBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(KinoTheme.Palette.amber)
            TextField("搜索视频 / BV 号 / 番剧 / UP 主", text: $query)
                .font(KinoTheme.Typography.body)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .submitLabel(.search)
                .onSubmit {
                    Task { await runSearch(reset: true) }
                }
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                }
            }
            Button("搜索") {
                Task { await runSearch(reset: true) }
            }
            .font(KinoTheme.Typography.metaMedium)
            .foregroundStyle(KinoTheme.Palette.amberBright)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.78)
        .padding(.horizontal, 16)
    }

    private var scopeAndOrderBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                ForEach(BiliSearchScope.allCases) { item in
                    KinoFilterPill(
                        title: item.title,
                        isSelected: scope == item,
                        namespace: scopeNamespace,
                        matchID: "biliSearchScope"
                    ) {
                        withAnimation(KinoTheme.Motion.pillGlide) {
                            scope = item
                        }
                        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Task { await runSearch(reset: true) }
                        }
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 16)

            if scope == .video {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(BiliSearchOrder.allCases) { item in
                            let selected = order == item
                            Button {
                                KinoHaptics.shared.selection()
                                order = item
                                if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    Task { await runSearch(reset: true) }
                                }
                            } label: {
                                Text(item.title)
                                    .font(KinoTheme.Typography.meta)
                                    .foregroundStyle(selected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 5)
                                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.65, highlighted: selected)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    @ViewBuilder
    private var resultsContent: some View {
        switch scope {
        case .video:
            LazyVGrid(columns: gridColumns, spacing: 12) {
                ForEach(videoResults) { card in
                    Button {
                        KinoHaptics.shared.tap()
                        dismiss()
                        onSelectTarget(.video(bvid: card.bvid, initialCard: card))
                    } label: {
                        BilibiliVideoGridCard(card: card)
                    }
                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                }
            }

            if !videoResults.isEmpty {
                HStack {
                    Spacer()
                    KinoGlassButton(isSearching ? "加载中…" : "加载更多", icon: "arrow.down.circle") {
                        guard !isSearching else { return }
                        Task { await runSearch(reset: false) }
                    }
                    Spacer()
                }
                .padding(.top, 6)
            }

        case .bangumi:
            LazyVGrid(columns: gridColumns, spacing: 12) {
                ForEach(bangumiResults) { item in
                    Button {
                        KinoHaptics.shared.tap()
                        dismiss()
                        onSelectTarget(.bangumi(seasonId: item.seasonId, epId: item.epId, title: item.title, cover: item.cover))
                    } label: {
                        BilibiliBangumiGridCard(card: item)
                    }
                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                }
            }

        case .user:
            LazyVStack(spacing: 10) {
                ForEach(userResults) { user in
                    HStack(spacing: 12) {
                        KinoPosterImage(urlString: user.face, cornerRadius: 22, placeholderIcon: "person.circle")
                            .frame(width: 44, height: 44)
                            .clipShape(Circle())

                        VStack(alignment: .leading, spacing: 3) {
                            Text(user.uname)
                                .font(KinoTheme.Typography.cardTitle)
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                            Text("粉丝 \(BiliNumberFormatter.compact(user.fans)) · 投稿 \(user.videos)")
                                .font(KinoTheme.Typography.telemetry)
                                .foregroundStyle(KinoTheme.Palette.amber)
                            if !user.sign.isEmpty {
                                Text(user.sign)
                                    .font(KinoTheme.Typography.meta)
                                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                    }
                    .padding(12)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)
                }
            }
        }
    }

    private func runSearch(reset: Bool) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // Direct BV number shortcut
        if trimmed.uppercased().hasPrefix("BV") && trimmed.count >= 10 && trimmed.count <= 14 && !trimmed.contains(" ") {
            dismiss()
            onSelectTarget(.video(bvid: trimmed, initialCard: nil))
            return
        }

        isSearching = true
        errorMessage = nil
        if reset {
            currentPage = 1
        } else {
            currentPage += 1
        }

        do {
            switch scope {
            case .video:
                let items = try await bili.searchVideos(keyword: trimmed, order: order, page: currentPage)
                if reset {
                    videoResults = items
                } else {
                    videoResults.append(contentsOf: items)
                }
            case .bangumi:
                let items = try await bili.searchBangumi(keyword: trimmed, page: currentPage)
                if reset {
                    bangumiResults = items
                } else {
                    bangumiResults.append(contentsOf: items)
                }
            case .user:
                let items = try await bili.searchUsers(keyword: trimmed, page: currentPage)
                if reset {
                    userResults = items
                } else {
                    userResults.append(contentsOf: items)
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isSearching = false
    }
}

/// Reusable vertical poster card for Bilibili Bangumi & My Following Anime.
struct BilibiliBangumiGridCard: View {
    let card: BiliBangumiCard

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .bottomLeading) {
                KinoPosterImage(urlString: card.cover, cornerRadius: KinoTheme.Radius.small, placeholderIcon: "sparkles.tv")
                    .aspectRatio(3 / 4, contentMode: .fill)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: KinoTheme.Radius.small, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: KinoTheme.Radius.small, style: .continuous)
                            .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.5)
                    }

                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.75)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                .clipShape(RoundedRectangle(cornerRadius: KinoTheme.Radius.small, style: .continuous))

                HStack {
                    if !card.indexShow.isEmpty {
                        Text(card.indexShow)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if let score = card.score, !score.isEmpty {
                        Text("\(score)分")
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                    }
                }
                .padding(7)
            }
            .overlay(alignment: .topTrailing) {
                if let badge = card.badge, !badge.isEmpty {
                    Text(badge)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(KinoTheme.Palette.amber, in: Capsule())
                        .padding(6)
                }
            }

            Text(card.title)
                .font(KinoTheme.Typography.cardTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            if let prog = card.progressText, !prog.isEmpty {
                Text(prog)
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.amber)
                    .lineLimit(1)
            }
        }
    }
}

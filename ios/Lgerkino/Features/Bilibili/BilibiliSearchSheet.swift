import SwiftUI

/// Preserves Bilibili search query, scope, sort order, and loaded results across push/pop transitions
/// (`Bilibili Home -> BilibiliSearchView -> BilibiliDetailView -> Back -> BilibiliSearchView -> Back -> Bilibili Home`).
@MainActor
final class BilibiliSearchSession: ObservableObject {
    @Published var query: String = ""
    @Published var scope: BiliSearchScope = .video
    @Published var order: BiliSearchOrder = .totalrank
    @Published var videoResults: [BiliVideoCard] = []
    @Published var bangumiResults: [BiliBangumiCard] = []
    @Published var userResults: [BiliSearchUserItem] = []
    @Published var currentPage: Int = 1
    @Published var isSearching: Bool = false
    @Published var hasSearched: Bool = false
    @Published var errorMessage: String?

    var submittedQuery = ""
    var requestID = UUID()

    var currentResultsEmpty: Bool {
        switch scope {
        case .video: return videoResults.isEmpty
        case .bangumi: return bangumiResults.isEmpty
        case .user: return userResults.isEmpty
        }
    }

    func clearCurrentResults() {
        requestID = UUID()
        submittedQuery = ""
        isSearching = false
        videoResults = []
        bangumiResults = []
        userResults = []
        currentPage = 1
        hasSearched = false
        errorMessage = nil
    }
}

/// Dedicated NavigationStack-pushed Bilibili search view supporting Video / Bangumi / UP User scopes,
/// Wbi sort ordering, persistent iCloud-synced search history, and multi-level back navigation.
struct BilibiliSearchView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var bili: BilibiliClient
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.kinoAccentPalette) private var accentPalette
    @Environment(\.dismiss) private var dismiss

    @ObservedObject var session: BilibiliSearchSession
    let onSelectTarget: (BiliDetailTarget) -> Void

    @FocusState private var isSearchFieldFocused: Bool
    @State private var didAppear: Bool = false
    @State private var selectedCreator: BiliSearchUserItem?
    @Namespace private var scopeNamespace

    private var gridColumns: [GridItem] {
        let count = horizontalSizeClass == .regular ? 3 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 12), count: count)
    }

    private var searchHistory: [String] {
        container.store.bilibiliSearchHistory
    }

    private var shouldShowHistory: Bool {
        !session.hasSearched || session.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ZStack {
            ObsidianBackdrop(accentIntensity: 0.55)

            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    Button {
                        KinoHaptics.shared.tap()
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                            .frame(width: 38, height: 38)
                            .kinoLiquidGlass(interactive: true, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
                    .accessibilityLabel("返回")

                    Spacer(minLength: 4)

                    Text("Bilibili 搜索")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Color.clear
                        .frame(width: 38, height: 38)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                searchInputBar
                scopeAndOrderBar

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        if shouldShowHistory && !searchHistory.isEmpty {
                            searchHistorySection
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }

                        if session.isSearching && session.currentResultsEmpty {
                            HStack(spacing: 10) {
                                KinoIrisLoader().tint(accentPalette.primary)
                                Text("正在检索 Bilibili…")
                                    .font(KinoTheme.Typography.meta)
                                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 48)
                        } else if let errorMessage = session.errorMessage {
                            Text(errorMessage)
                                .font(KinoTheme.Typography.body)
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                                .frame(maxWidth: .infinity)
                                .padding(24)
                                .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.80)
                        } else if session.currentResultsEmpty {
                            if !session.hasSearched {
                                VStack(spacing: 10) {
                                    Image(systemName: "magnifyingglass")
                                        .font(.system(size: 26, weight: .light))
                                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                                    Text("搜索视频、番剧或 UP 主")
                                        .font(KinoTheme.Typography.body)
                                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, searchHistory.isEmpty ? 52 : 28)
                            } else {
                                VStack(spacing: 8) {
                                    Image(systemName: "tray")
                                        .font(.system(size: 24, weight: .light))
                                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                                    Text("换个关键词试试")
                                        .font(KinoTheme.Typography.body)
                                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 44)
                            }
                        } else if !shouldShowHistory {
                            resultsContent
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 40)
                    .animation(KinoTheme.Motion.pageTransition, value: shouldShowHistory)
                }
            }
            .padding(.top, 2)
            .opacity(didAppear ? 1 : 0)
            .offset(y: didAppear ? 0 : 8)
            .animation(KinoTheme.Motion.pageTransition, value: didAppear)
        }
        .kinoRestoreNavigationPop(showNavigationBar: false)
        .sheet(item: $selectedCreator) { user in
            NavigationStack {
                BilibiliCreatorSpaceView(
                    mid: user.mid,
                    initialName: user.uname,
                    initialFace: user.face,
                    onSelectVideo: { nextTarget in
                        selectedCreator = nil
                        onSelectTarget(nextTarget)
                    }
                )
                .environmentObject(container)
                .environmentObject(bili)
                .environment(\.kinoGlassTheme, container.glassTheme)
                .environment(\.kinoAccentPalette, container.accentPalette)
            }
        }
        .onAppear {
            didAppear = true
            if session.query.isEmpty && !session.hasSearched {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                    isSearchFieldFocused = true
                }
            }
        }
    }

    // MARK: - Search Input Bar

    private var searchInputBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(accentPalette.primary)
            TextField("搜索视频 / BV 号 / 番剧 / UP 主", text: $session.query)
                .font(KinoTheme.Typography.body)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .focused($isSearchFieldFocused)
                .submitLabel(.search)
                .onSubmit {
                    Task { await runSearch(reset: true) }
                }
                .onChange(of: session.query) { newValue in
                    if newValue.trimmingCharacters(in: .whitespacesAndNewlines) != session.submittedQuery {
                        session.clearCurrentResults()
                    }
                }
            if !session.query.isEmpty {
                Button {
                    KinoHaptics.shared.selection()
                    session.query = ""
                    session.clearCurrentResults()
                    isSearchFieldFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                }
            }
            Button("搜索") {
                isSearchFieldFocused = false
                Task { await runSearch(reset: true) }
            }
            .font(KinoTheme.Typography.metaMedium)
            .foregroundStyle(accentPalette.primary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.85)
        .padding(.horizontal, 16)
    }

    // MARK: - Search History Chips

    private var searchHistorySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("搜索历史", systemImage: "clock.arrow.circlepath")
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Spacer()
                Button {
                    KinoHaptics.shared.tap()
                    withAnimation(KinoTheme.Motion.snappy) {
                        container.store.clearBilibiliSearchHistory()
                    }
                } label: {
                    Text("清空")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
            }

            BiliHistoryFlowLayout(spacing: 8) {
                ForEach(searchHistory, id: \.self) { term in
                    HStack(spacing: 6) {
                        Button {
                            KinoHaptics.shared.selection()
                            session.query = term
                            isSearchFieldFocused = false
                            Task { await runSearch(reset: true) }
                        } label: {
                            Text(term)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                                .lineLimit(1)
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))

                        Button {
                            KinoHaptics.shared.selection()
                            withAnimation(KinoTheme.Motion.snappy) {
                                container.store.removeBilibiliSearchHistory(term)
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(KinoTheme.Palette.textTertiary)
                                .padding(2)
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                        .accessibilityLabel("删除历史 \(term)")
                    }
                    .padding(.leading, 11)
                    .padding(.trailing, 8)
                    .padding(.vertical, 6)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.82)
                }
            }
        }
        .padding(14)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.84)
    }

    // MARK: - Scope & Sort Bar

    private var scopeAndOrderBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                ForEach(BiliSearchScope.allCases) { item in
                    KinoFilterPill(
                        title: item.title,
                        isSelected: session.scope == item,
                        namespace: scopeNamespace,
                        matchID: "biliSearchScope"
                    ) {
                        withAnimation(KinoTheme.Motion.pillGlide) {
                            session.scope = item
                        }
                        if !session.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Task { await runSearch(reset: true) }
                        }
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 16)

            if session.scope == .video {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(BiliSearchOrder.allCases) { item in
                            let selected = session.order == item
                            Button {
                                KinoHaptics.shared.selection()
                                session.order = item
                                if !session.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    Task { await runSearch(reset: true) }
                                }
                            } label: {
                                Text(item.title)
                                    .font(KinoTheme.Typography.meta)
                                    .foregroundStyle(selected ? accentPalette.primary : KinoTheme.Palette.textSecondary)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 5)
                                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.78, highlighted: selected)
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    // MARK: - Search Results

    @ViewBuilder
    private var resultsContent: some View {
        switch session.scope {
        case .video:
            LazyVGrid(columns: gridColumns, spacing: 12) {
                ForEach(session.videoResults) { card in
                    Button {
                        KinoHaptics.shared.tap()
                        onSelectTarget(.video(bvid: card.bvid, initialCard: card))
                    } label: {
                        BilibiliVideoGridCard(card: card)
                    }
                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                }
            }

            if !session.videoResults.isEmpty {
                HStack {
                    Spacer()
                    KinoGlassButton(session.isSearching ? "加载中…" : "加载更多", icon: "arrow.down.circle") {
                        guard !session.isSearching else { return }
                        Task { await runSearch(reset: false) }
                    }
                    Spacer()
                }
                .padding(.top, 6)
            }

        case .bangumi:
            LazyVGrid(columns: gridColumns, spacing: 12) {
                ForEach(session.bangumiResults) { item in
                    Button {
                        KinoHaptics.shared.tap()
                        onSelectTarget(.bangumi(seasonId: item.seasonId, epId: item.epId, title: item.title, cover: item.cover))
                    } label: {
                        BilibiliBangumiGridCard(card: item)
                    }
                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                }
            }
            if !session.bangumiResults.isEmpty {
                HStack {
                    Spacer()
                    KinoGlassButton(session.isSearching ? "加载中…" : "加载更多", icon: "arrow.down.circle") {
                        guard !session.isSearching else { return }
                        Task { await runSearch(reset: false) }
                    }
                    Spacer()
                }
                .padding(.top, 6)
            }

        case .user:
            LazyVStack(spacing: 10) {
                ForEach(session.userResults) { user in
                    Button {
                        KinoHaptics.shared.tap()
                        selectedCreator = user
                    } label: {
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
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(KinoTheme.Palette.textTertiary)
                        }
                        .padding(12)
                        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.80)
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.98, triggerHaptic: false))
                }
            }
            if !session.userResults.isEmpty {
                HStack {
                    Spacer()
                    KinoGlassButton(session.isSearching ? "加载中…" : "加载更多", icon: "arrow.down.circle") {
                        guard !session.isSearching else { return }
                        Task { await runSearch(reset: false) }
                    }
                    Spacer()
                }
                .padding(.top, 6)
            }
        }
    }

    private func runSearch(reset: Bool) async {
        let trimmed = session.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, reset || (!session.isSearching && trimmed == session.submittedQuery) else { return }
        if reset { session.clearCurrentResults() }
        let token = UUID()
        session.requestID = token
        session.submittedQuery = trimmed
        let page = reset ? 1 : session.currentPage + 1
        defer { if token == session.requestID { session.isSearching = false } }

        container.store.addBilibiliSearchHistory(trimmed)

        // Direct BV number shortcut (keeps search view on the stack so Back returns here)
        if trimmed.uppercased().hasPrefix("BV") && trimmed.count >= 10 && trimmed.count <= 14 && !trimmed.contains(" ") {
            onSelectTarget(.video(bvid: trimmed, initialCard: nil))
            return
        }

        session.isSearching = true
        session.hasSearched = true
        session.errorMessage = nil
        do {
            switch session.scope {
            case .video:
                let items = try await bili.searchVideos(keyword: trimmed, order: session.order, page: page)
                guard token == session.requestID, !Task.isCancelled else { return }
                session.currentPage = page
                if reset {
                    session.videoResults = items
                } else {
                    session.videoResults.append(contentsOf: items)
                }
            case .bangumi:
                let items = try await bili.searchBangumi(keyword: trimmed, page: page)
                guard token == session.requestID, !Task.isCancelled else { return }
                session.currentPage = page
                if reset {
                    session.bangumiResults = items
                } else {
                    session.bangumiResults.append(contentsOf: items)
                }
            case .user:
                let items = try await bili.searchUsers(keyword: trimmed, page: page)
                guard token == session.requestID, !Task.isCancelled else { return }
                session.currentPage = page
                if reset {
                    session.userResults = items
                } else {
                    session.userResults.append(contentsOf: items)
                }
            }
        } catch {
            guard token == session.requestID, !Task.isCancelled else { return }
            session.errorMessage = error.localizedDescription
        }
    }
}

/// Lightweight wrapping flow layout for search history chips (iOS 16+ `Layout` protocol).
private struct BiliHistoryFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 340
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Reusable vertical poster card for Bilibili Bangumi & My Following Anime.
struct BilibiliBangumiGridCard: View {
    let card: BiliBangumiCard

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            // Strict 3:4 aspect container so covers of any natural ratio align cleanly in grids
            Color.clear
                .aspectRatio(3 / 4, contentMode: .fit)
                .overlay {
                    KinoPosterImage(
                        urlString: card.cover,
                        cornerRadius: 0,
                        placeholderIcon: "sparkles.tv",
                        maxPixelSize: 420,
                        showBorder: false
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .overlay(alignment: .bottom) {
                    LinearGradient(
                        colors: [Color.clear, Color.black.opacity(0.76)],
                        startPoint: UnitPoint(x: 0.5, y: 0.48),
                        endPoint: .bottom
                    )
                    .allowsHitTesting(false)
                }
                .overlay(alignment: .bottomLeading) {
                    HStack(spacing: 4) {
                        if !card.indexShow.isEmpty {
                            Text(card.indexShow)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.95))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        Spacer(minLength: 4)
                        if let score = card.score, !score.isEmpty {
                            Text("\(score)分")
                                .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(Color(hex: 0xF5B98E))
                                .fixedSize()
                        }
                    }
                    .padding(.horizontal, 7)
                    .padding(.bottom, 6)
                }
                .overlay(alignment: .topTrailing) {
                    if let badge = card.badge, !badge.isEmpty {
                        Text(badge)
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(KinoTheme.Palette.amber, in: Capsule(style: .continuous))
                            .padding(6)
                    }
                }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: KinoTheme.Radius.small, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: KinoTheme.Radius.small, style: .continuous)
                        .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.5)
                }

            VStack(alignment: .leading, spacing: 3) {
                Text(card.title)
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)

                if let prog = card.progressText, !prog.isEmpty {
                    Text(prog)
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.amber)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

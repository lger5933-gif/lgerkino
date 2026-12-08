import SwiftUI

/// Navigation target for opening a Bilibili video or Bangumi season detail page.
public enum BiliDetailTarget: Identifiable, Hashable, Sendable {
    case video(bvid: String, initialCard: BiliVideoCard?)
    case bangumi(seasonId: Int64?, epId: Int64?, title: String, cover: String)

    public var id: String {
        switch self {
        case .video(let bvid, _):
            return "video-\(bvid)"
        case .bangumi(let sid, let epId, _, _):
            return "bangumi-\(sid ?? 0)-\(epId ?? 0)"
        }
    }
}

/// Pure Obsidian + Warm Amber detail page for Bilibili UGC videos & Bangumi seasons.
/// Features Wbi DASH 4K/HDR playback launch, 分P/合集/番剧选集 switching, and restrained Like/Coin/Favorite + Long-Press Triple Combo.
struct BilibiliDetailView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var bili: BilibiliClient
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let initialTarget: BiliDetailTarget

    @State private var currentTarget: BiliDetailTarget
    @State private var detail: BiliVideoDetail?
    @State private var actionState = BiliUserActionState()
    @State private var relatedVideos: [BiliVideoCard] = []
    @State private var selectedPartIndex: Int = 0
    @State private var preferredQn: Int = 120 // 4K -> auto-negotiates highest permitted
    @State private var isLoading = true
    @State private var isResolvingPlay = false
    @State private var errorMessage: String?
    @State private var feedbackToast: String?
    @State private var showFullDescription = false
    @State private var showingAuthSheet = false
    @State private var isPressingTriple = false
    @State private var didTrackDetailPush = false

    private let qualityChoices: [(qn: Int, label: String)] = [
        (127, "8K/杜比优先"),
        (120, "4K 超清"),
        (116, "1080P60"),
        (112, "1080P+"),
        (80, "1080P"),
        (64, "720P")
    ]

    init(target: BiliDetailTarget) {
        self.initialTarget = target
        self._currentTarget = State(initialValue: target)
    }

    private var activeCollection: [BiliVideoPart] {
        detail?.playableCollection ?? []
    }

    private var selectedPart: BiliVideoPart? {
        guard activeCollection.indices.contains(selectedPartIndex) else { return activeCollection.first }
        return activeCollection[selectedPartIndex]
    }

    var body: some View {
        ZStack(alignment: .top) {
            ObsidianBackdrop(accentIntensity: 0.72)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: KinoTheme.Spacing.lg) {
                    if horizontalSizeClass == .regular, !isLoading, errorMessage == nil, let detail {
                        HStack(alignment: .top, spacing: 20) {
                            heroCoverSection
                                .frame(maxWidth: 480)
                            VStack(alignment: .leading, spacing: 12) {
                                titleAndOwnerCard(detail)
                                interactionBar(detail)
                                qualityPreferenceBar
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        heroCoverSection
                    }

                    if isLoading {
                        HStack(spacing: 10) {
                            ProgressView().tint(KinoTheme.Palette.amber)
                            Text("正在加载 Bilibili 详情…")
                                .font(KinoTheme.Typography.meta)
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                    } else if let errorMessage {
                        VStack(spacing: 12) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.system(size: 24))
                                .foregroundStyle(KinoTheme.Palette.amber)
                            Text(errorMessage)
                                .font(KinoTheme.Typography.body)
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                                .multilineTextAlignment(.center)
                            KinoGlassButton("重新加载", icon: "arrow.clockwise") {
                                Task { await loadTarget(currentTarget) }
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(22)
                        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.74)
                    } else if let detail {
                        if horizontalSizeClass != .regular {
                            titleAndOwnerCard(detail)
                            interactionBar(detail)
                            qualityPreferenceBar
                        }
                        if activeCollection.count > 1 {
                            collectionSection(detail)
                        }
                        if !detail.desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            descriptionCard(detail.desc)
                        }
                        if !relatedVideos.isEmpty {
                            relatedVideosSection
                        }
                    }
                }
                .frame(maxWidth: 1080, alignment: .leading)
                .padding(.horizontal, horizontalSizeClass == .regular ? 28 : 16)
                .padding(.top, 12)
                .padding(.bottom, 44)
                .frame(maxWidth: .infinity)
            }

            if let feedbackToast {
                Text(feedbackToast)
                    .font(KinoTheme.Typography.metaMedium)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.86, highlighted: true)
                    .padding(.top, 10)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .navigationTitle(detail?.isBangumi == true ? "番剧详情" : "视频详情")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingAuthSheet) {
            BilibiliAuthSheet()
                .environmentObject(container)
                .environmentObject(bili)
                .environment(\.kinoGlassTheme, container.glassTheme)
        }
        .task(id: currentTarget.id) {
            await loadTarget(currentTarget)
        }
        .onAppear {
            if !didTrackDetailPush {
                didTrackDetailPush = true
                container.pushDetailView()
            }
        }
        .onDisappear {
            if didTrackDetailPush {
                didTrackDetailPush = false
                container.popDetailView()
            }
        }
    }

    // MARK: - Hero Cover & Primary Play Action

    private var heroCoverURL: String {
        if let cover = detail?.cover, !cover.isEmpty { return cover }
        switch currentTarget {
        case .video(_, let card): return card?.cover ?? ""
        case .bangumi(_, _, _, let cover): return cover
        }
    }

    private var heroTitle: String {
        if let title = detail?.title, !title.isEmpty { return title }
        switch currentTarget {
        case .video(_, let card): return card?.title ?? "加载中…"
        case .bangumi(_, _, let title, _): return title
        }
    }

    private var heroCoverSection: some View {
        ZStack(alignment: .bottomLeading) {
            KinoPosterImage(urlString: heroCoverURL, cornerRadius: KinoTheme.Radius.large, placeholderIcon: "play.tv")
                .aspectRatio(16 / 9, contentMode: .fill)
                .frame(maxWidth: .infinity)
                .clipped()
                .overlay {
                    LinearGradient(
                        colors: [Color.clear, Color.black.opacity(0.35), Color.black.opacity(0.86)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: KinoTheme.Radius.large, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: KinoTheme.Radius.large, style: .continuous)
                        .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.6)
                }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    KinoTelemetryBadge(detail?.isBangumi == true ? "番剧" : "4K", tone: .amber, showDot: true)
                    if let part = selectedPart, activeCollection.count > 1 {
                        KinoTelemetryBadge(part.title, tone: .neutral)
                    }
                    Spacer()
                }

                Text(heroTitle)
                    .font(KinoTheme.Typography.sectionTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .lineLimit(2)

                HStack(spacing: 10) {
                    KinoAmberButton(
                        isResolvingPlay ? "解析 DASH 流…" : "立即播放",
                        icon: isResolvingPlay ? "hourglass" : "play.fill"
                    ) {
                        guard !isResolvingPlay else { return }
                        Task { await launchPlayback(partIndex: selectedPartIndex) }
                    }

                    if !bili.isAuthenticated {
                        KinoGlassButton("登录解锁 4K", icon: "qrcode") {
                            showingAuthSheet = true
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    // MARK: - Title, UP Owner & Telemetry

    private func titleAndOwnerCard(_ detail: BiliVideoDetail) -> some View {
        HStack(spacing: 12) {
            if !detail.ownerFace.isEmpty {
                KinoPosterImage(urlString: detail.ownerFace, cornerRadius: 20, placeholderIcon: "person.circle")
                    .frame(width: 40, height: 40)
                    .clipShape(Circle())
            } else {
                Image(systemName: "play.tv.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(KinoTheme.Palette.amber)
                    .frame(width: 40, height: 40)
                    .background(KinoTheme.Palette.amberGlow, in: Circle())
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(detail.ownerName.isEmpty ? "Bilibili 创作者" : detail.ownerName)
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                HStack(spacing: 10) {
                    Label(BiliNumberFormatter.compact(detail.viewCount), systemImage: "play.circle")
                    Label(BiliNumberFormatter.compact(detail.danmuCount), systemImage: "captions.bubble")
                    if !detail.bvid.isEmpty {
                        Text(detail.bvid)
                    }
                }
                .font(KinoTheme.Typography.telemetry)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
            }

            Spacer()
        }
        .padding(14)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)
    }

    // MARK: - Restrained Like / Coin / Favorite / Long-Press Triple Combo Bar

    private func interactionBar(_ detail: BiliVideoDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                // Like button with long-press 一键三连
                Button {
                    Task { await handleLike(detail) }
                } label: {
                    interactionPillContent(
                        icon: actionState.liked ? "hand.thumbsup.fill" : "hand.thumbsup",
                        title: BiliNumberFormatter.compact(detail.likeCount + (actionState.liked ? 1 : 0)),
                        subtitle: "长按三连",
                        active: actionState.liked || isPressingTriple
                    )
                }
                .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.55)
                        .onChanged { _ in
                            isPressingTriple = true
                        }
                        .onEnded { _ in
                            isPressingTriple = false
                            Task { await handleTripleCombo(detail) }
                        }
                )

                Button {
                    Task { await handleCoin(detail) }
                } label: {
                    interactionPillContent(
                        icon: actionState.coinCount > 0 ? "bitcoinsign.circle.fill" : "bitcoinsign.circle",
                        title: BiliNumberFormatter.compact(detail.coinCount + Int64(actionState.coinCount)),
                        subtitle: actionState.coinCount > 0 ? "已投 \(actionState.coinCount) 币" : "投币",
                        active: actionState.coinCount > 0
                    )
                }
                .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))

                Button {
                    Task { await handleFavorite(detail) }
                } label: {
                    interactionPillContent(
                        icon: actionState.favorited ? "star.fill" : "star",
                        title: BiliNumberFormatter.compact(detail.favoriteCount + (actionState.favorited ? 1 : 0)),
                        subtitle: actionState.favorited ? "已收藏" : "收藏",
                        active: actionState.favorited
                    )
                }
                .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
            }
        }
    }

    private func interactionPillContent(icon: String, title: String, subtitle: String, active: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(active ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
            Text(title)
                .font(KinoTheme.Typography.telemetry)
                .foregroundStyle(active ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textPrimary)
            Text(subtitle)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(active ? KinoTheme.Palette.amber : KinoTheme.Palette.textTertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72, highlighted: active)
    }

    // MARK: - Preferred Quality Selector

    private var qualityPreferenceBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            KinoSectionHeader("画质")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(qualityChoices, id: \.qn) { option in
                        let isSelected = preferredQn == option.qn
                        Button {
                            KinoHaptics.shared.selection()
                            preferredQn = option.qn
                        } label: {
                            Text(option.label)
                                .font(KinoTheme.Typography.metaMedium)
                                .foregroundStyle(isSelected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.68, highlighted: isSelected)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - 分P / 合集 / 番剧选集

    private func collectionSection(_ detail: BiliVideoDetail) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            let sectionTitle = detail.isBangumi
                ? "番剧选集"
                : (detail.seasonTitle.map { "合集 · \($0)" } ?? "分 P 列表")
            KinoSectionHeader(sectionTitle, badge: "\(activeCollection.count) 项")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(activeCollection.enumerated()), id: \.element.id) { idx, part in
                        let isSelected = idx == selectedPartIndex
                        Button {
                            KinoHaptics.shared.selection()
                            selectedPartIndex = idx
                            Task { await launchPlayback(partIndex: idx) }
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    Text("P\(idx + 1)")
                                        .font(KinoTheme.Typography.telemetry)
                                        .foregroundStyle(isSelected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textTertiary)
                                    if let badge = part.badge {
                                        Text(badge)
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(KinoTheme.Palette.amberBright)
                                    }
                                    Spacer()
                                }
                                Text(part.title)
                                    .font(KinoTheme.Typography.metaMedium)
                                    .foregroundStyle(isSelected ? KinoTheme.Palette.textPrimary : KinoTheme.Palette.textSecondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(width: 158, alignment: .leading)
                            .padding(11)
                            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72, highlighted: isSelected)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Description

    private func descriptionCard(_ desc: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("简介")
                    .font(KinoTheme.Typography.metaMedium)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                Spacer()
                Button(showFullDescription ? "收起" : "展开") {
                    withAnimation(KinoTheme.Motion.standard) {
                        showFullDescription.toggle()
                    }
                }
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.amber)
            }

            Text(desc)
                .font(KinoTheme.Typography.body)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .lineLimit(showFullDescription ? nil : 3)
                .lineSpacing(3)
        }
        .padding(14)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.65)
    }

    // MARK: - Related Videos

    private var relatedVideosSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            KinoSectionHeader("相关推荐", badge: "\(relatedVideos.count)")
            let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: horizontalSizeClass == .regular ? 3 : 2)
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(relatedVideos) { card in
                    Button {
                        KinoHaptics.shared.tap()
                        currentTarget = .video(bvid: card.bvid, initialCard: card)
                    } label: {
                        BilibiliVideoGridCard(card: card)
                    }
                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                }
            }
        }
    }

    // MARK: - Data Loading & Playback Launch

    private func loadTarget(_ target: BiliDetailTarget) async {
        isLoading = true
        errorMessage = nil
        selectedPartIndex = 0
        relatedVideos = []

        do {
            let loaded: BiliVideoDetail
            switch target {
            case .video(let bvid, _):
                loaded = try await bili.fetchVideoDetail(bvid: bvid)
                if let idx = loaded.playableCollection.firstIndex(where: { $0.bvid == bvid }) {
                    selectedPartIndex = idx
                }
            case .bangumi(let seasonId, let epId, _, _):
                loaded = try await bili.fetchBangumiDetail(seasonId: seasonId, epId: epId)
                if let epId, let idx = loaded.playableCollection.firstIndex(where: { $0.epId == epId }) {
                    selectedPartIndex = idx
                }
            }

            self.detail = loaded
            self.isLoading = false

            if !loaded.bvid.isEmpty {
                async let stateFetch = bili.fetchUserActionState(aid: loaded.aid, bvid: loaded.bvid)
                async let relatedFetch = bili.fetchRelatedVideos(bvid: loaded.bvid)
                self.actionState = await stateFetch
                self.relatedVideos = (try? await relatedFetch) ?? []
            }
        } catch {
            self.errorMessage = error.localizedDescription
            self.isLoading = false
        }
    }

    private func launchPlayback(partIndex: Int) async {
        guard let detail else { return }
        let collection = detail.playableCollection
        let targetPart: BiliVideoPart
        if collection.indices.contains(partIndex) {
            targetPart = collection[partIndex]
        } else {
            targetPart = BiliVideoPart(
                index: 0,
                bvid: detail.bvid,
                aid: detail.aid,
                cid: detail.cid,
                title: "正片",
                durationSeconds: detail.durationSeconds
            )
        }

        isResolvingPlay = true
        defer { isResolvingPlay = false }

        do {
            let bundle = try await bili.resolvePlayback(
                aid: targetPart.aid,
                bvid: targetPart.bvid,
                cid: targetPart.cid,
                epId: targetPart.epId,
                isBangumi: detail.isBangumi,
                preferredQn: preferredQn
            )
            guard let streamURL = bundle.playbackURL else {
                showToast("未解析到有效播放地址")
                return
            }

            let episodes: [PlaybackEpisode] = collection.enumerated().map { idx, part in
                let token = "bili::\(detail.isBangumi ? "pgc" : "ugc")::\(part.aid)::\(part.bvid)::\(part.cid)::\(part.epId ?? 0)::\(preferredQn)"
                return PlaybackEpisode(
                    id: part.id,
                    title: part.title,
                    url: idx == partIndex ? streamURL : URL(string: "https://www.bilibili.com/video/\(part.bvid)")!,
                    headers: bundle.headers,
                    rawPlayToken: token
                )
            }

            let biliCtx = BiliPlaybackContext(
                aid: targetPart.aid,
                bvid: targetPart.bvid,
                cid: targetPart.cid,
                epId: targetPart.epId,
                isBangumi: detail.isBangumi,
                durationSeconds: bundle.durationSeconds > 0 ? bundle.durationSeconds : TimeInterval(targetPart.durationSeconds),
                qualityOptions: bundle.qualityOptions,
                activeQn: bundle.activeQn,
                audioOptions: bundle.audioStreams,
                activeAudioId: bundle.activeAudioId,
                isDASH: bundle.hlsProxyURL != nil || bundle.stagedMPDURL != nil
            )

            let subtitleParts = [
                detail.ownerName.isEmpty ? nil : detail.ownerName,
                collection.count > 1 ? targetPart.title : nil,
                bundle.activeQualityTitle
            ].compactMap { $0 }

            let request = PlaybackMediaRequest(
                id: "bili-\(targetPart.bvid)-\(targetPart.cid)",
                title: detail.title,
                subtitle: subtitleParts.joined(separator: " · "),
                url: streamURL,
                headers: bundle.headers,
                isLive: false,
                startTime: 0,
                preferredEngine: bundle.recommendedEngine,
                episodes: episodes,
                currentEpisodeIndex: min(max(partIndex, 0), max(episodes.count - 1, 0)),
                bilibiliContext: biliCtx
            )
            container.presentPlayer(request: request)
        } catch {
            showToast("解析播放流失败：\(error.localizedDescription)")
        }
    }

    // MARK: - Interaction Handlers

    private func handleLike(_ detail: BiliVideoDetail) async {
        guard bili.isAuthenticated else {
            showingAuthSheet = true
            return
        }
        guard !detail.bvid.isEmpty else { return }
        do {
            let nextLiked = try await bili.toggleLike(bvid: detail.bvid, currentlyLiked: actionState.liked)
            actionState.liked = nextLiked
            KinoHaptics.shared.tap()
            showToast(nextLiked ? "已点赞" : "已取消点赞")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func handleCoin(_ detail: BiliVideoDetail) async {
        guard bili.isAuthenticated else {
            showingAuthSheet = true
            return
        }
        guard !detail.bvid.isEmpty else { return }
        do {
            try await bili.giveCoin(bvid: detail.bvid, count: 1)
            actionState.coinCount = min(2, actionState.coinCount + 1)
            actionState.liked = true
            KinoHaptics.shared.confirm()
            showToast("投币成功 (+1)")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func handleFavorite(_ detail: BiliVideoDetail) async {
        guard bili.isAuthenticated else {
            showingAuthSheet = true
            return
        }
        guard detail.aid > 0 else { return }
        do {
            let nextFav = try await bili.toggleDefaultFavorite(aid: detail.aid, currentlyFavorited: actionState.favorited)
            actionState.favorited = nextFav
            KinoHaptics.shared.tap()
            showToast(nextFav ? "已加入默认收藏夹" : "已移出默认收藏夹")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func handleTripleCombo(_ detail: BiliVideoDetail) async {
        guard bili.isAuthenticated else {
            showingAuthSheet = true
            return
        }
        guard !detail.bvid.isEmpty else { return }
        do {
            let updated = try await bili.performTripleCombo(bvid: detail.bvid)
            actionState = updated
            KinoHaptics.shared.success()
            showToast("一键三连成功！点赞 · 投币 · 收藏")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func showToast(_ text: String) {
        withAnimation(KinoTheme.Motion.standard) {
            feedbackToast = text
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            await MainActor.run {
                withAnimation(KinoTheme.Motion.standard) {
                    if feedbackToast == text { feedbackToast = nil }
                }
            }
        }
    }
}

/// Reusable 16:10 Obsidian + Warm Amber Bilibili video grid card.
struct BilibiliVideoGridCard: View {
    let card: BiliVideoCard

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .bottom) {
                KinoPosterImage(urlString: card.cover, cornerRadius: KinoTheme.Radius.small, placeholderIcon: "play.tv")
                    .aspectRatio(16 / 10, contentMode: .fill)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: KinoTheme.Radius.small, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: KinoTheme.Radius.small, style: .continuous)
                            .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.5)
                    }

                HStack(spacing: 6) {
                    if card.viewCount > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 8.5))
                            Text(card.formattedViews)
                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        }
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Color.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }

                    Spacer()

                    if !card.formattedDuration.isEmpty {
                        Text(card.formattedDuration)
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(Color.black.opacity(0.66), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                }
                .padding(6)
            }
            .overlay(alignment: .topLeading) {
                if let badge = card.badge, !badge.isEmpty {
                    Text(badge)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.amberBright)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Color.black.opacity(0.72), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(KinoTheme.Palette.amberStroke, lineWidth: 0.5)
                        }
                        .padding(6)
                }
            }

            Text(card.title)
                .font(KinoTheme.Typography.cardTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(minHeight: 36, alignment: .topLeading)

            HStack(spacing: 5) {
                Image(systemName: "person.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
                Text(card.authorName.isEmpty ? "Bilibili" : card.authorName)
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 2)
                if let prog = card.progressSeconds, prog > 0 {
                    Text("看到 \(PlayerTimeFormatter.format(TimeInterval(prog)))")
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(KinoTheme.Palette.amber)
                }
            }
        }
    }
}

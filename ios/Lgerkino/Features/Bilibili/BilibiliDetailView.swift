import SwiftUI
import Combine
#if canImport(UIKit)
import UIKit
#endif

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
    @Environment(\.kinoGlassTheme) private var glassTheme
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var bili: BilibiliClient
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dismiss) private var dismiss
    @Environment(\.kinoAccentPalette) private var accentPalette

    let initialTarget: BiliDetailTarget
    let onBack: (() -> Void)?

    private struct BiliPlayingPartIdentity: Equatable {
        let bvid: String
        let cid: Int64
        let epId: Int64?
    }

    @State private var detailToken = UUID()
    @State private var currentTarget: BiliDetailTarget
    @State private var detail: BiliVideoDetail?
    @State private var actionState = BiliUserActionState()
    @State private var relatedVideos: [BiliVideoCard] = []
    @State private var selectedPartIndex: Int = 0
    @State private var playingPartIdentity: BiliPlayingPartIdentity?
    @State private var episodeScrollTrigger: Int = 0
    @State private var wasPresentingFullScreenPlayer: Bool = false
    @State private var preferredQn: Int = 120 // 4K -> auto-negotiates highest permitted
    @State private var isLoading = true
    @State private var isResolvingPlay = false
    @State private var errorMessage: String?
    @State private var pendingWatchLater: Set<String> = []
    @State private var feedbackToast: String?
    @State private var showFullDescription = false
    @State private var showingAuthSheet = false
    @GestureState private var isHoldingTriple = false
    @State private var isTogglingLike = false
    @State private var suppressNextLikeTap = false
    @State private var baselineLiked = false

    // Phase C Yingxia WatchPage State
    // Only the player observes the 4 Hz timeline. The surrounding comments,
    // artwork and episode lists depend on whether an inline player exists.
    @State private var inlineSession = InlineWatchSession()
    @State private var hasInlinePlayer = false
    @State private var coverPaint: KinoCoverPaint?
    @State private var creatorCard: BiliCreatorCard?
    @State private var isFollowingCreator: Bool = false
    @State private var isTogglingFollow: Bool = false
    @State private var commentsPreview: [BiliCommentItem] = []
    @State private var totalCommentsCount: Int = 0
    @State private var showingCommentsSheet: Bool = false
    @State private var showingCreatorSpace: Bool = false
    @State private var isCachingOffline: Bool = false
    @State private var showingSubtitlePanel: Bool = false

    private var canvasColor: Color {
        KinoPaintStyle.canvas(coverPaint, glassTheme)
    }

    private var primaryInk: Color {
        KinoPaintStyle.primaryInk(coverPaint, glassTheme)
    }

    private var secondaryInk: Color {
        KinoPaintStyle.secondaryInk(coverPaint, glassTheme)
    }

    private let qualityChoices: [(qn: Int, label: String)] = [
        (127, "8K/杜比优先"),
        (120, "4K 超清"),
        (116, "1080P60"),
        (112, "1080P+"),
        (80, "1080P"),
        (64, "720P")
    ]

    @Environment(\.kinoIsTabActive) private var tabActive
    @State private var launchID = UUID()
    @State private var pendingResume: Double?

    init(target: BiliDetailTarget, resumePosition: Double? = nil, onBack: (() -> Void)? = nil) {
        _pendingResume = State(initialValue: resumePosition)
        self.initialTarget = target
        self.onBack = onBack
        self._currentTarget = State(initialValue: target)
    }

    private func navigateBack() {
        KinoHaptics.shared.tap()
        if let onBack {
            onBack()
        } else {
            dismiss()
        }
    }

    private var activeCollection: [BiliVideoPart] {
        detail?.playableCollection ?? []
    }

    private var selectedPart: BiliVideoPart? {
        guard activeCollection.indices.contains(selectedPartIndex) else { return activeCollection.first }
        return activeCollection[selectedPartIndex]
    }

    private func activePlayingIdentity(for detail: BiliVideoDetail) -> BiliPlayingPartIdentity {
        if let identity = playingPartIdentity {
            return identity
        }
        if let sel = selectedPart {
            return BiliPlayingPartIdentity(bvid: sel.bvid, cid: sel.cid, epId: sel.epId)
        }
        return BiliPlayingPartIdentity(bvid: detail.bvid, cid: detail.cid, epId: nil)
    }

    private func isCurrentPlayingPart(_ part: BiliVideoPart, in detail: BiliVideoDetail, isSeasonList: Bool) -> Bool {
        let active = activePlayingIdentity(for: detail)
        if let activeEp = active.epId, activeEp > 0, let partEp = part.epId, partEp > 0 {
            return activeEp == partEp
        }
        if !active.bvid.isEmpty && !part.bvid.isEmpty {
            guard active.bvid == part.bvid else { return false }
            if isSeasonList && detail.hasMultiParts && !detail.isBangumi {
                return true
            }
            if active.cid > 0 && part.cid > 0 {
                return active.cid == part.cid
            }
            return true
        }
        if active.cid > 0 && part.cid > 0 {
            return active.cid == part.cid
        }
        return false
    }

    private func currentPartID(in parts: [BiliVideoPart], detail: BiliVideoDetail, isSeasonList: Bool) -> String? {
        parts.first(where: { isCurrentPlayingPart($0, in: detail, isSeasonList: isSeasonList) })?.id
    }

    private func syncPlayingIdentity(to part: BiliVideoPart?, detail: BiliVideoDetail) {
        if let part {
            playingPartIdentity = BiliPlayingPartIdentity(bvid: part.bvid, cid: part.cid, epId: part.epId)
        } else {
            playingPartIdentity = BiliPlayingPartIdentity(bvid: detail.bvid, cid: detail.cid, epId: nil)
        }
        episodeScrollTrigger &+= 1
    }

    var body: some View {
        ZStack(alignment: .top) {
            canvasColor
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.36), value: coverPaint?.red)

            VStack(spacing: 0) {
                detailTopNavigationBar
                    .zIndex(20)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: KinoTheme.Spacing.lg) {
                        if horizontalSizeClass == .regular, !isLoading, errorMessage == nil, let detail {
                            HStack(alignment: .top, spacing: 24) {
                                inlinePlayerOrHeroSection
                                    .frame(maxWidth: 560)
                                VStack(alignment: .leading, spacing: 14) {
                                    titleAndOwnerCard(detail)
                                    interactionBar(detail)
                                    qualityPreferenceBar
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        } else {
                            inlinePlayerOrHeroSection
                        }

                        if isLoading {
                            HStack(spacing: 10) {
                                KinoIrisLoader().tint(accentPalette.primary)
                                Text("正在加载 Bilibili 详情…")
                                    .font(KinoTheme.Typography.meta)
                                    .foregroundStyle(secondaryInk)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 36)
                        } else if let errorMessage {
                            VStack(spacing: 12) {
                                Image(systemName: "exclamationmark.triangle")
                                    .font(.system(size: 24))
                                    .foregroundStyle(accentPalette.primary)
                                Text(errorMessage)
                                    .font(KinoTheme.Typography.body)
                                    .foregroundStyle(secondaryInk)
                                    .multilineTextAlignment(.center)
                                KinoGlassButton("重新加载", icon: "arrow.clockwise") {
                                    Task { await loadTarget(currentTarget) }
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(22)
                            .kinoGlassCard(cornerRadius: KinoTheme.Radius.large)
                        } else if let detail {
                            if horizontalSizeClass != .regular {
                                titleAndOwnerCard(detail)
                                interactionBar(detail)
                                qualityPreferenceBar
                            }
                            if detail.hasMultiParts {
                                multiPartsSection(detail)
                            }
                            if detail.hasSeasonEpisodes {
                                seasonEpisodesSection(detail)
                            }
                            let cleanDesc = detail.desc.trimmingCharacters(in: .whitespacesAndNewlines)
                            if horizontalSizeClass == .regular && !cleanDesc.isEmpty {
                                HStack(alignment: .top, spacing: 16) {
                                    commentsPreviewCard(detail)
                                        .frame(maxWidth: .infinity)
                                    descriptionCard(detail.desc)
                                        .frame(maxWidth: .infinity)
                                }
                            } else {
                                commentsPreviewCard(detail)
                                if !cleanDesc.isEmpty {
                                    descriptionCard(detail.desc)
                                }
                            }
                            if !relatedVideos.isEmpty {
                                relatedVideosSection
                            }
                        }
                    }
                    .frame(maxWidth: 1160, alignment: .leading)
                    .padding(.horizontal, horizontalSizeClass == .regular ? 28 : 16)
                    .padding(.top, 8)
                    .padding(.bottom, 44)
                    .frame(maxWidth: .infinity)
                }
            }

            if let feedbackToast {
                Text(feedbackToast)
                    .font(KinoTheme.Typography.metaMedium)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(KinoTheme.Palette.surfaceElevated, in: Capsule())
                    .padding(.top, 56)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .kinoRestoreNavigationPop(showNavigationBar: false)
        .sheet(isPresented: $showingAuthSheet) {
            BilibiliAuthSheet()
                .environmentObject(container)
                .environmentObject(bili)
                .environment(\.kinoGlassTheme, container.glassTheme)
        }
        .sheet(isPresented: $showingCommentsSheet) {
            if let detail {
                BilibiliCommentsSheet(
                    aid: detail.aid,
                    initialTotalCount: totalCommentsCount,
                    initialComments: commentsPreview
                )
                .environmentObject(bili)
                .environment(\.kinoGlassTheme, container.glassTheme)
                .environment(\.kinoAccentPalette, container.accentPalette)
            }
        }
        .sheet(isPresented: $showingCreatorSpace) {
            if let detail {
                NavigationStack {
                    BilibiliCreatorSpaceView(
                        mid: detail.ownerMid,
                        initialName: detail.ownerName,
                        initialFace: detail.ownerFace,
                        onSelectVideo: { nextTarget in
                            showingCreatorSpace = false
                            currentTarget = nextTarget
                        }
                    )
                    .environmentObject(container)
                    .environmentObject(bili)
                    .environment(\.kinoGlassTheme, container.glassTheme)
                    .environment(\.kinoAccentPalette, container.accentPalette)
                }
            }
        }
        .onReceive(inlineSession.$player.map { $0 != nil }.removeDuplicates()) { hasInlinePlayer = $0 }
        .task(id: currentTarget.id) {
            inlineSession.teardown()
            await loadTarget(currentTarget)
        }
        .onChange(of: container.activePlaybackRequest?.id) { newReqID in
            if newReqID != nil {
                if let biliCtx = container.activePlaybackRequest?.bilibiliContext {
                    wasPresentingFullScreenPlayer = true
                    playingPartIdentity = BiliPlayingPartIdentity(bvid: biliCtx.bvid, cid: biliCtx.cid, epId: biliCtx.epId)
                }
            } else if wasPresentingFullScreenPlayer {
                wasPresentingFullScreenPlayer = false
                if let video = detail {
                    let token = detailToken
                    Task {
                        let state = await bili.fetchUserActionState(aid: video.aid, bvid: video.bvid)
                        guard token == detailToken else { return }
                        actionState = state
                    }
                }
                episodeScrollTrigger &+= 1
            }
        }
        .onAppear {
            if detail != nil {
                episodeScrollTrigger &+= 1
            }
        }
        .onChange(of: tabActive) { active in
            if !active {
                launchID = UUID()
                isResolvingPlay = false
                pendingResume = nil
                inlineSession.teardown()
            }
        }
        .onDisappear {
            launchID = UUID()
            isResolvingPlay = false
            inlineSession.teardown()
        }
    }

    // MARK: - Stable Custom Navigation Bar (Immune to SwiftUI/iOS 26 NavBar Disappearance)

    private var detailTopNavigationBar: some View {
        KinoGlassGroup(spacing: 6) {
            HStack(spacing: 12) {
                Button {
                    navigateBack()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(primaryInk)
                        .frame(width: 38, height: 38)
                        .kinoLiquidGlass(interactive: true, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
                .accessibilityLabel("返回")

                Spacer(minLength: 4)

                Text(detail?.isBangumi == true ? "番剧详情" : "视频详情")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(primaryInk)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if let detail, !detail.bvid.isEmpty {
                    Menu {
                        Button {
                            Task { await handleAddToWatchLater(detail) }
                        } label: {
                            Label("加入稍后再看", systemImage: "clock.badge.plus")
                        }
                        Button {
                            #if canImport(UIKit)
                            UIPasteboard.general.string = "https://www.bilibili.com/video/\(detail.bvid)"
                            #endif
                            KinoHaptics.shared.tap()
                            showToast("已复制视频链接")
                        } label: {
                            Label("复制视频链接", systemImage: "link")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .opacity(pendingWatchLater.contains(detail.bvid) ? 0 : 1)
                            .overlay {
                                if pendingWatchLater.contains(detail.bvid) { ProgressView().controlSize(.small) }
                            }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(primaryInk)
                            .frame(width: 38, height: 38)
                            .kinoLiquidGlass(interactive: true, in: Circle())
                            .contentShape(Circle())
                    }
                } else {
                    Color.clear
                        .frame(width: 38, height: 38)
                }
            }
        }
        .padding(.horizontal, horizontalSizeClass == .regular ? 28 : 16)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    private var inlinePlayerOrHeroSection: some View {
        Group {
            if hasInlinePlayer {
                InlineWatchPlayerView(
                    session: inlineSession,
                    posterURL: heroCoverURL,
                    title: heroTitle,
                    onBack: { navigateBack() },
                    onExpandFullscreen: { resumeSec in
                        Task { await launchPlayback(partIndex: selectedPartIndex, startPosition: resumeSec) }
                    },
                    onOpenSubtitlePicker: { showingSubtitlePanel = true },
                    onRetry: {
                        Task { await startInlinePlayback(partIndex: selectedPartIndex, startPosition: inlineSession.currentTime) }
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: KinoTheme.Radius.large, style: .continuous))
                .sheet(isPresented: $showingSubtitlePanel) {
                    SubtitlePanelSheet(
                        context: SubtitlePanelContext(
                            query: SubtitleQueryBuilder.query(
                                title: heroTitle,
                                episodeLabel: selectedPart?.title,
                                fallbackEpisodeIndex: activeCollection.count > 1 ? selectedPartIndex + 1 : nil
                            ),
                            mediaKey: inlineSession.subtitleKeys?.media,
                            showKey: inlineSession.subtitleKeys?.show
                        )
                    )
                }
            } else {
                heroCoverSection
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
            Color.clear
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    KinoPosterImage(urlString: heroCoverURL, cornerRadius: 0, placeholderIcon: "play.tv", maxPixelSize: 1080, showBorder: false)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .overlay {
                    LinearGradient(
                        stops: [
                            .init(color: Color.clear, location: 0.0),
                            .init(color: Color.black.opacity(0.24), location: 0.45),
                            .init(color: Color.black.opacity(0.76), location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !isResolvingPlay else { return }
                    Task { await launchPlayback(partIndex: selectedPartIndex) }
                }
                .clipShape(RoundedRectangle(cornerRadius: KinoTheme.Radius.large, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: KinoTheme.Radius.large, style: .continuous)
                        .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.6)
                        .allowsHitTesting(false)
                }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    heroCoverBadge(
                        detail?.isBangumi == true ? "番剧" : "4K",
                        dotColor: Color(hex: 0xF08B6D),
                        textColor: Color(hex: 0xFBF9F4)
                    )
                    if let part = selectedPart, activeCollection.count > 1 {
                        heroCoverBadge(
                            part.title,
                            dotColor: nil,
                            textColor: Color(hex: 0xFBF9F4).opacity(0.92)
                        )
                    }
                    Spacer()
                }

                HStack(spacing: 10) {
                    KinoAmberButton(
                        isResolvingPlay ? "正在准备播放…" : "立即播放",
                        icon: isResolvingPlay ? "hourglass" : "play.fill"
                    ) {
                        guard !isResolvingPlay else { return }
                        Task { await launchPlayback(partIndex: selectedPartIndex) }
                    }

                    if !bili.isAuthenticated {
                        Button {
                            KinoHaptics.shared.tap()
                            showingAuthSheet = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "qrcode")
                                    .font(.system(size: 12.5, weight: .medium))
                                Text("登录解锁 4K")
                                    .font(.system(size: 13, weight: .medium))
                            }
                            .foregroundStyle(Color(hex: 0xFBF9F4))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9.5)
                            .background(Color.black.opacity(0.55), in: Capsule(style: .continuous))
                            .overlay {
                                Capsule(style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.6)
                            }
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                    }
                }
            }
            .padding(14)
        }
    }

    /// High-contrast pill badge explicitly designed to sit over dark video thumbnails in all themes.
    private func heroCoverBadge(_ text: String, dotColor: Color?, textColor: Color) -> some View {
        HStack(spacing: 5) {
            if let dotColor {
                Circle()
                    .fill(dotColor)
                    .frame(width: 5.5, height: 5.5)
            }
            Text(text)
                .font(KinoTheme.Typography.telemetry)
                .foregroundStyle(textColor)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Color.black.opacity(0.58), in: Capsule(style: .continuous))
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
        }
    }

    // MARK: - Title, UP Owner & Telemetry (Screenshot 1 Creator Card + Follow Button)

    private func titleAndOwnerCard(_ detail: BiliVideoDetail) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(detail.title)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(primaryInk)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 12) {
                    HStack(spacing: 3) {
                        Image(systemName: "play.rectangle")
                        Text(BiliNumberFormatter.compact(detail.viewCount))
                    }
                    HStack(spacing: 3) {
                        Image(systemName: "text.bubble")
                        Text(BiliNumberFormatter.compact(detail.danmuCount))
                    }
                    if detail.durationSeconds > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "clock")
                            Text(PlayerTimeFormatter.format(TimeInterval(detail.durationSeconds)))
                        }
                    }
                }
                HStack(spacing: 8) {
                    if detail.pubDate > 0 {
                        Text(BiliDateText.full(detail.pubDate))
                    }
                    if !detail.bvid.isEmpty {
                        Text(detail.bvid)
                            .textSelection(.enabled)
                    }
                }
                .opacity(0.8)
            }
            .font(.system(size: 12, weight: .medium, design: .rounded).monospacedDigit())
            .foregroundStyle(secondaryInk)

            HStack(spacing: 12) {
                Button {
                    KinoHaptics.shared.tap()
                    if detail.ownerMid > 0 { showingCreatorSpace = true }
                } label: {
                    HStack(spacing: 10) {
                        if !detail.ownerFace.isEmpty {
                            KinoPosterImage(urlString: detail.ownerFace, cornerRadius: 21, placeholderIcon: "person.circle")
                                .frame(width: 42, height: 42)
                                .clipShape(Circle())
                        } else {
                            Image(systemName: "play.tv.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(accentPalette.primary)
                                .frame(width: 42, height: 42)
                                .background(accentPalette.glow, in: Circle())
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(detail.ownerName.isEmpty ? "Bilibili 创作者" : detail.ownerName)
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(primaryInk)
                                    .lineLimit(1)

                                if creatorCard?.isLive == true {
                                    Text("直播中")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color(hex: 0xFB7299), in: Capsule(style: .continuous))
                                }
                            }

                            if let card = creatorCard {
                                Text("\(card.formattedFans) 粉丝 · \(card.archiveCount) 个视频")
                                    .font(.system(size: 11.5, weight: .medium, design: .rounded).monospacedDigit())
                                    .foregroundStyle(secondaryInk)
                            } else {
                                Text("点击查看 UP 主空间")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(secondaryInk)
                            }
                        }
                    }
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))

                Spacer(minLength: 6)

                if detail.ownerMid > 0 {
                    Button {
                        Task { await handleToggleFollow(mid: detail.ownerMid) }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isFollowingCreator ? "checkmark" : "plus")
                                .font(.system(size: 11.5, weight: .bold))
                            Text(isFollowingCreator ? "已关注" : "关注")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundStyle(isFollowingCreator ? primaryInk : .white)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7.5)
                        .kinoLiquidGlass(
                            tint: isFollowingCreator ? nil : accentPalette.primary,
                            interactive: true,
                            in: Capsule(style: .continuous)
                        )
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
                    .disabled(isTogglingFollow)
                }
            }
            .padding(12)
            .kinoGlassCard(cornerRadius: 16)
        }
    }

    // MARK: - 5 Circular Liquid Glass Action Plates (Screenshot 1)

    private func displayedLikeCount(_ detail: BiliVideoDetail) -> Int64 {
        let delta: Int64 = (actionState.liked ? 1 : 0) - (baselineLiked ? 1 : 0)
        return max(0, detail.likeCount + delta)
    }

    private func interactionBar(_ detail: BiliVideoDetail) -> some View {
        KinoGlassGroup(spacing: 10) {
            HStack(spacing: 0) {
                KinoWatchPlateButton(
                    systemImage: actionState.liked ? "hand.thumbsup.fill" : "hand.thumbsup",
                    label: BiliNumberFormatter.compact(displayedLikeCount(detail)),
                    isActive: actionState.liked || isHoldingTriple,
                    activeTint: accentPalette.primary,
                    inkColor: primaryInk
                ) {
                    if suppressNextLikeTap {
                        suppressNextLikeTap = false
                        return
                    }
                    Task { await handleLike(detail) }
                }
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.55)
                        .updating($isHoldingTriple) { currentState, gestureState, _ in
                            gestureState = currentState
                        }
                        .onEnded { _ in
                            suppressNextLikeTap = true
                            Task { await handleTripleCombo(detail) }
                        }
                )
                .disabled(isTogglingLike)
                .frame(maxWidth: .infinity)

                KinoWatchPlateButton(
                    systemImage: actionState.coinCount > 0 ? "bitcoinsign.circle.fill" : "bitcoinsign.circle",
                    label: actionState.coinCount > 0 ? "已投币" : BiliNumberFormatter.compact(detail.coinCount),
                    isActive: actionState.coinCount > 0,
                    activeTint: accentPalette.primary,
                    inkColor: primaryInk
                ) {
                    Task { await handleCoin(detail) }
                }
                .frame(maxWidth: .infinity)

                KinoWatchPlateButton(
                    systemImage: actionState.favorited ? "star.fill" : "star",
                    label: actionState.favorited ? "已收藏" : BiliNumberFormatter.compact(detail.favoriteCount),
                    isActive: actionState.favorited,
                    activeTint: accentPalette.primary,
                    inkColor: primaryInk
                ) {
                    Task { await handleFavorite(detail) }
                }
                .frame(maxWidth: .infinity)

                KinoWatchPlateButton(
                    systemImage: isCachingOffline ? "arrow.down.circle.fill" : "arrow.down.to.line",
                    label: isCachingOffline ? "缓存中" : "缓存",
                    isActive: isCachingOffline,
                    activeTint: accentPalette.primary,
                    inkColor: primaryInk
                ) {
                    Task { await handleOfflineCache(detail) }
                }
                .frame(maxWidth: .infinity)

                KinoWatchPlateButton(
                    systemImage: hasInlinePlayer ? "arrow.up.left.and.arrow.down.right" : "play.rectangle.on.rectangle",
                    label: hasInlinePlayer ? "全屏" : "内嵌播",
                    isActive: hasInlinePlayer,
                    activeTint: accentPalette.primary,
                    inkColor: primaryInk
                ) {
                    Task {
                        if inlineSession.player != nil {
                            let pos = inlineSession.currentTime
                            inlineSession.pause()
                            await launchPlayback(partIndex: selectedPartIndex, startPosition: pos)
                        } else {
                            await startInlinePlayback(partIndex: selectedPartIndex)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: - Comments Preview Card (Screenshot 1 "评论 720 >")

    private func commentsPreviewCard(_ detail: BiliVideoDetail) -> some View {
        Button {
            KinoHaptics.shared.tap()
            showingCommentsSheet = true
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("评论")
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(primaryInk)
                    Text("\(totalCommentsCount)")
                        .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(secondaryInk)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(secondaryInk)
                }

                if let top = commentsPreview.first {
                    HStack(alignment: .top, spacing: 8) {
                        KinoPosterImage(
                            urlString: top.authorFace,
                            cornerRadius: 12,
                            placeholderIcon: "person.crop.circle.fill",
                            maxPixelSize: 64,
                            showBorder: false
                        )
                        .frame(width: 24, height: 24)
                        .clipShape(Circle())

                        Text("\(top.authorName)：\(top.content)")
                            .font(.system(size: 12.5))
                            .foregroundStyle(primaryInk.opacity(0.88))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                } else {
                    Text("点击查看全部热门评论与楼中楼回复")
                        .font(.system(size: 12.5))
                        .foregroundStyle(secondaryInk)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .kinoGlassCard(cornerRadius: 16)
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.98, triggerHaptic: false))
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
                        .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                    }
                }
            }
        }
    }

    // MARK: - 分P 选集（多段视频独立选择）

    private func playingBadgePill() -> some View {
        HStack(spacing: 4) {
            KinoPlayingWaveView(height: 8.5)
            Text("播放中")
                .font(.system(size: 9.5, weight: .bold))
        }
        .foregroundStyle(Color(hex: 0x0B0C10))
        .padding(.horizontal, 6.5)
        .padding(.vertical, 2.5)
        .background(KinoTheme.Palette.amberButtonGradient, in: Capsule(style: .continuous))
    }

    private func scrollToActivePart(
        proxy: ScrollViewProxy,
        parts: [BiliVideoPart],
        detail: BiliVideoDetail,
        isSeasonList: Bool,
        animated: Bool
    ) {
        guard let targetID = currentPartID(in: parts, detail: detail, isSeasonList: isSeasonList) else { return }
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeInOut(duration: 0.28)) {
                    proxy.scrollTo(targetID, anchor: .center)
                }
            } else {
                proxy.scrollTo(targetID, anchor: .center)
            }
        }
    }

    private var regularEpisodeGridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 185, maximum: 260), spacing: 10)]
    }

    private func episodePartCardLabel(
        indexLabel: String,
        part: BiliVideoPart,
        isSelected: Bool,
        fillWidth: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(indexLabel)
                    .font(KinoTheme.Typography.telemetry)
                    .foregroundStyle(isSelected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textTertiary)
                if isSelected {
                    playingBadgePill()
                } else if let badge = part.badge, !badge.isEmpty {
                    Text(badge)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.amberBright)
                }
                Spacer(minLength: 4)
                if part.durationSeconds > 0 {
                    Text(PlayerTimeFormatter.format(TimeInterval(part.durationSeconds)))
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                }
            }
            Text(part.title)
                .font(KinoTheme.Typography.metaMedium)
                .foregroundStyle(isSelected ? KinoTheme.Palette.textPrimary : KinoTheme.Palette.textSecondary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
        .frame(width: fillWidth ? nil : 168, alignment: .leading)
        .frame(maxWidth: fillWidth ? .infinity : nil, alignment: .leading)
        .padding(11)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: isSelected ? 0.84 : 0.72, highlighted: isSelected)
    }

    private func multiPartsSection(_ detail: BiliVideoDetail) -> some View {
        let isRegular = horizontalSizeClass == .regular
        return VStack(alignment: .leading, spacing: 10) {
            KinoSectionHeader(detail.isBangumi ? "选集" : "分 P 选集", badge: "共 \(detail.parts.count) 段")

            ScrollViewReader { proxy in
                Group {
                    if isRegular {
                        let grid = LazyVGrid(columns: regularEpisodeGridColumns, spacing: 10) {
                            ForEach(KinoIndexed(detail.parts), id: \.element.id) { idx, part in
                                let isSelected = isCurrentPlayingPart(part, in: detail, isSeasonList: false)
                                Button {
                                    KinoHaptics.shared.selection()
                                    selectedPartIndex = idx
                                    syncPlayingIdentity(to: part, detail: detail)
                                    Task {
                                        if inlineSession.player != nil {
                                            await startInlinePlayback(partIndex: idx)
                                        } else {
                                            await launchPlayback(partIndex: idx)
                                        }
                                    }
                                } label: {
                                    episodePartCardLabel(indexLabel: "P\(idx + 1)", part: part, isSelected: isSelected, fillWidth: true)
                                }
                                .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                                .id(part.id)
                            }
                        }
                        if detail.parts.count > 12 {
                            ScrollView(showsIndicators: true) {
                                grid.padding(.vertical, 2)
                            }
                            .frame(maxHeight: 286)
                        } else {
                            grid
                        }
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(KinoIndexed(detail.parts), id: \.element.id) { idx, part in
                                    let isSelected = isCurrentPlayingPart(part, in: detail, isSeasonList: false)
                                    Button {
                                        KinoHaptics.shared.selection()
                                        selectedPartIndex = idx
                                        syncPlayingIdentity(to: part, detail: detail)
                                        Task {
                                            if inlineSession.player != nil {
                                                await startInlinePlayback(partIndex: idx)
                                            } else {
                                                await launchPlayback(partIndex: idx)
                                            }
                                        }
                                    } label: {
                                        episodePartCardLabel(indexLabel: "P\(idx + 1)", part: part, isSelected: isSelected, fillWidth: false)
                                    }
                                    .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                                    .id(part.id)
                                }
                            }
                        }
                    }
                }
                .onAppear {
                    scrollToActivePart(proxy: proxy, parts: detail.parts, detail: detail, isSeasonList: false, animated: false)
                }
                .onChange(of: episodeScrollTrigger) { _ in
                    scrollToActivePart(proxy: proxy, parts: detail.parts, detail: detail, isSeasonList: false, animated: true)
                }
                .onChange(of: detail.id) { _ in
                    scrollToActivePart(proxy: proxy, parts: detail.parts, detail: detail, isSeasonList: false, animated: false)
                }
            }
        }
    }

    // MARK: - 视频合集 / 番剧选集

    private func seasonEpisodesSection(_ detail: BiliVideoDetail) -> some View {
        let isRegular = horizontalSizeClass == .regular
        return VStack(alignment: .leading, spacing: 10) {
            let sectionTitle = detail.isBangumi
                ? "番剧选集"
                : (detail.seasonTitle.map { "合集 · \($0)" } ?? "视频合集")
            KinoSectionHeader(sectionTitle, badge: "\(detail.seasonEpisodes.count) 集")

            ScrollViewReader { proxy in
                Group {
                    if isRegular {
                        let grid = LazyVGrid(columns: regularEpisodeGridColumns, spacing: 10) {
                            ForEach(KinoIndexed(detail.seasonEpisodes), id: \.element.id) { idx, part in
                                let isSelected = isCurrentPlayingPart(part, in: detail, isSeasonList: true)
                                Button {
                                    KinoHaptics.shared.selection()
                                    if !detail.isBangumi && !part.bvid.isEmpty && part.bvid != detail.bvid {
                                        inlineSession.teardown()
                                        syncPlayingIdentity(to: part, detail: detail)
                                        currentTarget = .video(bvid: part.bvid, initialCard: nil)
                                    } else {
                                        selectedPartIndex = idx
                                        syncPlayingIdentity(to: part, detail: detail)
                                        Task {
                                            if inlineSession.player != nil {
                                                await startInlinePlayback(partIndex: idx)
                                            } else {
                                                await launchPlayback(partIndex: idx)
                                            }
                                        }
                                    }
                                } label: {
                                    episodePartCardLabel(
                                        indexLabel: detail.isBangumi ? "第 \(idx + 1) 话" : "\(idx + 1)",
                                        part: part,
                                        isSelected: isSelected,
                                        fillWidth: true
                                    )
                                }
                                .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                                .id(part.id)
                            }
                        }
                        if detail.seasonEpisodes.count > 12 {
                            ScrollView(showsIndicators: true) {
                                grid.padding(.vertical, 2)
                            }
                            .frame(maxHeight: 286)
                        } else {
                            grid
                        }
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(KinoIndexed(detail.seasonEpisodes), id: \.element.id) { idx, part in
                                    let isSelected = isCurrentPlayingPart(part, in: detail, isSeasonList: true)
                                    Button {
                                        KinoHaptics.shared.selection()
                                        if !detail.isBangumi && !part.bvid.isEmpty && part.bvid != detail.bvid {
                                            inlineSession.teardown()
                                            syncPlayingIdentity(to: part, detail: detail)
                                            currentTarget = .video(bvid: part.bvid, initialCard: nil)
                                        } else {
                                            selectedPartIndex = idx
                                            syncPlayingIdentity(to: part, detail: detail)
                                            Task {
                                                if inlineSession.player != nil {
                                                    await startInlinePlayback(partIndex: idx)
                                                } else {
                                                    await launchPlayback(partIndex: idx)
                                                }
                                            }
                                        }
                                    } label: {
                                        episodePartCardLabel(
                                            indexLabel: detail.isBangumi ? "第 \(idx + 1) 话" : "\(idx + 1)",
                                            part: part,
                                            isSelected: isSelected,
                                            fillWidth: false
                                        )
                                    }
                                    .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                                    .id(part.id)
                                }
                            }
                        }
                    }
                }
                .onAppear {
                    scrollToActivePart(proxy: proxy, parts: detail.seasonEpisodes, detail: detail, isSeasonList: true, animated: false)
                }
                .onChange(of: episodeScrollTrigger) { _ in
                    scrollToActivePart(proxy: proxy, parts: detail.seasonEpisodes, detail: detail, isSeasonList: true, animated: true)
                }
                .onChange(of: detail.id) { _ in
                    scrollToActivePart(proxy: proxy, parts: detail.seasonEpisodes, detail: detail, isSeasonList: true, animated: false)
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
                .foregroundStyle(secondaryInk)
                .lineLimit(showFullDescription ? nil : 3)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.65)
        .clipShape(RoundedRectangle(cornerRadius: KinoTheme.Radius.medium, style: .continuous))
    }

    // MARK: - Related Videos

    private var relatedVideosSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            KinoSectionHeader("相关推荐", badge: "\(relatedVideos.count)")
            let columns: [GridItem] = horizontalSizeClass == .regular
                ? [GridItem(.adaptive(minimum: 220, maximum: 300), spacing: 14)]
                : Array(repeating: GridItem(.flexible(), spacing: 12), count: 2)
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
        let token = UUID()
        detailToken = token
        detail = nil
        creatorCard = nil
        coverPaint = nil
        commentsPreview = []
        totalCommentsCount = 0
        isFollowingCreator = false
        actionState = BiliUserActionState()
        baselineLiked = false
        selectedPartIndex = 0
        relatedVideos = []

        do {
            let loaded: BiliVideoDetail
            switch target {
            case .video(let bvid, let card):
                loaded = try await bili.fetchVideoDetail(bvid: bvid)
                guard !Task.isCancelled, detailToken == token, currentTarget.id == target.id else { return }
                if let card, card.cid > 0, let idx = loaded.playableCollection.firstIndex(where: { $0.cid == card.cid }) {
                    selectedPartIndex = idx
                } else if let idx = loaded.playableCollection.firstIndex(where: { $0.bvid == bvid }) {
                    selectedPartIndex = idx
                }
            case .bangumi(let seasonId, let epId, _, _):
                loaded = try await bili.fetchBangumiDetail(seasonId: seasonId, epId: epId)
                guard !Task.isCancelled, detailToken == token, currentTarget.id == target.id else { return }
                if let epId, let idx = loaded.playableCollection.firstIndex(where: { $0.epId == epId }) {
                    selectedPartIndex = idx
                }
            }

            self.detail = loaded
            self.isLoading = false
            let activePart = loaded.playableCollection.indices.contains(selectedPartIndex)
                ? loaded.playableCollection[selectedPartIndex]
                : loaded.parts.first
            syncPlayingIdentity(to: activePart, detail: loaded)
            if let position = pendingResume, target.id == initialTarget.id, tabActive {
                pendingResume = nil
                if case .video(_, let card) = target, let card, card.cid > 0, activePart?.cid != card.cid {
                    showToast("未找到上次观看的分集，请手动选择")
                } else if case .bangumi(_, let epId, _, _) = target, let epId, activePart?.epId != epId {
                    showToast("未找到上次观看的剧集，请手动选择")
                } else {
                    await launchPlayback(partIndex: selectedPartIndex, startPosition: position)
                    guard !Task.isCancelled else { return }
                }
            }

            // Extract dynamic cover color for Screenshot 1 canvas
            Task {
                let paint = await KinoCoverPainter.shared.paint(for: loaded.cover)
                guard !Task.isCancelled, detailToken == token, currentTarget.id == target.id else { return }
                self.coverPaint = paint
            }

            if !loaded.bvid.isEmpty {
                async let stateFetch = bili.fetchUserActionState(aid: loaded.aid, bvid: loaded.bvid)
                async let relatedFetch = bili.fetchRelatedVideos(bvid: loaded.bvid)
                async let creatorFetch: BiliCreatorCard? = loaded.ownerMid > 0 ? (try? await bili.fetchCreatorCard(mid: loaded.ownerMid)) : nil
                async let commentsFetch: BiliCommentsPage? = loaded.aid > 0 ? (try? await bili.fetchVideoComments(aid: loaded.aid, sortMode: .hot, cursor: 0)) : nil

                let loadedActionState = await stateFetch
                guard !Task.isCancelled, detailToken == token, currentTarget.id == target.id else { return }
                self.actionState = loadedActionState
                self.baselineLiked = loadedActionState.liked
                let related = try? await relatedFetch
                guard !Task.isCancelled, detailToken == token, currentTarget.id == target.id else { return }
                self.relatedVideos = related ?? []
                if let card = await creatorFetch {
                    guard !Task.isCancelled, detailToken == token, currentTarget.id == target.id else { return }
                    self.creatorCard = card
                    self.isFollowingCreator = card.isFollowing
                }
                if let commentsPage = await commentsFetch {
                    guard !Task.isCancelled, detailToken == token, currentTarget.id == target.id else { return }
                    self.commentsPreview = commentsPage.items
                    self.totalCommentsCount = commentsPage.totalCount
                }
            }
        } catch {
            guard !Task.isCancelled, detailToken == token, currentTarget.id == target.id else { return }
            self.errorMessage = error.localizedDescription
            self.isLoading = false
        }
    }

    private func startInlinePlayback(partIndex: Int, startPosition: TimeInterval = 0) async {
        guard let detail else { return }
        let collection = detail.playableCollection
        let targetPart = collection.indices.contains(partIndex)
            ? collection[partIndex]
            : BiliVideoPart(index: 0, bvid: detail.bvid, aid: detail.aid, cid: detail.cid, title: "正片", durationSeconds: detail.durationSeconds)
        syncPlayingIdentity(to: targetPart, detail: detail)

        let token = UUID()
        let targetID = currentTarget.id
        launchID = token
        isResolvingPlay = true
        defer { if launchID == token { isResolvingPlay = false } }

        do {
            let bundle = try await bili.resolvePlayback(
                aid: targetPart.aid,
                bvid: targetPart.bvid,
                cid: targetPart.cid,
                epId: targetPart.epId,
                isBangumi: detail.isBangumi,
                preferredQn: preferredQn
            )
            guard !Task.isCancelled, tabActive, launchID == token, targetID == currentTarget.id else { return }
            guard let streamURL = bundle.playbackURL else {
                showToast("未解析到有效播放地址")
                return
            }
            inlineSession.load(url: streamURL, headers: bundle.headers, startPosition: startPosition,
                               autoPlay: true, aid: targetPart.aid, cid: targetPart.cid)
        } catch {
            guard !Task.isCancelled, tabActive, launchID == token, targetID == currentTarget.id else { return }
            showToast("内嵌起播失败：\(error.localizedDescription)")
        }
    }

    private func handleToggleFollow(mid: Int64) async {
        guard bili.isAuthenticated else {
            showingAuthSheet = true
            return
        }
        isTogglingFollow = true
        defer { isTogglingFollow = false }
        let targetFollow = !isFollowingCreator
        do {
            try await bili.modifyCreatorRelation(mid: mid, follow: targetFollow)
            guard detail?.ownerMid == mid else { return }
            isFollowingCreator = targetFollow
            KinoHaptics.shared.tap()
            showToast(targetFollow ? "已关注 UP 主" : "已取消关注")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func handleOfflineCache(_ detail: BiliVideoDetail) async {
        guard !isCachingOffline else { return }
        let collection = detail.playableCollection
        let targetPart = collection.indices.contains(selectedPartIndex)
            ? collection[selectedPartIndex]
            : BiliVideoPart(index: 0, bvid: detail.bvid, aid: detail.aid, cid: detail.cid, title: "正片", durationSeconds: detail.durationSeconds)

        isCachingOffline = true
        defer { isCachingOffline = false }

        do {
            let streamURL = try await bili.offlineMP4(
                bvid: targetPart.bvid, cid: targetPart.cid, epId: targetPart.epId,
                isBangumi: detail.isBangumi, qn: preferredQn
            )
            guard !Task.isCancelled, tabActive, self.detail?.id == detail.id else { return }
            let record = OfflineDownloadManager.shared.enqueue(
                title: detail.title,
                subtitle: targetPart.title,
                posterURL: detail.cover,
                url: streamURL,
                headers: BilibiliClient.playbackHeaders,
                kind: .bilibili
            )
            showToast(record.status == .completed ? "本集已缓存" : "已在离线队列中（最高 1080P）")
            if record.danmuRelativePath == nil && container.store.danmuSettings.enabled {
                Task { @MainActor [bili] in
                    let items = await bili.fetchAllDanmuSegments(cid: targetPart.cid, durationSeconds: Double(targetPart.durationSeconds))
                    let manager = OfflineDownloadManager.shared
                    guard !items.isEmpty, manager.records.contains(where: { $0.id == record.id }) else { return }
                    let snapshot = items.map { item in
                        OfflineDanmuSnapshotItem(time: item.time, text: item.text,
                            colorHex: UInt32(item.color.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0xFFFFFF)
                    }
                    _ = try? manager.saveDanmuSnapshot(snapshot, for: record.id)
                }
            }
        } catch {
            showToast("未能获取完整视频文件，请稍后重试或在线播放")
        }
    }

    private func launchPlayback(partIndex: Int, startPosition: TimeInterval = 0) async {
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
        selectedPartIndex = partIndex
        syncPlayingIdentity(to: targetPart, detail: detail)

        let token = UUID()
        let targetID = currentTarget.id
        launchID = token
        isResolvingPlay = true
        defer { if launchID == token { isResolvingPlay = false } }

        do {
            let bundle = try await bili.resolvePlayback(
                aid: targetPart.aid,
                bvid: targetPart.bvid,
                cid: targetPart.cid,
                epId: targetPart.epId,
                isBangumi: detail.isBangumi,
                preferredQn: preferredQn
            )
            guard !Task.isCancelled, tabActive, launchID == token, targetID == currentTarget.id else { return }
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
                startTime: startPosition,
                preferredEngine: bundle.recommendedEngine,
                episodes: episodes,
                currentEpisodeIndex: min(max(partIndex, 0), max(episodes.count - 1, 0)),
                bilibiliContext: biliCtx
            )
            guard !Task.isCancelled, tabActive, launchID == token, targetID == currentTarget.id else { return }
            inlineSession.pause()
            container.presentPlayer(request: request)
        } catch {
            guard !Task.isCancelled, tabActive, launchID == token, targetID == currentTarget.id else { return }
            showToast("解析播放流失败：\(error.localizedDescription)")
        }
    }

    // MARK: - Interaction Handlers

    private func handleLike(_ detail: BiliVideoDetail) async {
        guard !isTogglingLike else { return }
        guard bili.isAuthenticated else {
            showingAuthSheet = true
            return
        }
        guard !detail.bvid.isEmpty else { return }
        isTogglingLike = true
        defer { isTogglingLike = false }
        do {
            let nextLiked = try await bili.toggleLike(bvid: detail.bvid, currentlyLiked: actionState.liked)
            guard self.detail?.aid == detail.aid else { return }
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
            guard self.detail?.aid == detail.aid else { return }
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
            guard self.detail?.aid == detail.aid else { return }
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
            guard self.detail?.aid == detail.aid else { return }
            actionState = updated
            KinoHaptics.shared.success()
            showToast("一键三连成功！点赞 · 投币 · 收藏")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func handleAddToWatchLater(_ detail: BiliVideoDetail) async {
        guard bili.isAuthenticated else {
            showingAuthSheet = true
            return
        }
        guard !detail.bvid.isEmpty, pendingWatchLater.insert(detail.bvid).inserted else { return }
        defer { pendingWatchLater.remove(detail.bvid) }
        do {
            try await bili.addToWatchLater(bvid: detail.bvid)
            KinoHaptics.shared.tap()
            showToast("已加入稍后再看")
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
            Color.clear
                .aspectRatio(16 / 10, contentMode: .fit)
                .overlay {
                    KinoPosterImage(urlString: card.cover, cornerRadius: 0, placeholderIcon: "play.tv", showBorder: false)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .overlay(alignment: .bottom) {
                    // Official Bilibili card bottom overlay: subtle scrim + views / danmu / duration
                    HStack(spacing: 8) {
                        if card.viewCount > 0 {
                            HStack(spacing: 3) {
                                Image(systemName: "play.square")
                                    .font(.system(size: 9.5, weight: .medium))
                                Text(BiliNumberFormatter.compact(card.viewCount))
                                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                            }
                            .foregroundStyle(.white.opacity(0.94))
                        }
                        if card.danmuCount > 0 {
                            HStack(spacing: 3) {
                                Image(systemName: "text.bubble")
                                    .font(.system(size: 9, weight: .medium))
                                Text(BiliNumberFormatter.compact(card.danmuCount))
                                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                            }
                            .foregroundStyle(.white.opacity(0.88))
                        }
                        Spacer(minLength: 0)
                        if !card.formattedDuration.isEmpty {
                            Text(card.formattedDuration)
                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.white)
                        }
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(
                        LinearGradient(
                            colors: [Color.clear, Color.black.opacity(0.72)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }
                .overlay(alignment: .topLeading) {
                    if let badge = card.badge, !badge.isEmpty {
                        Text(badge)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color(hex: 0xF5B98E))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(Color.black.opacity(0.72), in: Capsule())
                            .overlay {
                                Capsule().strokeBorder(Color(hex: 0xF5B98E).opacity(0.42), lineWidth: 0.5)
                            }
                            .padding(6)
                    }
                }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.5)
                }
                .shadow(color: Color.black.opacity(0.14), radius: 7, x: 0, y: 3)

            Text(card.title)
                .font(KinoTheme.Typography.cardTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .topLeading)

            HStack(spacing: 5) {
                Text("UP")
                    .font(.system(size: 8, weight: .heavy))
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
                    .padding(.horizontal, 2.5)
                    .padding(.vertical, 0.5)
                    .overlay {
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .strokeBorder(KinoTheme.Palette.textTertiary, lineWidth: 0.7)
                    }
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
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// Bilibili-style dates: "刚刚 / 5分钟前 / 3小时前 / 昨天 / 12-01 / 2023-12-01" and a full "2024-12-01 18:30".
enum BiliDateText {
    private static func formatter(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = pattern
        return f
    }

    private static let dayFormatter = formatter("MM-dd")
    private static let yearFormatter = formatter("yyyy-MM-dd")
    private static let fullFormatter = formatter("yyyy-MM-dd HH:mm")

    static func relative(_ timestamp: TimeInterval, now: Date = Date()) -> String {
        guard timestamp > 0 else { return "" }
        let date = Date(timeIntervalSince1970: timestamp)
        let diff = now.timeIntervalSince(date)
        if diff < 60 { return "刚刚" }
        if diff < 3600 { return "\(Int(diff / 60))分钟前" }
        if diff < 86_400 { return "\(Int(diff / 3600))小时前" }
        let calendar = Calendar.current
        if calendar.isDateInYesterday(date) { return "昨天" }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return dayFormatter.string(from: date)
        }
        return yearFormatter.string(from: date)
    }

    static func full(_ timestamp: TimeInterval) -> String {
        guard timestamp > 0 else { return "" }
        return fullFormatter.string(from: Date(timeIntervalSince1970: timestamp))
    }
}

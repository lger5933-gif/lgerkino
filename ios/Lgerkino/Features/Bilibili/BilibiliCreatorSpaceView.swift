import SwiftUI

/// Bilibili UP Creator Space (`up_<mid>`) displaying creator bio, follower/archive stats,
/// live room status, Follow/Unfollow toggle, and sortable archive video grid.
struct BilibiliCreatorSpaceView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var bili: BilibiliClient
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.kinoAccentPalette) private var accentPalette
    @Environment(\.dismiss) private var dismiss

    let mid: Int64
    let initialName: String
    let initialFace: String
    var onSelectVideo: ((BiliDetailTarget) -> Void)? = nil

    @State private var creatorCard: BiliCreatorCard?
    @State private var isFollowing: Bool = false
    @State private var isTogglingFollow: Bool = false
    @State private var order: BiliCreatorArchiveOrder = .pubdate
    @State private var videos: [BiliVideoCard] = []
    @State private var currentPage: Int = 1
    @State private var hasMore: Bool = false
    @State private var isLoading: Bool = true
    @State private var errorMessage: String?
    @State private var toastText: String?
    @State private var viewportWidth: CGFloat = 393

    private var gridColumns: [GridItem] {
        let count = KinoLayoutMetrics.wideCardColumnCount(forWidth: max(280, viewportWidth - 32))
        return KinoLayoutMetrics.gridColumns(count: count, spacing: 12)
    }

    var body: some View {
        ZStack(alignment: .top) {
            ObsidianBackdrop(accentIntensity: 0.78)

            VStack(spacing: 0) {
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

                    Text(creatorCard?.name ?? initialName)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Color.clear
                        .frame(width: 38, height: 38)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 6)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        creatorHeaderCard
                        sortControlBar

                        if isLoading && videos.isEmpty {
                            HStack {
                                Spacer()
                                KinoBreathingDotsView(color: accentPalette.bright)
                                Spacer()
                            }
                            .padding(.vertical, 48)
                        } else if let errorMessage, videos.isEmpty {
                            VStack(spacing: 10) {
                                Text(errorMessage)
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                                Button("重新加载") {
                                    Task { await loadVideos(reset: true) }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(accentPalette.primary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 32)
                        } else {
                            LazyVGrid(columns: gridColumns, spacing: 14) {
                                ForEach(videos) { card in
                                    videoCardCell(card)
                                }
                            }

                            if hasMore {
                                Button {
                                    Task { await loadVideos(reset: false) }
                                } label: {
                                    HStack(spacing: 8) {
                                        if isLoading { KinoIrisLoader().tint(accentPalette.bright) }
                                        Text(isLoading ? "加载中…" : "加载更多投稿")
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(accentPalette.bright)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .kinoLiquidGlass(interactive: true, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .disabled(isLoading)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 40)
                }
                .readViewportWidth($viewportWidth)
                .refreshable {
                    await Task { @MainActor in
                        await loadVideos(reset: true)
                    }.value
                }
            }

            if let toastText {
                Text(toastText)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .kinoLiquidGlass(tint: accentPalette.primary, interactive: false, in: Capsule(style: .continuous))
                    .padding(.top, 56)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .kinoRestoreNavigationPop(showNavigationBar: false)
        .task(id: mid) {
            await loadCreatorAndVideos()
        }
    }

    private var creatorHeaderCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                KinoPosterImage(
                    urlString: creatorCard?.face ?? initialFace,
                    cornerRadius: 30,
                    placeholderIcon: "person.crop.circle.fill",
                    maxPixelSize: 160,
                    showBorder: true
                )
                .frame(width: 60, height: 60)
                .clipShape(Circle())

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(creatorCard?.name ?? initialName)
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                            .lineLimit(1)

                        if creatorCard?.isLive == true {
                            Text("直播中")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(Color(hex: 0xFB7299), in: Capsule(style: .continuous))
                        }
                    }

                    if let card = creatorCard {
                        Text("\(card.formattedFans) 粉丝 · \(card.archiveCount) 个视频")
                            .font(.system(size: 12.5, weight: .medium, design: .rounded).monospacedDigit())
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                    }
                }

                Spacer(minLength: 6)

                Button {
                    Task { await toggleFollow() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isFollowing ? "checkmark" : "plus")
                            .font(.system(size: 12, weight: .bold))
                        Text(isFollowing ? "已关注" : "关注")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(isFollowing ? KinoTheme.Palette.textPrimary : .white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .kinoLiquidGlass(
                        tint: isFollowing ? nil : accentPalette.primary,
                        interactive: true,
                        in: Capsule(style: .continuous)
                    )
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
                .disabled(isTogglingFollow)
            }

            if let sign = creatorCard?.sign, !sign.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(sign)
                    .font(.system(size: 12.5))
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .lineLimit(3)
            }
        }
        .padding(16)
        .kinoLiquidGlass(interactive: false, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var sortControlBar: some View {
        HStack(spacing: 10) {
            Text("全部投稿")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(KinoTheme.Palette.textPrimary)

            Spacer()

            ForEach(BiliCreatorArchiveOrder.allCases) { item in
                Button {
                    guard order != item else { return }
                    KinoHaptics.shared.selection()
                    order = item
                    Task { await loadVideos(reset: true) }
                } label: {
                    Text(item.displayName)
                        .font(.system(size: 12.5, weight: order == item ? .semibold : .medium))
                        .foregroundStyle(order == item ? .white : KinoTheme.Palette.textSecondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(
                            Capsule(style: .continuous)
                                .fill(order == item ? accentPalette.primary : KinoTheme.Palette.surfaceInteractive.opacity(0.82))
                        )
                        .overlay {
                            if order != item {
                                Capsule(style: .continuous)
                                    .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.5)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func videoCardCell(_ card: BiliVideoCard) -> some View {
        Button {
            KinoHaptics.shared.tap()
            onSelectVideo?(.video(bvid: card.bvid, initialCard: card))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear
                    .aspectRatio(16 / 10, contentMode: .fit)
                    .overlay {
                        KinoPosterImage(
                            urlString: card.cover,
                            cornerRadius: 0,
                            maxPixelSize: 420,
                            showBorder: false
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.5)
                    }

                Text(card.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)

                Text("\(BiliCreatorCard.formatMetric(Int(card.viewCount))) 播放 · \(BiliCreatorCard.formatMetric(Int(card.danmuCount))) 弹幕")
                    .font(.system(size: 11, design: .rounded).monospacedDigit())
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
    }

    private func loadCreatorAndVideos() async {
        async let cardTask: BiliCreatorCard? = try? await bili.fetchCreatorCard(mid: mid)
        await loadVideos(reset: true)
        if let card = await cardTask {
            creatorCard = card
            isFollowing = card.isFollowing
        }
    }

    private func loadVideos(reset: Bool) async {
        isLoading = true
        errorMessage = nil
        if reset { currentPage = 1 }
        defer { isLoading = false }

        do {
            let res = try await bili.fetchCreatorVideos(mid: mid, page: currentPage, order: order)
            if reset {
                videos = res.items
            } else {
                let existing = Set(videos.map(\.bvid))
                videos.append(contentsOf: res.items.filter { !existing.contains($0.bvid) })
            }
            hasMore = res.hasMore
            if res.hasMore { currentPage += 1 }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func toggleFollow() async {
        isTogglingFollow = true
        defer { isTogglingFollow = false }
        let targetFollow = !isFollowing
        do {
            try await bili.modifyCreatorRelation(mid: mid, follow: targetFollow)
            isFollowing = targetFollow
            showToast(targetFollow ? "已关注 UP 主" : "已取消关注")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.easeInOut(duration: 0.2)) { toastText = text }
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            withAnimation(.easeInOut(duration: 0.2)) { toastText = nil }
        }
    }
}

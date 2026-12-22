import SwiftUI

/// Half-sheet / full-sheet Bilibili comments drawer with Hot/Latest sorting and nested sub-replies (楼中楼).
struct BilibiliCommentsSheet: View {
    @EnvironmentObject private var bili: BilibiliClient
    @Environment(\.dismiss) private var dismiss
    @Environment(\.kinoAccentPalette) private var accentPalette

    let aid: Int64
    let initialTotalCount: Int
    let initialComments: [BiliCommentItem]

    @State private var sortMode: BiliCommentSortMode = .hot
    @State private var comments: [BiliCommentItem]
    @State private var totalCount: Int
    @State private var nextCursor: Int = 0
    @State private var isEnd: Bool = false
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?

    init(aid: Int64, initialTotalCount: Int, initialComments: [BiliCommentItem]) {
        self.aid = aid
        self.initialTotalCount = initialTotalCount
        self.initialComments = initialComments
        self._comments = State(initialValue: initialComments)
        self._totalCount = State(initialValue: initialTotalCount)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.72)

                VStack(spacing: 0) {
                    sortHeader
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)

                    if isLoading && comments.isEmpty {
                        Spacer()
                        KinoBreathingDotsView(color: accentPalette.bright)
                        Spacer()
                    } else if let errorMessage, comments.isEmpty {
                        Spacer()
                        VStack(spacing: 10) {
                            Image(systemName: "bubble.left.and.exclamationmark.bubble.right")
                                .font(.system(size: 28))
                                .foregroundStyle(accentPalette.primary)
                            Text(errorMessage)
                                .font(.system(size: 13.5))
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                            Button("重试") {
                                Task { await loadComments(reset: true) }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(accentPalette.primary)
                        }
                        Spacer()
                    } else {
                        ScrollView(showsIndicators: false) {
                            LazyVStack(alignment: .leading, spacing: 14) {
                                ForEach(comments) { item in
                                    commentRow(item)
                                }

                                if !isEnd {
                                    Button {
                                        Task { await loadComments(reset: false) }
                                    } label: {
                                        HStack(spacing: 8) {
                                            if isLoading {
                                                KinoIrisLoader().tint(accentPalette.bright)
                                            }
                                            Text(isLoading ? "加载中…" : "加载更多评论")
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(accentPalette.bright)
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .kinoLiquidGlass(interactive: true, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(isLoading)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.bottom, 28)
                        }
                    }
                }
            }
            .navigationTitle("评论 \(totalCount)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(accentPalette.bright)
                }
            }
            .task {
                if comments.isEmpty {
                    await loadComments(reset: true)
                }
            }
        }
    }

    private var sortHeader: some View {
        HStack {
            Text("共 \(totalCount) 条评论")
                .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(KinoTheme.Palette.textSecondary)

            Spacer()

            HStack(spacing: 6) {
                ForEach(BiliCommentSortMode.allCases) { mode in
                    Button {
                        guard sortMode != mode else { return }
                        KinoHaptics.shared.selection()
                        sortMode = mode
                        Task { await loadComments(reset: true) }
                    } label: {
                        Text(mode.displayName)
                            .font(.system(size: 12, weight: sortMode == mode ? .semibold : .medium))
                            .foregroundStyle(sortMode == mode ? .white : KinoTheme.Palette.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(sortMode == mode ? accentPalette.primary : KinoTheme.Palette.surfaceInteractive.opacity(0.82))
                            )
                            .overlay {
                                if sortMode != mode {
                                    Capsule(style: .continuous)
                                        .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.5)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func commentRow(_ item: BiliCommentItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                KinoPosterImage(
                    urlString: item.authorFace,
                    cornerRadius: 16,
                    placeholderIcon: "person.crop.circle.fill",
                    maxPixelSize: 96,
                    showBorder: false
                )
                .frame(width: 32, height: 32)
                .clipShape(Circle())

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(item.authorName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        Spacer()
                        if !item.formattedDate.isEmpty {
                            Text(item.formattedDate)
                                .font(.system(size: 11, design: .rounded).monospacedDigit())
                                .foregroundStyle(KinoTheme.Palette.textTertiary)
                        }
                    }

                    Text(item.content)
                        .font(.system(size: 13.5))
                        .foregroundStyle(KinoTheme.Palette.textPrimary.opacity(0.92))
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 14) {
                        Label("\(item.likeCount)", systemImage: "hand.thumbsup")
                            .font(.system(size: 11.5, design: .rounded).monospacedDigit())
                            .foregroundStyle(KinoTheme.Palette.textSecondary)

                        if item.replyCount > 0 {
                            Label("\(item.replyCount) 条回复", systemImage: "bubble.right")
                                .font(.system(size: 11.5, design: .rounded).monospacedDigit())
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                        }
                    }
                    .padding(.top, 2)

                    if !item.subReplies.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(item.subReplies.prefix(3)) { sub in
                                Text("\(sub.authorName)：\(sub.content)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                                    .lineLimit(3)
                            }
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(KinoTheme.Palette.canvasRecessed.opacity(0.82), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(KinoTheme.Palette.hairlineSubtle, lineWidth: 0.5)
                        }
                        .padding(.top, 4)
                    }
                }
            }
        }
        .padding(12)
        .kinoLiquidGlass(interactive: false, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func loadComments(reset: Bool) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        if reset {
            nextCursor = 0
            isEnd = false
        }
        defer { isLoading = false }

        do {
            let page = try await bili.fetchVideoComments(aid: aid, sortMode: sortMode, cursor: nextCursor)
            totalCount = page.totalCount
            if reset {
                comments = page.items
            } else {
                let existing = Set(comments.map(\.rpid))
                comments.append(contentsOf: page.items.filter { !existing.contains($0.rpid) })
            }
            nextCursor = page.nextCursor
            isEnd = page.isEnd || page.items.isEmpty
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

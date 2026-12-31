import AVKit
import SwiftUI

// MARK: - Minimal Monochrome Half-Sheet Tool Drawer (Long-Press Cover / Pull Down Top)

struct MusicSheetSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var solid
    let palette: MusicCanvasPalette

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !solid {
            // Keep the system sheet's own glass. A second opaque canvas hides its refraction.
            content.preferredColorScheme(palette.preferredColorScheme)
        } else {
            content.background(palette.surface.ignoresSafeArea())
        }
    }
}

struct MusicToolDrawerView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var coordinator: MusicPlayerCoordinator
    let palette: MusicCanvasPalette
    let onSwitchToCinema: () -> Void
    let onOpenDiscover: () -> Void
    let onOpenSettings: () -> Void
    let onOpenShareCard: () -> Void
    let onDismiss: () -> Void

    private enum InlinePanel: Equatable {
        case none
        case queue
        case quality
        case speed
        case timer
        case sourceSwitch
        case comments
    }

    @AppStorage(MusicDynamicMotionIntensity.storageKey) private var dynamicMotionIntensityRaw: String = MusicDynamicMotionIntensity.standard.rawValue
    @State private var showingSound = false
    @State private var activePanel: InlinePanel = .none
    @State private var alternateCandidates: [MusicTrack] = []
    @State private var isLoadingAlternates: Bool = false
    @State private var comments: [MusicComment] = []
    @State private var isLoadingComments: Bool = false
    @State private var commentFailed = false
    @State private var commentTask: Task<Void, Never>?
    @State private var alternateTask: Task<Void, Never>?

    @Environment(\.dynamicTypeSize) private var typeSize

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 6),
              count: typeSize.isAccessibilitySize ? 2 : (typeSize > .large ? 3 : 4))
    }

    private var labelInk: Color { palette.isDark ? .white : palette.titleInk }

    var body: some View {
        VStack(spacing: 0) {
            // Subtle drag indicator
            Capsule()
                .fill(palette.hairline)
                .frame(width: 34, height: 3.5)
                .padding(.top, 10)
                .padding(.bottom, 10)

            // Top bar: Left "切回影视", Right "发现" + "设置"
            HStack(spacing: 6) {
                Button {
                    KinoHaptics.shared.selection()
                    onDismiss()
                    onSwitchToCinema()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "film")
                            .font(.system(size: 13, weight: .medium))
                        Text("切回影视")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(labelInk)
                    .padding(.vertical, 7)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))

                Spacer(minLength: 0)

                Menu {
                    ForEach(RadioPreference.allCases, id: \.self) { mode in
                        Button {
                            coordinator.startRadio(mode)
                            onDismiss()
                        } label: {
                            if coordinator.isPrivateFM && coordinator.radioMode == mode {
                                Label(mode.rawValue, systemImage: "checkmark")
                            } else {
                                Text(mode.rawValue)
                            }
                        }
                    }
                    if coordinator.isPrivateFM {
                        Divider()
                        Button("返回原播放队列") { coordinator.togglePrivateFM() }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(coordinator.isPrivateFM ? palette.vermilion : palette.textTertiary.opacity(0.45))
                            .frame(width: 5.5, height: 5.5)
                        Text("FM")
                            .font(.system(size: 14, weight: .semibold))
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(labelInk)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))

                Button {
                    KinoHaptics.shared.selection()
                    onDismiss()
                    onOpenDiscover()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 12.5, weight: .medium))
                        Text("发现")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(labelInk)
                    .frame(minWidth: 48, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))

                Button {
                    KinoHaptics.shared.selection()
                    onOpenSettings()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 13, weight: .medium))
                        Text("设置")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(labelInk)
                    .frame(minWidth: 48, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 6)

            if let mins = coordinator.sleepTimerRemainingMinutes {
                HStack {
                    Text("定时关闭 \(mins) 分钟")
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(labelInk)
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
            }

            Divider().overlay(palette.hairline)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    let visibleTools = coordinator.store.config.drawerTools.filter { tool in
                        guard tool.isVisible else { return false }
                        if tool.kind == .fmDislike && !coordinator.isPrivateFM {
                            return false
                        }
                        return true
                    }

                    // Use the sheet as a single pane. Glyphs and labels share the
                    // same contrast, without a second lens above each label.
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(visibleTools, id: \.id) { tool in
                            toolTile(tool.kind)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 12)

                    Button { showingSound = true } label: {
                        HStack {
                            Label("音质与调音", systemImage: "slider.horizontal.3")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text("均衡器 · 声场").font(.footnote)
                            Image(systemName: "chevron.right").font(.caption)
                        }
                        .foregroundStyle(labelInk)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .padding(.horizontal, 20)
                    }
                    .buttonStyle(.plain)

                    if coordinator.store.config.isFullScreenDynamicCoverEnabled {
                        HStack(spacing: 8) {
                            Text("律动强度")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(labelInk)
                            Spacer(minLength: 0)
                            HStack(spacing: 2) {
                                ForEach(MusicDynamicMotionIntensity.allCases) { level in
                                    let active = dynamicMotionIntensityRaw == level.rawValue
                                    Button {
                                        KinoHaptics.shared.selection()
                                        withAnimation(reduceMotion ? nil : KinoTheme.Motion.control) {
                                            dynamicMotionIntensityRaw = level.rawValue
                                        }
                                    } label: {
                                        Text(level.title)
                                            .font(.system(size: 14, weight: active ? .bold : .medium))
                                            .foregroundStyle(labelInk)
                                            .frame(width: 58, height: 34)
                                            .background {
                                                if active {
                                                    Capsule().fill(palette.vermilion.opacity(0.2))
                                                }
                                            }
                                            .frame(height: 44)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                                    .accessibilityAddTraits(active ? .isSelected : [])
                                }
                            }
                        }
                        .padding(.horizontal, 20)
                    }

                    // Inline expanded sub-panel (zero layered popup fatigue)
                    if activePanel != .none {
                        Divider().overlay(palette.hairline).padding(.horizontal, 18)
                        inlinePanelBody
                            .padding(.horizontal, 18)
                            .padding(.bottom, 18)
                            .transition(.opacity)
                    }
                }
                .padding(.bottom, 26)
            }
        }
        .onChange(of: coordinator.currentTrack?.id) { _ in
            alternateTask?.cancel()
            commentTask?.cancel()
            comments = []
            alternateCandidates = []
            isLoadingComments = false
            isLoadingAlternates = false
            if activePanel == .sourceSwitch { loadAlternateSources() }
            if activePanel == .comments { loadComments() }
        }
        .onDisappear { alternateTask?.cancel(); commentTask?.cancel() }
        // Keep one continuous tint over the native sheet, including its safe area.
        // Refraction can sample light artwork even when the console behind it is dark.
        .background(palette.canvas.opacity(palette.isDark ? 0.58 : 0.56).ignoresSafeArea())
        .sheet(isPresented: $showingSound) {
            MusicSoundSheet(coordinator: coordinator, palette: palette)
        }
        .modifier(MusicSheetSurface(palette: palette))
    }

    @ViewBuilder
    private func toolTile(_ kind: MusicDrawerToolKind) -> some View {
        let highlighted = isToolActive(kind)
        if kind == .airPlay {
            VStack(spacing: 4) {
                MusicAirPlayRoutePicker(tint: UIColor(labelInk))
                    .frame(width: 44, height: 44)
                    .frame(height: 30)
                toolCaption(kind.title)
            }
            .frame(maxWidth: .infinity, minHeight: 62)
        } else {
            Button { handleToolTap(kind) } label: {
                VStack(spacing: 4) {
                    Image(systemName: toolSymbol(for: kind))
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(kind == .fmDislike || highlighted ? palette.vermilion : labelInk)
                        .frame(height: 30)
                    toolCaption(toolLabel(for: kind))
                }
                .frame(maxWidth: .infinity, minHeight: 62)
                .contentShape(Rectangle())
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
            .accessibilityAddTraits(highlighted ? .isSelected : [])
        }
    }

    private func toolCaption(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(labelInk)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func isToolActive(_ kind: MusicDrawerToolKind) -> Bool {
        switch kind {
        case .dynamicCover: return coordinator.store.config.isFullScreenDynamicCoverEnabled
        case .queue: return activePanel == .queue
        case .playMode: return false
        case .quality: return activePanel == .quality
        case .speed: return activePanel == .speed
        case .sleepTimer: return activePanel == .timer || coordinator.sleepTimerRemainingMinutes != nil
        case .switchSource: return activePanel == .sourceSwitch
        case .comments: return activePanel == .comments
        case .download: return coordinator.currentTrack.map { coordinator.store.isDownloaded($0) } ?? false
        default: return false
        }
    }

    private func toolSymbol(for kind: MusicDrawerToolKind) -> String {
        switch kind {
        case .dynamicCover:
            return coordinator.store.config.isFullScreenDynamicCoverEnabled
                ? "sparkles.rectangle.stack.fill"
                : "sparkles.rectangle.stack"
        case .playMode: return coordinator.playbackMode.sfSymbol
        case .download:
            if let t = coordinator.currentTrack, coordinator.store.isDownloaded(t) {
                return "checkmark.circle"
            }
            return kind.sfSymbol
        default: return kind.sfSymbol
        }
    }

    private func toolLabel(for kind: MusicDrawerToolKind) -> String {
        switch kind {
        case .dynamicCover:
            return coordinator.store.config.isFullScreenDynamicCoverEnabled ? "动效已开" : "全屏动效"
        case .playMode: return coordinator.playbackMode.displayName
        case .download:
            if coordinator.isDownloadingCurrent { return "下载中…" }
            return coordinator.currentTrack.map { coordinator.store.isDownloaded($0) } == true ? "已下载" : kind.title
        case .speed: return String(format: "%.3g× 倍速", coordinator.playbackRate)
        case .quality: return coordinator.store.config.preferredQuality.shortBadge
        case .sleepTimer:
            if let mins = coordinator.sleepTimerRemainingMinutes { return "\(mins) 分钟" }
            return kind.title
        default: return kind.title
        }
    }

    private func handleToolTap(_ kind: MusicDrawerToolKind) {
        KinoHaptics.shared.selection()
        switch kind {
        case .dynamicCover:
            coordinator.store.toggleFullScreenDynamicCover()
            onDismiss()
        case .queue: togglePanel(.queue)
        case .playMode: coordinator.cyclePlaybackMode()
        case .quality: togglePanel(.quality)
        case .switchSource:
            togglePanel(.sourceSwitch)
            if activePanel == .sourceSwitch { loadAlternateSources() }
        case .download: coordinator.downloadCurrentTrack()
        case .sleepTimer: togglePanel(.timer)
        case .speed: togglePanel(.speed)
        case .airPlay: break
        case .comments:
            togglePanel(.comments)
            if activePanel == .comments { loadComments() }
        case .shareCard:
            onOpenShareCard()
        case .fmDislike:
            coordinator.dislikeCurrentFMTrack()
            onDismiss()
        }
    }

    private func togglePanel(_ panel: InlinePanel) {
        withAnimation(reduceMotion ? nil : KinoTheme.Motion.control) {
            activePanel = (activePanel == panel) ? .none : panel
        }
    }

    @ViewBuilder
    private var inlinePanelBody: some View {
        switch activePanel {
        case .none:
            EmptyView()
        case .queue:
            queuePanel
        case .quality:
            qualityPanel
        case .speed:
            speedPanel
        case .timer:
            timerPanel
        case .sourceSwitch:
            sourceSwitchPanel
        case .comments:
            commentsPanel
        }
    }

    private var queuePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("当前队列（\(coordinator.queue.count)）")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                Spacer()
            }
            if coordinator.queue.isEmpty {
                Text("队列为空")
                    .font(.system(size: 13))
                    .foregroundStyle(labelInk)
            } else {
                ForEach(KinoIndexed(coordinator.queue), id: \.element.id) { idx, track in
                    let isCurrent = idx == coordinator.currentIndex
                    HStack(spacing: 12) {
                        Button {
                            coordinator.selectQueueIndex(idx)
                        } label: {
                            HStack(spacing: 10) {
                                Text(isCurrent ? "▶" : String(format: "%02d", idx + 1))
                                    .font(.system(size: 13, design: .monospaced))
                                    .foregroundStyle(labelInk)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(track.title)
                                        .font(.system(size: 14, weight: isCurrent ? .semibold : .regular))
                                        .foregroundStyle(labelInk)
                                        .lineLimit(1)
                                    Text(track.artistDisplay)
                                        .font(.system(size: 13))
                                        .foregroundStyle(labelInk)
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))

                        Button {
                            coordinator.removeFromQueue(at: IndexSet(integer: idx))
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 11))
                                .foregroundStyle(labelInk)
                                .padding(6)
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private var qualityPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("优先音质")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(palette.textPrimary)
            ForEach(MusicAudioQuality.allCases) { q in
                let selected = coordinator.store.config.preferredQuality == q
                Button {
                    coordinator.setQuality(q)
                } label: {
                    HStack {
                        Text(q.displayName)
                            .font(.system(size: 14))
                            .foregroundStyle(palette.textPrimary)
                        Spacer()
                        if selected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(palette.vermilion)
                        }
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
            }
        }
    }

    private var speedPanel: some View {
        let rates: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
        return VStack(alignment: .leading, spacing: 10) {
            Text("播放倍速")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(palette.textPrimary)
            HStack(spacing: 8) {
                ForEach(rates, id: \.self) { r in
                    let selected = abs(coordinator.playbackRate - r) < 0.01
                    Button {
                        coordinator.setPlaybackRate(r)
                    } label: {
                        Text(String(format: "%.2gx", r))
                            .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                            .foregroundStyle(palette.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .kinoLiquidGlass(tint: selected ? palette.vermilion.opacity(0.14) : nil, interactive: true, in: Capsule())
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                }
            }
        }
    }

    private var timerPanel: some View {
        let options: [(String, Int?)] = [("关闭", nil), ("15 分钟", 15), ("30 分钟", 30), ("45 分钟", 45), ("60 分钟", 60)]
        return VStack(alignment: .leading, spacing: 10) {
            Text("定时关闭")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(palette.textPrimary)
            HStack(spacing: 8) {
                ForEach(options, id: \.0) { label, mins in
                    let selected = coordinator.sleepTimerRemainingMinutes == mins
                    Button {
                        coordinator.setSleepTimer(minutes: mins)
                    } label: {
                        Text(label)
                            .font(.system(size: 12, weight: selected ? .semibold : .regular))
                            .foregroundStyle(palette.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .kinoLiquidGlass(tint: selected ? palette.vermilion.opacity(0.14) : nil, interactive: true, in: Capsule())
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                }
            }
        }
    }

    private var sourceSwitchPanel: some View {
        let remembered = coordinator.currentTrack.flatMap { coordinator.store.rememberedSource(for: $0) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("手动换源匹配")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                Spacer()
                if remembered != nil {
                    Button {
                        coordinator.rematchCurrentTrack()
                        onDismiss()
                    } label: {
                        Text("清除记忆重配")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(palette.vermilion)
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                }
            }
            if let remembered {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.vermilion)
                    Text("已记住音源：\(remembered.sourceLabel) · 下次直连免匹配")
                        .font(.system(size: 13))
                        .foregroundStyle(labelInk)
                        .lineLimit(1)
                }
            }
            if isLoadingAlternates {
                ProgressView().tint(palette.textSecondary)
            } else if alternateCandidates.isEmpty {
                Text("未搜索到其他候选音源")
                    .font(.system(size: 13))
                    .foregroundStyle(labelInk)
            } else {
                ForEach(alternateCandidates) { cand in
                    Button {
                        coordinator.switchToAlternateTrack(cand)
                        onDismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(cand.title)
                                    .font(.system(size: 14))
                                    .foregroundStyle(palette.textPrimary)
                                    .lineLimit(1)
                                Text("\(cand.artistDisplay) · \(cand.sourceLabel)")
                                    .font(.system(size: 13))
                                    .foregroundStyle(labelInk)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "play.circle")
                                .foregroundStyle(labelInk)
                        }
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))
                }
            }
        }
    }

    private var commentsPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("热门评论")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(palette.textPrimary)
            if isLoadingComments {
                ProgressView().tint(palette.textSecondary)
            } else if commentFailed {
                Button("评论加载失败，轻点重试") { loadComments() }
                    .foregroundStyle(palette.textPrimary).frame(minHeight: 44)
            } else if comments.isEmpty {
                Text("暂无评论或当前非网易云曲目")
                    .font(.system(size: 13))
                    .foregroundStyle(labelInk)
            } else {
                ForEach(comments) { c in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(c.authorName)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(labelInk)
                            Spacer()
                            Text("\(c.likedCount) 赞")
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundStyle(labelInk)
                        }
                        Text(c.content)
                            .font(.system(size: 13.5))
                            .foregroundStyle(palette.textPrimary)
                            .lineSpacing(3)
                    }
                    .padding(.vertical, 4)
                    Divider().overlay(palette.hairline)
                }
            }
        }
    }

    private func loadAlternateSources() {
        guard let track = coordinator.currentTrack else { return }
        alternateTask?.cancel()
        isLoadingAlternates = true
        alternateTask = Task { @MainActor in
            let result = await coordinator.router.searchAlternateCandidates(for: track)
            guard !Task.isCancelled, coordinator.currentTrack?.id == track.id else { return }
            alternateCandidates = result
            isLoadingAlternates = false
        }
    }

    private func loadComments() {
        guard let track = coordinator.currentTrack else { return }
        commentTask?.cancel()
        isLoadingComments = true
        commentFailed = false
        commentTask = Task { @MainActor in
            defer { if !Task.isCancelled { isLoadingComments = false } }
            do {
                var id = track.sourceID
                if track.sourceKind != .netease {
                    let query = "\(track.title) \(track.artists.first ?? "")"
                    let matches = try await coordinator.netease.searchTracks(keyword: query, limit: 3)
                    guard !Task.isCancelled else { return }
                    guard let best = MusicSourceRouter.pickBestMatch(for: track, in: matches) else {
                        comments = []
                        return
                    }
                    id = best.sourceID
                }
                let result = try await coordinator.netease.fetchHotComments(songID: id)
                guard !Task.isCancelled, coordinator.currentTrack?.id == track.id else { return }
                comments = result
            } catch {
                guard !Task.isCancelled, coordinator.currentTrack?.id == track.id else { return }
                commentFailed = true
            }
        }
    }
}

#if canImport(UIKit)
struct MusicAirPlayRoutePicker: UIViewRepresentable {
    let tint: UIColor

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = tint
        picker.activeTintColor = UIColor(red: 0.788, green: 0.392, blue: 0.259, alpha: 1)
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tint
    }
}
#endif

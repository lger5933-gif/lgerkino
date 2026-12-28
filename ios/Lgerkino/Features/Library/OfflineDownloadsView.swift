import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Offline Downloads Hub — manage cached MP4/MKV/HLS/Bilibili videos, play offline, and export to iOS Files / AirDrop.
struct OfflineDownloadsView: View {
    @EnvironmentObject private var container: AppContainer
    @ObservedObject private var manager: OfflineDownloadManager

    init(manager: OfflineDownloadManager? = nil) {
        _manager = ObservedObject(wrappedValue: manager ?? .shared)
    }

    @Environment(\.kinoAccentPalette) private var accentPalette

    @State private var exportFileURL: URL?
    @State private var showingExportSheet: Bool = false
    @State private var pendingDelete: OfflineDownloadRecord?
    @State private var exportError: String?
    @State private var preparingExport: String?
    @State private var selectedFilter = 0
    @State private var query = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var filterMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private var filtered: [OfflineDownloadRecord] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return manager.records.filter {
            guard term.isEmpty || ($0.title + " " + $0.subtitle).localizedStandardContains(term) else { return false }
            switch selectedFilter {
            case 1: return $0.status == .completed
            case 2: return $0.status == .queued || $0.status == .downloading
            case 3: return $0.status == .failed || $0.status == .paused
            default: return true
            }
        }
    }

    var body: some View {
        ZStack {
            ObsidianBackdrop(accentIntensity: 0.78)

            if manager.records.isEmpty {
                KinoEmptyState(systemImage: "arrow.down.circle", title: "暂无离线缓存",
                               subtitle: "在影视或哔哩哔哩详情页选择「缓存」。完成后，可在这里离线播放或导出到「文件」。")
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        let results = filtered
                        storageSummaryCard
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(0..<4, id: \.self) { index in
                                    KinoFilterPill(title: ["全部", "已完成", "下载中", "待处理"][index],
                                                   isSelected: selectedFilter == index, namespace: filterMotion,
                                                   horizontalInset: 11) {
                                        withAnimation(reduceMotion ? nil : KinoTheme.Motion.pillGlide) {
                                            selectedFilter = index
                                        }
                                    }
                                }
                            }
                        }
                        if results.isEmpty {
                            KinoEmptyState(systemImage: "magnifyingglass", title: "没有匹配的任务",
                                           actionTitle: "查看全部") {
                                query = ""
                                selectedFilter = 0
                            }
                        }
                        ForEach(results) { record in
                            downloadRow(record)
                        }
                    }
                    .frame(maxWidth: 760, alignment: .leading)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 12)
                    .padding(.bottom, 44)
                }
            }
        }
        .searchable(text: $query, prompt: "搜索片名或集数")
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top) {
            if manager.indexSaveFailed {
                Button("离线列表未保存，请检查剩余空间并轻点重试") { manager.persistIndex() }
                    .font(.footnote).padding(10).frame(minHeight: 44)
                    .kinoLiquidGlass(interactive: true, in: RoundedRectangle(cornerRadius: 14))
                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
            }
        }
        .navigationTitle("离线缓存")
        .navigationBarTitleDisplayMode(.inline)
        .kinoRestoreNavigationPop()
        #if canImport(UIKit)
        .confirmationDialog("删除缓存及其离线弹幕？", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible, presenting: pendingDelete) { record in
            Button("删除", role: .destructive) { manager.cancelOrDelete(id: record.id) }
            Button("取消", role: .cancel) {}
        } message: { record in Text(record.title + " · " + record.subtitle) }
        .alert("无法导出", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(exportError ?? "") }
        .sheet(isPresented: $showingExportSheet, onDismiss: {
            if let url = exportFileURL, url.pathExtension == "zip", url.deletingLastPathComponent() == FileManager.default.temporaryDirectory {
                try? FileManager.default.removeItem(at: url)
            }
            exportFileURL = nil
        }) {
            if let exportFileURL {
                CachedExportSheet(items: [exportFileURL])
            }
        }
        #endif
    }

    private var storageSummaryCard: some View {
        let records = manager.records
        let done = records.filter { $0.status == .completed }.count
        let active = records.filter { $0.status == .queued || $0.status == .downloading }.count
        let failed = records.filter { $0.status == .failed }.count
        let paused = records.count - active - done - failed
        let fraction = Double(done) / Double(max(1, records.count))
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().stroke(accentPalette.stroke.opacity(0.38), lineWidth: 4)
                    Circle().trim(from: 0, to: CGFloat(fraction))
                        .stroke(accentPalette.bright, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(reduceMotion ? nil : KinoTheme.Motion.glide, value: fraction)
                    Image(systemName: done == records.count ? "checkmark" : "arrow.down")
                        .font(.headline).foregroundStyle(accentPalette.bright)
                }
                .frame(width: 42, height: 42)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("已完成 \(done) / \(records.count) · 缓存大小")
                        .font(.caption).foregroundStyle(KinoTheme.Palette.textSecondary)
                    Text(manager.formattedTotalStorage)
                        .font(.system(.title2, design: .rounded).bold().monospacedDigit())
                }
                Spacer(minLength: 0)
                if active + paused + failed > 0 {
                    Menu {
                        if active > 0 {
                            Button("全部暂停（\(active)）") { manager.pauseAll() }
                        }
                        if paused > 0 {
                            Button("继续所有暂停任务（\(paused)）") { manager.resumeAll(.paused) }
                        }
                        if failed > 0 {
                            Button("重试所有失败任务（\(failed)）") { manager.resumeAll(.failed) }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.title2).frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("管理全部缓存任务")
                }
            }
            if active + paused + failed > 0 {
                Divider()
                let stats = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                    : AnyLayout(HStackLayout(spacing: 6))
                stats {
                    statusCount("进行中", count: active, icon: "arrow.down.circle", tint: accentPalette.bright)
                    statusCount("暂停", count: paused, icon: "pause.circle", tint: KinoTheme.Palette.textPrimary)
                    statusCount("失败", count: failed, icon: "exclamationmark.circle", tint: KinoTheme.Palette.liveRed)
                }
            }
        }
        .foregroundStyle(KinoTheme.Palette.textPrimary)
        .padding(18)
        .background(LinearGradient(colors: [accentPalette.glow, .clear], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .kinoLiquidGlass(interactive: false, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func statusCount(_ title: String, count: Int, icon: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .foregroundStyle(count > 0 ? tint : KinoTheme.Palette.textTertiary)
                .accessibilityHidden(true)
            Text("\(title) \(count)").monospacedDigit()
                .foregroundStyle(KinoTheme.Palette.textSecondary)
        }
        .font(.caption.weight(.medium))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func downloadRow(_ record: OfflineDownloadRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            let metadata = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            metadata {
                KinoPosterImage(
                    urlString: record.posterURL,
                    cornerRadius: 10,
                    placeholderIcon: "film",
                    maxPixelSize: 220,
                    showBorder: true,
                    fallbackTitle: record.title
                )
                .frame(width: 86, height: 54)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text(record.title)
                        .font(.headline)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .lineLimit(2)

                    if !record.subtitle.isEmpty {
                        Text(record.subtitle).font(.caption).lineLimit(1).foregroundStyle(KinoTheme.Palette.textSecondary)
                    }
                    Text(statusDescription(record))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(record.status == .failed ? KinoTheme.Palette.liveRed : KinoTheme.Palette.textSecondary)
                        .lineLimit(record.status == .failed ? 4 : 2)

                    if record.status == .downloading || record.status == .queued || (record.status == .paused && record.progress > 0) {
                        if record.progress > 0 {
                            ProgressView(value: record.progress)
                                .tint(record.status == .paused ? KinoTheme.Palette.textSecondary : accentPalette.primary)
                                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: record.progress)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 6) {
                if record.status == .completed && !typeSize.isAccessibilitySize {
                    Label("可离线播放", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.medium)).foregroundStyle(accentPalette.bright)
                }
                Spacer(minLength: 0)
                if record.status == .completed, let fileURL = manager.localFileURL(for: record) {
                    Button {
                        KinoHaptics.shared.tap()
                        playOffline(record: record, fileURL: fileURL)
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .kinoLiquidGlass(tint: accentPalette.primary, interactive: true, in: Circle())
                    }
                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                    .accessibilityLabel("播放缓存")
                    Button {
                        KinoHaptics.shared.tap()
                        export(fileURL, id: record.id)
                    } label: {
                        Image(systemName: preparingExport == record.id ? "hourglass" : "square.and.arrow.up")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                            .frame(width: 44, height: 44)
                            .kinoLiquidGlass(interactive: true, in: Circle())
                    }
                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                    .disabled(preparingExport != nil)
                    .accessibilityLabel(fileURL.pathExtension == "m3u8" ? "导出完整分片压缩包" : "导出视频")
                } else if record.status == .downloading || record.status == .queued {
                    Button { manager.pause(id: record.id) } label: {
                        Label("暂停下载", systemImage: "pause.fill")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .kinoLiquidGlass(interactive: true, in: Capsule())
                    }
                    .buttonStyle(KinoPressButtonStyle())
                    .foregroundStyle(accentPalette.bright)
                    .accessibilityLabel("暂停下载")
                } else if record.status == .failed || record.status == .paused {
                    Button {
                        KinoHaptics.shared.tap()
                        manager.retry(id: record.id)
                    } label: {
                        Label(record.status == .paused ? "继续下载" : "重试下载",
                              systemImage: record.status == .paused ? "arrow.down" : "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(accentPalette.bright)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .kinoLiquidGlass(interactive: true, in: Capsule())
                    }
                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                    .accessibilityLabel(record.status == .paused ? "继续下载" : "重试下载")
                }

                Button(role: .destructive) {
                    KinoHaptics.shared.tap()
                    pendingDelete = record
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.liveRed)
                        .frame(width: 44, height: 44)
                        .kinoLiquidGlass(interactive: true, in: Circle())
                }
                .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                .accessibilityLabel("删除缓存")
                .disabled(preparingExport == record.id)
            }
        }
        .padding(12)
        .kinoLiquidGlass(interactive: false, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func statusDescription(_ record: OfflineDownloadRecord) -> String {
        switch record.status {
        case .queued:
            return "等待下载"
        case .downloading:
            if record.progress <= 0 { return "正在下载 · " + record.formattedSize }
            return String(format: "缓存中 %d%% · %@", Int((record.progress * 100).rounded()), record.formattedSize)
        case .completed:
            let danmuTag = record.danmuRelativePath != nil ? " · 含离线弹幕" : ""
            return "已完成 · \(record.formattedSize)\(danmuTag)"
        case .paused:
            return "已暂停 · \(Int((record.progress * 100).rounded()))%"
        case .failed:
            return "失败：\(record.errorMessage ?? "未知错误")"
        }
    }

    private func export(_ url: URL, id: String) {
        guard preparingExport == nil else { return }
        preparingExport = id
        Task {
            defer { preparingExport = nil }
            do {
                exportFileURL = try await Task.detached(priority: .userInitiated) {
                    guard FileManager.default.fileExists(atPath: url.path) else { throw OfflineIssue.missing }
                    guard url.pathExtension == "m3u8" else { return url }
                    guard OfflineValidation.localPlaylistComplete(url) else { throw OfflineIssue.missing }
                    let archive = FileManager.default.temporaryDirectory.appendingPathComponent("Lgerkino-\(UUID()).zip")
                    var coordinationError: NSError?
                    var copyError: Error?
                    NSFileCoordinator().coordinate(readingItemAt: url.deletingLastPathComponent(), options: .forUploading, error: &coordinationError) { zipped in
                        do { try FileManager.default.copyItem(at: zipped, to: archive) } catch { copyError = error }
                    }
                    if let error = coordinationError { throw error }
                    if let error = copyError { throw error }
                    return archive
                }.value
                showingExportSheet = true
            } catch { exportError = error.localizedDescription }
        }
    }

    private func playOffline(record: OfflineDownloadRecord, fileURL: URL) {
        let ep = PlaybackEpisode(id: record.id, title: record.subtitle, url: fileURL, headers: [:])
        let req = PlaybackMediaRequest(
            id: "offline-\(record.id)",
            title: record.title,
            subtitle: "离线缓存 · \(record.subtitle)",
            url: fileURL,
            headers: [:],
            isLive: false,
            startTime: 0,
            preferredEngine: fileURL.pathExtension == "m3u8" ? .ffmpeg : .auto,
            episodes: [ep],
            currentEpisodeIndex: 0
        )
        container.presentPlayer(request: req)
    }
}

#if canImport(UIKit)
/// Native iOS Share / Export to Files / AirDrop sheet for cached media files.
struct CachedExportSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
#endif

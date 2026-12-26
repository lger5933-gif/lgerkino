import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Offline Downloads Hub — manage cached MP4/MKV/HLS/Bilibili videos, play offline, and export to iOS Files / AirDrop.
struct OfflineDownloadsView: View {
    @EnvironmentObject private var container: AppContainer
    @ObservedObject private var manager = OfflineDownloadManager.shared
    @Environment(\.kinoAccentPalette) private var accentPalette

    @State private var exportFileURL: URL?
    @State private var showingExportSheet: Bool = false
    @State private var pendingDelete: OfflineDownloadRecord?
    @State private var exportError: String?
    @State private var preparingExport: String?
    @State private var selectedFilter = 0

    private var filtered: [OfflineDownloadRecord] {
        manager.records.filter {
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
                VStack(spacing: 14) {
                    Image(systemName: "arrow.down.circle.dotted")
                        .font(.system(size: 46, weight: .light))
                        .foregroundStyle(accentPalette.bright)
                    Text("暂无离线缓存")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Text("在视频或 Bilibili 详情页点击「缓存」按钮即可离线保存，支持 HLS 去广告切片下载与导出到「文件」App。")
                        .font(.system(size: 13.5))
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 36)
                }
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        storageSummaryCard
                        Picker("任务状态", selection: $selectedFilter) {
                            Text("全部").tag(0)
                            Text("已完成").tag(1)
                            Text("下载中").tag(2)
                            Text("待处理").tag(3)
                        }
                        .pickerStyle(.segmented)
                        if filtered.isEmpty {
                            Text("此分类暂无任务").foregroundStyle(KinoTheme.Palette.textSecondary)
                                .frame(maxWidth: .infinity).padding(.vertical, 36)
                        }
                        ForEach(filtered) { record in
                            downloadRow(record)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 44)
                }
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
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("已占用本地空间")
                    .font(.system(size: 12.5))
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                Text(manager.formattedTotalStorage)
                    .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
            }
            Spacer()
            Text("\(manager.records.count) 个任务")
                .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(accentPalette.bright)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .kinoLiquidGlass(interactive: false, in: Capsule(style: .continuous))
        }
        .padding(16)
        .kinoLiquidGlass(interactive: false, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func downloadRow(_ record: OfflineDownloadRecord) -> some View {
        HStack(spacing: 12) {
            KinoPosterImage(
                urlString: record.posterURL,
                cornerRadius: 10,
                placeholderIcon: "film",
                maxPixelSize: 220,
                showBorder: true
            )
            .frame(width: 86, height: 54)

            VStack(alignment: .leading, spacing: 4) {
                Text(record.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .lineLimit(1)

                if !record.subtitle.isEmpty {
                    Text(record.subtitle).font(.caption).lineLimit(1).foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                Text(statusDescription(record))
                    .font(.system(size: 11.5, design: .rounded).monospacedDigit())
                    .foregroundStyle(record.status == .failed ? KinoTheme.Palette.liveRed : KinoTheme.Palette.textSecondary)
                    .lineLimit(record.status == .failed ? 4 : 2)

                if record.status == .downloading || record.status == .queued {
                    if record.progress > 0 {
                        ProgressView(value: record.progress).tint(accentPalette.primary)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
            }

            Spacer(minLength: 4)

            HStack(spacing: 8) {
                if record.status == .completed, let fileURL = manager.localFileURL(for: record) {
                    Button {
                        KinoHaptics.shared.tap()
                        playOffline(record: record, fileURL: fileURL)
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .kinoLiquidGlass(tint: accentPalette.primary, interactive: true, in: Circle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        KinoHaptics.shared.tap()
                        export(fileURL, id: record.id)
                    } label: {
                        Image(systemName: preparingExport == record.id ? "hourglass" : "square.and.arrow.up")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                            .frame(width: 34, height: 34)
                            .kinoLiquidGlass(interactive: true, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(preparingExport != nil)
                    .accessibilityLabel(fileURL.pathExtension == "m3u8" ? "导出完整分片压缩包" : "导出视频")
                } else if record.status == .downloading || record.status == .queued {
                    Button { manager.pause(id: record.id) } label: {
                        Image(systemName: "pause.fill").frame(width: 40, height: 40)
                    }
                    .foregroundStyle(accentPalette.bright)
                    .accessibilityLabel("暂停下载")
                } else if record.status == .failed || record.status == .paused {
                    Button {
                        KinoHaptics.shared.tap()
                        manager.retry(id: record.id)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(accentPalette.bright)
                            .frame(width: 34, height: 34)
                            .kinoLiquidGlass(interactive: true, in: Circle())
                    }
                    .buttonStyle(.plain)
                }

                Button(role: .destructive) {
                    KinoHaptics.shared.tap()
                    pendingDelete = record
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.liveRed)
                        .frame(width: 34, height: 34)
                        .kinoLiquidGlass(interactive: true, in: Circle())
                }
                .buttonStyle(.plain)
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

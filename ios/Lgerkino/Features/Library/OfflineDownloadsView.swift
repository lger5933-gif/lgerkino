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
                    VStack(alignment: .leading, spacing: 14) {
                        storageSummaryCard

                        ForEach(manager.records) { record in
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
        .sheet(isPresented: $showingExportSheet) {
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

                Text(statusDescription(record))
                    .font(.system(size: 11.5, design: .rounded).monospacedDigit())
                    .foregroundStyle(record.status == .failed ? KinoTheme.Palette.liveRed : KinoTheme.Palette.textSecondary)
                    .lineLimit(1)

                if record.status == .downloading || record.status == .queued {
                    ProgressView(value: record.progress)
                        .tint(accentPalette.primary)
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
                        exportFileURL = fileURL
                        showingExportSheet = true
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                            .frame(width: 34, height: 34)
                            .kinoLiquidGlass(interactive: true, in: Circle())
                    }
                    .buttonStyle(.plain)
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
                    manager.cancelOrDelete(id: record.id)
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
            return "等待队列中 · \(record.subtitle)"
        case .downloading:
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
            preferredEngine: .auto,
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

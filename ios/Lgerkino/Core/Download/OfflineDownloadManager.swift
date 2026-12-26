import Foundation
import SwiftUI
import AVFoundation

enum OfflineValidation {
    static func check(_ response: URLResponse, bytes: Int64) throws {
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, bytes > 0,
              http.expectedContentLength < 0 || http.expectedContentLength == bytes || http.value(forHTTPHeaderField: "Content-Encoding") != nil,
              !(http.mimeType ?? "").contains("html"), !(http.mimeType ?? "").contains("json")
        else { throw URLError(.badServerResponse) }
    }

    static func supportsPlaylist(_ text: String) -> Bool {
        let upper = text.uppercased()
        return upper.hasPrefix("#EXTM3U") && upper.contains("#EXTINF:") && upper.contains("#EXT-X-ENDLIST")
            && !["#EXT-X-STREAM-INF", "#EXT-X-BYTERANGE", "#EXT-X-MAP", "#EXT-X-KEY", "URI="].contains { upper.contains($0) }
    }

    static func checkMovie(_ url: URL) async throws {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        let video = try await asset.loadTracks(withMediaType: .video)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        guard duration.seconds.isFinite, duration.seconds > 0, !video.isEmpty, !audio.isEmpty,
              try await asset.load(.isPlayable) else { throw URLError(.cannotDecodeContentData) }
    }
}

// MARK: - Offline Download Models

public enum OfflineMediaKind: String, Codable, Hashable, Sendable {
    case directFile
    case hlsPlaylist
    case bilibili
}

public enum OfflineDownloadStatus: String, Codable, Hashable, Sendable {
    case queued
    case downloading
    case completed
    case failed
    case paused
}

public struct OfflineDownloadRecord: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let posterURL: String
    public let kind: OfflineMediaKind
    public let sourceURL: String
    public let headers: [String: String]
    public var status: OfflineDownloadStatus
    public var progress: Double
    public var byteSize: Int64
    public var localRelativePath: String?
    public var danmuRelativePath: String?
    public var errorMessage: String?
    public let createdAt: TimeInterval

    public init(
        id: String = UUID().uuidString,
        title: String,
        subtitle: String,
        posterURL: String,
        kind: OfflineMediaKind,
        sourceURL: String,
        headers: [String: String] = [:],
        status: OfflineDownloadStatus = .queued,
        progress: Double = 0,
        byteSize: Int64 = 0,
        localRelativePath: String? = nil,
        danmuRelativePath: String? = nil,
        errorMessage: String? = nil,
        createdAt: TimeInterval = Date().timeIntervalSince1970
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.posterURL = posterURL
        self.kind = kind
        self.sourceURL = sourceURL
        self.headers = headers
        self.status = status
        self.progress = progress
        self.byteSize = byteSize
        self.localRelativePath = localRelativePath
        self.danmuRelativePath = danmuRelativePath
        self.errorMessage = errorMessage
        self.createdAt = createdAt
    }

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: max(0, byteSize), countStyle: .file)
    }
}

public struct OfflineDanmuSnapshotItem: Codable, Hashable, Sendable {
    public let time: Double
    public let text: String
    public let colorHex: UInt32

    public init(time: Double, text: String, colorHex: UInt32 = 0xFFFFFF) {
        self.time = time
        self.text = text
        self.colorHex = colorHex
    }
}

// MARK: - Pure Local HLS Rewriter (Unit-Testable)

public enum OfflineHLSRewriter {
    /// Extracts segment URLs from a sanitized `.m3u8` and produces a local relative playlist (`seg_0000.ts`, ...).
    public static func rewriteForLocalStorage(
        sanitizedPlaylist: String
    ) -> (localPlaylist: String, segmentURLs: [(localName: String, remoteURL: String)]) {
        let lines = sanitizedPlaylist
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")

        var outLines: [String] = []
        var segments: [(localName: String, remoteURL: String)] = []
        var segIndex = 0

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix("#") {
                outLines.append(trimmed)
            } else {
                let ext = URL(string: trimmed)?.pathExtension.lowercased()
                let safeExt = (ext == "m4s" || ext == "mp4" || ext == "ts") ? (ext ?? "ts") : "ts"
                let localName = String(format: "seg_%04d.%@", segIndex, safeExt)
                segIndex += 1
                segments.append((localName: localName, remoteURL: trimmed))
                outLines.append(localName)
            }
        }

        return (outLines.joined(separator: "\n"), segments)
    }
}

// MARK: - Persistent Offline Download Manager

@MainActor
public final class OfflineDownloadManager: ObservableObject {
    public static let shared = OfflineDownloadManager()

    @Published public private(set) var records: [OfflineDownloadRecord] = []

    public let rootDirectory: URL
    private let indexFileURL: URL
    private var activeTasks: [String: Task<Void, Never>] = [:]
    private let maxConcurrentDownloads = 2

    public init(rootDirectory: URL? = nil) {
        if let rootDirectory {
            self.rootDirectory = rootDirectory
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.rootDirectory = docs.appendingPathComponent("OfflineCache", isDirectory: true)
        }
        self.indexFileURL = self.rootDirectory.appendingPathComponent("index.json")
        try? FileManager.default.createDirectory(at: self.rootDirectory, withIntermediateDirectories: true)
        loadIndex()
    }

    public var totalStorageBytes: Int64 {
        records.reduce(0) { $0 + max(0, $1.byteSize) }
    }

    public var formattedTotalStorage: String {
        ByteCountFormatter.string(fromByteCount: totalStorageBytes, countStyle: .file)
    }

    public func localFileURL(for record: OfflineDownloadRecord) -> URL? {
        guard let rel = record.localRelativePath else { return nil }
        return rootDirectory.appendingPathComponent(rel)
    }

    public func saveDanmuSnapshot(_ items: [OfflineDanmuSnapshotItem], for recordId: String) throws -> String {
        let dir = rootDirectory.appendingPathComponent(recordId, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let relPath = "\(recordId)/danmu.json"
        let url = rootDirectory.appendingPathComponent(relPath)
        let data = try JSONEncoder().encode(items)
        try data.write(to: url, options: .atomic)
        if let idx = records.firstIndex(where: { $0.id == recordId }) {
            records[idx].danmuRelativePath = relPath
            persistIndex()
        }
        return relPath
    }

    public func loadDanmuSnapshot(for record: OfflineDownloadRecord) -> [OfflineDanmuSnapshotItem] {
        guard let rel = record.danmuRelativePath else { return [] }
        let url = rootDirectory.appendingPathComponent(rel)
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([OfflineDanmuSnapshotItem].self, from: data) else {
            return []
        }
        return decoded
    }

    @discardableResult
    public func enqueue(
        title: String,
        subtitle: String,
        posterURL: String,
        url: URL,
        headers: [String: String] = [:],
        kind: OfflineMediaKind? = nil,
        danmuSnapshot: [OfflineDanmuSnapshotItem]? = nil
    ) -> OfflineDownloadRecord {
        let resolvedKind: OfflineMediaKind = kind ?? {
            let lower = url.absoluteString.lowercased()
            if lower.contains(".m3u8") { return .hlsPlaylist }
            return .directFile
        }()

        let record = OfflineDownloadRecord(
            title: title,
            subtitle: subtitle,
            posterURL: posterURL,
            kind: resolvedKind,
            sourceURL: url.absoluteString,
            headers: headers,
            status: .queued
        )
        records.insert(record, at: 0)
        persistIndex()

        if let danmuSnapshot, !danmuSnapshot.isEmpty {
            _ = try? saveDanmuSnapshot(danmuSnapshot, for: record.id)
        }

        pumpQueue()
        return record
    }

    public func cancelOrDelete(id: String) {
        activeTasks[id]?.cancel()
        activeTasks.removeValue(forKey: id)
        let dir = rootDirectory.appendingPathComponent(id, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        records.removeAll { $0.id == id }
        persistIndex()
        pumpQueue()
    }

    public func retry(id: String) {
        guard activeTasks[id] == nil, let idx = records.firstIndex(where: { $0.id == id }),
              records[idx].status == .failed || records[idx].status == .paused else { return }
        records[idx].status = .queued
        records[idx].errorMessage = nil
        records[idx].progress = 0
        persistIndex()
        pumpQueue()
    }

    private func pumpQueue() {
        while activeTasks.count < maxConcurrentDownloads,
              let next = records.first(where: { $0.status == .queued }) {
            startDownload(record: next)
        }
    }

    private func startDownload(record: OfflineDownloadRecord) {
        updateRecord(id: record.id) {
            $0.status = .downloading
            $0.errorMessage = nil
        }

        let task = Task { [weak self] in
            guard let self else { return }
            do {
                guard let remoteURL = URL(string: record.sourceURL) else {
                    throw URLError(.badURL)
                }
                let itemDir = self.rootDirectory.appendingPathComponent(record.id, isDirectory: true)
                try FileManager.default.createDirectory(at: itemDir, withIntermediateDirectories: true)

                if record.kind == .bilibili && ["m3u8", "mpd"].contains(remoteURL.pathExtension.lowercased()) {
                    throw URLError(.unsupportedURL)
                }
                if record.kind == .hlsPlaylist {
                    try await self.downloadHLS(record: record, remoteURL: remoteURL, itemDir: itemDir)
                } else {
                    try await self.downloadDirect(record: record, remoteURL: remoteURL, itemDir: itemDir)
                }

                try Task.checkCancellation()
                self.updateRecord(id: record.id) {
                    $0.status = .completed
                    $0.progress = 1.0
                }
            } catch is CancellationError {
                self.updateRecord(id: record.id) {
                    $0.status = .paused
                }
            } catch {
                self.updateRecord(id: record.id) {
                    $0.status = .failed
                    $0.errorMessage = error.localizedDescription
                }
            }
            self.activeTasks.removeValue(forKey: record.id)
            self.pumpQueue()
        }

        activeTasks[record.id] = task
    }

    private func downloadDirect(record: OfflineDownloadRecord, remoteURL: URL, itemDir: URL) async throws {
        var req = URLRequest(url: remoteURL)
        req.timeoutInterval = 60
        for (k, v) in record.headers { req.setValue(v, forHTTPHeaderField: k) }

        let (tempURL, response) = try await URLSession.shared.download(for: req)
        try Task.checkCancellation()

        let bytes = try tempURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        try OfflineValidation.check(response, bytes: Int64(bytes))
        let ext = record.kind == .bilibili || remoteURL.pathExtension.isEmpty ? "mp4" : remoteURL.pathExtension
        let fileName = "media.\(ext)"
        let destURL = itemDir.appendingPathComponent(fileName)
        if FileManager.default.fileExists(atPath: destURL.path) {
            try FileManager.default.removeItem(at: destURL)
        }
        try FileManager.default.moveItem(at: tempURL, to: destURL)

        if record.kind == .bilibili {
            do {
                try await OfflineValidation.checkMovie(destURL)
                try Task.checkCancellation()
            } catch {
                try? FileManager.default.removeItem(at: destURL)
                throw error
            }
        }
        let size = Int64(bytes)

        updateRecord(id: record.id) {
            $0.localRelativePath = "\(record.id)/\(fileName)"
            $0.byteSize = max(0, size)
            $0.progress = 1.0
        }
    }

    private func downloadHLS(record: OfflineDownloadRecord, remoteURL: URL, itemDir: URL) async throws {
        var req = URLRequest(url: remoteURL)
        req.timeoutInterval = 20
        for (k, v) in record.headers { req.setValue(v, forHTTPHeaderField: k) }

        let (data, response) = try await URLSession.shared.data(for: req)
        let finalURL = response.url ?? remoteURL
        let rawM3U8 = String(data: data, encoding: .utf8) ?? ""
        try OfflineValidation.check(response, bytes: Int64(data.count))
        guard OfflineValidation.supportsPlaylist(rawM3U8) else { throw URLError(.unsupportedURL) }
        let sanitized = HLSM3U8Sanitizer.sanitize(playlist: rawM3U8, baseURL: finalURL)
        let rewritten = OfflineHLSRewriter.rewriteForLocalStorage(sanitizedPlaylist: sanitized.sanitizedPlaylist)

        let total = rewritten.segmentURLs.count
        guard total > 0 else { throw URLError(.zeroByteResource) }
        var totalBytes: Int64 = 0

        for (idx, seg) in rewritten.segmentURLs.enumerated() {
            try Task.checkCancellation()
            guard let segURL = URL(string: seg.remoteURL) else { throw URLError(.badURL) }
            var segReq = URLRequest(url: segURL)
            segReq.timeoutInterval = 20
            for (k, v) in record.headers { segReq.setValue(v, forHTTPHeaderField: k) }

            let (segData, segmentResponse) = try await URLSession.shared.data(for: segReq)
            try Task.checkCancellation()
            try OfflineValidation.check(segmentResponse, bytes: Int64(segData.count))
            let segDest = itemDir.appendingPathComponent(seg.localName)
            try await Self.writeSegment(segData, to: segDest)
            totalBytes += Int64(segData.count)

            let frac = Double(idx + 1) / Double(total)
            guard idx == total - 1 || idx % max(1, total / 50) == 0 else { continue }
            updateRecord(id: record.id) {
                $0.progress = min(0.99, frac)
                $0.byteSize = totalBytes
            }
        }

        let localM3U8URL = itemDir.appendingPathComponent("local.m3u8")
        try Data(rewritten.localPlaylist.utf8).write(to: localM3U8URL, options: .atomic)

        updateRecord(id: record.id) {
            $0.localRelativePath = "\(record.id)/local.m3u8"
            $0.byteSize = totalBytes
        }
    }

    private nonisolated static func writeSegment(_ data: Data, to destination: URL) async throws {
        try Task.checkCancellation()
        try data.write(to: destination, options: .atomic)
    }

    private func updateRecord(id: String, mutate: (inout OfflineDownloadRecord) -> Void) {
        guard let idx = records.firstIndex(where: { $0.id == id }) else { return }
        mutate(&records[idx])
        persistIndex()
    }

    public func persistIndex() {
        if let data = try? JSONEncoder().encode(records) {
            try? data.write(to: indexFileURL, options: .atomic)
        }
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexFileURL),
              let decoded = try? JSONDecoder().decode([OfflineDownloadRecord].self, from: data) else {
            records = []
            return
        }
        // Any previously downloading tasks become paused on cold restart
        records = decoded.map { rec in
            var copy = rec
            if copy.status == .completed {
                let file = copy.localRelativePath.map { rootDirectory.appendingPathComponent($0) }
                if file.map({ FileManager.default.fileExists(atPath: $0.path) }) != true ||
                    (copy.kind == .bilibili && ["m3u8", "mpd"].contains(file?.pathExtension.lowercased() ?? "")) {
                    copy.status = .failed
                    copy.errorMessage = "本地视频不完整，请从视频详情重新缓存"
                }
            }
            if copy.status == .downloading || copy.status == .queued {
                copy.status = .paused
            }
            return copy
        }
    }
}

import Foundation
import SwiftUI
import AVFoundation
import CryptoKit

enum OfflineIssue: LocalizedError {
    case unsupported, missing, invalidMedia
    var errorDescription: String? {
        switch self {
        case .unsupported: return "该线路使用加密、独立音轨或分段范围，请换一条可缓存的线路。"
        case .missing: return "本地文件不完整，请重新缓存。"
        case .invalidMedia: return "返回内容不是有效的视频文件，请检查片源或换线。"
        }
    }
}

private final class FileProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let report: @Sendable (Int64, Int64) -> Void
    private var lastUpdate: TimeInterval = -1

    init(report: @escaping @Sendable (Int64, Int64) -> Void) { self.report = report }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastUpdate >= 0.5 else { return }
        lastUpdate = now
        report(totalBytesWritten, totalBytesExpectedToWrite)
    }
}

enum OfflineValidation {
    static func check(_ response: URLResponse, bytes: Int64) throws {
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, bytes > 0,
              http.expectedContentLength < 0 || http.expectedContentLength == bytes || http.value(forHTTPHeaderField: "Content-Encoding") != nil,
              !(http.mimeType ?? "").contains("html"), !(http.mimeType ?? "").contains("json")
        else { throw URLError(.badServerResponse) }
    }

    // Only complete initialization files are supported. Never ignore range attributes.
    static func mapURI(_ line: String) -> String? {
        let prefix = "#EXT-X-MAP:URI=\""
        guard line.hasPrefix(prefix), line.hasSuffix("\""), line.count > prefix.count + 1 else { return nil }
        let uri = String(line.dropFirst(prefix.count).dropLast())
        guard !uri.contains("\""), !uri.contains(where: { $0.isWhitespace }) else { return nil }
        return uri
    }

    static func supportsPlaylist(_ text: String) -> Bool {
        let lines = text.split(whereSeparator: { $0.isNewline }).map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.first == "#EXTM3U" else { return false }
        var pending = false, ended = false, hasMedia = false, pendingMap = false
        for line in lines where !line.isEmpty {
            if line.hasPrefix("#EXT-X-MAP") {
                guard !ended, !pending, !pendingMap, mapURI(line) != nil else { return false }
                pendingMap = true
            } else if line.hasPrefix("#EXTINF:") {
                guard !pending, !ended else { return false }
                pending = true
            } else if line == "#EXT-X-ENDLIST" {
                guard !pending, !pendingMap, !ended else { return false }
                ended = true
            } else if line.hasPrefix("#") {
                let upper = line.uppercased()
                if ["#EXT-X-STREAM-INF", "#EXT-X-BYTERANGE", "#EXT-X-KEY", "#EXT-X-GAP", "URI="].contains(where: { upper.contains($0) }) { return false }
            } else {
                guard pending else { return false }
                hasMedia = true
                pending = false
                pendingMap = false
            }
        }
        return ended && hasMedia
    }

    static func webURL(_ raw: String, relativeTo base: URL) -> URL? {
        guard let url = URL(string: raw, relativeTo: base)?.absoluteURL,
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return nil }
        return url
    }

    static func variant(in master: String, base: URL) -> URL? {
        let lines = master.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        var best: (Int, URL)?
        for (index, line) in lines.enumerated() where line.hasPrefix("#EXT-X-STREAM-INF:") {
            guard index + 1 < lines.count, !lines[index + 1].hasPrefix("#"),
                  !line.contains("AUDIO="), !line.contains("VIDEO="),
                  let url = webURL(lines[index + 1], relativeTo: base) else { continue }
            let bandwidth = line.components(separatedBy: "BANDWIDTH=").dropFirst().first
                .flatMap { Int($0.prefix(while: { $0.isNumber })) } ?? 0
            if bandwidth > (best?.0 ?? -1) { best = (bandwidth, url) }
        }
        return best?.1
    }

    static func localPlaylistComplete(_ url: URL) -> Bool {
        guard let text = try? String(contentsOf: url, encoding: .utf8), supportsPlaylist(text) else { return false }
        let paths = text.components(separatedBy: .newlines).compactMap { raw -> String? in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let map = mapURI(line) { return map }
            return line.isEmpty || line.hasPrefix("#") ? nil : line
        }
        return paths.allSatisfy { path in
            guard path.hasPrefix("seg_"), !path.contains("/"), !path.contains("..") else { return false }
            let file = url.deletingLastPathComponent().appendingPathComponent(path)
            return ((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) > 0
        }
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
        var maps: [String: String] = [:]

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if let uri = OfflineValidation.mapURI(trimmed) {
                let name = maps[uri] ?? "seg_init_\(maps.count).mp4"
                if maps[uri] == nil {
                    maps[uri] = name
                    segments.append((localName: name, remoteURL: uri))
                }
                outLines.append("#EXT-X-MAP:URI=\"\(name)\"")
            } else if trimmed.hasPrefix("#") {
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

    @Published private(set) var indexSaveFailed = false
    @Published public private(set) var records: [OfflineDownloadRecord] = []

    public let rootDirectory: URL
    private let indexFileURL: URL
    private var activeTasks: [String: Task<Void, Never>] = [:]
    private let maxConcurrentDownloads = 2
    private var runs: [String: UUID] = [:]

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

        if let existing = records.first(where: {
            $0.sourceURL == url.absoluteString && $0.title == title && $0.subtitle == subtitle
                && $0.status != .failed
        }) {
            if existing.status == .paused { retry(id: existing.id) }
            return records.first(where: { $0.id == existing.id }) ?? existing
        }
        // Reuse the partial HLS files when retrying the same episode from its detail page.
        if let failed = records.first(where: {
            $0.status == .failed && $0.sourceURL == url.absoluteString && $0.title == title &&
            $0.subtitle == subtitle && $0.kind == resolvedKind && $0.headers == headers
        }) {
            if let danmuSnapshot, !danmuSnapshot.isEmpty {
                _ = try? saveDanmuSnapshot(danmuSnapshot, for: failed.id)
            }
            retry(id: failed.id)
            return records.first(where: { $0.id == failed.id }) ?? failed
        }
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

    public func pauseAll() {
        for i in records.indices where records[i].status == .downloading || records[i].status == .queued {
            activeTasks[records[i].id]?.cancel()
            records[i].status = .paused
        }
        persistIndex()
    }

    public func resumeAll(_ status: OfflineDownloadStatus) {
        guard status == .paused || status == .failed else { return }
        for i in records.indices where records[i].status == status {
            records[i].status = .queued
            records[i].errorMessage = nil
            if records[i].kind != .hlsPlaylist {
                records[i].progress = 0
                records[i].byteSize = 0
            }
        }
        persistIndex()
        pumpQueue()
    }

    public func pause(id: String) {
        guard let record = records.first(where: { $0.id == id }),
              record.status == .downloading || record.status == .queued else { return }
        activeTasks[id]?.cancel()
        updateRecord(id: id) { $0.status = .paused }
        pumpQueue()
    }

    public func cancelOrDelete(id: String) {
        guard records.contains(where: { $0.id == id }), !id.isEmpty, !id.contains("/"), !id.contains(".."), id != "." else { return }
        runs[id] = nil
        activeTasks[id]?.cancel()
        activeTasks.removeValue(forKey: id)
        let dir = rootDirectory.appendingPathComponent(id, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        records.removeAll { $0.id == id }
        persistIndex()
        pumpQueue()
    }

    public func retry(id: String) {
        guard let idx = records.firstIndex(where: { $0.id == id }),
              records[idx].status == .failed || records[idx].status == .paused else { return }
        records[idx].status = .queued
        records[idx].errorMessage = nil
        if records[idx].kind != .hlsPlaylist {
            records[idx].progress = 0
            records[idx].byteSize = 0
        }
        persistIndex()
        pumpQueue()
    }

    private func pumpQueue() {
        while activeTasks.count < maxConcurrentDownloads,
              let next = records.last(where: { $0.status == .queued && activeTasks[$0.id] == nil }) {
            startDownload(record: next)
        }
    }

    private func startDownload(record: OfflineDownloadRecord) {
        updateRecord(id: record.id) {
            $0.status = .downloading
            $0.errorMessage = nil
        }

        let run = UUID()
        runs[record.id] = run
        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.runs[record.id] == run {
                    self.runs[record.id] = nil
                    self.activeTasks[record.id] = nil
                    self.pumpQueue()
                }
            }
            do {
                try Task.checkCancellation()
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
                    try await self.downloadDirect(record: record, remoteURL: remoteURL, itemDir: itemDir, run: run)
                }

                try Task.checkCancellation()
                self.updateRecord(id: record.id) {
                    $0.status = .completed
                    $0.progress = 1.0
                }
            } catch {
                guard !Task.isCancelled, self.runs[record.id] == run else { return }
                self.updateRecord(id: record.id) {
                    $0.status = .failed
                    if record.kind != .hlsPlaylist { $0.byteSize = 0; $0.progress = 0 }
                    $0.errorMessage = error.localizedDescription
                }
            }
        }

        activeTasks[record.id] = task
    }

    private func downloadDirect(record: OfflineDownloadRecord, remoteURL: URL, itemDir: URL, run: UUID) async throws {
        var req = URLRequest(url: remoteURL)
        req.timeoutInterval = 60
        for (k, v) in record.headers { req.setValue(v, forHTTPHeaderField: k) }

        let progress = FileProgress { [weak self] received, expected in
            Task { @MainActor in
                guard let self, self.runs[record.id] == run,
                      let i = self.records.firstIndex(where: { $0.id == record.id && $0.status == .downloading }) else { return }
                self.records[i].byteSize = received
                if expected > 0 { self.records[i].progress = min(0.99, Double(received) / Double(expected)) }
            }
        }
        let (tempURL, response) = try await URLSession.shared.download(for: req, delegate: progress)
        defer { try? FileManager.default.removeItem(at: tempURL) }
        try Task.checkCancellation()

        let bytes = try tempURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        try OfflineValidation.check(response, bytes: Int64(bytes))
        let handle = try FileHandle(forReadingFrom: tempURL)
        let prefix = try handle.read(upToCount: 512) ?? Data()
        try handle.close()
        let marker = String(decoding: prefix, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if marker.hasPrefix("#extm3u"), record.kind != .bilibili {
            try await downloadHLS(record: record, remoteURL: remoteURL, itemDir: itemDir)
            return
        }
        guard !marker.hasPrefix("<"), !marker.hasPrefix("{"), !marker.hasPrefix("#extm3u"),
              bytes >= 1024 else { throw OfflineIssue.invalidMedia }
        let suffix = (response.url ?? remoteURL).pathExtension.lowercased()
        let ext = ["mp4","mkv","mov","flv","webm","m4v","avi","ts"].contains(suffix) ? suffix : "mp4"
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

    private func downloadHLS(record: OfflineDownloadRecord, remoteURL: URL, itemDir: URL, depth: Int = 0) async throws {
        guard depth <= 2 else { throw OfflineIssue.unsupported }
        var req = URLRequest(url: remoteURL)
        req.timeoutInterval = 20
        for (k, v) in record.headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, response) = try await URLSession.shared.data(for: req)
        try Task.checkCancellation()
        try OfflineValidation.check(response, bytes: Int64(data.count))
        let finalURL = response.url ?? remoteURL
        let raw = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.contains("#EXT-X-STREAM-INF:") {
            guard let variant = OfflineValidation.variant(in: raw, base: finalURL) else { throw OfflineIssue.unsupported }
            try await downloadHLS(record: record, remoteURL: variant, itemDir: itemDir, depth: depth + 1)
            return
        }
        guard OfflineValidation.supportsPlaylist(raw) else { throw OfflineIssue.unsupported }
        // A discontinuity may inherit its initialization file from a previous block.
        // Preserve every block for fragmented MP4, resolving relative URLs at download time.
        let sanitized = raw.contains("#EXT-X-MAP:") ? raw : HLSM3U8Sanitizer.sanitize(playlist: raw, baseURL: finalURL).sanitizedPlaylist
        let plan = OfflineHLSRewriter.rewriteForLocalStorage(sanitizedPlaylist: sanitized)
        let total = plan.segmentURLs.count
        guard total > 0, OfflineValidation.supportsPlaylist(plan.localPlaylist) else { throw OfflineIssue.invalidMedia }
        let stamp = itemDir.appendingPathComponent(".playlist-id")
        let identity = raw.contains("#EXT-X-MAP:") ? finalURL.absoluteString + "\n" + sanitized : sanitized
        let digest = Data(SHA256.hash(data: Data(identity.utf8)))
        if (try? Data(contentsOf: stamp)) != digest {
            for file in try FileManager.default.contentsOfDirectory(at: itemDir, includingPropertiesForKeys: nil)
                where file.lastPathComponent.hasPrefix("seg_") || file.lastPathComponent == "local.m3u8" {
                try FileManager.default.removeItem(at: file)
            }
            try digest.write(to: stamp, options: .atomic)
        }
        var totalBytes: Int64 = 0
        for (index, segment) in plan.segmentURLs.enumerated() {
            try Task.checkCancellation()
            guard let url = OfflineValidation.webURL(segment.remoteURL, relativeTo: finalURL) else { throw URLError(.badURL) }
            let dest = itemDir.appendingPathComponent(segment.localName)
            let stored = (try? dest.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if stored > 0 {
                totalBytes += Int64(stored)
            } else {
                var request = URLRequest(url: url, timeoutInterval: 25)
                for (key, value) in record.headers { request.setValue(value, forHTTPHeaderField: key) }
                for attempt in 0...2 {
                    do {
                        let (bytes, reply) = try await URLSession.shared.data(for: request)
                        try Task.checkCancellation()
                        try OfflineValidation.check(reply, bytes: Int64(bytes.count))
                        let head = String(decoding: bytes.prefix(32), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !head.hasPrefix("<"), !head.hasPrefix("#EXTM3U"), !head.hasPrefix("{") else { throw OfflineIssue.invalidMedia }
                        try await Self.writeSegment(bytes, to: dest)
                        try Task.checkCancellation()
                        totalBytes += Int64(bytes.count)
                        break
                    } catch {
                        try Task.checkCancellation()
                        guard attempt < 2, error is URLError else { throw error }
                        try await Task.sleep(nanoseconds: UInt64(attempt + 1) * 500_000_000)
                    }
                }
            }
            if index == total - 1 || index % max(1, total / 100) == 0 {
                updateRecord(id: record.id) {
                    $0.progress = min(0.99, Double(index + 1) / Double(total))
                    $0.byteSize = totalBytes
                }
            }
        }
        try Task.checkCancellation()
        let local = itemDir.appendingPathComponent("local.m3u8")
        try Data(plan.localPlaylist.utf8).write(to: local, options: .atomic)
        guard OfflineValidation.localPlaylistComplete(local) else { throw OfflineIssue.missing }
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
        do {
            try JSONEncoder().encode(records).write(to: indexFileURL, options: .atomic)
            if indexSaveFailed { indexSaveFailed = false }
        } catch {
            if !indexSaveFailed { indexSaveFailed = true }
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
                    (file.map { $0.pathExtension == "m3u8" && !OfflineValidation.localPlaylistComplete($0) } ?? false) ||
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

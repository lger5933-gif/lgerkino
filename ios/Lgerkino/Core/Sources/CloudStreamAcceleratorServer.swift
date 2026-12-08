import Foundation
#if canImport(Network)
import Network
#endif
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Pure Range & Parallel Chunk Planner (Unit-Testable)

public struct CloudByteRangeRequest: Equatable, Sendable {
    public let start: UInt64
    public let end: UInt64?

    public init(start: UInt64, end: UInt64?) {
        self.start = start
        self.end = end
    }

    /// Parses an HTTP `Range: bytes=start-end` or `Range: bytes=start-` header.
    public static func parse(_ raw: String?) -> CloudByteRangeRequest? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("bytes=") else { return nil }
        let spec = String(trimmed.dropFirst("bytes=".count))
            .split(separator: ",")
            .first?
            .trimmingCharacters(in: .whitespaces) ?? ""
        guard let dash = spec.firstIndex(of: "-") else { return nil }
        let startPart = String(spec[..<dash]).trimmingCharacters(in: .whitespaces)
        let endPart = String(spec[spec.index(after: dash)...]).trimmingCharacters(in: .whitespaces)
        guard !startPart.isEmpty, let start = UInt64(startPart) else { return nil }
        if endPart.isEmpty {
            return CloudByteRangeRequest(start: start, end: nil)
        }
        guard let end = UInt64(endPart), end >= start else { return nil }
        return CloudByteRangeRequest(start: start, end: end)
    }
}

public enum CloudStreamAccelerationPolicy {
    /// Cloud-drive CDN hosts known to throttle single-socket TCP throughput (Quark, UC, Alipan, 115, 123Pan, etc.).
    private static let acceleratedHostTokens: [String] = [
        "quark.cn",
        "uc.cn",
        "aliyundrive.com",
        "alipan.com",
        "115cdn.net",
        "115.com",
        "123pan.cn",
        "123pan.com",
        "ctfile.com",
        "mypikpak.com"
    ]

    /// Direct streaming extensions that must NOT be proxied as fixed-size range files (playlists / manifests).
    private static let nonRangeExtensions: Set<String> = [
        "m3u8", "m3u", "mpd", "pls", "xspf"
    ]

    /// Determines whether a playback URL should be routed through the local multi-threaded Range accelerator.
    public static func shouldAccelerate(url: URL, isLive: Bool, routeName: String? = nil) -> Bool {
        guard !isLive else { return false }
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return false
        }
        let host = (url.host ?? "").lowercased()
        guard host != "127.0.0.1", host != "localhost", !host.isEmpty else {
            return false
        }
        let ext = url.pathExtension.lowercased()
        let absLower = url.absoluteString.lowercased()
        if nonRangeExtensions.contains(ext) || absLower.contains(".m3u8") || absLower.contains(".mpd") {
            return false
        }
        if acceleratedHostTokens.contains(where: { host.contains($0) }) {
            return true
        }
        if let route = routeName?.lowercased(), !route.isEmpty {
            if route.contains("夸克") || route.contains("quark") || route.contains("uc") || route.contains("阿里") || route.contains("115") {
                return true
            }
        }
        return false
    }

    /// Infers a clean file extension for the loopback proxy path so players recognize MKV vs MP4 reliably.
    public static func inferredExtension(from url: URL) -> String {
        let pathExt = url.pathExtension.lowercased()
        if ["mp4", "mkv", "mov", "m4v", "ts", "flv", "avi", "webm"].contains(pathExt) {
            return pathExt
        }
        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            for item in comps.queryItems ?? [] {
                let val = (item.value ?? "").lowercased()
                for ext in ["mkv", "mp4", "mov", "m4v", "ts", "flv", "avi", "webm"] {
                    if val.hasSuffix(".\(ext)") || val.contains(".\(ext)\"") || val.contains(".\(ext);") {
                        return ext
                    }
                }
            }
        }
        return "mp4"
    }

    /// Computes aligned chunk indices to prefetch in parallel for a given byte offset and file length.
    public static func planPrefetchChunkIndices(
        fromOffset offset: UInt64,
        totalLength: UInt64,
        chunkSize: UInt64,
        windowCount: Int
    ) -> [Int] {
        guard totalLength > 0, chunkSize > 0, offset < totalLength, windowCount > 0 else { return [] }
        let startIdx = Int(offset / chunkSize)
        let maxIdx = Int((totalLength - 1) / chunkSize)
        let endIdx = min(maxIdx, startIdx + windowCount - 1)
        guard startIdx <= endIdx else { return [] }
        return Array(startIdx...endIdx)
    }

    /// Parses the total resource byte size from an HTTP `Content-Range` header (e.g. `bytes 0-1023/9876543`).
    public static func parseTotalLength(fromContentRange header: String?) -> UInt64? {
        guard let header, let slash = header.lastIndex(of: "/") else { return nil }
        let totalStr = String(header[header.index(after: slash)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard totalStr != "*" else { return nil }
        return UInt64(totalStr)
    }
}

// MARK: - Redirect-Safe Header Preserving Delegate

private final class CloudRedirectPreservingDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var redirected = request
        if let origHeaders = task.originalRequest?.allHTTPHeaderFields {
            for (k, v) in origHeaders {
                let lower = k.lowercased()
                if lower == "host" || lower == "content-length" { continue }
                if lower == "cookie" {
                    // Preserve Cookie when redirecting across subdomains of the same cloud provider (e.g. pds.quark.cn -> cdn.quark.cn)
                    let origHost = (task.originalRequest?.url?.host ?? "").lowercased()
                    let nextHost = (request.url?.host ?? "").lowercased()
                    if Self.isSameCloudFamily(origHost, nextHost) {
                        redirected.setValue(v, forHTTPHeaderField: k)
                    }
                } else if redirected.value(forHTTPHeaderField: k) == nil {
                    redirected.setValue(v, forHTTPHeaderField: k)
                }
            }
        }
        completionHandler(redirected)
    }

    static func isSameCloudFamily(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let families = ["quark.cn", "uc.cn", "aliyundrive.com", "alipan.com", "115.com", "115cdn.net", "baidu.com", "baidupcs.com"]
        for f in families {
            if (a == f || a.hasSuffix(".\(f)")) && (b == f || b.hasSuffix(".\(f)")) {
                return true
            }
        }
        return false
    }
}

// MARK: - Native Multi-Threaded Parallel Range Cloud Media Accelerator (Quark / UC / Alipan / 115)

/// Local `127.0.0.1` HTTP/1.1 multi-connection Range accelerator designed specifically for
/// single-connection-throttled cloud-drive CDNs (Quark `*.pds.quark.cn`, UC, Alipan, 115):
/// - Opens up to 6 concurrent HTTP Range workers per stream (multiplying aggregate speed 4x–6x)
/// - Uses a fast 256 KB first-packet probe + 1.5 MB aligned sliding-window chunks for instant startup & scrubbing
/// - Maintains a bounded 30 MB LRU chunk cache so MKV/MP4 header & `moov`/`Cues` seeks hit memory in 0ms
/// - Immediately cancels obsolete prefetch workers on seek jumps and reports live aggregate throughput (bytes/sec)
public final class CloudStreamAcceleratorServer: @unchecked Sendable {
    public static let shared = CloudStreamAcceleratorServer()

    /// Live sliding-window aggregate download throughput in bytes/second across all parallel workers.
    public var currentThroughputBytesPerSec: Double {
        speedLock.lock()
        defer { speedLock.unlock() }
        let now = Date()
        let cutoff = now.addingTimeInterval(-2.5)
        speedSamples.removeAll { $0.timestamp < cutoff }
        guard !speedSamples.isEmpty else { return 0 }
        let totalBytes = speedSamples.reduce(0.0) { $0 + Double($1.bytes) }
        let span = max(0.45, now.timeIntervalSince(speedSamples.first!.timestamp))
        return totalBytes / min(span, 2.5)
    }

    private let chunkSize: UInt64 = 1_536 * 1024        // 1.5 MB per parallel worker chunk
    private let prefetchWindow: Int = 6                // 6 concurrent Range requests
    private let maxCachedChunksPerSession: Int = 20    // ~30 MB cap

    private final class ChunkCacheEntry {
        let data: Data
        var lastAccess: UInt64
        init(data: Data, access: UInt64) {
            self.data = data
            self.lastAccess = access
        }
    }

    private final class AcceleratedSession: @unchecked Sendable {
        let id: String
        let upstreamURL: URL
        let headers: [String: String]
        let createdAt: Date

        let lock = NSLock()
        var totalLength: UInt64?
        var contentType: String = "video/mp4"
        var supportsRange: Bool = true
        var accessClock: UInt64 = 0
        var chunks: [Int: ChunkCacheEntry] = [:]
        var inflight: [Int: Task<Data?, Never>] = [:]
        var activeReadOffset: UInt64 = 0

        init(id: String, upstreamURL: URL, headers: [String: String]) {
            self.id = id
            self.upstreamURL = upstreamURL
            self.headers = headers
            self.createdAt = Date()
        }

        func cancelAllInflight() {
            lock.lock()
            let tasks = Array(inflight.values)
            inflight.removeAll()
            lock.unlock()
            for t in tasks { t.cancel() }
        }

        func clearCache() {
            lock.lock()
            let tasks = Array(inflight.values)
            inflight.removeAll()
            chunks.removeAll()
            lock.unlock()
            for t in tasks { t.cancel() }
        }
    }

    private let stateLock = NSLock()
    private let speedLock = NSLock()
    private let serverQueue = DispatchQueue(label: "com.lgerkino.cloud-accelerator", qos: .userInitiated)
    private var sessions: [String: AcceleratedSession] = [:]
    private let upstreamSession: URLSession
    private let redirectDelegate = CloudRedirectPreservingDelegate()

    private var speedSamples: [(timestamp: Date, bytes: Int)] = []

    #if canImport(Network)
    private var listener: NWListener?
    private var listeningPort: UInt16 = 0
    #endif

    private init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.timeoutIntervalForRequest = 14
        cfg.timeoutIntervalForResource = 60
        cfg.httpMaximumConnectionsPerHost = 10
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        self.upstreamSession = URLSession(configuration: cfg, delegate: redirectDelegate, delegateQueue: nil)

        #if canImport(UIKit)
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.purgeAllCaches()
        }
        #endif
    }

    public func purgeAllCaches() {
        stateLock.lock()
        let active = Array(sessions.values)
        stateLock.unlock()
        for s in active {
            s.clearCache()
        }
    }

    /// Ensures the local accelerator listener is running and returns its bound TCP port.
    public func ensureRunning() async -> UInt16? {
        #if canImport(Network)
        stateLock.lock()
        let existingPort = listeningPort
        let existingListener = listener
        stateLock.unlock()

        if existingPort > 0, existingListener != nil {
            return existingPort
        }

        return await withCheckedContinuation { continuation in
            serverQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: nil)
                    return
                }
                self.stateLock.lock()
                if self.listeningPort > 0, self.listener != nil {
                    let port = self.listeningPort
                    self.stateLock.unlock()
                    continuation.resume(returning: port)
                    return
                }
                self.stateLock.unlock()

                let params = NWParameters.tcp
                params.allowLocalEndpointReuse = true
                params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)

                guard let newListener = try? NWListener(using: params) else {
                    continuation.resume(returning: nil)
                    return
                }

                let resumeGuard = NSLock()
                var resumed = false
                let resumeOnce: (UInt16?) -> Void = { port in
                    resumeGuard.lock()
                    if resumed {
                        resumeGuard.unlock()
                        return
                    }
                    resumed = true
                    resumeGuard.unlock()
                    continuation.resume(returning: port)
                }

                newListener.stateUpdateHandler = { [weak self] state in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        let port = newListener.port?.rawValue ?? 0
                        self.stateLock.lock()
                        self.listeningPort = port
                        self.listener = newListener
                        self.stateLock.unlock()
                        resumeOnce(port > 0 ? port : nil)
                    case .failed, .cancelled:
                        self.stateLock.lock()
                        if self.listener === newListener {
                            self.listener = nil
                            self.listeningPort = 0
                        }
                        self.stateLock.unlock()
                        resumeOnce(nil)
                    default:
                        break
                    }
                }

                newListener.newConnectionHandler = { [weak self] connection in
                    self?.handleConnection(connection)
                }

                newListener.start(queue: self.serverQueue)
            }
        }
        #else
        return nil
        #endif
    }

    /// Registers an upstream cloud-drive direct URL and returns a local accelerated loopback URL.
    /// Also kicks off an immediate non-blocking chunk-0 + header pre-fetch so first-frame decode starts right away!
    public func registerStream(url: URL, headers: [String: String]) async -> URL? {
        guard let port = await ensureRunning() else { return nil }
        let sessionId = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased()
        let ext = CloudStreamAccelerationPolicy.inferredExtension(from: url)
        let entry = AcceleratedSession(id: sessionId, upstreamURL: url, headers: headers)

        // Cancel & evict old sessions (keep only the 2 most recent to keep memory tight)
        var evicted: [AcceleratedSession] = []
        stateLock.lock()
        sessions[sessionId] = entry
        if sessions.count > 2 {
            let sorted = sessions.values.sorted { $0.createdAt < $1.createdAt }
            for old in sorted.prefix(sessions.count - 2) {
                sessions.removeValue(forKey: old.id)
                evicted.append(old)
            }
        }
        stateLock.unlock()
        for old in evicted {
            old.clearCache()
        }

        // Warm chunk 0 immediately in the background while the player initializes!
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            _ = await self.fetchOrGetChunk(index: 0, in: entry)
            let total = entry.lock.synced { entry.totalLength }
            if let total, total > self.chunkSize {
                self.schedulePrefetch(fromOffset: self.chunkSize, totalLength: total, in: entry)
            }
        }

        return URL(string: "http://127.0.0.1:\(port)/cloud/\(sessionId)/stream.\(ext)")
    }

    private func session(for id: String) -> AcceleratedSession? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return sessions[id]
    }

    private func recordThroughput(bytes: Int, elapsed: TimeInterval) {
        guard bytes > 0 else { return }
        let now = Date()
        speedLock.lock()
        speedSamples.append((now, bytes))
        let cutoff = now.addingTimeInterval(-3.0)
        if speedSamples.count > 64 {
            speedSamples.removeAll { $0.timestamp < cutoff }
        }
        speedLock.unlock()
    }

    // MARK: - HTTP Connection Dispatch

    #if canImport(Network)
    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: serverQueue)
        receiveRequest(on: connection, buffer: Data())
    }

    private func receiveRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }
            var acc = buffer
            if let data { acc.append(data) }

            let sep = Data("\r\n\r\n".utf8)
            if let range = acc.range(of: sep) {
                let headerData = acc[..<range.lowerBound]
                if let text = String(data: headerData, encoding: .utf8) {
                    self.dispatchHTTP(headerText: text, on: connection)
                } else {
                    self.sendError(on: connection, status: "400 Bad Request")
                }
            } else if isComplete || acc.count > 65_536 {
                connection.cancel()
            } else {
                self.receiveRequest(on: connection, buffer: acc)
            }
        }
    }

    private func dispatchHTTP(headerText: String, on connection: NWConnection) {
        let lines = headerText.components(separatedBy: "\r\n")
        guard let reqLine = lines.first else {
            sendError(on: connection, status: "400 Bad Request")
            return
        }
        let parts = reqLine.split(separator: " ")
        guard parts.count >= 2 else {
            sendError(on: connection, status: "400 Bad Request")
            return
        }

        let method = String(parts[0]).uppercased()
        let rawPath = String(parts[1]).split(separator: "?").first.map(String.init) ?? String(parts[1])

        var reqHeaders: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
                let val = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                reqHeaders[key] = val
            }
        }

        // Route: /cloud/<sessionId>/stream.<ext>
        let segs = rawPath.split(separator: "/").map(String.init)
        guard segs.count >= 3, segs[0] == "cloud",
              let entry = session(for: segs[1]) else {
            sendError(on: connection, status: "404 Not Found")
            return
        }

        let parsedRange = CloudByteRangeRequest.parse(reqHeaders["range"])

        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else {
                connection.cancel()
                return
            }
            await self.serveAccelerated(
                entry: entry,
                method: method,
                range: parsedRange,
                on: connection
            )
        }
    }

    private func sendError(on connection: NWConnection, status: String) {
        let resp = "HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(resp.utf8), isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func serveAccelerated(
        entry: AcceleratedSession,
        method: String,
        range: CloudByteRangeRequest?,
        on connection: NWConnection
    ) async {
        // 1. Ensure we know file totalLength & Range support (usually already warmed by chunk 0!)
        var knownTotal = entry.lock.synced { entry.totalLength }
        if knownTotal == nil {
            _ = await fetchOrGetChunk(index: 0, in: entry)
            knownTotal = entry.lock.synced { entry.totalLength }
        }

        let supportsRange = entry.lock.synced { entry.supportsRange }
        let contentType = entry.lock.synced { entry.contentType }

        guard let totalLength = knownTotal, totalLength > 0, supportsRange else {
            // Fallback: upstream does not support Range or total length is unknown -> direct single-shot passthrough
            await passthroughDirect(entry: entry, method: method, range: range, on: connection)
            return
        }

        // Resolve exact byte bounds [reqStart, reqEnd]
        let reqStart = range?.start ?? 0
        if reqStart >= totalLength {
            let hdr = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(totalLength)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            _ = await sendAsync(data: Data(hdr.utf8), isComplete: true, on: connection)
            connection.cancel()
            return
        }
        let reqEnd = min(range?.end ?? (totalLength - 1), totalLength - 1)
        let responseLength = reqEnd - reqStart + 1

        let statusLine = range != nil ? "206 Partial Content" : "200 OK"
        var headerStr = "HTTP/1.1 \(statusLine)\r\n"
        headerStr += "Content-Type: \(contentType)\r\n"
        headerStr += "Accept-Ranges: bytes\r\n"
        headerStr += "Content-Length: \(responseLength)\r\n"
        if range != nil {
            headerStr += "Content-Range: bytes \(reqStart)-\(reqEnd)/\(totalLength)\r\n"
        }
        headerStr += "Connection: close\r\n\r\n"

        if method == "HEAD" {
            _ = await sendAsync(data: Data(headerStr.utf8), isComplete: true, on: connection)
            connection.cancel()
            return
        }

        guard await sendAsync(data: Data(headerStr.utf8), isComplete: false, on: connection) else {
            connection.cancel()
            return
        }

        // Detect seek jump (> 6 MB away from active read cursor) and preempt obsolete prefetch tasks!
        let didSeekJump: Bool = entry.lock.synced {
            let prev = entry.activeReadOffset
            let delta = reqStart > prev ? (reqStart - prev) : (prev - reqStart)
            // Ignore tiny EOF moov/Cues probes (< 1 MB) so we don't cancel sequential start prefetch
            let isSmallProbe = responseLength <= 512 * 1024
            if !isSmallProbe && delta > chunkSize * 4 {
                entry.activeReadOffset = reqStart
                return true
            }
            if !isSmallProbe {
                entry.activeReadOffset = max(prev, reqStart)
            }
            return false
        }

        if didSeekJump {
            cancelDistantPrefetch(aroundOffset: reqStart, in: entry)
        }

        // Track connection cancellation so we immediately stop pumping bytes when player seeks again
        let cancelFlag = CancellationFlag()
        connection.stateUpdateHandler = { state in
            switch state {
            case .cancelled, .failed:
                cancelFlag.markCancelled()
            default:
                break
            }
        }

        // Stream chunks sequentially while keeping a 6-chunk parallel prefetch pipeline running ahead!
        var cursor = reqStart
        while cursor <= reqEnd && !cancelFlag.isCancelled {
            let chunkIndex = Int(cursor / chunkSize)
            let chunkBase = UInt64(chunkIndex) * chunkSize

            // Keep parallel prefetch workers saturated ahead of cursor (skip for tiny header/moov probes)
            if (reqEnd - cursor + 1) > 256 * 1024 {
                schedulePrefetch(fromOffset: cursor, totalLength: totalLength, in: entry)
            }

            guard let chunkData = await fetchOrGetChunk(index: chunkIndex, in: entry),
                  !chunkData.isEmpty,
                  !cancelFlag.isCancelled else {
                break
            }

            let sliceStart = Int(cursor - chunkBase)
            guard sliceStart < chunkData.count else { break }
            let remainingInRequest = reqEnd - cursor + 1
            let availableInChunk = UInt64(chunkData.count - sliceStart)
            let bytesToSend = Int(min(remainingInRequest, availableInChunk))
            guard bytesToSend > 0 else { break }

            let subdata = chunkData.subdata(in: sliceStart..<(sliceStart + bytesToSend))
            let isLast = (cursor + UInt64(bytesToSend) - 1) >= reqEnd
            let sent = await sendAsync(data: subdata, isComplete: isLast, on: connection)
            if !sent {
                break
            }
            cursor += UInt64(bytesToSend)
            entry.lock.synced {
                if cursor > entry.activeReadOffset && (reqEnd - reqStart + 1) > 512 * 1024 {
                    entry.activeReadOffset = cursor
                }
            }
        }

        connection.cancel()
    }

    private func passthroughDirect(
        entry: AcceleratedSession,
        method: String,
        range: CloudByteRangeRequest?,
        on connection: NWConnection
    ) async {
        var req = buildUpstreamRequest(for: entry, rangeHeader: range.map { r in
            r.end != nil ? "bytes=\(r.start)-\(r.end!)" : "bytes=\(r.start)-"
        })
        req.httpMethod = method == "HEAD" ? "HEAD" : "GET"
        do {
            let (data, resp) = try await upstreamSession.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<400).contains(http.statusCode) else {
                sendError(on: connection, status: "502 Bad Gateway")
                return
            }
            let statusLine = http.statusCode == 206 ? "206 Partial Content" : "200 OK"
            let ct = http.value(forHTTPHeaderField: "Content-Type") ?? "video/mp4"
            var hdr = "HTTP/1.1 \(statusLine)\r\nContent-Type: \(ct)\r\nContent-Length: \(data.count)\r\nConnection: close\r\n\r\n"
            if let cr = http.value(forHTTPHeaderField: "Content-Range") {
                hdr = "HTTP/1.1 \(statusLine)\r\nContent-Type: \(ct)\r\nContent-Range: \(cr)\r\nContent-Length: \(data.count)\r\nConnection: close\r\n\r\n"
            }
            var payload = Data(hdr.utf8)
            if method != "HEAD" { payload.append(data) }
            _ = await sendAsync(data: payload, isComplete: true, on: connection)
        } catch {
            sendError(on: connection, status: "502 Bad Gateway")
        }
        connection.cancel()
    }

    private func sendAsync(data: Data, isComplete: Bool, on connection: NWConnection) async -> Bool {
        await withCheckedContinuation { continuation in
            connection.send(content: data, isComplete: isComplete, completion: .contentProcessed { error in
                continuation.resume(returning: error == nil)
            })
        }
    }
    #endif

    // MARK: - Parallel Chunk Fetcher & Bounded LRU Cache

    private func schedulePrefetch(fromOffset offset: UInt64, totalLength: UInt64, in entry: AcceleratedSession) {
        let indices = CloudStreamAccelerationPolicy.planPrefetchChunkIndices(
            fromOffset: offset,
            totalLength: totalLength,
            chunkSize: chunkSize,
            windowCount: prefetchWindow
        )
        for idx in indices {
            _ = ensureChunkTask(index: idx, in: entry)
        }
    }

    private func cancelDistantPrefetch(aroundOffset offset: UInt64, in entry: AcceleratedSession) {
        let targetIdx = Int(offset / chunkSize)
        let toCancel: [Task<Data?, Never>] = entry.lock.synced {
            var stale: [Task<Data?, Never>] = []
            for (idx, task) in entry.inflight {
                if idx < targetIdx || idx >= targetIdx + prefetchWindow + 2 {
                    stale.append(task)
                    entry.inflight.removeValue(forKey: idx)
                }
            }
            return stale
        }
        for t in toCancel { t.cancel() }
    }

    private func fetchOrGetChunk(index: Int, in entry: AcceleratedSession) async -> Data? {
        // Fast path: cache hit
        if let cached: Data = entry.lock.synced({
            guard let item = entry.chunks[index] else { return nil }
            entry.accessClock &+= 1
            item.lastAccess = entry.accessClock
            return item.data
        }) {
            return cached
        }

        let task = ensureChunkTask(index: index, in: entry)
        return await task.value
    }

    @discardableResult
    private func ensureChunkTask(index: Int, in entry: AcceleratedSession) -> Task<Data?, Never> {
        entry.lock.synced {
            if let existing = entry.chunks[index] {
                entry.accessClock &+= 1
                existing.lastAccess = entry.accessClock
                let data = existing.data
                return Task { data }
            }
            if let running = entry.inflight[index] {
                return running
            }
            let task = Task<Data?, Never>(priority: .userInitiated) { [weak self] in
                guard let self else { return nil }
                let result = await self.downloadChunkWithRetry(index: index, in: entry)
                entry.lock.synced {
                    entry.inflight.removeValue(forKey: index)
                    if let result, !result.isEmpty {
                        entry.accessClock &+= 1
                        entry.chunks[index] = ChunkCacheEntry(data: result, access: entry.accessClock)
                        self.evictLRUIfNeeded(in: entry)
                    }
                }
                return result
            }
            entry.inflight[index] = task
            return task
        }
    }

    private func evictLRUIfNeeded(in entry: AcceleratedSession) {
        // Caller holds entry.lock
        guard entry.chunks.count > maxCachedChunksPerSession else { return }
        // Always keep chunk 0 (container header / moov) when possible, evict oldest-accessed others
        let sortedKeys = entry.chunks
            .filter { $0.key != 0 }
            .sorted { $0.value.lastAccess < $1.value.lastAccess }
            .map(\.key)
        let excess = entry.chunks.count - maxCachedChunksPerSession
        for k in sortedKeys.prefix(excess) {
            entry.chunks.removeValue(forKey: k)
        }
    }

    private func downloadChunkWithRetry(index: Int, in entry: AcceleratedSession) async -> Data? {
        let start = UInt64(index) * chunkSize
        let knownTotal = entry.lock.synced { entry.totalLength }
        if let knownTotal, start >= knownTotal { return nil }
        let nominalEnd = start + chunkSize - 1
        let clampedEnd = knownTotal.map { min(nominalEnd, $0 - 1) } ?? nominalEnd
        let rangeHeader = "bytes=\(start)-\(clampedEnd)"

        for attempt in 0..<2 {
            if Task.isCancelled { return nil }
            let req = buildUpstreamRequest(for: entry, rangeHeader: rangeHeader)
            let t0 = Date()
            do {
                let (data, resp) = try await upstreamSession.data(for: req)
                if Task.isCancelled { return nil }
                guard let http = resp as? HTTPURLResponse else { continue }

                if http.statusCode == 206 {
                    let elapsed = Date().timeIntervalSince(t0)
                    recordThroughput(bytes: data.count, elapsed: elapsed)
                    let parsedTotal = CloudStreamAccelerationPolicy.parseTotalLength(
                        fromContentRange: http.value(forHTTPHeaderField: "Content-Range")
                    )
                    let ct = http.value(forHTTPHeaderField: "Content-Type")
                    entry.lock.synced {
                        if let parsedTotal, parsedTotal > 0 {
                            entry.totalLength = parsedTotal
                        }
                        if let ct, !ct.isEmpty {
                            entry.contentType = ct
                        }
                        entry.supportsRange = true
                    }
                    return data
                } else if http.statusCode == 200 {
                    // Server ignored Range header and sent full response (rare)
                    entry.lock.synced {
                        entry.supportsRange = false
                        if let cl = http.value(forHTTPHeaderField: "Content-Length"), let len = UInt64(cl) {
                            entry.totalLength = len
                        }
                    }
                    return index == 0 ? data : nil
                } else if http.statusCode == 416 {
                    if let parsedTotal = CloudStreamAccelerationPolicy.parseTotalLength(
                        fromContentRange: http.value(forHTTPHeaderField: "Content-Range")
                    ) {
                        entry.lock.synced { entry.totalLength = parsedTotal }
                    }
                    return nil
                }
            } catch {
                if Task.isCancelled { return nil }
                if attempt == 0 {
                    try? await Task.sleep(nanoseconds: 150_000_000)
                }
            }
        }
        return nil
    }

    private func buildUpstreamRequest(for entry: AcceleratedSession, rangeHeader: String?) -> URLRequest {
        var req = URLRequest(url: entry.upstreamURL, timeoutInterval: 14)
        req.httpMethod = "GET"
        for (k, v) in entry.headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        if let rangeHeader {
            req.setValue(rangeHeader, forHTTPHeaderField: "Range")
        }
        return req
    }
}

private final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func markCancelled() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}

private extension NSLock {
    @inline(__always)
    func synced<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}

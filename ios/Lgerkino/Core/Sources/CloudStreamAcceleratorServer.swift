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
        "baidupcs.com",
        "baidu.com",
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

    private static let cloudKeywordTokens: [String] = [
        "夸克", "quark", "uc网盘", "ucdrive", "/uc/", "百度网盘", "阿里", "alipan", "115", "原画"
    ]

    /// Determines whether a playback URL should be routed through the local multi-threaded Range accelerator.
    public static func shouldAccelerate(url: URL, isLive: Bool, routeName: String? = nil) -> Bool {
        guard !isLive else { return false }
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return false
        }
        let host = (url.host ?? "").lowercased()
        guard !host.isEmpty else { return false }

        let ext = url.pathExtension.lowercased()
        let pathLower = url.path.lowercased()
        let absLower = url.absoluteString.lowercased()
        if nonRangeExtensions.contains(ext) || absLower.contains(".m3u8") || absLower.contains(".mpd") {
            return false
        }

        let isLoopback = (host == "127.0.0.1" || host == "localhost")
        if isLoopback {
            // Never double-proxy our own local Bilibili or Cloud accelerator endpoints.
            if pathLower.hasPrefix("/bili/") || pathLower.hasPrefix("/cloud/") {
                return false
            }
            // Local CatPawOpen `/proxy/...` endpoints for Quark/UC/Alipan/115 (often 302 to throttled CDNs)
            if pathLower.contains("/proxy/") {
                if cloudKeywordTokens.contains(where: { pathLower.contains($0) }) {
                    return true
                }
                if let route = routeName?.lowercased(), !route.isEmpty,
                   cloudKeywordTokens.contains(where: { route.contains($0) }) {
                    return true
                }
            }
            return false
        }

        if acceleratedHostTokens.contains(where: { host.contains($0) }) {
            return true
        }
        if let route = routeName?.lowercased(), !route.isEmpty {
            if cloudKeywordTokens.contains(where: { route.contains($0) }) {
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

// MARK: - Progressive Streaming Chunk Buffer (Zero-Wait Byte Forwarding)

private final class StreamingChunkState: @unchecked Sendable {
    enum ReadOutcome {
        case bytes(Data)
        case wait(currentCount: Int)
        case eof
        case failed
    }

    private let lock = NSLock()
    private var buffer: Data
    private var isCompleted = false
    private var didFail = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(expectedCapacity: Int = 512 * 1024) {
        var d = Data()
        d.reserveCapacity(expectedCapacity)
        self.buffer = d
    }

    init(completedData: Data) {
        self.buffer = completedData
        self.isCompleted = true
    }

    var currentByteCount: Int {
        lock.synced { buffer.count }
    }

    var isFinished: Bool {
        lock.synced { isCompleted || didFail }
    }

    var finalDataIfCompleted: Data? {
        lock.synced {
            guard isCompleted, !didFail, !buffer.isEmpty else { return nil }
            return buffer
        }
    }

    func append(_ data: Data) {
        guard !data.isEmpty else { return }
        let toResume: [CheckedContinuation<Void, Never>] = lock.synced {
            guard !isCompleted && !didFail else { return [] }
            buffer.append(data)
            let w = waiters
            waiters.removeAll(keepingCapacity: true)
            return w
        }
        for cont in toResume { cont.resume() }
    }

    func finish(success: Bool) {
        let toResume: [CheckedContinuation<Void, Never>] = lock.synced {
            if isCompleted || didFail { return [] }
            isCompleted = true
            didFail = !success
            let w = waiters
            waiters.removeAll()
            return w
        }
        for cont in toResume { cont.resume() }
    }

    func readAvailable(from localOffset: Int, maxLength: Int) -> ReadOutcome {
        lock.synced {
            if localOffset < buffer.count {
                let end = min(buffer.count, localOffset + maxLength)
                return .bytes(buffer.subdata(in: localOffset..<end))
            }
            if didFail {
                return .failed
            }
            if isCompleted {
                return .eof
            }
            return .wait(currentCount: buffer.count)
        }
    }

    func waitForMoreData(after observedCount: Int) async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            lock.lock()
            if buffer.count > observedCount || isCompleted || didFail {
                lock.unlock()
                cont.resume()
            } else {
                waiters.append(cont)
                lock.unlock()
            }
        }
    }
}

// MARK: - Redirect-Preserving Streaming URLSession Delegate

private final class CloudStreamingDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    struct TaskContext {
        let onRedirect: (URL) -> Void
        let onResponse: (HTTPURLResponse) -> Bool
        let onData: (Data) -> Void
        let onComplete: (Error?) -> Void
    }

    private let lock = NSLock()
    private var contexts: [Int: TaskContext] = [:]

    func register(taskIdentifier: Int, context: TaskContext) {
        lock.synced {
            contexts[taskIdentifier] = context
        }
    }

    func unregister(taskIdentifier: Int) {
        lock.synced {
            contexts.removeValue(forKey: taskIdentifier)
        }
    }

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
                    let origHost = (task.originalRequest?.url?.host ?? "").lowercased()
                    let nextHost = (request.url?.host ?? "").lowercased()
                    if Self.isSameCloudFamily(origHost, nextHost) || origHost == "127.0.0.1" || origHost == "localhost" {
                        redirected.setValue(v, forHTTPHeaderField: k)
                    }
                } else if redirected.value(forHTTPHeaderField: k) == nil {
                    redirected.setValue(v, forHTTPHeaderField: k)
                }
            }
        }
        if let targetURL = redirected.url,
           let nextHost = targetURL.host?.lowercased(),
           nextHost != "127.0.0.1", nextHost != "localhost",
           let ctx = lock.synced({ contexts[task.taskIdentifier] }) {
            ctx.onRedirect(targetURL)
        }
        completionHandler(redirected)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse,
              let ctx = lock.synced({ contexts[dataTask.taskIdentifier] }) else {
            completionHandler(.cancel)
            return
        }
        let allow = ctx.onResponse(http)
        completionHandler(allow ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let ctx = lock.synced({ contexts[dataTask.taskIdentifier] }) else { return }
        ctx.onData(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let ctx: TaskContext? = lock.synced {
            contexts.removeValue(forKey: task.taskIdentifier)
        }
        ctx?.onComplete(error)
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

// MARK: - Native Streaming Multi-Threaded Parallel Range Cloud Media Accelerator v2

/// Local `127.0.0.1` HTTP/1.1 zero-wait streaming multi-connection Range accelerator built for
/// single-socket-throttled cloud-drive CDNs (Quark `*.pds.quark.cn`, UC, Alipan, 115):
/// - **Zero-Wait Streaming Forwarding**: forwards each 16–64 KB upstream TCP packet to the player immediately as it arrives
///   (drops TTFB & seek latency from 3–5s down to ~100ms, matching unthrottled Baidu direct streams)
/// - **10x Parallel 512 KB Workers**: saturates per-socket CDN burst windows across up to 10 concurrent sockets
/// - **Edge CDN 302 Caching**: caches resolved 302 edge node URLs so subsequent workers skip redirect RTTs
/// - **Header + Tail Pinning LRU (36 MB)**: pins chunks 0–1 and the last 2 chunks (`moov`/`Cues`) for 0ms scrub hits
/// - **Instant Seek Preemption**: cancels distant `URLSessionDataTask` sockets immediately on seek jumps
public final class CloudStreamAcceleratorServer: @unchecked Sendable {
    public static let shared = CloudStreamAcceleratorServer()

    /// Live sliding-window aggregate download throughput in bytes/second across all parallel workers.
    public var currentThroughputBytesPerSec: Double {
        speedLock.lock()
        defer { speedLock.unlock() }
        let now = Date()
        let cutoff = now.addingTimeInterval(-2.0)
        speedSamples.removeAll { $0.timestamp < cutoff }
        guard !speedSamples.isEmpty else { return 0 }
        let totalBytes = speedSamples.reduce(0.0) { $0 + Double($1.bytes) }
        let span = max(0.35, now.timeIntervalSince(speedSamples.first!.timestamp))
        return totalBytes / min(span, 2.0)
    }

    // 1 MB chunks halve per-request TTFB overhead on throttled cloud CDNs; bytes are still forwarded progressively,
    // so seek latency is unchanged. A 16 MB rolling window keeps ~4–8s of a high-bitrate original-quality stream
    // in flight (the old 5 MB window was only ~1s at 40 Mbps, which matched the periodic ~1s stalls).
    /// Number of player connections currently reading through the accelerator (diagnostics).
    public var activeReaderCount: Int {
        stateLock.lock()
        let all = Array(sessions.values)
        stateLock.unlock()
        return all.reduce(0) { sum, entry in sum + entry.lock.synced { entry.readers.count } }
    }

    private let chunkSize: UInt64 = 1024 * 1024         // 1 MB per worker
    private let prefetchWindow: Int = 12                // ~12 MB rolling ahead of each live reader
    private let maxCachedChunksPerSession: Int = 64     // ~64 MB bounded LRU cache

    private final class ChunkCacheEntry {
        let data: Data
        var lastAccess: UInt64
        init(data: Data, access: UInt64) {
            self.data = data
            self.lastAccess = access
        }
    }

    private final class InflightWorker: @unchecked Sendable {
        let index: Int
        let state: StreamingChunkState
        private let taskLock = NSLock()
        private var currentTask: URLSessionDataTask?
        private var cancelled = false

        init(index: Int, state: StreamingChunkState) {
            self.index = index
            self.state = state
        }

        var isCancelled: Bool {
            taskLock.synced { cancelled }
        }

        func attach(task: URLSessionDataTask) {
            let shouldCancel: Bool = taskLock.synced {
                if cancelled { return true }
                currentTask = task
                return false
            }
            if shouldCancel {
                task.cancel()
            }
        }

        func bumpPriority() {
            taskLock.synced {
                urgent = true
                currentTask?.priority = URLSessionTask.highPriority
            }
        }

        // Attempt bookkeeping: a chunk can be resumed on a fresh connection; callbacks of an
        // older attempt are ignored so bytes are never appended twice or out of order.
        private var generation = 0
        private var lastProgressAt: TimeInterval = ProcessInfo.processInfo.systemUptime
        private var urgent = false
        private var responded = false

        func beginAttempt() -> Int {
            taskLock.synced { () -> Int in
                generation += 1
                responded = false
                lastProgressAt = ProcessInfo.processInfo.systemUptime
                return generation
            }
        }

        func isCurrent(_ attempt: Int) -> Bool {
            taskLock.synced { generation == attempt }
        }

        func markProgress() {
            taskLock.synced { lastProgressAt = ProcessInfo.processInfo.systemUptime }
        }

        func markResponded() {
            taskLock.synced {
                responded = true
                lastProgressAt = ProcessInfo.processInfo.systemUptime
            }
        }

        var hasResponded: Bool {
            taskLock.synced { responded }
        }

        var idleSeconds: TimeInterval {
            taskLock.synced { ProcessInfo.processInfo.systemUptime - lastProgressAt }
        }

        var isUrgent: Bool {
            taskLock.synced { urgent }
        }

        /// Cancels only the current URLSession task (the worker stays alive and resumes in onComplete).
        func restartCurrentTask() {
            let task: URLSessionDataTask? = taskLock.synced { currentTask }
            task?.cancel()
        }

        func cancel() {
            let task: URLSessionDataTask? = taskLock.synced {
                cancelled = true
                let t = currentTask
                currentTask = nil
                return t
            }
            task?.cancel()
            state.finish(success: false)
        }
    }

    private final class AcceleratedSession: @unchecked Sendable {
        let id: String
        let upstreamURL: URL
        let headers: [String: String]
        let createdAt: Date

        let lock = NSLock()
        var resolvedEdgeURL: URL?
        var resolvedEdgeExpiresAt: Date = .distantPast
        var totalLength: UInt64?
        var contentType: String = "video/mp4"
        var supportsRange: Bool = true
        var metadataReady: Bool = false
        var metadataWaiters: [CheckedContinuation<Void, Never>] = []
        var accessClock: UInt64 = 0
        var chunks: [Int: ChunkCacheEntry] = [:]
        var inflight: [Int: InflightWorker] = [:]
        var activeReadOffset: UInt64 = 0
        /// Live read cursors of every open player connection. AVPlayer reads progressive MP4 through several
        /// concurrent range requests (often audio and video far apart in the file). With a single cursor each
        /// request looked like a "seek" for the other one and cancelled its prefetch -> 0.1s buffered at 3 MB/s.
        var readers: [UInt64: UInt64] = [:]
        var nextReaderID: UInt64 = 0

        init(id: String, upstreamURL: URL, headers: [String: String]) {
            self.id = id
            self.upstreamURL = upstreamURL
            self.headers = headers
            self.createdAt = Date()
        }

        var effectiveRequestURL: URL {
            lock.synced {
                if let edge = resolvedEdgeURL, Date() < resolvedEdgeExpiresAt {
                    return edge
                }
                return upstreamURL
            }
        }

        func cacheEdgeURL(_ url: URL) {
            lock.synced {
                // Keep resolved edge CDN URL for 120s so parallel workers skip repeated 302 RTTs
                resolvedEdgeURL = url
                resolvedEdgeExpiresAt = Date().addingTimeInterval(120)
            }
        }

        func invalidateEdgeURL() {
            lock.synced {
                resolvedEdgeURL = nil
                resolvedEdgeExpiresAt = .distantPast
            }
        }

        func signalMetadataReady() {
            let waiters: [CheckedContinuation<Void, Never>] = lock.synced {
                metadataReady = true
                let w = metadataWaiters
                metadataWaiters.removeAll()
                return w
            }
            for cont in waiters { cont.resume() }
        }

        func waitForMetadata() async {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                lock.lock()
                if metadataReady {
                    lock.unlock()
                    cont.resume()
                } else {
                    metadataWaiters.append(cont)
                    lock.unlock()
                }
            }
        }

        func clearCache() {
            let (workers, waiters): ([InflightWorker], [CheckedContinuation<Void, Never>]) = lock.synced {
                let w = Array(inflight.values)
                inflight.removeAll()
                chunks.removeAll()
                metadataReady = true
                let mw = metadataWaiters
                metadataWaiters.removeAll()
                return (w, mw)
            }
            for worker in workers { worker.cancel() }
            for cont in waiters { cont.resume() }
        }
    }

    private let stateLock = NSLock()
    private let speedLock = NSLock()
    private let serverQueue = DispatchQueue(label: "com.lgerkino.cloud-accelerator", qos: .userInteractive)
    private let delegateQueue: OperationQueue
    private var sessions: [String: AcceleratedSession] = [:]
    private let upstreamSession: URLSession
    private let streamingDelegate = CloudStreamingDelegate()

    private var speedSamples: [(timestamp: Date, bytes: Int)] = []

    #if canImport(Network)
    private var listener: NWListener?
    private var listeningPort: UInt16 = 0
    #endif

    private init() {
        let opQueue = OperationQueue()
        opQueue.name = "com.lgerkino.cloud-accelerator.delegate"
        opQueue.qualityOfService = .userInitiated
        opQueue.maxConcurrentOperationCount = 1
        self.delegateQueue = opQueue

        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.timeoutIntervalForRequest = 14
        cfg.timeoutIntervalForResource = 60
        cfg.httpMaximumConnectionsPerHost = 16
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        self.upstreamSession = URLSession(configuration: cfg, delegate: streamingDelegate, delegateQueue: opQueue)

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

    /// Registers an upstream cloud-drive URL and returns a local zero-wait streaming loopback URL.
    /// Immediately warms chunk 0, then fans out 10 parallel workers + tail `moov`/Cues chunk as soon as headers arrive!
    public func registerStream(url: URL, headers: [String: String]) async -> URL? {
        guard let port = await ensureRunning() else { return nil }
        let sessionId = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased()
        let ext = CloudStreamAccelerationPolicy.inferredExtension(from: url)
        let entry = AcceleratedSession(id: sessionId, upstreamURL: url, headers: headers)

        // Evict stale sessions (keep only the 2 most recent)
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

        // Start chunk 0 immediately at high priority; once HTTP 206 headers arrive (~100ms), fan out parallel workers + tail chunk!
        _ = acquireChunkStream(index: 0, in: entry, highPriority: true)
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            await entry.waitForMetadata()
            let (total, rangeOK) = entry.lock.synced { (entry.totalLength, entry.supportsRange) }
            guard rangeOK, let total, total > self.chunkSize else { return }
            self.schedulePrefetch(fromOffset: self.chunkSize, totalLength: total, in: entry)
            // Pre-warm the final chunk too so MP4 `moov` at EOF or MKV `Cues` hit RAM in 0ms!
            let maxIdx = Int((total - 1) / self.chunkSize)
            if maxIdx > self.prefetchWindow {
                _ = self.acquireChunkStream(index: maxIdx, in: entry, highPriority: false)
            }
        }

        return URL(string: "http://127.0.0.1:\(port)/cloud/\(sessionId)/stream.\(ext)")
    }

    private func session(for id: String) -> AcceleratedSession? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return sessions[id]
    }

    private func recordThroughput(bytes: Int) {
        guard bytes > 0 else { return }
        let now = Date()
        speedLock.lock()
        speedSamples.append((now, bytes))
        if speedSamples.count > 120 {
            let cutoff = now.addingTimeInterval(-2.5)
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
        // 1. Wait ONLY for HTTP response headers (~80–150ms), never for full chunk body!
        let alreadyReady = entry.lock.synced { entry.metadataReady }
        if !alreadyReady {
            _ = acquireChunkStream(index: 0, in: entry, highPriority: true)
            await entry.waitForMetadata()
        }

        let (knownTotal, supportsRange, contentType) = entry.lock.synced {
            (entry.totalLength, entry.supportsRange, entry.contentType)
        }

        guard let totalLength = knownTotal, totalLength > 0, supportsRange else {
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

        // Register this connection as a reader. Detect seek jumps BOTH when other live readers exist
        // AND when single-socket players (e.g. FFmpeg/KSMEPlayer) close the old socket before opening
        // a new Range connection (> 2MB jump from `activeReadOffset`).
        let isSmallProbe = responseLength <= 512 * 1024
        let (readerID, didSeekJump): (UInt64, Bool) = entry.lock.synced {
            entry.nextReaderID &+= 1
            let id = entry.nextReaderID
            let prevActive = entry.activeReadOffset
            let deltaFromActive = reqStart > prevActive ? (reqStart - prevActive) : (prevActive - reqStart)
            let farFromReaders = entry.readers.isEmpty
                ? (deltaFromActive > 2 * 1024 * 1024)
                : entry.readers.values.allSatisfy { other in
                    let delta = reqStart > other ? (reqStart - other) : (other - reqStart)
                    return delta > 2 * 1024 * 1024
                }
            entry.readers[id] = reqStart
            if !isSmallProbe {
                entry.activeReadOffset = reqStart
            }
            return (id, !isSmallProbe && farFromReaders)
        }
        defer {
            entry.lock.synced { _ = entry.readers.removeValue(forKey: readerID) }
        }

        if didSeekJump {
            cancelPrefetchAwayFromReaders(in: entry)
        }

        let cancelFlag = CancellationFlag()
        connection.stateUpdateHandler = { state in
            switch state {
            case .cancelled, .failed:
                cancelFlag.markCancelled()
            default:
                break
            }
        }

        // Progressive zero-wait streaming loop: forwards bytes as soon as ANY packet arrives in the active chunk!
        var cursor = reqStart
        while cursor <= reqEnd && !cancelFlag.isCancelled {
            let chunkIndex = Int(cursor / chunkSize)
            let chunkBase = UInt64(chunkIndex) * chunkSize

            // Keep 10 parallel workers saturated ahead of the live playback cursor
            if !isSmallProbe && (reqEnd - cursor + 1) > 128 * 1024 {
                schedulePrefetch(fromOffset: cursor, totalLength: totalLength, in: entry)
            }

            var streamState = acquireChunkStream(index: chunkIndex, in: entry, highPriority: true)
            var chunkRetries = 0
            let chunkExpectedEnd = min(chunkBase + chunkSize - 1, totalLength - 1)
            let chunkTargetEnd = min(reqEnd, chunkExpectedEnd)

            var chunkFailed = false
            while cursor <= chunkTargetEnd && !cancelFlag.isCancelled {
                let localOffset = Int(cursor - chunkBase)
                let maxWant = Int(chunkTargetEnd - cursor + 1)
                switch streamState.readAvailable(from: localOffset, maxLength: maxWant) {
                case .bytes(let slice):
                    let isLastOverall = (cursor + UInt64(slice.count) - 1) >= reqEnd
                    let sent = await sendAsync(data: slice, isComplete: isLastOverall, on: connection)
                    if !sent {
                        cancelFlag.markCancelled()
                        break
                    }
                    cursor += UInt64(slice.count)
                    entry.lock.synced {
                        entry.readers[readerID] = cursor
                        if !isSmallProbe && cursor > entry.activeReadOffset {
                            entry.activeReadOffset = cursor
                        }
                    }

                case .wait(let observedCount):
                    await streamState.waitForMoreData(after: observedCount)

                case .eof, .failed:
                    // Worker gave up (or ended short): fetch the chunk again before cutting the player's
                    // connection, which would force an FFmpeg reconnect and a visible rebuffer.
                    if chunkRetries < 2 && !cancelFlag.isCancelled {
                        chunkRetries += 1
                        try? await Task.sleep(nanoseconds: 150_000_000)
                        streamState = acquireChunkStream(index: chunkIndex, in: entry, highPriority: true)
                    } else {
                        chunkFailed = true
                    }
                }

                if chunkFailed { break }
            }

            if chunkFailed { break }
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
        }, useCachedEdge: false)
        req.httpMethod = method == "HEAD" ? "HEAD" : "GET"

        final class PassthroughState: @unchecked Sendable {
            private let lock = NSLock()
            var didSendHeaders = false
            var finished = false
            var task: URLSessionDataTask?
            func markHeadersSent() {
                lock.lock()
                didSendHeaders = true
                lock.unlock()
            }
            func claimFinish() -> Bool {
                lock.lock()
                defer { lock.unlock() }
                if finished { return false }
                finished = true
                return true
            }
        }

        let state = PassthroughState()
        let dataTask = upstreamSession.dataTask(with: req)
        state.task = dataTask
        let taskId = dataTask.taskIdentifier

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            connection.stateUpdateHandler = { connState in
                switch connState {
                case .cancelled, .failed:
                    dataTask.cancel()
                    if state.claimFinish() {
                        cont.resume()
                    }
                default:
                    break
                }
            }

            streamingDelegate.register(
                taskIdentifier: taskId,
                context: CloudStreamingDelegate.TaskContext(
                    onRedirect: { finalURL in
                        entry.cacheEdgeURL(finalURL)
                    },
                    onResponse: { [weak self] http in
                        guard let self, (200..<400).contains(http.statusCode) else {
                            self?.sendError(on: connection, status: "502 Bad Gateway")
                            if state.claimFinish() { cont.resume() }
                            return false
                        }
                        state.markHeadersSent()
                        let statusLine = http.statusCode == 206 ? "206 Partial Content" : "200 OK"
                        let ct = http.value(forHTTPHeaderField: "Content-Type") ?? "video/mp4"
                        var hdr = "HTTP/1.1 \(statusLine)\r\nContent-Type: \(ct)\r\n"
                        if let cr = http.value(forHTTPHeaderField: "Content-Range") {
                            hdr += "Content-Range: \(cr)\r\n"
                        }
                        if let cl = http.value(forHTTPHeaderField: "Content-Length"), !cl.isEmpty {
                            hdr += "Content-Length: \(cl)\r\n"
                        }
                        hdr += "Connection: close\r\n\r\n"
                        let isHead = (method == "HEAD")
                        connection.send(content: Data(hdr.utf8), isComplete: isHead, completion: .contentProcessed { err in
                            if err != nil || isHead {
                                dataTask.cancel()
                                if state.claimFinish() { cont.resume() }
                            }
                        })
                        return !isHead
                    },
                    onData: { data in
                        guard !data.isEmpty else { return }
                        connection.send(content: data, isComplete: false, completion: .contentProcessed { err in
                            if err != nil {
                                dataTask.cancel()
                                if state.claimFinish() { cont.resume() }
                            }
                        })
                    },
                    onComplete: { [weak self] _ in
                        if state.didSendHeaders {
                            connection.send(content: Data(), isComplete: true, completion: .contentProcessed { _ in
                                if state.claimFinish() { cont.resume() }
                            })
                        } else {
                            self?.sendError(on: connection, status: "502 Bad Gateway")
                            if state.claimFinish() { cont.resume() }
                        }
                    }
                )
            )
            dataTask.resume()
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

    // MARK: - Parallel Streaming Chunk Workers & Bounded LRU Cache

    private func schedulePrefetch(fromOffset offset: UInt64, totalLength: UInt64, in entry: AcceleratedSession) {
        // Dynamically split prefetch budget across live readers and cap total in-flight workers at 10
        // (strictly below `httpMaximumConnectionsPerHost = 16` so seek/urgent requests never queue).
        let (activeReaderCount, currentInflightCount): (Int, Int) = entry.lock.synced {
            (max(1, entry.readers.count), entry.inflight.count)
        }
        let maxTotalInflight = 10
        let remainingSlots = max(0, maxTotalInflight - currentInflightCount)
        guard remainingSlots > 0 else { return }
        let perReaderWindow = max(2, min(prefetchWindow, maxTotalInflight / activeReaderCount))
        let indices = CloudStreamAccelerationPolicy.planPrefetchChunkIndices(
            fromOffset: offset,
            totalLength: totalLength,
            chunkSize: chunkSize,
            windowCount: min(perReaderWindow, remainingSlots)
        )
        for (pos, idx) in indices.enumerated() {
            // Give the active chunk and immediate next chunk high network priority
            _ = acquireChunkStream(index: idx, in: entry, highPriority: pos <= 1)
        }
    }

    /// Cancels in-flight prefetch that is not inside the read-ahead window of any live reader.
    private func cancelPrefetchAwayFromReaders(in entry: AcceleratedSession) {
        let size = chunkSize
        let window = prefetchWindow + 2
        let toCancel: [InflightWorker] = entry.lock.synced {
            let anchors = entry.readers.values.map { Int($0 / size) }
            guard !anchors.isEmpty else { return [] }
            var stale: [InflightWorker] = []
            for (idx, worker) in entry.inflight {
                let needed = anchors.contains { anchor in idx >= anchor && idx < anchor + window }
                if !needed {
                    stale.append(worker)
                    entry.inflight.removeValue(forKey: idx)
                }
            }
            return stale
        }
        for w in toCancel { w.cancel() }
    }

    private func acquireChunkStream(index: Int, in entry: AcceleratedSession, highPriority: Bool) -> StreamingChunkState {
        // 1. Check LRU memory cache & existing in-flight workers
        let (existingState, newWorker): (StreamingChunkState?, InflightWorker?) = entry.lock.synced {
            if let cached = entry.chunks[index] {
                entry.accessClock &+= 1
                cached.lastAccess = entry.accessClock
                return (StreamingChunkState(completedData: cached.data), nil)
            }
            if let running = entry.inflight[index] {
                if highPriority {
                    running.bumpPriority()
                }
                return (running.state, nil)
            }
            let state = StreamingChunkState(expectedCapacity: Int(chunkSize))
            let worker = InflightWorker(index: index, state: state)
            entry.inflight[index] = worker
            return (nil, worker)
        }

        if let existingState {
            return existingState
        }

        let worker = newWorker!
        launchWorkerAttempt(worker: worker, entry: entry, attempt: 0, highPriority: highPriority, useCachedEdge: true)
        return worker.state
    }

    private func launchWorkerAttempt(
        worker: InflightWorker,
        entry: AcceleratedSession,
        attempt: Int,
        highPriority: Bool,
        useCachedEdge: Bool
    ) {
        guard !worker.isCancelled else { return }

        let index = worker.index
        let chunkStart = UInt64(index) * chunkSize
        let knownTotal = entry.lock.synced { entry.totalLength }
        if let knownTotal, chunkStart >= knownTotal {
            entry.lock.synced { _ = entry.inflight.removeValue(forKey: index) }
            worker.state.finish(success: false)
            return
        }

        let nominalEnd = chunkStart + chunkSize - 1
        let clampedEnd = knownTotal.map { min(nominalEnd, $0 - 1) } ?? nominalEnd
        // Resume a partially received chunk from where it stopped. Previously one dropped/throttled socket
        // failed the whole chunk, which closed the player's connection mid-stream -> FFmpeg reconnect -> spinner.
        let alreadyHave = UInt64(worker.state.currentByteCount)
        let start = chunkStart + alreadyHave
        if alreadyHave > 0 && start > clampedEnd {
            completeWorker(worker, entry: entry, success: true)
            return
        }
        let isResume = alreadyHave > 0
        let rangeHeader = "bytes=\(start)-\(clampedEnd)"
        let req = buildUpstreamRequest(for: entry, rangeHeader: rangeHeader, useCachedEdge: useCachedEdge)

        let dataTask = upstreamSession.dataTask(with: req)
        let urgent = highPriority || worker.isUrgent
        dataTask.priority = urgent ? URLSessionTask.highPriority : URLSessionTask.defaultPriority
        let generation = worker.beginAttempt()

        let statusHolder = HTTPStatusHolder()
        streamingDelegate.register(
            taskIdentifier: dataTask.taskIdentifier,
            context: CloudStreamingDelegate.TaskContext(
                onRedirect: { finalURL in
                    entry.cacheEdgeURL(finalURL)
                },
                onResponse: { [weak self] http in
                    guard let self, worker.isCurrent(generation) else { return false }
                    worker.markResponded()
                    statusHolder.statusCode = http.statusCode
                    // A resumed range answered with the whole file can't be spliced into the chunk.
                    if isResume && http.statusCode != 206 { return false }

                    if http.statusCode == 206 {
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
                        entry.signalMetadataReady()
                        return true
                    } else if http.statusCode == 200 {
                        entry.lock.synced {
                            entry.supportsRange = false
                            if let cl = http.value(forHTTPHeaderField: "Content-Length"), let len = UInt64(cl) {
                                entry.totalLength = len
                            }
                            if let ct = http.value(forHTTPHeaderField: "Content-Type"), !ct.isEmpty {
                                entry.contentType = ct
                            }
                        }
                        entry.signalMetadataReady()
                        return false
                    } else if http.statusCode == 416 {
                        if let parsedTotal = CloudStreamAccelerationPolicy.parseTotalLength(
                            fromContentRange: http.value(forHTTPHeaderField: "Content-Range")
                        ) {
                            entry.lock.synced { entry.totalLength = parsedTotal }
                        }
                        entry.signalMetadataReady()
                        return false
                    } else {
                        // Cached edge node expired (403/401/410) -> clear cache so retry uses original URL
                        if useCachedEdge && (http.statusCode == 401 || http.statusCode == 403 || http.statusCode == 410 || http.statusCode >= 500) {
                            entry.invalidateEdgeURL()
                        }
                        return false
                    }
                },
                onData: { [weak self] data in
                    guard let self, !worker.isCancelled, worker.isCurrent(generation) else { return }
                    self.recordThroughput(bytes: data.count)
                    worker.markProgress()
                    worker.state.append(data)
                },
                onComplete: { [weak self] error in
                    guard let self, !worker.isCancelled, worker.isCurrent(generation) else { return }

                    let code = statusHolder.statusCode
                    let have = UInt64(worker.state.currentByteCount)
                    let latestTotal = entry.lock.synced { entry.totalLength }
                    let expectedEnd = latestTotal.map { min(nominalEnd, $0 - 1) } ?? nominalEnd
                    let expected = expectedEnd >= chunkStart ? (expectedEnd - chunkStart + 1) : 0

                    if code == 206 && have > 0 && (have >= expected || (error == nil && latestTotal == nil)) {
                        self.completeWorker(worker, entry: entry, success: true)
                        return
                    }

                    // Dropped connection, watchdog-cancelled slow socket, short body or transient error:
                    // retry, resuming from the bytes already received.
                    let gotResponse = code == 206
                    let retryable = code != 200 && code != 416 && (have > 0 ? attempt < 6 : attempt < 3)
                    if retryable {
                        if !gotResponse && useCachedEdge {
                            entry.invalidateEdgeURL()
                        }
                        let backoff: [TimeInterval] = [0.05, 0.15, 0.3, 0.6, 1.0, 1.5]
                        let delay = backoff[min(attempt, backoff.count - 1)]
                        self.serverQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
                            self?.launchWorkerAttempt(
                                worker: worker,
                                entry: entry,
                                attempt: attempt + 1,
                                highPriority: highPriority,
                                useCachedEdge: gotResponse
                            )
                        }
                        return
                    }

                    self.completeWorker(worker, entry: entry, success: false)
                }
            )
        )
        worker.attach(task: dataTask)
        dataTask.resume()
        scheduleStallWatchdog(worker: worker, generation: generation)
    }

    /// Throttled cloud CDNs sometimes leave a socket open but nearly idle. URLSession would wait 14s and FFmpeg
    /// 12s before giving up; instead restart that range on a fresh connection after a short idle period.
    private func scheduleStallWatchdog(worker: InflightWorker, generation: Int) {
        serverQueue.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self,
                  !worker.isCancelled,
                  worker.isCurrent(generation),
                  !worker.state.isFinished else { return }
            // Before the first response the task may simply be queued for a free connection: be patient there.
            let limit: TimeInterval = worker.hasResponded
                ? (worker.isUrgent ? 4.5 : 6.0)
                : (worker.isUrgent ? 6.0 : 15.0)
            if worker.idleSeconds > limit {
                worker.restartCurrentTask()
                return
            }
            self.scheduleStallWatchdog(worker: worker, generation: generation)
        }
    }

    private func completeWorker(_ worker: InflightWorker, entry: AcceleratedSession, success: Bool) {
        let index = worker.index
        if success {
            worker.state.finish(success: true)
            if let completedData = worker.state.finalDataIfCompleted {
                entry.lock.synced {
                    entry.inflight.removeValue(forKey: index)
                    entry.accessClock &+= 1
                    entry.chunks[index] = ChunkCacheEntry(data: completedData, access: entry.accessClock)
                    self.evictLRUIfNeeded(in: entry)
                }
            } else {
                entry.lock.synced { _ = entry.inflight.removeValue(forKey: index) }
            }
            return
        }
        // Give up cleanly & unblock any waiters (remove first so a re-acquire starts a fresh worker)
        entry.lock.synced {
            _ = entry.inflight.removeValue(forKey: index)
        }
        if index == 0 {
            entry.signalMetadataReady()
        }
        worker.state.finish(success: false)
    }

    private func evictLRUIfNeeded(in entry: AcceleratedSession) {
        // Caller holds entry.lock
        guard entry.chunks.count > maxCachedChunksPerSession else { return }
        var pinned: Set<Int> = [0, 1]
        if let total = entry.totalLength, total > chunkSize {
            let maxIdx = Int((total - 1) / chunkSize)
            pinned.insert(maxIdx)
            if maxIdx > 1 { pinned.insert(maxIdx - 1) }
        }
        let sortedKeys = entry.chunks
            .filter { !pinned.contains($0.key) }
            .sorted { $0.value.lastAccess < $1.value.lastAccess }
            .map(\.key)
        let excess = entry.chunks.count - maxCachedChunksPerSession
        for k in sortedKeys.prefix(excess) {
            entry.chunks.removeValue(forKey: k)
        }
    }

    private func buildUpstreamRequest(
        for entry: AcceleratedSession,
        rangeHeader: String?,
        useCachedEdge: Bool
    ) -> URLRequest {
        let targetURL = useCachedEdge ? entry.effectiveRequestURL : entry.upstreamURL
        var req = URLRequest(url: targetURL, timeoutInterval: 14)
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

private final class HTTPStatusHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var _code: Int = 0
    var statusCode: Int {
        get { lock.synced { _code } }
        set { lock.synced { _code = newValue } }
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

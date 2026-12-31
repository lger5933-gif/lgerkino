import CryptoKit
import Foundation
import JavaScriptCore

// MARK: - Built-in Free Sources + Community Script Runtime (MusicFree / LX Music Compatible)

public actor MusicPluginRuntime {
    private let session: URLSession
    private var searchCache: [String: (expiresAt: Date, tracks: [MusicTrack])] = [:]
    private var urlCache: [String: (expiresAt: Date, resolution: MusicStreamResolution)] = [:]
    private var lyricCache: [String: (expiresAt: Date, doc: MusicLyricDocument)] = [:]
    private var sourceCooldownUntil: [String: Date] = [:]
    private var pluginFailureStreak: [String: Int] = [:]
    private var gdStudioCooldownUntilBySource: [String: Date] = [:]
    private var gdStudioRateLimitStreakBySource: [String: Int] = [:]
    private var lastGDStudioRequestAt: Date?
    private var cachedBiliCookie: String?
    private var cachedBiliWbiKeys: (imgKey: String, subKey: String, fetchedAt: Date)?

    private static let gdStudioEndpoint = "https://music-api.gdstudio.xyz/api.php"
    private static let mobileUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
    private static let desktopUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_5) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15"
    private static let kuwoUserAgent = "okhttp/3.10.0"

    private func isCoolingDown(_ sourceKey: String) -> Bool {
        if let until = sourceCooldownUntil[sourceKey], until > Date() {
            return true
        }
        return false
    }

    private func markCooldown(_ sourceKey: String, seconds: TimeInterval = 30) {
        sourceCooldownUntil[sourceKey] = Date().addingTimeInterval(seconds)
    }

    private func recordPluginOutcome(pluginID: String, succeeded: Bool) {
        if succeeded {
            pluginFailureStreak[pluginID] = 0
            sourceCooldownUntil.removeValue(forKey: "plugin_cb|\(pluginID)")
        } else {
            let next = (pluginFailureStreak[pluginID] ?? 0) + 1
            pluginFailureStreak[pluginID] = next
            if next >= 2 {
                markCooldown("plugin_cb|\(pluginID)", seconds: 120)
            }
        }
    }

    private func isGDStudioCoolingDown(source: String) -> Bool {
        if let until = gdStudioCooldownUntilBySource[source], until > Date() {
            return true
        }
        return false
    }

    private func markGDStudioCooldown(source: String, statusCode: Int) {
        if statusCode == 429 {
            let streak = (gdStudioRateLimitStreakBySource[source] ?? 0) + 1
            gdStudioRateLimitStreakBySource[source] = streak
            // Scoped per sub-source with short bounded backoff (6s -> 12s max) instead of a 25s global lockout.
            let seconds = min(12.0, 6.0 * Double(streak))
            gdStudioCooldownUntilBySource[source] = Date().addingTimeInterval(seconds)
        } else if statusCode >= 500 {
            gdStudioCooldownUntilBySource[source] = Date().addingTimeInterval(4.0)
        }
    }

    private func clearGDStudioCooldown(source: String) {
        gdStudioRateLimitStreakBySource[source] = 0
        gdStudioCooldownUntilBySource.removeValue(forKey: source)
    }

    /// Scoped request pacing gate for GDStudio to prevent burst-triggered HTTP 429 without starving sibling sources.
    private func fetchGDStudioData(url: URL, source: String, timeout: TimeInterval = 2.5) async -> (data: Data, statusCode: Int)? {
        guard !isGDStudioCoolingDown(source: source), !Task.isCancelled else { return nil }
        if let last = lastGDStudioRequestAt {
            let elapsed = Date().timeIntervalSince(last)
            let minGap: TimeInterval = 0.18
            if elapsed < minGap {
                try? await Task.sleep(nanoseconds: UInt64((minGap - elapsed) * 1_000_000_000))
                if Task.isCancelled || isGDStudioCoolingDown(source: source) { return nil }
            }
        }
        lastGDStudioRequestAt = Date()

        for attempt in 0..<2 {
            var req = URLRequest(url: url, timeoutInterval: timeout)
            req.setValue(Self.mobileUserAgent, forHTTPHeaderField: "User-Agent")
            do {
                let (data, resp) = try await session.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if code == 429 || code >= 500 {
                    markGDStudioCooldown(source: source, statusCode: code)
                    return nil
                }
                if code == 200 {
                    clearGDStudioCooldown(source: source)
                }
                return (data, code)
            } catch {
                if Task.isCancelled { return nil }
                if attempt == 0 {
                    try? await Task.sleep(nanoseconds: 180_000_000)
                    if Task.isCancelled || isGDStudioCoolingDown(source: source) { return nil }
                    lastGDStudioRequestAt = Date()
                    continue
                }
                return nil
            }
        }
        return nil
    }

    /// Lightweight streaming probe delegate that inspects HTTP headers + first 32 bytes and immediately cancels
    /// the underlying URLSessionDataTask so HTTP 200 full-file responses (e.g. 45MB FLACs) NEVER download completely.
    private final class StreamHeadProbeDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [Int: ProbeEntry] = [:]

        private struct ProbeEntry {
            let allowTrial: Bool
            var buffer = Data()
            var response: HTTPURLResponse?
            let finish: (Bool) -> Void
            var completed = false
        }

        func register(taskID: Int, allowTrial: Bool, finish: @escaping (Bool) -> Void) {
            lock.lock()
            entries[taskID] = ProbeEntry(allowTrial: allowTrial, finish: finish)
            lock.unlock()
        }

        func cancelEntry(taskID: Int) {
            let cb: ((Bool) -> Void)?
            lock.lock()
            if let entry = entries.removeValue(forKey: taskID), !entry.completed {
                cb = entry.finish
            } else {
                cb = nil
            }
            lock.unlock()
            cb?(false)
        }

        func cancelAll() {
            lock.lock()
            let pending = entries
            entries.removeAll()
            lock.unlock()
            for (_, entry) in pending where !entry.completed {
                entry.finish(false)
            }
        }

        private func complete(taskID: Int, result: Bool) {
            let cb: ((Bool) -> Void)?
            lock.lock()
            if var entry = entries[taskID], !entry.completed {
                entry.completed = true
                entries.removeValue(forKey: taskID)
                cb = entry.finish
            } else {
                cb = nil
            }
            lock.unlock()
            cb?(result)
        }

        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            let taskID = dataTask.taskIdentifier
            guard let http = response as? HTTPURLResponse,
                  (http.statusCode == 200 || http.statusCode == 206) else {
                completionHandler(.cancel)
                complete(taskID: taskID, result: false)
                return
            }

            let ct = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            if ct.hasPrefix("text/") || ct.contains("html") || ct.contains("json") || ct.contains("xml") {
                completionHandler(.cancel)
                complete(taskID: taskID, result: false)
                return
            }

            var allowTrial = false
            lock.lock()
            if var entry = entries[taskID] {
                entry.response = http
                allowTrial = entry.allowTrial
                entries[taskID] = entry
            }
            lock.unlock()

            if !allowTrial,
               let totalBytes = MusicPluginRuntime.parseTotalSizeBytes(from: http),
               totalBytes > 0 && totalBytes < 250_000 {
                completionHandler(.cancel)
                complete(taskID: taskID, result: false)
                return
            }

            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            let taskID = dataTask.taskIdentifier
            var headSample: Data?
            var shouldDecide = false

            lock.lock()
            if var entry = entries[taskID], !entry.completed {
                let needed = max(0, 32 - entry.buffer.count)
                if needed > 0 {
                    entry.buffer.append(data.prefix(needed))
                }
                entries[taskID] = entry
                if entry.buffer.count >= 16 || data.count >= 16 {
                    headSample = entry.buffer
                    shouldDecide = true
                }
            }
            lock.unlock()

            if shouldDecide, let headSample {
                // Immediately cancel task after reading the first <=32 bytes — never pull a 45MB FLAC on HTTP 200!
                dataTask.cancel()
                let isBadPayload = Self.isErrorTextPayload(headSample)
                complete(taskID: taskID, result: !isBadPayload)
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            let taskID = task.taskIdentifier
            var finalResult = false
            lock.lock()
            if let entry = entries[taskID], !entry.completed {
                if !entry.buffer.isEmpty && !Self.isErrorTextPayload(entry.buffer) {
                    finalResult = true
                }
            }
            lock.unlock()
            complete(taskID: taskID, result: finalResult)
        }

        private static func isErrorTextPayload(_ data: Data) -> Bool {
            guard let headStr = String(data: data.prefix(24), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased() else {
                return false
            }
            return headStr.hasPrefix("<!doctype")
                || headStr.hasPrefix("<html")
                || headStr.hasPrefix("{\"code\"")
                || headStr.hasPrefix("{\"error\"")
        }
    }

    private lazy var streamProbeDelegate = StreamHeadProbeDelegate()
    private lazy var streamProbeSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 2.4
        cfg.timeoutIntervalForResource = 3.2
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.httpShouldSetCookies = false
        return URLSession(configuration: cfg, delegate: streamProbeDelegate, delegateQueue: nil)
    }()

    /// Cancels obsolete in-flight stream probes when the user rapidly skips tracks.
    public func cancelObsoleteTransfers() {
        let delegate = streamProbeDelegate
        let probeSess = streamProbeSession
        probeSess.getAllTasks { tasks in
            for t in tasks { t.cancel() }
            delegate.cancelAll()
        }
    }

    /// Fast 2.2s streaming byte-range pre-flight probe confirming HTTP 200/206, real audio/media MIME,
    /// non-HTML payload, and full-track length — cancels the underlying socket immediately after reading <=32 bytes.
    public func verifyPlayableStream(
        url: URL,
        headers: [String: String],
        allowTrial: Bool = false
    ) async -> Bool {
        guard !url.isFileURL else { return true }
        guard !Task.isCancelled else { return false }

        var req = URLRequest(url: url, timeoutInterval: 2.2)
        req.httpMethod = "GET"
        req.setValue("bytes=0-63", forHTTPHeaderField: "Range")
        if headers["User-Agent"] == nil {
            req.setValue(Self.mobileUserAgent, forHTTPHeaderField: "User-Agent")
        }
        headers.forEach { req.setValue($0.value, forHTTPHeaderField: $0.key) }

        let delegate = streamProbeDelegate
        let probeSess = streamProbeSession
        let dataTask = probeSess.dataTask(with: req)
        let taskID = dataTask.taskIdentifier

        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                delegate.register(taskID: taskID, allowTrial: allowTrial) { ok in
                    continuation.resume(returning: ok)
                }
                // Cancellation can arrive before registration or before resume.
                if Task.isCancelled {
                    delegate.cancelEntry(taskID: taskID)
                    dataTask.cancel()
                } else {
                    dataTask.resume()
                }
            }
        } onCancel: {
            dataTask.cancel()
            delegate.cancelEntry(taskID: taskID)
        }
    }

    nonisolated public static func parseTotalSizeBytes(from http: HTTPURLResponse) -> Int64? {
        if let contentRange = http.value(forHTTPHeaderField: "Content-Range"),
           let slashIdx = contentRange.lastIndex(of: "/") {
            let totalStr = String(contentRange[contentRange.index(after: slashIdx)...]).trimmingCharacters(in: .whitespaces)
            if let total = Int64(totalStr), total > 0 {
                return total
            }
        }
        if let contentLen = http.value(forHTTPHeaderField: "Content-Length"),
           let len = Int64(contentLen.trimmingCharacters(in: .whitespaces)),
           len > 0 {
            // Only treat Content-Length as total file size for full 200 responses (not 64-byte 206 slices).
            if http.statusCode == 200 {
                return len
            }
        }
        return nil
    }

    public func invalidateCachedURL(for track: MusicTrack, pluginID: String) {
        let prefix = "\(pluginID)|\(track.sourceID)|"
        urlCache = urlCache.filter { !$0.key.hasPrefix(prefix) }
    }

    public func invalidateAllCachedURLs(forURL urlString: String) {
        urlCache = urlCache.filter { $0.value.resolution.url.absoluteString != urlString }
    }

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 8
            config.timeoutIntervalForResource = 16
            config.waitsForConnectivity = false
            config.httpMaximumConnectionsPerHost = 8
            self.session = URLSession(configuration: config)
        }
    }

    // MARK: - Script Importing (Single .js or MusicFree plugins.json Subscription)

    /// Downloads one or more plugin scripts from a `.js` URL or a MusicFree `plugins.json` manifest URL.
    public func fetchScripts(from rawURL: String) async throws -> [MusicPluginRecord] {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else {
            throw URLError(.badURL)
        }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        guard let body = String(data: data, encoding: .utf8),
              !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw URLError(.cannotDecodeContentData)
        }

        // Detect MusicFree plugin subscription manifest JSON (`{"plugins": [{"name": "...", "url": "..."}]}`)
        if let manifestEntries = Self.parsePluginManifestEntries(from: data), !manifestEntries.isEmpty {
            var imported: [MusicPluginRecord] = []
            for entry in manifestEntries.prefix(15) {
                guard let entryURL = URL(string: entry.url) else { continue }
                var subReq = URLRequest(url: entryURL, timeoutInterval: 12)
                subReq.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
                guard let (subData, subResp) = try? await session.data(for: subReq),
                      (subResp as? HTTPURLResponse).map({ (200...299).contains($0.statusCode) }) ?? true,
                      let subBody = String(data: subData, encoding: .utf8),
                      !subBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    continue
                }
                var rec = Self.makeRecord(from: subBody, sourceURL: entry.url)
                if let manifestName = entry.name, !manifestName.isEmpty,
                   rec.name == "自定义音源脚本" || rec.name == entryURL.deletingPathExtension().lastPathComponent {
                    rec.name = manifestName
                }
                if MusicSourceFilter.isUselessPlugin(rec) {
                    rec.isEnabled = false
                }
                imported.append(rec)
            }
            if !imported.isEmpty {
                return imported
            }
            throw URLError(.cannotLoadFromNetwork)
        }

        return [Self.makeRecord(from: body, sourceURL: trimmed)]
    }

    /// Backwards-compatible single-script download helper.
    public func fetchScript(from rawURL: String) async throws -> MusicPluginRecord {
        let records = try await fetchScripts(from: rawURL)
        guard let first = records.first else {
            throw URLError(.cannotDecodeContentData)
        }
        return first
    }

    private struct ManifestPluginEntry {
        let name: String?
        let url: String
    }

    private static func parsePluginManifestEntries(from data: Data) -> [ManifestPluginEntry]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return nil }
        var items: [[String: Any]] = []
        if let dict = json as? [String: Any], let arr = dict["plugins"] as? [[String: Any]] {
            items = arr
        } else if let arr = json as? [[String: Any]] {
            items = arr
        } else {
            return nil
        }
        let entries = items.compactMap { item -> ManifestPluginEntry? in
            guard let url = (item["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  url.hasPrefix("http://") || url.hasPrefix("https://") else {
                return nil
            }
            let name = (item["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return ManifestPluginEntry(name: name, url: url)
        }
        return entries.isEmpty ? nil : entries
    }

    public static func makeRecord(from scriptBody: String, sourceURL: String? = nil, preferredName: String? = nil) -> MusicPluginRecord {
        let isLX = (scriptBody.contains("globalThis.lx") || scriptBody.contains("lx.on(") || scriptBody.contains("EVENT_NAMES"))
            && (scriptBody.contains("@name") || scriptBody.contains("lx.send"))
        let cleanPreferred = preferredName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let detectedName = (cleanPreferred?.isEmpty == false ? cleanPreferred! : nil)
            ?? extractPluginName(from: scriptBody, sourceURL: sourceURL)
        var record = MusicPluginRecord(
            name: detectedName,
            sourceURL: sourceURL,
            scriptBody: scriptBody,
            isEnabled: true,
            isLXFormat: isLX
        )
        if MusicSourceFilter.isUselessPlugin(record) {
            record.isEnabled = false
        }
        return record
    }

    public static func extractPluginName(from body: String, sourceURL: String?) -> String {
        let ns = body as NSString
        let totalLen = ns.length

        // Scan both header (LX metadata / top exports) and tail (bundled MusicFree `module.exports = { platform: "..." }`).
        var scanRanges: [NSRange] = []
        if totalLen <= 20_000 {
            scanRanges.append(NSRange(location: 0, length: totalLen))
        } else {
            scanRanges.append(NSRange(location: 0, length: 6_000))
            scanRanges.append(NSRange(location: max(0, totalLen - 14_000), length: min(14_000, totalLen)))
        }

        let patterns = [
            "@name\\s+([^\\r\\n]+)",
            "platform\\s*:\\s*['\"]([^'\"]{1,40})['\"]",
            "['\"]platform['\"]\\s*:\\s*['\"]([^'\"]{1,40})['\"]",
            "module\\.exports\\s*=\\s*\\{[\\s\\S]{0,400}?name\\s*:\\s*['\"]([^'\"]{1,40})['\"]"
        ]

        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { continue }
            for range in scanRanges {
                if let match = regex.firstMatch(in: body, range: range),
                   match.numberOfRanges >= 2 {
                    let candidate = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !candidate.isEmpty && candidate != "undefined" && candidate != "null" {
                        return candidate
                    }
                }
            }
        }

        // Safe URL filename fallback
        if let urlStr = sourceURL, let url = URL(string: urlStr) {
            let last = url.deletingPathExtension().lastPathComponent
            if !last.isEmpty && last.lowercased() != "index" && last.lowercased() != "plugin" {
                return last
            }
        }
        return "自定义音源脚本"
    }

    // MARK: - Unified Search & Media Resolution (Built-in + MusicFree + LX)

    public func search(keyword: String, plugin: MusicPluginRecord) async -> [MusicTrack] {
        guard plugin.isEnabled else { return [] }
        if !plugin.isBuiltin && isCoolingDown("plugin_cb|\(plugin.id)") {
            return []
        }
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let cacheKey = "\(plugin.id)|\(trimmed.lowercased())"
        if let cached = searchCache[cacheKey], cached.expiresAt > Date() {
            return cached.tracks
        }

        let tracks: [MusicTrack]
        if let builtin = plugin.builtinKind {
            switch builtin {
            case .gdJoox:
                tracks = await searchGDStudioMultiBackend(keyword: trimmed, plugin: plugin)
            case .miguDirect:
                tracks = await searchMiguDirect(keyword: trimmed, plugin: plugin)
            case .gdNetease:
                tracks = await searchGDStudio(keyword: trimmed, source: "netease", plugin: plugin, count: 10)
            case .bilibiliAudio:
                tracks = await searchBilibiliAudio(keyword: trimmed, plugin: plugin)
            }
        } else if !plugin.isLXFormat {
            tracks = await Self.runMusicFreeSearch(keyword: trimmed, plugin: plugin, urlSession: session)
        } else {
            tracks = []
        }

        guard !Task.isCancelled else { return [] }
        if !tracks.isEmpty {
            if !plugin.isBuiltin {
                recordPluginOutcome(pluginID: plugin.id, succeeded: true)
            }
            searchCache[cacheKey] = (Date().addingTimeInterval(300), tracks)
            if searchCache.count > 80 {
                searchCache.removeAll(keepingCapacity: true)
            }
        } else if !plugin.isBuiltin && !plugin.isLXFormat {
            recordPluginOutcome(pluginID: plugin.id, succeeded: false)
        }
        return tracks
    }

    public func resolveMediaURL(track: MusicTrack, quality: MusicAudioQuality, plugin: MusicPluginRecord) async -> MusicStreamResolution? {
        guard plugin.isEnabled else { return nil }
        if !plugin.isBuiltin && isCoolingDown("plugin_cb|\(plugin.id)") {
            return nil
        }

        let cacheKey = "\(plugin.id)|\(track.sourceID)|\(quality.rawValue)"
        if let cached = urlCache[cacheKey], cached.expiresAt > Date() {
            return cached.resolution
        }

        let resolved: MusicStreamResolution?
        if let builtin = plugin.builtinKind {
            switch builtin {
            case .gdJoox:
                let gdSubSource = Self.extractGDSubSource(from: track.pluginExtraJSON) ?? "joox"
                resolved = await resolveGDStudioStream(source: gdSubSource, songID: track.sourceID, quality: quality, sourceLabel: plugin.name, matchedTrack: track)
            case .miguDirect:
                resolved = await resolveMiguDirectStream(track: track, quality: quality, sourceLabel: plugin.name)
            case .gdNetease:
                resolved = await resolveGDStudioStream(source: "netease", songID: track.sourceID, quality: quality, sourceLabel: plugin.name, matchedTrack: track)
            case .bilibiliAudio:
                resolved = await resolveBilibiliAudioStream(bvid: track.sourceID, sourceLabel: plugin.name, matchedTrack: track)
            }
        } else if plugin.isLXFormat {
            resolved = await Self.runLXMediaSource(track: track, quality: quality, plugin: plugin, urlSession: session)
        } else {
            resolved = await Self.runMusicFreeMediaSource(track: track, quality: quality, plugin: plugin, urlSession: session)
        }

        guard !Task.isCancelled else { return nil }
        if let resolved {
            if !plugin.isBuiltin {
                recordPluginOutcome(pluginID: plugin.id, succeeded: true)
            }
            urlCache[cacheKey] = (Date().addingTimeInterval(480), resolved)
            if urlCache.count > 80 {
                urlCache.removeAll(keepingCapacity: true)
            }
        } else if !plugin.isBuiltin {
            recordPluginOutcome(pluginID: plugin.id, succeeded: false)
        }
        return resolved
    }

    /// Direct VIP unlock shortcut for a known NetEase songID via built-in GD NetEase source (zero search request).
    public func unlockNeteaseDirect(songID: String, quality: MusicAudioQuality, plugin: MusicPluginRecord) async -> MusicStreamResolution? {
        guard plugin.isEnabled, plugin.builtinKind == .gdNetease else { return nil }
        let cacheKey = "direct_ne|\(songID)|\(quality.rawValue)"
        if let cached = urlCache[cacheKey], cached.expiresAt > Date() {
            return cached.resolution
        }
        let res = await resolveGDStudioStream(source: "netease", songID: songID, quality: quality, sourceLabel: plugin.name, matchedTrack: nil)
        if let res {
            urlCache[cacheKey] = (Date().addingTimeInterval(480), res)
        }
        return res
    }

    /// Fetches full synced Simplified Chinese LRC (+ translations) directly from QQ Music with zero rate-limit contention.
    public func fetchQQDirectLyrics(for track: MusicTrack) async -> MusicLyricDocument? {
        let query = "\(track.title) \(track.artists.first ?? "")".trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        let cacheKey = "qq_lrc|\(MusicTrack.normalizeToken(query))"
        if let cached = lyricCache[cacheKey], cached.expiresAt > Date() {
            return cached.doc
        }

        // 1. Fast QQ soso search (~120ms)
        var searchComps = URLComponents(string: "https://c.y.qq.com/soso/fcgi-bin/client_search_cp")
        searchComps?.queryItems = [
            URLQueryItem(name: "w", value: query),
            URLQueryItem(name: "n", value: "6"),
            URLQueryItem(name: "p", value: "1"),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let searchURL = searchComps?.url else { return nil }
        var searchReq = URLRequest(url: searchURL, timeoutInterval: 6)
        searchReq.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        searchReq.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")

        guard let (sData, sResp) = try? await session.data(for: searchReq),
              (sResp as? HTTPURLResponse)?.statusCode == 200,
              let sJSON = try? JSONSerialization.jsonObject(with: sData) as? [String: Any],
              let dataObj = sJSON["data"] as? [String: Any],
              let songObj = dataObj["song"] as? [String: Any],
              let list = songObj["list"] as? [[String: Any]], !list.isEmpty else {
            return nil
        }

        let candidates: [MusicTrack] = list.compactMap { item in
            guard let mid = item["songmid"] as? String, !mid.isEmpty,
                  let name = item["songname"] as? String, !name.isEmpty else { return nil }
            let singers = (item["singer"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
            let album = (item["albumname"] as? String) ?? ""
            let dur = (item["interval"] as? NSNumber)?.doubleValue ?? 0
            return MusicTrack(
                sourceKind: .plugin,
                sourceID: mid,
                pluginID: "qq_lyric_lookup",
                title: name,
                artists: singers,
                album: album,
                duration: dur
            )
        }
        guard let best = MusicSourceRouter.pickBestMatch(for: track, in: candidates) else {
            return nil
        }

        // 2. Direct QQ lyric fetch (nobase64=1, ~100ms)
        var lrcComps = URLComponents(string: "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg")
        lrcComps?.queryItems = [
            URLQueryItem(name: "songmid", value: best.sourceID),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "nobase64", value: "1")
        ]
        guard let lrcURL = lrcComps?.url else { return nil }
        var lrcReq = URLRequest(url: lrcURL, timeoutInterval: 6)
        lrcReq.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        lrcReq.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")

        guard let (lData, lResp) = try? await session.data(for: lrcReq),
              (lResp as? HTTPURLResponse)?.statusCode == 200,
              let lJSON = try? JSONSerialization.jsonObject(with: lData) as? [String: Any] else {
            return nil
        }
        let lrc = lJSON["lyric"] as? String
        let trans = lJSON["trans"] as? String
        let doc = MusicLyricDocument.parse(yrc: nil, lrc: lrc, tlyric: trans)
        if !doc.lines.isEmpty {
            lyricCache[cacheKey] = (Date().addingTimeInterval(900), doc)
            if lyricCache.count > 80 {
                lyricCache.removeAll(keepingCapacity: true)
            }
            return doc
        }
        return nil
    }

    /// Fetches synced LRC lyrics for tracks matched via built-in GD Studio sources (e.g. JOOX / Kuwo / Kugou Jay Chou tracks).
    public func fetchBuiltinLyrics(for track: MusicTrack) async -> MusicLyricDocument? {
        let source: String
        if track.pluginID == BuiltinMusicSourceKind.gdJoox.pluginID {
            source = Self.extractGDSubSource(from: track.pluginExtraJSON) ?? "joox"
        } else if track.pluginID == BuiltinMusicSourceKind.gdNetease.pluginID {
            source = "netease"
        } else {
            return nil
        }
        let cacheKey = "gd_lrc|\(source)|\(track.sourceID)"
        if let cached = lyricCache[cacheKey], cached.expiresAt > Date() {
            return cached.doc
        }
        var comps = URLComponents(string: Self.gdStudioEndpoint)
        comps?.queryItems = [
            URLQueryItem(name: "types", value: "lyric"),
            URLQueryItem(name: "source", value: source),
            URLQueryItem(name: "id", value: track.sourceID)
        ]
        guard !isGDStudioCoolingDown(source: source), let url = comps?.url,
              let (data, code) = await fetchGDStudioData(url: url, source: source, timeout: 4.0),
              code == 200,
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let lrc = dict["lyric"] as? String
        let tlyric = dict["tlyric"] as? String
        let doc = MusicLyricDocument.parse(yrc: nil, lrc: lrc, tlyric: tlyric)
        if !doc.lines.isEmpty {
            lyricCache[cacheKey] = (Date().addingTimeInterval(900), doc)
            return doc
        }
        return nil
    }

    // MARK: - Built-in Source 1: GD Studio JOOX Lossless (Rate-Limit Gated + Pre-Flight Verified)

    private static func extractGDSubSource(from extraJSON: String?) -> String? {
        guard let extraJSON, !extraJSON.isEmpty,
              let data = extraJSON.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let src = dict["gd_source"] as? String, !src.isEmpty else {
            return nil
        }
        return src
    }

    private func searchGDStudioMultiBackend(keyword: String, plugin: MusicPluginRecord) async -> [MusicTrack] {
        // Only query GDStudio's live JOOX backend (kuwo/kugou/migu return HTTP 400 and burn IP quota).
        await searchGDStudio(keyword: keyword, source: "joox", plugin: plugin, count: 10)
    }

    private func searchGDStudio(keyword: String, source: String, plugin: MusicPluginRecord, count: Int) async -> [MusicTrack] {
        guard !isGDStudioCoolingDown(source: source) else { return [] }
        var comps = URLComponents(string: Self.gdStudioEndpoint)
        comps?.queryItems = [
            URLQueryItem(name: "types", value: "search"),
            URLQueryItem(name: "source", value: source),
            URLQueryItem(name: "name", value: keyword),
            URLQueryItem(name: "count", value: "\(count)"),
            URLQueryItem(name: "pages", value: "1")
        ]
        guard let url = comps?.url,
              let (data, code) = await fetchGDStudioData(url: url, source: source, timeout: 2.5),
              code == 200,
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }

        let extraTag = "{\"gd_source\":\"\(source)\"}"
        let sourceTagLabel = (source == "netease") ? "网易云解锁" : "JOOX"

        return arr.compactMap { item -> MusicTrack? in
            let urlID = Self.stringValue(item["url_id"]) ?? Self.stringValue(item["id"]) ?? ""
            guard !urlID.isEmpty, let title = item["name"] as? String, !title.isEmpty else { return nil }

            var artists: [String] = []
            if let aList = item["artist"] as? [String] {
                artists = aList.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            } else if let aStr = item["artist"] as? String, !aStr.isEmpty {
                artists = [aStr]
            }
            let album = (item["album"] as? String) ?? ""
            let picID = Self.stringValue(item["pic_id"]) ?? ""
            var artwork: String?
            if picID.hasPrefix("http://") || picID.hasPrefix("https://") || picID.hasPrefix("//") {
                artwork = MusicArtworkURLNormalizer.upgradeToHD(picID)
            } else if source == "joox" && !picID.isEmpty {
                artwork = "https://image.joox.com/JOOXcover/0/\(picID)/1000"
            }

            return MusicTrack(
                id: "plugin:\(plugin.id):\(source):\(urlID)",
                sourceKind: .plugin,
                sourceID: urlID,
                pluginID: plugin.id,
                pluginName: "\(sourceTagLabel) 无损",
                pluginExtraJSON: extraTag,
                title: title,
                artists: artists,
                album: album,
                artworkURL: artwork,
                qualityTag: source == "netease" ? "320K" : "无损"
            )
        }
    }

    private func resolveGDStudioStream(
        source: String,
        songID: String,
        quality: MusicAudioQuality,
        sourceLabel: String,
        matchedTrack: MusicTrack?
    ) async -> MusicStreamResolution? {
        guard !isGDStudioCoolingDown(source: source) else { return nil }
        // At most 2 bitrate attempts (never burn 4 requests per track against GDStudio's rate limit).
        let bitrateLadder: [Int]
        switch quality {
        case .hires, .lossless:
            bitrateLadder = [999, 320]
        case .exhigh, .higher:
            bitrateLadder = [320, 128]
        case .standard:
            bitrateLadder = [128]
        }

        for br in bitrateLadder {
            guard !isGDStudioCoolingDown(source: source), !Task.isCancelled else { return nil }
            var comps = URLComponents(string: Self.gdStudioEndpoint)
            comps?.queryItems = [
                URLQueryItem(name: "types", value: "url"),
                URLQueryItem(name: "source", value: source),
                URLQueryItem(name: "id", value: songID),
                URLQueryItem(name: "br", value: "\(br)")
            ]
            guard let reqURL = comps?.url,
                  let (data, code) = await fetchGDStudioData(url: reqURL, source: source, timeout: 2.5) else {
                return nil
            }
            guard code == 200,
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rawStream = dict["url"] as? String else {
                continue
            }

            let cleanStream = rawStream.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanStream.isEmpty else { continue }
            let httpsStream = cleanStream.hasPrefix("http://")
                ? "https://" + cleanStream.dropFirst("http://".count)
                : cleanStream
            guard let finalURL = URL(string: httpsStream) else { continue }

            let sizeBytes = (dict["size"] as? NSNumber)?.intValue ?? 0
            if sizeBytes > 0 && sizeBytes < 250_000 {
                continue
            }

            var headers: [String: String] = ["User-Agent": Self.mobileUserAgent]
            if source == "netease" {
                headers["Referer"] = "https://music.163.com/"
            }

            // Pre-flight confirm the CDN actually serves playable full-length audio (reject 403/404/HTML).
            let verified = await verifyPlayableStream(url: finalURL, headers: headers, allowTrial: false)
            guard verified else { continue }

            let actualBR = (dict["br"] as? NSNumber)?.intValue ?? br
            let badge: String
            if actualBR >= 700 {
                badge = "FLAC"
            } else if actualBR >= 300 {
                badge = "320K"
            } else if actualBR >= 190 {
                badge = "192K"
            } else {
                badge = "128K"
            }

            return MusicStreamResolution(
                url: finalURL,
                headers: headers,
                qualityLabel: badge,
                sourceLabel: matchedTrack?.pluginName ?? sourceLabel,
                isTrial: false,
                matchedTrack: matchedTrack
            )
        }
        return nil
    }

    // MARK: - Built-in Source 2: Kuwo Official Direct Full-Track Engine (Independent, Zero GDStudio Contention)

    private func searchMiguDirect(keyword: String, plugin: MusicPluginRecord) async -> [MusicTrack] {
        guard !isCoolingDown("kuwo_direct") else { return [] }
        var comps = URLComponents(string: "https://search.kuwo.cn/r.s")
        comps?.queryItems = [
            URLQueryItem(name: "client", value: "kt"),
            URLQueryItem(name: "all", value: keyword),
            URLQueryItem(name: "pn", value: "0"),
            URLQueryItem(name: "rn", value: "16"),
            URLQueryItem(name: "uid", value: "794762570"),
            URLQueryItem(name: "ver", value: "kwplayer_ar_9.2.2.1"),
            URLQueryItem(name: "vipver", value: "1"),
            URLQueryItem(name: "show_copyright_off", value: "1"),
            URLQueryItem(name: "newver", value: "1"),
            URLQueryItem(name: "ft", value: "music"),
            URLQueryItem(name: "cluster", value: "0"),
            URLQueryItem(name: "strategy", value: "2012"),
            URLQueryItem(name: "encoding", value: "utf8"),
            URLQueryItem(name: "rformat", value: "json"),
            URLQueryItem(name: "vermerge", value: "1"),
            URLQueryItem(name: "mobi", value: "1"),
            URLQueryItem(name: "issubtitle", value: "1")
        ]
        guard let url = comps?.url else { return [] }
        var req = URLRequest(url: url, timeoutInterval: 3.8)
        req.setValue(Self.kuwoUserAgent, forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else {
            return []
        }

        let parsedRoot: [String: Any]?
        if let direct = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            parsedRoot = direct
        } else if let rawStr = String(data: data, encoding: .utf8),
                  let fixedData = rawStr.replacingOccurrences(of: "'", with: "\"").data(using: .utf8),
                  let repaired = try? JSONSerialization.jsonObject(with: fixedData) as? [String: Any] {
            parsedRoot = repaired
        } else {
            parsedRoot = nil
        }

        guard let abslist = parsedRoot?["abslist"] as? [[String: Any]], !abslist.isEmpty else {
            return []
        }

        return abslist.compactMap { item -> MusicTrack? in
            let rawRID = (item["MUSICRID"] as? String) ?? ""
            let rid = rawRID.replacingOccurrences(of: "MUSIC_", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rid.isEmpty,
                  let rawName = item["SONGNAME"] as? String else { return nil }
            let title = Self.stripHTMLTagsAndEntities(rawName)
            guard !title.isEmpty else { return nil }

            let durationSec = Double((item["DURATION"] as? String) ?? "") ?? ((item["DURATION"] as? NSNumber)?.doubleValue ?? 0)
            if durationSec > 0 && (durationSec < 45 || durationSec > 660) {
                return nil
            }

            let rawArtist = Self.stripHTMLTagsAndEntities((item["ARTIST"] as? String) ?? "")
                .replacingOccurrences(of: "\\u0026", with: "&")
            let artists = rawArtist
                .split(separator: "&")
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let album = Self.stripHTMLTagsAndEntities((item["ALBUM"] as? String) ?? "")

            // Prefer square album cover (`web_albumpic_short`, upgraded to 500px + async >=800px enrichment)
            // over `hts_MVPIC` (blurry 16:9 MV screenshot).
            var artwork: String?
            if let shortPic = item["web_albumpic_short"] as? String, !shortPic.isEmpty {
                let path = shortPic.hasPrefix("/") ? String(shortPic.dropFirst()) : shortPic
                artwork = MusicArtworkURLNormalizer.upgradeToHD("https://img4.kuwo.cn/star/albumcover/\(path)")
            } else if let mvPic = item["hts_MVPIC"] as? String, !mvPic.isEmpty {
                artwork = MusicArtworkURLNormalizer.upgradeToHD(mvPic)
            }

            return MusicTrack(
                id: "plugin:\(plugin.id):kuwo:\(rid)",
                sourceKind: .plugin,
                sourceID: rid,
                pluginID: plugin.id,
                pluginName: "酷我无损直连",
                title: title,
                artists: artists,
                album: album,
                duration: durationSec,
                artworkURL: artwork,
                qualityTag: "无损/320K"
            )
        }
    }

    private func resolveMiguDirectStream(
        track: MusicTrack,
        quality: MusicAudioQuality,
        sourceLabel: String
    ) async -> MusicStreamResolution? {
        guard !isCoolingDown("kuwo_direct"), !track.sourceID.isEmpty else { return nil }
        let primaryBitrates: [String]
        let fallbackBitrates: [String]
        switch quality {
        case .hires, .lossless:
            primaryBitrates = ["2000kflac", "320kmp3"]
            fallbackBitrates = ["128kmp3"]
        case .exhigh, .higher:
            primaryBitrates = ["320kmp3"]
            fallbackBitrates = ["128kmp3"]
        case .standard:
            primaryBitrates = ["128kmp3"]
            fallbackBitrates = []
        }
        let hosts = ["https://mobi.kuwo.cn/mobi.s", "https://nmobi.kuwo.cn/mobi.s"]

        if let fast = await resolveKuwoConcurrent(track: track, bitrates: primaryBitrates, hosts: hosts, preferLossless: quality == .lossless || quality == .hires) {
            return fast
        }
        if !fallbackBitrates.isEmpty {
            return await resolveKuwoConcurrent(track: track, bitrates: fallbackBitrates, hosts: hosts, preferLossless: false)
        }
        return nil
    }

    private func resolveKuwoConcurrent(
        track: MusicTrack,
        bitrates: [String],
        hosts: [String],
        preferLossless: Bool
    ) async -> MusicStreamResolution? {
        let avNativeFormats: Set<String> = ["mp3", "aac", "m4a", "flac", "mp4"]
        let rid = track.sourceID
        let sessionRef = self.session

        return await withTaskGroup(of: (Int, MusicStreamResolution?).self) { group in
            for (brIdx, br) in bitrates.enumerated() {
                for host in hosts {
                    group.addTask {
                        guard !Task.isCancelled else { return (brIdx, nil) }
                        var comps = URLComponents(string: host)
                        comps?.queryItems = [
                            URLQueryItem(name: "f", value: "web"),
                            URLQueryItem(name: "source", value: "kwplayercar_ar_6.0.0.9_B_jiakong_vh.apk"),
                            URLQueryItem(name: "from", value: "pc"),
                            URLQueryItem(name: "type", value: "convert_url_with_sign"),
                            URLQueryItem(name: "br", value: br),
                            URLQueryItem(name: "rid", value: rid)
                        ]
                        guard let reqURL = comps?.url else { return (brIdx, nil) }
                        var req = URLRequest(url: reqURL, timeoutInterval: 3.2)
                        req.setValue(Self.kuwoUserAgent, forHTTPHeaderField: "User-Agent")

                        guard let (data, resp) = try? await sessionRef.data(for: req),
                              (resp as? HTTPURLResponse)?.statusCode == 200,
                              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                              let d = root["data"] as? [String: Any],
                              let rawURL = (d["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                              !rawURL.isEmpty else {
                            return (brIdx, nil)
                        }

                        // Reject 11s/30s VIP voice prompts (`dur=11`, `br=1`) and encrypted formats (`mflac`/`mgg`/`kwm`).
                        let dur = (d["duration"] as? NSNumber)?.doubleValue ?? 0
                        let actualBR = (d["bitrate"] as? NSNumber)?.intValue ?? 0
                        let fmt = ((d["format"] as? String) ?? "mp3").lowercased()
                        if (dur > 0 && dur < 55) || (actualBR > 0 && actualBR < 64) || !avNativeFormats.contains(fmt) {
                            return (brIdx, nil)
                        }

                        var candidates: [URL] = []
                        if rawURL.hasPrefix("http://"), let httpsURL = URL(string: "https://" + rawURL.dropFirst("http://".count)) {
                            candidates.append(httpsURL)
                        }
                        if let origURL = URL(string: rawURL) {
                            candidates.append(origURL)
                        }

                        let headers = ["User-Agent": Self.mobileUserAgent]
                        for candidateURL in candidates {
                            if await self.verifyPlayableStream(url: candidateURL, headers: headers, allowTrial: false) {
                                let badge: String
                                if fmt == "flac" || actualBR >= 700 { badge = "FLAC" }
                                else if actualBR >= 300 { badge = "320K" }
                                else if actualBR >= 190 { badge = "192K" }
                                else { badge = "128K" }

                                let res = MusicStreamResolution(
                                    url: candidateURL,
                                    headers: headers,
                                    qualityLabel: badge,
                                    sourceLabel: "酷我直连",
                                    isTrial: false,
                                    matchedTrack: track
                                )
                                return (brIdx, res)
                            }
                        }
                        return (brIdx, nil)
                    }
                }
            }

            var bestLossy: MusicStreamResolution?
            for await (brIdx, res) in group {
                guard let res else { continue }
                let isLossless = MusicSourceFilter.isLosslessQualityLabel(res.qualityLabel)
                if isLossless || !preferLossless || brIdx == 0 {
                    group.cancelAll()
                    return res
                }
                bestLossy = bestLossy ?? res
            }
            return bestLossy
        }
    }

    // MARK: - Built-in Source 3: Bilibili Direct Audio (all/v2 Search + Cookie-Free PlayURL + Multi-CDN Failover)

    private func ensureBilibiliCookie() async -> String {
        if let cachedBiliCookie { return cachedBiliCookie }
        if let url = URL(string: "https://api.bilibili.com/x/frontend/finger/spi") {
            var req = URLRequest(url: url, timeoutInterval: 4.5)
            req.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
            if let (data, _) = try? await session.data(for: req),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let d = json["data"] as? [String: Any],
               let b3 = d["b_3"] as? String, !b3.isEmpty {
                let cookie = "buvid3=\(b3);"
                cachedBiliCookie = cookie
                return cookie
            }
        }
        return "buvid3=infoc;"
    }

    private func ensureBilibiliWbiKeys() async -> (imgKey: String, subKey: String)? {
        if let cached = cachedBiliWbiKeys, Date().timeIntervalSince(cached.fetchedAt) < 1800 {
            return (cached.imgKey, cached.subKey)
        }
        guard let url = URL(string: "https://api.bilibili.com/x/web-interface/nav") else { return nil }
        let cookie = await ensureBilibiliCookie()
        var req = URLRequest(url: url, timeoutInterval: 4.5)
        req.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        req.setValue(cookie, forHTTPHeaderField: "Cookie")

        guard let (data, _) = try? await session.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataObj = json["data"] as? [String: Any],
              let wbiImg = dataObj["wbi_img"] as? [String: Any],
              let imgURL = wbiImg["img_url"] as? String,
              let subURL = wbiImg["sub_url"] as? String else {
            return nil
        }
        let imgKey = BiliWbiSigner.extractKey(from: imgURL)
        let subKey = BiliWbiSigner.extractKey(from: subURL)
        guard !imgKey.isEmpty, !subKey.isEmpty else { return nil }
        cachedBiliWbiKeys = (imgKey, subKey, Date())
        return (imgKey, subKey)
    }

    private func searchBilibiliAudio(keyword: String, plugin: MusicPluginRecord) async -> [MusicTrack] {
        let primary = await executeBilibiliAllV2Search(keyword: keyword, plugin: plugin)
        if !primary.isEmpty { return primary }
        let lossless = await executeBilibiliAllV2Search(keyword: "\(keyword) 无损", plugin: plugin)
        if !lossless.isEmpty { return lossless }
        return await executeBilibiliWbiSearch(keyword: keyword, plugin: plugin)
    }

    /// Uses Bilibili's reliable `search/all/v2` endpoint (avoids empty results from `wbi/search/type`).
    private func executeBilibiliAllV2Search(keyword: String, plugin: MusicPluginRecord) async -> [MusicTrack] {
        let cookie = await ensureBilibiliCookie()
        var comps = URLComponents(string: "https://api.bilibili.com/x/web-interface/search/all/v2")
        comps?.queryItems = [
            URLQueryItem(name: "keyword", value: keyword),
            URLQueryItem(name: "page", value: "1")
        ]
        guard let url = comps?.url else { return [] }
        var req = URLRequest(url: url, timeoutInterval: 5.5)
        req.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        req.setValue(cookie, forHTTPHeaderField: "Cookie")

        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataObj = json["data"] as? [String: Any],
              let sections = dataObj["result"] as? [[String: Any]] else {
            return []
        }

        let videoItems = sections
            .first(where: { ($0["result_type"] as? String) == "video" })?["data"] as? [[String: Any]] ?? []
        return Self.parseBilibiliVideoItems(videoItems, plugin: plugin)
    }

    private func executeBilibiliWbiSearch(keyword: String, plugin: MusicPluginRecord) async -> [MusicTrack] {
        let cookie = await ensureBilibiliCookie()
        let params: [String: String] = [
            "search_type": "video",
            "keyword": keyword,
            "page": "1",
            "page_size": "14"
        ]
        guard let keys = await ensureBilibiliWbiKeys() else { return [] }
        let signed = BiliWbiSigner.sign(params: params, imgKey: keys.imgKey, subKey: keys.subKey)
        guard let wbiURL = URL(string: "https://api.bilibili.com/x/web-interface/wbi/search/type?\(signed.queryString)") else {
            return []
        }
        var req = URLRequest(url: wbiURL, timeoutInterval: 5.5)
        req.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        req.setValue(cookie, forHTTPHeaderField: "Cookie")

        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataObj = json["data"] as? [String: Any],
              let items = dataObj["result"] as? [[String: Any]], !items.isEmpty else {
            return []
        }
        return Self.parseBilibiliVideoItems(items, plugin: plugin)
    }

    private static func parseBilibiliVideoItems(_ items: [[String: Any]], plugin: MusicPluginRecord) -> [MusicTrack] {
        items.compactMap { item -> MusicTrack? in
            guard let bvid = item["bvid"] as? String, !bvid.isEmpty,
                  let rawTitle = item["title"] as? String else { return nil }

            let cleanTitle = Self.stripHTMLTagsAndEntities(rawTitle)
            guard !cleanTitle.isEmpty else { return nil }

            let durationSec = Self.parseColonDuration(item["duration"] as? String ?? "")
            if durationSec > 0 && (durationSec < 45 || durationSec > 660) {
                return nil
            }

            let author = (item["author"] as? String) ?? ""
            let pic = MusicArtworkURLNormalizer.upgradeToHD(item["pic"] as? String)

            return MusicTrack(
                sourceKind: .plugin,
                sourceID: bvid,
                pluginID: plugin.id,
                pluginName: plugin.name,
                title: cleanTitle,
                artists: author.isEmpty ? [] : [author],
                album: "哔哩哔哩",
                duration: durationSec,
                artworkURL: pic,
                qualityTag: "原声"
            )
        }
    }

    private func resolveBilibiliAudioStream(bvid: String, sourceLabel: String, matchedTrack: MusicTrack?) async -> MusicStreamResolution? {
        guard !bvid.isEmpty,
              let viewURL = URL(string: "https://api.bilibili.com/x/web-interface/view?bvid=\(bvid)") else {
            return nil
        }
        // IMPORTANT: Omit synthetic buvid cookies on `view` & `playurl` to avoid Bilibili HTTP 412 risk-control blocks.
        var viewReq = URLRequest(url: viewURL, timeoutInterval: 5.5)
        viewReq.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        viewReq.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")

        guard let (viewData, _) = try? await session.data(for: viewReq),
              let viewJSON = try? JSONSerialization.jsonObject(with: viewData) as? [String: Any],
              let vData = viewJSON["data"] as? [String: Any],
              let cid = (vData["cid"] as? NSNumber)?.int64Value, cid > 0 else {
            return nil
        }

        // Progressive HTML5 MP4 stream (100% AVPlayer-native seeking, AirPlay, crossfade & background playback)
        let playQueries = [
            "https://api.bilibili.com/x/player/playurl?bvid=\(bvid)&cid=\(cid)&qn=64&fnval=1&platform=html5&high_quality=1",
            "https://api.bilibili.com/x/player/playurl?bvid=\(bvid)&cid=\(cid)&qn=16&fnval=1&platform=html5&high_quality=1"
        ]
        let streamHeaders = [
            "Referer": "https://www.bilibili.com/",
            "User-Agent": Self.desktopUserAgent
        ]

        for queryStr in playQueries {
            guard let playURL = URL(string: queryStr) else { continue }
            var playReq = URLRequest(url: playURL, timeoutInterval: 5.5)
            playReq.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
            playReq.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")

            guard let (playData, resp) = try? await session.data(for: playReq),
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let playJSON = try? JSONSerialization.jsonObject(with: playData) as? [String: Any],
                  let pData = playJSON["data"] as? [String: Any],
                  let durl = pData["durl"] as? [[String: Any]],
                  let firstDurl = durl.first else {
                continue
            }

            var candidateURLs: [URL] = []
            if let primaryStr = firstDurl["url"] as? String, let u = URL(string: primaryStr) {
                candidateURLs.append(u)
            }
            if let backups = firstDurl["backup_url"] as? [String] {
                for b in backups {
                    if let u = URL(string: b), !candidateURLs.contains(u) {
                        candidateURLs.append(u)
                    }
                }
            }

            for (idx, candidateURL) in candidateURLs.enumerated() {
                if await verifyPlayableStream(url: candidateURL, headers: streamHeaders, allowTrial: false) {
                    let remainingBackups = candidateURLs.enumerated().compactMap { $0.offset == idx ? nil : $0.element }
                    return MusicStreamResolution(
                        url: candidateURL,
                        headers: streamHeaders,
                        qualityLabel: "原声",
                        sourceLabel: sourceLabel,
                        isTrial: false,
                        matchedTrack: matchedTrack,
                        backupURLs: remainingBackups
                    )
                }
            }
        }
        return nil
    }

    // MARK: - JavaScriptCore Sandbox (Non-Blocking Async HTTP Bridge · Zero DispatchSemaphore Deadlock)

    private final class JSPluginExecutionSession: @unchecked Sendable {
        private let jsQueue = DispatchQueue(label: "com.lgerkino.music.js-sandbox", qos: .userInitiated)
        private let lock = NSLock()
        private var activeDataTasks: [URLSessionDataTask] = []
        private var isFinished = false
        private var completion: ((String?) -> Void)?
        private var timeoutItem: DispatchWorkItem?
        private var retainedContext: JSContext?

        var hasFinished: Bool {
            lock.lock()
            defer { lock.unlock() }
            return isFinished
        }

        func setCompletion(_ block: @escaping (String?) -> Void) {
            lock.lock()
            completion = block
            lock.unlock()
        }

        func retainContext(_ ctx: JSContext) {
            lock.lock()
            if !isFinished {
                retainedContext = ctx
            }
            lock.unlock()
        }

        func track(_ task: URLSessionDataTask) {
            lock.lock()
            if isFinished {
                lock.unlock()
                task.cancel()
                return
            }
            activeDataTasks.append(task)
            lock.unlock()
        }

        func scheduleTimeout(seconds: TimeInterval) {
            let item = DispatchWorkItem { [weak self] in
                self?.finish(with: nil)
            }
            lock.lock()
            timeoutItem = item
            lock.unlock()
            jsQueue.asyncAfter(deadline: .now() + max(0.25, seconds), execute: item)
        }

        func runOnJSQueue(_ block: @escaping () -> Void) {
            jsQueue.async { [weak self] in
                guard let self, !self.hasFinished else { return }
                block()
            }
        }

        func finish(with value: String?) {
            lock.lock()
            guard !isFinished else {
                lock.unlock()
                return
            }
            isFinished = true
            let tasks = activeDataTasks
            activeDataTasks.removeAll()
            let cb = completion
            completion = nil
            let tItem = timeoutItem
            timeoutItem = nil
            let ctxToRelease = retainedContext
            retainedContext = nil
            lock.unlock()

            tItem?.cancel()
            tasks.forEach { $0.cancel() }
            if ctxToRelease != nil {
                jsQueue.async {
                    _ = ctxToRelease
                }
            }
            cb?(value)
        }

        func cancelAll() {
            finish(with: nil)
        }
    }

    private static func executeJSAsync(
        urlSession: URLSession,
        timeoutSeconds: TimeInterval = 4.0,
        scriptSetup: @escaping @Sendable (JSContext, JSPluginExecutionSession) -> Void
    ) async -> String? {
        if Task.isCancelled { return nil }
        let execSession = JSPluginExecutionSession()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                execSession.setCompletion { value in
                    continuation.resume(returning: value)
                }
                execSession.scheduleTimeout(seconds: timeoutSeconds)
                execSession.runOnJSQueue {
                    guard !execSession.hasFinished else { return }
                    guard let ctx = buildSandboxContext(session: execSession, urlSession: urlSession) else {
                        execSession.finish(with: nil)
                        return
                    }
                    execSession.retainContext(ctx)
                    scriptSetup(ctx, execSession)
                }
            }
        } onCancel: {
            execSession.cancelAll()
        }
    }

    private static func buildSandboxContext(session: JSPluginExecutionSession, urlSession: URLSession) -> JSContext? {
        guard let ctx = JSContext() else { return nil }
        ctx.evaluateScript("var module = { exports: {} }; var exports = module.exports; var global = this; var globalThis = this; var window = this;")

        // Non-blocking async HTTP bridge with short timeout & cancellation tracking (zero DispatchSemaphore.wait)
        let httpAsync: @convention(block) (String, String, [String: Any]?, String?, JSValue?) -> Void = { method, urlString, headers, body, callback in
            guard !session.hasFinished else { return }
            guard let url = URL(string: urlString) else {
                session.runOnJSQueue {
                    _ = callback?.call(withArguments: [["status": 0, "data": "", "headers": [:]]])
                    _ = callback?.context?.evaluateScript("__flushTimers();")
                }
                return
            }
            var req = URLRequest(url: url, timeoutInterval: 3.0)
            req.httpMethod = method.isEmpty ? "GET" : method.uppercased()
            req.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
            headers?.forEach { key, val in
                let strVal = "\(val)"
                if !strVal.isEmpty {
                    req.setValue(strVal, forHTTPHeaderField: key)
                }
            }
            if let body, !body.isEmpty {
                req.httpBody = body.data(using: .utf8)
            }
            let task = urlSession.dataTask(with: req) { data, resp, _ in
                let httpResp = resp as? HTTPURLResponse
                let code = httpResp?.statusCode ?? 0
                let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                var respHeaders: [String: String] = [:]
                httpResp?.allHeaderFields.forEach { k, v in
                    respHeaders["\(k)".lowercased()] = "\(v)"
                }
                let resultDict: [String: Any] = ["status": code, "data": text, "headers": respHeaders]
                session.runOnJSQueue {
                    guard !session.hasFinished else { return }
                    _ = callback?.call(withArguments: [resultDict])
                    _ = callback?.context?.evaluateScript("__flushTimers();")
                }
            }
            session.track(task)
            task.resume()
        }
        ctx.setObject(httpAsync, forKeyedSubscript: "__lgerHttpAsync" as NSString)

        // Native crypto helpers for `crypto-js` shim
        let md5Fn: @convention(block) (String) -> String = { input in
            Insecure.MD5.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        let sha256Fn: @convention(block) (String) -> String = { input in
            SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        let b64Encode: @convention(block) (String) -> String = { input in
            Data(input.utf8).base64EncodedString()
        }
        let b64Decode: @convention(block) (String) -> String = { input in
            Data(base64Encoded: input).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        }
        ctx.setObject(md5Fn, forKeyedSubscript: "__lgerMD5" as NSString)
        ctx.setObject(sha256Fn, forKeyedSubscript: "__lgerSHA256" as NSString)
        ctx.setObject(b64Encode, forKeyedSubscript: "__lgerB64Enc" as NSString)
        ctx.setObject(b64Decode, forKeyedSubscript: "__lgerB64Dec" as NSString)

        let shim = """
        var console = { log: function(){}, warn: function(){}, error: function(){}, info: function(){} };
        function atob(s) { return __lgerB64Dec(String(s || '')); }
        function btoa(s) { return __lgerB64Enc(String(s || '')); }
        var __timers = [];
        function setTimeout(fn) {
            if (typeof fn === 'function') { __timers.push(fn); }
            return __timers.length;
        }
        function clearTimeout() {}
        function __flushTimers() {
            var guard = 0;
            while (__timers.length > 0 && guard < 16) {
                guard++;
                var fn = __timers.shift();
                try { fn(); } catch (_) {}
            }
        }
        var Buffer = {
            from: function(val, enc) {
                var str = String(val == null ? '' : val);
                return {
                    toString: function(targetEnc) {
                        var t = (targetEnc || 'utf8').toLowerCase();
                        if (enc === 'base64' && (t === 'utf8' || t === 'utf-8')) return __lgerB64Dec(str);
                        if (t === 'base64') return __lgerB64Enc(str);
                        if (t === 'hex') {
                            var out = '';
                            for (var i = 0; i < str.length; i++) out += str.charCodeAt(i).toString(16).padStart(2, '0');
                            return out;
                        }
                        return str;
                    }
                };
            }
        };
        function URLSearchParams(init) {
            this._pairs = [];
            if (typeof init === 'string') {
                init.replace(/^\\?/, '').split('&').forEach(function(p) {
                    if (!p) return;
                    var idx = p.indexOf('=');
                    var k = idx >= 0 ? decodeURIComponent(p.slice(0, idx)) : decodeURIComponent(p);
                    var v = idx >= 0 ? decodeURIComponent(p.slice(idx + 1)) : '';
                    this._pairs.push([k, v]);
                }.bind(this));
            } else if (init && typeof init === 'object') {
                Object.keys(init).forEach(function(k) { this._pairs.push([k, String(init[k])]); }.bind(this));
            }
        }
        URLSearchParams.prototype.append = function(k, v) { this._pairs.push([String(k), String(v)]); };
        URLSearchParams.prototype.set = function(k, v) {
            this._pairs = this._pairs.filter(function(p) { return p[0] !== String(k); });
            this._pairs.push([String(k), String(v)]);
        };
        URLSearchParams.prototype.toString = function() {
            return this._pairs.map(function(p) { return encodeURIComponent(p[0]) + '=' + encodeURIComponent(p[1]); }).join('&');
        };
        function __parseMaybeJSON(raw) {
            if (typeof raw !== 'string') return raw;
            try { return JSON.parse(raw); } catch (_) { return raw; }
        }
        function __buildQuery(params) {
            if (!params || typeof params !== 'object') return '';
            return Object.keys(params).map(function(k) {
                return encodeURIComponent(k) + '=' + encodeURIComponent(params[k] == null ? '' : params[k]);
            }).join('&');
        }
        function __axiosCall(cfg) {
            cfg = cfg || {};
            var method = cfg.method ? String(cfg.method).toUpperCase() : 'GET';
            var url = cfg.url ? String(cfg.url) : '';
            if (cfg.baseURL && url.indexOf('http') !== 0) {
                url = String(cfg.baseURL).replace(/\\/$/, '') + '/' + url.replace(/^\\//, '');
            }
            if (cfg.params && typeof cfg.params === 'object') {
                var qs = __buildQuery(cfg.params);
                if (qs) url += (url.indexOf('?') >= 0 ? '&' : '?') + qs;
            }
            var headers = cfg.headers ? Object.assign({}, cfg.headers) : {};
            var body = '';
            if (cfg.data != null) {
                if (typeof cfg.data === 'string') {
                    body = cfg.data;
                } else {
                    body = JSON.stringify(cfg.data);
                    if (!headers['Content-Type'] && !headers['content-type']) {
                        headers['Content-Type'] = 'application/json';
                    }
                }
            }
            return new Promise(function(resolve) {
                __lgerHttpAsync(method, url, headers, body, function(resp) {
                    resp = resp || { status: 0, data: '', headers: {} };
                    var parsed = cfg.responseType === 'text' ? resp.data : __parseMaybeJSON(resp.data);
                    resolve({ status: resp.status, data: parsed, headers: resp.headers || {} });
                });
            });
        }
        var axios = function(cfg) { return __axiosCall(cfg); };
        axios.request = function(cfg) { return __axiosCall(cfg); };
        axios.get = function(url, cfg) { return __axiosCall(Object.assign({}, cfg || {}, { method: 'GET', url: url })); };
        axios.post = function(url, data, cfg) { return __axiosCall(Object.assign({}, cfg || {}, { method: 'POST', url: url, data: data })); };
        axios.create = function(defaults) {
            var inst = function(cfg) { return __axiosCall(Object.assign({}, defaults || {}, cfg || {})); };
            inst.get = function(url, cfg) { return inst(Object.assign({}, cfg || {}, { method: 'GET', url: url })); };
            inst.post = function(url, data, cfg) { return inst(Object.assign({}, cfg || {}, { method: 'POST', url: url, data: data })); };
            inst.request = inst;
            inst.default = inst;
            return inst;
        };
        axios.defaults = { headers: { common: {} } };
        axios.default = axios;

        function fetch(url, opts) {
            opts = opts || {};
            return new Promise(function(resolve) {
                __lgerHttpAsync(opts.method || 'GET', String(url || ''), opts.headers || {}, opts.body ? String(opts.body) : '', function(resp) {
                    resp = resp || { status: 0, data: '', headers: {} };
                    resolve({
                        ok: resp.status >= 200 && resp.status < 300,
                        status: resp.status,
                        headers: resp.headers || {},
                        text: function() { return Promise.resolve(String(resp.data || '')); },
                        json: function() { return Promise.resolve(__parseMaybeJSON(resp.data)); }
                    });
                });
            });
        }

        var __he = {
            decode: function(str) {
                if (typeof str !== 'string') return '';
                return str
                    .replace(/&amp;/g, '&')
                    .replace(/&lt;/g, '<')
                    .replace(/&gt;/g, '>')
                    .replace(/&quot;/g, '"')
                    .replace(/&#39;|&apos;/g, "'")
                    .replace(/&nbsp;/g, ' ');
            }
        };
        var __qs = {
            stringify: __buildQuery,
            parse: function(str) {
                var out = {};
                String(str || '').replace(/^\\?/, '').split('&').forEach(function(p) {
                    if (!p) return;
                    var i = p.indexOf('=');
                    if (i >= 0) out[decodeURIComponent(p.slice(0, i))] = decodeURIComponent(p.slice(i + 1));
                });
                return out;
            }
        };
        var __cryptoJS = {
            MD5: function(s) { var h = __lgerMD5(String(s)); return { toString: function() { return h; } }; },
            SHA256: function(s) { var h = __lgerSHA256(String(s)); return { toString: function() { return h; } }; },
            enc: {
                Utf8: {
                    parse: function(s) { return { _raw: String(s), toString: function() { return String(s); } }; },
                    stringify: function(w) { return w && w._raw != null ? String(w._raw) : String(w || ''); }
                },
                Base64: {
                    parse: function(s) { return { _raw: __lgerB64Dec(String(s)) }; },
                    stringify: function(w) { return __lgerB64Enc(w && w._raw != null ? String(w._raw) : String(w || '')); }
                },
                Hex: {
                    parse: function(s) { return { _raw: String(s) }; },
                    stringify: function(w) { return w && w._raw != null ? String(w._raw) : String(w || ''); }
                }
            }
        };
        function require(name) {
            if (name === 'axios') return axios;
            if (name === 'he') return __he;
            if (name === 'qs') return __qs;
            if (name === 'crypto-js') return __cryptoJS;
            if (name === 'buffer') return { Buffer: Buffer };
            return {};
        }

        // LX Music Global API Shim (`globalThis.lx`)
        var __lxHandlers = {};
        var __lxInitInfo = null;
        globalThis.lx = {
            EVENT_NAMES: {
                request: 'request',
                inited: 'inited',
                updateAlert: 'updateAlert'
            },
            env: 'mobile',
            version: '2.0.0',
            currentScriptInfo: { name: '', description: '', version: '', author: '', homepage: '' },
            on: function(eventName, handler) {
                __lxHandlers[eventName] = handler;
            },
            send: function(eventName, data) {
                if (eventName === 'inited') __lxInitInfo = data;
                return Promise.resolve();
            },
            request: function(url, options, callback) {
                if (typeof options === 'function') { callback = options; options = {}; }
                options = options || {};
                var body = '';
                if (options.body != null) {
                    body = (typeof options.body === 'string') ? options.body : JSON.stringify(options.body);
                } else if (options.form != null) {
                    body = __buildQuery(options.form);
                }
                __lgerHttpAsync(options.method || 'GET', String(url || ''), options.headers || {}, body, function(resp) {
                    resp = resp || { status: 0, data: '', headers: {} };
                    var parsed = __parseMaybeJSON(resp.data);
                    if (typeof callback === 'function') {
                        callback(null, { statusCode: resp.status, headers: resp.headers || {}, body: parsed }, parsed);
                    }
                });
                return function() {};
            },
            utils: {
                buffer: {
                    from: Buffer.from,
                    bufToString: function(b, enc) { return b && b.toString ? b.toString(enc) : String(b || ''); }
                }
            }
        };
        """
        ctx.evaluateScript(shim)
        return ctx
    }

    private static func runMusicFreeSearch(keyword: String, plugin: MusicPluginRecord, urlSession: URLSession) async -> [MusicTrack] {
        let escaped = keyword
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")

        let resolvedJSON = await executeJSAsync(urlSession: urlSession, timeoutSeconds: 3.5) { ctx, execSession in
            ctx.evaluateScript(plugin.scriptBody)
            let resolveBlock: @convention(block) (String) -> Void = { json in
                execSession.finish(with: json)
            }
            ctx.setObject(resolveBlock, forKeyedSubscript: "__lgerResolve" as NSString)

            let driver = """
            (function() {
                try {
                    var exp = module.exports && module.exports.default ? module.exports.default : module.exports;
                    if (exp && typeof exp.search === 'function') {
                        var p = exp.search("\(escaped)", 1, "music");
                        if (p && typeof p.then === 'function') {
                            p.then(function(res) {
                                var list = (res && Array.isArray(res.data)) ? res.data : (Array.isArray(res) ? res : []);
                                __lgerResolve(JSON.stringify(list));
                            }).catch(function() {
                                __lgerResolve("[]");
                            });
                        } else {
                            var list = (p && Array.isArray(p.data)) ? p.data : (Array.isArray(p) ? p : []);
                            __lgerResolve(JSON.stringify(list));
                        }
                    } else {
                        __lgerResolve("[]");
                    }
                } catch (e) {
                    __lgerResolve("[]");
                }
            })();
            __flushTimers();
            """
            ctx.evaluateScript(driver)
            if !execSession.hasFinished {
                ctx.evaluateScript("__flushTimers();")
            }
        }

        guard let jsonStr = resolvedJSON,
              let data = jsonStr.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }

        return arr.prefix(20).compactMap { item -> MusicTrack? in
            let idVal = Self.stringValue(item["id"])
                ?? Self.stringValue(item["songmid"])
                ?? Self.stringValue(item["bvid"])
                ?? Self.stringValue(item["hash"])
                ?? ""
            guard !idVal.isEmpty, let title = item["title"] as? String, !title.isEmpty else { return nil }
            let artist = (item["artist"] as? String) ?? ""
            let album = (item["album"] as? String) ?? ""
            let art = MusicArtworkURLNormalizer.upgradeToHD(item["artwork"] as? String)
            let urlStr = item["url"] as? String
            let dur = (item["duration"] as? NSNumber)?.doubleValue ?? 0
            let extraJSON: String? = (try? JSONSerialization.data(withJSONObject: item))
                .flatMap { String(data: $0, encoding: .utf8) }

            return MusicTrack(
                sourceKind: .plugin,
                sourceID: idVal,
                pluginID: plugin.id,
                pluginName: plugin.name,
                pluginExtraJSON: extraJSON,
                title: title,
                artists: artist.isEmpty ? [] : [artist],
                album: album,
                duration: dur > 10_000 ? dur / 1000.0 : dur,
                artworkURL: art,
                streamURL: urlStr
            )
        }
    }

    private static func runMusicFreeMediaSource(track: MusicTrack, quality: MusicAudioQuality, plugin: MusicPluginRecord, urlSession: URLSession) async -> MusicStreamResolution? {
        if let direct = track.streamURL, !direct.isEmpty, let url = URL(string: direct) {
            return MusicStreamResolution(url: url, qualityLabel: "直连", sourceLabel: plugin.name, matchedTrack: track)
        }

        let itemJSON: String
        if let raw = track.pluginExtraJSON, !raw.isEmpty {
            itemJSON = raw
        } else {
            let itemDict: [String: Any] = [
                "id": track.sourceID,
                "title": track.title,
                "artist": track.artistDisplay,
                "album": track.album
            ]
            guard let itemData = try? JSONSerialization.data(withJSONObject: itemDict),
                  let encoded = String(data: itemData, encoding: .utf8) else { return nil }
            itemJSON = encoded
        }

        let musicFreeQualities: [String]
        switch quality {
        case .hires, .lossless:
            musicFreeQualities = ["super", "high", "standard"]
        case .exhigh:
            musicFreeQualities = ["high", "standard"]
        case .higher:
            musicFreeQualities = ["standard", "low"]
        case .standard:
            musicFreeQualities = ["low", "standard"]
        }

        for q in musicFreeQualities {
            if Task.isCancelled { return nil }
            let resolvedJSON = await executeJSAsync(urlSession: urlSession, timeoutSeconds: 2.5) { ctx, execSession in
                ctx.evaluateScript(plugin.scriptBody)
                let resolveBlock: @convention(block) (String) -> Void = { json in
                    execSession.finish(with: json)
                }
                ctx.setObject(resolveBlock, forKeyedSubscript: "__lgerResolve" as NSString)

                let driver = """
                (function() {
                    try {
                        var exp = module.exports && module.exports.default ? module.exports.default : module.exports;
                        if (exp && typeof exp.getMediaSource === 'function') {
                            var p = exp.getMediaSource(\(itemJSON), "\(q)");
                            if (p && typeof p.then === 'function') {
                                p.then(function(res) {
                                    __lgerResolve(JSON.stringify(res || {}));
                                }).catch(function() {
                                    __lgerResolve("{}");
                                });
                            } else {
                                __lgerResolve(JSON.stringify(p || {}));
                            }
                        } else {
                            __lgerResolve("{}");
                        }
                    } catch (e) {
                        __lgerResolve("{}");
                    }
                })();
                __flushTimers();
                """
                ctx.evaluateScript(driver)
                if !execSession.hasFinished {
                    ctx.evaluateScript("__flushTimers();")
                }
            }

            guard let jsonStr = resolvedJSON,
                  let data = jsonStr.data(using: .utf8),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let urlStr = dict["url"] as? String,
                  !urlStr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let url = URL(string: urlStr.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                continue
            }
            let headers = (dict["headers"] as? [String: String]) ?? [:]
            return MusicStreamResolution(
                url: url,
                headers: headers,
                qualityLabel: ["super": "FLAC", "high": "320K", "standard": "HQ", "low": "STD"][q] ?? q,
                sourceLabel: plugin.name,
                isTrial: false,
                matchedTrack: track
            )
        }
        return nil
    }

    private static func runLXMediaSource(track: MusicTrack, quality: MusicAudioQuality, plugin: MusicPluginRecord, urlSession: URLSession) async -> MusicStreamResolution? {
        let lxSource: String
        switch track.sourceKind {
        case .netease: lxSource = "wy"
        default: lxSource = "wy"
        }

        let lxQualities: [String]
        switch quality {
        case .hires, .lossless: lxQualities = ["flac", "320k"]
        case .exhigh: lxQualities = ["320k", "128k"]
        case .higher, .standard: lxQualities = ["128k"]
        }

        let musicInfo: [String: Any] = [
            "id": track.sourceID,
            "songmid": track.sourceID,
            "hash": track.sourceID,
            "name": track.title,
            "singer": track.artistDisplay,
            "albumName": track.album
        ]
        guard let infoData = try? JSONSerialization.data(withJSONObject: musicInfo),
              let infoJSON = String(data: infoData, encoding: .utf8) else { return nil }

        for lxQ in lxQualities {
            if Task.isCancelled { return nil }
            let resolvedURL = await executeJSAsync(urlSession: urlSession, timeoutSeconds: 2.5) { ctx, execSession in
                ctx.evaluateScript(plugin.scriptBody)
                ctx.evaluateScript("__flushTimers();")
                let resolveBlock: @convention(block) (String) -> Void = { urlStr in
                    execSession.finish(with: urlStr)
                }
                ctx.setObject(resolveBlock, forKeyedSubscript: "__lgerResolve" as NSString)

                let driver = """
                (function() {
                    try {
                        var fn = __lxHandlers['request'];
                        if (typeof fn === 'function') {
                            var p = fn({
                                source: "\(lxSource)",
                                action: "musicUrl",
                                info: { type: "\(lxQ)", musicInfo: \(infoJSON) }
                            });
                            if (p && typeof p.then === 'function') {
                                p.then(function(res) {
                                    var u = (typeof res === 'string') ? res : (res && res.url ? res.url : '');
                                    __lgerResolve(String(u || ''));
                                }).catch(function() { __lgerResolve(''); });
                            } else {
                                var u = (typeof p === 'string') ? p : (p && p.url ? p.url : '');
                                __lgerResolve(String(u || ''));
                            }
                        } else {
                            __lgerResolve('');
                        }
                    } catch (e) {
                        __lgerResolve('');
                    }
                })();
                __flushTimers();
                """
                ctx.evaluateScript(driver)
                if !execSession.hasFinished {
                    ctx.evaluateScript("__flushTimers();")
                }
            }

            if let raw = resolvedURL?.trimmingCharacters(in: .whitespacesAndNewlines),
               raw.hasPrefix("http"),
               let url = URL(string: raw) {
                return MusicStreamResolution(
                    url: url,
                    qualityLabel: lxQ == "flac" ? "FLAC" : lxQ.uppercased(),
                    sourceLabel: plugin.name,
                    isTrial: false,
                    matchedTrack: track
                )
            }
        }
        return nil
    }

    // MARK: - Helpers

    private static func stringValue(_ any: Any?) -> String? {
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        return nil
    }

    private static func stripHTMLTagsAndEntities(_ raw: String) -> String {
        let noTags = raw.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return noTags
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseColonDuration(_ raw: String) -> TimeInterval {
        let parts = raw.split(separator: ":").compactMap { Double($0) }
        if parts.count == 2 {
            return parts[0] * 60 + parts[1]
        } else if parts.count == 3 {
            return parts[0] * 3600 + parts[1] * 60 + parts[2]
        }
        return 0
    }
}

// MARK: - Lossless-First Source Filtering & Tiering Policy

public enum MusicSourceFilter {
    /// Max lossless primary plugin sources queried in Stage 1 (alongside native NetEase FLAC).
    public static let maxLosslessPrimaryPlugins = 2
    /// Max reliable fallback sources queried in Stage 2 only when Stage 1 misses.
    public static let maxFallbackPlugins = 2

    public struct RoutingPlan: Sendable {
        public let losslessPrimary: [MusicPluginRecord]
        public let reliableFallbacks: [MusicPluginRecord]
        public let neteaseVIPUnlock: MusicPluginRecord?
        public let lxUnlockers: [MusicPluginRecord]
        public let blocked: [MusicPluginRecord]

        public var allActiveSearchPlugins: [MusicPluginRecord] {
            losslessPrimary + reliableFallbacks
        }
    }

    private static let uselessSourceKeywords: [String] = [
        "喜马拉雅", "ximalaya", "听书", "有声", "播客", "podcast", "小宇宙", "xiaoyuzhou",
        "电台", "广播", "radio", "铃声", "抖音", "douyin", "快手", "kuaishou", "tiktok",
        "5sing", "唱吧", "全民k歌", "猫耳", "missevan", "漫播", "荔枝", "蜻蜓", "企鹅fm",
        "youtube", "youtu.be", "soundcloud", "audiomack", "bandcamp",
        "bilibili", "b站", "哔哩", "acfun", "a站", "短视频", "直播", "相声", "评书", "小说"
    ]

    private static let losslessSourceKeywords: [String] = [
        "无损", "flac", "hi-res", "hires", "lossless", "sq",
        "joox", "qq", "小秋", "网易", "netease", "小芸",
        "酷我", "kuwo", "小蜗", "酷狗", "kugou", "小枸", "咪咕", "migu",
        "apple", "tidal", "qobuz"
    ]

    /// True for noisy, video-based, non-music, audiobook, podcast, radio, or low-reliability sources
    /// that should be blocked by default so playback/search never wastes requests on them.
    public static func isUselessPlugin(_ plugin: MusicPluginRecord) -> Bool {
        if let builtin = plugin.builtinKind {
            return builtin == .bilibiliAudio
        }
        let haystack = "\(plugin.name) \(plugin.sourceURL ?? "")".lowercased()
        return uselessSourceKeywords.contains { haystack.contains($0) }
    }

    /// True when the source is lossless-capable (FLAC / Hi-Res studio catalog).
    public static func isLosslessCapable(_ plugin: MusicPluginRecord) -> Bool {
        if let builtin = plugin.builtinKind {
            return builtin.sourceTier == .losslessPrimary
        }
        if isUselessPlugin(plugin) { return false }
        let haystack = "\(plugin.name) \(plugin.sourceURL ?? "")".lowercased()
        if losslessSourceKeywords.contains(where: { haystack.contains($0) }) {
            return true
        }
        let bodyLower = plugin.scriptBody.prefix(4000).lowercased()
        return bodyLower.contains("flac") || bodyLower.contains("super") || bodyLower.contains("lossless")
    }

    public static func tier(for plugin: MusicPluginRecord) -> MusicSourceTier {
        if let builtin = plugin.builtinKind {
            return builtin.sourceTier
        }
        if isUselessPlugin(plugin) {
            return .blocked
        }
        return isLosslessCapable(plugin) ? .losslessPrimary : .reliableFallback
    }

    public static func roleBadge(for plugin: MusicPluginRecord) -> String {
        if let builtin = plugin.builtinKind {
            return builtin.roleBadge
        }
        switch tier(for: plugin) {
        case .losslessPrimary: return "无损优先"
        case .reliableFallback: return "兜底源"
        case .blocked: return "已屏蔽"
        }
    }

    /// Selects a lean, lossless-first routing plan:
    /// - Lossless primary sources first (up to `maxLosslessPrimaryPlugins`)
    /// - 1–2 reliable fallbacks (`maxFallbackPlugins`)
    /// - All useless, non-music, disabled, or excess sources blocked/skipped.
    public static func selectRoutingPlan(from plugins: [MusicPluginRecord]) -> RoutingPlan {
        var blocked: [MusicPluginRecord] = []
        var neteaseVIP: MusicPluginRecord?
        var lxCandidates: [MusicPluginRecord] = []
        var searchableCandidates: [MusicPluginRecord] = []

        for plugin in plugins {
            guard plugin.isEnabled else {
                blocked.append(plugin)
                continue
            }
            if isUselessPlugin(plugin) {
                blocked.append(plugin)
                continue
            }
            if plugin.builtinKind == .gdNetease {
                neteaseVIP = plugin
                continue
            }
            if plugin.isLXFormat {
                lxCandidates.append(plugin)
                continue
            }
            searchableCandidates.append(plugin)
        }

        // Order lossless primary sources ahead of fallbacks, preserving built-in priority rank.
        searchableCandidates.sort { lhs, rhs in
            let lt = tier(for: lhs)
            let rt = tier(for: rhs)
            if lt != rt { return lt < rt }
            let lp = lhs.builtinKind?.priorityRank ?? 50
            let rp = rhs.builtinKind?.priorityRank ?? 50
            if lp != rp { return lp < rp }
            return lhs.addedAt < rhs.addedAt
        }

        var primary: [MusicPluginRecord] = []
        var fallbacks: [MusicPluginRecord] = []

        for plugin in searchableCandidates {
            if tier(for: plugin) == .losslessPrimary && primary.count < maxLosslessPrimaryPlugins {
                primary.append(plugin)
            } else if fallbacks.count < maxFallbackPlugins {
                fallbacks.append(plugin)
            } else {
                blocked.append(plugin)
            }
        }

        let activeLX = Array(lxCandidates.prefix(maxFallbackPlugins))
        if lxCandidates.count > maxFallbackPlugins {
            blocked.append(contentsOf: lxCandidates.dropFirst(maxFallbackPlugins))
        }

        return RoutingPlan(
            losslessPrimary: primary,
            reliableFallbacks: fallbacks,
            neteaseVIPUnlock: neteaseVIP,
            lxUnlockers: activeLX,
            blocked: blocked
        )
    }

    public static func prioritizedSearchPlugins(from plugins: [MusicPluginRecord]) -> [MusicPluginRecord] {
        selectRoutingPlan(from: plugins).allActiveSearchPlugins
    }

    // When no lossless candidate arrives, compare the returned tier before
    // source priority. An unknown tier must not displace a known 320k stream.
    static func fallbackRank(_ label: String, primary: Bool) -> Int {
        let name = label.uppercased()
        let tier: Int
        if isLosslessQualityLabel(name) { tier = 5 }
        else if name.contains("320") || name == "EXHIGH" { tier = 4 }
        else if name.contains("256") { tier = 3 }
        else if name.contains("192") || name == "HIGHER" || name == "HQ" { tier = 2 }
        else if name.contains("128") || name == "STANDARD" || name == "STD" { tier = 1 }
        else { tier = 0 }
        return tier * 2 + (primary ? 1 : 0)
    }

    public static func isLosslessQualityLabel(_ label: String) -> Bool {
        let up = label.uppercased()
        return up.contains("FLAC") || up.contains("HI-RES") || up.contains("HIRES") || up.contains("无损") || up.contains("ALAC")
    }
}

// MARK: - Smart Lossless-First Fallback Router & Anti-Cover Matcher

@MainActor
public final class MusicSourceRouter {
    private let netease: NeteaseMusicClient
    private let appleCatalog: AppleMusicCatalogClient
    private let pluginRuntime: MusicPluginRuntime
    private let store: MusicStore

    public init(
        netease: NeteaseMusicClient,
        appleCatalog: AppleMusicCatalogClient,
        pluginRuntime: MusicPluginRuntime,
        store: MusicStore
    ) {
        self.netease = netease
        self.appleCatalog = appleCatalog
        self.pluginRuntime = pluginRuntime
        self.store = store
    }

    /// Resolves the best playable full-length URL with strict lossless priority + 1–2 reliable fallbacks:
    /// 1. Offline downloaded / local imported / auto-cached file (instant 0ms)
    /// 2. Direct stream URL (CloudDrive / WebDAV)
    /// 3. Direct NetEase native lossless stream (unlocks VIP via GD NetEase / LX if trial)
    /// 4. Direct Plugin / Built-in source track
    /// 5. Stage 1 — Lossless Primary Race (Native NetEase FLAC + Lossless Primary plugins e.g. JOOX)
    /// 6. Stage 2 — 1–2 Reliable Fallbacks ONLY if Stage 1 missed (e.g. Kuwo Direct FLAC/320K, GD NetEase VIP)
    ///    Useless / noisy / excess sources are blocked and never queried.
    /// 7. Last-resort preview fallback (30s NetEase / Apple preview)
    nonisolated private static func withBudget<T: Sendable>(
        seconds: TimeInterval,
        operation: @escaping @Sendable () async -> T?
    ) async -> T? {
        try? await SearchQueryHelpers.withTimeout(seconds: max(0.15, seconds), operation: operation)
    }

    public func resolvePlayableStream(
        for track: MusicTrack,
        quality: MusicAudioQuality,
        excludingURLs: Set<String> = []
    ) async -> MusicStreamResolution? {
        if Task.isCancelled { return nil }
        func isAllowed(_ res: MusicStreamResolution) -> Bool {
            !excludingURLs.contains(res.url.absoluteString)
        }

        // 1. Offline downloaded or local imported file
        if excludingURLs.isEmpty, let localURL = store.savedAudioURL(for: track) {
            return MusicStreamResolution(
                url: localURL,
                qualityLabel: "离线",
                sourceLabel: track.sourceKind == .localFile ? "本机" : "已下载"
            )
        }

        if excludingURLs.isEmpty, let url = store.cachedAudioURL(for: track, quality: quality) {
            return MusicStreamResolution(url: url, qualityLabel: "已缓存", sourceLabel: "自动缓存")
        }

        // 2. Direct stream (e.g. WebDAV / Alist / CloudDrive)
        if track.sourceKind == .cloudDrive, let raw = track.streamURL, let url = URL(string: raw),
           !excludingURLs.contains(url.absoluteString) {
            return MusicStreamResolution(
                url: url,
                headers: track.streamHeaders ?? [:],
                qualityLabel: "直连",
                sourceLabel: "网盘"
            )
        }

        let plan = MusicSourceFilter.selectRoutingPlan(from: store.plugins)
        let runtime = self.pluginRuntime
        let ncmClient = self.netease
        let allPlugins = store.plugins
        var trialFallback: MusicStreamResolution?

        // 2.5. Fast-path: Remembered Source Choice with <= 2.2s hard budget (never stalls fast skips)
        if let remembered = store.rememberedSource(for: track) {
            let matchedRemembered = remembered.matchedTrack
            let rememberedRes = await Self.withBudget(seconds: 2.2) {
                await Self.resolveRememberedTrack(
                    matchedRemembered,
                    quality: quality,
                    plan: plan,
                    plugins: allPlugins,
                    netease: ncmClient,
                    pluginRuntime: runtime,
                    excludingURLs: excludingURLs
                )
            }
            if Task.isCancelled { return nil }
            if let rememberedRes {
                return MusicStreamResolution(
                    url: rememberedRes.url,
                    headers: rememberedRes.headers,
                    qualityLabel: rememberedRes.qualityLabel,
                    sourceLabel: rememberedRes.sourceLabel,
                    isTrial: rememberedRes.isTrial,
                    matchedTrack: rememberedRes.matchedTrack ?? remembered.matchedTrack,
                    backupURLs: rememberedRes.backupURLs,
                    fromRememberedSource: true
                )
            } else {
                store.recordRememberedSourceFailure(for: track)
            }
        }

        // 3. Direct NetEase track -> native lossless (<= 2.2s); if trial/miss, race GD NetEase + all LX unlockers concurrently with 3.0s budget
        if track.sourceKind == .netease {
            let nativeRes: MusicStreamResolution? = await Self.withBudget(seconds: 2.2) {
                try? await ncmClient.resolveStreamURL(songID: track.sourceID, quality: quality)
            }
            if Task.isCancelled { return nil }
            if let res = nativeRes, isAllowed(res) {
                if !res.isTrial {
                    return res
                }
                trialFallback = res
            }

            if plan.neteaseVIPUnlock != nil || !plan.lxUnlockers.isEmpty {
                let gdNetease = plan.neteaseVIPUnlock
                let lxUnlockers = plan.lxUnlockers
                let unlocked: MusicStreamResolution? = await Self.withBudget(seconds: 3.0) {
                    await withTaskGroup(of: MusicStreamResolution?.self) { group -> MusicStreamResolution? in
                        if let gdNetease {
                            group.addTask {
                                guard let res = await runtime.unlockNeteaseDirect(songID: track.sourceID, quality: quality, plugin: gdNetease),
                                      !excludingURLs.contains(res.url.absoluteString) else {
                                    return nil
                                }
                                return res
                            }
                        }
                        for lxPlugin in lxUnlockers {
                            group.addTask {
                                guard let res = await runtime.resolveMediaURL(track: track, quality: quality, plugin: lxPlugin),
                                      !excludingURLs.contains(res.url.absoluteString) else {
                                    return nil
                                }
                                return res
                            }
                        }
                        for await candidate in group {
                            if let candidate {
                                group.cancelAll()
                                return candidate
                            }
                        }
                        return nil
                    }
                }
                if Task.isCancelled { return nil }
                if let unlocked, isAllowed(unlocked) {
                    store.saveRememberedSource(for: track, matchedTrack: unlocked.matchedTrack ?? track, qualityLabel: unlocked.qualityLabel, sourceLabel: unlocked.sourceLabel, isManual: false)
                    return unlocked
                }
            }
        }

        // 4. Direct Plugin / Built-in source track with <= 2.4s budget
        if track.sourceKind == .plugin,
           let plugin = allPlugins.first(where: { $0.isEnabled && ($0.id == track.pluginID || $0.name == track.pluginID) }) {
            if !excludingURLs.isEmpty {
                await runtime.invalidateCachedURL(for: track, pluginID: plugin.id)
            }
            let directPluginRes = await Self.withBudget(seconds: 2.4) {
                await runtime.resolveMediaURL(track: track, quality: quality, plugin: plugin)
            }
            if Task.isCancelled { return nil }
            if let res = directPluginRes, isAllowed(res) {
                return res
            }
        }

        if Task.isCancelled { return nil }
        let queries = Self.cleanSearchQueries(for: track)
        let query = queries.primary
        let fallbackTitleQuery = queries.titleOnly
        let shouldRaceNetease = (track.sourceKind != .netease)
        let preferLossless = (quality == .lossless || quality == .hires)
        let gdNeteasePlugin = plan.neteaseVIPUnlock

        enum StageOutcome: Sendable {
            case resolved(MusicStreamResolution, isLossless: Bool, isPrimaryTier: Bool)
            case trial(MusicStreamResolution, matchedNeteaseID: String?)
            case miss
            case losslessGraceExpired
            case raceBudgetExpired
        }

        // 5. Unified Concurrent Race with hard 4.5s total budget:
        //    - NetEase Native + Immediate GD NetEase VIP Unlock
        //    - Lossless Primary plugins (e.g. JOOX FLAC)
        //    - Reliable Fallbacks (e.g. Kuwo Direct FLAC/320K)
        //    Lossless primary sources get a 0.85s grace window if a lossy fallback returns first.
        let race: (best: MusicStreamResolution?, trial: MusicStreamResolution?) = await withTaskGroup(of: StageOutcome.self) { group in
            var pendingCount = 0

            if shouldRaceNetease {
                pendingCount += 1
                group.addTask {
                    var candidates = (try? await ncmClient.searchTracks(keyword: query, limit: 8)) ?? []
                    if Self.pickBestMatch(for: track, in: candidates) == nil,
                       let altQ = fallbackTitleQuery, altQ != query {
                        let extra = (try? await ncmClient.searchTracks(keyword: altQ, limit: 8)) ?? []
                        candidates.append(contentsOf: extra)
                    }
                    guard !Task.isCancelled, let best = Self.pickBestMatch(for: track, in: candidates) else {
                        return .miss
                    }
                    if let res = try? await ncmClient.resolveStreamURL(songID: best.sourceID, quality: quality) {
                        if !res.isTrial && !excludingURLs.contains(res.url.absoluteString) {
                            if await runtime.verifyPlayableStream(url: res.url, headers: res.headers, allowTrial: false) {
                                let resolved = MusicStreamResolution(
                                    url: res.url,
                                    headers: res.headers,
                                    qualityLabel: res.qualityLabel,
                                    sourceLabel: "网易云匹配",
                                    isTrial: false,
                                    matchedTrack: best
                                )
                                return .resolved(resolved, isLossless: MusicSourceFilter.isLosslessQualityLabel(res.qualityLabel), isPrimaryTier: true)
                            }
                        }
                        if let gdNeteasePlugin,
                           let unlocked = await runtime.unlockNeteaseDirect(songID: best.sourceID, quality: quality, plugin: gdNeteasePlugin),
                           !excludingURLs.contains(unlocked.url.absoluteString) {
                            let resolved = MusicStreamResolution(
                                url: unlocked.url,
                                headers: unlocked.headers,
                                qualityLabel: unlocked.qualityLabel,
                                sourceLabel: unlocked.sourceLabel,
                                isTrial: false,
                                matchedTrack: best
                            )
                            return .resolved(resolved, isLossless: MusicSourceFilter.isLosslessQualityLabel(resolved.qualityLabel), isPrimaryTier: true)
                        }
                        if !excludingURLs.contains(res.url.absoluteString) {
                            let trialRes = MusicStreamResolution(
                                url: res.url,
                                headers: res.headers,
                                qualityLabel: "网易云试听",
                                sourceLabel: "网易云",
                                isTrial: true,
                                matchedTrack: best
                            )
                            return .trial(trialRes, matchedNeteaseID: best.sourceID)
                        }
                    }
                    return .miss
                }
            }

            for plugin in plan.losslessPrimary {
                pendingCount += 1
                group.addTask {
                    var candidates = await runtime.search(keyword: query, plugin: plugin)
                    var ranked = Self.filterAndRankCandidates(for: track, in: candidates)
                    if ranked.isEmpty, let altQ = fallbackTitleQuery, altQ != query {
                        candidates = await runtime.search(keyword: altQ, plugin: plugin)
                        ranked = Self.filterAndRankCandidates(for: track, in: candidates)
                    }
                    if let res = await Self.resolveFirstValidCandidate(
                        ranked: ranked,
                        plugin: plugin,
                        quality: quality,
                        excludingURLs: excludingURLs,
                        runtime: runtime
                    ) {
                        return .resolved(res, isLossless: MusicSourceFilter.isLosslessQualityLabel(res.qualityLabel), isPrimaryTier: true)
                    }
                    return .miss
                }
            }

            for plugin in plan.reliableFallbacks {
                pendingCount += 1
                group.addTask {
                    var candidates = await runtime.search(keyword: query, plugin: plugin)
                    var ranked = Self.filterAndRankCandidates(for: track, in: candidates)
                    if ranked.isEmpty, let altQ = fallbackTitleQuery, altQ != query {
                        candidates = await runtime.search(keyword: altQ, plugin: plugin)
                        ranked = Self.filterAndRankCandidates(for: track, in: candidates)
                    }
                    if let res = await Self.resolveFirstValidCandidate(
                        ranked: ranked,
                        plugin: plugin,
                        quality: quality,
                        excludingURLs: excludingURLs,
                        runtime: runtime
                    ) {
                        return .resolved(res, isLossless: MusicSourceFilter.isLosslessQualityLabel(res.qualityLabel), isPrimaryTier: false)
                    }
                    return .miss
                }
            }

            guard pendingCount > 0 else { return (nil, nil) }

            // Hard 4.5s overall budget so slow/dead sources never stretch resolution into a 10-20s stall
            group.addTask {
                try? await Task.sleep(nanoseconds: 4_500_000_000)
                return .raceBudgetExpired
            }

            var bestFallback: MusicStreamResolution?
            var bestRank = -1
            var stageTrial: MusicStreamResolution?
            var graceStarted = false

            for await outcome in group {
                switch outcome {
                case .resolved(let res, let isLossless, let isPrimaryTier):
                    pendingCount -= 1
                    if isLossless || !preferLossless {
                        group.cancelAll()
                        return (res, stageTrial)
                    }
                    let rank = MusicSourceFilter.fallbackRank(res.qualityLabel, primary: isPrimaryTier)
                    if rank > bestRank {
                        bestRank = rank
                        bestFallback = res
                    }
                    if pendingCount <= 0 {
                        group.cancelAll()
                        return (bestFallback, stageTrial)
                    }
                    if !graceStarted {
                        graceStarted = true
                        group.addTask {
                            try? await Task.sleep(nanoseconds: 850_000_000)
                            return .losslessGraceExpired
                        }
                    }
                case .losslessGraceExpired:
                    if let fb = bestFallback {
                        group.cancelAll()
                        return (fb, stageTrial)
                    }
                case .raceBudgetExpired:
                    group.cancelAll()
                    return (bestFallback, stageTrial)
                case .trial(let res, _):
                    pendingCount -= 1
                    stageTrial = stageTrial ?? res
                    if pendingCount <= 0 {
                        group.cancelAll()
                        return (bestFallback, stageTrial)
                    }
                case .miss:
                    pendingCount -= 1
                    if pendingCount <= 0 {
                        group.cancelAll()
                        return (bestFallback, stageTrial)
                    }
                }
            }
            return (bestFallback, stageTrial)
        }

        if let winner = race.best {
            if !winner.isTrial, let matched = winner.matchedTrack {
                store.saveRememberedSource(
                    for: track,
                    matchedTrack: matched,
                    qualityLabel: winner.qualityLabel,
                    sourceLabel: winner.sourceLabel,
                    isManual: false
                )
            }
            return winner
        }
        if let t = race.trial {
            trialFallback = trialFallback ?? t
        }

        if excludingURLs.isEmpty, let url = store.localPlayableURL(for: track) {
            return MusicStreamResolution(url: url, qualityLabel: "缓存回退", sourceLabel: "自动缓存")
        }

        // 6. Last-resort preview fallback so playback fails gracefully only if literally every active source missed
        if let trialFallback, isAllowed(trialFallback) {
            return trialFallback
        }
        if let preview = track.previewURL, let url = URL(string: preview), !excludingURLs.contains(url.absoluteString) {
            return MusicStreamResolution(url: url, qualityLabel: "试听", sourceLabel: "Apple 试听", isTrial: true)
        }
        if Task.isCancelled { return nil }
        let storefront = store.config.appleStorefront
        let appleClient = self.appleCatalog
        if let previewRes: MusicStreamResolution = await Self.withBudget(seconds: 2.0, operation: { () async -> MusicStreamResolution? in
            guard let itunesMatches = try? await appleClient.searchTracks(keyword: query, country: storefront, limit: 5),
                  let best = Self.pickBestMatch(for: track, in: itunesMatches),
                  let preview = best.previewURL, let url = URL(string: preview),
                  !excludingURLs.contains(url.absoluteString) else {
                return nil
            }
            return MusicStreamResolution(url: url, qualityLabel: "试听", sourceLabel: "Apple 试听", isTrial: true)
        }) {
            return previewRes
        }
        return nil
    }

    nonisolated private static func resolveRememberedTrack(
        _ matched: MusicTrack,
        quality: MusicAudioQuality,
        plan: MusicSourceFilter.RoutingPlan,
        plugins: [MusicPluginRecord],
        netease: NeteaseMusicClient,
        pluginRuntime: MusicPluginRuntime,
        excludingURLs: Set<String>
    ) async -> MusicStreamResolution? {
        if matched.sourceKind == .netease {
            if let res = try? await netease.resolveStreamURL(songID: matched.sourceID, quality: quality),
               !res.isTrial,
               !excludingURLs.contains(res.url.absoluteString),
               await pluginRuntime.verifyPlayableStream(url: res.url, headers: res.headers, allowTrial: false) {
                return MusicStreamResolution(
                    url: res.url,
                    headers: res.headers,
                    qualityLabel: res.qualityLabel,
                    sourceLabel: res.sourceLabel,
                    isTrial: false,
                    matchedTrack: matched
                )
            }
            if let gdNetease = plan.neteaseVIPUnlock,
               let unlocked = await pluginRuntime.unlockNeteaseDirect(songID: matched.sourceID, quality: quality, plugin: gdNetease),
               !excludingURLs.contains(unlocked.url.absoluteString) {
                return MusicStreamResolution(
                    url: unlocked.url,
                    headers: unlocked.headers,
                    qualityLabel: unlocked.qualityLabel,
                    sourceLabel: unlocked.sourceLabel,
                    isTrial: false,
                    matchedTrack: matched
                )
            }
            return nil
        }

        if matched.sourceKind == .plugin,
           let plugin = plugins.first(where: { $0.id == matched.pluginID || $0.name == matched.pluginID }) {
            if !excludingURLs.isEmpty {
                await pluginRuntime.invalidateCachedURL(for: matched, pluginID: plugin.id)
            }
            if let res = await pluginRuntime.resolveMediaURL(track: matched, quality: quality, plugin: plugin),
               !excludingURLs.contains(res.url.absoluteString) {
                return res
            }
        }
        return nil
    }

    nonisolated public static func cleanSearchQueries(for track: MusicTrack) -> (primary: String, titleOnly: String?) {
        let strippedTitle = track.title
            .replacingOccurrences(of: "\\([^)]*\\)|（[^）]*）|\\[[^\\]]*\\]|【[^】]*】", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+-\\s+(Single|EP|Remaster.*|Deluxe.*|Explicit.*)$", with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let coreTitle = strippedTitle.isEmpty ? track.title.trimmingCharacters(in: .whitespacesAndNewlines) : strippedTitle
        let primaryArtist = (track.artists.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let primary = "\(coreTitle) \(primaryArtist)".trimmingCharacters(in: .whitespacesAndNewlines)
        let titleOnly = primaryArtist.isEmpty ? nil : coreTitle
        return (primary.isEmpty ? track.title : primary, titleOnly)
    }

    nonisolated private static func resolveFirstValidCandidate(
        ranked: [MusicTrack],
        plugin: MusicPluginRecord,
        quality: MusicAudioQuality,
        excludingURLs: Set<String>,
        runtime: MusicPluginRuntime
    ) async -> MusicStreamResolution? {
        for cand in ranked.prefix(2) {
            if Task.isCancelled { return nil }
            if !excludingURLs.isEmpty {
                await runtime.invalidateCachedURL(for: cand, pluginID: plugin.id)
            }
            if let res = await runtime.resolveMediaURL(track: cand, quality: quality, plugin: plugin) {
                if !excludingURLs.contains(res.url.absoluteString) {
                    return res
                }
                for mirror in res.backupURLs where !excludingURLs.contains(mirror.absoluteString) {
                    if await runtime.verifyPlayableStream(url: mirror, headers: res.headers, allowTrial: res.isTrial) {
                        return MusicStreamResolution(
                            url: mirror,
                            headers: res.headers,
                            qualityLabel: res.qualityLabel,
                            sourceLabel: res.sourceLabel,
                            isTrial: res.isTrial,
                            matchedTrack: res.matchedTrack,
                            backupURLs: res.backupURLs.filter { $0 != mirror }
                        )
                    }
                }
            }
        }
        return nil
    }

    /// Returns filtered, ranked candidate matches concurrently across lossless-primary + fallback sources (useless sources blocked).
    public func searchAlternateCandidates(for track: MusicTrack) async -> [MusicTrack] {
        let query = "\(track.title) \(track.artists.first ?? "")".trimmingCharacters(in: .whitespacesAndNewlines)
        let activePlugins = MusicSourceFilter.prioritizedSearchPlugins(from: store.plugins)
        let runtime = self.pluginRuntime

        async let ncmTask: [MusicTrack] = (try? await netease.searchTracks(keyword: query, limit: 10)) ?? []
        let pluginTracks: [MusicTrack] = await withTaskGroup(of: (Int, [MusicTrack]).self) { group in
            for (idx, plugin) in activePlugins.enumerated() {
                group.addTask {
                    let res = await runtime.search(keyword: query, plugin: plugin)
                    return (idx, Array(res.prefix(8)))
                }
            }
            var collected: [(Int, [MusicTrack])] = []
            for await pair in group {
                collected.append(pair)
            }
            return collected.sorted { $0.0 < $1.0 }.flatMap(\.1)
        }

        var rawCandidates = pluginTracks
        rawCandidates.append(contentsOf: await ncmTask)
        return Self.filterAndRankCandidates(for: track, in: rawCandidates)
    }

    // MARK: - Strict Original-Track Auditor & Matcher (Anti-Piano / Anti-Cover / Anti-Remix)

    /// Keywords indicating instrumental arrangements, piano versions, covers, remixes, karaoke, tutorials, or medleys.
    nonisolated private static let derivativeRejectKeywords: [String] = [
        "钢琴", "piano", "纯音乐", "轻音乐", "八音盒", "music box",
        "吉他", "guitar", "指弹", "古筝", "笛子", "二胡", "小提琴", "violin",
        "大提琴", "cello", "萨克斯", "sax", "尤克里里", "ukulele", "口琴", "唢呐",
        "独奏", "协奏", "伴奏", "消音", "和声伴奏", "instrumental", "karaoke",
        "ktv", "卡拉ok", "off vocal", "bgm", "铃声", "ringtone",
        "翻唱", "cover", "(原唱", "（原唱", "原唱:", "原唱：", "女声版", "男声版", "男生版", "女生版", "童声", "烟嗓",
        "阿卡贝拉", "acapella", "a cappella", "戏腔", "古风版", "翻填", "填词", "翻调", "vocaloid", "utau",
        "dj版", "dj舞曲", "dj慢摇", "慢摇", "dj ", " dj", "remix", "电音", "变速", "加快",
        "降调", "升调", "sped up", "slowed", "nightcore", "8d", "3d环绕",
        "串烧", "合集", "精选", "联唱", "教程", "教学", "简谱", "琴谱", "弹唱",
        "reaction", "模仿", "ai翻唱", "ai版", "鬼畜", "二创", "试听", "片段"
    ]

    nonisolated private static let liveKeywords: [String] = [
        "live", "现场", "演唱会", "unplugged", "acoustic"
    ]

    nonisolated private static let artistAliasMap: [String: String] = [
        "jaychou": "周杰伦",
        "easonchan": "陈奕迅",
        "jjlin": "林俊杰",
        "gem": "邓紫棋",
        "gem邓紫棋": "邓紫棋",
        "fayewong": "王菲",
        "mayday": "五月天",
        "leehomwang": "王力宏",
        "davidtao": "陶喆",
        "jolin": "蔡依林",
        "jolintsai": "蔡依林",
        "stephaniesun": "孙燕姿",
        "hebetien": "田馥甄",
        "wubai": "伍佰",
        "jackycheung": "张学友",
        "andylau": "刘德华",
        "lesliecheung": "张国荣",
        "beyond": "beyond",
        "ericchou": "周兴哲",
        "ronghaoli": "李荣浩",
        "jokerxue": "薛之谦",
        "huachenyu": "华晨宇",
        "maobuyi": "毛不易",
        "xusong": "许嵩",
        "silencewang": "汪苏泷",
        "zhoushen": "周深",
        "charliezhou": "周深",
        "yogalin": "林宥嘉",
        "khalilfong": "方大同",
        "fishleong": "梁静茹",
        "tanyachua": "蔡健雅",
        "karenmok": "莫文蔚",
        "joeyyung": "容祖儿",
        "miriamyeung": "杨千嬅",
        "leoku": "古巨基",
        "hackenlee": "李克勤",
        "alantam": "谭咏麟",
        "jacksonwang": "王嘉尔",
        "accusefive": "告五人",
        "kenshiyonezu": "米津玄师",
        "mijin": "米津玄师"
    ]

    nonisolated private static func canonicalArtist(_ raw: String) -> String {
        let token = MusicTrack.normalizeToken(raw)
        if let mapped = artistAliasMap[token] {
            return mapped
        }
        return token
    }

    nonisolated public static func isUnwantedDerivative(candidate: MusicTrack, for target: MusicTrack) -> Bool {
        let targetRaw = MusicTrack.toSimplifiedChinese("\(target.title) \(target.artistDisplay) \(target.album)").lowercased()
        let candRaw = MusicTrack.toSimplifiedChinese("\(candidate.title) \(candidate.artistDisplay) \(candidate.album)").lowercased()

        for kw in derivativeRejectKeywords {
            if candRaw.contains(kw) && !targetRaw.contains(kw) {
                return true
            }
        }

        // Catch standalone "DJ" token like "晴天-DJ" or "(DJ)" when target isn't DJ
        if !targetRaw.contains("dj") {
            if candRaw.range(of: "(^|[^a-z])dj($|[^a-z])", options: .regularExpression) != nil {
                return true
            }
        }

        // Reject obviously clipped previews or massive compilations when duration is known
        if candidate.duration > 0 {
            if candidate.duration > 660 && (target.duration == 0 || target.duration <= 600) {
                return true
            }
            if target.duration >= 120 {
                if candidate.duration < 55 || candidate.duration > target.duration * 2.2 {
                    return true
                }
            }
        }
        return false
    }

    nonisolated public static func matchScore(for target: MusicTrack, candidate: MusicTrack) -> Int {
        if isUnwantedDerivative(candidate: candidate, for: target) {
            return Int.min
        }

        let targetTitle = MusicTrack.normalizeToken(target.title)
        let targetArtists = target.artists.map(canonicalArtist).filter { !$0.isEmpty }
        guard !targetTitle.isEmpty else { return Int.min }

        let isBilibili = candidate.pluginID == BuiltinMusicSourceKind.bilibiliAudio.pluginID
        let cTitle = MusicTrack.normalizeToken(candidate.title)
        let cFullSimplified = MusicTrack.toSimplifiedChinese(candidate.title).lowercased()
        let cArtists = candidate.artists.map(canonicalArtist).filter { !$0.isEmpty }

        var score = 0

        if isBilibili {
            // Bilibili video titles contain both song title and artist name; `artists` is the uploader.
            let compactBiliTitle = MusicTrack.toSimplifiedChinese(candidate.title)
                .lowercased()
                .unicodeScalars
                .filter { CharacterSet.alphanumerics.contains($0) || $0.value > 0x2E80 }
            let biliSearchable = String(String.UnicodeScalarView(compactBiliTitle))

            guard biliSearchable.contains(targetTitle) else { return Int.min }
            score += 45

            if !targetArtists.isEmpty {
                let artistHit = targetArtists.contains { ta in
                    biliSearchable.contains(ta) || cArtists.contains(where: { $0.contains(ta) || ta.contains($0) })
                }
                if artistHit {
                    score += 35
                } else if targetTitle.count >= 6 {
                    // Long distinctive titles (e.g. Western/Japanese tracks where Bilibili uploaders omit artist name)
                    // remain eligible with a lower base score so artist-matched studio uploads always rank first.
                    score += 6
                } else {
                    return Int.min
                }
            }

            if cFullSimplified.contains("无损") || cFullSimplified.contains("hi-res") || cFullSimplified.contains("flac") || cFullSimplified.contains("官方") || cFullSimplified.contains("原版") || cFullSimplified.contains("纯享") || cFullSimplified.contains("cd") {
                score += 12
            }
            // Prefer studio audio over MVs because MVs often have non-musical video intros that shift lyric sync
            if cFullSimplified.contains("mv") && !MusicTrack.toSimplifiedChinese(target.title).lowercased().contains("mv") {
                score -= 8
            }
        } else {
            // Standard music platform matching (NetEase, JOOX, Apple, MusicFree plugins)
            if cTitle == targetTitle {
                score += 60
            } else if !cTitle.isEmpty && (cTitle.contains(targetTitle) || targetTitle.contains(cTitle)) {
                score += 32
            } else {
                return Int.min
            }

            if !targetArtists.isEmpty {
                let exactArtist = targetArtists.contains { ta in cArtists.contains(ta) }
                let partialArtist = targetArtists.contains { ta in
                    cArtists.contains(where: { ca in ca.contains(ta) || ta.contains(ca) })
                }
                if exactArtist {
                    score += 45
                } else if partialArtist {
                    score += 28
                } else {
                    // Reject wrong-artist tracks (e.g. NetEase fake covers under unrelated artist names)
                    return Int.min
                }
            }
        }

        // Demote Live recordings unless the target itself is Live
        let targetRawLower = MusicTrack.toSimplifiedChinese(target.title).lowercased()
        let candRawLower = MusicTrack.toSimplifiedChinese("\(candidate.title) \(candidate.album)").lowercased()
        let targetIsLive = liveKeywords.contains { targetRawLower.contains($0) }
        let candIsLive = liveKeywords.contains { candRawLower.contains($0) }
        if candIsLive && !targetIsLive {
            score -= 22
        }

        // Duration agreement bonus & strict original-duration audit
        if target.duration > 0 && candidate.duration > 0 {
            let diff = abs(target.duration - candidate.duration)
            if diff <= 5 { score += 15 }
            else if diff <= 15 { score += 6 }
            else if diff > max(45, target.duration * 0.35) { return Int.min }
            else if diff > 30 { score -= 14 }
        }

        // Album agreement bonus
        let tAlbum = MusicTrack.normalizeToken(target.album)
        let cAlbum = MusicTrack.normalizeToken(candidate.album)
        if !tAlbum.isEmpty && !cAlbum.isEmpty && (tAlbum == cAlbum || cAlbum.contains(tAlbum) || tAlbum.contains(cAlbum)) {
            score += 10
        }

        return score
    }

    /// Structured audit gate guaranteeing matched candidates are genuine original versions before playback.
    nonisolated public static func auditCandidate(_ candidate: MusicTrack, for target: MusicTrack) -> MusicMatchAuditResult {
        if isUnwantedDerivative(candidate: candidate, for: target) {
            return MusicMatchAuditResult(isApproved: false, score: 0, isOriginalStudio: false, reason: "非原版（翻唱/伴奏/Remix/片段）")
        }
        let score = matchScore(for: target, candidate: candidate)
        if score < 45 {
            return MusicMatchAuditResult(isApproved: false, score: max(0, score), isOriginalStudio: false, reason: "歌名、歌手或时长与原版不一致")
        }
        let candLower = MusicTrack.toSimplifiedChinese("\(candidate.title) \(candidate.album)").lowercased()
        let isLive = liveKeywords.contains { candLower.contains($0) }
        return MusicMatchAuditResult(
            isApproved: true,
            score: score,
            isOriginalStudio: !isLive,
            reason: isLive ? "原唱现场版" : "原版录音室匹配通过"
        )
    }

    nonisolated public static func pickBestMatch(for target: MusicTrack, in candidates: [MusicTrack]) -> MusicTrack? {
        guard !candidates.isEmpty else { return nil }
        var bestTrack: MusicTrack?
        var bestScore = Int.min
        for candidate in candidates {
            let audit = auditCandidate(candidate, for: target)
            if audit.isApproved && audit.score > bestScore {
                bestScore = audit.score
                bestTrack = candidate
            }
        }
        return bestTrack
    }

    nonisolated public static func filterAndRankCandidates(for target: MusicTrack, in candidates: [MusicTrack]) -> [MusicTrack] {
        var scored: [(MusicTrack, Int)] = []
        var seen: Set<String> = []
        for candidate in candidates {
            let dedupeKey = "\(candidate.sourceKind.rawValue)|\(candidate.pluginID ?? "")|\(candidate.sourceID)"
            guard !seen.contains(dedupeKey) else { continue }
            seen.insert(dedupeKey)

            let s = matchScore(for: target, candidate: candidate)
            if s >= 40 {
                scored.append((candidate, s))
            }
        }
        scored.sort { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
            // Prefer lossless primary sources (JOOX FLAC / NetEase) over fallbacks (Kuwo) when match scores tie
            func sourceTier(_ t: MusicTrack) -> Int {
                if t.pluginID == BuiltinMusicSourceKind.gdJoox.pluginID { return 4 }
                if t.sourceKind == .netease { return 3 }
                if t.pluginID == BuiltinMusicSourceKind.miguDirect.pluginID { return 2 }
                if t.sourceKind == .plugin && t.pluginID != BuiltinMusicSourceKind.bilibiliAudio.pluginID { return 1 }
                return 0
            }
            return sourceTier(lhs.0) > sourceTier(rhs.0)
        }
        return scored.map(\.0)
    }
}

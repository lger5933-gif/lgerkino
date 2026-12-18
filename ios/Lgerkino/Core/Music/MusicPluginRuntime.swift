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
    private var cachedBiliCookie: String?
    private var cachedBiliWbiKeys: (imgKey: String, subKey: String, fetchedAt: Date)?

    private static let gdStudioEndpoint = "https://music-api.gdstudio.xyz/api.php"
    private static let mobileUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
    private static let desktopUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_5) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15"

    private func isCoolingDown(_ sourceKey: String) -> Bool {
        if let until = sourceCooldownUntil[sourceKey], until > Date() {
            return true
        }
        return false
    }

    private func markCooldown(_ sourceKey: String, seconds: TimeInterval = 45) {
        sourceCooldownUntil[sourceKey] = Date().addingTimeInterval(seconds)
    }

    public func invalidateCachedURL(for track: MusicTrack, pluginID: String) {
        let prefix = "\(pluginID)|\(track.sourceID)|"
        urlCache = urlCache.filter { !$0.key.hasPrefix(prefix) }
    }

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 12
            config.timeoutIntervalForResource = 20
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
        return MusicPluginRecord(
            name: detectedName,
            sourceURL: sourceURL,
            scriptBody: scriptBody,
            isEnabled: true,
            isLXFormat: isLX
        )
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
            tracks = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let found = Self.runMusicFreeSearch(keyword: trimmed, plugin: plugin)
                    continuation.resume(returning: found)
                }
            }
        } else {
            tracks = []
        }

        if !tracks.isEmpty {
            searchCache[cacheKey] = (Date().addingTimeInterval(300), tracks)
            if searchCache.count > 80 {
                searchCache.removeAll(keepingCapacity: true)
            }
        }
        return tracks
    }

    public func resolveMediaURL(track: MusicTrack, quality: MusicAudioQuality, plugin: MusicPluginRecord) async -> MusicStreamResolution? {
        guard plugin.isEnabled else { return nil }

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
            resolved = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let res = Self.runLXMediaSource(track: track, quality: quality, plugin: plugin)
                    continuation.resume(returning: res)
                }
            }
        } else {
            resolved = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let res = Self.runMusicFreeMediaSource(track: track, quality: quality, plugin: plugin)
                    continuation.resume(returning: res)
                }
            }
        }

        if let resolved {
            urlCache[cacheKey] = (Date().addingTimeInterval(480), resolved)
            if urlCache.count > 80 {
                urlCache.removeAll(keepingCapacity: true)
            }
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
        guard let url = comps?.url else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 7)
        req.setValue(Self.mobileUserAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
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

    // MARK: - Built-in Source 1 & 2: GD Studio Multi-Backend (JOOX / Kuwo / Kugou / Migu / NetEase)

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
        // Query JOOX + Kuwo concurrently for fast Jay Chou / Mandopop studio hits; fall back to Kugou + Migu if empty.
        let primaryBackends = ["joox", "kuwo"].filter { !isCoolingDown("gd_\($0)") }
        var combined: [MusicTrack] = []
        if !primaryBackends.isEmpty {
            combined = await withTaskGroup(of: (Int, [MusicTrack]).self) { group in
                for (idx, src) in primaryBackends.enumerated() {
                    group.addTask {
                        let list = await self.searchGDStudio(keyword: keyword, source: src, plugin: plugin, count: 10)
                        return (idx, list)
                    }
                }
                var buckets: [(Int, [MusicTrack])] = []
                for await pair in group { buckets.append(pair) }
                return buckets.sorted { $0.0 < $1.0 }.flatMap(\.1)
            }
        }

        if combined.isEmpty {
            let secondaryBackends = ["kugou", "migu"].filter { !isCoolingDown("gd_\($0)") }
            for src in secondaryBackends {
                let list = await searchGDStudio(keyword: keyword, source: src, plugin: plugin, count: 10)
                if !list.isEmpty {
                    combined.append(contentsOf: list)
                    break
                }
            }
        }
        return combined
    }

    private func searchGDStudio(keyword: String, source: String, plugin: MusicPluginRecord, count: Int) async -> [MusicTrack] {
        guard !isCoolingDown("gd_\(source)") else { return [] }
        var comps = URLComponents(string: Self.gdStudioEndpoint)
        comps?.queryItems = [
            URLQueryItem(name: "types", value: "search"),
            URLQueryItem(name: "source", value: source),
            URLQueryItem(name: "name", value: keyword),
            URLQueryItem(name: "count", value: "\(count)"),
            URLQueryItem(name: "pages", value: "1")
        ]
        guard let url = comps?.url else { return [] }
        var req = URLRequest(url: url, timeoutInterval: 5.5)
        req.setValue(Self.mobileUserAgent, forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await session.data(for: req) else {
            return []
        }
        if let code = (resp as? HTTPURLResponse)?.statusCode {
            if code == 429 || code >= 500 {
                markCooldown("gd_\(source)", seconds: code == 429 ? 45 : 30)
                return []
            }
            guard code == 200 else { return [] }
        }
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }

        let extraTag = "{\"gd_source\":\"\(source)\"}"
        let sourceTagLabel: String
        switch source {
        case "kuwo": sourceTagLabel = "酷我"
        case "kugou": sourceTagLabel = "酷狗"
        case "migu": sourceTagLabel = "咪咕"
        case "netease": sourceTagLabel = "网易云解锁"
        default: sourceTagLabel = "JOOX"
        }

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
            if picID.hasPrefix("http://") {
                artwork = "https://" + picID.dropFirst("http://".count)
            } else if picID.hasPrefix("https://") {
                artwork = picID
            } else if source == "joox" && !picID.isEmpty {
                artwork = "https://image.joox.com/JOOXcover/0/\(picID)/500"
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
        guard !isCoolingDown("gd_\(source)") else { return nil }
        let bitrateLadder: [Int]
        switch quality {
        case .hires, .lossless:
            bitrateLadder = [999, 320, 192, 128]
        case .exhigh:
            bitrateLadder = [320, 192, 128]
        case .higher:
            bitrateLadder = [192, 128]
        case .standard:
            bitrateLadder = [128]
        }

        for br in bitrateLadder {
            var comps = URLComponents(string: Self.gdStudioEndpoint)
            comps?.queryItems = [
                URLQueryItem(name: "types", value: "url"),
                URLQueryItem(name: "source", value: source),
                URLQueryItem(name: "id", value: songID),
                URLQueryItem(name: "br", value: "\(br)")
            ]
            guard let reqURL = comps?.url else { continue }
            var req = URLRequest(url: reqURL, timeoutInterval: 5.5)
            req.setValue(Self.mobileUserAgent, forHTTPHeaderField: "User-Agent")

            guard let (data, resp) = try? await session.data(for: req) else {
                continue
            }
            if let code = (resp as? HTTPURLResponse)?.statusCode {
                if code == 429 || code >= 500 {
                    markCooldown("gd_\(source)", seconds: code == 429 ? 45 : 30)
                    return nil
                }
                guard code == 200 else { continue }
            }
            guard let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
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
            // Reject tiny stub/trial audio files (< 250 KB) when size is reported
            if sizeBytes > 0 && sizeBytes < 250_000 {
                continue
            }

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

            var headers: [String: String] = ["User-Agent": Self.mobileUserAgent]
            if source == "netease" {
                headers["Referer"] = "https://music.163.com/"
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

    // MARK: - Built-in Source 2b: Direct Migu Music (Official Licensed Jay Chou & Mandopop Catalog)

    private func searchMiguDirect(keyword: String, plugin: MusicPluginRecord) async -> [MusicTrack] {
        guard !isCoolingDown("migu_direct") else { return [] }
        // Endpoint 1: Migu Mobile 3.0 search_all (returns copyrightId + direct rateFormats/androidUrl)
        var comps = URLComponents(string: "https://pd.musicapp.migu.cn/MIGUM3.0/v1.0/content/search_all.do")
        comps?.queryItems = [
            URLQueryItem(name: "text", value: keyword),
            URLQueryItem(name: "pageNo", value: "1"),
            URLQueryItem(name: "pageSize", value: "12"),
            URLQueryItem(name: "searchSwitch", value: "{\"song\":1}")
        ]
        if let url = comps?.url {
            var req = URLRequest(url: url, timeoutInterval: 5.5)
            req.setValue(Self.mobileUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("https://m.music.migu.cn/", forHTTPHeaderField: "Referer")
            if let (data, resp) = try? await session.data(for: req),
               (resp as? HTTPURLResponse)?.statusCode == 200,
               let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let songResult = root["songResultData"] as? [String: Any],
               let items = songResult["result"] as? [[String: Any]], !items.isEmpty {
                let parsed = items.compactMap { item -> MusicTrack? in
                    let cid = Self.stringValue(item["copyrightId"]) ?? Self.stringValue(item["id"]) ?? ""
                    guard !cid.isEmpty,
                          let title = item["name"] as? String, !title.isEmpty else { return nil }
                    let singers = (item["singers"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
                    let albums = (item["albums"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
                    let imgItems = (item["imgItems"] as? [[String: Any]]) ?? []
                    let rawArt = (imgItems.first?["img"] as? String) ?? ""
                    let art = rawArt.hasPrefix("http://") ? "https://" + rawArt.dropFirst("http://".count) : (rawArt.isEmpty ? nil : rawArt)

                    // Extract direct playable stream URL from newRateFormats / rateFormats
                    let bestStream = Self.extractMiguBestStreamURL(from: item)
                    var extraDict: [String: Any] = ["copyrightId": cid]
                    if let contentID = Self.stringValue(item["contentId"]) {
                        extraDict["contentId"] = contentID
                    }
                    if let bestStream {
                        extraDict["directURL"] = bestStream.url
                        extraDict["qualityBadge"] = bestStream.badge
                    }
                    let extraJSON = (try? JSONSerialization.data(withJSONObject: extraDict))
                        .flatMap { String(data: $0, encoding: .utf8) }

                    return MusicTrack(
                        sourceKind: .plugin,
                        sourceID: cid,
                        pluginID: plugin.id,
                        pluginName: "咪咕直连",
                        pluginExtraJSON: extraJSON,
                        title: title,
                        artists: singers,
                        album: albums.first ?? "",
                        artworkURL: art,
                        streamURL: bestStream?.url,
                        qualityTag: bestStream?.badge ?? "HQ"
                    )
                }
                if !parsed.isEmpty { return parsed }
            }
        }

        // Endpoint 2: Migu H5 fallback search (`scr_search_tag`)
        var h5Comps = URLComponents(string: "https://m.music.migu.cn/migu/remoting/scr_search_tag")
        h5Comps?.queryItems = [
            URLQueryItem(name: "rows", value: "10"),
            URLQueryItem(name: "type", value: "2"),
            URLQueryItem(name: "keyword", value: keyword),
            URLQueryItem(name: "pgc", value: "1")
        ]
        guard let h5URL = h5Comps?.url else { return [] }
        var h5Req = URLRequest(url: h5URL, timeoutInterval: 5.5)
        h5Req.setValue(Self.mobileUserAgent, forHTTPHeaderField: "User-Agent")
        h5Req.setValue("https://m.music.migu.cn/", forHTTPHeaderField: "Referer")
        guard let (data, resp) = try? await session.data(for: h5Req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let musics = root["musics"] as? [[String: Any]] else {
            return []
        }

        return musics.compactMap { item -> MusicTrack? in
            let cid = Self.stringValue(item["copyrightId"]) ?? Self.stringValue(item["id"]) ?? ""
            guard !cid.isEmpty,
                  let title = item["songName"] as? String, !title.isEmpty else { return nil }
            let singer = (item["singerName"] as? String) ?? ""
            let album = (item["albumName"] as? String) ?? ""
            let cover = (item["cover"] as? String).map { $0.hasPrefix("http://") ? "https://" + $0.dropFirst("http://".count) : $0 }
            let mp3 = (item["mp3"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalizedMP3 = mp3.flatMap { Self.normalizeMiguAudioURL($0) }
            return MusicTrack(
                sourceKind: .plugin,
                sourceID: cid,
                pluginID: plugin.id,
                pluginName: "咪咕直连",
                title: title,
                artists: singer.isEmpty ? [] : [singer],
                album: album,
                artworkURL: cover,
                streamURL: normalizedMP3,
                qualityTag: "HQ"
            )
        }
    }

    private func resolveMiguDirectStream(
        track: MusicTrack,
        quality: MusicAudioQuality,
        sourceLabel: String
    ) async -> MusicStreamResolution? {
        // 1. Direct stream URL already extracted during search
        if let direct = track.streamURL, !direct.isEmpty, let url = URL(string: direct) {
            return MusicStreamResolution(
                url: url,
                headers: [
                    "Referer": "https://m.music.migu.cn/",
                    "User-Agent": Self.mobileUserAgent
                ],
                qualityLabel: track.qualityTag ?? "HQ",
                sourceLabel: "咪咕直连",
                isTrial: false,
                matchedTrack: track
            )
        }

        // 2. Query Migu resourceinfo endpoint by copyrightId
        var comps = URLComponents(string: "https://c.musicapp.migu.cn/MIGUM2.0/v1.0/content/resourceinfo.do")
        comps?.queryItems = [
            URLQueryItem(name: "copyrightId", value: track.sourceID),
            URLQueryItem(name: "resourceType", value: "2")
        ]
        guard let reqURL = comps?.url else { return nil }
        var req = URLRequest(url: reqURL, timeoutInterval: 5.5)
        req.setValue(Self.mobileUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("https://m.music.migu.cn/", forHTTPHeaderField: "Referer")

        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let resources = root["resource"] as? [[String: Any]],
              let first = resources.first,
              let best = Self.extractMiguBestStreamURL(from: first),
              let finalURL = URL(string: best.url) else {
            return nil
        }

        return MusicStreamResolution(
            url: finalURL,
            headers: [
                "Referer": "https://m.music.migu.cn/",
                "User-Agent": Self.mobileUserAgent
            ],
            qualityLabel: best.badge,
            sourceLabel: "咪咕直连",
            isTrial: false,
            matchedTrack: track
        )
    }

    private static func extractMiguBestStreamURL(from item: [String: Any]) -> (url: String, badge: String)? {
        let lists = [
            item["newRateFormats"] as? [[String: Any]],
            item["rateFormats"] as? [[String: Any]]
        ].compactMap { $0 }

        // Prefer HQ MP3 (320k) / SQ FLAC / PQ MP3 (128k) with valid playable CDN paths
        let preferredTypes: [(String, String)] = [
            ("SQ", "FLAC"),
            ("HQ", "320K"),
            ("PQ", "128K")
        ]

        for formats in lists {
            for (fmtType, badge) in preferredTypes {
                if let hit = formats.first(where: { ($0["formatType"] as? String)?.uppercased() == fmtType }) {
                    let raw = (hit["androidUrl"] as? String) ?? (hit["url"] as? String) ?? ""
                    if let normalized = normalizeMiguAudioURL(raw) {
                        return (normalized, badge)
                    }
                }
            }
            for hit in formats {
                let raw = (hit["androidUrl"] as? String) ?? (hit["url"] as? String) ?? ""
                if let normalized = normalizeMiguAudioURL(raw) {
                    return (normalized, "HQ")
                }
            }
        }
        return nil
    }

    private static func normalizeMiguAudioURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("https://") {
            return trimmed
        }
        if trimmed.hasPrefix("http://") {
            return "https://" + trimmed.dropFirst("http://".count)
        }
        if trimmed.hasPrefix("ftp://") {
            // Convert `ftp://218.200.160.122:21/public/...` -> `https://freetyst.nf.migu.cn/public/...`
            if let publicRange = trimmed.range(of: "/public/") {
                let path = String(trimmed[publicRange.lowerBound...])
                return "https://freetyst.nf.migu.cn\(path)"
            }
        }
        return nil
    }

    // MARK: - Built-in Source 3: Bilibili Direct Audio (WBI Signed + Anti-412 + High-Bitrate Fallback)

    private func ensureBilibiliCookie() async -> String {
        if let cachedBiliCookie { return cachedBiliCookie }
        if let url = URL(string: "https://api.bilibili.com/x/frontend/finger/spi") {
            var req = URLRequest(url: url, timeoutInterval: 5)
            req.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
            if let (data, _) = try? await session.data(for: req),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let d = json["data"] as? [String: Any],
               let b3 = d["b_3"] as? String, !b3.isEmpty {
                let b4 = (d["b_4"] as? String) ?? ""
                let cookie = b4.isEmpty ? "buvid3=\(b3);" : "buvid3=\(b3); buvid4=\(b4);"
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
        var req = URLRequest(url: url, timeoutInterval: 5)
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
        let primary = await executeBilibiliVideoSearch(keyword: keyword, plugin: plugin)
        if !primary.isEmpty { return primary }
        // Secondary lossless-tag search catches clean studio audio uploads when bare title hits risk/noise
        return await executeBilibiliVideoSearch(keyword: "\(keyword) 无损", plugin: plugin)
    }

    private func executeBilibiliVideoSearch(keyword: String, plugin: MusicPluginRecord) async -> [MusicTrack] {
        let cookie = await ensureBilibiliCookie()
        let params: [String: String] = [
            "search_type": "video",
            "keyword": keyword,
            "page": "1",
            "page_size": "14"
        ]

        var candidateURLs: [URL] = []
        if let keys = await ensureBilibiliWbiKeys() {
            let signed = BiliWbiSigner.sign(params: params, imgKey: keys.imgKey, subKey: keys.subKey)
            if let wbiURL = URL(string: "https://api.bilibili.com/x/web-interface/wbi/search/type?\(signed.queryString)") {
                candidateURLs.append(wbiURL)
            }
        }
        var legacyComps = URLComponents(string: "https://api.bilibili.com/x/web-interface/search/type")
        legacyComps?.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        if let legacyURL = legacyComps?.url {
            candidateURLs.append(legacyURL)
        }

        for url in candidateURLs {
            var req = URLRequest(url: url, timeoutInterval: 6.5)
            req.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
            req.setValue(cookie, forHTTPHeaderField: "Cookie")

            guard let (data, resp) = try? await session.data(for: req),
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let dataObj = json["data"] as? [String: Any],
                  let items = dataObj["result"] as? [[String: Any]], !items.isEmpty else {
                continue
            }

            let tracks = items.compactMap { item -> MusicTrack? in
                guard let bvid = item["bvid"] as? String, !bvid.isEmpty,
                      let rawTitle = item["title"] as? String else { return nil }

                let cleanTitle = Self.stripHTMLTagsAndEntities(rawTitle)
                guard !cleanTitle.isEmpty else { return nil }

                let durationSec = Self.parseColonDuration(item["duration"] as? String ?? "")
                // Filter out tiny clips (< 45s) and long medleys/compilations (> 11 min)
                if durationSec > 0 && (durationSec < 45 || durationSec > 660) {
                    return nil
                }

                let author = (item["author"] as? String) ?? ""
                var pic = (item["pic"] as? String) ?? ""
                if pic.hasPrefix("//") {
                    pic = "https:" + pic
                } else if pic.hasPrefix("http://") {
                    pic = "https://" + pic.dropFirst("http://".count)
                }

                return MusicTrack(
                    sourceKind: .plugin,
                    sourceID: bvid,
                    pluginID: plugin.id,
                    pluginName: plugin.name,
                    title: cleanTitle,
                    artists: author.isEmpty ? [] : [author],
                    album: "哔哩哔哩",
                    duration: durationSec,
                    artworkURL: pic.isEmpty ? nil : pic,
                    qualityTag: "原声"
                )
            }
            if !tracks.isEmpty { return tracks }
        }
        return []
    }

    private func resolveBilibiliAudioStream(bvid: String, sourceLabel: String, matchedTrack: MusicTrack?) async -> MusicStreamResolution? {
        guard !bvid.isEmpty,
              let viewURL = URL(string: "https://api.bilibili.com/x/web-interface/view?bvid=\(bvid)") else {
            return nil
        }
        let cookie = await ensureBilibiliCookie()
        var viewReq = URLRequest(url: viewURL, timeoutInterval: 6.5)
        viewReq.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        viewReq.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        viewReq.setValue(cookie, forHTTPHeaderField: "Cookie")

        guard let (viewData, _) = try? await session.data(for: viewReq),
              let viewJSON = try? JSONSerialization.jsonObject(with: viewData) as? [String: Any],
              let vData = viewJSON["data"] as? [String: Any],
              let cid = (vData["cid"] as? NSNumber)?.int64Value, cid > 0 else {
            return nil
        }

        // Progressive HTML5 MP4 stream (100% AVPlayer-native seeking, crossfade & background playback)
        let playQueries = [
            "https://api.bilibili.com/x/player/playurl?bvid=\(bvid)&cid=\(cid)&qn=64&fnval=1&platform=html5&high_quality=1",
            "https://api.bilibili.com/x/player/playurl?bvid=\(bvid)&cid=\(cid)&qn=16&fnval=1&platform=html5&high_quality=1"
        ]
        for queryStr in playQueries {
            guard let playURL = URL(string: queryStr) else { continue }
            var playReq = URLRequest(url: playURL, timeoutInterval: 6.5)
            playReq.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
            playReq.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
            playReq.setValue(cookie, forHTTPHeaderField: "Cookie")

            if let (playData, _) = try? await session.data(for: playReq),
               let playJSON = try? JSONSerialization.jsonObject(with: playData) as? [String: Any],
               let pData = playJSON["data"] as? [String: Any],
               let durl = pData["durl"] as? [[String: Any]],
               let rawStream = durl.first?["url"] as? String,
               let streamURL = URL(string: rawStream) {
                return MusicStreamResolution(
                    url: streamURL,
                    headers: [
                        "Referer": "https://www.bilibili.com/",
                        "User-Agent": Self.desktopUserAgent
                    ],
                    qualityLabel: "原声",
                    sourceLabel: sourceLabel,
                    isTrial: false,
                    matchedTrack: matchedTrack
                )
            }
        }
        return nil
    }

    // MARK: - JavaScriptCore Sandbox (MusicFree & LX Music Protocol)

    private static func buildSandboxContext() -> JSContext? {
        guard let ctx = JSContext() else { return nil }
        ctx.evaluateScript("var module = { exports: {} }; var exports = module.exports; var global = this; var globalThis = this; var window = this;")

        // Synchronous HTTP bridge for MusicFree `axios` / `fetch` and LX `lx.request`
        let httpSync: @convention(block) (String, String, [String: Any]?, String?) -> [String: Any] = { method, urlString, headers, body in
            guard let url = URL(string: urlString) else {
                return ["status": 0, "data": "", "headers": [:]]
            }
            var req = URLRequest(url: url, timeoutInterval: 10)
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
            let sema = DispatchSemaphore(value: 0)
            var resultDict: [String: Any] = ["status": 0, "data": "", "headers": [:]]
            URLSession.shared.dataTask(with: req) { data, resp, _ in
                let httpResp = resp as? HTTPURLResponse
                let code = httpResp?.statusCode ?? 0
                let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                var respHeaders: [String: String] = [:]
                httpResp?.allHeaderFields.forEach { k, v in
                    respHeaders["\(k)".lowercased()] = "\(v)"
                }
                resultDict = ["status": code, "data": text, "headers": respHeaders]
                sema.signal()
            }.resume()
            _ = sema.wait(timeout: .now() + 10)
            return resultDict
        }
        ctx.setObject(httpSync, forKeyedSubscript: "__lgerHttpSync" as NSString)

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
            var resp = __lgerHttpSync(method, url, headers, body);
            var parsed = cfg.responseType === 'text' ? resp.data : __parseMaybeJSON(resp.data);
            return Promise.resolve({ status: resp.status, data: parsed, headers: resp.headers || {} });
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
            var resp = __lgerHttpSync(opts.method || 'GET', String(url || ''), opts.headers || {}, opts.body ? String(opts.body) : '');
            return Promise.resolve({
                ok: resp.status >= 200 && resp.status < 300,
                status: resp.status,
                headers: resp.headers || {},
                text: function() { return Promise.resolve(String(resp.data || '')); },
                json: function() { return Promise.resolve(__parseMaybeJSON(resp.data)); }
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
                var resp = __lgerHttpSync(options.method || 'GET', String(url || ''), options.headers || {}, body);
                var parsed = __parseMaybeJSON(resp.data);
                if (typeof callback === 'function') {
                    callback(null, { statusCode: resp.status, headers: resp.headers || {}, body: parsed }, parsed);
                }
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

    private static func runMusicFreeSearch(keyword: String, plugin: MusicPluginRecord) -> [MusicTrack] {
        guard let ctx = buildSandboxContext() else { return [] }
        ctx.evaluateScript(plugin.scriptBody)

        var resolvedJSON: String?
        let resolveBlock: @convention(block) (String) -> Void = { json in
            resolvedJSON = json
        }
        ctx.setObject(resolveBlock, forKeyedSubscript: "__lgerResolve" as NSString)

        let escaped = keyword
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")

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
        // Second evaluation guarantees JavaScriptCore has drained all microtasks & queued callbacks.
        if resolvedJSON == nil {
            ctx.evaluateScript("__flushTimers();")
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
            let art = item["artwork"] as? String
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

    private static func runMusicFreeMediaSource(track: MusicTrack, quality: MusicAudioQuality, plugin: MusicPluginRecord) -> MusicStreamResolution? {
        if let direct = track.streamURL, !direct.isEmpty, let url = URL(string: direct) {
            return MusicStreamResolution(url: url, qualityLabel: quality.shortBadge, sourceLabel: plugin.name, matchedTrack: track)
        }
        guard let ctx = buildSandboxContext() else { return nil }
        ctx.evaluateScript(plugin.scriptBody)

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
            musicFreeQualities = ["super", "high", "standard", "low"]
        case .exhigh:
            musicFreeQualities = ["high", "standard", "low"]
        case .higher:
            musicFreeQualities = ["standard", "low"]
        case .standard:
            musicFreeQualities = ["low", "standard"]
        }

        for q in musicFreeQualities {
            var resolvedJSON: String?
            let resolveBlock: @convention(block) (String) -> Void = { json in
                resolvedJSON = json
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
            if resolvedJSON == nil {
                ctx.evaluateScript("__flushTimers();")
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
                qualityLabel: q == "super" ? "FLAC" : quality.shortBadge,
                sourceLabel: plugin.name,
                isTrial: false,
                matchedTrack: track
            )
        }
        return nil
    }

    private static func runLXMediaSource(track: MusicTrack, quality: MusicAudioQuality, plugin: MusicPluginRecord) -> MusicStreamResolution? {
        guard let ctx = buildSandboxContext() else { return nil }
        ctx.evaluateScript(plugin.scriptBody)
        ctx.evaluateScript("__flushTimers();")

        let lxSource: String
        switch track.sourceKind {
        case .netease: lxSource = "wy"
        default: lxSource = "wy"
        }

        let lxQualities: [String]
        switch quality {
        case .hires, .lossless: lxQualities = ["flac", "320k", "128k"]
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
            var resolvedURL: String?
            let resolveBlock: @convention(block) (String) -> Void = { urlStr in
                resolvedURL = urlStr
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
            if resolvedURL == nil {
                ctx.evaluateScript("__flushTimers();")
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

// MARK: - Smart Multi-Source Fallback Router & Anti-Cover Matcher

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

    /// Resolves the best playable full-length URL for any track with parallel multi-source racing & automatic failover:
    /// 1. Offline downloaded / local imported / auto-cached file (instant 0ms)
    /// 2. Direct stream URL (CloudDrive / WebDAV)
    /// 3. Native NetEase stream (auto-unlocks via GD NetEase / LX plugins if VIP/grey/30s trial)
    /// 4. Direct Plugin / Built-in source track
    /// 5. Parallel priority race across Migu Direct, GD Multi-Backend (JOOX/Kuwo/Kugou), User Scripts & Bilibili WBI Audio
    /// 6. Last-resort preview fallback (30s NetEase / Apple preview)
    public func resolvePlayableStream(
        for track: MusicTrack,
        quality: MusicAudioQuality,
        excludingURLs: Set<String> = []
    ) async -> MusicStreamResolution? {
        func isAllowed(_ res: MusicStreamResolution) -> Bool {
            !excludingURLs.contains(res.url.absoluteString)
        }

        // 1. Offline downloaded or local imported file
        if excludingURLs.isEmpty, let localURL = store.localPlayableURL(for: track) {
            return MusicStreamResolution(
                url: localURL,
                qualityLabel: "离线",
                sourceLabel: track.sourceKind == .localFile ? "本机" : "已下载"
            )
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

        var trialFallback: MusicStreamResolution?

        // 3. Direct NetEase track -> try native first; unlock VIP via GD NetEase / LX if trial
        if track.sourceKind == .netease {
            if let res = try? await netease.resolveStreamURL(songID: track.sourceID, quality: quality), isAllowed(res) {
                if !res.isTrial {
                    return res
                }
                trialFallback = res
                if let gdNetease = store.plugins.first(where: { $0.isEnabled && $0.builtinKind == .gdNetease }),
                   let unlocked = await pluginRuntime.unlockNeteaseDirect(songID: track.sourceID, quality: quality, plugin: gdNetease),
                   isAllowed(unlocked) {
                    return unlocked
                }
            }
            for lxPlugin in store.plugins where lxPlugin.isEnabled && lxPlugin.isLXFormat {
                if let res = await pluginRuntime.resolveMediaURL(track: track, quality: quality, plugin: lxPlugin),
                   isAllowed(res) {
                    return res
                }
            }
        }

        // 4. Direct Plugin / Built-in source track (match by stable id OR legacy name)
        if track.sourceKind == .plugin,
           let plugin = store.plugins.first(where: { $0.isEnabled && ($0.id == track.pluginID || $0.name == track.pluginID) }) {
            if !excludingURLs.isEmpty {
                await pluginRuntime.invalidateCachedURL(for: track, pluginID: plugin.id)
            }
            if let res = await pluginRuntime.resolveMediaURL(track: track, quality: quality, plugin: plugin),
               isAllowed(res) {
                return res
            }
        }

        // 5. Smart cross-source parallel race (NetEase + Migu Direct + GD Multi-Backend + User Scripts + Bilibili WBI)
        let query = "\(track.title) \(track.artists.first ?? "")".trimmingCharacters(in: .whitespacesAndNewlines)
        let runtime = self.pluginRuntime
        let ncmClient = self.netease
        let enabledPlugins = store.plugins.filter { $0.isEnabled && !$0.isLXFormat && $0.builtinKind != .gdNetease }
        let gdNeteasePlugin = store.plugins.first(where: { $0.isEnabled && $0.builtinKind == .gdNetease })
        let shouldRaceNetease = (track.sourceKind != .netease)

        enum RaceOutcome: Sendable {
            case studio(MusicStreamResolution)
            case bilibili(MusicStreamResolution)
            case trial(MusicStreamResolution)
            case miss(isStudio: Bool)
        }

        let raceWinner: (best: MusicStreamResolution?, trial: MusicStreamResolution?) = await withTaskGroup(of: RaceOutcome.self) { group in
            var studioTasksRemaining = 0

            if shouldRaceNetease {
                studioTasksRemaining += 1
                group.addTask {
                    guard let candidates = try? await ncmClient.searchTracks(keyword: query, limit: 8),
                          let best = Self.pickBestMatch(for: track, in: candidates),
                          let res = try? await ncmClient.resolveStreamURL(songID: best.sourceID, quality: quality) else {
                        return .miss(isStudio: true)
                    }
                    if !res.isTrial && !excludingURLs.contains(res.url.absoluteString) {
                        return .studio(MusicStreamResolution(
                            url: res.url,
                            headers: res.headers,
                            qualityLabel: res.qualityLabel,
                            sourceLabel: "网易云匹配",
                            isTrial: false,
                            matchedTrack: best
                        ))
                    }
                    if res.isTrial, let gdNeteasePlugin,
                       let unlocked = await runtime.unlockNeteaseDirect(songID: best.sourceID, quality: quality, plugin: gdNeteasePlugin),
                       !excludingURLs.contains(unlocked.url.absoluteString) {
                        return .studio(MusicStreamResolution(
                            url: unlocked.url,
                            headers: unlocked.headers,
                            qualityLabel: unlocked.qualityLabel,
                            sourceLabel: unlocked.sourceLabel,
                            isTrial: false,
                            matchedTrack: best
                        ))
                    }
                    if !excludingURLs.contains(res.url.absoluteString) {
                        return .trial(MusicStreamResolution(
                            url: res.url,
                            headers: res.headers,
                            qualityLabel: "网易云试听",
                            sourceLabel: "网易云",
                            isTrial: true,
                            matchedTrack: best
                        ))
                    }
                    return .miss(isStudio: true)
                }
            }

            for plugin in enabledPlugins {
                let isBili = (plugin.builtinKind == .bilibiliAudio)
                if !isBili { studioTasksRemaining += 1 }
                group.addTask {
                    let candidates = await runtime.search(keyword: query, plugin: plugin)
                    let ranked = Self.filterAndRankCandidates(for: track, in: candidates)
                    for cand in ranked.prefix(2) {
                        if let res = await runtime.resolveMediaURL(track: cand, quality: quality, plugin: plugin),
                           !excludingURLs.contains(res.url.absoluteString) {
                            return isBili ? .bilibili(res) : .studio(res)
                        }
                    }
                    return .miss(isStudio: !isBili)
                }
            }

            var fallbackBili: MusicStreamResolution?
            var fallbackTrial: MusicStreamResolution?

            for await outcome in group {
                switch outcome {
                case .studio(let res):
                    group.cancelAll()
                    return (res, fallbackTrial)
                case .bilibili(let res):
                    if studioTasksRemaining <= 0 {
                        group.cancelAll()
                        return (res, fallbackTrial)
                    }
                    fallbackBili = res
                case .trial(let res):
                    studioTasksRemaining -= 1
                    fallbackTrial = fallbackTrial ?? res
                    if studioTasksRemaining <= 0, let bili = fallbackBili {
                        group.cancelAll()
                        return (bili, fallbackTrial)
                    }
                case .miss(let isStudio):
                    if isStudio {
                        studioTasksRemaining -= 1
                        if studioTasksRemaining <= 0, let bili = fallbackBili {
                            group.cancelAll()
                            return (bili, fallbackTrial)
                        }
                    }
                }
            }
            return (fallbackBili, fallbackTrial)
        }

        if let best = raceWinner.best {
            return best
        }
        if let t = raceWinner.trial {
            trialFallback = trialFallback ?? t
        }

        // 6. Last-resort preview fallback so playback fails gracefully only if literally every source has nothing
        if let trialFallback, isAllowed(trialFallback) {
            return trialFallback
        }
        if let preview = track.previewURL, let url = URL(string: preview), !excludingURLs.contains(url.absoluteString) {
            return MusicStreamResolution(url: url, qualityLabel: "试听", sourceLabel: "Apple 试听", isTrial: true)
        }
        if let itunesMatches = try? await appleCatalog.searchTracks(keyword: query, country: store.config.appleStorefront, limit: 5),
           let best = Self.pickBestMatch(for: track, in: itunesMatches),
           let preview = best.previewURL, let url = URL(string: preview),
           !excludingURLs.contains(url.absoluteString) {
            return MusicStreamResolution(url: url, qualityLabel: "试听", sourceLabel: "Apple 试听", isTrial: true)
        }
        return nil
    }

    /// Returns filtered, ranked candidate matches concurrently across built-in sources, NetEase, and user plugins.
    public func searchAlternateCandidates(for track: MusicTrack) async -> [MusicTrack] {
        let query = "\(track.title) \(track.artists.first ?? "")".trimmingCharacters(in: .whitespacesAndNewlines)
        let enabledPlugins = store.plugins.filter { $0.isEnabled && !$0.isLXFormat && $0.builtinKind != .gdNetease }
        let runtime = self.pluginRuntime

        async let ncmTask: [MusicTrack] = (try? await netease.searchTracks(keyword: query, limit: 10)) ?? []
        let pluginTracks: [MusicTrack] = await withTaskGroup(of: (Int, [MusicTrack]).self) { group in
            for (idx, plugin) in enabledPlugins.enumerated() {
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

    nonisolated private static func searchOptionalPlugin(
        _ plugin: MusicPluginRecord?,
        keyword: String,
        runtime: MusicPluginRuntime
    ) async -> [MusicTrack]? {
        guard let plugin else { return nil }
        return await runtime.search(keyword: keyword, plugin: plugin)
    }

    // MARK: - Strict Original-Track Matcher (Anti-Piano / Anti-Cover / Anti-Remix)

    /// Keywords indicating instrumental arrangements, piano versions, covers, remixes, karaoke, tutorials, or medleys.
    nonisolated private static let derivativeRejectKeywords: [String] = [
        "钢琴", "piano", "纯音乐", "轻音乐", "八音盒", "music box",
        "吉他", "guitar", "指弹", "古筝", "笛子", "二胡", "小提琴", "violin",
        "大提琴", "cello", "萨克斯", "sax", "尤克里里", "ukulele", "口琴",
        "独奏", "协奏", "伴奏", "消音", "和声伴奏", "instrumental", "karaoke",
        "ktv", "卡拉ok", "off vocal", "bgm", "铃声", "ringtone",
        "翻唱", "cover", "(原唱", "（原唱", "原唱:", "原唱：", "女声版", "男声版", "烟嗓",
        "dj版", "dj舞曲", "dj ", " dj", "remix", "电音", "变速", "加快",
        "降调", "升调", "sped up", "slowed", "nightcore", "8d", "3d环绕",
        "串烧", "合集", "精选", "联唱", "教程", "教学", "简谱", "琴谱", "弹唱",
        "reaction", "模仿", "ai翻唱", "ai版", "鬼畜", "二创", "试听", "片段"
    ]

    nonisolated private static let liveKeywords: [String] = [
        "live", "现场", "演唱会", "unplugged"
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
        "silencewang": "汪苏泷"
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
                guard artistHit else { return Int.min }
                score += 35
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

        // Duration agreement bonus
        if target.duration > 0 && candidate.duration > 0 {
            let diff = abs(target.duration - candidate.duration)
            if diff <= 5 { score += 15 }
            else if diff <= 15 { score += 6 }
            else if diff > 45 { score -= 12 }
        }

        // Album agreement bonus
        let tAlbum = MusicTrack.normalizeToken(target.album)
        let cAlbum = MusicTrack.normalizeToken(candidate.album)
        if !tAlbum.isEmpty && !cAlbum.isEmpty && (tAlbum == cAlbum || cAlbum.contains(tAlbum) || tAlbum.contains(cAlbum)) {
            score += 10
        }

        return score
    }

    nonisolated public static func pickBestMatch(for target: MusicTrack, in candidates: [MusicTrack]) -> MusicTrack? {
        guard !candidates.isEmpty else { return nil }
        var bestTrack: MusicTrack?
        var bestScore = Int.min
        for candidate in candidates {
            let score = matchScore(for: target, candidate: candidate)
            if score > bestScore {
                bestScore = score
                bestTrack = candidate
            }
        }
        return bestScore >= 45 ? bestTrack : nil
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
            // Prefer Migu / JOOX / Kuwo studio sources when scores tie
            func sourceTier(_ t: MusicTrack) -> Int {
                if t.pluginID == BuiltinMusicSourceKind.miguDirect.pluginID { return 3 }
                if t.pluginID == BuiltinMusicSourceKind.gdJoox.pluginID { return 2 }
                if t.sourceKind == .plugin { return 1 }
                return 0
            }
            return sourceTier(lhs.0) > sourceTier(rhs.0)
        }
        return scored.map(\.0)
    }
}

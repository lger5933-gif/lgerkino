import Foundation
import JavaScriptCore

// MARK: - Lightweight Community Script Runtime (MusicFree / LX Music Compatible Sandbox)

public actor MusicPluginRuntime {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    /// Downloads a `.js` plugin script from a user-supplied URL and detects its protocol.
    public func fetchScript(from rawURL: String) async throws -> MusicPluginRecord {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else {
            throw URLError(.badURL)
        }
        let (data, _) = try await session.data(from: url)
        guard let body = String(data: data, encoding: .utf8), !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw URLError(.cannotDecodeContentData)
        }
        return Self.makeRecord(from: body, sourceURL: trimmed)
    }

    public static func makeRecord(from scriptBody: String, sourceURL: String? = nil) -> MusicPluginRecord {
        let isLX = scriptBody.contains("@name") && (scriptBody.contains("globalThis.lx") || scriptBody.contains("lx.on("))
        let detectedName = extractPluginName(from: scriptBody, sourceURL: sourceURL)
        return MusicPluginRecord(
            name: detectedName,
            sourceURL: sourceURL,
            scriptBody: scriptBody,
            isEnabled: true,
            isLXFormat: isLX
        )
    }

    private static func extractPluginName(from body: String, sourceURL: String?) -> String {
        let patterns = [
            "@name\\s+([^\\r\\n]+)",
            "platform\\s*:\\s*['\"]([^'\"]+)['\"]",
            "name\\s*:\\s*['\"]([^'\"]+)['\"]"
        ]
        let ns = body as NSString
        let range = NSRange(location: 0, length: min(ns.length, 3000))
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: []),
               let match = regex.firstMatch(in: body, range: range),
               match.numberOfRanges >= 2 {
                let candidate = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidate.isEmpty { return candidate }
            }
        }
        if let urlStr = sourceURL, let url = URL(string: urlStr) {
            let last = url.deletingPathExtension().lastPathComponent
            if !last.isEmpty { return last }
        }
        return "自定义音源脚本"
    }

    /// Executes a synchronous/promise-bridged MusicFree-style `search` inside an isolated JSContext.
    public func search(keyword: String, plugin: MusicPluginRecord) async -> [MusicTrack] {
        guard plugin.isEnabled, !plugin.isLXFormat else { return [] }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let tracks = Self.runMusicFreeSearch(keyword: keyword, plugin: plugin)
                continuation.resume(returning: tracks)
            }
        }
    }

    /// Resolves playable audio URL from an imported MusicFree plugin script.
    public func resolveMediaURL(track: MusicTrack, quality: MusicAudioQuality, plugin: MusicPluginRecord) async -> MusicStreamResolution? {
        guard plugin.isEnabled else { return nil }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let res = Self.runMediaSource(track: track, quality: quality, plugin: plugin)
                continuation.resume(returning: res)
            }
        }
    }

    private static func buildSandboxContext() -> JSContext? {
        guard let ctx = JSContext() else { return nil }
        ctx.evaluateScript("var module = { exports: {} }; var exports = module.exports; var global = this; var globalThis = this;")

        // Synchronous HTTP bridge for MusicFree `axios` / `fetch`
        let httpSync: @convention(block) (String, String, [String: String]?, String?) -> [String: Any] = { method, urlString, headers, body in
            guard let url = URL(string: urlString) else { return ["status": 0, "data": ""] }
            var req = URLRequest(url: url, timeoutInterval: 8)
            req.httpMethod = method.isEmpty ? "GET" : method.uppercased()
            headers?.forEach { req.setValue($0.value, forHTTPHeaderField: $0.key) }
            if let body, !body.isEmpty {
                req.httpBody = body.data(using: .utf8)
            }
            let sema = DispatchSemaphore(value: 0)
            var resultDict: [String: Any] = ["status": 0, "data": ""]
            URLSession.shared.dataTask(with: req) { data, resp, _ in
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                resultDict = ["status": code, "data": text]
                sema.signal()
            }.resume()
            _ = sema.wait(timeout: .now() + 8)
            return resultDict
        }
        ctx.setObject(httpSync, forKeyedSubscript: "__lgerHttpSync" as NSString)

        let shim = """
        function __parseMaybeJSON(raw) {
            if (typeof raw !== 'string') return raw;
            try { return JSON.parse(raw); } catch (_) { return raw; }
        }
        function __axiosCall(cfg) {
            var method = (cfg && cfg.method) ? cfg.method : 'GET';
            var url = (cfg && cfg.url) ? cfg.url : '';
            if (cfg && cfg.params && typeof cfg.params === 'object') {
                var qs = Object.keys(cfg.params).map(function(k) {
                    return encodeURIComponent(k) + '=' + encodeURIComponent(cfg.params[k] == null ? '' : cfg.params[k]);
                }).join('&');
                if (qs) url += (url.indexOf('?') >= 0 ? '&' : '?') + qs;
            }
            var headers = (cfg && cfg.headers) ? cfg.headers : {};
            var body = '';
            if (cfg && cfg.data != null) {
                body = (typeof cfg.data === 'string') ? cfg.data : JSON.stringify(cfg.data);
            }
            var resp = __lgerHttpSync(method, url, headers, body);
            return Promise.resolve({ status: resp.status, data: __parseMaybeJSON(resp.data) });
        }
        var axios = function(cfg) { return __axiosCall(cfg); };
        axios.get = function(url, cfg) { var c = Object.assign({}, cfg || {}, { method: 'GET', url: url }); return __axiosCall(c); };
        axios.post = function(url, data, cfg) { var c = Object.assign({}, cfg || {}, { method: 'POST', url: url, data: data }); return __axiosCall(c); };
        function require(name) {
            if (name === 'axios') return axios;
            return {};
        }
        """
        ctx.evaluateScript(shim)
        return ctx
    }

    private static func runMusicFreeSearch(keyword: String, plugin: MusicPluginRecord) -> [MusicTrack] {
        guard let ctx = buildSandboxContext() else { return [] }
        ctx.evaluateScript(plugin.scriptBody)
        let escaped = keyword.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let driver = """
        var __searchOut = [];
        try {
            var exp = module.exports;
            if (exp && typeof exp.search === 'function') {
                var p = exp.search("\(escaped)", 1, "music");
                if (p && typeof p.then === 'function') {
                    p.then(function(res) { __searchOut = (res && res.data) ? res.data : []; });
                } else if (p && p.data) {
                    __searchOut = p.data;
                }
            }
        } catch (e) {}
        JSON.stringify(__searchOut);
        """
        guard let jsonStr = ctx.evaluateScript(driver)?.toString(),
              let data = jsonStr.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        return arr.prefix(20).compactMap { item in
            let idVal = (item["id"] as? String) ?? (item["id"] as? NSNumber)?.stringValue ?? ""
            guard !idVal.isEmpty, let title = item["title"] as? String else { return nil }
            let artist = (item["artist"] as? String) ?? ""
            let album = (item["album"] as? String) ?? ""
            let art = item["artwork"] as? String
            let urlStr = item["url"] as? String
            return MusicTrack(
                sourceKind: .plugin,
                sourceID: idVal,
                pluginID: plugin.name,
                title: title,
                artists: artist.isEmpty ? [] : [artist],
                album: album,
                artworkURL: art,
                streamURL: urlStr
            )
        }
    }

    private static func runMediaSource(track: MusicTrack, quality: MusicAudioQuality, plugin: MusicPluginRecord) -> MusicStreamResolution? {
        if let direct = track.streamURL, let url = URL(string: direct) {
            return MusicStreamResolution(url: url, qualityLabel: quality.shortBadge, sourceLabel: plugin.name)
        }
        guard let ctx = buildSandboxContext() else { return nil }
        ctx.evaluateScript(plugin.scriptBody)
        let itemDict: [String: Any] = [
            "id": track.sourceID,
            "title": track.title,
            "artist": track.artistDisplay,
            "album": track.album
        ]
        guard let itemData = try? JSONSerialization.data(withJSONObject: itemDict),
              let itemJSON = String(data: itemData, encoding: .utf8) else { return nil }
        let driver = """
        var __mediaOut = null;
        try {
            var exp = module.exports;
            if (exp && typeof exp.getMediaSource === 'function') {
                var p = exp.getMediaSource(\(itemJSON), "\(quality.rawValue)");
                if (p && typeof p.then === 'function') {
                    p.then(function(res) { __mediaOut = res; });
                } else {
                    __mediaOut = p;
                }
            }
        } catch (e) {}
        JSON.stringify(__mediaOut || {});
        """
        guard let jsonStr = ctx.evaluateScript(driver)?.toString(),
              let data = jsonStr.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let urlStr = dict["url"] as? String,
              let url = URL(string: urlStr) else {
            return nil
        }
        let headers = (dict["headers"] as? [String: String]) ?? [:]
        return MusicStreamResolution(url: url, headers: headers, qualityLabel: quality.shortBadge, sourceLabel: plugin.name)
    }
}

// MARK: - Smart Multi-Source Fallback Router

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

    /// Resolves the best playable URL for any track:
    /// 1. Local downloaded / imported file
    /// 2. Direct stream URL (CloudDrive / WebDAV)
    /// 3. Native NetEase stream (triggers automatic fallback if grey/30s trial)
    /// 4. Auto-match NetEase -> Enabled community JS plugins -> Apple iTunes preview fallback
    public func resolvePlayableStream(
        for track: MusicTrack,
        quality: MusicAudioQuality
    ) async -> MusicStreamResolution? {
        // 1. Offline downloaded or local imported file
        if let localURL = store.localPlayableURL(for: track) {
            return MusicStreamResolution(
                url: localURL,
                qualityLabel: "离线",
                sourceLabel: track.sourceKind == .localFile ? "本机" : "已下载"
            )
        }

        // 2. Direct stream (e.g. WebDAV / Alist / CloudDrive)
        if track.sourceKind == .cloudDrive, let raw = track.streamURL, let url = URL(string: raw) {
            return MusicStreamResolution(
                url: url,
                headers: track.streamHeaders ?? [:],
                qualityLabel: "直连",
                sourceLabel: "网盘"
            )
        }

        var trialFallback: MusicStreamResolution?

        // 3. Direct NetEase track
        if track.sourceKind == .netease {
            if let res = try? await netease.resolveStreamURL(songID: track.sourceID, quality: quality) {
                if !res.isTrial {
                    return res
                }
                trialFallback = res
            }
        }

        // 4. Direct Plugin track
        if track.sourceKind == .plugin,
           let plugin = store.plugins.first(where: { $0.isEnabled && $0.name == track.pluginID }),
           let res = await pluginRuntime.resolveMediaURL(track: track, quality: quality, plugin: plugin) {
            return res
        }

        // 5. Smart cross-source match for Apple Music chart tracks or NetEase grey/trial tracks
        let query = "\(track.title) \(track.artists.first ?? "")".trimmingCharacters(in: .whitespacesAndNewlines)

        if track.sourceKind != .netease {
            if let candidates = try? await netease.searchTracks(keyword: query, limit: 6),
               let best = Self.pickBestMatch(for: track, in: candidates),
               let res = try? await netease.resolveStreamURL(songID: best.sourceID, quality: quality) {
                if !res.isTrial {
                    return MusicStreamResolution(
                        url: res.url,
                        headers: res.headers,
                        qualityLabel: res.qualityLabel,
                        sourceLabel: "网易云匹配",
                        isTrial: false,
                        matchedTrack: best
                    )
                }
                trialFallback = trialFallback ?? MusicStreamResolution(
                    url: res.url,
                    headers: res.headers,
                    qualityLabel: "网易云试听",
                    sourceLabel: "网易云",
                    isTrial: true,
                    matchedTrack: best
                )
            }
        }

        // 6. Try enabled community plugins
        for plugin in store.plugins where plugin.isEnabled {
            let results = await pluginRuntime.search(keyword: query, plugin: plugin)
            if let best = Self.pickBestMatch(for: track, in: results),
               let res = await pluginRuntime.resolveMediaURL(track: best, quality: quality, plugin: plugin) {
                return res
            }
        }

        // 7. Return NetEase 30s preview or Apple Music iTunes preview so tapping always produces sound
        if let trialFallback {
            return trialFallback
        }
        if let preview = track.previewURL, let url = URL(string: preview) {
            return MusicStreamResolution(url: url, qualityLabel: "试听", sourceLabel: "Apple 试听", isTrial: true)
        }
        if let itunesMatches = try? await appleCatalog.searchTracks(keyword: query, country: store.config.appleStorefront, limit: 5),
           let best = Self.pickBestMatch(for: track, in: itunesMatches) ?? itunesMatches.first,
           let preview = best.previewURL, let url = URL(string: preview) {
            return MusicStreamResolution(url: url, qualityLabel: "试听", sourceLabel: "Apple 试听", isTrial: true)
        }
        return nil
    }

    /// Returns all candidate matches across NetEase + Plugins for manual source switching in the drawer.
    public func searchAlternateCandidates(for track: MusicTrack) async -> [MusicTrack] {
        let query = "\(track.title) \(track.artists.first ?? "")".trimmingCharacters(in: .whitespacesAndNewlines)
        var results: [MusicTrack] = []
        if let ncm = try? await netease.searchTracks(keyword: query, limit: 8) {
            results.append(contentsOf: ncm)
        }
        for plugin in store.plugins where plugin.isEnabled {
            let pRes = await pluginRuntime.search(keyword: query, plugin: plugin)
            results.append(contentsOf: pRes.prefix(5))
        }
        return results
    }

    nonisolated public static func pickBestMatch(for target: MusicTrack, in candidates: [MusicTrack]) -> MusicTrack? {
        guard !candidates.isEmpty else { return nil }
        let targetTitle = MusicTrack.normalizeToken(target.title)
        let targetArtist = MusicTrack.normalizeToken(target.artists.first ?? "")

        var bestTrack: MusicTrack?
        var bestScore = -1
        for candidate in candidates {
            let cTitle = MusicTrack.normalizeToken(candidate.title)
            let cArtist = MusicTrack.normalizeToken(candidate.artists.first ?? "")
            var score = 0
            if cTitle == targetTitle { score += 50 }
            else if cTitle.contains(targetTitle) || targetTitle.contains(cTitle) { score += 25 }
            if !targetArtist.isEmpty {
                if cArtist == targetArtist { score += 35 }
                else if cArtist.contains(targetArtist) || targetArtist.contains(cArtist) { score += 18 }
            }
            if target.duration > 0 && candidate.duration > 0 {
                let diff = abs(target.duration - candidate.duration)
                if diff <= 5 { score += 15 }
                else if diff <= 15 { score += 5 }
            }
            if score > bestScore {
                bestScore = score
                bestTrack = candidate
            }
        }
        return bestScore >= 20 ? bestTrack : candidates.first
    }
}

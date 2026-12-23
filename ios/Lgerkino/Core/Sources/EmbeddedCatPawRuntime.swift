import CryptoKit
import Foundation
import SwiftUI
#if canImport(Darwin)
import Darwin
#endif
#if canImport(WebKit)
import WebKit
#endif
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Pure CatPawOpen Detection, Config Parsing & URL Helpers

public enum CatPawBundleHelper {
    /// Returns true if a subscription URL points to a CatPawOpen / CatVodNode bundle (`.js.md5` or `/cat/index.js`).
    public static func isCatPawSubscriptionURL(_ rawURL: String) -> Bool {
        let lower = rawURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let pathOnly = lower.split(separator: "?").first.map(String.init) ?? lower
        if pathOnly.hasSuffix(".js.md5") { return true }
        if pathOnly.hasSuffix("/index.js") || pathOnly.hasSuffix("/catvod.js") || pathOnly.hasSuffix("/spider.js") {
            return true
        }
        return false
    }

    /// Detects minified Node/Fastify/esbuild JS bundles so plain-text site parsers never misinterpret source code as site URLs.
    public static func isMinifiedJavaScriptBundle(_ rawText: String) -> Bool {
        let head = String(rawText.prefix(6000))
        if head.contains("Object.defineProperty") && (head.contains("exports") || head.contains("__esModule") || head.contains("getPrototypeOf")) {
            return true
        }
        if head.contains("catServerFactory") || head.contains("catDartServerPort") || head.contains("CatVodSpider") {
            return true
        }
        if rawText.count > 120_000 {
            let firstLineLen = rawText.prefix(while: { $0 != "\n" && $0 != "\r" }).count
            if firstLineLen > 1200 {
                return true
            }
        }
        return false
    }

    /// Resolves companion `.js`, `.js.md5`, and `index.config.js` URLs from a CatPawOpen subscription address.
    public static func resolveBundleURLs(from rawURL: URL) -> (bundleJS: URL, md5URL: URL?, configJSURL: URL?) {
        let abs = rawURL.absoluteString
        let lower = abs.lowercased()
        let bundleJS: URL
        let md5URL: URL?

        if lower.hasSuffix(".js.md5") {
            let trimmed = String(abs.dropLast(4))
            bundleJS = URL(string: trimmed) ?? rawURL
            md5URL = rawURL
        } else if lower.hasSuffix(".js") {
            bundleJS = rawURL
            md5URL = URL(string: abs + ".md5")
        } else {
            bundleJS = rawURL
            md5URL = nil
        }

        let dir = bundleJS.deletingLastPathComponent()
        let stem = bundleJS.deletingPathExtension().lastPathComponent
        let configName = stem.isEmpty ? "index.config.js" : "\(stem).config.js"
        let configJSURL = dir.appendingPathComponent(configName)
        return (bundleJS, md5URL, configJSURL)
    }

    /// Parses CatPawOpen's `GET /config` JSON payload into native `SiteConfig` items (`apiType = 14`).
    public static func parseCatPawConfigJSON(
        data: Data,
        bundleURL: URL,
        subscription: SubscriptionItem
    ) throws -> SubscriptionRefreshResult {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TVBoxClientError.decodeFailed("CatPawOpen /config 返回格式无效")
        }

        let videoObj = root["video"] as? [String: Any] ?? root
        let rawSites = videoObj["sites"] as? [[String: Any]] ?? []

        var parsedSites: [SiteConfig] = []
        var seenIds = Set<String>()

        for (index, item) in rawSites.enumerated() {
            guard let key = (item["key"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !key.isEmpty else {
                continue
            }
            let apiPath = ((item["api"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard apiPath.hasPrefix("/spider/") else { continue }

            let name = ((item["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? key
            let siteId = "\(subscription.id)::\(key)"
            guard seenIds.insert(siteId).inserted else { continue }

            let searchable = ((item["searchable"] as? Int) ?? ((item["searchable"] as? Bool) == false ? 0 : 1)) != 0
            let quickSearch = ((item["quickSearch"] as? Int) ?? ((item["quickSearch"] as? Bool) == true ? 1 : 0)) != 0
            let filterable = ((item["filterable"] as? Int) ?? ((item["filterable"] as? Bool) == false ? 0 : 1)) != 0

            let extVal: AnyCodableValue = .object([
                "catpaw_bundle": .string(bundleURL.absoluteString),
                "catpaw_route": .string(apiPath)
            ])

            let site = SiteConfig(
                id: siteId,
                subscriptionId: subscription.id,
                subscriptionName: subscription.name,
                subscriptionType: .tvbox,
                key: key,
                name: name,
                api: apiPath,
                searchable: searchable,
                filterable: filterable,
                quickSearch: quickSearch,
                ext: extVal,
                hidden: false,
                order: index,
                baseUrl: bundleURL.absoluteString,
                apiType: 14
            )
            parsedSites.append(site)
        }

        // Parse optional live playlists if present in CatPawOpen /config
        var liveSources: [LiveSourceItem] = []
        if let rawLives = root["live"] as? [[String: Any]] {
            for (idx, liveObj) in rawLives.enumerated() {
                let rawURL = ((liveObj["url"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawURL.isEmpty, rawURL.hasPrefix("http") else { continue }
                let liveName = ((liveObj["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "猫源直播 \(idx + 1)"
                liveSources.append(LiveSourceItem(
                    id: "catpaw-live-\(subscription.id)-\(idx)",
                    name: liveName,
                    url: rawURL,
                    origin: .tvbox,
                    enabled: true,
                    subscriptionId: subscription.id,
                    epgUrl: liveObj["epg"] as? String
                ))
            }
        }

        guard !parsedSites.isEmpty || !liveSources.isEmpty else {
            throw TVBoxClientError.decodeFailed("该 CatPawOpen 猫源未返回任何可用影视站点")
        }

        return SubscriptionRefreshResult(
            sites: parsedSites,
            liveSources: liveSources,
            warning: nil,
            resolvedRuntimeUrl: nil,
            multiRepoEntries: [],
            skippedJarCount: 0
        )
    }

    /// Decodes direct upstream cloud media URL & headers embedded in `/proxy/...?...&pst=<base64url>` proxy links.
    public static func extractDirectMediaFromProxyURL(_ rawURL: String) -> (url: String, headers: [String: String])? {
        guard let url = TVBoxClient.playableURL(from: rawURL),
              url.path.contains("/proxy/"),
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let pst = comps.queryItems?.first(where: { $0.name == "pst" })?.value,
              !pst.isEmpty else {
            return nil
        }

        var b64 = pst
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem != 0 {
            b64 += String(repeating: "=", count: 4 - rem)
        }
        guard let data = Data(base64Encoded: b64),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let target = (obj["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let targetURL = TVBoxClient.playableURL(from: target),
              let scheme = targetURL.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }

        var headers: [String: String] = [:]
        if let rawHeaders = obj["headers"] as? [String: Any] {
            for (k, v) in rawHeaders {
                if let s = v as? String, !s.isEmpty {
                    headers[k] = s
                } else if let n = v as? NSNumber {
                    headers[k] = n.stringValue
                }
            }
        }
        return (targetURL.absoluteString, headers)
    }

    /// Extracts a local CatPawOpen `/website` configuration page URL from `baseset` category/detail text.
    public static func extractLocalWebsiteURL(from text: String?) -> URL? {
        guard let text, !text.isEmpty else { return nil }
        let pattern = #"https?://(?:127\.0\.0\.1|localhost|\d{1,3}(?:\.\d{1,3}){3}):\d+/website[^\s"'<>]*"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              let swiftRange = Range(match.range, in: text) else {
            return nil
        }
        var found = String(text[swiftRange])
        // Always normalize LAN IP or localhost back to 127.0.0.1 for reliable in-app WKWebView loading
        if var comps = URLComponents(string: found), let port = comps.port {
            comps.scheme = "http"
            comps.host = "127.0.0.1"
            comps.port = port
            if let normalized = comps.url {
                return normalized
            }
        }
        found = found.replacingOccurrences(of: "//localhost:", with: "//127.0.0.1:")
        return URL(string: found)
    }

    /// Identifies whether a site is a CatPawOpen configuration center entry (`baseset` / `配置|中心`).
    public static func isConfigCenterSite(_ site: SiteConfig) -> Bool {
        guard site.apiType == 14 else { return false }
        let k = site.key.lowercased()
        let n = site.name.lowercased()
        return k.contains("baseset") || k.contains("config") || n.contains("配置|中心") || n.contains("配置中心")
    }
}

// MARK: - On-Device Embedded Node.js Runtime for CatPawOpen Bundles

public enum EmbeddedCatPawError: Error, LocalizedError {
    case runtimeUnavailable(String)
    case bundleDownloadFailed(String)
    case hostError(String)

    public var errorDescription: String? {
        switch self {
        case .runtimeUnavailable(let detail):
            return "本机内置猫源 Node 运行时不可用：\(detail)"
        case .bundleDownloadFailed(let detail):
            return "下载猫源脚本包失败：\(detail)"
        case .hostError(let detail):
            return "猫源运行异常：\(detail)"
        }
    }
}

public actor EmbeddedCatPawRuntime {
    public static let shared = EmbeddedCatPawRuntime()

    private struct ControlFilePayload: Codable {
        var port: Int?
        var token: String?
        var bridgePort: Int?
        var error: String?
    }

    private struct CachedBundleFiles {
        let bundleKey: String
        let bundlePath: String
        let configPath: String?
    }

    public struct SpiderCallOutput: Sendable {
        public let status: Int
        public let data: Data
        public let port: Int
        public let openedWebURL: URL?
        public let danmuURL: String?

        public init(status: Int, data: Data, port: Int, openedWebURL: URL?, danmuURL: String? = nil) {
            self.status = status
            self.data = data
            self.port = port
            self.openedWebURL = openedWebURL
            self.danmuURL = danmuURL
        }
    }

    private var control: ControlFilePayload?
    private var launchTask: Task<ControlFilePayload, Error>?
    private var relistenTask: Task<ControlFilePayload, Error>?
    private var workerPortByBundleKey: [String: Int] = [:]
    private var inflightWorkerBoot: [String: Task<Int, Error>] = [:]
    private var cachedBundleByURL: [String: CachedBundleFiles] = [:]
    private var lastWebsiteURLByBundle: [String: URL] = [:]
    private var mostRecentBundleURL: URL?
    private var localHostCooldownUntil: Date?
    private var consecutiveLocalFailures: Int = 0

    private let session: URLSession
    private let downloadSession: URLSession

    public init() {
        let localCfg = URLSessionConfiguration.ephemeral
        localCfg.timeoutIntervalForRequest = 8
        localCfg.timeoutIntervalForResource = 12
        localCfg.waitsForConnectivity = false
        localCfg.httpMaximumConnectionsPerHost = 12
        self.session = URLSession(configuration: localCfg)

        let dlCfg = URLSessionConfiguration.default
        dlCfg.timeoutIntervalForRequest = 15
        dlCfg.timeoutIntervalForResource = 40
        dlCfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.downloadSession = URLSession(configuration: dlCfg)
    }

    private func ensureLocalHostAvailable() throws {
        if let until = localHostCooldownUntil, until > Date() {
            throw EmbeddedCatPawError.runtimeUnavailable("猫源本地服务暂不可达，已快速降级（稍后自动重试）")
        }
    }

    private func recordLocalHostSuccess() {
        consecutiveLocalFailures = 0
        localHostCooldownUntil = nil
    }

    private func recordLocalHostFailure(hard: Bool) {
        if hard {
            consecutiveLocalFailures = 2
            localHostCooldownUntil = Date().addingTimeInterval(8.0)
        } else {
            consecutiveLocalFailures += 1
            if consecutiveLocalFailures >= 2 {
                localHostCooldownUntil = Date().addingTimeInterval(8.0)
            }
        }
    }

    public static var isFrameworkPresent: Bool {
        guard let mainScript = Bundle.main.url(forResource: "main", withExtension: "mjs", subdirectory: "NodeHost"),
              let fwBinary = Bundle.main.privateFrameworksURL?.appendingPathComponent("NodeMobile.framework/NodeMobile") else {
            return false
        }
        return FileManager.default.fileExists(atPath: mainScript.path)
            && FileManager.default.fileExists(atPath: fwBinary.path)
    }

    private static var storageRoot: URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        var dir = base.appendingPathComponent("Lgerkino/CatPawNode", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        return dir
    }

    private static var controlFileURL: URL {
        storageRoot.appendingPathComponent("control.json")
    }

    private static var relistenFileURL: URL {
        storageRoot.appendingPathComponent("relisten")
    }

    // MARK: - Public High-Level API

    /// Background pre-warm on app launch when a cached CatPaw bundle already exists on disk (zero network calls).
    public func prewarm(bundleURL: URL) async {
        guard Self.isFrameworkPresent else { return }
        let keyStr = bundleURL.absoluteString
        let bundleKey = Self.bundleKey(for: keyStr)
        let bundleDir = Self.storageRoot.appendingPathComponent("bundles/\(bundleKey)", isDirectory: true)
        let localJS = bundleDir.appendingPathComponent("index.js")
        guard FileManager.default.fileExists(atPath: localJS.path) else { return }

        let localConfigJS = bundleDir.appendingPathComponent("index.config.js")
        let cached = CachedBundleFiles(
            bundleKey: bundleKey,
            bundlePath: localJS.path,
            configPath: FileManager.default.fileExists(atPath: localConfigJS.path) ? localConfigJS.path : nil
        )
        cachedBundleByURL[keyStr] = cached
        mostRecentBundleURL = bundleURL
        _ = try? await ensureWorkerPort(for: cached, bundleURL: bundleURL)
    }

    public func loadSubscription(
        subscriptionURL: URL,
        subscription: SubscriptionItem,
        forceRedownload: Bool = false
    ) async throws -> SubscriptionRefreshResult {
        if forceRedownload {
            localHostCooldownUntil = nil
            consecutiveLocalFailures = 0
        }
        let (cached, didRedownload) = try await ensureBundleDownloaded(from: subscriptionURL, forceRedownload: forceRedownload)
        mostRecentBundleURL = subscriptionURL

        if didRedownload {
            workerPortByBundleKey.removeValue(forKey: cached.bundleKey)
            inflightWorkerBoot.removeValue(forKey: cached.bundleKey)
        }

        let response = try await sendControlCall([
            "action": "loadBundle",
            "bundleKey": cached.bundleKey,
            "bundlePath": cached.bundlePath,
            "configPath": cached.configPath ?? "",
            "reload": didRedownload
        ], timeout: 12)

        if let port = response["port"] as? Int, port > 0 {
            workerPortByBundleKey[cached.bundleKey] = port
        }
        if let webStr = response["websiteURL"] as? String, let webURL = URL(string: webStr) {
            lastWebsiteURLByBundle[subscriptionURL.absoluteString] = webURL
        }

        guard let bodyStr = response["body"] as? String, !bodyStr.isEmpty else {
            let err = (response["error"] as? String) ?? "猫源 /config 返回为空"
            throw EmbeddedCatPawError.hostError(err)
        }

        return try CatPawBundleHelper.parseCatPawConfigJSON(
            data: Data(bodyStr.utf8),
            bundleURL: subscriptionURL,
            subscription: subscription
        )
    }

    /// Direct zero-hop HTTP call straight to the bundle Worker's Fastify server (`http://127.0.0.1:<port>`).
    /// Tight local worker timeout (default 8s) with fast-fail degradation when the loopback worker is unreachable.
    public func spiderCall(
        bundleURL: URL,
        route: String,
        method: String,
        body: [String: Any],
        timeout: TimeInterval = 8
    ) async throws -> SpiderCallOutput {
        try ensureLocalHostAvailable()
        let effectiveTimeout = min(max(2.0, timeout), 12.0)
        let (cached, _) = try await ensureBundleDownloaded(from: bundleURL, forceRedownload: false)
        mostRecentBundleURL = bundleURL
        let cleanRoute = route.hasPrefix("/") ? route : "/\(route)"
        let payloadData = try JSONSerialization.data(withJSONObject: body)

        let port = try await ensureWorkerPort(for: cached, bundleURL: bundleURL)
        do {
            let out = try await performDirectWorkerPost(
                port: port,
                path: "\(cleanRoute)/\(method)",
                body: payloadData,
                timeout: effectiveTimeout
            )
            recordLocalHostSuccess()
            return out
        } catch let urlErr as URLError where urlErr.code == .cannotConnectToHost || urlErr.code == .networkConnectionLost || urlErr.code == .cannotFindHost {
            // iOS reclaimed listening sockets while backgrounded: relisten and retry once on the new direct port
            workerPortByBundleKey.removeValue(forKey: cached.bundleKey)
            inflightWorkerBoot.removeValue(forKey: cached.bundleKey)
            if let staleControl = control {
                _ = try? await triggerRelisten(after: staleControl)
            }
            do {
                let freshPort = try await ensureWorkerPort(for: cached, bundleURL: bundleURL)
                let out = try await performDirectWorkerPost(
                    port: freshPort,
                    path: "\(cleanRoute)/\(method)",
                    body: payloadData,
                    timeout: min(effectiveTimeout, 6.0)
                )
                recordLocalHostSuccess()
                return out
            } catch {
                recordLocalHostFailure(hard: true)
                throw error
            }
        } catch let urlErr as URLError where urlErr.code == .timedOut {
            recordLocalHostFailure(hard: false)
            throw urlErr
        }
    }

    /// Returns a live `http://127.0.0.1:<port>/website` URL for a given CatPawOpen bundle (booting/relistening if needed).
    public func liveWebsiteURL(for bundleURL: URL?) async throws -> URL {
        guard let target = bundleURL ?? mostRecentBundleURL else {
            throw EmbeddedCatPawError.hostError("当前没有已加载的猫源（.js.md5）订阅")
        }
        let (cached, _) = try await ensureBundleDownloaded(from: target, forceRedownload: false)
        mostRecentBundleURL = target

        let response = try await sendControlCall([
            "action": "websiteURL",
            "bundleKey": cached.bundleKey,
            "bundlePath": cached.bundlePath,
            "configPath": cached.configPath ?? ""
        ])

        if let port = response["port"] as? Int, port > 0 {
            workerPortByBundleKey[cached.bundleKey] = port
        }
        guard let webStr = response["websiteURL"] as? String, let webURL = URL(string: webStr) else {
            throw EmbeddedCatPawError.hostError("无法获取猫源配置页面地址")
        }
        lastWebsiteURLByBundle[target.absoluteString] = webURL
        return webURL
    }

    /// Resolves a relative `/proxy/...` path returned by an on-device CatPawOpen spider to its active local worker URL.
    public func resolveRelativeProxyURL(_ relativePath: String, bundleURL: URL) async -> String? {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return nil }
        guard Self.isFrameworkPresent else { return nil }
        guard let (cached, _) = try? await ensureBundleDownloaded(from: bundleURL, forceRedownload: false),
              let port = try? await ensureWorkerPort(for: cached, bundleURL: bundleURL),
              port > 0 else {
            return nil
        }
        return "http://127.0.0.1:\(port)\(trimmed)"
    }

    /// Rewrites a loopback `/proxy/...` URL if iOS reclaimed sockets while backgrounded and the worker moved to a new port.
    public func relocateLoopbackURLIfNeeded(_ rawURL: String) async -> String {
        guard rawURL.hasPrefix("http://127.0.0.1:") || rawURL.hasPrefix("http://localhost:") else {
            return rawURL
        }
        guard Self.isFrameworkPresent else { return rawURL }
        if let res = try? await sendControlCall(["action": "relocate", "url": rawURL]),
           let moved = res["relocatedURL"] as? String,
           !moved.isEmpty {
            return moved
        }
        return rawURL
    }

    // MARK: - Direct Worker Port Resolution & Zero-Hop HTTP

    private func ensureWorkerPort(for cached: CachedBundleFiles, bundleURL: URL) async throws -> Int {
        if let existingPort = workerPortByBundleKey[cached.bundleKey], existingPort > 0 {
            return existingPort
        }
        if let inflight = inflightWorkerBoot[cached.bundleKey] {
            return try await inflight.value
        }

        let task = Task<Int, Error> {
            let response = try await self.sendControlCall([
                "action": "ensureWorker",
                "bundleKey": cached.bundleKey,
                "bundlePath": cached.bundlePath,
                "configPath": cached.configPath ?? ""
            ])
            guard let port = response["port"] as? Int, port > 0 else {
                let err = (response["error"] as? String) ?? "无法获取猫源本地服务端口"
                throw EmbeddedCatPawError.hostError(err)
            }
            return port
        }
        inflightWorkerBoot[cached.bundleKey] = task
        do {
            let port = try await task.value
            workerPortByBundleKey[cached.bundleKey] = port
            inflightWorkerBoot.removeValue(forKey: cached.bundleKey)
            if let webURL = URL(string: "http://127.0.0.1:\(port)/website") {
                lastWebsiteURLByBundle[bundleURL.absoluteString] = webURL
            }
            return port
        } catch {
            inflightWorkerBoot.removeValue(forKey: cached.bundleKey)
            throw error
        }
    }

    private func performDirectWorkerPost(
        port: Int,
        path: String,
        body: Data,
        timeout: TimeInterval
    ) async throws -> SpiderCallOutput {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else {
            throw EmbeddedCatPawError.hostError("无效的猫源路由：\(path)")
        }
        var req = URLRequest(url: url, timeoutInterval: max(2.0, timeout))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = body

        let (data, response) = try await session.data(for: req)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 200
        let openedStr = http?.value(forHTTPHeaderField: "x-lgerkino-opened-web-url")
        let openedURL = CatPawBundleHelper.extractLocalWebsiteURL(from: openedStr)
            ?? (openedStr.flatMap(URL.init(string:)))
        let danmuHeader = http?.value(forHTTPHeaderField: "x-lgerkino-danmu-url")
            .flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 }

        return SpiderCallOutput(
            status: status,
            data: data,
            port: port,
            openedWebURL: openedURL,
            danmuURL: danmuHeader
        )
    }

    // MARK: - Bundle Download & Caching

    private static func bundleKey(for urlString: String) -> String {
        let digest = SHA256.hash(data: Data(urlString.utf8)).map { String(format: "%02x", $0) }.joined()
        return String(digest.prefix(16))
    }

    private func ensureBundleDownloaded(
        from subscriptionURL: URL,
        forceRedownload: Bool
    ) async throws -> (files: CachedBundleFiles, didRedownload: Bool) {
        let keyStr = subscriptionURL.absoluteString
        let fm = FileManager.default
        if !forceRedownload,
           let existing = cachedBundleByURL[keyStr],
           fm.fileExists(atPath: existing.bundlePath) {
            return (existing, false)
        }

        let bundleKey = Self.bundleKey(for: keyStr)
        let bundleDir = Self.storageRoot.appendingPathComponent("bundles/\(bundleKey)", isDirectory: true)
        try? fm.createDirectory(at: bundleDir, withIntermediateDirectories: true)

        let localJS = bundleDir.appendingPathComponent("index.js")
        let localMD5 = bundleDir.appendingPathComponent("index.js.md5")
        let localConfigJS = bundleDir.appendingPathComponent("index.config.js")
        let hasLocalJS = fm.fileExists(atPath: localJS.path)

        // Fast zero-network path on cold app start when bundle is already cached on disk
        if !forceRedownload && hasLocalJS {
            let entry = CachedBundleFiles(
                bundleKey: bundleKey,
                bundlePath: localJS.path,
                configPath: fm.fileExists(atPath: localConfigJS.path) ? localConfigJS.path : nil
            )
            cachedBundleByURL[keyStr] = entry
            return (entry, false)
        }

        let resolved = CatPawBundleHelper.resolveBundleURLs(from: subscriptionURL)

        var remoteMD5: String?
        if let md5URL = resolved.md5URL {
            if let md5Data = try? await fetchRawBytes(from: md5URL),
               let md5Str = String(data: md5Data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               TVBoxConfigDecoder.isHexMD5Digest(md5Str) {
                remoteMD5 = md5Str.lowercased()
            }
        }

        let localStoredMD5 = (try? String(contentsOf: localMD5, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        let needsDownload: Bool
        if !hasLocalJS {
            needsDownload = true
        } else if let remoteMD5, let localStoredMD5, remoteMD5 == localStoredMD5 {
            needsDownload = false
        } else {
            needsDownload = true
        }

        var configPath: String? = fm.fileExists(atPath: localConfigJS.path) ? localConfigJS.path : nil

        if needsDownload {
            // Download index.js and optional sibling index.config.js in parallel
            async let jsTask = fetchRawBytes(from: resolved.bundleJS)
            async let cfgTask = fetchOptionalRawBytes(from: resolved.configJSURL)

            let jsData = try await jsTask
            guard jsData.count > 128 else {
                throw EmbeddedCatPawError.bundleDownloadFailed("脚本包内容过短或无效（\(jsData.count) 字节）")
            }
            try jsData.write(to: localJS, options: .atomic)
            if let remoteMD5 {
                try? remoteMD5.write(to: localMD5, atomically: true, encoding: .utf8)
            }

            if let cfgData = await cfgTask,
               cfgData.count > 16,
               let cfgStr = String(data: cfgData, encoding: .utf8),
               !cfgStr.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("<!doctype"),
               !cfgStr.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("<html") {
                try? cfgData.write(to: localConfigJS, options: .atomic)
                configPath = localConfigJS.path
            }
        } else if configPath == nil,
                  let cfgData = await fetchOptionalRawBytes(from: resolved.configJSURL),
                  cfgData.count > 16,
                  let cfgStr = String(data: cfgData, encoding: .utf8),
                  !cfgStr.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("<!doctype"),
                  !cfgStr.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("<html") {
            try? cfgData.write(to: localConfigJS, options: .atomic)
            configPath = localConfigJS.path
        }

        let entry = CachedBundleFiles(
            bundleKey: bundleKey,
            bundlePath: localJS.path,
            configPath: configPath
        )
        cachedBundleByURL[keyStr] = entry
        return (entry, needsDownload)
    }

    private func fetchOptionalRawBytes(from url: URL?) async -> Data? {
        guard let url else { return nil }
        return try? await fetchRawBytes(from: url)
    }

    private func fetchRawBytes(from url: URL) async throws -> Data {
        var req = URLRequest(url: url, timeoutInterval: 25)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await downloadSession.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw EmbeddedCatPawError.bundleDownloadFailed("HTTP \(http.statusCode) (\(url.lastPathComponent))")
        }
        return data
    }

    // MARK: - Control Channel & NodeMobile Launch / Socket Recovery

    private func sendControlCall(_ payload: [String: Any], timeout: TimeInterval = 8) async throws -> [String: Any] {
        try ensureLocalHostAvailable()
        let activeControl: ControlFilePayload
        do {
            activeControl = try await ensureNodeStarted()
        } catch {
            recordLocalHostFailure(hard: true)
            throw error
        }
        let bodyData = try JSONSerialization.data(withJSONObject: payload)

        do {
            let res = try await performHTTPControlPost(body: bodyData, control: activeControl, timeout: timeout)
            recordLocalHostSuccess()
            return res
        } catch let urlErr as URLError where urlErr.code == .cannotConnectToHost || urlErr.code == .networkConnectionLost || urlErr.code == .timedOut {
            // iOS reclaims listening sockets when the app is suspended; trigger Node to re-bind on fresh ports
            do {
                let freshControl = try await triggerRelisten(after: activeControl)
                let res = try await performHTTPControlPost(body: bodyData, control: freshControl, timeout: min(timeout, 6))
                recordLocalHostSuccess()
                return res
            } catch {
                recordLocalHostFailure(hard: true)
                throw error
            }
        }
    }

    private func performHTTPControlPost(body: Data, control: ControlFilePayload, timeout: TimeInterval = 8) async throws -> [String: Any] {
        guard let port = control.port, let token = control.token,
              let url = URL(string: "http://127.0.0.1:\(port)/call") else {
            throw EmbeddedCatPawError.runtimeUnavailable(control.error ?? "Node 控制服务未就绪")
        }

        var req = URLRequest(url: url, timeoutInterval: max(2.0, timeout))
        req.httpMethod = "POST"
        req.setValue(token, forHTTPHeaderField: "x-lgerkino-token")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = body

        let (data, response) = try await session.data(for: req)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw EmbeddedCatPawError.hostError("Node 控制端返回非 JSON（HTTP \(status)）")
        }
        if let err = obj["error"] as? String, !err.isEmpty {
            throw EmbeddedCatPawError.hostError(err)
        }
        return obj
    }

    private func ensureNodeStarted() async throws -> ControlFilePayload {
        if let existing = control, existing.port != nil, existing.token != nil {
            return existing
        }
        if let inFlight = launchTask {
            return try await inFlight.value
        }

        let task = Task<ControlFilePayload, Error> {
            try await Self.launchEmbeddedNodeProcess()
        }
        launchTask = task
        do {
            let started = try await task.value
            control = started
            return started
        } catch {
            launchTask = nil
            throw error
        }
    }

    private func triggerRelisten(after stale: ControlFilePayload) async throws -> ControlFilePayload {
        if let current = control, current.port != stale.port, current.port != nil {
            return current
        }
        if let inFlight = relistenTask {
            return try await inFlight.value
        }

        let task = Task<ControlFilePayload, Error> {
            try await Self.requestRelisten(stalePort: stale.port)
        }
        relistenTask = task
        defer { relistenTask = nil }

        let fresh = try await task.value
        control = fresh
        workerPortByBundleKey.removeAll()
        return fresh
    }

    private static func requestRelisten(stalePort: Int?) async throws -> ControlFilePayload {
        let relistURL = relistenFileURL
        if !FileManager.default.fileExists(atPath: relistURL.path) {
            FileManager.default.createFile(atPath: relistURL.path, contents: nil)
        }
        if let handle = try? FileHandle(forWritingTo: relistURL) {
            try? handle.seekToEnd()
            try? handle.write(contentsOf: Data("\n".utf8))
            try? handle.close()
        }

        let deadline = Date().addingTimeInterval(3.5)
        while Date() < deadline {
            try await Task.sleep(nanoseconds: 80_000_000)
            if let data = try? Data(contentsOf: controlFileURL),
               let parsed = try? JSONDecoder().decode(ControlFilePayload.self, from: data),
               let port = parsed.port,
               port != stalePort {
                return parsed
            }
        }
        throw EmbeddedCatPawError.runtimeUnavailable("后台恢复后 Node 服务未重新监听，请重启 App 后重试")
    }

    private static func launchEmbeddedNodeProcess() async throws -> ControlFilePayload {
        #if canImport(Darwin)
        guard let mainScript = Bundle.main.url(forResource: "main", withExtension: "mjs", subdirectory: "NodeHost"),
              let fwBinary = Bundle.main.privateFrameworksURL?.appendingPathComponent("NodeMobile.framework/NodeMobile") else {
            throw EmbeddedCatPawError.runtimeUnavailable("当前安装包未包含 NodeMobile.framework（请通过最新版 SideStore IPA 更新）")
        }

        guard let handle = dlopen(fwBinary.path, RTLD_NOW),
              let sym = dlsym(handle, "node_start") else {
            let reason = dlerror().map { String(cString: $0) } ?? "dlopen 失败"
            throw EmbeddedCatPawError.runtimeUnavailable(reason)
        }

        typealias NodeStartFn = @convention(c) (Int32, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32
        let nodeStart = unsafeBitCast(sym, to: NodeStartFn.self)

        let ctrlURL = controlFileURL
        let relistURL = relistenFileURL
        let storeDir = storageRoot
        try? FileManager.default.removeItem(at: ctrlURL)
        FileManager.default.createFile(atPath: relistURL.path, contents: nil)

        let args = ["node", mainScript.path, ctrlURL.path, relistURL.path, storeDir.path]
        let nodeThread = Thread {
            let cStrings = args.map { Array($0.utf8CString) }
            let totalBytes = cStrings.reduce(0) { $0 + $1.count }
            let contiguous = UnsafeMutablePointer<CChar>.allocate(capacity: totalBytes)
            var argv: [UnsafeMutablePointer<CChar>?] = []
            var offset = 0
            for bytes in cStrings {
                (contiguous + offset).initialize(from: bytes, count: bytes.count)
                argv.append(contiguous + offset)
                offset += bytes.count
            }
            argv.append(nil)

            _ = argv.withUnsafeMutableBufferPointer { buf in
                nodeStart(Int32(args.count), buf.baseAddress)
            }

            let stopped = ControlFilePayload(error: "内置猫源 Node 运行时已停止，请重新打开 App。")
            if let encoded = try? JSONEncoder().encode(stopped) {
                try? encoded.write(to: ctrlURL, options: .atomic)
            }
        }
        nodeThread.name = "lgerkino-catpaw-node"
        nodeThread.stackSize = 2 * 1024 * 1024
        nodeThread.start()

        let deadline = Date().addingTimeInterval(12.0)
        while Date() < deadline {
            if let data = try? Data(contentsOf: ctrlURL),
               let parsed = try? JSONDecoder().decode(ControlFilePayload.self, from: data) {
                if let err = parsed.error, !err.isEmpty {
                    throw EmbeddedCatPawError.runtimeUnavailable(err)
                }
                if parsed.port != nil && parsed.token != nil {
                    return parsed
                }
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }

        throw EmbeddedCatPawError.runtimeUnavailable("内置 Node 运行时启动超时（12s）")
        #else
        throw EmbeddedCatPawError.runtimeUnavailable("当前平台不支持 NodeMobile")
        #endif
    }
}

// MARK: - In-App CatPawOpen Built-in Config Page Sheet (`/website`)

#if canImport(WebKit) && canImport(UIKit)
struct CatPawConfigWebSheet: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    let bundleURL: URL?
    let initialDirectURL: URL?

    @State private var resolvedURL: URL?
    @State private var isBooting: Bool = true
    @State private var isPageLoading: Bool = false
    @State private var errorMessage: String?
    @State private var webView: WKWebView = {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.ignoresViewportScaleLimits = true
        cfg.allowsInlineMediaPlayback = true
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.isOpaque = false
        wv.backgroundColor = .systemBackground
        return wv
    }()

    init(title: String = "猫源内置配置中心", bundleURL: URL? = nil, initialDirectURL: URL? = nil) {
        self.title = title
        self.bundleURL = bundleURL
        self.initialDirectURL = initialDirectURL
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: errorMessage == nil ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(errorMessage == nil ? KinoTheme.Palette.onlineGreen : KinoTheme.Palette.amber)
                    Text(errorMessage ?? "猫源内置配置页面（本机直连 · 扫码登录与设置自动保存）")
                        .font(KinoTheme.Typography.micro)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    if isBooting || isPageLoading {
                        ProgressView()
                            .scaleEffect(0.75)
                            .tint(KinoTheme.Palette.amber)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(KinoTheme.Palette.canvasRecessed)

                Divider()
                    .background(KinoTheme.Palette.hairline)

                if let url = resolvedURL {
                    CatPawWebViewRepresentable(
                        webView: webView,
                        url: url,
                        isLoading: $isPageLoading,
                        onError: { err in
                            errorMessage = err
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if isBooting {
                    VStack(spacing: 12) {
                        Spacer()
                        ProgressView()
                            .scaleEffect(1.1)
                            .tint(KinoTheme.Palette.amber)
                        Text("正在本机启动猫源配置服务...")
                            .font(KinoTheme.Typography.body)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(ObsidianBackdrop())
                } else {
                    VStack(spacing: 14) {
                        Spacer()
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(KinoTheme.Palette.amber)
                        Text(errorMessage ?? "无法打开猫源配置页面")
                            .font(KinoTheme.Typography.body)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        KinoAmberButton("重试启动", icon: "arrow.clockwise") {
                            Task { await bootWebsite() }
                        }
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(ObsidianBackdrop())
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if let url = resolvedURL {
                        Button {
                            UIPasteboard.general.string = url.absoluteString
                            KinoHaptics.shared.success()
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                        }
                        .accessibilityLabel("复制配置页网址")
                    }
                    Button {
                        if let url = resolvedURL {
                            errorMessage = nil
                            webView.load(URLRequest(url: url))
                        } else {
                            Task { await bootWebsite() }
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                    }
                    .accessibilityLabel("刷新配置页面")
                }
            }
        }
        .preferredColorScheme(.dark)
        .task {
            await bootWebsite()
        }
    }

    @MainActor
    private func bootWebsite() async {
        isBooting = true
        errorMessage = nil
        defer { isBooting = false }

        if let direct = initialDirectURL {
            resolvedURL = direct
            return
        }
        do {
            resolvedURL = try await EmbeddedCatPawRuntime.shared.liveWebsiteURL(for: bundleURL)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct CatPawWebViewRepresentable: UIViewRepresentable {
    let webView: WKWebView
    let url: URL
    @Binding var isLoading: Bool
    let onError: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(isLoading: $isLoading, onError: onError)
    }

    func makeUIView(context: Context) -> WKWebView {
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        if webView.url != url {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if uiView.url == nil {
            uiView.load(URLRequest(url: url))
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        @Binding var isLoading: Bool
        let onError: (String) -> Void

        init(isLoading: Binding<Bool>, onError: @escaping (String) -> Void) {
            _isLoading = isLoading
            self.onError = onError
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            isLoading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoading = false
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            isLoading = false
            let ns = error as NSError
            if ns.code != NSURLErrorCancelled {
                onError("配置页加载失败：\(error.localizedDescription)")
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            isLoading = false
            let ns = error as NSError
            if ns.code != NSURLErrorCancelled {
                onError("连接配置页失败：\(error.localizedDescription)")
            }
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                webView.load(URLRequest(url: url))
            }
            return nil
        }
    }
}
#endif

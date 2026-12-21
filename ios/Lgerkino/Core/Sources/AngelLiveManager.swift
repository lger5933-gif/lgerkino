import CryptoKit
import Foundation

// MARK: - Angel Live Manifest & Error Definitions

public enum AngelLiveError: Error, LocalizedError {
    case invalidSourceURL
    case sourceNotFound
    case invalidManifest(String)
    case pluginNotFound
    case downloadFailed(String)
    case sha256Mismatch(expected: String, actual: String)
    case missingInnerManifest
    case emptyPlaybackRoutes
    case unsupportedCapability(String)

    public var errorDescription: String? {
        switch self {
        case .invalidSourceURL:
            return "请输入有效的 Angel Live 插件源 JSON 链接"
        case .sourceNotFound:
            return "未找到指定的平台直播插件源"
        case .invalidManifest(let detail):
            return "插件源格式无效：\(detail)"
        case .pluginNotFound:
            return "未找到对应的平台直播插件，请先刷新插件源"
        case .downloadFailed(let detail):
            return "下载插件包失败：\(detail)"
        case .sha256Mismatch(let expected, let actual):
            return "插件包 SHA-256 校验失败 (期望 \(expected.prefix(8))，实际 \(actual.prefix(8)))"
        case .missingInnerManifest:
            return "插件包内缺少 manifest.json"
        case .emptyPlaybackRoutes:
            return "该房间暂无可播放的清晰度线路"
        case .unsupportedCapability(let detail):
            return detail
        }
    }
}

private struct RawSourcePlugin: Decodable {
    struct AuthSpec: Decodable {
        let required: Bool?
        let credentialKinds: [String]?
    }
    struct CapDetail: Decodable {
        let status: String?
        let auth: String?
        let reason: String?
    }
    struct Capabilities: Decodable {
        let playback: CapDetail?
        let search: CapDetail?
    }

    let pluginId: String?
    let version: String?
    let platform: String?
    let platformName: String?
    let platformDescription: String?
    let zipURL: String?
    let zipURLs: [String]?
    let sha256: String?
    let auth: AuthSpec?
    let capabilities: Capabilities?
}

private struct RawSourceManifest: Decodable {
    let apiVersion: Int?
    let generatedAt: String?
    let sourceName: String?
    let plugins: [RawSourcePlugin]?
}

private struct RawPluginInnerManifest: Decodable {
    struct HostBehavior: Decodable {
        let themeColor: String?
    }
    let pluginId: String?
    let version: String?
    let displayName: String?
    let entry: String?
    let preloadScripts: [String]?
    let hostBehavior: HostBehavior?
}

/// Angel Live plugin manager (100% native iOS execution via `JavaScriptCore` + `NativeZipExtractor`).
/// Compatible with desktop `data/angel-live/` manifests, ZIP hot-updates, SHA-256 verification, and Keychain cookie sharing.
@MainActor
public final class AngelLiveManager: ObservableObject {
    @Published public private(set) var isSyncing: Bool = false
    @Published public private(set) var lastSyncError: String?

    public static let defaultThemeColors: [String: String] = [
        "huya": "#FF9900",
        "douyu": "#FF6B00",
        "bilibili": "#FB7299",
        "douyin": "#FE2C55"
    ]

    private struct LoadedRuntime {
        let meta: AngelLivePluginMeta
        let runtime: JSBridgeRuntime
        var cookieApplied: String
        var lastUsedAt: Date
    }

    private let store: LocalStore
    private let keychain: KeychainStore
    private let session: URLSession
    private let baseDir: URL
    private let pluginsDir: URL
    private let customDataFetcher: (@Sendable (URL) async throws -> Data)?
    private let customJSHttpTransport: JSHttpTransport?

    private var runtimes: [String: LoadedRuntime] = [:]
    /// Category lists rarely change; caching them makes switching platforms instant (was a JS call each time).
    private var categoryCache: [String: (at: Date, items: [AngelLiveCategory])] = [:]

    public func invalidateCategoryCache(pluginKey: String? = nil) {
        if let pluginKey {
            categoryCache.removeValue(forKey: pluginKey)
        } else {
            categoryCache.removeAll()
        }
    }

    public init(
        store: LocalStore,
        keychain: KeychainStore,
        session: URLSession = .shared,
        customDataFetcher: (@Sendable (URL) async throws -> Data)? = nil,
        customJSHttpTransport: JSHttpTransport? = nil
    ) {
        self.store = store
        self.keychain = keychain
        self.session = session
        self.customDataFetcher = customDataFetcher
        self.customJSHttpTransport = customJSHttpTransport
        self.baseDir = store.storageDirectory.appendingPathComponent("angel-live", isDirectory: true)
        self.pluginsDir = baseDir.appendingPathComponent("plugins", isDirectory: true)
        try? FileManager.default.createDirectory(at: pluginsDir, withIntermediateDirectories: true)
    }

    // MARK: - Paths

    private func pluginDir(pluginId: String, version: String) -> URL {
        let safeId = pluginId.replacingOccurrences(of: "[^a-zA-Z0-9_-]", with: "_", options: .regularExpression)
        let safeVer = version.replacingOccurrences(of: "[^a-zA-Z0-9._-]", with: "_", options: .regularExpression)
        return pluginsDir.appendingPathComponent(safeId, isDirectory: true).appendingPathComponent(safeVer, isDirectory: true)
    }

    private func sourceCacheFile(sourceId: String) -> URL {
        let safeId = sourceId.replacingOccurrences(of: "[^a-zA-Z0-9_-]", with: "_", options: .regularExpression)
        return baseDir.appendingPathComponent("manifest-\(safeId).json")
    }

    // MARK: - Manifest Detection & Cookie Sharing

    public static func isAngelLiveManifestData(_ data: Data) -> Bool {
        let cleaned = stripBOM(data)
        guard let manifest = try? JSONDecoder().decode(RawSourceManifest.self, from: cleaned),
              let plugins = manifest.plugins, !plugins.isEmpty else {
            return false
        }
        return plugins.contains { p in
            guard let pid = p.pluginId, !pid.isEmpty else { return false }
            let hasZip = (p.zipURL?.isEmpty == false) || (p.zipURLs?.isEmpty == false)
            return hasZip
        }
    }

    /// Resolves cookie with automatic Keychain sharing:
    /// 1. Keychain `lgerkino.auth.angellive.<platform>`
    /// 2. If `bilibili`, also falls back to shared Bilibili client Keychain (`lgerkino.auth.bilibili.cookies`)
    /// 3. Desktop backup imported cookie in `LocalStore.angelLiveCookies`
    public func resolvedCookie(for platformId: String) -> String {
        let normalized = platformId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return "" }

        let accountKey = KeychainKey.angelLiveCookiesPrefix.rawValue + normalized
        if let kc = try? keychain.string(for: accountKey), !kc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return kc.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if normalized == "bilibili",
           let sharedBili = try? keychain.string(for: KeychainKey.bilibiliCookies.rawValue),
           !sharedBili.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return sharedBili.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let stored = store.angelLiveCookies[normalized]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !stored.isEmpty {
            return stored
        }
        return ""
    }

    /// Saves platform cookie into both iOS Keychain and `LocalStore` (for desktop backup interoperability)
    /// and invalidates cached JS runtimes for that platform.
    public func setCookie(_ cookie: String, for platformId: String) {
        let normalized = platformId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return }
        let trimmed = cookie.trimmingCharacters(in: .whitespacesAndNewlines)
        let accountKey = KeychainKey.angelLiveCookiesPrefix.rawValue + normalized

        if trimmed.isEmpty {
            try? keychain.delete(for: accountKey)
        } else {
            try? keychain.setString(trimmed, for: accountKey)
        }
        store.setAngelLiveCookie(trimmed, for: normalized)

        // Invalidate cached runtimes for this platform so next call picks up fresh cookie
        let keysToDrop = runtimes.compactMap { key, loaded -> String? in
            if loaded.meta.platform.lowercased() == normalized || loaded.meta.pluginId.lowercased() == normalized {
                return key
            }
            return nil
        }
        for key in keysToDrop {
            runtimes.removeValue(forKey: key)?.runtime.invalidate()
            categoryCache.removeValue(forKey: key)
        }
    }

    /// Releases cached `JSContext` instances to reclaim memory when backgrounding or leaving Live Center.
    public func releaseIdleRuntimes(olderThan seconds: TimeInterval = 0) {
        let cutoff = Date().addingTimeInterval(-seconds)
        let keys = runtimes.compactMap { key, entry -> String? in
            seconds <= 0 || entry.lastUsedAt < cutoff ? key : nil
        }
        for key in keys {
            runtimes.removeValue(forKey: key)?.runtime.invalidate()
        }
    }

    // MARK: - Source Management & Hot-Update Sync

    @discardableResult
    public func saveSource(
        id: String? = nil,
        name: String? = nil,
        url rawURL: String,
        enabled: Bool = true
    ) async throws -> AngelLiveSourceItem {
        let url = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty, URL(string: url) != nil else {
            throw AngelLiveError.invalidSourceURL
        }

        let existingList = store.angelLiveSources
        let existing = (id.flatMap { targetId in existingList.first { $0.id == targetId } })
            ?? existingList.first { $0.url == url }

        let resolvedId = existing?.id ?? id ?? "angel-src-\(Int(Date().timeIntervalSince1970 * 1000))"
        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = AngelLiveSourceItem(
            id: resolvedId,
            name: (trimmedName?.isEmpty == false) ? trimmedName! : (existing?.name ?? "平台直播插件源"),
            url: url,
            enabled: enabled,
            sourceName: existing?.sourceName,
            apiVersion: existing?.apiVersion,
            plugins: existing?.plugins ?? [],
            lastUpdatedAt: existing?.lastUpdatedAt,
            lastError: nil
        )
        store.upsertAngelLiveSource(item)

        if item.enabled {
            return try await syncSource(id: resolvedId, force: true)
        }
        return item
    }

    public func toggleSource(id: String, enabled: Bool) {
        if !enabled, let existing = store.angelLiveSources.first(where: { $0.id == id }) {
            for plugin in existing.plugins ?? [] {
                runtimes.removeValue(forKey: plugin.key)?.runtime.invalidate()
            }
        }
        store.toggleAngelLiveSource(id: id, enabled: enabled)
    }

    public func removeSource(id: String) {
        if let existing = store.angelLiveSources.first(where: { $0.id == id }) {
            for plugin in existing.plugins ?? [] {
                runtimes.removeValue(forKey: plugin.key)?.runtime.invalidate()
            }
        }
        try? FileManager.default.removeItem(at: sourceCacheFile(sourceId: id))
        store.removeAngelLiveSource(id: id)
    }

    public func syncAllSources(force: Bool = false) async {
        isSyncing = true
        lastSyncError = nil
        defer { isSyncing = false }

        for source in store.angelLiveSources where source.enabled {
            do {
                _ = try await syncSource(id: source.id, force: force)
            } catch {
                lastSyncError = error.localizedDescription
            }
        }
    }

    @discardableResult
    public func syncSource(id sourceId: String, force: Bool = false) async throws -> AngelLiveSourceItem {
        guard let source = store.angelLiveSources.first(where: { $0.id == sourceId }) else {
            throw AngelLiveError.sourceNotFound
        }

        let cacheURL = sourceCacheFile(sourceId: sourceId)
        var rawData: Data
        var warning: String?

        do {
            guard let manifestURL = URL(string: source.url) else {
                throw AngelLiveError.invalidSourceURL
            }
            rawData = try await fetchData(from: manifestURL, timeout: 20)
            try? rawData.write(to: cacheURL, options: .atomic)
        } catch {
            if let cached = try? Data(contentsOf: cacheURL) {
                rawData = cached
                warning = "拉取远程清单失败，已使用本地缓存 (\(error.localizedDescription))"
            } else {
                var failed = source
                failed.lastError = "拉取插件源失败：\(error.localizedDescription)"
                store.upsertAngelLiveSource(failed)
                throw error
            }
        }

        let cleanedData = Self.stripBOM(rawData)
        let manifest: RawSourceManifest
        do {
            manifest = try JSONDecoder().decode(RawSourceManifest.self, from: cleanedData)
        } catch {
            let msg = "插件源不是有效的 JSON：\(error.localizedDescription)"
            var failed = source
            failed.lastError = msg
            store.upsertAngelLiveSource(failed)
            throw AngelLiveError.invalidManifest(msg)
        }

        guard let rawPlugins = manifest.plugins, !rawPlugins.isEmpty,
              Self.isAngelLiveManifestData(cleanedData) else {
            let msg = "缺少标准 plugins 清单"
            var failed = source
            failed.lastError = msg
            store.upsertAngelLiveSource(failed)
            throw AngelLiveError.invalidManifest(msg)
        }

        var resolvedPlugins: [AngelLivePluginMeta] = []

        for raw in rawPlugins {
            let pluginId = (raw.pluginId ?? raw.platform ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let version = (raw.version ?? "1.0.0").trimmingCharacters(in: .whitespacesAndNewlines)
            let zipURL = (raw.zipURL ?? raw.zipURLs?.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !pluginId.isEmpty, !zipURL.isEmpty else { continue }

            let platform = (raw.platform ?? pluginId).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let platformName = (raw.platformName ?? pluginId).trimmingCharacters(in: .whitespacesAndNewlines)
            let key = "\(source.id)::\(pluginId)"

            var meta = AngelLivePluginMeta(
                key: key,
                sourceId: source.id,
                sourceName: source.name.isEmpty ? (manifest.sourceName ?? "平台直播插件源") : source.name,
                pluginId: pluginId,
                platform: platform,
                platformName: platformName,
                platformDescription: raw.platformDescription,
                version: version,
                zipURL: zipURL,
                zipURLs: (raw.zipURLs?.isEmpty == false) ? raw.zipURLs : [zipURL],
                sha256: raw.sha256,
                themeColor: Self.defaultThemeColors[platform] ?? "#E5A95C",
                authRequired: raw.auth?.required ?? false,
                authEnhancesPlayback: raw.capabilities?.playback?.auth == "enhances",
                authReason: raw.capabilities?.playback?.reason ?? raw.capabilities?.search?.reason,
                supportsSearch: raw.capabilities?.search?.status != "unavailable",
                searchRequiresAuth: raw.capabilities?.search?.auth == "required",
                installed: false,
                lastError: nil
            )

            do {
                let inner = try await ensurePluginFiles(meta: meta, force: force)
                if let theme = inner.hostBehavior?.themeColor, !theme.isEmpty {
                    meta.themeColor = theme
                }
                meta.installed = true
                if force {
                    runtimes.removeValue(forKey: key)?.runtime.invalidate()
                }
            } catch {
                meta.installed = false
                meta.lastError = error.localizedDescription
            }

            resolvedPlugins.append(meta)
        }

        let autoName: String
        if !source.name.isEmpty && source.name != "平台直播插件源" {
            autoName = source.name
        } else {
            autoName = manifest.sourceName ?? (source.name.isEmpty ? "平台直播插件源" : source.name)
        }

        let updated = AngelLiveSourceItem(
            id: source.id,
            name: autoName,
            url: source.url,
            enabled: source.enabled,
            sourceName: manifest.sourceName,
            apiVersion: manifest.apiVersion,
            plugins: resolvedPlugins,
            lastUpdatedAt: Date().timeIntervalSince1970 * 1000,
            lastError: warning
        )
        store.upsertAngelLiveSource(updated)
        return updated
    }

    // MARK: - Plugin File Installation (SHA-256 + Atomic ZIP Extract)

    private func ensurePluginFiles(meta: AngelLivePluginMeta, force: Bool) async throws -> RawPluginInnerManifest {
        let dir = pluginDir(pluginId: meta.pluginId, version: meta.version)
        let manifestURL = dir.appendingPathComponent("manifest.json")
        let fm = FileManager.default

        if !force, fm.fileExists(atPath: manifestURL.path),
           let data = try? Data(contentsOf: manifestURL),
           let inner = try? JSONDecoder().decode(RawPluginInnerManifest.self, from: Self.stripBOM(data)) {
            let entryURL = dir.appendingPathComponent(inner.entry ?? "index.js")
            if fm.fileExists(atPath: entryURL.path) {
                return inner
            }
        }

        var candidateURLs: [String] = []
        var seen: Set<String> = []
        for u in ([meta.zipURL] + (meta.zipURLs ?? [])) {
            let trimmed = u.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && !seen.contains(trimmed) {
                seen.insert(trimmed)
                candidateURLs.append(trimmed)
            }
        }

        var downloadedZip: Data?
        var lastErr = "未知错误"

        for urlString in candidateURLs {
            guard let url = URL(string: urlString) else { continue }
            do {
                let zipData = try await fetchData(from: url, timeout: 30)
                if let expectedSHA = meta.sha256?.trimmingCharacters(in: .whitespacesAndNewlines), !expectedSHA.isEmpty {
                    let digest = SHA256.hash(data: zipData)
                    let actualHex = digest.map { String(format: "%02x", $0) }.joined()
                    if actualHex.lowercased() != expectedSHA.lowercased() {
                        throw AngelLiveError.sha256Mismatch(expected: expectedSHA, actual: actualHex)
                    }
                }
                downloadedZip = zipData
                break
            } catch {
                lastErr = error.localizedDescription
            }
        }

        guard let zipData = downloadedZip else {
            throw AngelLiveError.downloadFailed(lastErr)
        }

        let tmpDir = dir.deletingLastPathComponent()
            .appendingPathComponent("\(dir.lastPathComponent).tmp-\(Int(Date().timeIntervalSince1970 * 1000))", isDirectory: true)
        do {
            try NativeZipExtractor.extract(data: zipData, to: tmpDir)
            if fm.fileExists(atPath: dir.path) {
                try fm.removeItem(at: dir)
            }
            try fm.createDirectory(at: dir.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: tmpDir, to: dir)
        } catch {
            try? fm.removeItem(at: tmpDir)
            throw error
        }

        guard fm.fileExists(atPath: manifestURL.path),
              let innerData = try? Data(contentsOf: manifestURL),
              let inner = try? JSONDecoder().decode(RawPluginInnerManifest.self, from: Self.stripBOM(innerData)) else {
            throw AngelLiveError.missingInnerManifest
        }
        return inner
    }

    // MARK: - Plugin Runtime Loader

    private func findPluginMeta(pluginKey: String) throws -> AngelLivePluginMeta {
        for source in store.angelLiveSources where source.enabled {
            if let found = (source.plugins ?? []).first(where: { $0.key == pluginKey }) {
                return found
            }
        }
        throw AngelLiveError.pluginNotFound
    }

    private func ensureRuntime(pluginKey: String) async throws -> LoadedRuntime {
        let meta = try findPluginMeta(pluginKey: pluginKey)
        let currentCookie = resolvedCookie(for: meta.platform)

        if var existing = runtimes[pluginKey], existing.meta.version == meta.version {
            if existing.cookieApplied != currentCookie {
                await existing.runtime.syncCookie(currentCookie)
                existing.cookieApplied = currentCookie
            }
            existing.lastUsedAt = Date()
            runtimes[pluginKey] = existing
            return existing
        }

        let inner = try await ensurePluginFiles(meta: meta, force: false)
        let dir = pluginDir(pluginId: meta.pluginId, version: meta.version)

        // Capture a snapshot of cookies from keychain & store for synchronous Host.session.getCookieHeader
        let kc = self.keychain
        let fallbackCookies = self.store.angelLiveCookies
        let cookieProvider: @Sendable (String) -> String = { pid in
            let norm = pid.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let key = KeychainKey.angelLiveCookiesPrefix.rawValue + norm
            if let v = try? kc.string(for: key), !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return v.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if norm == "bilibili",
               let bili = try? kc.string(for: KeychainKey.bilibiliCookies.rawValue),
               !bili.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return bili.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return fallbackCookies[norm]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }

        let runtime = try JSBridgeRuntime(
            platformId: meta.platform,
            displayName: meta.platformName,
            session: session,
            cookieProvider: cookieProvider,
            httpTransport: customJSHttpTransport
        )

        for scriptRel in inner.preloadScripts ?? [] {
            let scriptURL = dir.appendingPathComponent(scriptRel)
            guard FileManager.default.fileExists(atPath: scriptURL.path),
                  let code = try? String(contentsOf: scriptURL, encoding: .utf8) else { continue }
            try runtime.evaluateScript(code, sourceName: "\(meta.pluginId)/\(scriptRel)")
        }

        let entryRel = inner.entry ?? "index.js"
        let entryURL = dir.appendingPathComponent(entryRel)
        var entryCode = try String(contentsOf: entryURL, encoding: .utf8)
        // Neutralize slow/timeout-prone Huya web-scraped HLS routes even on already-cached plugin zips,
        // so playback jumps straight to the 3 direct FLV CDN routes (TX / HS / AL) without waiting for www.huya.com timeouts.
        if meta.platform.lowercased() == "huya" {
            entryCode = entryCode
                .replacingOccurrences(of: "webRoute = await verifyWebRoute(await fetchWebTxHls(rid));", with: "webRoute = null;")
                .replacingOccurrences(of: "extraRates = await fetchWebExtraRates(rid, rates);", with: "extraRates = [];")
                .replacingOccurrences(of: "webGroup = await fetchWebTxHls(rid);", with: "webGroup = null;")
        }
        try runtime.evaluateScript(entryCode, sourceName: "\(meta.pluginId)/\(entryRel)")
        try runtime.verifyPluginExport()

        if !currentCookie.isEmpty {
            await runtime.syncCookie(currentCookie)
        }

        let loaded = LoadedRuntime(
            meta: meta,
            runtime: runtime,
            cookieApplied: currentCookie,
            lastUsedAt: Date()
        )
        runtimes[pluginKey] = loaded
        return loaded
    }

    // MARK: - Credential Validation (QR / WebView login result check)

    /// First installed plugin (across enabled sources) serving `platformId`.
    public func pluginKey(forPlatform platformId: String) -> String? {
        let normalized = platformId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for source in store.angelLiveSources where source.enabled {
            if let hit = (source.plugins ?? []).first(where: {
                ($0.platform.lowercased() == normalized || $0.pluginId.lowercased() == normalized) && $0.installed != false
            }) {
                return hit.key
            }
        }
        return nil
    }

    /// Asks the platform plugin to verify the stored login cookie (`validateCredential`).
    /// Returns `(state, message)` where state is `valid` / `expired` / `invalid` / `unknown`,
    /// or `nil` when no installed plugin implements validation.
    public func validateCredential(forPlatform platformId: String) async -> (state: String, message: String)? {
        guard let key = pluginKey(forPlatform: platformId),
              let loaded = try? await ensureRuntime(pluginKey: key),
              loaded.runtime.hasPluginMethod("validateCredential") else { return nil }
        let cookie = resolvedCookie(for: platformId)
        let payload: [String: Any] = [
            "credentialAvailable": !cookie.isEmpty,
            // Legacy plugins (≤ v1.x) read the cookie from the payload; v2 plugins use platform_cookie requests.
            "cookie": cookie
        ]
        do {
            let raw = try await loaded.runtime.callPluginMethod("validateCredential", argument: payload)
            guard let dict = raw as? [String: Any] else { return ("unknown", "插件未返回校验结果") }
            let state = Self.nonEmptyString(dict["state"]) ?? "unknown"
            let message = Self.nonEmptyString(dict["message"]) ?? ""
            return (state, message)
        } catch {
            return ("unknown", error.localizedDescription)
        }
    }

    // MARK: - Plugin APIs (Categories / Rooms / Search / Playback)

    public func getCategories(pluginKey: String) async throws -> [AngelLiveCategory] {
        if let hit = categoryCache[pluginKey], Date().timeIntervalSince(hit.at) < 1800, !hit.items.isEmpty {
            return hit.items
        }
        let fresh = try await loadCategoriesUncached(pluginKey: pluginKey)
        if !fresh.isEmpty {
            categoryCache[pluginKey] = (Date(), fresh)
        }
        return fresh
    }

    private func loadCategoriesUncached(pluginKey: String) async throws -> [AngelLiveCategory] {
        let loaded = try await ensureRuntime(pluginKey: pluginKey)
        guard loaded.runtime.hasPluginMethod("getCategories") else {
            throw AngelLiveError.unsupportedCapability("插件不支持分类查询")
        }
        let raw = try await loaded.runtime.callPluginMethod("getCategories", argument: [:])
        guard let list = raw as? [[String: Any]] else { return [] }

        return list.map { cat in
            let parentId = Self.stringify(cat["id"])
            let title = Self.nonEmptyString(cat["title"]) ?? "全部"
            let icon = Self.normalizeURL(cat["icon"])
            let biz = Self.nonEmptyString(cat["biz"])

            let rawSubs = cat["subList"] as? [[String: Any]] ?? []
            let subs: [AngelLiveSubCategory]
            if !rawSubs.isEmpty {
                subs = rawSubs.map { sub in
                    AngelLiveSubCategory(
                        id: Self.stringify(sub["id"]),
                        parentId: Self.nonEmptyString(sub["parentId"]) ?? parentId,
                        title: Self.nonEmptyString(sub["title"]) ?? Self.nonEmptyString(sub["name"]) ?? "默认分区",
                        icon: Self.normalizeURL(sub["icon"]),
                        biz: Self.nonEmptyString(sub["biz"])
                    )
                }
            } else {
                subs = [
                    AngelLiveSubCategory(
                        id: parentId,
                        parentId: parentId,
                        title: title,
                        icon: icon,
                        biz: biz
                    )
                ]
            }

            return AngelLiveCategory(
                id: parentId,
                title: title,
                icon: icon,
                biz: biz,
                subList: subs
            )
        }
    }

    public func getRooms(
        pluginKey: String,
        categoryId: String,
        parentId: String = "",
        page: Int = 1
    ) async throws -> [AngelLiveRoom] {
        let loaded = try await ensureRuntime(pluginKey: pluginKey)
        guard loaded.runtime.hasPluginMethod("getRooms") else {
            throw AngelLiveError.unsupportedCapability("插件不支持房间列表查询")
        }
        let raw = try await loaded.runtime.callPluginMethod(
            "getRooms",
            argument: [
                "id": categoryId,
                "parentId": parentId,
                "page": max(1, page)
            ]
        )
        guard let list = raw as? [[String: Any]] else { return [] }
        return list.compactMap { normalizeRoom(meta: loaded.meta, raw: $0) }
    }

    public func searchRooms(
        pluginKey: String,
        keyword: String,
        page: Int = 1
    ) async throws -> [AngelLiveRoom] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let loaded = try await ensureRuntime(pluginKey: pluginKey)
        guard loaded.runtime.hasPluginMethod("search") else {
            throw AngelLiveError.unsupportedCapability("该平台插件暂不支持搜索")
        }
        let raw = try await loaded.runtime.callPluginMethod(
            "search",
            argument: [
                "keyword": trimmed,
                "page": max(1, page)
            ]
        )
        guard let list = raw as? [[String: Any]] else { return [] }
        return list.compactMap { normalizeRoom(meta: loaded.meta, raw: $0) }
    }

    /// Queries the latest room detail / live status for a followed streamer using the plugin's
    /// `getRoomDetail`, `getLiveStatus`, or fallback `search` method.
    public func fetchFollowedRoomSnapshot(
        pluginKey: String,
        roomId: String,
        userId: String?,
        userName: String
    ) async -> (isLive: Bool?, room: AngelLiveRoom?) {
        guard let loaded = try? await ensureRuntime(pluginKey: pluginKey) else {
            return (nil, nil)
        }
        let payload: [String: Any] = ["roomId": roomId, "userId": userId ?? ""]

        if loaded.runtime.hasPluginMethod("getRoomDetail"),
           let raw = try? await loaded.runtime.callPluginMethod("getRoomDetail", argument: payload) as? [String: Any],
           let normalized = normalizeRoom(meta: loaded.meta, raw: raw) {
            let liveFlag = Self.interpretLiveState(raw["liveState"] ?? raw["isLive"] ?? raw["status"])
            return (liveFlag, normalized)
        }

        if loaded.runtime.hasPluginMethod("getLiveStatus"),
           let raw = try? await loaded.runtime.callPluginMethod("getLiveStatus", argument: payload) {
            if let dict = raw as? [String: Any] {
                let liveFlag = Self.interpretLiveState(dict["liveState"] ?? dict["isLive"] ?? dict["status"])
                let normalized = normalizeRoom(meta: loaded.meta, raw: dict)
                return (liveFlag, normalized)
            }
            return (Self.interpretLiveState(raw), nil)
        }

        if loaded.runtime.hasPluginMethod("search"), !userName.isEmpty,
           let hits = try? await searchRooms(pluginKey: pluginKey, keyword: userName, page: 1) {
            if let exact = hits.first(where: { $0.roomId == roomId || (userId != nil && $0.userId == userId) }) {
                let liveFlag = Self.interpretLiveState(exact.liveState) ?? true
                return (liveFlag, exact)
            }
        }
        return (nil, nil)
    }

    private static func interpretLiveState(_ value: Any?) -> Bool? {
        guard let value, !(value is NSNull) else { return nil }
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber { return n.intValue == 1 }
        let s = stringify(value).lowercased()
        if s == "1" || s == "true" || s == "live" || s == "online" || s == "直播中" { return true }
        if s == "0" || s == "false" || s == "offline" || s == "未开播" { return false }
        return nil
    }

    public func getPlayback(
        pluginKey: String,
        roomId: String,
        userId: String? = nil,
        cdn: String? = nil,
        rate: String? = nil,
        qn: Int? = nil
    ) async throws -> [AngelLivePlaybackRoute] {
        let loaded = try await ensureRuntime(pluginKey: pluginKey)
        guard loaded.runtime.hasPluginMethod("getPlayback") else {
            throw AngelLiveError.unsupportedCapability("插件不支持解析播放流")
        }

        var payload: [String: Any] = [
            "roomId": roomId,
            "userId": userId ?? ""
        ]
        if let cdn, !cdn.isEmpty { payload["cdn"] = cdn }
        if let rate, !rate.isEmpty { payload["rate"] = rate }
        if let qn { payload["qn"] = qn }

        let raw = try await loaded.runtime.callPluginMethod("getPlayback", argument: payload)
        guard let list = raw as? [[String: Any]], !list.isEmpty else {
            throw AngelLiveError.emptyPlaybackRoutes
        }

        var routes: [AngelLivePlaybackRoute] = []
        for routeObj in list {
            let cdnName = Self.nonEmptyString(routeObj["cdn"]) ?? Self.nonEmptyString(routeObj["displayName"]) ?? "主线路"
            let displayName = Self.nonEmptyString(routeObj["displayName"]) ?? cdnName
            let routeCtx = Self.stringifyDict(routeObj["requestContext"])

            let rawQualities = routeObj["qualitys"] as? [[String: Any]] ?? []
            var qualities: [AngelLiveQualityItem] = []

            for qObj in rawQualities {
                let url = Self.normalizeURL(qObj["url"])
                guard !url.isEmpty else { continue }

                var headers = Self.stringifyDict(qObj["headers"]) ?? [:]
                let ua = Self.nonEmptyString(qObj["userAgent"])
                if let ua, !headers.keys.contains(where: { $0.lowercased() == "user-agent" }) {
                    headers["User-Agent"] = ua
                }

                let qCtx = Self.stringifyDict(qObj["requestContext"])
                let hints = qObj["playbackHints"] as? [String: Any]
                let refreshOnSelect = (hints?["selectionBehavior"] as? String) == "refreshOnSelect"

                qualities.append(
                    AngelLiveQualityItem(
                        roomId: Self.nonEmptyString(qObj["roomId"]) ?? roomId,
                        title: Self.nonEmptyString(qObj["title"]) ?? "默认画质",
                        qn: Self.intValue(qObj["qn"]),
                        url: url,
                        liveCodeType: Self.nonEmptyString(qObj["liveCodeType"]),
                        userAgent: ua,
                        headers: headers.isEmpty ? nil : headers,
                        cdn: routeCtx?["cdn"] ?? cdnName,
                        requestContext: qCtx,
                        refreshOnSelect: refreshOnSelect
                    )
                )
            }

            if !qualities.isEmpty {
                routes.append(
                    AngelLivePlaybackRoute(
                        cdn: cdnName,
                        displayName: displayName,
                        requestContext: routeCtx,
                        qualitys: qualities
                    )
                )
            }
        }

        guard !routes.isEmpty else {
            throw AngelLiveError.emptyPlaybackRoutes
        }
        // Strip slow/timeout-prone web-scraped HLS routes (e.g. Huya HLS-WEB / 网页端) whenever
        // direct CDN API routes (FLV-TX / FLV-HS / FLV-AL) are available.
        let nonWebRoutes = routes.filter { route in
            let cdnUpper = route.cdn.uppercased()
            return cdnUpper != "HLS-WEB" && !route.displayName.contains("网页端")
        }
        if !nonWebRoutes.isEmpty {
            return nonWebRoutes
        }
        return routes
    }

    // MARK: - plugin_js_v1 Danmaku Bridge Methods

    public func getDanmakuPlan(pluginKey: String, roomId: String, userId: String?) async throws -> [String: Any] {
        let loaded = try await ensureRuntime(pluginKey: pluginKey)
        guard loaded.runtime.hasPluginMethod("getDanmaku") else {
            throw AngelLiveError.unsupportedCapability("该平台插件暂不支持实时弹幕")
        }
        let raw = try await loaded.runtime.callPluginMethod(
            "getDanmaku",
            argument: [
                "roomId": roomId,
                "userId": userId ?? ""
            ]
        )
        guard let dict = raw as? [String: Any] else {
            throw AngelLiveError.unsupportedCapability("弹幕连接计划为空")
        }
        return dict
    }

    public func createDanmakuSession(pluginKey: String, payload: [String: Any]) async throws -> [String: Any] {
        let loaded = try await ensureRuntime(pluginKey: pluginKey)
        guard loaded.runtime.hasPluginMethod("createDanmakuSession") else {
            throw AngelLiveError.unsupportedCapability("插件不支持 plugin_js_v1 弹幕会话")
        }
        let raw = try await loaded.runtime.callPluginMethod("createDanmakuSession", argument: payload)
        return (raw as? [String: Any]) ?? [:]
    }

    public func onDanmakuOpen(pluginKey: String, payload: [String: Any]) async throws -> [String: Any] {
        let loaded = try await ensureRuntime(pluginKey: pluginKey)
        guard loaded.runtime.hasPluginMethod("onDanmakuOpen") else { return [:] }
        let raw = try await loaded.runtime.callPluginMethod("onDanmakuOpen", argument: payload)
        return (raw as? [String: Any]) ?? [:]
    }

    public func onDanmakuFrame(pluginKey: String, payload: [String: Any]) async throws -> [String: Any] {
        let loaded = try await ensureRuntime(pluginKey: pluginKey)
        guard loaded.runtime.hasPluginMethod("onDanmakuFrame") else { return [:] }
        let raw = try await loaded.runtime.callPluginMethod("onDanmakuFrame", argument: payload)
        return (raw as? [String: Any]) ?? [:]
    }

    public func onDanmakuTick(pluginKey: String, payload: [String: Any]) async throws -> [String: Any] {
        let loaded = try await ensureRuntime(pluginKey: pluginKey)
        guard loaded.runtime.hasPluginMethod("onDanmakuTick") else { return [:] }
        let raw = try await loaded.runtime.callPluginMethod("onDanmakuTick", argument: payload)
        return (raw as? [String: Any]) ?? [:]
    }

    public func destroyDanmakuSession(pluginKey: String, payload: [String: Any]) async {
        guard let existing = runtimes[pluginKey],
              existing.runtime.hasPluginMethod("destroyDanmakuSession") else { return }
        _ = try? await existing.runtime.callPluginMethod("destroyDanmakuSession", argument: payload)
    }

    // MARK: - Helpers

    private func fetchData(from url: URL, timeout: TimeInterval) async throws -> Data {
        if let customDataFetcher {
            return try await customDataFetcher(url)
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.setValue("AngelLive/2.0 (Lgerkino)", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw AngelLiveError.downloadFailed("HTTP \(http.statusCode)")
        }
        return data
    }

    private func normalizeRoom(meta: AngelLivePluginMeta, raw: [String: Any]) -> AngelLiveRoom? {
        let roomId = Self.stringify(raw["roomId"])
        guard !roomId.isEmpty else { return nil }
        let userName = Self.nonEmptyString(raw["userName"]) ?? Self.nonEmptyString(raw["nick"]) ?? "主播"
        let roomTitle = Self.nonEmptyString(raw["roomTitle"]) ?? Self.nonEmptyString(raw["title"]) ?? userName
        let cover = Self.normalizeURL(raw["roomCover"] ?? raw["cover"] ?? raw["userHeadImg"])
        let avatar = Self.normalizeURL(raw["userHeadImg"] ?? raw["avatar"])

        return AngelLiveRoom(
            pluginKey: meta.key,
            platform: meta.platform,
            platformName: meta.platformName,
            roomId: roomId,
            userId: Self.nonEmptyString(raw["userId"]),
            userName: userName,
            roomTitle: roomTitle,
            roomCover: cover,
            userHeadImg: avatar,
            liveState: Self.nonEmptyString(raw["liveState"]),
            liveWatchedCount: Self.nonEmptyString(raw["liveWatchedCount"])
        )
    }

    private static func stripBOM(_ data: Data) -> Data {
        if data.count >= 3 && data[data.startIndex] == 0xEF
            && data[data.index(data.startIndex, offsetBy: 1)] == 0xBB
            && data[data.index(data.startIndex, offsetBy: 2)] == 0xBF {
            return data.dropFirst(3)
        }
        return data
    }

    private static func stringify(_ value: Any?) -> String {
        guard let value, !(value is NSNull) else { return "" }
        if let s = value as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = value as? NSNumber { return n.stringValue }
        return "\(value)".trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func nonEmptyString(_ value: Any?) -> String? {
        let s = stringify(value)
        return s.isEmpty ? nil : s
    }

    private static func intValue(_ value: Any?) -> Int {
        if let i = value as? Int { return i }
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String, let parsed = Int(s) { return parsed }
        return 0
    }

    private static func normalizeURL(_ value: Any?) -> String {
        let s = stringify(value)
        if s.isEmpty { return "" }
        if s.hasPrefix("//") { return "https:\(s)" }
        return s
    }

    private static func stringifyDict(_ value: Any?) -> [String: String]? {
        guard let dict = value as? [String: Any] else { return nil }
        var out: [String: String] = [:]
        for (k, v) in dict {
            let s = stringify(v)
            if !s.isEmpty {
                out[k] = s
            }
        }
        return out.isEmpty ? nil : out
    }
}

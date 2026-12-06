import Foundation

public enum WebDAVError: Error, LocalizedError, Equatable {
    case notConfigured
    case invalidURL
    case authenticationFailed
    case serverError(Int, String)
    case networkError(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "请先填写 WebDAV 服务器地址与账号"
        case .invalidURL:
            return "WebDAV 服务器地址或远程路径格式无效"
        case .authenticationFailed:
            return "WebDAV 认证失败（401/403），请检查账号与应用专用密码"
        case .serverError(let code, let detail):
            return "WebDAV 服务端异常 (HTTP \(code)\(detail.isEmpty ? "" : " · \(detail)"))"
        case .networkError(let msg):
            return "网络连接失败：\(msg)"
        }
    }
}

public enum SyncDirectionMode: String, CaseIterable, Hashable, Sendable {
    case bidirectionalMerge
    case pushOverwriteRemote
    case pullOverwriteLocal

    public var displayTitle: String {
        switch self {
        case .bidirectionalMerge: return "双向智能合并"
        case .pushOverwriteRemote: return "上传覆盖远端"
        case .pullOverwriteLocal: return "拉取覆盖本机"
        }
    }
}

public struct WebDAVSyncReport: Equatable, Sendable {
    public let pulledRemote: Bool
    public let pushedMerged: Bool
    public let historyCount: Int
    public let favoritesCount: Int
    public let subscriptionsCount: Int
    public let syncedAt: Date
    public let mode: SyncDirectionMode

    public init(
        pulledRemote: Bool,
        pushedMerged: Bool,
        historyCount: Int,
        favoritesCount: Int,
        subscriptionsCount: Int,
        syncedAt: Date,
        mode: SyncDirectionMode = .bidirectionalMerge
    ) {
        self.pulledRemote = pulledRemote
        self.pushedMerged = pushedMerged
        self.historyCount = historyCount
        self.favoritesCount = favoritesCount
        self.subscriptionsCount = subscriptionsCount
        self.syncedAt = syncedAt
        self.mode = mode
    }

    public var summaryText: String {
        let action: String
        switch mode {
        case .bidirectionalMerge:
            action = pulledRemote ? "双向合并同步" : "首次云端备份"
        case .pushOverwriteRemote:
            action = "以本机覆盖云端"
        case .pullOverwriteLocal:
            action = pulledRemote ? "从云端拉取覆盖" : "云端暂无备份"
        }
        return "\(action)成功 · \(subscriptionsCount) 订阅 · \(historyCount) 历史 · \(favoritesCount) 收藏"
    }
}

/// Pure Swift URLSession WebDAV sync engine (Nutstore 坚果云 / Alist / Nextcloud / Synology NAS).
/// Stores credentials strictly in `KeychainStore` (zero paid entitlements required).
public final class WebDAVSyncService: @unchecked Sendable {
    private let session: URLSession
    private let keychain: KeychainStore

    public init(session: URLSession = .shared, keychain: KeychainStore = KeychainStore()) {
        self.session = session
        self.keychain = keychain
    }

    // MARK: - Keychain Password Management

    public func savePassword(_ password: String) throws {
        let trimmed = password.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try keychain.delete(for: KeychainKey.webdavPassword.rawValue)
        } else {
            try keychain.setString(trimmed, for: KeychainKey.webdavPassword.rawValue)
        }
    }

    public func loadPassword() -> String {
        (try? keychain.string(for: KeychainKey.webdavPassword.rawValue)) ?? ""
    }

    // MARK: - URL Construction & Auth Header

    public static func buildRemoteFileURL(serverURL: String, remotePath: String) throws -> URL {
        let trimmedBase = serverURL
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmedBase.isEmpty, let baseURL = URL(string: trimmedBase),
              let scheme = baseURL.scheme?.lowercased(), (scheme == "http" || scheme == "https") else {
            throw WebDAVError.invalidURL
        }

        let cleanPath = remotePath
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleanPath.isEmpty else {
            throw WebDAVError.invalidURL
        }

        var url = baseURL
        for segment in cleanPath.split(separator: "/") {
            url.appendPathComponent(String(segment), isDirectory: false)
        }
        return url
    }

    public static func makeBasicAuthHeader(username: String, password: String) -> String {
        let raw = "\(username):\(password)"
        let encoded = Data(raw.utf8).base64EncodedString()
        return "Basic \(encoded)"
    }

    // MARK: - Connection Test

    public func testConnection(config: WebDAVConfig, passwordOverride: String? = nil) async throws {
        guard config.isConfigured else { throw WebDAVError.notConfigured }
        let password = passwordOverride ?? loadPassword()
        let baseTrimmed = config.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: baseTrimmed) else { throw WebDAVError.invalidURL }

        var req = URLRequest(url: url, timeoutInterval: 12)
        req.httpMethod = "PROPFIND"
        req.setValue("0", forHTTPHeaderField: "Depth")
        req.setValue(Self.makeBasicAuthHeader(username: config.username, password: password), forHTTPHeaderField: "Authorization")
        req.setValue("Lgerkino/1.0", forHTTPHeaderField: "User-Agent")

        let (_, resp): (Data, URLResponse)
        do {
            (_, resp) = try await session.data(for: req)
        } catch {
            throw WebDAVError.networkError(error.localizedDescription)
        }

        guard let http = resp as? HTTPURLResponse else {
            throw WebDAVError.networkError("无效的 HTTP 响应")
        }

        if http.statusCode == 401 || http.statusCode == 403 {
            throw WebDAVError.authenticationFailed
        }
        // WebDAV PROPFIND normally returns 207 Multi-Status (or 200 OK)
        guard (200..<300).contains(http.statusCode) || http.statusCode == 207 else {
            throw WebDAVError.serverError(http.statusCode, HTTPURLResponse.localizedString(forStatusCode: http.statusCode))
        }
    }

    // MARK: - Nutstore (坚果云) Root Folder Resolution

    /// 坚果云 WebDAV 根目录 (`/dav/`) 只允许访问已有「同步文件夹」，不允许直接新建顶层文件夹，
    /// 因此把文件直接写到 `/dav/Lgerkino/...` 会得到 HTTP 404。
    public static func isNutstoreRoot(serverURL: String) -> Bool {
        let trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let host = url.host?.lowercased(), host.contains("jianguoyun.com") else {
            return false
        }
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return path.isEmpty || path.lowercased() == "dav"
    }

    /// Extracts first-level collection names from a `PROPFIND Depth:1` multistatus body.
    public static func parseCollectionNames(from data: Data, basePath: String) -> [String] {
        guard let xml = String(data: data, encoding: .utf8),
              let regex = try? NSRegularExpression(
                pattern: "<(?:[A-Za-z0-9_]+:)?href[^>]*>\\s*([^<]+?)\\s*</(?:[A-Za-z0-9_]+:)?href>",
                options: [.caseInsensitive]
              ) else {
            return []
        }
        let ns = xml as NSString
        let baseDecoded = (basePath.removingPercentEncoding ?? basePath)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var names: [String] = []
        for match in regex.matches(in: xml, range: NSRange(location: 0, length: ns.length)) {
            let raw = ns.substring(with: match.range(at: 1))
            guard raw.hasSuffix("/") else { continue } // only collections end with a slash
            let path = URLComponents(string: raw)?.path ?? raw
            let decoded = (path.removingPercentEncoding ?? path)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            var relative = decoded
            if !baseDecoded.isEmpty {
                if decoded == baseDecoded { continue }
                guard decoded.hasPrefix(baseDecoded + "/") else { continue }
                relative = String(decoded.dropFirst(baseDecoded.count + 1))
            }
            guard !relative.isEmpty, !relative.contains("/"), !names.contains(relative) else { continue }
            names.append(relative)
        }
        return names
    }

    /// Picks the root sync folder that must be prefixed to `remotePath` (nil = path already valid).
    public static func chooseRootFolder(remotePath: String, collections: [String]) -> String? {
        let first = remotePath
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .split(separator: "/")
            .first.map(String.init) ?? ""
        if collections.contains(first) { return nil }
        if collections.contains("我的坚果云") { return "我的坚果云" }
        return collections.first
    }

    /// Returns the remote path that is actually writable for this server (auto-prefixes a Nutstore sync folder).
    public func resolveRemotePath(config: WebDAVConfig, password: String) async throws -> String {
        let original = config.remotePath
        guard Self.isNutstoreRoot(serverURL: config.serverURL),
              let baseURL = URL(string: config.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return original
        }
        var req = URLRequest(url: baseURL, timeoutInterval: 12)
        req.httpMethod = "PROPFIND"
        req.setValue("1", forHTTPHeaderField: "Depth")
        req.setValue(Self.makeBasicAuthHeader(username: config.username, password: password), forHTTPHeaderField: "Authorization")
        req.setValue("Lgerkino/1.0", forHTTPHeaderField: "User-Agent")

        let (data, resp): (Data, URLResponse)
        do {
            (data, resp) = try await session.data(for: req)
        } catch {
            throw WebDAVError.networkError(error.localizedDescription)
        }
        guard let http = resp as? HTTPURLResponse else { return original }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw WebDAVError.authenticationFailed
        }
        guard http.statusCode == 207 || (200..<300).contains(http.statusCode) else { return original }

        let collections = Self.parseCollectionNames(from: data, basePath: baseURL.path)
        guard let prefix = Self.chooseRootFolder(remotePath: original, collections: collections) else {
            return original
        }
        let tail = original
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return "/\(prefix)/\(tail)"
    }

    private func effectiveConfig(_ config: WebDAVConfig, password: String) async throws -> WebDAVConfig {
        var cfg = config
        cfg.remotePath = try await resolveRemotePath(config: config, password: password)
        return cfg
    }

    // MARK: - Remote Directory Creation (MKCOL)

    public func ensureParentDirectories(config: WebDAVConfig, password: String) async throws {
        let trimmedBase = config.serverURL
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let baseURL = URL(string: trimmedBase) else { throw WebDAVError.invalidURL }

        let segments = config.remotePath
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .split(separator: "/")
            .map(String.init)
        guard segments.count > 1 else { return }

        var currentURL = baseURL
        for dirSegment in segments.dropLast() {
            currentURL.appendPathComponent(dirSegment, isDirectory: true)
            var req = URLRequest(url: currentURL, timeoutInterval: 10)
            req.httpMethod = "MKCOL"
            req.setValue(Self.makeBasicAuthHeader(username: config.username, password: password), forHTTPHeaderField: "Authorization")
            req.setValue("Lgerkino/1.0", forHTTPHeaderField: "User-Agent")

            if let (_, resp) = try? await session.data(for: req),
               let http = resp as? HTTPURLResponse {
                if http.statusCode == 401 || http.statusCode == 403 {
                    throw WebDAVError.authenticationFailed
                }
                // 201 Created, 405 Method Not Allowed (already exists), 301/409 are acceptable for existing dirs
            }
        }
    }

    // MARK: - Pull & Push

    public func pullDocument(config: WebDAVConfig, passwordOverride: String? = nil) async throws -> CinemaStoreDocument? {
        guard config.isConfigured else { throw WebDAVError.notConfigured }
        let password = passwordOverride ?? loadPassword()
        let config = try await effectiveConfig(config, password: password)
        let fileURL = try Self.buildRemoteFileURL(serverURL: config.serverURL, remotePath: config.remotePath)

        var req = URLRequest(url: fileURL, timeoutInterval: 18)
        req.httpMethod = "GET"
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue(Self.makeBasicAuthHeader(username: config.username, password: password), forHTTPHeaderField: "Authorization")
        req.setValue("Lgerkino/1.0", forHTTPHeaderField: "User-Agent")

        let (data, resp): (Data, URLResponse)
        do {
            (data, resp) = try await session.data(for: req)
        } catch {
            throw WebDAVError.networkError(error.localizedDescription)
        }

        guard let http = resp as? HTTPURLResponse else {
            throw WebDAVError.networkError("无效的 HTTP 响应")
        }
        if http.statusCode == 404 {
            return nil
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw WebDAVError.authenticationFailed
        }
        guard (200..<300).contains(http.statusCode) else {
            throw WebDAVError.serverError(http.statusCode, "拉取远端备份失败")
        }
        guard !data.isEmpty else { return nil }
        return try CinemaBackupCodec.decode(data: data)
    }

    public func pushDocument(
        _ document: CinemaStoreDocument,
        config: WebDAVConfig,
        passwordOverride: String? = nil
    ) async throws {
        guard config.isConfigured else { throw WebDAVError.notConfigured }
        let password = passwordOverride ?? loadPassword()
        let config = try await effectiveConfig(config, password: password)
        try await ensureParentDirectories(config: config, password: password)

        let fileURL = try Self.buildRemoteFileURL(serverURL: config.serverURL, remotePath: config.remotePath)
        let payload = try CinemaBackupCodec.encode(document)

        var req = URLRequest(url: fileURL, timeoutInterval: 20)
        req.httpMethod = "PUT"
        req.httpBody = payload
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.makeBasicAuthHeader(username: config.username, password: password), forHTTPHeaderField: "Authorization")
        req.setValue("Lgerkino/1.0", forHTTPHeaderField: "User-Agent")

        let (_, resp): (Data, URLResponse)
        do {
            (_, resp) = try await session.data(for: req)
        } catch {
            throw WebDAVError.networkError(error.localizedDescription)
        }

        guard let http = resp as? HTTPURLResponse else {
            throw WebDAVError.networkError("无效的 HTTP 响应")
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw WebDAVError.authenticationFailed
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = (http.statusCode == 404 || http.statusCode == 409)
                ? "远端目录不存在或无写入权限，坚果云请先在网页端创建同步文件夹"
                : "上传远端备份失败"
            throw WebDAVError.serverError(http.statusCode, detail)
        }
    }

    /// Full two-way merge sync: Pull remote -> conflict-free merge by `updatedAt` (with tombstones) -> Save locally -> Push merged snapshot.
    @MainActor
    public func syncBidirectional(
        store: LocalStore,
        passwordOverride: String? = nil
    ) async throws -> WebDAVSyncReport {
        try await sync(store: store, mode: .bidirectionalMerge, passwordOverride: passwordOverride)
    }

    @MainActor
    public func sync(
        store: LocalStore,
        mode: SyncDirectionMode,
        passwordOverride: String? = nil
    ) async throws -> WebDAVSyncReport {
        var config = store.webdavConfig
        let password = passwordOverride ?? loadPassword()
        let resolvedPath = try await resolveRemotePath(config: config, password: password)
        if resolvedPath != config.remotePath {
            config.remotePath = resolvedPath
            store.webdavConfig = config
        }

        let finalDoc: CinemaStoreDocument
        var pulledRemote = false
        var pushedMerged = false

        switch mode {
        case .bidirectionalMerge:
            let remote = try await pullDocument(config: config, passwordOverride: passwordOverride)
            pulledRemote = remote != nil
            if let remote {
                finalDoc = CinemaBackupCodec.merge(
                    local: store.document,
                    incoming: remote,
                    preferIncomingScalarSettings: false
                )
            } else {
                finalDoc = store.document
            }
            store.replaceDocumentAfterSync(finalDoc)
            try await pushDocument(store.documentForExternalSync, config: config, passwordOverride: passwordOverride)
            pushedMerged = true

        case .pushOverwriteRemote:
            finalDoc = store.document
            try await pushDocument(store.documentForExternalSync, config: config, passwordOverride: passwordOverride)
            pushedMerged = true

        case .pullOverwriteLocal:
            guard let remote = try await pullDocument(config: config, passwordOverride: passwordOverride) else {
                throw WebDAVError.serverError(404, "云端尚未找到备份文件，请先在另一台设备上传")
            }
            pulledRemote = true
            finalDoc = remote
            store.replaceDocumentAfterSync(finalDoc)
        }

        let now = Date()
        let report = WebDAVSyncReport(
            pulledRemote: pulledRemote,
            pushedMerged: pushedMerged,
            historyCount: finalDoc.history.count,
            favoritesCount: finalDoc.favorites.count,
            subscriptionsCount: finalDoc.subscriptions.count,
            syncedAt: now,
            mode: mode
        )

        var updatedConfig = store.webdavConfig
        updatedConfig.lastSyncAt = now.timeIntervalSince1970 * 1000
        updatedConfig.lastSyncSummary = report.summaryText
        store.webdavConfig = updatedConfig

        return report
    }
}

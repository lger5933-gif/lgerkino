import Foundation

public enum GitHubGistSyncError: Error, LocalizedError, Equatable {
    case missingToken
    case authenticationFailed
    case gistNotFound
    case serverError(Int, String)
    case networkError(String)
    case decodeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingToken:
            return "请先填写 GitHub Personal Access Token（需勾选 gist 权限）"
        case .authenticationFailed:
            return "GitHub Token 无效或缺少 gist 权限（HTTP 401/403）"
        case .gistNotFound:
            return "未找到对应的私有 Gist，请先在一台设备执行上传"
        case .serverError(let code, let detail):
            return "GitHub API 异常 (HTTP \(code)\(detail.isEmpty ? "" : " · \(detail)"))"
        case .networkError(let msg):
            return "连接 GitHub 失败：\(msg)"
        case .decodeFailed(let detail):
            return "解析 Gist 同步数据失败：\(detail)"
        }
    }
}

public struct GitHubGistSyncReport: Equatable, Sendable {
    public let gistId: String
    public let pulledRemote: Bool
    public let pushedMerged: Bool
    public let historyCount: Int
    public let favoritesCount: Int
    public let subscriptionsCount: Int
    public let syncedAt: Date
    public let mode: SyncDirectionMode

    public var summaryText: String {
        let action: String
        switch mode {
        case .bidirectionalMerge:
            action = pulledRemote ? "GitHub 私有云双向合并" : "GitHub 私有云首次备份"
        case .pushOverwriteRemote:
            action = "以本机覆盖 GitHub 云端"
        case .pullOverwriteLocal:
            action = "从 GitHub 云端拉取覆盖"
        }
        return "\(action)成功 · \(subscriptionsCount) 订阅 · \(historyCount) 历史 · \(favoritesCount) 收藏"
    }
}

/// Pure Swift URLSession sync engine backed by a private GitHub Gist (`public: false`).
/// Ideal for iPhone ↔ iPad cloud sync anywhere (Wi-Fi / 5G) with zero paid Apple entitlements.
/// Personal Access Token (`gist` scope) is stored strictly in `KeychainStore`.
public final class GitHubGistSyncService: @unchecked Sendable {
    public static let defaultFilename = "lgerkino-sync.json"
    public static let gistDescription = "Lgerkino iPhone/iPad Private Sync Snapshot"

    private let session: URLSession
    private let keychain: KeychainStore

    public init(session: URLSession = .shared, keychain: KeychainStore = KeychainStore()) {
        self.session = session
        self.keychain = keychain
    }

    // MARK: - Keychain Token Storage

    public func saveToken(_ token: String) throws {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try keychain.delete(for: KeychainKey.githubGistToken.rawValue)
        } else {
            try keychain.setString(trimmed, for: KeychainKey.githubGistToken.rawValue)
        }
    }

    public func loadToken() -> String {
        (try? keychain.string(for: KeychainKey.githubGistToken.rawValue)) ?? ""
    }

    // MARK: - Request Builder

    public static func makeGitHubRequest(url: URL, method: String, token: String, body: Data? = nil) -> URLRequest {
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = method
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        req.setValue("Lgerkino-iOS/1.2", forHTTPHeaderField: "User-Agent")
        if let body {
            req.httpBody = body
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    // MARK: - Connection Test

    /// Verifies the PAT and returns the authenticated GitHub login username.
    public func testConnection(tokenOverride: String? = nil) async throws -> String {
        let token = (tokenOverride ?? loadToken()).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw GitHubGistSyncError.missingToken }
        let url = URL(string: "https://api.github.com/user")!
        let req = Self.makeGitHubRequest(url: url, method: "GET", token: token)
        let (data, http) = try await perform(req)
        guard (200..<300).contains(http.statusCode) else {
            throw mapHTTPError(http.statusCode, data: data)
        }
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let login = obj["login"] as? String, !login.isEmpty {
            return login
        }
        return "GitHub"
    }

    // MARK: - Gist Discovery & CRUD

    /// Searches the user's private gists for an existing Lgerkino sync file (`filename`).
    public func discoverExistingGistId(filename: String, token: String) async throws -> String? {
        let url = URL(string: "https://api.github.com/gists?per_page=50")!
        let req = Self.makeGitHubRequest(url: url, method: "GET", token: token)
        let (data, http) = try await perform(req)
        guard (200..<300).contains(http.statusCode) else {
            throw mapHTTPError(http.statusCode, data: data)
        }
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return nil
        }
        let targetName = filename.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? Self.defaultFilename
            : filename.trimmingCharacters(in: .whitespacesAndNewlines)
        for item in list {
            if let files = item["files"] as? [String: Any],
               files[targetName] != nil,
               let id = item["id"] as? String, !id.isEmpty {
                return id
            }
        }
        return nil
    }

    public func pullDocument(gistId: String, filename: String, token: String) async throws -> CinemaStoreDocument? {
        let cleanId = gistId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else { return nil }
        guard let url = URL(string: "https://api.github.com/gists/\(cleanId)") else {
            throw GitHubGistSyncError.gistNotFound
        }
        let req = Self.makeGitHubRequest(url: url, method: "GET", token: token)
        let (data, http) = try await perform(req)
        if http.statusCode == 404 { return nil }
        guard (200..<300).contains(http.statusCode) else {
            throw mapHTTPError(http.statusCode, data: data)
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let files = obj["files"] as? [String: Any] else {
            throw GitHubGistSyncError.decodeFailed("Gist 返回结构无效")
        }

        let targetName = filename.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? Self.defaultFilename
            : filename.trimmingCharacters(in: .whitespacesAndNewlines)
        let fileEntry = (files[targetName] as? [String: Any]) ?? (files.values.first as? [String: Any])
        guard let fileEntry else { return nil }

        // If Gist content is truncated (>1MB), fetch via `raw_url`
        let isTruncated = (fileEntry["truncated"] as? Bool) ?? false
        if isTruncated, let rawUrlStr = fileEntry["raw_url"] as? String, let rawURL = URL(string: rawUrlStr) {
            let rawReq = Self.makeGitHubRequest(url: rawURL, method: "GET", token: token)
            let (rawData, rawHTTP) = try await perform(rawReq)
            guard (200..<300).contains(rawHTTP.statusCode) else {
                throw mapHTTPError(rawHTTP.statusCode, data: rawData)
            }
            return try CinemaBackupCodec.decode(data: rawData)
        }

        guard let content = fileEntry["content"] as? String, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return try CinemaBackupCodec.decode(jsonString: content)
    }

    /// Creates a new private Gist or updates an existing one, returning the Gist ID.
    @discardableResult
    public func pushDocument(
        _ document: CinemaStoreDocument,
        gistId: String?,
        filename: String,
        token: String
    ) async throws -> String {
        let payloadData = try CinemaBackupCodec.encode(document)
        guard let payloadString = String(data: payloadData, encoding: .utf8) else {
            throw GitHubGistSyncError.decodeFailed("无法将备份编码为 UTF-8")
        }
        let targetName = filename.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? Self.defaultFilename
            : filename.trimmingCharacters(in: .whitespacesAndNewlines)

        let cleanId = gistId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let bodyDict: [String: Any]
        let url: URL
        let method: String

        if cleanId.isEmpty {
            url = URL(string: "https://api.github.com/gists")!
            method = "POST"
            bodyDict = [
                "description": Self.gistDescription,
                "public": false,
                "files": [
                    targetName: ["content": payloadString]
                ]
            ]
        } else {
            guard let patchURL = URL(string: "https://api.github.com/gists/\(cleanId)") else {
                throw GitHubGistSyncError.gistNotFound
            }
            url = patchURL
            method = "PATCH"
            bodyDict = [
                "description": Self.gistDescription,
                "files": [
                    targetName: ["content": payloadString]
                ]
            ]
        }

        let bodyData = try JSONSerialization.data(withJSONObject: bodyDict)
        let req = Self.makeGitHubRequest(url: url, method: method, token: token, body: bodyData)
        let (data, http) = try await perform(req)
        guard (200..<300).contains(http.statusCode) else {
            throw mapHTTPError(http.statusCode, data: data)
        }
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let id = obj["id"] as? String, !id.isEmpty {
            return id
        }
        return cleanId
    }

    // MARK: - Unified Sync Entry Point

    @MainActor
    public func sync(
        store: LocalStore,
        mode: SyncDirectionMode,
        tokenOverride: String? = nil
    ) async throws -> GitHubGistSyncReport {
        let token = (tokenOverride ?? loadToken()).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw GitHubGistSyncError.missingToken }

        var cfg = store.gistSyncConfig
        let filename = cfg.filename.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? Self.defaultFilename
            : cfg.filename.trimmingCharacters(in: .whitespacesAndNewlines)

        var resolvedGistId = cfg.gistId.trimmingCharacters(in: .whitespacesAndNewlines)
        if resolvedGistId.isEmpty {
            if let discovered = try await discoverExistingGistId(filename: filename, token: token) {
                resolvedGistId = discovered
            }
        }

        let finalDoc: CinemaStoreDocument
        var pulledRemote = false
        var pushedMerged = false

        switch mode {
        case .bidirectionalMerge:
            let remote: CinemaStoreDocument?
            if !resolvedGistId.isEmpty {
                remote = try await pullDocument(gistId: resolvedGistId, filename: filename, token: token)
            } else {
                remote = nil
            }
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
            resolvedGistId = try await pushDocument(store.documentForExternalSync, gistId: resolvedGistId, filename: filename, token: token)
            pushedMerged = true

        case .pushOverwriteRemote:
            finalDoc = store.document
            resolvedGistId = try await pushDocument(store.documentForExternalSync, gistId: resolvedGistId, filename: filename, token: token)
            pushedMerged = true

        case .pullOverwriteLocal:
            guard !resolvedGistId.isEmpty,
                  let remote = try await pullDocument(gistId: resolvedGistId, filename: filename, token: token) else {
                throw GitHubGistSyncError.gistNotFound
            }
            pulledRemote = true
            finalDoc = remote
            store.replaceDocumentAfterSync(finalDoc)
        }

        let now = Date()
        let report = GitHubGistSyncReport(
            gistId: resolvedGistId,
            pulledRemote: pulledRemote,
            pushedMerged: pushedMerged,
            historyCount: finalDoc.history.count,
            favoritesCount: finalDoc.favorites.count,
            subscriptionsCount: finalDoc.subscriptions.count,
            syncedAt: now,
            mode: mode
        )

        cfg.gistId = resolvedGistId
        cfg.filename = filename
        cfg.lastSyncAt = now.timeIntervalSince1970 * 1000
        cfg.lastSyncSummary = report.summaryText
        store.gistSyncConfig = cfg

        return report
    }

    // MARK: - Private HTTP Helpers

    private func perform(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                throw GitHubGistSyncError.networkError("无效的 HTTP 响应")
            }
            return (data, http)
        } catch let err as GitHubGistSyncError {
            throw err
        } catch {
            throw GitHubGistSyncError.networkError(error.localizedDescription)
        }
    }

    private func mapHTTPError(_ status: Int, data: Data) -> GitHubGistSyncError {
        if status == 401 || status == 403 {
            return .authenticationFailed
        }
        if status == 404 {
            return .gistNotFound
        }
        var detail = ""
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let msg = obj["message"] as? String {
            detail = msg
        }
        return .serverError(status, detail)
    }
}

import Foundation
import CryptoKit

// MARK: - Dandanplay Open Platform Authentication
//
// Since the Dandanplay open API v2 moved to AppId-based authentication, every request to
// `https://api.dandanplay.net` must carry either
//   - signature mode (recommended for client apps): X-AppId + X-Timestamp + X-Signature
//     where X-Signature = base64(sha256(AppId + Timestamp + Path + AppSecret)), or
//   - credential mode: X-AppId + X-AppSecret.
// Requests without these headers are rejected with HTTP 403 ("Missing Authentication Headers"),
// which is why danmu silently disappeared. Docs: https://doc.dandanplay.com/open/

public struct DandanplayCredentials: Sendable, Equatable {
    public let appId: String
    public let appSecret: String

    public init(appId: String, appSecret: String) {
        self.appId = appId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.appSecret = appSecret.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var isValid: Bool { !appId.isEmpty && !appSecret.isEmpty }
}

public enum DandanplayAuth {
    /// Info.plist keys (optional build-time injection, e.g. `DANDANPLAY_APP_ID` in CI secrets).
    public static let infoPlistAppIdKey = "DandanplayAppId"
    public static let infoPlistAppSecretKey = "DandanplayAppSecret"

    /// Official Dandanplay hosts require AppId authentication; self-hosted `danmu_api` servers do not.
    public static func isOfficialHost(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "dandanplay.net" || host.hasSuffix(".dandanplay.net")
    }

    /// Repairs common user-entered base URL typos: `https//host`, `https:/host`, full-width colon,
    /// missing scheme, trailing slashes and a pasted `/api/v2` suffix.
    public static func normalizeBaseURL(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        s = s.replacingOccurrences(of: "：", with: ":")
        s = s.replacingOccurrences(of: "\\", with: "/")
        let lower = s.lowercased()
        for scheme in ["https", "http"] {
            if lower.hasPrefix(scheme + "://") { break }
            if lower.hasPrefix(scheme + ":/") || lower.hasPrefix(scheme + "//") {
                s = scheme + "://" + String(s.dropFirst(scheme.count + 2))
                break
            }
        }
        if !s.contains("://") && !s.isEmpty {
            s = "https://" + s
        }
        while s.hasSuffix("/") { s.removeLast() }
        if s.lowercased().hasSuffix("/api/v2") {
            s.removeLast("/api/v2".count)
        }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    /// `base64(sha256(AppId + Timestamp + Path + AppSecret))`
    public static func signature(appId: String, timestamp: Int64, path: String, appSecret: String) -> String {
        let payload = Data("\(appId)\(timestamp)\(path)\(appSecret)".utf8)
        let digest = SHA256.hash(data: payload)
        return Data(digest).base64EncodedString()
    }

    /// Adds signature-mode authentication headers to a request (path excludes host & query).
    public static func authorize(_ request: inout URLRequest, credentials: DandanplayCredentials, now: Date = Date()) {
        guard credentials.isValid, let url = request.url else { return }
        let timestamp = Int64(now.timeIntervalSince1970)
        let path = url.path.isEmpty ? "/" : url.path
        request.setValue(credentials.appId, forHTTPHeaderField: "X-AppId")
        request.setValue(String(timestamp), forHTTPHeaderField: "X-Timestamp")
        request.setValue(
            signature(appId: credentials.appId, timestamp: timestamp, path: path, appSecret: credentials.appSecret),
            forHTTPHeaderField: "X-Signature"
        )
    }

    // MARK: Credential storage (Keychain first, then Info.plist build injection)

    public static func storedKeychainCredentials(keychain: KeychainStore = KeychainStore()) -> (appId: String, appSecret: String) {
        let appId = (try? keychain.string(for: KeychainKey.dandanplayAppId.rawValue)) ?? ""
        let appSecret = (try? keychain.string(for: KeychainKey.dandanplayAppSecret.rawValue)) ?? ""
        return (appId, appSecret)
    }

    public static func storedCredentials(keychain: KeychainStore = KeychainStore(), bundle: Bundle = .main) -> DandanplayCredentials? {
        let kc = storedKeychainCredentials(keychain: keychain)
        let fromKeychain = DandanplayCredentials(appId: kc.appId, appSecret: kc.appSecret)
        if fromKeychain.isValid { return fromKeychain }

        func plistValue(_ key: String) -> String {
            guard let raw = bundle.object(forInfoDictionaryKey: key) as? String else { return "" }
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.hasPrefix("$(") ? "" : value
        }
        let fromPlist = DandanplayCredentials(appId: plistValue(infoPlistAppIdKey), appSecret: plistValue(infoPlistAppSecretKey))
        return fromPlist.isValid ? fromPlist : nil
    }

    public static func saveCredentials(appId: String, appSecret: String, keychain: KeychainStore = KeychainStore()) throws {
        let creds = DandanplayCredentials(appId: appId, appSecret: appSecret)
        if creds.appId.isEmpty {
            try keychain.delete(for: KeychainKey.dandanplayAppId.rawValue)
        } else {
            try keychain.setString(creds.appId, for: KeychainKey.dandanplayAppId.rawValue)
        }
        if creds.appSecret.isEmpty {
            try keychain.delete(for: KeychainKey.dandanplayAppSecret.rawValue)
        } else {
            try keychain.setString(creds.appSecret, for: KeychainKey.dandanplayAppSecret.rawValue)
        }
    }

    public static func clearCredentials(keychain: KeychainStore = KeychainStore()) throws {
        try keychain.delete(for: KeychainKey.dandanplayAppId.rawValue)
        try keychain.delete(for: KeychainKey.dandanplayAppSecret.rawValue)
    }
}

// MARK: - VOD Title → Danmu Search Keyword Candidates

public enum DanmuKeywordCleaner {
    /// Original title first, then a cleaned variant without bracket tags / quality suffixes
    /// (e.g. `【4K】凡人修仙传 (2020) 国语` → `凡人修仙传`).
    public static func candidates(for raw: String) -> [String] {
        let original = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty else { return [] }
        var s = original
        for pattern in ["【[^】]*】", "\\[[^\\]]*\\]", "\\([^)]*\\)", "（[^）]*）"] {
            s = s.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        s = s.replacingOccurrences(
            of: "(?i)\\s*(4K|2160P|1080P|720P|HDR|杜比视界|蓝光|国语|粤语|中字|双语|完结|全集|更新至.*)\\s*$",
            with: "",
            options: .regularExpression
        )
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var out = [original]
        if !s.isEmpty && s != original { out.append(s) }
        return out
    }
}

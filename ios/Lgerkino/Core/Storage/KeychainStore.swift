import Foundation
import Security

/// Strongly typed keys stored securely inside iOS Keychain.
/// Preserved across same-Bundle-ID re-signing/reinstalls.
public enum KeychainKey: String, Sendable {
    case bilibiliCookies = "lgerkino.auth.bilibili.cookies"
    case bilibiliBuvid3 = "lgerkino.auth.bilibili.buvid3"
    case appleAccountProfile = "lgerkino.auth.apple.profile"
    case angelLiveCookiesPrefix = "lgerkino.auth.angellive."
    case tmdbReadToken = "lgerkino.discover.tmdb.token"
    case omdbApiKey = "lgerkino.discover.omdb.key"
    case mdblistApiKey = "lgerkino.discover.mdblist.key"
    case tmdbCustomBaseURL = "lgerkino.discover.tmdb.baseurl"
    case tmdbCustomImageBaseURL = "lgerkino.discover.tmdb.imagebaseurl"
    case dandanplayAppId = "lgerkino.danmu.dandanplay.appid"
    case dandanplayAppSecret = "lgerkino.danmu.dandanplay.appsecret"
    case subtitleAssrtToken = "lgerkino.subtitle.assrt.token"
    case subtitleOpenSubtitlesApiKey = "lgerkino.subtitle.opensubtitles.key"
    case subtitleLLMApiKey = "lgerkino.subtitle.llm.key"
    case subtitleWhisperApiKey = "lgerkino.subtitle.whisper.key"
    case neteaseMusicCookie = "lgerkino.auth.netease.cookie"
}

public enum KeychainError: Error, LocalizedError, Equatable {
    case encodingFailed
    case unexpectedStatus(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "Unable to encode string payload as UTF-8."
        case .unexpectedStatus(let status):
            return "Keychain operation failed with OSStatus \(status)."
        }
    }
}

/// Thread-safe iOS Keychain storage wrapper using `Security.framework`.
/// Requires zero paid-developer entitlements (fully compatible with TrollStore / SideStore / P12).
public final class KeychainStore: Sendable {
    public let service: String

    public init(service: String = Bundle.main.bundleIdentifier ?? "com.lgerkino.app") {
        self.service = service
    }

    public func setString(_ value: String, for account: String) throws {
        guard let data = value.data(using: .utf8) else {
            throw KeychainError.encodingFailed
        }
        try setData(data, for: account)
    }

    public func string(for account: String) throws -> String? {
        guard let data = try data(for: account) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func setData(_ data: Data, for account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }

        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainError.unexpectedStatus(addStatus)
            }
            return
        }

        throw KeychainError.unexpectedStatus(updateStatus)
    }

    public func data(for account: String) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        if status == errSecItemNotFound {
            return nil
        }

        guard status == errSecSuccess else {
            throw KeychainError.unexpectedStatus(status)
        }

        return result as? Data
    }

    public func delete(for account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }
}

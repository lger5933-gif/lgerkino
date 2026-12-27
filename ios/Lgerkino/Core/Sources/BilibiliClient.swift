import CryptoKit
import Foundation

// MARK: - Bilibili Errors

public enum BilibiliError: Error, LocalizedError {
    case invalidURL
    case networkError(String)
    case apiError(code: Int, message: String)
    case loginRequired
    case missingCSRFToken
    case invalidCookieFormat
    case emptyPlayStream
    case decodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "无效的 Bilibili 请求地址"
        case .networkError(let msg):
            return "网络请求失败：\(msg)"
        case .apiError(let code, let message):
            return "Bilibili 接口错误 (\(code))：\(message)"
        case .loginRequired:
            return "该功能需要登录 Bilibili 账号"
        case .missingCSRFToken:
            return "登录凭证缺少 bili_jct (CSRF)，请重新扫码或导入完整 Cookie"
        case .invalidCookieFormat:
            return "Cookie 格式无效，请确保包含 SESSDATA"
        case .emptyPlayStream:
            return "未能解析到可播放的 DASH / MP4 视频流"
        case .decodingFailed(let detail):
            return "数据解析失败：\(detail)"
        }
    }
}

// MARK: - Wbi Signature Algorithm (Official 64-byte Mixin Key + MD5)

public enum BiliWbiSigner {
    /// Official Bilibili Wbi permutation table.
    public static let mixinKeyEncTab: [Int] = [
        46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35,
        27, 43, 5, 49, 33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13,
        37, 48, 7, 16, 24, 55, 40, 61, 26, 17, 0, 1, 60, 51, 30, 4,
        22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11, 36, 20, 34, 44, 52
    ]

    private static let unreservedAllowed: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-_.~")
        return set
    }()

    /// Extracts the key token (filename without extension) from a `wbi_img` URL.
    public static func extractKey(from urlString: String) -> String {
        let lastComponent = urlString.split(separator: "/").last.map(String.init) ?? urlString
        if let dotIdx = lastComponent.firstIndex(of: ".") {
            return String(lastComponent[..<dotIdx])
        }
        return lastComponent
    }

    /// Computes the 32-character `mixin_key` from `imgKey + subKey`.
    public static func makeMixinKey(imgKey: String, subKey: String) -> String {
        let combined = Array(imgKey + subKey)
        var chars: [Character] = []
        chars.reserveCapacity(32)
        for idx in mixinKeyEncTab {
            if idx < combined.count {
                chars.append(combined[idx])
                if chars.count == 32 { break }
            }
        }
        return String(chars)
    }

    /// Filters disallowed characters (`!'()*`) from parameter values per Bilibili Wbi spec.
    public static func sanitizeValue(_ raw: String) -> String {
        let banned = Set<Character>(["!", "'", "(", ")", "*"])
        return String(raw.filter { !banned.contains($0) })
    }

    /// Percent-encodes a component strictly following RFC 3986 (spaces as `%20`, uppercase hex).
    public static func percentEncode(_ raw: String) -> String {
        raw.addingPercentEncoding(withAllowedCharacters: unreservedAllowed) ?? raw
    }

    /// Signs query parameters with Wbi `wts` + `w_rid` and returns the canonical signed query string.
    public static func sign(
        params: [String: String],
        imgKey: String,
        subKey: String,
        timestamp: Int = Int(Date().timeIntervalSince1970)
    ) -> (queryString: String, wRid: String, wts: String) {
        let mixinKey = makeMixinKey(imgKey: imgKey, subKey: subKey)
        var merged = params
        let wts = String(timestamp)
        merged["wts"] = wts

        let sortedKeys = merged.keys.sorted()
        let encodedPairs: [String] = sortedKeys.map { key in
            let sanitized = sanitizeValue(merged[key] ?? "")
            return "\(percentEncode(key))=\(percentEncode(sanitized))"
        }
        let baseQuery = encodedPairs.joined(separator: "&")
        let digest = Insecure.MD5.hash(data: Data((baseQuery + mixinKey).utf8))
        let wRid = digest.map { String(format: "%02x", $0) }.joined()
        return ("\(baseQuery)&w_rid=\(wRid)", wRid, wts)
    }
}

// MARK: - MPEG-DASH MPD Manifest Generator (for KSMEPlayer / FFmpeg Native Dual-Stream Muxing)

public enum BiliMPDGenerator {
    public static func escapeXML(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    /// Builds a valid static MPEG-DASH `.mpd` manifest combining one video `.m4s` stream and an optional audio `.m4s` stream.
    public static func generateMPD(
        video: BiliDashStream,
        audio: BiliDashStream?,
        durationSeconds: TimeInterval
    ) -> String {
        let safeDuration = max(durationSeconds, 1.0)
        let isoDuration = String(format: "PT%.3fS", safeDuration)

        var lines: [String] = [
            #"<?xml version="1.0" encoding="UTF-8"?>"#,
            #"<MPD xmlns="urn:mpeg:dash:schema:mpd:2011" type="static" mediaPresentationDuration="\#(isoDuration)" minBufferTime="PT1.5S" profiles="urn:mpeg:dash:profile:isoff-on-demand:2011">"#,
            #"  <Period duration="\#(isoDuration)">"#,
            #"    <AdaptationSet contentType="video" mimeType="\#(escapeXML(video.mimeType))" segmentAlignment="true" startWithSAP="\#(video.startWithSap)">"#,
            buildRepresentationXML(stream: video, isVideo: true),
            #"    </AdaptationSet>"#
        ]

        if let audio {
            lines.append(#"    <AdaptationSet contentType="audio" mimeType="\#(escapeXML(audio.mimeType))" segmentAlignment="true" startWithSAP="\#(audio.startWithSap)">"#)
            lines.append(buildRepresentationXML(stream: audio, isVideo: false))
            lines.append(#"    </AdaptationSet>"#)
        }

        lines.append(#"  </Period>"#)
        lines.append(#"</MPD>"#)
        return lines.joined(separator: "\n")
    }

    private static func buildRepresentationXML(stream: BiliDashStream, isVideo: Bool) -> String {
        var attrs: [String] = [
            #"id="\#(stream.qn)-\#(stream.codecid)""#,
            #"codecs="\#(escapeXML(stream.codecs))""#,
            #"bandwidth="\#(max(stream.bandwidth, 100_000))""#,
            #"mimeType="\#(escapeXML(stream.mimeType))""#
        ]
        if isVideo {
            if stream.width > 0 { attrs.append(#"width="\#(stream.width)""#) }
            if stream.height > 0 { attrs.append(#"height="\#(stream.height)""#) }
            if !stream.frameRate.isEmpty { attrs.append(#"frameRate="\#(escapeXML(stream.frameRate))""#) }
            if !stream.sar.isEmpty { attrs.append(#"sar="\#(escapeXML(stream.sar))""#) }
        }

        var parts: [String] = ["      <Representation \(attrs.joined(separator: " "))>"]
        parts.append("        <BaseURL>\(escapeXML(stream.baseUrl))</BaseURL>")
        for backup in stream.backupUrls where !backup.isEmpty && backup != stream.baseUrl {
            parts.append("        <BaseURL>\(escapeXML(backup))</BaseURL>")
        }
        if !stream.indexRange.isEmpty {
            parts.append(#"        <SegmentBase indexRange="\#(escapeXML(stream.indexRange))">"#)
            if !stream.initRange.isEmpty {
                parts.append(#"          <Initialization range="\#(escapeXML(stream.initRange))"/>"#)
            }
            parts.append("        </SegmentBase>")
        }
        parts.append("      </Representation>")
        return parts.joined(separator: "\n")
    }
}

// MARK: - Cookie Utilities

public enum BiliCookieHelper {
    public static func parseCookieMap(from rawCookie: String) -> [String: String] {
        var map: [String: String] = [:]
        let cleaned = rawCookie
            .replacingOccurrences(of: "\r", with: ";")
            .replacingOccurrences(of: "\n", with: ";")
        for segment in cleaned.split(separator: ";") {
            let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eqIdx = trimmed.firstIndex(of: "=") else { continue }
            let key = String(trimmed[..<eqIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            let value = String(trimmed[trimmed.index(after: eqIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty && !value.isEmpty {
                map[key] = value
            }
        }
        return map
    }

    public static func serializeCookieMap(_ map: [String: String]) -> String {
        let priority = ["SESSDATA", "bili_jct", "DedeUserID", "DedeUserID__ckMd5", "buvid3", "buvid4", "sid"]
        var orderedKeys: [String] = []
        for k in priority where map[k] != nil {
            orderedKeys.append(k)
        }
        for k in map.keys.sorted() where !orderedKeys.contains(k) {
            orderedKeys.append(k)
        }
        return orderedKeys.compactMap { key in
            guard let val = map[key], !val.isEmpty else { return nil }
            return "\(key)=\(val)"
        }.joined(separator: "; ")
    }

    /// Extracts auth cookies from Bilibili passport QR poll redirect URL query items and/or `Set-Cookie` headers.
    public static func extractAuthCookies(redirectURLString: String?, response: HTTPURLResponse?) -> [String: String] {
        var result: [String: String] = [:]

        if let urlStr = redirectURLString, let comps = URLComponents(string: urlStr) {
            for item in comps.queryItems ?? [] {
                if let val = item.value, !val.isEmpty,
                   ["SESSDATA", "bili_jct", "DedeUserID", "DedeUserID__ckMd5", "sid"].contains(item.name) {
                    result[item.name] = val
                }
            }
        }

        if let resp = response, let url = resp.url,
           let headers = resp.allHeaderFields as? [String: String] {
            let cookies = HTTPCookie.cookies(withResponseHeaderFields: headers, for: url)
            for cookie in cookies {
                if !cookie.name.isEmpty && !cookie.value.isEmpty {
                    result[cookie.name] = cookie.value
                }
            }
        }
        return result
    }
}

// MARK: - Native Bilibili Client

@MainActor
public final class BilibiliClient: ObservableObject {
    @Published public private(set) var profile: BiliAccountProfile?
    @Published public private(set) var isAuthenticated: Bool = false
    @Published public private(set) var isAngelLiveSynced: Bool = false
    @Published public private(set) var lastAuthMessage: String?

    public static let defaultUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15"
    public static let defaultReferer = "https://www.bilibili.com"

    public static var playbackHeaders: [String: String] {
        [
            "User-Agent": defaultUserAgent,
            "Referer": defaultReferer,
            "Origin": "https://www.bilibili.com"
        ]
    }

    private struct WbiKeyCache {
        let imgKey: String
        let subKey: String
        let fetchedAt: Date

        var isValid: Bool {
            // 12-hour TTL per Phase 4 risk mitigation plan
            Date().timeIntervalSince(fetchedAt) < 12 * 3600
        }
    }

    private let keychain: KeychainStore
    private weak var angelLiveManager: AngelLiveManager?
    private let session: URLSession
    private let mpdDirectory: URL

    private var cookieMap: [String: String] = [:]
    private var wbiCache: WbiKeyCache?
    private var lastReportedSecond: Int = -100

    public init(
        keychain: KeychainStore,
        angelLiveManager: AngelLiveManager? = nil,
        session: URLSession? = nil
    ) {
        self.keychain = keychain
        self.angelLiveManager = angelLiveManager

        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.httpShouldSetCookies = false
            config.httpCookieAcceptPolicy = .never
            config.timeoutIntervalForRequest = 14
            config.timeoutIntervalForResource = 25
            self.session = URLSession(configuration: config)
        }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lgerkino-bili-dash", isDirectory: true)
        self.mpdDirectory = dir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        restoreSessionFromKeychain()
    }

    public var rawCookieString: String {
        BiliCookieHelper.serializeCookieMap(cookieMap)
    }

    public var csrfToken: String? {
        cookieMap["bili_jct"]
    }

    // MARK: - Keychain & Angel Live Credential Sharing

    private func restoreSessionFromKeychain() {
        var restored: [String: String] = [:]
        if let savedBuvid = try? keychain.string(for: KeychainKey.bilibiliBuvid3.rawValue), !savedBuvid.isEmpty {
            if savedBuvid.contains("=") {
                restored.merge(BiliCookieHelper.parseCookieMap(from: savedBuvid)) { _, new in new }
            } else {
                restored["buvid3"] = savedBuvid
            }
        }
        if let savedCookies = try? keychain.string(for: KeychainKey.bilibiliCookies.rawValue), !savedCookies.isEmpty {
            restored.merge(BiliCookieHelper.parseCookieMap(from: savedCookies)) { _, new in new }
        }
        self.cookieMap = restored
        self.isAuthenticated = (restored["SESSDATA"]?.isEmpty == false)
        if isAuthenticated {
            let angelCookie = angelLiveManager?.resolvedCookie(for: "bilibili") ?? ""
            self.isAngelLiveSynced = angelCookie.contains("SESSDATA=")
        }
    }

    private func persistCookiesAndShareWithAngelLive() {
        let serialized = BiliCookieHelper.serializeCookieMap(cookieMap)
        if let buvid3 = cookieMap["buvid3"], !buvid3.isEmpty {
            let buvidPayload = [
                "buvid3=\(buvid3)",
                cookieMap["buvid4"].map { "buvid4=\($0)" }
            ].compactMap { $0 }.joined(separator: "; ")
            try? keychain.setString(buvidPayload, for: KeychainKey.bilibiliBuvid3.rawValue)
        }

        if cookieMap["SESSDATA"]?.isEmpty == false {
            try? keychain.setString(serialized, for: KeychainKey.bilibiliCookies.rawValue)
            angelLiveManager?.setCookie(serialized, for: "bilibili")
            isAuthenticated = true
            isAngelLiveSynced = true
        } else {
            try? keychain.delete(for: KeychainKey.bilibiliCookies.rawValue)
            angelLiveManager?.setCookie("", for: "bilibili")
            isAuthenticated = false
            isAngelLiveSynced = false
        }
    }

    public func ensureDeviceFingerprints() async {
        if cookieMap["buvid3"]?.isEmpty == false && cookieMap["buvid4"]?.isEmpty == false {
            return
        }
        guard let url = URL(string: "https://api.bilibili.com/x/frontend/finger/spi") else { return }
        do {
            let (data, _) = try await performGET(url: url, useCookie: true)
            if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let d = root["data"] as? [String: Any] {
                if let b3 = d["b_3"] as? String, !b3.isEmpty { cookieMap["buvid3"] = b3 }
                if let b4 = d["b_4"] as? String, !b4.isEmpty { cookieMap["buvid4"] = b4 }
                let buvidPayload = [
                    cookieMap["buvid3"].map { "buvid3=\($0)" },
                    cookieMap["buvid4"].map { "buvid4=\($0)" }
                ].compactMap { $0 }.joined(separator: "; ")
                if !buvidPayload.isEmpty {
                    try? keychain.setString(buvidPayload, for: KeychainKey.bilibiliBuvid3.rawValue)
                }
            }
        } catch {
            // Best-effort fingerprint seeding
        }
    }

    /// Loads current account nav info + caches Wbi img/sub keys for 12 hours.
    @discardableResult
    public func refreshAccountAndWbiKeys(forceWbiRefresh: Bool = false) async throws -> BiliAccountProfile? {
        await ensureDeviceFingerprints()
        guard let url = URL(string: "https://api.bilibili.com/x/web-interface/nav") else {
            throw BilibiliError.invalidURL
        }
        let (data, _) = try await performGET(url: url, useCookie: true)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = root["data"] as? [String: Any] else {
            throw BilibiliError.decodingFailed("nav 响应无效")
        }

        if let wbiImg = d["wbi_img"] as? [String: Any],
           let imgURL = wbiImg["img_url"] as? String,
           let subURL = wbiImg["sub_url"] as? String {
            let imgKey = BiliWbiSigner.extractKey(from: imgURL)
            let subKey = BiliWbiSigner.extractKey(from: subURL)
            if !imgKey.isEmpty && !subKey.isEmpty {
                wbiCache = WbiKeyCache(imgKey: imgKey, subKey: subKey, fetchedAt: Date())
            }
        } else if forceWbiRefresh {
            wbiCache = nil
        }

        let loggedIn = (d["isLogin"] as? Bool) == true
        if loggedIn {
            let vipDict = d["vip"] as? [String: Any]
            let vipLabelDict = vipDict?["label"] as? [String: Any]
            let levelDict = d["level_info"] as? [String: Any]
            let prof = BiliAccountProfile(
                mid: Self.int64(d["mid"]),
                uname: Self.string(d["uname"]),
                face: Self.normalizeURL(Self.string(d["face"])),
                level: Self.int(levelDict?["current_level"]),
                vipStatus: Self.int(d["vipStatus"]),
                vipType: Self.int(d["vipType"]),
                vipLabel: Self.string(vipLabelDict?["text"]),
                coins: Self.double(d["money"])
            )
            self.profile = prof
            self.isAuthenticated = true
            // Ensure Angel Live Bilibili plugin stays synced whenever session is confirmed active
            if !isAngelLiveSynced && cookieMap["SESSDATA"]?.isEmpty == false {
                persistCookiesAndShareWithAngelLive()
            }
            return prof
        } else {
            self.profile = nil
            self.isAuthenticated = false
            return nil
        }
    }

    private func requireWbiKeys() async throws -> (imgKey: String, subKey: String) {
        if let cache = wbiCache, cache.isValid {
            return (cache.imgKey, cache.subKey)
        }
        _ = try? await refreshAccountAndWbiKeys(forceWbiRefresh: true)
        if let cache = wbiCache {
            return (cache.imgKey, cache.subKey)
        }
        throw BilibiliError.networkError("无法获取 Bilibili Wbi 签名密钥")
    }

    private func buildWbiSignedURL(base: String, params: [String: String]) async throws -> URL {
        let keys = try await requireWbiKeys()
        let signed = BiliWbiSigner.sign(params: params, imgKey: keys.imgKey, subKey: keys.subKey)
        guard let url = URL(string: "\(base)?\(signed.queryString)") else {
            throw BilibiliError.invalidURL
        }
        return url
    }

    // MARK: - QR Code Login & Manual Cookie Import

    public func generateQRCodeLogin() async throws -> BiliQRCodeSession {
        await ensureDeviceFingerprints()
        guard let url = URL(string: "https://passport.bilibili.com/x/passport-login/web/qrcode/generate") else {
            throw BilibiliError.invalidURL
        }
        let (data, _) = try await performGET(url: url, useCookie: true)
        let d = try unwrapBiliDataObject(data)
        let qrURL = Self.string(d["url"])
        let key = Self.string(d["qrcode_key"])
        guard !qrURL.isEmpty, !key.isEmpty else {
            throw BilibiliError.decodingFailed("未能生成二维码链接")
        }
        return BiliQRCodeSession(url: qrURL, qrcodeKey: key)
    }

    public func pollQRCodeStatus(qrcodeKey: String) async throws -> BiliQRPollState {
        var comps = URLComponents(string: "https://passport.bilibili.com/x/passport-login/web/qrcode/poll")
        comps?.queryItems = [URLQueryItem(name: "qrcode_key", value: qrcodeKey)]
        guard let url = comps?.url else { throw BilibiliError.invalidURL }

        let (data, response) = try await performGET(url: url, useCookie: true)
        let d = try unwrapBiliDataObject(data)
        let statusCode = Self.int(d["code"])

        switch statusCode {
        case 0:
            let redirectURL = Self.string(d["url"])
            let refreshToken = Self.string(d["refresh_token"])
            let extracted = BiliCookieHelper.extractAuthCookies(redirectURLString: redirectURL, response: response)
            guard extracted["SESSDATA"]?.isEmpty == false else {
                return .failed("登录已确认但未收到 SESSDATA，请重试")
            }
            cookieMap.merge(extracted) { _, new in new }
            await ensureDeviceFingerprints()
            persistCookiesAndShareWithAngelLive()
            _ = try? await refreshAccountAndWbiKeys(forceWbiRefresh: true)
            lastAuthMessage = "已登录并同步至 Angel Live B 站直播"
            return .succeeded(cookieString: rawCookieString, refreshToken: refreshToken.isEmpty ? nil : refreshToken)
        case 86101:
            return .waitingScan
        case 86090:
            return .scannedWaitingConfirm
        case 86038:
            return .expired
        default:
            return .failed(Self.string(d["message"]).isEmpty ? "状态码 \(statusCode)" : Self.string(d["message"]))
        }
    }

    @discardableResult
    public func importManualCookie(_ rawCookie: String) async throws -> BiliAccountProfile {
        let parsed = BiliCookieHelper.parseCookieMap(from: rawCookie)
        guard parsed["SESSDATA"]?.isEmpty == false else {
            throw BilibiliError.invalidCookieFormat
        }
        cookieMap.merge(parsed) { _, new in new }
        await ensureDeviceFingerprints()
        persistCookiesAndShareWithAngelLive()

        guard let prof = try await refreshAccountAndWbiKeys(forceWbiRefresh: true) else {
            // Rollback invalid cookie
            logout()
            throw BilibiliError.apiError(code: -101, message: "Cookie 已过期或无效，请重新获取")
        }
        lastAuthMessage = "Cookie 导入成功并已共享给 Angel Live"
        return prof
    }

    public func logout() {
        let buvid3 = cookieMap["buvid3"]
        let buvid4 = cookieMap["buvid4"]
        cookieMap = [:]
        if let buvid3 { cookieMap["buvid3"] = buvid3 }
        if let buvid4 { cookieMap["buvid4"] = buvid4 }
        profile = nil
        persistCookiesAndShareWithAngelLive()
        lastAuthMessage = "已退出 Bilibili 登录"
    }

    // MARK: - Core Feeds (Recommend / Dynamics / Bangumi / Favorites / Watch Later / History)

    public func fetchRecommendations(page: Int = 1, pageSize: Int = 14) async throws -> [BiliVideoCard] {
        await ensureDeviceFingerprints()
        let url = try await buildWbiSignedURL(
            base: "https://api.bilibili.com/x/web-interface/wbi/index/top/feed/rcmd",
            params: [
                "fresh_type": "4",
                "version": "1",
                "ps": "\(pageSize)",
                "fresh_idx": "\(max(1, page))",
                "fresh_idx_1h": "\(max(1, page))"
            ]
        )
        let (data, _) = try await performGET(url: url, useCookie: true)
        let d = try unwrapBiliDataObject(data)
        let rawItems = d["item"] as? [[String: Any]] ?? []

        return rawItems.compactMap { item -> BiliVideoCard? in
            let bvid = Self.string(item["bvid"])
            let title = Self.string(item["title"])
            guard !bvid.isEmpty, !title.isEmpty else { return nil }
            // Pure ad-free filter: skip ad cards (`goto != av` or `business_info != nil`)
            let gotoType = Self.string(item["goto"])
            if !gotoType.isEmpty && gotoType != "av" { return nil }
            if item["business_info"] is [String: Any] { return nil }

            let owner = item["owner"] as? [String: Any]
            let stat = item["stat"] as? [String: Any]
            let rcmd = item["rcmd_reason"] as? [String: Any]
            let reasonText = Self.string(rcmd?["content"])
            return BiliVideoCard(
                bvid: bvid,
                aid: Self.int64(item["id"]),
                cid: Self.int64(item["cid"]),
                title: title,
                cover: Self.normalizeURL(Self.string(item["pic"])),
                durationSeconds: Self.int(item["duration"]),
                authorName: Self.string(owner?["name"]),
                authorMid: Self.int64(owner?["mid"]),
                authorFace: Self.normalizeURL(Self.string(owner?["face"])),
                viewCount: Self.int64(stat?["view"]),
                danmuCount: Self.int64(stat?["danmaku"]),
                pubDate: Self.double(item["pubdate"]),
                badge: reasonText.isEmpty ? nil : reasonText
            )
        }
    }

    public func fetchVideoDynamics(offset: String? = nil) async throws -> (items: [BiliVideoCard], nextOffset: String?, hasMore: Bool) {
        guard isAuthenticated else { throw BilibiliError.loginRequired }
        var comps = URLComponents(string: "https://api.bilibili.com/x/polymer/web-dynamic/v1/feed/all")
        var q: [URLQueryItem] = [URLQueryItem(name: "type", value: "video")]
        if let offset, !offset.isEmpty {
            q.append(URLQueryItem(name: "offset", value: offset))
        }
        comps?.queryItems = q
        guard let url = comps?.url else { throw BilibiliError.invalidURL }

        let (data, _) = try await performGET(url: url, useCookie: true)
        let d = try unwrapBiliDataObject(data)
        let nextOffset = Self.string(d["offset"])
        let hasMore = (d["has_more"] as? Bool) ?? false
        let rawItems = d["items"] as? [[String: Any]] ?? []

        let cards: [BiliVideoCard] = rawItems.compactMap { entry in
            guard let modules = entry["modules"] as? [String: Any],
                  let dyn = modules["module_dynamic"] as? [String: Any],
                  let major = dyn["major"] as? [String: Any] else { return nil }
            let author = modules["module_author"] as? [String: Any]
            let authorName = Self.string(author?["name"])
            let authorMid = Self.int64(author?["mid"])
            let authorFace = Self.normalizeURL(Self.string(author?["face"]))
            let pubTs = Self.double(author?["pub_ts"])

            if let archive = major["archive"] as? [String: Any] {
                let bvid = Self.string(archive["bvid"])
                let title = Self.string(archive["title"])
                guard !bvid.isEmpty, !title.isEmpty else { return nil }
                let stat = archive["stat"] as? [String: Any]
                let badgeDict = archive["badge"] as? [String: Any]
                let badgeText = Self.string(badgeDict?["text"])
                return BiliVideoCard(
                    bvid: bvid,
                    aid: Self.int64(archive["aid"]),
                    title: title,
                    cover: Self.normalizeURL(Self.string(archive["cover"])),
                    durationSeconds: Self.parseDurationText(Self.string(archive["duration_text"])),
                    authorName: authorName,
                    authorMid: authorMid,
                    authorFace: authorFace,
                    viewCount: Self.parseCompactCount(Self.string(stat?["play"])),
                    danmuCount: Self.parseCompactCount(Self.string(stat?["danmaku"])),
                    pubDate: pubTs,
                    badge: badgeText.isEmpty ? nil : badgeText
                )
            } else if let pgc = major["pgc"] as? [String: Any] {
                let title = Self.string(pgc["title"])
                let epId = Self.int64(pgc["epid"])
                let seasonId = Self.int64(pgc["season_id"])
                guard !title.isEmpty, epId > 0 || seasonId > 0 else { return nil }
                return BiliVideoCard(
                    bvid: "",
                    title: title,
                    cover: Self.normalizeURL(Self.string(pgc["cover"])),
                    authorName: authorName.isEmpty ? "番剧更新" : authorName,
                    authorFace: authorFace,
                    pubDate: pubTs,
                    badge: "番剧",
                    isBangumi: true,
                    seasonId: seasonId > 0 ? seasonId : nil,
                    epId: epId > 0 ? epId : nil
                )
            }
            return nil
        }

        return (cards, nextOffset.isEmpty ? nil : nextOffset, hasMore)
    }

    /// Fetches the top horizontal followed-UP avatar strip ("最常访问 / 关注列表") for the official-style Dynamic page.
    public func fetchDynamicPortal() async throws -> [BiliDynamicPortalUP] {
        guard isAuthenticated else { throw BilibiliError.loginRequired }
        guard let url = URL(string: "https://api.bilibili.com/x/polymer/web-dynamic/v1/portal") else {
            throw BilibiliError.invalidURL
        }
        let (data, _) = try await performGET(url: url, useCookie: true)
        let d = try unwrapBiliDataObject(data)

        var liveMids = Set<Int64>()
        if let liveUsers = d["live_users"] as? [String: Any],
           let liveItems = liveUsers["items"] as? [[String: Any]] {
            for item in liveItems {
                let mid = Self.int64(item["mid"])
                if mid > 0 { liveMids.insert(mid) }
            }
        }

        let upList = d["up_list"] as? [[String: Any]] ?? []
        var result: [BiliDynamicPortalUP] = []
        var seen = Set<Int64>()
        for item in upList {
            let mid = Self.int64(item["mid"])
            let uname = Self.string(item["uname"])
            guard mid > 0, !uname.isEmpty, seen.insert(mid).inserted else { continue }
            result.append(
                BiliDynamicPortalUP(
                    mid: mid,
                    uname: uname,
                    face: Self.normalizeURL(Self.string(item["face"])),
                    hasUpdate: (item["has_update"] as? Bool) ?? false,
                    isLive: liveMids.contains(mid)
                )
            )
        }
        return result
    }

    /// Fetches the full official-style Bilibili Dynamic timeline (all / video / pgc, optionally filtered by `hostMid`).
    public func fetchRichDynamics(
        filter: BiliDynamicFeedFilter = .all,
        hostMid: Int64? = nil,
        offset: String? = nil
    ) async throws -> (items: [BiliDynamicItem], nextOffset: String?, hasMore: Bool) {
        guard isAuthenticated else { throw BilibiliError.loginRequired }
        var comps = URLComponents(string: "https://api.bilibili.com/x/polymer/web-dynamic/v1/feed/all")
        var q: [URLQueryItem] = [URLQueryItem(name: "type", value: filter.rawValue)]
        if let hostMid, hostMid > 0 {
            q.append(URLQueryItem(name: "host_mid", value: "\(hostMid)"))
        }
        if let offset, !offset.isEmpty {
            q.append(URLQueryItem(name: "offset", value: offset))
        }
        comps?.queryItems = q
        guard let url = comps?.url else { throw BilibiliError.invalidURL }

        let (data, _) = try await performGET(url: url, useCookie: true)
        let d = try unwrapBiliDataObject(data)
        let nextOffset = Self.string(d["offset"])
        let hasMore = (d["has_more"] as? Bool) ?? false
        let rawItems = d["items"] as? [[String: Any]] ?? []

        let items = rawItems.compactMap(Self.parseRichDynamicItem)
        return (items, nextOffset.isEmpty ? nil : nextOffset, hasMore)
    }

    private static func parseRichDynamicItem(_ entry: [String: Any]) -> BiliDynamicItem? {
        let idStr = Self.string(entry["id_str"])
        let dynType = Self.string(entry["type"])
        guard !idStr.isEmpty,
              let modules = entry["modules"] as? [String: Any] else { return nil }

        let author = modules["module_author"] as? [String: Any]
        let authorMid = Self.int64(author?["mid"])
        let authorName = Self.string(author?["name"])
        let authorFace = Self.normalizeURL(Self.string(author?["face"]))
        let pubTime = Self.string(author?["pub_time"])
        let pubAction = Self.string(author?["pub_action"])
        let pubTs = Self.double(author?["pub_ts"])

        let dyn = modules["module_dynamic"] as? [String: Any]
        let extracted = Self.extractDynamicBody(
            dyn: dyn,
            authorName: authorName,
            authorMid: authorMid,
            authorFace: authorFace,
            pubTs: pubTs
        )

        var origAuthorName: String?
        var origAuthorMid: Int64?
        var origText: String?
        var origVideoCard: BiliVideoCard?
        var origImages: [String] = []
        if let orig = entry["orig"] as? [String: Any],
           let origModules = orig["modules"] as? [String: Any] {
            let oa = origModules["module_author"] as? [String: Any]
            let oName = Self.string(oa?["name"])
            let oMid = Self.int64(oa?["mid"])
            let oFace = Self.normalizeURL(Self.string(oa?["face"]))
            let oPubTs = Self.double(oa?["pub_ts"])
            origAuthorName = oName.isEmpty ? nil : oName
            origAuthorMid = oMid > 0 ? oMid : nil
            let origBody = Self.extractDynamicBody(
                dyn: origModules["module_dynamic"] as? [String: Any],
                authorName: oName,
                authorMid: oMid,
                authorFace: oFace,
                pubTs: oPubTs
            )
            origText = origBody.text.isEmpty ? nil : origBody.text
            origVideoCard = origBody.videoCard
            origImages = origBody.images
        }

        // Skip totally empty unsupported system cards
        if extracted.text.isEmpty && extracted.videoCard == nil && extracted.images.isEmpty
            && origText == nil && origVideoCard == nil && origImages.isEmpty {
            return nil
        }

        let stat = modules["module_stat"] as? [String: Any]
        let forwardStat = stat?["forward"] as? [String: Any]
        let commentStat = stat?["comment"] as? [String: Any]
        let likeStat = stat?["like"] as? [String: Any]

        return BiliDynamicItem(
            id: idStr,
            type: dynType,
            authorMid: authorMid,
            authorName: authorName.isEmpty ? "UP 主" : authorName,
            authorFace: authorFace,
            pubTime: pubTime,
            pubAction: pubAction,
            text: extracted.text,
            videoCard: extracted.videoCard,
            images: extracted.images,
            origAuthorName: origAuthorName,
            origAuthorMid: origAuthorMid,
            origText: origText,
            origVideoCard: origVideoCard,
            origImages: origImages,
            forwardCount: Self.int64(forwardStat?["count"]),
            commentCount: Self.int64(commentStat?["count"]),
            likeCount: Self.int64(likeStat?["count"]),
            isLiked: (likeStat?["status"] as? Bool) ?? false
        )
    }

    private static func extractDynamicBody(
        dyn: [String: Any]?,
        authorName: String,
        authorMid: Int64,
        authorFace: String,
        pubTs: TimeInterval
    ) -> (text: String, videoCard: BiliVideoCard?, images: [String]) {
        var text = Self.string((dyn?["desc"] as? [String: Any])?["text"])
        var videoCard: BiliVideoCard?
        var images: [String] = []

        if let major = dyn?["major"] as? [String: Any] {
            if let archive = major["archive"] as? [String: Any] {
                let bvid = Self.string(archive["bvid"])
                let title = Self.string(archive["title"])
                if !bvid.isEmpty && !title.isEmpty {
                    let stat = archive["stat"] as? [String: Any]
                    let badgeText = Self.string((archive["badge"] as? [String: Any])?["text"])
                    videoCard = BiliVideoCard(
                        bvid: bvid,
                        aid: Self.int64(archive["aid"]),
                        title: title,
                        cover: Self.normalizeURL(Self.string(archive["cover"])),
                        durationSeconds: Self.parseDurationText(Self.string(archive["duration_text"])),
                        authorName: authorName,
                        authorMid: authorMid,
                        authorFace: authorFace,
                        viewCount: Self.parseCompactCount(Self.string(stat?["play"])),
                        danmuCount: Self.parseCompactCount(Self.string(stat?["danmaku"])),
                        pubDate: pubTs,
                        badge: badgeText.isEmpty ? nil : badgeText
                    )
                }
            } else if let pgc = major["pgc"] as? [String: Any] {
                let title = Self.string(pgc["title"])
                let epId = Self.int64(pgc["epid"])
                let seasonId = Self.int64(pgc["season_id"])
                if !title.isEmpty && (epId > 0 || seasonId > 0) {
                    videoCard = BiliVideoCard(
                        bvid: "",
                        title: title,
                        cover: Self.normalizeURL(Self.string(pgc["cover"])),
                        authorName: authorName.isEmpty ? "番剧更新" : authorName,
                        authorFace: authorFace,
                        pubDate: pubTs,
                        badge: "番剧",
                        isBangumi: true,
                        seasonId: seasonId > 0 ? seasonId : nil,
                        epId: epId > 0 ? epId : nil
                    )
                }
            } else if let draw = major["draw"] as? [String: Any],
                      let drawItems = draw["items"] as? [[String: Any]] {
                images = drawItems.compactMap { item in
                    let src = Self.normalizeURL(Self.string(item["src"]))
                    return src.isEmpty ? nil : src
                }
            } else if let opus = major["opus"] as? [String: Any] {
                if text.isEmpty {
                    let summary = Self.string((opus["summary"] as? [String: Any])?["text"])
                    let opusTitle = Self.string(opus["title"])
                    text = [opusTitle, summary].filter { !$0.isEmpty }.joined(separator: "\n")
                }
                if let pics = opus["pics"] as? [[String: Any]] {
                    images = pics.compactMap { pic in
                        let url = Self.normalizeURL(Self.string(pic["url"]))
                        return url.isEmpty ? nil : url
                    }
                }
            }
        }
        return (text, videoCard, images)
    }

    /// Likes or unlikes a Bilibili dynamic post.
    public func toggleDynamicLike(dynamicId: String, currentlyLiked: Bool) async throws -> Bool {
        guard isAuthenticated, let csrf = csrfToken, !csrf.isEmpty else {
            throw BilibiliError.loginRequired
        }
        guard let url = URL(string: "https://api.bilibili.com/x/dynamic/feed/operate/like?csrf=\(BiliWbiSigner.percentEncode(csrf))") else {
            throw BilibiliError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(Self.defaultReferer, forHTTPHeaderField: "Referer")
        req.setValue("https://www.bilibili.com", forHTTPHeaderField: "Origin")
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        if !rawCookieString.isEmpty {
            req.setValue(rawCookieString, forHTTPHeaderField: "Cookie")
        }
        let bodyObj: [String: Any] = [
            "dyn_id_str": dynamicId,
            "up": currentlyLiked ? 2 : 1
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: bodyObj)
        let (data, _) = try await session.data(for: req)
        try assertBiliSuccess(data)
        return !currentlyLiked
    }

    /// Adds a video to Bilibili Watch Later (稍后再看).
    public func addToWatchLater(bvid: String) async throws {
        guard isAuthenticated, let csrf = csrfToken, !csrf.isEmpty else {
            throw BilibiliError.loginRequired
        }
        guard let url = URL(string: "https://api.bilibili.com/x/v2/history/toview/add") else {
            throw BilibiliError.invalidURL
        }
        let (data, _) = try await performFormPOST(url: url, form: [
            "bvid": bvid,
            "csrf": csrf
        ])
        try assertBiliSuccess(data)
    }

    public func fetchFollowedBangumi(page: Int = 1) async throws -> [BiliBangumiCard] {
        guard isAuthenticated, let mid = profile?.mid, mid > 0 else { return [] }
        var comps = URLComponents(string: "https://api.bilibili.com/x/space/bangumi/follow/list")
        comps?.queryItems = [
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "pn", value: "\(max(1, page))"),
            URLQueryItem(name: "ps", value: "20"),
            URLQueryItem(name: "vmid", value: "\(mid)")
        ]
        guard let url = comps?.url else { throw BilibiliError.invalidURL }
        let (data, _) = try await performGET(url: url, useCookie: true)
        let d = try unwrapBiliDataObject(data)
        let list = d["list"] as? [[String: Any]] ?? []
        return list.compactMap { item in
            let sid = Self.int64(item["season_id"])
            let title = Self.string(item["title"])
            guard sid > 0, !title.isEmpty else { return nil }
            let newEp = item["new_ep"] as? [String: Any]
            let badge = Self.string(item["badge"])
            let progress = Self.string(item["progress"])
            return BiliBangumiCard(
                seasonId: sid,
                epId: Self.int64(newEp?["id"]) > 0 ? Self.int64(newEp?["id"]) : nil,
                title: title,
                cover: Self.normalizeURL(Self.string(item["cover"])),
                badge: badge.isEmpty ? nil : badge,
                indexShow: Self.string(newEp?["index_show"]),
                progressText: progress.isEmpty ? nil : progress,
                isFollowed: true
            )
        }
    }

    public func fetchPopularBangumi(page: Int = 1) async throws -> [BiliBangumiCard] {
        var comps = URLComponents(string: "https://api.bilibili.com/pgc/season/index/result")
        comps?.queryItems = [
            URLQueryItem(name: "season_type", value: "1"),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "order", value: "2"),
            URLQueryItem(name: "sort", value: "0"),
            URLQueryItem(name: "page", value: "\(max(1, page))"),
            URLQueryItem(name: "pagesize", value: "20")
        ]
        guard let url = comps?.url else { throw BilibiliError.invalidURL }
        let (data, _) = try await performGET(url: url, useCookie: true)
        let d = try unwrapBiliDataObject(data)
        let list = d["list"] as? [[String: Any]] ?? []
        return list.compactMap { item in
            let sid = Self.int64(item["season_id"])
            let title = Self.string(item["title"])
            guard sid > 0, !title.isEmpty else { return nil }
            let badge = Self.string(item["badge"])
            let score = Self.string(item["score"])
            return BiliBangumiCard(
                seasonId: sid,
                title: title,
                cover: Self.normalizeURL(Self.string(item["cover"])),
                badge: badge.isEmpty ? nil : badge,
                indexShow: Self.string(item["index_show"]),
                score: score.isEmpty ? nil : score,
                isFollowed: false
            )
        }
    }

    public func fetchFavoriteFolders() async throws -> [BiliFavoriteFolder] {
        guard isAuthenticated else { throw BilibiliError.loginRequired }
        var mid = profile?.mid ?? 0
        if mid <= 0 {
            mid = (try? await refreshAccountAndWbiKeys())?.mid ?? 0
        }
        guard mid > 0 else { throw BilibiliError.loginRequired }

        var comps = URLComponents(string: "https://api.bilibili.com/x/v3/fav/folder/created/list-all")
        comps?.queryItems = [URLQueryItem(name: "up_mid", value: "\(mid)")]
        guard let url = comps?.url else { throw BilibiliError.invalidURL }

        let (data, _) = try await performGET(url: url, useCookie: true)
        let d = try unwrapBiliDataObject(data)
        let list = d["list"] as? [[String: Any]] ?? []
        return list.compactMap { item in
            let id = Self.int64(item["id"])
            let title = Self.string(item["title"])
            guard id > 0, !title.isEmpty else { return nil }
            return BiliFavoriteFolder(
                id: id,
                title: title,
                mediaCount: Self.int(item["media_count"])
            )
        }
    }

    public func fetchFavoriteVideos(folderId: Int64, page: Int = 1) async throws -> (items: [BiliVideoCard], hasMore: Bool) {
        guard isAuthenticated else { throw BilibiliError.loginRequired }
        var comps = URLComponents(string: "https://api.bilibili.com/x/v3/fav/resource/list")
        comps?.queryItems = [
            URLQueryItem(name: "media_id", value: "\(folderId)"),
            URLQueryItem(name: "pn", value: "\(max(1, page))"),
            URLQueryItem(name: "ps", value: "20"),
            URLQueryItem(name: "platform", value: "web")
        ]
        guard let url = comps?.url else { throw BilibiliError.invalidURL }

        let (data, _) = try await performGET(url: url, useCookie: true)
        let d = try unwrapBiliDataObject(data)
        let hasMore = (d["has_more"] as? Bool) ?? false
        let medias = d["medias"] as? [[String: Any]] ?? []

        let cards: [BiliVideoCard] = medias.compactMap { item in
            let bvid = Self.string(item["bvid"])
            let title = Self.string(item["title"])
            guard !bvid.isEmpty, !title.isEmpty, title != "已失效视频" else { return nil }
            let upper = item["upper"] as? [String: Any]
            let cnt = item["cnt_info"] as? [String: Any]
            return BiliVideoCard(
                bvid: bvid,
                aid: Self.int64(item["id"]),
                title: title,
                cover: Self.normalizeURL(Self.string(item["cover"])),
                durationSeconds: Self.int(item["duration"]),
                authorName: Self.string(upper?["name"]),
                authorMid: Self.int64(upper?["mid"]),
                authorFace: Self.normalizeURL(Self.string(upper?["face"])),
                viewCount: Self.int64(cnt?["play"]),
                danmuCount: Self.int64(cnt?["danmaku"]),
                pubDate: Self.double(item["pubtime"])
            )
        }
        return (cards, hasMore)
    }

    public func fetchWatchLater() async throws -> [BiliVideoCard] {
        guard isAuthenticated else { throw BilibiliError.loginRequired }
        guard let url = URL(string: "https://api.bilibili.com/x/v2/history/toview/web") else {
            throw BilibiliError.invalidURL
        }
        let (data, _) = try await performGET(url: url, useCookie: true)
        let d = try unwrapBiliDataObject(data)
        let list = d["list"] as? [[String: Any]] ?? []
        return list.compactMap { item in
            let bvid = Self.string(item["bvid"])
            let title = Self.string(item["title"])
            guard !bvid.isEmpty, !title.isEmpty else { return nil }
            let owner = item["owner"] as? [String: Any]
            let stat = item["stat"] as? [String: Any]
            let prog = Self.int(item["progress"])
            return BiliVideoCard(
                bvid: bvid,
                aid: Self.int64(item["aid"]),
                cid: Self.int64(item["cid"]),
                title: title,
                cover: Self.normalizeURL(Self.string(item["pic"])),
                durationSeconds: Self.int(item["duration"]),
                authorName: Self.string(owner?["name"]),
                authorMid: Self.int64(owner?["mid"]),
                authorFace: Self.normalizeURL(Self.string(owner?["face"])),
                viewCount: Self.int64(stat?["view"]),
                danmuCount: Self.int64(stat?["danmaku"]),
                pubDate: Self.double(item["pubdate"]),
                progressSeconds: prog > 0 ? prog : nil
            )
        }
    }

    public func fetchCloudHistory(maxCursor: Int64 = 0, viewAt: Int64 = 0) async throws -> (items: [BiliVideoCard], nextMax: Int64, nextViewAt: Int64, hasMore: Bool) {
        guard isAuthenticated else { throw BilibiliError.loginRequired }
        var comps = URLComponents(string: "https://api.bilibili.com/x/web-interface/history/cursor")
        var q: [URLQueryItem] = [
            URLQueryItem(name: "ps", value: "20"),
            URLQueryItem(name: "type", value: "archive")
        ]
        if maxCursor > 0 { q.append(URLQueryItem(name: "max", value: "\(maxCursor)")) }
        if viewAt > 0 { q.append(URLQueryItem(name: "view_at", value: "\(viewAt)")) }
        comps?.queryItems = q
        guard let url = comps?.url else { throw BilibiliError.invalidURL }

        let (data, _) = try await performGET(url: url, useCookie: true)
        let d = try unwrapBiliDataObject(data)
        let cursor = d["cursor"] as? [String: Any]
        let nextMax = Self.int64(cursor?["max"])
        let nextViewAt = Self.int64(cursor?["view_at"])
        let list = d["list"] as? [[String: Any]] ?? []

        let cards: [BiliVideoCard] = list.compactMap { item in
            let hist = item["history"] as? [String: Any]
            let bvid = Self.string(hist?["bvid"])
            let epid = Self.int64(hist?["epid"])
            let oid = Self.int64(hist?["oid"])
            let cid = Self.int64(hist?["cid"])
            let title = Self.string(item["title"])
            guard !title.isEmpty, !bvid.isEmpty || epid > 0 else { return nil }
            let prog = Self.int(item["progress"])
            let isPgc = Self.string(hist?["business"]) == "pgc"
            let badge = Self.string(item["badge"])
            return BiliVideoCard(
                bvid: bvid,
                aid: oid,
                cid: cid,
                title: title,
                cover: Self.normalizeURL(Self.string(item["cover"])),
                durationSeconds: Self.int(item["duration"]),
                authorName: Self.string(item["author_name"]),
                authorMid: Self.int64(item["author_mid"]),
                authorFace: Self.normalizeURL(Self.string(item["author_face"])),
                pubDate: Self.double(item["view_at"]),
                badge: badge.isEmpty ? nil : badge,
                progressSeconds: prog != 0 ? prog : nil,
                isBangumi: isPgc,
                seasonId: isPgc ? oid : nil,
                epId: epid > 0 ? epid : nil
            )
        }
        return (cards, nextMax, nextViewAt, !cards.isEmpty && nextViewAt > 0)
    }

    // MARK: - Bilibili Dedicated Search (Wbi)

    public func searchVideos(keyword: String, order: BiliSearchOrder = .totalrank, page: Int = 1) async throws -> [BiliVideoCard] {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return [] }
        await ensureDeviceFingerprints()
        let url = try await buildWbiSignedURL(
            base: "https://api.bilibili.com/x/web-interface/wbi/search/type",
            params: [
                "search_type": BiliSearchScope.video.rawValue,
                "keyword": kw,
                "order": order.rawValue,
                "page": "\(max(1, page))"
            ]
        )
        let (data, _) = try await performGET(url: url, useCookie: true)
        let d = try unwrapBiliDataObject(data)
        let results = d["result"] as? [[String: Any]] ?? []
        return results.compactMap { item in
            let bvid = Self.string(item["bvid"])
            let title = BiliNumberFormatter.stripHTMLTags(Self.string(item["title"]))
            guard !bvid.isEmpty, !title.isEmpty else { return nil }
            return BiliVideoCard(
                bvid: bvid,
                aid: Self.int64(item["aid"]),
                title: title,
                cover: Self.normalizeURL(Self.string(item["pic"])),
                durationSeconds: Self.parseDurationText(Self.string(item["duration"])),
                authorName: Self.string(item["author"]),
                authorMid: Self.int64(item["mid"]),
                authorFace: Self.normalizeURL(Self.string(item["upic"])),
                viewCount: Self.int64(item["play"]),
                danmuCount: Self.int64(item["video_review"]),
                pubDate: Self.double(item["pubdate"])
            )
        }
    }

    public func searchBangumi(keyword: String, page: Int = 1) async throws -> [BiliBangumiCard] {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return [] }
        await ensureDeviceFingerprints()
        let url = try await buildWbiSignedURL(
            base: "https://api.bilibili.com/x/web-interface/wbi/search/type",
            params: [
                "search_type": BiliSearchScope.bangumi.rawValue,
                "keyword": kw,
                "page": "\(max(1, page))"
            ]
        )
        let (data, _) = try await performGET(url: url, useCookie: true)
        let d = try unwrapBiliDataObject(data)
        let results = d["result"] as? [[String: Any]] ?? []
        return results.compactMap { item in
            let sid = Self.int64(item["season_id"])
            let title = BiliNumberFormatter.stripHTMLTags(Self.string(item["title"]))
            guard sid > 0, !title.isEmpty else { return nil }
            let mediaScore = item["media_score"] as? [String: Any]
            let scoreVal = Self.double(mediaScore?["score"])
            return BiliBangumiCard(
                seasonId: sid,
                title: title,
                cover: Self.normalizeURL(Self.string(item["cover"])),
                badge: Self.string(item["season_type_name"]).isEmpty ? "番剧" : Self.string(item["season_type_name"]),
                indexShow: Self.string(item["index_show"]),
                score: scoreVal > 0 ? String(format: "%.1f", scoreVal) : nil
            )
        }
    }

    public func searchUsers(keyword: String, page: Int = 1) async throws -> [BiliSearchUserItem] {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return [] }
        await ensureDeviceFingerprints()
        let url = try await buildWbiSignedURL(
            base: "https://api.bilibili.com/x/web-interface/wbi/search/type",
            params: [
                "search_type": BiliSearchScope.user.rawValue,
                "keyword": kw,
                "page": "\(max(1, page))"
            ]
        )
        let (data, _) = try await performGET(url: url, useCookie: true)
        let d = try unwrapBiliDataObject(data)
        let results = d["result"] as? [[String: Any]] ?? []
        return results.compactMap { item in
            let mid = Self.int64(item["mid"])
            let uname = BiliNumberFormatter.stripHTMLTags(Self.string(item["uname"]))
            guard mid > 0, !uname.isEmpty else { return nil }
            return BiliSearchUserItem(
                mid: mid,
                uname: uname,
                face: Self.normalizeURL(Self.string(item["upic"])),
                sign: Self.string(item["usign"]),
                fans: Self.int64(item["fans"]),
                videos: Self.int(item["videos"])
            )
        }
    }

    // MARK: - Video & Bangumi Detail

    public func fetchVideoDetail(bvid: String) async throws -> BiliVideoDetail {
        var comps = URLComponents(string: "https://api.bilibili.com/x/web-interface/view")
        comps?.queryItems = [URLQueryItem(name: "bvid", value: bvid)]
        guard let url = comps?.url else { throw BilibiliError.invalidURL }

        let (data, _) = try await performGET(url: url, useCookie: true)
        let d = try unwrapBiliDataObject(data)
        let aid = Self.int64(d["aid"])
        let resolvedBvid = Self.string(d["bvid"]).isEmpty ? bvid : Self.string(d["bvid"])
        let cid = Self.int64(d["cid"])
        let owner = d["owner"] as? [String: Any]
        let stat = d["stat"] as? [String: Any]

        let rawPages = d["pages"] as? [[String: Any]] ?? []
        let parts: [BiliVideoPart] = rawPages.enumerated().map { idx, page in
            let pNum = Self.int(page["page"])
            let partTitle = Self.string(page["part"]).trimmingCharacters(in: .whitespacesAndNewlines)
            return BiliVideoPart(
                index: idx,
                bvid: resolvedBvid,
                aid: aid,
                cid: Self.int64(page["cid"]),
                title: partTitle.isEmpty ? "第 \(max(1, pNum)) 段" : partTitle,
                durationSeconds: Self.int(page["duration"])
            )
        }

        // Parse UGC Season (合集) if present
        var seasonTitle: String?
        var seasonEpisodes: [BiliVideoPart] = []
        if let ugcSeason = d["ugc_season"] as? [String: Any] {
            seasonTitle = Self.string(ugcSeason["title"])
            let sections = ugcSeason["sections"] as? [[String: Any]] ?? []
            var runningIdx = 0
            for section in sections {
                let eps = section["episodes"] as? [[String: Any]] ?? []
                for ep in eps {
                    let arc = ep["arc"] as? [String: Any]
                    let epBvid = Self.string(ep["bvid"])
                    let epAid = Self.int64(ep["aid"])
                    let epCid = Self.int64(ep["cid"])
                    let epTitle = Self.string(ep["title"])
                    if !epBvid.isEmpty && epCid > 0 {
                        seasonEpisodes.append(
                            BiliVideoPart(
                                index: runningIdx,
                                bvid: epBvid,
                                aid: epAid,
                                cid: epCid,
                                title: epTitle.isEmpty ? "第 \(runningIdx + 1) 集" : epTitle,
                                durationSeconds: Self.int(arc?["duration"])
                            )
                        )
                        runningIdx += 1
                    }
                }
            }
        }

        return BiliVideoDetail(
            aid: aid,
            bvid: resolvedBvid,
            cid: cid,
            title: Self.string(d["title"]),
            desc: Self.string(d["desc"]),
            cover: Self.normalizeURL(Self.string(d["pic"])),
            durationSeconds: Self.int(d["duration"]),
            ownerName: Self.string(owner?["name"]),
            ownerMid: Self.int64(owner?["mid"]),
            ownerFace: Self.normalizeURL(Self.string(owner?["face"])),
            viewCount: Self.int64(stat?["view"]),
            danmuCount: Self.int64(stat?["danmaku"]),
            likeCount: Self.int64(stat?["like"]),
            coinCount: Self.int64(stat?["coin"]),
            favoriteCount: Self.int64(stat?["favorite"]),
            pubDate: Self.double(d["pubdate"]),
            parts: parts.isEmpty
                ? [BiliVideoPart(index: 0, bvid: resolvedBvid, aid: aid, cid: cid, title: "正片", durationSeconds: Self.int(d["duration"]))]
                : parts,
            seasonTitle: seasonTitle?.isEmpty == false ? seasonTitle : nil,
            seasonEpisodes: seasonEpisodes
        )
    }

    public func fetchBangumiDetail(seasonId: Int64? = nil, epId: Int64? = nil) async throws -> BiliVideoDetail {
        var comps = URLComponents(string: "https://api.bilibili.com/pgc/view/web/season")
        if let epId, epId > 0 {
            comps?.queryItems = [URLQueryItem(name: "ep_id", value: "\(epId)")]
        } else if let seasonId, seasonId > 0 {
            comps?.queryItems = [URLQueryItem(name: "season_id", value: "\(seasonId)")]
        } else {
            throw BilibiliError.invalidURL
        }
        guard let url = comps?.url else { throw BilibiliError.invalidURL }

        let (data, _) = try await performGET(url: url, useCookie: true)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw BilibiliError.decodingFailed("番剧详情解析失败")
        }
        let code = Self.int(root["code"])
        if code != 0 {
            throw BilibiliError.apiError(code: code, message: Self.string(root["message"]))
        }
        guard let result = root["result"] as? [String: Any] else {
            throw BilibiliError.decodingFailed("番剧详情缺少 result")
        }

        let sid = Self.int64(result["season_id"])
        let stat = result["stat"] as? [String: Any]
        let rawEps = result["episodes"] as? [[String: Any]] ?? []
        let parts: [BiliVideoPart] = rawEps.enumerated().map { idx, ep in
            let epTitle = Self.string(ep["title"])
            let longTitle = Self.string(ep["long_title"])
            let displayTitle = longTitle.isEmpty ? "第\(epTitle)话" : "第\(epTitle)话 \(longTitle)"
            let badge = Self.string(ep["badge"])
            return BiliVideoPart(
                index: idx,
                bvid: Self.string(ep["bvid"]),
                aid: Self.int64(ep["aid"]),
                cid: Self.int64(ep["cid"]),
                epId: Self.int64(ep["id"]),
                title: displayTitle,
                durationSeconds: Self.int(ep["duration"]) / 1000,
                badge: badge.isEmpty ? nil : badge
            )
        }
        let first = parts.first
        return BiliVideoDetail(
            aid: first?.aid ?? 0,
            bvid: first?.bvid ?? "",
            cid: first?.cid ?? 0,
            title: Self.string(result["title"]),
            desc: Self.string(result["evaluate"]),
            cover: Self.normalizeURL(Self.string(result["cover"])),
            durationSeconds: first?.durationSeconds ?? 0,
            ownerName: Self.string(result["season_title"]).isEmpty ? "哔哩哔哩番剧" : Self.string(result["season_title"]),
            ownerMid: 0,
            ownerFace: "",
            viewCount: Self.int64(stat?["views"]),
            danmuCount: Self.int64(stat?["danmakus"]),
            likeCount: Self.int64(stat?["likes"]),
            coinCount: Self.int64(stat?["coins"]),
            favoriteCount: Self.int64(stat?["favorites"]),
            pubDate: 0,
            parts: parts,
            isBangumi: true,
            seasonId: sid
        )
    }

    public func fetchRelatedVideos(bvid: String) async throws -> [BiliVideoCard] {
        var comps = URLComponents(string: "https://api.bilibili.com/x/web-interface/archive/related")
        comps?.queryItems = [URLQueryItem(name: "bvid", value: bvid)]
        guard let url = comps?.url else { return [] }

        let (data, _) = try await performGET(url: url, useCookie: true)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["data"] as? [[String: Any]] else { return [] }

        return list.prefix(16).compactMap { item in
            let b = Self.string(item["bvid"])
            let title = Self.string(item["title"])
            guard !b.isEmpty, !title.isEmpty else { return nil }
            let owner = item["owner"] as? [String: Any]
            let stat = item["stat"] as? [String: Any]
            return BiliVideoCard(
                bvid: b,
                aid: Self.int64(item["aid"]),
                cid: Self.int64(item["cid"]),
                title: title,
                cover: Self.normalizeURL(Self.string(item["pic"])),
                durationSeconds: Self.int(item["duration"]),
                authorName: Self.string(owner?["name"]),
                authorMid: Self.int64(owner?["mid"]),
                authorFace: Self.normalizeURL(Self.string(owner?["face"])),
                viewCount: Self.int64(stat?["view"]),
                danmuCount: Self.int64(stat?["danmaku"]),
                pubDate: Self.double(item["pubdate"])
            )
        }
    }

    // MARK: - High-Quality DASH PlayURL (Wbi + 4K / HDR / Dolby / Hi-Res)

    public func resolvePlayback(
        aid: Int64,
        bvid: String,
        cid: Int64,
        epId: Int64? = nil,
        isBangumi: Bool = false,
        preferredQn: Int = 127,
        preferredAudioId: Int? = nil
    ) async throws -> BiliPlayableBundle {
        await ensureDeviceFingerprints()

        let url: URL
        if isBangumi, let epId, epId > 0 {
            var comps = URLComponents(string: "https://api.bilibili.com/pgc/player/web/playurl")
            comps?.queryItems = [
                URLQueryItem(name: "ep_id", value: "\(epId)"),
                URLQueryItem(name: "cid", value: "\(cid)"),
                URLQueryItem(name: "qn", value: "\(preferredQn)"),
                URLQueryItem(name: "fnver", value: "0"),
                URLQueryItem(name: "fnval", value: "4048"),
                URLQueryItem(name: "fourk", value: "1")
            ]
            guard let u = comps?.url else { throw BilibiliError.invalidURL }
            url = u
        } else {
            url = try await buildWbiSignedURL(
                base: "https://api.bilibili.com/x/player/wbi/playurl",
                params: [
                    "bvid": bvid,
                    "cid": "\(cid)",
                    "qn": "\(preferredQn)",
                    "fnver": "0",
                    "fnval": "4048",
                    "fourk": "1"
                ]
            )
        }

        let (data, _) = try await performGET(url: url, useCookie: true)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw BilibiliError.decodingFailed("playurl JSON 无效")
        }
        let code = Self.int(root["code"])
        if code != 0 {
            throw BilibiliError.apiError(code: code, message: Self.string(root["message"]))
        }

        guard let payload = (root["data"] as? [String: Any]) ?? (root["result"] as? [String: Any]) else {
            throw BilibiliError.emptyPlayStream
        }

        // Accept quality list + descriptions
        let acceptQualities = (payload["accept_quality"] as? [Int]) ?? []
        let acceptDescs = (payload["accept_description"] as? [String]) ?? []
        var descMap: [Int: String] = [:]
        for (i, qn) in acceptQualities.enumerated() where i < acceptDescs.count {
            descMap[qn] = acceptDescs[i]
        }

        let timelengthMs = Self.double(payload["timelength"])
        var durationSeconds = timelengthMs > 0 ? timelengthMs / 1000.0 : 0

        var videoStreams: [BiliDashStream] = []
        var audioStreams: [BiliDashStream] = []

        if let dash = payload["dash"] as? [String: Any] {
            let dashDur = Self.double(dash["duration"])
            if dashDur > 0 { durationSeconds = dashDur }

            let rawVideos = dash["video"] as? [[String: Any]] ?? []
            videoStreams = rawVideos.compactMap { Self.parseDashStream($0) }

            let rawAudios = dash["audio"] as? [[String: Any]] ?? []
            audioStreams.append(contentsOf: rawAudios.compactMap { Self.parseDashStream($0) })

            if let dolby = dash["dolby"] as? [String: Any],
               let dolbyAudios = dolby["audio"] as? [[String: Any]] {
                audioStreams.append(contentsOf: dolbyAudios.compactMap { Self.parseDashStream($0) })
            }
            if let flac = dash["flac"] as? [String: Any],
               let flacAudio = flac["audio"] as? [String: Any],
               let parsedFlac = Self.parseDashStream(flacAudio) {
                audioStreams.append(parsedFlac)
            }
        }

        // Deduplicate & sort available quality options from actual returned DASH video tracks
        let uniqueQns = Array(Set(videoStreams.map(\.qn))).sorted(by: >)
        let qualityOptions: [BiliQualityOption] = uniqueQns.map { qn in
            let bestStream = Self.pickBestVideoStream(from: videoStreams, targetQn: qn)
            return BiliQualityOption(
                qn: qn,
                description: descMap[qn] ?? BiliQualityOption.defaultTitle(for: qn),
                isHDR: qn == 125 || qn == 126,
                isDolbyVision: qn == 126,
                codecLabel: bestStream?.codecShortName ?? ""
            )
        }

        // Sort audio streams highest quality first (Hi-Res 30251 / Dolby 30250 / 192K 30280 / 132K / 64K)
        audioStreams.sort { lhs, rhs in
            if lhs.bandwidth != rhs.bandwidth { return lhs.bandwidth > rhs.bandwidth }
            return lhs.qn > rhs.qn
        }

        var durlFallback: String?
        if let durls = payload["durl"] as? [[String: Any]], let first = durls.first {
            let u = Self.string(first["url"])
            if !u.isEmpty { durlFallback = u }
        }

        let selectedVideo = Self.pickBestVideoStream(from: videoStreams, targetQn: preferredQn)
        let selectedAudio: BiliDashStream?
        if let preferredAudioId, let matched = audioStreams.first(where: { $0.qn == preferredAudioId }) {
            selectedAudio = matched
        } else {
            // Prefer highest-bitrate standard AAC (mp4a) for universal VideoToolbox + AVPlayer/FFmpeg compatibility;
            // Dolby/FLAC remain selectable in the audio picker.
            selectedAudio = audioStreams.first(where: { $0.codecs.lowercased().contains("mp4a") }) ?? audioStreams.first
        }

        // Build headers for CDN fetches (include Cookie when available for VIP / 4K streams)
        var cdnHeaders = Self.playbackHeaders
        let cookieStr = rawCookieString
        if !cookieStr.isEmpty {
            cdnHeaders["Cookie"] = cookieStr
        }

        var stagedMPDURL: URL?
        var hlsProxyURL: URL?
        var durlProxyURL: URL?

        if let selectedVideo {
            // Fetch tiny `sidx` boxes in parallel to transmux Bilibili DASH `.m4s` into RFC 8216 fMP4 HLS
            // playable by BOTH Apple native AVPlayer (VideoToolbox 4K/HDR) and FFmpeg (KSMEPlayer).
            async let videoSidx = fetchSidxSegments(for: selectedVideo, headers: cdnHeaders)
            async let audioSidx = fetchOptionalSidxSegments(for: selectedAudio, headers: cdnHeaders)
            let (vSegs, aSegs) = await (videoSidx, audioSidx)

            let proxyURLs = await BiliLocalMediaServer.shared.registerDashSession(
                video: selectedVideo,
                audio: selectedAudio,
                videoSegments: vSegs,
                audioSegments: aSegs,
                durlFallbackURL: durlFallback,
                durationSeconds: durationSeconds,
                headers: cdnHeaders
            )
            hlsProxyURL = proxyURLs.hlsMasterURL
            durlProxyURL = proxyURLs.durlProxyURL

            let mpdContent = BiliMPDGenerator.generateMPD(
                video: selectedVideo,
                audio: selectedAudio,
                durationSeconds: durationSeconds
            )
            stagedMPDURL = try? writeTemporaryMPD(content: mpdContent, bvid: bvid, cid: cid, qn: selectedVideo.qn)
        }

        // If DASH sidx transmuxing couldn't produce an HLS URL, automatically fetch a direct muxed MP4 (`durl`) fallback
        if hlsProxyURL == nil {
            if let existingDurl = durlFallback, !existingDurl.isEmpty {
                durlProxyURL = await BiliLocalMediaServer.shared.registerDirectStream(
                    primaryURL: existingDurl,
                    headers: cdnHeaders
                )
            } else if let fetchedDurl = await fetchDirectMP4Fallback(
                bvid: bvid,
                cid: cid,
                epId: epId,
                isBangumi: isBangumi,
                preferredQn: min(preferredQn, 80)
            ) {
                durlFallback = fetchedDurl.primary
                durlProxyURL = await BiliLocalMediaServer.shared.registerDirectStream(
                    primaryURL: fetchedDurl.primary,
                    backupURLs: fetchedDurl.backups,
                    headers: cdnHeaders
                )
            }
        }

        guard hlsProxyURL != nil || durlProxyURL != nil || stagedMPDURL != nil || durlFallback != nil else {
            throw BilibiliError.emptyPlayStream
        }

        return BiliPlayableBundle(
            aid: aid,
            bvid: bvid,
            cid: cid,
            epId: epId,
            durationSeconds: durationSeconds,
            videoStreams: videoStreams,
            audioStreams: audioStreams,
            qualityOptions: qualityOptions,
            activeQn: selectedVideo?.qn ?? Self.int(payload["quality"]),
            activeAudioId: selectedAudio?.qn ?? 0,
            activeVideoCodecId: selectedVideo?.codecid ?? 7,
            durlFallbackURL: durlFallback,
            stagedMPDURL: stagedMPDURL,
            hlsProxyURL: hlsProxyURL,
            durlProxyURL: durlProxyURL,
            headers: cdnHeaders
        )
    }

    /// Resolves a single-file muxed MP4 stream (`fnval=1`) behind the local proxy as a guaranteed compatibility fallback.
    public func resolveDirectMP4Playback(
        bvid: String,
        cid: Int64,
        epId: Int64? = nil,
        isBangumi: Bool = false,
        preferredQn: Int = 80
    ) async throws -> (url: URL, headers: [String: String]) {
        await ensureDeviceFingerprints()
        var cdnHeaders = Self.playbackHeaders
        let cookieStr = rawCookieString
        if !cookieStr.isEmpty {
            cdnHeaders["Cookie"] = cookieStr
        }

        guard let direct = await fetchDirectMP4Fallback(
            bvid: bvid,
            cid: cid,
            epId: epId,
            isBangumi: isBangumi,
            preferredQn: preferredQn
        ) else {
            throw BilibiliError.emptyPlayStream
        }

        if let proxied = await BiliLocalMediaServer.shared.registerDirectStream(
            primaryURL: direct.primary,
            backupURLs: direct.backups,
            headers: cdnHeaders
        ) {
            return (proxied, cdnHeaders)
        }
        guard let directURL = URL(string: direct.primary) else {
            throw BilibiliError.emptyPlayStream
        }
        return (directURL, cdnHeaders)
    }

    // Request a self-contained file. Session-local DASH/HLS proxy URLs expire on restart.
    func offlineMP4(bvid: String, cid: Int64, epId: Int64?, isBangumi: Bool, qn: Int) async throws -> URL {
        await ensureDeviceFingerprints()
        guard let direct = await fetchDirectMP4Fallback(bvid: bvid, cid: cid, epId: epId,
                                                        isBangumi: isBangumi, preferredQn: min(80, qn),
                                                        requireSingleFile: true),
              let url = URL(string: direct.primary), ["https", "http"].contains(url.scheme ?? "") else {
            throw BilibiliError.emptyPlayStream
        }
        return url
    }

    private func fetchDirectMP4Fallback(
        bvid: String,
        cid: Int64,
        epId: Int64?,
        isBangumi: Bool,
        preferredQn: Int,
        requireSingleFile: Bool = false
    ) async -> (primary: String, backups: [String])? {
        // Try standard `fnval=1` (MP4) first, then `platform=html5&high_quality=1` (works even without login)
        var candidateURLs: [URL] = []
        if isBangumi, let epId, epId > 0 {
            var c = URLComponents(string: "https://api.bilibili.com/pgc/player/web/playurl")
            c?.queryItems = [
                URLQueryItem(name: "ep_id", value: "\(epId)"),
                URLQueryItem(name: "cid", value: "\(cid)"),
                URLQueryItem(name: "qn", value: "\(preferredQn)"),
                URLQueryItem(name: "fnver", value: "0"),
                URLQueryItem(name: "fnval", value: "1")
            ]
            if let u = c?.url { candidateURLs.append(u) }
        } else {
            if let u = try? await buildWbiSignedURL(
                base: "https://api.bilibili.com/x/player/wbi/playurl",
                params: [
                    "bvid": bvid,
                    "cid": "\(cid)",
                    "qn": "\(preferredQn)",
                    "fnver": "0",
                    "fnval": "1",
                    "platform": "html5",
                    "high_quality": "1"
                ]
            ) {
                candidateURLs.append(u)
            }
            var c2 = URLComponents(string: "https://api.bilibili.com/x/player/playurl")
            c2?.queryItems = [
                URLQueryItem(name: "bvid", value: bvid),
                URLQueryItem(name: "cid", value: "\(cid)"),
                URLQueryItem(name: "qn", value: "\(preferredQn)"),
                URLQueryItem(name: "fnval", value: "1"),
                URLQueryItem(name: "platform", value: "html5"),
                URLQueryItem(name: "high_quality", value: "1")
            ]
            if let u = c2?.url { candidateURLs.append(u) }
        }

        for url in candidateURLs {
            guard let (data, _) = try? await performGET(url: url, useCookie: true),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  Self.int(root["code"]) == 0,
                  let payload = (root["data"] as? [String: Any]) ?? (root["result"] as? [String: Any]),
                  let durls = payload["durl"] as? [[String: Any]],
                  !requireSingleFile || durls.count == 1,
                  let first = durls.first else {
                continue
            }
            let primary = Self.string(first["url"])
            let backups = (first["backup_url"] as? [String]) ?? []
            if !primary.isEmpty {
                return (primary, backups)
            }
        }
        return nil
    }

    /// Prioritizes official Bilibili `upos-*` / `cn-*` CDN mirrors ahead of slow/throttled PCDN/MCDN edge nodes.
    public nonisolated static func prioritizeCDNURLs(_ urls: [String]) -> [String] {
        var unique: [String] = []
        for raw in urls {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && !unique.contains(trimmed) {
                unique.append(trimmed)
            }
        }
        return unique.sorted { lhs, rhs in
            cdnPriorityRank(lhs) < cdnPriorityRank(rhs)
        }
    }

    private nonisolated static func cdnPriorityRank(_ rawURL: String) -> Int {
        guard let url = URL(string: rawURL), let host = url.host?.lowercased() else { return 99 }
        // Deprioritize PCDN / MCDN / non-standard port consumer nodes that stall frequently on 4K DASH
        if host.contains(".mcdn.bilivideo.") || host.contains("szbdyd.com") || host.contains("pcdn") {
            return 50
        }
        if let port = url.port, port != 80 && port != 443 {
            return 45
        }
        if host.hasPrefix("upos-") || host.contains("mirrorali") || host.contains("mirrorcos") || host.contains("mirrorhw") {
            return 10
        }
        if host.hasPrefix("cn-") || host.contains("bilivideo.com") || host.contains("bilivideo.cn") {
            return 20
        }
        return 30
    }

    private func fetchOptionalSidxSegments(for stream: BiliDashStream?, headers: [String: String]) async -> [BiliSidxSegment] {
        guard let stream else { return [] }
        return await fetchSidxSegments(for: stream, headers: headers)
    }

    private func fetchSidxSegments(for stream: BiliDashStream, headers: [String: String]) async -> [BiliSidxSegment] {
        guard let indexParsed = BiliHLSManifestBuilder.parseByteRange(stream.indexRange),
              BiliHLSManifestBuilder.parseByteRange(stream.initRange) != nil else {
            return []
        }

        let candidates = Self.prioritizeCDNURLs([stream.baseUrl] + stream.backupUrls)

        for rawURL in candidates {
            guard let url = URL(string: rawURL) else { continue }
            var req = URLRequest(url: url, timeoutInterval: 2.5)
            req.httpMethod = "GET"
            for (k, v) in headers {
                req.setValue(v, forHTTPHeaderField: k)
            }
            req.setValue("bytes=\(indexParsed.start)-\(indexParsed.end)", forHTTPHeaderField: "Range")

            if let (data, resp) = try? await session.data(for: req),
               let http = resp as? HTTPURLResponse,
               (http.statusCode == 206 || (http.statusCode == 200 && data.count <= 262_144)) {
                let segs = BiliHLSManifestBuilder.parseSidxBox(data: data, indexRangeStart: indexParsed.start)
                if !segs.isEmpty {
                    return segs
                }
            }
        }
        return []
    }

    private func writeTemporaryMPD(content: String, bvid: String, cid: Int64, qn: Int) throws -> URL {
        try? FileManager.default.createDirectory(at: mpdDirectory, withIntermediateDirectories: true)
        // Prune old manifests to keep temp storage tiny
        if let existing = try? FileManager.default.contentsOfDirectory(at: mpdDirectory, includingPropertiesForKeys: nil),
           existing.count > 12 {
            for old in existing.dropLast(6) {
                try? FileManager.default.removeItem(at: old)
            }
        }
        let filename = "bili-\(bvid.isEmpty ? "pgc" : bvid)-\(cid)-\(qn)-\(Int(Date().timeIntervalSince1970)).mpd"
        let fileURL = mpdDirectory.appendingPathComponent(filename)
        try Data(content.utf8).write(to: fileURL, options: .atomic)
        return fileURL
    }

    private static func pickBestVideoStream(from streams: [BiliDashStream], targetQn: Int) -> BiliDashStream? {
        guard !streams.isEmpty else { return nil }
        let exact = streams.filter { $0.qn == targetQn }
        let candidates: [BiliDashStream]
        if !exact.isEmpty {
            candidates = exact
        } else {
            let maxAvailableQn = streams.map(\.qn).max() ?? 80
            candidates = streams.filter { $0.qn == maxAvailableQn }
        }
        return candidates.max { lhs, rhs in
            if lhs.hardwareCodecPriority != rhs.hardwareCodecPriority {
                return lhs.hardwareCodecPriority < rhs.hardwareCodecPriority
            }
            return lhs.bandwidth < rhs.bandwidth
        }
    }

    private static func parseDashStream(_ raw: [String: Any]) -> BiliDashStream? {
        let baseUrl = Self.string(raw["baseUrl"]).isEmpty ? Self.string(raw["base_url"]) : Self.string(raw["baseUrl"])
        guard !baseUrl.isEmpty else { return nil }
        let rawBackups = (raw["backupUrl"] as? [String]) ?? (raw["backup_url"] as? [String]) ?? []
        let ranked = prioritizeCDNURLs([baseUrl] + rawBackups)
        let preferredBase = ranked.first ?? baseUrl
        let backups = Array(ranked.dropFirst())
        let segBase = (raw["SegmentBase"] as? [String: Any]) ?? (raw["segment_base"] as? [String: Any])
        let initRange = Self.string(segBase?["Initialization"]).isEmpty
            ? Self.string(segBase?["initialization"])
            : Self.string(segBase?["Initialization"])
        let indexRange = Self.string(segBase?["indexRange"]).isEmpty
            ? Self.string(segBase?["index_range"])
            : Self.string(segBase?["indexRange"])
        return BiliDashStream(
            qn: Self.int(raw["id"]),
            baseUrl: preferredBase,
            backupUrls: backups,
            bandwidth: Self.int(raw["bandwidth"]),
            mimeType: Self.string(raw["mimeType"]).isEmpty ? Self.string(raw["mime_type"]) : Self.string(raw["mimeType"]),
            codecs: Self.string(raw["codecs"]),
            width: Self.int(raw["width"]),
            height: Self.int(raw["height"]),
            frameRate: Self.string(raw["frameRate"]).isEmpty ? Self.string(raw["frame_rate"]) : Self.string(raw["frameRate"]),
            sar: Self.string(raw["sar"]).isEmpty ? "1:1" : Self.string(raw["sar"]),
            startWithSap: Self.int(raw["startWithSap"]) > 0 ? Self.int(raw["startWithSap"]) : 1,
            initRange: initRange,
            indexRange: indexRange,
            codecid: Self.int(raw["codecid"])
        )
    }

    // MARK: - Segmented Protobuf Danmu (seg.so)

    public func fetchDanmuSegment(cid: Int64, segmentIndex: Int) async throws -> [DanmuItem] {
        guard cid > 0, segmentIndex >= 1 else { return [] }
        var comps = URLComponents(string: "https://api.bilibili.com/x/v2/dm/web/seg.so")
        comps?.queryItems = [
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "oid", value: "\(cid)"),
            URLQueryItem(name: "segment_index", value: "\(segmentIndex)")
        ]
        guard let url = comps?.url else { throw BilibiliError.invalidURL }
        let (data, _) = try await performGET(url: url, useCookie: true)
        return try BiliProtobufParser.parseSegment(data: data)
    }

    /// Loads segmented `seg.so` Protobuf danmu covering the video's duration, prioritizing the segment containing
    /// `startAtSeconds` first and fetching remaining segments politely in bounded batches.
    public func fetchAllDanmuSegments(
        cid: Int64,
        durationSeconds: TimeInterval,
        startAtSeconds: TimeInterval = 0
    ) async -> [DanmuItem] {
        guard cid > 0 else { return [] }
        let estimatedSegments = max(1, min(12, Int(ceil(max(durationSeconds, 360) / 360.0))))
        let priorityIdx = max(1, min(estimatedSegments, Int(floor(max(0, startAtSeconds) / 360.0)) + 1))

        var orderedIndices: [Int] = [priorityIdx]
        for idx in 1...estimatedSegments where idx != priorityIdx {
            orderedIndices.append(idx)
        }

        var combined: [DanmuItem] = []
        // Fetch priority segment immediately for instant bullets at current playback position
        if let firstItems = try? await fetchDanmuSegment(cid: cid, segmentIndex: priorityIdx) {
            combined.append(contentsOf: firstItems)
        }
        let remaining = Array(orderedIndices.dropFirst())
        // Fetch remaining segments in polite 3-wide concurrent waves
        var cursor = 0
        while cursor < remaining.count {
            if Task.isCancelled { break }
            let end = min(remaining.count, cursor + 3)
            let wave = Array(remaining[cursor..<end])
            cursor = end
            for idx in wave {
                if Task.isCancelled { break }
                if let items = try? await fetchDanmuSegment(cid: cid, segmentIndex: idx) {
                    combined.append(contentsOf: items)
                }
            }
        }
        return combined.sorted { $0.time < $1.time }
    }

    // MARK: - Interactions (Like / Coin / Favorite / Triple Combo / Cloud Progress)

    func checkedToggleState(aid: Int64, bvid: String, favorite: Bool) async throws -> BiliUserActionState {
        guard isAuthenticated else { throw BilibiliError.loginRequired }
        let path = favorite ? "x/v2/fav/video/favoured?aid=\(aid)" : "x/web-interface/archive/has/like?bvid=\(bvid)"
        guard let url = URL(string: "https://api.bilibili.com/" + path) else { throw URLError(.badURL) }
        let (data, _) = try await performGET(url: url, useCookie: true)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["code"] as? Int == 0 else { throw URLError(.badServerResponse) }
        var state = BiliUserActionState()
        if favorite, let body = root["data"] as? [String: Any], let value = body["favoured"] as? Bool {
            state.favorited = value
        } else if !favorite, let value = root["data"] as? Int {
            state.liked = value == 1
        } else { throw URLError(.cannotParseResponse) }
        return state
    }

    public func fetchUserActionState(aid: Int64, bvid: String) async -> BiliUserActionState {
        guard isAuthenticated else { return BiliUserActionState() }
        var state = BiliUserActionState()

        if let likeURL = URL(string: "https://api.bilibili.com/x/web-interface/archive/has/like?bvid=\(bvid)"),
           let (data, _) = try? await performGET(url: likeURL, useCookie: true),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            state.liked = Self.int(root["data"]) == 1
        }
        if let coinURL = URL(string: "https://api.bilibili.com/x/web-interface/archive/coins?bvid=\(bvid)"),
           let (data, _) = try? await performGET(url: coinURL, useCookie: true),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let d = root["data"] as? [String: Any] {
            state.coinCount = Self.int(d["multiply"])
        }
        if aid > 0,
           let favURL = URL(string: "https://api.bilibili.com/x/v2/fav/video/favoured?aid=\(aid)"),
           let (data, _) = try? await performGET(url: favURL, useCookie: true),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let d = root["data"] as? [String: Any] {
            state.favorited = (d["favoured"] as? Bool) == true
        }
        return state
    }

    public func toggleLike(bvid: String, currentlyLiked: Bool) async throws -> Bool {
        guard isAuthenticated else { throw BilibiliError.loginRequired }
        guard let csrf = csrfToken, !csrf.isEmpty else { throw BilibiliError.missingCSRFToken }
        guard let url = URL(string: "https://api.bilibili.com/x/web-interface/archive/like") else {
            throw BilibiliError.invalidURL
        }
        let targetAction = currentlyLiked ? "2" : "1"
        let (data, _) = try await performFormPOST(url: url, form: [
            "bvid": bvid,
            "like": targetAction,
            "csrf": csrf
        ])
        if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let code = Self.int(root["code"])
            // 65006 = already liked, 65004 = already not liked (cancel failed because not liked): converge cleanly.
            if code == 65006 { return true }
            if code == 65004 { return false }
        }
        try assertBiliSuccess(data)
        return !currentlyLiked
    }

    public func giveCoin(bvid: String, count: Int = 1) async throws {
        guard isAuthenticated else { throw BilibiliError.loginRequired }
        guard let csrf = csrfToken, !csrf.isEmpty else { throw BilibiliError.missingCSRFToken }
        guard let url = URL(string: "https://api.bilibili.com/x/web-interface/coin/add") else {
            throw BilibiliError.invalidURL
        }
        let (data, _) = try await performFormPOST(url: url, form: [
            "bvid": bvid,
            "multiply": "\(min(max(count, 1), 2))",
            "select_like": "1",
            "csrf": csrf
        ])
        try assertBiliSuccess(data)
    }

    public func toggleDefaultFavorite(aid: Int64, currentlyFavorited: Bool) async throws -> Bool {
        guard isAuthenticated else { throw BilibiliError.loginRequired }
        guard let csrf = csrfToken, !csrf.isEmpty else { throw BilibiliError.missingCSRFToken }
        let folders = try await fetchFavoriteFolders()
        guard let defaultFolder = folders.first else {
            throw BilibiliError.apiError(code: -1, message: "未找到默认收藏夹")
        }
        guard let url = URL(string: "https://api.bilibili.com/x/v3/fav/resource/deal") else {
            throw BilibiliError.invalidURL
        }
        var form: [String: String] = [
            "rid": "\(aid)",
            "type": "2",
            "csrf": csrf
        ]
        if currentlyFavorited {
            form["del_media_ids"] = "\(defaultFolder.id)"
        } else {
            form["add_media_ids"] = "\(defaultFolder.id)"
        }
        let (data, _) = try await performFormPOST(url: url, form: form)
        try assertBiliSuccess(data)
        return !currentlyFavorited
    }

    /// Long-press one-click triple combo (点赞 + 投币 + 收藏).
    public func performTripleCombo(bvid: String) async throws -> BiliUserActionState {
        guard isAuthenticated else { throw BilibiliError.loginRequired }
        guard let csrf = csrfToken, !csrf.isEmpty else { throw BilibiliError.missingCSRFToken }
        guard let url = URL(string: "https://api.bilibili.com/x/web-interface/archive/like/triple") else {
            throw BilibiliError.invalidURL
        }
        let (data, _) = try await performFormPOST(url: url, form: [
            "bvid": bvid,
            "csrf": csrf
        ])
        let d = try unwrapBiliDataObject(data)
        let liked = (d["like"] as? Bool) ?? true
        let coined = (d["coin"] as? Bool) ?? true
        let faved = (d["fav"] as? Bool) ?? true
        return BiliUserActionState(liked: liked, coinCount: coined ? 2 : 0, favorited: faved)
    }

    /// Reports video watch progress to Bilibili cloud history (throttled to >= 15s deltas).
    public func reportWatchProgress(aid: Int64, cid: Int64, progressSeconds: Int, force: Bool = false) async {
        guard isAuthenticated, aid > 0, cid > 0, let csrf = csrfToken, !csrf.isEmpty else { return }
        if !force && abs(progressSeconds - lastReportedSecond) < 15 { return }
        lastReportedSecond = progressSeconds
        guard let url = URL(string: "https://api.bilibili.com/x/v2/history/report") else { return }
        _ = try? await performFormPOST(url: url, form: [
            "aid": "\(aid)",
            "cid": "\(cid)",
            "progress": "\(max(0, progressSeconds))",
            "csrf": csrf
        ])
    }

    // MARK: - HTTP Transport Helpers

    private func performGET(url: URL, useCookie: Bool) async throws -> (Data, HTTPURLResponse?) {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(Self.defaultReferer, forHTTPHeaderField: "Referer")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        if useCookie {
            let cookie = rawCookieString
            if !cookie.isEmpty {
                req.setValue(cookie, forHTTPHeaderField: "Cookie")
            }
        }
        var lastErr: Error = BilibiliError.networkError("网络请求失败")
        for attempt in 0..<2 {
            do {
                let (data, resp) = try await session.data(for: req)
                return (data, resp as? HTTPURLResponse)
            } catch {
                if Task.isCancelled { throw error }
                lastErr = error
                if attempt == 0, let urlErr = error as? URLError,
                   [.networkConnectionLost, .timedOut, .cannotConnectToHost, .dnsLookupFailed].contains(urlErr.code) {
                    try? await Task.sleep(nanoseconds: 280_000_000)
                    continue
                }
                throw BilibiliError.networkError(error.localizedDescription)
            }
        }
        throw BilibiliError.networkError(lastErr.localizedDescription)
    }

    private func performFormPOST(url: URL, form: [String: String]) async throws -> (Data, HTTPURLResponse?) {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(Self.defaultReferer, forHTTPHeaderField: "Referer")
        req.setValue("https://www.bilibili.com", forHTTPHeaderField: "Origin")
        req.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        let cookie = rawCookieString
        if !cookie.isEmpty {
            req.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        let body = form
            .map { "\(BiliWbiSigner.percentEncode($0.key))=\(BiliWbiSigner.percentEncode($0.value))" }
            .joined(separator: "&")
        req.httpBody = Data(body.utf8)

        do {
            let (data, resp) = try await session.data(for: req)
            return (data, resp as? HTTPURLResponse)
        } catch {
            throw BilibiliError.networkError(error.localizedDescription)
        }
    }

    private func unwrapBiliDataObject(_ data: Data) throws -> [String: Any] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw BilibiliError.decodingFailed("返回体不是有效 JSON")
        }
        let code = Self.int(root["code"])
        if code != 0 {
            let msg = Self.string(root["message"])
            throw BilibiliError.apiError(code: code, message: msg.isEmpty ? "请求失败" : msg)
        }
        guard let obj = root["data"] as? [String: Any] else {
            throw BilibiliError.decodingFailed("缺少 data 字段")
        }
        return obj
    }

    private func assertBiliSuccess(_ data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw BilibiliError.decodingFailed("响应不是有效 JSON")
        }
        let code = Self.int(root["code"])
        if code != 0 {
            let msg = Self.string(root["message"])
            throw BilibiliError.apiError(code: code, message: msg.isEmpty ? "操作失败" : msg)
        }
    }

    // MARK: - Type Extraction Helpers

    private static func string(_ value: Any?) -> String {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return ""
    }

    private static func int(_ value: Any?) -> Int {
        if let i = value as? Int { return i }
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String, let i = Int(s) { return i }
        return 0
    }

    private static func int64(_ value: Any?) -> Int64 {
        if let i = value as? Int64 { return i }
        if let i = value as? Int { return Int64(i) }
        if let n = value as? NSNumber { return n.int64Value }
        if let s = value as? String, let i = Int64(s) { return i }
        return 0
    }

    private static func double(_ value: Any?) -> Double {
        if let d = value as? Double { return d }
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String, let d = Double(s) { return d }
        return 0
    }

    private static func normalizeURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("//") { return "https:\(trimmed)" }
        if trimmed.hasPrefix("http://") { return "https://" + trimmed.dropFirst("http://".count) }
        return trimmed
    }

    private static func parseDurationText(_ raw: String) -> Int {
        let parts = raw.split(separator: ":").compactMap { Int($0) }
        if parts.count == 2 { return parts[0] * 60 + parts[1] }
        if parts.count == 3 { return parts[0] * 3600 + parts[1] * 60 + parts[2] }
        return 0
    }

    private static func parseCompactCount(_ raw: String) -> Int64 {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix("亿"), let val = Double(trimmed.dropLast()) {
            return Int64(val * 100_000_000)
        }
        if trimmed.hasSuffix("万"), let val = Double(trimmed.dropLast()) {
            return Int64(val * 10_000)
        }
        return Int64(trimmed) ?? 0
    }
}

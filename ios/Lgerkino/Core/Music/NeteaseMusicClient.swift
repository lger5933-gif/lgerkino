import CommonCrypto
import CryptoKit
import Foundation

// MARK: - NetEase Cloud Music Pure On-Device Client (Zero External Server)

public enum NeteaseQRState: Equatable, Sendable {
    case waitingScan
    case waitingConfirm(nickname: String?)
    case authorized
    case expired
    case failed(String)
}

public struct NeteaseQRSession: Equatable, Sendable {
    public let unikey: String
    public let qrURL: String
}

public enum NeteaseMusicError: Error, LocalizedError {
    case invalidURL
    case encryptionFailed
    case invalidResponse
    case apiError(code: Int, message: String)
    case loginRequired

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "网易云接口地址无效"
        case .encryptionFailed: return "本地 EAPI 加密失败"
        case .invalidResponse: return "网易云返回数据格式异常"
        case .apiError(let code, let message): return message.isEmpty ? "网易云接口错误 (\(code))" : message
        case .loginRequired: return "请先在音乐设置中登录网易云账号"
        }
    }
}

@MainActor
public final class NeteaseMusicClient: ObservableObject {
    @Published public private(set) var isAuthenticated: Bool = false
    @Published public private(set) var profile: NeteaseUserProfile?
    @Published public private(set) var likedTrackIDs: Set<String> = []
    @Published public private(set) var userPlaylists: [MusicPlaylist] = []

    private let keychain: KeychainStore
    private let session: URLSession
    private var musicUCookie: String = ""

    nonisolated private static let eapiKey = "e82ckenh8dichen8"
    private static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 CloudMusic/9.0.60"

    public init(keychain: KeychainStore) {
        self.keychain = keychain
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 14
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        self.session = URLSession(configuration: config)

        if let saved = try? keychain.string(for: KeychainKey.neteaseMusicCookie.rawValue),
           !saved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.musicUCookie = Self.extractMusicU(from: saved)
            self.isAuthenticated = !self.musicUCookie.isEmpty
            Task {
                await self.refreshSessionData()
            }
        }
    }

    // MARK: - Auth (QR Code + Manual MUSIC_U Cookie)

    public func createQRSession() async throws -> NeteaseQRSession {
        let json = try await eapiPost(apiPath: "/api/login/qrcode/unikey", payload: ["type": 1])
        guard let key = json["unikey"] as? String, !key.isEmpty else {
            throw NeteaseMusicError.invalidResponse
        }
        return NeteaseQRSession(
            unikey: key,
            qrURL: "https://music.163.com/login?codekey=\(key)"
        )
    }

    public func pollQRSession(unikey: String) async throws -> NeteaseQRState {
        let (json, setCookies) = try await eapiPostWithCookies(
            apiPath: "/api/login/qrcode/client/login",
            payload: ["key": unikey, "type": 1]
        )
        let code = Self.intValue(json["code"]) ?? -1
        switch code {
        case 800:
            return .expired
        case 801:
            return .waitingScan
        case 802:
            let nick = json["nickname"] as? String
            return .waitingConfirm(nickname: nick)
        case 803:
            let cookieRaw = (json["cookie"] as? String) ?? setCookies
            let musicU = Self.extractMusicU(from: cookieRaw)
            if !musicU.isEmpty {
                try saveMusicUCookie(musicU)
                await refreshSessionData()
                return .authorized
            }
            return .failed("登录成功但未获取到 MUSIC_U 凭证")
        default:
            let msg = (json["message"] as? String) ?? "扫码状态异常 (\(code))"
            return .failed(msg)
        }
    }

    public func importCookie(_ raw: String) async throws {
        let extracted = Self.extractMusicU(from: raw)
        guard !extracted.isEmpty else {
            throw NeteaseMusicError.apiError(code: -1, message: "未识别到有效的 MUSIC_U Cookie")
        }
        try saveMusicUCookie(extracted)
        await refreshSessionData()
        if profile == nil {
            // Keep cookie if network was temporarily unavailable, but report if explicitly invalid
            isAuthenticated = !musicUCookie.isEmpty
        }
    }

    public func logout() {
        musicUCookie = ""
        isAuthenticated = false
        profile = nil
        likedTrackIDs = []
        userPlaylists = []
        try? keychain.delete(for: KeychainKey.neteaseMusicCookie.rawValue)
    }

    private func saveMusicUCookie(_ value: String) throws {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        musicUCookie = clean
        isAuthenticated = !clean.isEmpty
        try keychain.setString(clean, for: KeychainKey.neteaseMusicCookie.rawValue)
    }

    public var onPlaylistsUpdated: (([MusicPlaylist]) -> Void)?

    public func hydrateCachedPlaylists(_ cached: [MusicPlaylist]) {
        if userPlaylists.isEmpty && !cached.isEmpty {
            userPlaylists = cached
        }
    }

    public func refreshSessionData() async {
        guard !musicUCookie.isEmpty else { return }
        do {
            let prof = try await fetchUserProfile()
            self.profile = prof
            self.isAuthenticated = true
            async let likesTask = fetchLikedTrackIDs(userId: prof.userId)
            async let playlistsTask = fetchUserPlaylists(userId: prof.userId)
            if let likes = try? await likesTask {
                self.likedTrackIDs = likes
            }
            if let lists = try? await playlistsTask {
                self.userPlaylists = lists
                onPlaylistsUpdated?(lists)
            }
        } catch {
            // Preserve stored credential on transient network errors
        }
    }

    public func fetchUserProfile() async throws -> NeteaseUserProfile {
        let json = try await eapiPost(apiPath: "/api/nuser/account/get", payload: [:])
        guard let profileObj = json["profile"] as? [String: Any],
              let uid = Self.int64Value(profileObj["userId"]) else {
            throw NeteaseMusicError.loginRequired
        }
        return NeteaseUserProfile(
            userId: uid,
            nickname: (profileObj["nickname"] as? String) ?? "网易云用户",
            avatarURL: Self.httpsURL(profileObj["avatarUrl"] as? String),
            vipType: Self.intValue(profileObj["vipType"]) ?? 0
        )
    }

    public func fetchLikedTrackIDs(userId: Int64) async throws -> Set<String> {
        let json = try await eapiPost(apiPath: "/api/song/like/get", payload: ["uid": userId])
        let ids = (json["ids"] as? [Any]) ?? []
        var result: Set<String> = []
        for item in ids {
            if let num = Self.int64Value(item) {
                result.insert(String(num))
            }
        }
        return result
    }

    public func setLike(trackSourceID: String, like: Bool) async throws {
        guard isAuthenticated, let numID = Int64(trackSourceID) else { return }
        _ = try await eapiPost(
            apiPath: "/api/radio/like",
            payload: ["trackId": numID, "like": like, "alg": "itembased", "time": 25]
        )
        if like {
            likedTrackIDs.insert(trackSourceID)
        } else {
            likedTrackIDs.remove(trackSourceID)
        }
    }

    public func fetchUserPlaylists(userId: Int64) async throws -> [MusicPlaylist] {
        let json = try await eapiPost(
            apiPath: "/api/user/playlist",
            payload: ["uid": userId, "limit": 60, "offset": 0, "includeVideo": false]
        )
        let rawLists = (json["playlist"] as? [[String: Any]]) ?? []
        return rawLists.enumerated().compactMap { idx, item in
            guard let idNum = Self.int64Value(item["id"]),
                  let name = item["name"] as? String else { return nil }
            let count = Self.intValue(item["trackCount"]) ?? 0
            let specialType = Self.intValue(item["specialType"]) ?? 0
            let isLiked = (idx == 0 && specialType == 5) || name.contains("喜欢的音乐")
            return MusicPlaylist(
                id: "netease_pl_\(idNum)",
                title: isLiked ? "我喜欢的音乐" : name,
                subtitle: isLiked ? "\(count) 首 · 网易云" : "\(count) 首",
                coverURL: MusicArtworkURLNormalizer.upgradeToHD(item["coverImgUrl"] as? String),
                sourceKind: .netease,
                remoteID: String(idNum),
                trackCount: count,
                tracks: [],
                isLikedCollection: isLiked
            )
        }
    }

    // MARK: - Playlist Detail & Link Import

    nonisolated public static func parsePlaylistID(from rawInput: String) -> String? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.allSatisfy(\.isNumber), trimmed.count >= 5 {
            return trimmed
        }
        let patterns = [
            "playlist\\?id=(\\d+)",
            "playlist/(\\d+)",
            "[?&]id=(\\d+)"
        ]
        let ns = trimmed as NSString
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
               let match = regex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)),
               match.numberOfRanges >= 2 {
                return ns.substring(with: match.range(at: 1))
            }
        }
        return nil
    }

    public func fetchPlaylistDetail(playlistID: String, limit: Int = 150) async throws -> MusicPlaylist {
        guard let pid = Int64(playlistID) else { throw NeteaseMusicError.invalidURL }
        let json = try await eapiPost(
            apiPath: "/api/v6/playlist/detail",
            payload: ["id": pid, "n": limit, "s": 0]
        )
        guard let pl = json["playlist"] as? [String: Any] else {
            throw NeteaseMusicError.invalidResponse
        }
        let name = (pl["name"] as? String) ?? "网易云歌单"
        let cover = MusicArtworkURLNormalizer.upgradeToHD(pl["coverImgUrl"] as? String)
        let totalCount = Self.intValue(pl["trackCount"]) ?? 0

        var tracks: [MusicTrack] = []
        if let rawTracks = pl["tracks"] as? [[String: Any]], !rawTracks.isEmpty {
            tracks = rawTracks.compactMap(Self.parseSongObject)
        }

        // If playlist has more trackIds than returned in `tracks`, fetch up to `limit`
        if let trackIDObjs = pl["trackIds"] as? [[String: Any]], trackIDObjs.count > tracks.count {
            let existing = Set(tracks.map(\.sourceID))
            let missingIDs = trackIDObjs.prefix(limit).compactMap { Self.int64Value($0["id"]) }.filter { !existing.contains(String($0)) }
            if !missingIDs.isEmpty {
                let extra = (try? await fetchSongDetails(ids: Array(missingIDs))) ?? []
                tracks.append(contentsOf: extra)
            }
        }

        return MusicPlaylist(
            id: "netease_pl_\(pid)",
            title: name,
            subtitle: "\(max(totalCount, tracks.count)) 首 · 网易云",
            coverURL: cover ?? tracks.first?.artworkURL,
            sourceKind: .netease,
            remoteID: String(pid),
            trackCount: max(totalCount, tracks.count),
            tracks: tracks,
            isLikedCollection: false
        )
    }

    public func fetchSongDetails(ids: [Int64]) async throws -> [MusicTrack] {
        guard !ids.isEmpty else { return [] }
        let cArray = ids.prefix(100).map { "{\"id\":\($0)}" }.joined(separator: ",")
        let json = try await eapiPost(
            apiPath: "/api/v3/song/detail",
            payload: ["c": "[\(cArray)]"]
        )
        let songs = (json["songs"] as? [[String: Any]]) ?? []
        return songs.compactMap(Self.parseSongObject)
    }

    // MARK: - Daily 30, Personal FM, Official Charts & Search

    public func fetchDailyRecommendations() async throws -> [MusicTrack] {
        guard isAuthenticated else { throw NeteaseMusicError.loginRequired }
        let json = try await eapiPost(apiPath: "/api/v3/discovery/recommend/songs", payload: [:])
        if let dataObj = json["data"] as? [String: Any],
           let dailySongs = dataObj["dailySongs"] as? [[String: Any]] {
            return dailySongs.compactMap(Self.parseSongObject)
        }
        if let recommend = json["recommend"] as? [[String: Any]] {
            return recommend.compactMap(Self.parseSongObject)
        }
        return []
    }

    // Only public metadata requests use this fallback. Never forward login credentials.
    private func catalogResponse(path: String, parameters: [String: Any]) async throws -> [String: Any] {
        if let data = try? await eapiPost(apiPath: path, payload: parameters), data["result"] != nil {
            return data
        }
        try Task.checkCancellation()
        var url = URLComponents(string: "https://music.163.com" + path)
        url?.queryItems = parameters.map { URLQueryItem(name: $0.key, value: String(describing: $0.value)) }
        guard let endpoint = url?.url else { throw NeteaseMusicError.invalidURL }
        let (data, _) = try await session.data(from: endpoint)
        guard let response = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Self.intValue(response["code"]) == 200 else { throw NeteaseMusicError.invalidResponse }
        return response
    }

    public func recommendedPlaylists() async throws -> [MusicPlaylist] {
        let json = try await catalogResponse(path: "/api/personalized/playlist",
                                             parameters: ["limit": 24, "total": true, "n": 1000])
        return (json["result"] as? [[String: Any]] ?? []).compactMap { item in
            guard let id = Self.int64Value(item["id"]), let title = item["name"] as? String else { return nil }
            let count = Self.intValue(item["trackCount"]) ?? 0
            return MusicPlaylist(id: "netease_pl_\(id)", title: title, subtitle: "网易云",
                coverURL: MusicArtworkURLNormalizer.upgradeToHD(item["picUrl"] as? String),
                sourceKind: .netease, remoteID: String(id), trackCount: count, tracks: [], isLikedCollection: false)
        }
    }

    public func fetchPersonalFM() async throws -> [MusicTrack] {
        let json = try await eapiPost(apiPath: "/api/v1/radio/get", payload: [:])
        let dataArr = (json["data"] as? [[String: Any]]) ?? []
        return dataArr.compactMap(Self.parseSongObject)
    }

    public func reportFMTrash(trackSourceID: String) async {
        guard let numID = Int64(trackSourceID) else { return }
        _ = try? await eapiPost(
            apiPath: "/api/radio/trash/add",
            payload: ["songId": numID, "alg": "RT", "time": 25]
        )
    }

    /// Fetches NetEase Hot/Soaring chart (works even without login).
    public func fetchOfficialChartTracks(chartPlaylistID: String = "3778678", limit: Int = 30) async throws -> [MusicTrack] {
        let pl = try await fetchPlaylistDetail(playlistID: chartPlaylistID, limit: limit)
        return Array(pl.tracks.prefix(limit))
    }

    public func searchTracks(keyword: String, limit: Int = 25, offset: Int = 0) async throws -> [MusicTrack] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let json = try await catalogResponse(path: "/api/cloudsearch/pc",
                                             parameters: ["s": trimmed, "type": 1, "limit": limit, "offset": offset, "total": true])
        if let result = json["result"] as? [String: Any],
           let songs = result["songs"] as? [[String: Any]] {
            return songs.compactMap(Self.parseSongObject)
        }
        return []
    }

    // MARK: - Playback Stream URL, YRC/LRC Lyrics & Comments

    public func resolveStreamURL(songID: String, quality: MusicAudioQuality) async throws -> MusicStreamResolution? {
        guard let numID = Int64(songID) else { return nil }
        let json = try await eapiPost(
            apiPath: "/api/song/enhance/player/url/v1",
            payload: [
                "ids": "[\(numID)]",
                "level": quality.neteaseLevel,
                "encodeType": "flac"
            ]
        )
        if let items = json["data"] as? [[String: Any]], let first = items.first,
           let rawURL = Self.httpsURL(first["url"] as? String),
           let url = URL(string: rawURL) {
            let trialObj = first["freeTrialInfo"] as? [String: Any]
            let isTrial = trialObj != nil
            let levelStr = (first["level"] as? String)?.uppercased() ?? quality.shortBadge
            let qualityLabel = levelStr == "LOSSLESS" ? "FLAC" : (levelStr == "HIRES" ? "Hi-Res" : levelStr)
            return MusicStreamResolution(
                url: url,
                headers: ["Referer": "https://music.163.com/", "User-Agent": Self.userAgent],
                qualityLabel: isTrial ? "试听" : qualityLabel,
                sourceLabel: "网易云",
                isTrial: isTrial
            )
        }
        return nil
    }

    public func fetchLyrics(songID: String) async throws -> MusicLyricDocument {
        guard let numID = Int64(songID) else { return .empty }
        let json = try await eapiPost(
            apiPath: "/api/song/lyric/v1",
            payload: [
                "id": numID,
                "cp": false,
                "tv": 0,
                "lv": 0,
                "rv": 0,
                "kv": 0,
                "yv": 0,
                "ytv": 0,
                "yrv": 0
            ]
        )
        let yrc = (json["yrc"] as? [String: Any])?["lyric"] as? String
        let lrc = (json["lrc"] as? [String: Any])?["lyric"] as? String
        let tlyric = (json["tlyric"] as? [String: Any])?["lyric"] as? String
        return MusicLyricDocument.parse(yrc: yrc, lrc: lrc, tlyric: tlyric)
    }

    public func fetchHotComments(songID: String, limit: Int = 20) async throws -> [MusicComment] {
        let json = try await eapiPost(
            apiPath: "/api/v1/resource/comments/R_SO_4_\(songID)",
            payload: ["rid": "R_SO_4_\(songID)", "limit": limit, "offset": 0, "beforeTime": 0]
        )
        let rawList = (json["hotComments"] as? [[String: Any]]) ?? (json["comments"] as? [[String: Any]]) ?? []
        return rawList.compactMap { item in
            guard let content = item["content"] as? String else { return nil }
            let cid = Self.int64Value(item["commentId"]).map(String.init) ?? UUID().uuidString
            let user = item["user"] as? [String: Any]
            let author = (user?["nickname"] as? String) ?? "听友"
            let avatar = Self.httpsURL(user?["avatarUrl"] as? String)
            let likes = Self.intValue(item["likedCount"]) ?? 0
            let timeStr = (item["timeStr"] as? String) ?? ""
            return MusicComment(
                id: cid,
                authorName: author,
                avatarURL: avatar,
                content: content,
                likedCount: likes,
                timeLabel: timeStr
            )
        }
    }

    // MARK: - EAPI Networking & Crypto

    private func eapiPost(apiPath: String, payload: [String: Any]) async throws -> [String: Any] {
        let (json, _) = try await eapiPostWithCookies(apiPath: apiPath, payload: payload)
        return json
    }

    private func eapiPostWithCookies(apiPath: String, payload: [String: Any]) async throws -> ([String: Any], String) {
        let eapiPath = apiPath.replacingOccurrences(of: "/api/", with: "/eapi/")
        guard let url = URL(string: "https://interface.music.163.com\(eapiPath)") else {
            throw NeteaseMusicError.invalidURL
        }

        var headerDict: [String: String] = [
            "os": "iOS",
            "appver": "9.0.60",
            "osver": "17.5",
            "channel": "AppStore",
            "requestId": "\(Int(Date().timeIntervalSince1970 * 1000))_\(Int.random(in: 1000...9999))"
        ]
        if !musicUCookie.isEmpty {
            headerDict["MUSIC_U"] = musicUCookie
        }
        let headerData = try JSONSerialization.data(withJSONObject: headerDict, options: [])
        let headerJSON = String(data: headerData, encoding: .utf8) ?? "{}"

        var fullPayload = payload
        fullPayload["header"] = headerJSON
        let payloadData = try JSONSerialization.data(withJSONObject: fullPayload, options: [])
        guard let payloadJSON = String(data: payloadData, encoding: .utf8),
              let encryptedHex = Self.encryptEAPI(apiPath: apiPath, payloadJSON: payloadJSON) else {
            throw NeteaseMusicError.encryptionFailed
        }

        var req = URLRequest(url: url, timeoutInterval: 14)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        if !musicUCookie.isEmpty {
            req.setValue("os=iOS; appver=9.0.60; MUSIC_U=\(musicUCookie)", forHTTPHeaderField: "Cookie")
        } else {
            req.setValue("os=iOS; appver=9.0.60", forHTTPHeaderField: "Cookie")
        }
        req.httpBody = "params=\(encryptedHex)".data(using: .utf8)

        let (data, response) = try await session.data(for: req)
        let setCookies = (response as? HTTPURLResponse)?.allHeaderFields["Set-Cookie"] as? String ?? ""
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NeteaseMusicError.invalidResponse
        }
        return (json, setCookies)
    }

    nonisolated public static func encryptEAPI(apiPath: String, payloadJSON: String) -> String? {
        let message = "nobody\(apiPath)use\(payloadJSON)md5forencrypt"
        let digest = Insecure.MD5.hash(data: Data(message.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        let plaintext = "\(apiPath)-36cd479b6b5-\(payloadJSON)-36cd479b6b5-\(digest)"
        guard let encrypted = aes128ECBEncrypt(data: Data(plaintext.utf8), key: Data(eapiKey.utf8)) else {
            return nil
        }
        return encrypted.map { String(format: "%02X", $0) }.joined()
    }

    nonisolated private static func aes128ECBEncrypt(data: Data, key: Data) -> Data? {
        guard key.count == kCCKeySizeAES128 else { return nil }
        let outLength = data.count + kCCBlockSizeAES128
        var outBytes = [UInt8](repeating: 0, count: outLength)
        var numBytesEncrypted: size_t = 0

        let status = data.withUnsafeBytes { dataPtr in
            key.withUnsafeBytes { keyPtr in
                CCCrypt(
                    CCOperation(kCCEncrypt),
                    CCAlgorithm(kCCAlgorithmAES),
                    CCOptions(kCCOptionPKCS7Padding | kCCOptionECBMode),
                    keyPtr.baseAddress,
                    kCCKeySizeAES128,
                    nil,
                    dataPtr.baseAddress,
                    data.count,
                    &outBytes,
                    outLength,
                    &numBytesEncrypted
                )
            }
        }
        guard status == kCCSuccess else { return nil }
        return Data(bytes: outBytes, count: numBytesEncrypted)
    }

    // MARK: - Helpers & Parsers

    nonisolated public static func extractMusicU(from raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if !trimmed.contains("=") && !trimmed.contains(";") && trimmed.count > 20 {
            return trimmed
        }
        let pattern = "MUSIC_U=([^;\\s]+)"
        let ns = trimmed as NSString
        if let regex = try? NSRegularExpression(pattern: pattern, options: []),
           let match = regex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)),
           match.numberOfRanges >= 2 {
            return ns.substring(with: match.range(at: 1))
        }
        return ""
    }

    private static func parseSongObject(_ item: [String: Any]) -> MusicTrack? {
        guard let idNum = int64Value(item["id"]),
              let name = item["name"] as? String else { return nil }
        let rawArtists = (item["ar"] as? [[String: Any]]) ?? (item["artists"] as? [[String: Any]]) ?? []
        let artists = rawArtists.compactMap { $0["name"] as? String }
        let albumObj = (item["al"] as? [String: Any]) ?? (item["album"] as? [String: Any])
        let albumName = (albumObj?["name"] as? String) ?? ""
        let artURL = MusicArtworkURLNormalizer.upgradeToHD(albumObj?["picUrl"] as? String)
        let dtMs = (item["dt"] as? NSNumber)?.doubleValue ?? (item["duration"] as? NSNumber)?.doubleValue ?? 0
        return MusicTrack(
            sourceKind: .netease,
            sourceID: String(idNum),
            title: name,
            artists: artists,
            album: albumName,
            duration: dtMs / 1000.0,
            artworkURL: artURL
        )
    }

    private static func httpsURL(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        if raw.hasPrefix("http://") {
            return "https://" + raw.dropFirst("http://".count)
        }
        return raw
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let n = any as? Int { return n }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s) }
        return nil
    }

    private static func int64Value(_ any: Any?) -> Int64? {
        if let n = any as? Int64 { return n }
        if let n = any as? Int { return Int64(n) }
        if let n = any as? NSNumber { return n.int64Value }
        if let s = any as? String { return Int64(s) }
        return nil
    }
}

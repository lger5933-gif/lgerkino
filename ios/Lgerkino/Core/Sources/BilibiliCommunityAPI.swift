import Foundation

// MARK: - Bilibili Community Models (Creator Card, Comments, Sub-Replies)

public struct BiliCreatorCard: Identifiable, Hashable, Sendable {
    public var id: Int64 { mid }
    public let mid: Int64
    public let name: String
    public let face: String
    public let sign: String
    public let fansCount: Int
    public let archiveCount: Int
    public let isFollowing: Bool
    public let isLive: Bool
    public let liveRoomId: Int64?
    public let liveTitle: String?

    public init(
        mid: Int64,
        name: String,
        face: String,
        sign: String = "",
        fansCount: Int = 0,
        archiveCount: Int = 0,
        isFollowing: Bool = false,
        isLive: Bool = false,
        liveRoomId: Int64? = nil,
        liveTitle: String? = nil
    ) {
        self.mid = mid
        self.name = name
        self.face = face
        self.sign = sign
        self.fansCount = fansCount
        self.archiveCount = archiveCount
        self.isFollowing = isFollowing
        self.isLive = isLive
        self.liveRoomId = liveRoomId
        self.liveTitle = liveTitle
    }

    public var formattedFans: String {
        Self.formatMetric(fansCount)
    }

    public static func formatMetric(_ count: Int) -> String {
        if count >= 100_000_000 {
            return String(format: "%.1f亿", Double(count) / 100_000_000.0)
        }
        if count >= 10_000 {
            return String(format: "%.1f万", Double(count) / 10_000.0)
        }
        return "\(count)"
    }
}

public struct BiliCommentItem: Identifiable, Hashable, Sendable {
    public var id: Int64 { rpid }
    public let rpid: Int64
    public let authorMid: Int64
    public let authorName: String
    public let authorFace: String
    public let content: String
    public let likeCount: Int
    public let ctime: Int64
    public let replyCount: Int
    public let subReplies: [BiliCommentItem]

    public init(
        rpid: Int64,
        authorMid: Int64,
        authorName: String,
        authorFace: String,
        content: String,
        likeCount: Int,
        ctime: Int64,
        replyCount: Int,
        subReplies: [BiliCommentItem] = []
    ) {
        self.rpid = rpid
        self.authorMid = authorMid
        self.authorName = authorName
        self.authorFace = authorFace
        self.content = content
        self.likeCount = likeCount
        self.ctime = ctime
        self.replyCount = replyCount
        self.subReplies = subReplies
    }

    public var formattedDate: String {
        guard ctime > 0 else { return "" }
        let date = Date(timeIntervalSince1970: TimeInterval(ctime))
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        return fmt.string(from: date)
    }
}

public struct BiliCommentsPage: Sendable {
    public let totalCount: Int
    public let items: [BiliCommentItem]
    public let nextCursor: Int
    public let isEnd: Bool

    public init(totalCount: Int, items: [BiliCommentItem], nextCursor: Int, isEnd: Bool) {
        self.totalCount = totalCount
        self.items = items
        self.nextCursor = nextCursor
        self.isEnd = isEnd
    }
}

public enum BiliCreatorArchiveOrder: String, CaseIterable, Identifiable, Sendable {
    case pubdate = "pubdate"
    case click = "click"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .pubdate: return "最新发布"
        case .click: return "最多播放"
        }
    }
}

public enum BiliCommentSortMode: Int, CaseIterable, Identifiable, Sendable {
    case hot = 3
    case latest = 2

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .hot: return "按热度"
        case .latest: return "按时间"
        }
    }
}

// MARK: - Pure JSON Parsers (Unit-Testable)

public enum BilibiliCommunityParser {
    public static func parseCreatorCard(from data: Data, fallbackMid: Int64) -> BiliCreatorCard? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = root["data"] as? [String: Any],
              let card = d["card"] as? [String: Any] else {
            return nil
        }

        let mid = int64Value(card["mid"]) ?? fallbackMid
        let name = (card["name"] as? String) ?? "UP主"
        let face = normalizeBiliURL((card["face"] as? String) ?? "")
        let sign = (card["sign"] as? String) ?? ""
        let fans = intValue(card["fans"]) ?? intValue(d["follower"]) ?? 0
        let archiveCount = intValue(d["archive_count"]) ?? 0
        let following = (d["following"] as? Bool) ?? false

        var isLive = false
        var liveRoomId: Int64?
        var liveTitle: String?
        if let liveRoom = card["live_room"] as? [String: Any] {
            isLive = (intValue(liveRoom["liveStatus"]) ?? 0) == 1
            liveRoomId = int64Value(liveRoom["roomid"])
            liveTitle = liveRoom["title"] as? String
        }

        return BiliCreatorCard(
            mid: mid,
            name: name,
            face: face,
            sign: sign,
            fansCount: fans,
            archiveCount: archiveCount,
            isFollowing: following,
            isLive: isLive,
            liveRoomId: liveRoomId,
            liveTitle: liveTitle
        )
    }

    public static func parseCommentsPage(from data: Data) -> BiliCommentsPage {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = root["data"] as? [String: Any] else {
            return BiliCommentsPage(totalCount: 0, items: [], nextCursor: 0, isEnd: true)
        }

        let cursor = d["cursor"] as? [String: Any]
        let total = intValue(cursor?["all_count"]) ?? intValue((d["page"] as? [String: Any])?["count"]) ?? 0
        let next = intValue(cursor?["next"]) ?? 0
        let isEnd = (cursor?["is_end"] as? Bool) ?? true

        var results: [BiliCommentItem] = []
        if let topReplies = d["top_replies"] as? [[String: Any]] {
            results.append(contentsOf: topReplies.compactMap(parseCommentDict))
        }
        if let replies = d["replies"] as? [[String: Any]] {
            for item in replies.compactMap(parseCommentDict) {
                if !results.contains(where: { $0.rpid == item.rpid }) {
                    results.append(item)
                }
            }
        }

        return BiliCommentsPage(totalCount: max(total, results.count), items: results, nextCursor: next, isEnd: isEnd)
    }

    private static func parseCommentDict(_ dict: [String: Any]) -> BiliCommentItem? {
        guard let rpid = int64Value(dict["rpid"]) else { return nil }
        let member = dict["member"] as? [String: Any]
        let contentObj = dict["content"] as? [String: Any]
        let message = (contentObj?["message"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return nil }

        let subRaw = (dict["replies"] as? [[String: Any]]) ?? []
        let subReplies = subRaw.compactMap(parseCommentDict)

        return BiliCommentItem(
            rpid: rpid,
            authorMid: int64Value(member?["mid"]) ?? 0,
            authorName: (member?["uname"] as? String) ?? "用户",
            authorFace: normalizeBiliURL((member?["avatar"] as? String) ?? ""),
            content: message,
            likeCount: intValue(dict["like"]) ?? 0,
            ctime: int64Value(dict["ctime"]) ?? 0,
            replyCount: intValue(dict["rcount"]) ?? subReplies.count,
            subReplies: subReplies
        )
    }

    public static func parseCreatorVideos(from data: Data) -> (items: [BiliVideoCard], hasMore: Bool) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = root["data"] as? [String: Any],
              let list = d["list"] as? [String: Any],
              let vlist = list["vlist"] as? [[String: Any]] else {
            return ([], false)
        }

        let pageInfo = d["page"] as? [String: Any]
        let pn = intValue(pageInfo?["pn"]) ?? 1
        let ps = intValue(pageInfo?["ps"]) ?? 30
        let count = intValue(pageInfo?["count"]) ?? vlist.count
        let hasMore = (pn * ps) < count

        let cards: [BiliVideoCard] = vlist.compactMap { item in
            guard let bvid = item["bvid"] as? String, !bvid.isEmpty else { return nil }
            let aid = int64Value(item["aid"]) ?? 0
            let title = (item["title"] as? String) ?? ""
            let cover = normalizeBiliURL((item["pic"] as? String) ?? "")
            let author = (item["author"] as? String) ?? ""
            let mid = int64Value(item["mid"]) ?? 0
            let play = intValue(item["play"]) ?? 0
            let danmaku = intValue(item["video_review"]) ?? 0
            let created = Double(int64Value(item["created"]) ?? 0)
            let lengthStr = (item["length"] as? String) ?? "0:00"
            let durSeconds = parseDurationString(lengthStr)

            return BiliVideoCard(
                id: bvid,
                bvid: bvid,
                aid: aid,
                cid: 0,
                title: title,
                cover: cover,
                durationSeconds: durSeconds,
                authorName: author,
                authorMid: mid,
                authorFace: "",
                viewCount: Int64(play),
                danmuCount: Int64(danmaku),
                pubDate: created
            )
        }

        return (cards, hasMore)
    }

    private static func parseDurationString(_ raw: String) -> Int {
        let parts = raw.split(separator: ":").compactMap { Int($0) }
        if parts.count == 2 { return parts[0] * 60 + parts[1] }
        if parts.count == 3 { return parts[0] * 3600 + parts[1] * 60 + parts[2] }
        return 0
    }

    private static func normalizeBiliURL(_ raw: String) -> String {
        if raw.hasPrefix("//") { return "https:" + raw }
        if raw.hasPrefix("http://") { return "https://" + raw.dropFirst("http://".count) }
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

// MARK: - BilibiliClient Community API Extension

public extension BilibiliClient {
    /// Fetches UP creator profile card, follower count, archive count, follow status, and live status.
    func fetchCreatorCard(mid: Int64) async throws -> BiliCreatorCard {
        guard mid > 0, let url = URL(string: "https://api.bilibili.com/x/web-interface/card?mid=\(mid)&photo=false") else {
            throw BilibiliError.invalidURL
        }
        let data = try await performCommunityGET(url: url)
        guard let card = BilibiliCommunityParser.parseCreatorCard(from: data, fallbackMid: mid) else {
            throw BilibiliError.decodingFailed("UP 主名片解析失败")
        }
        return card
    }

    /// Follows (`follow == true`) or unfollows (`follow == false`) a Bilibili creator.
    func modifyCreatorRelation(mid: Int64, follow: Bool) async throws {
        guard isAuthenticated else { throw BilibiliError.loginRequired }
        guard let csrf = csrfToken, !csrf.isEmpty else { throw BilibiliError.missingCSRFToken }
        guard let url = URL(string: "https://api.bilibili.com/x/relation/modify") else {
            throw BilibiliError.invalidURL
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 12
        applyCommunityHeaders(to: &req)
        req.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")

        let act = follow ? "1" : "2"
        let body = "fid=\(mid)&act=\(act)&re_src=11&csrf=\(csrf)"
        req.httpBody = Data(body.utf8)

        let (data, _) = try await URLSession.shared.data(for: req)
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let code = obj["code"] as? Int, code != 0 {
            let msg = (obj["message"] as? String) ?? "操作失败"
            throw BilibiliError.apiError(code: code, message: msg)
        }
    }

    /// Fetches a creator's uploaded videos using Wbi-signed `x/space/wbi/arc/search`.
    func fetchCreatorVideos(
        mid: Int64,
        page: Int = 1,
        pageSize: Int = 24,
        order: BiliCreatorArchiveOrder = .pubdate
    ) async throws -> (items: [BiliVideoCard], hasMore: Bool) {
        let keys = try await fetchLiveWbiKeys()
        let signed = BiliWbiSigner.sign(
            params: [
                "mid": "\(mid)",
                "ps": "\(pageSize)",
                "pn": "\(page)",
                "order": order.rawValue,
                "tid": "0"
            ],
            imgKey: keys.imgKey,
            subKey: keys.subKey
        )
        guard let url = URL(string: "https://api.bilibili.com/x/space/wbi/arc/search?\(signed.queryString)") else {
            throw BilibiliError.invalidURL
        }
        let data = try await performCommunityGET(url: url)
        return BilibiliCommunityParser.parseCreatorVideos(from: data)
    }

    /// Fetches video comments (hot or latest) via Wbi-signed `x/v2/reply/wbi/main` (works without login for public comments).
    func fetchVideoComments(
        aid: Int64,
        sortMode: BiliCommentSortMode = .hot,
        cursor: Int = 0
    ) async throws -> BiliCommentsPage {
        guard aid > 0 else {
            return BiliCommentsPage(totalCount: 0, items: [], nextCursor: 0, isEnd: true)
        }
        let keys = try await fetchLiveWbiKeys()
        let signed = BiliWbiSigner.sign(
            params: [
                "oid": "\(aid)",
                "type": "1",
                "mode": "\(sortMode.rawValue)",
                "next": "\(cursor)",
                "ps": "20"
            ],
            imgKey: keys.imgKey,
            subKey: keys.subKey
        )
        guard let url = URL(string: "https://api.bilibili.com/x/v2/reply/wbi/main?\(signed.queryString)") else {
            throw BilibiliError.invalidURL
        }
        let data = try await performCommunityGET(url: url)
        return BilibiliCommunityParser.parseCommentsPage(from: data)
    }

    // MARK: - Helpers

    private func fetchLiveWbiKeys() async throws -> (imgKey: String, subKey: String) {
        guard let url = URL(string: "https://api.bilibili.com/x/web-interface/nav") else {
            throw BilibiliError.invalidURL
        }
        let data = try await performCommunityGET(url: url)
        if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let d = root["data"] as? [String: Any],
           let wbi = d["wbi_img"] as? [String: Any],
           let imgURL = wbi["img_url"] as? String,
           let subURL = wbi["sub_url"] as? String {
            return (BiliWbiSigner.extractKey(from: imgURL), BiliWbiSigner.extractKey(from: subURL))
        }
        throw BilibiliError.decodingFailed("无法获取 Wbi 签名密钥")
    }

    private func performCommunityGET(url: URL) async throws -> Data {
        var req = URLRequest(url: url)
        req.timeoutInterval = 12
        applyCommunityHeaders(to: &req)
        let (data, _) = try await URLSession.shared.data(for: req)
        return data
    }

    private func applyCommunityHeaders(to req: inout URLRequest) {
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        req.setValue("https://www.bilibili.com", forHTTPHeaderField: "Referer")
        let cookie = rawCookieString
        if !cookie.isEmpty {
            req.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
    }
}

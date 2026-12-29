import Foundation

// MARK: - Search Query (title + season/episode parsed from the playing VOD)

public struct SubtitleSearchQuery: Equatable, Hashable, Sendable {
    public var title: String
    public var season: Int?
    public var episode: Int?

    public init(title: String, season: Int? = nil, episode: Int? = nil) {
        self.title = title
        self.season = season
        self.episode = episode
    }

    public var isEpisode: Bool { episode != nil }

    /// `S01E05` style token (season defaults to 1).
    public var episodeToken: String? {
        guard let episode else { return nil }
        return String(format: "S%02ldE%02ld", season ?? 1, episode)
    }

    public var displayLabel: String {
        guard let episode else { return title }
        if let season, season > 1 {
            return "\(title) · 第\(season)季 第\(episode)集"
        }
        return "\(title) · 第\(episode)集"
    }
}

public enum SubtitleQueryBuilder {
    private static func regex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    private static let seasonEpisodePattern = regex(#"S(\d{1,2})[ ._-]?E(\d{1,3})(?![0-9])"#)
    private static let chineseEpisodePattern = regex(#"第\s*([0-9]{1,4}|[零一二两三四五六七八九十百]+)\s*[集话話期]"#)
    private static let episodeTokenPattern = regex(#"(?:^|[^A-Za-z0-9])EP?[ ._-]?(\d{1,3})(?![0-9])"#)
    private static let pureNumberPattern = regex(#"^\s*(\d{1,3})\s*$"#)
    private static let noisePattern = regex(#"(全集|完结|完結|国语|國語|粤语|粵語|中字|高清|蓝光|藍光|未删减版?|抢先版|更新至.*$)|(?<![A-Za-z0-9])(HD|1080P|720P|4K)(?![A-Za-z0-9])"#)

    /// Builds the query from the player's current request (VOD name + current episode label).
    public static func query(from request: PlaybackMediaRequest?) -> SubtitleSearchQuery {
        guard let request else { return SubtitleSearchQuery(title: "") }
        let vodName = request.vodContext?.vodName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawTitle = vodName.isEmpty ? request.title : vodName
        if request.isLive {
            return SubtitleSearchQuery(title: rawTitle)
        }
        var label: String?
        if request.episodes.indices.contains(request.currentEpisodeIndex) {
            label = request.episodes[request.currentEpisodeIndex].title
        }
        if label?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
            label = request.subtitle
        }
        let fallback = request.episodes.count > 1 ? request.currentEpisodeIndex + 1 : nil
        return query(title: rawTitle, episodeLabel: label, fallbackEpisodeIndex: fallback)
    }

    public static func query(title: String, episodeLabel: String?, fallbackEpisodeIndex: Int?) -> SubtitleSearchQuery {
        let parsed = SeasonTitles.parse(title)
        var core = parsed.core.isEmpty ? title.trimmingCharacters(in: .whitespacesAndNewlines) : parsed.core
        var season = parsed.season
        var episode: Int?

        if let label = episodeLabel, !label.isEmpty {
            if let se = seasonEpisode(from: label) {
                season = season ?? se.season
                episode = se.episode
            } else {
                episode = episodeNumber(from: label)
            }
        }
        // File-name style titles such as `Show.Name.S02E03.1080p`
        if let se = seasonEpisode(from: core) {
            season = season ?? se.season
            episode = episode ?? se.episode
            if let re = seasonEpisodePattern {
                let ns = core as NSString
                if let m = re.firstMatch(in: core, options: [], range: NSRange(location: 0, length: ns.length)) {
                    core = ns.substring(to: m.range.location)
                }
            }
            core = core.replacingOccurrences(of: #"[._]+"#, with: " ", options: .regularExpression)
        }
        if episode == nil, let fallbackEpisodeIndex {
            episode = fallbackEpisodeIndex
        }
        return SubtitleSearchQuery(title: stripNoise(core), season: season, episode: episode)
    }

    public static func bilibiliKeys(aid: Int64, cid: Int64) -> (show: String, media: String) {
        ("bili:\(aid)", "bili:\(aid):\(cid)")
    }

    /// Stable keys used to drop subtitles when the player switches to another episode / show.
    public static func keys(for request: PlaybackMediaRequest) -> (show: String, media: String) {
        if let bili = request.bilibiliContext {
            return bilibiliKeys(aid: bili.aid, cid: bili.cid)
        }
        let q = query(from: request)
        let normalizedTitle = q.title.lowercased().replacingOccurrences(of: " ", with: "")
        let show = "\(request.isLive ? "live" : "vod")|\(normalizedTitle)|S\(q.season ?? 1)"
        let media: String
        if let episode = q.episode {
            media = "\(show)#E\(episode)"
        } else if request.episodes.count > 1 {
            media = "\(show)#I\(request.currentEpisodeIndex)"
        } else {
            media = "\(show)#single"
        }
        return (show, media)
    }

    public static func seasonEpisode(from text: String) -> (season: Int, episode: Int)? {
        guard let groups = firstMatch(seasonEpisodePattern, in: text), groups.count >= 3,
              let season = Int(groups[1]), let episode = Int(groups[2]) else { return nil }
        return (season, episode)
    }

    public static func episodeNumber(from text: String) -> Int? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if let se = seasonEpisode(from: s) { return se.episode }
        if let groups = firstMatch(chineseEpisodePattern, in: s), groups.count >= 2 {
            let token = groups[1]
            if let n = Int(token) { return n }
            if let n = chineseNumber(token) { return n }
        }
        if let groups = firstMatch(pureNumberPattern, in: s), groups.count >= 2, let n = Int(groups[1]) {
            return n
        }
        if let groups = firstMatch(episodeTokenPattern, in: s), groups.count >= 2, let n = Int(groups[1]) {
            return n
        }
        return nil
    }

    /// `十二` → 12, `二十五` → 25, `一百零五` → 105.
    public static func chineseNumber(_ raw: String) -> Int? {
        let digits: [Character: Int] = ["零": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        var total = 0
        var current = 0
        for ch in raw {
            if let d = digits[ch] {
                current = d
            } else if ch == "十" {
                total += (current == 0 ? 1 : current) * 10
                current = 0
            } else if ch == "百" {
                total += (current == 0 ? 1 : current) * 100
                current = 0
            } else {
                return nil
            }
        }
        total += current
        return total > 0 ? total : nil
    }

    /// Whether a subtitle title / file name refers to the requested episode (season defaults to 1).
    public static func episodeMatches(_ text: String, season: Int?, episode: Int) -> Bool {
        let wantedSeason = season ?? 1
        if let se = seasonEpisode(from: text) {
            return se.episode == episode && se.season == wantedSeason
        }
        if let ep = episodeNumber(from: text) {
            if let foundSeason = SeasonTitles.parse(text).season, foundSeason != wantedSeason {
                return false
            }
            return ep == episode
        }
        return false
    }

    static func stripNoise(_ raw: String) -> String {
        var t = raw
        if let re = noisePattern {
            t = re.stringByReplacingMatches(in: t, options: [], range: NSRange(location: 0, length: (t as NSString).length), withTemplate: " ")
        }
        t = t.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return t.trimmingCharacters(in: CharacterSet(charactersIn: " -_·:：,，.。|/"))
    }

    private static func firstMatch(_ re: NSRegularExpression?, in s: String) -> [String]? {
        guard let re else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, options: [], range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { idx in
            let r = m.range(at: idx)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
    }
}

// MARK: - Search Results

public enum SubtitleProvider: String, Hashable, Sendable {
    case assrt = "射手网"
    case openSubtitles = "OpenSubtitles"
}

public struct SubtitleSearchResult: Identifiable, Hashable, Sendable {
    public let provider: SubtitleProvider
    /// assrt subtitle id, or OpenSubtitles `file_id`.
    public let remoteID: String
    public let title: String
    public let detail: String
    public let languageLabel: String
    public let isChinese: Bool
    public let matchesEpisode: Bool
    public let downloadCount: Int
    public let isMachineTranslated: Bool

    public var id: String { "\(provider.rawValue)-\(remoteID)" }

    public init(
        provider: SubtitleProvider,
        remoteID: String,
        title: String,
        detail: String,
        languageLabel: String,
        isChinese: Bool,
        matchesEpisode: Bool,
        downloadCount: Int = 0,
        isMachineTranslated: Bool = false
    ) {
        self.provider = provider
        self.remoteID = remoteID
        self.title = title
        self.detail = detail
        self.languageLabel = languageLabel
        self.isChinese = isChinese
        self.matchesEpisode = matchesEpisode
        self.downloadCount = downloadCount
        self.isMachineTranslated = isMachineTranslated
    }

    /// Chinese first, then exact episode, then human-made and popular subtitles.
    public var score: Int {
        (isChinese ? 100 : 0)
            + (matchesEpisode ? 60 : 0)
            + (provider == .assrt ? 5 : 0)
            + (isMachineTranslated ? -15 : 0)
            + min(downloadCount / 500, 20)
    }
}

public enum OnlineSubtitleError: Error, LocalizedError, Equatable {
    case missingCredential(String)
    case api(String)
    case keywordTooShort
    case archiveOnly
    case notFound
    case http(Int)

    public var errorDescription: String? {
        switch self {
        case .missingCredential(let name): return "未配置 \(name)"
        case .api(let message): return message
        case .keywordTooShort: return "片名太短（射手网要求至少 3 个字符），请手动补充关键词"
        case .archiveOnly: return "该字幕只有压缩包，暂不支持直接加载，请换一条"
        case .notFound: return "字幕不存在或已失效"
        case .http(let code): return "网络请求失败（HTTP \(code)）"
        }
    }
}

enum SubtitleNet {
    static let userAgent = "Lgerkino v2.7.0"
    static let subtitleExtensions: Set<String> = ["srt", "ass", "ssa", "vtt"]

    /// assrt returns raw URLs with spaces / CJK characters; iOS 16 `URL(string:)` rejects those.
    static func lenientURL(_ raw: String) -> URL? {
        if let url = URL(string: raw) { return url }
        guard let encoded = raw.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return nil }
        return URL(string: encoded)
    }

    static func isSubtitleFile(_ name: String) -> Bool {
        subtitleExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    static func fetch(_ url: URL, headers: [String: String] = [:], session: URLSession) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw OnlineSubtitleError.http(http.statusCode)
        }
        return data
    }

    static func intValue(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let s = any as? String { return Int(s) }
        if let n = any as? NSNumber { return n.intValue }
        return nil
    }
}

// MARK: - 射手网(伪) assrt.net API — https://assrt.net/api/doc

public struct AssrtSubtitleClient {
    public static let baseURL = "https://api.assrt.net/v1"
    public let token: String
    public let session: URLSession

    public init(token: String, session: URLSession = .shared) {
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        self.session = session
    }

    public func search(_ query: SubtitleSearchQuery) async throws -> [SubtitleSearchResult] {
        guard !token.isEmpty else { throw OnlineSubtitleError.missingCredential("射手网 Token") }
        var keywords: [String] = []
        if let epToken = query.episodeToken { keywords.append("\(query.title) \(epToken)") }
        keywords.append(query.title)

        var results: [SubtitleSearchResult] = []
        var seen = Set<String>()
        var searchedAny = false
        for keyword in keywords {
            let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 3 else { continue }
            searchedAny = true
            let sub = try await call("sub/search", ["q": trimmed, "cnt": "15", "pos": "0"])
            let rows = sub["subs"] as? [[String: Any]] ?? []
            for row in rows {
                guard let parsed = Self.parseSearchEntry(row, query: query), !seen.contains(parsed.id) else { continue }
                seen.insert(parsed.id)
                results.append(parsed)
            }
            if results.contains(where: { $0.isChinese && $0.matchesEpisode }) { break }
        }
        if !searchedAny { throw OnlineSubtitleError.keywordTooShort }
        return results
    }

    public func download(_ result: SubtitleSearchResult, query: SubtitleSearchQuery) async throws -> (data: Data, fileName: String) {
        let sub = try await call("sub/detail", ["id": result.remoteID])
        guard let entry = (sub["subs"] as? [[String: Any]])?.first else { throw OnlineSubtitleError.notFound }

        let files: [(name: String, url: URL)] = ((entry["filelist"] as? [[String: Any]]) ?? []).compactMap { file -> (name: String, url: URL)? in
            guard let name = file["f"] as? String,
                  let raw = file["url"] as? String,
                  SubtitleNet.isSubtitleFile(name),
                  let url = SubtitleNet.lenientURL(raw) else { return nil }
            return (name, url)
        }
        if let best = Self.pickBestFile(files.map { $0.name }, query: query), let match = files.first(where: { $0.name == best }) {
            return (try await SubtitleNet.fetch(match.url, session: session), match.name)
        }
        if let fileName = entry["filename"] as? String,
           SubtitleNet.isSubtitleFile(fileName),
           let raw = entry["url"] as? String,
           let url = SubtitleNet.lenientURL(raw) {
            return (try await SubtitleNet.fetch(url, session: session), fileName)
        }
        throw OnlineSubtitleError.archiveOnly
    }

    /// Inside multi-file packs prefer the requested episode and Simplified-Chinese / bilingual files.
    public static func pickBestFile(_ names: [String], query: SubtitleSearchQuery) -> String? {
        guard !names.isEmpty else { return nil }
        func score(_ name: String) -> Int {
            let lower = name.lowercased()
            var s = 0
            if let episode = query.episode, SubtitleQueryBuilder.episodeMatches(name, season: query.season, episode: episode) { s += 50 }
            if lower.contains("chs") || lower.contains(".sc.") || lower.contains("简") || lower.contains("zh-cn") || lower.contains(".gb.") { s += 20 }
            if lower.contains("cht") || lower.contains(".tc.") || lower.contains("繁") || lower.contains("big5") { s += 12 }
            if lower.contains("eng") || lower.contains("双语") || lower.contains("&") { s += 4 }
            if lower.hasSuffix(".srt") { s += 2 }
            if lower.hasSuffix(".ass") { s += 1 }
            return s
        }
        return names.max { score($0) < score($1) }
    }

    public static func parseSearchEntry(_ row: [String: Any], query: SubtitleSearchQuery) -> SubtitleSearchResult? {
        guard let id = SubtitleNet.intValue(row["id"]) else { return nil }
        let native = (row["native_name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let video = (row["videoname"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let subtype = row["subtype"] as? String ?? ""
        let site = row["release_site"] as? String ?? ""
        let lang = row["lang"] as? [String: Any]
        let langKeys: [String] = (lang?["langlist"] as? [String: Any]).map { Array($0.keys) } ?? []
        let desc = (lang?["desc"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let isChinese = langKeys.contains(where: { ["langchs", "langcht", "langdou"].contains($0) })
            || desc.contains("简") || desc.contains("繁") || desc.contains("双语") || desc.contains("中")
        let matches = query.episode.map {
            SubtitleQueryBuilder.episodeMatches("\(native) \(video)", season: query.season, episode: $0)
        } ?? true
        let detail = [site, subtype, video].filter { !$0.isEmpty }.joined(separator: " · ")
        return SubtitleSearchResult(
            provider: .assrt,
            remoteID: String(id),
            title: native.isEmpty ? (video.isEmpty ? "字幕 \(id)" : video) : native,
            detail: detail,
            languageLabel: desc.isEmpty ? (isChinese ? "中文" : "外文") : desc,
            isChinese: isChinese,
            matchesEpisode: matches,
            downloadCount: SubtitleNet.intValue(row["down_count"]) ?? 0,
            isMachineTranslated: (row["vote_machine_translate"] as? Bool) ?? false
        )
    }

    private func call(_ endpoint: String, _ params: [String: String]) async throws -> [String: Any] {
        guard var components = URLComponents(string: "\(Self.baseURL)/\(endpoint)") else {
            throw OnlineSubtitleError.api("射手网接口地址无效")
        }
        components.queryItems = params.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components.url else { throw OnlineSubtitleError.api("射手网请求参数无效") }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(SubtitleNet.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let status = SubtitleNet.intValue(root?["status"]) ?? ((response as? HTTPURLResponse)?.statusCode == 200 ? 0 : -1)
        guard status == 0, let sub = root?["sub"] as? [String: Any] else {
            switch status {
            case 20001: throw OnlineSubtitleError.api("射手网 Token 无效")
            case 30900: throw OnlineSubtitleError.api("射手网请求太频繁（每分钟 20 次），请稍后再试")
            case 101: throw OnlineSubtitleError.keywordTooShort
            case 20900: throw OnlineSubtitleError.notFound
            default:
                let message = (root?["errmsg"] as? String) ?? "错误码 \(status)"
                throw OnlineSubtitleError.api("射手网：\(message)")
            }
        }
        return sub
    }
}

// MARK: - OpenSubtitles.com REST API v1

public struct OpenSubtitlesClient {
    public static let baseURL = "https://api.opensubtitles.com/api/v1"
    public let apiKey: String
    public let session: URLSession

    public init(apiKey: String, session: URLSession = .shared) {
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.session = session
    }

    public func search(
        _ query: SubtitleSearchQuery,
        tmdbID: Int?,
        alternateTitle: String?,
        languages: String
    ) async throws -> [SubtitleSearchResult] {
        guard !apiKey.isEmpty else { throw OnlineSubtitleError.missingCredential("OpenSubtitles API Key") }
        var params: [String: String] = ["languages": languages]
        if let tmdbID {
            params[query.isEpisode ? "parent_tmdb_id" : "tmdb_id"] = String(tmdbID)
        } else {
            let title = (alternateTitle?.isEmpty == false ? alternateTitle! : query.title).lowercased()
            params["query"] = title
        }
        if let episode = query.episode {
            params["episode_number"] = String(episode)
            params["season_number"] = String(query.season ?? 1)
        }

        guard var components = URLComponents(string: "\(Self.baseURL)/subtitles") else { return [] }
        // OpenSubtitles asks for alphabetically sorted parameters (otherwise it answers with a redirect).
        components.queryItems = params.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components.url else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        applyHeaders(&request)
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw Self.describe(status: http.statusCode, data: data)
        }
        return Self.parseSearch(data: data, query: query)
    }

    public func download(_ result: SubtitleSearchResult) async throws -> (data: Data, fileName: String) {
        guard let fileID = Int(result.remoteID) else { throw OnlineSubtitleError.notFound }
        guard let url = URL(string: "\(Self.baseURL)/download") else { throw OnlineSubtitleError.notFound }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        applyHeaders(&request)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["file_id": fileID])
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw Self.describe(status: http.statusCode, data: data)
        }
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let link = root["link"] as? String,
              let linkURL = SubtitleNet.lenientURL(link) else {
            throw OnlineSubtitleError.api("OpenSubtitles 没有返回下载链接")
        }
        let name = (root["file_name"] as? String) ?? "\(result.title).srt"
        return (try await SubtitleNet.fetch(linkURL, session: session), name)
    }

    public static func parseSearch(data: Data, query: SubtitleSearchQuery) -> [SubtitleSearchResult] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rows = root["data"] as? [[String: Any]] else { return [] }
        return rows.compactMap { row -> SubtitleSearchResult? in
            guard let attributes = row["attributes"] as? [String: Any],
                  let file = (attributes["files"] as? [[String: Any]])?.first,
                  let fileID = SubtitleNet.intValue(file["file_id"]) else { return nil }
            let language = (attributes["language"] as? String ?? "").lowercased()
            let feature = attributes["feature_details"] as? [String: Any]
            let featureTitle = (feature?["title"] as? String) ?? (feature?["movie_name"] as? String) ?? query.title
            let release = attributes["release"] as? String ?? ""
            let fileName = file["file_name"] as? String ?? ""
            var matches = true
            if let wanted = query.episode, let found = SubtitleNet.intValue(feature?["episode_number"]) {
                let foundSeason = SubtitleNet.intValue(feature?["season_number"])
                matches = found == wanted && (foundSeason == nil || foundSeason == (query.season ?? 1))
            }
            let machine = (attributes["machine_translated"] as? Bool ?? false) || (attributes["ai_translated"] as? Bool ?? false)
            let detail = [release, fileName, machine ? "机翻" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
            return SubtitleSearchResult(
                provider: .openSubtitles,
                remoteID: String(fileID),
                title: featureTitle,
                detail: detail,
                languageLabel: languageLabel(language),
                isChinese: language.hasPrefix("zh") || language == "ze",
                matchesEpisode: matches,
                downloadCount: SubtitleNet.intValue(attributes["download_count"]) ?? 0,
                isMachineTranslated: machine
            )
        }
    }

    public static func languageLabel(_ code: String) -> String {
        switch code {
        case "zh-cn", "zh": return "简体中文"
        case "zh-tw": return "繁體中文"
        case "ze": return "中英双语"
        case "en": return "英语"
        case "ja": return "日语"
        case "ko": return "韩语"
        case "fr": return "法语"
        case "de": return "德语"
        case "es": return "西班牙语"
        case "ru": return "俄语"
        case "th": return "泰语"
        default: return code.isEmpty ? "未知" : code.uppercased()
        }
    }

    private func applyHeaders(_ request: inout URLRequest) {
        request.setValue(apiKey, forHTTPHeaderField: "Api-Key")
        request.setValue(SubtitleNet.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
    }

    private static func describe(status: Int, data: Data) -> OnlineSubtitleError {
        let message = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["message"] as? String
        switch status {
        case 401, 403: return .api("OpenSubtitles API Key 无效或没有权限")
        case 406: return .api("OpenSubtitles 今日免费下载次数已用完\(message.map { "（\($0)）" } ?? "")")
        case 429: return .api("OpenSubtitles 请求太频繁，请稍后再试")
        default:
            if let message { return .api("OpenSubtitles：\(message)") }
            return .http(status)
        }
    }
}

// MARK: - Aggregated Service

public struct OnlineSubtitleSearchOutcome: Sendable {
    public var results: [SubtitleSearchResult]
    public var errors: [String]
}

public enum OnlineSubtitleService {
    public struct Credentials: Sendable {
        public var assrtToken: String
        public var openSubtitlesApiKey: String
        public var openSubtitlesLanguages: String
        public var tmdbToken: String
        public var tmdbBaseURL: String?

        public init(assrtToken: String, openSubtitlesApiKey: String, openSubtitlesLanguages: String, tmdbToken: String, tmdbBaseURL: String?) {
            self.assrtToken = assrtToken
            self.openSubtitlesApiKey = openSubtitlesApiKey
            self.openSubtitlesLanguages = openSubtitlesLanguages
            self.tmdbToken = tmdbToken
            self.tmdbBaseURL = tmdbBaseURL
        }
    }

    @MainActor
    public static func credentials(from settings: SubtitleServiceSettings) -> Credentials {
        Credentials(
            assrtToken: settings.assrtToken.trimmingCharacters(in: .whitespacesAndNewlines),
            openSubtitlesApiKey: settings.openSubtitlesApiKey.trimmingCharacters(in: .whitespacesAndNewlines),
            openSubtitlesLanguages: settings.normalizedOpenSubtitlesLanguages,
            tmdbToken: settings.tmdbToken,
            tmdbBaseURL: settings.tmdbBaseURL
        )
    }

    /// Searches every configured provider in parallel and returns results sorted best-first.
    public static func search(_ query: SubtitleSearchQuery, credentials: Credentials) async -> OnlineSubtitleSearchOutcome {
        async let assrtPart = searchAssrt(query, credentials: credentials)
        async let openPart = searchOpenSubtitles(query, credentials: credentials)
        let (a, o) = await (assrtPart, openPart)
        let merged = (a.results + o.results).enumerated().sorted { lhs, rhs in
            lhs.element.score == rhs.element.score ? lhs.offset < rhs.offset : lhs.element.score > rhs.element.score
        }.map { $0.element }
        return OnlineSubtitleSearchOutcome(results: merged, errors: [a.error, o.error].compactMap { $0 })
    }

    public static func download(
        _ result: SubtitleSearchResult,
        query: SubtitleSearchQuery,
        credentials: Credentials
    ) async throws -> (data: Data, fileName: String) {
        switch result.provider {
        case .assrt:
            return try await AssrtSubtitleClient(token: credentials.assrtToken).download(result, query: query)
        case .openSubtitles:
            return try await OpenSubtitlesClient(apiKey: credentials.openSubtitlesApiKey).download(result)
        }
    }

    /// Picks what "一键匹配" loads: for series only exact-episode hits are eligible.
    public static func pickBest(_ results: [SubtitleSearchResult], query: SubtitleSearchQuery) -> [SubtitleSearchResult] {
        let eligible = query.isEpisode ? results.filter(\.matchesEpisode) : results
        return eligible.sorted { $0.score > $1.score }
    }

    private static func searchAssrt(_ query: SubtitleSearchQuery, credentials: Credentials) async -> (results: [SubtitleSearchResult], error: String?) {
        guard !credentials.assrtToken.isEmpty, !query.title.isEmpty else { return ([], nil) }
        do {
            return (try await AssrtSubtitleClient(token: credentials.assrtToken).search(query), nil)
        } catch {
            return ([], "射手网：\(error.localizedDescription)")
        }
    }

    private static func searchOpenSubtitles(_ query: SubtitleSearchQuery, credentials: Credentials) async -> (results: [SubtitleSearchResult], error: String?) {
        guard !credentials.openSubtitlesApiKey.isEmpty, !query.title.isEmpty else { return ([], nil) }
        let client = OpenSubtitlesClient(apiKey: credentials.openSubtitlesApiKey)

        // Chinese VOD names rarely match OpenSubtitles directly: resolve the TMDB id / original title first.
        var tmdbID: Int?
        var originalTitle: String?
        if !credentials.tmdbToken.isEmpty {
            let identity = try? await TMDBMetadataClient.resolveTMDBIdentity(
                title: query.title,
                mediaType: query.isEpisode ? .tv : .movie,
                token: credentials.tmdbToken,
                baseURL: credentials.tmdbBaseURL
            )
            tmdbID = identity?.tmdbId
            originalTitle = identity?.originalTitle
        }

        do {
            var results = try await client.search(query, tmdbID: tmdbID, alternateTitle: originalTitle, languages: credentials.openSubtitlesLanguages)
            if results.isEmpty, tmdbID != nil {
                results = try await client.search(query, tmdbID: nil, alternateTitle: originalTitle, languages: credentials.openSubtitlesLanguages)
            }
            return (results, nil)
        } catch {
            return ([], "OpenSubtitles：\(error.localizedDescription)")
        }
    }
}

// MARK: - Smart Matcher (一键匹配 / 搜索 / 加载)

@MainActor
public final class SubtitleSmartMatcher: ObservableObject {
    public static let shared = SubtitleSmartMatcher()

    @Published public private(set) var isWorking = false
    @Published public private(set) var statusMessage: String?
    @Published public private(set) var lastResults: [SubtitleSearchResult] = []
    @Published public private(set) var lastErrors: [String] = []
    @Published public private(set) var lastQuery: SubtitleSearchQuery?

    private var task: Task<Void, Never>?

    public init() {}

    private var boundMediaKey: String?

    func bind(mediaKey: String) {
        guard boundMediaKey != mediaKey else { return }
        boundMediaKey = mediaKey
        cancel()
        lastResults = []
        lastErrors = []
        lastQuery = nil
    }

    public func cancel() {
        statusMessage = nil
        task?.cancel()
        task = nil
        isWorking = false
    }

    /// Lists results only (manual pick).
    public func search(_ query: SubtitleSearchQuery, settings: SubtitleServiceSettings) {
        guard settings.hasAnySearchProvider else {
            statusMessage = "请先在下方「字幕源设置」填写射手网 Token 或 OpenSubtitles API Key"
            return
        }
        guard !query.title.isEmpty else {
            statusMessage = "请输入片名"
            return
        }
        task?.cancel()
        isWorking = true
        statusMessage = "正在搜索「\(query.displayLabel)」…"
        let credentials = OnlineSubtitleService.credentials(from: settings)
        task = Task { [weak self] in
            let outcome = await OnlineSubtitleService.search(query, credentials: credentials)
            guard let self, !Task.isCancelled else { return }
            self.lastQuery = query
            self.lastResults = outcome.results
            self.lastErrors = outcome.errors
            self.isWorking = false
            if outcome.results.isEmpty {
                self.statusMessage = outcome.errors.first ?? "没有找到匹配的字幕，可以换个片名（例如英文原名）再试"
            } else {
                let chinese = outcome.results.filter(\.isChinese).count
                self.statusMessage = "找到 \(outcome.results.count) 条字幕（中文 \(chinese) 条），点一下即可加载"
            }
        }
    }

    /// Downloads and loads one result, translating automatically when it is not Chinese.
    public func load(
        _ result: SubtitleSearchResult,
        query: SubtitleSearchQuery,
        mediaKey: String?,
        showKey: String?,
        manager: ExternalSubtitleManager,
        settings: SubtitleServiceSettings
    ) {
        task?.cancel()
        let requestID = manager.beginLoad()
        isWorking = true
        statusMessage = "正在下载「\(result.title)」…"
        let credentials = OnlineSubtitleService.credentials(from: settings)
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let file = try await OnlineSubtitleService.download(result, query: query, credentials: credentials)
                guard !Task.isCancelled else { return }
                try await self.apply(file, requestID: requestID, query: query, mediaKey: mediaKey, showKey: showKey, manager: manager, settings: settings)
            } catch {
                guard !Task.isCancelled else { return }
                self.statusMessage = error is CancellationError ? nil : error.localizedDescription
            }
            self.isWorking = false
        }
    }

    /// 一键匹配：Chinese subtitle of this exact episode first; otherwise a foreign one + automatic translation.
    public func autoMatch(
        _ query: SubtitleSearchQuery,
        mediaKey: String?,
        showKey: String?,
        manager: ExternalSubtitleManager,
        settings: SubtitleServiceSettings
    ) {
        guard settings.hasAnySearchProvider else {
            statusMessage = "请先在下方「字幕源设置」填写射手网 Token 或 OpenSubtitles API Key"
            return
        }
        guard !query.title.isEmpty else {
            statusMessage = "没有识别到片名，请在搜索框里手动输入"
            return
        }
        task?.cancel()
        let requestID = manager.beginLoad()
        isWorking = true
        statusMessage = "正在为「\(query.displayLabel)」匹配字幕…"
        let credentials = OnlineSubtitleService.credentials(from: settings)
        task = Task { [weak self] in
            let outcome = await OnlineSubtitleService.search(query, credentials: credentials)
            guard let self, !Task.isCancelled else { return }
            self.lastQuery = query
            self.lastResults = outcome.results
            self.lastErrors = outcome.errors
            guard manager.acceptsLoad(requestID, mediaKey: mediaKey) else {
                self.statusMessage = nil
                self.isWorking = false
                return
            }
            let candidates = OnlineSubtitleService.pickBest(outcome.results, query: query)
            guard !candidates.isEmpty else {
                self.isWorking = false
                if outcome.results.isEmpty {
                    self.statusMessage = outcome.errors.first ?? "没有找到「\(query.displayLabel)」的字幕"
                } else {
                    self.statusMessage = "没有找到与本集完全对应的字幕，下面列出了相近结果，可手动选择"
                }
                return
            }
            var lastError: String?
            for candidate in candidates.prefix(3) {
                do {
                    let file = try await OnlineSubtitleService.download(candidate, query: query, credentials: credentials)
                    guard !Task.isCancelled else { return }
                    try await self.apply(file, requestID: requestID, query: query, mediaKey: mediaKey, showKey: showKey, manager: manager, settings: settings)
                    self.isWorking = false
                    return
                } catch {
                    if Task.isCancelled { return }
                    if error is CancellationError {
                        self.isWorking = false
                        self.statusMessage = nil
                        return
                    }
                    lastError = error.localizedDescription
                }
            }
            self.isWorking = false
            self.statusMessage = lastError ?? "字幕下载失败"
        }
    }

    private func apply(
        _ file: (data: Data, fileName: String),
        requestID: UUID,
        query: SubtitleSearchQuery,
        mediaKey: String?,
        showKey: String?,
        manager: ExternalSubtitleManager,
        settings: SubtitleServiceSettings
    ) async throws {
        let count = try await manager.install(file.data, name: file.fileName, source: .online,
                                              mediaKey: mediaKey, showKey: showKey, requestID: requestID)
        var message = "已加载「\(file.fileName)」\(count) 条 · \(manager.languageLabel)"
        if manager.isForeignLanguage && settings.autoTranslate {
            if let problem = SubtitleTranslationLauncher.start(manager: manager, settings: settings, context: query.title) {
                message += "；\(problem)"
            } else {
                message += "，正在翻译成中文…"
            }
        }
        statusMessage = message
    }
}

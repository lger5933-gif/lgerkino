import Foundation

// MARK: - IPTV Parsed Models & EPG Models

public struct IPTVParseResult: Equatable, Sendable {
    public let groups: [String]
    public let channels: [LiveChannel]
    public let epgUrl: String?

    public init(groups: [String], channels: [LiveChannel], epgUrl: String? = nil) {
        self.groups = groups
        self.channels = channels
        self.epgUrl = epgUrl
    }
}

public struct LiveSourceData: Equatable, Sendable {
    public let sourceId: String
    public let sourceName: String
    public let groups: [String]
    public let channels: [LiveChannel]
    public let epgUrl: String?
    public let updatedAt: Double
    public let warning: String?

    public init(
        sourceId: String,
        sourceName: String,
        groups: [String],
        channels: [LiveChannel],
        epgUrl: String? = nil,
        updatedAt: Double,
        warning: String? = nil
    ) {
        self.sourceId = sourceId
        self.sourceName = sourceName
        self.groups = groups
        self.channels = channels
        self.epgUrl = epgUrl
        self.updatedAt = updatedAt
        self.warning = warning
    }
}

public struct EPGProgram: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let channelKey: String
    public let title: String
    public let detail: String?
    public let startTime: Date
    public let endTime: Date

    public init(
        id: String = UUID().uuidString,
        channelKey: String,
        title: String,
        detail: String? = nil,
        startTime: Date,
        endTime: Date
    ) {
        self.id = id
        self.channelKey = channelKey
        self.title = title
        self.detail = detail
        self.startTime = startTime
        self.endTime = endTime
    }

    public func progress(at date: Date) -> Double {
        let total = endTime.timeIntervalSince(startTime)
        guard total > 0 else { return 0 }
        let elapsed = date.timeIntervalSince(startTime)
        return min(max(elapsed / total, 0), 1)
    }
}

public struct EPGNowNext: Equatable, Sendable {
    public let current: EPGProgram?
    public let next: EPGProgram?

    public init(current: EPGProgram?, next: EPGProgram?) {
        self.current = current
        self.next = next
    }
}

public struct EPGSchedule: Sendable {
    /// Keyed by normalized channel key (lowercase, trimmed, stripped HD suffixes).
    private let programsByChannel: [String: [EPGProgram]]

    public init(programs: [EPGProgram]) {
        var grouped: [String: [EPGProgram]] = [:]
        for item in programs {
            let norm = Self.normalizeChannelKey(item.channelKey)
            grouped[norm, default: []].append(item)
        }
        for (k, list) in grouped {
            var seen: Set<String> = []
            var deduped: [EPGProgram] = []
            for item in list {
                let sig = "\(Int64(item.startTime.timeIntervalSince1970))|\(Int64(item.endTime.timeIntervalSince1970))|\(item.title)"
                if seen.insert(sig).inserted {
                    deduped.append(item)
                }
            }
            grouped[k] = deduped.sorted { $0.startTime < $1.startTime }
        }
        self.programsByChannel = grouped
    }

    public var channelCount: Int { programsByChannel.count }
    public var isEmpty: Bool { programsByChannel.isEmpty }

    public func programs(for channel: LiveChannel) -> [EPGProgram] {
        let candidates = [channel.tvgId, channel.tvgName, channel.name]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        for candidate in candidates {
            let norm = Self.normalizeChannelKey(candidate)
            if let hit = programsByChannel[norm], !hit.isEmpty {
                return hit
            }
        }
        return []
    }

    public func currentAndNext(for channel: LiveChannel, at date: Date = Date()) -> EPGNowNext? {
        let list = programs(for: channel)
        guard !list.isEmpty else { return nil }

        if let idx = list.firstIndex(where: { $0.startTime <= date && date < $0.endTime }) {
            let nextItem = list.indices.contains(idx + 1) ? list[idx + 1] : nil
            return EPGNowNext(current: list[idx], next: nextItem)
        }
        if let upcoming = list.first(where: { $0.startTime > date }) {
            return EPGNowNext(current: nil, next: upcoming)
        }
        return nil
    }

    public static func normalizeChannelKey(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let suffixes = ["超清", "高清", "蓝光", "4k", "hd", "fhd", "uhd", "hevc", "h265"]
        for suffix in suffixes {
            if s.hasSuffix(suffix) && s.count > suffix.count {
                s = String(s.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        s = s.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "_", with: "")
        return s
    }
}

// MARK: - IPTV M3U / M3U8 / TVBox TXT Playlist Parser (100% Desktop-Aligned)

public enum IPTVParser {
    private static let streamProtocolRegex = try? NSRegularExpression(
        pattern: #"^(?:https?|rtmps?|rtsp|udp|rtp|mms|mmsh)://"#,
        options: [.caseInsensitive]
    )
    private static let attrRegex = try? NSRegularExpression(
        pattern: #"([a-zA-Z0-9_-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s,]+))"#,
        options: []
    )

    public static func parse(content: String, fallbackGroup: String = "全部频道") -> IPTVParseResult {
        let cleaned = content.hasPrefix("\u{FEFF}") ? String(content.dropFirst()) : content
        let rawLines = cleaned.components(separatedBy: .newlines)

        var epgUrl: String?
        var groupsOrder: [String] = []
        var groupsSet: Set<String> = []
        var channelIndexByKey: [String: Int] = [:]
        var channelsOrder: [LiveChannel] = []

        func ensureGroup(_ rawGroup: String) -> String {
            let trimmed = rawGroup.trimmingCharacters(in: .whitespacesAndNewlines)
            let group = trimmed.isEmpty ? fallbackGroup : trimmed
            if !groupsSet.contains(group) {
                groupsSet.insert(group)
                groupsOrder.append(group)
            }
            return group
        }

        func addChannel(
            name rawName: String,
            group rawGroup: String,
            logo: String?,
            tvgId: String?,
            tvgName: String?,
            lines: [LiveStreamLine]
        ) {
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !lines.isEmpty else { return }
            let group = ensureGroup(rawGroup)
            let key = "\(group)::\(name.lowercased())"

            if let existingIdx = channelIndexByKey[key] {
                var existing = channelsOrder[existingIdx]
                var seenURLs = Set(existing.lines.map(\.url))
                for line in lines where !seenURLs.contains(line.url) {
                    seenURLs.insert(line.url)
                    existing.lines.append(line)
                }
                if (existing.logo ?? "").isEmpty, let logo, !logo.isEmpty { existing.logo = logo }
                if (existing.tvgId ?? "").isEmpty, let tvgId, !tvgId.isEmpty { existing.tvgId = tvgId }
                if (existing.tvgName ?? "").isEmpty, let tvgName, !tvgName.isEmpty { existing.tvgName = tvgName }
                channelsOrder[existingIdx] = existing
                return
            }

            var dedupLines: [LiveStreamLine] = []
            var seen: Set<String> = []
            for line in lines where !seen.contains(line.url) {
                seen.insert(line.url)
                dedupLines.append(line)
            }

            let base64URL = Data(key.utf8)
                .base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
            let id = "ch-\(channelsOrder.count + 1)-\(base64URL.prefix(12))"

            let ch = LiveChannel(
                id: id,
                name: name,
                group: group,
                logo: (logo?.isEmpty == false) ? logo : nil,
                tvgId: (tvgId?.isEmpty == false) ? tvgId : nil,
                tvgName: (tvgName?.isEmpty == false) ? tvgName : nil,
                lines: dedupLines
            )
            channelIndexByKey[key] = channelsOrder.count
            channelsOrder.append(ch)
        }

        let isM3U = rawLines.contains { raw in
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            return t.hasPrefix("#EXTM3U") || t.hasPrefix("#EXTINF:")
        }

        if isM3U {
            struct PendingMeta {
                var name: String
                var group: String
                var logo: String?
                var tvgId: String?
                var tvgName: String?
                var headers: [String: String]
            }
            var pending: PendingMeta?

            for rawLine in rawLines {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.isEmpty { continue }
                let upper = line.uppercased()

                if upper.hasPrefix("#EXTM3U") {
                    let attrs = parseAttrs(line)
                    if let url = attrs["x-tvg-url"] ?? attrs["url-tvg"], !url.isEmpty {
                        epgUrl = url
                    }
                    continue
                }

                if upper.hasPrefix("#EXTINF:") {
                    var inQuote = false
                    var commaIndex: String.Index?
                    for idx in line.indices {
                        let ch = line[idx]
                        if ch == "\"" {
                            inQuote.toggle()
                        } else if ch == "," && !inQuote {
                            commaIndex = idx
                            break
                        }
                    }

                    let metaPart: String
                    let displayName: String
                    if let commaIndex {
                        metaPart = String(line[..<commaIndex])
                        displayName = String(line[line.index(after: commaIndex)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    } else {
                        metaPart = line
                        displayName = ""
                    }

                    let attrs = parseAttrs(metaPart)
                    var headers: [String: String] = [:]
                    if let ua = attrs["http-user-agent"], !ua.isEmpty { headers["User-Agent"] = ua }
                    if let ref = attrs["http-referrer"] ?? attrs["http-referer"], !ref.isEmpty { headers["Referer"] = ref }

                    let resolvedName = !displayName.isEmpty
                        ? displayName
                        : ((attrs["tvg-name"]?.isEmpty == false) ? attrs["tvg-name"]! : "未命名频道")

                    pending = PendingMeta(
                        name: resolvedName,
                        group: (attrs["group-title"]?.isEmpty == false) ? attrs["group-title"]! : fallbackGroup,
                        logo: attrs["tvg-logo"],
                        tvgId: attrs["tvg-id"],
                        tvgName: attrs["tvg-name"],
                        headers: headers
                    )
                    continue
                }

                if upper.hasPrefix("#EXTVLCOPT:"), pending != nil {
                    let opt = String(line.dropFirst("#EXTVLCOPT:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                    if let eq = opt.firstIndex(of: "=") {
                        let k = String(opt[..<eq]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        let v = String(opt[opt.index(after: eq)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !v.isEmpty {
                            if k == "http-user-agent" { pending?.headers["User-Agent"] = v }
                            if k == "http-referrer" || k == "http-referer" { pending?.headers["Referer"] = v }
                        }
                    }
                    continue
                }

                if line.hasPrefix("#") { continue }

                let streamLines = splitStreamURLEntries(line, baseHeaders: pending?.headers)
                if !streamLines.isEmpty {
                    if let meta = pending {
                        addChannel(
                            name: meta.name,
                            group: meta.group,
                            logo: meta.logo,
                            tvgId: meta.tvgId,
                            tvgName: meta.tvgName,
                            lines: streamLines
                        )
                        pending = nil
                    } else {
                        addChannel(
                            name: "频道 \(channelsOrder.count + 1)",
                            group: fallbackGroup,
                            logo: nil,
                            tvgId: nil,
                            tvgName: nil,
                            lines: streamLines
                        )
                    }
                }
            }
        } else {
            // TVBox TXT format: GroupName,#genre#  and  ChannelName,url1#url2$label
            var currentGroup = fallbackGroup

            for rawLine in rawLines {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("//") { continue }

                if line.range(of: "#genre#", options: .caseInsensitive) != nil {
                    if let sep = line.firstIndex(where: { $0 == "," || $0 == "，" }) {
                        let groupName = String(line[..<sep]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !groupName.isEmpty {
                            currentGroup = ensureGroup(groupName)
                        }
                    }
                    continue
                }

                if let sep = line.firstIndex(where: { $0 == "," || $0 == "，" }) {
                    let name = String(line[..<sep]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let urlPart = String(line[line.index(after: sep)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let streamLines = splitStreamURLEntries(urlPart, baseHeaders: nil)
                    if !name.isEmpty, !streamLines.isEmpty {
                        addChannel(
                            name: name,
                            group: currentGroup,
                            logo: nil,
                            tvgId: nil,
                            tvgName: nil,
                            lines: streamLines
                        )
                    }
                    continue
                }

                if isSupportedStreamURL(line) {
                    let streamLines = splitStreamURLEntries(line, baseHeaders: nil)
                    if !streamLines.isEmpty {
                        addChannel(
                            name: "直播流 \(channelsOrder.count + 1)",
                            group: currentGroup,
                            logo: nil,
                            tvgId: nil,
                            tvgName: nil,
                            lines: streamLines
                        )
                    }
                }
            }
        }

        return IPTVParseResult(groups: groupsOrder, channels: channelsOrder, epgUrl: epgUrl)
    }

    public static func isSupportedStreamURL(_ url: String) -> Bool {
        guard let regex = streamProtocolRegex else {
            let lower = url.lowercased()
            return lower.hasPrefix("http://") || lower.hasPrefix("https://")
        }
        let range = NSRange(url.startIndex..., in: url)
        return regex.firstMatch(in: url, options: [], range: range) != nil
    }

    private static func parseAttrs(_ header: String) -> [String: String] {
        guard let regex = attrRegex else { return [:] }
        var attrs: [String: String] = [:]
        let ns = header as NSString
        let matches = regex.matches(in: header, options: [], range: NSRange(location: 0, length: ns.length))
        for m in matches {
            guard m.numberOfRanges >= 5, m.range(at: 1).location != NSNotFound else { continue }
            let key = ns.substring(with: m.range(at: 1)).lowercased()
            var val = ""
            for idx in 2...4 {
                let r = m.range(at: idx)
                if r.location != NSNotFound {
                    val = ns.substring(with: r)
                    break
                }
            }
            attrs[key] = val.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return attrs
    }

    private static func splitStreamURLEntries(
        _ rawURLPart: String,
        baseHeaders: [String: String]?
    ) -> [LiveStreamLine] {
        let candidates = rawURLPart
            .components(separatedBy: "#")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var results: [LiveStreamLine] = []
        for cand in candidates {
            var url = cand
            var label: String?

            if let dollarIdx = cand.firstIndex(of: "$"), dollarIdx > cand.startIndex {
                let possibleURL = String(cand[..<dollarIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                if isSupportedStreamURL(possibleURL) {
                    url = possibleURL
                    let suffix = String(cand[cand.index(after: dollarIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !suffix.isEmpty && !suffix.lowercased().hasPrefix("http") {
                        label = suffix
                    }
                }
            }

            guard isSupportedStreamURL(url) else { continue }

            var mergedHeaders = (baseHeaders?.isEmpty == false) ? baseHeaders! : [:]
            if let pipeIdx = url.firstIndex(of: "|"), pipeIdx > url.startIndex {
                let rawHeaders = String(url[url.index(after: pipeIdx)...])
                url = String(url[..<pipeIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                for pair in rawHeaders.components(separatedBy: "&") {
                    guard let eq = pair.firstIndex(of: "=") else { continue }
                    let rawK = String(pair[..<eq]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let rawV = String(pair[pair.index(after: eq)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let k = rawK.removingPercentEncoding ?? rawK
                    let v = rawV.removingPercentEncoding ?? rawV
                    if !k.isEmpty && !v.isEmpty {
                        mergedHeaders[k] = v
                    }
                }
            }

            results.append(
                LiveStreamLine(
                    url: url,
                    label: label,
                    headers: mergedHeaders.isEmpty ? nil : mergedHeaders
                )
            )
        }
        return results
    }
}

// MARK: - XMLTV & JSON EPG Parser

public enum EPGParser {
    /// Parses XMLTV (`<tv><programme ...>`) or gzipped XMLTV data into an indexed `EPGSchedule`.
    public static func parseXMLTV(data: Data) throws -> EPGSchedule {
        let xmlData: Data
        if data.count >= 2 && data[data.startIndex] == 0x1F && data[data.index(after: data.startIndex)] == 0x8B {
            xmlData = try NativeCompression.inflateGzip(data)
        } else {
            xmlData = data
        }

        let delegate = XMLTVParserDelegate()
        let parser = XMLParser(data: xmlData)
        parser.delegate = delegate
        parser.parse()
        return EPGSchedule(programs: delegate.programs)
    }

    /// Parses common JSON EPG payload (`{ "channel_name": "CCTV1", "date": "2026-12-06", "epg_data": [{ "start": "19:00", "end": "19:30", "title": "新闻联播" }] }`).
    public static func parseJSONEPG(data: Data, fallbackChannel: String = "", referenceDate: Date = Date()) -> EPGSchedule {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return EPGSchedule(programs: [])
        }
        let channelName = (obj["channel_name"] as? String) ?? fallbackChannel
        let dateStr = (obj["date"] as? String) ?? Self.dayFormatter.string(from: referenceDate)
        guard let rows = obj["epg_data"] as? [[String: Any]] else {
            return EPGSchedule(programs: [])
        }

        var programs: [EPGProgram] = []
        for (idx, row) in rows.enumerated() {
            guard let title = row["title"] as? String, !title.isEmpty,
                  let startHM = row["start"] as? String,
                  let endHM = row["end"] as? String,
                  let start = Self.parseDayAndHourMinute(day: dateStr, hm: startHM),
                  var end = Self.parseDayAndHourMinute(day: dateStr, hm: endHM) else {
                continue
            }
            if end <= start {
                end = end.addingTimeInterval(24 * 3600)
            }
            programs.append(
                EPGProgram(
                    id: "json-epg-\(idx)-\(start.timeIntervalSince1970)",
                    channelKey: channelName,
                    title: title,
                    detail: row["desc"] as? String,
                    startTime: start,
                    endTime: end
                )
            )
        }
        return EPGSchedule(programs: programs)
    }

    public static func parseXMLTVDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 14 else { return nil }
        for fmt in xmltvFormatters {
            if let date = fmt.date(from: trimmed) {
                return date
            }
        }
        // Fallback: parse first 14 digits in local timezone
        let prefix14 = String(trimmed.prefix(14))
        return xmltvLocalFallbackFormatter.date(from: prefix14)
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let dayHMFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    private static let xmltvFormatters: [DateFormatter] = {
        let patterns = [
            "yyyyMMddHHmmss Z",
            "yyyyMMddHHmmssZ",
            "yyyyMMddHHmm Z",
            "yyyyMMddHHmmZ"
        ]
        return patterns.map { pattern in
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = pattern
            return f
        }
    }()

    private static let xmltvLocalFallbackFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMddHHmmss"
        return f
    }()

    private static func parseDayAndHourMinute(day: String, hm: String) -> Date? {
        dayHMFormatter.date(from: "\(day) \(hm)")
    }
}

private final class XMLTVParserDelegate: NSObject, XMLParserDelegate {
    var programs: [EPGProgram] = []

    private var currentChannel: String?
    private var currentStart: Date?
    private var currentStop: Date?
    private var currentElement: String?
    private var titleBuffer: String = ""
    private var descBuffer: String = ""
    private var channelDisplayNames: [String: String] = [:]
    private var activeChannelDefId: String?
    private var channelNameBuffer: String = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let tag = elementName.lowercased()
        currentElement = tag
        if tag == "channel" {
            activeChannelDefId = attributeDict["id"]
            channelNameBuffer = ""
        } else if tag == "programme" {
            currentChannel = attributeDict["channel"]
            currentStart = attributeDict["start"].flatMap(EPGParser.parseXMLTVDate)
            currentStop = attributeDict["stop"].flatMap(EPGParser.parseXMLTVDate)
            titleBuffer = ""
            descBuffer = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        switch currentElement {
        case "title":
            titleBuffer += string
        case "desc":
            descBuffer += string
        case "display-name":
            if activeChannelDefId != nil {
                channelNameBuffer += string
            }
        default:
            break
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let tag = elementName.lowercased()
        if tag == "display-name", let cid = activeChannelDefId {
            let trimmed = channelNameBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && channelDisplayNames[cid] == nil {
                channelDisplayNames[cid] = trimmed
            }
        } else if tag == "channel" {
            activeChannelDefId = nil
        } else if tag == "programme" {
            if let ch = currentChannel, let start = currentStart, let stop = currentStop {
                let title = titleBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
                let desc = descBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty {
                    let item = EPGProgram(
                        id: "xmltv-\(programs.count)-\(start.timeIntervalSince1970)",
                        channelKey: ch,
                        title: title,
                        detail: desc.isEmpty ? nil : desc,
                        startTime: start,
                        endTime: stop
                    )
                    programs.append(item)
                    if let displayName = channelDisplayNames[ch],
                       EPGSchedule.normalizeChannelKey(displayName) != EPGSchedule.normalizeChannelKey(ch) {
                        programs.append(
                            EPGProgram(
                                id: "xmltv-alias-\(programs.count)-\(start.timeIntervalSince1970)",
                                channelKey: displayName,
                                title: title,
                                detail: desc.isEmpty ? nil : desc,
                                startTime: start,
                                endTime: stop
                            )
                        )
                    }
                }
            }
            currentChannel = nil
            currentStart = nil
            currentStop = nil
        }
        currentElement = nil
    }
}

// MARK: - IPTV Source & EPG Cache Service

public enum IPTVServiceError: Error, LocalizedError {
    case sourceNotFound
    case emptyPlaylist
    case remoteFetchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .sourceNotFound:
            return "未找到指定的 IPTV 直播源"
        case .emptyPlaylist:
            return "未解析到有效的直播频道（支持 M3U / M3U8 / TVBox TXT 格式）"
        case .remoteFetchFailed(let detail):
            return "拉取直播源失败：\(detail)"
        }
    }
}

@MainActor
public final class IPTVService: ObservableObject {
    private var sourceRequest = UUID()
    private var epgRequest = UUID()
    @Published public private(set) var activeData: LiveSourceData?
    @Published public private(set) var activeEPG: EPGSchedule = EPGSchedule(programs: [])
    @Published public private(set) var isLoading: Bool = false
    @Published public private(set) var isLoadingEPG: Bool = false
    @Published public private(set) var lastError: String?

    private let store: LocalStore
    private let session: URLSession
    private let cacheDirectory: URL
    private var memoryCache: [String: LiveSourceData] = [:]
    private var epgCache: [String: (schedule: EPGSchedule, fetchedAt: Date)] = [:]

    public init(store: LocalStore, session: URLSession = .shared) {
        self.store = store
        self.session = session
        self.cacheDirectory = store.storageDirectory.appendingPathComponent("live", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
    }

    private func cacheFileURL(for sourceId: String) -> URL {
        let safe = sourceId.replacingOccurrences(of: "[^a-zA-Z0-9_-]", with: "_", options: .regularExpression)
        return cacheDirectory.appendingPathComponent("\(safe).m3u")
    }

    public func importLocalPlaylist(data: Data, fileName: String, customName: String? = nil) throws -> LiveSourceItem {
        let text = String(decoding: data, as: UTF8.self)
        let parsed = IPTVParser.parse(content: text)
        guard !parsed.channels.isEmpty else {
            throw IPTVServiceError.emptyPlaylist
        }

        let cleanName = (customName?.trimmingCharacters(in: .whitespacesAndNewlines))
            .flatMap { $0.isEmpty ? nil : $0 }
            ?? URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
        let id = "live-local-\(Int(Date().timeIntervalSince1970 * 1000))"
        let cacheURL = cacheFileURL(for: id)
        try Data(text.utf8).write(to: cacheURL, options: .atomic)

        let now = Date().timeIntervalSince1970 * 1000
        let item = LiveSourceItem(
            id: id,
            name: cleanName.isEmpty ? "本地歌单" : cleanName,
            url: cacheURL.path,
            origin: .local,
            enabled: true,
            epgUrl: parsed.epgUrl,
            channelCount: parsed.channels.count,
            groupCount: parsed.groups.count,
            lastUpdatedAt: now
        )
        store.upsertLiveSource(item)

        let sourceData = LiveSourceData(
            sourceId: id,
            sourceName: item.name,
            groups: parsed.groups,
            channels: parsed.channels,
            epgUrl: parsed.epgUrl,
            updatedAt: now
        )
        memoryCache[id] = sourceData
        activeData = sourceData
        return item
    }

    public func removeSource(id: String) {
        memoryCache.removeValue(forKey: id)
        try? FileManager.default.removeItem(at: cacheFileURL(for: id))
        if activeData?.sourceId == id {
            activeData = nil
            activeEPG = EPGSchedule(programs: [])
        }
        store.removeLiveSource(id: id)
    }

    @discardableResult
    public func loadSource(id sourceId: String, force: Bool = false) async throws -> LiveSourceData {
        guard let source = store.liveSources.first(where: { $0.id == sourceId }) else {
            throw IPTVServiceError.sourceNotFound
        }

        let token = UUID()
        sourceRequest = token
        epgRequest = UUID()
        isLoadingEPG = false
        if activeData?.sourceId != sourceId {
            activeData = nil
            activeEPG = EPGSchedule(programs: [])
        }
        if !force, let cached = memoryCache[sourceId],
           Date().timeIntervalSince1970 * 1000 - cached.updatedAt < 1_800_000 {
            isLoading = false
            store.selectLastLiveSource(sourceId)
            activeData = cached
            lastError = nil
            if let epg = cached.epgUrl ?? source.epgUrl, !epg.isEmpty {
                Task { if self.sourceRequest == token { await self.loadEPGIfNeeded(epgURLString: epg) } }
            }
            return cached
        }

        isLoading = true
        lastError = nil
        defer { if sourceRequest == token { isLoading = false } }

        let cacheURL = cacheFileURL(for: sourceId)
        var rawText = ""
        var warning: String?

        if source.origin == .local {
            let directURL = URL(fileURLWithPath: source.url)
            if FileManager.default.fileExists(atPath: directURL.path),
               let data = try? Data(contentsOf: directURL) {
                rawText = String(decoding: data, as: UTF8.self)
                try? data.write(to: cacheURL, options: .atomic)
            } else if FileManager.default.fileExists(atPath: cacheURL.path),
                      let data = try? Data(contentsOf: cacheURL) {
                rawText = String(decoding: data, as: UTF8.self)
                warning = "原本地文件已移动，已使用内置缓存副本"
            } else {
                let err = IPTVServiceError.remoteFetchFailed("本地直播源文件不存在，请重新导入")
                lastError = err.localizedDescription
                throw err
            }
        } else if Self.isDirectSingleStreamURL(source.url) {
            rawText = "\(source.name),\(source.url)"
        } else {
            let hasCache = FileManager.default.fileExists(atPath: cacheURL.path)
            let cacheFresh: Bool
            if !force, hasCache, let updatedAt = source.lastUpdatedAt {
                cacheFresh = (Date().timeIntervalSince1970 * 1000 - updatedAt) < 30 * 60 * 1000
            } else {
                cacheFresh = false
            }

            if cacheFresh, let data = try? Data(contentsOf: cacheURL) {
                rawText = String(decoding: data, as: UTF8.self)
            } else {
                do {
                    guard let remoteURL = URL(string: source.url.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                        throw URLError(.badURL)
                    }
                    var req = URLRequest(url: remoteURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 18)
                    req.setValue("okhttp/4.12.0", forHTTPHeaderField: "User-Agent")
                    for (k, v) in source.headers ?? [:] {
                        req.setValue(v, forHTTPHeaderField: k)
                    }
                    let (data, resp) = try await session.data(for: req)
                    guard sourceRequest == token, !Task.isCancelled else { throw CancellationError() }
                    guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
                        throw IPTVServiceError.remoteFetchFailed("HTTP \(code)")
                    }
                    let text = String(decoding: data, as: UTF8.self)
                    let isSingleHLS = (text.range(of: "#EXT-X-TARGETDURATION", options: .caseInsensitive) != nil
                        || text.range(of: "#EXT-X-STREAM-INF", options: .caseInsensitive) != nil)
                        && text.range(of: "#EXTINF:-1", options: .caseInsensitive) == nil
                    rawText = isSingleHLS ? "\(source.name),\(source.url)" : text
                    guard !IPTVParser.parse(content: rawText).channels.isEmpty else { throw IPTVServiceError.emptyPlaylist }
                    try? Data(rawText.utf8).write(to: cacheURL, options: .atomic)
                } catch {
                    guard sourceRequest == token, !Task.isCancelled else { throw CancellationError() }
                    if hasCache, let data = try? Data(contentsOf: cacheURL) {
                        rawText = String(decoding: data, as: UTF8.self)
                        warning = "远程更新失败，已使用上次缓存 (\(error.localizedDescription))"
                    } else {
                        var failed = source
                        failed.lastError = error.localizedDescription
                        store.upsertLiveSource(failed)
                        lastError = error.localizedDescription
                        throw error
                    }
                }
            }
        }

        let parsed = IPTVParser.parse(content: rawText)
        guard !parsed.channels.isEmpty else {
            let err = IPTVServiceError.emptyPlaylist
            lastError = err.localizedDescription
            throw err
        }

        let resolvedEPG = source.epgUrl ?? parsed.epgUrl
        let now = Date().timeIntervalSince1970 * 1000
        var updatedSource = source
        updatedSource.epgUrl = resolvedEPG
        updatedSource.channelCount = parsed.channels.count
        updatedSource.groupCount = parsed.groups.count
        if warning == nil { updatedSource.lastUpdatedAt = now }
        updatedSource.lastError = warning
        store.upsertLiveSource(updatedSource)
        store.selectLastLiveSource(source.id)

        let result = LiveSourceData(
            sourceId: source.id,
            sourceName: source.name,
            groups: parsed.groups,
            channels: parsed.channels,
            epgUrl: resolvedEPG,
            updatedAt: now,
            warning: warning
        )
        if warning == nil { memoryCache[sourceId] = result } else { memoryCache[sourceId] = nil }
        activeData = result

        if let epg = resolvedEPG, !epg.isEmpty {
            Task { if self.sourceRequest == token { await self.loadEPGIfNeeded(epgURLString: epg) } }
        } else {
            activeEPG = EPGSchedule(programs: [])
        }
        return result
    }

    public func loadEPGIfNeeded(epgURLString: String) async {
        let request = UUID()
        epgRequest = request
        isLoadingEPG = false
        let trimmed = epgURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else { return }

        if let cached = epgCache[trimmed], Date().timeIntervalSince(cached.fetchedAt) < 3600 {
            activeEPG = cached.schedule
            return
        }

        isLoadingEPG = true
        defer { if epgRequest == request { isLoadingEPG = false } }

        do {
            var req = URLRequest(url: url, timeoutInterval: 15)
            req.setValue("Lgerkino/1.0", forHTTPHeaderField: "User-Agent")
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return }

            guard epgRequest == request, !Task.isCancelled else { return }
            let schedule: EPGSchedule
            if trimmed.lowercased().contains(".json") || data.first == 0x7B {
                schedule = EPGParser.parseJSONEPG(data: data)
            } else {
                schedule = try EPGParser.parseXMLTV(data: data)
            }
            epgCache[trimmed] = (schedule, Date())
            activeEPG = schedule
        } catch {
            // Optional EPG failures never interrupt IPTV playback
        }
    }

    private static func isDirectSingleStreamURL(_ url: String) -> Bool {
        let lower = url.lowercased()
        if lower.hasPrefix("rtmp://") || lower.hasPrefix("rtmps://") || lower.hasPrefix("rtsp://")
            || lower.hasPrefix("udp://") || lower.hasPrefix("rtp://") || lower.hasPrefix("mms://") {
            return true
        }
        let pathOnly = lower.components(separatedBy: "?").first ?? lower
        return pathOnly.hasSuffix(".flv") || pathOnly.hasSuffix(".ts") || pathOnly.hasSuffix(".mp4")
    }
}

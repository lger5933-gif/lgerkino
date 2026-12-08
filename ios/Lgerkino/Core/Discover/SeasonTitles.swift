import Foundation

/// Normalizes multi-season titles across VOD / CatVod / Douban / TMDB sources (e.g. "鬼灭之刃 第二季", "庆余年2", "Severance Season 2").
public enum SeasonTitles {
    public struct Found: Identifiable, Hashable, Sendable {
        public let season: Int
        public let item: VodItem
        public var id: Int { season }

        public init(season: Int, item: VodItem) {
            self.season = season
            self.item = item
        }
    }

    private static let patterns: [NSRegularExpression] = [
        #"第\s*([0-9]{1,3}|[一二两三四五六七八九十]{1,3})\s*[季部]"#,
        #"(?i)season\s*([0-9]{1,3})"#,
        #"(?i)(?<![a-z0-9])s([0-9]{1,2})$"#
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    /// Strips season suffixes and bracketed quality/language notes, returning `(coreTitle, seasonNumber)`.
    public static func parse(_ title: String) -> (core: String, season: Int?) {
        var core = title
        var season: Int?
        if let (range, number) = seasonMatch(in: title) {
            season = number
            core.removeSubrange(range)
        }
        core = core.replacingOccurrences(of: #"[\[【(（][^\]】)）]*[\]】)）]"#, with: " ", options: .regularExpression)
        core = core.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        core = core.trimmingCharacters(in: CharacterSet(charactersIn: " -_·:：,，.。|/"))
        return (core, season)
    }

    /// Search query without season suffixes so cross-source search finds all seasons of a series.
    public static func query(for title: String) -> String {
        let core = parse(title).core
        return core.isEmpty ? title.trimmingCharacters(in: .whitespacesAndNewlines) : core
    }

    /// Rewrites an existing season suffix to target `season` preserving Chinese/Arabic style.
    public static func renamed(_ title: String, season: Int) -> String? {
        guard season > 0 else { return nil }
        for pattern in patterns {
            let range = NSRange(title.startIndex..., in: title)
            guard let match = pattern.firstMatch(in: title, range: range),
                  let digits = Range(match.range(at: 1), in: title) else { continue }
            let token = title[digits]
            let isAsciiDigits = token.allSatisfy(\.isNumber) && token.allSatisfy(\.isASCII)
            guard let written = isAsciiDigits ? String(season) : chinese(season) else { return nil }
            var output = title
            output.replaceSubrange(digits, with: written)
            return output
        }
        return nil
    }

    /// Groups VOD search results belonging to the same core title by season number.
    public static func seasons(of primary: VodItem, among results: [VodItem]) -> [Found] {
        let own = parse(primary.vodName)
        let core = VodSourceAggregator.normalizeTitle(own.core)
        var bySeason: [Int: VodItem] = [own.season ?? 1: primary]
        guard !core.isEmpty else {
            return [Found(season: own.season ?? 1, item: primary)]
        }

        for result in results where result.id != primary.id {
            let parsed = parse(result.vodName)
            guard VodSourceAggregator.normalizeTitle(parsed.core) == core else { continue }
            let seasonNum = parsed.season ?? 1
            if bySeason[seasonNum] == nil {
                bySeason[seasonNum] = result
            }
        }
        return bySeason.keys.sorted().compactMap { key in
            bySeason[key].map { Found(season: key, item: $0) }
        }
    }

    /// Builds ordered search queries for cross-source discovery of a Discover title (clean title, original title, season variants).
    public static func searchCandidates(title: String, originalTitle: String? = nil, season: Int? = nil) -> [String] {
        var candidates: [String] = []
        func appendUnique(_ raw: String?) {
            guard let raw else { return }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !candidates.contains(trimmed) else { return }
            candidates.append(trimmed)
        }

        let cleanCore = query(for: title)
        if let season, season > 1 {
            if let renamedTitle = renamed(title, season: season) {
                appendUnique(renamedTitle)
            }
            if let cn = chinese(season) {
                appendUnique("\(cleanCore) 第\(cn)季")
            }
            appendUnique("\(cleanCore) 第\(season)季")
        }
        appendUnique(cleanCore)
        if title.trimmingCharacters(in: .whitespacesAndNewlines) != cleanCore {
            appendUnique(title)
        }
        if let originalTitle {
            let origCore = query(for: originalTitle)
            if origCore.caseInsensitiveCompare(cleanCore) != .orderedSame {
                appendUnique(origCore)
            }
        }
        return candidates
    }

    private static func seasonMatch(in title: String) -> (Range<String.Index>, Int)? {
        for pattern in patterns {
            let range = NSRange(title.startIndex..., in: title)
            guard let match = pattern.firstMatch(in: title, range: range),
                  let whole = Range(match.range, in: title),
                  let digits = Range(match.range(at: 1), in: title) else { continue }
            let text = String(title[digits])
            guard let number = Int(text) ?? number(chinese: text), number > 0 else { continue }
            return (whole, number)
        }
        return nil
    }

    private static let units: [Character: Int] = [
        "一": 1, "二": 2, "两": 2, "三": 3, "四": 4,
        "五": 5, "六": 6, "七": 7, "八": 8, "九": 9
    ]

    public static func number(chinese text: String) -> Int? {
        let chars = Array(text)
        if let ten = chars.firstIndex(of: "十") {
            guard chars.filter({ $0 == "十" }).count == 1 else { return nil }
            let tens = ten == 0 ? 1 : (ten == 1 ? units[chars[0]] : nil)
            guard let tens else { return nil }
            let rest = chars[(ten + 1)...]
            guard rest.count <= 1 else { return nil }
            let ones = rest.first.map { units[$0] } ?? 0
            guard let ones else { return nil }
            return tens * 10 + ones
        }
        guard chars.count == 1 else { return nil }
        return units[chars[0]]
    }

    public static func chinese(_ number: Int) -> String? {
        let digits = ["", "一", "二", "三", "四", "五", "六", "七", "八", "九"]
        switch number {
        case 1...9:
            return digits[number]
        case 10...19:
            return "十" + digits[number - 10]
        case 20...99:
            return digits[number / 10] + "十" + digits[number % 10]
        default:
            return nil
        }
    }
}

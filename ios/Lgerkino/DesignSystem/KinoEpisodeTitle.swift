import Foundation

/// Turns raw episode names coming from VOD sites / cloud drives (often full file names such as
/// `[2.0GB]S02E01.2019.HD1080P.X264.AAC.English.CHS-ENG.mp4`) into short, readable labels.
/// Display-only: the original names are still used for playback, history and matching.
public enum KinoEpisodeTitle {
    private static func regex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    private static let seasonEpisode = regex(#"S(\d{1,2})[ ._-]?E(\d{1,3})"#)
    private static let chineseEpisode = regex(#"第\s*([0-9]{1,4}|[零一二三四五六七八九十百]+)\s*[集话話期]"#)
    private static let episodeToken = regex(#"(?:^|[^A-Za-z0-9])EP?[ ._-]?(\d{1,3})(?![0-9])"#)
    private static let pureNumber = regex(#"^\d{1,4}$"#)
    private static let brackets = regex(#"\[[^\]]*\]|【[^】]*】"#)
    private static let fileExtension = regex(#"\.(mp4|mkv|mov|m4v|ts|flv|avi|webm|rmvb|wmv|iso|m2ts)$"#)
    private static let releaseTail = regex(#"[ ._-]((19|20)\d{2}|2160p|1080p|720p|480p|4k|uhd|hdr|web-?dl|webrip|bluray|blu-ray|bdrip|hdtv|x26[45]|h\.?26[45]|hevc|avc|aac|ddp?5\.1)([ ._-].*)?$"#)
    private static let separators = regex(#"[._]+"#)
    private static let spaces = regex(#"\s+"#)

    /// Readable label: `S02E01`, `第5集`, or the name without size tags / extension / release tokens.
    public static func clean(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return s }
        if let groups = firstMatch(seasonEpisode, in: s), groups.count >= 3,
           let season = Int(groups[1]), let episode = Int(groups[2]) {
            return String(format: "S%02ldE%02ld", season, episode)
        }
        if let groups = firstMatch(chineseEpisode, in: s), let whole = groups.first {
            return whole.replacingOccurrences(of: " ", with: "")
        }
        if firstMatch(pureNumber, in: s) != nil, let number = Int(s) {
            return "第\(number)集"
        }
        if let groups = firstMatch(episodeToken, in: s), groups.count >= 2, let number = Int(groups[1]) {
            return "第\(number)集"
        }
        let dotCount = s.filter { $0 == "." }.count
        let looksLikeFileName = firstMatch(fileExtension, in: s) != nil
            || s.contains("[") || s.contains("【") || dotCount >= 2
        guard looksLikeFileName else { return s }
        var t = replace(brackets, in: s, with: "")
        t = replace(fileExtension, in: t, with: "")
        t = replace(releaseTail, in: t, with: "")
        t = replace(separators, in: t, with: " ")
        t = replace(spaces, in: t, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? s : t
    }

    /// Shortest label for episode grids: `第1集` for `S02E01`, otherwise the same as `clean`.
    public static func compact(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let groups = firstMatch(seasonEpisode, in: s), groups.count >= 3, let episode = Int(groups[2]) {
            return "第\(episode)集"
        }
        return clean(raw)
    }

    private static func firstMatch(_ re: NSRegularExpression?, in s: String) -> [String]? {
        guard let re else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, options: [], range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        return (0..<m.numberOfRanges).map { index in
            let r = m.range(at: index)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
    }

    private static func replace(_ re: NSRegularExpression?, in s: String, with template: String) -> String {
        guard let re else { return s }
        let ns = s as NSString
        return re.stringByReplacingMatches(in: s, options: [], range: NSRange(location: 0, length: ns.length), withTemplate: template)
    }
}

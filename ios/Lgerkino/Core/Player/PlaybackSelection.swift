import Foundation

enum PlaybackSelection {
    static func finished(_ position: Double, _ duration: Double) -> Bool {
        duration > 0 && position >= duration * 0.95
    }

    private static let numbered = try? NSRegularExpression(
        pattern: #"(?i)(?:第\s*|(?:^|[\s._-])(?:S\d+)?EP?\s*|^\s*)(\d{1,4})(?:\s*[集话話期]|(?=$|[\s._-]))"#
    )
    private static let extras = ["预告", "花絮", "特辑", "特别篇", "彩蛋", "番外", "trailer", "preview"]

    static func number(_ name: String) -> Int? {
        let lower = name.lowercased()
        guard !extras.contains(where: { lower.contains($0) }),
              let match = numbered?.firstMatch(in: name, range: NSRange(location: 0, length: name.utf16.count)),
              let range = Range(match.range(at: 1), in: name) else { return nil }
        return Int(name[range])
    }

    static func index(number: Int, in route: PlayRoute) -> Int? {
        let hits = route.episodes.indices.filter { self.number(route.episodes[$0].name) == number }
        return hits.count == 1 ? hits.first : nil
    }

    static func index(named name: String, in route: PlayRoute) -> Int? {
        let exact = route.episodes.indices.filter { route.episodes[$0].name == name }
        if exact.count == 1 { return exact.first }
        guard let value = number(name) else { return nil }
        return index(number: value, in: route)
    }

    static func find(number: Int, routes: [PlayRoute], preferred: Int) -> (route: Int, episode: Int)? {
        if routes.indices.contains(preferred), let ep = index(number: number, in: routes[preferred]) {
            return (preferred, ep)
        }
        for i in routes.indices where i != preferred {
            if let ep = index(number: number, in: routes[i]) { return (i, ep) }
        }
        return nil
    }
}

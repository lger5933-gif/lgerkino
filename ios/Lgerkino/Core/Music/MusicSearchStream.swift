import Foundation

/// Providers finish independently. Display order always follows the configured
/// order (NetEase, enabled plug-ins, Apple), regardless of response timing.
struct MusicSearchStream: Sendable {
    typealias Provider = @Sendable () async throws -> [MusicTrack]
    struct Snapshot: Sendable {
        let tracks: [MusicTrack]
        let merged: MusicResults
        let nextOffset: Int?
        let neteaseFailed: Bool
        let remaining: Int
    }

    let query: String
    let offset: Int
    let pageSize: Int
    let existing: [MusicTrack]
    let providers: [Provider]

    func run(publish: @MainActor @Sendable (Snapshot) -> Void) async {
        guard !providers.isEmpty, !Task.isCancelled else { return }
        await withTaskGroup(of: (Int, [MusicTrack]?).self) { group in
            for (index, provider) in providers.enumerated() {
                group.addTask {
                    let tracks = try? await SearchQueryHelpers.withTimeout(seconds: 9, operation: provider)
                    return (index, tracks)
                }
            }
            var remaining = providers.count
            var batches = Array(repeating: [MusicTrack](), count: providers.count)
            let primary = existing.filter { $0.sourceKind == .netease }
            let secondary = existing.filter { $0.sourceKind != .netease }
            var nextOffset: Int?
            var failed = false
            var matcher = MusicResults.Matcher(query: query)
            var merged = MusicResults()
            for await (index, page) in group {
                guard !Task.isCancelled else { return }
                remaining -= 1
                if index == 0 {
                    failed = page == nil
                    let known = Set(primary.map(\.id))
                    let hasNew = page?.contains { !known.contains($0.id) } == true
                    nextOffset = failed ? offset : (page?.count == pageSize && hasNew ? offset + pageSize : nil)
                }
                batches[index] = page ?? []
                var ids = Set<String>()
                let tracks = (primary + batches.flatMap { $0 } + secondary).filter { ids.insert($0.id).inserted }
                if page?.isEmpty == false || !existing.isEmpty {
                    merged = matcher.merge(tracks)
                }
                guard !Task.isCancelled else { return }
                await publish(Snapshot(tracks: tracks, merged: merged, nextOffset: nextOffset,
                                       neteaseFailed: failed, remaining: remaining))
            }
        }
    }
}

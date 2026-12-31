import AVFoundation
import CryptoKit
import Foundation

// MARK: - Music Library, Cache & Downloads Store

public struct MusicStoreDocument: Codable, Sendable {
    public var playlists: [MusicPlaylist]
    public var favoriteTracks: [MusicTrack]
    public var historyTracks: [MusicTrack]
    public var downloadedTracks: [MusicTrack]
    public var localImportedTracks: [MusicTrack]
    public var plugins: [MusicPluginRecord]
    public var config: MusicCustomizationConfig
    public var lastQueue: [MusicTrack]
    public var lastTrackIndex: Int
    public var lastPlaybackPosition: TimeInterval
    public var lastWasPrivateFM: Bool
    public var dismissedBuiltinPluginIDs: Set<String>?
    public var lyricOffsets: [String: Double]?
    public var sourcePolicyVersion: Int?
    public var rememberedSources: [String: RememberedMusicSource]?

    public static let empty = MusicStoreDocument(
        playlists: [],
        favoriteTracks: [],
        historyTracks: [],
        downloadedTracks: [],
        localImportedTracks: [],
        plugins: [],
        config: .default,
        lastQueue: [],
        lastTrackIndex: 0,
        lastPlaybackPosition: 0,
        lastWasPrivateFM: false,
        dismissedBuiltinPluginIDs: [],
        lyricOffsets: [:],
        sourcePolicyVersion: 2,
        rememberedSources: [:]
    )
}

public struct MusicDiscoverFeedSnapshot: Codable, Sendable {
    public var storefront: String
    public var savedAt: Date
    public var dailyTracks: [MusicTrack]
    public var appleTopSongs: [MusicTrack]
    public var appleNewAlbums: [AppleMusicAlbumCard]
    public var neteaseChartTracks: [MusicTrack]
}

public struct CachedPlaylistTracksEnvelope: Codable, Sendable {
    public var savedAt: Date
    public var tracks: [MusicTrack]
}

@MainActor
public final class MusicStore: ObservableObject {
    @Published public private(set) var document: MusicStoreDocument

    public var playlists: [MusicPlaylist] { document.playlists }
    public var favoriteTracks: [MusicTrack] { document.favoriteTracks }
    public var historyTracks: [MusicTrack] { document.historyTracks }
    public var downloadedTracks: [MusicTrack] { document.downloadedTracks }
    public var localImportedTracks: [MusicTrack] { document.localImportedTracks }
    public var plugins: [MusicPluginRecord] { document.plugins }
    public var config: MusicCustomizationConfig { document.config }

    private let baseDirectory: URL
    private let documentURL: URL
    private let downloadsDirectory: URL
    private let localImportsDirectory: URL
    private let autoCacheDirectory: URL
    private let autoCacheSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 60
        cfg.httpMaximumConnectionsPerHost = 2
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg)
    }()
    private var activeAutoCacheTask: Task<Void, Never>?
    private var activeAutoCacheTrackID: String?
    private let feedCacheDirectory: URL
    private let fm = FileManager.default
    private let persistQueue = DispatchQueue(label: "com.lgerkino.music.store.io", qos: .utility)
    private var persistWorkItem: DispatchWorkItem?

    public var missingBuiltinPluginCount: Int {
        let existingIDs = Set(document.plugins.map(\.id))
        return BuiltinMusicSourceKind.allCases.filter { !existingIDs.contains($0.pluginID) }.count
    }

    public static let supportedAudioExtensions: Set<String> = [
        "mp3", "flac", "m4a", "aac", "wav", "alac", "aiff", "ogg", "opus", "ape", "wv", "dsf", "dff"
    ]

    nonisolated private static func directories(_ baseDirectory: URL?) -> (root: URL, caches: URL) {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory

        let root = baseDirectory ?? appSupport.appendingPathComponent("LgerkinoMusic", isDirectory: true)
        return (root, caches)
    }

    nonisolated static func readDocument(baseDirectory: URL? = nil) -> MusicStoreDocument {
        let documentURL = directories(baseDirectory).root.appendingPathComponent("music_store_v1.json")
        if let data = try? Data(contentsOf: documentURL),
           var decoded = try? JSONDecoder().decode(MusicStoreDocument.self, from: data) {
            decoded.playlists = decoded.playlists.map { $0.upgradingArtworkToHD() }
            decoded.favoriteTracks = decoded.favoriteTracks.map { $0.upgradingArtworkToHD() }
            decoded.historyTracks = decoded.historyTracks.map { $0.upgradingArtworkToHD() }
            decoded.downloadedTracks = decoded.downloadedTracks.map { $0.upgradingArtworkToHD() }
            decoded.lastQueue = decoded.lastQueue.map { $0.upgradingArtworkToHD() }
            if !decoded.config.drawerTools.contains(where: { $0.kind == .dynamicCover }) {
                decoded.config.drawerTools.insert(MusicDrawerToolConfig(kind: .dynamicCover, isVisible: true), at: 0)
            }
            return decoded
        } else {
            return .empty
        }
    }

    public convenience init(baseDirectory: URL? = nil) {
        self.init(baseDirectory: baseDirectory, document: Self.readDocument(baseDirectory: baseDirectory))
    }

    init(baseDirectory: URL? = nil, document: MusicStoreDocument) {
        let (root, caches) = Self.directories(baseDirectory)
        self.baseDirectory = root
        self.documentURL = root.appendingPathComponent("music_store_v1.json")
        self.downloadsDirectory = root.appendingPathComponent("MusicDownloads", isDirectory: true)
        self.localImportsDirectory = root.appendingPathComponent("LocalImports", isDirectory: true)
        self.autoCacheDirectory = (baseDirectory ?? caches).appendingPathComponent("MusicAutoCache", isDirectory: true)
        self.feedCacheDirectory = (baseDirectory ?? caches).appendingPathComponent("MusicFeedCache", isDirectory: true)

        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        try? fm.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: localImportsDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: autoCacheDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: feedCacheDirectory, withIntermediateDirectories: true)

        self.document = document
        seedMissingBuiltinPluginsIfNeeded()
    }

    private func seedMissingBuiltinPluginsIfNeeded() {
        let dismissed = document.dismissedBuiltinPluginIDs ?? []
        let existingIDs = Set(document.plugins.map(\.id))
        var changed = false
        var toInsert: [MusicPluginRecord] = []
        for kind in BuiltinMusicSourceKind.allCases {
            if !existingIDs.contains(kind.pluginID) && !dismissed.contains(kind.pluginID) {
                toInsert.append(kind.makeDefaultRecord())
            }
        }
        if !toInsert.isEmpty {
            document.plugins.insert(contentsOf: toInsert, at: 0)
            changed = true
        }
        // Silently refresh legacy default names of built-in plugins (never overwriting user-renamed entries).
        let legacyDefaults: [BuiltinMusicSourceKind: Set<String>] = [
            .gdJoox: ["全网无损曲库（JOOX / 酷我 / 酷狗）", "JOOX 无损曲库（内置）", "JOOX 无损曲库（智能防限流）"],
            .miguDirect: ["咪咕直连（周杰伦 / 华语原版）", "酷我直连（免限流完整版）"],
            .gdNetease: ["网易云 VIP 解锁（无损/320k）"],
            .bilibiliAudio: ["哔哩哔哩原声（WBI 直连兜底）", "哔哩哔哩原声（内置兜底）", "哔哩哔哩原声（全网直连兜底）"]
        ]
        for idx in document.plugins.indices {
            if let kind = document.plugins[idx].builtinKind,
               let oldNames = legacyDefaults[kind],
               oldNames.contains(document.plugins[idx].name) {
                document.plugins[idx].name = kind.defaultName
                changed = true
            }
        }
        // One-time migration to Lossless-First + 2-Fallback policy: disable noisy/useless sources by default.
        if (document.sourcePolicyVersion ?? 0) < 2 {
            for idx in document.plugins.indices {
                if MusicSourceFilter.isUselessPlugin(document.plugins[idx]) && document.plugins[idx].isEnabled {
                    document.plugins[idx].isEnabled = false
                }
            }
            document.plugins.sort { lhs, rhs in
                let lt = MusicSourceFilter.tier(for: lhs)
                let rt = MusicSourceFilter.tier(for: rhs)
                if lt != rt { return lt < rt }
                let lp = lhs.builtinKind?.priorityRank ?? 50
                let rp = rhs.builtinKind?.priorityRank ?? 50
                if lp != rp { return lp < rp }
                return lhs.addedAt < rhs.addedAt
            }
            document.sourcePolicyVersion = 2
            changed = true
        }
        if changed {
            persist()
        }
    }

    private func persist() {
        let snapshot = document
        let targetURL = documentURL
        persistWorkItem?.cancel()
        let item = DispatchWorkItem {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: targetURL, options: .atomic)
        }
        persistWorkItem = item
        persistQueue.asyncAfter(deadline: .now() + 0.18, execute: item)
    }

    // MARK: - Config

    public func updateConfig(_ mutate: (inout MusicCustomizationConfig) -> Void) {
        mutate(&document.config)
        persist()
    }

    public func toggleFullScreenDynamicCover() {
        updateConfig { cfg in
            cfg.fullScreenDynamicCover = !cfg.isFullScreenDynamicCoverEnabled
        }
    }

    // MARK: - Per-Track Lyric Sync Offset

    public func lyricOffset(for trackID: String) -> TimeInterval {
        document.lyricOffsets?[trackID] ?? 0
    }

    public func setLyricOffset(_ offset: TimeInterval, for trackID: String) {
        var map = document.lyricOffsets ?? [:]
        if abs(offset) < 0.01 {
            map.removeValue(forKey: trackID)
        } else {
            map[trackID] = max(-10.0, min(10.0, offset))
        }
        document.lyricOffsets = map
        persist()
    }

    // MARK: - Remembered Source Selection (Instant Replay Without Re-Matching)

    private static func rememberedKeys(for track: MusicTrack) -> [String] {
        var keys: [String] = []
        let norm = track.normalizedSearchKey
        if !norm.isEmpty {
            keys.append("k:\(norm)")
        }
        if !track.id.isEmpty {
            keys.append("id:\(track.id)")
        }
        return keys
    }

    public func rememberedSource(for track: MusicTrack) -> RememberedMusicSource? {
        guard let map = document.rememberedSources, !map.isEmpty else { return nil }
        for key in Self.rememberedKeys(for: track) {
            if let entry = map[key] {
                let maxFailures = entry.isManualSelection ? 3 : 2
                if entry.failureCount < maxFailures {
                    return entry
                }
            }
        }
        return nil
    }

    public func saveRememberedSource(
        for track: MusicTrack,
        matchedTrack: MusicTrack,
        qualityLabel: String,
        sourceLabel: String,
        isManual: Bool
    ) {
        let keys = Self.rememberedKeys(for: track)
        guard let primaryKey = keys.first else { return }

        var map = document.rememberedSources ?? [:]
        if !isManual, let existing = map[primaryKey], existing.isManualSelection, existing.failureCount == 0 {
            // Preserve the user's explicit manual source selection unless they manually switch again.
            return
        }

        let record = RememberedMusicSource(
            trackKey: primaryKey,
            matchedTrack: matchedTrack.upgradingArtworkToHD(),
            qualityLabel: qualityLabel,
            sourceLabel: sourceLabel,
            isManualSelection: isManual,
            savedAt: Date(),
            failureCount: 0
        )
        for key in keys {
            map[key] = record
        }

        // Keep map bounded to the 600 most recently used entries.
        if map.count > 650 {
            let sortedKeys = map.sorted { $0.value.savedAt > $1.value.savedAt }.prefix(600).map(\.key)
            let keep = Set(sortedKeys)
            map = map.filter { keep.contains($0.key) }
        }
        document.rememberedSources = map
        persist()
    }

    public func recordRememberedSourceFailure(for track: MusicTrack) {
        guard var map = document.rememberedSources else { return }
        var changed = false
        for key in Self.rememberedKeys(for: track) {
            guard var entry = map[key] else { continue }
            entry.failureCount += 1
            let maxFailures = entry.isManualSelection ? 3 : 2
            if entry.failureCount >= maxFailures {
                map.removeValue(forKey: key)
            } else {
                map[key] = entry
            }
            changed = true
        }
        if changed {
            document.rememberedSources = map
            persist()
        }
    }

    public func clearRememberedSource(for track: MusicTrack) {
        guard var map = document.rememberedSources else { return }
        var changed = false
        for key in Self.rememberedKeys(for: track) {
            if map.removeValue(forKey: key) != nil {
                changed = true
            }
        }
        if changed {
            document.rememberedSources = map
            persist()
        }
    }

    // MARK: - Fast Disk Snapshot Caches (Music Discover & Playlists)

    nonisolated static var defaultFeedDirectory: URL {
        directories(nil).caches.appendingPathComponent("MusicFeedCache", isDirectory: true)
    }

    public func loadDiscoverSnapshot() -> MusicDiscoverFeedSnapshot? {
        Self.loadDiscoverSnapshot(in: feedCacheDirectory)
    }

    nonisolated static func loadDiscoverSnapshot(in feedCacheDirectory: URL) -> MusicDiscoverFeedSnapshot? {
        let url = feedCacheDirectory.appendingPathComponent("discover_snapshot_v1.json")
        guard let data = try? Data(contentsOf: url),
              var snap = try? JSONDecoder().decode(MusicDiscoverFeedSnapshot.self, from: data) else { return nil }
        snap.dailyTracks = snap.dailyTracks.map { $0.upgradingArtworkToHD() }
        snap.appleTopSongs = snap.appleTopSongs.map { $0.upgradingArtworkToHD() }
        snap.appleNewAlbums = snap.appleNewAlbums.map { $0.upgradingArtworkToHD() }
        snap.neteaseChartTracks = snap.neteaseChartTracks.map { $0.upgradingArtworkToHD() }
        return snap
    }

    public func saveDiscoverSnapshot(_ snapshot: MusicDiscoverFeedSnapshot) {
        let url = feedCacheDirectory.appendingPathComponent("discover_snapshot_v1.json")
        persistQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    public func loadCachedNeteasePlaylists() -> [MusicPlaylist]? {
        Self.loadCachedNeteasePlaylists(in: feedCacheDirectory)
    }

    nonisolated static func loadCachedNeteasePlaylists(in feedCacheDirectory: URL) -> [MusicPlaylist]? {
        let url = feedCacheDirectory.appendingPathComponent("netease_playlists_v1.json")
        guard let data = try? Data(contentsOf: url),
              let lists = try? JSONDecoder().decode([MusicPlaylist].self, from: data) else { return nil }
        return lists.map { $0.upgradingArtworkToHD() }
    }

    public func saveCachedNeteasePlaylists(_ playlists: [MusicPlaylist]) {
        let url = feedCacheDirectory.appendingPathComponent("netease_playlists_v1.json")
        persistQueue.async {
            if let data = try? JSONEncoder().encode(playlists) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    public func loadCachedPlaylistTracks(playlistID: String) async -> CachedPlaylistTracksEnvelope? {
        let directory = feedCacheDirectory
        return await withCheckedContinuation { continuation in
            persistQueue.async {
                continuation.resume(returning: Self.readPlaylistTracks(playlistID: playlistID, directory: directory))
            }
        }
    }

    nonisolated static func readPlaylistTracks(playlistID: String, directory: URL) -> CachedPlaylistTracksEnvelope? {
        let url = directory.appendingPathComponent("pl_\(Self.stableHash(playlistID)).json")
        guard let data = try? Data(contentsOf: url),
              var env = try? JSONDecoder().decode(CachedPlaylistTracksEnvelope.self, from: data) else { return nil }
        env.tracks = env.tracks.map { $0.upgradingArtworkToHD() }
        return env
    }

    public func saveCachedPlaylistTracks(playlistID: String, tracks: [MusicTrack]) {
        guard !tracks.isEmpty else { return }
        let url = feedCacheDirectory.appendingPathComponent("pl_\(Self.stableHash(playlistID)).json")
        let env = CachedPlaylistTracksEnvelope(savedAt: Date(), tracks: tracks)
        persistQueue.async {
            if let data = try? JSONEncoder().encode(env) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    // MARK: - Playback Session Snapshot

    public func savePlaybackSnapshot(queue: [MusicTrack], index: Int, position: TimeInterval, isFM: Bool) {
        var snapshot = document
        snapshot.lastQueue = queue.count <= 200 ? queue : Array(queue.prefix(200))
        snapshot.lastTrackIndex = max(0, min(index, max(0, snapshot.lastQueue.count - 1)))
        snapshot.lastPlaybackPosition = max(0, position)
        snapshot.lastWasPrivateFM = isFM
        document = snapshot
        persist()
    }

    // MARK: - Favorites & History

    public func isFavorite(_ track: MusicTrack) -> Bool {
        document.favoriteTracks.contains { $0.id == track.id }
    }

    public func toggleFavorite(_ track: MusicTrack) -> Bool {
        if let idx = document.favoriteTracks.firstIndex(where: { $0.id == track.id }) {
            document.favoriteTracks.remove(at: idx)
            persist()
            return false
        } else {
            document.favoriteTracks.insert(track, at: 0)
            persist()
            return true
        }
    }

    public func recordHistory(_ track: MusicTrack) {
        guard document.historyTracks.first != track else { return }
        var history = document.historyTracks
        history.removeAll { $0.id == track.id }
        history.insert(track, at: 0)
        if history.count > 200 { history.removeLast(history.count - 200) }
        document.historyTracks = history
        persist()
    }

    public func clearHistory() {
        document.historyTracks.removeAll()
        persist()
    }

    /// Backfills upgraded >= 600x600 HD cover artwork into persisted favorites/history/queue records.
    public func updateTrackArtwork(trackID: String, artworkURL: String) {
        guard let hdURL = MusicArtworkURLNormalizer.upgradeToHD(artworkURL), !hdURL.isEmpty else { return }
        var changed = false
        for idx in document.favoriteTracks.indices where document.favoriteTracks[idx].id == trackID {
            if MusicArtworkURLNormalizer.shouldUpgrade(existing: document.favoriteTracks[idx].artworkURL, with: hdURL) {
                document.favoriteTracks[idx].artworkURL = hdURL
                changed = true
            }
        }
        for idx in document.historyTracks.indices where document.historyTracks[idx].id == trackID {
            if MusicArtworkURLNormalizer.shouldUpgrade(existing: document.historyTracks[idx].artworkURL, with: hdURL) {
                document.historyTracks[idx].artworkURL = hdURL
                changed = true
            }
        }
        for idx in document.lastQueue.indices where document.lastQueue[idx].id == trackID {
            if MusicArtworkURLNormalizer.shouldUpgrade(existing: document.lastQueue[idx].artworkURL, with: hdURL) {
                document.lastQueue[idx].artworkURL = hdURL
                changed = true
            }
        }
        if changed {
            persist()
        }
    }

    // MARK: - Playlists

    public func upsertPlaylist(_ playlist: MusicPlaylist) {
        if let idx = document.playlists.firstIndex(where: { $0.id == playlist.id }) {
            document.playlists[idx] = playlist
        } else {
            document.playlists.insert(playlist, at: 0)
        }
        persist()
    }

    public func createLocalPlaylist(title: String) -> MusicPlaylist {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let pl = MusicPlaylist(
            title: clean.isEmpty ? "新建歌单" : clean,
            subtitle: "0 首 · 本地歌单",
            sourceKind: .localFile,
            trackCount: 0,
            tracks: []
        )
        upsertPlaylist(pl)
        return pl
    }

    public func addTrack(_ track: MusicTrack, toPlaylistID id: String) {
        guard let idx = document.playlists.firstIndex(where: { $0.id == id }) else { return }
        var pl = document.playlists[idx]
        if !pl.tracks.contains(where: { $0.id == track.id }) {
            pl.tracks.insert(track, at: 0)
            pl.trackCount = pl.tracks.count
            pl.subtitle = "\(pl.tracks.count) 首"
            if pl.coverURL == nil { pl.coverURL = track.artworkURL }
            pl.updatedAt = Date()
            document.playlists[idx] = pl
            persist()
        }
    }

    public func deletePlaylist(id: String) {
        document.playlists.removeAll { $0.id == id }
        persist()
    }

    // MARK: - Plugins

    public func upsertPlugin(_ plugin: MusicPluginRecord) {
        if let idx = document.plugins.firstIndex(where: { $0.id == plugin.id || ($0.sourceURL != nil && $0.sourceURL == plugin.sourceURL) }) {
            document.plugins[idx] = plugin
        } else {
            document.plugins.append(plugin)
        }
        persist()
    }

    public func setPluginEnabled(id: String, isEnabled: Bool) {
        guard let idx = document.plugins.firstIndex(where: { $0.id == id }) else { return }
        guard document.plugins[idx].isEnabled != isEnabled else { return }
        document.plugins[idx].isEnabled = isEnabled
        persist()
    }

    public func togglePlugin(id: String) {
        guard let idx = document.plugins.firstIndex(where: { $0.id == id }) else { return }
        document.plugins[idx].isEnabled.toggle()
        persist()
    }

    public func renamePlugin(id: String, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let idx = document.plugins.firstIndex(where: { $0.id == id }) else { return }
        document.plugins[idx].name = trimmed
        persist()
    }

    public func deletePlugin(id: String) {
        if let removed = document.plugins.first(where: { $0.id == id }), removed.isBuiltin {
            var dismissed = document.dismissedBuiltinPluginIDs ?? []
            dismissed.insert(removed.id)
            document.dismissedBuiltinPluginIDs = dismissed
        }
        document.plugins.removeAll { $0.id == id }
        persist()
    }

    public func restoreBuiltinPlugins() {
        document.dismissedBuiltinPluginIDs = []
        let existingIDs = Set(document.plugins.map(\.id))
        var toInsert: [MusicPluginRecord] = []
        for kind in BuiltinMusicSourceKind.allCases {
            if !existingIDs.contains(kind.pluginID) {
                toInsert.append(kind.makeDefaultRecord())
            }
        }
        if !toInsert.isEmpty {
            document.plugins.insert(contentsOf: toInsert, at: 0)
            persist()
        }
    }

    // MARK: - Local File Import (via Files App)

    public func importLocalAudioFiles(urls: [URL]) async -> [MusicTrack] {
        var imported: [MusicTrack] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            let ext = url.pathExtension.lowercased()
            guard Self.supportedAudioExtensions.contains(ext) else { continue }

            let fileID = Self.stableHash(url.lastPathComponent + "_\(Date().timeIntervalSince1970)")
            let destFilename = "\(fileID).\(ext)"
            let destURL = localImportsDirectory.appendingPathComponent(destFilename)
            do {
                if fm.fileExists(atPath: destURL.path) {
                    try fm.removeItem(at: destURL)
                }
                try fm.copyItem(at: url, to: destURL)
            } catch {
                continue
            }

            let meta = await Self.extractAudioMetadata(from: destURL, fallbackName: url.deletingPathExtension().lastPathComponent)
            let track = MusicTrack(
                id: "local:\(fileID)",
                sourceKind: .localFile,
                sourceID: fileID,
                title: meta.title,
                artists: meta.artist.isEmpty ? [] : [meta.artist],
                album: meta.album,
                duration: meta.duration,
                localRelativePath: "LocalImports/\(destFilename)",
                qualityTag: ext.uppercased()
            )
            imported.append(track)
        }
        if !imported.isEmpty {
            document.localImportedTracks.insert(contentsOf: imported, at: 0)
            persist()
        }
        return imported
    }

    public func deleteLocalImportedTrack(id: String) {
        if let track = document.localImportedTracks.first(where: { $0.id == id }),
           let rel = track.localRelativePath {
            try? fm.removeItem(at: baseDirectory.appendingPathComponent(rel))
        }
        document.localImportedTracks.removeAll { $0.id == id }
        persist()
    }

    // MARK: - Offline Downloads & Auto Cache

    public func isDownloaded(_ track: MusicTrack) -> Bool {
        guard let path = document.downloadedTracks.first(where: { $0.id == track.id })?.localRelativePath else { return false }
        return fm.fileExists(atPath: baseDirectory.appendingPathComponent(path).path)
    }

    public func localPlayableURL(for track: MusicTrack) -> URL? {
        savedAudioURL(for: track) ?? existingValidAutoCacheURL(for: track)
    }

    func savedAudioURL(for track: MusicTrack) -> URL? {
        if let rel = track.localRelativePath {
            let candidate = baseDirectory.appendingPathComponent(rel)
            if fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        if let existing = document.downloadedTracks.first(where: { $0.id == track.id }),
           let rel = existing.localRelativePath {
            let candidate = baseDirectory.appendingPathComponent(rel)
            if fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    private static let autoCacheExtensions = ["flac", "mp3", "m4a", "mp4", "aac", "audio"]

    private func cacheStem(_ track: MusicTrack, quality: MusicAudioQuality) -> String {
        Self.stableHash(track.id) + "-" + quality.rawValue
    }

    private func allStems(_ track: MusicTrack) -> [String] {
        let base = Self.stableHash(track.id)
        let preferred = document.config.preferredQuality
        let others = MusicAudioQuality.allCases.reversed().filter { $0 != preferred }
        return ([preferred] + others).map { base + "-" + $0.rawValue } + [base]
    }

    public func removeAutoCache(for track: MusicTrack, matching failedURL: URL? = nil) {
        for stem in allStems(track) {
            for ext in Self.autoCacheExtensions {
                let candidate = autoCacheDirectory.appendingPathComponent("\(stem).\(ext)")
                if let failedURL, failedURL.standardizedFileURL != candidate.standardizedFileURL { continue }
                if fm.fileExists(atPath: candidate.path) { try? fm.removeItem(at: candidate) }
            }
        }
    }

    // Only reuse a matching request for immediate playback. Retain older
    // caches (including unversioned files) for offline fallback.
    func cachedAudioURL(for track: MusicTrack, quality: MusicAudioQuality) -> URL? {
        validFile(stem: cacheStem(track, quality: quality))
    }

    private func existingValidAutoCacheURL(for track: MusicTrack) -> URL? {
        for stem in allStems(track) {
            if let url = validFile(stem: stem) { return url }
        }
        return nil
    }

    private func validFile(stem: String) -> URL? {
        for ext in Self.autoCacheExtensions {
            let candidate = autoCacheDirectory.appendingPathComponent("\(stem).\(ext)")
            guard fm.fileExists(atPath: candidate.path) else { continue }
            let size = (try? candidate.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if size >= 250_000 {
                return candidate
            }
            // Automatically evict truncated or HTML-error poisoned cache entries.
            try? fm.removeItem(at: candidate)
        }
        return nil
    }

    nonisolated private static func inferredAudioExtension(url: URL, contentType: String?) -> String {
        let ext = url.pathExtension.lowercased()
        if ["flac", "mp3", "m4a", "mp4", "aac"].contains(ext) {
            return ext
        }
        let ct = (contentType ?? "").lowercased()
        if ct.contains("flac") { return "flac" }
        if ct.contains("mpeg") || ct.contains("mp3") { return "mp3" }
        if ct.contains("video/mp4") { return "mp4" }
        if ct.contains("audio/mp4") || ct.contains("aac") || ct.contains("m4a") { return "m4a" }
        return "mp3"
    }

    public func saveDownloadedTrack(_ track: MusicTrack, from remoteURL: URL, headers: [String: String]) async throws -> MusicTrack {
        var req = URLRequest(url: remoteURL, timeoutInterval: 60)
        headers.forEach { req.setValue($0.value, forHTTPHeaderField: $0.key) }
        let (tempURL, response) = try await URLSession.shared.download(for: req)
        defer { try? fm.removeItem(at: tempURL) }
        try Task.checkCancellation()
        let bytes = try tempURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        try OfflineValidation.check(response, bytes: Int64(bytes))
        let ext = Self.inferredAudioExtension(url: response.url ?? remoteURL, contentType: response.mimeType)
        let stage = downloadsDirectory.appendingPathComponent("\(UUID()).\(ext)")
        try fm.moveItem(at: tempURL, to: stage)
        return try await commitDownload(track, stage: stage)
    }

    func promoteAutoCache(_ track: MusicTrack) async throws -> MusicTrack? {
        guard !track.isTrialOnly, let source = existingValidAutoCacheURL(for: track) else { return nil }
        let stage = downloadsDirectory.appendingPathComponent("\(UUID()).\(source.pathExtension)")
        try await Task.detached(priority: .utility) {
            try FileManager.default.copyItem(at: source, to: stage)
        }.value
        return try await commitDownload(track, stage: stage)
    }

    private func commitDownload(_ track: MusicTrack, stage: URL) async throws -> MusicTrack {
        defer { try? fm.removeItem(at: stage) }
        let filename = "\(Self.stableHash(track.id)).\(stage.pathExtension)"
        let dest = downloadsDirectory.appendingPathComponent(filename)
        let asset = AVURLAsset(url: stage)
        let duration = try await asset.load(.duration).seconds
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard !audioTracks.isEmpty, duration.isFinite, duration > 0,
              track.duration <= 60 || duration >= track.duration * 0.85 else {
            throw URLError(.cannotDecodeContentData)
        }
        try Task.checkCancellation()
        if fm.fileExists(atPath: dest.path) {
            _ = try fm.replaceItemAt(dest, withItemAt: stage)
        } else {
            try fm.moveItem(at: stage, to: dest)
        }

        var saved = track
        saved.localRelativePath = "MusicDownloads/\(filename)"
        document.downloadedTracks.removeAll { $0.id == saved.id }
        document.downloadedTracks.insert(saved, at: 0)
        persist()
        return saved
    }

    public func deleteDownload(trackID: String) {
        if let track = document.downloadedTracks.first(where: { $0.id == trackID }),
           let rel = track.localRelativePath {
            try? fm.removeItem(at: baseDirectory.appendingPathComponent(rel))
        }
        document.downloadedTracks.removeAll { $0.id == trackID }
        persist()
    }

    public func cancelBackgroundAutoCache() {
        activeAutoCacheTask?.cancel()
        activeAutoCacheTask = nil
        activeAutoCacheTrackID = nil
    }

    public func cacheStreamInBackground(track: MusicTrack, url: URL, headers: [String: String]) {
        let limitMB = document.config.autoCacheLimitMB
        guard limitMB > 0, !url.isFileURL else { return }
        let quality = document.config.preferredQuality
        guard cachedAudioURL(for: track, quality: quality) == nil else { return }
        if activeAutoCacheTrackID == track.id, activeAutoCacheTask != nil {
            return
        }
        activeAutoCacheTask?.cancel()
        activeAutoCacheTrackID = track.id

        let cacheDir = autoCacheDirectory
        let stem = cacheStem(track, quality: quality)
        let session = autoCacheSession
        let targetTrackID = track.id

        activeAutoCacheTask = Task.detached(priority: .utility) { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    if self?.activeAutoCacheTrackID == targetTrackID {
                        self?.activeAutoCacheTask = nil
                        self?.activeAutoCacheTrackID = nil
                    }
                }
            }
            if Task.isCancelled { return }
            var req = URLRequest(url: url, timeoutInterval: 35)
            headers.forEach { req.setValue($0.value, forHTTPHeaderField: $0.key) }
            guard let (tmp, resp) = try? await session.download(for: req) else { return }
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: tmp)
                return
            }
            let localFM = FileManager.default
            defer {
                if localFM.fileExists(atPath: tmp.path) {
                    try? localFM.removeItem(at: tmp)
                }
            }
            if let http = resp as? HTTPURLResponse {
                guard (200...299).contains(http.statusCode) else { return }
                let ct = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
                if ct.hasPrefix("text/") || ct.contains("html") || ct.contains("json") || ct.contains("xml") {
                    return
                }
            }
            let fileSize = (try? tmp.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard fileSize >= 250_000, (try? OfflineValidation.check(resp, bytes: Int64(fileSize))) != nil,
                  !Task.isCancelled else { return }

            let ext = Self.inferredAudioExtension(
                url: url,
                contentType: (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")
            )
            let dest = cacheDir.appendingPathComponent("\(stem).\(ext)")
            try? localFM.removeItem(at: dest)
            try? localFM.moveItem(at: tmp, to: dest)
            Self.pruneAutoCacheDirectory(cacheDir, maxBytes: Int64(limitMB) * 1024 * 1024)
        }
    }

    public func formattedAutoCacheSize() -> String {
        let bytes = Self.directorySize(at: autoCacheDirectory)
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    public func clearAutoCache() {
        cancelBackgroundAutoCache()
        if let files = try? fm.contentsOfDirectory(at: autoCacheDirectory, includingPropertiesForKeys: nil) {
            for f in files { try? fm.removeItem(at: f) }
        }
    }

    private static func directorySize(at dir: URL) -> Int64 {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        return urls.reduce(Int64(0)) { sum, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return sum + Int64(size)
        }
    }

    nonisolated private static func pruneAutoCacheDirectory(_ dir: URL, maxBytes: Int64) {
        guard maxBytes > 0,
              let urls = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
              ) else { return }

        var entries: [(URL, Int64, Date)] = urls.map { url in
            let rv = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return (url, Int64(rv?.fileSize ?? 0), rv?.contentModificationDate ?? .distantPast)
        }
        var total = entries.reduce(Int64(0)) { $0 + $1.1 }
        guard total > maxBytes else { return }
        entries.sort { $0.2 < $1.2 } // oldest first (FIFO/LRU)
        for entry in entries {
            guard total > maxBytes else { break }
            if (try? FileManager.default.removeItem(at: entry.0)) != nil {
                total -= entry.1
            }
        }
    }

    nonisolated private static func stableHash(_ raw: String) -> String {
        SHA256.hash(data: Data(raw.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    private static func extractAudioMetadata(from url: URL, fallbackName: String) async -> (title: String, artist: String, album: String, duration: TimeInterval) {
        let asset = AVURLAsset(url: url)
        var title = fallbackName
        var artist = ""
        var album = ""
        let dur = (try? await asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 0
        let safeDur = dur.isFinite && dur > 0 ? dur : 0
        if let items = try? await asset.load(.commonMetadata) {
            for item in items {
                guard let key = item.commonKey else { continue }
                let str = (try? await item.load(.stringValue))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !str.isEmpty else { continue }
                switch key {
                case .commonKeyTitle: title = str
                case .commonKeyArtist: artist = str
                case .commonKeyAlbumName: album = str
                default: break
                }
            }
        }
        return (title, artist, album, safeDur)
    }
}

import Foundation

// MARK: - Durable Millisecond-Precision Playback Checkpoint Store

/// Persistent snapshot of active music playback state that survives background suspension,
/// process termination, and cold AirPods/Lock-Screen wakeups without losing context.
public struct PlaybackCheckpoint: Codable, Equatable, Sendable {
    public var queue: [MusicTrack]
    public var currentTrackID: String?
    public var currentIndex: Int
    public var positionMilliseconds: Int64
    public var durationSeconds: TimeInterval
    public var playbackMode: MusicPlaybackMode
    public var isPrivateFM: Bool
    public var lyricOffset: TimeInterval
    public var savedAt: Date

    public var positionSeconds: TimeInterval {
        max(0, TimeInterval(positionMilliseconds) / 1000.0)
    }

    public init(
        queue: [MusicTrack],
        currentTrackID: String?,
        currentIndex: Int,
        positionSeconds: TimeInterval,
        durationSeconds: TimeInterval,
        playbackMode: MusicPlaybackMode,
        isPrivateFM: Bool,
        lyricOffset: TimeInterval,
        savedAt: Date = Date()
    ) {
        // Keep the playing item in the saved window even for long playlists.
        let index = min(max(0, currentIndex), max(0, queue.count - 1))
        let start = min(max(0, index - 100), max(0, queue.count - 200))
        self.queue = Array(queue.dropFirst(start).prefix(200))
        self.currentTrackID = currentTrackID
        self.currentIndex = index - start
        self.positionMilliseconds = max(0, Int64((positionSeconds * 1000.0).rounded()))
        self.durationSeconds = max(0, durationSeconds)
        self.playbackMode = playbackMode
        self.isPrivateFM = isPrivateFM
        self.lyricOffset = lyricOffset
        self.savedAt = savedAt
    }

    /// Resolves the exact queue index matching `currentTrackID` first, falling back to `currentIndex`.
    public func resolvedTrackIndex() -> Int {
        guard !queue.isEmpty else { return 0 }
        if queue.indices.contains(currentIndex), queue[currentIndex].id == currentTrackID { return currentIndex }
        if let id = currentTrackID, let hit = queue.firstIndex(where: { $0.id == id }) {
            return hit
        }
        return max(0, min(currentIndex, queue.count - 1))
    }
}

/// Lightweight atomic file store for 5-second periodic and synchronous lifecycle playback checkpoints.
/// Never relies on debounced timers for critical transitions (`willResignActive`, `didEnterBackground`,
/// `willTerminate`, pause, seek, track change).
public final class PlaybackCheckpointStore: @unchecked Sendable {
    private let fileURL: URL
    // Keep reads, queued writes and lifecycle barriers in order, even across clear().
    private let io = DispatchQueue(label: "com.lgerkino.music.checkpoints", qos: .utility)
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private var lastSavedAt: Date = .distantPast
    private var lastSavedTrackID: String?
    private var lastSavedPositionMs: Int64 = -1

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let baseDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            let dir = baseDir.appendingPathComponent("Lgerkino", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.fileURL = dir.appendingPathComponent("playback_checkpoint_v1.json")
        }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    public func load() -> PlaybackCheckpoint? {
        io.sync {
            guard let data = try? Data(contentsOf: fileURL),
                  var decoded = try? decoder.decode(PlaybackCheckpoint.self, from: data) else {
                return nil
            }
            decoded.queue = decoded.queue.map { $0.upgradingArtworkToHD() }
            return decoded
        }
    }

    public func saveSync(_ checkpoint: PlaybackCheckpoint) {
        io.sync { writeUnlocked(checkpoint) }
    }

    func enqueue(_ checkpoint: PlaybackCheckpoint, minimumInterval: TimeInterval? = nil) {
        io.async { [self] in
            if let minimumInterval, !isDue(checkpoint, interval: minimumInterval) { return }
            writeUnlocked(checkpoint)
        }
    }

    private func isDue(_ checkpoint: PlaybackCheckpoint, interval: TimeInterval) -> Bool {
        checkpoint.currentTrackID != lastSavedTrackID ||
            (Date().timeIntervalSince(lastSavedAt) >= interval &&
             abs(checkpoint.positionMilliseconds - lastSavedPositionMs) >= 500)
    }

    @discardableResult
    public func saveIfDue(_ checkpoint: PlaybackCheckpoint, interval: TimeInterval = 5.0) -> Bool {
        io.sync {
            guard isDue(checkpoint, interval: interval) else { return false }
            writeUnlocked(checkpoint)
            return true
        }
    }

    public func clear() {
        io.sync {
            try? FileManager.default.removeItem(at: fileURL)
            lastSavedAt = .distantPast
            lastSavedTrackID = nil
            lastSavedPositionMs = -1
        }
    }

    private func writeUnlocked(_ checkpoint: PlaybackCheckpoint) {
        let dir = fileURL.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        guard let data = try? encoder.encode(checkpoint) else { return }
        do {
            try data.write(to: fileURL, options: [.atomic])
            lastSavedAt = Date()
            lastSavedTrackID = checkpoint.currentTrackID
            lastSavedPositionMs = checkpoint.positionMilliseconds
        } catch {
            // Keep prior atomic file intact if disk write fails.
        }
    }
}

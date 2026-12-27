import AVFoundation
import AVKit
import Combine
import Foundation
import MediaPlayer
import QuartzCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(KSPlayer)
import KSPlayer
#endif

// MARK: - Thermal, Speed & Memory-Safe Playback Buffer Policy

/// Pure policy resolving VideoToolbox hardware decode & dynamic buffer caps from live/VOD mode, playback speed, and thermal pressure.
public struct PlaybackThermalPolicy: Equatable, Sendable {
    /// AVPlayer/KSAVPlayer semantics kept for compatibility (and the live engines).
    public let preferredForwardBufferDuration: TimeInterval
    /// KSMEPlayer (FFmpeg) read-ahead: how far ahead packets are downloaded & queued.
    public let maxBufferDuration: TimeInterval
    /// KSMEPlayer (FFmpeg) refill threshold after an underrun. In KSPlayer `preferredForwardBufferDuration`
    /// means "how much must be queued before playback resumes", so it must stay small (it was being set to 15s).
    public let rebufferResumeDuration: TimeInterval
    /// AVPlayer/KSAVPlayer read-ahead target (`AVPlayerItem.preferredForwardBufferDuration`).
    public let avForwardBufferDuration: TimeInterval
    public let videoFrameQueueCapacity: UInt8
    public let preferHardwareDecode: Bool
    public let allowProMotion120Hz: Bool
    public let statusLabel: String

    public static func resolve(
        isLive: Bool,
        playbackRate: Float = 1.0,
        thermalState: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState,
        isLowPowerMode: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled
    ) -> PlaybackThermalPolicy {
        let underPressure = isLowPowerMode || thermalState == .serious || thermalState == .critical
        if isLive {
            return PlaybackThermalPolicy(
                preferredForwardBufferDuration: underPressure ? 2.0 : 3.0,
                maxBufferDuration: underPressure ? 6.0 : 10.0,
                rebufferResumeDuration: underPressure ? 2.0 : 3.0,
                avForwardBufferDuration: underPressure ? 2.0 : 3.0,
                videoFrameQueueCapacity: 6,
                preferHardwareDecode: true,
                allowProMotion120Hz: !underPressure,
                statusLabel: underPressure ? "节能直播缓冲" : "低延迟直播"
            )
        }

        // Scale forward buffer and decoded frame queue with playback speed so 1.5x–3.0x never starves.
        let clampedRate = Double(min(max(playbackRate, 0.5), 3.0))
        let rateScale = clampedRate > 1.05 ? min(clampedRate, 2.2) : 1.0

        let baseForward: TimeInterval = underPressure ? 10.0 : 15.0
        let baseMax: TimeInterval = underPressure ? 18.0 : 30.0
        let forwardBuffer = min(underPressure ? 20.0 : 36.0, baseForward * rateScale)
        let maxBuffer = min(underPressure ? 36.0 : 65.0, baseMax * rateScale)
        // Resume as soon as ~3s (rate-scaled) is queued again instead of waiting for a full 15s refill.
        let rebufferResume = min(6.0, 3.0 * rateScale)
        // Real pre-buffer for AVPlayer: keep ~30s (rate-scaled) downloaded ahead so CDN hiccups never reach the playhead.
        let avForward = min(underPressure ? 30.0 : 60.0, (underPressure ? 15.0 : 30.0) * rateScale)

        let frameQueue: UInt8
        if underPressure {
            frameQueue = 16
        } else if clampedRate >= 2.0 {
            frameQueue = 32
        } else if clampedRate > 1.2 {
            frameQueue = 28
        } else {
            frameQueue = 24
        }

        return PlaybackThermalPolicy(
            preferredForwardBufferDuration: forwardBuffer,
            maxBufferDuration: maxBuffer,
            rebufferResumeDuration: rebufferResume,
            avForwardBufferDuration: avForward,
            videoFrameQueueCapacity: frameQueue,
            preferHardwareDecode: true,
            allowProMotion120Hz: !underPressure,
            statusLabel: underPressure ? "温控保护中" : (clampedRate > 1.05 ? String(format: "专业倍速 %.2gx · 硬解", clampedRate) : "VideoToolbox 硬解")
        )
    }

    public static func thermalStateDescription(_ state: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState) -> String {
        switch state {
        case .nominal: return "正常 (Nominal)"
        case .fair: return "微温 (Fair)"
        case .serious: return "偏热 · 已自动限流"
        case .critical: return "高温 · 强制节能降载"
        @unknown default: return "正常"
        }
    }
}

// MARK: - Per-Episode Resume Position Store

/// Remembers where every non-live item stopped, independent of the VOD history (which only keeps the last
/// episode per show, and doesn't exist at all for cloud-drive / file-browser playback).
public final class PlaybackResumeStore: @unchecked Sendable {
    public static let shared = PlaybackResumeStore()
    private let defaultsKey = "lgerkino.resumePositions.v1"
    private let lock = NSLock()
    private var entries: [String: [Double]] = [:]   // key -> [position, duration, updatedAt]
    private var dirty = false
    private var lastFlush: TimeInterval = 0

    private init() {
        if let saved = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: [Double]] {
            entries = saved
        }
    }

    static func bilibiliKey(aid: Int64, cid: Int64) -> String {
        "bili:\(aid):\(cid)"
    }

    public static func key(for request: PlaybackMediaRequest) -> String {
        if let bili = request.bilibiliContext {
            return bilibiliKey(aid: bili.aid, cid: bili.cid)
        }
        let episodeID = request.episodes.indices.contains(request.currentEpisodeIndex)
            ? request.episodes[request.currentEpisodeIndex].id
            : nil
        if let ctx = request.vodContext {
            return "vod:\(ctx.showId):\(ctx.routeIndex):\(episodeID ?? "\(request.currentEpisodeIndex)")"
        }
        if let episodeID {
            return "ep:\(episodeID)"
        }
        return "req:\(request.id)"
    }

    func removeHistory(showID: String? = nil) {
        let prefix = showID.map { "vod:\($0):" } ?? "vod:"
        lock.lock()
        defer { lock.unlock() }
        entries = entries.filter { !$0.key.hasPrefix(prefix) }
        UserDefaults.standard.set(entries, forKey: defaultsKey)
    }

    /// Position to resume from, or nil when unknown / finished (>= 95%).
    public func position(for key: String) -> TimeInterval? {
        lock.lock()
        defer { lock.unlock() }
        guard let row = entries[key], row.count >= 2 else { return nil }
        let pos = row[0]
        let dur = row[1]
        guard pos > 5 else { return nil }
        if PlaybackSelection.finished(pos, dur) { return nil }
        return pos
    }

    public func save(key: String, position: TimeInterval, duration: TimeInterval, force: Bool) {
        guard position.isFinite, duration.isFinite else { return }
        lock.lock()
        if PlaybackSelection.finished(position, duration) {
            entries.removeValue(forKey: key)
        } else if position > 5 {
            entries[key] = [position, duration, Date().timeIntervalSince1970]
            if entries.count > 400 {
                let oldest = entries.sorted { ($0.value.last ?? 0) < ($1.value.last ?? 0) }.prefix(entries.count - 400)
                for (k, _) in oldest { entries.removeValue(forKey: k) }
            }
        }
        dirty = true
        let now = ProcessInfo.processInfo.systemUptime
        let shouldFlush = force || now - lastFlush > 15
        let snapshot = shouldFlush ? entries : nil
        if shouldFlush {
            lastFlush = now
            dirty = false
        }
        if let snapshot {
            UserDefaults.standard.set(snapshot, forKey: defaultsKey)
        }
        lock.unlock()
    }
}

// MARK: - Smart Dual-Engine Router (Quark/Cloud-Drive/MKV/Cookie -> FFmpeg HW; Native HLS/MP4 -> AVPlayer)

public enum PlaybackEngineRouter {
    private static let cloudDriveHostTokens: [String] = [
        "quark.cn", "uc.cn", "aliyundrive.com", "alipan.com",
        "115cdn.net", "115.com", "baidupcs.com", "baidu.com",
        "123pan.cn", "123pan.com", "ctfile.com", "xunlei.com", "mypikpak.com"
    ]

    private static let ffmpegPreferredExtensions: Set<String> = [
        "mkv", "flv", "ts", "avi", "wmv", "rmvb", "webm", "mpg", "mpeg", "vob", "ogv", "mpd"
    ]

    private static let cloudRouteTokens: [String] = [
        "原画", "夸克", "quark", "uc网盘", "uc原画", "阿里", "115", "天翼", "百度", "迅雷", "蓝光原盘"
    ]

    /// Routes streams to the optimal primary player when user preference is `.auto`:
    /// - Cloud-drive raw URLs (Quark/UC/Alipan/115/Baidu), MKV/FLV/TS containers, Cookie-authenticated streams,
    ///   and local CatPaw `/proxy/` streams start directly on `KSMEPlayer` (FFmpeg + VideoToolbox HW decode)
    ///   with `KSAVPlayer` as fallback, avoiding AVFoundation 403s / MKV failures / redirect cookie drops.
    public static func resolveEffectiveEngine(
        url: URL,
        headers: [String: String],
        routeName: String? = nil,
        preference: PlayerEnginePreference
    ) -> PlayerEnginePreference {
        guard preference == .auto else { return preference }

        let host = (url.host ?? "").lowercased()
        let pathLower = url.path.lowercased()
        let absLower = url.absoluteString.lowercased()
        let ext = url.pathExtension.lowercased()
        let isLoopback = (host == "127.0.0.1" || host == "localhost")

        // 0. Local Bilibili loopback HLS/MP4 proxy (`http://127.0.0.1:<port>/bili/...`)
        //    BiliLocalMediaServer injects Referer/UA/Cookie internally, so never let request.headers["Cookie"]
        //    hijack Bilibili fMP4 HLS away from native VideoToolbox AVPlayer!
        if isLoopback && pathLower.hasPrefix("/bili/") {
            if ext == "flv" || ext == "mpd" {
                return .ffmpeg
            }
            return .auto
        }

        // 0b. Local multi-threaded CloudStreamAcceleratorServer proxy (`http://127.0.0.1:<port>/cloud/...`)
        //     Native MP4/MOV/M4V fly on AVPlayer (VideoToolbox + instant seek); MKV/FLV/TS/WebM use FFmpeg.
        if isLoopback && pathLower.hasPrefix("/cloud/") {
            if ext == "mp4" || ext == "mov" || ext == "m4v" {
                return .auto
            }
            return .ffmpeg
        }

        // 1. Local CatPawOpen proxy streams (e.g. http://127.0.0.1:<port>/proxy/...)
        if isLoopback, pathLower.contains("/proxy/") {
            return .ffmpeg
        }

        // 2. Direct cloud-drive CDN hosts (Quark / UC / Alipan / 115 / Baidu / 123Pan / etc.)
        if cloudDriveHostTokens.contains(where: { host.contains($0) }) {
            return .ffmpeg
        }

        // 3. Containers that AVPlayer cannot natively demux (MKV / FLV / TS / AVI / WebM / MPD)
        if ffmpegPreferredExtensions.contains(ext) || absLower.contains(".mkv?") || absLower.contains(".flv?") {
            return .ffmpeg
        }

        // 4. Direct remote streams carrying Cookie authentication headers (AVURLAsset drops/mishandles cookies across 302 redirects)
        if !isLoopback && headers.keys.contains(where: { $0.lowercased() == "cookie" }) {
            return .ffmpeg
        }

        // 5. Explicit cloud-drive / raw-quality route names (e.g. "夸克原画", "UC原画")
        if let routeLower = routeName?.lowercased(), !routeLower.isEmpty {
            if cloudRouteTokens.contains(where: { routeLower.contains($0) }) {
                return .ffmpeg
            }
        }

        return .auto
    }

    /// Parses a raw `Cookie: a=1; b=2` header into `HTTPCookie` objects for `AVURLAssetHTTPCookiesKey`.
    public static func parseHTTPCookies(from cookieHeader: String, for url: URL) -> [HTTPCookie] {
        guard let host = url.host, !host.isEmpty else { return [] }
        let lowerHost = host.lowercased()
        let cookieDomain: String
        if lowerHost.hasSuffix(".quark.cn") || lowerHost == "quark.cn" {
            cookieDomain = ".quark.cn"
        } else if lowerHost.hasSuffix(".uc.cn") || lowerHost == "uc.cn" {
            cookieDomain = ".uc.cn"
        } else {
            cookieDomain = host
        }
        var cookies: [HTTPCookie] = []
        for part in cookieHeader.split(separator: ";") {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            let name = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
            let value = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { continue }
            var props: [HTTPCookiePropertyKey: Any] = [
                .domain: cookieDomain,
                .path: "/",
                .name: name,
                .value: value
            ]
            if url.scheme?.lowercased() == "https" {
                props[.secure] = "TRUE"
            }
            if let cookie = HTTPCookie(properties: props) {
                cookies.append(cookie)
            }
        }
        return cookies
    }
}

// MARK: - Rate-Aware Video Clock Sync Engine (Pure, Unit-Testable)

public enum PlaybackSyncDecision: Equatable, Sendable {
    case remain
    case next
    case dropNextFrame
    case flush
    case seek
    case dropGOPPacket
}

/// Professional rate-aware A/V clock synchronization algorithm.
/// Fixes stock KSPlayer 2.3.4's 1.0x-hardcoded clock extrapolation and fixed drop/flush thresholds
/// that cause severe frame-dropping & queue-flush stuttering at 1.5x–3.0x playback speeds.
public struct PlaybackClockSyncEngine: Sendable {
    public static func evaluate(
        clockTimeSeconds: TimeInterval,
        elapsedSinceClockUpdate: TimeInterval,
        videoDelay: TimeInterval,
        nextVideoTime: TimeInterval,
        fps: Double,
        playbackRate: Float,
        frameCount: Int,
        delayCount: inout Int
    ) -> (diff: Double, decision: PlaybackSyncDecision) {
        let rate = Double(min(max(playbackRate, 0.5), 3.0))
        let safeFPS = max(fps, 1.0)
        // Extrapolate master audio clock with the active playback rate slope (capped to avoid runaway during stalls)
        let boundedElapsed = min(max(elapsedSinceClockUpdate, 0), 0.25)
        let desire = clockTimeSeconds + boundedElapsed * rate - videoDelay
        let diff = nextVideoTime - desire

        let frameDuration = 1.0 / safeFPS
        // Hold frame until within half a source frame of the rate-scaled target clock
        if diff >= frameDuration * 0.5 {
            delayCount = 0
            return (diff, .remain)
        }

        // Scale late tolerance by playback rate so high-speed decode bursts never trigger false drops/flushes
        let lateTolerance = -max(4.0 * frameDuration, 0.08 * rate)
        if diff < lateTolerance {
            delayCount += 1
            let gopThreshold = -max(1.25 * rate, 1.25)
            let flushThreshold = -max(1.5 * rate, 1.5)
            let seekThreshold = -max(8.0 * rate, 8.0)

            if frameCount <= 1 {
                if diff < gopThreshold, delayCount % 12 == 0 {
                    return (diff, .dropGOPPacket)
                } else if delayCount % 5 == 0 {
                    return (diff, .dropNextFrame)
                } else {
                    return (diff, .next)
                }
            } else {
                if diff < seekThreshold, delayCount % 100 == 0 {
                    return (diff, .seek)
                }
                if diff < flushThreshold, delayCount % 15 == 0 {
                    return (diff, .flush)
                }
                if delayCount % 2 == 0 {
                    return (diff, .dropNextFrame)
                } else {
                    return (diff, .next)
                }
            }
        } else {
            delayCount = 0
            return (diff, .next)
        }
    }
}

/// Thread-safe "a video frame was just rendered" marker. Written by the engine's renderer (any thread),
/// read by the frozen-picture watchdog on the main actor.
final class VideoFrameHeartbeat: @unchecked Sendable {
    private let lock = NSLock()
    private var last: CFTimeInterval = 0
    private var overlayOwns: Bool = false

    /// True while the enhancement overlay presents frames instead of KSPlayer. KSPlayer still reports every
    /// decoded frame as "rendered" then, which used to hide an overlay freeze from the watchdog; the beat
    /// must come from the overlay's presenter in that case.
    var overlayOwnsFrames: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return overlayOwns
        }
        set {
            lock.lock()
            overlayOwns = newValue
            lock.unlock()
        }
    }

    func beat() {
        let now = CACurrentMediaTime()
        lock.lock()
        last = now
        lock.unlock()
    }

    func reset() {
        lock.lock()
        last = 0
        lock.unlock()
    }

    /// Host time of the most recent rendered frame (0 = none yet for the current item).
    var lastBeat: CFTimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return last
    }
}

#if canImport(KSPlayer)
/// Custom `KSOptions` subclass providing rate-aware A/V clock synchronization and dynamic decoded frame buffers.
private final class LgerkinoKSOptions: KSOptions {
    private let rateLock = NSLock()
    private var _activePlaybackRate: Float = 1.0
    private var _delayCount: Int = 0

    // Clock bridge for the frame-interpolation surface (written & read on the main thread, locked for safety)
    private let clockLock = NSLock()
    private var _clockSeconds: Double = .nan
    private var _clockHostTime: CFTimeInterval = 0
    private var _interpolationLead: Double = 0

    /// While the interpolation surface presents frames, KSPlayer hands each frame over this much earlier than
    /// its display time (only when the audio clock is master), giving the pipeline a look-ahead frame without
    /// shifting A/V sync: the surface itself shows every frame at its own timestamp.
    var interpolationLead: Double {
        get {
            clockLock.lock()
            defer { clockLock.unlock() }
            return _interpolationLead
        }
        set {
            clockLock.lock()
            _interpolationLead = min(max(newValue, 0), 0.3)
            clockLock.unlock()
        }
    }

    /// Current media time of KSPlayer's master clock, extrapolated with the active playback rate.
    func currentClockSeconds() -> Double {
        let rate = Double(activePlaybackRate)
        clockLock.lock()
        let seconds = _clockSeconds
        let host = _clockHostTime
        clockLock.unlock()
        guard seconds.isFinite else { return .nan }
        let elapsed = min(max(CACurrentMediaTime() - host, 0), 0.25)
        return seconds + elapsed * rate
    }

    var activePlaybackRate: Float {
        get {
            rateLock.lock()
            defer { rateLock.unlock() }
            return _activePlaybackRate
        }
        set {
            rateLock.lock()
            _activePlaybackRate = min(max(newValue, 0.5), 3.0)
            rateLock.unlock()
            displayPlaybackRate = min(max(newValue, 0.5), 3.0)
        }
    }

    override func playable(capacitys: [CapacityProtocol], isFirst: Bool, isSeek: Bool) -> LoadingState {
        let base = super.playable(capacitys: capacitys, isFirst: isFirst, isSeek: isSeek)
        // Provide a 0.6s (~15-frame) safety cushion on VOD first-frame startup so `isSecondOpen`
        // never starts playback with 2 frames and immediately stalls.
        if isFirst && !nobuffer && base.isPlayable && !base.isEndOfFile && base.loadedTime < 0.6 {
            return LoadingState(
                loadedTime: base.loadedTime,
                progress: min(99, max(base.progress, base.loadedTime * 100.0 / 0.6)),
                packetCount: base.packetCount,
                frameCount: base.frameCount,
                isEndOfFile: base.isEndOfFile,
                isPlayable: false,
                isFirst: base.isFirst,
                isSeek: base.isSeek
            )
        }
        return base
    }

    override func videoFrameMaxCount(fps: Float, naturalSize: CGSize, isLive: Bool) -> UInt8 {
        let policy = PlaybackThermalPolicy.resolve(isLive: isLive, playbackRate: activePlaybackRate)
        if isLive {
            return policy.videoFrameQueueCapacity
        }
        // Keep 4K decoded frame count memory-safe while still giving 1080p/2K/4K plenty of headroom at 2x–3x
        if naturalSize.width >= 3800 {
            return min(policy.videoFrameQueueCapacity, 20)
        }
        return policy.videoFrameQueueCapacity
    }

    override func videoClockSync(main: KSClock, nextVideoTime: TimeInterval, fps: Double, frameCount: Int) -> (Double, ClockProcessType) {
        let elapsed = CACurrentMediaTime() - main.lastMediaTime
        let clockSeconds = main.time.seconds
        let lead = isAudioMasterClock ? interpolationLead : 0
        clockLock.lock()
        _clockSeconds = clockSeconds
        _clockHostTime = main.lastMediaTime
        clockLock.unlock()
        let (diff, decision) = PlaybackClockSyncEngine.evaluate(
            clockTimeSeconds: clockSeconds,
            elapsedSinceClockUpdate: elapsed,
            videoDelay: videoDelay - lead,
            nextVideoTime: nextVideoTime,
            fps: fps,
            playbackRate: activePlaybackRate,
            frameCount: frameCount,
            delayCount: &_delayCount
        )
        switch decision {
        case .remain: return (diff, .remain)
        case .next: return (diff, .next)
        case .dropNextFrame: return (diff, .dropNextFrame)
        case .flush: return (diff, .flush)
        case .seek: return (diff, .seek)
        case .dropGOPPacket: return (diff, .dropGOPPacket)
        }
    }
}
#endif

/// Isolated high-frequency playback timeline state so 5Hz scrubber updates never force full HUD/Player redraws.
@MainActor
public final class PlayerTimelineState: ObservableObject {
    @Published public var currentTime: TimeInterval = 0
    @Published public var duration: TimeInterval = 0
    @Published public var bufferedTime: TimeInterval = 0

    public func reset(currentTime: TimeInterval = 0) {
        self.currentTime = currentTime
        self.duration = 0
        self.bufferedTime = 0
    }
}

/// Dual-engine playback coordinator supporting:
/// - KSPlayer (`KSAVPlayer` VideoToolbox HDR + `KSMEPlayer` FFmpeg fallback) when linked
/// - Native `AVPlayer` + `AVPictureInPictureController` fallback with full header/track/NowPlaying support
@MainActor
public final class PlayerCoordinator: NSObject, ObservableObject {
    // MARK: - Published Playback State
    @Published public private(set) var currentRequest: PlaybackMediaRequest?
    @Published public private(set) var isPlaying: Bool = false
    @Published public private(set) var isBuffering: Bool = false
    @Published public private(set) var errorMessage: String?

    /// Non-`@Published` time cursors mirrored into `timelineState` so 5Hz time ticks never cause full HUD button lag.
    public private(set) var currentTime: TimeInterval = 0
    public private(set) var duration: TimeInterval = 0
    public private(set) var bufferedTime: TimeInterval = 0
    public let timelineState = PlayerTimelineState()

    @Published public var playbackRate: Float = 1.0
    @Published public private(set) var isHoldSpeedActive: Bool = false
    @Published public private(set) var isHoldSpeedLocked: Bool = false
    @Published public private(set) var activeHoldSpeed: Float = 2.0
    @Published public var aspectMode: VideoAspectMode = .fit
    @Published public var enginePreference: PlayerEnginePreference = .auto
    @Published public private(set) var activeEngineLabel: String = "AVPlayer"
    @Published public private(set) var bufferingSpeedText: String?
    @Published public private(set) var isPiPActive: Bool = false
    @Published public private(set) var isPiPPossible: Bool = false

    @Published public private(set) var audioTracks: [PlaybackTrackOption] = []
    @Published public private(set) var subtitleTracks: [PlaybackTrackOption] = []
    @Published public private(set) var metrics: PlayerRealtimeMetrics = .empty
    // Stall diagnostics (mid-playback rebuffer events only; startup and seeks are excluded)
    private var stallCount: Int = 0
    private var stallStartedAt: CFTimeInterval?
    private var stallSnapshot: String = ""
    private var lastSeekRequestAt: CFTimeInterval = 0
    @Published public var toastBanner: String?
    @Published public var enhancementConfig: VideoEnhancementConfig = VideoEnhancementConfig()
    #if canImport(UIKit)
    public let videoEnhancer = VideoEnhancementController()
    #endif

    /// Only publish heavy 1Hz telemetry metrics when telemetry overlay is actually displayed.
    public var isTelemetryActive: Bool = false {
        didSet {
            ProMotionDisplayPacer.shared.setTelemetryMeasuring(isTelemetryActive)
            if isTelemetryActive {
                sampleTelemetry(force: true)
            }
        }
    }

    /// Version counter incremented whenever the underlying video view changes so SwiftUI remounts cleanly.
    @Published public private(set) var surfaceRevision: Int = 0

    // MARK: - Settings & Phase 2 Tracking Callbacks injected from AppContainer / FullScreenPlayerView
    public var autoEnterPiP: Bool = true
    public var preferredHoldSpeed: Float = 2.0
    public var autoPlayNextEpisode: Bool = true
    public var episodeResolver: ((PlaybackEpisode) async throws -> (URL, [String: String]))?
    public var bilibiliEpisodeResolver: ((PlaybackEpisode) async throws -> (URL, [String: String], BiliPlaybackContext, PlayerEnginePreference))?
    public var angelLiveQualityResolver: ((String, String, String?, AngelLivePlaybackRoute, AngelLiveQualityItem) async throws -> [AngelLivePlaybackRoute])?
    public var bilibiliQualityResolver: ((BiliPlaybackContext, Int, Int?) async throws -> (URL, [String: String], BiliPlaybackContext, PlayerEnginePreference))?
    public var bilibiliFallbackResolver: ((BiliPlaybackContext) async throws -> (URL, [String: String]))?
    public var bilibiliInteractionHandler: ((BiliPlaybackContext, String) async throws -> String)?
    public var onProgressCheckpoint: ((TimeInterval, TimeInterval, Float, PlaybackMediaRequest) -> Void)?
    public var onRateChanged: ((Float, PlaybackMediaRequest) -> Void)?
    public var onEpisodeChanged: ((PlaybackMediaRequest) -> Void)?

    // MARK: - Private Engine State
    private var rateBeforeHold: Float = 1.0
    private var telemetryTimer: Timer?
    private var toastDismissTask: Task<Void, Never>?
    private var episodeResolveTask: Task<Void, Never>?
    private var streamPrepareTask: Task<Void, Never>?
    private var fileSizeProbeTask: Task<Void, Never>?
    private var activeLoadGeneration: Int = 0
    private var isUsingCloudAccelerator: Bool = false
    private var didRegisterRemoteCommands = false
    private var remoteCommandTargets: [(MPRemoteCommand, Any)] = []
    private var didApplyIntroSkip = false
    private var didApplyOutroSkip = false
    private var didAttemptBiliMP4Fallback = false
    /// Angel Live auto-recovery: timestamps of recent re-sign attempts (sliding window) for the current room.
    private var angelLiveRecoveryLog: [CFTimeInterval] = []
    private var angelLiveRecoveryInFlight = false
    private var angelLiveRecoveryStartedAt: CFTimeInterval = 0
    private var angelLiveStallWatchdog: Task<Void, Never>?
    /// VOD auto-recovery state (startup that never reaches the first frame / long mid-playback stalls).
    private var vodStartupWatchdog: Task<Void, Never>?
    private var vodStallWatchdog: Task<Void, Never>?
    private var vodRecoveryStage: Int = 0
    private var didReachFirstFrame: Bool = false
    private var lastVodStallReloadAt: CFTimeInterval = 0
    private var previousRequestId: String?
    private var lastHistoryCheckpointAt: Date = .distantPast
    private var lastBackendRate: Float = 0
    /// Resume target for the current item; progress is NOT persisted until playback has really reached it,
    /// so a failed/ignored start-seek can never overwrite the saved position with ~0.
    private var resumeTarget: TimeInterval?
    private var resumeConfirmed: Bool = true
    private var resumeRetryCount: Int = 0

    // Frozen-picture watchdog: after a (mostly long, swipe/scrub) seek the video renderer sometimes stops
    // producing frames while audio keeps playing; a pause/resume or another seek un-wedges it. The watchdog
    // detects "audio advances, no new video frame" and performs that re-seek automatically.
    private let videoHeartbeat = VideoFrameHeartbeat()
    private var freezeSuspect: (at: CFTimeInterval, mediaTime: TimeInterval, lastBeat: CFTimeInterval)?
    private var freezeRecoveryCount: Int = 0
    private var lastFreezeRecoveryAt: CFTimeInterval = 0
    private var isFreezeRecoverySeek: Bool = false
    /// AVPlayer engine: only trusted once `currentVideoFrameRate` has reported real frames for this item.
    private var avFrameRateSignalSeen: Bool = false
    /// Stale transport-flag healing (see `healStaleTransportFlags`).
    private var lastTickMediaTime: TimeInterval = -1
    private var staleFlagTicks: Int = 0

    #if canImport(KSPlayer)
    private var ksLayer: KSPlayerLayer?
    private var ksOptions: LgerkinoKSOptions?

    /// Lgerkino AI subtitles: same URL + FFmpeg network options as playback, for the look-ahead speech reader.
    public var speechAudioSource: SpeechAudioSource? {
        guard let request = currentRequest else { return nil }
        return SpeechAudioSource(
            url: request.url,
            formatOptions: Self.speechFormatOptions(for: request),
            isLive: request.isLive,
            currentTime: { [weak self] in self?.currentTime ?? 0 }
        )
    }

    /// Builds FFmpeg `AVFormatContext` options matching `request.url` and `request.headers`
    /// even when active playback was routed through the local cloud accelerator proxy (whose `ksOptions` strip headers).
    nonisolated public static func speechFormatOptions(for request: PlaybackMediaRequest) -> [String: Any] {
        var options: [String: Any] = [
            "reconnect": 1,
            "reconnect_streamed": 1,
            "reconnect_delay_max": 3,
            "reconnect_on_network_error": 1,
            "rw_timeout": 20_000_000
        ]
        if !request.isLive {
            options["seekable"] = 1
        }
        let hostLower = (request.url.host ?? "").lowercased()
        let isLocalLoopbackProxy = hostLower == "127.0.0.1" || hostLower == "localhost"
        if !isLocalLoopbackProxy && !request.headers.isEmpty {
            var headerLines = ""
            for (key, value) in request.headers {
                let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmedValue.isEmpty else { continue }
                if key.lowercased() == "user-agent" {
                    options["user_agent"] = trimmedValue
                } else {
                    headerLines += "\(key): \(trimmedValue)\r\n"
                }
            }
            if !headerLines.isEmpty {
                options["headers"] = headerLines
            }
        }
        if request.url.isFileURL && request.url.pathExtension.lowercased() == "mpd" {
            options["protocol_whitelist"] = "file,http,https,tcp,tls,crypto,async,cache,data,httpproxy"
            options["allowed_extensions"] = "ALL"
        }
        return options
    }
    #endif

    // Native AVPlayer fallback (also used when KSPlayer is not linked in lightweight tests)
    private var avPlayer: AVPlayer?
    private var avPlayerLayer: AVPlayerLayer?
    private var avTimeObserver: Any?
    private var avStatusObservation: NSKeyValueObservation?
    private var avTimeControlObservation: NSKeyValueObservation?
    private var avPipController: AVPictureInPictureController?

    public override init() {
        super.init()
        configureAudioSession()
        registerRemoteCommands()
        #if canImport(UIKit)
        metrics.displayMaxFPS = UIScreen.main.maximumFramesPerSecond
        #endif
    }

    deinit {
        telemetryTimer?.invalidate()
    }

    // MARK: - Load & Lifecycle

    private var wantsPlayback = true

    public func load(request incoming: PlaybackMediaRequest, autoplay: Bool = true, restorePosition: Bool = true) {
        let request = restorePosition ? Self.applyingStoredResume(to: incoming) : incoming
        streamPrepareTask?.cancel()
        streamPrepareTask = nil
        fileSizeProbeTask?.cancel()
        fileSizeProbeTask = nil
        activeLoadGeneration &+= 1
        let loadGen = activeLoadGeneration

        teardownCurrentBackend()
        wantsPlayback = autoplay

        currentRequest = request
        enginePreference = request.preferredEngine
        playbackRate = min(max(request.initialPlaybackRate, 0.5), 3.0)
        isHoldSpeedActive = false
        isHoldSpeedLocked = false
        stallCount = 0
        stallStartedAt = nil
        lastSeekRequestAt = CACurrentMediaTime()
        lastBackendRate = 0
        errorMessage = nil
        currentTime = request.startTime
        duration = 0
        bufferedTime = 0
        timelineState.reset(currentTime: request.startTime)
        isBuffering = true
        isPlaying = false
        bufferingSpeedText = nil
        isUsingCloudAccelerator = false
        let displayMaxFPS = metrics.displayMaxFPS
        metrics = .empty
        metrics.displayMaxFPS = displayMaxFPS
        didApplyIntroSkip = false
        didApplyOutroSkip = false
        if !request.isLive && request.startTime > 1 {
            resumeTarget = request.startTime
            resumeConfirmed = false
        } else {
            resumeTarget = nil
            resumeConfirmed = true
        }
        resumeRetryCount = 0
        freezeSuspect = nil
        freezeRecoveryCount = 0
        lastFreezeRecoveryAt = 0
        avFrameRateSignalSeen = false
        videoHeartbeat.reset()
        if request.id != previousRequestId || restorePosition {
            didAttemptBiliMP4Fallback = false
            angelLiveRecoveryLog = []
            angelLiveRecoveryInFlight = false
            vodRecoveryStage = 0
            lastVodStallReloadAt = 0
        }
        angelLiveStallWatchdog?.cancel()
        angelLiveStallWatchdog = nil
        // A new stream is being loaded (recovery result, manual quality switch, new room): any
        // previously scheduled-but-cancelled recovery must not keep the in-flight latch set.
        angelLiveRecoveryInFlight = false
        previousRequestId = request.id
        armVodStartupWatchdog(for: request)
        lastHistoryCheckpointAt = .distantPast
        audioTracks = []
        subtitleTracks = []

        configureAudioSession()

        let shouldAccelerate = CloudStreamAccelerationPolicy.shouldAccelerate(
            url: request.url,
            isLive: request.isLive,
            routeName: request.vodContext?.routeName ?? request.subtitle
        )

        if !shouldAccelerate {
            probeMediaFileSize(request)
        }

        let hostLowerForHLS = (request.url.host ?? "").lowercased()
        let isRemoteVODHLS = !request.isLive && !request.url.isFileURL
            && hostLowerForHLS != "127.0.0.1"
            && hostLowerForHLS != "localhost"
            && (request.url.pathExtension.lowercased() == "m3u8" || request.url.absoluteString.lowercased().contains(".m3u8"))

        if shouldAccelerate {
            streamPrepareTask = Task { [weak self] in
                guard let self else { return }
                let accelURL = await CloudStreamAcceleratorServer.shared.registerStream(
                    url: request.url,
                    headers: request.headers
                )
                guard !Task.isCancelled, self.activeLoadGeneration == loadGen else { return }
                if let accelURL {
                    self.isUsingCloudAccelerator = true
                    let acceleratedRequest = PlaybackMediaRequest(
                        id: request.id,
                        title: request.title,
                        subtitle: request.subtitle,
                        url: accelURL,
                        headers: [:],
                        isLive: request.isLive,
                        startTime: request.startTime,
                        introSkipSeconds: request.introSkipSeconds,
                        outroSkipSeconds: request.outroSkipSeconds,
                        initialPlaybackRate: request.initialPlaybackRate,
                        preferredEngine: request.preferredEngine,
                        danmuKeyword: request.danmuKeyword,
                        episodes: request.episodes,
                        currentEpisodeIndex: request.currentEpisodeIndex,
                        vodContext: request.vodContext,
                        liveContext: request.liveContext,
                        bilibiliContext: request.bilibiliContext
                    )
                    self.currentRequest = acceleratedRequest
                    self.mountBackend(for: acceleratedRequest)
                } else {
                    self.mountBackend(for: request)
                }
            }
        } else if isRemoteVODHLS {
            streamPrepareTask = Task { [weak self] in
                guard let self else { return }
                let sanitized = await HLSSanitizerProxy.shared.sanitizedURL(
                    for: request.url,
                    headers: request.headers
                )
                guard !Task.isCancelled, self.activeLoadGeneration == loadGen else { return }
                if let sanitized {
                    let proxiedRequest = PlaybackMediaRequest(
                        id: request.id,
                        title: request.title,
                        subtitle: request.subtitle,
                        url: sanitized,
                        headers: request.headers,
                        isLive: request.isLive,
                        startTime: request.startTime,
                        introSkipSeconds: request.introSkipSeconds,
                        outroSkipSeconds: request.outroSkipSeconds,
                        initialPlaybackRate: request.initialPlaybackRate,
                        preferredEngine: request.preferredEngine,
                        danmuKeyword: request.danmuKeyword,
                        episodes: request.episodes,
                        currentEpisodeIndex: request.currentEpisodeIndex,
                        vodContext: request.vodContext,
                        liveContext: request.liveContext,
                        bilibiliContext: request.bilibiliContext
                    )
                    self.currentRequest = proxiedRequest
                    self.mountBackend(for: proxiedRequest)
                } else {
                    self.mountBackend(for: request)
                }
            }
        } else {
            mountBackend(for: request)
        }
    }

    private func mountBackend(for request: PlaybackMediaRequest) {
        #if canImport(KSPlayer)
        loadWithKSPlayer(request: request)
        #else
        loadWithNativeAVPlayer(request: request)
        #endif

        surfaceRevision &+= 1
        syncVideoEnhancerAttachment()
        startTelemetryTimer()
        updateNowPlayingInfo()
    }

    public func applyEnhancementConfig(_ config: VideoEnhancementConfig) {
        enhancementConfig = config
        ProMotionDisplayPacer.shared.setEnabled(config.proMotion120Hz)
        ProMotionDisplayPacer.shared.setPlaybackState(
            active: currentRequest != nil,
            interpolating60FPS: isRenderingSmoothVideo
        )
        #if canImport(UIKit)
        videoEnhancer.updateConfig(config)
        #endif
    }

    private func syncVideoEnhancerAttachment() {
        ProMotionDisplayPacer.shared.setEnabled(enhancementConfig.proMotion120Hz)
        ProMotionDisplayPacer.shared.setPlaybackState(
            active: currentRequest != nil,
            interpolating60FPS: isRenderingSmoothVideo
        )
        #if canImport(UIKit)
        #if canImport(KSPlayer)
        let activeAV: AVPlayer? = (ksLayer?.player as? KSAVPlayer)?.player
        let usesFFmpegEngine = ksLayer?.player is KSMEPlayer
        #else
        let activeAV: AVPlayer? = avPlayer
        let usesFFmpegEngine = false
        #endif
        videoEnhancer.updateConfig(enhancementConfig)
        videoEnhancer.setSuspended(isPiPActive)
        if usesFFmpegEngine {
            videoEnhancer.attachExternalSource()
            syncExternalEnhancerClockRate()
        } else {
            videoEnhancer.attach(player: activeAV)
        }
        #endif
    }

    public func switchEngine(_ engine: PlayerEnginePreference) {
        guard let req = currentRequest else { return }
        emitProgressCheckpoint(force: true)
        let resumeAt = currentTime
        let updated = PlaybackMediaRequest(
            id: req.id,
            title: req.title,
            subtitle: req.subtitle,
            url: req.url,
            headers: req.headers,
            isLive: req.isLive,
            startTime: req.isLive ? 0 : resumeAt,
            introSkipSeconds: req.introSkipSeconds,
            outroSkipSeconds: req.outroSkipSeconds,
            initialPlaybackRate: playbackRate,
            preferredEngine: engine,
            danmuKeyword: req.danmuKeyword,
            episodes: req.episodes,
            currentEpisodeIndex: req.currentEpisodeIndex,
            vodContext: req.vodContext,
            liveContext: req.liveContext,
            bilibiliContext: req.bilibiliContext
        )
        showToast("切换内核：\(engine.shortLabel)")
        load(request: updated, autoplay: wantsPlayback, restorePosition: false)
    }

    public func reloadCurrentStream() {
        guard let req = currentRequest else { return }
        vodRecoveryStage = 0
        showToast("正在重新连接直播流…")
        load(request: req)
    }

    public func switchIPTVLine(to index: Int) {
        guard let req = currentRequest,
              case .iptv(let sourceId, let sourceName, let channelId, let channelName, let group, let lines, _, let epgNow) = req.liveContext,
              lines.indices.contains(index),
              let url = URL(string: lines[index].url) else { return }

        let targetLine = lines[index]
        let updatedContext: LivePlaybackKind = .iptv(
            sourceId: sourceId,
            sourceName: sourceName,
            channelId: channelId,
            channelName: channelName,
            group: group,
            lines: lines,
            activeLineIndex: index,
            epgNowTitle: epgNow
        )
        let label = (targetLine.label?.isEmpty == false) ? targetLine.label! : "线路 \(index + 1)"
        let updated = PlaybackMediaRequest(
            id: req.id,
            title: req.title,
            subtitle: req.subtitle,
            url: url,
            headers: targetLine.headers ?? [:],
            isLive: true,
            preferredEngine: targetLine.url.lowercased().contains(".flv") ? .ffmpeg : enginePreference,
            liveContext: updatedContext
        )
        showToast("已切换：\(label)")
        load(request: updated)
    }

    public func selectAngelLiveQuality(routeIndex: Int, qualityIndex: Int) {
        guard let req = currentRequest,
              case .angelLive(let pluginKey, let platform, let platformName, let roomId, let userId, let anchorName, let routes, _, _) = req.liveContext,
              routes.indices.contains(routeIndex),
              routes[routeIndex].qualitys.indices.contains(qualityIndex) else { return }

        let route = routes[routeIndex]
        let quality = route.qualitys[qualityIndex]

        func applyResolved(allRoutes: [AngelLivePlaybackRoute], rIdx: Int, qIdx: Int) {
            guard allRoutes.indices.contains(rIdx),
                  allRoutes[rIdx].qualitys.indices.contains(qIdx),
                  let streamURL = URL(string: allRoutes[rIdx].qualitys[qIdx].url) else { return }
            let chosen = allRoutes[rIdx].qualitys[qIdx]
            let updatedCtx: LivePlaybackKind = .angelLive(
                pluginKey: pluginKey,
                platform: platform,
                platformName: platformName,
                roomId: roomId,
                userId: userId,
                anchorName: anchorName,
                routes: allRoutes,
                activeRouteIndex: rIdx,
                activeQualityIndex: qIdx
            )
            let nextReq = PlaybackMediaRequest(
                id: req.id,
                title: req.title,
                subtitle: "\(platformName) · \(anchorName) · \(chosen.title)",
                url: streamURL,
                headers: chosen.headers ?? [:],
                isLive: true,
                preferredEngine: chosen.url.lowercased().contains(".flv") ? .ffmpeg : enginePreference,
                liveContext: updatedCtx
            )
            showToast("已切换：\(allRoutes[rIdx].displayName) · \(chosen.title)")
            load(request: nextReq)
        }

        if quality.refreshOnSelect, let resolver = angelLiveQualityResolver {
            episodeResolveTask?.cancel()
            isBuffering = true
            showToast("正在重新签名 \(quality.title)…")
            episodeResolveTask = Task { [weak self] in
                do {
                    let refreshedRoutes = try await resolver(pluginKey, roomId, userId, route, quality)
                    guard !Task.isCancelled else { return }
                    let matchedRouteIdx = refreshedRoutes.firstIndex(where: { $0.cdn == route.cdn }) ?? 0
                    let matchedQualIdx = refreshedRoutes[matchedRouteIdx].qualitys.firstIndex(where: {
                        $0.qn == quality.qn || $0.title == quality.title
                    }) ?? 0
                    await MainActor.run {
                        applyResolved(allRoutes: refreshedRoutes, rIdx: matchedRouteIdx, qIdx: matchedQualIdx)
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        self?.isBuffering = false
                        self?.showToast("切换清晰度失败：\(error.localizedDescription)")
                    }
                }
            }
        } else {
            applyResolved(allRoutes: routes, rIdx: routeIndex, qIdx: qualityIndex)
        }
    }

    // MARK: - Angel Live automatic stream recovery
    //
    // Live CDN URLs from Douyu / Bilibili / Huya carry short-lived or single-use tokens. When a token expires,
    // the anchor re-pushes, or FFmpeg reconnects with the stale URL, the CDN answers HTTP 403/404 and the player
    // used to surface "没有访问资源的许可". Instead, re-run the plugin's `getPlayback` for the SAME route/quality
    // to obtain a freshly signed URL and reload transparently; after two failed re-signs, rotate to the next route.

    /// Returns `true` when a recovery attempt has been scheduled (callers must not surface the error).
    @discardableResult
    private func attemptAngelLiveRecovery(reason: String) -> Bool {
        guard let req = currentRequest, req.isLive,
              let ctx = req.liveContext,
              case .angelLive(let pluginKey, let platform, let platformName, let roomId, let userId, let anchorName, let routes, let activeRouteIndex, let activeQualityIndex) = ctx,
              let resolver = angelLiveQualityResolver,
              routes.indices.contains(activeRouteIndex),
              routes[activeRouteIndex].qualitys.indices.contains(activeQualityIndex) else { return false }
        let now = CACurrentMediaTime()
        // Latch expires after 25 s so a recovery cancelled by a manual quality switch can never wedge it.
        if angelLiveRecoveryInFlight, now - angelLiveRecoveryStartedAt < 25 { return true }

        angelLiveRecoveryLog = angelLiveRecoveryLog.filter { now - $0 < 120 }
        let maxAttempts = 6
        guard angelLiveRecoveryLog.count < maxAttempts else { return false }
        angelLiveRecoveryLog.append(now)
        let attempt = angelLiveRecoveryLog.count

        let currentQuality = routes[activeRouteIndex].qualitys[activeQualityIndex]
        // Rotate to the next CDN route immediately on attempt 1 so a dead/timed-out route doesn't stall for 24s+.
        let targetRouteIndex: Int
        if routes.count <= 1 {
            targetRouteIndex = activeRouteIndex
        } else {
            targetRouteIndex = (activeRouteIndex + attempt) % routes.count
        }
        let targetRoute = routes[targetRouteIndex]
        let targetQuality = targetRoute.qualitys.first(where: { $0.qn == currentQuality.qn && currentQuality.qn != 0 })
            ?? targetRoute.qualitys.first(where: { $0.title == currentQuality.title })
            ?? targetRoute.qualitys.first
            ?? currentQuality

        angelLiveRecoveryInFlight = true
        angelLiveRecoveryStartedAt = now
        angelLiveStallWatchdog?.cancel()
        angelLiveStallWatchdog = nil
        isBuffering = true
        errorMessage = nil
        if attempt == 1 {
            showToast("直播流已失效，正在重新获取…")
        } else if targetRouteIndex != activeRouteIndex {
            showToast("切换线路：\(targetRoute.displayName)（\(attempt)/\(maxAttempts)）")
        } else {
            showToast("正在重连直播（\(attempt)/\(maxAttempts)）…")
        }

        let requestId = req.id
        let requestTitle = req.title
        let fallbackEngine = enginePreference
        episodeResolveTask?.cancel()
        episodeResolveTask = Task { [weak self] in
            if attempt > 1 {
                try? await Task.sleep(nanoseconds: UInt64(min(attempt, 4)) * 800_000_000)
            }
            guard !Task.isCancelled else { return }
            do {
                let refreshed = try await resolver(pluginKey, roomId, userId, targetRoute, targetQuality)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self else { return }
                    self.angelLiveRecoveryInFlight = false
                    guard self.currentRequest?.id == requestId else { return }
                    let rIdx = refreshed.firstIndex(where: { $0.cdn == targetRoute.cdn }) ?? 0
                    guard refreshed.indices.contains(rIdx), !refreshed[rIdx].qualitys.isEmpty else {
                        if !self.attemptAngelLiveRecovery(reason: "empty-routes") {
                            self.isBuffering = false
                            self.errorMessage = "直播流重连失败：插件未返回可用线路"
                        }
                        return
                    }
                    let qIdx = refreshed[rIdx].qualitys.firstIndex(where: { $0.qn == targetQuality.qn && targetQuality.qn != 0 })
                        ?? refreshed[rIdx].qualitys.firstIndex(where: { $0.title == targetQuality.title })
                        ?? 0
                    let chosen = refreshed[rIdx].qualitys[qIdx]
                    guard let streamURL = URL(string: chosen.url) else {
                        self.isBuffering = false
                        self.errorMessage = "直播流重连失败：地址无效"
                        return
                    }
                    let updatedCtx: LivePlaybackKind = .angelLive(
                        pluginKey: pluginKey,
                        platform: platform,
                        platformName: platformName,
                        roomId: roomId,
                        userId: userId,
                        anchorName: anchorName,
                        routes: refreshed,
                        activeRouteIndex: rIdx,
                        activeQualityIndex: qIdx
                    )
                    let nextReq = PlaybackMediaRequest(
                        id: requestId,
                        title: requestTitle,
                        subtitle: "\(platformName) · \(anchorName) · \(chosen.title)",
                        url: streamURL,
                        headers: chosen.headers ?? [:],
                        isLive: true,
                        preferredEngine: chosen.url.lowercased().contains(".flv") ? .ffmpeg : fallbackEngine,
                        liveContext: updatedCtx
                    )
                    self.load(request: nextReq)
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self else { return }
                    self.angelLiveRecoveryInFlight = false
                    guard self.currentRequest?.id == requestId else { return }
                    let message = error.localizedDescription
                    let isTerminal = message.contains("未开播") || message.contains("下播")
                    if !isTerminal, self.attemptAngelLiveRecovery(reason: "resolver-error") {
                        return
                    }
                    self.isBuffering = false
                    self.isPlaying = false
                    self.errorMessage = isTerminal ? "主播已下播" : "直播流重连失败：\(message)"
                }
            }
        }
        return true
    }

    // MARK: - VOD startup / stall auto-recovery
    //
    // "Opens, shows a spinner, never plays": the engine never reaches readyToPlay (container probing hangs,
    // resume-seek on a non-seekable proxy, CDN stalls). Instead of spinning forever: switch engine once,
    // then retry from the start, then surface a clear error.

    private func armVodStartupWatchdog(for request: PlaybackMediaRequest) {
        vodStartupWatchdog?.cancel()
        vodStartupWatchdog = nil
        vodStallWatchdog?.cancel()
        vodStallWatchdog = nil
        didReachFirstFrame = false
        guard !request.isLive else { return }
        let generation = activeLoadGeneration
        vodStartupWatchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 11_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self,
                      self.activeLoadGeneration == generation,
                      self.wantsPlayback, !self.didReachFirstFrame,
                      self.errorMessage == nil,
                      self.currentRequest?.isLive == false else { return }
                #if canImport(KSPlayer)
                if self.videoHeartbeat.lastBeat > 0 || self.isPiPActive || self.ksLayer?.player.isExternalPlaybackActive == true {
                    self.markVodFirstFrame()
                    return
                }
                #if canImport(UIKit)
                if UIApplication.shared.applicationState != .active {
                    if let current = self.currentRequest { self.armVodStartupWatchdog(for: current) }
                    return
                }
                #endif
                #endif
                self.recoverStalledVodStartup()
            }
        }
    }

    private func markVodFirstFrame() {
        didReachFirstFrame = true
        vodStartupWatchdog?.cancel()
        vodStartupWatchdog = nil
        vodStallWatchdog?.cancel()
        vodStallWatchdog = nil
    }

    private func recoverStalledVodStartup() {
        guard currentRequest?.isLive == false else { return }
        switch vodRecoveryStage {
        case 0:
            vodRecoveryStage = 1
            let next: PlayerEnginePreference = activeEngineLabel == "FFmpeg" ? .auto : .ffmpeg
            showToast(next == .ffmpeg ? "加载超时，改用 FFmpeg 内核重试…" : "加载超时，改用系统内核重试…")
            switchEngine(next)
        case 1:
            vodRecoveryStage = 2
            showToast("仍未出画，跳过续播位置从头加载…")
            currentTime = 0
            timelineState.currentTime = 0
            switchEngine(.ffmpeg)
        default:
            isBuffering = false
            isPlaying = false
            errorMessage = "视频加载超时：片源可能已失效或网络太慢，请换一条线路重试"
        }
    }

    /// Mid-playback stall (> 22 s buffering after the first frame): reconnect at the current position.
    private func armVodStallWatchdog() {
        guard didReachFirstFrame, currentRequest?.isLive == false, vodStallWatchdog == nil else { return }
        let generation = activeLoadGeneration
        vodStallWatchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self else { return }
                self.vodStallWatchdog = nil
                guard self.activeLoadGeneration == generation,
                      self.wantsPlayback, self.isBuffering,
                      self.currentRequest?.isLive == false else { return }
                let now = CACurrentMediaTime()
                guard now - self.lastVodStallReloadAt > 60 else { return }
                self.lastVodStallReloadAt = now
                self.showToast("网络卡住了，正在重新连接…")
                self.switchEngine(self.enginePreference)
            }
        }
    }

    /// Live stall watchdog: if an Angel Live stream stays in buffering for too long (CDN stuck / token
    /// silently rejected mid-stream), force a re-sign instead of spinning forever.
    private func armAngelLiveStallWatchdog() {
        guard let req = currentRequest, req.isLive,
              let ctx = req.liveContext,
              case .angelLive = ctx,
              angelLiveStallWatchdog == nil else { return }
        let generation = activeLoadGeneration
        angelLiveStallWatchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self else { return }
                self.angelLiveStallWatchdog = nil
                guard self.activeLoadGeneration == generation, self.isBuffering else { return }
                self.attemptAngelLiveRecovery(reason: "stall")
            }
        }
    }

    private func disarmAngelLiveStallWatchdog() {
        angelLiveStallWatchdog?.cancel()
        angelLiveStallWatchdog = nil
    }

    public func selectBilibiliQuality(qn: Int, audioId: Int? = nil) {
        guard let req = currentRequest,
              let biliCtx = req.bilibiliContext,
              let resolver = bilibiliQualityResolver else { return }

        let resumeAt = currentTime
        let preservedRate = playbackRate
        episodeResolveTask?.cancel()
        isBuffering = true
        showToast("正在切换画质：\(BiliQualityOption.defaultTitle(for: qn))…")

        episodeResolveTask = Task { [weak self] in
            do {
                let (url, headers, updatedCtx, recEngine) = try await resolver(biliCtx, qn, audioId)
                guard !Task.isCancelled else { return }
                let nextReq = PlaybackMediaRequest(
                    id: req.id,
                    title: req.title,
                    subtitle: updatedCtx.activeQualityLabel,
                    url: url,
                    headers: headers,
                    isLive: false,
                    startTime: resumeAt,
                    introSkipSeconds: req.introSkipSeconds,
                    outroSkipSeconds: req.outroSkipSeconds,
                    initialPlaybackRate: preservedRate,
                    preferredEngine: recEngine,
                    episodes: req.episodes,
                    currentEpisodeIndex: req.currentEpisodeIndex,
                    vodContext: req.vodContext,
                    liveContext: req.liveContext,
                    bilibiliContext: updatedCtx
                )
                await MainActor.run {
                    self?.didAttemptBiliMP4Fallback = false
                    self?.showToast("已切换：\(updatedCtx.activeQualityLabel)")
                    guard let self else { return }
                    self.load(request: nextReq, autoplay: self.wantsPlayback, restorePosition: false)
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self?.isBuffering = false
                    self?.showToast("切换画质失败：\(error.localizedDescription)")
                }
            }
        }
    }

    public func retryWithBilibiliMP4Fallback() {
        guard let req = currentRequest,
              let biliCtx = req.bilibiliContext,
              let fallbackResolver = bilibiliFallbackResolver else { return }
        didAttemptBiliMP4Fallback = true
        episodeResolveTask?.cancel()
        errorMessage = nil
        isBuffering = true
        showToast("正在切换兼容 MP4 流…")

        let resumeAt = currentTime
        let preservedRate = playbackRate
        episodeResolveTask = Task { [weak self] in
            do {
                let (url, headers) = try await fallbackResolver(biliCtx)
                guard !Task.isCancelled else { return }
                let nextReq = PlaybackMediaRequest(
                    id: req.id,
                    title: req.title,
                    subtitle: req.subtitle,
                    url: url,
                    headers: headers,
                    isLive: false,
                    startTime: resumeAt,
                    introSkipSeconds: req.introSkipSeconds,
                    outroSkipSeconds: req.outroSkipSeconds,
                    initialPlaybackRate: preservedRate,
                    preferredEngine: .auto,
                    episodes: req.episodes,
                    currentEpisodeIndex: req.currentEpisodeIndex,
                    vodContext: req.vodContext,
                    liveContext: req.liveContext,
                    bilibiliContext: biliCtx
                )
                await MainActor.run {
                    self?.showToast("已切换至兼容 MP4 流")
                    guard let self else { return }
                    self.load(request: nextReq, autoplay: self.wantsPlayback, restorePosition: false)
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self?.isBuffering = false
                    self?.errorMessage = "兼容流解析失败：\(error.localizedDescription)"
                }
            }
        }
    }

    public func triggerBilibiliInteraction(_ action: String) {
        guard let biliCtx = currentRequest?.bilibiliContext,
              let handler = bilibiliInteractionHandler else { return }
        Task { [weak self] in
            do {
                let message = try await handler(biliCtx, action)
                await MainActor.run {
                    self?.showToast(message)
                }
            } catch {
                await MainActor.run {
                    self?.showToast(error.localizedDescription)
                }
            }
        }
    }

    public func selectEpisode(at index: Int) {
        guard let req = currentRequest, req.episodes.indices.contains(index) else { return }
        emitProgressCheckpoint(force: true)
        episodeResolveTask?.cancel()

        let ep = req.episodes[index]
        let preservedRate = playbackRate

        func launchEpisode(resolvedURL: URL, resolvedHeaders: [String: String]) {
            let next = PlaybackMediaRequest(
                id: "\(req.vodContext?.showId ?? req.id)::\(ep.id)",
                title: req.title,
                subtitle: ep.title,
                url: resolvedURL,
                headers: resolvedHeaders.isEmpty ? req.headers : resolvedHeaders,
                isLive: false,
                startTime: 0,
                introSkipSeconds: req.introSkipSeconds,
                outroSkipSeconds: req.outroSkipSeconds,
                initialPlaybackRate: preservedRate,
                preferredEngine: enginePreference,
                danmuKeyword: req.danmuKeyword,
                episodes: req.episodes,
                currentEpisodeIndex: index,
                vodContext: req.vodContext,
                liveContext: req.liveContext,
                bilibiliContext: updatedBilibiliContext(from: req.bilibiliContext, episode: ep)
            )
            showToast("正在播放：\(ep.title)")
            load(request: next)
            onEpisodeChanged?(next)
        }

        if ep.rawPlayToken != nil, let biliResolver = bilibiliEpisodeResolver, req.bilibiliContext != nil {
            isBuffering = true
            showToast("正在解析：\(ep.title)...")
            episodeResolveTask = Task { [weak self] in
                do {
                    let (url, headers, updatedBiliCtx, preferredEngine) = try await biliResolver(ep)
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        guard let self, let curReq = self.currentRequest else { return }
                        let next = PlaybackMediaRequest(
                            id: curReq.id,
                            title: curReq.title,
                            subtitle: ep.title,
                            url: url,
                            headers: headers.isEmpty ? curReq.headers : headers,
                            isLive: false,
                            startTime: 0,
                            introSkipSeconds: curReq.introSkipSeconds,
                            outroSkipSeconds: curReq.outroSkipSeconds,
                            initialPlaybackRate: preservedRate,
                            preferredEngine: preferredEngine,
                            danmuKeyword: curReq.danmuKeyword,
                            episodes: curReq.episodes,
                            currentEpisodeIndex: index,
                            vodContext: curReq.vodContext,
                            liveContext: curReq.liveContext,
                            bilibiliContext: updatedBiliCtx
                        )
                        self.showToast("正在播放：\(ep.title)")
                        self.load(request: next)
                        self.onEpisodeChanged?(next)
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        self?.isBuffering = false
                        self?.showToast("选集解析失败：\(error.localizedDescription)")
                    }
                }
            }
        } else if ep.rawPlayToken != nil, let resolver = episodeResolver {
            isBuffering = true
            showToast("正在解析：\(ep.title)...")
            episodeResolveTask = Task { [weak self] in
                do {
                    let (url, headers) = try await resolver(ep)
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        launchEpisode(resolvedURL: url, resolvedHeaders: headers)
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        self?.isBuffering = false
                        self?.showToast("选集解析失败：\(error.localizedDescription)")
                    }
                }
            }
        } else {
            launchEpisode(resolvedURL: ep.url, resolvedHeaders: ep.headers)
        }
    }

    public func playNextEpisodeIfAvailable() -> Bool {
        guard autoPlayNextEpisode, let req = currentRequest else { return false }
        let nextIndex = req.currentEpisodeIndex + 1
        guard req.episodes.indices.contains(nextIndex) else { return false }
        selectEpisode(at: nextIndex)
        return true
    }

    public var hasNextEpisode: Bool {
        Self.hasNextEpisode(in: currentRequest)
    }

    /// Manual next-episode action is intentionally independent from the
    /// auto-play preference. Users who disable auto-play can still choose the
    /// next episode from the HUD.
    @discardableResult
    public func playNextEpisode() -> Bool {
        guard let req = currentRequest else { return false }
        let nextIndex = req.currentEpisodeIndex + 1
        guard req.episodes.indices.contains(nextIndex) else { return false }
        selectEpisode(at: nextIndex)
        return true
    }

    public nonisolated static func hasNextEpisode(in request: PlaybackMediaRequest?) -> Bool {
        guard let request, !request.isLive else { return false }
        return request.episodes.indices.contains(request.currentEpisodeIndex + 1)
    }

    public func shutdown() {
        emitProgressCheckpoint(force: true)
        isTelemetryActive = false
        streamPrepareTask?.cancel()
        streamPrepareTask = nil
        fileSizeProbeTask?.cancel()
        fileSizeProbeTask = nil
        episodeResolveTask?.cancel()
        episodeResolveTask = nil
        angelLiveStallWatchdog?.cancel()
        angelLiveStallWatchdog = nil
        angelLiveRecoveryInFlight = false
        vodStartupWatchdog?.cancel()
        vodStartupWatchdog = nil
        vodStallWatchdog?.cancel()
        vodStallWatchdog = nil
        telemetryTimer?.invalidate()
        telemetryTimer = nil
        toastDismissTask?.cancel()
        teardownCurrentBackend()
        isHoldSpeedActive = false
        isHoldSpeedLocked = false
        ProMotionDisplayPacer.shared.setPlaybackState(active: false, interpolating60FPS: false)
        unregisterRemoteCommands()
        clearNowPlayingInfo()
        episodeResolver = nil
        bilibiliEpisodeResolver = nil
        angelLiveQualityResolver = nil
        bilibiliQualityResolver = nil
        bilibiliFallbackResolver = nil
        bilibiliInteractionHandler = nil
        onProgressCheckpoint = nil
        onEpisodeChanged = nil
    }

    /// Fills in the start position from the per-episode resume store when the caller didn't supply one.
    private static func applyingStoredResume(to request: PlaybackMediaRequest) -> PlaybackMediaRequest {
        guard !request.isLive, request.startTime < 1,
              let stored = PlaybackResumeStore.shared.position(for: PlaybackResumeStore.key(for: request)) else {
            return request
        }
        return PlaybackMediaRequest(
            id: request.id,
            title: request.title,
            subtitle: request.subtitle,
            url: request.url,
            headers: request.headers,
            isLive: request.isLive,
            startTime: stored,
            introSkipSeconds: request.introSkipSeconds,
            outroSkipSeconds: request.outroSkipSeconds,
            initialPlaybackRate: request.initialPlaybackRate,
            preferredEngine: request.preferredEngine,
            danmuKeyword: request.danmuKeyword,
            episodes: request.episodes,
            currentEpisodeIndex: request.currentEpisodeIndex,
            vodContext: request.vodContext,
            liveContext: request.liveContext,
            bilibiliContext: request.bilibiliContext
        )
    }

    /// Called from both engines' time callbacks: confirms the resume, or re-issues the seek once if the
    /// engine started from the beginning anyway (KSAVPlayer can ignore `startPlayTime`).
    private func evaluateResume(at time: TimeInterval) {
        guard !resumeConfirmed, let target = resumeTarget, time.isFinite else { return }
        if abs(time - target) < 6 || time > target {
            resumeConfirmed = true
            resumeTarget = nil
            return
        }
        if time > 0.5 && time < target - 6 && resumeRetryCount < 2 && CACurrentMediaTime() - lastSeekRequestAt > 3 {
            resumeRetryCount += 1
            seek(to: target, autoPlay: wantsPlayback)
        }
    }

    private func emitProgressCheckpoint(force: Bool) {
        guard let req = currentRequest, !req.isLive else { return }
        guard resumeConfirmed else { return }
        guard currentTime > 1 || duration > 0 else { return }
        let now = Date()
        if !force && now.timeIntervalSince(lastHistoryCheckpointAt) < 5.0 {
            return
        }
        lastHistoryCheckpointAt = now
        PlaybackResumeStore.shared.save(
            key: PlaybackResumeStore.key(for: req),
            position: currentTime,
            duration: duration,
            force: force
        )
        onProgressCheckpoint?(currentTime, duration, playbackRate, req)
    }

    // MARK: - Transport Controls

    public func play() {
        if !wantsPlayback, !didReachFirstFrame, let request = currentRequest {
            armVodStartupWatchdog(for: request)
        }
        wantsPlayback = true
        #if canImport(KSPlayer)
        ksLayer?.play()
        applyRateToBackend(effectiveRate)
        #else
        avPlayer?.play()
        applyRateToBackend(effectiveRate)
        #endif
        isPlaying = true
        updateNowPlayingInfo()
    }

    public func pause() {
        wantsPlayback = false
        #if canImport(KSPlayer)
        ksLayer?.pause()
        #else
        avPlayer?.pause()
        #endif
        isPlaying = false
        emitProgressCheckpoint(force: true)
        updateNowPlayingInfo()
    }

    public func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    public func seek(to time: TimeInterval, autoPlay: Bool = true) {
        wantsPlayback = autoPlay
        let clamped: TimeInterval
        if duration > 0 {
            clamped = min(max(time, 0), duration)
        } else {
            clamped = max(time, 0)
        }
        currentTime = clamped
        timelineState.currentTime = clamped
        lastSeekRequestAt = CACurrentMediaTime()
        freezeSuspect = nil
        if !isFreezeRecoverySeek {
            // A new user seek gets its own recovery budget.
            freezeRecoveryCount = 0
        }
        if !resumeConfirmed, let target = resumeTarget, abs(clamped - target) > 6 {
            // User moved elsewhere on purpose: that becomes the position to keep.
            resumeConfirmed = true
            resumeTarget = nil
        }
        stallStartedAt = nil
        #if canImport(UIKit)
        videoEnhancer.notifyDiscontinuity()
        #endif

        #if canImport(KSPlayer)
        ksLayer?.seek(time: clamped, autoPlay: autoPlay) { [weak self] _ in
            Task { @MainActor in
                self?.updateNowPlayingInfo()
            }
        }
        #else
        let cmTime = CMTime(seconds: clamped, preferredTimescale: 600)
        avPlayer?.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                if autoPlay, self?.wantsPlayback == true { self?.play() }
                self?.updateNowPlayingInfo()
            }
        }
        #endif
    }

    public func seekBy(delta: TimeInterval) {
        seek(to: currentTime + delta, autoPlay: isPlaying)
    }

    public func skipIntro() {
        guard let req = currentRequest, req.introSkipSeconds > 0 else { return }
        KinoHaptics.shared.tap()
        seek(to: req.introSkipSeconds, autoPlay: wantsPlayback)
        showToast("已跳过片头 (\(Int(req.introSkipSeconds))s)")
    }

    // MARK: - Playback Speed & Hold-to-Speed

    private var effectiveRate: Float {
        isHoldSpeedActive ? activeHoldSpeed : playbackRate
    }

    public func setPlaybackRate(_ rate: Float) {
        let clamped = min(max(rate, 0.5), 3.0)
        isHoldSpeedLocked = false
        isHoldSpeedActive = false
        playbackRate = clamped
        applyRateToBackend(clamped, isTransientHold: false)
        if let req = currentRequest {
            onRateChanged?(clamped, req)
        }
        showToast(String(format: "播放倍速 %.3g×", clamped))
        updateNowPlayingInfo()
    }

    public func beginHoldSpeed(overrideRate: Float? = nil) {
        if isHoldSpeedLocked {
            // Re-pressing while locked lets the user release to restore normal speed or drag down again to keep locked
            isHoldSpeedLocked = false
            KinoHaptics.shared.selection()
            return
        }
        guard !isHoldSpeedActive else { return }
        rateBeforeHold = playbackRate
        activeHoldSpeed = overrideRate ?? preferredHoldSpeed
        isHoldSpeedActive = true
        isHoldSpeedLocked = false
        if !isPlaying {
            play()
        }
        applyRateToBackend(activeHoldSpeed, isTransientHold: true)
        KinoHaptics.shared.lockEngage()
    }

    /// Locks the active hold-to-speed rate (triggered by swiping down during a long-press) so playback stays
    /// at 2x after the user lifts their finger.
    public func lockHoldSpeed() {
        guard isHoldSpeedActive else { return }
        isHoldSpeedLocked = true
        KinoHaptics.shared.lockEngage()
        updateNowPlayingInfo()
    }

    /// Unlocks a swipe-locked 2x speed and smoothly returns to the pre-hold playback rate with zero hitch.
    public func unlockHoldSpeed() {
        guard isHoldSpeedActive || isHoldSpeedLocked else { return }
        isHoldSpeedLocked = false
        isHoldSpeedActive = false
        playbackRate = rateBeforeHold
        applyRateToBackend(rateBeforeHold, isTransientHold: true)
        KinoHaptics.shared.soft()
        updateNowPlayingInfo()
    }

    public func endHoldSpeed() {
        guard isHoldSpeedActive, !isHoldSpeedLocked else { return }
        isHoldSpeedActive = false
        playbackRate = rateBeforeHold
        applyRateToBackend(rateBeforeHold, isTransientHold: true)
        KinoHaptics.shared.soft()
    }

    /// Keeps the interpolation surface's clock running only while the FFmpeg engine is actually playing.
    private func syncExternalEnhancerClockRate() {
        #if canImport(UIKit)
        let rate = (isPlaying && !isBuffering) ? Double(effectiveRate) : 0
        videoEnhancer.setExternalClockRate(rate)
        #endif
    }

    private func applyRateToBackend(_ rate: Float, isTransientHold: Bool = false) {
        let clamped = min(max(rate, 0.5), 3.0)
        let isLive = currentRequest?.isLive ?? false
        let rateChanged = lastBackendRate > 0 && abs(clamped - lastBackendRate) > 0.001
        lastBackendRate = clamped
        #if canImport(UIKit)
        // Smoothly pause/resume explicit interpolation during high-speed playback without flushing the display layer.
        videoEnhancer.setTransientBypass(clamped >= 1.45)
        if videoEnhancer.isInterpolationModeActive && !isTransientHold && rateChanged && clamped < 1.45 {
            videoEnhancer.notifyDiscontinuity()
        }
        #endif

        #if canImport(KSPlayer)
        ksOptions?.activePlaybackRate = clamped
        if !isTransientHold {
            let policy = PlaybackThermalPolicy.resolve(isLive: isLive, playbackRate: clamped)
            // KSMEPlayer: refill threshold after an underrun (read-ahead is maxBufferDuration).
            ksOptions?.preferredForwardBufferDuration = isLive ? policy.preferredForwardBufferDuration : policy.rebufferResumeDuration
            ksOptions?.maxBufferDuration = policy.maxBufferDuration
            if let av = ksLayer?.player as? KSAVPlayer {
                if av.player.automaticallyWaitsToMinimizeStalling == isLive {
                    av.player.automaticallyWaitsToMinimizeStalling = !isLive
                }
                Self.applyPitchAlgorithm(av.player.currentItem, rate: clamped)
                // AVPlayer: this value IS the read-ahead (pre-buffer) target.
                Self.applyForwardBuffer(av.player.currentItem, isLive ? policy.preferredForwardBufferDuration : policy.avForwardBufferDuration)
            }
        }
        // Apply rate once cleanly: during transient 2x hold, avoid double rate/playImmediately transitions
        // and avoid mutating buffer/audio-pitch properties so playback switches with zero frame hitch.
        if let av = ksLayer?.player as? KSAVPlayer {
            av.playbackRate = clamped
            if !isLive, isPlaying, av.player.timeControlStatus != .playing,
               let item = av.player.currentItem,
               Self.bufferedAhead(of: item) > 2.0 {
                av.player.playImmediately(atRate: clamped)
            }
        } else {
            ksLayer?.player.playbackRate = clamped
        }
        syncExternalEnhancerClockRate()
        #else
        if !isTransientHold {
            let policy = PlaybackThermalPolicy.resolve(isLive: isLive, playbackRate: clamped)
            if avPlayer?.automaticallyWaitsToMinimizeStalling == isLive {
                avPlayer?.automaticallyWaitsToMinimizeStalling = !isLive
            }
            Self.applyPitchAlgorithm(avPlayer?.currentItem, rate: clamped)
            Self.applyForwardBuffer(avPlayer?.currentItem, isLive ? policy.preferredForwardBufferDuration : policy.avForwardBufferDuration)
        }
        if isPlaying {
            if !isLive, avPlayer?.timeControlStatus != .playing,
               let item = avPlayer?.currentItem, Self.bufferedAhead(of: item) > 2.0 {
                avPlayer?.playImmediately(atRate: clamped)
            } else {
                avPlayer?.rate = clamped
            }
        }
        #endif
    }

    /// Reassigning the time-pitch algorithm on a playing item rebuilds the audio render chain (audible/visible
    /// hiccup); applyRateToBackend runs on every play()/speed change, so only touch it when it really changes.
    private static func applyPitchAlgorithm(_ item: AVPlayerItem?, rate: Float) {
        guard let item else { return }
        let wanted: AVAudioTimePitchAlgorithm = rate > 2.0 ? .spectral : .timeDomain
        if item.audioTimePitchAlgorithm != wanted {
            item.audioTimePitchAlgorithm = wanted
        }
    }

    private static func applyForwardBuffer(_ item: AVPlayerItem?, _ seconds: TimeInterval) {
        guard let item else { return }
        if abs(item.preferredForwardBufferDuration - seconds) > 0.5 {
            item.preferredForwardBufferDuration = seconds
        }
    }

    /// Seconds of media buffered contiguously ahead of the playhead.
    private static func bufferedAhead(of item: AVPlayerItem) -> Double {
        let now = item.currentTime().seconds
        guard now.isFinite else { return 0 }
        for value in item.loadedTimeRanges {
            let range = value.timeRangeValue
            let start = range.start.seconds
            let end = range.end.seconds
            if start.isFinite, end.isFinite, start <= now + 0.5, end >= now {
                return end - now
            }
        }
        return 0
    }

    // MARK: - Aspect Ratio & PiP

    public func setAspectMode(_ mode: VideoAspectMode) {
        aspectMode = mode
        applyAspectModeToBackend()
        showToast("画面比例：\(mode.rawValue)")
    }

    public func cycleAspectMode() {
        let all = VideoAspectMode.allCases
        guard let idx = all.firstIndex(of: aspectMode) else {
            setAspectMode(.fit)
            return
        }
        let next = all[(idx + 1) % all.count]
        setAspectMode(next)
    }

    private func applyAspectModeToBackend() {
        #if canImport(KSPlayer)
        guard let player = ksLayer?.player else { return }
        switch aspectMode {
        case .fit:
            player.contentMode = .scaleAspectFit
            player.view?.contentMode = .scaleAspectFit
        case .fill, .autoCrop:
            player.contentMode = .scaleAspectFill
            player.view?.contentMode = .scaleAspectFill
        case .ratio16x9, .ratio21x9:
            // Container frame in FullScreenPlayerView is locked to exact 16:9 / 21:9;
            // filling that frame corrects stretched/anamorphic streams and removes bars cleanly.
            player.contentMode = .scaleAspectFill
            player.view?.contentMode = .scaleAspectFill
        }
        player.view?.setNeedsLayout()
        #else
        switch aspectMode {
        case .fit:
            avPlayerLayer?.videoGravity = .resizeAspect
        case .fill, .autoCrop, .ratio16x9, .ratio21x9:
            avPlayerLayer?.videoGravity = .resizeAspectFill
        }
        #endif
    }

    public func togglePiP() {
        #if canImport(KSPlayer)
        guard let ksLayer else { return }
        ksLayer.isPipActive.toggle()
        isPiPActive = ksLayer.isPipActive
        #else
        guard let pip = avPipController, pip.isPictureInPicturePossible else {
            showToast("当前流暂不支持画中画")
            return
        }
        if pip.isPictureInPictureActive {
            pip.stopPictureInPicture()
        } else {
            pip.startPictureInPicture()
        }
        #endif
    }

    // MARK: - Track Switching (Audio & Subtitles)

    public func selectTrack(_ option: PlaybackTrackOption) {
        #if canImport(KSPlayer)
        guard let player = ksLayer?.player else { return }
        let mediaType: AVMediaType = option.kind == .audio ? .audio : .subtitle
        let tracks = player.tracks(mediaType: mediaType)
        if let matched = tracks.first(where: { $0.trackID == option.rawTrackID }) {
            selectKSPlayerTrack(matched, on: player)
            refreshTracks()
            showToast("已切换\(option.kind == .audio ? "音轨" : "字幕")：\(option.title)")
        }
        #else
        guard let item = avPlayer?.currentItem else { return }
        let characteristic: AVMediaCharacteristic = option.kind == .audio ? .audible : .legible
        if let group = item.asset.mediaSelectionGroup(forMediaCharacteristic: characteristic) {
            let idx = Int(option.rawTrackID)
            if group.options.indices.contains(idx) {
                item.select(group.options[idx], in: group)
                refreshTracks()
                showToast("已切换\(option.kind == .audio ? "音轨" : "字幕")：\(option.title)")
            }
        }
        #endif
    }

    public func disableSubtitles() {
        #if canImport(KSPlayer)
        guard let player = ksLayer?.player else { return }
        for track in player.tracks(mediaType: .subtitle) {
            track.isEnabled = false
        }
        refreshTracks()
        showToast("已关闭内封字幕")
        #else
        guard let item = avPlayer?.currentItem,
              let group = item.asset.mediaSelectionGroup(forMediaCharacteristic: .legible) else { return }
        item.select(nil, in: group)
        refreshTracks()
        showToast("已关闭内封字幕")
        #endif
    }

    public func showToast(_ message: String) {
        toastDismissTask?.cancel()
        withAnimation(KinoTheme.Motion.standard) {
            toastBanner = message
        }
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_100_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(KinoTheme.Motion.standard) {
                self?.toastBanner = nil
            }
        }
    }

    // MARK: - Surface Hosting View

    #if canImport(UIKit)
    public func makeHostVideoView() -> UIView {
        #if canImport(KSPlayer)
        if let view = ksLayer?.player.view {
            view.backgroundColor = .black
            return view
        }
        #endif

        let container = AVPlayerContainerView()
        container.backgroundColor = .black
        if let avPlayer {
            container.playerLayer.player = avPlayer
            container.playerLayer.videoGravity = (aspectMode == .fill || aspectMode == .autoCrop) ? .resizeAspectFill : .resizeAspect
            avPlayerLayer = container.playerLayer
            videoEnhancer.setPlayerLayer(container.playerLayer)
            attachAVPiPController(to: container.playerLayer)
        }
        return container
    }
    #endif

    // MARK: - KSPlayer Backend Implementation

    #if canImport(KSPlayer)
    private func loadWithKSPlayer(request: PlaybackMediaRequest) {
        // Apply Lgerkino thermal-safe, rate-aware dynamic buffer limits & VideoToolbox HW decode priority.
        let thermalPolicy = PlaybackThermalPolicy.resolve(isLive: request.isLive, playbackRate: playbackRate)
        KSOptions.hardwareDecode = thermalPolicy.preferHardwareDecode
        KSOptions.preferredForwardBufferDuration = request.isLive
            ? thermalPolicy.preferredForwardBufferDuration
            : thermalPolicy.rebufferResumeDuration
        KSOptions.maxBufferDuration = thermalPolicy.maxBufferDuration
        KSOptions.canStartPictureInPictureAutomaticallyFromInline = autoEnterPiP
        // At 1x, let KSPlayer pace its display link to the source frame rate (24fps -> 48/120Hz even cadence
        // instead of uneven 3:2 pulldown at 60Hz, which reads as extra stutter in pans). Only free-run it for
        // other speeds. Applied per load; a speed change mid-episode takes effect from the next episode.
        KSOptions.preferredFrame = true // display-link range now follows fps x playback rate (vendored KSPlayer)
        // Use AVAudioEngine + AVAudioUnitTimePitch for zero-glitch continuous pitch-preserving variable speed in KSMEPlayer
        KSOptions.audioPlayerType = AudioEnginePlayer.self

        let effectiveEngine = PlaybackEngineRouter.resolveEffectiveEngine(
            url: request.url,
            headers: request.headers,
            routeName: request.vodContext?.routeName ?? request.subtitle,
            preference: request.preferredEngine
        )

        switch effectiveEngine {
        case .auto:
            KSOptions.firstPlayerType = KSAVPlayer.self
            KSOptions.secondPlayerType = KSMEPlayer.self
            activeEngineLabel = "AVPlayer"
        case .avPlayer:
            KSOptions.firstPlayerType = KSAVPlayer.self
            KSOptions.secondPlayerType = nil
            activeEngineLabel = "AVPlayer"
        case .ffmpeg:
            KSOptions.firstPlayerType = KSMEPlayer.self
            KSOptions.secondPlayerType = KSAVPlayer.self
            activeEngineLabel = "FFmpeg"
        }

        let options = LgerkinoKSOptions()
        options.activePlaybackRate = playbackRate
        options.hardwareDecode = thermalPolicy.preferHardwareDecode
        let hostLower = (request.url.host ?? "").lowercased()
        let isLocalLoopbackProxy = hostLower == "127.0.0.1" || hostLower == "localhost"
        let isAcceleratedCloud = isLocalLoopbackProxy && request.url.path.lowercased().hasPrefix("/cloud/")
        // Fast first-frame startup: keep resume threshold compact (2.5-3.0s) while decoupling
        // AVPlayerItem's background read-ahead depth (30-60s) via `avForwardBufferTarget`.
        options.preferredForwardBufferDuration = request.isLive
            ? thermalPolicy.preferredForwardBufferDuration
            : (isAcceleratedCloud ? 2.5 : thermalPolicy.rebufferResumeDuration)
        options.avForwardBufferTarget = request.isLive
            ? thermalPolicy.preferredForwardBufferDuration
            : thermalPolicy.avForwardBufferDuration
        options.maxBufferDuration = thermalPolicy.maxBufferDuration
        options.canStartPictureInPictureAutomaticallyFromInline = autoEnterPiP
        options.startPlayTime = request.startTime
        options.startPlayRate = playbackRate
        // Disable KSPlayerLayer's own MPRemoteCommandCenter registration so it never double-fires
        // or wipes out Music/PlayerCoordinator remote targets on deinit.
        options.registerRemoteControll = false
        // Fast keyframe-aligned seek for FFmpeg (eliminates multi-second decode freeze on every scrub!);
        // native AVPlayer handles accurate seek in hardware instantaneously.
        options.isAccurateSeek = (effectiveEngine != .ffmpeg)
        options.isSecondOpen = true
        options.nobuffer = request.isLive

        // Production-grade FFmpeg network resilience & fast startup probing
        let isCloudCDN = hostLower.contains("quark.cn")
            || hostLower.contains("uc.cn")
            || hostLower.contains("baidu.com")
            || hostLower.contains("baidupcs.com")
            || hostLower.contains("alipan.com")
            || hostLower.contains("aliyundrive.com")
            || hostLower.contains("115cdn.net")
            || hostLower.contains("123pan.")

        options.formatContextOptions["reconnect"] = 1
        options.formatContextOptions["reconnect_streamed"] = 1
        options.formatContextOptions["reconnect_delay_max"] = 3
        options.formatContextOptions["reconnect_on_network_error"] = 1
        options.formatContextOptions["reconnect_on_http_error"] = "4xx,5xx"
        options.formatContextOptions["rw_timeout"] = 10_000_000
        if !request.isLive {
            options.formatContextOptions["seekable"] = 1
            options.formatContextOptions["probesize"] = isAcceleratedCloud ? 1_048_576 : 2_097_152
            options.formatContextOptions["analyzeduration"] = isAcceleratedCloud ? 1_000_000 : 1_500_000
        }
        // Keep-alive socket reuse in FFmpeg http.c stalls frequently on live streams, cloud CDNs & loopback proxies
        if !request.isLive && !isCloudCDN && !isLocalLoopbackProxy {
            options.formatContextOptions["multiple_requests"] = 1
            options.formatContextOptions["http_persistent"] = 1
        }
        if !isLocalLoopbackProxy && !request.headers.isEmpty {
            var extraHeaders: [String: String] = [:]
            var cookieHeaderValue: String?
            var userAgentValue: String?

            for (k, v) in request.headers {
                let lower = k.lowercased()
                if lower == "user-agent" {
                    userAgentValue = v
                } else if lower == "cookie" {
                    cookieHeaderValue = v
                } else {
                    // Pass Referer / Origin / Authorization via appendHeader so BOTH AVPlayer and FFmpeg
                    // receive clean headers (avoids KSPlayer 2.3.4's `options.referer` double-prefix issue).
                    extraHeaders[k] = v
                }
            }

            if let ua = userAgentValue, !ua.isEmpty {
                options.userAgent = ua
                // Also propagate User-Agent to AVURLAsset HTTP headers so KSAVPlayer doesn't send default CoreMedia UA
                var avHeaders = options.avOptions["AVURLAssetHTTPHeaderFieldsKey"] as? [String: String] ?? [:]
                avHeaders["User-Agent"] = ua
                options.avOptions["AVURLAssetHTTPHeaderFieldsKey"] = avHeaders
            }

            if let rawCookie = cookieHeaderValue, !rawCookie.isEmpty {
                let parsedCookies = PlaybackEngineRouter.parseHTTPCookies(from: rawCookie, for: request.url)
                if !parsedCookies.isEmpty {
                    options.setCookie(parsedCookies)
                } else {
                    extraHeaders["Cookie"] = rawCookie
                }
            }

            if !extraHeaders.isEmpty {
                options.appendHeader(extraHeaders)
            }
        }
        if request.url.isFileURL && request.url.pathExtension.lowercased() == "mpd" {
            // Required by FFmpeg dash demuxer when opening a local `.mpd` manifest referencing remote `https://` `.m4s` segments
            options.formatContextOptions["protocol_whitelist"] = "file,http,https,tcp,tls,crypto,async,cache,data,httpproxy"
            options.formatContextOptions["allowed_extensions"] = "ALL"
        }

        #if canImport(UIKit)
        // FFmpeg engine frame tap -> 60fps interpolation / enhancement surface
        options.videoFrameTap = { [weak self, weak options] buffer, time, _ in
            MainActor.assumeIsolated {
                guard let self, let options else { return false }
                return self.handleKSFrame(buffer, time: time, options: options)
            }
        }
        #endif
        let heartbeat = videoHeartbeat
        heartbeat.overlayOwnsFrames = false
        options.videoFrameRendered = { _ in
            if !heartbeat.overlayOwnsFrames { heartbeat.beat() }
        }
        #if canImport(UIKit)
        videoEnhancer.setFramePresentedHandler { heartbeat.beat() }
        #endif
        self.ksOptions = options
        let layer = KSPlayerLayer(url: request.url, isAutoPlay: wantsPlayback, options: options, delegate: self)
        layer.player.allowsExternalPlayback = true
        layer.player.usesExternalPlaybackWhileExternalScreenIsActive = true
        if let av = layer.player as? KSAVPlayer {
            av.player.automaticallyWaitsToMinimizeStalling = !request.isLive
            av.player.currentItem?.audioTimePitchAlgorithm = playbackRate > 2.0 ? .spectral : .timeDomain
        }
        self.ksLayer = layer
        if !wantsPlayback { layer.prepareToPlay() }
        self.applyAspectModeToBackend()
        self.isPiPPossible = AVPictureInPictureController.isPictureInPictureSupported()
    }

    private func selectKSPlayerTrack<T: MediaPlayerTrack>(_ track: T, on player: any MediaPlayerProtocol) {
        player.select(track: track)
    }
    #endif

    // MARK: - Native AVPlayer Fallback Implementation

    private func loadWithNativeAVPlayer(request: PlaybackMediaRequest) {
        let isLocalLoopbackProxy = request.url.host == "127.0.0.1" || request.url.host == "localhost"
        let assetOptions: [String: Any] = (isLocalLoopbackProxy || request.headers.isEmpty)
            ? [:]
            : ["AVURLAssetHTTPHeaderFieldsKey": request.headers]
        let thermalPolicy = PlaybackThermalPolicy.resolve(isLive: request.isLive, playbackRate: playbackRate)
        let asset = AVURLAsset(url: request.url, options: assetOptions)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = request.isLive
            ? thermalPolicy.preferredForwardBufferDuration
            : thermalPolicy.avForwardBufferDuration
        item.audioTimePitchAlgorithm = playbackRate > 2.0 ? .spectral : .timeDomain

        let player = AVPlayer(playerItem: item)
        player.automaticallyWaitsToMinimizeStalling = !request.isLive
        player.allowsExternalPlayback = true
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
        self.avPlayer = player

        avStatusObservation = item.observe(\.status, options: [.new]) { [weak self] observed, _ in
            Task { @MainActor in
                guard let self else { return }
                switch observed.status {
                case .readyToPlay:
                    self.isBuffering = false
                    self.bufferingSpeedText = nil
                    self.activeEngineLabel = "AVPlayer"
                    let dur = observed.duration.seconds
                    if dur.isFinite && dur > 0 {
                        self.duration = dur
                        self.timelineState.duration = dur
                    }
                    if request.startTime > 0 {
                        self.seek(to: request.startTime, autoPlay: self.wantsPlayback)
                    } else if !request.isLive && request.introSkipSeconds > 0 && !self.didApplyIntroSkip {
                        self.didApplyIntroSkip = true
                        self.seek(to: request.introSkipSeconds, autoPlay: self.wantsPlayback)
                        self.showToast("已自动跳过片头 (\(Int(request.introSkipSeconds))s)")
                    } else if self.wantsPlayback {
                        self.play()
                    }
                    self.refreshTracks()
                    self.sampleTelemetry(force: true)
                case .failed:
                    if self.currentRequest?.isLive == true, self.attemptAngelLiveRecovery(reason: "av-failed") {
                        return
                    }
                    if self.currentRequest?.bilibiliContext != nil,
                       !self.didAttemptBiliMP4Fallback,
                       self.bilibiliFallbackResolver != nil {
                        self.retryWithBilibiliMP4Fallback()
                        return
                    }
                    self.isBuffering = false
                    self.errorMessage = observed.error?.localizedDescription ?? "无法加载该视频流"
                default:
                    break
                }
            }
        }

        avTimeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] observed, _ in
            Task { @MainActor in
                guard let self else { return }
                switch observed.timeControlStatus {
                case .playing:
                    self.isPlaying = true
                    self.isBuffering = false
                    self.noteStallEnded()
                case .waitingToPlayAtSpecifiedRate:
                    self.isBuffering = true
                    self.noteStallBegan()
                case .paused:
                    self.isPlaying = false
                @unknown default:
                    break
                }
            }
        }

        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        avTimeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                let sec = time.seconds
                if sec.isFinite {
                    self.evaluateResume(at: sec)
                    self.currentTime = sec
                    self.timelineState.currentTime = sec
                    self.emitProgressCheckpoint(force: false)
                    self.evaluateAutoOutroSkip(currentTime: sec)
                }
                if let range = self.avPlayer?.currentItem?.loadedTimeRanges.first?.timeRangeValue {
                    let end = CMTimeGetSeconds(CMTimeAdd(range.start, range.duration))
                    if end.isFinite {
                        self.bufferedTime = end
                        self.timelineState.bufferedTime = end
                    }
                }
            }
        }
    }

    private func attachAVPiPController(to layer: AVPlayerLayer) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            isPiPPossible = false
            return
        }
        let pip = AVPictureInPictureController(playerLayer: layer)
        pip?.delegate = self
        pip?.canStartPictureInPictureAutomaticallyFromInline = autoEnterPiP
        avPipController = pip
        isPiPPossible = true
    }

    private func teardownCurrentBackend() {
        #if canImport(UIKit)
        videoEnhancer.detach()
        #endif
        #if canImport(KSPlayer)
        ksLayer?.delegate = nil
        ksLayer?.stop()
        ksLayer = nil
        ksOptions = nil
        #endif

        if let observer = avTimeObserver {
            avPlayer?.removeTimeObserver(observer)
            avTimeObserver = nil
        }
        avStatusObservation?.invalidate()
        avStatusObservation = nil
        avTimeControlObservation?.invalidate()
        avTimeControlObservation = nil
        avPipController?.delegate = nil
        avPipController = nil
        avPlayer?.pause()
        avPlayer = nil
        avPlayerLayer = nil
        isPiPActive = false
    }

    // MARK: - Tracks & Live Telemetry Sampling

    private func refreshTracks() {
        #if canImport(KSPlayer)
        guard let player = ksLayer?.player else { return }
        audioTracks = player.tracks(mediaType: .audio).map { track in
            PlaybackTrackOption(
                id: "audio-\(track.trackID)",
                rawTrackID: track.trackID,
                kind: .audio,
                title: track.name.isEmpty ? (track.languageCode ?? "音轨 #\(track.trackID)") : track.name,
                language: track.languageCode,
                isSelected: track.isEnabled
            )
        }
        subtitleTracks = player.tracks(mediaType: .subtitle).map { track in
            PlaybackTrackOption(
                id: "sub-\(track.trackID)",
                rawTrackID: track.trackID,
                kind: .subtitle,
                title: track.name.isEmpty ? (track.languageCode ?? "字幕 #\(track.trackID)") : track.name,
                language: track.languageCode,
                isSelected: track.isEnabled
            )
        }
        #else
        guard let item = avPlayer?.currentItem else { return }
        if let group = item.asset.mediaSelectionGroup(forMediaCharacteristic: .audible) {
            let selected = item.currentMediaSelection.selectedMediaOption(in: group)
            audioTracks = group.options.enumerated().map { idx, opt in
                PlaybackTrackOption(
                    id: "audio-\(idx)",
                    rawTrackID: Int32(idx),
                    kind: .audio,
                    title: opt.displayName,
                    language: opt.locale?.identifier,
                    isSelected: opt == selected
                )
            }
        }
        if let group = item.asset.mediaSelectionGroup(forMediaCharacteristic: .legible) {
            let selected = item.currentMediaSelection.selectedMediaOption(in: group)
            subtitleTracks = group.options.enumerated().map { idx, opt in
                PlaybackTrackOption(
                    id: "sub-\(idx)",
                    rawTrackID: Int32(idx),
                    kind: .subtitle,
                    title: opt.displayName,
                    language: opt.locale?.identifier,
                    isSelected: opt == selected
                )
            }
        }
        #endif
    }

    // MARK: - Stall Diagnostics

    private func noteStallBegan() {
        guard stallStartedAt == nil, currentRequest?.isLive == false else { return }
        let now = CACurrentMediaTime()
        guard currentTime > 1.0, now - lastSeekRequestAt > 2.0 else { return }
        stallStartedAt = now
        stallCount += 1
        sampleTelemetry(force: true)

        var parts: [String] = ["卡顿#\(stallCount)", activeEngineLabel == "AVPlayer" ? "AV" : "FF", String(format: "%.2gx", effectiveRate)]
        var reason = ""
        #if canImport(KSPlayer)
        if let player = ksLayer?.player {
            let ahead = player.playableTime - player.currentPlaybackTime
            if ahead.isFinite {
                parts.append(String(format: "前方%.1fs", max(0, ahead)))
            }
            if let av = (player as? KSAVPlayer)?.player {
                reason = Self.waitingReasonText(av)
            }
        }
        #else
        if let av = avPlayer, let item = av.currentItem {
            parts.append(String(format: "前方%.1fs", Self.bufferedAhead(of: item)))
            reason = Self.waitingReasonText(av)
        }
        #endif
        let m = metrics
        if !m.downloadSpeedText.isEmpty { parts.append("下载\(m.downloadSpeedText)") }
        if !m.bitrateMbpsText.isEmpty { parts.append("码率\(m.bitrateMbpsText)") }
        if !reason.isEmpty { parts.append(reason) }
        if Self.isAcceleratedCloudURL(currentRequest?.url) {
            parts.append("加速读\(CloudStreamAcceleratorServer.shared.activeReaderCount)")
        }
        stallSnapshot = parts.joined(separator: " ")
        publishStallSummary(stallSnapshot + " …")
    }

    private func noteStallEnded() {
        guard let started = stallStartedAt else { return }
        stallStartedAt = nil
        let lasted = CACurrentMediaTime() - started
        publishStallSummary(stallSnapshot + String(format: " 持续%.1fs", lasted))
    }

    private func publishStallSummary(_ text: String) {
        var next = metrics
        next.stallSummary = text
        if metrics != next {
            metrics = next
        }
    }

    private static func isAcceleratedCloudURL(_ url: URL?) -> Bool {
        guard let url else { return false }
        let host = (url.host ?? "").lowercased()
        return (host == "127.0.0.1" || host == "localhost") && url.path.lowercased().hasPrefix("/cloud/")
    }

    private static func waitingReasonText(_ player: AVPlayer) -> String {
        guard player.timeControlStatus == .waitingToPlayAtSpecifiedRate,
              let reason = player.reasonForWaitingToPlay else { return "" }
        switch reason {
        case .toMinimizeStalls: return "AV判定缓冲不足"
        case .evaluatingBufferingRate: return "AV评估网速"
        case .noItemToPlay: return "无可播项"
        default: return reason.rawValue
        }
    }

    private func startTelemetryTimer() {
        telemetryTimer?.invalidate()
        telemetryTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.sampleTelemetry()
            }
        }
    }

    private var isRenderingSmoothVideo: Bool {
        #if canImport(UIKit)
        return enhancementConfig.smoothMotion60FPS && isPlaying && !isBuffering && !isPiPActive
            && videoEnhancer.isPresenting && videoEnhancer.status.isSmoothing
        #else
        return false
        #endif
    }

    private func sampleTelemetry(force: Bool = false) {
        ProMotionDisplayPacer.shared.setPlaybackState(
            active: currentRequest != nil,
            interpolating60FPS: isRenderingSmoothVideo
        )
        // Update lightweight buffering speed readout only while actively buffering
        if isBuffering {
            let bps = CloudStreamAcceleratorServer.shared.currentThroughputBytesPerSec
            if bps > 16_384 {
                let mbps = bps / (1024 * 1024)
                let label = mbps >= 1.0 ? String(format: "%.1f MB/s", mbps) : String(format: "%.0f KB/s", bps / 1024)
                if bufferingSpeedText != label { bufferingSpeedText = label }
            } else if bufferingSpeedText != nil {
                bufferingSpeedText = nil
            }
        } else if bufferingSpeedText != nil {
            bufferingSpeedText = nil
        }

        // Skip heavy 1Hz @Published metrics churn when telemetry card is hidden
        guard force || isTelemetryActive else { return }

        var next = metrics
        #if canImport(UIKit)
        next.displayMaxFPS = UIScreen.main.maximumFramesPerSecond
        next.displayActualHz = ProMotionDisplayPacer.shared.measuredHz
        #endif

        #if canImport(KSPlayer)
        if let player = ksLayer?.player {
            let size = player.naturalSize
            if size.width > 0 && size.height > 0 {
                next.resolution = "\(Int(size.width))×\(Int(size.height))"
            }
            next.sourceFPS = Double(player.nominalFrameRate)
            next.bufferDuration = max(0, player.playableTime - player.currentPlaybackTime)
            next.engineName = String(describing: type(of: player))
            next.hwDecodeLabel = isUsingCloudAccelerator ? "6x 加速 · 硬解" : "VideoToolbox"
            let avTracksAsset = (player as? KSAVPlayer)?.player.currentItem?.asset
            if let audioTrack = player.tracks(mediaType: .audio).first(where: \.isEnabled),
               !Self.isPlaceholderTrackName(audioTrack.name) {
                next.audioCodec = audioTrack.name
            } else if let codec = Self.codecName(of: avTracksAsset, mediaType: .audio) {
                next.audioCodec = codec
            }

            if let info = player.dynamicInfo {
                let totalBps = info.videoBitrate + info.audioBitrate
                if totalBps > 0 {
                    next.bitrateKbps = totalBps / 1000
                }
                next.droppedFrames = Int(info.droppedVideoFrameCount)
            }
            if let videoTrack = player.tracks(mediaType: .video).first(where: \.isEnabled) {
                // Track "names" are often just the language ("und"), which showed up as UND in the HUD.
                if !Self.isPlaceholderTrackName(videoTrack.name) {
                    next.videoCodec = videoTrack.name
                } else {
                    next.videoCodec = Self.codecName(of: avTracksAsset, mediaType: .video) ?? "—"
                }
                if videoTrack.dovi != nil {
                    next.hdrTag = "Dolby Vision"
                } else if videoTrack.bitDepth >= 10 {
                    next.hdrTag = "HDR10"
                } else {
                    next.hdrTag = "SDR"
                }
            }
        }
        #else
        if let item = avPlayer?.currentItem {
            let size = item.presentationSize
            if size.width > 0 && size.height > 0 {
                next.resolution = "\(Int(size.width))×\(Int(size.height))"
            }
            next.bufferDuration = max(0, bufferedTime - currentTime)
            next.engineName = "AVPlayer"
            next.hwDecodeLabel = "VideoToolbox"
            if let event = item.accessLog()?.events.last {
                if event.indicatedBitrate > 0 {
                    next.bitrateKbps = Int(event.indicatedBitrate / 1000)
                }
                next.droppedFrames = event.numberOfDroppedVideoFrames
            }
            if let audioTrack = item.asset.tracks(withMediaType: .audio).first,
               let format = audioTrack.formatDescriptions.first,
               let description = format as? CMFormatDescription {
                next.audioCodec = Self.fourCC(CMFormatDescriptionGetMediaSubType(description))
                if let description = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee {
                    next.audioSampleRateHz = Int(description.mSampleRate.rounded())
                    next.audioChannels = Int(description.mChannelsPerFrame)
                }
            }
        }
        #endif

        let throughput = CloudStreamAcceleratorServer.shared.currentThroughputBytesPerSec
        if throughput > 0 {
            next.downloadSpeedBytesPerSec = throughput
        }

        #if canImport(UIKit)
        let enh = videoEnhancer.status
        next.enhancementTag = videoEnhancer.isPresenting ? enh.backendTag : ""
        if next.sourceFPS < 0.5 && enh.sourceFPS > 0.5 {
            next.sourceFPS = enh.sourceFPS
        }
        // Only interpolation changes the frame rate; pure cinema enhancement preserves native source FPS.
        next.outputFPS = (isRenderingSmoothVideo && enh.outputFPS > 0.5) ? enh.outputFPS : next.sourceFPS
        if videoEnhancer.isPresenting && enh.isConvertingHDR {
            next.hdrTag = "HLG HDR"
        }
        #endif

        if metrics != next {
            metrics = next
        }
    }

    private func probeMediaFileSize(_ request: PlaybackMediaRequest) {
        guard !request.isLive,
              let scheme = request.url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return
        }
        let gen = activeLoadGeneration
        fileSizeProbeTask = Task { [weak self] in
            var head = URLRequest(url: request.url, timeoutInterval: 8)
            head.httpMethod = "HEAD"
            for (key, value) in request.headers {
                head.setValue(value, forHTTPHeaderField: key)
            }
            do {
                let (_, response) = try await URLSession.shared.data(for: head)
                guard !Task.isCancelled,
                      let length = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Length"),
                      let bytes = Int64(length),
                      bytes > 0 else {
                    return
                }
                await MainActor.run {
                    guard let self, self.activeLoadGeneration == gen else { return }
                    var next = self.metrics
                    next.fileSizeBytes = bytes
                    self.metrics = next
                }
            } catch {
                // Size is optional metadata; unsupported HEAD endpoints should
                // never surface as playback errors.
            }
        }
    }

    private static func isPlaceholderTrackName(_ name: String) -> Bool {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if t.isEmpty || t == "und" || t == "unknown" || t == "default" { return true }
        return t.count <= 3 && t.allSatisfy { $0.isLetter }
    }

    private static func codecName(of asset: AVAsset?, mediaType: AVMediaType) -> String? {
        guard let asset,
              let track = asset.tracks(withMediaType: mediaType).first,
              let first = track.formatDescriptions.first else { return nil }
        let description = first as! CMFormatDescription
        switch fourCC(CMFormatDescriptionGetMediaSubType(description)) {
        case "AVC1", "AVC3": return "H.264"
        case "HVC1", "HEV1": return "HEVC"
        case "DVH1", "DVHE": return "HEVC Dolby Vision"
        case "AV01": return "AV1"
        case "VP09": return "VP9"
        case "AAC", "MP4A": return "AAC"
        case "AC-3": return "AC3"
        case "EC-3": return "E-AC3"
        case "FLAC": return "FLAC"
        case "OPUS": return "Opus"
        case "": return nil
        case let other: return other
        }
    }

    private static func fourCC(_ code: FourCharCode) -> String {
        let bytes: [UInt8] = [
            UInt8((code >> 24) & 0xff),
            UInt8((code >> 16) & 0xff),
            UInt8((code >> 8) & 0xff),
            UInt8(code & 0xff)
        ]
        return String(bytes: bytes, encoding: .ascii)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased() ?? ""
    }

    // MARK: - Audio Session & Now Playing

    private func configureAudioSession() {
        #if canImport(UIKit)
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback, options: [.allowAirPlay])
            try session.setActive(true)
        } catch {
            // Non-fatal in simulator environments
        }
        #endif
    }

    private func registerRemoteCommands() {
        guard !didRegisterRemoteCommands else { return }
        didRegisterRemoteCommands = true

        let center = MPRemoteCommandCenter.shared()
        var tokens: [(MPRemoteCommand, Any)] = []

        center.playCommand.isEnabled = true
        tokens.append((center.playCommand, center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.play() }
            return .success
        }))
        center.pauseCommand.isEnabled = true
        tokens.append((center.pauseCommand, center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }))
        center.togglePlayPauseCommand.isEnabled = true
        tokens.append((center.togglePlayPauseCommand, center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }))
        center.skipForwardCommand.isEnabled = true
        center.skipForwardCommand.preferredIntervals = [15]
        tokens.append((center.skipForwardCommand, center.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.seekBy(delta: 15) }
            return .success
        }))
        center.skipBackwardCommand.isEnabled = true
        center.skipBackwardCommand.preferredIntervals = [15]
        tokens.append((center.skipBackwardCommand, center.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.seekBy(delta: -15) }
            return .success
        }))
        center.changePlaybackPositionCommand.isEnabled = true
        tokens.append((center.changePlaybackPositionCommand, center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            Task { @MainActor in self?.seek(to: posEvent.positionTime) }
            return .success
        }))
        remoteCommandTargets = tokens
    }

    private func unregisterRemoteCommands() {
        for (cmd, token) in remoteCommandTargets {
            cmd.removeTarget(token)
        }
        remoteCommandTargets.removeAll()
        didRegisterRemoteCommands = false
    }

    private func updateNowPlayingInfo() {
        guard let req = currentRequest else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: req.title,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? effectiveRate : 0.0,
            MPNowPlayingInfoPropertyIsLiveStream: req.isLive
        ]
        if let subtitle = req.subtitle {
            info[MPMediaItemPropertyArtist] = subtitle
        }
        if duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func clearNowPlayingInfo() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func updatedBilibiliContext(from existing: BiliPlaybackContext?, episode: PlaybackEpisode) -> BiliPlaybackContext? {
        guard let existing,
              let token = episode.rawPlayToken,
              token.hasPrefix("bili::") else { return existing }
        let parts = token.components(separatedBy: "::")
        guard parts.count >= 6 else { return existing }
        let aid = Int64(parts[2]) ?? existing.aid
        let bvid = parts[3].isEmpty ? existing.bvid : parts[3]
        let cid = Int64(parts[4]) ?? existing.cid
        let epIdVal = Int64(parts[5]) ?? 0
        return BiliPlaybackContext(
            aid: aid,
            bvid: bvid,
            cid: cid,
            epId: epIdVal > 0 ? epIdVal : nil,
            isBangumi: parts[1] == "pgc",
            durationSeconds: existing.durationSeconds,
            qualityOptions: existing.qualityOptions,
            activeQn: existing.activeQn,
            audioOptions: existing.audioOptions,
            activeAudioId: existing.activeAudioId,
            isDASH: existing.isDASH
        )
    }
}

// MARK: - KSPlayerLayerDelegate

#if canImport(KSPlayer)
extension PlayerCoordinator: KSPlayerLayerDelegate {
    public func player(layer: KSPlayerLayer, state: KSPlayerState) {
        switch state {
        case .preparing:
            isBuffering = true
        case .buffering:
            isBuffering = true
            noteStallBegan()
            armAngelLiveStallWatchdog()
            armVodStallWatchdog()
        case .readyToPlay:
            noteStallEnded()
            disarmAngelLiveStallWatchdog()
            isBuffering = false
            bufferingSpeedText = nil
            duration = layer.player.duration
            timelineState.duration = layer.player.duration
            activeEngineLabel = (layer.player is KSAVPlayer) ? "AVPlayer" : "FFmpeg"
            applyAspectModeToBackend()
            applyRateToBackend(effectiveRate)
            syncVideoEnhancerAttachment()
            refreshTracks()
            sampleTelemetry(force: true)
            surfaceRevision &+= 1
            if let target = resumeTarget, !resumeConfirmed {
                let now = layer.player.currentPlaybackTime
                // Capped: an engine that keeps ignoring the resume seek must not be re-seeked forever.
                if (!now.isFinite || abs(now - target) > 3) && resumeRetryCount < 2 {
                    resumeRetryCount += 1
                    seek(to: target, autoPlay: wantsPlayback)
                } else {
                    resumeConfirmed = true
                    resumeTarget = nil
                }
            }
            if let req = currentRequest,
               !req.isLive,
               req.startTime < 1.0,
               req.introSkipSeconds > 0,
               !didApplyIntroSkip {
                didApplyIntroSkip = true
                seek(to: req.introSkipSeconds, autoPlay: wantsPlayback)
                showToast("已自动跳过片头 (\(Int(req.introSkipSeconds))s)")
            }
            updateNowPlayingInfo()
        case .bufferFinished:
            noteStallEnded()
            disarmAngelLiveStallWatchdog()
            guard wantsPlayback else {
                if layer.player.isPlaying { layer.pause() }
                isBuffering = false
                isPlaying = false
                return
            }
            if didReachFirstFrame || layer.player is KSAVPlayer || videoHeartbeat.lastBeat > 0
                || layer.player.tracks(mediaType: .video).isEmpty {
                markVodFirstFrame()
            }
            isBuffering = false
            isPlaying = true
            applyAspectModeToBackend()
            if let av = layer.player as? KSAVPlayer {
                Self.applyPitchAlgorithm(av.player.currentItem, rate: effectiveRate)
                // Re-assert the real read-ahead target in case KSAVPlayer re-applied its own (short) options value
                // to the item after a seek / item replacement.
                let isLive = currentRequest?.isLive ?? false
                if !isLive {
                    let policy = PlaybackThermalPolicy.resolve(isLive: false, playbackRate: effectiveRate)
                    Self.applyForwardBuffer(av.player.currentItem, policy.avForwardBufferDuration)
                }
            }
            updateNowPlayingInfo()
        case .paused:
            isPlaying = false
            updateNowPlayingInfo()
        case .playedToTheEnd:
            isPlaying = false
            _ = playNextEpisodeIfAvailable()
        case .error:
            isBuffering = false
            isPlaying = false
        case .initialized:
            break
        }
        syncExternalEnhancerClockRate()
    }

    /// FFmpeg engine frame tap (main thread). Returns true when the enhancement surface presents the frame.
    fileprivate func handleKSFrame(_ buffer: CVPixelBuffer, time: CMTime, options: LgerkinoKSOptions) -> Bool {
        #if canImport(UIKit)
        let rate = (isPlaying && !isBuffering) ? Double(effectiveRate) : 0
        let presenting = videoEnhancer.ingestExternalFrame(
            buffer,
            time: time,
            clockNow: options.currentClockSeconds(),
            rate: rate
        )
        videoHeartbeat.overlayOwnsFrames = presenting
        // Only shift FFmpeg clock lead when frame interpolation is actively enabled.
        // Pure cinema enhancement processes each frame in-place with zero A/V sync offset.
        options.interpolationLead = (presenting && videoEnhancer.isInterpolationModeActive) ? 0.14 : 0
        return presenting
        #else
        return false
        #endif
    }

    public func player(layer: KSPlayerLayer, currentTime: TimeInterval, totalTime: TimeInterval) {
        guard layer === ksLayer else { return }
        if !didReachFirstFrame, videoHeartbeat.lastBeat > 0 { markVodFirstFrame() }
        evaluateResume(at: currentTime)
        healStaleTransportFlags(layer: layer, mediaTime: currentTime)
        evaluateVideoFreeze(layer: layer, mediaTime: currentTime)
        if abs(currentTime - self.currentTime) >= 0.2 || currentTime < self.currentTime {
            self.currentTime = currentTime
            self.timelineState.currentTime = currentTime
        }
        if totalTime.isFinite && totalTime > 0 && abs(totalTime - self.duration) >= 0.5 {
            self.duration = totalTime
            self.timelineState.duration = totalTime
        }
        let playable = layer.player.playableTime
        if playable.isFinite && abs(playable - self.bufferedTime) >= 0.5 {
            self.bufferedTime = playable
            self.timelineState.bufferedTime = playable
        }
        if self.isPiPActive != layer.isPipActive {
            self.isPiPActive = layer.isPipActive
            #if canImport(UIKit)
            self.videoEnhancer.setSuspended(layer.isPipActive)
            #endif
        }

        emitProgressCheckpoint(force: false)
        evaluateAutoOutroSkip(currentTime: currentTime)
    }

    // MARK: Stale Transport Flags

    /// After a swipe/scrub seek KSPlayer sometimes resumes without emitting `.bufferFinished`; `isBuffering`
    /// stayed true / `isPlaying` false although audio and the clock run. Everything keyed off those flags
    /// (overlay clock, watchdog, HUD spinner) then misbehaved until a manual pause/+10s.
    private func healStaleTransportFlags(layer: KSPlayerLayer, mediaTime: TimeInterval) {
        defer { lastTickMediaTime = mediaTime }
        guard layer.player.isPlaying,
              mediaTime.isFinite,
              lastTickMediaTime >= 0,
              mediaTime - lastTickMediaTime > 0.03,
              mediaTime - lastTickMediaTime < 2,
              isBuffering || !isPlaying else {
            staleFlagTicks = 0
            return
        }
        staleFlagTicks += 1
        guard staleFlagTicks >= 3 else { return }
        staleFlagTicks = 0
        noteStallEnded()
        isBuffering = false
        isPlaying = true
        bufferingSpeedText = nil
        syncExternalEnhancerClockRate()
        updateNowPlayingInfo()
    }

    // MARK: Frozen-Picture Watchdog

    /// Picture must stay frozen this long (after a 0.5s suspicion delay) while audio advances before recovering.
    private static let freezeConfirmSeconds: CFTimeInterval = 1.6
    private static let freezeMaxRecoveries = 2

    /// Runs at ~10Hz from KSPlayerLayer's time callback (only while playing).
    private func evaluateVideoFreeze(layer: KSPlayerLayer, mediaTime: TimeInterval) {
        let now = CACurrentMediaTime()
        let player = layer.player

        // Video-progress signal. FFmpeg engine: renderer heartbeat (every drawn frame).
        // AVPlayer engine: the item's actual video frame rate (0 while its video renderer is wedged).
        if let av = player as? KSAVPlayer {
            if let fps = Self.currentVideoFrameRate(of: av.player.currentItem), fps > 1 {
                videoHeartbeat.beat()
                avFrameRateSignalSeen = true
            }
        }

        let isVOD: Bool = currentRequest?.isLive == false
        // Engine truth, not the app flags: those can stay stale after a swipe seek (that was exactly the
        // frozen-picture case the watchdog never armed for). Real buffering is excluded by the media-time check.
        let isSteadyPlayback: Bool = player.isPlaying && (layer.state == .bufferFinished || layer.state == .buffering)
        let isLocalScreen: Bool = !isPiPActive && !player.isExternalPlaybackActive
        let seekSettled: Bool = (now - lastSeekRequestAt) > 1.0
        // FFmpeg: at least one frame seen for this item (audio-only streams never arm).
        let hasVideoSignal: Bool = videoHeartbeat.lastBeat > 0
        var eligible: Bool = isVOD && isSteadyPlayback && isLocalScreen && seekSettled && hasVideoSignal && mediaTime.isFinite
        if player is KSAVPlayer {
            eligible = eligible && avFrameRateSignalSeen
        }
        #if canImport(UIKit)
        // No display-link ticks in background: frames legitimately stop while audio continues.
        eligible = eligible && UIApplication.shared.applicationState == .active
        #endif
        guard eligible else {
            freezeSuspect = nil
            return
        }

        let lastBeat = videoHeartbeat.lastBeat
        guard let suspect = freezeSuspect else {
            if now - lastBeat >= 0.5 {
                freezeSuspect = (at: now, mediaTime: mediaTime, lastBeat: lastBeat)
            }
            return
        }
        if lastBeat > suspect.lastBeat || mediaTime < suspect.mediaTime - 0.5 {
            // A new frame arrived (or the timeline jumped back): not frozen.
            freezeSuspect = nil
            return
        }
        guard now - suspect.at >= Self.freezeConfirmSeconds,
              mediaTime - suspect.mediaTime >= 1.0 else { return }

        // Healthy for a minute since the last recovery -> fresh budget for a new freeze later in the episode.
        if lastFreezeRecoveryAt > 0, now - lastFreezeRecoveryAt > 60 {
            freezeRecoveryCount = 0
        }
        guard freezeRecoveryCount < Self.freezeMaxRecoveries else { return }
        freezeRecoveryCount += 1
        lastFreezeRecoveryAt = now
        freezeSuspect = nil

        let engine = player is KSAVPlayer ? "AV" : "FF"
        publishStallSummary(String(format: "画面冻结#%d %@ 已自动恢复 @%.1fs", freezeRecoveryCount, engine, mediaTime))
        KSLog("[Lgerkino] frozen picture detected (audio advanced \(mediaTime - suspect.mediaTime)s without video), re-seeking to \(mediaTime)")
        // Same thing a manual pause/resume or +10s does: re-sync the video renderer at the audio position.
        isFreezeRecoverySeek = true
        seek(to: mediaTime, autoPlay: true)
        isFreezeRecoverySeek = false
    }

    private static func currentVideoFrameRate(of item: AVPlayerItem?) -> Float? {
        guard let item else { return nil }
        for track in item.tracks where track.isEnabled && track.assetTrack?.mediaType == .video {
            return track.currentVideoFrameRate
        }
        return nil
    }

    private func evaluateAutoOutroSkip(currentTime: TimeInterval) {
        if let req = currentRequest,
           !req.isLive,
           req.outroSkipSeconds > 0,
           duration > req.outroSkipSeconds + 20,
           currentTime >= duration - req.outroSkipSeconds,
           !didApplyOutroSkip {
            didApplyOutroSkip = true
            if playNextEpisodeIfAvailable() {
                showToast("跳过片尾 · 自动连播下一集")
            }
        }
    }

    public func player(layer: KSPlayerLayer, finish error: Error?) {
        // Angel Live: a live stream never "finishes" on its own — EOF or HTTP 403/404 means the signed URL
        // expired or the anchor re-pushed. Re-sign and reload transparently instead of showing an error.
        if currentRequest?.isLive == true, attemptAngelLiveRecovery(reason: error == nil ? "eof" : "error") {
            return
        }
        if let error {
            // Auto-fallback to proxied direct MP4 once if a Bilibili DASH/HLS session encounters a playback error
            if currentRequest?.bilibiliContext != nil,
               !didAttemptBiliMP4Fallback,
               bilibiliFallbackResolver != nil {
                retryWithBilibiliMP4Fallback()
                return
            }
            // A VOD that fails before its first frame gets the same engine-switch / restart ladder.
            if currentRequest?.isLive == false, !didReachFirstFrame, vodRecoveryStage < 2 {
                recoverStalledVodStartup()
                return
            }
            errorMessage = error.localizedDescription
            isBuffering = false
            isPlaying = false
        }
    }

    public func player(layer: KSPlayerLayer, bufferedCount: Int, consumeTime: TimeInterval) {
        if bufferedCount == 0 {
            isBuffering = false
        }
    }
}
#endif

// MARK: - Native AVPictureInPictureControllerDelegate

extension PlayerCoordinator: AVPictureInPictureControllerDelegate {
    public nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in
            self.isPiPActive = true
            #if canImport(UIKit)
            self.videoEnhancer.setSuspended(true)
            #endif
        }
    }

    public nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in
            self.isPiPActive = false
            #if canImport(UIKit)
            self.videoEnhancer.setSuspended(false)
            #endif
        }
    }

    public nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        Task { @MainActor in
            self.isPiPActive = false
            #if canImport(UIKit)
            self.videoEnhancer.setSuspended(false)
            #endif
            completionHandler(true)
        }
    }
}

// MARK: - SwiftUI Surface Representable

#if canImport(UIKit)
private final class AVPlayerContainerView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

public struct PlayerVideoSurfaceView: UIViewRepresentable {
    @ObservedObject var coordinator: PlayerCoordinator

    public init(coordinator: PlayerCoordinator) {
        self.coordinator = coordinator
    }

    public func makeUIView(context: Context) -> UIView {
        let host = UIView()
        host.backgroundColor = .black
        host.clipsToBounds = true
        host.isUserInteractionEnabled = false
        mountVideo(in: host)
        context.coordinator.mountedRevision = coordinator.surfaceRevision
        return host
    }

    public func updateUIView(_ uiView: UIView, context: Context) {
        if context.coordinator.mountedRevision != coordinator.surfaceRevision {
            mountVideo(in: uiView)
            context.coordinator.mountedRevision = coordinator.surfaceRevision
        }
    }

    public func makeCoordinator() -> SurfaceTracker {
        SurfaceTracker()
    }

    public final class SurfaceTracker {
        var mountedRevision: Int = -1
    }

    private func mountVideo(in host: UIView) {
        host.subviews.forEach { $0.removeFromSuperview() }
        let videoView = coordinator.makeHostVideoView()
        videoView.isUserInteractionEnabled = false
        videoView.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(videoView)
        NSLayoutConstraint.activate([
            videoView.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            videoView.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            videoView.topAnchor.constraint(equalTo: host.topAnchor),
            videoView.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])
    }
}
#endif

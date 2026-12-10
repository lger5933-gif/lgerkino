import Foundation
import CoreGraphics

// MARK: - Playback Engine & Aspect Modes

public enum PlayerEnginePreference: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto = "自动 (硬解优先)"
    case avPlayer = "AVPlayer 原生"
    case ffmpeg = "FFmpeg / MEPlayer"

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .auto: return "双核自动"
        case .avPlayer: return "AVPlayer"
        case .ffmpeg: return "FFmpeg"
        }
    }
}

public enum VideoAspectMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case fit = "原始比例"
    case fill = "撑满屏幕"
    case ratio16x9 = "16:9"
    case ratio21x9 = "21:9 影院"
    case autoCrop = "裁切黑边"

    public var id: String { rawValue }

    public var targetAspectRatio: CGFloat? {
        switch self {
        case .ratio16x9: return 16.0 / 9.0
        case .ratio21x9: return 21.0 / 9.0
        default: return nil
        }
    }

    public var shortLabel: String {
        switch self {
        case .fit: return "原始"
        case .fill: return "铺满"
        case .ratio16x9: return "16:9"
        case .ratio21x9: return "21:9"
        case .autoCrop: return "去黑边"
        }
    }
}

// MARK: - VOD Metadata Attached to a Playback Session

public struct VodPlaybackContext: Hashable, Codable, Sendable {
    public let showId: String
    public let siteId: String
    public let siteName: String
    public let vodId: String
    public let vodName: String
    public let vodPic: String
    public let vodRemarks: String?
    public let routeName: String
    public let routeIndex: Int
    public let danmuUrl: String?

    public init(
        showId: String,
        siteId: String,
        siteName: String,
        vodId: String,
        vodName: String,
        vodPic: String,
        vodRemarks: String? = nil,
        routeName: String,
        routeIndex: Int,
        danmuUrl: String? = nil
    ) {
        self.showId = showId
        self.siteId = siteId
        self.siteName = siteName
        self.vodId = vodId
        self.vodName = vodName
        self.vodPic = vodPic
        self.vodRemarks = vodRemarks
        self.routeName = routeName
        self.routeIndex = routeIndex
        self.danmuUrl = danmuUrl
    }
}

// MARK: - Live Playback Context (IPTV Multi-Line & Angel Live Multi-CDN/Quality + WebSocket Danmu)

public enum LivePlaybackKind: Hashable, Sendable {
    case iptv(
        sourceId: String,
        sourceName: String,
        channelId: String,
        channelName: String,
        group: String,
        lines: [LiveStreamLine],
        activeLineIndex: Int,
        epgNowTitle: String?
    )
    case angelLive(
        pluginKey: String,
        platform: String,
        platformName: String,
        roomId: String,
        userId: String?,
        anchorName: String,
        routes: [AngelLivePlaybackRoute],
        activeRouteIndex: Int,
        activeQualityIndex: Int
    )

    public var currentQualityLabel: String? {
        switch self {
        case .iptv(_, _, _, _, _, let lines, let idx, _):
            guard lines.count > 1 else { return nil }
            if lines.indices.contains(idx), let label = lines[idx].label, !label.isEmpty {
                return label
            }
            return "线路 \(idx + 1)/\(lines.count)"
        case .angelLive(_, _, _, _, _, _, let routes, let rIdx, let qIdx):
            guard routes.indices.contains(rIdx),
                  routes[rIdx].qualitys.indices.contains(qIdx) else { return "画质/线路" }
            return routes[rIdx].qualitys[qIdx].title
        }
    }
}

// MARK: - Playback Request & Episodes

public struct PlaybackEpisode: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let url: URL
    public let headers: [String: String]
    /// Raw spider token passed to `TVBoxClient.resolvePlayURL` for CatVod/T4 lazy resolution when switching episodes.
    public let rawPlayToken: String?

    public init(
        id: String = UUID().uuidString,
        title: String,
        url: URL,
        headers: [String: String] = [:],
        rawPlayToken: String? = nil
    ) {
        self.id = id
        self.title = title
        self.url = url
        self.headers = headers
        self.rawPlayToken = rawPlayToken
    }
}

public struct PlaybackMediaRequest: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let url: URL
    public let headers: [String: String]
    public let isLive: Bool
    public let startTime: TimeInterval
    public let introSkipSeconds: TimeInterval
    public let outroSkipSeconds: TimeInterval
    public let initialPlaybackRate: Float
    public let preferredEngine: PlayerEnginePreference
    public let danmuKeyword: String?
    public let episodes: [PlaybackEpisode]
    public let currentEpisodeIndex: Int
    public let vodContext: VodPlaybackContext?
    public let liveContext: LivePlaybackKind?
    public let bilibiliContext: BiliPlaybackContext?

    public init(
        id: String = UUID().uuidString,
        title: String,
        subtitle: String? = nil,
        url: URL,
        headers: [String: String] = [:],
        isLive: Bool = false,
        startTime: TimeInterval = 0,
        introSkipSeconds: TimeInterval = 0,
        outroSkipSeconds: TimeInterval = 0,
        initialPlaybackRate: Float = 1.0,
        preferredEngine: PlayerEnginePreference = .auto,
        danmuKeyword: String? = nil,
        episodes: [PlaybackEpisode] = [],
        currentEpisodeIndex: Int = 0,
        vodContext: VodPlaybackContext? = nil,
        liveContext: LivePlaybackKind? = nil,
        bilibiliContext: BiliPlaybackContext? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.url = url
        self.headers = headers
        self.isLive = isLive
        self.startTime = startTime
        self.introSkipSeconds = introSkipSeconds
        self.outroSkipSeconds = outroSkipSeconds
        self.initialPlaybackRate = initialPlaybackRate
        self.preferredEngine = preferredEngine
        self.danmuKeyword = danmuKeyword
        self.episodes = episodes
        self.currentEpisodeIndex = currentEpisodeIndex
        self.vodContext = vodContext
        self.liveContext = liveContext
        self.bilibiliContext = bilibiliContext
    }

    /// Curated open test streams for Phase 1 real-device testing (HLS 4K/HDR, MP4 60fps, Live HLS).
    public static let sampleStreams: [PlaybackMediaRequest] = [
        PlaybackMediaRequest(
            id: "sample-bipbop-hls",
            title: "Apple 4K / HDR 多音轨测试流",
            subtitle: "HLS · fMP4 · 多字幕 · 杜比音轨测试",
            url: URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8")!,
            isLive: false,
            danmuKeyword: "Lgerkino 120Hz 弹幕压测"
        ),
        PlaybackMediaRequest(
            id: "sample-bbb-mp4",
            title: "Big Buck Bunny 1080P 60FPS",
            subtitle: "MP4 · 高帧率丝滑度与手势定位验证",
            url: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/BigBuckBunny.mp4")!,
            isLive: false,
            danmuKeyword: "Big Buck Bunny"
        ),
        PlaybackMediaRequest(
            id: "sample-tears-of-steel",
            title: "Tears of Steel 影院宽幕样片",
            subtitle: "21:9 比例 · 裁切黑边 · 跳过片头测试",
            url: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/TearsOfSteel.mp4")!,
            isLive: false,
            introSkipSeconds: 30,
            danmuKeyword: "Tears of Steel"
        )
    ]
}

// MARK: - Tracks & Live Telemetry

public struct PlaybackTrackOption: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable {
        case audio
        case subtitle
    }

    public let id: String
    public let rawTrackID: Int32
    public let kind: Kind
    public let title: String
    public let language: String?
    public let isSelected: Bool

    public init(
        id: String,
        rawTrackID: Int32,
        kind: Kind,
        title: String,
        language: String? = nil,
        isSelected: Bool = false
    ) {
        self.id = id
        self.rawTrackID = rawTrackID
        self.kind = kind
        self.title = title
        self.language = language
        self.isSelected = isSelected
    }
}

public struct PlayerRealtimeMetrics: Equatable, Sendable {
    public var resolution: String = "—"
    public var videoCodec: String = "—"
    public var audioCodec: String = ""
    public var audioSampleRateHz: Int = 0
    public var audioChannels: Int = 0
    public var sourceFPS: Double = 0
    public var outputFPS: Double = 0
    public var displayMaxFPS: Int = 60
    public var displayActualHz: Double = 60
    public var hwDecodeLabel: String = "VideoToolbox"
    public var enhancementTag: String = ""
    public var bufferDuration: TimeInterval = 0
    public var bitrateKbps: Int = 0
    public var hdrTag: String = "SDR"
    public var droppedFrames: Int = 0
    public var engineName: String = "KSPlayer"
    public var downloadSpeedBytesPerSec: Double = 0
    public var fileSizeBytes: Int64 = 0
    /// Last mid-playback stall snapshot (engine, speed, buffered-ahead, download vs bitrate, reason, duration).
    public var stallSummary: String = ""

    public static let empty = PlayerRealtimeMetrics()

    public var resolutionTierTag: String {
        let digits = resolution
            .split(whereSeparator: { !$0.isNumber })
            .compactMap { Int($0) }
        let longEdge = digits.max() ?? 0
        if longEdge >= 3400 { return "4K" }
        if longEdge >= 2400 { return "2K" }
        if longEdge >= 1700 { return "1080P" }
        if longEdge >= 1200 { return "720P" }
        return ""
    }

    public var shortCodecTag: String {
        let codec = videoCodec.lowercased()
        if codec.contains("hevc") || codec.contains("h265") || codec.contains("h.265") {
            return "H265"
        }
        if codec.contains("avc") || codec.contains("h264") || codec.contains("h.264") {
            return "H264"
        }
        if codec.contains("av1") { return "AV1" }
        if codec.contains("vp9") { return "VP9" }
        return videoCodec == "—" ? "" : videoCodec.uppercased()
    }

    public var audioDescription: String {
        var parts: [String] = []
        if !audioCodec.isEmpty { parts.append(audioCodec.uppercased()) }
        if audioSampleRateHz > 0 {
            parts.append(String(format: "%.1f kHz", Double(audioSampleRateHz) / 1000))
        }
        if audioChannels > 0 {
            let channels: String
            switch audioChannels {
            case 1: channels = "1.0"
            case 2: channels = "2.0"
            case 6: channels = "5.1"
            case 8: channels = "7.1"
            default: channels = "\(audioChannels) ch"
            }
            parts.append(channels)
        }
        return parts.joined(separator: " · ")
    }

    public var bitrateMbpsText: String {
        guard bitrateKbps > 0 else { return "" }
        return String(format: "%.1fMbps", Double(bitrateKbps) / 1000)
    }

    public var downloadSpeedText: String {
        guard downloadSpeedBytesPerSec > 0 else { return "" }
        let mbps = downloadSpeedBytesPerSec / 1_048_576
        if mbps >= 1 {
            return String(format: "%.1f MB/s", mbps)
        }
        return String(format: "%.0f KB/s", downloadSpeedBytesPerSec / 1024)
    }

    public var fileSizeText: String {
        guard fileSizeBytes > 0 else { return "" }
        return ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
    }

    public var technicalSpecificationTags: [String] {
        var tags: [String] = []
        if !hwDecodeLabel.isEmpty { tags.append("HW") }
        if hdrTag != "SDR" {
            tags.append(hdrTag.contains("HDR") ? "SDR→HDR" : hdrTag)
        }
        if !shortCodecTag.isEmpty { tags.append(shortCodecTag) }
        if !resolutionTierTag.isEmpty { tags.append(resolutionTierTag) }
        if outputFPS > sourceFPS + 5, sourceFPS > 0.5 {
            tags.append(String(format: "%.0f→%.0fFPS", sourceFPS, outputFPS))
        } else if sourceFPS > 0.5 {
            tags.append(String(format: "%.0fFPS", sourceFPS))
        }
        if !bitrateMbpsText.isEmpty { tags.append(bitrateMbpsText) }
        if !fileSizeText.isEmpty { tags.append(fileSizeText) }
        return tags
    }

    public var compactSummary: String {
        var parts: [String] = []
        if resolution != "—" { parts.append(resolution) }
        if outputFPS > sourceFPS + 5 {
            parts.append(String(format: "%.0f→%.0f FPS", sourceFPS, outputFPS))
        } else if sourceFPS > 0.5 {
            parts.append(String(format: "%.0f FPS", sourceFPS))
        }
        if hdrTag != "SDR" { parts.append(hdrTag) }
        if parts.isEmpty { parts.append(engineName) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Time Formatting Helpers

public enum PlayerTimeFormatter {
    public static func format(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "00:00" }
        let total = Int(seconds.rounded(.down))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    public static func formatSignedDelta(_ delta: TimeInterval) -> String {
        let sign = delta >= 0 ? "+" : "-"
        return "\(sign)\(format(abs(delta)))"
    }

    /// Compact playback clock used by the floating HUD pills (`2:58`, `42:37`).
    /// The original `format(_:)` remains unchanged for existing tests and callers.
    public static func formatCompact(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }
}

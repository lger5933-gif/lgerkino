import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import os
import QuartzCore
import SwiftUI
import VideoToolbox
#if canImport(Metal)
import Metal
#endif
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Pure Enhancement Models (Inspired by jo32/tvbox-silicon — Unit-Testable)

/// Strength of SDR -> HLG HDR inverse tone-mapping (BT.2408 highlight lift, faces/midtones untouched).
public enum VideoHDRStrength: String, CaseIterable, Identifiable, Codable, Sendable {
    case low
    case medium
    case high

    public static let standard = VideoHDRStrength.medium
    /// BT.2408 HDR reference white as share of 1,000-nit peak (203 / 1000).
    public static let referenceWhite: Float = 0.203

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .low: return "低"
        case .medium: return "中"
        case .high: return "高"
        }
    }

    /// SDR linear light (0...1) where highlight expansion begins.
    public var knee: Float {
        switch self {
        case .low: return 0.6
        case .medium: return 0.5
        case .high: return 0.4
        }
    }

    /// How far SDR peak white expands above reference white toward 1,000-nit peak.
    public var lift: Float {
        switch self {
        case .low: return 0.2
        case .medium: return 0.35
        case .high: return 0.6
        }
    }

    public var curve: SIMD4<Float> {
        SIMD4<Float>(knee, lift, Self.referenceWhite, 0)
    }

    /// Shader transfer formula: linear SDR luminance (0...1) -> target HDR display light share.
    public func target(_ luminance: Float) -> Float {
        let light = min(max(luminance, 0), 1)
        let past = max(0, (light - knee) / (1 - knee))
        return Self.referenceWhite * light + (1 - Self.referenceWhite) * lift * past * past
    }

    /// Peak white output on a 1,000-nit display (~362, 482, 681 nits).
    public var peakNits: Int {
        Int((target(1) * 1000).rounded())
    }
}

/// User-configurable video enhancement & 120Hz ProMotion settings.
public struct VideoEnhancementConfig: Equatable, Codable, Sendable {
    public var smoothMotion60FPS: Bool
    public var nativeQualityEnhancement: Bool
    public var sdrToHDR: Bool
    public var hdrStrength: VideoHDRStrength
    public var proMotion120Hz: Bool

    public init(
        smoothMotion60FPS: Bool = false,
        nativeQualityEnhancement: Bool = false,
        sdrToHDR: Bool = false,
        hdrStrength: VideoHDRStrength = .medium,
        proMotion120Hz: Bool = true
    ) {
        self.smoothMotion60FPS = smoothMotion60FPS
        self.nativeQualityEnhancement = nativeQualityEnhancement
        self.sdrToHDR = sdrToHDR
        self.hdrStrength = hdrStrength
        self.proMotion120Hz = proMotion120Hz
    }

    public var anyFrameProcessingEnabled: Bool {
        smoothMotion60FPS || nativeQualityEnhancement || sdrToHDR
    }
}

/// Active execution mode for the video enhancement pipeline.
/// Strictly isolates pure cinema picture enhancement (`directCinema`) from frame interpolation (`interpolation`)
/// so turning on 画质增强 NEVER activates optical flow, VT neural interpolation, or 60fps frame synthesis.
public enum VideoEnhancementPipelineMode: Equatable, Sendable {
    case off
    case directCinema
    case interpolation

    public static func resolve(
        config: VideoEnhancementConfig,
        supportsInterpolation: Bool = VideoEnhancementCapabilities.canSmooth60FPS,
        supportsEnhancement: Bool = VideoEnhancementCapabilities.canEnhanceQuality,
        supportsHDR: Bool = VideoEnhancementCapabilities.canConvertHDR,
        sourceIsHDR: Bool = false
    ) -> VideoEnhancementPipelineMode {
        guard !sourceIsHDR else { return .off }
        if config.smoothMotion60FPS && supportsInterpolation {
            return .interpolation
        }
        let wantsPicture = (config.nativeQualityEnhancement && supportsEnhancement)
            || (config.sdrToHDR && supportsHDR)
        return wantsPicture ? .directCinema : .off
    }
}

/// Pure, unit-testable math for single-pass cinema-grade picture enhancement (mirrors `MetalCinemaEnhancer`).
/// Delivers subtle filmic shadow depth, smooth highlight roll-off, noise-gated halo-free micro-clarity,
/// and natural color vibrance with YCbCr skin-tone protection.
public enum CinemaGradeEnhancementCurve {
    public static let shadowDepthStrength: Float = 0.026
    public static let highlightRolloffKnee: Float = 0.86
    public static let clarityGain: Float = 0.42
    public static let maxClarityDelta: Float = 0.032
    public static let maxClarityOvershoot: Float = 0.025
    public static let vibranceStrength: Float = 0.11

    @inline(__always)
    private static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = min(max((x - edge0) / max(edge1 - edge0, 1e-6), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// Filmic cinema S-curve with gentle shadow depth, neutral midtones, and creamy highlight roll-off.
    /// Strictly monotonic across `[0, 1]` with `f(0) = 0` and `f(1) = 1`.
    public static func applyFilmicTone(_ luma: Float) -> Float {
        let y = min(max(luma, 0), 1)
        var toned = y - shadowDepthStrength * sin(2.0 * Float.pi * y)
        if toned > highlightRolloffKnee {
            let t = (toned - highlightRolloffKnee) / (1.0 - highlightRolloffKnee)
            let soft = t + 0.08 * t * (1.0 - t)
            toned = highlightRolloffKnee + (1.0 - highlightRolloffKnee) * min(soft, 1.0)
        }
        return min(max(toned, 0), 1)
    }

    /// Noise-gated, contrast-adaptive micro-clarity (halo-free unsharp mask on luma).
    public static func applyMicroClarity(
        center: Float,
        north: Float,
        south: Float,
        west: Float,
        east: Float
    ) -> Float {
        let mn = min(center, min(min(north, south), min(west, east)))
        let mx = max(center, max(max(north, south), max(west, east)))
        let localRange = mx - mn
        let noiseGate = smoothstep(0.012, 0.042, localRange)
        let amp = sqrt(min(max(min(mn, 1.0 - mx) / max(mx, 1e-4), 0), 1))
        let detail = center - 0.25 * (north + south + west + east)
        let delta = min(max(detail * clarityGain * noiseGate * amp, -maxClarityDelta), maxClarityDelta)
        let sharpened = min(max(center + delta, mn - maxClarityOvershoot), mx + maxClarityOvershoot)
        return min(max(sharpened, 0), 1)
    }

    /// Natural cinema vibrance on normalized YCbCr chroma `[-0.5, 0.5]` with skin-tone & deep-shadow protection.
    public static func enhanceChroma(cb: Float, cr: Float, luma: Float) -> (cb: Float, cr: Float) {
        let sat = hypot(cb, cr)
        let satRoll = smoothstep(0.09, 0.38, sat)
        let shadowGate = smoothstep(0.03, 0.10, luma)
        let skinCb = 1.0 - smoothstep(0.0, 0.11, abs(cb + 0.09))
        let skinCr = 1.0 - smoothstep(0.0, 0.11, abs(cr - 0.11))
        let skinMask = skinCb * skinCr
        let gain = 1.0 + vibranceStrength * (1.0 - satRoll) * shadowGate * (1.0 - 0.65 * skinMask)
        return (
            cb: min(max(cb * gain, -0.5), 0.5),
            cr: min(max(cr * gain, -0.5), 0.5)
        )
    }
}

/// Pure, unit-testable work-resolution planner for 60fps VideoToolbox neural interpolation.
/// Always prefers native resolution up to the active work tier, stepping cleanly down for 4K sources
/// (Native 4K -> 1080p -> 720p) when a chip's VT session refuses 4K or exceeds the 60fps pair budget.
public enum Video4KSmoothPlanner {
    public enum WorkTier: Int, CaseIterable, Comparable, Sendable {
        case native = 0
        case p1080 = 1
        case p720 = 2

        public static func < (lhs: WorkTier, rhs: WorkTier) -> Bool {
            lhs.rawValue < rhs.rawValue
        }

        public var maxLongEdge: Int {
            switch self {
            case .native: return 4096
            case .p1080: return 1920
            case .p720: return 1280
            }
        }

        public var maxPixels: Int {
            switch self {
            case .native: return 4096 * 2160
            case .p1080: return 1920 * 1088
            case .p720: return 1280 * 720
            }
        }

        public var nextLower: WorkTier? {
            WorkTier(rawValue: rawValue + 1)
        }
    }

    /// Computes 16x2-aligned VT interpolation dimensions for a source frame under the given tier.
    public static func dimensions(
        sourceWidth: Int,
        sourceHeight: Int,
        tier: WorkTier
    ) -> (width: Int, height: Int) {
        guard sourceWidth > 0, sourceHeight > 0 else { return (sourceWidth, sourceHeight) }
        let longEdge = max(sourceWidth, sourceHeight)
        let pixels = sourceWidth * sourceHeight
        if longEdge <= tier.maxLongEdge && pixels <= tier.maxPixels {
            return (sourceWidth, sourceHeight)
        }
        let edgeScale = Double(tier.maxLongEdge) / Double(longEdge)
        let pixelScale = (Double(tier.maxPixels) / Double(pixels)).squareRoot()
        let scale = min(edgeScale, pixelScale)
        let w = max(64, (Int((Double(sourceWidth) * scale).rounded()) / 16) * 16)
        let h = max(64, (Int((Double(sourceHeight) * scale).rounded()) / 2) * 2)
        return (w, h)
    }

    /// Returns whether a pixel format is 10-bit YCbCr bi-planar (requires `.r16Unorm`/`.rg16Unorm` in Metal).
    public static func is10BitBiPlanar(_ format: OSType) -> Bool {
        format == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            || format == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
            || format == kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange
            || format == kCVPixelFormatType_422YpCbCr10BiPlanarFullRange
            || format == kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange
            || format == kCVPixelFormatType_444YpCbCr10BiPlanarFullRange
    }

    /// Returns whether a pixel format is 8-bit YCbCr bi-planar (`.r8Unorm`/`.rg8Unorm` in Metal).
    public static func is8BitBiPlanar(_ format: OSType) -> Bool {
        format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            || format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
    }
}

/// Adaptive pixel budget tracker for 60fps interpolation so slower chips automatically step down
/// from 720p work copy -> 540p work copy instead of stuttering repeatedly across episodes.
public struct VideoSmoothingLimits: Sendable {
    public static let full1080 = 1920 * 1080
    public static let full = 1280 * 720
    public static let reduced = 960 * 540
    public var lifetime: Double = 1800.0

    private struct Finding: Sendable {
        var pixels: Int
        var at: Double
    }

    private var reducedFrom: Finding?
    private var offFrom: Finding?

    public init() {}

    public func budget(pixels: Int, now: Double) -> Int? {
        if let offFrom = standing(offFrom, now), pixels >= offFrom.pixels { return nil }
        if let reducedFrom = standing(reducedFrom, now), pixels >= reducedFrom.pixels { return Self.reduced }
        return Self.full
    }

    public mutating func tooSlow(pixels: Int, budget: Int, now: Double) {
        if budget > Self.reduced {
            reducedFrom = Finding(pixels: min(pixels, standing(reducedFrom, now)?.pixels ?? .max), at: now)
        } else {
            offFrom = Finding(pixels: min(pixels, standing(offFrom, now)?.pixels ?? .max), at: now)
        }
    }

    private func standing(_ finding: Finding?, _ now: Double) -> Finding? {
        guard let finding, now - finding.at < lifetime else { return nil }
        return finding
    }
}

/// Per-OS-version health record for Apple VideoToolbox ML frame processors (`scale` / `smooth`).
public struct VideoEnhancementHealth: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case scale
        case smooth
    }

    public static let limit = 3
    public static let defaultsKey = "lgerkino.videoEnhancementHealth.v2"

    public private(set) var system: String
    private var failed: [String: Set<String>] = [:]
    private var worked: Set<String> = []

    public init(system: String) {
        self.system = system
    }

    public func usable(_ kind: Kind) -> Bool {
        worked.contains(kind.rawValue) || (failed[kind.rawValue]?.count ?? 0) < Self.limit
    }

    public func refused(_ configuration: String, kind: Kind) -> Bool {
        failed[kind.rawValue]?.contains(configuration) == true
    }

    @discardableResult
    public mutating func failedAtOnce(_ configuration: String, kind: Kind) -> Bool {
        let before = usable(kind)
        failed[kind.rawValue, default: []].insert(configuration)
        return before && !usable(kind)
    }

    public mutating func markWorked(_ kind: Kind) {
        worked.insert(kind.rawValue)
    }

    public func hasWorked(_ kind: Kind) -> Bool {
        worked.contains(kind.rawValue)
    }

    public static func load(_ defaults: UserDefaults = .standard, system: String) -> VideoEnhancementHealth {
        guard let data = defaults.data(forKey: defaultsKey),
              let saved = try? JSONDecoder().decode(VideoEnhancementHealth.self, from: data),
              saved.system == system else {
            return VideoEnhancementHealth(system: system)
        }
        return saved
    }

    public func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }
}

/// Live measured status published from the active enhancement pipeline to HUD & telemetry.
public struct VideoEnhancementStatus: Equatable, Sendable {
    public var isSmoothing: Bool = false
    public var isUpscaling: Bool = false
    public var isConvertingHDR: Bool = false
    public var sourceFPS: Double = 0
    public var outputFPS: Double = 0
    public var backendTag: String = ""
    /// Diagnostics: average processing time per source frame (ms), output frames that missed their slot
    /// per second, and share of source pairs shown without synthesized frames (cuts / unreliable motion).
    public var processMs: Int = 0
    public var lateFramesPerSec: Int = 0
    public var heldPercent: Int = 0
    /// Why neural interpolation is / isn't running (shown in the telemetry card).
    public var engineNote: String = ""
    /// VT proved fast enough on this stream to run the even 60fps grid (24->60 / 30->60) instead of 30fps.
    public var fastInterpolation: Bool = false

    public var active: Bool {
        isSmoothing || isUpscaling || isConvertingHDR
    }

    public init(
        isSmoothing: Bool = false,
        isUpscaling: Bool = false,
        isConvertingHDR: Bool = false,
        sourceFPS: Double = 0,
        outputFPS: Double = 0,
        backendTag: String = ""
    ) {
        self.isSmoothing = isSmoothing
        self.isUpscaling = isUpscaling
        self.isConvertingHDR = isConvertingHDR
        self.sourceFPS = sourceFPS
        self.outputFPS = outputFPS
        self.backendTag = backendTag
    }
}

/// Pure 60Hz interpolation phase grid & cadence calculator (exact port of tvbox-silicon's phase grid).
public enum VideoFrameRateGrid {
    /// Target 60Hz grid matching NTSC 1000/1001 rates (59.94Hz for 23.976 / 29.97fps, else 60Hz).
    public static func outputRate(forSourceFPS source: Double) -> Double {
        if abs(source - 30_000.0 / 1001.0) < 0.02 || abs(source - 24_000.0 / 1001.0) < 0.02 {
            return 60_000.0 / 1001.0
        }
        return 60.0
    }

    /// Light interpolation target: 30Hz (29.97 for NTSC). 24fps at 1x then moves like 1.25x playback, which
    /// already reads as smooth, for a fraction of the 60Hz cost (VT kept timing out at 60Hz on 1080p).
    public static func lightOutputRate(forSourceFPS source: Double) -> Double {
        if abs(source - 30_000.0 / 1001.0) < 0.02 || abs(source - 24_000.0 / 1001.0) < 0.02 {
            return 30_000.0 / 1001.0
        }
        return 30.0
    }

    /// Strict snap threshold for true 60fps grids (<= 1.2ms at 24fps): preserves EVERY interior
    /// interpolated phase so 24->60fps and 30->60fps motion stays silky even without skipping frames.
    public static let fullSnap: Double = 0.03

    /// Output slots within this fraction of a source frame reuse that real frame instead of synthesizing one
    /// (<= 8ms timing error at 24fps). Used only on legacy 30Hz grids.
    public static let lightSnap: Double = 0.22

    /// Picks the right phase-snap threshold for the active target output rate.
    public static func snapThreshold(forOutputRate outputRate: Double) -> Double {
        outputRate > 45 ? fullSnap : lightSnap
    }

    /// Evaluates whether a frame pair is a hard scene cut vs a coherent panoramic camera pan.
    /// Wide panoramic pans (e.g. high-contrast landscapes) shift many pixels locally (`highDeltaRatio`)
    /// while keeping the global luma distribution similar (`histDiff` low) — requiring histogram corroboration
    /// prevents false scene-cut holds that cause severe stutter during pans.
    public static func isHardSceneCut(histDiff: Double, meanDiff: Double, highDeltaRatio: Double) -> Bool {
        histDiff > 0.44
            || (meanDiff > 26.0 && histDiff > 0.22)
            || (highDeltaRatio > 0.62 && histDiff > 0.16)
    }

    /// Light mode only interpolates when the picture on screen is under ~28.5fps (24/25fps at < 1.2x).
    public static func needsLightSmoothing(sourceInterval: Double, playbackRate: Double) -> Bool {
        guard sourceInterval > 0, sourceInterval < 1.0 / 18.0 else { return false }
        let effectiveRate = playbackRate > 1.0 ? playbackRate : 1.0
        return effectiveRate / sourceInterval < 28.5
    }

    /// True when the source frame rate on screen is below ~47fps (e.g. 24/25/30fps at 1x) and above 18fps.
    /// Automatically pauses interpolation when playing 30fps at 2x (already 60fps on screen).
    public static func isSmoothable(sourceInterval: Double, playbackRate: Double) -> Bool {
        guard sourceInterval > 0 else { return false }
        let effectiveRate = playbackRate > 1.0 ? playbackRate : 1.0
        let shownInterval = sourceInterval / effectiveRate
        return shownInterval > 1.0 / 47.0 && sourceInterval < 1.0 / 18.0
    }

    /// Computes exact 60Hz presentation slots & interpolation phases between `start` and `end`.
    public static func computeSlots(
        start: Double,
        end: Double,
        origin: Double,
        outputRate: Double,
        snap: Double = 0.03
    ) -> [(time: Double, phase: Float)] {
        let span = end - start
        guard span > 0.0001, outputRate > 1 else { return [] }
        var slots: [(time: Double, phase: Float)] = []
        var index = ((start - origin) * outputRate + 0.0005).rounded(.down) + 1
        while origin + index / outputRate <= end + 0.0005 {
            let slotTime = origin + index / outputRate
            let raw = (slotTime - start) / span
            let phase: Float
            if raw < snap {
                phase = 0
            } else if raw > 1 - snap {
                phase = 1
            } else {
                phase = Float((raw * 1000.0).rounded() / 1000.0)
            }
            slots.append((slotTime, phase))
            index += 1
        }
        return slots
    }
}

// MARK: - High-Speed Playback Pacing Policy (Pure, Unit-Testable)

/// Prevents 2x/3x playback (including transient hold-2x and 60fps @ 2x = 120fps native streams) from:
/// 1. Overshooting `AVPlayerItemVideoOutput`'s decoded buffer (`0.45s * 2x = 0.90s`), which starved the overlay
///    and hid the 10-bit HLG HDR layer (causing an instant brightness drop + stutter).
/// 2. Running synchronous Metal SDR->HDR / CAS at 120fps on 1080p60 @ 2x streams instead of a clean 60Hz wall-clock cadence.
public enum VideoHighSpeedPacing {
    /// Host-time lookahead for `AVPlayerItemVideoOutput.itemTime(forHostTime:)`, kept inside the decoder's
    /// ready window at any playback rate.
    public static func pullLookaheadHostSeconds(
        baseLookahead: Double,
        playbackRate: Double,
        isInterpolating: Bool
    ) -> Double {
        let safeRate = max(playbackRate, 1.0)
        let mediaLookahead = isInterpolating ? baseLookahead : min(baseLookahead, 0.16)
        return mediaLookahead / safeRate
    }

    /// Item-time scheduling horizon for `presentDueFrames()`, scaled by playback rate so wall-clock lead stays constant.
    public static func presentLeadItemSeconds(baseLead: Double, playbackRate: Double) -> Double {
        baseLead * max(playbackRate, 1.0)
    }

    /// Minimum item-time spacing between processed frames during high-speed (>1.35x) playback so high-FPS sources
    /// (e.g. 60fps @ 2x = 120fps) render smoothly at 60Hz wall-clock instead of saturating the GPU SDR->HDR pass.
    public static func minimumMediaStep(
        sourceInterval: Double,
        playbackRate: Double,
        maxWallClockFPS: Double = 60.0
    ) -> Double {
        guard playbackRate > 1.35, sourceInterval > 0, maxWallClockFPS > 1 else { return 0 }
        let wallClockInputFPS = playbackRate / sourceInterval
        guard wallClockInputFPS > maxWallClockFPS + 6.0 else { return 0 }
        return playbackRate / maxWallClockFPS
    }

    /// Returns `true` when an intermediate frame should be skipped before Metal enhancement to preserve rock-solid
    /// 60Hz wall-clock pacing at high playback speeds.
    public static func shouldSkipFrameForHighSpeedCap(
        frameTime: Double,
        lastKeptTime: Double,
        sourceInterval: Double,
        playbackRate: Double,
        maxWallClockFPS: Double = 60.0
    ) -> Bool {
        let step = minimumMediaStep(
            sourceInterval: sourceInterval,
            playbackRate: playbackRate,
            maxWallClockFPS: maxWallClockFPS
        )
        guard step > 0, lastKeptTime.isFinite, frameTime > lastKeptTime else { return false }
        return (frameTime - lastKeptTime) < step * 0.88
    }
}

// MARK: - Device Hardware Capabilities

public enum VideoEnhancementCapabilities {
    public static let supportsMetalGPU: Bool = {
        #if canImport(Metal)
        return MTLCreateSystemDefaultDevice() != nil
        #else
        return false
        #endif
    }()

    public static let supportsAppleMLInterpolation: Bool = {
        #if targetEnvironment(simulator)
        return false
        #else
        if #available(iOS 26.0, *) {
            return VTLowLatencyFrameInterpolationConfiguration.isSupported
        }
        return false
        #endif
    }()

    public static let supportsAppleMLSuperResolution: Bool = {
        #if targetEnvironment(simulator)
        return false
        #else
        if #available(iOS 26.0, *) {
            return VTLowLatencySuperResolutionScalerConfiguration.isSupported
        }
        return false
        #endif
    }()

    /// Smooth motion uses Apple's VideoToolbox neural interpolation only. The hand-written Metal block-matching
    /// fallback produced broken edges / torn fragments on real footage (crowds, foliage) and is disabled.
    public static var canSmooth60FPS: Bool {
        supportsAppleMLInterpolation
    }

    public static var canEnhanceQuality: Bool {
        supportsMetalGPU
    }

    public static var canConvertHDR: Bool {
        #if canImport(UIKit)
        return supportsMetalGPU && AVPlayer.eligibleForHDRPlayback
        #else
        return false
        #endif
    }

    public static var engineCapabilityBadge: String {
        if supportsMetalGPU {
            return "影院画质"
        }
        return "硬件解码"
    }
}

// MARK: - Runtime Enhancement Controller & Overlay Surface

#if canImport(UIKit)
private final class SampleBufferDisplaySink: @unchecked Sendable {
    private let layer: AVSampleBufferDisplayLayer

    init(layer: AVSampleBufferDisplayLayer) {
        self.layer = layer
    }

    var timebase: CMTimebase {
        if #available(iOS 17.0, *) {
            return layer.sampleBufferRenderer.timebase
        }
        return layer.timebase
    }

    var needsFlush: Bool {
        if #available(iOS 17.0, *) {
            let r = layer.sampleBufferRenderer
            return r.requiresFlushToResumeDecoding || r.status == .failed
        }
        return layer.requiresFlushToResumeDecoding || layer.status == .failed
    }

    func enqueue(_ sample: CMSampleBuffer) {
        if #available(iOS 17.0, *) {
            layer.sampleBufferRenderer.enqueue(sample)
        } else {
            layer.enqueue(sample)
        }
    }

    func flush(removingImage: Bool) {
        if #available(iOS 17.0, *) {
            if removingImage {
                layer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
            } else {
                layer.sampleBufferRenderer.flush()
            }
        } else {
            if removingImage {
                layer.flushAndRemoveImage()
            } else {
                layer.flush()
            }
        }
    }
}

/// Manages real-time cinema-grade GPU picture enhancement (and optional explicit frame interpolation)
/// synced cleanly to `AVPlayer` or `KSMEPlayer` without stuttering or unintended frame synthesis.
@MainActor
public final class VideoEnhancementController: ObservableObject {
    @Published public private(set) var status = VideoEnhancementStatus()
    @Published public private(set) var isAttachedToAVPlayer: Bool = false

    public let displayLayer = AVSampleBufferDisplayLayer()

    /// True ONLY when explicit frame interpolation is active (never true for pure cinema enhancement).
    public var isInterpolationModeActive: Bool {
        activeMode == .interpolation
    }

    private weak var player: AVPlayer?
    private weak var playerLayer: AVPlayerLayer?
    private weak var hostView: UIView?
    private var currentItem: AVPlayerItem?
    private var videoOutput: AVPlayerItemVideoOutput?
    private var inspectedItem: AVPlayerItem?
    private var inspectHDRTask: Task<Void, Never>?
    private var sourceIsHDR: Bool?
    private var itemObservation: NSKeyValueObservation?
    private var jumpObserver: NSObjectProtocol?
    private var refreshTask: Task<Void, Never>?
    /// FFmpeg engine (KSMEPlayer) source: frames are pushed in via `ingestExternalFrame`.
    private var externalMode: Bool = false
    private var externalTimebase: CMTimebase?
    private var externalProcessingEnabled: Bool = false
    /// Last KSPlayer clock seen by `ingestExternalFrame` (used in explicit interpolation mode).
    private var lastIngestClock: Double = .nan
    private var lastNonZeroRate: Double = 1.0

    // Direct zero-stutter cinema enhancement mode state (VSync-driven CADisplayLink on AVPlayer; inline on KSMEPlayer)
    private var activeMode: VideoEnhancementPipelineMode = .off
    private var currentDirectOptions = PipelineRuntimeOptions()
    private var directDisplayLink: CADisplayLink?
    private var directDisplayTarget: DirectDisplayLinkTarget?
    private var lastDirectPulledPTS: Double = .nan
    private var hasPresentedDirectFrame: Bool = false
    private var lastDirectFrameArrivedAt: CFTimeInterval = 0
    private var directOutputRebuiltAt: CFTimeInterval = 0

    private var config = VideoEnhancementConfig()
    private var displaySize: CGSize = .zero
    private var isSuspended: Bool = false
    private let pipeline: EnhancementFramePipeline

    @MainActor
    private final class DirectDisplayLinkTarget: NSObject {
        weak var owner: VideoEnhancementController?
        init(owner: VideoEnhancementController) { self.owner = owner }
        @objc func onTick(_ link: CADisplayLink) {
            owner?.handleDirectDisplayTick(link)
        }
    }

    public init() {
        displayLayer.videoGravity = .resizeAspect
        displayLayer.isHidden = true
        displayLayer.backgroundColor = nil

        let sink = SampleBufferDisplaySink(layer: displayLayer)
        self.pipeline = EnhancementFramePipeline(sink: sink)
        self.pipeline.setStatusHandler { [weak self] next in
            Task { @MainActor [weak self] in
                self?.applyStatus(next)
            }
        }
    }

    public func attach(player: AVPlayer?) {
        if !externalMode, self.player === player {
            refreshState()
            return
        }
        detach()
        self.player = player
        self.isAttachedToAVPlayer = (player != nil)
        guard let player else { return }

        itemObservation = player.observe(\.currentItem, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.refreshState()
            }
        }
        refreshState()
    }

    public func detach() {
        stopDirectDisplayLink()
        refreshTask?.cancel()
        refreshTask = nil
        inspectHDRTask?.cancel()
        inspectHDRTask = nil
        itemObservation?.invalidate()
        itemObservation = nil
        detachOutput()
        externalMode = false
        externalTimebase = nil
        externalProcessingEnabled = false
        activeMode = .off
        currentDirectOptions = PipelineRuntimeOptions()
        lastDirectPulledPTS = .nan
        hasPresentedDirectFrame = false
        lastDirectFrameArrivedAt = 0
        playerLayer?.isHidden = false
        playerLayer = nil
        player = nil
        inspectedItem = nil
        sourceIsHDR = nil
        isAttachedToAVPlayer = false
        displayLayer.isHidden = true
        pipeline.cancelDirectFrames(removingImage: true)
        if status != VideoEnhancementStatus() {
            status = VideoEnhancementStatus()
        }
    }

    /// Attaches to the FFmpeg engine. Frames then arrive through `ingestExternalFrame` (KSPlayer frame tap).
    public func attachExternalSource() {
        if externalMode {
            refreshState()
            return
        }
        detach()
        externalMode = true
        isAttachedToAVPlayer = true
        var timebase: CMTimebase?
        CMTimebaseCreateWithSourceClock(
            allocator: kCFAllocatorDefault,
            sourceClock: CMClockGetHostTimeClock(),
            timebaseOut: &timebase
        )
        if let timebase {
            CMTimebaseSetTime(timebase, time: .zero)
            CMTimebaseSetRate(timebase, rate: 1.0)
        }
        externalTimebase = timebase
        displayLayer.controlTimebase = timebase
        pipeline.setExternalSource(true)
        refreshState()
    }

    /// Smoothly bypasses new interpolation during transient hold-to-2x speed without flushing the display layer.
    public func setTransientBypass(_ active: Bool) {
        guard activeMode == .interpolation else { return }
        pipeline.setTransientBypass(active)
    }

    /// Main thread, once per hardware-decoded KSMEPlayer frame.
    /// Returns true when the enhancement surface is presenting (KSPlayer then skips its own display layer).
    public func ingestExternalFrame(_ buffer: CVPixelBuffer, time: CMTime, clockNow: Double, rate: Double) -> Bool {
        guard externalMode, let timebase = externalTimebase, externalProcessingEnabled else { return false }

        // Fast zero-stutter Direct Cinema Enhancement path (NO interpolation, NO timebase drift, NO lead offset).
        if activeMode == .directCinema {
            if EnhancementFramePipeline.isBufferHDR(buffer) {
                if !displayLayer.isHidden {
                    displayLayer.isHidden = true
                }
                return false
            }
            if CMTimebaseGetRate(timebase) != 1.0 {
                CMTimebaseSetRate(timebase, rate: 1.0)
            }
            let opts = currentDirectOptions
            pipeline.processDirectFrame(
                buffer,
                pts: time,
                displayImmediately: true,
                options: opts
            ) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.markDirectFramePresented()
                }
            }
            return hasPresentedDirectFrame && !displayLayer.isHidden
        }

        // Explicit frame interpolation path
        guard activeMode == .interpolation else { return false }
        if clockNow.isFinite {
            let current = CMTimebaseGetTime(timebase).seconds
            if !current.isFinite || abs(current - clockNow) > 0.08 {
                CMTimebaseSetTime(timebase, time: CMTime(seconds: clockNow, preferredTimescale: 90_000))
            }
        }
        var effectiveRate = rate
        if rate > 0 {
            lastNonZeroRate = rate
        } else if clockNow.isFinite, lastIngestClock.isFinite,
                  clockNow - lastIngestClock > 0.004, clockNow - lastIngestClock < 0.5 {
            effectiveRate = lastNonZeroRate
        }
        lastIngestClock = clockNow
        if CMTimebaseGetRate(timebase) != effectiveRate {
            CMTimebaseSetRate(timebase, rate: effectiveRate)
        }
        pipeline.pushExternalFrame(buffer, time: time)
        let presenting = status.active && !pipeline.isStarved()
        if status.active && displayLayer.isHidden == presenting {
            displayLayer.isHidden = !presenting
        }
        return presenting
    }

    /// Pause / buffering / speed changes of the FFmpeg engine.
    public func setExternalClockRate(_ rate: Double) {
        guard externalMode, let timebase = externalTimebase else { return }
        // In direct cinema mode we enqueue with displayImmediately=true, so keep timebase rate at 1.0.
        if activeMode == .directCinema {
            if CMTimebaseGetRate(timebase) != 1.0 {
                CMTimebaseSetRate(timebase, rate: 1.0)
            }
            return
        }
        if CMTimebaseGetRate(timebase) != rate {
            CMTimebaseSetRate(timebase, rate: rate)
        }
    }

    public var isPresentingExternalFrames: Bool {
        externalMode && !displayLayer.isHidden && (activeMode == .directCinema ? hasPresentedDirectFrame : status.active)
    }

    public func updateConfig(_ newConfig: VideoEnhancementConfig) {
        guard config != newConfig else { return }
        config = newConfig
        refreshState()
    }

    public func setSuspended(_ suspended: Bool) {
        guard isSuspended != suspended else { return }
        isSuspended = suspended
        refreshState()
    }

    /// Keeps native player layer unhidden underneath so toggling enhancement never triggers AVPlayer re-preroll.
    public func setPlayerLayer(_ layer: AVPlayerLayer?) {
        playerLayer = layer
        refreshState()
    }

    public func setDisplaySize(_ size: CGSize) {
        guard abs(size.width - displaySize.width) > 1 || abs(size.height - displaySize.height) > 1 else { return }
        displaySize = size
        refreshState()
    }

    public func setHostView(_ view: UIView?) {
        hostView = view
        refreshState()
    }

    public func notifyDiscontinuity() {
        lastDirectPulledPTS = .nan
        hasPresentedDirectFrame = false
        lastDirectFrameArrivedAt = 0
        if activeMode == .directCinema {
            pipeline.cancelDirectFrames(removingImage: false)
        } else {
            pipeline.discontinuity()
        }
    }

    /// Called whenever enhanced frames reach the display layer (watchdog heartbeat).
    public func setFramePresentedHandler(_ handler: (@Sendable () -> Void)?) {
        pipeline.setPresentedHandler(handler)
    }

    private static var isThermallyConstrained: Bool {
        ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    }

    private static func gridRate(for status: VideoEnhancementStatus) -> Double {
        VideoFrameRateGrid.outputRate(forSourceFPS: status.sourceFPS)
    }

    private var currentDisplaySupportsHDR: Bool {
        let screen = hostView?.window?.screen ?? UIScreen.main
        return screen.potentialEDRHeadroom > 1.0 && AVPlayer.eligibleForHDRPlayback
    }

    private func startDirectDisplayLinkIfNeeded() {
        guard directDisplayLink == nil else { return }
        let target = DirectDisplayLinkTarget(owner: self)
        let link = CADisplayLink(target: target, selector: #selector(DirectDisplayLinkTarget.onTick(_:)))
        // Match standard 24/30/60fps cinema cadence cleanly without locking LTPO to 120Hz.
        let screenMax = Float(min(max(UIScreen.main.maximumFramesPerSecond, 60), 120))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: screenMax, preferred: 60)
        link.add(to: .main, forMode: .common)
        directDisplayTarget = target
        directDisplayLink = link
    }

    private func stopDirectDisplayLink() {
        directDisplayLink?.invalidate()
        directDisplayLink = nil
        directDisplayTarget = nil
    }

    private func ensureInterpolationRefreshTask(_ needed: Bool) {
        if needed {
            guard refreshTask == nil else { return }
            refreshTask = Task { [weak self] in
                while !Task.isCancelled, self != nil {
                    self?.refreshState()
                    try? await Task.sleep(nanoseconds: 400_000_000)
                }
            }
        } else {
            refreshTask?.cancel()
            refreshTask = nil
        }
    }

    private func handleDirectDisplayTick(_ link: CADisplayLink) {
        guard activeMode == .directCinema,
              !externalMode,
              !isSuspended,
              let player,
              let output = videoOutput else {
            return
        }
        if let currentItem, displayLayer.controlTimebase == nil, let tb = currentItem.timebase {
            displayLayer.controlTimebase = tb
        }

        let isPlaying = (player.timeControlStatus == .playing) || (player.rate > 0.01)
        if !isPlaying && hasPresentedDirectFrame {
            return
        }

        let targetHost = isPlaying ? (link.targetTimestamp + 0.025) : CACurrentMediaTime()
        let itemTime = output.itemTime(forHostTime: targetHost)
        let shouldCopy = itemTime.isValid && (output.hasNewPixelBuffer(forItemTime: itemTime) || (!isPlaying && !hasPresentedDirectFrame))
        if shouldCopy {
            var displayTime = CMTime.invalid
            if let buffer = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: &displayTime),
               displayTime.isValid {
                let isNewPTS = !lastDirectPulledPTS.isFinite || abs(displayTime.seconds - lastDirectPulledPTS) > 0.0005
                if isNewPTS || (!isPlaying && !hasPresentedDirectFrame) {
                    lastDirectPulledPTS = displayTime.seconds
                    lastDirectFrameArrivedAt = CACurrentMediaTime()
                    let opts = currentDirectOptions
                    pipeline.processDirectFrame(
                        buffer,
                        pts: displayTime,
                        displayImmediately: !isPlaying,
                        options: opts
                    ) { [weak self] in
                        Task { @MainActor [weak self] in
                            self?.markDirectFramePresented()
                        }
                    }
                }
            }
            return
        }

        // Known iOS quirk: AVPlayerItemVideoOutput can stop vending frames after a seek.
        // Native AVPlayerLayer underneath stays live; rebuild the output once after 1.5s of playback stall.
        if isPlaying, hasPresentedDirectFrame, lastDirectFrameArrivedAt > 0 {
            let now = CACurrentMediaTime()
            if now - lastDirectFrameArrivedAt > 1.5 && now - directOutputRebuiltAt > 3.0 {
                directOutputRebuiltAt = now
                lastDirectFrameArrivedAt = 0
                hasPresentedDirectFrame = false
                lastDirectPulledPTS = .nan
                displayLayer.isHidden = true
                detachOutput()
                refreshState()
            }
        }
    }

    private func markDirectFramePresented() {
        guard activeMode == .directCinema, !isSuspended else { return }
        hasPresentedDirectFrame = true
        if displayLayer.isHidden {
            displayLayer.isHidden = false
        }
        var tags: [String] = []
        if currentDirectOptions.nativeQualityEnhancement { tags.append("影院画质") }
        if currentDirectOptions.sdrToHDR { tags.append("HLG HDR") }
        let next = VideoEnhancementStatus(
            isSmoothing: false,
            isUpscaling: currentDirectOptions.nativeQualityEnhancement,
            isConvertingHDR: currentDirectOptions.sdrToHDR,
            sourceFPS: status.sourceFPS,
            outputFPS: status.sourceFPS,
            backendTag: tags.joined(separator: " · ")
        )
        if status != next {
            status = next
        }
    }

    private func detachOutput() {
        if let currentItem, let videoOutput {
            currentItem.remove(videoOutput)
        }
        if let jumpObserver {
            NotificationCenter.default.removeObserver(jumpObserver)
        }
        jumpObserver = nil
        currentItem = nil
        videoOutput = nil
        displayLayer.controlTimebase = nil
        pipeline.setTimebaseReady(false)
        pipeline.setOutput(nil)
    }

    private func attachAVVideoOutputIfNeeded(to desiredItem: AVPlayerItem, forInterpolation: Bool) {
        if desiredItem !== currentItem || videoOutput == nil {
            detachOutput()
            currentItem = desiredItem
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: String](),
                kCVPixelBufferMetalCompatibilityKey as String: true
            ]
            let output = AVPlayerItemVideoOutput(pixelBufferAttributes: attrs)
            desiredItem.add(output)
            videoOutput = output
            jumpObserver = NotificationCenter.default.addObserver(
                forName: AVPlayerItem.timeJumpedNotification,
                object: desiredItem,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.notifyDiscontinuity()
                }
            }
            if forInterpolation {
                pipeline.setOutput(output)
            } else {
                pipeline.setOutput(nil)
            }
        } else if forInterpolation {
            // Switching from directCinema -> interpolation on the same item
            pipeline.setOutput(videoOutput)
        } else {
            pipeline.setOutput(nil)
        }

        if let currentItem, displayLayer.controlTimebase == nil, let tb = currentItem.timebase {
            displayLayer.controlTimebase = tb
            if forInterpolation {
                pipeline.setTimebaseReady(true)
            }
        }
    }

    private func refreshState() {
        if externalMode {
            refreshExternalState()
            return
        }
        guard let player else { return }

        if inspectedItem !== player.currentItem {
            inspectHDRTask?.cancel()
            inspectedItem = player.currentItem
            sourceIsHDR = nil
            if let item = inspectedItem {
                inspectHDRTask = Task { [weak self] in
                    let hdr = (try? await Self.containsHDRVideo(item.asset)) ?? false
                    guard !Task.isCancelled, let self, self.inspectedItem === item else { return }
                    self.sourceIsHDR = hdr
                    self.refreshState()
                }
            }
        }

        let thermalState = ProcessInfo.processInfo.thermalState
        let allowedBase = !isSuspended
            && !player.isExternalPlaybackActive
            && thermalState != .critical
        let allowedInterpolation = allowedBase && !ProcessInfo.processInfo.isLowPowerModeEnabled
        let allowedPicture = allowedBase

        let resolvedMode: VideoEnhancementPipelineMode = {
            guard allowedBase, sourceIsHDR != true else { return .off }
            if allowedInterpolation && config.smoothMotion60FPS && VideoEnhancementCapabilities.canSmooth60FPS {
                return .interpolation
            }
            let wantsCinema = allowedPicture && config.nativeQualityEnhancement && VideoEnhancementCapabilities.canEnhanceQuality
            let wantsHDR = allowedPicture && !Self.isThermallyConstrained && config.sdrToHDR && sourceIsHDR == false && currentDisplaySupportsHDR
            return (wantsCinema || wantsHDR) ? .directCinema : .off
        }()

        if playerLayer?.isHidden == true {
            playerLayer?.isHidden = false
        }

        let previousMode = activeMode
        activeMode = resolvedMode

        switch resolvedMode {
        case .off:
            stopDirectDisplayLink()
            ensureInterpolationRefreshTask(false)
            currentDirectOptions = PipelineRuntimeOptions()
            lastDirectPulledPTS = .nan
            hasPresentedDirectFrame = false
            lastDirectFrameArrivedAt = 0
            detachOutput()
            pipeline.setOptions(PipelineRuntimeOptions())
            pipeline.cancelDirectFrames(removingImage: true)
            displayLayer.isHidden = true
            if status != VideoEnhancementStatus() {
                status = VideoEnhancementStatus()
            }

        case .directCinema:
            ensureInterpolationRefreshTask(false)
            let directOpts = PipelineRuntimeOptions(
                smoothMotion60FPS: false,
                nativeQualityEnhancement: config.nativeQualityEnhancement && VideoEnhancementCapabilities.canEnhanceQuality,
                sdrToHDR: !Self.isThermallyConstrained && config.sdrToHDR && sourceIsHDR == false && currentDisplaySupportsHDR,
                hdrStrength: config.hdrStrength,
                targetPixelSize: displaySize,
                outputRate: 0
            )
            let optionsChanged = (currentDirectOptions != directOpts)
            currentDirectOptions = directOpts
            if previousMode == .interpolation {
                pipeline.setOptions(PipelineRuntimeOptions())
            }
            if let item = player.currentItem {
                attachAVVideoOutputIfNeeded(to: item, forInterpolation: false)
                if optionsChanged || previousMode != .directCinema {
                    lastDirectPulledPTS = .nan
                    hasPresentedDirectFrame = false
                }
                startDirectDisplayLinkIfNeeded()
            } else {
                stopDirectDisplayLink()
                detachOutput()
                displayLayer.isHidden = true
            }

        case .interpolation:
            stopDirectDisplayLink()
            ensureInterpolationRefreshTask(true)
            let effective = PipelineRuntimeOptions(
                smoothMotion60FPS: true,
                nativeQualityEnhancement: !Self.isThermallyConstrained && config.nativeQualityEnhancement && VideoEnhancementCapabilities.canEnhanceQuality,
                sdrToHDR: !Self.isThermallyConstrained && config.sdrToHDR && sourceIsHDR == false && currentDisplaySupportsHDR,
                hdrStrength: config.hdrStrength,
                targetPixelSize: displaySize,
                outputRate: Self.gridRate(for: status)
            )
            let starvedNow = pipeline.isStarved()
            let showOverlay = status.active && !starvedNow
            if displayLayer.isHidden == showOverlay {
                displayLayer.isHidden = !showOverlay
            }
            recoverStalledOutputIfNeeded(
                starved: starvedNow,
                wanted: true,
                playing: player.timeControlStatus == .playing
            )
            if let item = player.currentItem {
                attachAVVideoOutputIfNeeded(to: item, forInterpolation: true)
            } else {
                detachOutput()
            }
            pipeline.setOptions(effective)
        }
    }

    private var lastFreshOverlayAt: CFTimeInterval = 0
    private var lastOutputRebuildAt: CFTimeInterval = 0

    /// Recovers stalled AVPlayerItemVideoOutput in explicit interpolation mode.
    private func recoverStalledOutputIfNeeded(starved: Bool, wanted: Bool, playing: Bool) {
        guard !externalMode, activeMode == .interpolation, wanted, playing, videoOutput != nil else { return }
        let now = CACurrentMediaTime()
        if !starved {
            lastFreshOverlayAt = now
            return
        }
        guard lastFreshOverlayAt > 0,
              now - lastFreshOverlayAt > 1.2,
              now - lastOutputRebuildAt > 3 else { return }
        lastOutputRebuildAt = now
        lastFreshOverlayAt = 0
        detachOutput()
        pipeline.discontinuity()
    }

    private func applyStatus(_ next: VideoEnhancementStatus) {
        guard activeMode == .interpolation else { return }
        guard status != next else { return }
        let activeChanged = status.active != next.active
        status = next
        if next.active {
            if activeChanged { refreshState() }
        } else {
            if activeChanged { refreshState() }
            displayLayer.isHidden = true
        }
    }

    private func refreshExternalState() {
        let thermalState = ProcessInfo.processInfo.thermalState
        let allowedBase = !isSuspended && thermalState != .critical
        let allowedInterpolation = allowedBase && !ProcessInfo.processInfo.isLowPowerModeEnabled

        let resolvedMode: VideoEnhancementPipelineMode = {
            guard allowedBase else { return .off }
            if allowedInterpolation && config.smoothMotion60FPS && VideoEnhancementCapabilities.canSmooth60FPS {
                return .interpolation
            }
            let wantsCinema = config.nativeQualityEnhancement && VideoEnhancementCapabilities.canEnhanceQuality
            let wantsHDR = !Self.isThermallyConstrained && config.sdrToHDR && currentDisplaySupportsHDR
            return (wantsCinema || wantsHDR) ? .directCinema : .off
        }()

        let previousMode = activeMode
        activeMode = resolvedMode
        stopDirectDisplayLink()

        switch resolvedMode {
        case .off:
            ensureInterpolationRefreshTask(false)
            externalProcessingEnabled = false
            currentDirectOptions = PipelineRuntimeOptions()
            hasPresentedDirectFrame = false
            pipeline.setOptions(PipelineRuntimeOptions())
            pipeline.cancelDirectFrames(removingImage: true)
            displayLayer.isHidden = true
            if status != VideoEnhancementStatus() {
                status = VideoEnhancementStatus()
            }

        case .directCinema:
            ensureInterpolationRefreshTask(false)
            externalProcessingEnabled = true
            currentDirectOptions = PipelineRuntimeOptions(
                smoothMotion60FPS: false,
                nativeQualityEnhancement: config.nativeQualityEnhancement && VideoEnhancementCapabilities.canEnhanceQuality,
                sdrToHDR: !Self.isThermallyConstrained && config.sdrToHDR && currentDisplaySupportsHDR,
                hdrStrength: config.hdrStrength,
                targetPixelSize: displaySize,
                outputRate: 0
            )
            if previousMode != .directCinema {
                hasPresentedDirectFrame = false
                if previousMode == .interpolation {
                    pipeline.setOptions(PipelineRuntimeOptions())
                }
            }
            if let tb = externalTimebase, CMTimebaseGetRate(tb) != 1.0 {
                CMTimebaseSetRate(tb, rate: 1.0)
            }

        case .interpolation:
            ensureInterpolationRefreshTask(true)
            let effective = PipelineRuntimeOptions(
                smoothMotion60FPS: true,
                nativeQualityEnhancement: !Self.isThermallyConstrained && config.nativeQualityEnhancement && VideoEnhancementCapabilities.canEnhanceQuality,
                sdrToHDR: !Self.isThermallyConstrained && config.sdrToHDR && currentDisplaySupportsHDR,
                hdrStrength: config.hdrStrength,
                targetPixelSize: displaySize,
                outputRate: Self.gridRate(for: status)
            )
            externalProcessingEnabled = true
            pipeline.setOptions(effective)
        }
    }

    private static func containsHDRVideo(_ asset: AVAsset) async throws -> Bool {
        let advertised = try await asset.loadTracks(withMediaCharacteristic: .containsHDRVideo)
        if !advertised.isEmpty { return true }
        let tracks = try await asset.loadTracks(withMediaType: .video)
        for track in tracks {
            for format in try await track.load(.formatDescriptions) {
                let transfer = CMFormatDescriptionGetExtension(
                    format,
                    extensionKey: kCMFormatDescriptionExtension_TransferFunction
                ) as? String
                if transfer == kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String
                    || transfer == kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String {
                    return true
                }
            }
        }
        return false
    }
}

/// Overlay surface hosting `VideoEnhancementController.displayLayer` directly over the player surface.
public struct VideoEnhancementSurfaceView: UIViewRepresentable {
    let controller: VideoEnhancementController
    let aspectMode: VideoAspectMode

    public init(controller: VideoEnhancementController, aspectMode: VideoAspectMode) {
        self.controller = controller
        self.aspectMode = aspectMode
    }

    public func makeUIView(context: Context) -> HostView {
        let view = HostView(controller: controller)
        updateGravity()
        return view
    }

    public func updateUIView(_ uiView: HostView, context: Context) {
        updateGravity()
        uiView.syncLayerFrame()
    }

    private func updateGravity() {
        switch aspectMode {
        case .fit:
            controller.displayLayer.videoGravity = .resizeAspect
        case .fill, .autoCrop, .ratio16x9, .ratio21x9:
            controller.displayLayer.videoGravity = .resizeAspectFill
        }
    }

    public final class HostView: UIView {
        private let controller: VideoEnhancementController

        init(controller: VideoEnhancementController) {
            self.controller = controller
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            backgroundColor = .clear
            layer.addSublayer(controller.displayLayer)
            controller.setHostView(self)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        public override func layoutSubviews() {
            super.layoutSubviews()
            syncLayerFrame()
        }

        func syncLayerFrame() {
            if controller.displayLayer.superlayer !== layer {
                layer.addSublayer(controller.displayLayer)
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            controller.displayLayer.frame = bounds
            CATransaction.commit()
            let scale = max(1.0, traitCollection.displayScale)
            controller.setDisplaySize(CGSize(width: bounds.width * scale, height: bounds.height * scale))
        }
    }
}

// MARK: - Background Frame Pipeline (4ms Pull Queue + Lead-Scheduled Presenter)

private struct PipelineRuntimeOptions: Equatable, Sendable {
    var smoothMotion60FPS: Bool = false
    var nativeQualityEnhancement: Bool = false
    var sdrToHDR: Bool = false
    var hdrStrength: VideoHDRStrength = .medium
    var targetPixelSize: CGSize = .zero
    var outputRate: Double = 60.0

    var anyEnabled: Bool {
        smoothMotion60FPS || nativeQualityEnhancement || sdrToHDR
    }
}

private final class EnhancementFramePipeline: @unchecked Sendable {
    /// Must exceed one source interval + VT time + enhancement time; 0.45s gives async 4K/1080p VT plenty of
    /// headroom so synthesized frames are always inserted BEFORE the real frame reaches the display layer.
    private static let lookaheadSeconds: Double = 0.45
    /// Frames are handed to `AVSampleBufferDisplayLayer` this far ahead of their PTS so the layer itself
    /// latches every frame on the right VSync against the item timebase.
    private static let presentLeadSeconds: Double = 0.055
    /// Minimum pixel buffers kept in each pool so AVSampleBufferDisplayLayer never races with recycled surfaces.
    private static let poolMinimumBufferCount: Int = 8
    /// How many source frames an enhancement stays "live" after its last successful pass. Single-frame misses
    /// (first frame after a seek, one slow ML call) no longer flip the picture back to the native AVPlayerLayer,
    /// which used to flash/tear and change sharpness every few frames.
    private static let liveHoldFrames: Int = 45
    private static let sharedLimits = OSAllocatedUnfairLock(initialState: VideoSmoothingLimits())
    private static let sharedHealth = OSAllocatedUnfairLock(
        initialState: VideoEnhancementHealth.load(system: ProcessInfo.processInfo.operatingSystemVersionString + " · build " + ((Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "?"))
    )

    /// Interpolation engine is locked per stream so the look of synthesized frames never alternates
    /// between Apple VT ML and the Metal fallback from one frame pair to the next.
    private enum SmoothEngine {
        case undecided
        case appleML
        case metal
    }

    private struct QueuedFrame {
        let buffer: CVPixelBuffer
        let time: CMTime
        var work: CVPixelBuffer? = nil
        var isReal: Bool = true
    }

    private let processQueue = DispatchQueue(label: "com.lgerkino.video-enhancement.process", qos: .userInteractive)
    private let setupQueue = DispatchQueue(label: "com.lgerkino.video-enhancement.setup", qos: .userInitiated)
    private let presentQueue = DispatchQueue(label: "com.lgerkino.video-enhancement.present", qos: .userInteractive)

    private let sink: SampleBufferDisplaySink
    private let callbackLock = NSLock()
    private var statusHandler: (@Sendable (VideoEnhancementStatus) -> Void)?

    private var pullTimer: DispatchSourceTimer?
    private var presentTimer: DispatchSourceTimer?
    private let presentTimerLock = NSLock()
    private var isPresentTimerSuspended: Bool = false
    private var output: AVPlayerItemVideoOutput?
    private var options = PipelineRuntimeOptions()
    private var transientBypass: Bool = false
    private var timebaseReady: Bool = false
    /// Push mode: frames come from KSMEPlayer (FFmpeg engine) instead of an AVPlayerItemVideoOutput.
    private var externalActive: Bool = false
    private let pushLock = NSLock()
    private var pendingPushes: Int = 0
    private var status = VideoEnhancementStatus()
    private var lastFPSPublishAt: Double = 0

    private var previous: QueuedFrame?
    private var sourceInterval: Double?
    private var intervalOutliers: Int = 0
    private var sourceIsHDR: Bool = false
    private var gridOrigin: Double = 0

    // Adaptive smoothing budget & 4K work-resolution ladder (Native -> 1080p -> 720p)
    private var workBudget: Int = VideoSmoothingLimits.full
    private var workTier: Video4KSmoothPlanner.WorkTier = .native
    private var limitedForPixels: Int = 0
    private var smoothingRuledOut: Bool = false
    private var activeSnap: Double {
        VideoFrameRateGrid.snapThreshold(forOutputRate: options.outputRate)
    }
    private var slowFrameCount: Int = 0
    private var spentEMA: Double = 0
    private var smoothSpentEMA: Double = 0
    private var smoothEngine: SmoothEngine = .undecided
    private var metalSlowStrikes: Int = 0
    private var metalHolding: Bool = false
    private var vtNote: String = ""
    /// Metal MEMC output quality is not acceptable for display; kept compiled for future work only.
    private static let allowsMetalInterpolation = false
    private var metalReliableStreak: Int = 0
    private var metalUnreliableStreak: Int = 0
    private var casRuledOut: Bool = false
    private var hdrShedForSpeed: Bool = false
    private var lowOutputStrikes: Int = 0
    private var lastCadenceCheckAt: CFTimeInterval = 0
    // diagnostics window
    private var diagPairs: Int = 0
    private var diagHeldPairs: Int = 0
    private var diagLate: Int = 0
    private var processMsAverage: Double = 0
    private var reportLatePerSec: Int = 0
    private var reportHeldPercent: Int = 0
    /// Output grid in *item* time. At 1.2x a 60Hz item-time grid is 72Hz on screen (uneven cadence / drops),
    /// so the grid is divided by the playback speed to stay at 60Hz wall-clock.
    private var itemGridRate: Double = 60.0
    private var gridPlaybackSpeed: Double = 1.0
    /// Last item-time kept for enhancement during high-speed (>1.35x) 60Hz wall-clock pacing.
    private var lastKeptMediaTime: Double = -.infinity

    // Per-feature live hysteresis (see `liveHoldFrames`)
    private var smoothHold: Int = 0
    private var upscaleHold: Int = 0
    private var hdrHold: Int = 0
    private var smoothTag: String = ""
    private var upscaleTag: String = ""
    private var hdrTag: String = ""

    // Output geometry guard: never alternate buffer sizes frame-to-frame on the display layer.
    private var outputWidth: Int = 0
    private var outputHeight: Int = 0
    private var sizeMismatchRun: Int = 0

    // Counters for real measured output FPS
    private var shownCount: Int = 0
    private var shownAtLastReport: Int = 0
    private var lastReportAt: Double = 0
    private var measuredOutputFPS: Double = 0

    // Pending presentation buffer (presenter hands frames to the layer `presentLeadSeconds` before they fall due)
    private let pendingLock = NSLock()
    private var pending: [(sample: CMSampleBuffer, isReal: Bool)] = []
    private var recentEnqueued: [(pts: Double, sample: CMSampleBuffer, isReal: Bool)] = []
    private var pauseSnapDone: Bool = false
    /// Host time a frame last reached the display layer (guarded by pendingLock).
    private var lastSinkEnqueueAt: CFTimeInterval = 0
    /// Host time the current uninterrupted run of enqueued frames started (hysteresis for overlay hand-off).
    private var feedStartAt: CFTimeInterval = 0
    /// Highest presentation time handed to the display layer since the last flush (item seconds).
    private var lastEnqueuedPTS: Double = -.infinity

    // Metal GPU processors (iOS 16+, lazily initialized only when their feature is enabled)
    #if canImport(Metal)
    private var stillComposer: MetalStillRegionsComposer?
    private var metalInterpolator: MetalMotionInterpolator?
    private var metalEnhancer: MetalCinemaEnhancer?
    private var metalHDRConverter: MetalSDRToHDRConverter?
    private var directChainFence: MTLFence?
    #endif
    private var hdrFailures: Int = 0
    private var hdrRuledOut: Bool = false

    // Direct zero-stutter cinema enhancement state (no interpolation, no CPU-GPU stall)
    private let directStateLock = NSLock()
    private var directInFlightCount: Int = 0
    private var directGeneration: Int = 0

    // Apple iOS 26 VideoToolbox ML processors (optional boxed AnyObject for iOS 16 deployment target)
    private var mlInterpolatorBox: AnyObject?
    private var mlScalerBox: AnyObject?
    private var wantedMLScaleKey: String?
    private var wantedMLSmoothKey: String?
    private var startingMLKeys: Set<String> = []
    private var refusedMLKeys: Set<String> = []
    /// Largest in-between count actually requested by a pair (adaptive safety net for odd cadences).
    private var mlObservedMaxPhases: Int = 0
    private var phaseCountCache: (interval: Double, rate: Double, count: Int)?

    // Async VT interpolation (one pair in flight, late results dropped)
    private enum MLSubmitOutcome {
        case submitted([QueuedFrame])
        case busy
        case notNeeded
        case failed
    }
    private let mlQueue = DispatchQueue(label: "com.lgerkino.video-enhancement.ml", qos: .userInteractive)
    private var mlJobInFlight: Bool = false
    /// Bumped on every flush: results of a job started before a seek are discarded.
    private var mlGeneration: Int = 0
    private var mlJobs: Int = 0
    private var mlPairMsEMA: Double = 0
    private var lastMLStageKey: String = ""
    private var fastRateRuledOut: Bool = false
    /// Enhancement applied to the real frames of the current stream, mirrored onto synthesized frames.
    private var realsHadCAS: Bool = false
    private var realsHadHDR: Bool = false
    private var presentedHandler: (@Sendable () -> Void)?

    init(sink: SampleBufferDisplaySink) {
        self.sink = sink
    }

    #if canImport(Metal)
    private func ensureMetalEnhancer() -> MetalCinemaEnhancer? {
        if let existing = metalEnhancer { return existing }
        let created = MetalCinemaEnhancer()
        metalEnhancer = created
        return created
    }

    private func ensureMetalHDRConverter() -> MetalSDRToHDRConverter? {
        if let existing = metalHDRConverter { return existing }
        let created = MetalSDRToHDRConverter()
        metalHDRConverter = created
        return created
    }

    private func ensureStillComposer() -> MetalStillRegionsComposer? {
        if let existing = stillComposer { return existing }
        let created = MetalStillRegionsComposer()
        stillComposer = created
        return created
    }
    #endif

    /// Cancels in-flight direct cinema enhancement frames and flushes the display layer cleanly.
    func cancelDirectFrames(removingImage: Bool) {
        directStateLock.lock()
        directGeneration &+= 1
        directStateLock.unlock()
        processQueue.async { [self] in
            sink.flush(removingImage: removingImage)
        }
    }

    /// Zero-stutter, single-command-buffer async GPU cinema enhancement (and optional SDR->HLG HDR).
    /// Never activates frame interpolation, never blocks on `cmd.waitUntilCompleted()`, and drops excess
    /// frames cleanly under transient load instead of stalling playback or audio.
    func processDirectFrame(
        _ buffer: CVPixelBuffer,
        pts: CMTime,
        displayImmediately: Bool,
        options: PipelineRuntimeOptions,
        onPresented: (@Sendable () -> Void)?
    ) {
        guard options.nativeQualityEnhancement || options.sdrToHDR else { return }
        directStateLock.lock()
        guard directInFlightCount < 2 else {
            directStateLock.unlock()
            return
        }
        directInFlightCount += 1
        let generation = directGeneration
        directStateLock.unlock()

        processQueue.async { [weak self] in
            guard let self else { return }
            func releaseSlot() {
                self.directStateLock.lock()
                self.directInFlightCount = max(0, self.directInFlightCount - 1)
                self.directStateLock.unlock()
            }

            self.directStateLock.lock()
            let stillValid = (self.directGeneration == generation)
            self.directStateLock.unlock()
            guard stillValid else {
                releaseSlot()
                return
            }

            #if canImport(Metal)
            let enhancer = options.nativeQualityEnhancement ? self.ensureMetalEnhancer() : nil
            let hdrConverter = options.sdrToHDR ? self.ensureMetalHDRConverter() : nil
            guard let commandQueue = enhancer?.commandQueue ?? hdrConverter?.commandQueue,
                  let cmd = commandQueue.makeCommandBuffer() else {
                releaseSlot()
                return
            }

            var keep: [CVMetalTexture] = []
            var workingBuffer: CVPixelBuffer = buffer
            var didEnhance = false
            var didProcess = false

            // Synchronize distinct MTLTexture wrappers backed by the same IOSurface across
            // MetalCinemaEnhancer and MetalSDRToHDRConverter using an explicit GPU MTLFence.
            let chainFence: MTLFence?
            if enhancer != nil && hdrConverter != nil {
                if self.directChainFence == nil {
                    self.directChainFence = commandQueue.device.makeFence()
                }
                chainFence = self.directChainFence
            } else {
                chainFence = nil
            }

            if let enhancer,
               let enhanced = enhancer.encode(
                from: workingBuffer,
                commandBuffer: cmd,
                updateFence: chainFence,
                keep: &keep
               ) {
                workingBuffer = enhanced
                didEnhance = true
                didProcess = true
            }
            if let hdrConverter,
               let converted = hdrConverter.encode(
                from: workingBuffer,
                strength: options.hdrStrength,
                commandBuffer: cmd,
                waitForFence: didEnhance ? chainFence : nil,
                keep: &keep
               ) {
                workingBuffer = converted
                didProcess = true
            }

            guard didProcess else {
                releaseSlot()
                return
            }

            let outputBuffer = workingBuffer
            let texturesToRetain = keep
            cmd.addCompletedHandler { [weak self] finishedCmd in
                _ = texturesToRetain
                guard let self else { return }
                self.directStateLock.lock()
                self.directInFlightCount = max(0, self.directInFlightCount - 1)
                let stillActive = (self.directGeneration == generation)
                self.directStateLock.unlock()

                guard stillActive, finishedCmd.status == .completed else { return }
                // Serialize all display-layer flush/enqueue calls on `processQueue` with `cancelDirectFrames`.
                self.processQueue.async { [weak self] in
                    guard let self else { return }
                    self.directStateLock.lock()
                    let activeOnQueue = (self.directGeneration == generation)
                    self.directStateLock.unlock()
                    guard activeOnQueue else { return }

                    if self.sink.needsFlush {
                        self.sink.flush(removingImage: false)
                    }
                    let nowSec = CMTimebaseGetTime(self.sink.timebase).seconds
                    let immediate = displayImmediately
                        || !pts.isValid
                        || !nowSec.isFinite
                        || pts.seconds <= nowSec + 0.004
                    guard let sample = Self.makeScheduledSampleBuffer(
                        buffer: outputBuffer,
                        pts: pts.isValid ? pts : .zero,
                        duration: .invalid,
                        displayImmediately: immediate
                    ) else {
                        return
                    }
                    self.sink.enqueue(sample)
                    self.callbackLock.lock()
                    let heartbeat = self.presentedHandler
                    self.callbackLock.unlock()
                    heartbeat?()
                    onPresented?()
                }
            }
            cmd.commit()
            #else
            releaseSlot()
            #endif
        }
    }

    func setStatusHandler(_ handler: @escaping @Sendable (VideoEnhancementStatus) -> Void) {
        callbackLock.lock()
        statusHandler = handler
        callbackLock.unlock()
    }

    deinit {
        pullTimer?.cancel()
        cancelPresentTimer()
    }

    private func resumePresentTimerIfNeeded() {
        presentTimerLock.lock()
        if let timer = presentTimer, isPresentTimerSuspended {
            isPresentTimerSuspended = false
            timer.resume()
        }
        presentTimerLock.unlock()
    }

    private func suspendPresentTimerIfNeeded() {
        presentTimerLock.lock()
        if let timer = presentTimer, !isPresentTimerSuspended {
            isPresentTimerSuspended = true
            timer.suspend()
        }
        presentTimerLock.unlock()
    }

    private func cancelPresentTimer() {
        presentTimerLock.lock()
        if let timer = presentTimer {
            if isPresentTimerSuspended {
                isPresentTimerSuspended = false
                timer.resume()
            }
            timer.cancel()
            presentTimer = nil
        }
        presentTimerLock.unlock()
    }

    func setTransientBypass(_ active: Bool) {
        processQueue.async { [self] in
            guard transientBypass != active else { return }
            transientBypass = active
            lastKeptMediaTime = -.infinity
            if active {
                // Stop accepting in-flight 1x interpolation results and drop queued synthesized frames
                // without flushing the display layer (preserves continuous HLG HDR luminance with zero hitch).
                mlGeneration &+= 1
                mlJobInFlight = false
                previous = nil
                pendingLock.lock()
                pending.removeAll { !$0.isReal }
                pendingLock.unlock()
                // Reset transient slow-frame streaks so entering 2x hold never sheds HDR.
                slowFrameCount = 0
                lowOutputStrikes = 0
                if options.sdrToHDR && !hdrRuledOut && hdrHold > 0 {
                    hdrHold = Self.liveHoldFrames
                }
            } else {
                previous = nil
                slowFrameCount = 0
                lowOutputStrikes = 0
            }
        }
    }

    func setPresentedHandler(_ handler: (@Sendable () -> Void)?) {
        callbackLock.lock()
        presentedHandler = handler
        callbackLock.unlock()
    }

    func setOutput(_ newOutput: AVPlayerItemVideoOutput?) {
        processQueue.async { [self] in
            resetSource(output: newOutput, external: false)
        }
    }

    /// Switches to push mode (KSMEPlayer frames via `pushExternalFrame`) or leaves it.
    func setExternalSource(_ active: Bool) {
        processQueue.async { [self] in
            resetSource(output: nil, external: active)
            if active {
                timebaseReady = true
            }
        }
    }

    /// Called from any thread for every hardware-decoded KSMEPlayer frame (already ~0.12s ahead of the clock).
    func pushExternalFrame(_ buffer: CVPixelBuffer, time: CMTime) {
        pushLock.lock()
        guard pendingPushes < 4 else {
            pushLock.unlock()
            return
        }
        pendingPushes += 1
        pushLock.unlock()
        processQueue.async { [self] in
            pushLock.lock()
            pendingPushes -= 1
            pushLock.unlock()
            guard externalActive, time.isValid else { return }
            if sink.needsFlush {
                flush(removingImage: false)
            }
            processFrame(QueuedFrame(buffer: buffer, time: time))
        }
    }

    private func resetSource(output newOutput: AVPlayerItemVideoOutput?, external: Bool) {
        externalActive = external
        output = newOutput
        timebaseReady = false
        previous = nil
        sourceInterval = nil
        intervalOutliers = 0
        sourceIsHDR = false
        slowFrameCount = 0
        spentEMA = 0
        smoothSpentEMA = 0
        workBudget = VideoSmoothingLimits.full
        workTier = .native
        transientBypass = false
        limitedForPixels = 0
        smoothingRuledOut = false
        smoothEngine = .undecided
        metalSlowStrikes = 0
        gridPlaybackSpeed = 1.0
        itemGridRate = 60.0
        lastKeptMediaTime = -.infinity
        mlInterpolatorBox = nil
        mlScalerBox = nil
        wantedMLScaleKey = nil
        wantedMLSmoothKey = nil
        refusedMLKeys = []
        vtNote = ""
        mlObservedMaxPhases = 0
        phaseCountCache = nil
        hdrFailures = 0
        hdrRuledOut = false
        casRuledOut = false
        hdrShedForSpeed = false
        mlJobInFlight = false
        mlJobs = 0
        mlPairMsEMA = 0
        lastMLStageKey = ""
        fastRateRuledOut = false
        realsHadCAS = false
        realsHadHDR = false
        processMsAverage = 0
        reportLatePerSec = 0
        reportHeldPercent = 0
        resetLiveState()
        shownCount = 0
        shownAtLastReport = 0
        lastReportAt = 0
        measuredOutputFPS = 0
        #if canImport(Metal)
        metalInterpolator?.invalidateHistory()
        #endif
        flush(removingImage: true)
        publishStatus(VideoEnhancementStatus(), force: true)

        if newOutput == nil && !external {
            pullTimer?.cancel()
            pullTimer = nil
            cancelPresentTimer()
            return
        }
        presentTimerLock.lock()
        let needsPresentTimer = (presentTimer == nil)
        presentTimerLock.unlock()
        if needsPresentTimer {
            let timer = DispatchSource.makeTimerSource(queue: presentQueue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(6), leeway: .milliseconds(1))
            timer.setEventHandler { [weak self] in self?.presentDueFrames() }
            presentTimerLock.lock()
            presentTimer = timer
            isPresentTimerSuspended = true
            presentTimerLock.unlock()
        }
        if newOutput != nil {
            if pullTimer == nil {
                let timer = DispatchSource.makeTimerSource(queue: processQueue)
                timer.schedule(deadline: .now(), repeating: .milliseconds(6), leeway: .milliseconds(1))
                timer.setEventHandler { [weak self] in self?.pullNextFrame() }
                timer.resume()
                pullTimer = timer
            }
        } else {
            pullTimer?.cancel()
            pullTimer = nil
        }
    }

    /// True while playback runs but no frame reached the display layer for 0.3s (VT warm-up, session rebuild
    /// after a speed change, stalled processing). The caller then shows the engine's own frames instead of
    /// leaving a frozen overlay on screen while audio keeps playing.
    /// Overlay hand-off: starved after 0.3s without a frame; presentable again only after 0.4s of steady
    /// output, so a slow engine cannot make the picture flip between the two surfaces.
    static let starvedAfterSeconds: CFTimeInterval = 0.6
    static let presentableAfterSeconds: CFTimeInterval = 0.4

    func isStarved() -> Bool {
        pendingLock.lock()
        let last = lastSinkEnqueueAt
        let start = feedStartAt
        let newestPTS = lastEnqueuedPTS
        pendingLock.unlock()
        // Paused: the overlay may keep its still image, unless it was flushed (seek) and has nothing new yet.
        let rate = Double(CMTimebaseGetRate(sink.timebase))
        guard rate > 0 else {
            pendingLock.lock()
            let backlog = pending.count
            pendingLock.unlock()
            // Frames keep arriving while the overlay clock says "paused": the engine is really playing and
            // nothing reaches the screen. Hand the picture back instead of showing a frozen image.
            return last == 0 || backlog > 8
        }
        let now = CACurrentMediaTime()
        if now - last > Self.starvedAfterSeconds || now - start < Self.presentableAfterSeconds {
            return true
        }
        // Frames still arrive but are behind the clock: the layer drops them and the picture freezes while
        // audio runs (seen after +10s seeks). Treat as starved and require a fresh run before showing again.
        let clock = CMTimebaseGetTime(sink.timebase).seconds
        if clock.isFinite, newestPTS.isFinite, clock - newestPTS > 0.3 * max(rate, 1) {
            pendingLock.lock()
            feedStartAt = now
            pendingLock.unlock()
            return true
        }
        return false
    }

    func setOptions(_ next: PipelineRuntimeOptions) {
        processQueue.async { [self] in
            let changed = (options.smoothMotion60FPS != next.smoothMotion60FPS)
                || (options.nativeQualityEnhancement != next.nativeQualityEnhancement)
                || (options.sdrToHDR != next.sdrToHDR)
            options = next
            if changed {
                slowFrameCount = 0
                spentEMA = 0
                smoothSpentEMA = 0
                limitedForPixels = 0
                smoothingRuledOut = false
                smoothEngine = .undecided
                metalSlowStrikes = 0
                refusedMLKeys = refusedMLKeys.filter { !$0.hasPrefix("smooth ") }
            }
            if !next.anyEnabled {
                resetLiveState()
                flush(removingImage: true)
                publishStatus(VideoEnhancementStatus(), force: true)
            }
        }
    }

    func setTimebaseReady(_ ready: Bool) {
        processQueue.async { [self] in
            timebaseReady = ready
        }
    }

    func discontinuity() {
        processQueue.async { [self] in
            previous = nil
            lastKeptMediaTime = -.infinity
            #if canImport(Metal)
            metalInterpolator?.invalidateHistory()
            #endif
            flush(removingImage: false)
        }
    }

    private func resetLiveState() {
        metalHolding = false
        metalReliableStreak = 0
        metalUnreliableStreak = 0
        diagPairs = 0
        diagHeldPairs = 0
        diagLate = 0
        smoothHold = 0
        upscaleHold = 0
        hdrHold = 0
        smoothTag = ""
        upscaleTag = ""
        hdrTag = ""
        outputWidth = 0
        outputHeight = 0
        sizeMismatchRun = 0
    }

    private func flush(removingImage: Bool) {
        mlGeneration &+= 1
        mlJobInFlight = false
        pendingLock.lock()
        pending.removeAll()
        recentEnqueued.removeAll()
        pauseSnapDone = false
        lastSinkEnqueueAt = 0
        feedStartAt = 0
        lastEnqueuedPTS = -.infinity
        pendingLock.unlock()
        sink.flush(removingImage: removingImage)
    }

    // MARK: Lead-Scheduled Presenter (layer latches frames on VSync against the item timebase)

    private func presentDueFrames() {
        let timebase = sink.timebase
        let now = CMTimebaseGetTime(timebase).seconds
        guard now.isFinite else { return }
        let rate = Double(CMTimebaseGetRate(timebase))
        let isPaused = rate == 0
        let horizon = now + VideoHighSpeedPacing.presentLeadItemSeconds(baseLead: Self.presentLeadSeconds, playbackRate: rate)

        pendingLock.lock()
        var ready: [(sample: CMSampleBuffer, isReal: Bool)] = []
        while let first = pending.first, CMSampleBufferGetPresentationTimeStamp(first.sample).seconds <= horizon {
            ready.append(pending.removeFirst())
        }
        for item in ready {
            recentEnqueued.append((pts: CMSampleBufferGetPresentationTimeStamp(item.sample).seconds, sample: item.sample, isReal: item.isReal))
        }
        if recentEnqueued.count > 16 {
            recentEnqueued.removeFirst(recentEnqueued.count - 16)
        }

        // When paused on a synthesized frame, swap in the latest real source frame for a crisp still image.
        var pauseSnap: CMSampleBuffer?
        if isPaused {
            if !pauseSnapDone,
               let onScreen = recentEnqueued.last(where: { $0.pts <= now + 0.0005 }),
               !onScreen.isReal {
                pauseSnap = recentEnqueued.last(where: { $0.isReal && $0.pts <= now + 0.0005 })?.sample
            }
            pauseSnapDone = true
        } else {
            pauseSnapDone = false
        }
        if let newest = ready.map({ CMSampleBufferGetPresentationTimeStamp($0.sample).seconds }).max(), newest.isFinite {
            lastEnqueuedPTS = max(lastEnqueuedPTS, newest)
        }
        if !ready.isEmpty || pauseSnap != nil {
            let hostNow = CACurrentMediaTime()
            if hostNow - lastSinkEnqueueAt > Self.starvedAfterSeconds {
                feedStartAt = hostNow
            }
            lastSinkEnqueueAt = hostNow
        }
        pendingLock.unlock()

        for item in ready {
            sink.enqueue(item.sample)
        }
        if !ready.isEmpty {
            callbackLock.lock()
            let handler = presentedHandler
            callbackLock.unlock()
            handler?()
        }
        if let pauseSnap,
           let imageBuffer = CMSampleBufferGetImageBuffer(pauseSnap),
           let immediate = Self.makeScheduledSampleBuffer(
            buffer: imageBuffer,
            pts: CMSampleBufferGetPresentationTimeStamp(pauseSnap),
            duration: .invalid,
            displayImmediately: true
           ) {
            sink.enqueue(immediate)
        }
        // Zero-idle power: suspend presenter timer when nothing remains queued (resumes immediately on next enqueue).
        pendingLock.lock()
        let queueEmpty = pending.isEmpty && (isPaused ? pauseSnapDone : true)
        pendingLock.unlock()
        if queueEmpty {
            suspendPresentTimerIfNeeded()
        }
    }

    // MARK: Cadence-Aware Pull & Process Loop

    private func pullNextFrame() {
        guard let output else { return }
        if CMTimebaseGetRate(sink.timebase) == 0 && previous != nil {
            return
        }
        if sink.needsFlush {
            flush(removingImage: false)
        }
        let rate = max(1.0, Double(CMTimebaseGetRate(sink.timebase)))
        let isInterpolating = options.smoothMotion60FPS
            && !transientBypass
            && !smoothingRuledOut
            && sourceInterval.map {
                options.outputRate > 45
                    ? VideoFrameRateGrid.isSmoothable(sourceInterval: $0, playbackRate: rate)
                    : VideoFrameRateGrid.needsLightSmoothing(sourceInterval: $0, playbackRate: rate)
            } == true
        let hostLookahead = VideoHighSpeedPacing.pullLookaheadHostSeconds(
            baseLookahead: Self.lookaheadSeconds,
            playbackRate: rate,
            isInterpolating: isInterpolating
        )
        let hostAhead = CACurrentMediaTime() + hostLookahead
        let ahead = output.itemTime(forHostTime: hostAhead)
        guard ahead.isValid, output.hasNewPixelBuffer(forItemTime: ahead) else { return }

        var displayTime = CMTime.invalid
        guard let buffer = output.copyPixelBuffer(forItemTime: ahead, itemTimeForDisplay: &displayTime),
              displayTime.isValid else { return }

        processFrame(QueuedFrame(buffer: buffer, time: displayTime))
    }

    private func processFrame(_ frame: QueuedFrame) {
        guard options.anyEnabled else {
            resetLiveState()
            publishStatus(VideoEnhancementStatus())
            return
        }

        if Self.isBufferHDR(frame.buffer) {
            sourceIsHDR = true
            previous = nil
            sourceInterval = nil
            resetLiveState()
            publishStatus(VideoEnhancementStatus())
            return
        }
        if sourceIsHDR {
            sourceIsHDR = false
            previous = nil
            sourceInterval = nil
        }

        let width = CVPixelBufferGetWidth(frame.buffer)
        let height = CVPixelBufferGetHeight(frame.buffer)
        let pixels = width * height

        // Keep the interpolation grid at the display's 60Hz in wall-clock time at any playback speed.
        let timebaseRate = Double(CMTimebaseGetRate(sink.timebase))
        let speed = timebaseRate > 0.01 ? min(max(timebaseRate, 1.0), 3.0) : gridPlaybackSpeed
        if abs(speed - gridPlaybackSpeed) > 0.01 {
            gridPlaybackSpeed = speed
            previous = nil
            phaseCountCache = nil
            mlObservedMaxPhases = 0
            #if canImport(Metal)
            metalInterpolator?.invalidateHistory()
            #endif
        }
        itemGridRate = options.outputRate / gridPlaybackSpeed

        if let last = previous {
            let gap = frame.time.seconds - last.time.seconds
            if gap <= 0 || gap > 0.25 || CVPixelBufferGetWidth(last.buffer) != width || CVPixelBufferGetHeight(last.buffer) != height {
                previous = nil
                #if canImport(Metal)
                metalInterpolator?.invalidateHistory()
                #endif
                if gap <= 0 { flush(removingImage: false) }
            } else if let known = sourceInterval {
                if abs(gap - known) < known * 0.2 {
                    sourceInterval = known * 0.9 + gap * 0.1
                    intervalOutliers = 0
                } else {
                    // One skipped/late source frame must not redefine the cadence (it used to switch smoothing off
                    // for a frame and produce a visible hitch). Only adopt a new interval if it persists.
                    intervalOutliers += 1
                    if intervalOutliers >= 3 {
                        sourceInterval = gap
                        intervalOutliers = 0
                    }
                }
            } else {
                sourceInterval = gap
            }
        }

        if pixels != limitedForPixels {
            limitedForPixels = pixels
            let budget = Self.sharedLimits.withLock { $0.budget(pixels: pixels, now: CACurrentMediaTime()) }
            smoothingRuledOut = (budget == nil)
            if let budget {
                workBudget = min(workBudget, budget)
            }
        }

        if previous == nil {
            gridOrigin = frame.time.seconds
        }

        let work = workDimensions(width: width, height: height)
        #if !targetEnvironment(simulator)
        if #available(iOS 26.0, *) {
            prepareAppleMLProcessors(
                width: width,
                height: height,
                work: work,
                format: CVPixelBufferGetPixelFormatType(frame.buffer)
            )
            if smoothEngine == .appleML && mlInterpolatorBox == nil {
                if let key = wantedMLSmoothKey {
                    if refusedMLKeys.contains(key) { smoothEngine = .metal }
                } else if sourceInterval != nil && !smoothingRuledOut {
                    smoothEngine = .metal
                }
            }
        }
        #endif

        let started = CACurrentMediaTime()
        var current = frame
        var frames: [QueuedFrame] = [current]
        var didSmooth = false
        var didUpscale = false
        var didHDR = false
        var didCAS = false

        let playbackRate = Double(CMTimebaseGetRate(sink.timebase))
        let canSmoothNow = options.smoothMotion60FPS
            && !transientBypass
            && !smoothingRuledOut
            && sourceInterval.map {
                options.outputRate > 45
                    ? VideoFrameRateGrid.isSmoothable(sourceInterval: $0, playbackRate: playbackRate)
                    : VideoFrameRateGrid.needsLightSmoothing(sourceInterval: $0, playbackRate: playbackRate)
            } == true
        var pacedFrameDuration: Double? = nil
        if !canSmoothNow {
            if VideoHighSpeedPacing.shouldSkipFrameForHighSpeedCap(
                frameTime: frame.time.seconds,
                lastKeptTime: lastKeptMediaTime,
                sourceInterval: sourceInterval ?? 0,
                playbackRate: playbackRate
            ) {
                return
            }
            if lastKeptMediaTime.isFinite {
                let delta = frame.time.seconds - lastKeptMediaTime
                if delta > 0.001 && delta < 0.25 {
                    pacedFrameDuration = max(sourceInterval ?? delta, delta)
                }
            }
            lastKeptMediaTime = frame.time.seconds
        } else {
            lastKeptMediaTime = frame.time.seconds
        }
        var asyncSmoothPending = false

        // 1. Smart 60fps Frame Interpolation (engine locked per stream: Apple iOS 26 VT ML, else Metal GPU MEMC)
        if canSmoothNow, let last = previous {
            let isCut = Self.detectSceneCut(last.buffer, current.buffer)
            var interpolated: [QueuedFrame]?
            var usedTag: String?

            if isCut {
                // Hard cut: hold both shots sharply on the 60Hz grid instead of morphing between them.
                interpolated = holdFrames(from: last, to: current)
                usedTag = smoothTag.isEmpty ? nil : smoothTag
                #if canImport(Metal)
                metalInterpolator?.invalidateHistory()
                #endif
            }

            #if !targetEnvironment(simulator)
            if #available(iOS 26.0, *),
               interpolated == nil,
               smoothEngine != .metal,
               let mlStage = mlInterpolatorBox as? VTMLStage {
                smoothEngine = .appleML
                if !mlStage.takes(current.buffer) {
                    current.work = mlStage.copyToStageLayout(current.buffer)
                }
                var prior = last
                if prior.work == nil && !mlStage.takes(prior.buffer) {
                    prior.work = mlStage.copyToStageLayout(prior.buffer)
                }
                let currentReady = current.work != nil || mlStage.takes(current.buffer)
                let priorReady = prior.work != nil || mlStage.takes(prior.buffer)
                if currentReady && priorReady {
                    let stageTag = (mlStage.sourceSize.width == width && mlStage.sourceSize.height == height)
                        ? "VT 60fps \(width)×\(height)"
                        : "VT 60fps \(width)×\(height)(\(mlStage.sourceSize.width)p)"
                    switch submitAppleMLInterpolation(from: prior, to: current, stage: mlStage, tag: stageTag) {
                    case .submitted(let realSlots):
                        interpolated = realSlots
                        asyncSmoothPending = true
                    case .busy, .notNeeded:
                        break
                    case .failed:
                        handleMLStageFailure(mlStage)
                    }
                } else {
                    handleMLStageFailure(mlStage)
                }
            }
            #endif

            #if canImport(Metal)
            if interpolated == nil, Self.allowsMetalInterpolation, smoothEngine != .appleML, let metalInterp = metalInterpolator {
                if let gpuFrames = runMetalInterpolation(from: last, to: current, engine: metalInterp) {
                    interpolated = gpuFrames
                    usedTag = "Metal 补帧 \(width)×\(height)"
                }
            }
            #endif

            if asyncSmoothPending {
                // Real frames on their grid slots now; the VT in-betweens are inserted when they come back.
                frames = interpolated ?? []
            } else if let interpolated, !interpolated.isEmpty {
                frames = interpolated
                didSmooth = true
                if let usedTag { smoothTag = usedTag }
            } else {
                // Engine miss (ML warming up / one failed pass): keep the 60Hz grid with real frames.
                frames = holdFrames(from: last, to: current)
            }
        }
        let smoothSpent = CACurrentMediaTime() - started
        if canSmoothNow && previous != nil {
            diagPairs += 1
            if !asyncSmoothPending && !frames.contains(where: { !$0.isReal }) { diagHeldPairs += 1 }
        }

        // 2. Cinema-Grade Metal Picture Enhancement (never runs blocking VT ML Super Resolution)
        if options.nativeQualityEnhancement {
            #if canImport(Metal)
            if !casRuledOut, let enhancer = ensureMetalEnhancer() {
                let enhanced = frames.compactMap { item -> QueuedFrame? in
                    guard let out = enhancer.enhance(item.buffer) else { return nil }
                    return QueuedFrame(buffer: out, time: item.time, isReal: item.isReal)
                }
                if enhanced.count == frames.count {
                    frames = enhanced
                    didUpscale = true
                    upscaleTag = "影院画质"
                    didCAS = true
                }
            }
            #endif
        }

        // 3. SDR -> 10-bit BT.2020 HLG HDR Inverse Tone-Mapping
        #if canImport(Metal)
        if options.sdrToHDR, !hdrRuledOut, let hdrConv = ensureMetalHDRConverter() {
            if let converted = hdrConv.convert(frames.map(\.buffer), strength: options.hdrStrength) {
                frames = zip(frames, converted).map { QueuedFrame(buffer: $1, time: $0.time, isReal: $0.isReal) }
                didHDR = true
                hdrFailures = 0
                hdrTag = "HLG HDR"
            } else {
                hdrFailures += 1
                if hdrFailures >= 30 {
                    hdrRuledOut = true
                }
            }
        }
        #endif

        let totalSpent = CACurrentMediaTime() - started
        previous = current
        realsHadCAS = didCAS
        realsHadHDR = didHDR

        smoothHold = options.smoothMotion60FPS ? (didSmooth ? Self.liveHoldFrames : max(0, smoothHold - 1)) : 0
        upscaleHold = didUpscale ? Self.liveHoldFrames : max(0, upscaleHold - 1)
        hdrHold = didHDR ? Self.liveHoldFrames : max(0, hdrHold - 1)
        let showSmooth = options.smoothMotion60FPS && smoothHold > 0
        let showUpscale = upscaleHold > 0
        let showHDR = hdrHold > 0
        let surfaceLive = showSmooth || showUpscale || showHDR
        if !options.smoothMotion60FPS {
            vtNote = ""
        }

        // A pass-through SDR frame between HLG frames would flash in brightness: keep the last HDR image instead.
        let formatConsistent = !(showHDR && !didHDR)
        if surfaceLive && formatConsistent && timebaseReady {
            let nowItemSec = CMTimebaseGetTime(sink.timebase).seconds
            enqueueProcessedFrames(frames, nowItemSeconds: nowItemSec, singleFrameDuration: pacedFrameDuration)
        }

        let nowWall = CACurrentMediaTime()
        let spentMs = totalSpent * 1000
        processMsAverage = processMsAverage <= 0 ? spentMs : processMsAverage * 0.9 + spentMs * 0.1
        if nowWall - lastReportAt >= 0.6 {
            if lastReportAt > 0 {
                let window = nowWall - lastReportAt
                measuredOutputFPS = Double(shownCount - shownAtLastReport) / window
                reportLatePerSec = Int((Double(diagLate) / window).rounded())
                reportHeldPercent = diagPairs > 0 ? Int((Double(diagHeldPairs) * 100 / Double(diagPairs)).rounded()) : 0
            }
            diagLate = 0
            diagPairs = 0
            diagHeldPairs = 0
            shownAtLastReport = shownCount
            lastReportAt = nowWall
        }

        var tags: [String] = []
        if showSmooth && !smoothTag.isEmpty { tags.append(smoothTag) }
        if showUpscale && !upscaleTag.isEmpty { tags.append(upscaleTag) }
        if showHDR && !hdrTag.isEmpty { tags.append(hdrTag) }

        let srcFPS = sourceInterval.map { (100.0 / $0).rounded() / 100.0 } ?? 0
        let nextStatus = VideoEnhancementStatus(
            isSmoothing: showSmooth,
            isUpscaling: showUpscale,
            isConvertingHDR: showHDR,
            sourceFPS: srcFPS,
            outputFPS: showSmooth ? ((measuredOutputFPS * 10).rounded() / 10) : srcFPS,
            backendTag: tags.joined(separator: " · ")
        )
        var diagnosed = nextStatus
        diagnosed.processMs = Int(processMsAverage.rounded())
        diagnosed.lateFramesPerSec = reportLatePerSec
        diagnosed.heldPercent = reportHeldPercent
        diagnosed.engineNote = options.smoothMotion60FPS ? vtNote : ""
        diagnosed.fastInterpolation = options.smoothMotion60FPS && options.outputRate > 45 && !fastRateRuledOut
        publishStatus(diagnosed)
        evaluateFrameBudget(totalSpent: totalSpent, smoothSpent: smoothSpent, pixels: pixels)
        evaluateOutputCadence(sourceFPS: srcFPS, smoothing: showSmooth, upscaling: showUpscale, surfaceLive: surfaceLive)
    }

    /// Max interior phases any pair needs for this cadence (simulated over 24 pairs, cached).
    private func maxInterpolatedPhases(interval: Double) -> Int {
        let rate = itemGridRate
        if let cached = phaseCountCache, abs(cached.interval - interval) < 0.0005, cached.rate == rate {
            return cached.count
        }
        var best = 1
        let snap = activeSnap
        for index in 0..<24 {
            let start = Double(index) * interval
            let count = VideoFrameRateGrid.computeSlots(start: start, end: start + interval, origin: 0, outputRate: rate, snap: snap)
                .filter { $0.phase > 0 && $0.phase < 1 }
                .count
            best = max(best, count)
        }
        best = min(3, best)
        phaseCountCache = (interval, rate, best)
        return best
    }

    /// Real frames placed on the 60Hz output grid (used for scene cuts, ambiguous motion and engine misses).
    private func holdFrames(from last: QueuedFrame, to current: QueuedFrame) -> [QueuedFrame] {
        let slots = VideoFrameRateGrid.computeSlots(
            start: last.time.seconds,
            end: current.time.seconds,
            origin: gridOrigin,
            outputRate: itemGridRate,
            snap: activeSnap
        )
        guard !slots.isEmpty else { return [current] }
        return slots.map { slot in
            QueuedFrame(
                buffer: slot.phase < 0.5 ? last.buffer : current.buffer,
                time: CMTime(seconds: slot.time, preferredTimescale: 90_000),
                isReal: true
            )
        }
    }

    private func enqueueProcessedFrames(_ frames: [QueuedFrame], nowItemSeconds: Double, singleFrameDuration: Double? = nil) {
        let rate = max(20.0, itemGridRate)
        let frameSeconds = frames.count > 1 ? (1.0 / rate) : (singleFrameDuration ?? sourceInterval ?? (1.0 / rate))
        let duration = CMTime(seconds: frameSeconds, preferredTimescale: 90_000)
        for (idx, item) in frames.enumerated() {
            if item.time.seconds < nowItemSeconds - (1.0 / rate), idx < frames.count - 1 {
                diagLate += 1
                continue
            }
            // Geometry guard: a stray frame of a different size (e.g. one failed super-resolution pass) is
            // skipped instead of forcing the layer to reconfigure; a persistent change (ABR switch) is adopted.
            let w = CVPixelBufferGetWidth(item.buffer)
            let h = CVPixelBufferGetHeight(item.buffer)
            if outputWidth == 0 || outputHeight == 0 {
                outputWidth = w
                outputHeight = h
            } else if w != outputWidth || h != outputHeight {
                sizeMismatchRun += 1
                if sizeMismatchRun < 8 { continue }
                outputWidth = w
                outputHeight = h
                sizeMismatchRun = 0
            } else {
                sizeMismatchRun = 0
            }
            guard let sample = Self.makeScheduledSampleBuffer(
                buffer: item.buffer,
                pts: item.time,
                duration: duration,
                displayImmediately: false
            ) else {
                continue
            }
            pendingLock.lock()
            pending.append((sample, item.isReal))
            pendingLock.unlock()
            resumePresentTimerIfNeeded()
            shownCount += 1
        }
    }

    /// Publishes to the main actor only on meaningful changes. The HUD observes this controller, so the old
    /// per-frame publishing (fps EMA jitter, flapping flags) re-rendered the whole SwiftUI HUD up to 60x/s
    /// on the main thread while playing, which itself caused dropped frames.
    private func publishStatus(_ next: VideoEnhancementStatus, force: Bool = false) {
        let flagsChanged = next.isSmoothing != status.isSmoothing
            || next.fastInterpolation != status.fastInterpolation
            || next.isUpscaling != status.isUpscaling
            || next.isConvertingHDR != status.isConvertingHDR
            || next.backendTag != status.backendTag
            || next.engineNote != status.engineNote
        let fpsChanged = abs(next.sourceFPS - status.sourceFPS) >= 0.3 || abs(next.outputFPS - status.outputFPS) >= 0.5
            || abs(next.processMs - status.processMs) >= 2
            || next.lateFramesPerSec != status.lateFramesPerSec
            || next.heldPercent != status.heldPercent
        let now = CACurrentMediaTime()
        guard force || flagsChanged || (fpsChanged && now - lastFPSPublishAt >= 1.0) else { return }
        lastFPSPublishAt = now
        if !next.active && status.active {
            // Keep the last image until the main actor has re-enabled native rendering (no black flash).
            flush(removingImage: false)
        }
        status = next
        callbackLock.lock()
        let handler = statusHandler
        callbackLock.unlock()
        handler?(next)
    }

    private func evaluateFrameBudget(totalSpent: Double, smoothSpent: Double, pixels: Int) {
        // Never permanently shed HDR/sharpening/smoothing due to transient hold-2x or high-speed playback bursts.
        guard !transientBypass, gridPlaybackSpeed < 1.35 else {
            slowFrameCount = 0
            return
        }
        let allowance = (sourceInterval ?? (1.0 / 30.0)) * 0.92 / gridPlaybackSpeed
        spentEMA = spentEMA == 0 ? totalSpent : spentEMA * 0.85 + totalSpent * 0.15
        smoothSpentEMA = smoothSpentEMA == 0 ? smoothSpent : smoothSpentEMA * 0.85 + smoothSpent * 0.15
        slowFrameCount = spentEMA > allowance ? slowFrameCount + 1 : max(0, slowFrameCount - 1)
        guard slowFrameCount > 24 else { return }
        // Read the VT load before resetting the averages (each shed step is re-measured from scratch).
        let smoothLoad = smoothSpentEMA
        slowFrameCount = 0
        spentEMA = 0
        smoothSpentEMA = 0

        if mlScalerBox != nil {
            if let key = wantedMLScaleKey { refusedMLKeys.insert(key) }
            mlScalerBox = nil
            return
        }
        // Smooth motion wins over extras: SDR->HDR converts every output frame (60/s), sharpening too.
        if options.smoothMotion60FPS && options.sdrToHDR && !hdrRuledOut {
            hdrRuledOut = true
            hdrShedForSpeed = true
            return
        }
        if options.smoothMotion60FPS && options.nativeQualityEnhancement && !casRuledOut {
            casRuledOut = true
            return
        }
        if options.smoothMotion60FPS && smoothLoad > allowance * 0.8 {
            if smoothEngine == .appleML || mlInterpolatorBox != nil {
                // ML too slow at native size: stop interpolating this stream (Metal fallback is disabled).
                vtNote = "VT 处理太慢，已停用补帧"
                if let key = wantedMLSmoothKey { refusedMLKeys.insert(key) }
                mlInterpolatorBox = nil
                smoothEngine = .metal
            } else {
                metalSlowStrikes += 1
                if metalSlowStrikes >= 2 {
                    smoothingRuledOut = true
                }
            }
        }
    }

    /// Output cadence guard: active ONLY during explicit frame interpolation so pure cinema enhancement
    /// NEVER gets evaluated against a 60fps floor or triggers interpolation notes.
    private func evaluateOutputCadence(sourceFPS: Double, smoothing: Bool, upscaling: Bool, surfaceLive: Bool) {
        let now = CACurrentMediaTime()
        guard now - lastCadenceCheckAt >= 0.6 else { return }
        lastCadenceCheckAt = now
        guard options.smoothMotion60FPS, !transientBypass, gridPlaybackSpeed < 1.35, surfaceLive, sourceFPS > 1, measuredOutputFPS > 1, smoothing else {
            lowOutputStrikes = 0
            return
        }
        let onFastGrid = options.smoothMotion60FPS && options.outputRate > 45 && !fastRateRuledOut
        let floorFPS = onFastGrid ? options.outputRate * 0.8 : sourceFPS * 0.92
        lowOutputStrikes = measuredOutputFPS < floorFPS ? lowOutputStrikes + 1 : 0
        guard lowOutputStrikes >= 4 else { return }
        lowOutputStrikes = 0
        if onFastGrid {
            if let lower = workTier.nextLower {
                workTier = lower
                mlInterpolatorBox = nil
                vtNote = "负载较高，自动切至 \(lower == .p1080 ? "1080p" : "720p") 稳 60fps"
                return
            }
            if options.nativeQualityEnhancement && !casRuledOut {
                casRuledOut = true
                vtNote = "保护 60fps 流畅度，已停用锐化"
                return
            }
            if options.sdrToHDR && !hdrRuledOut {
                hdrRuledOut = true
                hdrShedForSpeed = true
                vtNote = "保护 60fps 流畅度，已停用 HDR"
                return
            }
        }
        if mlScalerBox != nil {
            if let key = wantedMLScaleKey { refusedMLKeys.insert(key) }
            mlScalerBox = nil
            vtNote = "输出帧率低于片源，已停用超分"
        } else if options.nativeQualityEnhancement && !casRuledOut {
            casRuledOut = true
            vtNote = "输出帧率低于片源，已停用锐化"
        } else if smoothing && !smoothingRuledOut {
            smoothingRuledOut = true
            mlInterpolatorBox = nil
            vtNote = "输出帧率低于片源，已停用补帧"
        }
    }

    private func workDimensions(width: Int, height: Int) -> (width: Int, height: Int) {
        guard width * height > workBudget else { return (width, height) }
        let scale = (Double(workBudget) / Double(width * height)).squareRoot()
        let w = max(64, (Int(Double(width) * scale) / 16) * 16)
        let h = max(64, (Int(Double(height) * scale) / 2) * 2)
        return (w, h)
    }

    // MARK: Metal Fallback Interpolation

    #if canImport(Metal)
    private func runMetalInterpolation(
        from last: QueuedFrame,
        to current: QueuedFrame,
        engine: MetalMotionInterpolator
    ) -> [QueuedFrame]? {
        let slots = VideoFrameRateGrid.computeSlots(
            start: last.time.seconds,
            end: current.time.seconds,
            origin: gridOrigin,
            outputRate: itemGridRate,
            snap: activeSnap
        )
        guard !slots.isEmpty else { return nil }

        let phases = Array(Set(slots.map(\.phase).filter { $0 > 0 && $0 < 1 })).sorted()
        var synthesized: [Float: CVPixelBuffer] = [:]
        if !phases.isEmpty {
            switch engine.interpolate(previous: last.buffer, next: current.buffer, phases: phases) {
            case .frames(let buffers, let reliable):
                // Hysteresis: switch to holding only after 4 unreliable pairs in a row and back after 3 reliable
                // ones, so the motion cadence never flips between smooth and 3:2 from one pair to the next.
                if reliable {
                    metalReliableStreak += 1
                    metalUnreliableStreak = 0
                } else {
                    metalUnreliableStreak += 1
                    metalReliableStreak = 0
                }
                if metalHolding {
                    if metalReliableStreak >= 3 { metalHolding = false }
                } else if metalUnreliableStreak >= 4 {
                    metalHolding = true
                }
                if metalHolding {
                    return holdFrames(from: last, to: current)
                }
                for (phase, buf) in zip(phases, buffers) {
                    CVBufferPropagateAttachments(current.buffer, buf)
                    synthesized[phase] = buf
                }
            case .failed:
                return nil
            }
        }

        return slots.map { slot in
            let cm = CMTime(seconds: slot.time, preferredTimescale: 90_000)
            if slot.phase > 0 && slot.phase < 1, let made = synthesized[slot.phase] {
                return QueuedFrame(buffer: made, time: cm, isReal: false)
            }
            return QueuedFrame(buffer: slot.phase < 0.5 ? last.buffer : current.buffer, time: cm, isReal: true)
        }
    }
    #endif

    // MARK: Apple iOS 26 VideoToolbox ML Processors

    #if !targetEnvironment(simulator)
    @available(iOS 26.0, *)
    private func prepareAppleMLProcessors(
        width: Int,
        height: Int,
        work: (width: Int, height: Int),
        format: OSType
    ) {
        // Pure cinema picture enhancement uses our zero-stall single-pass Metal GPU shader,
        // NEVER blocking VT ML Super Resolution or Frame Interpolation.
        guard options.smoothMotion60FPS else {
            wantedMLScaleKey = nil
            wantedMLSmoothKey = nil
            mlScalerBox = nil
            mlInterpolatorBox = nil
            vtNote = ""
            return
        }
        let healthCanSmooth = Self.sharedHealth.withLock { $0.usable(.smooth) }

        // Worst-case in-between frames per source pair on the output grid: 30->60 needs 1, 24->60 needs 2,
        // 25->60 needs 3 on every 5th pair. The VT session is created for that worst case (shorter pairs are
        // padded), so ML runs on every pair and the two engines never alternate.
        let framesPerPair: Int? = sourceInterval.map { interval in
            min(3, max(maxInterpolatedPhases(interval: interval), mlObservedMaxPhases))
        }
        // Plan VT interpolation work size along the 4K-capable ladder: Native -> 1080p -> 720p.
        // Hardware-supported 4K runs natively; if a chip rejects native 4K or exceeds the 60fps pair budget,
        // it automatically steps down to 1080p/720p work copy + 10-bit-safe full-res still-region composition.
        let smoothSize = Video4KSmoothPlanner.dimensions(sourceWidth: width, sourceHeight: height, tier: workTier)
        let fitsMLSmooth = max(width, height) <= 4096 && width >= 64 && height >= 64
        var smoothKey: String?
        if let framesPerPair,
           options.smoothMotion60FPS,
           VTLowLatencyFrameInterpolationConfiguration.isSupported,
           healthCanSmooth,
           !smoothingRuledOut,
           fitsMLSmooth {
            smoothKey = "smooth \(smoothSize.width)x\(smoothSize.height) n\(framesPerPair) f\(format)"
        }
        if options.smoothMotion60FPS && smoothKey == nil {
            if !VTLowLatencyFrameInterpolationConfiguration.isSupported {
                vtNote = "此设备不支持 VT 神经补帧"
            } else if !healthCanSmooth {
                vtNote = "VT 本版本内多次失败已停用"
            } else if smoothingRuledOut {
                vtNote = "VT 处理太慢已停用"
            } else if !fitsMLSmooth {
                vtNote = "片源超出 4K 范围，VT 不处理"
            } else if framesPerPair == nil {
                vtNote = "正在测量片源帧率"
            }
        } else if smoothKey != nil && mlInterpolatorBox == nil && vtNote.isEmpty {
            vtNote = "VT 60fps 启动中"
        }

        wantedMLScaleKey = nil
        wantedMLSmoothKey = smoothKey

        mlScalerBox = nil
        if (mlInterpolatorBox as? VTMLStage)?.key != smoothKey { mlInterpolatorBox = nil }

        if let smoothKey, let count = framesPerPair, mlInterpolatorBox == nil {
            startMLStage(key: smoothKey, kind: .smooth) {
                guard let config = VTLowLatencyFrameInterpolationConfiguration(
                    frameWidth: smoothSize.width,
                    frameHeight: smoothSize.height,
                    numberOfInterpolatedFrames: count
                ) else {
                    throw VTStageError.unsupported
                }
                guard let stageFormat = vtPickStageFormat(source: format, supported: config.supportedPixelFormats) else { throw VTStageError.unsupportedFormat }
                return try VTMLStage(
                    key: smoothKey,
                    kind: .smooth,
                    configuration: config,
                    destinationAttributes: config.destinationPixelBufferAttributes,
                    sourceSize: smoothSize,
                    outputWidth: smoothSize.width,
                    outputHeight: smoothSize.height,
                    format: stageFormat,
                    returnFormat: format,
                    interpolatedFrameCount: count
                )
            }
        }
    }

    @available(iOS 26.0, *)
    private func startMLStage(
        key: String,
        kind: VideoEnhancementHealth.Kind,
        make: @escaping @Sendable () throws -> VTMLStage
    ) {
        guard !refusedMLKeys.contains(key), !startingMLKeys.contains(key) else { return }
        if Self.sharedHealth.withLock({ $0.refused(key, kind: kind) }) {
            refusedMLKeys.insert(key)
            return
        }
        startingMLKeys.insert(key)
        setupQueue.async { [weak self] in
            let result = Result { try make() }
            self?.processQueue.async { [weak self] in
                guard let self else { return }
                self.startingMLKeys.remove(key)
                switch result {
                case .success(let stage):
                    if self.wantedMLScaleKey == key {
                        self.mlScalerBox = stage
                    } else if self.wantedMLSmoothKey == key {
                        self.mlInterpolatorBox = stage
                        self.vtNote = ""

                    }
                case .failure(let error):
                    self.refusedMLKeys.insert(key)
                    if kind == .smooth {
                        if let lower = self.workTier.nextLower {
                            self.workTier = lower
                            self.vtNote = "芯片不支持原分辨率补帧，自动切至 \(lower == .p1080 ? "1080p" : "720p") 60fps"
                        } else {
                            self.vtNote = "VT 会话创建失败：\(error)"
                        }
                    }
                }
            }
        }
    }

    @available(iOS 26.0, *)
    private func handleMLStageFailure(_ stage: VTMLStage) {
        stage.failures += 1
        guard stage.failures >= 10 else { return }
        refusedMLKeys.insert(stage.key)
        if (mlScalerBox as? VTMLStage) === stage { mlScalerBox = nil }
        if (mlInterpolatorBox as? VTMLStage) === stage {
            vtNote = "VT 运行连续失败/超时，已停用"
            mlInterpolatorBox = nil
            // Switch to Metal once for the rest of this stream instead of oscillating between engines.
            smoothEngine = .metal
        }
        if stage.successes < stage.failures {
            let saved = Self.sharedHealth.withLock { health -> VideoEnhancementHealth in
                health.failedAtOnce(stage.key, kind: stage.kind)
                return health
            }
            saved.save()
        }
    }

    @available(iOS 26.0, *)
    private func runAppleMLInterpolation(
        from last: QueuedFrame,
        to current: QueuedFrame,
        stage: VTMLStage
    ) -> [QueuedFrame]? {
        let slots = VideoFrameRateGrid.computeSlots(
            start: last.time.seconds,
            end: current.time.seconds,
            origin: gridOrigin,
            outputRate: itemGridRate,
            snap: activeSnap
        )
        guard !slots.isEmpty else { return nil }

        let phases = Array(Set(slots.map(\.phase).filter { $0 > 0 && $0 < 1 })).sorted()
        var madeMap: [Float: CVPixelBuffer] = [:]
        if !phases.isEmpty {
            let wanted = stage.interpolatedFrameCount
            guard wanted > 0 else { return nil }
            // Pair needing more in-betweens than the session makes: hold it once and grow the session.
            guard phases.count <= wanted else {
                mlObservedMaxPhases = max(mlObservedMaxPhases, min(3, phases.count))
                return holdFrames(from: last, to: current)
            }

            // Pad to the session's frame count with filler phases whose outputs are discarded.
            var requested = phases
            let fillers: [Float] = [0.5, 0.25, 0.75, 0.125, 0.875, 0.375, 0.625]
            for filler in fillers where requested.count < wanted {
                if !requested.contains(where: { abs($0 - filler) < 0.02 }) {
                    requested.append(filler)
                }
            }
            guard requested.count == wanted else { return nil }
            requested.sort()

            let start = last.time.seconds
            let span = current.time.seconds - start
            guard let sourceFrame = VTFrameProcessorFrame(buffer: current.work ?? current.buffer, presentationTimeStamp: current.time),
                  let priorFrame = VTFrameProcessorFrame(buffer: last.work ?? last.buffer, presentationTimeStamp: last.time) else {
                return nil
            }
            var buffers: [CVPixelBuffer] = []
            var destinations: [VTFrameProcessorFrame] = []
            for phase in requested {
                guard let buf = stage.makeOutputBuffer(),
                      let dest = VTFrameProcessorFrame(
                        buffer: buf,
                        presentationTimeStamp: CMTime(seconds: start + Double(phase) * span, preferredTimescale: 90_000)
                      ) else {
                    return nil
                }
                buffers.append(buf)
                destinations.append(dest)
            }
            guard let params = VTLowLatencyFrameInterpolationParameters(
                sourceFrame: sourceFrame,
                previousFrame: priorFrame,
                interpolationPhase: requested,
                destinationFrames: destinations
            ), stage.run(params, healthLock: Self.sharedHealth) else {
                return nil
            }

            var made: [CVPixelBuffer] = []
            for phase in phases {
                guard let idx = requested.firstIndex(of: phase) else { return nil }
                made.append(buffers[idx])
            }
            made = made.compactMap { stage.convertBack($0) }
            guard made.count == phases.count else { return nil }

            let sameSize = CVPixelBufferGetWidth(made[0]) == CVPixelBufferGetWidth(last.buffer)
                && CVPixelBufferGetHeight(made[0]) == CVPixelBufferGetHeight(last.buffer)
            #if canImport(Metal)
            let composedResult = sameSize ? nil : stillComposer?.compose(previous: last.buffer, next: current.buffer, made: made, phases: phases)
            #else
            let composedResult: [CVPixelBuffer]? = nil
            #endif
            let composed: [CVPixelBuffer]
            if let composedResult {
                composed = composedResult
            } else if sameSize {
                composed = made
            } else {
                // Never mix reduced-size synthesized frames with full-size real frames.
                return nil
            }

            for (phase, buf) in zip(phases, composed) {
                CVBufferPropagateAttachments(current.buffer, buf)
                madeMap[phase] = buf
            }
        }

        return slots.map { slot in
            let cm = CMTime(seconds: slot.time, preferredTimescale: 90_000)
            if slot.phase > 0 && slot.phase < 1, let made = madeMap[slot.phase] {
                return QueuedFrame(buffer: made, time: cm, isReal: false)
            }
            return QueuedFrame(buffer: slot.phase < 0.5 ? last.buffer : current.buffer, time: cm, isReal: true)
        }
    }

    /// Research doc P0: the VT call no longer blocks the frame pipeline. Real frames are queued on their grid
    /// slots immediately; the in-betweens are computed on `mlQueue` (at most one pair in flight) and inserted
    /// into the presenter queue by PTS when they come back. Late results are dropped — the previous frame simply
    /// stays on screen one slot longer — and a busy engine skips the pair instead of making later frames wait.
    @available(iOS 26.0, *)
    private func submitAppleMLInterpolation(
        from last: QueuedFrame,
        to current: QueuedFrame,
        stage: VTMLStage,
        tag: String
    ) -> MLSubmitOutcome {
        let slots = VideoFrameRateGrid.computeSlots(
            start: last.time.seconds,
            end: current.time.seconds,
            origin: gridOrigin,
            outputRate: itemGridRate,
            snap: activeSnap
        )
        guard !slots.isEmpty else { return .notNeeded }
        let phases = Array(Set(slots.map(\.phase).filter { $0 > 0 && $0 < 1 })).sorted()
        guard !phases.isEmpty else { return .notNeeded }
        let wanted = stage.interpolatedFrameCount
        guard wanted > 0 else { return .failed }
        guard phases.count <= wanted else {
            mlObservedMaxPhases = max(mlObservedMaxPhases, min(3, phases.count))
            return .notNeeded
        }
        guard !mlJobInFlight else { return .busy }

        var requested = phases
        let fillers: [Float] = [0.5, 0.25, 0.75, 0.125, 0.875, 0.375, 0.625]
        for filler in fillers where requested.count < wanted {
            if !requested.contains(where: { abs($0 - filler) < 0.02 }) {
                requested.append(filler)
            }
        }
        guard requested.count == wanted else { return .failed }
        requested.sort()

        let start = last.time.seconds
        let span = current.time.seconds - start
        guard let sourceFrame = VTFrameProcessorFrame(buffer: current.work ?? current.buffer, presentationTimeStamp: current.time),
              let priorFrame = VTFrameProcessorFrame(buffer: last.work ?? last.buffer, presentationTimeStamp: last.time) else {
            return .failed
        }
        var buffers: [CVPixelBuffer] = []
        var destinations: [VTFrameProcessorFrame] = []
        for phase in requested {
            guard let buf = stage.makeOutputBuffer(),
                  let dest = VTFrameProcessorFrame(
                    buffer: buf,
                    presentationTimeStamp: CMTime(seconds: start + Double(phase) * span, preferredTimescale: 90_000)
                  ) else {
                return .failed
            }
            buffers.append(buf)
            destinations.append(dest)
        }
        guard let params = VTLowLatencyFrameInterpolationParameters(
            sourceFrame: sourceFrame,
            previousFrame: priorFrame,
            interpolationPhase: requested,
            destinationFrames: destinations
        ) else {
            return .failed
        }

        var slotTimes: [Float: Double] = [:]
        for slot in slots where slot.phase > 0 && slot.phase < 1 {
            slotTimes[slot.phase] = slot.time
        }
        let picks: [(phase: Float, index: Int)] = phases.compactMap { p in
            requested.firstIndex(of: p).map { (phase: p, index: $0) }
        }
        guard picks.count == phases.count else { return .failed }

        let realSlots = slots
            .filter { !($0.phase > 0 && $0.phase < 1) }
            .map { slot in
                QueuedFrame(
                    buffer: slot.phase < 0.5 ? last.buffer : current.buffer,
                    time: CMTime(seconds: slot.time, preferredTimescale: 90_000),
                    isReal: true
                )
            }

        mlJobInFlight = true
        let outputBuffers = buffers
        let phaseSlotTimes = slotTimes
        let generation = mlGeneration
        let health = Self.sharedHealth
        let attachSource = current.buffer
        let expectW = CVPixelBufferGetWidth(last.buffer)
        let expectH = CVPixelBufferGetHeight(last.buffer)
        let prevFull = last.buffer
        let nextFull = current.buffer
        #if canImport(Metal)
        let composer = ensureStillComposer()
        #endif
        let submittedAt = CACurrentMediaTime()
        mlQueue.async { [weak self] in
            var made: [(time: Double, buffer: CVPixelBuffer)]?
            if stage.run(params, healthLock: health) {
                var rawBuffers: [CVPixelBuffer] = []
                var rawPhases: [Float] = []
                var rawTimes: [Double] = []
                var valid = true
                for pick in picks {
                    guard let time = phaseSlotTimes[pick.phase],
                          let back = stage.convertBack(outputBuffers[pick.index]) else {
                        valid = false
                        break
                    }
                    rawBuffers.append(back)
                    rawPhases.append(pick.phase)
                    rawTimes.append(time)
                }
                if valid, !rawBuffers.isEmpty {
                    let sameSize = CVPixelBufferGetWidth(rawBuffers[0]) == expectW
                        && CVPixelBufferGetHeight(rawBuffers[0]) == expectH
                    let finalBuffers: [CVPixelBuffer]?
                    if sameSize {
                        finalBuffers = rawBuffers
                    } else {
                        #if canImport(Metal)
                        // 4K work-copy path: compose 1080p/720p VT motion frame into full-res 4K with 10-bit-safe Metal composer
                        finalBuffers = composer?.compose(previous: prevFull, next: nextFull, made: rawBuffers, phases: rawPhases)
                        #else
                        finalBuffers = nil
                        #endif
                    }
                    if let finalBuffers, finalBuffers.count == rawTimes.count {
                        var out: [(time: Double, buffer: CVPixelBuffer)] = []
                        for (time, buf) in zip(rawTimes, finalBuffers) {
                            guard CVPixelBufferGetWidth(buf) == expectW,
                                  CVPixelBufferGetHeight(buf) == expectH else {
                                out = []
                                break
                            }
                            CVBufferPropagateAttachments(attachSource, buf)
                            out.append((time: time, buffer: buf))
                        }
                        made = out.isEmpty ? nil : out
                    }
                }
            }
            let elapsedMs = (CACurrentMediaTime() - submittedAt) * 1000
            let finished = made
            self?.processQueue.async { [weak self] in
                self?.completeAppleMLInterpolation(finished, generation: generation, stage: stage, tag: tag, elapsedMs: elapsedMs)
            }
        }
        return .submitted(realSlots)
    }

    @available(iOS 26.0, *)
    private func completeAppleMLInterpolation(
        _ result: [(time: Double, buffer: CVPixelBuffer)]?,
        generation: Int,
        stage: VTMLStage,
        tag: String,
        elapsedMs: Double
    ) {
        // A seek / flush happened while VT was working: these frames belong to the old timeline.
        guard generation == mlGeneration else { return }
        mlJobInFlight = false
        guard var made = result, !made.isEmpty else {
            diagHeldPairs += 1
            handleMLStageFailure(stage)
            return
        }
        // Consecutive-failure counter: one slow call no longer counts towards destroying the session.
        stage.failures = 0
        mlJobs += 1
        if lastMLStageKey != stage.key {
            lastMLStageKey = stage.key
            mlPairMsEMA = 0
        }
        if stage.successes > 5 {
            mlPairMsEMA = mlPairMsEMA <= 0 ? elapsedMs : mlPairMsEMA * 0.9 + elapsedMs * 0.1
        }
        // Keep true 60fps by stepping down VT work resolution (Native 4K -> 1080p -> 720p) if per-pair latency
        // exceeds 78% of a source frame interval, instead of dropping back to 30fps.
        let pairBudgetMs = ((sourceInterval ?? (1.0 / 24.0)) * 1000.0 / max(gridPlaybackSpeed, 1.0)) * 0.78
        if options.outputRate > 45, stage.successes > 20, mlPairMsEMA > pairBudgetMs {
            if let lower = workTier.nextLower {
                workTier = lower
                mlInterpolatorBox = nil
                mlPairMsEMA = 0
                vtNote = "单帧耗时偏高，自动切至 \(lower == .p1080 ? "1080p" : "720p") 稳 60fps"
            }
        }

        #if canImport(Metal)
        if realsHadCAS, let enhancer = ensureMetalEnhancer() {
            made = made.map { item in (time: item.time, buffer: enhancer.enhance(item.buffer) ?? item.buffer) }
        }
        if realsHadHDR {
            guard let hdrConv = ensureMetalHDRConverter(),
                  let converted = hdrConv.convert(made.map(\.buffer), strength: options.hdrStrength),
                  converted.count == made.count else { return }
            made = zip(made, converted).map { (time: $0.time, buffer: $1) }
        }
        #endif

        smoothHold = Self.liveHoldFrames
        smoothTag = tag
        guard timebaseReady else { return }
        let now = CMTimebaseGetTime(sink.timebase).seconds
        guard now.isFinite else { return }
        let rate = max(20.0, itemGridRate)
        let duration = CMTime(seconds: 1.0 / rate, preferredTimescale: 90_000)
        var inserted = 0
        pendingLock.lock()
        for item in made {
            // Already due / already behind what the layer was given: showing it now would step backwards.
            guard item.time > now + 0.004, item.time > lastEnqueuedPTS else {
                diagLate += 1
                continue
            }
            guard let sample = Self.makeScheduledSampleBuffer(
                buffer: item.buffer,
                pts: CMTime(seconds: item.time, preferredTimescale: 90_000),
                duration: duration,
                displayImmediately: false
            ) else { continue }
            let idx = pending.firstIndex { CMSampleBufferGetPresentationTimeStamp($0.sample).seconds > item.time } ?? pending.count
            pending.insert((sample: sample, isReal: false), at: idx)
            inserted += 1
        }
        pendingLock.unlock()
        if inserted > 0 {
            resumePresentTimerIfNeeded()
        }
        shownCount += inserted
    }

    @available(iOS 26.0, *)
    private func runAppleMLSuperResolution(frame: QueuedFrame, stage: VTMLStage) -> QueuedFrame? {
        guard let outBuf = stage.makeOutputBuffer(),
              let input = stage.takes(frame.buffer) ? frame.buffer : stage.copyToStageLayout(frame.buffer),
              let source = VTFrameProcessorFrame(buffer: input, presentationTimeStamp: frame.time),
              let dest = VTFrameProcessorFrame(buffer: outBuf, presentationTimeStamp: frame.time) else {
            return nil
        }
        let params = VTLowLatencySuperResolutionScalerParameters(sourceFrame: source, destinationFrame: dest)
        guard stage.run(params, healthLock: Self.sharedHealth),
              let back = stage.convertBack(outBuf) else { return nil }
        CVBufferPropagateAttachments(frame.buffer, back)
        return QueuedFrame(buffer: back, time: frame.time, isReal: frame.isReal)
    }
    #endif

    // MARK: Static Frame Helpers

    static func isBufferHDR(_ buffer: CVPixelBuffer) -> Bool {
        let attachments = CVBufferCopyAttachments(buffer, .shouldPropagate) as? [String: Any]
        guard let transfer = attachments?[kCVImageBufferTransferFunctionKey as String] as? String else {
            return false
        }
        return transfer == kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String
            || transfer == kCVImageBufferTransferFunction_ITU_R_2100_HLG as String
    }

    /// Scene-cut detector using 32-bin sparse luma histogram + mean luma delta so cuts hold sharply instead of morphing.
    private static func detectSceneCut(_ a: CVPixelBuffer, _ b: CVPixelBuffer) -> Bool {
        guard CVPixelBufferGetWidth(a) == CVPixelBufferGetWidth(b),
              CVPixelBufferGetHeight(a) == CVPixelBufferGetHeight(b) else {
            return true
        }
        CVPixelBufferLockBaseAddress(a, .readOnly)
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(a, .readOnly)
            CVPixelBufferUnlockBaseAddress(b, .readOnly)
        }
        guard let pa = CVPixelBufferGetBaseAddressOfPlane(a, 0)?.assumingMemoryBound(to: UInt8.self),
              let pb = CVPixelBufferGetBaseAddressOfPlane(b, 0)?.assumingMemoryBound(to: UInt8.self) else {
            return false
        }
        let ra = CVPixelBufferGetBytesPerRowOfPlane(a, 0)
        let rb = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        let width = CVPixelBufferGetWidthOfPlane(a, 0)
        let height = CVPixelBufferGetHeightOfPlane(a, 0)
        let step = max(4, Int((Double(width * height) / 15_000.0).squareRoot()))

        var ha = [Int](repeating: 0, count: 32)
        var hb = [Int](repeating: 0, count: 32)
        var totalDiff = 0
        var highDeltaCount = 0
        var count = 0

        for y in stride(from: 0, to: height, by: step) {
            for x in stride(from: 0, to: width, by: step) {
                let va = Int(pa[y * ra + x])
                let vb = Int(pb[y * rb + x])
                ha[va >> 3] += 1
                hb[vb >> 3] += 1
                let delta = abs(va - vb)
                totalDiff += delta
                if delta > 26 { highDeltaCount += 1 }
                count += 1
            }
        }
        guard count > 0 else { return false }
        let histDiff = Double(zip(ha, hb).reduce(0) { $0 + abs($1.0 - $1.1) }) / Double(count)
        let meanDiff = Double(totalDiff) / Double(count)
        let highDeltaRatio = Double(highDeltaCount) / Double(count)
        return VideoFrameRateGrid.isHardSceneCut(
            histDiff: histDiff,
            meanDiff: meanDiff,
            highDeltaRatio: highDeltaRatio
        )
    }

    private static func makeScheduledSampleBuffer(
        buffer: CVPixelBuffer,
        pts: CMTime,
        duration: CMTime,
        displayImmediately: Bool
    ) -> CMSampleBuffer? {
        var formatDesc: CMVideoFormatDescription?
        let fmtStatus = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: buffer,
            formatDescriptionOut: &formatDesc
        )
        guard fmtStatus == noErr, let formatDesc else { return nil }
        var timing = CMSampleTimingInfo(
            duration: duration,
            presentationTimeStamp: pts,
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        let status = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: buffer,
            formatDescription: formatDesc,
            sampleTiming: &timing,
            sampleBufferOut: &sample
        )
        guard status == noErr, let sample else { return nil }
        if displayImmediately,
           let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] {
            attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        return sample
    }
}

// MARK: - Apple iOS 26 VideoToolbox ML Frame Processor Wrapper

#if !targetEnvironment(simulator)
/// Uses the decoder's format when the processor accepts it, else the closest supported 4:2:0 format.
private func vtPickStageFormat<S: Sequence>(source: OSType, supported: S) -> OSType? where S.Element == OSType {
    let list = Array(supported)
    if list.contains(source) { return source }
    let preferred: [OSType] = [
        kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
        kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
    ]
    for candidate in preferred where list.contains(candidate) {
        return candidate
    }
    return list.first
}

private enum VTStageError: Error {
    case unsupported
    case unsupportedFormat
    case poolCreationFailed
}

@available(iOS 26.0, *)
private final class VTMLStage: @unchecked Sendable {
    let key: String
    let kind: VideoEnhancementHealth.Kind
    let sourceSize: (width: Int, height: Int)
    let interpolatedFrameCount: Int
    var failures: Int = 0
    private(set) var successes: Int = 0

    private let processor = VTFrameProcessor()
    private let outputPool: CVPixelBufferPool
    private let sourceAttributes: [String: Any]
    private let pixelFormat: OSType
    /// Decoder format: outputs are converted back to it so the display layer never sees mixed formats.
    private let returnFormat: OSType
    private var backPool: (width: Int, height: Int, pool: CVPixelBufferPool)?
    private var backTransfer: VTPixelTransferSession?
    private var sourcePool: CVPixelBufferPool?
    private var transferSession: VTPixelTransferSession?

    init(
        key: String,
        kind: VideoEnhancementHealth.Kind,
        configuration: any VTFrameProcessorConfiguration,
        destinationAttributes: [String: Any],
        sourceSize: (width: Int, height: Int),
        outputWidth: Int,
        outputHeight: Int,
        format: OSType,
        returnFormat: OSType? = nil,
        interpolatedFrameCount: Int = 0
    ) throws {
        self.key = key
        self.interpolatedFrameCount = interpolatedFrameCount
        self.kind = kind
        self.sourceSize = sourceSize
        self.pixelFormat = format
        self.returnFormat = returnFormat ?? format
        self.sourceAttributes = configuration.sourcePixelBufferAttributes

        var attrs = destinationAttributes
        attrs[kCVPixelBufferWidthKey as String] = outputWidth
        attrs[kCVPixelBufferHeightKey as String] = outputHeight
        attrs[kCVPixelBufferPixelFormatTypeKey as String] = format
        attrs[kCVPixelBufferIOSurfacePropertiesKey as String] = attrs[kCVPixelBufferIOSurfacePropertiesKey as String] ?? [String: String]()
        attrs[kCVPixelBufferMetalCompatibilityKey as String] = true

        let poolAttrs: [String: Any] = [
            kCVPixelBufferPoolMinimumBufferCountKey as String: 8
        ]
        var pool: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttrs as CFDictionary, attrs as CFDictionary, &pool) == kCVReturnSuccess,
              let pool else {
            throw VTStageError.poolCreationFailed
        }
        self.outputPool = pool
        try processor.startSession(configuration: configuration)
    }

    deinit {
        processor.endSession()
    }

    func accepts(_ buffer: CVPixelBuffer) -> Bool {
        CVPixelBufferGetWidth(buffer) == sourceSize.width && CVPixelBufferGetHeight(buffer) == sourceSize.height
    }

    func takes(_ buffer: CVPixelBuffer) -> Bool {
        guard accepts(buffer) else { return false }
        guard CVPixelBufferGetPixelFormatType(buffer) == pixelFormat else { return false }
        var left = 0, right = 0, top = 0, bottom = 0
        CVPixelBufferGetExtendedPixels(buffer, &left, &right, &top, &bottom)
        func expected(_ key: CFString) -> Int {
            (sourceAttributes[key as String] as? NSNumber)?.intValue ?? 0
        }
        return left == expected(kCVPixelBufferExtendedPixelsLeftKey)
            && right == expected(kCVPixelBufferExtendedPixelsRightKey)
            && top == expected(kCVPixelBufferExtendedPixelsTopKey)
            && bottom == expected(kCVPixelBufferExtendedPixelsBottomKey)
    }

    func makeOutputBuffer() -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, outputPool, &buffer)
        return buffer
    }

    func copyToStageLayout(_ buffer: CVPixelBuffer) -> CVPixelBuffer? {
        if sourcePool == nil {
            var attrs = sourceAttributes
            attrs[kCVPixelBufferWidthKey as String] = sourceSize.width
            attrs[kCVPixelBufferHeightKey as String] = sourceSize.height
            attrs[kCVPixelBufferPixelFormatTypeKey as String] = pixelFormat
            attrs[kCVPixelBufferIOSurfacePropertiesKey as String] = attrs[kCVPixelBufferIOSurfacePropertiesKey as String] ?? [String: String]()
            attrs[kCVPixelBufferMetalCompatibilityKey as String] = true
            let poolAttrs: [String: Any] = [
                kCVPixelBufferPoolMinimumBufferCountKey as String: 8
            ]
            CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttrs as CFDictionary, attrs as CFDictionary, &sourcePool)
        }
        if transferSession == nil {
            VTPixelTransferSessionCreate(allocator: kCFAllocatorDefault, pixelTransferSessionOut: &transferSession)
        }
        var copy: CVPixelBuffer?
        if let sourcePool {
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, sourcePool, &copy)
        }
        guard let transferSession,
              let copy,
              VTPixelTransferSessionTransferImage(transferSession, from: buffer, to: copy) == noErr else {
            return nil
        }
        CVBufferPropagateAttachments(buffer, copy)
        return copy
    }

    /// Converts a processor output back to the decoder's pixel format.
    func convertBack(_ buffer: CVPixelBuffer) -> CVPixelBuffer? {
        guard CVPixelBufferGetPixelFormatType(buffer) != returnFormat else { return buffer }
        let w = CVPixelBufferGetWidth(buffer)
        let h = CVPixelBufferGetHeight(buffer)
        if backPool == nil || backPool?.width != w || backPool?.height != h {
            let attrs: [String: Any] = [
                kCVPixelBufferWidthKey as String: w,
                kCVPixelBufferHeightKey as String: h,
                kCVPixelBufferPixelFormatTypeKey as String: returnFormat,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: String](),
                kCVPixelBufferMetalCompatibilityKey as String: true
            ]
            let poolAttrs: [String: Any] = [
                kCVPixelBufferPoolMinimumBufferCountKey as String: 8
            ]
            var made: CVPixelBufferPool?
            CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttrs as CFDictionary, attrs as CFDictionary, &made)
            backPool = made.map { (w, h, $0) }
        }
        if backTransfer == nil {
            VTPixelTransferSessionCreate(allocator: kCFAllocatorDefault, pixelTransferSessionOut: &backTransfer)
        }
        guard let pool = backPool?.pool, let session = backTransfer else { return nil }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &out)
        guard let out, VTPixelTransferSessionTransferImage(session, from: buffer, to: out) == noErr else { return nil }
        CVBufferPropagateAttachments(buffer, out)
        return out
    }

    func run(
        _ parameters: any VTFrameProcessorParameters,
        healthLock: OSAllocatedUnfairLock<VideoEnhancementHealth>
    ) -> Bool {
        let sem = DispatchSemaphore(value: 0)
        final class OutcomeBox: @unchecked Sendable { var error: Error? }
        let outcome = OutcomeBox()
        processor.process(parameters: parameters) { _, error in
            outcome.error = error
            sem.signal()
        }
        // The first calls load the model and can take longer; a too-short timeout used to count them as failures.
        let timeout: Double = successes < 3 ? 1.0 : 0.35
        guard sem.wait(timeout: .now() + timeout) == .success, outcome.error == nil else {
            return false
        }
        successes += 1
        if successes == 120 {
            let saved: VideoEnhancementHealth? = healthLock.withLock { health in
                guard !health.hasWorked(kind) else { return nil }
                health.markWorked(kind)
                return health
            }
            saved?.save()
        }
        return true
    }
}
#endif

// MARK: - Metal GPU Compute Shaders (iOS 16+ Universal Hardware Acceleration)

#if canImport(Metal)
private extension MTLComputeCommandEncoder {
    func dispatchUniformGrid(width: Int, height: Int) {
        dispatchThreadgroups(
            MTLSize(width: (width + 15) / 16, height: (height + 15) / 16, depth: 1),
            threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1)
        )
    }
}

/// Preserves crisp full-resolution pixels for subtitles, channel logos, and still backgrounds
/// while blending ML-interpolated frames only in moving regions (ported from tvbox-silicon).
private final class MetalStillRegionsComposer: @unchecked Sendable {
    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    kernel void stillMotion(texture2d<float, access::read> prev [[texture(0)]],
                            texture2d<float, access::read> next [[texture(1)]],
                            texture2d<float, access::write> out [[texture(2)]],
                            constant float &threshold [[buffer(0)]],
                            uint2 gid [[thread_position_in_grid]]) {
        if (gid.x >= out.get_width() || gid.y >= out.get_height()) return;
        int2 last = int2(prev.get_width(), prev.get_height()) - 1;
        float d = 0.0;
        for (int dy = -1; dy <= 1; dy++) {
            for (int dx = -1; dx <= 1; dx++) {
                uint2 p = uint2(clamp(int2(gid) * 2 + int2(dx, dy) * 2, int2(0), last));
                d = max(d, abs(prev.read(p).r - next.read(p).r));
            }
        }
        out.write(float4(smoothstep(threshold, threshold * 2.5, d)), gid);
    }
    kernel void stillCompose(texture2d<float, access::read> prev [[texture(0)]],
                             texture2d<float, access::read> next [[texture(1)]],
                             texture2d<float, access::sample> made [[texture(2)]],
                             texture2d<float, access::sample> moving [[texture(3)]],
                             texture2d<float, access::write> out [[texture(4)]],
                             constant float &phase [[buffer(0)]],
                             uint2 gid [[thread_position_in_grid]]) {
        uint2 size = uint2(out.get_width(), out.get_height());
        if (gid.x >= size.x || gid.y >= size.y) return;
        constexpr sampler linear(filter::linear, coord::normalized, address::clamp_to_edge);
        float2 uv = (float2(gid) + 0.5) / float2(size);
        float4 real = phase < 0.5 ? prev.read(gid) : next.read(gid);
        out.write(mix(real, made.sample(linear, uv), moving.sample(linear, uv).r), gid);
    }
    """

    /// Lower threshold (0.016 vs old 0.04) with soft feather prevents patchy static/moving seams on smooth
    /// panoramic camera pans (e.g. sky/meadows) while still keeping stationary subtitles & logos razor sharp.
    private static let threshold: Float = 0.016
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let motionPipeline: MTLComputePipelineState
    private let composePipeline: MTLComputePipelineState
    private let cache: CVMetalTextureCache
    private var pool: (width: Int, height: Int, format: OSType, pool: CVPixelBufferPool)?
    private var motionTexture: MTLTexture?

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let lib = try? device.makeLibrary(source: Self.shader, options: nil),
              let fMotion = lib.makeFunction(name: "stillMotion"),
              let fCompose = lib.makeFunction(name: "stillCompose"),
              let pMotion = try? device.makeComputePipelineState(function: fMotion),
              let pCompose = try? device.makeComputePipelineState(function: fCompose) else {
            return nil
        }
        var cache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache) == kCVReturnSuccess,
              let cache else {
            return nil
        }
        self.device = device
        self.queue = queue
        self.motionPipeline = pMotion
        self.composePipeline = pCompose
        self.cache = cache
    }

    func compose(previous: CVPixelBuffer, next: CVPixelBuffer, made: [CVPixelBuffer], phases: [Float]) -> [CVPixelBuffer]? {
        let width = CVPixelBufferGetWidth(previous)
        let height = CVPixelBufferGetHeight(previous)
        guard CVPixelBufferGetPlaneCount(previous) == 2,
              CVPixelBufferGetWidth(next) == width,
              CVPixelBufferGetHeight(next) == height,
              let map = ensureMotionMap(width: (width + 1) / 2, height: (height + 1) / 2),
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeComputeCommandEncoder() else {
            return nil
        }

        var keep: [CVMetalTexture] = []
        var planes: [[MTLTexture]] = []
        for plane in 0...1 {
            guard let tPrev = makeTexture(previous, plane: plane, keep: &keep),
                  let tNext = makeTexture(next, plane: plane, keep: &keep) else {
                enc.endEncoding()
                return nil
            }
            planes.append([tPrev, tNext])
        }

        enc.setComputePipelineState(motionPipeline)
        enc.setTexture(planes[0][0], index: 0)
        enc.setTexture(planes[0][1], index: 1)
        enc.setTexture(map, index: 2)
        var threshold = Self.threshold
        enc.setBytes(&threshold, length: MemoryLayout<Float>.size, index: 0)
        enc.dispatchUniformGrid(width: map.width, height: map.height)

        var outputs: [CVPixelBuffer] = []
        enc.setComputePipelineState(composePipeline)
        for (buf, phase) in zip(made, phases) {
            guard CVPixelBufferGetPlaneCount(buf) == 2,
                  let out = makeBuffer(width: width, height: height, format: CVPixelBufferGetPixelFormatType(previous)) else {
                enc.endEncoding()
                return nil
            }
            for plane in 0...1 {
                guard let tMade = makeTexture(buf, plane: plane, keep: &keep),
                      let tOut = makeTexture(out, plane: plane, keep: &keep) else {
                    enc.endEncoding()
                    return nil
                }
                enc.setTexture(planes[plane][0], index: 0)
                enc.setTexture(planes[plane][1], index: 1)
                enc.setTexture(tMade, index: 2)
                enc.setTexture(map, index: 3)
                enc.setTexture(tOut, index: 4)
                var p = phase
                enc.setBytes(&p, length: MemoryLayout<Float>.size, index: 0)
                enc.dispatchUniformGrid(width: tOut.width, height: tOut.height)
            }
            CVBufferPropagateAttachments(previous, out)
            outputs.append(out)
        }

        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()
        withExtendedLifetime(keep) {}
        return cmd.status == .completed ? outputs : nil
    }

    private func ensureMotionMap(width: Int, height: Int) -> MTLTexture? {
        if let motionTexture, motionTexture.width == width, motionTexture.height == height {
            return motionTexture
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: width, height: height, mipmapped: false)
        desc.usage = [.shaderRead, .shaderWrite]
        desc.storageMode = .private
        motionTexture = device.makeTexture(descriptor: desc)
        return motionTexture
    }

    private func makeTexture(_ buffer: CVPixelBuffer, plane: Int, keep: inout [CVMetalTexture]) -> MTLTexture? {
        let pixelFormat = CVPixelBufferGetPixelFormatType(buffer)
        let metalFormat: MTLPixelFormat
        if Video4KSmoothPlanner.is10BitBiPlanar(pixelFormat) {
            metalFormat = (plane == 0) ? .r16Unorm : .rg16Unorm
        } else if Video4KSmoothPlanner.is8BitBiPlanar(pixelFormat) {
            metalFormat = (plane == 0) ? .r8Unorm : .rg8Unorm
        } else {
            return nil
        }
        var cvTex: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            cache,
            buffer,
            nil,
            metalFormat,
            CVPixelBufferGetWidthOfPlane(buffer, plane),
            CVPixelBufferGetHeightOfPlane(buffer, plane),
            plane,
            &cvTex
        )
        guard let cvTex, let tex = CVMetalTextureGetTexture(cvTex) else { return nil }
        keep.append(cvTex)
        return tex
    }

    private func makeBuffer(width: Int, height: Int, format: OSType) -> CVPixelBuffer? {
        if pool?.width != width || pool?.height != height || pool?.format != format {
            var made: CVPixelBufferPool?
            let poolAttrs: [String: Any] = [
                kCVPixelBufferPoolMinimumBufferCountKey as String: 8
            ]
            let attrs: [String: Any] = [
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferPixelFormatTypeKey as String: format,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: String](),
                kCVPixelBufferMetalCompatibilityKey as String: true
            ]
            CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttrs as CFDictionary, attrs as CFDictionary, &made)
            pool = made.map { (width, height, format, $0) }
        }
        guard let pool else { return nil }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool.pool, &out)
        return out
    }
}

private enum MetalInterpolationOutcome {
    /// `reliable == false`: many moving blocks have no trustworthy vector. The caller decides (with hysteresis)
    /// whether to show the synthesized frames or hold real ones; deciding per pair caused alternating cadence.
    case frames([CVPixelBuffer], reliable: Bool)
    case failed
}

/// Real-time Metal GPU motion-compensated (MEMC) frame interpolator (iOS 16–25, and fallback on iOS 26+).
/// v2 pipeline:
/// 1. Low-pass analysis luma at a fixed ~512px long edge, so the search range is resolution independent
///    (old version searched ±20 *full-res* pixels: fine for 480p, far too small for 1080p/4K pans).
/// 2. Predictive block matching: zero + previous-pair (temporal) predictor + 3-level hierarchical search,
///    with a smoothness penalty, then sub-texel refinement on full-res luma.
/// 3. Outlier-rejecting vector smoothing that keeps vectors unshrunk (the old version scaled vectors by
///    confidence, i.e. under-compensated motion = blur/judder).
/// 4. Whole-pair reliability vote on GPU: if the field is mostly untrustworthy, the pair is held instead of
///    producing a patchwork of warped/unwarped regions (the visible "tearing").
/// 5. Warp with phase-weighted bidirectional blend; static pixels (subtitles, logos) stay untouched.
private final class MetalMotionInterpolator: @unchecked Sendable {
    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    struct FlowParams {
        float2 analysisTexel;
        float2 fullTexel;
        float fullStep;
        float hasPrior;
    };

    kernel void downsampleLuma(texture2d<float, access::sample> src [[texture(0)]],
                               texture2d<float, access::write> dst [[texture(1)]],
                               uint2 gid [[thread_position_in_grid]]) {
        uint2 size = uint2(dst.get_width(), dst.get_height());
        if (gid.x >= size.x || gid.y >= size.y) return;
        constexpr sampler lin(filter::linear, coord::normalized, address::clamp_to_edge);
        float2 cell = 1.0 / float2(size);
        float2 origin = float2(gid) * cell;
        float sum = 0.0;
        for (int j = 0; j < 4; j++) {
            for (int i = 0; i < 4; i++) {
                float2 uv = origin + (float2(float(i), float(j)) + 0.5) * 0.25 * cell;
                sum += src.sample(lin, uv).r;
            }
        }
        dst.write(float4(sum * 0.0625, 0.0, 0.0, 1.0), gid);
    }

    static float blockCost(texture2d<float, access::sample> a,
                           texture2d<float, access::sample> b,
                           sampler s,
                           float2 uv,
                           float2 cand,
                           float2 tap) {
        float sad = 0.0;
        for (int by = -1; by <= 1; by++) {
            for (int bx = -1; bx <= 1; bx++) {
                float2 o = float2(float(bx), float(by)) * tap;
                sad += abs(a.sample(s, uv + o - cand * 0.5).r - b.sample(s, uv + o + cand * 0.5).r);
            }
        }
        return sad * (1.0 / 9.0);
    }

    kernel void estimateFlow(texture2d<float, access::sample> aPrev [[texture(0)]],
                             texture2d<float, access::sample> aNext [[texture(1)]],
                             texture2d<float, access::sample> fPrev [[texture(2)]],
                             texture2d<float, access::sample> fNext [[texture(3)]],
                             texture2d<float, access::read> prior [[texture(4)]],
                             texture2d<float, access::write> mvOut [[texture(5)]],
                             constant FlowParams &p [[buffer(0)]],
                             device atomic_uint *counters [[buffer(1)]],
                             uint2 gid [[thread_position_in_grid]]) {
        uint2 size = uint2(mvOut.get_width(), mvOut.get_height());
        if (gid.x >= size.x || gid.y >= size.y) return;
        constexpr sampler lin(filter::linear, coord::normalized, address::clamp_to_edge);
        float2 uv = (float2(gid) + 0.5) / float2(size);
        float2 at = p.analysisTexel;
        float2 tap = at * 2.0;

        float staticDiff = 0.0;
        for (int dy = -1; dy <= 1; dy++) {
            for (int dx = -1; dx <= 1; dx++) {
                float2 o = float2(float(dx), float(dy)) * at;
                staticDiff = max(staticDiff, abs(aPrev.sample(lin, uv + o).r - aNext.sample(lin, uv + o).r));
            }
        }
        float movingMask = smoothstep(0.02, 0.06, staticDiff);
        if (movingMask < 0.01) {
            mvOut.write(float4(0.0), gid);
            return;
        }
        bool counted = movingMask > 0.5;
        if (counted) {
            atomic_fetch_add_explicit(&counters[0], 1u, memory_order_relaxed);
        }

        float2 pred = p.hasPrior > 0.5 ? prior.read(gid).xy : float2(0.0);
        const float lambda = 0.0004;

        float2 best = float2(0.0);
        float bestCost = blockCost(aPrev, aNext, lin, uv, float2(0.0), tap) * 0.92 + lambda * length(pred / at);
        if (p.hasPrior > 0.5) {
            float c = blockCost(aPrev, aNext, lin, uv, pred, tap) * 0.96;
            if (c < bestCost) {
                bestCost = c;
                best = pred;
            }
        }

        // Coarse 5x5 grid, step 6 analysis texels (about +-12 texels = +-45px @1080p, +-90px @4K)
        for (int sy = -2; sy <= 2; sy++) {
            for (int sx = -2; sx <= 2; sx++) {
                if (sx == 0 && sy == 0) continue;
                float2 cand = float2(float(sx), float(sy)) * 6.0 * at;
                float c = blockCost(aPrev, aNext, lin, uv, cand, tap) + lambda * length((cand - pred) / at);
                if (c < bestCost) {
                    bestCost = c;
                    best = cand;
                }
            }
        }

        // Rings at step 3 and step 1 around the running best
        float ringSteps[2] = {3.0, 1.0};
        for (int k = 0; k < 2; k++) {
            float2 center = best;
            for (int ry = -1; ry <= 1; ry++) {
                for (int rx = -1; rx <= 1; rx++) {
                    if (rx == 0 && ry == 0) continue;
                    float2 cand = center + float2(float(rx), float(ry)) * ringSteps[k] * at;
                    float c = blockCost(aPrev, aNext, lin, uv, cand, tap) + lambda * length((cand - pred) / at);
                    if (c < bestCost) {
                        bestCost = c;
                        best = cand;
                    }
                }
            }
        }

        // Sub-texel refinement on full-resolution luma
        float2 ft = p.fullTexel;
        float2 refined = best;
        float fullCost = blockCost(fPrev, fNext, lin, uv, refined, tap);
        float fineSteps[2] = {p.fullStep, 1.0};
        for (int k = 0; k < 2; k++) {
            if (k == 0 && p.fullStep <= 1.01) continue;
            float2 center = refined;
            for (int ry = -1; ry <= 1; ry++) {
                for (int rx = -1; rx <= 1; rx++) {
                    if (rx == 0 && ry == 0) continue;
                    float2 cand = center + float2(float(rx), float(ry)) * fineSteps[k] * ft;
                    float c = blockCost(fPrev, fNext, lin, uv, cand, tap);
                    if (c < fullCost) {
                        fullCost = c;
                        refined = cand;
                    }
                }
            }
        }

        float confidence = 1.0 - smoothstep(0.035, 0.10, fullCost);
        if (counted && confidence < 0.35) {
            atomic_fetch_add_explicit(&counters[1], 1u, memory_order_relaxed);
        }
        mvOut.write(float4(refined.x, refined.y, confidence, movingMask), gid);
    }

    kernel void smoothFlow(texture2d<float, access::read> mvIn [[texture(0)]],
                           texture2d<float, access::write> mvOut [[texture(1)]],
                           uint2 gid [[thread_position_in_grid]]) {
        uint2 size = uint2(mvOut.get_width(), mvOut.get_height());
        if (gid.x >= size.x || gid.y >= size.y) return;

        float4 center = mvIn.read(gid);
        if (center.a < 0.01) {
            mvOut.write(float4(0.0), gid);
            return;
        }

        int2 pos = int2(gid);
        int2 last = int2(size) - 1;
        float2 sumFlow = float2(0.0);
        float sumWeight = 0.0;
        for (int dy = -1; dy <= 1; dy++) {
            for (int dx = -1; dx <= 1; dx++) {
                uint2 q = uint2(clamp(pos + int2(dx, dy), int2(0), last));
                float4 n = mvIn.read(q);
                float w = max(0.02, n.z * n.a) * ((dx == 0 && dy == 0) ? 2.0 : 1.0);
                sumFlow += n.xy * w;
                sumWeight += w;
            }
        }
        float2 meanFlow = sumFlow / max(sumWeight, 1e-4);
        float divergence = length((center.xy - meanFlow) * float2(size));
        float coherence = 1.0 - smoothstep(1.5, 4.0, divergence);
        // Outliers adopt the neighbourhood vector; coherent vectors keep their own (crisp motion edges).
        float2 flow = mix(meanFlow, center.xy, coherence);
        float conf = center.z * mix(0.6, 1.0, coherence);
        mvOut.write(float4(flow.x, flow.y, conf, center.a), gid);
    }

    kernel void warpInterpolate(texture2d<float, access::sample> prev [[texture(0)]],
                                texture2d<float, access::sample> next [[texture(1)]],
                                texture2d<float, access::sample> mvField [[texture(2)]],
                                texture2d<float, access::sample> prevY [[texture(3)]],
                                texture2d<float, access::sample> nextY [[texture(4)]],
                                texture2d<float, access::write> out [[texture(5)]],
                                constant float &phase [[buffer(0)]],
                                uint2 gid [[thread_position_in_grid]]) {
        uint2 size = uint2(out.get_width(), out.get_height());
        if (gid.x >= size.x || gid.y >= size.y) return;

        constexpr sampler lin(filter::linear, coord::normalized, address::clamp_to_edge);
        float2 uv = (float2(gid) + 0.5) / float2(size);
        float4 prevAt = prev.sample(lin, uv);
        float4 nextAt = next.sample(lin, uv);
        float4 nearest = phase < 0.5 ? prevAt : nextAt;

        float4 mv = mvField.sample(lin, uv);
        float movingMask = mv.a;
        if (movingMask < 0.01) {
            out.write(nearest, gid);
            return;
        }

        // Static pixels (subtitles, channel logos, still backgrounds) stay pixel-exact.
        float yP = prevY.sample(lin, uv).r;
        float yN = nextY.sample(lin, uv).r;
        if (abs(yP - yN) < 0.02) {
            out.write(nearest, gid);
            return;
        }

        float2 flow = mv.xy;
        float2 uvPrev = uv - flow * phase;
        float2 uvNext = uv + flow * (1.0 - phase);
        float yWP = prevY.sample(lin, uvPrev).r;
        float yWN = nextY.sample(lin, uvNext).r;
        float mcError = abs(yWP - yWN);
        float reliability = 1.0 - smoothstep(0.035, 0.10, mcError);
        float weight = clamp(movingMask * mv.z * reliability, 0.0, 1.0);

        // Temporal-distance weighted bidirectional blend: the nearer source frame dominates.
        // Lean on the temporally nearer source; averaging two slightly misaligned warps is what softens pans.
        float side = clamp((phase - 0.5) * 2.5 + 0.5, 0.0, 1.0);
        float4 warped = mix(prev.sample(lin, uvPrev), next.sample(lin, uvNext), side);
        // Near-binary choice: a pixel is either motion-compensated or the nearest real pixel. Partial alpha
        // mixes of warped and unwarped images (and prev/next blends) are what render as ghosting/double edges.
        // Pairs with too many unreliable blocks are already held whole by the reliability vote.
        float w = smoothstep(0.35, 0.65, weight);
        out.write(mix(nearest, warped, w), gid);
    }
    """

    private struct FlowParams {
        var analysisTexel: SIMD2<Float>
        var fullTexel: SIMD2<Float>
        var fullStep: Float
        var hasPrior: Float
    }

    /// Long edge of the motion-analysis plane (search radius is defined in analysis texels).
    private static let analysisLongEdge: Double = 512
    /// Share of moving blocks without a trustworthy vector above which the whole pair is held.
    private static let unreliableRejectRatio: Float = 0.45

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let downsamplePipeline: MTLComputePipelineState
    private let estimatePipeline: MTLComputePipelineState
    private let smoothPipeline: MTLComputePipelineState
    private let warpPipeline: MTLComputePipelineState
    private let cache: CVMetalTextureCache
    private let counterBuffer: MTLBuffer
    private var analysisPrev: MTLTexture?
    private var analysisNext: MTLTexture?
    private var mvRaw: MTLTexture?
    private var mvSmooth: MTLTexture?
    private var mvPrior: MTLTexture?
    private var priorValid: Bool = false
    private var pool: (width: Int, height: Int, format: OSType, pool: CVPixelBufferPool)?

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let lib = try? device.makeLibrary(source: Self.shader, options: nil),
              let fDown = lib.makeFunction(name: "downsampleLuma"),
              let fEst = lib.makeFunction(name: "estimateFlow"),
              let fSmooth = lib.makeFunction(name: "smoothFlow"),
              let fWarp = lib.makeFunction(name: "warpInterpolate"),
              let pDown = try? device.makeComputePipelineState(function: fDown),
              let pEst = try? device.makeComputePipelineState(function: fEst),
              let pSmooth = try? device.makeComputePipelineState(function: fSmooth),
              let pWarp = try? device.makeComputePipelineState(function: fWarp),
              let counters = device.makeBuffer(length: MemoryLayout<UInt32>.stride * 2, options: .storageModeShared) else {
            return nil
        }
        var cache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache) == kCVReturnSuccess,
              let cache else {
            return nil
        }
        self.device = device
        self.queue = queue
        self.downsamplePipeline = pDown
        self.estimatePipeline = pEst
        self.smoothPipeline = pSmooth
        self.warpPipeline = pWarp
        self.cache = cache
        self.counterBuffer = counters
    }

    /// Drops the temporal predictor (call on seeks, discontinuities and scene cuts).
    func invalidateHistory() {
        priorValid = false
    }

    func interpolate(previous: CVPixelBuffer, next: CVPixelBuffer, phases: [Float]) -> MetalInterpolationOutcome {
        let width = CVPixelBufferGetWidth(previous)
        let height = CVPixelBufferGetHeight(previous)
        guard width > 0, height > 0,
              CVPixelBufferGetPlaneCount(previous) == 2,
              CVPixelBufferGetPlaneCount(next) == 2,
              CVPixelBufferGetWidth(next) == width,
              CVPixelBufferGetHeight(next) == height else {
            return .failed
        }

        let scale = max(1.0, Double(max(width, height)) / Self.analysisLongEdge)
        let aw = max(16, Int((Double(width) / scale).rounded()))
        let ah = max(16, Int((Double(height) / scale).rounded()))
        guard ensureFlowTextures(width: aw, height: ah),
              let aPrev = analysisPrev,
              let aNext = analysisNext,
              let raw = mvRaw,
              let smooth = mvSmooth,
              let prior = mvPrior else {
            return .failed
        }

        var keep: [CVMetalTexture] = []
        var prevPlanes: [MTLTexture] = []
        var nextPlanes: [MTLTexture] = []
        for plane in 0...1 {
            guard let tPrev = makeTexture(previous, plane: plane, keep: &keep),
                  let tNext = makeTexture(next, plane: plane, keep: &keep) else {
                return .failed
            }
            prevPlanes.append(tPrev)
            nextPlanes.append(tNext)
        }

        let counters = counterBuffer.contents().bindMemory(to: UInt32.self, capacity: 2)
        counters[0] = 0
        counters[1] = 0

        guard let analysisCmd = queue.makeCommandBuffer(),
              let enc = analysisCmd.makeComputeCommandEncoder() else {
            return .failed
        }

        // Pass 1: low-pass analysis luma for both frames
        enc.setComputePipelineState(downsamplePipeline)
        enc.setTexture(prevPlanes[0], index: 0)
        enc.setTexture(aPrev, index: 1)
        enc.dispatchUniformGrid(width: aw, height: ah)
        enc.setTexture(nextPlanes[0], index: 0)
        enc.setTexture(aNext, index: 1)
        enc.dispatchUniformGrid(width: aw, height: ah)

        // Pass 2: predictive hierarchical block matching + full-res refinement
        var params = FlowParams(
            analysisTexel: SIMD2<Float>(1.0 / Float(aw), 1.0 / Float(ah)),
            fullTexel: SIMD2<Float>(1.0 / Float(width), 1.0 / Float(height)),
            fullStep: Float(max(1.0, scale * 0.5)),
            hasPrior: priorValid ? 1.0 : 0.0
        )
        enc.setComputePipelineState(estimatePipeline)
        enc.setTexture(aPrev, index: 0)
        enc.setTexture(aNext, index: 1)
        enc.setTexture(prevPlanes[0], index: 2)
        enc.setTexture(nextPlanes[0], index: 3)
        enc.setTexture(prior, index: 4)
        enc.setTexture(raw, index: 5)
        enc.setBytes(&params, length: MemoryLayout<FlowParams>.stride, index: 0)
        enc.setBuffer(counterBuffer, offset: 0, index: 1)
        enc.dispatchUniformGrid(width: aw, height: ah)

        // Pass 3: outlier-rejecting vector smoothing
        enc.setComputePipelineState(smoothPipeline)
        enc.setTexture(raw, index: 0)
        enc.setTexture(smooth, index: 1)
        enc.dispatchUniformGrid(width: aw, height: ah)

        enc.endEncoding()
        analysisCmd.commit()
        analysisCmd.waitUntilCompleted()
        guard analysisCmd.status == .completed else {
            withExtendedLifetime(keep) {}
            return .failed
        }

        // This pair's field becomes the temporal predictor of the next pair.
        mvPrior = smooth
        mvSmooth = prior
        priorValid = true

        let moving = counters[0]
        let unreliable = counters[1]
        let total = UInt32(aw * ah)
        let reliable = !(moving > total / 50 && Float(unreliable) > Float(moving) * Self.unreliableRejectRatio)

        guard !phases.isEmpty else {
            withExtendedLifetime(keep) {}
            return .frames([], reliable: reliable)
        }

        // Pass 4: motion-compensated warp of Y and CbCr planes for every requested phase
        let format = CVPixelBufferGetPixelFormatType(previous)
        var outputs: [CVPixelBuffer] = []
        var outPlanes: [[MTLTexture]] = []
        for _ in phases {
            guard let out = makeBuffer(width: width, height: height, format: format),
                  let tOutY = makeTexture(out, plane: 0, keep: &keep),
                  let tOutUV = makeTexture(out, plane: 1, keep: &keep) else {
                withExtendedLifetime(keep) {}
                return .failed
            }
            outputs.append(out)
            outPlanes.append([tOutY, tOutUV])
        }

        guard let warpCmd = queue.makeCommandBuffer(),
              let wenc = warpCmd.makeComputeCommandEncoder() else {
            withExtendedLifetime(keep) {}
            return .failed
        }
        wenc.setComputePipelineState(warpPipeline)
        for (index, phase) in phases.enumerated() {
            for plane in 0...1 {
                let tOut = outPlanes[index][plane]
                wenc.setTexture(prevPlanes[plane], index: 0)
                wenc.setTexture(nextPlanes[plane], index: 1)
                wenc.setTexture(smooth, index: 2)
                wenc.setTexture(prevPlanes[0], index: 3)
                wenc.setTexture(nextPlanes[0], index: 4)
                wenc.setTexture(tOut, index: 5)
                var p = phase
                wenc.setBytes(&p, length: MemoryLayout<Float>.size, index: 0)
                wenc.dispatchUniformGrid(width: tOut.width, height: tOut.height)
            }
            CVBufferPropagateAttachments(previous, outputs[index])
        }
        wenc.endEncoding()
        warpCmd.commit()
        warpCmd.waitUntilCompleted()
        withExtendedLifetime(keep) {}
        return warpCmd.status == .completed ? .frames(outputs, reliable: reliable) : .failed
    }

    private func ensureFlowTextures(width: Int, height: Int) -> Bool {
        if let a = analysisPrev, a.width == width, a.height == height,
           analysisNext != nil, mvRaw != nil, mvSmooth != nil, mvPrior != nil {
            return true
        }
        priorValid = false
        func make(_ format: MTLPixelFormat) -> MTLTexture? {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            desc.usage = [.shaderRead, .shaderWrite]
            desc.storageMode = .private
            return device.makeTexture(descriptor: desc)
        }
        analysisPrev = make(.r16Float)
        analysisNext = make(.r16Float)
        mvRaw = make(.rgba16Float)
        mvSmooth = make(.rgba16Float)
        mvPrior = make(.rgba16Float)
        return analysisPrev != nil && analysisNext != nil && mvRaw != nil && mvSmooth != nil && mvPrior != nil
    }

    private func makeTexture(_ buffer: CVPixelBuffer, plane: Int, keep: inout [CVMetalTexture]) -> MTLTexture? {
        let pixelFormat = CVPixelBufferGetPixelFormatType(buffer)
        let metalFormat: MTLPixelFormat
        if Video4KSmoothPlanner.is10BitBiPlanar(pixelFormat) {
            metalFormat = (plane == 0) ? .r16Unorm : .rg16Unorm
        } else if Video4KSmoothPlanner.is8BitBiPlanar(pixelFormat) {
            metalFormat = (plane == 0) ? .r8Unorm : .rg8Unorm
        } else {
            return nil
        }
        var cvTex: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            cache,
            buffer,
            nil,
            metalFormat,
            CVPixelBufferGetWidthOfPlane(buffer, plane),
            CVPixelBufferGetHeightOfPlane(buffer, plane),
            plane,
            &cvTex
        )
        guard let cvTex, let tex = CVMetalTextureGetTexture(cvTex) else { return nil }
        keep.append(cvTex)
        return tex
    }

    private func makeBuffer(width: Int, height: Int, format: OSType) -> CVPixelBuffer? {
        if pool?.width != width || pool?.height != height || pool?.format != format {
            var made: CVPixelBufferPool?
            let poolAttrs: [String: Any] = [
                kCVPixelBufferPoolMinimumBufferCountKey as String: 8
            ]
            let attrs: [String: Any] = [
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferPixelFormatTypeKey as String: format,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: String](),
                kCVPixelBufferMetalCompatibilityKey as String: true
            ]
            CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttrs as CFDictionary, attrs as CFDictionary, &made)
            pool = made.map { (width, height, format, $0) }
        }
        guard let pool else { return nil }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool.pool, &out)
        return out
    }
}

/// Single-pass zero-copy Metal GPU cinema-grade picture enhancer supporting both 8-bit NV12 and 10-bit P010
/// (Video Range & Full Range). Delivers filmic shadow depth, smooth highlight roll-off, noise-gated halo-free
/// micro-clarity, and natural color vibrance with YCbCr skin-tone protection in one compute dispatch.
private final class MetalCinemaEnhancer: @unchecked Sendable {
    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    struct CinemaParams {
        // x: yOffset, y: yInvSpan, z: ySpan, w: yMin
        float4 yCodec;
        // x: yMax, y: shadowDepth, z: highlightKnee, w: clarityGain
        float4 yTone;
        // x: uvCenter, y: uvInvSpan, z: uvSpan, w: uvMin
        float4 uvCodec;
        // x: uvMax, y: vibrance, z: maxClarityDelta, w: maxClarityOvershoot
        float4 uvVib;
    };

    static inline float decodeY(float raw, float4 yCodec) {
        return clamp((raw - yCodec.x) * yCodec.y, 0.0f, 1.0f);
    }

    static inline float applyFilmicTone(float y, float shadowDepth, float highlightKnee) {
        float toned = y - shadowDepth * sin(6.2831853f * y);
        if (toned > highlightKnee) {
            float t = (toned - highlightKnee) / max(1.0f - highlightKnee, 1e-4f);
            float soft = t + 0.08f * t * (1.0f - t);
            toned = highlightKnee + (1.0f - highlightKnee) * min(soft, 1.0f);
        }
        return clamp(toned, 0.0f, 1.0f);
    }

    kernel void cinemaEnhance(texture2d<float, access::read> inY [[texture(0)]],
                              texture2d<float, access::read> inUV [[texture(1)]],
                              texture2d<float, access::write> outY [[texture(2)]],
                              texture2d<float, access::write> outUV [[texture(3)]],
                              constant CinemaParams &p [[buffer(0)]],
                              uint2 gid [[thread_position_in_grid]]) {
        uint2 uvSize = uint2(outUV.get_width(), outUV.get_height());
        if (gid.x >= uvSize.x || gid.y >= uvSize.y) return;

        uint2 ySize = uint2(outY.get_width(), outY.get_height());
        int2 yLast = int2(ySize) - 1;

        float ySum = 0.0f;
        float yCount = 0.0f;

        for (uint dy = 0; dy < 2; dy++) {
            for (uint dx = 0; dx < 2; dx++) {
                uint2 pos = gid * 2 + uint2(dx, dy);
                if (pos.x >= ySize.x || pos.y >= ySize.y) continue;

                int2 ipos = int2(pos);
                float c = decodeY(inY.read(pos).r, p.yCodec);
                float n = decodeY(inY.read(uint2(clamp(ipos + int2(0, -1), int2(0), yLast))).r, p.yCodec);
                float s = decodeY(inY.read(uint2(clamp(ipos + int2(0,  1), int2(0), yLast))).r, p.yCodec);
                float w = decodeY(inY.read(uint2(clamp(ipos + int2(-1, 0), int2(0), yLast))).r, p.yCodec);
                float e = decodeY(inY.read(uint2(clamp(ipos + int2( 1, 0), int2(0), yLast))).r, p.yCodec);

                // Noise-gated, contrast-adaptive halo-free micro-clarity
                float mn = min(c, min(min(n, s), min(w, e)));
                float mx = max(c, max(max(n, s), max(w, e)));
                float noiseGate = smoothstep(0.012f, 0.042f, mx - mn);
                float amp = sqrt(clamp(min(mn, 1.0f - mx) / max(mx, 1e-4f), 0.0f, 1.0f));
                float detail = c - 0.25f * (n + s + w + e);
                float delta = clamp(detail * p.yTone.w * noiseGate * amp, -p.uvVib.z, p.uvVib.z);
                float crisp = clamp(c + delta, mn - p.uvVib.w, mx + p.uvVib.w);
                crisp = clamp(crisp, 0.0f, 1.0f);

                // Filmic cinema tone curve (rich shadow depth + clean midtones + creamy highlight roll-off)
                float toned = applyFilmicTone(crisp, p.yTone.y, p.yTone.z);
                ySum += toned;
                yCount += 1.0f;

                float yEncoded = clamp(toned * p.yCodec.z + p.yCodec.x, p.yCodec.w, p.yTone.x);
                outY.write(float4(yEncoded, 0.0f, 0.0f, 1.0f), pos);
            }
        }

        // Natural cinema color vibrance with YCbCr skin-tone & deep-shadow protection
        float yAvg = ySum / max(yCount, 1.0f);
        float2 uvRaw = inUV.read(gid).rg;
        float2 uv = (uvRaw - p.uvCodec.x) * p.uvCodec.y;
        float sat = length(uv);
        float satRoll = smoothstep(0.09f, 0.38f, sat);
        float shadowGate = smoothstep(0.03f, 0.10f, yAvg);
        float skinCb = 1.0f - smoothstep(0.0f, 0.11f, abs(uv.x + 0.09f));
        float skinCr = 1.0f - smoothstep(0.0f, 0.11f, abs(uv.y - 0.11f));
        float skinMask = skinCb * skinCr;
        float gain = 1.0f + p.uvVib.y * (1.0f - satRoll) * shadowGate * (1.0f - 0.65f * skinMask);
        float2 uvEnhanced = clamp(uv * gain, float2(-0.5f), float2(0.5f));
        float2 uvEncoded = clamp(uvEnhanced * p.uvCodec.z + p.uvCodec.x, float2(p.uvCodec.w), float2(p.uvVib.x));
        outUV.write(float4(uvEncoded.x, uvEncoded.y, 0.0f, 1.0f), gid);
    }
    """

    private struct CinemaParams {
        var yCodec: SIMD4<Float>
        var yTone: SIMD4<Float>
        var uvCodec: SIMD4<Float>
        var uvVib: SIMD4<Float>
    }

    let commandQueue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState
    private let cache: CVMetalTextureCache
    private var pool: (width: Int, height: Int, format: OSType, pool: CVPixelBufferPool)?
    private var frameCounter: Int = 0

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let lib = try? device.makeLibrary(source: Self.shader, options: nil),
              let fn = lib.makeFunction(name: "cinemaEnhance"),
              let pipeline = try? device.makeComputePipelineState(function: fn) else {
            return nil
        }
        var cache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache) == kCVReturnSuccess,
              let cache else {
            return nil
        }
        self.commandQueue = queue
        self.pipeline = pipeline
        self.cache = cache
    }

    /// Encodes cinema-grade enhancement into a caller-owned `MTLCommandBuffer` (zero CPU-GPU sync).
    func encode(
        from buffer: CVPixelBuffer,
        commandBuffer: MTLCommandBuffer,
        updateFence: MTLFence? = nil,
        keep: inout [CVMetalTexture]
    ) -> CVPixelBuffer? {
        let format = CVPixelBufferGetPixelFormatType(buffer)
        guard CVPixelBufferGetPlaneCount(buffer) == 2,
              let (yFormat, uvFormat, params) = Self.formatSpec(for: format) else {
            return nil
        }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        guard width > 0, height > 0,
              let out = makeBuffer(width: width, height: height, format: format),
              let inY = makeTexture(buffer, plane: 0, format: yFormat, keep: &keep),
              let inUV = makeTexture(buffer, plane: 1, format: uvFormat, keep: &keep),
              let outY = makeTexture(out, plane: 0, format: yFormat, keep: &keep),
              let outUV = makeTexture(out, plane: 1, format: uvFormat, keep: &keep),
              let enc = commandBuffer.makeComputeCommandEncoder() else {
            return nil
        }

        var uniforms = params
        enc.setComputePipelineState(pipeline)
        enc.setTexture(inY, index: 0)
        enc.setTexture(inUV, index: 1)
        enc.setTexture(outY, index: 2)
        enc.setTexture(outUV, index: 3)
        enc.setBytes(&uniforms, length: MemoryLayout<CinemaParams>.stride, index: 0)
        enc.dispatchUniformGrid(width: outUV.width, height: outUV.height)
        if let updateFence {
            enc.updateFence(updateFence)
        }
        enc.endEncoding()

        CVBufferPropagateAttachments(buffer, out)
        frameCounter &+= 1
        if frameCounter % 120 == 0 {
            CVMetalTextureCacheFlush(cache, 0)
        }
        return out
    }

    /// Synchronous convenience helper used only when explicit frame interpolation mirrors cinema enhancement.
    func enhance(_ buffer: CVPixelBuffer) -> CVPixelBuffer? {
        guard let cmd = commandQueue.makeCommandBuffer() else { return nil }
        var keep: [CVMetalTexture] = []
        guard let out = encode(from: buffer, commandBuffer: cmd, keep: &keep) else { return nil }
        cmd.commit()
        cmd.waitUntilCompleted()
        withExtendedLifetime(keep) {}
        return cmd.status == .completed ? out : nil
    }

    private static func formatSpec(for format: OSType) -> (MTLPixelFormat, MTLPixelFormat, CinemaParams)? {
        let shadowDepth = CinemaGradeEnhancementCurve.shadowDepthStrength
        let highlightKnee = CinemaGradeEnhancementCurve.highlightRolloffKnee
        let clarityGain = CinemaGradeEnhancementCurve.clarityGain
        let vibrance = CinemaGradeEnhancementCurve.vibranceStrength
        let maxDelta = CinemaGradeEnhancementCurve.maxClarityDelta
        let maxOvershoot = CinemaGradeEnhancementCurve.maxClarityOvershoot

        switch format {
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange:
            let yOffset: Float = 16.0 / 255.0
            let ySpan: Float = 219.0 / 255.0
            let uvCenter: Float = 128.0 / 255.0
            let uvSpan: Float = 224.0 / 255.0
            return (.r8Unorm, .rg8Unorm, CinemaParams(
                yCodec: SIMD4<Float>(yOffset, 1.0 / ySpan, ySpan, 16.0 / 255.0),
                yTone: SIMD4<Float>(235.0 / 255.0, shadowDepth, highlightKnee, clarityGain),
                uvCodec: SIMD4<Float>(uvCenter, 1.0 / uvSpan, uvSpan, 16.0 / 255.0),
                uvVib: SIMD4<Float>(240.0 / 255.0, vibrance, maxDelta, maxOvershoot)
            ))
        case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange:
            return (.r8Unorm, .rg8Unorm, CinemaParams(
                yCodec: SIMD4<Float>(0.0, 1.0, 1.0, 0.0),
                yTone: SIMD4<Float>(1.0, shadowDepth, highlightKnee, clarityGain),
                uvCodec: SIMD4<Float>(128.0 / 255.0, 1.0, 1.0, 0.0),
                uvVib: SIMD4<Float>(1.0, vibrance, maxDelta, maxOvershoot)
            ))
        case kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange:
            let scale10: Float = 64.0 / 65535.0
            let yOffset: Float = 64.0 * scale10
            let ySpan: Float = 876.0 * scale10
            let yMax: Float = 940.0 * scale10
            let uvCenter: Float = 512.0 * scale10
            let uvSpan: Float = 896.0 * scale10
            let uvMin: Float = 64.0 * scale10
            let uvMax: Float = 960.0 * scale10
            return (.r16Unorm, .rg16Unorm, CinemaParams(
                yCodec: SIMD4<Float>(yOffset, 1.0 / ySpan, ySpan, yOffset),
                yTone: SIMD4<Float>(yMax, shadowDepth, highlightKnee, clarityGain),
                uvCodec: SIMD4<Float>(uvCenter, 1.0 / uvSpan, uvSpan, uvMin),
                uvVib: SIMD4<Float>(uvMax, vibrance, maxDelta, maxOvershoot)
            ))
        case kCVPixelFormatType_420YpCbCr10BiPlanarFullRange:
            let scale10: Float = 64.0 / 65535.0
            let fullSpan: Float = 1023.0 * scale10
            let uvCenter: Float = 512.0 * scale10
            return (.r16Unorm, .rg16Unorm, CinemaParams(
                yCodec: SIMD4<Float>(0.0, 1.0 / fullSpan, fullSpan, 0.0),
                yTone: SIMD4<Float>(fullSpan, shadowDepth, highlightKnee, clarityGain),
                uvCodec: SIMD4<Float>(uvCenter, 1.0 / fullSpan, fullSpan, 0.0),
                uvVib: SIMD4<Float>(fullSpan, vibrance, maxDelta, maxOvershoot)
            ))
        default:
            return nil
        }
    }

    private func makeTexture(_ buffer: CVPixelBuffer, plane: Int, format: MTLPixelFormat, keep: inout [CVMetalTexture]) -> MTLTexture? {
        var cvTex: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            cache,
            buffer,
            nil,
            format,
            CVPixelBufferGetWidthOfPlane(buffer, plane),
            CVPixelBufferGetHeightOfPlane(buffer, plane),
            plane,
            &cvTex
        )
        guard let cvTex, let tex = CVMetalTextureGetTexture(cvTex) else { return nil }
        keep.append(cvTex)
        return tex
    }

    private func makeBuffer(width: Int, height: Int, format: OSType) -> CVPixelBuffer? {
        if pool?.width != width || pool?.height != height || pool?.format != format {
            var made: CVPixelBufferPool?
            let poolAttrs: [String: Any] = [
                kCVPixelBufferPoolMinimumBufferCountKey as String: 8
            ]
            let attrs: [String: Any] = [
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferPixelFormatTypeKey as String: format,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: String](),
                kCVPixelBufferMetalCompatibilityKey as String: true
            ]
            CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttrs as CFDictionary, attrs as CFDictionary, &made)
            pool = made.map { (width, height, format, $0) }
            CVMetalTextureCacheFlush(cache, 0)
        }
        guard let pool else { return nil }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool.pool, &out)
        return out
    }
}

/// Converts 8-bit SDR BT.709/601 NV12 frames into 10-bit BT.2020 HLG HDR using BT.2408 inverse tone mapping
/// (ported from jo32/tvbox-silicon).
private final class MetalSDRToHDRConverter: @unchecked Sendable {
    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Params {
        float4 decode;
        float4 matrix;
        float4 row0, row1, row2;
        float4 curve;
    };
    static float oetf(float e) {
        const float a = 0.17883277, b = 0.28466892, c = 0.55991073;
        return e <= 1.0 / 12.0 ? sqrt(3.0 * e) : a * log(12.0 * e - b) + c;
    }
    kernel void sdrToHlg(texture2d<float, access::read> lumaIn [[texture(0)]],
                         texture2d<float, access::read> chromaIn [[texture(1)]],
                         texture2d<float, access::write> lumaOut [[texture(2)]],
                         texture2d<float, access::write> chromaOut [[texture(3)]],
                         constant Params &p [[buffer(0)]],
                         uint2 gid [[thread_position_in_grid]]) {
        if (gid.x >= chromaOut.get_width() || gid.y >= chromaOut.get_height()) return;
        float2 c = (chromaIn.read(gid).rg - p.decode.z) * p.decode.w;
        uint2 size = uint2(lumaOut.get_width(), lumaOut.get_height());
        float2 sum = float2(0.0);
        float count = 0.0;
        for (uint dy = 0; dy < 2; dy++) {
            for (uint dx = 0; dx < 2; dx++) {
                uint2 pos = gid * 2 + uint2(dx, dy);
                if (pos.x >= size.x || pos.y >= size.y) continue;
                float y = (lumaIn.read(pos).r - p.decode.x) * p.decode.y;
                float3 rgb = clamp(
                    float3(y + p.matrix.x * c.y,
                           y - p.matrix.y * c.x - p.matrix.z * c.y,
                           y + p.matrix.w * c.x),
                    float3(0.0), float3(1.0)
                );
                float3 light = pow(rgb, float3(2.4));
                light = max(float3(dot(p.row0.xyz, light), dot(p.row1.xyz, light), dot(p.row2.xyz, light)), float3(0.0));
                float lum = dot(float3(0.2627, 0.6780, 0.0593), light);
                float lift = max(0.0, (lum - p.curve.x) / (1.0 - p.curve.x));
                float target = p.curve.z * lum + (1.0 - p.curve.z) * p.curve.y * lift * lift;
                float3 scene = lum > 1e-5 ? light * (target / lum) * pow(max(target, 1e-5), -0.2 / 1.2) : float3(0.0);
                float peak = max(scene.r, max(scene.g, scene.b));
                if (peak > 1.0) scene /= peak;
                float3 e = float3(oetf(scene.r), oetf(scene.g), oetf(scene.b));
                float luma = dot(float3(0.2627, 0.6780, 0.0593), e);
                sum += float2((e.b - luma) / 1.8814, (e.r - luma) / 1.4746);
                count += 1.0;
                lumaOut.write(float4(round(clamp(64.0 + 876.0 * luma, 64.0, 940.0)) * 64.0 / 65535.0), pos);
            }
        }
        float2 chroma = sum / max(count, 1.0);
        chromaOut.write(float4(round(clamp(512.0 + 896.0 * chroma, 64.0, 960.0)) * 64.0 / 65535.0, 0.0, 1.0), gid);
    }
    """

    private struct Params {
        var decode: SIMD4<Float>
        var matrix: SIMD4<Float>
        var row0: SIMD4<Float>
        var row1: SIMD4<Float>
        var row2: SIMD4<Float>
        var curve: SIMD4<Float>
    }

    let commandQueue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState
    private let cache: CVMetalTextureCache
    private var pool: (width: Int, height: Int, pool: CVPixelBufferPool)?
    private var frameCounter: Int = 0

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let lib = try? device.makeLibrary(source: Self.shader, options: nil),
              let fn = lib.makeFunction(name: "sdrToHlg"),
              let pipeline = try? device.makeComputePipelineState(function: fn) else {
            return nil
        }
        var cache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache) == kCVReturnSuccess,
              let cache else {
            return nil
        }
        self.commandQueue = queue
        self.pipeline = pipeline
        self.cache = cache
    }

    /// Encodes a single SDR -> 10-bit HLG HDR frame into a caller-owned `MTLCommandBuffer` (zero CPU-GPU sync).
    func encode(
        from buffer: CVPixelBuffer,
        strength: VideoHDRStrength,
        commandBuffer: MTLCommandBuffer,
        waitForFence: MTLFence? = nil,
        keep: inout [CVMetalTexture]
    ) -> CVPixelBuffer? {
        let format = CVPixelBufferGetPixelFormatType(buffer)
        let attachments = CVBufferCopyAttachments(buffer, .shouldPropagate) as? [String: Any]
        let transfer = attachments?[kCVImageBufferTransferFunctionKey as String] as? String
        guard transfer != kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String,
              transfer != kCVImageBufferTransferFunction_ITU_R_2100_HLG as String,
              CVPixelBufferGetPlaneCount(buffer) == 2,
              format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
              let out = makeBuffer(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer)),
              let lumaIn = makeTexture(buffer, plane: 0, format: .r8Unorm, keep: &keep),
              let chromaIn = makeTexture(buffer, plane: 1, format: .rg8Unorm, keep: &keep),
              let lumaOut = makeTexture(out, plane: 0, format: .r16Unorm, keep: &keep),
              let chromaOut = makeTexture(out, plane: 1, format: .rg16Unorm, keep: &keep),
              let enc = commandBuffer.makeComputeCommandEncoder() else {
            return nil
        }

        var params = Self.buildParams(
            attachments: attachments,
            fullRange: format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            curve: strength.curve
        )
        if let waitForFence {
            enc.waitForFence(waitForFence)
        }
        enc.setComputePipelineState(pipeline)
        enc.setTexture(lumaIn, index: 0)
        enc.setTexture(chromaIn, index: 1)
        enc.setTexture(lumaOut, index: 2)
        enc.setTexture(chromaOut, index: 3)
        enc.setBytes(&params, length: MemoryLayout<Params>.stride, index: 0)
        enc.dispatchUniformGrid(width: chromaOut.width, height: chromaOut.height)
        enc.endEncoding()

        CVBufferRemoveAllAttachments(out)
        CVBufferPropagateAttachments(buffer, out)
        CVBufferSetAttachment(out, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
        CVBufferSetAttachment(out, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
        CVBufferSetAttachment(out, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
        CVBufferRemoveAttachment(out, kCVImageBufferGammaLevelKey)
        CVBufferRemoveAttachment(out, kCVImageBufferICCProfileKey)

        frameCounter &+= 1
        if frameCounter % 120 == 0 {
            CVMetalTextureCacheFlush(cache, 0)
        }
        return out
    }

    func convert(_ buffers: [CVPixelBuffer], strength: VideoHDRStrength) -> [CVPixelBuffer]? {
        guard let cmd = commandQueue.makeCommandBuffer(),
              let enc = cmd.makeComputeCommandEncoder() else {
            return nil
        }
        enc.setComputePipelineState(pipeline)
        var keep: [CVMetalTexture] = []
        var outputs: [CVPixelBuffer] = []

        for buffer in buffers {
            let format = CVPixelBufferGetPixelFormatType(buffer)
            let attachments = CVBufferCopyAttachments(buffer, .shouldPropagate) as? [String: Any]
            let transfer = attachments?[kCVImageBufferTransferFunctionKey as String] as? String
            guard transfer != kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String,
                  transfer != kCVImageBufferTransferFunction_ITU_R_2100_HLG as String,
                  CVPixelBufferGetPlaneCount(buffer) == 2,
                  format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                  let out = makeBuffer(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer)),
                  let lumaIn = makeTexture(buffer, plane: 0, format: .r8Unorm, keep: &keep),
                  let chromaIn = makeTexture(buffer, plane: 1, format: .rg8Unorm, keep: &keep),
                  let lumaOut = makeTexture(out, plane: 0, format: .r16Unorm, keep: &keep),
                  let chromaOut = makeTexture(out, plane: 1, format: .rg16Unorm, keep: &keep) else {
                enc.endEncoding()
                return nil
            }
            var params = Self.buildParams(
                attachments: attachments,
                fullRange: format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                curve: strength.curve
            )
            enc.setTexture(lumaIn, index: 0)
            enc.setTexture(chromaIn, index: 1)
            enc.setTexture(lumaOut, index: 2)
            enc.setTexture(chromaOut, index: 3)
            enc.setBytes(&params, length: MemoryLayout<Params>.stride, index: 0)
            enc.dispatchUniformGrid(width: chromaOut.width, height: chromaOut.height)

            CVBufferRemoveAllAttachments(out)
            CVBufferPropagateAttachments(buffer, out)
            CVBufferSetAttachment(out, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
            CVBufferSetAttachment(out, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
            CVBufferSetAttachment(out, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
            CVBufferRemoveAttachment(out, kCVImageBufferGammaLevelKey)
            CVBufferRemoveAttachment(out, kCVImageBufferICCProfileKey)
            outputs.append(out)
        }

        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()
        withExtendedLifetime(keep) {}
        return cmd.status == .completed ? outputs : nil
    }

    private static func buildParams(attachments: [String: Any]?, fullRange: Bool, curve: SIMD4<Float>) -> Params {
        let matrix = attachments?[kCVImageBufferYCbCrMatrixKey as String] as? String
        let primaries = attachments?[kCVImageBufferColorPrimariesKey as String] as? String
        let decode = fullRange
            ? SIMD4<Float>(0, 1, 128.0 / 255.0, 1)
            : SIMD4<Float>(16.0 / 255.0, 255.0 / 219.0, 128.0 / 255.0, 255.0 / 224.0)
        let coefficients: SIMD4<Float>
        if matrix == kCVImageBufferYCbCrMatrix_ITU_R_601_4 as String {
            coefficients = [1.402, 0.344136, 0.714136, 1.772]
        } else if matrix == kCVImageBufferYCbCrMatrix_ITU_R_2020 as String {
            coefficients = [1.4746, 0.164553, 0.571353, 1.8814]
        } else {
            coefficients = [1.5748, 0.187324, 0.468124, 1.8556]
        }
        if primaries == kCVImageBufferColorPrimaries_ITU_R_2020 as String {
            return Params(decode: decode, matrix: coefficients, row0: [1, 0, 0, 0], row1: [0, 1, 0, 0], row2: [0, 0, 1, 0], curve: curve)
        }
        return Params(
            decode: decode,
            matrix: coefficients,
            row0: [0.6274, 0.3293, 0.0433, 0],
            row1: [0.0691, 0.9195, 0.0114, 0],
            row2: [0.0164, 0.0880, 0.8956, 0],
            curve: curve
        )
    }

    private func makeTexture(_ buffer: CVPixelBuffer, plane: Int, format: MTLPixelFormat, keep: inout [CVMetalTexture]) -> MTLTexture? {
        var cvTex: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            cache,
            buffer,
            nil,
            format,
            CVPixelBufferGetWidthOfPlane(buffer, plane),
            CVPixelBufferGetHeightOfPlane(buffer, plane),
            plane,
            &cvTex
        )
        guard let cvTex, let tex = CVMetalTextureGetTexture(cvTex) else { return nil }
        keep.append(cvTex)
        return tex
    }

    private func makeBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        if pool?.width != width || pool?.height != height {
            var made: CVPixelBufferPool?
            let poolAttrs: [String: Any] = [
                kCVPixelBufferPoolMinimumBufferCountKey as String: 8
            ]
            let attrs: [String: Any] = [
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: String](),
                kCVPixelBufferMetalCompatibilityKey as String: true
            ]
            CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttrs as CFDictionary, attrs as CFDictionary, &made)
            pool = made.map { (width, height, $0) }
        }
        guard let pool else { return nil }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool.pool, &out)
        return out
    }
}
#endif
#endif

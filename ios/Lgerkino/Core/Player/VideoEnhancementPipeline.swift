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

/// Adaptive pixel budget tracker for 60fps interpolation so slower chips automatically step down
/// from 720p work copy -> 540p work copy instead of stuttering repeatedly across episodes.
public struct VideoSmoothingLimits: Sendable {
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
    public static let defaultsKey = "lgerkino.videoEnhancementHealth"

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
        outputRate: Double
    ) -> [(time: Double, phase: Float)] {
        let span = end - start
        guard span > 0.0001, outputRate > 1 else { return [] }
        var slots: [(time: Double, phase: Float)] = []
        var index = ((start - origin) * outputRate + 0.0005).rounded(.down) + 1
        while origin + index / outputRate <= end + 0.0005 {
            let slotTime = origin + index / outputRate
            let raw = (slotTime - start) / span
            let phase: Float
            if raw < 0.03 {
                phase = 0
            } else if raw > 0.97 {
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

    public static var canSmooth60FPS: Bool {
        supportsAppleMLInterpolation || supportsMetalGPU
    }

    public static var canEnhanceQuality: Bool {
        supportsAppleMLSuperResolution || supportsMetalGPU
    }

    public static var canConvertHDR: Bool {
        #if canImport(UIKit)
        return supportsMetalGPU && AVPlayer.eligibleForHDRPlayback
        #else
        return false
        #endif
    }

    public static var engineCapabilityBadge: String {
        if supportsAppleMLInterpolation && supportsAppleMLSuperResolution {
            return "Apple VT 神经引擎 + Metal"
        }
        if supportsMetalGPU {
            return "Metal GPU 原生管线"
        }
        return "仅硬件解码"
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

/// Manages real-time 60fps smart frame interpolation, native super-resolution / CAS clarity enhancement,
/// and SDR -> HLG HDR Metal tone-mapping synced to an `AVPlayerItem`'s timebase.
@MainActor
public final class VideoEnhancementController: ObservableObject {
    @Published public private(set) var status = VideoEnhancementStatus()
    @Published public private(set) var isAttachedToAVPlayer: Bool = false

    public let displayLayer = AVSampleBufferDisplayLayer()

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

    private var config = VideoEnhancementConfig()
    private var displaySize: CGSize = .zero
    private var isSuspended: Bool = false
    private let pipeline: EnhancementFramePipeline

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
        guard self.player !== player else {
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
        refreshTask = Task { [weak self] in
            while !Task.isCancelled, self != nil {
                self?.refreshState()
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        refreshState()
    }

    public func detach() {
        refreshTask?.cancel()
        refreshTask = nil
        inspectHDRTask?.cancel()
        inspectHDRTask = nil
        itemObservation?.invalidate()
        itemObservation = nil
        detachOutput()
        playerLayer?.isHidden = false
        playerLayer = nil
        player = nil
        inspectedItem = nil
        sourceIsHDR = nil
        isAttachedToAVPlayer = false
        displayLayer.isHidden = true
        if status != VideoEnhancementStatus() {
            status = VideoEnhancementStatus()
        }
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

    /// Avoid a duplicate full-frame composition pass while the enhancement
    /// surface is actively rendering.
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
        pipeline.discontinuity()
    }

    private var currentDisplaySupportsHDR: Bool {
        let screen = hostView?.window?.screen ?? UIScreen.main
        return screen.potentialEDRHeadroom > 1.0 && AVPlayer.eligibleForHDRPlayback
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

    private func refreshState() {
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

        let allowed = !isSuspended
            && !player.isExternalPlaybackActive
            && !ProcessInfo.processInfo.isLowPowerModeEnabled

        var effective = PipelineRuntimeOptions(
            smoothMotion60FPS: allowed && config.smoothMotion60FPS && sourceIsHDR != true && VideoEnhancementCapabilities.canSmooth60FPS,
            nativeQualityEnhancement: allowed && config.nativeQualityEnhancement && sourceIsHDR != true && VideoEnhancementCapabilities.canEnhanceQuality,
            sdrToHDR: allowed && config.sdrToHDR && sourceIsHDR == false && currentDisplaySupportsHDR,
            hdrStrength: config.hdrStrength,
            targetPixelSize: displaySize,
            outputRate: VideoFrameRateGrid.outputRate(forSourceFPS: status.sourceFPS)
        )

        if !effective.anyEnabled {
            effective.smoothMotion60FPS = false
            effective.nativeQualityEnhancement = false
            effective.sdrToHDR = false
        }

        let suppressNativeLayer = effective.anyEnabled && allowed && status.active
        playerLayer?.isHidden = suppressNativeLayer
        videoOutput?.suppressesPlayerRendering = suppressNativeLayer

        let desiredItem: AVPlayerItem? = effective.anyEnabled ? player.currentItem : nil
        if desiredItem !== currentItem || (desiredItem != nil && videoOutput == nil) {
            detachOutput()
            currentItem = desiredItem
            if let desiredItem {
                let attrs: [String: Any] = [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                    kCVPixelBufferIOSurfacePropertiesKey as String: [String: String](),
                    kCVPixelBufferMetalCompatibilityKey as String: true
                ]
                let output = AVPlayerItemVideoOutput(pixelBufferAttributes: attrs)
                desiredItem.add(output)
                videoOutput = output
                let pipe = pipeline
                jumpObserver = NotificationCenter.default.addObserver(
                    forName: AVPlayerItem.timeJumpedNotification,
                    object: desiredItem,
                    queue: .main
                ) { _ in
                    pipe.discontinuity()
                }
                pipeline.setOutput(output)
            }
        }

        if let currentItem, displayLayer.controlTimebase == nil, let tb = currentItem.timebase {
            displayLayer.controlTimebase = tb
            pipeline.setTimebaseReady(true)
        }

        pipeline.setOptions(effective)
    }

    private func applyStatus(_ next: VideoEnhancementStatus) {
        if status != next {
            status = next
            displayLayer.isHidden = !next.active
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

// MARK: - Background Frame Pipeline (4ms Pull Queue + 2ms Presenter Queue)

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
    private static let lookaheadSeconds: Double = 0.15
    private static let sharedLimits = OSAllocatedUnfairLock(initialState: VideoSmoothingLimits())
    private static let sharedHealth = OSAllocatedUnfairLock(
        initialState: VideoEnhancementHealth.load(system: ProcessInfo.processInfo.operatingSystemVersionString)
    )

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
    private var output: AVPlayerItemVideoOutput?
    private var options = PipelineRuntimeOptions()
    private var timebaseReady: Bool = false
    private var status = VideoEnhancementStatus()

    private var previous: QueuedFrame?
    private var sourceInterval: Double?
    private var sourceIsHDR: Bool = false
    private var gridOrigin: Double = 0

    // Adaptive smoothing budget
    private var workBudget: Int = VideoSmoothingLimits.full
    private var limitedForPixels: Int = 0
    private var smoothingRuledOut: Bool = false
    private var slowFrameCount: Int = 0

    // Counters for real measured output FPS
    private var shownCount: Int = 0
    private var shownAtLastReport: Int = 0
    private var lastReportAt: Double = 0
    private var measuredOutputFPS: Double = 0

    // Pending presentation buffer (2ms timer feeds AVSampleBufferDisplayLayer immediately as each frame falls due)
    private let pendingLock = NSLock()
    private var pending: [(sample: CMSampleBuffer, isReal: Bool)] = []
    private var latestReal: CMSampleBuffer?
    private var showingReal: Bool = true

    // Metal GPU processors (iOS 16+)
    #if canImport(Metal)
    private var stillComposer: MetalStillRegionsComposer?
    private var metalInterpolator: MetalMotionInterpolator?
    private var metalEnhancer: MetalCASDetailEnhancer?
    private var metalHDRConverter: MetalSDRToHDRConverter?
    #endif
    private var hdrFailures: Int = 0
    private var hdrRuledOut: Bool = false

    // Apple iOS 26 VideoToolbox ML processors (optional boxed AnyObject for iOS 16 deployment target)
    private var mlInterpolatorBox: AnyObject?
    private var mlScalerBox: AnyObject?
    private var wantedMLScaleKey: String?
    private var wantedMLSmoothKey: String?
    private var startingMLKeys: Set<String> = []
    private var refusedMLKeys: Set<String> = []

    init(sink: SampleBufferDisplaySink) {
        self.sink = sink
        #if canImport(Metal)
        setupQueue.async { [weak self] in
            let still = MetalStillRegionsComposer()
            let interp = MetalMotionInterpolator()
            let cas = MetalCASDetailEnhancer()
            let hdr = MetalSDRToHDRConverter()
            self?.processQueue.async { [weak self] in
                self?.stillComposer = still
                self?.metalInterpolator = interp
                self?.metalEnhancer = cas
                self?.metalHDRConverter = hdr
            }
        }
        #endif
    }

    func setStatusHandler(_ handler: @escaping @Sendable (VideoEnhancementStatus) -> Void) {
        callbackLock.lock()
        statusHandler = handler
        callbackLock.unlock()
    }

    deinit {
        pullTimer?.cancel()
        presentTimer?.cancel()
    }

    func setOutput(_ newOutput: AVPlayerItemVideoOutput?) {
        processQueue.async { [self] in
            output = newOutput
            timebaseReady = false
            previous = nil
            sourceInterval = nil
            sourceIsHDR = false
            slowFrameCount = 0
            workBudget = VideoSmoothingLimits.full
            limitedForPixels = 0
            smoothingRuledOut = false
            mlInterpolatorBox = nil
            mlScalerBox = nil
            wantedMLScaleKey = nil
            wantedMLSmoothKey = nil
            refusedMLKeys = []
            hdrFailures = 0
            hdrRuledOut = false
            shownCount = 0
            shownAtLastReport = 0
            lastReportAt = 0
            measuredOutputFPS = 0
            flush(removingImage: true)
            publishStatus(VideoEnhancementStatus(), force: true)

            if newOutput == nil {
                pullTimer?.cancel()
                pullTimer = nil
                presentTimer?.cancel()
                presentTimer = nil
            } else {
                if presentTimer == nil {
                    let timer = DispatchSource.makeTimerSource(queue: presentQueue)
                    timer.schedule(deadline: .now(), repeating: .milliseconds(2), leeway: .microseconds(500))
                    timer.setEventHandler { [weak self] in self?.presentDueFrames() }
                    timer.resume()
                    presentTimer = timer
                }
                if pullTimer == nil {
                    let timer = DispatchSource.makeTimerSource(queue: processQueue)
                    timer.schedule(deadline: .now(), repeating: .milliseconds(4), leeway: .milliseconds(1))
                    timer.setEventHandler { [weak self] in self?.pullNextFrame() }
                    timer.resume()
                    pullTimer = timer
                }
            }
        }
    }

    func setOptions(_ next: PipelineRuntimeOptions) {
        processQueue.async { [self] in
            let changed = (options.smoothMotion60FPS != next.smoothMotion60FPS)
                || (options.nativeQualityEnhancement != next.nativeQualityEnhancement)
                || (options.sdrToHDR != next.sdrToHDR)
            options = next
            if changed {
                slowFrameCount = 0
                limitedForPixels = 0
                smoothingRuledOut = false
                refusedMLKeys = refusedMLKeys.filter { !$0.hasPrefix("smooth ") }
            }
            if !next.anyEnabled {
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
            flush(removingImage: false)
        }
    }

    private func flush(removingImage: Bool) {
        pendingLock.lock()
        pending.removeAll()
        latestReal = nil
        showingReal = true
        pendingLock.unlock()
        sink.flush(removingImage: removingImage)
    }

    // MARK: 2ms Presenter Loop (Exact tvbox-silicon Smooth 60fps Delivery)

    private func presentDueFrames() {
        let timebase = sink.timebase
        let due = CMTimebaseGetTime(timebase).seconds + 0.004
        let isPaused = CMTimebaseGetRate(timebase) == 0

        pendingLock.lock()
        var ready: (sample: CMSampleBuffer, isReal: Bool)?
        while let first = pending.first, CMSampleBufferGetPresentationTimeStamp(first.sample).seconds <= due {
            ready = pending.removeFirst()
            if ready?.isReal == true {
                latestReal = ready?.sample
            }
        }
        if let ready {
            showingReal = ready.isReal
        }
        // When paused on an interpolated frame, replace with the latest real source frame for crisp stillness.
        var pauseSnap: CMSampleBuffer?
        if ready == nil, isPaused, !showingReal, let latestReal {
            pauseSnap = latestReal
            showingReal = true
        }
        pendingLock.unlock()

        if let ready {
            sink.enqueue(ready.sample)
        } else if let pauseSnap,
                  let imageBuffer = CMSampleBufferGetImageBuffer(pauseSnap),
                  let immediate = Self.makeScheduledSampleBuffer(
                    buffer: imageBuffer,
                    pts: CMSampleBufferGetPresentationTimeStamp(pauseSnap),
                    duration: .invalid,
                    displayImmediately: true
                  ) {
            sink.enqueue(immediate)
        }
    }

    // MARK: 4ms Pull & Process Loop

    private func pullNextFrame() {
        guard let output else { return }
        if sink.needsFlush {
            flush(removingImage: false)
        }
        let hostAhead = CACurrentMediaTime() + Self.lookaheadSeconds
        let ahead = output.itemTime(forHostTime: hostAhead)
        guard ahead.isValid, output.hasNewPixelBuffer(forItemTime: ahead) else { return }

        var displayTime = CMTime.invalid
        guard let buffer = output.copyPixelBuffer(forItemTime: ahead, itemTimeForDisplay: &displayTime),
              displayTime.isValid else { return }

        processFrame(QueuedFrame(buffer: buffer, time: displayTime), output: output)
    }

    private func processFrame(_ frame: QueuedFrame, output: AVPlayerItemVideoOutput) {
        guard options.anyEnabled else {
            publishStatus(VideoEnhancementStatus())
            return
        }

        if Self.isBufferHDR(frame.buffer) {
            sourceIsHDR = true
            previous = nil
            sourceInterval = nil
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

        if let last = previous {
            let gap = frame.time.seconds - last.time.seconds
            if gap <= 0 || gap > 0.25 || CVPixelBufferGetWidth(last.buffer) != width || CVPixelBufferGetHeight(last.buffer) != height {
                previous = nil
                if gap <= 0 { flush(removingImage: false) }
            } else if let known = sourceInterval, abs(gap - known) < known * 0.2 {
                sourceInterval = known * 0.9 + gap * 0.1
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
        }
        #endif

        let started = CACurrentMediaTime()
        var current = frame
        var frames: [QueuedFrame] = [current]
        var activeTags: [String] = []
        var didSmooth = false
        var didUpscale = false
        var didHDR = false

        let playbackRate = Double(CMTimebaseGetRate(sink.timebase))
        let canSmoothNow = options.smoothMotion60FPS
            && !smoothingRuledOut
            && sourceInterval.map { VideoFrameRateGrid.isSmoothable(sourceInterval: $0, playbackRate: playbackRate) } == true

        // 1. Smart 60fps Frame Interpolation (Apple iOS 26 VT ML -> Metal GPU Motion-Compensated Fallback)
        if canSmoothNow, let last = previous {
            let isCut = Self.detectSceneCut(last.buffer, current.buffer)
            var interpolated: [QueuedFrame]?

            #if !targetEnvironment(simulator)
            let mlPhaseCount = VideoFrameRateGrid.computeSlots(
                start: last.time.seconds,
                end: current.time.seconds,
                origin: gridOrigin,
                outputRate: options.outputRate
            )
            .filter { $0.phase > 0 && $0.phase < 1 }
            .count
            if #available(iOS 26.0, *),
               mlPhaseCount == 2,
               let mlStage = mlInterpolatorBox as? VTMLStage {
                let needsCopy = !mlStage.takes(current.buffer)
                if needsCopy {
                    current.work = mlStage.copyToStageLayout(current.buffer)
                }
                var prior = last
                if prior.work == nil {
                    prior.work = mlStage.copyToStageLayout(prior.buffer)
                }
                if !needsCopy || (prior.work != nil && current.work != nil) {
                    if let mlFrames = runAppleMLInterpolation(from: prior, to: current, stage: mlStage, cut: isCut) {
                        interpolated = mlFrames
                        activeTags.append("VT 60fps 补帧")
                    } else {
                        handleMLStageFailure(mlStage)
                    }
                }
            }
            #endif

            #if canImport(Metal)
            if interpolated == nil, let metalInterp = metalInterpolator {
                if let gpuFrames = runMetalInterpolation(from: last, to: current, engine: metalInterp, cut: isCut) {
                    interpolated = gpuFrames
                    activeTags.append("Metal 60fps 补帧")
                }
            }
            #endif

            if let interpolated, !interpolated.isEmpty {
                frames = interpolated
                didSmooth = true
            }
        }
        let smoothSpent = CACurrentMediaTime() - started

        // 2. Native Image Quality Enhancement (Apple iOS 26 VT Super Resolution -> Metal CAS Clarity Fallback)
        if options.nativeQualityEnhancement {
            var usedAppleSR = false
            #if !targetEnvironment(simulator)
            if #available(iOS 26.0, *), let srStage = mlScalerBox as? VTMLStage {
                var allSucceeded = true
                let scaled = frames.map { item -> QueuedFrame in
                    guard srStage.accepts(item.buffer) else {
                        allSucceeded = false
                        return item
                    }
                    if let out = runAppleMLSuperResolution(frame: item, stage: srStage) {
                        return out
                    }
                    allSucceeded = false
                    handleMLStageFailure(srStage)
                    return item
                }
                if allSucceeded {
                    frames = scaled
                    usedAppleSR = true
                    didUpscale = true
                    activeTags.append("VT 超分增强")
                }
            }
            #endif

            #if canImport(Metal)
            if !usedAppleSR, let cas = metalEnhancer {
                let enhanced = frames.compactMap { item -> QueuedFrame? in
                    guard let out = cas.enhance(item.buffer) else { return nil }
                    return QueuedFrame(buffer: out, time: item.time, isReal: item.isReal)
                }
                if enhanced.count == frames.count {
                    frames = enhanced
                    didUpscale = true
                    activeTags.append("Metal 原生锐化")
                }
            }
            #endif
        }

        // 3. SDR -> 10-bit BT.2020 HLG HDR Inverse Tone-Mapping
        #if canImport(Metal)
        if options.sdrToHDR, !hdrRuledOut, let hdrConv = metalHDRConverter {
            if let converted = hdrConv.convert(frames.map(\.buffer), strength: options.hdrStrength) {
                frames = zip(frames, converted).map { QueuedFrame(buffer: $1, time: $0.time, isReal: $0.isReal) }
                didHDR = true
                hdrFailures = 0
                activeTags.append("HLG HDR(\(options.hdrStrength.title))")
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

        let srcFPS = sourceInterval.map { (100.0 / $0).rounded() / 100.0 } ?? 0
        let activeNow = didSmooth || didUpscale || didHDR
        if activeNow && timebaseReady {
            let nowItemSec = output.itemTime(forHostTime: CACurrentMediaTime()).seconds
            enqueueProcessedFrames(frames, nowItemSeconds: nowItemSec)
        }

        let nowWall = CACurrentMediaTime()
        if nowWall - lastReportAt >= 0.6 {
            if lastReportAt > 0 {
                measuredOutputFPS = Double(shownCount - shownAtLastReport) / (nowWall - lastReportAt)
            }
            shownAtLastReport = shownCount
            lastReportAt = nowWall
        }

        let nextStatus = VideoEnhancementStatus(
            isSmoothing: didSmooth,
            isUpscaling: didUpscale,
            isConvertingHDR: didHDR,
            sourceFPS: srcFPS,
            outputFPS: activeNow ? ((measuredOutputFPS * 10).rounded() / 10) : srcFPS,
            backendTag: activeTags.joined(separator: " · ")
        )
        publishStatus(nextStatus)
        evaluateFrameBudget(totalSpent: totalSpent, smoothSpent: smoothSpent, pixels: pixels)
    }

    private func enqueueProcessedFrames(_ frames: [QueuedFrame], nowItemSeconds: Double) {
        let rate = max(30.0, options.outputRate)
        for (idx, item) in frames.enumerated() {
            if item.time.seconds < nowItemSeconds - (1.0 / rate), idx < frames.count - 1 {
                continue
            }
            let duration = CMTime(seconds: 1.0 / rate, preferredTimescale: 90_000)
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
            shownCount += 1
        }
    }

    private func publishStatus(_ next: VideoEnhancementStatus, force: Bool = false) {
        guard force || next != status else { return }
        if !next.active && status.active {
            flush(removingImage: true)
        }
        status = next
        callbackLock.lock()
        let handler = statusHandler
        callbackLock.unlock()
        handler?(next)
    }

    private func evaluateFrameBudget(totalSpent: Double, smoothSpent: Double, pixels: Int) {
        let allowance = (sourceInterval ?? (1.0 / 30.0)) * 0.92
        slowFrameCount = totalSpent > allowance ? slowFrameCount + 1 : max(0, slowFrameCount - 1)
        guard slowFrameCount > 15 else { return }
        slowFrameCount = 0

        if mlScalerBox != nil {
            if let key = wantedMLScaleKey { refusedMLKeys.insert(key) }
            mlScalerBox = nil
            return
        }
        if options.smoothMotion60FPS && smoothSpent > allowance {
            if workBudget > VideoSmoothingLimits.reduced && pixels > VideoSmoothingLimits.reduced {
                let tried = workBudget
                Self.sharedLimits.withLock { $0.tooSlow(pixels: pixels, budget: tried, now: CACurrentMediaTime()) }
                workBudget = VideoSmoothingLimits.reduced
                mlInterpolatorBox = nil
            } else {
                Self.sharedLimits.withLock { $0.tooSlow(pixels: pixels, budget: VideoSmoothingLimits.reduced, now: CACurrentMediaTime()) }
                smoothingRuledOut = true
                mlInterpolatorBox = nil
            }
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
        engine: MetalMotionInterpolator,
        cut: Bool
    ) -> [QueuedFrame]? {
        let slots = VideoFrameRateGrid.computeSlots(
            start: last.time.seconds,
            end: current.time.seconds,
            origin: gridOrigin,
            outputRate: options.outputRate
        )
        guard !slots.isEmpty else { return nil }

        if cut {
            return slots.map { slot in
                let cm = CMTime(seconds: slot.time, preferredTimescale: 90_000)
                return QueuedFrame(buffer: slot.phase < 0.5 ? last.buffer : current.buffer, time: cm, isReal: true)
            }
        }

        let phases = Array(Set(slots.map(\.phase).filter { $0 > 0 && $0 < 1 })).sorted()
        var synthesized: [Float: CVPixelBuffer] = [:]
        if !phases.isEmpty {
            guard let buffers = engine.interpolate(previous: last.buffer, next: current.buffer, phases: phases) else {
                return nil
            }
            for (phase, buf) in zip(phases, buffers) {
                CVBufferPropagateAttachments(current.buffer, buf)
                synthesized[phase] = buf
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
        let healthCanScale = Self.sharedHealth.withLock { $0.usable(.scale) }
        let healthCanSmooth = Self.sharedHealth.withLock { $0.usable(.smooth) }

        let scaleFactor: Float? = {
            guard options.nativeQualityEnhancement,
                  VTLowLatencySuperResolutionScalerConfiguration.isSupported,
                  healthCanScale,
                  options.targetPixelSize.width > 0,
                  options.targetPixelSize.height > 0,
                  width > 0, height > 0 else { return nil }
            let need = Float(min(options.targetPixelSize.width / CGFloat(width), options.targetPixelSize.height / CGFloat(height)))
            guard need > 1.05 else { return nil }
            let factors = VTLowLatencySuperResolutionScalerConfiguration
                .supportedScaleFactors(frameWidth: width, frameHeight: height)
                .filter { $0 > 1 }
                .sorted()
            return factors.min { abs($0 - need) < abs($1 - need) }
        }()

        let scaleKey = scaleFactor.map { "scale \(width)x\(height) x\($0)" }
        let fitsMLSmooth = max(work.width, work.height) <= 1280 && (work.width * work.height) <= (1280 * 720)
        let smoothKey = (options.smoothMotion60FPS
            && VTLowLatencyFrameInterpolationConfiguration.isSupported
            && healthCanSmooth
            && !smoothingRuledOut
            && fitsMLSmooth)
            ? "smooth \(work.width)x\(work.height)"
            : nil

        wantedMLScaleKey = scaleKey
        wantedMLSmoothKey = smoothKey

        if (mlScalerBox as? VTMLStage)?.key != scaleKey { mlScalerBox = nil }
        if (mlInterpolatorBox as? VTMLStage)?.key != smoothKey { mlInterpolatorBox = nil }

        if let scaleKey, let factor = scaleFactor, mlScalerBox == nil {
            startMLStage(key: scaleKey, kind: .scale) {
                let config = VTLowLatencySuperResolutionScalerConfiguration(
                    frameWidth: width,
                    frameHeight: height,
                    scaleFactor: factor
                )
                guard config.supportedPixelFormats.contains(format) else { throw VTStageError.unsupportedFormat }
                return try VTMLStage(
                    key: scaleKey,
                    kind: .scale,
                    configuration: config,
                    destinationAttributes: config.destinationPixelBufferAttributes,
                    sourceSize: (width, height),
                    outputWidth: Int((Float(width) * factor).rounded()),
                    outputHeight: Int((Float(height) * factor).rounded()),
                    format: format
                )
            }
        }

        if let smoothKey, mlInterpolatorBox == nil {
            startMLStage(key: smoothKey, kind: .smooth) {
                guard let config = VTLowLatencyFrameInterpolationConfiguration(
                    frameWidth: work.width,
                    frameHeight: work.height,
                    numberOfInterpolatedFrames: 2
                ) else {
                    throw VTStageError.unsupported
                }
                guard config.supportedPixelFormats.contains(format) else { throw VTStageError.unsupportedFormat }
                return try VTMLStage(
                    key: smoothKey,
                    kind: .smooth,
                    configuration: config,
                    destinationAttributes: config.destinationPixelBufferAttributes,
                    sourceSize: work,
                    outputWidth: work.width,
                    outputHeight: work.height,
                    format: format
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
                    }
                case .failure:
                    self.refusedMLKeys.insert(key)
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
        if (mlInterpolatorBox as? VTMLStage) === stage { mlInterpolatorBox = nil }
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
        stage: VTMLStage,
        cut: Bool
    ) -> [QueuedFrame]? {
        let slots = VideoFrameRateGrid.computeSlots(
            start: last.time.seconds,
            end: current.time.seconds,
            origin: gridOrigin,
            outputRate: options.outputRate
        )
        guard !slots.isEmpty else { return nil }

        if cut {
            return slots.map { slot in
                let cm = CMTime(seconds: slot.time, preferredTimescale: 90_000)
                return QueuedFrame(buffer: slot.phase < 0.5 ? last.buffer : current.buffer, time: cm, isReal: true)
            }
        }

        let phases = Array(Set(slots.map(\.phase).filter { $0 > 0 && $0 < 1 })).sorted()
        var madeMap: [Float: CVPixelBuffer] = [:]
        if !phases.isEmpty {
            let start = last.time.seconds
            let span = current.time.seconds - start
            guard let sourceFrame = VTFrameProcessorFrame(buffer: current.work ?? current.buffer, presentationTimeStamp: current.time),
                  let priorFrame = VTFrameProcessorFrame(buffer: last.work ?? last.buffer, presentationTimeStamp: last.time) else {
                return nil
            }
            var buffers: [CVPixelBuffer] = []
            var destinations: [VTFrameProcessorFrame] = []
            for phase in phases {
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
                interpolationPhase: phases,
                destinationFrames: destinations
            ), stage.run(params, healthLock: Self.sharedHealth) else {
                return nil
            }

            #if canImport(Metal)
            let composed = stillComposer?.compose(previous: last.buffer, next: current.buffer, made: buffers, phases: phases) ?? buffers
            #else
            let composed = buffers
            #endif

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

    @available(iOS 26.0, *)
    private func runAppleMLSuperResolution(frame: QueuedFrame, stage: VTMLStage) -> QueuedFrame? {
        guard let outBuf = stage.makeOutputBuffer(),
              let input = stage.takes(frame.buffer) ? frame.buffer : stage.copyToStageLayout(frame.buffer),
              let source = VTFrameProcessorFrame(buffer: input, presentationTimeStamp: frame.time),
              let dest = VTFrameProcessorFrame(buffer: outBuf, presentationTimeStamp: frame.time) else {
            return nil
        }
        let params = VTLowLatencySuperResolutionScalerParameters(sourceFrame: source, destinationFrame: dest)
        guard stage.run(params, healthLock: Self.sharedHealth) else { return nil }
        CVBufferPropagateAttachments(frame.buffer, outBuf)
        return QueuedFrame(buffer: outBuf, time: frame.time, isReal: frame.isReal)
    }
    #endif

    // MARK: Static Frame Helpers

    private static func isBufferHDR(_ buffer: CVPixelBuffer) -> Bool {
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
        return histDiff > 0.42
            || (meanDiff > 24.0 && histDiff > 0.20)
            || highDeltaRatio > 0.52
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
    var failures: Int = 0
    private(set) var successes: Int = 0

    private let processor = VTFrameProcessor()
    private let outputPool: CVPixelBufferPool
    private let sourceAttributes: [String: Any]
    private let pixelFormat: OSType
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
        format: OSType
    ) throws {
        self.key = key
        self.kind = kind
        self.sourceSize = sourceSize
        self.pixelFormat = format
        self.sourceAttributes = configuration.sourcePixelBufferAttributes

        var attrs = destinationAttributes
        attrs[kCVPixelBufferWidthKey as String] = outputWidth
        attrs[kCVPixelBufferHeightKey as String] = outputHeight
        attrs[kCVPixelBufferPixelFormatTypeKey as String] = format
        attrs[kCVPixelBufferIOSurfacePropertiesKey as String] = attrs[kCVPixelBufferIOSurfacePropertiesKey as String] ?? [String: String]()
        attrs[kCVPixelBufferMetalCompatibilityKey as String] = true

        var pool: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &pool) == kCVReturnSuccess,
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
            CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &sourcePool)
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
        guard sem.wait(timeout: .now() + 0.5) == .success, outcome.error == nil else {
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

    private static let threshold: Float = 0.04
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let motionPipeline: MTLComputePipelineState
    private let composePipeline: MTLComputePipelineState
    private let cache: CVMetalTextureCache
    private var pool: (width: Int, height: Int, pool: CVPixelBufferPool)?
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
        var cvTex: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            cache,
            buffer,
            nil,
            plane == 0 ? .r8Unorm : .rg8Unorm,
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
        if pool?.width != width || pool?.height != height {
            var made: CVPixelBufferPool?
            let attrs: [String: Any] = [
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferPixelFormatTypeKey as String: format,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: String](),
                kCVPixelBufferMetalCompatibilityKey as String: true
            ]
            CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &made)
            pool = made.map { (width, height, $0) }
        }
        guard let pool else { return nil }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool.pool, &out)
        return out
    }
}

/// Real-time Metal GPU motion-compensated 60fps frame interpolator (runs on iOS 16–25 and as fallback on iOS 26+).
/// Computes block-matching optical flow on a quarter-res luma grid and performs bidirectional motion-compensated warp
/// while keeping static subtitles/logos/backgrounds untouched.
private final class MetalMotionInterpolator: @unchecked Sendable {
    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    static float patchSAD(texture2d<float, access::sample> prevY,
                          texture2d<float, access::sample> nextY,
                          sampler lin,
                          float2 uv,
                          float2 cand,
                          float2 texel) {
        float sad = 0.0;
        for (int by = -1; by <= 1; by++) {
            for (int bx = -1; bx <= 1; bx++) {
                float2 patch = float2(bx * 2.5, by * 2.5) * texel;
                float a = prevY.sample(lin, uv + patch - cand * 0.5).r;
                float b = nextY.sample(lin, uv + patch + cand * 0.5).r;
                sad += abs(a - b);
            }
        }
        return sad;
    }

    kernel void estimateMotion(texture2d<float, access::sample> prevY [[texture(0)]],
                               texture2d<float, access::sample> nextY [[texture(1)]],
                               texture2d<float, access::write> mvOut [[texture(2)]],
                               uint2 gid [[thread_position_in_grid]]) {
        uint2 mvSize = uint2(mvOut.get_width(), mvOut.get_height());
        if (gid.x >= mvSize.x || gid.y >= mvSize.y) return;

        constexpr sampler lin(filter::linear, coord::normalized, address::clamp_to_edge);
        float2 uv = (float2(gid) + 0.5) / float2(mvSize);
        float2 texel = 1.0 / float2(prevY.get_width(), prevY.get_height());

        // Check static region difference first (preserves subtitles & still backgrounds)
        float staticDiff = 0.0;
        for (int dy = -1; dy <= 1; dy++) {
            for (int dx = -1; dx <= 1; dx++) {
                float2 off = float2(dx, dy) * texel * 2.0;
                staticDiff = max(staticDiff, abs(prevY.sample(lin, uv + off).r - nextY.sample(lin, uv + off).r));
            }
        }
        float movingMask = smoothstep(0.035, 0.095, staticDiff);
        if (movingMask < 0.01) {
            mvOut.write(float4(0.0, 0.0, 0.0, 0.0), gid);
            return;
        }

        // 3-stage hierarchical search (step 8 -> step 3 -> step 1, max ±16px)
        // with zero-motion regularization so textured outdoor crowds/foliage never
        // jump to false distant matches and create oil-paint smears.
        float zeroSAD = patchSAD(prevY, nextY, lin, uv, float2(0.0), texel);
        float2 bestDelta = float2(0.0);
        float bestSAD = zeroSAD * 0.94;

        for (int sy = -2; sy <= 2; sy++) {
            for (int sx = -2; sx <= 2; sx++) {
                if (sx == 0 && sy == 0) continue;
                float2 cand = float2(sx * 8.0, sy * 8.0) * texel;
                float sad = patchSAD(prevY, nextY, lin, uv, cand, texel);
                if (sad < bestSAD) {
                    bestSAD = sad;
                    bestDelta = cand;
                }
            }
        }

        float2 midBest = bestDelta;
        for (int ry = -1; ry <= 1; ry++) {
            for (int rx = -1; rx <= 1; rx++) {
                if (rx == 0 && ry == 0) continue;
                float2 cand = bestDelta + float2(rx * 3.0, ry * 3.0) * texel;
                float sad = patchSAD(prevY, nextY, lin, uv, cand, texel);
                if (sad < bestSAD) {
                    bestSAD = sad;
                    midBest = cand;
                }
            }
        }

        float2 refined = midBest;
        for (int fy = -1; fy <= 1; fy++) {
            for (int fx = -1; fx <= 1; fx++) {
                if (fx == 0 && fy == 0) continue;
                float2 cand = midBest + float2(fx * 1.0, fy * 1.0) * texel;
                float sad = patchSAD(prevY, nextY, lin, uv, cand, texel);
                if (sad < bestSAD) {
                    bestSAD = sad;
                    refined = cand;
                }
            }
        }

        // Confidence drops sharply when block-matching residual is high or offers
        // negligible improvement over zero motion.
        float avgErr = bestSAD / 9.0;
        float confidence = 1.0 - smoothstep(0.035, 0.11, avgErr);
        mvOut.write(float4(refined.x, refined.y, confidence, movingMask), gid);
    }

    // Spatial 3x3 confidence-weighted smoothing + outlier divergence rejection.
    // Eliminates conflicting adjacent motion vectors that cause directional streaking.
    kernel void smoothMotion(texture2d<float, access::read> mvIn [[texture(0)]],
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
                uint2 p = uint2(clamp(pos + int2(dx, dy), int2(0), last));
                float4 n = mvIn.read(p);
                float w = max(0.02, n.z * n.a) * ((dx == 0 && dy == 0) ? 2.0 : 1.0);
                sumFlow += n.xy * w;
                sumWeight += w;
            }
        }

        float2 avgFlow = sumFlow / max(sumWeight, 1e-4);
        float2 diffUv = (center.xy - avgFlow) * float2(size) * 4.0;
        float divergencePx = length(diffUv);
        float coherence = 1.0 - smoothstep(3.0, 10.0, divergencePx);
        float finalConf = center.z * coherence;
        mvOut.write(float4(avgFlow.x * finalConf, avgFlow.y * finalConf, finalConf, center.a), gid);
    }

    // Luma-guided motion-compensated warp for BOTH Y (plane 0) and CbCr (plane 1).
    // Uses prevY/nextY for occlusion & reliability so chroma never smears out of sync with luma.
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
        float4 mv = mvField.sample(lin, uv);
        float confidence = mv.z;
        float movingMask = mv.a;

        float4 realSample = phase < 0.5 ? prev.sample(lin, uv) : next.sample(lin, uv);
        if (movingMask < 0.01 || confidence < 0.05) {
            out.write(realSample, gid);
            return;
        }

        float2 flow = mv.xy;
        float2 uvPrev = uv - flow * phase;
        float2 uvNext = uv + flow * (1.0 - phase);

        float yPrevAtUv = prevY.sample(lin, uv).r;
        float yNextAtUv = nextY.sample(lin, uv).r;
        float spatialStatic = abs(yPrevAtUv - yNextAtUv);
        if (spatialStatic < 0.028) {
            out.write(realSample, gid);
            return;
        }

        float yWarpedPrev = prevY.sample(lin, uvPrev).r;
        float yWarpedNext = nextY.sample(lin, uvNext).r;
        float ePrev = abs(yWarpedPrev - yNextAtUv);
        float eNext = abs(yWarpedNext - yPrevAtUv);
        float sideWeight = 0.5 + clamp((eNext - ePrev) / max(0.035, ePrev + eNext), -0.30, 0.30);

        float mcError = abs(yWarpedPrev - yWarpedNext);
        float reliability = 1.0 - smoothstep(0.04, 0.10, mcError);
        float weight = clamp(movingMask * confidence * reliability, 0.0, 1.0);
        if (weight < 0.04) {
            out.write(realSample, gid);
            return;
        }

        float4 warpedPrev = prev.sample(lin, uvPrev);
        float4 warpedNext = next.sample(lin, uvNext);
        float4 interp = mix(warpedPrev, warpedNext, sideWeight);
        out.write(mix(realSample, interp, weight), gid);
    }
    """

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let estimatePipeline: MTLComputePipelineState
    private let smoothPipeline: MTLComputePipelineState
    private let warpPipeline: MTLComputePipelineState
    private let cache: CVMetalTextureCache
    private var mvTexture: MTLTexture?
    private var mvSmoothTexture: MTLTexture?
    private var pool: (width: Int, height: Int, pool: CVPixelBufferPool)?

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let lib = try? device.makeLibrary(source: Self.shader, options: nil),
              let fEst = lib.makeFunction(name: "estimateMotion"),
              let fSmooth = lib.makeFunction(name: "smoothMotion"),
              let fWarp = lib.makeFunction(name: "warpInterpolate"),
              let pEst = try? device.makeComputePipelineState(function: fEst),
              let pSmooth = try? device.makeComputePipelineState(function: fSmooth),
              let pWarp = try? device.makeComputePipelineState(function: fWarp) else {
            return nil
        }
        var cache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache) == kCVReturnSuccess,
              let cache else {
            return nil
        }
        self.device = device
        self.queue = queue
        self.estimatePipeline = pEst
        self.smoothPipeline = pSmooth
        self.warpPipeline = pWarp
        self.cache = cache
    }

    func interpolate(previous: CVPixelBuffer, next: CVPixelBuffer, phases: [Float]) -> [CVPixelBuffer]? {
        let width = CVPixelBufferGetWidth(previous)
        let height = CVPixelBufferGetHeight(previous)
        let mvW = max(32, width / 4)
        let mvH = max(32, height / 4)
        guard CVPixelBufferGetPlaneCount(previous) == 2,
              CVPixelBufferGetWidth(next) == width,
              CVPixelBufferGetHeight(next) == height,
              let mvTex = ensureMVTexture(width: mvW, height: mvH, smooth: false),
              let mvSmoothTex = ensureMVTexture(width: mvW, height: mvH, smooth: true),
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeComputeCommandEncoder() else {
            return nil
        }

        var keep: [CVMetalTexture] = []
        var prevPlanes: [MTLTexture] = []
        var nextPlanes: [MTLTexture] = []
        for plane in 0...1 {
            guard let tPrev = makeTexture(previous, plane: plane, keep: &keep),
                  let tNext = makeTexture(next, plane: plane, keep: &keep) else {
                enc.endEncoding()
                return nil
            }
            prevPlanes.append(tPrev)
            nextPlanes.append(tNext)
        }

        // Pass 1: Hierarchical block-matching optical flow on quarter-res grid
        enc.setComputePipelineState(estimatePipeline)
        enc.setTexture(prevPlanes[0], index: 0)
        enc.setTexture(nextPlanes[0], index: 1)
        enc.setTexture(mvTex, index: 2)
        enc.dispatchUniformGrid(width: mvTex.width, height: mvTex.height)

        // Pass 2: 3x3 spatial motion-vector smoothing + divergence rejection
        enc.setComputePipelineState(smoothPipeline)
        enc.setTexture(mvTex, index: 0)
        enc.setTexture(mvSmoothTex, index: 1)
        enc.dispatchUniformGrid(width: mvSmoothTex.width, height: mvSmoothTex.height)

        // Pass 3: Luma-guided motion-compensated warp for both Y and CbCr planes
        var outputs: [CVPixelBuffer] = []
        enc.setComputePipelineState(warpPipeline)
        let format = CVPixelBufferGetPixelFormatType(previous)
        for phase in phases {
            guard let out = makeBuffer(width: width, height: height, format: format) else {
                enc.endEncoding()
                return nil
            }
            for plane in 0...1 {
                guard let tOut = makeTexture(out, plane: plane, keep: &keep) else {
                    enc.endEncoding()
                    return nil
                }
                enc.setTexture(prevPlanes[plane], index: 0)
                enc.setTexture(nextPlanes[plane], index: 1)
                enc.setTexture(mvSmoothTex, index: 2)
                enc.setTexture(prevPlanes[0], index: 3)
                enc.setTexture(nextPlanes[0], index: 4)
                enc.setTexture(tOut, index: 5)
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

    private func ensureMVTexture(width: Int, height: Int, smooth: Bool) -> MTLTexture? {
        let existing = smooth ? mvSmoothTexture : mvTexture
        if let existing, existing.width == width, existing.height == height {
            return existing
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
        desc.usage = [.shaderRead, .shaderWrite]
        desc.storageMode = .private
        let created = device.makeTexture(descriptor: desc)
        if smooth {
            mvSmoothTexture = created
        } else {
            mvTexture = created
        }
        return created
    }

    private func makeTexture(_ buffer: CVPixelBuffer, plane: Int, keep: inout [CVMetalTexture]) -> MTLTexture? {
        var cvTex: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            cache,
            buffer,
            nil,
            plane == 0 ? .r8Unorm : .rg8Unorm,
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
        if pool?.width != width || pool?.height != height {
            var made: CVPixelBufferPool?
            let attrs: [String: Any] = [
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferPixelFormatTypeKey as String: format,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: String](),
                kCVPixelBufferMetalCompatibilityKey as String: true
            ]
            CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &made)
            pool = made.map { (width, height, $0) }
        }
        guard let pool else { return nil }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool.pool, &out)
        return out
    }
}

/// Real-time Metal Contrast-Adaptive Sharpening (CAS) + local detail clarity enhancer on NV12 luma.
/// Zero haloing, zero chroma drift, works across all iOS 16+ devices.
private final class MetalCASDetailEnhancer: @unchecked Sendable {
    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    kernel void casSharpenY(texture2d<float, access::read> inY [[texture(0)]],
                            texture2d<float, access::write> outY [[texture(1)]],
                            constant float &sharpness [[buffer(0)]],
                            uint2 gid [[thread_position_in_grid]]) {
        uint2 size = uint2(outY.get_width(), outY.get_height());
        if (gid.x >= size.x || gid.y >= size.y) return;

        int2 pos = int2(gid);
        int2 last = int2(size) - 1;
        float c = inY.read(gid).r;
        float n = inY.read(uint2(clamp(pos + int2(0, -1), int2(0), last))).r;
        float s = inY.read(uint2(clamp(pos + int2(0,  1), int2(0), last))).r;
        float w = inY.read(uint2(clamp(pos + int2(-1, 0), int2(0), last))).r;
        float e = inY.read(uint2(clamp(pos + int2( 1, 0), int2(0), last))).r;

        float mn = min(c, min(min(n, s), min(w, e)));
        float mx = max(c, max(max(n, s), max(w, e)));
        float amp = clamp(min(mn, 1.0 - mx) / max(mx, 1e-4), 0.0, 1.0);
        float weight = -sqrt(amp) * mix(0.125, 0.22, sharpness);
        float result = (c + (n + s + w + e) * weight) / (1.0 + 4.0 * weight);
        outY.write(float4(clamp(result, 16.0 / 255.0, 235.0 / 255.0), 0.0, 0.0, 1.0), gid);
    }

    kernel void copyUV(texture2d<float, access::read> inUV [[texture(0)]],
                       texture2d<float, access::write> outUV [[texture(1)]],
                       uint2 gid [[thread_position_in_grid]]) {
        if (gid.x >= outUV.get_width() || gid.y >= outUV.get_height()) return;
        outUV.write(inUV.read(gid), gid);
    }
    """

    private let queue: MTLCommandQueue
    private let sharpenPipeline: MTLComputePipelineState
    private let copyUVPipeline: MTLComputePipelineState
    private let cache: CVMetalTextureCache
    private var pool: (width: Int, height: Int, pool: CVPixelBufferPool)?

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let lib = try? device.makeLibrary(source: Self.shader, options: nil),
              let fSharp = lib.makeFunction(name: "casSharpenY"),
              let fCopy = lib.makeFunction(name: "copyUV"),
              let pSharp = try? device.makeComputePipelineState(function: fSharp),
              let pCopy = try? device.makeComputePipelineState(function: fCopy) else {
            return nil
        }
        var cache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache) == kCVReturnSuccess,
              let cache else {
            return nil
        }
        self.queue = queue
        self.sharpenPipeline = pSharp
        self.copyUVPipeline = pCopy
        self.cache = cache
    }

    func enhance(_ buffer: CVPixelBuffer, sharpness: Float = 0.65) -> CVPixelBuffer? {
        let format = CVPixelBufferGetPixelFormatType(buffer)
        guard CVPixelBufferGetPlaneCount(buffer) == 2,
              format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange else {
            return nil
        }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        guard let out = makeBuffer(width: width, height: height, format: format),
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeComputeCommandEncoder() else {
            return nil
        }

        var keep: [CVMetalTexture] = []
        guard let inY = makeTexture(buffer, plane: 0, format: .r8Unorm, keep: &keep),
              let inUV = makeTexture(buffer, plane: 1, format: .rg8Unorm, keep: &keep),
              let outY = makeTexture(out, plane: 0, format: .r8Unorm, keep: &keep),
              let outUV = makeTexture(out, plane: 1, format: .rg8Unorm, keep: &keep) else {
            enc.endEncoding()
            return nil
        }

        enc.setComputePipelineState(sharpenPipeline)
        enc.setTexture(inY, index: 0)
        enc.setTexture(outY, index: 1)
        var s = sharpness
        enc.setBytes(&s, length: MemoryLayout<Float>.size, index: 0)
        enc.dispatchUniformGrid(width: outY.width, height: outY.height)

        enc.setComputePipelineState(copyUVPipeline)
        enc.setTexture(inUV, index: 0)
        enc.setTexture(outUV, index: 1)
        enc.dispatchUniformGrid(width: outUV.width, height: outUV.height)

        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()
        withExtendedLifetime(keep) {}
        guard cmd.status == .completed else { return nil }
        CVBufferPropagateAttachments(buffer, out)
        return out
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
        if pool?.width != width || pool?.height != height {
            var made: CVPixelBufferPool?
            let attrs: [String: Any] = [
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferPixelFormatTypeKey as String: format,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: String](),
                kCVPixelBufferMetalCompatibilityKey as String: true
            ]
            CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &made)
            pool = made.map { (width, height, $0) }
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

    private let queue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState
    private let cache: CVMetalTextureCache
    private var pool: (width: Int, height: Int, pool: CVPixelBufferPool)?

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
        self.queue = queue
        self.pipeline = pipeline
        self.cache = cache
    }

    func convert(_ buffers: [CVPixelBuffer], strength: VideoHDRStrength) -> [CVPixelBuffer]? {
        guard let cmd = queue.makeCommandBuffer(),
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
            let attrs: [String: Any] = [
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: String](),
                kCVPixelBufferMetalCompatibilityKey as String: true
            ]
            CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &made)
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

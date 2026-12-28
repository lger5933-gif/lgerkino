import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CryptoKit
import Foundation
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Lock Screen Animated Artwork Aspect Ratio (iPhone & iPad iOS 26+)

public enum MusicAnimatedArtworkAspect: String, Sendable {
    case square1x1 = "1x1"
    case tall3x4 = "3x4"

    public var pixelSize: CGSize {
        switch self {
        case .square1x1: return CGSize(width: 640, height: 640)
        case .tall3x4: return CGSize(width: 600, height: 800)
        }
    }
}

#if canImport(UIKit)

/// Pure-local unified aesthetic looping MP4 synthesizer for iOS/iPadOS 26 Lock Screen (`MPMediaItemAnimatedArtwork`).
/// Transforms any HD album cover into a crisp 4.0-second looping video with a periodic light pulse
/// in both 1:1 and 3:4 aspect ratios with fast-start (`moov` front) H.264 encoding and disk LRU caching.
public actor MusicAnimatedArtworkGenerator {
    public static let shared = MusicAnimatedArtworkGenerator()

    private let cacheDirectory: URL
    private let fm = FileManager.default
    private var inflight: [String: Task<URL?, Never>] = [:]
    private let maxCachedFiles = 28
    private var isEncoding: Bool = false
    private var encodeWaiters: [CheckedContinuation<Void, Never>] = []
    private nonisolated static let encoderQueue = DispatchQueue(
        label: "com.lgerkino.music.artwork-encoder",
        qos: .utility
    )

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = caches.appendingPathComponent("MusicAnimatedArtwork", isDirectory: true)
        self.cacheDirectory = dir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // Only remove files from before this encoder session. The first write may
        // start before the asynchronous migration has enumerated the directory.
        let sessionStart = Date()
        DispatchQueue.global(qos: .utility).async {
            let fileMgr = FileManager.default
            guard let files = try? fileMgr.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
            for file in files {
                let name = file.lastPathComponent
                guard name.hasSuffix(".mp4"), !name.hasPrefix("v6-") else { continue }
                if name.hasPrefix(".tmp-") || name.hasPrefix("tmp-") {
                    guard let created = try? file.resourceValues(forKeys: [.creationDateKey]).creationDate,
                          created < sessionStart.addingTimeInterval(-3600) else { continue }
                }
                try? fileMgr.removeItem(at: file)
            }
        }
    }

    private func acquireEncoderSlot() async -> Bool {
        if Task.isCancelled { return false }
        if !isEncoding {
            isEncoding = true
            return true
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            encodeWaiters.append(continuation)
        }
        if Task.isCancelled {
            releaseEncoderSlot()
            return false
        }
        return true
    }

    private func releaseEncoderSlot() {
        if !encodeWaiters.isEmpty {
            let next = encodeWaiters.removeFirst()
            next.resume()
        } else {
            isEncoding = false
        }
    }

    /// Deterministic frame-0 preview image matching the generated looping video's first frame (zero pop on Lock Screen).
    public nonisolated static func renderPreviewImage(
        from source: UIImage,
        aspect: MusicAnimatedArtworkAspect,
        isDark: Bool
    ) -> UIImage {
        guard let cgSource = normalizedCGImage(from: source) else { return source }
        let size = aspect.pixelSize
        let palette = extractVibrantPalette(from: cgSource)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            drawFrame(
                in: ctx.cgContext,
                canvasSize: size,
                source: cgSource,
                palette: palette,
                isDark: isDark,
                phase: 0,
                isTall: aspect == .tall3x4
            )
        }
    }

    /// Returns a cached or newly encoded seamless looping MP4 URL for `MPMediaItemAnimatedArtwork`.
    public func videoURL(
        for source: UIImage,
        cacheKey: String,
        aspect: MusicAnimatedArtworkAspect,
        isDark: Bool
    ) async -> URL? {
        let safeKey = Self.sha256Hex("\(cacheKey)|\(aspect.rawValue)|rhythm-aurora|v6|\(isDark)")
        let targetURL = cacheDirectory.appendingPathComponent("v6-\(safeKey).mp4")

        if fm.fileExists(atPath: targetURL.path),
           let attrs = try? fm.attributesOfItem(atPath: targetURL.path),
           let size = attrs[.size] as? NSNumber,
           size.intValue > 8192 {
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: targetURL.path)
            return targetURL
        }

        if let existing = inflight[safeKey] {
            return await existing.value
        }

        guard !Task.isCancelled, let cgSource = Self.normalizedCGImage(from: source) else { return nil }
        let dir = cacheDirectory
        let task = Task<URL?, Never>(priority: .utility) {
            guard await self.acquireEncoderSlot() else { return nil }
            defer { self.releaseEncoderSlot() }
            // Keep only one encoder alive during lock, within the system's execution allowance.
            let lease = await MainActor.run {
                UIApplication.shared.beginBackgroundTask(withName: "MusicArtwork") {
                    Task { await MusicAnimatedArtworkGenerator.shared.cancelEncoding(safeKey) }
                }
            }
            let canEncode = await MainActor.run {
                lease != .invalid || UIApplication.shared.applicationState != .background
            }
            guard canEncode else { return nil }
            let encoded = await Self.encodeLoopingMP4Async(
                isDark: isDark,
                cgSource: cgSource,
                aspect: aspect,
                destinationURL: targetURL,
                directory: dir
            )
            if lease != .invalid {
                await MainActor.run { UIApplication.shared.endBackgroundTask(lease) }
            }
            return encoded
        }
        inflight[safeKey] = task
        let result = await task.value
        inflight.removeValue(forKey: safeKey)
        if result != nil {
            pruneOldCacheFilesIfNeeded()
        }
        return result
    }

    /// Pre-warms both 3:4 (primary Lock Screen) and 1:1 looping videos concurrently in the background.
    public func prewarm(source: UIImage, cacheKey: String, isDark: Bool) {
        Task(priority: .utility) {
            await prewarmAndWait(source: source, cacheKey: cacheKey, isDark: isDark)
        }
    }

    /// Awaits encoding of both 3:4 and 1:1 Lock Screen looping videos so callers can notify `MPNowPlayingInfoCenter`.
    public func prewarmAndWait(source: UIImage, cacheKey: String, isDark: Bool) async {
        async let tallURL = videoURL(for: source, cacheKey: cacheKey, aspect: .tall3x4, isDark: isDark)
        async let squareURL = videoURL(for: source, cacheKey: cacheKey, aspect: .square1x1, isDark: isDark)
        _ = await (tallURL, squareURL)
    }

    private func cancelEncoding(_ key: String) {
        inflight[key]?.cancel()
    }

    public func cancelInFlightEncodings() {
        inflight.values.forEach { $0.cancel() }
    }

    public func clearCache() {
        inflight.values.forEach { $0.cancel() }
        try? fm.removeItem(at: cacheDirectory)
        try? fm.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
    }

    private func pruneOldCacheFilesIfNeeded() {
        guard let urls = try? fm.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ), urls.count > maxCachedFiles else {
            return
        }
        let sorted = urls.sorted { lhs, rhs in
            let ld = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rd = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return ld > rd
        }
        for stale in sorted.dropFirst(maxCachedFiles) {
            try? fm.removeItem(at: stale)
        }
    }

    // MARK: - CoreGraphics + AVAssetWriter Seamless 4.0s (96 frames) H.264 Synthesis

    private struct LockScreenPalette {
        let primary: (r: CGFloat, g: CGFloat, b: CGFloat)
        let secondary: (r: CGFloat, g: CGFloat, b: CGFloat)
        let accent: (r: CGFloat, g: CGFloat, b: CGFloat)
    }

    /// Draws a `CGImage` right-side up inside a flipped (UIKit top-left origin) `CGContext`.
    private nonisolated static func drawUprightCGImage(_ image: CGImage, in rect: CGRect, context ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1.0, y: -1.0)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    private nonisolated static func encodeLoopingMP4Async(
        isDark: Bool,
        cgSource: CGImage,
        aspect: MusicAnimatedArtworkAspect,
        destinationURL: URL,
        directory: URL
    ) async -> URL? {
        guard !Task.isCancelled else { return nil }
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)

        let tempURL = directory.appendingPathComponent(".tmp-\(UUID().uuidString).mp4")
        try? fm.removeItem(at: tempURL)

        let size = aspect.pixelSize
        let width = Int(size.width)
        let height = Int(size.height)
        let fps: Int32 = 24
        let totalFrames = 96
        let palette = extractVibrantPalette(from: cgSource)
        let isTall = aspect == .tall3x4

        guard let writer = try? AVAssetWriter(outputURL: tempURL, fileType: .mp4) else {
            return nil
        }
        writer.shouldOptimizeForNetworkUse = true

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: isTall ? 1_900_000 : 1_650_000,
                AVVideoExpectedSourceFrameRateKey: Int(fps),
                AVVideoMaxKeyFrameIntervalKey: Int(fps),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264MainAutoLevel
            ]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false

        let pixelAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: pixelAttrs
        )
        guard writer.canAdd(input) else { return nil }
        writer.add(input)

        guard writer.startWriting() else { return nil }
        writer.startSession(atSourceTime: .zero)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)

        final class EncodeState: @unchecked Sendable {
            private let lock = NSLock()
            private var cancelled = false
            private var finished = false
            var frameIndex = 0
            var completion: CheckedContinuation<Bool, Never>?
            func markCancelled() {
                lock.lock()
                cancelled = true
                lock.unlock()
            }
            var isCancelled: Bool {
                lock.lock()
                defer { lock.unlock() }
                return cancelled
            }
            func claimFinish() -> Bool {
                lock.lock()
                defer { lock.unlock() }
                if finished { return false }
                finished = true
                return true
            }
        }
        let state = EncodeState()

        let fedAllFrames: Bool = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                Self.encoderQueue.async {
                    if state.isCancelled {
                        _ = state.claimFinish()
                        continuation.resume(returning: false)
                    } else {
                        state.completion = continuation
                    }
                }
                input.requestMediaDataWhenReady(on: Self.encoderQueue) {
                    while input.isReadyForMoreMediaData {
                        if state.isCancelled || writer.status == .failed || writer.status == .cancelled {
                            if state.claimFinish() {
                                input.markAsFinished()
                                continuation.resume(returning: false)
                            }
                            return
                        }
                        if state.frameIndex >= totalFrames {
                            if state.claimFinish() {
                                input.markAsFinished()
                                continuation.resume(returning: true)
                            }
                            return
                        }

                        let frameIdx = state.frameIndex
                        state.frameIndex += 1

                        var pixelBuffer: CVPixelBuffer?
                        if let pool = adaptor.pixelBufferPool {
                            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBuffer)
                        } else {
                            CVPixelBufferCreate(
                                kCFAllocatorDefault,
                                width,
                                height,
                                kCVPixelFormatType_32BGRA,
                                pixelAttrs as CFDictionary,
                                &pixelBuffer
                            )
                        }
                        guard let pb = pixelBuffer else {
                            if state.claimFinish() { continuation.resume(returning: false) }
                            return
                        }

                        CVPixelBufferLockBaseAddress(pb, [])
                        guard let baseAddr = CVPixelBufferGetBaseAddress(pb),
                           let cgCtx = CGContext(
                            data: baseAddr,
                            width: width,
                            height: height,
                            bitsPerComponent: 8,
                            bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                            space: colorSpace,
                            bitmapInfo: bitmapInfo.rawValue
                           ) else {
                            CVPixelBufferUnlockBaseAddress(pb, [])
                            if state.claimFinish() { continuation.resume(returning: false) }
                            return
                        }
                        do {
                            // Flip CoreGraphics coordinate space to UIKit top-left origin so drawing matches preview 1:1.
                            cgCtx.translateBy(x: 0, y: CGFloat(height))
                            cgCtx.scaleBy(x: 1, y: -1)
                            cgCtx.interpolationQuality = .high

                            let phase = (2.0 * Double.pi * Double(frameIdx)) / Double(totalFrames)
                            drawFrame(
                                in: cgCtx,
                                canvasSize: size,
                                source: cgSource,
                                palette: palette,
                                isDark: isDark,
                                phase: phase,
                                isTall: isTall
                            )
                        }
                        CVPixelBufferUnlockBaseAddress(pb, [])

                        let pts = CMTime(value: CMTimeValue(frameIdx), timescale: fps)
                        if !adaptor.append(pb, withPresentationTime: pts) {
                            if state.claimFinish() { continuation.resume(returning: false) }
                            return
                        }
                    }
                }
            }
        } onCancel: {
            state.markCancelled()
            Self.encoderQueue.async {
                if state.claimFinish() {
                    input.markAsFinished()
                    state.completion?.resume(returning: false)
                }
            }
        }

        guard fedAllFrames, !Task.isCancelled, !state.isCancelled else {
            writer.cancelWriting()
            try? fm.removeItem(at: tempURL)
            return nil
        }

        await writer.finishWriting()

        guard writer.status == .completed, !Task.isCancelled else {
            try? fm.removeItem(at: tempURL)
            return nil
        }

        try? fm.removeItem(at: destinationURL)
        do {
            try fm.moveItem(at: tempURL, to: destinationURL)
            return destinationURL
        } catch {
            NSLog("Artwork movie commit failed: %@", error.localizedDescription)
            try? fm.removeItem(at: tempURL)
            return nil
        }
    }

    /// Continuous at both ends of the loop, including the speed of the pulse.
    nonisolated static func lightPulse(phase: Double) -> CGFloat {
        let wave = 0.5 + 0.5 * cos(phase * 4)
        return CGFloat(wave * wave)
    }

    private nonisolated static func drawFrame(
        in ctx: CGContext,
        canvasSize: CGSize,
        source: CGImage,
        palette: LockScreenPalette,
        isDark: Bool,
        phase: Double,
        isTall: Bool
    ) {
        let w = canvasSize.width
        let h = canvasSize.height
        let rect = CGRect(origin: .zero, size: canvasSize)
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        let sinP = CGFloat(sin(phase))
        let cosP = CGFloat(cos(phase))
        let sin2P = CGFloat(sin(phase * 2.0))
        let cos2P = CGFloat(cos(phase * 2.0))

        let beatKick = lightPulse(phase: phase)
        let grooveWave = CGFloat(0.5 + 0.5 * sin(phase * 2.0))

        if isDark {
            ctx.setFillColor(red: 0.032, green: 0.030, blue: 0.042, alpha: 1.0)
        } else {
            ctx.setFillColor(red: 0.95, green: 0.92, blue: 0.86, alpha: 1.0)
        }
        ctx.fill(rect)

        let p1 = palette.primary
        let p2 = palette.secondary
        let p3 = palette.accent

        // 2. Three bold orbiting luminous aurora orbs pulsing strongly with the beat
        let orb1Center = CGPoint(
            x: w * (0.24 + 0.34 * cosP),
            y: h * (0.22 + 0.24 * sinP)
        )
        let orb2Center = CGPoint(
            x: w * (0.76 - 0.32 * sinP),
            y: h * (0.68 - 0.26 * cosP)
        )
        let orb3Center = CGPoint(
            x: w * (0.50 + 0.30 * sin2P),
            y: h * (0.44 + 0.22 * cos2P)
        )

        let beatBoost: CGFloat = 1.0 + beatKick * 0.34
        drawRadialOrb(
            in: ctx,
            colorSpace: colorSpace,
            center: orb1Center,
            radius: max(w, h) * (0.68 + beatKick * 0.14),
            rgb: p1,
            alpha: min(0.95, 0.72 * beatBoost)
        )
        drawRadialOrb(
            in: ctx,
            colorSpace: colorSpace,
            center: orb2Center,
            radius: max(w, h) * (0.66 + grooveWave * 0.12),
            rgb: p2,
            alpha: min(0.92, 0.66 * beatBoost)
        )
        drawRadialOrb(
            in: ctx,
            colorSpace: colorSpace,
            center: orb3Center,
            radius: max(w, h) * (0.52 + beatKick * 0.16),
            rgb: p3,
            alpha: min(0.82, 0.48 + beatKick * 0.28)
        )

        let imgW = CGFloat(max(1, source.width))
        let imgH = CGFloat(max(1, source.height))
        let sourceRatio = imgW / imgH

        if isTall && sourceRatio >= 0.85 {
            // Restrained, silky floating album sleeve with soft optical floor reflection
            let baseSide = w * 0.76
            let pulseScale: CGFloat = 1.0 + beatKick * 0.012 + grooveWave * 0.016
            let sleeveSide = baseSide * pulseScale
            let sleeveWidth = sleeveSide * min(1, sourceRatio)
            let sleeveHeight = sleeveSide * min(1, 1 / sourceRatio)
            let centerX = w * 0.5 + sinP * 6.0
            let centerY = h * 0.42 + cos2P * 5.0 - beatKick * 2.5
            let tiltAngle = CGFloat(sin(phase)) * 0.018 + CGFloat(sin(phase * 2.0)) * 0.008

            // Subtle optical floor reflection beneath the floating album sleeve
            let reflTop = centerY + sleeveHeight * 0.5 + 14.0
            let reflH = min(sleeveHeight * 0.34, max(40, h - reflTop - 24))
            let reflRect = CGRect(x: centerX - sleeveWidth * 0.48, y: reflTop, width: sleeveWidth * 0.96, height: reflH)
            ctx.saveGState()
            let reflPath = UIBezierPath(roundedRect: reflRect, cornerRadius: sleeveSide * 0.06).cgPath
            ctx.addPath(reflPath)
            ctx.clip()
            ctx.setAlpha(0.24)
            // Intentional optical mirror flip (directly drawing CGImage in flipped CGContext mirrors top<->bottom)
            ctx.draw(source, in: CGRect(x: reflRect.minX, y: reflRect.minY, width: reflRect.width, height: sleeveHeight * 0.96))
            ctx.setAlpha(1.0)
            if let reflFade = CGGradient(
                colorsSpace: colorSpace,
                colors: [
                    UIColor(red: 0.032, green: 0.030, blue: 0.042, alpha: 0.25).cgColor,
                    UIColor(red: 0.032, green: 0.030, blue: 0.042, alpha: 0.92).cgColor
                ] as CFArray,
                locations: [0.0, 1.0]
            ) {
                ctx.drawLinearGradient(
                    reflFade,
                    start: CGPoint(x: reflRect.midX, y: reflRect.minY),
                    end: CGPoint(x: reflRect.midX, y: reflRect.maxY),
                    options: []
                )
            }
            ctx.restoreGState()

            // Rotating beat-breathing album sleeve
            ctx.saveGState()
            ctx.translateBy(x: centerX, y: centerY)
            ctx.rotate(by: tiltAngle)

            let sleeveRect = CGRect(x: -sleeveWidth * 0.5, y: -sleeveHeight * 0.5,
                                    width: sleeveWidth, height: sleeveHeight)
            let radius = sleeveSide * 0.07
            let clipPath = UIBezierPath(roundedRect: sleeveRect, cornerRadius: radius).cgPath

            // Soft pigment ambient shadow
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: -sinP * 5, height: 16),
                blur: 32 + beatKick * 10,
                color: UIColor(red: p1.r, green: p1.g, blue: p1.b, alpha: 0.58).cgColor
            )
            ctx.addPath(clipPath)
            ctx.setFillColor(UIColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1).cgColor)
            ctx.fillPath()
            ctx.restoreGState()

            ctx.saveGState()
            ctx.addPath(clipPath)
            ctx.clip()
            drawUprightCGImage(source, in: sleeveRect, context: ctx)

            // Sweeping holographic prism sheen across sleeve glass
            let sheenShift = sinP * sleeveSide * 0.72
            if let sheen = CGGradient(
                colorsSpace: colorSpace,
                colors: [
                    UIColor.white.withAlphaComponent(0).cgColor,
                    UIColor.white.withAlphaComponent(0.08 + beatKick * 0.05).cgColor,
                    UIColor.white.withAlphaComponent(0).cgColor
                ] as CFArray,
                locations: [0.0, 0.5, 1.0]
            ) {
                ctx.drawLinearGradient(
                    sheen,
                    start: CGPoint(x: sleeveRect.minX - sleeveSide * 0.3 + sheenShift, y: sleeveRect.minY),
                    end: CGPoint(x: sleeveRect.maxX + sleeveSide * 0.3 + sheenShift, y: sleeveRect.maxY),
                    options: []
                )
            }
            ctx.restoreGState()

            // Glowing beat-pulsing rim
            ctx.addPath(clipPath)
            ctx.setStrokeColor(UIColor.white.withAlphaComponent(0.28 + beatKick * 0.34).cgColor)
            ctx.setLineWidth(1.6 + beatKick * 1.0)
            ctx.strokePath()
            ctx.restoreGState()

            // Rhythmic 17-bar audio spectrum wave dancing below the floating sleeve
            let barCount = 17
            let barAreaWidth = w * 0.68
            let barSpacing = barAreaWidth / CGFloat(barCount)
            let barWidth = max(4.0, barSpacing * 0.44)
            let baseY = h * 0.80
            for idx in 0..<barCount {
                let norm = Double(idx) / Double(barCount - 1)
                let centerWeight = 1.0 - abs(norm - 0.5) * 1.45
                let harmonic = 0.5 + 0.5 * sin(phase * 2.0 + Double(idx) * 0.68)
                let subHarmonic = 0.5 + 0.5 * cos(phase * 4.0 - Double(idx) * 0.92)
                let barH = max(8.0, (12.0 + CGFloat(harmonic * 26.0 + subHarmonic * 18.0) + beatKick * 30.0) * CGFloat(max(0.32, centerWeight)))
                let bx = (w - barAreaWidth) * 0.5 + CGFloat(idx) * barSpacing + (barSpacing - barWidth) * 0.5
                let barRect = CGRect(x: bx, y: baseY - barH * 0.5, width: barWidth, height: barH)
                let barPath = UIBezierPath(roundedRect: barRect, cornerRadius: barWidth * 0.5).cgPath
                ctx.addPath(barPath)
                let mixT = CGFloat(norm)
                let br = p1.r * (1 - mixT) + p3.r * mixT
                let bg = p1.g * (1 - mixT) + p3.g * mixT
                let bb = p1.b * (1 - mixT) + p3.b * mixT
                ctx.setFillColor(UIColor(red: min(1, br * 1.35 + 0.2), green: min(1, bg * 1.35 + 0.2), blue: min(1, bb * 1.35 + 0.2), alpha: 0.72 + beatKick * 0.22).cgColor)
                ctx.fillPath()
            }
        } else {
            // 1:1 Lock Screen widget/compact slot or tall 3:4 full-bleed cover: restrained beat breathing + sway
            let scale: CGFloat = 1.05 + beatKick * 0.010 + grooveWave * 0.010
            let coverScale = max(w / imgW, h / imgH) * scale
            let drawW = imgW * coverScale
            let drawH = imgH * coverScale
            let swayX = sinP * w * 0.012
            let swayY = cos2P * h * 0.009
            let tiltAngle = CGFloat(sin(phase)) * 0.014

            ctx.saveGState()
            ctx.translateBy(x: w * 0.5 + swayX, y: h * 0.5 + swayY)
            ctx.rotate(by: tiltAngle)
            let drawRect = CGRect(
                x: -drawW * 0.5,
                y: isTall ? (-h * 0.52) : (-drawH * 0.5),
                width: drawW,
                height: drawH
            )
            drawUprightCGImage(source, in: drawRect, context: ctx)
            ctx.restoreGState()

            // Luminous sweeping aurora light leak over the cover on every beat
            let sweepX = sinP * w * 0.55
            if let sheen = CGGradient(
                colorsSpace: colorSpace,
                colors: [
                    UIColor.clear.cgColor,
                    UIColor(red: p3.r, green: p3.g, blue: p3.b, alpha: 0.10 + beatKick * 0.06).cgColor,
                    UIColor.white.withAlphaComponent(0.06 + beatKick * 0.04).cgColor,
                    UIColor.clear.cgColor
                ] as CFArray,
                locations: [0.0, 0.42, 0.55, 1.0]
            ) {
                ctx.saveGState()
                ctx.setBlendMode(.screen)
                ctx.drawLinearGradient(
                    sheen,
                    start: CGPoint(x: -w * 0.25 + sweepX, y: 0),
                    end: CGPoint(x: w * 1.25 + sweepX, y: h),
                    options: []
                )
                ctx.restoreGState()
            }

            if isTall {
                let darkFloor = UIColor(red: 0.04, green: 0.04, blue: 0.05, alpha: 1)
                if let vignette = CGGradient(
                    colorsSpace: colorSpace,
                    colors: [
                        darkFloor.withAlphaComponent(0.0).cgColor,
                        darkFloor.withAlphaComponent(0.0).cgColor,
                        darkFloor.withAlphaComponent(0.50).cgColor,
                        darkFloor.withAlphaComponent(0.88).cgColor
                    ] as CFArray,
                    locations: [0.0, 0.62, 0.84, 1.0]
                ) {
                    ctx.drawLinearGradient(
                        vignette,
                        start: CGPoint(x: w * 0.5, y: 0),
                        end: CGPoint(x: w * 0.5, y: h),
                        options: []
                    )
                }
            }
        }
    }

    private nonisolated static func drawRadialOrb(
        in ctx: CGContext,
        colorSpace: CGColorSpace,
        center: CGPoint,
        radius: CGFloat,
        rgb: (r: CGFloat, g: CGFloat, b: CGFloat),
        alpha: CGFloat
    ) {
        guard let grad = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                UIColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: alpha).cgColor,
                UIColor(red: rgb.r * 0.7, green: rgb.g * 0.7, blue: rgb.b * 0.7, alpha: alpha * 0.35).cgColor,
                UIColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 0).cgColor
            ] as CFArray,
            locations: [0.0, 0.45, 1.0]
        ) else { return }
        ctx.drawRadialGradient(
            grad,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: radius,
            options: [.drawsAfterEndLocation]
        )
    }

    private nonisolated static func normalizedCGImage(from image: UIImage) -> CGImage? {
        if let cg = image.cgImage, image.imageOrientation == .up {
            return cg
        }
        let maxSide: CGFloat = 720
        let scale = min(1.0, maxSide / max(image.size.width, image.size.height, 1))
        let targetSize = CGSize(
            width: max(64, (image.size.width * scale).rounded()),
            height: max(64, (image.size.height * scale).rounded())
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let rendered = UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        return rendered.cgImage
    }

    private nonisolated static func extractVibrantPalette(from cgImage: CGImage) -> LockScreenPalette {
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return LockScreenPalette(
                primary: (0.76, 0.32, 0.26),
                secondary: (0.24, 0.44, 0.78),
                accent: (0.90, 0.56, 0.32)
            )
        }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

        var rSum: Double = 0
        var gSum: Double = 0
        var bSum: Double = 0
        var wSum: Double = 0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255.0
            let g = Double(pixels[i + 1]) / 255.0
            let b = Double(pixels[i + 2]) / 255.0
            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let sat = maxC > 0 ? (maxC - minC) / maxC : 0
            let weight = 0.22 + sat * 1.85
            rSum += r * weight
            gSum += g * weight
            bSum += b * weight
            wSum += weight
        }
        guard wSum > 0 else {
            return LockScreenPalette(
                primary: (0.76, 0.32, 0.26),
                secondary: (0.24, 0.44, 0.78),
                accent: (0.90, 0.56, 0.32)
            )
        }

        let avgR = CGFloat(rSum / wSum)
        let avgG = CGFloat(gSum / wSum)
        let avgB = CGFloat(bSum / wSum)

        var h: CGFloat = 0
        var s: CGFloat = 0
        var v: CGFloat = 0
        var a: CGFloat = 0
        UIColor(red: avgR, green: avgG, blue: avgB, alpha: 1).getHue(&h, saturation: &s, brightness: &v, alpha: &a)

        // Boost chromatic energy so even muted/monochrome covers produce rich concert-stage lighting
        let boostedS = max(0.42, min(0.88, s * 1.45 + 0.18))
        let boostedV = max(0.52, min(0.86, v * 1.15 + 0.14))
        let primary = rgbTuple(hue: h, saturation: boostedS, brightness: boostedV)
        let secondary = rgbTuple(hue: (h + 0.14).truncatingRemainder(dividingBy: 1.0), saturation: min(0.90, boostedS * 1.05), brightness: max(0.48, boostedV * 0.88))
        let accent = rgbTuple(hue: (h + 0.88).truncatingRemainder(dividingBy: 1.0), saturation: min(0.94, boostedS * 1.12), brightness: min(0.94, boostedV * 1.12))
        return LockScreenPalette(primary: primary, secondary: secondary, accent: accent)
    }

    private nonisolated static func rgbTuple(hue: CGFloat, saturation: CGFloat, brightness: CGFloat) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        UIColor(hue: hue, saturation: saturation, brightness: brightness, alpha: 1).getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b)
    }

    private nonisolated static func sha256Hex(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}

#endif

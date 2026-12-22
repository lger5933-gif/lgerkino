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
/// Transforms any HD album cover into a crisp 4.0-second 120-BPM beat-pulsing, fluid-aurora looping video
/// in both 1:1 and 3:4 aspect ratios with fast-start (`moov` front) H.264 encoding and disk LRU caching.
public actor MusicAnimatedArtworkGenerator {
    public static let shared = MusicAnimatedArtworkGenerator()

    private let cacheDirectory: URL
    private let fm = FileManager.default
    private var inflight: [String: Task<URL?, Never>] = [:]
    private let maxCachedFiles = 28

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = caches.appendingPathComponent("MusicAnimatedArtwork", isDirectory: true)
        self.cacheDirectory = dir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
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
        let safeKey = Self.sha256Hex("\(cacheKey)|\(aspect.rawValue)|rhythm-aurora|v3")
        let targetURL = cacheDirectory.appendingPathComponent("\(safeKey).mp4")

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

        guard let cgSource = Self.normalizedCGImage(from: source) else {
            return nil
        }

        let dir = cacheDirectory
        let task = Task.detached(priority: .userInitiated) { () -> URL? in
            Self.encodeLoopingMP4(
                cgSource: cgSource,
                aspect: aspect,
                destinationURL: targetURL,
                directory: dir
            )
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

    public func clearCache() {
        inflight.values.forEach { $0.cancel() }
        inflight.removeAll()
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

    // MARK: - CoreGraphics + AVAssetWriter Seamless 4.0s (96-Frame 120-BPM Groove) H.264 Synthesis

    private struct LockScreenPalette {
        let primary: (r: CGFloat, g: CGFloat, b: CGFloat)
        let secondary: (r: CGFloat, g: CGFloat, b: CGFloat)
        let accent: (r: CGFloat, g: CGFloat, b: CGFloat)
    }

    private nonisolated static func encodeLoopingMP4(
        cgSource: CGImage,
        aspect: MusicAnimatedArtworkAspect,
        destinationURL: URL,
        directory: URL
    ) -> URL? {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)

        let tempURL = directory.appendingPathComponent("tmp-\(UUID().uuidString).mp4")
        try? fm.removeItem(at: tempURL)

        let size = aspect.pixelSize
        let width = Int(size.width)
        let height = Int(size.height)
        let fps: Int32 = 24
        let totalFrames = 96 // 4.0s seamless 120-BPM 8-beat loop (fast encode + instant Lock Screen playback)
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

        for frameIdx in 0..<totalFrames {
            if Task.isCancelled {
                writer.cancelWriting()
                try? fm.removeItem(at: tempURL)
                return nil
            }
            var waitCount = 0
            while !input.isReadyForMoreMediaData && waitCount < 400 {
                Thread.sleep(forTimeInterval: 0.005)
                waitCount += 1
            }
            guard input.isReadyForMoreMediaData else {
                writer.cancelWriting()
                try? fm.removeItem(at: tempURL)
                return nil
            }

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
            guard let pb = pixelBuffer else { continue }

            CVPixelBufferLockBaseAddress(pb, [])
            if let baseAddr = CVPixelBufferGetBaseAddress(pb),
               let cgCtx = CGContext(
                data: baseAddr,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                space: colorSpace,
                bitmapInfo: bitmapInfo.rawValue
               ) {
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
                    phase: phase,
                    isTall: isTall
                )
            }
            CVPixelBufferUnlockBaseAddress(pb, [])

            let pts = CMTime(value: CMTimeValue(frameIdx), timescale: fps)
            _ = adaptor.append(pb, withPresentationTime: pts)
        }

        input.markAsFinished()
        let sema = DispatchSemaphore(value: 0)
        writer.finishWriting {
            sema.signal()
        }
        _ = sema.wait(timeout: .now() + 12.0)

        guard writer.status == .completed else {
            try? fm.removeItem(at: tempURL)
            return nil
        }

        try? fm.removeItem(at: destinationURL)
        do {
            try fm.moveItem(at: tempURL, to: destinationURL)
            return destinationURL
        } catch {
            try? fm.removeItem(at: tempURL)
            return nil
        }
    }

    private nonisolated static func drawFrame(
        in ctx: CGContext,
        canvasSize: CGSize,
        source: CGImage,
        palette: LockScreenPalette,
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

        // Crisp 4-beat musical kick envelope per 4.0s seamless loop (120 BPM groove)
        let beatCycles = (phase / (2.0 * Double.pi)) * 4.0
        let beatFrac = beatCycles - floor(beatCycles)
        let beatKick = CGFloat(exp(-beatFrac * 4.8))
        let grooveWave = CGFloat(0.5 + 0.5 * sin(phase * 2.0))

        // 1. Deep nocturnal obsidian base
        ctx.setFillColor(red: 0.032, green: 0.030, blue: 0.042, alpha: 1.0)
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
            // 3:4 Lock Screen with 1:1 album cover: floating beat-dancing sleeve + shockwave rings + rhythm bars
            let baseSide = w * 0.76
            let pulseScale: CGFloat = 1.0 + beatKick * 0.075 + grooveWave * 0.022
            let sleeveSide = baseSide * pulseScale
            let centerX = w * 0.5 + sinP * 14.0
            let centerY = h * 0.43 + cos2P * 11.0 - beatKick * 6.0
            let tiltAngle = CGFloat(sin(phase)) * 0.058 + CGFloat(sin(phase * 2.0)) * 0.022 // ±4.2° rhythmic groove rock

            // Expanding beat shockwave rings behind the cover
            let ringExpansion = CGFloat(beatFrac)
            let ringRadius = baseSide * (0.46 + ringExpansion * 0.34)
            let ringAlpha = max(0, (1.0 - ringExpansion) * 0.46)
            ctx.saveGState()
            ctx.setStrokeColor(UIColor(red: p3.r, green: p3.g, blue: p3.b, alpha: ringAlpha).cgColor)
            ctx.setLineWidth(2.6 + (1.0 - ringExpansion) * 3.0)
            ctx.addArc(center: CGPoint(x: centerX, y: centerY), radius: ringRadius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            ctx.strokePath()

            let ring2Frac = (beatFrac + 0.5).truncatingRemainder(dividingBy: 1.0)
            let ring2Radius = baseSide * (0.44 + CGFloat(ring2Frac) * 0.32)
            let ring2Alpha = max(0, (1.0 - CGFloat(ring2Frac)) * 0.34)
            ctx.setStrokeColor(UIColor(red: p1.r, green: p1.g, blue: p1.b, alpha: ring2Alpha).cgColor)
            ctx.setLineWidth(1.8)
            ctx.addArc(center: CGPoint(x: centerX, y: centerY), radius: ring2Radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            ctx.strokePath()
            ctx.restoreGState()

            // Rotating beat-dancing album sleeve
            ctx.saveGState()
            ctx.translateBy(x: centerX, y: centerY)
            ctx.rotate(by: tiltAngle)

            let sleeveRect = CGRect(x: -sleeveSide * 0.5, y: -sleeveSide * 0.5, width: sleeveSide, height: sleeveSide)
            let radius = sleeveSide * 0.07
            let clipPath = UIBezierPath(roundedRect: sleeveRect, cornerRadius: radius).cgPath

            // Vivid beat-reactive pigment glow shadow
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: -sinP * 10, height: 18),
                blur: 34 + beatKick * 18,
                color: UIColor(red: p1.r, green: p1.g, blue: p1.b, alpha: 0.65).cgColor
            )
            ctx.addPath(clipPath)
            ctx.setFillColor(UIColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1).cgColor)
            ctx.fillPath()
            ctx.restoreGState()

            ctx.saveGState()
            ctx.addPath(clipPath)
            ctx.clip()
            ctx.draw(source, in: sleeveRect)

            // Sweeping holographic prism sheen across sleeve glass
            let sheenShift = sinP * sleeveSide * 0.72
            if let sheen = CGGradient(
                colorsSpace: colorSpace,
                colors: [
                    UIColor.white.withAlphaComponent(0).cgColor,
                    UIColor.white.withAlphaComponent(0.18 + beatKick * 0.14).cgColor,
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
            // 1:1 Lock Screen widget/compact slot or tall 3:4 full-bleed cover: bold beat zoom + sway + prism sheen
            let scale: CGFloat = 1.06 + beatKick * 0.085 + grooveWave * 0.025
            let coverScale = max(w / imgW, h / imgH) * scale
            let drawW = imgW * coverScale
            let drawH = imgH * coverScale
            let swayX = sinP * w * 0.026
            let swayY = cos2P * h * 0.018
            let tiltAngle = CGFloat(sin(phase)) * 0.032

            ctx.saveGState()
            ctx.translateBy(x: w * 0.5 + swayX, y: h * 0.5 + swayY)
            ctx.rotate(by: tiltAngle)
            let drawRect = CGRect(
                x: -drawW * 0.5,
                y: isTall ? (-h * 0.5) : (-drawH * 0.5),
                width: drawW,
                height: drawH
            )
            ctx.draw(source, in: drawRect)
            ctx.restoreGState()

            // Luminous sweeping aurora light leak over the cover on every beat
            let sweepX = sinP * w * 0.55
            if let sheen = CGGradient(
                colorsSpace: colorSpace,
                colors: [
                    UIColor.clear.cgColor,
                    UIColor(red: p3.r, green: p3.g, blue: p3.b, alpha: 0.22 + beatKick * 0.16).cgColor,
                    UIColor.white.withAlphaComponent(0.14 + beatKick * 0.12).cgColor,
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

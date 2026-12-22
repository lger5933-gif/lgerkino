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
        case .square1x1: return CGSize(width: 480, height: 480)
        case .tall3x4: return CGSize(width: 480, height: 640)
        }
    }
}

#if canImport(UIKit)

/// Pure-local unified aesthetic looping MP4 synthesizer for iOS/iPadOS 26 Lock Screen (`MPMediaItemAnimatedArtwork`).
/// Transforms any HD album cover into a seamless 6-second breathing + fluid-wash looping video in both 1:1 and 3:4
/// aspect ratios, matched to the app's Warm Paper or Obsidian Darkroom aesthetic, with disk LRU caching.
public actor MusicAnimatedArtworkGenerator {
    public static let shared = MusicAnimatedArtworkGenerator()

    private let cacheDirectory: URL
    private let fm = FileManager.default
    private var inflight: [String: Task<URL?, Never>] = [:]
    private let maxCachedFiles = 24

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
        let palette = extractAmbientRGB(from: cgSource)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            drawFrame(
                in: ctx.cgContext,
                canvasSize: size,
                source: cgSource,
                ambientRGB: palette,
                phase: 0,
                isDark: isDark,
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
        let safeKey = Self.sha256Hex("\(cacheKey)|\(aspect.rawValue)|\(isDark ? "dark" : "paper")|v1")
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
        let task = Task.detached(priority: .utility) { () -> URL? in
            Self.encodeLoopingMP4(
                cgSource: cgSource,
                aspect: aspect,
                isDark: isDark,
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

    /// Pre-warms both 1:1 and 3:4 Lock Screen looping videos in the background.
    public func prewarm(source: UIImage, cacheKey: String, isDark: Bool) {
        Task(priority: .utility) {
            _ = await videoURL(for: source, cacheKey: cacheKey, aspect: .tall3x4, isDark: isDark)
            _ = await videoURL(for: source, cacheKey: cacheKey, aspect: .square1x1, isDark: isDark)
        }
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

    // MARK: - CoreGraphics + AVAssetWriter Seamless 6s 24fps H.264 Synthesis

    private nonisolated static func encodeLoopingMP4(
        cgSource: CGImage,
        aspect: MusicAnimatedArtworkAspect,
        isDark: Bool,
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
        let totalFrames = 144 // 6.0s seamless loop
        let ambientRGB = extractAmbientRGB(from: cgSource)
        let isTall = aspect == .tall3x4

        guard let writer = try? AVAssetWriter(outputURL: tempURL, fileType: .mp4) else {
            return nil
        }
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: isTall ? 1_450_000 : 1_200_000,
                AVVideoExpectedSourceFrameRateKey: Int(fps),
                AVVideoMaxKeyFrameIntervalKey: Int(fps * 2),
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
                // Flip CoreGraphics coordinate space to UIKit top-left origin so drawing matches UI preview 1:1.
                cgCtx.translateBy(x: 0, y: CGFloat(height))
                cgCtx.scaleBy(x: 1, y: -1)
                cgCtx.interpolationQuality = .high

                let phase = (2.0 * Double.pi * Double(frameIdx)) / Double(totalFrames)
                drawFrame(
                    in: cgCtx,
                    canvasSize: size,
                    source: cgSource,
                    ambientRGB: ambientRGB,
                    phase: phase,
                    isDark: isDark,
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
        ambientRGB: (r: CGFloat, g: CGFloat, b: CGFloat),
        phase: Double,
        isDark: Bool,
        isTall: Bool
    ) {
        let w = canvasSize.width
        let h = canvasSize.height
        let rect = CGRect(origin: .zero, size: canvasSize)
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        // 1. Theme-adapted base canvas
        if isDark {
            ctx.setFillColor(red: 0.059, green: 0.055, blue: 0.051, alpha: 1.0) // #0F0E0D
        } else {
            ctx.setFillColor(red: 0.961, green: 0.945, blue: 0.910, alpha: 1.0) // #F5F1E8
        }
        ctx.fill(rect)

        // 2. Full-bleed breathing & gently drifting album cover
        let sinP = CGFloat(sin(phase))
        let cosP = CGFloat(cos(phase))
        let scale: CGFloat = 1.09 + 0.042 * sinP
        let driftX: CGFloat = w * 0.022 * sinP
        let driftY: CGFloat = h * 0.018 * cosP

        let imgW = CGFloat(source.width)
        let imgH = CGFloat(source.height)
        let coverScale = max(w / max(imgW, 1), h / max(imgH, 1)) * scale
        let drawW = imgW * coverScale
        let drawH = imgH * coverScale
        let drawRect = CGRect(
            x: (w - drawW) * 0.5 + driftX,
            y: (h - drawH) * 0.5 + driftY,
            width: drawW,
            height: drawH
        )

        ctx.saveGState()
        ctx.draw(source, in: drawRect)
        ctx.restoreGState()

        // 3. Orbiting fluid ambient color orbs derived from the album palette
        let orb1Center = CGPoint(x: w * (0.28 + 0.20 * cosP), y: h * (0.24 + 0.14 * sinP))
        let orb2Center = CGPoint(x: w * (0.74 - 0.18 * sinP), y: h * (0.76 - 0.14 * cosP))
        let orbAlpha1: CGFloat = isDark ? 0.34 : 0.24
        let orbAlpha2: CGFloat = isDark ? 0.28 : 0.20

        if let grad1 = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                UIColor(red: ambientRGB.r, green: ambientRGB.g, blue: ambientRGB.b, alpha: orbAlpha1).cgColor,
                UIColor(red: ambientRGB.r, green: ambientRGB.g, blue: ambientRGB.b, alpha: 0).cgColor
            ] as CFArray,
            locations: [0, 1]
        ) {
            ctx.drawRadialGradient(
                grad1,
                startCenter: orb1Center,
                startRadius: 0,
                endCenter: orb1Center,
                endRadius: max(w, h) * 0.62,
                options: [.drawsAfterEndLocation]
            )
        }

        let warmTint = isDark
            ? UIColor(red: 0.863, green: 0.420, blue: 0.306, alpha: orbAlpha2) // #DC6B4E
            : UIColor(red: 0.961, green: 0.945, blue: 0.910, alpha: orbAlpha2 + 0.14)
        if let grad2 = CGGradient(
            colorsSpace: colorSpace,
            colors: [warmTint.cgColor, warmTint.withAlphaComponent(0).cgColor] as CFArray,
            locations: [0, 1]
        ) {
            ctx.drawRadialGradient(
                grad2,
                startCenter: orb2Center,
                startRadius: 0,
                endCenter: orb2Center,
                endRadius: max(w, h) * 0.58,
                options: [.drawsAfterEndLocation]
            )
        }

        // 4. Slow diagonal specular sheen sweep (film/vinyl optical highlight)
        let sheenShift = CGFloat(sin(phase)) * w * 0.28
        if let sheen = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                UIColor.white.withAlphaComponent(0).cgColor,
                UIColor.white.withAlphaComponent(isDark ? 0.08 : 0.13).cgColor,
                UIColor.white.withAlphaComponent(0).cgColor
            ] as CFArray,
            locations: [0.0, 0.5, 1.0]
        ) {
            ctx.drawLinearGradient(
                sheen,
                start: CGPoint(x: -w * 0.2 + sheenShift, y: 0),
                end: CGPoint(x: w * 1.1 + sheenShift, y: h),
                options: []
            )
        }

        // 5. Editorial top/bottom legibility vignette (keeps Lock Screen clock & controls crisp on iPhone & iPad)
        let veilBase = isDark
            ? UIColor(red: 0.059, green: 0.055, blue: 0.051, alpha: 1)
            : UIColor(red: 0.11, green: 0.095, blue: 0.085, alpha: 1)
        let topAlpha: CGFloat = isTall ? (isDark ? 0.36 : 0.22) : (isDark ? 0.18 : 0.10)
        let botAlpha: CGFloat = isTall ? (isDark ? 0.58 : 0.42) : (isDark ? 0.28 : 0.18)
        if let vignette = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                veilBase.withAlphaComponent(topAlpha).cgColor,
                veilBase.withAlphaComponent(0.0).cgColor,
                veilBase.withAlphaComponent(0.0).cgColor,
                veilBase.withAlphaComponent(botAlpha).cgColor
            ] as CFArray,
            locations: [0.0, 0.26, 0.62, 1.0]
        ) {
            ctx.drawLinearGradient(
                vignette,
                start: CGPoint(x: w * 0.5, y: 0),
                end: CGPoint(x: w * 0.5, y: h),
                options: []
            )
        }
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

    private nonisolated static func extractAmbientRGB(from cgImage: CGImage) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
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
            return (0.72, 0.35, 0.24)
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
            let weight = 0.25 + sat * 1.5
            rSum += r * weight
            gSum += g * weight
            bSum += b * weight
            wSum += weight
        }
        guard wSum > 0 else { return (0.72, 0.35, 0.24) }
        return (CGFloat(rSum / wSum), CGFloat(gSum / wSum), CGFloat(bSum / wSum))
    }

    private nonisolated static func sha256Hex(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}

#endif

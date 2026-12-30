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

// End an expired assertion on the main actor without waiting for the video
// writer to drain. Normal completion can safely race the expiration callback.
@MainActor
private final class ArtworkBackgroundLease {
    private var identifier = UIBackgroundTaskIdentifier.invalid
    init(key: String) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: "MusicArtwork") { [weak self] in
            guard let self, self.identifier != .invalid else { return }
            self.end()
            Task { await MusicAnimatedArtworkGenerator.shared.cancelEncoding(key) }
        }
    }

    var canEncode: Bool {
        identifier != .invalid || UIApplication.shared.applicationState != .background
    }

    func end() {
        guard identifier != .invalid else { return }
        let old = identifier
        identifier = .invalid
        UIApplication.shared.endBackgroundTask(old)
    }
}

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
                guard name.hasSuffix(".mp4"), !name.hasPrefix("v8-") else { continue }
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
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            drawFrame(
                in: ctx.cgContext,
                canvasSize: size,
                source: cgSource,
                isDark: isDark,
                phase: 0
            )
        }
    }

    /// A signed CDN URL can change without changing the artwork, or serve a different
    /// master at the same address. Use the rendered pixels and resolution for both caches.
    nonisolated static func sourceKey(_ image: UIImage) -> String {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let rect = CGRect(x: 0, y: 0, width: 64, height: 64)
        let sample = UIGraphicsImageRenderer(size: rect.size, format: format).image { _ in
            image.draw(in: rect)
        }
        guard let pixels = sample.cgImage?.dataProvider?.data else { return UUID().uuidString }
        let data = pixels as Data
        let digest = SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
        return "\(image.size.width * image.scale)x\(image.size.height * image.scale)-\(digest)"
    }

    nonisolated static func variantID(_ key: String, aspect: MusicAnimatedArtworkAspect, isDark: Bool) -> String {
        "v8-" + sha256Hex("\(key)|\(aspect.rawValue)|\(isDark)")
    }

    /// Returns a cached or newly encoded seamless looping MP4 URL for `MPMediaItemAnimatedArtwork`.
    public func videoURL(
        for source: UIImage,
        cacheKey: String,
        aspect: MusicAnimatedArtworkAspect,
        isDark: Bool,
        prioritizeCurrent: Bool = false
    ) async -> URL? {
        guard !Task.isCancelled else { return nil }
        let safeKey = Self.variantID(cacheKey, aspect: aspect, isDark: isDark)
        let targetURL = cacheDirectory.appendingPathComponent("\(safeKey).mp4")
        if prioritizeCurrent {
            for (key, job) in inflight where key != safeKey { job.cancel() }
        }

        if fm.fileExists(atPath: targetURL.path),
           let attrs = try? fm.attributesOfItem(atPath: targetURL.path),
           let size = attrs[.size] as? NSNumber,
           size.intValue > 8192 {
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: targetURL.path)
            return targetURL
        }

        if let existing = inflight[safeKey] {
            let value = await existing.value
            if !existing.isCancelled || Task.isCancelled { return value }
            // A rapid A → B → A may rejoin a cancelled job before its owner unwinds.
            if inflight[safeKey] == existing { inflight[safeKey] = nil }
            return await videoURL(for: source, cacheKey: cacheKey, aspect: aspect, isDark: isDark, prioritizeCurrent: prioritizeCurrent)
        }

        guard !Task.isCancelled, let cgSource = Self.normalizedCGImage(from: source) else { return nil }
        let dir = cacheDirectory
        let task = Task<URL?, Never>(priority: .utility) {
            guard await self.acquireEncoderSlot() else { return nil }
            defer { self.releaseEncoderSlot() }
            // Keep only one encoder alive during lock, within the system's execution allowance.
            let lease = await ArtworkBackgroundLease(key: safeKey)
            guard await lease.canEncode else { return nil }
            let encoded = await Self.encodeLoopingMP4Async(
                isDark: isDark,
                cgSource: cgSource,
                aspect: aspect,
                destinationURL: targetURL,
                directory: dir
            )
            await lease.end()
            return encoded
        }
        inflight[safeKey] = task
        let result = await task.value
        if inflight[safeKey] == task { inflight[safeKey] = nil }
        if result != nil {
            pruneOldCacheFilesIfNeeded()
        }
        return result
    }

    fileprivate func cancelEncoding(_ key: String) {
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
                        autoreleasepool {
                            // Flip CoreGraphics coordinate space to UIKit top-left origin so drawing matches preview 1:1.
                            cgCtx.translateBy(x: 0, y: CGFloat(height))
                            cgCtx.scaleBy(x: 1, y: -1)
                            cgCtx.interpolationQuality = .high

                            let phase = (2.0 * Double.pi * Double(frameIdx)) / Double(totalFrames)
                            drawFrame(
                                in: cgCtx,
                                canvasSize: size,
                                source: cgSource,
                                isDark: isDark,
                                phase: phase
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

        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(totalFrames), timescale: fps))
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
        isDark: Bool,
        phase: Double
    ) {
        let w = canvasSize.width
        let h = canvasSize.height
        let width = CGFloat(source.width)
        let height = CGFloat(source.height)
        // Periodic position and velocity, with enough overscan for the largest drift.
        let scale = max(w / width, h / height) * (1.036 - 0.022 * CGFloat(cos(phase)))
        let frame = CGRect(x: (w - width * scale) / 2 + w * 0.005 * CGFloat(sin(phase)),
                           y: (h - height * scale) / 2 + h * 0.005 * CGFloat(sin(2 * phase)),
                           width: width * scale, height: height * scale)
        ctx.interpolationQuality = .high
        ctx.setFillColor(gray: isDark ? 0 : 1, alpha: 1)
        ctx.fill(CGRect(origin: .zero, size: canvasSize))
        drawUprightCGImage(source, in: frame, context: ctx)
        ctx.setFillColor(gray: 0, alpha: 0.036 * (1 - lightPulse(phase: phase)))
        ctx.fill(CGRect(origin: .zero, size: canvasSize))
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

    private nonisolated static func sha256Hex(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}

#endif

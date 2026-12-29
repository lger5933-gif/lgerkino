import Accelerate
import CryptoKit
import ImageIO
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - High-Performance Native Image Cache (Async Downsampling + Zero Main-Thread Disk I/O)

/// Zero-dependency, 120Hz-scroll-friendly poster image cache supporting TVBox/Douban/Baidu anti-hotlink headers.
/// - Main thread ONLY touches `NSCache` (zero synchronous disk reads, zero main-thread JPEG/WebP decoding).
/// - Background `ImageIO` downsampling pre-decodes images directly to target pixel bounds (`kCGImageSourceShouldCacheImmediately`),
///   cutting poster RAM usage & GPU upload time by ~85% for locked 120fps scrolling.
/// Lightweight async concurrency limiter so fast scrolling never stampedes dozens of simultaneous ImageIO decodes.
actor KinoImageDecodeGate {
    private let maxConcurrent: Int
    private var active: Int = 0
    private var waiters: [(id: UUID, continuation: CheckedContinuation<Bool, Never>)] = []

    init(maxConcurrent: Int = 4) {
        self.maxConcurrent = max(1, maxConcurrent)
    }

    // Speculative work yields instead of forming a queue in front of visible cells.
    func acquire(speculative: Bool = false) async -> Bool {
        guard !Task.isCancelled else { return false }
        if active < maxConcurrent {
            active += 1
            return true
        }
        guard !speculative || waiters.count < maxConcurrent else { return false }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiters.append((id, continuation))
            }
        } onCancel: {
            Task { await self.withdraw(id) }
        }
    }

    private func withdraw(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(returning: false)
    }

    func release() {
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.continuation.resume(returning: true)
        } else {
            active = max(0, active - 1)
        }
    }
}

public final class KinoImageCache: @unchecked Sendable {
    public static let shared = KinoImageCache()

    #if canImport(UIKit)
    private struct InflightEntry {
        let token: UInt64
        let task: Task<UIImage?, Never>
        let speculative: Bool
        var waiters: Int
    }

    private final class AtomicReleaseOnce: @unchecked Sendable {
        private let lock = NSLock()
        private var released = false

        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if released { return false }
            released = true
            return true
        }
    }

    private let memoryCache = NSCache<NSString, UIImage>()
    private let inflightLock = NSLock()
    private var nextInflightToken: UInt64 = 1
    private var inflightTasks: [String: InflightEntry] = [:]
    private let foregroundNetworkGate = KinoImageDecodeGate(maxConcurrent: 6)
    private let prefetchNetworkGate = KinoImageDecodeGate(maxConcurrent: 2)
    private let musicNetworkGate = KinoImageDecodeGate(maxConcurrent: 6)
    private let decodeGate = KinoImageDecodeGate(maxConcurrent: 4)
    #endif
    private let diskDirectory: URL
    private let session: URLSession
    #if canImport(UIKit)
    private var lifecycleObservers: [NSObjectProtocol] = []
    #endif

    private init() {
        #if canImport(UIKit)
        memoryCache.countLimit = 320
        memoryCache.totalCostLimit = 72 * 1024 * 1024 // ~72MB downsampled decoded bitmaps
        #endif

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        diskDirectory = caches.appendingPathComponent("LgerkinoPosters", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)

        let config = URLSessionConfiguration.default
        config.httpMaximumConnectionsPerHost = 8
        config.timeoutIntervalForRequest = 12
        config.urlCache = URLCache(memoryCapacity: 16 * 1024 * 1024, diskCapacity: 120 * 1024 * 1024)
        self.session = URLSession(configuration: config)

        #if canImport(UIKit)
        let memObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.purgeMemoryOnly()
        }
        let bgObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.purgeMemoryOnly()
            DispatchQueue.global(qos: .utility).async {
                self?.pruneDiskCache(maxBytes: 180 * 1024 * 1024)
            }
        }
        lifecycleObservers = [memObserver, bgObserver]
        #endif
    }

    private func diskKey(for urlString: String) -> String {
        let digest = SHA256.hash(data: Data(urlString.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func memoryKey(for urlString: String, maxPixelSize: Int) -> String {
        "\(maxPixelSize)::\(urlString)"
    }

    #if canImport(UIKit)
    /// Instant O(1) memory-only lookup safe to call directly on the main thread during scrolling.
    /// Always quantizes `maxPixelSize` to match `loadImage`'s bucket so callers like 240/460/520px never miss cache.
    public func memoryCachedImage(for urlString: String, maxPixelSize: Int = 480) -> UIImage? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let bucket = Self.quantizedPixelBucket(maxPixelSize)
        let key = memoryKey(for: trimmed, maxPixelSize: bucket) as NSString
        return memoryCache.object(forKey: key)
    }

    /// Stores a decoded image (and optionally raw encoded bytes to disk) into the shared cache so
    /// direct fallback downloaders (e.g. Lock Screen artwork loader) immediately hydrate UI cover views.
    public func storeDecodedImage(
        _ image: UIImage,
        rawData: Data? = nil,
        for urlString: String,
        maxPixelSize: Int = 960
    ) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let bucket = Self.quantizedPixelBucket(maxPixelSize)
        let key = memoryKey(for: trimmed, maxPixelSize: bucket)
        storeInMemory(image, key: key)
        if let rawData, !rawData.isEmpty {
            let fileURL = diskDirectory.appendingPathComponent(diskKey(for: trimmed))
            DispatchQueue.global(qos: .utility).async {
                if !FileManager.default.fileExists(atPath: fileURL.path) {
                    try? rawData.write(to: fileURL, options: .atomic)
                }
            }
        }
    }

    private static func isMusicArtworkHost(_ host: String) -> Bool {
        host.contains("126.net")
            || host.contains("music.163.com")
            || host.contains("mzstatic.com")
            || host.contains("itunes.apple.com")
            || host.contains("gtimg.cn")
            || host.contains("qq.com")
            || host.contains("kuwo.cn")
            || host.contains("kugou.com")
            || host.contains("joox.com")
            || host.contains("migu.cn")
    }

    /// Legacy compatibility shim — returns memory cache immediately (never blocks main thread with disk I/O).
    public func cachedImage(for urlString: String) -> UIImage? {
        memoryCachedImage(for: urlString, maxPixelSize: 480)
    }

    /// Low-priority lookahead pre-decoder (1.5-screen prefetch for 120Hz shelf scrolling).
    /// Skips URLs already decoded in memory and runs bounded off-main-thread ImageIO downsampling.
    public func prefetch(urls: [String], maxPixelSize: Int = 480) {
        let bucket = Self.quantizedPixelBucket(maxPixelSize)
        var pending: [String] = []
        pending.reserveCapacity(min(urls.count, 16))
        var seen = Set<String>()
        for raw in urls {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            if memoryCachedImage(for: trimmed, maxPixelSize: bucket) == nil {
                pending.append(trimmed)
                if pending.count >= 16 { break }
            }
        }
        guard !pending.isEmpty else { return }
        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            await withTaskGroup(of: Void.self) { group in
                let maxParallel = min(3, pending.count)
                var nextIdx = 0
                for _ in 0..<maxParallel {
                    let url = pending[nextIdx]
                    nextIdx += 1
                    group.addTask {
                        _ = await self.loadImage(from: url, maxPixelSize: bucket, isPrefetch: true)
                    }
                }
                while await group.next() != nil, nextIdx < pending.count {
                    let url = pending[nextIdx]
                    nextIdx += 1
                    group.addTask {
                        _ = await self.loadImage(from: url, maxPixelSize: bucket, isPrefetch: true)
                    }
                }
            }
        }
    }

    /// Asynchronous cache + disk + network loader with dual-lane foreground/prefetch gating,
    /// off-main-thread `ImageIO` downsampling, concurrency throttling, and deduplication.
    public func loadImage(from urlString: String, maxPixelSize: Int = 480, isPrefetch: Bool = false) async -> UIImage? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let bucketSize = Self.quantizedPixelBucket(maxPixelSize)
        if let mem = memoryCachedImage(for: trimmed, maxPixelSize: bucketSize) {
            return mem
        }
        guard !Task.isCancelled else { return nil }

        let taskKey = memoryKey(for: trimmed, maxPixelSize: bucketSize)
        let isMusicHost = Self.isMusicArtworkHost(URL(string: trimmed)?.host?.lowercased() ?? "")
        let (task, token, joinedPrefetch): (Task<UIImage?, Never>, UInt64, Bool) = {
            inflightLock.lock()
            defer { inflightLock.unlock() }
            if var existing = inflightTasks[taskKey], !existing.task.isCancelled {
                existing.waiters += 1
                inflightTasks[taskKey] = existing
                return (existing.task, existing.token, existing.speculative && !isPrefetch)
            }
            let assignedToken = nextInflightToken
            nextInflightToken &+= 1
            let created = Task.detached(priority: isPrefetch ? .utility : .userInitiated) { [weak self] () -> UIImage? in
                guard let self else { return nil }
                defer {
                    self.inflightLock.lock()
                    if self.inflightTasks[taskKey]?.token == assignedToken {
                        self.inflightTasks.removeValue(forKey: taskKey)
                    }
                    self.inflightLock.unlock()
                }
                guard !Task.isCancelled else { return nil }

                let fileHash = self.diskKey(for: trimmed)
                let fileURL = self.diskDirectory.appendingPathComponent(fileHash)

                // 1. Off-main-thread disk hit -> bounded ImageIO downsample directly from disk URL
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    guard await self.decodeGate.acquire() else { return nil }
                    let decoded: UIImage? = Task.isCancelled
                        ? nil
                        : Self.downsampleImage(at: fileURL, maxPixelSize: bucketSize)
                    await self.decodeGate.release()
                    if let decoded {
                        self.storeInMemory(decoded, key: taskKey)
                        return decoded
                    }
                }

                guard !Task.isCancelled else { return nil }

                // 2. Network fetch with bounded concurrency (dedicated music fast lane so cinema hosts never starve covers)
                let candidates = Self.candidateURLs(for: trimmed, maxPixelSize: bucketSize)
                guard !candidates.isEmpty else { return nil }

                var downloaded: Data?
                var decoded: UIImage?
                let activeGate: KinoImageDecodeGate
                if isMusicHost {
                    activeGate = self.musicNetworkGate
                } else if isPrefetch {
                    activeGate = self.prefetchNetworkGate
                } else {
                    activeGate = self.foregroundNetworkGate
                }
                guard await activeGate.acquire(speculative: isPrefetch) else { return nil }
                outer: for (candidateIdx, url) in candidates.enumerated() {
                    if Task.isCancelled { break outer }
                    let host = url.host?.lowercased() ?? ""
                    let isTMDB = host.contains("tmdb.org") || host.contains("themoviedb.org")
                    let isBangumi = host.contains("bgm.tv")
                    let isDouban = host.contains("doubanio.com")
                    let isMusicCDN = Self.isMusicArtworkHost(host)
                    let maxAttempts = isPrefetch ? 1 : 2

                    for attempt in 0..<maxAttempts {
                        if Task.isCancelled { break outer }
                        let timeout: TimeInterval = isPrefetch ? 4 : (attempt == 0 ? 6 : (isMusicCDN || isBangumi ? 10 : 12))
                        var request = URLRequest(url: url, timeoutInterval: timeout)
                        if attempt > 0 { request.cachePolicy = .reloadIgnoringLocalCacheData }
                        if isMusicCDN {
                            // Mainland China direct-connect music CDNs (NetEase / QQ / Kuwo / Kugou / Apple / JOOX)
                            // work fastest without forged self-Referer headers that some edge nodes throttle or reject.
                            request.setValue("image/webp,image/apng,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
                            if attempt == 1 && (host.contains("126.net") || host.contains("music.163.com")) {
                                request.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
                            }
                        } else {
                            request.setValue(TVBoxClient.defaultUserAgent, forHTTPHeaderField: "User-Agent")
                            request.setValue("image/webp,image/apng,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
                            if isDouban {
                                request.setValue("https://m.douban.com/movie/", forHTTPHeaderField: "Referer")
                            } else if isBangumi {
                                // First attempt sends clean request (lain.bgm.tv CDN doesn't require Referer and some proxies reject cross-site Referer); retry with bgm.tv Referer.
                                if attempt == 1 {
                                    request.setValue("https://bgm.tv/", forHTTPHeaderField: "Referer")
                                }
                            } else if host.contains("hdslb.com") || host.contains("bilibili.com") {
                                request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
                            } else if host.contains("baidu.com") {
                                request.setValue("https://www.baidu.com/", forHTTPHeaderField: "Referer")
                            } else if !isTMDB, !host.isEmpty {
                                request.setValue("\(url.scheme ?? "https")://\(host)/", forHTTPHeaderField: "Referer")
                            }
                        }

                        if let (candidate, resp) = try? await self.session.data(for: request),
                           let http = resp as? HTTPURLResponse,
                           (200..<300).contains(http.statusCode),
                           !candidate.isEmpty {
                            let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
                            if !contentType.contains("text/html"), !Task.isCancelled {
                                guard await self.decodeGate.acquire() else { break outer }
                                decoded = Self.downsampleImage(data: candidate, maxPixelSize: bucketSize)
                                    ?? UIImage(data: candidate)?.preparingForDisplay()
                                await self.decodeGate.release()
                                if decoded != nil {
                                    downloaded = candidate
                                    break outer
                                }
                            }
                        }
                        if attempt + 1 < maxAttempts || candidateIdx + 1 < candidates.count {
                            try? await Task.sleep(nanoseconds: 160_000_000)
                        }
                    }
                }
                await activeGate.release()
                guard !Task.isCancelled, let data = downloaded else { return nil }

                guard let decoded else { return nil }
                try? data.write(to: fileURL, options: .atomic)
                self.storeInMemory(decoded, key: taskKey)
                return decoded
            }
            inflightTasks[taskKey] = InflightEntry(token: assignedToken, task: created, speculative: isPrefetch, waiters: 1)
            return (created, assignedToken, false)
        }()

        // If every cell waiting on a cinema poster scrolls off-screen, cancel the detached task so
        // fast-fling scrolling never starves newly visible posters. For music covers, let an active
        // download finish populating cache when toggling between Motion Mode and Normal Mode!
        let releaseOnce = AtomicReleaseOnce()
        let image = await withTaskCancellationHandler {
            let result = await task.value
            if releaseOnce.claim() {
                releaseWaiter(for: taskKey, token: token, cancelIfZero: false)
            }
            return result
        } onCancel: {
            if releaseOnce.claim() {
                releaseWaiter(for: taskKey, token: token, cancelIfZero: !isMusicHost)
            }
        }
        if image == nil, joinedPrefetch, !Task.isCancelled {
            return await loadImage(from: trimmed, maxPixelSize: bucketSize)
        }
        return image
    }

    private func releaseWaiter(for taskKey: String, token: UInt64, cancelIfZero: Bool) {
        inflightLock.lock()
        defer { inflightLock.unlock() }
        guard var entry = inflightTasks[taskKey], entry.token == token else { return }
        entry.waiters = max(0, entry.waiters - 1)
        if entry.waiters == 0 && cancelIfZero {
            entry.task.cancel()
            inflightTasks.removeValue(forKey: taskKey)
        } else {
            inflightTasks[taskKey] = entry
        }
    }

    /// Pre-blurred 160px ambient backdrop bitmap cached in memory — eliminates live SwiftUI `.blur()`
    /// and `.drawingGroup()` offscreen render passes inside ScrollViews (e.g. VodDetailView header).
    public func memoryCachedBlurredImage(for urlString: String) -> UIImage? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return memoryCache.object(forKey: "blur160::\(trimmed)" as NSString)
    }

    public func loadBlurredImage(from urlString: String) async -> UIImage? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let blurKey = "blur160::\(trimmed)"
        if let hit = memoryCache.object(forKey: blurKey as NSString) {
            return hit
        }
        guard let base = await loadImage(from: trimmed, maxPixelSize: 160),
              let cgImage = base.cgImage else {
            return nil
        }
        let blurred = await Task.detached(priority: .utility) {
            Self.preblurThumbnail(cgImage)
        }.value
        if let blurred {
            storeInMemory(blurred, key: blurKey)
            return blurred
        }
        return base
    }

    private static func preblurThumbnail(_ cgImage: CGImage) -> UIImage? {
        let width = max(16, min(160, cgImage.width))
        let height = max(16, min(160, cgImage.height))
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let bytesPerRow = width * 4
        let bufferSize = bytesPerRow * height
        guard let srcData = malloc(bufferSize), let tmpData = malloc(bufferSize) else { return nil }
        defer {
            free(srcData)
            free(tmpData)
        }
        guard let ctx = CGContext(
            data: srcData,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var bufA = vImage_Buffer(data: srcData, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: bytesPerRow)
        var bufB = vImage_Buffer(data: tmpData, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: bytesPerRow)
        let kernel: UInt32 = 17
        for pass in 0..<3 {
            if pass % 2 == 0 {
                vImageBoxConvolve_ARGB8888(&bufA, &bufB, nil, 0, 0, kernel, kernel, nil, vImage_Flags(kvImageEdgeExtend))
            } else {
                vImageBoxConvolve_ARGB8888(&bufB, &bufA, nil, 0, 0, kernel, kernel, nil, vImage_Flags(kvImageEdgeExtend))
            }
        }
        // 3 passes leaves result in bufB (tmpData)
        guard let outCtx = CGContext(
            data: tmpData,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ), let outCG = outCtx.makeImage() else {
            return nil
        }
        return UIImage(cgImage: outCG)
    }

    private func storeInMemory(_ image: UIImage, key: String) {
        let pixelCost: Int
        if let cg = image.cgImage {
            pixelCost = max(1, cg.bytesPerRow * cg.height)
        } else {
            pixelCost = Int(image.size.width * image.size.height * 4)
        }
        memoryCache.setObject(image, forKey: key as NSString, cost: pixelCost)
    }

    public static func quantizedPixelBucket(_ requested: Int) -> Int {
        if requested <= 180 { return 160 }
        if requested <= 520 { return 480 }
        return 960
    }

    private static func downsampleImage(at fileURL: URL, maxPixelSize: Int) -> UIImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }
        return createThumbnail(from: source, maxPixelSize: maxPixelSize)
    }

    private static func downsampleImage(data: Data, maxPixelSize: Int) -> UIImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return nil
        }
        return createThumbnail(from: source, maxPixelSize: maxPixelSize)
    }

    private static func createThumbnail(from source: CGImageSource, maxPixelSize: Int) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixelSize)
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
    #endif

    /// Immediately frees decoded in-memory bitmaps & URLCache RAM without touching disk posters.
    public func purgeMemoryOnly() {
        #if canImport(UIKit)
        memoryCache.removeAllObjects()
        #endif
        session.configuration.urlCache?.removeAllCachedResponses()
    }

    /// Computes total disk bytes occupied by cached posters in the cache directory.
    public func diskCacheSizeBytes() -> Int64 {
        Self.directorySizeBytes(at: diskDirectory)
    }

    public func formattedDiskCacheSize() -> String {
        ByteCountFormatter.string(fromByteCount: diskCacheSizeBytes(), countStyle: .file)
    }

    /// Prunes oldest cached files (LRU by modification date) until disk usage falls under `maxBytes`.
    @discardableResult
    public func pruneDiskCache(maxBytes: Int64) -> Int {
        Self.pruneDirectory(at: diskDirectory, maxBytes: maxBytes)
    }

    public static func directorySizeBytes(at directory: URL) -> Int64 {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        return urls.reduce(into: Int64(0)) { total, url in
            if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                total += Int64(size)
            }
        }
    }

    @discardableResult
    public static func pruneDirectory(at directory: URL, maxBytes: Int64) -> Int {
        let limit = max(0, maxBytes)
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }

        struct Entry {
            let url: URL
            let size: Int64
            let modified: Date
        }

        var entries: [Entry] = []
        var totalBytes: Int64 = 0
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = Int64(values?.fileSize ?? 0)
            let modified = values?.contentModificationDate ?? .distantPast
            totalBytes += size
            entries.append(Entry(url: url, size: size, modified: modified))
        }

        guard totalBytes > limit else { return 0 }
        entries.sort { $0.modified < $1.modified }

        var removed = 0
        for entry in entries where totalBytes > limit {
            if (try? fm.removeItem(at: entry.url)) != nil {
                totalBytes -= entry.size
                removed += 1
            }
        }
        return removed
    }

    public func clearCache() {
        purgeMemoryOnly()
        let dir = diskDirectory
        DispatchQueue.global(qos: .utility).async {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    /// Builds ordered candidate URLs with size-aware Bangumi CDN optimization and fallbacks.
    /// For shelf thumbnails (`maxPixelSize <= 520`), Bangumi `/pic/cover/c/` (~9KB, 400px) is ~25x smaller
    /// and far more reliable than `/pic/cover/l/` (~250KB-2MB), falling back to `/l/` if needed.
    public static func candidateURLs(for raw: String, maxPixelSize: Int) -> [URL] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let primary = sanitizedURL(from: trimmed) else { return [] }
        var out: [URL] = []

        let host = primary.host?.lowercased() ?? ""
        if host.contains("bgm.tv") {
            let abs = primary.absoluteString
            if maxPixelSize <= 520, abs.contains("/pic/cover/l/") {
                if let compact = sanitizedURL(from: abs.replacingOccurrences(of: "/pic/cover/l/", with: "/pic/cover/c/")) {
                    out.append(compact)
                }
                out.append(primary)
            } else if abs.contains("/pic/cover/l/") {
                out.append(primary)
                if let compact = sanitizedURL(from: abs.replacingOccurrences(of: "/pic/cover/l/", with: "/pic/cover/c/")) {
                    out.append(compact)
                }
            } else if abs.contains("/pic/cover/c/") {
                out.append(primary)
                if let medium = sanitizedURL(from: abs.replacingOccurrences(of: "/pic/cover/c/", with: "/pic/cover/m/")) {
                    out.append(medium)
                }
            } else {
                out.append(primary)
            }
        } else if host.contains("126.net") || host.contains("music.163.com") {
            out.append(primary)
            let abs = primary.absoluteString
            if abs.contains("?param=") {
                let base = abs.components(separatedBy: "?param=").first ?? abs
                if let fallback500 = sanitizedURL(from: "\(base)?param=500y500"), fallback500 != primary {
                    out.append(fallback500)
                }
                if let rawBase = sanitizedURL(from: base), rawBase != primary {
                    out.append(rawBase)
                }
            }
        } else if host.contains("mzstatic.com") {
            out.append(primary)
            let abs = primary.absoluteString
            if abs.contains("/800x800bb.") {
                if let fallback600 = sanitizedURL(from: abs.replacingOccurrences(of: "/800x800bb.", with: "/600x600bb.")) {
                    out.append(fallback600)
                }
            }
        } else {
            out.append(primary)
        }
        return out
    }

    private static func sanitizedURL(from raw: String) -> URL? {
        var s = raw
        if s.hasPrefix("//") {
            s = "https:\(s)"
        }
        if let direct = URL(string: s) {
            return direct
        }
        if let encoded = s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            return URL(string: encoded)
        }
        return nil
    }
}

// MARK: - 120Hz Zero-GeometryReader Cached Poster Image View

public struct KinoPosterImage: View {
    public let urlString: String
    public var cornerRadius: CGFloat = KinoTheme.Radius.small
    public var placeholderIcon: String = "film"
    public var maxPixelSize: Int = 480
    public var showBorder: Bool = true
    public var fallbackTitle: String? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.kinoIsTabActive) private var tabActive
    #if canImport(UIKit)
    @State private var loadedImage: UIImage?
    @State private var loadedURL: String
    #endif
    @State private var failed: Bool = false
    /// False while a freshly downloaded image fades in with subtle settle.
    @State private var revealed: Bool = true
    @State private var retryNonce: Int = 0

    public init(
        urlString: String,
        cornerRadius: CGFloat = KinoTheme.Radius.small,
        placeholderIcon: String = "film",
        maxPixelSize: Int = 480,
        showBorder: Bool = true,
        fallbackTitle: String? = nil
    ) {
        self.urlString = urlString
        self.cornerRadius = cornerRadius
        self.placeholderIcon = placeholderIcon
        self.maxPixelSize = maxPixelSize
        self.showBorder = showBorder
        self.fallbackTitle = fallbackTitle
        #if canImport(UIKit)
        _loadedURL = State(initialValue: urlString)
        _loadedImage = State(initialValue: KinoImageCache.shared.memoryCachedImage(for: urlString, maxPixelSize: maxPixelSize))
        #endif
    }

    private struct LoadKey: Equatable {
        let maxPixelSize: Int
        let urlString: String
        let retryNonce: Int
    }

    public var body: some View {
        // Color.clear (when loaded) or placeholder gradient is the sole layout-driving view so decoded
        // image intrinsic dimensions never push grid columns wider — zero GeometryReader overhead per cell!
        Group {
            #if canImport(UIKit)
            if loadedURL == urlString && loadedImage != nil {
                Color.clear
            } else {
                placeholderGradient
            }
            #else
            placeholderGradient
            #endif
        }
        .overlay {
            #if canImport(UIKit)
            if loadedURL == urlString, let img = loadedImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .opacity(revealed ? 1 : 0)
                    .scaleEffect((revealed || reduceMotion) ? 1.0 : 1.03)
            } else if failed, let initial = fallbackInitial {
                VStack(spacing: 4) {
                    Text(initial)
                        .font(KinoTheme.Typography.editorialTitle(size: 24, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.textSecondary.opacity(0.82))
                    if let title = fallbackTitle {
                        Text(title)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(KinoTheme.Palette.textTertiary)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 8)
                    }
                }
            } else {
                Image(systemName: failed ? "photo" : placeholderIcon)
                    .font(.system(size: 18, weight: .light))
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
            }
            #else
            Image(systemName: placeholderIcon)
                .font(.system(size: 18, weight: .light))
                .foregroundStyle(KinoTheme.Palette.textTertiary)
            #endif
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            if showBorder {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.6)
            }
        }
        .onAppear {
            #if canImport(UIKit)
            if failed && loadedImage == nil && !urlString.isEmpty && retryNonce < 2 {
                retryNonce &+= 1
            }
            #endif
        }
        .task(id: tabActive ? LoadKey(maxPixelSize: maxPixelSize, urlString: urlString, retryNonce: retryNonce) : nil) {
            #if canImport(UIKit)
            guard tabActive else { return }
            if loadedURL != urlString {
                loadedImage = nil
                loadedURL = urlString
                retryNonce = 0
            }
            failed = false
            guard !urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                failed = true
                return
            }
            if let cached = KinoImageCache.shared.memoryCachedImage(for: urlString, maxPixelSize: maxPixelSize) {
                loadedImage = cached
                revealed = true
                return
            }
            // Keep a visible image during cache eviction or a higher-resolution request.
            if loadedImage != nil { revealed = true }
            // Skip transient cells during a fast scroll. Memory hits above stay synchronous.
            if maxPixelSize <= 520 {
                try? await Task.sleep(nanoseconds: 45_000_000)
                guard !Task.isCancelled else { return }
            }
            let startedAt = CACurrentMediaTime()
            if let fetched = await KinoImageCache.shared.loadImage(from: urlString, maxPixelSize: maxPixelSize) {
                guard !Task.isCancelled else { return }
                let elapsed = CACurrentMediaTime() - startedAt
                if elapsed < 0.045 {
                    revealed = true
                    loadedImage = fetched
                } else {
                    revealed = false
                    loadedImage = fetched
                    withAnimation(reduceMotion ? KinoMotion.reducedFade : .easeOut(duration: 0.25)) {
                        revealed = true
                    }
                }
            } else if !Task.isCancelled, loadedImage == nil {
                failed = true
                if retryNonce == 0 {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    guard !Task.isCancelled, loadedURL == urlString else { return }
                    retryNonce += 1
                }
            }
            #endif
        }
    }

    private var fallbackInitial: String? {
        guard let title = fallbackTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
              let first = title.first else { return nil }
        return String(first)
    }

    private var placeholderGradient: some View {
        LinearGradient(
            colors: [
                KinoTheme.Palette.surfaceElevated,
                KinoTheme.Palette.surface
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

// MARK: - Pre-Blurred Off-Main-Thread Atmospheric Backdrop Artwork (Zero Scroll-Blur Jank)

/// Renders a deeply softened poster backdrop pre-blurred off-main-thread via `vImage` on a 160px thumbnail,
/// avoiding live SwiftUI `.blur()` and `.drawingGroup()` offscreen compositing passes during scrolling.
public struct KinoAmbientArtwork: View {
    public let urlString: String
    public var blurRadius: CGFloat = 20
    public var opacity: Double = 0.55

    #if canImport(UIKit)
    @State private var image: UIImage?
    #endif

    public init(urlString: String, blurRadius: CGFloat = 20, opacity: Double = 0.55) {
        self.urlString = urlString
        self.blurRadius = blurRadius
        self.opacity = opacity
        #if canImport(UIKit)
        _image = State(initialValue: KinoImageCache.shared.memoryCachedBlurredImage(for: urlString))
        #endif
    }

    public var body: some View {
        Color.clear
            .overlay {
                #if canImport(UIKit)
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .scaleEffect(1.12)
                        .opacity(opacity)
                        .transition(.opacity)
                }
                #endif
            }
            .clipped()
            .allowsHitTesting(false)
            .task(id: urlString) {
                #if canImport(UIKit)
                if let mem = KinoImageCache.shared.memoryCachedBlurredImage(for: urlString) {
                    image = mem
                    return
                }
                image = nil
                guard !urlString.isEmpty else { return }
                if let fetched = await KinoImageCache.shared.loadBlurredImage(from: urlString), !Task.isCancelled {
                    withAnimation(.easeOut(duration: 0.25)) {
                        image = fetched
                    }
                }
                #endif
            }
    }
}

/// Two reserved baselines keep the facts row aligned across mixed-length titles.
struct KinoPosterTitle: View {
    let title: String
    let ink: Color

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ink)
            .multilineTextAlignment(.leading)
            .lineSpacing(1.5)
            .lineLimit(2, reservesSpace: true)
            .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

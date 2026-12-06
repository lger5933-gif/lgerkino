import CryptoKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - High-Performance Native Image Cache (Memory + Disk + Custom Referer/UA)

/// Zero-dependency, 120Hz-scroll-friendly poster image cache supporting TVBox/Douban/Baidu anti-hotlink headers.
public final class KinoImageCache: @unchecked Sendable {
    public static let shared = KinoImageCache()

    #if canImport(UIKit)
    private let memoryCache = NSCache<NSString, UIImage>()
    #endif
    private let diskDirectory: URL
    private let session: URLSession
    #if canImport(UIKit)
    private var lifecycleObservers: [NSObjectProtocol] = []
    #endif

    private init() {
        #if canImport(UIKit)
        memoryCache.countLimit = 220
        memoryCache.totalCostLimit = 85 * 1024 * 1024 // ~85MB decoded bitmap budget
        #endif

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        diskDirectory = caches.appendingPathComponent("LgerkinoPosters", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)

        let config = URLSessionConfiguration.default
        config.httpMaximumConnectionsPerHost = 6
        config.timeoutIntervalForRequest = 12
        config.urlCache = URLCache(memoryCapacity: 24 * 1024 * 1024, diskCapacity: 120 * 1024 * 1024)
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

    private func cacheKey(for urlString: String) -> String {
        let digest = SHA256.hash(data: Data(urlString.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    #if canImport(UIKit)
    public func cachedImage(for urlString: String) -> UIImage? {
        let key = cacheKey(for: urlString) as NSString
        if let mem = memoryCache.object(forKey: key) {
            return mem
        }
        let fileURL = diskDirectory.appendingPathComponent(key as String)
        if let data = try? Data(contentsOf: fileURL), let img = UIImage(data: data) {
            memoryCache.setObject(img, forKey: key, cost: data.count)
            return img
        }
        return nil
    }

    public func loadImage(from urlString: String) async -> UIImage? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let existing = cachedImage(for: trimmed) {
            return existing
        }
        guard let url = Self.sanitizedURL(from: trimmed) else { return nil }

        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue(TVBoxClient.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        if let host = url.host?.lowercased() {
            if host.contains("doubanio.com") {
                request.setValue("https://movie.douban.com/", forHTTPHeaderField: "Referer")
            } else if host.contains("hdslb.com") || host.contains("bilibili.com") {
                request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
            } else if host.contains("baidu.com") {
                request.setValue("https://www.baidu.com/", forHTTPHeaderField: "Referer")
            } else {
                request.setValue("\(url.scheme ?? "https")://\(host)/", forHTTPHeaderField: "Referer")
            }
        }

        guard let (data, resp) = try? await session.data(for: request),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let img = UIImage(data: data) else {
            return nil
        }

        let key = cacheKey(for: trimmed)
        memoryCache.setObject(img, forKey: key as NSString, cost: data.count)
        let fileURL = diskDirectory.appendingPathComponent(key)
        try? data.write(to: fileURL, options: .atomic)
        return img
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
        try? FileManager.default.removeItem(at: diskDirectory)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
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

// MARK: - SwiftUI Cached Poster Image View

public struct KinoPosterImage: View {
    public let urlString: String
    public var cornerRadius: CGFloat = KinoTheme.Radius.small
    public var placeholderIcon: String = "film"

    #if canImport(UIKit)
    @State private var loadedImage: UIImage?
    #endif
    @State private var failed: Bool = false

    public init(
        urlString: String,
        cornerRadius: CGFloat = KinoTheme.Radius.small,
        placeholderIcon: String = "film"
    ) {
        self.urlString = urlString
        self.cornerRadius = cornerRadius
        self.placeholderIcon = placeholderIcon
    }

    @ViewBuilder
    private func posterContent(size: CGSize) -> some View {
        #if canImport(UIKit)
        if let img = loadedImage {
            Image(uiImage: img)
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .clipped()
                .transition(.opacity.animation(.easeOut(duration: 0.22)))
        } else {
            Image(systemName: failed ? "photo.slash" : placeholderIcon)
                .font(.system(size: 18, weight: .light))
                .foregroundStyle(KinoTheme.Palette.textTertiary)
                .frame(width: size.width, height: size.height)
        }
        #else
        Image(systemName: placeholderIcon)
            .font(.system(size: 18, weight: .light))
            .foregroundStyle(KinoTheme.Palette.textTertiary)
            .frame(width: size.width, height: size.height)
        #endif
    }

    public var body: some View {
        // The gradient is the *only* layout-driving view: it adopts whatever size the parent proposes.
        // The decoded bitmap is drawn in an overlay so its intrinsic pixel size (e.g. 1920x1080 covers)
        // can never push grid columns wider and make neighbouring cards overlap.
        LinearGradient(
            colors: [
                KinoTheme.Palette.surfaceElevated,
                KinoTheme.Palette.surface
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            GeometryReader { geo in
                posterContent(size: geo.size)
            }
        }
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.5)
        }
        .task(id: urlString) {
            #if canImport(UIKit)
            failed = false
            if let cached = KinoImageCache.shared.cachedImage(for: urlString) {
                loadedImage = cached
                return
            }
            loadedImage = nil
            if let fetched = await KinoImageCache.shared.loadImage(from: urlString) {
                loadedImage = fetched
            } else {
                failed = true
            }
            #endif
        }
    }
}

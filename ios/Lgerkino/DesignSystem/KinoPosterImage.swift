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

    public func clearCache() {
        #if canImport(UIKit)
        memoryCache.removeAllObjects()
        #endif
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

    public var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    KinoTheme.Palette.surfaceElevated,
                    KinoTheme.Palette.surface
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            #if canImport(UIKit)
            if let img = loadedImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity.animation(.easeOut(duration: 0.22)))
            } else {
                VStack(spacing: 5) {
                    Image(systemName: failed ? "photo.slash" : placeholderIcon)
                        .font(.system(size: 18, weight: .light))
                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                }
            }
            #else
            Image(systemName: placeholderIcon)
                .font(.system(size: 18, weight: .light))
                .foregroundStyle(KinoTheme.Palette.textTertiary)
            #endif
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

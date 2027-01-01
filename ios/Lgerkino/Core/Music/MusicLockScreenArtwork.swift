#if canImport(UIKit)
import MediaPlayer
import UIKit

/// Built off the main thread. The same preview, identity and local movie are used
/// whether a song starts cold or is promoted from the play queue.
struct MusicPoster: @unchecked Sendable {
    let image: UIImage
    let key: String
    let dark: Bool
    let previews: [MusicAnimatedArtworkAspect: UIImage]

    init(image: UIImage, dark: Bool, aspects: [MusicAnimatedArtworkAspect]) {
        self.image = image
        self.dark = dark
        key = MusicAnimatedArtworkGenerator.sourceKey(image)
        previews = Dictionary(uniqueKeysWithValues: aspects.map { aspect in
            (aspect, MusicAnimatedArtworkGenerator.renderPreviewImage(from: image, aspect: aspect, isDark: dark))
        })
    }

    func movie(_ aspect: MusicAnimatedArtworkAspect) async -> URL? {
        await MusicAnimatedArtworkGenerator.shared.videoURL(
            for: image, cacheKey: key, aspect: aspect, isDark: dark
        )
    }
}

@MainActor
final class MusicLockScreenArtwork {
    typealias Aspect = MusicAnimatedArtworkAspect
    private var task: Task<Void, Never>?
    private var ready: [String: Any] = [:]
    private var installedKey: String?

    @available(iOS 26.0, *)
    static var supported: [Aspect] {
        let keys = MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys
        return [Aspect.tall3x4, .square1x1].filter { keys.contains(property($0)) }
    }

    @available(iOS 26.0, *)
    private static func property(_ aspect: Aspect) -> String {
        aspect == .tall3x4 ? MPNowPlayingInfoProperty3x4AnimatedArtwork : MPNowPlayingInfoProperty1x1AnimatedArtwork
    }

    func reset() {
        task?.cancel()
        task = nil
        ready.removeAll()
        installedKey = nil
    }

    func apply(to info: inout [String: Any]) {
        for (key, value) in ready { info[key] = value }
    }

    /// Install both handlers in one metadata update. No movie or filesystem
    /// access is needed to expand the artwork and show the correct first frame.
    @available(iOS 26.0, *)
    func install(_ poster: MusicPoster, aspects: [Aspect]) {
        guard let first = aspects.first, poster.previews[first] != nil else { return }
        let id = MusicAnimatedArtworkGenerator.variantID(poster.key, aspect: first, isDark: poster.dark)
        guard installedKey != id || ready.count != aspects.count else { return }
        reset()
        installedKey = id
        for aspect in aspects {
            guard let preview = poster.previews[aspect] else { continue }
            let variant = MusicAnimatedArtworkGenerator.variantID(poster.key, aspect: aspect, isDark: poster.dark)
            ready[Self.property(aspect)] = MPMediaItemAnimatedArtwork(
                artworkID: variant,
                previewImageRequestHandler: { _ in preview },
                videoAssetFileURLRequestHandler: { [weak self] _ in
                    // Join the warm-up if it is still running. A purged file or a
                    // failed preflight is rebuilt by this same single-flight path.
                    guard await self?.installedKey == id else { return nil }
                    if let file = await poster.movie(aspect) { return file }
                    guard !Task.isCancelled, await self?.installedKey == id else { return nil }
                    return await poster.movie(aspect)
                }
            )
        }
        task = Task(priority: .userInitiated) {
            guard !Task.isCancelled else { return }
            await MusicAnimatedArtworkGenerator.shared.selectCurrent(poster.key, dark: poster.dark)
            for aspect in aspects {
                guard !Task.isCancelled else { return }
                _ = await poster.movie(aspect)
            }
        }
    }

    @available(iOS 26.0, *)
    func prepare(_ image: UIImage, dark: Bool, changed: @escaping @MainActor () -> Void) {
        guard task == nil else { return }
        let aspects = Self.supported
        guard !aspects.isEmpty else { return }
        task = Task { [weak self] in
            let poster = await Task.detached(priority: .userInitiated) {
                MusicPoster(image: image, dark: dark, aspects: aspects)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.install(poster, aspects: aspects)
            changed()
        }
    }

    deinit { task?.cancel() }
}
#endif

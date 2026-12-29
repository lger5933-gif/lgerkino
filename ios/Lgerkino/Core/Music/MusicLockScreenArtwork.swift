#if canImport(UIKit)
import MediaPlayer
import UIKit

/// Holds the exact preview and video for the current artwork. Playback clock, rate and
/// seek updates reuse the same MediaPlayer objects and never restart an encoder.
@MainActor
final class MusicLockScreenArtwork {
    private var task: Task<Void, Never>?
    private var ready: [String: Any] = [:]
    private var retryAfter = Date.distantPast

    func reset() {
        task?.cancel()
        task = nil
        ready.removeAll()
        retryAfter = .distantPast
    }

    func apply(to info: inout [String: Any]) {
        for (key, value) in ready { info[key] = value }
    }

    @available(iOS 26.0, *)
    func prepare(_ image: UIImage, dark: Bool, changed: @escaping @MainActor () -> Void) {
        guard task == nil, Date() >= retryAfter else { return }
        let supported = MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys
        let variants: [(String, MusicAnimatedArtworkAspect)] = [
            (MPNowPlayingInfoProperty3x4AnimatedArtwork, .tall3x4),
            (MPNowPlayingInfoProperty1x1AnimatedArtwork, .square1x1)
        ]
        let missing = variants.filter { supported.contains($0.0) && ready[$0.0] == nil }
        guard !missing.isEmpty else { return }
        task = Task(priority: .utility) { [weak self] in
            // Skip transient thumbnails and rapid skips. This also works for a new song
            // promoted while the device is already locked and audio is playing.
            do { try await Task.sleep(nanoseconds: 260_000_000) } catch { return }
            let key = await Task.detached(priority: .utility) {
                MusicAnimatedArtworkGenerator.sourceKey(image)
            }.value
            for (property, aspect) in missing {
                guard !Task.isCancelled, self != nil else { return }
                guard let url = await MusicAnimatedArtworkGenerator.shared.videoURL(
                    for: image, cacheKey: key, aspect: aspect, isDark: dark, prioritizeCurrent: true
                ) else { continue }
                guard !Task.isCancelled else { return }
                let preview = await Task.detached(priority: .utility) {
                    MusicAnimatedArtworkGenerator.renderPreviewImage(from: image, aspect: aspect, isDark: dark)
                }.value
                guard !Task.isCancelled, let self else { return }
                self.ready[property] = MPMediaItemAnimatedArtwork(
                    artworkID: url.deletingPathExtension().lastPathComponent,
                    previewImageRequestHandler: { _ in preview },
                    videoAssetFileURLRequestHandler: { _ in
                        if FileManager.default.fileExists(atPath: url.path) { return url }
                        return await MusicAnimatedArtworkGenerator.shared.videoURL(
                            for: image, cacheKey: key, aspect: aspect, isDark: dark
                        )
                    }
                )
                changed()
            }
            guard !Task.isCancelled else { return }
            self?.retryAfter = Date().addingTimeInterval(5)
            self?.task = nil
        }
    }

    deinit { task?.cancel() }
}
#endif

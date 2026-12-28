import SwiftUI
#if canImport(CoreMotion)
import CoreMotion
#endif
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Unified Paper & Obsidian Editorial Palette
// Daylight gallery canvas: #F5F1E8 (rice paper), card surface #FBF9F4.
// Obsidian darkroom canvas: #0F0E0D, elevated surface #1A1816.
// Soul accent: Cinnabar Terracotta #B84A32 (light) / #DC6B4E (dark).

struct MusicCanvasPalette: Equatable {
    let isDark: Bool

    static func resolve(_ mode: MusicAppearanceMode, appGlassTheme: KinoGlassTheme) -> MusicCanvasPalette {
        switch mode {
        case .followApp:
            return MusicCanvasPalette(isDark: appGlassTheme != .daylight)
        case .warmPaper:
            return MusicCanvasPalette(isDark: false)
        case .warmCharcoal:
            return MusicCanvasPalette(isDark: true)
        }
    }

    /// Primary Rice Paper (#F5F1E8) / Obsidian Darkroom (#0F0E0D) — never pure white or pure black
    var canvas: Color {
        isDark ? Color(hex: 0x0F0E0D) : Color(hex: 0xF5F1E8)
    }

    /// Subtle vertical top canvas stop
    var canvasTop: Color {
        isDark ? Color(hex: 0x131110) : Color(hex: 0xF7F3EB)
    }

    /// Subtle vertical bottom canvas stop
    var canvasBottom: Color {
        isDark ? Color(hex: 0x0F0E0D) : Color(hex: 0xF5F1E8)
    }

    /// Recessed tray fill
    var canvasRecessed: Color {
        isDark ? Color(hex: 0x161412) : Color(hex: 0xEBE5D9)
    }

    /// Elevated surface (#FBF9F4 light / #1A1816 dark)
    var surface: Color {
        isDark ? Color(hex: 0x1A1816) : Color(hex: 0xFBF9F4)
    }

    /// Tactile button / tile fill
    var tile: Color {
        isDark ? Color(hex: 0x24211E) : Color(hex: 0xEDE7DC)
    }

    /// Unified primary icon & charcoal ink (#1F1C19 light / #F4F0E8 dark)
    var iconPrimary: Color {
        isDark ? Color(hex: 0xF4F0E8) : Color(hex: 0x1F1C19)
    }

    /// Muted warm gray icon ink (#7D756D light / #A8A095 dark)
    var iconMuted: Color {
        isDark ? Color(hex: 0xA8A095) : Color(hex: 0x7D756D)
    }

    /// Deep Warm Charcoal Ink (#1F1C19) / Warm Ivory (#F4F0E8)
    var textPrimary: Color {
        isDark ? Color(hex: 0xF4F0E8, opacity: 0.95) : Color(hex: 0x1F1C19)
    }

    /// Muted Warm Gray (#7D756D) / Warm Stone (#A8A095)
    var textSecondary: Color {
        isDark ? Color(hex: 0xA8A095, opacity: 0.84) : Color(hex: 0x7D756D)
    }

    /// Driftwood tertiary text
    var textTertiary: Color {
        isDark ? Color(hex: 0x7A7268, opacity: 0.72) : Color(hex: 0x948A7E, opacity: 0.78)
    }

    /// Editorial Song Title Ink (#1A1715 / #F4F0E8)
    var titleInk: Color {
        isDark ? Color(hex: 0xF4F0E8, opacity: 0.96) : Color(hex: 0x1A1715)
    }

    /// Editorial Artist · Album Subtitle Ink
    var subtitleInk: Color {
        isDark ? Color(hex: 0xA8A095, opacity: 0.84) : Color(hex: 0x7D756D)
    }

    /// Active Lyric Focus Warm Black (#1A1715 light / #F4F0E8 dark)
    var lyricFocusInk: Color {
        isDark ? Color(hex: 0xF4F0E8) : Color(hex: 0x1A1715)
    }

    /// Active Lyric Dark Ink (#1A1715 / #F4F0E8)
    var lyricActiveInk: Color {
        isDark ? Color(hex: 0xF4F0E8, opacity: 0.96) : Color(hex: 0x1A1715)
    }

    /// Intro Preview Lyric Ink
    var lyricIntroInk: Color {
        isDark ? Color(hex: 0xE6DFD5, opacity: 0.78) : Color(hex: 0x4A433C)
    }

    /// Distance +1 Lyric Ink
    var lyricFade1Ink: Color {
        isDark ? Color(hex: 0xDAD5CE) : Color(hex: 0x484440)
    }

    /// Distance +2 Lyric Ink
    var lyricFade2Ink: Color {
        isDark ? Color(hex: 0xC6C1BB) : Color(hex: 0x57524E)
    }

    /// Distance +3 Lyric Ink
    var lyricFade3Ink: Color {
        isDark ? Color(hex: 0xB6B1AA) : Color(hex: 0x605B55)
    }

    /// Precision tonearm brushed titanium-gray shaft & pivot palette
    var tonearmInk: Color {
        isDark ? Color(hex: 0xB8B2AA) : Color(hex: 0x726E6A)
    }

    var tonearmHighlight: Color {
        isDark ? Color(hex: 0xE2DDD6) : Color(hex: 0xC6C1BA)
    }

    var tonearmPivotFill: Color {
        isDark ? Color(hex: 0x35322F) : Color(hex: 0xB9B5AE)
    }

    var tonearmPivotRing: Color {
        isDark ? Color(hex: 0xF5EFE6, opacity: 0.26) : Color(hex: 0x4A4642, opacity: 0.28)
    }

    /// Architectural precision hairline (0.5pt)
    var hairline: Color {
        isDark ? Color(hex: 0xF5EFE6, opacity: 0.12) : Color(hex: 0x1F1C19, opacity: 0.10)
    }

    var hairlineSubtle: Color {
        isDark ? Color(hex: 0xF5EFE6, opacity: 0.06) : Color(hex: 0x1F1C19, opacity: 0.06)
    }

    /// Primary ink for precision lines and transport icons
    var inkStroke: Color {
        isDark ? Color(hex: 0xF4F0E8, opacity: 0.92) : Color(hex: 0x1F1C19, opacity: 0.92)
    }

    /// Soul accent: Cinnabar Terracotta (#B84A32 light / #DC6B4E dark)
    var vermilion: Color {
        isDark ? Color(hex: 0xDC6B4E) : Color(hex: 0xB84A32)
    }

    /// Cinnabar seal red for liked heart & active accent
    var sealRed: Color {
        isDark ? Color(hex: 0xDC6B4E) : Color(hex: 0xB84A32)
    }

    /// Physical cardboard sleeve base tone
    var paperSleeve: Color {
        isDark ? Color(hex: 0x1A1816) : Color(hex: 0xFBF9F4)
    }

    var paperInnerBorder: Color {
        isDark ? Color(hex: 0xF5EFE6, opacity: 0.10) : Color.black.opacity(0.08)
    }

    var warmShadow: Color {
        isDark ? Color.black.opacity(0.50) : Color(hex: 0x1F1C19, opacity: 0.14)
    }

    var preferredColorScheme: ColorScheme {
        isDark ? .dark : .light
    }
}

// MARK: - GPU-Cached Deterministic Paper Grain Tile (Rendered Once, Displayed at 1.8%)

#if canImport(UIKit)
private final class NewsprintGrainTextureCache: @unchecked Sendable {
    static let shared = NewsprintGrainTextureCache()
    private let lock = NSLock()
    private var lightTile: UIImage?
    private var darkTile: UIImage?

    func grainTile(isDark: Bool) -> UIImage {
        lock.lock()
        if let existing = isDark ? darkTile : lightTile {
            lock.unlock()
            return existing
        }
        lock.unlock()

        let rendered = renderGrainTile(isDark: isDark)
        lock.lock()
        if isDark {
            darkTile = rendered
        } else {
            lightTile = rendered
        }
        lock.unlock()
        return rendered
    }

    /// High-contrast deterministic stochastic grain rendered once; SwiftUI composites it at 1.8% opacity.
    private func renderGrainTile(isDark: Bool) -> UIImage {
        let side: CGFloat = 192
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            var seed: UInt64 = isDark ? 0x9E3779B97F4A7C15 : 0x517CC1B727220A95
            func nextUnit() -> CGFloat {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat((seed >> 33) & 0xFFFF) / 65535.0
            }

            // Fine isotropic cotton-rag grain speckles
            for _ in 0..<2400 {
                let x = nextUnit() * side
                let y = nextUnit() * side
                let r = 0.6 + nextUnit() * 1.1
                let alpha = 0.45 + nextUnit() * 0.55
                let color = isDark
                    ? UIColor(red: 0.96, green: 0.93, blue: 0.88, alpha: alpha)
                    : UIColor(red: 0.22, green: 0.18, blue: 0.14, alpha: alpha)
                cg.setFillColor(color.cgColor)
                cg.fill(CGRect(x: x, y: y, width: r, height: r))
            }

            // Subtle archival horizontal pulp fibers
            cg.setLineWidth(0.75)
            for _ in 0..<90 {
                let x = nextUnit() * side
                let y = nextUnit() * side
                let len = 4.0 + nextUnit() * 14.0
                let dy = (nextUnit() - 0.5) * 1.6
                let alpha = 0.40 + nextUnit() * 0.45
                let color = isDark
                    ? UIColor(red: 0.92, green: 0.88, blue: 0.82, alpha: alpha)
                    : UIColor(red: 0.28, green: 0.22, blue: 0.16, alpha: alpha)
                cg.setStrokeColor(color.cgColor)
                cg.move(to: CGPoint(x: x, y: y))
                cg.addLine(to: CGPoint(x: x + len, y: y + dy))
                cg.strokePath()
            }
        }
    }
}
#endif

// MARK: - Paper & Obsidian Backdrop (1.8% Grain + 14% Desaturated Cover Ambient Wash)

struct PaperListeningCanvasBackground: View {
    let palette: MusicCanvasPalette
    var ambientColor: Color? = nil

    var body: some View {
        let resolvedWash = ambientColor
            ?? MusicAmbientWashTint.warmParchmentFallback.ambientWashColor(isDark: palette.isDark)

        ZStack {
            LinearGradient(
                colors: [palette.canvasTop, palette.canvasBottom],
                startPoint: .top,
                endPoint: .bottom
            )

            // 14% desaturated album cover ambient wash radiating softly from the top horizon
            RadialGradient(
                stops: [
                    .init(color: resolvedWash.opacity(0.14), location: 0.0),
                    .init(color: resolvedWash.opacity(0.08), location: 0.42),
                    .init(color: Color.clear, location: 1.0)
                ],
                center: UnitPoint(x: 0.5, y: 0.14),
                startRadius: 16,
                endRadius: 520
            )
            .animation(.easeInOut(duration: 0.65), value: ambientColor)

            // Gentle vertical wash veil unifying header edge
            LinearGradient(
                stops: [
                    .init(color: resolvedWash.opacity(palette.isDark ? 0.10 : 0.12), location: 0.0),
                    .init(color: Color.clear, location: 0.42),
                    .init(color: palette.isDark ? Color.black.opacity(0.16) : Color(hex: 0xC4B49A, opacity: 0.06), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .animation(.easeInOut(duration: 0.65), value: ambientColor)

            // 1.8% deterministic procedural paper grain tile
            #if canImport(UIKit)
            Image(uiImage: NewsprintGrainTextureCache.shared.grainTile(isDark: palette.isDark))
                .resizable(resizingMode: .tile)
                .opacity(palette.isDark ? 0.024 : 0.018)
                .allowsHitTesting(false)
            #endif
        }
        .ignoresSafeArea()
    }
}

/// Classic broadsheet double-hairline editorial rule (kept for sibling Music views).
struct BroadsheetDoubleRule: View {
    let palette: MusicCanvasPalette
    var heavyFirst: Bool = true

    var body: some View {
        VStack(spacing: 2.5) {
            Rectangle()
                .fill(palette.hairline.opacity(heavyFirst ? 1.55 : 0.85))
                .frame(height: heavyFirst ? 1.25 : 0.55)
            Rectangle()
                .fill(palette.hairline.opacity(heavyFirst ? 0.85 : 1.55))
                .frame(height: heavyFirst ? 0.55 : 1.25)
        }
        .allowsHitTesting(false)
    }
}

/// Interactive right-swipe back wrapper for custom full-screen Music spaces (Discover / Library / Lyrics).
struct MusicInteractiveSwipeBackModifier: ViewModifier {
    let isEnabled: Bool
    let edgeOnly: Bool
    let onDismiss: () -> Void

    @State private var dragX: CGFloat = 0
    @State private var isTracking: Bool = false

    func body(content: Content) -> some View {
        content
            .offset(x: max(0, dragX))
            .overlay(alignment: .leading) {
                if isEnabled && edgeOnly {
                    Color.clear
                        .frame(width: 34)
                        .contentShape(Rectangle())
                        .gesture(swipeBackGesture(requireLeftEdge: false))
                }
            }
            .simultaneousGesture(
                swipeBackGesture(requireLeftEdge: false),
                including: (isEnabled && !edgeOnly) ? .all : .none
            )
    }

    private func swipeBackGesture(requireLeftEdge: Bool) -> some Gesture {
        DragGesture(minimumDistance: 14, coordinateSpace: .global)
            .onChanged { value in
                if requireLeftEdge && value.startLocation.x > 52 { return }
                let dx = value.translation.width
                let dy = value.translation.height
                if !isTracking {
                    guard dx > 12 && abs(dx) > abs(dy) * 1.35 else { return }
                    isTracking = true
                }
                dragX = max(0, dx)
            }
            .onEnded { value in
                defer { isTracking = false }
                guard isTracking || dragX > 0 else { return }
                let dx = value.translation.width
                let predicted = value.predictedEndTranslation.width
                if dx > 76 || predicted > 180 {
                    KinoHaptics.shared.selection()
                    withAnimation(.easeOut(duration: 0.20)) {
                        dragX = 0
                    }
                    onDismiss()
                } else {
                    withAnimation(.interactiveSpring(response: 0.30, dampingFraction: 0.84)) {
                        dragX = 0
                    }
                }
            }
    }
}

extension View {
    func musicSwipeRightToReturn(
        isEnabled: Bool = true,
        edgeOnly: Bool = true,
        onDismiss: @escaping () -> Void
    ) -> some View {
        modifier(MusicInteractiveSwipeBackModifier(isEnabled: isEnabled, edgeOnly: edgeOnly, onDismiss: onDismiss))
    }
}

// MARK: - CoreMotion Gyroscope Anisotropic Sheen Driver (Ref-Counted, Simulator-Safe, 120Hz Friendly)

@MainActor
final class MusicGyroscopeSheenDriver: ObservableObject {
    static let shared = MusicGyroscopeSheenDriver()

    /// Dynamic conical light sheen angle in radians (default ~41° gallery skylight).
    @Published private(set) var sheenAngle: Double = 0.72

    private var activeConsumers: Int = 0
    private var filteredAngle: Double = 0.72
    private var isRunning: Bool = false
    private var isPausedForBackground: Bool = false
    private var lifecycleObservers: [NSObjectProtocol] = []

    #if canImport(CoreMotion)
    private let motionManager = CMMotionManager()
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.lgerkino.music.gyro"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInteractive
        return q
    }()
    #endif

    private init() {
        #if canImport(UIKit)
        let nc = NotificationCenter.default
        let pauseObs = nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isPausedForBackground = true
                self.stop()
            }
        }
        let resignObs = nc.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isPausedForBackground = true
                self.stop()
            }
        }
        let activeObs = nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isPausedForBackground = false
                if self.activeConsumers > 0 {
                    self.startIfNeeded()
                }
            }
        }
        lifecycleObservers = [pauseObs, resignObs, activeObs]
        #endif
    }

    func acquire() {
        activeConsumers += 1
        guard !isPausedForBackground else { return }
        startIfNeeded()
    }

    func release() {
        activeConsumers = max(0, activeConsumers - 1)
        if activeConsumers == 0 {
            stop()
        }
    }

    private func startIfNeeded() {
        #if canImport(CoreMotion)
        guard !isRunning, motionManager.isDeviceMotionAvailable else { return }
        isRunning = true
        motionManager.deviceMotionUpdateInterval = 1.0 / 30.0
        motionManager.startDeviceMotionUpdates(to: queue) { [weak self] motion, _ in
            guard let motion else { return }
            let gx = motion.gravity.x
            let gy = motion.gravity.y
            Task { @MainActor [weak self] in
                self?.ingestGravity(x: gx, y: gy)
            }
        }
        #endif
    }

    private func stop() {
        #if canImport(CoreMotion)
        guard isRunning else { return }
        isRunning = false
        motionManager.stopDeviceMotionUpdates()
        #endif
    }

    private func ingestGravity(x: Double, y: Double) {
        guard isRunning else { return }
        // Project gravity vector gently onto the record plane so tilting glides specular reflection smoothly
        let targetAngle = 0.72 + (x * 1.15) + ((y + 0.65) * 0.52)
        let alpha = 0.14
        filteredAngle = filteredAngle + (targetAngle - filteredAngle) * alpha
        // Throttle publishes to meaningful visual changes so SwiftUI stays locked at 120Hz
        if abs(filteredAngle - sheenAngle) > 0.009 {
            sheenAngle = filteredAngle
        }
    }
}

// MARK: - Cached Async Artwork View (Shared 960px Bucket + Zero Flash)

#if canImport(UIKit)
enum MusicArtworkImageLoader {
    static func memoryCached(for key: String, rawURL: String? = nil, maxPixelSize: Int) -> UIImage? {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let mem = KinoImageCache.shared.memoryCachedImage(for: trimmed, maxPixelSize: maxPixelSize) {
            return mem
        }
        // Cross-bucket hit: e.g. 960/1024px already decoded by Motion Mode or Lock Screen -> reuse instantly.
        let alternateBucket = maxPixelSize > 520 ? 480 : 960
        if let mem = KinoImageCache.shared.memoryCachedImage(for: trimmed, maxPixelSize: alternateBucket) {
            return mem
        }
        if let fallback = MusicArtworkURLNormalizer.jooxFallback500URL(for: trimmed),
           let mem = KinoImageCache.shared.memoryCachedImage(for: fallback, maxPixelSize: maxPixelSize)
            ?? KinoImageCache.shared.memoryCachedImage(for: fallback, maxPixelSize: alternateBucket) {
            return mem
        }
        if let raw = rawURL?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty, raw != trimmed,
           let mem = KinoImageCache.shared.memoryCachedImage(for: raw, maxPixelSize: maxPixelSize)
            ?? KinoImageCache.shared.memoryCachedImage(for: raw, maxPixelSize: alternateBucket) {
            return mem
        }
        return nil
    }

    static func load(for key: String, rawURL: String? = nil, maxPixelSize: Int) async -> UIImage? {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let mem = memoryCached(for: trimmed, rawURL: rawURL, maxPixelSize: maxPixelSize) {
            return mem
        }
        if let fetched = await KinoImageCache.shared.loadImage(from: trimmed, maxPixelSize: maxPixelSize) {
            return fetched
        }
        guard !Task.isCancelled else { return nil }
        if let fallback = MusicArtworkURLNormalizer.jooxFallback500URL(for: trimmed),
           let fetched = await KinoImageCache.shared.loadImage(from: fallback, maxPixelSize: maxPixelSize) {
            KinoImageCache.shared.storeDecodedImage(fetched, for: trimmed, maxPixelSize: maxPixelSize)
            return fetched
        }
        if let raw = rawURL?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty, raw != trimmed,
           let fetched = await KinoImageCache.shared.loadImage(from: raw, maxPixelSize: maxPixelSize) {
            KinoImageCache.shared.storeDecodedImage(fetched, for: trimmed, maxPixelSize: maxPixelSize)
            return fetched
        }
        guard !Task.isCancelled else { return nil }
        // Final clean URLSession fallback for mainland direct-connect CDNs
        var directCandidates: [String] = [trimmed]
        if let fallback = MusicArtworkURLNormalizer.jooxFallback500URL(for: trimmed) {
            directCandidates.append(fallback)
        }
        if let raw = rawURL?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty, !directCandidates.contains(raw) {
            directCandidates.append(raw)
        }
        for cand in directCandidates {
            if Task.isCancelled { return nil }
            guard let url = URL(string: cand) else { continue }
            var req = URLRequest(url: url, timeoutInterval: 10)
            req.setValue("image/webp,image/apng,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200..<300).contains(http.statusCode),
               let img = UIImage(data: data) {
                let decoded = img.preparingForDisplay() ?? img
                KinoImageCache.shared.storeDecodedImage(decoded, rawData: data, for: trimmed, maxPixelSize: maxPixelSize)
                return decoded
            }
        }
        return nil
    }
}
#endif

struct MusicArtworkImage: View {
    let urlString: String?
    var placeholderSymbol: String = "music.note"
    var maxPixelSize: Int = 960
    var isDarkCanvas: Bool = false

    #if canImport(UIKit)
    @State private var loadedImage: UIImage?
    @State private var loadedKey: String = ""
    @State private var retryCount: Int = 0
    #endif

    private var normalizedURL: String {
        MusicArtworkURLNormalizer.upgradeToHD(urlString) ?? ""
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: isDarkCanvas
                    ? [Color(hex: 0x26231F), Color(hex: 0x1A1815)]
                    : [Color(hex: 0xECE5D8), Color(hex: 0xE2D9C9)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            #if canImport(UIKit)
            if let img = displayedImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: placeholderSymbol)
                    .font(.system(size: 22, weight: .ultraLight))
                    .foregroundStyle(isDarkCanvas ? Color.white.opacity(0.28) : Color(hex: 0x675E54, opacity: 0.36))
            }
            #endif
        }
        .clipped()
        #if canImport(UIKit)
        .onChange(of: normalizedURL) { _ in
            retryCount = 0
        }
        .task(id: "\(normalizedURL)|\(retryCount)") {
            let key = normalizedURL
            guard !key.isEmpty else {
                loadedImage = nil
                loadedKey = ""
                return
            }
            if let mem = MusicArtworkImageLoader.memoryCached(for: key, rawURL: urlString, maxPixelSize: maxPixelSize) {
                loadedImage = mem
                loadedKey = key
                return
            }
            let fetched = await MusicArtworkImageLoader.load(for: key, rawURL: urlString, maxPixelSize: maxPixelSize)
            guard !Task.isCancelled else { return }
            if let fetched {
                loadedImage = fetched
                loadedKey = key
            } else if retryCount < 2 {
                // Automatic mainland direct-connect recovery after brief backoff
                try? await Task.sleep(nanoseconds: 1_100_000_000)
                if !Task.isCancelled {
                    retryCount += 1
                }
            }
        }
        #endif
    }

    #if canImport(UIKit)
    private var displayedImage: UIImage? {
        let key = normalizedURL
        guard !key.isEmpty else { return nil }
        if let mem = MusicArtworkImageLoader.memoryCached(for: key, rawURL: urlString, maxPixelSize: maxPixelSize) {
            return mem
        }
        return loadedKey == key ? loadedImage : nil
    }
    #endif
}

// MARK: - GPU-Cached High-Fidelity Vinyl Groove & Label Overlay (68 Dense Concentric Grooves)

#if canImport(UIKit)
private final class VinylPlatterTextureCache: @unchecked Sendable {
    static let shared = VinylPlatterTextureCache()
    private let lock = NSLock()
    private var cache: [Int: UIImage] = [:]

    func platterOverlayImage(pixelDiameter: Int) -> UIImage {
        let bucket = pixelDiameter <= 260 ? 240 : (pixelDiameter <= 520 ? 480 : 720)
        lock.lock()
        if let existing = cache[bucket] {
            lock.unlock()
            return existing
        }
        lock.unlock()

        let rendered = renderPlatterOverlay(diameter: CGFloat(bucket))
        lock.lock()
        cache[bucket] = rendered
        lock.unlock()
        return rendered
    }

    private func renderPlatterOverlay(diameter: CGFloat) -> UIImage {
        let size = CGSize(width: diameter, height: diameter)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            let center = CGPoint(x: diameter * 0.5, y: diameter * 0.5)
            let radius = diameter * 0.5 - 1.0
            let colorSpace = CGColorSpaceCreateDeviceRGB()

            cg.saveGState()
            cg.addArc(center: center, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            cg.clip()

            // 1. Subtle translucent depth vignette across playing surface
            let depthColors = [
                UIColor(white: 0.0, alpha: 0.08).cgColor,
                UIColor(white: 1.0, alpha: 0.03).cgColor,
                UIColor(white: 0.0, alpha: 0.18).cgColor
            ] as CFArray
            let depthLocs: [CGFloat] = [0.30, 0.68, 1.0]
            if let radial = CGGradient(colorsSpace: colorSpace, colors: depthColors, locations: depthLocs) {
                cg.drawRadialGradient(
                    radial,
                    startCenter: center,
                    startRadius: radius * 0.28,
                    endCenter: center,
                    endRadius: radius,
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
            }

            // 2. Dense concentric micro-grooves (68 rings + quiet lead-out / track separation bands)
            let grooveCount = 68
            let minRatio: CGFloat = 0.355
            let maxRatio: CGFloat = 0.976
            for idx in 0..<grooveCount {
                let t = CGFloat(idx) / CGFloat(max(1, grooveCount - 1))
                let rRatio = minRatio + (maxRatio - minRatio) * t
                let isTrackBand = (idx == 14 || idx == 31 || idx == 48 || idx == 61)
                let grooveAlpha: CGFloat = isTrackBand ? 0.30 : (idx.isMultiple(of: 3) ? 0.18 : 0.11)

                cg.setStrokeColor(UIColor(white: 0.0, alpha: grooveAlpha).cgColor)
                cg.setLineWidth(isTrackBand ? max(1.0, diameter * 0.0026) : max(0.45, diameter * 0.00105))
                cg.addArc(center: center, radius: radius * rRatio, startAngle: 0, endAngle: .pi * 2, clockwise: false)
                cg.strokePath()

                if idx.isMultiple(of: 2) || isTrackBand {
                    cg.setStrokeColor(UIColor(red: 1.0, green: 0.99, blue: 0.96, alpha: isTrackBand ? 0.13 : 0.065).cgColor)
                    cg.setLineWidth(max(0.35, diameter * 0.0009))
                    cg.addArc(center: center, radius: radius * rRatio + max(0.5, diameter * 0.0012), startAngle: 0, endAngle: .pi * 2, clockwise: false)
                    cg.strokePath()
                }
            }

            // 3. Lead-in outer bevel rim
            cg.setStrokeColor(UIColor(red: 1.0, green: 0.99, blue: 0.96, alpha: 0.24).cgColor)
            cg.setLineWidth(max(1.0, diameter * 0.003))
            cg.addArc(center: center, radius: radius - 0.6, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            cg.strokePath()

            // 4. Center archival rice-paper label (#F2ECE0) with SIDE A / 33 RPM typography
            let labelR = radius * 0.325
            cg.setFillColor(UIColor(red: 0.949, green: 0.925, blue: 0.878, alpha: 1.0).cgColor)
            cg.addArc(center: center, radius: labelR, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            cg.fillPath()

            cg.setStrokeColor(UIColor(red: 0.122, green: 0.110, blue: 0.098, alpha: 0.20).cgColor)
            cg.setLineWidth(max(0.8, diameter * 0.0022))
            cg.addArc(center: center, radius: labelR * 0.86, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            cg.strokePath()

            // Cinnabar Terracotta (#B84A32) precision indexing dot on label
            cg.setFillColor(UIColor(red: 0.722, green: 0.290, blue: 0.196, alpha: 0.92).cgColor)
            let dotR = max(1.6, diameter * 0.0085)
            cg.addArc(
                center: CGPoint(x: center.x + labelR * 0.58, y: center.y),
                radius: dotR,
                startAngle: 0,
                endAngle: .pi * 2,
                clockwise: false
            )
            cg.fillPath()

            let labelFontSize = max(5.5, diameter * 0.0235)
            let sideAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: labelFontSize, weight: .semibold),
                .foregroundColor: UIColor(red: 0.122, green: 0.110, blue: 0.098, alpha: 0.84),
                .kern: labelFontSize * 0.16
            ]
            let rpmAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: labelFontSize * 0.86, weight: .medium),
                .foregroundColor: UIColor(red: 0.490, green: 0.455, blue: 0.427, alpha: 0.80),
                .kern: labelFontSize * 0.12
            ]
            drawCenteredLabelText("SIDE A", attrs: sideAttrs, at: CGPoint(x: center.x, y: center.y - labelR * 0.44))
            drawCenteredLabelText("33 RPM", attrs: rpmAttrs, at: CGPoint(x: center.x, y: center.y + labelR * 0.46))

            // Center spindle hole
            let holeR = radius * 0.056
            cg.setFillColor(UIColor(red: 0.09, green: 0.08, blue: 0.075, alpha: 1.0).cgColor)
            cg.addArc(center: center, radius: holeR, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            cg.fillPath()

            cg.restoreGState()
        }
    }

    private func drawCenteredLabelText(_ text: String, attrs: [NSAttributedString.Key: Any], at point: CGPoint) {
        let ns = text as NSString
        let size = ns.size(withAttributes: attrs)
        let rect = CGRect(
            x: point.x - size.width * 0.5,
            y: point.y - size.height * 0.5,
            width: size.width,
            height: size.height
        )
        ns.draw(in: rect, withAttributes: attrs)
    }
}

/// CoreAnimation Render-Server GPU spinning vinyl overlay (zero SwiftUI main-thread diffing, zero angle jump on pause/resume).
private struct HardwareSpinningVinylView: UIViewRepresentable {
    let diameter: CGFloat
    let isSpinning: Bool

    func makeUIView(context: Context) -> SpinningVinylHostView {
        let view = SpinningVinylHostView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.configure(diameter: diameter, spinning: isSpinning)
        return view
    }

    func updateUIView(_ uiView: SpinningVinylHostView, context: Context) {
        uiView.configure(diameter: diameter, spinning: isSpinning)
    }

    final class SpinningVinylHostView: UIView {
        private let imageView = UIImageView()
        private var currentBucket: Int = 0
        private var hasAnimation = false
        private var isCurrentlySpinning = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            imageView.contentMode = .scaleAspectFit
            addSubview(imageView)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            imageView.frame = bounds
        }

        func configure(diameter: CGFloat, spinning: Bool) {
            let scale = UIScreen.main.scale
            let px = Int((diameter * scale).rounded())
            let bucket = px <= 260 ? 240 : (px <= 520 ? 480 : 720)
            if bucket != currentBucket {
                currentBucket = bucket
                imageView.image = VinylPlatterTextureCache.shared.platterOverlayImage(pixelDiameter: px)
            }

            if !hasAnimation {
                let anim = CABasicAnimation(keyPath: "transform.rotation.z")
                anim.fromValue = 0.0
                anim.toValue = Double.pi * 2.0
                anim.duration = 14.0
                anim.repeatCount = .infinity
                anim.isRemovedOnCompletion = false
                imageView.layer.add(anim, forKey: "vinylSpin")
                hasAnimation = true
                let pausedTime = imageView.layer.convertTime(CACurrentMediaTime(), from: nil)
                imageView.layer.speed = 0.0
                imageView.layer.timeOffset = pausedTime
                isCurrentlySpinning = false
            }

            guard spinning != isCurrentlySpinning else { return }
            isCurrentlySpinning = spinning
            if spinning {
                let pausedTime = imageView.layer.timeOffset
                imageView.layer.speed = 1.0
                imageView.layer.timeOffset = 0.0
                imageView.layer.beginTime = 0.0
                let timeSincePause = imageView.layer.convertTime(CACurrentMediaTime(), from: nil) - pausedTime
                imageView.layer.beginTime = timeSincePause
            } else {
                let pausedTime = imageView.layer.convertTime(CACurrentMediaTime(), from: nil)
                imageView.layer.speed = 0.0
                imageView.layer.timeOffset = pausedTime
            }
        }
    }
}
#endif

/// Dynamic anisotropic conical specular sheen anchored to device gyroscope tilt.
private struct AnisotropicVinylSheenOverlay: View {
    @ObservedObject private var gyro = MusicGyroscopeSheenDriver.shared
    let diameter: CGFloat
    let isDark: Bool
    @State private var holdsGyroToken: Bool = false

    var body: some View {
        let peak = isDark ? 0.24 : 0.28
        let secondary = isDark ? 0.14 : 0.17
        let ringInner = diameter * 0.325
        let ringOuter = diameter * 0.99

        AngularGradient(
            gradient: Gradient(stops: [
                .init(color: .clear, location: 0.00),
                .init(color: Color(red: 1.0, green: 0.98, blue: 0.95).opacity(peak), location: 0.10),
                .init(color: Color(red: 1.0, green: 0.98, blue: 0.95).opacity(0.05), location: 0.22),
                .init(color: .clear, location: 0.36),
                .init(color: .clear, location: 0.50),
                .init(color: Color(red: 1.0, green: 0.98, blue: 0.95).opacity(secondary), location: 0.61),
                .init(color: Color(red: 1.0, green: 0.98, blue: 0.95).opacity(0.04), location: 0.72),
                .init(color: .clear, location: 0.86),
                .init(color: .clear, location: 1.00)
            ]),
            center: .center,
            angle: .radians(gyro.sheenAngle)
        )
        .blendMode(.screen)
        .mask(
            ZStack {
                Circle().frame(width: ringOuter, height: ringOuter)
                Circle()
                    .frame(width: ringInner, height: ringInner)
                    .blendMode(.destinationOut)
            }
            .compositingGroup()
        )
        .allowsHitTesting(false)
        .onAppear {
            guard !holdsGyroToken else { return }
            holdsGyroToken = true
            gyro.acquire()
        }
        .onDisappear {
            guard holdsGyroToken else { return }
            holdsGyroToken = false
            gyro.release()
        }
    }
}

// MARK: - Museum-Grade Physical Album Jacket + Translucent Vinyl + Precision Titanium Tonearm

struct PhysicalVinylSleeveView: View {
    let artworkURL: String?
    let sleeveSize: CGFloat
    let isPlaying: Bool
    let palette: MusicCanvasPalette
    var discPeekingRatio: CGFloat = 0.31
    var showHandDrawnHeartOverlay: Bool = false
    var showTangentialStylus: Bool = false
    var allowDiscSpin: Bool = true
    var onTintExtracted: ((MusicExtractedPalette) -> Void)? = nil

    @State private var vinylTint: SmokyVinylTint = .warmCharcoalFallback
    @State private var ambientWashTint: MusicAmbientWashTint = .warmParchmentFallback
    @State private var didAppear: Bool = false

    private var normalizedArtworkURL: String {
        MusicArtworkURLNormalizer.upgradeToHD(artworkURL) ?? ""
    }

    /// Smooth 0.55s damped drop curve for turntable mechanical feel.
    private static let tonearmDropAnimation = Animation.spring(response: 0.55, dampingFraction: 0.72)
    private static let discSlideAnimation = Animation.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.62)

    var body: some View {
        let isHeroScale = sleeveSize >= 160
        let outerRadius: CGFloat = isHeroScale ? 4.5 : 3.0

        // Translucent smoky colored vinyl diameter ~90% of sleeve
        let discDiameter = sleeveSize * 0.90
        let playingDiscLeadX = sleeveSize + sleeveSize * discPeekingRatio - discDiameter
        let pauseRetractShift: CGFloat = isPlaying ? 0 : -min(28, sleeveSize * 0.145)
        let discOffsetX = playingDiscLeadX + pauseRetractShift

        let totalWidth = showTangentialStylus
            ? (sleeveSize * 1.40)
            : (sleeveSize + sleeveSize * discPeekingRatio * 0.72)

        ZStack(alignment: .leading) {
            // 1. High-fidelity translucent vinyl disc (68 concentric grooves + gyroscopic anisotropic conical sheen)
            ZStack {
                Circle()
                    .fill(vinylTint.midColor)
                    .overlay(
                        RadialGradient(
                            stops: [
                                .init(color: Color.white.opacity(0.08), location: 0.0),
                                .init(color: Color.clear, location: 0.54),
                                .init(color: Color.black.opacity(0.32), location: 1.0)
                            ],
                            center: .center,
                            startRadius: discDiameter * 0.14,
                            endRadius: discDiameter * 0.50
                        )
                    )
                    .opacity(palette.isDark ? 0.95 : 0.90)

                #if canImport(UIKit)
                if allowDiscSpin {
                    HardwareSpinningVinylView(diameter: discDiameter, isSpinning: isPlaying)
                } else {
                    Image(uiImage: VinylPlatterTextureCache.shared.platterOverlayImage(pixelDiameter: Int(discDiameter * 2)))
                        .resizable()
                        .scaledToFit()
                }
                #endif

                // Dynamic gyroscope-driven anisotropic conical sheen (only on hero turntable disc to stay whisper-light)
                if allowDiscSpin && isHeroScale {
                    AnisotropicVinylSheenOverlay(diameter: discDiameter, isDark: palette.isDark)
                }
            }
            .frame(width: discDiameter, height: discDiameter)
            .clipShape(Circle())
            .shadow(
                color: palette.isDark ? Color.black.opacity(0.42) : Color(hex: 0x1F1C19, opacity: 0.16),
                radius: isHeroScale ? 12 : 6,
                x: 4,
                y: 6
            )
            .offset(x: discOffsetX)
            .animation(Self.discSlideAnimation, value: isPlaying)
            .animation(.easeInOut(duration: 0.55), value: vinylTint)

            // 2. Precision brushed titanium-gray tonearm + cinnabar micro-cartridge
            if showTangentialStylus {
                CurvedTonearmView(
                    isEngaged: isPlaying,
                    sleeveSize: sleeveSize,
                    palette: palette
                )
                .frame(width: totalWidth, height: sleeveSize)
                .animation(Self.tonearmDropAnimation, value: isPlaying)
            }

            // 3. Strict 1:1 edge-to-edge physical album jacket (no cheap white plastic border!)
            //    Crisp 0.5pt inner stroke rgba(0,0,0,0.08) + 10pt left spine crease + dual Contact/Ambient shadow
            ZStack {
                if showHandDrawnHeartOverlay {
                    RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                        .fill(palette.paperSleeve)
                    HandDrawnHeartPath()
                        .stroke(
                            palette.sealRed,
                            style: StrokeStyle(lineWidth: max(2.6, sleeveSize * 0.03), lineCap: .round, lineJoin: .round)
                        )
                        .frame(width: sleeveSize * 0.42, height: sleeveSize * 0.38)
                        .rotationEffect(.degrees(-4))
                } else {
                    MusicArtworkImage(
                        urlString: artworkURL,
                        maxPixelSize: isHeroScale ? 960 : 480,
                        isDarkCanvas: palette.isDark
                    )
                    .frame(width: sleeveSize, height: sleeveSize)
                }

                // 10pt left spine crease light & shadow simulation
                HStack(spacing: 0) {
                    LinearGradient(
                        stops: [
                            .init(color: Color.black.opacity(palette.isDark ? 0.36 : 0.14), location: 0.00),
                            .init(color: Color.black.opacity(palette.isDark ? 0.14 : 0.05), location: 0.28),
                            .init(color: Color.white.opacity(palette.isDark ? 0.10 : 0.22), location: 0.52),
                            .init(color: Color.black.opacity(palette.isDark ? 0.08 : 0.04), location: 0.72),
                            .init(color: Color.clear, location: 1.00)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: isHeroScale ? 10 : 5)
                    Spacer(minLength: 0)
                }
                .allowsHitTesting(false)

                // Crisp 0.5pt inner edge stroke rgba(0,0,0,0.08)
                RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                    .strokeBorder(palette.paperInnerBorder, lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
            .frame(width: sleeveSize, height: sleeveSize)
            .clipShape(RoundedRectangle(cornerRadius: outerRadius, style: .continuous))
            // Dual physical shadow: (1) tight Contact Shadow + (2) soft Cover-Tinted Ambient Shadow
            .shadow(
                color: Color.black.opacity(palette.isDark ? 0.42 : 0.14),
                radius: isHeroScale ? 4 : 2,
                x: 0,
                y: isHeroScale ? 2.5 : 1.5
            )
            .shadow(
                color: ambientWashTint.jacketAmbientShadowColor(isDark: palette.isDark),
                radius: isHeroScale ? 24 : 11,
                x: 0,
                y: isHeroScale ? 14 : 6
            )
        }
        .frame(width: totalWidth, height: sleeveSize, alignment: .leading)
        .onAppear {
            if let cached = MusicVinylTintExtractor.shared.cachedPalette(for: normalizedArtworkURL) {
                vinylTint = cached.vinyl
                ambientWashTint = cached.ambientWash
                onTintExtracted?(cached)
            }
            didAppear = true
        }
        .onChange(of: isPlaying) { nowPlaying in
            if didAppear && nowPlaying && showTangentialStylus && isHeroScale {
                KinoHaptics.shared.soft()
            }
        }
        .task(id: normalizedArtworkURL) {
            let key = normalizedArtworkURL
            guard !key.isEmpty else {
                withAnimation(.easeInOut(duration: 0.55)) {
                    vinylTint = .warmCharcoalFallback
                    ambientWashTint = .warmParchmentFallback
                }
                onTintExtracted?(.fallback)
                return
            }
            if let cached = MusicVinylTintExtractor.shared.cachedPalette(for: key) {
                withAnimation(.easeInOut(duration: 0.55)) {
                    vinylTint = cached.vinyl
                    ambientWashTint = cached.ambientWash
                }
                onTintExtracted?(cached)
                return
            }
            #if canImport(UIKit)
            let pixelSize = isHeroScale ? 960 : 480
            let image = await MusicArtworkImageLoader.load(for: key, maxPixelSize: pixelSize)
            guard !Task.isCancelled else { return }
            if let image {
                let extracted = await MusicVinylTintExtractor.shared.extractPalette(for: key, image: image)
                if !Task.isCancelled {
                    withAnimation(.easeInOut(duration: 0.55)) {
                        vinylTint = extracted.vinyl
                        ambientWashTint = extracted.ambientWash
                    }
                    onTintExtracted?(extracted)
                }
            } else {
                withAnimation(.easeInOut(duration: 0.55)) {
                    vinylTint = .warmCharcoalFallback
                    ambientWashTint = .warmParchmentFallback
                }
                onTintExtracted?(.fallback)
            }
            #endif
        }
    }
}

/// Precision mechanical tonearm: brushed titanium-gray circular pivot base + counterweight +
/// slightly angled metallic arm + cinnabar terracotta (#B84A32 / #DC6B4E) micro-cartridge.
private struct CurvedTonearmView: View {
    let isEngaged: Bool
    let sleeveSize: CGFloat
    let palette: MusicCanvasPalette

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            let pivot = CGPoint(x: sleeveSize * 1.32, y: sleeveSize * 0.165)
            let pivotAnchor = UnitPoint(x: pivot.x / max(1, w), y: pivot.y / max(1, h))

            let counterweightCenter = CGPoint(x: pivot.x + sleeveSize * 0.022, y: pivot.y - sleeveSize * 0.088)
            let elbow = CGPoint(x: pivot.x - sleeveSize * 0.024, y: sleeveSize * 0.51)
            let tip = CGPoint(x: pivot.x - sleeveSize * 0.105, y: sleeveSize * 0.675)

            let pivotOuterDiameter = max(20, min(28, sleeveSize * 0.102))
            let pivotPinDiameter = max(5.5, min(7.5, sleeveSize * 0.028))
            let stylusWidth = max(5.5, min(7.0, sleeveSize * 0.026))
            let stylusHeight = max(11.0, min(14.5, sleeveSize * 0.054))
            let counterW = max(9.0, min(12.5, sleeveSize * 0.046))
            let counterH = max(12.0, min(16.0, sleeveSize * 0.060))

            ZStack {
                // Rotating tonearm assembly: counterweight + angled shaft + cinnabar micro-cartridge
                ZStack {
                    // Counterweight cylinder behind pivot
                    RoundedRectangle(cornerRadius: 2.2, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [palette.tonearmHighlight, palette.tonearmInk, palette.tonearmPivotFill],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: counterW, height: counterH)
                        .overlay(
                            RoundedRectangle(cornerRadius: 2.2, style: .continuous)
                                .stroke(palette.tonearmPivotRing, lineWidth: 0.6)
                        )
                        .rotationEffect(.degrees(12))
                        .position(counterweightCenter)

                    // Tonearm cast shadow (soft parallax beneath arm)
                    Path { p in
                        p.move(to: counterweightCenter)
                        p.addLine(to: pivot)
                        p.addLine(to: elbow)
                        p.addLine(to: tip)
                    }
                    .stroke(
                        Color.black.opacity(palette.isDark ? 0.42 : 0.16),
                        style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round)
                    )
                    .offset(x: 2.5, y: 4.0)

                    // Slightly angled precision metallic arm shaft
                    Path { p in
                        p.move(to: counterweightCenter)
                        p.addLine(to: pivot)
                        p.addLine(to: elbow)
                        p.addLine(to: tip)
                    }
                    .stroke(
                        LinearGradient(
                            colors: [palette.tonearmHighlight, palette.tonearmInk],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
                    )

                    // Specular micro-ridge along shaft
                    Path { p in
                        p.move(to: pivot)
                        p.addLine(to: elbow)
                        p.addLine(to: tip)
                    }
                    .stroke(
                        Color.white.opacity(palette.isDark ? 0.28 : 0.45),
                        style: StrokeStyle(lineWidth: 0.65, lineCap: .round, lineJoin: .round)
                    )

                    // Cinnabar Terracotta (#B84A32 / #DC6B4E) micro-cartridge headshell
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(palette.vermilion)
                            .frame(width: stylusWidth, height: stylusHeight)
                            .overlay(
                                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                    .stroke(Color.black.opacity(0.18), lineWidth: 0.4)
                            )
                        // Tiny metallic diamond stylus tip
                        Circle()
                            .fill(Color.white.opacity(0.85))
                            .frame(width: 1.6, height: 1.6)
                            .offset(y: -1.4)
                    }
                    .rotationEffect(.degrees(26))
                    .position(tip)
                }
                .rotationEffect(.degrees(isEngaged ? 0 : -20), anchor: pivotAnchor)

                // Stationary brushed titanium-gray circular pivot base housing
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    palette.tonearmHighlight,
                                    palette.tonearmPivotFill,
                                    palette.tonearmInk.opacity(0.88)
                                ],
                                center: UnitPoint(x: 0.36, y: 0.30),
                                startRadius: 1,
                                endRadius: pivotOuterDiameter * 0.65
                            )
                        )
                        .frame(width: pivotOuterDiameter, height: pivotOuterDiameter)
                        .overlay(
                            Circle()
                                .stroke(palette.tonearmPivotRing, lineWidth: 0.75)
                        )
                        .shadow(
                            color: Color.black.opacity(palette.isDark ? 0.45 : 0.16),
                            radius: 4,
                            x: 0,
                            y: 2
                        )

                    Circle()
                        .stroke(Color.white.opacity(palette.isDark ? 0.18 : 0.35), lineWidth: 0.6)
                        .frame(width: pivotOuterDiameter * 0.70, height: pivotOuterDiameter * 0.70)

                    Circle()
                        .fill(palette.iconPrimary.opacity(palette.isDark ? 0.62 : 0.75))
                        .frame(width: pivotPinDiameter, height: pivotPinDiameter)
                }
                .position(pivot)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Hand-Drawn Hanko Seal Heart & Top FM Tuner

struct HandDrawnHeartPath: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var p = Path()
        p.move(to: CGPoint(x: w * 0.50, y: h * 0.90))
        p.addCurve(
            to: CGPoint(x: w * 0.08, y: h * 0.36),
            control1: CGPoint(x: w * 0.28, y: h * 0.74),
            control2: CGPoint(x: w * 0.06, y: h * 0.55)
        )
        p.addCurve(
            to: CGPoint(x: w * 0.50, y: h * 0.25),
            control1: CGPoint(x: w * 0.09, y: h * 0.12),
            control2: CGPoint(x: w * 0.36, y: h * 0.06)
        )
        p.addCurve(
            to: CGPoint(x: w * 0.92, y: h * 0.35),
            control1: CGPoint(x: w * 0.65, y: h * 0.05),
            control2: CGPoint(x: w * 0.93, y: h * 0.13)
        )
        p.addCurve(
            to: CGPoint(x: w * 0.49, y: h * 0.91),
            control1: CGPoint(x: w * 0.91, y: h * 0.56),
            control2: CGPoint(x: w * 0.70, y: h * 0.75)
        )
        return p
    }
}

struct HandDrawnHeartButton: View {
    let isLiked: Bool
    let palette: MusicCanvasPalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if isLiked {
                    HandDrawnHeartPath()
                        .fill(palette.sealRed.opacity(0.20))
                }
                HandDrawnHeartPath()
                    .stroke(
                        isLiked ? palette.sealRed : palette.iconPrimary.opacity(0.55),
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                    )
            }
            .frame(width: 22, height: 20)
            .padding(8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .scaleEffect(isLiked ? 1.08 : 1.0)
        .animation(.spring(response: 0.30, dampingFraction: 0.58), value: isLiked)
        .accessibilityLabel(isLiked ? "取消喜欢" : "喜欢")
    }
}

/// Delicate hand-drawn radio-wave icon with single cinnabar status indicator dot.
struct HandDrawnRadioButton: View {
    let isActiveFM: Bool
    let palette: MusicCanvasPalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Canvas { ctx, size in
                    let cx = size.width * 0.5
                    let cy = size.height * 0.54
                    let strokeColor = isActiveFM ? palette.iconPrimary : palette.iconMuted

                    var dot = Path()
                    dot.addEllipse(in: CGRect(x: cx - 2.2, y: cy - 2.2, width: 4.4, height: 4.4))
                    ctx.stroke(dot, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.35, lineCap: .round))

                    var leftInner = Path()
                    leftInner.move(to: CGPoint(x: cx - 5.4, y: cy - 4.6))
                    leftInner.addQuadCurve(to: CGPoint(x: cx - 5.1, y: cy + 4.8), control: CGPoint(x: cx - 8.5, y: cy + 0.2))
                    ctx.stroke(leftInner, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.25, lineCap: .round))

                    var leftOuter = Path()
                    leftOuter.move(to: CGPoint(x: cx - 9.2, y: cy - 7.6))
                    leftOuter.addQuadCurve(to: CGPoint(x: cx - 8.8, y: cy + 7.8), control: CGPoint(x: cx - 13.5, y: cy + 0.1))
                    ctx.stroke(leftOuter, with: .color(strokeColor.opacity(0.82)), style: StrokeStyle(lineWidth: 1.15, lineCap: .round))

                    var rightInner = Path()
                    rightInner.move(to: CGPoint(x: cx + 5.3, y: cy - 4.8))
                    rightInner.addQuadCurve(to: CGPoint(x: cx + 5.5, y: cy + 4.6), control: CGPoint(x: cx + 8.7, y: cy - 0.1))
                    ctx.stroke(rightInner, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.25, lineCap: .round))

                    var rightOuter = Path()
                    rightOuter.move(to: CGPoint(x: cx + 9.0, y: cy - 7.8))
                    rightOuter.addQuadCurve(to: CGPoint(x: cx + 9.4, y: cy + 7.6), control: CGPoint(x: cx + 13.7, y: cy + 0.2))
                    ctx.stroke(rightOuter, with: .color(strokeColor.opacity(0.82)), style: StrokeStyle(lineWidth: 1.15, lineCap: .round))
                }
                .frame(width: 34, height: 24)

                if isActiveFM {
                    Circle()
                        .fill(palette.vermilion)
                        .frame(width: 5.5, height: 5.5)
                        .offset(x: 2, y: 0)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.34, dampingFraction: 0.72), value: isActiveFM)
        .accessibilityLabel(isActiveFM ? "私人 FM 已开启，轻点切回标准播放" : "切换到私人 FM")
    }
}

// MARK: - Sculptural Central Play/Pause Disc (Recessed Inner Highlight + 0.94x Press Travel)

struct BraunTactilePlayButton: View {
    let isPlaying: Bool
    let isBuffering: Bool
    let palette: MusicCanvasPalette
    var size: CGFloat = 64
    let action: () -> Void

    var body: some View {
        Button {
            KinoHaptics.shared.soft()
            action()
        } label: {
            ZStack {
                // Sculptural ceramic-paper disc with gentle vertical bevel
                Circle()
                    .fill(
                        LinearGradient(
                            colors: palette.isDark
                                ? [Color(hex: 0x262320), Color(hex: 0x161412)]
                                : [Color(hex: 0xFDFBF6), Color(hex: 0xEFEAE0)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .shadow(
                        color: Color.black.opacity(palette.isDark ? 0.45 : 0.12),
                        radius: 8,
                        x: 0,
                        y: 4
                    )

                // Outer crisp architectural rim
                Circle()
                    .strokeBorder(
                        isPlaying ? palette.iconPrimary.opacity(0.65) : palette.hairline,
                        lineWidth: 0.85
                    )

                // Subtle recessed inner highlight ring
                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(palette.isDark ? 0.14 : 0.85),
                                Color.black.opacity(palette.isDark ? 0.32 : 0.08)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.0
                    )
                    .padding(3.5)

                if isPlaying {
                    Circle()
                        .strokeBorder(palette.vermilion.opacity(0.24), lineWidth: 0.75)
                        .padding(6.5)
                }

                if isBuffering {
                    ProgressView()
                        .tint(palette.iconPrimary)
                        .scaleEffect(0.82)
                } else if isPlaying {
                    HStack(spacing: 5.5) {
                        RoundedRectangle(cornerRadius: 1.4, style: .continuous)
                            .fill(palette.iconPrimary)
                            .frame(width: 3.2, height: 16.5)
                        RoundedRectangle(cornerRadius: 1.4, style: .continuous)
                            .fill(palette.iconPrimary)
                            .frame(width: 3.2, height: 16.5)
                    }
                    .transition(.scale(scale: 0.82).combined(with: .opacity))
                } else {
                    Path { p in
                        let w: CGFloat = 14.5
                        let h: CGFloat = 17.5
                        p.move(to: CGPoint(x: 2, y: 1))
                        p.addLine(to: CGPoint(x: w, y: h * 0.5))
                        p.addLine(to: CGPoint(x: 2, y: h - 1))
                        p.closeSubpath()
                    }
                    .fill(palette.iconPrimary)
                    .frame(width: 15.5, height: 17.5)
                    .offset(x: 1.6)
                    .transition(.scale(scale: 0.82).combined(with: .opacity))
                }
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .buttonStyle(TactileRelayButtonStyle())
        .animation(.spring(response: 0.28, dampingFraction: 0.78), value: isPlaying)
        .accessibilityLabel(isPlaying ? "暂停" : "播放")
    }
}

/// Sculptural 0.94x press travel relay feel.
private struct TactileRelayButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .animation(.spring(response: 0.18, dampingFraction: 0.74), value: configuration.isPressed)
    }
}

// MARK: - 5-Key Golden Transport Bar (Loop · Prev · Sculptural Play/Pause · Next · Queue)

struct MusicGoldenTransportBar: View {
    let playbackMode: MusicPlaybackMode
    let isPlaying: Bool
    let isBuffering: Bool
    let palette: MusicCanvasPalette
    var playSize: CGFloat = 64
    let onCycleMode: () -> Void
    let onPrevious: () -> Void
    let onTogglePlayPause: () -> Void
    let onNext: () -> Void
    let onQueue: () -> Void

    private var secondaryInk: Color {
        palette.iconPrimary.opacity(0.55)
    }

    var body: some View {
        let isModeHighlighted = playbackMode != .listLoop && playbackMode != .sequential

        HStack(spacing: 0) {
            // 1. Loop / Shuffle Mode
            Button {
                KinoHaptics.shared.selection()
                onCycleMode()
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: playbackMode.sfSymbol)
                        .font(.system(size: 16.5, weight: .regular))
                        .foregroundStyle(isModeHighlighted ? palette.vermilion : secondaryInk)
                    Circle()
                        .fill(isModeHighlighted ? palette.vermilion : Color.clear)
                        .frame(width: 3.5, height: 3.5)
                }
                .frame(width: 44, height: 44)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playbackMode.displayName)

            Spacer(minLength: 8)

            // 2. Previous Track
            Button {
                KinoHaptics.shared.selection()
                onPrevious()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(secondaryInk)
                    .frame(width: 46, height: 46)
                    .contentShape(Circle())
            }
            .buttonStyle(TactileRelayButtonStyle())
            .accessibilityLabel("上一首")

            Spacer(minLength: 8)

            // 3. Sculptural Central Play/Pause Disc
            BraunTactilePlayButton(
                isPlaying: isPlaying,
                isBuffering: isBuffering,
                palette: palette,
                size: playSize,
                action: onTogglePlayPause
            )

            Spacer(minLength: 8)

            // 4. Next Track
            Button {
                KinoHaptics.shared.selection()
                onNext()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(secondaryInk)
                    .frame(width: 46, height: 46)
                    .contentShape(Circle())
            }
            .buttonStyle(TactileRelayButtonStyle())
            .accessibilityLabel("下一首")

            Spacer(minLength: 8)

            // 5. Queue / Playlist
            Button {
                KinoHaptics.shared.selection()
                onQueue()
            } label: {
                Image(systemName: "music.note.list")
                    .font(.system(size: 16.5, weight: .regular))
                    .foregroundStyle(secondaryInk)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("播放列表")
        }
    }
}

// MARK: - Dual-State Breathing Scrubber (Resting 1.5pt Line -> Dragging Elastic Waveform + Haptic Ticks)

struct VernierProgressBarView: View {
    @ObservedObject var clock: MusicPlaybackClock
    let palette: MusicCanvasPalette
    var waveformSeed: String = ""
    let onSeek: (TimeInterval) -> Void

    @State private var isDragging: Bool = false
    @State private var dragProgress: Double = 0
    @State private var dragGeneration: UInt64?
    @GestureState private var touching = false
    @State private var lastHapticBarIndex: Int = -1

    private static let barCount: Int = 42

    private var displayedProgress: Double {
        isDragging ? dragProgress : clock.progress
    }

    private var waveformHeights: [CGFloat] {
        Self.deterministicWaveform(seed: waveformSeed, count: Self.barCount)
    }

    var body: some View {
        let clamped = min(max(displayedProgress, 0), 1)
        let currentSec = isDragging ? clock.duration * dragProgress : clock.effectiveTime
        let remainingSec = max(0, clock.duration - currentSec)
        let bars = waveformHeights

        VStack(spacing: 4) {
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let needleX = width * clamped
                let midY = geo.size.height * 0.5

                ZStack(alignment: .leading) {
                    if isDragging {
                        // Expanded elastic procedural audio Waveform bar visualization
                        HStack(alignment: .center, spacing: 2.2) {
                            ForEach(0..<bars.count, id: \.self) { idx in
                                let ratio = Double(idx) / Double(max(1, bars.count - 1))
                                let isElapsed = ratio <= clamped
                                Capsule()
                                    .fill(isElapsed ? palette.vermilion : palette.hairline.opacity(1.35))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: max(3.5, bars[idx] * 26.0))
                            }
                        }
                        .frame(maxHeight: .infinity, alignment: .center)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .center)))

                        // Active precision needle piercing the waveform
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(palette.iconPrimary)
                            .frame(width: 2.4, height: 28)
                            .position(x: min(max(needleX, 1.5), width - 1.5), y: midY)
                    } else {
                        // Resting state: crisp 1.5pt charcoal line + cinnabar micro-needle
                        Capsule()
                            .fill(palette.hairline)
                            .frame(height: 1.5)

                        Capsule()
                            .fill(palette.iconPrimary.opacity(0.86))
                            .frame(width: max(0, needleX), height: 1.5)

                        // Cinnabar micro-needle marker
                        Capsule()
                            .fill(palette.vermilion)
                            .frame(width: 2.6, height: 10.5)
                            .position(x: min(max(needleX, 1.5), width - 1.5), y: midY)
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($touching) { _, active, _ in active = true }
                        .onChanged { value in
                            let ratio = min(max(value.location.x / width, 0), 1)
                            let barIdx = min(Self.barCount - 1, max(0, Int((ratio * Double(Self.barCount)).rounded(.down))))
                            if !isDragging { dragGeneration = clock.playbackGeneration }
                            guard MusicPlaybackClock.acceptsPreview(dragGeneration, current: clock.playbackGeneration) else { return }
                            if !isDragging {
                                KinoHaptics.shared.selection()
                                lastHapticBarIndex = barIdx
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.76)) {
                                    isDragging = true
                                }
                            } else if barIdx != lastHapticBarIndex {
                                lastHapticBarIndex = barIdx
                                KinoHaptics.shared.selection()
                            }
                            dragProgress = ratio
                            clock.scrubbingTime = clock.duration > 0 ? clock.duration * dragProgress : nil
                        }
                        .onEnded { value in
                            guard isDragging, MusicPlaybackClock.acceptsPreview(dragGeneration, current: clock.playbackGeneration) else {
                                isDragging = false
                                return
                            }
                            let ratio = min(max(value.location.x / width, 0), 1)
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.80)) {
                                isDragging = false
                            }
                            lastHapticBarIndex = -1
                            clock.scrubbingTime = nil
                            if clock.duration > 0 {
                                onSeek(clock.duration * ratio)
                            }
                        }
                )
            }
            .frame(height: isDragging ? 32 : 20)

            // Mono tabular timestamps always visible at both ends (elapsed & remaining)
            HStack {
                Text(Self.formatTime(currentSec))
                    .foregroundStyle(isDragging ? palette.vermilion : palette.textSecondary)
                Spacer()
                Text(clock.duration > 0 ? "-\(Self.formatTime(remainingSec))" : "--:--")
                    .foregroundStyle(palette.textSecondary)
            }
            .font(.system(size: 10.5, weight: .regular, design: .monospaced).monospacedDigit())
            .frame(height: 14)
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.78), value: isDragging)
        .onChange(of: touching) { active in
            if !active && isDragging {
                isDragging = false
                clock.scrubbingTime = nil
            }
        }
        .onDisappear {
            if isDragging {
                isDragging = false
                lastHapticBarIndex = -1
                clock.scrubbingTime = nil
            }
        }
    }

    private static func formatTime(_ sec: TimeInterval) -> String {
        let total = max(0, Int(sec.rounded()))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    /// Deterministic organic acoustic waveform amplitudes (0.16...1.0) per track ID.
    private static func deterministicWaveform(seed: String, count: Int) -> [CGFloat] {
        var state: UInt64 = 0xCBF29CE484222325
        for byte in seed.utf8 {
            state ^= UInt64(byte)
            state = state &* 0x100000001B3
        }
        if state == 0xCBF29CE484222325 {
            state = 0x9E3779B97F4A7C15
        }

        func nextUnit() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double((state >> 33) & 0xFFFF) / 65535.0
        }

        var raw: [Double] = []
        raw.reserveCapacity(count)
        for i in 0..<count {
            let x = Double(i) / Double(max(1, count - 1))
            // Musical envelope: gentle intro, energetic mid, soft outro
            let envelope = sin(x * Double.pi) * 0.65 + 0.35
            let chorusBoost = 0.78 + 0.22 * sin(x * Double.pi * 3.0)
            let noise = 0.28 + nextUnit() * 0.72
            raw.append(min(1.0, max(0.16, noise * envelope * chorusBoost)))
        }
        return raw.map { CGFloat($0) }
    }
}

// MARK: - Delicate Editorial Ink Strokes (Shared Across Playlist & Discover)

struct HandDrawnWaveStrokePath: Shape {
    var amplitude: CGFloat = 1.0

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let midY = rect.midY
        let w = rect.width
        p.move(to: CGPoint(x: 0, y: midY + amplitude * 0.3))
        p.addCurve(
            to: CGPoint(x: w * 0.35, y: midY - amplitude * 0.6),
            control1: CGPoint(x: w * 0.12, y: midY - amplitude * 0.8),
            control2: CGPoint(x: w * 0.24, y: midY + amplitude * 0.5)
        )
        p.addCurve(
            to: CGPoint(x: w * 0.72, y: midY + amplitude * 0.5),
            control1: CGPoint(x: w * 0.48, y: midY - amplitude * 0.7),
            control2: CGPoint(x: w * 0.60, y: midY + amplitude * 0.9)
        )
        p.addQuadCurve(
            to: CGPoint(x: w, y: midY - amplitude * 0.2),
            control: CGPoint(x: w * 0.86, y: midY - amplitude * 0.4)
        )
        return p
    }
}

struct HandDrawnUpwardArc: View {
    let palette: MusicCanvasPalette

    var body: some View {
        Canvas { ctx, size in
            var p = Path()
            p.move(to: CGPoint(x: 2, y: size.height - 2))
            p.addQuadCurve(
                to: CGPoint(x: size.width - 2, y: size.height - 2),
                control: CGPoint(x: size.width * 0.5, y: 1.5)
            )
            ctx.stroke(p, with: .color(palette.textTertiary), style: StrokeStyle(lineWidth: 1.35, lineCap: .round))
        }
        .frame(width: 28, height: 8)
    }
}

struct HandDrawnBrushUnderline: View {
    let palette: MusicCanvasPalette
    var width: CGFloat = 30

    var body: some View {
        HandDrawnWaveStrokePath(amplitude: 1.0)
            .stroke(palette.vermilion, style: StrokeStyle(lineWidth: 1.65, lineCap: .round))
            .frame(width: width, height: 6)
    }
}

struct HandDrawnInkDivider: View {
    let palette: MusicCanvasPalette

    var body: some View {
        HandDrawnWaveStrokePath(amplitude: 0.7)
            .stroke(palette.hairline, style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
            .frame(height: 6)
    }
}

struct HandDrawnPlayTriangleButton: View {
    let palette: MusicCanvasPalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Canvas { ctx, size in
                var p = Path()
                p.move(to: CGPoint(x: 3, y: 2.5))
                p.addLine(to: CGPoint(x: size.width - 2.5, y: size.height * 0.51))
                p.addLine(to: CGPoint(x: 3.5, y: size.height - 2.5))
                p.closeSubpath()
                ctx.stroke(p, with: .color(palette.inkStroke), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
            .frame(width: 20, height: 22)
            .padding(6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

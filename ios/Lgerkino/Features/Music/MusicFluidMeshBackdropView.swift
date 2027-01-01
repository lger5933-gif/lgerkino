import AVFoundation
import CoreImage
import SwiftUI
#if canImport(CoreMotion)
import CoreMotion
#endif
#if canImport(Metal) && canImport(MetalKit) && canImport(UIKit)
import Metal
import MetalKit
import simd
import UIKit
#elseif canImport(UIKit)
import UIKit
#endif

// MARK: - Full-Screen Dynamic Motion Intensity Preference

public enum MusicDynamicMotionIntensity: String, CaseIterable, Identifiable, Sendable {
    case gentle
    case standard
    case vivid

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .gentle: return "轻柔"
        case .standard: return "标准"
        case .vivid: return "强烈"
        }
    }

    public var multiplier: Double {
        switch self {
        case .gentle: return 0.55
        case .standard: return 1.0
        case .vivid: return 1.75
        }
    }

    public static let storageKey = "lgerkino.music.dynamicMotionIntensity"
}

#if canImport(UIKit)
/// Off-main-thread CoreImage pre-blurred artwork LRU cache (light + heavy 256px layers),
/// eliminating per-frame live SwiftUI `.blur(radius: 16/38)` GPU rasterization in Dynamic Cover Mode.
final class FluidArtworkBlurCache: @unchecked Sendable {
    static let shared = FluidArtworkBlurCache()

    struct BlurPair {
        let light: UIImage
        let heavy: UIImage
    }

    private let cache = NSCache<NSString, NSObject>()
    private final class Box: NSObject {
        let pair: BlurPair
        init(_ pair: BlurPair) { self.pair = pair }
    }
    private let ciContext = CIContext(options: [.useSoftwareRenderer: true])
    private let queue = DispatchQueue(label: "com.lgerkino.music.fluid-blur", qos: .utility)

    private init() {
        cache.countLimit = 18
    }

    func purgeMemory() {
        cache.removeAllObjects()
    }

    func cachedPair(for key: String) -> BlurPair? {
        guard !key.isEmpty else { return nil }
        return (cache.object(forKey: key as NSString) as? Box)?.pair
    }

    func preparePair(for key: String, source: UIImage) async -> BlurPair? {
        guard !key.isEmpty else { return nil }
        if let existing = cachedPair(for: key) { return existing }
        let isBackground = await MainActor.run { UIApplication.shared.applicationState == .background }
        guard !isBackground else { return nil }
        guard let cg = source.cgImage else { return nil }
        return await withCheckedContinuation { (cont: CheckedContinuation<BlurPair?, Never>) in
            queue.async { [weak self] in
                guard let self else {
                    cont.resume(returning: nil)
                    return
                }
                let ciInput = CIImage(cgImage: cg)
                let maxDim = max(ciInput.extent.width, ciInput.extent.height)
                let scale = maxDim > 256 ? (256.0 / maxDim) : 1.0
                let scaled = scale < 1.0
                    ? ciInput.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                    : ciInput
                let extent = scaled.extent

                func renderBlur(radius: Double) -> UIImage? {
                    let clamped = scaled.clampedToExtent()
                    guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
                    filter.setValue(clamped, forKey: kCIInputImageKey)
                    filter.setValue(radius, forKey: kCIInputRadiusKey)
                    guard let out = filter.outputImage?.cropped(to: extent),
                          let outCG = self.ciContext.createCGImage(out, from: extent) else {
                        return nil
                    }
                    return UIImage(cgImage: outCG)
                }

                guard let light = renderBlur(radius: 10),
                      let heavy = renderBlur(radius: 22) else {
                    cont.resume(returning: nil)
                    return
                }
                let pair = BlurPair(light: light, heavy: heavy)
                self.cache.setObject(Box(pair), forKey: key as NSString)
                cont.resume(returning: pair)
            }
        }
    }
}
#endif

// MARK: - Background-Safe Metal Render Policy (Pure & Unit-Testable)

/// Guards Metal GPU command submission so iOS/iPadOS never terminates an audio-backgrounded app
/// with `gpus_ReturnNotPermittedKillClient` (`kIOGPUCommandBufferCallbackErrorBackgroundExecutionNotPermitted`).
public enum MusicFluidMeshRenderPolicy {
    public static func shouldRenderFrame(
        isAppBackgrounded: Bool,
        isSceneActive: Bool,
        isApplicationActive: Bool,
        hasWindow: Bool
    ) -> Bool {
        !isAppBackgrounded && isSceneActive && isApplicationActive && hasWindow
    }
}

// MARK: - Beat-Driven Metal Fluid Aurora Mesh Backdrop (iOS 16+ Native GPU Shader)

/// Real-time beat-reactive Metal shader for Dynamic Cover Mode.
/// Reads live bass / mid / high / beat-pulse telemetry from `MusicRhythmEngine.shared` directly
/// inside `MTKViewDelegate.draw` at 60fps (zero SwiftUI layout churn), driving bold fluid plasma
/// swirls, aurora ribbons, orbiting caustic orbs, and expanding beat shockwaves across iPhone & iPad.
struct MusicFluidMeshBackdropView: View {
    let colors: FluidMeshColorQuad
    let motionEnabled: Bool
    let isPlaying: Bool
    var isSceneActive: Bool = true
    @ObservedObject var gyro: FluidCoverGyroObserver

    var body: some View {
        #if canImport(Metal) && canImport(MetalKit) && canImport(UIKit)
        // AVPlayer can alternate waiting/playing several times during one skip.
        // Change the renderer cadence, never the backing view, on these edges.
        if motionEnabled && Self.hasMetal {
            MetalFluidMeshRepresentable(
                colors: colors,
                isPlaying: isPlaying,
                isSceneActive: isSceneActive,
                tiltX: Float(gyro.tiltX),
                tiltY: Float(gyro.tiltY)
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
        } else {
            fallbackGradient
        }
        #else
        fallbackGradient
        #endif
    }

    #if canImport(Metal) && canImport(MetalKit) && canImport(UIKit)
    private static let hasMetal = MTLCreateSystemDefaultDevice() != nil
    #endif

    private var fallbackGradient: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !(motionEnabled && isPlaying && isSceneActive))) { timeline in
            let t = isPlaying ? timeline.date.timeIntervalSinceReferenceDate : 0
            let snap = isPlaying ? MusicRhythmEngine.shared.sample(isPlaying: true) : .idle
            let beat = Double(snap.beatPulse)
            ZStack {
                Color(red: 0.032, green: 0.030, blue: 0.042)
                RadialGradient(
                    colors: [
                        Color(red: min(0.62, colors.c0.r * 1.15), green: min(0.62, colors.c0.g * 1.15), blue: min(0.62, colors.c0.b * 1.15)).opacity(0.52),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.28 + 0.16 * sin(t * 0.55), y: 0.24 + 0.12 * cos(t * 0.45)),
                    startRadius: 20,
                    endRadius: 380 + CGFloat(beat * 40)
                )
                RadialGradient(
                    colors: [
                        Color(red: min(0.58, colors.c1.r * 1.10), green: min(0.58, colors.c1.g * 1.10), blue: min(0.58, colors.c1.b * 1.10)).opacity(0.44),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.72 + 0.14 * cos(t * 0.50), y: 0.42 + 0.14 * sin(t * 0.52)),
                    startRadius: 20,
                    endRadius: 360 + CGFloat(beat * 36)
                )
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.10), location: 0.0),
                        .init(color: Color.black.opacity(0.32), location: 0.48),
                        .init(color: Color.black.opacity(0.72), location: 0.78),
                        .init(color: Color.black.opacity(0.86), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

#if canImport(Metal) && canImport(MetalKit) && canImport(UIKit)
private struct FluidMeshUniforms {
    var time: Float
    var aspect: Float
    var tilt: SIMD2<Float>
    var audio: SIMD4<Float> // x = bass, y = mid, z = high, w = beatPulse
    var c0: SIMD4<Float>
    var c1: SIMD4<Float>
    var c2: SIMD4<Float>
    var c3: SIMD4<Float>
}

private struct MetalFluidMeshRepresentable: UIViewRepresentable {
    let colors: FluidMeshColorQuad
    let isPlaying: Bool
    let isSceneActive: Bool
    let tiltX: Float
    let tiltY: Float

    func makeCoordinator() -> Renderer {
        Renderer(initialColors: colors)
    }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = MTLCreateSystemDefaultDevice()
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.enableSetNeedsDisplay = false
        view.preferredFramesPerSecond = 60
        view.isOpaque = true
        view.backgroundColor = UIColor(red: 0.036, green: 0.034, blue: 0.048, alpha: 1)
        view.delegate = context.coordinator
        context.coordinator.attach(view: view, device: view.device, pixelFormat: view.colorPixelFormat)
        context.coordinator.isSceneActive = isSceneActive
        context.coordinator.isPlaying = isPlaying
        let canRender = MusicFluidMeshRenderPolicy.shouldRenderFrame(
            isAppBackgrounded: context.coordinator.isAppBackgrounded,
            isSceneActive: isSceneActive,
            isApplicationActive: UIApplication.shared.applicationState == .active,
            hasWindow: view.window != nil
        )
        view.isPaused = !(canRender && isPlaying)
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        let coord = context.coordinator
        if coord.targetColors != colors && !isPlaying {
            coord.pauseDecelRemaining = 1.2
        }
        coord.targetColors = colors
        coord.targetTilt = SIMD2<Float>(tiltX, tiltY)
        coord.isPlaying = isPlaying
        coord.isSceneActive = isSceneActive
        coord.syncPauseState(on: uiView)
    }

    static func dismantleUIView(_ uiView: MTKView, coordinator: Renderer) {
        uiView.isPaused = true
        uiView.delegate = nil
        coordinator.detach()
    }

    final class Renderer: NSObject, MTKViewDelegate {
        private var commandQueue: MTLCommandQueue?
        private var pipelineState: MTLRenderPipelineState?
        private weak var mtkView: MTKView?
        private var lifecycleObservers: [NSObjectProtocol] = []
        private var elapsedTime: Float = 0
        private var lastTimestamp: CFTimeInterval = CACurrentMediaTime()

        var isPlaying: Bool = false
        var isSceneActive: Bool = true
        private(set) var isAppBackgrounded: Bool = false
        var pauseDecelRemaining: Float = 0
        var targetColors: FluidMeshColorQuad
        var targetTilt: SIMD2<Float> = .zero

        private var curC0: SIMD4<Float>
        private var curC1: SIMD4<Float>
        private var curC2: SIMD4<Float>
        private var curC3: SIMD4<Float>
        private var curTilt: SIMD2<Float> = .zero

        init(initialColors: FluidMeshColorQuad) {
            self.targetColors = initialColors
            self.curC0 = Self.simdColor(initialColors.c0)
            self.curC1 = Self.simdColor(initialColors.c1)
            self.curC2 = Self.simdColor(initialColors.c2)
            self.curC3 = Self.simdColor(initialColors.c3)
            super.init()
            self.isAppBackgrounded = MainActor.assumeIsolated {
                UIApplication.shared.applicationState != .active
            }
            registerLifecycleObservers()
        }

        deinit {
            removeLifecycleObservers()
        }

        private func registerLifecycleObservers() {
            let nc = NotificationCenter.default
            // Pause synchronously BEFORE iOS enters background so no Metal command buffer is ever
            // committed while audio keeps the process awake in the background.
            let resignObs = nc.addObserver(
                forName: UIApplication.willResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isAppBackgrounded = true
                    self.mtkView?.isPaused = true
                }
            }
            let bgObs = nc.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isAppBackgrounded = true
                    self.mtkView?.isPaused = true
                }
            }
            let activeObs = nc.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isAppBackgrounded = false
                    self.lastTimestamp = CACurrentMediaTime()
                    if let view = self.mtkView {
                        self.syncPauseState(on: view)
                    }
                }
            }
            lifecycleObservers = [resignObs, bgObs, activeObs]
        }

        private func removeLifecycleObservers() {
            let nc = NotificationCenter.default
            for obs in lifecycleObservers {
                nc.removeObserver(obs)
            }
            lifecycleObservers.removeAll()
        }

        @MainActor
        func detach() {
            mtkView?.isPaused = true
            mtkView = nil
            removeLifecycleObservers()
        }

        private static func simdColor(_ c: (r: Double, g: Double, b: Double)) -> SIMD4<Float> {
            SIMD4<Float>(Float(c.r), Float(c.g), Float(c.b), 1.0)
        }

        private static func lerp4(_ a: SIMD4<Float>, _ b: SIMD4<Float>, _ t: Float) -> SIMD4<Float> {
            a + (b - a) * t
        }

        private static func lerp2(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ t: Float) -> SIMD2<Float> {
            a + (b - a) * t
        }

        func snapColorsToTarget() {
            curC0 = Self.simdColor(targetColors.c0)
            curC1 = Self.simdColor(targetColors.c1)
            curC2 = Self.simdColor(targetColors.c2)
            curC3 = Self.simdColor(targetColors.c3)
        }

        func attach(view: MTKView, device: MTLDevice?, pixelFormat: MTLPixelFormat) {
            self.mtkView = view
            configure(device: device, pixelFormat: pixelFormat)
        }

        @MainActor
        func syncPauseState(on uiView: MTKView) {
            let appIsActive = UIApplication.shared.applicationState == .active
            guard !isAppBackgrounded && isSceneActive && appIsActive else {
                if !uiView.isPaused {
                    uiView.isPaused = true
                }
                return
            }

            let lowPowerOrHot = ProcessInfo.processInfo.isLowPowerModeEnabled
                || ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue

            if isPlaying {
                pauseDecelRemaining = 1.2
                let targetFPS = lowPowerOrHot ? 30 : 60
                if uiView.preferredFramesPerSecond != targetFPS {
                    uiView.preferredFramesPerSecond = targetFPS
                }
                if uiView.isPaused {
                    lastTimestamp = CACurrentMediaTime()
                    uiView.isPaused = false
                }
            } else {
                // Smoothly decelerate into gentle foreground velvet drift when paused.
                let pausedFPS = lowPowerOrHot ? 10 : 15
                if uiView.preferredFramesPerSecond != pausedFPS {
                    uiView.preferredFramesPerSecond = pausedFPS
                }
                if uiView.isPaused {
                    lastTimestamp = CACurrentMediaTime()
                    uiView.isPaused = false
                }
            }
        }

        func configure(device: MTLDevice?, pixelFormat: MTLPixelFormat) {
            guard let device else { return }
            self.commandQueue = device.makeCommandQueue()
            do {
                guard let library = device.makeDefaultLibrary() else { return }
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = library.makeFunction(name: "fluid_mesh_vertex")
                descriptor.fragmentFunction = library.makeFunction(name: "fluid_mesh_fragment")
                descriptor.colorAttachments[0].pixelFormat = pixelFormat
                self.pipelineState = try device.makeRenderPipelineState(descriptor: descriptor)
            } catch {
                self.pipelineState = nil
            }
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            // Absolute Metal background guard: never submit GPU work when inactive or backgrounded.
            let state = MainActor.assumeIsolated { () -> (canRender: Bool, shouldPause: Bool) in
                let appActive = UIApplication.shared.applicationState == .active
                let foregroundOK = !isAppBackgrounded && isSceneActive && appActive
                let renderOK = MusicFluidMeshRenderPolicy.shouldRenderFrame(
                    isAppBackgrounded: isAppBackgrounded,
                    isSceneActive: isSceneActive,
                    isApplicationActive: appActive,
                    hasWindow: view.window != nil
                )
                return (renderOK, !foregroundOK)
            }
            guard state.canRender else {
                if state.shouldPause {
                    MainActor.assumeIsolated {
                        view.isPaused = true
                    }
                }
                return
            }

            guard let pipelineState,
                  let commandQueue,
                  let passDescriptor = view.currentRenderPassDescriptor,
                  let drawable = view.currentDrawable,
                  let commandBuffer = commandQueue.makeCommandBuffer(),
                  let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: passDescriptor) else {
                return
            }

            let now = CACurrentMediaTime()
            let dt = Float(min(0.05, max(0.0, now - lastTimestamp)))
            lastTimestamp = now

            let rhythm = MusicRhythmEngine.shared.sample(at: now, isPlaying: isPlaying)
            if isPlaying {
                elapsedTime += dt * (1.15 + rhythm.energy * 0.95 + rhythm.beatPulse * 0.50)
            } else {
                // Smooth 1.2s deceleration into gentle 0.14x ambient drift when paused
                pauseDecelRemaining = max(0, pauseDecelRemaining - dt)
                let decelRatio = pauseDecelRemaining / 1.2
                elapsedTime += dt * (0.14 + decelRatio * 0.75)
            }

            // Synchronized 0.9s smooth color interpolation matching cover cross-dissolve
            let colorLerp = min(1.0, dt * 1.8)
            curC0 = Self.lerp4(curC0, Self.simdColor(targetColors.c0), colorLerp)
            curC1 = Self.lerp4(curC1, Self.simdColor(targetColors.c1), colorLerp)
            curC2 = Self.lerp4(curC2, Self.simdColor(targetColors.c2), colorLerp)
            curC3 = Self.lerp4(curC3, Self.simdColor(targetColors.c3), colorLerp)
            curTilt = Self.lerp2(curTilt, targetTilt, min(1.0, dt * 6.0))

            let size = view.drawableSize
            let aspect = size.width > 0 ? Float(size.height / size.width) : 1.8

            var uniforms = FluidMeshUniforms(
                time: elapsedTime,
                aspect: aspect,
                tilt: curTilt,
                audio: SIMD4<Float>(rhythm.bass, rhythm.mid, rhythm.high, rhythm.beatPulse),
                c0: curC0,
                c1: curC1,
                c2: curC2,
                c3: curC3
            )

            encoder.setRenderPipelineState(pipelineState)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<FluidMeshUniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            commandBuffer.present(drawable)
            commandBuffer.commit()
            // Retain the last drawable without running a paused player indefinitely.
            if !isPlaying && pauseDecelRemaining == 0 {
                MainActor.assumeIsolated { view.isPaused = true }
            }
        }
    }
}
#endif

// MARK: - Lightweight CoreMotion Gyroscope Monitor (2.5D Parallax & Specular Sheen)

@MainActor
final class FluidCoverGyroObserver: ObservableObject {
    @Published private var tilt = SIMD2<Double>.zero
    var tiltX: Double { tilt.x }
    var tiltY: Double { tilt.y }

    #if canImport(CoreMotion)
    private let manager = CMMotionManager()
    private var baselinePitch: Double?
    private var baselineRoll: Double?
    private var isRunning: Bool = false
    #endif

    func start() {
        #if canImport(CoreMotion)
        guard !isRunning, manager.isDeviceMotionAvailable else { return }
        isRunning = true
        baselinePitch = nil
        manager.deviceMotionUpdateInterval = 1.0 / 30.0
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, self.isRunning, let attitude = motion?.attitude else { return }
            if self.baselinePitch == nil {
                self.baselinePitch = attitude.pitch
                self.baselineRoll = attitude.roll
            }
            let basePitch = self.baselinePitch ?? 0.65
            let deltaRoll = attitude.roll - (self.baselineRoll ?? attitude.roll)
            let rawRoll = max(-1.0, min(1.0, atan2(sin(deltaRoll), cos(deltaRoll)) / 0.46))
            let rawPitch = max(-1.0, min(1.0, (attitude.pitch - basePitch) / 0.44))

            // Remap roll & pitch according to active UI interface orientation so 2.5D parallax
            // always responds naturally in Portrait, Landscape Left, and Landscape Right.
            var mappedX = rawRoll
            var mappedY = rawPitch
            #if canImport(UIKit)
            let orientation = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first(where: { $0.activationState == .foregroundActive })?
                .interfaceOrientation ?? .portrait
            switch orientation {
            case .landscapeLeft:
                mappedX = -rawPitch
                mappedY = rawRoll
            case .landscapeRight:
                mappedX = rawPitch
                mappedY = -rawRoll
            case .portraitUpsideDown:
                mappedX = -rawRoll
                mappedY = -rawPitch
            default:
                break
            }
            #endif

            // First-order spring-damped low-pass filter removing hand jitter
            let alpha = 0.14
            let nextX = self.tiltX + (mappedX - self.tiltX) * alpha
            let nextY = self.tiltY + (mappedY - self.tiltY) * alpha
            if abs(nextX - self.tiltX) > 0.004 || abs(nextY - self.tiltY) > 0.004 {
                self.tilt = SIMD2(nextX, nextY)
            }
        }
        #endif
    }

    func stop() {
        #if canImport(CoreMotion)
        guard isRunning else { return }
        isRunning = false
        manager.stopDeviceMotionUpdates()
        if tilt != .zero { tilt = .zero }
        baselinePitch = nil
        baselineRoll = nil
        #endif
    }
}

/// Sizes the console from the safe-area proposal. The cover uses the space left after lyrics.
struct MusicCoverLayout {
    let landscape: Bool
    let panoramic: Bool
    let inset: CGFloat
    let gap: CGFloat
    let consoleWidth: CGFloat

    init(size: CGSize) {
        landscape = size.width > size.height && size.width >= 480
        panoramic = Self.usesWideGallery(size)
        inset = landscape ? (size.height < 480 ? 16 : 36) : (size.width < 360 ? 16 : 26)
        gap = landscape ? (size.height < 480 ? 16 : 36) : 0
        let available = max(0, size.width - 2 * inset)
        consoleWidth = landscape
            ? min(available, min(460, max(272, size.width * 0.46)))
            : min(available, 540)
    }

    static func usesWideGallery(_ size: CGSize) -> Bool {
        // A landscape phone can be wider than an iPad split view but has much less
        // vertical space for the two-line title, preview and playback controls.
        size.width > size.height && size.width >= 680 && size.height >= 460
    }

    func fullBleed(for art: CGSize?) -> Bool {
        guard (!landscape || panoramic), let art, art.width > 0, art.height > 1 else { return false }
        return true
    }

    static func sleeve(in slot: CGSize, artwork: CGSize?) -> CGSize {
        let side = max(0, min(slot.width * 0.86, slot.height * 0.91, 560))
        guard let artwork, artwork.width > 0, artwork.height > 0 else {
            return CGSize(width: side, height: side)
        }
        let factor = side / max(artwork.width, artwork.height)
        return CGSize(width: artwork.width * factor, height: artwork.height * factor)
    }
}

struct FluidCinemaCoverStageView: View {
    let artworkImage: UIImage?
    let isPlaying: Bool
    // Sample both axes on the existing artwork timeline instead of redrawing on sensor delivery.
    let gyro: FluidCoverGyroObserver
    let fullBleed: Bool
    var dragOffsetX: CGFloat = 0
    var motionIntensity: MusicDynamicMotionIntensity = .standard

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    private var effectiveMotionScale: Double {
        artworkImage != nil && isPlaying && !reduceMotion && scenePhase == .active ? motionIntensity.multiplier : 0
    }

    @State private var started = Date()
    @State private var elapsed: TimeInterval = 0

    var body: some View {
        GeometryReader { proxy in
            let slot = proxy.size
            let size = fullBleed ? slot : MusicCoverLayout.sleeve(in: slot, artwork: artworkImage?.size)
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: effectiveMotionScale == 0)) { timeline in
                if let artworkImage {
                    printLayer(artworkImage, size: size, now: timeline.date)
                } else {
                    Image(systemName: "music.note").font(.largeTitle).foregroundStyle(.secondary)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: fullBleed ? 0 : 16, style: .continuous))
            .offset(x: fullBleed ? 0 : dragOffsetX)
            .frame(width: slot.width, height: slot.height)
            .onChange(of: effectiveMotionScale > 0) { running in
                if running { started = Date() }
                else { elapsed += max(0, Date().timeIntervalSince(started)) }
            }
        }
        .allowsHitTesting(false)
    }

    private func printLayer(_ image: UIImage, size: CGSize, now: Date) -> some View {
        let moving = effectiveMotionScale > 0
        let gain = reduceMotion ? CGFloat.zero : CGFloat(min(1.5, motionIntensity.multiplier))
        let rhythm = moving ? MusicRhythmEngine.shared.sample(isPlaying: true) : .idle
        let seconds = elapsed + (moving ? max(0, now.timeIntervalSince(started)) : 0)
        let pose = MusicPosterPose(phase: seconds * .pi / 7.5)
        let tilt = moving ? gyro.tiltX : 0
        let drag = reduceMotion ? 0 : min(1, max(-1, dragOffsetX / max(1, size.width * 0.24)))
        let zoom = 1 + (pose.push + 0.008) * gain + 0.18 * abs(drag)
        let dx = (pose.x + CGFloat(tilt) * 0.005) * gain + drag * 0.044
        let dy = (pose.y + (moving ? CGFloat(gyro.tiltY) * 0.005 : 0)) * gain
        let sweep = 0.48 + 0.51 * sin(seconds * 0.78 - 0.56) + tilt * 0.10 + Double(drag) * 0.27
        let angle = 0.34 + 0.16 * cos(seconds * 0.46)
        let energy = Double(gain) * (0.95 + 0.34 * Double(rhythm.bass) + 0.17 * Double(rhythm.high))
        return Image(uiImage: image)
            .resizable().scaledToFill()
            .frame(width: size.width, height: size.height)
            .clipped()
            .modifier(MusicPrintLight(travel: sweep, angle: angle, energy: moving ? energy : 0))
            .scaleEffect(zoom)
            .rotation3DEffect(.degrees(-Double(drag) * 10), axis: (x: 0, y: 1, z: 0), perspective: 0.48)
            .offset(x: size.width * dx, y: size.height * dy)
    }
}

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
    @Published private(set) var tiltX: Double = 0 // -1...1 (left/right roll)
    @Published private(set) var tiltY: Double = 0 // -1...1 (forward/back pitch)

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
                self.tiltX = nextX
                self.tiltY = nextY
            }
        }
        #endif
    }

    func stop() {
        #if canImport(CoreMotion)
        guard isRunning else { return }
        isRunning = false
        manager.stopDeviceMotionUpdates()
        tiltX = 0
        tiltY = 0
        baselinePitch = nil
        baselineRoll = nil
        #endif
    }
}

/// Sizes the console from the safe-area proposal. The cover uses the space left after lyrics.
struct MusicCoverLayout {
    let landscape: Bool
    let inset: CGFloat
    let gap: CGFloat
    let consoleWidth: CGFloat

    init(size: CGSize) {
        landscape = size.width > size.height && size.width >= 480
        inset = landscape ? (size.height < 480 ? 16 : 36) : (size.width < 360 ? 16 : 26)
        gap = landscape ? (size.height < 480 ? 16 : 36) : 0
        let available = max(0, size.width - 2 * inset)
        consoleWidth = landscape
            ? min(available, min(460, max(272, size.width * 0.46)))
            : min(available, 540)
    }

    func fullBleed(for art: CGSize?) -> Bool {
        guard !landscape, let art, art.width > 0, art.height > 1 else { return false }
        return art.width / art.height < 0.85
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

private struct EmulsionLight: ViewModifier {
    let rhythm: MusicRhythmSnapshot
    let gain: Double
    let x: Double
    let y: Double

    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.layerEffect(
                ShaderLibrary.kinoEmulsion(
                    .boundingRect,
                    .float4(Float(rhythm.swayPhase), Float(gain), Float(x), Float(y)),
                    .float4(rhythm.bass, rhythm.mid, rhythm.high, rhythm.beatPulse)
                ), maxSampleOffset: CGSize(width: 8, height: 8), isEnabled: gain > 0
            )
        } else {
            content.overlay {
                LinearGradient(colors: [.clear, .white.opacity((0.1 + Double(rhythm.mid) * 0.18) * gain), .clear],
                               startPoint: UnitPoint(x: sin(rhythm.swayPhase * 0.55) * 0.7, y: 0),
                               endPoint: .bottomTrailing)
            }
        }
    }
}

private struct OrbitHighlights: View {
    let time: Double
    let gain: Double
    let treble: Double
    let tint: Color

    var body: some View {
        Canvas { context, size in
            for index in 0..<34 {
                let seed = Double(index) * 2.39996
                let angle = seed + time * (0.06 + Double(index % 5) * 0.014)
                let orbit = 0.38 + 0.1 * sin(seed * 3 + time * 0.29)
                let x = size.width * (0.5 + cos(angle) * orbit)
                let y = size.height * (0.5 + sin(angle) * orbit)
                let glint = pow(max(0.0, cos(time * 1.4 + seed)), 6.0)
                let radius = 0.65 + glint * (0.9 + treble * 1.4)
                let dot = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                context.opacity = min(0.9, gain * (0.09 + glint * (0.44 + treble)))
                context.fill(Path(ellipseIn: dot), with: .color(index.isMultiple(of: 3) ? tint : .white))
            }
        }
    }
}

struct FluidCinemaCoverStageView: View {
    let artworkImage: UIImage?
    let artworkURL: String
    let fluidColors: FluidMeshColorQuad
    let isPlaying: Bool
    @ObservedObject var gyro: FluidCoverGyroObserver
    let fullBleed: Bool
    var dragOffsetX: CGFloat = 0
    var motionIntensity: MusicDynamicMotionIntensity = .standard

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    #if canImport(UIKit)
    @State private var blurPair: FluidArtworkBlurCache.BlurPair?
    @State private var blurCacheKey: String = ""
    #endif

    private var effectiveMotionScale: Double {
        isPlaying && !reduceMotion && scenePhase == .active ? motionIntensity.multiplier : 0
    }

    var body: some View {
        GeometryReader { proxy in
            let slot = proxy.size
            let size = fullBleed ? slot : MusicCoverLayout.sleeve(in: slot, artwork: artworkImage?.size)
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: effectiveMotionScale == 0)) { _ in
                let rhythm = effectiveMotionScale > 0 ? MusicRhythmEngine.shared.sample(isPlaying: true) : .idle
                exposure(size: size, slot: slot, rhythm: rhythm)
            }
        }
        .ignoresSafeArea(edges: fullBleed ? .all : [])
        .allowsHitTesting(false)
        .task(id: "\(artworkURL)-\(artworkImage != nil)-\(scenePhase == .active)-\(fullBleed)") {
            guard scenePhase == .active, fullBleed, let img = artworkImage, !artworkURL.isEmpty else { return }
            if blurCacheKey == artworkURL, blurPair != nil { return }
            if let prepared = await FluidArtworkBlurCache.shared.preparePair(for: artworkURL, source: img),
               !Task.isCancelled {
                blurPair = prepared
                blurCacheKey = artworkURL
            }
        }
    }

    private func exposure(size: CGSize, slot: CGSize, rhythm: MusicRhythmSnapshot) -> some View {
        let t = rhythm.swayPhase
        let gain = effectiveMotionScale
        let pulse = Double(rhythm.beatPulse) * gain
        let dx = (sin(t * 0.39) + gyro.tiltX) * gain
        let dy = (cos(t * 0.48) + gyro.tiltY) * gain
        let shape = RoundedRectangle(cornerRadius: fullBleed ? 0 : min(size.width, size.height) * 0.045,
                                     style: .continuous)
        let tint = fluidColors.c1
        let light = Color(red: tint.r, green: tint.g, blue: tint.b)
        return ZStack {
            if !fullBleed {
                shape.fill(light.opacity(0.48))
                    .frame(width: size.width, height: size.height)
                    .shadow(color: light.opacity(0.68), radius: 32, y: 14)
                    .scaleEffect(1 + pulse * 0.045)
            }
            film(size: size)
                .modifier(EmulsionLight(rhythm: rhythm, gain: gain, x: dx, y: dy))
                .overlay {
                    if gain > 0 {
                        OrbitHighlights(time: t, gain: gain, treble: Double(rhythm.high), tint: light)
                    }
                }
                .clipShape(shape)
                .overlay {
                    if !fullBleed {
                        shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.72), .clear, light, .white.opacity(0.4)],
                                                          startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                    }
                }
        }
        .frame(width: size.width, height: size.height)
        .scaleEffect(1 + (fullBleed ? 0.045 : 0.0) * gain + pulse * 0.018)
        .rotation3DEffect(.degrees(fullBleed ? 0 : dx * 2.1), axis: (x: 0.3, y: 1, z: 0), perspective: 0.35)
        .offset(x: dragOffsetX * (fullBleed ? 0.25 : 1) + dx * 3, y: dy * 3.5)
        .frame(width: slot.width, height: slot.height)
    }

    private func film(size: CGSize) -> some View {
        ZStack {
            if let artworkImage {
                plate(artworkImage, size)
                if fullBleed, blurCacheKey == artworkURL, let pair = blurPair {
                    plate(pair.light, size).mask(falloff(0.42, 0.68))
                    plate(pair.heavy, size).mask(falloff(0.58, 0.86))
                }
            } else {
                emptyCoverPlaceholder
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private func plate(_ image: UIImage, _ size: CGSize) -> some View {
        Image(uiImage: image).resizable().scaledToFill()
            .frame(width: size.width, height: size.height, alignment: .top).clipped()
    }

    private func falloff(_ start: CGFloat, _ end: CGFloat) -> LinearGradient {
        LinearGradient(stops: [.init(color: .clear, location: start), .init(color: .black, location: end)],
                       startPoint: .top, endPoint: .bottom)
    }

    private var emptyCoverPlaceholder: some View {
        ZStack {
            Color(hex: 0x18171A)
            Image(systemName: "music.note")
                .font(.system(size: 42, weight: .ultraLight))
                .foregroundStyle(Color.white.opacity(0.35))
        }
    }
}

// MARK: - Apple Vibrancy Luminous Progress Bar (Dynamic Cover Mode)

struct LuminousVibrancyProgressBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var clock: MusicPlaybackClock
    let onSeek: (TimeInterval) -> Void

    @State private var isDragging: Bool = false
    @State private var dragProgress: Double = 0
    @GestureState private var touching = false
    @State private var dragGeneration: UInt64?
    @State private var lastDetentBucket: Int = -1

    private var displayedProgress: Double {
        if isDragging { return dragProgress }
        return clock.progress
    }

    private var displayedCurrentTime: TimeInterval {
        if isDragging, clock.duration > 0 {
            return dragProgress * clock.duration
        }
        return clock.currentTime
    }

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let clamped = min(max(displayedProgress, 0), 1)
                let trackHeight: CGFloat = isDragging ? 6.5 : 3.5

                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(isDragging ? 0.24 : 0.18))
                        .frame(height: trackHeight)
                        .blendMode(.plusLighter)

                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(isDragging ? 0.96 : 0.82))
                        .frame(width: max(trackHeight, width * CGFloat(clamped)), height: trackHeight)
                        .shadow(
                            color: Color.white.opacity(isDragging ? 0.42 : 0.12),
                            radius: isDragging ? 8 : 3,
                            x: 0,
                            y: 0
                        )
                        .blendMode(.plusLighter)
                }
                .frame(maxHeight: .infinity, alignment: .center)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($touching) { _, active, _ in active = true }
                        .onChanged { val in
                            let ratio = min(max(Double(val.location.x / width), 0), 1)
                            if !isDragging { dragGeneration = clock.playbackGeneration }
                            guard MusicPlaybackClock.acceptsPreview(dragGeneration, current: clock.playbackGeneration) else { return }
                            if !isDragging {
                                isDragging = true
                                lastDetentBucket = Int((ratio * 20).rounded())
                                KinoHaptics.shared.selection()
                            }
                            dragProgress = ratio
                            let bucket = Int((ratio * 20).rounded())
                            if bucket != lastDetentBucket {
                                lastDetentBucket = bucket
                                KinoHaptics.shared.soft()
                            }
                            if clock.duration > 0 {
                                clock.scrubbingTime = ratio * clock.duration
                            }
                        }
                        .onEnded { val in
                            guard isDragging, MusicPlaybackClock.acceptsPreview(dragGeneration, current: clock.playbackGeneration) else {
                                isDragging = false
                                return
                            }
                            let ratio = min(max(Double(val.location.x / width), 0), 1)
                            isDragging = false
                            clock.scrubbingTime = nil
                            KinoHaptics.shared.selection()
                            if clock.duration > 0 {
                                onSeek(ratio * clock.duration)
                            }
                        }
                )
                .animation(reduceMotion ? nil : KinoTheme.Motion.tap, value: isDragging)
            }
            .frame(height: 24)

            HStack {
                Text(Self.formatTime(displayedCurrentTime))
                    .scaleEffect(isDragging && !reduceMotion ? 1.05 : 1.0, anchor: .leading)
                Spacer()
                Text("-\(Self.formatTime(max(0, clock.duration - displayedCurrentTime)))")
                    .scaleEffect(isDragging && !reduceMotion ? 1.05 : 1.0, anchor: .trailing)
            }
            .font(.system(size: 11, weight: .medium, design: .monospaced).monospacedDigit())
            .foregroundStyle(Color.white.opacity(isDragging ? 0.96 : 0.74))
            .blendMode(.plusLighter)
            .animation(reduceMotion ? nil : KinoTheme.Motion.tap, value: isDragging)
        }
        .onChange(of: touching) { active in
            if !active && isDragging { isDragging = false; clock.scrubbingTime = nil }
        }
        .onDisappear {
            if isDragging { isDragging = false; clock.scrubbingTime = nil }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("播放进度")
        .accessibilityValue("\(Self.formatTime(displayedCurrentTime))，共 \(Self.formatTime(clock.duration))")
        .accessibilityAdjustableAction { direction in
            guard clock.duration > 0 else { return }
            switch direction {
            case .increment: onSeek(min(clock.duration, clock.currentTime + 10))
            case .decrement: onSeek(max(0, clock.currentTime - 10))
            @unknown default: break
            }
        }
    }

    private static func formatTime(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00" }
        let total = Int(seconds.rounded(.down))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}

// MARK: - Harmonized Dark Luminous 5-Button Transport Bar (Zero Harsh Grey Shadow)

struct LuminousCinemaTransportBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let playbackMode: MusicPlaybackMode
    let isPlaying: Bool
    let isBuffering: Bool
    var playSize: CGFloat = 62
    let onCycleMode: () -> Void
    let onPrevious: () -> Void
    let onTogglePlayPause: () -> Void
    let onNext: () -> Void
    let onQueue: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onCycleMode) {
                Image(systemName: playbackMode.sfSymbol)
                    .font(.system(size: 16.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.60))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.90))
            .blendMode(.plusLighter)
            .accessibilityLabel(playbackMode.displayName)

            Spacer(minLength: 4)

            Button(action: onPrevious) {
                Image(systemName: "backward.fill")
                    .font(.system(size: 24, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .frame(width: 48, height: 48)
                    .contentShape(Circle())
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.88))
            .accessibilityLabel("上一首")

            Spacer(minLength: 4)

            Button(action: onTogglePlayPause) {
                ZStack {
                    Circle()
                        .fill(Color(hex: 0xFAF8F4))
                        .overlay {
                            Circle()
                                .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.6)
                        }
                        .blendMode(.plusLighter)

                    if isBuffering {
                        ProgressView()
                            .tint(.black)
                            .scaleEffect(0.95)
                    } else {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: playSize * 0.37, weight: .semibold))
                            .foregroundStyle(Color(hex: 0x191819))
                            .offset(x: isPlaying ? 0 : 2)
                            .modifier(KinoSymbolReplaceTransition())
                            .animation(reduceMotion ? nil : KinoTheme.Motion.control, value: isPlaying)
                    }
                }
                .frame(width: playSize, height: playSize)
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.90))
            .accessibilityLabel(isPlaying ? "暂停" : "播放")

            Spacer(minLength: 4)

            Button(action: onNext) {
                Image(systemName: "forward.fill")
                    .font(.system(size: 24, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .frame(width: 48, height: 48)
                    .contentShape(Circle())
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.88))
            .accessibilityLabel("下一首")

            Spacer(minLength: 4)

            Button(action: onQueue) {
                Image(systemName: "list.bullet")
                    .font(.system(size: 16.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.60))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.90))
            .blendMode(.plusLighter)
            .accessibilityLabel("播放队列")
        }
    }
}

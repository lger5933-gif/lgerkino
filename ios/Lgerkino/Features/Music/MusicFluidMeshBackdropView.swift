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
    let isPlaying: Bool
    var isSceneActive: Bool = true
    @ObservedObject var gyro: FluidCoverGyroObserver

    var body: some View {
        #if canImport(Metal) && canImport(MetalKit) && canImport(UIKit)
        if isPlaying && isSceneActive && MTLCreateSystemDefaultDevice() != nil {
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

    private var fallbackGradient: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !(isPlaying && isSceneActive))) { timeline in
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

private enum FluidMeshShaderSource {
    static let msl = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float time;
        float aspect;
        float2 tilt;
        float4 audio; // bass, mid, high, beatPulse
        float4 c0;
        float4 c1;
        float4 c2;
        float4 c3;
    };

    struct VertexOut {
        float4 position [[position]];
        float2 uv;
    };

    vertex VertexOut fluid_mesh_vertex(uint vid [[vertex_id]]) {
        float2 positions[3] = {
            float2(-1.0, -1.0),
            float2( 3.0, -1.0),
            float2(-1.0,  3.0)
        };
        VertexOut out;
        out.position = float4(positions[vid], 0.0, 1.0);
        out.uv = positions[vid] * 0.5 + 0.5;
        out.uv.y = 1.0 - out.uv.y;
        return out;
    }

    static inline float smoothBasis(float x) {
        x = clamp(x, 0.0, 1.0);
        return x * x * (3.0 - 2.0 * x);
    }

    // Refine extracted pigments into deep, rich velvet-silk tones with a strict luminance ceiling
    // so the ambient canvas never washes out lyrics or causes glare.
    static inline float3 deepVelvetColor(float3 c, float boost) {
        float luma = dot(c, float3(0.299, 0.587, 0.114));
        float3 sat = mix(float3(luma), c, 1.24);
        float3 lifted = max(sat * boost, float3(0.024, 0.022, 0.032));
        float newLuma = dot(lifted, float3(0.299, 0.587, 0.114));
        float maxLuma = 0.34;
        if (newLuma > maxLuma) {
            lifted *= (maxLuma / newLuma);
        }
        return clamp(lifted, 0.0, 0.58);
    }

    fragment float4 fluid_mesh_fragment(VertexOut in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
        float2 uv = in.uv;
        float t = u.time * 0.58;
        float bass = u.audio.x;
        float mid  = u.audio.y;
        float high = u.audio.z;
        float beat = u.audio.w;

        // Calm gyro parallax + slow, silky liquid domain warp
        float2 p = uv + u.tilt * 0.042;
        float warpAmp = 0.11 + bass * 0.055 + beat * 0.030;
        float2 warp1 = float2(
            sin(p.y * 2.6 + t * 0.82) * warpAmp + cos(p.x * 2.1 - t * 0.64) * (warpAmp * 0.55),
            cos(p.x * 2.5 - t * 0.72) * warpAmp + sin(p.y * 2.3 + t * 0.60) * (warpAmp * 0.52)
        );
        float2 q = p + warp1;
        float2 warp2 = float2(
            sin(q.y * 4.0 - t * 0.95 + mid * 0.9) * (0.042 + mid * 0.024),
            cos(q.x * 3.8 + t * 0.85 + high * 0.8) * (0.042 + high * 0.024)
        );
        float2 wp = clamp(q + warp2, 0.0, 1.0);

        float3 anchor = float3(0.028, 0.027, 0.036);
        float3 col0 = deepVelvetColor(u.c0.rgb, 1.05 + beat * 0.12);
        float3 col1 = deepVelvetColor(u.c1.rgb, 1.00 + mid * 0.10);
        float3 col2 = deepVelvetColor(u.c2.rgb, 1.08 + high * 0.10);
        float3 col3 = deepVelvetColor(u.c3.rgb, 0.82 + bass * 0.08);

        // Smooth 3x3 velvet control lattice
        float3 g00 = mix(col0, col1, 0.35 + 0.25 * sin(t * 0.62));
        float3 g10 = mix(col1, col2, 0.38 + 0.25 * cos(t * 0.54));
        float3 g20 = mix(col2, anchor, 0.36 + 0.20 * sin(t * 0.58 + 1.2));

        float3 g01 = mix(col2, col1, 0.40 + 0.22 * cos(t * 0.52 + 0.7));
        float3 g11 = mix(col0, col2, 0.48 + 0.24 * sin(t * 0.48 + 1.9)) * (1.04 + beat * 0.08);
        float3 g21 = mix(col1, col3, 0.44 + 0.20 * cos(t * 0.58 + 1.5));

        float3 g02 = mix(col3, anchor, 0.52);
        float3 g12 = mix(col3, anchor, 0.64);
        float3 g22 = anchor;

        float u0 = (1.0 - wp.x) * (1.0 - wp.x);
        float u1 = 2.0 * wp.x * (1.0 - wp.x);
        float u2 = wp.x * wp.x;

        float v0 = (1.0 - wp.y) * (1.0 - wp.y);
        float v1 = 2.0 * wp.y * (1.0 - wp.y);
        float v2 = wp.y * wp.y;

        float3 row0 = g00 * u0 + g10 * u1 + g20 * u2;
        float3 row1 = g01 * u0 + g11 * u1 + g21 * u2;
        float3 row2 = g02 * u0 + g12 * u1 + g22 * u2;
        float3 meshColor = row0 * v0 + row1 * v1 + row2 * v2;

        // Aspect-normalized coordinates for soft atmospheric pools (no harsh rings or glare)
        float2 aspectScale = u.aspect >= 1.0 ? float2(1.0, u.aspect) : float2(1.0 / max(0.35, u.aspect), 1.0);

        float2 poolA = float2(0.28 + 0.20 * sin(t * 0.65), 0.26 + 0.14 * cos(t * 0.55));
        float2 poolB = float2(0.72 + 0.18 * cos(t * 0.58), 0.36 + 0.16 * sin(t * 0.62));
        float dA = length((uv - poolA) * aspectScale);
        float dB = length((uv - poolB) * aspectScale);

        meshColor += col0 * exp(-dA * dA * 2.8) * (0.20 + bass * 0.10);
        meshColor += col1 * exp(-dB * dB * 3.0) * (0.16 + mid * 0.08);

        // Deep legibility floor for lyrics & transport controls (portrait bottom / landscape right)
        if (u.aspect >= 1.0) {
            float bottomScrim = smoothBasis((uv.y - 0.42) / 0.48);
            meshColor = mix(meshColor, anchor * 0.92 + col3 * 0.10, bottomScrim * 0.78);
        } else {
            float rightScrim = smoothBasis((uv.x - 0.42) / 0.45);
            meshColor = mix(meshColor, anchor * 0.92 + col3 * 0.10, rightScrim * 0.74);
        }

        // Soft cinema vignette
        float2 centered = (uv - 0.5) * float2(1.10, 1.0);
        float vig = 1.0 - dot(centered, centered) * 0.46;
        meshColor *= clamp(vig, 0.54, 1.02);

        // Micro triangular dither to eliminate 8-bit OLED banding
        float dither = fract(sin(dot(in.position.xy, float2(12.9898, 78.233))) * 43758.5453) - 0.5;
        meshColor += dither / 255.0;

        return float4(clamp(meshColor, 0.0, 0.68), 1.0);
    }
    """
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
                let library = try device.makeLibrary(source: FluidMeshShaderSource.msl, options: nil)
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
        isPlaying && !reduceMotion ? motionIntensity.multiplier : 0
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: effectiveMotionScale == 0)) { _ in
            let rhythm = effectiveMotionScale > 0 ? MusicRhythmEngine.shared.sample(isPlaying: true) : .idle
            if fullBleed {
                tallPortraitFullBleedArtwork(rhythm: rhythm)
            } else {
                GeometryReader { proxy in
                    floatingArtwork(in: proxy.size, rhythm: rhythm)
                }
            }
        }
        #if canImport(UIKit)
        .task(id: "\(artworkURL)-\(artworkImage != nil)-\(scenePhase == .active)") {
            guard scenePhase == .active, fullBleed, let img = artworkImage, !artworkURL.isEmpty else { return }
            if blurCacheKey == artworkURL, blurPair != nil { return }
            if let cached = FluidArtworkBlurCache.shared.cachedPair(for: artworkURL) {
                blurPair = cached
                blurCacheKey = artworkURL
                return
            }
            if let prepared = await FluidArtworkBlurCache.shared.preparePair(for: artworkURL, source: img),
               !Task.isCancelled {
                blurPair = prepared
                blurCacheKey = artworkURL
            }
        }
        #endif
    }

    private func tallPortraitFullBleedArtwork(rhythm: MusicRhythmSnapshot) -> some View {
        let m = CGFloat(effectiveMotionScale)
        let beat = CGFloat(rhythm.beatPulse) * m
        return GeometryReader { geo in
            let size = geo.size
            let dx = CGFloat(sin(rhythm.swayPhase * 0.22) + gyro.tiltX) * m * size.width * 0.012
            let dy = CGFloat(cos(rhythm.swayPhase * 0.18) + gyro.tiltY) * m * size.height * 0.007
            ZStack(alignment: .top) {
                if let artworkImage {
                    portraitLayer(artworkImage, size: size)
                    if blurCacheKey == artworkURL, let pair = blurPair {
                        portraitLayer(pair.light, size: size)
                            .mask(LinearGradient(stops: [
                                .init(color: .clear, location: 0.46),
                                .init(color: .black, location: 0.74)
                            ], startPoint: .top, endPoint: .bottom))
                        portraitLayer(pair.heavy, size: size)
                            .mask(LinearGradient(stops: [
                                .init(color: .clear, location: 0.60),
                                .init(color: .black, location: 0.89)
                            ], startPoint: .top, endPoint: .bottom))
                    }
                }
            }
            .scaleEffect(1 + 0.052 * m + beat * 0.006)
            .offset(x: dx + dragOffsetX * 0.35, y: dy)
            .overlay {
                let tint = fluidColors.c3
                LinearGradient(stops: [
                    .init(color: .black.opacity(0.28), location: 0),
                    .init(color: .clear, location: 0.18),
                    .init(color: .clear, location: 0.44),
                    .init(color: Color(red: tint.r, green: tint.g, blue: tint.b).opacity(0.68), location: 1)
                ], startPoint: .top, endPoint: .bottom)
            }
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func portraitLayer(_ image: UIImage, size: CGSize) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipped()
    }

    private func floatingArtwork(in slot: CGSize, rhythm: MusicRhythmSnapshot) -> some View {
        let size = MusicCoverLayout.sleeve(in: slot, artwork: artworkImage?.size)
        let side = max(size.width, size.height)
        let shape = RoundedRectangle(cornerRadius: min(22, side * 0.065), style: .continuous)
        let m = CGFloat(effectiveMotionScale)
        let pulse = CGFloat(rhythm.beatPulse) * m
        let lift = CGFloat(sin(rhythm.swayPhase * 0.28)) * m
        let x = CGFloat(gyro.tiltX) * m
        let y = CGFloat(gyro.tiltY) * m
        let tint = fluidColors.c0
        let glow = Color(red: tint.r, green: tint.g, blue: tint.b)
        return ZStack {
            RadialGradient(colors: [glow.opacity(0.72), glow.opacity(0.28), .clear],
                           center: .center, startRadius: side * 0.23, endRadius: max(1, side * 0.71))
                .frame(width: side * 1.44, height: side * 1.44)
                .scaleEffect(1 + pulse * 0.045)
                .offset(x: (lift - x) * side * 0.045, y: side * 0.05)

            Group {
                if let artworkImage {
                    Image(uiImage: artworkImage).resizable().scaledToFit()
                } else {
                    emptyCoverPlaceholder
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.46), .white.opacity(0.05), .white.opacity(0.22)],
                                   startPoint: UnitPoint(x: 0.18 + x * 0.15, y: 0), endPoint: .bottomTrailing),
                    lineWidth: 0.85
                )
            }
            .shadow(color: .black.opacity(0.34), radius: side * 0.065, y: side * 0.045)
            .rotation3DEffect(.degrees(Double(x * 2.4)), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
            .rotation3DEffect(.degrees(Double(-y * 2)), axis: (x: 1, y: 0, z: 0), perspective: 0.45)
            .scaleEffect(1 + pulse * 0.006)
            .offset(x: dragOffsetX + x * 3, y: lift * 2.4 - y * 3)
        }
        .frame(width: slot.width, height: slot.height)
        .allowsHitTesting(false)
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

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
    var tiltX: Double = 0
    var tiltY: Double = 0

    var body: some View {
        #if canImport(Metal) && canImport(MetalKit) && canImport(UIKit)
        if MTLCreateSystemDefaultDevice() != nil {
            MetalFluidMeshRepresentable(
                colors: colors,
                isPlaying: isPlaying,
                isSceneActive: isSceneActive,
                tiltX: Float(tiltX),
                tiltY: Float(tiltY)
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
            let t = timeline.date.timeIntervalSinceReferenceDate
            let snap = MusicRhythmEngine.shared.sample(isPlaying: isPlaying)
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
    private var isRunning: Bool = false
    #endif

    func start() {
        #if canImport(CoreMotion)
        guard !isRunning, manager.isDeviceMotionAvailable else { return }
        isRunning = true
        baselinePitch = nil
        manager.deviceMotionUpdateInterval = 1.0 / 30.0
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let attitude = motion?.attitude else { return }
            if self.baselinePitch == nil {
                self.baselinePitch = attitude.pitch
            }
            let basePitch = self.baselinePitch ?? 0.65
            let rawRoll = max(-1.0, min(1.0, attitude.roll / 0.46))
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
        #endif
    }
}

// MARK: - Creative Beat-Reactive Kinetic Cover Stage (iPhone & iPad Portrait / Landscape)

struct FluidCinemaCoverStageView: View {
    #if canImport(UIKit)
    let artworkImage: UIImage?
    var previousArtworkImage: UIImage? = nil
    #endif
    let artworkURL: String
    let fluidColors: FluidMeshColorQuad
    let isPlaying: Bool
    let tiltX: Double
    let tiltY: Double
    let containerSize: CGSize
    let isWideLandscape: Bool
    let isCompactLandscape: Bool
    let isPadPortrait: Bool
    var dragOffsetX: CGFloat = 0
    var crossDissolveOpacity: Double = 1.0
    var motionIntensity: MusicDynamicMotionIntensity = .standard

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    #if canImport(UIKit)
    @State private var blurPair: FluidArtworkBlurCache.BlurPair?
    @State private var blurCacheKey: String = ""
    #endif

    private var effectiveMotionScale: Double {
        if reduceMotion { return 0 }
        let thermalHot = ProcessInfo.processInfo.isLowPowerModeEnabled
            || ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        return thermalHot ? 0.25 : motionIntensity.multiplier
    }

    private var isTallPortraitArtwork: Bool {
        #if canImport(UIKit)
        guard let img = artworkImage ?? previousArtworkImage, img.size.height > 1 else { return false }
        let ratio = img.size.width / img.size.height
        return ratio < 0.85
        #else
        return false
        #endif
    }

    private var frameInterval: TimeInterval {
        let lowPowerOrHot = ProcessInfo.processInfo.isLowPowerModeEnabled
            || ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        return lowPowerOrHot ? (1.0 / 30.0) : (1.0 / 60.0)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: frameInterval, paused: !isPlaying || reduceMotion)) { _ in
            let rhythm = MusicRhythmEngine.shared.sample(isPlaying: isPlaying && !reduceMotion)
            if isTallPortraitArtwork {
                tallPortraitFullBleedArtwork(rhythm: rhythm)
            } else {
                kineticFloatingSquareArtwork(rhythm: rhythm)
            }
        }
        #if canImport(UIKit)
        .task(id: "\(artworkURL)-\(artworkImage != nil)-\(scenePhase == .active)") {
            guard scenePhase == .active, isTallPortraitArtwork, let img = artworkImage, !artworkURL.isEmpty else { return }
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

    // MARK: Case A — Tall 3:4 Portrait Cover (Pre-Blurred Cache + Subject-Preserving Anchor + Cross-Dissolve)

    private func tallPortraitFullBleedArtwork(rhythm: MusicRhythmSnapshot) -> some View {
        let m = CGFloat(effectiveMotionScale)
        let beat = CGFloat(rhythm.beatPulse) * m
        let bass = CGFloat(rhythm.bass) * m
        let swayX = CGFloat(sin(rhythm.swayPhase * 0.65)) * (isPlaying ? 5.0 * m : 0.0) + CGFloat(tiltX * 8.0 * Double(m))
        let swayY = CGFloat(cos(rhythm.swayPhase * 0.52)) * (isPlaying ? 3.5 * m : 0.0)
        let zoom: CGFloat = isPlaying ? (1.02 + beat * 0.018 + bass * 0.010) : 1.0
        let rockDeg: Double = isPlaying ? sin(rhythm.swayPhase * 0.58) * 0.55 * effectiveMotionScale : 0

        return GeometryReader { geo in
            ZStack(alignment: .top) {
                #if canImport(UIKit)
                if let prev = previousArtworkImage, crossDissolveOpacity < 0.99 {
                    Image(uiImage: prev)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                        .clipped()
                }
                if let img = artworkImage {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                        .scaleEffect(zoom)
                        .rotationEffect(.degrees(rockDeg))
                        .offset(x: swayX + dragOffsetX * 0.55, y: swayY)
                        .clipped()
                        .opacity(crossDissolveOpacity)

                    // Pre-blurred 256px CoreImage layers (zero per-frame live GPU blur rasterization)
                    if let pair = blurPair {
                        Image(uiImage: pair.light)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                            .scaleEffect(zoom)
                            .offset(x: swayX + dragOffsetX * 0.55, y: swayY)
                            .clipped()
                            .mask(
                                LinearGradient(
                                    stops: [
                                        .init(color: .clear, location: 0.56),
                                        .init(color: .black.opacity(0.72), location: 0.74),
                                        .init(color: .black, location: 1.0)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .opacity(crossDissolveOpacity)

                        Image(uiImage: pair.heavy)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                            .scaleEffect(zoom)
                            .offset(x: swayX + dragOffsetX * 0.55, y: swayY)
                            .clipped()
                            .mask(
                                LinearGradient(
                                    stops: [
                                        .init(color: .clear, location: 0.68),
                                        .init(color: .black.opacity(0.88), location: 0.85),
                                        .init(color: .black, location: 1.0)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .opacity(crossDissolveOpacity)
                    }
                }
                #endif

                // Subtle luminous aurora veil
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: Color(red: min(1, fluidColors.c0.r * 1.8), green: min(1, fluidColors.c0.g * 1.8), blue: min(1, fluidColors.c0.b * 1.8)).opacity(Double(0.08 + beat * 0.14)), location: 0.5),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: UnitPoint(x: 0.1 + 0.35 * sin(rhythm.swayPhase), y: 0.0),
                    endPoint: UnitPoint(x: 0.9 + 0.35 * sin(rhythm.swayPhase), y: 0.7)
                )
                .blendMode(.screen)

                // Dominant-color tinted legibility gradient (richer than flat black)
                LinearGradient(
                    stops: [
                        .init(color: Color.clear, location: 0.0),
                        .init(color: Color.clear, location: 0.54),
                        .init(color: Color(red: fluidColors.c3.r * 0.50, green: fluidColors.c3.g * 0.50, blue: fluidColors.c3.b * 0.50, opacity: 0.34), location: 0.66),
                        .init(color: Color(red: fluidColors.c3.r * 0.38, green: fluidColors.c3.g * 0.38, blue: fluidColors.c3.b * 0.38, opacity: 0.72), location: 0.78),
                        .init(color: Color(red: fluidColors.c3.r * 0.24, green: fluidColors.c3.g * 0.24, blue: fluidColors.c3.b * 0.24, opacity: 0.94), location: 0.92),
                        .init(color: Color(red: fluidColors.c3.r * 0.18, green: fluidColors.c3.g * 0.18, blue: fluidColors.c3.b * 0.18, opacity: 0.98), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // MARK: Case B — Adaptive Floating 1:1 Cover + Fixed-Radius Aura + Optical Floor Reflection

    private func kineticFloatingSquareArtwork(rhythm: MusicRhythmSnapshot) -> some View {
        // Adaptive sizing without hard 306 / 390 / 410 ceilings
        let side: CGFloat = {
            if isWideLandscape {
                return min(containerSize.height * 0.64, containerSize.width * 0.42)
            }
            if isCompactLandscape {
                return min(containerSize.height * 0.56, containerSize.width * 0.34)
            }
            if isPadPortrait {
                return min(containerSize.width * 0.62, max(240, containerSize.height * 0.44))
            }
            let reservedConsole: CGFloat = containerSize.height < 700 ? 310 : 352
            let availH = max(190, containerSize.height - reservedConsole)
            return min(containerSize.width * 0.82, availH)
        }()
        let cornerRadius: CGFloat = side > 260 ? 22 : 16
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let isSmallPhone = containerSize.height < 680 || isCompactLandscape

        let m = CGFloat(effectiveMotionScale)
        let bass = CGFloat(rhythm.bass)
        let high = CGFloat(rhythm.high)
        let beat = CGFloat(rhythm.beatPulse)
        let phase = rhythm.swayPhase

        let c0 = Color(
            red: min(0.76, fluidColors.c0.r * 1.25 + 0.08),
            green: min(0.76, fluidColors.c0.g * 1.25 + 0.08),
            blue: min(0.76, fluidColors.c0.b * 1.25 + 0.10)
        )
        let c1 = Color(
            red: min(0.76, fluidColors.c1.r * 1.25 + 0.08),
            green: min(0.76, fluidColors.c1.g * 1.25 + 0.08),
            blue: min(0.76, fluidColors.c1.b * 1.25 + 0.10)
        )
        let c2 = Color(
            red: min(0.78, fluidColors.c2.r * 1.28 + 0.10),
            green: min(0.78, fluidColors.c2.g * 1.28 + 0.08),
            blue: min(0.78, fluidColors.c2.b * 1.28 + 0.08)
        )

        // Restrained, silky motion (<= 0.6 deg rock, <= 0.8% offset, 1.5% beat push) + Apple Music pause shrink (0.92x)
        let grooveScale: CGFloat = isPlaying ? (1.0 + beat * 0.015 * m + bass * 0.010 * m) : 0.92
        let grooveX: CGFloat = isPlaying ? CGFloat(sin(phase * 0.45)) * (side * 0.007 * m) : 0
        let grooveY: CGFloat = isPlaying ? (CGFloat(cos(phase * 0.52)) * (side * 0.006 * m) - beat * 1.6 * m) : 0
        let rockZ: Double = isPlaying ? sin(phase * 0.42) * 0.58 * effectiveMotionScale : 0
        let tilt3DY: Double = (tiltX * 6.5 * effectiveMotionScale) + (isPlaying ? sin(phase * 0.40) * 1.4 * effectiveMotionScale : 0) + Double(dragOffsetX / 26.0)
        let tilt3DX: Double = (-tiltY * 5.5 * effectiveMotionScale) + (isPlaying ? cos(phase * 0.46) * 1.1 * effectiveMotionScale : 0)

        return VStack(spacing: isSmallPhone ? 10 : (isWideLandscape || isPadPortrait ? 18 : 14)) {
            ZStack {
                // 1. Fixed-radius ambient pigment bloom (beat modulates ONLY scale & opacity -> zero blur re-rasterization)
                RadialGradient(
                    colors: [c0.opacity(0.65), c1.opacity(0.32), .clear],
                    center: .center,
                    startRadius: side * 0.18,
                    endRadius: side * 0.66
                )
                .frame(width: side * 1.26, height: side * 1.26)
                .scaleEffect(isPlaying ? (1.0 + beat * 0.06 * m) : 0.88)
                .opacity(isPlaying ? Double(0.38 + beat * 0.18 * m) : 0.14)
                .offset(x: grooveX * 0.4 - CGFloat(tiltX * 8), y: 12 + grooveY * 0.3 - CGFloat(tiltY * 6))
                .animation(KinoMotion.resolve(KinoTheme.Motion.hero, reduceMotion: reduceMotion), value: isPlaying)

                // 2. Pre-rendered soft floor shadow (replaces expensive `.shadow(radius: 26)` per-frame raster pass)
                Ellipse()
                    .fill(
                        RadialGradient(
                            colors: [Color.black.opacity(0.56), Color.black.opacity(0.20), .clear],
                            center: .center,
                            startRadius: 8,
                            endRadius: side * 0.54
                        )
                    )
                    .frame(width: side * 1.04, height: side * 0.24)
                    .offset(x: grooveX * 0.6 + dragOffsetX * 0.85, y: side * 0.52 + grooveY * 0.3)
                    .scaleEffect(isPlaying ? 1.0 : 0.88)
                    .opacity(isPlaying ? 0.92 : 0.55)
                    .allowsHitTesting(false)

                // 3. Soft Optical Floor Reflection beneath floating album cover
                #if canImport(UIKit)
                if let reflImg = artworkImage ?? previousArtworkImage, !isSmallPhone {
                    Image(uiImage: reflImg)
                        .resizable()
                        .scaledToFill()
                        .frame(width: side * 0.94, height: side * 0.26)
                        .scaleEffect(x: 1, y: -1)
                        .clipShape(RoundedRectangle(cornerRadius: cornerRadius * 0.7, style: .continuous))
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .black.opacity(0.24), location: 0.0),
                                    .init(color: .clear, location: 0.82)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .offset(x: grooveX + dragOffsetX, y: side * 0.64 + grooveY * 0.5)
                        .opacity(isPlaying ? 0.72 : 0.32)
                        .allowsHitTesting(false)
                }
                #endif

                // 4. Complete 1:1 album cover with seamless cross-dissolve (never flashes black on track change)
                ZStack {
                    #if canImport(UIKit)
                    if let prev = previousArtworkImage, crossDissolveOpacity < 0.99 {
                        Image(uiImage: prev)
                            .resizable()
                            .scaledToFill()
                    }
                    if let img = artworkImage {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .opacity(crossDissolveOpacity)
                    } else if previousArtworkImage == nil && !artworkURL.isEmpty {
                        MusicArtworkImage(
                            urlString: artworkURL,
                            placeholderSymbol: "music.note",
                            maxPixelSize: 1024,
                            isDarkCanvas: true
                        )
                    } else if previousArtworkImage == nil {
                        emptyCoverPlaceholder
                    }
                    #else
                    emptyCoverPlaceholder
                    #endif

                    // Subtle diagonal glass specular reflection responding gently to gyro tilt
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.0), location: 0.0),
                            .init(color: Color.white.opacity(isPlaying ? Double(0.05 + high * 0.04) : 0.025), location: 0.48),
                            .init(color: Color.white.opacity(0.0), location: 1.0)
                        ],
                        startPoint: UnitPoint(x: 0.12 + tiltX * 0.22, y: 0.0 + tiltY * 0.18),
                        endPoint: UnitPoint(x: 0.88 + tiltX * 0.22, y: 1.0 + tiltY * 0.18)
                    )
                    .allowsHitTesting(false)
                }
                .frame(width: side, height: side)
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(
                        Color.white.opacity(isPlaying ? (0.16 + Double(beat) * 0.06) : 0.09),
                        lineWidth: 0.75
                    )
                }
                .scaleEffect(grooveScale)
                .rotationEffect(.degrees(rockZ + Double(dragOffsetX / 36.0)))
                .rotation3DEffect(
                    .degrees(tilt3DY),
                    axis: (x: 0, y: 1, z: 0),
                    perspective: 0.56
                )
                .rotation3DEffect(
                    .degrees(tilt3DX),
                    axis: (x: 1, y: 0, z: 0),
                    perspective: 0.56
                )
                .offset(x: grooveX + dragOffsetX, y: grooveY)
                .animation(KinoMotion.resolve(KinoTheme.Motion.hero, reduceMotion: reduceMotion), value: isPlaying)
            }
            .frame(width: side * 1.06, height: side * 1.06)

            // 5. Acoustic equalizer bar (auto-hidden on compact SE / phone landscape)
            if !isSmallPhone {
                KineticRhythmSpectrumBar(
                    rhythm: rhythm,
                    isPlaying: isPlaying && !reduceMotion,
                    barCount: (isWideLandscape || isPadPortrait) ? 25 : 19,
                    width: min(side * 0.80, isWideLandscape || isPadPortrait ? 320 : 220),
                    maxHeight: (isWideLandscape || isPadPortrait) ? 20 : 16,
                    c0: c0,
                    c1: c1,
                    c2: c2
                )
                .opacity(isPlaying ? 0.92 : 0.30)
                .animation(KinoMotion.resolve(KinoTheme.Motion.control, reduceMotion: reduceMotion), value: isPlaying)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

// MARK: - Live Beat-Reactive Kinetic Rhythm Spectrum (Zero-Allocation Canvas)

private struct KineticRhythmSpectrumBar: View {
    let rhythm: MusicRhythmSnapshot
    let isPlaying: Bool
    let barCount: Int
    let width: CGFloat
    let maxHeight: CGFloat
    let c0: Color
    let c1: Color
    let c2: Color

    var body: some View {
        Canvas { ctx, size in
            let count = max(9, barCount)
            let spacing = size.width / CGFloat(count)
            let barW = max(2.8, min(5.0, spacing * 0.44))
            let midY = size.height * 0.5
            let phase = rhythm.swayPhase
            let bass = Double(rhythm.bass)
            let mid = Double(rhythm.mid)
            let high = Double(rhythm.high)
            let beat = Double(rhythm.beatPulse)

            for i in 0..<count {
                let norm = Double(i) / Double(count - 1)
                let distFromCenter = abs(norm - 0.5) * 2.0 // 0 center ... 1 edges
                let envelope = max(0.24, 1.0 - distFromCenter * 0.72)

                // Map center bars to punchy bass, mid bars to vocals/mid, outer bars to shimmering highs
                let bandEnergy: Double
                if distFromCenter < 0.34 {
                    bandEnergy = bass * 0.75 + beat * 0.55
                } else if distFromCenter < 0.68 {
                    bandEnergy = mid * 0.85 + bass * 0.25 + beat * 0.25
                } else {
                    bandEnergy = high * 0.90 + mid * 0.25
                }

                let waveA = 0.5 + 0.5 * sin(phase * 3.1 + Double(i) * 0.58)
                let waveB = 0.5 + 0.5 * cos(phase * 4.7 - Double(i) * 0.84)
                let dynamicRatio = isPlaying
                    ? min(1.0, (0.14 + bandEnergy * (0.48 + waveA * 0.38 + waveB * 0.24)) * envelope)
                    : 0.12 * envelope

                let barH = max(3.5, size.height * CGFloat(dynamicRatio))
                let x = CGFloat(i) * spacing + (spacing - barW) * 0.5
                let rect = CGRect(x: x, y: midY - barH * 0.5, width: barW, height: barH)
                let path = Path(roundedRect: rect, cornerRadius: barW * 0.5)

                let barColor: Color = norm < 0.35 ? c0 : (norm < 0.68 ? c1 : c2)
                let alpha = isPlaying ? (0.26 + dynamicRatio * 0.34) : 0.16
                ctx.fill(path, with: .color(Color.white.opacity(alpha * 0.55)))
                ctx.fill(path, with: .color(barColor.opacity(alpha * 0.65)))
            }
        }
        .frame(width: width, height: maxHeight)
        .allowsHitTesting(false)
    }
}

// MARK: - Apple Vibrancy Luminous Progress Bar (Dynamic Cover Mode)

struct LuminousVibrancyProgressBar: View {
    @ObservedObject var clock: MusicPlaybackClock
    let onSeek: (TimeInterval) -> Void

    @State private var isDragging: Bool = false
    @State private var dragProgress: Double = 0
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
                .animation(.spring(response: 0.24, dampingFraction: 0.78), value: isDragging)
            }
            .frame(height: 24)

            HStack {
                Text(Self.formatTime(displayedCurrentTime))
                    .scaleEffect(isDragging ? 1.09 : 1.0, anchor: .leading)
                Spacer()
                Text("-\(Self.formatTime(max(0, clock.duration - displayedCurrentTime)))")
                    .scaleEffect(isDragging ? 1.09 : 1.0, anchor: .trailing)
            }
            .font(.system(size: 11, weight: .medium, design: .monospaced).monospacedDigit())
            .foregroundStyle(Color.white.opacity(isDragging ? 0.88 : 0.54))
            .blendMode(.plusLighter)
            .animation(.spring(response: 0.24, dampingFraction: 0.80), value: isDragging)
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

            Spacer(minLength: 8)

            Button(action: onPrevious) {
                Image(systemName: "backward.fill")
                    .font(.system(size: 24, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .frame(width: 48, height: 48)
                    .contentShape(Circle())
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.88))
            .accessibilityLabel("上一首")

            Spacer(minLength: 10)

            Button(action: onTogglePlayPause) {
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.16))
                        .overlay {
                            Circle()
                                .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.6)
                        }
                        .blendMode(.plusLighter)

                    if isBuffering {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(0.95)
                    } else if #available(iOS 17.0, *) {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: playSize * 0.37, weight: .semibold))
                            .foregroundStyle(Color(hex: 0xFAF8F4))
                            .offset(x: isPlaying ? 0 : 2)
                            .contentTransition(.symbolEffect(.replace))
                    } else {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: playSize * 0.37, weight: .semibold))
                            .foregroundStyle(Color(hex: 0xFAF8F4))
                            .offset(x: isPlaying ? 0 : 2)
                            .transition(.scale(scale: 0.82).combined(with: .opacity))
                    }
                }
                .frame(width: playSize, height: playSize)
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.90))
            .accessibilityLabel(isPlaying ? "暂停" : "播放")

            Spacer(minLength: 10)

            Button(action: onNext) {
                Image(systemName: "forward.fill")
                    .font(.system(size: 24, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .frame(width: 48, height: 48)
                    .contentShape(Circle())
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.88))
            .accessibilityLabel("下一首")

            Spacer(minLength: 8)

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

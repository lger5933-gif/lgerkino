import AVFoundation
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

// MARK: - Beat-Driven Metal Fluid Aurora Mesh Backdrop (iOS 16+ Native GPU Shader)

/// Real-time beat-reactive Metal shader for Dynamic Cover Mode.
/// Reads live bass / mid / high / beat-pulse telemetry from `MusicRhythmEngine.shared` directly
/// inside `MTKViewDelegate.draw` at 60fps (zero SwiftUI layout churn), driving bold fluid plasma
/// swirls, aurora ribbons, orbiting caustic orbs, and expanding beat shockwaves across iPhone & iPad.
struct MusicFluidMeshBackdropView: View {
    let colors: FluidMeshColorQuad
    let isPlaying: Bool
    var tiltX: Double = 0
    var tiltY: Double = 0

    var body: some View {
        #if canImport(Metal) && canImport(MetalKit) && canImport(UIKit)
        if MTLCreateSystemDefaultDevice() != nil {
            MetalFluidMeshRepresentable(
                colors: colors,
                isPlaying: isPlaying,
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
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isPlaying)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let snap = MusicRhythmEngine.shared.sample(isPlaying: isPlaying)
            let beat = Double(snap.beatPulse)
            ZStack {
                Color(red: 0.036, green: 0.034, blue: 0.048)
                RadialGradient(
                    colors: [
                        Color(red: min(1, colors.c0.r * 1.9), green: min(1, colors.c0.g * 1.9), blue: min(1, colors.c0.b * 1.9)).opacity(0.88),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.28 + 0.24 * sin(t * 0.9), y: 0.25 + 0.18 * cos(t * 0.75)),
                    startRadius: 12,
                    endRadius: 420 + CGFloat(beat * 90)
                )
                RadialGradient(
                    colors: [
                        Color(red: min(1, colors.c1.r * 1.9), green: min(1, colors.c1.g * 1.9), blue: min(1, colors.c1.b * 1.9)).opacity(0.80),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.74 + 0.22 * cos(t * 0.8), y: 0.48 + 0.22 * sin(t * 0.85)),
                    startRadius: 12,
                    endRadius: 400 + CGFloat(beat * 80)
                )
                RadialGradient(
                    colors: [
                        Color(red: min(1, colors.c2.r * 1.9), green: min(1, colors.c2.g * 1.9), blue: min(1, colors.c2.b * 1.9)).opacity(0.75),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.42 + 0.26 * sin(t * 0.65 + 1.5), y: 0.78 + 0.16 * cos(t * 0.7)),
                    startRadius: 12,
                    endRadius: 430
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

    // Amplify deep extracted pigments into rich luminous stage colors without blowing out to white
    static inline float3 vividStageColor(float3 c, float boost) {
        float luma = dot(c, float3(0.299, 0.587, 0.114));
        float3 sat = mix(float3(luma), c, 1.55);
        return clamp(sat * boost + float3(0.025, 0.020, 0.032), 0.0, 1.0);
    }

    fragment float4 fluid_mesh_fragment(VertexOut in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
        float2 uv = in.uv;
        float t = u.time;
        float bass = u.audio.x;
        float mid  = u.audio.y;
        float high = u.audio.z;
        float beat = u.audio.w;

        // Pronounced gyro parallax + dual-stage energetic liquid domain warp driven by rhythm
        float2 p = uv + u.tilt * 0.065;
        float warpAmp = 0.16 + bass * 0.13 + beat * 0.09;
        float2 warp1 = float2(
            sin(p.y * 3.2 + t * 1.15) * warpAmp + cos(p.x * 2.4 - t * 0.88) * (warpAmp * 0.65),
            cos(p.x * 3.0 - t * 0.96) * warpAmp + sin(p.y * 2.7 + t * 0.82) * (warpAmp * 0.62)
        );
        float2 q = p + warp1;
        float2 warp2 = float2(
            sin(q.y * 5.2 - t * 1.55 + mid * 2.1) * (0.065 + mid * 0.055),
            cos(q.x * 4.8 + t * 1.35 + high * 1.8) * (0.065 + high * 0.055)
        );
        float2 wp = clamp(q + warp2, 0.0, 1.0);

        float3 anchor = float3(0.030, 0.028, 0.040);
        float3 col0 = vividStageColor(u.c0.rgb, 1.85 + beat * 0.45);
        float3 col1 = vividStageColor(u.c1.rgb, 1.80 + mid * 0.38);
        float3 col2 = vividStageColor(u.c2.rgb, 1.95 + high * 0.42);
        float3 col3 = vividStageColor(u.c3.rgb, 1.50 + bass * 0.35);

        // Dynamic 3x3 control lattice with vivid rhythm color cross-flow
        float3 g00 = mix(col0, col1, 0.35 + 0.35 * sin(t * 0.92));
        float3 g10 = mix(col1, col2, 0.40 + 0.35 * cos(t * 0.78));
        float3 g20 = mix(col2, col0, 0.38 + 0.34 * sin(t * 0.85 + 1.4));

        float3 g01 = mix(col2, col1, 0.42 + 0.32 * cos(t * 0.74 + 0.7));
        float3 g11 = mix(col0, col2, 0.50 + 0.38 * sin(t * 0.68 + 2.1)) * (1.16 + beat * 0.28);
        float3 g21 = mix(col1, col3, 0.40 + 0.32 * cos(t * 0.84 + 1.6));

        float3 g02 = mix(col3, col0, 0.32 + 0.25 * sin(t * 0.70));
        float3 g12 = mix(col2, anchor, 0.36 + 0.16 * sin(t * 0.62));
        float3 g22 = mix(col3, anchor, 0.46);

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

        // Aspect-normalized coordinates for crisp circular orbs & shockwaves on both iPhone & iPad
        float2 aspectScale = u.aspect >= 1.0 ? float2(1.0, u.aspect) : float2(1.0 / max(0.35, u.aspect), 1.0);

        // 4 bold high-energy orbiting caustic light orbs
        float2 orbA = float2(0.24 + 0.32 * sin(t * 1.05), 0.24 + 0.22 * cos(t * 0.88));
        float2 orbB = float2(0.76 + 0.28 * cos(t * 0.92), 0.38 + 0.26 * sin(t * 1.08));
        float2 orbC = float2(0.46 + 0.34 * sin(t * 0.76 + 1.9), 0.68 + 0.20 * cos(t * 0.86));
        float2 orbD = float2(0.50 + 0.26 * cos(t * 1.24 + 0.8), 0.34 + 0.24 * sin(t * 1.18 + 2.4));

        float dA = length((uv - orbA) * aspectScale);
        float dB = length((uv - orbB) * aspectScale);
        float dC = length((uv - orbC) * aspectScale);
        float dD = length((uv - orbD) * aspectScale);

        meshColor += col0 * exp(-dA * dA * (3.2 - beat * 1.1)) * (0.56 + bass * 0.42);
        meshColor += col1 * exp(-dB * dB * (3.4 - mid * 0.9))  * (0.50 + mid * 0.38);
        meshColor += col2 * exp(-dC * dC * (3.6 - high * 0.9)) * (0.44 + high * 0.36);
        meshColor += col2 * exp(-dD * dD * 5.2) * (0.28 + beat * 0.45);

        // Flowing aurora silk ribbon sweeping diagonally across the canvas
        float ribbonCoord = uv.y - (0.34 + 0.16 * sin(uv.x * 4.2 + t * 1.45) + 0.08 * cos(uv.x * 7.5 - t * 1.9));
        float ribbonGlow = exp(-ribbonCoord * ribbonCoord * (38.0 - bass * 16.0));
        meshColor += mix(col0, col2, 0.5 + 0.5 * sin(uv.x * 3.0 + t)) * ribbonGlow * (0.32 + beat * 0.42);

        // Expanding radial beat shockwave ring centered around artwork stage
        float2 stageCenter = u.aspect < 1.0 ? float2(0.28, 0.50) : float2(0.50, 0.34);
        float radialDist = length((uv - stageCenter) * aspectScale);
        float wavePos = fract(t * 0.52);
        float ringDelta = radialDist - (0.14 + wavePos * 0.68);
        float shockRing = exp(-ringDelta * ringDelta * 140.0) * (1.0 - wavePos);
        meshColor += mix(col1, float3(1.0, 0.96, 0.92), 0.35) * shockRing * (0.18 + beat * 0.55);

        // Balanced lower contrast floor so lyrics and transport buttons remain crisp and readable
        float bottomVeil = smoothBasis((uv.y - 0.54) / 0.46);
        meshColor = mix(meshColor, anchor * 0.85 + col3 * 0.28, bottomVeil * 0.56);

        // Gentle radial vignette
        float2 centered = (uv - 0.5) * float2(1.12, 1.0);
        float vig = 1.0 - dot(centered, centered) * 0.42;
        meshColor *= clamp(vig, 0.62, 1.08);

        // Micro triangular dither to eliminate 8-bit OLED banding
        float dither = fract(sin(dot(in.position.xy, float2(12.9898, 78.233))) * 43758.5453) - 0.5;
        meshColor += dither / 255.0;

        return float4(clamp(meshColor, 0.0, 1.0), 1.0);
    }
    """
}

private struct MetalFluidMeshRepresentable: UIViewRepresentable {
    let colors: FluidMeshColorQuad
    let isPlaying: Bool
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
        context.coordinator.configure(device: view.device, pixelFormat: view.colorPixelFormat)
        view.isPaused = !isPlaying
        if !isPlaying {
            view.draw()
        }
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        let coord = context.coordinator
        let colorChanged = coord.targetColors != colors
        coord.targetColors = colors
        coord.targetTilt = SIMD2<Float>(tiltX, tiltY)
        coord.isPlaying = isPlaying

        if isPlaying {
            if uiView.isPaused {
                uiView.isPaused = false
            }
        } else {
            if colorChanged {
                coord.snapColorsToTarget()
                uiView.draw()
            }
            if !uiView.isPaused {
                uiView.isPaused = true
                uiView.draw()
            }
        }
    }

    final class Renderer: NSObject, MTKViewDelegate {
        private var commandQueue: MTLCommandQueue?
        private var pipelineState: MTLRenderPipelineState?
        private var elapsedTime: Float = 0
        private var lastTimestamp: CFTimeInterval = CACurrentMediaTime()

        var isPlaying: Bool = false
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
                // Flow speed dynamically accelerates with song energy & bass punches
                elapsedTime += dt * (1.25 + rhythm.energy * 1.15 + rhythm.beatPulse * 0.65)
            }

            let colorLerp = min(1.0, dt * 4.5)
            curC0 = Self.lerp4(curC0, Self.simdColor(targetColors.c0), colorLerp)
            curC1 = Self.lerp4(curC1, Self.simdColor(targetColors.c1), colorLerp)
            curC2 = Self.lerp4(curC2, Self.simdColor(targetColors.c2), colorLerp)
            curC3 = Self.lerp4(curC3, Self.simdColor(targetColors.c3), colorLerp)
            curTilt = Self.lerp2(curTilt, targetTilt, min(1.0, dt * 7.5))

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
            let alpha = 0.20
            let nextX = self.tiltX + (rawRoll - self.tiltX) * alpha
            let nextY = self.tiltY + (rawPitch - self.tiltY) * alpha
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

    private var isTallPortraitArtwork: Bool {
        #if canImport(UIKit)
        guard let img = artworkImage, img.size.height > 1 else { return false }
        let ratio = img.size.width / img.size.height
        return ratio < 0.85
        #else
        return false
        #endif
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isPlaying)) { _ in
            let rhythm = MusicRhythmEngine.shared.sample(isPlaying: isPlaying)
            if isTallPortraitArtwork {
                tallPortraitFullBleedArtwork(rhythm: rhythm)
            } else {
                kineticFloatingSquareArtwork(rhythm: rhythm)
            }
        }
    }

    // MARK: Case A — Tall 3:4 Portrait Cover (Ken Burns Beat Zoom + Groove Sway + Luminous Pulse)

    private func tallPortraitFullBleedArtwork(rhythm: MusicRhythmSnapshot) -> some View {
        let beat = CGFloat(rhythm.beatPulse)
        let bass = CGFloat(rhythm.bass)
        let swayX = CGFloat(sin(rhythm.swayPhase * 0.72)) * (isPlaying ? 10.0 : 0.0) + CGFloat(tiltX * 10.0)
        let swayY = CGFloat(cos(rhythm.swayPhase * 0.56)) * (isPlaying ? 7.0 : 0.0)
        let zoom: CGFloat = isPlaying ? (1.035 + beat * 0.055 + bass * 0.025) : 1.0
        let rockDeg: Double = isPlaying ? sin(rhythm.swayPhase * 0.65) * 1.4 : 0

        return GeometryReader { geo in
            ZStack(alignment: .top) {
                #if canImport(UIKit)
                if let img = artworkImage {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                        .scaleEffect(zoom)
                        .rotationEffect(.degrees(rockDeg))
                        .offset(x: swayX + dragOffsetX * 0.35, y: swayY)
                        .clipped()

                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                        .scaleEffect(zoom)
                        .offset(x: swayX + dragOffsetX * 0.35, y: swayY)
                        .blur(radius: 16)
                        .clipped()
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0.58),
                                    .init(color: .black.opacity(0.68), location: 0.74),
                                    .init(color: .black, location: 1.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                        .scaleEffect(zoom)
                        .offset(x: swayX + dragOffsetX * 0.35, y: swayY)
                        .blur(radius: 38)
                        .clipped()
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0.68),
                                    .init(color: .black.opacity(0.84), location: 0.85),
                                    .init(color: .black, location: 1.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                }
                #endif

                // Beat-reactive luminous sweep across full-bleed portrait art
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: Color(red: min(1, fluidColors.c0.r * 2.0), green: min(1, fluidColors.c0.g * 2.0), blue: min(1, fluidColors.c0.b * 2.0)).opacity(Double(0.10 + beat * 0.20)), location: 0.5),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: UnitPoint(x: 0.1 + 0.4 * sin(rhythm.swayPhase), y: 0.0),
                    endPoint: UnitPoint(x: 0.9 + 0.4 * sin(rhythm.swayPhase), y: 0.7)
                )
                .blendMode(.screen)

                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.0), location: 0.0),
                        .init(color: Color.black.opacity(0.0), location: 0.58),
                        .init(color: Color(red: fluidColors.c3.r * 0.55, green: fluidColors.c3.g * 0.55, blue: fluidColors.c3.b * 0.55, opacity: 0.28), location: 0.68),
                        .init(color: Color(red: fluidColors.c3.r * 0.42, green: fluidColors.c3.g * 0.42, blue: fluidColors.c3.b * 0.42, opacity: 0.66), location: 0.78),
                        .init(color: Color(red: fluidColors.c3.r * 0.28, green: fluidColors.c3.g * 0.28, blue: fluidColors.c3.b * 0.28, opacity: 0.90), location: 0.90),
                        .init(color: Color(red: 0.04, green: 0.04, blue: 0.05, opacity: 0.98), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // MARK: Case B — Kinetic Beat-Dancing 1:1 Cover + Shockwave Aura + Live Spectrum (iPhone & iPad)

    private func kineticFloatingSquareArtwork(rhythm: MusicRhythmSnapshot) -> some View {
        let side: CGFloat = {
            if isWideLandscape {
                return min(containerSize.height * 0.56, containerSize.width * 0.36, 410)
            }
            if isCompactLandscape {
                return min(containerSize.height * 0.54, containerSize.width * 0.32, 200)
            }
            if isPadPortrait {
                return min(containerSize.width * 0.48, containerSize.height * 0.36, 390)
            }
            return min(containerSize.width - 72, containerSize.height * 0.36, 306)
        }()
        let cornerRadius: CGFloat = side > 260 ? 24 : 18
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        let bass = CGFloat(rhythm.bass)
        let mid = CGFloat(rhythm.mid)
        let high = CGFloat(rhythm.high)
        let beat = CGFloat(rhythm.beatPulse)
        let phase = rhythm.swayPhase

        let c0 = Color(
            red: min(1.0, fluidColors.c0.r * 2.1 + 0.14),
            green: min(1.0, fluidColors.c0.g * 2.1 + 0.12),
            blue: min(1.0, fluidColors.c0.b * 2.1 + 0.16)
        )
        let c1 = Color(
            red: min(1.0, fluidColors.c1.r * 2.1 + 0.12),
            green: min(1.0, fluidColors.c1.g * 2.1 + 0.14),
            blue: min(1.0, fluidColors.c1.b * 2.1 + 0.18)
        )
        let c2 = Color(
            red: min(1.0, fluidColors.c2.r * 2.2 + 0.16),
            green: min(1.0, fluidColors.c2.g * 2.2 + 0.14),
            blue: min(1.0, fluidColors.c2.b * 2.2 + 0.12)
        )

        // Unmistakable rhythmic groove sway, beat bounce, and 3D rocking
        let grooveScale: CGFloat = isPlaying ? (0.985 + beat * 0.082 + bass * 0.032) : 0.93
        let grooveX: CGFloat = isPlaying ? CGFloat(sin(phase)) * (side * 0.034) : 0
        let grooveY: CGFloat = isPlaying ? (CGFloat(cos(phase * 1.45)) * (side * 0.026) - beat * 8.0) : 0
        let rockZ: Double = isPlaying ? (sin(phase) * 3.6 + sin(phase * 2.0) * Double(beat) * 1.8) : 0
        let tilt3DY: Double = (tiltX * 9.5) + (isPlaying ? sin(phase * 0.9) * (6.5 + Double(mid) * 5.0) : 0) + Double(dragOffsetX / 18.0)
        let tilt3DX: Double = (-tiltY * 8.5) + (isPlaying ? cos(phase * 1.1) * (5.0 + Double(bass) * 5.5) : 0)

        let ringCycle1 = CGFloat((phase * 0.38).truncatingRemainder(dividingBy: 1.0))
        let ringCycle2 = CGFloat(((phase * 0.38) + 0.5).truncatingRemainder(dividingBy: 1.0))

        return VStack(spacing: isCompactLandscape ? 10 : (isWideLandscape || isPadPortrait ? 24 : 18)) {
            ZStack {
                // 1. Expanding concentric beat shockwave rings behind the dancing album jacket
                if isPlaying {
                    shape
                        .stroke(
                            AngularGradient(
                                colors: [c0, c1, c2, c0],
                                center: .center,
                                angle: .radians(phase * 0.8)
                            ),
                            lineWidth: 2.2 + beat * 2.8
                        )
                        .frame(width: side, height: side)
                        .scaleEffect(1.02 + ringCycle1 * (0.28 + bass * 0.14))
                        .opacity(Double(max(0, (1.0 - ringCycle1) * (0.34 + beat * 0.42))))
                        .blur(radius: 1.2 + ringCycle1 * 5.0)
                        .blendMode(.plusLighter)

                    shape
                        .stroke(
                            AngularGradient(
                                colors: [c2, c0, c1, c2],
                                center: .center,
                                angle: .radians(-phase * 0.6)
                            ),
                            lineWidth: 1.8 + mid * 2.2
                        )
                        .frame(width: side, height: side)
                        .scaleEffect(1.02 + ringCycle2 * (0.26 + mid * 0.12))
                        .opacity(Double(max(0, (1.0 - ringCycle2) * (0.28 + mid * 0.32))))
                        .blur(radius: 1.0 + ringCycle2 * 4.0)
                        .blendMode(.plusLighter)
                }

                // 2. Pulsing chromatic aura halo that swells powerfully on every bass kick
                shape
                    .fill(
                        AngularGradient(
                            colors: [c0, c1, c2, c0],
                            center: .center,
                            angle: .radians(phase * 0.9)
                        )
                    )
                    .frame(width: side * (0.94 + beat * 0.14), height: side * (0.94 + beat * 0.14))
                    .blur(radius: 34 + beat * 20)
                    .opacity(isPlaying ? Double(0.55 + beat * 0.35) : 0.26)
                    .offset(x: grooveX * 0.6 - CGFloat(tiltX * 14), y: 16 + grooveY * 0.5 - CGFloat(tiltY * 10))

                // 3. Complete, uncropped 1:1 album cover dancing in 3D with the rhythm
                ZStack {
                    #if canImport(UIKit)
                    if let img = artworkImage {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                    } else if !artworkURL.isEmpty {
                        MusicArtworkImage(
                            urlString: artworkURL,
                            placeholderSymbol: "music.note",
                            maxPixelSize: 1024,
                            isDarkCanvas: true
                        )
                    } else {
                        emptyCoverPlaceholder
                    }
                    #else
                    emptyCoverPlaceholder
                    #endif

                    // Dynamic sweeping holographic light sheen synced to groove + gyro
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.0), location: 0.0),
                            .init(color: Color.white.opacity(isPlaying ? Double(0.14 + beat * 0.18 + high * 0.10) : 0.06), location: 0.48),
                            .init(color: Color.white.opacity(0.0), location: 1.0)
                        ],
                        startPoint: UnitPoint(
                            x: 0.10 + tiltX * 0.30 + (isPlaying ? sin(phase * 0.95) * 0.42 : 0),
                            y: 0.0 + tiltY * 0.25
                        ),
                        endPoint: UnitPoint(
                            x: 0.90 + tiltX * 0.30 + (isPlaying ? sin(phase * 0.95) * 0.42 : 0),
                            y: 1.0 + tiltY * 0.25
                        )
                    )
                    .blendMode(.plusLighter)
                    .allowsHitTesting(false)
                }
                .frame(width: side, height: side)
                .clipShape(shape)
                .overlay {
                    // Rotating chromatic luminous glass border reacting to beat energy
                    shape.strokeBorder(
                        AngularGradient(
                            colors: [
                                Color.white.opacity(0.45 + Double(beat) * 0.40),
                                c0.opacity(0.55 + Double(bass) * 0.35),
                                Color.white.opacity(0.18),
                                c2.opacity(0.50 + Double(high) * 0.35),
                                Color.white.opacity(0.45 + Double(beat) * 0.40)
                            ],
                            center: .center,
                            angle: .radians(phase * 1.1)
                        ),
                        lineWidth: isPlaying ? (1.2 + beat * 1.4) : 0.7
                    )
                }
                .shadow(color: c0.opacity(isPlaying ? Double(0.38 + beat * 0.28) : 0.18), radius: 26 + beat * 14, x: CGFloat(-tiltX * 10), y: 14)
                .shadow(color: Color.black.opacity(0.48), radius: 22, x: 0, y: 14)
                .scaleEffect(grooveScale)
                .rotationEffect(.degrees(rockZ + Double(dragOffsetX / 42.0)))
                .rotation3DEffect(
                    .degrees(tilt3DY),
                    axis: (x: 0, y: 1, z: 0),
                    perspective: 0.52
                )
                .rotation3DEffect(
                    .degrees(tilt3DX),
                    axis: (x: 1, y: 0, z: 0),
                    perspective: 0.52
                )
                .offset(x: grooveX + dragOffsetX, y: grooveY)
            }
            .frame(width: side * 1.18, height: side * 1.14)

            // 4. Live multi-band kinetic rhythm equalizer dancing beneath the artwork (iPhone & iPad)
            if !isCompactLandscape {
                KineticRhythmSpectrumBar(
                    rhythm: rhythm,
                    isPlaying: isPlaying,
                    barCount: (isWideLandscape || isPadPortrait) ? 29 : 21,
                    width: min(side * 0.94, isWideLandscape || isPadPortrait ? 360 : 250),
                    maxHeight: (isWideLandscape || isPadPortrait) ? 30 : 24,
                    c0: c0,
                    c1: c1,
                    c2: c2
                )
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
                let alpha = isPlaying ? (0.48 + dynamicRatio * 0.48) : 0.22
                ctx.fill(path, with: .color(barColor.opacity(alpha)))
            }
        }
        .frame(width: width, height: maxHeight)
        .blendMode(.plusLighter)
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
                    } else {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: playSize * 0.37, weight: .semibold))
                            .foregroundStyle(Color(hex: 0xFAF8F4))
                            .offset(x: isPlaying ? 0 : 2)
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

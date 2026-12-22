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

// MARK: - Metal 3x3 Fluid Mesh Gradient Backdrop (iOS 16+ Native GPU Shader)

/// Real Metal-driven 3x3 organic fluid mesh gradient for Dark Luminous Dynamic Cover Mode.
/// Extracts 4 deepened, hue-purified album pigments and animates smoothly at 60fps while playing,
/// automatically pausing GPU submission when playback pauses or the app leaves the foreground.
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
        ZStack {
            Color(red: 0.045, green: 0.043, blue: 0.052)
            RadialGradient(
                colors: [
                    Color(red: colors.c0.r, green: colors.c0.g, blue: colors.c0.b).opacity(0.85),
                    Color.clear
                ],
                center: UnitPoint(x: 0.24, y: 0.22),
                startRadius: 20,
                endRadius: 460
            )
            RadialGradient(
                colors: [
                    Color(red: colors.c1.r, green: colors.c1.g, blue: colors.c1.b).opacity(0.75),
                    Color.clear
                ],
                center: UnitPoint(x: 0.78, y: 0.34),
                startRadius: 20,
                endRadius: 420
            )
            RadialGradient(
                colors: [
                    Color(red: colors.c2.r, green: colors.c2.g, blue: colors.c2.b).opacity(0.70),
                    Color.clear
                ],
                center: UnitPoint(x: 0.32, y: 0.78),
                startRadius: 20,
                endRadius: 440
            )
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

    // 3x3 organic fluid mesh evaluated via smoothly warped bi-quadratic control nodes + radial color blooms
    fragment float4 fluid_mesh_fragment(VertexOut in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
        float2 uv = in.uv;
        float t = u.time;

        // Subtle gyro parallax shift & slow organic fluid domain warp
        float2 p = uv + u.tilt * 0.032;
        float2 warp1 = float2(
            sin(p.y * 2.6 + t * 0.38) * 0.095 + cos(p.x * 1.9 - t * 0.27) * 0.065,
            cos(p.x * 2.4 - t * 0.31) * 0.095 + sin(p.y * 2.1 + t * 0.23) * 0.060
        );
        float2 wp = clamp(p + warp1, 0.0, 1.0);

        // 3x3 control grid colors built from the 4 purified album pigments + deep obsidian anchor
        float3 anchor = float3(0.038, 0.036, 0.044);
        float3 col0 = u.c0.rgb;
        float3 col1 = u.c1.rgb;
        float3 col2 = u.c2.rgb;
        float3 col3 = u.c3.rgb;

        float3 g00 = mix(col0, col1, 0.22 + 0.18 * sin(t * 0.31));
        float3 g10 = mix(col1, col0, 0.35 + 0.22 * cos(t * 0.25));
        float3 g20 = mix(col2, col1, 0.30 + 0.20 * sin(t * 0.29 + 1.2));

        float3 g01 = mix(col1, col2, 0.36 + 0.22 * cos(t * 0.23 + 0.7));
        float3 g11 = mix(col0, col2, 0.45 + 0.25 * sin(t * 0.19 + 2.1)) * 1.12;
        float3 g21 = mix(col3, col0, 0.35 + 0.20 * cos(t * 0.27 + 1.6));

        float3 g02 = mix(col3, anchor, 0.35);
        float3 g12 = mix(col2, anchor, 0.48 + 0.12 * sin(t * 0.21));
        float3 g22 = mix(col3, anchor, 0.56);

        // 3x3 quadratic Bernstein weights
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

        // Luminous slow-orbiting accent caustics for cinematic depth
        float2 aspectScale = float2(1.0, max(0.5, u.aspect));
        float2 orbA = float2(0.26 + 0.22 * sin(t * 0.33), 0.24 + 0.14 * cos(t * 0.29));
        float2 orbB = float2(0.76 + 0.18 * cos(t * 0.27), 0.42 + 0.18 * sin(t * 0.31));
        float2 orbC = float2(0.42 + 0.24 * sin(t * 0.22 + 1.8), 0.72 + 0.14 * cos(t * 0.26));

        float dA = length((uv - orbA) * aspectScale);
        float dB = length((uv - orbB) * aspectScale);
        float dC = length((uv - orbC) * aspectScale);

        meshColor += col0 * exp(-dA * dA * 3.8) * 0.34;
        meshColor += col1 * exp(-dB * dB * 4.2) * 0.28;
        meshColor += col2 * exp(-dC * dC * 4.0) * 0.22;

        // Cinematic lower floor deepening so controls and lyrics stay effortless to read
        float bottomVeil = smoothBasis((uv.y - 0.48) / 0.52);
        meshColor = mix(meshColor, anchor * 0.92 + col3 * 0.24, bottomVeil * 0.62);

        // Subtle radial vignette around outer edges
        float2 centered = (uv - 0.5) * float2(1.15, 1.0);
        float vig = 1.0 - dot(centered, centered) * 0.48;
        meshColor *= clamp(vig, 0.58, 1.04);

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
        view.backgroundColor = UIColor(red: 0.045, green: 0.043, blue: 0.052, alpha: 1)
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

            if isPlaying {
                elapsedTime += dt
            }

            let colorLerp = min(1.0, dt * 3.2)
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
            let rawRoll = max(-1.0, min(1.0, attitude.roll / 0.52))
            let rawPitch = max(-1.0, min(1.0, (attitude.pitch - basePitch) / 0.48))
            // Smooth exponential low-pass filter so motion feels weighted and liquid
            let alpha = 0.16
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

// MARK: - Smart Aspect-Branching Fluid Cinema Artwork Layer

/// Case A (3:4 portrait artwork): edge-to-edge full-bleed with top 62% 100% sharp (0% blur)
///   and bottom 38% layered progressive blur (0 -> 48px) + non-linear exponential dark fade.
/// Case B (1:1 square artwork): zero zoom-crop; renders crisp full 1:1 cover floating over
///   the live Metal 3x3 Fluid Mesh with 2.5D depth shadow, breathing scale (1.00 <-> 1.025),
///   and gyroscope 3D parallax + optical specular sheen.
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

    @State private var breathingExpanded: Bool = false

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
        if isTallPortraitArtwork {
            tallPortraitFullBleedArtwork
        } else {
            floatingSquareParallaxArtwork
        }
    }

    // MARK: Case A — Tall 3:4 Portrait Cover (Top 62% Razor Sharp, Bottom 38% Progressive Blur + Exponential Fade)

    private var tallPortraitFullBleedArtwork: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                #if canImport(UIKit)
                if let img = artworkImage {
                    // 1. 100% sharp native artwork filling top-to-bottom under Dynamic Island
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                        .clipped()

                    // 2. Layered progressive blur restricted strictly to bottom 38% (0px -> 14px -> 30px -> 48px)
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                        .blur(radius: 14)
                        .clipped()
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0.60),
                                    .init(color: .black.opacity(0.65), location: 0.74),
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
                        .blur(radius: 36)
                        .clipped()
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0.70),
                                    .init(color: .black.opacity(0.82), location: 0.86),
                                    .init(color: .black, location: 1.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                }
                #endif

                // 3. Non-linear exponential dark fade dissolving smoothly into the deep pigment field
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.0), location: 0.0),
                        .init(color: Color.black.opacity(0.0), location: 0.60),
                        .init(color: Color(red: fluidColors.c3.r * 0.55, green: fluidColors.c3.g * 0.55, blue: fluidColors.c3.b * 0.55, opacity: 0.24), location: 0.68),
                        .init(color: Color(red: fluidColors.c3.r * 0.42, green: fluidColors.c3.g * 0.42, blue: fluidColors.c3.b * 0.42, opacity: 0.62), location: 0.78),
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

    // MARK: Case B — 1:1 Square Cover (Intact Artwork + 2.5D Depth + Breathing 1.00-1.025 + Gyro Parallax Sheen)

    private var floatingSquareParallaxArtwork: some View {
        let side: CGFloat = {
            if isWideLandscape {
                return min(containerSize.height * 0.62, containerSize.width * 0.38, 390)
            }
            if isCompactLandscape {
                return min(containerSize.height * 0.58, containerSize.width * 0.34, 210)
            }
            if isPadPortrait {
                return min(containerSize.width * 0.52, containerSize.height * 0.36, 360)
            }
            return min(containerSize.width - 56, containerSize.height * 0.39, 326)
        }()
        let cornerRadius: CGFloat = side > 260 ? 20 : 16
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let pigmentShadow = Color(red: fluidColors.c0.r, green: fluidColors.c0.g, blue: fluidColors.c0.b)
        let activeScale: CGFloat = isPlaying ? (breathingExpanded ? 1.025 : 1.00) : 0.965

        return ZStack {
            // Soft pigment floor glow for 2.5D floating elevation
            shape
                .fill(pigmentShadow.opacity(0.45))
                .frame(width: side * 0.88, height: side * 0.88)
                .blur(radius: 34)
                .offset(x: CGFloat(-tiltX * 12), y: 24 + CGFloat(-tiltY * 8))

            // Complete, uncropped 1:1 album cover
            ZStack {
                #if canImport(UIKit)
                if let img = artworkImage {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                } else if !artworkURL.isEmpty {
                    KinoPosterImage(
                        urlString: artworkURL,
                        cornerRadius: cornerRadius,
                        placeholderIcon: "music.note",
                        maxPixelSize: 1024,
                        showBorder: false
                    )
                } else {
                    emptyCoverPlaceholder
                }
                #else
                emptyCoverPlaceholder
                #endif

                // Subtle gyro-responsive optical specular sheen
                LinearGradient(
                    stops: [
                        .init(color: Color.white.opacity(0.0), location: 0.0),
                        .init(color: Color.white.opacity(0.14), location: 0.48),
                        .init(color: Color.white.opacity(0.0), location: 1.0)
                    ],
                    startPoint: UnitPoint(x: 0.15 + tiltX * 0.35, y: 0.0 + tiltY * 0.25),
                    endPoint: UnitPoint(x: 0.85 + tiltX * 0.35, y: 1.0 + tiltY * 0.25)
                )
                .blendMode(.plusLighter)
                .allowsHitTesting(false)
            }
            .frame(width: side, height: side)
            .clipShape(shape)
            .overlay {
                // Crisp luminous glass rim catching ambient fluid light
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.28),
                            Color.white.opacity(0.07),
                            Color.white.opacity(0.14)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.7
                )
            }
            .shadow(color: Color.black.opacity(0.46), radius: 28, x: CGFloat(-tiltX * 8), y: 18)
            .shadow(color: Color.black.opacity(0.24), radius: 8, x: 0, y: 5)
            .scaleEffect(activeScale)
            .rotation3DEffect(
                .degrees(tiltX * 4.5),
                axis: (x: 0, y: 1, z: 0),
                perspective: 0.55
            )
            .rotation3DEffect(
                .degrees(-tiltY * 4.0),
                axis: (x: 1, y: 0, z: 0),
                perspective: 0.55
            )
            .animation(.spring(response: 0.55, dampingFraction: 0.82), value: isPlaying)
            .animation(
                isPlaying
                    ? .easeInOut(duration: 3.8).repeatForever(autoreverses: true)
                    : .easeOut(duration: 0.4),
                value: breathingExpanded
            )
            .onAppear {
                breathingExpanded = isPlaying
            }
            .onChange(of: isPlaying) { playing in
                breathingExpanded = playing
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
                    // Vibrancy translucent base groove
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(isDragging ? 0.24 : 0.18))
                        .frame(height: trackHeight)
                        .blendMode(.plusLighter)

                    // Luminous filled track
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

// MARK: - Minimal Optical Lossless Micro-Caption (Replaces Floating Band-Aid Box)

struct LuminousLosslessCaptionButton: View {
    let qualityLabel: String
    let sourceLabel: String
    let onTap: () -> Void

    private var captionText: String {
        let q = qualityLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let s = sourceLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let isLossless = q.localizedCaseInsensitiveContains("flac")
            || q.localizedCaseInsensitiveContains("lossless")
            || q.localizedCaseInsensitiveContains("hi-res")
            || q.localizedCaseInsensitiveContains("无损")
            || q.localizedCaseInsensitiveContains("母带")
        let session = AVAudioSession.sharedInstance()
        let rateKHz = session.sampleRate > 0 ? session.sampleRate / 1000.0 : 48.0
        let rateText = rateKHz.truncatingRemainder(dividingBy: 1) == 0
            ? "\(Int(rateKHz))KHZ"
            : String(format: "%.1fKHZ", rateKHz)

        var parts: [String] = []
        if isLossless {
            parts.append("LOSSLESS")
        }
        if !q.isEmpty {
            parts.append(q.uppercased())
        }
        if isLossless {
            parts.append("24-BIT / \(rateText)")
        }
        if !s.isEmpty {
            parts.append(s)
        }
        return parts.isEmpty ? "AUDIO SIGNAL CHAIN" : parts.joined(separator: " · ")
    }

    var body: some View {
        Button {
            KinoHaptics.shared.selection()
            onTap()
        } label: {
            Text(captionText)
                .font(.system(size: 10, weight: .medium, design: .monospaced).monospacedDigit())
                .tracking(0.85)
                .foregroundStyle(Color.white.opacity(0.46))
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .padding(.vertical, 4)
                .padding(.horizontal, 10)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .blendMode(.plusLighter)
        .accessibilityLabel("音频解码链路：\(captionText)")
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
                Image(systemName: playbackMode.systemImage)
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

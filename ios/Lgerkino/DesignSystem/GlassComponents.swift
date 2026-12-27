import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Procedural Paper Grain Texture (GPU-Cached Deterministic Tile)

/// Subtle 1.8% monochrome archival paper grain rendered once into a GPU-cached tile via deterministic PRNG.
/// Zero runtime CPU draw cost after first frame and completely hit-test transparent.
public struct KinoPaperGrainOverlay: View {
    public var opacity: Double

    public init(opacity: Double = 0.018) {
        self.opacity = opacity
    }

    public var body: some View {
        #if canImport(UIKit)
        Image(uiImage: KinoPaperGrainCache.tile)
            .resizable(resizingMode: .tile)
            .opacity(opacity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        #else
        Color.clear.allowsHitTesting(false)
        #endif
    }
}

#if canImport(UIKit)
private enum KinoPaperGrainCache {
    static let tile: UIImage = makeTile(size: 128)

    private static func makeTile(size: Int) -> UIImage {
        let count = size * size
        var pixels = [UInt8](repeating: 128, count: count)
        // Deterministic SplitMix64 PRNG so texture never flickers across launches.
        var state: UInt64 = 0x5EED_CAFE_F00D_1234
        for i in 0..<count {
            state = state &+ 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z = z ^ (z >> 31)
            // Soft centered noise around mid-gray with subtle fiber warmth
            let sample = Int((z >> 56) & 0xFF)
            let centered = 128 + ((sample - 128) * 3) / 4
            pixels[i] = UInt8(max(0, min(255, centered)))
        }

        let colorSpace = CGColorSpaceCreateDeviceGray()
        let data = Data(pixels)
        guard let provider = CGDataProvider(data: data as CFData),
              let cgImage = CGImage(
                  width: size,
                  height: size,
                  bitsPerComponent: 8,
                  bitsPerPixel: 8,
                  bytesPerRow: size,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              ) else {
            return UIImage()
        }
        return UIImage(cgImage: cgImage, scale: 2.0, orientation: .up)
    }
}
#endif

// MARK: - Dual-Theme Atmospheric Glass Backdrop

/// Full-bleed OLED cinema backdrop providing restrained tonal depth for frosted glass layers.
/// Uses pure GPU gradients without per-tab `.drawingGroup()` offscreen textures (saves ~60-100MB VRAM
/// across persistent tabs and avoids multi-tab Metal re-rasterization hitches).
public struct ObsidianBackdrop: View {
    @Environment(\.kinoGlassTheme) private var rawGlassTheme
    @Environment(\.colorScheme) private var kinoGlassScheme
    private var glassTheme: KinoGlassTheme { rawGlassTheme.resolved(for: kinoGlassScheme) }
    @Environment(\.kinoAccentPalette) private var accentPalette
    public var accentIntensity: Double = 1.0

    public init(accentIntensity: Double = 1.0) {
        self.accentIntensity = accentIntensity
    }

    public var body: some View {
        Group {
            switch glassTheme {
            case .daylight:
                DaylightAmbientBackdrop(accentIntensity: accentIntensity)
            case .translucent:
                translucentBackdrop
            case .obsidian:
                obsidianBackdrop
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var obsidianBackdrop: some View {
        ZStack {
            // Obsidian darkroom canvas (#0F0E0D, never pure #000000)
            LinearGradient(
                colors: [
                    Color(hex: 0x12110F),
                    Color(hex: 0x0F0E0D),
                    Color(hex: 0x131110)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            // Restrained warm taupe top-left depth
            RadialGradient(
                colors: [
                    Color(hex: 0x2F2720, opacity: 0.18 * accentIntensity),
                    Color(hex: 0x1D1915, opacity: 0.08 * accentIntensity),
                    Color.clear
                ],
                center: UnitPoint(x: 0.14, y: 0.04),
                startRadius: 12,
                endRadius: 460
            )

            // Restrained warm projector bloom tied to active accent palette (top-right)
            RadialGradient(
                colors: [
                    accentPalette.primary.opacity(0.11 * accentIntensity),
                    Color(hex: 0xDC6B4E, opacity: 0.06 * accentIntensity),
                    Color.clear
                ],
                center: UnitPoint(x: 0.88, y: 0.04),
                startRadius: 12,
                endRadius: 420
            )

            // Soft atmospheric counter-bloom (bottom-left)
            RadialGradient(
                colors: [
                    accentPalette.bright.opacity(0.06 * accentIntensity),
                    Color(hex: 0x221E1A, opacity: 0.20 * accentIntensity),
                    Color.clear
                ],
                center: UnitPoint(x: 0.20, y: 0.96),
                startRadius: 20,
                endRadius: 480
            )

            KinoPaperGrainOverlay(opacity: 0.015)
        }
    }

    private var translucentBackdrop: some View {
        ZStack {
            // Airy, luminous frosted-sky atmospheric gradient matching WatchNow & Discover translucent aesthetic
            LinearGradient(
                colors: [
                    Color(hex: 0x2F4E7A),
                    Color(hex: 0x3D6394),
                    Color(hex: 0x264166)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [
                    accentPalette.bright.opacity(0.32 * accentIntensity),
                    accentPalette.primary.opacity(0.14 * accentIntensity),
                    Color.clear
                ],
                center: UnitPoint(x: 0.14, y: 0.06),
                startRadius: 16,
                endRadius: 520
            )

            RadialGradient(
                colors: [
                    Color(hex: 0x7AB8F5, opacity: 0.28 * accentIntensity),
                    Color.clear
                ],
                center: UnitPoint(x: 0.86, y: 0.14),
                startRadius: 12,
                endRadius: 460
            )

            RadialGradient(
                colors: [
                    accentPalette.primary.opacity(0.20 * accentIntensity),
                    Color.clear
                ],
                center: UnitPoint(x: 0.35, y: 0.94),
                startRadius: 16,
                endRadius: 480
            )
        }
    }
}

/// Isolated daylight backdrop observer so obsidian/translucent tabs never subscribe to `KinoAmbientLight`.
private struct DaylightAmbientBackdrop: View {
    let accentIntensity: Double
    @ObservedObject private var ambient = KinoAmbientLight.shared

    var body: some View {
        let tone = ambient.tone
        ZStack {
            // Daylight gallery warm rice paper canvas (#F5F1E8, never pure white)
            LinearGradient(
                colors: [Color(hex: 0xF5F1E8), Color(hex: 0xF4EFE5), Color(hex: 0xEFEAE0)],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [(tone ?? Color(hex: 0xC9B39B)).opacity(0.08 * accentIntensity), Color.clear],
                center: UnitPoint(x: 0.12, y: 0.0),
                startRadius: 16,
                endRadius: 520
            )
            RadialGradient(
                colors: [Color(hex: 0xD2B094).opacity(0.06 * accentIntensity), Color.clear],
                center: UnitPoint(x: 0.92, y: 0.18),
                startRadius: 12,
                endRadius: 420
            )
            RadialGradient(
                colors: [Color(hex: 0xDFD2BC).opacity(0.11 * accentIntensity), Color.clear],
                center: UnitPoint(x: 0.5, y: 1.02),
                startRadius: 20,
                endRadius: 520
            )

            // 1.8% deterministic archival paper grain overlay
            KinoPaperGrainOverlay(opacity: 0.018)
        }
        .animation(.easeInOut(duration: 0.5), value: ambient.revision)
    }
}

// MARK: - Poster Light (shared ambient tone)

/// The dominant color of the poster the user looked at last (Watch Now / Discover hero). The daylight backdrop
/// on every page is lit with it, so the whole app shares one light instead of each page being a flat fill.
public final class KinoAmbientLight: ObservableObject {
    public static let shared = KinoAmbientLight()

    @Published public private(set) var tone: Color?
    @Published public private(set) var revision: Int = 0
    private var lastKey: Int = -1

    private init() {}

    public func update(from paint: KinoCoverPaint?) {
        guard let paint else { return }
        let key = (Int(paint.red * 255) << 16) | (Int(paint.green * 255) << 8) | Int(paint.blue * 255)
        guard key != lastKey else { return }
        lastKey = key
        tone = Color(.sRGB, red: paint.red, green: paint.green, blue: paint.blue, opacity: 1)
        revision &+= 1
    }
}

// MARK: - 120Hz Optical Glass Surface Modifier

/// Precision obsidian/crystal glass card modifier.
/// - Default `liveBlur: false` renders a crisp, zero-offscreen-blur specular optical surface locked at 120fps inside ScrollViews & Lists.
/// - Pass `liveBlur: true` ONLY on stationary chrome overlays (floating Dock, TopBar, Modal Sheets, Player Controls) where real backdrop blur shines.
public struct KinoGlassModifier: ViewModifier {
    @Environment(\.kinoGlassTheme) private var rawGlassTheme
    @Environment(\.colorScheme) private var kinoGlassScheme
    private var glassTheme: KinoGlassTheme { rawGlassTheme.resolved(for: kinoGlassScheme) }

    public var cornerRadius: CGFloat
    public var material: Material
    public var tintOpacity: Double
    public var highlighted: Bool
    public var liveBlur: Bool

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let isTranslucent = glassTheme == .translucent
        let smokedOpacity = min(0.84, max(0.54, tintOpacity))

        content
            .background {
                ZStack {
                    if liveBlur {
                        shape.fill(material)
                    }

                    // Single unified multi-stop vertical gradient per theme (cuts per-card compositing passes by ~60%).
                    if glassTheme == .daylight {
                        let baseOpacity = highlighted ? 0.97 : (liveBlur ? 0.72 : 0.94)
                        shape.fill(
                            LinearGradient(
                                stops: [
                                    .init(color: (highlighted ? Color(hex: 0xF8F0E8) : Color(hex: 0xFBF9F4)).opacity(baseOpacity), location: 0.0),
                                    .init(color: (highlighted ? Color(hex: 0xF5EBE1) : Color(hex: 0xFBF9F4)).opacity(baseOpacity), location: 0.55),
                                    .init(color: (highlighted ? Color(hex: 0xEFE3D7) : Color(hex: 0xF5F1E8)).opacity(baseOpacity), location: 1.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    } else if isTranslucent {
                        let topAlpha = highlighted ? 0.34 : 0.25
                        let midAlpha = highlighted ? 0.22 : 0.14
                        let botAlpha = highlighted ? 0.18 : 0.11
                        shape.fill(
                            LinearGradient(
                                stops: [
                                    .init(color: Color.white.opacity(topAlpha), location: 0.0),
                                    .init(color: Color.white.opacity(midAlpha), location: 0.45),
                                    .init(color: (highlighted ? KinoTheme.Palette.amber : Color.white).opacity(botAlpha), location: 1.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    } else {
                        let effectiveOpacity = liveBlur ? min(0.64, max(0.32, tintOpacity * 0.62)) : smokedOpacity
                        shape.fill(
                            LinearGradient(
                                stops: highlighted
                                    ? [
                                        .init(color: Color(hex: 0x2A231E).opacity(effectiveOpacity), location: 0.0),
                                        .init(color: Color(hex: 0x211D19).opacity(effectiveOpacity), location: 0.55),
                                        .init(color: Color(hex: 0x1A1816).opacity(effectiveOpacity), location: 1.0)
                                    ]
                                    : [
                                        .init(color: Color(hex: 0x1F1D1A).opacity(effectiveOpacity), location: 0.0),
                                        .init(color: Color(hex: 0x1A1816).opacity(effectiveOpacity), location: 0.55),
                                        .init(color: Color(hex: 0x151312).opacity(effectiveOpacity), location: 1.0)
                                    ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }
                }
            }
            .overlay {
                shape.strokeBorder(
                    highlighted
                        ? AnyShapeStyle(
                            LinearGradient(
                                colors: [
                                    KinoTheme.Palette.amberBright.opacity(isTranslucent ? 0.60 : 0.48),
                                    KinoTheme.Palette.amber.opacity(0.20),
                                    Color.white.opacity(isTranslucent ? 0.18 : 0.06)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        : AnyShapeStyle(KinoTheme.Palette.glassRim(for: glassTheme).opacity(glassTheme == .daylight ? 0.90 : 0.72)),
                    lineWidth: highlighted ? 0.75 : (glassTheme == .daylight ? 0.5 : (isTranslucent ? 0.55 : 0.45))
                )
            }
            .clipShape(shape)
            .shadow(
                color: glassTheme == .daylight
                    ? Color(hex: 0x1F1C19).opacity(highlighted ? 0.07 : 0.04)
                    : Color.black.opacity(highlighted ? 0.24 : 0.14),
                radius: highlighted ? 12 : 7,
                x: 0,
                y: highlighted ? 5 : 3
            )
    }
}

public extension View {
    /// Applies Lgerkino's specular optical glass surface.
    /// Set `liveBlur: true` only on static floating chrome (docks/bars) to preserve locked 120Hz scrolling.
    func kinoGlassCard(
        cornerRadius: CGFloat = KinoTheme.Radius.medium,
        material: Material = .ultraThinMaterial,
        tintOpacity: Double = 0.72,
        highlighted: Bool = false,
        liveBlur: Bool = false
    ) -> some View {
        modifier(
            KinoGlassModifier(
                cornerRadius: cornerRadius,
                material: material,
                tintOpacity: tintOpacity,
                highlighted: highlighted,
                liveBlur: liveBlur
            )
        )
    }
}

// MARK: - Tactile Zero-Delay Button Style

public struct KinoPressButtonStyle: ButtonStyle {
    public var scale: CGFloat = 0.964
    public var triggerHaptic: Bool = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(scale: CGFloat = 0.964, triggerHaptic: Bool = true) {
        self.scale = scale
        self.triggerHaptic = triggerHaptic
    }

    public func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && !reduceMotion
        return configuration.label
            .scaleEffect(pressed ? scale : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .offset(y: pressed ? 1.0 : 0.0)
            .animation(KinoMotion.resolve(configuration.isPressed ? .easeOut(duration: 0.09) : KinoTheme.Motion.tap, reduceMotion: reduceMotion), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { pressed in
                if pressed && triggerHaptic {
                    MainActor.assumeIsolated {
                        KinoHaptics.shared.tap()
                    }
                }
            }
    }
}

// MARK: - Micro-Animations (GPU-Lightweight, Zero Shadow-Radius Thrash)

/// Minimalist rotating Warm Amber orbital spinner for ultra-clean buffering states.
public struct KinoOrbitSpinner: View {
    @Environment(\.kinoAccentPalette) private var accent
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var canAnimate: Bool { isTabActive && scenePhase == .active && !reduceMotion }
    @Environment(\.kinoIsTabActive) private var isTabActive
    public var size: CGFloat = 18
    public var lineWidth: CGFloat = 2.2
    @State private var rotating = false

    public init(size: CGFloat = 18, lineWidth: CGFloat = 2.2) {
        self.size = size
        self.lineWidth = lineWidth
    }

    public var body: some View {
        ZStack {
            Circle()
                .stroke(KinoTheme.Palette.hairlineStrong, lineWidth: lineWidth)
            Circle()
                .trim(from: 0.08, to: 0.72)
                .stroke(
                    AngularGradient(
                        colors: [accent.bright.opacity(0.05), accent.primary, accent.bright],
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(rotating ? 360 : 0))
        }
        .frame(width: size, height: size)
        .onAppear { syncAnimation(active: canAnimate) }
        .onChange(of: canAnimate) { syncAnimation(active: $0) }
        .accessibilityLabel("加载中")
        .onDisappear { rotating = false }
    }

    private func syncAnimation(active: Bool) {
        if active {
            withAnimation(.linear(duration: 0.85).repeatForever(autoreverses: false)) {
                rotating = true
            }
        } else {
            withAnimation(.linear(duration: 0.01)) {
                rotating = false
            }
        }
    }
}

/// Projector-aperture loader used app-wide: six blades turn around an accent light that breathes.
public struct KinoIrisLoader: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var canAnimate: Bool { isTabActive && scenePhase == .active && !reduceMotion }
    public var size: CGFloat = 22
    @Environment(\.kinoAccentPalette) private var accentPalette
    @Environment(\.kinoIsTabActive) private var isTabActive
    @State private var turning = false
    @State private var breathing = false

    public init(size: CGFloat = 22) {
        self.size = size
    }

    public var body: some View {
        ZStack {
            Circle()
                .strokeBorder(KinoTheme.Palette.hairlineStrong, lineWidth: max(0.8, size * 0.045))
            ZStack {
                ForEach(0..<6, id: \.self) { index in
                    Capsule(style: .continuous)
                        .fill(KinoTheme.Palette.textPrimary.opacity(0.18 + Double(index) * 0.11))
                        .frame(width: size * 0.13, height: size * 0.34)
                        .offset(y: -size * 0.25)
                        .rotationEffect(.degrees(Double(index) * 60))
                }
            }
            .rotationEffect(.degrees(turning ? 360 : 0))
            Circle()
                .fill(
                    RadialGradient(
                        colors: [accentPalette.primary, accentPalette.primary.opacity(0)],
                        center: .center,
                        startRadius: 0,
                        endRadius: size * 0.24
                    )
                )
                .frame(width: size * 0.48, height: size * 0.48)
                .scaleEffect(breathing ? 1.0 : 0.62)
                .opacity(breathing ? 1.0 : 0.6)
        }
        .frame(width: size, height: size)
        .accessibilityLabel("加载中")
        .onAppear { syncAnimation(active: canAnimate) }
        .onChange(of: canAnimate) { syncAnimation(active: $0) }
        .onDisappear {
            turning = false
            breathing = false
        }
    }

    private func syncAnimation(active: Bool) {
        if active {
            withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) {
                turning = true
            }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                breathing = true
            }
        } else {
            withAnimation(.linear(duration: 0.01)) {
                turning = false
                breathing = false
            }
        }
    }
}

/// Breathing status dot with subtle halo pulse for LIVE & active stream indicators.
public struct KinoPulseDot: View {
    @Environment(\.scenePhase) private var scenePhase
    private var canAnimate: Bool { isTabActive && scenePhase == .active && !reduceMotion }
    @Environment(\.kinoIsTabActive) private var isTabActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public var color: Color = KinoTheme.Palette.liveRed
    public var size: CGFloat = 6
    @State private var pulsing = false

    public init(color: Color = KinoTheme.Palette.liveRed, size: CGFloat = 6) {
        self.color = color
        self.size = size
    }

    public var body: some View {
        ZStack {
            if !reduceMotion {
                Circle()
                    .fill(color.opacity(0.45))
                    .frame(width: size, height: size)
                    .scaleEffect(pulsing ? 2.1 : 1.0)
                    .opacity(pulsing ? 0.0 : 0.72)
            }
            Circle()
                .fill(color)
                .frame(width: size, height: size)
        }
        .frame(width: size * 1.6, height: size * 1.6)
        .onAppear { syncAnimation(active: canAnimate) }
        .onChange(of: canAnimate) { syncAnimation(active: $0) }
        .onDisappear { pulsing = false }
    }

    private func syncAnimation(active: Bool) {
        if active {
            withAnimation(.easeOut(duration: 1.5).repeatForever(autoreverses: false)) {
                pulsing = true
            }
        } else {
            withAnimation(.linear(duration: 0.01)) {
                pulsing = false
            }
        }
    }
}

/// Animated 3-bar cinema equalizer wave indicating active playback.
public struct KinoPlayingWaveView: View {
    @Environment(\.scenePhase) private var scenePhase
    private var canAnimate: Bool { isTabActive && scenePhase == .active && !reduceMotion }
    @Environment(\.kinoIsTabActive) private var isTabActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public var color: Color = KinoTheme.Palette.amberBright
    public var height: CGFloat = 11
    @State private var animate = false

    public init(color: Color = KinoTheme.Palette.amberBright, height: CGFloat = 11) {
        self.color = color
        self.height = height
    }

    public var body: some View {
        HStack(alignment: .bottom, spacing: 1.8) {
            Capsule(style: .continuous)
                .fill(color)
                .frame(width: 2.2, height: reduceMotion ? height * 0.65 : (animate ? height : height * 0.35))
                .animation((animate && !reduceMotion) ? .easeInOut(duration: 0.42).repeatForever(autoreverses: true) : .linear(duration: 0.01), value: animate)
            Capsule(style: .continuous)
                .fill(color)
                .frame(width: 2.2, height: reduceMotion ? height : (animate ? height * 0.45 : height))
                .animation((animate && !reduceMotion) ? .easeInOut(duration: 0.36).repeatForever(autoreverses: true).delay(0.12) : .linear(duration: 0.01), value: animate)
            Capsule(style: .continuous)
                .fill(color)
                .frame(width: 2.2, height: reduceMotion ? height * 0.5 : (animate ? height * 0.85 : height * 0.28))
                .animation((animate && !reduceMotion) ? .easeInOut(duration: 0.48).repeatForever(autoreverses: true).delay(0.22) : .linear(duration: 0.01), value: animate)
        }
        .frame(height: height, alignment: .bottom)
        .onAppear { animate = canAnimate }
        .onChange(of: canAnimate) { animate = $0 }
        .onDisappear { animate = false }
    }
}

/// Ultra-lightweight GPU opacity breath for loading skeletons (respects Reduce Motion).
public struct KinoShimmerModifier: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    private var canAnimate: Bool { isTabActive && scenePhase == .active && !reduceMotion }
    @Environment(\.kinoIsTabActive) private var isTabActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    public func body(content: Content) -> some View {
        content
            .opacity(reduceMotion ? 0.85 : (dim ? 0.48 : 0.96))
            .onAppear { syncAnimation(active: canAnimate) }
            .onChange(of: canAnimate) { syncAnimation(active: $0) }
            .onDisappear { dim = false }
    }

    private func syncAnimation(active: Bool) {
        if active {
            withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) {
                dim = true
            }
        } else {
            withAnimation(.linear(duration: 0.01)) {
                dim = false
            }
        }
    }
}

public extension View {
    func kinoShimmer() -> some View {
        modifier(KinoShimmerModifier())
    }
}

// MARK: - Warm Amber Primary Capsule Button

public struct KinoAmberButton: View {
    @Environment(\.kinoAccentPalette) private var accent
    public let title: String
    public let icon: String?
    public let action: () -> Void

    public init(_ title: String, icon: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 12.5, weight: .bold))
                }
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(Color(hex: 0xFBF9F4))
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .background {
                Capsule(style: .continuous)
                    .fill(accent.actionGradient)
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(Color.white.opacity(0.32), lineWidth: 0.5)
                    }
            }
        }
        .buttonStyle(KinoPressButtonStyle())
    }
}

// MARK: - Secondary Frosted Glass Capsule Button

public struct KinoGlassButton: View {
    @Environment(\.kinoGlassTheme) private var rawGlassTheme
    @Environment(\.colorScheme) private var kinoGlassScheme
    private var glassTheme: KinoGlassTheme { rawGlassTheme.resolved(for: kinoGlassScheme) }

    public let title: String
    public let icon: String?
    public let action: () -> Void

    public init(_ title: String, icon: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.action = action
    }

    public var body: some View {
        let isTranslucent = glassTheme.isLightGlass
        Button(action: action) {
            HStack(spacing: 7) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 12.5, weight: .medium))
                }
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(KinoTheme.Palette.textPrimary)
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .frame(minHeight: 44)
            .background {
                Capsule(style: .continuous)
                    .fill(
                        isTranslucent
                            ? KinoTheme.Palette.frost(0.14)
                            : Color(hex: 0x1A1816).opacity(0.86)
                    )
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(KinoTheme.Palette.glassRim(for: glassTheme), lineWidth: glassTheme == .daylight ? 0.5 : (isTranslucent ? 0.70 : 0.55))
                    }
            }
        }
        .buttonStyle(KinoPressButtonStyle())
    }
}

// MARK: - Interactive Filter Pill (120Hz Zero-Blur Optical Pill)

public struct KinoFilterPill: View {
    @Environment(\.kinoAccentPalette) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.kinoGlassTheme) private var rawGlassTheme
    @Environment(\.colorScheme) private var kinoGlassScheme
    private var glassTheme: KinoGlassTheme { rawGlassTheme.resolved(for: kinoGlassScheme) }

    public let title: String
    public let icon: String?
    public let isSelected: Bool
    public let namespace: Namespace.ID?
    public let matchID: String
    private let horizontalInset: CGFloat
    public let action: () -> Void

    public init(
        title: String,
        icon: String? = nil,
        isSelected: Bool,
        namespace: Namespace.ID? = nil,
        matchID: String = "activePill",
        horizontalInset: CGFloat = 14,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.isSelected = isSelected
        self.namespace = namespace
        self.matchID = matchID
        self.horizontalInset = horizontalInset
        self.action = action
    }

    public var body: some View {
        let isTranslucent = glassTheme.isLightGlass
        Button {
            KinoHaptics.shared.selection()
            action()
        } label: {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.caption.weight(.semibold))
                }
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? Color(hex: 0xFBF9F4) : KinoTheme.Palette.ink.opacity(isTranslucent ? 0.84 : 0.74))
            .padding(.horizontal, horizontalInset)
            .padding(.vertical, 9)
            .background {
                if isSelected {
                    selectedBackground
                } else {
                    Capsule(style: .continuous)
                        .fill(isTranslucent ? KinoTheme.Palette.frost(0.14) : Color(hex: 0x1A1816).opacity(0.84))
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(
                                    isTranslucent ? KinoTheme.Palette.frostRim(0.14) : Color.white.opacity(0.08),
                                    lineWidth: 0.5
                                )
                        }
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .transaction { if reduceMotion { $0.animation = nil } }
    }

    @ViewBuilder
    private var selectedBackground: some View {
        let base = Capsule(style: .continuous)
            .fill(accent.actionGradient)
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.32), lineWidth: 0.6)
            }
        if let namespace, !reduceMotion {
            base.matchedGeometryEffect(id: matchID, in: namespace)
        } else {
            base
        }
    }
}

// MARK: - Telemetry & Status Pill Badge

public struct KinoTelemetryBadge: View {
    public enum Tone {
        case neutral
        case amber
        case live
        case online
    }

    public let text: String
    public let tone: Tone
    public let showDot: Bool

    public init(_ text: String, tone: Tone = .neutral, showDot: Bool = false) {
        self.text = text
        self.tone = tone
        self.showDot = showDot
    }

    private var foreground: Color {
        switch tone {
        case .neutral: return KinoTheme.Palette.textSecondary
        case .amber: return KinoTheme.Palette.vermilion
        case .live: return KinoTheme.Palette.liveRed
        case .online: return KinoTheme.Palette.onlineGreen
        }
    }

    private var dotColor: Color {
        switch tone {
        case .neutral: return KinoTheme.Palette.textTertiary
        case .amber: return KinoTheme.Palette.vermilion
        case .live: return KinoTheme.Palette.liveRed
        case .online: return KinoTheme.Palette.onlineGreen
        }
    }

    private var fillColor: Color {
        switch tone {
        case .neutral: return KinoTheme.Palette.frost(0.08)
        case .amber: return KinoTheme.Palette.amberGlow
        case .live: return KinoTheme.Palette.liveRed.opacity(0.14)
        case .online: return KinoTheme.Palette.onlineGreen.opacity(0.14)
        }
    }

    private var strokeColor: Color {
        switch tone {
        case .neutral: return KinoTheme.Palette.hairline
        case .amber: return KinoTheme.Palette.amberStroke
        case .live: return KinoTheme.Palette.liveRed.opacity(0.38)
        case .online: return KinoTheme.Palette.onlineGreen.opacity(0.35)
        }
    }

    public var body: some View {
        HStack(spacing: 5) {
            if showDot {
                Circle()
                    .fill(dotColor)
                    .frame(width: 5.5, height: 5.5)
            }
            Text(text)
                .font(KinoTheme.Typography.telemetry)
                .foregroundStyle(foreground)
        }
        .padding(.horizontal, 8.5)
        .padding(.vertical, 4)
        .background {
            Capsule(style: .continuous)
                .fill(fillColor)
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(strokeColor, lineWidth: 0.5)
                }
        }
    }
}

// MARK: - Section Header

public struct KinoSectionHeader: View {
    @Environment(\.kinoAccentPalette) private var sectionAccent
    public let title: String
    public let subtitle: String?
    public let badge: String?
    public let actionTitle: String?
    public let action: (() -> Void)?

    public init(
        _ title: String,
        subtitle: String? = nil,
        badge: String? = nil,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.badge = badge
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title)
                        .accessibilityAddTraits(.isHeader)
                        .font(KinoTheme.Typography.sectionTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)

                    if let badge, !badge.isEmpty {
                        Text(badge)
                            .font(.system(size: 11.5, weight: .medium, design: .rounded).monospacedDigit())
                            .foregroundStyle(KinoTheme.Palette.textTertiary)
                    }
                }
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
            }

            Spacer(minLength: 8)

            if let actionTitle, let action {
                Button {
                    KinoHaptics.shared.tap()
                    action()
                } label: {
                    HStack(spacing: 3) {
                        Text(actionTitle)
                            .font(KinoTheme.Typography.metaMedium)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(sectionAccent.bright)
                    .padding(.leading, 8)
                    .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                    .contentShape(Rectangle())
                }
                .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
            }
        }
    }
}

// MARK: - Precision Optical Brand Mark (Zero Animated-Shadow Jank)

public struct KinoBrandMark: View {
    public var size: CGFloat = 30
    @State private var emberPulse = false

    public init(size: CGFloat = 30) {
        self.size = size
    }

    public var body: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [Color(hex: 0x1A1E29), Color(hex: 0x0A0B0F)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            Circle()
                .strokeBorder(KinoTheme.Palette.glassRimGradient, lineWidth: max(0.75, size * 0.03))

            Circle()
                .inset(by: size * 0.17)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6)

            HStack(spacing: 0) {
                Capsule(style: .continuous)
                    .fill(Color(hex: 0xB6834D))
                    .frame(width: size * 0.20, height: size * 0.13)
                Rectangle()
                    .fill(Color(hex: 0xE6E7EC))
                    .frame(width: size * 0.24, height: size * 0.13)
                ZStack {
                    // Pure opacity + scale halo (zero offscreen shadow-radius thrash)
                    Circle()
                        .fill(KinoTheme.Palette.amber.opacity(0.45))
                        .frame(width: size * 0.28, height: size * 0.28)
                        .scaleEffect(emberPulse ? 1.35 : 0.85)
                        .opacity(emberPulse ? 0.65 : 0.20)
                    Circle()
                        .fill(KinoTheme.Palette.amberBright)
                        .frame(width: size * 0.15, height: size * 0.15)
                }
            }
            .rotationEffect(.degrees(-32))
        }
        .frame(width: size, height: size)
        .onAppear {
            emberPulse = false
        }
    }
}

// MARK: - Ambient Glow Card

public struct KinoAmbientGlowCard<Content: View>: View {
    @Environment(\.kinoGlassTheme) private var rawGlassTheme
    @Environment(\.colorScheme) private var kinoGlassScheme
    private var glassTheme: KinoGlassTheme { rawGlassTheme.resolved(for: kinoGlassScheme) }

    public let accent: Color
    public let content: () -> Content

    public init(accent: Color = KinoTheme.Palette.amber, @ViewBuilder content: @escaping () -> Content) {
        self.accent = accent
        self.content = content
    }

    public var body: some View {
        let isTranslucent = glassTheme.isLightGlass
        content()
            .background {
                ZStack(alignment: .topTrailing) {
                    Rectangle().fill(
                        glassTheme == .daylight
                            ? Color(hex: 0xFBF9F4).opacity(0.92)
                            : (isTranslucent ? Color(hex: 0x1A2230).opacity(0.76) : Color(hex: 0x1A1816).opacity(0.90))
                    )
                    RadialGradient(
                        colors: [accent.opacity(isTranslucent ? 0.22 : 0.16), Color.clear],
                        center: .topTrailing,
                        startRadius: 4,
                        endRadius: 230
                    )
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isTranslucent ? 0.12 : 0.05),
                            Color.clear
                        ],
                        startPoint: .top,
                        endPoint: .center
                    )
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(KinoTheme.Palette.glassRim(for: glassTheme).opacity(0.68), lineWidth: 0.5)
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(
                color: glassTheme == .daylight ? Color(hex: 0x2C2218).opacity(0.06) : Color.black.opacity(0.20),
                radius: 12,
                x: 0,
                y: 5
            )
    }
}

import SwiftUI

// MARK: - Dual-Theme Atmospheric Glass Backdrop

/// Full-bleed OLED cinema backdrop providing restrained tonal depth for frosted glass layers.
/// Rendered via `.drawingGroup(opaque: true)` into a single GPU texture — mounted ONCE at the root shell.
public struct ObsidianBackdrop: View {
    @Environment(\.kinoGlassTheme) private var rawGlassTheme
    @Environment(\.colorScheme) private var kinoGlassScheme
    private var glassTheme: KinoGlassTheme { rawGlassTheme.resolved(for: kinoGlassScheme) }
    @Environment(\.kinoAccentPalette) private var accentPalette
    public var accentIntensity: Double = 1.0

    public init(accentIntensity: Double = 1.0) {
        self.accentIntensity = accentIntensity
    }

    @ObservedObject private var ambient = KinoAmbientLight.shared

    public var body: some View {
        ZStack {
            switch glassTheme {
            case .daylight:
                daylightBackdrop
            case .translucent:
                translucentBackdrop
            case .obsidian:
                obsidianBackdrop
            }
        }
        .drawingGroup(opaque: true)
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.35), value: glassTheme)
        .animation(.easeInOut(duration: 0.35), value: accentPalette)
        .animation(.easeInOut(duration: 0.6), value: ambient.revision)
    }

    /// Claude-inspired warm alabaster paper canvas with a delicate warm-sand & terracotta editorial wash.
    private var daylightBackdrop: some View {
        let tone = ambient.tone
        return ZStack {
            LinearGradient(
                colors: [Color(hex: 0xF7F4EC), Color(hex: 0xF4F0E6), Color(hex: 0xEFEAE0)],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [(tone ?? Color(hex: 0xD9B99B)).opacity(0.11 * accentIntensity), Color.clear],
                center: UnitPoint(x: 0.12, y: 0.0),
                startRadius: 16,
                endRadius: 520
            )
            RadialGradient(
                colors: [Color(hex: 0xD4A882).opacity(0.08 * accentIntensity), Color.clear],
                center: UnitPoint(x: 0.92, y: 0.18),
                startRadius: 12,
                endRadius: 420
            )
            RadialGradient(
                colors: [Color(hex: 0xE2D3BC).opacity(0.14 * accentIntensity), Color.clear],
                center: UnitPoint(x: 0.5, y: 1.02),
                startRadius: 20,
                endRadius: 520
            )
        }
    }

    private var obsidianBackdrop: some View {
        ZStack {
            // Warm cinema charcoal canvas (rich, literary dark mode)
            LinearGradient(
                colors: [
                    Color(hex: 0x131210),
                    Color(hex: 0x171512),
                    Color(hex: 0x100F0D)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            // Restrained warm taupe top-left depth
            RadialGradient(
                colors: [
                    Color(hex: 0x3A3026, opacity: 0.22 * accentIntensity),
                    Color(hex: 0x241E18, opacity: 0.08 * accentIntensity),
                    Color.clear
                ],
                center: UnitPoint(x: 0.14, y: 0.04),
                startRadius: 12,
                endRadius: 460
            )

            // Restrained warm cinema projector terracotta bloom (top-right)
            RadialGradient(
                colors: [
                    Color(hex: 0xC96442, opacity: 0.12 * accentIntensity),
                    Color(hex: 0x7A4224, opacity: 0.04 * accentIntensity),
                    Color.clear
                ],
                center: UnitPoint(x: 0.88, y: 0.03),
                startRadius: 10,
                endRadius: 380
            )

            // Soft warm-umbra floor glow so floating dock subtly refracts depth
            RadialGradient(
                colors: [
                    Color(hex: 0x2D261F, opacity: 0.24 * accentIntensity),
                    Color.clear
                ],
                center: UnitPoint(x: 0.5, y: 0.98),
                startRadius: 20,
                endRadius: 480
            )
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

                    if glassTheme == .daylight {
                        // Tactile archival ivory paper card resting gently on warm alabaster canvas.
                        shape.fill(Color(hex: 0xFCFBF7).opacity(highlighted ? 0.96 : (liveBlur ? 0.72 : 0.88)))
                        shape.fill(
                            LinearGradient(
                                colors: [Color(hex: 0xFFFDF9).opacity(0.65), Color.clear],
                                startPoint: .top,
                                endPoint: UnitPoint(x: 0.5, y: 0.45)
                            )
                        )
                        shape.fill(
                            LinearGradient(
                                colors: [Color.clear, Color(hex: 0x6E5D4B).opacity(0.045)],
                                startPoint: UnitPoint(x: 0.5, y: 0.6),
                                endPoint: .bottom
                            )
                        )
                        if highlighted {
                            shape.fill(KinoTheme.Palette.amber.opacity(0.10))
                        }
                    } else if isTranslucent {
                        shape.fill(
                            Color.white
                                .opacity(liveBlur ? (highlighted ? 0.22 : 0.14) : (highlighted ? 0.22 : 0.13))
                        )
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(highlighted ? 0.22 : 0.16),
                                    Color.white.opacity(0.04),
                                    Color.clear
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        if highlighted {
                            shape.fill(KinoTheme.Palette.amber.opacity(0.16))
                        }
                    } else {
                        // Vertical depth: slightly lifted top, deeper base (reads as a physical slab, not a flat fill)
                        shape.fill(
                            LinearGradient(
                                colors: highlighted
                                    ? [Color(hex: 0x2B2722), Color(hex: 0x211E1A)]
                                    : [Color(hex: 0x211F1B), Color(hex: 0x181613)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .opacity(liveBlur ? min(0.60, max(0.30, tintOpacity * 0.60)) : smokedOpacity)
                        )
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(highlighted ? 0.10 : 0.065),
                                    Color.white.opacity(0.018),
                                    Color.clear
                                ],
                                startPoint: .top,
                                endPoint: UnitPoint(x: 0.5, y: 0.55)
                            )
                        )
                        // Soft contact shade along the bottom edge
                        shape.fill(
                            LinearGradient(
                                colors: [Color.clear, Color.black.opacity(0.16)],
                                startPoint: UnitPoint(x: 0.5, y: 0.6),
                                endPoint: .bottom
                            )
                        )
                        if highlighted {
                            shape.fill(KinoTheme.Palette.amberGlow.opacity(0.65))
                        }
                    }
                }
            }
            .overlay {
                shape.strokeBorder(
                    highlighted
                        ? AnyShapeStyle(
                            LinearGradient(
                                colors: [
                                    KinoTheme.Palette.amberBright.opacity(isTranslucent ? 0.65 : 0.52),
                                    KinoTheme.Palette.amber.opacity(0.22),
                                    Color.white.opacity(isTranslucent ? 0.22 : 0.08)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        : AnyShapeStyle(KinoTheme.Palette.glassRim(for: glassTheme)),
                    lineWidth: highlighted ? 0.8 : (isTranslucent ? 0.7 : 0.6)
                )
            }
            .overlay {
                // Inner specular edge: a 1pt top-lit highlight just inside the rim (machined-glass bevel)
                shape
                    .inset(by: 0.8)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(glassTheme == .daylight ? 0.9 : (isTranslucent ? 0.26 : 0.13)),
                                Color.white.opacity(0.0)
                            ],
                            startPoint: .top,
                            endPoint: UnitPoint(x: 0.5, y: 0.34)
                        ),
                        lineWidth: 0.9
                    )
                    .allowsHitTesting(false)
            }
            .clipShape(shape)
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

    public init(scale: CGFloat = 0.964, triggerHaptic: Bool = true) {
        self.scale = scale
        self.triggerHaptic = triggerHaptic
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .brightness(configuration.isPressed ? -0.06 : 0)
            .animation(KinoTheme.Motion.press, value: configuration.isPressed)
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
                .stroke(Color.white.opacity(0.14), lineWidth: lineWidth)
            Circle()
                .trim(from: 0.08, to: 0.72)
                .stroke(
                    AngularGradient(
                        colors: [KinoTheme.Palette.amber.opacity(0.05), KinoTheme.Palette.amber, KinoTheme.Palette.amberBright],
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(rotating ? 360 : 0))
        }
        .frame(width: size, height: size)
        .onAppear { syncAnimation(active: isTabActive) }
        .onChange(of: isTabActive) { active in syncAnimation(active: active) }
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
        .onAppear { syncAnimation(active: isTabActive) }
        .onChange(of: isTabActive) { active in syncAnimation(active: active) }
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
    @Environment(\.kinoIsTabActive) private var isTabActive
    public var color: Color = KinoTheme.Palette.liveRed
    public var size: CGFloat = 6
    @State private var pulsing = false

    public init(color: Color = KinoTheme.Palette.liveRed, size: CGFloat = 6) {
        self.color = color
        self.size = size
    }

    public var body: some View {
        ZStack {
            Circle()
                .fill(color.opacity(0.45))
                .frame(width: size, height: size)
                .scaleEffect(pulsing ? 2.1 : 1.0)
                .opacity(pulsing ? 0.0 : 0.72)
            Circle()
                .fill(color)
                .frame(width: size, height: size)
        }
        .frame(width: size * 1.6, height: size * 1.6)
        .onAppear { syncAnimation(active: isTabActive) }
        .onChange(of: isTabActive) { active in syncAnimation(active: active) }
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
    @Environment(\.kinoIsTabActive) private var isTabActive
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
                .frame(width: 2.2, height: animate ? height : height * 0.35)
                .animation(animate ? .easeInOut(duration: 0.42).repeatForever(autoreverses: true) : .linear(duration: 0.01), value: animate)
            Capsule(style: .continuous)
                .fill(color)
                .frame(width: 2.2, height: animate ? height * 0.45 : height)
                .animation(animate ? .easeInOut(duration: 0.36).repeatForever(autoreverses: true).delay(0.12) : .linear(duration: 0.01), value: animate)
            Capsule(style: .continuous)
                .fill(color)
                .frame(width: 2.2, height: animate ? height * 0.85 : height * 0.28)
                .animation(animate ? .easeInOut(duration: 0.48).repeatForever(autoreverses: true).delay(0.22) : .linear(duration: 0.01), value: animate)
        }
        .frame(height: height, alignment: .bottom)
        .onAppear { animate = isTabActive }
        .onChange(of: isTabActive) { active in animate = active }
        .onDisappear { animate = false }
    }
}

/// Ultra-lightweight GPU opacity breath for loading skeletons (zero GeometryReader per cell).
public struct KinoShimmerModifier: ViewModifier {
    @Environment(\.kinoIsTabActive) private var isTabActive
    @State private var dim = false

    public func body(content: Content) -> some View {
        content
            .opacity(dim ? 0.48 : 0.96)
            .onAppear { syncAnimation(active: isTabActive) }
            .onChange(of: isTabActive) { active in syncAnimation(active: active) }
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
                    .font(.system(size: 13.5, weight: .semibold))
            }
            .foregroundStyle(Color(hex: 0x0A0B0E))
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background {
                Capsule(style: .continuous)
                    .fill(KinoTheme.Palette.amberButtonGradient)
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.6)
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
                    .font(.system(size: 13.5, weight: .medium))
            }
            .foregroundStyle(KinoTheme.Palette.textPrimary)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background {
                Capsule(style: .continuous)
                    .fill(
                        isTranslucent
                            ? KinoTheme.Palette.frost(0.14)
                            : Color(hex: 0x151924).opacity(0.84)
                    )
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(KinoTheme.Palette.glassRim(for: glassTheme), lineWidth: isTranslucent ? 0.75 : 0.65)
                    }
            }
        }
        .buttonStyle(KinoPressButtonStyle())
    }
}

// MARK: - Interactive Filter Pill (120Hz Zero-Blur Optical Pill)

public struct KinoFilterPill: View {
    @Environment(\.kinoGlassTheme) private var rawGlassTheme
    @Environment(\.colorScheme) private var kinoGlassScheme
    private var glassTheme: KinoGlassTheme { rawGlassTheme.resolved(for: kinoGlassScheme) }

    public let title: String
    public let icon: String?
    public let isSelected: Bool
    public let namespace: Namespace.ID?
    public let matchID: String
    public let action: () -> Void

    public init(
        title: String,
        icon: String? = nil,
        isSelected: Bool,
        namespace: Namespace.ID? = nil,
        matchID: String = "activePill",
        action: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.isSelected = isSelected
        self.namespace = namespace
        self.matchID = matchID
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
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                }
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? Color(hex: 0x0A0B0E) : KinoTheme.Palette.ink.opacity(isTranslucent ? 0.88 : 0.74))
            .padding(.horizontal, 14)
            .padding(.vertical, 7.5)
            .background {
                if isSelected {
                    selectedBackground
                } else {
                    Capsule(style: .continuous)
                        .fill(isTranslucent ? KinoTheme.Palette.frost(0.13) : Color(hex: 0x12151E).opacity(0.82))
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(
                                    isTranslucent ? KinoTheme.Palette.frostRim(0.16) : Color.white.opacity(0.08),
                                    lineWidth: 0.55
                                )
                        }
                }
            }
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
    }

    @ViewBuilder
    private var selectedBackground: some View {
        let base = Capsule(style: .continuous)
            .fill(KinoTheme.Palette.amberButtonGradient)
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.32), lineWidth: 0.6)
            }
        if let namespace {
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
        case .amber: return KinoTheme.Palette.amberBright
        case .live: return Color(hex: 0xFF8A8A)
        case .online: return KinoTheme.Palette.onlineGreen
        }
    }

    private var dotColor: Color {
        switch tone {
        case .neutral: return KinoTheme.Palette.textTertiary
        case .amber: return KinoTheme.Palette.amber
        case .live: return KinoTheme.Palette.liveRed
        case .online: return KinoTheme.Palette.onlineGreen
        }
    }

    private var fillColor: Color {
        switch tone {
        case .neutral: return Color.white.opacity(0.07)
        case .amber: return KinoTheme.Palette.amberGlow
        case .live: return KinoTheme.Palette.liveRed.opacity(0.18)
        case .online: return KinoTheme.Palette.onlineGreen.opacity(0.16)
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
                HStack(spacing: 8) {
                    Text(title)
                        .font(KinoTheme.Typography.sectionTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)

                    if let badge {
                        KinoTelemetryBadge(badge, tone: .neutral)
                    }
                }
                if let subtitle {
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
                    .foregroundStyle(KinoTheme.Palette.amber)
                }
                .buttonStyle(.plain)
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
                            ? Color.white.opacity(0.70)
                            : (isTranslucent ? Color(hex: 0x162134).opacity(0.76) : Color(hex: 0x0E1119).opacity(0.86))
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
                RoundedRectangle(cornerRadius: KinoTheme.Radius.large, style: .continuous)
                    .strokeBorder(KinoTheme.Palette.glassRim(for: glassTheme), lineWidth: isTranslucent ? 0.8 : 0.65)
            }
            .clipShape(RoundedRectangle(cornerRadius: KinoTheme.Radius.large, style: .continuous))
    }
}

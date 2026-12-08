import SwiftUI

// MARK: - Dual-Theme Atmospheric Glass Backdrop

/// Full-bleed atmospheric backdrop providing tonal light fields that refract through frosted glass layers.
/// Rendered via `.drawingGroup()` into a single GPU layer for zero-jank 120Hz scrolling and tab transitions.
public struct ObsidianBackdrop: View {
    @Environment(\.kinoGlassTheme) private var glassTheme
    public var accentIntensity: Double = 1.0

    public init(accentIntensity: Double = 1.0) {
        self.accentIntensity = accentIntensity
    }

    public var body: some View {
        ZStack {
            if glassTheme == .translucent {
                translucentBackdrop
            } else {
                obsidianBackdrop
            }
        }
        .drawingGroup(opaque: true)
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.35), value: glassTheme)
    }

    private var obsidianBackdrop: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(hex: 0x050609),
                    Color(hex: 0x080A10),
                    Color(hex: 0x050609)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Cool slate-sapphire atmospheric depth behind top-left smoked glass
            RadialGradient(
                colors: [
                    Color(hex: 0x263A60, opacity: 0.34 * accentIntensity),
                    Color(hex: 0x141D30, opacity: 0.14 * accentIntensity),
                    Color.clear
                ],
                center: UnitPoint(x: 0.14, y: 0.08),
                startRadius: 10,
                endRadius: 480
            )

            // Warm smoked-amber optical refraction lobe behind top-right controls
            RadialGradient(
                colors: [
                    Color(hex: 0xD9964B, opacity: 0.17 * accentIntensity),
                    Color(hex: 0x7A4B1E, opacity: 0.06 * accentIntensity),
                    Color.clear
                ],
                center: UnitPoint(x: 0.88, y: 0.04),
                startRadius: 8,
                endRadius: 420
            )

            // Subtle lower-center midnight indigo bloom so bottom glass dock/cards refract depth
            RadialGradient(
                colors: [
                    Color(hex: 0x1D2944, opacity: 0.30 * accentIntensity),
                    Color(hex: 0x0E1422, opacity: 0.10 * accentIntensity),
                    Color.clear
                ],
                center: UnitPoint(x: 0.52, y: 0.96),
                startRadius: 20,
                endRadius: 520
            )

            // Subtle specular horizon sheen
            LinearGradient(
                colors: [
                    Color.white.opacity(0.035),
                    Color.clear
                ],
                startPoint: .top,
                endPoint: UnitPoint(x: 0.5, y: 0.26)
            )
        }
    }

    private var translucentBackdrop: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(hex: 0x111827),
                    Color(hex: 0x182336),
                    Color(hex: 0x0F1724)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Luminous glacial-blue light field (top-left)
            RadialGradient(
                colors: [
                    Color(hex: 0x6AA7E4, opacity: 0.32 * accentIntensity),
                    Color(hex: 0x3A6294, opacity: 0.12 * accentIntensity),
                    Color.clear
                ],
                center: UnitPoint(x: 0.12, y: 0.10),
                startRadius: 16,
                endRadius: 520
            )

            // Soft champagne-amber prism glow (top-right)
            RadialGradient(
                colors: [
                    Color(hex: 0xEBC084, opacity: 0.22 * accentIntensity),
                    Color(hex: 0xB88242, opacity: 0.07 * accentIntensity),
                    Color.clear
                ],
                center: UnitPoint(x: 0.88, y: 0.12),
                startRadius: 12,
                endRadius: 440
            )

            // Pearl-silver mist bloom (center-right)
            RadialGradient(
                colors: [
                    Color(hex: 0x99B2DC, opacity: 0.22 * accentIntensity),
                    Color(hex: 0x4A638A, opacity: 0.08 * accentIntensity),
                    Color.clear
                ],
                center: UnitPoint(x: 0.72, y: 0.62),
                startRadius: 20,
                endRadius: 480
            )

            // Lower-left crystalline depth bloom
            RadialGradient(
                colors: [
                    Color(hex: 0x4D78B8, opacity: 0.26 * accentIntensity),
                    Color.clear
                ],
                center: UnitPoint(x: 0.22, y: 0.94),
                startRadius: 16,
                endRadius: 460
            )
        }
    }
}

// MARK: - Precision Frosted Glass Modifier

public struct KinoGlassModifier: ViewModifier {
    @Environment(\.kinoGlassTheme) private var glassTheme

    public var cornerRadius: CGFloat
    public var material: Material
    public var tintOpacity: Double
    public var highlighted: Bool

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let isTranslucent = glassTheme == .translucent
        // Calibrate tint so native UIVisualEffectView blur actually breathes in both themes
        let smokedOpacity = min(0.56, max(0.24, tintOpacity * 0.56))

        content
            .background {
                ZStack {
                    shape.fill(material)

                    if isTranslucent {
                        shape.fill(Color(hex: 0x0E1522).opacity(highlighted ? 0.22 : 0.16))
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(highlighted ? 0.20 : 0.14),
                                    Color.white.opacity(0.05),
                                    Color.white.opacity(0.02)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        if highlighted {
                            shape.fill(KinoTheme.Palette.amber.opacity(0.14))
                        }
                    } else {
                        shape.fill(
                            (highlighted ? Color(hex: 0x161B26) : Color(hex: 0x0B0E15))
                                .opacity(smokedOpacity)
                        )
                        // Subtle top-lit smoked-glass sheen giving dark glass tangible physical depth
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(highlighted ? 0.11 : 0.075),
                                    Color.white.opacity(0.015),
                                    Color.clear
                                ],
                                startPoint: .top,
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
                                    Color.white.opacity(isTranslucent ? 0.24 : 0.10)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        : AnyShapeStyle(KinoTheme.Palette.glassRim(for: glassTheme)),
                    lineWidth: highlighted ? 0.85 : (isTranslucent ? 0.75 : 0.65)
                )
            }
            .clipShape(shape)
    }
}

public extension View {
    /// Applies Lgerkino's obsidian frosted-glass surface with top specular rim lighting.
    func kinoGlassCard(
        cornerRadius: CGFloat = KinoTheme.Radius.medium,
        material: Material = .ultraThinMaterial,
        tintOpacity: Double = 0.68,
        highlighted: Bool = false
    ) -> some View {
        modifier(
            KinoGlassModifier(
                cornerRadius: cornerRadius,
                material: material,
                tintOpacity: tintOpacity,
                highlighted: highlighted
            )
        )
    }
}

// MARK: - Tactile Zero-Delay Button Style

public struct KinoPressButtonStyle: ButtonStyle {
    public var scale: CGFloat = 0.962
    public var triggerHaptic: Bool = true

    public init(scale: CGFloat = 0.962, triggerHaptic: Bool = true) {
        self.scale = scale
        self.triggerHaptic = triggerHaptic
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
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

// MARK: - Micro-Animations (Orbital Spinner, Breathing Live Dot, Playing Wave, Shimmer)

/// Minimalist rotating Warm Amber orbital spinner for ultra-clean buffering states.
public struct KinoOrbitSpinner: View {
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
        .onAppear {
            withAnimation(.linear(duration: 0.85).repeatForever(autoreverses: false)) {
                rotating = true
            }
        }
    }
}

/// Breathing status dot with subtle halo pulse for LIVE & active stream indicators.
public struct KinoPulseDot: View {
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
                .opacity(pulsing ? 0.0 : 0.75)
            Circle()
                .fill(color)
                .frame(width: size, height: size)
        }
        .frame(width: size * 1.6, height: size * 1.6)
        .onAppear {
            withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) {
                pulsing = true
            }
        }
    }
}

/// Animated 3-bar cinema equalizer wave indicating active playback.
public struct KinoPlayingWaveView: View {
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
                .animation(.easeInOut(duration: 0.42).repeatForever(autoreverses: true), value: animate)
            Capsule(style: .continuous)
                .fill(color)
                .frame(width: 2.2, height: animate ? height * 0.45 : height)
                .animation(.easeInOut(duration: 0.36).repeatForever(autoreverses: true).delay(0.12), value: animate)
            Capsule(style: .continuous)
                .fill(color)
                .frame(width: 2.2, height: animate ? height * 0.85 : height * 0.28)
                .animation(.easeInOut(duration: 0.48).repeatForever(autoreverses: true).delay(0.22), value: animate)
        }
        .frame(height: height, alignment: .bottom)
        .onAppear { animate = true }
    }
}

/// GPU-lightweight diagonal shimmer sweep for loading skeletons.
public struct KinoShimmerModifier: ViewModifier {
    @State private var phase: CGFloat = -0.8

    public func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { geo in
                    LinearGradient(
                        colors: [
                            Color.clear,
                            Color.white.opacity(0.09),
                            Color.clear
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .frame(width: max(geo.size.width * 0.8, 60))
                    .offset(x: phase * geo.size.width)
                }
                .clipped()
                .allowsHitTesting(false)
            }
            .onAppear {
                withAnimation(.linear(duration: 1.35).repeatForever(autoreverses: false)) {
                    phase = 1.4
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
                        .font(.system(size: 13, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
            }
            .foregroundStyle(Color(hex: 0x0B0C10))
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background {
                Capsule(style: .continuous)
                    .fill(KinoTheme.Palette.amberButtonGradient)
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(Color.white.opacity(0.32), lineWidth: 0.6)
                    }
                    .shadow(color: KinoTheme.Palette.amber.opacity(0.28), radius: 14, x: 0, y: 6)
            }
        }
        .buttonStyle(KinoPressButtonStyle())
    }
}

// MARK: - Secondary Frosted Glass Capsule Button

public struct KinoGlassButton: View {
    @Environment(\.kinoGlassTheme) private var glassTheme

    public let title: String
    public let icon: String?
    public let action: () -> Void

    public init(_ title: String, icon: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.action = action
    }

    public var body: some View {
        let isTranslucent = glassTheme == .translucent
        Button(action: action) {
            HStack(spacing: 7) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .medium))
                }
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
            }
            .foregroundStyle(KinoTheme.Palette.textPrimary)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background {
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay {
                        Capsule(style: .continuous)
                            .fill(
                                isTranslucent
                                    ? Color.white.opacity(0.11)
                                    : Color(hex: 0x141822).opacity(0.46)
                            )
                    }
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(KinoTheme.Palette.glassRim(for: glassTheme), lineWidth: isTranslucent ? 0.75 : 0.65)
                    }
            }
        }
        .buttonStyle(KinoPressButtonStyle())
    }
}

// MARK: - Interactive Filter Pill

public struct KinoFilterPill: View {
    @Environment(\.kinoGlassTheme) private var glassTheme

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
        let isTranslucent = glassTheme == .translucent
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
            .foregroundStyle(isSelected ? KinoTheme.Palette.amberBright : KinoTheme.Palette.textSecondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 7.5)
            .background {
                if isSelected {
                    selectedBackground
                } else {
                    Capsule(style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay {
                            Capsule(style: .continuous)
                                .fill(isTranslucent ? Color.white.opacity(0.07) : Color(hex: 0x0D1018).opacity(0.44))
                        }
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(
                                    isTranslucent ? Color.white.opacity(0.18) : Color.white.opacity(0.09),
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
        let isTranslucent = glassTheme == .translucent
        let base = Capsule(style: .continuous)
            .fill(.ultraThinMaterial)
            .overlay {
                Capsule(style: .continuous)
                    .fill(KinoTheme.Palette.amber.opacity(isTranslucent ? 0.22 : 0.16))
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                KinoTheme.Palette.amberBright.opacity(isTranslucent ? 0.72 : 0.55),
                                KinoTheme.Palette.amber.opacity(0.24)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.8
                    )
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
        case .neutral: return Color.white.opacity(0.06)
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
                    .shadow(color: dotColor.opacity(0.75), radius: 3)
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

// MARK: - Precision Optical Brand Mark (Echoes the AppIcon DNA)

public struct KinoBrandMark: View {
    public var size: CGFloat = 30
    @State private var emberPulse = false

    public init(size: CGFloat = 30) {
        self.size = size
    }

    public var body: some View {
        ZStack {
            // Recessed obsidian optical disk
            Circle()
                .fill(
                    LinearGradient(
                        colors: [Color(hex: 0x181B24), Color(hex: 0x0B0C10)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            // Outer industrial precision bezel
            Circle()
                .strokeBorder(KinoTheme.Palette.glassRimGradient, lineWidth: max(0.75, size * 0.03))

            // Inner optical lens ring
            Circle()
                .inset(by: size * 0.17)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6)

            // Minimal angled retro cigarette silhouette + softly breathing warm amber ember
            HStack(spacing: 0) {
                Capsule(style: .continuous)
                    .fill(Color(hex: 0xB6834D))
                    .frame(width: size * 0.20, height: size * 0.13)
                Rectangle()
                    .fill(Color(hex: 0xE6E7EC))
                    .frame(width: size * 0.24, height: size * 0.13)
                Circle()
                    .fill(KinoTheme.Palette.amberBright)
                    .frame(width: size * 0.15, height: size * 0.15)
                    .shadow(
                        color: KinoTheme.Palette.amber.opacity(emberPulse ? 1.0 : 0.55),
                        radius: emberPulse ? size * 0.20 : size * 0.10
                    )
                    .scaleEffect(emberPulse ? 1.12 : 0.94)
            }
            .rotationEffect(.degrees(-32))
        }
        .frame(width: size, height: size)
        .shadow(color: Color.black.opacity(0.45), radius: 8, x: 0, y: 4)
        .onAppear {
            withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) {
                emberPulse = true
            }
        }
    }
}

// MARK: - Subtle Shimmer Surface for Architectural Placeholders

public struct KinoAmbientGlowCard<Content: View>: View {
    @Environment(\.kinoGlassTheme) private var glassTheme

    public let accent: Color
    public let content: () -> Content

    public init(accent: Color = KinoTheme.Palette.amber, @ViewBuilder content: @escaping () -> Content) {
        self.accent = accent
        self.content = content
    }

    public var body: some View {
        let isTranslucent = glassTheme == .translucent
        content()
            .background {
                ZStack(alignment: .topTrailing) {
                    Rectangle().fill(.ultraThinMaterial)
                    Rectangle().fill(
                        isTranslucent
                            ? Color.white.opacity(0.08)
                            : Color(hex: 0x0B0E15).opacity(0.45)
                    )
                    RadialGradient(
                        colors: [accent.opacity(isTranslucent ? 0.20 : 0.16), Color.clear],
                        center: .topTrailing,
                        startRadius: 4,
                        endRadius: 230
                    )
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isTranslucent ? 0.14 : 0.06),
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

import SwiftUI

// MARK: - Obsidian Atmospheric Backdrop

/// Full-bleed obsidian canvas with subtle top optical sheen and vignette.
public struct ObsidianBackdrop: View {
    public var accentIntensity: Double = 1.0

    public init(accentIntensity: Double = 1.0) {
        self.accentIntensity = accentIntensity
    }

    public var body: some View {
        ZStack {
            KinoTheme.Palette.canvas

            KinoTheme.Palette.ambientBackdropGradient
                .opacity(accentIntensity)

            // Ultra-subtle industrial horizontal horizon line near top edge
            LinearGradient(
                colors: [
                    Color.white.opacity(0.025),
                    Color.clear
                ],
                startPoint: .top,
                endPoint: UnitPoint(x: 0.5, y: 0.28)
            )
        }
        .ignoresSafeArea()
    }
}

// MARK: - Precision Frosted Glass Modifier

public struct KinoGlassModifier: ViewModifier {
    public var cornerRadius: CGFloat
    public var material: Material
    public var tintOpacity: Double
    public var highlighted: Bool

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(material)
                    shape.fill(
                        (highlighted ? KinoTheme.Palette.surfaceElevated : KinoTheme.Palette.surface)
                            .opacity(tintOpacity)
                    )
                    if highlighted {
                        shape.fill(KinoTheme.Palette.amberGlow.opacity(0.55))
                    }
                }
            }
            .overlay {
                shape.strokeBorder(
                    highlighted
                        ? AnyShapeStyle(KinoTheme.Palette.amberStroke)
                        : AnyShapeStyle(KinoTheme.Palette.glassRimGradient),
                    lineWidth: highlighted ? 0.8 : 0.6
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

// MARK: - Tactile Button Style

public struct KinoPressButtonStyle: ButtonStyle {
    public var scale: CGFloat = 0.968
    public var triggerHaptic: Bool = true

    public init(scale: CGFloat = 0.968, triggerHaptic: Bool = true) {
        self.scale = scale
        self.triggerHaptic = triggerHaptic
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .opacity(configuration.isPressed ? 0.90 : 1.0)
            .animation(KinoTheme.Motion.press, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { pressed in
                if pressed && triggerHaptic {
                    Task { @MainActor in
                        KinoHaptics.shared.tap()
                    }
                }
            }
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
                            .fill(KinoTheme.Palette.surfaceElevated.opacity(0.62))
                    }
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(KinoTheme.Palette.glassRimGradient, lineWidth: 0.6)
                    }
            }
        }
        .buttonStyle(KinoPressButtonStyle())
    }
}

// MARK: - Interactive Filter Pill

public struct KinoFilterPill: View {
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
                        .fill(KinoTheme.Palette.surface.opacity(0.75))
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.5)
                        }
                }
            }
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
    }

    @ViewBuilder
    private var selectedBackground: some View {
        let base = Capsule(style: .continuous)
            .fill(KinoTheme.Palette.amberGlow)
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(KinoTheme.Palette.amberStroke, lineWidth: 0.75)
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

            // Minimal angled retro cigarette silhouette + warm amber ember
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
                    .shadow(color: KinoTheme.Palette.amber.opacity(0.9), radius: size * 0.14)
            }
            .rotationEffect(.degrees(-32))
        }
        .frame(width: size, height: size)
        .shadow(color: Color.black.opacity(0.45), radius: 8, x: 0, y: 4)
    }
}

// MARK: - Subtle Shimmer Surface for Architectural Placeholders

public struct KinoAmbientGlowCard<Content: View>: View {
    public let accent: Color
    public let content: () -> Content

    public init(accent: Color = KinoTheme.Palette.amber, @ViewBuilder content: @escaping () -> Content) {
        self.accent = accent
        self.content = content
    }

    public var body: some View {
        content()
            .background {
                ZStack(alignment: .topTrailing) {
                    KinoTheme.Palette.surface
                    RadialGradient(
                        colors: [accent.opacity(0.14), Color.clear],
                        center: .topTrailing,
                        startRadius: 4,
                        endRadius: 210
                    )
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: KinoTheme.Radius.large, style: .continuous)
                    .strokeBorder(KinoTheme.Palette.glassRimGradient, lineWidth: 0.65)
            }
            .clipShape(RoundedRectangle(cornerRadius: KinoTheme.Radius.large, style: .continuous))
    }
}

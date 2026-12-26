import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - iOS 26 Native Liquid Glass Container & Modifiers (with iOS 16-18 Frosted Glass Fallback)

/// Groups adjacent Liquid Glass elements so they optically merge on iOS 26+ via `GlassEffectContainer`.
public struct KinoGlassGroup<Content: View>: View {
    public var spacing: CGFloat?
    @ViewBuilder public var content: Content

    public init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
    }
}

public extension View {
    /// Applies native iOS 26 `.glassEffect` when available, falling back to crystal-clear frosted glass on iOS 16-18.
    @ViewBuilder
    func kinoLiquidGlass<S: InsettableShape>(
        tint: Color? = nil,
        interactive: Bool = false,
        clear: Bool = false,
        in shape: S
    ) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(
                KinoGlassBuilder.makeGlass(tint: tint, interactive: interactive, clear: clear),
                in: shape
            )
        } else {
            self.background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    if let tint {
                        shape.fill(tint.opacity(clear ? 0.12 : 0.20))
                    } else if !clear {
                        shape.fill(
                            KinoDynamicColor.make(
                                dark: 0x1A1816,
                                darkOpacity: 0.28,
                                light: 0xFBF9F4,
                                lightOpacity: 0.42
                            )
                        )
                    }
                    // Double micro-border: inner top edge highlight (0.5pt white @ 65%)
                    shape.inset(by: 0.5).strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(clear ? 0.55 : 0.65),
                                Color.white.opacity(0.08),
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.5
                    )
                    // Outer micro-border: 0.5pt warm charcoal @ 8% on light / subtle light on dark
                    shape.strokeBorder(
                        KinoDynamicColor.make(
                            dark: 0xF4F0E8,
                            darkOpacity: 0.14,
                            light: 0x1F1C19,
                            lightOpacity: 0.08
                        ),
                        lineWidth: 0.5
                    )
                }
            }
            .clipShape(shape)
        }
    }

    /// Associates a Liquid Glass element with a morphing namespace ID on iOS 26+ (no-op on iOS 16-18).
    @ViewBuilder
    func kinoGlassEffectID<ID: Hashable & Sendable>(_ id: ID, in namespace: Namespace.ID) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffectID(id, in: namespace)
        } else {
            self
        }
    }

    /// Unified capsule chrome group (e.g. top-right filter/search capsule or player control pill).
    func kinoChromeCapsuleGroup(padding: CGFloat = 4, tint: Color? = nil, clear: Bool = false) -> some View {
        self.padding(padding)
            .kinoLiquidGlass(tint: tint, interactive: true, clear: clear, in: Capsule(style: .continuous))
    }
}

@available(iOS 26.0, *)
private enum KinoGlassBuilder {
    static func makeGlass(tint: Color?, interactive: Bool, clear: Bool = false) -> Glass {
        var glass = clear ? Glass.clear : Glass.regular
        if let tint {
            glass = glass.tint(tint)
        }
        if interactive {
            glass = glass.interactive()
        }
        return glass
    }
}

// MARK: - Circular Action Plate Button (48x48pt WatchPage Style)

/// Circular 48x48pt Liquid Glass action button with bottom count/label (mirrors Yingxia WatchPage action plates).
public struct KinoWatchPlateButton: View {
    public let systemImage: String
    public let label: String
    public var isActive: Bool = false
    public var activeTint: Color = KinoTheme.Palette.vermilion
    public var inkColor: Color = .white
    public let action: () -> Void

    public init(
        systemImage: String,
        label: String,
        isActive: Bool = false,
        activeTint: Color = KinoTheme.Palette.vermilion,
        inkColor: Color = .white,
        action: @escaping () -> Void
    ) {
        self.systemImage = systemImage
        self.label = label
        self.isActive = isActive
        self.activeTint = activeTint
        self.inkColor = inkColor
        self.action = action
    }

    public var body: some View {
        Button {
            KinoHaptics.shared.tap()
            action()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(isActive ? activeTint : inkColor)
                    .frame(width: 48, height: 48)
                    .kinoLiquidGlass(
                        tint: isActive ? activeTint.opacity(0.45) : nil,
                        interactive: true,
                        in: Circle()
                    )

                Text(label)
                    .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(isActive ? activeTint : inkColor.opacity(0.82))
                    .lineLimit(1)
            }
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.94, triggerHaptic: false))
    }
}

// MARK: - Prominent Liquid Glass Capsule CTA Button

/// High-contrast accent-tinted Liquid Glass capsule button for hero "Continue / Play" actions.
public struct KinoCapsulePlayButton: View {
    public let title: String
    public var systemImage: String = "play.fill"
    public var accentColor: Color
    public let action: () -> Void

    public init(
        title: String,
        systemImage: String = "play.fill",
        accentColor: Color,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.accentColor = accentColor
        self.action = action
    }

    public var body: some View {
        Button {
            KinoHaptics.shared.tap()
            action()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .bold))
                Text(title)
                    .font(.system(size: 15.5, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .frame(minHeight: 46)
            .background(
                Capsule(style: .continuous)
                    .fill(accentColor.opacity(0.86))
            )
            .kinoLiquidGlass(tint: accentColor, interactive: true, in: Capsule(style: .continuous))
            .shadow(color: accentColor.opacity(0.20), radius: 8, x: 0, y: 3)
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
    }
}

public extension View {
    /// iOS 26 soft scroll-edge so scrolling content dissolves cleanly under top & bottom Liquid Glass chrome.
    @ViewBuilder
    func kinoSoftScrollEdge(edges: Edge.Set = .vertical) -> some View {
        if #available(iOS 26.0, *) {
            self.scrollEdgeEffectStyle(.soft, for: edges)
        } else {
            self
        }
    }
}

#if canImport(UIKit)
/// GPU-composited capsule shadow backed by an explicit `CALayer.shadowPath`.
/// Casting shadows directly on a live `.material` / `UIVisualEffectView` forces an offscreen
/// alpha-mask pass on every scroll frame; a pre-computed `shadowPath` eliminates that pass entirely.
public struct KinoStaticCapsuleShadow: UIViewRepresentable {
    public var opacity: Float
    public var radius: CGFloat
    public var yOffset: CGFloat

    public init(opacity: Float = 0.24, radius: CGFloat = 14, yOffset: CGFloat = 6) {
        self.opacity = opacity
        self.radius = radius
        self.yOffset = yOffset
    }

    public func makeUIView(context: Context) -> ShadowPathView {
        let view = ShadowPathView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    public func updateUIView(_ uiView: ShadowPathView, context: Context) {
        uiView.apply(opacity: opacity, radius: radius, yOffset: yOffset)
    }

    public final class ShadowPathView: UIView {
        private var lastBounds: CGRect = .zero

        func apply(opacity: Float, radius: CGFloat, yOffset: CGFloat) {
            layer.shadowColor = UIColor.black.cgColor
            layer.shadowOpacity = opacity
            layer.shadowRadius = radius
            layer.shadowOffset = CGSize(width: 0, height: yOffset)
            updatePathIfNeeded()
        }

        public override func layoutSubviews() {
            super.layoutSubviews()
            updatePathIfNeeded()
        }

        private func updatePathIfNeeded() {
            guard bounds.width > 0, bounds.height > 0, bounds != lastBounds else { return }
            lastBounds = bounds
            layer.shadowPath = UIBezierPath(
                roundedRect: bounds,
                cornerRadius: bounds.height * 0.5
            ).cgPath
        }
    }
}
#endif

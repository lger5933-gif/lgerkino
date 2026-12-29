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

private struct KinoLiquidSurface<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    @Environment(\.kinoGlassTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    let tint: Color?
    let interactive: Bool
    let clear: Bool
    let shape: S

    private var supportsNativeGlass: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }

    func body(content: Content) -> some View {
        let role: KinoGlassRole = interactive ? .card : .navigation
        let resolved = theme.resolved(for: scheme)
        if KinoGlassRole.materialPath(solid: solid, native: supportsNativeGlass) == .solid {
            content.background {
                shape.fill(role.base(scheme == .dark ? .obsidian : .daylight))
                if let tint { shape.fill(tint.opacity(0.16)) }
            }
        } else if #available(iOS 26.0, *) {
            content.glassEffect(
                KinoGlassBuilder.makeGlass(tint: tint, interactive: interactive && enabled && !reduceMotion),
                in: shape
            )
        } else {
            content.background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill((tint ?? role.base(resolved)).opacity(clear ? 0.14 : 0.36))
                    shape.fill(LinearGradient(colors: [.white.opacity(0.19), .clear, .black.opacity(0.045)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
                    shape.strokeBorder(KinoTheme.Palette.glassRim(for: resolved), lineWidth: 1)
                }
            }
        }
    }
}

public extension View {
    /// Applies native iOS 26 `.glassEffect` when available, falling back to crystal-clear frosted glass on iOS 16-18.
    @ViewBuilder
    func kinoLiquidGlass<S: InsettableShape>(
        tint: Color? = nil,
        interactive: Bool = false,
        clear: Bool = true,
        in shape: S
    ) -> some View {
        modifier(KinoLiquidSurface(tint: tint, interactive: interactive, clear: clear, shape: shape))
    }

    @ViewBuilder
    func kinoGlassEffectID<ID: Hashable & Sendable>(_ id: ID, in namespace: Namespace.ID) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffectID(id, in: namespace)
        } else {
            self
        }
    }

    /// Unified capsule chrome group (e.g. top-right filter/search capsule or player control pill).
    func kinoChromeCapsuleGroup(padding: CGFloat = 4, tint: Color? = nil, clear: Bool = true) -> some View {
        self.padding(padding)
            .kinoLiquidGlass(tint: tint, interactive: true, clear: clear, in: Capsule(style: .continuous))
    }
}

@available(iOS 26.0, *)
private enum KinoGlassBuilder {
    static func makeGlass(tint: Color?, interactive: Bool) -> Glass {
        var glass = Glass.clear
        if let tint {
            glass = glass.tint(tint)
        }
        if interactive {
            glass = glass.interactive()
        }
        return glass
    }
}

/// Keep all labels outside the glass container so the moving lens samples
/// the underlying scene without refracting text or accessibility content.
struct KinoGlassSelectionRail<Lens: View>: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.accessibilityReduceTransparency) private var solid
    let count: Int
    let active: Int
    let spacing: CGFloat
    @ViewBuilder let lens: () -> Lens

    var body: some View {
        // Keep one glass surface mounted while scrubbing. Animate its leading
        // inset locally, without removing and recreating a lens in every slot.
        GeometryReader { proxy in
            if let track = KinoLayoutMetrics.SelectionTrack(width: proxy.size.width, count: count, spacing: spacing),
               active >= 0, active < count {
                KinoGlassGroup(spacing: 4) {
                    lens()
                        .frame(width: track.slotWidth, height: proxy.size.height)
                        .overlay {
                            if differentiate || solid || contrast == .increased {
                                Capsule().strokeBorder(Color.primary.opacity(contrast == .increased ? 0.68 : 0.38), lineWidth: 1.5)
                            }
                        }
                        .padding(.leading, CGFloat(active) * track.pitch)
                        .frame(width: proxy.size.width, alignment: .leading)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Keep network-backed content on the committed section until the finger lifts.
struct KinoGlassSegments<Item: Hashable, Label: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var direction
    @GestureState private var preview: Int?
    @Namespace private var lens
    let items: [Item]
    let selected: Item
    let tint: Color
    let select: (Item) -> Void
    @ViewBuilder let label: (Item, Bool) -> Label

    nonisolated static func index(at x: CGFloat, width: CGFloat, count: Int, rtl: Bool) -> Int? {
        KinoLayoutMetrics.SelectionTrack(width: width, count: count, spacing: 0)?.index(at: x, rtl: rtl)
    }

    private func commit(_ item: Item) {
        guard item != selected else { return }
        if preview == nil { KinoHaptics.shared.selection() }
        select(item)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let active = preview ?? items.firstIndex(of: selected) ?? -1
            HStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element) { index, item in
                    Button { commit(item) } label: {
                        label(item, active == index)
                            .frame(width: width / CGFloat(max(1, items.count)), height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected == item ? .isSelected : [])
                }
            }
            .background {
                KinoGlassSelectionRail(count: items.count, active: active, spacing: 0) {
                    Color.clear
                        .kinoLiquidGlass(tint: tint.opacity(0.25), interactive: true, in: Capsule())
                        .kinoGlassEffectID("selection", in: lens)
                        .scaleEffect(preview != nil && !reduceMotion ? 1.07 : 1)
                }
            }
            .animation(reduceMotion ? nil : (preview == nil ? KinoTheme.Motion.glide : KinoTheme.Motion.tap), value: active)
            .simultaneousGesture(
                DragGesture(minimumDistance: 12)
                    .updating($preview) { value, state, _ in
                        guard KinoLayoutMetrics.acceptsSelectionDrag(value.translation) else {
                            state = nil
                            return
                        }
                        state = Self.index(at: value.location.x, width: width, count: items.count, rtl: direction == .rightToLeft)
                    }
                    .onEnded { value in
                        guard KinoLayoutMetrics.acceptsSelectionDrag(value.translation),
                              let index = Self.index(at: value.location.x, width: width, count: items.count, rtl: direction == .rightToLeft)
                        else { return }
                        commit(items[index])
                    }
            )
            .onChange(of: preview) { index in
                if let index, index != items.firstIndex(of: selected) { KinoHaptics.shared.selection() }
            }
        }
        .frame(height: 44)
        .padding(3)
        .background { Color.clear.kinoLiquidGlass(in: Capsule()) }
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
            .kinoLiquidGlass(tint: accentColor.opacity(0.52), interactive: true, in: Capsule())
            .environment(\.colorScheme, .dark)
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

import SwiftUI
import Combine
#if canImport(UIKit)
import UIKit
#endif

/// Preserve the element IDs of a SwiftUI list without eagerly allocating all
/// (offset, element) pairs each time its parent changes. Slices start at offset 0.
struct KinoIndexed<Base: RandomAccessCollection>: RandomAccessCollection {
    typealias Element = (offset: Int, element: Base.Element)
    private let base: Base
    init(_ base: Base) { self.base = base }
    var startIndex: Int { 0 }
    var endIndex: Int { base.count }
    subscript(position: Int) -> Element {
        (position, base[base.index(base.startIndex, offsetBy: position)])
    }
}

// MARK: - Module 6: Unified Motion, Skeleton, Numeric Transition & Empty State Components

/// Animate only the highlight transform, without a per-block SwiftUI frame clock.
public struct KinoSkeletonBlock: View {
    @Environment(\.scenePhase) private var scenePhase
    public var cornerRadius: CGFloat = KinoTheme.Radius.card
    @Environment(\.kinoGlassTheme) private var glassTheme
    @Environment(\.kinoIsTabActive) private var isTabActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(cornerRadius: CGFloat = KinoTheme.Radius.card) {
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        let baseColor = glassTheme == .daylight
            ? Color(hex: 0xE6DFD2)
            : Color(hex: 0x221F1C)
        let highlightColor = glassTheme == .daylight
            ? Color(hex: 0xFBF9F4, opacity: 0.72)
            : Color.white.opacity(0.11)

        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape.fill(baseColor)
            .overlay {
                if !reduceMotion && isTabActive && scenePhase == .active {
                    SkeletonSweep(highlight: highlightColor)
                        .clipShape(shape)
                        .allowsHitTesting(false)
                }
            }
    }
}

private struct SkeletonSweep: View {
    let highlight: Color
    @State private var moving = false

    var body: some View {
        GeometryReader { proxy in
            LinearGradient(colors: [.clear, highlight, .clear],
                           startPoint: UnitPoint(x: 0, y: 0.44),
                           endPoint: UnitPoint(x: 1, y: 0.56))
                .frame(width: proxy.size.width * 0.56)
                .offset(x: proxy.size.width * (moving ? 1.04 : -0.60))
                .animation(moving ? .linear(duration: 1.45).repeatForever(autoreverses: false) : nil, value: moving)
        }
        .onAppear { moving = true }
        .onDisappear { moving = false }
    }
}

/// Poster skeleton card matching exact 2:3 poster + 2-line title footprint to prevent layout jumps.
public struct KinoPosterSkeletonCard: View {
    public var width: CGFloat
    public var cornerRadius: CGFloat = KinoTheme.Radius.card

    public init(width: CGFloat = 128, cornerRadius: CGFloat = KinoTheme.Radius.card) {
        self.width = width
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            KinoSkeletonBlock(cornerRadius: cornerRadius)
                .frame(width: width, height: width * 1.48)
            KinoSkeletonBlock(cornerRadius: 4)
                .frame(width: width * 0.82, height: 13)
            KinoSkeletonBlock(cornerRadius: 4)
                .frame(width: width * 0.54, height: 10)
        }
        .frame(width: width, alignment: .leading)
    }
}

/// Wide 16:9 skeleton card for Bilibili / Live / Streaming wide shelves.
public struct KinoWideSkeletonCard: View {
    public var width: CGFloat? = nil
    public var cornerRadius: CGFloat = KinoTheme.Radius.card

    public init(width: CGFloat? = nil, cornerRadius: CGFloat = KinoTheme.Radius.card) {
        self.width = width
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            KinoSkeletonBlock(cornerRadius: cornerRadius)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
            KinoSkeletonBlock(cornerRadius: 4)
                .frame(height: 13)
            KinoSkeletonBlock(cornerRadius: 4)
                .frame(width: 96, height: 10)
        }
        .frame(width: width, alignment: .leading)
    }
}

/// First-screen entrance, capped at a 110ms delay and a 6pt rise.
/// Items beyond index 7 appear immediately without animation so scrolling remains locked at 120Hz.
public struct KinoStaggeredRevealModifier: ViewModifier {
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.kinoIsTabActive) private var isTabActive
    @State private var shown: Bool = false

    public init(index: Int) {
        self.index = index
        _shown = State(initialValue: index >= 8)
    }

    public func body(content: Content) -> some View {
        if index >= 8 {
            content
        } else {
            content
                .opacity(shown || reduceMotion ? 1 : 0)
                .offset(y: (shown || reduceMotion) ? 0 : 6)
                .onAppear {
                    guard !shown, isTabActive else { return }
                    let delay = reduceMotion ? 0 : Double(max(0, min(index, 5))) * 0.022
                    let anim = KinoMotion.resolve(KinoTheme.Motion.reveal, reduceMotion: reduceMotion)
                    withAnimation(anim.delay(delay)) {
                        shown = true
                    }
                }
                .onChange(of: isTabActive) { active in
                    guard active, !shown else { return }
                    let anim = KinoMotion.resolve(KinoTheme.Motion.reveal, reduceMotion: reduceMotion)
                    withAnimation(anim) {
                        shown = true
                    }
                }
        }
    }
}

public extension View {
    func kinoStaggeredReveal(index: Int) -> some View {
        modifier(KinoStaggeredRevealModifier(index: index))
    }
}

/// Smooth rolling counter for ratings, viewer counts, episode counts, and progress percentages.
/// Uses `.contentTransition(.numericText())` on iOS 17+ and crisp fade/slide on iOS 16.
public struct KinoRollingNumber: View {
    public let text: String
    public var font: Font = KinoTheme.Typography.monoMeta(size: 12, weight: .semibold)
    public var color: Color = KinoTheme.Palette.textPrimary

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ text: String, font: Font = KinoTheme.Typography.monoMeta(size: 12, weight: .semibold), color: Color = KinoTheme.Palette.textPrimary) {
        self.text = text
        self.font = font
        self.color = color
    }

    public var body: some View {
        if #available(iOS 17.0, *) {
            Text(text)
                .font(font)
                .foregroundStyle(color)
                .monospacedDigit()
                .contentTransition(reduceMotion ? .identity : .numericText())
                .animation(KinoMotion.resolve(KinoTheme.Motion.control, reduceMotion: reduceMotion), value: text)
        } else {
            Text(text)
                .font(font)
                .foregroundStyle(color)
                .monospacedDigit()
                .id(text)
                .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .move(edge: .top).combined(with: .opacity)))
                .animation(KinoMotion.resolve(KinoTheme.Motion.control, reduceMotion: reduceMotion), value: text)
        }
    }
}

/// Lightweight 6-particle radial celebration burst rendered in Canvas for 0.5s when adding to Watchlist / Favorites.
public struct KinoCelebrateBurstOverlay: View {
    public let trigger: Int
    public var color: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startDate: Date? = nil
    @State private var active: Bool = false

    public init(trigger: Int, color: Color) {
        self.trigger = trigger
        self.color = color
    }

    public var body: some View {
        ZStack {
            if active, !reduceMotion, let startDate {
                TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
                    let elapsed = context.date.timeIntervalSince(startDate)
                    let progress = min(1.0, max(0.0, elapsed / 0.5))
                    Canvas { ctx, size in
                        let center = CGPoint(x: size.width / 2, y: size.height / 2)
                        let maxR = min(size.width, size.height) * 0.55
                        let eased = 1.0 - pow(1.0 - progress, 3.0)
                        let alpha = max(0, 1.0 - progress)
                        for i in 0..<6 {
                            let angle = (Double(i) / 6.0) * (.pi * 2.0) + 0.3
                            let r = maxR * eased
                            let pt = CGPoint(
                                x: center.x + CGFloat(cos(angle)) * r,
                                y: center.y + CGFloat(sin(angle)) * r
                            )
                            let dotSize = CGFloat(4.5 * (1.0 - progress * 0.6))
                            let rect = CGRect(x: pt.x - dotSize / 2, y: pt.y - dotSize / 2, width: dotSize, height: dotSize)
                            ctx.fill(Path(ellipseIn: rect), with: .color(color.opacity(alpha)))
                        }
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .onChange(of: trigger) { newValue in
            guard newValue > 0, !reduceMotion else { return }
            startDate = Date()
            active = true
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 520_000_000)
                active = false
            }
        }
    }
}

/// Unified editorial empty / error state view used across Search, Discover, Cinema, Bilibili, and Live.
public struct KinoEmptyState: View {
    public let systemImage: String
    public let title: String
    public var subtitle: String? = nil
    public var actionTitle: String? = nil
    public var action: (() -> Void)? = nil

    @Environment(\.kinoGlassTheme) private var glassTheme
    @Environment(\.kinoAccentPalette) private var accentPalette

    public init(
        systemImage: String,
        title: String,
        subtitle: String? = nil,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        self.systemImage = systemImage
        self.title = title
        self.subtitle = subtitle
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(accentPalette.primary.opacity(glassTheme == .daylight ? 0.10 : 0.16))
                    .overlay(Circle().strokeBorder(accentPalette.primary.opacity(0.22), lineWidth: 0.75))
                    .frame(width: 60, height: 60)
                Image(systemName: systemImage)
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(accentPalette.primary)
            }
            .accessibilityHidden(true)
            Text(title)
                .font(.headline)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .multilineTextAlignment(.center)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .frame(maxWidth: 300)
            }
            if let actionTitle, let action {
                KinoAmberButton(actionTitle, action: action)
                    .padding(.top, 4)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 36)
        .frame(maxWidth: .infinity)
    }
}

/// Gentle marquee text for long track titles in full-screen dynamic music player:
/// pauses 2s -> glides smoothly -> pauses -> loops. Falls back to single-line truncation if text fits or Reduce Motion is on.
public struct KinoMarqueeText: View {
    public let text: String
    public let font: Font
    public let color: Color
    public var alignment: Alignment = .leading

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.kinoIsTabActive) private var isTabActive
    @Environment(\.scenePhase) private var scenePhase
    @State private var containerWidth: CGFloat = 0
    @State private var textWidth: CGFloat = 0
    @State private var offsetX: CGFloat = 0
    @State private var animationToken: Int = 0

    public init(text: String, font: Font, color: Color, alignment: Alignment = .leading) {
        self.text = text
        self.font = font
        self.color = color
        self.alignment = alignment
    }

    private var needsScroll: Bool {
        isTabActive && scenePhase == .active && !reduceMotion && containerWidth > 10 && textWidth > containerWidth + 8
    }

    public var body: some View {
        Text(text)
            .font(font)
            .lineLimit(1)
            .foregroundStyle(needsScroll ? Color.clear : color)
            .frame(maxWidth: .infinity, alignment: alignment)
            .overlay(alignment: .leading) {
                if needsScroll {
                    HStack(spacing: 42) {
                        Text(text)
                        Text(text)
                    }
                    .font(font)
                    .foregroundStyle(color)
                    .fixedSize()
                    .offset(x: offsetX)
                    .accessibilityHidden(true)
                }
            }
            .clipped()
            .mask {
                if needsScroll {
                    LinearGradient(stops: [
                        .init(color: .black, location: 0.88),
                        .init(color: .clear, location: 1)
                    ], startPoint: .leading, endPoint: .trailing)
                } else {
                    Color.black
                }
            }
            .background {
                GeometryReader { geo in
                    Color.clear
                        .onAppear { containerWidth = geo.size.width }
                        .onChange(of: geo.size.width) { containerWidth = $0 }
                }
            }
            .background(
                Text(text)
                    .font(font)
                    .fixedSize()
                    .hidden()
                    .background(
                        GeometryReader { geo in
                            Color.clear
                                .onAppear { textWidth = geo.size.width }
                                .onChange(of: geo.size.width) { textWidth = $0 }
                        }
                    )
            )
            .onChange(of: text) { _ in
                offsetX = 0
                animationToken &+= 1
            }
            .task(id: "\(text)-\(Int(containerWidth))-\(Int(textWidth))-\(animationToken)-\(needsScroll)") {
                offsetX = 0
                guard needsScroll else { return }
                let distance = textWidth + 42
                let duration = max(3.5, Double(distance) / 34.0)
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    guard !Task.isCancelled else { break }
                    withAnimation(.linear(duration: duration)) {
                        offsetX = -distance
                    }
                    try? await Task.sleep(nanoseconds: UInt64((duration + 0.8) * 1_000_000_000))
                    guard !Task.isCancelled else { break }
                    offsetX = 0
                }
            }
    }
}

/// Apply once per artwork surface. Battery and thermal changes can arrive mid-playback.
private struct KinoArtworkCapabilityKey: EnvironmentKey {
    static let defaultValue = false
}

private struct KinoArtworkMotionKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var kinoArtworkCapability: Bool {
        get { self[KinoArtworkCapabilityKey.self] }
        set { self[KinoArtworkCapabilityKey.self] = newValue }
    }

    var kinoArtworkMotion: Bool {
        get { self[KinoArtworkMotionKey.self] }
        set { self[KinoArtworkMotionKey.self] = newValue }
    }
}

struct KinoArtworkMotionPolicy: ViewModifier {
    let visible: Bool
    @Environment(\.scenePhase) private var scene
    @Environment(\.kinoIsTabActive) private var tabActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var constrained = KinoArtworkMotionPolicy.isConstrained

    private static var isConstrained: Bool {
        let info = ProcessInfo.processInfo
        return info.isLowPowerModeEnabled || info.thermalState == .serious || info.thermalState == .critical
    }

    func body(content: Content) -> some View {
        let eligible = !reduceMotion && !voiceOver && !constrained
        let enabled = visible && tabActive && scene == .active && eligible
        content
            .environment(\.kinoArtworkCapability, eligible)
            .environment(\.kinoArtworkMotion, enabled)
            .onAppear { constrained = Self.isConstrained }
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
                constrained = Self.isConstrained
            }
            .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
                constrained = Self.isConstrained
            }
    }
}

/// The image moves within its crop. The title, gradient and touch targets remain stationary.
struct KinoPosterDrift: ViewModifier {
    let active: Bool
    @Environment(\.kinoArtworkMotion) private var allowed
    @State private var expanded = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(expanded ? 1.055 : 1, anchor: UnitPoint(x: 0.45, y: 0.22))
            .task(id: active && allowed) {
                guard active && allowed else {
                    withAnimation(.easeOut(duration: 0.25)) { expanded = false }
                    return
                }
                while !Task.isCancelled {
                    withAnimation(.easeInOut(duration: 8)) { expanded.toggle() }
                    do { try await Task.sleep(nanoseconds: 8_000_000_000) }
                    catch { return }
                }
            }
    }
}

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Color Hex Initializer

public extension Color {
    /// Creates a Color from a 24-bit RGB hex integer (e.g. `0x090A0D`).
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }

    /// Parses a CSS-style `#RRGGBB` or `#RRGGBBAA` hex string into a SwiftUI `Color`.
    init?(hexString: String) {
        let trimmed = hexString
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")

        guard trimmed.count == 6 || trimmed.count == 8,
              let value = UInt64(trimmed, radix: 16) else {
            return nil
        }

        if trimmed.count == 6 {
            self.init(hex: UInt32(value), opacity: 1.0)
        } else {
            let rgb = UInt32((value >> 8) & 0xFFFFFF)
            let alpha = Double(value & 0xFF) / 255.0
            self.init(hex: rgb, opacity: alpha)
        }
    }
}

// MARK: - Glass Theme Mode (Obsidian Dark Glass / Translucent Crystal Glass)

public enum KinoGlassTheme: String, CaseIterable, Identifiable, Codable, Sendable {
    case obsidian
    case translucent
    /// Light pearl canvas + white frosted glass (light color scheme).
    case daylight

    public var id: String { rawValue }

    /// Themes whose glass is light/white (translucent crystal or daylight pearl).
    public var isLightGlass: Bool { self != .obsidian }

    /// System color scheme the app renders in for this theme.
    public var colorScheme: ColorScheme { self == .daylight ? .light : .dark }

    public var displayName: String {
        switch self {
        case .obsidian: return "暗黑"
        case .translucent: return "通透"
        case .daylight: return "暖纸"
        }
    }

    public var iconName: String {
        switch self {
        case .obsidian: return "moon.fill"
        case .translucent: return "sparkles"
        case .daylight: return "sun.max.fill"
        }
    }
}

public extension KinoGlassTheme {
    /// The glass actually drawn in a given color scheme. A light theme rendered inside a forced-dark
    /// context (player, its sheets, inline video chrome) must draw dark glass: text colors follow the
    /// trait's scheme, so white "daylight" glass there produced white-on-white, unreadable labels.
    func resolved(for scheme: ColorScheme) -> KinoGlassTheme {
        if scheme == .dark && self == .daylight { return .obsidian }
        if scheme == .light && self != .daylight { return .daylight }
        return self
    }
}

private struct KinoGlassThemeKey: EnvironmentKey {
    static let defaultValue: KinoGlassTheme = .obsidian
}

// MARK: - Multi-Theme Accent Palette (Cinnabar Terracotta Default + Curated Palettes)

public enum KinoAccentPalette: String, CaseIterable, Identifiable, Codable, Sendable {
    case terracotta
    case rosePink
    case classicSlate
    case ocean
    case violet
    case mint
    case amber

    /// Canonical default quiet-luxury soul accent (Cinnabar Terracotta `#B84A32` light / `#DC6B4E` dark).
    public static let `default`: KinoAccentPalette = .terracotta

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .terracotta: return "朱砂陶"
        case .rosePink: return "樱花玫瑰"
        case .classicSlate: return "经典极夜"
        case .ocean: return "深海蓝"
        case .violet: return "紫罗兰"
        case .mint: return "薄荷青"
        case .amber: return "陶土琥珀"
        }
    }

    public var primaryHex: UInt32 {
        switch self {
        case .terracotta: return 0xB84A32
        case .rosePink: return 0xFF4D88
        case .classicSlate: return 0x7A99C2
        case .ocean: return 0x3B82F6
        case .violet: return 0x8B5CF6
        case .mint: return 0x10B981
        case .amber: return 0xC96442
        }
    }

    public var brightHex: UInt32 {
        switch self {
        case .terracotta: return 0xDC6B4E
        case .rosePink: return 0xFF7AA8
        case .classicSlate: return 0x9FBBE0
        case .ocean: return 0x60A5FA
        case .violet: return 0xA78BFA
        case .mint: return 0x34D399
        case .amber: return 0xDF8563
        }
    }

    public var deepHex: UInt32 {
        switch self {
        case .terracotta: return 0xB84A32
        case .rosePink: return 0xD12A64
        case .classicSlate: return 0x52719A
        case .ocean: return 0x2563EB
        case .violet: return 0x6D28D9
        case .mint: return 0x059669
        case .amber: return 0xA64B2C
        }
    }

    public var primary: Color {
        if self == .terracotta {
            return KinoDynamicColor.make(dark: brightHex, light: primaryHex)
        }
        return Color(hex: primaryHex)
    }
    /// Bright accent for ink/icons; on the light (daylight) scheme it resolves to the deep tone for contrast.
    public var bright: Color { KinoDynamicColor.make(dark: brightHex, light: deepHex) }
    public var deep: Color { Color(hex: deepHex) }
    public var glow: Color { KinoDynamicColor.make(dark: brightHex, darkOpacity: 0.16, light: primaryHex, lightOpacity: 0.14) }
    public var stroke: Color { KinoDynamicColor.make(dark: brightHex, darkOpacity: 0.40, light: primaryHex, lightOpacity: 0.36) }
}

private struct KinoAccentPaletteKey: EnvironmentKey {
    static let defaultValue: KinoAccentPalette = .default
}

private struct KinoTabActiveKey: EnvironmentKey {
    static let defaultValue: Bool = true
}

private struct KinoOverrideViewportWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

private struct KinoBottomChromeInsetKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

public extension EnvironmentValues {
    var kinoGlassTheme: KinoGlassTheme {
        get { self[KinoGlassThemeKey.self] }
        set { self[KinoGlassThemeKey.self] = newValue }
    }

    var kinoAccentPalette: KinoAccentPalette {
        get { self[KinoAccentPaletteKey.self] }
        set { self[KinoAccentPaletteKey.self] = newValue }
    }

    /// Background persistent tabs are still mounted, but must never publish
    /// geometry changes for work that is currently invisible.
    var kinoIsTabActive: Bool {
        get { self[KinoTabActiveKey.self] }
        set { self[KinoTabActiveKey.self] = newValue }
    }

    /// In the iPad split shell this is the discrete final content width. It is
    /// intentionally not animated through every sidebar spring frame.
    var kinoOverrideViewportWidth: CGFloat? {
        get { self[KinoOverrideViewportWidthKey.self] }
        set { self[KinoOverrideViewportWidthKey.self] = newValue }
    }

    /// Height the floating dock actually covers at the bottom of tab content (0 when there is no dock,
    /// e.g. iPad sidebar shell or a pushed detail page). Set by the root shell.
    var kinoBottomChromeInset: CGFloat {
        get { self[KinoBottomChromeInsetKey.self] }
        set { self[KinoBottomChromeInsetKey.self] = newValue }
    }
}

/// Bottom padding for tab root content that matches the real chrome. The old per-screen check
/// `horizontalSizeClass == .regular ? 36 : 82` was wrong on iPhone Pro Max landscape and iPad 2/3 split
/// (regular width but dock shown) -> the last row was hidden behind the dock.
public struct KinoDockClearanceModifier: ViewModifier {
    @Environment(\.kinoBottomChromeInset) private var inset
    let sidebar: CGFloat
    let extra: CGFloat

    public func body(content: Content) -> some View {
        content.padding(.bottom, inset > 0 ? inset + extra : sidebar)
    }
}

public extension View {
    func kinoDockClearance(sidebar: CGFloat, extra: CGFloat = 0) -> some View {
        modifier(KinoDockClearanceModifier(sidebar: sidebar, extra: extra))
    }
}

// MARK: - Scheme-Adaptive Colors

/// Colors that resolve per color scheme. The dark/translucent themes render in `.dark`, so their values are
/// exactly the previous constants; only the daylight theme (`.light`) picks the light values.
public enum KinoDynamicColor {
    public static func make(dark: UInt32, darkOpacity: Double = 1, light: UInt32, lightOpacity: Double = 1) -> Color {
        #if canImport(UIKit)
        return Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .light
                ? uiColor(light, lightOpacity)
                : uiColor(dark, darkOpacity)
        })
        #else
        return Color(hex: dark, opacity: darkOpacity)
        #endif
    }

    #if canImport(UIKit)
    private static func uiColor(_ hex: UInt32, _ alpha: Double) -> UIColor {
        UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: CGFloat(alpha)
        )
    }
    #endif
}

/// Sheets follow the app theme's color scheme (they used to force `.dark`).
public struct KinoThemedColorSchemeModifier: ViewModifier {
    @Environment(\.kinoGlassTheme) private var theme

    public func body(content: Content) -> some View {
        content.preferredColorScheme(theme.colorScheme)
    }
}

public extension View {
    func kinoThemedColorScheme() -> some View {
        modifier(KinoThemedColorSchemeModifier())
    }
}

// MARK: - Lgerkino Design Tokens

public enum KinoTheme {
    // MARK: Palette
    public enum Palette {
        /// Primary canvas: Obsidian Darkroom (`#0F0E0D`, never `#000000`) / Warm Rice Paper (`#F5F1E8`)
        public static let canvas = KinoDynamicColor.make(dark: 0x0F0E0D, light: 0xF5F1E8)
        /// Secondary recessed tray (`#141311`) / Warm Linen Sand (`#ECE7DC`)
        public static let canvasRecessed = KinoDynamicColor.make(dark: 0x141311, light: 0xECE7DC)
        /// Primary elevated surface (`#1A1816`) / Archival Card Paper (`#FBF9F4`, never `#FFFFFF`)
        public static let surface = KinoDynamicColor.make(dark: 0x1A1816, light: 0xFBF9F4)
        /// Higher elevation card/popover surface (`#22201D`) / Archival Card Paper (`#FBF9F4`, never `#FFFFFF`)
        public static let surfaceElevated = KinoDynamicColor.make(dark: 0x22201D, light: 0xFBF9F4)
        /// Interactive hover/pressed fill (`#2A2724`) / Soft Sandstone (`#E8E2D6`)
        public static let surfaceInteractive = KinoDynamicColor.make(dark: 0x2A2724, light: 0xE8E2D6)

        /// Explicit realm constants for editorial curation views
        public static let paperCanvas = Color(hex: 0xF5F1E8)
        public static let paperSurface = Color(hex: 0xFBF9F4)
        public static let obsidianCanvas = Color(hex: 0x0F0E0D)
        public static let obsidianSurface = Color(hex: 0x1A1816)

        /// Canonical soul accent: Cinnabar Terracotta (`#B84A32` light / `#DC6B4E` dark)
        public static let vermilion = KinoDynamicColor.make(dark: 0xDC6B4E, light: 0xB84A32)
        /// Soft cinnabar ambient wash/glow
        public static let vermilionGlow = KinoDynamicColor.make(dark: 0xDC6B4E, darkOpacity: 0.16, light: 0xB84A32, lightOpacity: 0.12)
        /// Crisp cinnabar hairline stroke
        public static let vermilionStroke = KinoDynamicColor.make(dark: 0xDC6B4E, darkOpacity: 0.40, light: 0xB84A32, lightOpacity: 0.34)

        /// Primary Warm Terracotta accent aligned to Cinnabar Terracotta (`#B84A32` light / `#DC6B4E` dark)
        public static let amber = KinoDynamicColor.make(dark: 0xDC6B4E, light: 0xB84A32)
        /// Luminous ember core highlight (`#E8866B` dark / `#9B3B26` light)
        public static let amberBright = KinoDynamicColor.make(dark: 0xE8866B, light: 0x9B3B26)
        /// Deep burnished cinnabar for gradients (`#8F3522`)
        public static let amberDeep = Color(hex: 0x8F3522)
        /// Subtle warm terracotta ambient glow
        public static let amberGlow = KinoDynamicColor.make(dark: 0xDC6B4E, darkOpacity: 0.16, light: 0xB84A32, lightOpacity: 0.12)
        /// Restrained warm terracotta stroke for active pills
        public static let amberStroke = KinoDynamicColor.make(dark: 0xDC6B4E, darkOpacity: 0.40, light: 0xB84A32, lightOpacity: 0.34)

        /// Strict monochromatic icon discipline: Warm Charcoal `#1F1C19` / Warm Ivory `#F4F0E8`
        public static let iconPrimary = KinoDynamicColor.make(dark: 0xF4F0E8, light: 0x1F1C19)
        /// Muted icon ink: Warm Gray `#7D756D` / Warm Stone `#A8A095`
        public static let iconMuted = KinoDynamicColor.make(dark: 0xA8A095, light: 0x7D756D)

        /// Primary high-contrast ink: Warm Ivory (`#F4F0E8`) / Warm Charcoal (`#1F1C19`)
        public static let textPrimary = KinoDynamicColor.make(dark: 0xF4F0E8, light: 0x1F1C19)
        /// Secondary metadata ink: Warm Stone (`#A8A095`) / Warm Gray (`#7D756D`)
        public static let textSecondary = KinoDynamicColor.make(dark: 0xA8A095, light: 0x7D756D)
        /// Tertiary subtle caption ink: Driftwood (`#7A7268` / `#968E84`)
        public static let textTertiary = KinoDynamicColor.make(dark: 0x7A7268, light: 0x968E84)

        /// Semantic status hues (restrained editorial tones)
        public static let liveRed = KinoDynamicColor.make(dark: 0xDC6B4E, light: 0xB84A32)
        public static let onlineGreen = Color(hex: 0x4C8C6B)
        public static let bilibiliPink = Color(hex: 0xB86E7A)
        public static let warningAmber = Color(hex: 0xB57A3D)

        /// Precision hairlines (0.5pt warm charcoal / ivory)
        public static let hairline = KinoDynamicColor.make(dark: 0xF4F0E8, darkOpacity: 0.10, light: 0x1F1C19, lightOpacity: 0.08)
        public static let hairlineStrong = KinoDynamicColor.make(dark: 0xF4F0E8, darkOpacity: 0.18, light: 0x1F1C19, lightOpacity: 0.14)
        public static let hairlineSubtle = KinoDynamicColor.make(dark: 0xF4F0E8, darkOpacity: 0.06, light: 0x1F1C19, lightOpacity: 0.05)

        /// Top-lit specular glass rim gradient (directional light reflection)
        public static let glassRimGradient = LinearGradient(
            colors: [
                Color.white.opacity(0.24),
                Color.white.opacity(0.07),
                Color.white.opacity(0.03),
                Color.white.opacity(0.11)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )

        /// Translucent crystal glass rim gradient
        public static let crystalRimGradient = LinearGradient(
            colors: [
                Color.white.opacity(0.42),
                Color.white.opacity(0.14),
                Color.white.opacity(0.06),
                Color.white.opacity(0.22)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )

        /// Warm paper card rim: delicate ivory top highlight (65%), outer warm charcoal (8%) hairline.
        public static let pearlRimGradient = LinearGradient(
            colors: [
                Color.white.opacity(0.65),
                Color(hex: 0xFBF9F4, opacity: 0.40),
                Color(hex: 0x1F1C19, opacity: 0.06),
                Color(hex: 0x1F1C19, opacity: 0.08)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )

        /// Theme-aware glass specular rim
        public static func glassRim(for theme: KinoGlassTheme) -> LinearGradient {
            switch theme {
            case .obsidian: return glassRimGradient
            case .translucent: return crystalRimGradient
            case .daylight: return pearlRimGradient
            }
        }

        /// Ink drawn directly on glass: warm ivory on dark schemes, warm charcoal on warm paper.
        public static let ink = KinoDynamicColor.make(dark: 0xF4F0E8, light: 0x1F1C19)

        /// Warm frost fill; on warm paper it resolves to soft archival paper `#FBF9F4` instead of pure white.
        public static func frost(_ opacity: Double) -> Color {
            KinoDynamicColor.make(dark: 0xF4F0E8, darkOpacity: opacity, light: 0xFBF9F4, lightOpacity: min(0.92, 0.58 + opacity * 1.3))
        }

        /// Hairline rim for frosted chips (warm ivory on dark schemes, subtle warm charcoal on warm paper).
        public static func frostRim(_ opacity: Double) -> Color {
            KinoDynamicColor.make(dark: 0xF4F0E8, darkOpacity: opacity, light: 0x1F1C19, lightOpacity: min(0.12, 0.04 + opacity * 0.30))
        }

        /// Warm cinnabar terracotta button fill
        public static let amberButtonGradient = LinearGradient(
            colors: [amberBright, amber, amberDeep],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )

        /// Dynamic accent helpers for multi-theme support
        public static func accent(for palette: KinoAccentPalette) -> Color { palette.primary }
        public static func accentBright(for palette: KinoAccentPalette) -> Color { palette.bright }
        public static func accentGlow(for palette: KinoAccentPalette) -> Color { palette.glow }
        public static func accentStroke(for palette: KinoAccentPalette) -> Color { palette.stroke }
        public static func accentButtonGradient(for palette: KinoAccentPalette) -> LinearGradient {
            LinearGradient(
                colors: [palette.bright, palette.primary, palette.deep],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }

        /// Obsidian darkroom ambient top sheen
        public static let ambientBackdropGradient = RadialGradient(
            colors: [
                Color(hex: 0xDC6B4E, opacity: 0.09),
                Color(hex: 0x241F1B, opacity: 0.28),
                Color.clear
            ],
            center: UnitPoint(x: 0.5, y: -0.06),
            startRadius: 20,
            endRadius: 520
        )
    }

    // MARK: Typography
    public enum Typography {
        public static let heroTitle = Font.system(size: 28, weight: .semibold, design: .default)
        public static let pageTitle = Font.system(size: 24, weight: .semibold, design: .default)
        public static let sectionTitle = Font.system(size: 17, weight: .semibold, design: .default)
        public static let cardTitle = Font.system(size: 14, weight: .medium, design: .default)
        public static let body = Font.system(size: 14, weight: .regular, design: .default)
        public static let meta = Font.system(size: 12, weight: .regular, design: .default)
        public static let metaMedium = Font.system(size: 12, weight: .medium, design: .default)
        public static let micro = Font.system(size: 10.5, weight: .semibold, design: .default)
        public static let telemetry = Font.system(size: 11.5, weight: .medium, design: .rounded).monospacedDigit()
        public static let telemetryLarge = Font.system(size: 20, weight: .semibold, design: .rounded).monospacedDigit()
        public static let heroDisplay = Font.system(size: 32, weight: .bold, design: .default)
        public static let ratingBadge = Font.system(size: 11.5, weight: .semibold, design: .monospaced).monospacedDigit()
        public static let progressMetric = Font.system(size: 11, weight: .semibold, design: .monospaced).monospacedDigit()
        public static let monoBadge = Font.system(size: 10.5, weight: .medium, design: .monospaced).monospacedDigit()

        /// Editorial serif title (prefers Songti SC, falls back cleanly to system serif).
        public static func editorialTitle(size: CGFloat, weight: Font.Weight = .semibold) -> Font {
            #if canImport(UIKit)
            let candidates: [String]
            switch weight {
            case .regular, .light, .thin, .ultraLight:
                candidates = ["STSongti-SC-Regular", "Songti SC"]
            default:
                candidates = ["STSongti-SC-Bold", "STSongti-SC-Black", "STSongti-SC-Regular", "Songti SC"]
            }
            for name in candidates where UIFont(name: name, size: size) != nil {
                return .custom(name, size: size)
            }
            #endif
            return .system(size: size, weight: weight, design: .serif)
        }

        /// Tabular monospaced metadata typography (SF Mono + monospacedDigit).
        public static func monoMeta(size: CGFloat, weight: Font.Weight = .medium) -> Font {
            .system(size: size, weight: weight, design: .monospaced).monospacedDigit()
        }
    }

    // MARK: Geometry & Spacing
    public enum Radius {
        public static let pill: CGFloat = 999
        public static let small: CGFloat = 10
        public static let medium: CGFloat = 14
        public static let large: CGFloat = 20
        public static let dock: CGFloat = 28
    }

    public enum Spacing {
        public static let xs: CGFloat = 6
        public static let sm: CGFloat = 10
        public static let md: CGFloat = 16
        public static let lg: CGFloat = 22
        public static let xl: CGFloat = 32
        /// Bottom clearance for the slim floating Glass TabBar on iPhone / iPad compact
        public static let floatingDockClearance: CGFloat = 112
    }

    // MARK: Motion Physics
    public enum Motion {
        /// Ultra-snappy zero-lag response for controls, HUD toggles & drawers
        public static let snappy = Animation.spring(response: 0.20, dampingFraction: 0.86)
        /// Playful tactile spring for likes, badges, play/pause pulses & icon pops
        public static let bouncy = Animation.spring(response: 0.28, dampingFraction: 0.62)
        /// Primary restrained damping spring (`response: 0.30, dampingFraction: 0.86`)
        public static let standard = Animation.spring(response: 0.30, dampingFraction: 0.86)
        /// Matched-geometry tab & filter pill glide
        public static let pillGlide = Animation.spring(response: 0.28, dampingFraction: 0.82)
        /// Crisp instant tactile micro-press rebound
        public static let press = Animation.spring(response: 0.14, dampingFraction: 0.78)
        /// Short minimalist page & tab entrance transition (~0.25s, never sluggish)
        public static let pageTransition = Animation.spring(response: 0.26, dampingFraction: 0.88)
        /// Gentle section & hero reveal
        public static let sectionReveal = Animation.easeOut(duration: 0.24)
        /// Slow cinematic ambient reveal
        public static let cinemaFade = Animation.easeOut(duration: 0.30)
    }
}

/// Lightweight GPU-only page entrance transition (opacity + subtle 8pt glide) tied to tab activation.
/// Keeps every page feeling cohesive and fluid without triggering layout thrash or long delays.
public struct KinoPageEntranceModifier: ViewModifier {
    @Environment(\.kinoIsTabActive) private var isTabActive
    @State private var revealed: Bool = false
    let offsetY: CGFloat

    public init(offsetY: CGFloat = 8) {
        self.offsetY = offsetY
    }

    public func body(content: Content) -> some View {
        content
            .opacity(revealed ? 1 : 0)
            .offset(y: revealed ? 0 : offsetY)
            .animation(KinoTheme.Motion.pageTransition, value: revealed)
            .onAppear {
                if isTabActive && !revealed {
                    revealed = true
                }
            }
            .task(id: isTabActive) {
                if isTabActive && !revealed {
                    revealed = true
                }
            }
            .onChange(of: isTabActive) { active in
                if active && !revealed {
                    revealed = true
                }
            }
    }
}

public extension View {
    func kinoPageEntrance(offsetY: CGFloat = 8) -> some View {
        modifier(KinoPageEntranceModifier(offsetY: offsetY))
    }
}

// MARK: - Responsive iPhone & iPad Split View Layout Metrics

/// Pure width-aware layout calculator supporting iPhone, iPad Slide Over, iPad 1/2 Split View, and full-screen iPadOS.
public enum KinoLayoutMetrics {
    /// Horizontal outer gutter adapted to available container width.
    public static func horizontalPadding(forWidth width: CGFloat, isRegular: Bool) -> CGFloat {
        if width >= 960 { return 30 }
        if width >= 680 || isRegular { return 24 }
        return 16
    }

    /// Optimal vertical poster (2:3 / 3:4) column count for VOD & Bangumi grids.
    public static func posterColumnCount(forWidth width: CGFloat) -> Int {
        switch width {
        case ..<440: return 3
        case 440..<640: return 4
        case 640..<880: return 5
        default: return 6
        }
    }

    /// Optimal 16:9 wide-card column count for Angel Live rooms & Bilibili videos.
    public static func wideCardColumnCount(forWidth width: CGFloat) -> Int {
        switch width {
        case ..<460: return 2
        case 460..<760: return 2
        case 760..<1040: return 3
        default: return 4
        }
    }

    /// Optimal compact row-card column count for IPTV channels & dense lists.
    public static func listColumnCount(forWidth width: CGFloat) -> Int {
        switch width {
        case ..<640: return 1
        case 640..<1020: return 2
        default: return 3
        }
    }

    public static func gridColumns(count: Int, spacing: CGFloat = 12, alignment: Alignment = .top) -> [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 0), spacing: spacing, alignment: alignment), count: max(1, count))
    }

    /// True when the available window width is wide enough for an expanded iPad sidebar + detail split view.
    public static func shouldUseSidebarShell(isRegular: Bool, windowWidth: CGFloat) -> Bool {
        isRegular && windowWidth >= 660
    }

    public static func sidebarWidth(windowWidth: CGFloat, compact: Bool) -> CGFloat {
        if compact { return 72 }
        return windowWidth >= 1140 ? 214 : 196
    }

    public static func sidebarContentWidth(windowWidth: CGFloat, compact: Bool) -> CGFloat {
        max(0, windowWidth - sidebarWidth(windowWidth: windowWidth, compact: compact))
    }
}

public struct KinoViewportWidthReader: ViewModifier {
    @Binding var width: CGFloat
    @Environment(\.kinoIsTabActive) private var isTabActive
    @Environment(\.kinoOverrideViewportWidth) private var overrideViewportWidth

    public func body(content: Content) -> some View {
        content.background(
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        updateWidth(resolvedWidth(for: geo.size.width))
                    }
                    .onChange(of: geo.size.width) { newWidth in
                        updateWidth(resolvedWidth(for: newWidth))
                    }
                    .onChange(of: overrideViewportWidth) { value in
                        if let value {
                            updateWidth(value)
                        }
                    }
                    .onChange(of: isTabActive) { active in
                        guard active else { return }
                        updateWidth(resolvedWidth(for: geo.size.width))
                    }
            }
        )
    }

    private func resolvedWidth(for measured: CGFloat) -> CGFloat {
        overrideViewportWidth ?? measured
    }

    private func updateWidth(_ value: CGFloat) {
        guard isTabActive, value.isFinite, value >= 0 else { return }
        if abs(width - value) > 1 {
            width = value
        }
    }
}

public extension View {
    func readViewportWidth(_ width: Binding<CGFloat>) -> some View {
        modifier(KinoViewportWidthReader(width: width))
    }

    /// Ensures a pushed NavigationStack destination always has a working UIKit interactive
    /// left-edge swipe-back pop gesture (even when pushed from a root tab that hides its nav bar,
    /// after dismissing a landscape fullScreenCover player, or over horizontal scroll shelves).
    func kinoRestoreNavigationPop(showNavigationBar: Bool = true) -> some View {
        self
            .toolbar(showNavigationBar ? .visible : .hidden, for: .navigationBar)
            #if canImport(UIKit)
            .background(KinoInteractivePopRestorer(showNavigationBar: showNavigationBar))
            #endif
    }
}

#if canImport(UIKit)
private struct KinoInteractivePopRestorer: UIViewControllerRepresentable {
    let showNavigationBar: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> HostViewController {
        let vc = HostViewController()
        vc.showNavigationBar = showNavigationBar
        vc.coordinator = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: HostViewController, context: Context) {
        uiViewController.showNavigationBar = showNavigationBar
        uiViewController.coordinator = context.coordinator
        uiViewController.restoreInteractivePopIfNeeded()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        weak var navigationController: UINavigationController?
        weak var targetView: UIView?
        weak var fullWidthPanGesture: UIPanGestureRecognizer?

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let nav = navigationController else { return false }
            guard nav.viewControllers.count > 1 && nav.transitionCoordinator == nil else { return false }

            if gestureRecognizer === fullWidthPanGesture, let pan = gestureRecognizer as? UIPanGestureRecognizer {
                let loc = pan.location(in: nav.view)
                // Let UIKit's native interactivePopGestureRecognizer own the far-left edge strip.
                if loc.x < 28 { return false }
                let vel = pan.velocity(in: nav.view)
                // Require an intentional rightward horizontal swipe.
                guard vel.x > 60 && vel.x > abs(vel.y) * 1.35 else { return false }

                // Yield to sliders/switches or inner horizontal scroll views that can still scroll left.
                if let hostView = targetView,
                   let hitView = hostView.hitTest(pan.location(in: hostView), with: nil) {
                    var cursor: UIView? = hitView
                    while let v = cursor, v !== hostView {
                        if v is UISlider || v is UISwitch {
                            return false
                        }
                        if let scroll = v as? UIScrollView,
                           scroll.isScrollEnabled,
                           scroll.contentSize.width > scroll.bounds.width + 4 {
                            // Only allow full-width swipe-back if the horizontal shelf is already at its leading edge.
                            if scroll.contentOffset.x > 4 {
                                return false
                            }
                        }
                        cursor = v.superview
                    }
                }
                return true
            }

            // Native interactivePopGestureRecognizer delegate path:
            // Never intercept touches inside the top-left back button / navigation bar hit zone.
            let loc = gestureRecognizer.location(in: nav.view)
            let safeTop = nav.view.safeAreaInsets.top
            if loc.y < safeTop + 64 && loc.x < 112 {
                return false
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            if gestureRecognizer === fullWidthPanGesture {
                return false
            }
            // Native left-edge pop takes precedence over pan/scroll gestures (horizontal carousels & scroll views),
            // NEVER blocks tap/press recognizers on top-left back buttons.
            return otherGestureRecognizer is UIPanGestureRecognizer
        }

        @objc func handleFullWidthSwipeBack(_ pan: UIPanGestureRecognizer) {
            guard let nav = navigationController,
                  nav.viewControllers.count > 1,
                  let topView = nav.topViewController?.view else {
                return
            }

            let translationX = max(0, pan.translation(in: nav.view).x)
            let velocityX = pan.velocity(in: nav.view).x

            switch pan.state {
            case .began, .changed:
                let damped = min(topView.bounds.width * 0.48, translationX * 0.55)
                topView.transform = CGAffineTransform(translationX: damped, y: 0)

            case .ended:
                let shouldPop = translationX > 72 || velocityX > 420
                if shouldPop {
                    KinoHaptics.shared.selection()
                    topView.transform = .identity
                    nav.popViewController(animated: true)
                } else {
                    UIView.animate(
                        withDuration: 0.24,
                        delay: 0,
                        usingSpringWithDamping: 0.86,
                        initialSpringVelocity: 0.4,
                        options: [.allowUserInteraction, .beginFromCurrentState]
                    ) {
                        topView.transform = .identity
                    }
                }

            case .cancelled, .failed:
                UIView.animate(withDuration: 0.2) {
                    topView.transform = .identity
                }

            default:
                break
            }
        }
    }

    final class HostViewController: UIViewController {
        weak var coordinator: Coordinator?
        var showNavigationBar: Bool = true
        private weak var installedPanTargetView: UIView?
        private var installedPanGesture: UIPanGestureRecognizer?

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            restoreInteractivePopIfNeeded()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            restoreInteractivePopIfNeeded()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            restoreInteractivePopIfNeeded()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            restoreInteractivePopIfNeeded()
        }

        override func willMove(toParent parent: UIViewController?) {
            super.willMove(toParent: parent)
            if parent == nil {
                uninstallFullWidthPan()
            }
        }

        deinit {
            if let pan = installedPanGesture, let view = installedPanTargetView {
                view.removeGestureRecognizer(pan)
            }
        }

        private func uninstallFullWidthPan() {
            if let pan = installedPanGesture, let view = installedPanTargetView {
                view.removeGestureRecognizer(pan)
            }
            installedPanGesture = nil
            installedPanTargetView = nil
        }

        func restoreInteractivePopIfNeeded() {
            guard let nav = navigationController else { return }
            // Only apply from the active top view controller hierarchy so background root views cannot hijack a pushed detail view.
            var isTop = false
            var cursor: UIViewController? = self
            while let vc = cursor {
                if vc === nav.topViewController {
                    isTop = true
                    break
                }
                cursor = vc.parent
            }
            guard isTop else { return }
            if showNavigationBar && nav.isNavigationBarHidden {
                nav.setNavigationBarHidden(false, animated: false)
            }
            let canPop = nav.viewControllers.count > 1
            coordinator?.navigationController = nav
            if let pop = nav.interactivePopGestureRecognizer {
                pop.delegate = coordinator
                pop.isEnabled = canPop
            }

            // Install full-width right-swipe back gesture on pushed views so users can swipe back
            // smoothly from anywhere on cinema pages, not only the narrow 15pt screen bezel.
            if canPop, let topView = nav.topViewController?.view, let coordinator {
                if installedPanTargetView !== topView {
                    uninstallFullWidthPan()
                    let pan = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleFullWidthSwipeBack(_:)))
                    pan.cancelsTouchesInView = true
                    pan.maximumNumberOfTouches = 1
                    pan.delegate = coordinator
                    if let edgePop = nav.interactivePopGestureRecognizer {
                        pan.require(toFail: edgePop)
                    }
                    topView.addGestureRecognizer(pan)
                    installedPanTargetView = topView
                    installedPanGesture = pan
                    coordinator.targetView = topView
                    coordinator.fullWidthPanGesture = pan
                }
            } else {
                uninstallFullWidthPan()
            }
        }
    }
}
#endif

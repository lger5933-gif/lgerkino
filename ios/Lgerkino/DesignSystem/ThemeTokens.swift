import SwiftUI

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

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .obsidian: return "暗黑"
        case .translucent: return "通透"
        }
    }

    public var iconName: String {
        switch self {
        case .obsidian: return "moon.fill"
        case .translucent: return "sparkles"
        }
    }
}

private struct KinoGlassThemeKey: EnvironmentKey {
    static let defaultValue: KinoGlassTheme = .obsidian
}

// MARK: - Multi-Theme Accent Palette (Yingxia Rose Pink Default + 5 Curated Palettes)

public enum KinoAccentPalette: String, CaseIterable, Identifiable, Codable, Sendable {
    case rosePink
    case classicSlate
    case ocean
    case violet
    case mint
    case amber

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rosePink: return "樱花玫瑰"
        case .classicSlate: return "经典极夜"
        case .ocean: return "深海蓝"
        case .violet: return "紫罗兰"
        case .mint: return "薄荷青"
        case .amber: return "琥珀金"
        }
    }

    public var primaryHex: UInt32 {
        switch self {
        case .rosePink: return 0xFF4D88
        case .classicSlate: return 0x7A99C2
        case .ocean: return 0x3B82F6
        case .violet: return 0x8B5CF6
        case .mint: return 0x10B981
        case .amber: return 0xE5A95C
        }
    }

    public var brightHex: UInt32 {
        switch self {
        case .rosePink: return 0xFF7AA8
        case .classicSlate: return 0x9FBBE0
        case .ocean: return 0x60A5FA
        case .violet: return 0xA78BFA
        case .mint: return 0x34D399
        case .amber: return 0xF4C482
        }
    }

    public var deepHex: UInt32 {
        switch self {
        case .rosePink: return 0xD12A64
        case .classicSlate: return 0x52719A
        case .ocean: return 0x2563EB
        case .violet: return 0x6D28D9
        case .mint: return 0x059669
        case .amber: return 0xB87D38
        }
    }

    public var primary: Color { Color(hex: primaryHex) }
    public var bright: Color { Color(hex: brightHex) }
    public var deep: Color { Color(hex: deepHex) }
    public var glow: Color { Color(hex: primaryHex, opacity: 0.18) }
    public var stroke: Color { Color(hex: primaryHex, opacity: 0.42) }
}

private struct KinoAccentPaletteKey: EnvironmentKey {
    static let defaultValue: KinoAccentPalette = .rosePink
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

// MARK: - Lgerkino Design Tokens

public enum KinoTheme {
    // MARK: Palette
    public enum Palette {
        /// Primary OLED-friendly obsidian backdrop (`#06070A`)
        public static let canvas = Color(hex: 0x06070A)
        /// Secondary recessed canvas layer (`#0C0E14`)
        public static let canvasRecessed = Color(hex: 0x0C0E14)
        /// Primary elevated surface (`#12151D`)
        public static let surface = Color(hex: 0x12151D)
        /// Higher elevation card/popover surface (`#1A1E29`)
        public static let surfaceElevated = Color(hex: 0x1A1E29)
        /// Interactive hover/pressed fill (`#222736`)
        public static let surfaceInteractive = Color(hex: 0x222736)

        /// Primary Warm Amber accent (`#E5A95C`) — focus, progress, ember focal glow
        public static let amber = Color(hex: 0xE5A95C)
        /// Luminous ember core highlight (`#F4C482`)
        public static let amberBright = Color(hex: 0xF4C482)
        /// Deep burnished amber for gradients (`#B87D38`)
        public static let amberDeep = Color(hex: 0xB87D38)
        /// Subtle warm amber ambient glow (`rgba(229, 169, 92, 0.16)`)
        public static let amberGlow = Color(hex: 0xE5A95C, opacity: 0.16)
        /// Restrained amber stroke for active pills (`rgba(229, 169, 92, 0.38)`)
        public static let amberStroke = Color(hex: 0xE5A95C, opacity: 0.38)

        /// Primary high-contrast ink (`#F5F6F8`)
        public static let textPrimary = Color(hex: 0xF5F6F8)
        /// Secondary metadata ink (`#969EAD`)
        public static let textSecondary = Color(hex: 0x969EAD)
        /// Tertiary subtle caption ink (`#61697A`)
        public static let textTertiary = Color(hex: 0x61697A)

        /// Semantic status hues
        public static let liveRed = Color(hex: 0xE05252)
        public static let onlineGreen = Color(hex: 0x4EBA87)
        public static let bilibiliPink = Color(hex: 0xFB7299)
        public static let warningAmber = Color(hex: 0xE89B4C)

        /// Precision hairlines (0.5pt)
        public static let hairline = Color.white.opacity(0.09)
        public static let hairlineStrong = Color.white.opacity(0.18)
        public static let hairlineSubtle = Color.white.opacity(0.06)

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

        /// Theme-aware glass specular rim
        public static func glassRim(for theme: KinoGlassTheme) -> LinearGradient {
            theme == .translucent ? crystalRimGradient : glassRimGradient
        }

        /// Warm amber metallic button fill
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

        /// Obsidian ambient top sheen
        public static let ambientBackdropGradient = RadialGradient(
            colors: [
                Color(hex: 0xE5A95C, opacity: 0.11),
                Color(hex: 0x1E2942, opacity: 0.34),
                Color.clear
            ],
            center: UnitPoint(x: 0.5, y: -0.06),
            startRadius: 20,
            endRadius: 520
        )
    }

    // MARK: Typography
    // Strictly Apple native SF Pro + PingFang SC; zero decorative serifs.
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
        public static let ratingBadge = Font.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit()
        public static let progressMetric = Font.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit()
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
        /// Bottom clearance for the slim floating Obsidian Glass TabBar on iPhone / iPad compact
        public static let floatingDockClearance: CGFloat = 82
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
        /// Slow cinematic ambient reveal
        public static let cinemaFade = Animation.easeOut(duration: 0.32)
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

    public static func gridColumns(count: Int, spacing: CGFloat = 12) -> [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 0), spacing: spacing), count: max(1, count))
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
}

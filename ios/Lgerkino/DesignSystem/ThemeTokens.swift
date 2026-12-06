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

// MARK: - Lgerkino Design Tokens
// Single curated dark theme: Obsidian Canvas + Warm Amber focal glow + Tesla industrial restraint.

public enum KinoTheme {
    // MARK: Palette
    public enum Palette {
        /// Primary OLED-friendly obsidian backdrop (`#090A0D`)
        public static let canvas = Color(hex: 0x090A0D)
        /// Secondary recessed canvas layer (`#0E1015`)
        public static let canvasRecessed = Color(hex: 0x0E1015)
        /// Primary elevated surface (`#12141A`)
        public static let surface = Color(hex: 0x12141A)
        /// Higher elevation card/popover surface (`#181B22`)
        public static let surfaceElevated = Color(hex: 0x181B22)
        /// Interactive hover/pressed fill (`#20242E`)
        public static let surfaceInteractive = Color(hex: 0x20242E)

        /// Primary Warm Amber accent (`#E5A95C`) — focus, progress, ember focal glow
        public static let amber = Color(hex: 0xE5A95C)
        /// Luminous ember core highlight (`#F4C482`)
        public static let amberBright = Color(hex: 0xF4C482)
        /// Deep burnished amber for gradients (`#B87D38`)
        public static let amberDeep = Color(hex: 0xB87D38)
        /// Subtle warm amber ambient glow (`rgba(229, 169, 92, 0.16)`)
        public static let amberGlow = Color(hex: 0xE5A95C, opacity: 0.16)
        /// Restrained amber stroke for active pills (`rgba(229, 169, 92, 0.36)`)
        public static let amberStroke = Color(hex: 0xE5A95C, opacity: 0.36)

        /// Primary high-contrast ink (`#F5F6F8`)
        public static let textPrimary = Color(hex: 0xF5F6F8)
        /// Secondary metadata ink (`#8E95A3`)
        public static let textSecondary = Color(hex: 0x8E95A3)
        /// Tertiary subtle caption ink (`#565D6B`)
        public static let textTertiary = Color(hex: 0x565D6B)

        /// Semantic status hues
        public static let liveRed = Color(hex: 0xE05252)
        public static let onlineGreen = Color(hex: 0x4EBA87)
        public static let bilibiliPink = Color(hex: 0xFB7299)
        public static let warningAmber = Color(hex: 0xE89B4C)

        /// Precision hairlines (0.5pt)
        public static let hairline = Color.white.opacity(0.08)
        public static let hairlineStrong = Color.white.opacity(0.14)
        public static let hairlineSubtle = Color.white.opacity(0.05)

        /// Top-lit specular glass rim gradient (VisionOS / Tesla hardware glass sheen)
        public static let glassRimGradient = LinearGradient(
            colors: [
                Color.white.opacity(0.18),
                Color.white.opacity(0.06),
                Color.white.opacity(0.02)
            ],
            startPoint: .top,
            endPoint: .bottom
        )

        /// Warm amber metallic button fill
        public static let amberButtonGradient = LinearGradient(
            colors: [amberBright, amber, amberDeep],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )

        /// Obsidian ambient top sheen
        public static let ambientBackdropGradient = RadialGradient(
            colors: [
                Color(hex: 0xE5A95C, opacity: 0.085),
                Color(hex: 0x1A1F2C, opacity: 0.22),
                Color.clear
            ],
            center: UnitPoint(x: 0.5, y: -0.08),
            startRadius: 24,
            endRadius: 460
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
        public static let telemetry = Font.system(size: 11.5, weight: .medium, design: .default).monospacedDigit()
        public static let telemetryLarge = Font.system(size: 20, weight: .semibold, design: .default).monospacedDigit()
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
        /// Bottom clearance for the floating Obsidian Glass TabBar on iPhone
        public static let floatingDockClearance: CGFloat = 104
    }

    // MARK: Motion Physics
    public enum Motion {
        /// Primary restrained damping spring (`response: 0.32, dampingFraction: 0.86`)
        public static let standard = Animation.spring(response: 0.32, dampingFraction: 0.86)
        /// Matched-geometry tab & filter pill glide
        public static let pillGlide = Animation.spring(response: 0.34, dampingFraction: 0.84)
        /// Tactile micro-press rebound
        public static let press = Animation.spring(response: 0.22, dampingFraction: 0.80)
        /// Slow cinematic ambient reveal
        public static let cinemaFade = Animation.easeOut(duration: 0.38)
    }
}

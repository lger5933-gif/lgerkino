import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Pure Monochrome Canvas Palette

struct MusicCanvasPalette {
    let isDark: Bool

    static func resolve(_ mode: MusicAppearanceMode, systemScheme: ColorScheme) -> MusicCanvasPalette {
        switch mode {
        case .pureBlack: return MusicCanvasPalette(isDark: true)
        case .softWhite: return MusicCanvasPalette(isDark: false)
        case .system: return MusicCanvasPalette(isDark: systemScheme == .dark)
        }
    }

    var canvas: Color {
        isDark ? Color(red: 0, green: 0, blue: 0) : Color(red: 0.969, green: 0.969, blue: 0.961) // #000000 / #F7F7F5
    }

    var surface: Color {
        isDark ? Color(red: 0.067, green: 0.067, blue: 0.075) : Color.white // #111113 / #FFFFFF
    }

    var tile: Color {
        isDark ? Color(red: 0.11, green: 0.11, blue: 0.122) : Color(red: 0.945, green: 0.945, blue: 0.935)
    }

    var textPrimary: Color {
        isDark ? Color.white.opacity(0.95) : Color(red: 0.067, green: 0.067, blue: 0.067).opacity(0.92)
    }

    var textSecondary: Color {
        isDark ? Color.white.opacity(0.52) : Color(red: 0.067, green: 0.067, blue: 0.067).opacity(0.52)
    }

    var textTertiary: Color {
        isDark ? Color.white.opacity(0.28) : Color(red: 0.067, green: 0.067, blue: 0.067).opacity(0.30)
    }

    var hairline: Color {
        isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.10)
    }

    var inkStroke: Color {
        isDark ? Color.white.opacity(0.88) : Color(red: 0.09, green: 0.09, blue: 0.09).opacity(0.88)
    }

    var vermilion: Color {
        Color(red: 0.980, green: 0.176, blue: 0.282) // #FA2D48 Apple Music / Vermilion ink accent
    }

    var paperSleeve: Color {
        isDark ? Color(red: 0.90, green: 0.88, blue: 0.84) : Color(red: 0.93, green: 0.91, blue: 0.87)
    }

    var paperInnerBorder: Color {
        Color.black.opacity(0.12)
    }

    var preferredColorScheme: ColorScheme {
        isDark ? .dark : .light
    }
}

// MARK: - Cached Async Artwork View (Zero Main-Thread Disk I/O)

struct MusicArtworkImage: View {
    let urlString: String?
    var placeholderSymbol: String = "music.note"
    var maxPixelSize: Int = 600

    #if canImport(UIKit)
    @State private var loadedImage: UIImage?
    #endif

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(white: 0.16), Color(white: 0.10)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            #if canImport(UIKit)
            if let img = loadedImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: placeholderSymbol)
                    .font(.system(size: 24, weight: .ultraLight))
                    .foregroundStyle(Color.white.opacity(0.32))
            }
            #endif
        }
        .clipped()
        #if canImport(UIKit)
        .onAppear {
            if let urlString, let mem = KinoImageCache.shared.memoryCachedImage(for: urlString, maxPixelSize: maxPixelSize) {
                loadedImage = mem
            }
        }
        .task(id: urlString ?? "") {
            guard let urlString, !urlString.isEmpty else {
                loadedImage = nil
                return
            }
            if let mem = KinoImageCache.shared.memoryCachedImage(for: urlString, maxPixelSize: maxPixelSize) {
                loadedImage = mem
                return
            }
            let fetched = await KinoImageCache.shared.loadImage(from: urlString, maxPixelSize: maxPixelSize)
            if !Task.isCancelled {
                loadedImage = fetched
            }
        }
        #endif
    }
}

// MARK: - Tactile Physical Vinyl Album Sleeve + Grooved LP Disc

struct PhysicalVinylSleeveView: View {
    let artworkURL: String?
    let sleeveSize: CGFloat
    let isPlaying: Bool
    let palette: MusicCanvasPalette
    var discPeekingRatio: CGFloat = 0.30
    var showHandDrawnHeartOverlay: Bool = false

    @State private var spinAngle: Double = 0

    var body: some View {
        let discDiameter = sleeveSize * 0.88
        let peekOffset = sleeveSize * (isPlaying ? discPeekingRatio : discPeekingRatio * 0.62)

        ZStack(alignment: .leading) {
            // Physical grooved black LP vinyl record peeking gracefully from right side of sleeve
            vinylDisc(diameter: discDiameter)
                .offset(x: (sleeveSize - discDiameter) * 0.5 + peekOffset)
                .animation(.spring(response: 0.55, dampingFraction: 0.78), value: isPlaying)

            // Matte warm-paper physical album jacket
            ZStack {
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .fill(palette.paperSleeve)
                    .overlay(
                        // Subtle paper spine crease along left edge
                        HStack(spacing: 0) {
                            Rectangle()
                                .fill(Color.black.opacity(0.08))
                                .frame(width: 2)
                            Rectangle()
                                .fill(Color.white.opacity(0.28))
                                .frame(width: 1)
                            Spacer()
                        }
                        .padding(.leading, sleeveSize * 0.03)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .stroke(palette.paperInnerBorder, lineWidth: 0.6)
                    )

                if showHandDrawnHeartOverlay {
                    HandDrawnHeartPath()
                        .stroke(
                            palette.vermilion,
                            style: StrokeStyle(lineWidth: max(2.8, sleeveSize * 0.032), lineCap: .round, lineJoin: .round)
                        )
                        .frame(width: sleeveSize * 0.44, height: sleeveSize * 0.40)
                        .rotationEffect(.degrees(-4))
                } else {
                    MusicArtworkImage(urlString: artworkURL, maxPixelSize: 640)
                        .frame(width: sleeveSize * 0.86, height: sleeveSize * 0.86)
                        .clipShape(RoundedRectangle(cornerRadius: 1.5, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .stroke(Color.black.opacity(0.08), lineWidth: 0.5)
                        )
                }
            }
            .frame(width: sleeveSize, height: sleeveSize)
            .shadow(
                color: Color.black.opacity(palette.isDark ? 0.55 : 0.16),
                radius: palette.isDark ? 16 : 12,
                x: 0,
                y: 8
            )
        }
        .frame(width: sleeveSize + peekOffset * 0.72, height: sleeveSize, alignment: .leading)
    }

    private func vinylDisc(diameter: CGFloat) -> some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(white: 0.16),
                            Color(white: 0.05),
                            Color(white: 0.11),
                            Color(white: 0.04)
                        ],
                        center: .center,
                        startRadius: diameter * 0.14,
                        endRadius: diameter * 0.50
                    )
                )

            // Fine vinyl grooves
            ForEach([0.46, 0.41, 0.36, 0.31, 0.26], id: \.self) { ratio in
                Circle()
                    .stroke(Color.white.opacity(0.075), lineWidth: 0.5)
                    .frame(width: diameter * ratio * 2, height: diameter * ratio * 2)
            }

            // Subtle angular vinyl sheen
            Circle()
                .fill(
                    AngularGradient(
                        colors: [
                            Color.white.opacity(0.0),
                            Color.white.opacity(0.11),
                            Color.white.opacity(0.0),
                            Color.white.opacity(0.07),
                            Color.white.opacity(0.0)
                        ],
                        center: .center
                    )
                )

            // Minimalist off-white paper center label + spindle hole
            Circle()
                .fill(Color(red: 0.89, green: 0.87, blue: 0.83))
                .frame(width: diameter * 0.30, height: diameter * 0.30)
            Circle()
                .fill(Color.black.opacity(0.85))
                .frame(width: diameter * 0.045, height: diameter * 0.045)
        }
        .frame(width: diameter, height: diameter)
        .rotationEffect(.degrees(spinAngle))
        .shadow(color: Color.black.opacity(palette.isDark ? 0.5 : 0.18), radius: 10, x: 4, y: 6)
        .onAppear {
            if isPlaying { startSpinning() }
        }
        .onChange(of: isPlaying) { playing in
            if playing {
                startSpinning()
            } else {
                withAnimation(.easeOut(duration: 0.45)) {
                    spinAngle += 6
                }
            }
        }
    }

    private func startSpinning() {
        withAnimation(.linear(duration: 18).repeatForever(autoreverses: false)) {
            spinAngle += 360
        }
    }
}

// MARK: - Hand-Drawn Minimalist Ink Shapes & Controls

/// Organic hand-drawn heart path used across player & collector's vinyl sleeve.
struct HandDrawnHeartPath: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var p = Path()
        p.move(to: CGPoint(x: w * 0.50, y: h * 0.90))
        p.addCurve(
            to: CGPoint(x: w * 0.08, y: h * 0.36),
            control1: CGPoint(x: w * 0.28, y: h * 0.74),
            control2: CGPoint(x: w * 0.06, y: h * 0.55)
        )
        p.addCurve(
            to: CGPoint(x: w * 0.50, y: h * 0.25),
            control1: CGPoint(x: w * 0.09, y: h * 0.12),
            control2: CGPoint(x: w * 0.36, y: h * 0.06)
        )
        p.addCurve(
            to: CGPoint(x: w * 0.92, y: h * 0.35),
            control1: CGPoint(x: w * 0.65, y: h * 0.05),
            control2: CGPoint(x: w * 0.93, y: h * 0.13)
        )
        p.addCurve(
            to: CGPoint(x: w * 0.49, y: h * 0.91),
            control1: CGPoint(x: w * 0.91, y: h * 0.56),
            control2: CGPoint(x: w * 0.70, y: h * 0.75)
        )
        return p
    }
}

struct HandDrawnHeartButton: View {
    let isLiked: Bool
    let palette: MusicCanvasPalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if isLiked {
                    HandDrawnHeartPath()
                        .fill(palette.vermilion.opacity(0.18))
                }
                HandDrawnHeartPath()
                    .stroke(
                        isLiked ? palette.vermilion : palette.textSecondary,
                        style: StrokeStyle(lineWidth: 1.55, lineCap: .round, lineJoin: .round)
                    )
            }
            .frame(width: 22, height: 20)
            .padding(6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .scaleEffect(isLiked ? 1.06 : 1.0)
        .animation(.spring(response: 0.32, dampingFraction: 0.62), value: isLiked)
    }
}

/// Delicate hand-drawn radio-wave icon (Standard <-> Private FM toggle, zero text).
struct HandDrawnRadioButton: View {
    let isActiveFM: Bool
    let palette: MusicCanvasPalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Canvas { ctx, size in
                    let w = size.width
                    let h = size.height
                    let cx = w * 0.5
                    let cy = h * 0.55
                    let strokeColor = isActiveFM ? palette.inkStroke : palette.textSecondary

                    // Center organic dot
                    var dot = Path()
                    dot.addEllipse(in: CGRect(x: cx - 2.3, y: cy - 2.3, width: 4.6, height: 4.6))
                    ctx.stroke(dot, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.35, lineCap: .round))

                    // Left inner & outer hand-drawn arcs
                    var leftInner = Path()
                    leftInner.move(to: CGPoint(x: cx - 5.5, y: cy - 4.8))
                    leftInner.addQuadCurve(to: CGPoint(x: cx - 5.2, y: cy + 5.0), control: CGPoint(x: cx - 8.8, y: cy + 0.2))
                    ctx.stroke(leftInner, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.25, lineCap: .round))

                    var leftOuter = Path()
                    leftOuter.move(to: CGPoint(x: cx - 9.4, y: cy - 7.8))
                    leftOuter.addQuadCurve(to: CGPoint(x: cx - 9.0, y: cy + 8.0), control: CGPoint(x: cx - 14.0, y: cy + 0.1))
                    ctx.stroke(leftOuter, with: .color(strokeColor.opacity(0.85)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))

                    // Right inner & outer hand-drawn arcs
                    var rightInner = Path()
                    rightInner.move(to: CGPoint(x: cx + 5.4, y: cy - 5.0))
                    rightInner.addQuadCurve(to: CGPoint(x: cx + 5.6, y: cy + 4.8), control: CGPoint(x: cx + 9.0, y: cy - 0.1))
                    ctx.stroke(rightInner, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.25, lineCap: .round))

                    var rightOuter = Path()
                    rightOuter.move(to: CGPoint(x: cx + 9.2, y: cy - 8.0))
                    rightOuter.addQuadCurve(to: CGPoint(x: cx + 9.6, y: cy + 7.8), control: CGPoint(x: cx + 14.2, y: cy + 0.2))
                    ctx.stroke(rightOuter, with: .color(strokeColor.opacity(0.85)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                }
                .frame(width: 34, height: 24)

                // Subtle vermilion ink dot when FM is seamlessly active
                if isActiveFM {
                    Circle()
                        .fill(palette.vermilion)
                        .frame(width: 5.5, height: 5.5)
                        .offset(x: 2, y: 0)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.35, dampingFraction: 0.72), value: isActiveFM)
        .accessibilityLabel(isActiveFM ? "私人 FM 已开启，轻点切回标准播放" : "切换到私人 FM")
    }
}

/// THE single hand-drawn circular Play/Pause control button (no Next/Previous buttons on main stage).
struct HandDrawnSinglePauseButton: View {
    let isPlaying: Bool
    let isBuffering: Bool
    let palette: MusicCanvasPalette
    var size: CGFloat = 60
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                // Organic slightly imperfect double-stroke fine-liner circle
                Canvas { ctx, sz in
                    let inset: CGFloat = 3.5
                    let rect1 = CGRect(x: inset, y: inset, width: sz.width - inset * 2, height: sz.height - inset * 2)
                    let rect2 = CGRect(x: inset + 1.0, y: inset - 0.7, width: sz.width - inset * 2 - 1.2, height: sz.height - inset * 2 + 1.4)
                    ctx.stroke(Path(ellipseIn: rect1), with: .color(palette.inkStroke), style: StrokeStyle(lineWidth: 1.35, lineCap: .round))
                    ctx.stroke(Path(ellipseIn: rect2), with: .color(palette.inkStroke.opacity(0.32)), style: StrokeStyle(lineWidth: 0.85, lineCap: .round))
                }

                if isBuffering {
                    ProgressView()
                        .tint(palette.inkStroke)
                        .scaleEffect(0.85)
                } else if isPlaying {
                    // Hand-drawn organic pause bars
                    Canvas { ctx, sz in
                        let cx = sz.width * 0.5
                        let cy = sz.height * 0.5
                        var leftBar = Path()
                        leftBar.move(to: CGPoint(x: cx - 5.2, y: cy - 9.0))
                        leftBar.addQuadCurve(to: CGPoint(x: cx - 5.4, y: cy + 9.2), control: CGPoint(x: cx - 5.9, y: cy))
                        var rightBar = Path()
                        rightBar.move(to: CGPoint(x: cx + 5.2, y: cy - 8.8))
                        rightBar.addQuadCurve(to: CGPoint(x: cx + 5.0, y: cy + 9.0), control: CGPoint(x: cx + 5.8, y: cy))
                        let style = StrokeStyle(lineWidth: 3.1, lineCap: .round)
                        ctx.stroke(leftBar, with: .color(palette.inkStroke), style: style)
                        ctx.stroke(rightBar, with: .color(palette.inkStroke), style: style)
                    }
                } else {
                    // Hand-drawn organic play triangle
                    Canvas { ctx, sz in
                        let cx = sz.width * 0.52
                        let cy = sz.height * 0.5
                        var tri = Path()
                        tri.move(to: CGPoint(x: cx - 6.5, y: cy - 9.5))
                        tri.addLine(to: CGPoint(x: cx + 9.5, y: cy + 0.3))
                        tri.addLine(to: CGPoint(x: cx - 6.8, y: cy + 9.5))
                        tri.closeSubpath()
                        ctx.stroke(tri, with: .color(palette.inkStroke), style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
                        ctx.fill(tri, with: .color(palette.inkStroke.opacity(0.90)))
                    }
                }
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isPlaying ? "暂停" : "播放")
    }
}

/// Delicate organic hand-drawn ink progress stroke (zero timestamps at rest; reveals time while scrubbing).
struct HandDrawnInkProgressBar: View {
    let progress: Double
    let currentTime: TimeInterval
    let duration: TimeInterval
    let palette: MusicCanvasPalette
    let onSeek: (TimeInterval) -> Void

    @State private var isDragging: Bool = false
    @State private var dragProgress: Double = 0

    private var displayedProgress: Double {
        isDragging ? dragProgress : progress
    }

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let clamped = min(max(displayedProgress, 0), 1)
                let beadX = width * clamped

                ZStack(alignment: .leading) {
                    // Full organic background ink trace
                    HandDrawnWaveStrokePath(amplitude: 1.1)
                        .stroke(palette.hairline, style: StrokeStyle(lineWidth: isDragging ? 2.4 : 1.35, lineCap: .round))
                        .frame(height: 10)

                    // Active elapsed organic ink stroke clipped to progress
                    HandDrawnWaveStrokePath(amplitude: 1.1)
                        .stroke(palette.inkStroke, style: StrokeStyle(lineWidth: isDragging ? 2.6 : 1.55, lineCap: .round))
                        .frame(height: 10)
                        .mask(
                            HStack(spacing: 0) {
                                Rectangle().frame(width: max(0, beadX))
                                Spacer(minLength: 0)
                            }
                        )

                    // Tiny hand-drawn ink bead
                    Circle()
                        .fill(palette.inkStroke)
                        .frame(width: isDragging ? 10 : 6.5, height: isDragging ? 10 : 6.5)
                        .position(x: min(max(beadX, 4), width - 4), y: geo.size.height * 0.5)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            isDragging = true
                            dragProgress = min(max(value.location.x / width, 0), 1)
                        }
                        .onEnded { value in
                            let ratio = min(max(value.location.x / width, 0), 1)
                            isDragging = false
                            if duration > 0 {
                                onSeek(duration * ratio)
                            }
                        }
                )
            }
            .frame(height: 22)

            // Timestamps stay completely hidden at rest; appear softly only while scrubbing
            if isDragging && duration > 0 {
                HStack {
                    Text(Self.formatTime(duration * dragProgress))
                    Spacer()
                    Text(Self.formatTime(duration))
                }
                .font(.system(size: 11, weight: .regular, design: .monospaced))
                .foregroundStyle(palette.textSecondary)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: isDragging)
    }

    private static func formatTime(_ sec: TimeInterval) -> String {
        let total = max(0, Int(sec.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

struct HandDrawnWaveStrokePath: Shape {
    var amplitude: CGFloat = 1.0

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let midY = rect.midY
        let w = rect.width
        p.move(to: CGPoint(x: 0, y: midY + amplitude * 0.3))
        p.addCurve(
            to: CGPoint(x: w * 0.35, y: midY - amplitude * 0.6),
            control1: CGPoint(x: w * 0.12, y: midY - amplitude * 0.8),
            control2: CGPoint(x: w * 0.24, y: midY + amplitude * 0.5)
        )
        p.addCurve(
            to: CGPoint(x: w * 0.72, y: midY + amplitude * 0.5),
            control1: CGPoint(x: w * 0.48, y: midY - amplitude * 0.7),
            control2: CGPoint(x: w * 0.60, y: midY + amplitude * 0.9)
        )
        p.addQuadCurve(
            to: CGPoint(x: w, y: midY - amplitude * 0.2),
            control: CGPoint(x: w * 0.86, y: midY - amplitude * 0.4)
        )
        return p
    }
}

/// Delicate curved upward brushstroke at bottom edge hinting swipe up for Playlist space.
struct HandDrawnUpwardArc: View {
    let palette: MusicCanvasPalette

    var body: some View {
        Canvas { ctx, size in
            var p = Path()
            p.move(to: CGPoint(x: 2, y: size.height - 2))
            p.addQuadCurve(
                to: CGPoint(x: size.width - 2, y: size.height - 2),
                control: CGPoint(x: size.width * 0.5, y: 1)
            )
            ctx.stroke(p, with: .color(palette.textTertiary), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
        }
        .frame(width: 28, height: 8)
    }
}

/// Hand-drawn ink brushstroke underline for active editorial tabs.
struct HandDrawnBrushUnderline: View {
    let palette: MusicCanvasPalette
    var width: CGFloat = 30

    var body: some View {
        HandDrawnWaveStrokePath(amplitude: 1.1)
            .stroke(palette.inkStroke, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            .frame(width: width, height: 6)
    }
}

/// Hand-drawn horizontal organic ink divider used in the V2 Playlist catalog.
struct HandDrawnInkDivider: View {
    let palette: MusicCanvasPalette

    var body: some View {
        HandDrawnWaveStrokePath(amplitude: 0.8)
            .stroke(palette.hairline, style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
            .frame(height: 6)
    }
}

/// Delicate hand-drawn open play triangle for the unboxed "我喜欢的音乐" collector hero.
struct HandDrawnPlayTriangleButton: View {
    let palette: MusicCanvasPalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Canvas { ctx, size in
                var p = Path()
                p.move(to: CGPoint(x: 3, y: 2.5))
                p.addLine(to: CGPoint(x: size.width - 2.5, y: size.height * 0.51))
                p.addLine(to: CGPoint(x: 3.5, y: size.height - 2.5))
                p.closeSubpath()
                ctx.stroke(p, with: .color(palette.inkStroke), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
            .frame(width: 20, height: 22)
            .padding(6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

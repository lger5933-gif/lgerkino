import SwiftUI

/// A touch belongs to one playback generation, even if the track changes under the finger.
struct MusicScrubSession {
    private(set) var generation: UInt64?
    private(set) var fraction = 0.0
    private var lastDetent = -1
    private var lastPulse = -Double.infinity

    mutating func update(x: CGFloat, width: CGFloat, generation current: UInt64, duration: TimeInterval) -> TimeInterval? {
        guard width.isFinite, width > 0, x.isFinite else { return nil }
        if generation == nil { generation = current }
        guard accepts(current), duration.isFinite, duration > 0 else { return nil }
        fraction = min(1, max(0, Double(x / width)))
        return fraction * duration
    }

    func accepts(_ current: UInt64) -> Bool {
        generation == current
    }

    mutating func shouldPulse(at time: TimeInterval) -> Bool {
        let detent = Int((fraction * 20).rounded())
        guard detent != lastDetent, time - lastPulse >= 0.065 else { return false }
        lastPulse = time
        lastDetent = detent
        return true
    }

    static func timestamp(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < Double(Int.max) else { return "--:--" }
        let total = Int(seconds)
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, (total / 60) % 60, total % 60)
        }
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

/// Both player themes use one fixed-height gesture surface. Drag feedback is drawn
/// inside the reserved space so the title, artwork and transport stay stationary.
struct MusicSeekBar: View {
    @ObservedObject var clock: MusicPlaybackClock
    let palette: MusicCanvasPalette
    var waveformSeed: String?
    let onSeek: (TimeInterval) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drag = MusicScrubSession()
    @GestureState private var touching = false
    @State private var amplitudes = [CGFloat]()

    private var luminous: Bool { waveformSeed == nil }
    private var dragging: Bool { drag.accepts(clock.playbackGeneration) && canSeek }
    private var canSeek: Bool { clock.duration.isFinite && clock.duration > 0 }
    private var progress: Double {
        guard canSeek else { return 0 }
        return dragging ? drag.fraction : clock.progress
    }

    var body: some View {
        let time = dragging ? drag.fraction * clock.duration : clock.effectiveTime
        let elapsed = MusicScrubSession.timestamp(time)
        let remaining = canSeek ? "-" + MusicScrubSession.timestamp(max(0, clock.duration - time)) : "--:--"
        let ink = luminous ? Color.white.opacity(0.96) : palette.subtitleInk

        GeometryReader { geo in
            let width = max(1, geo.size.width)
            VStack(spacing: 2) {
                Group {
                    if luminous {
                        luminousTrack(width: width)
                    } else {
                        paperTrack(width: width)
                    }
                }
                .frame(width: width, height: 28)
                HStack {
                    Text(elapsed).contentTransition(.numericText())
                        .foregroundStyle(dragging && !luminous ? palette.vermilion : ink)
                    Spacer(minLength: 4)
                    Text(remaining).contentTransition(.numericText()).foregroundStyle(ink)
                }
                .font(.system(size: 13, weight: luminous ? .semibold : .medium, design: .monospaced))
                .monospacedDigit()
                .animation((dragging || reduceMotion) ? nil : KinoTheme.Motion.control, value: elapsed)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(height: 18)
            }
            .contentShape(Rectangle())
            .gesture(scrubGesture(width: width))
        }
        .frame(height: 48)
        .onChange(of: touching) { active in
            if !active { reset() }
        }
        .onDisappear { reset() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("播放进度")
        .accessibilityValue(canSeek ? "\(elapsed)，共 \(MusicScrubSession.timestamp(clock.duration))" : "时长未知")
        .accessibilityAdjustableAction { direction in
            guard canSeek else { return }
            switch direction {
            case .increment: onSeek(min(clock.duration, clock.currentTime + 10))
            case .decrement: onSeek(max(0, clock.currentTime - 10))
            @unknown default: break
            }
        }
    }

    private func scrubGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($touching) { _, active, _ in active = true }
            .onChanged { value in
                guard let time = drag.update(x: value.location.x, width: width,
                                             generation: clock.playbackGeneration, duration: clock.duration) else { return }
                if let waveformSeed, amplitudes.isEmpty {
                    amplitudes = Self.deterministicWaveform(seed: waveformSeed, count: 42)
                }
                if drag.shouldPulse(at: ProcessInfo.processInfo.systemUptime) {
                    KinoHaptics.shared.selection()
                }
                if clock.scrubbingTime != time { clock.scrubbingTime = time }
            }
            .onEnded { value in
                defer { reset() }
                guard drag.accepts(clock.playbackGeneration),
                      let target = drag.update(x: value.location.x, width: width,
                                               generation: clock.playbackGeneration, duration: clock.duration) else { return }
                onSeek(target)
            }
    }

    private func reset() {
        guard drag.generation != nil else { return }
        if drag.accepts(clock.playbackGeneration), clock.scrubbingTime != nil { clock.scrubbingTime = nil }
        drag = MusicScrubSession()
        amplitudes = []
    }

    private func luminousTrack(width: CGFloat) -> some View {
        let thickness: CGFloat = dragging ? 6.5 : 3.5
        let x = width * CGFloat(progress)
        return ZStack(alignment: .leading) {
            Capsule().fill(Color.white.opacity(dragging ? 0.32 : 0.23)).frame(height: thickness)
            Capsule().fill(Color.white.opacity(dragging ? 1 : 0.88))
                .frame(width: max(thickness, x), height: thickness)
            if dragging {
                Circle().fill(.clear)
                    .frame(width: 24, height: 24)
                    .kinoLiquidGlass(interactive: true, in: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.6), lineWidth: 0.75))
                    .offset(x: max(0, min(width - 24, x - 12)))
                    .allowsHitTesting(false)
            }
        }
        .animation(reduceMotion ? nil : KinoTheme.Motion.tap, value: dragging)
    }

    private func paperTrack(width: CGFloat) -> some View {
        let x = width * CGFloat(progress)
        let bars = amplitudes
        let tint = palette.vermilion
        let dim = palette.iconMuted.opacity(0.44)
        return ZStack(alignment: .leading) {
            if dragging {
                Canvas { context, size in
                    let stride = size.width / CGFloat(max(1, bars.count))
                    let barWidth = max(1, stride - 2.2)
                    for (index, amplitude) in bars.enumerated() {
                        let mid = (CGFloat(index) + 0.5) * stride
                        let h = max(3.5, amplitude * 26)
                        let rect = CGRect(x: mid - barWidth / 2, y: (size.height - h) / 2, width: barWidth, height: h)
                        context.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2), with: .color(mid <= x ? tint : dim))
                    }
                }
                .transition(.opacity)
            } else {
                Capsule().fill(palette.iconMuted.opacity(0.32)).frame(height: 2)
                Capsule().fill(palette.iconPrimary.opacity(0.86)).frame(width: x, height: 2)
            }
            Capsule()
                .fill(dragging ? palette.iconPrimary : tint)
                .frame(width: 2.6, height: dragging ? 28 : 11)
                .offset(x: max(0, min(width - 2.6, x - 1.3)))
        }
        .animation(reduceMotion ? nil : KinoTheme.Motion.tap, value: dragging)
    }

    /// Deterministic organic acoustic waveform amplitudes (0.16...1.0) per track ID.
    private static func deterministicWaveform(seed: String, count: Int) -> [CGFloat] {
        var state: UInt64 = 0xCBF29CE484222325
        for byte in seed.utf8 {
            state ^= UInt64(byte)
            state = state &* 0x100000001B3
        }
        if state == 0xCBF29CE484222325 {
            state = 0x9E3779B97F4A7C15
        }

        func nextUnit() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double((state >> 33) & 0xFFFF) / 65535.0
        }

        var raw: [Double] = []
        raw.reserveCapacity(count)
        for i in 0..<count {
            let x = Double(i) / Double(max(1, count - 1))
            // Musical envelope: gentle intro, energetic mid, soft outro
            let envelope = sin(x * Double.pi) * 0.65 + 0.35
            let chorusBoost = 0.78 + 0.22 * sin(x * Double.pi * 3.0)
            let noise = 0.28 + nextUnit() * 0.72
            raw.append(min(1.0, max(0.16, noise * envelope * chorusBoost)))
        }
        return raw.map { CGFloat($0) }
    }
}

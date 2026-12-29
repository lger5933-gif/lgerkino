import SwiftUI

/// One transport for the record sleeve, motion artwork and expanded lyrics.
struct MusicGlassTransport: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let playbackMode: MusicPlaybackMode
    let isPlaying: Bool
    let isBuffering: Bool
    let palette: MusicCanvasPalette
    var tint: Color? = nil
    var playSize: CGFloat = 62
    var dismissesLyrics = false
    let onCycleMode: () -> Void
    let onPrevious: () -> Void
    let onTogglePlayPause: () -> Void
    let onNext: () -> Void
    let onQueue: () -> Void

    private func key(_ symbol: String, _ label: String, primary: Bool = false,
                     highlighted: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: primary ? 21 : 16, weight: .semibold))
                .foregroundStyle(highlighted ? palette.vermilion : palette.iconPrimary.opacity(primary ? 1 : 0.82))
                .modifier(KinoSymbolReplaceTransition())
                .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.91))
        .accessibilityLabel(label)
    }

    var body: some View {
        KinoGlassGroup(spacing: 5) {
            HStack(spacing: 10) {
                HStack(spacing: 0) {
                    key(playbackMode.sfSymbol, playbackMode.displayName,
                        highlighted: playbackMode != .listLoop && playbackMode != .sequential) {
                        KinoHaptics.shared.selection()
                        onCycleMode()
                    }
                    key("backward.fill", "上一首", primary: true, action: onPrevious)
                }
                .frame(height: min(52, playSize))
                .kinoLiquidGlass(tint: tint?.opacity(0.14), in: Capsule())

                Button {
                    KinoHaptics.shared.soft()
                    onTogglePlayPause()
                } label: {
                    ZStack {
                        Circle().fill(palette.iconPrimary.opacity(0.92))
                        if isBuffering {
                            ProgressView().tint(palette.canvas)
                        } else {
                            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: playSize * 0.36, weight: .bold))
                                .foregroundStyle(palette.canvas)
                                .offset(x: isPlaying ? 0 : 1.5)
                                .modifier(KinoSymbolReplaceTransition())
                        }
                    }
                    .frame(width: playSize - 7, height: playSize - 7)
                    .frame(width: playSize, height: playSize)
                    .contentShape(Circle())
                    .kinoLiquidGlass(tint: tint?.opacity(0.42), interactive: true, in: Circle())
                }
                .buttonStyle(KinoPressButtonStyle(scale: 0.92))
                .animation(reduceMotion ? nil : KinoTheme.Motion.control, value: isPlaying)
                .accessibilityLabel(isPlaying ? "暂停" : "播放")

                HStack(spacing: 0) {
                    key("forward.fill", "下一首", primary: true, action: onNext)
                    key(dismissesLyrics ? "chevron.down" : "music.note.list",
                        dismissesLyrics ? "收起歌词" : "播放队列", action: onQueue)
                }
                .frame(height: min(52, playSize))
                .kinoLiquidGlass(tint: tint?.opacity(0.14), in: Capsule())
            }
        }
        .frame(maxWidth: 460)
        .environment(\.colorScheme, palette.isDark ? .dark : .light)
    }
}

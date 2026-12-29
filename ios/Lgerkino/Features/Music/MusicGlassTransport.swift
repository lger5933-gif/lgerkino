import SwiftUI

/// The cover handles track changes. Keep the glass independent of the symbol
/// so reducing the material's opacity never fades the play state.
struct MusicGlassTransport: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var solid
    let isPlaying: Bool
    let isBuffering: Bool
    let palette: MusicCanvasPalette
    var playSize: CGFloat = 52
    let onTogglePlayPause: () -> Void

    var body: some View {
        Button {
            onTogglePlayPause()
        } label: {
            ZStack {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: playSize * 0.35, weight: .semibold))
                    .foregroundStyle(palette.iconPrimary)
                    .offset(x: isPlaying ? 0 : 1)
                    .modifier(KinoSymbolReplaceTransition())
                if isBuffering {
                    KinoOrbitSpinner(size: playSize - 9, lineWidth: 1.8)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: playSize, height: playSize)
            .background {
                Circle().fill(.clear)
                    .kinoLiquidGlass(interactive: true, in: Circle())
                    .opacity(solid ? 1 : 0.52)
            }
            .contentShape(Circle())
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
        .animation(reduceMotion ? nil : KinoTheme.Motion.control, value: isPlaying)
        .accessibilityLabel(isPlaying ? "暂停" : "播放")
        .accessibilityValue(isBuffering ? "正在缓冲" : "")
        .frame(maxWidth: .infinity)
        .environment(\.colorScheme, palette.preferredColorScheme)
    }
}

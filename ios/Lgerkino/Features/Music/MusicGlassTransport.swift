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
            KinoHaptics.shared.soft()
            onTogglePlayPause()
        } label: {
            ZStack {
                if isBuffering {
                    ProgressView().tint(palette.iconPrimary)
                } else {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: playSize * 0.35, weight: .semibold))
                        .foregroundStyle(palette.iconPrimary)
                        .offset(x: isPlaying ? 0 : 1)
                        .modifier(KinoSymbolReplaceTransition())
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
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : KinoTheme.Motion.control, value: isPlaying)
        .accessibilityLabel(isPlaying ? "暂停" : "播放")
        .frame(maxWidth: .infinity)
        .environment(\.colorScheme, palette.preferredColorScheme)
    }
}

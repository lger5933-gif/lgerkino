import SwiftUI

/// The sharp plate bleeds into a stationary, softly defocused continuation
/// behind the controls. Keep its center out of the lyrics column on an iPad.
enum MusicPosterLayout {
    static func plate(in size: CGSize, art: CGSize?, panoramic: Bool) -> CGSize {
        let ratio = (art?.height ?? 1) / max(1, art?.width ?? 1)
        if panoramic {
            return CGSize(width: min(size.width, max(size.width * 0.70, min(size.height / max(0.01, ratio), size.width * 0.81))),
                          height: size.height)
        }
        let height = size.width * min(1.36, max(1.14, ratio))
        return CGSize(width: size.width, height: min(size.height * 0.81, max(size.height * 0.61, height)))
    }
}

struct MusicPosterBackplate: View {
    let image: UIImage?
    let key: String
    let panoramic: Bool
    @State private var backdrop: UIImage?
    @Environment(\.scenePhase) private var scene

    var body: some View {
        GeometryReader { geo in
            if let backdrop {
                Image(uiImage: backdrop)
                    .resizable().scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .overlay {
                        LinearGradient(stops: [
                            .init(color: .black.opacity(0.12), location: 0.25),
                            .init(color: .black.opacity(0.68), location: panoramic ? 0.62 : 0.54),
                            .init(color: .black.opacity(0.82), location: 1)
                        ], startPoint: panoramic ? .leading : .top, endPoint: panoramic ? .trailing : .bottom)
                    }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: scene == .background ? "" : key) {
            guard scene != .background, let image, !key.isEmpty else { return }
            let pair = await FluidArtworkBlurCache.shared.preparePair(for: key, source: image)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.24)) { backdrop = pair?.heavy }
        }
    }
}

struct MusicPrintLight: ViewModifier {
    let travel: Double
    let angle: Double
    let energy: Double

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.layerEffect(
                ShaderLibrary.kinoPosterLight(.boundingRect, .float(Float(travel)),
                                              .float(Float(angle)), .float(Float(energy))),
                maxSampleOffset: CGSize(width: 2, height: 2), isEnabled: energy > 0
            )
        } else {
            content.overlay {
                LinearGradient(colors: [.clear, .white.opacity(0.08 * energy), .clear],
                    startPoint: UnitPoint(x: travel - 0.36, y: 0.38),
                    endPoint: UnitPoint(x: travel + 0.36, y: 0.62))
            }
        }
    }
}

/// One pose for the outgoing and incoming jacket so both meet at exactly
/// the same angle, scale, opacity and light when the selection changes.
struct MusicJacketPose {
    let turn: CGFloat
    let scale: CGFloat
    let opacity: Double
    let spine: CGFloat

    init(position: CGFloat, side: CGFloat, reduced: Bool) {
        turn = reduced ? 0 : min(1, max(-1, position))
        scale = 1 - 0.115 * abs(turn)
        opacity = 1 - 0.32 * Double(abs(turn))
        spine = min(6, side * 0.018) * turn
    }
}

struct MusicJacketSurface: ViewModifier {
    let position: CGFloat
    let side: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced

    func body(content: Content) -> some View {
        let pose = MusicJacketPose(position: position, side: side, reduced: reduced)
        let turn = pose.turn
        let shape = RoundedRectangle(cornerRadius: side >= 180 ? 16 : 10, style: .continuous)
        content
            .frame(width: side, height: side)
            .background {
                shape.fill(LinearGradient(colors: [.white.opacity(0.58), .gray, .black.opacity(0.86)],
                                          startPoint: .top, endPoint: .bottom))
                    .offset(x: pose.spine, y: abs(pose.spine) * 0.28)
                    .opacity(Double(abs(turn)) * 0.95)
            }
            .overlay {
                shape.fill(LinearGradient(colors: [.clear, .white.opacity(0.23), .white.opacity(0.05), .clear],
                    startPoint: UnitPoint(x: 0.08 + turn * 0.64, y: 0.35),
                    endPoint: UnitPoint(x: 0.92 + turn * 0.64, y: 0.65)))
                    .opacity(Double(abs(turn)))
                    .allowsHitTesting(false)
            }
            .scaleEffect(pose.scale)
            .rotation3DEffect(.degrees(-Double(turn) * 36), axis: (x: 0, y: 1, z: 0), perspective: 0.72)
            .rotationEffect(.degrees(Double(turn) * 2.4))
            .offset(y: abs(turn) * side * 0.034)
            .opacity(pose.opacity)
    }
}

/// A cached track can replace the texture in the same SwiftUI transaction.
/// Ease the new print into focus without transforming the console or backdrop.
private struct MusicPrintArrival: ViewModifier {
    let turn: Double
    func body(content: Content) -> some View {
        content
            .scaleEffect(1 + abs(turn) * 0.085)
            .rotation3DEffect(.degrees(8 * turn), axis: (x: 0, y: 1, z: 0), perspective: 0.42)
            .opacity(1 - abs(turn))
    }
}

extension AnyTransition {
    static func musicPrint(fromLeading: Bool) -> AnyTransition {
        .asymmetric(insertion: .modifier(
            active: MusicPrintArrival(turn: fromLeading ? 1 : -1),
            identity: MusicPrintArrival(turn: 0)
        ), removal: .opacity)
    }
}

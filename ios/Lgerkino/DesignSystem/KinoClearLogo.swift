import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Transparent title artwork used by cinematic hero cards. The text fallback
/// keeps the same baseline and prominence while the remote logo is loading or
/// when a catalog item has no ClearLogo.
public struct KinoClearLogo: View {
    public let urlString: String?
    public let fallbackTitle: String
    public var maxWidth: CGFloat
    public var maxHeight: CGFloat
    public var fallbackSize: CGFloat
    public var ink: Color

    #if canImport(UIKit)
    @State private var image: UIImage?
    #endif

    public init(
        urlString: String?,
        fallbackTitle: String,
        maxWidth: CGFloat = 250,
        maxHeight: CGFloat = 88,
        fallbackSize: CGFloat = 32,
        ink: Color = .white
    ) {
        self.urlString = urlString
        self.fallbackTitle = fallbackTitle
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
        self.fallbackSize = fallbackSize
        self.ink = ink
    }

    public var body: some View {
        Group {
            #if canImport(UIKit)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: maxWidth, maxHeight: maxHeight)
                    .shadow(color: .black.opacity(0.28), radius: 8, y: 2)
                    .accessibilityLabel(fallbackTitle)
            } else {
                textFallback
            }
            #else
            textFallback
            #endif
        }
        .frame(maxWidth: maxWidth, maxHeight: maxHeight)
        #if canImport(UIKit)
        .task(id: urlString) {
            guard let urlString, !urlString.isEmpty else {
                image = nil
                return
            }
            image = await KinoImageCache.shared.loadImage(from: urlString, maxPixelSize: 720)
        }
        #endif
    }

    private var textFallback: some View {
        Text(fallbackTitle)
            .font(.system(size: fallbackSize, weight: .bold))
            .foregroundStyle(ink)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .shadow(color: .black.opacity(0.42), radius: 6, y: 2)
    }
}

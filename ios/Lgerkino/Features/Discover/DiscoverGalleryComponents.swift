import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 4:5 Criterion / Apple TV+ Cinema Poster Gallery Carousel (86% Width + 5% Edge Peek + Official ClearLogo)

struct DiscoverCinemaHeroCarousel: View {
    let items: [DiscoverItem]
    @Binding var selectedIndex: Int
    let viewportWidth: CGFloat
    let isRegularLayout: Bool
    let glassTheme: KinoGlassTheme
    let accentColor: Color
    let onSelect: (DiscoverItem) -> Void

    @State private var dragOffset: CGFloat = 0
    @State private var isDraggingHorizontally: Bool = false

    private var safeIndex: Int {
        guard !items.isEmpty else { return 0 }
        return min(max(0, selectedIndex), items.count - 1)
    }

    private var cardWidth: CGFloat {
        if isRegularLayout {
            return min(680, max(440, viewportWidth * 0.78))
        }
        return max(260, viewportWidth * 0.855)
    }

    private var cardHeight: CGFloat {
        if isRegularLayout {
            return min(440, cardWidth * 0.62)
        }
        // True 4:5 vertical film-festival poster proportion
        return min(480, max(360, cardWidth * 1.25))
    }

    private let interCardSpacing: CGFloat = 12
    private var stepStride: CGFloat { cardWidth + interCardSpacing }

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                ForEach(visibleWindowIndices, id: \.self) { idx in
                    let item = items[idx]
                    let relPosition = CGFloat(idx - safeIndex) + (dragOffset / max(1, stepStride))
                    let absDist = min(abs(relPosition), 1.2)
                    let scale = 1.0 - min(0.08, absDist * 0.08)
                    let opacity = 1.0 - min(0.24, absDist * 0.24)
                    let xOffset = relPosition * stepStride

                    DiscoverHeroPosterSlide(
                        item: item,
                        cardWidth: cardWidth,
                        cardHeight: cardHeight,
                        isRegularLayout: isRegularLayout,
                        glassTheme: glassTheme,
                        isFocused: idx == safeIndex,
                        onTap: {
                            if idx == safeIndex {
                                KinoHaptics.shared.tap()
                                onSelect(item)
                            } else {
                                KinoHaptics.shared.selection()
                                withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                                    selectedIndex = idx
                                }
                            }
                        }
                    )
                    .scaleEffect(scale)
                    .opacity(opacity)
                    .offset(x: xOffset)
                    .zIndex(idx == safeIndex ? 2 : 1)
                }
            }
            .frame(width: viewportWidth, height: cardHeight)
            .contentShape(Rectangle())
            .simultaneousGesture(carouselSwipeGesture)

            if items.count > 1 {
                HStack(spacing: 5) {
                    ForEach(0..<min(items.count, 10), id: \.self) { idx in
                        let isCurrent = idx == safeIndex
                        Capsule(style: .continuous)
                            .fill(
                                isCurrent
                                    ? EditorialPalette.primaryInk(for: glassTheme)
                                    : EditorialPalette.tertiaryInk(for: glassTheme).opacity(0.45)
                            )
                            .frame(width: isCurrent ? 18 : 5, height: 4.5)
                            .animation(.spring(response: 0.28, dampingFraction: 0.82), value: safeIndex)
                    }
                }
            }
        }
        .onAppear {
            prefetchHeroNeighbors(around: safeIndex)
        }
        .onChange(of: safeIndex) { newIdx in
            prefetchHeroNeighbors(around: newIdx)
        }
    }

    private var visibleWindowIndices: [Int] {
        guard !items.isEmpty else { return [] }
        let lo = max(0, safeIndex - 1)
        let hi = min(items.count - 1, safeIndex + 1)
        return Array(lo...hi)
    }

    private var carouselSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if !isDraggingHorizontally {
                    guard abs(dx) > abs(dy) * 1.25 else { return }
                    isDraggingHorizontally = true
                }
                let atLeadingEdge = safeIndex == 0 && dx > 0
                let atTrailingEdge = safeIndex == items.count - 1 && dx < 0
                dragOffset = (atLeadingEdge || atTrailingEdge) ? dx * 0.28 : dx
            }
            .onEnded { value in
                defer { isDraggingHorizontally = false }
                guard isDraggingHorizontally else {
                    if dragOffset != 0 {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                            dragOffset = 0
                        }
                    }
                    return
                }
                let dx = value.translation.width
                let predicted = value.predictedEndTranslation.width
                let threshold = cardWidth * 0.22
                var target = safeIndex
                if (dx < -threshold || predicted < -cardWidth * 0.42) && safeIndex + 1 < items.count {
                    target = safeIndex + 1
                    KinoHaptics.shared.selection()
                } else if (dx > threshold || predicted > cardWidth * 0.42) && safeIndex - 1 >= 0 {
                    target = safeIndex - 1
                    KinoHaptics.shared.selection()
                }
                withAnimation(.spring(response: 0.36, dampingFraction: 0.85)) {
                    selectedIndex = target
                    dragOffset = 0
                }
            }
    }

    private func prefetchHeroNeighbors(around index: Int) {
        #if canImport(UIKit)
        var posterURLs: [String] = []
        var logoURLs: [String] = []
        for offset in [-1, 0, 1, 2] {
            let i = index + offset
            guard items.indices.contains(i) else { continue }
            let item = items[i]
            let art = isRegularLayout
                ? ((item.backdropURL?.isEmpty == false ? item.backdropURL : nil) ?? KinoHeroArtwork.highResPoster(item.posterURL))
                : (KinoHeroArtwork.highResPoster(item.posterURL).isEmpty ? (item.backdropURL ?? "") : KinoHeroArtwork.highResPoster(item.posterURL))
            if !art.isEmpty { posterURLs.append(art) }
            if let logo = item.logoURL, !logo.isEmpty { logoURLs.append(logo) }
        }
        KinoImageCache.shared.prefetch(urls: posterURLs, maxPixelSize: 960)
        KinoImageCache.shared.prefetch(urls: logoURLs, maxPixelSize: 720)
        #endif
    }
}

private struct DiscoverHeroPosterSlide: View {
    let item: DiscoverItem
    let cardWidth: CGFloat
    let cardHeight: CGFloat
    let isRegularLayout: Bool
    let glassTheme: KinoGlassTheme
    let isFocused: Bool
    let onTap: () -> Void

    private let cornerRadius: CGFloat = 24

    private var artworkURL: String {
        let backdrop = item.backdropURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let poster = KinoHeroArtwork.highResPoster(item.posterURL)
        if isRegularLayout {
            return backdrop.isEmpty ? poster : backdrop
        }
        return poster.isEmpty ? backdrop : poster
    }

    private var metadataLine: String {
        var parts: [String] = []
        if !item.genres.isEmpty {
            parts.append(item.genres.prefix(2).joined(separator: " · "))
        } else {
            parts.append(item.mediaType.displayName)
        }
        if let year = item.year {
            parts.append(String(year))
        } else if let date = item.releaseDate, date.count >= 4 {
            parts.append(String(date.prefix(4)))
        }
        if let primary = DiscoverRatingValue.compact(from: item.ratings).first {
            parts.append("\(EditorialMonochromeRatingBadge.shortLabel(for: primary.site)) \(primary.score)")
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        Button(action: onTap) {
            ZStack(alignment: .bottom) {
                // Top-aligned artwork prevents ever slicing off heads or top studio logos
                DiscoverTopAlignedPosterImage(
                    urlString: artworkURL,
                    placeholderIcon: item.mediaType == .anime ? "sparkles.tv" : "film",
                    maxPixelSize: 960
                )
                .frame(width: cardWidth, height: cardHeight)

                // Deep lower cinema legibility veil — top 48% remains 100% untouched original art
                LinearGradient(
                    stops: [
                        .init(color: Color.clear, location: 0.0),
                        .init(color: Color.clear, location: 0.46),
                        .init(color: Color(hex: 0x0C0B0A, opacity: 0.42), location: 0.66),
                        .init(color: Color(hex: 0x0C0B0A, opacity: 0.84), location: 0.86),
                        .init(color: Color(hex: 0x0C0B0A, opacity: 0.94), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)

                // Centered Apple TV+ / Criterion Official ClearLogo + Mono Metadata + Play CTA
                VStack(spacing: 10) {
                    if let logoURL = item.logoURL, !logoURL.isEmpty {
                        KinoClearLogo(
                            urlString: logoURL,
                            fallbackTitle: item.title,
                            maxWidth: min(cardWidth - 48, isRegularLayout ? 340 : 244),
                            maxHeight: isRegularLayout ? 82 : 70,
                            fallbackSize: isRegularLayout ? 30 : 25,
                            ink: Color(hex: 0xFAF8F4)
                        )
                    } else {
                        Text(item.title)
                            .font(EditorialTypography.serifTitle(size: isRegularLayout ? 32 : 26, weight: .bold))
                            .foregroundStyle(Color(hex: 0xFAF8F4))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .shadow(color: Color.black.opacity(0.45), radius: 8, x: 0, y: 2)
                            .padding(.horizontal, 12)
                    }

                    Text(metadataLine)
                        .font(EditorialTypography.monoMeta(size: 11, weight: .medium))
                        .tracking(0.35)
                        .foregroundStyle(Color(hex: 0xEAE4D7).opacity(0.88))
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10.5, weight: .bold))
                        Text("立即观看")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(Color(hex: 0x1A1816))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 9)
                    .background(Color(hex: 0xFBF9F4), in: Capsule(style: .continuous))
                    .padding(.top, 2)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity)
            }
            .frame(width: cardWidth, height: cardHeight)
            .clipShape(shape)
            .overlay {
                shape
                    .strokeBorder(EditorialPalette.innerStroke(for: glassTheme), lineWidth: 0.6)
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Top-Aligned 120Hz Cached Poster Image (Zero Head-Cropping)

private struct DiscoverTopAlignedPosterImage: View {
    let urlString: String
    let placeholderIcon: String
    var maxPixelSize: Int = 960

    #if canImport(UIKit)
    @State private var loadedImage: UIImage?
    #endif

    init(urlString: String, placeholderIcon: String = "film", maxPixelSize: Int = 960) {
        self.urlString = urlString
        self.placeholderIcon = placeholderIcon
        self.maxPixelSize = maxPixelSize
        #if canImport(UIKit)
        _loadedImage = State(initialValue: KinoImageCache.shared.memoryCachedImage(for: urlString, maxPixelSize: maxPixelSize))
        #endif
    }

    var body: some View {
        Color(hex: 0x161412)
            .overlay {
                #if canImport(UIKit)
                if let img = loadedImage {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else {
                    Image(systemName: placeholderIcon)
                        .font(.system(size: 24, weight: .ultraLight))
                        .foregroundStyle(Color.white.opacity(0.28))
                }
                #else
                Image(systemName: placeholderIcon)
                    .font(.system(size: 24, weight: .ultraLight))
                    .foregroundStyle(Color.white.opacity(0.28))
                #endif
            }
            .clipped()
            .task(id: urlString) {
                #if canImport(UIKit)
                guard !urlString.isEmpty else {
                    loadedImage = nil
                    return
                }
                if let mem = KinoImageCache.shared.memoryCachedImage(for: urlString, maxPixelSize: maxPixelSize) {
                    loadedImage = mem
                    return
                }
                if let fetched = await KinoImageCache.shared.loadImage(from: urlString, maxPixelSize: maxPixelSize) {
                    guard !Task.isCancelled else { return }
                    loadedImage = fetched
                }
                #endif
            }
    }
}

// MARK: - Equatable 120Hz Today's Anime Horizontal Timeline Card (Zero Truncation)

struct DiscoverAnimeTimelineCard: View, Equatable {
    let item: DiscoverItem
    let width: CGFloat
    let glassTheme: KinoGlassTheme

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.item == rhs.item
            && lhs.width == rhs.width
            && lhs.glassTheme == rhs.glassTheme
    }

    var body: some View {
        let primaryInk = EditorialPalette.primaryInk(for: glassTheme)
        let secondaryInk = EditorialPalette.secondaryInk(for: glassTheme)
        let accentColor = EditorialPalette.accent(for: glassTheme)
        let strokeColor = EditorialPalette.innerStroke(for: glassTheme)
        let frameHeight = (width * 9.0 / 16.0).rounded()
        let primaryRating = DiscoverRatingValue.compact(from: item.ratings).first
        let timeLabel: String = {
            if let air = item.airTimeLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !air.isEmpty {
                return air
            }
            return item.isAiringSoon ? "今日更新" : "放送中"
        }()

        VStack(alignment: .leading, spacing: 8) {
            // Broadcast timeline ruler marker (e.g. `● 22:30 ─────────`)
            HStack(spacing: 6) {
                Circle()
                    .fill(item.isAiringSoon ? accentColor : secondaryInk.opacity(0.55))
                    .frame(width: 5.5, height: 5.5)

                Text(timeLabel)
                    .font(EditorialTypography.monoMeta(size: 11, weight: .semibold))
                    .foregroundStyle(item.isAiringSoon ? accentColor : primaryInk)
                    .lineLimit(1)

                Rectangle()
                    .fill(EditorialPalette.hairline(for: glassTheme))
                    .frame(height: 0.75)
            }

            // Wide horizontal still/cover frame — zero heavy drop shadow, crisp 0.5pt border
            ZStack(alignment: .bottomTrailing) {
                let artURL = item.heroArtworkURL.trimmingCharacters(in: .whitespacesAndNewlines)
                if !artURL.isEmpty {
                    DiscoverTopAlignedPosterImage(
                        urlString: artURL,
                        placeholderIcon: "sparkles.tv",
                        maxPixelSize: 520
                    )
                    .frame(width: width, height: frameHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    EditorialGrainPlaceholder(
                        theme: glassTheme,
                        icon: "sparkles.tv",
                        cornerRadius: 14,
                        showBorder: false
                    )
                    .frame(width: width, height: frameHeight)
                }

                if item.isAiringSoon {
                    Text("即将播出")
                        .font(EditorialTypography.monoMeta(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color(hex: 0xFAF8F4))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color(hex: 0x1A1816, opacity: 0.76), in: Capsule(style: .continuous))
                        .padding(8)
                }
            }
            .frame(width: width, height: frameHeight)
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(strokeColor, lineWidth: 0.5)
                    .allowsHitTesting(false)
            }

            // Full 2-line anime title (NEVER truncates after 6 chars) + mono rating on right
            HStack(alignment: .top, spacing: 8) {
                Text(item.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(primaryInk)
                    .lineLimit(2)
                    .lineSpacing(1.5)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .topLeading)

                if let rating = primaryRating {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(rating.score)
                            .font(EditorialTypography.monoMeta(size: 12.5, weight: .bold))
                            .foregroundStyle(primaryInk)
                        Text(EditorialMonochromeRatingBadge.shortLabel(for: rating.site))
                            .font(EditorialTypography.monoMeta(size: 8.5, weight: .medium))
                            .foregroundStyle(secondaryInk)
                    }
                    .padding(.top, 1)
                }
            }
        }
        .frame(width: width, alignment: .leading)
    }
}

// MARK: - Equatable 120Hz Magazine Poster Card (Oversized Serif Rank 01/02/03 + 2-Line Title + 0.5pt Hairline)

struct DiscoverGalleryPosterCard: View, Equatable {
    let item: DiscoverItem
    let width: CGFloat
    let rank: Int?
    let glassTheme: KinoGlassTheme

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.item == rhs.item
            && lhs.width == rhs.width
            && lhs.rank == rhs.rank
            && lhs.glassTheme == rhs.glassTheme
    }

    var body: some View {
        let primaryInk = EditorialPalette.primaryInk(for: glassTheme)
        let secondaryInk = EditorialPalette.secondaryInk(for: glassTheme)
        let tertiaryInk = EditorialPalette.tertiaryInk(for: glassTheme)
        let strokeColor = EditorialPalette.innerStroke(for: glassTheme)
        let primaryRating = DiscoverRatingValue.compact(from: item.ratings).first
        let posterHeight = (width * 1.48).rounded()
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)

        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .bottomLeading) {
                if !item.posterURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    KinoPosterImage(
                        urlString: item.posterURL,
                        cornerRadius: 13,
                        placeholderIcon: item.mediaType == .anime ? "sparkles.tv" : "film",
                        maxPixelSize: 440,
                        showBorder: false
                    )
                    .frame(width: width, height: posterHeight)
                } else {
                    EditorialGrainPlaceholder(
                        theme: glassTheme,
                        icon: item.mediaType == .anime ? "sparkles.tv" : "film",
                        cornerRadius: 13,
                        showBorder: false
                    )
                    .frame(width: width, height: posterHeight)
                }

                // Magazine oversized translucent serif rank numerals `01 / 02 / 03` at bottom-left
                if let rank {
                    LinearGradient(
                        stops: [
                            .init(color: Color.clear, location: 0.45),
                            .init(color: Color.black.opacity(0.62), location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .clipShape(shape)
                    .allowsHitTesting(false)

                    Text(String(format: "%02d", rank))
                        .font(.system(size: 46, weight: .bold, design: .serif).monospacedDigit())
                        .foregroundStyle(Color(hex: 0xFAF8F4).opacity(0.84))
                        .shadow(color: Color.black.opacity(0.45), radius: 6, x: 0, y: 2)
                        .padding(.leading, 8)
                        .padding(.bottom, -6)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: width, height: posterHeight)
            .clipShape(shape)
            .overlay {
                shape
                    .strokeBorder(strokeColor, lineWidth: 0.5)
                    .allowsHitTesting(false)
            }

            Text(item.title)
                .font(.system(size: 13, weight: .medium))
                .tracking(-0.1)
                .foregroundStyle(primaryInk)
                .lineLimit(2)
                .lineSpacing(1.2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)

            HStack(spacing: 4.5) {
                let fact = item.airTimeLabel?.isEmpty == false
                    ? item.airTimeLabel!
                    : (item.year.map(String.init) ?? item.genres.first ?? "")
                if !fact.isEmpty {
                    Text(fact)
                        .font(EditorialTypography.monoMeta(size: 10.5, weight: .medium))
                        .foregroundStyle(secondaryInk)
                        .lineLimit(1)
                }
                if let rating = primaryRating {
                    if !fact.isEmpty {
                        Text("·")
                            .font(.system(size: 10.5))
                            .foregroundStyle(tertiaryInk)
                    }
                    Text("\(EditorialMonochromeRatingBadge.shortLabel(for: rating.site)) \(rating.score)")
                        .font(EditorialTypography.monoMeta(size: 10.5, weight: .semibold))
                        .foregroundStyle(primaryInk.opacity(0.78))
                        .lineLimit(1)
                }
            }
        }
        .frame(width: width, alignment: .leading)
    }
}

// MARK: - Equatable 120Hz Wide Backdrop Card (Zero Dynamic Drop Shadow)

struct DiscoverGalleryWideCard: View, Equatable {
    let item: DiscoverItem
    let width: CGFloat
    let glassTheme: KinoGlassTheme

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.item == rhs.item
            && lhs.width == rhs.width
            && lhs.glassTheme == rhs.glassTheme
    }

    var body: some View {
        let height = (width * 9.0 / 16.0).rounded()
        let primaryRating = DiscoverRatingValue.compact(from: item.ratings).first
        let strokeColor = EditorialPalette.innerStroke(for: glassTheme)
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        ZStack(alignment: .bottomLeading) {
            if !item.heroArtworkURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                DiscoverTopAlignedPosterImage(
                    urlString: item.heroArtworkURL,
                    placeholderIcon: "film",
                    maxPixelSize: 560
                )
                .frame(width: width, height: height)
            } else {
                EditorialGrainPlaceholder(
                    theme: glassTheme,
                    icon: "film",
                    cornerRadius: 14,
                    showBorder: false
                )
                .frame(width: width, height: height)
            }

            LinearGradient(
                stops: [
                    .init(color: Color.clear, location: 0.34),
                    .init(color: Color(hex: 0x0F0E0D, opacity: 0.84), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Color(hex: 0xFAF8F4))
                        .lineLimit(2)

                    let meta = item.compactFacts.joined(separator: " · ")
                    if !meta.isEmpty {
                        Text(meta)
                            .font(EditorialTypography.monoMeta(size: 10, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.76))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                if let rating = primaryRating {
                    EditorialMonochromeRatingBadge(
                        value: rating,
                        theme: glassTheme,
                        onPicture: true,
                        fontSize: 9.5
                    )
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
        .frame(width: width, height: height)
        .clipShape(shape)
        .overlay {
            shape
                .strokeBorder(strokeColor, lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }
}

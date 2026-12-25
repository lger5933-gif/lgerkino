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
    var profile: DiscoverLayoutProfile? = nil
    var isWatchlisted: ((DiscoverItem) -> Bool)? = nil
    var onToggleWatchlist: ((DiscoverItem) -> Void)? = nil
    let onSelect: (DiscoverItem) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.kinoIsTabActive) private var isTabActive
    @State private var livePageOffset: CGFloat = 0
    @State private var userInteractedAt: Date = .distantPast

    private var safeIndex: Int {
        guard !items.isEmpty else { return 0 }
        return min(max(0, selectedIndex), items.count - 1)
    }

    private var cardWidth: CGFloat {
        if let profile {
            if profile.tier == .tablet || profile.tier == .tabletWide {
                return min(720, max(440, profile.viewportWidth * 0.78))
            }
            if profile.tier == .phoneLandscape {
                return min(540, profile.viewportWidth * 0.72)
            }
            return max(260, profile.viewportWidth * 0.855)
        }
        if isRegularLayout {
            return min(680, max(440, viewportWidth * 0.78))
        }
        return max(260, viewportWidth * 0.855)
    }

    private var cardHeight: CGFloat {
        if let profile {
            return profile.heroHeight
        }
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
                    let relPosition = CGFloat(idx) - livePageOffset
                    let absDist = min(abs(relPosition), 1.25)
                    let scale = 1.0 - min(0.08, absDist * 0.08)
                    let opacity = 1.0 - min(0.24, absDist * 0.24)
                    let xOffset = relPosition * stepStride

                    DiscoverHeroPosterSlide(
                        item: item,
                        cardWidth: cardWidth,
                        cardHeight: cardHeight,
                        isRegularLayout: isRegularLayout,
                        glassTheme: glassTheme
                    )
                    .scaleEffect(scale)
                    .opacity(opacity)
                    .offset(x: xOffset)
                    .zIndex(absDist < 0.5 ? 2 : 1)
                }

                #if canImport(UIKit)
                DiscoverHeroPagingScrollBridge(
                    itemCount: items.count,
                    stepStride: stepStride,
                    cardWidth: cardWidth,
                    viewportWidth: viewportWidth,
                    selectedIndex: $selectedIndex,
                    livePageOffset: $livePageOffset,
                    onTapCenter: {
                        guard items.indices.contains(safeIndex) else { return }
                        KinoHaptics.shared.tap()
                        onSelect(items[safeIndex])
                    },
                    onStepIndex: { target in
                        guard items.indices.contains(target) else { return }
                        KinoHaptics.shared.selection()
                        selectedIndex = target
                    }
                )
                .frame(width: viewportWidth, height: cardHeight)
                #endif
            }
            .frame(width: viewportWidth, height: cardHeight)
            .clipped()

            if items.count > 1 {
                HStack(spacing: 5) {
                    ForEach(0..<min(items.count, 10), id: \.self) { idx in
                        let isCurrent = idx == safeIndex
                        Capsule(style: .continuous)
                            .fill(
                                isCurrent
                                    ? accentColor
                                    : EditorialPalette.tertiaryInk(for: glassTheme).opacity(0.45)
                            )
                            .frame(width: isCurrent ? 22 : 5, height: 4.5)
                            .contentShape(Rectangle().inset(by: -6))
                            .onTapGesture {
                                guard idx != safeIndex else { return }
                                userInteractedAt = Date()
                                KinoHaptics.shared.selection()
                                selectedIndex = idx
                            }
                            .animation(KinoMotion.resolve(KinoTheme.Motion.glide, reduceMotion: reduceMotion), value: safeIndex)
                    }
                }
            }

            // Dual quick-action strip for the focused Hero title (`立即观看` + `想看`)
            if items.indices.contains(safeIndex), let onToggleWatchlist {
                let focused = items[safeIndex]
                let saved = isWatchlisted?(focused) ?? false
                HStack(spacing: 10) {
                    Button {
                        userInteractedAt = Date()
                        KinoHaptics.shared.tap()
                        onSelect(focused)
                    } label: {
                        Label("立即观看", systemImage: "play.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color(hex: 0xFAF6EE))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 8.5)
                            .background(accentColor, in: Capsule(style: .continuous))
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))

                    Button {
                        userInteractedAt = Date()
                        KinoHaptics.shared.success()
                        onToggleWatchlist(focused)
                    } label: {
                        Label(saved ? "已在想看" : "想看", systemImage: saved ? "checkmark" : "plus")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(EditorialPalette.primaryInk(for: glassTheme))
                            .padding(.horizontal, 15)
                            .padding(.vertical, 8.5)
                            .background(EditorialPalette.cardSurface(for: glassTheme), in: Capsule(style: .continuous))
                            .overlay {
                                Capsule(style: .continuous)
                                    .strokeBorder(EditorialPalette.hairline(for: glassTheme), lineWidth: 0.6)
                            }
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                }
            }
        }
        .onAppear {
            livePageOffset = CGFloat(safeIndex)
            prefetchHeroNeighbors(around: safeIndex)
        }
        .onChange(of: safeIndex) { newIdx in
            prefetchHeroNeighbors(around: newIdx)
        }
        .task(id: "\(items.count)-\(isTabActive)-\(reduceMotion)") {
            guard items.count > 1, isTabActive, !reduceMotion else { return }
            let count = min(items.count, 10)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                guard !Task.isCancelled else { break }
                if Date().timeIntervalSince(userInteractedAt) < 10 { continue }
                await MainActor.run {
                    withAnimation(KinoTheme.Motion.hero) {
                        selectedIndex = (safeIndex + 1) % count
                    }
                }
            }
        }
        .onChange(of: items.count) { _ in
            let clamped = safeIndex
            if selectedIndex != clamped {
                selectedIndex = clamped
            }
            livePageOffset = CGFloat(clamped)
        }
    }

    private var visibleWindowIndices: [Int] {
        guard !items.isEmpty else { return [] }
        let center = Int(livePageOffset.rounded())
        let lo = max(0, center - 1)
        let hi = min(items.count - 1, center + 1)
        guard lo <= hi else { return [safeIndex] }
        return Array(lo...hi)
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

#if canImport(UIKit)
/// Native UIKit horizontal UIScrollView paging overlay so poster swiping has zero conflict with the
/// enclosing vertical ScrollView, locks horizontally on the slightest flick, and snaps smoothly card-by-card.
private struct DiscoverHeroPagingScrollBridge: UIViewRepresentable {
    let itemCount: Int
    let stepStride: CGFloat
    let cardWidth: CGFloat
    let viewportWidth: CGFloat
    @Binding var selectedIndex: Int
    @Binding var livePageOffset: CGFloat
    let onTapCenter: () -> Void
    let onStepIndex: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.backgroundColor = .clear
        scroll.isOpaque = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.alwaysBounceHorizontal = itemCount > 1
        scroll.alwaysBounceVertical = false
        scroll.bounces = true
        scroll.isDirectionalLockEnabled = true
        scroll.decelerationRate = .fast
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.delaysContentTouches = false
        scroll.canCancelContentTouches = true
        scroll.delegate = context.coordinator

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        scroll.addGestureRecognizer(tap)

        context.coordinator.scrollView = scroll
        context.coordinator.syncLayout(in: scroll, animated: false)
        return scroll
    }

    func updateUIView(_ uiView: UIScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.syncLayout(in: uiView, animated: !context.coordinator.isUserInteracting)
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var parent: DiscoverHeroPagingScrollBridge
        weak var scrollView: UIScrollView?
        var isUserInteracting: Bool = false
        private var dragStartIndex: Int = 0
        private var lastSyncedCount: Int = -1
        private var lastSyncedStride: CGFloat = 0
        private var lastSyncedViewport: CGFloat = 0
        private var lastProgrammaticIndex: Int = -1
        private var isApplyingProgrammaticOffset: Bool = false

        init(parent: DiscoverHeroPagingScrollBridge) {
            self.parent = parent
        }

        func syncLayout(in scroll: UIScrollView, animated: Bool) {
            let count = max(1, parent.itemCount)
            let stride = max(1, parent.stepStride)
            let vp = max(1, parent.viewportWidth)
            let clampedIdx = min(max(0, parent.selectedIndex), count - 1)
            let targetX = CGFloat(clampedIdx) * stride
            let expectedContentWidth = vp + CGFloat(count - 1) * stride

            scroll.alwaysBounceHorizontal = count > 1

            let geometryChanged = lastSyncedCount != count
                || abs(lastSyncedStride - stride) > 0.5
                || abs(lastSyncedViewport - vp) > 0.5

            if geometryChanged {
                lastSyncedCount = count
                lastSyncedStride = stride
                lastSyncedViewport = vp
                scroll.contentSize = CGSize(width: expectedContentWidth, height: 1)
                isApplyingProgrammaticOffset = true
                scroll.setContentOffset(CGPoint(x: targetX, y: 0), animated: false)
                isApplyingProgrammaticOffset = false
                lastProgrammaticIndex = clampedIdx
                if abs(parent.livePageOffset - CGFloat(clampedIdx)) > 0.001 {
                    DispatchQueue.main.async {
                        self.parent.livePageOffset = CGFloat(clampedIdx)
                    }
                }
                return
            }

            if !isUserInteracting && lastProgrammaticIndex != clampedIdx {
                lastProgrammaticIndex = clampedIdx
                if abs(scroll.contentOffset.x - targetX) > 1.0 {
                    scroll.setContentOffset(CGPoint(x: targetX, y: 0), animated: animated)
                }
            }
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            isUserInteracting = true
            let stride = max(1, parent.stepStride)
            dragStartIndex = min(max(0, Int((scrollView.contentOffset.x / stride).rounded())), max(0, parent.itemCount - 1))
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard !isApplyingProgrammaticOffset else { return }
            let stride = max(1, parent.stepStride)
            let page = scrollView.contentOffset.x / stride
            if abs(parent.livePageOffset - page) > 0.001 {
                parent.livePageOffset = page
            }
        }

        func scrollViewWillEndDragging(
            _ scrollView: UIScrollView,
            withVelocity velocity: CGPoint,
            targetContentOffset: UnsafeMutablePointer<CGPoint>
        ) {
            let count = max(1, parent.itemCount)
            let stride = max(1, parent.stepStride)
            let deltaX = scrollView.contentOffset.x - CGFloat(dragStartIndex) * stride

            var target = dragStartIndex
            if (velocity.x > 0.14 || deltaX > stride * 0.14) && dragStartIndex + 1 < count {
                target = dragStartIndex + 1
            } else if (velocity.x < -0.14 || deltaX < -stride * 0.14) && dragStartIndex - 1 >= 0 {
                target = dragStartIndex - 1
            }

            targetContentOffset.pointee.x = CGFloat(target) * stride
            lastProgrammaticIndex = target

            if target != parent.selectedIndex {
                KinoHaptics.shared.selection()
                DispatchQueue.main.async {
                    self.parent.selectedIndex = target
                }
            }
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate {
                finishInteraction(scrollView)
            }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            finishInteraction(scrollView)
        }

        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
            let stride = max(1, parent.stepStride)
            let page = scrollView.contentOffset.x / stride
            parent.livePageOffset = page
        }

        private func finishInteraction(_ scrollView: UIScrollView) {
            isUserInteracting = false
            let count = max(1, parent.itemCount)
            let stride = max(1, parent.stepStride)
            let settled = min(max(0, Int((scrollView.contentOffset.x / stride).rounded())), count - 1)
            let snapX = CGFloat(settled) * stride
            if abs(scrollView.contentOffset.x - snapX) > 0.5 {
                scrollView.setContentOffset(CGPoint(x: snapX, y: 0), animated: true)
            }
            lastProgrammaticIndex = settled
            if parent.selectedIndex != settled {
                parent.selectedIndex = settled
            }
            parent.livePageOffset = CGFloat(settled)
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView, !scrollView.isDragging, !scrollView.isDecelerating else { return }
            let locInViewportX = gesture.location(in: scrollView).x - scrollView.contentOffset.x
            let centerMin = (parent.viewportWidth - parent.cardWidth) * 0.5
            let centerMax = centerMin + parent.cardWidth
            let current = min(max(0, parent.selectedIndex), max(0, parent.itemCount - 1))

            if locInViewportX < centerMin && current > 0 {
                let target = current - 1
                lastProgrammaticIndex = target
                scrollView.setContentOffset(CGPoint(x: CGFloat(target) * parent.stepStride, y: 0), animated: true)
                parent.onStepIndex(target)
            } else if locInViewportX > centerMax && current + 1 < parent.itemCount {
                let target = current + 1
                lastProgrammaticIndex = target
                scrollView.setContentOffset(CGPoint(x: CGFloat(target) * parent.stepStride, y: 0), animated: true)
                parent.onStepIndex(target)
            } else {
                parent.onTapCenter()
            }
        }
    }
}
#endif

private struct DiscoverHeroPosterSlide: View {
    let item: DiscoverItem
    let cardWidth: CGFloat
    let cardHeight: CGFloat
    let isRegularLayout: Bool
    let glassTheme: KinoGlassTheme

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
        .allowsHitTesting(false)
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

// MARK: - Equatable 120Hz Today's Anime Uncropped 2:3 Two-Column Magazine Card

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
        let tertiaryInk = EditorialPalette.tertiaryInk(for: glassTheme)
        let accentColor = EditorialPalette.accent(for: glassTheme)
        let cardSurface = EditorialPalette.cardSurface(for: glassTheme)
        let hairline = EditorialPalette.hairline(for: glassTheme)
        let posterW = min(98, max(78, (width * 0.34).rounded()))
        let posterH = (posterW * 1.46).rounded()
        let primaryRating = DiscoverRatingValue.compact(from: item.ratings).first
        let timeLabel: String = {
            if let air = item.airTimeLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !air.isEmpty {
                return air
            }
            return "今日放送"
        }()

        HStack(alignment: .top, spacing: 12) {
            // Left: uncropped 2:3 vertical Bangumi cover art
            if !item.posterURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                KinoPosterImage(
                    urlString: item.posterURL,
                    cornerRadius: 10,
                    placeholderIcon: "sparkles.tv",
                    maxPixelSize: 360,
                    showBorder: false,
                    fallbackTitle: item.title
                )
                .frame(width: posterW, height: posterH)
            } else {
                EditorialGrainPlaceholder(
                    theme: glassTheme,
                    icon: "sparkles.tv",
                    cornerRadius: 10,
                    showBorder: false
                )
                .frame(width: posterW, height: posterH)
            }

            // Right: clean magazine typography info card
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 5, height: 5)
                    Text(timeLabel)
                        .font(EditorialTypography.monoMeta(size: 10.5, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let rating = primaryRating {
                        HStack(spacing: 2) {
                            Text(rating.score)
                                .font(EditorialTypography.monoMeta(size: 12, weight: .bold))
                                .foregroundStyle(primaryInk)
                            Text("BGM")
                                .font(EditorialTypography.monoMeta(size: 8.5, weight: .medium))
                                .foregroundStyle(tertiaryInk)
                        }
                    }
                }

                Text(item.title)
                    .font(EditorialTypography.serifTitle(size: 15, weight: .bold))
                    .foregroundStyle(primaryInk)
                    .lineLimit(2)
                    .lineSpacing(1.5)
                    .multilineTextAlignment(.leading)

                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(secondaryInk)
                        .lineLimit(2)
                } else if !item.overview.isEmpty {
                    Text(item.overview)
                        .font(.system(size: 11.5))
                        .foregroundStyle(secondaryInk)
                        .lineLimit(2)
                }

                Spacer(minLength: 0)

                if !item.genres.isEmpty {
                    HStack(spacing: 5) {
                        ForEach(item.genres.prefix(2), id: \.self) { g in
                            Text(g)
                                .font(EditorialTypography.monoMeta(size: 9.5, weight: .medium))
                                .foregroundStyle(secondaryInk)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2.5)
                                .background(EditorialPalette.canvas(for: glassTheme), in: Capsule())
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: posterH, maxHeight: posterH, alignment: .topLeading)
        }
        .padding(10)
        .frame(width: width, alignment: .leading)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(hairline, lineWidth: 0.6)
        }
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

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

enum DiscoverHeroPresentation {
    static func nextIndices(after index: Int, count: Int) -> [Int] {
        guard count > 1 else { return [] }
        let start = min(max(index, 0), count - 1)
        return (1...min(3, count - 1)).map { (start + $0) % count }
    }

    static func artwork(_ item: DiscoverItem, wide: Bool) -> String {
        let backdrop = item.backdropURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let poster = KinoHeroArtwork.highResPoster(item.posterURL)
        if wide && !backdrop.isEmpty { return backdrop }
        return poster.isEmpty ? backdrop : poster
    }
}

// MARK: - Cinema poster carousel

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
    @Environment(\.kinoArtworkMotion) private var motionAllowed
    @State private var dragging = false
    @State private var paused = false
    private var canAdvance: Bool {
        cappedCount > 1 && motionAllowed && !dragging && !paused
    }

    @State private var livePageOffset: CGFloat = 0
    @State private var interaction = 0
    @State private var progress: CGFloat = 0
    private var wideArtwork: Bool { cardWidth > cardHeight }

    private var cappedCount: Int {
        min(items.count, 10)
    }

    private var safeIndex: Int {
        guard cappedCount > 0 else { return 0 }
        return min(max(0, selectedIndex), cappedCount - 1)
    }

    private var stageWidth: CGFloat {
        if let profile {
            return min(profile.viewportWidth, profile.maxContentWidth)
        }
        return viewportWidth
    }

    private var horizontalPadding: CGFloat {
        profile?.horizontalPadding ?? (isRegularLayout ? 24 : 16)
    }

    private var cardWidth: CGFloat {
        let usable = max(260, stageWidth - horizontalPadding * 2)
        if let profile {
            if profile.tier == .tablet || profile.tier == .tabletWide {
                return min(760, usable)
            }
            if profile.tier == .phoneLandscape {
                return min(580, usable)
            }
            return usable
        }
        if isRegularLayout {
            return min(720, usable)
        }
        return usable
    }

    private var cardHeight: CGFloat {
        if let profile {
            return profile.heroHeight
        }
        if isRegularLayout {
            return min(440, cardWidth * 0.58)
        }
        return min(468, max(360, cardWidth * 1.16))
    }

    private let interCardSpacing: CGFloat = 16
    private var stepStride: CGFloat { cardWidth + interCardSpacing }

    var body: some View {
        let totalCount = cappedCount

        VStack(spacing: 2) {
            ZStack(alignment: .bottom) {
                ForEach(visibleWindowIndices, id: \.self) { idx in
                    let item = items[idx]
                    let relPosition = CGFloat(idx) - livePageOffset
                    let absDist = min(abs(relPosition), 1.25)
                    let scale = reduceMotion ? 1.0 : 1.0 - min(0.05, absDist * 0.05)
                    let opacity = 1.0 - min(0.32, absDist * 0.32)
                    let xOffset = relPosition * stepStride

                    DiscoverHeroPosterSlide(
                        item: item,
                        slideNumber: idx + 1,
                        totalSlides: totalCount,
                        cardWidth: cardWidth,
                        cardHeight: cardHeight,
                        isRegularLayout: isRegularLayout,
                        glassTheme: glassTheme,
                        animateArtwork: idx == safeIndex && !dragging && !paused
                    )
                    .accessibilityHidden(idx != safeIndex)
                    .scaleEffect(scale)
                    .opacity(opacity)
                    .offset(x: xOffset)
                    .zIndex(absDist < 0.5 ? 2 : 1)
                }

                #if canImport(UIKit)
                DiscoverHeroPagingScrollBridge(
                    itemCount: totalCount,
                    stepStride: stepStride,
                    cardWidth: cardWidth,
                    viewportWidth: stageWidth,
                    selectedIndex: $selectedIndex,
                    livePageOffset: $livePageOffset,
                    reduceMotion: reduceMotion,
                    onDrag: { active in
                        dragging = active
                        interaction &+= 1
                    },
                    onTapCenter: {
                        guard items.indices.contains(safeIndex) else { return }
                        KinoHaptics.shared.tap()
                        onSelect(items[safeIndex])
                    },
                    onStepIndex: { target in
                        interaction &+= 1
                        guard items.indices.contains(target) else { return }
                        KinoHaptics.shared.selection()
                        selectedIndex = target
                    }
                )
                .frame(width: stageWidth, height: cardHeight)
                #endif

                // Reserve a stable, single-line action row even when the saved label grows.
                if items.indices.contains(safeIndex) {
                    let focused = items[safeIndex]
                    let saved = isWatchlisted?(focused) ?? false
                    HStack(spacing: 10) {
                        Button {
                            interaction &+= 1
                            KinoHaptics.shared.tap()
                            onSelect(focused)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "info.circle.fill")
                                    .font(.system(size: 11, weight: .bold))
                                Text("查看详情")
                                    .font(.system(size: 13.5, weight: .semibold))
                            }
                            .foregroundStyle(Color(hex: 0x1A1816))
                            .lineLimit(1)
                            .minimumScaleFactor(0.90)
                            .frame(width: cardWidth < 320 ? 116 : 128, height: 44)
                            .background(Color(hex: 0xFBF9F4), in: Capsule(style: .continuous))
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))

                        if let onToggleWatchlist {
                            Button {
                                interaction &+= 1
                                KinoHaptics.shared.success()
                                onToggleWatchlist(focused)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: saved ? "checkmark" : "plus")
                                        .font(.system(size: 11.5, weight: .semibold))
                                    Text(saved ? "已在想看" : "想看")
                                        .font(.system(size: 13, weight: .medium))
                                }
                                .foregroundStyle(Color(hex: 0xFAF8F4))
                                .lineLimit(1)
                                .minimumScaleFactor(0.90)
                                .frame(width: cardWidth < 320 ? 108 : 116, height: 44)
                                .background(
                                    (saved ? Color.black.opacity(0.52) : Color.white.opacity(0.16)),
                                    in: Capsule(style: .continuous)
                                )
                                .overlay {
                                    Capsule(style: .continuous)
                                        .strokeBorder(saved ? accentColor : Color.white.opacity(0.32), lineWidth: saved ? 1.4 : 0.6)
                                }
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                        }
                    }
                    .padding(.bottom, cardHeight < 300 ? 10 : 16)
                    .disabled(dragging || abs(livePageOffset - CGFloat(safeIndex)) > 0.12)
                    .zIndex(3)
                }
            }
            .frame(width: stageWidth, height: cardHeight)
            .clipped()

            if totalCount > 1 {
                HStack(spacing: 2) {
                    ForEach(0..<totalCount, id: \.self) { idx in
                        let current = idx == safeIndex
                        Button {
                            guard !current else { return }
                            interaction &+= 1
                            KinoHaptics.shared.selection()
                            selectedIndex = idx
                        } label: {
                            Capsule()
                                .fill(EditorialPalette.tertiaryInk(for: glassTheme).opacity(current ? 0.28 : 0.46))
                                .frame(width: current ? 28 : 5, height: 5)
                                .overlay(alignment: .leading) {
                                    if current {
                                        Capsule().fill(accentColor)
                                            .frame(width: canAdvance ? 5 + progress * 23 : 28)
                                    }
                                }
                                .frame(width: current ? 32 : 21, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("第 \(idx + 1) 张，\(items[idx].title)")
                        .accessibilityAddTraits(current ? .isSelected : [])
                    }
                    if motionAllowed {
                        Button {
                            paused.toggle()
                            interaction &+= 1
                        } label: {
                            Image(systemName: paused ? "play.fill" : "pause.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(EditorialPalette.secondaryInk(for: glassTheme))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(KinoPressButtonStyle())
                        .accessibilityLabel(paused ? "继续轮播" : "暂停轮播")
                    }
                }
                .animation(reduceMotion ? nil : KinoTheme.Motion.glide, value: safeIndex)
            }
        }
        .onAppear {
            if selectedIndex != safeIndex { selectedIndex = safeIndex }
            livePageOffset = CGFloat(safeIndex)
            prefetchHeroNeighbors(around: safeIndex)
        }
        .onChange(of: safeIndex) { newIdx in
            prefetchHeroNeighbors(around: newIdx)
        }
        .onDisappear { dragging = false }
        .task(id: "\(cappedCount)-\(safeIndex)-\(canAdvance)-\(interaction)-\(items.first?.id ?? "")") {
            progress = 0
            guard canAdvance else { return }
            let start = safeIndex
            let count = cappedCount
            do {
                try await Task.sleep(nanoseconds: 100_000_000)
                withAnimation(.linear(duration: 7.9)) { progress = 1 }
                try await Task.sleep(nanoseconds: 7_900_000_000)
            } catch { return }
            guard !Task.isCancelled, selectedIndex == start else { return }
            selectedIndex = (start + 1) % count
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
        guard cappedCount > 0 else { return [] }
        let center = Int(livePageOffset.rounded())
        let lo = max(0, center - 1)
        let hi = min(cappedCount - 1, center + 1)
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
            let art = DiscoverHeroPresentation.artwork(item, wide: wideArtwork)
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
    let reduceMotion: Bool
    let onDrag: (Bool) -> Void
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
                    let glide = animated && !parent.reduceMotion && abs(scroll.contentOffset.x - targetX) <= stride * 1.1
                    isApplyingProgrammaticOffset = !glide
                    scroll.setContentOffset(CGPoint(x: targetX, y: 0), animated: glide)
                    isApplyingProgrammaticOffset = false
                    if !glide {
                        DispatchQueue.main.async {
                            guard self.parent.selectedIndex == clampedIdx, !self.isUserInteracting else { return }
                            self.parent.livePageOffset = CGFloat(clampedIdx)
                        }
                    }
                }
            }
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            isUserInteracting = true
            parent.onDrag(true)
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
            parent.onDrag(false)
            let count = max(1, parent.itemCount)
            let stride = max(1, parent.stepStride)
            let settled = min(max(0, Int((scrollView.contentOffset.x / stride).rounded())), count - 1)
            let snapX = CGFloat(settled) * stride
            if abs(scrollView.contentOffset.x - snapX) > 0.5 {
                scrollView.setContentOffset(CGPoint(x: snapX, y: 0), animated: !parent.reduceMotion)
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
                scrollView.setContentOffset(CGPoint(x: CGFloat(target) * parent.stepStride, y: 0), animated: !parent.reduceMotion)
                parent.onStepIndex(target)
            } else if locInViewportX > centerMax && current + 1 < parent.itemCount {
                let target = current + 1
                lastProgrammaticIndex = target
                scrollView.setContentOffset(CGPoint(x: CGFloat(target) * parent.stepStride, y: 0), animated: !parent.reduceMotion)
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
    let slideNumber: Int
    let totalSlides: Int
    let cardWidth: CGFloat
    let cardHeight: CGFloat
    let isRegularLayout: Bool
    let glassTheme: KinoGlassTheme

    let animateArtwork: Bool
    private var short: Bool { cardHeight < 300 }
    private var cornerRadius: CGFloat { short ? 18 : 24 }

    private var artworkURL: String {
        DiscoverHeroPresentation.artwork(item, wide: cardWidth > cardHeight)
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
                maxPixelSize: 960,
                animateArtwork: animateArtwork
            )
            .id(artworkURL)
            .frame(width: cardWidth, height: cardHeight)

            // Subtle upper legibility scrim for corner editorial tags
            LinearGradient(
                stops: [
                    .init(color: Color(hex: 0x0C0B0A, opacity: 0.36), location: 0.0),
                    .init(color: Color.clear, location: 0.22)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            // Deep lower cinema legibility veil — middle/upper artwork remains clean & untouched
            LinearGradient(
                stops: [
                    .init(color: Color.clear, location: 0.0),
                    .init(color: Color.clear, location: short ? 0.20 : 0.34),
                    .init(color: Color(hex: 0x0C0B0A, opacity: 0.60), location: short ? 0.48 : 0.62),
                    .init(color: Color(hex: 0x0C0B0A, opacity: 0.86), location: 0.85),
                    .init(color: Color(hex: 0x0C0B0A, opacity: 0.95), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            // Top symmetrical editorial corner badges (media badge left + film index right)
            VStack {
                HStack {
                    Text(item.mediaType.displayName)
                        .font(EditorialTypography.monoMeta(size: 10, weight: .semibold))
                        .tracking(0.5)
                        .foregroundStyle(Color(hex: 0xFAF8F4).opacity(0.92))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(Color.black.opacity(0.38), in: Capsule(style: .continuous))
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
                        }

                    Spacer()

                    if totalSlides > 1 {
                        Text(String(format: "%02d / %02d", slideNumber, totalSlides))
                            .font(EditorialTypography.monoMeta(size: 10, weight: .semibold))
                            .foregroundStyle(Color(hex: 0xFAF8F4).opacity(0.86))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4.5)
                            .background(Color.black.opacity(0.38), in: Capsule(style: .continuous))
                            .overlay {
                                Capsule(style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
                            }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                Spacer()
            }
            .allowsHitTesting(false)

            VStack(spacing: short ? 5 : 9) {
                if let logoURL = item.logoURL, !logoURL.isEmpty {
                    KinoClearLogo(
                        urlString: logoURL,
                        fallbackTitle: item.title,
                        maxWidth: min(cardWidth - 48, isRegularLayout ? 340 : 252),
                        maxHeight: short ? 44 : (isRegularLayout ? 76 : 64),
                        fallbackSize: short ? 21 : (isRegularLayout ? 30 : 25),
                        ink: Color(hex: 0xFAF8F4)
                    )
                } else {
                    Text(item.title)
                        .font(EditorialTypography.serifTitle(size: short ? 22 : (isRegularLayout ? 32 : 26), weight: .bold))
                        .foregroundStyle(Color(hex: 0xFAF8F4))
                        .multilineTextAlignment(.center)
                        .lineLimit(short ? 1 : 2)
                        .minimumScaleFactor(0.78)
                        .shadow(color: Color.black.opacity(0.45), radius: 8, x: 0, y: 2)
                        .padding(.horizontal, 4)
                }

                Text(metadataLine)
                    .font(.system(size: short ? 12 : 13, weight: .medium).monospacedDigit())
                    .tracking(0.35)
                    .foregroundStyle(Color(hex: 0xEAE4D7).opacity(0.90))
                    .lineLimit(1)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, short ? 62 : 74)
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
    var animateArtwork = false

    #if canImport(UIKit)
    @State private var loadedImage: UIImage?
    #endif

    init(urlString: String, placeholderIcon: String = "film", maxPixelSize: Int = 960, animateArtwork: Bool = false) {
        self.urlString = urlString
        self.placeholderIcon = placeholderIcon
        self.maxPixelSize = maxPixelSize
        self.animateArtwork = animateArtwork
        #if canImport(UIKit)
        _loadedImage = State(initialValue: KinoImageCache.shared.memoryCachedImage(for: urlString, maxPixelSize: maxPixelSize))
        #endif
    }

    var body: some View {
        Color(hex: 0x161412)
            .overlay(alignment: .top) {
                #if canImport(UIKit)
                if let img = loadedImage {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .modifier(KinoPosterDrift(active: animateArtwork))
                        .transition(.opacity)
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
                loadedImage = nil
                if let fetched = await KinoImageCache.shared.loadImage(from: urlString, maxPixelSize: maxPixelSize) {
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeOut(duration: 0.24)) { loadedImage = fetched }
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

// MARK: - Symmetrical Editorial Poster Card (Flexible Grid Width or Fixed Width)

struct DiscoverGalleryPosterCard: View, Equatable {
    let item: DiscoverItem
    let width: CGFloat?
    let rank: Int?
    let glassTheme: KinoGlassTheme

    init(item: DiscoverItem, width: CGFloat? = nil, rank: Int? = nil, glassTheme: KinoGlassTheme) {
        self.item = item
        self.width = width
        self.rank = rank
        self.glassTheme = glassTheme
    }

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
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)

        VStack(alignment: .leading, spacing: 6.5) {
            ZStack(alignment: .bottomLeading) {
                if !item.posterURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    KinoPosterImage(
                        urlString: item.posterURL,
                        cornerRadius: 13,
                        placeholderIcon: item.mediaType == .anime ? "sparkles.tv" : "film",
                        maxPixelSize: 440,
                        showBorder: false,
                        fallbackTitle: item.title
                    )
                    .aspectRatio(2 / 3, contentMode: .fit)
                } else {
                    EditorialGrainPlaceholder(
                        theme: glassTheme,
                        icon: item.mediaType == .anime ? "sparkles.tv" : "film",
                        cornerRadius: 13,
                        showBorder: false
                    )
                    .aspectRatio(2 / 3, contentMode: .fit)
                }

                // Magazine oversized translucent serif rank numerals `01 / 02 / 03` at bottom-left
                if let rank {
                    LinearGradient(
                        stops: [
                            .init(color: Color.clear, location: 0.45),
                            .init(color: Color.black.opacity(0.64), location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .clipShape(shape)
                    .allowsHitTesting(false)

                    Text(String(format: "%02d", rank))
                        .font(.system(size: 38, weight: .bold, design: .serif).monospacedDigit())
                        .foregroundStyle(Color(hex: 0xFAF8F4).opacity(0.88))
                        .shadow(color: Color.black.opacity(0.45), radius: 6, x: 0, y: 2)
                        .padding(.leading, 7)
                        .padding(.bottom, -5)
                        .allowsHitTesting(false)
                }
            }
            .aspectRatio(2 / 3, contentMode: .fit)
            .clipShape(shape)
            .overlay {
                shape
                    .strokeBorder(strokeColor, lineWidth: 0.5)
                    .allowsHitTesting(false)
            }

            KinoPosterTitle(title: item.title, ink: primaryInk)

            HStack(spacing: 4) {
                let fact = [item.airTimeLabel, item.year.map(String.init), item.genres.first]
                    .compactMap { $0 }.first { !$0.isEmpty } ?? item.mediaType.displayName
                if !fact.isEmpty {
                    Text(fact)
                        .font(EditorialTypography.monoMeta(size: 11, weight: .medium))
                        .foregroundStyle(secondaryInk)
                        .lineLimit(1)
                }
                if let rating = primaryRating {
                    if !fact.isEmpty {
                        Text("·")
                            .font(.system(size: 10))
                            .foregroundStyle(tertiaryInk)
                    }
                    Text("\(EditorialMonochromeRatingBadge.shortLabel(for: rating.site)) \(rating.score)")
                        .font(EditorialTypography.monoMeta(size: 11, weight: .semibold))
                        .foregroundStyle(primaryInk.opacity(0.80))
                        .lineLimit(1)
                }
            }
        }
        .frame(width: width, alignment: .leading)
        .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }
}

// MARK: - Symmetrical Wide Backdrop Card (Flexible Grid Width or Fixed Width)

struct DiscoverGalleryWideCard: View, Equatable {
    let item: DiscoverItem
    let width: CGFloat?
    let glassTheme: KinoGlassTheme

    init(item: DiscoverItem, width: CGFloat? = nil, glassTheme: KinoGlassTheme) {
        self.item = item
        self.width = width
        self.glassTheme = glassTheme
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.item == rhs.item
            && lhs.width == rhs.width
            && lhs.glassTheme == rhs.glassTheme
    }

    var body: some View {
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
                .id(item.heroArtworkURL)
            } else {
                EditorialGrainPlaceholder(
                    theme: glassTheme,
                    icon: "film",
                    cornerRadius: 14,
                    showBorder: false
                )
            }

            LinearGradient(
                stops: [
                    .init(color: Color.clear, location: 0.24),
                    .init(color: Color(hex: 0x0F0E0D, opacity: 0.92), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            HStack(alignment: .bottom, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color(hex: 0xFAF8F4))
                        .lineLimit(1)

                    let meta = item.compactFacts.joined(separator: " · ")
                    if !meta.isEmpty {
                        Text(meta)
                            .font(EditorialTypography.monoMeta(size: 11, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.88))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                if let rating = primaryRating {
                    EditorialMonochromeRatingBadge(
                        value: rating,
                        theme: glassTheme,
                        onPicture: true,
                        fontSize: 11
                    )
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 9)
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .frame(width: width)
        .frame(maxWidth: width == nil ? .infinity : nil)
        .clipShape(shape)
        .overlay {
            shape
                .strokeBorder(strokeColor, lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Symmetrical Editorial Broadcast Board (Today's Anime — Grouped Architectural Card)

struct DiscoverAnimeBroadcastBoard: View {
    let items: [DiscoverItem]
    let profile: DiscoverLayoutProfile
    let glassTheme: KinoGlassTheme
    let accentColor: Color
    let onSelect: (DiscoverItem) -> Void
    let onOpenCalendar: () -> Void

    private var isMultiColumn: Bool {
        profile.tier == .tablet || profile.tier == .tabletWide || profile.tier == .phoneLandscape
    }

    private var displayLimit: Int {
        isMultiColumn ? 6 : 4
    }

    var body: some View {
        let primaryInk = EditorialPalette.primaryInk(for: glassTheme)
        let secondaryInk = EditorialPalette.secondaryInk(for: glassTheme)
        let tertiaryInk = EditorialPalette.tertiaryInk(for: glassTheme)
        let cardSurface = EditorialPalette.cardSurface(for: glassTheme)
        let hairline = EditorialPalette.hairline(for: glassTheme)
        let displayed = Array(items.prefix(displayLimit))

        VStack(alignment: .leading, spacing: KinoTheme.Spacing.shelfHeaderToContent) {
            Button(action: onOpenCalendar) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("今日番剧")
                        .font(EditorialTypography.serifTitle(size: profile.shelfTitleSize, weight: .bold))
                        .foregroundStyle(primaryInk)
                    Text("\(items.count)")
                        .font(EditorialTypography.monoMeta(size: 10.5, weight: .medium))
                        .foregroundStyle(tertiaryInk)
                    Spacer()
                    HStack(spacing: 3) {
                        Text("放送表")
                            .font(.system(size: 12, weight: .medium))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(secondaryInk)
                }
                .padding(.horizontal, profile.horizontalPadding)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isMultiColumn {
                LazyVGrid(
                    columns: KinoLayoutMetrics.gridColumns(count: 2, spacing: 12),
                    spacing: 10
                ) {
                    ForEach(Array(displayed.enumerated()), id: \.element.id) { idx, item in
                        Button {
                            KinoHaptics.shared.tap()
                            onSelect(item)
                        } label: {
                            broadcastRowContent(
                                item: item,
                                primaryInk: primaryInk,
                                secondaryInk: secondaryInk,
                                tertiaryInk: tertiaryInk
                            )
                            .padding(10)
                            .background(cardSurface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                    .strokeBorder(hairline, lineWidth: 0.6)
                            }
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.98, triggerHaptic: false))
                        .kinoStaggeredReveal(index: idx)
                    }
                }
                .padding(.horizontal, profile.horizontalPadding)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(displayed.enumerated()), id: \.element.id) { idx, item in
                        Button {
                            KinoHaptics.shared.tap()
                            onSelect(item)
                        } label: {
                            broadcastRowContent(
                                item: item,
                                primaryInk: primaryInk,
                                secondaryInk: secondaryInk,
                                tertiaryInk: tertiaryInk
                            )
                            .padding(.horizontal, 12)
                            .padding(.vertical, 11)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))

                        if idx < displayed.count - 1 {
                            Rectangle()
                                .fill(hairline)
                                .frame(height: 0.5)
                                .padding(.leading, 76)
                                .padding(.trailing, 12)
                        }
                    }

                    if items.count > displayed.count {
                        Rectangle()
                            .fill(hairline)
                            .frame(height: 0.5)

                        Button(action: onOpenCalendar) {
                            HStack(spacing: 5) {
                                Text("查看全部 \(items.count) 部今日放送")
                                    .font(.system(size: 12.5, weight: .medium))
                                Image(systemName: "arrow.right")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .foregroundStyle(accentColor)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .background(cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(hairline, lineWidth: 0.6)
                }
                .padding(.horizontal, profile.horizontalPadding)
            }
        }
    }

    private func broadcastRowContent(
        item: DiscoverItem,
        primaryInk: Color,
        secondaryInk: Color,
        tertiaryInk: Color
    ) -> some View {
        let primaryRating = DiscoverRatingValue.compact(from: item.ratings).first
        let timeLabel: String = {
            if let air = item.airTimeLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !air.isEmpty {
                return air
            }
            return "今日放送"
        }()

        return HStack(spacing: 12) {
            if !item.posterURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                KinoPosterImage(
                    urlString: item.posterURL,
                    cornerRadius: 9,
                    placeholderIcon: "sparkles.tv",
                    maxPixelSize: 280,
                    showBorder: false,
                    fallbackTitle: item.title
                )
                .frame(width: 52, height: 74)
            } else {
                EditorialGrainPlaceholder(
                    theme: glassTheme,
                    icon: "sparkles.tv",
                    cornerRadius: 9,
                    showBorder: false
                )
                .frame(width: 52, height: 74)
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 5, height: 5)
                    Text(timeLabel)
                        .font(EditorialTypography.monoMeta(size: 10, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .lineLimit(1)
                    if let firstGenre = item.genres.first, !firstGenre.isEmpty {
                        Text("·")
                            .font(.system(size: 10))
                            .foregroundStyle(tertiaryInk)
                        Text(firstGenre)
                            .font(EditorialTypography.monoMeta(size: 10, weight: .medium))
                            .foregroundStyle(secondaryInk)
                            .lineLimit(1)
                    }
                }

                Text(item.title)
                    .font(EditorialTypography.serifTitle(size: 15, weight: .bold))
                    .foregroundStyle(primaryInk)
                    .lineLimit(1)

                let sub = !item.subtitle.isEmpty ? item.subtitle : item.overview
                if !sub.isEmpty {
                    Text(sub)
                        .font(.system(size: 11.5))
                        .foregroundStyle(secondaryInk)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 2) {
                if let rating = primaryRating {
                    Text(rating.score)
                        .font(EditorialTypography.monoMeta(size: 15, weight: .bold))
                        .foregroundStyle(primaryInk)
                    Text(EditorialMonochromeRatingBadge.shortLabel(for: rating.site))
                        .font(EditorialTypography.monoMeta(size: 8.5, weight: .medium))
                        .foregroundStyle(tertiaryInk)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(tertiaryInk)
                }
            }
            .frame(minWidth: 38, alignment: .trailing)
        }
    }
}

// MARK: - Symmetrical Editorial Ranked Spotlight Shelf (#01 Feature Card + 3-Col #02-#04 Row)

struct DiscoverRankedSpotlightShelf: View {
    let shelf: DiscoverShelfKind
    let items: [DiscoverItem]
    let profile: DiscoverLayoutProfile
    let glassTheme: KinoGlassTheme
    let accentColor: Color
    let onSelect: (DiscoverItem) -> Void
    let onSeeAll: () -> Void

    var body: some View {
        let primaryInk = EditorialPalette.primaryInk(for: glassTheme)
        let secondaryInk = EditorialPalette.secondaryInk(for: glassTheme)
        let tertiaryInk = EditorialPalette.tertiaryInk(for: glassTheme)
        let cardSurface = EditorialPalette.cardSurface(for: glassTheme)
        let hairline = EditorialPalette.hairline(for: glassTheme)
        let hPad = profile.horizontalPadding

        VStack(alignment: .leading, spacing: KinoTheme.Spacing.shelfHeaderToContent) {
            Button(action: onSeeAll) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(shelf.title)
                        .font(EditorialTypography.serifTitle(size: profile.shelfTitleSize, weight: .bold))
                        .foregroundStyle(primaryInk)
                    Text("\(items.count)")
                        .font(EditorialTypography.monoMeta(size: 10.5, weight: .medium))
                        .foregroundStyle(tertiaryInk)
                    Spacer()
                    HStack(spacing: 3) {
                        Text("全部")
                            .font(.system(size: 12, weight: .medium))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(secondaryInk)
                }
                .padding(.horizontal, hPad)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            VStack(spacing: 12) {
                // #01 Editorial Spotlight Feature Card
                if let lead = items.first {
                    let leadRating = DiscoverRatingValue.compact(from: lead.ratings).first
                    Button {
                        KinoHaptics.shared.tap()
                        onSelect(lead)
                    } label: {
                        HStack(spacing: 14) {
                            ZStack(alignment: .bottomLeading) {
                                KinoPosterImage(
                                    urlString: lead.posterURL,
                                    cornerRadius: 12,
                                    placeholderIcon: lead.mediaType == .anime ? "sparkles.tv" : "film",
                                    maxPixelSize: 380,
                                    showBorder: false,
                                    fallbackTitle: lead.title
                                )
                                .frame(width: 86, height: 126)

                                LinearGradient(
                                    colors: [Color.clear, Color.black.opacity(0.65)],
                                    startPoint: .center,
                                    endPoint: .bottom
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                                Text("01")
                                    .font(.system(size: 32, weight: .bold, design: .serif).monospacedDigit())
                                    .foregroundStyle(Color(hex: 0xFAF8F4).opacity(0.92))
                                    .padding(.leading, 7)
                                    .padding(.bottom, -3)
                            }
                            .frame(width: 86, height: 126)

                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Text("NO.01 · 榜首精选")
                                        .font(EditorialTypography.monoMeta(size: 10, weight: .semibold))
                                        .tracking(0.4)
                                        .foregroundStyle(accentColor)
                                    Spacer(minLength: 4)
                                    if let rating = leadRating {
                                        Text("\(EditorialMonochromeRatingBadge.shortLabel(for: rating.site)) \(rating.score)")
                                            .font(EditorialTypography.monoMeta(size: 11, weight: .bold))
                                            .foregroundStyle(primaryInk)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(EditorialPalette.canvas(for: glassTheme), in: Capsule(style: .continuous))
                                    }
                                }

                                Text(lead.title)
                                    .font(EditorialTypography.serifTitle(size: 18, weight: .bold))
                                    .foregroundStyle(primaryInk)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)

                                let desc = !lead.overview.isEmpty ? lead.overview : lead.subtitle
                                if !desc.isEmpty {
                                    Text(desc)
                                        .font(.system(size: 12))
                                        .foregroundStyle(secondaryInk)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }

                                Spacer(minLength: 0)

                                HStack(spacing: 6) {
                                    if let yr = lead.year {
                                        Text(String(yr))
                                            .font(EditorialTypography.monoMeta(size: 10.5, weight: .medium))
                                            .foregroundStyle(secondaryInk)
                                    }
                                    ForEach(lead.genres.prefix(2), id: \.self) { genre in
                                        Text(genre)
                                            .font(EditorialTypography.monoMeta(size: 9.5, weight: .medium))
                                            .foregroundStyle(secondaryInk)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2.5)
                                            .background(EditorialPalette.canvas(for: glassTheme), in: Capsule(style: .continuous))
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 126, maxHeight: 126, alignment: .topLeading)
                        }
                        .padding(12)
                        .background(cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(hairline, lineWidth: 0.6)
                        }
                    }
                    .buttonStyle(KinoPressButtonStyle(scale: 0.98, triggerHaptic: false))
                }

                // Symmetrical 3-Column Row for #02, #03, #04
                let runnersUp = Array(items.dropFirst().prefix(3))
                if !runnersUp.isEmpty {
                    LazyVGrid(
                        columns: KinoLayoutMetrics.gridColumns(count: 3, spacing: 11),
                        spacing: 12
                    ) {
                        ForEach(Array(runnersUp.enumerated()), id: \.element.id) { idx, item in
                            Button {
                                KinoHaptics.shared.tap()
                                onSelect(item)
                            } label: {
                                DiscoverGalleryPosterCard(
                                    item: item,
                                    width: nil,
                                    rank: idx + 2,
                                    glassTheme: glassTheme
                                )
                                .equatable()
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
                        }
                    }
                }
            }
            .padding(.horizontal, hPad)
        }
    }
}

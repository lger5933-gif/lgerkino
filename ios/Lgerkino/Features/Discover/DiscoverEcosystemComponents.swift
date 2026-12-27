import SwiftUI

// MARK: - 9 Streaming Brand Hubs (Symmetrical 3x3 Architectural Studio Plaque Grid)

struct DiscoverStreamingHubStrip: View {
    let profile: DiscoverLayoutProfile
    let glassTheme: KinoGlassTheme
    let accentColor: Color
    let onSelectHub: (StreamingBrandHub) -> Void

    var body: some View {
        let primaryInk = EditorialPalette.primaryInk(for: glassTheme)
        let secondaryInk = EditorialPalette.secondaryInk(for: glassTheme)
        let hubs = StreamingBrandHub.allHubs

        VStack(alignment: .leading, spacing: KinoTheme.Spacing.shelfHeaderToContent) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("流媒体片场")
                    .font(EditorialTypography.serifTitle(size: profile.shelfTitleSize, weight: .bold))
                    .foregroundStyle(primaryInk)
                Text("9 大厂牌")
                    .font(EditorialTypography.monoMeta(size: 10.5, weight: .medium))
                    .foregroundStyle(secondaryInk)
                Spacer()
            }
            .padding(.horizontal, profile.horizontalPadding)

            if profile.tier == .tabletWide {
                // Wide iPad: crisp 9-column symmetrical studio emblem strip
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: hubs.count),
                    spacing: 10
                ) {
                    ForEach(Array(hubs.enumerated()), id: \.element.id) { idx, hub in
                        compactVerticalTile(hub: hub)
                            .kinoStaggeredReveal(index: idx)
                    }
                }
                .padding(.horizontal, profile.horizontalPadding)
            } else {
                // Phone & Tablet Portrait: 100% symmetrical 3x3 architectural studio plaque matrix (zero right-edge cutoff)
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 9), count: 3),
                    spacing: 9
                ) {
                    ForEach(Array(hubs.enumerated()), id: \.element.id) { idx, hub in
                        studioPlaqueTile(hub: hub)
                            .kinoStaggeredReveal(index: idx)
                    }
                }
                .padding(.horizontal, profile.horizontalPadding)
            }
        }
    }

    private func studioPlaqueTile(hub: StreamingBrandHub) -> some View {
        let brandColor = Color(hex: hub.accentHex)
        let deepBg = Color(hex: hub.secondaryHex)
        let primaryInk = EditorialPalette.primaryInk(for: glassTheme)
        let secondaryInk = EditorialPalette.secondaryInk(for: glassTheme)
        let cardSurface = EditorialPalette.cardSurface(for: glassTheme)
        let hairline = EditorialPalette.hairline(for: glassTheme)

        return Button {
            KinoHaptics.shared.tap()
            onSelectHub(hub)
        } label: {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [deepBg, brandColor.opacity(glassTheme == .daylight ? 0.90 : 0.72)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Text(hub.shortLabel)
                        .font(.system(size: hub.shortLabel.count <= 2 ? 12.5 : 9.5, weight: .black, design: .rounded))
                        .foregroundStyle(Color(hex: 0xFAF8F4))
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                        .padding(.horizontal, 2)
                }
                .frame(width: 32, height: 32)
                .overlay {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(brandColor.opacity(0.35), lineWidth: 0.5)
                }

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(hub.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(primaryInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                    Text(hub.subtitle)
                        .font(.system(size: 9.5, weight: .regular))
                        .foregroundStyle(secondaryInk)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(cardSurface)
                    LinearGradient(
                        colors: [
                            brandColor.opacity(glassTheme == .daylight ? 0.08 : 0.14),
                            Color.clear
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(hairline, lineWidth: 0.6)
            }
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
    }

    private func compactVerticalTile(hub: StreamingBrandHub) -> some View {
        let brandColor = Color(hex: hub.accentHex)
        let deepBg = Color(hex: hub.secondaryHex)
        let primaryInk = EditorialPalette.primaryInk(for: glassTheme)
        let cardSurface = EditorialPalette.cardSurface(for: glassTheme)
        let hairline = EditorialPalette.hairline(for: glassTheme)

        return Button {
            KinoHaptics.shared.tap()
            onSelectHub(hub)
        } label: {
            VStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [deepBg, brandColor.opacity(glassTheme == .daylight ? 0.88 : 0.68)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Text(hub.shortLabel)
                        .font(.system(size: hub.shortLabel.count <= 2 ? 17 : 13, weight: .black, design: .rounded))
                        .foregroundStyle(Color(hex: 0xFAF8F4))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 4)
                }
                .frame(height: 52)
                .frame(maxWidth: .infinity)

                Text(hub.name)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(primaryInk)
                    .lineLimit(1)
            }
            .padding(8)
            .background(cardSurface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(hairline, lineWidth: 0.6)
            }
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
    }
}

// MARK: - Editorial Curated Theme Collections (Symmetrical 2x3 / 3x2 Graphic Folio Grid)

struct DiscoverCuratedCollectionsSection: View {
    let profile: DiscoverLayoutProfile
    let glassTheme: KinoGlassTheme
    let onSelectCollection: (EditorialCuratedCollection) -> Void

    var body: some View {
        let primaryInk = EditorialPalette.primaryInk(for: glassTheme)
        let secondaryInk = EditorialPalette.secondaryInk(for: glassTheme)
        let collections = EditorialCuratedCollection.allCollections
        let cols = (profile.tier == .tablet || profile.tier == .tabletWide || profile.tier == .phoneLandscape) ? 3 : 2

        VStack(alignment: .leading, spacing: KinoTheme.Spacing.shelfHeaderToContent) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("策展主题影单")
                    .font(EditorialTypography.serifTitle(size: profile.shelfTitleSize, weight: .bold))
                    .foregroundStyle(primaryInk)
                Text("CURATED")
                    .font(EditorialTypography.monoMeta(size: 10, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(secondaryInk)
                Spacer()
            }
            .padding(.horizontal, profile.horizontalPadding)

            LazyVGrid(
                columns: KinoLayoutMetrics.gridColumns(count: cols, spacing: 10),
                spacing: 10
            ) {
                ForEach(Array(collections.enumerated()), id: \.element.id) { idx, col in
                    collectionFolioCard(col, index: idx + 1)
                        .kinoStaggeredReveal(index: idx)
                }
            }
            .padding(.horizontal, profile.horizontalPadding)
        }
    }

    private func collectionFolioCard(_ col: EditorialCuratedCollection, index: Int) -> some View {
        let tone = Color(hex: col.accentHex)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

        return Button {
            KinoHaptics.shared.tap()
            onSelectCollection(col)
        } label: {
            ZStack(alignment: .topTrailing) {
                // Architectural dark editorial backdrop tinted by collection palette
                LinearGradient(
                    colors: [
                        tone.opacity(0.92),
                        tone.opacity(0.52),
                        Color(hex: 0x161412)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Subtle oversized serif folio index watermark (`01`..`06`)
                Text(String(format: "%02d", index))
                    .font(.system(size: 46, weight: .bold, design: .serif).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.11))
                    .padding(.top, 2)
                    .padding(.trailing, 10)
                    .allowsHitTesting(false)

                VStack(alignment: .leading, spacing: 5) {
                    Text(col.subtitle)
                        .font(EditorialTypography.monoMeta(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color(hex: 0xFAF6EE).opacity(0.78))
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Text(col.title)
                        .font(EditorialTypography.serifTitle(size: 16.5, weight: .bold))
                        .foregroundStyle(Color(hex: 0xFAF6EE))
                        .lineLimit(1)
                        .minimumScaleFactor(0.84)

                    Text(col.tagline)
                        .font(.system(size: 11))
                        .foregroundStyle(Color(hex: 0xFAF6EE).opacity(0.76))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(13)
            }
            .frame(height: 116)
            .clipShape(shape)
            .overlay {
                shape
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6)
            }
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
    }
}

// MARK: - Tablet 3x3 Paginated Ranked Matrix Shelf

struct DiscoverRankedMatrixShelf: View {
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
        let cardSurface = EditorialPalette.cardSurface(for: glassTheme)
        let hairline = EditorialPalette.hairline(for: glassTheme)
        let topItems = Array(items.prefix(18))
        let pageSize = 9
        let pageCount = max(1, Int(ceil(Double(topItems.count) / Double(pageSize))))

        VStack(alignment: .leading, spacing: KinoTheme.Spacing.shelfHeaderToContent) {
            Button(action: onSeeAll) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(shelf.title)
                        .font(EditorialTypography.serifTitle(size: profile.shelfTitleSize, weight: .bold))
                        .foregroundStyle(primaryInk)
                    Text("TOP \(topItems.count)")
                        .font(EditorialTypography.monoMeta(size: 10.5, weight: .semibold))
                        .foregroundStyle(secondaryInk)
                    Spacer()
                    HStack(spacing: 3) {
                        Text("全部")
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

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 18) {
                    ForEach(0..<pageCount, id: \.self) { pageIdx in
                        let start = pageIdx * pageSize
                        let end = min(topItems.count, start + pageSize)
                        let slice = Array(topItems[start..<end])
                        let matrixWidth = max(560, min(profile.maxContentWidth - profile.horizontalPadding * 2, profile.viewportWidth - profile.horizontalPadding * 2))

                        LazyVGrid(
                            columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3),
                            spacing: 10
                        ) {
                            ForEach(Array(slice.enumerated()), id: \.element.id) { localIdx, item in
                                let rank = start + localIdx + 1
                                Button {
                                    KinoHaptics.shared.tap()
                                    onSelect(item)
                                } label: {
                                    HStack(spacing: 10) {
                                        Text(String(format: "%02d", rank))
                                            .font(EditorialTypography.serifTitle(size: 20, weight: .bold))
                                            .foregroundStyle(rank <= 3 ? accentColor : secondaryInk.opacity(0.75))
                                            .frame(width: 28, alignment: .leading)

                                        KinoPosterImage(
                                            urlString: item.posterURL,
                                            cornerRadius: 8,
                                            placeholderIcon: "film",
                                            maxPixelSize: 220,
                                            fallbackTitle: item.title
                                        )
                                        .frame(width: 44, height: 64)

                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(item.title)
                                                .font(.system(size: 13.5, weight: .semibold))
                                                .foregroundStyle(primaryInk)
                                                .lineLimit(2)
                                            HStack(spacing: 6) {
                                                if let rating = DiscoverRatingValue.compact(from: item.ratings).first {
                                                    Text(rating.score)
                                                        .font(EditorialTypography.monoMeta(size: 11.5, weight: .bold))
                                                        .foregroundStyle(accentColor)
                                                }
                                                if let yr = item.year {
                                                    Text(String(yr))
                                                        .font(EditorialTypography.monoMeta(size: 10.5))
                                                        .foregroundStyle(secondaryInk)
                                                }
                                            }
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(8)
                                    .background(cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(hairline, lineWidth: 0.6)
                                    }
                                }
                                .buttonStyle(KinoPressButtonStyle(scale: 0.98, triggerHaptic: false))
                            }
                        }
                        .frame(width: matrixWidth)
                    }
                }
                .padding(.horizontal, profile.horizontalPadding)
            }
        }
    }
}

// MARK: - TabletWide Cinematic 21:9 Hero Banner + Vertical Up-Next Rail

struct DiscoverTabletHeroBannerStage: View {
    let items: [DiscoverItem]
    @Binding var selectedIndex: Int
    let profile: DiscoverLayoutProfile
    let glassTheme: KinoGlassTheme
    let accentColor: Color
    let isWatchlisted: (DiscoverItem) -> Bool
    let onSelect: (DiscoverItem) -> Void
    let onToggleWatchlist: (DiscoverItem) -> Void

    private var safeIndex: Int {
        guard !items.isEmpty else { return 0 }
        return min(max(0, selectedIndex), items.count - 1)
    }

    var body: some View {
        if items.indices.contains(safeIndex) {
            let current = items[safeIndex]
            let upNextIndices = DiscoverHeroPresentation.nextIndices(after: safeIndex, count: items.count)
            let totalH = max(340, profile.heroHeight)
            let watched = isWatchlisted(current)

            HStack(spacing: 14) {
                // Main 21:9 cinematic stage
                ZStack(alignment: .bottomLeading) {
                    KinoPosterImage(
                        urlString: DiscoverHeroPresentation.artwork(current, wide: true),
                        cornerRadius: 0,
                        placeholderIcon: "film",
                        maxPixelSize: 1024,
                        showBorder: false,
                        fallbackTitle: current.title
                    )
                    .modifier(KinoPosterDrift(active: true))
                    .id(current.id)
                    .transition(.opacity)
                    .frame(maxWidth: .infinity, minHeight: totalH, maxHeight: totalH)
                    .clipped()

                    LinearGradient(
                        stops: [
                            .init(color: Color.black.opacity(0.78), location: 0.0),
                            .init(color: Color.black.opacity(0.42), location: 0.45),
                            .init(color: Color.black.opacity(0.08), location: 1.0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

                    VStack(alignment: .leading, spacing: 10) {
                        KinoClearLogo(
                            urlString: current.logoURL,
                            fallbackTitle: current.title,
                            maxWidth: 320,
                            maxHeight: 74,
                            fallbackSize: 32,
                            ink: KinoTheme.Palette.onMediaPrimary
                        )

                        if !current.overview.isEmpty {
                            Text(current.overview)
                                .font(.system(size: 13.5))
                                .foregroundStyle(KinoTheme.Palette.onMediaSecondary)
                                .lineLimit(2)
                                .frame(maxWidth: 440, alignment: .leading)
                        }

                        HStack(spacing: 8) {
                            ForEach(DiscoverRatingValue.compact(from: current.ratings).prefix(3)) { rv in
                                Text("\(EditorialMonochromeRatingBadge.shortLabel(for: rv.site)) \(rv.score)")
                                    .font(EditorialTypography.monoMeta(size: 11, weight: .semibold))
                                    .foregroundStyle(KinoTheme.Palette.onMediaPrimary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Color.black.opacity(0.45), in: Capsule())
                            }
                            if let yr = current.year {
                                Text(String(yr))
                                    .font(EditorialTypography.monoMeta(size: 11))
                                    .foregroundStyle(KinoTheme.Palette.onMediaSecondary)
                            }
                        }

                        HStack(spacing: 10) {
                            Button {
                                KinoHaptics.shared.tap()
                                onSelect(current)
                            } label: {
                                Label("查看详情", systemImage: "info.circle.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Color(hex: 0xFAF8F4))
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 10)
                                    .background(accentColor, in: Capsule())
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))

                            Button {
                                KinoHaptics.shared.success()
                                onToggleWatchlist(current)
                            } label: {
                                Label(watched ? "已在想看" : "想看", systemImage: watched ? "checkmark" : "plus")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(KinoTheme.Palette.onMediaPrimary)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                    .background(Color.white.opacity(0.18), in: Capsule())
                                    .overlay {
                                        Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.6)
                                    }
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                        }
                        .padding(.top, 4)
                    }
                    .padding(26)
                    .id(current.id)
                    .transition(.opacity)
                }
                .frame(height: totalH)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(EditorialPalette.innerStroke(for: glassTheme), lineWidth: 0.6)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    KinoHaptics.shared.tap()
                    onSelect(current)
                }

                // Keep short queues top-aligned with the same row height as a full rail.
                if !upNextIndices.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("接下来")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(EditorialPalette.secondaryInk(for: glassTheme))
                            .padding(.leading, 4)

                        ForEach(upNextIndices, id: \.self) { idx in
                            let nextItem = items[idx]
                            Button {
                                KinoHaptics.shared.selection()
                                withAnimation(.easeInOut(duration: 0.32)) {
                                    selectedIndex = idx
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    KinoPosterImage(
                                        urlString: nextItem.heroArtworkURL,
                                        cornerRadius: 10,
                                        placeholderIcon: "film",
                                        maxPixelSize: 240,
                                        fallbackTitle: nextItem.title
                                    )
                                    .frame(width: 78, height: 52)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(nextItem.title)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(EditorialPalette.primaryInk(for: glassTheme))
                                            .lineLimit(2)
                                        if let yr = nextItem.year {
                                            Text(String(yr))
                                                .font(EditorialTypography.monoMeta(size: 10))
                                                .foregroundStyle(EditorialPalette.secondaryInk(for: glassTheme))
                                        }
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(8)
                                .frame(height: (totalH - 40) / 3)
                                .background(EditorialPalette.cardSurface(for: glassTheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(EditorialPalette.hairline(for: glassTheme), lineWidth: 0.6)
                                }
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
                        }
                    }
                    .frame(width: 230, height: totalH, alignment: .top)
                }
            }
            .padding(.horizontal, profile.horizontalPadding)
        }
    }
}

// MARK: - Multi-Dimensional Live Catalog Filter Matrix (Genre × Region × Year × Sort)

struct DiscoverCatalogFilterMatrix: View {
    let mediaType: DiscoverMediaType
    @Binding var filter: DiscoverCatalogFilter
    let glassTheme: KinoGlassTheme
    let accentColor: Color
    let horizontalPadding: CGFloat

    var body: some View {
        let primaryInk = EditorialPalette.primaryInk(for: glassTheme)
        let secondaryInk = EditorialPalette.secondaryInk(for: glassTheme)
        let cardSurface = EditorialPalette.cardSurface(for: glassTheme)
        let hairline = EditorialPalette.hairline(for: glassTheme)

        VStack(alignment: .leading, spacing: 10) {
            filterRow(label: "类型", options: DiscoverCatalogFilter.availableGenres.map(\.title), selected: filter.genre) { picked in
                filter.genre = (filter.genre == picked) ? nil : picked
            }
            filterRow(label: "地区", options: DiscoverCatalogFilter.availableRegions.map(\.title), selected: filter.region) { picked in
                filter.region = (filter.region == picked) ? nil : picked
            }
            filterRow(label: "年代", options: DiscoverCatalogFilter.availableYears, selected: filter.yearRange) { picked in
                filter.yearRange = (filter.yearRange == picked) ? nil : picked
            }
            HStack(spacing: 8) {
                Text("排序")
                    .font(EditorialTypography.monoMeta(size: 11, weight: .semibold))
                    .foregroundStyle(secondaryInk)
                    .frame(width: 34, alignment: .leading)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(DiscoverCatalogFilter.SortOrder.allCases) { sortOpt in
                            let active = filter.sort == sortOpt
                            Button {
                                KinoHaptics.shared.selection()
                                withAnimation(KinoTheme.Motion.control) {
                                    filter.sort = sortOpt
                                }
                            } label: {
                                Text(sortOpt.title)
                                    .font(.system(size: 12, weight: active ? .semibold : .medium))
                                    .foregroundStyle(active ? Color(hex: 0xFAF6EE) : primaryInk)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 5.5)
                                    .background(active ? accentColor : cardSurface, in: Capsule())
                                    .overlay {
                                        Capsule().strokeBorder(active ? Color.clear : hairline, lineWidth: 0.6)
                                    }
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
                        }

                        if !filter.isDefault {
                            Button {
                                KinoHaptics.shared.selection()
                                withAnimation(KinoTheme.Motion.control) {
                                    filter = DiscoverCatalogFilter()
                                }
                            } label: {
                                Label("重置", systemImage: "xmark.circle.fill")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(accentColor)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5.5)
                                    .background(accentColor.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(hairline, lineWidth: 0.6)
        }
        .padding(.horizontal, horizontalPadding)
    }

    private func filterRow(
        label: String,
        options: [String],
        selected: String?,
        onToggle: @escaping (String) -> Void
    ) -> some View {
        let primaryInk = EditorialPalette.primaryInk(for: glassTheme)
        let secondaryInk = EditorialPalette.secondaryInk(for: glassTheme)
        let hairline = EditorialPalette.hairline(for: glassTheme)

        return HStack(spacing: 8) {
            Text(label)
                .font(EditorialTypography.monoMeta(size: 11, weight: .semibold))
                .foregroundStyle(secondaryInk)
                .frame(width: 34, alignment: .leading)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(options, id: \.self) { opt in
                        let active = selected == opt
                        Button {
                            KinoHaptics.shared.selection()
                            withAnimation(KinoTheme.Motion.control) {
                                onToggle(opt)
                            }
                        } label: {
                            Text(opt)
                                .font(.system(size: 12, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? Color(hex: 0xFAF6EE) : primaryInk)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5.5)
                                .background(active ? accentColor : EditorialPalette.canvas(for: glassTheme), in: Capsule())
                                .overlay {
                                    Capsule().strokeBorder(active ? Color.clear : hairline, lineWidth: 0.6)
                                }
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
                    }
                }
            }
        }
    }
}

// MARK: - Streaming Hub / Curated Collection Infinite-Scroll Destination Page

struct DiscoverHubOrCollectionView: View {
    enum Mode: Hashable {
        case hub(StreamingBrandHub)
        case collection(EditorialCuratedCollection)
    }

    let mode: Mode
    let onSelect: (DiscoverItem) -> Void

    @Environment(\.kinoGlassTheme) private var rawGlassTheme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.kinoAccentPalette) private var accentPalette
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var discover: DiscoverCatalogService

    @State private var viewportSize: CGSize = CGSize(width: 393, height: 852)
    @State private var items: [DiscoverItem] = []
    @State private var currentPage: Int = 1
    @State private var isLoadingPage: Bool = false
    @State private var hasMorePages: Bool = true

    private var glassTheme: KinoGlassTheme { rawGlassTheme.resolved(for: colorScheme) }
    private var profile: DiscoverLayoutProfile {
        DiscoverLayoutProfile.resolve(width: viewportSize.width, height: viewportSize.height, isRegular: horizontalSizeClass == .regular)
    }

    private var pageTitle: String {
        switch mode {
        case .hub(let h): return h.name
        case .collection(let c): return c.title
        }
    }

    private var pageSubtitle: String {
        switch mode {
        case .hub(let h): return h.subtitle
        case .collection(let c): return c.tagline
        }
    }

    var body: some View {
        let primaryInk = EditorialPalette.primaryInk(for: glassTheme)
        let secondaryInk = EditorialPalette.secondaryInk(for: glassTheme)

        ZStack {
            EditorialPalette.canvas(for: glassTheme).ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 18) {
                    Text(pageSubtitle)
                        .font(.system(size: 13.5))
                        .foregroundStyle(secondaryInk)
                        .padding(.horizontal, profile.horizontalPadding)

                    if items.isEmpty && isLoadingPage {
                        LazyVGrid(columns: KinoLayoutMetrics.gridColumns(count: profile.seeAllGridColumns, spacing: 12), spacing: 16) {
                            ForEach(0..<12, id: \.self) { _ in
                                KinoPosterSkeletonCard(width: profile.posterCardWidth)
                            }
                        }
                        .padding(.horizontal, profile.horizontalPadding)
                    } else if items.isEmpty {
                        KinoEmptyState(
                            systemImage: "film.stack",
                            title: "暂无片单数据",
                            subtitle: "请稍后重试或在设置中配置 TMDB Token 解锁完整全球片库",
                            actionTitle: "重新加载"
                        ) {
                            Task { await loadNextPage(reset: true) }
                        }
                    } else {
                        LazyVGrid(columns: KinoLayoutMetrics.gridColumns(count: profile.seeAllGridColumns, spacing: 12), spacing: 16) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                                Button {
                                    KinoHaptics.shared.tap()
                                    onSelect(item)
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        KinoPosterImage(
                                            urlString: item.posterURL,
                                            cornerRadius: 12,
                                            placeholderIcon: "film",
                                            maxPixelSize: 400,
                                            fallbackTitle: item.title
                                        )
                                        .aspectRatio(2 / 3, contentMode: .fit)

                                        Text(item.title)
                                            .font(.system(size: profile.posterTitleSize, weight: .medium))
                                            .foregroundStyle(primaryInk)
                                            .lineLimit(2)
                                            .frame(minHeight: 34, alignment: .topLeading)

                                        KinoCardFactsLine(
                                            facts: item.compactFacts,
                                            values: DiscoverRatingValue.compact(from: item.ratings),
                                            size: 10.5,
                                            factsColor: secondaryInk,
                                            badgeColor: accentPalette.primary
                                        )
                                    }
                                }
                                .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
                                .onAppear {
                                    if idx >= items.count - 4 && hasMorePages && !isLoadingPage {
                                        Task { await loadNextPage(reset: false) }
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: profile.maxContentWidth)
                        .padding(.horizontal, profile.horizontalPadding)
                        .frame(maxWidth: .infinity)

                        if isLoadingPage {
                            HStack {
                                Spacer()
                                KinoIrisLoader(size: 20)
                                Spacer()
                            }
                            .padding(.vertical, 16)
                        }
                    }
                    if hasMorePages && !isLoadingPage {
                        Button("继续查找") { Task { await loadNextPage(reset: false) } }
                    }
                }
                .padding(.top, 10)
                .padding(.bottom, 52)
            }
            .readViewportSize($viewportSize)
        }
        .navigationTitle(pageTitle)
        .navigationBarTitleDisplayMode(.inline)
        .kinoRestoreNavigationPop()
        .task {
            if items.isEmpty {
                await loadNextPage(reset: true)
            }
        }
    }

    private func loadNextPage(reset: Bool) async {
        guard !isLoadingPage else { return }
        isLoadingPage = true
        defer { isLoadingPage = false }
        let targetPage = reset ? 1 : currentPage
        let fetched: [DiscoverItem]
        var nextPage: Int?
        switch mode {
        case .hub(let hub):
            fetched = await discover.fetchHubPage(
                hub: hub,
                page: targetPage,
                tmdbToken: container.tmdbToken,
                baseURL: container.tmdbCustomBaseURL,
                imageBaseURL: container.tmdbCustomImageBaseURL
            )
            nextPage = fetched.isEmpty ? nil : targetPage + 1
        case .collection(let col):
            (fetched, nextPage) = await discover.exploreCatalog(
                mediaType: col.mediaType,
                filter: col.filter,
                page: targetPage,
                tmdbToken: container.tmdbToken,
                baseURL: container.tmdbCustomBaseURL,
                imageBaseURL: container.tmdbCustomImageBaseURL
            )
        }
        guard !Task.isCancelled else { return }
        if reset { items = [] }
        var seen = Set(items.map(\.id))
        let fresh = fetched.filter { seen.insert($0.id).inserted }
        items.append(contentsOf: fresh)
        hasMorePages = nextPage != nil
        currentPage = nextPage ?? targetPage
    }
}

// MARK: - Actor / Director Filmography Drill-Down Sheet

struct PersonFilmographySheet: View {
    let person: DiscoverPerson
    let onSelectWork: (DiscoverItem) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.kinoGlassTheme) private var rawGlassTheme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.kinoAccentPalette) private var accentPalette
    @EnvironmentObject private var container: AppContainer

    @State private var works: [DiscoverItem] = []
    @State private var isLoading: Bool = true

    private var glassTheme: KinoGlassTheme { rawGlassTheme.resolved(for: colorScheme) }

    private var parsedPersonId: Int? {
        let digits = person.id.replacingOccurrences(of: "tmdb-p-", with: "")
        return Int(digits)
    }

    var body: some View {
        let primaryInk = EditorialPalette.primaryInk(for: glassTheme)
        let secondaryInk = EditorialPalette.secondaryInk(for: glassTheme)

        NavigationStack {
            ZStack {
                EditorialPalette.canvas(for: glassTheme).ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(spacing: 14) {
                            KinoCircularAvatarView(urlString: person.avatarURL, name: person.name, size: 68)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(person.name)
                                    .font(EditorialTypography.serifTitle(size: 22, weight: .bold))
                                    .foregroundStyle(primaryInk)
                                if let role = person.role, !role.isEmpty {
                                    Text("饰演 \(role)")
                                        .font(.system(size: 13))
                                        .foregroundStyle(secondaryInk)
                                }
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 18)

                        if isLoading {
                            LazyVGrid(columns: KinoLayoutMetrics.gridColumns(count: 3, spacing: 12), spacing: 14) {
                                ForEach(0..<6, id: \.self) { _ in
                                    KinoPosterSkeletonCard(width: 108)
                                }
                            }
                            .padding(.horizontal, 18)
                        } else if works.isEmpty {
                            KinoEmptyState(
                                systemImage: "person.text.rectangle",
                                title: "暂未找到相关作品",
                                subtitle: "配置 TMDB Token 后可查看完整演职员作品年表"
                            )
                        } else {
                            LazyVGrid(columns: KinoLayoutMetrics.gridColumns(count: 3, spacing: 12), spacing: 16) {
                                ForEach(works) { work in
                                    Button {
                                        KinoHaptics.shared.tap()
                                        dismiss()
                                        onSelectWork(work)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 6) {
                                            KinoPosterImage(
                                                urlString: work.posterURL,
                                                cornerRadius: 10,
                                                placeholderIcon: "film",
                                                maxPixelSize: 360,
                                                fallbackTitle: work.title
                                            )
                                            .aspectRatio(2 / 3, contentMode: .fit)
                                            Text(work.title)
                                                .font(.system(size: 12.5, weight: .medium))
                                                .foregroundStyle(primaryInk)
                                                .lineLimit(2)
                                            if let yr = work.year {
                                                Text(String(yr))
                                                    .font(EditorialTypography.monoMeta(size: 10.5))
                                                    .foregroundStyle(secondaryInk)
                                            }
                                        }
                                    }
                                    .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                                }
                            }
                            .padding(.horizontal, 18)
                        }
                    }
                    .padding(.vertical, 16)
                }
            }
            .navigationTitle("演职员作品集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(accentPalette.primary)
                }
            }
        }
        .task {
            defer { isLoading = false }
            let token = TMDBMetadataClient.sanitizeToken(container.tmdbToken)
            if !token.isEmpty, let pid = parsedPersonId,
               let fetched = try? await TMDBMetadataClient.fetchPersonCredits(
                personId: pid,
                token: token,
                baseURL: container.tmdbCustomBaseURL.isEmpty ? nil : container.tmdbCustomBaseURL,
                imageBaseURL: container.tmdbCustomImageBaseURL.isEmpty ? nil : container.tmdbCustomImageBaseURL
               ), !fetched.isEmpty {
                works = fetched
                return
            }
            // Fallback search by person name
            works = await container.discoverService.searchCatalog(
                query: person.name,
                tmdbToken: container.tmdbToken,
                baseURL: container.tmdbCustomBaseURL,
                imageBaseURL: container.tmdbCustomImageBaseURL
            )
        }
    }
}

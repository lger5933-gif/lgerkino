import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

public struct KinoEpisodeStillCard: View {
    public let index: Int
    public let title: String
    public let overview: String
    public let stillURL: String?
    public let fallbackURL: String?
    public let durationText: String?
    public let progress: Double?
    public let isSelected: Bool
    public let onSelect: () -> Void

    public init(
        index: Int,
        title: String,
        overview: String = "",
        stillURL: String?,
        fallbackURL: String? = nil,
        durationText: String? = nil,
        progress: Double? = nil,
        isSelected: Bool = false,
        onSelect: @escaping () -> Void
    ) {
        self.index = index
        self.title = title
        self.overview = overview
        self.stillURL = stillURL
        self.fallbackURL = fallbackURL
        self.durationText = durationText
        self.progress = progress
        self.isSelected = isSelected
        self.onSelect = onSelect
    }

    public var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 7) {
                ZStack(alignment: .bottomLeading) {
                    KinoPosterImage(
                        urlString: stillURL?.isEmpty == false ? stillURL! : (fallbackURL ?? ""),
                        cornerRadius: 14,
                        placeholderIcon: "rectangle.on.rectangle.angled",
                        maxPixelSize: 520,
                        showBorder: true
                    )
                    .frame(width: 236, height: 133)

                    if let durationText, !durationText.isEmpty {
                        Text(durationText)
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.black.opacity(0.58), in: Capsule(style: .continuous))
                            .padding(9)
                    }

                    if let progress {
                        let clamped = min(1, max(0, progress))
                        ZStack(alignment: .leading) {
                            Color.white.opacity(0.22)
                            Color.white.opacity(0.92)
                                .frame(width: 216 * clamped)
                        }
                        .frame(width: 216, height: 3)
                        .clipShape(Capsule())
                        .padding(.horizontal, 10)
                        .padding(.bottom, 8)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            isSelected ? Color.white.opacity(0.92) : Color.white.opacity(0.10),
                            lineWidth: isSelected ? 1.5 : 0.6
                        )
                }

                Text("\(index + 1). \(title)")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .lineLimit(1)

                if !overview.isEmpty {
                    Text(overview)
                        .font(.system(size: 11.5))
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(width: 236, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.975, triggerHaptic: false))
    }
}

public struct KinoCircularAvatarView: View {
    public let urlString: String?
    public let name: String
    public let size: CGFloat

    #if canImport(UIKit)
    @State private var image: UIImage?
    #endif

    public init(urlString: String?, name: String, size: CGFloat = 78) {
        self.urlString = urlString
        self.name = name
        self.size = size
        #if canImport(UIKit)
        if let urlString, !urlString.isEmpty {
            _image = State(initialValue: KinoImageCache.shared.memoryCachedImage(for: urlString, maxPixelSize: 180))
        }
        #endif
    }

    public var body: some View {
        ZStack {
            fallbackGradient

            #if canImport(UIKit)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size * 1.20)
                    .offset(y: -size * 0.08)
            } else {
                Text(String(name.prefix(1)))
                    .font(.system(size: size * 0.34, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.88))
            }
            #else
            Text(String(name.prefix(1)))
                .font(.system(size: size * 0.34, weight: .bold, design: .rounded))
            #endif
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay {
            Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6)
        }
        #if canImport(UIKit)
        .task(id: urlString) {
            guard let urlString, !urlString.isEmpty else {
                image = nil
                return
            }
            if let hit = KinoImageCache.shared.memoryCachedImage(for: urlString, maxPixelSize: 180) {
                image = hit
                return
            }
            image = await KinoImageCache.shared.loadImage(from: urlString, maxPixelSize: 180)
        }
        #endif
        .accessibilityLabel(name)
    }

    private var fallbackGradient: some View {
        let digest = name.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }
        let palettes: [[Color]] = [
            [Color(hex: 0x5D5068), Color(hex: 0x282331)],
            [Color(hex: 0x4B5D68), Color(hex: 0x222B32)],
            [Color(hex: 0x6A554C), Color(hex: 0x2E2825)],
            [Color(hex: 0x4F6258), Color(hex: 0x252E29)]
        ]
        return LinearGradient(
            colors: palettes[abs(digest) % palettes.count],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

public struct KinoPeopleCarouselSection: View {
    public let title: String
    public let people: [DiscoverPerson]
    public var avatarSize: CGFloat = 78
    public var onSelectPerson: ((DiscoverPerson) -> Void)? = nil

    public init(
        title: String = "演员",
        people: [DiscoverPerson],
        avatarSize: CGFloat = 78,
        onSelectPerson: ((DiscoverPerson) -> Void)? = nil
    ) {
        self.title = title
        self.people = people
        self.avatarSize = avatarSize
        self.onSelectPerson = onSelectPerson
    }

    public var body: some View {
        if !people.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                KinoSectionHeader(title)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 17) {
                        ForEach(Array(people.enumerated()), id: \.element.id) { idx, person in
                            Group {
                                if let onSelectPerson {
                                    Button {
                                        KinoHaptics.shared.tap()
                                        onSelectPerson(person)
                                    } label: {
                                        personCard(person)
                                    }
                                    .buttonStyle(KinoPressButtonStyle(scale: 0.95, triggerHaptic: false))
                                } else {
                                    personCard(person)
                                }
                            }
                            .kinoStaggeredReveal(index: idx)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func personCard(_ person: DiscoverPerson) -> some View {
        VStack(spacing: 7) {
            KinoCircularAvatarView(
                urlString: person.avatarURL,
                name: person.name,
                size: avatarSize
            )
            Text(person.name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .lineLimit(1)
            if let role = person.role, !role.isEmpty {
                Text(role)
                    .font(.system(size: 11))
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .lineLimit(1)
            }
        }
        .frame(width: max(avatarSize + 18, 92))
    }
}

public struct KinoStudioCardsSection: View {
    public let networks: [DiscoverStudioNetwork]
    public let productionCompanies: [DiscoverStudioNetwork]

    public init(
        networks: [DiscoverStudioNetwork],
        productionCompanies: [DiscoverStudioNetwork]
    ) {
        self.networks = networks
        self.productionCompanies = productionCompanies
    }

    public var body: some View {
        let values = networks + productionCompanies
        if !values.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                KinoSectionHeader("制片与播出平台")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(values) { studio in
                            VStack(spacing: 8) {
                                KinoClearLogo(
                                    urlString: studio.logoURL,
                                    fallbackTitle: studio.name,
                                    maxWidth: 104,
                                    maxHeight: 36,
                                    fallbackSize: 15,
                                    ink: KinoTheme.Palette.textPrimary
                                )
                                .frame(height: 38)

                                Text(studio.name)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 12)
                            .frame(width: 152, height: 92)
                            .background(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(KinoTheme.Palette.textPrimary.opacity(0.07))
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                            }
                        }
                    }
                }
            }
        }
    }
}

public struct KinoGenreChipsSection: View {
    public let genres: [String]

    public init(genres: [String]) {
        self.genres = genres
    }

    public var body: some View {
        if !genres.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                KinoSectionHeader("类型")
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 92), spacing: 8, alignment: .leading)],
                    alignment: .leading,
                    spacing: 8
                ) {
                    ForEach(Array(genres.enumerated()), id: \.offset) { _, genre in
                        Text(genre)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(KinoTheme.Palette.textPrimary.opacity(0.07))
                            )
                            .overlay {
                                Capsule(style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.07), lineWidth: 0.5)
                            }
                    }
                }
            }
        }
    }
}

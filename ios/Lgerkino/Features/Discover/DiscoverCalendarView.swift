import SwiftUI

/// Full 7-day Bangumi airing schedule & airing TV series grid view behind Discover's Today shelves.
struct DiscoverCalendarView: View {
    @Environment(\.kinoGlassTheme) private var glassTheme
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var discover: DiscoverCatalogService
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.kinoAccentPalette) private var accentPalette

    enum CalendarMode: String, CaseIterable, Identifiable {
        case anime = "每日番剧"
        case series = "今日剧集"
        var id: String { rawValue }
    }

    let initialMode: CalendarMode

    @State private var mode: CalendarMode
    @State private var selectedWeekday: Int = BangumiCalendarWeek.currentShanghaiWeekday()
    @State private var heroPaint: KinoCoverPaint?
    @State private var viewportWidth: CGFloat = 393
    @State private var selectedDetailItem: DiscoverItem?
    @State private var didTrackDetailPush: Bool = false

    init(initialMode: CalendarMode = .anime) {
        self.initialMode = initialMode
        _mode = State(initialValue: initialMode)
    }

    private var week: BangumiCalendarWeek? {
        discover.bangumiWeek
    }

    private var activeDay: BangumiCalendarDay? {
        week?.days.first(where: { $0.weekday == selectedWeekday }) ?? week?.today()
    }

    private var displayedItems: [DiscoverItem] {
        switch mode {
        case .anime:
            return activeDay?.items ?? discover.shelfItems[.todayAnime] ?? []
        case .series:
            return discover.shelfItems[.todaySeries] ?? []
        }
    }

    private var canvasColor: Color {
        KinoPaintStyle.canvas(heroPaint, glassTheme)
    }

    private var primaryInk: Color {
        KinoPaintStyle.primaryInk(heroPaint, glassTheme)
    }

    private var secondaryInk: Color {
        KinoPaintStyle.secondaryInk(heroPaint, glassTheme)
    }

    private var gridColumns: [GridItem] {
        let hPad = KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular)
        let count = KinoLayoutMetrics.posterColumnCount(forWidth: max(280, viewportWidth - hPad * 2))
        return KinoLayoutMetrics.gridColumns(count: count, spacing: 12)
    }

    var body: some View {
        ZStack {
            canvasColor
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.35), value: heroPaint?.red)

            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 18) {
                    modeAndWeekdayBar

                    if displayedItems.isEmpty {
                        emptyCalendarState
                    } else {
                        LazyVGrid(columns: gridColumns, spacing: 16) {
                            ForEach(displayedItems) { item in
                                Button {
                                    KinoHaptics.shared.tap()
                                    selectedDetailItem = item
                                } label: {
                                    calendarPosterCard(item)
                                }
                                .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
                            }
                        }
                    }
                }
                .frame(maxWidth: 1080, alignment: .leading)
                .padding(.horizontal, KinoLayoutMetrics.horizontalPadding(forWidth: viewportWidth, isRegular: horizontalSizeClass == .regular))
                .padding(.top, 12)
                .padding(.bottom, 48)
                .frame(maxWidth: .infinity)
            }
            .readViewportWidth($viewportWidth)
        }
        .navigationTitle(mode == .anime ? "番剧放送表" : "今日剧集")
        .navigationBarTitleDisplayMode(.inline)
        .kinoRestoreNavigationPop()
        .navigationDestination(isPresented: Binding(
            get: { selectedDetailItem != nil },
            set: { if !$0 { selectedDetailItem = nil } }
        )) {
            if let item = selectedDetailItem {
                DiscoverDetailView(item: item)
            }
        }
        .task(id: displayedItems.first?.posterURL ?? "") {
            if let cover = displayedItems.first?.posterURL, !cover.isEmpty {
                heroPaint = await KinoCoverPainter.shared.paint(for: cover)
            }
        }
        .onAppear {
            if !didTrackDetailPush {
                didTrackDetailPush = true
                container.pushDetailView()
            }
        }
        .onDisappear {
            if didTrackDetailPush {
                didTrackDetailPush = false
                container.popDetailView()
            }
        }
    }

    private var modeAndWeekdayBar: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("放送类型", selection: $mode) {
                ForEach(CalendarMode.allCases) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .pickerStyle(.segmented)

            if mode == .anime {
                let todayWd = BangumiCalendarWeek.currentShanghaiWeekday()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(1...7, id: \.self) { wd in
                            let isSelected = selectedWeekday == wd
                            let label = wd == todayWd ? "\(weekdayShort(wd)) · 今天" : weekdayShort(wd)
                            Button {
                                KinoHaptics.shared.selection()
                                selectedWeekday = wd
                            } label: {
                                Text(label)
                                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium, design: .rounded))
                                    .foregroundStyle(isSelected ? .white : primaryInk)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(isSelected ? accentPalette.primary : primaryInk.opacity(0.10))
                                    )
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.96, triggerHaptic: false))
                        }
                    }
                }
            }
        }
    }

    private func calendarPosterCard(_ item: DiscoverItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                KinoPosterImage(
                    urlString: item.posterURL,
                    cornerRadius: 12,
                    placeholderIcon: "sparkles.tv",
                    maxPixelSize: 400
                )
                .aspectRatio(2 / 3, contentMode: .fit)

                if item.isAiringSoon {
                    Text("即将播出")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(accentPalette.primary.opacity(0.92), in: Capsule(style: .continuous))
                        .padding(6)
                }
            }

            Text(item.title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(primaryInk)
                .lineLimit(1)

            KinoCardFactsLine(
                facts: item.compactFacts,
                values: DiscoverRatingValue.compact(from: item.ratings),
                size: 10.5,
                factsColor: item.isAiringSoon ? accentPalette.bright : secondaryInk,
                badgeColor: primaryInk.opacity(0.84)
            )
        }
    }

    private var emptyCalendarState: some View {
        VStack(spacing: 12) {
            Image(systemName: "calendar.badge.clock")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(secondaryInk)
            Text("暂无放送数据")
                .font(KinoTheme.Typography.sectionTitle)
                .foregroundStyle(primaryInk)
            Text("请稍候或返回「发现」下拉刷新元数据")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(secondaryInk)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    private func weekdayShort(_ wd: Int) -> String {
        switch wd {
        case 1: return "周一"
        case 2: return "周二"
        case 3: return "周三"
        case 4: return "周四"
        case 5: return "周五"
        case 6: return "周六"
        case 7: return "周日"
        default: return "周一"
        }
    }
}

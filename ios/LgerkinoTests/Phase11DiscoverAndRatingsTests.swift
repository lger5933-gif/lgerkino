import XCTest
@testable import Lgerkino

final class Phase11DiscoverAndRatingsTests: XCTestCase {

    // MARK: - Bangumi Calendar JSON Decoding & HTTPS Upgrade

    func testBangumiCalendarDecodingAndHTTPSUpgrade() throws {
        let json = """
        [
          {
            "weekday": { "en": "Tue", "cn": "星期二", "ja": "火曜日", "id": 2 },
            "items": [
              {
                "id": 418229,
                "name": "魔法少女育成計画 restart",
                "name_cn": "魔法少女育成计划 restart",
                "summary": "新季动画",
                "air_date": "2026-10-06",
                "air_weekday": 2,
                "rating": { "total": 190, "score": 6.8 },
                "images": { "large": "http://lain.bgm.tv/pic/cover/l/52/fe/418229_gcFij.jpg" },
                "collection": { "doing": 1274 }
              },
              {
                "id": 999001,
                "name": "Low Rated Anime",
                "name_cn": "",
                "air_date": "2026-10-06",
                "rating": { "total": 12, "score": 5.1 },
                "images": { "common": "http://lain.bgm.tv/pic/cover/c/99/01/999001.jpg" }
              }
            ]
          }
        ]
        """

        // Use a fixed Date whose Asia/Shanghai weekday is Tuesday (weekday == 2)
        // 2026-12-08 is a Tuesday in UTC+8
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 8
        comps.hour = 12
        comps.timeZone = TimeZone(identifier: "Asia/Shanghai")
        let tuesdayDate = try XCTUnwrap(Calendar(identifier: .gregorian).date(from: comps))

        let week = try DiscoverCatalogService.decodeBangumiCalendar(data: Data(json.utf8), now: tuesdayDate)
        XCTAssertEqual(week.days.count, 1)
        let today = try XCTUnwrap(week.today(now: tuesdayDate))
        XCTAssertEqual(today.weekday, 2)
        XCTAssertEqual(today.items.count, 2)

        let topItem = today.items[0]
        XCTAssertEqual(topItem.title, "魔法少女育成计划 restart")
        XCTAssertEqual(topItem.posterURL, "https://lain.bgm.tv/pic/cover/l/52/fe/418229_gcFij.jpg")
        XCTAssertTrue(topItem.isAiringSoon)
        XCTAssertEqual(topItem.airTimeLabel, "今日放送")
        XCTAssertEqual(topItem.ratings?.bangumi?.rating ?? 0, 6.8, accuracy: 0.01)
    }

    // MARK: - Douban Rexxar Catalog Decoding

    func testDoubanCollectionDecoding() throws {
        let json = """
        {
          "subject_collection_items": [
            {
              "id": "37168181",
              "type": "movie",
              "title": "峡湾",
              "original_title": "Fjord",
              "year": "2026",
              "release_date": "05.18",
              "card_subtitle": "2026 / 罗马尼亚 法国 / 剧情 惊悚 / 克里斯蒂安·蒙吉",
              "pic": { "large": "http://img9.doubanio.com/view/photo/l/public/p123.jpg" },
              "rating": { "value": 8.0, "count": 19140 },
              "comments": [{ "comment": "年度惊喜之作。" }]
            },
            {
              "id": "ad-1",
              "type": "ad",
              "title": "广告条目"
            }
          ]
        }
        """

        let items = try DiscoverCatalogService.decodeDoubanCollection(data: Data(json.utf8))
        XCTAssertEqual(items.count, 1, "Non-movie/tv rows such as ads must be filtered out")
        let item = items[0]
        XCTAssertEqual(item.mediaType, .movie)
        XCTAssertEqual(item.title, "峡湾")
        XCTAssertEqual(item.originalTitle, "Fjord")
        XCTAssertEqual(item.year, 2026)
        XCTAssertEqual(item.genres, ["剧情", "惊悚"])
        XCTAssertEqual(item.posterURL, "https://img9.doubanio.com/view/photo/l/public/p123.jpg")
        XCTAssertEqual(item.ratings?.douban?.rating ?? 0, 8.0, accuracy: 0.01)
    }

    // MARK: - Rating Badges Priority & CardFactsLine Pruning Matrix

    func testRatingBadgePriorityOrderingAndCompactLimit() {
        let ratings = DiscoverExternalRatings(
            douban: .init(rating: 8.6, votes: 50000),
            bangumi: .init(rating: 7.9, votes: 4200),
            imdb: .init(rating: 8.2, votes: 120000),
            trakt: .init(rating: 8.4, votes: 9500),
            tmdb: .init(rating: 7.8, votes: 1200),
            metascore: 81,
            rottenTomatoes: .init(critics: 92, criticsState: "certified_fresh", audience: 88, audienceState: "upright")
        )

        let all = DiscoverRatingValue.all(from: ratings)
        XCTAssertEqual(all.count, 8)
        XCTAssertEqual(all[0].site, .douban)
        XCTAssertEqual(all[1].site, .bangumi)
        XCTAssertEqual(all[2].site, .imdb)
        XCTAssertEqual(all[3].site, .trakt)
        XCTAssertEqual(all[3].score, "84%")
        XCTAssertEqual(all[4].site, .tomatometer(fresh: true))
        XCTAssertEqual(all[5].site, .popcornmeter(upright: true))
        XCTAssertEqual(all[6].site, .tmdb)
        XCTAssertEqual(all[7].site, .metacritic)

        let compact = DiscoverRatingValue.compact(from: ratings)
        XCTAssertTrue(compact.contains(where: { $0.site == .douban }))
        XCTAssertFalse(compact.contains(where: { $0.site == .tmdb }), "Compact prefers IMDb over TMDB when IMDb is available")
    }

    func testCardFactsLineCandidatePruningMatrix() {
        let twoFactsTwoBadges = KinoCardFactsLine.candidates(2, 2, keepsFacts: false)
        XCTAssertEqual(twoFactsTwoBadges, [
            [2, 2],
            [1, 2],
            [2, 1],
            [1, 1],
            [0, 1]
        ])

        let keepFactsOrder = KinoCardFactsLine.candidates(2, 2, keepsFacts: true)
        XCTAssertEqual(keepFactsOrder, [
            [2, 2],
            [1, 2],
            [2, 1],
            [1, 1]
        ])
    }

    // MARK: - SeasonTitles Normalization & Multi-Season Matching

    func testSeasonTitlesParsingChineseAndEnglishNumerals() {
        XCTAssertEqual(SeasonTitles.number(chinese: "十六"), 16)
        XCTAssertEqual(SeasonTitles.number(chinese: "二十三"), 23)
        XCTAssertEqual(SeasonTitles.chinese(16), "十六")
        XCTAssertEqual(SeasonTitles.chinese(23), "二十三")

        let cnParsed = SeasonTitles.parse("庆余年 第二季 [4K]")
        XCTAssertEqual(cnParsed.core, "庆余年")
        XCTAssertEqual(cnParsed.season, 2)

        let enParsed = SeasonTitles.parse("Severance Season 2 (2025)")
        XCTAssertEqual(enParsed.core, "Severance")
        XCTAssertEqual(enParsed.season, 2)

        let renamed = SeasonTitles.renamed("鬼灭之刃 第十六季", season: 17)
        XCTAssertEqual(renamed, "鬼灭之刃 第十七季")

        let candidates = SeasonTitles.searchCandidates(title: "人生切割术", originalTitle: "Severance", season: 2)
        XCTAssertEqual(candidates.first, "人生切割术 第二季")
        XCTAssertTrue(candidates.contains("人生切割术"))
        XCTAssertTrue(candidates.contains("Severance"))
    }

    func testSeasonTitlesGroupsMultiSeasonVodResults() {
        let s1 = VodItem(siteId: "s1", siteName: "玩偶", vodId: "1", vodName: "唐朝诡事录", vodPic: "")
        let s2 = VodItem(siteId: "s1", siteName: "玩偶", vodId: "2", vodName: "唐朝诡事录 第二季", vodPic: "")
        let s3 = VodItem(siteId: "s1", siteName: "玩偶", vodId: "3", vodName: "唐朝诡事录之长安 第三季", vodPic: "")

        let grouped = SeasonTitles.seasons(of: s2, among: [s1, s2, s3])
        XCTAssertEqual(grouped.map(\.season), [1, 2])
        XCTAssertEqual(grouped.first?.item.vodId, "1")
        XCTAssertEqual(grouped.last?.item.vodId, "2")
    }

    // MARK: - TMDB & OMDb Decoders + Layout Persistence

    func testTMDBAndOMDbDecoders() throws {
        let tmdbJSON = """
        {
          "id": 95396,
          "name": "人生切割术",
          "original_name": "Severance",
          "tagline": "Work-life balance",
          "overview": "记忆分离手术",
          "first_air_date": "2022-02-18",
          "vote_average": 8.4,
          "vote_count": 1200,
          "genres": [{ "id": 18, "name": "剧情" }],
          "origin_country": ["US"],
          "number_of_episodes": 19,
          "poster_path": "/p.jpg",
          "backdrop_path": "/b.jpg",
          "external_ids": { "imdb_id": "tt11280740" },
          "images": { "logos": [{ "iso_639_1": "zh", "file_path": "/logo.png" }] },
          "seasons": [{ "season_number": 1, "name": "第 1 季", "episode_count": 9 }],
          "credits": { "cast": [{ "id": 1, "name": "Adam Scott", "character": "Mark", "profile_path": "/a.jpg" }] }
        }
        """
        let meta = try TMDBMetadataClient.decodeTMDBDetails(data: Data(tmdbJSON.utf8), mediaType: .tv)
        XCTAssertEqual(meta.title, "人生切割术")
        XCTAssertEqual(meta.imdbId, "tt11280740")
        XCTAssertEqual(meta.logoURL, "https://image.tmdb.org/t/p/w500/logo.png")
        XCTAssertEqual(meta.seasons.count, 1)
        XCTAssertEqual(meta.cast.first?.name, "Adam Scott")

        let omdbJSON = """
        {
          "Response": "True",
          "imdbRating": "8.7",
          "imdbVotes": "320,100",
          "Metascore": "83",
          "Ratings": [
            { "Source": "Rotten Tomatoes", "Value": "97%" }
          ],
          "tomatoUserMeter": "89"
        }
        """
        let omdbRatings = try XCTUnwrap(TMDBMetadataClient.decodeOMDbRatings(data: Data(omdbJSON.utf8)))
        XCTAssertEqual(omdbRatings.imdb?.rating ?? 0, 8.7, accuracy: 0.01)
        XCTAssertEqual(omdbRatings.imdb?.votes, 320100)
        XCTAssertEqual(omdbRatings.metascore, 83)
        XCTAssertEqual(omdbRatings.rottenTomatoes?.critics, 97)
        XCTAssertEqual(omdbRatings.rottenTomatoes?.audience, 89)
    }

    @MainActor
    func testDiscoverLayoutPersistenceInAppContainer() {
        let suiteName = "com.lgerkino.tests.phase11.\(UUID().uuidString)"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to create UserDefaults suite")
            return
        }
        defer { suite.removePersistentDomain(forName: suiteName) }

        let container = AppContainer(userDefaults: suite, keychain: KeychainStore(service: suiteName))
        XCTAssertEqual(container.discoverLayout, .default)

        var custom = container.discoverLayout
        custom.hiddenShelves.insert(.doubanHotVariety)
        container.discoverLayout = custom

        let reloaded = AppContainer(userDefaults: suite, keychain: KeychainStore(service: suiteName))
        XCTAssertTrue(reloaded.discoverLayout.hiddenShelves.contains(.doubanHotVariety))
    }

    func testDiscoverLayoutDecodingAppendsNewShelvesAndIgnoresUnknownKeys() throws {
        let legacyJSON = """
        {
          "orderedShelves": ["todayAnime", "doubanHotMovies", "legacyRemovedShelf"],
          "hiddenShelves": ["doubanHotVariety", "legacyRemovedShelf"]
        }
        """
        let decoded = try JSONDecoder().decode(DiscoverLayoutConfig.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.orderedShelves.prefix(2), [.todayAnime, .doubanHotMovies])
        XCTAssertEqual(decoded.orderedShelves.count, DiscoverShelfKind.allCases.count)
        XCTAssertTrue(decoded.orderedShelves.contains(.tmdbNetflix))
        XCTAssertTrue(decoded.orderedShelves.contains(.doubanTop250))
        XCTAssertEqual(decoded.hiddenShelves, [.doubanHotVariety])
    }

    func testBangumiImageCandidateURLsPreferCompactThumbnailForShelves() {
        let largeURL = "https://lain.bgm.tv/pic/cover/l/e4/41/665390_UCHPM.jpg"
        let shelfCandidates = KinoImageCache.candidateURLs(for: largeURL, maxPixelSize: 380).map(\.absoluteString)
        XCTAssertEqual(shelfCandidates, [
            "https://lain.bgm.tv/pic/cover/c/e4/41/665390_UCHPM.jpg",
            "https://lain.bgm.tv/pic/cover/l/e4/41/665390_UCHPM.jpg"
        ])

        let heroCandidates = KinoImageCache.candidateURLs(for: largeURL, maxPixelSize: 960).map(\.absoluteString)
        XCTAssertEqual(heroCandidates, [
            "https://lain.bgm.tv/pic/cover/l/e4/41/665390_UCHPM.jpg",
            "https://lain.bgm.tv/pic/cover/c/e4/41/665390_UCHPM.jpg"
        ])
    }

    func testPrioritizedSearchableSitesFiltersBeforeApplyingLimit() {
        var sites: [SiteConfig] = []
        // 20 non-searchable 4K sites that would previously crowd out searchable sites when limit was applied first
        for i in 0..<20 {
            sites.append(SiteConfig(
                id: "nonsearch-\(i)",
                subscriptionId: "sub1",
                subscriptionName: "Sub",
                subscriptionType: .tvbox,
                key: "ns_\(i)",
                name: "4K 不可搜 \(i)",
                api: "https://example.com/api/\(i)",
                searchable: false,
                order: i
            ))
        }
        // 2 searchable sites after them (one excluded by bare id, one valid)
        sites.append(SiteConfig(
            id: "excluded-site",
            subscriptionId: "sub1",
            subscriptionName: "Sub",
            subscriptionType: .tvbox,
            key: "ex",
            name: "已排除站点",
            api: "https://example.com/ex",
            searchable: true,
            order: 21
        ))
        sites.append(SiteConfig(
            id: "valid-site",
            subscriptionId: "sub1",
            subscriptionName: "Sub",
            subscriptionType: .tvbox,
            key: "valid",
            name: "可用影院",
            api: "https://example.com/valid",
            searchable: true,
            order: 22
        ))

        let selected = VodSourceAggregator.prioritizedSearchableSites(
            from: sites,
            excludedSourceIds: ["excluded-site"],
            limit: 16
        )
        XCTAssertEqual(selected.map(\.id), ["valid-site"])
    }

    func testTMDBDetailsFiltersSVGLogoAndDecodesTrailersAndRecommendations() throws {
        let json = """
        {
          "id": 157336,
          "title": "星际穿越",
          "original_title": "Interstellar",
          "release_date": "2014-11-05",
          "overview": "穿越虫洞寻找人类新家园。",
          "vote_average": 8.4,
          "vote_count": 35000,
          "images": {
            "logos": [
              { "iso_639_1": "zh", "file_path": "/bad_vector.svg", "vote_average": 9.9, "width": 1200 },
              { "iso_639_1": "zh", "file_path": "/good_logo.png", "vote_average": 7.5, "width": 800 }
            ]
          },
          "videos": {
            "results": [
              { "id": "v1", "key": "zSWdZVtXT7E", "name": "Official Trailer", "site": "YouTube", "type": "Trailer", "official": true }
            ]
          },
          "recommendations": {
            "results": [
              { "id": 27205, "title": "盗梦空间", "release_date": "2010-07-16", "poster_path": "/inc.jpg", "vote_average": 8.3, "vote_count": 30000 }
            ]
          }
        }
        """
        let meta = try TMDBMetadataClient.decodeTMDBDetails(data: Data(json.utf8), mediaType: .movie)
        XCTAssertTrue(meta.logoURL?.hasSuffix("/good_logo.png") == true, "Must skip .svg logos and choose .png")
        XCTAssertEqual(meta.trailers.count, 1)
        XCTAssertEqual(meta.trailers.first?.key, "zSWdZVtXT7E")
        XCTAssertEqual(meta.recommendations.count, 1)
        XCTAssertEqual(meta.recommendations.first?.title, "盗梦空间")
        XCTAssertEqual(StreamingBrandHub.allHubs.count, 9)
    }

    @MainActor
    func testDiscoverWatchlistPersistenceRoundTrip() {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lgerkino-watchlist-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = LocalStore(storageDirectory: tmpDir)
        let item = DiscoverItem(
            id: "tmdb:movie:157336",
            sourceKind: .tmdb,
            mediaType: .movie,
            title: "星际穿越",
            year: 2014,
            posterURL: "https://image.tmdb.org/t/p/w500/p.jpg",
            tmdbId: 157336
        )
        XCTAssertTrue(store.toggleDiscoverWatchlist(item))
        XCTAssertTrue(store.isInDiscoverWatchlist(id: item.id))

        let reloaded = LocalStore(storageDirectory: tmpDir)
        XCTAssertEqual(reloaded.discoverWatchlist.count, 1)
        XCTAssertEqual(reloaded.discoverWatchlist.first?.title, "星际穿越")

        XCTAssertFalse(reloaded.toggleDiscoverWatchlist(item))
        XCTAssertTrue(reloaded.discoverWatchlist.isEmpty)
    }
}

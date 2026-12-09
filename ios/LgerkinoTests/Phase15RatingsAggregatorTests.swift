import XCTest
@testable import Lgerkino

final class Phase15RatingsAggregatorTests: XCTestCase {
    func testTMDBTokenSanitizationAndAuthMode() {
        let bearer = TMDBMetadataClient.sanitizeToken("  \"Bearer Bearer eyJhbGciOiJIUzI1NiJ9.payload.signature\"  ")
        XCTAssertEqual(bearer, "eyJhbGciOiJIUzI1NiJ9.payload.signature")
        XCTAssertEqual(TMDBMetadataClient.authMode(for: bearer), .bearer)

        let pastedURL = "https://example.com/3/search/movie?api_key=0123456789abcdef0123456789abcdef&language=zh"
        XCTAssertEqual(
            TMDBMetadataClient.sanitizeToken(pastedURL),
            "0123456789abcdef0123456789abcdef"
        )
        XCTAssertEqual(TMDBMetadataClient.authMode(for: pastedURL), .apiKey)
    }

    func testTMDBStudioNetworkAndCompanyDecoding() throws {
        let json = """
        {
          "id": 123,
          "name": "古乐风华录",
          "vote_average": 8.1,
          "vote_count": 500,
          "networks": [
            { "id": 2540, "name": "Mango TV", "logo_path": "/mango.png", "origin_country": "CN" }
          ],
          "production_companies": [
            { "id": 777, "name": "Lgerkino Pictures", "logo_path": "/studio.png", "origin_country": "CN" }
          ],
          "credits": {
            "cast": [
              { "id": 9, "name": "李一桐", "character": "希音", "profile_path": "/actor.jpg" }
            ]
          }
        }
        """
        let detail = try TMDBMetadataClient.decodeTMDBDetails(data: Data(json.utf8), mediaType: .tv)
        XCTAssertEqual(detail.networks.first?.name, "Mango TV")
        XCTAssertEqual(detail.networks.first?.logoURL, "https://image.tmdb.org/t/p/w300/mango.png")
        XCTAssertEqual(detail.productionCompanies.first?.kind, .studio)
        XCTAssertEqual(detail.cast.first?.avatarURL, "https://image.tmdb.org/t/p/w300/actor.jpg")
    }

    func testTMDBCrossMatcherScoring() {
        let candidate = DiscoverItem(
            id: "tmdb:tv:99",
            sourceKind: .tmdb,
            mediaType: .tv,
            title: "古乐风华录",
            originalTitle: "Ancient Music",
            year: 2026,
            tmdbId: 99
        )
        let score = TMDBMetadataClient.matchScore(
            queryTitle: "古乐风华录 第一季 4K",
            originalQuery: "Ancient Music",
            candidate: candidate,
            requestedYear: 2026,
            requestedType: .tv
        )
        XCTAssertGreaterThanOrEqual(score, 105)
    }

    func testMDbListFlatRatingsDecoding() throws {
        let json = """
        {
          "imdb": 7.4,
          "imdb_votes": 42000,
          "trakt": 78,
          "tomatoes": 77,
          "tomatoes_state": "fresh",
          "tomatoesaudience": 94,
          "tomatoesaudience_state": "upright",
          "tmdb": 7.7,
          "metacritic": 58,
          "letterboxd": 3.9
        }
        """

        let ratings = try XCTUnwrap(
            MultiPlatformRatingsAggregator.decodeMDbListRatings(data: Data(json.utf8))
        )
        XCTAssertEqual(ratings.imdb?.rating ?? 0, 7.4, accuracy: 0.001)
        XCTAssertEqual(ratings.imdb?.votes, 42000)
        XCTAssertEqual(ratings.trakt?.rating ?? 0, 7.8, accuracy: 0.001)
        XCTAssertEqual(ratings.rottenTomatoes?.critics, 77)
        XCTAssertEqual(ratings.rottenTomatoes?.audience, 94)
        XCTAssertTrue(ratings.rottenTomatoes?.criticsFresh == true)
        XCTAssertTrue(ratings.rottenTomatoes?.audienceUpright == true)
        XCTAssertEqual(ratings.tmdb?.rating ?? 0, 7.7, accuracy: 0.001)
        XCTAssertEqual(ratings.metascore, 58)
        XCTAssertEqual(ratings.letterboxd?.rating ?? 0, 3.9, accuracy: 0.001)
    }

    func testMDbListNestedRatingArrayDecoding() throws {
        let json = """
        {
          "ratings": [
            { "source": "imdb", "value": 8.1 },
            { "source": "trakt", "value": 84 },
            { "source": "tomatoes", "value": "91%" },
            { "source": "metacritic", "value": 74 }
          ]
        }
        """

        let ratings = try XCTUnwrap(
            MultiPlatformRatingsAggregator.decodeMDbListRatings(data: Data(json.utf8))
        )
        XCTAssertEqual(ratings.imdb?.rating ?? 0, 8.1, accuracy: 0.001)
        XCTAssertEqual(ratings.trakt?.rating ?? 0, 8.4, accuracy: 0.001)
        XCTAssertEqual(ratings.rottenTomatoes?.critics, 91)
        XCTAssertEqual(ratings.metascore, 74)
    }

    func testDiscoverItemEnrichmentReplacementPreservesIdentityAndSchedule() {
        let item = DiscoverItem(
            id: "tmdb:tv:123",
            sourceKind: .tmdb,
            mediaType: .tv,
            title: "测试剧集",
            airWeekday: 2,
            airTimeLabel: "21:00",
            isAiringSoon: true,
            tmdbId: 123
        )
        let updated = item.replacing(
            logoURL: "https://image.tmdb.org/t/p/w500/logo.png",
            ratings: DiscoverExternalRatings(imdb: .init(rating: 8.0)),
            imdbId: "tt1234567"
        )

        XCTAssertEqual(updated.id, item.id)
        XCTAssertEqual(updated.airTimeLabel, "21:00")
        XCTAssertTrue(updated.isAiringSoon)
        XCTAssertEqual(updated.logoURL, "https://image.tmdb.org/t/p/w500/logo.png")
        XCTAssertEqual(updated.imdbId, "tt1234567")
        XCTAssertEqual(updated.ratings?.imdb?.rating, 8.0)
    }
}

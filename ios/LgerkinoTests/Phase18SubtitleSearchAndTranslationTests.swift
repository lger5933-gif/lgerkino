import XCTest
@testable import Lgerkino

final class Phase18SubtitleSearchAndTranslationTests: XCTestCase {

    // MARK: Query building

    func testEpisodeNumberParsing() {
        XCTAssertEqual(SubtitleQueryBuilder.episodeNumber(from: "第05集"), 5)
        XCTAssertEqual(SubtitleQueryBuilder.episodeNumber(from: "第十二集"), 12)
        XCTAssertEqual(SubtitleQueryBuilder.episodeNumber(from: "第二十五话"), 25)
        XCTAssertEqual(SubtitleQueryBuilder.episodeNumber(from: "EP03"), 3)
        XCTAssertEqual(SubtitleQueryBuilder.episodeNumber(from: "12"), 12)
        XCTAssertEqual(SubtitleQueryBuilder.episodeNumber(from: "Show.Name.S02E07.1080p.mkv"), 7)
        XCTAssertNil(SubtitleQueryBuilder.episodeNumber(from: "正片"))
        XCTAssertNil(SubtitleQueryBuilder.episodeNumber(from: "HD国语"))
        XCTAssertEqual(SubtitleQueryBuilder.chineseNumber("一百零五"), 105)
    }

    func testQueryStripsSeasonAndNoise() {
        let q = SubtitleQueryBuilder.query(title: "繁花 第二季 [国语中字]", episodeLabel: "第3集", fallbackEpisodeIndex: nil)
        XCTAssertEqual(q.title, "繁花")
        XCTAssertEqual(q.season, 2)
        XCTAssertEqual(q.episode, 3)
        XCTAssertEqual(q.episodeToken, "S02E03")

        let fileStyle = SubtitleQueryBuilder.query(title: "Breaking.Bad.S01E05.720p", episodeLabel: nil, fallbackEpisodeIndex: nil)
        XCTAssertEqual(fileStyle.title, "Breaking Bad")
        XCTAssertEqual(fileStyle.season, 1)
        XCTAssertEqual(fileStyle.episode, 5)

        let fallback = SubtitleQueryBuilder.query(title: "某部剧", episodeLabel: "HD", fallbackEpisodeIndex: 8)
        XCTAssertEqual(fallback.episode, 8)

        let movie = SubtitleQueryBuilder.query(title: "流浪地球2", episodeLabel: "正片", fallbackEpisodeIndex: nil)
        XCTAssertNil(movie.episode)
        XCTAssertFalse(movie.isEpisode)
    }

    func testEpisodeMatching() {
        XCTAssertTrue(SubtitleQueryBuilder.episodeMatches("老大哥 第17季第26集/Big Brother US S17E26", season: 17, episode: 26))
        XCTAssertFalse(SubtitleQueryBuilder.episodeMatches("Big Brother US S17E26", season: 1, episode: 26))
        XCTAssertTrue(SubtitleQueryBuilder.episodeMatches("老友记 第1季第5集", season: nil, episode: 5))
        XCTAssertFalse(SubtitleQueryBuilder.episodeMatches("老友记 第2季第5集", season: nil, episode: 5))
        XCTAssertFalse(SubtitleQueryBuilder.episodeMatches("Friends.S01E06.srt", season: 1, episode: 5))
    }

    // MARK: Providers

    func testAssrtEntryParsingFlagsChineseAndEpisode() {
        let row: [String: Any] = [
            "id": 594897,
            "native_name": "绝命毒师 第1季第5集/Breaking Bad S01E05",
            "videoname": "breaking.bad.s01e05.720p",
            "subtype": "Subrip(srt)",
            "release_site": "人人影视YYeTs",
            "lang": ["langlist": ["langchs": true, "langeng": true] as [String: Any], "desc": "简 英"] as [String: Any]
        ]
        let query = SubtitleSearchQuery(title: "绝命毒师", season: 1, episode: 5)
        let parsed = AssrtSubtitleClient.parseSearchEntry(row, query: query)
        XCTAssertEqual(parsed?.remoteID, "594897")
        XCTAssertEqual(parsed?.isChinese, true)
        XCTAssertEqual(parsed?.matchesEpisode, true)
        XCTAssertEqual(parsed?.provider, .assrt)
    }

    func testAssrtPicksEpisodeAndSimplifiedChineseFileInsidePack() {
        let names = [
            "Show.S01E04.chs.srt",
            "Show.S01E05.eng.srt",
            "Show.S01E05.chs.srt",
            "Show.S01E05.cht.ass"
        ]
        let query = SubtitleSearchQuery(title: "Show", season: 1, episode: 5)
        XCTAssertEqual(AssrtSubtitleClient.pickBestFile(names, query: query), "Show.S01E05.chs.srt")
    }

    func testOpenSubtitlesParsing() {
        let json = """
        {"data":[
          {"id":"1","attributes":{"language":"en","download_count":12000,"release":"Show.S01E05.WEB",
            "feature_details":{"title":"Show","season_number":1,"episode_number":5},
            "files":[{"file_id":111,"file_name":"Show.S01E05.srt"}]}},
          {"id":"2","attributes":{"language":"zh-cn","download_count":300,"release":"Show.S01E05",
            "feature_details":{"title":"Show","season_number":1,"episode_number":5},
            "files":[{"file_id":222,"file_name":"Show.S01E05.chs.srt"}]}}
        ]}
        """
        let results = OpenSubtitlesClient.parseSearch(data: Data(json.utf8), query: SubtitleSearchQuery(title: "Show", season: 1, episode: 5))
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(results[1].isChinese, true)
        XCTAssertEqual(results[1].remoteID, "222")
        let best = OnlineSubtitleService.pickBest(results, query: SubtitleSearchQuery(title: "Show", season: 1, episode: 5))
        XCTAssertEqual(best.first?.remoteID, "222", "Chinese subtitle must win over a more popular English one")
    }

    func testOpenSubtitlesLanguageNormalization() {
        XCTAssertEqual(SubtitleServiceSettings.normalizeLanguages("ZH-CN, en，ze zh-tw,en"), "en,ze,zh-cn,zh-tw")
        XCTAssertEqual(SubtitleServiceSettings.normalizeLanguages("  "), "en,ze,zh-cn,zh-tw")
    }

    // MARK: Decoding & language

    func testGB18030SubtitleDecoding() {
        let srt = "1\n00:00:01,000 --> 00:00:02,000\n你好，世界\n"
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        ))
        guard let data = srt.data(using: gb) else {
            return XCTFail("GB18030 encoding unavailable")
        }
        XCTAssertEqual(SubtitleTextDecoder.decode(data), srt)
        let cues = ExternalSubtitleParser.parse(SubtitleTextDecoder.decode(data))
        XCTAssertEqual(cues.first?.text, "你好，世界")
    }

    func testLanguageGuess() {
        func cues(_ texts: [String]) -> [ExternalSubtitleCue] {
            texts.enumerated().map { ExternalSubtitleCue(startTime: Double($0.offset), endTime: Double($0.offset) + 1, text: $0.element) }
        }
        XCTAssertEqual(SubtitleLanguageGuess.guess(cues(["I don't know what you mean.", "It is the end of the road."])), "en")
        XCTAssertEqual(SubtitleLanguageGuess.guess(cues(["你在说什么？", "我们走吧。"])), "zh")
        XCTAssertEqual(SubtitleLanguageGuess.guess(cues(["何を言っているの？", "行きましょう。"])), "ja")
        XCTAssertEqual(SubtitleLanguageGuess.guess(cues(["뭐라고 했어?", "가자."])), "ko")
        XCTAssertEqual(SubtitleLanguageGuess.guess(cues(["我们走吧 Let's go", "你好 Hello"])), "zh")
    }

    // MARK: Translation

    func testTranslationOrderStartsAtPlayheadAndCoversEverything() {
        let order = ExternalSubtitleManager.translationOrder(count: 100, batchSize: 30, startIndex: 40)
        XCTAssertEqual(order.first, 40..<70)
        let covered = order.flatMap { Array($0) }
        XCTAssertEqual(covered.count, 100)
        XCTAssertEqual(Set(covered).count, 100)
    }

    func testLLMNumberedLineParsingAndEndpoint() {
        let parsed = LLMSubtitleTranslator.parseNumberedLines("1|你好\n2｜再见\n无关内容\n3| \n9|越界", expectedCount: 3)
        XCTAssertEqual(parsed, ["你好", "再见", nil])
        XCTAssertEqual(LLMSubtitleTranslator.endpointURL(from: "https://api.deepseek.com/v1/")?.absoluteString,
                       "https://api.deepseek.com/v1/chat/completions")
        XCTAssertEqual(LLMSubtitleTranslator.endpointURL(from: "")?.absoluteString,
                       "https://api.deepseek.com/v1/chat/completions")
        XCTAssertEqual(LLMSubtitleTranslator.endpointURL(from: "localhost:11434/v1/chat/completions")?.absoluteString,
                       "https://localhost:11434/v1/chat/completions")
    }

    @MainActor
    func testBilingualDisplayAfterTranslation() async {
        struct FakeTranslator: SubtitleLineTranslator {
            let engineName = "测试"
            let preferredBatchSize = 1
            func translate(_ lines: [String], sourceLanguage: String?, context: String?) async throws -> [String?] {
                lines.map { "译:\($0)" }
            }
        }
        let manager = ExternalSubtitleManager()
        let srt = """
        1
        00:00:01,000 --> 00:00:03,000
        Hello there

        2
        00:00:04,000 --> 00:00:06,000
        Good night
        """
        XCTAssertEqual(manager.loadFromString(srt, trackName: "test.srt"), 2)
        XCTAssertTrue(manager.isForeignLanguage)
        manager.displayMode = .bilingual
        XCTAssertEqual(manager.displayLines(at: 2)?.primary, "Hello there")

        await manager.runTranslation(with: FakeTranslator(), context: nil)
        XCTAssertEqual(manager.translatedCount, 2)
        XCTAssertEqual(manager.displayLines(at: 2), SubtitleDisplayLines(primary: "译:Hello there", secondary: "Hello there"))

        manager.displayMode = .translated
        XCTAssertEqual(manager.subtitleText(at: 5), "译:Good night")
        manager.displayMode = .original
        XCTAssertEqual(manager.subtitleText(at: 5), "Good night")
    }

    @MainActor
    func testBindDropsSubtitleOfAnotherEpisode() {
        let manager = ExternalSubtitleManager()
        manager.loadFromString("1\n00:00:01,000 --> 00:00:02,000\nHi\n", trackName: "a.srt", source: .online, mediaKey: "show#E1", showKey: "show")
        XCTAssertFalse(manager.bind(mediaKey: "show#E1", showKey: "show").cleared)
        let result = manager.bind(mediaKey: "show#E2", showKey: "show")
        XCTAssertTrue(result.cleared)
        XCTAssertTrue(result.sameShow)
        XCTAssertEqual(result.previousSource, .online)
        XCTAssertFalse(manager.hasSubtitle)

        // Inline-loaded subtitles (no key) are adopted by the next player instead of being dropped.
        manager.loadFromString("1\n00:00:01,000 --> 00:00:02,000\nHi\n", trackName: "b.srt")
        XCTAssertFalse(manager.bind(mediaKey: "other#E1", showKey: "other").cleared)
        XCTAssertTrue(manager.hasSubtitle)
    }
}

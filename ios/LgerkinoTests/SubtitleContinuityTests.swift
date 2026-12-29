import XCTest
@testable import Lgerkino

final class SubtitleContinuityTests: XCTestCase {
    func testMixedSeparatorsVTTEntitiesAndExactTransition() {
        let text = "WEBVTT\n00:01.000 --> 00:02.000 align:start\n<i>A &amp; B</i><br/>C\n \t\n" +
            "00:02.000 --> 00:03.000\nDialogue: &lt;ok&gt;\n\nNOTE info\n00:04.000 --> 00:05.000\nignored"
        let cues = ExternalSubtitleParser.parse(text)
        XCTAssertEqual(cues.map(\.text), ["A & B\nC", "Dialogue: <ok>"])
        XCTAssertEqual(ExternalSubtitleParser.activeText(in: cues, at: 2), "Dialogue: <ok>")
        XCTAssertNil(ExternalSubtitleParser.activeText(in: cues, at: 3))
    }

    func testMissingBlankLineAndInvalidRanges() {
        let text = "1\n00:00:01,000 --> 00:00:02,000\nOne\n2\n00:00:02,000 --> 00:00:03,000\nTwo\n" +
            "00:00:05,000 --> 00:00:04,000\nInvalid"
        XCTAssertEqual(ExternalSubtitleParser.parse(text).map(\.text), ["One", "Two"])
        for invalid in ["00:00:nan", "00:-1", "00::02", "01:61:00", "00:60.0"] {
            XCTAssertNil(ExternalSubtitleParser.parseTimestamp(invalid))
        }
    }

    func testPositiveOffsetMeansEarlier() {
        var style = ExternalSubtitleStyle()
        let cues = [ExternalSubtitleCue(startTime: 3, endTime: 4, text: "cue")]
        for _ in 0..<5 { style.shift(by: 0.1) }
        XCTAssertEqual(style.synchronizationLabel, "提前 0.5 秒")
        XCTAssertEqual(ExternalSubtitleParser.activeText(in: cues, at: 2.5, offset: style.timeOffsetSeconds), "cue")
        style.shift(by: -1)
        XCTAssertEqual(style.synchronizationLabel, "延后 0.5 秒")
        XCTAssertNil(ExternalSubtitleParser.activeText(in: cues, at: 3, offset: style.timeOffsetSeconds))
        XCTAssertEqual(ExternalSubtitleParser.activeText(in: cues, at: 3.5, offset: style.timeOffsetSeconds), "cue")
    }

    @MainActor
    func testLongCueSurvivesDenseSpeechAndBackwardInsertion() {
        let manager = ExternalSubtitleManager()
        let previous = manager.style
        defer { manager.style = previous }
        manager.style.timeOffsetSeconds = 0
        let track = manager.beginGeneratedTrack(name: "test", languageHint: "en", mediaKey: "a", showKey: "s")
        let short = (1...20).map { ExternalSubtitleCue(startTime: Double($0), endTime: Double($0 + 1), text: String($0)) }
        manager.appendGeneratedCues(short, trackID: track)
        manager.appendGeneratedCues([ExternalSubtitleCue(startTime: 0, endTime: 30, text: "Sign")], trackID: track)
        XCTAssertEqual(manager.subtitleText(at: 19), "Sign\n19")
        XCTAssertEqual(manager.subtitleText(at: 24), "Sign")
        XCTAssertNil(manager.subtitleText(at: 30))
    }

    @MainActor
    func testLateDownloadCannotReplaceManualTrackOrAnotherPart() async throws {
        let manager = ExternalSubtitleManager()
        let a = SubtitleQueryBuilder.bilibiliKeys(aid: 12, cid: 1)
        let b = SubtitleQueryBuilder.bilibiliKeys(aid: 12, cid: 2)
        manager.bind(mediaKey: a.media, showKey: a.show)
        let stale = manager.beginLoad()
        let selected = manager.beginLoad()
        let data = Data("00:00.000 --> 00:05.000\ncorrect".utf8)
        let count = try await manager.install(data, name: "selected", source: .local, mediaKey: a.media,
                                              showKey: a.show, requestID: selected)
        XCTAssertEqual(count, 1)
        do {
            _ = try await manager.install(data, name: "old", source: .online, mediaKey: a.media,
                                          showKey: a.show, requestID: stale)
            XCTFail("A superseded load should be rejected")
        } catch is CancellationError {}
        XCTAssertEqual(manager.activeTrackName, "selected")
        XCTAssertFalse(manager.bind(mediaKey: a.media, showKey: a.show).cleared)
        let pending = manager.beginLoad()
        XCTAssertTrue(manager.bind(mediaKey: b.media, showKey: b.show).cleared)
        XCTAssertFalse(manager.acceptsLoad(pending, mediaKey: a.media))
        XCTAssertFalse(manager.hasSubtitle)
    }

    @MainActor
    func testExpiredAppleRequestCannotTranslateNextTrack() async {
        struct Obsolete: SubtitleLineTranslator {
            let engineName = "Test"
            let preferredBatchSize = 2
            func translate(_ lines: [String], sourceLanguage: String?, context: String?) async throws -> [String?] {
                XCTFail("An obsolete request ran")
                return []
            }
        }
        let manager = ExternalSubtitleManager()
        let mode = manager.displayMode
        defer { manager.displayMode = mode }
        let host = UUID()
        manager.registerTranslationHost(host)
        manager.loadFromString("00:00 --> 00:04\nfirst", trackName: "first")
        manager.requestAppleTranslation()
        let request = manager.appleTranslationRequest?.id
        XCTAssertNotNil(request)
        manager.loadFromString("00:00 --> 00:04\nsecond", trackName: "second")
        await manager.runAppleTranslation(with: Obsolete(), requestID: request, hostID: host)
        XCTAssertEqual(manager.translationState, .idle)
        XCTAssertEqual(manager.translatedCount, 0)
    }

    @MainActor
    func testPartialTranslationRetainsUntranslatedDialogue() async {
        struct Partial: SubtitleLineTranslator {
            let engineName = "Test"
            let preferredBatchSize = 2
            func translate(_ lines: [String], sourceLanguage: String?, context: String?) async throws -> [String?] {
                ["甲", nil]
            }
        }
        let manager = ExternalSubtitleManager()
        let previous = manager.style
        let mode = manager.displayMode
        defer { manager.style = previous; manager.displayMode = mode }
        manager.style.timeOffsetSeconds = 0
        manager.displayMode = .translated
        manager.loadFromString("00:01 --> 00:04\nA\n\n00:02 --> 00:05\nB", trackName: "file")
        await manager.runTranslation(with: Partial(), context: nil)
        XCTAssertEqual(manager.subtitleText(at: 3), "甲\nB")
    }
}

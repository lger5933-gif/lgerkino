import XCTest
@testable import Lgerkino

final class Phase19SpeechSubtitleTests: XCTestCase {

    // MARK: Line building

    func testEnglishWordsGroupIntoLinesOnPauses() {
        let words = [
            SpeechTimedWord(text: "Where", start: 0.0, end: 0.3),
            SpeechTimedWord(text: "are", start: 0.35, end: 0.5),
            SpeechTimedWord(text: "you", start: 0.55, end: 0.7),
            SpeechTimedWord(text: "going?", start: 0.75, end: 1.1),
            SpeechTimedWord(text: "Home", start: 2.5, end: 2.8),
            SpeechTimedWord(text: ".", start: 2.8, end: 2.85)
        ]
        let lines = SpeechCueBuilder.lines(from: words)
        XCTAssertEqual(lines.map(\.text), ["Where are you going?", "Home."])
        XCTAssertEqual(lines[0].start, 0.0, accuracy: 0.001)
        XCTAssertEqual(lines[1].start, 2.5, accuracy: 0.001)
    }

    func testChineseWordsJoinWithoutSpacesAndRespectLength() {
        var words: [SpeechTimedWord] = []
        for i in 0 ..< 30 {
            words.append(SpeechTimedWord(text: "好", start: Double(i) * 0.15, end: Double(i) * 0.15 + 0.1))
        }
        let lines = SpeechCueBuilder.lines(from: words)
        XCTAssertGreaterThanOrEqual(lines.count, 2)
        XCTAssertFalse(lines[0].text.contains(" "))
        XCTAssertLessThanOrEqual(lines[0].text.count, 18)
    }

    func testDistributeSplitsUntimedText() {
        let parts = SpeechCueBuilder.distribute(text: "我们走吧。现在就走！", from: 10, to: 14)
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(parts.first?.start ?? 0, 10, accuracy: 0.001)
        XCTAssertEqual(parts.last?.end ?? 0, 14, accuracy: 0.001)
    }

    // MARK: Audio helpers

    func testSplitIndexPrefersSilence() {
        let rate = 1000.0
        var samples = [Float](repeating: 0.5, count: 10_000)
        for i in 7_000 ..< 7_400 { samples[i] = 0 }
        let cut = SpeechAudioMath.splitIndex(samples, sampleRate: rate, minSeconds: 6)
        XCTAssertTrue((7_000 ... 7_400).contains(cut), "cut \(cut) should fall inside the silent gap")
        XCTAssertEqual(SpeechAudioMath.splitIndex([Float](repeating: 0.5, count: 100), sampleRate: rate, minSeconds: 6), 100)
    }

    func testWAVHeader() {
        let wav = SpeechWAVEncoder.encode(samples: [0, 1, -1, 0.5], sampleRate: 16000)
        XCTAssertEqual(wav.count, 44 + 8)
        XCTAssertEqual(String(decoding: wav.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: wav[8 ..< 12], as: UTF8.self), "WAVE")
        XCTAssertEqual(String(decoding: wav[36 ..< 40], as: UTF8.self), "data")
    }

    func testCoverageMergeAndResume() {
        var coverage = SpeechCoverage()
        coverage.add(0, 24)
        coverage.add(24.2, 48)
        coverage.add(100, 120)
        XCTAssertEqual(coverage.ranges.count, 2)
        XCTAssertTrue(coverage.covers(10, 40))
        XCTAssertFalse(coverage.covers(40, 60))
        XCTAssertEqual(coverage.resumePoint(for: 30), 48, accuracy: 0.001)
        XCTAssertEqual(coverage.resumePoint(for: 70), 69, accuracy: 0.001)
        XCTAssertEqual(coverage.resumePoint(for: 0.5), 48, accuracy: 0.001)
    }

    // MARK: Whisper

    func testWhisperParsingFiltersHallucinationsAndSilence() throws {
        let json = """
        {"text":"...","segments":[
          {"start":0.0,"end":2.4,"text":" I told you already.","no_speech_prob":0.01,"avg_logprob":-0.2,"compression_ratio":1.2},
          {"start":2.6,"end":5.0,"text":" Thanks for watching!","no_speech_prob":0.2,"avg_logprob":-0.4,"compression_ratio":1.1},
          {"start":5.0,"end":9.0,"text":" hmm","no_speech_prob":0.9,"avg_logprob":-1.5,"compression_ratio":1.0},
          {"start":9.0,"end":12.0,"text":"字幕由Amara.org社区提供","no_speech_prob":0.1,"avg_logprob":-0.3,"compression_ratio":1.0}
        ]}
        """
        let lines = try WhisperChunkTranscriber.parse(data: Data(json.utf8), chunkDuration: 28)
        XCTAssertEqual(lines, [SpeechTimedText(start: 0, end: 2.4, text: "I told you already.")])
    }

    func testWhisperPlainTextFallbackAndEndpoint() throws {
        let lines = try WhisperChunkTranscriber.parse(data: Data(#"{"text":"你好啊。再见了。"}"#.utf8), chunkDuration: 10)
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(WhisperChunkTranscriber.endpointURL(from: "https://api.groq.com/openai/v1/")?.absoluteString,
                       "https://api.groq.com/openai/v1/audio/transcriptions")
        XCTAssertEqual(SpeechLanguageOption.whisperCode(for: "ja-JP", model: "whisper-1"), "ja")
        XCTAssertEqual(SpeechLanguageOption.whisperCode(for: "zh-HK", model: "whisper-large-v3"), "yue")
        XCTAssertNil(SpeechLanguageOption.whisperCode(for: "auto", model: "whisper-1"))
        XCTAssertEqual(SpeechLanguageOption.subtitleCode(for: "ko-KR"), "ko")
    }

    // MARK: Generated track

    @MainActor
    func testGeneratedTrackAppendDedupesAndMergesOutOfOrder() {
        let manager = ExternalSubtitleManager()
        let track = manager.beginGeneratedTrack(name: "AI", languageHint: "en", mediaKey: "show#E1", showKey: "show")
        XCTAssertEqual(manager.sourceKind, .speech)
        XCTAssertTrue(manager.isForeignLanguage == false, "no cues yet")

        XCTAssertEqual(manager.appendGeneratedCues([
            ExternalSubtitleCue(startTime: 30, endTime: 32, text: "Later line"),
            ExternalSubtitleCue(startTime: 34, endTime: 36, text: "Another")
        ], trackID: track), 2)
        // Duplicate is ignored
        XCTAssertEqual(manager.appendGeneratedCues([ExternalSubtitleCue(startTime: 30.1, endTime: 32, text: "Later line")], trackID: track), 0)
        // Earlier cue (user seeked back) is merged in order
        XCTAssertEqual(manager.appendGeneratedCues([ExternalSubtitleCue(startTime: 5, endTime: 7, text: "Early")], trackID: track), 1)
        XCTAssertEqual(manager.cues.map(\.text), ["Early", "Later line", "Another"])
        XCTAssertEqual(manager.translatedTexts.count, 3)
        XCTAssertTrue(manager.isForeignLanguage)
        XCTAssertEqual(manager.subtitleText(at: 6), "Early")

        // A stale producer cannot write into a newer track
        manager.clear()
        XCTAssertEqual(manager.appendGeneratedCues([ExternalSubtitleCue(startTime: 1, endTime: 2, text: "x")], trackID: track), 0)
        XCTAssertFalse(manager.hasSubtitle)
    }

    func testSpeechFormatOptionsPreservesCloudHeadersAndMPDWhitelist() {
        let cloudRequest = PlaybackMediaRequest(
            title: "Cloud Movie",
            url: URL(string: "https://cdn.quark.cn/video/sample.mp4")!,
            headers: [
                "User-Agent": "CustomUA/1.0",
                "Cookie": "sid=abc123",
                "Referer": "https://pan.quark.cn/"
            ]
        )
        let cloudOpts = PlayerCoordinator.speechFormatOptions(for: cloudRequest)
        XCTAssertEqual(cloudOpts["user_agent"] as? String, "CustomUA/1.0")
        let headers = cloudOpts["headers"] as? String ?? ""
        XCTAssertTrue(headers.contains("Cookie: sid=abc123\r\n"))
        XCTAssertTrue(headers.contains("Referer: https://pan.quark.cn/\r\n"))
        XCTAssertEqual(cloudOpts["seekable"] as? Int, 1)

        let loopbackRequest = PlaybackMediaRequest(
            title: "Loopback",
            url: URL(string: "http://127.0.0.1:18080/cloud/1")!,
            headers: ["Cookie": "should-not-forward"]
        )
        let loopbackOpts = PlayerCoordinator.speechFormatOptions(for: loopbackRequest)
        XCTAssertNil(loopbackOpts["headers"])

        let mpdRequest = PlaybackMediaRequest(
            title: "Bili DASH",
            url: URL(fileURLWithPath: "/tmp/stream.mpd")
        )
        let mpdOpts = PlayerCoordinator.speechFormatOptions(for: mpdRequest)
        XCTAssertEqual(mpdOpts["allowed_extensions"] as? String, "ALL")
        XCTAssertNotNil(mpdOpts["protocol_whitelist"] as? String)
    }

    @MainActor
    func testAppleSourceLanguageCodeSupportsEuropeanAndSEA() {
        let manager = ExternalSubtitleManager()
        _ = manager.beginGeneratedTrack(name: "AI · 法语", languageHint: "fr", mediaKey: "m1", showKey: "s1")
        XCTAssertEqual(manager.appleSourceLanguageCode, "fr")
        _ = manager.beginGeneratedTrack(name: "AI · 越南语", languageHint: "vi", mediaKey: "m2", showKey: "s2")
        XCTAssertEqual(manager.appleSourceLanguageCode, "vi")
    }
}

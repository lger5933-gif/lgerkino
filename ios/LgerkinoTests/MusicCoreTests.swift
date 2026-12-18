import XCTest
@testable import Lgerkino

final class MusicCoreTests: XCTestCase {
    func testYRCLyricsParseAndBinarySearch() {
        let yrc = """
        [1000,3000](1000,1000,0)一群(2000,1000,0)嗜血的(3000,1000,0)蚂蚁
        [5000,2500](5000,1200,0)我面无表情(6200,1300,0)看孤独的风景
        """
        let tlyric = """
        [00:05.00]Expressionless, watching a lonely view
        """
        let doc = MusicLyricDocument.parse(yrc: yrc, lrc: nil, tlyric: tlyric)
        XCTAssertTrue(doc.hasWordTiming)
        XCTAssertTrue(doc.hasTranslation)
        XCTAssertEqual(doc.lines.count, 2)
        XCTAssertEqual(doc.lines[0].words.count, 3)
        XCTAssertEqual(doc.lines[1].text, "我面无表情看孤独的风景")
        XCTAssertEqual(doc.lines[1].translation, "Expressionless, watching a lonely view")
        XCTAssertEqual(doc.activeLineIndex(at: 0.2), nil)
        XCTAssertEqual(doc.activeLineIndex(at: 1.5), 0)
        XCTAssertEqual(doc.activeLineIndex(at: 5.8), 1)
    }

    func testLRCLyricsParseMultipleTimestamps() {
        let lrc = """
        [00:12.50][01:02.50]有时候 有时候
        [00:16.00]我会相信一切有尽头
        """
        let doc = MusicLyricDocument.parse(yrc: nil, lrc: lrc, tlyric: nil)
        XCTAssertFalse(doc.hasWordTiming)
        XCTAssertEqual(doc.lines.count, 3)
        XCTAssertEqual(doc.lines[0].startTime, 12.5, accuracy: 0.01)
        XCTAssertEqual(doc.lines[1].startTime, 16.0, accuracy: 0.01)
        XCTAssertEqual(doc.lines[2].startTime, 62.5, accuracy: 0.01)
    }

    func testNeteaseHelpersAndEAPIEncryption() {
        XCTAssertEqual(NeteaseMusicClient.parsePlaylistID(from: "https://music.163.com/#/playlist?id=3778678"), "3778678")
        XCTAssertEqual(NeteaseMusicClient.parsePlaylistID(from: "19723756"), "19723756")
        XCTAssertEqual(NeteaseMusicClient.extractMusicU(from: "os=iOS; MUSIC_U=abcdef1234567890abcdef; __csrf=xyz"), "abcdef1234567890abcdef")

        let hex = NeteaseMusicClient.encryptEAPI(apiPath: "/api/login/qrcode/unikey", payloadJSON: "{\"type\":1}")
        XCTAssertNotNil(hex)
        XCTAssertEqual((hex?.count ?? 0) % 32, 0)
    }

    func testAppleMusicRSSParsingAndSourceMatching() {
        let rssJSON = """
        {"feed":{"results":[{"id":"123","name":"夜曲","artistName":"周杰伦","artworkUrl100":"https://is1-ssl.mzstatic.com/image/thumb/100x100bb.jpg"}]}}
        """.data(using: .utf8)!
        let songs = AppleMusicCatalogClient.parseRSSTopSongs(data: rssJSON)
        XCTAssertEqual(songs.count, 1)
        XCTAssertEqual(songs[0].title, "夜曲")
        XCTAssertEqual(songs[0].artworkURL, "https://is1-ssl.mzstatic.com/image/thumb/600x600bb.jpg")

        let target = MusicTrack(sourceKind: .appleMusic, sourceID: "1", title: "晴天", artists: ["周杰伦"], duration: 269)
        let candidates = [
            MusicTrack(sourceKind: .netease, sourceID: "10", title: "晴天 (Live)", artists: ["翻唱歌手"], duration: 200),
            MusicTrack(sourceKind: .netease, sourceID: "20", title: "晴天", artists: ["周杰伦"], duration: 269)
        ]
        let best = MusicSourceRouter.pickBestMatch(for: target, in: candidates)
        XCTAssertEqual(best?.sourceID, "20")
    }

    func testLegacyPureBlackAppearanceMigratesToFollowApp() throws {
        let legacyJSON = "\"pureBlack\"".data(using: .utf8)!
        let decoded = try JSONDecoder().decode(MusicAppearanceMode.self, from: legacyJSON)
        XCTAssertEqual(decoded, .followApp)
        XCTAssertEqual(MusicCustomizationConfig.default.appearanceMode, .followApp)
    }

    func testMatcherRejectsPianoCoversAndMatchesJayChouAcrossScripts() {
        let target = MusicTrack(sourceKind: .appleMusic, sourceID: "1", title: "告白气球", artists: ["周杰伦"], duration: 215)
        let badOnly = [
            MusicTrack(sourceKind: .netease, sourceID: "p1", title: "告白气球 (钢琴版)", artists: ["周杰伦"], duration: 215),
            MusicTrack(sourceKind: .netease, sourceID: "c1", title: "告白气球 (原唱 周杰伦)", artists: ["RyaVocal"], duration: 215),
            MusicTrack(sourceKind: .netease, sourceID: "c2", title: "告白气球", artists: ["舟子"], duration: 215),
            MusicTrack(sourceKind: .netease, sourceID: "dj1", title: "告白气球 (DJ版)", artists: ["周杰伦"], duration: 215)
        ]
        XCTAssertNil(MusicSourceRouter.pickBestMatch(for: target, in: badOnly))

        let withJooxAndLive = badOnly + [
            MusicTrack(sourceKind: .plugin, sourceID: "live1", pluginID: BuiltinMusicSourceKind.gdJoox.pluginID, title: "告白氣球 (Live)", artists: ["周杰倫"], duration: 220),
            MusicTrack(sourceKind: .plugin, sourceID: "studio1", pluginID: BuiltinMusicSourceKind.gdJoox.pluginID, title: "告白氣球", artists: ["周杰倫"], album: "周杰倫的床邊故事", duration: 215)
        ]
        let picked = MusicSourceRouter.pickBestMatch(for: target, in: withJooxAndLive)
        XCTAssertEqual(picked?.sourceID, "studio1")

        let filtered = MusicSourceRouter.filterAndRankCandidates(for: target, in: withJooxAndLive)
        XCTAssertEqual(filtered.first?.sourceID, "studio1")
        XCTAssertFalse(filtered.contains(where: { $0.sourceID == "p1" || $0.sourceID == "c1" || $0.sourceID == "c2" || $0.sourceID == "dj1" }))
    }

    func testBilibiliMatcherRejectsTutorialsAndMedleys() {
        let target = MusicTrack(sourceKind: .appleMusic, sourceID: "2", title: "晴天", artists: ["周杰伦"], duration: 269)
        let biliID = BuiltinMusicSourceKind.bilibiliAudio.pluginID
        let candidates = [
            MusicTrack(sourceKind: .plugin, sourceID: "BV_TUT", pluginID: biliID, title: "《晴天》周杰伦-钢琴教程（4/5级）", artists: ["梦露piano"], duration: 265),
            MusicTrack(sourceKind: .plugin, sourceID: "BV_MIX", pluginID: biliID, title: "【无损音质】周杰伦歌曲精选100首 晴天", artists: ["合集"], duration: 25000),
            MusicTrack(sourceKind: .plugin, sourceID: "BV_OK", pluginID: biliID, title: "【Hi-Res无损音质】｜《晴天》- 周杰伦", artists: ["VV音乐局"], duration: 270)
        ]
        let best = MusicSourceRouter.pickBestMatch(for: target, in: candidates)
        XCTAssertEqual(best?.sourceID, "BV_OK")
    }

    func testPluginNameExtractionAndAsyncMusicFreeExecution() async {
        let paddedPrefix = String(repeating: "// pad\n", count: 800)
        let jsScript = """
        \(paddedPrefix)
        module.exports = {
            platform: "小秋测试源",
            async search(query, page, type) {
                return Promise.resolve({
                    data: [{ id: "m1", songmid: "mid_999", title: "晴天", artist: "周杰伦", album: "叶惠美" }]
                });
            },
            async getMediaSource(musicItem, quality) {
                return Promise.resolve({
                    url: "https://example.com/audio/" + musicItem.songmid + "_" + quality + ".mp3"
                });
            }
        };
        """
        let record = MusicPluginRuntime.makeRecord(from: jsScript)
        XCTAssertEqual(record.name, "小秋测试源")
        XCTAssertFalse(record.isLXFormat)

        let runtime = MusicPluginRuntime()
        let tracks = await runtime.search(keyword: "晴天", plugin: record)
        XCTAssertEqual(tracks.count, 1)
        XCTAssertEqual(tracks.first?.title, "晴天")
        XCTAssertNotNil(tracks.first?.pluginExtraJSON)

        if let first = tracks.first {
            let resolved = await runtime.resolveMediaURL(track: first, quality: .lossless, plugin: record)
            XCTAssertEqual(resolved?.url.absoluteString, "https://example.com/audio/mid_999_super.mp3")
        }
    }

    @MainActor
    func testStoreBuiltinSeedingRenameToggleDeleteAndRestore() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("MusicStoreTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = MusicStore(baseDirectory: tempDir)
        XCTAssertEqual(store.plugins.count, BuiltinMusicSourceKind.allCases.count)
        XCTAssertEqual(store.missingBuiltinPluginCount, 0)

        let jooxID = BuiltinMusicSourceKind.gdJoox.pluginID
        store.setPluginEnabled(id: jooxID, isEnabled: false)
        XCTAssertEqual(store.plugins.first(where: { $0.id == jooxID })?.isEnabled, false)

        store.renamePlugin(id: jooxID, newName: "我的无损源")
        XCTAssertEqual(store.plugins.first(where: { $0.id == jooxID })?.name, "我的无损源")

        store.deletePlugin(id: jooxID)
        XCTAssertNil(store.plugins.first(where: { $0.id == jooxID }))
        XCTAssertEqual(store.missingBuiltinPluginCount, 1)

        store.restoreBuiltinPlugins()
        XCTAssertNotNil(store.plugins.first(where: { $0.id == jooxID }))
        XCTAssertEqual(store.missingBuiltinPluginCount, 0)
    }

    func testLRCParserStripsWatermarksHandlesEntitiesAndSubstantialCheck() {
        let stubLRC = """
        [00:00.00]晴天 - 周杰伦
        [00:02.00]词：周杰伦
        """
        let stubDoc = MusicLyricDocument.parse(yrc: nil, lrc: stubLRC, tlyric: nil)
        XCTAssertFalse(stubDoc.isSubstantial)

        let fullLRC = """
        [offset:500]
        [00:01.00]It&apos;s sunny today
        [00:05:50]故事的小黄花
        [00:10.00]从出生那年就飘着
        [00:15.00]童年的荡秋千
        [00:20.00]随记忆一直晃到现在
        [999:00.00]***歌詞來自第三方***
        """
        let fullDoc = MusicLyricDocument.parse(yrc: nil, lrc: fullLRC, tlyric: nil)
        XCTAssertTrue(fullDoc.isSubstantial)
        XCTAssertEqual(fullDoc.lines.count, 5)
        XCTAssertEqual(fullDoc.lines[0].text, "It's sunny today")
        XCTAssertEqual(fullDoc.lines[0].startTime, 0.5, accuracy: 0.01)
        XCTAssertEqual(fullDoc.lines[1].startTime, 5.0, accuracy: 0.01)
    }

    @MainActor
    func testUnifiedRedHeartAcceptsAndDeletesAllSources() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("MusicFavTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = MusicStore(baseDirectory: tempDir)
        let jooxTrack = MusicTrack(sourceKind: .plugin, sourceID: "j1", pluginID: BuiltinMusicSourceKind.gdJoox.pluginID, title: "晴天", artists: ["周杰伦"])
        let appleTrack = MusicTrack(sourceKind: .appleMusic, sourceID: "a1", title: "七里香", artists: ["周杰伦"])
        let neteaseTrack = MusicTrack(sourceKind: .netease, sourceID: "n1", title: "夜曲", artists: ["周杰伦"])

        XCTAssertTrue(store.toggleFavorite(jooxTrack))
        XCTAssertTrue(store.toggleFavorite(appleTrack))
        XCTAssertTrue(store.toggleFavorite(neteaseTrack))
        XCTAssertEqual(store.favoriteTracks.count, 3)

        XCTAssertFalse(store.toggleFavorite(jooxTrack))
        XCTAssertEqual(store.favoriteTracks.count, 2)
        XCTAssertFalse(store.isFavorite(jooxTrack))
        XCTAssertTrue(store.isFavorite(appleTrack))
    }

    func testLRCLineProgressAndBilibiliOriginalSingerAllowance() {
        let lrc = """
        [00:10.00]第一句歌词
        [00:14.00]第二句歌词
        [00:20.00]第三句歌词
        """
        let doc = MusicLyricDocument.parse(yrc: nil, lrc: lrc, tlyric: nil)
        XCTAssertEqual(doc.lines.count, 3)
        XCTAssertEqual(doc.lines[0].duration, 4.0, accuracy: 0.01)
        XCTAssertEqual(doc.lineProgress(at: 0, time: 12.0), 0.5, accuracy: 0.01)
        XCTAssertEqual(doc.lineProgress(at: 0, time: 10.0), 0.0, accuracy: 0.01)

        let target = MusicTrack(sourceKind: .appleMusic, sourceID: "jay1", title: "晴天", artists: ["周杰伦"], duration: 269)
        let biliID = BuiltinMusicSourceKind.bilibiliAudio.pluginID
        let officialUpload = MusicTrack(sourceKind: .plugin, sourceID: "BV_ORIG", pluginID: biliID, title: "【周杰伦原唱】晴天 无损音质", artists: ["无损音乐馆"], duration: 269)
        let picked = MusicSourceRouter.pickBestMatch(for: target, in: [officialUpload])
        XCTAssertEqual(picked?.sourceID, "BV_ORIG")

        XCTAssertEqual(MusicCustomizationConfig.default.effectiveCrossfadeSeconds, 4.0, accuracy: 0.01)
        XCTAssertTrue(BuiltinMusicSourceKind.allCases.contains(.miguDirect))
    }

    @MainActor
    func testShuffleNextPreviewMatchesUpcomingNextIndex() {
        let coordinator = MusicPlayerCoordinator(keychain: KeychainStore(service: "com.lgerkino.test.\(UUID().uuidString)"))
        let tracks = (1...6).map { i in
            MusicTrack(sourceKind: .appleMusic, sourceID: "s\(i)", title: "Track \(i)", artists: ["周杰伦"])
        }
        coordinator.play(tracks: tracks, startingAt: 0)
        // Cycle into shuffle mode
        while coordinator.playbackMode != .shuffle {
            coordinator.cyclePlaybackMode()
        }
        let previewID = coordinator.nextPreviewTrack?.id
        let upcomingIdx = coordinator.upcomingNextIndex
        XCTAssertNotNil(previewID)
        XCTAssertNotNil(upcomingIdx)
        if let idx = upcomingIdx {
            XCTAssertEqual(tracks[idx].id, previewID)
            XCTAssertNotEqual(idx, coordinator.currentIndex)
        }
        coordinator.pause()
    }

    func testBilibiliMatcherAllowsDistinctiveLongTitleWithoutArtistAndPrefersArtistMatch() {
        let target = MusicTrack(
            sourceKind: .appleMusic,
            sourceID: "hu1",
            title: "Shut up My Moms Calling",
            artists: ["Hotel Ugly"],
            duration: 164
        )
        let biliID = BuiltinMusicSourceKind.bilibiliAudio.pluginID
        let noArtistInTitle = MusicTrack(
            sourceKind: .plugin,
            sourceID: "BV_NOART",
            pluginID: biliID,
            title: "“闭嘴，我妈来电话了” || R&B ||《Shut up My Moms Calling》",
            artists: ["某UP主"],
            duration: 163
        )
        let withArtistInTitle = MusicTrack(
            sourceKind: .plugin,
            sourceID: "BV_WITHART",
            pluginID: biliID,
            title: "【无损】Hotel Ugly - Shut up My Moms Calling",
            artists: ["音乐搬运"],
            duration: 164
        )
        let shortTarget = MusicTrack(sourceKind: .appleMusic, sourceID: "jay_short", title: "夜曲", artists: ["周杰伦"], duration: 226)
        let shortMissingArtist = MusicTrack(
            sourceKind: .plugin,
            sourceID: "BV_SHORT_WRONG",
            pluginID: biliID,
            title: "肖邦夜曲 Op.9 No.2",
            artists: ["古典频道"],
            duration: 240
        )

        // Long distinctive title matches even without artist name in uploader title
        XCTAssertEqual(MusicSourceRouter.pickBestMatch(for: target, in: [noArtistInTitle])?.sourceID, "BV_NOART")
        // When an artist-matched studio upload exists, it always ranks higher
        XCTAssertEqual(MusicSourceRouter.pickBestMatch(for: target, in: [noArtistInTitle, withArtistInTitle])?.sourceID, "BV_WITHART")
        // Short titles still strictly require artist match so unrelated videos are rejected
        XCTAssertNil(MusicSourceRouter.pickBestMatch(for: shortTarget, in: [shortMissingArtist]))
    }

    func testParseTotalSizeBytesAndCorruptAutoCacheEviction() throws {
        let url = URL(string: "https://example.com/audio.mp3")!
        let resp206 = HTTPURLResponse(
            url: url,
            statusCode: 206,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Range": "bytes 0-63/9076031", "Content-Length": "64"]
        )!
        XCTAssertEqual(MusicPluginRuntime.parseTotalSizeBytes(from: resp206), 9_076_031)

        let resp200Small = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Length": "185336"]
        )!
        XCTAssertEqual(MusicPluginRuntime.parseTotalSizeBytes(from: resp200Small), 185_336)
    }

    @MainActor
    func testAutoCacheEvictsTinyCorruptFile() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("MusicCorruptCacheTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = MusicStore(baseDirectory: tempDir)
        let track = MusicTrack(sourceKind: .appleMusic, sourceID: "corrupt_test_999", title: "夜曲", artists: ["周杰伦"])
        XCTAssertNil(store.localPlayableURL(for: track))
    }
}

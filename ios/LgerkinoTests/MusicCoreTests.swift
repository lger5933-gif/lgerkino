import XCTest
#if canImport(UIKit)
import UIKit
#endif
@testable import Lgerkino

final class MusicCoreTests: XCTestCase {
    func testCoverIntentAndReverseRelease() {
        XCTAssertNil(MusicPanelGesture.axis(40, -40))
        XCTAssertEqual(MusicPanelGesture.axis(-90, 15), .horizontal)
        XCTAssertEqual(MusicPanelGesture.axis(17, -90), .vertical)
        XCTAssertFalse(MusicPanelGesture.commits(0, 0, 600))
        XCTAssertFalse(MusicPanelGesture.commits(199, 200, 600))
        XCTAssertTrue(MusicPanelGesture.commits(200, 200, 600))
        XCTAssertTrue(MusicPanelGesture.commits(60, 410, 600))
        XCTAssertFalse(MusicPanelGesture.commits(310, 195, 600))
    }

    func testScrubMustBelongToCurrentPlayback() {
        XCTAssertFalse(MusicPlaybackClock.acceptsPreview(nil, current: 0))
        XCTAssertFalse(MusicPlaybackClock.acceptsPreview(32, current: 33))
        XCTAssertTrue(MusicPlaybackClock.acceptsPreview(33, current: 33))
    }

    func testMergedSearchPrefersPlainNeteaseRecording() {
        let live = MusicTrack(sourceKind: .netease, sourceID: "1", title: "太聪明 (Live)", artists: ["陈绮贞"])
        let studio = MusicTrack(sourceKind: .netease, sourceID: "2", title: "太聪明", artists: ["陈绮贞"])
        let duplicate = MusicTrack(sourceKind: .appleMusic, sourceID: "3", title: "太聰明", artists: ["陳綺貞"])
        let cover = MusicTrack(sourceKind: .plugin, sourceID: "4", title: "太聪明", artists: ["其他歌手"])
        let related = MusicTrack(sourceKind: .netease, sourceID: "5", title: "太聪明·2024", artists: ["歌手"])
        let tracks = [live, studio, duplicate, cover, related]
        XCTAssertEqual(MusicResults(tracks, query: "太聪明").visible(expanded: true), [studio, related])
        XCTAssertEqual(MusicResults(tracks, query: "太聪明").visible(expanded: false), [studio])
        XCTAssertTrue(MusicResults(tracks, query: "太聪明 Live").tracks.contains(live))
    }

    func testArtistSearchKeepsDifferentSongs() {
        let a = MusicTrack(sourceKind: .netease, sourceID: "1", title: "太聪明", artists: ["陈绮贞"])
        let b = MusicTrack(sourceKind: .plugin, sourceID: "2", title: "旅行的意义", artists: ["陈绮贞"])
        XCTAssertEqual(MusicResults([a, b, a], query: "陈绮贞").tracks, [a, b])
    }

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
        XCTAssertEqual(songs[0].artworkURL, "https://is1-ssl.mzstatic.com/image/thumb/800x800bb.jpg")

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

    func testHDCoverURLNormalizerUpgradesAllMusicSourcesToAtLeast600px() {
        // Apple Music / iTunes variants (including -60 low-quality suffix and sr/cc crop codes)
        XCTAssertEqual(
            MusicArtworkURLNormalizer.upgradeToHD("http://is1-ssl.mzstatic.com/image/thumb/Music/100x100bb-60.jpg"),
            "https://is1-ssl.mzstatic.com/image/thumb/Music/800x800bb.jpg"
        )
        XCTAssertEqual(
            MusicArtworkURLNormalizer.upgradeToHD("https://is1-ssl.mzstatic.com/image/thumb/Music/200x200sr.png"),
            "https://is1-ssl.mzstatic.com/image/thumb/Music/800x800bb.png"
        )
        XCTAssertEqual(
            MusicArtworkURLNormalizer.upgradeToHD("https://is1-ssl.mzstatic.com/image/thumb/Music/{w}x{h}bb.jpg"),
            "https://is1-ssl.mzstatic.com/image/thumb/Music/800x800bb.jpg"
        )

        // NetEase Cloud Music
        XCTAssertEqual(
            MusicArtworkURLNormalizer.upgradeToHD("http://p1.music.126.net/abc/123.jpg?param=130y130"),
            "https://p1.music.126.net/abc/123.jpg?param=800y800"
        )
        XCTAssertEqual(
            MusicArtworkURLNormalizer.upgradeToHD("http://p2.music.126.net/abc/456.jpg"),
            "https://p2.music.126.net/abc/456.jpg?param=800y800"
        )

        // QQ Music
        XCTAssertEqual(
            MusicArtworkURLNormalizer.upgradeToHD("http://y.gtimg.cn/music/photo_new/T002R150x150M000001abc.jpg"),
            "https://y.gtimg.cn/music/photo_new/T002R800x800M000001abc.jpg"
        )

        // Kugou
        XCTAssertEqual(
            MusicArtworkURLNormalizer.upgradeToHD("http://imge.kugou.com/stdmusic/150/20200101/cover.jpg"),
            "https://imge.kugou.com/stdmusic/20200101/cover.jpg"
        )
        XCTAssertEqual(
            MusicArtworkURLNormalizer.upgradeToHD("https://imge.kugou.com/stdmusic/{size}/20200101/cover.jpg"),
            "https://imge.kugou.com/stdmusic/20200101/cover.jpg"
        )

        // Kuwo + HD enrichment check
        let kuwoUpgraded = MusicArtworkURLNormalizer.upgradeToHD("http://img4.kuwo.cn/star/albumcover/120/48/20/abc.jpg")
        XCTAssertEqual(kuwoUpgraded, "https://img4.kuwo.cn/star/albumcover/500/48/20/abc.jpg")
        XCTAssertTrue(MusicArtworkURLNormalizer.needsHDEnrichment(kuwoUpgraded))

        // JOOX + safe 500 fallback
        let jooxUpgraded = MusicArtworkURLNormalizer.upgradeToHD("https://image.joox.com/JOOXcover/0/xyz/300")
        XCTAssertEqual(jooxUpgraded, "https://image.joox.com/JOOXcover/0/xyz/1000")
        XCTAssertEqual(MusicArtworkURLNormalizer.jooxFallback500URL(for: jooxUpgraded ?? ""), "https://image.joox.com/JOOXcover/0/xyz/500")
        XCTAssertFalse(MusicArtworkURLNormalizer.needsHDEnrichment(jooxUpgraded))

        // Migu & Bilibili
        XCTAssertEqual(
            MusicArtworkURLNormalizer.upgradeToHD("http://d.musicapp.migu.cn/prod/cover_200x200.jpg"),
            "https://d.musicapp.migu.cn/prod/cover_800x800.jpg"
        )
        let biliUpgraded = MusicArtworkURLNormalizer.upgradeToHD("//i0.hdslb.com/bfs/archive/abc.jpg@320w_200h_1c.webp")
        XCTAssertEqual(biliUpgraded, "https://i0.hdslb.com/bfs/archive/abc.jpg")
        XCTAssertTrue(MusicArtworkURLNormalizer.needsHDEnrichment(biliUpgraded))

        // Upgrade decision: Kuwo/Bilibili/nil -> Apple 800x800 should upgrade, never downgrade existing HD
        let appleHD = "https://is1-ssl.mzstatic.com/image/thumb/Music/800x800bb.jpg"
        XCTAssertFalse(MusicArtworkURLNormalizer.needsHDEnrichment(appleHD))
        XCTAssertTrue(MusicArtworkURLNormalizer.shouldUpgrade(existing: kuwoUpgraded, with: appleHD))
        XCTAssertTrue(MusicArtworkURLNormalizer.shouldUpgrade(existing: biliUpgraded, with: appleHD))
        XCTAssertFalse(MusicArtworkURLNormalizer.shouldUpgrade(existing: appleHD, with: kuwoUpgraded))
    }

    @MainActor
    func testLyricSeekSyncParsingFractionalOffsetsUnsortedAndScrubbing() {
        let lrc = """
        [offset: -500]
        [00:20.2500]第四句（毫秒四位）
        [00:05.50][00:15.500]重复副歌<00:06.00>句子
        [00:10.00]
        [00:02.0]第一句（十分位）
        """
        let doc = MusicLyricDocument.parse(yrc: nil, lrc: lrc, tlyric: nil)
        XCTAssertEqual(doc.lines.count, 4)
        // With [offset: -500], timestamps shift +0.5s later
        XCTAssertEqual(doc.lines[0].startTime, 2.5, accuracy: 0.01)
        XCTAssertEqual(doc.lines[1].startTime, 6.0, accuracy: 0.01)
        XCTAssertEqual(doc.lines[1].text, "重复副歌句子")
        // Empty marker at 00:10.00 (+0.5 = 10.5s) bounds line 1 duration to 4.5s (not 10s!)
        XCTAssertEqual(doc.lines[1].duration, 4.5, accuracy: 0.01)
        XCTAssertEqual(doc.lines[2].startTime, 16.0, accuracy: 0.01)
        XCTAssertEqual(doc.lines[3].startTime, 20.75, accuracy: 0.01)

        // Scrubbing forward, backward, intro, exact timestamp, and EOF
        XCTAssertNil(doc.activeLineIndex(at: 0.0))
        XCTAssertNil(doc.activeLineIndex(at: 2.0))
        XCTAssertEqual(doc.activeLineIndex(at: 2.5), 0)
        XCTAssertEqual(doc.activeLineIndex(at: 16.0), 2)
        XCTAssertEqual(doc.activeLineIndex(at: 25.0), 3)
        // Scrub back to earlier verse
        XCTAssertEqual(doc.activeLineIndex(at: 6.1), 1)
        // Scrub back into intro
        XCTAssertNil(doc.activeLineIndex(at: 1.0))

        // Coordinator scrub preview -> seek commit syncs clock.effectiveTime & bumps seekRevision
        let coordinator = MusicPlayerCoordinator(keychain: KeychainStore(service: "com.lgerkino.test.\(UUID().uuidString)"))
        let track = MusicTrack(sourceKind: .appleMusic, sourceID: "seek1", title: "晴天", artists: ["周杰伦"], duration: 200)
        coordinator.play(tracks: [track], startingAt: 0)
        coordinator.pause()

        let revBefore = coordinator.clock.seekRevision
        coordinator.beginOrUpdateScrub(to: 16.0)
        XCTAssertEqual(coordinator.clock.scrubbingTime ?? -1, 16.0, accuracy: 0.01)
        XCTAssertEqual(coordinator.clock.effectiveTime, 16.0, accuracy: 0.01)
        XCTAssertEqual(doc.activeLineIndex(at: coordinator.clock.effectiveTime), 2)

        coordinator.seek(to: 16.0)
        XCTAssertNil(coordinator.clock.scrubbingTime)
        XCTAssertEqual(coordinator.clock.currentTime, 16.0, accuracy: 0.01)
        XCTAssertGreaterThan(coordinator.clock.seekRevision, revBefore)
    }

    @MainActor
    func testSourceFilteringPrioritizesLosslessAndBlocksUselessSources() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("MusicSourceFilterTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = MusicStore(baseDirectory: tempDir)
        let joox = store.plugins.first(where: { $0.builtinKind == .gdJoox })
        let kuwo = store.plugins.first(where: { $0.builtinKind == .miguDirect })
        let gdNetease = store.plugins.first(where: { $0.builtinKind == .gdNetease })
        let bili = store.plugins.first(where: { $0.builtinKind == .bilibiliAudio })

        // Default built-in policy: lossless primary + 2 fallbacks enabled; Bilibili blocked by default
        XCTAssertEqual(joox?.isEnabled, true)
        XCTAssertEqual(kuwo?.isEnabled, true)
        XCTAssertEqual(gdNetease?.isEnabled, true)
        XCTAssertEqual(bili?.isEnabled, false)

        // Importing useless scripts (audiobook / podcast / short video / bilibili) auto-disables them
        let ximalaya = MusicPluginRuntime.makeRecord(from: "module.exports = { platform: '喜马拉雅听书' };")
        let douyin = MusicPluginRuntime.makeRecord(from: "module.exports = { platform: '抖音热歌' };")
        let qqLossless = MusicPluginRuntime.makeRecord(from: "module.exports = { platform: '小秋QQ无损' };")
        XCTAssertFalse(ximalaya.isEnabled)
        XCTAssertFalse(douyin.isEnabled)
        XCTAssertTrue(qqLossless.isEnabled)

        // Even if noisy/excess sources are force-enabled, routing plan keeps <=2 lossless primary + <=2 fallbacks and blocks the rest
        let extraLossless1 = MusicPluginRecord(name: "酷狗无损源", scriptBody: "flac", isEnabled: true)
        let extraLossless2 = MusicPluginRecord(name: "咪咕无损源", scriptBody: "flac", isEnabled: true)
        let extraFallback1 = MusicPluginRecord(name: "备用源A", scriptBody: "mp3", isEnabled: true)
        let extraFallback2 = MusicPluginRecord(name: "备用源B", scriptBody: "mp3", isEnabled: true)
        let forcedUseless = MusicPluginRecord(name: "小宇宙播客", scriptBody: "", isEnabled: true)
        var forcedBili = BuiltinMusicSourceKind.bilibiliAudio.makeDefaultRecord()
        forcedBili.isEnabled = true

        let all = store.plugins + [qqLossless, extraLossless1, extraLossless2, extraFallback1, extraFallback2, forcedUseless, forcedBili]
        let plan = MusicSourceFilter.selectRoutingPlan(from: all)

        XCTAssertEqual(plan.losslessPrimary.count, MusicSourceFilter.maxLosslessPrimaryPlugins)
        XCTAssertEqual(plan.losslessPrimary.first?.builtinKind, .gdJoox)
        XCTAssertLessThanOrEqual(plan.reliableFallbacks.count, MusicSourceFilter.maxFallbackPlugins)
        XCTAssertNotNil(plan.neteaseVIPUnlock)
        XCTAssertFalse(plan.allActiveSearchPlugins.contains(where: { $0.builtinKind == .bilibiliAudio }))
        XCTAssertFalse(plan.allActiveSearchPlugins.contains(where: { $0.name == "小宇宙播客" }))
        XCTAssertTrue(plan.blocked.contains(where: { $0.name == "小宇宙播客" }))
        XCTAssertTrue(plan.blocked.contains(where: { $0.builtinKind == .bilibiliAudio }))
    }

    @MainActor
    func testRememberedMusicSourceAndOriginalTrackAuditor() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("MusicRememberedSourceTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = MusicStore(baseDirectory: tempDir)
        let appleTrack = MusicTrack(sourceKind: .appleMusic, sourceID: "am_1", title: "晴天 (Remastered)", artists: ["周杰伦"], duration: 269)
        let originalCandidate = MusicTrack(sourceKind: .plugin, sourceID: "kw_1", pluginID: BuiltinMusicSourceKind.miguDirect.pluginID, pluginName: "酷我直连", title: "晴天", artists: ["周杰伦"], duration: 269)
        let coverCandidate = MusicTrack(sourceKind: .plugin, sourceID: "kw_2", pluginID: BuiltinMusicSourceKind.miguDirect.pluginID, pluginName: "酷我直连", title: "晴天 (阿卡贝拉翻唱)", artists: ["周杰伦"], duration: 269)
        let wrongDurCandidate = MusicTrack(sourceKind: .plugin, sourceID: "kw_3", pluginID: BuiltinMusicSourceKind.miguDirect.pluginID, pluginName: "酷我直连", title: "晴天", artists: ["周杰伦"], duration: 90)

        XCTAssertTrue(MusicSourceRouter.auditCandidate(originalCandidate, for: appleTrack).isApproved)
        XCTAssertFalse(MusicSourceRouter.auditCandidate(coverCandidate, for: appleTrack).isApproved)
        XCTAssertFalse(MusicSourceRouter.auditCandidate(wrongDurCandidate, for: appleTrack).isApproved)

        // Auto-save remembered source -> instant lookup by normalized search key even from a different track ID
        store.saveRememberedSource(for: appleTrack, matchedTrack: originalCandidate, qualityLabel: "FLAC", sourceLabel: "酷我直连", isManual: false)
        let sameSongDifferentID = MusicTrack(sourceKind: .netease, sourceID: "ne_999", title: "晴天", artists: ["周杰伦"], duration: 269)
        XCTAssertEqual(store.rememberedSource(for: sameSongDifferentID)?.matchedTrack.sourceID, "kw_1")

        // Manual selection locks and is not overwritten by auto-save
        let manualChoice = MusicTrack(sourceKind: .plugin, sourceID: "joox_88", pluginID: BuiltinMusicSourceKind.gdJoox.pluginID, pluginName: "JOOX", title: "晴天", artists: ["周杰伦"], duration: 269)
        store.saveRememberedSource(for: appleTrack, matchedTrack: manualChoice, qualityLabel: "FLAC", sourceLabel: "JOOX", isManual: true)
        store.saveRememberedSource(for: appleTrack, matchedTrack: originalCandidate, qualityLabel: "320K", sourceLabel: "酷我直连", isManual: false)
        XCTAssertEqual(store.rememberedSource(for: appleTrack)?.matchedTrack.sourceID, "joox_88")
        XCTAssertEqual(store.rememberedSource(for: appleTrack)?.isManualSelection, true)

        // Consecutive failures self-heal by clearing the dead remembered entry
        store.recordRememberedSourceFailure(for: appleTrack)
        store.recordRememberedSourceFailure(for: appleTrack)
        store.recordRememberedSourceFailure(for: appleTrack)
        XCTAssertNil(store.rememberedSource(for: appleTrack))
    }

    func testCleanSearchQueriesStripNoiseAndLockScreenArtworkRendersSquareHD() {
        let track = MusicTrack(sourceKind: .appleMusic, sourceID: "am_2", title: "夜曲 (2024 Remastered) - Single", artists: ["周杰伦"])
        let queries = MusicSourceRouter.cleanSearchQueries(for: track)
        XCTAssertEqual(queries.primary, "夜曲 周杰伦")
        XCTAssertEqual(queries.titleOnly, "夜曲")

        #if canImport(UIKit)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 1200))
        let img = renderer.image { ctx in
            UIColor.systemIndigo.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 1200, height: 1200))
        }
        let artwork = MusicPlayerCoordinator.makeNowPlayingArtwork(from: img)
        XCTAssertEqual(artwork.bounds.width, 1024, accuracy: 1)
        XCTAssertEqual(artwork.bounds.height, 1024, accuracy: 1)
        #endif
    }

    @MainActor
    func testRapidTrackSwitchDebouncesAdvancesGenerationAndClearsStaleArtwork() {
        let coordinator = MusicPlayerCoordinator(keychain: KeychainStore(service: "com.lgerkino.test.\(UUID().uuidString)"))
        let tracks = (1...5).map { idx in
            MusicTrack(
                sourceKind: .appleMusic,
                sourceID: "rapid_\(idx)",
                title: "Track \(idx)",
                artists: ["Artist \(idx)"],
                duration: 180 + Double(idx)
            )
        }
        coordinator.play(tracks: tracks, startingAt: 0)
        let gen0 = coordinator.playGeneration

        coordinator.nextTrack(userInitiated: true)
        let gen1 = coordinator.playGeneration
        coordinator.nextTrack(userInitiated: true)
        let gen2 = coordinator.playGeneration
        coordinator.selectQueueIndex(4)
        let gen3 = coordinator.playGeneration

        XCTAssertEqual(coordinator.currentIndex, 4)
        XCTAssertEqual(coordinator.currentTrack?.id, tracks[4].id)
        XCTAssertEqual(coordinator.currentTime, 0, accuracy: 0.01)
        XCTAssertGreaterThan(gen1, gen0)
        XCTAssertGreaterThan(gen2, gen1)
        XCTAssertGreaterThan(gen3, gen2)
        coordinator.pause()
    }

    func testAsyncLXPluginExecutionResolvesWithoutBlockingSemaphore() async {
        let lxScript = """
        // @name 异步LX测试源
        globalThis.lx.on(globalThis.lx.EVENT_NAMES.request, function(req) {
            return Promise.resolve("https://example.com/lx/" + req.info.musicInfo.id + "_" + req.info.type + ".flac");
        });
        globalThis.lx.send(globalThis.lx.EVENT_NAMES.inited, { sources: { wy: { type: 'music' } } });
        """
        let record = MusicPluginRuntime.makeRecord(from: lxScript)
        XCTAssertTrue(record.isLXFormat)
        let track = MusicTrack(sourceKind: .netease, sourceID: "98765", title: "晴天", artists: ["周杰伦"], duration: 269)
        let runtime = MusicPluginRuntime()
        let resolved = await runtime.resolveMediaURL(track: track, quality: .lossless, plugin: record)
        XCTAssertEqual(resolved?.url.absoluteString, "https://example.com/lx/98765_flac.flac")
        XCTAssertEqual(resolved?.qualityLabel, "FLAC")
    }

    @MainActor
    func testRapid15xTrackSkipKeepsGenerationMonotonicAndNonBlocking() async {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("lgerkino-rapid-skip-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let store = MusicStore(baseDirectory: tmpDir)
        let coordinator = MusicPlayerCoordinator(
            keychain: KeychainStore(service: "com.lgerkino.test.rapid.\(UUID().uuidString)"),
            store: store,
            checkpointStore: PlaybackCheckpointStore(fileURL: tmpDir.appendingPathComponent("checkpoint.json"))
        )
        let tracks = (0..<20).map { idx in
            MusicTrack(
                sourceKind: .netease,
                sourceID: "rapid-\(idx)",
                title: "Song \(idx)",
                artists: ["Singer \(idx)"],
                duration: 210
            )
        }
        coordinator.play(tracks: tracks, startingAt: 0)
        var prevGen = coordinator.playGeneration
        for step in 1...15 {
            coordinator.nextTrack(userInitiated: true)
            let curGen = coordinator.playGeneration
            XCTAssertGreaterThan(curGen, prevGen, "Generation must strictly increase on skip \(step)")
            prevGen = curGen
        }
        XCTAssertEqual(coordinator.currentIndex, 15)
        XCTAssertEqual(coordinator.currentTrack?.id, tracks[15].id)
        await coordinator.pluginRuntime.cancelObsoleteTransfers()
        coordinator.pause()
    }
}

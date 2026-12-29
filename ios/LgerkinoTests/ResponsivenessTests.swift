import XCTest
import Combine
@testable import Lgerkino

final class ResponsivenessTests: XCTestCase {
    private func track(_ id: String, apple: Bool = false) -> MusicTrack {
        MusicTrack(sourceKind: apple ? .appleMusic : .netease, sourceID: id, title: "Example", artists: ["Artist"])
    }

    @MainActor
    func testFastSearchSourceIsPlayableBeforePrimaryAndKeepsFinalPriority() async {
        let first = track("1")
        let other = track("2", apple: true)
        let (gate, signal) = AsyncStream<Void>.makeStream()
        defer { signal.finish() }
        let stream = MusicSearchStream(query: "Example", offset: 0, pageSize: 2, existing: [], providers: [
            {
                for await _ in gate { break }
                return [first, first]
            },
            { [other] in [other] }
        ])
        var snapshots = [MusicSearchStream.Snapshot]()
        await stream.run { page in
            snapshots.append(page)
            if page.remaining == 1 { signal.finish() }
        }
        XCTAssertEqual(snapshots.count, 2)
        XCTAssertEqual(snapshots.first?.merged.top, other)
        XCTAssertEqual(snapshots.last?.tracks, [first, other])
        XCTAssertEqual(snapshots.last?.merged.tracks, [first])
        XCTAssertEqual(snapshots.last?.nextOffset, 2)
    }

    @MainActor
    func testPageFailureKeepsSongsAndRetriesExactOffset() async {
        let original = [track("1"), track("2", apple: true)]
        let stream = MusicSearchStream(query: "Example", offset: 30, pageSize: 30, existing: original,
                                       providers: [{ throw URLError(.timedOut) }])
        var result: MusicSearchStream.Snapshot?
        await stream.run { result = $0 }
        XCTAssertEqual(result?.tracks, original)
        XCTAssertEqual(result?.nextOffset, 30)
        XCTAssertEqual(result?.neteaseFailed, true)
    }

    func testSearchTimeoutDoesNotWaitForLegacyCallback() async {
        // An independent producer models a legacy callback that ignores task cancellation.
        let (gate, signal) = AsyncStream<Void>.makeStream()
        let callback = Task {
            for await _ in gate { break }
            return 7
        }
        let fallback = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            signal.finish()
        }
        defer { signal.finish(); fallback.cancel() }
        let start = ProcessInfo.processInfo.systemUptime
        do {
            _ = try await SearchQueryHelpers.withTimeout(seconds: 0.08) { await callback.value }
            XCTFail("Expected timeout")
        } catch is SearchTimeoutError {
            XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 1)
        } catch { XCTFail("Unexpected error: \(error)") }
    }

    @MainActor
    func testLyricPagePublishesOnlyAtLineBoundariesAndScrubChanges() {
        let clock = MusicPlaybackClock()
        let doc = MusicLyricDocument(lines: [
            MusicLyricLine(startTime: 0, text: "A"),
            MusicLyricLine(startTime: 3, text: "B"),
            MusicLyricLine(startTime: 6, text: "C")
        ], hasWordTiming: false, hasTranslation: false)
        clock.lyricCursor.configure(doc, offset: 0, time: 0)
        var changes = [Int?]()
        let token = clock.lyricCursor.$index.dropFirst().sink { changes.append($0) }
        withExtendedLifetime(token) {
            for tick in 1...96 { clock.currentTime = Double(tick) * 0.06 }
            XCTAssertEqual(changes, [1])
            clock.scrubbingTime = 0
            clock.currentTime = 7
            XCTAssertEqual(changes, [1, 0])
            clock.scrubbingTime = nil
            XCTAssertEqual(changes, [1, 0, 2])
            clock.lyricCursor.configure(doc, offset: -2, time: 7)
            XCTAssertEqual(clock.lyricCursor.index, 1)
            clock.lyricCursor.configure(.empty, offset: 0, time: 7)
            XCTAssertNil(clock.lyricCursor.index)
        }
    }

    @MainActor
    func testSiteListAndActiveSelectionChangeTogether() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LocalStore(storageDirectory: dir)
        let sub = SubscriptionItem(id: "s", name: "Test", url: "https://example.invalid", type: .tvbox, enabled: true)
        store.upsertSubscription(sub)
        let site = SiteConfig(id: "s::a", subscriptionId: "s", subscriptionName: "Test",
                              subscriptionType: .tvbox, key: "a", name: "A", api: sub.url)
        let app = AppContainer(store: store)
        XCTAssertTrue(store.mergedSites(includeHidden: true).isEmpty)
        store.setCachedSites(for: "s", sites: [site])
        XCTAssertEqual(app.activeSite?.id, site.id)
        XCTAssertEqual(store.mergedSites().map(\.id), [site.id])
        store.setSiteHidden(siteId: site.id, hidden: true)
        XCTAssertNil(app.activeSite)
        XCTAssertTrue(store.mergedSites().isEmpty)
        XCTAssertEqual(store.mergedSites(includeHidden: true).first?.hidden, true)
        store.setSiteHidden(siteId: site.id, hidden: false)
        XCTAssertEqual(app.activeSite?.id, site.id)
        store.removeSubscription(id: "s")
        XCTAssertNil(app.activeSite)
        XCTAssertTrue(store.mergedSites(includeHidden: true).isEmpty)
    }

    @MainActor
    func testPlaylistReadFollowsQueuedSaveAndWarmsMemory() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = MusicStore(baseDirectory: dir)
        let player = MusicPlayerCoordinator(keychain: KeychainStore(service: UUID().uuidString),
            store: library, checkpointStore: PlaybackCheckpointStore(fileURL: dir.appendingPathComponent("checkpoint.json")))
        let tracks = [track("1"), track("2")]
        library.saveCachedPlaylistTracks(playlistID: "test", tracks: tracks)
        XCTAssertNil(player.cachedPlaylistTracks(playlistID: "test"))
        let loaded = await player.loadCachedPlaylistTracks(playlistID: "test")
        XCTAssertEqual(loaded, tracks)
        XCTAssertEqual(player.cachedPlaylistTracks(playlistID: "test"), tracks)
        let fresh = await player.fetchPlaylistTracksSWR(playlistID: "test")
        XCTAssertEqual(fresh, tracks)
    }

    func testIncrementalMatchingKeepsConfiguredSourceAndPlainTitlePriority() {
        let studio = track("1")
        let duplicate = track("2", apple: true)
        var concert = track("3")
        concert.title = "Example (Live)"
        var extra = track("4")
        extra.title = "Example 2"
        var matcher = MusicResults.Matcher(query: "Example")
        XCTAssertEqual(matcher.merge([concert, extra]).top, concert)
        XCTAssertEqual(matcher.merge([concert, extra, duplicate]).top, duplicate)
        XCTAssertEqual(matcher.merge([studio, concert, extra, duplicate]).tracks, [studio, extra])
    }

    func testMusicQueryIsOneLiteralParameter() throws {
        let term = "A+B & 夏 #1=2"
        let url = try XCTUnwrap(AppleMusicCatalogClient.searchURL(keyword: term, country: "cn", limit: 20))
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items.count, 5)
        XCTAssertEqual(items.first?.value, term)
        XCTAssertTrue(url.absoluteString.contains("%2B"))
    }

    @MainActor
    func testSingleSkipDoesNotWaitAndReversedFlickCancels() {
        XCTAssertEqual(MusicPlayerCoordinator.switchDelay(sinceLast: nil), 0)
        XCTAssertEqual(MusicPlayerCoordinator.switchDelay(sinceLast: 0.5), 0)
        XCTAssertEqual(MusicPlayerCoordinator.switchDelay(sinceLast: 0.1), 90_000_000)
        XCTAssertTrue(MusicPanelGesture.commitsTrackSwipe(-24, 9, -160, distance: 54, flick: 150))
        XCTAssertFalse(MusicPanelGesture.commitsTrackSwipe(-85, 7, 22, distance: 54, flick: 150))
        XCTAssertFalse(MusicPanelGesture.commitsTrackSwipe(82, 9, 24, distance: 54, flick: 150))
        XCTAssertFalse(MusicPanelGesture.commitsTrackSwipe(45, 90, 190, distance: 54, flick: 150))
    }

    @MainActor
    func testSnapshotPublishesOnceAndQueuedWritesRespectFlushAndClear() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = MusicStore(baseDirectory: dir)
        var events = 0
        let subscription = library.objectWillChange.sink { events += 1 }
        let song = track("test")
        withExtendedLifetime(subscription) {
            library.savePlaybackSnapshot(queue: [song], index: 0, position: 1, isFM: false)
            XCTAssertEqual(events, 1)
        }
        let store = PlaybackCheckpointStore(fileURL: dir.appendingPathComponent("check.json"))
        var cp = PlaybackCheckpoint(queue: [song], currentTrackID: song.id, currentIndex: 0,
                                    positionSeconds: 1, durationSeconds: 200,
                                    playbackMode: .listLoop, isPrivateFM: false, lyricOffset: 0)
        store.enqueue(cp)
        XCTAssertEqual(store.load()?.positionSeconds, 1)
        cp.positionMilliseconds = 2500
        store.enqueue(cp, minimumInterval: 5)
        XCTAssertEqual(store.load()?.positionSeconds, 1)
        store.enqueue(cp)
        cp.positionMilliseconds = 3210
        store.saveSync(cp)
        XCTAssertEqual(store.load()?.positionMilliseconds, 3210)
        store.enqueue(cp)
        store.clear()
        XCTAssertNil(store.load())
    }
}

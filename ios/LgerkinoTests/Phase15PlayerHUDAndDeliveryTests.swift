import XCTest
@testable import Lgerkino

final class Phase15PlayerHUDAndDeliveryTests: XCTestCase {
    func testCompactTimeFormattingDoesNotChangeLegacyFormat() {
        XCTAssertEqual(PlayerTimeFormatter.format(178), "02:58")
        XCTAssertEqual(PlayerTimeFormatter.formatCompact(178), "2:58")
        XCTAssertEqual(PlayerTimeFormatter.formatCompact(42 * 60 + 37), "42:37")
        XCTAssertEqual(PlayerTimeFormatter.formatCompact(3_723), "1:02:03")
        XCTAssertEqual(PlayerTimeFormatter.formatCompact(-1), "0:00")
        XCTAssertEqual(PlayerTimeFormatter.formatCompact(.infinity), "0:00")
    }

    func testRealtimeMetricsBuildCompactTechnicalSpecification() {
        var metrics = PlayerRealtimeMetrics()
        metrics.resolution = "3840×1606"
        metrics.videoCodec = "HEVC (Main 10)"
        metrics.audioCodec = "AAC"
        metrics.audioSampleRateHz = 48_000
        metrics.audioChannels = 2
        metrics.sourceFPS = 25.06
        metrics.outputFPS = 60
        metrics.bitrateKbps = 3_400
        metrics.fileSizeBytes = 1_600_000_000
        metrics.hdrTag = "HLG HDR"
        metrics.downloadSpeedBytesPerSec = 2.5 * 1_048_576

        XCTAssertEqual(metrics.resolutionTierTag, "4K")
        XCTAssertEqual(metrics.shortCodecTag, "H265")
        XCTAssertEqual(metrics.audioDescription, "AAC · 48.0 kHz · 2.0")
        XCTAssertEqual(metrics.bitrateMbpsText, "3.4Mbps")
        XCTAssertEqual(metrics.downloadSpeedText, "2.5 MB/s")

        let tags = metrics.technicalSpecificationTags
        XCTAssertTrue(tags.contains("HW"))
        XCTAssertTrue(tags.contains("SDR→HDR"))
        XCTAssertTrue(tags.contains("H265"))
        XCTAssertTrue(tags.contains("4K"))
        XCTAssertTrue(tags.contains("25→60FPS"))
        XCTAssertTrue(tags.contains("3.4Mbps"))
    }

    func testNextEpisodeBoundaryUsesManualNavigationPolicy() {
        let episodes = [
            PlaybackEpisode(id: "1", title: "第 1 集", url: URL(string: "https://example.com/1.mp4")!),
            PlaybackEpisode(id: "2", title: "第 2 集", url: URL(string: "https://example.com/2.mp4")!)
        ]
        let first = PlaybackMediaRequest(
            title: "测试剧集",
            url: episodes[0].url,
            episodes: episodes,
            currentEpisodeIndex: 0
        )
        let last = PlaybackMediaRequest(
            title: "测试剧集",
            url: episodes[1].url,
            episodes: episodes,
            currentEpisodeIndex: 1
        )
        let live = PlaybackMediaRequest(
            title: "直播",
            url: episodes[0].url,
            isLive: true,
            episodes: episodes,
            currentEpisodeIndex: 0
        )

        XCTAssertTrue(PlayerCoordinator.hasNextEpisode(in: first))
        XCTAssertFalse(PlayerCoordinator.hasNextEpisode(in: last))
        XCTAssertFalse(PlayerCoordinator.hasNextEpisode(in: live))
        XCTAssertFalse(PlayerCoordinator.hasNextEpisode(in: nil))
    }

    func testEnhancementCapabilityBadgeNeverAdvertisesUnwantedInterpolation() {
        let badge = VideoEnhancementCapabilities.engineCapabilityBadge
        XCTAssertFalse(badge.contains("补帧"))
        XCTAssertFalse(badge.isEmpty)
    }
}

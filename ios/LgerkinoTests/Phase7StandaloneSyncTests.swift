import XCTest
@testable import Lgerkino

final class Phase7StandaloneSyncTests: XCTestCase {
    // MARK: - 1. Encrypted / Obfuscated TVBox Config Decoding

    func testDecodeDoubleStarBase64ImageEmbeddedConfig() throws {
        let plainJSON = """
        {
          "sites": [
            { "key": "s1", "name": "加密直连站", "type": 1, "api": "https://cms.example.com/api.php/provide/vod/" }
          ]
        }
        """
        let fakePngHeader = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let payload = fakePngHeader + Data("**".utf8) + Data(plainJSON.utf8).base64EncodedData()

        let decoded = try XCTUnwrap(TVBoxConfigDecoder.decodeRawConfig(data: payload))
        let sub = SubscriptionItem(id: "sub-enc", name: "图床加密源", url: "https://cdn.example.com/pic.png", type: .tvbox)
        let parsed = try TVBoxClient.parseTVBoxSubscriptionJSON(rawText: decoded, subscription: sub)

        XCTAssertEqual(parsed.sites.count, 1)
        XCTAssertEqual(parsed.sites[0].name, "加密直连站")
    }

    func testDecryptTVBoxHexAES128CBCConfig() throws {
        let plainJSON = "{\"sites\":[{\"key\":\"aes1\",\"name\":\"AES解密站\",\"type\":1,\"api\":\"https://aes.example.com/api.php/provide/vod/\"}]}"
        let encrypted = try XCTUnwrap(
            TVBoxConfigDecoder.encryptTVBoxHexCBC(
                plaintext: plainJSON,
                keyString: "lgerkino2026",
                iv13String: "1733500000123"
            )
        )

        let decrypted = try XCTUnwrap(TVBoxConfigDecoder.decryptTVBoxHexCBC(encrypted))
        let sub = SubscriptionItem(id: "sub-aes", name: "AES源", url: "https://cfg.example.com/enc.txt", type: .tvbox)
        let parsed = try TVBoxClient.parseTVBoxSubscriptionJSON(rawText: decrypted, subscription: sub)

        XCTAssertEqual(parsed.sites.count, 1)
        XCTAssertEqual(parsed.sites[0].name, "AES解密站")
    }

    // MARK: - 2. Multi-Repo, MoonTV api_site, Direct CMS, Batch Text Lines

    func testParseMultiRepoConfigExtractsAllLines() throws {
        let multiRepoJSON = """
        {
          "urls": [
            { "name": "主线推荐", "url": "https://repo.example.com/main.json" },
            { "name": "备用线路", "url": "./backup.json" }
          ]
        }
        """
        let sub = SubscriptionItem(id: "sub-multi", name: "多仓总源", url: "https://repo.example.com/index.json", type: .tvbox)
        let parsed = try TVBoxClient.parseTVBoxSubscriptionJSON(rawText: multiRepoJSON, subscription: sub)

        XCTAssertTrue(parsed.sites.isEmpty)
        XCTAssertEqual(parsed.multiRepoEntries.count, 2)
        XCTAssertEqual(parsed.multiRepoEntries[0].name, "主线推荐")
        XCTAssertEqual(parsed.multiRepoEntries[1].url, "https://repo.example.com/backup.json")
    }

    func testParseMoonTVApiSiteFormat() throws {
        let moontvJSON = """
        {
          "api_site": {
            "dytt": { "api": "https://dytt.example.com/api.php/provide/vod", "name": "电影天堂" },
            "xmlsrc": { "api": "https://xml.example.com/api.php/provide/vod/at/xml", "name": "极速XML" }
          }
        }
        """
        let sub = SubscriptionItem(id: "sub-moon", name: "MoonTV 合集", url: "https://example.com/config.json", type: .tvbox)
        let parsed = try TVBoxClient.parseTVBoxSubscriptionJSON(rawText: moontvJSON, subscription: sub)

        XCTAssertEqual(parsed.sites.count, 2)
        let xmlSite = try XCTUnwrap(parsed.sites.first(where: { $0.key == "xmlsrc" }))
        XCTAssertEqual(xmlSite.apiType, 0)
        let jsonSite = try XCTUnwrap(parsed.sites.first(where: { $0.key == "dytt" }))
        XCTAssertEqual(jsonSite.apiType, 1)
    }

    func testParseDirectSingleSiteMacCMSJSONAndXML() throws {
        let cmsJSON = """
        {
          "code": 1,
          "class": [{ "type_id": 1, "type_name": "电影" }],
          "list": [{ "vod_id": 100, "vod_name": "星际穿越", "vod_pic": "https://img/a.jpg" }]
        }
        """
        let jsonSub = SubscriptionItem(id: "sub-direct-json", name: "单站采集", url: "https://single.example.com/api.php/provide/vod/", type: .tvbox)
        let parsedJSON = try TVBoxClient.parseTVBoxSubscriptionJSON(rawText: cmsJSON, subscription: jsonSub)
        XCTAssertEqual(parsedJSON.sites.count, 1)
        XCTAssertEqual(parsedJSON.sites[0].apiType, 1)
        XCTAssertEqual(parsedJSON.sites[0].api, "https://single.example.com/api.php/provide/vod/")

        let cmsXML = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="5.1"><class><ty id="1">电影</ty></class><list page="1"><video><id>1</id><name>沙丘</name></video></list></rss>
        """
        let xmlSub = SubscriptionItem(id: "sub-direct-xml", name: "单站XML", url: "https://xml.example.com/api.php/provide/vod/at/xml", type: .tvbox)
        let parsedXML = try TVBoxClient.parseTVBoxSubscriptionJSON(rawText: cmsXML, subscription: xmlSub)
        XCTAssertEqual(parsedXML.sites.count, 1)
        XCTAssertEqual(parsedXML.sites[0].apiType, 0)
    }

    func testParsePlainTextBatchSourcesAndInlineImport() throws {
        let batch = """
        # 注释行应被跳过
        极速影视,https://a.example.com/api.php/provide/vod/
        经典资源|https://b.example.com/api.php/provide/vod/at/xml
        https://c.example.com/api.php/provide/vod/
        """
        let sub = SubscriptionItem(id: "sub-batch", name: "批量文本", url: "local://batch", type: .tvbox)
        let parsed = try TVBoxClient.parseTVBoxSubscriptionJSON(rawText: batch, subscription: sub)

        XCTAssertEqual(parsed.sites.count, 3)
        XCTAssertEqual(parsed.sites[0].name, "极速影视")
        XCTAssertEqual(parsed.sites[1].apiType, 0)
        XCTAssertEqual(parsed.sites[2].name, "c.example.com")
    }

    // MARK: - 3. On-Device JavaScriptCore Spider Lifecycle

    func testLightweightJSBridgeSupportsCommonJSAndFullMethods() throws {
        let script = """
        var _ext = '';
        module.exports = {
          init: function(ext) { _ext = ext; },
          home: function(filter) {
            return { class: [{ type_id: '1', type_name: '电影' }], list: [{ vod_id: 'v1', vod_name: '测试片-' + _ext }] };
          },
          detail: function(id) {
            return JSON.stringify({ list: [{ vod_id: id, vod_name: '详情片', vod_play_from: '线路1', vod_play_url: '正片$https://cdn.example.com/v.m3u8' }] });
          }
        };
        """
        let homeStr = try XCTUnwrap(LightweightJSBridge.evaluate(script: script, ext: "4K", method: "home", arguments: [true]))
        XCTAssertTrue(homeStr.contains("测试片-4K"))

        let detailStr = try XCTUnwrap(LightweightJSBridge.evaluate(script: script, ext: "4K", method: "detail", arguments: ["v1"]))
        XCTAssertTrue(detailStr.contains("https://cdn.example.com/v.m3u8"))
    }

    // MARK: - 4. Deletion Tombstones & One-Tap Desktop 127.0.0.1 Cleanup

    @MainActor
    func testLoopbackCleanupWritesTombstonesSoDeletedDesktopSubStaysDeletedAcrossSync() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lgerkino-tombstone-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let phoneStore = LocalStore(storageDirectory: tempDir)
        let oldDesktopSub = SubscriptionItem(
            id: "sub-desktop-catvod",
            name: "CatVodNode 默认订阅",
            url: "http://127.0.0.1:19988",
            type: .catvod,
            enabled: true,
            lastUpdatedAt: 1_700_000_000_000,
            runtimeUrl: "http://127.0.0.1:19988"
        )
        let mobileSub = SubscriptionItem(
            id: "sub-mobile-cms",
            name: "移动端直连",
            url: "https://cms.example.com/tv.json",
            type: .tvbox,
            enabled: true,
            lastUpdatedAt: 1_700_000_001_000
        )
        phoneStore.upsertSubscription(oldDesktopSub)
        phoneStore.upsertSubscription(mobileSub)

        // User taps one-tap cleanup on iPhone
        let removed = phoneStore.removeAllLoopbackCatVodSubscriptions()
        XCTAssertEqual(removed, 1)
        XCTAssertTrue(phoneStore.localLoopbackCatVodSubscriptions.isEmpty)

        // iPad (or stale cloud backup) still contains oldDesktopSub with older timestamp
        let ipadDoc = CinemaStoreDocument(
            subscriptions: [oldDesktopSub],
            cachedSites: [
                "sub-desktop-catvod": [
                    SiteConfig(
                        id: "sub-desktop-catvod::s1",
                        subscriptionId: "sub-desktop-catvod",
                        subscriptionName: "CatVodNode 默认订阅",
                        subscriptionType: .catvod,
                        key: "s1",
                        name: "旧站",
                        api: "/spider/s1",
                        baseUrl: "http://127.0.0.1:19988"
                    )
                ]
            ]
        )

        let merged = CinemaBackupCodec.merge(local: phoneStore.document, incoming: ipadDoc)
        XCTAssertEqual(merged.subscriptions.map(\.id), ["sub-mobile-cms"])
        XCTAssertNil(merged.cachedSites["sub-desktop-catvod"])
    }

    // MARK: - 5. LAN Peer QR Payload & GitHub Gist Request Helpers

    func testLANPeerQRPayloadRoundTrip() throws {
        let payload = LANPeerQRPayload(baseURL: "http://192.168.1.25:19898", pin: "482910")
        let encoded = payload.encodedString
        XCTAssertEqual(encoded, "lgerkino-sync://192.168.1.25:19898?pin=482910")

        let parsed = try XCTUnwrap(LANPeerQRPayload.parse(encoded))
        XCTAssertEqual(parsed, payload)
        XCTAssertNil(LANPeerQRPayload.parse("https://example.com"))
    }

    func testGitHubGistRequestSetsRequiredHeaders() throws {
        let url = try XCTUnwrap(URL(string: "https://api.github.com/gists"))
        let req = GitHubGistSyncService.makeGitHubRequest(url: url, method: "POST", token: "ghp_test123", body: Data("{}".utf8))
        XCTAssertEqual(req.httpMethod, "POST")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer ghp_test123")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Content-Type"), "application/json; charset=utf-8")
    }
}

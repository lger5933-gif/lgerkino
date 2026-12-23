import CryptoKit
import XCTest
@testable import Lgerkino

final class Phase3AngelLiveAndDanmuTests: XCTestCase {
    func testNativeCompressionDeflateZlibAndGzipRoundTrip() throws {
        let sample = String(repeating: "Lgerkino 曜石黑暖琥珀 120Hz 弹幕压缩验证 0123456789\n", count: 40)
        let plain = Data(sample.utf8)

        let rawDeflated = try NativeCompression.deflateRaw(plain)
        XCTAssertLessThan(rawDeflated.count, plain.count)
        XCTAssertEqual(try NativeCompression.inflateRawDeflate(rawDeflated), plain)

        let zlibData = try NativeCompression.compressZlib(plain)
        XCTAssertEqual(try NativeCompression.inflateZlib(zlibData), plain)

        let gzipData = try NativeCompression.compressGzip(plain)
        XCTAssertEqual(try NativeCompression.inflateGzip(gzipData), plain)
    }

    func testNativeZipExtractorExtractsDeflatedAndStoredAndBlocksZipSlip() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lgerkino-zip-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let entries: [String: Data] = [
            "manifest.json": Data(#"{"pluginId":"demo","version":"1.0.0","entry":"index.js"}"#.utf8),
            "sub/index.js": Data("var x = 42;".utf8)
        ]
        let zipData = try NativeZipExtractor.createArchive(entries: entries, compress: true)
        try NativeZipExtractor.extract(data: zipData, to: tempDir)

        let extractedManifest = try String(contentsOf: tempDir.appendingPathComponent("manifest.json"), encoding: .utf8)
        let extractedScript = try String(contentsOf: tempDir.appendingPathComponent("sub/index.js"), encoding: .utf8)
        XCTAssertTrue(extractedManifest.contains("demo"))
        XCTAssertEqual(extractedScript, "var x = 42;")

        // Verify zip-slip path traversal rejection
        let evilZip = try NativeZipExtractor.createArchive(entries: ["../escape.txt": Data("bad".utf8)], compress: false)
        XCTAssertThrowsError(try NativeZipExtractor.extract(data: evilZip, to: tempDir)) { error in
            guard case NativeZipError.unsafeEntryPath = error else {
                XCTFail("Expected unsafeEntryPath, got \(error)")
                return
            }
        }
    }

    func testJSBridgeRuntimeHostAPIsAndAsyncHttp() async throws {
        let compressedGzip = try NativeCompression.compressGzip(Data("hello-gzip".utf8))
        let gzBytesArray = [UInt8](compressedGzip).map(Int.init)

        let stubTransport: JSHttpTransport = { request, _ in
            let cookieHeader = request.value(forHTTPHeaderField: "Cookie") ?? ""
            let body = #"{"ok":true,"cookie":"\#(cookieHeader)","url":"\#(request.url?.absoluteString ?? "")"}"#
            let resp = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            return (Data(body.utf8), resp)
        }

        let runtime = try JSBridgeRuntime(
            platformId: "bilibili",
            displayName: "哔哩哔哩",
            cookieProvider: { pid in pid == "bilibili" ? "SESSDATA=secret123" : "" },
            httpTransport: stubTransport
        )
        defer { runtime.invalidate() }

        let script = """
        globalThis.LiveParsePlugin = {
          async testBridge(args) {
            const md5 = Host.crypto.md5('lgerkino');
            const b64 = Host.crypto.base64Decode(Host.crypto.base64Encode('暖琥珀'));
            const inflated = Host.runtime.inflateGzip(args.gzBytes);
            const inflatedText = new TextDecoder().decode(new Uint8Array(inflated));
            const u = new URL('https://api.live.bilibili.com/room?id=100');
            u.searchParams.set('qn', '10000');
            const httpRes = await Host.http.request({
              authMode: 'platform_cookie',
              platformId: 'bilibili',
              request: { url: u.toString(), method: 'GET' }
            });
            const parsed = JSON.parse(httpRes.bodyText);
            return {
              md5,
              b64,
              inflatedText,
              cookieEcho: parsed.cookie,
              urlEcho: parsed.url
            };
          }
        };
        """
        try runtime.evaluateScript(script, sourceName: "index.js")
        try runtime.verifyPluginExport()

        let raw = try await runtime.callPluginMethod("testBridge", argument: ["gzBytes": gzBytesArray])
        let dict = try XCTUnwrap(raw as? [String: Any])
        XCTAssertEqual(dict["md5"] as? String, "f5eb8cece77886e3c5950a7abadd3c8d")
        XCTAssertEqual(dict["b64"] as? String, "暖琥珀")
        XCTAssertEqual(dict["inflatedText"] as? String, "hello-gzip")
        XCTAssertEqual(dict["cookieEcho"] as? String, "SESSDATA=secret123")
        XCTAssertEqual(dict["urlEcho"] as? String, "https://api.live.bilibili.com/room?id=100&qn=10000")
    }

    /// Plugins send `authMode` on the flat request object; the platform cookie must be injected for the
    /// plugin's own domains only, and never leak to foreign hosts.
    func testJSBridgeFlatPlatformCookieInjectionAndDomainAllowlist() async throws {
        let stubTransport: JSHttpTransport = { request, _ in
            let cookieHeader = request.value(forHTTPHeaderField: "Cookie") ?? ""
            let body = #"{"cookie":"\#(cookieHeader)"}"#
            let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:])!
            return (Data(body.utf8), resp)
        }
        let runtime = try JSBridgeRuntime(
            platformId: "douyu",
            displayName: "斗鱼",
            cookieProvider: { pid in pid == "douyu" ? "acf_auth=abc; acf_uid=1" : "SHOULD_NOT_LEAK" },
            httpTransport: stubTransport
        )
        defer { runtime.invalidate() }
        let script = """
        globalThis.LiveParsePlugin = {
          async probe() {
            const own = await Host.http.request({ url: 'https://www.douyu.com/lapi/live/getH5PlayV1/1', method: 'POST', body: 'a=1', authMode: 'platform_cookie' });
            const foreign = await Host.http.request({ url: 'https://evil.example.com/x', authMode: 'platform_cookie' });
            const spoof = await Host.http.request({ url: 'https://api.bilibili.com/x', authMode: 'platform_cookie', platformId: 'bilibili' });
            const anon = await Host.http.request({ url: 'https://www.douyu.com/betard/1' });
            return {
              own: JSON.parse(own.bodyText).cookie,
              foreign: JSON.parse(foreign.bodyText).cookie,
              spoof: JSON.parse(spoof.bodyText).cookie,
              anon: JSON.parse(anon.bodyText).cookie
            };
          }
        };
        """
        try runtime.evaluateScript(script, sourceName: "index.js")
        let probeResult = try await runtime.callPluginMethod("probe", argument: [:])
        let dict = try XCTUnwrap(probeResult as? [String: Any])
        XCTAssertEqual(dict["own"] as? String, "acf_auth=abc; acf_uid=1")
        XCTAssertEqual(dict["foreign"] as? String, "")
        XCTAssertEqual(dict["spoof"] as? String, "")
        XCTAssertEqual(dict["anon"] as? String, "")
        XCTAssertTrue(JSBridgeRuntime.platformCookieAllowed(host: "hw-h5.douyucdn2.cn", platform: "douyu"))
        XCTAssertFalse(JSBridgeRuntime.platformCookieAllowed(host: "douyu.com.evil.cn", platform: "douyu"))
    }

    @MainActor
    func testAngelLiveManagerEndToEndInstallAndExecutePlugin() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lgerkino-angel-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let innerManifest = """
        {
          "pluginId": "huya",
          "version": "2.0.99",
          "entry": "index.js",
          "hostBehavior": { "themeColor": "#FF9900" }
        }
        """
        let pluginJS = """
        globalThis.LiveParsePlugin = {
          async getCategories() {
            return [{ id: '1', title: '网游竞技', subList: [{ id: 'lol', parentId: '1', title: '英雄联盟' }] }];
          },
          async getRooms(args) {
            return [{ roomId: '88888', userName: '测试主播', roomTitle: 'Lgerkino 60帧直播间', roomCover: '//img.test/cover.jpg', liveWatchedCount: '12.5万' }];
          },
          async getPlayback(args) {
            return [{
              cdn: 'tx',
              displayName: '腾讯线路',
              qualitys: [{ roomId: args.roomId, title: '原画', qn: 10000, url: 'https://cdn.test/live.flv', liveCodeType: 'flv' }]
            }];
          },
          async getDanmaku(args) {
            return {
              transport: { kind: 'websocket', url: 'wss://dm.test/ws' },
              headers: { 'User-Agent': 'LgerkinoTest' },
              args: { roomId: args.roomId }
            };
          }
        };
        """

        let zipData = try NativeZipExtractor.createArchive(
            entries: [
                "manifest.json": Data(innerManifest.utf8),
                "index.js": Data(pluginJS.utf8)
            ],
            compress: true
        )
        let shaHex = SHA256.hash(data: zipData).map { String(format: "%02x", $0) }.joined()

        let sourceManifest = """
        {
          "apiVersion": 1,
          "sourceName": "Lgerkino Test Repo",
          "plugins": [
            {
              "pluginId": "huya",
              "version": "2.0.99",
              "platform": "huya",
              "platformName": "虎牙",
              "zipURL": "https://repo.test/huya-2.0.99.zip",
              "sha256": "\(shaHex)"
            }
          ]
        }
        """

        let store = LocalStore(storageDirectory: tempDir)
        let keychain = KeychainStore(service: "com.lgerkino.tests.phase3.\(UUID().uuidString)")
        let manager = AngelLiveManager(
            store: store,
            keychain: keychain,
            customDataFetcher: { url in
                if url.absoluteString.contains("manifest.json") {
                    return Data(sourceManifest.utf8)
                }
                return zipData
            }
        )

        let saved = try await manager.saveSource(name: "测试仓库", url: "https://repo.test/manifest.json")
        let plugin = try XCTUnwrap(saved.plugins?.first)
        XCTAssertEqual(plugin.installed, true)
        XCTAssertEqual(plugin.platform, "huya")

        let cats = try await manager.getCategories(pluginKey: plugin.key)
        XCTAssertEqual(cats.count, 1)
        XCTAssertEqual(cats[0].subList.first?.title, "英雄联盟")

        let rooms = try await manager.getRooms(pluginKey: plugin.key, categoryId: "lol", parentId: "1", page: 1)
        XCTAssertEqual(rooms.count, 1)
        XCTAssertEqual(rooms[0].roomCover, "https://img.test/cover.jpg")

        let routes = try await manager.getPlayback(pluginKey: plugin.key, roomId: "88888")
        XCTAssertEqual(routes.first?.qualitys.first?.url, "https://cdn.test/live.flv")

        let plan = try await manager.getDanmakuPlan(pluginKey: plugin.key, roomId: "88888", userId: nil)
        let transport = try XCTUnwrap(plan["transport"] as? [String: Any])
        XCTAssertEqual(transport["url"] as? String, "wss://dm.test/ws")

        // Verify Keychain Bilibili cookie sharing fallback
        try keychain.setString("SESSDATA=shared_from_bili_tab", for: KeychainKey.bilibiliCookies.rawValue)
        XCTAssertEqual(manager.resolvedCookie(for: "bilibili"), "SESSDATA=shared_from_bili_tab")
        try? keychain.delete(for: KeychainKey.bilibiliCookies.rawValue)
    }

    func testLiveDanmuMessageNormalizerHandlesColorsAndMixedSegments() {
        XCTAssertEqual(LiveDanmuMessageNormalizer.normalizeColor(0xFFFFFF), "#F5F6F8")
        XCTAssertEqual(LiveDanmuMessageNormalizer.normalizeColor(0xE5A95C), "#E5A95C")
        XCTAssertEqual(LiveDanmuMessageNormalizer.normalizeColor("0x00ff88"), "#00FF88")

        let raw: [[String: Any]] = [
            [
                "nickname": "观众A",
                "color": 0xE5A95C,
                "segments": [
                    ["type": "text", "text": "666 "],
                    ["type": "image", "alt": "[赞]"]
                ]
            ],
            [
                "nickname": "观众B",
                "text": "   "
            ]
        ]

        let items = LiveDanmuMessageNormalizer.parsePluginMessages(raw)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].text, "666 [赞]")
        XCTAssertEqual(items[0].color, "#E5A95C")
        XCTAssertEqual(items[0].nickname, "观众A")
    }

    func testBilibiliMultiPartPreservedEvenWhenVideoBelongsToSeason() {
        let p1 = BiliVideoPart(index: 0, bvid: "BV1multi", aid: 100, cid: 1001, title: "上集", durationSeconds: 300)
        let p2 = BiliVideoPart(index: 1, bvid: "BV1multi", aid: 100, cid: 1002, title: "下集", durationSeconds: 320)
        let ep1 = BiliVideoPart(index: 0, bvid: "BV1multi", aid: 100, cid: 1001, title: "合集第一集", durationSeconds: 620)
        let ep2 = BiliVideoPart(index: 1, bvid: "BV1other", aid: 101, cid: 2001, title: "合集第二集", durationSeconds: 500)

        let detail = BiliVideoDetail(
            aid: 100,
            bvid: "BV1multi",
            cid: 1001,
            title: "一次上传两段视频",
            desc: "",
            cover: "",
            durationSeconds: 620,
            ownerName: "UP",
            ownerMid: 1,
            ownerFace: "",
            viewCount: 1000,
            danmuCount: 50,
            likeCount: 100,
            coinCount: 20,
            favoriteCount: 30,
            pubDate: 0,
            parts: [p1, p2],
            seasonTitle: "测试合集",
            seasonEpisodes: [ep1, ep2]
        )

        XCTAssertTrue(detail.hasMultiParts)
        XCTAssertTrue(detail.hasSeasonEpisodes)
        XCTAssertEqual(detail.playableCollection.count, 2)
        XCTAssertEqual(detail.playableCollection[0].cid, 1001)
        XCTAssertEqual(detail.playableCollection[1].cid, 1002)
    }

    @MainActor
    func testAngelLiveManagerPreservesHighBitrateWebRouteAlongsideFLVRoutes() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lgerkino-angellive-webfilter-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let innerManifest = """
        { "pluginId": "huya", "version": "2.3.1", "platform": "huya", "entry": "index.js" }
        """
        let pluginJS = """
        globalThis.LiveParsePlugin = {
          async getPlayback(args) {
            return [
              { cdn: 'HLS-WEB', displayName: '虎牙·HLS·网页端（TX/HS/AL）', qualitys: [{ roomId: args.roomId, title: '蓝光30M', qn: 30000, url: 'https://web.test/live.m3u8', liveCodeType: 'hls' }] },
              { cdn: 'FLV-TX', displayName: '腾讯 · FLV', qualitys: [{ roomId: args.roomId, title: '原画', qn: 8000, url: 'https://tx.test/live.flv', liveCodeType: 'flv' }] },
              { cdn: 'FLV-HS', displayName: '火山 · FLV', qualitys: [{ roomId: args.roomId, title: '原画', qn: 8000, url: 'https://hs.test/live.flv', liveCodeType: 'flv' }] },
              { cdn: 'FLV-AL', displayName: '阿里 · FLV', qualitys: [{ roomId: args.roomId, title: '原画', qn: 8000, url: 'https://al.test/live.flv', liveCodeType: 'flv' }] }
            ];
          }
        };
        """
        let zipData = try NativeZipExtractor.createArchive(
            entries: ["manifest.json": Data(innerManifest.utf8), "index.js": Data(pluginJS.utf8)],
            compress: true
        )
        let shaHex = SHA256.hash(data: zipData).map { String(format: "%02x", $0) }.joined()
        let sourceManifest = """
        { "apiVersion": 1, "sourceName": "Test", "plugins": [{ "pluginId": "huya", "version": "2.3.1", "platform": "huya", "platformName": "虎牙", "zipURL": "https://repo.test/huya.zip", "sha256": "\(shaHex)" }] }
        """
        let store = LocalStore(storageDirectory: tempDir)
        let keychain = KeychainStore(service: "com.lgerkino.tests.webfilter.\(UUID().uuidString)")
        let manager = AngelLiveManager(
            store: store,
            keychain: keychain,
            customDataFetcher: { url in url.absoluteString.contains("manifest") ? Data(sourceManifest.utf8) : zipData }
        )
        let saved = try await manager.saveSource(name: "Test", url: "https://repo.test/manifest.json")
        let plugin = try XCTUnwrap(saved.plugins?.first)
        let routes = try await manager.getPlayback(pluginKey: plugin.key, roomId: "12345")
        XCTAssertEqual(routes.count, 4)
        XCTAssertEqual(routes.map(\.cdn), ["HLS-WEB", "FLV-TX", "FLV-HS", "FLV-AL"])
    }
}

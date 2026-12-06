import XCTest
@testable import Lgerkino

final class Phase8CloudDriveAndConfigCenterTests: XCTestCase {
    // MARK: - 1. Cloud Drive Share Link Detection & Extraction

    func testCloudShareLinkParsesAllMajorProvidersAndPasscodes() throws {
        let html = """
        <div class="links">
            <a href="https://pan.quark.cn/s/abc123DEF456?pwd=qwer">夸克4K</a>
            <a href="https://drive.uc.cn/s/uc99887766">UC原画</a> 提取码：u123
            <a href="https://www.alipan.com/s/aliXYZ789">阿里4K</a>
            <a href="https://115cdn.com/s/s115code?password=ab12">115原画</a>
            <a href="https://cloud.189.cn/t/ty778899">天翼</a> 访问码: 8899
            <a href="https://www.123pan.com/s/p123-key">123云盘</a>
            <a href="https://pan.baidu.com/s/1bdSurl_Test">百度</a>
        </div>
        """
        let links = CloudShareLink.extractAll(from: html)
        XCTAssertEqual(links.count, 7)

        let quark = try XCTUnwrap(links.first(where: { $0.provider == .quark }))
        XCTAssertEqual(quark.shareId, "abc123DEF456")
        XCTAssertEqual(quark.passcode, "qwer")

        let uc = try XCTUnwrap(links.first(where: { $0.provider == .uc }))
        XCTAssertEqual(uc.shareId, "uc99887766")
        XCTAssertEqual(uc.passcode, "u123")

        let tianyi = try XCTUnwrap(links.first(where: { $0.provider == .tianyi }))
        XCTAssertEqual(tianyi.passcode, "8899")

        let pushParsed = try XCTUnwrap(CloudShareLink.parse(urlString: "push://https://pan.quark.cn/s/pushTest99"))
        XCTAssertEqual(pushParsed.provider, .quark)
        XCTAssertEqual(pushParsed.shareId, "pushTest99")
    }

    func testCloudPanPlayTokenRoundTrip() throws {
        let token = CloudPanPlayToken(
            provider: .quark,
            shareId: "abc123",
            stoken: "st_xyz",
            fileId: "fid_01",
            fileToken: "ft_99",
            fileName: "S01E01.4K.mkv",
            passcode: "1234",
            directURL: "https://pan.quark.cn/s/abc123"
        )
        let encoded = token.encodedURLString
        XCTAssertTrue(encoded.hasPrefix("cloudpan://quark?"))

        let decoded = try XCTUnwrap(CloudPanPlayToken.parse(encoded))
        XCTAssertEqual(decoded, token)
    }

    // MARK: - 2. Relaxed JSON Trailing Commas, JS Config & Native csp_* Adapters

    func testTrailingCommaTVBoxJSONAndNativeCspAdaptersParseCleanly() throws {
        let malformedTVBoxJSON = """
        {
          "sites": [
            { "key": "wogg", "name": "玩偶4K", "type": 3, "api": "csp_Wogg", "ext": "https://wogg.example.com/", },
            { "key": "alist1", "name": "我的Alist", "type": 3, "api": "csp_AList", "ext": "主站$https://alist.example.com", },
            { "key": "webdav1", "name": "家庭WebDAV", "type": 3, "api": "csp_WebDAV", "ext": { "server": "https://dav.example.com/dav/" }, },
            { "key": "appys", "name": "极速AppYS", "type": 3, "api": "csp_AppYsV2", "ext": "https://app.example.com/api.php/app/", },
            { "key": "pure_jar", "name": "无地址JAR", "type": 3, "api": "csp_OnlyJar", },
          ],
        }
        """
        let sub = SubscriptionItem(id: "sub-csp", name: "综合源", url: "https://cfg.example.com/tv.json", type: .tvbox)
        let parsed = try TVBoxClient.parseTVBoxSubscriptionJSON(rawText: malformedTVBoxJSON, subscription: sub)

        XCTAssertEqual(parsed.sites.count, 4)
        XCTAssertEqual(parsed.skippedJarCount, 1)
        XCTAssertEqual(parsed.sites.first(where: { $0.key == "wogg" })?.apiType, 13)
        XCTAssertEqual(parsed.sites.first(where: { $0.key == "alist1" })?.apiType, 10)
        XCTAssertEqual(parsed.sites.first(where: { $0.key == "webdav1" })?.apiType, 11)
        XCTAssertEqual(parsed.sites.first(where: { $0.key == "appys" })?.apiType, 12)
    }

    func testDecodeJSConfigModuleExportDefault() throws {
        let jsConfig = """
        export default {
          sites: [
            { key: 'js_cms', name: 'JS配置站', type: 1, api: 'https://cms.example.com/api.php/provide/vod/' }
          ]
        };
        """
        let decoded = try XCTUnwrap(TVBoxConfigDecoder.decodeRawConfig(data: Data(jsConfig.utf8)))
        let sub = SubscriptionItem(id: "sub-js", name: "JS配置", url: "https://example.com/index.config.js", type: .tvbox)
        let parsed = try TVBoxClient.parseTVBoxSubscriptionJSON(rawText: decoded, subscription: sub)
        XCTAssertEqual(parsed.sites.count, 1)
        XCTAssertEqual(parsed.sites[0].name, "JS配置站")
    }

    func testPanVodHTMLParserExtractsCategoriesCardsAndCloudLinks() throws {
        let homeHTML = """
        <html><body>
          <nav><a href="/vodtype/1.html">电影</a><a href="/vodtype/2.html">剧集</a></nav>
          <div class="module-item">
            <a href="/voddetail/888.html" title="沙丘2">
              <img data-original="/upload/dune2.jpg" />
              <div class="module-item-note">4K原画</div>
            </a>
          </div>
        </body></html>
        """
        let baseURL = try XCTUnwrap(URL(string: "https://wogg.example.com"))
        let site = SiteConfig(
            id: "sub::wogg", subscriptionId: "sub", subscriptionName: "网盘源",
            subscriptionType: .tvbox, key: "wogg", name: "玩偶4K",
            api: "https://wogg.example.com", apiType: 13
        )
        let home = PanVodHTMLParser.parseHomeAndCategories(html: homeHTML, baseURL: baseURL, site: site)
        XCTAssertEqual(home.categories.count, 2)
        XCTAssertEqual(home.list.count, 1)
        XCTAssertEqual(home.list[0].vodName, "沙丘2")
        XCTAssertEqual(home.list[0].vodPic, "https://wogg.example.com/upload/dune2.jpg")
        XCTAssertEqual(home.list[0].vodRemarks, "4K原画")

        let detailHTML = """
        <html><body>
          <h1>沙丘2</h1>
          <div class="video-info-content">史诗科幻巨制</div>
          <a href="https://pan.quark.cn/s/dune2quark">夸克4K</a>
        </body></html>
        """
        let (detail, links) = PanVodHTMLParser.parseDetail(
            html: detailHTML, baseURL: baseURL, site: site, vodId: "/voddetail/888.html", fallback: home.list[0]
        )
        XCTAssertEqual(detail.vodName, "沙丘2")
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(detail.routes.first?.name, "夸克网盘")
        XCTAssertEqual(detail.routes.first?.episodes.first?.url, "https://pan.quark.cn/s/dune2quark")
    }

    // MARK: - 3. Async / ES-Module JS Spider + Cloud Credential Injection

    func testLightweightJSBridgeSupportsExportDefaultAsyncPromiseAndLocalCloudCookies() throws {
        let script = """
        export default {
          home: async function() {
            var qk = local.get('quark', 'cookie');
            return {
              class: [{ type_id: '1', type_name: '电影' }],
              list: [{ vod_id: '1', vod_name: 'Cookie-' + qk }]
            };
          }
        };
        """
        var cloud = CloudDriveMountConfig()
        cloud.credentials[CloudDriveProvider.quark.rawValue] = CloudDriveCredential(
            provider: .quark, enabled: true, cookieOrToken: "__pus=test_ok"
        )
        let out = try XCTUnwrap(
            LightweightJSBridge.evaluate(script: script, ext: "", method: "home", arguments: [true], cloudConfig: cloud)
        )
        XCTAssertTrue(out.contains("Cookie-__pus=test_ok"))
    }

    // MARK: - 4. Config Center JSON Import/Export & iPhone <-> iPad Sync Merge

    @MainActor
    func testConfigCenterSyncsCredentialsAndMountedDrivesToiPadAndRespectsTombstones() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lgerkino-config-center-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let phoneStore = LocalStore(storageDirectory: tempDir)

        let importedCount = try phoneStore.importCatVodConfigCenterJSON("""
        {
          "quark": { "cookie": "__pus=phone_quark_cookie", "folder": "Lgerkino" },
          "ali": { "token": "1234567890abcdef1234567890abcdef" },
          "mountedDrives": [
            { "id": "m-alist", "name": "家里Alist", "kind": "alist", "serverURL": "https://alist.home.local", "rootPath": "/电影" }
          ]
        }
        """)
        XCTAssertEqual(importedCount, 3)
        XCTAssertEqual(phoneStore.cloudDriveConfig.configuredProvidersCount, 2)
        XCTAssertEqual(phoneStore.cloudDriveConfig.enabledMountedDrivesCount, 1)

        // Mounted Alist drive should automatically appear as a selectable site in Cinema
        let sites = phoneStore.mergedSites(includeHidden: false)
        XCTAssertTrue(sites.contains(where: { $0.id == "mount::m-alist" && $0.apiType == 10 }))

        // Export & sync to a fresh iPad document
        let backupData = try phoneStore.exportBackupData()
        let ipadIncoming = try CinemaBackupCodec.decode(data: backupData)
        let ipadMerged = CinemaBackupCodec.merge(local: CinemaStoreDocument(), incoming: ipadIncoming)

        XCTAssertEqual(ipadMerged.cloudDriveConfig?.credential(for: .quark).cookieOrToken, "__pus=phone_quark_cookie")
        XCTAssertEqual(ipadMerged.cloudDriveConfig?.credential(for: .alipan).cookieOrToken, "1234567890abcdef1234567890abcdef")
        XCTAssertEqual(ipadMerged.cloudDriveConfig?.mountedDrives.first?.id, "m-alist")

        // Delete mounted drive on phone -> tombstone prevents resurrection during two-way sync with iPad
        phoneStore.removeMountedDrive(id: "m-alist")
        let afterDeleteMerge = CinemaBackupCodec.merge(local: phoneStore.document, incoming: ipadMerged)
        XCTAssertTrue(afterDeleteMerge.cloudDriveConfig?.mountedDrives.isEmpty == true)
    }

    // MARK: - 5. In-App Web Sign-In Credential Extraction (Yingxia-style)

    func testCloudDriveWebSignInExtractsCookiesAndLocalStorageAcrossProviders() throws {
        // Quark requires __pus
        let quarkCookies = [
            CloudDriveWebSignInExtractor.CookieEntry(name: "__pus", value: "qk_session_123", domain: ".quark.cn"),
            CloudDriveWebSignInExtractor.CookieEntry(name: "__puus", value: "qk_u_456", domain: "pan.quark.cn")
        ]
        let quarkResult = try XCTUnwrap(CloudDriveWebSignInExtractor.extractCredential(for: .quark, cookies: quarkCookies))
        XCTAssertTrue(quarkResult.contains("__pus=qk_session_123"))
        XCTAssertTrue(quarkResult.contains("__puus=qk_u_456"))

        // Baidu triggers follow-up when BDUSS exists without STOKEN, then extracts both preferring pan.baidu.com
        let baiduPartial = [
            CloudDriveWebSignInExtractor.CookieEntry(name: "BDUSS", value: "bd_main_1", domain: ".baidu.com")
        ]
        XCTAssertNil(CloudDriveWebSignInExtractor.extractCredential(for: .baidu, cookies: baiduPartial))
        XCTAssertTrue(CloudDriveWebSignInExtractor.needsFollowUpNavigation(for: .baidu, cookies: baiduPartial))

        let baiduComplete = baiduPartial + [
            CloudDriveWebSignInExtractor.CookieEntry(name: "STOKEN", value: "passport_tok", domain: ".baidu.com"),
            CloudDriveWebSignInExtractor.CookieEntry(name: "STOKEN", value: "drive_tok", domain: "pan.baidu.com")
        ]
        let baiduResult = try XCTUnwrap(CloudDriveWebSignInExtractor.extractCredential(for: .baidu, cookies: baiduComplete))
        XCTAssertEqual(baiduResult, "BDUSS=bd_main_1; STOKEN=drive_tok")

        // Aliyun reads refresh_token from localStorage JSON
        let aliJSON = #"{"access_token":"abc","refresh_token":"0123456789abcdef0123456789abcdef"}"#
        let aliResult = try XCTUnwrap(CloudDriveWebSignInExtractor.extractCredential(for: .alipan, cookies: [], localStorageValue: aliJSON))
        XCTAssertEqual(aliResult, "0123456789abcdef0123456789abcdef")

        // 115 requires UID + CID + SEID
        let pan115Cookies = [
            CloudDriveWebSignInExtractor.CookieEntry(name: "UID", value: "u1", domain: ".115.com"),
            CloudDriveWebSignInExtractor.CookieEntry(name: "CID", value: "c2", domain: ".115.com"),
            CloudDriveWebSignInExtractor.CookieEntry(name: "SEID", value: "s3", domain: ".115.com")
        ]
        let pan115Result = try XCTUnwrap(CloudDriveWebSignInExtractor.extractCredential(for: .cloud115, cookies: pan115Cookies))
        XCTAssertEqual(pan115Result, "CID=c2; SEID=s3; UID=u1")
    }

    // MARK: - 6. Built-In LAN Web Configuration Page Protocol

    func testLANWebConfigProtocolParsesHTTPFormsAndBuildsSubmissions() throws {
        XCTAssertTrue(LANWebConfigProtocol.matchesCode("123456", expected: "123456"))
        XCTAssertFalse(LANWebConfigProtocol.matchesCode("123457", expected: "123456"))
        XCTAssertFalse(LANWebConfigProtocol.matchesCode("", expected: "123456"))

        let formBody = "kind=subscription&url=https%3A%2F%2Fexample.com%2Ftvbox.json&name=%E6%88%91%E7%9A%84%E6%B1%87%E6%80%BB"
        let rawHTTP = "POST /123456/submit HTTP/1.1\r\nHost: 192.168.1.5:8080\r\nContent-Length: \(formBody.utf8.count)\r\n\r\n\(formBody)"
        guard case .request(let req) = LANWebConfigProtocol.parseHTTPRequest(Data(rawHTTP.utf8)) else {
            return XCTFail("Expected parsed HTTP request")
        }
        XCTAssertEqual(req.method, "POST")
        XCTAssertEqual(req.path, "/123456/submit")

        let form = LANWebConfigProtocol.decodeFormURLEncoded(String(decoding: req.body, as: UTF8.self))
        let sub = try XCTUnwrap(LANWebConfigProtocol.buildSubmission(from: form))
        XCTAssertEqual(sub, .subscription(url: "https://example.com/tvbox.json", name: "我的汇总"))

        let cloudSub = try XCTUnwrap(LANWebConfigProtocol.buildSubmission(from: [
            "kind": "cloud",
            "provider": "quark",
            "credential": "__pus=lan_cookie",
            "folder": "MyMovies"
        ]))
        XCTAssertEqual(cloudSub, .cloudDrive(provider: .quark, credential: "__pus=lan_cookie", folder: "MyMovies"))

        let html = LANWebConfigProtocol.renderConfigPageHTML(code: "123456", deviceName: "iPhone <Test>")
        XCTAssertTrue(html.contains("Lgerkino 本地配置页面"))
        XCTAssertTrue(html.contains("/123456/submit"))
        XCTAssertTrue(html.contains("iPhone &lt;Test&gt;"))
    }

    // MARK: - 7. CatPawOpen (.js.md5) Native Bundle Detection, Parsing & Minified JS Guard

    func testMinifiedCatPawJSBundleIsNeverMisparsedAsPlainTextSites() {
        let minifiedJS = """
        var Lft=Object.create;var VV=Object.defineProperty;var exports={};repository:{type:"git",url:"git+https://github.com/pinojs/thread-stream.git"}
        """
        let sub = SubscriptionItem(id: "sub-cat", name: "猫源", url: "https://9280.kstore.vip/cat/index.js.md5", type: .tvbox)
        XCTAssertTrue(CatPawBundleHelper.isCatPawSubscriptionURL(sub.url))
        XCTAssertTrue(CatPawBundleHelper.isMinifiedJavaScriptBundle(minifiedJS))
        let parsed = TVBoxConfigDecoder.parseBatchTextLines(rawText: minifiedJS, subscription: sub)
        XCTAssertTrue(parsed.isEmpty, "Minified JS bundle must never be parsed as plain-text site lines")
    }

    func testCatPawConfigJSONAndWebsiteAndProxyPSTParsing() throws {
        let bundleURL = try XCTUnwrap(URL(string: "https://9280.kstore.vip/cat/index.js.md5"))
        let resolved = CatPawBundleHelper.resolveBundleURLs(from: bundleURL)
        XCTAssertEqual(resolved.bundleJS.absoluteString, "https://9280.kstore.vip/cat/index.js")
        XCTAssertEqual(resolved.md5URL?.absoluteString, "https://9280.kstore.vip/cat/index.js.md5")
        XCTAssertEqual(resolved.configJSURL?.absoluteString, "https://9280.kstore.vip/cat/index.config.js")

        let configJSON = """
        {
          "video": {
            "sites": [
              { "key": "nodejs_baseset", "name": "配置|中心", "type": 3, "api": "/spider/baseset/3", "searchable": 0 },
              { "key": "nodejs_wogg", "name": "玩偶|4K", "type": 3, "api": "/spider/wogg/3", "searchable": 1 }
            ]
          }
        }
        """
        let sub = SubscriptionItem(id: "sub-9280", name: "9280猫源", url: bundleURL.absoluteString, type: .tvbox)
        let result = try CatPawBundleHelper.parseCatPawConfigJSON(
            data: Data(configJSON.utf8),
            bundleURL: bundleURL,
            subscription: sub
        )
        XCTAssertEqual(result.sites.count, 2)
        XCTAssertEqual(result.sites[0].apiType, 14)
        XCTAssertTrue(CatPawBundleHelper.isConfigCenterSite(result.sites[0]))
        XCTAssertFalse(CatPawBundleHelper.isConfigCenterSite(result.sites[1]))
        XCTAssertEqual(result.sites[1].api, "/spider/wogg/3")

        // Local /website URL extraction normalizes LAN IP to 127.0.0.1 for reliable WKWebView loading
        let extractedWeb = try XCTUnwrap(CatPawBundleHelper.extractLocalWebsiteURL(
            from: "手机扫码打开：http://192.168.0.2:44651/website"
        ))
        XCTAssertEqual(extractedWeb.absoluteString, "http://127.0.0.1:44651/website")

        // Proxy `pst` base64url direct media extraction
        let pstPayload = #"{"url":"https://cdn.example.com/4k.mkv","headers":{"Referer":"https://pan.quark.cn/"}}"#
        let b64url = Data(pstPayload.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let proxyURL = "http://127.0.0.1:44651/proxy/quark/sess1?pst=\(b64url)"
        let direct = try XCTUnwrap(CatPawBundleHelper.extractDirectMediaFromProxyURL(proxyURL))
        XCTAssertEqual(direct.url, "https://cdn.example.com/4k.mkv")
        XCTAssertEqual(direct.headers["Referer"], "https://pan.quark.cn/")
    }

    @MainActor
    func testLocalStoreScrubsGarbageCatPawSitesAndKeepsNativeApiType14() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lgerkino-catpaw-scrub-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sub = SubscriptionItem(
            id: "sub-9280",
            name: "9280.kstore.vip",
            url: "https://9280.kstore.vip/cat/index.js.md5",
            type: .tvbox,
            enabled: true,
            lastError: "猫源运行异常：EPERM"
        )
        let garbage1 = SiteConfig(
            id: "sub-9280::batch_0", subscriptionId: sub.id, subscriptionName: sub.name,
            subscriptionType: .tvbox, key: "batch_0", name: "const url =", api: "https://invalid.example/", apiType: 1
        )
        let garbage2 = SiteConfig(
            id: "sub-9280::batch_1", subscriptionId: sub.id, subscriptionName: sub.name,
            subscriptionType: .tvbox, key: "batch_1", name: "}`);return{page:l,pagecount:1", api: "https://invalid2.example/", apiType: 1
        )
        let validCatPaw = SiteConfig(
            id: "sub-9280::nodejs_guazi", subscriptionId: sub.id, subscriptionName: sub.name,
            subscriptionType: .tvbox, key: "nodejs_guazi", name: "瓜子|秒播", api: "/spider/guazi/3",
            baseUrl: sub.url, apiType: 14
        )

        var doc = CinemaStoreDocument()
        doc.subscriptions = [sub]
        doc.cachedSites[sub.id] = [garbage1, garbage2, validCatPaw]
        doc.lastSiteId = garbage1.id
        let encoded = try JSONEncoder().encode(doc)
        try encoded.write(to: tempDir.appendingPathComponent("cinema-store.json"), options: .atomic)

        let reloaded = LocalStore(storageDirectory: tempDir)
        let kept = reloaded.document.cachedSites[sub.id] ?? []
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(kept.first?.key, "nodejs_guazi")
        XCTAssertEqual(kept.first?.apiType, 14)
        XCTAssertNil(reloaded.document.lastSiteId)
    }
}

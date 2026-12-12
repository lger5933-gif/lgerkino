import XCTest
@testable import Lgerkino

final class DandanplayAuthTests: XCTestCase {
    func testNormalizeBaseURLRepairsCommonTypos() {
        XCTAssertEqual(DandanplayAuth.normalizeBaseURL("https//api.dandanplay.net"), "https://api.dandanplay.net")
        XCTAssertEqual(DandanplayAuth.normalizeBaseURL("https:/api.dandanplay.net"), "https://api.dandanplay.net")
        XCTAssertEqual(DandanplayAuth.normalizeBaseURL("  https://api.dandanplay.net/  "), "https://api.dandanplay.net")
        XCTAssertEqual(DandanplayAuth.normalizeBaseURL("api.dandanplay.net"), "https://api.dandanplay.net")
        XCTAssertEqual(DandanplayAuth.normalizeBaseURL("https://danmu.local/api/v2/"), "https://danmu.local")
        XCTAssertEqual(DandanplayAuth.normalizeBaseURL("http//192.168.1.5:9321"), "http://192.168.1.5:9321")
    }

    func testSignatureMatchesDocumentedAlgorithm() {
        // base64(sha256("your_app_id" + "1735660800" + "/api/v2/comment/123450001" + "your_app_secret"))
        let sig = DandanplayAuth.signature(
            appId: "your_app_id",
            timestamp: 1_735_660_800,
            path: "/api/v2/comment/123450001",
            appSecret: "your_app_secret"
        )
        XCTAssertEqual(sig, "MNBT8iOsIplI/GSkJEAH3V1AlpTyH1aMPJ1nedenEsw=")
    }

    func testAuthorizeSignsPathWithoutQuery() throws {
        let url = try XCTUnwrap(URL(string: "https://api.dandanplay.net/api/v2/comment/123450001?withRelated=true"))
        var req = URLRequest(url: url)
        let creds = DandanplayCredentials(appId: "your_app_id", appSecret: "your_app_secret")
        DandanplayAuth.authorize(&req, credentials: creds, now: Date(timeIntervalSince1970: 1_735_660_800))
        XCTAssertEqual(req.value(forHTTPHeaderField: "X-AppId"), "your_app_id")
        XCTAssertEqual(req.value(forHTTPHeaderField: "X-Timestamp"), "1735660800")
        XCTAssertEqual(req.value(forHTTPHeaderField: "X-Signature"), "MNBT8iOsIplI/GSkJEAH3V1AlpTyH1aMPJ1nedenEsw=")
        XCTAssertNil(req.value(forHTTPHeaderField: "X-AppSecret"))
    }

    func testOfficialHostDetection() throws {
        XCTAssertTrue(DandanplayAuth.isOfficialHost(try XCTUnwrap(URL(string: "https://api.dandanplay.net"))))
        XCTAssertFalse(DandanplayAuth.isOfficialHost(try XCTUnwrap(URL(string: "https://danmu.example.com"))))
    }

    func testKeywordCleanerAddsStrippedVariant() {
        let c = DanmuKeywordCleaner.candidates(for: "【4K】凡人修仙传 (2020) 国语")
        XCTAssertEqual(c.first, "【4K】凡人修仙传 (2020) 国语")
        XCTAssertEqual(c.last, "凡人修仙传")
    }
}

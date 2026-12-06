import XCTest
@testable import Lgerkino

final class BiliWbiAndProtobufTests: XCTestCase {
    // MARK: - Wbi Mixin Key & Signing Verification

    func testWbiKeyExtractionAndMixinKeyDerivation() {
        let imgURL = "https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png"
        let subURL = "https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png"

        let imgKey = BiliWbiSigner.extractKey(from: imgURL)
        let subKey = BiliWbiSigner.extractKey(from: subURL)
        XCTAssertEqual(imgKey, "7cd084941338484aae1ad9425b84077c")
        XCTAssertEqual(subKey, "4932caff0ff746eab6f01bf08b70ac45")

        // Known official Bilibili Wbi reference vector
        let mixin = BiliWbiSigner.makeMixinKey(imgKey: imgKey, subKey: subKey)
        XCTAssertEqual(mixin.count, 32)
        XCTAssertEqual(mixin, "ea1db124af3c7062474693fa704f4ff8")
    }

    func testWbiSigningSortsSanitizesAndProducesDeterministicWRid() {
        let imgKey = "7cd084941338484aae1ad9425b84077c"
        let subKey = "4932caff0ff746eab6f01bf08b70ac45"

        let signed = BiliWbiSigner.sign(
            params: [
                "foo": "114",
                "bar": "514",
                "baz": "1919810",
                "dirty": "hello!'()* world"
            ],
            imgKey: imgKey,
            subKey: subKey,
            timestamp: 1702204169
        )

        XCTAssertEqual(signed.wts, "1702204169")
        XCTAssertEqual(signed.wRid.count, 32)
        // Verify disallowed chars `!'()*` were stripped and space encoded as `%20`
        XCTAssertTrue(signed.queryString.contains("dirty=hello%20world"))
        // Verify keys are sorted alphabetically (`bar`, `baz`, `dirty`, `foo`, `wts`, `w_rid`)
        let barRange = signed.queryString.range(of: "bar=514")
        let bazRange = signed.queryString.range(of: "baz=1919810")
        let fooRange = signed.queryString.range(of: "foo=114")
        let wtsRange = signed.queryString.range(of: "wts=1702204169")
        XCTAssertNotNil(barRange)
        XCTAssertNotNil(bazRange)
        XCTAssertNotNil(fooRange)
        XCTAssertNotNil(wtsRange)
        XCTAssertLessThan(barRange!.lowerBound, bazRange!.lowerBound)
        XCTAssertLessThan(bazRange!.lowerBound, fooRange!.lowerBound)
        XCTAssertLessThan(fooRange!.lowerBound, wtsRange!.lowerBound)

        // Official Bilibili Wbi doc vector: foo=114, bar=514, baz=1919810, wts=1702204169
        let docSigned = BiliWbiSigner.sign(
            params: ["foo": "114", "bar": "514", "baz": "1919810"],
            imgKey: imgKey,
            subKey: subKey,
            timestamp: 1702204169
        )
        XCTAssertEqual(docSigned.wRid, "6149fdadf571698ca7e6a567265cd0ee")
    }

    // MARK: - Bilibili Protobuf seg.so Binary Decoder

    func testBiliProtobufParserDecodesScrollTopBottomColorsAndSkipsUnknownFields() throws {
        // Build a synthetic DmSegMobileReply containing 3 DanmakuElem entries + unknown outer fields
        let elem1 = encodeDanmakuElem(
            id: 1001,
            progressMs: 15_500,
            mode: 1,
            fontSize: 25,
            color: 0xFFFFFF,
            midHash: "u1",
            content: "4K HDR 丝滑起飞",
            weight: 8,
            idStr: "1001"
        )
        let elem2 = encodeDanmakuElem(
            id: 1002,
            progressMs: 4_200,
            mode: 5,
            fontSize: 28,
            color: 0xE5A95C,
            midHash: "u2",
            content: "顶部暖琥珀高能",
            weight: 9,
            idStr: "1002"
        )
        let elem3 = encodeDanmakuElem(
            id: 1003,
            progressMs: 9_800,
            mode: 4,
            fontSize: 22,
            color: 0x4EBA87,
            midHash: "u3",
            content: "底部绿色字幕弹幕",
            weight: 5,
            idStr: "1003"
        )
        let advancedElem = encodeDanmakuElem(
            id: 1004,
            progressMs: 12_000,
            mode: 7,
            fontSize: 25,
            color: 0xFFFFFF,
            midHash: "u4",
            content: "[0.5,0.5,\"scripted\"]",
            weight: 10,
            idStr: "1004"
        )

        var replyBytes: [UInt8] = []
        for elem in [elem1, elem2, elem3, advancedElem] {
            appendFieldBytes(&replyBytes, fieldNumber: 1, payload: elem)
        }
        // Unknown outer varint field #2 (`state = 0`) + unknown 64-bit field #99
        appendVarintField(&replyBytes, fieldNumber: 2, value: 0)
        replyBytes.append(UInt8((15 << 3) | 1)) // field 15 wireType 1 (fixed64)
        replyBytes.append(contentsOf: [UInt8](repeating: 0xAA, count: 8))

        let parsed = try BiliProtobufParser.parseSegment(data: Data(replyBytes))
        // Advanced mode 7 filtered out; remaining 3 sorted by timestamp
        XCTAssertEqual(parsed.count, 3)

        XCTAssertEqual(parsed[0].id, "bili-1002")
        XCTAssertEqual(parsed[0].time, 4.2, accuracy: 0.001)
        XCTAssertEqual(parsed[0].type, .top)
        XCTAssertEqual(parsed[0].color, "#E5A95C")
        XCTAssertEqual(parsed[0].text, "顶部暖琥珀高能")

        XCTAssertEqual(parsed[1].id, "bili-1003")
        XCTAssertEqual(parsed[1].time, 9.8, accuracy: 0.001)
        XCTAssertEqual(parsed[1].type, .bottom)
        XCTAssertEqual(parsed[1].color, "#4EBA87")

        XCTAssertEqual(parsed[2].id, "bili-1001")
        XCTAssertEqual(parsed[2].time, 15.5, accuracy: 0.001)
        XCTAssertEqual(parsed[2].type, .scroll)
        XCTAssertEqual(parsed[2].color, "#F5F6F8")
        XCTAssertEqual(parsed[2].text, "4K HDR 丝滑起飞")
    }

    func testBiliProtobufParserRejectsTruncatedBufferCleanly() {
        // Field 1 length-delimited claiming 50 bytes, but only 2 bytes follow
        let truncated = Data([0x0A, 50, 0x08, 0x01])
        XCTAssertThrowsError(try BiliProtobufParser.parseSegment(data: truncated))
    }

    // MARK: - DASH MPD Manifest Generation & Cookie Sharing

    func testDASHMPDGeneratorEscapesAmpersandsAndEmitsSegmentBase() {
        let video = BiliDashStream(
            qn: 120,
            baseUrl: "https://upos-sz-mirrorcos.bilivideo.com/v.m4s?e=123&uipk=5&nbs=1",
            backupUrls: ["https://backup.bilivideo.com/v.m4s?a=1&b=2"],
            bandwidth: 8_500_000,
            mimeType: "video/mp4",
            codecs: "hev1.1.6.L150.90",
            width: 3840,
            height: 2160,
            frameRate: "60",
            initRange: "0-980",
            indexRange: "981-2450",
            codecid: 12
        )
        let audio = BiliDashStream(
            qn: 30280,
            baseUrl: "https://upos-sz-mirrorcos.bilivideo.com/a.m4s?e=123&k=9",
            bandwidth: 192_000,
            mimeType: "audio/mp4",
            codecs: "mp4a.40.2",
            initRange: "0-850",
            indexRange: "851-1900",
            codecid: 0
        )

        let mpd = BiliMPDGenerator.generateMPD(video: video, audio: audio, durationSeconds: 245.5)
        XCTAssertTrue(mpd.contains(#"mediaPresentationDuration="PT245.500S""#))
        XCTAssertTrue(mpd.contains("v.m4s?e=123&amp;uipk=5&amp;nbs=1"))
        XCTAssertTrue(mpd.contains("backup.bilivideo.com/v.m4s?a=1&amp;b=2"))
        XCTAssertTrue(mpd.contains(#"indexRange="981-2450""#))
        XCTAssertTrue(mpd.contains(#"range="0-980""#))
        XCTAssertTrue(mpd.contains(#"contentType="audio""#))
        XCTAssertTrue(mpd.contains(#"codecs="mp4a.40.2""#))
    }

    // MARK: - ISO-BMFF `sidx` Parser & Local fMP4 HLS Playlist Builder

    func testSidxBoxParserAndHLSManifestBuilderProduceValidPlaylists() throws {
        // Synthesize a valid ISO-BMFF v0 `sidx` box with 2 subsegments (size = 32 header + 2*12 refs = 56 bytes)
        var sidx: [UInt8] = []
        func appendBE32(_ v: UInt32) {
            sidx.append(UInt8((v >> 24) & 0xFF))
            sidx.append(UInt8((v >> 16) & 0xFF))
            sidx.append(UInt8((v >> 8) & 0xFF))
            sidx.append(UInt8(v & 0xFF))
        }
        func appendBE16(_ v: UInt16) {
            sidx.append(UInt8((v >> 8) & 0xFF))
            sidx.append(UInt8(v & 0xFF))
        }

        appendBE32(56) // box size
        sidx.append(contentsOf: [0x73, 0x69, 0x64, 0x78]) // "sidx"
        appendBE32(0) // version 0 + flags 0
        appendBE32(1) // reference_ID
        appendBE32(90_000) // timescale (90kHz)
        appendBE32(0) // earliest_presentation_time
        appendBE32(0) // first_offset
        appendBE16(0) // reserved
        appendBE16(2) // reference_count = 2

        // Reference 1: 400_000 bytes, 4.0s (360_000 ticks)
        appendBE32(400_000)
        appendBE32(360_000)
        appendBE32(0x8000_0000)
        // Reference 2: 520_000 bytes, 5.5s (495_000 ticks)
        appendBE32(520_000)
        appendBE32(495_000)
        appendBE32(0x8000_0000)

        let indexStart: UInt64 = 1000
        let segments = BiliHLSManifestBuilder.parseSidxBox(data: Data(sidx), indexRangeStart: indexStart)
        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(segments[0].byteOffset, 1056)
        XCTAssertEqual(segments[0].byteLength, 400_000)
        XCTAssertEqual(segments[0].durationSeconds, 4.0, accuracy: 0.001)
        XCTAssertEqual(segments[1].byteOffset, 401_056)
        XCTAssertEqual(segments[1].byteLength, 520_000)
        XCTAssertEqual(segments[1].durationSeconds, 5.5, accuracy: 0.001)

        let mediaM3U8 = try XCTUnwrap(
            BiliHLSManifestBuilder.buildMediaPlaylist(
                streamURL: "http://127.0.0.1:42000/s/abc/video.m4s",
                initRange: "0-999",
                segments: segments
            )
        )
        XCTAssertTrue(mediaM3U8.contains("#EXT-X-VERSION:7"))
        XCTAssertTrue(mediaM3U8.contains("#EXT-X-TARGETDURATION:6"))
        XCTAssertTrue(mediaM3U8.contains(#"#EXT-X-MAP:URI="http://127.0.0.1:42000/s/abc/video.m4s",BYTERANGE="1000@0""#))
        XCTAssertTrue(mediaM3U8.contains("#EXT-X-BYTERANGE:400000@1056"))
        XCTAssertTrue(mediaM3U8.contains("#EXT-X-BYTERANGE:520000@401056"))
        XCTAssertTrue(mediaM3U8.contains("#EXT-X-ENDLIST"))

        let video = BiliDashStream(
            qn: 120,
            baseUrl: "https://cdn.bilivideo.com/v.m4s",
            bandwidth: 8_000_000,
            mimeType: "video/mp4",
            codecs: "hev1.1.6.L150.90",
            width: 3840,
            height: 2160,
            frameRate: "60000/1001",
            initRange: "0-999",
            indexRange: "1000-1055",
            codecid: 12
        )
        let audio = BiliDashStream(
            qn: 30280,
            baseUrl: "https://cdn.bilivideo.com/a.m4s",
            bandwidth: 192_000,
            mimeType: "audio/mp4",
            codecs: "mp4a.40.2",
            initRange: "0-800",
            indexRange: "801-900",
            codecid: 0
        )
        let masterM3U8 = BiliHLSManifestBuilder.buildMasterPlaylist(
            video: video,
            audio: audio,
            videoPlaylistURL: "http://127.0.0.1:42000/s/abc/video.m3u8",
            audioPlaylistURL: "http://127.0.0.1:42000/s/abc/audio.m3u8"
        )
        XCTAssertTrue(masterM3U8.contains(#"#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="bili-audio""#))
        XCTAssertTrue(masterM3U8.contains("RESOLUTION=3840x2160"))
        XCTAssertTrue(masterM3U8.contains("FRAME-RATE=59.940"))
        XCTAssertTrue(masterM3U8.contains(#"CODECS="hev1.1.6.L150.90,mp4a.40.2""#))
        XCTAssertTrue(masterM3U8.contains("http://127.0.0.1:42000/s/abc/video.m3u8"))
    }

    func testCookieHelperParsesAndExtractsPassportRedirectTokens() {
        let redirect = "https://www.bilibili.com/?DedeUserID=12345&DedeUserID__ckMd5=abcd&SESSDATA=sess_tok_99&bili_jct=csrf_777"
        let extracted = BiliCookieHelper.extractAuthCookies(redirectURLString: redirect, response: nil)
        XCTAssertEqual(extracted["DedeUserID"], "12345")
        XCTAssertEqual(extracted["SESSDATA"], "sess_tok_99")
        XCTAssertEqual(extracted["bili_jct"], "csrf_777")

        let serialized = BiliCookieHelper.serializeCookieMap(extracted)
        let roundTrip = BiliCookieHelper.parseCookieMap(from: serialized)
        XCTAssertEqual(roundTrip["SESSDATA"], "sess_tok_99")
        XCTAssertEqual(roundTrip["bili_jct"], "csrf_777")
    }

    @MainActor
    func testBilibiliKeychainRestoresAndSharesWithAngelLiveAndClearsOnLogout() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lgerkino-bili-share-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let service = "com.lgerkino.tests.bili.\(UUID().uuidString)"
        let keychain = KeychainStore(service: service)
        defer {
            try? keychain.delete(for: KeychainKey.bilibiliCookies.rawValue)
            try? keychain.delete(for: KeychainKey.bilibiliBuvid3.rawValue)
            try? keychain.delete(for: KeychainKey.angelLiveCookiesPrefix.rawValue + "bilibili")
        }

        let store = LocalStore(storageDirectory: tempDir)
        let angelMgr = AngelLiveManager(store: store, keychain: keychain)

        try keychain.setString("SESSDATA=demo_sess; bili_jct=demo_csrf; DedeUserID=999", for: KeychainKey.bilibiliCookies.rawValue)
        let client = BilibiliClient(keychain: keychain, angelLiveManager: angelMgr)
        XCTAssertTrue(client.isAuthenticated)
        XCTAssertEqual(client.csrfToken, "demo_csrf")
        XCTAssertTrue(angelMgr.resolvedCookie(for: "bilibili").contains("SESSDATA=demo_sess"))

        client.logout()
        XCTAssertFalse(client.isAuthenticated)
        XCTAssertEqual(angelMgr.resolvedCookie(for: "bilibili"), "")
    }

    // MARK: - Minimal Protobuf Wire Encoder for Test Vectors

    private func encodeVarint(_ value: UInt64) -> [UInt8] {
        var v = value
        var out: [UInt8] = []
        while true {
            var b = UInt8(v & 0x7F)
            v >>= 7
            if v != 0 { b |= 0x80 }
            out.append(b)
            if v == 0 { break }
        }
        return out
    }

    private func appendVarintField(_ out: inout [UInt8], fieldNumber: UInt64, value: UInt64) {
        out.append(contentsOf: encodeVarint((fieldNumber << 3) | 0))
        out.append(contentsOf: encodeVarint(value))
    }

    private func appendFieldBytes(_ out: inout [UInt8], fieldNumber: UInt64, payload: [UInt8]) {
        out.append(contentsOf: encodeVarint((fieldNumber << 3) | 2))
        out.append(contentsOf: encodeVarint(UInt64(payload.count)))
        out.append(contentsOf: payload)
    }

    private func encodeDanmakuElem(
        id: Int64,
        progressMs: Int32,
        mode: Int32,
        fontSize: Int32,
        color: UInt32,
        midHash: String,
        content: String,
        weight: Int32,
        idStr: String
    ) -> [UInt8] {
        var out: [UInt8] = []
        appendVarintField(&out, fieldNumber: 1, value: UInt64(bitPattern: id))
        appendVarintField(&out, fieldNumber: 2, value: UInt64(progressMs))
        appendVarintField(&out, fieldNumber: 3, value: UInt64(mode))
        appendVarintField(&out, fieldNumber: 4, value: UInt64(fontSize))
        appendVarintField(&out, fieldNumber: 5, value: UInt64(color))
        appendFieldBytes(&out, fieldNumber: 6, payload: Array(midHash.utf8))
        appendFieldBytes(&out, fieldNumber: 7, payload: Array(content.utf8))
        appendVarintField(&out, fieldNumber: 9, value: UInt64(weight))
        appendFieldBytes(&out, fieldNumber: 12, payload: Array(idStr.utf8))
        return out
    }
}

import Foundation
#if canImport(Network)
import Network
#endif

// MARK: - ISO-BMFF Segment Index (`sidx`) Parser & fMP4 HLS Playlist Builder

public struct BiliSidxSegment: Equatable, Sendable {
    public let byteOffset: UInt64
    public let byteLength: UInt64
    public let durationSeconds: Double

    public init(byteOffset: UInt64, byteLength: UInt64, durationSeconds: Double) {
        self.byteOffset = byteOffset
        self.byteLength = byteLength
        self.durationSeconds = durationSeconds
    }
}

public enum BiliHLSManifestBuilder {
    /// Parses a byte range string like `"0-980"` into `(start, end, length)`.
    public static func parseByteRange(_ range: String) -> (start: UInt64, end: UInt64, length: UInt64)? {
        let cleaned = range.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = cleaned.split(separator: "-")
        guard parts.count == 2,
              let start = UInt64(parts[0].trimmingCharacters(in: .whitespaces)),
              let end = UInt64(parts[1].trimmingCharacters(in: .whitespaces)),
              end >= start else {
            return nil
        }
        return (start, end, end - start + 1)
    }

    /// Parses an ISO/IEC 14496-12 `sidx` box payload (fetched via `Range: bytes=indexRange`) into exact fMP4 segments.
    public static func parseSidxBox(data: Data, indexRangeStart: UInt64) -> [BiliSidxSegment] {
        let bytes = [UInt8](data)
        guard bytes.count >= 32 else { return [] }

        // Locate the `sidx` box inside the fetched buffer (usually at offset 0).
        var boxStart = 0
        var boxSize: UInt64 = 0
        var found = false

        while boxStart + 8 <= bytes.count {
            let size32 = readUInt32BE(bytes, at: boxStart)
            let typeBytes = bytes[(boxStart + 4)..<(boxStart + 8)]
            var currentSize = UInt64(size32)
            var headerLen = 8
            if size32 == 1, boxStart + 16 <= bytes.count {
                currentSize = readUInt64BE(bytes, at: boxStart + 8)
                headerLen = 16
            } else if size32 == 0 {
                currentSize = UInt64(bytes.count - boxStart)
            }
            guard currentSize >= UInt64(headerLen) else { break }

            if typeBytes.elementsEqual([0x73, 0x69, 0x64, 0x78]) { // "sidx"
                boxSize = currentSize
                found = true
                break
            }

            if currentSize > UInt64(bytes.count - boxStart) { break }
            boxStart += Int(currentSize)
        }

        guard found else { return [] }
        let headerSize = readUInt32BE(bytes, at: boxStart) == 1 ? 16 : 8
        var cursor = boxStart + headerSize
        guard cursor + 12 <= bytes.count else { return [] }

        let version = bytes[cursor]
        cursor += 4 // version (1) + flags (3)
        cursor += 4 // reference_ID (4)
        let timescale = readUInt32BE(bytes, at: cursor)
        cursor += 4
        guard timescale > 0 else { return [] }

        let firstOffset: UInt64
        if version == 0 {
            guard cursor + 8 <= bytes.count else { return [] }
            // earliest_presentation_time (4) + first_offset (4)
            firstOffset = UInt64(readUInt32BE(bytes, at: cursor + 4))
            cursor += 8
        } else {
            guard cursor + 16 <= bytes.count else { return [] }
            // earliest_presentation_time (8) + first_offset (8)
            firstOffset = readUInt64BE(bytes, at: cursor + 8)
            cursor += 16
        }

        guard cursor + 4 <= bytes.count else { return [] }
        cursor += 2 // reserved (2)
        let refCount = Int(readUInt16BE(bytes, at: cursor))
        cursor += 2
        guard refCount > 0 else { return [] }

        // Per ISO 14496-12, `first_offset` is measured from the first byte after this `sidx` box.
        var runningOffset = indexRangeStart + UInt64(boxStart) + boxSize + firstOffset
        var segments: [BiliSidxSegment] = []
        segments.reserveCapacity(refCount)

        for _ in 0..<refCount {
            guard cursor + 12 <= bytes.count else { break }
            let word0 = readUInt32BE(bytes, at: cursor)
            let refType = (word0 >> 31) & 1
            let refSize = UInt64(word0 & 0x7FFF_FFFF)
            let subsegDur = readUInt32BE(bytes, at: cursor + 4)
            cursor += 12

            if refType == 0 && refSize > 0 {
                let dur = max(0.01, Double(subsegDur) / Double(timescale))
                segments.append(
                    BiliSidxSegment(
                        byteOffset: runningOffset,
                        byteLength: refSize,
                        durationSeconds: dur
                    )
                )
            }
            runningOffset += refSize
        }

        return segments
    }

    /// Generates an RFC 8216 HLS v7 Master Playlist pairing video & optional separate audio media playlists.
    public static func buildMasterPlaylist(
        video: BiliDashStream,
        audio: BiliDashStream?,
        videoPlaylistURL: String,
        audioPlaylistURL: String?
    ) -> String {
        var lines: [String] = [
            "#EXTM3U",
            "#EXT-X-VERSION:7",
            "#EXT-X-INDEPENDENT-SEGMENTS"
        ]

        let hasAudio = (audio != nil && audioPlaylistURL != nil)
        if let audio, let audioPlaylistURL {
            let audioName = audio.audioQualityLabel.replacingOccurrences(of: "\"", with: "")
            lines.append(
                #"#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="bili-audio",NAME="\#(audioName)",DEFAULT=YES,AUTOSELECT=YES,URI="\#(audioPlaylistURL)""#
            )
        }

        var attrs: [String] = []
        let totalBandwidth = max(video.bandwidth, 500_000) + (audio?.bandwidth ?? 0)
        attrs.append("BANDWIDTH=\(totalBandwidth)")
        if video.width > 0 && video.height > 0 {
            attrs.append("RESOLUTION=\(video.width)x\(video.height)")
        }
        if let fps = parseFrameRate(video.frameRate), fps > 0 {
            attrs.append(String(format: "FRAME-RATE=%.3f", fps))
        }
        let codecList = [video.codecs, hasAudio ? (audio?.codecs ?? "") : ""]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !codecList.isEmpty {
            attrs.append(#"CODECS="\#(codecList.joined(separator: ","))""#)
        }
        if hasAudio {
            attrs.append(#"AUDIO="bili-audio""#)
        }

        lines.append("#EXT-X-STREAM-INF:\(attrs.joined(separator: ","))")
        lines.append(videoPlaylistURL)
        return lines.joined(separator: "\n") + "\n"
    }

    /// Generates an RFC 8216 HLS v7 fMP4 Media Playlist using `#EXT-X-MAP` + `#EXT-X-BYTERANGE` segments.
    public static func buildMediaPlaylist(
        streamURL: String,
        initRange: String,
        segments: [BiliSidxSegment]
    ) -> String? {
        guard let initParsed = parseByteRange(initRange), !segments.isEmpty else { return nil }
        let maxSegDur = segments.map(\.durationSeconds).max() ?? 4.0
        let targetDuration = max(1, Int(ceil(maxSegDur)))

        var lines: [String] = [
            "#EXTM3U",
            "#EXT-X-VERSION:7",
            "#EXT-X-TARGETDURATION:\(targetDuration)",
            "#EXT-X-MEDIA-SEQUENCE:0",
            "#EXT-X-PLAYLIST-TYPE:VOD",
            #"#EXT-X-MAP:URI="\#(streamURL)",BYTERANGE="\#(initParsed.length)@\#(initParsed.start)""#
        ]

        for seg in segments {
            lines.append(String(format: "#EXTINF:%.3f,", seg.durationSeconds))
            lines.append("#EXT-X-BYTERANGE:\(seg.byteLength)@\(seg.byteOffset)")
            lines.append(streamURL)
        }

        lines.append("#EXT-X-ENDLIST")
        return lines.joined(separator: "\n") + "\n"
    }

    private static func parseFrameRate(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let direct = Double(trimmed) { return direct }
        let parts = trimmed.split(separator: "/")
        if parts.count == 2, let num = Double(parts[0]), let den = Double(parts[1]), den > 0 {
            return num / den
        }
        return nil
    }

    private static func readUInt16BE(_ b: [UInt8], at idx: Int) -> UInt16 {
        (UInt16(b[idx]) << 8) | UInt16(b[idx + 1])
    }

    private static func readUInt32BE(_ b: [UInt8], at idx: Int) -> UInt32 {
        (UInt32(b[idx]) << 24)
            | (UInt32(b[idx + 1]) << 16)
            | (UInt32(b[idx + 2]) << 8)
            | UInt32(b[idx + 3])
    }

    private static func readUInt64BE(_ b: [UInt8], at idx: Int) -> UInt64 {
        let hi = UInt64(readUInt32BE(b, at: idx))
        let lo = UInt64(readUInt32BE(b, at: idx + 4))
        return (hi << 32) | lo
    }
}

// MARK: - Loopback HTTP Media Proxy for Bilibili DASH (fMP4 HLS) & Protected MP4 Streams

/// Lightweight loopback (`127.0.0.1`) HTTP/1.1 media server enabling BOTH Apple native `AVPlayer` (`KSAVPlayer`)
/// and `FFmpeg` (`KSMEPlayer`) to play Bilibili 4K/HDR DASH streams (separated video+audio `.m4s`) seamlessly
/// with automatic `Referer`/`User-Agent` injection, `Range` byte-serving, and backup CDN failover.
public final class BiliLocalMediaServer: @unchecked Sendable {
    public static let shared = BiliLocalMediaServer()

    public struct ProxiedMediaTarget: Sendable {
        public let primaryURL: String
        public let backupURLs: [String]
        public let contentType: String

        public var allCandidateURLs: [String] {
            var list: [String] = []
            if !primaryURL.isEmpty { list.append(primaryURL) }
            for b in backupURLs where !b.isEmpty && !list.contains(b) {
                list.append(b)
            }
            return list
        }
    }

    private struct SessionEntry {
        let id: String
        let createdAt: Date
        let headers: [String: String]
        let masterPlaylist: String?
        let videoPlaylist: String?
        let audioPlaylist: String?
        let mpdManifest: String?
        let videoTarget: ProxiedMediaTarget?
        let audioTarget: ProxiedMediaTarget?
        let durlTarget: ProxiedMediaTarget?
    }

    private struct CachedRangeEntry {
        let data: Data
        let header: String
        var accessTick: UInt64
    }

    private let stateLock = NSLock()
    private let cacheLock = NSLock()
    private let serverQueue = DispatchQueue(label: "com.lgerkino.bili-media-proxy", qos: .userInitiated)
    private var sessions: [String: SessionEntry] = [:]
    private var segmentCache: [String: CachedRangeEntry] = [:]
    private var segmentCacheBytes: Int = 0
    private var segmentCacheTick: UInt64 = 0
    private let maxSegmentCacheBytes: Int = 14 * 1024 * 1024
    private let upstreamSession: URLSession

    #if canImport(Network)
    private var listener: NWListener?
    private var listeningPort: UInt16 = 0
    #endif

    private init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.timeoutIntervalForRequest = 14
        cfg.timeoutIntervalForResource = 180
        cfg.httpMaximumConnectionsPerHost = 12
        self.upstreamSession = URLSession(configuration: cfg)
    }

    /// Ensures the loopback HTTP listener is running and returns its bound TCP port.
    public func ensureRunning() async -> UInt16? {
        #if canImport(Network)
        stateLock.lock()
        let existingPort = listeningPort
        let existingListener = listener
        stateLock.unlock()

        if existingPort > 0, existingListener != nil {
            return existingPort
        }

        return await withCheckedContinuation { continuation in
            serverQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: nil)
                    return
                }
                self.stateLock.lock()
                if self.listeningPort > 0, self.listener != nil {
                    let port = self.listeningPort
                    self.stateLock.unlock()
                    continuation.resume(returning: port)
                    return
                }
                self.stateLock.unlock()

                let params = NWParameters.tcp
                params.allowLocalEndpointReuse = true
                params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)

                guard let newListener = try? NWListener(using: params) else {
                    continuation.resume(returning: nil)
                    return
                }

                let resumeGuard = NSLock()
                var resumed = false
                let resumeOnce: (UInt16?) -> Void = { port in
                    resumeGuard.lock()
                    if resumed {
                        resumeGuard.unlock()
                        return
                    }
                    resumed = true
                    resumeGuard.unlock()
                    continuation.resume(returning: port)
                }

                newListener.stateUpdateHandler = { [weak self] state in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        let port = newListener.port?.rawValue ?? 0
                        self.stateLock.lock()
                        self.listeningPort = port
                        self.listener = newListener
                        self.stateLock.unlock()
                        resumeOnce(port > 0 ? port : nil)
                    case .failed, .cancelled:
                        self.stateLock.lock()
                        if self.listener === newListener {
                            self.listener = nil
                            self.listeningPort = 0
                        }
                        self.stateLock.unlock()
                        resumeOnce(nil)
                    default:
                        break
                    }
                }

                newListener.newConnectionHandler = { [weak self] connection in
                    self?.handleConnection(connection)
                }

                newListener.start(queue: self.serverQueue)
            }
        }
        #else
        return nil
        #endif
    }

    /// Registers a Bilibili DASH session (served as RFC 8216 fMP4 HLS when `sidx` segments are available,
    /// plus a proxied local MPD & optional `durl` MP4 fallback endpoint).
    public func registerDashSession(
        video: BiliDashStream,
        audio: BiliDashStream?,
        videoSegments: [BiliSidxSegment],
        audioSegments: [BiliSidxSegment],
        durlFallbackURL: String?,
        durationSeconds: TimeInterval,
        headers: [String: String]
    ) async -> (hlsMasterURL: URL?, durlProxyURL: URL?, mpdProxyURL: URL?) {
        guard let port = await ensureRunning() else {
            return (nil, nil, nil)
        }

        let sessionId = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased()
        let base = "http://127.0.0.1:\(port)/bili/\(sessionId)"
        let videoStreamURL = "\(base)/stream/video.m4s"
        let audioStreamURL = "\(base)/stream/audio.m4s"

        let videoPlaylist = BiliHLSManifestBuilder.buildMediaPlaylist(
            streamURL: videoStreamURL,
            initRange: video.initRange,
            segments: videoSegments
        )

        let audioPlaylist: String?
        if let audio, !audioSegments.isEmpty {
            audioPlaylist = BiliHLSManifestBuilder.buildMediaPlaylist(
                streamURL: audioStreamURL,
                initRange: audio.initRange,
                segments: audioSegments
            )
        } else {
            audioPlaylist = nil
        }

        let masterPlaylist: String?
        if videoPlaylist != nil {
            masterPlaylist = BiliHLSManifestBuilder.buildMasterPlaylist(
                video: video,
                audio: audioPlaylist != nil ? audio : nil,
                videoPlaylistURL: "\(base)/video.m3u8",
                audioPlaylistURL: audioPlaylist != nil ? "\(base)/audio.m3u8" : nil
            )
        } else {
            masterPlaylist = nil
        }

        // Also build a proxied MPD whose BaseURLs point to our local proxy (guaranteeing Referer + failover)
        let proxiedVideoStream = BiliDashStream(
            qn: video.qn,
            baseUrl: videoStreamURL,
            backupUrls: [],
            bandwidth: video.bandwidth,
            mimeType: video.mimeType,
            codecs: video.codecs,
            width: video.width,
            height: video.height,
            frameRate: video.frameRate,
            sar: video.sar,
            startWithSap: video.startWithSap,
            initRange: video.initRange,
            indexRange: video.indexRange,
            codecid: video.codecid
        )
        let proxiedAudioStream: BiliDashStream? = audio.map { a in
            BiliDashStream(
                qn: a.qn,
                baseUrl: audioStreamURL,
                backupUrls: [],
                bandwidth: a.bandwidth,
                mimeType: a.mimeType,
                codecs: a.codecs,
                width: a.width,
                height: a.height,
                frameRate: a.frameRate,
                sar: a.sar,
                startWithSap: a.startWithSap,
                initRange: a.initRange,
                indexRange: a.indexRange,
                codecid: a.codecid
            )
        }
        let mpdManifest = BiliMPDGenerator.generateMPD(
            video: proxiedVideoStream,
            audio: proxiedAudioStream,
            durationSeconds: durationSeconds
        )

        let durlTarget: ProxiedMediaTarget? = durlFallbackURL.flatMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return ProxiedMediaTarget(primaryURL: trimmed, backupURLs: [], contentType: "video/mp4")
        }

        let entry = SessionEntry(
            id: sessionId,
            createdAt: Date(),
            headers: headers,
            masterPlaylist: masterPlaylist,
            videoPlaylist: videoPlaylist,
            audioPlaylist: audioPlaylist,
            mpdManifest: mpdManifest,
            videoTarget: ProxiedMediaTarget(
                primaryURL: video.baseUrl,
                backupURLs: video.backupUrls,
                contentType: video.mimeType.isEmpty ? "video/mp4" : video.mimeType
            ),
            audioTarget: audio.map { a in
                ProxiedMediaTarget(
                    primaryURL: a.baseUrl,
                    backupURLs: a.backupUrls,
                    contentType: a.mimeType.isEmpty ? "audio/mp4" : a.mimeType
                )
            },
            durlTarget: durlTarget
        )

        storeSession(entry)

        return (
            hlsMasterURL: masterPlaylist != nil ? URL(string: "\(base)/master.m3u8") : nil,
            durlProxyURL: durlTarget != nil ? URL(string: "\(base)/stream/durl.mp4") : nil,
            mpdProxyURL: URL(string: "\(base)/manifest.mpd")
        )
    }

    /// Registers a direct `durl` MP4 / FLV stream behind the loopback proxy so Referer & User-Agent are always injected.
    public func registerDirectStream(
        primaryURL: String,
        backupURLs: [String] = [],
        headers: [String: String]
    ) async -> URL? {
        guard let port = await ensureRunning() else { return nil }
        let sessionId = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased()
        let isFLV = primaryURL.lowercased().contains(".flv")
        let ext = isFLV ? "flv" : "mp4"
        let contentType = isFLV ? "video/x-flv" : "video/mp4"

        let entry = SessionEntry(
            id: sessionId,
            createdAt: Date(),
            headers: headers,
            masterPlaylist: nil,
            videoPlaylist: nil,
            audioPlaylist: nil,
            mpdManifest: nil,
            videoTarget: nil,
            audioTarget: nil,
            durlTarget: ProxiedMediaTarget(primaryURL: primaryURL, backupURLs: backupURLs, contentType: contentType)
        )
        storeSession(entry)
        return URL(string: "http://127.0.0.1:\(port)/bili/\(sessionId)/stream/durl.\(ext)")
    }

    private func storeSession(_ entry: SessionEntry) {
        stateLock.lock()
        sessions[entry.id] = entry
        if sessions.count > 12 {
            let oldestKeys = sessions.values.sorted { $0.createdAt < $1.createdAt }.map(\.id)
            for k in oldestKeys.prefix(sessions.count - 8) {
                sessions.removeValue(forKey: k)
            }
        }
        stateLock.unlock()
    }

    private func session(for id: String) -> SessionEntry? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return sessions[id]
    }

    // MARK: - HTTP Connection Handling

    #if canImport(Network)
    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: serverQueue)
        receiveHTTPRequest(on: connection, buffer: Data())
    }

    private func receiveHTTPRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }
            var accumulated = buffer
            if let data { accumulated.append(data) }

            let separator = Data("\r\n\r\n".utf8)
            if let headerEnd = accumulated.range(of: separator) {
                let headerData = accumulated[..<headerEnd.lowerBound]
                if let headerText = String(data: headerData, encoding: .utf8) {
                    self.dispatchHTTPRequest(headerText: headerText, on: connection)
                } else {
                    self.sendSimpleResponse(on: connection, status: "400 Bad Request", contentType: "text/plain", body: Data())
                }
            } else if isComplete || accumulated.count > 65_536 {
                connection.cancel()
            } else {
                self.receiveHTTPRequest(on: connection, buffer: accumulated)
            }
        }
    }

    private func dispatchHTTPRequest(headerText: String, on connection: NWConnection) {
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendSimpleResponse(on: connection, status: "400 Bad Request", contentType: "text/plain", body: Data())
            return
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            sendSimpleResponse(on: connection, status: "400 Bad Request", contentType: "text/plain", body: Data())
            return
        }

        let method = String(parts[0]).uppercased()
        let rawPath = String(parts[1]).split(separator: "?").first.map(String.init) ?? String(parts[1])

        var reqHeaders: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
                let val = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                reqHeaders[key] = val
            }
        }

        // Route: /bili/<sessionId>/<resource...>
        let segments = rawPath.split(separator: "/").map(String.init)
        guard segments.count >= 3, segments[0] == "bili",
              let entry = session(for: segments[1]) else {
            sendSimpleResponse(on: connection, status: "404 Not Found", contentType: "text/plain", body: Data("Not Found".utf8))
            return
        }

        let resource = segments.dropFirst(2).joined(separator: "/")
        switch resource {
        case "master.m3u8":
            if let playlist = entry.masterPlaylist {
                sendSimpleResponse(
                    on: connection,
                    status: "200 OK",
                    contentType: "application/vnd.apple.mpegurl",
                    body: method == "HEAD" ? Data() : Data(playlist.utf8),
                    explicitContentLength: Data(playlist.utf8).count
                )
            } else {
                sendSimpleResponse(on: connection, status: "404 Not Found", contentType: "text/plain", body: Data())
            }
        case "video.m3u8":
            if let playlist = entry.videoPlaylist {
                sendSimpleResponse(
                    on: connection,
                    status: "200 OK",
                    contentType: "application/vnd.apple.mpegurl",
                    body: method == "HEAD" ? Data() : Data(playlist.utf8),
                    explicitContentLength: Data(playlist.utf8).count
                )
            } else {
                sendSimpleResponse(on: connection, status: "404 Not Found", contentType: "text/plain", body: Data())
            }
        case "audio.m3u8":
            if let playlist = entry.audioPlaylist {
                sendSimpleResponse(
                    on: connection,
                    status: "200 OK",
                    contentType: "application/vnd.apple.mpegurl",
                    body: method == "HEAD" ? Data() : Data(playlist.utf8),
                    explicitContentLength: Data(playlist.utf8).count
                )
            } else {
                sendSimpleResponse(on: connection, status: "404 Not Found", contentType: "text/plain", body: Data())
            }
        case "manifest.mpd":
            if let mpd = entry.mpdManifest {
                sendSimpleResponse(
                    on: connection,
                    status: "200 OK",
                    contentType: "application/dash+xml",
                    body: method == "HEAD" ? Data() : Data(mpd.utf8),
                    explicitContentLength: Data(mpd.utf8).count
                )
            } else {
                sendSimpleResponse(on: connection, status: "404 Not Found", contentType: "text/plain", body: Data())
            }
        case "stream/video.m4s":
            if let target = entry.videoTarget {
                proxyUpstream(cachePrefix: "\(entry.id)::v", target: target, headers: entry.headers, method: method, rangeHeader: reqHeaders["range"], on: connection)
            } else {
                sendSimpleResponse(on: connection, status: "404 Not Found", contentType: "text/plain", body: Data())
            }
        case "stream/audio.m4s":
            if let target = entry.audioTarget {
                proxyUpstream(cachePrefix: "\(entry.id)::a", target: target, headers: entry.headers, method: method, rangeHeader: reqHeaders["range"], on: connection)
            } else {
                sendSimpleResponse(on: connection, status: "404 Not Found", contentType: "text/plain", body: Data())
            }
        case "stream/durl.mp4", "stream/durl.flv":
            if let target = entry.durlTarget {
                proxyUpstream(cachePrefix: "\(entry.id)::d", target: target, headers: entry.headers, method: method, rangeHeader: reqHeaders["range"], on: connection)
            } else {
                sendSimpleResponse(on: connection, status: "404 Not Found", contentType: "text/plain", body: Data())
            }
        default:
            sendSimpleResponse(on: connection, status: "404 Not Found", contentType: "text/plain", body: Data())
        }
    }

    private func sendSimpleResponse(
        on connection: NWConnection,
        status: String,
        contentType: String,
        body: Data,
        explicitContentLength: Int? = nil
    ) {
        let len = explicitContentLength ?? body.count
        let header = "HTTP/1.1 \(status)\r\n"
            + "Content-Type: \(contentType)\r\n"
            + "Content-Length: \(len)\r\n"
            + "Access-Control-Allow-Origin: *\r\n"
            + "Cache-Control: no-cache\r\n"
            + "Connection: close\r\n\r\n"
        var payload = Data(header.utf8)
        payload.append(body)
        connection.send(content: payload, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func lookupCachedSegment(key: String) -> (header: String, data: Data)? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        guard var hit = segmentCache[key] else { return nil }
        segmentCacheTick &+= 1
        hit.accessTick = segmentCacheTick
        segmentCache[key] = hit
        return (hit.header, hit.data)
    }

    private func storeCachedSegment(key: String, header: String, data: Data) {
        guard !data.isEmpty, data.count <= 3 * 1024 * 1024 else { return }
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let old = segmentCache[key] {
            segmentCacheBytes -= old.data.count
        }
        segmentCacheTick &+= 1
        segmentCache[key] = CachedRangeEntry(data: data, header: header, accessTick: segmentCacheTick)
        segmentCacheBytes += data.count

        if segmentCacheBytes > maxSegmentCacheBytes {
            let sorted = segmentCache.sorted { $0.value.accessTick < $1.value.accessTick }
            for (k, v) in sorted {
                guard segmentCacheBytes > (maxSegmentCacheBytes * 3) / 4 else { break }
                segmentCache.removeValue(forKey: k)
                segmentCacheBytes -= v.data.count
            }
        }
    }

    public func clearSegmentCache() {
        cacheLock.lock()
        segmentCache.removeAll()
        segmentCacheBytes = 0
        cacheLock.unlock()
    }

    private func proxyUpstream(
        cachePrefix: String,
        target: ProxiedMediaTarget,
        headers: [String: String],
        method: String,
        rangeHeader: String?,
        on connection: NWConnection
    ) {
        Task { [weak self] in
            guard let self else {
                connection.cancel()
                return
            }

            // Instant 0ms RAM cache hit for repeated init/sidx/scrubbing byte ranges
            if method == "GET", let rangeHeader, Self.isSmallByteRange(rangeHeader) {
                let cacheKey = "\(cachePrefix)::\(rangeHeader)"
                if let cached = self.lookupCachedSegment(key: cacheKey) {
                    var payload = Data(cached.header.utf8)
                    payload.append(cached.data)
                    _ = await self.sendAsync(data: payload, isComplete: true, on: connection)
                    connection.cancel()
                    return
                }
            }

            let candidates = target.allCandidateURLs
            guard !candidates.isEmpty else {
                self.sendSimpleResponse(on: connection, status: "502 Bad Gateway", contentType: "text/plain", body: Data())
                return
            }

            for candidate in candidates {
                guard let url = URL(string: candidate) else { continue }
                var req = URLRequest(url: url, timeoutInterval: 18)
                req.httpMethod = method == "HEAD" ? "HEAD" : "GET"
                for (k, v) in headers {
                    req.setValue(v, forHTTPHeaderField: k)
                }
                if let rangeHeader, !rangeHeader.isEmpty {
                    req.setValue(rangeHeader, forHTTPHeaderField: "Range")
                }

                do {
                    if method == "HEAD" {
                        let (_, resp) = try await self.upstreamSession.data(for: req)
                        guard let http = resp as? HTTPURLResponse, (200..<400).contains(http.statusCode) else {
                            continue
                        }
                        let respHeader = self.buildProxyResponseHeader(http: http, fallbackContentType: target.contentType)
                        _ = await self.sendAsync(data: Data(respHeader.utf8), isComplete: true, on: connection)
                        connection.cancel()
                        return
                    }

                    // For small HLS fMP4 byte-range segments (e.g. initRange / sidx / 2-6s segments <= 8MB),
                    // `URLSession.data(for:)` transfers directly in native C/CFNetwork buffers at full wire speed.
                    if let rangeHeader, Self.isSmallByteRange(rangeHeader) {
                        let (data, resp) = try await self.upstreamSession.data(for: req)
                        guard let http = resp as? HTTPURLResponse, (200..<400).contains(http.statusCode) else {
                            continue
                        }
                        let respHeader = self.buildProxyResponseHeader(
                            http: http,
                            fallbackContentType: target.contentType,
                            fallbackContentLength: data.count
                        )
                        self.storeCachedSegment(key: "\(cachePrefix)::\(rangeHeader)", header: respHeader, data: data)
                        var payload = Data(respHeader.utf8)
                        payload.append(data)
                        _ = await self.sendAsync(data: payload, isComplete: true, on: connection)
                        connection.cancel()
                        return
                    }

                    // For large/open-ended ranges (e.g., full durl MP4 or seeked stream), stream chunk-by-chunk via URLSessionDataDelegate.
                    let streamed = await self.streamCandidate(
                        request: req,
                        fallbackContentType: target.contentType,
                        on: connection
                    )
                    if streamed {
                        connection.cancel()
                        return
                    }
                } catch {
                    if case .cancelled = connection.state { return }
                    continue
                }
            }

            self.sendSimpleResponse(on: connection, status: "502 Bad Gateway", contentType: "text/plain", body: Data())
        }
    }

    private static func isSmallByteRange(_ rangeHeader: String) -> Bool {
        let lower = rangeHeader.lowercased().replacingOccurrences(of: "bytes=", with: "").trimmingCharacters(in: .whitespaces)
        let parts = lower.split(separator: "-")
        guard parts.count == 2,
              let start = UInt64(parts[0]),
              let end = UInt64(parts[1]),
              end >= start else {
            return false
        }
        return (end - start + 1) <= 8 * 1024 * 1024
    }

    private func streamCandidate(
        request: URLRequest,
        fallbackContentType: String,
        on connection: NWConnection
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            let bridge = StreamingProxyBridge(
                connection: connection,
                fallbackContentType: fallbackContentType,
                headerBuilder: { [weak self] http, ct in
                    self?.buildProxyResponseHeader(http: http, fallbackContentType: ct, fallbackContentLength: nil) ?? ""
                },
                onFinish: { didSendHeaders in
                    continuation.resume(returning: didSendHeaders)
                }
            )
            bridge.start(request: request)
        }
    }

    private func buildProxyResponseHeader(
        http: HTTPURLResponse,
        fallbackContentType: String,
        fallbackContentLength: Int? = nil
    ) -> String {
        let statusLine: String
        switch http.statusCode {
        case 206: statusLine = "206 Partial Content"
        case 200: statusLine = "200 OK"
        default: statusLine = "\(http.statusCode) OK"
        }

        let contentType = http.value(forHTTPHeaderField: "Content-Type") ?? fallbackContentType
        var header = "HTTP/1.1 \(statusLine)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Accept-Ranges: bytes\r\n"
        if let contentLength = http.value(forHTTPHeaderField: "Content-Length"), !contentLength.isEmpty {
            header += "Content-Length: \(contentLength)\r\n"
        } else if let fallbackContentLength {
            header += "Content-Length: \(fallbackContentLength)\r\n"
        }
        if let contentRange = http.value(forHTTPHeaderField: "Content-Range"), !contentRange.isEmpty {
            header += "Content-Range: \(contentRange)\r\n"
        }
        header += "Connection: close\r\n\r\n"
        return header
    }

    private func sendAsync(data: Data, isComplete: Bool, on connection: NWConnection) async -> Bool {
        await withCheckedContinuation { continuation in
            connection.send(content: data, isComplete: isComplete, completion: .contentProcessed { error in
                continuation.resume(returning: error == nil)
            })
        }
    }
    #endif
}

#if canImport(Network)
/// Shared pooled URLSession multiplexer for Bilibili streaming proxy connections:
/// - Reuses TCP/TLS connections across segments instead of allocating a new URLSession per request.
/// - Preserves custom headers (Referer/User-Agent/Cookie) across 302 CDN redirects.
/// - Applies backpressure (`suspend()` / `resume()`) based on `NWConnection.send(.contentProcessed)`
///   so paused playback never accumulates unbounded RAM.
private final class BiliStreamingSessionHub: NSObject, URLSessionDataDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = BiliStreamingSessionHub()

    private let lock = NSLock()
    private var bridges: [Int: StreamingProxyBridge] = [:]
    private var originalHeadersByTask: [Int: [String: String]] = [:]
    private(set) lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.httpMaximumConnectionsPerHost = 12
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 7200
        return URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }()

    func register(_ bridge: StreamingProxyBridge, task: URLSessionDataTask, headers: [String: String]) {
        lock.lock()
        bridges[task.taskIdentifier] = bridge
        originalHeadersByTask[task.taskIdentifier] = headers
        lock.unlock()
    }

    func unregister(taskId: Int) {
        lock.lock()
        bridges.removeValue(forKey: taskId)
        originalHeadersByTask.removeValue(forKey: taskId)
        lock.unlock()
    }

    private func bridge(for taskId: Int) -> StreamingProxyBridge? {
        lock.lock()
        defer { lock.unlock() }
        return bridges[taskId]
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var redirected = request
        lock.lock()
        let savedHeaders = originalHeadersByTask[task.taskIdentifier] ?? [:]
        lock.unlock()
        for (k, v) in savedHeaders where redirected.value(forHTTPHeaderField: k) == nil {
            redirected.setValue(v, forHTTPHeaderField: k)
        }
        completionHandler(redirected)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let b = bridge(for: dataTask.taskIdentifier) else {
            completionHandler(.cancel)
            return
        }
        b.handleResponse(dataTask: dataTask, response: response, completionHandler: completionHandler)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        bridge(for: dataTask.taskIdentifier)?.handleData(dataTask: dataTask, data: data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let taskId = task.taskIdentifier
        let b = bridge(for: taskId)
        unregister(taskId: taskId)
        b?.handleComplete(error: error)
    }
}

private final class StreamingProxyBridge: @unchecked Sendable {
    private let connection: NWConnection
    private let fallbackContentType: String
    private let headerBuilder: (HTTPURLResponse, String) -> String
    private let onFinish: (Bool) -> Void

    private var dataTask: URLSessionDataTask?
    private var didSendHeaders = false
    private var finished = false
    private var inFlightSendBytes: Int = 0
    private var isTaskSuspended: Bool = false
    private let highWaterMarkBytes = 256 * 1024
    private let lowWaterMarkBytes = 96 * 1024
    private let lock = NSLock()

    init(
        connection: NWConnection,
        fallbackContentType: String,
        headerBuilder: @escaping (HTTPURLResponse, String) -> String,
        onFinish: @escaping (Bool) -> Void
    ) {
        self.connection = connection
        self.fallbackContentType = fallbackContentType
        self.headerBuilder = headerBuilder
        self.onFinish = onFinish
    }

    func start(request: URLRequest) {
        let hub = BiliStreamingSessionHub.shared
        let task = hub.session.dataTask(with: request)
        lock.lock()
        self.dataTask = task
        lock.unlock()
        hub.register(self, task: task, headers: request.allHTTPHeaderFields ?? [:])

        connection.stateUpdateHandler = { [weak self, weak task] state in
            if case .cancelled = state {
                task?.cancel()
                self?.completeOnce(didSend: true)
            } else if case .failed = state {
                task?.cancel()
                self?.completeOnce(didSend: true)
            }
        }
        task.resume()
    }

    private func completeOnce(didSend: Bool) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let task = dataTask
        dataTask = nil
        if isTaskSuspended {
            isTaskSuspended = false
            task?.resume()
        }
        lock.unlock()
        if let task {
            BiliStreamingSessionHub.shared.unregister(taskId: task.taskIdentifier)
        }
        onFinish(didSend)
    }

    func handleResponse(
        dataTask: URLSessionDataTask,
        response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode) else {
            completionHandler(.cancel)
            completeOnce(didSend: false)
            return
        }
        lock.lock()
        didSendHeaders = true
        lock.unlock()
        let headerStr = headerBuilder(http, fallbackContentType)
        connection.send(content: Data(headerStr.utf8), isComplete: false, completion: .contentProcessed { [weak self] err in
            if err != nil {
                dataTask.cancel()
                self?.completeOnce(didSend: true)
            }
        })
        completionHandler(.allow)
    }

    func handleData(dataTask: URLSessionDataTask, data: Data) {
        guard !data.isEmpty else { return }
        if case .cancelled = connection.state {
            dataTask.cancel()
            completeOnce(didSend: true)
            return
        }

        let byteCount = data.count
        var shouldSuspend = false
        lock.lock()
        inFlightSendBytes += byteCount
        if !isTaskSuspended && inFlightSendBytes >= highWaterMarkBytes {
            isTaskSuspended = true
            shouldSuspend = true
        }
        lock.unlock()
        if shouldSuspend {
            dataTask.suspend()
        }

        connection.send(content: data, isComplete: false, completion: .contentProcessed { [weak self] err in
            guard let self else { return }
            if err != nil {
                dataTask.cancel()
                self.completeOnce(didSend: true)
                return
            }
            var shouldResume = false
            self.lock.lock()
            self.inFlightSendBytes = max(0, self.inFlightSendBytes - byteCount)
            if self.isTaskSuspended && self.inFlightSendBytes <= self.lowWaterMarkBytes && !self.finished {
                self.isTaskSuspended = false
                shouldResume = true
            }
            self.lock.unlock()
            if shouldResume {
                dataTask.resume()
            }
        })
    }

    func handleComplete(error: Error?) {
        lock.lock()
        let sentHeaders = didSendHeaders
        lock.unlock()
        if sentHeaders {
            connection.send(content: Data(), isComplete: true, completion: .contentProcessed { [weak self] _ in
                self?.completeOnce(didSend: true)
            })
        } else {
            completeOnce(didSend: false)
        }
    }
}
#endif

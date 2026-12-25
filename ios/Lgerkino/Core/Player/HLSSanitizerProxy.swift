import Foundation
import Network

// MARK: - Pure Algorithmic HLS M3U8 Ad-Discontinuity Sanitizer

public struct HLSSanitizationResult: Equatable, Sendable {
    public let sanitizedPlaylist: String
    public let removedSegmentCount: Int
    public let removedDiscontinuityBlocks: Int
    public let totalOriginalSegments: Int
}

public enum HLSM3U8Sanitizer {
    private static let adKeywords: [String] = [
        "ad_", "/ads/", "advert", "preroll", "midroll", "guanggao", "promo_", "sponsor"
    ]

    /// Rewrites `URI="..."` attributes inside `#EXT-X-KEY`, `#EXT-X-MAP`, `#EXT-X-MEDIA`,
    /// `#EXT-X-I-FRAME-STREAM-INF` tags against `baseURL` (and optionally passes `.m3u8` URIs through `subPlaylistRewriter`).
    private static func rewriteTagURIAttribute(
        in line: String,
        baseURL: URL?,
        subPlaylistRewriter: ((URL) -> String?)? = nil
    ) -> String {
        guard let baseURL,
              line.hasPrefix("#EXT-X-KEY")
                || line.hasPrefix("#EXT-X-MAP")
                || line.hasPrefix("#EXT-X-MEDIA")
                || line.hasPrefix("#EXT-X-I-FRAME-STREAM-INF") else {
            return line
        }
        guard let range = line.range(of: "URI=\"") else { return line }
        let afterPrefix = range.upperBound
        guard let endQuote = line[afterPrefix...].firstIndex(of: "\"") else { return line }
        let rawURI = String(line[afterPrefix..<endQuote])
        guard !rawURI.isEmpty, let resolvedURL = URL(string: rawURI, relativeTo: baseURL)?.absoluteURL else {
            return line
        }
        let isSubPlaylist = resolvedURL.pathExtension.lowercased() == "m3u8"
            || resolvedURL.absoluteString.lowercased().contains(".m3u8")
        let replacement: String
        if isSubPlaylist, let rewriter = subPlaylistRewriter, let proxied = rewriter(resolvedURL) {
            replacement = proxied
        } else {
            replacement = resolvedURL.absoluteString
        }
        return String(line[..<afterPrefix]) + replacement + String(line[endQuote...])
    }

    /// Strips `#EXT-X-DISCONTINUITY` inserted ad blocks from VOD HLS playlists while preserving legitimate content segments.
    /// Also resolves relative segment URIs, `#EXT-X-KEY` / `#EXT-X-MAP` / `#EXT-X-MEDIA` `URI="..."` attributes,
    /// and optionally rewrites Master Playlist child `.m3u8` streams through `subPlaylistRewriter`.
    public static func sanitize(
        playlist: String,
        baseURL: URL? = nil,
        subPlaylistRewriter: ((URL) -> String?)? = nil
    ) -> HLSSanitizationResult {
        let rawLines = playlist
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        // Master playlists (containing #EXT-X-STREAM-INF): resolve URI="..." attributes AND route variant playlists via subPlaylistRewriter.
        if rawLines.contains(where: { $0.hasPrefix("#EXT-X-STREAM-INF") }) {
            let resolved = rawLines.map { line -> String in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty { return line }
                if trimmed.hasPrefix("#") {
                    return rewriteTagURIAttribute(in: trimmed, baseURL: baseURL, subPlaylistRewriter: subPlaylistRewriter)
                }
                guard let baseURL, let absURL = URL(string: trimmed, relativeTo: baseURL)?.absoluteURL else {
                    return line
                }
                if let rewriter = subPlaylistRewriter, let proxied = rewriter(absURL) {
                    return proxied
                }
                return absURL.absoluteString
            }
            return HLSSanitizationResult(
                sanitizedPlaylist: resolved.joined(separator: "\n"),
                removedSegmentCount: 0,
                removedDiscontinuityBlocks: 0,
                totalOriginalSegments: 0
            )
        }

        // Partition into header + discontinuity-separated blocks of segments
        struct SegmentEntry {
            let tags: [String]
            let uri: String
            let resolvedURI: String
            let duration: Double
            let host: String
            let pathPrefix: String
        }

        struct SegmentBlock {
            let hasLeadingDiscontinuity: Bool
            var segments: [SegmentEntry]
        }

        var headerLines: [String] = []
        var trailerLines: [String] = []
        var blocks: [SegmentBlock] = []
        var currentBlock = SegmentBlock(hasLeadingDiscontinuity: false, segments: [])
        var pendingTags: [String] = []
        var seenFirstSegmentOrDiscontinuity = false

        for line in rawLines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            if trimmed == "#EXT-X-ENDLIST" {
                trailerLines.append(trimmed)
                continue
            }

            if trimmed == "#EXT-X-DISCONTINUITY" {
                seenFirstSegmentOrDiscontinuity = true
                if !currentBlock.segments.isEmpty {
                    blocks.append(currentBlock)
                }
                currentBlock = SegmentBlock(hasLeadingDiscontinuity: true, segments: [])
                continue
            }

            if trimmed.hasPrefix("#") {
                let rewritten = rewriteTagURIAttribute(in: trimmed, baseURL: baseURL, subPlaylistRewriter: subPlaylistRewriter)
                if !seenFirstSegmentOrDiscontinuity && !trimmed.hasPrefix("#EXTINF:") && !trimmed.hasPrefix("#EXT-X-KEY:") && !trimmed.hasPrefix("#EXT-X-MAP:") && !trimmed.hasPrefix("#EXT-X-BYTERANGE:") {
                    headerLines.append(rewritten)
                } else {
                    pendingTags.append(rewritten)
                }
            } else {
                seenFirstSegmentOrDiscontinuity = true
                let resolved = baseURL.flatMap { URL(string: trimmed, relativeTo: $0)?.absoluteString } ?? trimmed
                let parsedURL = URL(string: resolved)
                let host = (parsedURL?.host ?? "").lowercased()
                let pathComps = parsedURL?.pathComponents.dropLast() ?? []
                let prefix = pathComps.prefix(3).joined(separator: "/")
                let dur = parseExtInfDuration(from: pendingTags)

                currentBlock.segments.append(
                    SegmentEntry(
                        tags: pendingTags,
                        uri: trimmed,
                        resolvedURI: resolved,
                        duration: dur,
                        host: host,
                        pathPrefix: prefix
                    )
                )
                pendingTags.removeAll(keepingCapacity: true)
            }
        }
        if !currentBlock.segments.isEmpty {
            blocks.append(currentBlock)
        }

        let totalSegments = blocks.reduce(0) { $0 + $1.segments.count }
        guard blocks.count > 1, totalSegments > 0 else {
            // Single contiguous block: resolve URIs and return intact
            var output = headerLines
            for block in blocks {
                for seg in block.segments {
                    output.append(contentsOf: seg.tags)
                    output.append(seg.resolvedURI)
                }
            }
            output.append(contentsOf: trailerLines)
            return HLSSanitizationResult(
                sanitizedPlaylist: output.joined(separator: "\n"),
                removedSegmentCount: 0,
                removedDiscontinuityBlocks: 0,
                totalOriginalSegments: totalSegments
            )
        }

        // Determine dominant main-content host & path prefix by total segment count
        var hostCounts: [String: Int] = [:]
        var prefixCounts: [String: Int] = [:]
        for block in blocks {
            for seg in block.segments {
                if !seg.host.isEmpty { hostCounts[seg.host, default: 0] += 1 }
                if !seg.pathPrefix.isEmpty { prefixCounts[seg.pathPrefix, default: 0] += 1 }
            }
        }
        let dominantHost = hostCounts.max(by: { $0.value < $1.value })?.key ?? ""
        let dominantPrefix = prefixCounts.max(by: { $0.value < $1.value })?.key ?? ""

        var keptBlocks: [SegmentBlock] = []
        var removedSegments = 0
        var removedBlocks = 0

        for block in blocks {
            let blockCount = block.segments.count
            let blockDuration = block.segments.reduce(0.0) { $0 + $1.duration }
            let hasAdKeyword = block.segments.contains { seg in
                let lower = seg.resolvedURI.lowercased()
                return adKeywords.contains(where: { lower.contains($0) })
            }
            let allHostForeign = !dominantHost.isEmpty && block.segments.allSatisfy { !$0.host.isEmpty && $0.host != dominantHost }
            let allPrefixForeign = !dominantPrefix.isEmpty && block.segments.allSatisfy { !$0.pathPrefix.isEmpty && $0.pathPrefix != dominantPrefix }
            let isShortAdCluster = blockCount <= 8 && (blockDuration <= 45.0 || blockDuration == 0)

            // Strip discontinuity block if it's clearly an ad splice:
            // 1. Contains explicit ad URL token, OR
            // 2. Short discontinuity cluster (<= 8 segments / <= 45s) on a foreign host or foreign path prefix
            let isAdBlock = block.hasLeadingDiscontinuity && (
                hasAdKeyword ||
                (isShortAdCluster && (allHostForeign || (allPrefixForeign && blockCount <= 6)))
            )

            if isAdBlock {
                removedBlocks += 1
                removedSegments += blockCount
            } else {
                keptBlocks.append(block)
            }
        }

        // Safety guard: never strip everything
        if keptBlocks.isEmpty {
            keptBlocks = blocks
            removedBlocks = 0
            removedSegments = 0
        }

        var output = headerLines
        for (idx, block) in keptBlocks.enumerated() {
            if idx > 0 && block.hasLeadingDiscontinuity {
                output.append("#EXT-X-DISCONTINUITY")
            }
            for seg in block.segments {
                output.append(contentsOf: seg.tags)
                output.append(seg.resolvedURI)
            }
        }
        output.append(contentsOf: trailerLines)

        return HLSSanitizationResult(
            sanitizedPlaylist: output.joined(separator: "\n"),
            removedSegmentCount: removedSegments,
            removedDiscontinuityBlocks: removedBlocks,
            totalOriginalSegments: totalSegments
        )
    }

    private static func parseExtInfDuration(from tags: [String]) -> Double {
        for tag in tags where tag.hasPrefix("#EXTINF:") {
            let body = tag.dropFirst("#EXTINF:".count)
            let numStr = body.split(separator: ",").first.map(String.init) ?? ""
            if let val = Double(numStr.trimmingCharacters(in: .whitespaces)) {
                return val
            }
        }
        return 0
    }
}

// MARK: - Playback Drop Recovery State Machine

public enum PlaybackDropRecoveryState: Equatable, Sendable {
    case idle
    case recovering(fromSource: String, toSource: String, attempt: Int, maxAttempts: Int)
    case recovered(sourceName: String)
    case exhausted(reason: String)
}

public struct PlaybackDropRecoveryPlanner: Sendable {
    public private(set) var attemptedSiteIds: Set<String>
    public let maxAttempts: Int

    public init(initialSiteId: String, maxAttempts: Int = 3) {
        self.attemptedSiteIds = [initialSiteId]
        self.maxAttempts = max(1, maxAttempts)
    }

    /// Selects the next untried alternative source with the highest match score.
    public mutating func nextCandidate(from alternatives: [VodItem]) -> VodItem? {
        guard attemptedSiteIds.count <= maxAttempts else { return nil }
        for alt in alternatives {
            if !attemptedSiteIds.contains(alt.siteId) {
                attemptedSiteIds.insert(alt.siteId)
                return alt
            }
        }
        return nil
    }

    public var currentAttemptNumber: Int {
        max(1, attemptedSiteIds.count - 1)
    }
}

// MARK: - Local Loopback HLS Sanitizer Proxy Server

public actor HLSSanitizerProxy {
    public static let shared = HLSSanitizerProxy()

    private struct ProxyRegistration {
        let upstreamURL: URL
        let headers: [String: String]
        var lastAccess: Date
    }

    private var listener: NWListener?
    private var port: UInt16 = 0
    private var registrations: [String: ProxyRegistration] = [:]
    private let queue = DispatchQueue(label: "com.lgerkino.hls.sanitizer.proxy", qos: .userInitiated)
    private let session: URLSession

    public init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        cfg.timeoutIntervalForRequest = 12
        self.session = URLSession(configuration: cfg)
    }

    private func registerToken(for upstreamURL: URL, headers: [String: String]) -> String {
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        registrations[token] = ProxyRegistration(
            upstreamURL: upstreamURL,
            headers: headers,
            lastAccess: Date()
        )
        if registrations.count > 48 {
            // Evict strictly oldest entries by LRU timestamp so active playback tokens are never evicted.
            let sorted = registrations.sorted { $0.value.lastAccess < $1.value.lastAccess }
            let removeCount = registrations.count - 36
            for (key, _) in sorted.prefix(removeCount) where key != token {
                registrations.removeValue(forKey: key)
            }
        }
        return token
    }

    /// Registers an upstream `.m3u8` URL and returns a local `http://127.0.0.1:<port>/hls/<token>.m3u8` URL.
    public func sanitizedURL(for upstreamURL: URL, headers: [String: String] = [:]) async -> URL? {
        let ext = upstreamURL.pathExtension.lowercased()
        let absLower = upstreamURL.absoluteString.lowercased()
        guard ext == "m3u8" || absLower.contains(".m3u8") else {
            return nil
        }

        do {
            try await ensureStarted()
        } catch {
            return nil
        }
        guard port > 0 else { return nil }

        let token = registerToken(for: upstreamURL, headers: headers)
        return URL(string: "http://127.0.0.1:\(port)/hls/\(token).m3u8")
    }

    private func invalidateListener() {
        listener?.cancel()
        listener = nil
        port = 0
    }

    private func ensureStarted() async throws {
        if listener != nil && port > 0 { return }

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let newListener = try NWListener(using: params, on: .any)

        let boundPort: UInt16 = try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            newListener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    if !resumed {
                        resumed = true
                        continuation.resume(returning: newListener.port?.rawValue ?? 0)
                    }
                case .failed(let err):
                    if !resumed {
                        resumed = true
                        continuation.resume(throwing: err)
                    } else {
                        Task { await self?.invalidateListener() }
                    }
                case .cancelled:
                    if resumed {
                        Task { await self?.invalidateListener() }
                    }
                default:
                    break
                }
            }
            newListener.newConnectionHandler = { [weak self] connection in
                Task {
                    await self?.handleConnection(connection)
                }
            }
            newListener.start(queue: self.queue)
        }

        self.listener = newListener
        self.port = boundPort
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveHTTPHeader(on: connection, buffer: Data())
    }

    /// Accumulates TCP bytes until the full HTTP header delimiter `\r\n\r\n` arrives.
    private nonisolated func receiveHTTPHeader(on connection: NWConnection, buffer: Data) {
        let delimiter = Data("\r\n\r\n".utf8)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            guard let self, error == nil else {
                connection.cancel()
                return
            }
            var accumulated = buffer
            if let data, !data.isEmpty {
                accumulated.append(data)
            }
            if accumulated.range(of: delimiter) != nil || isComplete || accumulated.count >= 16_384 {
                guard let requestStr = String(data: accumulated, encoding: .utf8), !requestStr.isEmpty else {
                    connection.cancel()
                    return
                }
                Task {
                    await self.respond(requestString: requestStr, on: connection)
                }
            } else {
                self.receiveHTTPHeader(on: connection, buffer: accumulated)
            }
        }
    }

    private func respond(requestString: String, on connection: NWConnection) async {
        guard let firstLine = requestString.components(separatedBy: "\r\n").first else {
            sendResponse(status: "400 Bad Request", contentType: "text/plain", body: Data(), headOnly: false, on: connection)
            return
        }
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2 else {
            sendResponse(status: "400 Bad Request", contentType: "text/plain", body: Data(), headOnly: false, on: connection)
            return
        }
        let method = String(parts[0]).uppercased()
        let rawPath = String(parts[1])
        let path = rawPath.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawPath
        guard path.hasPrefix("/hls/"), path.hasSuffix(".m3u8") else {
            sendResponse(status: "404 Not Found", contentType: "text/plain", body: Data(), headOnly: method == "HEAD", on: connection)
            return
        }
        let token = String(path.dropFirst("/hls/".count).dropLast(".m3u8".count))
        guard var reg = registrations[token] else {
            sendResponse(status: "404 Not Found", contentType: "text/plain", body: Data(), headOnly: method == "HEAD", on: connection)
            return
        }
        reg.lastAccess = Date()
        registrations[token] = reg

        var req = URLRequest(url: reg.upstreamURL)
        req.timeoutInterval = 12
        for (k, v) in reg.headers {
            req.setValue(v, forHTTPHeaderField: k)
        }

        do {
            let (data, response) = try await session.data(for: req)
            let finalURL = response.url ?? reg.upstreamURL
            guard let text = String(data: data, encoding: .utf8) else {
                sendResponse(status: "200 OK", contentType: "application/vnd.apple.mpegurl", body: data, headOnly: method == "HEAD", on: connection)
                return
            }
            let currentPort = self.port
            let regHeaders = reg.headers
            var childRegistrations: [(String, URL)] = []
            let result = HLSM3U8Sanitizer.sanitize(
                playlist: text,
                baseURL: finalURL,
                subPlaylistRewriter: { childURL in
                    let childToken = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
                    childRegistrations.append((childToken, childURL))
                    return "http://127.0.0.1:\(currentPort)/hls/\(childToken).m3u8"
                }
            )
            let now = Date()
            for (childToken, childURL) in childRegistrations {
                registrations[childToken] = ProxyRegistration(
                    upstreamURL: childURL,
                    headers: regHeaders,
                    lastAccess: now
                )
            }
            let outData = Data(result.sanitizedPlaylist.utf8)
            sendResponse(status: "200 OK", contentType: "application/vnd.apple.mpegurl; charset=utf-8", body: outData, headOnly: method == "HEAD", on: connection)
        } catch {
            sendResponse(status: "502 Bad Gateway", contentType: "text/plain", body: Data(error.localizedDescription.utf8), headOnly: method == "HEAD", on: connection)
        }
    }

    private func sendResponse(status: String, contentType: String, body: Data, headOnly: Bool, on connection: NWConnection) {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nConnection: close\r\nAccess-Control-Allow-Origin: *\r\n\r\n"
        var payload = Data(header.utf8)
        if !headOnly {
            payload.append(body)
        }
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}

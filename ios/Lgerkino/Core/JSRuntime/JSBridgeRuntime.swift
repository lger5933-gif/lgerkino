import Compression
import CryptoKit
import Foundation
import JavaScriptCore

// MARK: - Native Compression (Raw Deflate / Zlib / Gzip via Apple Compression Framework)

public enum NativeCompressionError: Error, LocalizedError, Equatable {
    case initFailed
    case invalidHeader(String)
    case corruptedStream
    case outputLimitExceeded

    public var errorDescription: String? {
        switch self {
        case .initFailed:
            return "无法初始化系统压缩/解压流"
        case .invalidHeader(let detail):
            return "压缩数据头格式无效：\(detail)"
        case .corruptedStream:
            return "压缩数据流损坏或解压失败"
        case .outputLimitExceeded:
            return "解压后数据超过安全内存上限"
        }
    }
}

public enum NativeCompression {
    /// Maximum decompressed output size (64 MB) to prevent zip-bomb / malformed danmu OOM on iOS.
    private static let maxOutputBytes = 64 * 1024 * 1024

    /// Decodes a raw RFC 1951 DEFLATE stream (ZIP method 8 & payload of zlib/gzip).
    public static func inflateRawDeflate(_ data: Data) throws -> Data {
        if data.isEmpty { return Data() }
        return try processStream(data: data, operation: COMPRESSION_STREAM_DECODE)
    }

    /// Encodes bytes as a raw RFC 1951 DEFLATE stream (useful for tests & ZIP generation).
    public static func deflateRaw(_ data: Data) throws -> Data {
        if data.isEmpty { return Data() }
        return try processStream(data: data, operation: COMPRESSION_STREAM_ENCODE)
    }

    /// Decodes an RFC 1950 zlib stream (2-byte header + raw deflate + 4-byte Adler-32).
    /// Falls back to raw deflate if the input omits the 2-byte zlib wrapper.
    public static func inflateZlib(_ data: Data) throws -> Data {
        if data.isEmpty { return Data() }
        let bytes = [UInt8](data)
        if bytes.count >= 6 {
            let cmf = bytes[0]
            let flg = bytes[1]
            let isDeflate = (cmf & 0x0F) == 8
            let headerCheck = ((Int(cmf) << 8) + Int(flg)) % 31 == 0
            if isDeflate && headerCheck {
                let hasDict = (flg & 0x20) != 0
                let headerSize = hasDict ? 6 : 2
                if bytes.count > headerSize {
                    let endIndex = bytes.count >= headerSize + 4 ? bytes.count - 4 : bytes.count
                    let payload = data.subdata(in: headerSize..<endIndex)
                    if let decoded = try? inflateRawDeflate(payload) {
                        return decoded
                    }
                    // Retry without trimming trailer in case trailing checksum was omitted
                    return try inflateRawDeflate(data.subdata(in: headerSize..<bytes.count))
                }
            }
        }
        return try inflateRawDeflate(data)
    }

    /// Encodes bytes into a standard RFC 1950 zlib stream (for testing & protocol interop).
    public static func compressZlib(_ data: Data) throws -> Data {
        let raw = try deflateRaw(data)
        var out = Data([0x78, 0x9C])
        out.append(raw)
        let adler = adler32(data)
        out.append(contentsOf: [
            UInt8((adler >> 24) & 0xFF),
            UInt8((adler >> 16) & 0xFF),
            UInt8((adler >> 8) & 0xFF),
            UInt8(adler & 0xFF)
        ])
        return out
    }

    /// Decodes an RFC 1952 gzip stream (10+ byte header + raw deflate + 8-byte CRC32/ISIZE).
    public static func inflateGzip(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.count >= 12 else {
            throw NativeCompressionError.invalidHeader("Gzip 数据长度不足")
        }
        guard bytes[0] == 0x1F, bytes[1] == 0x8B, bytes[2] == 0x08 else {
            throw NativeCompressionError.invalidHeader("缺少 Gzip 魔数 1F 8B 08")
        }

        let flags = bytes[3]
        var offset = 10

        // FEXTRA
        if (flags & 0x04) != 0 {
            guard offset + 2 <= bytes.count else {
                throw NativeCompressionError.invalidHeader("FEXTRA 长度截断")
            }
            let xlen = Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
            offset += 2 + xlen
        }
        // FNAME
        if (flags & 0x08) != 0 {
            while offset < bytes.count && bytes[offset] != 0 { offset += 1 }
            offset += 1
        }
        // FCOMMENT
        if (flags & 0x10) != 0 {
            while offset < bytes.count && bytes[offset] != 0 { offset += 1 }
            offset += 1
        }
        // FHCRC
        if (flags & 0x02) != 0 {
            offset += 2
        }

        guard offset < bytes.count else {
            throw NativeCompressionError.invalidHeader("Gzip 头部越界")
        }

        let payloadEnd = bytes.count >= offset + 8 ? bytes.count - 8 : bytes.count
        if payloadEnd > offset {
            let trimmed = data.subdata(in: offset..<payloadEnd)
            if let decoded = try? inflateRawDeflate(trimmed) {
                return decoded
            }
        }
        return try inflateRawDeflate(data.subdata(in: offset..<bytes.count))
    }

    /// Encodes bytes into a standard RFC 1952 gzip stream (for testing & protocol interop).
    public static func compressGzip(_ data: Data) throws -> Data {
        let raw = try deflateRaw(data)
        var out = Data([0x1F, 0x8B, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF])
        out.append(raw)
        let crc = crc32(data)
        let isize = UInt32(truncatingIfNeeded: data.count)
        out.append(contentsOf: [
            UInt8(crc & 0xFF),
            UInt8((crc >> 8) & 0xFF),
            UInt8((crc >> 16) & 0xFF),
            UInt8((crc >> 24) & 0xFF),
            UInt8(isize & 0xFF),
            UInt8((isize >> 8) & 0xFF),
            UInt8((isize >> 16) & 0xFF),
            UInt8((isize >> 24) & 0xFF)
        ])
        return out
    }

    private static func processStream(
        data: Data,
        operation: compression_stream_operation
    ) throws -> Data {
        let dummy = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer { dummy.deallocate() }

        var stream = compression_stream(
            dst_ptr: dummy,
            dst_size: 0,
            src_ptr: dummy,
            src_size: 0,
            state: nil
        )
        let initStatus = compression_stream_init(&stream, operation, COMPRESSION_ZLIB)
        guard initStatus == COMPRESSION_STATUS_OK else {
            throw NativeCompressionError.initFailed
        }
        defer { compression_stream_destroy(&stream) }

        let chunkSize = 32 * 1024
        let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { dstBuffer.deallocate() }

        var output = Data()
        let flags = Int32(COMPRESSION_STREAM_FINALIZE.rawValue)

        try data.withUnsafeBytes { rawBuf in
            guard let basePtr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return }
            stream.src_ptr = basePtr
            stream.src_size = rawBuf.count

            var status = COMPRESSION_STATUS_OK
            while status == COMPRESSION_STATUS_OK {
                stream.dst_ptr = dstBuffer
                stream.dst_size = chunkSize

                status = compression_stream_process(&stream, flags)
                let produced = chunkSize - stream.dst_size
                if produced > 0 {
                    if output.count + produced > maxOutputBytes {
                        throw NativeCompressionError.outputLimitExceeded
                    }
                    output.append(dstBuffer, count: produced)
                }

                if status == COMPRESSION_STATUS_ERROR {
                    throw NativeCompressionError.corruptedStream
                }
            }
        }

        return output
    }

    public static func adler32(_ data: Data) -> UInt32 {
        let mod: UInt32 = 65521
        var a: UInt32 = 1
        var b: UInt32 = 0
        for byte in data {
            a = (a + UInt32(byte)) % mod
            b = (b + a) % mod
        }
        return (b << 16) | a
    }

    public static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                let mask = UInt32(bitPattern: -Int32(crc & 1))
                crc = (crc >> 1) ^ (0xEDB8_8320 & mask)
            }
        }
        return ~crc
    }
}

// MARK: - Pure Swift ZIP Archive Extractor & Builder (Zero External Dependencies)

public enum NativeZipError: Error, LocalizedError, Equatable {
    case invalidArchive(String)
    case unsupportedCompressionMethod(UInt16, String)
    case unsafeEntryPath(String)

    public var errorDescription: String? {
        switch self {
        case .invalidArchive(let detail):
            return "无效的 ZIP 插件包：\(detail)"
        case .unsupportedCompressionMethod(let method, let entry):
            return "不支持的 ZIP 压缩方式 (\(method))：\(entry)"
        case .unsafeEntryPath(let entry):
            return "拦截到不安全的 ZIP 路径：\(entry)"
        }
    }
}

public enum NativeZipExtractor {
    /// Extracts a ZIP archive (Method 0 Stored & Method 8 Deflate) into `destinationDirectory`
    /// with strict zip-slip path traversal protection.
    public static func extract(data: Data, to destinationDirectory: URL) throws {
        let bytes = [UInt8](data)
        let minEOCDSize = 22
        guard bytes.count >= minEOCDSize else {
            throw NativeZipError.invalidArchive("文件过小，缺少 EOCD 目录头")
        }

        let maxSearch = min(bytes.count, 65535 + minEOCDSize)
        var eocdOffset = -1
        for i in stride(from: bytes.count - minEOCDSize, through: bytes.count - maxSearch, by: -1) {
            if readUInt32LE(bytes, at: i) == 0x0605_4B50 {
                eocdOffset = i
                break
            }
        }
        guard eocdOffset >= 0 else {
            throw NativeZipError.invalidArchive("未找到 EOCD 结束标志")
        }

        let totalEntries = Int(readUInt16LE(bytes, at: eocdOffset + 10))
        let centralDirOffset = Int(readUInt32LE(bytes, at: eocdOffset + 16))
        guard centralDirOffset >= 0, centralDirOffset <= bytes.count else {
            throw NativeZipError.invalidArchive("中央目录偏移越界")
        }

        let fm = FileManager.default
        let resolvedDest = destinationDirectory.standardizedFileURL
        try fm.createDirectory(at: resolvedDest, withIntermediateDirectories: true)
        let destPrefix = resolvedDest.path.hasSuffix("/") ? resolvedDest.path : resolvedDest.path + "/"

        var cursor = centralDirOffset
        for _ in 0..<totalEntries {
            guard cursor + 46 <= bytes.count, readUInt32LE(bytes, at: cursor) == 0x0201_4B50 else {
                throw NativeZipError.invalidArchive("中央目录条目头损坏")
            }

            let method = readUInt16LE(bytes, at: cursor + 10)
            let compressedSize = Int(readUInt32LE(bytes, at: cursor + 20))
            let fileNameLen = Int(readUInt16LE(bytes, at: cursor + 28))
            let extraLen = Int(readUInt16LE(bytes, at: cursor + 30))
            let commentLen = Int(readUInt16LE(bytes, at: cursor + 32))
            let localHeaderOffset = Int(readUInt32LE(bytes, at: cursor + 42))

            let nameStart = cursor + 46
            let nameEnd = nameStart + fileNameLen
            guard nameEnd <= bytes.count else {
                throw NativeZipError.invalidArchive("条目文件名长度越界")
            }
            let rawName = String(decoding: bytes[nameStart..<nameEnd], as: UTF8.self)
            cursor = nameEnd + extraLen + commentLen

            let normalizedRel = rawName
                .replacingOccurrences(of: "\\", with: "/")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))

            if normalizedRel.isEmpty { continue }
            let pathComponents = normalizedRel.split(separator: "/")
            if pathComponents.contains("..") {
                throw NativeZipError.unsafeEntryPath(rawName)
            }

            let outURL = resolvedDest.appendingPathComponent(normalizedRel).standardizedFileURL
            guard outURL.path.hasPrefix(destPrefix) || outURL.path == resolvedDest.path else {
                throw NativeZipError.unsafeEntryPath(rawName)
            }

            if rawName.hasSuffix("/") || rawName.hasSuffix("\\") {
                try fm.createDirectory(at: outURL, withIntermediateDirectories: true)
                continue
            }

            guard localHeaderOffset + 30 <= bytes.count,
                  readUInt32LE(bytes, at: localHeaderOffset) == 0x0403_4B50 else {
                throw NativeZipError.invalidArchive("本地文件头损坏: \(normalizedRel)")
            }

            let localNameLen = Int(readUInt16LE(bytes, at: localHeaderOffset + 26))
            let localExtraLen = Int(readUInt16LE(bytes, at: localHeaderOffset + 28))
            let dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen
            let dataEnd = dataStart + compressedSize
            guard dataStart >= 0, dataEnd <= bytes.count else {
                throw NativeZipError.invalidArchive("条目数据区越界: \(normalizedRel)")
            }

            let compressedSlice = data.subdata(in: dataStart..<dataEnd)
            let fileData: Data
            switch method {
            case 0:
                fileData = compressedSlice
            case 8:
                fileData = try NativeCompression.inflateRawDeflate(compressedSlice)
            default:
                throw NativeZipError.unsupportedCompressionMethod(method, normalizedRel)
            }

            try fm.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileData.write(to: outURL, options: .atomic)
        }
    }

    /// Creates a valid ZIP archive in memory (used by unit tests & plugin packaging verification).
    public static func createArchive(entries: [String: Data], compress: Bool = true) throws -> Data {
        var archive = Data()
        var centralDirectory = Data()
        var entryCount: UInt16 = 0

        for name in entries.keys.sorted() {
            guard let plain = entries[name] else { continue }
            let nameData = Data(name.utf8)
            let crc = NativeCompression.crc32(plain)
            let method: UInt16 = compress && !plain.isEmpty ? 8 : 0
            let payload = method == 8 ? try NativeCompression.deflateRaw(plain) : plain

            let localHeaderOffset = UInt32(archive.count)

            // Local file header (0x04034b50)
            appendUInt32LE(&archive, 0x0403_4B50)
            appendUInt16LE(&archive, 20)
            appendUInt16LE(&archive, 0)
            appendUInt16LE(&archive, method)
            appendUInt16LE(&archive, 0)
            appendUInt16LE(&archive, 0)
            appendUInt32LE(&archive, crc)
            appendUInt32LE(&archive, UInt32(payload.count))
            appendUInt32LE(&archive, UInt32(plain.count))
            appendUInt16LE(&archive, UInt16(nameData.count))
            appendUInt16LE(&archive, 0)
            archive.append(nameData)
            archive.append(payload)

            // Central directory header (0x02014b50)
            appendUInt32LE(&centralDirectory, 0x0201_4B50)
            appendUInt16LE(&centralDirectory, 20)
            appendUInt16LE(&centralDirectory, 20)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt16LE(&centralDirectory, method)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt32LE(&centralDirectory, crc)
            appendUInt32LE(&centralDirectory, UInt32(payload.count))
            appendUInt32LE(&centralDirectory, UInt32(plain.count))
            appendUInt16LE(&centralDirectory, UInt16(nameData.count))
            appendUInt16LE(&centralDirectory, 0)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt32LE(&centralDirectory, 0)
            appendUInt32LE(&centralDirectory, localHeaderOffset)
            centralDirectory.append(nameData)

            entryCount &+= 1
        }

        let centralDirOffset = UInt32(archive.count)
        archive.append(centralDirectory)

        // End of central directory (0x06054b50)
        appendUInt32LE(&archive, 0x0605_4B50)
        appendUInt16LE(&archive, 0)
        appendUInt16LE(&archive, 0)
        appendUInt16LE(&archive, entryCount)
        appendUInt16LE(&archive, entryCount)
        appendUInt32LE(&archive, UInt32(centralDirectory.count))
        appendUInt32LE(&archive, centralDirOffset)
        appendUInt16LE(&archive, 0)

        return archive
    }

    private static func readUInt16LE(_ bytes: [UInt8], at index: Int) -> UInt16 {
        UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8)
    }

    private static func readUInt32LE(_ bytes: [UInt8], at index: Int) -> UInt32 {
        UInt32(bytes[index])
            | (UInt32(bytes[index + 1]) << 8)
            | (UInt32(bytes[index + 2]) << 16)
            | (UInt32(bytes[index + 3]) << 24)
    }

    private static func appendUInt16LE(_ data: inout Data, _ value: UInt16) {
        data.append(contentsOf: [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)])
    }

    private static func appendUInt32LE(_ data: inout Data, _ value: UInt32) {
        data.append(contentsOf: [
            UInt8(value & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 24) & 0xFF)
        ])
    }
}

// MARK: - Angel Live JavaScriptCore Sandbox Runtime

public enum JSBridgeError: Error, LocalizedError {
    case contextCreationFailed
    case runtimeInvalidated
    case scriptEvaluationFailed(String)
    case pluginExportMissing(String)
    case pluginMethodMissing(String)
    case pluginThrown(code: String?, message: String)
    case invalidResultPayload

    public var errorDescription: String? {
        switch self {
        case .contextCreationFailed:
            return "JavaScriptCore 沙盒初始化失败"
        case .runtimeInvalidated:
            return "插件运行环境已释放，请重试"
        case .scriptEvaluationFailed(let detail):
            return "插件脚本执行异常：\(detail)"
        case .pluginExportMissing(let name):
            return "插件 \(name) 未导出 LiveParsePlugin 实例"
        case .pluginMethodMissing(let method):
            return "插件不支持方法 \(method)"
        case .pluginThrown(let code, let message):
            if let code, !code.isEmpty {
                if code == "AUTH_REQUIRED" {
                    return "该操作需要登录 Cookie，请在「插件源配置」填写对应平台 Cookie 后重试 (\(message))"
                }
                if code == "NOT_LIVE" {
                    return "主播当前未开播"
                }
            }
            return message
        case .invalidResultPayload:
            return "插件返回的数据结构无法解析"
        }
    }
}

/// Optional HTTP transport override used by unit tests to stub `Host.http.request` without real network I/O.
public typealias JSHttpTransport = @Sendable (URLRequest, Bool) async throws -> (Data, HTTPURLResponse)

private final class NoRedirectSessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// Isolated `JavaScriptCore` sandbox implementing the full Angel Live `Host.*` contract:
/// - `Host.http.request` (async Promise with headers, `platform_cookie` injection, `followRedirects`, `Set-Cookie`, binary base64)
/// - `Host.crypto` (`md5`, `base64Encode`, `base64Decode`)
/// - `Host.runtime` (`inflateZlib`, `inflateGzip`, `decompressGzip`)
/// - `Host.session` (`getCookieHeader`, `seedTransactionCookies`)
/// - `Host.makeError`, `Host.raise`, `Host.capabilities`
/// - Real timers (`setTimeout`/`clearTimeout`/`setInterval`/`clearInterval`), `URL`, `URLSearchParams`,
///   `TextEncoder`, `TextDecoder`, `atob`, `btoa`, `console`, `globalThis`/`self`/`window`.
public final class JSBridgeRuntime: @unchecked Sendable {
    public let platformId: String
    public let displayName: String

    private let queue: DispatchQueue
    private let cookieProvider: @Sendable (String) -> String
    private let httpTransport: JSHttpTransport?
    private let defaultSession: URLSession
    private let noRedirectSession: URLSession
    private let noRedirectDelegate: NoRedirectSessionDelegate
    /// Cookie-less session for `Host.http.probe` (reads the first bytes of a stream, then cancels).
    private let probeSession: URLSession

    private var vm: JSVirtualMachine?
    private var context: JSContext?
    private var isInvalidated = false
    private var nextCallSeq: Int = 1
    private var pendingCalls: [String: CheckedContinuation<Any, Error>] = [:]
    private var activeTimers: [Int: DispatchSourceTimer] = [:]
    private var nextTimerId: Int = 1
    private let exportedMethodsLock = NSLock()
    private var cachedExportedMethods: Set<String>?

    public init(
        platformId: String,
        displayName: String,
        session: URLSession = .shared,
        cookieProvider: @escaping @Sendable (String) -> String,
        httpTransport: JSHttpTransport? = nil
    ) throws {
        self.platformId = platformId.lowercased()
        self.displayName = displayName
        self.queue = DispatchQueue(label: "com.lgerkino.jsc.\(platformId.lowercased()).\(UUID().uuidString.prefix(6))")
        self.cookieProvider = cookieProvider
        self.httpTransport = httpTransport
        self.defaultSession = session

        let delegate = NoRedirectSessionDelegate()
        self.noRedirectDelegate = delegate
        let noRedirectCfg = URLSessionConfiguration.ephemeral
        noRedirectCfg.httpShouldSetCookies = false
        self.noRedirectSession = URLSession(configuration: noRedirectCfg, delegate: delegate, delegateQueue: nil)
        let probeCfg = URLSessionConfiguration.ephemeral
        probeCfg.httpShouldSetCookies = false
        probeCfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        probeCfg.httpMaximumConnectionsPerHost = 6
        self.probeSession = URLSession(configuration: probeCfg)

        var initError: Error?
        queue.sync {
            do {
                try self.setupContextOnQueue()
            } catch {
                initError = error
            }
        }
        if let initError {
            throw initError
        }
    }

    deinit {
        // Cannot capture [weak self] inside deinit because self is already deallocating;
        // release sessions, timers, and pending continuations directly.
        if !isInvalidated {
            isInvalidated = true
            for (_, timer) in activeTimers {
                timer.cancel()
            }
            activeTimers.removeAll()
            let pending = pendingCalls
            pendingCalls.removeAll()
            for (_, cont) in pending {
                cont.resume(throwing: JSBridgeError.runtimeInvalidated)
            }
            context = nil
            vm = nil
            noRedirectSession.invalidateAndCancel()
            probeSession.invalidateAndCancel()
        }
    }

    public func invalidate() {
        queue.async { [weak self] in
            guard let self, !self.isInvalidated else { return }
            self.isInvalidated = true
            for (_, timer) in self.activeTimers {
                timer.cancel()
            }
            self.activeTimers.removeAll()
            let pending = self.pendingCalls
            self.pendingCalls.removeAll()
            for (_, cont) in pending {
                cont.resume(throwing: JSBridgeError.runtimeInvalidated)
            }
            self.exportedMethodsLock.lock()
            self.cachedExportedMethods = []
            self.exportedMethodsLock.unlock()
            self.context = nil
            self.vm = nil
            self.noRedirectSession.invalidateAndCancel()
            self.probeSession.invalidateAndCancel()
        }
    }

    private func refreshExportedMethodsCacheOnQueue() {
        guard !self.isInvalidated, let ctx = self.context else { return }
        let names = ctx.evaluateScript("""
            (function() {
                if (typeof LiveParsePlugin !== 'object' || LiveParsePlugin === null) return [];
                var out = [];
                for (var k in LiveParsePlugin) {
                    if (typeof LiveParsePlugin[k] === 'function') out.push(k);
                }
                return out;
            })()
        """)?.toArray() as? [String] ?? []
        exportedMethodsLock.lock()
        cachedExportedMethods = Set(names)
        exportedMethodsLock.unlock()
    }

    /// Evaluates a preload or entry JS file inside the sandbox synchronously on the JS serial queue.
    public func evaluateScript(_ code: String, sourceName: String) throws {
        var capturedError: Error?
        queue.sync {
            guard !self.isInvalidated, let ctx = self.context else {
                capturedError = JSBridgeError.runtimeInvalidated
                return
            }
            ctx.exception = nil
            let sourceURL = URL(string: "lgerkino-plugin://\(self.platformId)/\(sourceName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sourceName)")
            _ = ctx.evaluateScript(code, withSourceURL: sourceURL)
            if let exc = ctx.exception {
                capturedError = Self.parseJSException(exc)
                ctx.exception = nil
            } else {
                self.refreshExportedMethodsCacheOnQueue()
            }
        }
        if let capturedError {
            throw capturedError
        }
    }

    /// Verifies `LiveParsePlugin` object was exported by the loaded plugin entry script.
    public func verifyPluginExport() throws {
        var valid = false
        queue.sync {
            guard !self.isInvalidated, let ctx = self.context else { return }
            let val = ctx.evaluateScript("typeof LiveParsePlugin === 'object' && LiveParsePlugin !== null")
            valid = val?.toBool() ?? false
            if valid {
                self.refreshExportedMethodsCacheOnQueue()
            }
        }
        if !valid {
            throw JSBridgeError.pluginExportMissing(displayName)
        }
    }

    /// Checks whether `LiveParsePlugin[methodName]` is defined as a function using the O(1) method cache
    /// (avoiding main-thread `queue.sync` stalls on high-frequency WebSocket danmu frames).
    public func hasPluginMethod(_ methodName: String) -> Bool {
        exportedMethodsLock.lock()
        if let cached = cachedExportedMethods {
            let hit = cached.contains(methodName)
            exportedMethodsLock.unlock()
            return hit
        }
        exportedMethodsLock.unlock()

        var exists = false
        queue.sync {
            guard !self.isInvalidated, let ctx = self.context else { return }
            self.refreshExportedMethodsCacheOnQueue()
            exportedMethodsLock.lock()
            if let cached = cachedExportedMethods {
                exists = cached.contains(methodName)
                exportedMethodsLock.unlock()
                return
            }
            exportedMethodsLock.unlock()
            let escaped = methodName.replacingOccurrences(of: "'", with: "\\'")
            exists = ctx.evaluateScript("typeof LiveParsePlugin !== 'undefined' && LiveParsePlugin !== null && typeof LiveParsePlugin['\(escaped)'] === 'function'")?.toBool() ?? false
        }
        return exists
    }

    /// Invokes an async or sync method on `LiveParsePlugin` with a JSON-serializable argument object
    /// and returns the JSON-deserialized result (`Dictionary`, `Array`, primitive, or `NSNull`).
    public func callPluginMethod(_ methodName: String, argument: Any? = nil) async throws -> Any {
        let argJSON: String
        if let argument {
            if JSONSerialization.isValidJSONObject(argument),
               let data = try? JSONSerialization.data(withJSONObject: argument),
               let str = String(data: data, encoding: .utf8) {
                argJSON = str
            } else if let strVal = argument as? String,
                      let data = try? JSONSerialization.data(withJSONObject: [strVal]),
                      let wrapped = String(data: data, encoding: .utf8) {
                // Unwrap single string JSON element
                argJSON = String(wrapped.dropFirst().dropLast())
            } else {
                argJSON = "{}"
            }
        } else {
            argJSON = "undefined"
        }

        return try await withCheckedThrowingContinuation { continuation in
            queue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: JSBridgeError.runtimeInvalidated)
                    return
                }
                guard !self.isInvalidated, let ctx = self.context else {
                    continuation.resume(throwing: JSBridgeError.runtimeInvalidated)
                    return
                }

                let callId = "call-\(self.nextCallSeq)"
                self.nextCallSeq &+= 1
                self.pendingCalls[callId] = continuation

                guard let invoker = ctx.objectForKeyedSubscript("__lgerkinoInvokePlugin") else {
                    self.pendingCalls.removeValue(forKey: callId)
                    continuation.resume(throwing: JSBridgeError.contextCreationFailed)
                    return
                }
                ctx.exception = nil
                invoker.call(withArguments: [callId, methodName, argJSON])
                if let exc = ctx.exception {
                    ctx.exception = nil
                    if let cont = self.pendingCalls.removeValue(forKey: callId) {
                        cont.resume(throwing: Self.parseJSException(exc))
                    }
                }
            }
        }
    }

    /// Syncs a cookie string into `LiveParsePlugin.setCookie` / `setCredential` / `clearCookie`.
    public func syncCookie(_ cookie: String) async {
        let trimmed = cookie.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            if hasPluginMethod("setCookie") {
                _ = try? await callPluginMethod("setCookie", argument: ["cookie": trimmed])
            } else if hasPluginMethod("setCredential") {
                _ = try? await callPluginMethod("setCredential", argument: ["cookie": trimmed])
            }
        } else {
            if hasPluginMethod("clearCookie") {
                _ = try? await callPluginMethod("clearCookie", argument: nil)
            } else if hasPluginMethod("clearCredential") {
                _ = try? await callPluginMethod("clearCredential", argument: nil)
            }
        }
    }

    // MARK: - Context Initialization & Native Bridges

    private func setupContextOnQueue() throws {
        guard let vm = JSVirtualMachine(), let ctx = JSContext(virtualMachine: vm) else {
            throw JSBridgeError.contextCreationFailed
        }
        self.vm = vm
        self.context = ctx

        ctx.exceptionHandler = { _, _ in
            // Exceptions are captured per-evaluation and per-Promise rejection
        }

        // 1. Native Console
        let logBlock: @convention(block) (String, String) -> Void = { _, _ in
            // Kept quiet in release; prevents unhandled console errors
        }
        ctx.setObject(logBlock, forKeyedSubscript: "__nativeLog" as NSString)

        // 2. Native MD5 (CryptoKit Insecure.MD5 — zero legacy CommonCrypto deprecation warnings)
        let md5Block: @convention(block) (String) -> String = { input in
            let digest = Insecure.MD5.hash(data: Data(input.utf8))
            return digest.map { String(format: "%02x", $0) }.joined()
        }
        ctx.setObject(md5Block, forKeyedSubscript: "__nativeMD5" as NSString)

        // 3. Native Base64 (UTF-8 and Latin-1 binary safe for atob/btoa)
        let b64EncodeUTF8: @convention(block) (String) -> String = { input in
            Data(input.utf8).base64EncodedString()
        }
        let b64DecodeUTF8: @convention(block) (String) -> String = { input in
            let clean = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let data = Data(base64Encoded: clean, options: .ignoreUnknownCharacters) else { return "" }
            return String(decoding: data, as: UTF8.self)
        }
        let b64EncodeLatin1: @convention(block) (String) -> String = { input in
            let bytes = input.unicodeScalars.map { UInt8($0.value & 0xFF) }
            return Data(bytes).base64EncodedString()
        }
        let b64DecodeLatin1: @convention(block) (String) -> String = { input in
            let clean = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let data = Data(base64Encoded: clean, options: .ignoreUnknownCharacters) else { return "" }
            return String(data.map { Character(UnicodeScalar($0)) })
        }
        ctx.setObject(b64EncodeUTF8, forKeyedSubscript: "__nativeBase64Encode" as NSString)
        ctx.setObject(b64DecodeUTF8, forKeyedSubscript: "__nativeBase64Decode" as NSString)
        ctx.setObject(b64EncodeLatin1, forKeyedSubscript: "__nativeBtoa" as NSString)
        ctx.setObject(b64DecodeLatin1, forKeyedSubscript: "__nativeAtob" as NSString)

        // 4. Native UTF-8 byte array codec (for TextEncoder / TextDecoder)
        let utf8Encode: @convention(block) (String) -> [NSNumber] = { input in
            Array(input.utf8).map { NSNumber(value: $0) }
        }
        let utf8Decode: @convention(block) (String) -> String = { base64Bytes in
            guard let data = Data(base64Encoded: base64Bytes) else { return "" }
            return String(decoding: data, as: UTF8.self)
        }
        ctx.setObject(utf8Encode, forKeyedSubscript: "__nativeUtf8Encode" as NSString)
        ctx.setObject(utf8Decode, forKeyedSubscript: "__nativeUtf8DecodeBase64" as NSString)

        // 5. Native Zlib / Gzip decompression (fast base64 byte transfer)
        let inflateZlibBlock: @convention(block) (String) -> String = { base64Input in
            guard let raw = Data(base64Encoded: base64Input),
                  let inflated = try? NativeCompression.inflateZlib(raw) else {
                return ""
            }
            return inflated.base64EncodedString()
        }
        let inflateGzipBlock: @convention(block) (String) -> String = { base64Input in
            guard let raw = Data(base64Encoded: base64Input),
                  let inflated = try? NativeCompression.inflateGzip(raw) else {
                return ""
            }
            return inflated.base64EncodedString()
        }
        ctx.setObject(inflateZlibBlock, forKeyedSubscript: "__nativeInflateZlibBase64" as NSString)
        ctx.setObject(inflateGzipBlock, forKeyedSubscript: "__nativeInflateGzipBase64" as NSString)

        // 6. Native Session Cookie Provider
        let platformDefault = self.platformId
        let provider = self.cookieProvider
        let cookieBlock: @convention(block) (String) -> String = { requestedPlatform in
            let pid = requestedPlatform.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return provider(pid.isEmpty ? platformDefault : pid)
        }
        ctx.setObject(cookieBlock, forKeyedSubscript: "__nativeGetCookie" as NSString)

        // 7. Native Real Timers (setTimeout / setInterval / clearTimer)
        let scheduleTimerBlock: @convention(block) (Double, Bool) -> Int = { [weak self] delayMs, repeats in
            guard let self, !self.isInvalidated else { return 0 }
            let timerId = self.nextTimerId
            self.nextTimerId &+= 1
            let clampedMs = max(0, min(delayMs.isFinite ? delayMs : 0, 300_000))
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            let deadline = DispatchTime.now() + .milliseconds(Int(clampedMs.rounded()))
            if repeats {
                let repeatMs = max(10, Int(clampedMs.rounded()))
                timer.schedule(deadline: deadline, repeating: .milliseconds(repeatMs))
            } else {
                timer.schedule(deadline: deadline, repeating: .never)
            }
            timer.setEventHandler { [weak self] in
                guard let self, !self.isInvalidated, let ctx = self.context else { return }
                if !repeats {
                    self.activeTimers.removeValue(forKey: timerId)?.cancel()
                }
                ctx.objectForKeyedSubscript("__lgerkinoFireTimer")?.call(withArguments: [timerId, !repeats])
            }
            self.activeTimers[timerId] = timer
            timer.resume()
            return timerId
        }
        let clearTimerBlock: @convention(block) (Int) -> Void = { [weak self] timerId in
            guard let self else { return }
            self.activeTimers.removeValue(forKey: timerId)?.cancel()
        }
        ctx.setObject(scheduleTimerBlock, forKeyedSubscript: "__nativeScheduleTimer" as NSString)
        ctx.setObject(clearTimerBlock, forKeyedSubscript: "__nativeClearTimer" as NSString)

        // 8. Native Async HTTP Bridge (`Host.http.request`)
        let httpBlock: @convention(block) (String, String) -> Void = { [weak self] reqId, reqJSON in
            guard let self else { return }
            self.handleNativeHTTPRequest(reqId: reqId, reqJSON: reqJSON)
        }
        ctx.setObject(httpBlock, forKeyedSubscript: "__nativeHttpRequest" as NSString)

        // 8b. Native stream probe (`Host.http.probe`): status + first N bytes, then cancel.
        // Live FLV never ends, so plugins cannot verify it with a normal GET.
        let probeBlock: @convention(block) (String, String) -> Void = { [weak self] reqId, reqJSON in
            guard let self else { return }
            self.handleNativeHTTPProbe(reqId: reqId, reqJSON: reqJSON)
        }
        ctx.setObject(probeBlock, forKeyedSubscript: "__nativeHttpProbe" as NSString)

        // 9. Native Plugin Call Completion Bridge
        let completeCallBlock: @convention(block) (String, String, String, String) -> Void = { [weak self] callId, okJSON, errCode, errMsg in
            guard let self else { return }
            guard let cont = self.pendingCalls.removeValue(forKey: callId) else { return }
            if !errMsg.isEmpty || !errCode.isEmpty {
                let normalized = Self.extractPluginError(code: errCode, message: errMsg)
                cont.resume(throwing: normalized)
                return
            }
            if okJSON == "__UNDEFINED__" {
                cont.resume(returning: NSNull())
                return
            }
            guard let data = okJSON.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
                cont.resume(throwing: JSBridgeError.invalidResultPayload)
                return
            }
            cont.resume(returning: parsed)
        }
        ctx.setObject(completeCallBlock, forKeyedSubscript: "__nativeCompleteCall" as NSString)

        // 10. Evaluate Bootstrap JS Polyfills & Host Object
        ctx.exception = nil
        ctx.evaluateScript(Self.bootstrapScript, withSourceURL: URL(string: "lgerkino-host://bootstrap.js"))
        if let exc = ctx.exception {
            ctx.exception = nil
            throw JSBridgeError.scriptEvaluationFailed(exc.toString() ?? "Bootstrap failed")
        }
    }

    private func handleNativeHTTPRequest(reqId: String, reqJSON: String) {
        let fallbackPlatform = self.platformId
        let provider = self.cookieProvider
        let transport = self.httpTransport
        let normalSession = self.defaultSession
        let manualRedirectSession = self.noRedirectSession

        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            do {
                guard let jsonData = reqJSON.data(using: .utf8),
                      let rawObj = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
                    throw JSBridgeError.invalidResultPayload
                }

                let hasEnvelope = rawObj["request"] is [String: Any]
                let envelope = hasEnvelope ? rawObj : nil
                let reqDict = (hasEnvelope ? (rawObj["request"] as? [String: Any]) : rawObj) ?? [:]

                guard let urlString = reqDict["url"] as? String,
                      let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                    throw URLError(.badURL)
                }

                let method = ((reqDict["method"] as? String) ?? "GET").uppercased()
                let timeoutSec = max(5.0, min(60.0, (reqDict["timeout"] as? Double) ?? 20.0))
                let followRedirects = (reqDict["followRedirects"] as? Bool) ?? true

                var urlReq = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeoutSec)
                urlReq.httpMethod = method

                var headerMap: [String: String] = [:]
                if let rawHeaders = reqDict["headers"] as? [String: Any] {
                    for (k, v) in rawHeaders {
                        if !(v is NSNull) {
                            headerMap[k] = "\(v)"
                        }
                    }
                }

                // A plugin may only use its own platform credential (never another plugin's vault entry).
                let envPlatform = fallbackPlatform
                // `authMode` is accepted both inside the `{request: …}` envelope and on the flat request object
                // (`Host.http.request({ url, authMode: "platform_cookie" })`, which is what plugins actually send).
                // Previously only the envelope form was read, so platform cookies were silently never injected.
                let authMode = (envelope?["authMode"] as? String)
                    ?? (reqDict["authMode"] as? String)
                    ?? (rawObj["authMode"] as? String)
                let hasExplicitCookie = headerMap.keys.contains { $0.lowercased() == "cookie" }
                if authMode == "platform_cookie" {
                    // Host-managed credential: never mix in cookies from the shared system jar.
                    urlReq.httpShouldHandleCookies = false
                    let storedCookie = provider(envPlatform)
                    if !storedCookie.isEmpty,
                       !hasExplicitCookie,
                       Self.platformCookieAllowed(host: url.host, platform: envPlatform) {
                        headerMap["Cookie"] = storedCookie
                    }
                } else if hasExplicitCookie {
                    // Plugin supplied its own Cookie header (e.g. anonymous ttwid): send exactly that.
                    urlReq.httpShouldHandleCookies = false
                }

                for (k, v) in headerMap {
                    urlReq.setValue(v, forHTTPHeaderField: k)
                }

                if let bodyBase64 = reqDict["bodyBase64"] as? String, !bodyBase64.isEmpty,
                   let decodedBody = Data(base64Encoded: bodyBase64) {
                    urlReq.httpBody = decodedBody
                } else if method != "GET", method != "HEAD", let rawBody = reqDict["body"], !(rawBody is NSNull) {
                    if let bodyStr = rawBody as? String {
                        urlReq.httpBody = Data(bodyStr.utf8)
                    } else if JSONSerialization.isValidJSONObject(rawBody),
                              let jsonBody = try? JSONSerialization.data(withJSONObject: rawBody) {
                        urlReq.httpBody = jsonBody
                    }
                }

                let data: Data
                let httpResp: HTTPURLResponse
                if let transport {
                    (data, httpResp) = try await transport(urlReq, followRedirects)
                } else {
                    let chosenSession = followRedirects ? normalSession : manualRedirectSession
                    var attemptData: Data?
                    var attemptResp: HTTPURLResponse?
                    var lastErr: Error = URLError(.badServerResponse)
                    let maxAttempts = (method == "GET" || method == "HEAD") ? 2 : 1
                    for attempt in 0..<maxAttempts {
                        do {
                            let (respData, resp) = try await chosenSession.data(for: urlReq)
                            guard let http = resp as? HTTPURLResponse else {
                                throw URLError(.badServerResponse)
                            }
                            attemptData = respData
                            attemptResp = http
                            break
                        } catch {
                            lastErr = error
                            if Task.isCancelled { throw error }
                            if attempt + 1 < maxAttempts,
                               let urlErr = error as? URLError,
                               [.networkConnectionLost, .timedOut, .cannotConnectToHost, .dnsLookupFailed].contains(urlErr.code) {
                                try? await Task.sleep(nanoseconds: 280_000_000)
                                continue
                            }
                            throw error
                        }
                    }
                    guard let resolvedData = attemptData, let resolvedHTTP = attemptResp else {
                        throw lastErr
                    }
                    data = resolvedData
                    httpResp = resolvedHTTP
                }

                var respHeaders: [String: String] = [:]
                var setCookies: [String] = []
                for (rawKey, rawVal) in httpResp.allHeaderFields {
                    let key = "\(rawKey)"
                    let val = "\(rawVal)"
                    respHeaders[key] = val
                    respHeaders[key.lowercased()] = val
                    if key.lowercased() == "set-cookie" {
                        setCookies.append(val)
                    }
                }
                if let respURL = httpResp.url {
                    let parsedCookies = HTTPCookie.cookies(
                        withResponseHeaderFields: httpResp.allHeaderFields.reduce(into: [String: String]()) { acc, item in
                            acc["\(item.key)"] = "\(item.value)"
                        },
                        for: respURL
                    )
                    if !parsedCookies.isEmpty {
                        let pairs = parsedCookies.map { "\($0.name)=\($0.value)" }
                        if setCookies.isEmpty {
                            setCookies = pairs
                        }
                        let joined = pairs.joined(separator: "; ")
                        if respHeaders["Set-Cookie"] == nil {
                            respHeaders["Set-Cookie"] = joined
                            respHeaders["set-cookie"] = joined
                        }
                    }
                }

                let finalURLStr = httpResp.url?.absoluteString ?? urlString
                let responsePayload: [String: Any] = [
                    "statusCode": httpResp.statusCode,
                    "status": httpResp.statusCode,
                    "url": finalURLStr,
                    "finalUrl": finalURLStr,
                    "finalURL": finalURLStr,
                    "headers": respHeaders,
                    "setCookies": setCookies,
                    "bodyText": String(decoding: data, as: UTF8.self),
                    "bodyBase64": data.base64EncodedString()
                ]

                let encoded = try JSONSerialization.data(withJSONObject: responsePayload)
                let responseJSON = String(decoding: encoded, as: UTF8.self)
                self.dispatchHTTPResolution(reqId: reqId, responseJSON: responseJSON, errorMessage: nil)
            } catch {
                self.dispatchHTTPResolution(reqId: reqId, responseJSON: nil, errorMessage: error.localizedDescription)
            }
        }
    }

    private func handleNativeHTTPProbe(reqId: String, reqJSON: String) {
        let transport = self.httpTransport
        let session = self.probeSession
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            var payload: [String: Any] = ["status": 0, "statusCode": 0, "bytesBase64": "", "headers": [String: String]()]
            do {
                guard let data = reqJSON.data(using: .utf8),
                      let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let urlString = obj["url"] as? String,
                      let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                    throw URLError(.badURL)
                }
                let timeout = max(2.0, min(15.0, (obj["timeout"] as? Double) ?? 6.0))
                let maxBytes = max(1, min(65_536, (obj["maxBytes"] as? Int) ?? 16))
                var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
                req.httpShouldHandleCookies = false
                if let headers = obj["headers"] as? [String: Any] {
                    for (k, v) in headers where !(v is NSNull) {
                        req.setValue("\(v)", forHTTPHeaderField: k)
                    }
                }
                let result: (status: Int, headers: [String: String], head: Data, finalURL: String)
                if let transport {
                    let (body, resp) = try await transport(req, true)
                    result = (resp.statusCode, Self.flatHeaders(resp), body.prefix(maxBytes), resp.url?.absoluteString ?? urlString)
                } else {
                    result = try await Self.probeStream(request: req, maxBytes: maxBytes, timeout: timeout, session: session)
                }
                payload = [
                    "status": result.status,
                    "statusCode": result.status,
                    "url": result.finalURL,
                    "finalUrl": result.finalURL,
                    "headers": result.headers,
                    "bytesBase64": Data(result.head).base64EncodedString()
                ]
            } catch {
                payload["error"] = error.localizedDescription
            }
            let encoded = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{\"status\":0}".utf8)
            self.dispatchHTTPResolution(reqId: reqId, responseJSON: String(decoding: encoded, as: UTF8.self), errorMessage: nil)
        }
    }

    private static func flatHeaders(_ http: HTTPURLResponse) -> [String: String] {
        var out: [String: String] = [:]
        for (k, v) in http.allHeaderFields {
            out["\(k)".lowercased()] = "\(v)"
        }
        return out
    }

    /// Opens the stream, reads at most `maxBytes` (only on 2xx), and cancels the transfer — safe for
    /// endless live FLV / TS responses. Bounded by `timeout`.
    private static func probeStream(
        request: URLRequest,
        maxBytes: Int,
        timeout: Double,
        session: URLSession
    ) async throws -> (status: Int, headers: [String: String], head: Data, finalURL: String) {
        try await withThrowingTaskGroup(of: (status: Int, headers: [String: String], head: Data, finalURL: String).self) { group in
            group.addTask {
                let (bytes, response) = try await session.bytes(for: request)
                defer { bytes.task.cancel() }
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                var head = Data()
                if (200..<300).contains(http.statusCode) {
                    for try await byte in bytes {
                        head.append(byte)
                        if head.count >= maxBytes { break }
                    }
                }
                return (http.statusCode, Self.flatHeaders(http), head, http.url?.absoluteString ?? (request.url?.absoluteString ?? ""))
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                throw URLError(.timedOut)
            }
            guard let first = try await group.next() else { throw URLError(.timedOut) }
            group.cancelAll()
            return first
        }
    }

    /// Registrable domains a platform's stored login cookie may be sent to.
    /// Unknown platforms keep the previous behaviour (any host requested by that plugin).
    private static let platformCookieDomains: [String: [String]] = [
        "bilibili": ["bilibili.com", "bilivideo.com", "biliapi.net"],
        "douyu": ["douyu.com", "douyucdn.cn", "douyucdn2.cn"],
        "douyin": ["douyin.com", "amemv.com", "douyincdn.com"],
        "huya": ["huya.com"]
    ]

    static func platformCookieAllowed(host: String?, platform: String) -> Bool {
        guard let host = host?.lowercased(), !host.isEmpty else { return false }
        guard let domains = platformCookieDomains[platform.lowercased()] else { return true }
        return domains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    private func dispatchHTTPResolution(reqId: String, responseJSON: String?, errorMessage: String?) {
        queue.async { [weak self] in
            guard let self, !self.isInvalidated, let ctx = self.context else { return }
            if let responseJSON {
                ctx.objectForKeyedSubscript("__lgerkinoResolveHttp")?.call(withArguments: [reqId, responseJSON])
            } else {
                ctx.objectForKeyedSubscript("__lgerkinoRejectHttp")?.call(withArguments: [reqId, errorMessage ?? "HTTP request failed"])
            }
        }
    }

    private static func parseJSException(_ exc: JSValue) -> JSBridgeError {
        let code = exc.forProperty("code")?.isUndefined == false ? exc.forProperty("code")?.toString() : nil
        let msg = exc.forProperty("message")?.isUndefined == false ? (exc.forProperty("message")?.toString() ?? exc.toString() ?? "JS Error") : (exc.toString() ?? "JS Error")
        return extractPluginError(code: code ?? "", message: msg)
    }

    private static func extractPluginError(code: String, message: String) -> JSBridgeError {
        var resolvedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        var resolvedMsg = message.trimmingCharacters(in: .whitespacesAndNewlines)

        if let range = resolvedMsg.range(of: "LP_PLUGIN_ERROR:") {
            let tail = String(resolvedMsg[range.upperBound...])
            if let data = tail.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let c = obj["code"] as? String, !c.isEmpty { resolvedCode = c }
                if let m = obj["message"] as? String, !m.isEmpty { resolvedMsg = m }
            }
        }

        if resolvedCode.isEmpty {
            let lower = resolvedMsg.lowercased()
            if lower.contains("requires login") || resolvedMsg.contains("需要登录") || resolvedMsg.contains("未登录") {
                resolvedCode = "AUTH_REQUIRED"
            }
        }

        return .pluginThrown(
            code: resolvedCode.isEmpty ? nil : resolvedCode,
            message: resolvedMsg.isEmpty ? "插件执行失败" : resolvedMsg
        )
    }

    // MARK: - Embedded JS Polyfill & Angel Live Host Bootstrap

    private static let bootstrapScript: String = #"""
    (function (g) {
      g.globalThis = g;
      g.self = g;
      g.window = g;

      // Console
      g.console = {
        log: function () { __nativeLog('log', Array.prototype.slice.call(arguments).join(' ')); },
        info: function () { __nativeLog('info', Array.prototype.slice.call(arguments).join(' ')); },
        warn: function () { __nativeLog('warn', Array.prototype.slice.call(arguments).join(' ')); },
        error: function () { __nativeLog('error', Array.prototype.slice.call(arguments).join(' ')); },
        debug: function () { __nativeLog('debug', Array.prototype.slice.call(arguments).join(' ')); }
      };

      // Real Timer Registry
      var _timers = Object.create(null);
      g.setTimeout = function (fn, delay) {
        var args = Array.prototype.slice.call(arguments, 2);
        var cb = typeof fn === 'function' ? fn : function () { eval(String(fn)); };
        var id = __nativeScheduleTimer(Number(delay) || 0, false);
        _timers[id] = function () { cb.apply(g, args); };
        return id;
      };
      g.clearTimeout = function (id) {
        delete _timers[id];
        __nativeClearTimer(Number(id) || 0);
      };
      g.setInterval = function (fn, delay) {
        var args = Array.prototype.slice.call(arguments, 2);
        var cb = typeof fn === 'function' ? fn : function () { eval(String(fn)); };
        var id = __nativeScheduleTimer(Math.max(10, Number(delay) || 10), true);
        _timers[id] = function () { cb.apply(g, args); };
        return id;
      };
      g.clearInterval = function (id) {
        delete _timers[id];
        __nativeClearTimer(Number(id) || 0);
      };
      g.__lgerkinoFireTimer = function (id, oneShot) {
        var cb = _timers[id];
        if (oneShot) delete _timers[id];
        if (typeof cb === 'function') {
          try { cb(); } catch (e) {}
        }
      };

      // atob / btoa
      g.btoa = function (str) { return __nativeBtoa(String(str == null ? '' : str)); };
      g.atob = function (str) { return __nativeAtob(String(str == null ? '' : str)); };

      // Byte array <-> base64 helpers
      function bytesToBase64(bytes) {
        if (!bytes) return '';
        var arr = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
        var chunk = 0x8000;
        var parts = [];
        for (var i = 0; i < arr.length; i += chunk) {
          parts.push(String.fromCharCode.apply(null, arr.subarray(i, i + chunk)));
        }
        return __nativeBtoa(parts.join(''));
      }
      function base64ToBytes(b64) {
        if (!b64) return [];
        var bin = __nativeAtob(b64);
        var out = new Array(bin.length);
        for (var i = 0; i < bin.length; i++) {
          out[i] = bin.charCodeAt(i) & 0xFF;
        }
        return out;
      }

      // TextEncoder / TextDecoder
      if (typeof g.TextEncoder === 'undefined') {
        g.TextEncoder = function TextEncoder() {};
        g.TextEncoder.prototype.encode = function (str) {
          return new Uint8Array(__nativeUtf8Encode(String(str == null ? '' : str)));
        };
      }
      if (typeof g.TextDecoder === 'undefined') {
        g.TextDecoder = function TextDecoder() {};
        g.TextDecoder.prototype.decode = function (input) {
          if (!input) return '';
          var u8 = input instanceof Uint8Array
            ? input
            : (ArrayBuffer.isView(input)
              ? new Uint8Array(input.buffer, input.byteOffset, input.byteLength)
              : new Uint8Array(input));
          return __nativeUtf8DecodeBase64(bytesToBase64(u8));
        };
      }

      // URLSearchParams & URL polyfill
      if (typeof g.URLSearchParams === 'undefined') {
        function URLSearchParams(init) {
          this._entries = [];
          if (typeof init === 'string') {
            var q = init.charAt(0) === '?' ? init.slice(1) : init;
            if (q) {
              var pairs = q.split('&');
              for (var i = 0; i < pairs.length; i++) {
                if (!pairs[i]) continue;
                var eq = pairs[i].indexOf('=');
                var k = eq >= 0 ? pairs[i].slice(0, eq) : pairs[i];
                var v = eq >= 0 ? pairs[i].slice(eq + 1) : '';
                this._entries.push([
                  decodeURIComponent(k.replace(/\+/g, ' ')),
                  decodeURIComponent(v.replace(/\+/g, ' '))
                ]);
              }
            }
          } else if (init && typeof init === 'object') {
            if (Array.isArray(init)) {
              for (var j = 0; j < init.length; j++) {
                this._entries.push([String(init[j][0]), String(init[j][1])]);
              }
            } else {
              var keys = Object.keys(init);
              for (var m = 0; m < keys.length; m++) {
                this._entries.push([keys[m], String(init[keys[m]])]);
              }
            }
          }
        }
        URLSearchParams.prototype.append = function (k, v) { this._entries.push([String(k), String(v)]); };
        URLSearchParams.prototype.set = function (k, v) {
          var key = String(k), val = String(v), replaced = false;
          var next = [];
          for (var i = 0; i < this._entries.length; i++) {
            if (this._entries[i][0] === key) {
              if (!replaced) { next.push([key, val]); replaced = true; }
            } else {
              next.push(this._entries[i]);
            }
          }
          if (!replaced) next.push([key, val]);
          this._entries = next;
        };
        URLSearchParams.prototype.get = function (k) {
          var key = String(k);
          for (var i = 0; i < this._entries.length; i++) {
            if (this._entries[i][0] === key) return this._entries[i][1];
          }
          return null;
        };
        URLSearchParams.prototype.has = function (k) { return this.get(k) !== null; };
        URLSearchParams.prototype.delete = function (k) {
          var key = String(k);
          this._entries = this._entries.filter(function (e) { return e[0] !== key; });
        };
        URLSearchParams.prototype.forEach = function (cb) {
          for (var i = 0; i < this._entries.length; i++) cb(this._entries[i][1], this._entries[i][0], this);
        };
        URLSearchParams.prototype.entries = function () { return this._entries.slice(); };
        URLSearchParams.prototype.toString = function () {
          return this._entries.map(function (e) {
            return encodeURIComponent(e[0]) + '=' + encodeURIComponent(e[1]);
          }).join('&');
        };
        g.URLSearchParams = URLSearchParams;
      }

      if (typeof g.URL === 'undefined') {
        function URL(rawUrl, base) {
          var input = String(rawUrl || '');
          if (base && !/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(input)) {
            var b = new URL(String(base));
            if (input.indexOf('//') === 0) {
              input = b.protocol + input;
            } else if (input.charAt(0) === '/') {
              input = b.origin + input;
            } else {
              var dir = b.pathname.replace(/[^/]*$/, '');
              input = b.origin + dir + input;
            }
          }
          var m = input.match(/^([a-zA-Z][a-zA-Z0-9+.-]*:)\/\/([^\/?#]*)([^?#]*)(\?[^#]*)?(#.*)?$/);
          if (!m) throw new TypeError('Invalid URL: ' + input);
          this.protocol = m[1].toLowerCase();
          this.host = m[2] || '';
          var colon = this.host.lastIndexOf(':');
          if (colon >= 0) {
            this.hostname = this.host.slice(0, colon);
            this.port = this.host.slice(colon + 1);
          } else {
            this.hostname = this.host;
            this.port = '';
          }
          this.origin = this.protocol + '//' + this.host;
          this.pathname = m[3] || '/';
          this._searchParams = new g.URLSearchParams(m[4] || '');
          this.hash = m[5] || '';
        }
        Object.defineProperty(URL.prototype, 'searchParams', {
          get: function () { return this._searchParams; }
        });
        Object.defineProperty(URL.prototype, 'search', {
          get: function () {
            var s = this._searchParams.toString();
            return s ? '?' + s : '';
          },
          set: function (v) {
            this._searchParams = new g.URLSearchParams(String(v || ''));
          }
        });
        Object.defineProperty(URL.prototype, 'href', {
          get: function () { return this.origin + this.pathname + this.search + this.hash; }
        });
        URL.prototype.toString = function () { return this.href; };
        g.URL = URL;
      }

      // Async HTTP request callback registry
      var _httpSeq = 1;
      var _httpCallbacks = Object.create(null);
      g.__lgerkinoResolveHttp = function (reqId, respJSON) {
        var entry = _httpCallbacks[reqId];
        delete _httpCallbacks[reqId];
        if (!entry) return;
        try {
          entry.resolve(JSON.parse(respJSON));
        } catch (e) {
          entry.reject(e);
        }
      };
      g.__lgerkinoRejectHttp = function (reqId, errMsg) {
        var entry = _httpCallbacks[reqId];
        delete _httpCallbacks[reqId];
        if (!entry) return;
        entry.reject(new Error(String(errMsg || 'HTTP request failed')));
      };

      // Angel Live Host Bridge
      g.Host = {
        capabilities: {
          httpProbe: true,
          loginTransaction: false,
          loginChallengeProtocol: 0,
          loginChallengePush: false
        },
        makeError: function (code, message, context) {
          var err = new Error(String(message || code || 'PLUGIN_ERROR'));
          err.code = String(code || 'UNKNOWN');
          err.context = context || {};
          return err;
        },
        raise: function (code, message, context) {
          var err = g.Host.makeError(code, message, context);
          throw err;
        },
        crypto: {
          md5: function (input) {
            return __nativeMD5(String(input == null ? '' : input));
          },
          base64Decode: function (input) {
            return __nativeBase64Decode(String(input == null ? '' : input));
          },
          base64Encode: function (input) {
            return __nativeBase64Encode(String(input == null ? '' : input));
          }
        },
        runtime: {
          inflateZlib: function (bytes) {
            var b64 = bytesToBase64(bytes);
            var outB64 = __nativeInflateZlibBase64(b64);
            if (!outB64) throw new Error('inflateZlib failed');
            return base64ToBytes(outB64);
          },
          inflateGzip: function (bytes) {
            var b64 = bytesToBase64(bytes);
            var outB64 = __nativeInflateGzipBase64(b64);
            if (!outB64) throw new Error('inflateGzip failed');
            return base64ToBytes(outB64);
          },
          decompressGzip: function (bytes) {
            var b64 = bytesToBase64(bytes);
            var outB64 = __nativeInflateGzipBase64(b64);
            if (!outB64) throw new Error('decompressGzip failed');
            return base64ToBytes(outB64);
          }
        },
        session: {
          getCookieHeader: function (pid) {
            return __nativeGetCookie(String(pid == null ? '' : pid));
          },
          seedTransactionCookies: function () {}
        },
        http: {
          request: function (rawReq) {
            return new Promise(function (resolve, reject) {
              var reqId = 'http-' + (_httpSeq++);
              _httpCallbacks[reqId] = { resolve: resolve, reject: reject };
              try {
                __nativeHttpRequest(reqId, JSON.stringify(rawReq || {}));
              } catch (e) {
                delete _httpCallbacks[reqId];
                reject(e);
              }
            });
          },
          // Resolves { status, headers, bytesBase64, url } after reading the first `maxBytes` bytes
          // (default 16). Never rejects for HTTP/network failures: status is 0 and `error` is set.
          probe: function (rawReq) {
            return new Promise(function (resolve, reject) {
              var reqId = 'probe-' + (_httpSeq++);
              _httpCallbacks[reqId] = { resolve: resolve, reject: reject };
              try {
                __nativeHttpProbe(reqId, JSON.stringify(rawReq || {}));
              } catch (e) {
                delete _httpCallbacks[reqId];
                reject(e);
              }
            });
          }
        }
      };

      // Plugin method invocation bridge supporting both sync & async Promise results
      g.__lgerkinoInvokePlugin = function (callId, methodName, argJSON) {
        try {
          if (typeof g.LiveParsePlugin !== 'object' || g.LiveParsePlugin === null) {
            __nativeCompleteCall(callId, '', 'PLUGIN_MISSING', 'LiveParsePlugin not exported');
            return;
          }
          var fn = g.LiveParsePlugin[methodName];
          if (typeof fn !== 'function') {
            __nativeCompleteCall(callId, '', 'METHOD_MISSING', 'Plugin method not found: ' + methodName);
            return;
          }
          var arg = argJSON === 'undefined' ? undefined : JSON.parse(argJSON);
          var result = arg === undefined ? fn.call(g.LiveParsePlugin) : fn.call(g.LiveParsePlugin, arg);
          Promise.resolve(result).then(
            function (resolved) {
              if (resolved === undefined) {
                __nativeCompleteCall(callId, '__UNDEFINED__', '', '');
              } else {
                __nativeCompleteCall(callId, JSON.stringify(resolved), '', '');
              }
            },
            function (err) {
              var code = (err && err.code) ? String(err.code) : '';
              var msg = (err && err.message) ? String(err.message) : String(err || 'Unknown plugin error');
              __nativeCompleteCall(callId, '', code, msg);
            }
          );
        } catch (err) {
          var code = (err && err.code) ? String(err.code) : '';
          var msg = (err && err.message) ? String(err.message) : String(err || 'Unknown plugin error');
          __nativeCompleteCall(callId, '', code, msg);
        }
      };
    })(this);
    """#
}

import CommonCrypto
import Foundation
import JavaScriptCore

/// Universal decoder & parser for standalone iOS/iPadOS VOD subscriptions.
/// Supports:
/// 1. Plain JSON, JSONC (`//`, `/* */`, UTF-8 BOM), and relaxed JSON with trailing commas
/// 2. TVBox `**` Base64 obfuscated / image-embedded configs
/// 3. TVBox `2423...2324` hex AES-128-CBC encrypted configs
/// 4. Raw Base64 JSON configs
/// 5. JavaScript config modules (`index.config.js` / `export default { ... }` / `module.exports = { ... }`)
/// 6. TVBox Multi-Repo (`urls` / `storeHouse`) index configs
/// 7. MoonTV / LibreTV / OmniBox `api_site` JSON & JSON array site lists
/// 8. Direct single-site MacCMS JSON/XML endpoints
/// 9. Plain-text batch lines (`站点名,https://.../api.php/provide/vod`)
public enum TVBoxConfigDecoder {

    // MARK: - 1. Raw Config Decryption / Unwrapping

    /// Strips trailing commas before `}` or `]` outside double-quoted strings so malformed real-world TVBox JSON parses cleanly.
    public static func stripTrailingCommas(_ input: String) -> String {
        let chars = Array(input)
        let n = chars.count
        var out = ""
        out.reserveCapacity(n)
        var i = 0
        var inString = false
        var escaped = false

        while i < n {
            let c = chars[i]
            if inString {
                out.append(c)
                if escaped {
                    escaped = false
                } else if c == "\\" {
                    escaped = true
                } else if c == "\"" {
                    inString = false
                }
                i += 1
                continue
            }
            if c == "\"" {
                inString = true
                out.append(c)
                i += 1
                continue
            }
            if c == "," {
                var j = i + 1
                while j < n && (chars[j] == " " || chars[j] == "\t" || chars[j] == "\n" || chars[j] == "\r") {
                    j += 1
                }
                if j < n && (chars[j] == "}" || chars[j] == "]") {
                    i += 1
                    continue
                }
            }
            out.append(c)
            i += 1
        }
        return out
    }

    /// Combines BOM/comment stripping + trailing comma cleanup into valid strict JSON when possible.
    public static func sanitizeRelaxedJSON(_ input: String) -> String {
        let noComments = VodRouteParser.stripJSONComments(input)
        return stripTrailingCommas(noComments).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True if the trimmed response body is a 32-character hex MD5 digest (e.g., CatVod `index.js.md5`).
    public static func isHexMD5Digest(_ rawText: String) -> Bool {
        let t = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count == 32 else { return false }
        return t.allSatisfy { c in
            (c >= "0" && c <= "9") || (c >= "a" && c <= "f") || (c >= "A" && c <= "F")
        }
    }

    /// Returns direct URL plus China-accessible mirror URLs for GitHub raw links when direct connections stall.
    public static func mirrorCandidateURLs(for url: URL) -> [URL] {
        var candidates: [URL] = [url]
        let abs = url.absoluteString
        let host = url.host?.lowercased() ?? ""

        if host == "raw.githubusercontent.com" || host == "github.com" {
            if let proxy = URL(string: "https://gh-proxy.com/\(abs)") {
                candidates.append(proxy)
            }
            if host == "raw.githubusercontent.com" {
                // Convert `https://raw.githubusercontent.com/user/repo/branch/path` -> `https://fastly.jsdelivr.net/gh/user/repo@branch/path`
                let parts = url.path.split(separator: "/").map(String.init)
                if parts.count >= 4 {
                    let user = parts[0]
                    let repo = parts[1]
                    let branch = parts[2]
                    let rest = parts.dropFirst(3).joined(separator: "/")
                    if let jsd = URL(string: "https://fastly.jsdelivr.net/gh/\(user)/\(repo)@\(branch)/\(rest)") {
                        candidates.append(jsd)
                    }
                }
            }
        }
        return candidates
    }

    /// Extracts an HTTP/HTTPS URL from a TVBox `ext` value (plain string, `$$$`/`$`-delimited, or JSON object).
    public static func extractHTTPURL(from ext: AnyCodableValue?, baseURL: URL? = nil) -> String? {
        func normalizeCandidate(_ raw: String) -> String? {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let lower = trimmed.lowercased()
            if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
                return trimmed
            }
            if (trimmed.hasPrefix("./") || trimmed.hasPrefix("../") || trimmed.hasPrefix("/")),
               let baseURL,
               let resolved = URL(string: trimmed, relativeTo: baseURL)?.absoluteURL.absoluteString {
                return resolved
            }
            return nil
        }

        switch ext {
        case .string(let s):
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            // Direct HTTP URL
            if let direct = normalizeCandidate(trimmed) {
                return direct.components(separatedBy: "$$$").first?.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            // `name$https://...` or `https://...$$$extra`
            for sep in ["$$$", "#", "|", "$"] {
                if trimmed.contains(sep) {
                    for part in trimmed.components(separatedBy: sep) {
                        if let found = normalizeCandidate(part) {
                            return found
                        }
                    }
                }
            }
            // Inline JSON string inside `ext`
            if trimmed.hasPrefix("{"), let data = sanitizeRelaxedJSON(trimmed).data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                return extractHTTPURL(from: AnyCodableValue.fromFoundationObject(obj), baseURL: baseURL)
            }
            return nil

        case .object(let dict):
            let preferredKeys = ["site", "url", "host", "server", "serverURL", "api", "homepage", "baseUrl"]
            for k in preferredKeys {
                if let val = dict[k]?.stringValue, let found = normalizeCandidate(val) {
                    return found
                }
            }
            if case .array(let drives) = dict["drives"] {
                for drive in drives {
                    if let found = extractHTTPURL(from: drive, baseURL: baseURL) {
                        return found
                    }
                }
            }
            return nil

        case .array(let arr):
            for item in arr {
                if let found = extractHTTPURL(from: item, baseURL: baseURL) {
                    return found
                }
            }
            return nil

        default:
            return nil
        }
    }

    /// Evaluates JS config files (`export default { ... }`, `module.exports = { ... }`) using JavaScriptCore.
    public static func decodeJSConfigObject(_ rawText: String) -> String? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("export default") || trimmed.contains("module.exports") || trimmed.contains("sites:") || trimmed.contains("\"sites\"") else {
            return nil
        }
        guard let ctx = JSContext() else { return nil }
        ctx.exceptionHandler = { _, _ in }

        var transformed = trimmed
        transformed = transformed.replacingOccurrences(of: "export default", with: "module.exports =")
        _ = ctx.evaluateScript("var module = { exports: {} }; var exports = module.exports;")
        _ = ctx.evaluateScript(transformed)
        let result = ctx.evaluateScript("""
            (function() {
                var target = module.exports;
                if (target && typeof target === 'function') {
                    try { target = target(); } catch(e) {}
                }
                if (target && target.default) target = target.default;
                if (target && typeof target === 'object' && (target.sites || (target.video && target.video.sites) || target.urls || target.api_site)) {
                    return JSON.stringify(target);
                }
                return '';
            })()
        """)?.toString() ?? ""
        return result.hasPrefix("{") ? result : nil
    }

    /// Decodes a raw subscription HTTP payload (plain JSON, JSONC, relaxed JSON, JS config, XML, `**` Base64, TVBox AES-CBC hex, raw Base64, or batch text)
    /// into normalized UTF-8 text ready for parsing.
    public static func decodeRawConfig(data: Data) -> String? {
        guard !data.isEmpty else { return nil }

        // Check binary image-hidden `**` + Base64 first (handles PNG/JPG headers with non-UTF8 bytes before `**`)
        if let starDecoded = decodeDoubleStarBase64(from: data) {
            return starDecoded
        }

        guard var text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return nil
        }
        if text.hasPrefix("\u{FEFF}") {
            text.removeFirst()
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Already looks like XML feed
        if trimmed.hasPrefix("<?xml") || trimmed.hasPrefix("<rss") || trimmed.hasPrefix("<list") {
            return trimmed
        }

        // Already valid JSON / JSONC / trailing-comma JSON object or array
        let stripped = sanitizeRelaxedJSON(trimmed)
        if (stripped.hasPrefix("{") || stripped.hasPrefix("[")),
           let sData = stripped.data(using: .utf8),
           (try? JSONSerialization.jsonObject(with: sData)) != nil {
            return stripped
        }

        // Standard TVBox AES-128-CBC hex (`2423`...`2324`...<26-hex-iv>)
        if let aesDecoded = decryptTVBoxHexCBC(trimmed) {
            return sanitizeRelaxedJSON(aesDecoded)
        }

        // Plain Base64 encoded JSON
        if let b64Decoded = decodePlainBase64JSON(trimmed) {
            return sanitizeRelaxedJSON(b64Decoded)
        }

        // JavaScript config module (`index.config.js` / `export default { ... }`)
        if let jsDecoded = decodeJSConfigObject(trimmed) {
            return jsDecoded
        }

        // Plain-text batch source list (`name,https://...` or raw URLs)
        if looksLikeBatchTextSources(trimmed) {
            return trimmed
        }

        return text
    }

    /// Extracts and Base64-decodes payload following `**` (used by TVBox/FongMi configs embedded in text or images).
    public static func decodeDoubleStarBase64(from data: Data) -> String? {
        let marker = Data([0x2A, 0x2A]) // "**"
        guard let markerRange = data.range(of: marker) else { return nil }
        let tail = data[markerRange.upperBound...]
        guard let tailStr = String(data: tail, encoding: .utf8) ?? String(data: tail, encoding: .isoLatin1) else {
            return nil
        }
        let cleaned = tailStr
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
        guard !cleaned.isEmpty,
              let decoded = Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters),
              let text = String(data: decoded, encoding: .utf8) else {
            return nil
        }
        let stripped = sanitizeRelaxedJSON(text)
        guard (stripped.hasPrefix("{") || stripped.hasPrefix("[")),
              let jsonData = stripped.data(using: .utf8),
              (try? JSONSerialization.jsonObject(with: jsonData)) != nil else {
            return nil
        }
        return stripped
    }

    /// Decrypts standard TVBox `2423<hex-key>2324<hex-cipher><26-hex-iv>` AES-128-CBC payload.
    public static func decryptTVBoxHexCBC(_ rawText: String) -> String? {
        let compact = rawText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: " ", with: "")
            .lowercased()

        guard let startRange = compact.range(of: "2423"),
              let endRange = compact.range(of: "2324", range: startRange.upperBound..<compact.endIndex) else {
            return nil
        }

        let keyHex = String(compact[startRange.upperBound..<endRange.lowerBound])
        let afterKey = String(compact[endRange.upperBound...])
        guard afterKey.count > 26 else { return nil }

        let ivStart = afterKey.index(afterKey.endIndex, offsetBy: -26)
        let ivHex = String(afterKey[ivStart...])
        let cipherHex = String(afterKey[..<ivStart])

        guard let keyRaw = dataFromHex(keyHex),
              let ivRaw = dataFromHex(ivHex),
              let cipherData = dataFromHex(cipherHex),
              !cipherData.isEmpty else {
            return nil
        }

        let key16 = padRightASCIIZero(keyRaw, targetLength: 16)
        let iv16 = padRightASCIIZero(ivRaw, targetLength: 16)

        guard let plainData = aes128CBCDecrypt(ciphertext: cipherData, key: key16, iv: iv16),
              let plainText = String(data: plainData, encoding: .utf8) else {
            return nil
        }
        let stripped = VodRouteParser.stripJSONComments(plainText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard stripped.hasPrefix("{") || stripped.hasPrefix("[") else { return nil }
        return stripped
    }

    /// Helper used by unit tests to produce a standard TVBox `2423...2324` encrypted payload.
    public static func encryptTVBoxHexCBC(plaintext: String, keyString: String, iv13String: String) -> String? {
        guard let plainData = plaintext.data(using: .utf8),
              let keyRaw = keyString.data(using: .utf8),
              let ivRaw = iv13String.data(using: .utf8) else {
            return nil
        }
        let key16 = padRightASCIIZero(keyRaw, targetLength: 16)
        let iv16 = padRightASCIIZero(ivRaw, targetLength: 16)
        guard let encrypted = aes128CBCEncrypt(plaintext: plainData, key: key16, iv: iv16) else {
            return nil
        }
        return "2423" + hexString(from: keyRaw) + "2324" + hexString(from: encrypted) + hexString(from: ivRaw)
    }

    private static func decodePlainBase64JSON(_ text: String) -> String? {
        let compact = text
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard compact.count >= 16,
              let data = Data(base64Encoded: compact, options: .ignoreUnknownCharacters),
              let decoded = String(data: data, encoding: .utf8) else {
            return nil
        }
        let stripped = VodRouteParser.stripJSONComments(decoded).trimmingCharacters(in: .whitespacesAndNewlines)
        guard (stripped.hasPrefix("{") || stripped.hasPrefix("[")),
              let sData = stripped.data(using: .utf8),
              (try? JSONSerialization.jsonObject(with: sData)) != nil else {
            return nil
        }
        return stripped
    }

    // MARK: - 2. Multi-Repo (多仓) Extraction

    /// Extracts multi-repo entries from `{ "urls": [...] }` or `{ "storeHouse": [...] }`.
    public static func extractMultiRepoEntries(from jsonObj: [String: Any], baseURL: URL?) -> [MultiRepoEntry] {
        var entries: [MultiRepoEntry] = []
        var seen: Set<String> = []

        func appendEntry(name rawName: String?, url rawUrl: String?) {
            guard let raw = rawUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return }
            let resolved: String
            if raw.lowercased().hasPrefix("http://") || raw.lowercased().hasPrefix("https://") {
                resolved = raw
            } else if let baseURL, let abs = URL(string: raw, relativeTo: baseURL)?.absoluteURL.absoluteString {
                resolved = abs
            } else {
                return
            }
            guard !seen.contains(resolved) else { return }
            seen.insert(resolved)
            let cleanName = (rawName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackName = URL(string: resolved)?.host ?? "线路 \(entries.count + 1)"
            entries.append(MultiRepoEntry(name: cleanName.isEmpty ? fallbackName : cleanName, url: resolved))
        }

        if let urls = jsonObj["urls"] as? [[String: Any]] {
            for item in urls {
                appendEntry(
                    name: (item["name"] as? String) ?? (item["sourceName"] as? String),
                    url: (item["url"] as? String) ?? (item["sourceUrl"] as? String)
                )
            }
        }

        if let storeHouse = jsonObj["storeHouse"] as? [[String: Any]] {
            for item in storeHouse {
                appendEntry(
                    name: (item["sourceName"] as? String) ?? (item["name"] as? String),
                    url: (item["sourceUrl"] as? String) ?? (item["url"] as? String)
                )
            }
        }

        return entries
    }

    // MARK: - 3. MoonTV / LibreTV / OmniBox `api_site` & Array JSON Parsing

    /// Parses `{ "api_site": { "key": { "api": "...", "name": "..." } } }` (MoonTV / LibreTV / OmniBox format).
    public static func parseApiSiteDictionary(
        jsonObj: [String: Any],
        subscription: SubscriptionItem
    ) -> [SiteConfig] {
        guard let apiSite = jsonObj["api_site"] as? [String: Any], !apiSite.isEmpty else {
            return []
        }
        var sites: [SiteConfig] = []
        let sortedKeys = apiSite.keys.sorted()
        for (idx, key) in sortedKeys.enumerated() {
            guard let item = apiSite[key] as? [String: Any] else { continue }
            let api = ((item["api"] as? String) ?? (item["url"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard api.lowercased().hasPrefix("http://") || api.lowercased().hasPrefix("https://") else { continue }
            let name = ((item["name"] as? String) ?? key).trimmingCharacters(in: .whitespacesAndNewlines)
            let isXML = api.lowercased().contains("/at/xml") || api.lowercased().hasSuffix(".xml")
            sites.append(
                SiteConfig(
                    id: "\(subscription.id)::\(key)",
                    subscriptionId: subscription.id,
                    subscriptionName: subscription.name,
                    subscriptionType: .tvbox,
                    key: key,
                    name: name.isEmpty ? key : name,
                    api: api,
                    searchable: true,
                    filterable: true,
                    quickSearch: true,
                    ext: nil,
                    hidden: false,
                    order: idx,
                    baseUrl: nil,
                    apiType: isXML ? 0 : 1
                )
            )
        }
        return sites
    }

    /// Parses a top-level JSON array of site objects (`[{ "name": "...", "api": "..." }]`).
    public static func parseSiteArray(
        rawArray: [[String: Any]],
        subscription: SubscriptionItem
    ) -> [SiteConfig] {
        var sites: [SiteConfig] = []
        for (idx, item) in rawArray.enumerated() {
            let api = ((item["api"] as? String) ?? (item["url"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard api.lowercased().hasPrefix("http://") || api.lowercased().hasPrefix("https://") else { continue }
            let key = ((item["key"] as? String) ?? "site_\(idx)").trimmingCharacters(in: .whitespacesAndNewlines)
            let name = ((item["name"] as? String) ?? key).trimmingCharacters(in: .whitespacesAndNewlines)
            let isXML = api.lowercased().contains("/at/xml") || api.lowercased().hasSuffix(".xml")
            let rawType = (item["type"] as? Int) ?? (isXML ? 0 : 1)
            sites.append(
                SiteConfig(
                    id: "\(subscription.id)::\(key.isEmpty ? "site_\(idx)" : key)",
                    subscriptionId: subscription.id,
                    subscriptionName: subscription.name,
                    subscriptionType: .tvbox,
                    key: key.isEmpty ? "site_\(idx)" : key,
                    name: name.isEmpty ? "站点 \(idx + 1)" : name,
                    api: api,
                    searchable: true,
                    filterable: true,
                    quickSearch: true,
                    ext: item["ext"].map { AnyCodableValue.fromFoundationObject($0) },
                    hidden: false,
                    order: idx,
                    baseUrl: nil,
                    apiType: rawType
                )
            )
        }
        return sites
    }

    // MARK: - 4. Plain-Text Batch Source Lines (`站名,https://...`)

    public static func looksLikeBatchTextSources(_ rawText: String) -> Bool {
        let lines = rawText.components(separatedBy: .newlines)
        for line in lines {
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty || t.hasPrefix("#") || t.hasPrefix("//") { continue }
            if t.lowercased().contains("http://") || t.lowercased().contains("https://") {
                return true
            }
        }
        return false
    }

    /// Parses plain-text source lines such as:
    /// - `电影天堂,https://caiji.example.com/api.php/provide/vod/`
    /// - `极速资源|https://js.example.com/api.php/provide/vod/at/xml`
    /// - `https://direct.example.com/api.php/provide/vod/`
    public static func parseBatchTextLines(
        rawText: String,
        subscription: SubscriptionItem
    ) -> [SiteConfig] {
        // Never misparse compiled/minified JS bundles (e.g., CatPawOpen index.js) as plain-text site lists
        if CatPawBundleHelper.isMinifiedJavaScriptBundle(rawText) {
            return []
        }

        var sites: [SiteConfig] = []
        var seenURLs: Set<String> = []

        for line in rawText.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("//") { continue }
            if trimmed.count > 600 { continue }
            if trimmed.contains("function(") || trimmed.contains("module.exports") || trimmed.contains("Object.defineProperty") || trimmed.contains("git+http") {
                continue
            }

            var namePart = ""
            var urlPart = ""

            if let httpRange = trimmed.range(of: "https://", options: .caseInsensitive)
                ?? trimmed.range(of: "http://", options: .caseInsensitive) {
                urlPart = String(trimmed[httpRange.lowerBound...])
                    .components(separatedBy: .whitespaces)
                    .first?
                    .trimmingCharacters(in: CharacterSet(charactersIn: ",;|\"'")) ?? ""

                let prefix = String(trimmed[..<httpRange.lowerBound])
                    .trimmingCharacters(in: CharacterSet(charactersIn: " \t,|:-：\"'"))
                // Reject lines whose prefix looks like source code rather than a site name
                if prefix.count > 64 || prefix.contains("{") || prefix.contains("}") || prefix.contains(";") {
                    continue
                }
                namePart = prefix
            }

            guard !urlPart.isEmpty,
                  let parsedURL = URL(string: urlPart),
                  let scheme = parsedURL.scheme?.lowercased(),
                  (scheme == "http" || scheme == "https"),
                  !seenURLs.contains(urlPart) else {
                continue
            }
            seenURLs.insert(urlPart)

            let idx = sites.count
            let fallbackName = parsedURL.host ?? "直连站 \(idx + 1)"
            let displayName = namePart.isEmpty ? fallbackName : namePart
            let isXML = urlPart.lowercased().contains("/at/xml") || urlPart.lowercased().hasSuffix(".xml")
            let key = "batch_\(idx)"

            sites.append(
                SiteConfig(
                    id: "\(subscription.id)::\(key)",
                    subscriptionId: subscription.id,
                    subscriptionName: subscription.name,
                    subscriptionType: .tvbox,
                    key: key,
                    name: displayName,
                    api: urlPart,
                    searchable: true,
                    filterable: true,
                    quickSearch: true,
                    ext: nil,
                    hidden: false,
                    order: idx,
                    baseUrl: nil,
                    apiType: isXML ? 0 : 1
                )
            )
        }

        return sites
    }

    // MARK: - Crypto / Hex Helpers

    private static func padRightASCIIZero(_ data: Data, targetLength: Int) -> Data {
        if data.count >= targetLength {
            return data.prefix(targetLength)
        }
        var out = data
        out.append(contentsOf: [UInt8](repeating: 0x30, count: targetLength - data.count)) // ASCII '0'
        return out
    }

    private static func dataFromHex(_ hex: String) -> Data? {
        let chars = Array(hex)
        guard chars.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(chars.count / 2)
        var i = 0
        while i < chars.count {
            guard let hi = hexNibble(chars[i]), let lo = hexNibble(chars[i + 1]) else {
                return nil
            }
            bytes.append((hi << 4) | lo)
            i += 2
        }
        return Data(bytes)
    }

    private static func hexNibble(_ c: Character) -> UInt8? {
        switch c {
        case "0"..."9": return UInt8(c.asciiValue! - Character("0").asciiValue!)
        case "a"..."f": return UInt8(c.asciiValue! - Character("a").asciiValue! + 10)
        case "A"..."F": return UInt8(c.asciiValue! - Character("A").asciiValue! + 10)
        default: return nil
        }
    }

    private static func hexString(from data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    private static func aes128CBCDecrypt(ciphertext: Data, key: Data, iv: Data) -> Data? {
        aes128CBC(operation: CCOperation(kCCDecrypt), input: ciphertext, key: key, iv: iv)
    }

    private static func aes128CBCEncrypt(plaintext: Data, key: Data, iv: Data) -> Data? {
        aes128CBC(operation: CCOperation(kCCEncrypt), input: plaintext, key: key, iv: iv)
    }

    private static func aes128CBC(operation: CCOperation, input: Data, key: Data, iv: Data) -> Data? {
        guard key.count == kCCKeySizeAES128, iv.count == kCCBlockSizeAES128 else { return nil }
        let outCapacity = input.count + kCCBlockSizeAES128
        var outBytes = [UInt8](repeating: 0, count: outCapacity)
        var numBytesProcessed: size_t = 0

        let status = key.withUnsafeBytes { keyPtr in
            iv.withUnsafeBytes { ivPtr in
                input.withUnsafeBytes { inPtr in
                    CCCrypt(
                        operation,
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionPKCS7Padding),
                        keyPtr.baseAddress,
                        kCCKeySizeAES128,
                        ivPtr.baseAddress,
                        inPtr.baseAddress,
                        input.count,
                        &outBytes,
                        outCapacity,
                        &numBytesProcessed
                    )
                }
            }
        }

        guard status == kCCSuccess else { return nil }
        return Data(outBytes.prefix(numBytesProcessed))
    }
}

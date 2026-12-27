import Foundation

// MARK: - Cloud Drive Providers (本地网盘挂载配置中心)

public enum CloudDriveProvider: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case quark
    case uc
    case alipan
    case cloud115
    case tianyi
    case mobile139
    case pan123
    case baidu

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .quark: return "夸克网盘"
        case .uc: return "UC 网盘"
        case .alipan: return "阿里云盘"
        case .cloud115: return "115 网盘"
        case .tianyi: return "天翼云盘"
        case .mobile139: return "移动云盘"
        case .pan123: return "123 云盘"
        case .baidu: return "百度网盘"
        }
    }

    public var shortName: String {
        switch self {
        case .quark: return "夸克"
        case .uc: return "UC"
        case .alipan: return "阿里"
        case .cloud115: return "115"
        case .tianyi: return "天翼"
        case .mobile139: return "移动"
        case .pan123: return "123"
        case .baidu: return "百度"
        }
    }

    public var iconName: String {
        switch self {
        case .quark: return "bolt.circle.fill"
        case .uc: return "flame.circle.fill"
        case .alipan: return "icloud.circle.fill"
        case .cloud115: return "externaldrive.fill.badge.checkmark"
        case .tianyi: return "cloud.fill"
        case .mobile139: return "antenna.radiowaves.left.and.right.circle.fill"
        case .pan123: return "tray.2.fill"
        case .baidu: return "opticaldiscdrive.fill"
        }
    }

    public var credentialLabel: String {
        switch self {
        case .quark: return "夸克 Cookie（需含 __pus）"
        case .uc: return "UC 网盘 Cookie"
        case .alipan: return "阿里云盘 Refresh Token（32位）"
        case .cloud115: return "115 Cookie（需含 UID / CID / SEID）"
        case .tianyi: return "天翼 Cookie（或下方填写账号密码）"
        case .mobile139: return "移动云盘 Authorization / Cookie"
        case .pan123: return "123 云盘 Token（或下方填写账号密码）"
        case .baidu: return "百度网盘 Cookie（需含 BDUSS / STOKEN）"
        }
    }

    public var credentialPlaceholder: String {
        switch self {
        case .quark: return "粘贴 pan.quark.cn 完整 Cookie..."
        case .uc: return "粘贴 drive.uc.cn 完整 Cookie..."
        case .alipan: return "粘贴 32 位 refresh_token..."
        case .cloud115: return "UID=...; CID=...; SEID=..."
        case .tianyi: return "COOKIE_LOGIN_USER=..."
        case .mobile139: return "Basic ... 或完整 Cookie"
        case .pan123: return "Bearer token（留空则用账号密码登录）"
        case .baidu: return "BDUSS=...; STOKEN=..."
        }
    }

    public var needsAccountPassword: Bool {
        switch self {
        case .tianyi, .pan123: return true
        default: return false
        }
    }

    public var supportsTransferFolder: Bool {
        switch self {
        case .quark, .uc, .alipan, .cloud115: return true
        default: return false
        }
    }

    public var helpHint: String {
        switch self {
        case .quark:
            return "在浏览器登录 pan.quark.cn 后复制请求头中的 Cookie 即可原画直连播放，并自动同步到 iPad。"
        case .uc:
            return "在浏览器登录 drive.uc.cn 后复制 Cookie，支持网盘分享线路自动转存原画直连。"
        case .alipan:
            return "填入 32 位 Refresh Token，客户端在本地自动换取 Access Token 并解析高清流。"
        case .cloud115:
            return "填入包含 UID、CID、SEID 的 115 Cookie，支持本地校验与高清流解析。"
        case .tianyi:
            return "可填写 Cookie 或天翼账号密码，公开分享列表可直接展开查看。"
        case .mobile139:
            return "填入移动云盘 Authorization 或 Cookie，用于解析移动云盘分享链接。"
        case .pan123:
            return "支持 123 云盘分享直链解析，可填入 Token 或手机号密码获取更稳定高速链路。"
        case .baidu:
            return "填入包含 BDUSS 与 STOKEN 的百度网盘 Cookie，支持校验账号状态与直链解析。"
        }
    }

    public var routeKeywords: [String] {
        switch self {
        case .quark: return ["夸克", "quark", "qk"]
        case .uc: return ["uc", "优视"]
        case .alipan: return ["阿里", "alipan", "ali", "aliyun"]
        case .cloud115: return ["115"]
        case .tianyi: return ["天翼", "189", "tianyi"]
        case .mobile139: return ["移动", "139", "caiyun", "和彩云"]
        case .pan123: return ["123"]
        case .baidu: return ["百度", "baidu", "bd"]
        }
    }

    /// Detects a cloud drive provider from a URL string.
    public static func detect(fromURL raw: String) -> CloudDriveProvider? {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.hasPrefix("cloudpan://") {
            let afterScheme = String(lower.dropFirst("cloudpan://".count))
            let host = afterScheme.split(whereSeparator: { $0 == "/" || $0 == "?" }).first.map(String.init) ?? ""
            return CloudDriveProvider(rawValue: host)
        }
        if lower.contains("pan.quark.cn") { return .quark }
        if lower.contains("drive.uc.cn") || lower.contains("fast.uc.cn") { return .uc }
        if lower.contains("alipan.com") || lower.contains("aliyundrive.com") { return .alipan }
        if lower.contains("115.com/s/") || lower.contains("115cdn.com/s/") || lower.contains("anxia.com/s/") { return .cloud115 }
        if lower.contains("cloud.189.cn") { return .tianyi }
        if lower.contains("caiyun.139.com") || lower.contains("yun.139.com") { return .mobile139 }
        if lower.contains("123pan.com/s/") || lower.contains("123pan.cn/s/") || lower.contains("123684.com/s/") || lower.contains("123865.com/s/") || lower.contains("123912.com/s/") {
            return .pan123
        }
        if lower.contains("pan.baidu.com/s/") { return .baidu }
        return nil
    }

    /// Detects a cloud drive provider from a VOD route name (e.g., `"夸克原画"`, `"UC4K"`, `"阿里4K"`).
    public static func detect(fromRouteName raw: String) -> CloudDriveProvider? {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return nil }
        for provider in CloudDriveProvider.allCases {
            for kw in provider.routeKeywords {
                if kw == "uc" {
                    // Avoid matching "m3u8" or unrelated substrings
                    if lower == "uc" || lower.hasPrefix("uc") || lower.contains("uc网盘") || lower.contains("uc原画") || lower.contains("uc4k") || lower.contains("uc-") || lower.contains("-uc") || lower.contains("uc_") {
                        return .uc
                    }
                } else if kw == "bd" {
                    if lower == "bd" || lower.contains("bd网盘") || lower.contains("百度") {
                        return .baidu
                    }
                } else if kw == "qk" {
                    if lower == "qk" || lower.contains("qk-") || lower.contains("夸克") {
                        return .quark
                    }
                } else if lower.contains(kw) {
                    return provider
                }
            }
        }
        return nil
    }
}

// MARK: - Per-Provider Cloud Drive Credential

public struct CloudDriveCredential: Codable, Equatable, Hashable, Sendable {
    public var provider: CloudDriveProvider
    public var enabled: Bool
    public var cookieOrToken: String
    public var account: String
    public var password: String
    public var transferFolderName: String
    public var preferredQuality: String
    public var autoCleanTempFiles: Bool
    public var statusMessage: String?
    public var updatedAt: Double

    public init(
        provider: CloudDriveProvider,
        enabled: Bool = true,
        cookieOrToken: String = "",
        account: String = "",
        password: String = "",
        transferFolderName: String = "Lgerkino",
        preferredQuality: String = "原画",
        autoCleanTempFiles: Bool = true,
        statusMessage: String? = nil,
        updatedAt: Double = Date().timeIntervalSince1970 * 1000
    ) {
        self.provider = provider
        self.enabled = enabled
        self.cookieOrToken = cookieOrToken
        self.account = account
        self.password = password
        self.transferFolderName = transferFolderName
        self.preferredQuality = preferredQuality
        self.autoCleanTempFiles = autoCleanTempFiles
        self.statusMessage = statusMessage
        self.updatedAt = updatedAt
    }

    public var isConfigured: Bool {
        guard enabled else { return false }
        let hasToken = !cookieOrToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasAccount = !account.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return hasToken || hasAccount
    }

    private enum CodingKeys: String, CodingKey {
        case provider, enabled, cookieOrToken, account, password
        case transferFolderName, preferredQuality, autoCleanTempFiles, statusMessage, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.provider = (try? c.decode(CloudDriveProvider.self, forKey: .provider)) ?? .quark
        self.enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
        self.cookieOrToken = (try? c.decodeIfPresent(String.self, forKey: .cookieOrToken)) ?? ""
        self.account = (try? c.decodeIfPresent(String.self, forKey: .account)) ?? ""
        self.password = (try? c.decodeIfPresent(String.self, forKey: .password)) ?? ""
        self.transferFolderName = (try? c.decodeIfPresent(String.self, forKey: .transferFolderName)) ?? "Lgerkino"
        self.preferredQuality = (try? c.decodeIfPresent(String.self, forKey: .preferredQuality)) ?? "原画"
        self.autoCleanTempFiles = (try? c.decodeIfPresent(Bool.self, forKey: .autoCleanTempFiles)) ?? true
        self.statusMessage = try? c.decodeIfPresent(String.self, forKey: .statusMessage)
        self.updatedAt = (try? c.decodeIfPresent(Double.self, forKey: .updatedAt)) ?? 0
    }
}

// MARK: - Local Mounted Cloud Media Library (Alist / OpenList / WebDAV)

public enum MountedDriveKind: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case alist
    case webdav

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .alist: return "Alist / OpenList 网盘"
        case .webdav: return "WebDAV 网盘片库"
        }
    }

    public var badgeTitle: String {
        switch self {
        case .alist: return "ALIST"
        case .webdav: return "WEBDAV"
        }
    }

    public var siteApiType: Int {
        switch self {
        case .alist: return 10
        case .webdav: return 11
        }
    }
}

public struct MountedDriveSource: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var kind: MountedDriveKind
    public var serverURL: String
    public var rootPath: String
    public var username: String
    public var password: String
    public var token: String
    public var enabled: Bool
    public var updatedAt: Double

    public init(
        id: String = "mount-\(Int(Date().timeIntervalSince1970 * 1000))",
        name: String,
        kind: MountedDriveKind,
        serverURL: String,
        rootPath: String = "/",
        username: String = "",
        password: String = "",
        token: String = "",
        enabled: Bool = true,
        updatedAt: Double = Date().timeIntervalSince1970 * 1000
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.serverURL = serverURL
        self.rootPath = rootPath
        self.username = username
        self.password = password
        self.token = token
        self.enabled = enabled
        self.updatedAt = updatedAt
    }

    public var isConfigured: Bool {
        let trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://")
    }

    /// Synthesizes a native `SiteConfig` so the mounted drive appears directly inside Cinema's site switcher.
    public func toSiteConfig(order: Int) -> SiteConfig {
        let extDict: [String: AnyCodableValue] = [
            "mountId": .string(id),
            "kind": .string(kind.rawValue),
            "serverURL": .string(serverURL.trimmingCharacters(in: .whitespacesAndNewlines)),
            "rootPath": .string(rootPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "/" : rootPath),
            "username": .string(username),
            "password": .string(password),
            "token": .string(token)
        ]
        return SiteConfig(
            id: "mount::\(id)",
            subscriptionId: "local-mount-center",
            subscriptionName: "配置中心 · 本地挂载",
            subscriptionType: .tvbox,
            key: id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? kind.displayName : name,
            api: serverURL.trimmingCharacters(in: .whitespacesAndNewlines),
            searchable: kind == .alist,
            filterable: false,
            quickSearch: false,
            ext: .object(extDict),
            hidden: !enabled,
            order: order,
            baseUrl: nil,
            apiType: kind.siteApiType
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, kind, serverURL, rootPath, username, password, token, enabled, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? "mount-\(UUID().uuidString.prefix(8))"
        self.name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "本地网盘"
        self.kind = (try? c.decodeIfPresent(MountedDriveKind.self, forKey: .kind)) ?? .webdav
        self.serverURL = (try? c.decodeIfPresent(String.self, forKey: .serverURL)) ?? ""
        self.rootPath = (try? c.decodeIfPresent(String.self, forKey: .rootPath)) ?? "/"
        self.username = (try? c.decodeIfPresent(String.self, forKey: .username)) ?? ""
        self.password = (try? c.decodeIfPresent(String.self, forKey: .password)) ?? ""
        self.token = (try? c.decodeIfPresent(String.self, forKey: .token)) ?? ""
        self.enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
        self.updatedAt = (try? c.decodeIfPresent(Double.self, forKey: .updatedAt)) ?? 0
    }
}

// MARK: - Unified Config Center Payload (Synced Between iPhone & iPad)

public struct CloudDriveMountConfig: Codable, Equatable, Sendable {
    public var credentials: [String: CloudDriveCredential]
    public var mountedDrives: [MountedDriveSource]
    public var preferredPlayOrder: [String]
    public var syncConfigAcrossDevices: Bool
    public var updatedAt: Double

    public static let defaultOrder: [String] = CloudDriveProvider.allCases.map(\.rawValue)

    public init(
        credentials: [String: CloudDriveCredential] = [:],
        mountedDrives: [MountedDriveSource] = [],
        preferredPlayOrder: [String] = CloudDriveMountConfig.defaultOrder,
        syncConfigAcrossDevices: Bool = true,
        updatedAt: Double = 0
    ) {
        self.credentials = credentials
        self.mountedDrives = mountedDrives
        self.preferredPlayOrder = preferredPlayOrder.isEmpty ? Self.defaultOrder : preferredPlayOrder
        self.syncConfigAcrossDevices = syncConfigAcrossDevices
        self.updatedAt = updatedAt
    }

    public func credential(for provider: CloudDriveProvider) -> CloudDriveCredential {
        credentials[provider.rawValue] ?? CloudDriveCredential(provider: provider, enabled: true, updatedAt: 0)
    }

    public func isConfigured(_ provider: CloudDriveProvider) -> Bool {
        credentials[provider.rawValue]?.isConfigured == true
    }

    public var configuredProvidersCount: Int {
        CloudDriveProvider.allCases.filter { isConfigured($0) }.count
    }

    public var enabledMountedDrivesCount: Int {
        mountedDrives.filter { $0.enabled && $0.isConfigured }.count
    }

    public var totalMountedCount: Int {
        configuredProvidersCount + enabledMountedDrivesCount
    }

    /// Produces a sanitized copy with secrets cleared when the user disables cross-device credential sync.
    public func strippingSecrets() -> CloudDriveMountConfig {
        var copy = self
        copy.credentials = credentials.mapValues { cred in
            var c = cred
            c.cookieOrToken = ""
            c.password = ""
            return c
        }
        copy.mountedDrives = mountedDrives.map { drive in
            var d = drive
            d.password = ""
            d.token = ""
            return d
        }
        return copy
    }

    /// Exports a desktop CatVod / TVBox Config Center compatible JSON string.
    public func exportCatVodConfigJSON() -> String {
        var root: [String: Any] = [:]
        if let q = credentials[CloudDriveProvider.quark.rawValue], q.isConfigured {
            root["quark"] = ["cookie": q.cookieOrToken, "folder": q.transferFolderName]
        }
        if let u = credentials[CloudDriveProvider.uc.rawValue], u.isConfigured {
            root["uc"] = ["cookie": u.cookieOrToken, "folder": u.transferFolderName]
        }
        if let a = credentials[CloudDriveProvider.alipan.rawValue], a.isConfigured {
            root["ali"] = ["token": a.cookieOrToken, "folder": a.transferFolderName]
        }
        if let c115 = credentials[CloudDriveProvider.cloud115.rawValue], c115.isConfigured {
            root["pan115"] = ["cookie": c115.cookieOrToken]
        }
        if let ty = credentials[CloudDriveProvider.tianyi.rawValue], ty.isConfigured {
            root["tianyi"] = ["cookie": ty.cookieOrToken, "username": ty.account, "password": ty.password]
        }
        if let m139 = credentials[CloudDriveProvider.mobile139.rawValue], m139.isConfigured {
            root["yd"] = ["token": m139.cookieOrToken]
        }
        if let p123 = credentials[CloudDriveProvider.pan123.rawValue], p123.isConfigured {
            root["pan123"] = ["token": p123.cookieOrToken, "username": p123.account, "password": p123.password]
        }
        if let bd = credentials[CloudDriveProvider.baidu.rawValue], bd.isConfigured {
            root["baidu"] = ["cookie": bd.cookieOrToken]
        }
        if !mountedDrives.isEmpty {
            root["mountedDrives"] = mountedDrives.map { d -> [String: Any] in
                [
                    "id": d.id,
                    "name": d.name,
                    "kind": d.kind.rawValue,
                    "serverURL": d.serverURL,
                    "rootPath": d.rootPath,
                    "username": d.username,
                    "password": d.password,
                    "token": d.token,
                    "enabled": d.enabled
                ]
            }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    /// Parses desktop CatVod / TVBox `config.json` (or Lgerkino exported config JSON) into updates for this config.
    public mutating func importCatVodConfigJSON(_ rawText: String) throws -> Int {
        let cleaned = VodRouteParser.stripJSONComments(rawText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = cleaned.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(
                domain: "Lgerkino.ConfigCenter",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "配置中心 JSON 格式无效，请粘贴完整的 JSON 对象"]
            )
        }

        let nowMs = Date().timeIntervalSince1970 * 1000
        var importedCount = 0

        func extractString(_ obj: Any?, keys: [String]) -> String {
            if let s = obj as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
            if let dict = obj as? [String: Any] {
                for k in keys {
                    if let v = dict[k] as? String, !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        return v.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
            }
            return ""
        }

        func applyProvider(_ provider: CloudDriveProvider, rawKeys: [String], tokenKeys: [String]) {
            for rk in rawKeys {
                guard let val = json[rk] else { continue }
                let tok = extractString(val, keys: tokenKeys)
                let acc = extractString(val, keys: ["username", "account", "phone", "user"])
                let pwd = extractString(val, keys: ["password", "pass", "pwd"])
                let folder = extractString(val, keys: ["folder", "transferFolderName", "saveDir"])
                guard !tok.isEmpty || (!acc.isEmpty && !pwd.isEmpty) else { continue }
                var cred = credential(for: provider)
                cred.enabled = true
                if !tok.isEmpty { cred.cookieOrToken = tok }
                if !acc.isEmpty { cred.account = acc }
                if !pwd.isEmpty { cred.password = pwd }
                if !folder.isEmpty { cred.transferFolderName = folder }
                cred.updatedAt = nowMs
                credentials[provider.rawValue] = cred
                importedCount += 1
                return
            }
        }

        applyProvider(.quark, rawKeys: ["quark", "quark_cookie", "quarkCookie"], tokenKeys: ["cookie", "token", "value"])
        applyProvider(.uc, rawKeys: ["uc", "uc_cookie", "ucCookie"], tokenKeys: ["cookie", "token", "value"])
        applyProvider(.alipan, rawKeys: ["ali", "alipan", "aliyun", "aliToken", "token"], tokenKeys: ["token", "refresh_token", "refreshToken", "token280", "cookie"])
        applyProvider(.cloud115, rawKeys: ["pan115", "115", "cloud115", "cookie115"], tokenKeys: ["cookie", "token", "value"])
        applyProvider(.tianyi, rawKeys: ["tianyi", "cloud189", "189", "ty"], tokenKeys: ["cookie", "token", "value"])
        applyProvider(.mobile139, rawKeys: ["yd", "mobile139", "139", "yun139", "caiyun"], tokenKeys: ["token", "authorization", "cookie", "value"])
        applyProvider(.pan123, rawKeys: ["pan123", "123", "p123"], tokenKeys: ["token", "cookie", "value"])
        applyProvider(.baidu, rawKeys: ["baidu", "bd", "baiduCookie"], tokenKeys: ["cookie", "bduss", "token", "value"])

        // Import Alist / WebDAV mounts (`mountedDrives`, `alist`, `webdav`)
        if let rawMounts = json["mountedDrives"] as? [[String: Any]] {
            for item in rawMounts {
                let server = (item["serverURL"] as? String ?? item["url"] as? String ?? item["server"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard server.lowercased().hasPrefix("http") else { continue }
                let id = (item["id"] as? String) ?? "mount-\(abs(server.hashValue))"
                let kindRaw = (item["kind"] as? String ?? "webdav").lowercased()
                let kind: MountedDriveKind = kindRaw == "alist" ? .alist : .webdav
                let mount = MountedDriveSource(
                    id: id,
                    name: (item["name"] as? String) ?? URL(string: server)?.host ?? kind.displayName,
                    kind: kind,
                    serverURL: server,
                    rootPath: (item["rootPath"] as? String) ?? "/",
                    username: (item["username"] as? String) ?? "",
                    password: (item["password"] as? String) ?? "",
                    token: (item["token"] as? String) ?? "",
                    enabled: (item["enabled"] as? Bool) ?? true,
                    updatedAt: nowMs
                )
                if let idx = mountedDrives.firstIndex(where: { $0.id == mount.id }) {
                    mountedDrives[idx] = mount
                } else {
                    mountedDrives.append(mount)
                }
                importedCount += 1
            }
        }

        if let rawAlist = json["alist"] as? [[String: Any]] {
            for (idx, item) in rawAlist.enumerated() {
                let server = (item["server"] as? String ?? item["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard server.lowercased().hasPrefix("http") else { continue }
                let id = "mount-alist-\(idx)-\(abs(server.hashValue))"
                let mount = MountedDriveSource(
                    id: id,
                    name: (item["name"] as? String) ?? "Alist \(idx + 1)",
                    kind: .alist,
                    serverURL: server,
                    rootPath: (item["rootPath"] as? String) ?? "/",
                    username: (item["username"] as? String) ?? "",
                    password: (item["password"] as? String) ?? "",
                    token: (item["token"] as? String) ?? "",
                    enabled: true,
                    updatedAt: nowMs
                )
                if let existingIdx = mountedDrives.firstIndex(where: { $0.serverURL == mount.serverURL && $0.kind == .alist }) {
                    mountedDrives[existingIdx] = mount
                } else {
                    mountedDrives.append(mount)
                }
                importedCount += 1
            }
        }

        if importedCount > 0 {
            updatedAt = nowMs
        }
        return importedCount
    }

    private enum CodingKeys: String, CodingKey {
        case credentials, mountedDrives, preferredPlayOrder, syncConfigAcrossDevices, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.credentials = (try? c.decodeIfPresent([String: CloudDriveCredential].self, forKey: .credentials)) ?? [:]
        self.mountedDrives = (try? c.decodeIfPresent([MountedDriveSource].self, forKey: .mountedDrives)) ?? []
        let order = (try? c.decodeIfPresent([String].self, forKey: .preferredPlayOrder)) ?? Self.defaultOrder
        self.preferredPlayOrder = order.isEmpty ? Self.defaultOrder : order
        self.syncConfigAcrossDevices = (try? c.decodeIfPresent(Bool.self, forKey: .syncConfigAcrossDevices)) ?? true
        self.updatedAt = (try? c.decodeIfPresent(Double.self, forKey: .updatedAt)) ?? 0
    }
}

// MARK: - Cloud Drive Share Link Extraction & Internal Play Token

public struct CloudShareLink: Equatable, Hashable, Sendable {
    public let provider: CloudDriveProvider
    public let shareId: String
    public let passcode: String?
    public let originalURL: String

    public init(provider: CloudDriveProvider, shareId: String, passcode: String? = nil, originalURL: String) {
        self.provider = provider
        self.shareId = shareId
        self.passcode = passcode
        self.originalURL = originalURL
    }

    /// Parses a single URL string (including `push://https://...`) into a `CloudShareLink` if it matches a known cloud drive.
    public static func parse(urlString: String) -> CloudShareLink? {
        var cleaned = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.lowercased().hasPrefix("push://") {
            cleaned = String(cleaned.dropFirst("push://".count))
        }
        guard cleaned.lowercased().hasPrefix("http://") || cleaned.lowercased().hasPrefix("https://") else {
            return nil
        }

        // Extract passcode from `?pwd=xxxx` or `#xxxx`
        let comps = URLComponents(string: cleaned)
        let queryPwd = comps?.queryItems?.first(where: {
            let n = $0.name.lowercased()
            return n == "pwd" || n == "password" || n == "passcode"
        })?.value

        // Quark: https://pan.quark.cn/s/<pwdId>
        if let m = firstCapture(#"https?://pan\.quark\.cn/s/([0-9A-Za-z]+)"#, in: cleaned) {
            return CloudShareLink(provider: .quark, shareId: m, passcode: queryPwd, originalURL: cleaned)
        }
        // UC: https://drive.uc.cn/s/<pwdId>
        if let m = firstCapture(#"https?://(?:drive|fast)\.uc\.cn/s/([0-9A-Za-z]+)"#, in: cleaned) {
            return CloudShareLink(provider: .uc, shareId: m, passcode: queryPwd, originalURL: cleaned)
        }
        // Alipan: https://www.alipan.com/s/<shareId> or aliyundrive.com/s/<shareId>
        if let m = firstCapture(#"https?://(?:www\.)?(?:alipan|aliyundrive)\.com/s/([0-9A-Za-z]+)"#, in: cleaned) {
            return CloudShareLink(provider: .alipan, shareId: m, passcode: queryPwd, originalURL: cleaned)
        }
        // 115: https://115.com/s/<shareCode> or 115cdn.com/s/<shareCode> or anxia.com/s/<shareCode>
        if let m = firstCapture(#"https?://(?:www\.)?(?:115|115cdn|anxia)\.com/s/([0-9A-Za-z]+)"#, in: cleaned) {
            return CloudShareLink(provider: .cloud115, shareId: m, passcode: queryPwd, originalURL: cleaned)
        }
        // Tianyi: https://cloud.189.cn/t/<code> or ?code=<code>
        if let m = firstCapture(#"https?://cloud\.189\.cn/(?:t/|web/share\?code=)([0-9A-Za-z]+)"#, in: cleaned) {
            return CloudShareLink(provider: .tianyi, shareId: m, passcode: queryPwd, originalURL: cleaned)
        }
        // 123Pan: https://www.123pan.com/s/<key> (and mirrors)
        if let m = firstCapture(#"https?://(?:www\.)?123(?:pan|684|865|912)\.(?:com|cn)/s/([0-9A-Za-z\-_]+)"#, in: cleaned) {
            return CloudShareLink(provider: .pan123, shareId: m, passcode: queryPwd, originalURL: cleaned)
        }
        // Mobile 139
        if cleaned.lowercased().contains("caiyun.139.com") || cleaned.lowercased().contains("yun.139.com") {
            let sid = comps?.queryItems?.first(where: { $0.name == "linkID" })?.value
                ?? cleaned.split(separator: "/").last.map(String.init)
                ?? cleaned
            return CloudShareLink(provider: .mobile139, shareId: sid, passcode: queryPwd, originalURL: cleaned)
        }
        // Baidu: https://pan.baidu.com/s/<surl>
        if let m = firstCapture(#"https?://pan\.baidu\.com/s/([0-9A-Za-z\-_]+)"#, in: cleaned) {
            return CloudShareLink(provider: .baidu, shareId: m, passcode: queryPwd, originalURL: cleaned)
        }
        return nil
    }

    /// Scans an arbitrary HTML or text page and extracts all unique cloud drive share links (with nearby extraction codes).
    public static func extractAll(from text: String) -> [CloudShareLink] {
        let pattern = #"https?://(?:pan\.quark\.cn/s/[0-9A-Za-z]+|(?:drive|fast)\.uc\.cn/s/[0-9A-Za-z]+|(?:www\.)?(?:alipan|aliyundrive)\.com/s/[0-9A-Za-z]+|(?:www\.)?(?:115|115cdn|anxia)\.com/s/[0-9A-Za-z]+|cloud\.189\.cn/(?:t/[0-9A-Za-z]+|web/share\?code=[0-9A-Za-z]+)|(?:www\.)?123(?:pan|684|865|912)\.(?:com|cn)/s/[0-9A-Za-z\-_]+|(?:caiyun|yun)\.139\.com/[^\s"'<>]+|pan\.baidu\.com/s/[0-9A-Za-z\-_]+)(?:\?[^\s"'<>#]*)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let ns = text as NSString
        var results: [CloudShareLink] = []
        var seen: Set<String> = []

        for match in regex.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length)) {
            let rawURL = ns.substring(with: match.range)
                .trimmingCharacters(in: CharacterSet(charactersIn: ".,;\"'<>()[]{}"))
            guard var parsed = parse(urlString: rawURL) else { continue }
            let dedupKey = "\(parsed.provider.rawValue)::\(parsed.shareId)"
            guard seen.insert(dedupKey).inserted else { continue }

            // Look ahead up to 40 chars for an explicit extraction code like `提取码: abcd` or `密码：1234`
            if parsed.passcode == nil {
                let tailStart = match.range.location + match.range.length
                let tailLen = min(48, ns.length - tailStart)
                if tailLen > 0 {
                    let snippet = ns.substring(with: NSRange(location: tailStart, length: tailLen))
                    if let code = firstCapture(#"(?:提取码|访问码|密码|pwd)[：:\s]*([0-9A-Za-z]{4,6})"#, in: snippet) {
                        parsed = CloudShareLink(
                            provider: parsed.provider,
                            shareId: parsed.shareId,
                            passcode: code,
                            originalURL: parsed.originalURL
                        )
                    }
                }
            }
            results.append(parsed)
        }
        return results
    }

    private static func firstCapture(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1,
              m.range(at: 1).location != NSNotFound else {
            return nil
        }
        return ns.substring(with: m.range(at: 1))
    }
}

/// Encodes and decodes internal `cloudpan://` episode play tokens so expanded share files are lazily resolved at play time.
public struct CloudPanPlayToken: Equatable, Hashable, Sendable {
    public let provider: CloudDriveProvider
    public let shareId: String
    public let stoken: String
    public let fileId: String
    public let fileToken: String
    public let fileName: String
    public let passcode: String
    public let directURL: String

    public init(
        provider: CloudDriveProvider,
        shareId: String = "",
        stoken: String = "",
        fileId: String = "",
        fileToken: String = "",
        fileName: String = "",
        passcode: String = "",
        directURL: String = ""
    ) {
        self.provider = provider
        self.shareId = shareId
        self.stoken = stoken
        self.fileId = fileId
        self.fileToken = fileToken
        self.fileName = fileName
        self.passcode = passcode
        self.directURL = directURL
    }

    public var encodedURLString: String {
        var comps = URLComponents()
        comps.scheme = "cloudpan"
        comps.host = provider.rawValue
        var items: [URLQueryItem] = []
        if !shareId.isEmpty { items.append(URLQueryItem(name: "sid", value: shareId)) }
        if !stoken.isEmpty { items.append(URLQueryItem(name: "stoken", value: stoken)) }
        if !fileId.isEmpty { items.append(URLQueryItem(name: "fid", value: fileId)) }
        if !fileToken.isEmpty { items.append(URLQueryItem(name: "ftok", value: fileToken)) }
        if !fileName.isEmpty { items.append(URLQueryItem(name: "name", value: fileName)) }
        if !passcode.isEmpty { items.append(URLQueryItem(name: "pwd", value: passcode)) }
        if !directURL.isEmpty { items.append(URLQueryItem(name: "url", value: directURL)) }
        comps.queryItems = items
        return comps.string ?? "cloudpan://\(provider.rawValue)"
    }

    public static func parse(_ raw: String) -> CloudPanPlayToken? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("cloudpan://"),
              let comps = URLComponents(string: trimmed),
              let host = comps.host?.lowercased(),
              let provider = CloudDriveProvider(rawValue: host) else {
            return nil
        }
        let q = Dictionary((comps.queryItems ?? []).compactMap { item -> (String, String)? in
            guard let v = item.value else { return nil }
            return (item.name, v)
        }, uniquingKeysWith: { first, _ in first })
        return CloudPanPlayToken(
            provider: provider,
            shareId: q["sid"] ?? "",
            stoken: q["stoken"] ?? "",
            fileId: q["fid"] ?? "",
            fileToken: q["ftok"] ?? "",
            fileName: q["name"] ?? "",
            passcode: q["pwd"] ?? "",
            directURL: q["url"] ?? ""
        )
    }
}

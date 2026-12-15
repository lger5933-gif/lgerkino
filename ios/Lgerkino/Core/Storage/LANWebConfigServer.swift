import Foundation
#if canImport(Network)
import Network
#endif
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Local Web Config Push Protocol (局域网网页配置页面)

/// Incoming configuration payload pushed from any browser on the same Wi-Fi (or local Safari)
/// into Lgerkino's built-in HTTP configuration page.
public enum LANWebConfigSubmission: Equatable, Identifiable, Sendable {
    case subscription(url: String, name: String)
    case cloudDrive(provider: CloudDriveProvider, credential: String, folder: String)
    case mountedDrive(name: String, kind: MountedDriveKind, serverURL: String, rootPath: String, username: String, password: String, token: String)
    case configJSON(rawJSON: String)

    public var id: String {
        switch self {
        case .subscription(let url, let name): return "sub|\(url)|\(name)"
        case .cloudDrive(let provider, let cred, _): return "cloud|\(provider.rawValue)|\(cred.count)"
        case .mountedDrive(let name, let kind, let url, _, _, _, _): return "mount|\(kind.rawValue)|\(name)|\(url)"
        case .configJSON(let raw): return "json|\(raw.count)"
        }
    }

    public var summaryTitle: String {
        switch self {
        case .subscription(_, let name):
            return name.isEmpty ? "推送点播 / 直播订阅" : "推送订阅「\(name)」"
        case .cloudDrive(let provider, _, _):
            return "推送「\(provider.displayName)」凭证"
        case .mountedDrive(let name, let kind, _, _, _, _, _):
            return "挂载 \(kind.badgeTitle)「\(name)」"
        case .configJSON:
            return "推送整段配置中心 JSON"
        }
    }

    public var summaryDetail: String {
        switch self {
        case .subscription(let url, _):
            return url
        case .cloudDrive(let provider, let cred, let folder):
            let preview = cred.count > 24 ? "\(cred.prefix(12))…\(cred.suffix(6))" : cred
            return "\(provider.displayName) · 凭证 \(cred.count) 字符（\(preview)）· 目录 \(folder)"
        case .mountedDrive(_, _, let serverURL, let rootPath, _, _, _):
            return "\(serverURL)（根目录 \(rootPath)）"
        case .configJSON(let raw):
            return "共 \(raw.count) 字符，确认后将合并导入本地配置中心"
        }
    }
}

public enum LANWebConfigProtocol {
    public static let maxHeaderBytes = 16 * 1024
    public static let maxBodyBytes = 128 * 1024
    public static let maxFieldLength = 32 * 1024
    public static let sessionLifetime: TimeInterval = 10 * 60
    public static let maxWrongCodeAttempts = 10

    public struct HTTPRequest: Equatable, Sendable {
        public let method: String
        public let path: String
        public let query: [String: String]
        public let headers: [String: String]
        public let body: Data
    }

    public enum ParseOutcome: Equatable, Sendable {
        case incomplete
        case request(HTTPRequest)
        case rejected(Int)
    }

    public static func generateAccessCode() -> String {
        String(format: "%06d", Int.random(in: 0...999_999))
    }

    /// Constant-time comparison for the 6-digit access code.
    public static func matchesCode(_ candidate: String, expected: String) -> Bool {
        let a = Array(candidate.utf8)
        let b = Array(expected.utf8)
        guard a.count == b.count, !b.isEmpty else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count {
            diff |= a[i] ^ b[i]
        }
        return diff == 0
    }

    public static func parseHTTPRequest(_ data: Data) -> ParseOutcome {
        let separator = Data("\r\n\r\n".utf8)
        guard let range = data.range(of: separator) else {
            return data.count > maxHeaderBytes ? .rejected(431) : .incomplete
        }
        let headerLength = range.lowerBound - data.startIndex
        guard headerLength <= maxHeaderBytes else { return .rejected(431) }

        let headerText = String(decoding: data[data.startIndex..<range.lowerBound], as: UTF8.self)
        var lines = headerText.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return .rejected(400) }
        let requestLine = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: true)
        guard requestLine.count >= 3,
              requestLine[2].hasPrefix("HTTP/1."),
              requestLine[1].hasPrefix("/") else {
            return .rejected(400)
        }

        var headers: [String: String] = [:]
        for line in lines where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { return .rejected(400) }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = val
        }

        if headers["transfer-encoding"] != nil {
            return .rejected(411)
        }

        var contentLength = 0
        if let rawLen = headers["content-length"] {
            guard let parsed = Int(rawLen), parsed >= 0 else { return .rejected(400) }
            guard parsed <= maxBodyBytes else { return .rejected(413) }
            contentLength = parsed
        }

        let bodyStart = range.upperBound
        guard data.endIndex - bodyStart >= contentLength else {
            return .incomplete
        }

        let rawTarget = String(requestLine[1])
        let targetParts = rawTarget.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let path = String(targetParts[0])
        let query = targetParts.count > 1 ? decodeFormURLEncoded(String(targetParts[1])) : [:]
        let body = Data(data[bodyStart..<(bodyStart + contentLength)])

        return .request(HTTPRequest(
            method: String(requestLine[0]).uppercased(),
            path: path,
            query: query,
            headers: headers,
            body: body
        ))
    }

    public static func decodeFormURLEncoded(_ raw: String) -> [String: String] {
        var result: [String: String] = [:]
        for pair in raw.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let first = parts.first else { continue }
            let key = decodeURIComponent(String(first))
            guard !key.isEmpty else { continue }
            let value = parts.count > 1 ? decodeURIComponent(String(parts[1])) : ""
            if result[key] == nil {
                result[key] = value
            }
        }
        return result
    }

    private static func decodeURIComponent(_ raw: String) -> String {
        raw.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? raw
    }

    /// Converts a submitted web form into a strongly typed `LANWebConfigSubmission`.
    public static func buildSubmission(from form: [String: String]) -> LANWebConfigSubmission? {
        func field(_ key: String) -> String {
            String((form[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxFieldLength))
        }

        let kind = field("kind").lowercased()
        switch kind {
        case "subscription", "sub", "":
            let url = field("url")
            guard !url.isEmpty else { return nil }
            return .subscription(url: url, name: field("name"))

        case "cloud", "clouddrive":
            guard let provider = CloudDriveProvider(rawValue: field("provider")) else { return nil }
            let credential = field("credential")
            guard !credential.isEmpty else { return nil }
            let folder = field("folder").isEmpty ? "Lgerkino" : field("folder")
            return .cloudDrive(provider: provider, credential: credential, folder: folder)

        case "mount", "mounted":
            let serverURL = field("server_url")
            guard !serverURL.isEmpty else { return nil }
            let mountKind = MountedDriveKind(rawValue: field("mount_kind")) ?? .alist
            let name = field("mount_name").isEmpty ? (URL(string: serverURL)?.host ?? mountKind.displayName) : field("mount_name")
            let rootPath = field("root_path").isEmpty ? "/" : field("root_path")
            return .mountedDrive(
                name: name,
                kind: mountKind,
                serverURL: serverURL,
                rootPath: rootPath,
                username: field("username"),
                password: field("password"),
                token: field("token")
            )

        case "json", "config_json":
            let rawJSON = field("raw_json")
            guard !rawJSON.isEmpty else { return nil }
            return .configJSON(rawJSON: rawJSON)

        default:
            return nil
        }
    }

    /// Renders a clean, self-contained HTML configuration page (zero external scripts/fonts)
    /// that works in any mobile or desktop browser on the local Wi-Fi.
    public static func renderConfigPageHTML(
        code: String,
        deviceName: String,
        notice: String? = nil,
        isError: Bool = false
    ) -> String {
        let escapedDevice = escapeHTML(deviceName)
        let noticeBlock: String
        if let notice, !notice.isEmpty {
            let color = isError ? "#F59E0B" : "#34D399"
            noticeBlock = """
            <div class="banner" style="border-color:\(color);color:\(color);">\(escapeHTML(notice))</div>
            """
        } else {
            noticeBlock = ""
        }

        let providerOptions = CloudDriveProvider.allCases.map { p in
            "<option value=\"\(p.rawValue)\">\(escapeHTML(p.displayName))</option>"
        }.joined(separator: "\n")

        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1">
        <title>Lgerkino 局域网配置页面</title>
        <style>
        *{box-sizing:border-box}
        body{margin:0;padding:18px 14px 40px;background:#0B0C10;color:#F3F4F6;font-family:-apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif;line-height:1.5}
        .wrap{max-width:620px;margin:0 auto}
        h1{margin:0 0 4px;font-size:21px;color:#FBBF24}
        .sub{margin:0 0 16px;font-size:13px;color:#9CA3AF}
        .banner{margin:0 0 16px;padding:12px 14px;border-radius:12px;border:1px solid #34D399;background:rgba(255,255,255,.04);font-size:13.5px;font-weight:600}
        .card{background:#141720;border:1px solid rgba(255,255,255,.09);border-radius:16px;padding:16px;margin-bottom:16px}
        .card h2{margin:0 0 6px;font-size:16px;color:#F9FAFB}
        .hint{margin:0 0 12px;font-size:12.5px;color:#9CA3AF}
        label{display:block;margin:10px 0 5px;font-size:12.5px;color:#D1D5DB;font-weight:500}
        input,select,textarea{width:100%;padding:10px 12px;border-radius:10px;border:1px solid rgba(255,255,255,.14);background:#0D1017;color:#F9FAFB;font-size:14px;outline:none}
        textarea{min-height:92px;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:12.5px}
        button{margin-top:12px;width:100%;padding:11px 14px;border:0;border-radius:10px;background:linear-gradient(135deg,#F59E0B,#D97706);color:#0B0C10;font-size:14.5px;font-weight:700;cursor:pointer}
        .foot{text-align:center;font-size:12px;color:#6B7280;margin-top:12px}
        </style>
        </head>
        <body>
        <div class="wrap">
          <h1>Lgerkino 本地配置页面</h1>
          <p class="sub">当前设备：\(escapedDevice) · 推送后请在 App 屏幕上点「确认应用」</p>
          \(noticeBlock)

          <form class="card" method="POST" action="/\(escapeHTML(code))/submit">
            <input type="hidden" name="kind" value="subscription">
            <h2>1. 推送点播 / 直播订阅链接</h2>
            <p class="hint">支持 TVBox 单仓/多仓/加密源、玩偶等网盘站、MoonTV JSON、苹果CMS、M3U/TXT 直播源。</p>
            <label>订阅链接 URL（必填）</label>
            <input type="text" name="url" placeholder="https://example.com/tvbox.json" required>
            <label>订阅名称（可选）</label>
            <input type="text" name="name" placeholder="如：自用聚合源">
            <button type="submit">推送订阅到 Lgerkino</button>
          </form>

          <form class="card" method="POST" action="/\(escapeHTML(code))/submit">
            <input type="hidden" name="kind" value="cloud">
            <h2>2. 推送网盘 Cookie / Token</h2>
            <p class="hint">在电脑或手机浏览器复制网盘凭证后直接推送到本机，无需手打。</p>
            <label>选择网盘</label>
            <select name="provider">\(providerOptions)</select>
            <label>Cookie 或 Refresh Token（必填）</label>
            <textarea name="credential" placeholder="粘贴完整 Cookie 或 32 位 Refresh Token..." required></textarea>
            <label>播放转存目录（可选）</label>
            <input type="text" name="folder" value="Lgerkino">
            <button type="submit">推送网盘凭证到 Lgerkino</button>
          </form>

          <form class="card" method="POST" action="/\(escapeHTML(code))/submit">
            <input type="hidden" name="kind" value="mount">
            <h2>3. 挂载 Alist / OpenList / WebDAV 片库</h2>
            <p class="hint">挂载后直接显示在影院片源列表中。</p>
            <label>协议类型</label>
            <select name="mount_kind">
              <option value="alist">Alist / OpenList</option>
              <option value="webdav">WebDAV 网盘 / NAS</option>
            </select>
            <label>挂载名称</label>
            <input type="text" name="mount_name" placeholder="如：家庭 4K 片库">
            <label>服务器地址（必填）</label>
            <input type="text" name="server_url" placeholder="https://alist.example.com 或 https://dav.jianguoyun.com/dav/" required>
            <label>起始路径</label>
            <input type="text" name="root_path" value="/">
            <label>账号（可选）</label>
            <input type="text" name="username" placeholder="用户名或邮箱">
            <label>密码（可选）</label>
            <input type="password" name="password" placeholder="密码或应用专用密码">
            <label>Alist Token（可选）</label>
            <input type="text" name="token" placeholder="alist-...">
            <button type="submit">推送挂载片库到 Lgerkino</button>
          </form>

          <form class="card" method="POST" action="/\(escapeHTML(code))/submit">
            <input type="hidden" name="kind" value="json">
            <h2>4. 批量导入配置中心 JSON</h2>
            <p class="hint">直接粘贴电脑端 config.json（含 quark / uc / ali / pan115 / mountedDrives 等字段）。</p>
            <label>JSON 内容（必填）</label>
            <textarea name="raw_json" placeholder="{ &quot;quark&quot;: { &quot;cookie&quot;: &quot;...&quot; } }" required></textarea>
            <button type="submit">推送 JSON 到 Lgerkino</button>
          </form>

          <p class="foot">仅在打开「网页配置」期间运行 · 离开页面或 10 分钟后自动关闭</p>
        </div>
        </body>
        </html>
        """
    }

    public static func renderCodePromptHTML(errorMessage: String? = nil) -> String {
        let errBlock = errorMessage.map {
            "<p style=\"color:#F59E0B;font-size:13px;margin:0 0 12px;\">\(escapeHTML($0))</p>"
        } ?? ""
        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <title>输入访问码 · Lgerkino</title>
        <style>
        body{margin:0;padding:36px 16px;background:#0B0C10;color:#F3F4F6;font-family:-apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif}
        .box{max-width:380px;margin:0 auto;background:#141720;border:1px solid rgba(255,255,255,.1);border-radius:16px;padding:22px}
        h1{margin:0 0 8px;font-size:19px;color:#FBBF24}
        p{margin:0 0 14px;font-size:13px;color:#9CA3AF}
        input{width:100%;box-sizing:border-box;padding:12px;border-radius:10px;border:1px solid rgba(255,255,255,.15);background:#0D1017;color:#F9FAFB;font-size:18px;letter-spacing:4px;text-align:center}
        button{margin-top:12px;width:100%;padding:11px;border:0;border-radius:10px;background:linear-gradient(135deg,#F59E0B,#D97706);color:#0B0C10;font-size:14.5px;font-weight:700}
        </style>
        </head>
        <body>
        <form class="box" method="GET" action="/enter">
          <h1>Lgerkino 局域网配置</h1>
          <p>请输入 Lgerkino 屏幕上显示的 6 位安全访问码：</p>
          \(errBlock)
          <input type="text" name="code" inputmode="numeric" maxlength="6" placeholder="000000" required>
          <button type="submit">进入配置页面</button>
        </form>
        </body>
        </html>
        """
    }

    public static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}

// MARK: - Live On-Device HTTP Config Server (NWListener)

@MainActor
public final class LANWebConfigServer: ObservableObject {
    public enum ServerState: Equatable {
        case idle
        case starting
        case listening(url: URL, code: String, expiresAt: Date)
        case stopped(reason: String)
    }

    @Published public private(set) var state: ServerState = .idle
    @Published public var pendingSubmission: LANWebConfigSubmission?
    @Published public var lastOutcomeMessage: String?

    private let serverQueue = DispatchQueue(label: "com.lgerkino.lan.webconfig.server")
    private var accessCode: String = ""
    private var wrongAttempts: Int = 0
    private var expiryTask: Task<Void, Never>?

    #if canImport(Network)
    private var listener: NWListener?
    #endif

    public init() {}

    public var activeURL: URL? {
        if case .listening(let url, _, _) = state { return url }
        return nil
    }

    public var isListening: Bool {
        if case .listening = state { return true }
        return false
    }

    public func start() {
        stop(reason: "")
        state = .starting
        wrongAttempts = 0
        pendingSubmission = nil

        let hostIP = CatVodLANScanner.localWiFiIPv4() ?? "127.0.0.1"
        let code = LANWebConfigProtocol.generateAccessCode()
        accessCode = code
        let deviceName = Self.currentDeviceName()

        #if canImport(Network)
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let nwListener: NWListener
        do {
            nwListener = try NWListener(using: params, on: .any)
        } catch {
            state = .stopped(reason: "无法启动本地配置页面服务：\(error.localizedDescription)")
            return
        }

        nwListener.stateUpdateHandler = { [weak self] nwState in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch nwState {
                case .ready:
                    if let port = nwListener.port?.rawValue,
                       let url = URL(string: "http://\(hostIP):\(port)/\(code)") {
                        let deadline = Date().addingTimeInterval(LANWebConfigProtocol.sessionLifetime)
                        self.state = .listening(url: url, code: code, expiresAt: deadline)
                        self.scheduleAutoStop()
                    }
                case .failed(let err):
                    self.stop(reason: "配置服务已中断：\(err.localizedDescription)")
                case .cancelled:
                    break
                default:
                    break
                }
            }
        }

        nwListener.newConnectionHandler = { [weak self] conn in
            self?.handleConnection(conn, expectedCode: code, deviceName: deviceName)
        }

        self.listener = nwListener
        nwListener.start(queue: serverQueue)
        #else
        state = .stopped(reason: "当前运行环境不支持本地网络监听")
        #endif
    }

    public func stop(reason: String = "") {
        expiryTask?.cancel()
        expiryTask = nil
        #if canImport(Network)
        listener?.cancel()
        listener = nil
        #endif
        pendingSubmission = nil
        if reason.isEmpty {
            state = .idle
        } else {
            state = .stopped(reason: reason)
        }
    }

    private func scheduleAutoStop() {
        expiryTask?.cancel()
        expiryTask = Task { [weak self] in
            let nanos = UInt64(LANWebConfigProtocol.sessionLifetime * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled else { return }
            self?.stop(reason: "为保障安全，配置页面已超过 10 分钟自动停止，点击下方可重新开启。")
        }
    }

    #if canImport(Network)
    nonisolated private func handleConnection(
        _ connection: NWConnection,
        expectedCode: String,
        deviceName: String
    ) {
        connection.start(queue: serverQueue)
        receiveLoop(connection: connection, buffer: Data(), expectedCode: expectedCode, deviceName: deviceName)
    }

    nonisolated private func receiveLoop(
        connection: NWConnection,
        buffer: Data,
        expectedCode: String,
        deviceName: String
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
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

            switch LANWebConfigProtocol.parseHTTPRequest(accumulated) {
            case .incomplete:
                if isComplete {
                    self.sendResponse(connection, status: 400, contentType: "text/plain; charset=utf-8", body: "Bad Request")
                } else {
                    self.receiveLoop(connection: connection, buffer: accumulated, expectedCode: expectedCode, deviceName: deviceName)
                }
            case .rejected(let code):
                self.sendResponse(connection, status: code, contentType: "text/plain; charset=utf-8", body: "Rejected (\(code))")
            case .request(let req):
                self.dispatchRequest(req, on: connection, expectedCode: expectedCode, deviceName: deviceName)
            }
        }
    }

    nonisolated private func dispatchRequest(
        _ req: LANWebConfigProtocol.HTTPRequest,
        on connection: NWConnection,
        expectedCode: String,
        deviceName: String
    ) {
        let trimmedPath = req.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        if trimmedPath.isEmpty {
            let html = LANWebConfigProtocol.renderCodePromptHTML()
            sendResponse(connection, status: 200, contentType: "text/html; charset=utf-8", body: html)
            return
        }

        if trimmedPath == "enter" {
            let typed = (req.query["code"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if LANWebConfigProtocol.matchesCode(typed, expected: expectedCode) {
                sendRedirect(connection, location: "/\(expectedCode)")
            } else {
                recordWrongCodeAttempt()
                let html = LANWebConfigProtocol.renderCodePromptHTML(errorMessage: "访问码不正确，请核对 Lgerkino 屏幕上的 6 位数字。")
                sendResponse(connection, status: 403, contentType: "text/html; charset=utf-8", body: html)
            }
            return
        }

        let segments = trimmedPath.split(separator: "/").map(String.init)
        guard let firstSegment = segments.first,
              LANWebConfigProtocol.matchesCode(firstSegment, expected: expectedCode) else {
            recordWrongCodeAttempt()
            let html = LANWebConfigProtocol.renderCodePromptHTML(errorMessage: "访问码已失效或不正确。")
            sendResponse(connection, status: 403, contentType: "text/html; charset=utf-8", body: html)
            return
        }

        if req.method == "GET" && segments.count == 1 {
            let html = LANWebConfigProtocol.renderConfigPageHTML(code: expectedCode, deviceName: deviceName)
            sendResponse(connection, status: 200, contentType: "text/html; charset=utf-8", body: html)
            return
        }

        if req.method == "POST" && segments.count == 2 && segments[1] == "submit" {
            let rawBody = String(decoding: req.body, as: UTF8.self)
            let form = LANWebConfigProtocol.decodeFormURLEncoded(rawBody)
            guard let submission = LANWebConfigProtocol.buildSubmission(from: form) else {
                let html = LANWebConfigProtocol.renderConfigPageHTML(
                    code: expectedCode,
                    deviceName: deviceName,
                    notice: "提交内容为空或格式有误，请检查必填字段后重试。",
                    isError: true
                )
                sendResponse(connection, status: 400, contentType: "text/html; charset=utf-8", body: html)
                return
            }

            Task { @MainActor [weak self] in
                guard let self, self.isListening else { return }
                self.pendingSubmission = submission
                self.lastOutcomeMessage = nil
                KinoHaptics.shared.tap()
            }

            let html = LANWebConfigProtocol.renderConfigPageHTML(
                code: expectedCode,
                deviceName: deviceName,
                notice: "已推送「\(submission.summaryTitle)」到 Lgerkino，请在设备屏幕上点击「确认应用」。",
                isError: false
            )
            sendResponse(connection, status: 200, contentType: "text/html; charset=utf-8", body: html)
            return
        }

        sendResponse(connection, status: 404, contentType: "text/plain; charset=utf-8", body: "Not Found")
    }

    nonisolated private func recordWrongCodeAttempt() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.wrongAttempts += 1
            if self.wrongAttempts >= LANWebConfigProtocol.maxWrongCodeAttempts {
                self.stop(reason: "错误访问码次数过多，配置页面已自动停止。")
            }
        }
    }

    nonisolated private func sendResponse(_ connection: NWConnection, status: Int, contentType: String, body: String) {
        let bodyData = Data(body.utf8)
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 400: reason = "Bad Request"
        case 403: reason = "Forbidden"
        case 404: reason = "Not Found"
        case 411: reason = "Length Required"
        case 413: reason = "Payload Too Large"
        case 431: reason = "Request Header Fields Too Large"
        default: reason = "Error"
        }
        let header =
            "HTTP/1.1 \(status) \(reason)\r\n" +
            "Content-Type: \(contentType)\r\n" +
            "Content-Length: \(bodyData.count)\r\n" +
            "Cache-Control: no-store\r\n" +
            "Connection: close\r\n\r\n"
        var payload = Data(header.utf8)
        payload.append(bodyData)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    nonisolated private func sendRedirect(_ connection: NWConnection, location: String) {
        let header =
            "HTTP/1.1 303 See Other\r\n" +
            "Location: \(location)\r\n" +
            "Content-Length: 0\r\n" +
            "Connection: close\r\n\r\n"
        connection.send(content: Data(header.utf8), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
    #endif

    private static func currentDeviceName() -> String {
        #if canImport(UIKit)
        let name = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Lgerkino" : name
        #else
        return Host.current().localizedName ?? "Lgerkino"
        #endif
    }
}

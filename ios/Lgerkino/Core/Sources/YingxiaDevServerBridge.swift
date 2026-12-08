import Foundation

// MARK: - Yingxia CLI (`yingxia serve`) Dev Server Configuration

public struct YingxiaDevConfig: Codable, Equatable, Hashable, Sendable {
    public let token: String
    public let revision: Int
    public let baseURL: URL

    public init(token: String, revision: Int, baseURL: URL) {
        self.token = token
        self.revision = revision
        self.baseURL = baseURL
    }

    /// Parses `"yingxiaDev": { "token": "...", "revision": 1 }` from a subscription JSON payload.
    /// Enforces strict LAN/loopback IP allowlist — public internet URLs always return `nil`.
    public static func parse(fromSubscriptionJSON data: Data, subscriptionURL: URL) -> YingxiaDevConfig? {
        guard YingxiaDevHostPolicy.isPrivateLANOrLoopback(url: subscriptionURL) else {
            return nil
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let devObj = root["yingxiaDev"] as? [String: Any] else {
            return nil
        }
        let token = (devObj["token"] as? String) ?? ""
        let revision: Int
        if let n = devObj["revision"] as? Int {
            revision = n
        } else if let n = devObj["revision"] as? NSNumber {
            revision = n.intValue
        } else {
            revision = 0
        }
        guard let scheme = subscriptionURL.scheme, let host = subscriptionURL.host else {
            return nil
        }
        var comps = URLComponents()
        comps.scheme = scheme
        comps.host = host
        comps.port = subscriptionURL.port
        guard let base = comps.url else { return nil }
        return YingxiaDevConfig(token: token, revision: revision, baseURL: base)
    }
}

// MARK: - Strict Private LAN / Loopback Security Policy

public enum YingxiaDevHostPolicy {
    /// Returns `true` ONLY for loopback (`localhost`, `127.x`, `::1`), mDNS `.local`, or RFC1918 private LAN IPs (`10.x`, `192.168.x`, `172.16-31.x`).
    public static func isPrivateLANOrLoopback(url: URL) -> Bool {
        guard let host = url.host?.lowercased(), !host.isEmpty else { return false }
        return isPrivateLANOrLoopback(host: host)
    }

    public static func isPrivateLANOrLoopback(host rawHost: String) -> Bool {
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host == "::1" || host.hasSuffix(".local") {
            return true
        }
        let octets = host.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4, octets.allSatisfy({ $0 >= 0 && $0 <= 255 }) else {
            return false
        }
        if octets[0] == 127 { return true }
        if octets[0] == 10 { return true }
        if octets[0] == 192 && octets[1] == 168 { return true }
        if octets[0] == 172 && (16...31).contains(octets[1]) { return true }
        return false
    }
}

// MARK: - Yingxia Dev Server Bridge (`/__yingxia/changes` & `/__yingxia/log`)

public actor YingxiaDevServerBridge {
    public static let shared = YingxiaDevServerBridge()

    private var activeConfig: YingxiaDevConfig?
    private var currentRevision: Int = 0
    private var pollTask: Task<Void, Never>?
    private var onHotReload: (@Sendable () async -> Void)?

    public init() {}

    public func isActive() -> Bool {
        activeConfig != nil
    }

    /// Starts handshake (`hello`) and `/__yingxia/changes` long-poll loop for a LAN `yingxia serve` instance.
    public func attach(config: YingxiaDevConfig, onHotReload: @escaping @Sendable () async -> Void) {
        guard YingxiaDevHostPolicy.isPrivateLANOrLoopback(url: config.baseURL) else { return }

        pollTask?.cancel()
        self.activeConfig = config
        self.currentRevision = config.revision
        self.onHotReload = onHotReload

        Task {
            await sendHello(config: config)
        }

        pollTask = Task { [weak self] in
            await self?.runChangesPollLoop(config: config)
        }
    }

    public func detach() {
        pollTask?.cancel()
        pollTask = nil
        activeConfig = nil
        onHotReload = nil
    }

    /// Sends real-time spider invocation telemetry (`home`/`category`/`detail`/`search`/`play`) to `/__yingxia/log`.
    public func logMethodCall(
        method: String,
        siteKey: String,
        durationMs: Int,
        itemCount: Int? = nil,
        error: String? = nil
    ) async {
        guard let config = activeConfig else { return }
        var payload: [String: Any] = [
            "kind": "call",
            "method": method,
            "site": siteKey,
            "durationMs": durationMs,
            "timestamp": Int(Date().timeIntervalSince1970 * 1000)
        ]
        if let itemCount { payload["count"] = itemCount }
        if let error { payload["error"] = error }
        await postLog(payload, config: config)
    }

    /// Forwards JS spider `console.log` / `console.error` output to the developer's terminal.
    public func logConsole(level: String = "log", message: String) async {
        guard let config = activeConfig else { return }
        let payload: [String: Any] = [
            "kind": "console",
            "level": level,
            "message": message,
            "timestamp": Int(Date().timeIntervalSince1970 * 1000)
        ]
        await postLog(payload, config: config)
    }

    private func sendHello(config: YingxiaDevConfig) async {
        let appVer = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "2.3.0"
        let osVer = ProcessInfo.processInfo.operatingSystemVersionString
        let payload: [String: Any] = [
            "kind": "hello",
            "app": "Lgerkino \(appVer)",
            "os": "iOS \(osVer)",
            "revision": config.revision
        ]
        await postLog(payload, config: config)
    }

    private func runChangesPollLoop(config: YingxiaDevConfig) async {
        while !Task.isCancelled {
            guard var comps = URLComponents(url: config.baseURL.appendingPathComponent("__yingxia/changes"), resolvingAgainstBaseURL: false) else {
                break
            }
            var queryItems = [URLQueryItem(name: "revision", value: "\(currentRevision)")]
            if !config.token.isEmpty {
                queryItems.append(URLQueryItem(name: "token", value: config.token))
            }
            comps.queryItems = queryItems
            guard let pollURL = comps.url else { break }

            var req = URLRequest(url: pollURL)
            req.timeoutInterval = 35
            if !config.token.isEmpty {
                req.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
            }

            do {
                let (data, response) = try await URLSession.shared.data(for: req)
                if let http = response as? HTTPURLResponse, http.statusCode == 200,
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let nextRev = (obj["revision"] as? NSNumber)?.intValue,
                   nextRev > currentRevision {
                    currentRevision = nextRev
                    if let reload = onHotReload {
                        await reload()
                    }
                }
            } catch {
                // Backoff briefly on timeout or transient disconnect
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }

    private func postLog(_ payload: [String: Any], config: YingxiaDevConfig) async {
        let logURL = config.baseURL.appendingPathComponent("__yingxia/log")
        var req = URLRequest(url: logURL)
        req.httpMethod = "POST"
        req.timeoutInterval = 5
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        if !config.token.isEmpty {
            req.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        _ = try? await URLSession.shared.data(for: req)
    }
}

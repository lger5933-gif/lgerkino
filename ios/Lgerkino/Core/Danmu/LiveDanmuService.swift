import Foundation

// MARK: - Live Danmu Target & Message Normalizer

public struct AngelLiveDanmuTarget: Hashable, Sendable {
    public let pluginKey: String
    public let platform: String
    public let platformName: String
    public let roomId: String
    public let userId: String?

    public init(
        pluginKey: String,
        platform: String,
        platformName: String,
        roomId: String,
        userId: String? = nil
    ) {
        self.pluginKey = pluginKey
        self.platform = platform
        self.platformName = platformName
        self.roomId = roomId
        self.userId = userId
    }
}

public enum LiveDanmuMessageNormalizer {
    public static func normalizeColor(_ raw: Any?) -> String {
        if let str = raw as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("#") && trimmed.count == 7 {
                return trimmed.uppercased()
            }
            if trimmed.lowercased().hasPrefix("0x"),
               let parsed = UInt32(trimmed.dropFirst(2), radix: 16) {
                return hexFromRGB(parsed)
            }
            if let num = UInt32(trimmed), num > 0 {
                return hexFromRGB(num)
            }
            return "#F5F6F8"
        }
        if let num = raw as? NSNumber {
            let value = num.uint32Value
            if value > 0 {
                return hexFromRGB(value)
            }
        }
        return "#F5F6F8"
    }

    public static func extractText(from message: [String: Any]) -> String {
        if let direct = message["text"] as? String {
            let trimmed = direct.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        if let segments = message["segments"] as? [[String: Any]], !segments.isEmpty {
            let joined = segments.map { seg -> String in
                let type = seg["type"] as? String
                if type == "image" {
                    return (seg["alt"] as? String) ?? "[表情]"
                }
                return (seg["text"] as? String) ?? ""
            }
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty { return joined }
        }
        if let img = message["image"] as? [String: Any],
           let alt = img["alt"] as? String {
            let trimmed = alt.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return ""
    }

    public static func parsePluginMessages(_ rawMessages: [[String: Any]]?) -> [DanmuItem] {
        guard let rawMessages, !rawMessages.isEmpty else { return [] }
        var out: [DanmuItem] = []
        out.reserveCapacity(rawMessages.count)
        for msg in rawMessages {
            let text = extractText(from: msg)
            guard !text.isEmpty else { continue }
            let nick = (msg["nickname"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            out.append(
                DanmuItem(
                    time: 0,
                    type: .scroll,
                    color: normalizeColor(msg["color"]),
                    text: text,
                    nickname: (nick?.isEmpty == false) ? nick : nil
                )
            )
        }
        return out
    }

    private static func hexFromRGB(_ value: UInt32) -> String {
        let rgb = value & 0xFF_FFFF
        if rgb == 0xFF_FFFF { return "#F5F6F8" }
        return String(format: "#%06X", rgb)
    }
}

// MARK: - Native URLSessionWebSocketTask Live Danmu Driver (plugin_js_v1)

private final class LiveWSDelegate: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    var onOpen: (() -> Void)?
    var onClose: ((URLSessionWebSocketTask.CloseCode, String) -> Void)?

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {
        onOpen?()
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        let reasonStr = reason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        onClose?(closeCode, reasonStr)
    }
}

/// Manages real-time WebSocket danmaku streams for Angel Live rooms (`plugin_js_v1` protocol:
/// Huya JCE, Douyu STT, Bilibili WS, Douyin Protobuf) with heartbeat timers, exponential reconnect,
/// and 60ms backpressure batch flushing into `DanmuEngine`.
@MainActor
public final class LiveDanmuService: ObservableObject {
    @Published public private(set) var status: LiveDanmuStatus = LiveDanmuStatus()

    private let angelLive: AngelLiveManager
    private weak var danmuEngine: DanmuEngine?

    private var activeTarget: AngelLiveDanmuTarget?
    private var activeConnId: String?
    private var wsSession: URLSession?
    private var wsDelegate: LiveWSDelegate?
    private var wsTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var flushTask: Task<Void, Never>?

    private var pendingBatch: [DanmuItem] = []
    private var seq: Int = 0
    private var reconnectAttempt: Int = 0

    // Seamless keep-alive: when a healthy connection (open >= 8s) is dropped by the server,
    // reconnect immediately without showing "重连中" or burning a reconnect attempt.
    private var connectedAt: Date?
    private var messagesThisConnection: Int = 0
    private var resumeTimestamps: [Date] = []
    private var resumeCount: Int = 0
    private var lastDropDetail: String?

    private static let maxReconnectAttempts = 4
    private static let reconnectDelaysNs: [UInt64] = [
        2_000_000_000,
        4_000_000_000,
        8_000_000_000,
        12_000_000_000
    ]

    public init(angelLive: AngelLiveManager, danmuEngine: DanmuEngine? = nil) {
        self.angelLive = angelLive
        self.danmuEngine = danmuEngine
    }

    public func attach(danmuEngine: DanmuEngine) {
        self.danmuEngine = danmuEngine
    }

    public func setUnsupported(_ label: String = "当前频道为 IPTV 直播流，暂无实时弹幕源") {
        seq &+= 1
        teardownConnection()
        activeTarget = nil
        status = LiveDanmuStatus(state: .unsupported, label: label, count: 0)
    }

    public func disconnect() {
        seq &+= 1
        teardownConnection()
        activeTarget = nil
        reconnectAttempt = 0
        status = LiveDanmuStatus(state: .idle, label: "未连接", count: 0)
    }

    public func connect(target: AngelLiveDanmuTarget) async {
        seq &+= 1
        let mySeq = seq
        teardownConnection()
        activeTarget = target
        reconnectAttempt = 0
        resumeTimestamps.removeAll()
        resumeCount = 0
        lastDropDetail = nil
        await openSession(target: target, mySeq: mySeq)
    }

    @discardableResult
    public func reconnect() async -> Bool {
        guard let target = activeTarget else { return false }
        await connect(target: target)
        return true
    }

    // MARK: - Session Lifecycle

    private func teardownConnection() {
        reconnectTask?.cancel()
        reconnectTask = nil
        heartbeatTask?.cancel()
        heartbeatTask = nil
        flushTask?.cancel()
        flushTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        pendingBatch.removeAll()

        if let task = wsTask {
            wsTask = nil
            task.cancel(with: .normalClosure, reason: nil)
        }
        if let session = wsSession {
            wsSession = nil
            session.invalidateAndCancel()
        }
        wsDelegate = nil

        if let connId = activeConnId, let target = activeTarget {
            activeConnId = nil
            Task { [angelLive] in
                await angelLive.destroyDanmakuSession(
                    pluginKey: target.pluginKey,
                    payload: ["connectionId": connId]
                )
            }
        } else {
            activeConnId = nil
        }
    }

    private func openSession(target: AngelLiveDanmuTarget, mySeq: Int, silent: Bool = false) async {
        connectedAt = nil
        messagesThisConnection = 0
        if !silent {
            status = LiveDanmuStatus(
                state: .connecting,
                label: "正在连接 \(target.platformName) 实时弹幕…",
                platformName: target.platformName,
                roomId: target.roomId,
                count: status.count,
                error: lastDropDetail
            )
        }

        do {
            let plan = try await angelLive.getDanmakuPlan(
                pluginKey: target.pluginKey,
                roomId: target.roomId,
                userId: target.userId
            )
            guard mySeq == seq else { return }

            let transport = plan["transport"] as? [String: Any] ?? [:]
            guard let wsURLString = transport["url"] as? String,
                  let wsURL = URL(string: wsURLString),
                  let scheme = wsURL.scheme?.lowercased(),
                  scheme == "ws" || scheme == "wss" else {
                throw AngelLiveError.unsupportedCapability("插件未返回有效的 WebSocket 弹幕地址")
            }

            let connId = "dm-\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(6))"
            activeConnId = connId

            let createRes = try await angelLive.createDanmakuSession(
                pluginKey: target.pluginKey,
                payload: [
                    "connectionId": connId,
                    "roomId": target.roomId,
                    "userId": target.userId ?? "",
                    "args": plan["args"] ?? [:],
                    "headers": plan["headers"] ?? [:],
                    "transport": transport
                ]
            )
            guard mySeq == seq else {
                await angelLive.destroyDanmakuSession(pluginKey: target.pluginKey, payload: ["connectionId": connId])
                return
            }

            var wsRequest = URLRequest(url: wsURL, timeoutInterval: 30)
            if let planHeaders = plan["headers"] as? [String: Any] {
                for (k, v) in planHeaders {
                    let s = "\(v)"
                    if !s.isEmpty {
                        wsRequest.setValue(s, forHTTPHeaderField: k)
                    }
                }
            }

            let delegate = LiveWSDelegate()
            let cfg = URLSessionConfiguration.ephemeral
            let wsSession = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
            let task = wsSession.webSocketTask(with: wsRequest)
            task.maximumMessageSize = 8 * 1024 * 1024

            self.wsDelegate = delegate
            self.wsSession = wsSession
            self.wsTask = task

            if let timerSpec = createRes["timer"] as? [String: Any] {
                applyTimer(timerSpec, pluginKey: target.pluginKey, connId: connId, mySeq: mySeq)
            }

            delegate.onOpen = { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, mySeq == self.seq, self.wsTask === task else { return }
                    self.reconnectAttempt = 0
                    self.connectedAt = Date()
                    self.messagesThisConnection = 0
                    self.status = LiveDanmuStatus(
                        state: .connected,
                        label: self.resumeCount > 0
                            ? "\(target.platformName) 实时弹幕已连接 · 自动续连 \(self.resumeCount) 次"
                            : "\(target.platformName) 实时弹幕已连接",
                        platformName: target.platformName,
                        roomId: target.roomId,
                        count: self.status.count,
                        error: self.lastDropDetail
                    )
                    do {
                        let openRes = try await self.angelLive.onDanmakuOpen(
                            pluginKey: target.pluginKey,
                            payload: ["connectionId": connId]
                        )
                        guard mySeq == self.seq, self.wsTask === task else { return }
                        await self.applyWrites(openRes["writes"] as? [[String: Any]], on: task)
                        if let t = openRes["timer"] as? [String: Any] {
                            self.applyTimer(t, pluginKey: target.pluginKey, connId: connId, mySeq: mySeq)
                        }
                        self.enqueueMessages(openRes["messages"] as? [[String: Any]], mySeq: mySeq)
                    } catch {
                        guard mySeq == self.seq else { return }
                        self.handleConnectionDrop(target: target, mySeq: mySeq, reason: Self.describe(error))
                    }
                }
            }

            delegate.onClose = { [weak self] _, reason in
                Task { @MainActor [weak self] in
                    guard let self, mySeq == self.seq, self.wsTask === task else { return }
                    self.handleConnectionDrop(
                        target: target,
                        mySeq: mySeq,
                        reason: reason.isEmpty ? "服务器关闭了弹幕连接" : reason
                    )
                }
            }

            task.resume()
            startReceiveLoop(task: task, target: target, connId: connId, mySeq: mySeq)
        } catch {
            guard mySeq == seq else { return }
            teardownConnection()
            if silent {
                // A silent resume failed (e.g. room-info request hiccup): fall back to normal back-off.
                scheduleReconnect(target: target, mySeq: mySeq, reason: Self.describe(error))
                return
            }
            status = LiveDanmuStatus(
                state: .error,
                label: "\(target.platformName) 弹幕连接失败",
                platformName: target.platformName,
                roomId: target.roomId,
                count: status.count,
                error: error.localizedDescription
            )
        }
    }

    private func startReceiveLoop(
        task: URLSessionWebSocketTask,
        target: AngelLiveDanmuTarget,
        connId: String,
        mySeq: Int
    ) {
        receiveTask?.cancel()
        receiveTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled && mySeq == self.seq && self.wsTask === task {
                do {
                    let message = try await task.receive()
                    guard mySeq == self.seq && self.wsTask === task else { break }

                    let payload: [String: Any]
                    switch message {
                    case .data(let binary):
                        payload = [
                            "connectionId": connId,
                            "frameType": "binary",
                            "bytesBase64": binary.base64EncodedString()
                        ]
                    case .string(let text):
                        payload = [
                            "connectionId": connId,
                            "frameType": "text",
                            "text": text
                        ]
                    @unknown default:
                        continue
                    }

                    // Keep stream alive even if a single malformed frame fails to decode
                    if let frameRes = try? await self.angelLive.onDanmakuFrame(
                        pluginKey: target.pluginKey,
                        payload: payload
                    ) {
                        guard mySeq == self.seq && self.wsTask === task else { break }
                        await self.applyWrites(frameRes["writes"] as? [[String: Any]], on: task)
                        if let t = frameRes["timer"] as? [String: Any], self.heartbeatTask == nil {
                            self.applyTimer(t, pluginKey: target.pluginKey, connId: connId, mySeq: mySeq)
                        }
                        self.enqueueMessages(frameRes["messages"] as? [[String: Any]], mySeq: mySeq)
                    }
                } catch {
                    guard mySeq == self.seq && self.wsTask === task else { break }
                    self.handleConnectionDrop(target: target, mySeq: mySeq, reason: Self.describe(error))
                    break
                }
            }
        }
    }

    private func applyWrites(_ writes: [[String: Any]]?, on task: URLSessionWebSocketTask) async {
        guard let writes, !writes.isEmpty else { return }
        for w in writes {
            let kind = w["kind"] as? String
            if kind == "binary", let b64 = w["bytesBase64"] as? String, !b64.isEmpty,
               let data = Data(base64Encoded: b64) {
                try? await task.send(.data(data))
            } else if kind == "text", let text = w["text"] as? String {
                try? await task.send(.string(text))
            }
        }
    }

    private func applyTimer(
        _ timer: [String: Any],
        pluginKey: String,
        connId: String,
        mySeq: Int
    ) {
        let mode = timer["mode"] as? String
        if mode == "off" {
            heartbeatTask?.cancel()
            heartbeatTask = nil
            return
        }
        guard mode == "heartbeat" else { return }
        let rawMs = (timer["intervalMs"] as? NSNumber)?.doubleValue ?? 30_000
        let clampedMs = max(5_000, min(120_000, rawMs))
        let sleepNs = UInt64(clampedMs * 1_000_000)

        heartbeatTask?.cancel()
        heartbeatTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled && mySeq == self.seq {
                try? await Task.sleep(nanoseconds: sleepNs)
                guard !Task.isCancelled && mySeq == self.seq, let task = self.wsTask else { break }
                if let res = try? await self.angelLive.onDanmakuTick(
                    pluginKey: pluginKey,
                    payload: ["connectionId": connId]
                ) {
                    guard mySeq == self.seq else { break }
                    await self.applyWrites(res["writes"] as? [[String: Any]], on: task)
                }
            }
        }
    }

    private func enqueueMessages(_ rawMessages: [[String: Any]]?, mySeq: Int) {
        guard mySeq == seq else { return }
        let items = LiveDanmuMessageNormalizer.parsePluginMessages(rawMessages)
        guard !items.isEmpty else { return }

        status.count += items.count
        messagesThisConnection += items.count
        pendingBatch.append(contentsOf: items)
        if pendingBatch.count > 120 {
            pendingBatch.removeFirst(pendingBatch.count - 120)
        }

        guard flushTask == nil else { return }
        flushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000)
            guard let self else { return }
            self.flushTask = nil
            guard mySeq == self.seq, !self.pendingBatch.isEmpty else { return }
            let batchCount = min(60, self.pendingBatch.count)
            let batch = Array(self.pendingBatch.prefix(batchCount))
            self.pendingBatch.removeFirst(batchCount)
            for bullet in batch {
                self.danmuEngine?.emitRealtimeBullet(bullet)
            }
        }
    }

    private static func describe(_ error: Error) -> String {
        let ns = error as NSError
        return "\(ns.localizedDescription)（\(ns.domain) \(ns.code)）"
    }

    /// A connection that stayed up for a while and then got dropped (Huya closes idle / un-heartbeated
    /// sockets on a fixed cycle) is resumed immediately and silently; anything that fails fast goes
    /// through the normal back-off with the 4-attempt limit.
    private func handleConnectionDrop(target: AngelLiveDanmuTarget, mySeq: Int, reason: String) {
        guard mySeq == seq else { return }
        let alive = connectedAt.map { Date().timeIntervalSince($0) } ?? 0
        let received = messagesThisConnection
        teardownConnection()
        connectedAt = nil

        if alive > 0 {
            lastDropDetail = "上次连接 \(Int(alive.rounded())) 秒后断开（本次收到 \(received) 条）：\(reason)"
        }

        let now = Date()
        resumeTimestamps.removeAll { now.timeIntervalSince($0) > 600 }
        if alive >= 8, resumeTimestamps.count < 40 {
            resumeTimestamps.append(now)
            resumeCount += 1
            reconnectAttempt = 0
            reconnectTask?.cancel()
            reconnectTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled, let self, mySeq == self.seq else { return }
                await self.openSession(target: target, mySeq: mySeq, silent: true)
            }
            return
        }
        scheduleReconnect(target: target, mySeq: mySeq, reason: lastDropDetail ?? reason)
    }

    private func scheduleReconnect(target: AngelLiveDanmuTarget, mySeq: Int, reason: String) {
        guard mySeq == seq else { return }
        if reconnectAttempt >= Self.maxReconnectAttempts {
            status = LiveDanmuStatus(
                state: .error,
                label: "\(target.platformName) 弹幕连接已断开",
                platformName: target.platformName,
                roomId: target.roomId,
                count: status.count,
                error: reason
            )
            return
        }

        let delayIdx = min(reconnectAttempt, Self.reconnectDelaysNs.count - 1)
        let delayNs = Self.reconnectDelaysNs[delayIdx]
        reconnectAttempt += 1
        status = LiveDanmuStatus(
            state: .connecting,
            label: "\(target.platformName) 弹幕重连中 (\(reconnectAttempt)/\(Self.maxReconnectAttempts))…",
            platformName: target.platformName,
            roomId: target.roomId,
            count: status.count,
            error: reason
        )

        reconnectTask?.cancel()
        reconnectTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled, let self, mySeq == self.seq else { return }
            await self.openSession(target: target, mySeq: mySeq)
        }
    }
}

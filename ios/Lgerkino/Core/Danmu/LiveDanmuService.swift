import Foundation
import Network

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

// MARK: - Network.framework WebSocket Transport (plugin_js_v1)

public enum LiveWSMessage: Sendable {
    case data(Data)
    case string(String)
}

struct LiveWSClosed: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
}

/// WebSocket transport built on Network.framework instead of `URLSessionWebSocketTask`.
///
/// `URLSessionWebSocketTask` offers `permessage-deflate`, and Apple's inflater fails on larger
/// compressed frames with `NSPOSIXErrorDomain 100 "Protocol error"` — Huya's push burst trips it
/// about one second after joining, so every connection died immediately and kept reconnecting.
/// `NWProtocolWebSocket` never offers the extension, so servers send plain frames.
final class LiveWebSocketTransport: @unchecked Sendable {
    let messages: AsyncThrowingStream<LiveWSMessage, Error>
    var onOpen: (@Sendable () -> Void)?

    private let connection: NWConnection
    private let continuation: AsyncThrowingStream<LiveWSMessage, Error>.Continuation
    private let queue = DispatchQueue(label: "com.lgerkino.livedanmu.websocket")
    private let lock = NSLock()
    private var finished = false

    init(url: URL, headers: [String: String], maximumMessageSize: Int = 8 * 1024 * 1024) {
        var cont: AsyncThrowingStream<LiveWSMessage, Error>.Continuation?
        messages = AsyncThrowingStream<LiveWSMessage, Error> { cont = $0 }
        continuation = cont!

        let ws = NWProtocolWebSocket.Options()
        ws.autoReplyPing = true
        ws.maximumMessageSize = maximumMessageSize
        if !headers.isEmpty {
            ws.setAdditionalHeaders(headers.map { (name: $0.key, value: $0.value) })
        }
        let params: NWParameters = url.scheme?.lowercased() == "wss" ? .tls : .tcp
        params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
        connection = NWConnection(to: .url(url), using: params)
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.onOpen?()
                self.receiveNext()
            case .waiting(let error):
                self.finish(LiveWSClosed(reason: "无法连接弹幕服务器：\(error.debugDescription)"))
            case .failed(let error):
                self.finish(LiveWSClosed(reason: "弹幕连接失败：\(error.debugDescription)"))
            case .cancelled:
                self.finish(LiveWSClosed(reason: "弹幕连接已关闭"))
            default:
                break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self, self.connection.state != .ready else { return }
            self.finish(LiveWSClosed(reason: "连接弹幕服务器超时"))
        }
    }

    private func receiveNext() {
        connection.receiveMessage { [weak self] content, context, isComplete, error in
            guard let self else { return }
            if let error {
                self.finish(LiveWSClosed(reason: "弹幕连接中断：\(error.debugDescription)"))
                return
            }
            let meta = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
            switch meta?.opcode {
            case .some(.binary):
                self.continuation.yield(.data(content ?? Data()))
            case .some(.text):
                self.continuation.yield(.string(String(decoding: content ?? Data(), as: UTF8.self)))
            case .some(.close):
                let code = meta.map { "\($0.closeCode)" } ?? "-"
                self.finish(LiveWSClosed(reason: "服务器关闭了弹幕连接（\(code)）"))
                return
            case .none:
                if isComplete && (content?.isEmpty ?? true) {
                    self.finish(LiveWSClosed(reason: "服务器结束了弹幕连接"))
                    return
                }
            default:
                break
            }
            if !self.isFinished { self.receiveNext() }
        }
    }

    func send(_ message: LiveWSMessage) async throws {
        let payload: Data
        let opcode: NWProtocolWebSocket.Opcode
        switch message {
        case .data(let d):
            payload = d
            opcode = .binary
        case .string(let s):
            payload = Data(s.utf8)
            opcode = .text
        }
        let meta = NWProtocolWebSocket.Metadata(opcode: opcode)
        let context = NWConnection.ContentContext(identifier: "lgerkino.livedanmu.send", metadata: [meta])
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.send(
                content: payload,
                contentContext: context,
                isComplete: true,
                completion: .contentProcessed { error in
                    if let error {
                        cont.resume(throwing: error)
                    } else {
                        cont.resume()
                    }
                }
            )
        }
    }

    func cancel() {
        onOpen = nil
        finish(LiveWSClosed(reason: "弹幕连接已取消"))
    }

    private var isFinished: Bool {
        lock.lock()
        defer { lock.unlock() }
        return finished
    }

    private func finish(_ error: Error) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        lock.unlock()
        continuation.finish(throwing: error)
        connection.cancel()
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
    private var wsTask: LiveWebSocketTransport?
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
            task.cancel()
        }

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

            var wsHeaders: [String: String] = [:]
            if let planHeaders = plan["headers"] as? [String: Any] {
                for (k, v) in planHeaders {
                    let s = "\(v)"
                    if !s.isEmpty {
                        wsHeaders[k] = s
                    }
                }
            }

            let task = LiveWebSocketTransport(url: wsURL, headers: wsHeaders)
            self.wsTask = task

            if let timerSpec = createRes["timer"] as? [String: Any] {
                applyTimer(timerSpec, pluginKey: target.pluginKey, connId: connId, mySeq: mySeq)
            }

            task.onOpen = { [weak self, weak task] in
                guard let task else { return }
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

            task.start()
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
        task: LiveWebSocketTransport,
        target: AngelLiveDanmuTarget,
        connId: String,
        mySeq: Int
    ) {
        receiveTask?.cancel()
        receiveTask = Task { @MainActor [weak self] in
            do {
                for try await message in task.messages {
                    guard let self, !Task.isCancelled, mySeq == self.seq, self.wsTask === task else { return }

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
                    }

                    // Keep stream alive even if a single malformed frame fails to decode
                    if let frameRes = try? await self.angelLive.onDanmakuFrame(
                        pluginKey: target.pluginKey,
                        payload: payload
                    ) {
                        guard mySeq == self.seq && self.wsTask === task else { return }
                        await self.applyWrites(frameRes["writes"] as? [[String: Any]], on: task)
                        if let t = frameRes["timer"] as? [String: Any], self.heartbeatTask == nil {
                            self.applyTimer(t, pluginKey: target.pluginKey, connId: connId, mySeq: mySeq)
                        }
                        self.enqueueMessages(frameRes["messages"] as? [[String: Any]], mySeq: mySeq)
                    }
                }
                guard let self, !Task.isCancelled, mySeq == self.seq, self.wsTask === task else { return }
                self.handleConnectionDrop(target: target, mySeq: mySeq, reason: "弹幕连接已结束")
            } catch {
                guard let self, mySeq == self.seq, self.wsTask === task else { return }
                self.handleConnectionDrop(target: target, mySeq: mySeq, reason: Self.describe(error))
            }
        }
    }

    private func applyWrites(_ writes: [[String: Any]]?, on task: LiveWebSocketTransport) async {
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
        schedulePendingBatchFlush(mySeq: mySeq)
    }

    private func schedulePendingBatchFlush(mySeq: Int) {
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
            if !self.pendingBatch.isEmpty {
                self.schedulePendingBatchFlush(mySeq: mySeq)
            }
        }
    }

    private static func describe(_ error: Error) -> String {
        if let closed = error as? LiveWSClosed { return closed.reason }
        if let nw = error as? NWError { return nw.debugDescription }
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

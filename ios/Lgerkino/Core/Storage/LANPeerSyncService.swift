import Foundation
#if canImport(Network)
import Network
#endif
#if canImport(UIKit)
import UIKit
#endif

// MARK: - LAN Peer Sync Models & Protocol

public struct LANPeerDevice: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let deviceCategory: String
    public let baseURL: String

    public init(name: String, deviceCategory: String, baseURL: String) {
        self.id = baseURL
        self.name = name
        self.deviceCategory = deviceCategory
        self.baseURL = baseURL
    }
}

public struct LANPeerSyncReport: Equatable, Sendable {
    public let peerName: String
    public let mode: SyncDirectionMode
    public let subscriptionsCount: Int
    public let historyCount: Int
    public let favoritesCount: Int
    public let syncedAt: Date

    public var summaryText: String {
        "\(mode.displayTitle)完成（\(peerName)）· \(subscriptionsCount) 订阅 · \(historyCount) 历史 · \(favoritesCount) 收藏"
    }
}

public enum LANPeerSyncError: Error, LocalizedError, Equatable {
    case wifiUnavailable
    case listenerFailed(String)
    case invalidAddress
    case invalidPin
    case peerRejected(String)
    case networkError(String)

    public var errorDescription: String? {
        switch self {
        case .wifiUnavailable:
            return "未检测到 Wi-Fi 局域网 IP，请确认手机和平板连接在同一 Wi-Fi 下"
        case .listenerFailed(let detail):
            return "启动局域网同步服务失败：\(detail)"
        case .invalidAddress:
            return "设备地址格式无效，请检查 IP 与端口或重新扫描配对码"
        case .invalidPin:
            return "配对码校验失败（401），请核对另一台设备屏幕上的 6 位数字配对码"
        case .peerRejected(let detail):
            return "对方设备返回错误：\(detail)"
        case .networkError(let detail):
            return "局域网连接失败：\(detail)"
        }
    }
}

public struct LANPeerQRPayload: Equatable, Sendable {
    public let baseURL: String
    public let pin: String

    public init(baseURL: String, pin: String) {
        self.baseURL = baseURL
        self.pin = pin
    }

    public var encodedString: String {
        let hostPart = baseURL
            .replacingOccurrences(of: "http://", with: "")
            .replacingOccurrences(of: "https://", with: "")
        return "lgerkino-sync://\(hostPart)?pin=\(pin)"
    }

    public static func parse(_ raw: String) -> LANPeerQRPayload? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.lowercased().hasPrefix("lgerkino-sync://"),
           let comps = URLComponents(string: trimmed),
           let host = comps.host, !host.isEmpty {
            let port = comps.port ?? 19898
            let pin = comps.queryItems?.first(where: { $0.name == "pin" })?.value ?? ""
            guard !pin.isEmpty else { return nil }
            return LANPeerQRPayload(baseURL: "http://\(host):\(port)", pin: pin)
        }
        return nil
    }
}

private struct LANPeerSyncEnvelope: Codable {
    let mode: String
    let deviceName: String
    let document: CinemaStoreDocument
}

// MARK: - LAN Peer Sync Host (Serves Local Store on Same Wi-Fi for iPhone <-> iPad Sync)

/// Lightweight zero-entitlement HTTP + Bonjour (`_lgerkino-sync._tcp`) host so an iPhone or iPad
/// can directly sync subscriptions, history, favorites, and live sources over home Wi-Fi with zero accounts and zero PC.
@MainActor
public final class LANPeerSyncHost: ObservableObject {
    public static let bonjourType = "_lgerkino-sync._tcp"
    public static let pinHeaderName = "x-lgerkino-pin"

    @Published public private(set) var isHosting: Bool = false
    @Published public private(set) var hostURL: String?
    @Published public private(set) var pin: String = ""
    @Published public private(set) var lastActivityMessage: String?

    private let serverQueue = DispatchQueue(label: "com.lgerkino.lan.peer.sync.host")
    private weak var boundStore: LocalStore?

    #if canImport(Network)
    private var listener: NWListener?
    #endif

    public init() {}

    public var qrPayload: LANPeerQRPayload? {
        guard isHosting, let hostURL, !pin.isEmpty else { return nil }
        return LANPeerQRPayload(baseURL: hostURL, pin: pin)
    }

    public static func generatePin() -> String {
        String(format: "%06d", Int.random(in: 0...999_999))
    }

    public static func currentDeviceName() -> String {
        #if canImport(UIKit)
        return UIDevice.current.name
        #else
        return "Lgerkino Device"
        #endif
    }

    public static func currentDeviceCategory() -> String {
        #if canImport(UIKit)
        return UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #else
        return "iOS"
        #endif
    }

    public func start(store: LocalStore) throws {
        stop()

        guard let localIP = CatVodLANScanner.localWiFiIPv4(), !localIP.isEmpty else {
            throw LANPeerSyncError.wifiUnavailable
        }

        let newPin = Self.generatePin()
        self.boundStore = store
        self.pin = newPin

        #if canImport(Network)
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let nwListener: NWListener
        do {
            nwListener = try NWListener(using: params, on: .any)
        } catch {
            throw LANPeerSyncError.listenerFailed(error.localizedDescription)
        }

        let deviceName = Self.currentDeviceName()
        let deviceCat = Self.currentDeviceCategory()

        nwListener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch state {
                case .ready:
                    if let assignedPort = nwListener.port?.rawValue {
                        let base = "http://\(localIP):\(assignedPort)"
                        self.hostURL = base
                        self.isHosting = true
                        self.lastActivityMessage = "已就绪，等待另一台设备连接..."

                        var txt = NWTXTRecord()
                        txt["host"] = localIP
                        txt["port"] = "\(assignedPort)"
                        txt["cat"] = deviceCat
                        txt["name"] = deviceName
                        nwListener.service = NWListener.Service(
                            name: "\(deviceName) (\(deviceCat))",
                            type: Self.bonjourType,
                            txtRecord: txt
                        )
                    }
                case .failed(let err):
                    self.isHosting = false
                    self.lastActivityMessage = "共享已停止：\(err.localizedDescription)"
                case .cancelled:
                    self.isHosting = false
                default:
                    break
                }
            }
        }

        nwListener.newConnectionHandler = { [weak self] connection in
            self?.acceptConnection(connection, expectedPin: newPin, deviceName: deviceName, deviceCategory: deviceCat)
        }

        self.listener = nwListener
        nwListener.start(queue: serverQueue)
        #else
        throw LANPeerSyncError.listenerFailed("当前环境不支持 Network.framework")
        #endif
    }

    public func stop() {
        #if canImport(Network)
        listener?.cancel()
        listener = nil
        #endif
        isHosting = false
        hostURL = nil
        pin = ""
    }

    #if canImport(Network)
    nonisolated private func acceptConnection(
        _ connection: NWConnection,
        expectedPin: String,
        deviceName: String,
        deviceCategory: String
    ) {
        connection.start(queue: serverQueue)
        receiveRequest(
            on: connection,
            buffer: Data(),
            expectedPin: expectedPin,
            deviceName: deviceName,
            deviceCategory: deviceCategory
        )
    }

    nonisolated private func receiveRequest(
        on connection: NWConnection,
        buffer: Data,
        expectedPin: String,
        deviceName: String,
        deviceCategory: String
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

            let sep = Data("\r\n\r\n".utf8)
            if let headerRange = accumulated.range(of: sep) {
                let headerData = accumulated[..<headerRange.lowerBound]
                let bodySlice = accumulated[headerRange.upperBound...]
                guard let headerText = String(data: headerData, encoding: .utf8) else {
                    self.sendResponse(on: connection, status: "400 Bad Request", body: Data("Bad Request".utf8))
                    return
                }
                let contentLength = Self.parseContentLength(from: headerText)
                if bodySlice.count >= contentLength || isComplete {
                    let bodyData = contentLength > 0 ? Data(bodySlice.prefix(contentLength)) : Data(bodySlice)
                    self.handleHTTPRequest(
                        headerText: headerText,
                        bodyData: bodyData,
                        expectedPin: expectedPin,
                        deviceName: deviceName,
                        deviceCategory: deviceCategory,
                        on: connection
                    )
                    return
                }
            }

            if isComplete || accumulated.count > 16 * 1024 * 1024 {
                connection.cancel()
            } else {
                self.receiveRequest(
                    on: connection,
                    buffer: accumulated,
                    expectedPin: expectedPin,
                    deviceName: deviceName,
                    deviceCategory: deviceCategory
                )
            }
        }
    }

    nonisolated private static func parseContentLength(from headerText: String) -> Int {
        for line in headerText.components(separatedBy: "\r\n").dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
                if key == "content-length" {
                    let val = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                    return Int(val) ?? 0
                }
            }
        }
        return 0
    }

    nonisolated private func handleHTTPRequest(
        headerText: String,
        bodyData: Data,
        expectedPin: String,
        deviceName: String,
        deviceCategory: String,
        on connection: NWConnection
    ) {
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendResponse(on: connection, status: "400 Bad Request", body: Data("Bad Request".utf8))
            return
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            sendResponse(on: connection, status: "400 Bad Request", body: Data("Bad Request".utf8))
            return
        }
        let method = String(parts[0]).uppercased()
        let path = String(parts[1]).split(separator: "?").first.map(String.init) ?? String(parts[1])

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
                let val = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                headers[key] = val
            }
        }

        if method == "GET" && path == "/ping" {
            let info: [String: String] = [
                "app": "Lgerkino",
                "deviceName": deviceName,
                "deviceCategory": deviceCategory
            ]
            let payload = (try? JSONSerialization.data(withJSONObject: info)) ?? Data("{}".utf8)
            sendResponse(on: connection, status: "200 OK", body: payload)
            return
        }

        guard headers[Self.pinHeaderName] == expectedPin else {
            sendResponse(on: connection, status: "401 Unauthorized", body: Data("{\"error\":\"invalid pin\"}".utf8))
            return
        }

        if method == "GET" && path == "/sync/export" {
            Task { @MainActor [weak self] in
                guard let self, let store = self.boundStore else {
                    self?.sendResponse(on: connection, status: "503 Service Unavailable", body: Data())
                    return
                }
                do {
                    let encoded = try CinemaBackupCodec.encode(store.documentForExternalSync)
                    self.lastActivityMessage = "已向对方设备发送本机最新备份（\(store.subscriptions.count) 订阅）"
                    self.sendResponse(on: connection, status: "200 OK", body: encoded)
                } catch {
                    self.sendResponse(on: connection, status: "500 Internal Server Error", body: Data())
                }
            }
            return
        }

        if method == "POST" && path == "/sync/merge" {
            Task { @MainActor [weak self] in
                guard let self, let store = self.boundStore else {
                    self?.sendResponse(on: connection, status: "503 Service Unavailable", body: Data())
                    return
                }
                do {
                    let envelope = try JSONDecoder().decode(LANPeerSyncEnvelope.self, from: bodyData)
                    let resultDoc: CinemaStoreDocument
                    if envelope.mode == SyncDirectionMode.pushOverwriteRemote.rawValue {
                        resultDoc = envelope.document
                        self.lastActivityMessage = "已接收来自「\(envelope.deviceName)」的覆盖同步"
                    } else {
                        resultDoc = CinemaBackupCodec.merge(
                            local: store.document,
                            incoming: envelope.document,
                            preferIncomingScalarSettings: false
                        )
                        self.lastActivityMessage = "已与「\(envelope.deviceName)」完成双向合并同步"
                    }
                    store.replaceDocumentAfterSync(resultDoc)
                    let encoded = try CinemaBackupCodec.encode(store.documentForExternalSync)
                    self.sendResponse(on: connection, status: "200 OK", body: encoded)
                } catch {
                    self.sendResponse(on: connection, status: "400 Bad Request", body: Data("{\"error\":\"decode failed\"}".utf8))
                }
            }
            return
        }

        sendResponse(on: connection, status: "404 Not Found", body: Data("{\"error\":\"not found\"}".utf8))
    }

    nonisolated private func sendResponse(on connection: NWConnection, status: String, body: Data) {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var packet = Data(header.utf8)
        packet.append(body)
        connection.send(content: packet, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
    #endif
}

// MARK: - LAN Peer Sync Client (Discovers Nearby iPhone/iPad & Performs Sync)

@MainActor
public final class LANPeerSyncClient: ObservableObject {
    @Published public private(set) var discoveredPeers: [LANPeerDevice] = []
    @Published public private(set) var isBrowsing: Bool = false

    private let browserQueue = DispatchQueue(label: "com.lgerkino.lan.peer.sync.browser")
    private let session: URLSession

    #if canImport(Network)
    private var browser: NWBrowser?
    #endif

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func startBrowsing() {
        stopBrowsing()
        #if canImport(Network)
        let descriptor = NWBrowser.Descriptor.bonjourWithTXTRecord(type: LANPeerSyncHost.bonjourType, domain: nil)
        let params = NWParameters()
        params.includePeerToPeer = true
        let nwBrowser = NWBrowser(for: descriptor, using: params)
        let localIP = CatVodLANScanner.localWiFiIPv4()

        nwBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            var peers: [LANPeerDevice] = []
            for result in results {
                if case .bonjour(let txt) = result.metadata,
                   let host = txt["host"], !host.isEmpty,
                   let port = txt["port"], !port.isEmpty {
                    // Exclude self
                    if let localIP, host == localIP { continue }
                    let name = txt["name"] ?? "Lgerkino 设备"
                    let cat = txt["cat"] ?? "iOS"
                    peers.append(LANPeerDevice(name: name, deviceCategory: cat, baseURL: "http://\(host):\(port)"))
                }
            }
            Task { @MainActor [weak self] in
                self?.discoveredPeers = peers.sorted { $0.name < $1.name }
            }
        }
        nwBrowser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                switch state {
                case .ready:
                    self?.isBrowsing = true
                case .failed, .cancelled:
                    self?.isBrowsing = false
                default:
                    break
                }
            }
        }
        self.browser = nwBrowser
        nwBrowser.start(queue: browserQueue)
        #endif
    }

    public func stopBrowsing() {
        #if canImport(Network)
        browser?.cancel()
        browser = nil
        #endif
        isBrowsing = false
    }

    public static func normalizePeerURL(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "" }
        if !cleaned.lowercased().hasPrefix("http://") && !cleaned.lowercased().hasPrefix("https://") {
            cleaned = "http://\(cleaned)"
        }
        while cleaned.hasSuffix("/") { cleaned.removeLast() }
        return cleaned
    }

    public func syncWithPeer(
        rawAddress: String,
        pin: String,
        mode: SyncDirectionMode,
        store: LocalStore
    ) async throws -> LANPeerSyncReport {
        let cleanPin = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPin.isEmpty else { throw LANPeerSyncError.invalidPin }

        let base = Self.normalizePeerURL(rawAddress)
        guard !base.isEmpty, URL(string: base) != nil else {
            throw LANPeerSyncError.invalidAddress
        }

        // Probe peer name (best-effort)
        var peerName = URL(string: base)?.host ?? "局域网设备"
        if let pingURL = URL(string: "\(base)/ping") {
            var pingReq = URLRequest(url: pingURL, timeoutInterval: 4)
            pingReq.cachePolicy = .reloadIgnoringLocalCacheData
            if let (pData, pResp) = try? await session.data(for: pingReq),
               let pHTTP = pResp as? HTTPURLResponse, (200..<300).contains(pHTTP.statusCode),
               let obj = try? JSONSerialization.jsonObject(with: pData) as? [String: Any],
               let name = obj["deviceName"] as? String, !name.isEmpty {
                peerName = name
            }
        }

        let finalDoc: CinemaStoreDocument
        switch mode {
        case .pullOverwriteLocal:
            guard let url = URL(string: "\(base)/sync/export") else { throw LANPeerSyncError.invalidAddress }
            var req = URLRequest(url: url, timeoutInterval: 15)
            req.httpMethod = "GET"
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.setValue(cleanPin, forHTTPHeaderField: LANPeerSyncHost.pinHeaderName)
            let (data, http) = try await perform(req)
            if http.statusCode == 401 { throw LANPeerSyncError.invalidPin }
            guard (200..<300).contains(http.statusCode) else {
                throw LANPeerSyncError.peerRejected("HTTP \(http.statusCode)")
            }
            finalDoc = try CinemaBackupCodec.decode(data: data)
            store.replaceDocumentAfterSync(finalDoc)

        case .bidirectionalMerge, .pushOverwriteRemote:
            guard let url = URL(string: "\(base)/sync/merge") else { throw LANPeerSyncError.invalidAddress }
            let envelope = LANPeerSyncEnvelope(
                mode: mode.rawValue,
                deviceName: LANPeerSyncHost.currentDeviceName(),
                document: store.documentForExternalSync
            )
            let payload = try JSONEncoder().encode(envelope)
            var req = URLRequest(url: url, timeoutInterval: 20)
            req.httpMethod = "POST"
            req.httpBody = payload
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.setValue(cleanPin, forHTTPHeaderField: LANPeerSyncHost.pinHeaderName)
            let (data, http) = try await perform(req)
            if http.statusCode == 401 { throw LANPeerSyncError.invalidPin }
            guard (200..<300).contains(http.statusCode) else {
                throw LANPeerSyncError.peerRejected("HTTP \(http.statusCode)")
            }
            finalDoc = try CinemaBackupCodec.decode(data: data)
            store.replaceDocumentAfterSync(finalDoc)
        }

        return LANPeerSyncReport(
            peerName: peerName,
            mode: mode,
            subscriptionsCount: finalDoc.subscriptions.count,
            historyCount: finalDoc.history.count,
            favoritesCount: finalDoc.favorites.count,
            syncedAt: Date()
        )
    }

    private func perform(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                throw LANPeerSyncError.networkError("无效响应")
            }
            return (data, http)
        } catch let err as LANPeerSyncError {
            throw err
        } catch {
            throw LANPeerSyncError.networkError(error.localizedDescription)
        }
    }
}

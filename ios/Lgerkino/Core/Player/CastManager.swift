import AVKit
import Darwin
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - DLNA Renderer Device Model

public struct DLNADevice: Identifiable, Hashable, Sendable {
    public let id: String
    public let friendlyName: String
    public let manufacturer: String
    public let locationURL: URL
    public let avTransportControlURL: URL
    public let renderingControlURL: URL?

    public init(
        id: String,
        friendlyName: String,
        manufacturer: String,
        locationURL: URL,
        avTransportControlURL: URL,
        renderingControlURL: URL? = nil
    ) {
        self.id = id
        self.friendlyName = friendlyName
        self.manufacturer = manufacturer
        self.locationURL = locationURL
        self.avTransportControlURL = avTransportControlURL
        self.renderingControlURL = renderingControlURL
    }
}

// MARK: - SSDP Response & UPnP XML Parsers (Pure & Unit-Testable)

public enum DLNAProtocolHelper {
    /// Extracts the `LOCATION` URL from a raw SSDP HTTP-like UDP datagram.
    public static func parseSSDPLocation(from packet: String) -> URL? {
        for rawLine in packet.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.lowercased().hasPrefix("location:") {
                let value = line.dropFirst("location:".count).trimmingCharacters(in: .whitespacesAndNewlines)
                return URL(string: value)
            }
        }
        return nil
    }

    /// Parses a UPnP device XML descriptor to extract `friendlyName`, `AVTransport` and `RenderingControl` URLs.
    public static func parseDeviceDescription(xmlData: Data, locationURL: URL) -> DLNADevice? {
        let delegate = UPnPXMLDelegate()
        let parser = XMLParser(data: xmlData)
        parser.delegate = delegate
        guard parser.parse() else { return nil }

        guard let avPath = delegate.avTransportControlURL,
              let avURL = URL(string: avPath, relativeTo: locationURL)?.absoluteURL else {
            return nil
        }

        let rcURL = delegate.renderingControlURL.flatMap { URL(string: $0, relativeTo: locationURL)?.absoluteURL }
        let name = delegate.friendlyName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let vendor = delegate.manufacturer?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "DLNA Renderer"

        return DLNADevice(
            id: delegate.udn ?? locationURL.absoluteString,
            friendlyName: (name?.isEmpty == false) ? name! : (locationURL.host ?? "未知投屏设备"),
            manufacturer: vendor,
            locationURL: locationURL,
            avTransportControlURL: avURL,
            renderingControlURL: rcURL
        )
    }

    /// Formats seconds as UPnP `REL_TIME` (`HH:MM:SS`).
    public static func formatUPnPTime(_ seconds: TimeInterval) -> String {
        let clamped = max(0, Int(seconds.rounded(.down)))
        let h = clamped / 3600
        let m = (clamped % 3600) / 60
        let s = clamped % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }

    public static func xmlEscape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    public static func buildSetAVTransportURIBody(streamURL: URL, title: String) -> String {
        let escapedURL = xmlEscape(streamURL.absoluteString)
        let escapedTitle = xmlEscape(title)
        let didl = """
        <DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/"><item id="0" parentID="-1" restricted="1"><dc:title>\(escapedTitle)</dc:title><upnp:class>object.item.videoItem</upnp:class><res protocolInfo="http-get:*:video/*:*">\(escapedURL)</res></item></DIDL-Lite>
        """
        let escapedDIDL = xmlEscape(didl)
        return """
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
          <s:Body>
            <u:SetAVTransportURI xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">
              <InstanceID>0</InstanceID>
              <CurrentURI>\(escapedURL)</CurrentURI>
              <CurrentURIMetaData>\(escapedDIDL)</CurrentURIMetaData>
            </u:SetAVTransportURI>
          </s:Body>
        </s:Envelope>
        """
    }

    public static func buildSimpleAVTransportBody(action: String, extraXML: String = "") -> String {
        """
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
          <s:Body>
            <u:\(action) xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">
              <InstanceID>0</InstanceID>
              \(extraXML)
            </u:\(action)>
          </s:Body>
        </s:Envelope>
        """
    }

    public static func buildSetVolumeBody(volume0To100: Int) -> String {
        let v = min(max(volume0To100, 0), 100)
        return """
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
          <s:Body>
            <u:SetVolume xmlns:u="urn:schemas-upnp-org:service:RenderingControl:1">
              <InstanceID>0</InstanceID>
              <Channel>Master</Channel>
              <DesiredVolume>\(v)</DesiredVolume>
            </u:SetVolume>
          </s:Body>
        </s:Envelope>
        """
    }
}

private final class UPnPXMLDelegate: NSObject, XMLParserDelegate {
    var friendlyName: String?
    var manufacturer: String?
    var udn: String?
    var avTransportControlURL: String?
    var renderingControlURL: String?

    private var currentElement = ""
    private var buffer = ""
    private var inService = false
    private var currentServiceType = ""
    private var currentControlURL = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let name = elementName.components(separatedBy: ":").last ?? elementName
        currentElement = name
        buffer = ""
        if name == "service" {
            inService = true
            currentServiceType = ""
            currentControlURL = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        buffer += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = elementName.components(separatedBy: ":").last ?? elementName
        let value = buffer.trimmingCharacters(in: .whitespacesAndNewlines)

        if inService {
            if name == "serviceType" {
                currentServiceType = value
            } else if name == "controlURL" {
                currentControlURL = value
            } else if name == "service" {
                if currentServiceType.contains("AVTransport") && !currentControlURL.isEmpty {
                    avTransportControlURL = currentControlURL
                } else if currentServiceType.contains("RenderingControl") && !currentControlURL.isEmpty {
                    renderingControlURL = currentControlURL
                }
                inService = false
            }
        } else {
            if name == "friendlyName" && friendlyName == nil {
                friendlyName = value
            } else if name == "manufacturer" && manufacturer == nil {
                manufacturer = value
            } else if name == "UDN" && udn == nil {
                udn = value
            }
        }
        buffer = ""
    }
}

// MARK: - Cast Manager (AirPlay + LAN DLNA Discovery & Control)

@MainActor
public final class CastManager: ObservableObject {
    @Published public private(set) var discoveredDevices: [DLNADevice] = []
    @Published public private(set) var isScanning: Bool = false
    @Published public private(set) var activeDevice: DLNADevice?
    @Published public private(set) var statusMessage: String?

    private var scanTask: Task<Void, Never>?
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    /// Runs a zero-entitlement SSDP UDP M-SEARCH scan across the local Wi-Fi network.
    public func startDiscovery(timeoutSeconds: Double = 3.2) {
        scanTask?.cancel()
        isScanning = true
        statusMessage = "正在扫描局域网 DLNA 设备..."

        scanTask = Task { [weak self] in
            guard let self else { return }
            let locations = await Self.sendSSDPDiscovery(timeoutSeconds: timeoutSeconds)
            var found: [DLNADevice] = []
            var seen = Set<String>()

            for loc in locations {
                guard !Task.isCancelled else { break }
                if let device = await self.fetchDeviceDescriptor(at: loc), !seen.contains(device.id) {
                    seen.insert(device.id)
                    found.append(device)
                }
            }

            guard !Task.isCancelled else { return }
            self.discoveredDevices = found.sorted { $0.friendlyName < $1.friendlyName }
            self.isScanning = false
            self.statusMessage = found.isEmpty ? "未发现 DLNA 电视或投影仪（请确认处于同一 Wi-Fi）" : "已发现 \(found.count) 台局域网投屏设备"
        }
    }

    public func stopDiscovery() {
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
    }

    public func cast(url: URL, title: String, to device: DLNADevice) async {
        statusMessage = "正在投送至 \(device.friendlyName)..."
        do {
            let setBody = DLNAProtocolHelper.buildSetAVTransportURIBody(streamURL: url, title: title)
            try await sendSOAP(
                to: device.avTransportControlURL,
                service: "urn:schemas-upnp-org:service:AVTransport:1",
                action: "SetAVTransportURI",
                body: setBody
            )
            let playBody = DLNAProtocolHelper.buildSimpleAVTransportBody(action: "Play", extraXML: "<Speed>1</Speed>")
            try await sendSOAP(
                to: device.avTransportControlURL,
                service: "urn:schemas-upnp-org:service:AVTransport:1",
                action: "Play",
                body: playBody
            )
            activeDevice = device
            statusMessage = "已投屏至 \(device.friendlyName)"
            KinoHaptics.shared.success()
        } catch {
            statusMessage = "投屏失败：\(error.localizedDescription)"
            KinoHaptics.shared.error()
        }
    }

    public func pauseRemote() async {
        guard let device = activeDevice else { return }
        let body = DLNAProtocolHelper.buildSimpleAVTransportBody(action: "Pause")
        try? await sendSOAP(to: device.avTransportControlURL, service: "urn:schemas-upnp-org:service:AVTransport:1", action: "Pause", body: body)
    }

    public func resumeRemote() async {
        guard let device = activeDevice else { return }
        let body = DLNAProtocolHelper.buildSimpleAVTransportBody(action: "Play", extraXML: "<Speed>1</Speed>")
        try? await sendSOAP(to: device.avTransportControlURL, service: "urn:schemas-upnp-org:service:AVTransport:1", action: "Play", body: body)
    }

    public func stopRemote() async {
        guard let device = activeDevice else { return }
        let body = DLNAProtocolHelper.buildSimpleAVTransportBody(action: "Stop")
        try? await sendSOAP(to: device.avTransportControlURL, service: "urn:schemas-upnp-org:service:AVTransport:1", action: "Stop", body: body)
        activeDevice = nil
        statusMessage = "已断开 DLNA 投屏"
    }

    public func seekRemote(to seconds: TimeInterval) async {
        guard let device = activeDevice else { return }
        let target = DLNAProtocolHelper.formatUPnPTime(seconds)
        let body = DLNAProtocolHelper.buildSimpleAVTransportBody(
            action: "Seek",
            extraXML: "<Unit>REL_TIME</Unit><Target>\(target)</Target>"
        )
        try? await sendSOAP(to: device.avTransportControlURL, service: "urn:schemas-upnp-org:service:AVTransport:1", action: "Seek", body: body)
    }

    public func setRemoteVolume(_ volume0To100: Int) async {
        guard let device = activeDevice, let rcURL = device.renderingControlURL else { return }
        let body = DLNAProtocolHelper.buildSetVolumeBody(volume0To100: volume0To100)
        try? await sendSOAP(to: rcURL, service: "urn:schemas-upnp-org:service:RenderingControl:1", action: "SetVolume", body: body)
    }

    // MARK: - Private Networking

    private func fetchDeviceDescriptor(at url: URL) async -> DLNADevice? {
        do {
            let (data, resp) = try await session.data(for: URLRequest(url: url, timeoutInterval: 3.0))
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            return DLNAProtocolHelper.parseDeviceDescription(xmlData: data, locationURL: url)
        } catch {
            return nil
        }
    }

    private func sendSOAP(to url: URL, service: String, action: String, body: String) async throws {
        var req = URLRequest(url: url, timeoutInterval: 6)
        req.httpMethod = "POST"
        req.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        req.setValue("\"\(service)#\(action)\"", forHTTPHeaderField: "SOAPACTION")
        req.httpBody = body.data(using: .utf8)
        let (_, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
    }

    private static func sendSSDPDiscovery(timeoutSeconds: Double) async -> [URL] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
                guard fd >= 0 else {
                    continuation.resume(returning: [])
                    return
                }
                defer { close(fd) }

                var reuse: Int32 = 1
                setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

                var tv = timeval(tv_sec: 0, tv_usec: 350_000)
                setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

                var dest = sockaddr_in()
                dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                dest.sin_family = sa_family_t(AF_INET)
                dest.sin_port = in_port_t(1900).bigEndian
                inet_pton(AF_INET, "239.255.255.250", &dest.sin_addr)

                let targets = [
                    "urn:schemas-upnp-org:service:AVTransport:1",
                    "urn:schemas-upnp-org:device:MediaRenderer:1"
                ]

                for st in targets {
                    let payload = "M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 2\r\nST: \(st)\r\n\r\n"
                    if let bytes = payload.data(using: .utf8) {
                        bytes.withUnsafeBytes { rawBuf in
                            withUnsafePointer(to: &dest) { addrPtr in
                                addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                                    _ = sendto(fd, rawBuf.baseAddress, rawBuf.count, 0, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                                }
                            }
                        }
                    }
                }

                var discovered = Set<URL>()
                var buffer = [UInt8](repeating: 0, count: 4096)
                let deadline = Date().addingTimeInterval(timeoutSeconds)

                while Date() < deadline {
                    let count = recv(fd, &buffer, buffer.count, 0)
                    if count > 0,
                       let packet = String(bytes: buffer[0..<count], encoding: .utf8),
                       let url = DLNAProtocolHelper.parseSSDPLocation(from: packet) {
                        discovered.insert(url)
                    }
                }

                continuation.resume(returning: Array(discovered))
            }
        }
    }
}

// MARK: - Native AirPlay Route Picker Button

#if canImport(UIKit)
public struct AirPlayRoutePickerButton: UIViewRepresentable {
    public init() {}

    public func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = UIColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1.0)
        picker.activeTintColor = UIColor(red: 0.898, green: 0.663, blue: 0.361, alpha: 1.0) // Warm Amber #E5A95C
        picker.prioritizesVideoDevices = true
        return picker
    }

    public func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
#endif

import Foundation

/// Zero-dependency binary Protobuf reader for Bilibili `x/v2/dm/web/seg.so` (`DmSegMobileReply`).
/// Decodes `DanmakuElem` directly into Lgerkino's unified `DanmuItem` model with resilient unknown-field skipping.
public enum BiliProtobufParser {
    public enum ParseError: Error, LocalizedError, Equatable {
        case truncatedVarint
        case truncatedLengthDelimited
        case truncatedFixedWidth
        case unsupportedWireType(UInt8)

        public var errorDescription: String? {
            switch self {
            case .truncatedVarint:
                return "Protobuf varint unexpectedly reached end of buffer."
            case .truncatedLengthDelimited:
                return "Protobuf length-delimited field exceeded buffer bounds."
            case .truncatedFixedWidth:
                return "Protobuf fixed-width field exceeded buffer bounds."
            case .unsupportedWireType(let wire):
                return "Unsupported Protobuf wire type: \(wire)."
            }
        }
    }

    public struct RawDanmakuElem: Equatable, Sendable {
        public var id: Int64 = 0
        public var progressMs: Int32 = 0
        public var mode: Int32 = 1
        public var fontSize: Int32 = 25
        public var color: UInt32 = 0xFFFFFF
        public var midHash: String = ""
        public var content: String = ""
        public var ctime: Int64 = 0
        public var weight: Int32 = 1
        public var idStr: String = ""
    }

    /// Parses a binary `DmSegMobileReply` payload from Bilibili `seg.so` into sorted `DanmuItem` bullets.
    /// - Parameters:
    ///   - data: Raw response body from `/x/v2/dm/web/seg.so`
    ///   - minWeight: Optional quality weight filter (`1...10`, default `1` keeps all standard bullets)
    public static func parseSegment(data: Data, minWeight: Int32 = 1) throws -> [DanmuItem] {
        let elements = try decodeRawElements(data: data)
        var items: [DanmuItem] = []
        items.reserveCapacity(elements.count)

        for (idx, elem) in elements.enumerated() {
            let trimmed = elem.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            guard elem.weight >= minWeight else { continue }

            let danmuType: DanmuType
            switch elem.mode {
            case 4:
                danmuType = .bottom
            case 5:
                danmuType = .top
            case 7, 8, 9:
                // Skip scripted/BAS/JSON advanced danmu payloads that aren't plain text
                continue
            default:
                danmuType = .scroll
            }

            let rgb = elem.color & 0xFFFFFF
            let hexColor: String
            if rgb == 0xFFFFFF || rgb == 0 {
                hexColor = "#F5F6F8"
            } else {
                hexColor = String(format: "#%06X", rgb)
            }

            let stableId = !elem.idStr.isEmpty ? "bili-\(elem.idStr)" : "bili-\(elem.id)-\(idx)"
            let timeSec = max(0, TimeInterval(elem.progressMs) / 1000.0)

            items.append(
                DanmuItem(
                    id: stableId,
                    time: timeSec,
                    type: danmuType,
                    color: hexColor,
                    text: trimmed,
                    fontSize: elem.fontSize > 0 ? Double(elem.fontSize) : nil,
                    nickname: elem.midHash.isEmpty ? nil : elem.midHash
                )
            )
        }

        items.sort { $0.time < $1.time }
        return items
    }

    /// Decodes the repeated field #1 (`elems`) of `DmSegMobileReply`.
    public static func decodeRawElements(data: Data) throws -> [RawDanmakuElem] {
        var reader = ProtoReader(bytes: [UInt8](data))
        var results: [RawDanmakuElem] = []

        while !reader.isAtEnd {
            let tag = try reader.readVarint()
            let fieldNumber = tag >> 3
            let wireType = UInt8(tag & 0x07)

            if fieldNumber == 1 && wireType == 2 {
                let slice = try reader.readLengthDelimited()
                if let elem = try? decodeDanmakuElem(bytes: slice) {
                    results.append(elem)
                }
            } else {
                try reader.skipField(wireType: wireType)
            }
        }
        return results
    }

    private static func decodeDanmakuElem(bytes: ArraySlice<UInt8>) throws -> RawDanmakuElem {
        var reader = ProtoReader(bytes: Array(bytes))
        var elem = RawDanmakuElem()

        while !reader.isAtEnd {
            let tag = try reader.readVarint()
            let fieldNumber = tag >> 3
            let wireType = UInt8(tag & 0x07)

            switch (fieldNumber, wireType) {
            case (1, 0):
                elem.id = Int64(bitPattern: try reader.readVarint())
            case (2, 0):
                elem.progressMs = Int32(truncatingIfNeeded: try reader.readVarint())
            case (3, 0):
                elem.mode = Int32(truncatingIfNeeded: try reader.readVarint())
            case (4, 0):
                elem.fontSize = Int32(truncatingIfNeeded: try reader.readVarint())
            case (5, 0):
                elem.color = UInt32(truncatingIfNeeded: try reader.readVarint())
            case (6, 2):
                let raw = try reader.readLengthDelimited()
                elem.midHash = String(decoding: raw, as: UTF8.self)
            case (7, 2):
                let raw = try reader.readLengthDelimited()
                elem.content = String(decoding: raw, as: UTF8.self)
            case (8, 0):
                elem.ctime = Int64(bitPattern: try reader.readVarint())
            case (9, 0):
                elem.weight = Int32(truncatingIfNeeded: try reader.readVarint())
            case (12, 2):
                let raw = try reader.readLengthDelimited()
                elem.idStr = String(decoding: raw, as: UTF8.self)
            default:
                try reader.skipField(wireType: wireType)
            }
        }
        return elem
    }

    // MARK: - Minimal Wire-Format Reader

    private struct ProtoReader {
        let bytes: [UInt8]
        var offset: Int = 0

        var isAtEnd: Bool { offset >= bytes.count }

        mutating func readVarint() throws -> UInt64 {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while true {
                guard offset < bytes.count else { throw ParseError.truncatedVarint }
                let byte = bytes[offset]
                offset += 1
                result |= UInt64(byte & 0x7F) << shift
                if (byte & 0x80) == 0 {
                    return result
                }
                shift += 7
                if shift >= 64 {
                    throw ParseError.truncatedVarint
                }
            }
        }

        mutating func readLengthDelimited() throws -> ArraySlice<UInt8> {
            let length = Int(try readVarint())
            guard length >= 0, offset + length <= bytes.count else {
                throw ParseError.truncatedLengthDelimited
            }
            let slice = bytes[offset..<(offset + length)]
            offset += length
            return slice
        }

        mutating func skipField(wireType: UInt8) throws {
            switch wireType {
            case 0:
                _ = try readVarint()
            case 1:
                guard offset + 8 <= bytes.count else { throw ParseError.truncatedFixedWidth }
                offset += 8
            case 2:
                _ = try readLengthDelimited()
            case 5:
                guard offset + 4 <= bytes.count else { throw ParseError.truncatedFixedWidth }
                offset += 4
            default:
                throw ParseError.unsupportedWireType(wireType)
            }
        }
    }
}

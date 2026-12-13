import CoreFoundation
import Foundation

public enum SerialCodec: String, CaseIterable, Sendable {
    case automatic = "自动"
    case utf8 = "UTF-8"
    case gbk = "GBK"

    // macOS's GB18030 converter includes the GBK two-byte repertoire.
    private static let chinese = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
        CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))

    public func encode(_ text: String) throws -> Data {
        guard self == .gbk else { return Data(text.utf8) }
        guard let bytes = text.data(using: Self.chinese, allowLossyConversion: false),
              String(data: bytes, encoding: Self.chinese) == text else {
            throw LabFailure("文本无法编码为 GBK，请改用 UTF-8。")
        }
        var i = 0
        while i < bytes.count {
            if bytes[i] < 128 { i += 1; continue }
            guard (0x81...0xfe).contains(bytes[i]), i+1 < bytes.count,
                  (0x40...0xfe).contains(bytes[i+1]), bytes[i+1] != 0x7f else {
                throw LabFailure("文本含 GBK 无法表示的字符，请改用 UTF-8。")
            }
            i += 2
        }
        return bytes
    }

    public func decode(_ bytes: Data) -> String {
        switch self {
        case .automatic: return decodeSerialText(bytes)
        case .utf8: return String(decoding: bytes, as: UTF8.self)
        case .gbk: return String(data: bytes, encoding: Self.chinese) ?? String(decoding: bytes, as: UTF8.self)
        }
    }

    // Keep each host timestamp. A character spanning two reads belongs to the
    // batch that supplies its last byte. TX bytes never enter the RX decoder.
    public func decodeParts(_ chunks: [Data]) -> [String] {
        guard chunks.count > 1 else { return chunks.map { decode($0) } }
        let utf = self == .utf8 || (self == .automatic &&
            String(data: chunks.reduce(into: Data()) { $0.append($1) }, encoding: .utf8) != nil)
        var carry = Data()
        return chunks.enumerated().map { index, bytes in
            var data = carry
            data.append(bytes)
            var i = 0
            if index == chunks.count - 1 { i = data.count }
            while i < data.count {
                let lead = data[i]
                var width = 1
                if utf {
                    if (0xc2...0xdf).contains(lead) { width = 2 }
                    if (0xe0...0xef).contains(lead) { width = 3 }
                    if (0xf0...0xf4).contains(lead) { width = 4 }
                } else if (0x81...0xfe).contains(lead) {
                    width = i+1 < data.count && (0x30...0x39).contains(data[i+1]) ? 4 : 2
                }
                if i + width > data.count { break }
                i += width
            }
            carry = Data(data.dropFirst(i))
            return (utf ? SerialCodec.utf8 : .gbk).decode(Data(data.prefix(i)))
        }
    }
}

public enum SerialBytes {
    public static let capacity = 131072
    private static let table: [UInt32] = (0..<256).map { n in
        var crc = UInt32(n)
        for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 0 ? 0 : 0xedb88320) }
        return crc
    }
    public static func crc32(_ data: Data) -> UInt32 {
        var crc = UInt32.max
        for byte in data { crc = table[Int((crc ^ UInt32(byte)) & 255)] ^ (crc >> 8) }
        return ~crc
    }

    public static func hex(_ bytes: Data) -> String {
        let digits = Array("0123456789ABCDEF".utf8)
        var result = [UInt8]()
        result.reserveCapacity(bytes.count*3)
        for byte in bytes {
            if !result.isEmpty { result.append(32) }
            result.append(digits[Int(byte >> 4)])
            result.append(digits[Int(byte & 15)])
        }
        return String(decoding: result, as: UTF8.self)
    }

    public static func payload(_ data: Data, received: Int, offset: Int, count: Int) throws -> Data {
        let start = received - data.count
        guard start >= 0, offset >= start, offset <= received, count > 0, count <= received-offset else {
            throw LabFailure("RX 数据不足或已被覆盖，请检查接收偏移和长度。")
        }
        let lower = data.startIndex + (offset - start)
        return data.subdata(in: lower..<(lower+count))
    }
}

public struct SerialFileCheck {
    public let mismatches: Int
    public let first: Int?
    public let missing: Int
    public let extra: Int
    public let expectedCRC: UInt32

    public init(received: Data, file: Data) {
        missing = max(0,file.count-received.count)
        extra = max(0,received.count-file.count)
        var total = 0, start: Int?
        for (offset, pair) in zip(received,file).enumerated() where pair.0 != pair.1 {
            total += 1
            if start == nil { start = offset }
        }
        mismatches = total
        first = start ?? (file.count == received.count ? nil : min(received.count,file.count))
        expectedCRC = SerialBytes.crc32(file)
    }
}

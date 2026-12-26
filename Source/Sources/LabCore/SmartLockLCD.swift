import Foundation
#if canImport(ImageIO)
import CoreGraphics
import ImageIO
#endif

/// Logical 240x240 viewport. PB1 backlight polarity and physical glass offsets are unknown.
public struct SmartLockLCD: Sendable {
    public static let side = 240
    public private(set) var rgb = Data(count: side * side * 3)
    public private(set) var writes = 0
    public private(set) var ignored = 0
    public private(set) var awake = false
    public private(set) var enabled = false
    public private(set) var commands = 0
    private var cols = 0...239, rows = 0...239
    private var x = 0, y = 0
    private var op: UInt8 = 0, mode: UInt8 = 0
    private var args: [UInt8] = []
    private var high: UInt8?
    private var rgb565 = false

    public init() {}

    public var summary: String {
        "SPI2 · LCD 指令 \(commands) · 写入 \(writes) 像素 · \(awake && enabled ? "显示开启" : "休眠或关闭") · 未处理 \(ignored) · 待补字节 \(high == nil ? 0 : 1)"
    }

    public mutating func consume(_ wire: Data) throws {
        guard wire.count % 2 == 0, wire.count <= 4*1024*1024 else { throw LabFailure("LCD 记录长度异常。") }
        var it = wire.makeIterator()
        while let kind = it.next(), let value = it.next() {
            switch kind {
            case 0: command(value)
            case 1: parameter(value)
            case 2: self = Self()
            default: throw LabFailure("LCD 记录类型异常。")
            }
        }
    }

    private mutating func command(_ value: UInt8) {
        if high != nil || !args.isEmpty { ignored += 1 }
        high = nil
        args.removeAll(keepingCapacity: true)
        commands += 1
        op = value
        switch value {
        case 0x01: self = Self()
        case 0x10: awake = false
        case 0x11: awake = true
        case 0x28: enabled = false
        case 0x29: enabled = true
        case 0x2c: x = cols.lowerBound; y = rows.lowerBound
        case 0x2a: cols = 240...240
        case 0x2b: rows = 240...240
        case 0x3a: rgb565 = false
        case 0x00, 0x36, 0x3c: break
        default: ignored += 1
        }
    }

    private mutating func parameter(_ value: UInt8) {
        switch op {
        case 0x36: mode = value; op = 0
        case 0x3a:
            rgb565 = value == 0x55 || value == 0x05
            if !rgb565 { ignored += 1 }
            op = 0
        case 0x2a, 0x2b:
            args.append(value)
            guard args.count == 4 else { return }
            let lo = Int(args[0])*256 + Int(args[1]), hi = Int(args[2])*256 + Int(args[3])
            if lo > hi || hi >= Self.side { ignored += 1 }
            // Reject invalid windows until explicitly reprogrammed. Never wrap into valid RAM.
            let range = lo <= hi && hi < Self.side ? lo...hi : 240...240
            if op == 0x2a { cols = range } else { rows = range }
            args.removeAll(keepingCapacity: true)
            op = 0
        case 0x2c, 0x3c:
            guard rgb565, cols.contains(x), rows.contains(y), x < 240, y < 240 else { return }
            guard let first = high else { high = value; return }
            high = nil
            let color = Int(first)*256 + Int(value)
            var u = x, v = y
            if mode & 0x20 != 0 { swap(&u,&v) }
            if mode & 0x40 != 0 { u = 239-u }
            if mode & 0x80 != 0 { v = 239-v }
            let offset = (v*240+u)*3
            let red = UInt8((color >> 11)*255/31), blue = UInt8((color & 31)*255/31)
            rgb[offset] = mode & 8 == 0 ? red : blue
            rgb[offset+1] = UInt8(((color >> 5) & 63)*255/63)
            rgb[offset+2] = mode & 8 == 0 ? blue : red
            writes += 1
            if x < cols.upperBound { x += 1 }
            else {
                x = cols.lowerBound
                y = y < rows.upperBound ? y+1 : rows.lowerBound
            }
        default: break
        }
    }
}


extension SmartLockLCD {
    #if canImport(ImageIO)
    public var image: CGImage? {
        guard let provider = CGDataProvider(data: rgb as CFData) else { return nil }
        return CGImage(width: 240, height: 240, bitsPerComponent: 8, bitsPerPixel: 24,
                       bytesPerRow: 720, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: 0), provider: provider, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)
    }

    public func png() throws -> Data {
        let buffer = NSMutableData()
        guard let image, let writer = CGImageDestinationCreateWithData(buffer, "public.png" as CFString, 1, nil)
        else { throw LabFailure("无法创建 LCD 图像。") }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer) else { throw LabFailure("LCD 图像编码失败。") }
        return buffer as Data
    }

    #else
    public func png() throws -> Data {
        throw LabFailure("此平台缺少 ImageIO，无法导出 LCD PNG。")
    }
    #endif

    public func validateBars() throws {
        let colors: [[UInt8]] = [[255,0,0],[0,255,0],[0,0,255],[255,255,0],[0,255,255],[255,0,255]]
        guard commands == 7, writes == 57600, awake, enabled, ignored == 0, high == nil else {
            throw LabFailure("LCD 自检未完成。"+summary)
        }
        for i in 0..<writes {
            let color = colors[i/9600]
            guard rgb[i*3] == color[0], rgb[i*3+1] == color[1], rgb[i*3+2] == color[2] else {
                throw LabFailure("LCD 色带不匹配，像素 (\(i%240), \(i/240))。")
            }
        }
    }
}

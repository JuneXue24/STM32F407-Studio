import Foundation

public struct RegisterChange: Sendable {
    public let before, after: UInt32
    public let time: Date
    public var mask: UInt32 { before ^ after }
}

public struct RegisterHistory: Sendable {
    public private(set) var values = [UInt32: UInt32]()
    public private(set) var changes = [UInt32: [RegisterChange]]()
    public private(set) var changed = Set<UInt32>()
    public init() {}

    public mutating func record(_ sample: [UInt32: UInt32], at time: Date = Date()) {
        for (address, value) in sample {
            changed.remove(address)
            guard let old = values.updateValue(value, forKey: address), old != value else { continue }
            changed.insert(address)
            var list = changes[address] ?? []
            list.insert(RegisterChange(before: old, after: value, time: time), at: 0)
            changes[address] = Array(list.prefix(32))
        }
    }
}

extension Pin {
    public func field(at address: UInt32) -> Range<Int>? {
        guard address >= gpioBase else { return nil }
        let width: Int
        switch address - gpioBase {
        case 0, 8, 12: width = 2
        case 4, 16, 20: width = 1
        case 32 where number < 8, 36 where number >= 8: width = 4
        default: return nil
        }
        let start = (width == 4 ? number % 8 : number) * width
        return start..<(start + width)
    }
}

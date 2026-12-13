import Foundation

public struct DebugCondition: Equatable, Sendable {
    public enum Comparison: String, CaseIterable, Sendable {
        case equal = "==", different = "!=", less = "<", atMost = "<=", greater = ">", atLeast = ">="
    }
    public let watch: DebugWatch
    public let comparison: Comparison
    public let threshold: UInt32

    public init(watch: DebugWatch, comparison: Comparison, threshold: UInt32) {
        self.watch = watch
        self.comparison = comparison
        self.threshold = threshold
    }

    public func matches(_ value: UInt32) -> Bool {
        switch comparison {
        case .equal: return value == threshold
        case .different: return value != threshold
        case .less: return value < threshold
        case .atMost: return value <= threshold
        case .greater: return value > threshold
        case .atLeast: return value >= threshold
        }
    }

    public static func parse(_ input: String) -> UInt32? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.lowercased().hasPrefix("0x") ? DebugAddress.parse(text) : UInt32(text)
    }

    public var description: String {
        "\(watch.name) [\(hex(watch.address))] \(comparison.rawValue) \(threshold)"
    }
}

// One naturally aligned view of up to 256 bytes, including short arrays at the end of RAM.
public struct DebugArray: Equatable, Sendable {
    public let address: UInt32
    public let count: Int
    public let width: Int
    let start: UInt32
    let length: Int

    public init?(address: UInt32, count: Int, width: Int) {
        guard [1, 2, 4].contains(width), (1...256).contains(count), count * width <= 256,
              address % UInt32(width) == 0 else { return nil }
        start = address & ~3
        length = (Int(address - start) + count * width + 3) & ~3
        guard DebugWatch.valid(start),
              DebugAddress.readable(start, count: min(length, 256)),
              length <= 256 || DebugWatch.valid(start + 256) else { return nil }
        self.address = address
        self.width = width
        self.count = count
    }

    func decode(_ bytes: Data) -> [UInt32] {
        guard bytes.count == length else { return [] }
        let raw = [UInt8](bytes)
        return (0..<count).map { index in
            let pos = Int(address - start) + index * width
            var word: UInt32 = 0
            for i in 0..<width { word |= UInt32(raw[pos+i]) << (8*i) }
            return word
        }
    }
}

extension LabSession {
    func debugArrayValues(_ array: DebugArray) throws -> [UInt32] {
        var bytes = try debugMemory(array.start, count: min(256, array.length))
        if array.length > 256 { bytes.append(try debugMemory(array.start + 256, count: 4)) }
        return array.decode(bytes)
    }

    func acceptsBreakpoint(at pc: UInt32, conditions: [UInt32: DebugCondition]) throws -> Bool {
        guard let condition = conditions[pc] else { return true }
        guard DebugWatch.valid(condition.watch.address) else { throw LabFailure("断点条件只能读取对齐的 RAM 字。") }
        return condition.matches(try readWords([condition.watch.address])[0])
    }
}

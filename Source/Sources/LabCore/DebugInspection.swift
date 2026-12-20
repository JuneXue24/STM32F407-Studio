import Foundation

public struct DebugCondition: Equatable, Sendable {
    public enum Comparison: String, CaseIterable, Sendable {
        case equal = "==", different = "!=", less = "<", atMost = "<=", greater = ">", atLeast = ">="
    }
    /// 条件求值结果：严格区分成立、不成立与无法安全读取（禁止副作用读取或用零值替代）。
    public enum ConditionEvaluation: Equatable, Sendable {
        case matched(value: UInt32)
        case notMatched(value: UInt32)
        case unreadable(reason: String)
    }

    public let watch: DebugWatch
    public let comparison: Comparison
    public let threshold: UInt32

    public init(watch: DebugWatch, comparison: Comparison, threshold: UInt32) {
        self.watch = watch
        self.comparison = comparison
        self.threshold = threshold
    }

    /// 仅允许无读副作用且 4 字节对齐的安全内存区间（SRAM / CCM / Flash），严格禁止外设 MMIO 与 PPB/SCS。
    public static func isSafeReadableAddress(_ address: UInt32) -> Bool {
        DebugAddress.readable(address, count: 4)
    }

    /// 返回不安全或非法读取原因；返回 `nil` 表示可无副作用安全读取。
    public func validateSafety() -> String? {
        let addr = watch.address
        if addr % 4 != 0 {
            return "断点条件地址 \(hex(addr)) 未按 4 字节对齐，无法安全读取，已暂停执行。"
        }
        if (0x4000_0000...0x5FFF_FFFF).contains(addr) || addr >= 0xE000_0000 {
            return "断点条件地址 \(hex(addr)) 位于外设/内核寄存器空间（可能产生读副作用），已拒绝读取并暂停执行。"
        }
        if !Self.isSafeReadableAddress(addr) {
            return "断点条件地址 \(hex(addr)) 超出可读内存范围（Flash/SRAM/CCM），无法求值，已暂停执行。"
        }
        return nil
    }

    /// 以只读、无副作用方式求值断点条件；读取异常或越界时返回 `.unreadable` 并提示原因。
    public func evaluate(readWord: (UInt32) throws -> UInt32) -> ConditionEvaluation {
        if let unsafe = validateSafety() {
            return .unreadable(reason: unsafe)
        }
        do {
            let value = try readWord(watch.address)
            return matches(value) ? .matched(value: value) : .notMatched(value: value)
        } catch {
            return .unreadable(reason: "读取断点条件 \(watch.name) [\(hex(watch.address))] 失败：\(error.localizedDescription)")
        }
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

    func evaluateBreakpointCondition(at pc: UInt32, conditions: [UInt32: DebugCondition]) -> DebugCondition.ConditionEvaluation? {
        guard let condition = conditions[pc] else { return nil }
        return condition.evaluate { address in
            try readWords([address])[0]
        }
    }

    func acceptsBreakpoint(at pc: UInt32, conditions: [UInt32: DebugCondition]) throws -> Bool {
        guard let evaluation = evaluateBreakpointCondition(at: pc, conditions: conditions) else { return true }
        switch evaluation {
        case .matched: return true
        case .notMatched: return false
        case .unreadable(let reason): throw LabFailure(reason)
        }
    }
}

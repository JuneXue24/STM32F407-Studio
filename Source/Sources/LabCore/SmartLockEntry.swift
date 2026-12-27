import Foundation

/// Only a PC hit at a function entry. Neither a scheduler event nor a return.
public struct SmartLockEntry: Sendable, Equatable {
    public let name: String
    public let timeNS: Int64?

    public var summary: String {
        let text = timeNS.map { String(format: "首次到达 %.3f ms", Double($0) / 1e6) } ?? "本次未观测到"
        return "函数入口 · \(name) · " + text
    }

    // Keep in sync with the bounded observer in XYDStartup.cs.
    static let names = ["vTaskStartScheduler", "xPortStartScheduler", "Start_TaskFunction",
                        "Task1", "Task2", "NV400_SendCMD"]

    static func symbols(_ raw: [UInt8], loaded: [Bool]) -> [String: UInt32] {
        var found = [String: UInt32]()
        var ambiguous = Set<String>()
        DebugWatch.scanELF(raw, executableOnly: true, accepts: { info, size in
            info & 15 == 2 && size >= 2 && size <= loaded.count
        }) { name, address, width in
            guard names.contains(name) else { return true }
            if found[name] != nil || ambiguous.contains(name) {
                ambiguous.insert(name)
                return true
            }
            let pc = address & ~UInt32(1)
            let offset = Int(pc) - SmartLockImage.flash.lowerBound
            guard offset >= 8, offset + width <= loaded.count,
                  loaded[offset..<(offset + width)].allSatisfy({ $0 }) else {
                ambiguous.insert(name)
                return true
            }
            found[name] = pc
            return true
        }
        return found.filter { name, pc in
            !ambiguous.contains(name) && !found.contains { $0.key != name && $0.value == pc }
        }
    }

    static func parse(_ response: String, entries: [String: UInt32], milliseconds: Int) throws -> [Self] {
        let failure = LabFailure("F401 函数入口记录缺失、重复或时间超出观测范围。")
        var times = [UInt32: Int64]()
        for row in response.components(separatedBy: .newlines) where row.hasPrefix("ENTRY_") {
            let fields = row.split(separator: "_", omittingEmptySubsequences: false)
            guard fields.count == 3, fields[1].count == 8,
                  let pc = UInt32(fields[1], radix: 16), entries.values.contains(pc),
                  times[pc] == nil, let ns = Int64(fields[2]),
                  ns >= -1, ns <= Int64(milliseconds) * 1_000_000 else { throw failure }
            times[pc] = ns
        }
        guard times.count == entries.count else { throw failure }
        return names.compactMap { name in
            guard let pc = entries[name], let time = times[pc] else { return nil }
            return Self(name: name, timeNS: time < 0 ? nil : time)
        }
    }
}

import Foundation

public struct RTOSStack: Identifiable, Sendable {
    public let task: RTOSTask
    public let start: UInt32
    public let initialTop: UInt32
    public let capacity: Int
    public let freeWords: Int
    public let pointer: UInt32?
    public var id: UInt32 { task.tcb }
    public var lastByte: UInt32 { start + UInt32(capacity - 1) }
    public var freeBytes: Int { freeWords * 4 }
    public var peak: Int { capacity - freeBytes }
    public var peakPercent: Double { Double(peak) * 100 / Double(capacity) }
    public internal(set) var runtimeObserved = false
    public enum Scan: String, Sendable {
        case untouched = "全区仍为填充值"
        case unconfirmed = "缺少任务执行证据"
        case invalidSP = "栈指针异常"
        case unwritten = "SP 已进入填充区"
        case estimate = "按填充值估算"
    }

    // 新建任务的初始上下文也会改写栈顶，不能以此证明任务执行过。
    public var scan: Scan {
        if pointer != nil && pointerUsed == nil { return .invalidSP }
        if freeBytes == capacity { return .untouched }
        if let pointer, Int(pointer - start) < freeBytes { return .unwritten }
        if !runtimeObserved && task.state != .running { return .unconfirmed }
        return .estimate
    }
    public var estimatedPeak: Int? { scan == .estimate ? peak : nil }
    public var pointerLabel: String { task.state == .running ? "CPU SP" : "保存的 SP" }
    public var pointerUsed: Int? {
        guard let pointer, (start...initialTop).contains(pointer), pointer % 4 == 0 else { return nil }
        return Int(initialTop - pointer)
    }

    public func warning(threshold: Int) -> String? {
        if pointer != nil && pointerUsed == nil { return "保存的 SP 越界或未对齐" }
        if freeWords == 0 { return "栈底填充值耗尽" }
        if freeBytes * 100 <= capacity * threshold { return "高水位余量偏低" }
        if let pointer, Int(pointer - start) * 100 <= capacity * threshold { return "SP 接近栈底" }
        return nil
    }
}

public struct RTOSStackReport: Sendable {
    public let rows: [RTOSStack]
    public let tick: UInt32?
    public let depth: UInt32?
    public let missing: Int

    public func csv(threshold: Int) -> String {
        var lines = ["tick,tcb,name,state,low,last_byte,initial_top,allocated_bytes,sp_source,sp,sp_delta_bytes,free_words,free_bytes,peak_bytes,peak_percent,warning_threshold_percent,warning,scan,allocated_words,execution_observed"]
        for row in rows {
            var fields = [tick.map { String($0) } ?? "", hex(row.id), RTOSSnapshot.quoted(row.task.name),
                          row.task.state.rawValue, hex(row.start), hex(row.lastByte), hex(row.initialTop)]
            fields += [String(row.capacity), row.pointerLabel, row.pointer.map(hex) ?? ""]
            fields.append(row.pointerUsed.map { String($0) } ?? "")
            fields += [String(row.freeWords), String(row.freeBytes), row.estimatedPeak.map { String($0) } ?? ""]
            fields.append(row.estimatedPeak == nil ? "" : String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), row.peakPercent))
            fields += [String(threshold), row.warning(threshold: threshold) ?? ""]
            fields += [row.scan.rawValue, String(row.capacity / 4), row.runtimeObserved || row.task.state == .running ? "1" : "0"]
            lines.append(fields.joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }
}

/// FST1 entries use the unsorted FTM1 slot numbers, never the priority order.
/// Validate the entire layout before issuing any reads from target memory.
struct RTOSStackLayout {
    static let wordCount = 5 + RTOSDirectory.slots * 3
    private struct Region {
        let start: UInt32
        let top: UInt32
        let capacity: Int
    }
    private let regions: [UInt32:Region]
    private let spOffset: UInt32
    private let fill: UInt8

    init(_ words: [UInt32], directory: [UInt32]) throws {
        _ = try RTOSDirectory(directory)
        let failure = LabFailure("栈目录无效，请检查固件版本、栈地址和分配长度。")
        guard words.count == Self.wordCount, words[0] == 0x31545346, words[1] <= 255,
              words[2] == 4, words[3] % 4 == 0, words[3] <= directory[3] - 4,
              [4, 8, 16].contains(words[4]) else { throw failure }
        var occupied: [Range<UInt32>] = directory.dropFirst(20).filter { $0 != 0 }.map { $0..<($0+directory[3]) }
        var map: [UInt32:Region] = [:]
        for slot in 0..<RTOSDirectory.slots {
            let index = 5 + 3 * slot
            let tcb = directory[20 + slot]
            let start = words[index], top = words[index+1], count = words[index+2]
            guard tcb != 0 else {
                guard start == 0 && top == 0 && count == 0 else { throw failure }
                continue
            }
            // The task can run before its creator returns to publish the exact size.
            if count == 0 { continue }
            let bytes = Int(count) * 4
            guard start % 4 == 0, FlashComparison.validBuffer(start, count: bytes) else { throw failure }
            let end = start + UInt32(bytes)
            guard top >= start, top == ((end - 4) & ~(words[4] - 1)),
                  !occupied.contains(where: { $0.overlaps(start..<end) }) else { throw failure }
            occupied.append(start..<end)
            map[tcb] = Region(start: start, top: top, capacity: bytes)
        }
        regions = map
        spOffset = words[3]
        fill = UInt8(words[1])
    }

    func capture(_ table: RTOSTaskTable, cpuSP: UInt32, depth: UInt32?,
                 runtime: RTOSRuntime? = nil,
                 readWord: (UInt32) throws -> UInt32,
                 readData: (UInt32, Int) throws -> Data) throws -> RTOSStackReport {
        var rows: [RTOSStack] = []
        for task in table.tasks {
            guard let region = regions[task.id] else { continue }
            let pointer: UInt32?
            if task.state == .running {
                // During exceptions R13 may be MSP. Do not mislabel it as the task's PSP.
                pointer = (region.start...region.top).contains(cpuSP) && cpuSP % 4 == 0 ? cpuSP : nil
            } else {
                pointer = try readWord(task.id + spOffset)
            }
            let data = try readData(region.start, region.capacity)
            guard data.count == region.capacity else { throw LabFailure("栈内存读取不完整。") }
            // Equivalent to prvTaskCheckFreeStackSpace for descending 32-bit stacks.
            let free = data.prefix(while: { $0 == fill }).count / 4
            let ran = runtime?.counters.contains { $0.task.id == task.id && $0.value > 0 } ?? false
            rows.append(RTOSStack(task: task, start: region.start, initialTop: region.top,
                                  capacity: region.capacity, freeWords: free, pointer: pointer,
                                  runtimeObserved: ran))
        }
        return RTOSStackReport(rows: rows, tick: table.tick, depth: depth, missing: table.tasks.count - rows.count)
    }
}

extension RTOSStackReport {
    package static var renderingFixture: RTOSStackReport {
        let rows = RTOSTaskTable.renderingFixture.tasks.enumerated().map { i, task in
            let low: UInt32 = 0x20002000 + UInt32(i * 1024)
            return RTOSStack(task: task, start: low, initialTop: low + 1016, capacity: 1024,
                             freeWords: 60 + i * 40, pointer: low + 800, runtimeObserved: true)
        }
        return RTOSStackReport(rows: rows, tick: 3, depth: 7, missing: 0)
    }
}

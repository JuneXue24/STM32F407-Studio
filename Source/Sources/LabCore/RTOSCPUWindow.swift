import Foundation

/// CPU1 只积分相邻事件之间的区间。环外数据和最后一个未闭合区间不进入分母。
public struct RTOSCPUWindow: Sendable {
    static let wordCount = 4 + 64 * 8
    public struct Slice: Sendable, Identifiable {
        public let id: UInt32
        public let start, end, cycles: UInt64
        public let kind: Kind
        public let name: String
        public let tcb, generation, exception: UInt32
    }
    public enum Kind: String, Sendable { case task, idle, interrupt, unknown }
    public let slices: [Slice]
    public let hz, overwritten, dropped: UInt32
    public let duration: UInt64
    public func total(_ kind: Kind) -> UInt64 {
        slices.lazy.filter { $0.kind == kind }.reduce(0) { $0 + $1.cycles }
    }
    public func percent(_ kind: Kind) -> Double? {
        duration > 0 ? Double(total(kind)) * 100 / Double(duration) : nil
    }

    private struct Mark {
        let stamp: UInt64
        let tcb, generation, op, irq, depth, loss: UInt32
    }

    init(_ words: [UInt32], runtime: RTOSRuntime) throws {
        let invalid = LabFailure("CPU1 记录的时间、代次或中断边界无效。请检查固件和计时频率。")
        guard words.count == Self.wordCount, runtime.hz != 0 else { throw invalid }
        if words[1] == 1 { throw RTOSCaptureError.switching }
        guard words[0] == 0x31555043, words[1] == 0, words[2] != UInt32.max else { throw invalid }
        let count = words[2], omitted = count - min(count, 64)
        var previous: Mark?
        var segments: [Slice] = []
        var elapsed: UInt64 = 0
        // 窗口可从中断内部开始。只信任已拍到的入口，不猜测被覆盖的外层 IRQ。
        var active = [UInt32:UInt32]()
        for number in omitted..<count {
            let i = 4 + Int(number % 64) * 8
            let b = Mark(stamp: UInt64(words[i]) | UInt64(words[i+1]) << 32,
                         tcb: words[i+2],generation: words[i+3],op: words[i+4],
                         irq: words[i+5],depth: words[i+6],loss: words[i+7])
            guard (1...3).contains(b.op), b.depth <= 32, b.loss <= words[3],
                  b.op == 1 ? b.irq == 0 && b.depth == 0 : (1...511).contains(b.irq),
                  b.op != 2 || b.depth > 0, b.tcb == 0 || DebugWatch.valid(b.tcb) else { throw invalid }
            if let a = previous {
                let delta = b.stamp &- a.stamp
                guard b.loss >= a.loss, delta <= UInt64.max / 2, delta <= UInt64.max - elapsed else { throw invalid }
                elapsed += delta
                let sameContext = b.op == 1 || (a.tcb == b.tcb && a.generation == b.generation)
                let balanced = b.op == 1 ? a.depth == 0 :
                    (b.op == 2 ? b.depth == a.depth + 1 : a.depth == b.depth + 1 && active[a.depth] == b.irq)
                var kind: Kind = .unknown
                var name = "未归属"
                var irq: UInt32 = 0
                if a.loss != b.loss || !balanced || !sameContext {
                    active.removeAll()
                } else if a.depth > 0 {
                    if let vector = active[a.depth] {
                        irq = vector
                        kind = .interrupt
                        name = vector == 15 ? "SysTick" : "异常 \(vector)"
                    }
                } else if a.generation > 0, let match = runtime.counters.first(where: {
                    $0.task.id == a.tcb && $0.generation == a.generation
                }) {
                    kind = a.tcb == runtime.idle ? .idle : .task
                    name = match.task.name
                }
                segments.append(Slice(id: number,start: a.stamp,end: b.stamp,cycles: delta,
                                      kind: kind,name: name,tcb: a.tcb,generation: a.generation,exception: irq))
            }
            if b.op == 1 { active.removeAll() }
            if b.op == 2 { active[b.depth] = b.irq }
            if b.op == 3 { active[b.depth + 1] = nil }
            previous = b
        }
        slices = segments
        duration = elapsed
        hz = runtime.hz
        overwritten = omitted
        dropped = words[3]
    }

    public func csv() -> String {
        var lines = ["sequence,start_count,end_count,cycles,hz,window_cycles,kind,name,tcb,generation,exception,overwritten,dropped"]
        for s in slices {
            var fields = [String(s.id),String(s.start),String(s.end),String(s.cycles),String(hz),String(duration)]
            fields += [s.kind.rawValue,RTOSSnapshot.quoted(s.name),hex(s.tcb),String(s.generation),
                       String(s.exception),String(overwritten),String(dropped)]
            lines.append(fields.joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }
}

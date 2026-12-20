import Foundation

public struct DebugFrame: Sendable {
    public let call: UInt32
    public let destination: UInt32
    public let resume: UInt32
    public let stackPointer: UInt32
}

public enum DebugMode: Sendable { case instruction, into, over, out, breakpoint }
public enum DebugStop: Sendable { case completed, breakpoint, limit }
public struct DebugResult: Sendable {
    public let pc: UInt32
    public let steps: Int
    public let stop: DebugStop
    public let pauseSequence: UInt64
    public let sourceResolution: SourceResolution?

    public init(pc: UInt32, steps: Int, stop: DebugStop, pauseSequence: UInt64 = 0,
                sourceResolution: SourceResolution? = nil) {
        self.pc = pc
        self.steps = steps
        self.stop = stop
        self.pauseSequence = pauseSequence
        self.sourceResolution = sourceResolution
    }
}

extension LabSession {
    private func callWidth(at pc: UInt32) throws -> UInt32? {
        guard DebugAddress.code(pc) else { return nil }
        let base = pc & ~3
        let word = try readWords([base])[0]
        let first = Int(pc == base ? word & 65535 : word >> 16)
        var tail = Int(word >> 16)
        if pc != base && first & 0xf800 == 0xf000 {
            guard DebugAddress.code(base + 4) else { return nil }
            tail = Int(try readWords([base + 4])[0] & 65535)
        }
        return DebugInstruction.callWidth(first, tail)
    }

    // Track only calls observed here. Ordinary runs invalidate the trace, so a stale
    // LR after a nested call can never be mistaken for the caller's return address.
    public func debugRun(_ mode: DebugMode, lines: SourceLines?, targets: Set<UInt32>,
                         conditions: [UInt32: DebugCondition] = [:], limit: Int = 128,
                         remapper: SourcePathRemapper = .init()) throws -> DebugResult {
        guard !running, (1...128).contains(limit), targets.allSatisfy(DebugAddress.code),
              mode != .breakpoint || !targets.isEmpty else { throw LabFailure("请暂停并检查断点地址。") }
        guard conditions.allSatisfy({ targets.contains($0.key) && DebugWatch.valid($0.value.watch.address) }) else {
            throw LabFailure("请检查断点及条件使用的 RAM 地址。")
        }
        let startDepth = debugFrames.count
        guard mode != .out || startDepth > 0 else { throw LabFailure("没有跟踪到调用，无法跳出。") }
        var pc = try valuesFor("sysbus.cpu GetRegister 15", count: 1)[0] & ~1
        let startPC = pc
        let origin = lines?.lookup(pc)
        if (mode == .into || mode == .over) && origin == nil {
            throw LabFailure("当前没有源码行号，请使用指令单步。")
        }
        do {
            for step in 1...limit {
                let call = try callWidth(at: pc)
                let sp = call == nil ? nil : try valuesFor("sysbus.cpu GetRegister 13", count: 1)[0]
                let prior = pc
                try stepCPU()
                pc = try valuesFor("sysbus.cpu GetRegister 15", count: 1)[0] & ~1
                if let width = call, let sp, DebugAddress.code(pc),
                   try valuesFor("sysbus.cpu GetRegister 14", count: 1)[0] == ((prior + width) | 1) {
                    guard debugFrames.count < 512 else { throw LabFailure("调用层数超过跟踪上限。") }
                    debugFrames.append(DebugFrame(call: prior, destination: pc, resume: prior + width, stackPointer: sp))
                } else if let frame = debugFrames.last, pc == frame.resume,
                          try valuesFor("sysbus.cpu GetRegister 13", count: 1)[0] == frame.stackPointer {
                    debugFrames.removeLast()
                }
                let stop: DebugStop
                if targets.contains(pc), try acceptsBreakpoint(at: pc, conditions: conditions) {
                    stop = .breakpoint
                } else if mode == .instruction || (mode == .out && debugFrames.count < startDepth) {
                    stop = .completed
                } else if mode == .into || (mode == .over && debugFrames.count <= startDepth),
                          let location = lines?.lookup(pc), location != origin {
                    stop = .completed
                } else if step == limit {
                    stop = .limit
                } else { continue }
                bumpPauseSequence()
                let resolution = lines?.resolve(pc, remapper: remapper, previous: origin, previousPC: startPC)
                return DebugResult(pc: pc, steps: step, stop: stop, pauseSequence: pauseSequence,
                                   sourceResolution: resolution)
            }
        } catch {
            debugFrames.removeAll()
            throw error
        }
        throw LabFailure("调试步数无效。")
    }
}

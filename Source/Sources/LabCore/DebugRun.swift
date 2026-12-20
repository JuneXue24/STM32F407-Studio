import Foundation

public enum DebugFrameKind: String, Equatable, Sendable {
    case call
    case interrupt
}

public struct DebugFrame: Equatable, Sendable {
    public let call: UInt32
    public let destination: UInt32
    public let resume: UInt32
    public let stackPointer: UInt32
    public let kind: DebugFrameKind
    public let exceptionNumber: UInt32

    public init(call: UInt32, destination: UInt32, resume: UInt32, stackPointer: UInt32,
                kind: DebugFrameKind = .call, exceptionNumber: UInt32 = 0) {
        self.call = call
        self.destination = destination
        self.resume = resume
        self.stackPointer = stackPointer
        self.kind = kind
        self.exceptionNumber = exceptionNumber
    }
}

public enum DebugBreakpointKind: String, Equatable, Sendable {
    case user
    case temporary
}

public struct DebugBreakpoint: Equatable, Hashable, Sendable {
    public let address: UInt32
    public let kind: DebugBreakpointKind
    public let sourceFileID: String?
    public let sourceLine: Int?
    public let condition: DebugCondition?

    public init(address: UInt32, kind: DebugBreakpointKind = .user,
                sourceFileID: String? = nil, sourceLine: Int? = nil,
                condition: DebugCondition? = nil) {
        self.address = address
        self.kind = kind
        self.sourceFileID = sourceFileID
        self.sourceLine = sourceLine
        self.condition = condition
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(address)
        hasher.combine(kind)
    }
}

/// 严格区分用户断点与跨函数单步临时断点；清理临时断点（含异常退出）永不丢失已有用户断点与条件。
public struct DebugBreakpointTable: Equatable, Sendable {
    public private(set) var userBreakpoints: [UInt32: DebugBreakpoint] = [:]
    public private(set) var temporaryBreakpoints: [UInt32: DebugBreakpoint] = [:]

    public init() {}

    public var userAddresses: Set<UInt32> { Set(userBreakpoints.keys) }
    public var temporaryAddresses: Set<UInt32> { Set(temporaryBreakpoints.keys) }
    public var allAddresses: Set<UInt32> { userAddresses.union(temporaryAddresses) }

    public var userConditions: [UInt32: DebugCondition] {
        var out: [UInt32: DebugCondition] = [:]
        for (addr, bp) in userBreakpoints {
            if let cond = bp.condition { out[addr] = cond }
        }
        return out
    }

    @discardableResult
    public mutating func setUserBreakpoint(at address: UInt32, sourceFileID: String? = nil,
                                           sourceLine: Int? = nil, condition: DebugCondition? = nil) -> Bool {
        guard DebugAddress.code(address) else { return false }
        userBreakpoints[address] = DebugBreakpoint(address: address, kind: .user,
                                                   sourceFileID: sourceFileID, sourceLine: sourceLine,
                                                   condition: condition)
        return true
    }

    public mutating func setCondition(_ condition: DebugCondition?, at address: UInt32) {
        guard let existing = userBreakpoints[address] else { return }
        userBreakpoints[address] = DebugBreakpoint(address: existing.address, kind: .user,
                                                   sourceFileID: existing.sourceFileID,
                                                   sourceLine: existing.sourceLine,
                                                   condition: condition)
    }

    public mutating func removeUserBreakpoint(at address: UInt32) {
        userBreakpoints.removeValue(forKey: address)
    }

    /// 将源码行解析为可执行地址集合并切换为用户断点；返回解析出的地址集合。
    @discardableResult
    public mutating func toggleSourceLine(fileID: String, line: Int, lines: SourceLines) -> Set<UInt32> {
        let addresses = lines.breakpoints(fileID: fileID)[line] ?? []
        guard !addresses.isEmpty else { return [] }
        let alreadyActive = !addresses.isDisjoint(with: userAddresses)
        if alreadyActive {
            for addr in addresses { userBreakpoints.removeValue(forKey: addr) }
        } else {
            for addr in addresses where DebugAddress.code(addr) {
                userBreakpoints[addr] = DebugBreakpoint(address: addr, kind: .user,
                                                        sourceFileID: fileID, sourceLine: line,
                                                        condition: userBreakpoints[addr]?.condition)
            }
        }
        return addresses
    }

    @discardableResult
    public mutating func addTemporaryBreakpoint(at address: UInt32) -> Bool {
        guard DebugAddress.code(address) else { return false }
        temporaryBreakpoints[address] = DebugBreakpoint(address: address, kind: .temporary)
        return true
    }

    public mutating func clearTemporaryBreakpoints() {
        temporaryBreakpoints.removeAll()
    }

    public func activeBreakpoint(at address: UInt32) -> DebugBreakpoint? {
        userBreakpoints[address] ?? temporaryBreakpoints[address]
    }
}

/// 线程安全调试取消令牌：供界面取消按钮或外部调度在单步/条件断点循环中安全中止执行。
public final class DebugCancellationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    public func reset() {
        lock.lock()
        cancelled = false
        lock.unlock()
    }
}

public enum DebugMode: Sendable { case instruction, into, over, out, breakpoint }
public enum DebugStop: Equatable, Sendable {
    case completed
    case breakpoint
    case limit
    case cancelled
    case conditionError
}

public struct DebugResult: Sendable {
    public let pc: UInt32
    public let steps: Int
    public let stop: DebugStop
    public let pauseSequence: UInt64
    public let sourceResolution: SourceResolution?
    public let hitBreakpointKind: DebugBreakpointKind?
    public let conditionNotice: String?
    public let conditionEvaluatedCount: Int
    public let interruptedCount: Int
    public let temporaryBreakpointsCleaned: Bool

    public init(pc: UInt32, steps: Int, stop: DebugStop, pauseSequence: UInt64 = 0,
                sourceResolution: SourceResolution? = nil,
                hitBreakpointKind: DebugBreakpointKind? = nil,
                conditionNotice: String? = nil,
                conditionEvaluatedCount: Int = 0,
                interruptedCount: Int = 0,
                temporaryBreakpointsCleaned: Bool = true) {
        self.pc = pc
        self.steps = steps
        self.stop = stop
        self.pauseSequence = pauseSequence
        self.sourceResolution = sourceResolution
        self.hitBreakpointKind = hitBreakpointKind
        self.conditionNotice = conditionNotice
        self.conditionEvaluatedCount = conditionEvaluatedCount
        self.interruptedCount = interruptedCount
        self.temporaryBreakpointsCleaned = temporaryBreakpointsCleaned
    }
}

extension LabSession {
    public static let maxDebugStepBudget = 4096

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

    private func activeExceptionNumber() -> UInt32 {
        // SCB_ICSR (0xE000ED04) [8:0] = VECTACTIVE：0 为线程模式，>0 为异常/中断处理中。
        guard let icsr = try? readWords([0xE000_ED04]).first else { return 0 }
        return icsr & 0x1FF
    }

    // Track only calls and interrupts observed here. Ordinary runs invalidate the trace, so a stale
    // LR after a nested call can never be mistaken for the caller's return address.
    public func debugRun(_ mode: DebugMode, lines: SourceLines?, targets: Set<UInt32>,
                         conditions: [UInt32: DebugCondition] = [:], limit: Int = 128,
                         remapper: SourcePathRemapper = .init(),
                         cancellation: DebugCancellationToken? = nil) throws -> DebugResult {
        guard !running, (1...Self.maxDebugStepBudget).contains(limit), targets.allSatisfy(DebugAddress.code),
              mode != .breakpoint || !targets.isEmpty else {
            throw LabFailure("请暂停并检查断点地址及执行预算（1–\(Self.maxDebugStepBudget)）。")
        }
        guard conditions.keys.allSatisfy({ targets.contains($0) }) else {
            throw LabFailure("断点条件必须绑定到已设置的用户断点地址。")
        }
        let startDepth = debugFrames.count
        let startInterruptDepth = debugFrames.filter { $0.kind == .interrupt }.count
        guard mode != .out || startDepth > 0 else { throw LabFailure("没有跟踪到调用，无法跳出。") }

        // 无论正常返回还是异常退出，始终清理本次单步产生的临时断点，且绝不改动用户断点集合。
        activeTemporaryBreakpoints.removeAll()
        defer { activeTemporaryBreakpoints.removeAll() }

        if mode == .out, let returnAddr = debugFrames.last?.resume, DebugAddress.code(returnAddr) {
            activeTemporaryBreakpoints.insert(returnAddr)
        }

        var pc = try valuesFor("sysbus.cpu GetRegister 15", count: 1)[0] & ~1
        let startPC = pc
        let origin = lines?.lookup(pc)
        if (mode == .into || mode == .over) && origin == nil {
            throw LabFailure("当前没有源码行号，请使用指令单步。")
        }

        var currentException = activeExceptionNumber()
        var conditionEvaluatedCount = 0
        var interruptedCount = 0

        do {
            for step in 1...limit {
                if cancellation?.isCancelled == true {
                    bumpPauseSequence()
                    let resolution = lines?.resolve(pc, remapper: remapper, previous: origin, previousPC: startPC)
                    return DebugResult(pc: pc, steps: step - 1, stop: .cancelled, pauseSequence: pauseSequence,
                                       sourceResolution: resolution, hitBreakpointKind: nil,
                                       conditionNotice: "已取消执行（已执行 \(step - 1) 条指令，已有用户断点已保留）。",
                                       conditionEvaluatedCount: conditionEvaluatedCount,
                                       interruptedCount: interruptedCount,
                                       temporaryBreakpointsCleaned: true)
                }

                let call = try callWidth(at: pc)
                let spBefore = try valuesFor("sysbus.cpu GetRegister 13", count: 1)[0]
                if mode == .over, let width = call, DebugAddress.code(pc + width) {
                    activeTemporaryBreakpoints.insert(pc + width)
                }

                let prior = pc
                let prevException = currentException
                try stepCPU()
                pc = try valuesFor("sysbus.cpu GetRegister 15", count: 1)[0] & ~1
                let lr = try valuesFor("sysbus.cpu GetRegister 14", count: 1)[0]
                let spAfter = try valuesFor("sysbus.cpu GetRegister 13", count: 1)[0]
                currentException = activeExceptionNumber()

                // 1) 中断/异常进入与退出追踪（Cortex-M EXC_RETURN + SCB_ICSR.VECTACTIVE）
                if currentException != prevException {
                    if currentException != 0 && (lr & 0xFFFF_FFE0 == 0xFFFF_FFE0 || currentException != debugFrames.last?.exceptionNumber) {
                        if let last = debugFrames.last, last.kind == .interrupt, last.exceptionNumber == prevException,
                           currentException == 0 {
                            debugFrames.removeLast()
                        } else if debugFrames.count < 512 {
                            interruptedCount += 1
                            debugFrames.append(DebugFrame(call: prior, destination: pc, resume: prior,
                                                          stackPointer: spBefore, kind: .interrupt,
                                                          exceptionNumber: currentException))
                        }
                    } else if currentException == 0 {
                        while let last = debugFrames.last, last.kind == .interrupt {
                            debugFrames.removeLast()
                        }
                    } else if let idx = debugFrames.lastIndex(where: { $0.kind == .interrupt && $0.exceptionNumber == prevException }) {
                        debugFrames.removeSubrange(idx...)
                    }
                } else if let width = call, DebugAddress.code(pc), lr == ((prior + width) | 1) {
                    guard debugFrames.count < 512 else { throw LabFailure("调用层数超过跟踪上限。") }
                    debugFrames.append(DebugFrame(call: prior, destination: pc, resume: prior + width,
                                                  stackPointer: spBefore, kind: .call))
                } else if let frame = debugFrames.last, frame.kind == .call, pc == frame.resume,
                          spAfter == frame.stackPointer {
                    debugFrames.removeLast()
                }

                // 2) 检查用户断点与无副作用条件求值
                if targets.contains(pc) {
                    if let evaluation = evaluateBreakpointCondition(at: pc, conditions: conditions) {
                        conditionEvaluatedCount += 1
                        switch evaluation {
                        case .matched:
                            bumpPauseSequence()
                            let resolution = lines?.resolve(pc, remapper: remapper, previous: origin, previousPC: startPC)
                            return DebugResult(pc: pc, steps: step, stop: .breakpoint, pauseSequence: pauseSequence,
                                               sourceResolution: resolution, hitBreakpointKind: .user,
                                               conditionNotice: nil,
                                               conditionEvaluatedCount: conditionEvaluatedCount,
                                               interruptedCount: interruptedCount,
                                               temporaryBreakpointsCleaned: true)
                        case .notMatched:
                            // 条件不成立：不暂停，继续执行后续检查/循环
                            break
                        case .unreadable(let reason):
                            // 无法读取条件时立即暂停并提示，绝不静默跳过或丢失断点
                            bumpPauseSequence()
                            let resolution = lines?.resolve(pc, remapper: remapper, previous: origin, previousPC: startPC)
                            return DebugResult(pc: pc, steps: step, stop: .conditionError, pauseSequence: pauseSequence,
                                               sourceResolution: resolution, hitBreakpointKind: .user,
                                               conditionNotice: reason,
                                               conditionEvaluatedCount: conditionEvaluatedCount,
                                               interruptedCount: interruptedCount,
                                               temporaryBreakpointsCleaned: true)
                        }
                    } else {
                        bumpPauseSequence()
                        let resolution = lines?.resolve(pc, remapper: remapper, previous: origin, previousPC: startPC)
                        return DebugResult(pc: pc, steps: step, stop: .breakpoint, pauseSequence: pauseSequence,
                                           sourceResolution: resolution, hitBreakpointKind: .user,
                                           conditionNotice: nil,
                                           conditionEvaluatedCount: conditionEvaluatedCount,
                                           interruptedCount: interruptedCount,
                                           temporaryBreakpointsCleaned: true)
                    }
                }

                // 3) 检查单步完成或达到指令预算
                let interruptDepthNow = debugFrames.filter { $0.kind == .interrupt }.count
                let nestedInterrupt = interruptDepthNow > startInterruptDepth
                let stop: DebugStop
                var hitKind: DebugBreakpointKind?
                if mode == .instruction {
                    stop = .completed
                } else if mode == .out && !nestedInterrupt && debugFrames.count < startDepth {
                    stop = .completed
                    if activeTemporaryBreakpoints.contains(pc) { hitKind = .temporary }
                } else if mode == .into, let location = lines?.lookup(pc), location != origin {
                    stop = .completed
                } else if mode == .over && !nestedInterrupt && debugFrames.count <= startDepth,
                          let location = lines?.lookup(pc), location != origin {
                    stop = .completed
                    if activeTemporaryBreakpoints.contains(pc) { hitKind = .temporary }
                } else if step == limit {
                    stop = .limit
                } else {
                    continue
                }

                bumpPauseSequence()
                let resolution = lines?.resolve(pc, remapper: remapper, previous: origin, previousPC: startPC)
                return DebugResult(pc: pc, steps: step, stop: stop, pauseSequence: pauseSequence,
                                   sourceResolution: resolution, hitBreakpointKind: hitKind,
                                   conditionNotice: nil,
                                   conditionEvaluatedCount: conditionEvaluatedCount,
                                   interruptedCount: interruptedCount,
                                   temporaryBreakpointsCleaned: true)
            }
        } catch {
            debugFrames.removeAll()
            throw error
        }
        throw LabFailure("调试步数无效。")
    }
}

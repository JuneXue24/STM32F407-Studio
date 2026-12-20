import Foundation

public enum RTOSCaptureError: LocalizedError {
    case switching

    public var errorDescription: String? {
        "暂停时内核正在切换任务或更新记录。请推进 1 ms 后重新采集。"
    }
}

/// Single-core FreeRTOS. FTM1 and validated debug layouts share the bounded decoder.
struct RTOSSymbols {
    static let recordWords = 6
    static let capacity = 32
    static let sizes = ["studioWakeEvents": RTOSWakeStudy.wordCount * 4, "studioCPUEvents": RTOSCPUWindow.wordCount * 4, "studioSignals": RTOSSignalTrace.wordCount * 4, "studioLockStudy": RTOSLockStudy.wordCount * 4,
                        "studioSemaphores": RTOSSemaphoreTrace.wordCount * 4, "studioTaskEvents": RTOSSchedule.wordCount * 4, "xIdleTaskHandle": 4, "xIdleTaskHandles": 4, "pxCurrentTCB": 4, "xTickCount": 4, "uxCurrentNumberOfTasks": 4,
                        "xSchedulerRunning": 4, "studioTasks": RTOSDirectory.wordCount * 4,
                        "studioRTOS": (4 + capacity * recordWords) * 4,
                        "studioStacks": RTOSStackLayout.wordCount * 4, "studioBeaconDepth": 4,
                        "studioRuntime": RTOSRuntime.wordCount * 4, "studioLoggerWork": 4,
                        "studioQueueKinds": 32, "studioQueueDemo": 4,
                        "studioQueues": RTOSQueueLayout.wordCount * 4]
    let current: UInt32
    let tick: UInt32?
    let count: UInt32?
    let running: UInt32?
    let trace: UInt32?
    let schedule: UInt32?
    let semaphores: UInt32?
    let lockStudy: UInt32?
    let signals: UInt32?
    let directory: UInt32?
    let stacks: UInt32?
    let depth: UInt32?
    let wakeEvents: UInt32?
    let cpuEvents: UInt32?
    let runtime: UInt32?
    let work: UInt32?
    let queues: UInt32?
    let queueKinds, queueDemo: UInt32?
    let idle: UInt32?

    init(_ objects: [DebugWatch]) throws {
        func unique(_ name: String) throws -> UInt32? {
            let matches = objects.filter { $0.name == name }
            guard matches.count < 2 else { throw LabFailure("固件含多个 \(name) 符号，无法确定所属内核。") }
            return matches.first?.address
        }
        guard let pointer = try unique("pxCurrentTCB") else {
            throw LabFailure("没有找到 pxCurrentTCB。请使用保留符号表的单核 FreeRTOS ELF 或 AXF。")
        }
        current = pointer
        tick = try unique("xTickCount")
        count = try unique("uxCurrentNumberOfTasks")
        running = try unique("xSchedulerRunning")
        trace = try unique("studioRTOS")
        schedule = try? unique("studioTaskEvents")
        semaphores = try? unique("studioSemaphores")
        lockStudy = try? unique("studioLockStudy")
        signals = try? unique("studioSignals")
        directory = try unique("studioTasks")
        stacks = try? unique("studioStacks")
        depth = try? unique("studioBeaconDepth")
        wakeEvents = try? unique("studioWakeEvents")
        cpuEvents = try? unique("studioCPUEvents")
        runtime = try? unique("studioRuntime")
        work = try? unique("studioLoggerWork")
        queues = try? unique("studioQueues")
        queueKinds = try? unique("studioQueueKinds")
        queueDemo = try? unique("studioQueueDemo")
        idle = try? unique("xIdleTaskHandle") ?? unique("xIdleTaskHandles")
    }
}

public struct RTOSSwitch: Identifiable, Sendable {
    public let id: UInt32
    public let tick: UInt32
    public let tcb: UInt32
    public let priority: UInt32
    public let name: String
    public let elapsed: UInt32?
}

public struct RTOSSnapshot: Sendable {
    public let tick: UInt32?
    public let current: UInt32?
    public let taskCount: UInt32?
    public let running: Bool?
    public let hz: UInt32?
    public let total: UInt32?
    public let events: [RTOSSwitch]
    public private(set) var table: RTOSTaskTable?
    public fileprivate(set) var tableError: String?
    public fileprivate(set) var stacks: RTOSStackReport?
    public fileprivate(set) var stackError: String?
    public fileprivate(set) var runtime: RTOSRuntime?
    public fileprivate(set) var wakeStudy: RTOSWakeStudy?
    public fileprivate(set) var wakeStudyError: String?
    public fileprivate(set) var cpuWindow: RTOSCPUWindow?
    public fileprivate(set) var cpuWindowError: String?
    public fileprivate(set) var runtimeError: String?
    public fileprivate(set) var queues: RTOSQueueReport?
    public fileprivate(set) var queueError: String?
    public fileprivate(set) var lastScan: RTOSScanResult?
    public fileprivate(set) var history = RTOSHistory()
    public fileprivate(set) var taskStates = RTOSTaskStateHistory()
    public fileprivate(set) var schedule: RTOSSchedule?
    public fileprivate(set) var scheduleError: String?
    public fileprivate(set) var diagnosis: RTOSDiagnosis?
    public fileprivate(set) var syncReport: RTOSSyncReport?
    public fileprivate(set) var syncError: String?
    public fileprivate(set) var automatic = false
    public fileprivate(set) var pointers: [RTOSStackPointer] = []
    public fileprivate(set) var watch: RTOSTaskWatch?
    public fileprivate(set) var watchError: String?
    public fileprivate(set) var probe: RTOSProbe?
    public fileprivate(set) var previousProbe: RTOSProbe?
    public var comparison: RTOSProbeComparison? {
        probe.flatMap { RTOSProbeComparison(previousProbe, $0) }
    }
    public var currentName: String? { table?.tasks.first { $0.id == current }?.name ?? currentTask?.name }
    public var dropped: UInt32 { (total ?? 0) - UInt32(events.count) }
    public var currentTask: RTOSSwitch? { events.last(where: { $0.tcb == current }) }

    // The recorded order is authoritative. Multiple switch-ins can share a tick.
    init(tick: UInt32?, current: UInt32, count: UInt32?, running: Bool?, words: [UInt32]?) throws {
        guard current == 0 || DebugWatch.valid(current) else {
            throw LabFailure("pxCurrentTCB 不在支持的 RAM 范围内。")
        }
        self.tick = tick
        self.current = current == 0 || running == false ? nil : current
        self.taskCount = count
        self.running = running
        guard let words else { hz = nil; total = nil; events = []; return }
        guard words.count >= 4, words[3] <= 1 else { throw LabFailure("调度记录头无效。") }
        guard words[3] == 0 else { throw RTOSCaptureError.switching }
        if words.prefix(4).allSatisfy({ $0 == 0 }) {
            hz = nil; total = 0; events = []; return
        }
        let n = words[2], length = min(Int(n), RTOSSymbols.capacity)
        guard words[0] == 0x31545246, words[1] > 0, n != .max,
              words.count == 4 + length * RTOSSymbols.recordWords else {
            throw LabFailure("StudioTrace 格式不匹配、记录截断或计数已饱和。")
        }
        hz = words[1]
        total = n
        var rows: [RTOSSwitch] = []
        func start(_ sequence: Int) -> Int {
            4 + (sequence % RTOSSymbols.capacity) * RTOSSymbols.recordWords
        }
        for i in (Int(n) - length)..<Int(n) {
            let base = start(i)
            let tcb = words[base+1]
            guard DebugWatch.valid(tcb) else { throw LabFailure("切入记录中的 TCB 地址无效。") }
            let bytes = words[(base+3)..<(base+6)].flatMap { word in
                (0..<4).map { UInt8(truncatingIfNeeded: word >> ($0 * 8)) }
            }
            let name = Self.taskName(bytes, fallback: tcb)
            let next = i + 1 < Int(n) ? words[start(i+1)] : tick
            let delta = next.map { $0 &- words[base] }
            guard (delta ?? 0) <= UInt32.max / 2 else {
                throw LabFailure("Tick 次序异常或相邻记录相隔过长，无法可靠计算区间。")
            }
            rows.append(RTOSSwitch(id: UInt32(i+1), tick: words[base], tcb: tcb,
                                   priority: words[base+2], name: name,
                                   elapsed: delta))
        }
        if let last = rows.last, last.tcb != self.current {
            throw RTOSCaptureError.switching
        }
        events = rows
    }

    static func taskName(_ bytes: [UInt8], fallback: UInt32) -> String {
        let name = String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
            .components(separatedBy: .controlCharacters).joined(separator: " ")
        return name.isEmpty ? hex(fallback) : name
    }

    static func quoted(_ value: String) -> String {
        var name = value.replacingOccurrences(of: "\"", with: "\"\"")
        if let first = name.trimmingCharacters(in: .whitespacesAndNewlines).first,
           "=+-@".contains(first) { name = "'" + name }
        return "\"\(name)\""
    }

    mutating func attachDirectory(_ words: [UInt32], read: ([UInt32]) throws -> [UInt32]) throws {
        guard running != false, current != nil, !words.allSatisfy({ $0 == 0 }) else { return }
        do {
            let directory = try RTOSDirectory(words)
            table = try directory.capture(tick: tick, current: current, count: taskCount, read: read)
        } catch let error as RTOSCaptureError {
            throw error
        } catch {
            // Optional directory errors should not hide a valid independent trace.
            tableError = error.localizedDescription
        }
    }

    public func csv() -> String {
        var lines = ["sequence,tick,tcb,name,priority,elapsed_ticks,tick_hz"]
        for event in events {
            let fields = [String(event.id), String(event.tick), hex(event.tcb), Self.quoted(event.name),
                          String(event.priority), event.elapsed.map { String($0) } ?? "",
                          hz.map { String($0) } ?? ""]
            lines.append(fields.joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }
}

public extension LabSession {
    func rtosSnapshot(includeStacks: Bool = false, includeRuntime: Bool = false,
                      includeQueues: Bool = false, includeSync: Bool = false,
                      includeDiagnosis: Bool = false, includeWatch: Bool = false,
                      includeTaskStates: Bool = false) throws -> RTOSSnapshot {
        guard !running else { throw LabFailure("请暂停仿真再读取调度快照。") }
        let map = try rtosSymbols.get()
        func value(_ address: UInt32?) throws -> UInt32? {
            try address.map { try readRAMWord($0) }
        }
        let pointer = try readRAMWord(map.current)
        let tick = try value(map.tick)
        let count = try value(map.count)
        let active = try value(map.running).map { $0 != 0 }
        var trace: [UInt32]?
        if let address = map.trace {
            func read(_ offset: Int, _ length: Int) throws -> [UInt32] {
                try readWords((0..<length).map { address + UInt32((offset + $0) * 4) })
            }
            let header = try read(0, 4)
            if header[3] == 1 { throw RTOSCaptureError.switching }
            let length = min(Int(header[2]), RTOSSymbols.capacity)
            trace = header + (try read(4, length * RTOSSymbols.recordWords))
        }
        var result = try RTOSSnapshot(tick: tick, current: pointer, count: count, running: active, words: trace)
        if includeWatch && hasTaskWatch {
            do { result.watch = try taskWatchSnapshot() }
            catch { result.watchError = error.localizedDescription }
        }
        result.probe = rtosProbe
        result.previousProbe = previousRTOSProbe
        result.automatic = map.directory == nil
        if map.directory == nil, let current = result.current {
            do {
                let info = try rtosDebug.get()
                let directory = try info.directory(current: current, read: readWords)
                try result.attachDirectory(directory, read: readWords)
                if let table = result.table {
                    if includeStacks {
                        result.pointers = (try? info.stackPointers(table, read: readWords)) ?? []
                    }
                    if includeQueues || (includeDiagnosis && !info.handles.isEmpty) {
                        do {
                            let layout = try info.queueLayout(directory: directory, read: readWords)
                            result.queues = try layout.capture(table, read: readWords, bytes: pausedRAM)
                            result.queues?.automatic = true
                        } catch { result.queueError = error.localizedDescription }
                    }
                }
            } catch let error as RTOSCaptureError { throw error }
            catch { result.tableError = error.localizedDescription }
        }
        if let address = map.directory, result.current != nil {
            let words = try readWords((0..<RTOSDirectory.wordCount).map { address + UInt32($0 * 4) })
            try result.attachDirectory(words, read: readWords)
            if includeQueues || includeDiagnosis, let base = map.queues, let table = result.table {
                do {
                    let data = try pausedRAM(base, count: RTOSQueueLayout.wordCount * 4)
                    let layout = try RTOSQueueLayout(RTOSQueueLayout.unpack(data), directory: words)
                    var report = try layout.capture(table, read: readWords, bytes: pausedRAM)
                    if let kinds = map.queueKinds {
                        report.applyKinds(try readWords((0..<8).map { kinds + UInt32($0 * 4) }))
                        if let demo = map.queueDemo { report.demoReady = try readRAMWord(demo) == 0 }
                    }
                    result.queues = report
                } catch let error as RTOSCaptureError {
                    throw error
                } catch {
                    result.queueError = error.localizedDescription
                }
            }
            if includeRuntime || includeTaskStates || includeStacks, let base = map.runtime, let table = result.table {
                do {
                    let addresses = (0..<RTOSRuntime.wordCount).map { base + UInt32($0 * 4) }
                    result.runtime = try RTOSRuntime.decode(readWords(addresses), directory: words,
                        table: table, session: rtosSessionID, work: try value(map.work), read: readWords)
                } catch let error as RTOSCaptureError {
                    throw error
                } catch {
                    result.runtimeError = error.localizedDescription
                }
            }
            if includeRuntime, let base = map.wakeEvents, let runtime = result.runtime {
                do {
                    let data = try pausedRAM(base, count: RTOSWakeStudy.wordCount * 4)
                    result.wakeStudy = try RTOSWakeStudy(RTOSQueueLayout.unpack(data), runtime: runtime)
                } catch {
                    result.wakeStudyError = error.localizedDescription
                }
            }
            if includeRuntime, let base = map.cpuEvents, let runtime = result.runtime {
                do {
                    let bytes = try pausedRAM(base, count: RTOSCPUWindow.wordCount * 4)
                    result.cpuWindow = try RTOSCPUWindow(RTOSQueueLayout.unpack(bytes), runtime: runtime)
                } catch {
                    result.cpuWindowError = error.localizedDescription
                }
            }
            if includeStacks, let stackBase = map.stacks, let table = result.table {
                do {
                    let metadata = try readWords((0..<RTOSStackLayout.wordCount).map { stackBase + UInt32($0 * 4) })
                    let layout = try RTOSStackLayout(metadata, directory: words)
                    let sp = try valuesFor("sysbus.cpu GetRegister 13", count: 1)[0]
                    result.stacks = try layout.capture(table, cpuSP: sp, depth: try value(map.depth), runtime: result.runtime,
                        readWord: readRAMWord, readData: pausedRAM)
                } catch {
                    result.stackError = error.localizedDescription
                }
            }
        }
        if includeSync || includeDiagnosis, let table = result.table {
            do {
                var report = try rtosDebug.get().synchronization(table, bytes: pausedRAM)
                if includeSync, let address = map.semaphores {
                    do {
                        let data = try pausedRAM(address, count: RTOSSemaphoreTrace.wordCount * 4)
                        let words = try RTOSQueueLayout.unpack(data)
                        if !words.allSatisfy({ $0 == 0 }) {
                            report.semaphoreTrace = try RTOSSemaphoreTrace(words, objects: report.objects, tasks: table.tasks)
                        }
                    } catch { report.semaphoreTraceError = error.localizedDescription }
                }
                if includeSync, let address = map.lockStudy {
                    do {
                        let data = try pausedRAM(address, count: RTOSLockStudy.wordCount * 4)
                        let words = try RTOSQueueLayout.unpack(data)
                        if !words.allSatisfy({ $0 == 0 }) {
                            report.lockStudy = try RTOSLockStudy(words, tasks: table.tasks)
                        }
                    } catch { report.lockStudyError = error.localizedDescription }
                }
                if includeSync, let address = map.signals {
                    do {
                        let data = try pausedRAM(address, count: RTOSSignalTrace.wordCount * 4)
                        let words = try RTOSQueueLayout.unpack(data)
                        if !words.allSatisfy({ $0 == 0 }) {
                            report.signalTrace = try RTOSSignalTrace(words, report: report)
                        }
                    } catch { report.signalTraceError = error.localizedDescription }
                }
                result.syncReport = report
            } catch { result.syncError = error.localizedDescription }
        }
        if includeDiagnosis {
            var heap: RTOSHeap?, heapError: String?
            var experiment: RTOSDiagnosis.Experiment?
            do {
                let info = try rtosDebug.get()
                experiment = try info.experiment(read: readWords)
                heap = try info.heap(read: readWords,bytes: pausedRAM)
            } catch { heapError = error.localizedDescription }
            let issues = [result.tableError,result.syncError,result.queueError].compactMap { $0 }
            result.diagnosis = RTOSDiagnosis(table: result.table,sync: result.syncReport,queues: result.queues,
                                             issues: issues,heap: heap,heapError: heapError,experiment: experiment,tick: tick)
        }
        if let report = result.diagnosis, result.current != nil {
            diagnosisHistory.record(report)
            result.history = diagnosisHistory
            result.lastScan = lastRTOSScan
        }
        if includeTaskStates {
            if let address = map.schedule {
                do {
                    let bytes = try pausedRAM(address, count: RTOSSchedule.wordCount * 4)
                    result.schedule = try RTOSSchedule(RTOSQueueLayout.unpack(bytes))
                } catch {
                    // 可选事件区写入中或损坏时，保留可独立验证的任务表和 FRT1 切入记录。
                    result.scheduleError = error.localizedDescription
                }
            }
            let generations = taskGenerations(result)
            taskStateHistory.observe(pause: pauseSequence, tick: result.tick, table: result.table,
                                     generations: generations)
            result.taskStates = taskStateHistory
        }
        return result
    }
}

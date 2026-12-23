import Foundation

// MARK: - Phase 14 · v0.42.1 IndustrialEdge-F407-Pro FreeRTOS 多任务调度与诊断

/// 任务职责映射（采集、控制、存储、通信、监控）。
public enum IndustrialEdgeTaskRole: String, CaseIterable, Codable, Equatable, Identifiable, Sendable {
    case acquisition = "acquisition"
    case control = "control"
    case storage = "storage"
    case communication = "communication"
    case monitor = "monitor"

    public var id: Self { self }

    public var title: String {
        switch self {
        case .acquisition: return "采集"
        case .control: return "控制"
        case .storage: return "存储"
        case .communication: return "通信"
        case .monitor: return "监控"
        }
    }
}

/// 队列满载策略（防止慢消费者通过无界阻塞拖住高优先级关键任务）。
public enum IndustrialEdgeQueueOverflowPolicy: String, Codable, Equatable, Sendable {
    case dropOldest = "drop_oldest"
    case dropNewest = "drop_newest"
    case blockWithTimeout = "block_with_timeout"
}

/// 单个 FreeRTOS 任务的约定规格。
public struct IndustrialEdgeTaskSpec: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let role: IndustrialEdgeTaskRole
    public let priority: Int
    public let stackWords: Int
    public let periodMS: Int64
    public let deadlineMS: Int64
    public let maxAllowedSilenceMS: Int64
    public let boundQueueIDs: [String]
    public let isCritical: Bool

    public init(
        id: String,
        name: String,
        role: IndustrialEdgeTaskRole,
        priority: Int,
        stackWords: Int,
        periodMS: Int64,
        deadlineMS: Int64,
        maxAllowedSilenceMS: Int64,
        boundQueueIDs: [String] = [],
        isCritical: Bool = false
    ) {
        self.id = id
        self.name = name
        self.role = role
        self.priority = priority
        self.stackWords = stackWords
        self.periodMS = periodMS
        self.deadlineMS = deadlineMS
        self.maxAllowedSilenceMS = maxAllowedSilenceMS
        self.boundQueueIDs = boundQueueIDs
        self.isCritical = isCritical
    }
}

/// 任务间队列绑定规格。
public struct IndustrialEdgeQueueSpec: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let capacity: Int
    public let itemBytes: Int
    public let producerTaskIDs: [String]
    public let consumerTaskIDs: [String]
    public let overflowPolicy: IndustrialEdgeQueueOverflowPolicy

    public init(
        id: String,
        name: String,
        capacity: Int,
        itemBytes: Int,
        producerTaskIDs: [String],
        consumerTaskIDs: [String],
        overflowPolicy: IndustrialEdgeQueueOverflowPolicy = .dropOldest
    ) {
        self.id = id
        self.name = name
        self.capacity = max(1, capacity)
        self.itemBytes = max(1, itemBytes)
        self.producerTaskIDs = producerTaskIDs
        self.consumerTaskIDs = consumerTaskIDs
        self.overflowPolicy = overflowPolicy
    }
}

/// 多任务运行事件类型。
public enum IndustrialEdgeTaskEventKind: String, Codable, Equatable, Sendable {
    case created = "created"
    case executed = "executed"
    case heartbeat = "heartbeat"
    case blocked = "blocked"
    case woken = "woken"
    case deadlineMiss = "deadline_miss"
    case timeout = "timeout"
    case queueEnqueued = "queue_enqueued"
    case queueDequeued = "queue_dequeued"
    case queueDropped = "queue_dropped"
}

/// 单条多任务追踪事件。
public struct IndustrialEdgeTaskEvent: Codable, Equatable, Sendable {
    public let timeMS: Int64
    public let taskID: String
    public let kind: IndustrialEdgeTaskEventKind
    public let queueID: String?
    public let durationMS: Int64?
    public let detail: String

    public init(
        timeMS: Int64,
        taskID: String,
        kind: IndustrialEdgeTaskEventKind,
        queueID: String? = nil,
        durationMS: Int64? = nil,
        detail: String = ""
    ) {
        self.timeMS = timeMS
        self.taskID = taskID
        self.kind = kind
        self.queueID = queueID
        self.durationMS = durationMS
        self.detail = detail
    }
}

/// 单任务运行时评估汇总。
public struct IndustrialEdgeTaskRuntimeStatus: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let role: IndustrialEdgeTaskRole
    public let isCritical: Bool
    public let created: Bool
    public let runCount: Int
    public let heartbeatCount: Int
    public let blockedCount: Int
    public let wokenCount: Int
    public let deadlineMissCount: Int
    public let maxResponseMS: Int64
    public let lastRunTimeMS: Int64?
    public let lastHeartbeatMS: Int64?
    public let maxSilenceMS: Int64
    public let neverRan: Bool
    public let timedOut: Bool
}

/// 单队列运行时评估汇总。
public struct IndustrialEdgeQueueRuntimeStatus: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let capacity: Int
    public let currentDepth: Int
    public let peakDepth: Int
    public let enqueuedCount: Int
    public let dequeuedCount: Int
    public let droppedCount: Int
    public let isBacklogged: Bool
}

/// 多任务诊断告警类别。
public enum IndustrialEdgeRTOSDiagnosticKind: String, Codable, Equatable, Sendable {
    case taskNeverRan = "task_never_ran"
    case taskTimeout = "task_timeout"
    case deadlineMissed = "deadline_missed"
    case queueBacklog = "queue_backlog"
    case criticalTaskBlocked = "critical_task_blocked"
    case missingQueueBinding = "missing_queue_binding"
}

public struct IndustrialEdgeRTOSDiagnostic: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let kind: IndustrialEdgeRTOSDiagnosticKind
    public let targetID: String
    public let message: String
}

/// 多任务分析与验收报告。
public struct IndustrialEdgeRTOSReport: Codable, Equatable, Sendable {
    public let scenarioName: String
    public let windowEndMS: Int64
    public let passed: Bool
    public let criticalTasksHealthy: Bool
    public let taskStatuses: [IndustrialEdgeTaskRuntimeStatus]
    public let queueStatuses: [IndustrialEdgeQueueRuntimeStatus]
    public let diagnostics: [IndustrialEdgeRTOSDiagnostic]
    public let eventCount: Int
}

// MARK: - 默认 IndustrialEdge-F407-Pro 五任务与三队列拓扑

public enum IndustrialEdgeRTOSTopology {
    public static let defaultTasks: [IndustrialEdgeTaskSpec] = [
        IndustrialEdgeTaskSpec(
            id: "task-control",
            name: "Task_Control",
            role: .control,
            priority: 5,
            stackWords: 512,
            periodMS: 10,
            deadlineMS: 8,
            maxAllowedSilenceMS: 25,
            boundQueueIDs: ["q-sensor"],
            isCritical: true
        ),
        IndustrialEdgeTaskSpec(
            id: "task-acquire",
            name: "Task_Acquire",
            role: .acquisition,
            priority: 4,
            stackWords: 512,
            periodMS: 20,
            deadlineMS: 15,
            maxAllowedSilenceMS: 50,
            boundQueueIDs: ["q-sensor", "q-storage", "q-telemetry"],
            isCritical: true
        ),
        IndustrialEdgeTaskSpec(
            id: "task-monitor",
            name: "Task_Monitor",
            role: .monitor,
            priority: 3,
            stackWords: 384,
            periodMS: 50,
            deadlineMS: 40,
            maxAllowedSilenceMS: 120,
            boundQueueIDs: [],
            isCritical: false
        ),
        IndustrialEdgeTaskSpec(
            id: "task-comm",
            name: "Task_Comm",
            role: .communication,
            priority: 2,
            stackWords: 1024,
            periodMS: 20,
            deadlineMS: 18,
            maxAllowedSilenceMS: 60,
            boundQueueIDs: ["q-telemetry"],
            isCritical: false
        ),
        IndustrialEdgeTaskSpec(
            id: "task-storage",
            name: "Task_Storage",
            role: .storage,
            priority: 1,
            stackWords: 1024,
            periodMS: 20,
            deadlineMS: 18,
            maxAllowedSilenceMS: 60,
            boundQueueIDs: ["q-storage"],
            isCritical: false
        )
    ]

    public static let defaultQueues: [IndustrialEdgeQueueSpec] = [
        IndustrialEdgeQueueSpec(
            id: "q-sensor",
            name: "Q_Sensor",
            capacity: 8,
            itemBytes: 32,
            producerTaskIDs: ["task-acquire"],
            consumerTaskIDs: ["task-control"],
            overflowPolicy: .dropOldest
        ),
        IndustrialEdgeQueueSpec(
            id: "q-storage",
            name: "Q_Storage",
            capacity: 6,
            itemBytes: 64,
            producerTaskIDs: ["task-acquire"],
            consumerTaskIDs: ["task-storage"],
            overflowPolicy: .dropOldest
        ),
        IndustrialEdgeQueueSpec(
            id: "q-telemetry",
            name: "Q_Telemetry",
            capacity: 6,
            itemBytes: 48,
            producerTaskIDs: ["task-acquire"],
            consumerTaskIDs: ["task-comm"],
            overflowPolicy: .dropOldest
        )
    ]
}

// MARK: - 分析器（严格拦截任务存在但从未运行、超时、超期与慢消费者积压）

public enum IndustrialEdgeRTOSMonitor {
    public static func evaluate(
        scenarioName: String,
        tasks: [IndustrialEdgeTaskSpec] = IndustrialEdgeRTOSTopology.defaultTasks,
        queues: [IndustrialEdgeQueueSpec] = IndustrialEdgeRTOSTopology.defaultQueues,
        events: [IndustrialEdgeTaskEvent],
        windowEndMS: Int64
    ) -> IndustrialEdgeRTOSReport {
        let sorted = events.sorted { $0.timeMS < $1.timeMS }
        let queueIDs = Set(queues.map(\.id))

        var diagnostics: [IndustrialEdgeRTOSDiagnostic] = []

        // 1. 校验任务绑定队列是否存在
        for task in tasks {
            for qid in task.boundQueueIDs where !queueIDs.contains(qid) {
                diagnostics.append(IndustrialEdgeRTOSDiagnostic(
                    id: "bind-\(task.id)-\(qid)",
                    kind: .missingQueueBinding,
                    targetID: task.id,
                    message: "任务 \(task.name) 绑定的队列 \(qid) 未定义。"
                ))
            }
        }

        // 2. 逐任务统计执行、心跳、阻塞、唤醒、超期与沉默超时
        var taskStatuses: [IndustrialEdgeTaskRuntimeStatus] = []
        var criticalHealthy = true

        for task in tasks {
            let taskEvents = sorted.filter { $0.taskID == task.id }
            let created = taskEvents.contains { $0.kind == .created }
            var runCount = 0
            var heartbeatCount = 0
            var blockedCount = 0
            var wokenCount = 0
            var deadlineMissCount = 0
            var maxResponse: Int64 = 0
            var lastRun: Int64?
            var lastHeartbeat: Int64?
            var maxSilence: Int64 = 0
            var prevActivity: Int64 = 0
            var explicitTimeout = false

            for ev in taskEvents {
                switch ev.kind {
                case .created:
                    prevActivity = ev.timeMS
                case .executed:
                    runCount += 1
                    let gap = ev.timeMS - prevActivity
                    if gap > maxSilence { maxSilence = gap }
                    prevActivity = ev.timeMS
                    lastRun = ev.timeMS
                    if let d = ev.durationMS {
                        if d > maxResponse { maxResponse = d }
                        if d > task.deadlineMS { deadlineMissCount += 1 }
                    }
                case .heartbeat:
                    heartbeatCount += 1
                    lastHeartbeat = ev.timeMS
                case .blocked:
                    blockedCount += 1
                case .woken:
                    wokenCount += 1
                case .deadlineMiss:
                    deadlineMissCount += 1
                case .timeout:
                    explicitTimeout = true
                default:
                    break
                }
            }

            let tailGap = max(0, windowEndMS - prevActivity)
            if tailGap > maxSilence { maxSilence = tailGap }

            let neverRan = (runCount == 0)
            let timedOut = explicitTimeout || (!neverRan && maxSilence > task.maxAllowedSilenceMS)

            if neverRan {
                diagnostics.append(IndustrialEdgeRTOSDiagnostic(
                    id: "never-\(task.id)",
                    kind: .taskNeverRan,
                    targetID: task.id,
                    message: "任务 \(task.name)（\(task.role.title)）已声明或创建，但窗口内从未运行，禁止判为通过。"
                ))
            }
            if timedOut {
                diagnostics.append(IndustrialEdgeRTOSDiagnostic(
                    id: "timeout-\(task.id)",
                    kind: .taskTimeout,
                    targetID: task.id,
                    message: "任务 \(task.name) 沉默时长 \(maxSilence) ms 超过允许上限 \(task.maxAllowedSilenceMS) ms。"
                ))
            }
            if deadlineMissCount > 0 {
                diagnostics.append(IndustrialEdgeRTOSDiagnostic(
                    id: "deadline-\(task.id)",
                    kind: .deadlineMissed,
                    targetID: task.id,
                    message: "任务 \(task.name) 发生 \(deadlineMissCount) 次截止时间超期（约定 <= \(task.deadlineMS) ms）。"
                ))
            }
            if task.isCritical && (neverRan || timedOut || deadlineMissCount > 0) {
                criticalHealthy = false
                diagnostics.append(IndustrialEdgeRTOSDiagnostic(
                    id: "crit-\(task.id)",
                    kind: .criticalTaskBlocked,
                    targetID: task.id,
                    message: "关键任务 \(task.name) 受到阻塞链或异常拖累。"
                ))
            }

            taskStatuses.append(IndustrialEdgeTaskRuntimeStatus(
                id: task.id,
                name: task.name,
                role: task.role,
                isCritical: task.isCritical,
                created: created,
                runCount: runCount,
                heartbeatCount: heartbeatCount,
                blockedCount: blockedCount,
                wokenCount: wokenCount,
                deadlineMissCount: deadlineMissCount,
                maxResponseMS: maxResponse,
                lastRunTimeMS: lastRun,
                lastHeartbeatMS: lastHeartbeat,
                maxSilenceMS: maxSilence,
                neverRan: neverRan,
                timedOut: timedOut
            ))
        }

        // 3. 逐队列统计深度、峰值、丢弃与积压诊断
        var queueStatuses: [IndustrialEdgeQueueRuntimeStatus] = []
        for q in queues {
            var depth = 0
            var peak = 0
            var enq = 0
            var deq = 0
            var drop = 0
            for ev in sorted where ev.queueID == q.id {
                switch ev.kind {
                case .queueEnqueued:
                    enq += 1
                    depth = min(q.capacity, depth + 1)
                    if depth > peak { peak = depth }
                case .queueDequeued:
                    deq += 1
                    depth = max(0, depth - 1)
                case .queueDropped:
                    drop += 1
                default:
                    break
                }
            }
            let backlogged = (depth >= max(1, (q.capacity * 3) / 4)) || drop > 0
            if backlogged {
                diagnostics.append(IndustrialEdgeRTOSDiagnostic(
                    id: "qbacklog-\(q.id)",
                    kind: .queueBacklog,
                    targetID: q.id,
                    message: "队列 \(q.name) 出现积压（当前 \(depth)/\(q.capacity)，峰值 \(peak)，丢弃 \(drop) 条）。"
                ))
            }
            queueStatuses.append(IndustrialEdgeQueueRuntimeStatus(
                id: q.id,
                name: q.name,
                capacity: q.capacity,
                currentDepth: depth,
                peakDepth: peak,
                enqueuedCount: enq,
                dequeuedCount: deq,
                droppedCount: drop,
                isBacklogged: backlogged
            ))
        }

        let passed = diagnostics.isEmpty
        return IndustrialEdgeRTOSReport(
            scenarioName: scenarioName,
            windowEndMS: windowEndMS,
            passed: passed,
            criticalTasksHealthy: criticalHealthy,
            taskStatuses: taskStatuses,
            queueStatuses: queueStatuses,
            diagnostics: diagnostics,
            eventCount: sorted.count
        )
    }
}

// MARK: - 确定性多任务负载与异常注入场景（稳定负载 / 冻结慢消费者 / 任务超时）

public enum IndustrialEdgeRTOSScenario: Equatable, Sendable {
    case nominal
    case frozenConsumer(taskID: String, queueID: String)
    case taskTimeout(taskID: String, stallAfterMS: Int64)
}

public enum IndustrialEdgeRTOSScenarioRunner {
    public static func run(
        scenario: IndustrialEdgeRTOSScenario,
        durationMS: Int64 = 200,
        tasks: [IndustrialEdgeTaskSpec] = IndustrialEdgeRTOSTopology.defaultTasks,
        queues: [IndustrialEdgeQueueSpec] = IndustrialEdgeRTOSTopology.defaultQueues
    ) -> IndustrialEdgeRTOSReport {
        var events: [IndustrialEdgeTaskEvent] = []
        var qDepth: [String: Int] = Dictionary(uniqueKeysWithValues: queues.map { ($0.id, 0) })
        let qCap: [String: Int] = Dictionary(uniqueKeysWithValues: queues.map { ($0.id, $0.capacity) })

        for task in tasks {
            events.append(IndustrialEdgeTaskEvent(timeMS: 0, taskID: task.id, kind: .created, detail: task.role.title))
        }

        func enqueue(_ qid: String, by producer: String, at t: Int64) {
            let cap = qCap[qid] ?? 1
            let cur = qDepth[qid] ?? 0
            if cur >= cap {
                events.append(IndustrialEdgeTaskEvent(timeMS: t, taskID: producer, kind: .queueDropped, queueID: qid, detail: "队列已满，按非阻塞策略丢弃旧样本"))
            } else {
                qDepth[qid] = cur + 1
                events.append(IndustrialEdgeTaskEvent(timeMS: t, taskID: producer, kind: .queueEnqueued, queueID: qid))
            }
        }

        func dequeue(_ qid: String, by consumer: String, at t: Int64) {
            let cur = qDepth[qid] ?? 0
            if cur > 0 {
                qDepth[qid] = cur - 1
                events.append(IndustrialEdgeTaskEvent(timeMS: t, taskID: consumer, kind: .queueDequeued, queueID: qid))
            }
        }

        var t: Int64 = 0
        while t <= durationMS {
            for task in tasks where t > 0 && t % task.periodMS == 0 {
                if case let .frozenConsumer(frozenID, _) = scenario, task.id == frozenID {
                    events.append(IndustrialEdgeTaskEvent(timeMS: t, taskID: task.id, kind: .blocked, detail: "消费者被冻结"))
                    continue
                }
                if case let .taskTimeout(timeoutID, stallAfter) = scenario, task.id == timeoutID, t >= stallAfter {
                    continue
                }

                events.append(IndustrialEdgeTaskEvent(timeMS: t, taskID: task.id, kind: .woken))
                let execDuration: Int64 = task.isCritical ? 2 : 5
                events.append(IndustrialEdgeTaskEvent(timeMS: t, taskID: task.id, kind: .executed, durationMS: execDuration))
                events.append(IndustrialEdgeTaskEvent(timeMS: t, taskID: task.id, kind: .heartbeat))

                switch task.role {
                case .acquisition:
                    enqueue("q-sensor", by: task.id, at: t)
                    enqueue("q-storage", by: task.id, at: t)
                    enqueue("q-telemetry", by: task.id, at: t)
                case .control:
                    dequeue("q-sensor", by: task.id, at: t)
                case .storage:
                    dequeue("q-storage", by: task.id, at: t)
                case .communication:
                    dequeue("q-telemetry", by: task.id, at: t)
                case .monitor:
                    break
                }
            }
            t += 10
        }

        let name: String
        switch scenario {
        case .nominal: name = "稳定负载"
        case let .frozenConsumer(taskID, _): name = "冻结慢消费者 (\(taskID))"
        case let .taskTimeout(taskID, _): name = "任务超时 (\(taskID))"
        }

        return IndustrialEdgeRTOSMonitor.evaluate(
            scenarioName: name,
            tasks: tasks,
            queues: queues,
            events: events,
            windowEndMS: durationMS
        )
    }
}

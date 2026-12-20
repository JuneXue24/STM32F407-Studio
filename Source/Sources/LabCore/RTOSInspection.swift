import Foundation

/// Static prerequisites only. No LabSession is created by inspection.
public struct RTOSInspection: Sendable {
    public struct Item: Identifiable, Sendable {
        public let name: String
        public let status: String
        public let detail: String
        public let found: Bool
        public var id: String { name }
    }
    public let file: String
    public let summary: String
    public let guidance: String
    public let items: [Item]

    public init(_ firmware: Firmware) {
        file = firmware.url.lastPathComponent
        let map: RTOSSymbols
        do {
            map = try RTOSSymbols(DebugWatch.ramObjects(firmware,sizes: RTOSSymbols.sizes))
        } catch {
            summary = "无法定位单核 FreeRTOS 当前任务"
            guidance = "普通裸机程序可继续使用其他仿真功能。FreeRTOS 工程请保留 ELF 符号表与 tasks.c 的内核对象，完整重编后重新导入。"
            items = [Item(name: "内核符号",status: "未确认",detail: error.localizedDescription,found: false)]
            return
        }
        let debug = Result { try RTOSDebugInfo(firmware) }
        let info = try? debug.get()
        let layout = debug.flatMap { metadata in Result { try metadata.automaticLayout() } }
        let automatic = (try? layout.get()) != nil
        let registered = map.directory != nil
        let tasks = registered || automatic
        let tcb = try? info?.record("tskTaskControlBlock")
        var rows: [Item] = []
        func add(_ name: String, _ found: Bool, _ status: String, _ detail: String) {
            rows.append(Item(name: name,status: status,detail: detail,found: found))
        }
        var symbols = ["pxCurrentTCB " + hex(map.current)]
        if map.tick != nil { symbols.append("xTickCount") }
        if map.count != nil { symbols.append("uxCurrentNumberOfTasks") }
        if map.running != nil { symbols.append("xSchedulerRunning") }
        add("内核符号",true,"已定位",symbols.joined(separator: " · "))
        if registered {
            summary = "已识别 Studio 任务目录"
            add("任务管理器",true,"StudioTasks","载入后校验目录内容和任务状态。")
        } else if automatic {
            summary = "已识别内核任务布局"
            add("任务管理器",true,"自动识别","TCB、就绪和延时链表布局可解析。暂停时还会检查实际节点。")
        } else {
            summary = "可按任务地址采样，缺少可用任务目录"
            let detail: String
            if case .failure(let error) = layout { detail = error.localizedDescription }
            else { detail = "请保留内核调试类型。" }
            add("任务管理器",false,"未确认",detail)
        }
        let stack = registered ? map.stacks != nil :
            (automatic && tcb?.offsets["pxStack"] != nil && tcb?.offsets["pxTopOfStack"] != nil)
        add("任务栈",stack,stack ? (registered ? "已登记" : "保存的 SP") : "未确认",
            registered ? "栈高水位需要 studioStacks 及创建时登记的长度。" : "普通固件需要 pxStack、pxTopOfStack。保存的 SP 不能表示历史最少余量。")
        let runtime = registered && map.runtime != nil
        add("CPU 统计",true,runtime ? "内核计数" : "手动采样",
            runtime ? "识别到 studioRuntime，需等任务切换完成记账。" :
                (map.idle == nil ? "没有空闲任务句柄，仅显示各地址样本占比。" : "识别到空闲任务句柄，可估算非空闲样本占比。"))
        add("切换时间轴",true,map.trace == nil ? "PendSV 追踪与采样" : "切入记录",
            map.trace == nil ? "暂停后可监听 PendSV 中的 pxCurrentTCB 写入，也可手动采样。" : "识别到 studioRTOS，运行后读取最近的切入记录。")
        let queues = info?.handles.count ?? 0
        let queue = registered ? map.queues != nil :
            (automatic && queues > 0 && (try? info?.record("QueueDefinition")) != nil)
        add("消息队列",queue,queue ? (registered ? "已登记" : "\(queues) 个候选") : "未确认",
            registered ? "跟踪收发历史需要 studioQueues。" : "需保留全局 QueueHandle_t 和 queue.c 的调试类型，实际队列要在运行中创建。")
        let sem = info?.semaphoreHandles.count ?? 0
        let events = info?.eventHandles.count ?? 0
        let notifications = (tcb?.lengths["ucNotifyState"] ?? 0) > 0 && tcb?.lengths["ulNotifiedValue"] == tcb?.lengths["ucNotifyState"]
        let sync = tasks && tcb != nil && (sem+events > 0 || notifications)
        add("同步与通知",sync,sync ? "候选信息" : "未确认",
            "信号量与锁句柄 \(sem) · 事件组句柄 \(events) · 通知数组\(notifications ? "已识别" : "未识别")。")
        let generation = runtime || tcb?.offsets["uxTCBNumber"] != nil || map.queues != nil
        add("内核对象代次", generation, generation ? "有候选来源" : "仅当前快照",
            "固件 \(firmware.sha256.prefix(12)) · 任务需 StudioRuntime 或有效 uxTCBNumber，教学队列需创建序号。不能根据地址推断创建代次。")
        let required = ["ucHeap","xStart","pxEnd","xFreeBytesRemaining","xMinimumEverFreeBytesRemaining"]
        let heap = required.allSatisfy { info?.object($0) != nil } && (try? info?.record("A_BLOCK_LINK")) != nil
        add("堆块诊断",heap,heap ? "heap_4 候选" : "未确认","需要单区 heap_4 及调试类型。暂停时还会校验空闲链表和计数。")
        guidance = tasks ? "载入并推进 25 ms，等待调度器启动后查看。这里仅检查文件中的符号和布局，实际数据以暂停快照为准。"
            : "Keil 工程请勾选 Options for Target → Output → Debug Information，保留 tasks.c 的局部符号并完整重编。也可直接载入，在 CPU 统计或时间轴按地址采样。"
        items = rows
    }

    public var text: String {
        ([file,summary,guidance] + items.map { "\($0.name) · \($0.status)  \($0.detail)" }).joined(separator: "\n")
    }
}

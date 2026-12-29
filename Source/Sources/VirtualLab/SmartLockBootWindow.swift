import LabCore
import SwiftUI

/// Inspect snapshots from the single F401 bench. Never start an observer or poll the target here.
struct SmartLockBootWindow: View {
    typealias Section = SmartLockBootHistory.Section
    @ObservedObject var model: LabModel
    @ObservedObject var bench: SmartLockBench
    @Environment(\.openWindow) private var openWindow
    @StudioState private var section = Section.samples
    @StudioState private var locatingSamples = false
    @StudioState private var browsing = false
    @StudioState private var changedOnly = false

    var body: some View {
        SmartLockTool(model: model, bench: bench, title: "启动对照", canRun: bench.image != nil) {
            Menu("关联窗口") {
                Button("存储") { openWindow(id: "smartlock-storage") }
                Button("MG200 指纹") { openWindow(id: "smartlock-mg200") }
                Button("MFRC522 读卡") { openWindow(id: "smartlock-rc522") }
                Button("触摸键盘") { openWindow(id: "smartlock-keypad") }
                Button("输入时间轴") { openWindow(id: "smartlock-sequence") }
                Button("GPIO 复用") { openWindow(id: "smartlock-mux") }
                Button("语音观察") { openWindow(id: "smartlock-voice") }
                Button("FreeRTOS 观察") { openWindow(id: "smartlock-tasks") }
            }.fixedSize()
        } content: {
            if bench.image != nil {
                nextBoot
            } else {
                Text("从关联窗口载入合成自检，或从 F401 固件菜单打开教学固件。")
            }
            if let current = bench.boots.latest {
                report(current)
            } else {
                Text("尚无采样。每次冷启动都会重新执行固件。")
            }
        }
        .sheet(isPresented: $locatingSamples) {
            SmartLockSampleBrowser(bench: bench)
        }
        .sheet(isPresented: $browsing) {
            SmartLockBootArchive(bench: bench)
        }
    }

    private var nextBoot: some View {
        let plan = bench.bootPlan
        return DisclosureGroup("下次冷启动 · 初始 \(plan.milliseconds) ms") {
            VStack(alignment: .leading, spacing: 6) {
                Text("EEPROM · " + plan.eeprom.title)
                Text("W25Q · " + plan.nor.title)
                if plan.cutEEPROMPower { Text("本次结束时模拟 EEPROM 掉电一次") }
                Text("MG200 · " + plan.finger.title)
                Text("MFRC522 · " + plan.reader.title + (plan.key1 ? " · 模拟读卡按键" : ""))
                Text("触摸键盘 · " + plan.keypad.title)
                Text("NV400F · " + plan.voice.title)
                if plan.manualPC4 { Text("启动后手动拉高 PC4 · 追加 50 ms") }
                if plan.pulse { Text("PA0 脉冲 · 追加 20 ms") }
                if plan.key1 { Text("PC13 高，PA0 高 50 ms，释放 350 ms") }
                if bench.probe == nil {
                    Toggle("只读观测内部输出与复用", isOn: $bench.observeIO)
                    Toggle("只读观测函数入口", isOn: $bench.observeTasks)
                        .disabled(bench.image?.taskEntries.isEmpty != false)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func report(_ current: SmartLockBootHistory.Record) -> some View {
        let history = bench.boots
        let reference = history.reference?.number == current.number ? nil : history.reference
        SmartLockReportHeader(bench: bench, number: current.number)
        if !current.hasIssue { Text(current.status).textSelection(.enabled) }
        if let reference {
            let changes = current.plan.changes(from: reference.plan)
            if reference.hasIssue {
                Text("基准 #\(reference.number) 有异常或告警 · " + reference.status).foregroundStyle(.orange)
            }
            if !changes.isEmpty {
                Text("相对 #\(reference.number) 的启动参数变化 · " + changes.joined(separator: "、"))
            }
        } else {
            Text("下一次有采样的冷启动可与本次对照。")
        }
        Button("浏览启动历史…") { browsing = true }
        Text("保留最近 12 份采样摘要及固定基准。载入固件清空。不保存镜像字节和文件路径。")
            .font(.caption).foregroundStyle(.secondary)
        HStack {
            Picker("观测组", selection: $section) {
                ForEach(Section.allCases, id: \.self) { group in
                    Text(group.rawValue).tag(group)
                }
            }
            if reference != nil { Toggle("仅显示变化", isOn: $changedOnly) }
        }
        SmartLockComparisonGrid(reference: reference, current: current, section: section,
                                changesOnly: changedOnly && reference != nil)
        if section == .samples, let run = bench.result {
            samples(run)
        } else if section == .parameters {
            Text("此处仅列出启动时提交的参数。实际注入、模型反馈和 CPU 采样请分别查看对应观测组。")
        } else if section == .storage {
            Text("计数来自该次冷启动的模拟设备。字节级变化请在存储窗口设置对照。")
        } else if section == .output {
            Text("内部计数覆盖整次启动，末态只表示最后一刻的配置。未接入外设执行器。")
        } else if section == .entries {
            Text("仅含已观测函数的首次入口，未命中限于本次采样窗口。")
        } else if section == .voice {
            Text("PC5 命令来自波形解码，PC4 反馈来自模型。无音频输出。")
        }
    }

    @ViewBuilder
    private func samples(_ run: SmartLockRun) -> some View {
        Divider()
        HStack {
            Text("本次采样点 · 与 F401 工作台联动").font(.headline)
            Spacer()
            Button("查找采样…") { locatingSamples = true }.disabled(run.samples.isEmpty || bench.busy)
        }
        if let i = run.samples.firstIndex(where: { (3...6).contains($0.exception) }) {
            Button("定位首个处理器故障采样点") { bench.index = i }
        }
        ForEach(run.samples.indices, id: \.self) { i in
            let row = run.samples[i]
            Button {
                bench.index = i
            } label: {
                HStack {
                    Image(systemName: bench.index == i ? "checkmark.circle.fill" : "circle")
                    Text(row.summary).multilineTextAlignment(.leading).monospacedDigit()
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(bench.index == i ? "当前采样" : "未选择")
        }
        Text("采样点只表示暂停时的状态，不能推断两次采样间的变化。")
            .font(.caption).foregroundStyle(.secondary)
    }
}

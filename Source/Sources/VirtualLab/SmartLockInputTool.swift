import AppKit
import LabCore
import SwiftUI
import UniformTypeIdentifiers

/// Configuration is shared with the firmware menu. Only a completed run supplies observations.
struct SmartLockInputTool<Options: View, Readout: View>: View {
    @ObservedObject var model: LabModel
    @ObservedObject var bench: SmartLockBench
    let title: String
    let probe: SmartLockBench.Probe
    let section: SmartLockBootHistory.Section
    let pending: String
    @ViewBuilder let options: Options
    @ViewBuilder let readout: Readout

    private var ready: Bool {
        bench.image != nil && (bench.probe == nil || bench.probe == probe)
    }

    var body: some View {
        SmartLockTool(model: model, bench: bench, title: title, canRun: ready) {
            Button("载入自检") { bench.open(probe) }
        } content: {
            switch probe {
            case .mg200: PracticeModuleMenu(bench: bench, module: .finger)
            case .rc522: PracticeModuleMenu(bench: bench, module: .reader)
            case .keypad: PracticeModuleMenu(bench: bench, module: .keyboard)
            default: EmptyView()
            }
            if ready {
                Text("下次冷启动 · " + pending).font(.headline)
                options
                if let prior = bench.boots.latest?.plan {
                    switch section {
                    case .finger:
                        if prior.finger != bench.fingerprint {
                            Button("恢复指纹预设 · " + prior.finger.title) { bench.fingerprint = prior.finger }
                        }
                    case .reader:
                        if prior.reader != bench.reader || prior.key1 != bench.key1 {
                            Button("恢复读卡预设及按键") {
                                bench.reader = prior.reader
                                bench.key1 = prior.key1
                            }.disabled(prior.key1 && (bench.pulse || bench.cutEEPROMPower))
                            if prior.key1 && (bench.pulse || bench.cutEEPROMPower) {
                                Text("请先取消 PA0 脉冲或掉电设置，再恢复读卡按键。")
                            }
                        }
                    case .keypad:
                        if prior.keypad != bench.keypad {
                            Button("恢复键盘预设 · " + prior.keypad.title) { bench.keypad = prior.keypad }
                        }
                    default: EmptyView()
                    }
                }
                Text("预设在下次冷启动生效。手动练习只在提示时接受输入。仅使用隔离教学数据。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("请载入本窗口的合成自检，或在 F401 固件菜单打开教学固件。载入自检会重置预设。")
            }
            Divider()
            if bench.result != nil {
                SmartLockBootComparison(bench: bench, section: section)
                Text("上次冷启动 · 实际采样").font(.headline)
                readout
            } else {
                Text("暂无采样记录").foregroundStyle(.secondary)
            }
        }
    }
}

struct SmartLockEventList: View {
    let lines: [String]

    var body: some View {
        if lines.isEmpty {
            Text("未记录到事件").foregroundStyle(.secondary)
        } else {
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(lines.indices, id: \.self) { index in
                    Text(lines[index]).font(.system(.callout, design: .monospaced))
                }
            }.textSelection(.enabled)
        }
    }
}

/// Export only built-in synthetic probes. Keep arbitrary firmware traffic out of these files.
struct SmartLockProbeCSV: View {
    let name: String
    let data: () -> Data

    var body: some View {
        Button("导出自检事件 CSV…") {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "SmartLock-" + name + ".csv"
            panel.allowedContentTypes = [.commaSeparatedText]
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do { try data().write(to: url, options: .atomic) }
            catch { NSAlert(error: error).runModal() }
        }
    }
}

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
            if ready {
                Text("下次冷启动 · " + pending).font(.headline)
                options
                Text("更改预设只影响下一次冷启动，运行中不可输入。仅使用隔离教学数据。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("请载入本窗口的合成自检，或在 F401 固件菜单打开教学固件。载入自检会重置预设。")
            }
            Divider()
            Text("上次冷启动 · 实际采样").font(.headline)
            if bench.result != nil {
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

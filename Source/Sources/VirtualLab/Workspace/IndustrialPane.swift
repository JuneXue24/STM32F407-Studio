import AppKit
import LabCore
import SwiftUI

struct IndustrialPane: View {
    @ObservedObject var model: LabModel
    @StudioState private var fault = IndustrialFault.imbalance

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text("使用独立的信盈达 F407 示例机架，依次检查稳态、故障响应和恢复。不会更改当前工程。")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("注入故障", selection: $fault) {
                    ForEach(IndustrialFault.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                HStack {
                    Button("运行选中项") { run([fault]) }
                    Button("运行全部故障") { run(IndustrialFault.allCases) }
                }
                if model.available { Text("请先停止主工作台仿真。").font(.caption) }
                if !model.industrialReport.isEmpty {
                    Text(model.industrialReport).font(.caption.monospaced()).textSelection(.enabled)
                }
            }.padding(6)
        } label: {
            Label("工业故障注入", systemImage: "exclamationmark.triangle")
        }.disabled(model.busy || model.available)
    }

    private func run(_ faults: [IndustrialFault]) {
        guard let install = model.install else { model.report(LabFailure("请先选择 Renode。")); return }
        guard let url = Bundle.main.url(forResource: "board-fixture", withExtension: "elf"),
              let template = Bundle.main.url(forResource: "joint-motor-telemetry", withExtension: "json", subdirectory: "Modules")
        else { model.report(LabFailure("请使用包含固件和机架资源的应用包。")); return }
        model.busy = true
        model.industrialReport = "正在启动实验…"
        Task {
            defer { model.busy = false }
            do {
                model.industrialReport = try await model.worker.run { session in
                    guard session == nil else { throw LabFailure("请先停止主工作台仿真。") }
                    let trial = try IndustrialTrial(install: install, firmware: Firmware(url: url), template: template)
                    var rows: [String] = []
                    for item in faults {
                        do { rows.append("通过 · " + (try trial.run(item))) }
                        catch {
                            rows.append("未通过 · \(item.title) · \(error.localizedDescription)")
                            break
                        }
                    }
                    return rows.joined(separator: "\n")
                }
            } catch {
                model.industrialReport = error.localizedDescription
                model.report(error)
            }
        }
    }
}

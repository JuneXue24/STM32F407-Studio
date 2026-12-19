import AppKit
import LabCore
import SwiftUI
import UniformTypeIdentifiers

struct IndustrialPane: View {
    @ObservedObject var model: LabModel
    @StudioState private var fault = IndustrialFault.imbalance

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text("IndustrialEdge-F407-Pro").font(.headline)
                Text("Studio 示例固件 · 15 个模块 · 工作台驱动采样和离线补传，不执行 IndustrialEdge 项目固件。")
                    .font(.caption).foregroundStyle(.secondary)
                Button("运行综合实验") { run(.edge) }.buttonStyle(.borderedProminent)
                Divider()
                Text("工业故障注入").font(.headline)
                Text("使用独立的信盈达 F407 示例机架，依次检查稳态、故障响应和恢复。不会更改当前工程。")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("注入故障", selection: $fault) {
                    ForEach(IndustrialFault.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                HStack {
                    Button("运行选中项") { run(.faults([fault])) }
                    Button("运行全部故障") { run(.faults(IndustrialFault.allCases)) }
                }
                if model.available { Text("请先停止主工作台仿真。").font(.caption) }
                if !model.industrialReport.isEmpty {
                    Button("导出实验记录…") { exportReport() }
                    Text(model.industrialReport).font(.caption.monospaced()).textSelection(.enabled)
                }
            }.padding(6)
        } label: {
            Label("综合仿真实验台", systemImage: "waveform.path.ecg")
        }.disabled(model.busy || model.available)
    }

    private func exportReport() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "Studio-实验记录.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try model.industrialReport.write(to: url, atomically: true, encoding: .utf8) }
        catch { model.report(error) }
    }

    private enum Experiment: Sendable {
        case edge
        case faults([IndustrialFault])

        var template: String {
            switch self {
            case .edge: "industrialedge-f407-pro"
            case .faults: "joint-motor-telemetry"
            }
        }
    }

    private func run(_ experiment: Experiment) {
        guard let install = model.install else { model.report(LabFailure("请先选择 Renode。")); return }
        guard let url = Bundle.main.url(forResource: "board-fixture", withExtension: "elf"),
              let template = Bundle.main.url(forResource: experiment.template, withExtension: "json", subdirectory: "Modules")
        else { model.report(LabFailure("请使用包含固件和机架资源的应用包。")); return }
        model.busy = true
        model.industrialReport = "正在启动实验…"
        Task {
            defer { model.busy = false }
            do {
                model.industrialReport = try await model.worker.run { session in
                    guard session == nil else { throw LabFailure("请先停止主工作台仿真。") }
                    let trial = try IndustrialTrial(install: install, firmware: Firmware(url: url), template: template)
                    let header = "\(experiment.template) · board-fixture.elf · \(Date().formatted())"
                    guard case let .faults(faults) = experiment else {
                        return ([header] + (try trial.runEdge())).joined(separator: "\n")
                    }
                    var rows: [String] = [header]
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

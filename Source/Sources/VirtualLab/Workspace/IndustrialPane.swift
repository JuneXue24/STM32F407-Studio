import AppKit
import LabCore
import SwiftUI
import UniformTypeIdentifiers

struct IndustrialPane: View {
    @ObservedObject var model: LabModel
    @StudioState private var mode = IndustrialEdgeRunMode.teachingDemo
    @StudioState private var projectFirmwareURL: URL?
    @StudioState private var showPinDiffs = false
    @StudioState private var fault = IndustrialFault.imbalance

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text("IndustrialEdge-F407-Pro").font(.headline)
                Picker("运行模式", selection: $mode) {
                    ForEach(IndustrialEdgeRunMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Text(mode.summary)
                    .font(.caption).foregroundStyle(.secondary)

                if mode == .teachingDemo {
                    Button("运行教学综合实验（示例固件）") { run(.edge) }.buttonStyle(.borderedProminent)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Button("选择项目固件 (.elf / .axf)…") { pickProjectFirmware() }
                            Button("板级差异表") { showPinDiffs.toggle() }
                                .popover(isPresented: $showPinDiffs) {
                                    ScrollView {
                                        Text(IndustrialEdgeBoardAdaptationManifest.defaultF407Pro.renderPinDiffMarkdown())
                                            .font(.caption.monospaced())
                                            .textSelection(.enabled)
                                            .padding(12)
                                    }
                                    .frame(width: 560, height: 320)
                                }
                        }
                        Text(projectFirmwareURL.map { "已选目标固件：\($0.lastPathComponent)" } ?? "未选择目标固件（严禁自动回退到 board-fixture.elf）")
                            .font(.caption.monospaced())
                            .foregroundStyle(projectFirmwareURL == nil ? .orange : .secondary)
                        Button("装载前检查并启动项目固件") { runProjectFirmware() }
                            .buttonStyle(.borderedProminent)
                    }
                }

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

    private func pickProjectFirmware() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [
            UTType(filenameExtension: "elf") ?? .data,
            UTType(filenameExtension: "axf") ?? .data
        ]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK {
            projectFirmwareURL = panel.url
        }
    }

    private func runProjectFirmware() {
        guard let install = model.install else { model.report(LabFailure("请先选择 Renode。")); return }
        guard let template = Bundle.main.url(forResource: "industrialedge-f407-pro", withExtension: "json", subdirectory: "Modules") else {
            model.report(LabFailure("应用包缺少 IndustrialEdge-F407-Pro 机架模板。"))
            return
        }
        let targetURL = projectFirmwareURL
        model.busy = true
        model.industrialReport = "正在执行项目固件装载前检查与启动…"
        Task {
            defer { model.busy = false }
            do {
                model.industrialReport = try await model.worker.run { session in
                    guard session == nil else { throw LabFailure("请先停止主工作台仿真。") }
                    let lines = try IndustrialEdgeProjectRunner.runProjectFirmwareEntry(
                        install: install,
                        firmwareURL: targetURL,
                        templateURL: template
                    )
                    return lines.joined(separator: "\n")
                }
            } catch {
                model.industrialReport = "项目固件模式拦截/失败：\n" + error.localizedDescription
                model.report(error)
            }
        }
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

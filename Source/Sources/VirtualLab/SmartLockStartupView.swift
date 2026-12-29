import AppKit
import LabCore
import SwiftUI
import UniformTypeIdentifiers

/// The last readable table stays visible on cancellation and validation errors.
@MainActor
struct SmartLockStartupImport {
    private(set) var table: SmartLockStartupTable?
    private(set) var notice = ""
    private(set) var example = false
    private(set) var filename: String?
    var referenceID = ""
    mutating func dismissNotice() { notice = "" }
    mutating func clear() { self = Self() }

    static func panel() -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.title = "选择启动入口摘要"
        panel.allowedContentTypes = [.tabSeparatedText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.resolvesAliases = false
        return panel
    }

    mutating func load(_ url: URL?) {
        do {
            let next = try url.map { try SmartLockStartupTable(url: $0) } ?? SmartLockStartupView.sample()
            table = next
            referenceID = ""
            example = url == nil
            filename = url?.lastPathComponent
            notice = ""
        } catch {
            let reason = (error as? LabFailure)?.localizedDescription ?? "无法读取本地摘要。"
            notice = reason + (table == nil ? "" : " 仍显示上一份表。")
        }
    }
}

/// Only displays the local summary. Nothing here loads firmware, runs a board or changes the bench.
struct SmartLockStartupView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var input: SmartLockStartupImport

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("启动入口对照", systemImage: "tablecells").font(.title2.bold())
                Spacer()
                Button("合成示例") { input.load(nil) }
                Button("导入 TSV…") {
                    let panel = SmartLockStartupImport.panel()
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    input.load(url)
                }
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("导入 compare-smartlock-startup.py --scheduler 的摘要。最多六个场景，16 KiB。")
                .font(.caption).foregroundStyle(.secondary)
            if !input.notice.isEmpty {
                HStack {
                    Text(input.notice).foregroundStyle(.orange).textSelection(.enabled)
                    Button("关闭提示") { input.dismissNotice() }
                }
            }
            if let table = input.table {
                HStack {
                    Text(input.example ? "合成示例 · 手工数据" : (input.filename ?? "") + " · 未验证来源固件")
                        .font(.headline).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("移除表格") { input.clear() }.help("同时清除语音与 FreeRTOS 窗口中的表格，原文件不变")
                }
                if table.rows.count > 1 {
                    HStack {
                        Picker("入口时间", selection: $input.referenceID) {
                            Text("绝对时间").tag("")
                            ForEach(table.rows) { row in Text("与 " + row.id + " 对照").tag(row.id) }
                        }.frame(width: 240)
                        if !input.referenceID.isEmpty {
                            Text("基准列为原值，其他列为差值（ms）。正值较晚。")
                                .font(.caption).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                SmartLockStartupGrid(table: table, referenceID: input.referenceID)
            } else {
                ContentUnavailableView("尚未选择入口表", systemImage: "tablecells",
                                       description: Text("仅接受本地摘要，无需选择 AXF、HEX 或原始运行日志。"))
            }
            Text("PC4 采样在 1000 ms。manual 额外显示 1050 ms。PC5 计数是 0x12 次数 / 解码总数。")
            Text("仅比较首次入口时间（ms）。无符号表示缺少观测点，未命中仅限该窗口。进入调度器不代表任务已运行。")
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(width: 610, height: 570)
    }

    static func sample() throws -> SmartLockStartupTable {
        try SmartLockStartupTable(data: sampleData())
    }

    static func sampleData() -> Data {
        let fields = ["场景", "PC4 采样", "PC5 解出 0x12/总数", "模型启动/结束"] + SmartLockStartupTable.functions
        let rows = [
            "normal\t0\t1/1\t1/1\t0.400\t0.420\t0.440\t1.500\t111.000\t111.010",
            "off\t0\t0/0\t未接入\t0.400\t0.419\t0.441\t未命中\t未命中\t未命中",
            "inverted\t1\t1/1\t1/1\t0.400\t0.421\t0.442\t1.510\t111.012\t111.020",
            "silent\t0\t1/1\t0/0\t0.400\t0.420\t0.440\t1.500\t未命中\t未命中",
            "stuck\t1\t1/1\t1/0\t0.400\t0.420\t0.440\t1.500\t未命中\t未命中",
            "manual\t0→1\t1/1\t未接入\t0.400\t0.420\t无符号\t1.500\t未命中\t未命中"
        ]
        return Data(([fields.joined(separator: "\t")] + rows).joined(separator: "\n").utf8)
    }
}

struct SmartLockStartupGrid: View {
    let table: SmartLockStartupTable
    var referenceID = ""

    /// The TSV schema guarantees exactly three decimal digits. Subtract integer microseconds.
    static func compare(_ value: String, with reference: String) -> String {
        guard let current = Int(value.replacingOccurrences(of: ".", with: "")) else { return value }
        guard let base = Int(reference.replacingOccurrences(of: ".", with: "")) else {
            return "已命中，基准" + reference
        }
        let delta = current - base
        let sign = delta == 0 ? "" : (delta > 0 ? "+" : "−")
        return sign + String(format: "%lld.%03lld", abs(delta) / 1000, abs(delta) % 1000)
    }

    private func cell(_ row: SmartLockStartupTable.Row, index: Int) -> String {
        let value = ([row.pin, row.commands, row.feedback] + row.entries)[index]
        guard index >= 3, row.id != referenceID,
              let reference = table.rows.first(where: { $0.id == referenceID }) else { return value }
        return Self.compare(value, with: reference.entries[index - 3])
    }

    var body: some View {
        let labels = ["PC4 采样", "PC5 计数", "模型启动/结束"] + SmartLockStartupTable.functions
        ScrollView([.horizontal, .vertical]) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 9) {
                GridRow {
                    Text("场景")
                    ForEach(table.rows) { row in Text(row.id == referenceID ? row.id + "（基准）" : row.id) }
                }.bold()
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(labels.indices, id: \.self) { i in
                    GridRow {
                        Text(labels[i]).foregroundStyle(.secondary)
                        ForEach(table.rows) { row in
                            let value = cell(row, index: i)
                            Text(value)
                                .foregroundStyle(value == "无符号" ? Color.orange : Color.primary)
                                .accessibilityLabel(row.id + " " + labels[i] + " " + value)
                                .help(i >= 3 ? "原始入口记录 · " + row.entries[i - 3] : value)
                        }
                    }
                }
            }
            .font(.system(.callout, design: .monospaced))
            .textSelection(.enabled)
            .padding(8)
        }
    }
}

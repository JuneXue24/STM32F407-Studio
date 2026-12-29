import AppKit
import LabCore
import SwiftUI

struct PracticeCopyView: View {
    @ObservedObject var bench: SmartLockBench
    let install: RenodeInstallation?
    @StudioState private var large = false
    @StudioState private var fileStatus = ""

    @StudioState private var sourcePath = ""
    @StudioState private var showPath = false

    var body: some View {
        GroupBox("分步练习 · 独立 EEPROM 副本") {
            VStack(alignment: .leading, spacing: 8) {
                Text("最近通过 · " + (bench.lastExercise?.title ?? "请先完成一项分步练习"))
                if let install {
                    HStack {
                        Picker("型号", selection: $large) {
                            Text("C02").tag(false)
                            Text("C04A").tag(true)
                        }.pickerStyle(.segmented).frame(width: 160)
                        Button("写入并冷启动核对") {
                            guard let outcome = bench.lastExercise else { return }
                            fileStatus = ""
                            bench.verifyCopy(PracticeEEPROM(outcome, large: large), install: install, write: true)
                        }.disabled(bench.lastExercise == nil)
                    }
                    Button("从文件冷启动回读…") { read(install) }
                    DisclosureGroup("从本地路径回读练习副本", isExpanded: $showPath) {
                        HStack {
                            TextField("练习副本的绝对路径", text: $sourcePath)
                                .textFieldStyle(.roundedBorder)
                            Button("按路径回读") {
                                let path = sourcePath.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard path.hasPrefix("/"), !path.hasPrefix("//"),
                                      !path.contains("\0") else {
                                    fileStatus = "请输入本地文件的绝对路径。"
                                    return
                                }
                                readCopy(URL(fileURLWithPath: path), install: install)
                            }.disabled(sourcePath.isEmpty)
                        }
                    }
                } else {
                    Text("请先选择 Renode。")
                }
                if !bench.practiceStatus.isEmpty { Text(bench.practiceStatus) }
                if let copy = bench.verifiedCopy {
                    Text("已核对 · " + copy.chip + " · " + copy.outcome.title)
                    Text(String(format: "0x%03X · D1 %02X · %d B", copy.address, copy.outcome.rawValue, copy.bytes.count))
                        .monospacedDigit()
                    Button("另存练习副本…") { save(copy) }
                }
                if !fileStatus.isEmpty { Text(fileStatus).textSelection(.enabled) }
                Text("仅记录通过的练习类别，不含输入内容。与下方工程隔离，退出前需另存到新文件。")
                    .font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }

    private func read(_ install: RenodeInstallation) {
        let panel = NSOpenPanel()
        panel.title = "选择独立练习副本"
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        readCopy(url, install: install)
    }

    private func readCopy(_ url: URL, install: RenodeInstallation) {
        do {
            let copy = try PracticeEEPROM.load(url)
            fileStatus = ""
            bench.verifyCopy(copy, install: install, write: false)
        } catch { fileStatus = error.localizedDescription }
    }

    private func save(_ copy: PracticeEEPROM) {
        let panel = NSSavePanel()
        panel.title = "另存为新文件"
        panel.nameFieldStringValue = "Practice-" + copy.chip + "-" + String(UUID().uuidString.prefix(6)) + ".bin"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try copy.save(url)
            fileStatus = "已另存 " + url.lastPathComponent
        } catch { fileStatus = error.localizedDescription }
    }
}

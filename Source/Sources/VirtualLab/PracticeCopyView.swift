import AppKit
import LabCore
import SwiftUI

struct PracticeCopyView: View {
    @ObservedObject var bench: SmartLockBench
    let install: RenodeInstallation?
    private struct Preview: Identifiable {
        let id = UUID()
        let copy: PracticeEEPROM
        let history: PracticeCopyHistory
    }

    @StudioState private var preview: Preview?
    @StudioState private var layout: PracticeCopyLayout.Snapshot?
    @StudioState private var large = false
    @StudioState private var fileStatus = ""

    @StudioState private var sourcePath = ""
    @StudioState private var showPath = false

    var body: some View {
        GroupBox("分步练习 · 独立 EEPROM 副本") {
            VStack(alignment: .leading, spacing: 8) {
                writeOptions
                Divider()
                readOptions
                Divider()
                if !bench.practiceStatus.isEmpty {
                    Text("最近一次虚拟 CPU 核对 · " + bench.practiceStatus)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let result = bench.copyHistory.latest {
                    verified(result)
                }
                if !fileStatus.isEmpty {
                    Text("文件操作 · " + fileStatus).textSelection(.enabled)
                }
                Text("仅记录通过的练习类别，不含输入内容。与下方工程隔离，退出前需另存到新文件。")
                    .font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
        .sheet(item: $preview) { item in
            VStack(alignment: .leading, spacing: 12) {
                Text("文件格式检查").font(.title2.bold())
                Text(item.copy.chip + " · " + item.copy.outcome.title)
                Text(String(format: "%d B · 0x%03X · D1 %02X", item.copy.bytes.count,
                            item.copy.address, item.copy.outcome.rawValue)).monospacedDigit()
                Text("符合独立练习副本格式。尚未执行虚拟 CPU 回读。预览不会更新核对历史或练习进度。")
                if let prior = item.history.latest {
                    PracticeCopyDifference(original: prior.copy, current: item.copy)
                        .frame(height: 148)
                    Text("基准为打开时最近成功的副本。仅比较共同地址。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Spacer()
                    Button("关闭") { preview = nil }.keyboardShortcut(.cancelAction)
                    if let install {
                        Button("用预览内容冷启动回读") {
                            guard !bench.busy else { return }
                            preview = nil
                            bench.verifyCopy(item.copy, install: install, write: false)
                        }.disabled(bench.busy)
                    }
                }
                Text("冷启动核对使用已预览的内容，不重新打开文件。如文件已更新，请关闭后重新预览。")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(18).frame(width: 495)
        }
        .sheet(item: $layout) { snapshot in
            PracticeCopyLayout(snapshot: snapshot)
        }
    }

    @ViewBuilder
    private var writeOptions: some View {
        Text("准备独立副本").font(.headline)
        Text("最近通过 · " + (bench.lastExercise?.title ?? "请先完成一项分步练习"))
        if !bench.progress.completed.isEmpty {
            Picker("写入类别", selection: Binding(
                get: { bench.copyCategory },
                set: { bench.chooseCopyCategory($0) }
            )) {
                Text("跟随最近通过").tag(nil as PracticeOutcome?)
                ForEach(bench.progress.completed, id: \.self) { outcome in
                    Text(outcome.title).tag(Optional(outcome))
                }
            }
            if let selected = bench.copyCategory {
                Text("已指定 · \(selected.title) · 后续通过不会更改此选择")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        HStack {
            Picker("型号", selection: $large) {
                Text("C02").tag(false)
                Text("C04A").tag(true)
            }.pickerStyle(.segmented).frame(width: 160)
            Button("查看布局…") {
                let proposed = bench.copySource.map { PracticeEEPROM($0, large: large) }
                layout = .init(proposed: proposed, history: bench.copyHistory)
            }.disabled(bench.copySource == nil && bench.verifiedCopy == nil)
        }
        if let install {
            Button("写入并冷启动核对") {
                guard let outcome = bench.copySource else { return }
                fileStatus = ""
                bench.verifyCopy(PracticeEEPROM(outcome, large: large), install: install, write: true)
            }.disabled(bench.copySource == nil)
        }
    }

    @ViewBuilder
    private var readOptions: some View {
        Text("从文件读取").font(.headline)
        Button("离线预览副本文件…") { previewFile() }
        if let install {
            Button("从文件冷启动回读…") { read(install) }
            DisclosureGroup("从本地路径回读练习副本", isExpanded: $showPath) {
                HStack {
                    TextField("练习副本的绝对路径", text: $sourcePath)
                        .textFieldStyle(.roundedBorder)
                    Button("按路径回读") {
                        let path = sourcePath.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard path.hasPrefix("/"), !path.hasPrefix("//"),
                              path.utf8.count <= 4096, !path.contains("\0") else {
                            fileStatus = "请输入本地文件的绝对路径。"
                            return
                        }
                        readCopy(URL(fileURLWithPath: path), install: install)
                    }.disabled(sourcePath.isEmpty)
                }
            }
        } else {
            Text("离线预览可用。写入或冷启动回读需选择 Renode。")
        }
    }

    @ViewBuilder
    private func verified(_ result: PracticeCopyHistory.Result) -> some View {
        let copy = result.copy
        PracticeCopyHistoryView(history: bench.copyHistory)
        Text(String(format: "0x%03X · D1 %02X · %d B", copy.address, copy.outcome.rawValue, copy.bytes.count))
            .monospacedDigit()
        if let comparison = bench.practiceComparison {
            comparisonLabel(comparison)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("practice-copy-comparison")
        }
        if let selected = bench.copyCategory, selected != copy.outcome {
            Text("指定类别与已核对副本不同。另存练习副本仍保留最近核对的类别。")
                .foregroundStyle(.orange)
        }
        DisclosureGroup("与本次全部练习对照") {
            PracticeCopyProgressLink(bench: bench)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        if bench.copySource != nil, copy.large != large {
            Text("准备的型号与已核对副本不同。另存练习副本仍为 " + copy.chip + "。")
                .foregroundStyle(.orange)
        }
        HStack {
            Button("另存练习副本…") { save(result) }
            if let previous = bench.copyHistory.previous {
                Button("另存上次 #\(previous.number)…") { save(previous) }
                    .help(previous.label)
            }
        }
        if let previous = bench.copyHistory.previous, previous.written && !previous.exported {
            Text("上次写入核对的 #\(previous.number) 尚未另存。下次核对成功后将移出历史。")
                .font(.caption).foregroundStyle(.orange)
        }
    }

    @ViewBuilder
    private func comparisonLabel(_ comparison: PracticeComparison) -> some View {
        switch comparison {
        case .noExercise:
            Label("本次尚无通过的练习可供对照", systemImage: "info.circle")
        case .sameCategory:
            Label("副本与最近通过的练习类别一致", systemImage: "checkmark.circle")
        case .differentVoiceMode:
            Label("语音反馈模式不同，另存将保留副本中的模式", systemImage: "exclamationmark.triangle")
        case .differentModule:
            Label("练习模块不同，另存将保留副本中的类别", systemImage: "exclamationmark.triangle")
        }
    }

    private func previewFile() {
        let panel = SmartLockStoragePanels.practice()
        panel.title = "离线预览独立练习副本"
        panel.message = "选择 256 B 或 512 B 的合成副本。先检查格式，不启动虚拟 CPU。"
        panel.prompt = "预览"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let copy = try PracticeEEPROM.load(url)
            fileStatus = ""
            preview = Preview(copy: copy, history: bench.copyHistory)
        } catch {
            fileStatus = "无法预览，已有核对结果保留。" + error.localizedDescription
        }
    }

    private func read(_ install: RenodeInstallation) {
        let panel = SmartLockStoragePanels.practice()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        readCopy(url, install: install)
    }

    private func readCopy(_ url: URL, install: RenodeInstallation) {
        do {
            let copy = try PracticeEEPROM.load(url)
            fileStatus = ""
            bench.verifyCopy(copy, install: install, write: false)
        } catch {
            fileStatus = "文件未进入冷启动核对，已核对结果不变。" + error.localizedDescription
        }
    }

    private func save(_ result: PracticeCopyHistory.Result) {
        let copy = result.copy
        let panel = NSSavePanel()
        panel.title = "另存已核对的练习副本"
        panel.message = "\(result.label) · \(copy.bytes.count) B。请选择新文件，已有文件不会被覆盖。"
        panel.nameFieldStringValue = "Practice-" + copy.chip + "-" + String(UUID().uuidString.prefix(6)) + ".bin"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try copy.save(url)
            bench.markCopyExported(result.number)
            fileStatus = "已另存 " + result.label + " · " + url.lastPathComponent
        } catch { fileStatus = error.localizedDescription }
    }
}

import LabCore
import SwiftUI

/// One entry per validated synthetic category, most recent first.
struct PracticeProgress: Equatable {
    private(set) var completed: [PracticeOutcome] = []

    enum Module: String, CaseIterable {
        case finger = "MG200 指纹"
        case reader = "MFRC522 读卡"
        case keyboard = "触摸键盘"
        case voice = "NV400F 语音"

        var window: String {
            switch self {
            case .finger: "smartlock-mg200"
            case .reader: "smartlock-rc522"
            case .keyboard: "smartlock-keypad"
            case .voice: "smartlock-voice"
            }
        }

        var categories: [PracticeOutcome] {
            switch self {
            case .finger: [.finger]
            case .reader: [.reader]
            case .keyboard: [.keyboard]
            case .voice: [.voice, .inverted, .stuck, .silent]
            }
        }
    }

    mutating func record(_ outcome: PracticeOutcome) {
        completed.removeAll { $0 == outcome }
        completed.insert(outcome, at: 0)
    }

    func count(_ module: Module) -> Int {
        module.categories.filter { completed.contains($0) }.count
    }

    var moduleCount: Int { Module.allCases.filter { count($0) > 0 }.count }
}

struct PracticeProgressWindow: View {
    @ObservedObject var bench: SmartLockBench
    @Environment(\.openWindow) private var openWindow
    private var progress: PracticeProgress { bench.progress }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("本次分步练习").font(.title2.bold())
                ProgressView(value: Double(progress.completed.count), total: Double(PracticeOutcome.allCases.count)) {
                    Text("已练习 \(progress.moduleCount) / 4 个模块 · 已通过 \(progress.completed.count) / 7 项")
                        .monospacedDigit()
                }
                Text("打开模块，载入对应自检，再开始分步操作。普通冷启动和副本回读不计入进度。")
                    .foregroundStyle(.secondary)
                ForEach(PracticeProgress.Module.allCases, id: \.self) { module in
                    Divider()
                    HStack {
                        Text(module.rawValue).font(.headline)
                        Spacer()
                        Button("打开练习") { openWindow(id: module.window) }
                            .accessibilityLabel("打开" + module.rawValue + "练习")
                    }
                    ForEach(module.categories, id: \.self) { item in
                        let done = progress.completed.contains(item)
                        Label(item.title, systemImage: done ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(done ? Color.primary : Color.secondary)
                            .accessibilityValue(done ? "已通过" : "待练习")
                    }
                }
                Divider()
                Text("最近通过 · " + (bench.lastExercise?.title ?? "暂无"))
                Button("查看 EEPROM 副本") { openWindow(id: "smartlock-storage") }
                Text("进度只在本次运行中保留。存储窗口可另存最近通过的单项类别。")
                    .font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading).padding()
        }
    }
}

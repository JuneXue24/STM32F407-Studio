import Foundation
import LabCore
import SwiftUI

struct SmartLockKeypadWindow: View {
    @ObservedObject var model: LabModel
    @ObservedObject var bench: SmartLockBench

    var body: some View {
        SmartLockInputTool(model: model, bench: bench, title: "CY8CMBR3116 键盘",
                           probe: .keypad, section: .keypad, pending: bench.keypad.title) {
            Picker("I²C1 场景", selection: $bench.keypad) {
                ForEach(KeypadMode.allCases.filter { $0 != .off || bench.probe == nil }, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            if bench.probe == .keypad {
                Text("自检时长 · \(bench.keypad.probeDurationMS) ms")
            }
            SmartLockKeySteps(preview: SmartLockKeyPreview(bench.keypad)).id(bench.keypad)
        } readout: {
            if let run = bench.result, let keys = run.keypad {
                Text(keys.summary).monospacedDigit().textSelection(.enabled)
                if bench.probe == .keypad, let row = run.samples.last {
                    Text("自检固件 · \(hex(row.ram0)) · 顺序校验 \(hex(row.ram4)) · 释放 \(row.ram18) 次")
                }
                Text("模型仅返回总计数，不能据此还原每次触摸。").foregroundStyle(.secondary)
            } else {
                Text("上次未接入键盘模型。")
            }
        }
    }
}

private struct SmartLockKeySteps: View {
    let preview: SmartLockKeyPreview
    @StudioState private var index = 0

    var body: some View {
        if preview.steps.indices.contains(index) {
            let press = preview.steps[index]
            GroupBox("预设预览 · 点按键帽定位步骤，不发送单键") {
                HStack(spacing: 18) {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(44)), count: 3)) {
                        ForEach(SmartLockKeyPreview.layout, id: \.self) { key in
                            let next = preview.next(key, after: index)
                            let active = press.keys.contains(key)
                            Button {
                                if let next { index = next }
                            } label: {
                                Text(verbatim: key).bold().frame(width: 28, height: 22)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(active ? Color.accentColor : Color.secondary)
                            .disabled(next == nil)
                            .accessibilityLabel("定位按键 " + key)
                            .accessibilityValue(active ? "本步骤按下" : "本步骤松开")
                        }
                    }.frame(width: 152)
                    VStack(alignment: .leading, spacing: 7) {
                        Stepper("第 \(index + 1) / \(preview.steps.count) 步", value: $index, in: 0...(preview.steps.count - 1))
                        Text("按下 " + press.keys.joined(separator: " + "))
                        Text("首次读状态后 +\(press.startMS) ms，持续 \(press.durationMS) ms 后释放")
                        Text(String(format: "BUTTON_STAT 0x%04X", press.mask))
                            .font(.system(.callout, design: .monospaced))
                    }.monospacedDigit()
                }.padding(6)
            }
        }
    }
}

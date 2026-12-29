import Foundation
import LabCore
import SwiftUI

struct SmartLockKeypadWindow: View {
    @ObservedObject var model: LabModel
    @ObservedObject var bench: SmartLockBench

    @StudioState private var chosen = KeypadPractice.choices[4]

    var body: some View {
        SmartLockInputTool(model: model, bench: bench, title: "CY8CMBR3116 键盘",
                           probe: .keypad, section: .keypad, pending: bench.keypad.title) {
            if bench.probe == .keypad, let install = model.install {
                HStack {
                    Picker("练习按键", selection: $chosen) {
                        ForEach(KeypadPractice.choices, id: \.self) { key in
                            Text(verbatim: key.title).tag(key)
                        }
                    }.frame(width: 165)
                    Button("开始分步按键") { bench.startKeys(install, key: chosen) }
                }
                Text("按提示操作，虚拟时钟在输入时暂停。练习后普通冷启动恢复逐键扫描。").font(.callout)
            }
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
                if let practice = keys.practice, let reads = keys.heldReads {
                    Text("键 " + practice.title + " · 持续 70 ms · 非零读取 " + String(reads) + " 次")
                    Text("10 ms 按下 · 40 ms 保持 · 80 ms 松开").foregroundStyle(.secondary)
                } else {
                    Text("模型仅返回总计数，不能据此还原每次触摸。").foregroundStyle(.secondary)
                }
            } else {
                Text("上次未接入键盘模型。")
            }
        }
        .overlay {
            if let key = bench.practiceKey, let session = bench.lesson {
                VStack(spacing: 12) {
                    if let step = bench.inputStep {
                        Text("键 " + key.title + " · 虚拟时间暂停在 " + String(KeypadPractice.times[step]) + " ms").font(.headline)
                        Button(["按下", "继续保持", "松开"][step]) {
                            bench.confirmInput(step, session: session)
                        }.buttonStyle(.borderedProminent)
                        Text("每步等待 45 秒，超时后保留上次报告。").font(.callout)
                    } else {
                        ProgressView("正在推进虚拟 CPU…")
                    }
                    Button("取消练习") { session.cancel() }
                }.padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .onDisappear { if bench.probe == .keypad { bench.lesson?.cancel() } }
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

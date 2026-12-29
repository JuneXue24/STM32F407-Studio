import LabCore
import SwiftUI

struct SmartLockCardWindow: View {
    @ObservedObject var model: LabModel
    @ObservedObject var bench: SmartLockBench

    var body: some View {
        SmartLockInputTool(model: model, bench: bench, title: "MFRC522 虚拟卡",
                           probe: .rc522, section: .reader, pending: bench.reader.title) {
            Picker("卡片与响应", selection: $bench.reader) {
                ForEach(RC522Mode.allCases.filter { $0 != .off || bench.probe == nil }, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }.pickerStyle(.radioGroup)
            if bench.probe == .rc522, let install = model.install {
                Button("开始放卡与移卡练习") { bench.startCards(install) }
                Text("本次单独运行 SmartLockCardLesson.elf，依次放卡、移卡、再放卡。练习结束后仍可冷启动原自检。")
                    .font(.callout)
            }
            Text("只使用固定教学卡，无卡时读卡器仍连接。")
                .font(.callout)
            if bench.probe == nil {
                Toggle("启动后模拟读卡按键 · PC13 高，PA0 按下 50 ms 后释放 350 ms", isOn: $bench.key1)
                    .disabled(bench.reader == .off || bench.pulse)
                if bench.pulse {
                    Text("请先在 F401 工作台取消 PA0 脉冲。").foregroundStyle(.secondary)
                }
            }
        } readout: {
            if let run = bench.result, let card = run.rfid {
                if card.guided {
                    Text("分步读卡 · SmartLockCardLesson.elf").font(.headline)
                    ForEach(1...3, id: \.self) { index in
                        let sample = run.samples[index]
                        Text("\(sample.milliseconds) ms · \(sample.ram0 == 1 ? "无卡" : "选卡成功") · 轮询 \(sample.ram18) 次")
                    }
                }
                Text(card.summary).monospacedDigit().textSelection(.enabled)
                Text(run.key1Injected ? "本次已模拟读卡按键" : "本次未模拟读卡按键")
                if bench.probe == .rc522, let row = run.samples.last {
                    Text("自检固件 · \(hex(row.ram0)) · UID 字段 \(hex(row.ram4)) · 轮询 \(row.ram18) 次")
                    SmartLockProbeCSV(name: "MFRC522") { card.csv }
                }
                Text("SPI3 事件 · 不含 FIFO 原始内容").font(.headline)
                SmartLockEventList(lines: card.details)
            } else {
                Text("上次未接入 MFRC522 模型。")
            }
        }
        .overlay {
            if bench.probe == .rc522, let session = bench.lesson {
                VStack(spacing: 12) {
                    if let step = bench.inputStep {
                        Text("第 \(step + 1) 次扫描 · 虚拟时间暂停在 \(SmartLockRun.cardTimes[step]) ms").font(.headline)
                        Button(step == 1 ? "移开教学卡" : "放入教学卡") {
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
        .onDisappear { if bench.probe == .rc522 { bench.lesson?.cancel() } }
    }
}

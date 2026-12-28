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
            Text("模型仅提供一张固定教学卡。无卡时读卡器仍连接。不支持自定义 UID 或运行中换卡。")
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
    }
}

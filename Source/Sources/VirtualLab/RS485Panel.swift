import SwiftUI
import LabCore

struct RS485Editor: View {
    @Binding var draft: ModuleSpec
    var body: some View {
        Picker("收发器", selection: Binding(get: { draft.transceiver ?? .max3485 }, set: { draft.transceiver = $0 })) {
            ForEach(RS485Chip.allCases, id: \.self) { chip in Text(chip.rawValue).tag(chip) }
        }.pickerStyle(.segmented)
        TextField("DE 高有效，例如 PB8", text: $draft.pin)
        Toggle("DE 与 /RE 共用方向脚", isOn: Binding(
            get: { draft.receiverPin == nil },
            set: { draft.receiverPin = $0 ? nil : (draft.pin == "PB9" ? "PB8" : "PB9") }
        ))
        if draft.receiverPin != nil {
            TextField("/RE 低有效，例如 PB9", text: Binding(
                get: { draft.receiverPin ?? "" }, set: { draft.receiverPin = $0 }))
        }
        Text("共用时低收高发。接入后，同一串口的外部输入也经过方向控制。").font(.caption)
    }
}

struct RS485Panel: View {
    @ObservedObject var model: LabModel
    let port: Int
    @State private var hex = "42"

    private func level(_ value: Int) -> String { value < 0 ? "?" : String(value) }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let line = model.snapshot?.rs485[port] {
                HStack {
                    Text(line.direction).fontWeight(.semibold).foregroundStyle(Color.accentColor)
                    Spacer()
                    Text("DE \(level(line.de))   /RE \(level(line.nre))").monospaced()
                }
                Text("总线发送 \(line.sent) B · 外部送入 \(line.delivered) B · 自收 \(line.echoes) B")
                Text("A/B 发送 · 最近 32 B").font(.caption).foregroundStyle(.secondary)
                Text(line.preview.isEmpty ? "—" : line.preview)
                    .font(.body.monospaced()).textSelection(.enabled)
                if line.blockedTX > 0 || line.blockedRX > 0 || line.conflicts > 0 {
                    Text("未驱动 \(line.blockedTX) B · 禁收 \(line.blockedRX) B · 争用 \(line.conflicts) B")
                        .foregroundStyle(.orange)
                }
            } else {
                Text("加载固件并推进 2 ms，检查方向脚。").foregroundStyle(.secondary)
            }
            TextField("对端 HEX · 最多 24 B", text: $hex)
            HStack {
                Button("推进 2 ms") { model.advanceFirmware(milliseconds: 2) }
                Button("对端发送并推进 2 ms") { model.injectRS485(hex, port: port) }
                    .disabled(hex.isEmpty)
            }.disabled(!model.available || model.busy || model.isRunning)
            Text("暂停时可注入。串口终端显示 MCU 原始输出，A/B 只记录 DE 有效的字节。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

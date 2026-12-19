import LabCore
import SwiftUI

struct RS485Fields: View {
    @Binding var config: RS485Configuration

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("收发器型号", selection: $config.chip) {
                ForEach(RS485TransceiverChip.allCases) { chip in
                    Text(chip.title).tag(chip)
                }
            }.pickerStyle(.segmented)
            Picker("串口通道", selection: $config.uart) {
                Text("USART1 (PA9/PA10)").tag(1)
                Text("USART2 (PA2/PA3)").tag(2)
            }
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("DE 引脚（高电平发送）").font(.caption)
                    TextField("PA4", text: $config.dePin)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("/RE 引脚（留空=与 DE 短接）").font(.caption)
                    TextField("短接 DE", text: $config.rePin)
                }
            }
            Toggle("启用 120 Ω 终端电阻", isOn: $config.terminationEnabled)
            Stepper("切换保护时间 \(config.turnaroundUS) µs", value: $config.turnaroundUS, in: 0...5000, step: 10)
        }
    }
}

struct RS485Card: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: RS485Snapshot?
    @StudioState private var input = "01 03 00 00 00 02 C4 0B"
    @StudioState private var hexMode = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(snapshot?.direction.rawValue ?? "未采样")
                    .font(.caption.bold())
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(directionTint.opacity(0.15), in: Capsule())
                    .foregroundStyle(directionTint)
                if let snap = snapshot {
                    Text("DE \(snap.deHigh ? "1" : "0") · /RE \(snap.reEnabled ? "0" : "1")")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("刷新状态", action: refresh)
                    .controlSize(.small)
                    .disabled(!model.available || model.busy)
                Button("清零") {
                    model.boardAction({ try $0.rs485Reset(module.id); return try $0.rs485Snapshot(module.id) }) {
                        snapshot = $0
                    }
                }
                .controlSize(.small)
                .disabled(!model.available || model.busy)
            }
            if let snap = snapshot {
                HStack(spacing: 12) {
                    Text("TX \(snap.txBytes) B")
                    Text("RX \(snap.rxBytes) B")
                    if snap.droppedNoDE > 0 {
                        Text("无 DE 丢弃 \(snap.droppedNoDE)").foregroundStyle(.orange)
                    }
                    if snap.truncatedDE > 0 {
                        Text("DE 截断 \(snap.truncatedDE)").foregroundStyle(.red)
                    }
                    if snap.echoBytes > 0 {
                        Text("回显 \(snap.echoBytes)").foregroundStyle(.blue)
                    }
                    if snap.collisions > 0 {
                        Text("冲突 \(snap.collisions)").foregroundStyle(.red)
                    }
                    if snap.maskedRx > 0 {
                        Text("屏蔽 RX \(snap.maskedRx)").foregroundStyle(.secondary)
                    }
                }.font(.caption.monospacedDigit())
                if !snap.busData.isEmpty {
                    let preview = snap.busData.suffix(32).map { String(format: "%02X", $0) }.joined(separator: " ")
                    Text("总线 TX: \(preview)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if !snap.events.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(snap.events.suffix(5).reversed()) { event in
                            HStack {
                                Text(String(format: "%.3f ms", Double(event.timeNS) / 1_000_000.0))
                                    .foregroundStyle(.secondary)
                                Text(event.summary)
                            }.font(.caption2.monospaced())
                        }
                    }
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Studio.paper, in: RoundedRectangle(cornerRadius: 6))
                }
            }
            HStack {
                TextField(hexMode ? "向总线注入 HEX，如 01 03" : "向总线注入文本", text: $input)
                    .textFieldStyle(.roundedBorder)
                Toggle("HEX", isOn: $hexMode).toggleStyle(.checkbox)
                Button("注入总线", action: inject)
                    .controlSize(.small)
                    .disabled(!model.available || model.busy || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .onChange(of: model.available) { _, active in
            if active { refresh() } else { snapshot = nil }
        }
    }

    private var directionTint: Color {
        guard let snap = snapshot else { return .secondary }
        switch snap.direction {
        case .receive: return .green
        case .transmit: return .orange
        case .loopback: return .blue
        case .highZ: return .secondary
        }
    }

    private func refresh() {
        model.boardAction({ try $0.rs485Snapshot(module.id) }) { snapshot = $0 }
    }

    private func inject() {
        do {
            let bytes = try LineEnding.none.encode(input, hexMode: hexMode)
            model.boardAction({
                try $0.rs485Inject(module.id, data: bytes)
                return try $0.rs485Snapshot(module.id)
            }) { snapshot = $0 }
        } catch {
            model.report(error)
        }
    }
}

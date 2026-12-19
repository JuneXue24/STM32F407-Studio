import LabCore
import SwiftUI

struct ExternalSRAMFields: View {
    @Binding var config: ExternalSRAMConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("芯片型号与容量", selection: $config.model) {
                ForEach(ExternalSRAMModel.allCases) { item in
                    Text(item.pickerTitle).tag(item)
                }
            }
            Picker("FSMC Bank1 片选区", selection: $config.subbank) {
                ForEach(FSMCBank1Subbank.allCases) { bank in
                    Text(bank.title).tag(bank)
                }
            }
            Text("映射区间 \(config.addressRangeText) · 地址线 \(config.model.addressLineRangeText) · 16-bit 数据总线 (D0–D15 / NBL0–NBL1)")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
            Picker("上电初始填充", selection: $config.initPattern) {
                ForEach(ExternalSRAMInitPattern.allCases) { pat in
                    Text(pat.title).tag(pat)
                }
            }
            Toggle("严格校验 FSMC_BCRx (MBKEN / WREN)", isOn: $config.strictFSMC)
            Toggle("初始开启硬件写保护", isOn: $config.writeProtect)
            Text("注：Bank1 NE1 (0x60000000) 已由板载 TFT LCD 占用，外部 SRAM 默认挂接至标准 NE3 (0x68000000 · PG10)。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct ExternalSRAMCard: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: ExternalSRAMSnapshot?
    @StudioState private var previewData: Data = Data()
    @StudioState private var offsetHex: String = "000000"

    private var config: ExternalSRAMConfiguration {
        module.externalSRAM ?? ExternalSRAMConfiguration()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(config.model.title)
                    .font(.caption.bold().monospaced())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Studio.accent.opacity(0.14), in: Capsule())
                Text(config.addressRangeText)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                Spacer()
                if let snap = snapshot {
                    if snap.writeProtect {
                        Text("写保护")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.18), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                    if snap.strictFSMC {
                        Text(snap.mbken ? "BCR 已使能" : "BCR 未使能")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background((snap.mbken ? Color.green : Color.red).opacity(0.16), in: Capsule())
                            .foregroundStyle(snap.mbken ? .green : .red)
                    }
                }
            }

            if let snap = snapshot {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("读写统计").font(.caption2).foregroundStyle(.secondary)
                        Text("读 \(snap.readOps) · 写 \(snap.writeOps) · 拒 \(snap.rejectedOps)")
                            .font(.caption.monospacedDigit())
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("位宽分布 (8/16/32)").font(.caption2).foregroundStyle(.secondary)
                        Text("\(snap.byteOps) / \(snap.halfwordOps) / \(snap.wordOps)")
                            .font(.caption.monospacedDigit())
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("非零字节").font(.caption2).foregroundStyle(.secondary)
                        Text("\(snap.nonZeroBytes) B")
                            .font(.caption.monospacedDigit())
                    }
                }
                HStack(spacing: 12) {
                    Text(String(format: "FSMC_BCR%d: MBKEN=%d WREN=%d %@ · ADDSET=%d DATAST=%d (≈%.1f ns)",
                                snap.bank, snap.mbken ? 1 : 0, snap.wren ? 1 : 0,
                                snap.dataWidthLabel, snap.addset, snap.datast, snap.estimatedAccessNS))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
                Text(String(format: "最近访问：%@ @ +0x%06X = 0x%08X", snap.lastOpLabel, snap.lastOffset, snap.lastValue))
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            } else {
                Text("启动仿真后可实时监视 FSMC 外部 SRAM 读写次数、BCR/BTR 时序与在线内存内容。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Toggle("写保护", isOn: Binding(
                    get: { snapshot?.writeProtect ?? config.writeProtect },
                    set: { val in model.boardAction({ try $0.externalSRAMSetWriteProtect(module.id, enabled: val) }) { refresh() } }
                ))
                Toggle("严格 BCR 门控", isOn: Binding(
                    get: { snapshot?.strictFSMC ?? config.strictFSMC },
                    set: { val in model.boardAction({ try $0.externalSRAMSetStrictFSMC(module.id, enabled: val) }) { refresh() } }
                ))
            }
            .font(.caption)
            .disabled(!model.available || model.busy)

            HStack(spacing: 6) {
                Button("清零") {
                    model.boardAction({ try $0.externalSRAMFill(module.id, pattern: .zero) }) { refresh() }
                }
                Button("0xAA55") {
                    model.boardAction({ try $0.externalSRAMFill(module.id, pattern: .aa55) }) { refresh() }
                }
                Button("地址递增") {
                    model.boardAction({ try $0.externalSRAMFill(module.id, pattern: .ramp) }) { refresh() }
                }
                Spacer()
                Button("刷新") { refresh() }
                Button("复位") {
                    model.boardAction({ try $0.externalSRAMReset(module.id) }) { refresh() }
                }
            }
            .controlSize(.small)
            .disabled(!model.available || model.busy)

            HStack(spacing: 6) {
                Text("偏移 0x").font(.caption.monospaced())
                TextField("000000", text: $offsetHex)
                    .frame(width: 72)
                    .font(.caption.monospaced())
                Button("查看 32B") { refresh() }
                    .controlSize(.small)
            }
            .disabled(!model.available || model.busy)

            if !previewData.isEmpty {
                Text(formatHexLines(previewData, baseOffset: parsedOffset))
                    .font(.caption2.monospaced())
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
            }
        }
        .onChange(of: model.available) { _, on in
            if on { refresh() } else { snapshot = nil; previewData = Data() }
        }
    }

    private var parsedOffset: Int {
        let cleaned = offsetHex.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = Int(cleaned, radix: 16) ?? 0
        return max(0, min(max(0, config.model.sizeBytes - 32), raw))
    }

    private func refresh() {
        let off = parsedOffset
        model.boardAction({ session -> (ExternalSRAMSnapshot, Data) in
            let snap = try session.externalSRAMSnapshot(module.id)
            let bytes = try session.externalSRAMInspect(module.id, offset: off, count: 32)
            return (snap, bytes)
        }) { result in
            snapshot = result.0
            previewData = result.1
        }
    }

    private func formatHexLines(_ data: Data, baseOffset: Int) -> String {
        stride(from: 0, to: data.count, by: 16).map { row in
            let slice = data[row..<min(row + 16, data.count)]
            let hex = slice.map { String(format: "%02X", $0) }.joined(separator: " ")
            return String(format: "%06X: %@", baseOffset + row, hex)
        }.joined(separator: "\n")
    }
}

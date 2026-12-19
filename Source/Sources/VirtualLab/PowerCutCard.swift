import LabCore
import SwiftUI

struct PowerCutFields: View {
    @Binding var config: PowerCutConfiguration

    var body: some View {
        Section("可控断电参数") {
            Picker("受控存储介质", selection: $config.target) {
                ForEach(PowerCutTarget.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            Picker("触发模式", selection: $config.triggerMode) {
                ForEach(PowerCutTriggerMode.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            Picker("掉电损坏模型", selection: $config.corruptionMode) {
                ForEach(PowerCutCorruptionMode.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            Stepper("写入中断电进度：\(config.cutAtPercent)%", value: $config.cutAtPercent, in: 1...99, step: 5)
            Stepper("标称供电：\(String(format: "%.1f V", Double(config.nominalVoltageMV) / 1000.0))", value: $config.nominalVoltageMV, in: 1800...5500, step: 100)
            Stepper("掉电阈值 (PVD)：\(String(format: "%.1f V", Double(config.brownoutThresholdMV) / 1000.0))", value: $config.brownoutThresholdMV, in: 1200...5000, step: 100)
            TextField("PVD 预警引脚（可选，如 PC5）", text: $config.pvdPin)
            Toggle("掉电后自动复位 MCU", isOn: $config.autoResetMCU)
        }
    }
}

struct PowerCutCard: View {
    let model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: PowerCutSnapshot?
    @StudioState private var lastTestResult: PowerCutTestResult?
    @StudioState private var fatFsRecovery: FatFsPowerCutRecoveryReport?
    @StudioState private var statusNote = ""
    @StudioState private var cutPercent = 50
    @StudioState private var corruptionMode: PowerCutCorruptionMode = .tornWrite

    private var config: PowerCutConfiguration {
        module.powerCut ?? PowerCutConfiguration()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                let on = snapshot?.powerOn ?? true
                Label(on ? "供电正常" : "已切断电源", systemImage: on ? "bolt.fill" : "bolt.slash.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(on ? .green : .red)
                if let snap = snapshot {
                    Text(String(format: "%.2f V (BOR %.2f V)", Double(snap.railVoltageMV) / 1000.0, Double(snap.brownoutThresholdMV) / 1000.0))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text(snap.integrityState.title)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background((snap.integrityState.isDamaged ? Color.orange : Color.blue).opacity(0.14), in: Capsule())
                        .foregroundStyle(snap.integrityState.isDamaged ? .orange : .blue)
                }
                Spacer()
                Button("刷新") { refresh() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!model.available || model.busy)
            }

            if let snap = snapshot {
                HStack(spacing: 12) {
                    Text("断电 \(snap.cutEvents) 次")
                    Text("撕裂写 \(snap.tornWrites) 次")
                    Text("恢复成功 \(snap.recoveriesSucceeded)")
                    Text(String(format: "CRC %08X / %08X", snap.baselineCRC, snap.currentCRC))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Picker("损坏模型", selection: $corruptionMode) {
                    ForEach(PowerCutCorruptionMode.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .labelsHidden()
                .controlSize(.small)

                Stepper("进度 \(cutPercent)%", value: $cutPercent, in: 5...95, step: 5)
                    .controlSize(.small)
            }

            HStack(spacing: 6) {
                Button(snapshot?.powerOn == false ? "重新上电" : "立即断电") {
                    let nextOn = (snapshot?.powerOn == false)
                    model.boardAction({ try $0.powerCutSetPower(module.id, on: nextOn) }) { snap in
                        snapshot = snap
                        statusNote = nextOn ? "目标供电已恢复。" : "已手动切断目标供电并拉高 PVD 预警。"
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!model.available || model.busy)

                Button("写入中断电测试") {
                    model.boardAction({ session -> (PowerCutTestResult, PowerCutSnapshot) in
                        _ = try session.powerCutArm(module.id, mode: .midWrite, cutPercent: cutPercent, corruption: corruptionMode)
                        let res = try session.powerCutSimulateMidWrite(module.id, offset: 0, totalBytes: 256)
                        let snap = try session.powerCutSnapshot(module.id)
                        return (res, snap)
                    }) { (res, snap) in
                        lastTestResult = res
                        snapshot = snap
                        statusNote = "写入 \(res.bytesWritten)/\(res.bytesExpected) B 时断电（\(res.integrityState.title)），CRC \(String(format: "%08X", res.actualCRC))。"
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!model.available || model.busy)

                Button("上电并回滚恢复") {
                    model.boardAction({ try $0.powerCutRestoreBaseline(module.id) }) { snap in
                        snapshot = snap
                        statusNote = "已上电并恢复断电前一致快照（CRC \(String(format: "%08X", snap.currentCRC))）。"
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!model.available || model.busy)

                Button("FatFs 恢复测试") {
                    model.boardAction({ try $0.powerCutRunFatFsRecovery(module.id) }) { rep in
                        fatFsRecovery = rep
                        statusNote = rep.afterRecoveryValid && !rep.afterCutValid
                            ? "FatFs 掉电破坏已检出（\(rep.afterCutIssues.count) 项异常），从 FAT1 同步恢复 \(rep.repairedBytes) B 后校验通过。"
                            : "FatFs 恢复测试完成（恢复后状态：\(rep.afterRecoveryValid ? "通过" : "异常")）。"
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!model.available || model.busy)
            }

            if !statusNote.isEmpty {
                Text(statusNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            cutPercent = config.cutAtPercent
            corruptionMode = config.corruptionMode
            if model.available { refresh() }
        }
    }

    private func refresh() {
        model.boardAction({ try $0.powerCutSnapshot(module.id) }) { snap in
            snapshot = snap
        }
    }
}

import LabCore
import SwiftUI

struct MotorEncoderFields: View {
    @Binding var config: MotorEncoderConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Picker("传感器类型", selection: $config.sensorKind) {
                ForEach(MotorEncoderKind.allCases) { kind in
                    Text(kind.shortLabel).tag(kind)
                }
            }.pickerStyle(.segmented)
            Picker("关联电机通道", selection: $config.channel) {
                ForEach(DCMotorChannel.allCases) { ch in
                    Text(ch.title).tag(ch)
                }
            }.pickerStyle(.segmented)
            HStack(spacing: 8) {
                Text(config.sensorKind == .abQuadrature ? "A 相" : "霍尔信号").font(.caption)
                TextField("PB8", text: $config.pinA).frame(width: 68)
                if config.sensorKind == .abQuadrature {
                    Text("B 相").font(.caption)
                    TextField("PB9", text: $config.pinB).frame(width: 68)
                }
                Text("Z 相（选填）").font(.caption)
                TextField("留空", text: $config.pinZ).frame(width: 68)
            }
            Stepper("基础线数：\(config.pulsesPerRev) PPR", value: $config.pulsesPerRev, in: 1...2_048)
            Toggle("安装于电机转子端（乘以减速比）", isOn: $config.mountedOnRotor)
            Toggle("反转 A/B 相序极性", isOn: $config.invertDirection)
            Text("需先在相同通道接入已启用的直流减速电机；转动时自动驱动 GPIO 电平并输出正交/霍尔脉冲。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct MotorEncoderCard: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: MotorEncoderSnapshot?

    private var config: MotorEncoderConfiguration {
        module.motorEncoder ?? MotorEncoderConfiguration()
    }

    var body: some View {
        let dir = snapshot?.direction ?? .stopped
        let dirColor: Color = dir == .cw ? .green : dir == .ccw ? .blue : dir == .unknown ? .orange : .secondary
        let rpmText = snapshot?.measuredRPMText ?? "+0.0 RPM"
        let count = snapshot?.signedCount ?? 0
        let freq = snapshot?.frequencyHz ?? 0
        let ppr = snapshot?.effectivePPR ?? config.pulsesPerRev
        let aHi = snapshot?.aHigh ?? false
        let bHi = snapshot?.bHigh ?? false
        let zHi = snapshot?.zHigh ?? false

        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(rpmText).font(.title3.bold().monospacedDigit())
                Text(dir.title)
                    .font(.caption.bold())
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(dirColor.opacity(0.15), in: Capsule())
                    .foregroundStyle(dirColor)
                Spacer()
                Button("刷新") { refresh() }.controlSize(.small)
                Button("清零") { resetEncoder() }.controlSize(.small)
            }.disabled(!model.available || model.busy)

            HStack(spacing: 10) {
                Text("计数 \(count)")
                Text("频率 \(freq) Hz")
                Text("等效 \(ppr) PPR")
                Spacer()
                if !config.pinZ.isEmpty {
                    Text("Z 脉冲 \(snapshot?.indexCount ?? 0)").foregroundStyle(.secondary)
                }
            }.font(.caption.monospacedDigit())

            HStack(spacing: 8) {
                levelPill("A", high: aHi)
                if config.sensorKind == .abQuadrature {
                    levelPill("B", high: bHi)
                }
                if !config.pinZ.isEmpty {
                    levelPill("Z", high: zHi)
                }
                Spacer()
                Button("正步 +4") { pulse(4) }.controlSize(.mini)
                if config.sensorKind == .abQuadrature {
                    Button("反步 -4") { pulse(-4) }.controlSize(.mini)
                }
            }.disabled(!model.available || model.busy)
        }
        .onChange(of: model.available) { _, on in
            if !on { snapshot = nil }
        }
    }

    private func levelPill(_ label: String, high: Bool) -> some View {
        Text("\(label): \(high ? "1" : "0")")
            .font(.caption2.monospaced().bold())
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background((high ? Color.green : Color.secondary).opacity(0.15), in: Capsule())
            .foregroundStyle(high ? .green : .secondary)
    }

    private func refresh() {
        model.boardAction({ try $0.motorEncoderSnapshot(module.id) }) { snap in
            snapshot = snap
        }
    }

    private func pulse(_ steps: Int) {
        model.boardAction({ session in
            try session.motorEncoderPulseSteps(module.id, steps: steps)
            return try session.motorEncoderSnapshot(module.id)
        }) { snap in
            snapshot = snap
        }
    }

    private func resetEncoder() {
        model.boardAction({ session in
            try session.motorEncoderReset(module.id)
            return try session.motorEncoderSnapshot(module.id)
        }) { snap in
            snapshot = snap
        }
    }
}

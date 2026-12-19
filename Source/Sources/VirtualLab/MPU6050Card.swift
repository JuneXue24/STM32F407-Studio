import LabCore
import SwiftUI

struct MPU6050Fields: View {
    @Binding var config: MPU6050Configuration

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("I²C 地址")
                Picker("I²C 地址", selection: $config.address) {
                    Text("0x68 (AD0=LOW)").tag(0x68)
                    Text("0x69 (AD0=HIGH)").tag(0x69)
                }.labelsHidden()
            }
            Text("J11   PB10 / SCL   PB11 / SDA（可与 TMP102、INA219、ADXL345 共享 I²C2 总线）")
                .font(.caption.monospaced()).foregroundStyle(.secondary)
            HStack {
                Text("加速度量程")
                Picker("加速度量程", selection: $config.accelRange) {
                    ForEach(MPU6050AccelRange.allCases) { r in Text(r.title).tag(r) }
                }.pickerStyle(.segmented).labelsHidden()
            }
            HStack {
                Text("陀螺仪量程")
                Picker("陀螺仪量程", selection: $config.gyroRange) {
                    ForEach(MPU6050GyroRange.allCases) { r in Text(r.title).tag(r) }
                }.pickerStyle(.segmented).labelsHidden()
            }
            Stepper("运动中断阈值（MOT_THR）：\(config.motionThresholdMG) mg", value: $config.motionThresholdMG, in: 0...8160, step: 64)
            HStack {
                Text("INT 中断引脚（选填）")
                TextField("PB4", text: $config.intPin).frame(width: 80)
            }
            Text("INT 用于向 STM32 输出 DATA_RDY / MOT_INT 运动中断，留空表示仅 I²C 轮询。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct MPU6050Card: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: MPU6050Snapshot?
    @StudioState private var pitchDraft: Double
    @StudioState private var rollDraft: Double
    @StudioState private var yawDraft: Double
    @StudioState private var gzDraft: Double
    @StudioState private var editingPose = false

    private var config: MPU6050Configuration {
        module.mpu6050 ?? MPU6050Configuration()
    }

    init(model: LabModel, module: ModuleSpec) {
        self.model = model
        self.module = module
        let c = module.mpu6050 ?? MPU6050Configuration()
        _pitchDraft = StudioState(initialValue: Double(c.pitchDeg))
        _rollDraft = StudioState(initialValue: Double(c.rollDeg))
        _yawDraft = StudioState(initialValue: Double(c.yawDeg))
        _gzDraft = StudioState(initialValue: Double(c.gzDeciDPS) / 10.0)
    }

    var body: some View {
        let pitch = editingPose ? Int(pitchDraft.rounded()) : (snapshot?.pitchDeg ?? config.pitchDeg)
        let roll = editingPose ? Int(rollDraft.rounded()) : (snapshot?.rollDeg ?? config.rollDeg)
        let yaw = editingPose ? Int(yawDraft.rounded()) : (snapshot?.yawDeg ?? config.yawDeg)
        let grav = MPU6050Codec.gravityFromAttitude(pitchDeg: Double(pitch), rollDeg: Double(roll))
        let ax = snapshot?.axMG ?? grav.axMG
        let ay = snapshot?.ayMG ?? grav.ayMG
        let az = snapshot?.azMG ?? grav.azMG

        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Pitch \(pitch)° · Roll \(roll)° · Yaw \(yaw)°")
                    .font(.headline.monospacedDigit())
                Spacer()
                Button("刷新") { refresh() }.controlSize(.small)
                Button("复位") { resetSensor() }.controlSize(.small)
            }.disabled(!model.available || model.busy)

            HStack(spacing: 8) {
                Text(String(format: "Acc (%+.2f, %+.2f, %+.2f) g", Double(ax) / 1000.0, Double(ay) / 1000.0, Double(az) / 1000.0))
                if let snap = snapshot {
                    Text(snap.temperatureText)
                }
                if snapshot?.motionDetected == true {
                    Text("MOT 运动中断")
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Color.orange.opacity(0.18), in: Capsule())
                        .foregroundStyle(.orange)
                }
                if !config.intPin.isEmpty {
                    Text("INT \(config.intPin) \(snapshot?.intHigh == true ? "高" : "低")")
                }
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)

            HStack(spacing: 6) {
                Text("姿态预设").font(.caption)
                Spacer()
                Button("水平") { applyAttitude(0, 0, 0) }.controlSize(.mini)
                Button("仰角 30°") { applyAttitude(30, 0, yaw) }.controlSize(.mini)
                Button("右倾 45°") { applyAttitude(0, 45, yaw) }.controlSize(.mini)
                Button("倒置") { applyAttitude(0, 180, yaw) }.controlSize(.mini)
            }.disabled(!model.available || model.busy)

            VStack(alignment: .leading, spacing: 4) {
                angleSlider("Pitch", value: $pitchDraft, range: -90...90)
                angleSlider("Roll", value: $rollDraft, range: -180...180)
                angleSlider("Yaw", value: $yawDraft, range: -180...180)
            }.disabled(!model.available || model.busy)

            Divider()

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(String(format: "Z 轴角速度 Gz：%.1f °/s", gzDraft)).font(.caption.monospacedDigit())
                    Spacer()
                    Button("静止") { gzDraft = 0; applyGyro(0, 0, 0) }.controlSize(.mini)
                    Button("+90°/s") { gzDraft = 90; applyGyro(0, 0, 900) }.controlSize(.mini)
                    Button("-90°/s") { gzDraft = -90; applyGyro(0, 0, -900) }.controlSize(.mini)
                }
                Slider(value: $gzDraft, in: -250...250, step: 5, onEditingChanged: { editing in
                    if !editing {
                        applyGyro(0, 0, Int((gzDraft * 10.0).rounded()))
                    }
                })
                HStack(spacing: 8) {
                    Button("触发运动冲击中断 (+1.5g)") { triggerShock(1500) }.controlSize(.small)
                    Button("清除中断锁存") { clearInterrupt() }.controlSize(.small)
                }
            }.disabled(!model.available || model.busy)

            if let snap = snapshot {
                Text(String(format: "0x%02X · %@ / %@ · INT_STAT 0x%02X · 读 %d · 写 %d · 中断 %d",
                            config.address, snap.accelRange.title, snap.gyroRange.title,
                            snap.intStatus, snap.readCount, snap.writeCount, snap.interruptCount))
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .onChange(of: model.available) { _, on in
            if !on {
                snapshot = nil
                pitchDraft = Double(config.pitchDeg)
                rollDraft = Double(config.rollDeg)
                yawDraft = Double(config.yawDeg)
                gzDraft = Double(config.gzDeciDPS) / 10.0
            }
        }
    }

    private func angleSlider(_ label: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.caption.monospaced()).frame(width: 36, alignment: .leading)
            Slider(value: value, in: range, step: 1, onEditingChanged: { editing in
                editingPose = editing
                if !editing {
                    applyAttitude(Int(pitchDraft.rounded()), Int(rollDraft.rounded()), Int(yawDraft.rounded()))
                }
            })
            Text(String(format: "%+4d°", Int(value.wrappedValue.rounded())))
                .font(.caption2.monospacedDigit()).frame(width: 42, alignment: .trailing)
        }
    }

    private func syncFrom(_ snap: MPU6050Snapshot) {
        snapshot = snap
        pitchDraft = Double(snap.pitchDeg)
        rollDraft = Double(snap.rollDeg)
        yawDraft = Double(snap.yawDeg)
        gzDraft = Double(snap.gzDeciDPS) / 10.0
    }

    private func refresh() {
        model.boardAction({ try $0.mpu6050Snapshot(module.id) }) { syncFrom($0) }
    }

    private func applyAttitude(_ pitch: Int, _ roll: Int, _ yaw: Int) {
        pitchDraft = Double(pitch); rollDraft = Double(roll); yawDraft = Double(yaw)
        model.boardAction({ session in
            try session.mpu6050SetAttitude(module.id, pitchDeg: pitch, rollDeg: roll, yawDeg: yaw)
            return try session.mpu6050Snapshot(module.id)
        }) { syncFrom($0) }
    }

    private func applyGyro(_ gx: Int, _ gy: Int, _ gz: Int) {
        model.boardAction({ session in
            try session.mpu6050SetGyro(module.id, gxDeciDPS: gx, gyDeciDPS: gy, gzDeciDPS: gz)
            return try session.mpu6050Snapshot(module.id)
        }) { syncFrom($0) }
    }

    private func triggerShock(_ impulseMG: Int) {
        model.boardAction({ session in
            try session.mpu6050TriggerShock(module.id, impulseMG: impulseMG)
            return try session.mpu6050Snapshot(module.id)
        }) { syncFrom($0) }
    }

    private func clearInterrupt() {
        model.boardAction({ session in
            try session.mpu6050ClearInterrupt(module.id)
            return try session.mpu6050Snapshot(module.id)
        }) { syncFrom($0) }
    }

    private func resetSensor() {
        model.boardAction({ session in
            try session.mpu6050Reset(module.id)
            return try session.mpu6050Snapshot(module.id)
        }) { syncFrom($0) }
    }
}

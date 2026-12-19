import LabCore
import SwiftUI

struct ModbusTCPFields: View {
    @Binding var config: ModbusTCPConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("设备名称").font(.caption)
                    TextField("PLC-ModbusTCP-0", text: $config.serverName)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("监听 IP").font(.caption)
                    TextField("192.168.1.60", text: $config.listenIP)
                }
            }
            HStack {
                Stepper("端口 \(config.listenPort)", value: $config.listenPort, in: 1...65535)
                Stepper("Unit ID \(config.unitId)", value: $config.unitId, in: 1...247)
            }
            Picker("应答策略", selection: $config.faultMode) {
                ForEach(ModbusTCPFaultMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            Toggle("仿真启动时自动监听", isOn: $config.autoStart)
            Text("内置 32 路线圈、32 路离散输入、32 保持寄存器与 32 输入寄存器，支持标准 MBAP (无 CRC) 与功能码 0x01–0x06 / 0x0F / 0x10。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct ModbusTCPCard: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: ModbusTCPSnapshot?
    @StudioState private var nextTid = 1
    @StudioState private var regAddr = 0
    @StudioState private var regCount = 4
    @StudioState private var writeValue = "5000"
    @StudioState private var lastResponse = ""
    @StudioState private var onlyExceptions = false
    @StudioState private var searchQuery = ""

    private var config: ModbusTCPConfiguration {
        module.modbusTCP ?? ModbusTCPConfiguration()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerBar
            controlBar
            quickInteropSection
            if let snap = snapshot {
                registerGrid(snap)
                logSection(snap)
            }
        }
        .onAppear { if model.available { refresh() } }
        .onChange(of: model.available) { _, on in
            if on { refresh() } else { snapshot = nil; lastResponse = "" }
        }
    }

    private var headerBar: some View {
        HStack {
            if let snap = snapshot {
                Text(snap.running ? "监听中 :\(snap.listenPort)" : "已停止")
                    .font(.caption.bold())
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background((snap.running ? Color.green : Color.secondary).opacity(0.18), in: Capsule())
                    .foregroundStyle(snap.running ? .green : .secondary)
                Text("\(snap.listenIP) · Unit \(snap.unitId)")
                    .font(.caption.monospaced())
                Spacer()
                Text("请求 \(snap.requestCount) · 成功 \(snap.successCount) · 异常 \(snap.exceptionCount)")
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                Text("\(config.listenIP):\(config.listenPort) · Unit \(config.unitId)")
                    .font(.caption.monospaced()).foregroundStyle(.secondary)
                Spacer()
            }
            Button("刷新") { refresh() }
                .controlSize(.small).disabled(!model.available || model.busy)
        }
    }

    private var controlBar: some View {
        HStack(spacing: 8) {
            if snapshot?.running == true {
                Button("停止服务") {
                    runAction { try $0.modbusTCPStop(module.id) }
                }.controlSize(.small)
            } else {
                Button("启动监听") {
                    runAction { try $0.modbusTCPStart(module.id) }
                }.controlSize(.small)
            }
            Picker("故障", selection: Binding(
                get: { snapshot?.faultMode ?? config.faultMode },
                set: { mode in runAction { try $0.modbusTCPSetFaultMode(module.id, mode: mode) } }
            )) {
                ForEach(ModbusTCPFaultMode.allCases) { m in Text(m.title).tag(m) }
            }.labelsHidden().controlSize(.small).frame(maxWidth: 160)
            Spacer()
            Button("重置") {
                runAction { try $0.modbusTCPReset(module.id) }
            }.controlSize(.small)
        }.disabled(!model.available || model.busy)
    }

    private var quickInteropSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Stepper("地址 \(regAddr)", value: $regAddr, in: 0...31).controlSize(.small)
                Stepper("数量 \(regCount)", value: $regCount, in: 1...8).controlSize(.small)
                TextField("写入值", text: $writeValue).textFieldStyle(.roundedBorder).frame(width: 72)
            }
            HStack(spacing: 6) {
                Button("FC03 读保持") { sendFC03() }
                Button("FC04 读输入") { sendFC04() }
                Button("FC06 写寄存器") { sendFC06() }
                Button("FC05 翻转线圈") { sendFC05Toggle() }
            }.controlSize(.small)
            if !lastResponse.isEmpty {
                Text(lastResponse).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(2)
            }
        }.disabled(!model.available || model.busy)
    }

    private func registerGrid(_ snap: ModbusTCPSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("常用过程寄存器 (HR0–3 / IR0–3) 与线圈 (C0–3)").font(.caption.bold())
            HStack(spacing: 8) {
                ForEach(0..<4, id: \.self) { idx in
                    Toggle("C\(idx)", isOn: Binding(
                        get: { snap.coils[idx] },
                        set: { val in runAction { try $0.modbusTCPSetCoil(module.id, address: idx, value: val) } }
                    )).toggleStyle(.button).controlSize(.mini)
                }
            }.disabled(!model.available || model.busy)
            Text(String(format: "HR0..3: %d, %d, %d, %d  |  IR0..3: %d, %d, %d, %d",
                        snap.holdingRegisters[0], snap.holdingRegisters[1], snap.holdingRegisters[2], snap.holdingRegisters[3],
                        snap.inputRegisters[0], snap.inputRegisters[1], snap.inputRegisters[2], snap.inputRegisters[3]))
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
        }
    }

    private func logSection(_ snap: ModbusTCPSnapshot) -> some View {
        let filtered = ModbusTCPCodec.filterLogs(snap.logs, onlyExceptions: onlyExceptions, query: searchQuery)
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("MBAP 事务日志 (\(filtered.count))").font(.caption.bold())
                Toggle("仅异常", isOn: $onlyExceptions).controlSize(.mini)
                TextField("过滤 TID/功能码/HEX", text: $searchQuery).textFieldStyle(.roundedBorder).frame(maxWidth: 150)
                Spacer()
                Button("清空") { runAction { try $0.modbusTCPClearLog(module.id) } }
                    .controlSize(.mini).disabled(!model.available || model.busy)
            }
            ForEach(filtered.suffix(8).reversed()) { rec in
                HStack(spacing: 6) {
                    Text("#\(rec.sequence) TID:\(rec.transactionId)").font(.caption2.monospaced())
                    Text(rec.functionName).font(.caption2.bold())
                    Text(rec.statusText)
                        .font(.caption2)
                        .foregroundStyle(rec.isException ? .red : .green)
                    Spacer()
                    Text(rec.responseHex == "-" ? "—" : rec.responseHex)
                        .font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }

    private func refresh() {
        model.boardAction({ try $0.modbusTCPSnapshot(module.id) }) { snapshot = $0 }
    }

    private func runAction(_ op: @escaping (LabSession) throws -> Void) {
        model.boardAction({ session -> ModbusTCPSnapshot in
            try op(session)
            return try session.modbusTCPSnapshot(module.id)
        }) { snapshot = $0 }
    }

    private func executeFrame(_ frame: Data, label: String) {
        model.boardAction({ session -> (Data, ModbusTCPSnapshot) in
            let resp = try session.modbusTCPExecuteFrame(module.id, request: frame)
            let snap = try session.modbusTCPSnapshot(module.id)
            return (resp, snap)
        }) { (resp, snap) in
            snapshot = snap
            lastResponse = "\(label) -> " + NetworkAssistantCodec.formatHex(resp)
        }
    }

    private func sendFC03() {
        let tid = UInt16(nextTid & 0xFFFF); nextTid += 1
        let uid = UInt8(snapshot?.unitId ?? config.unitId)
        let req = ModbusTCPCodec.buildReadHoldingRegisters(transactionId: tid, unitId: uid, start: UInt16(regAddr), count: UInt16(regCount))
        executeFrame(req, label: "FC03[\(regAddr)+\(regCount)]")
    }

    private func sendFC04() {
        let tid = UInt16(nextTid & 0xFFFF); nextTid += 1
        let uid = UInt8(snapshot?.unitId ?? config.unitId)
        let req = ModbusTCPCodec.buildReadInputRegisters(transactionId: tid, unitId: uid, start: UInt16(regAddr), count: UInt16(regCount))
        executeFrame(req, label: "FC04[\(regAddr)+\(regCount)]")
    }

    private func sendFC06() {
        guard let val = UInt16(writeValue.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            model.report(LabFailure("请输入 0–65535 之间的寄存器整数值。"))
            return
        }
        let tid = UInt16(nextTid & 0xFFFF); nextTid += 1
        let uid = UInt8(snapshot?.unitId ?? config.unitId)
        let req = ModbusTCPCodec.buildWriteSingleRegister(transactionId: tid, unitId: uid, address: UInt16(regAddr), value: val)
        executeFrame(req, label: "FC06[\(regAddr)]=\(val)")
    }

    private func sendFC05Toggle() {
        let current = snapshot?.coils[regAddr] ?? false
        let tid = UInt16(nextTid & 0xFFFF); nextTid += 1
        let uid = UInt8(snapshot?.unitId ?? config.unitId)
        let req = ModbusTCPCodec.buildWriteSingleCoil(transactionId: tid, unitId: uid, address: UInt16(regAddr), value: !current)
        executeFrame(req, label: "FC05[C\(regAddr)]=\(!current ? "ON" : "OFF")")
    }
}

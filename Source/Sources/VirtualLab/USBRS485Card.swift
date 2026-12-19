import LabCore
import SwiftUI

struct USBRS485Fields: View {
    @Binding var config: USBRS485Configuration
    private let bauds = [2400, 4800, 9600, 19200, 38400, 57600, 115200]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("挂接 RS485 总线", selection: $config.uart) {
                Text("USART1 总线").tag(1)
                Text("USART2 总线").tag(2)
            }.pickerStyle(.segmented)

            Picker("波特率", selection: $config.baudRate) {
                ForEach(bauds, id: \.self) { rate in
                    Text("\(rate) bps").tag(rate)
                }
            }

            Stepper("响应超时 \(config.responseTimeoutUS) µs",
                    value: $config.responseTimeoutUS, in: 1000...500000, step: 1000)

            Divider()

            Picker("初始异常注入", selection: $config.faultMode) {
                ForEach(RS485FaultMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            Text(config.faultMode.detail).font(.caption).foregroundStyle(.secondary)

            if config.faultMode != .none {
                Toggle("单次触发后自动恢复正常", isOn: $config.faultOneShot)
                if config.faultMode == .delay {
                    Stepper("附加延迟 \(config.faultDelayUS) µs",
                            value: $config.faultDelayUS, in: 100...500000, step: 500)
                }
                if config.faultMode == .noise || config.faultMode == .collision {
                    Stepper(String(format: "干扰字节 0x%02X", config.faultNoiseByte),
                            value: $config.faultNoiseByte, in: 0...255)
                }
            }
            Text("需先在同 USART 接入 MAX3485 / SP3485 收发器，可与多台不同地址的 RS485 从站组网。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct USBRS485Card: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: USBRS485Snapshot?
    @StudioState private var targetSlave = 1
    @StudioState private var functionCode = 3
    @StudioState private var startReg = 0
    @StudioState private var regCount = 2
    @StudioState private var writeHex = "012C"
    @StudioState private var rawHex = ""
    @StudioState private var faultMode: RS485FaultMode
    @StudioState private var faultOneShot: Bool
    @StudioState private var faultDelayUS: Int
    @StudioState private var faultNoiseByte: Int
    @StudioState private var showFrames = false

    init(model: LabModel, module: ModuleSpec) {
        self.model = model
        self.module = module
        let cfg = module.usbRS485 ?? USBRS485Configuration()
        _faultMode = StudioState(initialValue: cfg.faultMode)
        _faultOneShot = StudioState(initialValue: cfg.faultOneShot)
        _faultDelayUS = StudioState(initialValue: cfg.faultDelayUS)
        _faultNoiseByte = StudioState(initialValue: cfg.faultNoiseByte)
    }

    private var busSlaves: [ModuleSpec] {
        let port = module.usbRS485?.uart ?? module.uart
        return model.modules.filter { $0.enabled && $0.kind == .modbusTempHumidity && ($0.modbusSlave?.uart ?? $0.uart) == port }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("虚拟主站 · \(faultMode.title)").font(.subheadline.bold())
                Spacer()
                Button("刷新") { refresh() }.controlSize(.small)
                Button("清零") { resetMaster() }.controlSize(.small)
            }.disabled(!model.available || model.busy)

            if let snap = snapshot {
                HStack(spacing: 12) {
                    Text("发帧 \(snap.txFrames)")
                    Text("收帧 \(snap.rxFrames)")
                    Text("超时 \(snap.timeouts)").foregroundStyle(snap.timeouts > 0 ? .orange : .primary)
                    Text("CRC 错 \(snap.crcErrors)").foregroundStyle(snap.crcErrors > 0 ? .red : .primary)
                    Text("异常注入 \(snap.injectedFaults)").foregroundStyle(snap.injectedFaults > 0 ? .purple : .primary)
                }.font(.caption.monospacedDigit())

                if !snap.activeNodes.isEmpty {
                    let list = snap.activeNodes.map { String(format: "0x%02X", $0) }.joined(separator: "  ")
                    Text("在线节点  \(list)").font(.caption.monospaced()).foregroundStyle(.green)
                }
            } else {
                Text(model.available ? "点击「刷新」或发帧查看总线状态" : "加载固件后可作为虚拟主站轮询总线与注入异常")
                    .font(.caption).foregroundStyle(.secondary)
            }

            // 多设备组网快捷轮询
            if !busSlaves.isEmpty {
                HStack {
                    Text("总线从站 \(busSlaves.count) 台").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("一键轮询全部从站") { pollAllSlaves() }.controlSize(.small)
                }.disabled(!model.available || model.busy)
            }

            Divider()

            // Modbus RTU 虚拟主站发帧
            HStack(spacing: 6) {
                Stepper("站 \(targetSlave)", value: $targetSlave, in: 1...247).frame(width: 110)
                Picker("功能码", selection: $functionCode) {
                    Text("03 读保持").tag(3)
                    Text("04 读输入").tag(4)
                    Text("06 写单字").tag(6)
                }.labelsHidden().frame(width: 100)
                TextField("起始", value: $startReg, format: .number).frame(width: 44)
                if functionCode == 6 {
                    TextField("HEX", text: $writeHex).frame(width: 60)
                } else {
                    TextField("数", value: $regCount, format: .number).frame(width: 40)
                }
                Button("发送") { sendModbus() }.controlSize(.small)
            }.disabled(!model.available || model.busy)

            HStack {
                TextField("自定义 HEX 帧（如 01 03 00 00 00 02 C4 0B）", text: $rawHex)
                Button("发原始帧") { sendRawHex() }.controlSize(.small)
            }.disabled(!model.available || model.busy)

            Divider()

            // 异常注入控制
            HStack {
                Picker("异常注入", selection: $faultMode) {
                    ForEach(RS485FaultMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }.labelsHidden()
                Toggle("单次", isOn: $faultOneShot).toggleStyle(.checkbox)
                Button("应用") { applyFault() }.controlSize(.small)
                Button("注入噪声") { injectNoise() }.controlSize(.small)
            }.disabled(!model.available || model.busy)

            if let snap = snapshot, !snap.frames.isEmpty {
                DisclosureGroup("总线监控帧（\(snap.frames.count)）", isExpanded: $showFrames) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(snap.frames.suffix(12).reversed()) { frame in
                            HStack(alignment: .top) {
                                Text(String(format: "%.2f ms", Double(frame.timeNS) / 1_000_000.0))
                                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                Text(frame.sourceTitle).font(.caption2.bold())
                                Text(frame.summary).font(.caption2)
                                Spacer()
                                if !frame.hexText.isEmpty {
                                    Text(frame.hexText).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                    }.padding(.top, 4)
                }.font(.caption)
            }
        }
        .onChange(of: model.available) { _, on in if !on { snapshot = nil } }
    }

    private func refresh() {
        model.boardAction({ try $0.usbRS485Snapshot(module.id) }) { snap in
            snapshot = snap
            faultMode = snap.faultMode
            faultOneShot = snap.faultOneShot
        }
    }

    private func sendModbus() {
        do {
            let frame: Data
            switch functionCode {
            case 3: frame = try ModbusMasterFrameBuilder.readHoldingRegisters(slave: targetSlave, start: startReg, count: regCount)
            case 4: frame = try ModbusMasterFrameBuilder.readInputRegisters(slave: targetSlave, start: startReg, count: regCount)
            case 6:
                guard let val = UInt16(writeHex.trimmingCharacters(in: .whitespaces), radix: 16) else {
                    throw LabFailure("请输入 4 位十六进制寄存器值。")
                }
                frame = try ModbusMasterFrameBuilder.writeSingleRegister(slave: targetSlave, address: startReg, value: val)
            default:
                return
            }
            model.boardAction({ session in
                try session.usbRS485Send(module.id, data: frame)
                try session.advance(milliseconds: 10)
                return try session.usbRS485Snapshot(module.id)
            }) { snapshot = $0 }
        } catch { model.report(error) }
    }

    private func sendRawHex() {
        do {
            let data = try LineEnding.none.decodeHex(rawHex, maximum: 256)
            guard !data.isEmpty else { throw LabFailure("请输入要发送的 HEX 字节。") }
            model.boardAction({ session in
                try session.usbRS485Send(module.id, data: data)
                try session.advance(milliseconds: 10)
                return try session.usbRS485Snapshot(module.id)
            }) { snapshot = $0 }
        } catch { model.report(error) }
    }

    private func pollAllSlaves() {
        let addresses = busSlaves.compactMap { $0.modbusSlave?.slaveAddress }.sorted()
        guard !addresses.isEmpty else { return }
        model.boardAction({ session in
            for addr in addresses {
                let req = try ModbusMasterFrameBuilder.readHoldingRegisters(slave: addr, start: 0, count: 2)
                try session.usbRS485Send(module.id, data: req)
                try session.advance(milliseconds: 10)
            }
            return try session.usbRS485Snapshot(module.id)
        }) { snapshot = $0 }
    }

    private func applyFault() {
        model.boardAction({ session in
            try session.usbRS485SetFault(module.id, mode: faultMode, oneShot: faultOneShot, delayUS: faultDelayUS, noiseByte: faultNoiseByte)
            return try session.usbRS485Snapshot(module.id)
        }) { snapshot = $0 }
    }

    private func injectNoise() {
        let byte = UInt8(faultNoiseByte & 0xFF)
        model.boardAction({ session in
            try session.usbRS485InjectNoise(module.id, data: Data([byte, byte]))
            try session.advance(milliseconds: 5)
            return try session.usbRS485Snapshot(module.id)
        }) { snapshot = $0 }
    }

    private func resetMaster() {
        model.boardAction({ session in
            try session.usbRS485Reset(module.id)
            return try session.usbRS485Snapshot(module.id)
        }) { snapshot = $0 }
    }
}

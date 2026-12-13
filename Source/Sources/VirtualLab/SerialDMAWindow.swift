import LabCore
import SwiftUI

struct SerialDMAWindow: View {
    @ObservedObject var model: LabModel
    @State private var reading: SerialDMAState?
    @State private var failure = ""
    @State private var follow = true
    @State private var manual = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("串口", selection: $model.dmaPort) {
                    Text("USART1").tag(1)
                    Text("USART2").tag(2)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 180)
                Spacer()
                if !model.available {
                    Button("打开循环接收实验") { model.example(.idle) }
                    Button("载入固件") { model.load() }.disabled(model.firmware == nil)
                } else {
                    Toggle("自动刷新", isOn: $follow)
                    Button("刷新") { manual += 1 }
                    if model.isRunning {
                        Button("暂停") { model.pause() }
                    } else {
                        Button("推进 2 ms") { model.advanceFirmware(milliseconds: 2) }
                        Button("运行") { model.run() }
                    }
                    Button("停止") { model.stop() }
                }
            }.controlSize(.small).disabled(model.busy).padding(12).studioGlass()
            if let error = model.errorText {
                HStack {
                    Text(error).foregroundStyle(.red)
                    Button("关闭") { model.dismissError() }
                }
            }
            if !failure.isEmpty { Text(failure).foregroundStyle(.red) }
            if model.available {
                if let reading, reading.uart == model.dmaPort {
                    ReceiverPanel(state: reading, fields: model.terminals[model.dmaPort-1])
                        .id(model.dmaPort)
                } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
                DMAInput(model: model, uart: model.dmaPort, fields: model.terminals[model.dmaPort-1])
            } else {
                ContentUnavailableView("观察固件怎样接收一帧数据", systemImage: "rectangle.connected.to.line.below",
                    description: Text("打开循环接收实验 → 载入固件 → 发送并推进。\n也可以载入自己的固件，查看 USART1 或 USART2 的 DMA 接收缓冲区。"))
            }
        }
        .padding(16).background { StudioBackdrop() }
        .onChange(of: model.available) { _, _ in reading = nil; failure = "" }
        .task(id: "\(model.dmaPort)-\(model.state.rawValue)-\(manual)-\(follow)") {
            let port = model.dmaPort
            guard model.available else { return }
            repeat {
                if !model.busy {
                    do {
                        let next = try await model.worker.run(priority: .normal) { session in
                            try session?.serialDMA(port)
                        }
                        guard !Task.isCancelled, model.available, model.dmaPort == port else { return }
                        reading = next
                        failure = ""
                    } catch {
                        guard !Task.isCancelled else { return }
                        failure = error.localizedDescription
                    }
                    if !follow { return }
                }
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            } while !Task.isCancelled
        }
    }

    static func checkRendering() -> Bool {
        let sample = "2 134219009 16 8 1073811460 536871168 0 8212 64 8 0 0 0 0 010300000002C40B0000000000000000|1 1010000 2 8 8 1 010300000002C40B"
        guard let state = try? SerialDMAState(uart: 1, report: sample) else { return false }
        let view = ReceiverPanel(state: state, fields: SerialFields()).frame(width: 950, height: 490)
        return ImageRenderer(content: view).cgImage != nil
    }
}

private struct DMAInput: View {
    @ObservedObject var model: LabModel
    let uart: Int
    @ObservedObject var fields: SerialFields

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Menu("填入示例") {
                    Button("8 字节 · Modbus RTU") { fill("01 03 00 00 00 02 C4 0B", hex: true) }
                    Button("8 字节 · 文本") { fill("12345678", hex: false) }
                    Button("20 字节 · 观察回绕") { fill("0123456789ABCDEFGHIJ", hex: false) }
                }.fixedSize()
                TextField("向 USART\(uart) 发送数据", text: $fields.command).onSubmit(send)
                Toggle("HEX", isOn: $fields.hexMode).toggleStyle(.button)
                Picker("换行", selection: $fields.ending) {
                    ForEach(LineEnding.allCases) { Text($0.rawValue).tag($0) }
                }.labelsHidden().frame(width: 85)
                Button(model.isRunning ? "发送" : "发送并推进 10 ms", action: send)
                    .buttonStyle(.glassProminent).disabled(fields.command.isEmpty || model.busy)
            }
            Text("这里只显示固件收到的数据。发送区与双串口助手同步。长帧或低波特率可继续推进，直到出现 IDLE。")
                .font(.caption).foregroundStyle(.secondary)
        }.controlSize(.small).padding(10).studioGlass()
    }

    private func fill(_ text: String, hex: Bool) {
        fields.hexMode = hex
        fields.ending = .none
        fields.command = text
    }

    private func send() {
        guard !fields.command.isEmpty, !model.busy else { return }
        model.send(fields.command, uart: uart, hexMode: fields.hexMode, ending: fields.ending,
                   advanceMS: model.isRunning ? nil : 10)
    }
}

private struct ReceiverPanel: View {
    let state: SerialDMAState
    @ObservedObject var fields: SerialFields
    @State private var mode = 0

    var body: some View {
        HSplitView {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(state.stream.name + " · CH\(state.channel)").font(.headline)
                        Spacer()
                        Text(state.circular ? "循环" : "普通")
                        Text(state.enabled ? "已使能" : "未使能").foregroundStyle(Studio.accent)
                    }
                    HStack(alignment: .firstTextBaseline) {
                        Text("NDTR").foregroundStyle(.secondary)
                        Text("\(state.remaining)").font(.largeTitle.monospacedDigit().bold())
                        Text("/ \(state.capacity)").foregroundStyle(.secondary)
                        Spacer()
                        Text("回绕 \(state.wraps) 次")
                    }
                    ProgressView(value: Double(max(0, state.capacity-state.remaining)),
                                 total: Double(max(1,state.capacity))).tint(Studio.accent)
                    Text("累计搬运 \(state.received) B · 等待分帧 \(state.pending) B")
                    Text(String(format: "PAR 0x%08X   M0AR 0x%08X", state.peripheral, state.memory))
                        .font(.callout.monospaced()).textSelection(.enabled)
                    if !state.bytes.isEmpty {
                        Divider()
                        Text("SRAM · 高亮下一写入位置").font(.headline)
                        ForEach(Array(stride(from: 0, to: state.bytes.count, by: 8)), id: \.self) { row in
                            memoryRow(row)
                        }
                        if state.capacity > 64 { Text("仅预览写入位置附近的 64 B。").font(.caption) }
                    }
                    ForEach(state.warnings, id: \.self) { text in
                        Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minWidth: 370, idealWidth: 428).panelCard()
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("IDLE 帧 · \(state.frames.count)").font(.headline)
                    Spacer()
                    Text(state.idleEnabled ? "IDLEIE 开" : "IDLEIE 关").foregroundStyle(.secondary)
                }
                Picker("解析", selection: $mode) {
                    Text("HEX").tag(0)
                    Text("文本").tag(1)
                    Text("Modbus RTU").tag(2)
                }.labelsHidden().pickerStyle(.segmented)
                if state.frames.isEmpty {
                    ContentUnavailableView("等待固件读取 IDLE", systemImage: "waveform",
                        description: Text("请先发送数据。程序须在中断或轮询中读取 SR，随后读取 DR 清除标志。"))
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(state.frames) { frame in frameCard(frame) }
                        }
                    }
                }
                Text("时间为固件读取 SR 发现 IDLE 的仿真时刻。最近 32 帧，每帧保留前 128 B。")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(.leading, 12).frame(minWidth: 360)
        }
    }

    private func memoryRow(_ row: Int) -> some View {
        HStack(spacing: 5) {
            Text(String(format: "%08X", state.memory + UInt32(state.first+row))).foregroundStyle(.secondary)
            ForEach(row..<min(row+8, state.bytes.count), id: \.self) { i in
                let next = state.cursor == state.first+i
                Text(String(format: "%02X", Int(state.bytes[i])))
                    .frame(width: 25,height: 23)
                    .background(next ? Studio.accent.opacity(0.32) : Color.secondary.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 5))
            }
        }.font(.caption.monospaced())
    }

    private func frameCard(_ frame: IdleFrame) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("#\(frame.id) · \(frame.count) B").bold()
                Text("NDTR \(frame.remaining)")
                Spacer()
                Text("\(frame.time) ns").font(.caption.monospacedDigit())
            }
            if frame.count == 0 {
                Text("没有已记录的 DMA 字节。").foregroundStyle(.secondary)
            } else {
                Text(mode == 1 ? fields.codec.decode(frame.bytes) : SerialBytes.hex(frame.bytes))
                    .font(.callout.monospaced()).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if mode == 2 { Text(frame.modbus).font(.callout) }
                if frame.count > frame.bytes.count { Text("仅展示前 128 B").foregroundStyle(.orange) }
            }
            Text("Stream\(frame.stream) · " + (frame.interruptEnabled ? "IDLEIE 开" : "轮询"))
                .font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).panelCard()
    }
}

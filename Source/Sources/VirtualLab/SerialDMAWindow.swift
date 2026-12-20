import LabCore
import SwiftUI
import UniformTypeIdentifiers

struct SerialDMAWindow: View {
    @ObservedObject var model: LabModel
    private enum Page: String { case receive, transmit, timeline }
    @StudioState private var page = Page.receive
    @StudioState private var gateDemo = false
    @StudioState private var transmission: SerialTransmit?
    @StudioState private var diagnosis: TransmitDiagnosis?
    @StudioState private var diagnosisError: String?
    @StudioState private var flow: DMAFlow?
    @StudioState private var flowCorrelation: DMAFlowCorrelationSnapshot?
    @StudioState private var reading: SerialDMAState?
    @StudioState private var timing: SerialTiming?
    @StudioState private var timingPort = 0
    @StudioState private var failure = ""
    @StudioState private var follow = true
    @StudioState private var manual = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("串口", selection: $model.dmaPort) {
                    Text("USART1").tag(1)
                    Text("USART2").tag(2)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 180)
                if model.available {
                    Picker("查看", selection: $page) {
                        Text("接收缓冲区").tag(Page.receive)
                        Text("发送检查").tag(Page.transmit)
                        Text("传输时间轴").tag(Page.timeline)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 262)
                }
                Spacer()
                if !model.available {
                    Menu("更多 DMA 实验") {
                        Button(Example.transmit.rawValue) { model.example(.transmit) }
                        Button(Example.rates.rawValue) { model.example(.rates) }
                        Button(Example.flow.rawValue) { model.example(.flow) }
                    }.fixedSize()
                    Button("打开循环接收实验") { model.example(.idle) }
                    Button("载入固件") { model.load() }.disabled(model.firmware == nil)
                } else {
                    Toggle("自动刷新", isOn: $follow)
                    Button("刷新") { manual += 1 }
                    if model.isRunning {
                        Button("暂停") { model.pause() }
                    } else {
                        Button("推进 2 ms") { model.advanceFirmware(milliseconds: 2); manual += 1 }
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
                if page == .transmit, let transmission, transmission.uart == model.dmaPort {
                    if gateDemo {
                        HStack {
                            Button("按下并松开 K1") {
                                model.pulse(Board.keys[0], milliseconds: 5)
                                manual += 1
                            }
                                .buttonStyle(.glassProminent).disabled(model.busy)
                            Text("先推进 2 ms。依次按 K1，观察放行、通道错误、恢复发送和重新等待。")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    TransmitPanel(state: transmission, worker: model.worker, timing: timing,
                                  diagnosis: model.isRunning ? nil : diagnosis,
                                  diagnosisError: model.isRunning ? nil : diagnosisError).id(model.dmaPort)
                } else if page == .timeline, let flow {
                    DMAFlowPanel(flow: flow, correlation: flowCorrelation) {
                        model.boardAction({ session in
                            try session.recordIRQ(!flow.recording)
                            let updatedFlow = try session.dmaFlow()
                            let updatedCorr = try? session.dmaFlowCorrelation()
                            return (updatedFlow, updatedCorr)
                        }) { self.flow = $0.0; self.flowCorrelation = $0.1; manual += 1 }
                    }
                } else if page == .receive, let reading, reading.uart == model.dmaPort {
                    ReceiverPanel(state: reading, worker: model.worker, fields: model.terminals[model.dmaPort-1])
                        .id(model.dmaPort)
                } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
                if page != .transmit {
                    DMAInput(model: model, uart: model.dmaPort, fields: model.terminals[model.dmaPort-1],
                             timing: timingPort == model.dmaPort ? timing : nil,
                             didSend: { manual += 1 })
                }
            } else {
                ContentUnavailableView("观察 DMA 如何搬运数据", systemImage: "rectangle.connected.to.line.below",
                    description: Text("选择实验 → 载入固件 → 发送并推进。\n也可以载入自己的固件，查看 USART1 或 USART2 的 DMA 接收缓冲区。"))
            }
        }
        .padding(16).background { StudioBackdrop() }
        .onChange(of: model.firmware?.sha256, initial: true) { _, _ in
            gateDemo = model.matchesExample(.transmit)
            page = gateDemo ? .transmit : model.isFlowDemo ? .timeline : .receive
        }
        .onChange(of: model.dmaFocus) { _, _ in
            gateDemo = model.matchesExample(.transmit)
            page = gateDemo ? .transmit : model.isFlowDemo ? .timeline : .receive
        }
        .onChange(of: model.available) { _, _ in reading = nil; transmission = nil; diagnosis = nil; diagnosisError = nil; flow = nil; flowCorrelation = nil; timing = nil; failure = "" }
        .task(id: "\(page.rawValue)-\(model.dmaPort)-\(model.state.rawValue)-\(manual)-\(follow)") {
            let port = model.dmaPort
            let requestedPage = page
            let diagnose = page == .transmit && !model.isRunning
            diagnosis = nil
            diagnosisError = nil
            guard model.available else { return }
            repeat {
                if !model.busy {
                    do {
                        let next = try await model.worker.run(priority: .normal) { session in
                            let line = try session?.serialTiming(port)
                            let rx = requestedPage == .receive ? try session?.serialDMA(port) : nil
                            let tx = requestedPage == .transmit ? try session?.serialTransmit(port) : nil
                            let events = requestedPage == .timeline ? try session?.dmaFlow() : nil
                            let corr = requestedPage == .timeline ? (try? session?.dmaFlowCorrelation()) : nil
                            var finding: TransmitDiagnosis?
                            var problem: String?
                            if diagnose, let session, let tx, let line {
                                do { finding = try session.diagnosePausedTransmit(tx, timing: line) }
                                catch { problem = error.localizedDescription }
                            }
                            return (rx, tx, events, corr, line, finding, problem)
                        }
                        guard !Task.isCancelled, model.available, model.dmaPort == port else { return }
                        (reading, transmission, flow, flowCorrelation, timing, diagnosis, diagnosisError) = next
                        timingPort = port
                        failure = ""
                    } catch {
                        guard !Task.isCancelled else { return }
                        flow = nil
                        flowCorrelation = nil
                        reading = nil
                        transmission = nil
                        diagnosis = nil
                        timing = nil
                        failure = error.localizedDescription
                    }
                    if !follow { return }
                }
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            } while !Task.isCancelled
        }
    }

    static func checkRendering() -> Bool {
        let sample = "2 134219009 16 8 1073811460 536871168 0 8212 64 8 0 0 0 0 010300000002C40B0000000000000000|1 1010000 2 8 8 1 010300000002C40B 920000 0 0 2 536871168,0,16,0"
        guard let state = try? SerialDMAState(uart: 1, report: sample) else { return false }
        guard let off = try? SerialDMAState(uart: 1, report: "2 0 0 0 0 0 0 8252 128 0 0 0 0 0 - 0 -"),
              let limited = try? SerialTransmit(uart: 1, report: "134350144 7 1073811460 536872776 8252 128 8 error 7 0 536872776 134350145 -")
        else { return false }
        let offView = ReceiverPanel(state: off,worker: SessionScheduler(),fields: SerialFields()).frame(width: 900,height: 430)
        let limitedView = TransmitPanel(state: limited,worker: SessionScheduler(),timing: nil).frame(width: 810,height: 420)
        guard ImageRenderer(content: offView).cgImage != nil,
              ImageRenderer(content: limitedView).cgImage != nil else { return false }
        let txSample = "134218840 0 1073811460 536871424 8220 128 0 done 4 4 536871424 134218841 41424344"
        guard let tx = try? SerialTransmit(uart: 1, report: txSample) else { return false }
        let txView = TransmitPanel(state: tx, worker: SessionScheduler(), timing: nil).frame(width: 810, height: 420)
        let txRow = "1 done 4 4 536871424 134218841 0 100 400 41424344|2 error 4 0 536871424 100664385 500 -1 500 -"
        guard let history = try? TransmitHistory(uart: 1, report: txRow) else { return false }
        let historyView = TransmitAttemptList(history: history).frame(width: 720, height: 360)
        guard ImageRenderer(content: txView).cgImage != nil,
              ImageRenderer(content: historyView).cgImage != nil else { return false }
        let view = ReceiverPanel(state: state, worker: SessionScheduler(), fields: SerialFields()).frame(width: 950, height: 490)
        guard let feed = try? DMAFlow("1,0\n100,2,2,RX,SWITCH,8,1,1073811460,536871936\n200,2,2,IRQ,ENTER,0,0,0,0\n1010000,2,2,RX,IDLE,8,1,0,0") else { return false }
        let panel = DMAFlowPanel(flow: feed, toggle: {}).frame(width: 820, height: 390)
        guard let frame = state.frames.first, let layout = frame.layout,
              let span = try? IdleTimeline(uart: 1, frame: frame, flow: feed) else { return false }
        let bytes = IdleWriteList(layout: layout, writes: frame.writes, count: frame.count).frame(width: 810, height: 400)
        let detail = IdleEventList(snapshot: span).frame(width: 810, height: 400)
        return ImageRenderer(content: view).cgImage != nil && ImageRenderer(content: panel).cgImage != nil
            && ImageRenderer(content: detail).cgImage != nil && ImageRenderer(content: bytes).cgImage != nil
    }
}

private struct DMAInput: View {
    @ObservedObject var model: LabModel
    let uart: Int
    @ObservedObject var fields: SerialFields

    let timing: SerialTiming?
    let didSend: () -> Void

    private var plan: SerialAdvance {
        let bytes = try? fields.ending.encode(fields.command, hexMode: fields.hexMode, codec: fields.codec)
        return SerialAdvance(byteCount: bytes?.count ?? 0, settings: timing)
    }

    private var timingLabel: String {
        guard let timing, let baud = timing.baud else { return "波特率待配置 · 暂按 115200 8N1 估算" }
        return String(format: "BRR 0x%04X", Int(timing.divider)) + " · \(baud) Bd · \(timing.format)"
    }

    var body: some View {
        let estimate = plan
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Menu("填入示例") {
                    Button("8 字节 · Modbus RTU") { fill("01 03 00 00 00 02 C4 0B", hex: true) }
                    Button("8 字节 · CRC 错误") { fill("01 03 00 00 00 02 C4 0A", hex: true) }
                    Button("255 字节 · 读寄存器响应") { fill(SerialBytes.hex(IdleFrame.longResponse), hex: true) }
                    Button("2048 字节 · 观察记录覆盖") { fill(SerialBytes.hex(IdleFrame.stressBurst), hex: true) }
                    Button("8 字节 · 文本") { fill("12345678", hex: false) }
                    Button("20 字节 · 观察回绕") { fill("0123456789ABCDEFGHIJ", hex: false) }
                }.fixedSize()
                TextField("向 USART\(uart) 发送数据", text: $fields.command).onSubmit(send)
                Toggle("HEX", isOn: $fields.hexMode).toggleStyle(.button)
                Picker("换行", selection: $fields.ending) {
                    ForEach(LineEnding.allCases) { Text($0.rawValue).tag($0) }
                }.labelsHidden().frame(width: 85)
                Button(model.isRunning ? "发送" : "发送并推进约 \(estimate.milliseconds) ms", action: send)
                    .buttonStyle(.glassProminent).disabled(fields.command.isEmpty || model.busy)
            }
            HStack {
                Text(timingLabel).monospacedDigit()
                if !model.isRunning {
                    if estimate.capped {
                        Text("超过单次 10 秒上限，发送后请继续推进。").foregroundStyle(.orange)
                    } else {
                        Text("以发送前配置为准，预留空闲和处理时间。")
                    }
                }
            }.font(.caption).foregroundStyle(.secondary)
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
                   advanceForIdle: !model.isRunning)
        if !model.isRunning { didSend() }
    }
}

private struct ReceiverPanel: View {
    let state: SerialDMAState
    let worker: SessionScheduler
    @StudioState private var inspecting: IdleFrame?
    @ObservedObject var fields: SerialFields
    @StudioState private var mode = 0
    @StudioState private var filter = IdleFilter.all
    @StudioState private var exportFailure: String?

    private var activeFilter: IdleFilter { mode == 2 ? filter : .all }
    private var visible: [IdleFrame] { state.idleFrames(matching: activeFilter) }

    var body: some View {
        HSplitView {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(state.unconfigured ? "未配置接收 DMA" : state.stream.name + " · CH\(state.channel) · PL\(state.priority)").font(.headline)
                        Spacer()
                        Text(state.isDouble ? "双缓冲 · CT = \(state.bank)" : state.circular ? "循环" : "普通")
                        Text(state.enabled ? "已使能" : "未使能").foregroundStyle(Studio.accent)
                    }
                    if state.unconfigured {
                        Label("固件可以通过中断或轮询接收串口数据。只用 DMA 发送时，请查看「发送检查」。",
                              systemImage: "info.circle").foregroundStyle(.secondary)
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
                            memoryRow(row, bytes: state.bytes, base: state.memory, bank: 0)
                        }
                        if state.isDouble {
                            Text(String(format: "M1AR 0x%08X", state.secondMemory)).font(.callout.monospaced())
                            ForEach(Array(stride(from: 0, to: state.secondBytes.count, by: 8)), id: \.self) { row in
                                memoryRow(row, bytes: state.secondBytes, base: state.secondMemory, bank: 1)
                            }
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
                HStack {
                    if mode == 2 {
                        Picker("筛选", selection: $filter) {
                            ForEach(IdleFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.labelsHidden().frame(width: 110)
                    }
                    Text("显示 \(visible.count) · 已覆盖 \(state.overwrittenFrames)")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Spacer()
                    Button("导出帧 CSV…", action: exportFrames).disabled(visible.isEmpty)
                        .help("按接收顺序导出此串口当前筛选的 IDLE 帧。CRC 列按 Modbus RTU 计算。")
                }.controlSize(.small)
                if state.frames.isEmpty && state.unconfigured {
                    ContentUnavailableView("当前没有 DMA 接收缓冲区",systemImage: "tray",
                        description: Text("开启 IDLE 中断不会自动启用 DMA。普通接收请使用串口助手。"))
                } else if state.frames.isEmpty {
                    ContentUnavailableView("等待固件读取 IDLE", systemImage: "waveform",
                        description: Text("请先发送数据。程序须在中断或轮询中读取 SR，随后读取 DR 清除标志。"))
                } else if visible.isEmpty {
                    ContentUnavailableView("没有符合条件的帧", systemImage: "line.3.horizontal.decrease.circle",
                        description: Text("选择「全部帧」查看其他记录。"))
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(visible) { frame in frameCard(frame) }
                        }
                    }
                }
                Text(mode == 2 ? "按 Modbus RTU 尝试校验，IDLE 不能证明协议帧间隔。保留最近 32 帧，每帧前 256 B。"
                     : "IDLE 表示接收线空闲，TC 表示 DMA 本轮搬运完成。保留最近 32 帧，每帧前 256 B。")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(.leading, 12).frame(minWidth: 360)
        }
        .sheet(item: $inspecting) { frame in
            IdleTimelineSheet(worker: worker, uart: state.uart, frame: frame)
        }
        .alert("IDLE 帧导出失败", isPresented: Binding(get: { exportFailure != nil },
            set: { if !$0 { exportFailure = nil } })) {
            Button("好") { exportFailure = nil }
        } message: { Text(exportFailure ?? "") }
    }

    private func exportFrames() {
        let snapshot = state.idleCSV(matching: activeFilter)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "USART\(state.uart)-idle.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try snapshot.write(to: url, atomically: true, encoding: .utf8) }
        catch { exportFailure = error.localizedDescription }
    }

    private func memoryRow(_ row: Int, bytes: Data, base: UInt32, bank: Int) -> some View {
        HStack(spacing: 5) {
            Text(String(format: "%08X", base + UInt32(state.first+row))).foregroundStyle(.secondary)
            ForEach(row..<min(row+8, bytes.count), id: \.self) { i in
                let next = state.bank == bank && state.cursor == state.first+i
                Text(String(format: "%02X", Int(bytes[i])))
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
            if let delay = frame.observationDelay {
                Text(String(format: "末字节搬运 → 读到 IDLE   %.3f µs", Double(delay) / 1000))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .help("从最后一次 DMA 接收至固件读到 SR.IDLE，包含空闲检测和固件响应时间。")
            }
            if frame.count == 0 {
                Text("没有已记录的 DMA 字节。").foregroundStyle(.secondary)
            } else {
                Text(mode == 1 ? fields.codec.decode(frame.bytes) : SerialBytes.hex(frame.bytes))
                    .font(.callout.monospaced()).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if frame.count > frame.bytes.count {
                    Text("仅保留前 \(frame.bytes.count) B").foregroundStyle(.orange)
                }
            }
            if let refused = frame.rejectedRequests, refused > 0 {
                Text("本次分帧期间 DMA 拒绝了 \(refused) 次请求").foregroundStyle(.orange)
            }
            if mode == 2 { Text(frame.modbus).font(.callout).textSelection(.enabled) }
            HStack {
                Text("Stream\(frame.stream) · " + (frame.interruptEnabled ? "IDLEIE 开" : "IDLEIE 关"))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if frame.eventRange != nil {
                    Button("查看事件") { inspecting = frame }.controlSize(.small)
                        .help("固定本帧从首个接收请求到固件读到 IDLE 的同流事件。")
                } else if frame.count > 0 {
                    Text("无法定位事件").font(.caption).foregroundStyle(.secondary)
                        .help("旧快照或接收期间切换了数据流。")
                }
                if !frame.bytes.isEmpty {
                    Button(frame.bytes.count == frame.count && frame.crc != .rejected ? "复制 HEX" : "复制已记录部分") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(SerialBytes.hex(frame.bytes), forType: .string)
                    }.controlSize(.small)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panelCard()
    }
}

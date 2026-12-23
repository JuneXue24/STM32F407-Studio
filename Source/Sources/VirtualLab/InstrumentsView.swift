import AppKit
import LabCore
import SwiftUI
import UniformTypeIdentifiers

private let timebases = [1, 2, 5, 10, 20, 50, 100, 200, 500, 1_000, 2_000, 5_000, 10_000,
                         20_000, 50_000, 100_000, 200_000, 500_000, 1_000_000, 2_000_000, 5_000_000]

func timeLabel(_ ns: Int64) -> String {
    let value = Double(ns)
    if abs(value) >= 1e9 { return String(format: "%.4g s", value / 1e9) }
    if abs(value) >= 1e6 { return String(format: "%.4g ms", value / 1e6) }
    if abs(value) >= 1e3 { return String(format: "%.4g µs", value / 1e3) }
    return "\(ns) ns"
}

struct InstrumentsView: View {
    @ObservedObject var lab: LabModel
    @ObservedObject var instrument: InstrumentModel
    @Environment(\.openWindow) private var openWindow
    var standalone = false
    @AppStorage("scope.waveTheme") private var scopeTheme = WaveTheme.daylight
    @AppStorage("logic.waveTheme") private var logicTheme = WaveTheme.daylight
    @StudioState private var expanded = false
    @StudioState private var scopeMode = ScopeMode.time
    @StudioState private var ySource: TraceSource?
    @StudioState private var fullBand = false
    private var analysing: Bool { instrument.face == .scope && scopeMode != .time }
    private var resolvedY: TraceSource? {
        let choices = instrument.shownSources.filter { $0 != resolvedFocus }
        if let ySource, choices.contains(ySource) { return ySource }
        return choices.first
    }
    private var theme: WaveTheme { instrument.face == .scope ? scopeTheme : logicTheme }
    private var appearance: Binding<WaveTheme> { instrument.face == .scope ? $scopeTheme : $logicTheme }
    @StudioState private var showSettings = false
    @StudioState private var showSyncTrigger = false
    @StudioState private var showPulses = false
    @StudioState private var showFrames = false
    @StudioState private var showDecode = false
    @StudioState private var showLogicAnalysis = false
    @StudioState private var cursor = 0
    @StudioState private var channelSettings = false
    @StudioState private var showStatistics = true
    @GestureState private var drag: CGFloat = 0

    private enum Decoder: String, CaseIterable, Identifiable {
        case uart = "UART", i2c = "I²C", spi = "SPI"
        case can = "CAN", modbusRTU = "Modbus RTU", modbusTCP = "Modbus TCP", i2s = "I²S"
        var id: Self { self }
    }

    private var configLocked: Bool { instrument.collecting || instrument.busy || lab.busy }

    private var sources: [TraceSource] {
        let modeled = lab.modules.filter { $0.enabled }.compactMap { module -> TraceSource? in
            guard module.kind == .photoresistor || module.kind == .mq2,
                  let pin = module.lesson?.pins.first.flatMap(Pin.init) else { return nil }
            return .analog(pin)
        }
        return TraceSource.pins + modeled + (instrument.face == .logic ? TraceSource.buses : [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            toolbar
            if let replay = instrument.offlineReplay {
                offlineReplayBar(replay)
            }
            if let error = instrument.error {
                Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled)
            }
            channels
            if instrument.face == .scope { scopeControls }
            graph
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.axis.opacity(0.18)))

            navigation.padding(.horizontal, 12).frame(height: 36).studioGlass()
            if let item = instrument.inspected, instrument.face == .logic {
                SampleStrip(instrument: instrument, item: item)
            }
            if !analysing && expanded && instrument.frame != nil {
                ScrollView { details.frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 146)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { StudioBackdrop() }
        .onAppear { instrument.visible += 1 }
        .onDisappear { instrument.visible = max(0, instrument.visible - 1) }
    }

    private var toolbar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Picker("仪器", selection: $instrument.face) {
                    ForEach(InstrumentModel.Face.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                .frame(maxWidth: 226)
                Spacer(minLength: 2)
                Button("信号源") { openWindow(id: "generator-window") }
                    .buttonStyle(.glass).help("打开独立信号发生器")
                Button("万用表") { openWindow(id: "multimeter-window") }
                    .buttonStyle(.glass).help("打开虚拟数字万用表")
                Button("同步触发") { showSyncTrigger.toggle() }
                    .buttonStyle(.glass).help("多仪器同步触发与同窗冻结状态")
                    .popover(isPresented: $showSyncTrigger) { syncTriggerPopover.padding(14).frame(width: 380) }
                Picker("波形外观", selection: appearance) {
                    ForEach(WaveTheme.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
                }.labelsHidden().fixedSize().help("波形背景和线色，同时用于 PNG")
                Button(instrument.collecting ? "停止采集" : "开始采集") {
                    if instrument.collecting { instrument.stop(lab) }
                    else { instrument.arm(lab) }
                }.buttonStyle(.glassProminent)
                    .disabled(!lab.available || lab.busy || instrument.busy)
                Button { showSettings.toggle() } label: { Image(systemName: "slider.horizontal.3") }
                    .buttonStyle(.glass).help("采集与触发设置")
                    .popover(isPresented: $showSettings) { settings.padding(14).frame(width: 340) }
                more
            }
            Group {
                if let frame = instrument.frame {
                    let status = instrument.collecting ? (frame.state == .triggered ? "已触发" : "采集中") : "已停止"
                    HStack {
                        Text(status)
                        if !instrument.collecting, let captured = instrument.activeConfig,
                           captured.sources != instrument.config.sources {
                            Text("已冻结 " + captured.sources.map(\.name).joined(separator: "、") + " · 下方配置用于下次采集")
                                .foregroundStyle(.secondary)
                        }
                        if let trigger = frame.trigger { Text("触发 \(timeLabel(trigger))") }
                        if frame.overwritten > 0 { Text("前段覆盖 \(frame.overwritten) 条 · 可用起点 \(timeLabel(frame.availableFrom))").foregroundStyle(.orange) }
                        if frame.omitted > 0 {
                            if instrument.fullRawReady {
                                Text("已基于完整原始记录重算").foregroundStyle(.secondary)
                            } else if instrument.recomputingRaw {
                                Text("预览省略 \(frame.omitted) 条 · 正在重算原始记录…").foregroundStyle(.orange)
                            } else {
                                Text("预览省略 \(frame.omitted) 条").foregroundStyle(.orange)
                            }
                        }
                    }
                    .font(.caption.monospacedDigit())
                } else {
                    Text(instrument.collecting ? "等待触发" : lab.available ? "待采集" : "请先打开并运行固件")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.lineLimit(1)
        }
    }

    private var more: some View {
        Menu {
            Menu("分析预设") {
                ForEach(AnalysisPreset.allCases, id: \.self) { preset in
                    Button(preset.rawValue) {
                        do {
                            instrument.settings = try preset.settings(for: lab.modules, current: instrument.settings)
                            instrument.focus = instrument.config.sources.first
                        } catch { instrument.report(error) }
                    }
                }
            }.disabled(configLocked)
            Menu("导出") {
                Button("PNG 图片") { exportPNG() }.disabled(instrument.frame == nil)
                Button("CSV 数据") { instrument.export(.csv) }.disabled(instrument.collecting || instrument.frozen == nil)
                Button("VCD 波形") { instrument.export(.vcd) }.disabled(instrument.collecting || instrument.frozen == nil)
                Button("录制捕获包 (.stm32cap)") { instrument.saveCaptureBundle() }.disabled(instrument.collecting || instrument.frozen == nil)
                Divider()
                Button("实验报告 (.md + .json)") { exportExperimentReport() }.disabled(instrument.collecting || instrument.analysisFrame == nil)
            }
            Button("打开离线录制…") { instrument.openCaptureBundle() }.disabled(configLocked)
            Menu("参考波形与历史") {
                Button("保存参考波形") { instrument.reference = instrument.frame }.disabled(instrument.frame == nil)
                Button("取消参考波形") { instrument.reference = nil }.disabled(instrument.reference == nil)
                Divider()
                ForEach(instrument.history) { shot in
                    Button(timeLabel(shot.frame.end) + " · " + String(shot.firmwareHash.prefix(8)) + " · " + String(shot.sessionID.uuidString.prefix(6))) {
                        instrument.recall(shot)
                    }.disabled(configLocked)
                }
            }
            Toggle("游标吸附边沿", isOn: $instrument.snap)
            Toggle("自动测量", isOn: $showStatistics)
            if instrument.face == .scope {
                Toggle("极值包络降采样（示波器 2.0）", isOn: $instrument.settings.scopeEnvelopeDecimation)
            }
            if !standalone {
                Divider()
                Button("独立仪器窗口") { openWindow(id: "instrument-window") }
            }
        } label: { Image(systemName: "ellipsis") }.fixedSize().help("预设、导出、历史与窗口")
    }

    private var settings: some View {
        Form {
            Picker("采集模式", selection: $instrument.config.mode) {
                ForEach(TraceMode.allCases) { Text($0.label).tag($0) }
            }
            Picker("时基", selection: $instrument.config.windowNS) {
                ForEach(timebases, id: \.self) { Text(timeLabel(Int64($0) * 1_000) + "/div").tag(Int64($0) * 10_000) }
            }
            Picker("原始缓冲", selection: $instrument.config.bufferMiB) {
                ForEach([32, 64, 128], id: \.self) { Text("\($0) MiB").tag($0) }
            }
            Picker("触发条件", selection: $instrument.config.trigger) {
                ForEach(TraceTrigger.allCases) { Text($0.label).tag($0) }
            }
            if instrument.config.trigger != .off {
                Picker("触发源", selection: $instrument.config.primary) {
                    Text("首个通道").tag(nil as TraceSource?)
                    ForEach(instrument.config.sources.filter(instrument.config.trigger.supports)) { Text($0.name).tag(Optional($0)) }
                }
                Stepper("前触发 \(instrument.config.pretrigger)%", value: $instrument.config.pretrigger, in: 10...90, step: 10)
            }
            triggerParameters
        }
        .disabled(configLocked)
    }

    @ViewBuilder
    private var triggerParameters: some View {
        switch instrument.config.trigger {
        case .voltage: TextField("阈值 (mV)", value: $instrument.config.level, format: .number)
        case .pulse: TextField("最小脉宽 (ns)", value: $instrument.config.level, format: .number)
        case .protocolByte:
            TextField("匹配值 (十进制)", value: $instrument.config.level, format: .number)
        case .logic:
            Picker("第二通道", selection: $instrument.config.secondary) {
                Text("选择").tag(nil as TraceSource?)
                ForEach(instrument.config.sources.filter(\.isDigital)) { Text($0.name).tag(Optional($0)) }
            }
            Picker("两路状态", selection: $instrument.config.level) {
                Text("00").tag(0); Text("01").tag(1); Text("10").tag(2); Text("11").tag(3)
            }
        default: EmptyView()
        }
    }

    private var channels: some View {
        HStack {
            Menu("添加探针", systemImage: "plus") {
                ForEach(["A", "B", "C", "D", "E", "H"], id: \.self) { port in
                    Menu("GPIO \(port)") {
                        ForEach(sources.filter { $0.isDigital && $0.name.hasPrefix("P\(port)") }) { probeButton($0) }
                    }
                }
                if !sources.filter({ !$0.isDigital }).isEmpty {
                    Divider()
                    ForEach(sources.filter { !$0.isDigital }) { probeButton($0) }
                }
            }
            .fixedSize()
            .disabled(configLocked || instrument.config.sources.count >= 16 ||
                      (instrument.face == .scope && instrument.config.sources.filter { !$0.isBus }.count >= 4))
            ScrollView(.horizontal) {
                HStack {
                    ForEach(configuredSources) { source in
                        Menu {
                            Button("选中 · " + source.origin.rawValue) { instrument.focus = source }
                            Menu("线条颜色") {
                                colorOptions(source)
                            }
                            Button("移除", role: .destructive) {
                                instrument.config.sources.removeAll { $0 == source }
                                if instrument.config.primary == source { instrument.config.primary = nil }
                                if instrument.config.secondary == source { instrument.config.secondary = nil }
                                if instrument.focus == source { instrument.focus = nil }
                            }.disabled(configLocked)
                        } label: {
                            HStack(spacing: 5) {
                                Circle().fill(theme.line(instrument.settings.styles[source.id]?.color,
                                    index: configuredSources.firstIndex(of: source) ?? 0))
                                    .overlay(Circle().strokeBorder(Color.gray.opacity(0.6)))
                                    .frame(width: 9, height: 9)
                                Text(source.name).font(.caption.monospaced())
                            }
                        }
                        .fixedSize()
                    }
                }
            }.scrollIndicators(.hidden)
        }
    }

    @ViewBuilder private func colorOptions(_ source: TraceSource) -> some View {
        Button("自动配色") { setColor(nil, for: source) }
        ForEach(WaveTheme.names.indices, id: \.self) { i in
            Button(WaveTheme.names[i]) { setColor(i, for: source) }
        }
    }

    private func setColor(_ value: Int?, for source: TraceSource) {
        instrument.settings.styles[source.id, default: ChannelStyle()].color = value
        if theme == .ink { appearance.wrappedValue = .daylight }
    }

    private var configuredSources: [TraceSource] {
        instrument.face == .scope ? Array(instrument.config.sources.filter { !$0.isBus }.prefix(4))
        : instrument.config.sources.filter { !$0.isAnalog }
    }

    private func probeButton(_ source: TraceSource) -> some View {
        Button(source.name) { instrument.add(source) }.disabled(instrument.config.sources.contains(source))
    }

    private var scopeControls: some View {
        HStack(spacing: 8) {
            Picker("显示", selection: $scopeMode) {
                ForEach(ScopeMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().frame(width: 162)
            if analysing {
                Menu("X " + (resolvedFocus?.name ?? "通道")) {
                    ForEach(instrument.shownSources) { item in
                        Button(item.name) { instrument.focus = item }
                    }
                }.fixedSize()
                if scopeMode == .xy {
                    Menu("Y " + (resolvedY?.name ?? "通道")) {
                        ForEach(instrument.shownSources.filter { $0 != resolvedFocus }) { item in
                            Button(item.name) { ySource = item }
                        }
                    }.fixedSize()
                } else {
                    Toggle("全频段", isOn: $fullBand).toggleStyle(.button)
                        .help("2048 点 Hann 窗，去直流。显示至重采样奈奎斯特频率，高频可能混叠。")
                }
            } else {
                Toggle("余辉", isOn: $instrument.persistence).toggleStyle(.button)
                    .help("在当前波形下淡化显示最近五次刷新")
                if instrument.persistence {
                    Button("清除") { instrument.clearTrails() }.disabled(instrument.trails.isEmpty)
                }
                Menu("对比 · " + String(instrument.overlays.filter { $0.number != nil }.count)) {
                    Toggle("优先按触发点对齐", isOn: $instrument.alignTriggers)
                    Divider()
                    if instrument.comparisonShots.isEmpty { Text("请再完成一次同通道采集") }
                    ForEach(instrument.comparisonShots) { shot in
                        let number = (instrument.history.firstIndex { $0.id == shot.id } ?? 0) + 1
                        Toggle("#\(number) · " + timeLabel(shot.frame.end) + " · " + shot.config.sources.map(\.name).joined(separator: " / "),
                               isOn: Binding(get: { instrument.comparisons.contains(shot.id) }, set: { enabled in
                            if enabled { instrument.comparisons.insert(shot.id) } else { instrument.comparisons.remove(shot.id) }
                        }))
                    }
                    Button("清空对比") { instrument.comparisons.removeAll() }
                }.fixedSize()
                ForEach(instrument.overlays.compactMap(\.number), id: \.self) { n in
                    Text("#\(n)").font(.caption.bold()).foregroundStyle(theme == .ink ? Color.primary : theme.line(nil, index: n + 1))
                }
            }
            Spacer(minLength: 0)
        }.controlSize(.small)
    }

    @ViewBuilder private func displayPlot(window: ClosedRange<Int64>) -> some View {
        if analysing {
            let source = resolvedFocus
            let index = source.flatMap { instrument.shownSources.firstIndex(of: $0) } ?? 0
            ScopeAnalysisView(frame: instrument.analysisFrame, window: window, mode: scopeMode, x: source, y: resolvedY,
                              theme: theme, ink: theme.line(instrument.settings.styles[source?.id ?? 0]?.color, index: index),
                              fullBand: fullBand)
        } else {
            makePlot(window: window)
        }
    }

    private var graph: some View {
        GeometryReader { proxy in
            let window = instrument.shownWindow
            let span = window.upperBound - window.lowerBound
            let movement = Int64(-Double(drag / max(1, proxy.size.width)) * Double(span))
            let fullStart = instrument.analysisFrame?.start ?? 0
            let fullEnd = max(fullStart + 1, instrument.analysisFrame?.end ?? instrument.config.windowNS)
            let left = max(fullStart, min(fullEnd - span, window.lowerBound + movement))
            displayPlot(window: left...(left + span))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 4)
                    .updating($drag) { value, state, _ in state = value.translation.width }
                    .onEnded { value in
                        let available = Double(fullEnd - fullStart - span)
                        if available > 0 {
                            let change = Double(-value.translation.width / max(1, proxy.size.width)) * Double(span) / available
                            instrument.offset = min(1, max(0, instrument.offset + change))
                        }
                    })
                .onTapGesture(coordinateSpace: .local) { point in
                    guard !analysing else { return }
                    let ratio = min(1, max(0, Double((point.x - 72) / max(1, proxy.size.width - 80))))
                    let position = instrument.snapCursor(ratio)
                    if cursor == 0 { instrument.cursorA = position } else { instrument.cursorB = position }
                }
        }
        .frame(minHeight: 124, maxHeight: .infinity)
    }

    private func makePlot(window: ClosedRange<Int64>) -> TracePlot {
        TracePlot(frame: instrument.analysisFrame, sources: instrument.shownSources, window: window,
                  scope: instrument.face == .scope, styles: instrument.settings.styles, reference: instrument.reference,
                  cursors: [instrument.cursorA, instrument.cursorB], annotations: annotations, theme: theme, inspected: instrument.inspected,
                  overlays: instrument.overlays, alignTriggers: instrument.alignTriggers,
                  useEnvelopeDecimation: instrument.settings.scopeEnvelopeDecimation)
    }

    private var navigation: some View {
        HStack(spacing: 9) {
            Button { instrument.scale = max(0, instrument.scale - 1) } label: { Image(systemName: "minus.magnifyingglass") }
                .disabled(instrument.scale == 0).help("缩小")
            Button { instrument.scale = min(12, instrument.scale + 1) } label: { Image(systemName: "plus.magnifyingglass") }
                .disabled(instrument.scale == 12).help("放大")
            if analysing {
                Text("分析时窗 " + timeLabel(instrument.shownWindow.upperBound - instrument.shownWindow.lowerBound))
                    .font(.caption.monospacedDigit())
                Slider(value: $instrument.offset, in: 0...1).frame(maxWidth: 150).disabled(instrument.scale == 0)
            } else {
            Picker("游标", selection: $cursor) {
                Text("A").tag(0); Text("B").tag(1)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 65)
            if instrument.face == .scope {
                Picker("垂直刻度", selection: $instrument.style.volts) {
                    ForEach([0.2, 0.5, 1, 2, 5], id: \.self) { Text("\($0, specifier: "%g") V/div").tag($0) }
                }.labelsHidden().fixedSize()
            } else {
                Button("逻辑分析") { showLogicAnalysis = true }
                    .disabled(instrument.analysisFrame == nil || instrument.collecting || instrument.busy)
                    .popover(isPresented: $showLogicAnalysis) {
                        if let store = instrument.logicStore {
                            LogicAnalysisPopover(instrument: instrument, store: store) {
                                showLogicAnalysis = false
                            }
                        }
                    }
                Button("脉宽") { showPulses = true }
                    .disabled(instrument.analysisFrame == nil || instrument.collecting || instrument.busy)
                    .popover(isPresented: $showPulses) {
                        if let frame = instrument.analysisFrame {
                            PulseBrowser(frame: frame, sources: instrument.shownSources.filter(\.isDigital)) { source, item in
                                instrument.focus = source
                                instrument.inspectFrame(item)
                                showPulses = false
                            }
                        }
                    }
                Button("帧列表") { showFrames = true }
                    .disabled(instrument.analysisFrame == nil || instrument.collecting || instrument.busy)
                    .help("停止采集后可搜索和定位字节")
                    .popover(isPresented: $showFrames) {
                        FrameBrowser(items: annotations, start: instrument.analysisFrame?.start ?? 0,
                                     omitted: instrument.analysisFrame?.omitted ?? 0) { item in
                            instrument.inspectFrame(item)
                            showFrames = false
                        }
                    }
                Button("协议解码") { showDecode.toggle() }
                    .popover(isPresented: $showDecode) { decodeSettings.padding(14).frame(width: 320) }
            }
            }
            Button("通道") { channelSettings = true }
                .disabled(instrument.shownSources.isEmpty)
                .popover(isPresented: $channelSettings) {
                    Form {
                        Picker("通道", selection: $instrument.focus) {
                            Text("首个通道").tag(nil as TraceSource?)
                            ForEach(instrument.shownSources) { Text($0.name).tag(Optional($0)) }
                        }
                        TextField("别名", text: $instrument.style.name)
                        if let source = resolvedFocus {
                            Menu("线条颜色") { colorOptions(source) }
                        }
                        if instrument.face == .scope {
                            Picker("探头倍率", selection: $instrument.style.probeAttenuation) {
                                ForEach([0.1, 1.0, 10.0, 100.0], id: \.self) { ratio in
                                    Text("×\(ratio, specifier: "%g")").tag(ratio)
                                }
                            }
                            Slider(value: $instrument.style.shift, in: -4...4, step: 0.25) { Text("垂直偏移（仅显示）") }
                            Button("自动量程与时基") { instrument.autoScale() }.disabled(instrument.frame == nil)
                        }
                    }.frame(width: 280).padding()
                }
            Spacer(minLength: 0)
            if !analysing && instrument.frame != nil {
                Toggle("测量", isOn: $expanded).toggleStyle(.button)
            }
        }.controlSize(.small)
    }

    @ViewBuilder
    private var details: some View {
        if let frame = instrument.frame {
            let span = instrument.shownWindow.upperBound - instrument.shownWindow.lowerBound
            let a = instrument.shownWindow.lowerBound + Int64(Double(span) * instrument.cursorA)
            let b = instrument.shownWindow.lowerBound + Int64(Double(span) * instrument.cursorB)
            VStack(alignment: .leading, spacing: 4) {
                Text("A \(timeLabel(a))    B \(timeLabel(b))    Δt \(timeLabel(abs(a - b)))")
                    .font(.caption.monospacedDigit())
                if a != b { Text(String(format: "1/Δt %.5g Hz", 1e9 / Double(abs(a-b)))).font(.caption.monospacedDigit()) }
                Picker("测量通道", selection: $instrument.focus) {
                    Text("首个通道").tag(nil as TraceSource?)
                    ForEach(instrument.shownSources) { Text($0.name).tag(Optional($0)) }
                }
                .font(.caption).fixedSize()
                if let source = resolvedFocus {
                    Text(source.origin.rawValue + (source.isBus ? " · 字节/事务" : ""))
                        .font(.caption).foregroundStyle(.secondary)
                    if showStatistics && !source.isBus { measurements(frame, source: source, a: a, b: b) }
                    if source.isDigital, frame.series(source).events.isEmpty,
                       let pwm = reconstructedPWM(for: source) {
                        Text("Reconstructed · TIM 寄存器  \(pwm.period, specifier: "%g") µs  \(pwm.duty * 100, specifier: "%g")%")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let compPair = activeComplementaryPair(in: frame) {
                    VStack(alignment: .leading, spacing: 2) {
                        let dtText = compPair.report.lastDeadTimeNS.map(timeLabel) ?? "—"
                        let overlapText = compPair.report.overlapCount == 0 ? "无重叠" : "重叠 \(compPair.report.overlapCount) 次"
                        Text("互补输出并排 · \(compPair.label) · 实测死区 \(dtText) · \(overlapText)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(compPair.report.overlapCount == 0 ? Color.secondary : Color.red)
                        Text(TimerDeadTimeModel.digitalSimulationScopeNote)
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                if !annotations.isEmpty {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(Array(annotations.suffix(24).enumerated()), id: \.offset) { item in
                                Button {
                                    instrument.inspectFrame(item.element)
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(item.element.provenance.shortBadge)
                                            .padding(.horizontal, 4).padding(.vertical, 1)
                                            .background(item.element.provenance == .lineSignal ? Color.blue.opacity(0.18) : Color.purple.opacity(0.18), in: Capsule())
                                        Text("\(timeLabel(item.element.time))  \(item.element.text)")
                                    }.padding(4)
                                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                                }.buttonStyle(.plain)
                                    .help(item.element.detail ?? "点击定位到原始区间")
                            }
                        }.font(.caption.monospaced())
                    }
                }
            }
        }
    }

    private var resolvedFocus: TraceSource? {
        if let focus = instrument.focus, instrument.shownSources.contains(focus) { return focus }
        return instrument.shownSources.first
    }

    private func measurements(_ frame: TraceFrame, source: TraceSource, a: Int64, b: Int64) -> some View {
        let active = instrument.analysisFrame ?? frame
        let series = active.series(source)
        let attenuation = instrument.probeAttenuation(for: source)
        let measurement = instrument.scopeMeasurement(for: source) ?? active.measureScope(source, probeAttenuation: attenuation)
        let factor = (source.isDigital ? 3.3 : 0.001) * attenuation
        func volts(_ value: Double?) -> String { value.map { String(format: "%.4g V", $0) } ?? "—" }
        let cursorValues = [a, b].map { volts(series.value(at: $0).map { Double($0) * factor }) }
        let delta = series.value(at: a).flatMap { first in series.value(at: b).map { Double($0 - first) * factor } }
        return VStack(alignment: .leading, spacing: 3) {
            if instrument.face == .scope {
                Text("来源：\(measurement.signalOrigin.rawValue) · 探头 ×\(attenuation, specifier: "%g")")
                Text("A \(cursorValues[0])  B \(cursorValues[1])  ΔV \(volts(delta))")
                Text("最小 \(volts(measurement.minVolts))  最大 \(volts(measurement.maxVolts))  峰峰 \(volts(measurement.peakToPeakVolts))")
                Text("平均 \(volts(measurement.meanVolts))  总 RMS(AC+DC) \(volts(measurement.totalRMSVolts))  交流 RMS \(volts(measurement.acRMSVolts))")
            }
            if !measurement.integrity.isComplete {
                Text(measurement.integrity.summary).foregroundStyle(.orange)
            }
            if let width = measurement.highPulseNS {
                Text("高脉宽 \(timeLabel(width))")
            }
            if let period = measurement.periodNS, let hz = measurement.frequencyHz {
                if let duty = measurement.dutyCycle {
                    Text("周期 \(timeLabel(period))  \(hz, specifier: "%.5g") Hz  占空比 \(duty * 100, specifier: "%.3g")%")
                } else {
                    Text("估计周期 \(timeLabel(period)) · \(hz, specifier: "%.5g") Hz · 中点上穿")
                }
            } else if let reason = measurement.periodUnavailableReason {
                Text(reason).foregroundStyle(.secondary)
            }
        }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
    }

    private func activeComplementaryPair(in frame: TraceFrame) -> (label: String, report: TimerComplementaryWaveReport)? {
        guard frame.omitted == 0 else { return nil }
        let shown = instrument.shownSources
        let pairs: [(String, String, String)] = [
            ("TIM1 CH1 / CH1N (PA8 / PB13)", "PA8", "PB13"),
            ("TIM8 CH1 / CH1N (PC6 / PA7)", "PC6", "PA7")
        ]
        for (label, mainName, compName) in pairs {
            guard let main = shown.first(where: { $0.name == mainName }),
                  let comp = shown.first(where: { $0.name == compName }) else { continue }
            let report = TimerComplementaryAnalyzer.analyze(
                mainSeries: frame.series(main),
                compSeries: frame.series(comp)
            )
            return (label, report)
        }
        return nil
    }

    private func reconstructedPWM(for source: TraceSource) -> LessonSignal? {
        for module in lab.modules where module.enabled && (module.kind == .servo || module.kind == .rgb) {
            guard let pins = module.lesson?.pins, let index = pins.firstIndex(of: source.name),
                  let signals = lab.lessonReadings[module.id]?.signals,
                  signals.indices.contains(index), signals[index].mode == "TIM" else { continue }
            return signals[index]
        }
        return nil
    }

    private var decodeSettings: some View {
        Form {
            Picker("协议", selection: $instrument.settings.decoder) {
                ForEach(Decoder.allCases) { Text($0.rawValue).tag($0.rawValue) }
            }
            switch Decoder(rawValue: instrument.settings.decoder) ?? .uart {
            case .uart:
                decoderPicker("TX 或 RX", 0, fallback: "PA9")
                Picker("波特率", selection: $instrument.settings.baud) {
                    ForEach([9600, 19200, 38400, 57600, 115200, 230400, 460800, 921600, 1_000_000, 2_000_000], id: \.self) { Text("\($0)").tag($0) }
                }
                Stepper("数据位 \(instrument.settings.bits)", value: $instrument.settings.bits, in: 5...8)
                Picker("奇偶校验", selection: $instrument.settings.parity) {
                    ForEach(TraceParity.allCases) { Text($0.rawValue).tag($0) }
                }
                Stepper("停止位 \(instrument.settings.stops)", value: $instrument.settings.stops, in: 1...2)
            case .i2c:
                Text("SCL 上升沿读取 SDA，第 9 位低电平为 ACK。").font(.caption)
                decoderPicker("SCL", 0, fallback: "PB6")
                decoderPicker("SDA", 1, fallback: "PB7")
            case .spi:
                decoderPicker("SCK", 0, fallback: "PA5")
                decoderPicker("MOSI", 1, fallback: "PA7")
                decoderPicker("MISO", 2, fallback: "PA6")
                decoderPicker("CS", 3, fallback: "PB14")
                Picker("SPI 模式", selection: $instrument.settings.spiMode) {
                    ForEach(0..<4, id: \.self) { Text("\($0)").tag($0) }
                }
                let mode = instrument.settings.spiMode
                Text("CPOL \(mode / 2) · CPHA \(mode % 2) · \(mode == 0 || mode == 3 ? "上升沿" : "下降沿")采样")
                    .font(.caption)
                Toggle("MSB first", isOn: $instrument.settings.msb)
                Toggle("CS 高有效", isOn: $instrument.settings.csHigh)
            case .can:
                decoderPicker("CAN RX/TX", 0, fallback: "PA11")
                Picker("比特率", selection: $instrument.settings.canBitrate) {
                    ForEach([50_000, 100_000, 125_000, 250_000, 500_000, 1_000_000], id: \.self) {
                        Text("\($0 / 1000) kbps").tag($0)
                    }
                }
                Text("线级位流验证 CRC-15 与位填充；数字单线不宣称验证差分物理层时序。").font(.caption).foregroundStyle(.secondary)
            case .modbusRTU:
                decoderPicker("UART 线或事务", 0, fallback: "PA3", includeBus: true)
                Picker("波特率", selection: $instrument.settings.baud) {
                    ForEach([9600, 19200, 38400, 57600, 115200, 230400], id: \.self) { Text("\($0)").tag($0) }
                }
                Picker("奇偶校验", selection: $instrument.settings.parity) {
                    ForEach(TraceParity.allCases) { Text($0.rawValue).tag($0) }
                }
                Stepper("停止位 \(instrument.settings.stops)", value: $instrument.settings.stops, in: 1...2)
                Text("GPIO 探针标注为线级信号，USART 事务探针标注为模型事务。").font(.caption).foregroundStyle(.secondary)
            case .modbusTCP:
                decoderPicker("字节流探针", 0, fallback: "USART1 TX", includeBus: true)
                Text("按 7 字节 MBAP 头解析 TID/PID/LEN/UID 与 PDU，标注为模型事务，不宣称验证 RTU CRC 或物理时序。").font(.caption).foregroundStyle(.secondary)
            case .i2s:
                decoderPicker("BCK (位时钟)", 0, fallback: "PB10")
                decoderPicker("WS (声道选择)", 1, fallback: "PB12")
                decoderPicker("SD (数据线)", 2, fallback: "PC3")
                Picker("采样字长", selection: $instrument.settings.i2sWordBits) {
                    ForEach([16, 24, 32], id: \.self) { Text("\($0)-bit").tag($0) }
                }
                Toggle("Philips 标准 1-BCK 延迟", isOn: $instrument.settings.i2sPhilipsDelay)
                Toggle("左右声道极性互换 (WS=0 为右)", isOn: $instrument.settings.i2sSwapChannels)
            }
            Text("逐条标注“线级信号”或“模型事务”。点击帧列表或下方解码条目可定位原始区间。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func decoderPicker(_ label: String, _ index: Int, fallback: String, includeBus: Bool = false) -> some View {
        Picker(label, selection: $instrument.settings.decoderPins[index]) {
            Text(fallback + " · 默认").tag(nil as TraceSource?)
            ForEach(instrument.shownSources.filter { includeBus ? ($0.isDigital || $0.isBus) : $0.isDigital }) {
                Text($0.name).tag(Optional($0))
            }
        }
    }

    private var annotations: [TraceAnnotation] {
        guard instrument.face == .logic, let frame = instrument.analysisFrame else { return [] }
        let active = instrument.shownSources
        let transactions = Dictionary(uniqueKeysWithValues: active.filter(\.isBus).map { ($0.id, $0) })
        var result = frame.events.compactMap { event -> TraceAnnotation? in
            guard let source = transactions[event.source] else { return nil }
            return TraceAnnotation(time: event.time, end: event.time, text: source.name + " " + source.busLabel(event.value), provenance: .modelTransaction)
        }
        func pin(_ index: Int, _ fallback: String) -> TraceSource? {
            if let selection = instrument.settings.decoderPins[index] {
                return active.contains(selection) ? selection : nil
            }
            if let gpioPin = Pin(fallback) {
                let candidate = TraceSource.gpio(gpioPin)
                return active.contains(candidate) ? candidate : nil
            }
            return active.first(where: { $0.name == fallback })
        }
        guard frame.omitted == 0 else { return result }
        switch Decoder(rawValue: instrument.settings.decoder) ?? .uart {
        case .uart:
            if let signal = pin(0, "PA9"), signal.isDigital {
                result += TraceDecoder.uart(frame.series(signal), baud: instrument.settings.baud, bits: instrument.settings.bits, parity: instrument.settings.parity, stops: instrument.settings.stops)
            }
        case .i2c:
            if let scl = pin(0, "PB6"), let sda = pin(1, "PB7") { result += TraceDecoder.i2c(frame, scl: scl, sda: sda) }
        case .spi:
            if let sck = pin(0, "PA5"), let mosi = pin(1, "PA7"), let miso = pin(2, "PA6"), let cs = pin(3, "PB14") {
                result += TraceDecoder.spi(frame, sck: sck, mosi: mosi, miso: miso, cs: cs, mode: instrument.settings.spiMode, msbFirst: instrument.settings.msb, activeHigh: instrument.settings.csHigh)
            }
        case .can:
            if let signal = pin(0, "PA11"), signal.isDigital {
                result += TraceDecoder.canFromLine(frame.series(signal), bitrate: instrument.settings.canBitrate).map(\.annotation)
            }
        case .modbusRTU:
            if let signal = pin(0, "PA3") {
                if signal.isBus {
                    result += TraceDecoder.modbusRTUFromBus(frame, source: signal).map(\.annotation)
                } else {
                    result += TraceDecoder.modbusRTUFromUART(frame.series(signal), baud: instrument.settings.baud, bits: 8, parity: instrument.settings.parity, stops: instrument.settings.stops).map(\.annotation)
                }
            }
        case .modbusTCP:
            if let source = pin(0, "USART1 TX"), source.isBus {
                result += TraceDecoder.modbusTCPFromBus(frame, source: source).map(\.annotation)
            }
        case .i2s:
            if let bck = pin(0, "PB10"), let ws = pin(1, "PB12"), let sd = pin(2, "PC3") {
                let cfg = I2SDecodeConfig(
                    wordBits: instrument.settings.i2sWordBits,
                    philipsDelay: instrument.settings.i2sPhilipsDelay,
                    leftChannelWhenWSLow: !instrument.settings.i2sSwapChannels
                )
                result += TraceDecoder.i2sFromLine(frame, bck: bck, ws: ws, sd: sd, config: cfg).map(\.annotation)
            }
        }
        return result.sorted { $0.time < $1.time }
    }

    private func offlineReplayBar(_ replay: OfflineReplaySession) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Label(replay.executionMode.title, systemImage: "waveform.path.ecg.rectangle")
                    .font(.caption.bold())
                Text(replay.bundle.formatVersion.title)
                    .font(.caption2.monospaced())
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
                Text("游标 " + timeLabel(instrument.replayPlayheadNS))
                    .font(.caption.monospacedDigit())
                Spacer(minLength: 4)
                Picker("倍速", selection: $instrument.replayRate) {
                    ForEach(OfflineReplaySession.presetRates, id: \.self) { rate in
                        Text(String(format: "%gx", rate)).tag(rate)
                    }
                }.labelsHidden().fixedSize()
                Button("触发点") { instrument.jumpReplayToTrigger() }
                Button("步进") { instrument.stepOfflineReplay(realDeltaMS: 1.0) }
                Button("退出回放") { instrument.exitOfflineReplay() }
            }
            .controlSize(.small)
            if let warning = replay.bundle.warningMessage {
                Text(warning).font(.caption2).foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private var syncTriggerPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("多仪器同步触发").font(.headline)
                Spacer()
                Text(instrument.syncState.title)
                    .font(.caption.monospaced())
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }
            Form {
                Toggle("启用跨仪器统一时间触发", isOn: $instrument.settings.syncTriggerEnabled)
                Stepper("预触发长度 \(instrument.settings.syncPreTriggerPercent)%",
                        value: $instrument.settings.syncPreTriggerPercent, in: 0...100, step: 5)
                Picker("结束策略", selection: $instrument.settings.syncEndPolicy) {
                    ForEach(SyncTriggerEndPolicy.allCases) { Text($0.title).tag($0) }
                }
            }
            HStack(spacing: 8) {
                Button("武装同步触发") { instrument.armSyncTrigger() }
                    .buttonStyle(.borderedProminent)
                Button("手动取消") { instrument.cancelSyncTrigger() }
                    .disabled(instrument.syncState != .armed && instrument.syncState != .triggered)
                Spacer()
                Button("电机堵转验收演示") { instrument.runMotorStallSyncDemo() }
            }
            .controlSize(.small)
            if let cap = instrument.latestSyncCapture {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text("主触发事件 #\(cap.masterTriggerEventID) · \(timeLabel(Int64(cap.masterTriggerTimeNS)))")
                        .font(.caption.monospacedDigit().bold())
                    Text("共享冻结窗 \(timeLabel(Int64(cap.windowStartNS))) – \(timeLabel(Int64(cap.windowEndNS))) · 策略 \(cap.endPolicy.title)")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Text("对齐误差 \(timeLabel(Int64(cap.maxCrossSourceAlignmentErrorNS))) / 分辨率预算 \(timeLabel(Int64(cap.timeResolutionBudgetNS))) · \(cap.alignmentWithinBudget ? "预算内" : "超预算")")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(cap.alignmentWithinBudget ? Color.green : Color.red)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(cap.channels) { ch in
                                Text("\(ch.instrument.title) · \(ch.label) · 偏移 \(ch.samplingOffsetNS) ns · \(ch.sampleCount) 条")
                                    .font(.caption2.monospacedDigit())
                            }
                        }
                    }
                    .frame(maxHeight: 110)
                }
            } else {
                Text("基于 v0.39 统一虚拟时间冻结示波器、逻辑分析仪、协议解码与虚拟电源的相同时间窗。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func renderWaveformPNGData() -> Data? {
        let height = max(440, instrument.shownSources.count * 28 + 48)
        let renderer = ImageRenderer(content: displayPlot(window: instrument.shownWindow).frame(width: 1060, height: CGFloat(height)))
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation else { return nil }
        return NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
    }

    private func exportPNG() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "STM32F407-waveform.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard let png = renderWaveformPNGData() else {
                throw LabFailure("无法生成 PNG。")
            }
            try png.write(to: url, options: .atomic)
        } catch { instrument.report(error) }
    }

    private func exportExperimentReport() {
        let png = renderWaveformPNGData()
        instrument.exportExperimentReport(
            firmwareName: lab.firmware?.url.lastPathComponent ?? "firmware.elf",
            firmwareHash: lab.firmware?.sha256 ?? "",
            pngData: png
        )
    }
}

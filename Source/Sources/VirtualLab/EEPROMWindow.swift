import SwiftUI
import LabCore

private func cellHex(_ n: Int) -> String { String(format: "%02X", n) }

struct EEPROMWindow: View {
    @ObservedObject var model: LabModel
    @StudioState private var snapshot: StorageSnapshot?
    @StudioState private var baseline: Data?
    @StudioState private var events: [EEPROMEvent] = []
    @StudioState private var selected = 0
    @StudioState private var focus: EEPROMEvent?
    @StudioState private var issuesOnly = false
    @StudioState private var pending = false
    @StudioState private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            controls
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            if let message = model.errorText {
                HStack {
                    Text(message).foregroundStyle(.red)
                    Button("关闭") { model.dismissError() }
                }
            }
            if let snapshot {
                HSplitView {
                    pages(snapshot).frame(minWidth: 365, idealWidth: 390, maxWidth: 455).padding(.trailing, 10)
                    journal.padding(.leading, 10).frame(minWidth: 488)
                }
            } else {
                ContentUnavailableView("等待 AT24C02 快照", systemImage: "memorychip",
                    description: Text("打开应答实验，载入固件后推进 100 ms。也可从板载电路导入 256 B 镜像。"))
            }
        }.padding(16).background { StudioBackdrop() }
        .onAppear { request() }
        .onChange(of: model.mediaRevision) { _, _ in request() }
        .onChange(of: model.state) { _, state in
            if state == .loading { events = []; focus = nil }
            if state != .running && state != .loading { request() }
        }
        .onChange(of: model.busy) { _, busy in if !busy && pending { request() } }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack {
                Label("AT24C02", systemImage: "memorychip").font(.headline)
                if let state = snapshot?.state, !state.isEmpty { Text("指针 0x" + state).monospaced() }
                Spacer()
                if model.isRunning {
                    Text("运行中 · 保留上次快照").foregroundStyle(.secondary)
                    Button("暂停并刷新") { model.pause() }.buttonStyle(.glassProminent)
                } else {
                    if model.available {
                        Button("推进 1 ms") { pending = true; model.advanceFirmware(milliseconds: 1) }
                        Button("推进 100 ms") { pending = true; model.advanceFirmware(milliseconds: 100) }
                            .buttonStyle(.glassProminent)
                        Button("停止") { model.stop() }.help("停止后仅保留镜像，清空会话记录")
                    } else {
                        ImageEditButton(model: model, chip: .eeprom, start: selected, snapshot: snapshot)
                        Button("打开应答实验") { model.example(.ack) }
                        Button("载入固件") { model.load() }.disabled(model.firmware == nil)
                    }
                    Button("刷新", systemImage: "arrow.clockwise", action: request)
                    Button("设为基准") { baseline = snapshot?.bytes }.disabled(snapshot == nil)
                }
            }
            HStack {
                Picker("7 位地址", selection: $model.eepromAddress) {
                    ForEach(80..<88, id: \.self) { n in Text("0x" + cellHex(n)).tag(n) }
                }.fixedSize()
                Text("写 0x" + cellHex(model.eepromAddress * 2) + "  读 0x" + cellHex(model.eepromAddress * 2 + 1)).monospaced()
                Spacer()
                Toggle("WP 写保护", isOn: $model.eepromWPHigh)
                Toggle("软件 I²C 写忙 5 ms", isOn: $model.eepromDelay)
            }.disabled(model.available)
        }.controlSize(.small).disabled(model.busy).padding(12).studioGlass()
    }

    private func pages(_ snap: StorageSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("32 页 × 8 B").font(.headline)
            Text("0x\(cellHex(selected))  =  0x\(cellHex(Int(snap.bytes[selected])))  ·  十进制 \(snap.bytes[selected])").monospaced()
            Text("第 \(selected / 8) 页（从 0 起） · 从此处可写 \(8 - selected % 8) B")
            if let baseline {
                Text("基准 0x\(cellHex(Int(baseline[selected])))  ·  橙色表示字节已变化").font(.caption).foregroundStyle(.secondary)
            }
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(0..<32, id: \.self) { page in
                            HStack(spacing: 4) {
                                Text("0x" + cellHex(page*8)).foregroundStyle(.secondary).frame(width: 46)
                                ForEach(0..<8, id: \.self) { column in
                                    cell(page*8+column, snap.bytes)
                                }
                            }.id(page)
                        }
                    }.font(.body.monospaced())
                }.onChange(of: selected) { _, n in reader.scrollTo(n/8, anchor: .center) }
                .onAppear { reader.scrollTo(selected/8) }
            }
        }.panelCard()
    }

    private func cell(_ n: Int, _ bytes: Data) -> some View {
        let changed = baseline.map { $0[n] != bytes[n] } ?? false
        return Button { selected = n } label: {
            Text(cellHex(Int(bytes[n]))).frame(maxWidth: .infinity, minHeight: 24)
                .background(changed ? Color.orange.opacity(0.32) : Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
                .overlay { if n == selected { RoundedRectangle(cornerRadius: 5).stroke(Studio.accent, lineWidth: 2) } }
        }.buttonStyle(.plain).help("地址 0x" + cellHex(n))
    }

    @StudioState private var issueJump = 0
    private var issues: [EEPROMEvent] { events.reversed().filter(\.hasIssue) }
    private var visible: [EEPROMEvent] { issuesOnly ? events.filter(\.hasIssue) : events }
    private func choose(_ event: EEPROMEvent?) {
        focus = event
        if let address = event?.address { selected = address }
    }

    private var journal: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let focus { ByteTiming(event: focus).id(focus.id) }
            HStack {
                Text("总线记录 · \(visible.count)").font(.headline)
                Spacer()
                Button("定位异常 · \(issues.count)") {
                    choose(issues.first { $0.id < (focus?.id ?? Int.max) } ?? issues.first)
                    issueJump += 1
                }.disabled(issues.isEmpty).controlSize(.small)
                Toggle("仅显示异常与回绕", isOn: $issuesOnly)
                    .onChange(of: issuesOnly) { _, _ in choose(visible.last) }
            }
            if visible.isEmpty {
                ContentUnavailableView(events.isEmpty ? "暂无记录" : "没有异常或回绕", systemImage: "waveform.path",
                    description: Text(events.isEmpty ? "推进固件或暂停后刷新。软件 I²C 使用 PB6 / PB7。" : "主机结束读取的 NACK 属于正常应答。"))
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(visible.reversed()) { item in
                                Button { choose(item) } label: {
                                    HStack {
                                        Text("\(item.time) ns").font(.caption.monospaced()).foregroundStyle(.secondary)
                                        Text(item.title)
                                        if let address = item.address { Text("@\(cellHex(address))").monospaced() }
                                        Spacer()
                                        if let byte = item.value { Text("0x" + cellHex(Int(byte))).monospaced() }
                                        Text(item.badge).foregroundStyle(item.hasIssue ? Color.orange : Studio.accent)
                                    }.padding(7).background(focus?.id == item.id ? Studio.accent.opacity(0.16) : Color.secondary.opacity(0.06),
                                                            in: RoundedRectangle(cornerRadius: 7))
                                }.buttonStyle(.plain).id(item.id)
                            }
                        }
                    }.onChange(of: issueJump) { _, _ in
                        if let focus { reader.scrollTo(focus.id, anchor: .center) }
                    }
                }
            }
            Text("最新记录在上 · 最多保留 128 项 · 停止后清空记录").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func request() {
        pending = model.busy
        guard !pending, !model.isRunning else { return }
        error = ""
        if model.available {
            model.boardAction({ session in
                (try session.storageSnapshot(.eeprom), try session.eepromEvents())
            }) { result in
                snapshot = result.0
                if baseline == nil { baseline = result.0.bytes }
                events = result.1
                choose(visible.last(where: { $0.value != nil }) ?? visible.last)
            }
        } else {
            events = []; focus = nil
            let url = MediaChip.eeprom.imageURL(in: model.mediaFolder)
            snapshot = nil
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            do {
                let data = try MediaChip.eeprom.readImage(url)
                snapshot = StorageSnapshot(bytes: data)
                if baseline == nil { baseline = data }
            } catch { self.error = error.localizedDescription }
        }
    }

    static func checkRendering() -> Bool {
        guard let sample = EEPROMEvent("1 GPIO READ 195 0 END 1,2,3,4,5,6,7,8,9", id: 0) else { return false }
        return ImageRenderer(content: ByteTiming(event: sample).frame(width: 500)).cgImage != nil
    }
}

private extension EEPROMEvent {
    var badge: String {
        switch reply {
        case .none: return ""
        case .unknown: return "I²C1"
        case .miss: return "NACK · 地址"
        case .busy: return "NACK · 忙"
        case .wrap: return "页内回绕"
        case .protected: return "写保护"
        case .end: return "NACK · 结束"
        case .nack: return "NACK"
        case .ack: return "ACK"
        }
    }
}

private struct ByteTiming: View {
    let event: EEPROMEvent
    @StudioState private var bit = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(event.title).bold()
                if let value = event.value { Text("0x" + cellHex(Int(value))).monospaced() }
                Spacer()
                Text(event.gpio ? "PB6 / PB7" : "硬件 I²C1 · 无逐位采样").foregroundStyle(.secondary)
            }
            if let byte = event.value, let ninth = event.ninth {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        Text("位").frame(height: 20)
                        Text("SCL").frame(height: 28)
                        Text("SDA").frame(height: 28)
                        Text("值").frame(height: 20)
                    }.frame(width: 40)
                    ForEach(0..<9, id: \.self) { i in
                        let high = i == 8 ? ninth : byte & (128 >> i) != 0
                        let prev = i == 0 ? high : byte & (128 >> (i-1)) != 0
                        Button { bit = i } label: {
                            VStack(spacing: 0) {
                                Text(i == 8 ? (ninth ? "NACK" : "ACK") : "D\(7-i)").frame(height: 20)
                                WaveCell(clock: true, high: true, previous: false).stroke(Color.secondary, lineWidth: 1.5).frame(height: 28)
                                WaveCell(clock: false, high: high, previous: prev).stroke(Studio.accent, lineWidth: 2).frame(height: 28)
                                Text(high ? "1" : "0").frame(height: 20)
                            }.background(i == bit ? Studio.accent.opacity(0.2) : Color.secondary.opacity(0.04))
                        }.buttonStyle(.plain)
                    }
                }.font(.caption.monospaced())
                Text("第 \(bit+1) 拍 · \(event.samples[bit]) ns · 第九拍由\(event.phase == .read ? "主机" : "从机")应答")
                Text("等宽时序示意 · 点击各位查看仿真上升沿时间").font(.caption).foregroundStyle(.secondary)
            }
            if !event.explanation.isEmpty { Text(event.explanation).foregroundStyle(event.hasIssue ? Color.orange : Color.primary) }
        }.panelCard()
    }
}

private struct WaveCell: Shape {
    let clock: Bool
    let high: Bool
    let previous: Bool
    func path(in rect: CGRect) -> Path {
        let low = rect.maxY - 5, top = rect.minY + 5
        var path = Path()
        path.move(to: CGPoint(x: 0, y: previous ? top : low))
        if clock {
            for (fraction, y) in [(0.25, low), (0.25, top), (0.75, top), (0.75, low)] {
                path.addLine(to: CGPoint(x: rect.width * fraction, y: y))
            }
        } else { path.addLine(to: CGPoint(x: 0, y: high ? top : low)) }
        path.addLine(to: CGPoint(x: rect.width, y: clock || !high ? low : top))
        return path
    }
}

import AppKit
import SwiftUI
import LabCore

struct SerialEntry: Identifiable {
    let id = UUID()
    let timestamp = Date()
    let outgoing: Bool
    let data: Data
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()
    func text(hex: Bool) -> String {
        let bytes = hex ? data.map { String(format: "%02X", $0) }.joined(separator: " ") : decodeSerialText(data)
        return Self.formatter.string(from: timestamp) + (outgoing ? " TX  " : " RX  ") + bytes
    }
}

final class SerialFields: ObservableObject {
    @Published var command = ""
    @Published var hexMode = false
    @Published var showHex = false
    @Published var ending = LineEnding.none
    @Published var search = ""
    @Published var scroll = true
    @Published var wrap = true
    @Published var interval = 1000
}

struct SerialPane: View {
    @ObservedObject var model: LabModel
    let uart: Int
    var expanded = false
    @ObservedObject var fields: SerialFields
    @State private var viewID = UUID()
    @State private var options = false
    @State private var repeating = false

    private var filtered: [SerialEntry] {
        let entries = model.serialLog[uart-1]
        if fields.search.isEmpty { return entries }
        return entries.filter { $0.text(hex: fields.showHex).localizedCaseInsensitiveContains(fields.search) }
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("USART\(uart)").font(.subheadline.weight(.semibold).monospaced())
                        .foregroundStyle(uart == 1 ? Color.blue : Color.teal)
                    Text(uart == 1 ? "TX PA9 · RX PA10" : "TX PA2 · RX PA3").font(.caption2.monospaced()).foregroundStyle(.secondary)
                }
                Spacer()
                Text("RX \(model.received[uart - 1]) · TX \(model.sent[uart - 1])")
                    .font(.caption2.monospaced()).foregroundStyle(.secondary)
                if expanded {
                    Button {
                        options.toggle()
                    } label: {
                        Image(systemName: repeating ? "repeat.circle.fill" : "slider.horizontal.3")
                    }.help("搜索、日志、历史指令与定时发送")
                        .popover(isPresented: $options) { controls.padding().frame(width: 430) }
                }
                Toggle("HEX", isOn: $fields.showHex).toggleStyle(.button).controlSize(.small).help("以 HEX 查看接收字节")
                Button { model.exportSerial(uart) } label: { Image(systemName: "square.and.arrow.up") }
                    .help("导出已缓冲的原始接收字节")
                Button { model.clearSerial(uart) } label: { Image(systemName: "trash") }.help("清空串口显示")
            }
            .buttonStyle(.borderless)
            if expanded && (repeating || !fields.search.isEmpty || !fields.scroll || (uart == 1 && (!model.bridgeRX || !model.bridgeTX))) {
                HStack {
                    if repeating { Button("停止定时", role: .destructive) { repeating = false } }
                    if !fields.search.isEmpty { Button("取消筛选") { fields.search = "" } }
                    if !fields.scroll { Button("恢复跟随") { fields.scroll = true } }
                    if uart == 1 && !model.bridgeRX { Text("J8 接收断开") }
                    if uart == 1 && !model.bridgeTX { Text("J8 发送断开") }
                }.controlSize(.small).font(.caption)
            }
            ScrollViewReader { reader in
                ScrollView(fields.wrap ? .vertical : [.horizontal, .vertical]) {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        if expanded {
                            let entries = filtered
                            ForEach(entries) { item in
                                Text(item.text(hex: fields.showHex))
                                    .foregroundStyle(item.outgoing ? Color.blue : Color.primary)
                                    .font(.caption.monospaced()).textSelection(.enabled)
                            }
                            if entries.isEmpty { Text(fields.search.isEmpty ? (model.isRunning ? "等待固件输出" : "运行固件后在这里查看收发记录") : "没有匹配记录").foregroundStyle(.secondary) }
                        } else {
                        Text(display).font(.caption.monospaced()).textSelection(.enabled)
                            .foregroundStyle(model.serial[uart - 1].isEmpty ? .secondary : .primary)
                        }
                        Color.clear.frame(height: 1).id("serial-end")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .onAppear { if fields.scroll { reader.scrollTo("serial-end", anchor: .bottom) } }
                .onChange(of: fields.scroll) { _, follow in if follow { reader.scrollTo("serial-end", anchor: .bottom) } }
                .onChange(of: model.serialLog[uart - 1].last?.id) { _, _ in if fields.scroll { reader.scrollTo("serial-end", anchor: .bottom) } }
            }
            HStack {
                TextField(fields.hexMode ? "HEX 字节，例如 4C 45 44 31" : "发送到 USART\(uart)", text: $fields.command).onSubmit(send)
                Toggle("HEX", isOn: $fields.hexMode).toggleStyle(.button).controlSize(.small).help("以 HEX 解析发送内容")
                Picker("换行", selection: $fields.ending) { ForEach(LineEnding.allCases) { Text($0.rawValue).tag($0) } }
                    .labelsHidden().frame(width: 78)
                Button("发送", action: send).buttonStyle(.glassProminent).controlSize(.small).disabled(!model.isRunning || model.busy || (fields.command.isEmpty && fields.ending == .none))
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("serial-\(uart)")
        .task(id: repeating) {
            while repeating && !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(fields.interval)) } catch { return }
                guard repeating, model.isRunning else { break }
                send()
            }
        }
        .onChange(of: model.isRunning) { _, running in if !running { repeating = false } }
        .onChange(of: ObjectIdentifier(fields)) { _, _ in repeating = false; options = false }
        .onAppear { if expanded { model.visibleTerminals[viewID] = uart } }
        .onDisappear {
            if expanded { model.visibleTerminals[viewID] = nil }
            repeating = false
        }
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack {
                TextField("搜索收发日志", text: $fields.search)
                Toggle("跟随", isOn: $fields.scroll)
                Toggle("折行", isOn: $fields.wrap)
                Button("保存日志") { saveLog() }
            }
            HStack {
                Menu("历史") {
                    ForEach(model.sendHistory[uart-1], id: \.self) { command in
                        Button(command) { fields.command = command }
                    }
                }.fixedSize()
                Button("收藏指令") { model.shortcuts.append(fields.command) }
                    .disabled(fields.command.isEmpty || model.shortcuts.contains(fields.command))
                Spacer()
                Stepper("\(fields.interval) ms", value: $fields.interval, in: 100...60000, step: 100)
                Toggle("定时", isOn: $repeating).disabled(!model.isRunning || (!repeating && fields.command.isEmpty))
            }
            Text("时间戳与定时发送使用宿主机时间，仿真忙时跳过本次发送。").font(.caption).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(Array(model.shortcuts.enumerated()), id: \.offset) { pair in
                        Button(pair.element) {
                            model.send(pair.element, uart: uart, hexMode: false, ending: fields.ending)
                        }.disabled(!model.isRunning || model.busy)
                            .help("作为文本发送到当前串口")
                            .contextMenu { Button("移除") { model.shortcuts.removeAll { $0 == pair.element } } }
                    }
                }
            }
        }.controlSize(.small)
    }

    private func saveLog() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "USART\(uart).log"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try filtered.map { $0.text(hex: fields.showHex) }.joined(separator: "\n")
                .write(to: url, atomically: true, encoding: .utf8)
        } catch { model.report(error) }
    }

    private var display: String {
        let bytes = model.serial[uart - 1]
        if bytes.isEmpty { return "等待固件输出" }
        if fields.showHex { return bytes.map { String(format: "%02X", $0) }.joined(separator: " ") }
        return decodeSerialText(bytes)
    }

    private func send() {
        guard model.isRunning, !model.busy else { return }
        model.send(fields.command, uart: uart, hexMode: fields.hexMode, ending: fields.ending)
    }
}

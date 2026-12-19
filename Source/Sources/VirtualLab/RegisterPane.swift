import SwiftUI
import LabCore

struct RegisterPane: View {
    @ObservedObject var model: LabModel
    @StateObject private var fields = Fields()

    private final class Fields: ObservableObject {
        @Published var group = "GPIOC"
        @Published var search = ""
        @Published var selected: UInt32?
    }
    @AppStorage("registerFavorites") private var favorites = ""
    @StudioState private var tracking = false
    @StudioState private var showingHistory = false
    @StudioState private var pin: Pin?
    @StudioState private var binary = false
    private var stars: Set<String> { Set(favorites.split(separator: ",").map(String.init)) }
    private let groups = ["收藏", "TIM1","TIM2","TIM3","TIM4","TIM5","TIM6","TIM7","TIM8","GPIOA", "GPIOB", "GPIOC", "GPIOD", "GPIOE", "GPIOH", "RCC", "SYSCFG", "EXTI", "USART1", "USART2", "SysTick", "SPI1", "SPI2", "I2C1", "I2C2", "ADC1", "ADC_COMMON", "SDIO", "RTC", "USBFS"]
    private var rows: [Register] {
        if fields.search.isEmpty && fields.group == "收藏" { return Register.all.filter { stars.contains($0.name) } }
        if fields.search.isEmpty { return Register.all.filter { $0.name.hasPrefix(fields.group + "_") } }
        return Register.all.filter { $0.name.localizedCaseInsensitiveContains(fields.search) || hex($0.address).localizedCaseInsensitiveContains(fields.search) }
    }

    private func format(_ value: UInt32) -> String {
        guard binary else { return hex(value) }
        let bits = String(value, radix: 2)
        return String(repeating: "0", count: 32 - bits.count) + bits
    }
    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Picker("外设", selection: $fields.group) { ForEach(groups, id: \.self) { Text($0) } }
                    .labelsHidden().frame(width: 100)
                TextField("搜索名称或地址", text: $fields.search)
                Toggle("BIN", isOn: $binary).toggleStyle(.button)
                Button { model.inspect(rows) } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(!model.available || model.busy || rows.isEmpty)
                    .help("读取当前所列寄存器")
            }
            List(rows, selection: $fields.selected) { register in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(register.name).font(.caption.weight(.medium).monospaced())
                        Text(hex(register.address)).font(.caption2.monospaced()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(model.registers[register.address].map(format) ?? "—").font(.caption.monospaced())
                        .foregroundStyle(model.changedRegisters.contains(register.address) ? Color.orange : Color.primary)
                    Button {
                        var names = stars
                        if !names.insert(register.name).inserted { names.remove(register.name) }
                        favorites = names.sorted().joined(separator: ",")
                    } label: { Image(systemName: stars.contains(register.name) ? "star.fill" : "star") }
                        .buttonStyle(.borderless).help("切换收藏")
                }
                .tag(register.address)
            }
            .listStyle(.plain)
            if let selected = fields.selected, let register = Register.all.first(where: { $0.address == selected }) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(register.description).font(.caption)
                        Spacer()
                        Toggle("跟踪", isOn: $tracking).toggleStyle(.button)
                            .help("按工作区刷新周期读取当前寄存器")
                        Button("历史") { showingHistory = true }
                            .popover(isPresented: $showingHistory) {
                                RegisterChanges(name: register.name, entries: model.history.changes[selected] ?? [])
                            }
                    }.controlSize(.small)
                    if let pin, let range = pin.field(at: selected) {
                        Text(fieldLabel(pin, range, model.registers[selected]))
                            .font(.caption.monospaced()).foregroundStyle(Studio.accent)
                    }
                    if let value = model.registers[selected] {
                        HStack(spacing: 1) {
                            ForEach(0..<32, id: \.self) { i in
                                let bit = 31 - i
                                Text(String((value >> bit) & 1)).frame(maxWidth: .infinity)
                                    .background((value >> bit) & 1 == 1 ? Studio.accent.opacity(0.24) : Color.clear)
                                    .overlay {
                                        if pin?.field(at: selected)?.contains(bit) == true {
                                            Rectangle().strokeBorder(Studio.accent, lineWidth: 1)
                                        }
                                    }
                                    .help("位 \(bit)")
                            }
                        }.font(.caption.monospaced())
                        Text(TimerRegisters.fields(register, value: value).joined(separator: "  ·  ")).font(.caption)
                        if let text = TimerRegisters.summary(register.name, values: model.registers, clock: model.lessonClock) {
                            Text(text).font(.caption.monospacedDigit())
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("只读。为避免改变固件状态，USART_SR、USART_DR 和 SysTick_CTRL 不在读取列表。")
                .font(.caption2).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .onChange(of: model.registerFocus, initial: true) { _, _ in
            guard let target = model.registerPin else { return }
            model.registerPin = nil
            fields.search = ""
            fields.group = "GPIO" + target.port
            pin = target
            fields.selected = target.gpioBase
            tracking = true
            updateWatch()
        }
        .onChange(of: fields.selected) { _, _ in updateWatch() }
        .onChange(of: tracking) { _, _ in updateWatch() }
        .onChange(of: rows.map(\.address)) { _, addresses in
            if let selected = fields.selected, !addresses.contains(selected) { fields.selected = nil }
        }
        .onDisappear { model.watchedRegister = nil }
        .onAppear { updateWatch() }
    }

    private func updateWatch() {
        model.watchedRegister = tracking ? rows.first { $0.address == fields.selected } : nil
    }

    private func fieldLabel(_ pin: Pin, _ range: Range<Int>, _ word: UInt32?) -> String {
        let bits = range.count == 1 ? "\(range.lowerBound)" : "\(range.upperBound - 1):\(range.lowerBound)"
        let title = "\(pin) · 位 [\(bits)]"
        guard let word else { return title }
        let value = (word >> range.lowerBound) & ((UInt32(1) << range.count) - 1)
        let mode = fields.selected == pin.gpioBase ? " · " + ["输入","输出","复用","模拟"][Int(value)] : ""
        return "\(title) = \(value)" + mode
    }
}

private struct RegisterChanges: View {
    let name: String
    let entries: [RegisterChange]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(name) · 变化历史").font(.headline)
            Text("最近 32 次变化 · 本机采样时间 · 采样间的短脉冲可能遗漏")
                .font(.caption).foregroundStyle(.secondary)
            if entries.isEmpty {
                Text("尚未观察到变化。开启跟踪或手动刷新后再比较。")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(entries.indices, id: \.self) { i in
                            let entry = entries[i]
                            HStack {
                                Text(entry.time, style: .time)
                                Spacer()
                                Text(hex(entry.before) + " → " + hex(entry.after))
                            }
                            Text("变化位 " + changedBits(entry.mask)).foregroundStyle(Studio.accent)
                            Divider()
                        }
                    }.font(.caption.monospaced()).textSelection(.enabled)
                }.frame(height: 230)
            }
        }.padding().frame(width: 388)
    }

    private func changedBits(_ mask: UInt32) -> String {
        (0..<32).filter { mask & (UInt32(1) << $0) != 0 }.map { String($0) }.joined(separator: ", ")
    }
}

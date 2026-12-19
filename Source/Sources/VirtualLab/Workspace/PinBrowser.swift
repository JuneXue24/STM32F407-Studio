import SwiftUI
import LabCore

struct PinBrowser: View {
    @ObservedObject var model: LabModel
    @ObservedObject var instrument: InstrumentModel
    @StudioState private var query = ""
    @StudioState private var filter = "全部"
    private let pins = TraceSource.pins.compactMap { Pin($0.name) }
    private let functions = ["PB10":"AF1 TIM2_CH3 / AF4 I²C2 SCL", "PB11":"AF4 I²C2 SDA", "PE11":"AF1 TIM1_CH2",
                             "PB6":"AF4 I²C1 SCL", "PB7":"AF4 I²C1 SDA", "PA9":"AF7 USART1 TX", "PA10":"AF7 USART1 RX",
                             "PD12":"AF2 TIM4_CH1", "PD13":"AF2 TIM4_CH2", "PD14":"AF2 TIM4_CH3", "PC7":"AF3 TIM8_CH2"]
    private func detail(_ pin: Pin, _ registry: PinRegistry) -> String {
        var names = registry.owners[pin, default: []].map { $0.owner + " · " + $0.signal }
        if let shared = PinRegistry.shared(pin) { names.append(shared) }
        if let af = functions[pin.description] { names.append(af) }
        if let adc = LessonConfiguration.adc1Channel(for: pin) { names.append("ADC1_IN\(adc)") }
        return names.isEmpty ? "空闲" : names.joined(separator: " / ")
    }

    private func include(_ pin: Pin, _ registry: PinRegistry) -> Bool {
        guard query.isEmpty || (pin.description + detail(pin, registry)).localizedCaseInsensitiveContains(query) else { return false }
        switch filter {
        case "空闲": return !registry.occupied(pin) && PinRegistry.shared(pin) == nil
        case "占用": return registry.owners[pin] != nil
        case "复用": return PinRegistry.shared(pin) != nil
        case "冲突":
            return model.modules.contains { !$0.enabled && $0.assignments.contains { $0.pin == pin && !$0.passive } } && registry.occupied(pin)
        default: return true
        }
    }

    var body: some View {
        let registry = PinRegistry(model.modules, probes: instrument.settings.scopeConfig.sources + instrument.settings.logicConfig.sources)
        let visible = pins.filter { include($0, registry) }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("引脚资源").font(.title2.bold())
                Spacer()
                Button("复制接线表") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(visible.map { "\($0)\t" + detail($0, registry) }.joined(separator: "\n"), forType: .string)
                }
            }
            TextField("查找 GPIO、模块或功能", text: $query)
            Picker("筛选", selection: $filter) {
                ForEach(["全部", "空闲", "占用", "复用", "冲突"], id: \.self) { Text($0) }
            }.labelsHidden().pickerStyle(.segmented)
            Text("冲突列出未接线模块准备占用的忙碌引脚。AF 为常用功能提示，实际配置由固件决定。").font(.caption).foregroundStyle(.secondary)
            List(visible) { pin in
                HStack {
                    Text(pin.description).font(.body.monospaced().bold()).frame(width: 46)
                    Text(detail(pin, registry)).font(.caption).textSelection(.enabled)
                    Spacer()
                    if let owner = model.modules.first(where: { $0.enabled && $0.assignments.contains { $0.pin == pin } }) {
                        Button { model.selectedModule = owner.id; model.moduleFocus += 1 } label: { Image(systemName: "arrow.up.right") }.help("定位到 \(owner.name)")
                    }
                    Button { model.locateRegister(pin) } label: { Image(systemName: "memorychip") }
                        .help("查看 \(pin.description) 的 GPIO 寄存器")
                    Button { model.probe(pin) } label: { Image(systemName: "plus.circle") }.help("添加探针")
                }.buttonStyle(.borderless).padding(.vertical, 4)
            }
        }.padding(14)
    }
}

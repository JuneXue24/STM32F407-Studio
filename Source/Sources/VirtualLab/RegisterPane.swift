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

    private var catalog: ChipRegisterCatalog {
        RegisterCatalogIndex.catalog(for: model.registerChip)
    }

    private var stars: Set<String> { Set(favorites.split(separator: ",").map(String.init)) }

    private var groups: [String] {
        ["收藏"] + catalog.peripherals.map(\.name)
    }

    private var rows: [RegisterDescriptor] {
        if fields.search.isEmpty && fields.group == "收藏" {
            return catalog.allRegisters.filter { stars.contains($0.name) }
        }
        return catalog.search(fields.search, peripheral: fields.search.isEmpty ? fields.group : nil)
    }

    private func format(_ value: UInt32, width: RegisterWidth = .bits32) -> String {
        let masked = value & width.mask
        guard binary else {
            let digits = width.rawValue / 4
            return String(format: "0x%0*X", digits, masked)
        }
        let bits = String(masked, radix: 2)
        return String(repeating: "0", count: max(0, width.rawValue - bits.count)) + bits
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Picker("芯片", selection: $model.registerChip) {
                    Text("F407").tag(BoardProfile.xyd407)
                    Text("F103").tag(BoardProfile.mini103)
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 96)
                .help("独立切换 STM32F407VET6 / STM32F103C8T6 寄存器描述")
                Picker("外设", selection: $fields.group) { ForEach(groups, id: \.self) { Text($0) } }
                    .labelsHidden().frame(width: 100)
                TextField("搜索名称、外设或地址", text: $fields.search)
                Toggle("BIN", isOn: $binary).toggleStyle(.button)
                Button { model.inspectDescriptors(rows) } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(!model.available || model.busy || rows.isEmpty || model.registerChip != .xyd407)
                    .help("先去重再批量读取当前所列安全寄存器（危险项仅显示历史镜像）")
            }
            HStack(spacing: 6) {
                Text(catalog.referenceManual)
                    .font(.caption2.monospaced()).foregroundStyle(.secondary)
                Spacer()
                if let plan = model.lastRegisterRefresh {
                    Text("总线读 \(plan.safeReadAddresses.count) · 去重 \(plan.deduplicatedCount) · 镜像 \(plan.hazardousMirrorAddresses.count) · 跳过未映射 \(plan.unmappedSkippedAddresses.count)")
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            List(rows, selection: $fields.selected) { descriptor in
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(descriptor.name).font(.caption.weight(.medium).monospaced())
                            Text(descriptor.access.rawValue)
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .padding(.horizontal, 4).padding(.vertical, 1)
                                .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 3))
                            Text(descriptor.width.label)
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(.secondary)
                            if descriptor.isHazardousRead {
                                Text(descriptor.readSideEffect.badgeTitle)
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.orange)
                                    .padding(.horizontal, 4).padding(.vertical, 1)
                                    .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 3))
                            }
                        }
                        Text(hex(descriptor.address)).font(.caption2.monospaced()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if descriptor.isHazardousRead {
                        Text(model.registers[descriptor.address].map { format($0, width: descriptor.width) + " (镜像)" } ?? "历史镜像")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    } else {
                        Text(model.registers[descriptor.address].map { format($0, width: descriptor.width) } ?? "—")
                            .font(.caption.monospaced())
                            .foregroundStyle(model.changedRegisters.contains(descriptor.address) ? Color.orange : Color.primary)
                    }
                    Button {
                        var names = stars
                        if !names.insert(descriptor.name).inserted { names.remove(descriptor.name) }
                        favorites = names.sorted().joined(separator: ",")
                    } label: { Image(systemName: stars.contains(descriptor.name) ? "star.fill" : "star") }
                        .buttonStyle(.borderless).help("切换收藏")
                }
                .tag(descriptor.address)
            }
            .listStyle(.plain)
            if let selected = fields.selected, let descriptor = catalog.register(at: selected) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("\(descriptor.description) · \(descriptor.access.chineseLabel) · \(descriptor.width.label)")
                            .font(.caption)
                        Spacer()
                        Toggle("跟踪", isOn: $tracking).toggleStyle(.button)
                            .disabled(descriptor.isHazardousRead || model.registerChip != .xyd407)
                            .help(descriptor.isHazardousRead ? "危险读寄存器禁止主动轮询，仅显示历史镜像" : "按工作区刷新周期读取当前寄存器")
                        Button("历史") { showingHistory = true }
                            .popover(isPresented: $showingHistory) {
                                RegisterChanges(name: descriptor.name, entries: model.history.changes[selected] ?? [])
                            }
                    }.controlSize(.small)
                    if descriptor.isHazardousRead {
                        Text(descriptor.readSideEffect.summary)
                            .font(.caption2).foregroundStyle(.orange)
                    }
                    if model.registerChip == .xyd407, let pin, let range = pin.field(at: selected) {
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
                                        if model.registerChip == .xyd407, pin?.field(at: selected)?.contains(bit) == true {
                                            Rectangle().strokeBorder(Studio.accent, lineWidth: 1)
                                        }
                                    }
                                    .help("位 \(bit)")
                            }
                        }.font(.caption.monospaced())
                        let legacy = descriptor.legacyRegister
                        let decoded = TimerRegisters.fields(legacy, value: value)
                        if !decoded.isEmpty {
                            Text(decoded.joined(separator: "  ·  ")).font(.caption)
                        }
                        if model.registerChip == .xyd407,
                           let text = TimerRegisters.summary(legacy.name, values: model.registers, clock: model.lessonClock) {
                            Text(text).font(.caption.monospacedDigit())
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("按芯片/外设/寄存器分层索引：刷新前先去重再批量读，含读副作用的寄存器仅显示历史镜像，未映射区域不发起总线访问。")
                .font(.caption2).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .onChange(of: model.registerChip) { _, _ in
            if !groups.contains(fields.group) {
                fields.group = catalog.peripherals.first?.name ?? "收藏"
            }
            fields.selected = nil
            tracking = false
            updateWatch()
        }
        .onChange(of: model.registerFocus, initial: true) { _, _ in
            guard let target = model.registerPin else { return }
            model.registerPin = nil
            model.registerChip = .xyd407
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
        guard tracking, model.registerChip == .xyd407,
              let selected = fields.selected,
              let descriptor = rows.first(where: { $0.address == selected }),
              !descriptor.isHazardousRead else {
            model.watchedRegister = nil
            return
        }
        model.watchedRegister = descriptor.legacyRegister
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

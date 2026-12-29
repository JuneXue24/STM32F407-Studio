import LabCore
import SwiftUI

/// Only 64 visible cells, even for the 16 MiB NOR. No reads from a running peripheral.
struct SmartLockStorageGrid: View {
    @ObservedObject var bench: SmartLockBench
    let part: SmartLockMedium
    @StudioState private var selected = 0
    @StudioState private var address = "000"
    @StudioState private var draft = ""
    @StudioState private var note = ""

    private var start: Int { selected / 64 * 64 }
    private var editable: Bool {
        bench.probe == nil && SmartLockMedium(bench.eeprom) == part && !bench.eeprom.writeProtected
    }

    private func label(_ offset: Int) -> String {
        String(format: part.capacity <= 512 ? "%03X" : "%06X", offset)
    }

    private func select(_ offset: Int) {
        guard (0..<part.capacity).contains(offset) else { return }
        selected = offset
        address = label(offset)
        draft = ""
        note = ""
    }

    private func jump() {
        guard let offset = part.address(address) else {
            note = "地址范围 0x000–0x" + label(part.capacity - 1)
            return
        }
        select(offset)
    }

    private func applyByte() {
        guard editable, !bench.busy, part.address(address) == selected else { return }
        do {
            try bench.patch(part, at: selected, text: draft)
            note = "已修改副本中的 0x" + label(selected) + "。未执行总线写入。"
            draft = ""
        } catch { note = error.localizedDescription }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("地址 0x")
                TextField("十六进制", text: $address)
                    .frame(width: 85).monospaced().onSubmit(jump)
                Button("定位", action: jump)
                Spacer()
                Button("上 64 B") { select(start - 64) }.disabled(start == 0)
                Button("下 64 B") { select(start + 64) }.disabled(start + 64 >= part.capacity)
            }
            if bench.recordLesson != nil, SmartLockMedium(bench.eeprom) == part,
               let snapshot = SmartLockRecordSnapshot(bench.media, mode: bench.eeprom) {
                HStack {
                    Button("开机标志") { select(snapshot.flagAddress) }
                    Button("示例记录") { select(snapshot.recordAddress) }
                }
            }
            if case .flash(let model) = part { norNavigation(model) }
            comparison
            ScrollView(.horizontal) {
                Grid(horizontalSpacing: 6, verticalSpacing: 4) {
                    GridRow {
                        Text("偏移")
                        ForEach(0..<8, id: \.self) { col in Text("+\(col)") }
                    }.foregroundStyle(.secondary)
                    ForEach(0..<8, id: \.self) { row in
                        GridRow {
                            Text(label(start + row * 8)).foregroundStyle(.secondary)
                            ForEach(0..<8, id: \.self) { column in
                                cell(start + row * 8 + column)
                            }
                        }
                    }
                }.font(.system(.body, design: .monospaced)).padding(4)
            }
            if editable {
                Text("连续写入 · 每字节两位十六进制，空格分隔。最多撤销 16 步，导入、启动或改变对照会清空撤销。").font(.caption)
                HStack {
                    Text("0x" + label(selected)).monospaced()
                    TextField("例 AA 01 FF", text: $draft).frame(minWidth: 88).monospaced().onSubmit(applyByte)
                    Button("修改副本", action: applyByte)
                        .disabled(part.address(address) != selected || draft.isEmpty)
                    Button("撤销") { do { try bench.undoPatch(part); note = "已撤销上次编辑。" } catch { note = error.localizedDescription } }.disabled(bench.edits.last?.0 != part)
                }
            } else {
                Text("只读视图 · 选择可写的 EEPROM 教学副本即可编辑。").foregroundStyle(.secondary)
            }
            if !note.isEmpty { Text(note).font(.caption) }
        }
        .controlSize(.small)
        .onChange(of: bench.busy) { _, busy in if busy { draft = ""; note = "" } }
        .onChange(of: editable) { _, _ in draft = ""; note = "" }
    }

    private func norNavigation(_ model: NORFlashModel) -> some View {
        let sector = selected / 4096
        let page = selected / 256
        return VStack(alignment: .leading, spacing: 5) {
            Text("扇区 \(sector) · 页 \(page) · 页内偏移 \(selected % 256) B")
                .font(.system(.caption, design: .monospaced))
            HStack {
                Button("片首") { select(0) }.disabled(selected == 0)
                Button("上个扇区") { select((sector - 1) * 4096) }.disabled(sector == 0)
                Button("下个扇区") { select((sector + 1) * 4096) }.disabled(sector + 1 >= model.sectorCount)
                Button("片尾") { select(model.maxAddress) }.disabled(selected == model.maxAddress)
            }
        }
    }

    var comparisonSummary: String? {
        guard let old = bench.media.referenceByte(part, at: selected),
              let now = bench.media.byte(part, at: selected) else { return nil }
        let count = bench.media.changes(part, containing: selected).count
        return String(format: "本屏 64 B 变化 %d 处 · 0x%@  %02X → %02X", count, label(selected), old, now)
    }

    private var comparison: some View {
        let marked = bench.media.hasReference(part)
        let changes = bench.media.changes(part, containing: selected)
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Button(marked ? "更新对照" : "设为对照") { bench.media.markReference(part) }
                    .help("在内存中记住此型号的当前内容，方便冷启动后逐页比较。")
                if marked {
                    Button("移除对照") { bench.media.removeReference(part) }
                    Spacer()
                    Button("下个变化") {
                        if let next = changes.first(where: { $0 > selected }) ?? changes.first { select(next) }
                    }.disabled(changes.isEmpty)
                } else {
                    Text("可在编辑或冷启动前记下当前内容。").foregroundStyle(.secondary)
                }
            }
            if let comparisonSummary {
                Text(comparisonSummary).font(.system(.caption, design: .monospaced))
            }
        }
    }

    private func cell(_ offset: Int) -> some View {
        let value = bench.media.byte(part, at: offset)
        let text = value.map { String(format: "%02X", $0) } ?? "––"
        let old = bench.media.referenceByte(part, at: offset)
        let changed = old != nil && old != value
        let detail = changed ? "，对照值 0x" + String(format: "%02X", old ?? 0xff) : ""
        return Button { select(offset) } label: {
            Text(text).underline(changed).bold(changed).frame(width: 32, height: 22)
                .foregroundStyle(selected == offset ? Color.white : Color.primary)
                .background(selected == offset ? Color.accentColor : Color.secondary.opacity(0.09),
                            in: RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .help("0x" + label(offset) + " · 0x" + text + detail)
        .accessibilityLabel("地址 0x" + label(offset) + "，值 0x" + text + detail)
        .accessibilityAddTraits(selected == offset ? .isSelected : [])
    }
}

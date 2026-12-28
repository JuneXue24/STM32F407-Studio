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
            try bench.media.editEEPROM(bench.eeprom, at: selected, hex: draft)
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
            if part.capacity <= 512 && bench.recordLesson != nil {
                HStack {
                    Button("开机标志") { select(part == .c02 ? 0x20 : 0x120) }
                    Button("示例记录") { select(part == .c02 ? 0x28 : 0x130) }
                }
            }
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
                HStack {
                    Text("0x" + label(selected)).monospaced()
                    TextField("00–FF", text: $draft).frame(width: 66).monospaced().onSubmit(applyByte)
                    Button("修改副本", action: applyByte)
                        .disabled(part.address(address) != selected || draft.isEmpty)
                    Text("仅改内存").foregroundStyle(.secondary)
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

    private func cell(_ offset: Int) -> some View {
        let value = bench.media.byte(part, at: offset)
        let text = value.map { String(format: "%02X", $0) } ?? "––"
        return Button { select(offset) } label: {
            Text(text).frame(width: 32, height: 22)
                .foregroundStyle(selected == offset ? Color.white : Color.primary)
                .background(selected == offset ? Color.accentColor : Color.secondary.opacity(0.09),
                            in: RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("地址 0x" + label(offset) + "，值 0x" + text)
        .accessibilityAddTraits(selected == offset ? .isSelected : [])
    }
}

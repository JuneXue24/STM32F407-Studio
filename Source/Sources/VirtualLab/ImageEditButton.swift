import SwiftUI
import LabCore

struct ImageEditButton: View {
    @ObservedObject var model: LabModel
    let chip: MediaChip
    let start: Int
    let snapshot: StorageSnapshot?
    @StudioState private var editing = false

    var body: some View {
        Button("编辑 HEX…") { editing = true }
            .disabled(snapshot == nil || model.busy || !(model.state == .empty || model.state == .chosen))
            .help("停止仿真后编辑本地镜像，保存前自动备份")
            .sheet(isPresented: $editing) {
                if let snapshot {
                    ImageEditSheet(model: model, chip: chip, folder: model.mediaFolder,
                                   original: snapshot.bytes, start: start)
                }
            }
    }
}

struct ImageEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: LabModel
    let chip: MediaChip
    let folder: URL
    let original: Data
    @StudioState private var address: String
    @StudioState private var input: String
    @StudioState private var ascii = false
    @StudioState private var error = ""

    init(model: LabModel, chip: MediaChip, folder: URL, original: Data, start: Int) {
        self.model = model
        self.chip = chip
        self.folder = folder
        self.original = original
        let index = original.indices.contains(start) ? start : 0
        _address = State(initialValue: String(format: "0x%06X", index))
        _input = State(initialValue: String(format: "%02X", original[index]))
    }

    private func makePatch() throws -> ImagePatch {
        guard let n = DebugAddress.parse(address) else { throw LabFailure("请输入十六进制地址。") }
        return try ImagePatch(address: Int(n), input: input, ascii: ascii, chip: chip, norModel: model.norModel)
    }

    private var canSave: Bool {
        !model.busy && (model.state == .empty || model.state == .chosen) && folder == model.mediaFolder
    }

    var body: some View {
        let patch = try? makePatch()
        VStack(alignment: .leading, spacing: 12) {
            Text("\(chip.displayName(norModel: model.norModel)) · 编辑镜像").font(.title2.bold())
            Text("直接覆盖本地镜像，不执行芯片编程或擦除指令。保存时会在镜像旁备份原文件。")
                .foregroundStyle(.secondary)
            HStack {
                TextField("起始地址", text: $address).frame(width: 200)
                Spacer()
                Picker("输入格式", selection: $ascii) {
                    Text("HEX").tag(false)
                    Text("ASCII").tag(true)
                }.pickerStyle(.segmented).frame(width: 210)
            }
            TextField(ascii ? "输入可打印字符" : "输入十六进制字节，例如 48 69 21", text: $input, axis: .vertical)
                .lineLimit(2...4).font(.body.monospaced())
            if let patch {
                let old = original.subdata(in: patch.address..<(patch.address+patch.bytes.count))
                HStack {
                    Text("覆盖 \(patch.bytes.count) B · 不可打印字符显示为点")
                    Spacer()
                    if old == patch.bytes { Text("无变化").foregroundStyle(.secondary) }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(stride(from: 0, to: patch.bytes.count, by: 16)), id: \.self) { i in
                            let range = i..<min(i+16, patch.bytes.count)
                            line("原", patch.address+i, old.subdata(in: range))
                            line("新", patch.address+i, patch.bytes.subdata(in: range)).foregroundStyle(Studio.accent)
                            Divider()
                        }
                    }
                }.frame(height: 155)
            } else {
                Text("请输入完整字节，每次 1–256 B，不能超出镜像。").foregroundStyle(.orange)
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            HStack {
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("备份并保存") { save() }.buttonStyle(.glassProminent)
                    .disabled(!canSave || patch == nil)
            }
        }.padding(22).frame(width: 720)
        .onChange(of: ascii) { old, new in
            error = ""
            guard !input.isEmpty, let prev = try? ImagePatch(address: 0, input: input, ascii: old, chip: chip, norModel: model.norModel) else {
                input = ""; return
            }
            if new && !prev.bytes.allSatisfy({ (32...126).contains($0) }) {
                input = ""
                error = "原字节包含不可打印字符，请重新输入 ASCII 或取消后用 HEX 编辑。"
            } else { input = new ? ImagePatch.ascii(prev.bytes) : SerialBytes.hex(prev.bytes) }
        }
        .onChange(of: input) { _, _ in error = "" }
        .onChange(of: model.mediaFolder) { _, _ in dismiss() }
    }

    private func line(_ label: String, _ location: Int, _ data: Data) -> some View {
        HStack {
            Text(label)
            Text(String(format: "%06X", location))
            Text(SerialBytes.hex(data))
            Spacer()
            Text(ImagePatch.ascii(data))
        }.font(.caption.monospaced()).textSelection(.enabled)
    }

    private func save() {
        guard canSave else { return }
        do {
            _ = try makePatch().save(chip: chip, folder: folder, original: original, norModel: model.norModel)
            model.mediaRevision += 1
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

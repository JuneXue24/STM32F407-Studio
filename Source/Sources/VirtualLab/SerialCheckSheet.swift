import AppKit
import SwiftUI
import LabCore

struct SerialCheckSheet: View {
    @Environment(\.dismiss) private var dismiss
    let uart: Int
    let data: Data
    let received: Int
    @StudioState private var result: SerialFileCheck?
    @StudioState private var fileName = ""
    @StudioState private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("USART\(uart) · 接收校验", systemImage: "checkmark.seal").font(.title2.bold())
            Text("打开时的原始 RX 快照 · 不含时间戳和发送记录").foregroundStyle(.secondary)
            Text("已接收 \(received) B · 保留 \(data.count) B")
            Text(String(format: "CRC-32  %08X", SerialBytes.crc32(data))).monospaced().textSelection(.enabled)
            if received > data.count {
                Text("前 \(received-data.count) B 已被覆盖。CRC 仅覆盖保留部分。请清屏后重新接收再核对完整文件。")
                    .foregroundStyle(.orange)
            }
            if let result {
                Divider()
                Text(fileName).lineLimit(1).truncationMode(.middle)
                Text(String(format: "文件 CRC-32  %08X", result.expectedCRC)).monospaced()
                if let first = result.first {
                    Text("首个差异偏移 \(first) · 值不同 \(result.mismatches) B").foregroundStyle(.orange)
                    Text("相对文件少 \(result.missing) B · 多 \(result.extra) B")
                } else { Label("长度和所有字节一致", systemImage: "checkmark.circle").foregroundStyle(.green) }
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            HStack {
                Button("对比原始文件…") { compare() }.disabled(data.isEmpty || received != data.count)
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(22).frame(width: 460)
    }

    private func compare() {
        let panel = NSOpenPanel()
        panel.message = "从第一个字节开始核对，包含换行和文件头。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        result = nil
        error = ""
        do {
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw LabFailure("请选择普通文件。")
            }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let file = try handle.read(upToCount: SerialBytes.capacity + 1) ?? Data()
            guard file.count <= SerialBytes.capacity else { throw LabFailure("每路最多校验 128 KiB。") }
            fileName = url.lastPathComponent
            result = SerialFileCheck(received: data, file: file)
        } catch { self.error = error.localizedDescription }
    }
}

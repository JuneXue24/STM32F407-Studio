import SwiftUI
import LabCore

struct RAMCompareSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var flash: String
    @State private var ram = "0x20000000"
    @State private var length: String
    let submit: (Int, UInt32, Int) -> Void

    init(flashText: String, bulk: Bool, submit: @escaping (Int, UInt32, Int) -> Void) {
        _flash = State(initialValue: bulk ? "0x0000FE" : flashText)
        _length = State(initialValue: bulk ? "30000" : "256")
        self.submit = submit
    }

    private var buffer: (NORWritePlan, UInt32)? {
        guard let start = DebugAddress.parse(flash), let base = DebugAddress.parse(ram),
              let count = Int(length.trimmingCharacters(in: .whitespaces)),
              let plan = NORWritePlan(address: Int(start), count: count),
              FlashComparison.validBuffer(base, count: count) else { return nil }
        return (plan, base)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Flash 与 RAM 逐字节对比", systemImage: "memorychip").font(.title2.bold())
            Text("从暂停的仿真读取当前镜像和缓冲区，两边的数据都不会被改写。")
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Flash 起始地址")
                    TextField("十六进制", text: $flash)
                    Text("0x000000 – 0x7FFFFF")
                }
                GridRow {
                    Text("RAM 起始地址")
                    TextField("十六进制", text: $ram)
                    Text("SRAM 或 CCM")
                }
                GridRow {
                    Text("长度")
                    TextField("十进制", text: $length)
                    Text("字节（十进制）")
                }
            }.monospaced()
            if let (plan, base) = buffer {
                Text(String(format: "结束地址  Flash 0x%06X  ·  RAM 0x%08X", plan.range.upperBound-1, base + UInt32(plan.range.count-1)))
                    .monospaced().foregroundStyle(Studio.accent)
            } else {
                Text("检查长度和地址。缓冲区须完整落在 SRAM 或 CCM 内。").foregroundStyle(.orange)
            }
            HStack {
                Button("填入 30,000 B 实验参数") {
                    flash = "0x0000FE"; ram = "0x20000000"; length = "30000"
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("开始对比") {
                    if let (plan, base) = buffer { submit(plan.range.lowerBound, base, plan.range.count) }
                }.disabled(buffer == nil).keyboardShortcut(.defaultAction).buttonStyle(.glassProminent)
            }
        }.padding(24).frame(width: 535)
    }
}

struct FlashHistory: View {
    @Environment(\.dismiss) private var dismiss
    let changes: [NORChange]
    let jump: (Int) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("写入与擦除历史 · \(changes.count)").font(.title2.bold())
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("按完成时间倒序 · 最近 128 笔 · 点击地址定位到当前镜像").foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(changes.indices, id: \.self) { index in
                        let change = changes[index]
                        HStack {
                            Text("\(change.time) ns").frame(width: 136, alignment: .trailing)
                            Text(change.erase ? "擦除" : change.wraps ? "回绕" : "编程")
                                .foregroundStyle(change.wraps ? Color.orange : Color.primary)
                            Button(String(format: "0x%06X", change.address)) {
                                jump(change.address)
                                dismiss()
                            }.buttonStyle(.link)
                            Spacer()
                            Text("\(change.count) B")
                            Text("变化 \(change.changed) B").frame(width: 145, alignment: .trailing)
                        }.font(.body.monospaced()).padding(7)
                            .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        }.padding(20).frame(width: 650, height: 500)
    }
}

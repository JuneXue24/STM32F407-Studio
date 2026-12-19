import SwiftUI
import LabCore

struct NORPlanSheet: View {
    let start: Int
    var norModel: NORFlashModel = .w25q64
    let jump: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @StudioState private var input = ""
    @StudioState private var count = "300"
    private var plan: NORWritePlan? {
        guard let address = DebugAddress.parse(input), let length = Int(count) else { return nil }
        return NORWritePlan(address: Int(address), count: length, capacity: norModel.capacityBytes)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("跨页写入预览").font(.title2.bold())
                Spacer()
                Button("载入 300 B 示例") { input = "0000FE"; count = "300" }
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                TextField("起始地址（十六进制）", text: $input)
                TextField("长度（十进制字节）", text: $count)
            }
            if let plan {
                Text("共 \(plan.range.count) B · 分 \(plan.pages) 次页编程 · 每段都需独立写使能")
                List(0..<plan.pages, id: \.self) { i in
                    if let part = plan.chunk(i) {
                        HStack {
                            Text("#\(i+1)").frame(minWidth: 54, alignment: .leading)
                            Text(String(format:"0x%06X – 0x%06X", part.lowerBound, part.upperBound-1))
                            Spacer()
                            Text("\(part.count) B")
                            Button("定位") { jump(part.lowerBound); dismiss() }.buttonStyle(.link)
                        }.font(.callout.monospaced())
                    }
                }.frame(height: 225)
                Text("每段长度 = min(256 − 页内偏移, 剩余长度)。计数器必须能表示 256。")
            } else {
                Text("请检查地址与长度，整个区间必须位于 0x000000–\(norModel.maxAddressHex)。").foregroundStyle(.orange)
            }
            Text("只计算地址和长度，不修改 Flash。").font(.caption).foregroundStyle(.secondary)
        }.padding(22).frame(width: 560).onAppear { input = String(format:"%06X",start) }
    }
}

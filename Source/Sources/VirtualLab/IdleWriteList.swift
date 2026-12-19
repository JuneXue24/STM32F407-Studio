import LabCore
import SwiftUI

struct IdleWriteList: View {
    let layout: IdleLayout
    let writes: [IdleWrite]
    let count: Int
    @StudioState private var byAddress = false

    private var visible: [IdleWrite] {
        guard byAddress else { return writes }
        return writes.sorted { ($0.address, $0.id) < ($1.address, $1.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Text("每区 \(layout.capacity) B").bold()
                ForEach(layout.bases.indices, id: \.self) { i in
                    Text(String(format: "M%d  0x%08X", i, layout.bases[i])).font(.callout.monospaced())
                }
                Spacer()
                Picker("排序", selection: $byAddress) {
                    Text("接收顺序").tag(false)
                    Text("按地址").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 180)
            }
            let finalStart = max(0, count - layout.period)
            Text("本帧共写入 \(count) B，\(finalStart) 次写入随后被覆盖。各地址最后一次写入位于偏移 \(finalStart) 至 \(count - 1)。")
                .font(.callout).monospacedDigit()
            if count > writes.count {
                Label(finalStart >= writes.count
                      ? "仅保存前 \(writes.count) B，最后写入的字节均在预览之外。"
                      : "仅保存前 \(writes.count) B，覆盖判断计入后续成功搬运的字节。", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            HStack {
                Text("帧内偏移").frame(width: 80)
                Text("HEX").frame(width: 54)
                Text("ASCII").frame(width: 54)
                Text("缓冲区下标").frame(width: 112)
                Text("SRAM 地址").frame(width: 136)
                Text("同帧后续写入")
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 12)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(visible) { write in
                        HStack {
                            Text("\(write.id)").frame(width: 80)
                            Text(String(format: "%02X", Int(write.value))).bold().frame(width: 54)
                            Text((32...126).contains(write.value) ? String(UnicodeScalar(write.value)) : "·")
                                .frame(width: 54)
                            Text("M\(write.bank)[\(write.index)]").frame(width: 112)
                            Text(String(format: "0x%08X", write.address)).frame(width: 136)
                            if let next = write.replacedBy {
                                Text("被偏移 \(next) 覆盖").foregroundStyle(.orange)
                            } else {
                                Text("本帧最后一次写入").foregroundStyle(.secondary)
                            }
                        }.font(.callout.monospaced()).padding(.vertical, 5)
                        Divider()
                    }
                }.textSelection(.enabled)
            }.panelCard()
            Text("偏移和下标从 0 开始。只追踪该帧的 DMA 写入，后续帧或 CPU 可能已修改内存。CSV 始终按接收顺序导出。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

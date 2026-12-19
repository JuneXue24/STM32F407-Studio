import LabCore
import SwiftUI

struct FrameBrowser: View {
    let items: [TraceAnnotation]
    let start: Int64
    let omitted: Int
    let select: (TraceAnnotation) -> Void
    @StudioState private var query = ""

    var body: some View {
        let matches = items.indices.filter { query.isEmpty || items[$0].text.localizedCaseInsensitiveContains(query) }
        VStack(alignment: .leading, spacing: 9) {
            Text("帧列表 · \(matches.count) / \(items.count)").font(.headline)
            TextField("搜索地址、字节或 NACK", text: $query)
            if omitted > 0 {
                Text("预览省略了边沿，已停用逐位解码。请缩短采集窗口再试。").foregroundStyle(.orange)
            }
            Text("相对采集起点 · 点击定位波形。硬件事务仅标记事件时间。")
                .font(.caption).foregroundStyle(.secondary)
            if matches.isEmpty {
                Text(items.isEmpty ? "没有可解码数据，请检查协议、GPIO 探针与片选设置。" : "没有匹配的记录。")
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(matches, id: \.self) { index in
                            let item = items[index]
                            Button { select(item) } label: {
                                HStack {
                                    Text(String(format: "+%.3f µs", Double(item.time - start) / 1000))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text(item.text)
                                    Image(systemName: "scope")
                                }.padding(6).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Divider()
                        }
                    }.font(.caption.monospaced())
                }.frame(height: 260)
            }
        }.padding().frame(width: 420)
    }
}

struct SampleStrip: View {
    @ObservedObject var instrument: InstrumentModel
    let item: TraceAnnotation

    var body: some View {
        HStack {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    Button(item.text) { instrument.inspectFrame(item) }.help("重新定位这一帧")
                    if !item.samples.isEmpty {
                        Text(item.samples.first?.second == nil ? "SDA" : "MOSI/MISO")
                        ForEach(item.samples.indices, id: \.self) { index in
                            let sample = item.samples[index]
                            Button {
                                if !instrument.shownWindow.contains(sample.time) { instrument.inspectFrame(item) }
                                instrument.cursorA = instrument.cursorPosition(sample.time)
                            } label: {
                                VStack(spacing: 1) {
                                    Text(sample.bit.map { "D\($0)" } ?? "应答").foregroundStyle(.secondary)
                                    Text(sample.label)
                                }
                            }.help("移动游标 A 到采样点 · \(sample.time) ns")
                        }
                    } else if item.end == item.time { Text("事件时间点") }
                }
            }
            Button { instrument.inspected = nil } label: { Image(systemName: "xmark.circle") }.help("关闭逐位查看")
        }.controlSize(.small).font(.caption.monospaced())
    }
}

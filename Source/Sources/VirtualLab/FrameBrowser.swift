import LabCore
import SwiftUI

struct FrameBrowser: View {
    let items: [TraceAnnotation]
    let start: Int64
    let omitted: Int
    let select: (TraceAnnotation) -> Void
    @StudioState private var query = ""

    var body: some View {
        let matches = items.indices.filter { index in
            guard !query.isEmpty else { return true }
            let item = items[index]
            return item.text.localizedCaseInsensitiveContains(query)
                || item.provenance.rawValue.localizedCaseInsensitiveContains(query)
                || (item.detail?.localizedCaseInsensitiveContains(query) ?? false)
        }
        VStack(alignment: .leading, spacing: 9) {
            Text("帧列表 · \(matches.count) / \(items.count)").font(.headline)
            TextField("搜索 ID、站号、异常、线级/模型或 CRC", text: $query)
            if omitted > 0 {
                Text("预览省略了边沿，已停用逐位解码。请缩短采集窗口再试。").foregroundStyle(.orange)
            }
            Text("相对采集起点 · 点击定位原始区间。逐条区分“线级信号”与“模型事务”。")
                .font(.caption).foregroundStyle(.secondary)
            if matches.isEmpty {
                Text(items.isEmpty ? "没有可解码数据，请检查协议、GPIO 探针与通道设置。" : "没有匹配的记录。")
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(matches, id: \.self) { index in
                            let item = items[index]
                            Button { select(item) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(String(format: "+%.3f µs", Double(item.time - start) / 1000))
                                            .foregroundStyle(.secondary)
                                        Text(item.provenance.rawValue)
                                            .font(.caption2)
                                            .padding(.horizontal, 5).padding(.vertical, 1)
                                            .background(item.provenance == .lineSignal ? Color.blue.opacity(0.16) : Color.purple.opacity(0.16), in: Capsule())
                                        Spacer()
                                        Text(item.text).lineLimit(1)
                                        Image(systemName: "scope")
                                    }
                                    if let detail = item.detail {
                                        Text(detail)
                                            .font(.caption2)
                                            .foregroundStyle(item.verification?.hasFailure == true ? Color.red : Color.secondary)
                                            .lineLimit(1)
                                    }
                                }.padding(6).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Divider()
                        }
                    }.font(.caption.monospaced())
                }.frame(height: 280)
            }
        }.padding().frame(width: 480)
    }
}

struct SampleStrip: View {
    @ObservedObject var instrument: InstrumentModel
    let item: TraceAnnotation

    var body: some View {
        HStack {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    Text(item.provenance.rawValue)
                        .font(.caption2)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(item.provenance == .lineSignal ? Color.blue.opacity(0.16) : Color.purple.opacity(0.16), in: Capsule())
                    Button(item.text) { instrument.inspectFrame(item) }.help("重新定位到原始区间")
                    if let detail = item.detail {
                        Text(detail)
                            .foregroundStyle(item.verification?.hasFailure == true ? Color.red : Color.secondary)
                    }
                    if !item.samples.isEmpty {
                        Text(item.samples.first?.second == nil ? "BIT" : "MOSI/MISO")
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

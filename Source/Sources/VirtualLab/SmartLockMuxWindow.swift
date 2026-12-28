import LabCore
import SwiftUI

struct SmartLockMuxWindow: View {
    @ObservedObject var model: LabModel
    @ObservedObject var bench: SmartLockBench

    var body: some View {
        SmartLockTool(model: model, bench: bench, title: "GPIOB 复用",
                      canRun: bench.image != nil && bench.observeIO) {
            Menu("载入自检") {
                ForEach(SmartLockSignalProbe.allCases, id: \.self) { mode in
                    Button(mode.title) { bench.open(.signals(mode)) }
                }
            }.fixedSize()
        } content: {
            Toggle("下次冷启动只读观测 PB4、PB3、TIM3、TIM2 和 USART2", isOn: $bench.observeIO)
                .disabled(bench.image == nil || bench.probe != nil)
            if let io = bench.result?.internalIO {
                HStack {
                    Text("上次冷启动 · \(io.milliseconds) ms").font(.headline)
                    Spacer()
                    Button("导出复用 CSV…") { bench.saveMux(io) }
                }
                SmartLockMuxReadout(io: io)
            } else {
                Text(bench.result == nil ? "可载入「暂时切换 PB4 与 PB3 后恢复」自检，冷启动查看同刻写入。" :
                        "上次启动未观测复用。请载入双定时器自检，或为教学固件开启观测后冷启动。")
            }
        }
    }
}

struct SmartLockMuxReadout: View {
    let io: SmartLockIO

    private func state(_ pin: SmartLockIO.PinMux) -> String {
        "M\(pin.mode.rawValue) AF\(pin.af) · \(pin.status.rawValue)"
    }

    var body: some View {
        let mux = io.mux
        let omitted = mux.count - UInt64(mux.events.count)
        VStack(alignment: .leading, spacing: 10) {
            GroupBox("全程累计 · 匹配时长 / 其中通道为高") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("PB4 → TIM3 CH1 (AF2)   \(mux.pb4MatchedNS) / \(mux.pb4HighNS) ns")
                    Text("PB3 → TIM2 CH2 (AF1)   \(mux.pb3MatchedNS) / \(mux.pb3HighNS) ns")
                    Text("只比较配置与内部通道，未测量引脚电平，J3 未连接。")
                        .font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
            }
            Text("配置变化 · 共 \(mux.count) 次 · 保留 \(mux.events.count) 次").font(.headline)
            if omitted > 0 {
                Text("记录已截断，窗口与 CSV 均省略最早 \(omitted) 次变化。累计仍覆盖全程。")
                    .foregroundStyle(.orange)
            } else if mux.events.isEmpty {
                Text("未发生配置变化，CSV 仅含末态和汇总。")
            }
            Text("M 为 MODER，AF 为 AFRL。同刻写入按原序号排列。")
                .font(.caption).foregroundStyle(.secondary)
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                    GridRow {
                        Text("序号"); Text("时间 (ns)"); Text("PB4"); Text("PB3")
                    }.bold()
                    // Equal timestamps can carry distinct writes. Keep the observer's order and CSV sequence.
                    ForEach(mux.events.indices, id: \.self) { index in
                        let event = mux.events[index]
                        GridRow {
                            Text(String(omitted + UInt64(index + 1)))
                            Text(String(event.timeNS))
                            Text(state(event.pb4))
                            Text(state(event.pb3))
                        }
                    }
                    Divider()
                    GridRow {
                        Text("末态")
                        Text(String(UInt64(io.milliseconds) * 1_000_000))
                        Text(state(io.pb4))
                        Text(state(io.pb3))
                    }.bold()
                }.font(.callout).fixedSize().padding(.bottom, 8)
            }
        }.monospacedDigit().textSelection(.enabled)
    }
}

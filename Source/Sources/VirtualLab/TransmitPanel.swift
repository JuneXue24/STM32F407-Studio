import LabCore
import SwiftUI

struct TransmitPanel: View {
    let state: SerialTransmit
    let worker: SessionScheduler
    @StudioState private var showHistory = false
    let timing: SerialTiming?
    var diagnosis: TransmitDiagnosis? = nil

    private var phase: String {
        switch state.phase {
        case .none: return state.unconfigured ? "未配置发送 DMA" : "尚无发送记录"
        case .active: return state.dmat && state.cr1 & 0x2008 == 0x2008 && timing?.baud != nil ? "传输中" : "等待串口就绪"
        case .done: return "搬运完成"
        case .stopped: return "已中止"
        case .error: return state.compatibilityIssue == nil ? "传输错误" : "仿真兼容性异常"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("USART\(state.uart) · 固件发送").font(.headline)
                Text(state.stream.name).foregroundStyle(.secondary)
                Spacer()
                Button("发送历史…") { showHistory = true }
                if let timing, let baud = timing.baud {
                    Text("\(String(baud)) Bd · \(timing.format)").monospacedDigit()
                }
            }
            HStack(alignment: .top, spacing: 12) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("当前寄存器").font(.headline)
                        Group {
                            Text(String(format: "SxCR  0x%08X   CH%u  PL%u  EN %u", state.control, state.channel, state.priority, state.control & 1))
                            Text(String(format: "M0AR  0x%08X", state.memory))
                            Text(String(format: "PAR   0x%08X", state.peripheral))
                            Text("NDTR  \(state.remaining)    DMAT \(state.dmat ? 1 : 0)")
                            Text(String(format: "HTIF %u   TCIF %u   TEIF %u", state.flags >> 4 & 1,
                                        state.flags >> 5 & 1, state.flags >> 3 & 1))
                        }.font(.callout.monospaced())
                        Divider()
                        if let diagnosis {
                            Label(diagnosis.status.rawValue + " · " + diagnosis.rule,
                                  systemImage: diagnosis.warning ? "exclamationmark.triangle" : "info.circle")
                                .foregroundStyle(diagnosis.warning ? Color.orange : Color.primary)
                            Text(diagnosis.detail)
                            Text("暂停于 \(diagnosis.timeUS) µs · \(diagnosis.evidence)")
                                .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                            Text(diagnosis.action).font(.callout)
                        } else {
                            Text("需暂停并取得完整快照后才能诊断时钟和引脚。").foregroundStyle(.secondary)
                            if state.unconfigured {
                                Label("当前未配置发送 DMA。CPU 直接写 DR 的数据可在串口助手查看。",systemImage: "info.circle")
                                    .foregroundStyle(.secondary)
                            } else if timing?.baud == nil {
                                Label("尚未取得有效波特率，请检查 BRR。", systemImage: "exclamationmark.triangle")
                            }
                            ForEach(state.issues, id: \.self) { issue in
                                Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                            }
                            if !state.unconfigured && state.issues.isEmpty && timing?.baud != nil {
                                Label("基本配置符合发送模型", systemImage: "checkmark.circle").foregroundStyle(Studio.accent)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.panelCard().frame(minWidth: 325, maxWidth: 390)
                ScrollView {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("最近一次发送 · " + phase).font(.headline)
                        if state.phase == .none {
                            Text("请用「发送与双缓冲实验」推进 2 ms，或让固件开启此流向 USART_DR 搬运数据。")
                        } else {
                            Text("已写入 DR  \(state.moved) / \(state.total) B").monospacedDigit()
                            ProgressView(value: Double(state.moved), total: Double(max(1, state.total))).tint(Studio.accent)
                            Text(String(format: "起始地址 0x%08X   MINC %u", state.origin, state.initialControl >> 10 & 1))
                                .font(.callout.monospaced())
                            if state.initialControl & 1024 == 0 && state.total > 1 {
                                Text("启动时 MINC 为 0，每次从同一地址取数。").foregroundStyle(.orange)
                            }
                            if !state.bytes.isEmpty {
                                HStack {
                                    Text("前 \(state.bytes.count) B").font(.caption)
                                    Spacer()
                                    Button("复制 HEX") {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(SerialBytes.hex(state.bytes), forType: .string)
                                    }.controlSize(.small)
                                }
                                Text(SerialBytes.hex(state.bytes)).font(.callout.monospaced())
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(String(decoding: state.bytes.map { (32...126).contains($0) ? $0 : 46 }, as: UTF8.self))
                                    .font(.callout.monospaced()).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.panelCard()
            }.textSelection(.enabled)
            Text("记录最近一次 DMA 写入 DR 的前 256 B。固件可以清除 TCIF 或重配寄存器。DMA 搬运完成不能证明最后一位已离开发送引脚。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .sheet(isPresented: $showHistory) {
            TransmitHistorySheet(worker: worker, uart: state.uart)
        }
    }
}

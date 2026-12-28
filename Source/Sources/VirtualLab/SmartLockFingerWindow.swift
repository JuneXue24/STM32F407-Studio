import LabCore
import SwiftUI

struct SmartLockFingerWindow: View {
    @ObservedObject var model: LabModel
    @ObservedObject var bench: SmartLockBench

    var body: some View {
        SmartLockInputTool(model: model, bench: bench, title: "MG200 虚拟指纹",
                           probe: .mg200, section: .finger, pending: bench.fingerprint.title) {
            HStack {
                Button { bench.fingerprint = .normal } label: {
                    Label("自动按放", systemImage: "hand.tap")
                }
                Button("移开手指") { bench.fingerprint = .absent }
                if bench.probe == nil {
                    Button("断开模块") { bench.fingerprint = .off }
                }
            }
            Picker("USART6 场景", selection: $bench.fingerprint) {
                ForEach(MG200Mode.allCases.filter { $0 != .off || bench.probe == nil }, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            Text("仅模拟检测电平和协议应答，不采集指纹。登记与删除由虚拟固件发起，结果不跨冷启动保留。")
                .font(.callout)
        } readout: {
            if let run = bench.result, let mg = run.mg200 {
                Text(mg.summary).monospacedDigit().textSelection(.enabled)
                if bench.probe == .mg200, let row = run.samples.last {
                    Text("自检固件 · \(hex(row.ram0)) · RXNE 接收 \(row.ram4) B · IDLE \(row.ram18) 次")
                    SmartLockProbeCSV(name: "MG200") { mg.csv }
                }
                Text("PC1 供电 / PC0 检测 / USART6 请求与应答").font(.headline)
                SmartLockEventList(lines: mg.transitions)
            } else {
                Text("上次未接入 MG200 模型。")
            }
        }
    }
}

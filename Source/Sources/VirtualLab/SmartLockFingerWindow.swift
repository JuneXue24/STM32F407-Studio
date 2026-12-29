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
            if bench.probe == .mg200, let install = model.install {
                Button("开始三次手动按放") { bench.startTouches(install) }
                Text("单次冷启动，使用正常应答。每次输入暂停虚拟时间，前三次采集后自动完成其余自检。")
                    .font(.callout)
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
                if run.manualTouches {
                    Text("手动按放 · 前六次 PC0 变化（µs）").font(.headline)
                    Text(mg.events.filter { $0.kind == .detect }.prefix(6).map { String($0.us) }.joined(separator: " → "))
                        .monospacedDigit()
                }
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
        .overlay {
            if bench.probe == .mg200, let session = bench.lesson {
                VStack(spacing: 12) {
                    if let step = bench.inputStep {
                        Text("第 \(step / 2 + 1) 次采集 · 虚拟时间暂停在 \(SmartLockRun.touchTimes[step]) ms").font(.headline)
                        Button(step.isMultiple(of: 2) ? "按放手指" : "移开手指") {
                            bench.confirmInput(step, session: session)
                        }.buttonStyle(.borderedProminent)
                        Text("每步等待 45 秒，超时后保留上次报告。").font(.callout)
                    } else {
                        ProgressView("正在推进虚拟 CPU…")
                    }
                    Button("取消练习") { session.cancel() }
                }.padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .onDisappear { if bench.probe == .mg200 { bench.lesson?.cancel() } }
    }
}

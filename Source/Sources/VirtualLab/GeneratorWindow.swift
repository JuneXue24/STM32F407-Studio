import SwiftUI
import LabCore

struct GeneratorWindow: View {
    @ObservedObject var model: LabModel
    @ObservedObject var instrument: InstrumentModel

    private var targets: [ModuleSpec] {
        model.modules.filter { $0.enabled && [.photoresistor, .mq2, .digitalInput].contains($0.kind) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("信号发生器", systemImage: "waveform.path").font(.title2.bold())
                Spacer()
                Button("查看仪器") { model.select(.instruments) }
            }
            if !model.available {
                Text("请先载入固件。可打开「光敏与 MQ-2」示例，再在主窗口运行。")
                    .foregroundStyle(.secondary)
            }
            if targets.isEmpty {
                ContentUnavailableView("暂无输出通道", systemImage: "cable.connector",
                                       description: Text("在「我的模块」接入光敏、MQ-2 或数字输入模块。"))
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(targets, id: \.id) { item in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text(item.name).font(.headline)
                                    Spacer()
                                    Text(item.assignments.first?.pin.description ?? item.pin)
                                        .font(.body.monospaced()).foregroundStyle(.secondary)
                                }
                                if item.kind == .digitalInput {
                                    InputControls(model: model, module: item, standalone: true)
                                        .disabled(instrument.busy)
                                } else if let lesson = item.lesson {
                                    WaveControls(model: model, instrument: instrument, module: item,
                                                 level: model.analogLevels[item.id] ?? lesson.analogLevel,
                                                 standalone: true)
                                }
                            }.panelCard()
                        }
                    }.padding(4)
                }
            }
            Button("打开双通道 ADC 示例") { model.example(.analog) }
                .disabled(model.available || model.busy)
            Text("关闭窗口后保持输出。点「恢复传感器」结束该路模拟输出。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(minWidth: 445, minHeight: 450, alignment: .topLeading)
        .background { StudioBackdrop() }
        .onAppear { instrument.generatorVisible = true }
        .onDisappear { instrument.generatorVisible = false }
    }
}

struct WavePreview: View {
    let settings: WaveSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Canvas { context, size in
                var grid = Path()
                for i in 1..<8 {
                    let x = size.width * CGFloat(i) / 8
                    grid.move(to: CGPoint(x: x, y: 0))
                    grid.addLine(to: CGPoint(x: x, y: size.height))
                }
                for i in 1..<4 {
                    let y = size.height * CGFloat(i) / 4
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: size.width, y: y))
                }
                context.stroke(grid, with: .color(.secondary.opacity(0.18)), lineWidth: 0.7)
                var trace = Path()
                let count = settings.steps * 2
                for i in 0..<count {
                    let y = 3 + (size.height - 6) * (1 - CGFloat(settings.sample(i)) / 3300)
                    let point = CGPoint(x: size.width * CGFloat(i) / CGFloat(count), y: y)
                    if i == 0 { trace.move(to: point) } else { trace.addLine(to: point) }
                    trace.addLine(to: CGPoint(x: size.width * CGFloat(i+1) / CGFloat(count), y: y))
                }
                context.stroke(trace, with: .color(Studio.accent), lineWidth: 1.8)
            }.frame(height: 82).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            Text("设置预览 · 0–3.3 V · " + settings.description).font(.caption.monospacedDigit())
        }
    }
}

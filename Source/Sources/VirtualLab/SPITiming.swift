import SwiftUI
import LabCore

struct TimingSelection: Identifiable {
    let id = UUID()
    let record: NORTransaction
    let capture: SPICapture?
}

struct SPITimingSheet: View {
    let item: TimingSelection
    @Environment(\.dismiss) private var dismiss
    @StudioState private var index = 0
    @StudioState private var bit = 0
    @StudioState private var mode = 0
    private var tx: NORTransaction { item.record }
    private var actual: SPICapture? { item.capture }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(tx.title, systemImage: "waveform.path.ecg").font(.title2.bold())
                Spacer()
                if let gpio = tx.gpioMode { Text("GPIO · 模式 \(gpio)") }
                else {
                    Picker("示意", selection: $mode) {
                        Text("模式 0").tag(0)
                        Text("模式 3").tag(3)
                    }.pickerStyle(.segmented).frame(width: 195)
                }
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let issue = tx.diagnosis { Text(issue).foregroundStyle(.orange) }
            Text(actual == nil ? "字节时序示意 · 按事务记录等间隔绘制，不能用于测频" :
                    "GPIO 实采 · 已核对片选、采样边沿及双向数据").foregroundStyle(Studio.accent)
            HStack {
                Button("上个字节") { index -= 1 }.disabled(index == 0)
                Text("第 \(index+1) / \(tx.tx.count) 字节").monospacedDigit()
                Button("下个字节") { index += 1 }.disabled(index+1 == tx.tx.count)
                Spacer()
                Button("指令") { index = 0 }
                if tx.isTransfer && tx.tx.count > tx.header {
                    Button("首个数据") { index = tx.header }
                }
                Button("末字节") { index = tx.tx.count-1 }
            }
            if tx.tx.count > 1 {
                Slider(value: Binding(get: { Double(index) }, set: { index = Int($0.rounded()) }),
                       in: 0...Double(tx.tx.count-1), step: 1)
            }
            if tx.length > tx.tx.count {
                Text("总线共 \(tx.length) 字节，此处仅保留前 \(tx.tx.count) 字节。").font(.caption)
            }
            HStack {
                Text(tx.phase(at: index)).bold()
                Spacer()
                Text(String(format: "MOSI  %02X     MISO  %02X", tx.tx[index], tx.rx[index])).monospaced()
            }
            SPIWaveform(tx: tx, capture: actual, byte: index, selected: bit, mode: tx.gpioMode ?? mode)
                .frame(height: 220).padding(10).background(Studio.surface, in: RoundedRectangle(cornerRadius: 12))
            HStack {
                Text("采样位")
                ForEach(0..<8, id: \.self) { n in
                    Button("D\(7-n)") { bit = n }
                        .tint(bit == n ? Studio.accent : .secondary).buttonStyle(.borderedProminent)
                }
                Spacer()
                Text("MSB 先行").foregroundStyle(.secondary)
            }
            HStack {
                let shift = 7-bit
                Text("D\(shift)  ↑   MOSI \((tx.tx[index] >> shift) & 1)    MISO \((tx.rx[index] >> shift) & 1)")
                Spacer()
                if let actual {
                    Text("采样时刻 \(actual.samples[index*8+bit]) ns")
                } else {
                    Text("上升沿采样 · 下降沿更新")
                }
            }.font(.callout.monospaced())
        }.padding(22).frame(width: 740).background { StudioBackdrop() }
    }
}

private struct SPIWaveform: View {
    let tx: NORTransaction
    let capture: SPICapture?
    let byte: Int
    let selected: Int
    let mode: Int

    var body: some View {
        Canvas { context, size in
            let width = size.width-80
            let left: CGFloat = 66
            let window = capture?.window(byte: byte)
            func x(_ time: Int64) -> CGFloat {
                guard let w = window else { return left }
                return left + CGFloat(time-w.lowerBound)/CGFloat(w.upperBound-w.lowerBound)*width
            }
            let names = ["SCK","MOSI","MISO","CS"]
            let colors = [Studio.accent,Color.blue,Color.orange,Color.secondary]
            for row in 0..<4 {
                let y = CGFloat(row)*47+48
                context.draw(Text(names[row]).font(.system(size: 12, weight: .bold, design: .monospaced)),
                             at: CGPoint(x: 26, y: y))
                var path = Path()
                var level: CGFloat = 0
                func edge(_ pos: CGFloat, _ high: Bool, first: Bool = false) {
                    let next = y + (high ? -12 : 12)
                    if first { path.move(to: CGPoint(x: pos, y: next)) }
                    else {
                        path.addLine(to: CGPoint(x: pos, y: level))
                        path.addLine(to: CGPoint(x: pos, y: next))
                    }
                    level = next
                }
                if let capture, let w = window {
                    let signal = capture.signals[row]
                    edge(left, signal.value(at: w.lowerBound) == 1, first: true)
                    for e in signal.events where e.time > w.lowerBound && e.time <= w.upperBound {
                        edge(x(e.time), e.value == 1)
                    }
                } else if row == 0 {
                    edge(left, mode == 3, first: true)
                    for i in 0..<8 {
                        let start = left + width * CGFloat(i)/8
                        if mode == 3 { edge(start+width/32, false); edge(start+width*3/32, true) }
                        else { edge(start+width/32, true); edge(start+width*3/32, false) }
                    }
                } else if row == 3 {
                    edge(left, false, first: true)
                } else {
                    let data = row == 1 ? tx.tx[byte] : tx.rx[byte]
                    edge(left, data & 128 != 0, first: true)
                    for i in 1..<8 {
                        let offset: CGFloat = mode == 3 ? 0.25 : -0.25
                        edge(left+width*(CGFloat(i)+offset)/8, data & (128 >> i) != 0)
                    }
                }
                path.addLine(to: CGPoint(x: left+width, y: level))
                context.stroke(path, with: .color(colors[row]), lineWidth: 2)
            }
            for n in 0..<8 {
                let column = capture.map { x($0.samples[byte*8+n]) } ??
                    left+width*(CGFloat(n)+(mode == 3 ? 0.75 : 0.25))/8
                let focus = n == selected
                var marker = Path()
                marker.move(to: CGPoint(x: column, y: 23))
                marker.addLine(to: CGPoint(x: column, y: size.height))
                context.stroke(marker, with: .color(focus ? Studio.accent : Color.secondary.opacity(0.4)),
                               style: StrokeStyle(lineWidth: focus ? 2 : 1, dash: [3,3]))
                context.draw(Text("D\(7-n)").font(.caption.monospaced()).foregroundColor(focus ? Studio.accent : .secondary),
                             at: CGPoint(x: column, y: 10))
            }
        }
    }
}

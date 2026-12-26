import LabCore
import SwiftUI

struct ScopeOverlay {
    let frame: TraceFrame
    let sources: [TraceSource]
    let opacity: Double
    let number: Int?
}

struct TracePlot: View {
    let frame: TraceFrame?
    let sources: [TraceSource]
    let window: ClosedRange<Int64>
    let scope: Bool
    let styles: [Int: ChannelStyle]
    let reference: TraceFrame?
    let cursors: [Double]
    let annotations: [TraceAnnotation]

    let theme: WaveTheme
    var inspected: TraceAnnotation? = nil
    var overlays: [ScopeOverlay] = []
    var alignTriggers = true
    /// 示波器 2.0 极值包络降采样开关（关闭时回退至旧逐点折线绘制，原始数据保留不变）。
    var useEnvelopeDecimation = true

    var body: some View {
        Canvas { context, size in
            let plot = CGRect(x: 72, y: 22, width: max(1, size.width - 80), height: max(1, size.height - 49))
            let span = Double(window.upperBound - window.lowerBound)
            func x(_ time: Int64) -> CGFloat { plot.minX + plot.width * CGFloat(Double(time - window.lowerBound) / span) }
            grid(context, plot: plot)
            guard let frame else {
                let hint = sources.isEmpty ? "添加探针后开始采集" : "等待采集"
                context.draw(Text(hint).font(.callout).foregroundStyle(theme.axis),
                             at: CGPoint(x: plot.midX, y: plot.midY))
                return
            }
            let shown = sources.enumerated()
            let rowHeight = plot.height / CGFloat(max(1, sources.count))
            var clipped = context
            clipped.clip(to: Path(plot))
            for (index, source) in shown {
                let style = styles[source.id] ?? ChannelStyle()
                let ink = theme.line(style.color, index: index)
                let row = plot.minY + CGFloat(index) * rowHeight
                let baseline = scope ? plot.maxY - 2 - CGFloat(index) * 13 - CGFloat(style.shift) * plot.height / 8 : row + rowHeight * 0.76
                let labelY = scope ? plot.minY + 12 + CGFloat(index) * 15 : row + rowHeight / 2
                context.draw(Text(String((style.name.isEmpty ? source.name : style.name).prefix(10))).font(.system(size: 10, design: .monospaced)).foregroundStyle(ink),
                             at: CGPoint(x: 5, y: labelY), anchor: .leading)
                if !scope { rule(context, CGPoint(x: plot.minX, y: row), CGPoint(x: plot.maxX, y: row), color: theme.axis.opacity(0.14)) }
                let signal = frame.series(source)
                if source.isBus {
                    drawBus(signal, in: clipped, row: row, height: rowHeight, color: ink, x: x)
                    continue
                }
                let attenuation = (style.probeAttenuation.isFinite && style.probeAttenuation > 0) ? style.probeAttenuation : 1.0
                let high = scope ? plot.height / 8 * CGFloat(3.3 * attenuation / style.volts) : rowHeight * 0.55
                let pixelWidth = max(1, Int(plot.width.rounded()))
                for layer in overlays where layer.sources.contains(source) {
                    let shift = frame.alignmentShift(from: layer.frame, preferTrigger: alignTriggers)
                    let tint = layer.number.map { theme.line(nil, index: $0 + 1) } ?? ink
                    drawWave(layer.frame.series(source), source: source, in: clipped, plot: plot, baseline: baseline, high: high,
                             voltsPerDiv: style.volts, attenuation: attenuation, pixelWidth: pixelWidth,
                             color: tint.opacity(layer.opacity), analog: source.isAnalog,
                             x: { x($0 + shift) }, shift: shift, dash: layer.number.map { [CGFloat(2 + $0 * 2), 3] } ?? [],
                             drawAnnotations: false)
                }
                if let reference {
                    let shift = frame.start - reference.start
                    drawWave(reference.series(source), source: source, in: clipped, plot: plot, baseline: baseline, high: high,
                             voltsPerDiv: style.volts, attenuation: attenuation, pixelWidth: pixelWidth,
                             color: ink.opacity(0.35), analog: source.isAnalog, x: { x($0 + shift) }, shift: shift,
                             drawAnnotations: false)
                }
                drawWave(signal, source: source, in: clipped, plot: plot, baseline: baseline, high: high,
                         voltsPerDiv: style.volts, attenuation: attenuation, pixelWidth: pixelWidth,
                         color: ink, analog: source.isAnalog, x: x, drawAnnotations: true)
            }
            if !scope, let item = inspected {
                var last = plot.minX - 30
                for sample in item.samples where window.contains(sample.time) {
                    let px = x(sample.time)
                    rule(clipped, CGPoint(x: px, y: plot.minY), CGPoint(x: px, y: plot.maxY),
                         color: theme.annotation.opacity(0.46))
                    if px - last >= 30 {
                        let label = Text(sample.label).font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(theme.annotation)
                        context.draw(label, at: CGPoint(x: px, y: plot.minY + 8))
                        last = px
                    }
                }
            }
            for (index, fraction) in cursors.enumerated() {
                let px = plot.minX + plot.width * CGFloat(fraction)
                marker(context, plot: plot, x: px, color: theme.axis.opacity(0.76), name: index == 0 ? "A" : "B")
            }
            if let trigger = frame.trigger, window.contains(trigger) {
                marker(context, plot: plot, x: x(trigger), color: theme.trigger, name: "T")
            }
            let visible = annotations.lazy.filter { window.contains($0.time) }
            var labelEnd = plot.minX - 1
            for item in visible {
                let left = x(item.time)
                guard left > labelEnd else { continue }
                let right = x(min(item.end, window.upperBound))
                let y = plot.maxY + 8
                let label = Text(item.text).font(.system(size: 10, design: .monospaced)).foregroundStyle(theme.annotation)
                let resolved = context.resolve(label)
                let width = resolved.measure(in: size).width
                if left + width > plot.maxX { continue }
                context.draw(resolved, at: CGPoint(x: left, y: y), anchor: .topLeading)
                rule(context, CGPoint(x: left, y: y - 2), CGPoint(x: max(left + 4, right), y: y - 2), color: theme.annotation)
                labelEnd = left + width + 8
            }
        }
        .background(theme.background)
        .accessibilityLabel(scope ? "示波器波形" : "逻辑分析仪波形")
    }

    private func grid(_ context: GraphicsContext, plot: CGRect) {
        let ink = theme.axis.opacity(0.14)
        for column in 0...10 {
            let x = plot.minX + plot.width * CGFloat(column) / 10
            let ink = column == 5 ? theme.axis.opacity(0.28) : theme.axis.opacity(0.14)
            rule(context, CGPoint(x: x, y: plot.minY), CGPoint(x: x, y: plot.maxY), color: ink)
        }
        if scope {
            for row in 0...8 {
                let y = plot.minY + plot.height * CGFloat(row) / 8
                rule(context, CGPoint(x: plot.minX, y: y), CGPoint(x: plot.maxX, y: y), color: ink)
            }
        }
        let nanos = Double(window.upperBound - window.lowerBound) / 10
        let scale = nanos >= 1e9 ? String(format: "%.3g s/div", nanos / 1e9)
            : nanos >= 1e6 ? String(format: "%.3g ms/div", nanos / 1e6)
            : nanos >= 1e3 ? String(format: "%.3g µs/div", nanos / 1e3)
            : String(format: "%.3g ns/div", nanos)
        let unit = scope ? " · " + sources.map { String(format: "%g", styles[$0.id]?.volts ?? 1) }.joined(separator: "/") + " V/div" : ""
        context.draw(Text(scale + unit).font(.system(size: 10, design: .monospaced)).foregroundStyle(theme.axis),
                     at: CGPoint(x: plot.minX + 1, y: plot.minY - 3), anchor: .bottomLeading)
    }

    private func drawWave(_ signal: TraceSeries, source: TraceSource, in context: GraphicsContext, plot: CGRect,
                          baseline: CGFloat, high: CGFloat, voltsPerDiv: Double, attenuation: Double, pixelWidth: Int,
                          color: Color, analog: Bool, x: (Int64) -> CGFloat, shift: Int64 = 0, dash: [CGFloat] = [],
                          drawAnnotations: Bool) {
        if scope && useEnvelopeDecimation {
            let shiftedWindow = (window.lowerBound - shift)...(window.upperBound - shift)
            let decimated = ScopeDisplayDecimator.decimate(
                series: signal, source: source, window: shiftedWindow,
                pixelWidth: pixelWidth, probeAttenuation: attenuation
            )
            if drawAnnotations {
                let gapColor = Color.orange.opacity(theme == .midnight ? 0.22 : 0.14)
                for gap in decimated.gapRanges {
                    let gx0 = max(plot.minX, x(gap.lowerBound))
                    let gx1 = min(plot.maxX, x(gap.upperBound))
                    if gx1 > gx0 {
                        context.fill(Path(CGRect(x: gx0, y: plot.minY, width: gx1 - gx0, height: plot.height)), with: .color(gapColor))
                        rule(context, CGPoint(x: gx1, y: plot.minY), CGPoint(x: gx1, y: plot.maxY),
                             color: Color.orange.opacity(0.65), dashed: true)
                    }
                }
            }
            let divHeight = plot.height / 8
            func yVolts(_ volts: Double) -> CGFloat {
                baseline - divHeight * CGFloat(volts / max(0.01, voltsPerDiv))
            }
            for segment in decimated.segments where !segment.isEmpty {
                var path = Path()
                path.move(to: CGPoint(x: x(segment[0].time), y: yVolts(segment[0].volts)))
                for pt in segment.dropFirst() {
                    path.addLine(to: CGPoint(x: x(pt.time), y: yVolts(pt.volts)))
                }
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.65, dash: dash))
            }
            if drawAnnotations {
                let markerTint = color.opacity(theme == .midnight ? 0.85 : 0.72)
                for marker in decimated.transitionMarkers where marker.isNarrowPulse {
                    let mx = x(marker.time)
                    rule(context, CGPoint(x: mx, y: plot.minY + 4), CGPoint(x: mx, y: plot.maxY - 4),
                         color: markerTint, dashed: true)
                }
            }
            return
        }

        let start = max(signal.start, window.lowerBound - shift)
        let end = min(signal.end, window.upperBound - shift)
        guard start <= end else { return }
        let factor: CGFloat = analog ? 1 / 3300 : 1
        func y(_ value: Int32) -> CGFloat { baseline - high * CGFloat(value) * factor }
        var value = signal.value(at: start)
        var path = Path()
        if let value { path.move(to: CGPoint(x: x(start), y: y(value))) }
        for event in signal.events {
            guard event.time > start, event.time <= end else { continue }
            if event.value == Int32.min {
                if let previous = value { path.addLine(to: CGPoint(x: x(event.time), y: y(previous))) }
                value = nil
                continue
            }
            let px = x(event.time)
            if let previous = value {
                path.addLine(to: CGPoint(x: px, y: y(previous)))
                path.addLine(to: CGPoint(x: px, y: y(event.value)))
            } else {
                path.move(to: CGPoint(x: px, y: y(event.value)))
            }
            value = event.value
        }
        if let value { path.addLine(to: CGPoint(x: x(end), y: y(value))) }
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.65, dash: dash))
    }

    private func drawBus(_ signal: TraceSeries, in context: GraphicsContext, row: CGFloat,
                         height: CGFloat, color: Color, x: (Int64) -> CGFloat) {
        var path = Path()
        for event in signal.events where window.contains(event.time) {
            let x = x(event.time)
            path.move(to: CGPoint(x: x, y: row + height * 0.25))
            path.addLine(to: CGPoint(x: x, y: row + height * 0.8))
        }
        context.stroke(path, with: .color(color), lineWidth: 1.5)
    }

    private func marker(_ context: GraphicsContext, plot: CGRect, x: CGFloat, color: Color, name: String) {
        rule(context, CGPoint(x: x, y: plot.minY), CGPoint(x: x, y: plot.maxY), color: color, dashed: true)
        context.draw(Text(name).font(.system(size: 9, weight: .medium)).foregroundStyle(color),
                     at: CGPoint(x: x + 3, y: plot.minY + 2), anchor: .topLeading)
    }

    private func rule(_ context: GraphicsContext, _ start: CGPoint, _ end: CGPoint, color: Color, dashed: Bool = false) {
        var line = Path()
        line.move(to: start)
        line.addLine(to: end)
        context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 0.8, dash: dashed ? [3, 3] : []))
    }
}

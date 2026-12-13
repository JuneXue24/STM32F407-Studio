import LabCore
import SwiftUI

enum ScopeMode: String, CaseIterable {
    case time = "时域", spectrum = "FFT", xy = "X-Y"
}

struct ScopeAnalysisView: View {
    let frame: TraceFrame?
    let window: ClosedRange<Int64>
    let mode: ScopeMode
    let x: TraceSource?
    let y: TraceSource?
    let theme: WaveTheme
    let ink: Color
    let fullBand: Bool

    var body: some View {
        Canvas { ctx, size in
            let bounds = CGRect(x: 56, y: 34, width: max(1, size.width - 72), height: max(1, size.height - 65))
            func label(_ text: String, _ point: CGPoint, _ anchor: UnitPoint = .center) {
                let title = Text(text).font(.system(size: 11, design: .monospaced)).foregroundStyle(theme.axis)
                ctx.draw(title, at: point, anchor: anchor)
            }
            guard let frame, let x else {
                label("请选择探针并开始采集", CGPoint(x: bounds.midX, y: bounds.midY))
                return
            }
            do {
                var line = Path()
                var plot = bounds
                var maxX = 3.3, maxY = 3.3
                var unit = "V"
                var heading = ""
                var marker: CGPoint?
                if mode == .spectrum {
                    let fft = try frame.spectrum(x, window: window)
                    let last = fullBand ? fft.amplitudes.count - 1 : min(fft.amplitudes.count - 1, max(32, (fft.peak ?? 0) * 2))
                    maxX = Double(last) * fft.spacingHz
                    maxY = max(0.001, (fft.amplitudes.max() ?? 0) * 1.12)
                    unit = "Hz"
                    heading = String(format: "Δf %.4g Hz · DC %.3g V", fft.spacingHz, fft.meanVolts)
                    if let peak = fft.peak {
                        heading += String(format: " · 峰值 %.5g Hz / %.4g Vpk", Double(peak) * fft.spacingHz, fft.amplitudes[peak])
                    } else { heading += " · 无交流峰" }
                    let peakIndex = fft.peak
                    for i in 0...last {
                        let px = plot.minX + CGFloat(i) * plot.width / CGFloat(last)
                        let py = plot.maxY - CGFloat(fft.amplitudes[i] / maxY) * plot.height
                        let point = CGPoint(x: px, y: py)
                        if i == 0 { line.move(to: point) } else { line.addLine(to: point) }
                        if i == peakIndex { marker = point }
                    }
                } else {
                    guard let y, y != x else { throw LabFailure("请添加两路不同的探针，再开始采集。") }
                    let samples = try frame.xy(x, y, window: window)
                    let side = min(bounds.width, bounds.height)
                    plot = CGRect(x: bounds.midX - side/2, y: bounds.midY - side/2, width: side, height: side)
                    heading = "X  " + x.name + "    Y  " + y.name + "  ·  同步电压"
                    for (i, sample) in samples.enumerated() {
                        let point = CGPoint(x: plot.minX + side * CGFloat(sample.x / 3.3),
                                            y: plot.maxY - side * CGFloat(sample.y / 3.3))
                        if i == 0 { line.move(to: point) } else { line.addLine(to: point) }
                        marker = point
                    }
                }
                label(heading, CGPoint(x: bounds.midX, y: 16))
                var grid = Path()
                for i in 0...4 {
                    let f = CGFloat(i) / 4
                    let px = plot.minX + plot.width * f, py = plot.maxY - plot.height * f
                    grid.move(to: CGPoint(x: px, y: plot.minY))
                    grid.addLine(to: CGPoint(x: px, y: plot.maxY))
                    grid.move(to: CGPoint(x: plot.minX, y: py))
                    grid.addLine(to: CGPoint(x: plot.maxX, y: py))
                    if i % 2 == 0 || plot.width > 290 {
                        label(String(format: "%.3g", maxX * Double(f)) + " " + unit,
                              CGPoint(x: px, y: plot.maxY + 14), i == 4 ? .trailing : .center)
                    }
                    if i % 2 == 0 || plot.height > 110 {
                        label(String(format: "%.3g V", maxY * Double(f)), CGPoint(x: plot.minX - 5, y: py), .trailing)
                    }
                }
                ctx.stroke(grid, with: .color(theme.axis.opacity(0.17)), lineWidth: 0.8)
                ctx.stroke(line, with: .color(ink), lineWidth: 1.6)
                if let marker {
                    ctx.fill(Path(ellipseIn: CGRect(x: marker.x-3, y: marker.y-3, width: 6, height: 6)), with: .color(ink))
                }
            } catch {
                label(error.localizedDescription, CGPoint(x: bounds.midX, y: bounds.midY))
            }
        }.background(theme.background)
    }
}

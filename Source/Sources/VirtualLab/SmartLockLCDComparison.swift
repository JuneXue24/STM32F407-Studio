import LabCore
import SwiftUI

/// Compare two retained logical framebuffers. Writes between snapshots are not replayed.
struct SmartLockFrameDelta {
    static let side = SmartLockLCD.side
    let changed: [Int]
    let bounds: String
    let mask: CGImage?

    init(_ a: SmartLockLCD, _ b: SmartLockLCD) {
        let side = Self.side
        var pixels: [Int] = []
        var left = side, right = -1, top = side, bottom = -1
        var bitmap = Data(count: side * side)
        if a.rgb != b.rgb {
            for pixel in 0..<(side * side) {
                let offset = pixel * 3
                guard a.rgb[offset] != b.rgb[offset] || a.rgb[offset + 1] != b.rgb[offset + 1] ||
                        a.rgb[offset + 2] != b.rgb[offset + 2] else { continue }
                pixels.append(pixel)
                bitmap[pixel] = 255
                left = min(left, pixel % side)
                right = max(right, pixel % side)
                top = min(top, pixel / side)
                bottom = max(bottom, pixel / side)
            }
        }
        changed = pixels
        bounds = pixels.isEmpty ? "两帧颜色一致" : "外接范围 x \(left)…\(right) · y \(top)…\(bottom)"
        if let provider = CGDataProvider(data: bitmap as CFData) {
            mask = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8,
                           bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                           bitmapInfo: CGBitmapInfo(rawValue: 0), provider: provider, decode: nil,
                           shouldInterpolate: false, intent: .defaultIntent)
        } else {
            mask = nil
        }
    }
}

struct SmartLockLCDComparison: View {
    let a: SmartLockLCD
    let b: SmartLockLCD
    let index: Int
    @Environment(\.dismiss) private var dismiss
    @StudioState private var delta: SmartLockFrameDelta?
    @StudioState private var mask = false
    @StudioState private var pixel = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("逻辑 LCD · \(SmartLockLCD.side) × \(SmartLockLCD.side)").font(.title2.bold())
                Spacer()
                Toggle("右侧显示变化掩码", isOn: $mask)
                Button("返回") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let delta {
                Text("新增写入 \(b.writes - a.writes) 次 · 变色 \(delta.changed.count) 像素 · \(delta.bounds)")
                    .monospacedDigit()
                HStack(spacing: 22) {
                    frame(a.image, title: "采样 #\(index)")
                    frame(mask ? delta.mask : b.image, title: mask ? "白色为变色像素" : "采样 #\(index + 1)")
                }.frame(maxWidth: .infinity)
                HStack {
                    Text("(\(pixel % SmartLockLCD.side), \(pixel / SmartLockLCD.side))")
                    Text(color(a) + " → " + color(b))
                    Spacer()
                    Button("首个变化") { pixel = delta.changed.first ?? 0 }.disabled(delta.changed.isEmpty)
                }.monospacedDigit()
            } else {
                ProgressView("读取已有帧…")
            }
            Text("点任一图查看两帧同一坐标的 RGB。坐标从左上角 (0, 0) 起。重复写入可能不改变最终颜色。")
                .font(.caption).foregroundStyle(.secondary)
            Text("仅比较逻辑显存，不代表实物面板、偏移或背光状态。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 570, height: 476)
        .task {
            let result = SmartLockFrameDelta(a, b)
            pixel = result.changed.first ?? 0
            delta = result
        }
    }

    private func color(_ frame: SmartLockLCD) -> String {
        let offset = pixel * 3
        return String(format: "#%02X%02X%02X", frame.rgb[offset], frame.rgb[offset + 1], frame.rgb[offset + 2])
    }

    private func frame(_ image: CGImage?, title: String) -> some View {
        let side = SmartLockLCD.side
        return VStack {
            Text(title).font(.headline)
            if let image {
                Image(decorative: image, scale: 1).resizable().interpolation(.none)
                    .frame(width: CGFloat(side), height: CGFloat(side))
                    .overlay(alignment: .topLeading) {
                        Circle().stroke(.white, lineWidth: 2)
                            .background(Circle().stroke(.black, lineWidth: 4))
                            .frame(width: 10, height: 10)
                            .position(x: CGFloat(pixel % side) + 0.5, y: CGFloat(pixel / side) + 0.5)
                            .allowsHitTesting(false)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { position in
                        let x = min(side - 1, max(0, Int(position.x)))
                        let y = min(side - 1, max(0, Int(position.y)))
                        pixel = y * side + x
                    }
            } else {
                Text("无法显示帧").frame(width: CGFloat(side), height: CGFloat(side))
            }
        }
    }
}

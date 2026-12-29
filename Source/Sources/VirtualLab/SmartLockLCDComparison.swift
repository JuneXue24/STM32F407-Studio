import LabCore
import SwiftUI

/// Compare two retained logical framebuffers. Writes between snapshots are not replayed.
struct SmartLockFrameDelta {
    static let side = SmartLockLCD.side
    struct Region: Identifiable {
        let id: Int
        let startX, startY: Int
        var pixels: [Int] = []
        var label: String { "x \(startX)…\(startX + 59) · y \(startY)…\(startY + 59)" }
    }

    let regions: [Region]
    let changed: [Int]
    let bounds: String
    let mask: CGImage?

    // Row-major arrays are sorted. Find the adjacent changed pixel even from an unchanged coordinate.
    static func adjacent(in pixels: [Int], to pixel: Int, forward: Bool) -> Int? {
        guard !pixels.isEmpty else { return nil }
        var low = 0
        var high = pixels.count
        while low < high {
            let middle = low + (high - low) / 2
            if pixels[middle] < pixel || (forward && pixels[middle] == pixel) {
                low = middle + 1
            } else {
                high = middle
            }
        }
        if forward { return low == pixels.count ? pixels.first : pixels[low] }
        return low == 0 ? pixels.last : pixels[low - 1]
    }

    init(_ a: SmartLockLCD, _ b: SmartLockLCD) {
        let side = Self.side
        var groups = (0..<16).map { Region(id: $0, startX: ($0 % 4) * 60, startY: ($0 / 4) * 60) }
        var pixels: [Int] = []
        var left = side, right = -1, top = side, bottom = -1
        var bitmap = Data(count: side * side)
        if a.rgb != b.rgb {
            for pixel in 0..<(side * side) {
                let offset = pixel * 3
                guard a.rgb[offset] != b.rgb[offset] || a.rgb[offset + 1] != b.rgb[offset + 1] ||
                        a.rgb[offset + 2] != b.rgb[offset + 2] else { continue }
                pixels.append(pixel)
                groups[(pixel / side / 60) * 4 + (pixel % side / 60)].pixels.append(pixel)
                bitmap[pixel] = 255
                left = min(left, pixel % side)
                right = max(right, pixel % side)
                top = min(top, pixel / side)
                bottom = max(bottom, pixel / side)
            }
        }
        regions = groups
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
    let first: Int
    let last: Int
    @Environment(\.dismiss) private var dismiss
    @StudioState private var delta: SmartLockFrameDelta?
    @StudioState private var mask = false
    @StudioState private var pixel = 0
    @StudioState private var xText = "0"
    @StudioState private var yText = "0"
    @StudioState private var region: Int?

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
                    frame(a.image, title: "采样 #\(first + 1)")
                    frame(mask ? delta.mask : b.image, title: mask ? "白色为变色像素" : "采样 #\(last + 1)")
                }.frame(maxWidth: .infinity)
                HStack {
                    Text("(\(pixel % SmartLockLCD.side), \(pixel / SmartLockLCD.side))")
                    Text(color(a) + " → " + color(b))
                    Spacer()
                    Text(color(a) == color(b) ? "颜色相同" : "颜色不同")
                }.monospacedDigit()
                coordinateControls
                navigation(delta)
                HStack {
                    Text("浏览按行从左到右，末尾循环。分区仅限制变化跳转。")
                        .font(.caption).foregroundStyle(.secondary)
                }.monospacedDigit()
            } else {
                ProgressView("读取已有帧…")
            }
            Text("点任一图查看两帧同一坐标的 RGB。坐标从左上角 (0, 0) 起。重复写入可能不改变最终颜色。")
                .font(.caption).foregroundStyle(.secondary)
            Text("仅比较逻辑显存，不代表实物面板、偏移或背光状态。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 570, height: 564)
        .task {
            let result = SmartLockFrameDelta(a, b)
            select(result.changed.first ?? 0)
            delta = result
        }
    }

    private func select(_ position: Int) {
        pixel = position
        xText = String(position % SmartLockLCD.side)
        yText = String(position / SmartLockLCD.side)
    }

    private var target: Int? {
        let range = 0..<SmartLockLCD.side
        guard let x = Int(xText), let y = Int(yText), range.contains(x), range.contains(y) else { return nil }
        return y * SmartLockLCD.side + x
    }

    private var coordinateControls: some View {
        HStack {
            Text("x")
            TextField("0–239", text: $xText).frame(width: 56).accessibilityLabel("横坐标")
            Text("y")
            TextField("0–239", text: $yText).frame(width: 56).accessibilityLabel("纵坐标")
            Button("定位") { if let target { select(target) } }.disabled(target == nil)
            if target == nil { Text("坐标应为 0 至 239 的整数").foregroundStyle(.orange) }
            Spacer()
        }.onSubmit { if let target { select(target) } }
    }

    private func navigation(_ delta: SmartLockFrameDelta) -> some View {
        let active = region.map { delta.regions[$0].pixels } ?? delta.changed
        return HStack {
            Picker("范围", selection: $region) {
                Text("全屏 · \(delta.changed.count)").tag(nil as Int?)
                ForEach(delta.regions) { area in
                    Text("\(area.label) · \(area.pixels.count)").tag(Optional(area.id))
                }
            }.frame(width: 258)
            Spacer()
            Group {
                Button("首处") { if let first = active.first { select(first) } }
                Button("上一处") {
                    if let hit = SmartLockFrameDelta.adjacent(in: active, to: pixel, forward: false) { select(hit) }
                }
                Button("下一处") {
                    if let hit = SmartLockFrameDelta.adjacent(in: active, to: pixel, forward: true) { select(hit) }
                }
            }.disabled(active.isEmpty)
        }.onChange(of: region) { _, _ in
            if let first = active.first { select(first) }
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
                        select(y * side + x)
                    }
            } else {
                Text("无法显示帧").frame(width: CGFloat(side), height: CGFloat(side))
            }
        }
    }
}

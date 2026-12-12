import SwiftUI

enum WaveTheme: String, CaseIterable {
    case ink = "白底黑线"
    case daylight = "白底彩线"
    case midnight = "深底彩线"

    static let names = ["绿", "蓝青", "橙", "玫红", "金", "青绿", "靛蓝", "紫"]
    private static let light = [0x067046, 0x0067BD, 0xB74108, 0xB81B60, 0x896100, 0x007579, 0x403BC0, 0x7927B9]
    private static let dark = [0x46E89D, 0x56CFFF, 0xFF995C, 0xFF79AA, 0xFFDA62, 0x42DDD3, 0xA2ADFF, 0xDA9AFF]

    private func rgb(_ hex: Int) -> Color {
        Color(.sRGB, red: Double(hex >> 16) / 255, green: Double((hex >> 8) & 255) / 255,
              blue: Double(hex & 255) / 255, opacity: 1)
    }

    var background: Color { self == .midnight ? rgb(0x0D1624) : .white }
    var axis: Color { self == .midnight ? rgb(0xD0DEED) : rgb(0x27354B) }
    var annotation: Color { self == .midnight ? rgb(0x6ADFFF) : rgb(0x07579A) }
    var trigger: Color { self == .midnight ? rgb(0xFFB165) : rgb(0xBC4500) }

    func line(_ custom: Int?, index: Int) -> Color {
        if self == .ink { return .black }
        let colors = self == .midnight ? Self.dark : Self.light
        let selected = custom.flatMap { colors.indices.contains($0) ? $0 : nil } ?? index % colors.count
        return rgb(colors[selected])
    }
}

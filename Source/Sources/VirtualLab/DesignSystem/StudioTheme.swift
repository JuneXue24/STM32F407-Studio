import SwiftUI
import AppKit

enum Studio {
    static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.31, green: 0.80, blue: 0.84, alpha: 1)
            : NSColor(srgbRed: 0.07, green: 0.43, blue: 0.49, alpha: 1)
    })
    static let paper = Color(nsColor: .windowBackgroundColor)
    static let surface = Color(nsColor: .controlBackgroundColor)
}

private struct StudioGlass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) var reduce
    @Environment(\.accessibilityReduceMotion) var still
    @Environment(\.colorSchemeContrast) var contrast

    @ViewBuilder func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        if reduce || contrast == .increased {
            content.background(Studio.surface, in: shape).overlay(shape.stroke(.secondary))
        } else {
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                content.glassEffect(.regular, in: shape).transaction { if still { $0.animation = nil } }
            } else {
                content.background(.regularMaterial, in: shape)
            }
            #else
            content.background(.regularMaterial, in: shape)
            #endif
        }
    }
}

extension View {
    func studioGlass() -> some View { modifier(StudioGlass()) }
    func panelCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return padding(15).frame(maxWidth: .infinity, alignment: .leading)
            .background(Studio.surface, in: shape)
            .overlay(shape.stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))
    }
}

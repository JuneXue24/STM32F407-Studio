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

// Static illumination stays behind the controls. Captures and data use opaque surfaces.
struct StudioBackdrop: View {
    @Environment(\.accessibilityReduceTransparency) private var reduce
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        ZStack {
            Studio.paper
            if !reduce && contrast != .increased {
                LinearGradient(colors: [Studio.accent.opacity(0.16), .clear, Color.blue.opacity(0.08)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct StudioGlass: ViewModifier {
    let radius: CGFloat
    @Environment(\.accessibilityReduceTransparency) var reduce
    @Environment(\.accessibilityReduceMotion) var still
    @Environment(\.colorSchemeContrast) var contrast

    @ViewBuilder func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if reduce || contrast == .increased {
            content.background(Studio.surface, in: shape)
                .overlay(shape.strokeBorder(.secondary).allowsHitTesting(false))
        } else {
            content.glassEffect(.regular, in: shape)
                .transaction { if still { $0.disablesAnimations = true } }
        }
    }
}

extension View {
    func studioGlass(radius: CGFloat = 18) -> some View { modifier(StudioGlass(radius: radius)) }
    func panelCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return padding(15).frame(maxWidth: .infinity, alignment: .leading)
            .background(Studio.surface, in: shape)
            .overlay(shape.stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))
    }
}

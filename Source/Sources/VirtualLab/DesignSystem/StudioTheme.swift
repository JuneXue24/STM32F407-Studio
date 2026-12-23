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

private struct StudioOpaqueDataSurface: ViewModifier {
    let radius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduce
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let borderWidth: CGFloat = (reduce || contrast == .increased) ? 1.0 : 0.5
        let borderColor: Color = (reduce || contrast == .increased) ? .secondary : Color(nsColor: .separatorColor)
        content
            .background(Studio.paper, in: shape)
            .overlay(shape.stroke(borderColor, lineWidth: borderWidth).allowsHitTesting(false))
    }
}

struct StudioAlertBanner: View {
    let message: String
    var icon: String = "exclamationmark.triangle.fill"
    var tint: Color = .orange
    var dismiss: (() -> Void)?

    @Environment(\.accessibilityReduceTransparency) private var reduce
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(message)
                .font(.caption)
                .lineLimit(4)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            if let dismiss {
                Button(action: dismiss) { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .help("关闭提示")
                    .accessibilityLabel("关闭提示")
            }
        }
        .padding(11)
        .background(reduce || contrast == .increased ? Studio.surface : tint.opacity(0.09))
        .overlay(alignment: .bottom) {
            Divider()
        }
    }
}

struct StudioEmptyState: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(20)
    }
}

extension View {
    func studioGlass(radius: CGFloat = 18) -> some View { modifier(StudioGlass(radius: radius)) }
    func studioDataSurface(radius: CGFloat = 12) -> some View { modifier(StudioOpaqueDataSurface(radius: radius)) }
    func panelCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return padding(15).frame(maxWidth: .infinity, alignment: .leading)
            .background(Studio.surface, in: shape)
            .overlay(shape.stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))
    }
}

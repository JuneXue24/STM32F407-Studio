import AppKit
import LabCore
import SwiftUI
import WebKit

/// Keep inspection and test inputs isolated from the primary LabSession.
struct SmartLockScene: NSViewRepresentable {
    let sample: SmartLockSample?

    @MainActor final class Bridge: NSObject, WKNavigationDelegate {
        var ready = false
        var lights = "null,null"
        var lcd: Data?

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            apply(webView)
        }

        func apply(_ view: WKWebView) {
            guard ready else { return }
            let encoded = lcd?.base64EncodedString() ?? ""
            view.evaluateJavaScript("window.smartLockSample?.(\(lights));window.smartLockLCD?.('\(encoded)')")
        }
    }

    func makeCoordinator() -> Bridge { Bridge() }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        if let file = Board.asset("BoardViewerSmartLock", "html") {
            view.loadFileURL(file, allowingReadAccessTo: file)
        } else {
            view.loadHTMLString("<p>找不到 SmartLock 三维资源，请重新构建。</p>", baseURL: nil)
        }
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        func value(_ v: Bool?) -> String { v.map { $0 ? "true" : "false" } ?? "null" }
        let lights = value(sample?.red) + "," + value(sample?.green)
        let lcd = sample?.lcd
        let pixels = lcd.flatMap { $0.awake && $0.enabled && $0.writes > 0 ? $0.rgb : nil }
        if lights != context.coordinator.lights || pixels != context.coordinator.lcd {
            context.coordinator.lcd = pixels
            context.coordinator.lights = lights
            context.coordinator.apply(view)
        }
    }
}

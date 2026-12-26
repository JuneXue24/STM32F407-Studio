import LabCore
import SwiftUI
import WebKit

/// Keep inspection events isolated from the active machine's key and probe handlers.
struct SmartLockScene: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        if let file = Board.asset("BoardViewerSmartLock", "html") {
            view.loadFileURL(file, allowingReadAccessTo: file)
        } else {
            view.loadHTMLString("<p>找不到 SmartLock 三维资源，请重新构建。</p>", baseURL: nil)
        }
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {}
}

import LabCore
import SwiftUI
import WebKit

/// The embedded viewer and the standalone file use the same model and camera controls.
struct BoardSceneView: NSViewRepresentable {
    @ObservedObject var model: LabModel
    let duration: Int
    @Environment(\.colorScheme) var colorScheme

    func makeCoordinator() -> Coordinator { Coordinator(model: model, duration: duration) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(context.coordinator, name: "board")
        let view = WKWebView(frame: .zero, configuration: config)
        context.coordinator.web = view
        context.coordinator.dark = colorScheme == .dark
        view.navigationDelegate = context.coordinator
        if let file = Board.asset("BoardViewer", "html") {
            view.loadFileURL(file, allowingReadAccessTo: file.deletingLastPathComponent())
        }
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.duration = duration
        context.coordinator.dark = colorScheme == .dark
        context.coordinator.refresh()
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        view.configuration.userContentController.removeScriptMessageHandler(forName: "board")
        view.navigationDelegate = nil
        view.stopLoading()
    }

    @MainActor final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let model: LabModel
        var duration: Int
        weak var web: WKWebView?
        private var ready = false
        private var lastState = ""
        var dark = false
        private var revision = -1
        private var lastPins = ""
        private var lastWires = [[String]]()

        init(model: LabModel, duration: Int) {
            self.model = model
            self.duration = duration
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let event = message.body as? [String: Any] else { return }
            if event["ready"] as? Bool == true {
                web?.evaluateJavaScript(BoardOverlay.script) { [weak self] _, error in
                    guard let self else { return }
                    if let error { model.report(error) }
                    model.boardReady = error == nil
                    ready = true
                    lastState = ""
                    lastPins = ""
                    revision = -1
                    refresh()
                }
                return
            }
            if let name = event["registerPin"] as? String, let pin = Pin(name),
               model.jumperModule?.assignments.contains(where: { $0.pin == pin }) == true {
                model.locateRegister(pin)
                return
            }
            if let name = event["inspect"] as? String, let pin = Pin(name),
               let serial = event["serial"] as? Int {
                Task { [weak self] in
                    guard let self else { return }
                    let lines = await model.pinCard(pin)
                    web?.callAsyncJavaScript("window.studioReading(id, lines)", arguments: [
                        "id": serial, "lines": lines
                    ], in: nil, in: .page, completionHandler: nil)
                }
                return
            }
            if let v=event["camera"] as? [String:Any], JSONSerialization.isValidJSONObject(v),let bytes=try? JSONSerialization.data(withJSONObject:v),bytes.count<800{
                model.savedCamera=String(decoding:bytes,as:UTF8.self);return
            }
            if model.boardProbeMode {
                if let key = event["key"] as? Int, Board.keys.indices.contains(key - 1) {
                    model.probe(Board.keys[key - 1].pin)
                    return
                }
                if let part = event["part"] as? String {
                    if let led = Int(part.dropFirst()), part.first == "L", Board.leds.indices.contains(led - 1) {
                        model.probe(Board.leds[led - 1].pin)
                        return
                    }
                    if part.hasPrefix("B1") {
                        model.probe(Board.buzzer.pin)
                        return
                    }
                }
            }
            if let name=event["part"] as? String {
                let groups:[(Circuit,[String])] = [(.memory,["U5","U7","U12"]),(.lcd,["U3"]),(.usb,["USB device"]),(.bridge,["U9","J9","J10","USB UART","UART1","L5","L7"]),(.debug,["JTAG","U4"]),(.headers,["P1","P2","Power headers","J11","J12"]),(.power,["Power","RTC","BOOT","L6","Crystals"]),(.keys,["B1","L1","L2","L3","L4"])]
                if let g=groups.first(where:{g in g.1.contains(where:{name.hasPrefix($0)})}){model.circuit=g.0;model.circuitFocus += 1}
                return
            }
            guard model.available, !model.busy, let key = event["key"] as? Int else { return }
            if (1...Board.keys.count).contains(key) {
                model.pulse(Board.keys[key - 1], milliseconds: duration)
            } else if key == 5 {
                model.load(start: model.isRunning, fresh: true)
            }
        }

        func refresh() {
            guard ready, let web else { return }
            if revision != model.cameraRevision {
                let action = revision < 0 ? "restore" : model.cameraAction
                revision = model.cameraRevision
                lastPins = ""
                if action != "restore" || model.savedCamera != nil || model.cameraRevision > 0 {
                    web.callAsyncJavaScript("window.studioCamera(action, saved)", arguments: [
                        "action": action, "saved": model.savedCamera ?? ""
                    ], in: nil, in: .page, completionHandler: nil)
                }
            }
            let used = model.modules.filter(\.enabled).flatMap(\.assignments).map { $0.pin.description }
            let key = "\(dark) \(model.showPins) \(model.highlightPins) " + used.joined(separator: " ")
            let wires = model.jumperModule?.assignments.map { [$0.signal, $0.pin.description] } ?? []
            if lastPins != key || lastWires != wires {
                lastWires = wires
                lastPins = key
                let headers = ["P1", "P2"].map { (HeaderPins.wiring[$0] ?? "").components(separatedBy: " ") }
                web.callAsyncJavaScript("return window.studioPins(dark, names, used, visible, wired, wires)", arguments: [
                    "dark": dark, "names": headers, "used": used, "visible": model.showPins, "wired": model.highlightPins,
                    "wires": wires
                ], in: nil, in: .page) { [weak self] result in
                    guard let self, lastPins == key, lastWires == wires else { return }
                    switch result {
                    case .success(let value): self.model.checkedWires = value as? String ?? ""
                    case .failure(let error): self.model.report(error)
                    }
                }
            }
            let leds = Board.leds.indices.map { model.snapshot?.leds[$0] == true ? "true" : "false" }.joined(separator: ",")
            let state = "[\(leds)],\(model.snapshot?.buzzer == true),\(model.available && !model.busy),\(model.powered),\(Date().timeIntervalSince(model.lastRX) < 0.45),\(Date().timeIntervalSince(model.lastTX) < 0.45)"
            guard state != lastState else { return }
            lastState = state
            web.evaluateJavaScript("window.boardIndicators(\(state))", completionHandler: nil)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            ready = false
            lastState = ""
            webView.reload()
        }
    }
}

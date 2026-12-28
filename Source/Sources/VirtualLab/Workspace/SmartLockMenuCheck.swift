import AppKit
import LabCore

/// Use the actual SwiftUI command in the running application, including after the window closes.
@MainActor
func checkSmartLockMenu(itemTitle: String = "F401 存储…",
                        windowTitle: String = "F401 存储 · SmartLock") async -> NSWindow? {
    func show() -> Bool {
        guard let menu = NSApp.mainMenu?.item(withTitle: "仿真")?.submenu else {
            print("UI_CHECK 未找到仿真菜单")
            return false
        }
        menu.update()
        guard let item = menu.item(withTitle: itemTitle), item.isEnabled else {
            print("UI_CHECK 菜单项不可用 · " + itemTitle)
            return false
        }
        menu.performActionForItem(at: menu.index(of: item))
        return true
    }
    func windows() -> [NSWindow] {
        NSApp.windows.filter { $0.isVisible && $0.title == windowTitle }
    }
    guard show() else { return nil }
    for _ in 0..<50 {
        if !windows().isEmpty { break }
        try? await Task.sleep(for: .milliseconds(100))
    }
    guard let window = windows().first, show() else { return nil }
    try? await Task.sleep(for: .milliseconds(250))
    guard windows().count == 1, windows().first === window else { return nil }
    let original = window.frame
    defer { window.setFrame(original, display: true) }
    // SwiftUI may extend content behind the title bar. Measure the unobscured layout area.
    let layout = window.contentLayoutRect
    var frame = original
    frame.size.width += 520 - layout.width
    frame.size.height += 460 - layout.height
    window.setFrame(frame, display: true)
    try? await Task.sleep(for: .milliseconds(200))
    let size = window.contentLayoutRect.size
    print("UI_CHECK " + windowTitle + " 窗口尺寸 \(size)")
    guard abs(size.width - 520) <= 1,
          abs(size.height - 460) <= 1 else { return nil }
    return window
}

/// Synthetic files only. A real selection must match the single expected temporary URL.
@MainActor
func checkSmartLockPanel(_ panel: NSSavePanel, expected: URL, confirm: Bool) throws -> URL? {
    let directory = expected.deletingLastPathComponent()
    panel.directoryURL = directory
    if let open = panel as? NSOpenPanel {
        guard !open.allowsMultipleSelection, open.canChooseFiles, !open.canChooseDirectories, !open.resolvesAliases
        else { throw LabFailure("导入面板配置错误") }
    } else {
        guard panel.nameFieldStringValue == "SmartLock-AT24C02.bin" else { throw LabFailure("另存文件名错误") }
        panel.nameFieldStringValue = expected.lastPathComponent
    }
    // A timer cancels only this modal dialog. Confirmation requires the real system button.
    let timer = Timer(timeInterval: confirm ? 42 : 1.5, repeats: false) { _ in
        MainActor.assumeIsolated { panel.cancel(nil) }
    }
    RunLoop.main.add(timer, forMode: .modalPanel)
    defer { timer.invalidate() }
    let response = panel.runModal()
    let operation = panel is NSOpenPanel ? "导入" : "另存"
    if !confirm {
        guard response == .cancel else { throw LabFailure("面板未返回取消状态") }
        print("UI_CHECK F401 系统" + operation + "面板取消")
        return nil
    }
    guard response == .OK, let url = panel.url,
          url.lastPathComponent == expected.lastPathComponent,
          url.deletingLastPathComponent().resolvingSymlinksInPath().path == directory.resolvingSymlinksInPath().path,
          FileManager.default.fileExists(atPath: url.path) == (panel is NSOpenPanel)
    else { throw LabFailure("系统" + operation + "面板未返回预期的临时文件") }
    print("UI_CHECK F401 系统" + operation + "面板确认")
    return url
}

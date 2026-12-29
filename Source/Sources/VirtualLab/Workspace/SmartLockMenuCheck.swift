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

/// The same view-state transition is used in automatic checks and optional real panel selections.
@MainActor
func checkStartupImport() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let valid = root.appendingPathComponent("synthetic.tsv")
    let invalid = root.appendingPathComponent("invalid.tsv")
    let bytes = SmartLockStartupView.sampleData()
    try bytes.write(to: valid, options: .withoutOverwriting)
    try Data(bytes.dropLast()).write(to: invalid, options: .withoutOverwriting)
    let interactive = ProcessInfo.processInfo.environment["STUDIO_CHECK_STARTUP_TABLE"] == "interactive"
    func selection(_ file: URL) throws -> URL {
        guard interactive else { return file }
        guard let selected = try checkSmartLockPanel(SmartLockStartupImport.panel(), expected: file, confirm: true)
        else { throw LabFailure("未选择预期入口表") }
        return selected
    }
    var state = SmartLockStartupImport()
    state.load(try selection(valid))
    guard let saved = state.table, !state.example, saved.rows.count == 6, state.notice.isEmpty
    else { throw LabFailure("有效入口表未载入") }
    state.referenceID = "manual"
    state.load(try selection(invalid))
    guard !state.notice.isEmpty, !state.example, state.referenceID == "manual", state.table?.rows == saved.rows,
          try Data(contentsOf: valid) == bytes else { throw LabFailure("错误入口表替换了上一份摘要") }
    state.dismissNotice()
    guard state.notice.isEmpty, state.filename == "synthetic.tsv", state.table?.rows == saved.rows
    else { throw LabFailure("关闭提示后丢失表格") }
    state.clear()
    guard state.referenceID.isEmpty, state.filename == nil, state.table == nil, try Data(contentsOf: valid) == bytes
    else { throw LabFailure("移除入口表错误") }
    state.load(nil)
    guard state.notice.isEmpty, state.example, state.table?.rows == saved.rows
    else { throw LabFailure("重新打开示例失败") }
}

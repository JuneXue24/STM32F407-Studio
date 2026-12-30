import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LabCore

/// Synthetic fixtures for application-only presentation models.
@MainActor
func checkSmartLockNativeModels(parent: NSWindow) async throws {
    try checkRecordPredictions()
    try checkSmartLockBootHistory()
    try checkSmartLockVoiceReview()
    try checkSmartLockStack()
    try checkSmartLockSync()
    let sweep = SmartLockKeyPreview(.sweep)
    let combo = SmartLockKeyPreview(.combo)
    let lesson = SmartLockKeyPreview(.lesson)
    let checksum = lesson.steps.reduce(UInt32(0)) { ($0 &* 31) &+ UInt32($1.mask) }
    guard sweep.steps.map(\.mask) == [8, 16, 256, 4, 32, 512, 1, 128, 2048, 2, 64, 1024],
          sweep.steps.last?.startMS == 110, sweep.steps.last?.durationMS == 5,
          combo.steps.count == 1, combo.steps.first?.mask == 0x801,
          lesson.steps.map(\.startMS) == [0, 540, 580, 620, 660, 700, 740, 780],
          lesson.steps.map(\.durationMS) == [520, 20, 20, 20, 20, 20, 20, 20],
          checksum == 0x20427b2f, lesson.next("5", after: 1) == 3, lesson.next("5", after: 3) == 1,
          lesson.next("1", after: 0) == nil, SmartLockKeyPreview(.absent).steps.isEmpty,
          SmartLockKeyPreview(.off).steps.isEmpty else { throw LabFailure("触摸键预设时序或定位错误") }

    let schedule = SmartLockRTOSImport.scheduleExample
    let data = Data(("\u{feff}" + schedule.replacingOccurrences(of: "\n", with: "\r\n")).utf8)
    guard case .schedule(let groups) = try SmartLockRTOSImport.decode(data),
          groups.map(\.mode) == ["normal", "silent"],
          groups[0].locate("4") == 1, groups[0].locate("3") == 1, groups[0].locate("6") == nil,
          groups[1].locate("740") == 1, groups[1].locate("-1") == nil, groups[1].locate("01") == nil,
          groups[1].firstTick("Second") == "未切入", groups[0].firstTick("First") == "4",
          groups[0].rows.map(\.tick) == [0, 4, 4, 5],
          groups[0].rows.map(\.task) == ["Start", "First", "Second", "IDLE"]
    else { throw LabFailure("调度场景或同刻切入顺序错误") }
    let ticks = SmartLockTickDifference.compare(groups)
    var altered = groups[0]
    altered.rows.swapAt(1, 2)
    let reordered = SmartLockTickDifference.compare([groups[0], altered])
    var prefix = groups[0]
    prefix.rows = [groups[0].rows[0]] + Array(repeating: groups[0].rows[1], count: 7)
    var longer = prefix
    longer.rows.append(groups[0].rows[2])
    var changed = prefix
    changed.rows.append(groups[0].rows[1])
    guard let unequal = SmartLockTickDifference.compare([longer, prefix, changed]).first,
          unequal.firstDifference == 7, unequal.sourceIndex(group: 0, offset: 7) == 8,
          unequal.sourceIndex(group: 1, offset: 7) == nil,
          unequal.sourceIndex(group: 2, offset: 7) == 8,
          unequal.sourceIndex(group: -1, offset: 0) == nil,
          unequal.sourceIndex(group: 2, offset: -1) == nil,
          SmartLockTickDifference.compare([prefix, longer]).first?.firstDifference == 7,
          SmartLockTickDifference.compare([longer, changed]).first?.firstDifference == 7,
          reordered.first?.firstDifference == 0,
          ticks.last?.firstDifference == 0
    else { throw LabFailure("同节拍公共前缀或首个差异定位错误") }
    print("UI_CHECK 同节拍第八次切入差异定位与缺项处理")
    guard ticks.map(\.id) == [4, 5, 740],
          ticks[0].sequences[0]?.tasks == ["First", "Second"], ticks[0].sequences[0]?.first == 1,
          ticks[0].sequences[1] == nil, ticks[2].sequences[1]?.first == 1,
          reordered.map(\.id) == [4], reordered.first?.sequences[1]?.tasks == ["Second", "First"],
          SmartLockTickDifference.compare([groups[0], groups[0]]).isEmpty,
          SmartLockTickDifference.compare([groups[0]]).isEmpty,
          ImageRenderer(content: SmartLockTickReview(groups: groups, position: .constant(0)) { _, _ in }
              .frame(width: 596, height: 220)).cgImage != nil
    else { throw LabFailure("节拍差异、同刻切入顺序或原始位置错误") }
    var cursor = SmartLockScheduleCursor(compare: true)
    cursor.show(groups, group: 0, row: ticks[0].sequences[0]?.first ?? -1)
    guard cursor.selected == 0, cursor.index == 1, cursor.query == "4", !cursor.compare
    else { throw LabFailure("同节拍首条定位错误") }
    cursor.compare = true
    cursor.differenceIndex = 2
    cursor.show(groups, group: 1, row: ticks[2].sequences[1]?.first ?? -1)
    cursor.show(groups, group: 0, row: 9)
    cursor.show(groups, group: -1, row: 0)
    guard cursor.selected == 1, cursor.index == 1, cursor.query == "740", !cursor.compare
    else { throw LabFailure("跨场景定位错误") }
    cursor.compare = true
    guard cursor.differenceIndex == 2, ticks[cursor.differenceIndex].id == 740,
          SmartLockScheduleCursor().differenceIndex == 0 else { throw LabFailure("返回对照未保留差异节拍") }
    print("UI_CHECK 返回对照保留 740 tick，新跟踪从首处开始")
    var example = SmartLockRTOSImport()
    example.loadExample(.schedule)
    example.loadExample(.schedule)
    guard example.kinds == [.schedule], example.revision == 1, example.notice.isEmpty,
          case .schedule(let scenes) = example.trace, scenes.count == 2,
          ImageRenderer(content: SmartLockTraceView(input: .constant(example))).cgImage != nil
    else { throw LabFailure("内置教学跟踪示例无法显示") }
    example.loadExample(.deviations)
    example.loadExample(.sync)
    guard case .sync(let points) = example.trace, points.count == 11,
          points.indices.filter({ !points[$0].issues.isEmpty }) == [3, 6, 10],
          example.revision == 2 else { throw LabFailure("同步偏差示例或防覆盖失败") }
    example.loadExample(.stack)
    guard case .stack(let stackPoints) = example.trace, stackPoints.count == 7,
          stackPoints[3].free == 260, stackPoints.last?.minimum == 242,
          example.kinds.count == 3 else { throw LabFailure("栈余量示例未保留三类记录") }
    example.select(.sync)
    example.removeCurrent()
    example.loadExample(.sync)
    guard case .sync(let normal) = example.trace, normal.allSatisfy({ $0.issues.isEmpty }),
          example.revision == 5, example.kinds.count == 3 else { throw LabFailure("同步正常示例错误") }
    print("UI_CHECK 三类合成示例、同步三处偏差与原记录隔离")
    print("UI_CHECK F401 教学示例与跨场景跳转")
    print("UI_CHECK F401 切入节拍差异与原序号")
    try await checkSmartLockTraceFiles(data, parent: parent)
    for invalid in [schedule + "\nnormal,1,0,Start,3", schedule + String(repeating: " ", count: 262145),
                    schedule.replacingOccurrences(of: "4,Second", with: "3,Second"),
                    schedule.replacingOccurrences(of: "3,4,Second", with: "2,4,Second"),
                    schedule.replacingOccurrences(of: "First,2", with: "First,3"),
                    schedule.replacingOccurrences(of: "740", with: "741"),
                    schedule.replacingOccurrences(of: "normal", with: "stuck")] {
        guard (try? SmartLockRTOSImport.decode(Data(invalid.utf8))) == nil
        else { throw LabFailure("无效任务切入记录未被拒绝") }
    }
}

private func checkSmartLockSync() throws {
    let sync = SmartLockRTOSImport.syntheticSync
    let deviations = sync.replacingOccurrences(of: "3,blocked,priority_inherited", with: "1,ready,priority_inherited")
        .replacingOccurrences(of: "11,7", with: "11,6")
    let bad = sync.replacingOccurrences(of: "received,42", with: "unknown,42")
    guard case .sync(let valid) = try SmartLockRTOSImport.decode(Data(sync.utf8)),
          valid.allSatisfy({ $0.issues.isEmpty }),
          case .sync(let points) = try SmartLockRTOSImport.decode(Data(deviations.utf8)),
          points[3].issues.count == 2, points[10].issues.count == 1,
          SmartLockRTOSImport.WaitSpan.spans.compactMap({ $0.elapsed(valid) }) == [2, 5],
          SmartLockRTOSImport.WaitSpan.spans.compactMap({ $0.elapsed(points) }) == [2, 4],
          SmartLockRTOSImport.WaitSpan.spans.compactMap({ $0.elapsed([]) }).isEmpty,
          (try? SmartLockRTOSImport.decode(Data(bad.utf8))) == nil
    else { throw LabFailure("同步观察点校验错误") }
    print("UI_CHECK 互斥量与队列观察区间正常和偏差")
}

private func checkSmartLockStack() throws {
    let stack = SmartLockRTOSImport.syntheticStack
    guard case .stack(let points) = try SmartLockRTOSImport.decode(Data(stack.utf8)),
          points.first?.free == points.last?.free, points.last?.minimum == 242,
          SmartLockRTOSImport.StackPair.pairs(points).map(\.start) == [0, 1, 2],
          SmartLockRTOSImport.StackPair.pairs(points).map(\.end) == [6, 5, 4],
          SmartLockRTOSImport.StackPair.pairs([]).isEmpty
    else { throw LabFailure("栈观察点回退错误") }
    print("UI_CHECK 栈观察点三组深度配对")
    for bad in ["349,242", "350,243", "350,0", "384,242"] {
        let invalid = stack.replacingOccurrences(of: "350,242", with: bad)
        guard (try? SmartLockRTOSImport.decode(Data(invalid.utf8))) == nil
        else { throw LabFailure("非法 PSP 或历史最小余量未被拒绝") }
    }
}

@MainActor
private func checkSmartLockTraceFiles(_ data: Data, parent: NSWindow) async throws {
    let manager = FileManager.default
    let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try manager.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: folder) }
    let valid = folder.appendingPathComponent("schedule.csv")
    let invalid = folder.appendingPathComponent("invalid.csv")
    let link = folder.appendingPathComponent("link.csv")
    try data.write(to: valid, options: .withoutOverwriting)
    try Data(data.dropLast()).write(to: invalid, options: .withoutOverwriting)
    try manager.createSymbolicLink(at: link, withDestinationURL: valid)
    var input = SmartLockRTOSImport()
    input.load(valid)
    input.loadExample(.schedule)
    guard input.filename == "schedule.csv", input.notice.isEmpty, input.revision == 1 else { throw LabFailure("教学跟踪导入错误") }
    for bad in [invalid, link, folder] {
        input.load(bad)
        guard !input.notice.isEmpty, input.revision == 1,
              case .schedule(let groups) = input.trace, groups.map(\.mode) == ["normal", "silent"]
        else { throw LabFailure("无效文件替换了上次教学跟踪") }
    }
    input.load(valid)
    guard input.notice.isEmpty, input.revision == 2, try Data(contentsOf: valid) == data
    else { throw LabFailure("教学跟踪未恢复或源文件改变") }
    let sync = folder.appendingPathComponent("sync.csv")
    let stack = folder.appendingPathComponent("stack.csv")
    try Data(SmartLockRTOSImport.syntheticSync.utf8).write(to: sync, options: .withoutOverwriting)
    try Data(SmartLockRTOSImport.syntheticStack.utf8).write(to: stack, options: .withoutOverwriting)
    for bad in [[sync, invalid], [stack, stack], [valid, sync, stack, invalid]] {
        input.load(bad)
        guard !input.notice.isEmpty, input.kinds == [.schedule], input.revision == 2,
              input.filename == "schedule.csv" else { throw LabFailure("批量导入出现部分替换") }
    }
    input.dismissNotice()
    input.load([])
    guard input.notice.isEmpty, input.revision == 2 else { throw LabFailure("取消选择改变记录") }
    input.load([sync, valid, stack])
    guard input.notice.isEmpty, input.revision == 3, input.kinds == [.schedule, .sync, .stack],
          input.selection == .sync, case .sync(let points) = input.trace, points.count == 11
    else { throw LabFailure("三组教学文件未正确共存") }
    if ProcessInfo.processInfo.environment["STUDIO_CHECK_STORAGE_PANELS"] == "1" ||
       ProcessInfo.processInfo.environment["STUDIO_CHECK_TRACE_PANELS"] == "interactive" {
        var trial = input
        try await checkSmartLockTracePanel(&trial, files: [valid, sync, stack], parent: parent)
    }
    var retained = input
    retained.scheduleCursor = SmartLockScheduleCursor(selected: 1, index: 1, query: "740", compare: true, differenceIndex: 2)
    retained.syncCursor.span = SmartLockRTOSImport.WaitSpan.spans.last
    retained.stackCursor.bytes = true
    retained.stackCursor.compareDepth = true
    retained.select(.stack)
    retained.select(.schedule)
    retained.load([sync, invalid])
    guard retained.selection == .schedule, retained.scheduleCursor.differenceIndex == 2,
          retained.syncCursor.span?.end == 10, retained.stackCursor.compareDepth,
          retained.revision == 3 else { throw LabFailure("切换或批量失败丢失跟踪位置") }
    retained.load(sync)
    guard retained.syncCursor.span == nil, retained.scheduleCursor.index == 1,
          retained.stackCursor.bytes else { throw LabFailure("单独替换同步记录影响其他类别") }
    retained.select(.stack)
    retained.removeCurrent()
    guard !retained.stackCursor.bytes, !retained.stackCursor.compareDepth,
          retained.scheduleCursor.query == "740" else { throw LabFailure("移除栈记录重置范围错误") }
    retained.syncCursor.span = SmartLockRTOSImport.WaitSpan.spans.first
    retained.load([valid, sync])
    guard retained.scheduleCursor.selected == 0, retained.scheduleCursor.index == 0,
          retained.scheduleCursor.query.isEmpty, retained.scheduleCursor.differenceIndex == 0,
          !retained.scheduleCursor.compare, retained.syncCursor.span == nil,
          retained.revision == 6 else { throw LabFailure("批量替换未重置跟踪位置") }
    print("UI_CHECK 三类跟踪位置独立保留、失败回滚与替换重置")
    input.select(.stack)
    input.load(invalid)
    guard input.selection == .stack, case .stack(let frames) = input.trace, frames.count == 7,
          input.revision == 3, !input.notice.isEmpty else { throw LabFailure("失败后丢失当前栈记录") }
    input.removeCurrent()
    input.select(.stack)
    guard input.selection == .schedule, input.kinds == [.schedule, .sync], input.notice.isEmpty,
          try Data(contentsOf: stack) == Data(SmartLockRTOSImport.syntheticStack.utf8)
    else { throw LabFailure("移除记录改变了其他类别或源文件") }
    input.removeCurrent()
    input.removeCurrent()
    guard input.trace == nil, input.kinds.isEmpty else { throw LabFailure("移除最后一类后仍有数据") }
}

private func checkSmartLockBootHistory() throws {
    let first = SmartLockBootPlan(milliseconds: 160, finger: .normal, reader: .card, keypad: .sweep,
                                  voice: .off, key1: false, pulse: false, manualPC4: false, io: false, tasks: false)
    let second = SmartLockBootPlan(milliseconds: 900, finger: .stale, reader: .absent, keypad: .lesson,
                                   voice: .off, key1: true, pulse: false, manualPC4: false, io: true, tasks: false)
    var requested = first
    requested.eeprom = .c04
    requested.nor = .chip(.w25q64)
    requested.cutEEPROMPower = true
    var consumed = requested
    consumed.cutEEPROMPower = false
    guard requested.changes(from: first) == ["EEPROM", "W25Q", "EEPROM 掉电"],
          consumed.pendingChanges(from: requested).isEmpty,
          consumed.changes(from: requested) == ["EEPROM 掉电"],
          requested.pendingChanges(from: consumed) == ["EEPROM 掉电"] else {
        throw LabFailure("存储参数对照或一次性掉电提示错误")
    }
    let mg = try MG200Report(mode: .normal, snapshot: Data([2,1,0,0,0,0,0,1,0]))
    let rf = try RC522Report(mode: .card, snapshot: Data([1,0,1,3,4,0,0,0,7,0,0,0,1,0,0,0]))
    let keys = try KeypadReport(mode: .sweep, snapshot: Data([1,0,0,0,130,0,0,0,2,0,0,0,1,0,0,0]))
    var history = SmartLockBootHistory()
    let fields = SmartLockBootHistory.inputs(finger: mg, card: rf, keys: keys, key1: false)
    history.record(first, status: "合成样本", hasIssue: false, fields: fields)
    history.pinLatest()
    history.fail("无采样")
    guard history.previous == nil, history.failure != nil, history.latest?.plan == first,
          fields[.finger]?[2].value == "0 / 1", fields[.reader]?[4].value == "4 / 7",
          fields[.keypad]?[1].value == "130",
          second.changes(from: first) == ["MG200", "MFRC522", "读卡按键", "触摸键盘", "内部通道观测", "启动时长"]
    else { throw LabFailure("启动失败未保留报告或预设对照错误") }
    history.record(second, status: "检查失败", hasIssue: true, fields: [:])
    history.record(second, status: "恢复", hasIssue: false, fields: [:])
    guard history.failure == nil, history.latest?.number == 3, history.previous?.hasIssue == true,
          history.reference?.plan == first, history.latest?.fields[.reader] == nil,
          second.changes(from: second).isEmpty else { throw LabFailure("固定报告或恢复错误") }
    guard let last = history.latest else { throw LabFailure("缺少采样记录") }
    let params = SmartLockBootHistory.differences(.parameters, from: history.reference, to: last)
    guard params.filter(\.changed).count == 6,
          params.first?.before == "160", params.first?.after == "900",
          params.first(where: { $0.name == "读卡按键" })?.after == "开"
    else { throw LabFailure("已提交参数与报告来源混淆") }
    let changes = SmartLockBootHistory.differences(.keypad, from: history.reference, to: last)
    guard changes.count == 4, changes.allSatisfy({ $0.changed && $0.after == nil }),
          changes[2].before == "2" else { throw LabFailure("未接入的键盘被误作零计数") }
    history.unpin()
    guard history.reference?.number == 2 else { throw LabFailure("解除固定未回到相邻报告") }
}

private func checkSmartLockVoiceReview() throws {
    // Synthetic PC5 edges and a separately constructed model snapshot, with two events at one time.
    var edges = [TraceEvent(time: 0, source: 37, value: 0)]
    var ns: Int64 = 5_000_000
    edges.append(TraceEvent(time: ns, source: 37, value: 1))
    for bit in 0..<8 {
        let high: Int64 = (0x12 & (1 << bit)) == 0 ? 400_000 : 1_200_000
        edges.append(TraceEvent(time: ns + high, source: 37, value: 0))
        ns += 1_600_000
        edges.append(TraceEvent(time: ns, source: 37, value: 1))
    }
    var bytes = Data([1, 0, 0])
    func event(_ time: Int64, _ kind: NV400Report.Kind, _ code: UInt8) {
        withUnsafeBytes(of: time.littleEndian) { bytes.append(contentsOf: $0) }
        bytes.append(kind.rawValue)
        bytes.append(code)
    }
    event(ns, .start, 0x12)
    event(ns, .rejected, 0x34)
    event(ns + 80_000_000, .finish, 0x12)
    let model = try NV400Report(mode: .normal, snapshot: bytes)
    let timeline = SmartLockVoiceTimeline(decoded: SmartLockVoice.decode(edges), events: model.events, entries: [])
    guard timeline.commands == [0x12, 0x34], timeline.rows.map(\.ns) == [0, ns, ns, ns + 80_000_000],
          timeline.rows.map(\.command) == [0x12, 0x12, 0x34, 0x12],
          timeline.filtered(command: 0x34, includeEntries: false).map(\.detail) == ["忙时拒绝"],
          timeline.filtered(command: 0x12, includeEntries: true).count == 3
    else { throw LabFailure("语音命令筛选或同刻事件顺序错误") }

    let manager = FileManager.default
    let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try manager.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: folder) }
    let marker = folder.appendingPathComponent("metadata-only.wav")
    let link = folder.appendingPathComponent("link.wav")
    // Single-byte marker for metadata only, no audio content.
    try Data([1]).write(to: marker, options: .withoutOverwriting)
    try manager.createSymbolicLink(at: link, withDestinationURL: marker)
    var draft = SmartLockVoiceDraft()
    draft.choose(marker, for: 0x12)
    guard draft.notes[0x12]?.name == marker.lastPathComponent, draft.notes[0x12]?.bytes == 1,
          draft.notice.isEmpty else { throw LabFailure("本地候选属性错误") }
    draft.choose(link, for: 0x12)
    guard draft.notes[0x12]?.name == marker.lastPathComponent, !draft.notice.isEmpty
    else { throw LabFailure("无效候选替换了已有备注") }
    draft.remove(0x12)
    guard draft.notes.isEmpty, draft.notice.isEmpty, try Data(contentsOf: marker) == Data([1])
    else { throw LabFailure("移除候选影响了源文件") }
}

@MainActor
private func checkSmartLockTracePanel(_ input: inout SmartLockRTOSImport, files: [URL], parent: NSWindow) async throws {
    let manager = FileManager.default
    let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try manager.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: folder) }
    let copies = try files.map { file in
        let copy = folder.appendingPathComponent(file.lastPathComponent)
        try manager.copyItem(at: file, to: copy)
        return copy.resolvingSymlinksInPath()
    }
    let previous = input.revision
    let single = ProcessInfo.processInfo.environment["STUDIO_CHECK_TRACE_PANELS"] == "single"
    let panel = SmartLockTraceView.importPanel(multiple: !single)
    guard panel.allowsMultipleSelection == !single, panel.canChooseFiles, !panel.canChooseDirectories,
          !panel.resolvesAliases, panel.allowedContentTypes == [.commaSeparatedText]
    else { throw LabFailure("教学跟踪多选面板配置错误") }
    let trace = NSPanel(contentViewController: NSHostingController(
        rootView: SmartLockTraceView(input: .constant(input))))
    parent.beginSheet(trace, completionHandler: nil)
    defer { parent.endSheet(trace) }
    try await Task.sleep(for: .milliseconds(400))
    guard trace.sheetParent === parent, trace.isVisible else { throw LabFailure("教学跟踪表单未显示") }
    panel.directoryURL = folder
    let interactive = single || ProcessInfo.processInfo.environment["STUDIO_CHECK_TRACE_PANELS"] == "interactive"
    let timer = Timer(timeInterval: interactive ? 60 : 1.5, repeats: false) { _ in
        MainActor.assumeIsolated { panel.cancel(nil) }
    }
    RunLoop.main.add(timer, forMode: .common)
    defer { timer.invalidate() }
    let (response, selection) = await SmartLockTraceView.choose(panel, for: trace)
    guard trace.isVisible, trace.sheetParent === parent, trace.attachedSheet == nil
    else { throw LabFailure("关闭导入面板后未回到跟踪表单") }
    print("UI_CHECK F401 返回教学跟踪表单")
    if single {
        guard response == .OK, selection.count == 1,
              selection.first?.resolvingSymlinksInPath().path == copies.first?.path
        else { throw LabFailure("请选择临时 schedule.csv") }
        input.load(selection)
        guard input.revision == previous + 1, input.selection == .schedule, input.kinds.count == 3,
              input.notice.isEmpty else { throw LabFailure("单选导入失败") }
        print("UI_CHECK F401 单选确认并保留同步与栈")
    } else if interactive {
        guard response == .OK, selection.count == 3,
              Set(selection.map { $0.resolvingSymlinksInPath().path }) == Set(copies.map(\.path))
        else { throw LabFailure("只允许选择本次三份临时教学跟踪") }
        var batch = SmartLockRTOSImport()
        batch.load(selection)
        guard batch.revision == 1, batch.kinds == [.schedule, .sync, .stack], batch.notice.isEmpty
        else { throw LabFailure("面板三份教学跟踪未一并导入") }
        print("UI_CHECK F401 教学跟踪多选面板确认")
    } else {
        guard response == .cancel else { throw LabFailure("教学跟踪多选面板未取消") }
        input.load(selection)
        guard input.revision == previous, input.selection == .sync, input.kinds == [.schedule, .sync, .stack],
              input.notice.isEmpty else { throw LabFailure("取消教学跟踪多选后记录改变") }
        print("UI_CHECK F401 教学跟踪多选面板取消")
    }
}


private func checkRecordPredictions() throws {
    let blank = Data(repeating: 255, count: 256)
    var changed = blank
    changed[255] = 0
    let large = Data(repeating: 255, count: 512)
    var link = RecordContinuity()
    guard link.compare(id: 1, mode: .c02, input: blank, output: blank, cut: .pending) == nil,
          link.compare(id: 2, mode: .c04, input: large, output: large) == nil,
          let recovery = link.compare(id: 3, mode: .protectedC02, input: changed, output: nil),
          recovery.followsLoss, recovery.previousID == 1, recovery.firstDifference == 255,
          recovery.differenceCount == 1, recovery.summary.contains("0x0FF"),
          link.compare(id: 4, mode: .c02, input: blank, output: blank) == nil,
          link.compare(id: 5, mode: .protected, input: large, output: large)?.differenceCount == 0,
          link.compare(id: 6, mode: .c02, input: blank, output: blank, cut: .idle)?.followsLoss == false,
          link.compare(id: 7, mode: .c02, input: blank, output: blank)?.followsLoss == false,
          link.compare(id: 8, mode: .c02, input: large, output: blank) == nil,
          link.compare(id: 9, mode: .c02, input: blank, output: blank) == nil
    else { throw LabFailure("连续性检查未隔离容量、写保护或无效输出") }
    let cases: [([UInt8], [UInt8], [UInt8])] = [
        ([255,255,255,255], [0x10,0x15,0x13], [0x14,0x15,0x13]),
        ([0xa5,0x5a,255,255], [0x16,0x11,0x13], [0x16,0x14,0x14]),
        ([0xa5,0x5a,0x42,0xbd], [0x12,0x12,0x13], [0x12,0x12,0x14]),
        ([0,255,255,255], [0x15,0x15,0x13], [0x15,0x15,0x14])
    ]
    for mode in [SmartEEPROMMode.c02, .protectedC02, .c04, .protected] {
        for (bytes, normal, locked) in cases {
            var storage = SmartLockStorage()
            guard let part = SmartLockMedium(mode), let layout = SmartLockRecordSnapshot(storage, mode: mode)
            else { throw LabFailure("缺少练习地址") }
            var data = Data(repeating: 255, count: part.capacity)
            data.replaceSubrange(layout.flagAddress..<(layout.flagAddress + 2), with: bytes.prefix(2))
            data.replaceSubrange(layout.recordAddress..<(layout.recordAddress + 2), with: bytes.suffix(2))
            try storage.replace(part, bytes: data, origin: .boot)
            guard let input = SmartLockRecordSnapshot(storage, mode: mode),
                  SmartLockRecordLesson.allCases.map({ $0.predict(input, mode: mode).code }) == (mode.writeProtected ? locked : normal)
            else { throw LabFailure("操作预判与合成记录不符") }
        }
    }
    guard let empty = SmartLockRecordSnapshot(SmartLockStorage(), mode: .c02) else {
        throw LabFailure("缺少空白副本")
    }
    let expected = SmartLockRecordLesson.boot.predict(empty, mode: .c02)
    func feedback(_ bytes: [UInt8], _ cut: SmartEEPROMCut? = nil) -> String {
        expected.verdict(serial: Data(bytes), cut: cut, accepted: true, warnings: false, before: empty, after: empty)
    }
    guard feedback([]).contains("缺失"), feedback([0x16]).contains("状态码不符"),
          feedback([0x10]).contains("字段不符"), feedback([0x10], .pending).contains("掉电中断")
    else { throw LabFailure("异常原因未区分时长、状态码、字段和掉电") }
    let times: [Int64] = [1, 3, 3, 5, 5, 7, 9]
    let events = times.map { SmartLockVoiceTimeline.Row(ns: $0, command: nil, source: "PC5", detail: "") }
    guard adjacentVoiceEvents(events, at: 5).map(\.ns) == [3,3,5,5,7],
          adjacentVoiceEvents(events, at: 0).map(\.ns) == [1],
          adjacentVoiceEvents(events, at: 10).map(\.ns) == [9]
    else { throw LabFailure("入口附近事件同刻或边界取值错误") }
    print("UI_CHECK 48 组开机预判、跨容量连续性、入口邻近事件")
}

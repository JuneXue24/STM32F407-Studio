import Foundation
import LabCore

/// Optional desktop-only exercise. Use the same bench, resources and asynchronous path as the window.
@MainActor
func checkSmartLockStorageCPU(_ bench: SmartLockBench, renode: URL) async throws {
    guard ProcessInfo.processInfo.environment["STUDIO_UI_CHECK"] != nil,
          !bench.busy, bench.recordLesson != nil else { throw LabFailure("F401 练习未就绪") }
    let install = try RenodeInstallation(url: renode)
    func settle() async throws {
        for _ in 0..<600 {
            if !bench.busy { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw LabFailure("F401 等待超时")
    }
    let requested = ProcessInfo.processInfo.environment["STUDIO_SMARTLOCK_EEPROM"] ?? "c02"
    guard let mode = SmartEEPROMMode(rawValue: requested), mode == .c02 || mode == .c04,
          let part = SmartLockMedium(mode) else { throw LabFailure("自检容量仅支持 c02 或 c04") }
    let large = mode == .c04
    let header = large ? 0x120 : 0x20
    let slot = large ? 0x130 : 0x28
    let page = large ? 0x100 : 0
    var blank = Data(repeating: 0xff, count: part.capacity)
    if large {
        // Guard the lower block, both record boundaries and the end of the chip.
        blank[0x20] = 1
        blank[header - 1] = 2
        blank[slot + 2] = 3
        blank[511] = 4
    }
    var expected = blank
    bench.media = SmartLockStorage()
    try bench.media.replace(part, bytes: blank, origin: .imported)
    bench.eeprom = mode
    try await checkSmartLockProjectRestore(bench, part: part)
    bench.media.markReference(part)
    print("UI_CHECK F401 CPU " + part.name)
    func boot(_ action: SmartLockRecordLesson, code: UInt8?, writes: UInt32,
              state: SmartLockRecordSnapshot.State, protected: Bool = false, cut: Int? = nil) async throws {
        bench.open(record: action)
        try await settle()
        guard bench.recordLesson == action else { throw LabFailure("F401 练习切换失败") }
        bench.eeprom = protected ? (large ? .protected : .protectedC02) : mode
        bench.duration = cut ?? 40
        bench.cutEEPROMPower = cut != nil
        let previous = bench.recordHistory.entries.first
        let submitted = bench.bootPlan
        bench.run(install)
        try await settle()
        guard bench.boots.failure == nil, let result = bench.result, result.warnings.isEmpty,
              result.samples.last?.exception == 0, result.eeprom?.writes == writes,
              result.eepromImage == expected, bench.media[part]?.bytes == expected,
              !bench.cutEEPROMPower else { throw LabFailure("F401 冷启动或工作副本异常") }
        guard bench.projectBaseline?.firstInputs[part]?.differences == 0,
              bench.projectComparison == nil else { throw LabFailure("EEPROM 工程首次输入或核对刷新异常") }
        if previous == nil { print("UI_CHECK F401 工程首次输入 " + part.name) }
        guard let record = bench.boots.latest, record.plan == submitted, !record.hasIssue,
              record.plan.cutEEPROMPower == (cut != nil),
              bench.bootPlan.pendingChanges(from: submitted).isEmpty,
              let fields = record.fields[.storage],
              fields.first(where: { $0.name == "已完成页写" })?.value == String(writes),
              fields.first(where: { $0.name == "掉电结果" })?.value == (result.eepromCut?.summary ?? "未模拟掉电")
        else { throw LabFailure("F401 存储报告与本次冷启动不一致") }
        let changes = (page..<(page + 64)).filter { expected[$0] != blank[$0] }
        guard result.eeprom?.mode == bench.eeprom,
              SmartLockRecordSnapshot(bench.media, mode: bench.eeprom)?.state == state,
              bench.media.hasReference(part), bench.media.changes(part, containing: page) == changes else {
            throw LabFailure("F401 冷启动后对照地址异常")
        }
        guard let lesson = bench.recordHistory.entries.first, lesson.action == action,
              lesson.mode == bench.eeprom, lesson.cut == result.eepromCut, !lesson.hasIssue,
              lesson.report.available(in: bench.boots), lesson.id == (previous?.id ?? 0) + 1
        else { throw LabFailure("练习历史与本次报告不匹配") }
        if let previous {
            guard let link = lesson.continuity, link.previousID == previous.id,
                  link.capacity == part.capacity, link.differenceCount == 0, link.firstDifference == nil,
                  link.previousCut == previous.cut
            else { throw LabFailure("相邻启动的工作副本不连续") }
            if previous.cut == .pending {
                guard link.followsLoss, action == .boot, code == 0x16, lesson.changedFields == []
                else { throw LabFailure("掉电后未正确复查已提交的字段") }
                print("UI_CHECK F401 掉电后复查 · 全容量一致")
            }
        } else if lesson.continuity != nil { throw LabFailure("首次启动不应有基线") }
        if let code {
            guard lesson.expected.hasPrefix(String(format: "0x%02X", code)),
                  lesson.verdict.contains("符合预期") else { throw LabFailure("开机预期与反馈不匹配") }
            guard result.uart1 == Data([code]), result.eepromCut == nil else {
                throw LabFailure("F401 状态字节异常")
            }
            print(String(format: "UI_CHECK F401 CPU · 0x%02X", code))
        } else {
            guard result.uart1.isEmpty, result.eepromCut == .pending,
                  lesson.verdict.contains("掉电中断") else {
                throw LabFailure("F401 掉电窗口异常")
            }
            print("UI_CHECK F401 CPU · 写周期内掉电 · \(bench.duration) ms")
        }
    }
    expected[header] = 0xa5
    expected[header + 1] = 0x5a
    try await boot(.boot, code: 0x10, writes: 1, state: .initialized)
    try await boot(.store, code: nil, writes: 0, state: .initialized, cut: 1)
    try await boot(.boot, code: 0x16, writes: 0, state: .initialized)
    expected[slot] = 0x42
    expected[slot + 1] = 0xbd
    try await boot(.store, code: 0x11, writes: 1, state: .stored)
    try await boot(.boot, code: 0x12, writes: 0, state: .stored)
    try await boot(.clear, code: 0x14, writes: 0, state: .stored, protected: true)
    if large {
        expected[slot] = 0xff
        expected[slot + 1] = 0xff
        try await boot(.clear, code: nil, writes: 1, state: .initialized, cut: 7)
        try await boot(.boot, code: 0x16, writes: 0, state: .initialized)
    }
    expected = blank
    try await boot(.clear, code: 0x13, writes: large ? 1 : 2, state: .blank)
}

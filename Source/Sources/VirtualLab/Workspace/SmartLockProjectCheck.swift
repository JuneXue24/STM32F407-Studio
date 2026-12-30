import Foundation
import LabCore

@MainActor
func checkSmartLockProject(_ bench: SmartLockBench, folder: URL) throws {
    let before = bench.media
    defer {
        bench.media = before
        bench.eeprom = .c02
        bench.experiment(.normal)
    }
    try bench.patch(.c02, at: 254, text: "12 ff")
    try bench.patch(.c02, at: 255, text: "34")
    guard bench.media.byte(.c02, at: 255) == 0x34 else { throw LabFailure("批量写入错误") }
    for text in ["AA GG", "01 02 03", "", "a"] {
        guard (try? bench.patch(.c02, at: 254, text: text)) == nil,
              bench.media.byte(.c02, at: 254) == 0x12 else { throw LabFailure("无效批量编辑改变副本") }
    }
    try bench.undoPatch(.c02)
    guard bench.media.byte(.c02, at: 255) == 255 else { throw LabFailure("撤销单步错误") }
    try bench.undoPatch(.c02)
    guard bench.media[.c02]?.bytes == before[.c02]?.bytes else { throw LabFailure("撤销批量错误") }
    bench.experiment(.protect)
    guard bench.eeprom == .protectedC02, (try? bench.patch(.c02, at: 0, text: "01")) == nil
    else { throw LabFailure("写保护错误") }
    bench.experiment(.early)
    guard bench.duration == 1, bench.cutEEPROMPower else { throw LabFailure("早掉电预设错误") }
    bench.experiment(.late)
    guard bench.duration == 7, bench.cutEEPROMPower else { throw LabFailure("晚掉电预设错误") }
    bench.experiment(.absent)
    guard bench.eeprom == .absent, !bench.cutEEPROMPower else { throw LabFailure("无应答预设错误") }
    print("UI_CHECK F401 批量编辑、撤销与异常控制")

    var media = SmartLockStorage()
    for (i, part) in SmartLockProject.parts.enumerated() {
        var bytes = Data(repeating: UInt8(i), count: part.capacity)
        bytes[part.capacity - 1] = 0x77
        try media.replace(part, bytes: bytes, origin: .edited)
    }
    let source = SmartLockProject(media: media, eeprom: .protected, flash: .chip(.w25q128))
    let url = folder.appendingPathComponent("test.slstore")
    let key = SmartLockProject.key(nil)
    try source.save(url, key: key)
    guard (try? source.save(url, key: key)) == nil,
          (try? SmartLockProject.load(url, key: SmartLockProject.key(Data([0])))) == nil
    else { throw LabFailure("允许覆盖工程或关联错误") }
    var damaged = try Data(contentsOf: url)
    damaged[42] ^= 1
    let bad = folder.appendingPathComponent("bad.slstore")
    try damaged.write(to: bad)
    guard (try? SmartLockProject.load(bad, key: key)) == nil else { throw LabFailure("损坏工程未被拒绝") }
    var target = url
    if let path = ProcessInfo.processInfo.environment["STUDIO_CHECK_PROJECT_DIR"] {
        target = URL(fileURLWithPath: path).appendingPathComponent("pair.slstore")
        if ProcessInfo.processInfo.environment["STUDIO_UI_CHECK"] == "浅色" {
            try source.save(target, key: key)
        }
    }
    let copy = try SmartLockProject.load(target, key: key)
    guard copy.eeprom == source.eeprom, copy.flash == source.flash,
          SmartLockProject.parts.allSatisfy({ copy.media[$0]?.bytes == media[$0]?.bytes })
    else { throw LabFailure("存储工程恢复错误") }
    var baseline = SmartLockProjectBaseline(project: copy, restored: true)
    let checks = baseline.check(media)
    guard checks.count == 6, checks.allSatisfy({ $0.differences == 0 }) else {
        throw LabFailure("工程与六型号工作副本不一致")
    }
    for part in SmartLockProject.parts {
        guard var data = media[part]?.bytes else { throw LabFailure("缺少合成副本") }
        baseline.observe(part, seed: data)
        data[0] ^= 1
        data[part.capacity - 1] ^= 1
        baseline.observe(part, seed: data)
        let delta = baseline.compare(part, input: data)
        guard delta.differences == 2, delta.first == 0, baseline.firstInputs[part]?.differences == 0
        else { throw LabFailure("首次输入被覆盖或首尾差异定位失败") }
    }
    print("UI_CHECK F401 六型号工程逐字节复核")
}

/// Round-trip the current synthetic copies through the same asynchronous entry points as the panels.
@MainActor
func checkSmartLockProjectRestore(_ bench: SmartLockBench, part: SmartLockMedium) async throws {
    guard ProcessInfo.processInfo.environment["STUDIO_UI_CHECK"] != nil, !bench.busy,
          bench.recordLesson != nil, let expected = bench.media[part]?.bytes else {
        throw LabFailure("工程联测缺少合成练习副本")
    }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".slstore")
    func settle() async throws {
        for _ in 0..<600 {
            if !bench.busy { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw LabFailure("存储工程联测超时")
    }
    bench.project(at: url, saving: true)
    try await settle()
    guard bench.projectBaseline?.restored == false, FileManager.default.fileExists(atPath: url.path) else {
        throw LabFailure("另存未建立工程基线")
    }
    defer { try? FileManager.default.removeItem(at: url) }
    bench.media = SmartLockStorage()
    bench.project(at: url, saving: false)
    try await settle()
    guard bench.media[part]?.bytes == expected, let baseline = bench.projectBaseline,
          baseline.restored, baseline.firstInputs.isEmpty else { throw LabFailure("恢复工作副本错误") }
    bench.compareProject()
    try await settle()
    guard let rows = bench.projectComparison, rows.contains(where: { $0.part == part }),
          rows.allSatisfy({ $0.differences == 0 }) else { throw LabFailure("恢复工程全量核对失败") }
}

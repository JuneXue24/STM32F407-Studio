import Foundation
import LabCore

@MainActor
func checkPracticeCopies(_ bench: SmartLockBench, install: RenodeInstallation) async throws {
    func settle() async throws {
        for _ in 0..<450 {
            if !bench.busy { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        bench.copyWorker?.cancel()
        throw LabFailure("练习副本核对超时")
    }
    guard let outcome = bench.lastExercise, outcome == .keyboard else { throw LabFailure("未保留键盘练习结果") }
    let progress = bench.progress
    guard progress.count(.keyboard) == 1 else { throw LabFailure("未计入键盘练习") }
    let original = bench.media
    defer { bench.media = original }
    let number = bench.boots.latest?.number
    let sentinel = Data(repeating: 0x5a, count: 256)
    try bench.media.accept(eeprom: .c02, eepromImage: sentinel, nor: .off, norImage: nil)
    for big in [false, true] {
        let copy = PracticeEEPROM(outcome, large: big)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Practice-" + copy.chip + ".bin")
        bench.verifyCopy(copy, install: install, write: true)
        try await settle()
        guard let saved = bench.verifiedCopy, saved == copy else { throw LabFailure(bench.practiceStatus) }
        try saved.save(file)
        var source = file
        if !big, let mode = ProcessInfo.processInfo.environment["STUDIO_CHECK_PRACTICE_PANEL"] {
            let interactive = mode == "interactive"
            let selection = try checkSmartLockPanel(SmartLockStoragePanels.practice(),
                                                     expected: file, confirm: interactive)
            if interactive {
                guard let selection else { throw LabFailure("未选择分步副本") }
                source = selection
            }
            guard bench.verifiedCopy == saved, bench.progress == progress else {
                throw LabFailure("选择文件时意外改变了练习状态")
            }
        }
        bench.verifyCopy(try PracticeEEPROM.load(source), install: install, write: false)
        try await settle()
        guard bench.practiceStatus.contains("未执行写入"), bench.verifiedCopy == copy,
              bench.media[.c02]?.bytes == sentinel, bench.boots.latest?.number == number,
              try Data(contentsOf: file) == copy.bytes else { throw LabFailure("练习回读或隔离失败 · " + bench.practiceStatus) }
        guard bench.practiceComparison == .sameCategory else { throw LabFailure("同类副本对照失败") }
        let other = PracticeEEPROM(.reader, large: !big)
        bench.verifyCopy(other, install: install, write: false)
        try await settle()
        guard bench.verifiedCopy == other, bench.practiceComparison == .differentModule,
              bench.lastExercise == outcome else { throw LabFailure("异类副本对照失败") }
        bench.verifyCopy(copy, install: install, write: true)
        bench.copyWorker?.cancel()
        try await settle()
        guard bench.verifiedCopy == other, bench.practiceComparison == .differentModule,
              bench.practiceStatus.contains("取消") else { throw LabFailure("取消后丢失练习副本") }
        guard bench.progress == progress else { throw LabFailure("副本操作不应修改分步进度") }
        print("UI_CHECK 练习副本写入、冷启动、文件回读、隔离与取消", copy.chip)
    }
}

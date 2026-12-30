import Foundation
import LabCore

/// Exercise real application resources. The second firmware touches only EEPROM, so the
/// SPI1 part must survive unchanged, with no additional transactions attributed to it.
@MainActor
func checkSmartLockNORCPU(_ bench: SmartLockBench, renode: URL) async throws {
    guard ProcessInfo.processInfo.environment["STUDIO_UI_CHECK"] != nil,
          bench.probe == .nor, !bench.busy else { throw LabFailure("SPI Flash 自检未就绪") }
    let install = try RenodeInstallation(url: renode)
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }

    func copyURL(_ model: NORFlashModel) -> URL {
        directory.appendingPathComponent(model.title + ".bin")
    }

    func settle() async throws {
        for _ in 0..<600 {
            if !bench.busy { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw LabFailure("SPI Flash 自检等待超时")
    }

    for model in NORFlashModel.allCases {
        let part = SmartLockMedium.flash(model)
        bench.nor = .chip(model)
        bench.media.markReference(part)
        bench.run(install)
        try await settle()
        var expected = Data(repeating: 0xff, count: model.capacityBytes)
        expected[0] = 0x5a
        guard bench.boots.failure == nil, let run = bench.result, let report = run.nor, let row = run.samples.last,
              report.mode == .chip(model), run.norImage == expected, bench.media[part]?.bytes == expected,
              bench.media.changes(part, containing: 0) == [0] else { throw LabFailure(model.title + " 编程结果错误") }
        try report.validateProbe(row, warnings: run.warnings)
        guard let latest = bench.boots.latest, latest.plan.nor == .chip(model),
              let fields = latest.fields[.storage],
              fields.contains(where: { $0.name == "编程次数" && $0.value == "3" }),
              fields.contains(where: { $0.name == "擦除次数" && $0.value == "1" })
        else { throw LabFailure(model.title + " 启动对照统计错误") }
        bench.saveCopy(part, to: copyURL(model))
        try await settle()
        let saved = try Data(contentsOf: copyURL(model))
        guard saved == expected else { throw LabFailure(model.title + " 文件不符") }
        print("UI_CHECK F401 SPI1 " + model.title + " 编程、擦除与另存")
    }

    bench.open(record: .boot)
    try await settle()
    guard bench.recordLesson == .boot, !bench.media.hasCopies else { throw LabFailure("练习切换失败") }
    for (index, model) in NORFlashModel.allCases.enumerated() {
        let part = SmartLockMedium.flash(model)
        var expected = try part.read(from: copyURL(model))
        expected[4096] = 0x69
        expected[model.maxAddress] = 0xc3
        let marked = directory.appendingPathComponent(model.title + "-marked.bin")
        try expected.write(to: marked, options: .withoutOverwriting)
        bench.nor = .chip(model)
        bench.readCopy(part, from: marked)
        try await settle()
        guard bench.media[part]?.bytes == expected else { throw LabFailure(model.title + " 导入错误") }
        try await checkSmartLockProjectRestore(bench, part: part)
        bench.media.markReference(part)
        bench.run(install)
        try await settle()
        guard bench.projectBaseline?.firstInputs[part]?.differences == 0 else {
            throw LabFailure(model.title + " 工程首次输入不一致")
        }
        print("UI_CHECK F401 工程首次输入 " + model.title)
        let original = try Data(contentsOf: marked)
        guard bench.boots.failure == nil, let run = bench.result, run.warnings.isEmpty, run.samples.last?.exception == 0,
              run.uart1 == Data([index == 0 ? 0x10 : 0x16]),
              run.nor?.mode == .chip(model), run.nor?.bytes == 0,
              run.norImage == expected, original == expected, bench.media[part]?.bytes == expected,
              bench.media[part]?.origin == .boot, bench.media.hasReference(part),
              bench.media.changes(part, containing: model.maxAddress).isEmpty
        else { throw LabFailure(model.title + " 并接 EEPROM 冷启动错误") }
        print("UI_CHECK F401 SPI1 " + model.title + " 扇区边界与末地址保留")
    }
    // Leave the same blank working state as the standard check before its file round trip.
    bench.media = SmartLockStorage()
    bench.nor = .off
    bench.open(record: .boot)
    try await settle()
}

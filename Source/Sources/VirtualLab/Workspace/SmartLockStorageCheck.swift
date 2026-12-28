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
    var expected = Data(repeating: 0xff, count: 256)
    bench.media = SmartLockStorage()
    bench.media.markReference(.c02)
    func boot(_ action: SmartLockRecordLesson, code: UInt8?, writes: UInt32,
              protected: Bool = false) async throws {
        bench.open(record: action)
        try await settle()
        guard bench.recordLesson == action else { throw LabFailure("F401 练习切换失败") }
        bench.eeprom = protected ? .protectedC02 : .c02
        bench.duration = code == nil ? 1 : 40
        bench.cutEEPROMPower = code == nil
        bench.run(install)
        try await settle()
        guard let result = bench.result, result.warnings.isEmpty,
              result.samples.last?.exception == 0, result.eeprom?.writes == writes,
              result.eepromImage == expected, bench.media[.c02]?.bytes == expected,
              !bench.cutEEPROMPower else { throw LabFailure("F401 冷启动或工作副本异常") }
        let changes = (0..<64).filter { expected[$0] != 0xff }
        guard bench.media.hasReference(.c02), bench.media.changes(.c02, containing: 0) == changes else {
            throw LabFailure("F401 冷启动后对照地址异常")
        }
        if let code {
            guard result.uart1 == Data([code]), result.eepromCut == nil else {
                throw LabFailure("F401 状态字节异常")
            }
            print(String(format: "UI_CHECK F401 CPU · 0x%02X", code))
        } else {
            guard result.uart1.isEmpty, result.eepromCut == .pending else {
                throw LabFailure("F401 掉电窗口异常")
            }
            print("UI_CHECK F401 CPU · 写周期内掉电")
        }
    }
    expected[0x20] = 0xa5
    expected[0x21] = 0x5a
    try await boot(.boot, code: 0x10, writes: 1)
    try await boot(.store, code: nil, writes: 0)
    try await boot(.boot, code: 0x16, writes: 0)
    expected[0x28] = 0x42
    expected[0x29] = 0xbd
    try await boot(.store, code: 0x11, writes: 1)
    try await boot(.boot, code: 0x12, writes: 0)
    try await boot(.clear, code: 0x14, writes: 0, protected: true)
    expected = Data(repeating: 0xff, count: 256)
    try await boot(.clear, code: 0x13, writes: 2)
}

import Foundation

/// A successful synthetic exercise. No key values, card IDs or biometric data.
public enum PracticeOutcome: UInt8, CaseIterable, Sendable {
    case finger = 1, reader, keyboard, voice, inverted, stuck, silent

    public var title: String {
        switch self {
        case .finger: "指纹 · 三次按放"
        case .reader: "读卡 · 放卡与移卡"
        case .keyboard: "键盘 · 保持与释放"
        case .voice: "语音 · 正常反馈"
        case .inverted: "语音 · 反相反馈"
        case .stuck: "语音 · 持续忙超时"
        case .silent: "语音 · 无应答"
        }
    }

    public static func validated(_ run: SmartLockRun) throws -> Self? {
        guard let row = run.samples.last else { return nil }
        if run.manualTouches { try run.validateMG200(); return .finger }
        if let card = run.rfid, card.guided {
            try card.validateProbe(row, warnings: run.warnings)
            return .reader
        }
        if let keys = run.keypad, keys.practice != nil {
            try keys.validateProbe(row, warnings: run.warnings)
            return .keyboard
        }
        guard !run.voiceSteps.isEmpty, let mode = run.voice?.mode else { return nil }
        try run.validateVoice()
        switch mode {
        case .normal: return .voice
        case .inverted: return .inverted
        case .silent: return .silent
        case .stuck: return .stuck
        case .off: return nil
        }
    }
}

/// Compare only the category stored in a verified copy, never the exercise inputs.
public enum PracticeComparison: Equatable, Sendable {
    case noExercise, sameCategory, differentVoiceMode, differentModule

    public init(latest: PracticeOutcome?, verified: PracticeOutcome) {
        guard let latest else { self = .noExercise; return }
        if latest == verified { self = .sameCategory; return }
        self = latest.isVoice && verified.isVoice ? .differentVoiceMode : .differentModule
    }
}

private extension PracticeOutcome {
    var isVoice: Bool {
        switch self {
        case .voice, .inverted, .stuck, .silent: true
        case .finger, .reader, .keyboard: false
        }
    }
}

public struct PracticeEEPROM: Sendable, Equatable {
    public let outcome: PracticeOutcome
    public let large: Bool
    public var address: Int { large ? 0x140 : 0x40 }
    public var chip: String { large ? "AT24C04A" : "AT24C02" }
    public var bytes: Data {
        var data = Data(repeating: 0xff, count: large ? 512 : 256)
        data[address] = 0xd1
        data[address + 1] = outcome.rawValue
        return data
    }

    public init(_ outcome: PracticeOutcome, large: Bool) {
        self.outcome = outcome
        self.large = large
    }

    public init(bytes: Data) throws {
        let invalid = LabFailure("仅接受完整的分步练习副本，原有结果已保留。")
        guard bytes.count == 256 || bytes.count == 512 else { throw invalid }
        let big = bytes.count == 512
        guard let value = PracticeOutcome(rawValue: bytes[bytes.startIndex + (big ? 0x141 : 0x41)]) else { throw invalid }
        self.init(value, large: big)
        guard self.bytes == bytes else { throw invalid }
    }

    public static func load(_ url: URL) throws -> Self {
        let meta = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard meta.isRegularFile == true, meta.fileSize == 256 || meta.fileSize == 512 else {
            throw LabFailure("练习副本必须是 256 或 512 字节的普通文件。")
        }
        return try Self(bytes: Data(contentsOf: url))
    }

    public func save(_ url: URL) throws {
        try bytes.write(to: url, options: .withoutOverwriting)
    }

    /// Each call creates a new virtual CPU. The second boot must not modify a single byte.
    public func checkedBoot(_ install: RenodeInstallation, writing: Bool, seed: Data? = nil) throws -> Data {
        try Task.checkCancellation()
        guard let url = Board.asset("SmartLockPracticeEEPROM", "elf") else { throw LabFailure("缺少练习固件。") }
        let mode: SmartEEPROMMode = large ? .c04 : .c02
        let initial = writing ? Data(repeating: 0xff, count: bytes.count) : (seed ?? bytes)
        guard writing || initial == bytes else { throw LabFailure("练习镜像不匹配。") }
        let run = try SmartLockRun(install: install, image: SmartLockImage(url: url), milliseconds: 60,
            pulsePA0: false, eepromMode: mode, eepromSeed: initial, practiceWrite: writing ? outcome : nil)
        try Task.checkCancellation()
        guard let row = run.samples.last, let report = run.eeprom, let output = run.eepromImage,
              run.warnings.isEmpty, row.exception == 0, row.ram0 == (writing ? 0x5101 : 0x5102),
              row.ram4 == 0xd100 + UInt32(outcome.rawValue), row.ram18 == UInt32(address),
              report.reads == (writing ? 4 : 2), report.writes == (writing ? 1 : 0),
              output == bytes else {
            throw LabFailure("练习校验失败 · " + (run.eeprom?.summary ?? "缺少 EEPROM 采样") + " · " + hex(run.samples.last?.ram0 ?? 0))
        }
        return output
    }
}

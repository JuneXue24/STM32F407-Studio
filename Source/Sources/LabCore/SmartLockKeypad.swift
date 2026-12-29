import Foundation

public enum KeypadMode: String, CaseIterable, Sendable {
    case off, sweep, combo, absent, lesson
    public var probeDurationMS: Int { self == .lesson ? 900 : 160 }
    public var title: String {
        switch self {
        case .off: "未接入模型"
        case .sweep: "逐键按下和释放 · 1–9、*、0、#"
        case .combo: "7 和 9 同按 · 0x0801"
        case .absent: "设备断开 · NACK"
        case .lesson: "长按、退格、示例输入与复位恢复"
        }
    }
}

public struct KeypadPractice: Hashable, Sendable {
    public let title: String
    public let mask: UInt32
    public static let times = [10, 40, 80]
    public static let choices: [Self] = zip(
        ["1","2","3","4","5","6","7","8","9","*","0","#","7 + 9"],
        [8,16,256,4,32,512,1,128,2048,2,64,1024,0x0801] as [UInt32]
    ).map { Self(title: $0.0, mask: $0.1) }
}

public struct KeypadReport: Sendable {
    public let mode: KeypadMode
    public let reads, nacks, resets: UInt32

    public let practice: KeypadPractice?
    public let heldReads: UInt32?
    public var scenario: String { practice.map { "分步按键 · " + $0.title } ?? mode.title }

    public init(mode: KeypadMode, snapshot: Data, practice: KeypadPractice? = nil) throws {
        guard mode != .off, snapshot.count == (practice == nil ? 16 : 20) else { throw LabFailure("键盘记录长度或模式错误。") }
        let words = snapshot.withUnsafeBytes { bytes in
            (0..<(snapshot.count / 4)).map { UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self)) }
        }
        guard words[0] == (practice == nil ? 1 : 2), mode != .absent || words[1] == 0 else { throw LabFailure("键盘记录版本或应答状态错误。") }
        if practice != nil {
            guard mode == .sweep, words[4] <= words[1] else { throw LabFailure("分步按键计数异常。") }
        }
        self.practice = practice
        heldReads = practice == nil ? nil : words[4]
        self.mode = mode
        (reads, nacks, resets) = (words[1], words[2], words[3])
    }

    public var summary: String {
        "CY8CMBR3116 · " + scenario + " · 完整读取 \(reads) 次 · NACK \(nacks) 次 · XRES 拉低 \(resets) 次"
    }

    public func validateProbe(_ row: SmartLockSample, warnings: String) throws {
        if let practice {
            guard let heldReads, (69...71).contains(heldReads), reads == 130, nacks == 2, resets == 1,
                  row.exception == 0, row.ram0 == 0x3116, row.ram4 == practice.mask,
                  row.ram18 == 1, warnings.isEmpty else {
                throw LabFailure("分步按键校验失败 · " + summary + " · 按下读取 " + String(heldReads ?? 0))
            }
            return
        }
        // Independent expected BUTTON_STAT values in keypad order.
        let masks: [UInt32] = switch mode {
        case .lesson: [16,32,2,32,128,64,1024,0x0801]
        case .combo: [0x0801]
        default: [8,16,256,4,32,512,1,128,2048,2,64,1024]
        }
        let sequence = masks.reduce(UInt32(0)) { ($0 &* 31) &+ $1 }
        let ok: Bool
        switch mode {
        case .absent:
            ok = nacks == 3 && row.ram0 == 0xaf && row.ram4 == 0 && row.ram18 == 0
        case .lesson:
            ok = reads == 821 && nacks == 3 && resets == 2 && row.ram0 == 0x3117
                && row.ram4 == sequence && row.ram18 == masks.count
        case .combo, .sweep:
            ok = reads == 130 && nacks == 2 && row.ram0 == 0x3116
                && row.ram4 == sequence && row.ram18 == masks.count
        case .off:
            ok = false
        }
        guard ok, resets > 0, row.exception == 0, warnings.isEmpty else {
            throw LabFailure("键盘自检失败，请核对 I²C1 应答、按键顺序、释放次数与运行告警。")
        }
    }
}

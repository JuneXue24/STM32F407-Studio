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

public struct KeypadReport: Sendable {
    public let mode: KeypadMode
    public let reads, nacks, resets: UInt32

    public init(mode: KeypadMode, snapshot: Data) throws {
        guard mode != .off, snapshot.count == 16 else { throw LabFailure("键盘记录长度或模式错误。") }
        let words = snapshot.withUnsafeBytes { bytes in
            (0..<4).map { UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self)) }
        }
        guard words[0] == 1, mode != .absent || words[1] == 0 else { throw LabFailure("键盘记录版本或应答状态错误。") }
        self.mode = mode
        (reads, nacks, resets) = (words[1], words[2], words[3])
    }

    public var summary: String {
        "CY8CMBR3116 · " + mode.title + " · 完整读取 \(reads) 次 · NACK \(nacks) 次 · XRES 拉低 \(resets) 次"
    }

    public func validateProbe(_ row: SmartLockSample, warnings: String) throws {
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

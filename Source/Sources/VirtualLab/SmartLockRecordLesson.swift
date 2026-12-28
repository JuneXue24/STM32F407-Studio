import Foundation
import LabCore

/// Decode only the three bundled teaching programs. Never classify an external image by filename.
enum SmartLockRecordLesson: String, CaseIterable, Sendable {
    case boot = "检查开机标志"
    case store = "登记示例记录"
    case clear = "清除两项记录"

    var asset: String {
        switch self {
        case .boot: "SmartLockRecordBoot"
        case .store: "SmartLockRecordStore"
        case .clear: "SmartLockRecordClear"
        }
    }

    func summary(_ run: SmartLockRun) -> String {
        guard let mode = run.eeprom?.mode, mode.capacity != nil else { return "尚未接入可用的 EEPROM。" }
        if run.samples.contains(where: { (3...6).contains($0.exception) }) {
            return "处理器异常，未采用本次状态。"
        }
        if let cut = run.eepromCut, cut != .idle { return "掉电 · " + cut.summary }
        guard run.uart1.count == 1, let code = run.uart1.first else {
            return "未收到完整的教学状态字节，请核对时长与设备。"
        }
        let reason: String
        switch code {
        case 0x10: reason = "首次开机，已写入标志 A5 5A"
        case 0x11: reason = "已写入合成记录 42 BD"
        case 0x12: reason = "标志和记录均有效"
        case 0x13: reason = "标志和示例记录均已清空"
        case 0x14: reason = "写入被拦截，请检查写保护"
        case 0x15: reason = "两项内容不符合当前操作的前提，原数据保留"
        case 0x16: reason = "开机标志有效，示例记录尚空"
        default: reason = "未定义的教学状态"
        }
        return String(format: "USART1 · 0x%02X · ", code) + reason
    }
}

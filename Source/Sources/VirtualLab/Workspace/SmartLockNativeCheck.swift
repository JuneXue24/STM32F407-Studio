import Foundation
import LabCore

/// Synthetic, in-memory fixtures for application-only presentation models.
func checkSmartLockNativeModels() throws {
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

    let schedule = """
    mode,sequence,tick_5000hz,task,priority
    normal,1,0,Start,3
    normal,2,4,First,2
    normal,3,4,Second,1
    normal,4,5,IDLE,0
    silent,1,0,Start,3
    silent,2,740,IDLE,0
    """
    let data = Data(("\u{feff}" + schedule.replacingOccurrences(of: "\n", with: "\r\n")).utf8)
    guard case .schedule(let groups) = try SmartLockRTOSImport.decode(data),
          groups.map(\.mode) == ["normal", "silent"],
          groups[0].rows.map(\.tick) == [0, 4, 4, 5],
          groups[0].rows.map(\.task) == ["Start", "First", "Second", "IDLE"]
    else { throw LabFailure("调度场景或同刻切入顺序错误") }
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

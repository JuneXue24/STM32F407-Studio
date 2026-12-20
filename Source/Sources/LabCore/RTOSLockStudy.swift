import Foundation

/// LCK1 的行序号是发生顺序。同一 Tick 内的释放、抢占与 API 返回不能按时间重新排序。
public struct RTOSLockStudy: Sendable {
    static let wordCount = 8 + 24 * 8
    public enum Scenario: UInt32, CaseIterable, Sendable {
        case mutex = 1, binary, nested
        public var label: String {
            switch self {
            case .mutex: return "单把互斥锁"
            case .binary: return "二值信号量"
            case .nested: return "两把互斥锁"
            }
        }
    }
    public enum Step: UInt32, Sendable {
        case held = 1, competing, medium, releasing, returned, lastReturned, acquired
        public var label: String {
            switch self {
            case .held: return "Low 已取得资源"
            case .competing: return "High 请求资源"
            case .medium: return "Events 获得调度"
            case .releasing: return "Low 即将释放"
            case .returned: return "Low 首次释放返回"
            case .lastReturned: return "Low 末次释放返回"
            case .acquired: return "High 已取得资源"
            }
        }
    }
    public struct Event: Identifiable, Sendable {
        public let id: Int
        public let tick: UInt32
        public let scenario: Scenario
        public let step: Step
        public let effective, resource: UInt32
        public let owner, otherOwner: UInt32?
        public let available: Bool
    }
    public let low, medium, high, base, highPriority: UInt32
    public let events: [Event]

    init(_ words: [UInt32], tasks: [RTOSTask]) throws {
        let invalid = LabFailure("优先级对照记录与任务或资源不一致。")
        guard words.count == Self.wordCount else { throw invalid }
        if words[1] == 1 { throw RTOSCaptureError.switching }
        let actors = Set(words[3...5])
        guard words[0] == 0x314b434c, words[1] == 0, words[2] <= 24, actors.count == 3,
              actors.isSubset(of: Set(tasks.map(\.tcb))), words[6] < words[7],
              words[7] < 256 else { throw invalid }
        low = words[3]
        medium = words[4]
        high = words[5]
        base = words[6]
        highPriority = words[7]
        var rows: [Event] = []
        var resources: [Scenario: UInt32] = [:]
        var seen = Set<UInt32>()
        for index in 0..<Int(words[2]) {
            let i = 8 + 8 * index
            let tick = words[i], address = words[i+4], owner = words[i+5], second = words[i+6]
            guard let mode = Scenario(rawValue: words[i+1]), let step = Step(rawValue: words[i+2]),
                  DebugWatch.valid(address), words[i+3] < 256, words[i+7] <= 1,
                  owner == 0 || (mode != .binary && (owner == low || owner == high)),
                  second == 0 || (mode == .nested && second == low),
                  (resources[mode] ?? address) == address,
                  (rows.last?.scenario.rawValue ?? 1) <= mode.rawValue,
                  seen.insert(mode.rawValue * 10 + step.rawValue).inserted,
                  rows.last.map({ tick &- $0.tick <= UInt32.max / 2 }) ?? true else { throw invalid }
            resources[mode] = address
            rows.append(Event(id: index + 1, tick: tick, scenario: mode, step: step, effective: words[i+3],
                              resource: address, owner: owner == 0 ? nil : owner, otherOwner: second == 0 ? nil : second,
                              available: words[i+7] == 1))
        }
        events = rows
    }

    public func explanation(_ scenario: Scenario) -> String {
        let rows = events.filter { $0.scenario == scenario }
        guard let release = rows.first(where: { $0.step == .releasing }),
              let interference = rows.first(where: { $0.step == .medium }) else { return "等待完整对照记录。" }
        let order = interference.id < release.id ? "中优先级任务先运行" : "Low 先执行释放"
        var text = "Low 基础优先级 \(base)，释放前有效优先级 \(release.effective)。\(order)。"
        if scenario == .nested, let first = rows.first(where: { $0.step == .returned }),
           let last = rows.first(where: { $0.step == .lastReturned }) {
            text += "首次释放返回时为 \(first.effective)，末次释放返回时为 \(last.effective)。"
        }
        return text
    }

    public func csv() -> String {
        var lines = ["sequence,tick,scenario,step,low,medium,high,base,effective,resource,owner,second_owner,available"]
        for e in events {
            let sequence = [String(e.id), String(e.tick), e.scenario.label, e.step.label]
            let actors = [hex(low), hex(medium), hex(high), String(base), String(e.effective)]
            let locks = [hex(e.resource), e.owner.map(hex) ?? "", e.otherOwner.map(hex) ?? "", e.available ? "1" : "0"]
            lines.append((sequence + actors + locks).joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }
}

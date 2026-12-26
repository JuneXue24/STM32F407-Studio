import Foundation

public enum NV400Mode: String, CaseIterable, Sendable {
    case off, normal, inverted, stuck, silent

    public var title: String {
        switch self {
        case .off: "未接入模型"
        case .normal: "模拟播放 · 高忙低闲"
        case .inverted: "模拟播放 · 低忙高闲"
        case .stuck: "接收后持续忙 · PC4 高"
        case .silent: "无应答 · PC4 低"
        }
    }

    var platform: String {
        guard self != .off else { return "" }
        return """

        voice: Lab.XYDNV400F @ sysbus
            scenario: "\(rawValue)"
            Busy -> gpioPortC@4
        gpioPortC:
            5 -> voice@0

        """
    }
}

public struct NV400Report: Sendable {
    public enum Kind: UInt8, Sendable {
        case start, finish, rejected, silent

        var title: String {
            switch self {
            case .start: "开始模拟播放"
            case .finish: "模拟播放结束"
            case .rejected: "忙时拒绝"
            case .silent: "无应答"
            }
        }
    }

    public struct Event: Sendable {
        public let timeNS: Int64
        public let kind: Kind
        public let command: UInt8

        public var summary: String {
            String(format: "模型 · %.3f ms · 0x%02X · ", Double(timeNS)/1e6, command) + kind.title
        }
    }

    public let mode: NV400Mode
    public let events: [Event]
    public let high: Bool

    public init(mode: NV400Mode, snapshot: Data) throws {
        let invalid = LabFailure("NV400F 记录格式、时序或忙闲反馈异常。")
        let bytes = Array(snapshot)
        guard mode != .off, (3...10243).contains(bytes.count), (bytes.count - 3) % 10 == 0,
              bytes[0] == 1, bytes[1] <= 1, bytes[2] == 0 else { throw invalid }
        var history = [Event]()
        var active: Event?
        for i in stride(from: 3, to: bytes.count, by: 10) {
            let ns = bytes.withUnsafeBytes { Int64(littleEndian: $0.loadUnaligned(fromByteOffset: i, as: Int64.self)) }
            guard ns >= (history.last?.timeNS ?? 0), let kind = Kind(rawValue: bytes[i+8]) else { throw invalid }
            let event = Event(timeNS: ns, kind: kind, command: bytes[i+9])
            switch kind {
            case .start:
                guard active == nil, mode != .silent else { throw invalid }
                active = event
            case .finish:
                guard mode != .stuck, let start = active, start.command == event.command,
                      (79_999_000...80_001_000).contains(ns - start.timeNS) else { throw invalid }
                active = nil
            case .rejected:
                guard active != nil else { throw invalid }
            case .silent:
                guard mode == .silent else { throw invalid }
            }
            history.append(event)
        }
        high = bytes[1] == 1
        guard high == ((active != nil) != (mode == .inverted)) else { throw invalid }
        self.mode = mode
        events = history
    }

    public var summary: String {
        let starts = events.filter { $0.kind == .start }.count
        let finishes = events.filter { $0.kind == .finish }.count
        return "NV400F · " + mode.title + " · 启动 \(starts) 次 · 完成 \(finishes) 次 · 模型 PC4 \(high ? 1 : 0)"
    }
}

extension SmartLockRun {
    public func validateVoice() throws {
        let invalid = LabFailure("NV400F 自检失败，请核对 PC5 命令、PC4、超时和合成任务标记。")
        guard let voice, let row = samples.last, warnings.isEmpty, row.exception == 0,
              !pc4Injected, voice.high == row.pc4 else { throw invalid }
        let kinds: [NV400Report.Kind], commands: [UInt8], serial: String
        let code, levels, tasks: UInt32
        switch voice.mode {
        case .normal, .inverted:
            kinds = [.start, .rejected, .finish, .start, .finish]
            commands = [0x12, 0x80, 0x34]
            serial = "Start\nTask1\nTask2\n"
            (code, levels, tasks) = (0x400f, voice.mode == .inverted ? 5 : 2, 2)
        case .stuck:
            kinds = [.start, .rejected]
            commands = [0x12, 0x80]
            serial = "Start\nTimeout\n"
            (code, levels, tasks) = (0xe2, 2, 0)
        case .silent:
            kinds = [.silent]
            commands = [0x12]
            serial = "Start\nNoBusy\n"
            (code, levels, tasks) = (0xe1, 0, 0)
        case .off: throw invalid
        }
        guard voice.events.map(\.kind) == kinds,
              voice.events.filter({ $0.kind != .finish }).map(\.command) == commands,
              voiceCommands.map(\.command) == commands, uart1 == Data(serial.utf8),
              row.ram0 == code, row.ram4 == levels, row.ram18 == tasks else { throw invalid }
    }
}

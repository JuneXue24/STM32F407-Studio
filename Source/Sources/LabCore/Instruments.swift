import Foundation

public enum TraceOrigin: String, Sendable {
    case captured = "Captured · 实采"
    case reconstructed = "Reconstructed · 重建"
    case modeled = "Modeled · 模型"
    case unsupported = "Unsupported · 不支持"
}

public struct TraceSource: Hashable, Identifiable, Sendable {
    public let id: Int
    public let name: String
    public let origin: TraceOrigin

    public var isDigital: Bool { id < 128 }
    public var isAnalog: Bool { (128..<256).contains(id) }
    public var isBus: Bool { id >= 256 }

    private init(id: Int, name: String, origin: TraceOrigin) {
        self.id = id
        self.name = name
        self.origin = origin
    }

    public static func gpio(_ pin: Pin) -> Self {
        let id = Int((pin.gpioBase - 0x40020000) / 0x400) * 16 + pin.number
        return Self(id: id, name: pin.description, origin: .captured)
    }

    public static func analog(_ pin: Pin) -> Self {
        Self(id: gpio(pin).id + 128, name: "\(pin) · AO", origin: .modeled)
    }

    public static let pins = "ABCDEH".flatMap { port in
        (0..<16).compactMap { Pin("P\(port)\($0)").map(gpio) }
    }

    public static let buses = [
        "USART1 TX", "USART1 RX", "USART2 TX", "USART2 RX",
        "I²C1 · AT24C02", "SPI1 · W25Q64"
    ].enumerated().map { Self(id: 256 + $0.offset, name: $0.element, origin: .captured) }

    public func busLabel(_ value: Int32) -> String {
        let byte = value & 255
        if id == 260 {
            if value & 0x100 != 0 {
                return String(format: "0x%02X %@", byte >> 1, byte & 1 == 1 ? "R" : "W")
            }
            return String(format: "%@ 0x%02X", value & 0x200 != 0 ? "R" : "W", byte)
        }
        if id == 261 {
            if value & 0x400 != 0 {
                return String(format: "MOSI %02X  MISO %02X", (value >> 12) & 255, byte)
            }
            return value & 1 == 0 ? "CS ↓" : "CS ↑"
        }
        return String(format: "0x%02X", byte)
    }
}

extension TraceSource: Codable {
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(id)
    }

    public init(from decoder: Decoder) throws {
        let id = try decoder.singleValueContainer().decode(Int.self)
        if let source = (Self.pins + Self.buses).first(where: { $0.id == id }) { self = source }
        else if (128..<256).contains(id), let gpio = Self.pins.first(where: { $0.id == id - 128 }),
                let pin = Pin(gpio.name), LessonConfiguration.adc1Channel(for: pin) != nil {
            self = .analog(pin)
        } else { throw LabFailure("未知仪器通道。") }
    }
}

public enum TraceMode: Int, Codable, CaseIterable, Identifiable, Sendable {
    case auto, normal, single
    public var id: Self { self }
    public var label: String { ["Auto", "Normal", "Single"][rawValue] }
}

public enum TraceTrigger: Int, Codable, CaseIterable, Identifiable, Sendable {
    case off, rising, falling, either, voltage, pulse, logic, protocolByte
    public var id: Self { self }
    public var label: String { ["连续", "上升沿", "下降沿", "任意沿", "电压阈值", "最小高脉宽", "两路逻辑", "事务匹配"][rawValue] }
    public func supports(_ source: TraceSource) -> Bool {
        switch self {
        case .off: return true
        case .voltage: return source.isAnalog
        case .protocolByte: return source.isBus
        default: return source.isDigital
        }
    }
}

public struct TraceConfig: Codable, Sendable {
    public var sources: [TraceSource]
    public var mode: TraceMode = .auto
    public var trigger: TraceTrigger = .off
    public var primary: TraceSource?
    public var secondary: TraceSource?
    public var level = 1650
    public var windowNS: Int64 = 100_000_000
    public var pretrigger = 50
    public var bufferMiB = 32

    public init(sources: [TraceSource]) { self.sources = sources }

    func command() throws -> String {
        guard !sources.isEmpty, sources.count <= 16, Set(sources).count == sources.count,
              (10_000...50_000_000_000).contains(windowNS), (10...90).contains(pretrigger),
              [32, 64, 128].contains(bufferMiB) else { throw LabFailure("请选择 1–16 个唯一通道，并检查时基、前触发和缓冲设置。") }
        let trigger = self.trigger
        let primary = self.primary ?? sources[0]
        if trigger != .off {
            guard sources.contains(primary), trigger.supports(primary) else { throw LabFailure("触发源与触发条件不匹配。") }
        } else if mode != .auto {
            throw LabFailure("Normal 和 Single 需要设置触发条件。")
        }
        switch trigger {
        case .voltage:
            guard (0...3300).contains(level) else { throw LabFailure("电压阈值范围为 0–3300 mV。") }
        case .pulse:
            guard (1...2_000_000_000).contains(level) else { throw LabFailure("脉宽范围为 1–2,000,000,000 ns。") }
        case .logic:
            guard let secondary, secondary != primary, secondary.isDigital, sources.contains(secondary),
                  (0...3).contains(level) else { throw LabFailure("组合触发需要两根不同的数字探针及 0–3 的逻辑值。") }
        case .protocolByte:
            guard (0...255).contains(level) else { throw LabFailure("事务匹配值范围为 0–255。") }
        default: break
        }
        return [
            sources.map { String($0.id) }.joined(separator: ","),
            String(bufferMiB * 65_536), String(mode.rawValue), String(trigger.rawValue),
            String(primary.id), String(level), String(secondary?.id ?? 0), String(windowNS), String(pretrigger)
        ].joined(separator: ":")
    }
}

public enum TraceState: Int32, Sendable {
    case waiting = 1, triggered, complete
}

public struct TraceEvent: Sendable, Equatable {
    public let time: Int64
    public let source: Int
    public let value: Int32

    public init(time: Int64, source: Int, value: Int32) {
        self.time = time
        self.source = source
        self.value = value
    }
}

public struct TraceFrame: Sendable {
    public let state: TraceState
    public let start: Int64
    public let end: Int64
    public let trigger: Int64?
    public let overwritten: Int64
    public let availableFrom: Int64
    public let omitted: Int
    public let initial: [Int32]
    public let events: [TraceEvent]

    public init(state: TraceState, start: Int64, end: Int64, trigger: Int64?, overwritten: Int64,
                availableFrom: Int64, omitted: Int, initial: [Int32], events: [TraceEvent]) {
        self.state = state
        self.start = start
        self.end = end
        self.trigger = trigger
        self.overwritten = overwritten
        self.availableFrom = availableFrom
        self.omitted = omitted
        self.initial = initial
        self.events = events
    }

    public func series(_ source: TraceSource) -> TraceSeries {
        let origin = max(start, availableFrom)
        return TraceSeries(start: origin, end: end, initial: initial[source.id], events: events.filter { $0.source == source.id })
    }
}

public struct TraceSeries: Sendable {
    public let start: Int64
    public let end: Int64
    public let initial: Int32
    public let events: [TraceEvent]

    public init(start: Int64, end: Int64, initial: Int32, events: [TraceEvent]) {
        self.start = start
        self.end = end
        self.initial = initial
        self.events = events
    }

    public func value(at time: Int64) -> Int32? {
        guard time >= start, time <= end else { return nil }
        var low = 0
        var high = events.count
        while low < high {
            let middle = (low + high) / 2
            if events[middle].time <= time { low = middle + 1 } else { high = middle }
        }
        let value = low == 0 ? initial : events[low - 1].value
        return value == Int32.min ? nil : value
    }

    public func statistics(digital: Bool) -> TraceStatistics {
        var minValue = Double.infinity
        var maxValue = -Double.infinity
        var sum = 0.0
        var squares = 0.0
        var elapsed = 0.0
        var time = start
        var value = initial
        var rise: Int64?
        var fall: Int64?
        var lastHigh: Int64?
        var lastPeriod: Int64?
        func integrate(until end: Int64) {
            let duration = Double(end - time)
            guard value != Int32.min, duration > 0 else { return }
            let volts = digital ? Double(value) * 3.3 : Double(value) / 1000
            minValue = min(volts, minValue)
            maxValue = max(volts, maxValue)
            sum += volts * duration
            squares += volts * volts * duration
            elapsed += duration
        }
        for event in events {
            integrate(until: event.time)
            if digital, event.value == 1, value == 0 {
                if let rise, let fall, event.time > rise {
                    lastHigh = fall - rise
                    lastPeriod = event.time - rise
                }
                rise = event.time
                fall = nil
            } else if digital, value == 1, event.value == 0, let rise {
                fall = event.time
                if lastPeriod == nil { lastHigh = event.time - rise }
            }
            time = event.time
            value = event.value
        }
        integrate(until: end)
        return TraceStatistics(min: elapsed > 0 ? minValue : nil, max: elapsed > 0 ? maxValue : nil,
                               average: elapsed > 0 ? sum / elapsed : nil, rms: elapsed > 0 ? sqrt(squares / elapsed) : nil,
                               highNS: lastHigh, periodNS: digital ? lastPeriod : analogPeriodNS())
    }
}

public struct TraceStatistics: Sendable {
    public let min: Double?
    public let max: Double?
    public let average: Double?
    public let rms: Double?
    public let highNS: Int64?
    public let periodNS: Int64?
    public var peakToPeak: Double? { min.flatMap { minimum in max.map { $0 - minimum } } }
    public var frequency: Double? { periodNS.map { 1e9 / Double($0) } }
    public var duty: Double? { highNS.flatMap { width in periodNS.map { Double(width) / Double($0) } } }
}

struct TraceRecording {
    private let data: Data
    private static let channels = 264
    private static let eventStart = 56 + channels * 4
    let state: TraceState
    let start: Int64
    let end: Int64
    let trigger: Int64?
    let overwritten: Int64
    let availableFrom: Int64
    let omitted: Int
    let count: Int
    let initial: [Int32]

    init(url: URL) throws {
        let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        func i32(_ offset: Int) -> Int32 { bytes.word(offset) }
        func i64(_ offset: Int) -> Int64 { bytes.word(offset) }
        guard bytes.count >= Self.eventStart, i32(0) == 1,
              let state = TraceState(rawValue: i32(4)), (0...8_388_608).contains(i32(52)),
              bytes.count == Self.eventStart + Int(i32(52)) * 16 else {
            throw LabFailure("Renode 仪器批次格式无效。")
        }
        self.data = bytes
        self.state = state
        start = i64(8)
        end = i64(16)
        let mark = i64(24)
        trigger = mark >= 0 ? mark : nil
        overwritten = i64(32)
        availableFrom = i64(40)
        omitted = Int(i32(48))
        count = Int(i32(52))
        initial = (0..<Self.channels).map { i32(56 + $0 * 4) }
    }

    subscript(index: Int) -> TraceEvent {
        let offset = Self.eventStart + index * 16
        return TraceEvent(time: data.word(offset), source: Int(data.word(offset + 8) as Int32), value: data.word(offset + 12))
    }

    var frame: TraceFrame {
        TraceFrame(state: state, start: start, end: end, trigger: trigger, overwritten: overwritten,
                   availableFrom: availableFrom, omitted: omitted, initial: initial, events: (0..<count).map { self[$0] })
    }
}

private extension Data {
    func word<T: FixedWidthInteger>(_ offset: Int) -> T {
        withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: T.self)) }
    }
}

extension LabSession {
    public func armTrace(_ config: TraceConfig) throws {
        let settings = try config.command()
        try command("sysbus.trace Arm \"\(settings)\"")
    }

    public func stopTrace() throws { try command("sysbus.trace Stop") }

    public func rearmTrace() throws { try command("sysbus.trace Rearm") }

    public func traceFrame() throws -> TraceFrame? {
        try traceRecording(limit: 16_384)?.frame
    }

    /// 获取同批次无预览省略的完整原始 TraceFrame，供示波器 2.0 精确重算使用。
    public func fullTraceFrame() throws -> TraceFrame? {
        try traceRecording(limit: 0)?.frame
    }

    func traceRecording(limit: Int) throws -> TraceRecording? {
        let result = try tagged("sysbus.trace Snapshot \(limit)", "TRACE_")
        if result == "IDLE" || result == "BUSY" { return nil }
        guard result == "READY" else { throw LabFailure("Renode 未返回可读的仪器批次。") }
        return try TraceRecording(url: directory.appendingPathComponent("trace.bin"))
    }
}

// A deterministic pulse for the packaged UI check only. Never enters a live session.
extension TraceFrame {
    package static func displayTestPulse() -> TraceFrame {
        let pin = TraceSource.pins[0]
        return TraceFrame(state: .complete, start: 0, end: 1000, trigger: nil, overwritten: 0,
                          availableFrom: 0, omitted: 0, initial: Array(repeating: 0, count: 262),
                          events: [TraceEvent(time: 200, source: pin.id, value: 1),
                                   TraceEvent(time: 800, source: pin.id, value: 0)])
    }
}

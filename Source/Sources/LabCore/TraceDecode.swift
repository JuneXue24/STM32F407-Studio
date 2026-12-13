import Foundation

public struct BitSample: Sendable {
    public let time: Int64
    public let first: Int32
    public let second: Int32?
    public let bit: Int?
    public var label: String {
        if let second { return "\(first)/\(second)" }
        if bit == nil { return first == 0 ? "ACK" : "NACK" }
        return String(first)
    }
}

public struct TraceAnnotation: Identifiable, Sendable {
    public let time: Int64
    public let end: Int64
    public let text: String
    public let samples: [BitSample]
    public var id: String { "\(time)-\(end)-\(text)" }

    public init(time: Int64, end: Int64, text: String, samples: [BitSample] = []) {
        self.time = time
        self.end = end
        self.text = text
        self.samples = samples
    }
}

public enum TraceParity: String, Codable, CaseIterable, Identifiable, Sendable {
    case none = "无", even = "偶", odd = "奇"
    public var id: Self { self }
}

public enum TraceDecoder {
    public static func uart(_ signal: TraceSeries, baud: Int, bits: Int = 8, parity: TraceParity = .none,
                            stops: Int = 1) -> [TraceAnnotation] {
        guard (300...2_000_000).contains(baud), (5...8).contains(bits), (1...2).contains(stops) else { return [] }
        let bitNS = 1e9 / Double(baud)
        let parityBits = parity == .none ? 0 : 1
        let totalBits = 1 + bits + parityBits + stops
        var last = signal.initial
        var next = signal.start
        var annotations: [TraceAnnotation] = []
        for event in signal.events {
            defer { last = event.value }
            guard last == 1, event.value == 0, event.time >= next else { continue }
            func sample(_ bit: Int) -> Int32? {
                signal.value(at: event.time + Int64((Double(bit) + 0.5) * bitNS))
            }
            let end = event.time + Int64(Double(totalBits) * bitNS)
            guard end <= signal.end, sample(0) == 0 else { continue }
            var byte = 0
            for bit in 0..<bits where sample(bit + 1) == 1 { byte |= 1 << bit }
            let stopOK = (0..<stops).allSatisfy { sample(1 + bits + parityBits + $0) == 1 }
            let parityOK = parity == .none ||
                (byte.nonzeroBitCount + Int(sample(1 + bits) ?? 0)) % 2 == (parity == .even ? 0 : 1)
            let suffix = stopOK && parityOK ? "" : stopOK ? " · 校验错" : " · 帧错误"
            annotations.append(TraceAnnotation(time: event.time, end: end, text: String(format: "0x%02X", byte) + suffix))
            next = end - Int64(bitNS / 4)
        }
        return annotations
    }

    public static func i2c(_ frame: TraceFrame, scl: TraceSource, sda: TraceSource) -> [TraceAnnotation] {
        guard scl.isDigital, sda.isDigital, scl != sda else { return [] }
        var clock = frame.initial[scl.id]
        var data = frame.initial[sda.id]
        var active = false
        var address = false
        var start: Int64 = 0
        var samples = [BitSample]()
        var bits = 0
        var value = 0
        var annotations: [TraceAnnotation] = []
        for event in frame.events {
            if event.source == sda.id {
                let previous = data
                data = event.value
                if clock == 1, previous == 1, data == 0 {
                    let name = active ? "Repeated START" : "START"
                    annotations.append(TraceAnnotation(time: event.time, end: event.time, text: name))
                    active = true
                    address = true
                    bits = 0
                    value = 0
                } else if active, clock == 1, previous == 0, data == 1 {
                    annotations.append(TraceAnnotation(time: event.time, end: event.time, text: "STOP"))
                    active = false
                }
            } else if event.source == scl.id {
                defer { clock = event.value }
                guard clock == 0, event.value == 1, active else { continue }
                guard data == 0 || data == 1 else { active = false; continue }
                if bits == 0 { start = event.time; samples.removeAll(keepingCapacity: true) }
                samples.append(BitSample(time: event.time, first: data, second: nil, bit: bits == 8 ? nil : 7 - bits))
                if bits == 8 {
                    let byte = address
                        ? String(format: "0x%02X %@", value >> 1, value & 1 == 1 ? "R" : "W")
                        : String(format: "0x%02X", value)
                    annotations.append(TraceAnnotation(time: start, end: event.time, text: byte + (data == 0 ? " ACK" : " NACK"), samples: samples))
                    address = false
                    bits = 0
                    value = 0
                } else {
                    bits += 1
                    value = (value << 1) | Int(data)
                }
            }
        }
        return annotations
    }

    public static func spi(_ frame: TraceFrame, sck: TraceSource, mosi: TraceSource, miso: TraceSource,
                           cs: TraceSource, mode: Int, msbFirst: Bool, activeHigh: Bool) -> [TraceAnnotation] {
        let channels = [sck, mosi, miso, cs]
        guard Set(channels).count == 4, channels.allSatisfy(\.isDigital), (0...3).contains(mode) else { return [] }
        let select: Int32 = activeHigh ? 1 : 0
        let idle: Int32 = mode & 2 == 0 ? 0 : 1
        let sample: Int32 = mode & 1 == 0 ? 1 - idle : idle
        var clock = frame.initial[sck.id]
        var tx = frame.initial[mosi.id]
        var rx = frame.initial[miso.id]
        var selected = frame.initial[cs.id] == select
        var samples = [BitSample]()
        var bits = 0
        var wordOut = 0
        var wordIn = 0
        var start: Int64 = 0
        var annotations: [TraceAnnotation] = []
        for event in frame.events {
            switch event.source {
            case cs.id:
                selected = event.value == select
                bits = 0
            case mosi.id: tx = event.value
            case miso.id: rx = event.value
            case sck.id:
                defer { clock = event.value }
                guard selected, clock == 1 - sample, event.value == sample else { continue }
                // Discard the rest of a partial transfer instead of shifting later bits into it.
                guard (tx == 0 || tx == 1), (rx == 0 || rx == 1) else { selected = false; continue }
                if bits == 0 {
                    samples.removeAll(keepingCapacity: true)
                    wordOut = 0
                    wordIn = 0
                    start = event.time
                }
                let shift = msbFirst ? 7 - bits : bits
                samples.append(BitSample(time: event.time, first: tx, second: rx, bit: shift))
                wordOut |= Int(tx) << shift
                wordIn |= Int(rx) << shift
                bits += 1
                if bits == 8 {
                    let label = String(format: "MOSI %02X  MISO %02X", wordOut, wordIn)
                    annotations.append(TraceAnnotation(time: start, end: event.time, text: label, samples: samples))
                    bits = 0
                }
            default: break
            }
        }
        return annotations
    }
}

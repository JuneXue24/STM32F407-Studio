import Foundation

public struct BitSample: Sendable, Equatable {
    public let time: Int64
    public let first: Int32
    public let second: Int32?
    public let bit: Int?
    public var label: String {
        if let second { return "\(first)/\(second)" }
        if bit == nil { return first == 0 ? "ACK" : "NACK" }
        return String(first)
    }

    public init(time: Int64, first: Int32, second: Int32?, bit: Int?) {
        self.time = time
        self.first = first
        self.second = second
        self.bit = bit
    }
}

/// 逐条解码来源标识：区分基于线级数字边沿的逐位解码，与基于外设/总线模型事务的解码。
public enum TraceDecodeProvenance: String, Codable, Equatable, Sendable {
    case lineSignal = "线级信号"
    case modelTransaction = "模型事务"

    public var shortBadge: String {
        switch self {
        case .lineSignal: return "线级"
        case .modelTransaction: return "模型"
        }
    }
}

/// 协议校验与物理层证据状态：证据不足时绝不宣称已验证。
public enum TraceEvidenceStatus: Equatable, Sendable {
    case verified
    case failed(String)
    case insufficientEvidence(String)

    public var isVerified: Bool {
        if case .verified = self { return true }
        return false
    }

    public var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }

    public var isInsufficientEvidence: Bool {
        if case .insufficientEvidence = self { return true }
        return false
    }

    public var label: String {
        switch self {
        case .verified: return "已验证"
        case .failed(let reason): return "失败(\(reason))"
        case .insufficientEvidence(let reason): return "证据不足(\(reason))"
        }
    }
}

/// 协议帧的校验与物理层验证摘要（严格区分已验证、失败与证据不足）。
public struct TraceVerificationSummary: Equatable, Sendable {
    public let crc: TraceEvidenceStatus
    public let bitStuffing: TraceEvidenceStatus
    public let physicalTiming: TraceEvidenceStatus

    public init(crc: TraceEvidenceStatus, bitStuffing: TraceEvidenceStatus, physicalTiming: TraceEvidenceStatus) {
        self.crc = crc
        self.bitStuffing = bitStuffing
        self.physicalTiming = physicalTiming
    }

    public var hasFailure: Bool {
        crc.isFailed || bitStuffing.isFailed || physicalTiming.isFailed
    }

    public var detailText: String {
        "CRC:\(crc.label) · 位填充:\(bitStuffing.label) · 物理时序:\(physicalTiming.label)"
    }
}

public struct TraceAnnotation: Identifiable, Sendable {
    public let time: Int64
    public let end: Int64
    public let text: String
    public let samples: [BitSample]
    public let provenance: TraceDecodeProvenance
    public let verification: TraceVerificationSummary?
    public let detail: String?
    public var id: String { "\(time)-\(end)-\(provenance.rawValue)-\(text)" }

    public init(time: Int64, end: Int64, text: String, samples: [BitSample] = [],
                provenance: TraceDecodeProvenance = .lineSignal,
                verification: TraceVerificationSummary? = nil,
                detail: String? = nil) {
        self.time = time
        self.end = end
        self.text = text
        self.samples = samples
        self.provenance = provenance
        self.verification = verification
        self.detail = detail
    }
}

public enum TraceParity: String, Codable, CaseIterable, Identifiable, Sendable {
    case none = "无", even = "偶", odd = "奇"
    public var id: Self { self }
}

// MARK: - 通用带时间戳字节输入

public struct TimedTraceByte: Equatable, Sendable {
    public let startNS: Int64
    public let endNS: Int64
    public let value: UInt8
    public let framingError: Bool
    public let parityError: Bool

    public init(startNS: Int64, endNS: Int64, value: UInt8, framingError: Bool = false, parityError: Bool = false) {
        self.startNS = startNS
        self.endNS = endNS
        self.value = value
        self.framingError = framingError
        self.parityError = parityError
    }
}

// MARK: - CAN 解码类型

public enum CANFrameFormat: String, Codable, Equatable, Sendable {
    case standardData = "STD DATA"
    case standardRemote = "STD RTR"
    case extendedData = "EXT DATA"
    case extendedRemote = "EXT RTR"

    public var isExtended: Bool { self == .extendedData || self == .extendedRemote }
    public var isRemote: Bool { self == .standardRemote || self == .extendedRemote }
}

public struct CANTransactionInput: Equatable, Sendable {
    public let startNS: Int64
    public let endNS: Int64
    public let identifier: UInt32
    public let isExtended: Bool
    public let isRemote: Bool
    public let dlc: Int
    public let payload: [UInt8]
    public let isTruncated: Bool

    public init(startNS: Int64, endNS: Int64, identifier: UInt32, isExtended: Bool = false,
                isRemote: Bool = false, dlc: Int, payload: [UInt8], isTruncated: Bool = false) {
        self.startNS = startNS
        self.endNS = endNS
        self.identifier = identifier
        self.isExtended = isExtended
        self.isRemote = isRemote
        self.dlc = dlc
        self.payload = payload
        self.isTruncated = isTruncated
    }
}

public struct DecodedCANFrame: Equatable, Sendable {
    public let startNS: Int64
    public let endNS: Int64
    public let identifier: UInt32
    public let format: CANFrameFormat
    public let dlc: Int
    public let payload: [UInt8]
    public let receivedCRC: UInt16?
    public let computedCRC: UInt16?
    public let acknowledged: Bool?
    public let isTruncated: Bool
    public let provenance: TraceDecodeProvenance
    public let verification: TraceVerificationSummary
    public let samples: [BitSample]

    public var idHex: String {
        format.isExtended ? String(format: "0x%08X", identifier) : String(format: "0x%03X", identifier)
    }

    public var payloadHex: String {
        payload.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    public var annotation: TraceAnnotation {
        var parts = ["[\(provenance.shortBadge)]", "CAN", format.rawValue, idHex, "DLC=\(dlc)"]
        if !payload.isEmpty { parts.append(payloadHex) }
        if isTruncated {
            parts.append("· 截断帧")
        } else if verification.bitStuffing.isFailed {
            parts.append("· 位填充错")
        } else if verification.crc.isFailed {
            parts.append("· CRC错")
        } else if verification.crc.isVerified {
            parts.append("· CRC✓")
        } else {
            parts.append("· 未验CRC/填充/时序")
        }
        return TraceAnnotation(
            time: startNS,
            end: endNS,
            text: parts.joined(separator: " "),
            samples: samples,
            provenance: provenance,
            verification: verification,
            detail: verification.detailText
        )
    }
}

// MARK: - Modbus RTU 解码类型

public struct DecodedModbusRTUFrame: Equatable, Sendable {
    public let startNS: Int64
    public let endNS: Int64
    public let stationAddress: UInt8
    public let functionCode: UInt8
    public let isException: Bool
    public let baseFunctionCode: UInt8
    public let exceptionCode: UInt8?
    public let exceptionDescription: String?
    public let data: [UInt8]
    public let rawBytes: [UInt8]
    public let receivedCRC: UInt16?
    public let computedCRC: UInt16?
    public let isTruncated: Bool
    public let hasLineFramingError: Bool
    public let provenance: TraceDecodeProvenance
    public let verification: TraceVerificationSummary

    public var dataHex: String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    public var annotation: TraceAnnotation {
        var parts = [
            "[\(provenance.shortBadge)]",
            "Modbus RTU",
            String(format: "站%u", stationAddress),
            String(format: "FC=0x%02X", functionCode)
        ]
        if isException {
            if let code = exceptionCode {
                parts.append(String(format: "异常(0x%02X %@)", code, exceptionDescription ?? "未知异常"))
            } else {
                parts.append("异常(缺码)")
            }
        } else if !data.isEmpty {
            parts.append(dataHex)
        }
        if isTruncated {
            parts.append("· 截断帧")
        } else if hasLineFramingError {
            parts.append("· UART帧/校验错")
        } else if verification.crc.isFailed {
            parts.append("· CRC错")
        } else if verification.crc.isVerified {
            parts.append("· CRC✓")
        } else {
            parts.append("· 未验CRC")
        }
        return TraceAnnotation(
            time: startNS,
            end: endNS,
            text: parts.joined(separator: " "),
            provenance: provenance,
            verification: verification,
            detail: verification.detailText
        )
    }
}

// MARK: - Modbus TCP 解码类型

public struct DecodedModbusTCPFrame: Equatable, Sendable {
    public let startNS: Int64
    public let endNS: Int64
    public let transactionID: UInt16
    public let protocolID: UInt16
    public let declaredLength: UInt16
    public let unitID: UInt8
    public let functionCode: UInt8?
    public let isException: Bool
    public let baseFunctionCode: UInt8?
    public let exceptionCode: UInt8?
    public let exceptionDescription: String?
    public let data: [UInt8]
    public let rawBytes: [UInt8]
    public let isTruncated: Bool
    public let headerError: String?
    public let provenance: TraceDecodeProvenance
    public let verification: TraceVerificationSummary

    public var dataHex: String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    public var annotation: TraceAnnotation {
        var parts = [
            "[\(provenance.shortBadge)]",
            "Modbus TCP",
            String(format: "TID=0x%04X", transactionID),
            String(format: "UID=%u", unitID),
            "LEN=\(declaredLength)"
        ]
        if let fc = functionCode {
            parts.append(String(format: "FC=0x%02X", fc))
        }
        if isException {
            if let code = exceptionCode {
                parts.append(String(format: "异常(0x%02X %@)", code, exceptionDescription ?? "未知异常"))
            } else {
                parts.append("异常(缺码)")
            }
        } else if !data.isEmpty {
            parts.append(dataHex)
        }
        if isTruncated {
            parts.append("· 截断帧")
        } else if let headerError {
            parts.append("· \(headerError)")
        }
        return TraceAnnotation(
            time: startNS,
            end: endNS,
            text: parts.joined(separator: " "),
            provenance: provenance,
            verification: verification,
            detail: verification.detailText
        )
    }
}

// MARK: - I²S 解码类型

public enum I2SChannel: String, Codable, Equatable, Sendable {
    case left = "L"
    case right = "R"

    public var toggled: I2SChannel { self == .left ? .right : .left }
}

public struct I2SDecodeConfig: Codable, Equatable, Sendable {
    public var wordBits: Int
    /// true = Philips 标准（WS 跳变后延迟 1 个 BCK 采样 MSB）；false = 左对齐（WS 跳变后首个 BCK 即采样 MSB）。
    public var philipsDelay: Bool
    /// true = 标准极性（WS=0 为左声道，WS=1 为右声道）；false = 声道极性互换（WS=0 为右，WS=1 为左）。
    public var leftChannelWhenWSLow: Bool
    /// true = BCK 上升沿采样 SD（标准 I²S）。
    public var sampleOnRisingEdge: Bool

    public init(wordBits: Int = 16, philipsDelay: Bool = true,
                leftChannelWhenWSLow: Bool = true, sampleOnRisingEdge: Bool = true) {
        self.wordBits = wordBits
        self.philipsDelay = philipsDelay
        self.leftChannelWhenWSLow = leftChannelWhenWSLow
        self.sampleOnRisingEdge = sampleOnRisingEdge
    }

    public func channel(forWSLevel wsLevel: Int32) -> I2SChannel {
        let isLow = (wsLevel == 0)
        if leftChannelWhenWSLow {
            return isLow ? .left : .right
        }
        return isLow ? .right : .left
    }
}

public struct I2STransactionInput: Equatable, Sendable {
    public let startNS: Int64
    public let endNS: Int64
    public let channel: I2SChannel
    public let signedValue: Int32
    public let wordBits: Int
    public let isTruncated: Bool

    public init(startNS: Int64, endNS: Int64, channel: I2SChannel, signedValue: Int32,
                wordBits: Int = 16, isTruncated: Bool = false) {
        self.startNS = startNS
        self.endNS = endNS
        self.channel = channel
        self.signedValue = signedValue
        self.wordBits = wordBits
        self.isTruncated = isTruncated
    }
}

public struct DecodedI2SSample: Equatable, Sendable {
    public let startNS: Int64
    public let endNS: Int64
    public let channel: I2SChannel
    public let rawWSLevel: Int32?
    public let signedValue: Int32
    public let rawBits: UInt32
    public let capturedBits: Int
    public let expectedBits: Int
    public let isTruncated: Bool
    public let provenance: TraceDecodeProvenance
    public let verification: TraceVerificationSummary
    public let samples: [BitSample]

    public var annotation: TraceAnnotation {
        let hexDigits = max(2, (expectedBits + 3) / 4)
        let hexText = String(format: "0x%0*X", hexDigits, rawBits)
        var parts = [
            "[\(provenance.shortBadge)]",
            "I²S",
            channel.rawValue,
            "\(signedValue)",
            "(\(hexText))"
        ]
        if isTruncated {
            parts.append("· 截断(\(capturedBits)/\(expectedBits)b)")
        }
        return TraceAnnotation(
            time: startNS,
            end: endNS,
            text: parts.joined(separator: " "),
            samples: samples,
            provenance: provenance,
            verification: verification,
            detail: verification.detailText
        )
    }
}

// MARK: - 协议解码器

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
            annotations.append(TraceAnnotation(time: event.time, end: end, text: String(format: "0x%02X", byte) + suffix, provenance: .lineSignal))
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
                    annotations.append(TraceAnnotation(time: event.time, end: event.time, text: name, provenance: .lineSignal))
                    active = true
                    address = true
                    bits = 0
                    value = 0
                } else if active, clock == 1, previous == 0, data == 1 {
                    annotations.append(TraceAnnotation(time: event.time, end: event.time, text: "STOP", provenance: .lineSignal))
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
                    annotations.append(TraceAnnotation(time: start, end: event.time, text: byte + (data == 0 ? " ACK" : " NACK"), samples: samples, provenance: .lineSignal))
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
                    annotations.append(TraceAnnotation(time: start, end: event.time, text: label, samples: samples, provenance: .lineSignal))
                    bits = 0
                }
            default: break
            }
        }
        return annotations
    }

    // MARK: - CAN CRC-15 与线级/模型解码

    /// 计算 CAN 2.0 CRC-15（多项式 0x4599，MSB 先行，输入为 SOF 至数据场末尾的未填充原始位）。
    public static func canCRC15(_ unstuffedBits: [Int]) -> UInt16 {
        var crc: UInt16 = 0
        for bit in unstuffedBits {
            let msb = Int((crc >> 14) & 1)
            crc = (crc << 1) & 0x7FFF
            if (bit ^ msb) != 0 {
                crc ^= 0x4599
            }
        }
        return crc & 0x7FFF
    }

    /// 从单线 CAN 数字波形（TX 或 RX，空闲隐性 1，SOF 显性 0）逐位解码 CAN 2.0A/2.0B 帧。
    /// 仅在采集到完整未截断线级位流时验证位填充与 CRC-15；数字单线不宣称验证差分物理层时序。
    public static func canFromLine(_ signal: TraceSeries, bitrate: Int) -> [DecodedCANFrame] {
        guard (10_000...1_000_000).contains(bitrate) else { return [] }
        let bitNS = 1e9 / Double(bitrate)
        var last = signal.initial
        var nextAllowed = signal.start
        var results: [DecodedCANFrame] = []

        for event in signal.events {
            defer { last = event.value }
            guard last == 1, event.value == 0, event.time >= nextAllowed else { continue }
            let startNS = event.time

            // 采样并执行 CAN 位反填充状态机
            var rawBitIndex = 0
            var runValue: Int32 = -1
            var runLength = 0
            var stuffErrorReason: String?
            var bitSamples: [BitSample] = []
            var lastSampleTime = startNS

            func readRawBit() -> (bit: Int32, time: Int64)? {
                let sampleTime = startNS + Int64((Double(rawBitIndex) + 0.5) * bitNS)
                guard sampleTime <= signal.end, let value = signal.value(at: sampleTime), value == 0 || value == 1 else {
                    return nil
                }
                rawBitIndex += 1
                lastSampleTime = sampleTime
                return (value, sampleTime)
            }

            func readDestuffedBit(recordSample: Bool = true) -> Int? {
                if runLength == 5 {
                    guard let stuff = readRawBit() else { return nil }
                    if stuff.bit == runValue {
                        stuffErrorReason = "连续 6 位相同电平（第 \(rawBitIndex) 位）"
                    }
                    runValue = stuff.bit
                    runLength = 1
                }
                guard let next = readRawBit() else { return nil }
                if next.bit == runValue {
                    runLength += 1
                } else {
                    runValue = next.bit
                    runLength = 1
                }
                if recordSample {
                    bitSamples.append(BitSample(time: next.time, first: next.bit, second: nil, bit: bitSamples.count))
                }
                return Int(next.bit)
            }

            func readBits(_ count: Int, into rawOut: inout [Int]) -> UInt32? {
                var acc: UInt32 = 0
                for _ in 0..<count {
                    guard let b = readDestuffedBit() else { return nil }
                    rawOut.append(b)
                    acc = (acc << 1) | UInt32(b)
                }
                return acc
            }

            func makeTruncated(id: UInt32, format: CANFrameFormat, dlc: Int, payload: [UInt8]) -> DecodedCANFrame {
                let endNS = max(startNS, min(signal.end, lastSampleTime + Int64(0.5 * bitNS)))
                let verification = TraceVerificationSummary(
                    crc: .insufficientEvidence("帧被截断，缺少完整 CRC-15 字段"),
                    bitStuffing: stuffErrorReason.map { .failed($0) } ?? .insufficientEvidence("帧被截断，无法验证全帧位填充"),
                    physicalTiming: .insufficientEvidence("逻辑电平采集未包含差分物理层时序证据")
                )
                return DecodedCANFrame(
                    startNS: startNS, endNS: endNS, identifier: id, format: format, dlc: dlc,
                    payload: payload, receivedCRC: nil, computedCRC: nil, acknowledged: nil,
                    isTruncated: true, provenance: .lineSignal, verification: verification, samples: bitSamples
                )
            }

            var crcInputBits: [Int] = []
            guard let sof = readDestuffedBit(), sof == 0 else { continue }
            crcInputBits.append(sof)

            guard let baseID = readBits(11, into: &crcInputBits),
                  let rtrOrSrr = readBits(1, into: &crcInputBits),
                  let ide = readBits(1, into: &crcInputBits) else {
                results.append(makeTruncated(id: 0, format: .standardData, dlc: 0, payload: []))
                nextAllowed = signal.end + 1
                continue
            }

            let identifier: UInt32
            let isExtended = (ide == 1)
            let isRemote: Bool
            if isExtended {
                guard let extID = readBits(18, into: &crcInputBits),
                      let rtr = readBits(1, into: &crcInputBits),
                      readBits(2, into: &crcInputBits) != nil else {
                    results.append(makeTruncated(id: baseID, format: .extendedData, dlc: 0, payload: []))
                    nextAllowed = signal.end + 1
                    continue
                }
                identifier = (baseID << 18) | extID
                isRemote = (rtr == 1)
            } else {
                guard readBits(1, into: &crcInputBits) != nil else {
                    let fmt: CANFrameFormat = rtrOrSrr == 1 ? .standardRemote : .standardData
                    results.append(makeTruncated(id: baseID, format: fmt, dlc: 0, payload: []))
                    nextAllowed = signal.end + 1
                    continue
                }
                identifier = baseID
                isRemote = (rtrOrSrr == 1)
            }

            let format: CANFrameFormat = isExtended
                ? (isRemote ? .extendedRemote : .extendedData)
                : (isRemote ? .standardRemote : .standardData)

            guard let dlcVal = readBits(4, into: &crcInputBits) else {
                results.append(makeTruncated(id: identifier, format: format, dlc: 0, payload: []))
                nextAllowed = signal.end + 1
                continue
            }
            let dlc = Int(dlcVal)
            let expectedDataBytes = isRemote ? 0 : min(dlc, 8)
            var payload: [UInt8] = []
            var truncated = false
            for _ in 0..<expectedDataBytes {
                if let byteVal = readBits(8, into: &crcInputBits) {
                    payload.append(UInt8(byteVal & 0xFF))
                } else {
                    truncated = true
                    break
                }
            }
            if truncated {
                results.append(makeTruncated(id: identifier, format: format, dlc: dlc, payload: payload))
                nextAllowed = signal.end + 1
                continue
            }

            var crcBitsDummy: [Int] = []
            guard let receivedCRCVal = readBits(15, into: &crcBitsDummy) else {
                results.append(makeTruncated(id: identifier, format: format, dlc: dlc, payload: payload))
                nextAllowed = signal.end + 1
                continue
            }
            let receivedCRC = UInt16(receivedCRCVal & 0x7FFF)
            let computedCRC = canCRC15(crcInputBits)

            // CRC 定界符、ACK 槽、ACK 定界符与 EOF 不参与位填充
            guard let crcDelim = readRawBit(),
                  let ackSlot = readRawBit(),
                  let ackDelim = readRawBit() else {
                results.append(makeTruncated(id: identifier, format: format, dlc: dlc, payload: payload))
                nextAllowed = signal.end + 1
                continue
            }
            var eofComplete = true
            for _ in 0..<7 {
                if readRawBit() == nil {
                    eofComplete = false
                    break
                }
            }
            let frameEndNS = min(signal.end, startNS + Int64(Double(rawBitIndex) * bitNS))
            let crcStatus: TraceEvidenceStatus
            if let stuffErr = stuffErrorReason {
                crcStatus = .failed("因位填充错误导致 CRC 不可信(\(stuffErr))")
            } else if crcDelim.bit != 1 || ackDelim.bit != 1 {
                crcStatus = .failed("CRC/ACK 定界符非隐性位")
            } else if receivedCRC == computedCRC {
                crcStatus = .verified
            } else {
                crcStatus = .failed(String(format: "期望 0x%04X 实得 0x%04X", computedCRC, receivedCRC))
            }
            let stuffStatus: TraceEvidenceStatus = stuffErrorReason.map { .failed($0) } ?? .verified
            let timingStatus: TraceEvidenceStatus = .insufficientEvidence("单线数字边沿未包含差分电压与采样点物理时序证据")

            results.append(DecodedCANFrame(
                startNS: startNS,
                endNS: frameEndNS,
                identifier: identifier,
                format: format,
                dlc: dlc,
                payload: payload,
                receivedCRC: receivedCRC,
                computedCRC: computedCRC,
                acknowledged: ackSlot.bit == 0,
                isTruncated: !eofComplete,
                provenance: .lineSignal,
                verification: TraceVerificationSummary(crc: crcStatus, bitStuffing: stuffStatus, physicalTiming: timingStatus),
                samples: bitSamples
            ))
            nextAllowed = max(startNS + Int64(bitNS), frameEndNS - Int64(bitNS * 0.25))
        }
        return results
    }

    /// 从外设/总线模型事务记录解码 CAN 帧：明确标注“模型事务”，且绝不宣称验证 CRC、位填充或物理层时序。
    public static func canFromTransactions(_ transactions: [CANTransactionInput]) -> [DecodedCANFrame] {
        transactions.map { tx in
            let format: CANFrameFormat = tx.isExtended
                ? (tx.isRemote ? .extendedRemote : .extendedData)
                : (tx.isRemote ? .standardRemote : .standardData)
            let expectedLen = tx.isRemote ? 0 : min(max(0, tx.dlc), 8)
            let truncated = tx.isTruncated || tx.payload.count < expectedLen
            let verification = TraceVerificationSummary(
                crc: .insufficientEvidence("模型事务不包含线级 CRC-15 字段"),
                bitStuffing: .insufficientEvidence("模型事务不包含线级位流，无法验证位填充"),
                physicalTiming: .insufficientEvidence("模型事务不包含总线物理层时序")
            )
            return DecodedCANFrame(
                startNS: tx.startNS,
                endNS: max(tx.startNS, tx.endNS),
                identifier: tx.identifier,
                format: format,
                dlc: tx.dlc,
                payload: tx.payload,
                receivedCRC: nil,
                computedCRC: nil,
                acknowledged: nil,
                isTruncated: truncated,
                provenance: .modelTransaction,
                verification: verification,
                samples: []
            )
        }
    }

    // MARK: - Modbus 异常描述

    public static func modbusExceptionDescription(_ code: UInt8) -> String {
        switch code {
        case 0x01: return "非法功能"
        case 0x02: return "非法数据地址"
        case 0x03: return "非法数据值"
        case 0x04: return "从站设备故障"
        case 0x05: return "确认"
        case 0x06: return "从站忙"
        case 0x08: return "存储奇偶错"
        case 0x0A: return "网关路径不可用"
        case 0x0B: return "网关目标无响应"
        default: return String(format: "保留异常 0x%02X", code)
        }
    }

    // MARK: - Modbus RTU 解码（线级 UART 与模型事务）

    /// 从 UART 数字线波形按 3.5 字符静默间隔切分并解码 Modbus RTU 帧（标注为“线级信号”）。
    public static func modbusRTUFromUART(_ signal: TraceSeries, baud: Int, bits: Int = 8,
                                         parity: TraceParity = .none, stops: Int = 1,
                                         interFrameGapChars: Double = 3.5) -> [DecodedModbusRTUFrame] {
        guard (300...2_000_000).contains(baud), bits == 8, (1...2).contains(stops) else { return [] }
        let bitNS = 1e9 / Double(baud)
        let parityBits = parity == .none ? 0 : 1
        let totalBits = 1 + bits + parityBits + stops
        let charNS = Double(totalBits) * bitNS
        let gapNS = max(1, Int64(interFrameGapChars * charNS))

        var last = signal.initial
        var next = signal.start
        var timedBytes: [TimedTraceByte] = []
        for event in signal.events {
            defer { last = event.value }
            guard last == 1, event.value == 0, event.time >= next else { continue }
            func sample(_ bit: Int) -> Int32? {
                signal.value(at: event.time + Int64((Double(bit) + 0.5) * bitNS))
            }
            let end = event.time + Int64(charNS)
            guard end <= signal.end, sample(0) == 0 else { continue }
            var byte: UInt8 = 0
            for bit in 0..<bits where sample(bit + 1) == 1 { byte |= UInt8(1 << bit) }
            let stopOK = (0..<stops).allSatisfy { sample(1 + bits + parityBits + $0) == 1 }
            let parityOK = parity == .none ||
                (Int(byte.nonzeroBitCount) + Int(sample(1 + bits) ?? 0)) % 2 == (parity == .even ? 0 : 1)
            timedBytes.append(TimedTraceByte(startNS: event.time, endNS: end, value: byte,
                                             framingError: !stopOK, parityError: !parityOK))
            next = end - Int64(bitNS / 4)
        }
        return modbusRTUFromBytes(timedBytes, interFrameGapNS: gapNS, provenance: .lineSignal)
    }

    /// 从硬件 USART 总线事务探针切分并解码 Modbus RTU 帧（标注为“模型事务”）。
    public static func modbusRTUFromBus(_ frame: TraceFrame, source: TraceSource,
                                        interFrameGapNS: Int64 = 1_750_000) -> [DecodedModbusRTUFrame] {
        guard source.isBus else { return [] }
        let bytes = frame.events.compactMap { event -> TimedTraceByte? in
            guard event.source == source.id else { return nil }
            return TimedTraceByte(startNS: event.time, endNS: event.time, value: UInt8(event.value & 0xFF))
        }
        return modbusRTUFromBytes(bytes, interFrameGapNS: interFrameGapNS, provenance: .modelTransaction)
    }

    /// 从带时间戳的字节序列按帧间隔解码 Modbus RTU 帧，区分正常帧、异常响应、截断帧与 CRC-16 错误。
    public static func modbusRTUFromBytes(_ bytes: [TimedTraceByte],
                                          interFrameGapNS: Int64 = 1_750_000,
                                          provenance: TraceDecodeProvenance = .modelTransaction,
                                          includesCRCBytes: Bool = true) -> [DecodedModbusRTUFrame] {
        guard !bytes.isEmpty else { return [] }
        var groups: [[TimedTraceByte]] = []
        var current: [TimedTraceByte] = [bytes[0]]
        for byte in bytes.dropFirst() {
            if let prev = current.last, byte.startNS - prev.endNS >= interFrameGapNS {
                groups.append(current)
                current = [byte]
            } else {
                current.append(byte)
            }
        }
        groups.append(current)

        return groups.map { group in
            let startNS = group.first!.startNS
            let endNS = group.last!.endNS
            let raw = group.map(\.value)
            let hasLineErr = group.contains { $0.framingError || $0.parityError }
            let station = raw[0]
            let fc = raw.count >= 2 ? raw[1] : 0
            let isException = (fc & 0x80) != 0
            let baseFC = fc & 0x7F

            let minRequired = includesCRCBytes ? 4 : 2
            var truncated = raw.count < minRequired
            if !truncated && isException {
                let expectedExcLen = includesCRCBytes ? 5 : 3
                if raw.count < expectedExcLen { truncated = true }
            } else if !truncated && includesCRCBytes {
                // 对常见定长/带字节计数功能码校验是否截断
                switch baseFC {
                case 0x01, 0x02:
                    // 主站请求固定 8 字节；从站响应为 3 + byteCount + 2（byteCount >= 1）
                    if raw.count >= 3 {
                        let byteCount = Int(raw[2])
                        let validRespLen = byteCount >= 1 && raw.count == 3 + byteCount + 2
                        if raw.count < 8 && !validRespLen {
                            truncated = true
                        } else if raw.count > 8 && raw.count < 3 + byteCount + 2 {
                            truncated = true
                        }
                    }
                case 0x03, 0x04:
                    // 主站请求固定 8 字节；从站响应为 3 + byteCount + 2（byteCount >= 2 且为偶数）
                    if raw.count >= 3 {
                        let byteCount = Int(raw[2])
                        let validRespLen = byteCount >= 2 && (byteCount % 2 == 0) && raw.count == 3 + byteCount + 2
                        if raw.count < 8 && !validRespLen {
                            truncated = true
                        } else if raw.count > 8 && raw.count < 3 + byteCount + 2 {
                            truncated = true
                        }
                    }
                case 0x05, 0x06:
                    if raw.count < 8 { truncated = true }
                case 0x0F, 0x10:
                    // 从站响应 8 字节；主站请求 7 + byteCount + 2
                    if raw.count < 8 {
                        truncated = true
                    } else if raw.count > 8, raw.count < 7 + Int(raw[6]) + 2 {
                        truncated = true
                    }
                default: break
                }
            }

            let excCode: UInt8? = (isException && raw.count >= 3) ? raw[2] : nil
            let excDesc = excCode.map(modbusExceptionDescription)
            let payloadBytes: [UInt8]
            if raw.count <= 2 {
                payloadBytes = []
            } else if includesCRCBytes && !truncated && raw.count >= 4 {
                payloadBytes = Array(raw[2..<(raw.count - 2)])
            } else {
                payloadBytes = Array(raw[2..<raw.count])
            }

            let receivedCRC: UInt16?
            let computedCRC: UInt16?
            let crcStatus: TraceEvidenceStatus
            if !includesCRCBytes {
                receivedCRC = nil
                computedCRC = nil
                crcStatus = .insufficientEvidence("事务输入不含 2 字节 CRC-16 字段")
            } else if truncated || raw.count < 4 {
                receivedCRC = nil
                computedCRC = nil
                crcStatus = .insufficientEvidence("帧被截断，无法验证 CRC-16")
            } else {
                let lo = UInt16(raw[raw.count - 2])
                let hi = UInt16(raw[raw.count - 1])
                let recv = lo | (hi << 8)
                let comp = ModbusCRC16.compute(Data(raw.dropLast(2)))
                receivedCRC = recv
                computedCRC = comp
                if recv == comp {
                    crcStatus = .verified
                } else {
                    crcStatus = .failed(String(format: "期望 0x%04X 实得 0x%04X", comp, recv))
                }
            }

            let timingStatus: TraceEvidenceStatus = provenance == .lineSignal
                ? .insufficientEvidence("单线 UART 边沿未包含 RS-485 差分电平与 DE/RE 转向物理时序")
                : .insufficientEvidence("模型事务不包含 UART/RS-485 线级物理时序")
            let verification = TraceVerificationSummary(
                crc: crcStatus,
                bitStuffing: .insufficientEvidence("Modbus RTU 不使用位填充"),
                physicalTiming: timingStatus
            )
            return DecodedModbusRTUFrame(
                startNS: startNS,
                endNS: endNS,
                stationAddress: station,
                functionCode: fc,
                isException: isException,
                baseFunctionCode: baseFC,
                exceptionCode: excCode,
                exceptionDescription: excDesc,
                data: payloadBytes,
                rawBytes: raw,
                receivedCRC: receivedCRC,
                computedCRC: computedCRC,
                isTruncated: truncated,
                hasLineFramingError: hasLineErr,
                provenance: provenance,
                verification: verification
            )
        }
    }

    // MARK: - Modbus TCP 解码（MBAP 事务头 + PDU）

    public static func modbusTCPFromBus(_ frame: TraceFrame, source: TraceSource) -> [DecodedModbusTCPFrame] {
        guard source.isBus else { return [] }
        let bytes = frame.events.compactMap { event -> TimedTraceByte? in
            guard event.source == source.id else { return nil }
            return TimedTraceByte(startNS: event.time, endNS: event.time, value: UInt8(event.value & 0xFF))
        }
        return modbusTCPFromStream(bytes, provenance: .modelTransaction)
    }

    public static func modbusTCPFromData(_ data: Data, startNS: Int64 = 0, endNS: Int64 = 0,
                                         provenance: TraceDecodeProvenance = .modelTransaction) -> [DecodedModbusTCPFrame] {
        let count = data.count
        guard count > 0 else { return [] }
        let span = max(0, endNS - startNS)
        let timed = data.enumerated().map { idx, byte -> TimedTraceByte in
            let t0 = count > 1 ? startNS + (span * Int64(idx)) / Int64(count) : startNS
            let t1 = count > 1 ? startNS + (span * Int64(idx + 1)) / Int64(count) : endNS
            return TimedTraceByte(startNS: t0, endNS: t1, value: byte)
        }
        return modbusTCPFromStream(timed, provenance: provenance)
    }

    /// 按 7 字节 MBAP 事务头解析一条或多条连续 Modbus TCP 帧；绝不宣称验证 RTU CRC 或以太网物理层时序。
    public static func modbusTCPFromStream(_ bytes: [TimedTraceByte],
                                           provenance: TraceDecodeProvenance = .modelTransaction) -> [DecodedModbusTCPFrame] {
        guard !bytes.isEmpty else { return [] }
        let verification = TraceVerificationSummary(
            crc: .insufficientEvidence("Modbus TCP 不含 RTU CRC，且未采集以太网 FCS/TCP 校验和"),
            bitStuffing: .insufficientEvidence("Modbus TCP 不使用位填充"),
            physicalTiming: .insufficientEvidence("TCP 事务流不包含 RMII/PHY 物理层时序")
        )
        var results: [DecodedModbusTCPFrame] = []
        var offset = 0
        while offset < bytes.count {
            let remaining = bytes.count - offset
            let startNS = bytes[offset].startNS
            if remaining < 7 {
                let slice = Array(bytes[offset..<bytes.count])
                let raw = slice.map(\.value)
                let tid: UInt16 = raw.count >= 2 ? (UInt16(raw[0]) << 8) | UInt16(raw[1]) : 0
                let pid: UInt16 = raw.count >= 4 ? (UInt16(raw[2]) << 8) | UInt16(raw[3]) : 0
                let len: UInt16 = raw.count >= 6 ? (UInt16(raw[4]) << 8) | UInt16(raw[5]) : 0
                results.append(DecodedModbusTCPFrame(
                    startNS: startNS, endNS: slice.last!.endNS,
                    transactionID: tid, protocolID: pid, declaredLength: len, unitID: 0,
                    functionCode: nil, isException: false, baseFunctionCode: nil,
                    exceptionCode: nil, exceptionDescription: nil, data: [], rawBytes: raw,
                    isTruncated: true, headerError: "MBAP 头不足 7 字节",
                    provenance: provenance, verification: verification
                ))
                break
            }

            let tid = (UInt16(bytes[offset].value) << 8) | UInt16(bytes[offset + 1].value)
            let pid = (UInt16(bytes[offset + 2].value) << 8) | UInt16(bytes[offset + 3].value)
            let declaredLen = (UInt16(bytes[offset + 4].value) << 8) | UInt16(bytes[offset + 5].value)
            let unitID = bytes[offset + 6].value

            var headerError: String?
            if pid != 0x0000 {
                headerError = String(format: "协议标识非 0 (0x%04X)", pid)
            } else if declaredLen < 2 {
                headerError = "MBAP 长度字段非法 (\(declaredLen) < 2)"
            }

            let expectedTotal = 6 + Int(max(declaredLen, 2))
            let truncated = remaining < expectedTotal
            let takeCount = min(remaining, expectedTotal)
            let slice = Array(bytes[offset..<(offset + takeCount)])
            let raw = slice.map(\.value)
            let fc: UInt8? = raw.count >= 8 ? raw[7] : nil
            let isExc = fc.map { ($0 & 0x80) != 0 } ?? false
            let baseFC = fc.map { $0 & 0x7F }
            let excCode: UInt8? = (isExc && raw.count >= 9) ? raw[8] : nil
            let excDesc = excCode.map(modbusExceptionDescription)
            let excTruncated = isExc && raw.count < 9
            let dataSlice: [UInt8] = raw.count > 8 ? Array(raw[8..<raw.count]) : []

            results.append(DecodedModbusTCPFrame(
                startNS: startNS,
                endNS: slice.last!.endNS,
                transactionID: tid,
                protocolID: pid,
                declaredLength: declaredLen,
                unitID: unitID,
                functionCode: fc,
                isException: isExc,
                baseFunctionCode: baseFC,
                exceptionCode: excCode,
                exceptionDescription: excDesc,
                data: dataSlice,
                rawBytes: raw,
                isTruncated: truncated || excTruncated,
                headerError: headerError,
                provenance: provenance,
                verification: verification
            ))
            offset += takeCount
            if truncated { break }
        }
        return results
    }

    // MARK: - I²S 解码（线级 BCK/WS/SD 与模型事务）

    /// 依据位时钟 (BCK) 采样边沿与声道选择 (WS/LRCK) 边界从线级数字波形还原有符号 I²S PCM 样本。
    public static func i2sFromLine(_ frame: TraceFrame, bck: TraceSource, ws: TraceSource, sd: TraceSource,
                                   config: I2SDecodeConfig = I2SDecodeConfig()) -> [DecodedI2SSample] {
        let channels = [bck, ws, sd]
        guard Set(channels).count == 3, channels.allSatisfy(\.isDigital),
              [16, 24, 32].contains(config.wordBits) else { return [] }

        let sampleTarget: Int32 = config.sampleOnRisingEdge ? 1 : 0
        let wordBits = config.wordBits
        let verification = TraceVerificationSummary(
            crc: .insufficientEvidence("I²S 音频流不含 CRC 字段"),
            bitStuffing: .insufficientEvidence("I²S 不使用位填充"),
            physicalTiming: .insufficientEvidence("数字边沿采集未包含主时钟抖动与建立/保持物理余量")
        )

        var clock = frame.initial[bck.id]
        var wsLevel = frame.initial[ws.id]
        var sdLevel = frame.initial[sd.id]

        var activeWSLevel: Int32? = nil
        var pendingWSLevel: Int32? = nil
        var started = false
        var collecting = false
        var bitCount = 0
        var rawAccum: UInt32 = 0
        var wordStartNS: Int64 = 0
        var wordEndNS: Int64 = 0
        var bitSamples: [BitSample] = []
        var results: [DecodedI2SSample] = []

        func signExtend(_ raw: UInt32, bits: Int) -> Int32 {
            guard bits > 0 else { return 0 }
            if bits >= 32 { return Int32(bitPattern: raw) }
            let signBit: UInt32 = 1 << (bits - 1)
            if (raw & signBit) != 0 {
                let mask: UInt32 = ~((1 << bits) - 1)
                return Int32(bitPattern: raw | mask)
            }
            return Int32(bitPattern: raw)
        }

        func emitWord(truncated: Bool) {
            guard let wsVal = activeWSLevel, bitCount > 0 else { return }
            let channel = config.channel(forWSLevel: wsVal)
            let signedVal = signExtend(rawAccum, bits: truncated ? bitCount : wordBits)
            results.append(DecodedI2SSample(
                startNS: wordStartNS,
                endNS: max(wordStartNS, wordEndNS),
                channel: channel,
                rawWSLevel: wsVal,
                signedValue: signedVal,
                rawBits: rawAccum,
                capturedBits: bitCount,
                expectedBits: wordBits,
                isTruncated: truncated,
                provenance: .lineSignal,
                verification: verification,
                samples: bitSamples
            ))
            collecting = false
            bitCount = 0
            rawAccum = 0
            bitSamples.removeAll(keepingCapacity: true)
        }

        func beginNewChannel(_ newWS: Int32) {
            if collecting && bitCount > 0 && bitCount < wordBits {
                emitWord(truncated: true)
            }
            activeWSLevel = newWS
            collecting = true
            bitCount = 0
            rawAccum = 0
            bitSamples.removeAll(keepingCapacity: true)
        }

        for event in frame.events {
            switch event.source {
            case sd.id:
                sdLevel = event.value
            case ws.id:
                let prevWS = wsLevel
                wsLevel = event.value
                guard wsLevel == 0 || wsLevel == 1 else {
                    if collecting && bitCount > 0 && bitCount < wordBits { emitWord(truncated: true) }
                    collecting = false
                    pendingWSLevel = nil
                    continue
                }
                if prevWS != wsLevel {
                    started = true
                    if config.philipsDelay {
                        // Philips I²S：WS 在 MSB 前 1 个 BCK 跳变，下一个采样边沿仍归属前一字（或空槽）
                        pendingWSLevel = wsLevel
                    } else {
                        beginNewChannel(wsLevel)
                    }
                }
            case bck.id:
                defer { clock = event.value }
                guard clock == 1 - sampleTarget, event.value == sampleTarget else { continue }
                guard sdLevel == 0 || sdLevel == 1 else {
                    if collecting && bitCount > 0 && bitCount < wordBits { emitWord(truncated: true) }
                    collecting = false
                    continue
                }

                // 若未遇到过 WS 跳变且初始 WS 有效，仅在左对齐模式下可直接按初始 WS 采样；
                // Philips 模式需等待首个 WS 声道边界以保证字对齐。
                if !started {
                    if !config.philipsDelay && (wsLevel == 0 || wsLevel == 1) {
                        started = true
                        beginNewChannel(wsLevel)
                    } else {
                        continue
                    }
                }

                if collecting && bitCount < wordBits {
                    if bitCount == 0 { wordStartNS = event.time }
                    wordEndNS = event.time
                    let bitPos = wordBits - 1 - bitCount
                    bitSamples.append(BitSample(time: event.time, first: sdLevel, second: nil, bit: bitPos))
                    rawAccum = (rawAccum << 1) | UInt32(sdLevel)
                    bitCount += 1
                    if bitCount == wordBits {
                        emitWord(truncated: false)
                    }
                }

                if let nextWS = pendingWSLevel {
                    pendingWSLevel = nil
                    beginNewChannel(nextWS)
                }
            default:
                break
            }
        }

        if collecting && bitCount > 0 && bitCount < wordBits {
            emitWord(truncated: true)
        }
        return results
    }

    /// 从外设模型事务/DMA 缓冲解码 I²S 样本（明确标注“模型事务”，不宣称物理层时序验证）。
    public static func i2sFromTransactions(_ transactions: [I2STransactionInput]) -> [DecodedI2SSample] {
        let verification = TraceVerificationSummary(
            crc: .insufficientEvidence("I²S 音频流不含 CRC 字段"),
            bitStuffing: .insufficientEvidence("I²S 不使用位填充"),
            physicalTiming: .insufficientEvidence("模型事务不包含 BCK/WS/SD 线级物理时序")
        )
        return transactions.map { tx in
            let bits = [16, 24, 32].contains(tx.wordBits) ? tx.wordBits : 16
            let mask: UInt32 = bits == 32 ? UInt32.max : ((1 << bits) - 1)
            let raw = UInt32(bitPattern: tx.signedValue) & mask
            return DecodedI2SSample(
                startNS: tx.startNS,
                endNS: max(tx.startNS, tx.endNS),
                channel: tx.channel,
                rawWSLevel: nil,
                signedValue: tx.signedValue,
                rawBits: raw,
                capturedBits: tx.isTruncated ? max(0, bits - 1) : bits,
                expectedBits: bits,
                isTruncated: tx.isTruncated,
                provenance: .modelTransaction,
                verification: verification,
                samples: []
            )
        }
    }
}

// MARK: - 独立协议样本生成器（供离线自检与验收测试生成线级测试波形）

public enum TraceProtocolSampleGenerator {
    /// 按 CAN 2.0A/2.0B 规范生成线级数字波形（含真实位填充与 CRC-15），支持注入错误 CRC、错误填充位或截断。
    public static func canLineSeries(
        source: TraceSource,
        id: UInt32,
        isExtended: Bool = false,
        isRemote: Bool = false,
        payload: [UInt8] = [],
        dlc: Int? = nil,
        bitrate: Int = 500_000,
        startNS: Int64 = 10_000,
        corruptCRC: Bool = false,
        corruptStuffBitAt: Int? = nil,
        truncateAfterWireBits: Int? = nil,
        acknowledged: Bool = true
    ) -> TraceSeries {
        let bitNS = Int64((1e9 / Double(bitrate)).rounded())
        let actualDLC = dlc ?? min(payload.count, 8)
        var unstuffed: [Int] = [0] // SOF = 0

        func appendBits(_ value: UInt32, count: Int) {
            for shift in stride(from: count - 1, through: 0, by: -1) {
                unstuffed.append(Int((value >> shift) & 1))
            }
        }

        if isExtended {
            appendBits((id >> 18) & 0x7FF, count: 11)
            unstuffed.append(1) // SRR
            unstuffed.append(1) // IDE = 1
            appendBits(id & 0x3FFFF, count: 18)
            unstuffed.append(isRemote ? 1 : 0) // RTR
            unstuffed.append(0) // r1
            unstuffed.append(0) // r0
        } else {
            appendBits(id & 0x7FF, count: 11)
            unstuffed.append(isRemote ? 1 : 0) // RTR
            unstuffed.append(0) // IDE = 0
            unstuffed.append(0) // r0
        }
        appendBits(UInt32(actualDLC & 0xF), count: 4)
        if !isRemote {
            for byte in payload.prefix(min(actualDLC, 8)) {
                appendBits(UInt32(byte), count: 8)
            }
        }

        var crc = TraceDecoder.canCRC15(unstuffed)
        if corruptCRC { crc ^= 0x0001 }
        var crcAndPayload = unstuffed
        for shift in stride(from: 14, through: 0, by: -1) {
            crcAndPayload.append(Int((crc >> shift) & 1))
        }

        // 执行 CAN 位填充
        var wireBits: [Int] = []
        var runVal = -1
        var runLen = 0
        for bit in crcAndPayload {
            wireBits.append(bit)
            if bit == runVal {
                runLen += 1
            } else {
                runVal = bit
                runLen = 1
            }
            if runLen == 5 {
                let stuff = 1 - bit
                wireBits.append(stuff)
                runVal = stuff
                runLen = 1
            }
        }
        // CRC delimiter (1), ACK slot (0=ACK / 1=NACK), ACK delimiter (1), 7-bit EOF (1s)
        wireBits.append(1)
        wireBits.append(acknowledged ? 0 : 1)
        wireBits.append(1)
        wireBits.append(contentsOf: Array(repeating: 1, count: 7))

        if let idx = corruptStuffBitAt, wireBits.indices.contains(idx) {
            // 强制制造连续 6 个相同电平以破坏位填充
            let val = wireBits[idx]
            for k in 0..<6 where idx + k < wireBits.count {
                wireBits[idx + k] = val
            }
        }
        if let limit = truncateAfterWireBits, limit < wireBits.count {
            wireBits = Array(wireBits.prefix(max(1, limit)))
        }

        var events: [TraceEvent] = []
        var current: Int32 = 1 // 空闲隐性高电平
        var t = startNS
        for bit in wireBits {
            let level = Int32(bit)
            if level != current {
                events.append(TraceEvent(time: t, source: source.id, value: level))
                current = level
            }
            t += bitNS
        }
        let endNS = t + (truncateAfterWireBits == nil ? bitNS * 2 : 0)
        return TraceSeries(start: 0, end: endNS, initial: 1, events: events)
    }

    /// 生成 UART 线级数字波形（用于独立生成 Modbus RTU 正常/截断/错误校验/异常响应样本）。
    public static func uartLineSeries(
        source: TraceSource,
        frames: [[UInt8]],
        baud: Int = 115_200,
        parity: TraceParity = .none,
        stops: Int = 1,
        startNS: Int64 = 10_000,
        interFrameGapChars: Double = 4.5
    ) -> TraceSeries {
        let bitNS = Int64((1e9 / Double(baud)).rounded())
        let parityBits = parity == .none ? 0 : 1
        let charBits = 1 + 8 + parityBits + stops
        let gapNS = Int64(interFrameGapChars * Double(charBits) * Double(bitNS))

        var events: [TraceEvent] = []
        var current: Int32 = 1
        var t = startNS

        func emit(_ level: Int32) {
            if level != current {
                events.append(TraceEvent(time: t, source: source.id, value: level))
                current = level
            }
            t += bitNS
        }

        for (frameIndex, bytes) in frames.enumerated() {
            if frameIndex > 0 {
                if current != 1 {
                    events.append(TraceEvent(time: t, source: source.id, value: 1))
                    current = 1
                }
                t += gapNS
            }
            for byte in bytes {
                emit(0) // start bit
                for bit in 0..<8 {
                    emit(Int32((byte >> bit) & 1))
                }
                if parity != .none {
                    let ones = byte.nonzeroBitCount
                    let pBit: Int32 = parity == .even ? Int32(ones % 2) : Int32((ones + 1) % 2)
                    emit(pBit)
                }
                for _ in 0..<stops {
                    emit(1) // stop bit(s)
                }
            }
        }
        return TraceSeries(start: 0, end: t + bitNS * 4, initial: 1, events: events)
    }

    /// 生成 I²S 线级三线数字波形（BCK/WS/SD），支持 Philips 1-BCK 延迟、声道互换和截断字。
    public static func i2sLineFrame(
        bck: TraceSource,
        ws: TraceSource,
        sd: TraceSource,
        samples: [(channel: I2SChannel, value: Int32)],
        wordBits: Int = 16,
        philipsDelay: Bool = true,
        swapWSPolarity: Bool = false,
        bckPeriodNS: Int64 = 1_000,
        truncateLastWordToBits: Int? = nil
    ) -> TraceFrame {
        let half = max(1, bckPeriodNS / 2)
        var initial = Array(repeating: Int32(0), count: 262)
        // Philips 模式让初始 WS 与首样本相反，保证首样本前有清晰的 WS 跳变边界
        let firstWS: Int32 = samples.first.map { s in
            let stdWS: Int32 = (s.channel == .left) ? 0 : 1
            return swapWSPolarity ? (1 - stdWS) : stdWS
        } ?? 0
        initial[bck.id] = 0
        initial[ws.id] = 1 - firstWS
        initial[sd.id] = 0

        var events: [TraceEvent] = []
        var t: Int64 = bckPeriodNS
        var curWS = initial[ws.id]
        var curSD = initial[sd.id]

        func setWS(_ v: Int32, at time: Int64) {
            if v != curWS {
                events.append(TraceEvent(time: time, source: ws.id, value: v))
                curWS = v
            }
        }
        func setSD(_ v: Int32, at time: Int64) {
            if v != curSD {
                events.append(TraceEvent(time: time, source: sd.id, value: v))
                curSD = v
            }
        }
        func clockCycle(sdBit: Int32, nextWS: Int32? = nil) {
            // 下降沿更新 WS/SD，上升沿供接收端采样
            if let nextWS { setWS(nextWS, at: t) }
            setSD(sdBit, at: t)
            events.append(TraceEvent(time: t + half, source: bck.id, value: 1))
            events.append(TraceEvent(time: t + bckPeriodNS, source: bck.id, value: 0))
            t += bckPeriodNS
        }

        for (index, item) in samples.enumerated() {
            let isLast = (index == samples.count - 1)
            let stdWS: Int32 = (item.channel == .left) ? 0 : 1
            let wsVal: Int32 = swapWSPolarity ? (1 - stdWS) : stdWS
            let bitsToEmit = (isLast ? truncateLastWordToBits : nil) ?? wordBits
            let mask: UInt32 = wordBits == 32 ? UInt32.max : ((1 << wordBits) - 1)
            let raw = UInt32(bitPattern: item.value) & mask

            if philipsDelay {
                // 在首字前先发出 1 个带 WS 跳变的引导时钟周期；后续字的 WS 跳变与前一字最后一个 bit 重合
                if index == 0 {
                    clockCycle(sdBit: 0, nextWS: wsVal)
                }
                for bitIdx in 0..<bitsToEmit {
                    let shift = wordBits - 1 - bitIdx
                    let bitVal = Int32((raw >> shift) & 1)
                    // 在最后一个 bit 之前如果还有下一个样本，在最后一个 bit 的下降沿提前切换 WS
                    var upcomingWS: Int32? = nil
                    if bitIdx == wordBits - 1, !isLast {
                        let nextItem = samples[index + 1]
                        let nextStd: Int32 = (nextItem.channel == .left) ? 0 : 1
                        upcomingWS = swapWSPolarity ? (1 - nextStd) : nextStd
                    }
                    clockCycle(sdBit: bitVal, nextWS: upcomingWS)
                }
            } else {
                for bitIdx in 0..<bitsToEmit {
                    let shift = wordBits - 1 - bitIdx
                    let bitVal = Int32((raw >> shift) & 1)
                    clockCycle(sdBit: bitVal, nextWS: bitIdx == 0 ? wsVal : nil)
                }
            }
        }

        return TraceFrame(
            state: .complete, start: 0, end: t + bckPeriodNS, trigger: nil,
            overwritten: 0, availableFrom: 0, omitted: 0, initial: initial, events: events
        )
    }
}

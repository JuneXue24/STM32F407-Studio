import Foundation

/// 多 MCU UART 传输精度模式。
/// 默认保持 `.byteStream`（Renode UARTHub 按字节即时转发），保证旧工程 100% 向后兼容。
public enum UARTTimingMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case byteStream = "byteStream"
    case timedFrame = "timedFrame"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .byteStream: return "字节流模式（旧模式 · 默认兼容）"
        case .timedFrame: return "帧时序模式（按波特率/校验/停止位建模）"
        }
    }

    /// 明示当前模式精度边界，不冒充模拟电路波形或亚微秒物理电平。
    public var accuracyNote: String {
        switch self {
        case .byteStream:
            return "精度说明：按字节即时转发，不校验波特率、数据位、奇偶校验或停止位；与 v0.38.0 及更早工程完全兼容。"
        case .timedFrame:
            return "精度说明：基于节点外设时钟与 USART BRR/CR1/CR2 寄存器的离散帧时序与位中点采样模型，可检出波特率偏差、校验错误、帧错误、错接与中途复位；不含模拟信号完整性或亚微秒抖动。"
        }
    }
}

public enum UARTParity: String, CaseIterable, Codable, Sendable {
    case none
    case even
    case odd

    public var bitCount: Int { self == .none ? 0 : 1 }

    public var title: String {
        switch self {
        case .none: return "无校验 (N)"
        case .even: return "偶校验 (E)"
        case .odd: return "奇校验 (O)"
        }
    }

    public func parityBit(for payload: UInt16, dataBits: Int) -> Int? {
        guard self != .none else { return nil }
        let mask: UInt16 = dataBits >= 16 ? 0xFFFF : ((1 << dataBits) - 1)
        let ones = (payload & mask).nonzeroBitCount
        switch self {
        case .none: return nil
        case .even: return ones & 1
        case .odd: return (ones & 1) == 0 ? 1 : 0
        }
    }
}

public enum UARTStopBits: String, CaseIterable, Codable, Sendable {
    case one = "1"
    case half = "0.5"
    case two = "2"
    case oneAndHalf = "1.5"

    public var bitTimes: Double {
        switch self {
        case .one: return 1.0
        case .half: return 0.5
        case .two: return 2.0
        case .oneAndHalf: return 1.5
        }
    }

    public var cr2StopBits: UInt32 {
        switch self {
        case .one: return 0
        case .half: return 1
        case .two: return 2
        case .oneAndHalf: return 3
        }
    }

    public static func fromCR2(_ cr2: UInt32) -> UARTStopBits {
        switch (cr2 >> 12) & 0x3 {
        case 1: return .half
        case 2: return .two
        case 3: return .oneAndHalf
        default: return .one
        }
    }
}

/// 单个 MCU USART 节点的帧时序格式（由节点外设时钟 + BRR/CR1/CR2 寄存器决定）。
public struct UARTFrameFormat: Equatable, Codable, Sendable {
    public let clockHz: UInt32
    public let brr: UInt32
    public let over8: Bool
    public let wordLength9Bit: Bool
    public let parity: UARTParity
    public let stopBits: UARTStopBits
    public let txEnabled: Bool
    public let rxEnabled: Bool
    public let usartEnabled: Bool

    public init(
        clockHz: UInt32,
        brr: UInt32,
        over8: Bool = false,
        wordLength9Bit: Bool = false,
        parity: UARTParity = .none,
        stopBits: UARTStopBits = .one,
        txEnabled: Bool = true,
        rxEnabled: Bool = true,
        usartEnabled: Bool = true
    ) {
        self.clockHz = clockHz
        self.brr = brr
        self.over8 = over8
        self.wordLength9Bit = wordLength9Bit
        self.parity = parity
        self.stopBits = stopBits
        self.txEnabled = txEnabled
        self.rxEnabled = rxEnabled
        self.usartEnabled = usartEnabled
    }

    /// 帧内字长（STM32 CR1.M：0 = 8 位，1 = 9 位；若启用 PCE，其中最高 1 位为校验位）。
    public var wordBits: Int { wordLength9Bit ? 9 : 8 }

    /// 实际有效数据位数（不含奇偶校验位）。
    public var dataPayloadBits: Int { wordBits - parity.bitCount }

    /// 完整帧总位时间（1 起始位 + wordBits + 停止位）。
    public var totalBitTimes: Double { 1.0 + Double(wordBits) + stopBits.bitTimes }

    /// 按 STM32 参考手册公式计算实际波特率（Hz / bps）。
    public var actualBaudRate: Double {
        guard clockHz > 0 else { return 0 }
        if over8 {
            let mantissa = (brr >> 4) & 0xFFF
            let fraction = brr & 0x7
            let denom = Double(mantissa * 8 + fraction)
            guard denom > 0 else { return 0 }
            return Double(clockHz) / denom
        } else {
            let raw = brr & 0xFFFF
            guard raw > 0 else { return 0 }
            return Double(clockHz) / Double(raw)
        }
    }

    /// 单个位周期（纳秒）。
    public var bitDurationNS: Double {
        let baud = actualBaudRate
        guard baud > 0 else { return 0 }
        return 1_000_000_000.0 / baud
    }

    /// 单帧完整传输时间（纳秒）。
    public var frameDurationNS: Int64 {
        guard actualBaudRate > 0 else { return 0 }
        return max(1, Int64((totalBitTimes * bitDurationNS).rounded()))
    }

    public var formatTag: String {
        let p: String
        switch parity {
        case .none: p = "N"
        case .even: p = "E"
        case .odd: p = "O"
        }
        return "\(dataPayloadBits)\(p)\(stopBits.rawValue)"
    }

    /// 从真实 STM32 USART 寄存器解码帧时序配置。F103 不支持 OVER8，始终按 16 倍过采样计算。
    public static func fromRegisters(
        profile: BoardProfile,
        clockHz: UInt32,
        brr: UInt32,
        cr1: UInt32,
        cr2: UInt32
    ) -> UARTFrameFormat {
        let over8 = (profile == .xyd407) && ((cr1 & (1 << 15)) != 0)
        let ue = (cr1 & (1 << 13)) != 0
        let m9 = (cr1 & (1 << 12)) != 0
        let pce = (cr1 & (1 << 10)) != 0
        let psOdd = (cr1 & (1 << 9)) != 0
        let te = (cr1 & (1 << 3)) != 0
        let re = (cr1 & (1 << 2)) != 0
        let parity: UARTParity = pce ? (psOdd ? .odd : .even) : .none
        return UARTFrameFormat(
            clockHz: clockHz,
            brr: brr,
            over8: over8,
            wordLength9Bit: m9,
            parity: parity,
            stopBits: UARTStopBits.fromCR2(cr2),
            txEnabled: te,
            rxEnabled: re,
            usartEnabled: ue
        )
    }

    /// 给定目标波特率与帧参数，按 STM32 BRR 量化规则生成配置（用于测试与建模）。
    public static func nominal(
        profile: BoardProfile,
        clockHz: UInt32,
        baudRate: Double,
        wordLength9Bit: Bool = false,
        parity: UARTParity = .none,
        stopBits: UARTStopBits = .one,
        over8: Bool = false
    ) -> UARTFrameFormat {
        let effectiveOver8 = (profile == .xyd407) && over8
        let brr: UInt32
        if effectiveOver8 {
            let scaled = max(8, Int((Double(clockHz) / max(1.0, baudRate)).rounded()))
            let mantissa = UInt32(scaled / 8)
            let fraction = UInt32(scaled % 8)
            brr = (mantissa << 4) | (fraction & 0x7)
        } else {
            let raw = max(16, Int((Double(clockHz) / max(1.0, baudRate)).rounded()))
            brr = UInt32(min(0xFFFF, raw))
        }
        return UARTFrameFormat(
            clockHz: clockHz,
            brr: brr,
            over8: effectiveOver8,
            wordLength9Bit: wordLength9Bit,
            parity: parity,
            stopBits: stopBits,
            txEnabled: true,
            rxEnabled: true,
            usartEnabled: true
        )
    }
}

public enum UARTTimingMismatchKind: String, Codable, Equatable, Sendable {
    case none
    case miswired
    case baudRateDeviation
    case parityError
    case framingError
    case wordLengthMismatch
    case transmitterResetMidFrame
    case receiverResetMidFrame

    public var isError: Bool { self != .none }
}

/// 线级位中点采样分析结果。
public struct UARTLineSampleAnalysis: Equatable, Sendable {
    public let txValue: UInt16
    public let sampledValue: UInt16?
    public let baudDeviationPercent: Double
    public let mismatch: UARTTimingMismatchKind
    public let parityError: Bool
    public let framingError: Bool
    public let delivered: Bool
    public let txFrameDurationNS: Int64
    public let detail: String
}

/// 基于线级波形合成与接收端位中点采样的 UART 帧时序判定模型。
public enum UARTFrameTimingModel {
    /// STM32 UART 常规容差上限（10–11 位帧在约 ±4.5% 偏差时接收端停止位采样点逼近半位边界）。
    public static let maxBaudDeviationPercent: Double = 4.5

    public static func analyzeFrame(
        txValue: UInt16,
        txFormat: UARTFrameFormat,
        rxFormat: UARTFrameFormat,
        wiringConnected: Bool = true
    ) -> UARTLineSampleAnalysis {
        guard wiringConnected else {
            return UARTLineSampleAnalysis(
                txValue: txValue,
                sampledValue: nil,
                baudDeviationPercent: 0,
                mismatch: .miswired,
                parityError: false,
                framingError: false,
                delivered: false,
                txFrameDurationNS: txFormat.frameDurationNS,
                detail: "板间连线未联通或错接（如 TX→TX 或端口不匹配），接收端无信号输入。"
            )
        }
        guard txFormat.usartEnabled && txFormat.txEnabled && txFormat.actualBaudRate > 0 else {
            return UARTLineSampleAnalysis(
                txValue: txValue,
                sampledValue: nil,
                baudDeviationPercent: 100,
                mismatch: .framingError,
                parityError: false,
                framingError: true,
                delivered: false,
                txFrameDurationNS: 0,
                detail: "发送端 USART 未使能或波特率为 0。"
            )
        }
        guard rxFormat.usartEnabled && rxFormat.rxEnabled && rxFormat.actualBaudRate > 0 else {
            return UARTLineSampleAnalysis(
                txValue: txValue,
                sampledValue: nil,
                baudDeviationPercent: 100,
                mismatch: .framingError,
                parityError: false,
                framingError: true,
                delivered: false,
                txFrameDurationNS: txFormat.frameDurationNS,
                detail: "接收端 USART 未使能或波特率为 0。"
            )
        }

        let txBitNS = txFormat.bitDurationNS
        let rxBitNS = rxFormat.bitDurationNS
        let baudDevPct = abs(txFormat.actualBaudRate - rxFormat.actualBaudRate) / rxFormat.actualBaudRate * 100.0

        // 1. 合成 TX 线上离散电平序列：[Start=0] + [Data LSB..MSB] + [Optional Parity] + [Stop=1..]
        let txDataBits = txFormat.dataPayloadBits
        let txMask: UInt16 = txDataBits >= 16 ? 0xFFFF : ((1 << txDataBits) - 1)
        let maskedTx = txValue & txMask
        var txBits: [Int] = [0]
        for i in 0..<txDataBits {
            txBits.append(Int((maskedTx >> i) & 1))
        }
        if let pBit = txFormat.parity.parityBit(for: maskedTx, dataBits: txDataBits) {
            txBits.append(pBit)
        }
        // 停止位之后线路回到空闲高电平 (1)
        func txLineLevel(atNS t: Double) -> Int {
            if t < 0 { return 1 }
            let idx = Int(floor(t / txBitNS))
            if idx < txBits.count { return txBits[idx] }
            return 1
        }

        // 2. 在 RX 时钟网格的每个位中点进行线级采样
        let rxDataBits = rxFormat.dataPayloadBits
        var sampledData: UInt16 = 0
        for i in 0..<rxDataBits {
            let sampleTime = (Double(i) + 1.5) * rxBitNS
            if txLineLevel(atNS: sampleTime) != 0 {
                sampledData |= (1 << i)
            }
        }

        var parityErr = false
        if rxFormat.parity != .none {
            let pSampleTime = (Double(rxDataBits) + 1.5) * rxBitNS
            let sampledParity = txLineLevel(atNS: pSampleTime)
            if let expectedParity = rxFormat.parity.parityBit(for: sampledData, dataBits: rxDataBits),
               sampledParity != expectedParity {
                parityErr = true
            }
        }

        let stopOffset = rxFormat.stopBits == .half ? 1.25 : 1.5
        let stopSampleTime = (Double(rxFormat.wordBits) + stopOffset) * rxBitNS
        var framingErr = (txLineLevel(atNS: stopSampleTime) == 0)

        // 3. 综合判定不匹配类别
        if baudDevPct > maxBaudDeviationPercent {
            framingErr = true
            return UARTLineSampleAnalysis(
                txValue: maskedTx,
                sampledValue: sampledData,
                baudDeviationPercent: baudDevPct,
                mismatch: .baudRateDeviation,
                parityError: parityErr,
                framingError: framingErr,
                delivered: false,
                txFrameDurationNS: txFormat.frameDurationNS,
                detail: String(
                    format: "波特率偏差 %.2f%% 超过容差 %.1f%%（TX %.0f bps vs RX %.0f bps），采样值 0x%02X。",
                    baudDevPct, maxBaudDeviationPercent, txFormat.actualBaudRate, rxFormat.actualBaudRate, sampledData
                )
            )
        }

        if txFormat.wordBits != rxFormat.wordBits {
            framingErr = true
            return UARTLineSampleAnalysis(
                txValue: maskedTx,
                sampledValue: sampledData,
                baudDeviationPercent: baudDevPct,
                mismatch: .wordLengthMismatch,
                parityError: parityErr,
                framingError: framingErr,
                delivered: false,
                txFrameDurationNS: txFormat.frameDurationNS,
                detail: "字长不匹配（TX \(txFormat.wordBits) bit vs RX \(rxFormat.wordBits) bit），触发帧错误。"
            )
        }

        if txFormat.parity != rxFormat.parity {
            // 若仅一端启用校验，字长相同意味着有效数据位不同；即使碰巧校验位值相同，也属于格式不匹配。
            if parityErr || (txFormat.parity == .none) != (rxFormat.parity == .none) {
                return UARTLineSampleAnalysis(
                    txValue: maskedTx,
                    sampledValue: sampledData,
                    baudDeviationPercent: baudDevPct,
                    mismatch: .parityError,
                    parityError: true,
                    framingError: framingErr,
                    delivered: false,
                    txFrameDurationNS: txFormat.frameDurationNS,
                    detail: "奇偶校验不匹配（TX \(txFormat.formatTag) vs RX \(rxFormat.formatTag)）。"
                )
            }
        }

        if parityErr {
            return UARTLineSampleAnalysis(
                txValue: maskedTx,
                sampledValue: sampledData,
                baudDeviationPercent: baudDevPct,
                mismatch: .parityError,
                parityError: true,
                framingError: framingErr,
                delivered: false,
                txFrameDurationNS: txFormat.frameDurationNS,
                detail: "接收端奇偶校验位采样失败（TX \(txFormat.formatTag) vs RX \(rxFormat.formatTag)）。"
            )
        }

        if framingErr {
            return UARTLineSampleAnalysis(
                txValue: maskedTx,
                sampledValue: sampledData,
                baudDeviationPercent: baudDevPct,
                mismatch: .framingError,
                parityError: false,
                framingError: true,
                delivered: false,
                txFrameDurationNS: txFormat.frameDurationNS,
                detail: "停止位采样为低电平（Framing Error）。"
            )
        }

        if sampledData != maskedTx {
            return UARTLineSampleAnalysis(
                txValue: maskedTx,
                sampledValue: sampledData,
                baudDeviationPercent: baudDevPct,
                mismatch: .baudRateDeviation,
                parityError: false,
                framingError: true,
                delivered: false,
                txFrameDurationNS: txFormat.frameDurationNS,
                detail: String(format: "位采样数据错位（期望 0x%02X，实际 0x%02X）。", maskedTx, sampledData)
            )
        }

        return UARTLineSampleAnalysis(
            txValue: maskedTx,
            sampledValue: sampledData,
            baudDeviationPercent: baudDevPct,
            mismatch: .none,
            parityError: false,
            framingError: false,
            delivered: true,
            txFrameDurationNS: txFormat.frameDurationNS,
            detail: String(format: "帧匹配（%@, %.0f bps, 偏差 %.2f%%）。", txFormat.formatTag, txFormat.actualBaudRate, baudDevPct)
        )
    }
}

/// 在途 UART 帧记录（用于连续背靠背帧排队与中途复位清理）。
public struct UARTInFlightFrame: Equatable, Sendable {
    public let sequence: Int
    public let sourceNode: Int
    public let targetNode: Int
    public let txValue: UInt16
    public let txFormat: UARTFrameFormat
    public let rxFormat: UARTFrameFormat
    public let startNS: Int64
    public let endNS: Int64
}

/// 定时帧链路投递或异常中止事件。
public struct UARTTimedDeliveryEvent: Equatable, Sendable {
    public let sequence: Int
    public let sourceNode: Int
    public let targetNode: Int
    public let timeNS: Int64
    public let txValue: UInt16
    public let deliveredValue: UInt16?
    public let mismatch: UARTTimingMismatchKind
    public let detail: String
}

/// 节点间定时 UART 链路模拟器：支持连续背靠背帧排队、错接拦截与中途复位清零在途帧。
public struct UARTTimedLinkSimulator: Sendable {
    public let wiringConnected: Bool
    public let firmwarePortA: String
    public let firmwarePortB: String
    public let wiredPortA: String
    public let wiredPortB: String

    private var nextSequence = 1
    private var txBusyUntilNS: [Int: Int64] = [0: 0, 1: 0]
    public private(set) var inFlight: [UARTInFlightFrame] = []
    public private(set) var history: [UARTTimedDeliveryEvent] = []
    public private(set) var receivedByNode: [Int: [UInt16]] = [0: [], 1: []]

    public init(
        wiringConnected: Bool = true,
        firmwarePortA: String = "usart1",
        firmwarePortB: String = "usart1",
        wiredPortA: String = "usart1",
        wiredPortB: String = "usart1"
    ) {
        self.wiringConnected = wiringConnected
        self.firmwarePortA = firmwarePortA
        self.firmwarePortB = firmwarePortB
        self.wiredPortA = wiredPortA
        self.wiredPortB = wiredPortB
    }

    /// 仅当物理连线存在且两端接线端口与固件实际使用的外设一致时，链路才联通；
    /// 改变接线绝不改变 firmwarePortA / firmwarePortB。
    public var isEffectivelyConnected: Bool {
        wiringConnected && firmwarePortA == wiredPortA && firmwarePortB == wiredPortB
    }

    /// 安排发送一帧（若当前发送线忙，则紧接上一帧结束时刻背靠背排队，不覆盖不丢帧）。
    @discardableResult
    public mutating func enqueueTx(
        fromNode: Int,
        value: UInt16,
        atNS: Int64,
        txFormat: UARTFrameFormat,
        rxFormat: UARTFrameFormat
    ) -> UARTInFlightFrame {
        let target = fromNode == 0 ? 1 : 0
        let busyUntil = txBusyUntilNS[fromNode] ?? 0
        let startNS = max(atNS, busyUntil)
        let dur = max(1, txFormat.frameDurationNS)
        let endNS = startNS + dur
        txBusyUntilNS[fromNode] = endNS
        let frame = UARTInFlightFrame(
            sequence: nextSequence,
            sourceNode: fromNode,
            targetNode: target,
            txValue: value,
            txFormat: txFormat,
            rxFormat: rxFormat,
            startNS: startNS,
            endNS: endNS
        )
        nextSequence += 1
        inFlight.append(frame)
        return frame
    }

    /// 节点中途复位：清零该节点所有未完成（在途或排队）的发送与接收帧，
    /// 对端既不会收到半帧残留，也不受复位污染。
    @discardableResult
    public mutating func resetNode(_ nodeIndex: Int, atNS: Int64) -> [UARTTimedDeliveryEvent] {
        // 先投递在复位之前已经正常结束的帧
        _ = advance(toNS: atNS)
        var aborted: [UARTTimedDeliveryEvent] = []
        var kept: [UARTInFlightFrame] = []
        for frame in inFlight {
            if frame.sourceNode == nodeIndex {
                let ev = UARTTimedDeliveryEvent(
                    sequence: frame.sequence,
                    sourceNode: frame.sourceNode,
                    targetNode: frame.targetNode,
                    timeNS: atNS,
                    txValue: frame.txValue,
                    deliveredValue: nil,
                    mismatch: .transmitterResetMidFrame,
                    detail: "发送节点 #\(nodeIndex) 在帧传输中途复位，已取消在途帧并阻止非法残留进入对端。"
                )
                aborted.append(ev)
                history.append(ev)
            } else if frame.targetNode == nodeIndex {
                let ev = UARTTimedDeliveryEvent(
                    sequence: frame.sequence,
                    sourceNode: frame.sourceNode,
                    targetNode: frame.targetNode,
                    timeNS: atNS,
                    txValue: frame.txValue,
                    deliveredValue: nil,
                    mismatch: .receiverResetMidFrame,
                    detail: "接收节点 #\(nodeIndex) 在帧到达中途复位，已丢弃在途帧，对端发送状态不受影响。"
                )
                aborted.append(ev)
                history.append(ev)
            } else {
                kept.append(frame)
            }
        }
        inFlight = kept
        txBusyUntilNS[nodeIndex] = atNS
        return aborted
    }

    /// 推进虚拟时间至 `toNS`，按结束时刻先后结算所有已完成帧。
    @discardableResult
    public mutating func advance(toNS: Int64) -> [UARTTimedDeliveryEvent] {
        let ready = inFlight.filter { $0.endNS <= toNS }.sorted {
            $0.endNS == $1.endNS ? $0.sequence < $1.sequence : $0.endNS < $1.endNS
        }
        inFlight.removeAll { $0.endNS <= toNS }
        var settled: [UARTTimedDeliveryEvent] = []
        for frame in ready {
            let analysis = UARTFrameTimingModel.analyzeFrame(
                txValue: frame.txValue,
                txFormat: frame.txFormat,
                rxFormat: frame.rxFormat,
                wiringConnected: isEffectivelyConnected
            )
            let deliveredVal: UInt16? = analysis.delivered ? analysis.sampledValue : nil
            if let val = deliveredVal {
                receivedByNode[frame.targetNode, default: []].append(val)
            }
            let ev = UARTTimedDeliveryEvent(
                sequence: frame.sequence,
                sourceNode: frame.sourceNode,
                targetNode: frame.targetNode,
                timeNS: frame.endNS,
                txValue: frame.txValue,
                deliveredValue: deliveredVal,
                mismatch: analysis.mismatch,
                detail: analysis.detail
            )
            settled.append(ev)
            history.append(ev)
        }
        return settled
    }
}

/// 接线解析：只检查拓扑/板间连线是否联通某个 USART，绝不修改固件所使用的外设。
public struct UARTWiringCheckResult: Equatable, Sendable {
    public let firmwarePeripheral: String
    public let wiredPeripheral: String?
    public let txToRxCrossed: Bool
    public let isMiswired: Bool
    public let summary: String
}

public enum UARTWiringResolver {
    public static func evaluate(networkLink: BoardLink, topology: WiringTopology?, firmwarePeripheral: String) -> UARTWiringCheckResult {
        if let topology {
            let mcuNodes = topology.nodes.filter { $0.kind.boardProfile != nil }
            if mcuNodes.count == 2 {
                let idA = mcuNodes[0].id
                let idB = mcuNodes[1].id
                let pairs: [(port: String, tx: String, rx: String)] = [
                    ("usart1", "PA9", "PA10"),
                    ("usart2", "PA2", "PA3")
                ]
                func hasPair(_ n1: UUID, _ p1: String, _ n2: UUID, _ p2: String) -> Bool {
                    topology.nets.contains(where: { net in
                        net.endpoints.contains(where: { $0.nodeID == n1 && $0.portID == p1 })
                            && net.endpoints.contains(where: { $0.nodeID == n2 && $0.portID == p2 })
                    })
                }
                for p in pairs {
                    let hasTxToTx = hasPair(idA, p.tx, idB, p.tx)
                    let hasRxToRx = hasPair(idA, p.rx, idB, p.rx)
                    if hasTxToTx || hasRxToRx {
                        return UARTWiringCheckResult(
                            firmwarePeripheral: firmwarePeripheral,
                            wiredPeripheral: p.port,
                            txToRxCrossed: false,
                            isMiswired: true,
                            summary: "\(p.port.uppercased()) 接线错接（检测到 TX→TX 或 RX→RX 直连），固件外设仍为 \(firmwarePeripheral.uppercased())。"
                        )
                    }
                    let hasAB = hasPair(idA, p.tx, idB, p.rx)
                    let hasBA = hasPair(idB, p.tx, idA, p.rx)
                    if hasAB && hasBA {
                        let matchesFirmware = (p.port == firmwarePeripheral)
                        return UARTWiringCheckResult(
                            firmwarePeripheral: firmwarePeripheral,
                            wiredPeripheral: p.port,
                            txToRxCrossed: true,
                            isMiswired: !matchesFirmware,
                            summary: matchesFirmware
                                ? "\(p.port.uppercased()) TX↔RX 交叉连通且与固件外设一致。"
                                : "接线连在 \(p.port.uppercased())，但固件使用 \(firmwarePeripheral.uppercased())，不会改变固件外设也不会跨口转发。"
                        )
                    }
                }
                return UARTWiringCheckResult(
                    firmwarePeripheral: firmwarePeripheral,
                    wiredPeripheral: nil,
                    txToRxCrossed: false,
                    isMiswired: true,
                    summary: "拓扑中未建立有效的 UART TX↔RX 交叉连线。"
                )
            }
        }

        let wired: String?
        switch networkLink {
        case .uart1: wired = "usart1"
        case .uart2: wired = "usart2"
        default: wired = nil
        }
        let ok = (wired == firmwarePeripheral)
        return UARTWiringCheckResult(
            firmwarePeripheral: firmwarePeripheral,
            wiredPeripheral: wired,
            txToRxCrossed: wired != nil,
            isMiswired: !ok,
            summary: ok
                ? "\(firmwarePeripheral.uppercased()) 双板交叉直连。"
                : "当前接线为 \(wired?.uppercased() ?? "未连接")，固件使用 \(firmwarePeripheral.uppercased())，不转发报文。"
        )
    }
}

/// Renode `XYDMultiUARTTimingEndpoint.Snapshot()` 的单条帧事件记录。
public struct MultiMCUUartTimingEvent: Equatable, Sendable {
    public let sequence: Int
    public let timeNS: Int64
    public let sourceNode: String
    public let targetNode: String
    public let txHex: String
    public let rxHex: String
    public let txBaud: Int
    public let rxBaud: Int
    public let frameDurationNS: Int64
    public let status: String
}

/// Renode `XYDMultiUARTTimingEndpoint.Snapshot()` 的完整快照解析。
public struct MultiMCUUartTimingSnapshot: Equatable, Sendable {
    public let nodeCount: Int
    public let deliveredFrames: Int
    public let baudErrors: Int
    public let parityErrors: Int
    public let framingErrors: Int
    public let miswiredDrops: Int
    public let resetAborts: Int
    public let inFlightFrames: Int
    public let events: [MultiMCUUartTimingEvent]

    public static func parse(_ raw: String) throws -> MultiMCUUartTimingSnapshot {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("MULTIUART_TIMED ") else {
            throw LabFailure("无法解析多 MCU UART 时序快照：缺少 MULTIUART_TIMED 前缀。")
        }
        let segments = trimmed.components(separatedBy: "|")
        let headerParts = segments[0].split(separator: " ").map(String.init)
        guard headerParts.count == 9,
              let nodeCount = Int(headerParts[1]),
              let delivered = Int(headerParts[2]),
              let baudErr = Int(headerParts[3]),
              let parityErr = Int(headerParts[4]),
              let framingErr = Int(headerParts[5]),
              let miswired = Int(headerParts[6]),
              let resetAborts = Int(headerParts[7]),
              let inFlight = Int(headerParts[8]) else {
            throw LabFailure("无法解析多 MCU UART 时序快照头部：\(segments[0])")
        }
        var parsedEvents: [MultiMCUUartTimingEvent] = []
        for seg in segments.dropFirst() where !seg.isEmpty {
            let parts = seg.split(separator: " ").map(String.init)
            guard parts.count == 10,
                  let seq = Int(parts[0]),
                  let tNS = Int64(parts[1]),
                  let txBaud = Int(parts[6]),
                  let rxBaud = Int(parts[7]),
                  let frameNS = Int64(parts[8]) else {
                continue
            }
            parsedEvents.append(MultiMCUUartTimingEvent(
                sequence: seq,
                timeNS: tNS,
                sourceNode: parts[2],
                targetNode: parts[3],
                txHex: parts[4],
                rxHex: parts[5],
                txBaud: txBaud,
                rxBaud: rxBaud,
                frameDurationNS: frameNS,
                status: parts[9]
            ))
        }
        return MultiMCUUartTimingSnapshot(
            nodeCount: nodeCount,
            deliveredFrames: delivered,
            baudErrors: baudErr,
            parityErrors: parityErr,
            framingErrors: framingErr,
            miswiredDrops: miswired,
            resetAborts: resetAborts,
            inFlightFrames: inFlight,
            events: parsedEvents
        )
    }
}

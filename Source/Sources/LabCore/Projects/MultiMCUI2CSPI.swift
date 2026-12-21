import Foundation

// MARK: - MCU I²C / SPI 从机能力矩阵与启动前门禁（v0.38.4）

/// 多 MCU I²C 从机工作模式枚举。
public enum MultiMCUI2CSlaveMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case sevenBitAddress = "7bit_address"
    case clockStretching = "clock_stretching"
    case tenBitAddress = "10bit_address"
    case dualAddress = "dual_address"
    case generalCall = "general_call"
    case smbusAlert = "smbus_alert"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .sevenBitAddress: return "7-bit 从机地址应答"
        case .clockStretching: return "I²C 时钟拉伸（SCL 拉低保持）"
        case .tenBitAddress: return "10-bit 从机地址"
        case .dualAddress: return "双地址寄存器（OAR2）"
        case .generalCall: return "广播呼叫（General Call 0x00）"
        case .smbusAlert: return "SMBus Alert / PEC"
        }
    }
}

/// 多 MCU SPI 从机工作模式枚举。
public enum MultiMCUSPISlaveMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case standardFullDuplex8Bit = "full_duplex_8bit"
    case frame16Bit = "frame_16bit"
    case tiSynchronousMode = "ti_mode"
    case nssPulseMode = "nss_pulse"
    case hardwareCRC = "hardware_crc"
    case bidirectionalHalfDuplex = "bidirectional_half_duplex"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .standardFullDuplex8Bit: return "标准 8-bit 全双工从机（Mode 0–3）"
        case .frame16Bit: return "16-bit 数据帧从机（DFF=1）"
        case .tiSynchronousMode: return "TI 同步串行帧格式"
        case .nssPulseMode: return "硬件 NSS 脉冲模式"
        case .hardwareCRC: return "硬件 CRC 校验"
        case .bidirectionalHalfDuplex: return "单线双向半双工（BIDIMODE）"
        }
    }
}

/// 单个从机模式在指定 MCU 上的支持结论。
public enum MultiMCUSlaveCapabilitySupport: Equatable, Sendable {
    case supported(note: String)
    case unsupported(reason: String, protocolGap: String)

    public var isSupported: Bool {
        if case .supported = self { return true }
        return false
    }
}

/// STM32F407 与 STM32F103 的多 MCU I²C / SPI 从机能力确认矩阵。
/// 未支持的从机模式必须在启动前显式告知并阻止静默降级。
public enum MultiMCUSlaveCapabilityMatrix {
    public static func i2cSlaveSupport(profile: BoardProfile, mode: MultiMCUI2CSlaveMode) -> MultiMCUSlaveCapabilitySupport {
        switch (profile, mode) {
        case (.xyd407, .sevenBitAddress), (.mini103, .sevenBitAddress):
            return .supported(note: "\(profile.name) 支持 I2C1 7-bit 从机地址应答、Repeated START 与开漏线建模。")
        case (.xyd407, .clockStretching), (.mini103, .clockStretching):
            return .supported(note: "\(profile.name) 支持 I2C1 从机时钟拉伸（SCL 开漏拉低保持，直至从机释放数据字节）。")
        case (_, .tenBitAddress):
            return .unsupported(
                reason: "\(profile.name) 当前多 MCU I²C 网络未支持 10-bit 从机地址模式。",
                protocolGap: "I²C 10-bit 寻址（ADDMODE=1）需按协议单独交付，当前版本仅开放 7-bit 地址。"
            )
        case (_, .dualAddress):
            return .unsupported(
                reason: "\(profile.name) 当前多 MCU I²C 网络未支持双地址（OAR2 ENDUAL=1）从机模式。",
                protocolGap: "I²C OAR2 双地址监听需按协议单独交付。"
            )
        case (_, .generalCall):
            return .unsupported(
                reason: "\(profile.name) 当前多 MCU I²C 网络未支持 0x00 广播呼叫（ENGC=1）从机模式。",
                protocolGap: "I²C General Call 广播应答需按协议单独交付。"
            )
        case (_, .smbusAlert):
            return .unsupported(
                reason: "\(profile.name) 当前多 MCU I²C 网络未支持 SMBus Alert / 硬件 PEC 从机模式。",
                protocolGap: "SMBus 协议扩展需单独交付。"
            )
        }
    }

    public static func spiSlaveSupport(profile: BoardProfile, mode: MultiMCUSPISlaveMode) -> MultiMCUSlaveCapabilitySupport {
        switch (profile, mode) {
        case (.xyd407, .standardFullDuplex8Bit), (.mini103, .standardFullDuplex8Bit):
            return .supported(note: "\(profile.name) 支持 SPI1 8-bit 全双工从机（CPOL/CPHA Mode 0–3，独立 CS 片选）。")
        case (_, .frame16Bit):
            return .unsupported(
                reason: "\(profile.name) 当前多 MCU SPI 网络未支持 16-bit 数据帧从机模式（DFF=1）。",
                protocolGap: "SPI 16-bit 帧宽需按协议单独交付，当前版本仅开放 8-bit 全双工。"
            )
        case (.mini103, .tiSynchronousMode):
            return .unsupported(
                reason: "STM32F103C8T6 硬件 SPI1 不具备 TI 同步帧模式，且多 MCU SPI 网络未开放该模式。",
                protocolGap: "TI 帧格式需在 F407 侧按协议单独交付。"
            )
        case (.xyd407, .tiSynchronousMode):
            return .unsupported(
                reason: "STM32F407 当前多 MCU SPI 网络未支持 TI 同步帧从机模式（FRF=1）。",
                protocolGap: "SPI TI 同步帧格式需按协议单独交付。"
            )
        case (_, .nssPulseMode):
            return .unsupported(
                reason: "\(profile.name) 当前多 MCU SPI 网络未支持硬件 NSS 脉冲从机模式。",
                protocolGap: "硬件 NSS 脉冲时序需按协议单独交付。"
            )
        case (_, .hardwareCRC):
            return .unsupported(
                reason: "\(profile.name) 当前多 MCU SPI 网络未支持硬件 CRC 多项式校验从机模式（CRCEN=1）。",
                protocolGap: "SPI 硬件 CRC 需按协议单独交付。"
            )
        case (_, .bidirectionalHalfDuplex):
            return .unsupported(
                reason: "\(profile.name) 当前多 MCU SPI 网络未支持单线双向半双工从机模式（BIDIMODE=1）。",
                protocolGap: "SPI 单线双向半双工需按协议单独交付。"
            )
        }
    }

    public static func capabilitySummaryText() -> String {
        "I²C1（F407/F103）：支持 7-bit 单主多从、地址应答、Repeated START、开漏线与时钟拉伸；10-bit/双地址/General Call/SMBus 启动前拦截。SPI1（F407/F103）：支持 8-bit 全双工 Mode 0–3 与独立 CS；16-bit/TI/NSS脉冲/硬件CRC/半双工启动前拦截。"
    }
}

/// 启动前从机能力或拓扑约束错误（确保未支持的从机模式在启动前明确告知）。
public struct MultiMCUSlaveCapabilityError: Error, LocalizedError, Equatable, Sendable {
    public let busKind: String
    public let nodeName: String
    public let profile: BoardProfile
    public let requestedMode: String
    public let reason: String
    public let protocolGap: String

    public init(
        busKind: String,
        nodeName: String,
        profile: BoardProfile,
        requestedMode: String,
        reason: String,
        protocolGap: String
    ) {
        self.busKind = busKind
        self.nodeName = nodeName
        self.profile = profile
        self.requestedMode = requestedMode
        self.reason = reason
        self.protocolGap = protocolGap
    }

    public var errorDescription: String? {
        "启动前拦截（\(busKind) · \(nodeName) / \(profile.name)）：请求了未支持的从机模式「\(requestedMode)」。\(reason) \(protocolGap)"
    }
}

// MARK: - 独立多 MCU I²C 网络模型（单主多从、开漏线、地址应答、Repeated START、时钟拉伸）

public enum MultiMCUI2CRole: String, Codable, CaseIterable, Sendable {
    case master = "master"
    case slave = "slave"

    public var title: String {
        self == .master ? "I²C 主机" : "I²C 从机"
    }
}

/// I²C 开漏双线（SCL / SDA）电气状态：任意节点拉低即呈低电平，仅在外部上拉有效且无人拉低时为高电平。
public struct MultiMCUI2COpenDrainLine: Equatable, Sendable {
    public var sclPullUpEnabled: Bool
    public var sdaPullUpEnabled: Bool
    public var sclHeldLowBy: Set<Int>
    public var sdaHeldLowBy: Set<Int>

    public init(
        sclPullUpEnabled: Bool = true,
        sdaPullUpEnabled: Bool = true,
        sclHeldLowBy: Set<Int> = [],
        sdaHeldLowBy: Set<Int> = []
    ) {
        self.sclPullUpEnabled = sclPullUpEnabled
        self.sdaPullUpEnabled = sdaPullUpEnabled
        self.sclHeldLowBy = sclHeldLowBy
        self.sdaHeldLowBy = sdaHeldLowBy
    }

    public var sclHigh: Bool { sclPullUpEnabled && sclHeldLowBy.isEmpty }
    public var sdaHigh: Bool { sdaPullUpEnabled && sdaHeldLowBy.isEmpty }
    public var isBusIdleHigh: Bool { sclHigh && sdaHigh }
}

/// I²C 网络节点配置。
public struct MultiMCUI2CNodeConfig: Codable, Equatable, Sendable {
    public let nodeIndex: Int
    public let nodeName: String
    public let profile: BoardProfile
    public let role: MultiMCUI2CRole
    public let address7Bit: UInt8?
    public let slaveModes: [MultiMCUI2CSlaveMode]
    public let clockStretchUS: UInt64
    public let initialSeed: UInt8

    public init(
        nodeIndex: Int,
        nodeName: String,
        profile: BoardProfile,
        role: MultiMCUI2CRole,
        address7Bit: UInt8? = nil,
        slaveModes: [MultiMCUI2CSlaveMode] = [.sevenBitAddress],
        clockStretchUS: UInt64 = 0,
        initialSeed: UInt8 = 0x10
    ) {
        self.nodeIndex = nodeIndex
        self.nodeName = nodeName
        self.profile = profile
        self.role = role
        self.address7Bit = address7Bit
        self.slaveModes = slaveModes
        self.clockStretchUS = clockStretchUS
        self.initialSeed = initialSeed
    }
}

public enum MultiMCUI2CEventKind: String, Codable, Equatable, Sendable {
    case start = "START"
    case repeatedStart = "RSTART"
    case addressWrite = "ADDR_W"
    case addressRead = "ADDR_R"
    case dataWrite = "DATA_W"
    case dataRead = "DATA_R"
    case clockStretch = "STRETCH"
    case stop = "STOP"
    case duplicateAddressConflict = "DUP_ADDR"
    case openDrainFault = "OD_FAULT"
}

public struct MultiMCUI2CCaptureEvent: Equatable, Sendable {
    public let sequence: Int
    public let timeUS: UInt64
    public let kind: MultiMCUI2CEventKind
    public let sourceNode: String
    public let targetAddress: UInt8?
    public let byte: UInt8?
    public let acked: Bool?
    public let detail: String
}

public struct MultiMCUI2CSlaveBufferSnapshot: Equatable, Sendable {
    public let nodeIndex: Int
    public let nodeName: String
    public let address7Bit: UInt8
    public let txGeneratedBytes: [UInt8]
    public let rxReceivedBytes: [UInt8]
    public let ackCount: Int
    public let clockStretchCount: Int
}

public struct MultiMCUI2CTransferResult: Equatable, Sendable {
    public let targetAddress: UInt8
    public let repeatedStartUsed: Bool
    public let acked: Bool
    public let duplicateAddressConflict: Bool
    public let openDrainValid: Bool
    public let clockStretchCount: Int
    public let totalStretchUS: UInt64
    public let masterTxBuffer: [UInt8]
    public let masterRxBuffer: [UInt8]
    public let slaveSnapshots: [MultiMCUI2CSlaveBufferSnapshot]
    public let events: [MultiMCUI2CCaptureEvent]
}

/// 独立多 MCU I²C 网络仿真器：覆盖单主多从、7-bit 地址应答/无应答、重复地址冲突、
/// Repeated START、开漏线校验、从机时钟拉伸与递增数据缓冲区/抓包核对。
public struct MultiMCUI2CNetworkSimulator: Sendable {
    public private(set) var nodes: [MultiMCUI2CNodeConfig]
    public private(set) var line: MultiMCUI2COpenDrainLine
    public private(set) var virtualTimeUS: UInt64 = 0
    private var nextSeq: Int = 1
    private var slaveNextByte: [Int: UInt8] = [:]
    private var slaveTxHistory: [Int: [UInt8]] = [:]
    private var slaveRxHistory: [Int: [UInt8]] = [:]
    private var slaveAckCounts: [Int: Int] = [:]
    private var slaveStretchCounts: [Int: Int] = [:]

    /// 初始化并执行启动前从机能力门禁校验。
    public init(nodes: [MultiMCUI2CNodeConfig], pullUpEnabled: Bool = true) throws {
        guard (2...4).contains(nodes.count) else {
            throw LabFailure("多 MCU I²C 网络需要 2–4 个节点。")
        }
        let masters = nodes.filter { $0.role == .master }
        guard masters.count == 1 else {
            throw LabFailure("多 MCU I²C 网络当前为单主多从模式，必须配置恰好 1 个主机（当前 \(masters.count) 个）。")
        }
        for node in nodes where node.role == .slave {
            guard let addr = node.address7Bit, (0x08...0x77).contains(addr) else {
                throw LabFailure("I²C 从机「\(node.nodeName)」需要有效的 7-bit 地址（0x08–0x77）。")
            }
            for mode in node.slaveModes {
                let support = MultiMCUSlaveCapabilityMatrix.i2cSlaveSupport(profile: node.profile, mode: mode)
                if case .unsupported(let reason, let gap) = support {
                    throw MultiMCUSlaveCapabilityError(
                        busKind: "I²C1",
                        nodeName: node.nodeName,
                        profile: node.profile,
                        requestedMode: mode.title,
                        reason: reason,
                        protocolGap: gap
                    )
                }
            }
            if node.clockStretchUS > 0 && !node.slaveModes.contains(.clockStretching) {
                let support = MultiMCUSlaveCapabilityMatrix.i2cSlaveSupport(profile: node.profile, mode: .clockStretching)
                if case .unsupported(let reason, let gap) = support {
                    throw MultiMCUSlaveCapabilityError(
                        busKind: "I²C1",
                        nodeName: node.nodeName,
                        profile: node.profile,
                        requestedMode: MultiMCUI2CSlaveMode.clockStretching.title,
                        reason: reason,
                        protocolGap: gap
                    )
                }
            }
        }
        self.nodes = nodes
        self.line = MultiMCUI2COpenDrainLine(sclPullUpEnabled: pullUpEnabled, sdaPullUpEnabled: pullUpEnabled)
        for node in nodes where node.role == .slave {
            slaveNextByte[node.nodeIndex] = node.initialSeed
            slaveTxHistory[node.nodeIndex] = []
            slaveRxHistory[node.nodeIndex] = []
            slaveAckCounts[node.nodeIndex] = 0
            slaveStretchCounts[node.nodeIndex] = 0
        }
    }

    public mutating func setPullUp(scl: Bool, sda: Bool) {
        line.sclPullUpEnabled = scl
        line.sdaPullUpEnabled = sda
    }

    /// 执行主机写寄存器偏移 + Repeated START + 连续读取从机生成的递增字节序列。
    public mutating func masterWriteThenRepeatedStartRead(
        address: UInt8,
        registerOffset: UInt8,
        readCount: Int
    ) -> MultiMCUI2CTransferResult {
        executeMasterTransaction(address: address, writeBytes: [registerOffset], readCount: readCount, useRepeatedStart: true)
    }

    /// 执行主机直接读取从机生成的递增字节序列（START -> ADDR+R -> DATA... -> STOP）。
    public mutating func masterReadIncrementing(address: UInt8, count: Int) -> MultiMCUI2CTransferResult {
        executeMasterTransaction(address: address, writeBytes: [], readCount: count, useRepeatedStart: false)
    }

    private mutating func appendEvent(
        into events: inout [MultiMCUI2CCaptureEvent],
        kind: MultiMCUI2CEventKind,
        source: String,
        address: UInt8? = nil,
        byte: UInt8? = nil,
        acked: Bool? = nil,
        detail: String
    ) {
        events.append(MultiMCUI2CCaptureEvent(
            sequence: nextSeq,
            timeUS: virtualTimeUS,
            kind: kind,
            sourceNode: source,
            targetAddress: address,
            byte: byte,
            acked: acked,
            detail: detail
        ))
        nextSeq += 1
    }

    private func buildSlaveSnapshots() -> [MultiMCUI2CSlaveBufferSnapshot] {
        nodes.compactMap { node in
            guard node.role == .slave, let addr = node.address7Bit else { return nil }
            return MultiMCUI2CSlaveBufferSnapshot(
                nodeIndex: node.nodeIndex,
                nodeName: node.nodeName,
                address7Bit: addr,
                txGeneratedBytes: slaveTxHistory[node.nodeIndex] ?? [],
                rxReceivedBytes: slaveRxHistory[node.nodeIndex] ?? [],
                ackCount: slaveAckCounts[node.nodeIndex] ?? 0,
                clockStretchCount: slaveStretchCounts[node.nodeIndex] ?? 0
            )
        }
    }

    private mutating func executeMasterTransaction(
        address: UInt8,
        writeBytes: [UInt8],
        readCount: Int,
        useRepeatedStart: Bool
    ) -> MultiMCUI2CTransferResult {
        let master = nodes.first(where: { $0.role == .master })!
        var events: [MultiMCUI2CCaptureEvent] = []
        var masterRx: [UInt8] = []
        var stretchCount = 0
        var totalStretchUS: UInt64 = 0

        guard line.isBusIdleHigh else {
            appendEvent(
                into: &events,
                kind: .openDrainFault,
                source: master.nodeName,
                address: address,
                acked: false,
                detail: "开漏总线空闲电平异常（SCL=\(line.sclHigh ? "H" : "L") SDA=\(line.sdaHigh ? "H" : "L")），缺少上拉或线路被持续拉低。"
            )
            return MultiMCUI2CTransferResult(
                targetAddress: address,
                repeatedStartUsed: false,
                acked: false,
                duplicateAddressConflict: false,
                openDrainValid: false,
                clockStretchCount: 0,
                totalStretchUS: 0,
                masterTxBuffer: writeBytes,
                masterRxBuffer: [],
                slaveSnapshots: buildSlaveSnapshots(),
                events: events
            )
        }

        // 1. START（开漏拉低 SDA 再拉低 SCL）
        line.sdaHeldLowBy.insert(master.nodeIndex)
        virtualTimeUS += 5
        appendEvent(into: &events, kind: .start, source: master.nodeName, detail: "START (SDA 下降沿，开漏有效)")
        line.sclHeldLowBy.insert(master.nodeIndex)

        let matchingSlaves = nodes.filter { $0.role == .slave && $0.address7Bit == address }

        // 2. 检查重复从机地址冲突（同一 7-bit 地址存在 >= 2 个从机同时应答并拉低 SDA）
        if matchingSlaves.count >= 2 {
            let names = matchingSlaves.map(\.nodeName).joined(separator: "+")
            for s in matchingSlaves { line.sdaHeldLowBy.insert(s.nodeIndex) }
            virtualTimeUS += 90
            appendEvent(
                into: &events,
                kind: .duplicateAddressConflict,
                source: names,
                address: address,
                acked: false,
                detail: "重复从机地址冲突：0x\(String(format: "%02X", address)) 同时匹配 \(names)，总线拒绝静默裁决。"
            )
            for s in matchingSlaves { line.sdaHeldLowBy.remove(s.nodeIndex) }
            line.sclHeldLowBy.remove(master.nodeIndex)
            line.sdaHeldLowBy.remove(master.nodeIndex)
            virtualTimeUS += 5
            appendEvent(into: &events, kind: .stop, source: master.nodeName, detail: "STOP (冲突中止)")
            return MultiMCUI2CTransferResult(
                targetAddress: address,
                repeatedStartUsed: false,
                acked: false,
                duplicateAddressConflict: true,
                openDrainValid: true,
                clockStretchCount: 0,
                totalStretchUS: 0,
                masterTxBuffer: writeBytes,
                masterRxBuffer: [],
                slaveSnapshots: buildSlaveSnapshots(),
                events: events
            )
        }

        // 3. 无从机应答（NACK）
        guard let slave = matchingSlaves.first else {
            virtualTimeUS += 90
            let addrKind: MultiMCUI2CEventKind = writeBytes.isEmpty ? .addressRead : .addressWrite
            let addrByte = (address << 1) | (writeBytes.isEmpty ? 1 : 0)
            appendEvent(
                into: &events,
                kind: addrKind,
                source: master.nodeName,
                address: address,
                byte: addrByte,
                acked: false,
                detail: "地址 0x\(String(format: "%02X", address)) 无从机应答（NACK）"
            )
            line.sclHeldLowBy.remove(master.nodeIndex)
            line.sdaHeldLowBy.remove(master.nodeIndex)
            virtualTimeUS += 5
            appendEvent(into: &events, kind: .stop, source: master.nodeName, detail: "STOP (NACK 结束)")
            return MultiMCUI2CTransferResult(
                targetAddress: address,
                repeatedStartUsed: false,
                acked: false,
                duplicateAddressConflict: false,
                openDrainValid: true,
                clockStretchCount: 0,
                totalStretchUS: 0,
                masterTxBuffer: writeBytes,
                masterRxBuffer: [],
                slaveSnapshots: buildSlaveSnapshots(),
                events: events
            )
        }

        // 4. 若有写阶段（寄存器偏移），执行 ADDR+W -> DATA_W -> Repeated START
        var repeatedStartHappened = false
        if !writeBytes.isEmpty {
            virtualTimeUS += 90
            slaveAckCounts[slave.nodeIndex, default: 0] += 1
            appendEvent(
                into: &events,
                kind: .addressWrite,
                source: master.nodeName,
                address: address,
                byte: address << 1,
                acked: true,
                detail: "ADDR+W 0x\(String(format: "%02X", address)) -> \(slave.nodeName) ACK"
            )
            for b in writeBytes {
                virtualTimeUS += 90
                slaveRxHistory[slave.nodeIndex, default: []].append(b)
                slaveAckCounts[slave.nodeIndex, default: 0] += 1
                appendEvent(
                    into: &events,
                    kind: .dataWrite,
                    source: master.nodeName,
                    address: address,
                    byte: b,
                    acked: true,
                    detail: "WRITE 0x\(String(format: "%02X", b)) -> \(slave.nodeName) ACK"
                )
            }
            if useRepeatedStart && readCount > 0 {
                repeatedStartHappened = true
                virtualTimeUS += 5
                appendEvent(
                    into: &events,
                    kind: .repeatedStart,
                    source: master.nodeName,
                    address: address,
                    detail: "Repeated START（不释放总线直接切换读方向）"
                )
            }
        }

        // 5. 读阶段：ADDR+R -> [时钟拉伸] -> 连续读取从机生成的递增数据
        if readCount > 0 {
            virtualTimeUS += 90
            slaveAckCounts[slave.nodeIndex, default: 0] += 1
            appendEvent(
                into: &events,
                kind: .addressRead,
                source: master.nodeName,
                address: address,
                byte: (address << 1) | 1,
                acked: true,
                detail: "ADDR+R 0x\(String(format: "%02X", address)) -> \(slave.nodeName) ACK"
            )

            for i in 0..<readCount {
                if slave.clockStretchUS > 0 && slave.slaveModes.contains(.clockStretching) {
                    line.sclHeldLowBy.insert(slave.nodeIndex)
                    virtualTimeUS += slave.clockStretchUS
                    stretchCount += 1
                    totalStretchUS += slave.clockStretchUS
                    slaveStretchCounts[slave.nodeIndex, default: 0] += 1
                    appendEvent(
                        into: &events,
                        kind: .clockStretch,
                        source: slave.nodeName,
                        address: address,
                        detail: "\(slave.nodeName) 拉低 SCL 进行时钟拉伸 \(slave.clockStretchUS) us"
                    )
                    line.sclHeldLowBy.remove(slave.nodeIndex)
                }

                let val = slaveNextByte[slave.nodeIndex] ?? slave.initialSeed
                slaveNextByte[slave.nodeIndex] = val &+ 1
                slaveTxHistory[slave.nodeIndex, default: []].append(val)
                masterRx.append(val)
                let masterAck = (i + 1 < readCount)
                virtualTimeUS += 90
                appendEvent(
                    into: &events,
                    kind: .dataRead,
                    source: slave.nodeName,
                    address: address,
                    byte: val,
                    acked: masterAck,
                    detail: "READ 0x\(String(format: "%02X", val)) <- \(slave.nodeName) (\(masterAck ? "主机 ACK" : "主机 NACK 末字节"))"
                )
            }
        }

        // 6. STOP（释放 SCL 再释放 SDA，恢复开漏空闲高电平）
        line.sclHeldLowBy.remove(master.nodeIndex)
        line.sdaHeldLowBy.remove(master.nodeIndex)
        virtualTimeUS += 5
        appendEvent(into: &events, kind: .stop, source: master.nodeName, detail: "STOP (开漏总线恢复空闲高电平)")

        return MultiMCUI2CTransferResult(
            targetAddress: address,
            repeatedStartUsed: repeatedStartHappened,
            acked: true,
            duplicateAddressConflict: false,
            openDrainValid: line.isBusIdleHigh,
            clockStretchCount: stretchCount,
            totalStretchUS: totalStretchUS,
            masterTxBuffer: writeBytes,
            masterRxBuffer: masterRx,
            slaveSnapshots: buildSlaveSnapshots(),
            events: events
        )
    }
}

// MARK: - 独立多 MCU SPI 网络模型（SCK/MOSI/MISO/各自 CS 与 CPOL/CPHA Mode 0–3）

public enum MultiMCUSPIRole: String, Codable, CaseIterable, Sendable {
    case master = "master"
    case slave = "slave"

    public var title: String {
        self == .master ? "SPI 主机" : "SPI 从机"
    }
}

public enum MultiMCUSPIMode: Int, Codable, CaseIterable, Sendable, Identifiable {
    case mode0 = 0
    case mode1 = 1
    case mode2 = 2
    case mode3 = 3

    public var id: Int { rawValue }
    public var cpol: Bool { rawValue == 2 || rawValue == 3 }
    public var cpha: Bool { rawValue == 1 || rawValue == 3 }

    public var title: String {
        "Mode \(rawValue) (CPOL=\(cpol ? 1 : 0), CPHA=\(cpha ? 1 : 0))"
    }
}

/// SPI 四线显式引脚绑定（每节点独立绑定 SCK、MOSI、MISO 与各自 CS）。
public struct MultiMCUSPIPinBinding: Codable, Equatable, Sendable {
    public let sckPin: String
    public let mosiPin: String
    public let misoPin: String
    public let csPin: String

    public init(sckPin: String = "PA5", mosiPin: String = "PA7", misoPin: String = "PA6", csPin: String = "PA4") {
        self.sckPin = sckPin
        self.mosiPin = mosiPin
        self.misoPin = misoPin
        self.csPin = csPin
    }
}

/// SPI 网络节点配置。
public struct MultiMCUSPINodeConfig: Codable, Equatable, Sendable {
    public let nodeIndex: Int
    public let nodeName: String
    public let profile: BoardProfile
    public let role: MultiMCUSPIRole
    public let mode: MultiMCUSPIMode
    public let pins: MultiMCUSPIPinBinding
    public let csChannel: Int?
    public let slaveModes: [MultiMCUSPISlaveMode]
    public let initialSeed: UInt8

    public init(
        nodeIndex: Int,
        nodeName: String,
        profile: BoardProfile,
        role: MultiMCUSPIRole,
        mode: MultiMCUSPIMode = .mode0,
        pins: MultiMCUSPIPinBinding = MultiMCUSPIPinBinding(),
        csChannel: Int? = nil,
        slaveModes: [MultiMCUSPISlaveMode] = [.standardFullDuplex8Bit],
        initialSeed: UInt8 = 0x40
    ) {
        self.nodeIndex = nodeIndex
        self.nodeName = nodeName
        self.profile = profile
        self.role = role
        self.mode = mode
        self.pins = pins
        self.csChannel = csChannel
        self.slaveModes = slaveModes
        self.initialSeed = initialSeed
    }
}

public struct MultiMCUSPISlaveBufferSnapshot: Equatable, Sendable {
    public let nodeIndex: Int
    public let nodeName: String
    public let csChannel: Int
    public let mode: MultiMCUSPIMode
    public let txGeneratedBytes: [UInt8]
    public let rxReceivedBytes: [UInt8]
}

public struct MultiMCUSPICaptureFrame: Equatable, Sendable {
    public let sequence: Int
    public let timeUS: UInt64
    public let assertedCSChannels: [Int]
    public let selectedSlaveNames: [String]
    public let masterMode: MultiMCUSPIMode
    public let mosiBytes: [UInt8]
    public let misoBytes: [UInt8]
    public let wrongCSUnaddressed: Bool
    public let modeMismatchDetected: Bool
    public let dualCSContentionDetected: Bool
    public let detail: String
}

public struct MultiMCUSPITransferResult: Equatable, Sendable {
    public let assertedCSChannels: [Int]
    public let selectedSlaveIndices: [Int]
    public let masterTxBuffer: [UInt8]
    public let masterRxBuffer: [UInt8]
    public let slaveSnapshots: [MultiMCUSPISlaveBufferSnapshot]
    public let wrongCSUnaddressed: Bool
    public let modeMismatchDetected: Bool
    public let dualCSContentionDetected: Bool
    public let capture: MultiMCUSPICaptureFrame
}

/// 独立多 MCU SPI 网络仿真器：显式绑定 SCK/MOSI/MISO/各自 CS 与 CPOL/CPHA Mode 0–3；
/// 覆盖主机读取从机递增数据、错误片选、模式不匹配与双从机同时选中（MISO 总线竞争）。
public struct MultiMCUSPINetworkSimulator: Sendable {
    public private(set) var nodes: [MultiMCUSPINodeConfig]
    public private(set) var virtualTimeUS: UInt64 = 0
    private var nextSeq: Int = 1
    private var slaveNextByte: [Int: UInt8] = [:]
    private var slaveTxHistory: [Int: [UInt8]] = [:]
    private var slaveRxHistory: [Int: [UInt8]] = [:]

    /// 初始化并执行启动前 SPI 从机能力门禁与四线绑定校验。
    public init(nodes: [MultiMCUSPINodeConfig]) throws {
        guard (2...4).contains(nodes.count) else {
            throw LabFailure("多 MCU SPI 网络需要 2–4 个节点。")
        }
        let masters = nodes.filter { $0.role == .master }
        guard masters.count == 1 else {
            throw LabFailure("多 MCU SPI 网络必须配置恰好 1 个主机（当前 \(masters.count) 个）。")
        }
        for node in nodes {
            guard !node.pins.sckPin.isEmpty, !node.pins.mosiPin.isEmpty,
                  !node.pins.misoPin.isEmpty, !node.pins.csPin.isEmpty else {
                throw LabFailure("SPI 节点「\(node.nodeName)」必须显式绑定 SCK、MOSI、MISO 与 CS 引脚。")
            }
            if node.role == .slave {
                guard let cs = node.csChannel, cs >= 0 else {
                    throw LabFailure("SPI 从机「\(node.nodeName)」必须绑定独立的 CS 通道编号。")
                }
                for mode in node.slaveModes {
                    let support = MultiMCUSlaveCapabilityMatrix.spiSlaveSupport(profile: node.profile, mode: mode)
                    if case .unsupported(let reason, let gap) = support {
                        throw MultiMCUSlaveCapabilityError(
                            busKind: "SPI1",
                            nodeName: node.nodeName,
                            profile: node.profile,
                            requestedMode: mode.title,
                            reason: reason,
                            protocolGap: gap
                        )
                    }
                }
            }
        }
        self.nodes = nodes
        for node in nodes where node.role == .slave {
            slaveNextByte[node.nodeIndex] = node.initialSeed
            slaveTxHistory[node.nodeIndex] = []
            slaveRxHistory[node.nodeIndex] = []
        }
    }

    private func buildSlaveSnapshots() -> [MultiMCUSPISlaveBufferSnapshot] {
        nodes.compactMap { node in
            guard node.role == .slave, let cs = node.csChannel else { return nil }
            return MultiMCUSPISlaveBufferSnapshot(
                nodeIndex: node.nodeIndex,
                nodeName: node.nodeName,
                csChannel: cs,
                mode: node.mode,
                txGeneratedBytes: slaveTxHistory[node.nodeIndex] ?? [],
                rxReceivedBytes: slaveRxHistory[node.nodeIndex] ?? []
            )
        }
    }

    /// 模拟 CPOL/CPHA 不匹配导致的采样相位偏移或极性错位（确定性非零错位，便于核对失配）。
    private static func distortForModeMismatch(_ value: UInt8, masterMode: MultiMCUSPIMode, slaveMode: MultiMCUSPIMode) -> UInt8 {
        var out = value
        if masterMode.cpha != slaveMode.cpha {
            // 相位差半个周期：右移一位引入位偏移错采
            out = (out >> 1) | 0x80
        }
        if masterMode.cpol != slaveMode.cpol {
            // 极性相反导致首沿错采
            out ^= 0x55
        }
        return out == value ? (value ^ 0x01) : out
    }

    /// 发起一次 SPI 主机传输，显式指定本次拉低选中的 CS 通道集合。
    public mutating func transfer(
        assertedCSChannels: Set<Int>,
        masterTxBytes: [UInt8]
    ) -> MultiMCUSPITransferResult {
        let master = nodes.first(where: { $0.role == .master })!
        let sortedCS = assertedCSChannels.sorted()
        let selectedSlaves = nodes.filter { node in
            node.role == .slave && node.csChannel.map { assertedCSChannels.contains($0) } == true
        }
        virtualTimeUS += UInt64(max(1, masterTxBytes.count) * 8)

        var masterRx: [UInt8] = []
        masterRx.reserveCapacity(masterTxBytes.count)
        let wrongCS = selectedSlaves.isEmpty
        let dualCS = selectedSlaves.count >= 2
        let modeMismatch = selectedSlaves.contains { $0.mode != master.mode }

        if wrongCS {
            // 错误片选：无任何从机被选中，MISO 呈高阻上拉 0xFF，不推进任何从机缓冲区
            masterRx = Array(repeating: 0xFF, count: masterTxBytes.count)
        } else if dualCS {
            // 双从机同时选中：MISO 推挽线发生总线竞争，显式标记冲突且读取结果被竞争污染
            for txByte in masterTxBytes {
                var contendedByte: UInt8 = 0xFF
                for slave in selectedSlaves {
                    let sByte = slaveNextByte[slave.nodeIndex] ?? slave.initialSeed
                    slaveNextByte[slave.nodeIndex] = sByte &+ 1
                    slaveTxHistory[slave.nodeIndex, default: []].append(sByte)
                    slaveRxHistory[slave.nodeIndex, default: []].append(txByte)
                    contendedByte &= sByte
                }
                masterRx.append(contendedByte ^ 0xA5)
            }
        } else if let slave = selectedSlaves.first {
            for txByte in masterTxBytes {
                let sByte = slaveNextByte[slave.nodeIndex] ?? slave.initialSeed
                slaveNextByte[slave.nodeIndex] = sByte &+ 1
                slaveTxHistory[slave.nodeIndex, default: []].append(sByte)
                if slave.mode == master.mode {
                    slaveRxHistory[slave.nodeIndex, default: []].append(txByte)
                    masterRx.append(sByte)
                } else {
                    slaveRxHistory[slave.nodeIndex, default: []].append(
                        Self.distortForModeMismatch(txByte, masterMode: master.mode, slaveMode: slave.mode)
                    )
                    masterRx.append(
                        Self.distortForModeMismatch(sByte, masterMode: master.mode, slaveMode: slave.mode)
                    )
                }
            }
        }

        let detail: String
        if wrongCS {
            detail = "错误片选（CS=\(sortedCS) 未命中任何从机），MISO 浮空 0xFF。"
        } else if dualCS {
            let names = selectedSlaves.map(\.nodeName).joined(separator: "+")
            detail = "双从机同时选中（CS=\(sortedCS) -> \(names)），触发 MISO 总线竞争。"
        } else if modeMismatch, let slave = selectedSlaves.first {
            detail = "SPI 模式不匹配：主机 \(master.mode.title) vs 从机 \(slave.nodeName) \(slave.mode.title)，采样错位。"
        } else if let slave = selectedSlaves.first {
            detail = "正常全双工（\(master.mode.title) · CS=\(sortedCS) -> \(slave.nodeName)），读取 \(masterRx.count) 字节递增数据。"
        } else {
            detail = "空传输。"
        }

        let frame = MultiMCUSPICaptureFrame(
            sequence: nextSeq,
            timeUS: virtualTimeUS,
            assertedCSChannels: sortedCS,
            selectedSlaveNames: selectedSlaves.map(\.nodeName),
            masterMode: master.mode,
            mosiBytes: masterTxBytes,
            misoBytes: masterRx,
            wrongCSUnaddressed: wrongCS,
            modeMismatchDetected: modeMismatch,
            dualCSContentionDetected: dualCS,
            detail: detail
        )
        nextSeq += 1

        return MultiMCUSPITransferResult(
            assertedCSChannels: sortedCS,
            selectedSlaveIndices: selectedSlaves.map(\.nodeIndex),
            masterTxBuffer: masterTxBytes,
            masterRxBuffer: masterRx,
            slaveSnapshots: buildSlaveSnapshots(),
            wrongCSUnaddressed: wrongCS,
            modeMismatchDetected: modeMismatch,
            dualCSContentionDetected: dualCS,
            capture: frame
        )
    }
}

// MARK: - Renode 跨机 I²C / SPI 详细抓包快照解析（MULTII2C_ / MULTISPI_）

public struct MultiMCUI2CDetailedEvent: Equatable, Sendable {
    public let sequence: Int
    public let timeNS: Int64
    public let source: String
    public let address7Bit: UInt8
    public let repeatedStart: Bool
    public let acked: Bool
    public let duplicateConflict: Bool
    public let stretchedUS: Int
    public let payloadHex: String
}

public struct MultiMCUI2CDetailedSnapshot: Equatable, Sendable {
    public let nodeCount: Int
    public let totalTransactions: Int
    public let repeatedStarts: Int
    public let ackCount: Int
    public let nackCount: Int
    public let duplicateAddressConflicts: Int
    public let clockStretches: Int
    public let openDrainFaults: Int
    public let events: [MultiMCUI2CDetailedEvent]

    public static func parse(_ line: String) throws -> MultiMCUI2CDetailedSnapshot {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard let header = parts.first else {
            throw LabFailure("多 MCU I²C 快照为空。")
        }
        let cols = header.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard cols.count >= 9, cols[0] == "MULTII2C_",
              let nodeCount = Int(cols[1]),
              let totalTxns = Int(cols[2]),
              let repeatedStarts = Int(cols[3]),
              let ackCount = Int(cols[4]),
              let nackCount = Int(cols[5]),
              let dupConflicts = Int(cols[6]),
              let stretches = Int(cols[7]),
              let odFaults = Int(cols[8]) else {
            throw LabFailure("多 MCU I²C 快照头解析失败：\(header)")
        }
        var events: [MultiMCUI2CDetailedEvent] = []
        for raw in parts.dropFirst() where !raw.isEmpty {
            let f = raw.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard f.count >= 9,
                  let seq = Int(f[0]),
                  let t = Int64(f[1]),
                  let addr = UInt8(f[3], radix: 16),
                  let rstart = Int(f[4]),
                  let ack = Int(f[5]),
                  let dup = Int(f[6]),
                  let stretchUS = Int(f[7]) else { continue }
            events.append(MultiMCUI2CDetailedEvent(
                sequence: seq,
                timeNS: t,
                source: f[2],
                address7Bit: addr,
                repeatedStart: rstart != 0,
                acked: ack != 0,
                duplicateConflict: dup != 0,
                stretchedUS: stretchUS,
                payloadHex: f[8] == "-" ? "" : f[8]
            ))
        }
        return MultiMCUI2CDetailedSnapshot(
            nodeCount: nodeCount,
            totalTransactions: totalTxns,
            repeatedStarts: repeatedStarts,
            ackCount: ackCount,
            nackCount: nackCount,
            duplicateAddressConflicts: dupConflicts,
            clockStretches: stretches,
            openDrainFaults: odFaults,
            events: events
        )
    }
}

public struct MultiMCUSPIDetailedEvent: Equatable, Sendable {
    public let sequence: Int
    public let timeNS: Int64
    public let source: String
    public let csMask: UInt32
    public let masterMode: Int
    public let wrongCS: Bool
    public let modeMismatch: Bool
    public let dualCSContention: Bool
    public let mosiHex: String
    public let misoHex: String
}

public struct MultiMCUSPIDetailedSnapshot: Equatable, Sendable {
    public let nodeCount: Int
    public let totalTransfers: Int
    public let cleanTransfers: Int
    public let wrongCSCount: Int
    public let modeMismatchCount: Int
    public let dualCSContentionCount: Int
    public let events: [MultiMCUSPIDetailedEvent]

    public static func parse(_ line: String) throws -> MultiMCUSPIDetailedSnapshot {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard let header = parts.first else {
            throw LabFailure("多 MCU SPI 快照为空。")
        }
        let cols = header.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard cols.count >= 7, cols[0] == "MULTISPI_",
              let nodeCount = Int(cols[1]),
              let total = Int(cols[2]),
              let clean = Int(cols[3]),
              let wrongCS = Int(cols[4]),
              let modeMismatch = Int(cols[5]),
              let dualCS = Int(cols[6]) else {
            throw LabFailure("多 MCU SPI 快照头解析失败：\(header)")
        }
        var events: [MultiMCUSPIDetailedEvent] = []
        for raw in parts.dropFirst() where !raw.isEmpty {
            let f = raw.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard f.count >= 10,
                  let seq = Int(f[0]),
                  let t = Int64(f[1]),
                  let csMask = UInt32(f[3]),
                  let mode = Int(f[4]),
                  let wrong = Int(f[5]),
                  let mismatch = Int(f[6]),
                  let dual = Int(f[7]) else { continue }
            events.append(MultiMCUSPIDetailedEvent(
                sequence: seq,
                timeNS: t,
                source: f[2],
                csMask: csMask,
                masterMode: mode,
                wrongCS: wrong != 0,
                modeMismatch: mismatch != 0,
                dualCSContention: dual != 0,
                mosiHex: f[8] == "-" ? "" : f[8],
                misoHex: f[9] == "-" ? "" : f[9]
            ))
        }
        return MultiMCUSPIDetailedSnapshot(
            nodeCount: nodeCount,
            totalTransfers: total,
            cleanTransfers: clean,
            wrongCSCount: wrongCS,
            modeMismatchCount: modeMismatch,
            dualCSContentionCount: dualCS,
            events: events
        )
    }
}

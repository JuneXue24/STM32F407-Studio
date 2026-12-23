import Foundation

// MARK: - Unified Signal Schema & Version Table

public enum IndustrialEdgeByteOrder: String, Codable, Sendable {
    case littleEndian = "little_endian"
    case bigEndian = "big_endian"
}

public enum IndustrialEdgeSignalFieldID: String, Codable, CaseIterable, Sendable {
    case speed = "speed"
    case current = "current"
    case temperature = "temperature"
    case vibration = "vibration"
    case faultBits = "fault_bits"
}

public struct IndustrialEdgeSignalFieldSpec: Codable, Equatable, Sendable {
    public let id: IndustrialEdgeSignalFieldID
    public let unit: String
    public let signed: Bool
    public let scale: Double
    public let canByteOrder: IndustrialEdgeByteOrder
    public let modbusByteOrder: IndustrialEdgeByteOrder
    public let legacyPLCHoldingRegister: Int?
    public let firmwareRS485HoldingRegister: Int

    public init(
        id: IndustrialEdgeSignalFieldID,
        unit: String,
        signed: Bool,
        scale: Double,
        canByteOrder: IndustrialEdgeByteOrder = .littleEndian,
        modbusByteOrder: IndustrialEdgeByteOrder = .bigEndian,
        legacyPLCHoldingRegister: Int?,
        firmwareRS485HoldingRegister: Int
    ) {
        self.id = id
        self.unit = unit
        self.signed = signed
        self.scale = scale
        self.canByteOrder = canByteOrder
        self.modbusByteOrder = modbusByteOrder
        self.legacyPLCHoldingRegister = legacyPLCHoldingRegister
        self.firmwareRS485HoldingRegister = firmwareRS485HoldingRegister
    }

    public func encodeRaw(_ physicalValue: Double) -> UInt16 {
        let scaled = Int((physicalValue / scale).rounded())
        if signed {
            let clamped = max(Int(Int16.min), min(Int(Int16.max), scaled))
            return UInt16(bitPattern: Int16(clamped))
        } else {
            let clamped = max(0, min(Int(UInt16.max), scaled))
            return UInt16(clamped)
        }
    }

    public func decodePhysical(_ raw: UInt16) -> Double {
        if signed {
            return Double(Int16(bitPattern: raw)) * scale
        } else {
            return Double(raw) * scale
        }
    }
}

public struct IndustrialEdgeSignalSchema: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let legacyCANID: UInt32
    public let extendedCANID: UInt32
    public let rs485SequenceRegister: Int
    public let fields: [IndustrialEdgeSignalFieldSpec]

    public init(
        schemaVersion: Int = 1,
        legacyCANID: UInt32 = 0x321,
        extendedCANID: UInt32 = 0x322,
        rs485SequenceRegister: Int = 0,
        fields: [IndustrialEdgeSignalFieldSpec] = IndustrialEdgeSignalSchema.defaultFields
    ) {
        self.schemaVersion = schemaVersion
        self.legacyCANID = legacyCANID
        self.extendedCANID = extendedCANID
        self.rs485SequenceRegister = rs485SequenceRegister
        self.fields = fields
    }

    public static let defaultFields: [IndustrialEdgeSignalFieldSpec] = [
        IndustrialEdgeSignalFieldSpec(
            id: .speed,
            unit: "RPM",
            signed: true,
            scale: 0.1,
            legacyPLCHoldingRegister: 16,
            firmwareRS485HoldingRegister: 1
        ),
        IndustrialEdgeSignalFieldSpec(
            id: .current,
            unit: "mA",
            signed: true,
            scale: 1.0,
            legacyPLCHoldingRegister: 17,
            firmwareRS485HoldingRegister: 2
        ),
        IndustrialEdgeSignalFieldSpec(
            id: .temperature,
            unit: "°C",
            signed: true,
            scale: 0.1,
            legacyPLCHoldingRegister: 18,
            firmwareRS485HoldingRegister: 3
        ),
        IndustrialEdgeSignalFieldSpec(
            id: .vibration,
            unit: "mg",
            signed: false,
            scale: 1.0,
            legacyPLCHoldingRegister: nil,
            firmwareRS485HoldingRegister: 4
        ),
        IndustrialEdgeSignalFieldSpec(
            id: .faultBits,
            unit: "bitmask",
            signed: false,
            scale: 1.0,
            legacyPLCHoldingRegister: 19,
            firmwareRS485HoldingRegister: 5
        )
    ]

    public static let v1 = IndustrialEdgeSignalSchema()

    public func spec(for id: IndustrialEdgeSignalFieldID) -> IndustrialEdgeSignalFieldSpec {
        fields.first { $0.id == id }!
    }
}

// MARK: - Application Telemetry Record

public struct IndustrialEdgeCommsSample: Codable, Equatable, Sendable {
    public let sequenceNumber: Int
    public let sampleTimeMS: Int
    public let speedRPM: Double
    public let currentMA: Double
    public let temperatureC: Double
    public let vibrationMG: Double
    public let faultBits: UInt16

    public init(
        sequenceNumber: Int,
        sampleTimeMS: Int,
        speedRPM: Double,
        currentMA: Double,
        temperatureC: Double,
        vibrationMG: Double,
        faultBits: UInt16
    ) {
        self.sequenceNumber = sequenceNumber
        self.sampleTimeMS = sampleTimeMS
        self.speedRPM = speedRPM
        self.currentMA = currentMA
        self.temperatureC = temperatureC
        self.vibrationMG = vibrationMG
        self.faultBits = faultBits
    }
}

// MARK: - CAN Payload Encoding (Legacy 0x321 + Extended 0x322)

public struct IndustrialEdgeCANFrame: Codable, Equatable, Sendable {
    public let arbitrationID: UInt32
    public let timestampMS: Int
    public let payload: [UInt8]

    public init(arbitrationID: UInt32, timestampMS: Int, payload: [UInt8]) {
        self.arbitrationID = arbitrationID
        self.timestampMS = timestampMS
        self.payload = payload
    }
}

public enum IndustrialEdgeCANCodec {
    private static func writeU16LE(_ v: UInt16, to out: inout [UInt8]) {
        out.append(UInt8(v & 0xFF))
        out.append(UInt8((v >> 8) & 0xFF))
    }

    private static func readU16LE(_ bytes: [UInt8], offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    /// 示例对照帧 CAN 0x321（8 字节，不携带采样序号，需通过受控单样本窗口对齐）
    public static func encodeLegacy0x321(
        _ snap: IndustrialEdgeCommsSample,
        schema: IndustrialEdgeSignalSchema = .v1
    ) -> IndustrialEdgeCANFrame {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(8)
        writeU16LE(schema.spec(for: .speed).encodeRaw(snap.speedRPM), to: &bytes)
        writeU16LE(schema.spec(for: .current).encodeRaw(snap.currentMA), to: &bytes)
        writeU16LE(schema.spec(for: .temperature).encodeRaw(snap.temperatureC), to: &bytes)
        writeU16LE(snap.faultBits, to: &bytes)
        return IndustrialEdgeCANFrame(arbitrationID: schema.legacyCANID, timestampMS: snap.sampleTimeMS, payload: bytes)
    }

    public static func decodeLegacy0x321(
        _ frame: IndustrialEdgeCANFrame,
        schema: IndustrialEdgeSignalSchema = .v1
    ) -> (speedRPM: Double, currentMA: Double, temperatureC: Double, faultBits: UInt16)? {
        guard frame.arbitrationID == schema.legacyCANID, frame.payload.count == 8 else { return nil }
        let speed = schema.spec(for: .speed).decodePhysical(readU16LE(frame.payload, offset: 0))
        let current = schema.spec(for: .current).decodePhysical(readU16LE(frame.payload, offset: 2))
        let temp = schema.spec(for: .temperature).decodePhysical(readU16LE(frame.payload, offset: 4))
        let faults = readU16LE(frame.payload, offset: 6)
        return (speed, current, temp, faults)
    }

    /// 实际固件扩展帧 CAN 0x322（8 字节，携带序号、振动、故障位与协议版本）
    public static func encodeExtended0x322(
        _ snap: IndustrialEdgeCommsSample,
        schema: IndustrialEdgeSignalSchema = .v1
    ) -> IndustrialEdgeCANFrame {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(8)
        writeU16LE(UInt16(truncatingIfNeeded: snap.sequenceNumber), to: &bytes)
        writeU16LE(schema.spec(for: .vibration).encodeRaw(snap.vibrationMG), to: &bytes)
        writeU16LE(snap.faultBits, to: &bytes)
        writeU16LE(UInt16(truncatingIfNeeded: schema.schemaVersion), to: &bytes)
        return IndustrialEdgeCANFrame(arbitrationID: schema.extendedCANID, timestampMS: snap.sampleTimeMS, payload: bytes)
    }

    public static func decodeExtended0x322(
        _ frame: IndustrialEdgeCANFrame,
        schema: IndustrialEdgeSignalSchema = .v1
    ) -> (sequenceNumber: Int, vibrationMG: Double, faultBits: UInt16, schemaVersion: Int)? {
        guard frame.arbitrationID == schema.extendedCANID, frame.payload.count == 8 else { return nil }
        let seq = Int(readU16LE(frame.payload, offset: 0))
        let vib = schema.spec(for: .vibration).decodePhysical(readU16LE(frame.payload, offset: 2))
        let faults = readU16LE(frame.payload, offset: 4)
        let ver = Int(readU16LE(frame.payload, offset: 6))
        return (seq, vib, faults, ver)
    }
}

// MARK: - Modbus RTU (RS485) vs Modbus TCP (MBAP) Frame Encapsulation

public enum IndustrialEdgeModbusEncapsulation: String, Codable, Sendable {
    /// RS485 串口封装：SlaveAddr(1B) + PDU + CRC-16/Modbus LE(2B)，无 MBAP 头
    case modbusRTU = "modbus_rtu_rs485"
    /// 以太网封装：MBAP(7B: TxID+ProtoID=0+Len+UnitID) + PDU，无尾部 CRC-16
    case modbusTCP = "modbus_tcp_mbap"
}

public struct IndustrialEdgeModbusRTUFrame: Codable, Equatable, Sendable {
    public var encapsulation: IndustrialEdgeModbusEncapsulation { .modbusRTU }
    public let timestampMS: Int
    public let rawBytes: [UInt8]

    public init(timestampMS: Int, rawBytes: [UInt8]) {
        self.timestampMS = timestampMS
        self.rawBytes = rawBytes
    }

    public var isCRC16Valid: Bool {
        guard rawBytes.count >= 4 else { return false }
        let body = Array(rawBytes.dropLast(2))
        let expected = Self.crc16Modbus(body)
        let actual = UInt16(rawBytes[rawBytes.count - 2]) | (UInt16(rawBytes[rawBytes.count - 1]) << 8)
        return expected == actual
    }

    public static func crc16Modbus(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for b in bytes {
            crc ^= UInt16(b)
            for _ in 0..<8 {
                if (crc & 0x0001) != 0 {
                    crc = (crc >> 1) ^ 0xA001
                } else {
                    crc >>= 1
                }
            }
        }
        return crc
    }

    /// 构造 FC 0x03 读保持寄存器响应帧（Big-Endian 寄存器 + Little-Endian CRC-16）
    public static func encodeReadHoldingResponse(
        slaveAddress: UInt8,
        registers: [UInt16],
        timestampMS: Int
    ) -> IndustrialEdgeModbusRTUFrame {
        var frame: [UInt8] = [slaveAddress, 0x03, UInt8(registers.count * 2)]
        for reg in registers {
            frame.append(UInt8((reg >> 8) & 0xFF))
            frame.append(UInt8(reg & 0xFF))
        }
        let crc = crc16Modbus(frame)
        frame.append(UInt8(crc & 0xFF))
        frame.append(UInt8((crc >> 8) & 0xFF))
        return IndustrialEdgeModbusRTUFrame(timestampMS: timestampMS, rawBytes: frame)
    }

    public func decodeHoldingRegisters() -> [UInt16]? {
        guard isCRC16Valid, rawBytes.count >= 5, rawBytes[1] == 0x03 else { return nil }
        let byteCount = Int(rawBytes[2])
        guard byteCount % 2 == 0, rawBytes.count == 3 + byteCount + 2 else { return nil }
        var regs: [UInt16] = []
        regs.reserveCapacity(byteCount / 2)
        for i in stride(from: 0, to: byteCount, by: 2) {
            let hi = UInt16(rawBytes[3 + i])
            let lo = UInt16(rawBytes[3 + i + 1])
            regs.append((hi << 8) | lo)
        }
        return regs
    }
}

public struct IndustrialEdgeModbusTCPFrame: Codable, Equatable, Sendable {
    public var encapsulation: IndustrialEdgeModbusEncapsulation { .modbusTCP }
    public let timestampMS: Int
    public let rawBytes: [UInt8]

    public init(timestampMS: Int, rawBytes: [UInt8]) {
        self.timestampMS = timestampMS
        self.rawBytes = rawBytes
    }

    public var isMBAPValid: Bool {
        guard rawBytes.count >= 9 else { return false }
        let protoID = (UInt16(rawBytes[2]) << 8) | UInt16(rawBytes[3])
        let lengthField = Int((UInt16(rawBytes[4]) << 8) | UInt16(rawBytes[5]))
        return protoID == 0x0000 && (6 + lengthField == rawBytes.count)
    }

    /// 构造 Modbus TCP FC 0x03 响应帧（7B MBAP + PDU，绝不附加 RTU CRC-16）
    public static func encodeReadHoldingResponse(
        transactionID: UInt16,
        unitID: UInt8,
        registers: [UInt16],
        timestampMS: Int
    ) -> IndustrialEdgeModbusTCPFrame {
        let byteCount = registers.count * 2
        let pduLen = 2 + byteCount // FC(1) + ByteCount(1) + Data
        let mbapLen = UInt16(1 + pduLen) // UnitID(1) + PDU
        var frame: [UInt8] = [
            UInt8((transactionID >> 8) & 0xFF),
            UInt8(transactionID & 0xFF),
            0x00, 0x00, // Protocol ID = 0
            UInt8((mbapLen >> 8) & 0xFF),
            UInt8(mbapLen & 0xFF),
            unitID,
            0x03,
            UInt8(byteCount)
        ]
        for reg in registers {
            frame.append(UInt8((reg >> 8) & 0xFF))
            frame.append(UInt8(reg & 0xFF))
        }
        return IndustrialEdgeModbusTCPFrame(timestampMS: timestampMS, rawBytes: frame)
    }

    public func decodeHoldingRegisters() -> [UInt16]? {
        guard isMBAPValid, rawBytes[7] == 0x03 else { return nil }
        let byteCount = Int(rawBytes[8])
        guard byteCount % 2 == 0, rawBytes.count == 9 + byteCount else { return nil }
        var regs: [UInt16] = []
        regs.reserveCapacity(byteCount / 2)
        for i in stride(from: 0, to: byteCount, by: 2) {
            let hi = UInt16(rawBytes[9 + i])
            let lo = UInt16(rawBytes[9 + i + 1])
            regs.append((hi << 8) | lo)
        }
        return regs
    }
}

// MARK: - Parallel Comms Alignment, Fault Isolation & Scenario Runner

public enum IndustrialEdgeAlignmentMethod: String, Codable, Sendable {
    case sequenceNumber = "sequence_number"
    case controlledSingleSampleWindow = "controlled_single_sample_window"
}

public enum IndustrialEdgeCommsFaultSource: String, Codable, Sendable {
    case canBusDisconnected = "can_bus_disconnected"
    case rs485BusDisconnected = "rs485_bus_disconnected"
    case modbusTCPDisconnected = "modbus_tcp_disconnected"
    case valueMismatch = "value_mismatch"
    case invalidEncapsulation = "invalid_encapsulation"
}

public struct IndustrialEdgeCommsFaultReport: Codable, Equatable, Sendable {
    public let source: IndustrialEdgeCommsFaultSource
    public let timestampMS: Int
    public let detail: String

    public init(source: IndustrialEdgeCommsFaultSource, timestampMS: Int, detail: String) {
        self.source = source
        self.timestampMS = timestampMS
        self.detail = detail
    }
}

public struct IndustrialEdgeAlignedComparisonRow: Codable, Equatable, Sendable {
    public let sequenceNumber: Int
    public let sampleTimeMS: Int
    public let canMatched: Bool
    public let canAlignment: IndustrialEdgeAlignmentMethod?
    public let rs485RTUMatched: Bool
    public let rs485Alignment: IndustrialEdgeAlignmentMethod?
    public let legacyPLCTCPMatched: Bool
    public let legacyPLCTCPAlignment: IndustrialEdgeAlignmentMethod?
}

public struct IndustrialEdgeParallelCommsReport: Equatable, Sendable {
    public let scenarioName: String
    public let schema: IndustrialEdgeSignalSchema
    public let snapshots: [IndustrialEdgeCommsSample]
    public let canLegacyFrames: [IndustrialEdgeCANFrame]
    public let canExtendedFrames: [IndustrialEdgeCANFrame]
    public let rs485RTUFrames: [IndustrialEdgeModbusRTUFrame]
    public let legacyPLCTCPFrames: [IndustrialEdgeModbusTCPFrame]
    public let rows: [IndustrialEdgeAlignedComparisonRow]
    public let faults: [IndustrialEdgeCommsFaultReport]

    public var isFullyHealthy: Bool {
        faults.isEmpty
            && !rows.isEmpty
            && rows.allSatisfy { $0.canMatched && $0.rs485RTUMatched && $0.legacyPLCTCPMatched }
    }
}

public enum IndustrialEdgeParallelCommsScenario: Equatable, Sendable {
    case bothHealthy
    case canDisconnected
    case rs485Disconnected

    public var name: String {
        switch self {
        case .bothHealthy: return "both_healthy"
        case .canDisconnected: return "can_disconnected"
        case .rs485Disconnected: return "rs485_disconnected"
        }
    }
}

public enum IndustrialEdgeParallelCommsRunner {
    public static func run(
        scenario: IndustrialEdgeParallelCommsScenario,
        schema: IndustrialEdgeSignalSchema = .v1,
        singleSampleWindowMS: Int = 10
    ) -> IndustrialEdgeParallelCommsReport {
        let canOnline = (scenario != .canDisconnected)
        let rs485Online = (scenario != .rs485Disconnected)
        let plcTCPOnline = true

        let snapshots: [IndustrialEdgeCommsSample] = [
            IndustrialEdgeCommsSample(sequenceNumber: 1, sampleTimeMS: 0, speedRPM: 150.0, currentMA: 320.0, temperatureC: 25.5, vibrationMG: 42.0, faultBits: 0x0000),
            IndustrialEdgeCommsSample(sequenceNumber: 2, sampleTimeMS: 50, speedRPM: 180.5, currentMA: 410.0, temperatureC: 26.2, vibrationMG: 68.0, faultBits: 0x0000),
            IndustrialEdgeCommsSample(sequenceNumber: 3, sampleTimeMS: 100, speedRPM: -120.0, currentMA: -215.0, temperatureC: -5.5, vibrationMG: 115.0, faultBits: 0x0005),
            IndustrialEdgeCommsSample(sequenceNumber: 4, sampleTimeMS: 150, speedRPM: 200.0, currentMA: 540.0, temperatureC: 31.8, vibrationMG: 90.0, faultBits: 0x0002)
        ]

        var canLegacyFrames: [IndustrialEdgeCANFrame] = []
        var canExtendedFrames: [IndustrialEdgeCANFrame] = []
        var rs485RTUFrames: [IndustrialEdgeModbusRTUFrame] = []
        var plcTCPFrames: [IndustrialEdgeModbusTCPFrame] = []
        var faults: [IndustrialEdgeCommsFaultReport] = []

        if !canOnline {
            faults.append(
                IndustrialEdgeCommsFaultReport(
                    source: .canBusDisconnected,
                    timestampMS: 0,
                    detail: "CAN1 总线已断开，无法收发 0x321/0x322 遥测帧"
                )
            )
        }
        if !rs485Online {
            faults.append(
                IndustrialEdgeCommsFaultReport(
                    source: .rs485BusDisconnected,
                    timestampMS: 0,
                    detail: "RS485 总线已断开，无法响应 Modbus RTU HR0–HR5"
                )
            )
        }

        for (idx, snap) in snapshots.enumerated() {
            if canOnline {
                canLegacyFrames.append(IndustrialEdgeCANCodec.encodeLegacy0x321(snap, schema: schema))
                canExtendedFrames.append(IndustrialEdgeCANCodec.encodeExtended0x322(snap, schema: schema))
            }
            if rs485Online {
                // 固件 RS485 寄存器表：HR0=seq, HR1=speed, HR2=current, HR3=temp, HR4=vib, HR5=faultBits
                let regs: [UInt16] = [
                    UInt16(truncatingIfNeeded: snap.sequenceNumber),
                    schema.spec(for: .speed).encodeRaw(snap.speedRPM),
                    schema.spec(for: .current).encodeRaw(snap.currentMA),
                    schema.spec(for: .temperature).encodeRaw(snap.temperatureC),
                    schema.spec(for: .vibration).encodeRaw(snap.vibrationMG),
                    snap.faultBits
                ]
                rs485RTUFrames.append(
                    IndustrialEdgeModbusRTUFrame.encodeReadHoldingResponse(
                        slaveAddress: 0x01,
                        registers: regs,
                        timestampMS: snap.sampleTimeMS
                    )
                )
            }
            if plcTCPOnline {
                // 示例对照 PLC HR16–HR19：不携带序号，按受控单样本窗口对齐
                let plcRegs: [UInt16] = [
                    schema.spec(for: .speed).encodeRaw(snap.speedRPM),
                    schema.spec(for: .current).encodeRaw(snap.currentMA),
                    schema.spec(for: .temperature).encodeRaw(snap.temperatureC),
                    snap.faultBits
                ]
                plcTCPFrames.append(
                    IndustrialEdgeModbusTCPFrame.encodeReadHoldingResponse(
                        transactionID: UInt16(idx + 1),
                        unitID: 0x01,
                        registers: plcRegs,
                        timestampMS: snap.sampleTimeMS
                    )
                )
            }
        }

        // 逐样本对齐比较
        var rows: [IndustrialEdgeAlignedComparisonRow] = []
        for snap in snapshots {
            // 1. CAN：0x321 按受控单样本窗口对齐 + 0x322 按序号对齐
            var canOk = false
            var canMethod: IndustrialEdgeAlignmentMethod? = nil
            if canOnline {
                let windowHits = canLegacyFrames.filter { abs($0.timestampMS - snap.sampleTimeMS) <= singleSampleWindowMS }
                if windowHits.count == 1,
                   let legacy = IndustrialEdgeCANCodec.decodeLegacy0x321(windowHits[0], schema: schema),
                   let extFrame = canExtendedFrames.first(where: {
                       IndustrialEdgeCANCodec.decodeExtended0x322($0, schema: schema)?.sequenceNumber == snap.sequenceNumber
                   }),
                   let ext = IndustrialEdgeCANCodec.decodeExtended0x322(extFrame, schema: schema) {
                    let match = abs(legacy.speedRPM - snap.speedRPM) <= 0.11
                        && abs(legacy.currentMA - snap.currentMA) <= 1.0
                        && abs(legacy.temperatureC - snap.temperatureC) <= 0.11
                        && abs(ext.vibrationMG - snap.vibrationMG) <= 1.0
                        && legacy.faultBits == snap.faultBits
                        && ext.faultBits == snap.faultBits
                        && ext.schemaVersion == schema.schemaVersion
                    canOk = match
                    canMethod = .controlledSingleSampleWindow
                    if !match {
                        faults.append(IndustrialEdgeCommsFaultReport(source: .valueMismatch, timestampMS: snap.sampleTimeMS, detail: "CAN 载荷与样本 seq=\(snap.sequenceNumber) 不一致"))
                    }
                }
            }

            // 2. RS485 Modbus RTU：按 HR0 采样序号精确对齐，且校验 RTU CRC-16
            var rs485Ok = false
            var rs485Method: IndustrialEdgeAlignmentMethod? = nil
            if rs485Online {
                if let rtuFrame = rs485RTUFrames.first(where: {
                    guard let regs = $0.decodeHoldingRegisters(), regs.count == 6 else { return false }
                    return Int(regs[0]) == snap.sequenceNumber
                }), let regs = rtuFrame.decodeHoldingRegisters() {
                    let speed = schema.spec(for: .speed).decodePhysical(regs[1])
                    let current = schema.spec(for: .current).decodePhysical(regs[2])
                    let temp = schema.spec(for: .temperature).decodePhysical(regs[3])
                    let vib = schema.spec(for: .vibration).decodePhysical(regs[4])
                    let fbits = regs[5]
                    let match = rtuFrame.isCRC16Valid
                        && abs(speed - snap.speedRPM) <= 0.11
                        && abs(current - snap.currentMA) <= 1.0
                        && abs(temp - snap.temperatureC) <= 0.11
                        && abs(vib - snap.vibrationMG) <= 1.0
                        && fbits == snap.faultBits
                    rs485Ok = match
                    rs485Method = .sequenceNumber
                    if !match {
                        faults.append(IndustrialEdgeCommsFaultReport(source: .valueMismatch, timestampMS: snap.sampleTimeMS, detail: "RS485 Modbus RTU 寄存器与样本 seq=\(snap.sequenceNumber) 不一致"))
                    }
                }
            }

            // 3. 示例对照 PLC Modbus TCP HR16–19：无序号，按受控单样本窗口对齐，且校验 MBAP 封装
            var tcpOk = false
            var tcpMethod: IndustrialEdgeAlignmentMethod? = nil
            if plcTCPOnline {
                let tcpHits = plcTCPFrames.filter { abs($0.timestampMS - snap.sampleTimeMS) <= singleSampleWindowMS }
                if tcpHits.count == 1, let regs = tcpHits[0].decodeHoldingRegisters(), regs.count == 4 {
                    let speed = schema.spec(for: .speed).decodePhysical(regs[0])
                    let current = schema.spec(for: .current).decodePhysical(regs[1])
                    let temp = schema.spec(for: .temperature).decodePhysical(regs[2])
                    let fbits = regs[3]
                    let match = tcpHits[0].isMBAPValid
                        && abs(speed - snap.speedRPM) <= 0.11
                        && abs(current - snap.currentMA) <= 1.0
                        && abs(temp - snap.temperatureC) <= 0.11
                        && fbits == snap.faultBits
                    tcpOk = match
                    tcpMethod = .controlledSingleSampleWindow
                    if !match {
                        faults.append(IndustrialEdgeCommsFaultReport(source: .valueMismatch, timestampMS: snap.sampleTimeMS, detail: "Modbus TCP HR16-19 与样本 seq=\(snap.sequenceNumber) 不一致"))
                    }
                }
            }

            rows.append(
                IndustrialEdgeAlignedComparisonRow(
                    sequenceNumber: snap.sequenceNumber,
                    sampleTimeMS: snap.sampleTimeMS,
                    canMatched: canOk,
                    canAlignment: canMethod,
                    rs485RTUMatched: rs485Ok,
                    rs485Alignment: rs485Method,
                    legacyPLCTCPMatched: tcpOk,
                    legacyPLCTCPAlignment: tcpMethod
                )
            )
        }

        return IndustrialEdgeParallelCommsReport(
            scenarioName: scenario.name,
            schema: schema,
            snapshots: snapshots,
            canLegacyFrames: canLegacyFrames,
            canExtendedFrames: canExtendedFrames,
            rs485RTUFrames: rs485RTUFrames,
            legacyPLCTCPFrames: plcTCPFrames,
            rows: rows,
            faults: faults
        )
    }
}

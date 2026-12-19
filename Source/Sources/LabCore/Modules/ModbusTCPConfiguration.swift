import Foundation

public enum ModbusTCPFaultMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case none = "none"
    case busy = "busy"
    case drop = "drop"
    case badProtocol = "bad_protocol"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .none: return "正常应答"
        case .busy: return "设备忙 (异常 0x06)"
        case .drop: return "静默超时 (丢包)"
        case .badProtocol: return "协议 ID 畸形 (0x0001)"
        }
    }
}

public struct ModbusTCPConfiguration: Codable, Equatable, Sendable {
    public var serverName: String
    public var listenIP: String
    public var listenPort: Int
    public var unitId: Int
    public var autoStart: Bool
    public var faultMode: ModbusTCPFaultMode
    public var initialHoldingRegisters: [Int: UInt16]
    public var initialCoils: [Int: Bool]

    public init(
        serverName: String = "PLC-ModbusTCP-0",
        listenIP: String = "192.168.1.60",
        listenPort: Int = 502,
        unitId: Int = 1,
        autoStart: Bool = true,
        faultMode: ModbusTCPFaultMode = .none,
        initialHoldingRegisters: [Int: UInt16] = [0: 5000, 1: 250, 2: 1000],
        initialCoils: [Int: Bool] = [0: true]
    ) {
        self.serverName = serverName
        self.listenIP = listenIP
        self.listenPort = listenPort
        self.unitId = unitId
        self.autoStart = autoStart
        self.faultMode = faultMode
        self.initialHoldingRegisters = initialHoldingRegisters
        self.initialCoils = initialCoils
    }

    public func checked() throws -> Self {
        let name = serverName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...40).contains(name.count), !name.contains(","), !name.contains(";"), !name.contains("|") else {
            throw LabFailure("Modbus TCP 设备名称须为 1–40 个字符且不含 , ; |。")
        }
        guard W5500SPICodec.parseIPv4(listenIP) != nil else {
            throw LabFailure("Modbus TCP 监听 IP 地址无效（例如 192.168.1.60）。")
        }
        guard (1...65535).contains(listenPort) else {
            throw LabFailure("Modbus TCP 监听端口须在 1–65535 之间（标准端口 502）。")
        }
        guard (1...247).contains(unitId) else {
            throw LabFailure("Modbus TCP 单元标识符 (Unit ID) 须在 1–247 之间。")
        }
        for key in initialHoldingRegisters.keys where !(0..<32).contains(key) {
            throw LabFailure("初始保持寄存器地址须在 0–31 之间。")
        }
        for key in initialCoils.keys where !(0..<32).contains(key) {
            throw LabFailure("初始线圈地址须在 0–31 之间。")
        }
        return Self(
            serverName: name,
            listenIP: listenIP.trimmingCharacters(in: .whitespacesAndNewlines),
            listenPort: listenPort,
            unitId: unitId,
            autoStart: autoStart,
            faultMode: faultMode,
            initialHoldingRegisters: initialHoldingRegisters,
            initialCoils: initialCoils
        )
    }
}

public struct ModbusTCPAttachment: Sendable {
    public let id: UUID
    public let name: String
    public let config: ModbusTCPConfiguration
    public var device: String { "mbtcp" + id.uuidString.prefix(8).lowercased() }

    public init(id: UUID = UUID(), name: String = "Modbus TCP 工业联调", config: ModbusTCPConfiguration = .init()) {
        self.id = id
        self.name = name
        self.config = config
    }
}

public struct ModbusTCPTransactionRecord: Equatable, Identifiable, Sendable {
    public let sequence: Int
    public let transactionId: UInt16
    public let clientEndpoint: String
    public let unitId: UInt8
    public let functionCode: UInt8
    public let isException: Bool
    public let exceptionCode: UInt8
    public let requestHex: String
    public let responseHex: String

    public var id: Int { sequence }

    public var functionName: String {
        switch functionCode {
        case 0x01: return "FC01 读线圈"
        case 0x02: return "FC02 读离散输入"
        case 0x03: return "FC03 读保持寄存器"
        case 0x04: return "FC04 读输入寄存器"
        case 0x05: return "FC05 写单线圈"
        case 0x06: return "FC06 写单寄存器"
        case 0x0F: return "FC0F 写多线圈"
        case 0x10: return "FC10 写多寄存器"
        default: return String(format: "FC%02X", functionCode)
        }
    }

    public var statusText: String {
        if !isException { return "正常" }
        switch exceptionCode {
        case 0x01: return "异常 0x01 非法功能码"
        case 0x02: return "异常 0x02 非法地址"
        case 0x03: return "异常 0x03 非法数值"
        case 0x06: return "异常 0x06 设备忙"
        case 0xFC: return "丢弃 UnitID 不匹配"
        case 0xFD: return "丢弃 MBAP 帧头错误"
        case 0xFE: return "丢弃 模拟超时"
        case 0xFF: return "丢弃 服务未启动"
        default: return String(format: "异常 0x%02X", exceptionCode)
        }
    }
}

public struct ModbusTCPSnapshot: Equatable, Sendable {
    public let serverName: String
    public let listenIP: String
    public let listenPort: Int
    public let unitId: Int
    public let running: Bool
    public let faultMode: ModbusTCPFaultMode
    public let requestCount: Int
    public let successCount: Int
    public let exceptionCount: Int
    public let droppedCount: Int
    public let coils: [Bool]
    public let discreteInputs: [Bool]
    public let holdingRegisters: [UInt16]
    public let inputRegisters: [UInt16]
    public let logs: [ModbusTCPTransactionRecord]

    public static func parse(_ raw: String) throws -> Self {
        let sections = raw.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard sections.count == 6 else { throw LabFailure("Modbus TCP 状态快照分段数量无效。") }
        let h = sections[0].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard h.count == 10,
              let port = Int(h[2]),
              let unit = Int(h[3]),
              let runInt = Int(h[4]),
              let fault = ModbusTCPFaultMode(rawValue: h[5]),
              let reqCnt = Int(h[6]),
              let okCnt = Int(h[7]),
              let excCnt = Int(h[8]),
              let dropCnt = Int(h[9]) else {
            throw LabFailure("Modbus TCP 状态快照头部格式无效。")
        }

        let coils = sections[1].map { $0 == "1" }
        let discreteInputs = sections[2].map { $0 == "1" }
        let hr = sections[3].split(separator: ",").compactMap { UInt16($0, radix: 16) }
        let ir = sections[4].split(separator: ",").compactMap { UInt16($0, radix: 16) }
        guard coils.count == 32, discreteInputs.count == 32, hr.count == 32, ir.count == 32 else {
            throw LabFailure("Modbus TCP 寄存器/线圈数组长度无效。")
        }

        var logs = [ModbusTCPTransactionRecord]()
        if sections[5] != "-" && !sections[5].isEmpty {
            for item in sections[5].split(separator: ";") {
                let p = item.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
                guard p.count == 9,
                      let seq = Int(p[0]),
                      let tid = UInt16(p[1]),
                      let uid = UInt8(p[3]),
                      let fc = UInt8(p[4]),
                      let excFlag = Int(p[5]),
                      let excCode = UInt8(p[6]) else { continue }
                logs.append(ModbusTCPTransactionRecord(
                    sequence: seq,
                    transactionId: tid,
                    clientEndpoint: p[2],
                    unitId: uid,
                    functionCode: fc,
                    isException: excFlag != 0,
                    exceptionCode: excCode,
                    requestHex: p[7],
                    responseHex: p[8]
                ))
            }
        }

        return Self(
            serverName: h[0],
            listenIP: h[1],
            listenPort: port,
            unitId: unit,
            running: runInt != 0,
            faultMode: fault,
            requestCount: reqCnt,
            successCount: okCnt,
            exceptionCount: excCnt,
            droppedCount: dropCnt,
            coils: coils,
            discreteInputs: discreteInputs,
            holdingRegisters: hr,
            inputRegisters: ir,
            logs: logs
        )
    }
}

public struct ModbusTCPFrame: Equatable, Sendable {
    public let transactionId: UInt16
    public let protocolId: UInt16
    public let unitId: UInt8
    public let pdu: Data

    public var functionCode: UInt8 { pdu.first ?? 0 }
    public var isException: Bool { (functionCode & 0x80) != 0 && pdu.count >= 2 }
    public var exceptionCode: UInt8? { isException ? pdu[1] : nil }
}

/// Pure Swift Modbus TCP (MBAP + PDU) codec, frame builders & transaction log filter.
public enum ModbusTCPCodec {
    public static func buildMBAPFrame(transactionId: UInt16, protocolId: UInt16 = 0x0000, unitId: UInt8, pdu: Data) -> Data {
        let length = UInt16(1 + pdu.count)
        var out = Data(capacity: 7 + pdu.count)
        out.append(UInt8((transactionId >> 8) & 0xFF))
        out.append(UInt8(transactionId & 0xFF))
        out.append(UInt8((protocolId >> 8) & 0xFF))
        out.append(UInt8(protocolId & 0xFF))
        out.append(UInt8((length >> 8) & 0xFF))
        out.append(UInt8(length & 0xFF))
        out.append(unitId)
        out.append(pdu)
        return out
    }

    public static func parseMBAPFrame(_ data: Data) throws -> ModbusTCPFrame {
        guard data.count >= 8 else { throw LabFailure("Modbus TCP MBAP 帧至少需要 8 字节。") }
        let tid = (UInt16(data[0]) << 8) | UInt16(data[1])
        let pid = (UInt16(data[2]) << 8) | UInt16(data[3])
        let len = Int((UInt16(data[4]) << 8) | UInt16(data[5]))
        guard len == data.count - 6, len >= 2 else {
            throw LabFailure("Modbus TCP MBAP Length 字段与实际报文长度不一致。")
        }
        return ModbusTCPFrame(
            transactionId: tid,
            protocolId: pid,
            unitId: data[6],
            pdu: Data(data[7...])
        )
    }

    public static func buildReadCoils(transactionId: UInt16, unitId: UInt8, start: UInt16, count: UInt16) -> Data {
        let pdu = Data([0x01, UInt8(start >> 8), UInt8(start & 0xFF), UInt8(count >> 8), UInt8(count & 0xFF)])
        return buildMBAPFrame(transactionId: transactionId, unitId: unitId, pdu: pdu)
    }

    public static func buildReadHoldingRegisters(transactionId: UInt16, unitId: UInt8, start: UInt16, count: UInt16) -> Data {
        let pdu = Data([0x03, UInt8(start >> 8), UInt8(start & 0xFF), UInt8(count >> 8), UInt8(count & 0xFF)])
        return buildMBAPFrame(transactionId: transactionId, unitId: unitId, pdu: pdu)
    }

    public static func buildReadInputRegisters(transactionId: UInt16, unitId: UInt8, start: UInt16, count: UInt16) -> Data {
        let pdu = Data([0x04, UInt8(start >> 8), UInt8(start & 0xFF), UInt8(count >> 8), UInt8(count & 0xFF)])
        return buildMBAPFrame(transactionId: transactionId, unitId: unitId, pdu: pdu)
    }

    public static func buildWriteSingleCoil(transactionId: UInt16, unitId: UInt8, address: UInt16, value: Bool) -> Data {
        let vHi: UInt8 = value ? 0xFF : 0x00
        let pdu = Data([0x05, UInt8(address >> 8), UInt8(address & 0xFF), vHi, 0x00])
        return buildMBAPFrame(transactionId: transactionId, unitId: unitId, pdu: pdu)
    }

    public static func buildWriteSingleRegister(transactionId: UInt16, unitId: UInt8, address: UInt16, value: UInt16) -> Data {
        let pdu = Data([0x06, UInt8(address >> 8), UInt8(address & 0xFF), UInt8(value >> 8), UInt8(value & 0xFF)])
        return buildMBAPFrame(transactionId: transactionId, unitId: unitId, pdu: pdu)
    }

    public static func buildWriteMultipleRegisters(transactionId: UInt16, unitId: UInt8, start: UInt16, values: [UInt16]) -> Data {
        var pdu = Data([0x10, UInt8(start >> 8), UInt8(start & 0xFF),
                        UInt8((values.count >> 8) & 0xFF), UInt8(values.count & 0xFF),
                        UInt8((values.count * 2) & 0xFF)])
        for v in values {
            pdu.append(UInt8(v >> 8))
            pdu.append(UInt8(v & 0xFF))
        }
        return buildMBAPFrame(transactionId: transactionId, unitId: unitId, pdu: pdu)
    }

    /// Parses big-endian 16-bit register values from an FC03/FC04 response PDU.
    public static func parseRegisterResponse(_ frame: ModbusTCPFrame) throws -> [UInt16] {
        guard !frame.isException else {
            throw LabFailure(String(format: "Modbus TCP 异常响应：0x%02X。", frame.exceptionCode ?? 0))
        }
        guard frame.pdu.count >= 2, (frame.functionCode == 0x03 || frame.functionCode == 0x04) else {
            throw LabFailure("非法的读寄存器响应 PDU。")
        }
        let byteCount = Int(frame.pdu[1])
        guard byteCount % 2 == 0, frame.pdu.count == 2 + byteCount else {
            throw LabFailure("读寄存器响应字节计数不匹配。")
        }
        var out = [UInt16]()
        for i in stride(from: 0, to: byteCount, by: 2) {
            let hi = UInt16(frame.pdu[2 + i])
            let lo = UInt16(frame.pdu[3 + i])
            out.append((hi << 8) | lo)
        }
        return out
    }

    public static func filterLogs(_ logs: [ModbusTCPTransactionRecord], onlyExceptions: Bool = false, functionCode: UInt8? = nil, query: String = "") -> [ModbusTCPTransactionRecord] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return logs.filter { rec in
            if onlyExceptions && !rec.isException { return false }
            if let functionCode, rec.functionCode != functionCode { return false }
            if !q.isEmpty {
                let hay = "\(rec.transactionId) \(rec.clientEndpoint) \(rec.functionName) \(rec.statusText) \(rec.requestHex) \(rec.responseHex)"
                if !hay.localizedCaseInsensitiveContains(q) { return false }
            }
            return true
        }
    }
}

import Foundation

/// TCP byte-stream adapter diagnostics for `XYDMQTTBroker` (v0.35.2).
public struct MQTTStreamDiagnostics: Equatable, Sendable {
    public let tcpRxChunks: Int
    public let tcpRxBytes: Int
    public let tcpTxBytes: Int
    public let wirePacketsDecoded: Int
    public let splitPacketReassemblies: Int
    public let coalescedPacketBatches: Int
    public let qos0PubCount: Int
    public let qos1PubCount: Int
    public let qos1DupCount: Int
    public let pubAckSentCount: Int
    public let pubAckDroppedCount: Int
    public let activeSessions: Int

    public static func parse(_ raw: String) throws -> MQTTStreamDiagnostics {
        let f = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard f.count >= 12,
              let rxChunks = Int(f[0]), let rxBytes = Int(f[1]), let txBytes = Int(f[2]),
              let decoded = Int(f[3]), let splits = Int(f[4]), let coalesced = Int(f[5]),
              let q0 = Int(f[6]), let q1 = Int(f[7]), let q1Dup = Int(f[8]),
              let ackSent = Int(f[9]), let ackDrop = Int(f[10]), let sessions = Int(f[11]) else {
            throw LabFailure("MQTT TCP 字节流诊断格式无效：\(raw)")
        }
        return MQTTStreamDiagnostics(
            tcpRxChunks: rxChunks,
            tcpRxBytes: rxBytes,
            tcpTxBytes: txBytes,
            wirePacketsDecoded: decoded,
            splitPacketReassemblies: splits,
            coalescedPacketBatches: coalesced,
            qos0PubCount: q0,
            qos1PubCount: q1,
            qos1DupCount: q1Dup,
            pubAckSentCount: ackSent,
            pubAckDroppedCount: ackDrop,
            activeSessions: sessions
        )
    }
}

/// TCP byte-stream adapter diagnostics for `XYDModbusTCPServer` (v0.35.2).
public struct ModbusTCPStreamDiagnostics: Equatable, Sendable {
    public let tcpRxChunks: Int
    public let tcpRxBytes: Int
    public let tcpTxBytes: Int
    public let streamFramesDecoded: Int
    public let splitFrameReassemblies: Int
    public let coalescedFrameBatches: Int
    public let busyExceptions: Int
    public let badProtocolResponses: Int
    public let activeSessions: Int

    public static func parse(_ raw: String) throws -> ModbusTCPStreamDiagnostics {
        let f = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard f.count >= 9,
              let rxChunks = Int(f[0]), let rxBytes = Int(f[1]), let txBytes = Int(f[2]),
              let decoded = Int(f[3]), let splits = Int(f[4]), let coalesced = Int(f[5]),
              let busy = Int(f[6]), let badPid = Int(f[7]), let sessions = Int(f[8]) else {
            throw LabFailure("Modbus TCP 字节流诊断格式无效：\(raw)")
        }
        return ModbusTCPStreamDiagnostics(
            tcpRxChunks: rxChunks,
            tcpRxBytes: rxBytes,
            tcpTxBytes: txBytes,
            streamFramesDecoded: decoded,
            splitFrameReassemblies: splits,
            coalescedFrameBatches: coalesced,
            busyExceptions: busy,
            badProtocolResponses: badPid,
            activeSessions: sessions
        )
    }
}

/// 32-word SRAM telemetry block (`0x20000000`) exported by `mqtt-modbus-client.elf` (v0.35.2).
public struct MQTTModbusClientTelemetry: Equatable, Sendable {
    public static let expectedMagic: UInt32 = 0x4D51_4D42 // "MQMB"
    public static let baseAddress: UInt32 = 0x2000_0000
    public static let wordCount = 32

    public let magic: UInt32
    public let phase: UInt32
    public let cmdSeq: UInt32
    public let cmdDone: UInt32
    public let mqttConnected: UInt32
    public let mqttSubAckCount: UInt32
    public let mqttQos0TxCount: UInt32
    public let mqttQos1TxCount: UInt32
    public let mqttQos1AckCount: UInt32
    public let mqttQos1RetxCount: UInt32
    public let mqttRxSubMatchCount: UInt32
    public let mqttSplitTxCount: UInt32
    public let mqttCoalescedTxCount: UInt32
    public let mqttReconnectCount: UInt32
    public let mqttPingRespCount: UInt32
    public let modbusReadOkCount: UInt32
    public let modbusReadHr0: UInt32
    public let modbusReadHr1: UInt32
    public let modbusReadHr2: UInt32
    public let modbusWriteOkCount: UInt32
    public let modbusSplitOkCount: UInt32
    public let modbusCoalescedOkCount: UInt32
    public let modbusBusyExcCount: UInt32
    public let modbusBadPidRejectCount: UInt32
    public let modbusTidMatchCount: UInt32
    public let modbusTidMismatchCount: UInt32
    public let netTaskEnabled: UInt32
    public let arpResolvedMask: UInt32
    public let rxFrames: UInt32
    public let txFrames: UInt32
    public let heartbeat: UInt32
    public let lastError: UInt32

    public var isValid: Bool { magic == Self.expectedMagic }

    public static func decode(words w: [UInt32]) throws -> MQTTModbusClientTelemetry {
        guard w.count >= wordCount else {
            throw LabFailure("MQTT/Modbus 固件遥测区长度不足（需要 \(wordCount) 字，实际 \(w.count) 字）。")
        }
        return MQTTModbusClientTelemetry(
            magic: w[0],
            phase: w[1],
            cmdSeq: w[2],
            cmdDone: w[3],
            mqttConnected: w[4],
            mqttSubAckCount: w[5],
            mqttQos0TxCount: w[6],
            mqttQos1TxCount: w[7],
            mqttQos1AckCount: w[8],
            mqttQos1RetxCount: w[9],
            mqttRxSubMatchCount: w[10],
            mqttSplitTxCount: w[11],
            mqttCoalescedTxCount: w[12],
            mqttReconnectCount: w[13],
            mqttPingRespCount: w[14],
            modbusReadOkCount: w[15],
            modbusReadHr0: w[16],
            modbusReadHr1: w[17],
            modbusReadHr2: w[18],
            modbusWriteOkCount: w[19],
            modbusSplitOkCount: w[20],
            modbusCoalescedOkCount: w[21],
            modbusBusyExcCount: w[22],
            modbusBadPidRejectCount: w[23],
            modbusTidMatchCount: w[24],
            modbusTidMismatchCount: w[25],
            netTaskEnabled: w[26],
            arpResolvedMask: w[27],
            rxFrames: w[28],
            txFrames: w[29],
            heartbeat: w[30],
            lastError: w[31]
        )
    }
}

/// Cross-verifies MCU firmware business results against MQTT Broker / Modbus TCP Server state
/// and ensures neither peer generates autonomous updates once the MCU network task is stopped.
public enum MQTTModbusSessionAudit {
    public struct Result: Equatable, Sendable {
        public let passed: Bool
        public let issues: [String]
    }

    public static func verifyEndToEnd(
        telemetry: MQTTModbusClientTelemetry,
        mqttSnap: MQTTSnapshot,
        mqttStream: MQTTStreamDiagnostics,
        modbusSnap: ModbusTCPSnapshot,
        modbusStream: ModbusTCPStreamDiagnostics,
        expectedWrittenHR2: UInt16 = 1555
    ) -> Result {
        var issues = [String]()
        if !telemetry.isValid { issues.append("固件遥测魔数无效") }
        if telemetry.lastError != 0 { issues.append("固件报告错误码 0x\(String(telemetry.lastError, radix: 16))") }

        // MQTT checks
        if telemetry.mqttSubAckCount < 1 || mqttSnap.subscriptions.isEmpty {
            issues.append("MQTT 订阅未完成或 Broker 未记录订阅")
        }
        if telemetry.mqttQos0TxCount < 1 || mqttStream.qos0PubCount < 1 {
            issues.append("MQTT QoS 0 发布未记录")
        }
        if telemetry.mqttQos1TxCount < 1 || telemetry.mqttQos1AckCount < 1 || mqttStream.pubAckSentCount < 1 {
            issues.append("MQTT QoS 1 发布/PUBACK 确认未闭环")
        }
        if telemetry.mqttQos1RetxCount < 1 || mqttStream.pubAckDroppedCount < 1 || mqttStream.qos1DupCount < 1 {
            issues.append("MQTT PUBACK 丢失与 DUP 重传未验证")
        }
        if telemetry.mqttRxSubMatchCount < 1 || mqttSnap.pubRxCount < 1 {
            issues.append("MQTT 订阅回环下发未匹配")
        }
        if telemetry.mqttSplitTxCount < 1 || mqttStream.splitPacketReassemblies < 1 {
            issues.append("MQTT 拆包重组未触发")
        }
        if telemetry.mqttCoalescedTxCount < 1 || mqttStream.coalescedPacketBatches < 1 {
            issues.append("MQTT 粘包连续解码未触发")
        }
        if telemetry.mqttReconnectCount < 1 || mqttSnap.reconnectAttempts < 1 {
            issues.append("MQTT 断线重连未完成")
        }
        if telemetry.mqttPingRespCount < 1 || mqttSnap.pingCount < 1 {
            issues.append("MQTT 保活 PINGREQ/PINGRESP 未闭环")
        }

        // Modbus TCP checks
        if telemetry.modbusReadOkCount < 1 || telemetry.modbusReadHr0 != 5000 || telemetry.modbusReadHr1 != 250 || telemetry.modbusReadHr2 != 1000 {
            issues.append("Modbus FC 0x03 读回保持寄存器值与 PLC 预设不一致")
        }
        if telemetry.modbusWriteOkCount < 1 || (modbusSnap.holdingRegisters.count > 2 ? modbusSnap.holdingRegisters[2] : 0) != expectedWrittenHR2 {
            issues.append("Modbus FC 0x06 写 HR[2]=\(expectedWrittenHR2) 未反映到服务器寄存器")
        }
        if telemetry.modbusSplitOkCount < 1 || modbusStream.splitFrameReassemblies < 1 {
            issues.append("Modbus TCP 拆包重组未触发")
        }
        if telemetry.modbusCoalescedOkCount < 1 || modbusStream.coalescedFrameBatches < 1 {
            issues.append("Modbus TCP 粘包批量解码未触发")
        }
        if telemetry.modbusBusyExcCount < 1 || modbusStream.busyExceptions < 1 {
            issues.append("Modbus PLC 忙 (0x06) 异常未观测")
        }
        if telemetry.modbusBadPidRejectCount < 1 || modbusStream.badProtocolResponses < 1 {
            issues.append("Modbus 错误协议 ID (PID != 0x0000) 拒收未验证")
        }
        if telemetry.modbusTidMatchCount < 4 || telemetry.modbusTidMismatchCount != 0 {
            issues.append("Modbus 事务号 TID 匹配异常（match=\(telemetry.modbusTidMatchCount), mismatch=\(telemetry.modbusTidMismatchCount)）")
        }

        return Result(passed: issues.isEmpty, issues: issues)
    }

    public static func verifyNoAutonomousUpdates(
        beforeMqtt: MQTTSnapshot,
        afterMqtt: MQTTSnapshot,
        beforeModbus: ModbusTCPSnapshot,
        afterModbus: ModbusTCPSnapshot
    ) -> Result {
        var issues = [String]()
        if afterMqtt.pubTxCount != beforeMqtt.pubTxCount || afterMqtt.pubRxCount != beforeMqtt.pubRxCount
            || afterMqtt.connectCount != beforeMqtt.connectCount || afterMqtt.pingCount != beforeMqtt.pingCount {
            issues.append("关闭 MCU 网络任务后 MQTT Broker 自行产生了计数更新")
        }
        if afterModbus.requestCount != beforeModbus.requestCount || afterModbus.successCount != beforeModbus.successCount
            || afterModbus.holdingRegisters != beforeModbus.holdingRegisters || afterModbus.coils != beforeModbus.coils {
            issues.append("关闭 MCU 网络任务后 Modbus TCP 服务器自行产生了业务更新")
        }
        return Result(passed: issues.isEmpty, issues: issues)
    }
}

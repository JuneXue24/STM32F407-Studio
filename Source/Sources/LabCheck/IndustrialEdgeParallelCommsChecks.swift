import Foundation
import LabCore

/// 离线自检第 62 项（Phase 14 · v0.42.5 · IndustrialEdge CAN 与 RS485 并行通信）：
/// 验证：
/// 1) 统一信号定义与版本表（转速、电流、温度、振动、故障位，含符号/缩放/字节序及示例对照 CAN 0x321 / PLC HR16–19 与固件 RS485 HR0–HR5）；
/// 2) 明确区分 Modbus RTU（无 MBAP、尾部 CRC-16）与 Modbus TCP（7B MBAP、无尾部 CRC-16）帧封装；
/// 3) 同一采样序号下应用记录、CAN 载荷（0x321 受控单样本窗口 + 0x322 序号）与 Modbus 寄存器完全一致（含负转速/负电流/负温度）；
/// 4) 断开 CAN 或断开 RS485 任意一路后，另一路保持正常并准确报告故障来源。
func checkIndustrialEdgeParallelComms() throws {
    let healthy = IndustrialEdgeParallelCommsRunner.run(scenario: .bothHealthy)
    let rtuSample = healthy.rs485RTUFrames.first
    let tcpSample = healthy.legacyPLCTCPFrames.first
    let framingDistinctOk = (rtuSample?.encapsulation == .modbusRTU)
        && (rtuSample?.isCRC16Valid == true)
        && (tcpSample?.encapsulation == .modbusTCP)
        && (tcpSample?.isMBAPValid == true)
        && (rtuSample?.rawBytes.count == 3 + 12 + 2)
        && (tcpSample?.rawBytes.count == 9 + 8)

    let healthyOk = healthy.isFullyHealthy
        && healthy.schema.schemaVersion == 1
        && healthy.schema.fields.count == 5
        && healthy.rows.count == 4
        && healthy.rows.allSatisfy {
            $0.canAlignment == .controlledSingleSampleWindow
                && $0.rs485Alignment == .sequenceNumber
                && $0.legacyPLCTCPAlignment == .controlledSingleSampleWindow
        }
        && framingDistinctOk

    let canDown = IndustrialEdgeParallelCommsRunner.run(scenario: .canDisconnected)
    let canDownOk = !canDown.isFullyHealthy
        && canDown.faults.contains { $0.source == .canBusDisconnected }
        && canDown.rows.allSatisfy { !$0.canMatched && $0.rs485RTUMatched && $0.legacyPLCTCPMatched }

    let rs485Down = IndustrialEdgeParallelCommsRunner.run(scenario: .rs485Disconnected)
    let rs485DownOk = !rs485Down.isFullyHealthy
        && rs485Down.faults.contains { $0.source == .rs485BusDisconnected }
        && rs485Down.rows.allSatisfy { $0.canMatched && !$0.rs485RTUMatched && $0.legacyPLCTCPMatched }

    try check(
        healthyOk && canDownOk && rs485DownOk,
        "IndustrialEdge CAN 与 RS485 并行通信：统一缩放/字节序版本表、RTU/TCP 封装区分、跨协议序号与单样本窗对齐及单路断连隔离均验证通过"
    )
}

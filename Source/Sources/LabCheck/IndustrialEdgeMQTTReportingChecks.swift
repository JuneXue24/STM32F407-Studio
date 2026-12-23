import Foundation
import LabCore

/// 离线自检第 63 项（Phase 14 · v0.43.0 · IndustrialEdge MQTT 数据上报）：
/// 验证：
/// 1) 首次连接与持续上报：同时支持项目配置主题与兼容主题 `stm32/telemetry/motor`，完整记录设备 ID、业务序号、会话与消息 ID 对应关系；
/// 2) 断线重连：离线期间仅停留在本地入队，重连建立新会话后自动续传并通过独立对端账本验证；
/// 3) 确认延后与重复投递：PUBACK 超时触发固件 `DUP=1` 重试，对端账本记录 2 次原始到达但业务去重仅处理 1 次；
/// 4) 明确区分本地入队、传输确认与对端业务处理：面板显示“已发送”但对端未到达时必须拦截为失败（`panelSentWithoutPeerEvidence`）。
func checkIndustrialEdgeMQTTReporting() throws {
    let initial = IndustrialEdgeMQTTReportScenarioRunner.run(scenario: .initialConnectAndContinuousReporting)
    let initialOk = initial.allVerifiedReceived
        && initial.connectCount == 1
        && initial.correlations.count == 4
        && initial.correlations[0].topic == "industrialedge/f407/telemetry"
        && initial.correlations[3].topic == "stm32/telemetry/motor"
        && initial.peerLedger.processedBusinessKeys.count == 4

    let reconnect = IndustrialEdgeMQTTReportScenarioRunner.run(scenario: .reconnectRecovery)
    let seq3 = reconnect.correlations.first { $0.businessSequence == 3 }
    let reconnectOk = reconnect.allVerifiedReceived
        && reconnect.connectCount == 2
        && reconnect.reconnectCount == 1
        && seq3?.sessionID == 2
        && reconnect.peerLedger.processedBusinessKeys.count == 4

    let delayed = IndustrialEdgeMQTTReportScenarioRunner.run(scenario: .delayedAckAndDuplicateDelivery)
    let delayedSeq2 = delayed.correlations.first { $0.businessSequence == 2 }
    let seq2Arrivals = delayed.peerLedger.arrivals.filter { $0.businessSequence == 2 }
    let delayedOk = delayed.allVerifiedReceived
        && (delayedSeq2?.attemptCount ?? 0) == 2
        && seq2Arrivals.count == 2
        && seq2Arrivals[1].dupFlag == true
        && seq2Arrivals[1].wasDuplicateBusinessKey == true
        && delayed.peerLedger.processedBusinessKeys.count == 2

    let falseSent = IndustrialEdgeMQTTReportScenarioRunner.run(scenario: .panelSentNotProofOfReceipt)
    let falseSentOk = !falseSent.allVerifiedReceived
        && falseSent.correlations.first?.panelShowsSent == true
        && falseSent.correlations.first?.isPanelSentWithoutPeerEvidence == true
        && falseSent.peerLedger.arrivals.isEmpty
        && falseSent.diagnostics.contains { $0.kind == .panelSentWithoutPeerEvidence }

    try check(
        initialOk && reconnectOk && delayedOk && falseSentOk,
        "IndustrialEdge MQTT 数据上报：首次连接与持续上报、断线重连续传、确认延后重复投递去重及“已发送不等于已接收”守卫均验证通过"
    )
}

import Foundation
import LabCore

/// 离线自检第 59 项（Phase 14 · v0.42.2 · IndustrialEdge 多传感器周期采集）：
/// 验证：
/// 1) 标称工况下 4 路多速率传感器按各自周期采集、总线/队列 100% 关联、时间窗对齐保留原始采集时间且零告警；
/// 2) 温度阶跃输入在固定虚拟时刻生效，TMP102 换算值准确跳变且无缺样/周期漂移；
/// 3) 振动变化输入在固定虚拟时刻生效，ADXL345 原始/换算值准确更新且无缺样/周期漂移；
/// 4) 单设备离线与恢复：离线期间样本 `rawValue/convertedValue` 严格为 `nil`（不伪造成零值）、检出离线与过期标记、恢复后回归正常，且其余 3 路传感器持续按计划运行。
func checkIndustrialEdgeMultiSensor() throws {
    // 1. 标称工况
    let nominal = IndustrialEdgeMultiSensorScenarioRunner.run(scenario: .nominal, durationMS: 500)
    let nominalAlignedFrame = nominal.alignedFrames.first { $0.windowTimeMS == 20 }
    let tmpAt20 = nominalAlignedFrame?.slots["tmp102"]
    let nominalOk = nominal.isHealthy
        && nominal.sensors.count == 4
        && nominal.samples.count == nominal.busEvents.count
        && nominal.samples.count == nominal.queueMessages.count
        && tmpAt20?.originalCaptureTimeMS == 0
        && tmpAt20?.updatedInWindow == false
        && tmpAt20?.isStale == false

    // 2. 温度阶跃
    let tempStep = IndustrialEdgeMultiSensorScenarioRunner.run(
        scenario: .temperatureStep(atMS: 180, newRaw: 800), // 50.0 °C
        durationMS: 400
    )
    let tmpBefore = tempStep.samples(for: "tmp102").first { $0.timestampMS == 150 }
    let tmpAfter = tempStep.samples(for: "tmp102").first { $0.timestampMS == 200 }
    let tempStepOk = tempStep.isHealthy
        && tmpBefore?.rawValue == 400
        && tmpBefore?.convertedValue == 25.0
        && tmpAfter?.rawValue == 800
        && tmpAfter?.convertedValue == 50.0

    // 3. 振动变化
    let vibChange = IndustrialEdgeMultiSensorScenarioRunner.run(
        scenario: .vibrationChange(atMS: 100, newRaw: 100), // 390.0 mg
        durationMS: 300
    )
    let vibBefore = vibChange.samples(for: "adxl345").first { $0.timestampMS == 80 }
    let vibAfter = vibChange.samples(for: "adxl345").first { $0.timestampMS == 100 }
    let vibOk = vibChange.isHealthy
        && vibBefore?.rawValue == 10
        && vibAfter?.rawValue == 100
        && vibAfter?.convertedValue == 390.0

    // 4. 单设备离线与恢复
    let offlineRecover = IndustrialEdgeMultiSensorScenarioRunner.run(
        scenario: .singleDeviceOfflineAndRecover(sensorID: "tmp102", offlineFromMS: 100, recoverAtMS: 300),
        durationMS: 500
    )
    let tmpOfflineSamples = offlineRecover.samples(for: "tmp102").filter { $0.timestampMS >= 100 && $0.timestampMS < 300 }
    let tmpRecoveredSample = offlineRecover.samples(for: "tmp102").first { $0.timestampMS == 300 }
    let otherSensorsOK = ["adxl345", "ina219", "voltage_divider"].allSatisfy { sid in
        let list = offlineRecover.samples(for: sid)
        return !list.isEmpty && list.allSatisfy { $0.valid && !$0.offline && $0.rawValue != nil }
    }
    let offlineOk = !offlineRecover.isHealthy
        && !tmpOfflineSamples.isEmpty
        && tmpOfflineSamples.allSatisfy { !$0.valid && $0.offline && $0.rawValue == nil && $0.convertedValue == nil }
        && tmpRecoveredSample?.valid == true
        && tmpRecoveredSample?.offline == false
        && tmpRecoveredSample?.rawValue == 400
        && offlineRecover.diagnostics(of: .faultZeroValueLeak).isEmpty
        && offlineRecover.diagnostics(of: .missingSamples).isEmpty
        && offlineRecover.diagnostics(of: .periodDrift).isEmpty
        && !offlineRecover.diagnostics(of: .deviceOffline).isEmpty
        && !offlineRecover.diagnostics(of: .staleData).isEmpty
        && otherSensorsOK

    // 5. 故障值伪造为零值必须被监控器拦截
    let leakedSample = IndustrialEdgeSensorSample(
        sensorID: "tmp102",
        sequenceNumber: 1,
        timestampMS: 0,
        rawValue: 0,
        convertedValue: 0.0,
        unit: "°C",
        valid: false,
        offline: true,
        busEventID: "bus-tmp102-1",
        queueMessageID: "q-tmp102-1"
    )
    let leakDiags = IndustrialEdgeMultiSensorMonitor.analyze(
        sensors: [IndustrialEdgeSensorSpec.defaultSensors[0]],
        durationMS: 0,
        busEvents: [IndustrialEdgeBusEvent(id: "bus-tmp102-1", timestampMS: 0, sensorID: "tmp102", busLabel: "I2C2 0x48", ok: false, rawPayload: nil)],
        samples: [leakedSample],
        queueMessages: [IndustrialEdgeQueueSampleMessage(id: "q-tmp102-1", enqueuedAtMS: 0, sensorID: "tmp102", sequenceNumber: 1, busEventID: "bus-tmp102-1", valid: false, offline: true)],
        alignedFrames: []
    )
    let leakBlockedOk = leakDiags.contains { $0.kind == .faultZeroValueLeak && $0.sensorID == "tmp102" }

    try check(
        nominalOk && tempStepOk && vibOk && offlineOk && leakBlockedOk,
        "IndustrialEdge 多传感器周期采集：多速率时间窗对齐、温度阶跃、振动变化、单设备离线恢复与防伪零值均验证通过"
    )
}

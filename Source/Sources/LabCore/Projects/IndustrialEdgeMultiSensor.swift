import Foundation

// MARK: - Sensor Specification & Kind

public enum IndustrialEdgeSensorKind: String, Codable, CaseIterable, Sendable {
    case tmp102 = "tmp102"
    case adxl345 = "adxl345"
    case ina219 = "ina219"
    case voltageDivider = "voltage_divider"

    public var displayName: String {
        switch self {
        case .tmp102: return "TMP102 温度传感器"
        case .adxl345: return "ADXL345 三轴加速度计"
        case .ina219: return "INA219 电流/功率传感器"
        case .voltageDivider: return "分压采样通道"
        }
    }

    public var busLabel: String {
        switch self {
        case .tmp102: return "I2C2 0x48"
        case .adxl345: return "I2C2 0x53"
        case .ina219: return "I2C2 0x40"
        case .voltageDivider: return "ADC1_IN1"
        }
    }

    public var unit: String {
        switch self {
        case .tmp102: return "°C"
        case .adxl345: return "mg"
        case .ina219: return "mA"
        case .voltageDivider: return "mV"
        }
    }
}

public struct IndustrialEdgeSensorSpec: Codable, Equatable, Sendable {
    public let id: String
    public let kind: IndustrialEdgeSensorKind
    public let periodMS: Int
    public let maxAgeMS: Int
    public let busLabel: String
    public let unit: String
    public let baselineRaw: Int

    public init(
        id: String,
        kind: IndustrialEdgeSensorKind,
        periodMS: Int,
        maxAgeMS: Int,
        busLabel: String,
        unit: String,
        baselineRaw: Int
    ) {
        self.id = id
        self.kind = kind
        self.periodMS = periodMS
        self.maxAgeMS = maxAgeMS
        self.busLabel = busLabel
        self.unit = unit
        self.baselineRaw = baselineRaw
    }

    /// 换算原始寄存器/ADC 值为工程物理量
    public func convert(raw: Int) -> Double {
        switch kind {
        case .tmp102:
            // TMP102: 0.0625 °C / LSB
            return Double(raw) * 0.0625
        case .adxl345:
            // ADXL345: ~3.9 mg / LSB (full resolution)
            return Double(raw) * 3.9
        case .ina219:
            // INA219: 0.5 mA / LSB
            return Double(raw) * 0.5
        case .voltageDivider:
            // 12-bit ADC (0..4095) -> 0..3300 mV, 2:1 divider -> 0..6600 mV
            return Double(raw) * 6600.0 / 4095.0
        }
    }

    public static let defaultSensors: [IndustrialEdgeSensorSpec] = [
        IndustrialEdgeSensorSpec(
            id: "tmp102",
            kind: .tmp102,
            periodMS: 50,
            maxAgeMS: 120,
            busLabel: IndustrialEdgeSensorKind.tmp102.busLabel,
            unit: IndustrialEdgeSensorKind.tmp102.unit,
            baselineRaw: 400 // 25.0 °C
        ),
        IndustrialEdgeSensorSpec(
            id: "adxl345",
            kind: .adxl345,
            periodMS: 20,
            maxAgeMS: 60,
            busLabel: IndustrialEdgeSensorKind.adxl345.busLabel,
            unit: IndustrialEdgeSensorKind.adxl345.unit,
            baselineRaw: 10 // 39.0 mg
        ),
        IndustrialEdgeSensorSpec(
            id: "ina219",
            kind: .ina219,
            periodMS: 40,
            maxAgeMS: 100,
            busLabel: IndustrialEdgeSensorKind.ina219.busLabel,
            unit: IndustrialEdgeSensorKind.ina219.unit,
            baselineRaw: 240 // 120.0 mA
        ),
        IndustrialEdgeSensorSpec(
            id: "voltage_divider",
            kind: .voltageDivider,
            periodMS: 100,
            maxAgeMS: 220,
            busLabel: IndustrialEdgeSensorKind.voltageDivider.busLabel,
            unit: IndustrialEdgeSensorKind.voltageDivider.unit,
            baselineRaw: 2048 // ~3300.8 mV
        )
    ]
}

// MARK: - Scheduled Input Events

public enum IndustrialEdgeSensorInputKind: String, Codable, Sendable {
    case setValue = "set_value"
    case offline = "offline"
    case recover = "recover"
}

public struct IndustrialEdgeSensorInputEvent: Codable, Equatable, Sendable {
    public let atMS: Int
    public let sensorID: String
    public let kind: IndustrialEdgeSensorInputKind
    public let rawValue: Int?
    public let note: String

    public init(
        atMS: Int,
        sensorID: String,
        kind: IndustrialEdgeSensorInputKind,
        rawValue: Int? = nil,
        note: String = ""
    ) {
        self.atMS = atMS
        self.sensorID = sensorID
        self.kind = kind
        self.rawValue = rawValue
        self.note = note
    }
}

// MARK: - Bus Events, Samples & Queue Messages

public struct IndustrialEdgeBusEvent: Codable, Equatable, Sendable {
    public let id: String
    public let timestampMS: Int
    public let sensorID: String
    public let busLabel: String
    public let ok: Bool
    public let rawPayload: Int?
    public let errorDetail: String?

    public init(
        id: String,
        timestampMS: Int,
        sensorID: String,
        busLabel: String,
        ok: Bool,
        rawPayload: Int?,
        errorDetail: String? = nil
    ) {
        self.id = id
        self.timestampMS = timestampMS
        self.sensorID = sensorID
        self.busLabel = busLabel
        self.ok = ok
        self.rawPayload = rawPayload
        self.errorDetail = errorDetail
    }
}

public struct IndustrialEdgeSensorSample: Codable, Equatable, Sendable {
    public let sensorID: String
    public let sequenceNumber: Int
    public let timestampMS: Int
    /// 故障/离线时必须为 nil，严禁填 0
    public let rawValue: Int?
    /// 故障/离线时必须为 nil，严禁填 0.0
    public let convertedValue: Double?
    public let unit: String
    public let valid: Bool
    public let offline: Bool
    public let busEventID: String
    public let queueMessageID: String

    public init(
        sensorID: String,
        sequenceNumber: Int,
        timestampMS: Int,
        rawValue: Int?,
        convertedValue: Double?,
        unit: String,
        valid: Bool,
        offline: Bool,
        busEventID: String,
        queueMessageID: String
    ) {
        self.sensorID = sensorID
        self.sequenceNumber = sequenceNumber
        self.timestampMS = timestampMS
        self.rawValue = rawValue
        self.convertedValue = convertedValue
        self.unit = unit
        self.valid = valid
        self.offline = offline
        self.busEventID = busEventID
        self.queueMessageID = queueMessageID
    }
}

public struct IndustrialEdgeQueueSampleMessage: Codable, Equatable, Sendable {
    public let id: String
    public let enqueuedAtMS: Int
    public let sensorID: String
    public let sequenceNumber: Int
    public let busEventID: String
    public let valid: Bool
    public let offline: Bool

    public init(
        id: String,
        enqueuedAtMS: Int,
        sensorID: String,
        sequenceNumber: Int,
        busEventID: String,
        valid: Bool,
        offline: Bool
    ) {
        self.id = id
        self.enqueuedAtMS = enqueuedAtMS
        self.sensorID = sensorID
        self.sequenceNumber = sequenceNumber
        self.busEventID = busEventID
        self.valid = valid
        self.offline = offline
    }
}

// MARK: - Time-Window Alignment

public struct IndustrialEdgeAlignedSensorSlot: Codable, Equatable, Sendable {
    public let sensorID: String
    public let windowTimeMS: Int
    /// 保留最近一次采集的原始时间戳（未在本时间窗更新时保持不变）
    public let originalCaptureTimeMS: Int?
    public let updatedInWindow: Bool
    public let isStale: Bool
    public let ageMS: Int?
    public let sequenceNumber: Int?
    public let rawValue: Int?
    public let convertedValue: Double?
    public let unit: String
    public let valid: Bool
    public let offline: Bool
    public let busEventID: String?
    public let queueMessageID: String?

    public init(
        sensorID: String,
        windowTimeMS: Int,
        originalCaptureTimeMS: Int?,
        updatedInWindow: Bool,
        isStale: Bool,
        ageMS: Int?,
        sequenceNumber: Int?,
        rawValue: Int?,
        convertedValue: Double?,
        unit: String,
        valid: Bool,
        offline: Bool,
        busEventID: String?,
        queueMessageID: String?
    ) {
        self.sensorID = sensorID
        self.windowTimeMS = windowTimeMS
        self.originalCaptureTimeMS = originalCaptureTimeMS
        self.updatedInWindow = updatedInWindow
        self.isStale = isStale
        self.ageMS = ageMS
        self.sequenceNumber = sequenceNumber
        self.rawValue = rawValue
        self.convertedValue = convertedValue
        self.unit = unit
        self.valid = valid
        self.offline = offline
        self.busEventID = busEventID
        self.queueMessageID = queueMessageID
    }
}

public struct IndustrialEdgeAlignedFrame: Codable, Equatable, Sendable {
    public let windowTimeMS: Int
    public let slots: [String: IndustrialEdgeAlignedSensorSlot]

    public init(windowTimeMS: Int, slots: [String: IndustrialEdgeAlignedSensorSlot]) {
        self.windowTimeMS = windowTimeMS
        self.slots = slots
    }
}

// MARK: - Monitor & Diagnostics

public enum IndustrialEdgeMultiSensorDiagnosticKind: String, Codable, Sendable {
    case missingSamples = "missing_samples"
    case staleData = "stale_data"
    case deviceOffline = "device_offline"
    case faultZeroValueLeak = "fault_zero_value_leak"
    case missingBusCorrelation = "missing_bus_correlation"
    case missingQueueCorrelation = "missing_queue_correlation"
    case periodDrift = "period_drift"
}

public struct IndustrialEdgeMultiSensorDiagnostic: Codable, Equatable, Sendable {
    public let kind: IndustrialEdgeMultiSensorDiagnosticKind
    public let sensorID: String
    public let timestampMS: Int
    public let detail: String

    public init(
        kind: IndustrialEdgeMultiSensorDiagnosticKind,
        sensorID: String,
        timestampMS: Int,
        detail: String
    ) {
        self.kind = kind
        self.sensorID = sensorID
        self.timestampMS = timestampMS
        self.detail = detail
    }
}

public struct IndustrialEdgeMultiSensorReport: Codable, Equatable, Sendable {
    public let scenarioName: String
    public let durationMS: Int
    public let windowStepMS: Int
    public let sensors: [IndustrialEdgeSensorSpec]
    public let busEvents: [IndustrialEdgeBusEvent]
    public let samples: [IndustrialEdgeSensorSample]
    public let queueMessages: [IndustrialEdgeQueueSampleMessage]
    public let alignedFrames: [IndustrialEdgeAlignedFrame]
    public let diagnostics: [IndustrialEdgeMultiSensorDiagnostic]

    public var isHealthy: Bool {
        diagnostics.isEmpty
    }

    public func samples(for sensorID: String) -> [IndustrialEdgeSensorSample] {
        samples.filter { $0.sensorID == sensorID }
    }

    public func diagnostics(of kind: IndustrialEdgeMultiSensorDiagnosticKind) -> [IndustrialEdgeMultiSensorDiagnostic] {
        diagnostics.filter { $0.kind == kind }
    }
}

public enum IndustrialEdgeMultiSensorMonitor {
    public static func analyze(
        sensors: [IndustrialEdgeSensorSpec],
        durationMS: Int,
        busEvents: [IndustrialEdgeBusEvent],
        samples: [IndustrialEdgeSensorSample],
        queueMessages: [IndustrialEdgeQueueSampleMessage],
        alignedFrames: [IndustrialEdgeAlignedFrame],
        periodToleranceMS: Int = 2
    ) -> [IndustrialEdgeMultiSensorDiagnostic] {
        var diagnostics: [IndustrialEdgeMultiSensorDiagnostic] = []

        let busByID = Dictionary(uniqueKeysWithValues: busEvents.map { ($0.id, $0) })
        let queueByID = Dictionary(uniqueKeysWithValues: queueMessages.map { ($0.id, $0) })

        for sample in samples {
            // 1. 故障值不得被当成真实零值
            if (!sample.valid || sample.offline) && (sample.rawValue != nil || sample.convertedValue != nil) {
                diagnostics.append(
                    IndustrialEdgeMultiSensorDiagnostic(
                        kind: .faultZeroValueLeak,
                        sensorID: sample.sensorID,
                        timestampMS: sample.timestampMS,
                        detail: "无效/离线样本 seq=\(sample.sequenceNumber) 携带了非空数值 raw=\(String(describing: sample.rawValue)) converted=\(String(describing: sample.convertedValue))"
                    )
                )
            }

            // 2. 总线事件关联检查
            guard let busEvent = busByID[sample.busEventID], busEvent.sensorID == sample.sensorID else {
                diagnostics.append(
                    IndustrialEdgeMultiSensorDiagnostic(
                        kind: .missingBusCorrelation,
                        sensorID: sample.sensorID,
                        timestampMS: sample.timestampMS,
                        detail: "样本 seq=\(sample.sequenceNumber) 缺少匹配的总线事件 \(sample.busEventID)"
                    )
                )
                continue
            }

            // 3. 业务队列消息关联检查
            guard let queueMsg = queueByID[sample.queueMessageID],
                  queueMsg.sensorID == sample.sensorID,
                  queueMsg.sequenceNumber == sample.sequenceNumber,
                  queueMsg.busEventID == sample.busEventID else {
                diagnostics.append(
                    IndustrialEdgeMultiSensorDiagnostic(
                        kind: .missingQueueCorrelation,
                        sensorID: sample.sensorID,
                        timestampMS: sample.timestampMS,
                        detail: "样本 seq=\(sample.sequenceNumber) 缺少匹配的队列消息 \(sample.queueMessageID)"
                    )
                )
                continue
            }

            // 4. 设备离线诊断
            if sample.offline {
                diagnostics.append(
                    IndustrialEdgeMultiSensorDiagnostic(
                        kind: .deviceOffline,
                        sensorID: sample.sensorID,
                        timestampMS: sample.timestampMS,
                        detail: "设备在 \(sample.timestampMS) ms 离线（seq=\(sample.sequenceNumber)）"
                    )
                )
            }
        }

        // 5. 周期与缺样检查
        for sensor in sensors {
            let sensorSamples = samples
                .filter { $0.sensorID == sensor.id }
                .sorted { $0.timestampMS < $1.timestampMS }

            let expectedCount = (durationMS / sensor.periodMS) + 1
            if sensorSamples.count < expectedCount {
                diagnostics.append(
                    IndustrialEdgeMultiSensorDiagnostic(
                        kind: .missingSamples,
                        sensorID: sensor.id,
                        timestampMS: durationMS,
                        detail: "预期 \(expectedCount) 个样本，实际仅采集 \(sensorSamples.count) 个"
                    )
                )
            }

            for idx in 1..<sensorSamples.count {
                let delta = sensorSamples[idx].timestampMS - sensorSamples[idx - 1].timestampMS
                if abs(delta - sensor.periodMS) > periodToleranceMS {
                    diagnostics.append(
                        IndustrialEdgeMultiSensorDiagnostic(
                            kind: .periodDrift,
                            sensorID: sensor.id,
                            timestampMS: sensorSamples[idx].timestampMS,
                            detail: "采样间隔 \(delta) ms 偏离周期 \(sensor.periodMS) ms"
                        )
                    )
                }
            }
        }

        // 6. 过期标记检查
        for frame in alignedFrames {
            for (sensorID, slot) in frame.slots.sorted(by: { $0.key < $1.key }) where slot.isStale {
                diagnostics.append(
                    IndustrialEdgeMultiSensorDiagnostic(
                        kind: .staleData,
                        sensorID: sensorID,
                        timestampMS: frame.windowTimeMS,
                        detail: "时间窗 \(frame.windowTimeMS) ms 数据过期，age=\(slot.ageMS ?? -1) ms"
                    )
                )
            }
        }

        return diagnostics
    }
}

// MARK: - Deterministic Scenario Runner

public enum IndustrialEdgeMultiSensorScenario: Equatable, Sendable {
    case nominal
    case temperatureStep(atMS: Int, newRaw: Int)
    case vibrationChange(atMS: Int, newRaw: Int)
    case singleDeviceOfflineAndRecover(sensorID: String, offlineFromMS: Int, recoverAtMS: Int)

    public var name: String {
        switch self {
        case .nominal:
            return "nominal"
        case .temperatureStep(let atMS, let newRaw):
            return "temperature_step_\(atMS)ms_raw\(newRaw)"
        case .vibrationChange(let atMS, let newRaw):
            return "vibration_change_\(atMS)ms_raw\(newRaw)"
        case .singleDeviceOfflineAndRecover(let sensorID, let fromMS, let recoverMS):
            return "offline_\(sensorID)_\(fromMS)to\(recoverMS)ms"
        }
    }

    public var events: [IndustrialEdgeSensorInputEvent] {
        switch self {
        case .nominal:
            return []
        case .temperatureStep(let atMS, let newRaw):
            return [
                IndustrialEdgeSensorInputEvent(
                    atMS: atMS,
                    sensorID: "tmp102",
                    kind: .setValue,
                    rawValue: newRaw,
                    note: "温度阶跃输入"
                )
            ]
        case .vibrationChange(let atMS, let newRaw):
            return [
                IndustrialEdgeSensorInputEvent(
                    atMS: atMS,
                    sensorID: "adxl345",
                    kind: .setValue,
                    rawValue: newRaw,
                    note: "振动幅值变化"
                )
            ]
        case .singleDeviceOfflineAndRecover(let sensorID, let offlineFromMS, let recoverAtMS):
            return [
                IndustrialEdgeSensorInputEvent(
                    atMS: offlineFromMS,
                    sensorID: sensorID,
                    kind: .offline,
                    rawValue: nil,
                    note: "模拟设备离线/NACK"
                ),
                IndustrialEdgeSensorInputEvent(
                    atMS: recoverAtMS,
                    sensorID: sensorID,
                    kind: .recover,
                    rawValue: nil,
                    note: "模拟设备恢复在线"
                )
            ]
        }
    }
}

public enum IndustrialEdgeMultiSensorScenarioRunner {
    public static func run(
        scenario: IndustrialEdgeMultiSensorScenario,
        sensors: [IndustrialEdgeSensorSpec] = IndustrialEdgeSensorSpec.defaultSensors,
        durationMS: Int = 500,
        windowStepMS: Int = 20,
        extraEvents: [IndustrialEdgeSensorInputEvent] = []
    ) -> IndustrialEdgeMultiSensorReport {
        let allEvents = (scenario.events + extraEvents).sorted {
            if $0.atMS != $1.atMS { return $0.atMS < $1.atMS }
            return $0.sensorID < $1.sensorID
        }

        var currentRaw: [String: Int] = [:]
        var isOffline: [String: Bool] = [:]
        var nextSequence: [String: Int] = [:]
        var lastSampleBySensor: [String: IndustrialEdgeSensorSample] = [:]
        var lastValidCaptureTimeBySensor: [String: Int] = [:]
        for sensor in sensors {
            currentRaw[sensor.id] = sensor.baselineRaw
            isOffline[sensor.id] = false
            nextSequence[sensor.id] = 1
        }

        var busEvents: [IndustrialEdgeBusEvent] = []
        var samples: [IndustrialEdgeSensorSample] = []
        var queueMessages: [IndustrialEdgeQueueSampleMessage] = []
        var alignedFrames: [IndustrialEdgeAlignedFrame] = []

        var eventIndex = 0
        let tickStep = 10

        var t = 0
        while t <= durationMS {
            // 1. 应用固定虚拟时刻到达的输入事件
            while eventIndex < allEvents.count && allEvents[eventIndex].atMS <= t {
                let ev = allEvents[eventIndex]
                switch ev.kind {
                case .setValue:
                    if let raw = ev.rawValue {
                        currentRaw[ev.sensorID] = raw
                    }
                case .offline:
                    isOffline[ev.sensorID] = true
                case .recover:
                    isOffline[ev.sensorID] = false
                    if let raw = ev.rawValue {
                        currentRaw[ev.sensorID] = raw
                    }
                }
                eventIndex += 1
            }

            // 2. 按各传感器独立周期触发采集
            var updatedInThisWindow = Set<String>()
            for sensor in sensors {
                if t % sensor.periodMS == 0 {
                    let seq = nextSequence[sensor.id, default: 1]
                    nextSequence[sensor.id] = seq + 1

                    let offline = isOffline[sensor.id, default: false]
                    let busID = "bus-\(sensor.id)-\(seq)"
                    let queueID = "q-\(sensor.id)-\(seq)"

                    if offline {
                        let busEvent = IndustrialEdgeBusEvent(
                            id: busID,
                            timestampMS: t,
                            sensorID: sensor.id,
                            busLabel: sensor.busLabel,
                            ok: false,
                            rawPayload: nil,
                            errorDetail: "NACK / device offline"
                        )
                        // 严格保持故障值为 nil，不得伪造成 0
                        let sample = IndustrialEdgeSensorSample(
                            sensorID: sensor.id,
                            sequenceNumber: seq,
                            timestampMS: t,
                            rawValue: nil,
                            convertedValue: nil,
                            unit: sensor.unit,
                            valid: false,
                            offline: true,
                            busEventID: busID,
                            queueMessageID: queueID
                        )
                        let queueMsg = IndustrialEdgeQueueSampleMessage(
                            id: queueID,
                            enqueuedAtMS: t,
                            sensorID: sensor.id,
                            sequenceNumber: seq,
                            busEventID: busID,
                            valid: false,
                            offline: true
                        )
                        busEvents.append(busEvent)
                        samples.append(sample)
                        queueMessages.append(queueMsg)
                        lastSampleBySensor[sensor.id] = sample
                        updatedInThisWindow.insert(sensor.id)
                    } else {
                        let raw = currentRaw[sensor.id, default: sensor.baselineRaw]
                        let converted = sensor.convert(raw: raw)
                        let busEvent = IndustrialEdgeBusEvent(
                            id: busID,
                            timestampMS: t,
                            sensorID: sensor.id,
                            busLabel: sensor.busLabel,
                            ok: true,
                            rawPayload: raw,
                            errorDetail: nil
                        )
                        let sample = IndustrialEdgeSensorSample(
                            sensorID: sensor.id,
                            sequenceNumber: seq,
                            timestampMS: t,
                            rawValue: raw,
                            convertedValue: converted,
                            unit: sensor.unit,
                            valid: true,
                            offline: false,
                            busEventID: busID,
                            queueMessageID: queueID
                        )
                        let queueMsg = IndustrialEdgeQueueSampleMessage(
                            id: queueID,
                            enqueuedAtMS: t,
                            sensorID: sensor.id,
                            sequenceNumber: seq,
                            busEventID: busID,
                            valid: true,
                            offline: false
                        )
                        busEvents.append(busEvent)
                        samples.append(sample)
                        queueMessages.append(queueMsg)
                        lastSampleBySensor[sensor.id] = sample
                        lastValidCaptureTimeBySensor[sensor.id] = t
                        updatedInThisWindow.insert(sensor.id)
                    }
                }
            }

            // 3. 在对齐时间窗生成多速率对齐帧（未更新数据保留原始采集时间）
            if t % windowStepMS == 0 {
                var slots: [String: IndustrialEdgeAlignedSensorSlot] = [:]
                for sensor in sensors {
                    let latest = lastSampleBySensor[sensor.id]
                    let updated = latest != nil && (t - (latest?.timestampMS ?? 0)) < windowStepMS
                    let originalTime = latest?.offline == true
                        ? lastValidCaptureTimeBySensor[sensor.id]
                        : latest?.timestampMS
                    let age: Int? = originalTime.map { t - $0 }
                    let isStale = (age ?? Int.max) > sensor.maxAgeMS

                    slots[sensor.id] = IndustrialEdgeAlignedSensorSlot(
                        sensorID: sensor.id,
                        windowTimeMS: t,
                        originalCaptureTimeMS: originalTime,
                        updatedInWindow: updated || updatedInThisWindow.contains(sensor.id),
                        isStale: isStale,
                        ageMS: age,
                        sequenceNumber: latest?.sequenceNumber,
                        rawValue: latest?.rawValue,
                        convertedValue: latest?.convertedValue,
                        unit: sensor.unit,
                        valid: latest?.valid ?? false,
                        offline: latest?.offline ?? false,
                        busEventID: latest?.busEventID,
                        queueMessageID: latest?.queueMessageID
                    )
                }
                alignedFrames.append(IndustrialEdgeAlignedFrame(windowTimeMS: t, slots: slots))
            }

            t += tickStep
        }

        let diagnostics = IndustrialEdgeMultiSensorMonitor.analyze(
            sensors: sensors,
            durationMS: durationMS,
            busEvents: busEvents,
            samples: samples,
            queueMessages: queueMessages,
            alignedFrames: alignedFrames
        )

        return IndustrialEdgeMultiSensorReport(
            scenarioName: scenario.name,
            durationMS: durationMS,
            windowStepMS: windowStepMS,
            sensors: sensors,
            busEvents: busEvents,
            samples: samples,
            queueMessages: queueMessages,
            alignedFrames: alignedFrames,
            diagnostics: diagnostics
        )
    }
}

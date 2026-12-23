import XCTest
@testable import LabCore

final class IndustrialEdgeMultiSensorTests: XCTestCase {
    func testNominalMultiRateAlignmentAndCorrelation() {
        let report = IndustrialEdgeMultiSensorScenarioRunner.run(scenario: .nominal, durationMS: 500)
        XCTAssertTrue(report.isHealthy, "标称工况不应产生诊断告警: \(report.diagnostics)")
        XCTAssertEqual(report.samples.count, report.busEvents.count)
        XCTAssertEqual(report.samples.count, report.queueMessages.count)

        guard let frameAt20 = report.alignedFrames.first(where: { $0.windowTimeMS == 20 }),
              let tmpSlot = frameAt20.slots["tmp102"] else {
            return XCTFail("缺少 t=20ms 的对齐帧或 tmp102 槽位")
        }
        XCTAssertEqual(tmpSlot.originalCaptureTimeMS, 0)
        XCTAssertFalse(tmpSlot.updatedInWindow)
        XCTAssertFalse(tmpSlot.isStale)
        XCTAssertEqual(tmpSlot.ageMS, 20)
    }

    func testTemperatureStepAtFixedVirtualTime() {
        let report = IndustrialEdgeMultiSensorScenarioRunner.run(
            scenario: .temperatureStep(atMS: 180, newRaw: 800),
            durationMS: 400
        )
        XCTAssertTrue(report.isHealthy)
        let before = report.samples(for: "tmp102").first { $0.timestampMS == 150 }
        let after = report.samples(for: "tmp102").first { $0.timestampMS == 200 }
        XCTAssertEqual(before?.rawValue, 400)
        XCTAssertEqual(before?.convertedValue, 25.0)
        XCTAssertEqual(after?.rawValue, 800)
        XCTAssertEqual(after?.convertedValue, 50.0)
    }

    func testVibrationChangeAtFixedVirtualTime() {
        let report = IndustrialEdgeMultiSensorScenarioRunner.run(
            scenario: .vibrationChange(atMS: 100, newRaw: 100),
            durationMS: 300
        )
        XCTAssertTrue(report.isHealthy)
        let before = report.samples(for: "adxl345").first { $0.timestampMS == 80 }
        let after = report.samples(for: "adxl345").first { $0.timestampMS == 100 }
        XCTAssertEqual(before?.rawValue, 10)
        XCTAssertEqual(after?.rawValue, 100)
        XCTAssertEqual(after?.convertedValue, 390.0)
    }

    func testSingleDeviceOfflineAndRecoveryWithoutZeroLeak() {
        let report = IndustrialEdgeMultiSensorScenarioRunner.run(
            scenario: .singleDeviceOfflineAndRecover(sensorID: "tmp102", offlineFromMS: 100, recoverAtMS: 300),
            durationMS: 500
        )
        XCTAssertFalse(report.isHealthy)
        XCTAssertTrue(report.diagnostics(of: .faultZeroValueLeak).isEmpty)
        XCTAssertTrue(report.diagnostics(of: .missingSamples).isEmpty)
        XCTAssertTrue(report.diagnostics(of: .periodDrift).isEmpty)
        XCTAssertFalse(report.diagnostics(of: .deviceOffline).isEmpty)
        XCTAssertFalse(report.diagnostics(of: .staleData).isEmpty)

        let offlineSamples = report.samples(for: "tmp102").filter { $0.timestampMS >= 100 && $0.timestampMS < 300 }
        XCTAssertFalse(offlineSamples.isEmpty)
        for sample in offlineSamples {
            XCTAssertFalse(sample.valid)
            XCTAssertTrue(sample.offline)
            XCTAssertNil(sample.rawValue)
            XCTAssertNil(sample.convertedValue)
        }

        let recovered = report.samples(for: "tmp102").first { $0.timestampMS == 300 }
        XCTAssertEqual(recovered?.valid, true)
        XCTAssertEqual(recovered?.offline, false)
        XCTAssertEqual(recovered?.rawValue, 400)

        for sid in ["adxl345", "ina219", "voltage_divider"] {
            let other = report.samples(for: sid)
            XCTAssertFalse(other.isEmpty)
            XCTAssertTrue(other.allSatisfy { $0.valid && !$0.offline && $0.rawValue != nil })
        }
    }

    func testMonitorCatchesFaultZeroValueLeak() {
        let spec = IndustrialEdgeSensorSpec.defaultSensors[0]
        let leaked = IndustrialEdgeSensorSample(
            sensorID: spec.id,
            sequenceNumber: 1,
            timestampMS: 0,
            rawValue: 0,
            convertedValue: 0.0,
            unit: spec.unit,
            valid: false,
            offline: true,
            busEventID: "bus-1",
            queueMessageID: "q-1"
        )
        let diags = IndustrialEdgeMultiSensorMonitor.analyze(
            sensors: [spec],
            durationMS: 0,
            busEvents: [IndustrialEdgeBusEvent(id: "bus-1", timestampMS: 0, sensorID: spec.id, busLabel: spec.busLabel, ok: false, rawPayload: nil)],
            samples: [leaked],
            queueMessages: [IndustrialEdgeQueueSampleMessage(id: "q-1", enqueuedAtMS: 0, sensorID: spec.id, sequenceNumber: 1, busEventID: "bus-1", valid: false, offline: true)],
            alignedFrames: []
        )
        XCTAssertTrue(diags.contains { $0.kind == .faultZeroValueLeak && $0.sensorID == spec.id })
    }
}

import XCTest
@testable import LabCore

final class IndustrialEdgeParallelCommsTests: XCTestCase {
    func testBothHealthyCrossChannelReconciliationAndFramingDistinction() {
        let report = IndustrialEdgeParallelCommsRunner.run(scenario: .bothHealthy)
        XCTAssertTrue(report.isFullyHealthy)
        XCTAssertEqual(report.schema.fields.count, 5)
        XCTAssertEqual(report.rows.count, 4)

        guard let rtu = report.rs485RTUFrames.first, let tcp = report.legacyPLCTCPFrames.first else {
            return XCTFail("缺少 RTU 或 TCP 帧")
        }
        XCTAssertEqual(rtu.encapsulation, .modbusRTU)
        XCTAssertTrue(rtu.isCRC16Valid)
        XCTAssertEqual(rtu.rawBytes.count, 17) // 1B addr + 1B fc + 1B len + 12B data + 2B CRC16

        XCTAssertEqual(tcp.encapsulation, .modbusTCP)
        XCTAssertTrue(tcp.isMBAPValid)
        XCTAssertEqual(tcp.rawBytes.count, 17) // 7B MBAP + 1B fc + 1B len + 8B data (无尾部 CRC16)
    }

    func testCANDisconnectIsolatesFaultWhileRS485StaysHealthy() {
        let report = IndustrialEdgeParallelCommsRunner.run(scenario: .canDisconnected)
        XCTAssertFalse(report.isFullyHealthy)
        XCTAssertTrue(report.faults.contains { $0.source == .canBusDisconnected })
        XCTAssertTrue(report.rows.allSatisfy { !$0.canMatched && $0.rs485RTUMatched && $0.legacyPLCTCPMatched })
    }

    func testRS485DisconnectIsolatesFaultWhileCANStaysHealthy() {
        let report = IndustrialEdgeParallelCommsRunner.run(scenario: .rs485Disconnected)
        XCTAssertFalse(report.isFullyHealthy)
        XCTAssertTrue(report.faults.contains { $0.source == .rs485BusDisconnected })
        XCTAssertTrue(report.rows.allSatisfy { $0.canMatched && !$0.rs485RTUMatched && $0.legacyPLCTCPMatched })
    }
}

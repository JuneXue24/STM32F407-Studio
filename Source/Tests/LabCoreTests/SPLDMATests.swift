import XCTest
@testable import LabCore

final class SPLDMATests: XCTestCase {
    func testKeilTXOnly() throws {
        let rx = try SerialDMAState(uart: 1, report: "2 0 0 0 0 0 0 8252 128 0 0 0 0 0 - 0 -")
        XCTAssertTrue(rx.unconfigured)
        XCTAssertTrue(rx.warnings.isEmpty)
        let tx = try SerialTransmit(uart: 1, report: "134349888 0 1073811460 536872776 8252 128 48 done 7 7 536872776 134349889 48656C6C6F2100")
        XCTAssertFalse(tx.unconfigured)
        XCTAssertEqual(tx.channel,4)
        XCTAssertEqual(tx.priority,2)
        XCTAssertEqual(tx.bytes,Data("Hello!\0".utf8))
        XCTAssertTrue(tx.issues.isEmpty)
    }

    func testPartialSetupIsNotAnUnusedStream() throws {
        let unused = try SerialTransmit(uart: 2, report: "0 0 0 0 0 0 0 none 0 0 0 0 -")
        XCTAssertTrue(unused.unconfigured && unused.issues.isEmpty)
        let rx = try SerialDMAState(uart: 1, report: "5 0 0 0 0 0 0 8252 64 0 0 0 0 0 - 0 -")
        XCTAssertFalse(rx.unconfigured)
        XCTAssertFalse(rx.warnings.isEmpty)
        let tx = try SerialTransmit(uart: 1, report: "1088 7 1073811460 536872776 8252 0 8 error 7 0 536872776 1089 -")
        XCTAssertFalse(tx.unconfigured)
        XCTAssertTrue(tx.issues.contains { $0.contains("CH0") })
        XCTAssertNil(tx.compatibilityIssue)
    }

    func testModelLimitsAndInconsistentProgress() throws {
        let unsupported = try SerialTransmit(uart: 1, report: "134350144 7 1073811460 536872776 8252 128 8 error 7 0 536872776 134350145 -")
        XCTAssertTrue(unsupported.compatibilityIssue?.contains("兼容性限制") == true)
        let conflict = try SerialTransmit(uart: 1, report: "134349889 6 1073811460 536872776 8252 128 0 active 7 0 536872776 134349889 -")
        XCTAssertTrue(conflict.compatibilityIssue?.contains("不一致") == true)
    }
}

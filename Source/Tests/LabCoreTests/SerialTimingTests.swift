import XCTest
@testable import LabCore

final class SerialTimingTests: XCTestCase {
    func testRatesAndPayload() throws {
        let slow = try SerialTiming("8750 8212 0 9600")
        let fast = try SerialTiming("364 8212 0 115384")
        XCTAssertEqual(slow.divider, 8750)
        XCTAssertEqual(slow.format, "8N1")
        XCTAssertEqual(SerialAdvance(byteCount: 20, settings: slow).milliseconds, 30)
        XCTAssertEqual(SerialAdvance(byteCount: 20, settings: fast).milliseconds, 10)
        XCTAssertEqual(SerialAdvance(byteCount: 255, settings: slow).milliseconds, 270)
        XCTAssertEqual(SerialAdvance(byteCount: 255, settings: fast).milliseconds, 30)
        let bytes = try LineEnding.crlf.encode("中文中文", hexMode: false, codec: .utf8)
        XCTAssertEqual(bytes.count, 14)
        XCTAssertEqual(SerialAdvance(byteCount: bytes.count, settings: slow).milliseconds, 20)
    }

    func testFramingAndCeiling() throws {
        for (control, stops, label, halfBits) in [(0,0,"8N1",20), (1024,4096,"7E0.5",19),
            (5632,8192,"8O2",24), (4096,12288,"9N1.5",23)] {
            let line = try SerialTiming("8750 \(control) \(stops) 9600")
            XCTAssertEqual(line.format, label)
            XCTAssertEqual(line.halfBitsPerCharacter, halfBits)
            for n in [1, 7, 20, 255, 256, 4096] {
                let plan = SerialAdvance(byteCount: n, settings: line)
                XCTAssertFalse(plan.capped)
                XCTAssertEqual(plan.milliseconds % 10, 0)
                XCTAssertGreaterThanOrEqual((plan.milliseconds - 1) * 9600, (n + 1) * halfBits * 500)
                XCTAssertLessThan((plan.milliseconds - 11) * 9600, (n + 1) * halfBits * 500)
            }
        }
    }

    func testUnavailableRateAndMaximumAdvance() throws {
        for report in ["0 0 0 0", "1 0 0 115200", "8750 0 0 0"] {
            let timing = try SerialTiming(report)
            let plan = SerialAdvance(byteCount: 255, settings: timing)
            XCTAssertTrue(plan.fallback)
            XCTAssertEqual(plan.estimatedBaud, 115200)
            XCTAssertEqual(plan.milliseconds, 30)
        }
        let capped = SerialAdvance(byteCount: Int.max, settings: try SerialTiming("65535 0 0 640"))
        XCTAssertTrue(capped.capped)
        XCTAssertEqual(capped.milliseconds, 10_000)
        for invalid in ["0 0 0", "10 0 0 0 0", "-1 0 0 100", "65536 0 0 9600", "1 1 1 -1"] {
            XCTAssertThrowsError(try SerialTiming(invalid))
        }
    }
}

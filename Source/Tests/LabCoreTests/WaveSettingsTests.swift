import XCTest
@testable import LabCore

final class WaveSettingsTests: XCTestCase {
    func testLimits() {
        var wave = WaveSettings()
        for shape in WaveSettings.Shape.allCases {
            wave.shape = shape
            wave.low = 0
            wave.high = 3300
            XCTAssertTrue(wave.valid)
            wave.low = 3300
            XCTAssertEqual(wave.valid, shape == .dc)
            wave.low = -1
            XCTAssertFalse(wave.valid)
            wave.low = 3301
            XCTAssertFalse(wave.valid)
        }
    }

    func testClockDivisors() {
        var wave = WaveSettings()
        for hz in WaveSettings.rates {
            wave.hz = hz
            XCTAssertTrue(wave.valid)
            XCTAssertEqual(3_200_000 % (32 * hz), 0)
        }
        for hz in [0, -1, 3, 1001] {
            wave.hz = hz
            XCTAssertFalse(wave.valid)
        }
    }
}

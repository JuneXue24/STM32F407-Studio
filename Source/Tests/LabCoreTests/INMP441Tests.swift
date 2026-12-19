import XCTest
@testable import LabCore

final class INMP441Tests: XCTestCase {
    func testAcousticSensitivityAndAOP() {
        // 94 dB SPL -> -26 dBFS nominal sensitivity
        XCTAssertEqual(INMP441AcousticModel.splToDbfs(splDb: 94.0), -26.0, accuracy: 0.01)
        // 120 dB SPL -> 0 dBFS (AOP)
        XCTAssertEqual(INMP441AcousticModel.splToDbfs(splDb: 120.0), 0.0, accuracy: 0.01)
        XCTAssertFalse(INMP441AcousticModel.isOverloaded(splDb: 94.0))
        XCTAssertTrue(INMP441AcousticModel.isOverloaded(splDb: 122.0))
        XCTAssertTrue(INMP441AcousticModel.isOverloaded(splDb: 105.0, digitalGainDb: 18.0))
        // Inverse mapping
        XCTAssertEqual(INMP441AcousticModel.dbfsToSpl(dbfs: -26.0), 94.0, accuracy: 0.01)
    }

    func test24BitI2SSlotPackingAndPCM16() {
        let pos: Int32 = 0x123456
        let packedPos = INMP441AcousticModel.pack24BitI2SWord(pos)
        XCTAssertEqual(packedPos, 0x12345600)
        XCTAssertEqual(INMP441AcousticModel.unpack24BitI2SWord(packedPos), pos)

        let neg: Int32 = -42000
        let packedNeg = INMP441AcousticModel.pack24BitI2SWord(neg)
        XCTAssertEqual(INMP441AcousticModel.unpack24BitI2SWord(packedNeg), neg)
        XCTAssertEqual(INMP441AcousticModel.toPCM16(0x7FFF00), 32767)
    }

    func testSynthesizeAndMetrics() {
        let samples = INMP441AcousticModel.synthesize24Bit(
            source: .sine,
            splDb: 94.0,
            frequencyHz: 1000,
            sampleRateHz: 16000,
            frames: 320,
            noiseFloorEnabled: false
        )
        XCTAssertEqual(samples.count, 320)
        let m = INMP441AcousticModel.computeMetrics(samples)
        XCTAssertEqual(m.dbfs, -26.0, accuracy: 0.5)
        XCTAssertEqual(m.estimatedSplDb, 94.0, accuracy: 0.6)
        XCTAssertFalse(m.clipped)

        let loud = INMP441AcousticModel.synthesize24Bit(
            source: .sine,
            splDb: 124.0,
            frequencyHz: 1000,
            sampleRateHz: 16000,
            frames: 160,
            noiseFloorEnabled: false
        )
        XCTAssertTrue(INMP441AcousticModel.computeMetrics(loud).clipped)
    }

    func testConfigValidation() throws {
        let cfg = try INMP441Configuration().checked()
        XCTAssertEqual(cfg.micName, "INMP441-L")
        XCTAssertEqual(cfg.bus, .i2s3)
        XCTAssertEqual(cfg.channel, .left)

        XCTAssertThrowsError(try INMP441Configuration(splDb: 130.0).checked())
        XCTAssertThrowsError(try INMP441Configuration(frequencyHz: 20).checked())
        XCTAssertThrowsError(try INMP441Configuration(digitalGainDb: 30.0).checked())
    }

    func testWiringStereoDualMicAndConflicts() throws {
        let i2s = ModuleSpec.template(.i2sController)
        let micL = ModuleSpec.template(.inmp441)
        // Requires parent I2S controller
        XCTAssertThrowsError(try WiringValidator.validate([micL]))

        // Mono mic + I2S succeeds
        XCTAssertEqual(try WiringValidator.validate([i2s, micL]).count, 2)

        // Stereo dual mic (L + R) on same I2S3 bus succeeds
        var micR = ModuleSpec.template(.inmp441)
        micR.name = "INMP441 右声道"
        micR.inmp441?.micName = "INMP441-R"
        micR.inmp441?.channel = .right
        XCTAssertEqual(try WiringValidator.validate([i2s, micL, micR]).count, 3)

        // Duplicate Left channel on same bus fails
        var micLDup = ModuleSpec.template(.inmp441)
        micLDup.name = "INMP441 左声道副本"
        XCTAssertThrowsError(try WiringValidator.validate([i2s, micL, micLDup]))

        // JSON round-trip
        let data = try JSONEncoder().encode(micR)
        let decoded = try JSONDecoder().decode(ModuleSpec.self, from: data)
        XCTAssertEqual(decoded.inmp441, micR.inmp441)
    }

    func testSnapshotParsing() throws {
        let raw = "INMP441-L,3,left,sine,940,1000,2500,0,1,1,0,1,16000,256,0,593100,419430,-260,940,090C4000|0;1638;2317;-1638|1,LINK,0,I2S3_LEFT;2,CAPTURE,256,-26.0dBFS"
        let snap = try INMP441Snapshot.parse(raw)
        XCTAssertEqual(snap.micName, "INMP441-L")
        XCTAssertEqual(snap.bus, .i2s3)
        XCTAssertEqual(snap.channel, .left)
        XCTAssertEqual(snap.splDb, 94.0, accuracy: 0.01)
        XCTAssertEqual(snap.dbfs, -26.0, accuracy: 0.01)
        XCTAssertEqual(snap.capturedFrames, 256)
        XCTAssertTrue(snap.linkedToI2S)
        XCTAssertEqual(snap.previewSamples.count, 4)
        XCTAssertEqual(snap.events.count, 2)
        XCTAssertThrowsError(try INMP441Snapshot.parse("BAD"))
    }
}

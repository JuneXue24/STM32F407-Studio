import XCTest
@testable import LabCore

final class WM8978Tests: XCTestCase {
    func testI2C9BitRegisterEncodingAndDecoding() {
        // R52 (0x34) = 0x139 (HPVU=1, 0 dB = 57 = 0x39)
        let encoded = WM8978RegisterCodec.encodeI2CWrite(register: 52, value: 0x139)
        XCTAssertEqual(encoded, Data([0x69, 0x39]))
        let decoded = WM8978RegisterCodec.decodeI2CWrite(encoded)
        XCTAssertEqual(decoded?.register, 52)
        XCTAssertEqual(decoded?.value, 0x139)

        // R4: Philips I2S (FMT=2) + 24-bit (WL=2) => (2 << 5) | (2 << 3) = 0x50
        XCTAssertEqual(WM8978RegisterCodec.encodeR4(format: .philips, wordLength: .bits24), 0x0050)
        XCTAssertEqual(WM8978RegisterCodec.outputVolumeDb(step: 57), 0)
        XCTAssertEqual(WM8978RegisterCodec.outputVolumeDb(step: 63), 6)
        XCTAssertEqual(WM8978RegisterCodec.outputVolumeDb(step: 0), -57)
        XCTAssertEqual(WM8978RegisterCodec.micGainDb(step: 16), 0.0, accuracy: 0.001)
        XCTAssertEqual(WM8978RegisterCodec.eqRegField(db: 12), 0)
        XCTAssertEqual(WM8978RegisterCodec.eqRegField(db: 0), 12)
        XCTAssertEqual(WM8978RegisterCodec.eqRegField(db: -12), 24)
        XCTAssertEqual(WM8978RegisterCodec.eqDbFromRegField(6), 6)
    }

    func testConfigValidation() throws {
        let cfg = try WM8978Configuration().checked()
        XCTAssertEqual(cfg.i2cAddress, 0x1A)
        XCTAssertEqual(cfg.bus, .i2s3)

        XCTAssertThrowsError(try WM8978Configuration(i2cAddress: 0x1B).checked())
        XCTAssertThrowsError(try WM8978Configuration(headphoneVolume: 64).checked())
        XCTAssertThrowsError(try WM8978Configuration(speakerVolume: -1).checked())
        XCTAssertThrowsError(try WM8978Configuration(micGain: 70).checked())
        XCTAssertThrowsError(try WM8978Configuration(eqBandDb: [0, 0, 15, 0, 0]).checked())
        XCTAssertThrowsError(try WM8978Configuration(threeDDepth: 16).checked())
    }

    func testWiringDependenciesAndI2C2Coexistence() throws {
        let i2s = ModuleSpec.template(.i2sController)
        let codec = ModuleSpec.template(.wm8978)
        // Requires parent I2S controller
        XCTAssertThrowsError(try WiringValidator.validate([codec]))

        // Coexists with I2S + TMP102 (0x48) on shared I2C2 (PB10/PB11)
        let tmp = ModuleSpec.template(.tmp102)
        XCTAssertEqual(try WiringValidator.validate([i2s, codec, tmp]).count, 3)

        // Duplicate WM8978 rejected (fixed 0x1A address)
        var dup = ModuleSpec.template(.wm8978)
        dup.name = "WM8978 副本"
        XCTAssertThrowsError(try WiringValidator.validate([i2s, codec, dup]))

        // JSON round-trip
        let data = try JSONEncoder().encode(codec)
        let decoded = try JSONDecoder().decode(ModuleSpec.self, from: data)
        XCTAssertEqual(decoded.wm8978, codec.wm8978)
    }

    func testSnapshotParsing() throws {
        let raw = "WM8978-Codec,3,26,1,48000,1,1,1,1,48,42,35,mic,0,0,4,2/1/0/-1/2,12,512,256,18000,18000,9500,9500|R1=01B;R4=010;R52=130;R54=12A|1,I2C_WR,R52=0x130;2,DAC_PLAY,256f_PK=18000/18000"
        let snap = try WM8978Snapshot.parse(raw)
        XCTAssertEqual(snap.codecName, "WM8978-Codec")
        XCTAssertEqual(snap.bus, .i2s3)
        XCTAssertEqual(snap.i2cAddress, 0x1A)
        XCTAssertTrue(snap.linkedToI2S)
        XCTAssertEqual(snap.headphoneVolume, 48)
        XCTAssertEqual(snap.speakerVolume, 42)
        XCTAssertEqual(snap.eqBandDb, [2, 1, 0, -1, 2])
        XCTAssertEqual(snap.i2cWrites, 12)
        XCTAssertEqual(snap.playedFrames, 512)
        XCTAssertEqual(snap.recordedFrames, 256)
        XCTAssertEqual(snap.keyRegisters[52], 0x130)
        XCTAssertEqual(snap.events.count, 2)
        XCTAssertEqual(WM8978RegisterCodec.filterEvents(snap.events, eventType: "I2C_WR").count, 1)
        XCTAssertThrowsError(try WM8978Snapshot.parse("BAD"))
    }
}

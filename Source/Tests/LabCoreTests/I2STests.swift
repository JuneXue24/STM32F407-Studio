import XCTest
@testable import LabCore

final class I2STests: XCTestCase {
    func testConfigurationValidation() throws {
        let cfg = try I2SConfiguration().checked()
        XCTAssertEqual(cfg.bus, .i2s3)
        XCTAssertEqual(cfg.wsPin, "PA15")
        XCTAssertEqual(cfg.dmaBufferBytes, 1024)

        var dupPin = I2SConfiguration()
        dupPin.ckPin = "PA15"
        XCTAssertThrowsError(try dupPin.checked())

        var oddFrames = I2SConfiguration()
        oddFrames.dmaBufferFrames = 127
        XCTAssertThrowsError(try oddFrames.checked())

        var badAddr = I2SConfiguration()
        badAddr.dmaBufferAddress = 0x20004002
        XCTAssertThrowsError(try badAddr.checked())

        var outOfSram = I2SConfiguration()
        outOfSram.dmaBufferAddress = 0x2001FE00
        outOfSram.dmaBufferFrames = 256 // 1024 B exceeds 0x20020000
        XCTAssertThrowsError(try outOfSram.checked())
    }

    func testPrescalerAndRegisterEncoding() {
        let p48 = I2SClockModel.computePrescaler(i2sClkHz: 86_000_000, sampleRateHz: 48000, channelBits: 16, mckEnabled: true)
        XCTAssertEqual(p48.i2sdiv, 3)
        XCTAssertTrue(p48.odd)
        XCTAssertEqual(p48.mclkHz, 12_288_000)
        XCTAssertEqual(p48.bclkHz, 1_536_000)
        XCTAssertEqual(p48.i2sprRegister, 0x0303)

        let cfgr = I2SClockModel.encodeI2SCFGR(mode: .masterTx, standard: .philips, dataFormat: .bits16, enabled: true)
        XCTAssertEqual(cfgr, 0x0E00)
    }

    func testPCM16ToneAndMetrics() {
        let pcm = I2SAudioCodec.generateStereoPCM16(tone: .sine, freqHz: 1000, sampleRateHz: 48000, frames: 480, amplitudePermille: 1000)
        XCTAssertEqual(pcm.count, 960)
        let bytes = I2SAudioCodec.encodeInterleavedLE(pcm)
        XCTAssertEqual(I2SAudioCodec.decodeInterleavedLE(bytes), pcm)
        let metrics = I2SAudioCodec.computeMetrics(interleavedStereo: pcm)
        XCTAssertGreaterThan(metrics.peakLeft, 32000)
        XCTAssertGreaterThan(metrics.dbfsLeft, -4.0)
        XCTAssertLessThan(metrics.dbfsLeft, -2.5)
    }

    func testSnapshotParsingAndEventFiltering() throws {
        let raw = "I2S3-Audio,3,master_tx,philips,16,48000,1,1,1,circular,20004000,256,1,0E00,0303,128,0,1,0,0,0,26214,26214,18536,18536|0:0;16384:16384;-16384:-16384|1,START,0,48000Hz;2,DMA_HT,128,0x20004000;3,UDR,0,TX_UNDERRUN"
        let snap = try I2SSnapshot.parse(raw)
        XCTAssertEqual(snap.bus, .i2s3)
        XCTAssertTrue(snap.streaming)
        XCTAssertEqual(snap.i2scfgr, 0x0E00)
        XCTAssertEqual(snap.dmaHalfCount, 1)
        XCTAssertEqual(snap.previewSamples.count, 3)
        XCTAssertEqual(snap.events.count, 3)

        let udr = I2SAudioCodec.filterEvents(snap.events, eventType: "UDR")
        XCTAssertEqual(udr.count, 1)
        XCTAssertEqual(udr[0].detail, "TX_UNDERRUN")
    }

    func testWiringValidationAndCoexistence() throws {
        let i2s3 = ModuleSpec.template(.i2sController)
        var i2s3Dup = ModuleSpec.template(.i2sController)
        i2s3Dup.name = "I2S3 副本"
        i2s3Dup.i2sController?.wsPin = "PA4"
        i2s3Dup.i2sController?.ckPin = "PB3"
        i2s3Dup.i2sController?.sdPin = "PB5"
        i2s3Dup.i2sController?.mckEnabled = false
        XCTAssertThrowsError(try WiringValidator.validate([i2s3, i2s3Dup]))

        let w5500 = ModuleSpec.template(.w5500)
        let validated = try WiringValidator.validate([i2s3, w5500])
        XCTAssertEqual(validated.count, 2)

        let roundTrip = try JSONDecoder().decode(ModuleSpec.self, from: try JSONEncoder().encode(i2s3))
        XCTAssertEqual(roundTrip.i2sController, i2s3.i2sController)
    }
}

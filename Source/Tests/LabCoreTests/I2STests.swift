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

    func testFirmwareDiagnosticsAndFFTAudit() throws {
        let diag = try I2SFirmwareDiagnostics.parse("I2SFW_12,8,0F00,030A,0061,0003,1,1,1,20004000,20004400,512,3,3,6,0,0,6,1")
        XCTAssertEqual(diag.mmioReads, 12)
        XCTAssertEqual(diag.mmioWrites, 8)
        XCTAssertTrue(diag.dmaDoubleBuffer)
        XCTAssertEqual(diag.dmaM0Address, 0x2000_4000)
        XCTAssertEqual(diag.dmaM1Address, 0x2000_4400)
        XCTAssertThrowsError(try I2SFirmwareDiagnostics.parse("BAD"))

        let words: [UInt32] = [
            I2SFFTClientTelemetry.expectedMagic, 3, 2, 2, 0,
            16_000, 256, 8, 0x136,
            0x0F00, 0x030A, 0x0061,
            3, 3, 6, 1,
            1000, 16, 4200, 3000, 1800,
            5200, 10, 7400, 15,
            0, 0, 2, 0,
            120, 0, 1
        ]
        let tel = try I2SFFTClientTelemetry.decode(words: words)
        XCTAssertTrue(tel.isReady)
        XCTAssertEqual(tel.dominantFreqHz, 1000)
        XCTAssertEqual(tel.secondaryFreqHz, 3000)

        let wmSnap = try WM8978Snapshot.parse("WM8978-Codec,3,26,1,16000,1,1,1,1,54,45,40,mic,0,0,0,0/0/0/0/0,8,0,0,0,0,0,0|R4=010;R52=136|1,I2C_WR,R52=0x136")
        let bars = Array(repeating: "-600", count: 64).joined(separator: ";")
        let specSnap = try SpectrumAnalyzerSnapshot.parse("SPEC_FFT-Spectrum-0,audio_i2s,3,1,256,hann,16000,1,2,10000,-60,120,420,15000,-500,-120,-400,10000,30000|\(bars)|\(bars)|10000:-60;30000:-120|1,FFT,f=1000.0Hz")

        let report = I2SDMAFFTAudit.evaluate(
            telemetry: tel,
            diagnostics: diag,
            wm8978: wmSnap,
            spectrum: specSnap,
            expectedPrimaryHz: 1000.0,
            expectedSecondaryHz: 3000.0,
            requireLeftDominant: true
        )
        XCTAssertTrue(report.passed)
        XCTAssertGreaterThan(report.channelSeparationRatio, 100.0)

        // 等幅双音允许仪器、固件的峰值排序相反，但缺失或错误的次峰仍应失败。
        func checkPeaks(_ peaks: String) throws -> Bool {
            let spectrum = try SpectrumAnalyzerSnapshot.parse("SPEC_FFT-Spectrum-0,audio_i2s,3,1,256,hann,16000,1,2,30000,-60,120,420,15000,-500,-120,-400,10000,30000|\(bars)|\(bars)|\(peaks)|1,FFT,f=3000.0Hz")
            return I2SDMAFFTAudit.evaluate(telemetry: tel, diagnostics: diag, wm8978: wmSnap,
                spectrum: spectrum, expectedPrimaryHz: 1000, expectedSecondaryHz: 3000, requireLeftDominant: true).passed
        }
        XCTAssertTrue(try checkPeaks("30000:-60;10000:-60"))
        XCTAssertFalse(try checkPeaks("30000:-60;15000:-60"))
        XCTAssertFalse(try checkPeaks("30000:-60"))
    }

    func testStoppedGuardDetectsAutonomousUpdates() throws {
        let beforeDiag = try I2SFirmwareDiagnostics.parse("I2SFW_12,10,0B00,030A,0000,0000,0,0,0,20004000,20004400,512,3,3,6,0,0,6,0")
        let mutatedDiag = try I2SFirmwareDiagnostics.parse("I2SFW_12,10,0B00,030A,0000,0000,0,0,0,20004000,20004400,512,4,3,7,0,0,7,0")
        let words: [UInt32] = [
            I2SFFTClientTelemetry.expectedMagic, 4, 3, 3, 0,
            16_000, 256, 8, 0x136,
            0x0B00, 0x030A, 0x0000,
            3, 3, 6, 1,
            1000, 16, 4200, 3000, 1800,
            5200, 10, 7400, 15,
            0, 0, 2, 10,
            120, 0, 0
        ]
        let tel = try I2SFFTClientTelemetry.decode(words: words)

        XCTAssertTrue(I2SDMAFFTAudit.verifyStoppedGuard(
            beforeTelemetry: tel, afterTelemetry: tel,
            beforeDiag: beforeDiag, afterDiag: beforeDiag
        ).isEmpty)

        let issues = I2SDMAFFTAudit.verifyStoppedGuard(
            beforeTelemetry: tel, afterTelemetry: tel,
            beforeDiag: beforeDiag, afterDiag: mutatedDiag
        )
        XCTAssertFalse(issues.isEmpty)
    }
}


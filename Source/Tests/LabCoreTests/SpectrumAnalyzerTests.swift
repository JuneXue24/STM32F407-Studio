import XCTest
@testable import LabCore

final class SpectrumAnalyzerTests: XCTestCase {
    func testConfigurationValidationAndBoundaries() throws {
        let valid = try SpectrumAnalyzerConfiguration().checked()
        XCTAssertEqual(valid.fftSize, .n512)
        XCTAssertEqual(valid.sampleRateHz, 48_000)

        var badRate = SpectrumAnalyzerConfiguration()
        badRate.sampleRateHz = 50
        XCTAssertThrowsError(try badRate.checked())

        var aboveNyquist = SpectrumAnalyzerConfiguration()
        aboveNyquist.sampleRateHz = 800
        aboveNyquist.primaryFreqHz = 500.0
        XCTAssertThrowsError(try aboveNyquist.checked())

        var badNoise = SpectrumAnalyzerConfiguration()
        badNoise.noiseFloorDb = -10.0
        XCTAssertThrowsError(try badNoise.checked())
    }

    func testAudioDualToneFFTAccuracyAndTHD() {
        let samples = SpectrumFFTProcessor.synthesizeTestSignal(
            sampleRateHz: 48_000,
            count: 1024,
            primaryFreqHz: 1500.0,
            secondaryFreqHz: 4500.0,
            harmonicRatioPermille: 200,
            noiseFloorDb: -100.0
        )
        let result = SpectrumFFTProcessor.analyze(
            samples: samples,
            sampleRateHz: 48_000,
            window: .hann,
            isVibration: false
        )
        XCTAssertEqual(result.fftSize, 1024)
        XCTAssertEqual(result.dominantFreqHz, 1500.0, accuracy: 25.0)
        XCTAssertGreaterThan(result.peakDb, -10.0)
        XCTAssertGreaterThan(result.thdPercent, 10.0)
        XCTAssertLessThan(result.thdPercent, 35.0)
        XCTAssertGreaterThan(result.snrDb, 30.0)
        XCTAssertGreaterThanOrEqual(result.topPeaks.count, 2)
    }

    func testVibrationSpectrumAnalysis() {
        let samples = SpectrumFFTProcessor.synthesizeTestSignal(
            sampleRateHz: 800,
            count: 512,
            primaryFreqHz: 50.0,
            secondaryFreqHz: 150.0,
            harmonicRatioPermille: 350,
            noiseFloorDb: -75.0
        )
        let result = SpectrumFFTProcessor.analyze(
            samples: samples,
            sampleRateHz: 800,
            window: .blackman,
            isVibration: true
        )
        XCTAssertEqual(result.dominantFreqHz, 50.0, accuracy: 2.0)
        XCTAssertGreaterThan(result.midBandDb, result.lowBandDb)
    }

    func testSnapshotParsingAndEventFiltering() throws {
        let bars = (0..<64).map { $0 == 8 ? "-35" : "-950" }.joined(separator: ";")
        let raw = "SPEC_FFT-Spectrum-0,audio_i2s,3,1,512,hann,48000,1,4,10000,-35,2480,582,14500,-720,-35,-420,10000,30000|\(bars)|\(bars)|10000:-35;30000:-160|1,CONFIG,audio_i2s_512pt;2,FFT,I2S3_1000.0Hz"
        let snap = try SpectrumAnalyzerSnapshot.parse(raw)
        XCTAssertEqual(snap.analyzerName, "FFT-Spectrum-0")
        XCTAssertTrue(snap.linkedToI2S)
        XCTAssertEqual(snap.fftSize, .n512)
        XCTAssertEqual(snap.analyzedFrames, 4)
        XCTAssertEqual(snap.dominantFreqHz, 1000.0, accuracy: 0.1)
        XCTAssertEqual(snap.peakDb, -3.5, accuracy: 0.1)
        XCTAssertEqual(snap.thdPercent, 24.8, accuracy: 0.1)
        XCTAssertEqual(snap.spectrumBarsDb.count, 64)
        XCTAssertEqual(snap.topPeaks.count, 2)
        XCTAssertEqual(SpectrumFFTProcessor.filterEvents(snap.events, typeFilter: "FFT").count, 1)
    }

    func testWiringUniquenessAndCoexistence() throws {
        let i2s = ModuleSpec.template(.i2sController)
        let mic = ModuleSpec.template(.inmp441)
        let spec = ModuleSpec.template(.spectrumAnalyzer)
        let validated = try WiringValidator.validate([i2s, mic, spec])
        XCTAssertEqual(validated.count, 3)

        var spec2 = ModuleSpec.template(.spectrumAnalyzer)
        spec2.name = "第二台频谱仪"
        XCTAssertThrowsError(try WiringValidator.validate([spec, spec2]))

        let data = try JSONEncoder().encode(ModuleFile(modules: [i2s, mic, spec]))
        let decoded = try JSONDecoder().decode(ModuleFile.self, from: data)
        XCTAssertEqual(decoded.modules.last?.kind, .spectrumAnalyzer)
    }
}

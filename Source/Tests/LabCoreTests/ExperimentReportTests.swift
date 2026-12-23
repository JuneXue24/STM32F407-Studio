import Foundation
import XCTest
@testable import LabCore

final class ExperimentReportTests: XCTestCase {
    private func makeFixtureFrame(overwritten: Int64 = 0, omitted: Int = 0) -> (TraceFrame, [TraceSource]) {
        let pa0 = TraceSource.gpio(Pin("PA0")!) // 1 kHz 50% PWM
        let pa1 = TraceSource.gpio(Pin("PA1")!) // Constant high (DC, no edges -> frequency not computable)
        var initial = Array(repeating: Int32.min, count: 264)
        initial[pa0.id] = 0
        initial[pa1.id] = 1

        var events: [TraceEvent] = []
        // 5 full cycles of 1 kHz (period = 1_000_000 ns, high = 500_000 ns)
        for cycle in 0..<5 {
            let base = Int64(cycle) * 1_000_000 + 100_000
            events.append(TraceEvent(time: base, source: pa0.id, value: 1))
            events.append(TraceEvent(time: base + 500_000, source: pa0.id, value: 0))
        }
        let frame = TraceFrame(
            state: .complete,
            start: 0,
            end: 6_000_000,
            trigger: 100_000,
            overwritten: overwritten,
            availableFrom: overwritten > 0 ? 500_000 : 0,
            omitted: omitted,
            initial: initial,
            events: events
        )
        return (frame, [pa0, pa1])
    }

    func testConsecutiveExportsDeterministicExceptMetadataAndReadOnly() throws {
        let (frame, sources) = makeFixtureFrame()
        let pa0 = sources[0]
        let pa1 = sources[1]
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("stm32-report-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        // Save original capture bundle to verify read-only export never mutates it
        let capURL = tempRoot.appendingPathComponent("source.stm32cap")
        _ = try CaptureBundleWriter.write(frame: frame, sources: sources, to: capURL)
        let capSHA256Before = try FatFsValidator.fileSHA256(url: capURL)
        let frameDigestBefore = CaptureBundleWriter.eventDigestSHA256(events: frame.events)

        let expectations = [
            MeasurementExpectation(
                id: "freq-pass",
                label: "PA0 PWM 频率",
                sourceID: pa0.id,
                sourceName: pa0.name,
                metric: .frequencyHz,
                minExpected: 950,
                maxExpected: 1050
            ),
            MeasurementExpectation(
                id: "duty-pass",
                label: "PA0 占空比",
                sourceID: pa0.id,
                sourceName: pa0.name,
                metric: .dutyCyclePercent,
                minExpected: 45,
                maxExpected: 55
            ),
            MeasurementExpectation(
                id: "dc-freq",
                label: "PA1 直流求频",
                sourceID: pa1.id,
                sourceName: pa1.name,
                metric: .frequencyHz,
                minExpected: 100,
                maxExpected: 2000
            )
        ]

        let firmware = ExperimentFirmwareSummary(
            firmwareName: "/Users/secretuser/Projects/demo/pwm-test.elf",
            sha256: "abc123def456",
            boardName: "STM32F407VET6",
            buildNote: "built from /Users/secretuser/Projects/demo/Makefile"
        )
        let trigger = ExperimentTriggerSummary(
            mode: "Single",
            source: "PA0",
            condition: "上升沿",
            preTriggerText: "20%",
            triggerTimeNS: frame.trigger
        )
        let fakePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

        let dir1 = tempRoot.appendingPathComponent("run1", isDirectory: true)
        let dir2 = tempRoot.appendingPathComponent("run2", isDirectory: true)
        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = Date(timeIntervalSince1970: 1_700_003_600)

        let res1 = try ExperimentReportExporter.exportSuite(
            title: "PWM 自动化测试报告",
            frame: frame,
            sources: sources,
            expectations: expectations,
            firmware: firmware,
            wiring: [ExperimentWiringItem(id: "w1", netName: "PWM_OUT", endpoints: ["PA0", "CH1"], note: "直连")],
            inputs: [ExperimentInputItem(id: "i1", name: "VDD", valueText: "3.3", unit: "V")],
            trigger: trigger,
            pngData: fakePNG,
            toDirectory: dir1,
            baseName: "pwm-report",
            generatedAt: t1
        )
        let res2 = try ExperimentReportExporter.exportSuite(
            title: "PWM 自动化测试报告",
            frame: frame,
            sources: sources,
            expectations: expectations,
            firmware: firmware,
            wiring: [ExperimentWiringItem(id: "w1", netName: "PWM_OUT", endpoints: ["PA0", "CH1"], note: "直连")],
            inputs: [ExperimentInputItem(id: "i1", name: "VDD", valueText: "3.3", unit: "V")],
            trigger: trigger,
            pngData: fakePNG,
            toDirectory: dir2,
            baseName: "pwm-report",
            generatedAt: t2
        )

        // 1. Timestamps differ, canonical body & Markdown without timestamp are byte-identical
        XCTAssertNotEqual(res1.report.metadata.generatedAtISO8601, res2.report.metadata.generatedAtISO8601)
        XCTAssertEqual(try res1.report.canonicalJSONData(), try res2.report.canonicalJSONData())
        XCTAssertEqual(
            res1.report.renderMarkdown(includeGeneratedTimestamp: false),
            res2.report.renderMarkdown(includeGeneratedTimestamp: false)
        )
        XCTAssertEqual(try Data(contentsOf: res1.csvURL!), try Data(contentsOf: res2.csvURL!))
        XCTAssertEqual(try Data(contentsOf: res1.vcdURL!), try Data(contentsOf: res2.vcdURL!))

        // 2. Private paths stripped by default
        let mdText = try String(contentsOf: res1.markdownURL, encoding: .utf8)
        let jsonText = try String(contentsOf: res1.jsonURL, encoding: .utf8)
        XCTAssertFalse(mdText.contains("/Users/secretuser"))
        XCTAssertFalse(jsonText.contains("/Users/secretuser"))
        XCTAssertTrue(mdText.contains("pwm-test.elf"))
        XCTAssertTrue(mdText.contains("pwm-report.csv"))
        XCTAssertTrue(mdText.contains("pwm-report.vcd"))
        XCTAssertTrue(mdText.contains("pwm-report.png"))

        // 3. Original capture untouched
        XCTAssertEqual(try FatFsValidator.fileSHA256(url: capURL), capSHA256Before)
        XCTAssertEqual(CaptureBundleWriter.eventDigestSHA256(events: frame.events), frameDigestBefore)
    }

    func testAllFourAnomalyCategoriesPresentedSeparately() throws {
        let (normalFrame, sources) = makeFixtureFrame()
        let (truncatedFrame, _) = makeFixtureFrame(overwritten: 42)
        let pa0 = sources[0]
        let pa1 = sources[1]
        let pa2 = TraceSource.gpio(Pin("PA2")!) // Missing from sources

        let firmware = ExperimentFirmwareSummary(firmwareName: "anomaly.elf", sha256: "deadbeef")
        let trigger = ExperimentTriggerSummary(mode: "Normal", source: "PA0", condition: "上升沿", preTriggerText: "50%")

        let reportNormal = ExperimentReportBuilder.build(
            title: "异常分类测试",
            frame: normalFrame,
            sources: sources,
            expectations: [
                MeasurementExpectation(id: "ok", label: "正常频率", sourceID: pa0.id, sourceName: pa0.name, metric: .frequencyHz, minExpected: 950, maxExpected: 1050),
                MeasurementExpectation(id: "oot", label: "超差频率", sourceID: pa0.id, sourceName: pa0.name, metric: .frequencyHz, minExpected: 2000, maxExpected: 3000),
                MeasurementExpectation(id: "nc", label: "直流求频", sourceID: pa1.id, sourceName: pa1.name, metric: .frequencyHz, minExpected: 100, maxExpected: 1000),
                MeasurementExpectation(id: "miss", label: "缺失通道", sourceID: pa2.id, sourceName: pa2.name, metric: .peakToPeakVolts, minExpected: 3.0, maxExpected: 3.6)
            ],
            firmware: firmware,
            trigger: trigger
        )

        XCTAssertEqual(reportNormal.body.statusCounts[MeasurementEvaluationStatus.pass.rawValue], 1)
        XCTAssertEqual(reportNormal.body.statusCounts[MeasurementEvaluationStatus.outOfTolerance.rawValue], 1)
        XCTAssertEqual(reportNormal.body.statusCounts[MeasurementEvaluationStatus.notComputable.rawValue], 1)
        XCTAssertEqual(reportNormal.body.statusCounts[MeasurementEvaluationStatus.missingChannel.rawValue], 1)
        let mdNormal = reportNormal.renderMarkdown()
        XCTAssertTrue(mdNormal.contains("### 缺少通道"))
        XCTAssertTrue(mdNormal.contains("### 超出容差"))
        XCTAssertTrue(mdNormal.contains("### 无法计算"))

        let reportTrunc = ExperimentReportBuilder.build(
            title: "信号截断测试",
            frame: truncatedFrame,
            sources: sources,
            expectations: [
                MeasurementExpectation(id: "trunc", label: "截断频率", sourceID: pa0.id, sourceName: pa0.name, metric: .frequencyHz, minExpected: 950, maxExpected: 1050)
            ],
            firmware: firmware,
            trigger: trigger
        )
        XCTAssertEqual(reportTrunc.body.statusCounts[MeasurementEvaluationStatus.signalTruncated.rawValue], 1)
        XCTAssertTrue(reportTrunc.renderMarkdown().contains("### 信号截断"))
    }
}

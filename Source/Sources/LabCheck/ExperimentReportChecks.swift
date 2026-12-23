import Foundation
import LabCore

/// 离线自检第 56 项（v0.41.3 · 自动测量和实验报告）：
/// 验证：
/// 1) 同一捕获连续导出（仅生成时间不同），规范化 JSON 与不含时间戳的 Markdown、CSV、VCD 均逐字节一致；
/// 2) 缺少通道、信号截断、超出容差、无法计算四类异常分别呈现，且包含固件摘要、接线、输入、触发、公式、期望区间、实测值与证据链接；
/// 3) 默认去除本机私有路径（/Users/...、C:\Users\...、/private/var/...）；
/// 4) 导出严格只读，不推进 MCU 且原捕获文件 SHA-256 与事件摘要完全不变。
func checkExperimentReport() throws {
    let pa0 = TraceSource.gpio(Pin("PA0")!)
    let pa1 = TraceSource.gpio(Pin("PA1")!)
    let pa2 = TraceSource.gpio(Pin("PA2")!)
    var initial = Array(repeating: Int32.min, count: 264)
    initial[pa0.id] = 0
    initial[pa1.id] = 1

    var events: [TraceEvent] = []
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
        overwritten: 0,
        availableFrom: 0,
        omitted: 0,
        initial: initial,
        events: events
    )
    let sources = [pa0, pa1]

    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("stm32-report-check-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    // 写入原捕获包，验证只读导出不修改原捕获
    let capURL = tempDir.appendingPathComponent("origin.stm32cap")
    _ = try CaptureBundleWriter.write(frame: frame, sources: sources, to: capURL)
    let capSHA256Before = try FatFsValidator.fileSHA256(url: capURL)
    let eventDigestBefore = CaptureBundleWriter.eventDigestSHA256(events: frame.events)

    let expectations: [MeasurementExpectation] = [
        MeasurementExpectation(id: "m-pass", label: "PA0 PWM 频率", sourceID: pa0.id, sourceName: pa0.name, metric: .frequencyHz, minExpected: 950, maxExpected: 1050),
        MeasurementExpectation(id: "m-oot", label: "PA0 超差校验", sourceID: pa0.id, sourceName: pa0.name, metric: .frequencyHz, minExpected: 2000, maxExpected: 3000),
        MeasurementExpectation(id: "m-nc", label: "PA1 直流求频", sourceID: pa1.id, sourceName: pa1.name, metric: .frequencyHz, minExpected: 100, maxExpected: 1000),
        MeasurementExpectation(id: "m-miss", label: "PA2 缺失通道", sourceID: pa2.id, sourceName: pa2.name, metric: .peakToPeakVolts, minExpected: 3.0, maxExpected: 3.6)
    ]
    let firmware = ExperimentFirmwareSummary(
        firmwareName: "/Users/dev/SecretRepo/build/motor-ctrl.elf",
        sha256: "0123456789abcdef0123456789abcdef",
        boardName: "STM32F407VET6",
        buildNote: #"C:\Users\dev\Work\project.ioc"#
    )
    let wiring = [
        ExperimentWiringItem(id: "w1", netName: "TIM2_CH1", endpoints: ["PA0", "Scope CH1"], note: "/private/var/tmp/wiring.txt")
    ]
    let inputs = [
        ExperimentInputItem(id: "in1", name: "母线电压", valueText: "24.0", unit: "V", note: "虚拟电源")
    ]
    let trigger = ExperimentTriggerSummary(
        mode: "Single",
        source: "PA0",
        condition: "上升沿",
        preTriggerText: "20%",
        triggerTimeNS: frame.trigger
    )
    let fakePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

    let out1 = tempDir.appendingPathComponent("export1", isDirectory: true)
    let out2 = tempDir.appendingPathComponent("export2", isDirectory: true)
    let res1 = try ExperimentReportExporter.exportSuite(
        title: "电机 PWM 自动测量报告",
        frame: frame,
        sources: sources,
        expectations: expectations,
        firmware: firmware,
        wiring: wiring,
        inputs: inputs,
        trigger: trigger,
        pngData: fakePNG,
        toDirectory: out1,
        baseName: "report",
        generatedAt: Date(timeIntervalSince1970: 1_700_000_000)
    )
    let res2 = try ExperimentReportExporter.exportSuite(
        title: "电机 PWM 自动测量报告",
        frame: frame,
        sources: sources,
        expectations: expectations,
        firmware: firmware,
        wiring: wiring,
        inputs: inputs,
        trigger: trigger,
        pngData: fakePNG,
        toDirectory: out2,
        baseName: "report",
        generatedAt: Date(timeIntervalSince1970: 1_700_007_200)
    )

    let json1 = try res1.report.canonicalJSONData()
    let json2 = try res2.report.canonicalJSONData()
    let csv1 = try Data(contentsOf: res1.csvURL!)
    let csv2 = try Data(contentsOf: res2.csvURL!)
    let vcd1 = try Data(contentsOf: res1.vcdURL!)
    let vcd2 = try Data(contentsOf: res2.vcdURL!)
    let deterministicOk = res1.report.metadata.generatedAtISO8601 != res2.report.metadata.generatedAtISO8601
        && json1 == json2
        && (res1.report.renderMarkdown(includeGeneratedTimestamp: false) == res2.report.renderMarkdown(includeGeneratedTimestamp: false))
        && csv1 == csv2
        && vcd1 == vcd2

    let md = try String(contentsOf: res1.markdownURL, encoding: .utf8)
    let json = try String(contentsOf: res1.jsonURL, encoding: .utf8)
    let sanitizeOk = !md.contains("/Users/dev")
        && !json.contains("/Users/dev")
        && !md.contains(#"C:\Users\dev"#)
        && !json.contains(#"C:\Users\dev"#)
        && !md.contains("/private/var/tmp")
        && md.contains("motor-ctrl.elf")
        && md.contains("report.csv")
        && md.contains("report.vcd")
        && md.contains("report.png")

    let sectionsOk = md.contains("## 1. 固件摘要")
        && md.contains("## 2. 接线")
        && md.contains("## 3. 输入")
        && md.contains("## 4. 触发条件")
        && md.contains("## 5. 自动测量与期望区间")
        && md.contains("## 6. 异常汇总")
        && md.contains("## 7. 证据链接")

    let categoriesOk = res1.report.body.statusCounts[MeasurementEvaluationStatus.pass.rawValue] == 1
        && res1.report.body.statusCounts[MeasurementEvaluationStatus.outOfTolerance.rawValue] == 1
        && res1.report.body.statusCounts[MeasurementEvaluationStatus.notComputable.rawValue] == 1
        && res1.report.body.statusCounts[MeasurementEvaluationStatus.missingChannel.rawValue] == 1
        && md.contains("### 缺少通道")
        && md.contains("### 超出容差")
        && md.contains("### 无法计算")

    let truncFrame = TraceFrame(
        state: .complete,
        start: 0,
        end: 6_000_000,
        trigger: 100_000,
        overwritten: 12,
        availableFrom: 500_000,
        omitted: 0,
        initial: initial,
        events: events
    )
    let truncReport = ExperimentReportBuilder.build(
        title: "截断捕获测试",
        frame: truncFrame,
        sources: sources,
        expectations: [expectations[0]],
        firmware: firmware,
        trigger: trigger
    )
    let truncatedOk = truncReport.body.statusCounts[MeasurementEvaluationStatus.signalTruncated.rawValue] == 1
        && truncReport.renderMarkdown().contains("### 信号截断")

    let capSHA256After = try FatFsValidator.fileSHA256(url: capURL)
    let readOnlyOk = (capSHA256After == capSHA256Before)
        && (CaptureBundleWriter.eventDigestSHA256(events: frame.events) == eventDigestBefore)

    try check(
        deterministicOk && sanitizeOk && sectionsOk && categoriesOk && truncatedOk && readOnlyOk,
        "自动测量与实验报告：同一捕获连续导出确定性一致、四类异常分呈、默认去本机私有路径及只读导出无副作用"
    )
}

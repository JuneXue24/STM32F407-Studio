import LabCore
import SwiftUI

/// Called only by the signed Mac app's optional, isolated UI check.
@MainActor
func checkSmartLockProbeHistory(_ bench: SmartLockBench, install: RenodeInstallation, group: String) async throws {
    func settle() async throws {
        for _ in 0..<300 {
            if !bench.busy { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw LabFailure("等待 F401 虚拟 CPU 超时")
    }

    func sample() async throws -> SmartLockRun {
        let submitted = bench.bootPlan
        let expected = (bench.boots.latest?.number ?? 0) + 1
        bench.run(install)
        try await settle()
        guard bench.boots.failure == nil, let latest = bench.boots.latest,
              latest.number == expected, latest.plan == submitted, !latest.hasIssue,
              let run = bench.result else { throw LabFailure("未取得本次自检的独立报告") }
        return run
    }

    if group == "mux" {
        for mode in SmartLockSignalProbe.allCases {
            bench.open(.signals(mode))
            try await settle()
            guard bench.probe == .signals(mode), bench.observeIO, bench.boots.latest == nil else {
                throw LabFailure("复用探针未正确切换")
            }
            let run = try await sample()
            try mode.validate(run)
            guard let io = run.internalIO else { throw LabFailure("缺少复用观测") }
            let grid = SmartLockMuxReadout(io: io).frame(width: 472, height: 410)
            let rows = String(decoding: io.muxCSV, as: UTF8.self).split(separator: "\n")
            guard ImageRenderer(content: grid).cgImage != nil, rows.count == io.mux.events.count + 2,
                  rows.last?.hasPrefix("summary,") == true else { throw LabFailure("复用窗口或导出记录异常") }
            if mode == .switching {
                guard let fields = bench.boots.latest?.fields[.output],
                      fields.contains(where: { $0.name == "PB4 复用匹配 (ns)" && $0.value == String(io.mux.pb4MatchedNS) }),
                      fields.contains(where: { $0.name == "PB3 匹配期间通道高 (ns)" && $0.value == String(io.mux.pb3HighNS) }),
                      rows.count == 7, rows[4].hasPrefix("change,4,3000000,"),
                      rows[5].hasPrefix("change,5,3000000,") else { throw LabFailure("同刻写入顺序错误") }
            }
            print("UI_CHECK F401 探针 mux · " + mode.rawValue)
        }
        return
    }

    let probe: SmartLockBench.Probe
    let section: SmartLockBootHistory.Section
    let scenarios: [String]
    switch group {
    case "finger":
        probe = .mg200
        section = .finger
        scenarios = ["normal", "absent", "stale", "checksum", "timeout"]
    case "reader":
        probe = .rc522
        section = .reader
        scenarios = ["card", "absent", "bcc", "timeout"]
    case "keys":
        probe = .keypad
        section = .keypad
        scenarios = ["sweep", "combo", "absent", "lesson"]
    default: throw LabFailure("未识别的原生自检组")
    }
    defer { bench.sequence = SmartLockInputSequence() }
    bench.open(probe)
    try await settle()
    guard bench.probe == probe, bench.boots.latest == nil else { throw LabFailure("加载输入探针失败") }
    for (index, scenario) in scenarios.enumerated() {
        let action: SmartLockInputSequence.Action
        switch probe {
        case .mg200: action = .finger(MG200Mode(rawValue: scenario) ?? .off)
        case .rc522: action = .card(RC522Mode(rawValue: scenario) ?? .off)
        case .keypad: action = .keys(KeypadMode(rawValue: scenario) ?? .off)
        default: throw LabFailure("输入探针类型错误")
        }
        bench.sequence.append(action, delay: 250)
        guard bench.sequence.current?.action == action, bench.prepareInputStep() else {
            throw LabFailure("时间轴输入未交给对应探针")
        }
        let run = try await sample()
        guard let row = run.samples.last, let latest = bench.boots.latest, latest.number == index + 1,
              latest.fields[section] != nil else { throw LabFailure("输入报告序号或观测组错误") }
        switch probe {
        case .mg200:
            guard run.mg200?.mode.rawValue == scenario else { throw LabFailure("指纹预设与报告不符") }
            try run.validateMG200()
        case .rc522:
            guard let report = run.rfid, report.mode.rawValue == scenario else { throw LabFailure("读卡预设与报告不符") }
            try report.validateProbe(row, warnings: run.warnings)
        case .keypad:
            guard let report = run.keypad, report.mode.rawValue == scenario else { throw LabFailure("键盘预设与报告不符") }
            try report.validateProbe(row, warnings: run.warnings)
        default: throw LabFailure("输入探针类型错误")
        }
        if index == 0 {
            bench.boots.pinLatest()
        } else {
            let reference = bench.boots.reference
            let diff = SmartLockBootHistory.differences(section, from: reference, to: latest)
            let grid = SmartLockComparisonGrid(reference: reference, current: latest, section: section, changesOnly: true)
            guard reference?.number == 1, bench.boots.previous?.number == index, diff.contains(where: \.changed),
                  ImageRenderer(content: grid.frame(width: 472, height: 320)).cgImage != nil else {
                throw LabFailure("跨冷启动固定基准或差异表异常")
            }
        }
        print("UI_CHECK F401 探针 " + group + " · " + scenario)
    }
    bench.boots.unpin()
    guard bench.boots.reference?.number == scenarios.count - 1 else { throw LabFailure("解除固定未回到上一份报告") }
    if group == "finger" || group == "reader" || group == "keys" {
        let keyboard = group == "keys"
        let cards = group == "reader"
        func start() {
            if keyboard { bench.startKeys(install, key: KeypadPractice.choices[12]) }
            else if cards { bench.startCards(install) }
            else { bench.startTouches(install) }
        }
        func prompt(_ index: Int) async throws -> SmartLockInputSession {
            for _ in 0..<300 {
                if let session = bench.lesson, bench.inputStep == index { return session }
                if !bench.busy { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            bench.lesson?.cancel()
            throw LabFailure("未到达分步练习步骤 " + String(index) + " · " + bench.message)
        }
        defer { bench.lesson?.cancel() }
        start()
        let first = try await prompt(0)
        let beforeCancel = bench.progress
        first.cancel()
        try await settle()
        let retained = keyboard ? bench.result?.keypad?.mode == .lesson
            : (cards ? bench.result?.rfid?.mode == .timeout : bench.result?.mg200?.mode == .timeout)
        guard bench.boots.latest?.number == scenarios.count, retained, bench.progress == beforeCancel,
              bench.boots.failure?.contains("取消") == true else { throw LabFailure("取消后未保留上次报告") }
        start()
        let times = keyboard ? KeypadPractice.times : (cards ? SmartLockRun.cardTimes : SmartLockRun.touchTimes)
        for i in times.indices {
            let session = try await prompt(i)
            guard session !== first, !session.submit(i + 1) else { throw LabFailure("手动输入接受了错误步骤") }
            bench.confirmInput(i, session: session)
            guard !session.submit(i) else { throw LabFailure("手动输入重复提交") }
        }
        try await settle()
        guard let run = bench.result, bench.boots.failure == nil,
              bench.boots.latest?.number == scenarios.count + 1 else { throw LabFailure(bench.message) }
        let category: PracticeOutcome = keyboard ? .keyboard : (cards ? .reader : .finger)
        guard bench.progress.observations[category] == run.samples.map(PracticeProgress.Observation.init),
              !run.samples.isEmpty else { throw LabFailure("分步练习 CPU 摘要与实际采样不一致") }
        print("UI_CHECK 分步采样摘要", category.title, run.samples.count)
        if keyboard {
            guard let keys = run.keypad, keys.practice?.mask == 0x801, let last = run.samples.last,
                  run.samples.map(\.milliseconds) == [10,40,80,160] else { throw LabFailure("分步按键缺少采样") }
            print("UI_CHECK 分步键盘", keys.summary, keys.heldReads ?? 0, run.samples.map(\.ram4), run.samples.map(\.ram18))
            try keys.validateProbe(last, warnings: run.warnings)
            let regular = try await sample()
            guard let normal = regular.keypad, normal.practice == nil, let row = regular.samples.last,
                  regular.samples.count == 1 else { throw LabFailure("未恢复逐键扫描") }
            try normal.validateProbe(row, warnings: regular.warnings)
            print("UI_CHECK 键盘按下、保持、松开与恢复自检")
            return
        }
        if cards {
            guard let card = run.rfid, card.guided, let last = run.samples.last,
                  run.samples.map(\.milliseconds) == [1, 6, 11, 16, 100] else { throw LabFailure("分步读卡缺少采样") }
            print("UI_CHECK MFRC522", card.details)
            try card.validateProbe(last, warnings: run.warnings)
            let regular = try await sample()
            guard let normal = regular.rfid, !normal.guided, let row = regular.samples.last,
                  regular.samples.count == 1 else { throw LabFailure("未能恢复普通读卡自检") }
            try normal.validateProbe(row, warnings: regular.warnings)
            print("UI_CHECK MFRC522 放卡、移卡、再放卡与恢复自检")
            return
        }
        guard run.manualTouches else { throw LabFailure("未按步骤采集") }
        print("UI_CHECK MG200 PC0 µs", run.mg200?.events.filter { $0.kind == .detect }.prefix(6).map(\.us) ?? [])
        print("UI_CHECK MG200 RXNE", run.samples.map(\.ram4))
        try run.validateMG200()
        print("UI_CHECK MG200 手动按放、错序拒绝与取消恢复")
    }
}

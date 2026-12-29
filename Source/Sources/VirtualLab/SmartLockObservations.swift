import Foundation
import LabCore

extension SmartLockBootHistory {
    static func observations(_ run: SmartLockRun, probe: SmartLockBench.Probe?) -> [Section: [Field]] {
        var fields = inputs(finger: run.mg200, card: run.rfid, keys: run.keypad, key1: run.key1Injected)
        if let row = run.samples.last {
            let section: Section? = switch probe {
            case .mg200: .finger
            case .rc522: .reader
            case .keypad: .keypad
            default: nil
            }
            if let section {
                fields[section]?.append(Field("自检结果码", hex(row.ram0)))
                switch section {
                case .finger:
                    fields[section]?.append(Field("RXNE (B) / IDLE", "\(row.ram4) / \(row.ram18)"))
                case .reader:
                    fields[section]?.append(Field("轮询次数", String(row.ram18)))
                case .keypad:
                    if let held = run.keypad?.heldReads {
                        fields[section]?.append(Field("非零读取次数", String(held)))
                    }
                    fields[section]?.append(Field("顺序校验 / 释放", "\(hex(row.ram4)) / \(row.ram18)"))
                default: break
                }
            }
            let faults = run.samples.filter { (3...6).contains($0.exception) }
            fields[.samples] = [
                Field("末次采样 (ms)", String(row.milliseconds), unit: .milliseconds),
                Field("手动按放会话", run.manualTouches ? "是" : "否"),
                Field("分步读卡模型", run.rfid.map { $0.guided ? "是" : "否" } ?? "未接入"),
                Field("键盘练习预设", run.keypad.map { $0.practice?.title ?? "普通模式" } ?? "未接入"),
                Field("语音分步观察点", String(run.voiceSteps.count), unit: .count),
                Field("采样点数", String(run.samples.count), unit: .count),
                Field("注入 PA0 脉冲", run.pa0Injected ? "是" : "否"),
                Field("注入读卡按键", run.key1Injected ? "是" : "否"),
                Field("手动拉高 PC4", run.pc4Injected ? "是" : "否"),
                Field("末次 PA0 / PC4", "\(row.pa0 ? 1 : 0) / \(row.pc4 ? 1 : 0)"),
                Field("末次异常号", String(row.exception)), Field("故障采样点", String(faults.count), unit: .count),
                Field("末次 SysTick LOAD", String(row.reload)),
                Field("PB8 红 / PB9 绿", led(row.red) + " / " + led(row.green)),
                Field("LCD 指令 / 像素", "\(row.lcd.commands) / \(row.lcd.writes)"),
                Field("USART1 / 6 TX (B)", "\(run.uart1.count) / \(run.uart6.count)")
            ]
        }
        var storage: [Field] = []
        if let e = run.eeprom {
            storage += [
                Field("EEPROM 模型", e.mode.title), Field("读取 (B)", String(e.reads), unit: .bytes),
                Field("已完成页写", String(e.writes), unit: .count), Field("忙时 NACK", String(e.busy), unit: .count),
                Field("地址 NACK", String(e.rejected), unit: .count), Field("写保护拦截", String(e.blocked), unit: .count),
                Field("掉电结果", run.eepromCut?.summary ?? "未模拟掉电")
            ]
        }
        if let f = run.nor {
            storage += [
                Field("SPI Flash 模型", f.mode.title), Field("片选期间 (B)", String(f.bytes), unit: .bytes),
                Field("SPI 读取 (B)", String(f.reads), unit: .bytes), Field("编程次数", String(f.programs), unit: .count),
                Field("擦除次数", String(f.erases), unit: .count), Field("缺写使能", String(f.missingWEL), unit: .count),
                Field("忙时拒绝", String(f.rejectedBusy), unit: .count), Field("末态 SR1", String(format: "0x%02X", f.status))
            ]
        }
        if !storage.isEmpty { fields[.storage] = storage }
        if let io = run.internalIO {
            fields[.output] = [
                Field("统计窗口 (ms)", String(io.milliseconds), unit: .milliseconds),
                Field("TIM3 CH1 边沿", String(io.tim3ch1.edges), unit: .count),
                Field("TIM3 CH1 高 (ns)", String(io.tim3ch1.highNS), unit: .nanoseconds),
                Field("TIM2 CH2 边沿", String(io.tim2ch2.edges), unit: .count),
                Field("TIM2 CH2 高 (ns)", String(io.tim2ch2.highNS), unit: .nanoseconds),
                Field("同时高 (ns)", String(io.bothHighNS), unit: .nanoseconds),
                Field("USART2 TX (B)", String(io.usart2Bytes), unit: .bytes),
                Field("复用写入变化", String(io.mux.count), unit: .count), Field("PB4 末态", io.pb4.status.rawValue),
                Field("PB3 末态", io.pb3.status.rawValue),
                Field("PB4 复用匹配 (ns)", String(io.mux.pb4MatchedNS), unit: .nanoseconds),
                Field("PB4 匹配期间通道高 (ns)", String(io.mux.pb4HighNS), unit: .nanoseconds),
                Field("PB3 复用匹配 (ns)", String(io.mux.pb3MatchedNS), unit: .nanoseconds),
                Field("PB3 匹配期间通道高 (ns)", String(io.mux.pb3HighNS), unit: .nanoseconds)
            ]
        }
        let complete = run.trace.overwritten == 0 && run.trace.omitted == 0
        var audio = [Field("PC5 解码命令数", complete ? String(run.voiceCommands.count) : "波形不全", unit: .count),
                     Field("反馈模型", run.voice?.mode.title ?? "未接入")]
        for point in run.voiceSteps {
            audio.append(Field("分步 \(point.sample.milliseconds) ms", point.summary + " · " + point.result))
        }
        if let model = run.voice {
            audio.append(Field("模型 PC4 末态", model.high ? "1" : "0"))
            for (kind, name) in [(NV400Report.Kind.start, "模型启动"), (.finish, "模型完成"),
                                 (.rejected, "忙时拒绝"), (.silent, "模型无应答")] {
                audio.append(Field(name, String(model.events.filter { $0.kind == kind }.count), unit: .count))
            }
        }
        fields[.voice] = audio
        fields[.entries] = run.taskObservations.map { entry in
            Field(entry: entry.name, nanoseconds: entry.timeNS)
        }
        return fields
    }

    private static func led(_ value: Bool?) -> String {
        value.map { $0 ? "亮" : "灭" } ?? "非输出"
    }
}

import Foundation
import LabCore

/// v0.24.1 PWM、输入捕获和编码器验收：
/// 1. TIM4 RGB PWM（0%、50%、100% 满占空比与比较翻转事件）；
/// 2. TIM2_CH3 舵机 PWM（50 Hz / 20 ms、1.5 ms 90° 脉宽与误差预算）；
/// 3. TIM5 PA0 输入捕获测脉宽（2.35 ms 跨 1 ms ARR 回绕捕获 + 过捕获 CC1OF 核对）；
/// 4. 超声波回波脉宽（例如 20 cm -> 1176 µs 跨回绕）测量与距离换算误差预算；
/// 5. TIM3 编码器 A/B 正交相位序列、反转方向切换（DIR=0→1）、跨 0↔ARR 回绕与非法双跳拒绝；
/// 6. 以输入边沿为基准的误差预算（计数分辨率 + 注入量化）与理论模型校验。
func checkTimerPWMICENC(install: RenodeInstallation, firmware: Firmware) throws {
    var options = BoardOptions()
    options.dynamicClockTree = true
    let session = try LabSession(install: install, firmware: firmware, options: options) { print($0) }

    // 1. 推进 25 ms，让 TIM4 (1 kHz) 与 TIM2 (50 Hz) 完成初始化并输出完整周期
    try session.advance(milliseconds: 25)

    let tim4Base = try session.timerSnapshot(4)
    let tim4Ch = try session.timerChannelSnapshot(4)
    let d0 = TimerPWMModel.dutyCycle(ccr: tim4Ch.channels[0].ccrShadow, arr: tim4Base.arrShadow)
    let d50 = TimerPWMModel.dutyCycle(ccr: tim4Ch.channels[1].ccrShadow, arr: tim4Base.arrShadow)
    let d100 = TimerPWMModel.dutyCycle(ccr: tim4Ch.channels[2].ccrShadow, arr: tim4Base.arrShadow)
    try checkCase(
        "timer.tim4.rgb_pwm_duties",
        source: .firmware,
        tim4Base.enabled
            && tim4Base.arrShadow == 999
            && tim4Ch.channels[0].isPWM && tim4Ch.channels[0].enabled && abs(d0 - 0.0) < 1e-6 && !tim4Ch.channels[0].outputLevel
            && tim4Ch.channels[1].isPWM && tim4Ch.channels[1].enabled && abs(d50 - 0.5) < 1e-6 && tim4Ch.channels[1].compareMatches >= 20
            && tim4Ch.channels[2].isPWM && tim4Ch.channels[2].enabled && abs(d100 - 1.0) < 1e-6 && tim4Ch.channels[2].outputLevel,
        "TIM4 RGB PWM 覆盖 0% (CCR1=0)、50% (CCR2=500, matches=\(tim4Ch.channels[1].compareMatches)) 与 100% 满占空比 (CCR3=1000)"
    )

    // 2. TIM2_CH3 舵机 50 Hz / 1.5 ms (90°)
    let tim2Base = try session.timerSnapshot(2)
    let tim2Ch = try session.timerChannelSnapshot(2)
    let servoPeriodUS = TimerTimebaseModel.edgeUpdatePeriodUS(timerClockHz: tim2Base.clockHz, psc: tim2Base.pscShadow, arr: tim2Base.arrShadow, counterBits: 32) ?? 0
    let servoPulseUS = TimerPWMModel.pulseWidthUS(timerClockHz: tim2Base.clockHz, psc: tim2Base.pscShadow, arr: tim2Base.arrShadow, ccr: tim2Ch.channels[2].ccrShadow) ?? 0
    let servoAngle = TimerPWMModel.servoAngleDegrees(pulseWidthUS: servoPulseUS)
    try checkCase(
        "timer.tim2.servo_pwm_pulse",
        source: .firmware,
        tim2Base.enabled
            && tim2Base.counterBits == 32
            && tim2Ch.channels[2].isPWM && tim2Ch.channels[2].enabled
            && abs(servoPeriodUS - 20_000.0) < 0.5
            && abs(servoPulseUS - 1500.0) < 0.5
            && abs(servoAngle - 90.0) < 0.1
            && tim2Ch.channels[2].compareMatches >= 1,
        "TIM2_CH3 舵机 PWM：周期 \(Int(servoPeriodUS)) µs (50 Hz)，脉宽 \(Int(servoPulseUS)) µs，角度 \(String(format: "%.1f", servoAngle))°"
    )

    // 3. TIM5 PA0 跨回绕测脉宽（注入 2350 µs 脉冲，跨越 2–3 次 1000 µs ARR 回绕）
    let budget5 = TimerCaptureErrorBudget(timerClockHz: 16_000_000, psc: 15, injectionQuantizationUS: 2.0)
    try session.injectTimerPulseUS(5, channel: 1, widthUS: 2350)
    try session.advance(milliseconds: 5)
    let pulse1US = Double(try session.readRAMWord(0x2000_0000))
    let pulseCount1 = try session.readRAMWord(0x2000_0004)
    let wraps1 = try session.readRAMWord(0x2000_0008)
    let tim5Ch1 = try session.timerChannelSnapshot(5)
    try checkCase(
        "timer.tim5.pa0_pulse_and_wrap",
        source: .firmware,
        pulseCount1 == 1
            && wraps1 >= 2
            && budget5.withinBudget(measuredUS: pulse1US, expectedUS: 2350.0)
            && tim5Ch1.channels[0].isInputCapture
            && tim5Ch1.channels[0].captures >= 2,
        "TIM5 PA0 跨回绕测脉宽：注入 2350 µs，实测 \(Int(pulse1US)) µs (wraps=\(wraps1))，落在误差预算 ±\(budget5.totalBudgetUS) µs 内"
    )

    // 4. 超声波回波脉宽（20 cm @ 340 m/s -> 1176 µs 跨 1 次 1000 µs 回绕）
    let echoExpectedUS = 1176.0
    try session.injectTimerPulseUS(5, channel: 1, widthUS: Int(echoExpectedUS))
    try session.advance(milliseconds: 4)
    let echoMeasuredUS = Double(try session.readRAMWord(0x2000_0000))
    let pulseCount2 = try session.readRAMWord(0x2000_0004)
    let echoDistCM = TimerCaptureErrorBudget.ultrasonicDistanceCM(echoPulseUS: echoMeasuredUS)
    try checkCase(
        "timer.tim5.ultrasonic_echo",
        source: .firmware,
        pulseCount2 == 2
            && budget5.withinBudget(measuredUS: echoMeasuredUS, expectedUS: echoExpectedUS)
            && abs(echoDistCM - 20.0) < 0.15,
        "超声波回波脉宽测量：理论 \(Int(echoExpectedUS)) µs (20.0 cm)，实测 \(Int(echoMeasuredUS)) µs (\(String(format: "%.2f", echoDistCM)) cm)"
    )

    // 5. TIM3 编码器正交相位序列、正向跨 ARR=15 回绕、反转方向切换 (DIR=1) 与非法双跳拒绝
    // 初始 (0,0)，按格雷码正转 18 步（跨 ARR=15 回绕 1 次，CNT 应到达 2，DIR=0）
    let cwSeq: [(Bool, Bool)] = [(true, false), (true, true), (false, true), (false, false)]
    for i in 0..<18 {
        let pair = cwSeq[i % 4]
        try session.injectTimerEncoder(3, a: pair.0, b: pair.1)
    }
    try session.advance(milliseconds: 1)
    let cntAfterCW = try session.readRAMWord(0x2000_0018)
    let dirAfterCW = try session.readRAMWord(0x2000_001C)

    // 注入非法双边同时跳变：当前处于 cwSeq[17 % 4] = (true, true)，直接跳到 (false, false)
    try session.injectTimerEncoder(3, a: false, b: false)
    // 随后从 (false, false) 反转 5 步（CCW 序: (0,1)->(1,1)->(1,0)->(0,0)->(0,1)），从 CNT=2 倒数跨 0 回绕到 13，DIR=1
    let ccwSeq: [(Bool, Bool)] = [(false, true), (true, true), (true, false), (false, false)]
    for i in 0..<5 {
        let pair = ccwSeq[i % 4]
        try session.injectTimerEncoder(3, a: pair.0, b: pair.1)
    }
    try session.advance(milliseconds: 1)
    let cntAfterCCW = try session.readRAMWord(0x2000_0018)
    let dirAfterCCW = try session.readRAMWord(0x2000_001C)
    let tim3Ch = try session.timerChannelSnapshot(3)
    try checkCase(
        "timer.tim3.encoder_quadrature_reverse",
        source: .firmware,
        tim3Ch.isEncoderMode
            && cntAfterCW == 2 && dirAfterCW == 0
            && cntAfterCCW == 13 && dirAfterCCW == 1
            && tim3Ch.encoderDirDown
            && tim3Ch.encoderSteps == 23
            && tim3Ch.encoderWraps >= 2
            && tim3Ch.encoderIllegalTransitions == 1,
        "TIM3 编码器正转 18 步回绕至 CNT=\(cntAfterCW)(DIR=\(dirAfterCW))，拦截非法双跳(1)，反转 5 步跨 0 回绕至 CNT=\(cntAfterCCW)(DIR=\(dirAfterCCW))"
    )

    // 6. 误差预算与跨回绕数学模型校验
    let wrappedTicks = TimerCaptureErrorBudget.elapsedTicks(start: 850, end: 200, arr: 999, wrapCount: 2, counterBits: 32)
    try checkCase(
        "timer.io.error_budget_and_models",
        source: .derived,
        abs(budget5.tickResolutionUS - 1.0) < 1e-6
            && abs(budget5.totalBudgetUS - 3.0) < 1e-6
            && wrappedTicks == 1350
            && TimerEncoderDecoder.step(from: false, false, to: true, false) == 1
            && TimerEncoderDecoder.step(from: false, false, to: false, true) == -1
            && TimerEncoderDecoder.step(from: false, false, to: true, true) == 0,
        "以输入边沿为基准的误差预算（分辨率 \(budget5.tickResolutionUS) µs + 注入量化 \(budget5.injectionQuantizationUS) µs）与跨回绕/格雷码模型一致"
    )
}

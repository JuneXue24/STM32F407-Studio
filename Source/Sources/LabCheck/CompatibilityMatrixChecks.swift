import Foundation
import LabCore

/// v0.26.0 (Build 111) SPL、HAL、LL、寄存器四版兼容矩阵真机（Renode）验收套件。
func checkCompatMatrix(install: RenodeInstallation, firmware: Firmware) throws {
    let dir = firmware.url.deletingLastPathComponent()
    let flavorSpecs: [(flavor: FirmwareLibraryFlavor, file: String, libVer: String, initTag: String)] = [
        (.register, "compat-reg-demo.elf", "CMSIS-Core 5.6 (Register)", "RCC_ALL->GPIO->TIM4->USART1->DMA2_ADC1->NVIC"),
        (.spl, "compat-spl-demo.elf", "STM32F4xx_StdPeriph_Driver v1.8.0 (Probe)", "SystemInit->GPIO_Init->USART_Init->DMA_ADC_Init->TIM4_Init->NVIC"),
        (.hal, "compat-hal-demo.elf", "STM32CubeF4 HAL v1.28.0 (Probe)", "HAL_Init->SystemClock_Config->HAL_MspInit->TIM4->UART->ADC_DMA->NVIC"),
        (.ll, "compat-ll-demo.elf", "STM32CubeF4 LL v1.28.0 (Probe)", "LL_RCC->PreConfigAll->BatchEnable->NVIC->ADC_LED_UART")
    ]

    struct RunResult {
        let metadata: FirmwareBuildMetadata
        let stageMask: UInt32
        let initOrderTag: UInt32
        let lastPC: UInt32
        let timedOut: Bool
        let waitingFlag: String?
        let behavior: ObservableBehaviorSnapshot
    }

    func readHalfwords(session: LabSession, base: UInt32, count: Int) throws -> [UInt16] {
        let wordCount = (count + 1) / 2
        let words = try (0..<wordCount).map { try session.readRAMWord(base + UInt32($0 * 4)) }
        var out: [UInt16] = []
        out.reserveCapacity(count)
        for word in words {
            out.append(UInt16(word & 0xFFFF))
            if out.count < count {
                out.append(UInt16((word >> 16) & 0xFFFF))
            }
        }
        return out
    }

    func executeFlavor(
        fw: Firmware,
        flavor: FirmwareLibraryFlavor,
        libVer: String,
        initTag: String,
        injectStall: Bool = false
    ) throws -> RunResult {
        var options = BoardOptions()
        options.dynamicClockTree = true
        let session = try LabSession(install: install, firmware: fw, options: options)

        let ramp10 = ADCRampSpec(channel: 10, startCode: 600, stepCode: 30, minCode: 200, maxCode: 3800)
        let ramp11 = ADCRampSpec(channel: 11, startCode: 3200, stepCode: -40, minCode: 200, maxCode: 3800)
        try session.configureADCRamp(ramp10)
        try session.configureADCRamp(ramp11)

        if injectStall {
            try session.writeRAMWord(CompatibilityProbeMemory.faultCmdAddress, value: 1)
        }

        let timeoutMS = 45
        try session.advance(milliseconds: timeoutMS)

        let bootSnap = try session.snapshot()
        let bootBytes = [UInt8](bootSnap.uart[0])

        var echoBytes: [UInt8] = []
        if !injectStall {
            try session.send(Data("PING".utf8), uart: 1)
            try session.advance(milliseconds: 15)
            let afterEcho = try session.snapshot()
            echoBytes = [UInt8](afterEcho.uart[0])
        }

        let finalSnap = try session.snapshot()
        let stageMask = try session.readRAMWord(CompatibilityProbeMemory.stageMaskAddress)
        let initOrderTag = try session.readRAMWord(CompatibilityProbeMemory.initOrderAddress)
        let irqCount = Int(try session.readRAMWord(CompatibilityProbeMemory.irqCountAddress))
        let waitCode = try session.readRAMWord(CompatibilityProbeMemory.waitFlagCodeAddress)
        let selfReport = try session.readRAMWord(CompatibilityProbeMemory.selfReportAddress) != 0
        let adcSamples = try readHalfwords(
            session: session,
            base: CompatibilityProbeMemory.adcBufferBase,
            count: CompatibilityProbeMemory.adcBufferHalfwords
        )
        let adcSnap = try session.adcCircularSnapshot()
        let tim4Base = try session.timerSnapshot(4)
        let tim4Ch = try session.timerChannelSnapshot(4)

        let periodUS = TimerTimebaseModel.edgeUpdatePeriodUS(
            timerClockHz: tim4Base.clockHz,
            psc: tim4Base.pscShadow,
            arr: tim4Base.arrShadow,
            counterBits: tim4Base.counterBits
        ) ?? 0
        let dutyPercent = TimerPWMModel.dutyCycle(
            ccr: tim4Ch.channels[0].ccrShadow,
            arr: tim4Base.arrShadow
        ) * 100.0

        let timedOut = (stageMask & CompatibilityProbeStage.allMask) != CompatibilityProbeStage.allMask || waitCode != 0
        let waitFlag: String?
        if timedOut {
            let rccCR = (try? session.readRAMWord(0x4002_3800)) ?? 0
            waitFlag = CompatibilityMatrixEvaluator.identifyWaitingFlag(
                waitFlagCode: waitCode,
                rccCR: rccCR
            )
        } else {
            waitFlag = nil
        }

        let metadata = FirmwareBuildMetadata(
            compiler: "clang (--target=arm-none-eabi -mcpu=cortex-m4 -mthumb)",
            libraryFlavor: flavor,
            libraryVersion: libVer,
            optimizationLevel: "-O0 (asm-probe)",
            initSequenceTag: "\(initTag) [0x\(String(initOrderTag, radix: 16))]",
            firmwareName: fw.url.lastPathComponent,
            linkerLayout: LinkerLayoutSummary.from(firmware: fw)
        )
        let behavior = ObservableBehaviorSnapshot(
            ledStates: finalSnap.leds.map { $0 == true },
            uartBootBytes: bootBytes,
            uartEchoBytes: echoBytes,
            adcSamples: adcSamples,
            adcHalfTransfers: adcSnap.halfTransferCount,
            adcFullTransfers: adcSnap.fullTransferCount,
            pwmPeriodUS: periodUS,
            pwmDutyPercent: dutyPercent,
            pwmEnabled: tim4Base.enabled && tim4Ch.channels[0].enabled && tim4Ch.channels[0].isPWM,
            irqCount: irqCount,
            selfReportedPass: selfReport
        )
        return RunResult(
            metadata: metadata,
            stageMask: stageMask,
            initOrderTag: initOrderTag,
            lastPC: finalSnap.pc,
            timedOut: timedOut,
            waitingFlag: waitFlag,
            behavior: behavior
        )
    }

    var results: [FirmwareLibraryFlavor: RunResult] = [:]
    var loadedFirmwares: [FirmwareLibraryFlavor: Firmware] = [:]
    for spec in flavorSpecs {
        let candidateURL = dir.appendingPathComponent(spec.file)
        if FileManager.default.fileExists(atPath: candidateURL.path) {
            let fw = try Firmware(url: candidateURL)
            loadedFirmwares[spec.flavor] = fw
            results[spec.flavor] = try executeFlavor(
                fw: fw,
                flavor: spec.flavor,
                libVer: spec.libVer,
                initTag: spec.initTag
            )
        }
    }

    let referenceBehavior = results[.register]?.behavior
    var cells: [CompatibilityMatrixCell] = []
    for feature in CompatibilityFeature.allCases {
        for spec in flavorSpecs {
            if let r = results[spec.flavor] {
                cells.append(CompatibilityMatrixEvaluator.evaluateCell(
                    feature: feature,
                    flavor: spec.flavor,
                    metadata: r.metadata,
                    stageMask: r.stageMask,
                    virtualTimeUS: 60_000,
                    lastPC: r.lastPC,
                    timeoutMS: 45,
                    timedOut: r.timedOut,
                    waitingFlag: r.waitingFlag,
                    behavior: r.behavior,
                    referenceBehavior: spec.flavor == .register ? nil : referenceBehavior
                ))
            } else {
                cells.append(CompatibilityMatrixEvaluator.evaluateCell(
                    feature: feature,
                    flavor: spec.flavor,
                    metadata: nil,
                    stageMask: 0,
                    virtualTimeUS: 0,
                    lastPC: 0,
                    timeoutMS: 0,
                    timedOut: false,
                    waitingFlag: nil,
                    behavior: nil,
                    missingReason: "目录中缺少 \(spec.file)"
                ))
            }
        }
    }

    let report = CompatibilityMatrixReport(cells: cells)
    print(report.markdownTable())

    let uniqueOrderTags = Set(results.values.map(\.initOrderTag))
    let allFlavorsPresent = results.count == FirmwareLibraryFlavor.allCases.count

    func allPassed(_ feature: CompatibilityFeature) -> Bool {
        FirmwareLibraryFlavor.allCases.allSatisfy { report.cell(feature: feature, flavor: $0)?.status == .passed }
    }

    try checkCase(
        "compat.matrix.four_flavors_led_parity",
        source: .firmware,
        allFlavorsPresent && uniqueOrderTags.count == 4 && allPassed(.led),
        "寄存器/SPL/HAL/LL 四版 LED 外部引脚观测一致且保留 4 种不同初始化顺序"
    )
    try checkCase(
        "compat.matrix.four_flavors_uart_parity",
        source: .firmware,
        allFlavorsPresent && allPassed(.uart),
        "四版 USART1 启动帧与中断回显线上字节完全一致"
    )
    try checkCase(
        "compat.matrix.four_flavors_adc_dma_parity",
        source: .firmware,
        allFlavorsPresent && allPassed(.adcDMA),
        "四版 ADC1+DMA2 循环采集通道顺序、半/全传输与样本值一致"
    )
    try checkCase(
        "compat.matrix.four_flavors_pwm_parity",
        source: .firmware,
        allFlavorsPresent && allPassed(.pwm),
        "四版 TIM4 CH1 PWM 周期（1000 µs）与 50% 占空比输出一致"
    )

    // 5. 缺失工程单列未执行（notExecuted）验证
    let missingCell = CompatibilityMatrixEvaluator.evaluateCell(
        feature: .pwm,
        flavor: .hal,
        metadata: nil,
        stageMask: 0,
        virtualTimeUS: 0,
        lastPC: 0,
        timeoutMS: 0,
        timedOut: false,
        waitingFlag: nil,
        behavior: nil,
        missingReason: "未提供 HAL 版 PWM 工程"
    )
    try checkCase(
        "compat.matrix.missing_project_not_executed",
        source: .derived,
        missingCell.status == .notExecuted && (missingCell.missingReason?.contains("HAL") == true),
        "缺失工程单元显式标记为「未执行」，不静默跳过或伪造通过"
    )

    // 6. 受控卡死诊断（最后 PC、等待标志、超时时间、首个差异）+ 拒绝凭库名自报成功标志
    let stallTargetFW = loadedFirmwares[.hal] ?? firmware
    let stallRun = try executeFlavor(
        fw: stallTargetFW,
        flavor: .hal,
        libVer: "STM32CubeF4 HAL v1.28.0 (StallProbe)",
        initTag: "HAL_Stall_Probe",
        injectStall: true
    )
    let stallCell = CompatibilityMatrixEvaluator.evaluateCell(
        feature: .uart,
        flavor: .hal,
        metadata: stallRun.metadata,
        stageMask: stallRun.stageMask,
        virtualTimeUS: 45_000,
        lastPC: stallRun.lastPC,
        timeoutMS: 45,
        timedOut: stallRun.timedOut,
        waitingFlag: stallRun.waitingFlag,
        behavior: stallRun.behavior
    )
    let spoofBehavior = ObservableBehaviorSnapshot(
        ledStates: [false, false, false, false],
        uartBootBytes: [],
        uartEchoBytes: [],
        adcSamples: [],
        adcHalfTransfers: 0,
        adcFullTransfers: 0,
        pwmPeriodUS: 0,
        pwmDutyPercent: 0,
        pwmEnabled: false,
        irqCount: 0,
        selfReportedPass: true
    )
    let spoofCell = CompatibilityMatrixEvaluator.evaluateCell(
        feature: .led,
        flavor: .hal,
        metadata: stallRun.metadata,
        stageMask: CompatibilityProbeStage.allMask,
        virtualTimeUS: 10_000,
        lastPC: stallRun.lastPC,
        timeoutMS: 45,
        timedOut: false,
        waitingFlag: nil,
        behavior: spoofBehavior
    )
    let stallDiagOk = stallCell.status == .stalled
        && (stallCell.stall?.lastPC ?? 0) >= 0x0800_0000
        && (stallCell.stall?.waitingFlag.contains("PLLI2SRDY") == true)
        && stallCell.stall?.timeoutMS == 45
        && stallCell.firstDifference != nil
        && spoofCell.status == .failed
        && (spoofCell.firstDifference?.summary.contains("拒绝固件自报成功标志") == true)
    try checkCase(
        "compat.matrix.stall_diagnostics_and_no_spoof",
        source: .mixed,
        stallDiagOk,
        "受控卡死输出最后 PC(\(hex(stallCell.stall?.lastPC ?? 0)))、等待标志与超时(45 ms)，并拒绝凭库名/自报位注入成功标志"
    )
}

import Foundation

// MARK: - Phase 14 · v0.42.0 IndustrialEdge-F407-Pro 真实项目固件接入与板级适配清单

/// IndustrialEdge-F407-Pro 实验运行模式：明确区分教学示例模式与真实项目固件模式。
public enum IndustrialEdgeRunMode: String, CaseIterable, Codable, Equatable, Identifiable, Sendable {
    /// 保留原有 `IndustrialEdge.swift` 的 `board-fixture.elf` 示例回显与工作台模型联动。
    case teachingDemo = "teaching_demo"
    /// 真实项目固件模式：强制要求可辨识目标 ELF/AXF、板级适配清单与构建记录，严禁缺固件时回退至 `board-fixture.elf`。
    case projectFirmware = "project_firmware"

    public var id: Self { self }

    public var title: String {
        switch self {
        case .teachingDemo: return "教学模式（Studio 示例）"
        case .projectFirmware: return "项目固件模式（真实 ELF/AXF）"
        }
    }

    public var summary: String {
        switch self {
        case .teachingDemo:
            return "使用 board-fixture.elf 示例回显与工作台模型联动，仅用于教学演示，不代表真实项目固件通过。"
        case .projectFirmware:
            return "加载独立目标 ELF/AXF 并核验向量、内存布局、板级外设与初始化里程碑，缺固件时直接报错阻断。"
        }
    }
}

/// 链接脚本与存储区布局声明。
public struct IndustrialEdgeLinkerLayout: Codable, Equatable, Sendable {
    public let flashOrigin: UInt32
    public let flashSizeBytes: UInt32
    public let sramOrigin: UInt32
    public let sramSizeBytes: UInt32
    public let ccmOrigin: UInt32
    public let ccmSizeBytes: UInt32
    public let vectorTableOffset: UInt32

    public init(
        flashOrigin: UInt32 = 0x0800_0000,
        flashSizeBytes: UInt32 = 0x0010_0000, // 1 MiB
        sramOrigin: UInt32 = 0x2000_0000,
        sramSizeBytes: UInt32 = 0x0002_0000,  // 128 KiB
        ccmOrigin: UInt32 = 0x1000_0000,
        ccmSizeBytes: UInt32 = 0x0001_0000,   // 64 KiB
        vectorTableOffset: UInt32 = 0x0000_0000
    ) {
        self.flashOrigin = flashOrigin
        self.flashSizeBytes = flashSizeBytes
        self.sramOrigin = sramOrigin
        self.sramSizeBytes = sramSizeBytes
        self.ccmOrigin = ccmOrigin
        self.ccmSizeBytes = ccmSizeBytes
        self.vectorTableOffset = vectorTableOffset
    }

    public var expectedVectorAddress: UInt32 { flashOrigin &+ vectorTableOffset }
    public var flashRange: Range<UInt32> { flashOrigin..<(flashOrigin &+ flashSizeBytes) }
    public var sramRange: Range<UInt32> { sramOrigin..<(sramOrigin &+ sramSizeBytes) }
    public var ccmRange: Range<UInt32> { ccmOrigin..<(ccmOrigin &+ ccmSizeBytes) }
}

/// 目标项目时钟树声明。
public struct IndustrialEdgeClockConfig: Codable, Equatable, Sendable {
    public let hseHz: UInt32
    public let sysclkHz: UInt32
    public let ahbHz: UInt32
    public let apb1Hz: UInt32
    public let apb2Hz: UInt32
    public let note: String

    public init(
        hseHz: UInt32 = 8_000_000,
        sysclkHz: UInt32 = 168_000_000,
        ahbHz: UInt32 = 168_000_000,
        apb1Hz: UInt32 = 42_000_000,
        apb2Hz: UInt32 = 84_000_000,
        note: String = "HSE 8 MHz -> PLL 168 MHz (AHB 168 / APB1 42 / APB2 84 MHz)"
    ) {
        self.hseHz = hseHz
        self.sysclkHz = sysclkHz
        self.ahbHz = ahbHz
        self.apb1Hz = apb1Hz
        self.apb2Hz = apb2Hz
        self.note = note
    }
}

/// 项目构建记录（v0.42.0 要求完整记录版本、芯片、启动文件、链接布局、时钟、驱动库与编译命令）。
public struct IndustrialEdgeBuildRecord: Codable, Equatable, Sendable {
    public let projectName: String
    public let projectVersion: String
    public let targetChip: String
    public let targetProfile: BoardProfile
    public let startupFile: String
    public let linkerLayout: IndustrialEdgeLinkerLayout
    public let clockConfig: IndustrialEdgeClockConfig
    public let driverLibrary: String
    public let buildCommand: String
    public let expectedBannerPrefix: String
    public let expectedTelemetryAddress: UInt32
    public let expectedMagic: UInt32
    public let expectedBoardCode: UInt32
    public let isMinimalVerifiedSubproject: Bool
    public let upstreamFullFirmwareBlocker: String?

    public init(
        projectName: String,
        projectVersion: String,
        targetChip: String,
        targetProfile: BoardProfile = .xyd407,
        startupFile: String,
        linkerLayout: IndustrialEdgeLinkerLayout = IndustrialEdgeLinkerLayout(),
        clockConfig: IndustrialEdgeClockConfig = IndustrialEdgeClockConfig(),
        driverLibrary: String,
        buildCommand: String,
        expectedBannerPrefix: String,
        expectedTelemetryAddress: UInt32 = 0x2000_0000,
        expectedMagic: UInt32 = 0x4945_4447,
        expectedBoardCode: UInt32 = 0x0407,
        isMinimalVerifiedSubproject: Bool = false,
        upstreamFullFirmwareBlocker: String? = nil
    ) {
        self.projectName = projectName
        self.projectVersion = projectVersion
        self.targetChip = targetChip
        self.targetProfile = targetProfile
        self.startupFile = startupFile
        self.linkerLayout = linkerLayout
        self.clockConfig = clockConfig
        self.driverLibrary = driverLibrary
        self.buildCommand = buildCommand
        self.expectedBannerPrefix = expectedBannerPrefix
        self.expectedTelemetryAddress = expectedTelemetryAddress
        self.expectedMagic = expectedMagic
        self.expectedBoardCode = expectedBoardCode
        self.isMinimalVerifiedSubproject = isMinimalVerifiedSubproject
        self.upstreamFullFirmwareBlocker = upstreamFullFirmwareBlocker
    }

    /// 当前仓库内可构建、已验证的最小子工程记录（明确保留上游完整项目源码缺失的阻塞原因，绝不冒充完整生产固件）。
    public static let minimalVerifiedSubproject = IndustrialEdgeBuildRecord(
        projectName: "IndustrialEdge-F407-Pro (最小验证子工程)",
        projectVersion: "0.42.0-min",
        targetChip: "STM32F407VET6",
        targetProfile: .xyd407,
        startupFile: "Source/Firmware/industrialedge-project-min.c (向量表由 build-lwip-demo.py 生成)",
        linkerLayout: IndustrialEdgeLinkerLayout(),
        clockConfig: IndustrialEdgeClockConfig(),
        driverLibrary: "Bare-metal RM0090 寄存器直驱（最小启动验证子工程）",
        buildCommand: "python3 Source/Scripts/build-lwip-demo.py Source/Firmware/industrialedge-project-min.elf Source/Firmware/industrialedge-project-min.c",
        expectedBannerPrefix: "IE-F407-PRO:MIN-SUBPROJECT:",
        expectedTelemetryAddress: 0x2000_0000,
        expectedMagic: 0x4945_4447,
        expectedBoardCode: 0x0407,
        isMinimalVerifiedSubproject: true,
        upstreamFullFirmwareBlocker: "当前工作区尚未接入外部完整 IndustrialEdge-F407-Pro 业务源码仓库，暂以已编译验证的最小启动子工程（industrialedge-project-min.elf）承接向量、内存、板级适配与初始化里程碑验证。"
    )
}

// MARK: - IndustrialEdge-F407-Pro 与信盈达 XYD-F407 引脚及外设映射差异表

public enum IndustrialEdgePinMappingStatus: String, CaseIterable, Codable, Equatable, Sendable {
    case matched = "matched"
    case remapped = "remapped"
    case studioVirtualOnly = "studio_virtual_only"
    case needsFirmwareAdaptation = "needs_firmware_adaptation"

    public var title: String {
        switch self {
        case .matched: return "一致"
        case .remapped: return "引脚重映射"
        case .studioVirtualOnly: return "Studio 虚拟通道"
        case .needsFirmwareAdaptation: return "需板级适配"
        }
    }
}

public struct IndustrialEdgePinDiffEntry: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let subsystem: String
    public let projectHardwareSpec: String
    public let xydF407Spec: String
    public let status: IndustrialEdgePinMappingStatus
    public let adaptationNote: String

    public init(
        id: String,
        subsystem: String,
        projectHardwareSpec: String,
        xydF407Spec: String,
        status: IndustrialEdgePinMappingStatus,
        adaptationNote: String
    ) {
        self.id = id
        self.subsystem = subsystem
        self.projectHardwareSpec = projectHardwareSpec
        self.xydF407Spec = xydF407Spec
        self.status = status
        self.adaptationNote = adaptationNote
    }
}

/// 必需设备/模块键名（用于装载前缺设备检查）。
public enum IndustrialEdgeRequiredDevice: String, CaseIterable, Codable, Equatable, Sendable {
    case dcPowerSupply = "dcPowerSupply"
    case tb6612fng = "tb6612fng"
    case dcGearedMotor = "dcGearedMotor"
    case motorEncoder = "motorEncoder"
    case tmp102 = "tmp102"
    case ina219 = "ina219"
    case adxl345 = "adxl345"
    case motorBench = "motorBench"
    case canTransceiver = "canTransceiver"
    case usbCAN = "usbCAN"
    case mqttLab = "mqttLab"
    case modbusTCP = "modbusTCP"
    case i2sController = "i2sController"
    case inmp441 = "inmp441"
    case spectrumAnalyzer = "spectrumAnalyzer"

    public var title: String {
        switch self {
        case .dcPowerSupply: return "可调直流电源"
        case .tb6612fng: return "TB6612FNG 电机驱动"
        case .dcGearedMotor: return "GA25-370 直流减速电机"
        case .motorEncoder: return "AB 相正交编码器"
        case .tmp102: return "TMP102 温度传感器"
        case .ina219: return "INA219 功率监测"
        case .adxl345: return "ADXL345 振动传感器"
        case .motorBench: return "电机综合实验台"
        case .canTransceiver: return "CAN1 收发器"
        case .usbCAN: return "USB-CAN 分析仪"
        case .mqttLab: return "MQTT 虚拟 Broker"
        case .modbusTCP: return "Modbus TCP PLC"
        case .i2sController: return "I²S3 音频控制器"
        case .inmp441: return "INMP441 数字麦克风"
        case .spectrumAnalyzer: return "FFT 频谱分析仪"
        }
    }
}

/// 目标工程板级适配清单。
public struct IndustrialEdgeBoardAdaptationManifest: Codable, Equatable, Sendable {
    public let manifestVersion: String
    public let buildRecord: IndustrialEdgeBuildRecord
    public let pinMappingDiffs: [IndustrialEdgePinDiffEntry]
    public let requiredDevices: [IndustrialEdgeRequiredDevice]

    public init(
        manifestVersion: String = "1.0",
        buildRecord: IndustrialEdgeBuildRecord,
        pinMappingDiffs: [IndustrialEdgePinDiffEntry],
        requiredDevices: [IndustrialEdgeRequiredDevice]
    ) {
        self.manifestVersion = manifestVersion
        self.buildRecord = buildRecord
        self.pinMappingDiffs = pinMappingDiffs
        self.requiredDevices = requiredDevices
    }

    /// 检查 `BoardOptions` 中是否缺少清单声明的必需设备。
    public func missingDevices(in options: BoardOptions) -> [IndustrialEdgeRequiredDevice] {
        requiredDevices.filter { dev in
            switch dev {
            case .dcPowerSupply: return options.dcPowerSupplies.isEmpty
            case .tb6612fng: return options.tb6612Drivers.isEmpty
            case .dcGearedMotor: return options.dcMotors.isEmpty
            case .motorEncoder: return options.motorEncoders.isEmpty
            case .tmp102: return options.tmp102Sensors.isEmpty
            case .ina219: return options.ina219Sensors.isEmpty
            case .adxl345: return options.adxl345Sensors.isEmpty
            case .motorBench: return options.motorBenches.isEmpty
            case .canTransceiver: return options.canTransceivers.isEmpty
            case .usbCAN: return options.usbCANAdapters.isEmpty
            case .mqttLab: return options.mqttLabs.isEmpty
            case .modbusTCP: return options.modbusTCPServers.isEmpty
            case .i2sController: return options.i2sControllers.isEmpty
            case .inmp441: return options.inmp441Mics.isEmpty
            case .spectrumAnalyzer: return options.spectrumAnalyzers.isEmpty
            }
        }
    }

    /// 导出 Markdown 格式的「IndustrialEdge-F407-Pro 与信盈达 F407 引脚及外设映射差异表」。
    public func renderPinDiffMarkdown() -> String {
        var lines = [
            "### 引脚与外设映射差异表（IndustrialEdge-F407-Pro vs XYD-DEVB-STM32F407-V3.2.1）",
            "",
            "| 子系统 | IndustrialEdge 目标硬件 | 信盈达 XYD-F407 适配 | 状态 | 适配说明 |",
            "| --- | --- | --- | --- | --- |"
        ]
        for row in pinMappingDiffs {
            lines.append("| \(row.subsystem) | \(row.projectHardwareSpec) | \(row.xydF407Spec) | \(row.status.title) | \(row.adaptationNote) |")
        }
        return lines.joined(separator: "\n")
    }

    /// 默认板级适配清单（对照 `Modules/industrialedge-f407-pro.json` 与 XYD-DEVB-STM32F407-V3.2.1）。
    public static let defaultF407Pro = IndustrialEdgeBoardAdaptationManifest(
        manifestVersion: "1.0",
        buildRecord: .minimalVerifiedSubproject,
        pinMappingDiffs: [
            IndustrialEdgePinDiffEntry(
                id: "uart-console",
                subsystem: "调试串口 / 日志",
                projectHardwareSpec: "USART2 (PA2 TX / PA3 RX, 115200 8N1)",
                xydF407Spec: "USART2 (PA2/PA3, 底部双串口直连)",
                status: .matched,
                adaptationNote: "与信盈达板载双串口映射一致，直接承载启动里程碑日志。"
            ),
            IndustrialEdgePinDiffEntry(
                id: "i2c-sensors",
                subsystem: "工业传感器总线 (TMP102/INA219/ADXL345)",
                projectHardwareSpec: "I²C2 (PB10 SCL / PB11 SDA) + ALERT/INT1",
                xydF407Spec: "J11 I²C2 (PB10/PB11), TMP102 ALERT=PE1, ADXL345 INT1=PB5",
                status: .matched,
                adaptationNote: "三颗 I²C 器件按地址 0x48 / 0x40 / 0x53 共享 J11 I²C2 总线。"
            ),
            IndustrialEdgePinDiffEntry(
                id: "motor-pwm",
                subsystem: "电机驱动 (TB6612FNG)",
                projectHardwareSpec: "TIM4_CH1 (PD12 PWMA) + AIN1/AIN2/STBY",
                xydF407Spec: "PWMA=PD12, AIN1=PD3, AIN2=PD6, STBY=PA8",
                status: .remapped,
                adaptationNote: "避开信盈达板载 LED (PC4–PC7) 与按键 (PE2–PE4)，使用扩展排针 PD3/PD6/PD12/PA8。"
            ),
            IndustrialEdgePinDiffEntry(
                id: "motor-encoder",
                subsystem: "AB 相正交编码器",
                projectHardwareSpec: "TIM 编码器接口 (CH1/CH2)",
                xydF407Spec: "PB8 (A) / PB9 (B) 接编码器模块，硬件定时器联调路由可切换 TIM3/TIM4",
                status: .needsFirmwareAdaptation,
                adaptationNote: "实际项目接入时需核对编码器定时器通道与 PB8/PB9 复用冲突。"
            ),
            IndustrialEdgePinDiffEntry(
                id: "can-bus",
                subsystem: "CAN1 工业总线",
                projectHardwareSpec: "CAN1 (PA12 TX / PA11 RX, AF9, 500 kbps)",
                xydF407Spec: "CAN1 (PA12/PA11) 接 TJA1050，与 OTG_FS 引脚复用互斥",
                status: .remapped,
                adaptationNote: "启用 CAN1 时不得同时挂载 PA11/PA12 USB MSC U 盘。"
            ),
            IndustrialEdgePinDiffEntry(
                id: "i2s-audio",
                subsystem: "音频采集 (INMP441)",
                projectHardwareSpec: "I²S3 Master RX + Circular DMA (16 kHz 24-bit)",
                xydF407Spec: "I²S3 (PA15 WS / PC10 CK / PC12 SD)，避开 SPI2/W5500",
                status: .matched,
                adaptationNote: "与信盈达 F407 扩展接口无引脚冲突，FFT 频谱仪直接观测 I²S3 RX。"
            ),
            IndustrialEdgePinDiffEntry(
                id: "net-mqtt-plc",
                subsystem: "以太网 / MQTT / Modbus TCP",
                projectHardwareSpec: "RMII ETH MAC + 外部 Broker/PLC",
                xydF407Spec: "XYDSTM32EthMAC + 隔离虚拟交换机 + MQTT-Lab-0 (:1883) + PLC (:502)",
                status: .studioVirtualOnly,
                adaptationNote: "全部网络流量限制在隔离虚拟网络，严禁透传宿主物理网络。"
            )
        ],
        requiredDevices: IndustrialEdgeRequiredDevice.allCases
    )
}

// MARK: - 装载前门禁检查（向量、内存布局、板型、设备与反回退守卫）

public enum IndustrialEdgePreflightFailure: Error, LocalizedError, Equatable, Sendable {
    case missingFirmware(path: String)
    case forbiddenFixtureFallback(filename: String)
    case invalidFirmwareFormat(detail: String)
    case wrongBoardProfile(expected: BoardProfile, actual: BoardProfile, detail: String)
    case memoryLayoutViolation(detail: String)
    case missingRequiredDevices(missing: [IndustrialEdgeRequiredDevice])

    public var errorDescription: String? {
        switch self {
        case let .missingFirmware(path):
            return "缺少项目目标固件（\(path)）。项目固件模式严禁自动替换为 board-fixture.elf。"
        case let .forbiddenFixtureFallback(filename):
            return "禁止在项目固件模式下使用示例固件 \(filename) 冒充真实项目固件。"
        case let .invalidFirmwareFormat(detail):
            return "目标固件格式或启动向量无效：\(detail)"
        case let .wrongBoardProfile(expected, actual, detail):
            return "目标板型不匹配：项目要求 \(expected.name)，但固件或配置为 \(actual.name)（\(detail)）。"
        case let .memoryLayoutViolation(detail):
            return "固件链接布局超出项目声明范围：\(detail)"
        case let .missingRequiredDevices(missing):
            return "实验台缺少必需设备模块：\(missing.map(\.title).joined(separator: "、"))。"
        }
    }
}

public struct IndustrialEdgePreflightResult: Equatable, Sendable {
    public let firmwareFilename: String
    public let firmwareSHA256: String
    public let vectorAddress: UInt32
    public let stackPointer: UInt32
    public let resetVector: UInt32
    public let loadBytes: Int
    public let targetProfile: BoardProfile
    public let isMinimalVerifiedSubproject: Bool
    public let blockerNote: String?
}

public enum IndustrialEdgeProjectPreflight {
    /// 禁止在项目固件模式下充当目标固件的示例文件名集合。
    private static let forbiddenFixtureNames: Set<String> = [
        "board-fixture.elf",
        "board-fixture.axf"
    ]

    /// 执行项目固件装载前全套检查（存在性、反回退、板型、向量、链接布局与必需模块）。
    public static func validate(
        firmwareURL: URL?,
        manifest: IndustrialEdgeBoardAdaptationManifest = .defaultF407Pro,
        options: BoardOptions,
        selectedProfile: BoardProfile = .xyd407
    ) throws -> (Firmware, IndustrialEdgePreflightResult) {
        let expectedProfile = manifest.buildRecord.targetProfile
        guard selectedProfile == expectedProfile else {
            throw IndustrialEdgePreflightFailure.wrongBoardProfile(
                expected: expectedProfile,
                actual: selectedProfile,
                detail: "当前实验台板型与项目目标芯片 \(manifest.buildRecord.targetChip) 不一致"
            )
        }

        guard let firmwareURL else {
            throw IndustrialEdgePreflightFailure.missingFirmware(path: "未指定文件路径")
        }
        let filename = firmwareURL.lastPathComponent
        if forbiddenFixtureNames.contains(filename.lowercased()) {
            throw IndustrialEdgePreflightFailure.forbiddenFixtureFallback(filename: filename)
        }
        guard FileManager.default.fileExists(atPath: firmwareURL.path) else {
            throw IndustrialEdgePreflightFailure.missingFirmware(path: filename)
        }

        // 先按目标板型解析 ELF 与启动向量；若失败则检测是否误传入 STM32F103 固件以给出精准错板型诊断
        let firmware: Firmware
        do {
            firmware = try Firmware(url: firmwareURL, profile: expectedProfile)
        } catch {
            if expectedProfile != .mini103, (try? Firmware(url: firmwareURL, profile: .mini103)) != nil {
                throw IndustrialEdgePreflightFailure.wrongBoardProfile(
                    expected: expectedProfile,
                    actual: .mini103,
                    detail: "检测到 STM32F103 链接布局/向量特征"
                )
            }
            throw IndustrialEdgePreflightFailure.invalidFirmwareFormat(detail: error.localizedDescription)
        }

        // 核查向量表基址与初始栈指针是否落在项目声明的链接布局内
        let layout = manifest.buildRecord.linkerLayout
        guard firmware.vectorAddress == layout.expectedVectorAddress else {
            throw IndustrialEdgePreflightFailure.memoryLayoutViolation(
                detail: String(
                    format: "向量表基址 0x%08X 与声明的 0x%08X 不一致",
                    firmware.vectorAddress, layout.expectedVectorAddress
                )
            )
        }
        let spInSRAM = firmware.stackPointer > layout.sramRange.lowerBound && firmware.stackPointer <= layout.sramRange.upperBound
        let spInCCM = firmware.stackPointer > layout.ccmRange.lowerBound && firmware.stackPointer <= layout.ccmRange.upperBound
        guard spInSRAM || spInCCM else {
            throw IndustrialEdgePreflightFailure.memoryLayoutViolation(
                detail: String(format: "初始 MSP 0x%08X 超出声明的 SRAM/CCM 范围", firmware.stackPointer)
            )
        }
        // 识别典型 F103 20 KiB 栈顶 (0x20005000) 且文件名明显标示 f103 的错板型
        if expectedProfile == .xyd407 && filename.lowercased().contains("f103") {
            throw IndustrialEdgePreflightFailure.wrongBoardProfile(
                expected: .xyd407,
                actual: .mini103,
                detail: "目标固件文件名与 F103 板型特征冲突，请提供 STM32F407 目标固件"
            )
        }

        // 检查实验台必需设备模块
        let missing = manifest.missingDevices(in: options)
        guard missing.isEmpty else {
            throw IndustrialEdgePreflightFailure.missingRequiredDevices(missing: missing)
        }

        let summary = IndustrialEdgePreflightResult(
            firmwareFilename: filename,
            firmwareSHA256: firmware.sha256,
            vectorAddress: firmware.vectorAddress,
            stackPointer: firmware.stackPointer,
            resetVector: firmware.resetVector,
            loadBytes: firmware.loadBytes,
            targetProfile: expectedProfile,
            isMinimalVerifiedSubproject: manifest.buildRecord.isMinimalVerifiedSubproject,
            blockerNote: manifest.buildRecord.upstreamFullFirmwareBlocker
        )
        return (firmware, summary)
    }
}

// MARK: - 项目初始化里程碑与身份核验（SRAM 遥测 + USART2 启动横幅）

public struct IndustrialEdgeMilestoneFlags: OptionSet, Codable, Equatable, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let clockReady    = IndustrialEdgeMilestoneFlags(rawValue: 1 << 0)
    public static let gpioReady     = IndustrialEdgeMilestoneFlags(rawValue: 1 << 1)
    public static let uartReady     = IndustrialEdgeMilestoneFlags(rawValue: 1 << 2)
    public static let systickReady  = IndustrialEdgeMilestoneFlags(rawValue: 1 << 3)
    public static let subprojectMin = IndustrialEdgeMilestoneFlags(rawValue: 1 << 8)
    public static let initComplete  = IndustrialEdgeMilestoneFlags(rawValue: 1 << 15)

    public static let requiredMinimum: IndustrialEdgeMilestoneFlags = [
        .clockReady, .gpioReady, .uartReady, .systickReady, .initComplete
    ]
}

public struct IndustrialEdgeTelemetrySnapshot: Codable, Equatable, Sendable {
    public let magic: UInt32
    public let schemaVersion: UInt32
    public let versionMajor: UInt32
    public let versionMinor: UInt32
    public let versionPatch: UInt32
    public let boardCode: UInt32
    public let milestones: IndustrialEdgeMilestoneFlags
    public let systickTicks: UInt32
    public let bannerBytesSent: UInt32
    public let heartbeatLoops: UInt32

    public var versionString: String {
        "\(versionMajor).\(versionMinor).\(versionPatch)"
    }

    public init?(words: [UInt32]) {
        guard words.count >= 10 else { return nil }
        self.magic = words[0]
        self.schemaVersion = words[1]
        self.versionMajor = words[2]
        self.versionMinor = words[3]
        self.versionPatch = words[4]
        self.boardCode = words[5]
        self.milestones = IndustrialEdgeMilestoneFlags(rawValue: words[6])
        self.systickTicks = words[7]
        self.bannerBytesSent = words[8]
        self.heartbeatLoops = words[9]
    }
}

public struct IndustrialEdgeIdentityVerification: Equatable, Sendable {
    public let passed: Bool
    public let isMinimalSubproject: Bool
    public let firmwareVersion: String
    public let matchedBanner: String
    public let diagnostics: [String]
}

public enum IndustrialEdgeIdentityVerifier {
    /// 依据 SRAM 遥测与串口启动横幅确认运行固件确为 IndustrialEdge-F407-Pro 目标固件且到达初始化里程碑。
    public static func verify(
        telemetryWords: [UInt32],
        uartBanner: String,
        buildRecord: IndustrialEdgeBuildRecord
    ) -> IndustrialEdgeIdentityVerification {
        var issues: [String] = []
        guard let snap = IndustrialEdgeTelemetrySnapshot(words: telemetryWords) else {
            return IndustrialEdgeIdentityVerification(
                passed: false,
                isMinimalSubproject: false,
                firmwareVersion: "未知",
                matchedBanner: "",
                diagnostics: ["SRAM 身份遥测区长度不足（需要至少 10 个 32 位字）。"]
            )
        }

        if snap.magic != buildRecord.expectedMagic {
            issues.append(String(format: "SRAM Magic 不匹配：实测 0x%08X，期望 0x%08X。", snap.magic, buildRecord.expectedMagic))
        }
        if snap.boardCode != buildRecord.expectedBoardCode {
            issues.append(String(format: "板型标识不匹配：实测 0x%04X，期望 0x%04X。", snap.boardCode, buildRecord.expectedBoardCode))
        }
        if !snap.milestones.contains(.requiredMinimum) {
            issues.append(String(format: "未到达全部初始化里程碑：flags=0x%08X。", snap.milestones.rawValue))
        }
        if snap.bannerBytesSent == 0 || !uartBanner.contains(buildRecord.expectedBannerPrefix) {
            issues.append("串口未输出预期项目身份横幅（期望前缀：\(buildRecord.expectedBannerPrefix)）。")
        }
        if snap.heartbeatLoops == 0 && snap.systickTicks == 0 {
            issues.append("初始化后未观测到主循环心跳或 SysTick 推进。")
        }

        let trimmedBanner = uartBanner.trimmingCharacters(in: .whitespacesAndNewlines)
        return IndustrialEdgeIdentityVerification(
            passed: issues.isEmpty,
            isMinimalSubproject: snap.milestones.contains(.subprojectMin),
            firmwareVersion: snap.versionString,
            matchedBanner: trimmedBanner,
            diagnostics: issues.isEmpty ? ["已从复位向量运行至初始化里程碑并核验项目身份。"] : issues
        )
    }
}

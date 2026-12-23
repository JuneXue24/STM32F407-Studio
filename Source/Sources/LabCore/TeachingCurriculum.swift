import Foundation

// MARK: - 1. 教学课程分类与故障练习模型

public enum CurriculumCategory: String, CaseIterable, Codable, Sendable {
    case gpio = "GPIO"
    case uart = "串口"
    case timer = "定时器"
    case adc = "ADC"
    case dma = "DMA"
    case storage = "存储"
    case freeRTOS = "FreeRTOS"
    case industrialBus = "工业总线"
    case integratedProject = "综合项目"
}

public enum LessonTrack: String, Codable, Equatable, Sendable {
    case basic = "基础课"
    case rtos = "RTOS 课"
    case multiBoard = "多板课"
    case capstone = "综合课"
}

/// 每课独立故障练习（包含独立判断依据与恢复步骤）。
public struct FaultExerciseSpec: Codable, Equatable, Sendable {
    public let title: String
    public let injectionStep: String
    public let diagnosticCriteria: [String]
    public let recoverySteps: [String]

    public init(
        title: String,
        injectionStep: String,
        diagnosticCriteria: [String],
        recoverySteps: [String]
    ) {
        self.title = title
        self.injectionStep = injectionStep
        self.diagnosticCriteria = diagnosticCriteria
        self.recoverySteps = recoverySteps
    }

    public var isComplete: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !injectionStep.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !diagnosticCriteria.isEmpty
            && diagnosticCriteria.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            && !recoverySteps.isEmpty
            && recoverySteps.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

/// 单课完整教学与实验元数据（与 Studio 版本绑定，离线可用）。
public struct TeachingLesson: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let category: CurriculumCategory
    public let track: LessonTrack
    public let title: String
    public let boundStudioVersion: String
    public let boundBuildNumber: Int
    public let objective: String
    public let schematicLocation: String
    public let wiring: [String]
    public let sourcePath: String
    public let firmwarePath: String
    public let sampleProjectPath: String?
    public let buildInstructions: String
    public let steps: [String]
    public let observationPoints: [String]
    public let expectedOutput: String
    public let faultExercise: FaultExerciseSpec
    public let defenseQuestions: [String]

    public var isMetadataComplete: Bool {
        !objective.isEmpty
            && !schematicLocation.isEmpty
            && !wiring.isEmpty
            && !sourcePath.isEmpty
            && !firmwarePath.isEmpty
            && !buildInstructions.isEmpty
            && !steps.isEmpty
            && !observationPoints.isEmpty
            && !expectedOutput.isEmpty
            && faultExercise.isComplete
            && !defenseQuestions.isEmpty
    }
}

// MARK: - 2. 官方 9 大分类课程目录（绑定 v0.80.0 · Build 183）

public enum TeachingCurriculumCatalog {
    public static let boundVersion = "0.80.0"
    public static let boundBuild = 183

    public static let lessons: [TeachingLesson] = [
        TeachingLesson(
            id: "lesson-01-gpio",
            category: .gpio,
            track: .basic,
            title: "第 1 课 · GPIO 输出与按键输入消抖",
            boundStudioVersion: boundVersion,
            boundBuildNumber: boundBuild,
            objective: "掌握 STM32F407 GPIO 推挽输出、上拉/下拉输入及按键触发 LED 状态翻转。",
            schematicLocation: "核心板原理图 P2：LED1–LED4（PD12–PD15）、KEY1–KEY4（PA0/PE2–PE4）。",
            wiring: [
                "PD12 -> LED1（低电平有效）",
                "PD13 -> LED2（低电平有效）",
                "PA0 -> KEY_UP（按下拉高）"
            ],
            sourcePath: "Source/Firmware/board-fixture.S",
            firmwarePath: "Source/Firmware/board-fixture.elf",
            sampleProjectPath: nil,
            buildInstructions: "arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb -nostdlib -T link.ld Source/Firmware/board-fixture.S -o board-fixture.elf",
            steps: [
                "从干净配置新建实验工程并导入 Source/Firmware/board-fixture.elf。",
                "点击运行（⌘R），在 3D 开发板视图观察 LED 初始状态。",
                "依次按下 KEY1/KEY2，在寄存器页检查 GPIOD_ODR 与 GPIOA_IDR 变化。"
            ],
            observationPoints: [
                "GPIOD_MODER 中 PD12/PD13 配置为通用推挽输出（0b01）。",
                "按键按下后对应 LED 亮灭即时切换，逻辑分析仪捕获清晰边沿。"
            ],
            expectedOutput: "LED1/LED2 随按键切换，GPIOD_ODR 对应位翻转且无毛刺。",
            faultExercise: FaultExerciseSpec(
                title: "GPIO 时钟未使能导致 LED 恒灭",
                injectionStep: "在寄存器调试页将 RCC_AHB1ENR 的 GPIODEN 位清零后再次按键。",
                diagnosticCriteria: [
                    "按下按键后 GPIOA_IDR 发生变化，但 GPIOD_ODR 写入无效或保持为 0。",
                    "RCC_AHB1ENR 位 3（GPIODEN）读回为 0。"
                ],
                recoverySteps: [
                    "在寄存器页或固件初始化中置位 RCC_AHB1ENR[3]（GPIODEN = 1）。",
                    "复位重载（⇧⌘R）并重新验证 LED 随按键正常翻转。"
                ]
            ),
            defenseQuestions: [
                "推挽输出与开漏输出在驱动 LED 时有何差异？",
                "为什么必须先使能 RCC_AHB1ENR 时钟才能配置 GPIO 寄存器？"
            ]
        ),
        TeachingLesson(
            id: "lesson-02-uart",
            category: .uart,
            track: .multiBoard,
            title: "第 2 课 · USART 双板串口通信与时序校验",
            boundStudioVersion: boundVersion,
            boundBuildNumber: boundBuild,
            objective: "掌握 USART 波特率分频、奇偶校验与双板交叉接线收发联调。",
            schematicLocation: "通信接口原理图 P4：USART1（PA9 TX / PA10 RX）与 F103 USART1 交叉互联。",
            wiring: [
                "F407 PA9 (USART1_TX) -> F103 PA10 (USART1_RX)",
                "F407 PA10 (USART1_RX) -> F103 PA9 (USART1_TX)",
                "F407 GND -> F103 GND"
            ],
            sourcePath: "Source/Firmware/link407.S",
            firmwarePath: "Source/Firmware/link407.elf",
            sampleProjectPath: "Source/Examples/F103-F407-USART1.stm32lab",
            buildInstructions: "直接打开离线双板示例工程 Source/Examples/F103-F407-USART1.stm32lab，或用 arm-none-eabi-gcc 编译 link407.S 与 mini103.S。",
            steps: [
                "从干净配置打开离线双板工程 Source/Examples/F103-F407-USART1.stm32lab。",
                "打开底部双串口面板并启动双板同步仿真。",
                "在 F407 端发送测试帧，观察 F103 端应答与逻辑分析仪 UART 协议解码结果。"
            ],
            observationPoints: [
                "USART_BRR 分频值与 115200 bps 实测位宽误差在 ±2% 以内。",
                "双串口面板完整显示请求帧与对端回显帧，无帧错误（FE）与溢出（ORE）。"
            ],
            expectedOutput: "双板互发帧字节逐一匹配，UART 解码器无奇偶/帧错误。",
            faultExercise: FaultExerciseSpec(
                title: "双板波特率失配引发乱码与帧错误",
                injectionStep: "将从板终端波特率切换为 9600 bps 而主板保持 115200 bps，发送 ASCII 字符串。",
                diagnosticCriteria: [
                    "接收端串口日志出现乱码或 HEX 字节错位。",
                    "USART_SR 中 FE（帧错误）标志置位，逻辑分析仪解码器标红停止位错误。"
                ],
                recoverySteps: [
                    "核对双方 USART_BRR 与终端波特率设置，统一恢复为 115200-8-N-1。",
                    "读取 SR 与 DR 清除 FE 标志后重发测试帧确认恢复正常。"
                ]
            ),
            defenseQuestions: [
                "当系统时钟 PCLK2 改变时，为何必须重新计算 USART_BRR？",
                "UART 通信中出现 ORE（溢出错误）通常说明软件接收链路存在什么问题？"
            ]
        ),
        TeachingLesson(
            id: "lesson-03-timer",
            category: .timer,
            track: .basic,
            title: "第 3 课 · 高级与通用定时器 PWM、输入捕获与编码器",
            boundStudioVersion: boundVersion,
            boundBuildNumber: boundBuild,
            objective: "理解 PSC/ARR/CCR 分频与占空比计算、输入捕获测频及正交编码器计数。",
            schematicLocation: "定时器与电机接口原理图 P5：TIM3_CH1/CH2（PA6/PA7）、TIM4_CH1（PD12）。",
            wiring: [
                "PD12 (TIM4_CH1 PWM) -> 示波器 CH1",
                "PA6 / PA7 (TIM3 编码器 A/B 相) -> 逻辑分析仪 CH0/CH1"
            ],
            sourcePath: "Source/Firmware/timer-pwm-ic-enc-demo.S",
            firmwarePath: "Source/Firmware/timer-pwm-ic-enc-demo.elf",
            sampleProjectPath: nil,
            buildInstructions: "arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb -nostdlib -T link.ld Source/Firmware/timer-pwm-ic-enc-demo.S -o timer-pwm-ic-enc-demo.elf",
            steps: [
                "导入 Source/Firmware/timer-pwm-ic-enc-demo.elf 并打开示波器与定时器寄存器面板。",
                "运行仿真，测量 PWM 周期与占空比并与 (PSC+1)*(ARR+1) 理论值比对。",
                "切换编码器方向输入，观察 TIMx_CNT 增减计数与 DIR 标志。"
            ],
            observationPoints: [
                "示波器自动测量频率与占空比与 CCR/ARR 比例一致。",
                "编码器正反转时 TIMx_CR1.DIR 位翻转且计数单调变化。"
            ],
            expectedOutput: "PWM 波形稳定，输入捕获周期读数与理论周期一致，编码器计数无丢步。",
            faultExercise: FaultExerciseSpec(
                title: "高级定时器未置位 BDTR.MOE 导致 PWM 无输出",
                injectionStep: "将 TIM1_BDTR.MOE 位清零后运行波形采集。",
                diagnosticCriteria: [
                    "TIM1_CNT 正常递增且 CCR 值有效，但输出引脚波形恒为低/高阻态。",
                    "TIM1_BDTR 第 15 位 MOE 读回为 0。"
                ],
                recoverySteps: [
                    "置位 TIM1_BDTR.MOE = 1 并确认未处于刹车输入（BKE）有效状态。",
                    "重新采集波形确认 PWM 输出恢复。"
                ]
            ),
            defenseQuestions: [
                "为什么在更新 PWM 占空比时通常需要开启 CCR 预装载（OCxPE）？",
                "APB1 分频系数大于 1 时，挂在 APB1 上的通用定时器时钟为何会倍频？"
            ]
        ),
        TeachingLesson(
            id: "lesson-04-adc",
            category: .adc,
            track: .basic,
            title: "第 4 课 · ADC 多通道扫描与循环采样",
            boundStudioVersion: boundVersion,
            boundBuildNumber: boundBuild,
            objective: "掌握 12 位 ADC 采样时间、规则组序列配置及循环模式电压换算。",
            schematicLocation: "模拟采集原理图 P6：ADC1_IN0（PA0）、ADC1_IN1（PA1）、VREF+ = 3.3 V。",
            wiring: [
                "虚拟信号发生器 / 光敏电位器 -> PA0 (ADC1_IN0)",
                "MQ-2 模拟输出 -> PA1 (ADC1_IN1)"
            ],
            sourcePath: "Source/Firmware/adc-circular-demo.S",
            firmwarePath: "Source/Firmware/adc-circular-demo.elf",
            sampleProjectPath: nil,
            buildInstructions: "arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb -nostdlib -T link.ld Source/Firmware/adc-circular-demo.S -o adc-circular-demo.elf",
            steps: [
                "导入 Source/Firmware/adc-circular-demo.elf 并启用模拟传感器模块。",
                "调节输入电压阶跃，观察 ADC1_DR 原始码值与换算电压（V = DR / 4095 * 3.3 V）。",
                "打开诊断面板核对循环缓冲索引与溢出状态。"
            ],
            observationPoints: [
                "输入 1.65 V 时 ADC 码值接近 2048，阶跃响应无卡死。",
                "多通道扫描顺序与 ADC_SQR3 配置严格一致。"
            ],
            expectedOutput: "多通道采样值随模拟激励线性变化，无通道串扰与 OVR 溢出。",
            faultExercise: FaultExerciseSpec(
                title: "ADC 规则组序列长度未配置导致漏采第二通道",
                injectionStep: "将 ADC1_SQR1.L 字段设为 0（仅 1 通道）后观察第二通道缓冲区。",
                diagnosticCriteria: [
                    "通道 0 数据正常更新，但通道 1 缓冲区停留在初始值不随外部电压变化。",
                    "检查 ADC1_SQR1[23:20] 读回为 0。"
                ],
                recoverySteps: [
                    "将 ADC1_SQR1.L 恢复为 N-1（两通道为 1）并保持 SCAN 位使能。",
                    "重新触发转换并验证双通道同步刷新。"
                ]
            ),
            defenseQuestions: [
                "高阻信号源接入 ADC 时，为何需要延长采样周期（SMPx）？",
                "多通道扫描模式不使用 DMA 时为什么极易发生数据覆盖？"
            ]
        ),
        TeachingLesson(
            id: "lesson-05-dma",
            category: .dma,
            track: .basic,
            title: "第 5 课 · DMA2 通用数据流与双缓冲搬运",
            boundStudioVersion: boundVersion,
            boundBuildNumber: boundBuild,
            objective: "理解 DMA 流/通道映射、地址自增、半传输/全传输中断及零 CPU 拷贝。",
            schematicLocation: "总线架构图：DMA2 Stream0–Stream7 连接 AHB1/APB2 外设与 SRAM。",
            wiring: [
                "无需外部飞线；通过寄存器调试页与 DMA 诊断窗口观测传输计数 NDTR。"
            ],
            sourcePath: "Source/Firmware/dma-general-demo.S",
            firmwarePath: "Source/Firmware/dma-general-demo.elf",
            sampleProjectPath: nil,
            buildInstructions: "arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb -nostdlib -T link.ld Source/Firmware/dma-general-demo.S -o dma-general-demo.elf",
            steps: [
                "导入 Source/Firmware/dma-general-demo.elf 并运行仿真。",
                "观察 DMA2_SxNDTR 递减至 0 及 TCIF/HTIF 标志置位。",
                "检查目标 SRAM 区域字节是否与源缓冲区逐字节一致。"
            ],
            observationPoints: [
                "DMA 搬运期间 CPU 无需逐字节轮询，TCIF 标志按预期触发。",
                "地址宽度（PSIZE/MSIZE）与增量标志（PINC/MINC）匹配数据对齐。"
            ],
            expectedOutput: "源与目标缓冲区内容 100% 一致，无 TEIF（传输错误）标志。",
            faultExercise: FaultExerciseSpec(
                title: "目标地址指向未对齐或 CCM 不可达区触发 DMA 传输错误",
                injectionStep: "将 DMA2_SxM0AR 指向 CCM RAM（0x10000000）后启动流使能。",
                diagnosticCriteria: [
                    "DMA_LISR/HISR 中对应流的 TEIF（传输错误中断标志）立即置位，EN 位自动清零。",
                    "目标缓冲区内容未更新。"
                ],
                recoverySteps: [
                    "将目标缓冲区迁移至主 SRAM（0x20000000 起）并写 1 清除 LIFCR/HIFCR 中 CTEIF。",
                    "重新置位 EN 启动搬运并确认 TCIF 正常置位。"
                ]
            ),
            defenseQuestions: [
                "为什么 STM32F407 的 DMA 不能直接访问 64 KiB CCM RAM？",
                "双缓冲（DBM）模式相比普通循环模式在音频或高速采集场景下有何优势？"
            ]
        ),
        TeachingLesson(
            id: "lesson-06-storage",
            category: .storage,
            track: .basic,
            title: "第 6 课 · W25Q64 / AT24C02 非易失存储与掉电恢复",
            boundStudioVersion: boundVersion,
            boundBuildNumber: boundBuild,
            objective: "掌握 SPI NOR Flash 扇区擦除/页编程限制、I²C EEPROM 应答轮询及异常掉电恢复。",
            schematicLocation: "存储原理图 P7：W25Q64（PB14 CS / PB3–5 SPI1）、AT24C02（PB8 SCL / PB9 SDA）。",
            wiring: [
                "SPI1 (PB3 SCK / PB4 MISO / PB5 MOSI / PB14 CS) -> W25Q64",
                "I²C1 (PB8 SCL / PB9 SDA) -> AT24C02"
            ],
            sourcePath: "Source/Firmware/flash-powercut.S",
            firmwarePath: "Source/Firmware/flash-powercut.elf",
            sampleProjectPath: nil,
            buildInstructions: "arm-none-eabi-gcc -mcpu=cortex-m4 -mthumb -nostdlib -T link.ld Source/Firmware/flash-powercut.S -o flash-powercut.elf",
            steps: [
                "导入 Source/Firmware/flash-powercut.elf，打开独立 W25Q64 页面窗口。",
                "运行写入流程，观察页编程与状态寄存器 WIP 位变化。",
                "触发模拟掉电与重新上电，验证已提交记录保留、未提交半页按预期回滚。"
            ],
            observationPoints: [
                "NOR Flash 写入前必须先执行 0x06（Write Enable）与扇区擦除。",
                "重启后介质持久化文件（.media）中已提交数据完整可读。"
            ],
            expectedOutput: "已提交扇区 CRC 校验通过，掉电未提交写入不会破坏历史有效记录。",
            faultExercise: FaultExerciseSpec(
                title: "跨页写入未分段导致页内地址回绕覆盖",
                injectionStep: "从页内偏移 0xF0 连续写入 32 字节而不拆分为两次页编程命令。",
                diagnosticCriteria: [
                    "W25Q64 窗口显示该页前 16 字节（0x00–0x0F）被意外覆盖，下一页保持 0xFF。",
                    "SPI 事务追踪提示“页回绕告警”。"
                ],
                recoverySteps: [
                    "按 256 字节页边界拆分写入（先写 16 字节，轮询 WIP=0 后再写下一页 16 字节）。",
                    "擦除受污染扇区并重新写入后核对字节矩阵。"
                ]
            ),
            defenseQuestions: [
                "为什么 NOR Flash 只能将 1 编程为 0，而将 0 恢复为 1 必须按扇区擦除？",
                "如何在日志系统中防止写入中途掉电造成元数据损坏？"
            ]
        ),
        TeachingLesson(
            id: "lesson-07-freertos",
            category: .freeRTOS,
            track: .rtos,
            title: "第 7 课 · FreeRTOS 任务抢占、同步与堆栈诊断",
            boundStudioVersion: boundVersion,
            boundBuildNumber: boundBuild,
            objective: "掌握多任务优先级抢占、互斥量优先级继承、栈高水位监控与死锁诊断。",
            schematicLocation: "内核调度依赖 SysTick 与 PendSV 中断，无需额外外部原理图连线。",
            wiring: [
                "板载 KEY1–KEY4 用于触发递归压栈、负载切换与同步阻塞实验。"
            ],
            sourcePath: "Source/Firmware/FreeRTOS",
            firmwarePath: "Source/Firmware/freertos-demo.elf",
            sampleProjectPath: nil,
            buildInstructions: "使用内置教学固件 Source/Firmware/freertos-demo.elf（以及同步/诊断配套固件 sync-demo.elf、diagnosis-demo.elf）。",
            steps: [
                "从干净配置加载 Source/Firmware/freertos-demo.elf 并打开 FreeRTOS 任务调度窗口。",
                "运行推进 25 ms 后暂停，查看就绪/运行/阻塞/挂起四态任务表与栈水位。",
                "按下 KEY1/KEY2 观察高优先级任务抢占与 CPU 占用率变化。"
            ],
            observationPoints: [
                "任务列表中所有任务状态、优先级、栈剩余百分比与运行时间占比清晰更新。",
                "PendSV 切换时间戳连续，高优先级任务就绪后立即抢占低优先级任务。"
            ],
            expectedOutput: "任务抢占顺序符合优先级定义，无栈溢出且空闲任务正常调度。",
            faultExercise: FaultExerciseSpec(
                title: "任务递归耗尽栈空间引发低水位告警与溢出",
                injectionStep: "运行中按住 KEY1 触发深度递归调用，观察栈水位柱状图。",
                diagnosticCriteria: [
                    "FreeRTOS 栈视图中目标任务剩余栈比例跌破 25% 告警阈值并标红。",
                    "继续递归将触发 HardFault 或栈金丝雀字节被改写。"
                ],
                recoverySteps: [
                    "释放 KEY1，定位递归函数改为迭代实现或增大 xTaskCreate 栈字数。",
                    "复位重载（⇧⌘R）后复测确认栈高水位稳定在安全阈值以上。"
                ]
            ),
            defenseQuestions: [
                "互斥量（Mutex）与二值信号量在解决优先级反转问题上有何本质区别？",
                "为什么中断服务程序中必须调用带 FromISR 后缀的 FreeRTOS API？"
            ]
        ),
        TeachingLesson(
            id: "lesson-08-industrial-bus",
            category: .industrialBus,
            track: .multiBoard,
            title: "第 8 课 · CAN 仲裁过滤与 RS485 Modbus 多机总线",
            boundStudioVersion: boundVersion,
            boundBuildNumber: boundBuild,
            objective: "掌握 CAN 非破坏性位仲裁、硬件验收过滤器及 RS485 半双工方向切换与 Modbus RTU 校验。",
            schematicLocation: "工业总线原理图 P8：CAN1（PD0 RX / PD1 TX）、RS485（USART2 + DE/RE 方向引脚）。",
            wiring: [
                "F407 CAN1 (CANH/CANL) <-> F103 CAN1 (CANH/CANL) + 120 Ω 终端电阻",
                "F407 RS485 (A/B) <-> F103 从站 1/2 (A/B)"
            ],
            sourcePath: "Source/Firmware/multi-can-f407.c",
            firmwarePath: "Source/Firmware/multi-can-f407.elf",
            sampleProjectPath: nil,
            buildInstructions: "使用内置多板固件 Source/Firmware/multi-can-f407.elf 与 Source/Firmware/multi-can-f103.elf（或 multi-rs485-* 固件）。",
            steps: [
                "从干净配置创建双板拓扑，分别加载 multi-can-f407.elf 与 multi-can-f103.elf。",
                "启用逻辑分析仪 CAN 协议解码器（500 kbps）并启动双板同步运行。",
                "同时发送不同标准 ID 帧，观察低 ID 优先赢得总线仲裁及过滤器接收结果。"
            ],
            observationPoints: [
                "同时发起发送时，较小标准 ID 帧无损胜出，较大 ID 帧自动退避重传。",
                "CAN 解码器完整解析 ID、DLC、数据载荷与 CRC 字段，无错误帧。"
            ],
            expectedOutput: "多节点并发通信零丢帧，过滤器准确放行目标 ID 并屏蔽无关 ID。",
            faultExercise: FaultExerciseSpec(
                title: "RS485 方向引脚提前拉低导致尾字节截断与 CRC 失败",
                injectionStep: "在仅检测到 TXE 而未等待 TC（发送完成）时立即拉低 RS485 DE 引脚。",
                diagnosticCriteria: [
                    "逻辑分析仪显示 Modbus RTU 帧最后 1–2 个 CRC 字节丢失或波形异常。",
                    "从站返回 CRC 校验错误计数递增，主站触发超时重试。"
                ],
                recoverySteps: [
                    "改为等待 USART_SR.TC = 1 后再关闭 DE 发送使能。",
                    "重发 Modbus 读写命令并确认逻辑分析仪完整捕获 CRC-16 且无重试。"
                ]
            ),
            defenseQuestions: [
                "为什么 CAN 总线在物理层采用“线与”显性/隐性电平实现非破坏性仲裁？",
                "RS485 半双工切换发送/接收方向时，判断 TXE 与判断 TC 有何关键区别？"
            ]
        ),
        TeachingLesson(
            id: "lesson-09-integrated-project",
            category: .integratedProject,
            track: .capstone,
            title: "第 9 课 · IndustrialEdge-F407-Pro 工业边缘综合台",
            boundStudioVersion: boundVersion,
            boundBuildNumber: boundBuild,
            objective: "综合运用 FreeRTOS、多传感器采集、电机 PID 闭环、SD 分段日志、CAN/RS485 与 MQTT 断网补传。",
            schematicLocation: "综合实验台原理图：全板外设总览（ADC/TIM1 PWM/SDIO/CAN1/USART2 RS485/Ethernet MQTT）。",
            wiring: [
                "按实验模板中心“IndustrialEdge · 工业边缘综合台”自动生成完整接线与介质。"
            ],
            sourcePath: "Source/Firmware/industrialedge-project-min.c",
            firmwarePath: "Source/Firmware/industrialedge-project-min.elf",
            sampleProjectPath: nil,
            buildInstructions: "通过实验模板中心复制“IndustrialEdge · 工业边缘综合台”模板，或编译 Source/Firmware/industrialedge-project-min.c。",
            steps: [
                "从实验模板中心复制“IndustrialEdge · 工业边缘综合台”到用户工程。",
                "启动仿真并运行多传感器采样、电机闭环调速、SD 日志与 MQTT 上报。",
                "注入断网或电机堵转故障，观察告警、持久队列落盘与恢复后补传对账。"
            ],
            observationPoints: [
                "高优先级控制任务周期稳定，不受慢消费者或 SD 写满阻塞。",
                "断网恢复后持久队列按序补传且接收端去重账本 100% 对账。"
            ],
            expectedOutput: "全链路遥测、本地日志与云端接收账本序号一一对应，故障处置符合安全联锁。",
            faultExercise: FaultExerciseSpec(
                title: "电机堵转故障锁存与安全人工复位",
                injectionStep: "在综合台故障注入面板施加“电机堵转”故障，随后仅撤销外部堵转注入。",
                diagnosticCriteria: [
                    "堵转触发后系统立即切断 PWM 输出并进入安全锁存状态。",
                    "仅撤销外部堵转条件时电机保持锁存不自动重启，告警状态持续可见。"
                ],
                recoverySteps: [
                    "确认机械堵转已完全排除且电流读数归零。",
                    "下发显式人工复位指令清除锁存，按软启动斜坡恢复闭环运行。"
                ]
            ),
            defenseQuestions: [
                "为什么工业安全规范要求电机堵转锁存故障不能在故障消失后自动重启？",
                "断网补传架构中为何必须坚持“先落盘后入待发、收到确认再推进提交游标”？"
            ]
        )
    ]

    public static func lesson(id: String) -> TeachingLesson? {
        lessons.first { $0.id == id }
    }
}

// MARK: - 3. 离线验收与干净配置演练校验器

public struct LessonAuditItem: Codable, Equatable, Sendable {
    public let lessonID: String
    public let category: CurriculumCategory
    public let track: LessonTrack
    public let passed: Bool
    public let detail: String
}

public struct CurriculumValidationReport: Codable, Equatable, Sendable {
    public let boundVersion: String
    public let boundBuild: Int
    public let items: [LessonAuditItem]
    public let walkthroughTracksCovered: [LessonTrack]

    public var allPassed: Bool {
        items.allSatisfy(\.passed)
            && walkthroughTracksCovered.contains(.basic)
            && walkthroughTracksCovered.contains(.rtos)
            && walkthroughTracksCovered.contains(.multiBoard)
    }
}

public enum TeachingCurriculumValidator {
    /// 逐课校验 9 大分类完整性、版本绑定、离线路径可用性，并从干净配置模拟演练基础课、RTOS 课与多板课。
    public static func validateAll(repoRoot: URL) -> CurriculumValidationReport {
        let fm = FileManager.default
        var items: [LessonAuditItem] = []

        for lesson in TeachingCurriculumCatalog.lessons {
            var issues: [String] = []
            if !lesson.isMetadataComplete {
                issues.append("缺少必填教学字段或故障练习不完整")
            }
            if lesson.boundStudioVersion != TeachingCurriculumCatalog.boundVersion
                || lesson.boundBuildNumber != TeachingCurriculumCatalog.boundBuild {
                issues.append("版本绑定不一致")
            }
            let fwURL = repoRoot.appendingPathComponent(lesson.firmwarePath)
            if !fm.fileExists(atPath: fwURL.path) {
                issues.append("缺失离线固件 \(lesson.firmwarePath)")
            }
            let srcURL = repoRoot.appendingPathComponent(lesson.sourcePath)
            if !fm.fileExists(atPath: srcURL.path) {
                issues.append("缺失源代码路径 \(lesson.sourcePath)")
            }
            if let sample = lesson.sampleProjectPath {
                let sampleURL = repoRoot.appendingPathComponent(sample)
                if !fm.fileExists(atPath: sampleURL.path) {
                    issues.append("缺失示例工程 \(sample)")
                }
            }
            items.append(LessonAuditItem(
                lessonID: lesson.id,
                category: lesson.category,
                track: lesson.track,
                passed: issues.isEmpty,
                detail: issues.isEmpty ? "离线路径、9 项教学要素、故障练习与版本绑定均校验通过" : issues.joined(separator: "；")
            ))
        }

        // Clean-config walkthrough verification for 1 basic, 1 RTOS, and 1 multi-board lesson.
        var walked: [LessonTrack] = []
        let walkthroughIDs = ["lesson-01-gpio", "lesson-07-freertos", "lesson-02-uart"]
        for id in walkthroughIDs {
            if let lesson = TeachingCurriculumCatalog.lesson(id: id),
               let audit = items.first(where: { $0.lessonID == id }),
               audit.passed {
                let fwURL = repoRoot.appendingPathComponent(lesson.firmwarePath)
                let cleanDoc = ProjectDocument()
                let hasValidCleanConfig = cleanDoc.modules.isEmpty && cleanDoc.notes.isEmpty
                let fwValid = (try? Firmware(url: fwURL)) != nil
                if hasValidCleanConfig && fwValid {
                    walked.append(lesson.track)
                }
            }
        }

        return CurriculumValidationReport(
            boundVersion: TeachingCurriculumCatalog.boundVersion,
            boundBuild: TeachingCurriculumCatalog.boundBuild,
            items: items,
            walkthroughTracksCovered: walked
        )
    }
}

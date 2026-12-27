# STM32F407 Studio v1.1.0 · Build 188 · 源码构建

Apple Silicon / macOS 27+ / SwiftUI、WKWebView 和 Renode 1.17.1。随包的《使用说明》列出仿真范围、操作步骤与引脚，Modules 目录内提供 JSON 接线模板。

使用 Xcode 27 或更高版本构建正式应用，最低系统为 macOS 27。版本号和构建号分别读取 VERSION 和 BUILD_NUMBER，打包脚本同时复制仓库根目录的 Modules。请保留目录结构。

打包时用 Scripts/build-fixture.py 从 Firmware/dma-demo.S 直接生成应用内的 dma-demo.elf。传给 stm32-lab-check 时使用 --dma，测试 DMA 数据、中断与逻辑分析仪测量。

## 源码入口

- LabCore/Modules 处理 JSON 与一次性迁移，Wiring 负责接线和引脚角色，Projects 处理实验工程。VirtualLab/Workspace 管理布局、工具栏和工程操作。
- 测试包含所有 Modules 模板、冲突、旧配置与工程包。smoke-ui.sh 在两个外观下启动应用，检查三维桥接、实验资源、页面切换及多窗口。

- Sources/VirtualLab 负责主工作台、板卡和仪器窗口、模块配置、总线面板与 3D 交互桥。
- Sources/LabCore 提供固件解析、Renode 会话、原理图和平台模型。
- Model 生成 GLB 和单文件离线查看器。已生成的 HTML 随源码提供，构建应用无需重新生成。
- Firmware 包含按键与串口示例、显示与存储示例、超声波和双 RGB 与舵机示例，ADC1 光敏与 MQ-2 示例，以及各自的 Thumb 汇编源文件。

- Assets/AppIcon.png 是应用图标原稿。打包脚本用 macOS 的 sips 和 Python 3 生成多尺寸 AppIcon.icns。

## 构建及验收

在 Source 目录执行以下命令。打包脚本将已签名的应用放在 Build 目录，最后一个脚本启动界面检查。仿真测试使用临时介质。

```sh
swift build -c release
swift test -c release
swift run stm32-lab-check --self-test Firmware/board-fixture.elf
swift run stm32-lab-check /Applications/Renode.app Firmware/board-fixture.elf --fixture
swift run stm32-lab-check /Applications/Renode.app Firmware/peripheral-demo.elf --peripherals
swift run stm32-lab-check /Applications/Renode.app Firmware/lesson-demo.elf --lessons
swift run stm32-lab-check /Applications/Renode.app Firmware/analog-demo.elf --analog
swift run stm32-lab-check /Applications/Renode.app Firmware/freertos-demo.elf --freertos
bash Scripts/package-app.sh
bash Scripts/smoke-ui.sh "Build/STM32F407 Studio.app"
```

更新示例时可运行 python3 Scripts/build-fixture.py 或 python3 Scripts/build-fixture.py Firmware/peripheral-demo.elf Firmware/peripheral-demo.S。生成三维资产的 Python 脚本需要 Pillow 和 NumPy。


## SmartLock 离线页回归

从 Source 目录运行 `node Tests/Headless/smartlock-startup.test.js`（Node 18+）。如有 Python Playwright 与 Chromium，可另跑 `python3 -B Scripts/check-smartlock-browser.py --chromium /usr/bin/chromium`，使用 Playwright 自带浏览器时省略路径参数。浏览器上下文断网，直接载入 HTML 内容并向输入控件传入合成文件。覆盖两份 25 列表、17 列时间轴、截断、损坏输入、返回后参照保留、浅深色以及窄屏与打印样式的水平溢出检查。仍需在 Mac 验证 Safari 本地文件、系统对话框和实际分页。

## Linux 命令行与 SmartLock

Linux 下 SwiftPM 构建 LabCore、stm32-lab-check 和测试。首次构建需要下载 Apple Swift Crypto 3.12.3 及依赖，用于与 macOS 相同的 SHA-256 校验。macOS 继续使用系统 CryptoKit 和 ImageIO，不引入网络包。Linux 可核对 LCD 显存和色带，PNG 编码与原生窗口需在 Mac 上验收。Renode 进程需可写的 HOME 和临时目录。

在 Source 下执行，R 指向完整 Linux 安装的可执行文件。自检从仓库根目录启动，以便定位 Modules。

```sh
R=/path/to/renode
swift build --product stm32-lab-check
swift test --filter SmartLock
H="$PWD/.build/debug/stm32-lab-check"
(cd .. && "$H" --self-test Source/Firmware/board-fixture.elf)
"$H" --smartlock "$R" --voice normal
python3 Scripts/check-smartlock-arguments.py "$H"
bash Scripts/check-smartlock.sh "$H" "$R"
python3 Scripts/check-smartlock-voice.py "$R"
```

共享 Linux 主机负载高时可在执行前设置 `export STUDIO_RENODE_TIMEOUT_SCALE=6`。默认倍率为 1，整数限 1 到 6，只改变宿主等待时间。固件运行时长和 BUSY 超时都按原虚拟时间计算。

没有 Swift 时可单独执行最后一行。它直接调用 Renode，检查四种反馈与两次外设复位。脚本读取仓库内置的合成 ELF。重建语音探针使用 `bash Scripts/build-smartlock.sh --voice-only`，需要 arm-none-eabi-gcc。完整场景与边界见[SmartLock 说明](../docs/smartlock/README.md)。

### F401 启动对照

`python3 Scripts/compare-smartlock-startup.py "$H" "$R" project.axf project.hex` 使用同一对本机文件对照未接入、手动 PC4 和四种 NV400F 反馈。参见[输入要求与列说明](../docs/smartlock/README.md#本地启动对照)。仅输出观测摘要。加 `--pins` 可以额外记录 PB4、PB3 的末态 MODER/AFRL 字段，供离线对照页读取。使用 `--mux-time` 输出含这两列及全程复用统计的 25 列表格，可[按同名场景对照两次运行](../docs/smartlock/README.md#离线查看场景差异)。

### F401 内部通道

指定外部固件时使用 `"$H" --smartlock "$R" project.hex --observe-io` 可查看 TIM3 CH1、TIM2 CH2 的末态、边沿数、高电平时长、同时为高的时长、USART2 TX 累计字节数及 PB4/PB3 的复用变化、匹配时间和匹配期间的通道高电平时间。默认关闭。见[观测边界](../docs/smartlock/README.md#只读观测内部通道)。

```sh
# 使用应用附带的双定时器探针，无需本地编译固件
"$H" --smartlock "$R" --signals continuous
"$H" --smartlock "$R" --signals stopped
"$H" --smartlock "$R" --signals matched
"$H" --smartlock "$R" --signals gpio
"$H" --smartlock "$R" --signals mismatch
"$H" --smartlock "$R" --signals switching
# 导出复用变化与汇总，文件名必须未被占用
SMARTLOCK_MUX_CSV=switching.csv "$H" --smartlock "$R" --signals switching
# 仅重建上述六份探针时运行 bash Scripts/build-smartlock.sh --signals-only
# 使用 Arm GCC 临时构建教学固件，对比九组实验开关观测前后的启动结果，逐行检查复用 CSV
python3 Scripts/check-smartlock-io.py "$H" "$R"
# 使用 Renode 监视器独立检查计时、通道隔离及复位
python3 Scripts/check-smartlock-signals.py "$R"
```

### 旧板对照

从任意目录指定脚本、辅助工具和完整 Renode 安装的路径。以下示例沿用 Source 下的 H 与 R。默认串行执行全部四组，出现非零退出码时停止。可重复指定 --group。F401 的 33 个冷启动场景仍单独使用 check-smartlock.sh。

```sh
python3 Scripts/check-legacy-boards.py "$H" "$R" --group core
python3 Scripts/check-legacy-boards.py "$H" "$R" --group examples
python3 Scripts/check-legacy-boards.py "$H" "$R" --group storage --group rtos
```

| 分组 | 检查内容 |
|---|---|
| core | 自检、F103 启动与外设、F407 板卡与仪器、双板串口 |
| examples | F407 板载外设、课程模块和模拟量 |
| storage | F407 NOR 基础、保护、分页、擦除、跨页、高容量与断电 |
| rtos | F407 内核与任务事件 |

storage 使用 Clang 的 ARM 交叉编译能力，在临时目录重建五个汇编示例。其他各组使用已有 ELF。此脚本不构建 GUI，不修改原固件，不触发发布。Linux 共享主机建议分组串行复测，避免多个 Renode 和 Swift 编译争用 CPU。

## 虚拟仪器检查

```bash
swift build --product stm32-lab-check
.build/debug/stm32-lab-check /Applications/Renode.app Firmware/board-fixture.elf --instruments
.build/debug/stm32-lab-check /Applications/Renode.app Firmware/trace-bench.elf --instrument-benchmark
```

同一命令也可在 Linux Swift 6 和 Renode 1.17.1 上运行，将 Renode 路径换为 Linux 的 `renode` 可执行文件。测试自动使用同目录的课程、模拟量和外设示例。macOS 的应用构建执行 `bash Scripts/package-app.sh`。

压力固件在 PD12 产生 50 kHz PWM。检查确认每虚拟秒的事件数，并报告关闭／开启采集的主机耗时与预览延迟。

## Build 36

`Firmware/flow-demo.S` 由打包脚本生成 flow-demo.elf。运行 `stm32-lab-check <Renode.app> <flow-demo.elf> --flow` 检查双路 TX、SRAM 复制、DBM RX、HT/TC 中断和边界哨兵。串口 DMA 与 IDLE 的单缓冲回归仍使用 --idle。

## Build 37

打包后可直接使用应用内的验收程序。以下两组检查分别覆盖双串口半满与写满的 IDLE 观察时间、CSV 筛选，以及双缓冲切换后的活动缓冲区与剩余长度。

```sh
contents="Build/STM32F407 Studio.app/Contents"
"$contents/Helpers/stm32-lab-check" /Applications/Renode.app "$contents/Resources/idle-demo.elf" --idle
"$contents/Helpers/stm32-lab-check" /Applications/Renode.app "$contents/Resources/flow-demo.elf" --flow
```

## Build 38

复用上方 `--idle` 命令。USART1 先接收 8 B、20 B，再发送 255 B 的读保持寄存器响应。长帧推进 10 ms 时应仍在接收，继续推进至 30 ms 后预期共搬运 283 B、回绕 17 次、NDTR 为 5，按接收顺序计算的 CRC-16 为 `0x8AA4`。接着向两路分别发送截断用的 257 B 数据和校验失败的 8 B 数据，检查筛选导出、拒收计数与两个 SRAM 边界哨兵。

```sh
swift test -c release --filter IdleCaptureTests
```

[IdleCaptureTests](Tests/LabCoreTests/IdleCaptureTests.swift) 另覆盖旧快照、同时间帧序、数据流切换、满 32 帧的覆盖计数、缺失字段及畸形输入。时间轴事件 CSV 与 IDLE 帧 CSV 分别由 `DMAFlow` 和 `SerialDMAState` 生成。

## Build 39

运行 --flow 检查双缓冲 20 B 的帧事件区间与 DMA2 Stream2 时间轴一致。--idle 核对 255 B 跨 16 次重装，并排除另一个串口的活动。IdleTimelineTests 覆盖相同时间戳、仅 IDLE、跨流、旧记录、序号异常、覆盖和 CSV 字段。

## Build 40–41

--flow 和 --idle 会把每个地址最后一次写入的字节与对应 SRAM 快照比较。运行两种速率的并行实验可使用下列命令。

~~~sh
"$contents/Helpers/stm32-lab-check" /Applications/Renode.app "$contents/Resources/rates-demo.elf" --rates
~~~

两路同时注入 20 B，10 ms 检查快端 IDLE 与慢端部分进度，30 ms 检查慢端 IDLE、两个 NDTR 与独立 ISR 计数。

## Build 42–43

--flow 在 1 ms 比较两路发送进度，在 5 ms 对照写入 DR 的字节与独立 UART 输出。第二项检查使用 K1 让固件依次改变 DMAT 和 CHSEL，检查重装、清标志与恢复。

~~~sh
"$contents/Helpers/stm32-lab-check" /Applications/Renode.app "$contents/Resources/tx-gate-demo.elf" --tx-gate
~~~

## Build 44

--tx-gate 在第四次按键后读取双路历史，核对三次已结束的传输与一次正在等待的启动，检查 CH3、缺失的首字节时间、DMAT 等待时长和固定地址串口的独立记录。TransmitHistoryTests 验证 32 次上限、截断、异常时间及 CSV。

## Build 45

--idle 继续发送 2048 B，核对 128 次回绕、首段预览、尾部 SRAM、时间轴部分覆盖及旧帧事件全部丢弃。--tx-gate 追加十轮按键操作，验证 34 次启动仅保留最近 32 次，另一串口历史保持不变。

## FreeRTOS 实验固件

仓库随附 [freertos-demo.elf](Firmware/freertos-demo.elf)，构建 Mac 应用无需额外下载内核。示例采用 ARMv7-M 整数上下文端口，三个应用任务通过 PC4、PC5、PC6 驱动板载灯。软件浮点编译，未启用浮点上下文切换。源文件、链接脚本和 [MIT 声明](Firmware/FreeRTOS/LICENSE-FreeRTOS.txt) 位于 [Firmware/FreeRTOS](Firmware/FreeRTOS/)。

重建固件时在 Source 目录执行以下命令。需要 ARM GNU 工具链和 newlib。构建脚本会覆盖示例 ELF，保留符号表以供调试。

```sh
git clone https://github.com/FreeRTOS/FreeRTOS-Kernel.git ../FreeRTOS-Kernel
git -C ../FreeRTOS-Kernel checkout --detach dbf70559b27d39c1fdb68dfb9a32140b6a6777a0
bash Firmware/FreeRTOS/build.sh ../FreeRTOS-Kernel
swift test -c release --filter RTOSTests
```

[StudioTrace.c](Firmware/FreeRTOS/StudioTrace.c) 使用 784 B 静态 RAM。记录区前四个小端字依次为 FRT1、Tick 频率、累计切入次数、写入标志。每条记录含六个字，依次为 Tick、TCB、切入时优先级和 12 字节任务名。序号从 1 开始，物理槽位为 `(序号 - 1) % 32`。写入标志为 1 时拒绝采集。累计次数达到 UINT32_MAX 时停止记录，需重启会话。解码与边界测试见 [RTOS.swift](Sources/LabCore/RTOS.swift) 和 [RTOSTests.swift](Tests/LabCoreTests/RTOSTests.swift)。

<a id="studio-tasks"></a>

## Build 47 · 内核任务目录

若要在自有固件中显式登记任务表，将 [StudioTasks.h](Firmware/FreeRTOS/StudioTasks.h) 与 [freertos_tasks_c_additions.h](Firmware/FreeRTOS/freertos_tasks_c_additions.h) 放在 tasks.c 可搜索到的头文件目录，在 FreeRTOSConfig.h 末尾包含 StudioTasks.h。参照[示例配置](Firmware/FreeRTOS/FreeRTOSConfig.h)，启用 INCLUDE_vTaskSuspend 以使用挂起和恢复。保留 pxCurrentTCB、studioTasks 等符号，完整重编内核。已有任务创建、删除钩子或内核扩展头时，请先合并，避免覆盖原逻辑。任务目录与切入历史可以单独接入，内核切入记录仍需 StudioTrace。普通固件可用 [PendSV 追踪](../使用说明.md#rtos-watch)。

FTM1 使用 144 B RAM。前 20 个字给出格式、容量、写入标志、任务控制块大小、名称和状态字段偏移、通知范围及内核列表地址。后 16 个字登记当前任务指针。布局由编译器生成，创建与删除时更新。窗口只在暂停后读取已验证的 RAM 范围。状态判断参考 FreeRTOS-Kernel V11.1.0 的 eTaskGetState，区分挂起与无限期等待。

支持单核、32 位目标，TCB 最多 4096 B、任务名称最多 256 B、通知槽最多 64 个、优先级最多 256 级。任务目录不改变旧的 FRT1 记录布局。详见 [RTOSTasks.swift](Sources/LabCore/RTOSTasks.swift) 与[操作步骤](../使用说明.md#rtos-tasks)。

<a id="studio-stacks"></a>

## Build 48 · 任务栈记录

在上面的任务目录基础上，参照 [FreeRTOSConfig.h](Firmware/FreeRTOS/FreeRTOSConfig.h) 在包含 StudioTasks.h 前启用以下配置，保留 studioTasks 和 studioStacks 符号，完整重编内核和应用。未接入栈记录的固件仍可使用原有功能。

```c
#define STUDIO_TASK_STACKS 1
#define configRECORD_STACK_HIGH_ADDRESS 1
#define INCLUDE_uxTaskGetStackHighWaterMark 1
```

本次验证针对单核 FreeRTOS-Kernel V11.1.0 和向低地址增长的 32 位 Cortex-M 栈。创建返回钩子依赖该版本 xTaskCreateStatic 和 xTaskCreate 的局部变量。移植时先检查已有钩子和内核源码。FST1 另占 212 B RAM，5 个头字段记录标识、填充值、字宽、pxTopOfStack 偏移和对齐字节数，随后 16 组按 FTM1 槽号记录低地址、对齐后的初始栈顶和创建时的字数。若创建函数尚未返回或创建路径没有登记长度，窗口将该项列为缺失。

[读取逻辑](Sources/LabCore/RTOSStacks.swift) 在暂停并打开任务栈页时校验地址、长度、对齐和区域重叠，再读取栈内容。示例由 Sensor 周期采集 Beacon 的 uxTaskGetStackHighWaterMark，验收程序在稳定时段独立核对。填充值扫描可能低估未写入的空间。详见[任务栈实验](../使用说明.md#rtos-stacks)。

<a id="studio-runtime"></a>

## Build 49 · 运行时间统计

示例使用固定的 FreeRTOS-Kernel V11.1.0 单核端口。先接入 StudioTasks 和 StudioTrace，再参照 [FreeRTOSConfig.h](Firmware/FreeRTOS/FreeRTOSConfig.h) 启用 configGENERATE_RUN_TIME_STATS，设置 configRUN_TIME_COUNTER_TYPE 为 uint64_t，并在包含 StudioTrace.h 前定义 STUDIO_RUNTIME_HZ 为计数器每秒的计数。提供从零递增的 portGET_RUN_TIME_COUNTER_VALUE 和初始化宏 portCONFIGURE_TIMER_FOR_RUN_TIME_STATS。合并已有的切入、切出钩子，完整重编并保留 studioRuntime 和 studioTasks 符号。未接入统计的 ELF 仍可按原能力使用。

[示例时钟](Firmware/FreeRTOS/main.c) 在固定 72 MHz SysTick、1000 Hz Tick、不启用 tickless 的条件下，用 Tick 钩子累计整周期，读取 VAL 与挂起状态补齐周期内计数。示例假定不会长时间屏蔽 SysTick。实际工程请提供与时钟、端口和低功耗策略匹配的独立单调计数器。计数频率与系统 Tick 频率分开展示。

[扩展头](Firmware/FreeRTOS/freertos_tasks_c_additions.h) 发布 96 B 的 RUS1。头部 8 个小端字依次为标识、写入标志、频率、ulRunTimeCounter 偏移、内核空闲任务地址、ulTotalRunTime 低字与高字、结算 Tick。随后 16 个任务代次按 FTM1 同槽排列。读数截至最近一次完整切换，暂停时不调用目标函数。[解码器](Sources/LabCore/RTOSRuntime.swift) 校验目录和计数范围，保留未归属时间。复测见 [K2 对照实验](../使用说明.md#rtos-cpu)。

<a id="studio-queues"></a>

## Build 50 · 消息队列

在任务目录基础上，启用 INCLUDE_xTaskGetCurrentTaskHandle，在 FreeRTOSConfig.h 末尾包含 [StudioQueues.h](Firmware/FreeRTOS/StudioQueues.h)，编译 [StudioQueues.c](Firmware/FreeRTOS/StudioQueues.c) 和内核 queue.c，保留 studioQueues、studioTasks 等符号，完整重编。已有队列钩子时先合并。可在创建成功后调用 `studioQueueName(handle, "Samples")` 设置名称，最多记录 12 字节。未接入时仍可使用原有功能。

支持 FreeRTOS-Kernel V11.1.0 单核、32 位指针和 Tick、普通非零宽度消息队列。FQU1 占 576 B，包含 16 字布局头、4 个 8 字登记槽和 16 个 6 字事件。布局偏移由 queue.c 编译器计算，代次用于隔离句柄复用。事件覆盖任务上下文的收发、等待、失败、队首插入与覆盖，Build 131 内置教学固件可记录窥视、FromISR 操作和异常号。未记录复位操作。队列面板点「扩展队列实验」触发 K3+K4 并推进 25 ms，可查看 Chars、Pointers 和 Mailbox。信号量与互斥锁不在此页显示。

[Swift 解码器](Sources/LabCore/RTOSQueues.swift) 只在暂停且选中队列页时读取。队列最多 256 条、每条最多 64 B、总存储最多 4096 B。超限或布局损坏时本页拒绝读取。校验 SRAM 或 CCM 地址、对象大小与区域重叠后，按 pcReadFrom 的下一槽起读，最多分两段读取有效消息。等待方通过 TCB 的事件容器与内核列表地址关联，不沿链表指针追踪。参见[K3、K4 对照实验](../使用说明.md#rtos-queues)。

## Build 50.1 · 不加钩子读取普通固件

[使用自己的 AXF 或 ELF](../使用说明.md#rtos-auto)。已有 Studio 目录优先。没有目录时，[RTOSDebugInfo](Sources/LabCore/RTOSDebugInfo.swift) 从 32 位 ELF 的符号和 DWARF 2–4 读取固定字段布局，[RTOSAutomatic](Sources/LabCore/RTOSAutomatic.swift) 验证就绪、延时和挂起链表的节点、归属、优先级及结束标记。仅在暂停时读 SRAM 和 CCM，不写固件。上限 16 个任务，按名称检查至多 64 个队列句柄候选，列出至多 4 个普通队列。自动识别不提供任务创建代次、栈高水位或历史事件。

手动采样默认推进 80 × 250 µs，其他三档见[采样对照](../使用说明.md#rtos-windows)。没有 xIdleTaskHandle 或单元素 xIdleTaskHandles 时仅展示各地址样本比例。采样与真实事件分别导出。结构信息无法确认时保留基础快照，避免猜测偏移。

[回归固件源码](Firmware/PlainRTOS/main.c) 使用 FreeRTOS-Kernel V10.5.1，构建脚本和内核提交见[独立工作流](../.github/workflows/plain-rtos.yml)。在 Source 下执行 swift test -c release，并将 Firmware/PlainRTOS/plain.axf 与 --plain-rtos 传给 LabCheck，检查任务、队列消息 407、保存的 SP、只读刷新和离散采样。该固件由 GCC 生成，不能代表所有 Keil 编译器配置。

## Build 51 · FreeRTOS 同步对象

[独立示例](Firmware/SyncRTOS/main.c) 和 [构建工作流](../.github/workflows/sync-rtos.yml) 使用 V10.5.1、GCC、DWARF 3。示例开启 configUSE_TRACE_FACILITY 保留队列类别，不依赖 Studio 钩子。运行 stm32-lab-check 时传入 Renode.app、Firmware/sync-demo.elf 和 --sync-rtos。[按键与状态对照表](../使用说明.md#rtos-sync)列出可重复的验证过程。

[同步快照](Sources/LabCore/RTOSSync.swift) 仅在请求同步页时读取。通过具名全局句柄和 DWARF 布局识别对象，验证 SRAM 或 CCM 边界，按 TCB 的 xEventListItem 容器匹配等待者并核对人数。互斥锁检查持有者与可用计数，比较持有者的 uxBasePriority 和 uxPriority。事件组读取低 24 位及等待者的控制位，通知按任务和槽位展示。不能从一次暂停确定完整历史，也不能仅凭升优先级判断是哪一把锁触发了继承。内核布局或等待人数不一致时显示提示。

## Build 52 · 任务诊断

[独立固件](Firmware/Diagnosis/main.c) 使用单核 V10.5.1。运行 stm32-lab-check 时传入 Renode.app、Firmware/diagnosis-demo.elf 和 --diagnosis。[实验操作](../使用说明.md#rtos-diagnosis)覆盖等待时间、循环和堆回收。

[等待分析](Sources/LabCore/RTOSDiagnosis.swift)按 TCB 地址合并快照。每个任务至多等待一个对象，冲突关系被排除。从访问路径中截取重复节点以后的环，排除入环路径。[堆分析](Sources/LabCore/RTOSHeap.swift)在 ucHeap 的快照副本里顺序解码物理块，核对空闲链、总量和最低空闲值。只支持 8 字节对齐、8 字节块头且未编码指针的 heap_4。

## Build 53 · 诊断历史

[RTOSHistory](Sources/LabCore/RTOSHistory.swift) 由 LabSession 持有。只在请求诊断时追加可用快照，根据完整记录去重，以递增编号排序。JSON 格式标识为 STM32F407-Studio/rtos-diagnosis/1。字段 discarded 表示已覆盖数量，entries 保存编号和报告。堆块元数据包含首地址、大小与空闲标记。对照忽略剩余 Tick 的自然递减，保留到期 Tick、优先级、状态和依赖变化。见[操作步骤](../使用说明.md#rtos-history)。

## Build 54 · 离线回看

[离线窗口](Sources/VirtualLab/RTOSArchiveWindow.swift) 独立于 LabSession，后台读取并校验 JSON 后才更新界面。使用与采集时相同的等待环算法，检查记录序号、任务地址、持有者、堆块范围与总数。校验仅用于发现格式和内部一致性问题，无法证明文件来源。见[操作说明](../使用说明.md#rtos-replay)。

## Build 55 · 条件暂停

[RTOSScan](Sources/LabCore/RTOSScan.swift) 在同一 LabSession 中先读起点，再按 5 ms 步长推进至多 24 次。条件与资源可见性分开判断，缺失证据不能说明争用已解除。每次可用采集都通过现有诊断历史保存。锁集合变化或必要字段缺失时中止。参见[条件暂停实验](../使用说明.md#rtos-scan)。

## Build 56 · 固件检查

[RTOSInspection](Sources/LabCore/RTOSInspection.swift) 仅分析已导入文件，复用实际采集路径的 RTOSSymbols 和 automaticLayout()，不创建 Renode 会话。检查结果描述静态前提，内核状态和链表仍须暂停后验证。测试覆盖无内核符号、仅地址采样、普通 DWARF、诊断实验和带记录的示例。见[检查说明](../使用说明.md#rtos-check)。

<a id="rtos-example-build"></a>
## Build 57 · 采集离线示例

在 Source 目录用 `STUDIO_DIAG_RENODE=/Applications/Renode.app bash Scripts/package-app.sh` 构建到空目录。脚本运行已签名的 stm32-lab-check 与同包 diagnosis-demo.elf，按八个检查点采集，在应用签名前将 FreeRTOS-Diagnosis.json 写入 Resources。未指定 STUDIO_DIAG_RENODE 时不会运行仿真，应用隐藏「内置示例」按钮。

用 `STUDIO_DIAG_EXPORT=/tmp/new-diagnosis.json` 配合检查器的 `--diagnosis` 可单独保存示例，目标文件必须尚不存在。写入后按普通历史文件的方式读回并比较八个报告。包内示例另在浅色和深色模式逐页渲染。见[操作说明](../使用说明.md#rtos-sample)。

## Build 58 · 只有内核符号时的任务地址

[地址汇总](Sources/LabCore/RTOSAddresses.swift) 仅用于普通固件已定位当前任务但无法取得任务表时。暂停地址与上次采样分开处理，按地址汇总命中和偏移，保留两个 Tick。检查器对 plain.axf 的临时副本隐藏 .debug_info 段名，保留内核符号和程序段，验证只读刷新、地址集合和 80 个采样点。详见[地址模式](../使用说明.md#rtos-address)。

## Build 59 · SPL 串口 DMA 回归

在 Source 目录运行下列命令。前两行生成和测试独立双串口固件。最后一行可用本地 Keil 工程的原始 AXF 验证 USART1 单次发送，不要求把工程复制进仓库。

```bash
python3 Scripts/build-fixture.py /tmp/spl-tx.elf Tests/Fixtures/spl-tx.S
swift run -c release stm32-lab-check /Applications/Renode.app /tmp/spl-tx.elf --spl-dual
swift run -c release stm32-lab-check /Applications/Renode.app "$KEIL_AXF" --spl-tx
```

将 KEIL_AXF 设为 12_STM32F407_DEMO_DMA 工程中 project/Objects/stm32f407.axf 的路径。[检查器](Sources/LabCheck/TransmitChecks.swift) 比较 2 ms 时的寄存器、DMA 预览、串口输出和时间轴。双串口测试另核对 USART2 的半字 CR3 读改写、SR/DR 清标志和单次 IDLE 帧。详见[使用说明](../使用说明.md#spl-dma)。

## Build 60 · 普通固件采样对照

[RTOSSampling.swift](Sources/LabCore/RTOSSampling.swift) 统一生成 80 个相对偏移。4 ms、20 ms 取各段末端。200 ms、2 s 按与 80 互质的步长 29 遍历段内相位，最后一点准确落在所选时长。LabSession 以相邻偏移差调用 advanceUS，采样完整后才替换本会话的两份结果。原始采样 CSV 保留三列。对照 CSV 的 bin_us 是每段宽度，delta_pp 是同一地址的样本占比变化，单位为百分点。

在 Source 下运行 swift test -c release --filter RTOSTests，再用 stm32-lab-check /Applications/Renode.app Firmware/PlainRTOS/plain.axf --plain-rtos 检查四档偏移、实际 Tick、两个周期任务与空闲任务、前后对照和新会话隔离。

## Build 61 · PendSV 写入追踪

[XYDTrace](Sources/LabCore/Resources/XYDTrace.cs) 按需监听一个经 ELF 校验的 RAM 字。仅接收 VECTACTIVE 为 14、两端 TCB 均为对齐 SRAM 或 CCM 地址的变化。暂停安装或移除自己的回调，不读取串口和其他有副作用的外设。TS1 环形记录最多 128 条。可选的 xTickCount 缺失时用 -1 编码。时间为 Renode 虚拟纳秒。

[RTOSTaskWatch](Sources/LabCore/RTOSTaskWatch.swift) 单独解码、校验、导出，不向 StudioTrace 或样本列表追加数据。仅当 PC 落在唯一、非空、范围有效的 vTaskSwitchContext 函数符号内时才标注。详见[操作步骤](../使用说明.md#rtos-watch)。

在 Source 下运行 swift test -c release --filter RTOSTests。用 stm32-lab-check /Applications/Renode.app Firmware/PlainRTOS/plain.axf --plain-rtos 核对 PendSV 中断时间范围、重新开始、无调试类型与采样隔离。再用 Firmware/sync-demo.elf --sync-rtos 验证同 Tick 多次切换。

## Linux headless 构建回归（Build 93 维护）

在仓库根目录运行，无需 Swift 或 Xcode。Debian/Ubuntu 依赖为 `clang binutils
python3-numpy python3-pil fonts-dejavu-core fonts-noto-cjk`；Python 至少 3.10。
使用安装了上述 Python 包的解释器，例如 `/usr/bin/python3`。

```sh
python3 -m unittest discover -s Source/Tests/Headless -v
python3 Source/Scripts/build-fixture.py /tmp/board-fixture.elf Source/Firmware/board-fixture.S
python3 Source/Model/build.py /tmp/studio-board-model
```

`STUDIO_CLANG` 可指定 Clang 可执行文件（单一路径，不含命令参数）。macOS 默认仍使用
`xcrun clang`。模型默认使用 Mac 原字体或 Linux DejaVu/Noto CJK；自定义字体可分别通过
`STUDIO_FONT_REGULAR`、`STUDIO_FONT_BOLD`、`STUDIO_FONT_NARROW`、`STUDIO_FONT_CN`
设置实际字体文件路径。字体影响烘焙标签的字形与 PNG，跨系统不承诺像素一致；不要用
Linux 生成物覆盖正式 Mac 包的资源。几何与 LED/按键标记会对照已有默认板模型验证。

这些测试实际编译 ARM ELF 并生成模型，检查容器、符号/行号、边界、三角形绕序、
离线嵌入和重复生成。它们不执行 ARM 固件，不替代 `swift test -c release`、Renode、
Xcode 原生窗口或实物板验收。详细证据见[夜间记录](../docs/development/nightly-20261220.md)。

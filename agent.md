# STM32F407 Studio 开发记录

面向使用者的版本变化见 [更新日志](CHANGELOG.md)。以下记录保留各阶段当时的开发与验证环境。

## v1.1.0 Build 188 · 2026-12-27

主线从 v1.0.0 快进至 SmartLock 开发提交 `5c55a2a`，同步源码版本、使用说明和维护入口，未创建发布标签。Linux 复用 Release 构建复测 562 项 Swift 测试、245 项离线自检、19 项参数检查和 NV400F 正常播放场景。其他回归与待验项见[版本说明](docs/releases/v1.1.0.md)和[云端交接](docs/development/smartlock-20261227.md)。

## v0.22.1 Build 100 · 2026-12-20

今后从 develop 开发，main 保留正式版。旧开发、迁移、夜间和发布分支已备份并废止。夜间的构建和模型校验已合入，构建器继续支持 Cortex-M3 与 Cortex-M4。更新传感器时必须保留读 SRAM 的 --sensor-burst 固件回归。命令和已知限制见[验收说明](docs/releases/v0.22.1.md)。

## v0.20.0–v0.22.0 Build 95–99 · 2026-12-19

多板入口为 BoardNetworkPane，工程的节点配置见 BoardNetwork。BoardTrial 在同一个 Renode 进程内创建多台机器。IndustrialPane 使用同一 LabWorker，在没有主会话时创建临时 IndustrialTrial。两个入口均不得自动执行打开的工程。IndustrialEdge 采样与转发复用 MotorTelemetry，补传使用历史快照。R2 仅作实验设计参考。见[操作、测试记录与限制](docs/releases/v0.22.0.md)。

## v0.20.0 Build 94 · 2026-12-19

从 9e09cf0 核对工业外设。工作台与联合测试共用 BoardOptions.attachModules。改动模块时在 Source 下运行 Scripts/check-industrial.py，保留 --joint 对响应失败和跨协议载荷的检查。[开发记录与验收边界](docs/releases/v0.20.0.md)。

## v0.8.0 · 独立工作台

2026-12-12，基于独立仓库 main 的 fbbaf7cb2c7d1b3a797de524ad01b78e947e34c5 开发。开发分支为 feature/v0.8.0-liquid-glass。

## 迁移与工作区

1. 核对旧数据。火焰、红外与旋转编码器原来只在内存中记录接线。将配置与校验提取至 LabCore，保留已有十类模板、LessonModules、XYDLesson 和 XYDTrace。
2. 备份 module-rack-v1 后验证并写入 module-rack-v2。三个新实例默认断开。新键存在即视为已迁移，包括用户主动删除全部模块的情形。损坏配置可从模块页导出修复。
3. 统一接线、运行时输入、虚拟时间和被动探针。引脚表展示占用者和常用复用关系。
4. 引入原生工具栏、三种布局、可隐藏导航及检查器，macOS 26 使用 SwiftUI 玻璃，旧系统使用 Material。
5. 工程包保存固件哈希、接线、布局、备注和仪器参数。分离两种仪器的显示设置，停止前归档原始波形。
6. 用 Source/VERSION 统一脚本与工作流版本，应用显示名改为 STM32F407 Studio，Bundle Identifier 保持不变。

## 实现顺序与决策

- 先核对 main、应用标识、旧 JSON 与默认接线。7926f39 把传感器和编码器接入模块列表，删除独立课程入口，保留十类已有模板及核心模型。火焰 PD4、红外 PD2 低有效，编码器 PE10/11/12 默认空闲高。遮挡脉冲和旋转四边沿都使用虚拟时间。
- 将引脚占用提取为角色。固件输出、外部驱动、模拟输入、总线、板载保留与被动探针分开检查。接线编辑、模板、旧配置和实验工程共用校验。保留后端单从机限制。
- 以单个工作台模型连接原生工具栏、侧栏、检查器和三种布局。三维桥接复用随包模型，增加视角、排针名称与接线高亮。无障碍模式降低背景材质和动态效果。仪器绘图区保持不透明。
- 引入 .stm32lab 文件包。清单保存固件哈希、板卡与串口配置，另外保存 modules.json、instruments.json、workspace.json、notes.md 和可选的 Firmware/firmware.axf。介质与工程分开存储。四个示例固件组合出八个实验入口。
- 0bed627 增加界面和仿真验收。示波器与逻辑分析仪分离配置，采集共用会话，冻结后可离线导出。寄存器只读，增加 TIM1–8、位域提示与变化高亮。串口按收发方向记录时间，定时发送使用主机时间。调度器优先处理用户操作，降低隐藏仪器的轮询频率。
- 发布前再次检查两个恢复路径。修复 v1 后完成待迁移步骤，修复 v2 时尊重已删除的实例。保存外部固件引用时再次核对内容，避免用失效引用替换原工程。

## 验证过程

1. [第一轮 Apple Silicon 构建](https://github.com/JuneXue24/STM32F407-Studio/actions/runs/48923428045) 完成 7 个单元测试、102 项核心及固件检查和打包签名验证。压力固件在一秒虚拟时间内记录到 100001 个 GPIO 事件。
2. [新增 UI 检查的首轮运行](https://github.com/JuneXue24/STM32F407-Studio/actions/runs/48923889089) 在启动环节超时，没有用这次产物发布。c01369f 改为用环境变量启动检查、激活应用、即时输出日志、超时时采样主线程，并将检查前置。[复验](https://github.com/JuneXue24/STM32F407-Studio/actions/runs/48924306466) 通过 macOS 26 双外观窗口检查。
3. 工作区脚本从签名应用加载三维模型，验证视角回传、内置资源、页面切换、两档窗口尺寸和两个独立窗口。在 macOS 15 使用同一压缩包复验 Material。脚本只核对状态与视图加载，无法判断每个像素或物理键盘组合键冲突。
4. 新增 Renode 检查覆盖输入空闲电平、红外脉冲、SW 按下和释放、多格反向编码、定时器读取、关闭后 CSV/VCD 导出。新增单元测试覆盖迁移修复、模板、冲突、固件重定位与原工程保护。命令见 [构建说明](Source/README.md)。
5. 发布仅使用测试通过的同一份压缩包。解压复查签名和 ZIP，校验 SHA-256，保留历史 v0.7.0。未在 macOS 14 真机逐页验收，未在同一台 Mac 对比两个版本的帧率和内存。虚拟信号发生器留待后续版本。

## v0.8.0 发布结果

2026-12-12 11:29（北京时间），[发布工作流](https://github.com/JuneXue24/STM32F407-Studio/actions/runs/48924736065) 成功。版本标签对应 [0bdde858](https://github.com/JuneXue24/STM32F407-Studio/commit/0bdde858c2b520d4c08188e0cbf067235f818389)。从远端重新拉取后的源码树与本地索引一致，Git tree 为 af7d26506fd166bbaaca9c42d0f9ab645de9a76c。此节为发布后追加记录。

| 验收项 | 结果 |
|---|---|
| Apple Silicon，Xcode 26.6 | Release 构建成功，9 个 XCTest 全部通过，覆盖 18 份 JSON、13 类模块 |
| Renode 1.17.1 与核心自检 | 110 项通过，包含原有回归与 8 项新增检查。PD2 遮挡两次边沿相差 12 ms，编码器正向三格再反向两格后固件记录为 1 |
| 仪器压力固件 | 50 kHz PWM 在一秒虚拟时间内采到 100001 个 GPIO 事件，本轮预览耗时 22.3 ms。单次 CI 结果仅用于回归 |
| 窗口与三维 | macOS 26 与 15 各用浅色、深色运行一次，每次通过 22 个检查点 |
| 分发完整性 | ZIP 解压、应用本地签名、发布前校验与 GitHub 资产摘要一致性检查均通过 |

[Mac 完整包](https://github.com/JuneXue24/STM32F407-Studio/releases/download/v0.8.0/STM32F407-Studio-0.8.0-Mac.zip) 共 9359047 字节。[SHA-256 文件](https://github.com/JuneXue24/STM32F407-Studio/releases/download/v0.8.0/STM32F407-Studio-0.8.0-Mac.sha256) 与压缩包放到同一目录后，运行以下命令。

```sh
shasum -a 256 -c STM32F407-Studio-0.8.0-Mac.sha256
```

期望摘要为 `aaf8dc1ff7658ba794b566ff916d793436dd37244c4da5cc14f6de8c3032105c`。

## 0.9.1 Build 15

BoardOverlay 共用排针投影与命中坐标。PinInspection 只读 MODER、IDR、ODR 和 AFR，PWM 复用已有课程模块解码。按窗口在悬停期间低优先级串行采样。板卡、模拟量、课程回归分别覆盖 PC4、PC0、PB10。

## 0.9.2 Build 16

中断记录默认关闭。XYDTrace 独立保存 256 条进入与返回事件，使用当前向量表、入口地址和活动异常号。仅在暂停时安装或移除自己的钩子。签名包内用 stm32-lab-check <Renode> irq-demo.elf --irq 验证软件挂起、嵌套、停止和重新记录。

## 0.9.3 Build 17

XYDADCRequest 在 Stream0 和 Stream4 间单选，调试不读 ADC_DR。dma4-demo.S 复用 dma-demo.S，编译时切换向量、流基址、清标志地址与 NVIC 位。两份固件分别执行 --dma，验证双通道、IRQ 和各流缓冲区隔离。

## 0.9.4 Build 18

BoardDock 的杜邦线模式复用 ModuleSpec.assignments 和 P1/P2 的投影，按 UUID 选择单个已启用模块，不改变仿真接线。WorkspaceCheck 覆盖 RGB、背面切换 PWM、移除模块与关闭图层。

## 0.9.5 Build 19

杜邦线常驻顶部工具栏，状态栏使用 Info.plist 的版本与构建号。RegisterHistory 按地址保留变化，额外轮询只读当前跟踪的 Register.all 条目。WorkspaceCheck 验证 PD12、PB10 定位和离开页面停止跟踪。

## 0.9.6 Build 20

TraceAnnotation 保留 GPIO 解码的 BitSample，硬件总线事务仅作单点标注。FrameBrowser 在冻结后定位选中条目。验收覆盖 SPI 四种模式、位序与片选、I²C 重复起始和 NACK、Renode 采样时间及签名应用的游标定位。

## v0.9.6 正式版 · Build 20

2026-12-13 将开发分支快进合并至 main。应用源码与 [6b52a21 的验证构建](https://github.com/JuneXue24/STM32F407-Studio/actions/runs/49044386989) 相同，21 项 Swift 测试和 181 项检查通过。正式包由 release/v0.9.6 重新构建，经双外观窗口测试、Renode 回归、签名复核及 SHA-256 校验后发布。保留 v0.8.0 供旧系统使用。

[正式发布工作流](https://github.com/JuneXue24/STM32F407-Studio/actions/runs/49045706931) 已通过。标签 v0.9.6 指向 062e806d6fbbf186954008c5cf9921c7a394bfa0。[GitHub Release](https://github.com/JuneXue24/STM32F407-Studio/releases/tag/v0.9.6) 的 ZIP 为 9,733,601 字节，GitHub 资产摘要与构建时的 SHA-256 一致，均为 `7e80e437ca85b789aeee6e8a15b0a406f627f9358e3a9716b28a5436bb50f7dd`。

## v0.10.1 Build 21
从 v0.9.6 主线增加存储器浏览、对比、导入备份和 SPI / I²C 通信记录。通过 StorageInspectorTests 验证搜索与镜像保护，PeripheralChecks 使用板载外设示例核对实际持久化字节与总线事务。开发分支不触发正式发布。

## v0.10.1 Build 22
W25Q64 使用 Renode 虚拟时钟完成写入和擦除，记录拒绝原因。nor-demo.S 用独立示例工程验证 SPI1 写使能、忙时拦截、区域保护与反转。运行 --nor 检查 SRAM、通信记录和镜像。状态寄存器不写入 BIN。

## v0.10.1 Build 23
新增两种写保护对照实验、SRP/SRL/QE 状态解释、EEPROM WP 及通信记录地址跳转。--protect 运行同一份 SPI1/I²C1 固件对照两种开关配置。示例使用 0x50，读回状态字从 SRAM 0x20000000 起连续保存。

## v0.10.2 Build 24
承接 0.10.1 Build 23，新增独立发生器、锯齿波、方波占空比、模拟周期估计、脉宽列表和游标定位。验证入口包括 TraceTimingTests、--analog 与双外观窗口检查。开发分支保留历史存储器功能，不触发正式版发布。

## v0.10.2 Build 25
新增 2048 点频谱、X-Y 同步轨迹、五帧余辉与多次采集叠加。验证包含 ScopeAnalysisTests、双外观画布渲染及 DMA 实验 PC0/PC1 采集。仅开发分支。

## v0.10.3 Build 26 · 固件调试
新增 C 示例、源码行定位、部分 Thumb 解码、内核寄存器对比及只读内存窗口。「运行到断点」每次最多检查 128 条指令，普通运行保持原有行为。

## v0.10.3 Build 27
源码行断点、进入、跳过、跳出、BL/BLX 调用跟踪、全局变量监视和确认后修改 RAM。增加 BL、B.W、PUSH、POP 解码和 C 函数调用示例。

## v0.10.3 Build 28
新增双栏源码调试窗口、F5/F10/F11 和 Shift+F11、RAM 条件断点、数组监视、同名监视项悬停提示和可选的命中冻结采集。共享源码与断点，保留原有嵌入式调试入口。

## v0.10.3 Build 29
新增 W25Q64 独立窗口、16×16 字节矩阵、块扇区页导航、全片差异定位、最后一次完成的编程前后对比和 SPI1 有效载荷查看。新增整页及回绕示例与 --pages 仿真验证。

## v0.10.3 Build 30
增加 W25Q64 软件 SPI 模式 0/3、擦除范围定位、虚拟时间推进、写入与读回校验，以及带相邻扇区对照的擦除实验。

## v0.10.3 Build 31
新增逐位时序、SPI 15 ms 采集、协议诊断、跨页预览与 300 B 连续读写实验。GPIO 实采与硬件 SPI 字节示意图分开标识。连续读保留至多 512 B。

## v0.10.3 Build 32
新增 AT24C02 独立窗口、8 B 分页、I²C 应答与随机读实验，区分地址不匹配、写忙与主机正常结束。W25Q64 可从指定地址逐字节对比快照与原始文件并定位首处差异。

## v0.10.3 Build 33
新增 W25Q64 30,000 B 实验、Flash 与 RAM 对比、文件和 RAM 差异 CSV、写入与擦除记录。SPI、I²C 增加循环定位异常。

## v0.10.3 Build 34
双串口独立切换 GBK 和 UTF-8，增加跨批次中文显示、128 KiB 原始缓存、CRC-32 和文件校验。大容量实验覆盖 Flash／RAM／USART1 三方对比。AT24C02 与 W25Q64 支持离线 HEX 和 ASCII 编辑。

## v0.10.3 Build 35
新增双串口 DMA 与 IDLE 独立窗口、循环接收示例、SRAM 范围检查、NDTR 和回绕显示、空闲帧 HEX／文本／Modbus RTU 查看。

## v0.10.3 Build 36

串口 DMA 窗口新增双缓冲区预览与按流筛选的传输时间轴。新增 flow-demo 固件和 --flow 集成检查，核对两个发送端口、复制结果、CT 切换、IDLE 分帧、固件 ISR 计数及内存边界。串口 TX 和内存复制采用教学时序，适用范围见使用说明。

## v0.10.3 Build 37

新增 IDLE 时间对照、按流导出 DMA 事件 CSV 以及嵌入工程后按内容识别双缓冲示例。测试覆盖旧快照、异常时间、过滤和同一时刻的事件顺序。集成检查用两路串口分别验证未满、写满和双缓冲重装时的 IDLE 与 NDTR。

[构建记录](https://github.com/JuneXue24/STM32F407-Studio/actions/runs/49112662926) · [逐版更新](CHANGELOG.md) · [正式版说明](docs/releases/v0.10.3.md)

## v0.10.4 Build 38

从 v0.10.3 正式标签继续开发。增加 255 B 的 Modbus RTU 响应、故意改错尾字节的样例、按 CRC 状态筛选、复制 HEX 和帧 CSV 导出。每帧最多保留 256 B，DMA 拒收与数据截断均不参与整帧校验。旧帧格式继续可读。

新增 IdleCaptureTests 和双路固件检查。README 三视图来自随包 BoardViewer.html 的 GLB、贴图与软件渲染器。更新日志覆盖独立仓库可追溯的开发、修复、迁移和分发提交，v0.1 至 v0.4 沿用原维护记录。

[首轮开发构建](https://github.com/JuneXue24/STM32F407-Studio/actions/runs/49115964696) 中单元测试通过，Renode 长帧检查暴露 10 ms 的固定推进量不足。按示例 115200 波特率、8N1 和编码后长度预留空闲与处理时间，长帧自动推进 30 ms。新增 10 ms 观察中间状态的检查。

[版本构建](https://github.com/JuneXue24/STM32F407-Studio/actions/workflows/instruments.yml?query=branch%3Arelease%2Fv0.10.4) · [发布说明](docs/releases/v0.10.4.md) · [帧 CSV 说明](使用说明.md#idle-export)

## v0.10.5 Build 39

串口 DMA 接收面板增加单帧事件快照和独立 CSV。区间覆盖首个请求至 IDLE，按流排除无关记录。支持事件部分覆盖和全部覆盖提示。新增 IdleTimelineTests，扩展 --idle、--flow 和双外观渲染检查。

## v0.10.5 Build 40

在单帧明细中加入字节去向与按地址排序，独立导出字节 CSV。对比当前 SRAM 时先选择与本帧结束时刻一致的快照。补充非零起点、双缓冲、边界与截断数据测试。

## v0.10.5 Build 41

新增双串口 9600 与 115200 对照实验。暂停发送使用固件配置和实际编码字节数。增加 SerialTimingTests、--rates 以及在接收途中读取时序的检查。

## v0.10.5 Build 42

发送检查页支持 USART1 与 USART2，记录本次写入 DR 的实际字节，状态分为无记录、工作中、停止、完成与错误。验证中途读取、记录上限、配置告警和双口输出。修正 PinBrowser 提示中的字符串插值警告。

## v0.10.5 Build 43

新增 K1 排查串口发送实验。读取同一固件的哈希时复用解析结果，避免每次刷新对整个 ELF 重算。补充四个按键周期与固定地址对照。Build 39 和 40 的 Mac 工作流分别通过 83 和 87 项单元测试，Renode 核对帧事件和写入位置。

## v0.10.5 Build 44

新增双串口独立发送历史，按启动时间导出最近 32 次快照。启动时锁存通道、长度与地址，记录首字节等待、结束时刻和前 256 B。补齐使用说明、源码入口和开发版说明。

## v0.10.5 Build 45

新增 2048 B 记录覆盖示例，扩展 --idle 和 --tx-gate。Build 41 已通过 90 项单元测试和双速率实验，Build 42 已通过 93 项单元测试和双路发送检查。两次构建均通过签名及解压验证。

## v0.10.5 正式版

[Build 45 开发构建](https://github.com/JuneXue24/STM32F407-Studio/actions/runs/49467124945) 已通过 97 项 Swift 单元测试、浅色与深色界面检查、Renode 1.17.1 回归和解压后签名检查。正式版保留该构建的应用源码、固件和 23 个内置实验，更新首页、构建记录和发布流程。

发布分支重新打包，核对应用版本与 Source/VERSION，解压后逐份比对说明文件。上传后从 GitHub Release 重新下载 ZIP 和校验文件，以正式资产的 SHA-256 为准。

[正式版工作流](https://github.com/JuneXue24/STM32F407-Studio/actions/workflows/instruments.yml?query=branch%3Arelease%2Fv0.10.5) · [发布说明](docs/releases/v0.10.5.md) · [逐版更新](CHANGELOG.md)

## v0.11.0 · 实验固件

从 v0.10.5 正式版切出 feature/v0.11.0-freertos。为 Cortex-M4 整数应用新增 Sensor、Logger 和空闲任务，使用真实内核切入钩子记录最近 32 次调度。固件独立构建，默认 Renode STM32F4 SysTick 时钟为 72 MHz。

## v0.11.0 Build 46 · 开发中

[内核固件构建](https://github.com/JuneXue24/STM32F407-Studio/actions/runs/49494217726) 已通过。V11.1.0 静态分配需要声明定时器任务栈深度，即使关闭定时器服务。ELF 摘要为 `6e10906563635d7321b6a13d809a7fe18ac9f52f711d53ddbf1dd535c6ceaf2f`。新增任务切入时间轴、选中事件、Tick 与任务数、暂停采集和 CSV。普通固件可按保留的符号显示内核字段。

### Build 46 · 独立回归

独立检查会在临时目录内装配 LabCore、LabCheck 和单元测试，执行 --freertos，并对窗口做静态类型检查。应用打包仍使用 xcode-27。首次检查暴露旧版编译器对 IDLE 帧导出的长表达式推断超时，拆分后同时运行 IdleCaptureTests，核对字段顺序与空值。

### Build 46 · 处理暂停在切换中的情况

[首次固件回归](https://github.com/JuneXue24/STM32F407-Studio/actions/runs/49495551723) 观察到 Tick 14、15、16 依次切入 Logger、Sensor 和 Logger。长时间推进恰好停在写入钩子内。窗口在同一会话内保留上次完整快照和 Tick，禁用旧数据导出，不自动推进。仅 --freertos 验收遇到专门的切换错误才可额外推进，每次 1 ms，最多三次。格式错误直接失败。

[独立复测](https://github.com/JuneXue24/STM32F407-Studio/actions/runs/49496795648) 的 13 项单元测试与 9 项 Renode 检查通过，包含切换中重试、32 条记录回绕和 CSV。随后独立类型检查在状态栏版本字符串拼接处超时，将版本与构建号提取为单独的计算属性。

独立验证的窗口编译改由 SwiftPM 处理，确保 UI 检查使用与 LabCore 一致的包身份。采集与波形测试夹具保持 package 级访问，不增加公开 API。

[独立检查](https://github.com/JuneXue24/STM32F407-Studio/actions/runs/49497855135) 通过。Xcode 27 工作流中 105 项单元测试、双外观与 Renode 回归通过，解压复查发现缺少本版说明。补齐 [预览说明](docs/releases/v0.11.0.md)，打包前先检查说明文件，保留解压后的逐字节比对。

## v0.11.0 Build 47 · 开发中

[固件构建](https://github.com/JuneXue24/STM32F407-Studio/actions/runs/49506560327) 生成带 FTM1 任务目录的 ELF，SHA-256 为 `46fdd6cad3a2f141b6ad961fb8f16c60c26ec9e3a26e9f5476445c9d69ee38d8`。K1 唤醒 Beacon，PC6 指示 50 Tick 的等待。示例在两个原有任务及空闲任务外增加 Beacon，旧实验工程继续使用内嵌的旧固件。

Swift 端按编译器提供的布局读取对齐的任务字段，支持运行、就绪、阻塞、挂起、未确定。按地址关联最近 32 次切入，任务快照和时间轴分开导出。回归覆盖通知无限等待、延迟列表回绕、待就绪、异常偏移、损坏目录、K1 恢复与再挂起。

## v0.11.0 Build 48 · 任务栈可视化

[固件构建](https://github.com/JuneXue24/STM32F407-Studio/actions/runs/49511188705) 生成 FST1 示例，SHA-256 为 `e700817094e6671414902ec26430878378005eba34095ee53aafc361ab5750ec`。栈页按需读取暂停会话，分开呈现创建字数、对齐栈顶、实时或保存的 SP、填充扫描结果。独立 CSV 记录阈值和提醒。

复验时新建示例，推进 25 ms，依次按 K1，逐轮等 Beacon 重新挂起。检查 1、3、5、7 层中保存的 SP、历史最小余量和内核 API 读数。另测旧符号、缺失长度、未对齐、区域重叠与异常 SP。详细步骤见[使用说明](使用说明.md#rtos-stacks)。

首次 Renode 验收发现 7 层后仍有 81 字可用，30% 不会触发提醒。保留该档并增加 35%，对两档分别断言。再按第五次 K1，检查 SP 恢复第一轮深度且历史最小余量不变。

## v0.11.0 Build 49 · CPU 统计

[固件构建](https://github.com/JuneXue24/STM32F407-Studio/actions/runs/49544101451) 的 SHA-256 为 `271cc5d5a9e0d9d40406f26b3a9f2352efd88e01c855e0d55e5e062fe30687ec`。RUS1 在切换边界公开 64 位内核总计数与 TCB 计数偏移。Swift 按需读取，区间由会话、频率和任务代次约束。K2 通过 PE2 在 Logger 的两种工作量之间切换。验收覆盖两档负载及恢复、空闲与总时长、历史回绕、旧固件、计数高字和 CSV。见[实验步骤](使用说明.md#rtos-cpu)。

[Build 49 专项回归](https://github.com/JuneXue24/STM32F407-Studio/actions/runs/49544961146) 通过 30 项单元测试、Renode 实验与窗口编译。Logger 忙等 4、1、4 Tick 时三个 200 ms 区间的总占用率为 48.03%、30.01%、48.03%。本次固件 7 层递归后的高水位为 80 字，内核值与窗口计算一致。

## v0.11.0 Build 50 · 消息队列

[固件构建](https://github.com/JuneXue24/STM32F407-Studio/actions/runs/49552520456) 生成含 FQU1 的示例，SHA-256 为 `6e6621c2457e4e64d925adce21e7536fb8ac7e6b10ecf9c977c39bf4794a29b2`。按 K3 或 K4 首次创建收发任务。队列页区分物理槽和逻辑次序，显示消息、事件和等待任务，并支持 CSV。先运行四任务旧回归，再对照 uxQueueMessagesWaiting、uxQueueSpacesAvailable 逐步验证空等、满等、回绕、双向超时与重新发送。见[操作步骤](使用说明.md#rtos-queues)。

## v0.11.0 Build 50.1 · 普通 FreeRTOS 固件可视化

- [独立构建](https://github.com/JuneXue24/STM32F407-Studio/actions/runs/50217842899) 使用 GCC、DWARF 3、V10.5.1，无 Studio 钩子。plain.axf SHA-256 为 9d0d1d1c798e23f58a17b17229418fafc1b2b92776dc9bee02ec6b4c4f2e73d6。
- [Renode 核心回归](https://github.com/JuneXue24/STM32F407-Studio/actions/runs/50218350227) 读取到 Task1、Task2、IDLE，优先级 3、2、0，xQueue1 容量 5、首项 407。80 个样本覆盖 3 个地址。本次测试没有使用截图对应的 Keil AXF。
- 任务调度窗口默认显示任务表，区分调试类型、内核符号与 Studio 记录。采样要显式点击，保留上次采样结束 Tick。验证两个外观下的保存 SP、CPU 采样及采样时间轴。

## v0.11.0 Build 51 · 同步与通知

- [独立固件构建](https://github.com/JuneXue24/STM32F407-Studio/actions/runs/50224008290) 使用原版 FreeRTOS-Kernel V10.5.1。sync-demo.elf SHA-256 为 c483183b913a08af962feabe2861805f2a3814a62bde76e8ef0b8346668e6850。
- 新建实验与原抢占实验分开。任务调度窗口按固件摘要决定是否启用按键。全局同步对象根据句柄类型定位，内存范围、等待人数和锁持有者通过校验后才显示。同步 CSV 独立导出。
- 首次 Renode 验证中可见 Low 从优先级 1 升到 4、inputs 从 4 清零、tokens 变为 1，但通知为空。GCC 对两个通知数组都生成了 DW_TAG_volatile_type，修改为有限追踪类型修饰并补充数组长度断言。回归需要覆盖计数上限、清空通知、恢复优先级和下一轮持锁。

## v0.11.0 Build 52 · 任务诊断

- [独立固件](https://github.com/JuneXue24/STM32F407-Studio/actions/runs/50229160224) 的 SHA-256 为 b2d53f4d6ea870ffc63da2240ef4b75fc17104670fb44e5c581c32f000b83399。
- [Renode 测试](https://github.com/JuneXue24/STM32F407-Studio/actions/runs/50229470729) 中，High 在二值信号量和互斥锁上等待 107 和 32 Tick。Alpha、Beta 的环不会影响 Keys。堆空闲 8488 B，构造碎片后 7432 B，最大连续块 6904 B。回收后空闲恢复至 8488 B，最低记录保留 6904 B。
- 诊断仅按需读取，依赖图由任务、资源和已知持有者组成。单元测试包含自环、入环路径、有限等待、重复归属、越界或回退的空闲链指针以及计数不一致。

## v0.11.0 Build 53 · 诊断历史与堆块明细

- 将诊断历史约束在仿真会话内，记录不同快照并保留最近 32 条。比较使用 TCB 地址和任务名提示复用风险，堆统计使用字节，导出 JSON 不携带 RAM 内容。
- 验收覆盖 Tick 回绕、相同 Tick 状态改变、重复刷新、容量覆盖与 JSON 解析。诊断固件连续采集八个操作点，检查双锁环及堆回收差值。窗口验收覆盖历史对照和堆块明细。

## v0.11.0 Build 54 · 离线回看

- 独立窗口复用诊断和历史对照视图。按采集编号浏览，允许导出选中记录的任务 CSV。新文件在后台解码并校验，失败时不清除旧记录。
- 回归涵盖真实实验导出与恢复、临时文件打开、截断数据、格式标识、重复地址、等待环和负容量。浅色、深色界面验收新增单条回看。

## v0.11.0 Build 55 · 条件暂停

- 新增五种条件。阈值按原始块大小计算，允许 1 至 131072 B。结果保留规则、推进量、结束 Tick 和跳过次数。
- 使用已验证的实验按键触发无限期等待环和碎片，检查零推进命中及低阈值运行上限。新建独立测试会话按 K2，验证争用解除提前暂停及历史隔离。
- 首轮 Renode 检查中 K2 争用在推进 20 ms 后解除，未跳过检查点。父视图统一传递阈值文本，点击运行时转换字节数，避免输入无效值后沿用旧整数。

## v0.11.0 Build 56 · 固件检查

- AXF 或 ELF 导入后即可检查。后台提取调试类型，切换固件时不复用上一个报告。载入后保留工具栏检查入口，用户可复制检查结果。
- 保留运行中对任务列表、归属及地址的检查。静态任务布局与采集共享函数。回归输入包括裸机、去除调试类型的普通固件、带类型的 V10.5.1、诊断和 V11.1.0 抢占实验。

## v0.11.0 Build 57 · 内置诊断示例

- 检查器按初始、K1、推进、K2、推进、K3、K4、K4 顺序保存同一次仿真的八条记录，逐条读回比对。
- 在离线窗口新增从第一条开始的内置示例，带讲解。手动导入维持从最新记录开始。浅深色检查逐条渲染内置记录，使用普通导入校验器。

## v0.11.0 Build 58 · 地址模式

- 回归场景使用当前 0x20001238、任务数 3、Tick 3375，检查首次显示一个地址、手动采样后去重和汇总导出。测试覆盖当前地址不在旧采样、同一地址重复命中以及 Tick 未知。
- 在 Renode 分别执行完整和隐藏调试类型的同一普通固件，校验命中点和地址集合。浅深色模式分别渲染采样前后的地址表。
- macOS 26 独立构建中，地址 CSV 的数组字面量推断超时。拆分可选数字转换并明确字符串数组类型，保留 CSV 列定义。

## v0.11.0 Build 59 · 串口 DMA 兼容性

- 在 Renode 1.17.1 直接加载 Keil 工程原始 AXF。修复前读回 0x00000440，DMAT 为 0，TEIF 为 1，发送 0/7。修复后 2 ms 读回 0x08020440，DMAT 为 1，TCIF 为 1，TEIF 为 0，发送 7/7，串口独立输出 48 65 6C 6C 6F 21 00。
- 独立双串口固件用不同 PL 值检测数据流之间的串扰，USART2 收到 ABC 后通过半字访问确认 IDLE。界面分别测试未配置、部分配置、模型限制与活动计数异常。保持标准库调用和用户工程不变。

## v0.11.0 Build 60 · 采样回归

PlainRTOS 的 Task1 和 Task2 有周期性。Renode 1.17.1 固定每 25 ms 读取时，连续两轮 2 s 都漏掉 Task1。长时档现在每段错开采样，保留末点，验证 200 ms 和两轮 2 s 都读到两个应用任务与 IDLE。短时档验证 4 ms 和原有 20 ms，切换档位不重算旧数据。

## v0.11.0 Build 61 · 普通固件切换

Renode 1.17.1 上从 plain.axf 的 23 ms 开始追踪，再推进 25 ms，观察到 12 次地址变化，PC 0x080006BC 落在 vTaskSwitchContext。同步实验 150 ms 记录 151 次，保留 128 次。监视点会增加运行开销，默认关闭。自动回归用独立 IRQ 进入及返回区间验证每条地址变化，并确认停止追踪后 IRQ 仍可继续记录。

IRQEvent 中仅返回记录带持续时间，time 为返回时刻。验收范围为 [time - duration, time]，须同时存在对应的进入记录。

## v0.11.0 正式版 · Build 61

以 [Build 61 验收提交](https://github.com/JuneXue24/STM32F407-Studio/commit/cd7e5971531fc54f48760afb2ee085352a2b4f11) 为基线，保留应用和仿真模型，更新安装说明、实验入口、发布说明和下载校验命令。正式包沿用同步实验同 Tick 切换检查。发布流程验证版本与标签，并重新下载发布附件检验 SHA-256。

## v0.12.0 Build 62 · RS485 半双工收发器（开发中）

从 v0.11.0 正式版切出 `feature/v0.12.0-rs485`，开启第一阶段「工业通信」开发：

- **Renode 外设模型**：新增 `XYDRS485.cs`（`XYDRS485Transceiver`），由 `Renode.swift` 拷贝并在存在启用的 RS485 模块时由 `Session.swift` 按需 `include`。支持挂接 `USART1`/`USART2` 与短接 `DE+/RE` 或独立 `DE`、`/RE` 控制脚；按实际波特率与 `turnaroundUS` 保护时间实时检测 `DE=0` 发送丢弃、提前拉低 `DE` 截断、`DE=1` 且 `/RE=0` 本地回显、总线冲突与 `/RE=1` 接收屏蔽。只读快照不访问会清除标志的 USART 寄存器。
- **核心模型与接线校验**：新增 `RS485Configuration.swift`（支持 `MAX3485` 与 `SP3485`）、`ModuleKind.rs485` 及 `ModuleSpec.rs485`（保持 `ModuleFile.version = 1` 兼容）；`PinRegistry` 与 `WiringValidator` 校验 `DE`/`/RE` 引脚独占并阻止同一 USART 通道重复挂载收发器。新增 `Modules/max3485.json` 与 `Modules/sp3485.json`。
- **界面与示例固件**：新增 `RS485Card.swift`（含 `RS485Fields` 编辑器与实时方向/计数/事件/总线注入卡片），并接入 `ModuleRack.swift`、`LessonViews.swift` 与 `ModuleModel.swift`。新增 `Source/Firmware/rs485-demo.S/.elf`、`RS485Tests.swift` 与 `stm32-lab-check --rs485`（`RS485Checks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `rs485-demo.elf`（472 B）编译、`LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 15 项通过及 JSON 模板校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--rs485` 回归待 Xcode 27 + Renode 环境或 GitHub Actions Apple Silicon 节点验证。

## v0.12.1 Build 63 · RS485 温湿度变送器（Modbus RTU 虚拟从站）

承接 `feature/v0.12.0-rs485`，在 RS485 总线上实现工业 Modbus RTU 虚拟从站：

- **Renode 外设模型**：在 `XYDRS485.cs` 中扩展 `XYDRS485Transceiver` 支持注册多个 `XYDModbusSlave` 并通过 `DeliverFromBus` 经 `/RE` 门控回传从站响应。`XYDModbusSlave` 使用 `LimitTimer` 实现 `t3.5` 静默分帧与可配置应答延迟，支持 `0x03/0x04/0x06/0x10`、CRC-16/Modbus 校验、异常码 `0x01/0x02/0x03` 与 16 槽位温湿度及保持寄存器表。
- **核心模型与接线校验**：新增 `ModbusSlaveConfiguration.swift`（含 `ModbusCRC16`、`ModbusSlaveConfiguration`、`ModbusSlaveSnapshot`）、`ModuleKind.modbusTempHumidity` 与 `ModuleSpec.modbusSlave`（兼容 `ModuleFile.version = 1`）。`WiringValidator` 校验从站所挂 USART 必须存在已启用的 RS485 收发器且同总线从站地址唯一。
- **界面、模板与固件**：新增 `ModbusSlaveCard.swift`、`Modules/rs485-th-sensor.json`、`Source/Firmware/modbus-rtu-demo.S/.elf`、`ModbusSlaveTests.swift` 与 `stm32-lab-check --modbus-slave`。
- **本地验证**：完成 `modbus-rtu-demo.elf` 编译、`LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 20 项通过（含 CRC-16、总线依赖与重复地址拦截、多从站共存及负温快照解析）及组合模板 JSON 校验；完整 `VirtualLab`/`XCTest`/`--modbus-slave` 待 Xcode 27 + Renode 环境或 CI 节点回归。

## v0.12.2 Build 64 · USB-RS485（虚拟主站、多设备组网与异常注入）

从本地 `v0.12.1 Build 63`（`4ec0315`）切出 `feature/v0.12.2-usb-rs485`，完成 RS485 工业通信子阶段收官：

- **Renode 外设模型**：在 `XYDRS485.cs` 中扩展 `XYDRS485Transceiver` 支持注册 `XYDUSBRS485Master`、主站双向广播（`BroadcastFromMaster`）与从站应答拦截转发（`DeliverFromSlave`）。新增 `XYDUSBRS485Master`，基于 `LimitTimer` 实现 MCU 帧 `t3.5` 监听、响应超时检测、延迟注入及 5 类总线异常注入（`crc` / `timeout` / `noise` / `collision` / `delay`，支持单次触发自动恢复或持续启用），只读快照输出在线节点表与最近 32 条带 CRC 状态的帧日志。
- **核心模型与接线校验**：新增 `USBRS485Configuration.swift`（含 `RS485FaultMode`、`USBRS485Configuration`、`ModbusMasterFrameBuilder`、`USBRS485Snapshot`）、`ModuleKind.usbRS485` 与 `ModuleSpec.usbRS485`（保持 `ModuleFile.version = 1` 兼容）；`WiringValidator` 校验同 USART 必须存在已启用的 RS485 收发器且每条总线最多挂载 1 个 USB-RS485 虚拟主站，允许同总线多台不同地址从站组网。
- **界面、模板与回归**：新增 `USBRS485Card.swift`（虚拟主站发帧、多从站一键轮询、异常注入面板与总线帧监控）、`Modules/usb-rs485-network.json`（1 收发器 + 1 虚拟主站 + 2 台温湿度从站）、`USBRS485Tests.swift` 与 `stm32-lab-check --usb-rs485`（`RS485Checks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 26 项通过（含 6 项新增 USB-RS485 配置、Modbus 主站帧构造、多设备总线校验及快照解析检查）与 `Modules/usb-rs485-network.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--usb-rs485` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.13.0 Build 65 · CAN 收发器（CAN1、CAN2、虚拟 CAN 总线）

承接 `feature/v0.12.2-usb-rs485`，开启第一阶段「工业通信」CAN 总线子阶段：

- **Renode 外设模型**：新增 `XYDCAN.cs`（`XYDCANBus` 虚拟差分总线与 `XYDBxCAN` STM32F407 bxCAN 控制器），按需在 `0x40006400`（`CAN1`，NVIC 19–22）与 `0x40006800`（`CAN2`，NVIC 63–66）挂载；实现 3 发送邮箱、双 3 级接收 FIFO、CAN1 28 组共享过滤器（32/16 位掩码与列表模式、`CAN2SB` 分界）、`LBKM`/`SILM` 模式及收发器 `normal/silent/standby` 三态门控；无 CAN 模块时零开销。
- **核心模型与接线校验**：新增 `CANConfiguration.swift`（TJA1050 / SN65HVD230 / MCP2551、AF9 合法引脚组合与标准波特率校验、`CANFrame` 与 `CANControllerSnapshot`）、`ModuleKind.canTransceiver` 与 `ModuleSpec.can`（兼容 `ModuleFile.version = 1`）。`WiringValidator` 拒绝同控制器重复挂载，允许 CAN1/CAN2 共用同名虚拟 CAN 总线互通。
- **界面、模板与固件**：新增 `CANCard.swift`、`Modules/can-tja1050.json`、`Modules/can-dual-bus.json`、可复现 Cortex-M4 固件 `Source/Firmware/can-demo.S/.elf`、`CANTests.swift` 与 `stm32-lab-check --can`（`CANChecks.swift`）。
- **本地验证**：完成 `can-demo.elf` 编译、`LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 31 项通过（含 5 项 CAN 配置、非法引脚拦截、CAN1/CAN2 共总线及标准/扩展帧快照解析）与 JSON 模板校验；完整 `VirtualLab`/`XCTest`/`--can` 待 Xcode 27 + Renode 环境或 CI 节点回归。

## v0.13.1 Build 66 · USB-CAN（报文收发、过滤器、总线监控）

承接 `feature/v0.12.2-usb-rs485`，在虚拟 CAN 总线上实现 USB-CAN 上位机分析仪：

- **Renode 外设模型**：在 `XYDCAN.cs` 中扩展 `XYDCANBus` 支持注册 `XYDUSBCAN` 并与 `XYDBxCAN` 双向广播；新增 `XYDUSBCAN` 实现单帧/批量发帧（`SendFrame`/`SendBurst`）、只听模式屏蔽发送、8 槽位 ID/掩码与标准/扩展帧验收过滤器、按 CAN 2.0 位长估算的总线负载率、Top-12 ID 频次统计与 64 帧带来源标识的监控日志。
- **核心模型与接线校验**：新增 `USBCANConfiguration.swift`（`USBCANFilterIdType`、`USBCANFilterRule`、`USBCANConfiguration`、`USBCANAttachment`、`USBCANMonitorFrame`、`USBCANIdStat`、`USBCANSnapshot`）、`ModuleKind.usbCAN` 与 `ModuleSpec.usbCAN`（保持 `ModuleFile.version = 1` 兼容）。`WiringValidator` 要求启用的 USB-CAN 挂载至已有启用 CAN 收发器的虚拟总线，且同总线最多接入 1 台 USB-CAN 分析仪。
- **界面、模板与回归**：新增 `USBCANCard.swift`（报文单发/批量发送、实时过滤规则编辑、只听模式切换、总线负载与 ID 统计及按关键字过滤的报文监控表）、`Modules/usb-can-monitor.json`、`USBCANTests.swift` 与 `stm32-lab-check --usb-can`（`CANChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 37 项通过（含 6 项新增 USB-CAN 过滤匹配、边界校验、总线依赖与重复拦截及快照解析）与 `Modules/usb-can-monitor.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--usb-can` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.13.2 Build 67 · 虚拟 CAN 节点（多节点通信、仲裁及错误诊断）

承接 `feature/v0.12.2-usb-rs485`，完成第一阶段「工业通信」全部里程碑（`v0.12.0`–`v0.13.2`）：

- **Renode 外设模型**：在 `XYDCAN.cs` 中扩展 `XYDCANBus` 实现 ISO 11898-1 逐位仲裁排序（`CompareArbitrationPriority` / `RunArbitration`）与全总线错误广播（`BroadcastError`），同步联动 `XYDBxCAN.ReceiveBusError` 更新 `CAN_ESR`（`LEC`/`REC`/`EWGF`/`EPVF`/`BOFF`）并触发 `SceIRQ`；新增 `XYDVirtualCANNode` 实现多节点挂接、`LimitTimer` 周期广播、ID 匹配自动应答、同步抢总线仲裁统计与 `Error Active → Error Passive → Bus-Off` 状态机及恢复。
- **核心模型与接线校验**：新增 `VirtualCANNodeConfiguration.swift`（`CANErrorType`、`CANErrorState`、`CANArbitration`、`VirtualCANNodeConfiguration`、`VirtualCANNodeAttachment`、`VirtualCANNodeEvent`、`VirtualCANNodeSnapshot`）、`ModuleKind.virtualCANNode` 与 `ModuleSpec.canNode`（兼容 `ModuleFile.version = 1`）。`WiringValidator` 要求启用的虚拟节点挂载至已有启用 CAN 收发器的总线，且同总线节点名称唯一。
- **界面、模板与回归**：新增 `VirtualCANNodeCard.swift`（在线开关、TEC/REC 与状态机徽章、仲裁竞争测试、错误注入、Bus-Off 恢复及事件日志）、`Modules/can-multi-node-network.json`、`VirtualCANNodeTests.swift` 与 `stm32-lab-check --can-node`（`CANChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 43 项通过（含 6 项新增 CAN 2.0 仲裁优先级、节点配置校验、多节点共存与重名拦截及错误状态快照解析）与 `Modules/can-multi-node-network.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--can-node` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。



## v0.14.0 Build 68 · TMP102 温度传感器（温度采集、阈值告警）

承接 `feature/v0.12.2-usb-rs485`，开启第二阶段「工业传感器」开发：

- **Renode 外设模型**：新增 `XYDSensors.cs`（`XYDTMP102 : II2CPeripheral`），由 `Renode.swift` 拷贝并在存在启用的 TMP102 传感器时由 `Session.swift` 按需 `include`。挂载于 `i2c2`（`0x48`–`0x4B`），完整实现 `0x00`（温度）、`0x01`（配置 `0x60A0`）、`0x02`（`T_LOW`）、`0x03`（`T_HIGH`）寄存器、12 位/13 位补码编码（`0.0625 °C/LSB`）、比较器迟滞与中断锁存告警模式及 `Alert` GPIO 输出联动。
- **核心模型与接线校验**：新增 `TMP102Configuration.swift`（`TMP102Codec`、`TMP102Configuration`、`TMP102Attachment`、`TMP102Snapshot`）、`ModuleKind.tmp102` 与 `ModuleSpec.tmp102`（保持 `ModuleFile.version = 1` 兼容）。`PinRegistry` 与 `WiringValidator` 升级支持多颗不同 7 位地址的 I²C2 设备共享 `PB10`/`PB11` 总线，同时拒绝同地址冲突及 `ALERT` 引脚占用冲突。
- **界面、模板与回归**：新增 `TMP102Card.swift`（实时温度滑块、快捷预设、在线阈值调整、告警徽章与 I²C 诊断计数）、`Modules/tmp102-sensor.json`、`TMP102Tests.swift` 与 `stm32-lab-check --tmp102`（`SensorChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 48 项通过（含 5 项新增 TMP102 12/13 位正负温度编解码、多传感器 I²C2 共存与地址/ALERT 冲突校验及状态快照解析）与 `Modules/tmp102-sensor.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--tmp102` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.14.1 Build 69 · INA180 电流检测放大器（电流采集、增益、ADC 联动）

承接 `feature/v0.12.2-usb-rs485`，推进第二阶段「工业传感器」开发：

- **Renode 外设模型**：在 `XYDSensors.cs` 中新增 `XYDINA180 : IPeripheral`，支持 `INA180A1/A2/A3/A4`（`20/50/100/200 V/V`）、采样电阻 `1–10,000 mΩ` 与负载电流 `0–50,000 mA`。每次参数变化或复位均实时计算采样压降、输出电压、满量程饱和钳位与 12 位 ADC 编码，直接调用 `adc.FeedSample` 驱动 STM32F407 `ADC1` 并调用 `trace.Analog` 同步虚拟示波器，只读快照不触碰 `ADC_DR`。
- **核心模型与接线校验**：新增 `INA180Configuration.swift`（`INA180Gain`、`INA180Model`、`INA180Configuration`、`INA180Attachment`、`INA180Snapshot`）、`ModuleKind.ina180` 与 `ModuleSpec.ina180`（保持 `ModuleFile.version = 1` 兼容）。`PinRegistry` 分配 `.analogInput` 角色，`WiringValidator` 校验 `ADC1` 通道合法性及 `analogExclusions` 冲突拦截。
- **界面、模板与回归**：新增 `INA180Card.swift`（实时电流滑块、快捷电流按钮、在线增益/采样电阻切换、饱和徽章、压降/输出/ADC/功耗实时显示）、`Modules/ina180-current-sensor.json`、`INA180Tests.swift` 与 `stm32-lab-check --ina180`（`SensorChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 53 项通过（含 5 项新增 INA180 物理放大/饱和/ADC12 换算、非 ADC1 及板载占用引脚拦截与状态快照解析）与 `Modules/ina180-current-sensor.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--ina180` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.14.2 Build 70 · INA219 功率检测传感器（电压、电流、功率检测）

承接 `feature/v0.12.2-usb-rs485`，推进第二阶段「工业传感器」开发：

- **Renode 外设模型**：在 `XYDSensors.cs` 中新增 `XYDINA219 : II2CPeripheral`，挂载于 `i2c2`（`0x40`–`0x4F`），完整实现 `0x00` 配置（默认 `0x399F`，支持 `RST`/`BRNG`/`PG`）、`0x01` 采样电压（`10 µV/LSB`）、`0x02` 总线电压（`4 mV/LSB` + `CNVR`/`OVF`）、`0x03` 功率、`0x04` 双向电流与 `0x05` 校准寄存器（bit0 恒 0），支持宿主机实时调节总线电压、双向电流、采样电阻与校准值。
- **核心模型与接线校验**：新增 `INA219Configuration.swift`（`INA219Model`、`INA219Configuration`、`INA219Attachment`、`INA219Snapshot`）、`ModuleKind.ina219` 与 `ModuleSpec.ina219`（保持 `ModuleFile.version = 1` 兼容）。`WiringValidator` 将 `.ina219` 纳入 `i2c2Addresses` 统一校验，支持 INA219 与 TMP102 等不同地址器件共享 `PB10`/`PB11` 并拦截重复地址。
- **界面、模板与回归**：新增 `INA219Card.swift`（总线电压与双向电流滑块、快捷预设、功率/压降/OVF 徽章及内部寄存器监视）、`Modules/ina219-power-monitor.json`、`INA219Tests.swift` 与 `stm32-lab-check --ina219`（`SensorChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 59 项通过（含 6 项新增 INA219 寄存器换算、双向负电流补码、地址越界拦截、与 TMP102 共享 I²C2 及同地址冲突拦截、快照解析）与 `Modules/ina219-power-monitor.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--ina219` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.14.3 Build 71 · ADXL345 三轴加速度计（三轴加速度、FIFO、振动模拟）

承接 `feature/v0.12.2-usb-rs485`，推进第二阶段「工业传感器」开发：

- **Renode 外设模型**：在 `XYDSensors.cs` 中新增 `XYDADXL345 : II2CPeripheral`，挂载于 `i2c2`（`0x53`/`0x1D`），完整实现 `DEVID (0xE5)`、`OFSX/Y/Z`、`BW_RATE`、`POWER_CTL`、`INT_ENABLE/MAP/SOURCE`、`DATA_FORMAT`（`±2/4/8/16g` 与 `FULL_RES`）、`DATAX0–DATAZ1` 6 字节连续读（自动弹出 FIFO）、32 槽位 FIFO（Bypass / FIFO / Stream / Trigger 及 Watermark / Overrun）、100 Hz `LimitTimer` 正弦振动模拟与 `Int1` GPIO 中断输出（默认 `PB5`）。
- **核心模型与接线校验**：新增 `ADXL345Configuration.swift`（`ADXL345Range`、`ADXL345FIFOMode`、`ADXL345VibAxis`、`ADXL345Codec`、`ADXL345Configuration`、`ADXL345Attachment`、`ADXL345Snapshot`）、`ModuleKind.adxl345` 与 `ModuleSpec.adxl345`（保持 `ModuleFile.version = 1` 兼容）。`PinRegistry` 与 `WiringValidator` 支持 ADXL345 与 TMP102、INA219 等不同地址器件共享 `PB10`/`PB11` I²C2 总线，同时拒绝重复地址与 `INT1` 引脚冲突。
- **界面、模板与回归**：新增 `ADXL345Card.swift`（三轴滑块、姿态预设、正弦振动模拟面板、FIFO 水位/溢出与 `INT1` 徽章、`采样 +16` 步进）、`Modules/adxl345-accel.json`、`ADXL345Tests.swift` 与 `stm32-lab-check --adxl345`（`SensorChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 64 项通过（含 5 项新增 ADXL345 全分辨率/10位编解码与合加速度、非法地址/水位拦截、I²C2 三传感器共存与同地址冲突拦截、快照解析）与 `Modules/adxl345-accel.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--adxl345` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.14.4 Build 72 · MPU6050 六轴运动传感器（六轴运动、姿态变化、中断）

承接 `feature/v0.12.2-usb-rs485`，推进第二阶段「工业传感器」开发：

- **Renode 外设模型**：在 `XYDSensors.cs` 中新增 `XYDMPU6050 : II2CPeripheral`，挂载于 `i2c2`（`0x68`/`0x69`），完整实现 `WHO_AM_I (0x75=0x68)`、`PWR_MGMT_1`、`SMPLRT_DIV`、`CONFIG`、`GYRO_CONFIG`（`±250/500/1000/2000 °/s`）、`ACCEL_CONFIG`（`±2/4/8/16g`）、`MOT_THR`、`INT_PIN_CFG/INT_ENABLE/INT_STATUS`、`0x3B–0x48` 14 字节大端突发读取（三轴加速度 + 芯片温度 + 三轴陀螺仪）、欧拉角重力投影、100 Hz `LimitTimer` 角速度积分与 `Int` GPIO 中断联动（默认 `PB4`）。
- **核心模型与接线校验**：新增 `MPU6050Configuration.swift`（`MPU6050AccelRange`、`MPU6050GyroRange`、`MPU6050Codec`、`MPU6050Configuration`、`MPU6050Attachment`、`MPU6050Snapshot`）、`ModuleKind.mpu6050` 与 `ModuleSpec.mpu6050`（保持 `ModuleFile.version = 1` 兼容）。`PinRegistry` 与 `WiringValidator` 支持 MPU6050 与 TMP102、INA219、ADXL345 四传感器共享 `PB10`/`PB11` I²C2 总线，并拦截重复地址与 `INT` 引脚冲突。
- **界面、模板与回归**：新增 `MPU6050Card.swift`（Pitch/Roll/Yaw 滑块与姿态预设、Z 轴角速度调节、运动冲击中断触发与清除锁存、温度与中断徽章）、`Modules/mpu6050-imu.json`、`MPU6050Tests.swift` 与 `stm32-lab-check --mpu6050`（`SensorChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 69 项通过（含 5 项新增 MPU6050 姿态重力投影与六轴/温度编解码、非法地址与俯仰角拦截、I²C2 四传感器共存与同地址冲突拦截、快照解析）与 `Modules/mpu6050-imu.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--mpu6050` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.14.5 Build 73 · 电压分压模块（电阻参数、模拟电压输出）

承接 `feature/v0.12.2-usb-rs485`，完成第二阶段「工业传感器」全部里程碑（`v0.14.0`–`v0.14.5`）：

- **Renode 外设模型**：在 `XYDSensors.cs` 中新增 `XYDVoltageDivider : IPeripheral`，支持可配置上/下分压电阻 `R1`、`R2`（`100 Ω–10 MΩ`）、输入电压 `0–100 V` 与参考电压 `1.8–3.3 V`。参数变更或复位时实时计算分压输出、过压钳位状态、12 位 ADC 读数、支路电流（`µA`）及戴维南等效输出阻抗 `R_th`，直接调用 `adc.FeedSample` 驱动 STM32F407 `ADC1` 并调用 `trace.Analog` 同步虚拟示波器，只读快照不触碰 `ADC_DR`。
- **核心模型与接线校验**：新增 `VoltageDividerConfiguration.swift`（`VoltageDividerPreset`、`VoltageDividerModel`、`VoltageDividerConfiguration`、`VoltageDividerAttachment`、`VoltageDividerSnapshot`）、`ModuleKind.voltageDivider` 与 `ModuleSpec.voltageDivider`（保持 `ModuleFile.version = 1` 兼容）。默认挂载 `PA1`（`ADC1_IN1`），`PinRegistry` 分配 `.analogInput` 角色，`WiringValidator` 校验 `ADC1` 通道与 `analogExclusions` 冲突，实现与 INA180（`PA4`）及全部四颗 I²C2 传感器零冲突共存。
- **界面、模板与回归**：新增 `VoltageDividerCard.swift`（输入电压滑块与常用电压快捷按钮、过压钳位徽章、在线 2:1/5:1/10:1/16:1 预设与自定义 `R1/R2` 电阻调整）、`Modules/voltage-divider.json`、`VoltageDividerTests.swift` 与 `stm32-lab-check --voltage-divider`（`SensorChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 74 项通过（含 5 项新增电压分压模块换算/过压判据、非 ADC1 及板载模拟引脚拦截、六传感器全套零冲突共存及快照解析）与 `Modules/voltage-divider.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--voltage-divider` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.15.0 Build 74 · TB6612FNG 双路电机驱动（双路电机驱动、正反转、制动）

承接 `feature/v0.12.2-usb-rs485`，开启第三阶段「电机与运动控制」首个里程碑：

- **Renode 外设模型**：新增 `XYDMotor.cs`（`XYDTB6612FNG : IPeripheral, IGPIOReceiver`），由 `Renode.swift` 拷贝并在存在启用的 TB6612FNG 模块时由 `Session.swift` 按需 `include`。通过 `BoardPeripherals.mountMotors()` 挂载并连线 `PWMA -> @0`、`PWMB -> @3`，实时解码 STM32F407 硬件定时器复用 PWM（`TIM1–TIM8`）及 GPIO 边沿/直流电平 PWM，严格按东芝 TB6612FNG 真值表计算正转（CW）、反转（CCW）、短接制动（Brake）、自由停止（Stop）与待机（Standby）模式及等效输出电压；支持宿主机在线调压、强制待机与单路覆盖调试。
- **核心模型与接线校验**：新增 `TB6612Configuration.swift`（`TB6612ChannelMode`、`TB6612Model`、`TB6612Configuration`、`TB6612Attachment`、`TB6612ChannelSnapshot`、`TB6612Snapshot`）、`ModuleKind.tb6612fng` 与 `ModuleSpec.tb6612`（保持 `ModuleFile.version = 1` 兼容）。默认 `PD12/PD3/PD6` + `PD13/PC2/PC3` + `PA8`（`STBY` 支持留空常使能），`PinRegistry` 分配 6 或 7 路 `.peripheralOutput` 角色，与第二阶段全部六颗传感器零冲突共存。
- **界面、模板与回归**：新增 `TB6612Card.swift`（双路状态与占空比/频率/等效电压监视、快捷 `VM` 调压与折叠式手动覆盖测试面板）、`Modules/tb6612fng-driver.json`、`TB6612Tests.swift` 与 `stm32-lab-check --tb6612`（`MotorChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 79 项通过（含 5 项新增 TB6612FNG 真值表与等效电压、越界供电/内部重复引脚拦截、留空 STBY、与第二阶段全套传感器零冲突共存及双路快照解析）与 `Modules/tb6612fng-driver.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--tb6612` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.15.1 Build 75 · 直流减速电机（转速、惯性、负载、启动过程）

承接 `feature/v0.12.2-usb-rs485`，推进第三阶段「电机与运动控制」开发：

- **Renode 外设模型**：在 `XYDMotor.cs` 中为 `XYDTB6612FNG` 增加无副作用的 `QueryChannelState` 接口，并新增 `XYDDCGearedMotor : IPeripheral`。通过 10 ms 周期 `LimitTimer`（及手动 `StepMS`）实时积分一阶转动惯性 $\tau_m$、启动冲击电流峰值锁存、反电动势建立、负载扭矩降速、短接能耗制动（$\tau_m/4$）与自由滑行（$2.5\,\tau_m$）、机械堵转及输出轴累计圈数（精确至 `0.001` 圈）。
- **核心模型与接线校验**：新增 `DCMotorConfiguration.swift`（`DCMotorChannel`、`DCMotorPhase`、`DCMotorPreset`、`DCMotorModel`、`DCMotorConfiguration`、`DCMotorAttachment`、`DCMotorSnapshot`）、`ModuleKind.dcGearedMotor` 与 `ModuleSpec.dcMotor`（保持 `ModuleFile.version = 1` 兼容）。`WiringValidator` 要求先接入已启用的 TB6612FNG 且同通道最多挂载 1 台电机，零额外 GPIO 占用，支持双轮 A/B 差速并与全部第二阶段传感器零冲突共存。
- **界面、模板与回归**：新增 `DCMotorCard.swift`（实时转速/阶段徽章、端压/反电动势、电枢电流与启动峰值、电/机械功率、外部负载滑块、机械堵转故障注入与 `+100ms` 步进）、`Modules/dc-geared-motor.json`、`DCMotorTests.swift` 与 `stm32-lab-check --dc-motor`（`MotorChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 84 项通过（含 5 项新增直流减速电机空载/负载转速与一阶惯性/启动冲击电流模型、越界参数拦截、TB6612 依赖与同通道冲突拦截、双电机与全套传感器共存及 15 字段快照解析）与 `Modules/dc-geared-motor.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--dc-motor` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.15.2 Build 76 · AB 相编码器、霍尔传感器（自动反馈、测速、方向识别）

承接 `feature/v0.12.2-usb-rs485`，推进第三阶段「电机与运动控制」开发：

- **Renode 外设模型**：在 `XYDMotor.cs` 中为 `XYDDCGearedMotor` 增加无副作用的 `QueryMotionState` 接口，并新增 `XYDMotorEncoder : IPeripheral`。通过 10 ms 周期 `LimitTimer`（及 `Snapshot()` 即时同步）追踪关联电机的实时转速与累计圈数，自动在 `PinA`/`PinB`/`PinZ` 上输出 4 相格雷码正交边沿（`00→10→11→01`）或单路霍尔脉冲，实时计算等效 PPR、脉冲频率、M 法测速 RPM、转向（`cw`/`ccw`/`stopped`/`unknown`）与 Z 相整圈索引计数，并支持 `PulseSteps` 手动正反向步进与 `Reset`。
- **核心模型与接线校验**：新增 `MotorEncoderConfiguration.swift`（`MotorEncoderKind`、`MotorEncoderDirection`、`MotorEncoderModel`、`MotorEncoderConfiguration`、`MotorEncoderAttachment`、`MotorEncoderSnapshot`）、`ModuleKind.motorEncoder` 与 `ModuleSpec.motorEncoder`（保持 `ModuleFile.version = 1` 兼容）。默认 `A=PB8 / B=PB9`（可选 `Z` 留空，单路霍尔可省略 `B` 相），`PinRegistry` 分配 `.externalInputDriver` 角色，`WiringValidator` 要求同通道已挂载启用的直流减速电机且每通道最多 1 颗编码器/霍尔传感器，与双电机、TB6612FNG 及全部第二阶段传感器（共 11 个模块）零冲突共存。
- **界面、模板与回归**：新增 `MotorEncoderCard.swift`（A/B/Z 电平指示灯、转向徽章、实测转速/脉冲频率/累计计数/Z 索引圈数、手动步进与清零）、`Modules/motor-encoder-feedback.json`、`MotorEncoderTests.swift` 与 `stm32-lab-check --motor-encoder`（`MotorChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 89 项通过（含 5 项新增编码器/霍尔等效 PPR 与格雷码/M 法测速模型、PPR/引脚去重与霍尔省略 B 相校验、电机通道依赖与重复拦截、11 模块全套共存及 13 字段快照解析）与 `Modules/motor-encoder-feedback.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--motor-encoder` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.15.3 Build 77 · 可调直流电源（电压调节、限流、功耗观察）

承接 `feature/v0.12.2-usb-rs485`，推进第三阶段「电机与运动控制」开发：

- **Renode 外设模型**：在 `XYDMotor.cs` 中为 `XYDTB6612FNG` 新增 `SetExternalSupplyMV`、为 `XYDDCGearedMotor` 新增 `QueryCurrentDrawMA`，并新增 `XYDDCPowerSupply : IPeripheral`。通过 10 ms 周期 `LimitTimer` 与 `StepMS` 汇总关联电机与附加台面负载电流，完整实现 `OFF`/`CV`/`CC`（恒流折返降压并同步调整 TB6612FNG `VM`）/`OCP`（过流锁存关断与手动解除）状态机，实时统计瞬时功率、峰值电流/功率与累计电能（`0.1 mWh` 分辨率）。
- **核心模型与接线校验**：新增 `DCPowerSupplyConfiguration.swift`（`DCPowerSupplyMode`、`DCPowerSupplyPreset`、`DCPowerSupplyModel`、`DCPowerSupplyConfiguration`、`DCPowerSupplyAttachment`、`DCPowerSupplySnapshot`）、`ModuleKind.dcPowerSupply` 与 `ModuleSpec.dcPowerSupply`（保持 `ModuleFile.version = 1` 兼容）。零额外 GPIO 占用，`WiringValidator` 限制同一实验台最多启用 1 台主电源，与双电机、双编码器、TB6612FNG 及全部第二阶段传感器（共 12 模块）零冲突共存。
- **界面、模板与回归**：新增 `DCPowerSupplyCard.swift`（`5V/7.4V/12V/24V` 快捷预设、CV/CC/OCP 徽章、电压/限流/虚拟负载滑块、峰值与电能监测、OCP 开关与解除）、`Modules/dc-power-supply.json`、`DCPowerSupplyTests.swift` 与 `stm32-lab-check --dc-psu`（`MotorChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 94 项通过（含 5 项新增可调直流电源 CV/CC/OCP 与电能积分模型、越界参数拦截、重复电源拦截、14 字段快照解析及 12 模块全套共存）与 `Modules/dc-power-supply.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--dc-psu` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.15.4 Build 78 · 电机综合实验台（PID 闭环、过流、温升、振动联动）

承接 `feature/v0.12.2-usb-rs485`，完成第三阶段「电机与运动控制」及全部三阶段工业外设路线图收官：

- **Renode 外设模型**：在 `XYDMotor.cs` 中为 `XYDDCGearedMotor` 增加 `QueryAppliedMV`/`StepPhysics`、为 `XYDDCPowerSupply` 增加 `QueryActualVoltageMV`/`StepPhysics`，并新增 `XYDMotorBench : IPeripheral`。由 `Session.swift` 在存在启用的 `motorBenches` 时同时加载 `XYDSensors.cs` 与 `XYDMotor.cs`，`BoardPeripherals.mountMotors()` 自动关联 `driver`、`motor` 及已挂载的可选 `psu`、`i2c2.<tmp102>`、`<ina180>`、`i2c2.<ina219>`、`i2c2.<adxl345>`；通过 10 ms 周期 `LimitTimer` 与 `StepMS` 协同运行抗饱和 PID 闭环调速、一阶焦耳热温升模型、转速平方与 `2.5×` 偏心振动估算、过流/过温联锁切断（短接制动）及全传感器实时推送。
- **核心模型与接线校验**：新增 `MotorBenchConfiguration.swift`（`MotorBenchFaultReason`、`MotorBenchModel`、`MotorBenchConfiguration`、`MotorBenchAttachment`、`MotorBenchSnapshot`）、`ModuleKind.motorBench` 与 `ModuleSpec.motorBench`（保持 `ModuleFile.version = 1` 兼容）。零额外 GPIO 占用，`WiringValidator` 要求同通道已挂载启用的直流减速电机且每通道最多 1 台综合实验台，与电源、双电机、双编码器、TB6612FNG 及全部第二阶段传感器（共 13 模块）零冲突共存。
- **界面、模板与回归**：新增 `MotorBenchCard.swift`（PID/观测模式与故障锁存徽章、目标转速滑块、偏心振动故障注入、解除保护、`+500ms` 步进与复位）、8 模块一键综合模板 `Modules/motor-comprehensive-bench.json`、`MotorBenchTests.swift` 与 `stm32-lab-check --motor-bench`（`MotorChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 99 项通过（含 5 项新增综合实验台 PID/温升/振动模型、越界参数拦截、电机通道依赖与重复拦截、13 模块全套零冲突共存及 15 字段快照解析）与 `Modules/motor-comprehensive-bench.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--motor-bench` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.16.0 Build 79 · W25Q128（16 MiB Flash、容量及型号选择）

承接 `feature/v0.12.2-usb-rs485`，开启第四阶段「存储与文件系统」首个里程碑：

- **核心型号模型与工程持久化**：新增 `NORFlashModel.swift`（`NORFlashModel` 支持 `w25q16` 2 MiB、`w25q32` 4 MiB、`w25q64` 8 MiB 默认、`w25q128` 16 MiB，封装 JEDEC/Device ID、块/扇区/页数、地址上限与独立镜像文件名 `nor.bin` / `nor-<model>.bin`，并实现 `NORChipInfo.parse(_:)`）；`ProjectManifest` 增加 `norModel` 字段且向后兼容无该字段的旧工程；`BoardOptions.norModel` 驱动 `.repl` 参数注入、对应容量镜像创建/加载与 `inspectMedia` 长度校验。
- **Renode 外设模型**：升级 `XYDStorage.cs` 中 `XYDNor` 构造函数为 `(IMachine machine, int capacityBytes = 8*1024*1024, byte jedecCapacityId = 0x17, byte deviceId = 0x16)`，动态响应 `0x9F`/`0xAB`/`0x90` 指令，重写 `UpdateRange()` 按当前容量精确匹配 Winbond W25Q16/32/64/128 的 `BP2/BP1/BP0/TB/SEC` 保护区间，并新增 `ChipInfo()` 只读信息查询。
- **存储工具链与 UI 适配**：`StorageInspector`、`NORPages`（补充 1 参便捷 `NORTransaction.init?(_:)`）、`NORErase`、`SPIInspection`、`NORComparison`、`ImagePatch` 及 `VirtualLab`（`LabModel`、`ModuleModel`、`ProjectStore`、`StorageInspector`、`NORWindow`、`FlashTools`、`NORPlan`、`ImageEditButton`、`VirtualLabApp`、`QuickBar`）全面取消 `8 MiB` 硬编码，按当前型号动态渲染型号选择器、块选择器（32/64/128/256 块）与 `0x000000–maxAddressHex` 地址边界。
- **测试与本地验证**：新增 `NORFlashModelTests.swift`、`stm32-lab-check --w25q128`（`NorChecks.swift`）及 5 项离线自检（`CoreChecks.swift`）。在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 **104/104 项通过**；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--w25q128` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.16.1 Build 80 · IS62WV51216（FSMC 外部 SRAM）

承接 `feature/v0.12.2-usb-rs485`，推进第四阶段「存储与文件系统」开发：

- **Renode 外设模型**：新增 `XYDExternalSRAM.cs`（`XYDExternalSRAM : IBytePeripheral, IWordPeripheral, IDoubleWordPeripheral, IKnownSize`），由 `Renode.swift` 拷贝并在存在启用的外部 SRAM 模块时由 `Session.swift` 按需 `include`（同时将 `Session.swift` 中过长的 `extras` 链式拼接拆分为逐项 `append` 以消除 Swift 类型推导超时）。支持 8/16/32 位小端访问、实时从 `sysbus` 读取 `FSMC_BCRx`/`FSMC_BTRx`（`0xA000_0000 + (bank - 1) * 8`）、可选严格 FSMC 门控（校验 `MBKEN`/`WREN`）、写保护开关、`Inspect`/`Poke`/`FillPattern`/`Clear`/`Reset` 及 19 字段状态快照。
- **核心模型与接线校验**：新增 `ExternalSRAMConfiguration.swift`（`ExternalSRAMModel` 支持 `is62wv25616` 512 KiB、`is62wv51216` 1 MiB 默认、`is62wv102416` 2 MiB；`FSMCBank1Subbank` 支持 `ne2` `0x6400_0000` / `ne3` `0x6800_0000` 默认 / `ne4` `0x6C00_0000`；`ExternalSRAMTiming` 换算 168 MHz HCLK 访问周期；`ExternalSRAMSnapshot.parse(_:)`），接入 `ModuleKind.externalSRAM`、`ModuleSpec.externalSRAM`、`BoardOptions.externalSRAMs` 与 `BoardPeripherals.mountExternalSRAM()`。`WiringValidator` 拒绝同一 FSMC Bank1 子区间重复挂载，允许 NE2/NE3/NE4 三颗外部 SRAM 共存且避开板载 LCD 占用的 NE1。
- **界面、模板与回归**：新增 `ExternalSRAMCard.swift`（FSMC 寄存器与访问周期状态、8/16/32 位访问统计、严格门控/写保护开关、快捷图样填充、单字节改写与 64 字节 HEX 内存预览）、`Modules/is62wv51216-sram.json`、`ExternalSRAMTests.swift`、`stm32-lab-check --ext-sram`（`NorChecks.swift`）及 5 项离线自检（`CoreChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 **109/109 项通过** 及 `Modules/is62wv51216-sram.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--ext-sram` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.16.2 Build 81 · microSD（SDIO DMA、大容量镜像、FatFs 验证）

承接 `feature/v0.12.2-usb-rs485`，推进第四阶段「存储与文件系统」开发：

- **Renode 端 SDIO DMA 与 SDHC 升级**：升级 `XYDSdio.cs` 支持 `IMachine` 注入、`DMATransmit -> dma2@6`（配对 `DMAReceive -> dma2@3`）、STM32F407 `DMA2 Stream3/6`（Channel 4）直连突发读写、SDHC/SDXC（`>2 GiB`）CSD v2.0 块寻址、`ACMD6` 1/4 位总线切换、`CMD18`/`CMD25`/`CMD23`/`CMD12` 多块传输以及 18 字段 `Snapshot()` 与 `ClearStats()`。
- **大容量稀疏镜像与 FatFs 验证器**：新增 `MicroSDConfiguration.swift`（`MicroSDCapacity` 支持 `32 MiB`–`16 GiB` 稀疏镜像按容量隔离与 `SDIOSnapshot.parse(_:)`）与 `FatFsValidator.swift`（`FatFsImageBuilder` 格式化标准 FAT16/FAT32 镜像，`FatFsValidator` 实现 MBR/PBR/FSInfo/FAT1-FAT2 一致性校验、根目录解析、测试文件写入与簇链读回）。`BoardOptions.prepare` 与 `ModuleModel.cardFile` 将镜像上限扩展至 32 GiB 并改用文件流拷贝，`ProjectManifest.sdCapacity` 向后兼容持久化。
- **界面、测试与本地验证**：在 `BoardCircuits.swift`（`StoragePanel`）中新增 microSD 容量选择、重新格式化、SDIO DMA 实时状态与 FatFs 验证/写入 `HELLO.TXT` 面板；新增 `MicroSDTests.swift`、`stm32-lab-check --microsd`（`NorChecks.swift`）及 5 项离线自检（`CoreChecks.swift`）。在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 **114/114 项通过**；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--microsd` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.16.3 Build 82 · USB U 盘（USB Host、MSC）

承接 `feature/v0.12.2-usb-rs485`，推进第四阶段「存储与文件系统」开发：

- **Renode 外设模型**：新增 `XYDUSBMSC.cs`（`Lab.XYDUSBFlashDrive`），由 `Renode.swift` 拷贝并在存在启用的 USB U 盘模块时由 `Session.swift` 按需 `include`。实现 USB Host 枚举状态机（`detached → attached → powered → addressed → configured → ready`）、USB Mass Storage Class BOT（31 字节 CBW / 13 字节 CSW）与 9 条 SCSI 透明指令（`0x00`/`0x03`/`0x12`/`0x1A`/`0x1E`/`0x25`/`0x28`/`0x2A`/`0x35`）、稀疏 FAT 镜像挂载（`UseFile`）、热插拔、写保护及 18 字段 `Snapshot()`（`USBMSC_...`）。
- **核心模型与接线校验**：新增 `USBFlashDriveConfiguration.swift`（`USBFlashDriveCapacity` 32 MiB–4 GiB、`USBHostState`、`USBSCSIOpcode`、`USBMSCBOT` 协议构造/解析、`USBFlashDriveConfiguration`、`USBFlashDriveAttachment`、`USBFlashDriveSnapshot`、`USBMSCTransferResult`），接入 `ModuleKind.usbFlashDrive`、`ModuleSpec.usbFlashDrive`、`BoardOptions.usbFlashDrives` 与 `BoardPeripherals.mountUSBFlashDrives()`；会话启动自动准备稀疏 FAT 镜像，`WiringValidator` 限制板载 `J7` OTG_FS（`PA11/PA12`）最多启用 1 枚 USB U 盘。
- **界面、模板与回归**：新增 `USBFlashDriveCard.swift`（热插拔/枚举/写保护控制、BOT/SCSI 统计与扇区读写测试）、`Modules/usb-flash-drive-msc.json`、`USBFlashDriveTests.swift`、`stm32-lab-check --usb-msc`（`NorChecks.swift`）及 5 项离线自检（`CoreChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 **119/119 项通过** 及 `Modules/usb-flash-drive-msc.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--usb-msc` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.16.4 Build 83 · 可控断电装置（写入中断电、数据恢复测试）

承接 `feature/v0.12.2-usb-rs485`，完成第四阶段「存储与文件系统」全部里程碑（`v0.16.0`–`v0.16.4`）：

- **Renode 外设模型**：新增 `XYDPowerCut.cs`（`Lab.XYDPowerCutController : IPeripheral`），由 `Renode.swift` 拷贝并在存在启用的可控断电装置时由 `Session.swift` 按需 `include`。内置 4 KiB 影子扇区与可选 `BindImage` 镜像绑定，支持 `manual`/`mid_write`/`after_ops`/`scheduled_delay` 四类断电触发、`torn_write`/`erased_tail`/`bit_flip`/`fat_table_mismatch` 四类损坏模型、`PvdAlert` 可选掉电预警 GPIO 输出、CRC-32 基线/预期/实际校验、`SimulateMidWriteCut` 写入中断电测试、`RestoreBaseline` 一键基线回滚及 18 字段 `Snapshot()`（`PWRCUT_...`）。
- **核心模型与 FatFs 恢复闭环**：新增 `PowerCutConfiguration.swift`（`PowerCutTarget`、`PowerCutTriggerMode`、`PowerCutCorruptionMode`、`PowerCutIntegrityState`、`PowerCutConfiguration`、`PowerCutAttachment`、`PowerCutSnapshot`、`PowerCutTestResult`、`FatFsPowerCutRecoveryReport` 与纯 Swift `PowerCutRecoveryAnalyzer`），接入 `ModuleKind.powerCutController`、`ModuleSpec.powerCut`、`BoardOptions.powerCutControllers` 与 `BoardPeripherals.mountPowerCutControllers()`；`PowerCutRecoveryAnalyzer.runFatFsSyncCutAndRepair` 支持对双 FAT 表镜像注入 FAT2 同步掉电损坏并由权威 FAT1 副本自动修复复验；`WiringValidator` 限制同一实验台最多启用 1 台可控断电装置并校验可选 `pvdPin` 冲突。
- **界面、模板与回归**：新增 `PowerCutCard.swift`（断电/上电、布防/撤防、写入中断电测试、基线回滚与 FatFs 双表恢复自测卡片）、`Modules/power-cut-recovery-bench.json`、`PowerCutTests.swift`、`stm32-lab-check --power-cut`（`NorChecks.swift`）及 5 项离线自检（`CoreChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 **124/124 项通过** 及 `Modules/power-cut-recovery-bench.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--power-cut` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.17.0 Build 84 · W5500（SPI、Socket、网络寄存器）

承接 `feature/v0.12.2-usb-rs485`，开启第五阶段「以太网与物联网」首个里程碑：

- **Renode 外设模型**：新增 `XYDW5500.cs`（`Lab.XYDW5500 : ISPIPeripheral, IGPIOReceiver`），由 `Renode.swift` 拷贝并在存在启用的 W5500 模块时由 `Session.swift` 按需 `include`。完整实现 3 字节 SPI 帧头（16 位偏移 + BSB[7:3]/RWB[2]/OM[1:0] VDM/FDM）、通用寄存器块（`0x0000–0x0039`，含 `VERSIONR=0x04`、`PHYCFGR`、`GAR`/`SUBR`/`SHAR`/`SIPR`、`IR`/`IMR`/`SIR`/`SIMR`）与 8 路硬件 Socket（每路 2 KiB TX + 2 KiB RX 环形缓冲，共 32 KiB），支持 `Sn_CR` 状态机（`OPEN`/`LISTEN`/`CONNECT`/`DISCON`/`CLOSE`/`SEND`/`RECV`）、低有效 `CSn`/`RSTn` 与 `Int` GPIO 联动、环回回显、模拟远端建连、UDP 8 字节头自动封装注入、`ExecuteSPIFrame` 与 `Snapshot()`（`W5500_...|sockets|events`）。
- **核心模型与接线校验**：新增 `W5500Configuration.swift`（`W5500SocketProtocol`、`W5500SocketState`、`W5500Configuration`、`W5500Attachment`、`W5500SocketSnapshot`、`W5500EventRecord`、`W5500Snapshot` 及纯 Swift `W5500SPICodec`），接入 `ModuleKind.w5500`、`ModuleSpec.w5500`、`BoardOptions.w5500Modules` 与 `BoardPeripherals.mountW5500()`；`PinRegistry` 分配 SPI2（`PB13/PC2/PC3`）总线与 `CSn`/`RSTn`/`INTn` 引脚，`WiringValidator` 限制同一实验台最多启用 1 颗 W5500 并拦截与通用 SPI 从机的总线冲突。
- **界面、模板与回归**：新增 `W5500Card.swift`（网络参数/链路/环回控制、8 路 Socket 状态监视、远端建连/收包注入与事件日志）、`Modules/w5500-ethernet.json`、`W5500Tests.swift`、`stm32-lab-check --w5500`（`EthernetChecks.swift`）及 5 项离线自检（`CoreChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 **129/129 项通过** 及 `Modules/w5500-ethernet.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--w5500` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.17.1 Build 85 · LAN8720 等 PHY（RMII、原生 ETH）

承接 `feature/v0.12.2-usb-rs485`，推进第五阶段「以太网与物联网」开发：

- **Renode 外设模型**：新增 `XYDEthernet.cs`（`Lab.XYDSTM32EthMAC : IDoubleWordPeripheral, IKnownSize, IGPIOReceiver`），由 `Renode.swift` 拷贝并在存在启用的原生 ETH PHY 时由 `Session.swift` 按需 `include`。挂载于 STM32F407 原生 ETH MAC+DMA 地址空间 `0x40028000`（大小 `0x1400`，`IRQ -> nvic@61`），完整实现 IEEE 802.3 Clause 22 SMI/MDIO 32 寄存器组（支持 `LAN8720A` `0x0007/0xC0F1` + `SCSR 0x1F`、`DP83848` `0x2000/0x5C90` + `PHYSTS 0x10`、`KSZ8081` `0x0022/0x1560` + `PHYCR1 0x1E`）、MAC 寄存器（`MACCR`/`MACFFR`/`MACMIIAR`/`MACMIIDR`/`MACA0HR`/`MACA0LR`）及 DMA 描述符环引擎（`DMABMR`/`DMATPDR`/`DMARPDR`/`DMARDLAR`/`DMATDLAR`/`DMASR`/`DMAOMR`/`DMAIER`），支持低有效 `nRST`（`@0`）、链路/速率/双工动态切换、环回回显、ARP/ICMP Ping/原始以太网帧注入、MDIO 直接读写及 27 字段 `Snapshot()`（`ETHPHY_...|frames`）。
- **核心模型与接线校验**：新增 `EthernetPHYConfiguration.swift`（`EthernetPHYChip`、`EthernetLinkSpeed`、`EthernetPHYConfiguration`、`EthernetPHYAttachment`、`EthernetFrameRecord`、`EthernetPHYSnapshot` 及纯 Swift `EthernetFrameCodec`），接入 `ModuleKind.ethernetPHY`、`ModuleSpec.ethernetPHY`、`BoardOptions.ethernetPHYs` 与 `BoardPeripherals.mountEthernetPHYs()`；`PinRegistry` 为可选 `resetPin` 分配 `.peripheralOutput` 并在接线说明中列出固定 AF11 RMII 引脚（避开板载预留引脚冲突误报），`WiringValidator` 限制同一实验台最多启用 1 颗原生 ETH PHY 且允许与 `W5500` 共存。
- **界面、模板与回归**：新增 `EthernetPHYCard.swift`（PHY 状态、链路与速率双工控制、MDIO 寄存器读写、一键 ARP/Ping 帧注入与最近帧日志）、`Modules/lan8720-rmii-eth.json`、`EthernetPHYTests.swift`、`stm32-lab-check --eth-phy`（`EthernetChecks.swift`）及 5 项离线自检（`CoreChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 **134/134 项通过** 及 `Modules/lan8720-rmii-eth.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--eth-phy` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.17.2 Build 86 · 虚拟交换机（多节点网络、数据包监控）

承接 `feature/v0.12.2-usb-rs485`，推进第五阶段「以太网与物联网」开发：

- **Renode 外设模型**：新增 `XYDVirtualSwitch.cs`（`Lab.XYDVirtualSwitch : IPeripheral`），并扩展 `XYDEthernet.cs` 支持 `SwitchTxCallback` / `ReceiveFromSwitch` 双向桥接；由 `Renode.swift` 拷贝并在存在启用的虚拟交换机时由 `Session.swift` 按需 `include`（同时确保 `XYDEthernet.cs` 加载）。实现 8 端口 L2 自学习交换机（Port 0 自动桥接已启用的原生 ETH MAC，Port 1–7 支持多台独立虚拟节点，默认 `Gateway`/`PLC-Node`/`HMI-Node`）、MAC 表动态学习与断链清表、`FWD`/`FLOOD`/`FILTER`/`DROP` 转发策略、虚拟节点 ARP Request 与 ICMP Echo 自动应答、丢包率（`0–100%`）与延迟（`0–500 ms`）故障注入、64 帧环形抓包监控、`SendARP`/`SendPing`/`InjectRawFrame`（`VSWACT_...`）与 `Snapshot()`（`VSWITCH_...|ports|macs|packets`）。
- **核心模型与接线校验**：新增 `VirtualSwitchConfiguration.swift`（`VirtualSwitchPortKind`、`VirtualSwitchNodeConfig`、`VirtualSwitchConfiguration`、`VirtualSwitchAttachment`、`VirtualSwitchPortSnapshot`、`VirtualSwitchMacEntry`、`VirtualSwitchForwardAction`、`VirtualSwitchPacketRecord`、`VirtualSwitchSnapshot` 及纯 Swift `VirtualSwitchEngine` 转发与抓包过滤引擎），接入 `ModuleKind.virtualSwitch`、`ModuleSpec.virtualSwitch`、`BoardOptions.virtualSwitches` 与 `BoardPeripherals.mountVirtualSwitches()`；零额外 GPIO 占用，`WiringValidator` 限制同一实验台最多启用 1 台虚拟交换机并允许与 `LAN8720/DP83848/KSZ8081` 原生 ETH PHY 共存。
- **界面、模板与回归**：新增 `VirtualSwitchCard.swift`（端口链路管理、MAC 地址表、丢包/延迟调节、协议/端口/关键字抓包筛选与快捷 ARP/Ping 注入）、`Modules/virtual-ethernet-switch.json`、`VirtualSwitchTests.swift`、`stm32-lab-check --eth-switch`（`EthernetChecks.swift`）及 5 项离线自检（`CoreChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 **139/139 项通过** 及 `Modules/virtual-ethernet-switch.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--eth-switch` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.18.0 Build 87 · 网络调试助手（TCP、UDP、连接管理）

承接 `feature/v0.12.2-usb-rs485`，推进第五阶段「以太网与物联网」开发：

- **Renode 外设模型**：新增 `XYDNetDebug.cs`（`Lab.XYDNetworkAssistant : IPeripheral`），由 `Renode.swift` 拷贝并在存在启用的网络调试助手时由 `Session.swift` 按需 `include`。支持最多 8 路并发会话（`tcp_server` / `tcp_client` / `udp`）、连接状态机（`closed` / `listen` / `established` / `bound`）、`OpenSession`/`CloseSession`/`SimulatePeerConnect`/`SimulatePeerDisconnect`/`SendHex`/`InjectReceiveHex`/`SetAutoEcho`/`SetCaptureLog`/`ClearLog`/`Reset` 指令、64 条环形收发抓包日志、`AutoEcho` 自动回显及 `NETDBG_...|sessions|logs` 快照与 `NETDBGACT_` 回执。
- **核心模型与接线校验**：新增 `NetworkAssistantConfiguration.swift`（`NetworkSessionProtocol`、`NetworkSessionState`、`NetworkSessionConfig`、`NetworkAssistantConfiguration`、`NetworkAssistantAttachment`、`NetworkSessionSnapshot`、`NetworkTrafficDirection`、`NetworkTrafficRecord`、`NetworkAssistantSnapshot` 及纯 Swift `NetworkAssistantCodec`），接入 `ModuleKind.networkAssistant`、`ModuleSpec.networkAssistant`、`BoardOptions.networkAssistants` 与 `BoardPeripherals.mountNetworkAssistants()`；零额外 GPIO 占用，`WiringValidator` 限制同一实验台最多启用 1 台网络调试助手并允许与 `W5500`、原生 ETH PHY 及虚拟交换机共存。
- **界面、模板与回归**：新增 `NetworkAssistantCard.swift`（多会话连接管理、TCP Server 模拟对端接入/断开、HEX/文本切换发送、模拟接收注入、自动回显开关及按会话/方向/关键字筛选的实时收发日志）、`Modules/network-debug-assistant.json`（W5500 + 网络调试助手组合模板）、`NetworkAssistantTests.swift`、`stm32-lab-check --net-assistant`（`EthernetChecks.swift`）及 5 项离线自检（`CoreChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 **144/144 项通过** 及 `Modules/network-debug-assistant.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--net-assistant` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.18.1 Build 88 · MQTT 实验环境（发布、订阅、断线重连）

承接 `feature/v0.12.2-usb-rs485`，推进第五阶段「以太网与物联网」开发：

- **Renode 外设模型**：新增 `XYDMQTT.cs`（`Lab.XYDMQTTBroker : IPeripheral`），由 `Renode.swift` 拷贝并在存在启用的 MQTT 实验环境时由 `Session.swift` 按需 `include`。完整实现 MQTT 3.1.1 连接状态机（`disconnected` / `connecting` / `connected` / `reconnecting`）、Clean Session 与 KeepAlive 心跳（`SendPing`）、最多 16 条通配符订阅（`+` 单级与 `#` 多级）、QoS 0/1/2 降级派发、最多 16 条 Retained 保留消息缓存（新订阅与重连后自动派发）、遗嘱消息 LWT（模拟异常断线 `Disconnect(true)` 自动触发发布并按策略进入 `reconnecting`）、64 条环形事件日志及 `MQTT_...|subs|retained|logs` 快照与 `MQTTACT_` 回执。
- **核心模型与接线校验**：新增 `MQTTConfiguration.swift`（`MQTTQoS`、`MQTTConnectionState`、`MQTTSubscriptionConfig`、`MQTTConfiguration`、`MQTTAttachment`、`MQTTSubscriptionSnapshot`、`MQTTRetainedMessage`、`MQTTEventType`、`MQTTEventRecord`、`MQTTSnapshot` 及纯 Swift `MQTTTopicMatcher` 通配符校验/匹配、变长剩余长度编解码、`CONNECT`/`PUBLISH` 报文构造与日志过滤），接入 `ModuleKind.mqttLab`、`ModuleSpec.mqttLab`、`BoardOptions.mqttLabs` 与 `BoardPeripherals.mountMQTTLabs()`；零额外 GPIO 占用，`WiringValidator` 限制同一实验台最多启用 1 台 MQTT 实验环境并允许与 `W5500`、原生 ETH PHY、虚拟交换机及网络调试助手共存。
- **界面、模板与回归**：新增 `MQTTCard.swift`（连接/正常断开/异常断线/断线重连/心跳控制、客户端发布与 Broker 下行模拟、QoS/Retain/UTF-8-HEX 切换、订阅与 Retained 保留消息管理及可过滤事件流日志）、`Modules/mqtt-iot-lab.json`（W5500 + MQTT 3.1.1 实验环境组合模板）、`MQTTTests.swift`、`stm32-lab-check --mqtt`（`EthernetChecks.swift`）及 5 项离线自检（`CoreChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 **149/149 项通过** 及 `Modules/mqtt-iot-lab.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--mqtt` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.18.2 Build 89 · Modbus TCP（工业网络设备联调）

承接 `feature/v0.12.2-usb-rs485`，完成第五阶段「以太网与物联网」（`v0.17.0`–`v0.18.2`）全部里程碑：

- **Renode 外设模型**：新增 `XYDModbusTCP.cs`（`Lab.XYDModbusTCPServer : IPeripheral`），由 `Renode.swift` 拷贝并在存在启用的 Modbus TCP 服务器时由 `Session.swift` 按需 `include`。完整实现 7 字节 MBAP 帧头（Transaction ID / Protocol ID `0x0000` / Length / Unit ID）+ PDU 与 8 种工业功能码（`FC 0x01/0x02/0x03/0x04/0x05/0x06/0x0F/0x10`）、四类 32 点位工业寄存器映射区（Coils / Discrete Inputs / Holding Registers / Input Registers，内置默认工业 PLC 预设 `HR[0]=5000`、`HR[1]=250`、`HR[2]=1000`、`Coil[0]=ON`）、标准异常响应码（`0x01/0x02/0x03/0x06`）、4 种故障注入模式（`none`/`busy`/`drop`/`bad_protocol`）、64 条环形 MBAP 事务日志及 `MBTCP_...|coils|di|hr|ir|logs` 快照与 `MBTCPACT_`/`MBTCP_RES_` 回执。
- **核心模型与接线校验**：新增 `ModbusTCPConfiguration.swift`（`ModbusTCPFaultMode`、`ModbusTCPConfiguration`、`ModbusTCPAttachment`、`ModbusTCPTransactionRecord`、`ModbusTCPSnapshot`、`ModbusTCPFrame` 及纯 Swift `ModbusTCPCodec`），接入 `ModuleKind.modbusTCP`、`ModuleSpec.modbusTCP`、`BoardOptions.modbusTCPServers` 与 `BoardPeripherals.mountModbusTCPServers()`；零额外 GPIO 占用，`WiringValidator` 限制同一实验台最多启用 1 台 Modbus TCP 服务器并允许与第五阶段全套以太网/物联网模块（`W5500`、原生 ETH PHY、虚拟交换机、网络调试助手、MQTT 实验环境）共存。
- **界面、模板与回归**：新增 `ModbusTCPCard.swift`（服务启停、故障模式切换、快捷 MBAP 功能码联调测试、线圈/保持寄存器在线读写与可过滤事务日志）、`Modules/modbus-tcp-industrial.json`（W5500 + Modbus TCP 工业联调组合模板）、`ModbusTCPTests.swift`、`stm32-lab-check --modbus-tcp`（`EthernetChecks.swift`）及 5 项离线自检（`CoreChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 **154/154 项通过** 及 `Modules/modbus-tcp-industrial.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--modbus-tcp` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.19.0 Build 90 · I²S 音频控制器（音频数据传输、DMA）

承接 `feature/v0.12.2-usb-rs485`，开启第六阶段「音频与信号采集」首个里程碑：

- **Renode 外设模型**：新增 `XYDI2S.cs`（`Lab.XYDI2SController : IPeripheral`），由 `Renode.swift` 拷贝并在存在启用的 I²S 音频控制器时由 `Session.swift` 按需 `include`。完整实现 `I²S2`/`I²S3` 双总线参数化、`Master/Slave TX/RX` 模式、5 种帧协议与 16/24/32-bit 位宽、真实 `SystemBus` SRAM 读写 DMA（`Circular` 双半缓冲与 `Normal` 单次模式，`HT`/`TC` 半/全传输计数）、测试音生成（`PushTxTone`）、RX 样本注入（`InjectRxSamples`）、`Underrun`/`Overrun` 故障注入、64 条环形事件日志与 `I2S_...|preview|events` 快照，并暴露 `FeedExternalRxSamples` / `DrainExternalTxSamples` / `GetSampleRate` / `IsStreaming` 跨外设音频钩子供后续 `v0.19.1` INMP441 与 `v0.19.2` WM8978 复用。
- **核心模型与接线校验**：新增 `I2SConfiguration.swift`（`I2SBus`、`I2SMode`、`I2SStandard`、`I2SDataFormat`、`I2SSampleRate`、`I2SDMAMode`、`I2SConfiguration`、`I2SAttachment`、`I2SSnapshot` 及纯 Swift `I2SClockModel`），接入 `ModuleKind.i2sController`、`ModuleSpec.i2sController`、`BoardOptions.i2sControllers` 与 `BoardPeripherals.mountI2SControllers()`；默认 `I2S3` 引脚 `PA15/PC10/PC12`（可选 `MCK=PC9`，避开板载 LED3/LED4），`PinRegistry` 分配 `.busSignal` 角色，`WiringValidator` 按 `I²S2`/`I²S3` 校验每条总线唯一性及引脚冲突，并与 W5500/SPI2 共存。
- **界面、模板与回归**：新增 `I2SCard.swift`（启停、半缓冲步进、440 Hz/1 kHz 测试音、RX 注入、故障注入、分频/寄存器及双声道 dBFS 监视与事件日志）、`Modules/i2s-audio-dma.json`、`I2STests.swift`、`stm32-lab-check --i2s`（`AudioChecks.swift`）及 5 项离线自检（`CoreChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 **159/159 项通过** 及 `Modules/i2s-audio-dma.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--i2s` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.19.1 Build 91 · INMP441 数字麦克风（数字麦克风、音频输入）

承接 `feature/v0.12.2-usb-rs485`，推进第六阶段「音频与信号采集」开发：

- **Renode 外设模型**：新增 `XYDINMP441.cs`（`Lab.XYDINMP441 : IPeripheral`），由 `Renode.swift` 拷贝并在存在启用的 INMP441 麦克风时由 `Session.swift` 按需 `include`（同时确保 `XYDI2S.cs` 加载）。通过 `AttachI2S` 绑定到同总线 `XYDI2SController` 并调用 `FeedExternalRxSamples` 实时向 I²S RX 与 DMA 链路推送音频流；完整实现 `-26 dBFS @ 94 dB SPL` 灵敏度、`120 dB SPL` AOP 过载削波、`-87 dBFS` 本底噪声、24-bit MSB I²S 槽位打包、一阶 DC 阻断高通滤波、7 种声源（`sine`/`dualTone`/`chirp`/`speech`/`whiteNoise`/`impulse`/`silence`）、`InjectClap` 瞬态拍手注入、64 条环形事件日志及 `INMP441_` 20 字段快照。
- **核心模型与接线校验**：新增 `INMP441Configuration.swift`（`INMP441Channel`、`INMP441SignalSource`、`INMP441AcousticModel`、`INMP441Configuration`、`INMP441Attachment`、`INMP441Snapshot`），接入 `ModuleKind.inmp441`、`ModuleSpec.inmp441`、`BoardOptions.inmp441Mics` 与 `BoardPeripherals.mountINMP441Mics()`；零额外 GPIO 占用，`WiringValidator` 要求所挂 `I²S2`/`I²S3` 总线已存在启用的 `I²S 音频控制器` 且同总线 `(bus, channel)` 唯一，支持左右声道双麦立体声阵列。
- **界面、模板与回归**：新增 `INMP441Card.swift`（声源/声压级/主频/增益调节、静音与本底噪声开关、帧采样推进、拍手脉冲注入、RMS/峰值 dBFS 与过载指示及事件日志）、`Modules/inmp441-digital-mic.json`（I²S3 Master RX + INMP441 左声道组合模板）、`INMP441Tests.swift`、`stm32-lab-check --inmp441`（`AudioChecks.swift`）及 5 项离线自检（`CoreChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 **164/164 项通过** 及 `Modules/inmp441-digital-mic.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--inmp441` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.19.2 Build 92 · WM8978 音频编解码器（I²C 控制 + I²S 全双工录放、功放、EQ 与 3D 音效）

承接 `feature/v0.12.2-usb-rs485`，推进第六阶段「音频与信号采集」开发：

- **Renode 外设模型**：新增 `XYDWM8978.cs`（`Lab.XYDWM8978 : II2CPeripheral`），由 `Renode.swift` 拷贝并在存在启用的 WM8978 编解码器时由 `Session.swift` 按需 `include`（同时确保 `XYDI2S.cs` 加载）。挂载于 `i2c2`（固定 7 位地址 `0x1A` / 写地址 `0x34`），通过 `AttachI2S` 绑定同总线 `XYDI2SController`；完整实现 58 个 9 位控制寄存器（`R0–R57`，标准 2 字节 I²C 写入）、`ProcessPlayback`（从 I²S 拉取 TX 样本经 5 段 EQ、3D 环绕、DAC/耳机/扬声器功放音量处理并计量 RMS/峰值 dBFS）、`CaptureAdc`（MIC PGA 增益 + 可选 DAC→ADC 环回并调用 `FeedExternalRxSamples` 推入 I²S RX 缓冲）、静音、64 条环形事件日志及 `WM8978_` 24 字段快照。
- **核心模型与接线校验**：新增 `WM8978Configuration.swift`（`WM8978CodecModel`、`WM8978Configuration`、`WM8978Attachment`、`WM8978Snapshot`），接入 `ModuleKind.wm8978`、`ModuleSpec.wm8978`、`BoardOptions.wm8978Codecs` 与 `BoardPeripherals.mountWM8978Codecs()`；`PinRegistry` 为 `PB10/SCL`、`PB11/SDA` 分配 `.busSignal` 角色，支持与 TMP102/INA219/ADXL345/MPU6050 共享 `I²C2` 总线，`WiringValidator` 校验地址 `0x1A` 唯一性与所挂 `I²S2`/`I²S3` 控制器依赖且单总线唯一。
- **界面、模板与回归**：新增 `WM8978Card.swift`（耳机/扬声器/MIC 增益滑块、DAC/ADC/环回/静音开关、5 段 EQ 与 3D 音效调节、放音/录音推进、I²C 9 位寄存器直写/直读与事件日志）、`Modules/wm8978-audio-codec.json`、`WM8978Tests.swift`、`stm32-lab-check --wm8978`（`AudioChecks.swift`）及 5 项离线自检（`CoreChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 **169/169 项通过** 及 `Modules/wm8978-audio-codec.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--wm8978` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## v0.19.3 Build 93 · 频谱分析仪（FFT、声音及振动频谱分析）

承接 `feature/v0.12.2-usb-rs485`，完成第六阶段「音频与信号采集」（`v0.19.0`–`v0.19.3`）全部里程碑：

- **Renode 外设模型**：新增 `XYDSpectrum.cs`（`Lab.XYDSpectrumAnalyzer : IPeripheral`），由 `Renode.swift` 拷贝并在存在启用的频谱分析仪时由 `Session.swift` 按需 `include`（同时确保 `XYDI2S.cs` 加载）。支持通过 `AttachI2S` 绑定同总线 `XYDI2SController` 实时拉取音频样本，亦支持音频/振动内置测试激励与 `AnalyzeCustomPCM16` 直传分析；原生执行基-2 Cooley-Tukey FFT（`128/256/512/1024/2048` 点，`Hann`/`Hamming`/`Blackman`/`Rectangular` 窗），输出 64 段谱线与峰值保持、Top-5 峰值、主频、RMS/峰值 dBFS、THD (%)、SNR (dB)、频谱质心、低/中/高频三频段能量占比、64 条环形事件日志及 `SPEC_` 19 字段快照。
- **核心模型与接线校验**：新增 `SpectrumAnalyzerConfiguration.swift`（`SpectrumInputSource`、`SpectrumFFTSize`、`SpectrumWindowFunction`、`SpectrumTestSignal`、`SpectrumFFTEngine`、`SpectrumAnalyzerConfiguration`、`SpectrumAnalyzerAttachment`、`SpectrumAnalyzerSnapshot`），接入 `ModuleKind.spectrumAnalyzer`、`ModuleSpec.spectrumAnalyzer`、`BoardOptions.spectrumAnalyzers` 与 `BoardPeripherals.mountSpectrumAnalyzers()`；零额外 GPIO 占用，`WiringValidator` 校验采样率与奈奎斯特主频边界并限制同一实验台最多启用 1 台频谱分析仪。
- **界面、模板与回归**：新增 `SpectrumAnalyzerCard.swift`（64 柱频谱与峰值保持图、源/点数/窗/激励切换、THD/SNR/质心/三频段能量仪表、Top-5 峰值与事件日志）、`Modules/spectrum-analyzer-fft.json`（I²S3 + INMP441 + FFT 频谱分析仪组合模板）、`SpectrumAnalyzerTests.swift`、`stm32-lab-check --spectrum`（`AudioChecks.swift`）及 5 项离线自检（`CoreChecks.swift`）。
- **本地验证**：在 CommandLineTools（`MacOSX27.3.sdk`）环境完成 `LabCore` 与 `stm32-lab-check` 构建、`--self-test` 全部 **174/174 项通过** 及 `Modules/spectrum-analyzer-fft.json` 校验；完整 `VirtualLab`（`SwiftUIMacros`）、`XCTest` 与真实 Renode `--spectrum` 回归待 Xcode 27 + Renode 环境或 CI 节点验证。

## 2026-12-20 · Build 93 云端可移植回归（不递增版本）

任务分支 `codex/nightly-studio-20261220` 基于 `9e09cf0`。新增 Linux Clang 固件入口，
修复优化 Python 跳过校验和静默丢失分配段问题；23 份汇编与调试 ELF 真实构建通过。
本地命令、失败复现、CI 与未测边界见 [夜间开发记录](docs/development/nightly-20261220.md)。

同轮第二切片补齐模型字体选择与完整 GLB/离线资源回归，默认板几何字节与原资源一致。
完整本地 headless 套件通过 11 个测试方法；第一切片独立 Linux CI 已通过。
原生 XCTest、GUI、Renode 与硬件仍按夜间记录列为未测。

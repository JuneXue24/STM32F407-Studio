# STM32F407 Studio 维护交接

## v1.1.0 · Build 188 · 2026-12-27

主线维护 XYD-DEVB-STM32F407-V3.2.1、F103 最小系统和 XYD SmartLock 的 F401 教学仿真。界面与使用说明使用中文。此版为主线源码，已发布的 v1.0.0 附件与标签保留。下面的旧版本段落保留当时的环境和验收记录。

- 版本号和构建号分别取自 [Source/VERSION](Source/VERSION) 和 [Source/BUILD_NUMBER](Source/BUILD_NUMBER)。修改时同步 README、CHANGELOG、使用说明与 docs/releases 下的版本说明。Mac 构建需要 Apple Silicon、Xcode 27 和 macOS 27 SDK。用 Renode 1.17.1 做回归。
- SmartLock 的启动路径在 `Source/Sources/LabCore/SmartLockRun.swift`。F401 使用 512 KB Flash、96 KB SRAM 和独立的临时会话。保留 F407/F103 当前固件与仪器状态。定时器只读观测连接内部输出，禁止通过读取会清标志或消费字节的数据寄存器取样。
- 分开记录人工输入、模型反馈、虚拟 CPU 函数入口和实板证据。实验只用合成数据，不把用户镜像、原始串口日志或本机路径加入提交。实际 U10 型号、无线选择开关和 J3 外接设备待核对。
- 从 Source 执行 `swift test -c release`，再按[构建及验收](Source/README.md)运行 F401 和旧板检查。修改语音或内部通道时复测 `check-smartlock-timing.py`、`check-smartlock-signals.py`、`check-smartlock-io.py` 和 [FreeRTOS 联合仿真](Source/Firmware/SmartLockRTOS/README.md)。Mac 上另测窗口、菜单、切换板型和双外观。
- [版本说明](docs/releases/v1.1.0.md) · [当前状态](PROJECT_STATUS.md) · [验收记录](docs/smartlock/ACCEPTANCE.md) · [开发交接](docs/development/smartlock-20261227.md)

## 历史维护记录

本目录维护 XYD-DEVB-STM32F407-V3.2.1 教学开发板的 macOS 仿真工作台。面板和使用文档使用中文。板卡接线依据 M4 核心板 V3.2 原理图，外形按实物近似建模。版本 0.6.0 以 Renode 1.17.1 在 Apple Silicon Mac 上验证。

## 0.9.0 Build 12
- 最低 macOS 27.0，使用 Xcode 27 或更高版本。工作流核对 SDK、运行系统、Info.plist 与两个 Mach-O 部署目标，取消旧系统回退测试。
- 保留 Build 11 的入口。玻璃用于控件和导航，波形与日志保持不透明。降低透明度、增强对比度和减少动态效果遵循系统设置。

## 0.8.0 Liquid Glass 与实验工程

- 开发与验收过程见 [agent.md](agent.md)。最低 macOS 14，发布使用 macOS 26 SDK。应用名称为 STM32F407 Studio，保持 lab.xyd.stm32virtuallab。版本号由 Source/VERSION 提供。
- LabCore/Modules 中的配置与运行态按 UUID 关联。ModuleMigration 先备份旧键，再校验和补充三个断开实例。不可根据新列表为空判断首次运行。模块 JSON 版本仍为 1，本机存储键升级到 module-rack-v2。
- LabCore/Wiring 是接线规则入口。板载复用信息不等于已启用该硬件功能。多个被动探针允许共用 GPIO。I²C2 和 SPI2 模型仍各限一个从机。保留 LessonModules、XYDLesson、XYDTrace 及旧 rotate 接口。
- VirtualLab/Workspace 管理工具栏、工作区、引脚页与工程。切页共用 LabModel，LabWorker 串行进入 Renode。新窗口不能创建额外的仿真会话。板卡控制层使用 DesignSystem，波形使用不透明背景。
- LabCore/Projects 管理工程包。保存前检查接线与固件引用，原子替换，保护额外文件。打开工程不自动执行固件。本机模块、各工程和同名 .media 目录的生命周期不同。
- InstrumentModel 保存两套前端配置和一个采集会话。先归档再退出 Renode，保留最近四次捕获。采集事件、模型电压和总线事务须继续注明来源。新增寄存器需排除会消费数据或清标志的读取。
- 在 Source 下运行 swift test -c release，再按 [Source/README.md](Source/README.md) 回归固件和仪器。发布工作流验证签名、macOS 26 和 15 的窗口及 WebKit、Renode 与 SHA-256。版本标签或对应的发布分支可触发发布，已有 Release 保持原样。

## 0.7.0 虚拟仪器

- `XYDTrace.cs` 接收 Renode GPIO 回调、AO 模型电压和 UART / I²C1 / SPI1 事务。触发和原始环形缓冲在 Renode 侧运行。Swift 通过会话目录里的定长二进制批次读取数据。
- `Instruments.swift`、`TraceDecode.swift` 与 `TraceExport.swift` 处理来源、测量、时序解码及 CSV/VCD。SwiftUI 的仪器面板、独立窗口、板卡探针和 PNG 共享同一个仪器状态。
- 用 `stm32-lab-check <Renode> Firmware/board-fixture.elf --instruments` 检查实采 GPIO、虚拟时间、触发模式、协议解码、ADC 输入、超声波、舵机和导出。Apple Silicon 构建工作流运行板卡、外设和课程回归并生成 Mac 完整包。

## 0.6.1 应用图标

采用「青蓝悬浮玻璃电路板」作为 macOS 应用图标。定稿使用深蓝底、扁平毛玻璃元件和带走线的双层 PCB。原稿在 `Source/Assets/AppIcon.png`，打包时由 `Source/Scripts/package-app.sh` 生成 16–1024 像素的十种 ICNS 表示。版本为 0.6.1，构建号为 7。完整包位于仓库的 `dist/STM32F407-Studio-0.6.1-Mac.zip`。

## 0.6.0 模拟输入与应用图标

- 使用 Renode 自带 `Analog.STM32_ADC` 注册 `ADC1`（`0x40012000`、NVIC IRQ18），`ADC_COMMON_CCR` 保存固件配置信息。调试寄存器查看保留 EOC，避免读取会清除 EOC 的 ADC_DR。
- `Source/Sources/LabCore/LessonModules.swift` 负责 ADC1 引脚映射、电压范围、量化和 DO 阈值。光敏电阻默认 PC0 / IN10、光照越强 AO 越低。MQ-2 默认 PC1 / IN11，DO 可选，组合示例接 PE1、低有效、60% 阈值。运行时改动会在下一次转换取样，停止后恢复模板初始值。3.3 V、12 位输入和固定时序属于当前仿真模型。气体输入是相对强度。
- `ModuleModel.swift` 与 `LessonViews.swift` 维护接线检查、参数编辑和实时滑块。现有 JSON 仍使用版本 1，旧模板可回读。新模板为 `photoresistor.json`、`mq2.json` 和 `analog-demo.json`。
- AT24C02 保持使用已验证的板载 I²C1，PB6/PB7，7 位地址 0x50，EEPROM 256 B 持久化。入口为「板载电路 → EEPROM / NOR / TF」。
- `Source/Firmware/analog-demo.S/.elf` 示例使用扫描模式、每个 EOC 触发中断，分别观察光敏和 MQ-2 的采样值。编译命令为 `python3 Scripts/build-fixture.py Firmware/analog-demo.elf Firmware/analog-demo.S`。验证命令为 `stm32-lab-check /Applications/Renode.app Firmware/analog-demo.elf --analog`。
- 0.6.0 使用芯片与示波器波形图标。 `Scripts/package-app.sh` 生成 ICNS、为 Info.plist 写入图标字段并签名。

## 0.6.0 验证结果

在 Renode 1.17.1 中通过 78 项固件和核心检查，其中 9 项针对双通道 ADC、EOC 中断、USART1 回报和 MQ-2 阈值往返。另通过 21 项模板检查，覆盖 14 个 JSON、引脚冲突及版本兼容。图标包含 16–1024 px 的表示，已用 macOS 图像解码器识别并通过应用签名校验。

## 接续位置

| 工作内容 | 文件 |
|---|---|
| 主窗左右布局、三维独立窗口、板载电路、固件控制 | `Source/Sources/VirtualLab/VirtualLabApp.swift`、`Studio.swift`、`LabModel.swift`、`BoardCircuits.swift` |
| 建模、自包含离线查看器、拾取与缩放 | `Source/Model/`、`Source/Sources/VirtualLab/BoardSceneView.swift` |
| 自定义模块选择、接线编辑、状态卡片、JSON | `Source/Sources/VirtualLab/ModuleRack.swift`、`LessonViews.swift`、`ModuleModel.swift`，公开模板在 `Modules/` |
| Renode、各板载外设与接线 | `Source/Sources/LabCore/` 和 `Resources/`。同一会话驱动三个窗口。 |
| 测距、RGB、舵机 | `LessonModules.swift` 管理分配、校验与采样，`Resources/XYDLesson.cs` 处理虚拟时间回波、GPIO 边沿及定时器 PWM |
| 示例固件与验收 | `Source/Firmware/`、`Source/Sources/LabCheck/`、`Source/Scripts/` |

## 版本与接线

0.1 建立 Mac 固件仿真控制台；0.2 和 0.3 完成可翻转的三维板卡、离线 HTML 和 GLB；0.4 完成左半屏板卡、可分离窗口、原理图电路页与五类外接模块。0.5 加入超声波、共阴/共阳多 RGB 和两类舵机。选择器支持分类、搜索和 RGB 批量添加；模板可设名称、备注、信号引脚与各模块参数。导入会追加实例，旧版模块 JSON 仍使用版本号 1。

课程联调使用 PD6/PD3 的 TRIG/ECHO、PD12/13/14 的 TIM4 RGB、PE9/11/13 的共阳 RGB，以及 PB10 AF1 的 TIM2_CH3 舵机。K1 操作 CCR3。时钟档位决定定时器输入，课程档为 APB1 84 MHz、APB2 168 MHz，HSI 档均为 16 MHz。PE11 与课程编码器复用，PB10 与 J11 的 I²C2 复用。完整板载电路的接线和各仿真边界见《使用说明.md》。

## 验证与发布

1. 在 `Source/` 运行 `swift build -c release`。核心、板卡、外设和课程固件测试命令见该目录的 README。用 `python3 Scripts/build-fixture.py Firmware/lesson-demo.elf Firmware/lesson-demo.S` 重新生成课程 ELF。
2. 用课程组合验证 100 cm / 50 cm 回波及无目标超时、两灯独立、1500 / 2500 µs 位置映射和连续模式中位停止。批量分配需要三根不同的空闲脚。较大的新模板组合需检查和已有接线的冲突。
3. 使用 `bash Scripts/package-app.sh` 构建本地签名的 Mac 应用。完整压缩包包含应用、源码、示例、接线 JSON、中文说明、离线查看器和 GLB。用 `codesign --verify --deep --strict` 验证解压后的应用。
4. 当前独立公开仓库为 `JuneXue24/STM32F407-Studio`，项目直接位于仓库根目录。原 `JuneXue24/Codex` 中的 `STM32F407-Studio/` 保留为迁移前历史快照。提交代码、模板、说明和版本压缩包时，核对远端归档大小及 Git 对象哈希。

## 0.5.0 本次验证记录

在 Apple Silicon Mac 使用发布应用内的验收程序和 Renode 1.17.1，通过核心 11 项、板卡 22 项、板载外设 25 项、原 Keil 固件 3 项和新课程固件 8 项。另使用应用的模块解码器及接线校验完成 15 项模板检查，覆盖 11 个 JSON 的往返读写、部分参数、引脚冲突和多灯实例。发布包已通过压缩完整性和解压后本地签名校验。

GitHub 下载包由 Apple Silicon 构建节点从公开源码重新生成。`Board.swift` 把寄存器列表拆成多条追加语句，兼容节点上的 Swift 编译器。已在解压后的应用中以 Renode 1.17.1 复验 66 项核心、板卡、板载外设和课程固件检查。当前分发文件为 `dist/STM32F407-Studio-0.5.0-Mac.zip`，大小 4740173 字节，SHA-256 为 `41140fb4e06fb30dbda0afee45a3f44895c9ea1bd1ce8e6ad4a93d1ec31c44ea`。[构建记录](https://github.com/JuneXue24/Codex/actions/runs/47063152431)

## 2026-12-09 独立仓库迁移

从原 `JuneXue24/Codex` 的 `6332acc890c699237b8f3a62cf345d0c05acdbb1` 提取项目相关提交历史；独立仓库迁移提交为 `0e0cce37e731b65d05183e56cd0f4e4de7feaabf`。迁移时根目录 Git tree SHA 与原项目子目录完全相同：`94c38afd166ab2d807f91c36b5c6f0ef8c5effc1`，共 69 份文件，含三个版本的 Mac 安装包。原仓库未改动。此次仅验证迁移完整性，未重新编译或运行固件。一次性迁移任务位于 `migration/stm32-studio` 分支；[验收记录](https://github.com/JuneXue24/STM32F407-Studio/actions/runs/48305055656)。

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

## v0.10.1 Build 21
StorageInspector 通过 LabWorker 读取会话落盘镜像与只读 MediaReport。不得以发起实际 SPI 或 I²C 读取的方式刷新面板。TF 卡继续使用原路径。XYDStorage 保留最近 32 条记录，GPIO 应答与硬件事务分开标识。更改地址时只修改当前会话 REPL。

## Build 22
NOR 只在虚拟计时结束时提交缓存的写入，片选释放后下一次事务不应改动已缓存的地址和内容。MediaReport 返回 SR1、SR2、状态和包含两端的保护范围。保持 nor-demo 与 --nor 配套。

## Build 23
WPHigh 和 WPLow 为停机设置的虚拟电平。保护检查分别作用于 EEPROM 数据提交和 NOR 状态寄存器写入。QE 仅影响 /WP 判断。protect-demo 需在两个独立会话运行，避免复用镜像产生假阳性。

## v0.10.2 Build 24
独立发生器复用 LabModel、InstrumentModel、WaveControls 和 InputControls。Swift 与 XYDWave 的 Configure 参数应保持同步，方波 100 步，其他交流波形 32 步。模拟测频只用采集时间，省略边沿的预览禁止脉宽定位。新增波形需同时覆盖预览和 Renode 实采。

## Build 25
ScopeAnalysis 使用同一个 TraceFrame 的窗口，禁用不完整预览的 FFT 与 X-Y。时域余辉只缓存五帧，历史叠加按探针 ID 匹配。保留 TraceArchive 原始导出。

## 0.10.3 Build 26
- 使用 feature/v0.10.3-debug。打包时通过 build-debug-demo.py 编译 Cortex-M4 示例并重定位 DWARF 4 行号表。工作流用 --debugger 验证真实 Renode 单步、断点和 SRAM。
- CPU 调试操作在暂停状态下通过 SessionScheduler 串行完成。禁止自动打开外部 ELF 指定的源码路径。只读窗口排除外设地址以免触发寄存器读副作用。

## Build 27
调试运行统一走 debugRun，普通运行与外部步进使调用跟踪失效。--debugger 依赖 debug-demo.c 第 7 行调用、第 8 行存储，以及三个由打包脚本定义的 RAM 别名。编辑只接受暂停状态、旧值匹配的对齐 RAM 字。

## Build 28
调试窗口与主窗口共享 LabModel，禁止新建第二个 Renode 会话。条件断点仅在地址命中时读取 DebugWatch.valid 允许的 RAM 字。DebugArray 允许 256 字节的非对齐 u8 视图，底层按字对齐、分次读取。--debugger 覆盖同一断点条件真假和数组读取，smoke-ui 覆盖窗口和断点条件清理。

## Build 29
XYDNor 对 02、03、0B 保留头部及最多 256 B 数据，其他命令仍保留前 12 B。LastProgram 只在虚拟计时完成并 Commit 后更新，必须捕获当次地址和长度，不能读取轮询改写后的字段。--pages 使用独立临时介质，首次运行共变化 259 字节。页面窗口只在暂停或停机时读快照。

## Build 30
XYDNor 由 SPI1 与 GPIO 路径共用。Reply 只准备输出，AcceptByte 只在完整字节后提交一次。EraseReport 对应最后受理的擦除，拒绝请求不能覆盖记录。--erase 在独立介质推进 15 ms 和 20 ms，测试两种 GPIO 空闲电平、BUSY 以及扇区边界。读回与当前镜像比较，编程按提交时的页面校验。

## Build 31
03/0B 数据记录上限提升至 512 B，02 上限仍为 256 B。调整上限须同步更新 XYDStorage、NORTransaction、spiInterval 和界面。SPICapture 逐位核对带时间戳的 GPIO 上升沿，拒绝预览缺失或不匹配的帧。--cross 验证 300 B 跨页分段和两条故意注入的错误，--erase 验证 GPIO 模式 0/3 的采集。

## Build 32
XYDEeprom.ByteReport 保留最近 128 项，GPIO 字节在第九个 SCL 上升沿提交，I²C1 不生成采样点。--ack 以空白介质验证地址错误、写忙、回绕、重复起始和 PB7 读回。--protect 核对硬件 I²C1。FlashComparison 只读当前完整快照，不用截断的 SPI 预览。
XYDPortB 仅在 PB7 开漏输出时把从机拉低反映到 IDR，保留主机输出锁存器。若更新 Renode，需要验证 STM32_GPIOPort 构造参数和 PB7 的 12 个 ACK/NACK 电平、3 个读回字节。

## Build 33
bulk-demo.S 复用 cross-demo.S，传入 BULK_READBACK 切换长度和图案。--bulk 验证 119 笔提交、完整读回及末段单字节错误。XYDNor.ChangeReport 独立于 SPI 预览，最多保留 128 笔完成的编程与擦除。CaptureRAM 仅允许 SRAM 或 CCM，同一段边界在 Swift 与 Renode 侧各验证一次。对比数据按暂停快照保存，CSV 只写差异。

## Build 34
UARTCapture.DrainBuffer 用会话文件传递原始数据，队列和 Swift 侧各保留 131072 B。累积 RX 包含溢出计数，缺失后只允许对比连续尾部。--bulk 固件向 USART1 发送 RAM，测试 30,000 B、CRC32 BB944127 及 RAM 单点差异。离线镜像编辑仅在 empty/chosen 时开放，保存前验证完整快照并备份。

## Build 35
XYDSerialDMA 在载入平台后绑定 DMA 配置和 USART 读取观察器。保留 STM32DMA 原生搬运和 TC 标志，仅为指定 USART RX 流补充 CHSEL/CIRC 等配置、地址检查和循环重装。IDLE 分帧取自固件对 SR 的读取，禁止前端轮询 SR、DR。--idle 检查双路固件 ISR 计数、NDTR、物理缓冲区、跨尾帧顺序和边界哨兵。ADC 与 SDIO 路由不变。

## Build 36

XYDSerialDMA 的输入 0–7 接原生 DMA IRQ，输入 8 接 USART DMARequest。每路将原生 IRQ 和扩展标志合并后送 NVIC。RX 走原生 STM32DMA，DBM 在收到 TC 时切换 CT。普通串口 TX 与 DMA2 SRAM 复制由 LimitTimer 驱动，避免原生 EN 写入时一次搬完。DMAFlow 通过会话目录 trace.dma 返回最近 256 个事件。CPU 进出中断沿用 ConfigureIRQ。修改路由后同时回归 --flow、--idle、--dma 及 ADC/SDIO。

## v0.10.3 Build 37

串口帧第八列为末次成功 RX 搬运的仿真时间，空帧填 -1。Swift 仍接受旧七列。IDLE 事件由固件读取 SR 触发，前端保持只读快照。CSV 只导出筛选范围，保持原始采集顺序和全局序号。示例通过固件 SHA-256 识别，允许嵌入工程后重命名。--idle 和 --flow 验证读取时间、NDTR、双缓冲与过滤。

发布时维护根目录 CHANGELOG.md 和对应的 docs/releases/v版本号.md。完整包包含更新日志，发布作业从版本说明文件读取内容。标签或发布分支必须与 Source/VERSION 相符。签名、解压测试和 SHA-256 校验通过后才上传分发包。

## v0.10.4 Build 38

XYDSyscfg.cs 中的 XYDSerialDMA 为每个 USART 保留最近 32 帧。九列帧在末字节时间后附加本次分帧期间的拒绝请求数，记录上限为 256 B。七、八列旧帧按 128 B 上限解码，缺失时间与拒绝计数保持未知。快照只观察固件对 SR 的读取。不得轮询 SR 或 DR 来触发分帧。

IdleCapture.swift 将拒收、截断、过短和 CRC 错误分开处理。SerialDMAWindow 的导出按钮在弹出保存框之前固定快照，串口各自保留序号，CSV 中的流号取自当时的帧。修改字段时同步更新 IdleCaptureTests、LabCheck 的 --idle 和《使用说明》。发布说明见 [v0.10.4](docs/releases/v0.10.4.md)。

## v0.10.5 Build 39

XYDSerialDMA 在首个 RX 请求前取得时间轴全局序号下界，固件读到 IDLE 时用同一时间戳写入帧与事件。十一列帧追加起止序号，均从 0 开始且含端点。空帧或流号变化写 -1 -1。继续读取七、八、九列帧。XYDTrace 和 XYDSyscfg 分别装载，跨文件调用使用公开方法。IdleTimeline 核对末事件的流、时间和 NDTR，禁止按时间就近匹配。详见 [事件区间](使用说明.md#idle-timeline)。

## v0.10.5 Build 40

串口帧第十二列存储 M0、M1、每区容量、首个物理位置，单区 M1 为 0，无可验证布局写短横线。ObserveDestination 校验所有成功搬运，包含预览长度之外的尾部。帧内覆盖按单区或双区周期计算。禁止用最新寄存器反推旧帧。--flow 验证双区逐字节结果，--idle 验证从偏移 12 开始的 255 B 连续写。

## v0.10.5 Build 41

LineSettings 仅查看 BRR、CR1、CR2 及模型波特率。暂停发送前须在初始化之后再次读取配置。SerialAdvance 以半位为单位计算字符长度，受 LabSession 单次推进上限约束。rates-demo.S 复用 idle-demo.S，仅将 USART1 分频改成 8750。修改示例须同步菜单、打包脚本、AnalysisPreset 和 --rates 检查。运行中发送与串口助手保持原路径。

## v0.10.5 Build 42

TransmitSnapshot 只查看对应 TX 流和 CR1、DMAT 的现值，最近一次发送的起始地址和字节由 StartTimed 与 Tick 记录。保持源地址只读一次，禁止通过 DR、SR 或 DrainBuffer 反向读取发送结果。传输寄存器与预览各自保留，避免 ISR 清标志或改地址后丢失已发送内容。--flow 在 1 ms 和 5 ms 采样。

## v0.10.5 Build 43

tx-gate-demo.S 使用 PA0 的完整按下松开周期，阶段值写到 0x20000000，前端仅调用现有 pulse。--tx-gate 检查 DMAT 等待、CH3 的模型错误、CH4 恢复、重复装载及 USART2 固定地址发送。固件身份取不可变 ELF 的 SHA-256，在解析成功后计算。新增示例须同步菜单、模板、打包和回归入口。

## v0.10.5 Build 44

TransmitHistory 只在打开或刷新历史时请求。txHistory 保存此前最多 31 次启动，当前一次独立保留，访问共用 txPreview 锁。时间为仿真纳秒，未发生写入或结束使用 -1，对外 CSV 留空。K1 实验需检查重试不会抹掉上一轮 CH3 的错误。分发说明见 [v0.10.5](docs/releases/v0.10.5.md)。

## v0.10.5 Build 45

IdleFrame.stressBurst 含八个不同的 256 B 区段。--idle 需从当前写指针开始拼接物理 SRAM，不可假定长帧从下标 0 开始。帧字节、事件和发送历史的保留上限各自独立。--tx-gate 检查 34 次启动后序号 3 至 34 和累计覆盖次数。

## v0.10.5 正式版维护

正式版使用 Build 45。发布分支为 release/v0.10.5，标签为 v0.10.5。工作流核对 Info.plist 与 Source/VERSION，解压后比对版本文件、首页、更新日志、中文手册和当版发布说明。保留发布后下载校验，并在更新首页直链时一并更新校验命令。详见 [发布记录](agent.md) 和 [发布说明](docs/releases/v0.10.5.md)。

## v0.11.0 · FreeRTOS 实验固件

FreeRTOS-Kernel V11.1.0 固定到 dbf70559b27d39c1fdb68dfb9a32140b6a6777a0。使用 Source/Firmware/FreeRTOS/build.sh 和 ARM GNU 工具链构建，保留本地 ELF 符号与 MIT 声明。任务切入记录格式见 StudioTrace.c。修改记录布局必须同步解码、异常输入测试与 Renode 回归。不要通过猜测 TCB 偏移来推断任务状态。

## v0.11.0 Build 46

FreeRTOS 视图复用 LabModel 的会话和暂停控制，LabSession 在串行队列上按需读取。仅识别地址和大小合规的 RAM 对象。私有内核符号不进入可编辑观察列表。更改切入钩子后重建并校验 freertos-demo.elf，执行 RTOSTests、--freertos 和双外观窗口检查。

## v0.11.0 Build 47 · 内核任务目录

StudioTasks.h 与 freertos_tasks_c_additions.h 必须配套。FTM1 目录在任务创建、删除钩子更新，布局来源为 tasks.c 内实际编译的 TCB_t 和 List_t。仅在暂停时读取已校验的 SRAM、CCM 字段，不向列表指针指向的位置发起读取。保留 FRT1 旧固件读取路径。示例 K1 唤醒 Beacon 后由 PC6 驱动 LED3。

## v0.11.0 Build 48 · 任务栈

启用 STUDIO_TASK_STACKS、configRECORD_STACK_HIGH_ADDRESS 和 INCLUDE_uxTaskGetStackHighWaterMark 后，FST1 与 FTM1 共用槽号。容量来自创建参数，不能从对齐后的栈顶推算。栈填充值和栈指针偏移由内核提供。示例用 K1 触发有界递归，验收时和 Sensor 采集的内核高水位交叉核对。保留未接入 FST1 的旧固件路径。

## v0.11.0 Build 49 · CPU 运行统计

RUS1 与 FTM1 同槽。仅在内核完成切换记账后读取 64 位 ulRunTimeCounter，以同次 ulTotalRunTime 为分母，空闲任务由 xIdleTaskHandles 标识。保持同一会话、同一频率及任务代次，缺失份额单独展示。示例 SysTick 计时依赖固定时钟和周期中断，K2 低电平切换 Logger 的忙等长度。验收时先跑原有任务与栈回归，再比较 K2 前后相同长度的区间，检查 32 条切入历史回绕后统计仍有效。

## v0.11.0 Build 50 · FreeRTOS 消息队列

StudioQueues.h 在 FreeRTOS-Kernel V11.1.0 的 queue.c 中展开，FQU1 发布真实字段偏移、四个登记槽和最近 16 条任务上下文事件。仅对已验证的 RAM 读取，按 pcReadFrom 的下一槽重排 FIFO，通过 TCB 事件列表地址关联等待方。不要读空槽充当消息。K3、K4 第一次触发时才创建 Producer 和 Consumer。先验证四任务、栈和 CPU 实验，再检查空等、满等、回绕、超时和恢复，并与内核消息数和剩余槽数核对。

## v0.11.0 Build 50.1 · 普通固件

优先使用已有 Studio 记录。普通 AXF 或 ELF 只读分析须从调试类型取得实际字段偏移，校验 RAM 边界、链表和任务归属。没有证据时保留基础快照，避免将采样当作真实切换。PlainRTOS 是不含 Studio 钩子的 FreeRTOS-Kernel V10.5.1 回归固件，保持其独立，保留 Build 50 全套实验。

## v0.11.0 Build 51 · 同步与优先级继承

SyncRTOS 使用 V10.5.1、DWARF 3 与真实内核对象。保留 PlainRTOS 和原有抢占示例。同步页只读暂停状态，先核对句柄、结构体偏移和等待链表，再报告持有者、等待条件及任务通知。K1 争用总线，K2 释放，K3 和 K4 组成双位事件。测试中核对优先级恢复、自动清位和计数上限。

## v0.11.0 Build 52 · 任务诊断

Diagnosis 独立实验在单核 V10.5.1 比较二值信号量与互斥锁。K3 只让 Alpha 与 Beta 循环等待。仅凭互斥锁等待者及已验证持有者建立任务间依赖，保留超时标识。堆链表必须限制在 ucHeap 以内，校验总量、顺序与结束节点。诊断失败不得影响其他页面。

## v0.11.0 Build 53 · 诊断历史

历史仅保留当前 LabSession 的最近 32 次不同诊断快照，按采集顺序编号。同一 Tick 可能发生切换，不能仅按 Tick 判重。比较时按 TCB 地址关联，名称变化注明可能复用，不用剩余时间自然递减推断状态变化。JSON 不含堆载荷。

## v0.11.0 Build 54 · 离线诊断

离线窗口不得启动或写入仿真，不依赖当前固件。读取 RTOSHistory 时先限制文件大小和记录数，校验 TCB 关系、循环和堆块后才渲染。导入错误保留已有记录。确保真实固件诊断 JSON 往返后报告一致。

## v0.11.0 Build 55 · 条件暂停

只有显式运行至条件才推进时间，先检查起点。保持 24 次、每次 5 ms 的上限。检查过程复用串行会话与诊断历史。禁止把不可读或已消失的锁当成争用解除。测试覆盖起点命中、提前结束和到达上限。

## v0.11.0 Build 56 · 固件检查

载入前检查与运行时读取共用布局验证。静态检查不执行固件，不承诺对象已创建。检查报告仅包含文件名、内核静态信息和建议。区分内核基本符号、调试布局、显式登记区和离散采样。

## v0.11.0 Build 57 · 内置诊断示例

预览包必须在应用签名前采集并校验内置示例。八步讲解只绑定包内记录。普通导入不根据文件名、记录数量推断实验顺序。无 Renode 的本地构建允许省略示例。打包检查必须验证 JSON 存在并在解压后逐字节比对。

## v0.11.0 Build 58 · 地址模式

不要把地址采样合成为任务目录。当前地址来自暂停快照，上次采样可有其他地址，也可能漏掉当前地址。普通固件有可用任务表时优先使用。手动采样才可推进仿真，导出不得触发采样。

## v0.11.0 Build 59 · SPL 与 USART 访问宽度

- XYDSerialDMA 必须在 PAR 尚未写入时保存 SxCR 的 CHSEL、PL，后续全字写入替换旧值。保留 CH0 和 PL0 的显式写入，不能自动纠正固件选错的通道。
- 同时观察 ushort 和 uint 访问。CR3 只补充 DMAT，DMAR 由底层 USART 管理。禁止为刷新界面而读取 SR 或 DR。IDLE 到来前即使关闭 DMAR，也要保留待分帧的字节。
- 使用 --spl-dual 自动回归。--spl-tx 用于本地原始 Keil 固件。不得提交私人 AXF、工程、构建日志或许可信息。

## v0.11.0 Build 60 · 普通固件采样

使用 RTOSProbeWindow.offsetUS 统一计算推进、时间轴、地址和 CSV 的偏移。每档固定 80 点，只有用户点击采样才可推进。对照仅用当前会话最近两次完整同档结果。禁止把样本数当作内核切入次数或精确 CPU 时间。

## v0.11.0 Build 61 · PendSV 追踪

仅在暂停时显式开启普通固件追踪。保留原有 StudioTrace、手动采样和中断记录。不得移除其他监视点。只记录 PendSV 中有效 TCB 的变化，保留同 Tick、同时间戳事件的回调顺序。停止时冻结历史，重新开启才清空。追踪故障不能终止正常仿真。

## v0.11.0 Build 61 · 正式版发布

使用 release/v0.11.0 触发构建，GitHub Release 仅在 Mac 签名、界面、单元测试与 Renode 回归通过后发布。核对标签、main 和发布提交一致，最新正式版为 v0.11.0，下载 ZIP 与 SHA-256 文件后再次验算。不得替换已发布的旧版本文件。

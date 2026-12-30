# SmartLock 后续开发

## 2026-12-30 · Build 211 · 工程基线

从 codex/smartlock-native-20261229 最新远端接续。[验证记录](docs/development/smartlock-20261230.md#build-211)

1. 在 Mac 临时副本优先用 Xcode 跑 Debug、Release 和原生双外观窗口联测。从 Source 执行 bash Scripts/check-smartlock-mac.sh Debug c02 /path/to/Renode.app，依次换为 c04 和 nor。核对实际首次输入标记、当前差异刷新、空工程和拒绝错误固件。
2. 注意 nor 窗口用例中并接的 EEPROM 程序不会读取 SPI，另用 NORReadback.c 验证四地址读取。两类证据分开保留。
3. Build 212 用同一时间源的任务切入和外设事件深化 FreeRTOS 调试，补验历史筛选与清空。

## 2026-12-30 · Build 210 · 本轮结束

从 codex/smartlock-native-20261229 最新远端接续。[原生联测记录](docs/development/smartlock-20261230.md#build-210)

1. Build 211 优先在工程保存、关闭、重载后以合成数据验证 EEPROM 与 W25Q 四容量首个启动输入，明确工作副本与工程基线的区别。
2. 补验练习历史 A/B 跨筛选、掉电后手动编辑及清空历史。扩展短采样与异常报告检查。
3. 后续用同一时间源的任务切入和外设事件深化 FreeRTOS 调试。

## 2026-12-30 · Build 209 · 本轮结束

从 codex/smartlock-native-20261229 最新远端接续。[原生验收记录](docs/development/smartlock-20261230.md#build-209)

1. 在 Mac 配置 Renode 1.17.1，以内置合成程序逐步核对首次开机、登记、重启、清除，以及短采样、掉电和写保护的历史反馈。补验 A/B 跨筛选及清空。
2. 将同容量连续性检查延伸至工程关闭重开，单独验证 W25Q 工作副本，区分编辑和未完成写入。
3. 用有调度证据的合成教学样本核对入口与语音事件偏移，再研究任务切入区间关联。保留时钟来源和缺失证据提示。

## 2026-12-30 · Build 208 · 本轮结束

分支 codex/smartlock-native-20261229，先 fetch 并核对最新远端。已完成首次开机练习历史双记录对照源码。本轮未编译、未测试、未发布，按要求停在 Build 208。[交接记录](docs/development/smartlock-20261230.md)。

后续建议先在获准的 Mac 环境用 Xcode 编译并执行 XCTest，实际核对两种容量、正常与掉电、写保护、跨筛选、清空历史及窄窗口。再补齐首次开机练习各步预期与实际反馈的差异提示，最后处理教学存储工程跨冷启动的连续性复查。仅使用合成教学数据。

## 2026-12-30 · Build 207 · 第二阶段

分支 codex/smartlock-native-20261229，先 fetch 取最新提交。开机练习按介质、掉电反馈和内容变化筛选已写入源码。下一步在开机练习历史增加选定两次启动的配置、状态和总线计数对照，区分不同容量。 [本轮开发记录](docs/development/smartlock-20261230.md)。只开发 Mac 原生应用，本轮未构建、未测试、未发布。

## 2026-12-29 · Build 204 · 第二阶段

开发分支 codex/smartlock-native-20261229，先核对远端。c9dc16f 保留任务切入差异位置，5c64134 补齐同步与嵌套栈示例。[验收记录](docs/development/smartlock-20261229.md#build-204--原生教学跟踪示例)。d55db0f 已实测同步区间与栈三组往返对照。86515d6 已核对三类跟踪切换、重开和导入复位。2afb76f 已在 Mac 验证独立 FreeRTOS 实验三份 CSV 同时导入，详见[验收记录](docs/development/smartlock-20261229.md#mac-独立教学实验导出至原生窗口)。下一步将导出到 Mac 原生解析的回归固化，并改进多场景定位。只使用合成输入，原课程同构建固件和实物仍待验。

## 2026-12-29 · Build 203 · 第二阶段

codex/smartlock-native-20261229，从最新远端接续。7bf04f2 增加进度窗口。本构建补齐回读系统面板联测。f485185 已通过 Mac 双配置、双外观、语音四模式及两容量回归，普通 Release 系统面板选取和回读成功。[交接记录](docs/development/smartlock-20261229.md#build-203--四模块分步进度)。4f422c7 已接入分步 CPU 摘要，87d5caf 支持六场景入口时间差，ba5c583 在节拍内定位首个不同的原始序号。下一步核查任务切入回跳后对照位置、批量导入复位以及同步与栈余量观察。只使用合成练习，未发布。

## 2026-12-29 · Build 202 · 第二阶段

分支 codex/smartlock-native-20261229，源码 b53fc80。先 fetch 核对远端。分步结果独立副本已完成两容量联测和 Release C02 跨进程路径回读。[验收记录](docs/development/smartlock-20261229.md#build-202--分步练习独立-eeprom-副本)。已增加四种练习与已核对副本的类别对照。继续核对系统面板「回读」和两容量取消恢复，见验收记录末尾。仅用合成输入。原课程同构建 AXF / HEX、实际硬件仍待验。未发布。

## 2026-12-29 · Build 201 · 第二阶段

分支 codex/smartlock-native-20261229，源码 6673019。先 fetch 核对远端。NV400F 分步观察已在四种模式下与普通启动对照，Release 正常模式实点通过。[验收记录](docs/development/smartlock-20261229.md#build-201--nv400f-分步观察)。下一步核对现有 EEPROM 合成记录练习与存储副本隔离机制，推进分步输入结果的显式保存、冷启动回读与取消恢复，避免覆盖用户存储工程。原课程同构建 AXF / HEX、实际硬件仍待验。未发布。

## 2026-12-29 · Build 200 · 第二阶段

分支 codex/smartlock-native-20261229，源码 72754c6。先 fetch 核对远端。三种分步练习均已集成，键盘单键 5、组合键 7 + 9、关闭及超时恢复已有 Mac 运行证据。[验收记录](docs/development/smartlock-20261229.md#build-200--键盘分步练习)。下一步核对 NV400F 合成命令与 BUSY 时间关系，推进原生分步反馈，再连接合成 EEPROM 练习。原课程同构建 AXF / HEX 和实板仍待验。未发布。

## 2026-12-29 · Build 199 · 第二阶段

开发分支 codex/smartlock-native-20261229，源码 97dbd6e。先 fetch 核验分支。MG200 分步按放和 MFRC522 单次启动三次扫描均已接入 Mac。普通 Release 读卡和时间轴关闭重开已实点。[验收记录](docs/development/smartlock-20261229.md#build-199--mfrc522-分步练习)。下一步优先检查触摸键盘扫描固件，接入按下、保持和松开的分步输入，复测关闭练习及超时恢复。后续再联动语音与合成 EEPROM 练习。仍缺原课程同构建 AXF / HEX，未做真实硬件验收。未发布。

## 2026-12-29 14:49 · Build 197 · 第二阶段起步

codex/smartlock-native-20261229，源码 18d4dac。[Mac 验收与边界](docs/development/smartlock-20261229.md#第二阶段起步--build-197)。原生输入时间轴已能预览、回退并按选中项冷启动，17 种合成预设经虚拟 CPU 验证。下一步先在普通 Release 实点播放、暂停及关闭重开，再以合成 MG200 按放与移开为首例，验证同一次虚拟 CPU 运行中的输入切换与事件时间。保留预览和实测的区分，逐项扩展到读卡、键盘、语音和 EEPROM 模拟认证。上一阶段单选面板问题仍待查。未发布。

## 2026-12-29 14:30 · Build 196

开发分支 codex/smartlock-native-20261229，源码 79c72a6。先核对远端最新提交。[第一阶段验收与边界](docs/development/smartlock-20261229.md#单文件跟进)。六型号存储工程、批量编辑与撤销、异常实验、恢复默认引导、BUSY 区间及单选入口已集成。启动报告和存储工程用途不同，工程仅显式保存本地副本与型号。原课程同构建 AXF / HEX 与实际硬件仍待验。未发布。普通 Release 路径读取通过，系统选择器「打开」仍可变灰，优先对比普通前台鼠标与辅助功能行为。

## 2026-12-29 10:02 · Mac 原生接续入口

分支 codex/smartlock-native-20261229，源码 271dc20，保留 Build 189。先抓取最新提交并核对工作树。最终 Xcode Debug、Release 各 582 项通过，双外观验收通过。合成虚拟 CPU 分批共 80 次。见[分批记录与限制](docs/development/smartlock-20261229.md#最终应用验收与交接)。

优先复核正常启动后系统多选面板只选一份 schedule.csv 时「打开」间歇禁用。异步面板确认三份和取消返回均通过。建议比较普通前台启动、系统辅助功能选择与手动鼠标选择，记录面板启用状态和确认后任务行。内置示例可直接核对 4、5、740 tick 差异。原课程 0x12 同构建 AXF / HEX、实板及接线仍待验。

## 2026-12-29 09:27 · Mac 手动接续

继续使用 codex/smartlock-native-20261229，保留 Build 189。229002e 已用 Xcode 27.3 通过 582 项和签名应用双外观八窗口、NV400F 四种反馈。已补启动对照的存储参数和实际统计。24bc0d2 的 C04 两种外观共 18 次虚拟冷启动通过。8c515e9 已通过六组双定时器对照。三类输入、四容量 W25Q 和 FreeRTOS 系统多选及取消均通过。内置切入示例已实际点击验证 4、5、740 tick。接续复测异步文件选择器。[详细交接](docs/development/smartlock-20261229.md)

## 2026-12-29 06:40 · Mac 原生第二轮（本次最后一轮）

从 `codex/smartlock-native-20261229` 最新远端头接续。第二轮从 `048b1a1` 开始，源码至 `b098183`，之后含交接。保留 v1.1.1 Build 189。详见[两轮实现、检查和待验收项](docs/development/smartlock-20261229.md)。新增「F401 启动对照…」，可固定基准、对照输入输出、恢复三类输入预设并定位故障采样。无新报告时保留旧采样。FreeRTOS 可同时保留三类教学 CSV，入口 TSV 在语音与任务窗口共享。语音事件可按命令筛选，候选文件仅记属性，无播放。

两轮仅在云端 Linux 做轻量检查。后续获准 Mac 验收时优先验证 SwiftUI 构建、窗口联动、失败恢复和导入面板。运行中逐键、热插拔、任意 UID、连续调度流及真实语音映射均仍无对应接口。未启动额外轮次。

## 2026-12-29 00:30 · Mac 原生第一轮

后续从 `codex/smartlock-native-20261229` 最新远端头接续，保留 v1.1.1 Build 189。先读[本轮实现、检查和接口缺口](docs/development/smartlock-20261229.md)。已加入 GPIO 复用、MG200、MFRC522、触摸键盘和 FreeRTOS 原生观察窗口。仅做云端语法和合成纯逻辑检查，Mac 未验收。第二轮仍只写 Mac 端，不扩展仿真底层或网页。

## 2026-12-28 云端接续

开发分支 `codex/smartlock-nightly-20261228`，保留 v1.1.1 Build 189。先看[按时间记录的测试和未决事项](docs/development/smartlock-20261228.md)。本轮仅使用隔离教学仿真与合成数据。

- **Mac 原生存储入口** 已接入「仿真 → F401 存储…」和「F401 固件 → F401 存储…」。[原生验收清单](docs/smartlock/ACCEPTANCE.md#mac-原生存储窗口)记录 Mac 双外观签名应用实测。997653a 的完整 Xcode 27.3 测试已通过 575 项。「载入固件 → 首次开机练习」已使用随应用打包的合成 ELF。原生窗口已加入十六进制查看和 EEPROM 副本编辑，Mac 双外观已检查窄幅渲染和单字节另存，1ee9ee5 的签名 Debug 应用两种外观各完成 7 次虚拟 CPU 冷启动。997653a 已通过 Mac Release 575 项和双外观。94b6941 的独立窗口板型往返已通过浅色、深色检查。b9e4d2a 在 Mac 通过 575 项及双外观的菜单、窗口缩放重开、异常镜像和面板取消。浅色系统面板已实际点击打开与保存。cd50ba6 的原生字节对照通过 Xcode 578 项、双外观 14 次启动。2a0c67f 通过 579 项及 C04A 两种外观共 18 次启动，含第 7 ms 中断恢复。05058dd 的原生 W25Q 扇区导航与四容量并接保持通过双外观 16 次启动。1b59d64 的 NV400F 窗口通过 579 项和双外观 8 次自检。[Mac 复验入口](docs/smartlock/ACCEPTANCE.md#mac-原生复验入口) 的 Debug voice 已完整通过。8f1e8ab 入口表通过 Xcode 582 项和双外观示例网格。新增入口表状态保留检查。下一步用 STUDIO_CHECK_STARTUP_TABLE=interactive 核对真实选择器，并记录 Release 完整结果。原云机还需读 evening-d470-release 的退出码。
- **当前优先** 在同一 SmartLockBench 中完善原生编辑和连续启动。最终使用 Xcode 27 和 macOS 27 实际验收。停止扩大独立网页范围，Chromium 只作辅助检查。
- [离线实验室](docs/smartlock/lessons.html)汇集 8 项练习。在仓库根运行 `python3 -B Source/Scripts/pack-smartlock-lessons.py SmartLock-Lab.zip` 另存教学包。
- 早先的 EEPROM 掉电 6 组、合成记录 27 次启动和 MG200 五种导出已补全退出码。WFI 键盘固件的 Linux Debug 和 Release 各 482 + 91 项，Release F401 全部 34 组和 245 项工具自检均退出 0。
- 新增 `--eeprom protected-c02` 后 Debug 482 + 92 项、49 项 CLI 参数及五种 EEPROM 探针通过。32 次合成记录启动、8 次冷启动、[双副本恢复](docs/smartlock/README.md#合成双副本恢复)18 次启动、Linux Release 482 + 92 项、245 项工具自检和 35 组 F401 均已退出 0。
- [EEPROM 编辑器](docs/smartlock/eeprom.html)可预览页尾回绕、重复地址覆盖及掉电结果，只另存副本。双页开机预估与 6 次虚拟 CPU 启动联测通过，18 字节页尾写入已用 C02/C04 模拟 GPIO 验证。双副本练习可预估冲突与修复。[W25Q 对照](docs/smartlock/nor.html)覆盖四种教学容量，另见[掉电与写保护](docs/smartlock/README.md#w25q-掉电和写保护练习)。
- 离线输入练习可从 [MG200](docs/smartlock/mg200.html)、[换卡与 SPI3](docs/smartlock/cards.html)、[三维触摸键](docs/smartlock/README.md#离线触摸键盘实验)进入。
- [任务时间轴](docs/smartlock/schedule.html)可导入六场景入口表、任务切入、同步和栈 CSV。独立 F401 探针另有[启动异常对照](Source/Firmware/SmartLockRTOS/README.md#启动异常对照)，可比较调度前停留、预挂起和符号缺失。
- Mac 原生验收以本节首条及测试记录为准。Safari 和实板待验。原始发送 0x12 的同构建 AXF / HEX 仍缺，未核实 J3 或电机接线。勿将独立示例的结果套用于课程工程。

## 当前接续入口

从开发分支 [v1.1.1 · Build 189](docs/releases/v1.1.1.md) 接续。main 仍为 [v1.1.0 · Build 188](docs/releases/v1.1.0.md)。原开发分支 `codex/smartlock-nightly-20261227` 的合入点为 `5c55a2a`。先读[云端交接](docs/development/smartlock-20261227.md)和[验收记录](docs/smartlock/ACCEPTANCE.md)。下文按时间保留历史记录，同一测试以最后一次完成的结果为准。云端工作仅限隔离教学仿真。硬件核对项为资料缺口，不在本轮授权范围内。

- 原来发送 0x12 的课程同构建 AXF 与 HEX 仍缺。拿到对应文件后，用[本地启动对照](docs/smartlock/README.md#本地启动对照)区分 PC4、PC5、任务入口与模型反馈。不要上传固件或原始日志。
- 独立 FreeRTOS 语音实验、六外设空闲对照和 TIM3、TIM2、USART2 只读观测已有 Linux 实跑。Mac 开发分支已通过双定时器自检和切换到语音探针时的控制层清理测试。下一步在图形桌面复核 F401 菜单、详情窗口、切换用户镜像及浅深色外观。保留 J3 空置与开关矩阵待核。
- Build 189 已接入[单次复用时间轴](docs/smartlock/README.md#查看单次复用时间轴)。保留 J3 断开。记录累计高电平时间，不推算实际输出波形。
- Build 190 在 Mac 桌面核对应用保存窗口与 Safari 文件选择。依次载入两份 25 列表、切换到时间轴、导入单次 CSV、返回双表。检查同刻写入、截断显示、窄窗口、打印和两种外观。使用完整 Xcode 运行 XCTest。
- Build 191 对照课程固件的语音等待与任务入口。缺少对应镜像时保留待验收状态。随后推进 SmartLock EEPROM 跨重启持久化，分别验证复位、断电和清空存储后的首次开机逻辑。

## 长期验收清单

1. 在有桌面的 macOS 27 上验证浅色、深色和独立窗口。依次切换 F407、SmartLock、F103、SmartLock、F407，确认原固件目标不变。核对 PC6 → U1.37、MFRC522 → U11、P1 → 背面。补跑完整 Xcode 下的 XCTest。
2. 核实 V2.51 板长、宽、厚、安装孔、模块高度、Pin 1 和线束。用实板通断表核对 S2/S3/S4 与 V2.3 第 5 页。资料不一致的引脚继续标为待核。
3. 用实板逻辑分析仪同步采集 PC4 和 PC5，核对 NV400F 忙闲极性、命令间隔与播放完成时刻。保留手动输入用于对照。补测时钟切换与 SysTick。
4. SPI2 已实现 RGB565 显存与三维画面，补充实板偏移、背光极性和初始化序列比对。USART6 已实现 MG200 课程协议子集。补测在任务中实际调用录入的课程固件，并用实板抓包校验 PC0、PC1、PC6、PC7 的正常、超时、断电和错误响应。串口路由只采用实测开关矩阵。
5. SPI3 已接入 MFRC522 单卡识别。CY8CMBR3116 已有离线页与 Renode I²C1 轮询探针。下一步在桌面验证键盘菜单和离线页，核对实板地址、使能位、XRES 恢复时间和课程驱动。确认使用硬件 I²C 还是 GPIO 模拟时序后，再用课程固件做按键输入验收。对照实板采集读卡器复位、片选、IRQ 与超时。
6. EEPROM 已支持 PA8 / PC9 软件 I²C。核对 U4 丝印、A2/A1 和 WP 接线，采集写周期。后续验证课程固件的登记、读回与断电重启，默认冷启动不保留存储内容，显式传递合成镜像已支持。
7. U10 已接入 SPI1 教学模型。用实板丝印和 0x9F 读回核对型号，再用课程 SPI1 驱动复测。当前课程代码只有 SPI3 读卡驱动，保留 U10 型号待核标记。
8. NV400F 已支持四种 BUSY 反馈。用原课程同构建验证正常播放、持续忙和超时对启动任务的影响。无线和外接执行器仍需确认接线。把模拟输入、外设模型输出与固件观测分列，最后对智能门锁课程工程做端到端验收。

## 2026-12-27 第九阶段

[云端交接](docs/development/smartlock-20261227.md)记录独立 NV400F 探针、命令与边界。Linux Renode 已实跑正常、反相、持续忙、无应答、40 ms 与 60 ms 复位。接续 Studio 入口验证。仍需同一未经修改的课程 AXF 与 HEX 核对任务启动。合成标记不能代替课程结果。

Linux 无界面 29 项已通过，复测时将 arm-none-eabi-gcc 放入 PATH，确保八份 F401 探针实际重建。三维离线回归请在副本运行，避免覆盖图片。

Studio 已接入 NV400F；Linux 辅助工具的 --voice normal、inverted、stuck、silent 四种探针实跑通过。Mac 菜单和用户课程镜像仍待验。下一步复核 Linux 整套自检、工程替换及旧板回归。

## 第二轮 07:15 接续

从 4ad9925 恢复。Linux 已修正非空项目目录与文件替换，Debug 自检 245 条通过，复跑 XCTest 479 项和 Swift Testing 77 项通过。具体环境与边界见[交接](docs/development/smartlock-20261227.md)。继续核对 Renode 的启动失败清理、旧板与课程任务证据。Mac GUI 和 Xcode 测试独立待验。

9935b01 后完成宿主超时与清理回归。上轮后台的 F407 板卡、仪器、SPI NOR、断电及 F103 双板日志已核对。共享主机使用 STUDIO_RENODE_TIMEOUT_SCALE=6，禁用时恢复原超时。第二轮复跑 29 项无界面和 12 项参数检查通过。

F401 现可用 --observe-tasks 分辨任务入口与串口文本。另一个 14,008 B 构建在 normal 下命中 Task1 与 Task2，未命中 NV400_SendCMD。不要将此样本视为先前发送 0x12 的固件。下一步以独立 FreeRTOS 教学工程检验后续任务是否实际调度。保留原课程同构建、Mac、原板时序和实板验收缺口。

9267149 后补入[独立 FreeRTOS 教学实验](Source/Firmware/SmartLockRTOS/README.md)。高忙和低忙实际调度 Task1、Task2，持续忙和无应答分别超时，未进入后续任务。该实验有独立的内核与任务逻辑。继续检查 PC5 时序窗口边界、损坏帧及恢复，并核对 Linux Release 与旧板复跑。

独立 PC5 边界脚本已跑通，软件窗口包含上下限，越界 1 µs、错配及截断均未触发忙，随后恢复。继续核对整组 SPI NOR 与 F407 仪器、Linux Release。后续独立观测应保留 J3 空置与无线开关路由未知，不能据原理图推断实际通断。

第二轮 F401 使用 check-smartlock.sh 跑完 27 个冷启动场景，F103 启动及外设、F407 --fixture 和离线自检复跑通过。新增 check-legacy-boards.py 可选 core、examples、storage、rtos，参见[使用方式](Source/README.md)。以[交接日志](docs/development/smartlock-20261227.md)区分第一轮后台执行、第二轮实跑与仅命令路由测试。

第十阶段准备已检查 F401 内部 TIM3 CH1、TIM2 CH2 和 USART2 TX 隔离，详见[验收记录](docs/smartlock/ACCEPTANCE.md)。尚未设置 GPIO 复用或建立无线与执行器模型。原板路由不确定，后续优先在断开默认值下验证合成输入、失效与复位，保留原课程启动验收缺口。

第二轮 07:45 已验证 --case normal --with-peripherals。六模型同时挂接时，教学程序仅使用语音，其他五个模型保持空闲，任务时刻与单模型一致。40 个 Swift 文件通过 Apple Silicon 目标的语法解析。继续查看 Release、旧板与仪器实跑结果，仍不得把语法检查视为 Mac 构建。

07:52 复测内部通道独立复位和串口禁用丢弃，旧板 examples 三组共 47 条通过。第二轮仪器仍须确认去除宿主外层限时后的完整退出码。Linux Release 编译与 macOS 实机构建分开记录。

## 第三轮 09:44 接续

从 937b48b 继续。已核对第二轮后台的 Linux Release 481 项 XCTest、77 项 Swift Testing 与仪器 26 项通过。独立通道测试改为批量运行带序号的脚本，连续三次收齐全部快照，37 项无界面通过。下一步在 Studio 的 F401 固件入口增加可选的内部通道观测。保持 J3 空置、无线选路未知。原课程同构建、Mac GUI 与实板验证仍缺。

09:54 从 5e5c33c 接入可选的 --observe-io 和 F401 固件菜单。Linux Debug 481 项 XCTest、79 项 Swift Testing 通过。Studio 两次冷启动验证合成 ELF / HEX，开关观测前后的原报告一致。详见[操作说明](docs/smartlock/README.md#只读观测内部通道)。继续检查单 HEX 和任务入口联合观测。外部选路仍未连接。

10:01 已核对单 HEX 和 normal 双观测。14,008 字节构建的两路定时器在 1000 ms 均为 PWM1、CCR=0，USART2 无发送，NV400_SendCMD 未命中。新增[六场景启动对照](docs/smartlock/README.md#本地启动对照)，独立教学程序已跑完六组。原始等待 PC4 的课程同构建 AXF 与 HEX 到位后，用该命令先核对 Flash，再逐场景定位任务入口，勿用其他构建替代。

10:10 在 8c5a4f6 之后完成四种语音反馈的六外设同挂验证。新增串口计数、内部通道末态和报告缺项、重复项检查。四组与单接语音的任务入口结果相同。继续核对边界重测、另一课程样本的六场景表及新版 Linux Release 与旧板回归。详见[交接](docs/development/smartlock-20261227.md)。

10:17 直接监视器的 BUSY 边界已通过。0x34 最后上升沿早于 0x12 完成 1 µs 时被拒，先运行至完成再同刻写入或晚 1 µs 时接收。参见[执行顺序与边界](docs/smartlock/ACCEPTANCE.md#接收窗口与坏帧恢复)。固件自检仍独立执行 CPU。

10:35 旧板 core 与 storage 在新版 Linux Debug 下 376 条通过。暂停虚拟 CPU 的独立 PC5 边界脚本连续两次通过。以[第三轮交接](docs/development/smartlock-20261227.md)区分旧板核心、存储、F401 内置场景与 Linux Swift 测试结果。

10:52 F401 内置 27 个冷启动场景、最终版 43 项无界面测试全部通过。内置镜像与课程样本的结果单独记录。新版 Linux Release 尚在编译。

11:03 新版 Linux Debug 与 Release 各通过 481 项 XCTest、79 项 Swift Testing。Release 工具另验离线 245 条、参数 19 组和 --observe-io 的 ELF / HEX 双启动对照。测试命令与范围见[交接末节](docs/development/smartlock-20261227.md)。接续基线为 bbb699a 后的独立分支最新文档提交。原课程同构建、Mac GUI 与 Xcode、原板时序和真实器件资料仍待补。

## 第四轮 13:54 接续

从 09f23d6 恢复。新增独立内部通道观察器，按模拟时钟累计 TIM3 CH1 与 TIM2 CH2 的边沿、高电平时间和两路同时为高时间。14 次统计快照、20 次定时器快照和 USART2 隔离实跑通过。下一步接入 --observe-io，验证工作过又停止的通道。J3、无线选路与实物均未接入。

16:24 从 2fa2c17 接续。--observe-io 与 Mac 详情共享两路累计统计。Linux Debug、Release 各通过 481 项 XCTest 和 81 项 Swift Testing。默认仍关闭。持续输出与首次更新后关闭的合成镜像见[验收记录](docs/smartlock/ACCEPTANCE.md#第四轮--捕捉启动中途结束的输出)。原课程同构建和 Mac 界面仍待核对。

16:29 启动对照表追加内部输出全程统计，四组 FreeRTOS 六外设仿真和 45 项无界面测试通过。后续可按[操作说明](docs/smartlock/README.md#本地启动对照)对照启动时短暂输出和末态。仍需原先解出 0x12 的同一构建，Mac 上验证「F401 固件 → 只读观测 TIM3、TIM2 与 USART2 → 冷启动 → 详情」。保持网络、J3 和实际门禁断开。

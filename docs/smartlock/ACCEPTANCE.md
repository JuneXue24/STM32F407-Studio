# SmartLock 模型验收记录

## Mac 原生复验入口
2026-12-30 · Build 205–207 · 本轮只改 Mac 源码，未构建、未测试。见[待验清单](../development/smartlock-20261230.md#北京时间-0535-阶段交接)。下方历史通过记录不适用于这些新提交。


2026-12-29 · Build 204 · 86515d6。FreeRTOS 教学跟踪支持任务切入、同步和栈示例，原生窗口可查看观察点间隔与同深度往返，切换与重开保留每类独立状态。[验收步骤与结果](../development/smartlock-20261229.md#build-204--原生教学跟踪示例)。

2026-12-29 · Build 203 · ba5c583。Xcode Debug、Release 各 589 项通过。复验时从「仿真」打开分步练习进度，完成分步操作后观察采样，再从存储回读副本，确认进度不变。FreeRTOS 入口表选 normal 基准，对比 off 与 inverted 的 xPortStartScheduler 差值。切入示例在 4 tick 定位 normal 第 2 条。[命令、退出码和证据边界](../development/smartlock-20261229.md#build-203--分步采样与任务切入定位)。

2026-12-29 · Build 196 · 79c72a6。Xcode Debug、Release 各 582 项通过。31c06a1 双外观 C04A 18 次，NV400F 8 次。脚本自动检查两次应用启动间六型号工程一致性。交互单选测试需单独设置 STUDIO_UI_CHECK=浅色、STUDIO_CHECK_STORAGE_PANELS=1、STUDIO_CHECK_TRACE_PANELS=single，选择本次临时 schedule.csv。详见[验收限制](../development/smartlock-20261229.md#单文件跟进)。

2026-12-29 09:57 · 271dc20。Xcode 27.3 Debug 和 Release 各 582 项通过，0 失败、0 跳过。签名应用改用附着在教学跟踪表单上的异步多选面板。Debug 浅色下实际选择三份 CSV 并验证返回，双外观下取消后仍保留记录。078c6d0 的正常应用已实点验证内置示例 4、5、740 tick 的差异及跳转。b0a9ae7 的 Release nor 验收退出 0，W25Q16、32、64、128 在两种外观共 16 次启动。正常启动 Release 后，单份 CSV 的「打开」仍会间歇禁用，确认待验。这里的不同批次均为合成教学输入。

2026-12-29 · Mac 原生开发分支。b0a9ae7 在 Apple Silicon、macOS 27.3、Xcode 27.3 上通过 Debug 和可测试 Release 的 481 项 XCTest 与 101 项 Swift Testing，各 582 项，均无失败或跳过。Debug 签名应用在浅色和深色下执行八个 F401 菜单窗口复用、520 × 460 pt 缩放、FreeRTOS 节拍差异与原序号、自检多选面板取消、原有三类记录保留。另在浅色系统面板实际多选 schedule.csv、stack.csv、sync.csv 并确认，合成文件一次载入，退出 0。详见 [逐批次证据](../development/smartlock-20261229.md#存储与探针联测)。

2026-12-28 21:52 · 8f1e8ab · Apple Silicon、macOS 27.3、Xcode 27.3。Debug 通过 582 项，无跳过或失败。入口表的六场景解析、失败边界和受限本地读取通过。签名应用双外观验证三列示例网格，真实 TSV 选择器交互待验。5b3ac51 已在独立目录完整跑通下方 Debug voice 命令，含 579 项、签名校验和两种外观各四次合成自检。

在独立检出目录的 Source 下执行。需要已配置的 Xcode 27 与 macOS 27 桌面。每条命令使用新的临时目录，若要指定已有的父目录可设置 STUDIO_CHECK_OUTPUT。脚本会打印目录路径并保留 xcresult、汇总、签名应用、日志和最终退出码。Release 测试打开 ENABLE_TESTABILITY，不用于发布。CPU 场景分别执行，第二个参数选择一组，第三个参数指向 Renode 1.17.1。

```sh
bash Scripts/check-smartlock-mac.sh Debug panels
bash Scripts/check-smartlock-mac.sh Release c02 "$R"
bash Scripts/check-smartlock-mac.sh Debug c04 "$R"
bash Scripts/check-smartlock-mac.sh Debug nor "$R"
bash Scripts/check-smartlock-mac.sh Debug voice "$R"
bash Scripts/check-smartlock-mac.sh Debug mux "$R"
bash Scripts/check-smartlock-mac.sh Debug finger "$R"
bash Scripts/check-smartlock-mac.sh Debug reader "$R"
bash Scripts/check-smartlock-mac.sh Debug keys "$R"
```

- 24bc0d2 的 C04 两种外观共 18 次冷启动，包含 1 ms 与 7 ms 掉电。8c515e9 的 mux、finger、reader、keys 对应 12、10、8、8 次冷启动，各批次退出 0。由签名 Debug 应用分别执行 smoke-ui.sh，三类输入按同固件连续采样验证固定、对照、解除固定。
- 2a0c67f 的 Xcode Release 测试构建通过 579 项和两种外观共 14 次 AT24C02 启动。
- 05058dd 的 Debug 签名应用在两种外观各完成四种 W25Q 编程、擦除和另存，再分别并接 EEPROM 冷启动。第二次不发 SPI 事务，核对全片保留。
- 1b59d64 的 Debug 应用用仿真菜单打开语音观察窗口，两种外观各验证四种 NV400F 模型反馈。内置自检只产生合成标记，未验证课程代码的 FreeRTOS 调度。上述结果来自各自的 Xcode 与 smoke-ui.sh 调用。

## Mac 原生存储窗口

2026-12-28 21:30 · b9e4d2a · Xcode Debug 575 项通过。签名应用已通过真实菜单动作、窗口复用和重开、520 × 460 pt、异常镜像与防覆盖。浅色和深色均检查系统面板取消。浅色额外完成系统「打开」「保存」按钮交互，逐字节核对结果。

- 在 Source 运行 `STUDIO_CHECK_STORAGE_PANELS=1 bash Scripts/smoke-ui.sh "$APP"` 自动验收两个面板的取消行为。APP 指向独立打包的应用。
- 若需交互复验，用 `STUDIO_UI_CHECK=浅色 STUDIO_CHECK_STORAGE_PANELS=interactive "$APP/Contents/MacOS/STM32VirtualLab"`。在预设临时目录只选 synthetic.bin，点「打开」。第二个面板自动取消。确认目录未变，保存为 copy.bin。每个确认面板等待 42 秒，路径不符合预期即失败。检查结束自动清理该批临时数据。

2026-12-28 14:51 · 94b6941 · Xcode 27.3 Debug 测试通过 575 项，无失败或跳过。签名应用在两种外观的独立板卡窗口均完成 F407 → F401 → F103 → F401 → F407，核对旧标志清除、三维资源切换和工作副本保留。通过控制层触发，未点击系统文件面板。

2026-12-28 14:43 · 997653a · Apple Silicon，macOS 27.3，完整 Xcode 27.3 (27C47)。STM32VirtualLab-Package 方案 Debug 测试成功。xcresult 为 575 项通过、0 失败、0 跳过。独立 SwiftPM Debug 同样通过 481 项 XCTest、94 项 Swift Testing。Xcode 产物打包并本地签名，真实桌面浅、深外观分别执行 12 项 F401 检查，含 472 × 380 pt 网格渲染、单字节编辑、另存全片和原文件比对。此前 86165cc 的应用工具通过 32 次随包合成固件冷启动和 35 组 F401，均退出 0。

2026-12-28 14:33 · 86165cc · Apple Silicon，macOS 27.3 (26C62)，Command Line Tools，Apple Swift 6.4.4，SDK 27.3。签名 Debug 应用在真实桌面两次打开并自动退出。浅色和深色各有 10 项 F401 检查通过，整批退出 0。92 项 Swift Testing 退出 0。当时尚无完整 Xcode，本项已在 14:43 补验。详见[执行记录](../development/smartlock-20261228.md)。

以下清单用于复验。第 1 项中的 Debug 应用和 Swift Testing 已执行。第 2–5 项中自动覆盖了存储独立窗口、两种自检载入、写保护容量、三种练习动作、合成文件导入与另存和 PA0 互斥。本节首条已补充面板与缩放结果。

1. Apple Silicon 上用完整 Xcode 打开 Source/Package.swift，编译 STM32VirtualLab，运行 XCTest 和 Swift Testing。用 Scripts/package-app.sh 构建签名应用，再运行 Scripts/smoke-ui.sh。浅色和深色都应出现 F401 存储窗口、EEPROM 自检、写保护容量和 SPI Flash 自检四项记录。缺少桌面时退出 77，不能计为通过。
2. 分别从「仿真」菜单和 F401 固件菜单打开「F401 存储…」，确认窗口复用，最窄 520 pt 下可滚动。检查关闭、重开、主板停靠和 F407 / F401 / F103 往返。主工作台固件及其介质不可改变。
3. 用合成教学固件导入 256 B 副本。切换 AT24C02 写保护，冷启动并另存，比较原文件和副本。切回可写连续运行两次，观察是否沿用上次结果。再切换 C04A 和四种 W25Q，验证各容量独立。取消导入、文件容量错误、同名保存和固件校验失败均须保留旧副本。
4. 模拟掉电只在单次推进时可选。核对 PA0、手动 PC4、KEY1 的互斥，复核掉电后下一次不再选中。内置自检从空白开始，结果仅可另存。切换教学固件前取消确认，应完整保留全部副本。

5. 在原生窗口检查三份首次开机练习的切换，按[使用说明](../../使用说明.md)核对合成状态码。冒烟测试通过控制层读写临时合成副本，不能覆盖系统文件选择器和用户点击。命令行可在 Source 下运行 `python3 -B Scripts/check-smartlock-records.py "$H" "$R" --bundled` 复测内置资源，重建时用 `bash Scripts/build-smartlock-records.sh`。

### 原生控制层与虚拟 CPU 联测

2026-12-28 21:39 · 2a0c67f · Xcode 27.3 Debug 579 项通过，签名应用两种外观各完成 9 次 AT24C04A 联测。设置 `STUDIO_SMARTLOCK_EEPROM=c04` 和下文的 Renode 路径。第七次在清除流程第 7 ms 切断写周期，只保留已清空的记录。第八次读回 0x16，第九次清标志并收到 0x13。每次核对 512 B。默认 C02 仍为七步。cd50ba6 已用 C02 验证对照功能和 14 次启动。

2026-12-28 14:48 · 1ee9ee5 的签名 Debug 应用实际通过两种外观各 7 次冷启动，命令退出 0。997653a 的 Mac Release 另通过 575 项测试、签名校验和两种外观窗口检查。这里的 0x12 是模拟存储状态，与课程语音命令不同。

在 Source 目录选用测试构建和 Renode 1.17.1。仅使用合成数据。命令会在浅、深外观各运行一次。

```sh
STUDIO_SMARTLOCK_RENODE="$R" bash Scripts/smoke-ui.sh "$app"
```

应依次看到 0x10、写周期内掉电、0x16、0x11、0x12、0x14、0x13。每次检查 256 字节的工作副本和仿真器输出。该步骤通过原生窗口共用的控制器调用冷启动，不自动点击系统文件面板。

## C02 写保护与扩展存储回归

2026-12-28 北京时间 10:48:08 结束，14:18 核对。Linux SwiftPM Release 482 项 XCTest、92 项 Swift Testing、245 项工具自检、35 组 F401 全部退出 0。合成记录 32 次启动、冷启动 8 组、双副本 18 次启动均完成。此批次在 Mac 原生存储入口开发前执行，未验收 AppKit、SwiftUI 或 Xcode。

## WFI 键盘固件和 Release 复测

2026-12-28 07:56 · Debian 13 · Renode 1.17.1。Debug 和 Release 资源均与提交的键盘 ELF 逐字节相同，SwiftPM 两种配置各通过 482 项 XCTest 和 91 项 Swift Testing。最终 Release 的 34 组 F401 测试包含按键扫描、同时按键、断开和长按退格复位。09:26 补测 Release 工具自检 245 项。各命令退出 0。详细范围见[执行记录](../development/smartlock-20261228.md)。

## 第二轮 F401 全量回归

2026-12-28 07:13 · Debian 13 · Renode 1.17.1。Linux Release 482 项 XCTest、90 项 Swift Testing 通过。固定 Release 工具运行 33 组内置 F401 仿真，五种 MG200 场景随运行导出合成事件并用 Node 核对，均退出 0。见[详细范围](../development/smartlock-20261228.md)。不含外部课程镜像、Safari、Mac 窗口和实物测试。

## 合成存储实验

2026-12-28 · Linux · Renode 1.17.1。[复现步骤](README.md#eeprom-跨复位与跨冷启动)与[各批次记录](../development/smartlock-20261228.md)。仅验证教学模型。

| 范围 | 检查方式 | 结果 |
|---|---|---|
| AT24C02 与 C04 页回绕及复位 | 机内 Reset，对比擦除态和启动标志 | 2 种容量通过 |
| 跨进程启动 | 首次、已有、异常标志各两组，另加一次写保护 | 7 组通过 |
| 页提交 | 暂停 CPU 后由虚拟引脚驱动，STOP 后 4999、5000、5001 µs 切断 | 两型号均为未提交、提交、提交 |
| CLI 掉电 | 独立固件，STOP 前、写忙、完成后切断，核对整个文件与计数 | 6 组通过，复跑退出 0 |
| 两页合成登记与清空 | C02 13 次、C04 14 次独立启动，含登记中断、清空中断、异常保护和重复登记 | 27 次通过，复跑退出 0 |
| NOR 掉电和保护 | 4 种容量各 5 次启动，页内回绕、扇区部分擦除、状态写中断、全阵列保护 | 20 次通过，脚本退出 0 |
| W25Q16/32/64/128 | 各两次启动，逐字节比较编程、回绕、擦除与读回 | 4 种教学容量通过，实装型号待核 |

## 调度器与任务入口对照

2026-12-28 · f6a733f · Debian 13 · Linux Debug · Renode 1.17.1。使用[独立 FreeRTOS 教学程序](../../Source/Firmware/SmartLockRTOS/README.md)。六组 PC5 均解出一次 0x12。vTaskStartScheduler 首次到达 0.366 ms，xPortStartScheduler 和启动任务均为 0.371 ms，发送函数为 1.372 ms。时间按千分之一毫秒显示，同一显示时刻不能细分先后。

| 场景 | PC4 采样 | 模型启动 / 结束 | 教学程序结果 | Task1 / Task2 首次进入（ms） |
|---|---|---|---|---|
| off | 0 | 未接入 | NoBusy | 均未命中 |
| manual | 0 → 1 | 未接入 | NoBusy，手动置高已晚于等待窗口 | 均未命中 |
| normal | 0 | 1 / 1 | Busy → Idle | 110.178 / 110.180 |
| inverted | 1 | 1 / 1 | Busy → Idle | 110.178 / 110.180 |
| stuck | 1 | 1 / 0 | Timeout | 均未命中 |
| silent | 0 | 0 / 0 | NoBusy | 均未命中 |

[两轮实跑](../development/smartlock-20261228.md)结果一致。调度器入口在后续任务未运行的场景中同样命中。上述超时来自独立实验设计，无法据此判定课程原故障。原始同构建文件、Xcode、Mac GUI 和硬件仍待验。

## 第十阶段 · 单次复用时间轴

2026-12-27 · v1.1.1 Build 189 · 基线 923b682 · Apple Silicon · Renode 1.17.1。使用合成固件。离线页的内联脚本由 Node 运行，使用简化 DOM，未测试真实窗口。

| 输入 | 验收结果 |
|---|---|
| 无变化 | 保持复位状态 AF0，原有选择与事件行清空 |
| switching | 5 条写入形成 4 个非零区间。3 ms 时先恢复 PB3 再恢复 PB4。全程匹配分别为 PB4 998 ms、PB3 999 ms |
| history overflow | 37 次变化保留第 6 到 37 条。前 3 ms 未知，全程汇总不变 |
| manual | 1050 ms 窗口，1000.1 ms 同时刻两次写入，PB4 匹配 49.9 ms，PB3 匹配 0 ns |
| 损坏文件及并发读取 | 拒绝错误序号、非法模式、时刻倒退、末态冲突及矛盾的时长。较早读取不会覆盖新选择 |

从 Source 目录运行以下检查。第二条需要 Node 18+、Arm GCC、Renode 和编译好的命令行工具。每个场景分别关闭和打开观测，检查启动结果一致，随后把九份 CSV 交给页面脚本。

```sh
node Tests/Headless/smartlock-startup.test.js
python3 -B Scripts/check-smartlock-io.py "$H" "$R" --timeline
```

- Node 基础 192 项，加入九组 CSV 后共 216 项。另以六份内置探针新导出的 CSV 和已有两份 TSV 复核共 203 项。三次共享基础检查，不累加。
- Swift Release 通过 88 项 Swift Testing，Python 无界面通过 52 项，命令行参数通过 28 组。使用 Command Line Tools 和工程已有的 `STUDIO_SWIFT_TESTING_ONLY=1`，关闭调试符号生成。未运行完整 Xcode 的 XCTest。
- 临时签名严格校验通过，包内版本 1.1.1、构建号 189。包内工具通过 245 项离线自检及 33 个 F401 冷启动场景。单文件时间轴位于源码 docs/smartlock 目录，独立于应用包。

待验收项包括真实浏览器文件选择、窄窗口、打印、浅深色外观和 Mac 应用交互。未测试原课程启动镜像、实板电平或电机动作。

## 第十阶段 · 单次复用记录导出

2026-12-27 · 开发基线 6103cff · Apple Silicon · Renode 1.17.1。使用[单次复用 CSV](README.md#导出单次复用记录)检查整个冷启动窗口，未使用个人固件或实板。复现脚本为 `check-smartlock-io.py` 和 `check-smartlock-arguments.py`。

| 合成实验 | 变化行 | 汇总核对 |
|---|---:|---|
| continuous | 0 | 1000 ms 末态均为 AF0，保留表头与汇总行 |
| switching | 5 | 第 4、5 条同为 3000000 ns，先恢复 PB3 再恢复 PB4 |
| 额外 32 次写入 | 32 | 原序号 6 至 37，省略 5 次，截断标记 1，累计时间与 switching 相同 |
| 手动 PC4 | 2 | 窗口结束于 1050 ms，PB4 匹配 49.9 ms，PB3 匹配 0 ns |

- **文件一致性**　九组外部合成固件对照共十八次启动。逐行检查 17 列 CSV，开关观测前后的其余报告一致。Mac 无界面控制层加载六个内置探针后，分别将观测结果写入临时文件，与应用包内命令行导出逐字节一致。切回语音探针后不保留旧观测。
- **数据范围**　单独运行 FreeRTOS 教学镜像，观察到函数入口和 USART1 发送 28 字节，CSV 与具有相同复用状态的 continuous 完全相同。设置导出变量后调用启动对照脚本，没有额外生成 CSV，switching 的 25 列摘要与上轮一致。
- **异常处理**　支持含空格和中文的相对路径。重用已有文件名时命令行拒绝写入，原文件内容不变。缺少镜像、未启用观测或使用错误扩展名也不会生成文件。
- **检查结果**　Swift Release 通过 88 项 Swift Testing、Python 通过 52 项测试、Node 通过 131 项检查、命令行通过 28 组参数检查。独立 PC5 时序、GPIOB 与定时器观察、四组 FreeRTOS 外设联合仿真通过。

应用通过临时签名严格校验，包内辅助工具完成 33 个 F401 冷启动场景。旧板、仪器、存储和 FreeRTOS 回归共 547 条 PASS。桌面预检退出 77，未实际操作保存面板、菜单或双外观。未运行 XCTest。未验证引脚真实电平或外接设备。

## 第十阶段 · 离线复用时长对照

2026-12-27 · 开发基线 3f38db4 · Apple Silicon · Renode 1.17.1。按[两组实验步骤](README.md#复现末态相同的两组实验)分别运行内置 matched 和 switching 合成固件。两次均为 off 场景，末态 PB4、PB3 相同。主表为 switching，参照表为 matched。

| 指标 | 当前 | 参照 | 当前减参照 |
|---|---:|---:|---:|
| 复用变化 | 5 次 | 1 次 | +4 次 |
| PB4 匹配 | 998 ms | 1000 ms | −2 ms |
| 匹配期间 TIM3 CH1 为高 | 249.5 ms | 250 ms | −500 µs |
| PB3 匹配 | 999 ms | 1000 ms | −1 ms |
| 匹配期间 TIM2 CH2 为高 | 749.25 ms | 750 ms | −750 µs |

- **数据兼容**　独立 FreeRTOS 教学固件重新跑六种场景。默认 18 列和 `--pins` 20 列与上轮对应字段逐字节一致。`--mux-time` 的 25 列去掉 5 个新增字段后与 20 列一致。
- **离线逻辑**　Node 通过 127 项检查，加入两份 Renode 导出表后共 131 项。覆盖跨表乱序、部分重合、窗口不同、无效文件、异步读取冲突和 1 ns 差值。Python 通过 51 项测试。
- **兼容回归**　Swift Release 通过 85 项 Swift Testing，F401 完成 33 个冷启动场景，旧板、仪器、存储及 FreeRTOS 回归共 547 条 PASS。

页面验证采用简化 DOM。未验收真实浏览器布局、打印或系统文件选择器。未运行 XCTest，未使用课程镜像和实板。

## 第十阶段 · 复用变化与通道计时

2026-12-27 · 开发基线 5be2870 · Apple Silicon · Renode 1.17.1。用同一份 [Signals.S](../../Source/Tests/Fixtures/SmartLock/Signals.S) 比较两次 1000 ms 冷启动。两组末态均为 PB4 复用 AF2、PB3 复用 AF1，两路各 2001 次边沿。下表中的高电平时间只累计复用配置匹配时的内部定时器输出。

| 实验 | 变化次数 | PB4 匹配 | TIM3 CH1 为高 | PB3 匹配 | TIM2 CH2 为高 |
|---|---:|---:|---:|---:|---:|
| matched | 1 | 1000 ms | 250 ms | 1000 ms | 750 ms |
| switching | 5 | 998 ms | 249.5 ms | 999 ms | 749.25 ms |

- **时序**　独立监视器连续五轮通过。覆盖半字写入、无关字段、脉冲中途切换、同一时刻多次写入、重复快照及观察器和 GPIOB 分别复位。人工 PC4 在 1000 ms 拉高，轮询固件在 1000.1 ms 写入两次，至 1050 ms 时 PB4 匹配 49.9 ms，其中通道高 12.4 ms，PB3 匹配 0 ns。
- **隔离**　九组开关观测对照共十八次冷启动，除观测区外报告一致。额外构建的突发写入固件共切换 37 次，仅保留最近 32 次，累计值与 switching 相同。独立 FreeRTOS 四种语音反馈联合外设检查通过，六场景 20 列表与上轮逐字节相同。
- **Mac 应用**　Release 通过 85 项 Swift Testing，临时签名严格校验通过。包内六个探针和观察器源码与仓库一致。包内工具完成 33 个 F401 场景，无界面控制层验证六个探针的加载、详情和切回语音时的数据清理。
- **回归**　49 项 Python 测试、82 项 Node 检查、25 组错误参数、PC5 时序及旧板等 547 条 PASS。保留预期的 USART2 禁用告警，并验证该告警插入监视器计数行时仍能正确解析。

未运行 XCTest。桌面预检退出 77，窗口、菜单和外观待验。仅使用隔离教学镜像，未验证课程原始构建或实板，未接入 J3。读数不代表引脚实测电平。复现方法见[复用排查](README.md#pb4-与-pb3-复用排查)。

## 第十阶段 · PB4 与 PB3 复用检查

2026-12-27 · 开发基线 0d48775 · Apple Silicon · macOS 27.3 · Renode 1.17.1。使用 [Signals.S](../../Source/Tests/Fixtures/SmartLock/Signals.S) 的不同构建，只操作虚拟 MCU。报告中的 MODER 和 AFRL 取自最后一次暂停。引脚对应关系和复现步骤见[复用排查](README.md#pb4-与-pb3-复用排查)。

| 自检 | PB4 模式/AF | PB3 模式/AF | 结果 |
|---|---|---|---|
| matched | 2/2 | 2/1 | 两路匹配 |
| gpio | 1/2 | 1/1 | 两路均未启用复用 |
| mismatch | 2/5 | 2/1 | 仅 PB4 不匹配 |

三组冷启动均为 1000 ms，每路 2001 个边沿，TIM3 CH1 累计高 250 ms，TIM2 CH2 累计高 750 ms，同时高 250 ms。USART2 均发送 4 字节。原有持续输出和提前停止场景均保持两路 AF0，检查结果符合预期。

- **暂停时刻**　check-smartlock-io.py 对照七组、共十四次启动。每组开关观测前后的其余报告一致。专用测试镜像在 1000 ms 仍等待 PC4，两个引脚均为 2/0。人工拉高后再推进 50 ms，PB4 变为 2/2、PB3 变为 1/1。由此核对 MODER 和 AFRL 同属最后一次暂停。
- **Mac 应用**　Release 通过 84 项 Swift Testing。临时签名通过严格校验，五份内置探针对应的 ELF 与仓库逐字节相同。包内工具运行 32 个 F401 场景。无界面控制层逐个载入五个探针，分别检查九行详情以及切回语音时的状态清理。
- **离线对照**　48 项 Python 测试、82 项 Node 检查、25 组错误参数通过。三种新探针生成的 20 列表格均由页面脚本读回。FreeRTOS 六场景带引脚输出剔除两列后与旧表逐字段一致。四组六模型联合验证通过，仍有已知的 PendSV、SysTick 掩码提示。
- **兼容性**　旧板、存储、仪器和 FreeRTOS 回归共 547 条 PASS，含 245 条离线自检。独立监视器的 PC5 时序、双定时器活动和串口隔离复测通过。

Command Line Tools 缺少 XCTest，桌面预检退出 77。未验收窗口、浏览器布局、课程原始构建和实板。复用字段只描述末态，未模拟外部电平、L9110S 驱动或机械动作。

## 第十阶段 · Mac 内置双定时器自检

2026-12-27 · Apple Silicon · macOS 27.3 · Swift 6.4.4 · Renode 1.17.1。开发分支合入主线 42d637d，版本文件不变。使用 [Signals.S](../../Source/Tests/Fixtures/SmartLock/Signals.S) 合成固件，没有打开课程工程、外部网络或锁体。

| 验证 | 结果 |
|---|---|
| 原生 Release | `STUDIO_SWIFT_TESTING_ONLY=1 swift test -c release -debug-info-format none` 通过 16 个套件的 83 项测试。应用本地临时签名通过严格校验，包内两份 ELF 与仓库逐字节一致。 |
| 双定时器自检 | `--signals continuous` 与 `--signals stopped` 均符合[预期值](README.md#内置双定时器与串口自检)，USART2 各发送 4 B，USART1/6 静默。临时重编 ELF 与 HEX 通过 check-smartlock-io.py 的四次冷启动对照，开关观测不影响其余报告。 |
| 控制层 | 在临时 Swift 测试程序中编译面板的 SmartLockBench，分别载入两种探针并冷启动，核对 1000 ms 窗口、全部七行详情和自检结果。每次切回语音自检后，旧结果和观测开关均已清除。未操作图形控件。 |
| 兼容性 | 应用包内辅助程序跑完 29 个 F401 场景。25 组错误参数、45 项 Python 无界面测试和 68 项 Node 检查通过。check-legacy-boards.py 四组共 547 条 PASS，包含 245 条离线自检。 |
| 独立监视器 | check-smartlock-timing.py 与 check-smartlock-signals.py 通过。受限环境用可写临时目录设置 CFFIXED_USER_HOME。验证 341 个 PC5 边沿、37 次 PC4 采样、14 次定时器累计快照与 USART2 隔离。 |

独立 FreeRTOS V11.1.0 教学固件执行六模型同挂四组验证。高忙和低忙均在 110.177 ms 与 110.180 ms 首次进入 Task1 和 Task2。持续忙与无应答分别报告 Timeout、NoBusy，两组均未进入后续任务。另用启动对照脚本输出六场景 TSV，页面解析函数读回六组结果。保留 Renode 对 PendSV、SysTick 的优先级掩码提示，内核端口写入 0xFF，模型使用 0xF0。

当前只有 Command Line Tools，无法导入 XCTest。smoke-ui.sh 在桌面预检退出 77。菜单操作、浅深色窗口、浏览器布局、实际课程同构建与实板仍待验收。

## 第十阶段 · Studio 内部通道只读观测

2026-12-27 云端 Linux，Renode 1.17.1。执行 `python3 Scripts/check-smartlock-io.py "$H" "$R"`，由虚拟 F401 运行 [Signals.S](../../Source/Tests/Fixtures/SmartLock/Signals.S)。辅助工具验证 ELF 与 Intel HEX 的 Flash 字节一致，默认和启用 `--observe-io` 各启动一次。两次均在 1000 ms 采样，异常号 0，USART1 和 USART6 均无数据，原报告逐行相同。第三轮启用后增加末态说明和以下三条。第四轮另增加了全程统计。

| 内部观测 | 实际记录 | 解释范围 |
|---|---|---|
| TIM3 CH1 | CEN=1 CCxE=1，PWM1，PSC=83 ARR=999 CCR=250 | 通道配置 |
| TIM2 CH2 | CEN=1 CCxE=1，PWM1，PSC=83 ARR=999 CCR=750 | 通道配置 |
| USART2 TX | 累计 4 字节 | 仅计数，不记录内容 |

下方监视器实验另将计数器与临时文件比对。初值 0，写入后 4，USART2 复位并丢弃禁发字节后仍为 4，独立重置计数器后回到 0。该观测不要求存在函数符号，不接入接收端。

### 第四轮 · 捕捉启动中途结束的输出

使用同一份汇编源构建持续输出与 STOP_EARLY 两个版本。分别校验 ELF 与 HEX 的 Flash 数据一致，在 Studio 的 --observe-io 下运行 1000 ms。两者都只写定时器与虚拟串口，未配置 GPIO 复用。TIM3 CH1 与 TIM2 CH2 的 PSC=83、ARR=999。两路边沿分别计数，上升与下降均计入，同刻变化不会增加时长。

| 合成固件 | TIM3 / TIM2 末态 CCR | 边沿次数 | 两路各自为高的累计时间 | 两路同时为高 |
|---|---|---|---|---|
| 持续输出 | 250 / 750 | 2001 / 2001 | 250 ms / 750 ms | 250 ms |
| 首次更新后关闭并清零 | 0 / 0 | 4 / 4 | 250 µs / 750 µs | 250 µs |

第二组末态 CEN、CCxE 均为零。只看末态无法识别运行过的通道。第一组在采样边界仍有上升沿，边沿数不能直接当作完整周期数。两组的 USART2 发送均为 4 字节。计时基于内部模拟输出，不包含引脚、电机或外部负载。

## 第十阶段准备 · F401 内部通道隔离

2026-12-27 · Linux Renode 1.17.1。在 Source 下运行 `python3 Scripts/check-smartlock-signals.py /path/to/renode`。仅启动独立的 SmartLockF401.repl，处理器执行 WFI 与回跳，输入由仿真监视器设置。内部定时器时钟 84 MHz，预分频 83，ARR 999，PWM1 的 CCR 分别设为 250 和 750。以下为虚拟时间处的通道快照。未测量连续脉宽。

| 内部通道 | 100 µs | 400 µs | 800 µs | 1100 µs | 关 TIM3 CH1 | 再关 TIM2 CH2 |
|---|---|---|---|---|---|---|
| TIM3 CH1 | 1 | 0 | 0 | 1 | 0 | 0 |
| TIM2 CH2 | 1 | 1 | 0 | 1 | 1 | 0 |

末两列同时检查使能位。关闭第一路时第二路仍使能并为高。重新使能两路后再取四对快照。先复位 TIM3，其比较值、使能和输出均清零，TIM2 仍在工作。再运行 1 ms 后结果保持，复位 TIM2 并再过 1 ms 后两路仍保持复位状态。每路共核对十次。

USART2 TX 单独写入合成 LAB 和 LF，记录 4C 41 42 0A。复位后 CR1 为 0，专门尝试写入 0xA5，Renode 提示发送器已关闭并丢弃该字节。要求该提示恰好一次、文件保持四字节。USART1 和 USART6 各为零字节，均无丢失。

未设置 GPIO 复用，未接通 J3 或模拟电机运动。实验不能确定 PB3/PB4 的真实电平、L9110S 输出、电流、锁舌或行程。未改变开关矩阵，未接入无线信道，不涉及配对、云端服务或实际门禁。S2、S3、S4 与 Ai-WB2-13 实际连通性仍待核。

## 第九阶段 · NV400F 忙闲反馈

2026-12-27 · 云端 Linux x86_64 · Renode 1.17.1 · 仅隔离的学习仿真

从 Source 运行 `python3 Scripts/check-smartlock-voice.py /path/to/renode`。同一份 [F401 合成探针](../../Source/Firmware/smartlock-voice.c) 由 Renode 执行。40 ms 采忙、260 ms 采最终电平。复位组在 40 或 60 ms 额外调用外设 Reset 并立即采样。控制台同时核对 SRAM、异常号、USART1 和模型事件，未在 Mac 图形窗口执行。

| 模拟条件 | PC4 采样 | 模型接受与结束 | 探针 USART1 在 Start 后 | SRAM 0 / 4 / 0x18 |
|---|---|---|---|---|
| 高忙低闲 | 1 → 0 | 两次各 80 ms，拒绝 0x80 | Task1、Task2 | 0x400F / 2 / 2 |
| 低忙高闲 | 0 → 1 | 两次各 80 ms，拒绝 0x80 | Task1、Task2 | 0x400F / 5 / 2 |
| 接收后持续忙 | 1 → 1 | 0x12 未结束，拒绝 0x80 | Timeout | 0xE2 / 2 / 0 |
| 无应答 | 0 → 0 | 记录 0x12，未进入忙 | NoBusy | 0xE1 / 0 / 0 |
| 40 ms 复位，第二帧未收完 | 1 → 0 → 0 | 复位后只保留 0x34 的开始与结束 | Task1、Task2 | 0x400F / 2 / 2 |
| 60 ms 复位，PC5 高 | 1 → 0 → 0 | 复位后只保留 0x34 的开始与结束 | Task1、Task2 | 0x400F / 2 / 2 |

60 ms 组在修复前复现 0xE3，只到 Task1。模型将复位后的输入误当成已知低电平，忽略首个下降沿。修复后 0x34 在 88.401700 ms 接受，168.401220 ms 恢复空闲，旧计时没有提前结束新命令。允许 1 µs 的计时器量化误差。

上述时间为仿真时间，PC4 由模型驱动，USART1 为合成探针输出。Task1、Task2 仅是顺序执行的标记。未取得与旧记录可核对的同一构建 AXF / HEX，不能据此推断课程固件是否超时或调度了任何任务。原设备极性、命令语义、实际时长和音频均未验证。参见[云端交接](../development/smartlock-20261227.md)。

### 另一份未经修改的 14,008 字节构建

本次另找到一对未经改动的 Keil AXF 与 HEX。它们的 Flash 一致，大小不同于此前产生 0x12 的构建。六次冷启动均由 Linux 的 stm32-lab-check 执行。默认、启动后手动拉高 PC4、normal、inverted、stuck、silent 均在 1000 ms 得到 84 MHz、SysTick LOAD 83999、异常号 0。USART1 均为 Start 和 Task1 两行（含 CRLF 共 14 字节）。手动组再推进 50 ms 后无新增输出。反相场景的 PC4 为高，另外三个模型场景为低。所有组的 PC5 仅见初始化上升沿，未解出命令，模型均无播放事件。仍有 NVIC 优先级掩码告警。

另用独立 Renode 和 Studio 命令行 --observe-tasks 复测 normal。开启观测与关闭观测的完整 CSV 逐字节一致，USART1/6、1000 ms 采样及语音摘要无差异。首次到达 Start_TaskFunction、Task1、Task2 的虚拟时间约为 602.492、602.516、603.401 ms，NV400_SendCMD 未命中。Task2 的入口命中与串口没有 Task2 文本可同时成立。这个样本只能核对任务入口，缺少上轮同一语音等待构建，无法推断那份镜像在模拟反馈下的结果。仓库不含课程固件、路径或本地原始日志。

第三轮 Linux Debug 另在 normal 同时启用 --observe-io 和 --observe-tasks，三个首次入口时刻同上。1000 ms 时 TIM3 CH1、TIM2 CH2 均为 CEN=1、CCxE=1、PWM1、PSC=83、ARR=99、CCR=0，USART2 发送 0 字节。未采集整个启动过程中的 CCR 变化，不能推断全程无输出。NVIC 三条提示涉及中断 16、PendSV 和 SysTick。

再用 [本地启动对照](README.md#本地启动对照) 对同一副本复跑六组。六次均记录上面三个任务入口时刻，NV400_SendCMD 均未命中。TIM3 CH1 与 TIM2 CH2 的 CEN/CCxE/CCR 均为 1/1/0，USART1/2/6 发送数均为 14/0/0，末态异常号 0，每组有三条告警。stuck 只在收到有效命令后持续忙，样本没有触发播放，所以 PC4 仍为低。六组都未证明此前等待 PC4 的构建已通过。

第四轮 Linux Release 对同一 14,008 字节样本运行 normal 和 manual。两组的 CEN/CCxE/CCR 末态仍为 1/1/0。独立活动统计显示两路均为零边沿，累计高电平及同时为高的时间均为 0 ns，观测区间分别为 1000 和 1050 ms。均命中 Task1、Task2，未命中 NV400_SendCMD，未解出 PC5 命令，仍有三条告警。只观察了定时器内部输出，不能排除寄存器在启动期间被改写，也不能判断引脚电平。

### FreeRTOS 独立教学固件

在 Linux 上按[实验说明](../../Source/Firmware/SmartLockRTOS/README.md)构建同一对 ELF 和 HEX。3,664 B Flash 一致。Studio Debug 命令行以 --observe-tasks 冷启动 1000 ms，均解出 PC5 的 0x12，HCLK 84 MHz、SysTick LOAD 16799、末次异常号 0。下表时间为 CPU 入口首次命中的虚拟毫秒数。

| 模型条件 | 末次 PC4 | USART1 行顺序 | Task1 | Task2 |
|---|---|---|---|---|
| normal | 0 | Start、Busy、Idle、Task1、Task2 | 110.177 | 110.180 |
| inverted | 1 | Start、Busy、Idle、Task1、Task2 | 110.177 | 110.180 |
| stuck | 1 | Start、Busy、Timeout | 未命中 | 未命中 |
| silent | 0 | Start、NoBusy | 未命中 | 未命中 |

前两组中，两个入口均在模型释放忙信号后的 2 ms 内命中。后两组的启动任务在自己的等待上限内结束等待，没有创建后续任务。这个结论取决于本实验明确写出的任务创建策略。原课程固件仍须独立复测。保留 PendSV、SysTick 优先级掩码提示，未验证实板时序、音频或 Mac 窗口。

第三轮在 [启动对照脚本](../../Source/Scripts/compare-smartlock-startup.py) 中增加 off、manual 两组。相同 3,664 B 教学构建六次均解出一次 0x12，Start_TaskFunction 与 NV400_SendCMD 首次命中约 0.371 与 1.372 ms。四种模型情形的 Task1 与 Task2 同上。off 和 manual 均未命中两个后续入口，USART1 均为 13 字节，异常号 0。manual 在 1000 ms 才手动置高，已超过该示例等待忙信号的 10 ms 上限，1050 ms 采样确认 PC4 已为高。此结果不代表早期人工输入的行为。

第三轮同时挂接 W25Q64、AT24C04A、触摸键盘、MG200、MFRC522 和 NV400F，并开启两个只读观测。按[教学实验说明](../../Source/Firmware/SmartLockRTOS/README.md)运行 --with-peripherals。normal、inverted、stuck、silent 的 PC4、USART1、PC5 和入口结果都与上表相同。四次在 1000 ms 末态均观察到 TIM3 CH1 与 TIM2 CH2 的计数器和通道关闭，PSC 与 CCR 为零，ARR 分别为 65535 和 4294967295。USART2、USART6 均没有发送，另外五个模型未观察到传输或请求。未测试多驱动同时工作。

### 接收窗口与坏帧恢复

在 Source 下运行 `python3 Scripts/check-smartlock-timing.py /path/to/renode`。本组由 Renode 监视器按虚拟时间写模拟 GPIO，虚拟 CPU 保持暂停，不运行课程固件。仪器共采得 341 个 PC5 边沿，来源、时间和电平逐个核对。独立读取 PC4 共 37 次。下表为前 233 个边沿和 26 次 PC4 采样，四次接收各自完整经历 80 ms 的忙期。

| 模拟 PC5 输入（µs） | 结果 |
|---|---|
| 引导 4000、短 300、长 900 | 0xA5 接收 |
| 引导 25000、短 500、长 1500 | 0x5A 接收 |
| 分别将引导改为 3999、25001，短改为 299、501，长改为 899、1501 | 六帧均忽略 |
| 第七位为短短、长长，或只发七位 | 三帧均忽略 |
| 随后的完整 0x00 与 0xFF | 均恢复接收 |

另发三对 0x12、0x34。0x34 在忙时开始发送，表中相对时间指它的最后一个上升沿与 0x12 模拟播放完成时刻之差。核对另外 108 个边沿、11 次 PC4 读数和模型事件的顺序与时间戳。

| 相对时刻 | 0x34 的处理 | 观测 |
|---|---|---|
| −1 µs | 忙时拒绝 | 0x12 仍在原定时刻结束，无额外忙期 |
| 0 µs | 接收 | 先完成 0x12，同一虚拟时刻开始 0x34 |
| +1 µs | 接收 | 0x12 结束 1 µs 后开始 0x34 |

两次接收的 0x34 各保持忙 80 ms。零偏移实验先让 Renode RunFor 推进到完成时刻，随后监视器写入上升沿。这里只验证此执行顺序，未推断其他并发顺序或实板行为。

以上为软件解码窗口的边界测试。全零和全一只用于检验位宽与恢复，不代表已确认芯片支持这些语音命令。

## 第八阶段 · U10 外置 SPI Flash

2026-12-26 · Apple Silicon · Renode 1.17.1 · 本地临时签名预览

[独立 F401 探针](../../Source/Firmware/smartlock-nor.c) 使用 SPI1 模式 0，PA4 低电平选中。每次冷启动 60 ms。地址上限从探针读回的 JEDEC 容量码计算，Swift 另用所选型号核对 ID。板上 U10 的实际型号待核。

| 场景 | 固件读回 JEDEC | 结果 | 边界校验 | 已完成编程 / 擦除 |
|---|---|---|---|---|
| w25q16 | EF 40 15 | 0x2501 | 0xC35A6900 | 3 / 1 |
| w25q32 | EF 40 16 | 0x2501 | 0xC35A6900 | 3 / 1 |
| w25q64 | EF 40 17 | 0x2501 | 0xC35A6900 | 3 / 1 |
| w25q128 | EF 40 18 | 0x2501 | 0xC35A6900 | 3 / 1 |
| absent | FF FF FF | 0xAF | 0 | 0 / 0 |

1. 片选无效时发送写使能，随后验证状态仍为 0。直接编程被拒，地址 0 仍为 FF。模型记录 1 次缺少写使能。
2. 将 5A 写到地址 0，再从芯片末地址写入 C3、69。快速读从末地址跨到地址 0，得到 C3、5A。69 回绕到最后一页页首。
3. 在末地址继续编程 3C，读回 C3 与 3C 按位相与的结果 00。以上四个字节组成校验值 C35A6900。
4. 擦除末尾 4 KiB 扇区，检查末地址和末页页首为 FF，地址 0 保持 5A。三次编程与一次擦除期间各发送一条写使能，均被拒绝。正常场景每次读取 8 个数据字节，结束时 SR1 为 0。
5. 断开场景只发送读取 ID 和状态的 6 个字节，均回 FF。没有完成数据读取、编程或擦除。

另在本机用课程 SPL 的 SPI_Init、SPI_Cmd、SPI_I2S_GetFlagStatus、SPI_I2S_SendData 和 SPI_I2S_ReceiveData 替换独立探针里的 SPI1 寄存器操作，保留 GPIO、时钟和测试序列。W25Q64 模型返回同一 ID、校验值和操作次数。此测试未使用整锁中的 SPI1 业务驱动。

**联合验证**　从解压后的应用加载上述 SPL 测试固件，同时启用 SPI Flash、EEPROM、键盘、指纹和读卡器。SPI1 片选期间传输 146 B，读取 8 B，完成 3 次编程和 1 次擦除。再加载完整课程 AXF，核对 HEX 镜像一致，模拟 KEY1 后 USART1 输出与上一阶段逐字节相同。课程固件读出卡号 0x12345678，登记号仍为四个零，未检测到 SPI1 访问。已有的 SPI3 和中断优先级告警仍在。

**回归范围**　Release 下 14 个套件共 73 项 Swift Testing 通过。解压应用通过签名验证和 245 项离线自检，七份探针重编与包内文件逐字节一致，命令行拒绝 10 组错误参数。F401 共 23 个场景，另跑 F407 板卡 32 项、虚拟仪器 26 项、F103 最小板 2 项与双机 5 项。共享存储模型另跑 NOR、页操作、写保护、跨页、擦除、W25Q128 和掉电测试，共 66 项，掉电测试包含 SD 卡用例。当前 Command Line Tools 环境未运行 XCTest，桌面预检退出 77。SwiftUI 菜单、实物 U10 和整锁存储流程仍待验证。

## 第七阶段 · PA8 / PC9 软件 I²C EEPROM

2026-12-26 · Apple Silicon · Renode 1.17.1 · 本地临时签名预览

[探针](../../Source/Firmware/smartlock-eeprom.c) 在 40 ms 的冷启动窗口内驱动 GPIO。先访问错误地址，再检测 0x50 和 0x51。写入从 0x0F 开始的两个字节 5A、C3，检查 C3 是否落到 0x00（16 B 页）或 0x08（8 B 页），同时验证 0x10 保持 FF。第二次写入 96 后，从 0xFF 连读两个字节，确认跨存储区边界的结果。写入后立即寻址并每毫秒轮询，5 ms 前收到 ACK 或 6 ms 后仍无应答都会失败。

| 场景 | RAM 结果 | 读字节数 | 提交次数 | 忙 NACK | 地址 NACK | 保护拦截 |
|---|---|---:|---:|---:|---:|---:|
| c04 | 0x2404 | 10 | 2 | 10 | 1 | 0 |
| c02 | 0x2402 | 8 | 2 | 10 | 2 | 0 |
| protected | 0x57 | 6 | 0 | 0 | 1 | 1 |
| absent | 0xAF | 0 | 0 | 0 | 2 | 0 |

**课程驱动对照**　使用本机课程工程的 iic.c、at24c02.c 与 SPL GPIO / RCC 源文件，在独立测试入口中编译，延时改用仿真平台固定 84 MHz 的 SysTick。未修改原工程，也未把课程源码、固件或存储内容打包。

- 在 0xF0 写入 69 并读回，再从地址 6 写入 19 字节，课程驱动分为 2、8、8、1 字节四次写入。两种容量下共提交 5 次，读回的 20 字节逐个一致。该测试只访问低 256 字节。
- 写保护时，课程单字节写函数返回成功，读回 FF，模型记录一次拦截。断开时，写函数返回地址错误 1。排查时应同时核对总线应答和读回内容。
- 这些结果只覆盖单独链接的驱动和仿真时序。未验收实板 WP 电平、整锁任务调度或掉电保存。

**打包与回归**　独立课程测试固件通过解压包内工具加载，在 c02 场景记录 20 B 读取和 5 次写入。另加载课程 AXF 并与 HEX 比对，Flash 内容一致。四个可选模型同时挂接后模拟 KEY1，读卡的 USART1 输出与上一阶段逐字节相同，卡号为 0x12345678，登记号仍显示四个零。本次未捕获 EEPROM 读写、指纹请求和键盘读取。启用 EEPROM 后不再有 PC9 开漏告警，仍有 SPI3 与中断优先级告警。

Release 通过 13 个套件的 70 项 Swift Testing，解压包通过签名核验和 245 项离线自检。六份探针重编后与包内资源逐字节一致，命令行拒绝 15 组错误参数。F401 共 18 个探针场景通过，原有 F407 板卡 32 项、虚拟仪器 26 项、F103 最小板 2 项和双机联调 5 项通过。桌面预检退出 77，当前 Command Line Tools 环境未运行 XCTest 或 SwiftUI 窗口验证。

## 第六阶段 · I²C1 触摸键盘

2026-12-26 · Apple Silicon · Renode 1.17.1 · 本地临时签名预览

解压后运行应用内的 [F401 探针](../../Source/Firmware/smartlock-keypad.c)，每次冷启动 160 ms。探针主动拉低一次 PA1，分别确认复位期间和错误地址无法应答，再使用 0x37 读取 BUTTON_STAT。连续相同状态只记录一次。每次非零变化按 `上一值 × 31 + 当前掩码` 累积为 32 位无符号数，释放单独计数。Swift 校验的是 Cortex-M4 写入 SRAM 的结果、模型统计、处理器异常号与告警。

| 场景 | 完整读取 | NACK | 固件结果 | 顺序校验 | 释放次数 |
|---|---:|---:|---|---|---:|
| sweep，12 键依次按下 | 130 | 2 | 0x3116 | 0xFB5AF44D | 12 |
| combo，7 与 9 同按 | 130 | 2 | 0x3116 | 0x00000801 | 1 |
| absent，设备断开 | 0 | 3 | 0xAF | 0 | 0 |

课程 AXF 与 HEX 的 Flash 内容一致。开启键盘、指纹、读卡和 KEY1 后，USART1 输出卡号 0x12345678，登记号仍为四个零。键盘读取、NACK、PA1 下降沿与指纹请求均为 0。上电初始低电平不计为复位。课程固件仍有 SPI3、GPIOC 开漏与中断优先级告警。未验证课程代码中的按键输入和开锁。

- Release 下通过 12 个套件的 67 项 Swift Testing。签名验证及 245 项离线自检通过。五个探针重编后与包内资源一致，离线页与 C# 键盘模型也逐字节核对。命令行拒绝 6 组无效键盘参数。
- F401 基础、LCD、MG200 五场景、读卡四场景和键盘三场景通过。F407 板卡 32 项、仪器 26 项、F103 最小板 2 项和双机联调 5 项通过。
- 离线页面的 Node 模拟 DOM 测试覆盖 4096 种掩码。当前环境只有 Command Line Tools，未运行 XCTest。桌面预检退出 77，无头 Chrome 启动失败，浏览器显示、菜单与窗口交互待验。实板地址、使能位、复位时序和电气波形待测。

## 第五阶段 · SPI3 读卡

2026-12-26 · Renode 1.17.1 · Apple Silicon · 本地临时签名预览

使用解压后的应用内工具运行 [F401 探针](../../Source/Firmware/smartlock-rc522.c)。四种场景均在 16 MHz HSI 下独立运行 100 ms。探针先确认片选无效和硬复位期间共 4 个字节被忽略，检查版本与模式寄存器、主动写入第 65 个 FIFO 字节触发溢出并清空，再核对下表的结果、UID、轮询数和协议事件顺序。该模型立即返回结果，短操作可能共享虚拟时间戳，不能据此量测真实响应延时。

| 场景和课程固件记录 | 探针结果 | 探针轮询次数 | 课程固件 SPI3 读 / 写 | 课程固件 USART1 输出摘要 |
|---|---|---:|---:|---|
| [虚拟卡](RC522-card.csv) | 0x522 | 6 | 68 / 95 | 类型 0x0400，卡号 0x12345678 |
| [无卡](RC522-absent.csv) | 1 | 1 | 17 / 31 | 选卡失败，模型置 TimerIRq |
| [BCC 错误](RC522-bcc.csv) | 2 | 2 | 35 / 46 | 防冲突失败，未进入选卡 |
| [轮询超时](RC522-timeout.csv) | 0x60 | 600 | 612 / 31 | 选卡失败，模型未置完成或计时标志 |

**课程固件对照**。同一 Keil 构建的 AXF 与 HEX 得到相同的 17,184 字节镜像。使用 `--rc522 card --key1 --mg200 normal`，依次替换读卡场景，PC4 保持低。1000 ms 后 PA0 拉高 50 ms，释放后再运行 350 ms。四次均输出 Start、Task1、Task2，MG200 上电但未收到请求。SPI3 未接设备告警只在断开对照组出现，挂接后仍有 CRCPOLY、PC9 输出类型与 NVIC 优先级告警。该版固件等待 PC4 变低，手动拉高可能阻塞后续语音命令。与第四阶段的固件不同。

**读卡与登记分开验收**。虚拟卡场景中，固件串口正确输出 UID，随后却打印四个零。当前课程源码的 RFID_Register 将目标与来源写反，且对长度固定的二进制 UID 使用字符串比较和复制。登记未通过，未修改或分发课程源码及固件。未验证卡片认证、实板射频或锁体动作。

四份探针在独立目录重编后与随包资源逐字节一致。Release 通过 11 个套件的 65 项 Swift Testing、245 项离线自检、F401 GPIO、LCD、MG200 五场景与读卡四场景。原有 F407 板卡 32 项、虚拟仪器 26 项、F103 最小板 2 项和双机联调 5 项通过。CLI 拒绝 7 种无效参数组合。当前工具链缺少 XCTest，桌面预检退出 77，SwiftUI 窗口尚未实测。

本地预览包 SmartLock-F401-RC522-Mac.zip 的 SHA-256 为 `b244230eb83c01119f3778e698150cda85b4c62524974ebca41da5f9e58794c1`。解压后通过严格签名和资源核对，未经公证，未更新正式版。

## 第四阶段 · USART6 指纹通信

2026-12-26 · Apple Silicon · Renode 1.17.1 · 本地临时签名预览

用新目录构建 Release，解压后检查签名、资源字节和应用内辅助工具。三个探针的重新编译结果与原 ELF 逐字节一致。五种场景均独立冷启动 100 ms，核对探针结果、USART6 TX、模型 RX、固件中断接收量、IDLE 总次数和已登记 ID 数。

| 场景 | 请求数 | 固件接收字节 | IDLE 次数 | 固件结果 | 结束时 ID 数 |
|---|---:|---:|---:|---|---:|
| normal | 17 | 136 | 17 | 0x200 | 0 |
| absent | 1 | 8 | 1 | 0xB2 | 0 |
| stale | 4 | 32 | 4 | 4 | 1 |
| checksum | 4 | 32 | 4 | 5 | 1 |
| timeout | 4 | 24 | 3 | 6 | 1 |

- [旧命令注入记录](MG200-stale.csv) 中第四条请求为 0x7F，应答为 0x51。校验错误场景的末字节为 0x45，正确值为 0x44。超时场景仅省略最后一帧。三者均保留模拟登记，不代表真实设备行为。
- [断电对照记录](MG200-power.csv) 来自额外的临时测试固件。首个请求校验故意由 0x16 改成 0x17，模型拒绝应答。第二次请求恢复校验，回包发出 3 字节后 PC1 拉低，余下字节取消。重上电后注册和比对分别返回 0x94、0x92。解压包复测 CSV 与初次记录逐字节一致。
- 本地课程 AXF 和 HEX 互换加载顺序均得到 16,720 字节相同镜像。默认 1000 ms 收到 Start。启用 normal 后在 400 µs 观察到 PC1 上电，3400 µs 模型拉高 PC0。手动拉高 PC4 再运行 50 ms，USART1 追加 Task1、Task2，USART6 未发请求。此构建初始化指纹模块，未在任务中调用录入。仍有 SPI3 无从机、CRCPOLY、PC9 输出类型和 NVIC 优先级告警。
- Swift Testing 10 个套件 61 项、离线自检 245 项、F401 GPIO 和 LCD 探针通过。原有 F407 基础板 32 项、虚拟仪器 26 项、F103 最小板 2 项、双机联调 5 项通过。CPU 渲染的五个视角与 LCD 图像逐像素保持一致。Command Line Tools 缺 XCTest，桌面预检退出 77。尚未验证 SwiftUI 窗口、实板时序或整锁开锁。
- 本地预览包 SmartLock-F401-MG200-Mac.zip 的 SHA-256 为 `c552dbf437bdcc0082cfb39566a308212bd89fd3ffae032e0ed225a9ad1df4a7`。未公证，未替换正式发布附件。

## 第三阶段 · SPI2 屏幕

2026-12-26 · Renode 1.17.1 · Apple Silicon

- 两次独立编译得到的两份探针 ELF 分别逐字节一致。六色条探针在 16 MHz HSI 下运行，1000 ms 内完成 7 条有效指令和 57,600 次像素写入。片选无效时发送的睡眠命令未被接收。
- RGB565 解码结果逐像素符合预期。[显存 PNG](LCD-probe.png) 作为回归输入，CPU 查看器验证六条色带的顺序、朝向和撤销贴图后的恢复。用 `python3 Model/check_smartlock.py` 从 Source 复现。
- Release 下 55 项 Swift Testing 通过，覆盖跨采样的半个像素、窗口回绕、BGR、方向、复位、PNG 解码、异常记录及越界恢复。解压包签名核验和 245 项离线自检通过。
- 当前本地课程固件与第二阶段的构建不同。AXF 与 HEX 均为 16,836 字节 Flash 数据，默认 USART1 输出 Start，PC5 解码为 0x12。手动拉高 PC4 后追加 Task1 与 Task2。SPI3 缺少从设备，PC9 输出类型寄存器写入仍有告警。两次启动均无 LCD 指令。
- 此次使用独立探针验证 LCD。课程工程未包含该屏幕驱动。未验证图形桌面的 WebGL、弹窗与实板显示。

## 第二阶段 · F401 固件与语音信号

2026-12-26 · 合入 main a643b25 · Renode 1.17.1 · Apple Silicon

- Release 下 Swift Testing 8 个套件共 52 项通过。PC5 测试遍历 256 种命令值，覆盖混合引脚、连续帧、截断和错误脉宽。Command Line Tools 缺少 XCTest，未运行该部分。
- 本地临时签名的应用解压后通过严格签名检查。三维页面、平台描述和探针与源码资源逐字节相同。应用内辅助工具离线自检通过 245 项。桌面预检返回 77，仍需在图形会话验证窗口交互。
- 用解压后的辅助工具回归 F407 基础板 32 项、F103 最小板 2 项、虚拟仪器 26 项、双机联调 5 项，均通过。
- 内置探针在 35、45、55 ms 读取的节拍为 34、44、54，EXTI0 计数为 0、1、1。HCLK 为 84 MHz，SysTick LOAD 为 83999。PA0 上升后 PB8 变高、PB9 变低，红灭绿亮。[探针输出波形](PA0-probe.vcd) 只含输出线，PA0 为人工输入。
- 同一次 Keil 构建的 AXF 与 HEX 互换加载顺序后 Flash 内容一致，共 19,124 字节，MSP 为 0x20001EA8，复位向量为 0x080002FD。此固件仅在本地验证，不随仓库分发。

| 课程固件条件 | 实际观测 |
|---|---|
| 默认冷启动 1000 ms | USART1 发出 Start 和换行，PC 为 0x080016B2，PC4 为低。对应本次构建 NV400_SendCMD 内的等待。 |
| 同一启动流程，随后手动拉高 PC4 再推进 50 ms | USART1 追加 Task1 和换行，合计 14 字节，PC 为 0x08000D28。SPI3 未挂接设备、CRCPOLY 写入和 NVIC 优先级掩码出现告警。 |
| 波形复核 | [默认启动 CSV](NV400F-start.csv) 中 PC5 在 602.467 ms 开始，起始低电平 15.052 ms，解码为 0x12。人工输入组的 .stm32cap 经 CaptureBundleReader 重开后读出 19 个事件，保留人工输入标记，同样解出 0x12。 |

PC4 的对照实验可用于定位等待条件。未验证语音播放、读卡成功、指纹识别或开锁流程。时序来自仿真，尚未与实板同步采样比对。

## 第一阶段 · 离线模型（历史记录）

2026-12-26 · 基线 1e0228e · 分支 feature/smartlock-model

**结论**　离线模型、程序构建、打包和无界面回归通过。桌面窗口与 GPU 画面待验收。硬件尺寸和电气差异待实测。本阶段未启用 F401 仿真。

| 检查 | 结果 | 范围 |
|---|---|---|
| 资源一致性 | 通过 | HTML 内嵌 GLB 与独立文件逐字节一致。解压后的应用内 HTML 与源码一致。 |
| 几何 | 通过有限检查 | 184 个节点、42,298 个三角形，索引合法、顶点有限、ID 唯一。独立包 120 个 GLB 覆盖全部节点。 |
| 碰撞 | 初筛通过 | 修正 Y1/C9、KEY1/R25。检查 0.05 mm 以上包围盒重叠，扬声器另按圆形检查。豁免 U1 与自身引脚、屏幕与背面排线、指纹线束与指纹头和 Q5。未做装配公差或逐三角形碰撞认证。 |
| 渲染与操作 | 通过 | Node 内存画布加载离线脚本，读取实际纹理，执行 CPU 渲染。保存五视角。30 个器件及 64 脚中心命中，检查高亮、旋转、平移、滚轮、复位、空白取消及搜索。 |
| 照片对照 | 已检查 | DSC04421 与 DSC04424 对照正反面正交视图。透视、布线、焊点、线束弯曲、芯片表面和反射均有差异。 |
| Swift Testing | 43/43 | Release，5 个套件，含三板资源和 INA180 初值测试。工具链为 Command Line Tools，单独检查 import XCTest 报模块缺失，未运行 XCTest。 |
| 打包自检 | 245/245 | 从仓库根目录运行解压后应用内 stm32-lab-check --self-test Source/Firmware/board-fixture.elf，退出码 0。 |
| 分发验证 | 通过 | Apple Silicon、macOS 27，本地 ad hoc 签名，ditto 压缩与解压后 codesign --verify --deep --strict 成功。未公证，未发布。 |
| UI | 待验收 | smoke-ui.sh 在桌面会话预检返回 77。无法证明 SwiftUI 菜单切换、独立窗口和 WKWebView/WebGL 实机效果。 |
| Renode | 未执行 | 未发现可用 Renode。无 F401 目标、固件启动或外设协议通过的结论。 |

## 构建排障

默认缓存目录不可写，改用临时模块缓存。首次 Release 在生成 dSYM 时被阻止，使用 -debug-info-format none。native 后端不能导入 Testing，最终使用默认 Swift Build 后端与 STUDIO_SWIFT_TESTING_ONLY=1。初次从 Source 运行离线自检时无法找到 Modules，改到仓库根目录后完整通过。

Build 187 原有电源模块列表、采集包属性、INA180 快照构造、RTOS 状态包装器和波形主题引用编译失败。修复独立提交 a43584b。未修改发布工作流、原标签和版本文件。

预览包 SmartLock-Preview-Mac.zip 的 SHA-256 为 cb5137f3621956a9d4558d9bafca1f5ebe6734b72f7c58fc369db42859a95e3b。

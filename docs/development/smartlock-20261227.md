# SmartLock 第九阶段云端交接

北京时间 2026-12-27 01:09:27 开始。Linux x86_64，Debian 13，Renode 1.17.1 portable (.NET 10.0.15)，xPack Arm GCC 15.2.1，Swift 6.2.3。当前执行进程无法自行读取模型细分版本与推理档。无 Mac、Xcode 或物理设备。基线为 feature/smartlock-model 的 a05b6483716360b4c25338817a57bd751d32ccea。只推送 codex/smartlock-nightly-20261227，main 与 v1.0.0 起点同为 a643b25819a4063addbb60455f84d9948588a815。

## 独立模型与探针

在 Source 下运行，RENODE 指向完整安装内的 renode 可执行文件。仿真使用独立会话与可写临时目录。

```sh
bash Scripts/build-smartlock.sh --voice-only
python3 Scripts/check-smartlock-voice.py "$RENODE" --case normal
python3 Scripts/check-smartlock-voice.py "$RENODE"
```

连续两次构建的 ELF 一致，SHA-256 为 4556dbb08d3af71598343a6f06aefca838c5cdb44f300a643c918d27793a07ba。初次实验并发编译时进程超时，最终探针用 SysTick 中断与 WFI 代替轮询。独立 normal 通过，40、260 ms 的 PC4 为 1、0，结果 0x400F。0x12 的播放区间为 28.800520–108.800520 ms，期间 0x80 被拒。0x34 为 137.403120–217.403120 ms。USART1 依次输出 Start、Task1、Task2。探针不运行 RTOS，任务标记仅用于验证合成等待逻辑。

PC5 窗口沿用已有软件解码器，所有合法字节视作教学播放请求。PC4 极性按场景选择。80 ms 为合成时长，无音频、语义映射或实测依据。前几阶段的不同固件分别等待高、低电平，不能混用结论。未取得可与上一轮核对的课程 AXF 与 HEX，完整启动保留缺口。不得将私人固件、个人资料和临时日志提交到仓库。

## Linux 无界面回归

基于远端核对过的 d9c326e。首次在临时副本运行发现 smartlock-f401.S 和 smartlock-lcd.S 有符号重定位，普通脚本拒绝两份固件。保留普通构建器的严格检查。改由专用脚本在临时目录重建八份 F401 探针，核对全部 ELF 入口、0x20018000 栈顶和加载段。缺少 GNU Arm 编译器时仍检查包内八份 ELF，重建明确跳过。补测 --voice-only 不改其他七个输出。

- Source 下执行 `python3 -m unittest discover -s Tests/Headless -v`，修复后 29 项全部通过，无跳过。增加旧输出哨兵后又独立执行 `python3 -m unittest discover -s Tests/Headless -k smartlock -v`，两项通过。
- 在独立副本运行 `python3 Source/Model/check_smartlock.py`，184 节点、42,298 三角形、五视角、30 个元件和 64 引脚命中及包围盒检查通过。该脚本会写出 PNG，原仓库图片保持未改。
- `node Source/Model/check_smartlock_keypad.mjs` 通过 4096 个掩码和 12 条指针操作路径。此处为 CPU 画布及模拟 DOM，未验证 Mac 窗口。

## 复位缺陷与场景结果

5bd1f18 后专门补测 PC5 高时复位。原代码在 `--case reset-high` 得到 0xE3、一个任务标记。修正首沿判定后重跑 reset-high 与 reset 均通过。另四种模式在修复前已跑通，详细观测见[验收记录](../smartlock/ACCEPTANCE.md)。本次复位只针对教学模型，未复位或改动其他外设。

## Studio 入口与固件对照

在 f720b7f 基础上接入 SmartLockRun、F401 固件菜单、自检与 --voice。CLI 和菜单共用 validateVoice，交叉检查独立 PC5 解码、模型事件、PC4 电平、探针 SRAM、异常和 USART1。手动 PC4 与模型互斥。保留原波形的三个真实模拟 GPIO 输出来源，.stm32cap 备注模型配置。

- 采用同工作区的 Linux 兼容改动编译 Debug 助手，逐次执行 `stm32-lab-check --smartlock "$R" --voice normal` 及 inverted、stuck、silent。四种模式全部通过，命令顺序和任务标记符合验收表。并行编译期间发生过宿主启动超时，复跑后正常。
- `swift test --filter SmartLock` 通过 10 个套件 32 项，包含已公开 PC5 仿真 CSV 回放解码及异常反馈快照。12 组命令行错误参数均被拒。SwiftUI 菜单仅执行 swiftc -frontend -parse，待 Mac 验证。
- 课程启动仍缺同构建 AXF 和 HEX。未修改其他固件库。后续按 [SmartLock 说明](../smartlock/README.md) 对同一对镜像运行默认、手动、高忙和低忙对照，比较输出字节与时刻，不能仅凭退出码认定启动成功。

## 第二轮工作区恢复和 Linux 命令行

北京时间 07:15:07 接续。同一 Debian 13 工作区，工具版本同上，细分模型和推理档未知。远端和本地均为 4ad9925，前序 d9c326e、5bd1f18、f720b7f 可追溯。上轮结束前留在磁盘的 Linux 兼容补丁与测试日志已找回。分开提交 Linux 支持与宿主超时处理。

- SwiftPM 在 Linux 只构建 CLI 与测试，固定 swift-crypto 3.12.3，Mac 使用系统 CryptoKit。缩小 Swift 类型推断表达式。Linux 能检查 LCD 显存，缺 ImageIO 时 PNG 导出明确报错。Mac SwiftUI、PNG 和原生 Xcode 测试仍待验。
- 首次 Linux XCTest 475 项报 7 个失败，CLI 通过 239 项后中断。系统调用追踪定位到 Foundation 替换非空目录失败。Linux 改用同类型暂存路径，文件用 rename，项目树用 renameat2 的 RENAME_EXCHANGE，旧树留在调用方清理的暂存处。拒绝类型不符、符号链接和缺项。文件系统不支持交换时原样报错。macOS 保留 Foundation 原行为。
- 第一轮修复后 475 项 XCTest 和 77 项 Swift Testing 通过。第二轮在 Source 下复跑 `swift test -j 2`（复用独立 --scratch-path），479 项 XCTest、15 个套件 77 项 Swift Testing 全通过，含两个新增替换测试和下一提交的两个进程测试。仓库根目录运行 `stm32-lab-check --self-test Source/Firmware/board-fixture.elf`，245 条 PASS，退出码 0。均为 Linux Debug。

### 进程清理与旧板基线

在 9935b01 后接续。第一轮并发编译时多次遇到 Renode 启动超过 10 秒，F401、F103、仪器和 fixture 曾中断。失败路径现在限时终止本次创建的进程，再清理会话，正常退出也复用该流程。只在 Linux 接受 `STUDIO_RENODE_TIMEOUT_SCALE`（默认 1，上限 6）。第二轮已实测关闭命令流且忽略 TERM 的模拟子进程被回收。12 组无效旗标均在启动 Renode 前拒绝。Source 下 `python3 -m unittest discover -s Tests/Headless -v` 再次 29 项全通过。

第一轮后台脚本在 01:44–01:56 完成。第二轮检查了同一工作区保留的退出码、每组日志和 PASS 计数。使用上述倍率 6 串行执行，未调整 RunFor 或模型时长。以下均为 Linux Debug 和 Renode 1.17.1，无图形界面。

| 调用选项 | 通过的 PASS 行数 |
|---|---|
| F401 --smartlock、F103 --mini103 | 1、2 |
| F407 --fixture、--instruments、F103 与 F407 --multi-mcu | 32、26、5 |
| F401 --nor，w25q16、w25q32、w25q64、w25q128、absent | 每组 1 |
| F407 --nor、--protect、--pages、--erase、--cross | 9、12、9、13、6 |
| F407 --w25q128、--power-cut | 3、5 |
| --voice normal、inverted、stuck、silent | 每组 1 |

F407 的 NOR 汇编示例由 Scripts/build-fixture.py 在临时目录生成，--fixture 与 --instruments 使用 Firmware/board-fixture.elf，双板使用 mini103.elf 与 link407.elf。以上只说明仿真行为，U10 真实容量未知。

### F401 只读函数入口

在 aabf3f5 后加入显式的 --observe-tasks 和「只读观测课程函数入口」。解析 ELF 已定义、有大小的函数符号，只传入可执行 Flash 内的已加载地址，不把固件文本作为命令。Renode 使用独立 CPU 回调记录各入口第一次命中的时间。没有有效符号则拒绝开启。默认关闭，无需修改任务代码或 SRAM。

- 同一工作区保存了另一对未经改动的 14,008 B Keil AXF 与 HEX。它们互相匹配，但不能替代此前在等待 PC4 的版本。六组第一轮命令行对照的串口输出相同，均未收到 PC5 命令。见[验收表](../smartlock/ACCEPTANCE.md)。
- 第二轮独立 Renode 和 Linux Debug 工具对该样本运行 normal。执行 `SMARTLOCK_CAPTURE=observe.csv "$H" --smartlock "$R" project.axf project.hex --voice normal --observe-tasks`，命中 Start_TaskFunction、Task1、Task2，未命中 NV400_SendCMD。与关闭观测时逐字节 cmp CSV，diff USART1/6、1000 ms 采样和语音摘要，均无差异。仍有 NVIC 优先级掩码警告。未上传用户构建、日志或任何本机路径。
- `python3 Scripts/check-smartlock-arguments.py "$H"` 通过 15 组负例。仅输入 HEX 和不含目标符号的内置语音 ELF 开启观测，均给出明确的缺符号提示。Mac 面板只做 swiftc -frontend -parse 检查。
- 第二轮重建后执行 swift test，Linux Debug 481 项 XCTest 与 77 项 Swift Testing 通过，含符号重名、非执行节、缺符号、快照重复、时间越界和缺行检查。

### FreeRTOS 独立调度实验

基于 9267149。只在仓库外检出 README 指定的 FreeRTOS-Kernel V11.1.0（dbf70559b27d39c1fdb68dfb9a32140b6a6777a0）。初次链接缺 libc，改为无标准库链接，提供 xTaskCreateStatic 需要的 memset。首次正常播放的临时版本为 3,584 B，HCLK 显示 16 MHz 而平台 SysTick 固定为 84 MHz。按已有 F401 HSE / PLL 探针初始化后再构建，最终版本 3,664 B。生成文件仅存临时目录。

- `python3 Scripts/check-smartlock-rtos.py "$H" "$R" "$K"` 通过四组。核对 ELF / HEX、CPU 入口、PC5 波形、80 ms 模型忙期、PC4、电平极性、串口、84 MHz 和末次异常，详见[验收](../smartlock/ACCEPTANCE.md)。在此实验中任务通知与调度由 FreeRTOS 执行。原课程代码未变。
- `python3 -B -m unittest discover -s Tests/Headless -k SmartLockRTOS -v` 两项通过，含任务提前进入、超时后仍进入、时钟与电平错误等负例。只测试日志检查器，不能代替 Renode。

### PC5 接收边界

在 718568a 后执行 `python3 Scripts/check-smartlock-timing.py "$R"`。Linux Renode 直接运行通过。233 个边沿和 26 次 PC4 读回与输入计划一致，4 帧接收、9 帧忽略。输入来自模拟监视器，不接入课程镜像。时间边界和恢复结果见[验收记录](../smartlock/ACCEPTANCE.md)。

### 第二轮完整 F401 和旧板命令

第二轮从 Source 执行 `bash Scripts/check-smartlock.sh "$H" "$R"`，27 个场景全通过，退出码 0。包括基础启动、LCD、4 组 NV400F、5 组 MG200、4 组 MFRC522、3 组键盘、4 组 EEPROM、5 组 SPI1。脚本前后跨过 Debug 工具的一次重新链接，新增的函数入口观测在整套场景均默认关闭。W25Q16/32/64/128 分别回报 EF 40 15/16/17/18，断开时 MISO 高。不能据此认定 U10 实物型号。

另以新 Debug 助手重跑离线自检 245 条、F103 启动 2 条、F103 外设 9 条、F407 --fixture 32 条，均通过。33 项 Python 无界面检查已整套执行通过，随后增加的模拟监视器解析测试单独记录。共享主机多进程争用下 F407 --fixture 约 526 秒，建议按组串行执行。

新增 Scripts/check-legacy-boards.py 复用现有 CLI，按 core、examples、storage、rtos 四组复测。离线测试检查 18 个助手调用、五个临时构建、分组选项及首错停止。旧板结果按实际单条命令记录，分组脚本尚未整组跑完，不能把参数检查计作 Renode 运行。完整参数见 [Source 说明](../../Source/README.md)。

### 第十阶段准备 · 内部通道隔离

在 09732b8 之后继续。原理图标注 TIM3 CH1、TIM2 CH2 与串口选路，实物开关仍待核。采用独立的内部通道实验，不改变生产平台和默认固件路由。初跑与补关文件后测试均因找不到 USART2 文件而失败。Renode 将相对文件名定位到了安装目录，两个测试文件实际均为 LAB 与换行四字节。已移出安装目录，改用私有临时目录下的绝对路径并检查路径格式。

- `python3 Scripts/check-smartlock-signals.py "$R"` 实跑通过，两路各六次定时器状态、USART2 四字节与 USART1/6 空缓冲均匹配，安装目录未再出现该文件。
- `python3 -B -m unittest discover -s Tests/Headless -k SmartLockMonitorTests -v` 三项通过，覆盖坏记录、PC4 错误、串口隔离与路径检查。模拟日志只校验解析器，正式结论来自上一行独立 Renode。

### 第二轮 07:45 多外设复测与静态检查

基于 595e2ed。在 Source 下执行 `python3 Scripts/check-smartlock-rtos.py "$H" "$R" "$K" --case normal --with-peripherals`，同一教学示例另挂五个模型。Task1、Task2 分别在 110.177、110.180 ms 首次进入，与单接语音一致，PC4 最终低。其余五个模型的读写、请求及 USART6 TX 均为空。仅 normal 做六模型对照。针对日志缺失和活动计数异常的负例已验证。

Linux Swift 6.2.3 对从 a05b648 到 595e2ed 改动的 40 个 Swift 文件逐个执行 `swiftc -frontend -parse -target arm64-apple-macosx27.0`，全部通过。Linux 文件替换 C 代码与独立 F401 FreeRTOS 主程序分别用 Clang、Arm GCC 执行 -Wall -Wextra -Werror -fsyntax-only 通过。这些检查不提供 macOS SDK 类型检查、Xcode 或 GUI 证据。

旧板分组 --group examples 第一项 --peripherals 在第二轮通过 28 条检查，随后才开始 --lessons，后续结果另记。截至此次记录，Linux Release 正在编译依赖，第二轮 --instruments 尚在运行。勿把未结束的测试计入通过数。

### 第二轮 07:52 复位和旧板状态

基于 af4321c。独立通道脚本扩展为每路十次快照。复位第一路后另一通道保持使能，跨过一个周期后未出现复位通道自行恢复。USART2 复位后 CR1 为零，额外的 0xA5 被丢弃，文件保持四字节。首跑把预期的发送器关闭提示判作失败，现要求恰好出现一次。复测一度只识别九行 TIM3，将解析改为按 TIMCH 标记定位，仍要求全部二十条快照。通过本地日志记录器调用同一脚本 main 实跑，二十条完整且次序正确。离线补测缺行、重复行、日志前缀、告警和错误发送均符合预期。

F407 `python3 Scripts/check-legacy-boards.py "$H" "$R" --group examples` 退出码 0。--peripherals、--lessons、--analog 分别 28、9、10 条通过。第二轮 --instruments 在外部临时脚本的 600 秒限时内完成 23 项，进程退出 124，未完成最后三项，已安排去掉外层限时后复跑。仓库内分组脚本没有此限时。第二轮 36 项无界面整套通过，之后增补的多模型及监视器解析测试分别单跑通过。

### 第三轮 09:44 起复核

北京时间 2026-12-27 09:44:01 从 937b48b 接续，云端 Debian 13 x86_64、Swift 6.2.3、Arm GCC 15.2.1、Renode 1.17.1。模型细分版本与推理档位不可读。第二轮后台的 Linux 构建使用共享的 SwiftPM 缓存目录，在 Source 执行如下命令，核对完成日志中 481 项 XCTest 零失败、15 组共 77 项 Swift Testing 通过。仪器去掉外层 600 秒限时后 526 秒完成 26 条，退出码 0。以上为第二轮结果。

```sh
swift test -c release --scratch-path "$scratch" -j 1 -Xswiftc -no-whole-module-optimization -Xswiftc -num-threads -Xswiftc 1
```

第二轮末尾直接执行内部通道脚本又漏了 TIM3 快照。第三轮将命令集中在临时 resc 中，保留告警和错误，每组快照增加序号，要求十组各按 TIM3、TIM2 排列。未放宽对丢样、重复、错序或额外告警的判定。直接执行 `python3 -B Scripts/check-smartlock-signals.py "$R"` 连续三次均通过。第三轮 `python3 -B -m unittest discover -s Tests/Headless -v` 共 37 项通过。

### 第三轮 09:54 内部通道接入

在 5e5c33c 上加入 --observe-io，默认关闭。只对用户指定的固件启用，在最后一次暂停后获取已有定时器模型的两组快照，独立事件计数器只记录 USART2 累计发送数。没有读取 DR、记录内容或连接外部设备。菜单随重新载入固件恢复关闭。

- Source 下运行 `swift build --product stm32-lab-check --scratch-path "$scratch" -j 2` 和 `swift test --scratch-path "$scratch" -j 2`，Linux Debug 481 项 XCTest、16 组 79 项 Swift Testing 全过。新增两项检查定时器选择、计数范围及缺失、错位、重复快照。SwiftUI 文件用 `swiftc -frontend -parse -target arm64-apple-macosx27.0 Sources/VirtualLab/SmartLockPanel.swift` 通过语法检查，未跑 GUI。
- 首次等待编译时间估计不足，参数检查误调用旧版工具，随后等待实际成功构建并以新版重跑 `python3 Scripts/check-smartlock-arguments.py "$H"`，19 项通过。共享 Linux 主机设 STUDIO_RENODE_TIMEOUT_SCALE=6。
- `python3 -B Scripts/check-smartlock-io.py "$H" "$R"` 通过。独立合成固件通过 Studio 运行，校验两种格式及两次报告，仅多出四行内部通道记录。另跑 `python3 -B Scripts/check-smartlock-signals.py "$R"` 验证 USART2 计数 0、4、4、0，定时器仍各十次采样，详见[结果](../smartlock/ACCEPTANCE.md)。临时机器另验证计数器重置后可继续接收事件。

### 第三轮 10:01 同镜像启动对照

基于 5428d1e。单 HEX + --observe-io 实跑通过。分别以教学程序和 14,008 B 的另一课程镜像执行 `"$H" --smartlock "$R" "$elf" "$hex" --voice normal --observe-tasks --observe-io`，任务时刻与前轮相同。教学程序的 USART2 无发送，两路计数器与通道关闭。课程样本的两路 PWM1 启用，比较值均为零。仓库根目录执行 `"$H" --self-test Source/Firmware/board-fixture.elf` 通过 245 条。38 项无界面通过。

新增 `python3 -B Scripts/compare-smartlock-startup.py "$H" "$R" "$elf" "$hex"`，使用同一组临时副本。仅当所有选定场景完成并逐次通过 Flash 对比才打印摘要。实测错误顺序、重复场景、错误配对、缺失函数符号均退出 2，无结果表。用单 HEX 旧日志检查解析时按预期因无 Flash 对比记录被拒。第三轮 11 项 SmartLock 离线测试通过，含 4 项新对照测试。

教学 ELF + HEX 六组实跑完成。首轮脚本尚未增加 TIM 两列，另用两组 normal 实跑日志验证新列。详见[验收表](../smartlock/ACCEPTANCE.md)。Linux Release 新版仍在构建。未将旧版结果计入新版本。

### 第三轮 10:10 六外设与任务入口

在 8c5a4f6 后执行 `python3 -B Scripts/check-smartlock-rtos.py "$H" "$R" "$K" --with-peripherals`，K 为已核对的 FreeRTOS-Kernel V11.1.0。新编教学程序 3,664 B，normal 与 inverted 在 110.177、110.180 ms 首次进入 Task1 和 Task2，另外两组按预期分别出现 Timeout、NoBusy，均未进入后续任务。四组启用 --observe-io，检查计数、使能和复位值，见[结果](../smartlock/ACCEPTANCE.md)。新增重复日志、缺行与数值变化负例已通过。42 个修改或新增的 Swift 文件通过 Apple Silicon 目标语法解析，不含 Mac SDK 构建。

同一工作目录中另在验证 PC5 忙闲交界。首次长脚本出现 Renode 线程唤醒告警，按失败处理。保留告警检查并安排复测。包含此项待提交离线用例的 `python3 -B -m unittest discover -s Tests/Headless -v` 通过 43 项。

### 第三轮 10:15 课程样本复核与排障

从 90ef3de 继续。第三轮在 Linux Debug 以含 TIM 末态的完整 compare-smartlock-startup.py 执行六组 14,008 字节样本对照，退出码 0。入口、末态和告警数量见[验收记录](../smartlock/ACCEPTANCE.md)。另用 Signals.elf 和 Signals.hex 执行 --case off --no-symbols，函数列为未启用，TIM3、TIM2 的 CCR 为 250、750，USART2 独立累计 4 字节。仅保存文字结论，未提交用户镜像、路径或原始日志。

另一项 PC5 边界验证仍在排障。第二次及第三次运行的 PC5 边沿、模型事件及 PC4 采样全部匹配，但均有 Renode 的 Thread has been woken up 2 times 提示。调整结束后的二次采样间隔没有解决告警。参考上游 [MonitorCondition.Wait](https://github.com/renode/renode-infrastructure/blob/f3a36df7829e8f1baa034663cce561ef88c31ca9/src/Emulator/Main/Utilities/MonitorCondition.cs#L36-L73) 与 TimeHandle，属于宿主线程等待逻辑。该链接是参考源码，未将其当作本机二进制的构建证明。下一步只对直接写模拟 GPIO 的监视器脚本停用空闲 CPU，并保留原有告警检查。实际固件与任务实验照常运行 CPU。

### 第三轮 10:17 忙闲交界实跑

基于 9da88b0。在保留告警检查的情况下，临时加入执行标记后原 WFI 实验无告警通过一次。正式的直接 GPIO 实验改为保持 CPU 暂停，避免在每个 RunFor 边界调度空闲来宾线程。该修改仅用于独立监视器脚本。Studio 及所有运行固件的实验未做此变动。

`python3 -B Scripts/check-smartlock-timing.py "$R"` 实跑通过。341 个边沿、37 次反馈、9 次接收，9 个坏帧被忽略，另一次忙时拒绝。模型快照逐个事件核对，含早 1 µs、同刻与晚 1 µs 的接收顺序。边界由最后上升沿定义。时间相同的两条记录须先结束后开始。此实验未验证真实 NV400F 的命令时序。原脚本中前三次线程告警失败记录保留。

### 第三轮 10:35 旧板核心与存储

第三轮 Debug 使用 5428d1e 的 Swift 与 Renode 模型，后续提交未改该二进制的源码。Source 下执行 `python3 -B Scripts/check-legacy-boards.py "$H" "$R" --group core --group storage`，退出码 0，按以 PASS 开头的日志计 376 条。core 已包含单独跑过的 245 条离线检查，不重复累计。

| 组 | 实际通过 |
|---|---|
| core | 离线 245、F103 最小板 2、F103 外设 9、F407 板卡 32、仪器 26、双板 5，共 319 |
| storage | NOR 9、保护 12、页编程 9、擦除 13、跨页 6、W25Q128 3、断电 5，共 57 |

bbb699a 的暂停 CPU 版本已直接连续两次通过 `python3 -B Scripts/check-smartlock-timing.py "$R"`，第二次另核对五项 SmartLockMonitorTests。未重现此前 WFI 条件下的宿主线程告警。第三轮仍在执行 Linux Release 和 F401 内置场景，完成后单列。

### 第三轮 10:52 F401 复跑

以 bbb699a 的工作树执行 `python3 -B -m unittest discover -s Tests/Headless -v`，最终版本 43 项通过。执行 `bash Scripts/check-smartlock.sh "$H" "$R"` 退出码 0，27 个内置冷启动场景通过，含基础启动、LCD、NV400F 四种反馈、MG200 五组、MFRC522 四组、键盘三组、EEPROM 四组、四容量 NOR 和断开。未传外部固件参数，使用默认关闭的两项只读观测。另用真实 CLI 单独运行了 --observe-io 与 --observe-tasks 对照。

### 第三轮 11:03 收尾与接续

北京时间 2026-12-27 09:44:01 开始，11:03 完成实跑。云端 Debian 13 x86_64，Swift 6.2.3，Renode 1.17.1 portable，Arm GCC 15.2.1。仍无法读取精确模型细分版本或推理档位。本轮从 937b48b 恢复，提交 5e5c33c、5428d1e、8c5a4f6、90ef3de、9da88b0、bbb699a，随后仅追加回归与交接记录。接续时核对独立分支最新 SHA 和工作区状态。

新版 Linux Release 以本文件 09:44 节的相同命令完成构建，耗时 4080.57 秒。XCTest 481 项零失败，Swift Testing 16 组共 79 项通过，退出码 0。Debug 与 Release 数量相同，未加总。将 H 改为本次构建的 release/stm32-lab-check，依次复核如下入口。

```sh
(cd .. && "$H" --self-test Source/Firmware/board-fixture.elf)
python3 -B Scripts/check-smartlock-arguments.py "$H"
python3 -B Scripts/check-smartlock-io.py "$H" "$R"
```

依次通过 245 条、19 组、两次真实 CLI 冷启动对照。启用观测只增加四行输出，TIM3 CH1 与 TIM2 CH2 的 CCR 依次为 250 和 750，USART2 为 4 字节。以上仅限 Renode 教学仿真。下一步需要此前发出 0x12 的原课程同构建文件进行六组对照，另需 Mac 与 Xcode 验证 GUI、窗口、原生测试和打包。未确认原板极性与时序、U10 实际型号、GPIO 复用或开关矩阵。本轮未操作任何物理设备，未发布或合并。

### 第四轮 13:54 内部通道全程统计

北京时间 2026-12-27 13:54:50 从 09f23d6 接续，远端一致，工作树干净。云端 Debian 13 x86_64、Swift 6.2.3、Arm GCC 15.2.1、Renode 1.17.1。精确模型细分版本与推理档位未知。

独立实验将 XYDTimer 内部 Channel1 和 Channel2 输出连接至被动观察器，使用虚拟时钟和固定数量的计数器，不存储原始边沿。执行 `python3 -B Scripts/check-smartlock-signals.py "$R"` 通过。3100 µs 时两路都已复位，TIM3 CH1 与 TIM2 CH2 曾分别出现 6 与 8 个边沿，高电平累计 350 与 1600 µs，同时为高 350 µs。重复读数不重复计时。同刻开关只增加边沿计数。TIM3 强制为高时单独复位观察器，100 µs 后高电平时间 100 µs、边沿为零，再复位 TIM3 新增一个下降沿。检查 14 次统计、20 次通道快照与串口隔离。执行 `python3 -B -m unittest discover -s Tests/Headless -k SmartLockMonitorTests -v` 五项通过，含丢行、重行、错误高电平时长和伪边沿等负例。

### 第四轮 16:24 接续 Studio 入口

北京时间 16:24:25 核对远端 2fa2c17，保留同一工作区尚未提交的 SmartLockIO、SmartLockRun、Signals.S 及 Swift 测试修改。复核前段后台日志。Swift 6.2.3 在 Source 下执行下列命令，Debug 和 Release 各有 481 项 XCTest、16 组 81 项 Swift Testing 通过。Release 构建日志记录 2077.78 秒。scratch 为工作树外的 SwiftPM 缓存。

```sh
swift build --scratch-path "$scratch" --product stm32-lab-check -j 2
swift test --scratch-path "$scratch" -j 2
swift test -c release --scratch-path "$scratch" -j 1 -Xswiftc -no-whole-module-optimization -Xswiftc -num-threads -Xswiftc 1
```

观察器只在指定 --observe-io 或勾选同一选项时接入。CLI 和 Mac 详情复用同一组报告行。Swift 交叉检查虚拟时长、两个通道的高电平并集、边沿奇偶性和定时器末态，缺失或异常时拒绝结果。首次启动默认为低电平，此检查仅适用于完整冷启动。单独复位观察器的行为由独立监视器测试核对。

Release 工具执行 `python3 -B Scripts/check-smartlock-arguments.py "$H"` 通过 19 项。仓库根目录执行 `"$H" --self-test Source/Firmware/board-fixture.elf` 通过 245 条。执行 `python3 -B Scripts/check-smartlock-io.py "$H" "$R"`，持续输出和提前停止两组共四次冷启动，通过 ELF / HEX 及原始报告一致性检查。实际数值见[验收表](../smartlock/ACCEPTANCE.md)。未让真实设备或其他仓库参与测试。

### 第四轮 16:29 启动对照表与多外设检查

从 2ea254b 接续。启动对照在原字段后追加 TIM3 CH1 与 TIM2 CH2 各自的边沿数、高电平时间和两路同时为高时间。使用整个虚拟时段，含 manual 的额外 50 ms。遇到旧工具缺项、重复行、两路高电平并集超出观测窗口等情况均中止打印。执行 `python3 -B Scripts/compare-smartlock-startup.py "$H" "$R" "$elf" "$hex" --case off --no-symbols` 验证提前停止版本，两个寄存器末态均为 0/0/0，最后五列依次为 4、250000、4、750000、250000，与单次报告一致。

执行 `python3 -B -m unittest discover -s Tests/Headless -v` 通过 45 项，含 14 项 SmartLock 离线检查。Swift 6.2.3 以 `swiftc -frontend -parse -target arm64-apple-macosx27.0` 检查 SmartLockIO、SmartLockRun、SmartLockPanel 和 SmartLockIOTests，语法通过。未执行 Mac SDK 类型检查、原生窗口或实际硬件操作。

执行 `python3 -B Scripts/check-smartlock-rtos.py "$H" "$R" "$K" --with-peripherals` 通过四组。六模型同挂，独立 FreeRTOS 教学程序在 normal 和 inverted 进入两个后续任务，stuck 和 silent 分别记录 Timeout、NoBusy，均未进入后续任务。四次冷启动均要求两路内部输出零边沿、高电平时间为零，额外五模型无活动，USART2 与 USART6 无发送。未修改独立课程仓库。

北京时间 16:30 完成 `compare-smartlock-startup.py` 对既有 14,008 B 课程样本的 --case normal --case manual 复测，退出码 0。两组各有三条告警，两个定时器末态均已使能，两个内部输出在本次观测期间均无边沿，高电平时间均为零。未命中 NV400_SendCMD，不能替代旧语音等待镜像。见[验收记录](../smartlock/ACCEPTANCE.md)。未将原始文件或私人日志收入 Git。

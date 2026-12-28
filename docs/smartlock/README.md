# XYD SmartLock 三维检查与 F401 冷启动

先打开[离线实验室](lessons.html)，可进入 8 项独立练习。需要在未安装开发工具的电脑上使用时，在仓库根目录运行以下命令，输出路径必须尚不存在。

```sh
python3 -B Source/Scripts/pack-smartlock-lessons.py SmartLock-Lab.zip
```

开发者若已安装 Python Playwright 和 Chromium，可在根目录执行 `python3 -B Source/Scripts/check-smartlock-lessons-browser.py --chromium /path/to/chromium`。脚本从仓库构建内存包，核对链接、入口页四种宽度和两种外观，分别在独立断网页面导入六份样例。它不读取外部压缩包，也不覆盖系统文件管理器、Safari 或 Mac 应用的实际打开流程。

把 ZIP 完整解压，打开 SmartLock-Lab/index.html。从 samples 目录选择 C02/C04 双副本掉电示例、两份 W25Q 对照镜像和两份 MG200 合成事件。网页不运行固件，虚拟 CPU 检查需要另备命令行工具和 Renode。脚本仅使用列明的网页与事件示例，四份 .bin 由固定测试数据在内存中生成。不要添加用户固件、私人日志或个人信息。

在开发板上方的板型菜单选择「XYD SmartLock V2.3」。左键拖动旋转，Shift 拖动平移，滚轮或双指缩放。点击元件查看位号、型号、网络和估计尺寸。右上角可输入 PC6、U1.37、MG200、MFRC522 或 P1。正面与背面均采用正交投影。按 0 恢复视角。

离线使用可直接打开 [BoardViewerSmartLock.html](../../Source/Sources/LabCore/Resources/BoardViewerSmartLock.html)。它内嵌了与 Studio 相同的 GLB。屏幕与指示灯保持静态，未产生固件数据。选择器只更换观察对象，运行中的原设备、串口和仪器仍属于原会话。

![实板与渲染对照](comparison.jpg)

## 在 Studio 运行 F401 固件

1. 选择「XYD SmartLock V2.3」，从「F401 固件」菜单选择 Renode.app。每次冷启动都会创建独立的 Renode 进程，完成采样后退出。原 F407/F103 会话保持独立。
2. 先「载入内置自检」并点「冷启动」。依次查看 35、45、55 ms 的采样。PA0 从低到高再回低，红灯熄灭，绿灯保持点亮。可用 [汇编源文件](../../Source/Firmware/smartlock-f401.S) 和 [构建脚本](../../Source/Scripts/build-smartlock.sh) 重建探针。
3. 在「打开 AXF / ELF / HEX…」中选择 F401RET6 固件。目标为 512 KiB Flash、96 KiB SRAM，向量表位于 0x08000000。选择 10、100、500 或 1000 ms，再点「冷启动」。勾选 PA0 会在所选时长后附加 10 ms 高、10 ms 低。
4. 在「详情」查看程序计数器、时钟、异常号、GPIO、USART1/6 和告警。若课程固件停在 NV400_BUSY 等待处，可先保存默认结果，再勾选「启动后手动拉高 PC4（+50 ms）」重新冷启动。该选项在重新加载固件时复位。高电平从启动采样后持续到本次运行结束。请先确认固件等待的极性。若代码是 `while (NV400_BUSY)` 且宏直接读取 PC4，高电平会延长等待。人工输入不能证明语音播放成功。
5. 用「波形」导出 PB8、PB9、PC5 的边沿。选 .stm32cap 可保留人工输入说明，也可写 CSV 或 VCD。PA0 与 PC4 只在采样中读取。PC5 解码采用课程驱动的低位先发顺序，起始低电平 4–25 ms，短脉冲 300–500 µs，长脉冲 900–1500 µs。捕获丢失事件时停用解码。

### NV400F 语音忙闲反馈

在「F401 固件」里选择「载入 NV400F 语音自检」，在「NV400F 忙闲反馈」里选择场景，再点「冷启动」。[独立探针](../../Source/Firmware/smartlock-voice.c) 运行 260 ms。先发送 0x12，观察到忙后再发 0x80，等到空闲才输出 Task1、发送 0x34。第二次播放正常结束后输出 Task2。两行文字来自合成探针，不代表课程 RTOS 启动。

| 场景 | 模型 PC4 | 探针 USART1 在 Start 后的输出 | SRAM 结果 |
|---|---|---|---|
| normal | 高忙低闲，忙时拒绝 0x80 | Task1、Task2 | 0x400F |
| inverted | 低忙高闲，忙时拒绝 0x80 | Task1、Task2 | 0x400F |
| stuck | 收到首帧后一直高 | Timeout | 0xE2 |
| silent | 收到首帧仍保持低 | NoBusy | 0xE1 |

[外设模型](../../Source/Sources/LabCore/Resources/XYDNV400F.cs) 在最后一个上升沿接收完整命令，每个字节都作为一次 80 ms 的合成播放请求。忙时拒绝新请求，不延长原计时。探针最多等待 10 次 1 ms 以观察忙，发完 0x80 后最多等待 80 次 1 ms 以观察恢复。超时来自探针。模型不替固件超时退出，不生成声音或映射真实词条。极性、时长与忙时行为均待实测。

载入自己的固件后模型默认关闭。先用同一 AXF 和 HEX 记录默认结果，再分别选择高忙或低忙。只有关闭模型才可手动拉高 PC4。详情分别列出手动输入、模型事件、固件产生的 PC5 波形和 USART1 输出。PC4 的 GPIO 采样与模型输出应独立核对。早期和后期课程固件的等待条件不同，禁止按文件名推断极性。

在 Source 目录用下文 H、R 路径运行。独立脚本的参数为 renode 可执行文件，另测播放中复位。

```bash
for mode in normal inverted stuck silent; do
    "$H" --smartlock "$R" --voice "$mode"
done
"$H" --smartlock "$R" project.axf project.hex --voice normal
"$H" --smartlock "$R" project.axf project.hex --voice inverted
python3 Scripts/check-smartlock-voice.py /path/to/renode --case reset
python3 Scripts/check-smartlock-timing.py /path/to/renode
```

### 从课程 AXF 只读观测任务入口

选中「F401 固件 → 只读观测课程函数入口」后再冷启动，详情按函数列出首次到达的虚拟时刻。默认关闭，换镜像后清除。命令行示例在 Source 下执行，AXF 放第一份，第二份 HEX 用于逐字节比较 Flash。

```sh
"$H" --smartlock "$R" project.axf project.hex --observe-tasks
"$H" --smartlock "$R" project.axf project.hex --voice normal --observe-tasks
```

只读取 AXF / ELF 的 vTaskStartScheduler、xPortStartScheduler、Start_TaskFunction、Task1、Task2、NV400_SendCMD 六个函数符号。要求有长度、所在节为已分配的可执行代码、范围全部落在载入的 F401 Flash。重名或共用同一入口的目标不参与观测。仅传 HEX 或没有可用函数符号时，关闭此选项仍能运行。标为「本次未观测到」表示有可识别符号且本次时间窗没有命中。没有列出的函数缺少可用符号。

Renode 在单核 CPU 首次执行到相应地址时记录虚拟时间，不写来宾内存或寄存器。时间受模拟时钟更新粒度影响。到达入口只能说明控制流到过该地址，不能证明函数已返回、每个任务均正确调度、语音播放成功或业务完成。请与串口、PC5、PC4 和异常号分开对照。

### 本地启动对照

在 Source 下准备同一次构建的 AXF 或 ELF 以及 Intel HEX。以下命令依次使用同一份副本进行六次冷启动，逐次验证两份文件加载后的 Flash 数据一致。此核对只涉及 Flash 内容，构建来源仍需自行确认。H 指向本地 stm32-lab-check，R 指向 Renode。

```sh
python3 Scripts/compare-smartlock-startup.py "$H" "$R" project.axf project.hex
# 只看调度器调用、移植层、启动任务、发送函数和后续任务入口
python3 Scripts/compare-smartlock-startup.py "$H" "$R" project.axf project.hex --scheduler
# 只比较两个条件
python3 Scripts/compare-smartlock-startup.py "$H" "$R" project.axf project.hex --case normal --case stuck
# ELF 中没有可识别的函数符号时
python3 Scripts/compare-smartlock-startup.py "$H" "$R" project.elf project.hex --no-symbols
```

要在[任务时间轴](schedule.html)查看入口对照，保存带 `--scheduler` 命令的标准输出为 UTF-8 文本，再点「导入跟踪或入口表」。允许保留两行说明，表格列之间使用制表符。可导入一到六个场景。在下拉框选 manual 单独观察人工输入。选 stuck，比较回放模型启动和结束计数。无符号时应先核对符号可用性，未命中时先核对采样时窗。可用「入口示例」查看两者的区别。

若要逐次查看任务切入，请使用[独立跟踪脚本](../../Source/Firmware/SmartLockRTOS/README.md#独立任务切入跟踪)生成的五列表。页面初始显示八条手工示例。导入后按任务定位首次或后续切入，节拍相同时按序号查看，表格显示相邻切入间隔。不能用这些间隔推算精确 CPU 占用率。

同一页也可以导入[同步练习](../../Source/Firmware/SmartLockRTOS/README.md#队列与同步实验)的七列 CSV。查看每个观察点的优先级、对端状态、事件值及等待时长。选择「同步示例」练习定位手工构造的优先级偏差。字段或序号错误时保留原图，符合格式但和练习预期不同的值会逐项标记。

还可导入[任务栈观察](../../Source/Firmware/SmartLockRTOS/README.md#任务栈观察)的六列 CSV。选择第 4 条和第 7 条，比较嵌套时和返回后的当前指针距离、历史最小剩余量。单位可在 32 位字与字节之间切换。「栈示例」使用手工数据，实际读数以本次导出为准。

`--scheduler` 单独输出 10 列文本，保留 PC4、PC5 和模型计数，列出六个函数的首次到达时间。它不能与 `--no-symbols`、`--pins` 或 `--mux-time` 合用。[启动复用页](startup.html)继续使用原 18、20、25 列格式。先核对两个调度器入口，再查看启动任务是否实际进入。如果入口存在且未命中，只能缩小排查范围。缺少符号、内联或改名时，不能判断相应阶段是否运行。即使调度器入口命中，也不证明已经切换任务。可用[启动异常对照](../../Source/Firmware/SmartLockRTOS/README.md#启动异常对照)在独立示例重现调度前停留、启动任务挂起和缺少单个符号。

每次运行一个独立虚拟 MCU。off 不接模型，manual 在 1000 ms 手动置高 PC4 并推进 50 ms，normal 与 inverted 分别为高忙与低忙，stuck 在接收后持续忙，silent 无应答。默认不启用其他外设。脚本以制表符分隔输出，在全部场景完成后打印。不写原目录，不展开串口内容、原始警告、文件名和地址。失败时请用单次命令在本机看详情。

| 列 | 如何判断 |
|---|---|
| PC4 采样 | 1000 ms 的 GPIO 采样，manual 箭头右侧为 1050 ms |
| PC5 解出 0x12/总数 | 独立波形解码的命令计数。最多展示前 32 条，零条时仍需核对波形是否有覆盖或缺失 |
| 模型启动/结束 | 模拟播放次数，不代表真实音频。未接入与模型零事件分开记录 |
| 四个函数 | 首次达到入口的虚拟毫秒数。无符号表示没有可用的唯一地址，未命中表示已观察但未到达，未启用表示跳过了入口观测 |
| TIM3 CH1 与 TIM2 CH2 | 分别列出 CEN、CCxE、CCR 末态，含义见下方内部通道说明 |
| USART1/2/6、异常与告警 | 累计发送字节数、最终异常号和可见告警数。不自动判定任务成功或硬件响应 |
| PB4、PB3 末态（可选） | 加 `--pins` 在第 14、15 列记录各引脚的 MODER/AFRL。默认仍输出 18 列，旧表不显示复用配置。 |
| 复用时长（可选） | 加 `--mux-time` 输出 25 列，包含上述末态字段。第 16 列是改变目标字段的写入次数，第 17 至 20 列依次为 PB4 匹配时长、匹配期间 TIM3 CH1 为高的时长、PB3 匹配时长、匹配期间 TIM2 CH2 为高的时长，单位为 ns。统计覆盖全程，不导出逐次写入记录。 |
| 两路边沿与高电平时间、同时为高时间 | 最后五列使用整个观测区间，时间单位为 ns。需使用包含全程统计的辅助工具，缺失记录会中止对照 |

### 离线查看场景差异

在 Source 目录运行以下命令，把同一轮的表格保存在本机。在浏览器中打开 [startup.html](startup.html)，点「打开对照表」选择输出文件。只用这一份 HTML 即可离线查看。初次打开显示人工构造的示例，页面顶部会标明数据来源。

```sh
python3 Scripts/compare-smartlock-startup.py "$H" "$R" project.axf project.hex --mux-time > "$HOME/SmartLock-startup.tsv"
open ../docs/smartlock/startup.html
```

- 默认以 normal 为参照，未包含 normal 时采用第一行。在「参照场景」中切换，只有双方均命中时才计算首次进入时间差。排查启动阻塞时，可对照 NV400_SendCMD、Task1 和 Task2，再核对 PC4 和模型完成次数。
- 「曾翻转，末态未使能」意味着观察期间出现过边沿，末态的 CEN 或 CCxE 已关闭。manual 多观察 50 ms，横条按各组自己的窗口计算。没有采集外部引脚电平。
- 25 列表格可在第 05 节比较同一轮的复用时长，参照场景与第 01 节同步。manual 的窗口为 1050 ms，和其他组对照时不计算复用差值。旧表不显示时长，缺失信息不会被当成零。
- 要比较两版固件，请分别运行导出命令，为每版使用同一次构建的 ELF / HEX，并把结果存为不同文件。先「打开对照表」载入当前版本，再在第 05 节「载入参照表」选择旧版本。仅第 05 节使用第二份表，按场景名称配对，无需行序一致。下行显示当前值减参照值。没有同名场景的行不显示差值。移除参照表即可恢复本表对照，打开新主表会清除旧参照。
- 接受原脚本输出或从表头开始的完整 18、20 或 25 列表格，支持单个场景、部分场景、六场景及 `--no-symbols`。文件上限 64 KiB。请勿拼接不同运行，表格没有镜像身份信息。导入失败会保留之前的显示。

在仓库根目录用 Node.js 18 或更高版本运行 `node Source/Tests/Headless/smartlock-startup.test.js`。测试对照 Python 输出格式，使用简化 DOM 验证读表与交互逻辑，不覆盖浏览器布局。

#### 复现末态相同的两组实验

直接点页面顶部「复用示例」即可查看构造数据。要用 Renode 产生实测的仿真摘要，在 Source 目录执行以下命令。需要 Arm GNU 工具链及含动态复用观测的辅助工具，H 和 R 同上。将 Switching.tsv 作为主表、Matched.tsv 作为参照表。

```sh
out=$(mktemp -d)
for name in Matched Switching; do
    elf="Sources/LabCore/Resources/SmartLock${name}Probe.elf"
    arm-none-eabi-objcopy -O ihex "$elf" "$out/$name.hex"
    python3 Scripts/compare-smartlock-startup.py "$H" "$R" "$elf" "$out/$name.hex" \
        --case off --no-symbols --mux-time > "$out/$name.tsv"
done
node Tests/Headless/smartlock-startup.test.js "$out/Switching.tsv" "$out/Matched.tsv"
```

两组末态均为 PB4 2/2、PB3 2/1。切换组多 4 次变化，PB4 和 PB3 匹配时间分别少 2 ms 和 1 ms，匹配期间 TIM3 和 TIM2 为高的时间分别少 500 µs 和 750 µs。详见[切换过程](#pb4-与-pb3-复用排查)。

### 独立 FreeRTOS 调度实验

执行 `python3 Scripts/check-smartlock-rtos.py "$H" "$R" "$K"`，K 指向外部 FreeRTOS-Kernel V11.1.0。参见[构建步骤与实验原理](../../Source/Firmware/SmartLockRTOS/README.md)。该教学程序使用静态任务和通知，验证正常、反相、持续忙和无应答。原有的 260 ms 无内核探针用于独立验证忙时拒收和复位。两组实验与原课程构建分开验收。

### 只读观测内部通道

在「F401 固件」打开自己的 AXF、ELF 或 HEX，勾选「只读观测 TIM3、TIM2、PB4/PB3 与 USART2」，点击「冷启动」，从「详情」查看结果。默认关闭，重新打开文件会清除勾选。双定时器自检会自动开启观测，其他内置探针保持关闭。命令行可单独使用 HEX，若要同时观测函数入口，第一份镜像需含可识别符号。

```sh
"$H" --smartlock "$R" project.hex --observe-io
"$H" --smartlock "$R" project.axf project.hex --voice normal --observe-tasks --observe-io
```

- TIM3 CH1、TIM2 CH2 的寄存器行显示最后一次暂停时的运行状态。CEN 为计数器使能，CCxE 为通道使能。PSC、ARR、CCR 是模型当前的分频、自动重装和比较或捕获寄存器值。PWM1 或 PWM2 表示配置模式，仍需检查使能位。即使两路已经关闭，也可继续查看全程统计。
- 从冷启动至最后一次暂停，分别统计两路定时器内部输出的电平变化次数和高电平累计时间，另列两路同时为高的累计时间。采用 Renode 虚拟时间，单位为 ns。上升沿和下降沿各计一次，包括同一时刻的切换。尚未结束的高电平计至暂停时刻。没有保存波形，无法从累计值还原每个脉冲的位置或宽度。
- 例如，TIM3 CH1 最后显示 CEN=0、CCxE=0、CCR=0，但统计显示 4 个边沿、高 250000 ns，说明此前内部输出曾为高。无法由此推断真实引脚上的脉冲。
- USART2 TX 仅统计此次仿真发出的字节数。观察器不保存字节内容，不读取数据寄存器，也不注入接收数据。USART1 和 USART6 沿用原有采集。
- 引脚观测记录 PB4、PB3 的 MODER 和 AFRL 字段变化，并在暂停时核对末态。J3 和无线选路均未接入，不能据此断定外部设备有响应。

### 内置双定时器与串口自检

在 SmartLock 的「F401 固件」菜单选择「载入双定时器与串口自检」，先选「持续输出」，点击「冷启动」。在面板下方查看两路边沿数和 USART2 字节数，打开「详情」核对累计高电平时间。再载入「首次更新后关闭」重复实验。两次都运行 1000 ms 的虚拟时间，均不需要自备 AXF 或 HEX。

| 场景 | TIM3 CH1 / TIM2 CH2 末态 CCR | 每路边沿 | 两路累计高电平时间 | 同时为高 |
|---|---|---|---|---|
| 持续输出 | 250 / 750 | 2001 次 | 250 ms / 750 ms | 250 ms |
| 首次更新后关闭 | 0 / 0 | 4 次 | 250 µs / 750 µs | 250 µs |

第二组关闭通道并清零比较值后，寄存器不再显示先前输出。全程计数仍能发现短暂活动。两组都要求 USART2 发送 4 字节、USART1 和 USART6 静默。这两组沿用 GPIOB 复位配置，两个引脚均为 AF0，出现「复用不匹配」符合预期。

### PB4 与 PB3 复用排查

当定时器有边沿但预期的引脚没有输出时，先核对通道是否使能，再看 GPIO 模式和 AF 编号。根据 [ST 数据手册 DS10086 的 Port B 复用表](https://www.st.com/resource/en/datasheet/stm32f401ce.pdf#page=46)，PB4 的 TIM3 CH1 使用 AF2，PB3 的 TIM2 CH2 使用 AF1。此处只检查 MCU 配置，[板上 U6 的 IA、IB 接线](Components.csv)仍待实板核对。

在「载入双定时器与串口自检」中依次选择后四项并冷启动。四组的内部 PWM 与「持续输出」相同，只有复用配置变化。下表按 MODER/AFRL 列出各引脚的末态。

| 自检参数 | PB4 · TIM3 CH1 | PB3 · TIM2 CH2 | 预期现象 |
|---|---|---|---|
| `--signals matched` | 2/2 | 2/1 | 两路复用匹配 |
| `--signals gpio` | 1/2 | 1/1 | 两路均为普通输出，AF 编号没有生效 |
| `--signals mismatch` | 2/5 | 2/1 | 仅 PB4 复用不匹配 |
| `--signals switching` | 2/2 | 2/1 | 末态与 matched 相同，中途两路都曾短暂切走 |

对比「PB4 与 PB3 复用匹配」与「暂时切换 PB4 与 PB3 后恢复」。打开「详情」，从冷启动开始查看每条变化发生的虚拟时刻。

- 0 ms 时写入 AFRL，两路开始匹配。1 ms 时 PB4 改选 AF5。2 ms 时 PB3 改为普通输出。3 ms 时先恢复 PB3，再恢复 PB4。两次恢复写入发生在同一虚拟时刻，均列入记录，间隔按 0 ns 计算。
- 在 1000 ms 内，PB4 匹配 998 ms，其中 TIM3 CH1 为高 249.5 ms。PB3 匹配 999 ms，其中 TIM2 CH2 为高 749.25 ms。对照组全程匹配，高电平分别累计 250 和 750 ms。
- 只记录目标字段发生变化的写入。单次写入即使同时改变两个引脚也只计一次。详情保留最近 32 次和总次数，累计时间覆盖整个窗口。时间单位为 ns，精度受 Renode 虚拟时间推进方式限制。离线对照表的 `--pins` 两列仍只表示末态。

「自检通过」表示重现了所选条件，包括故意选错 AF 的场景。MODER 不为 2 时一律标为「未启用复用」。末态复用匹配无法说明先前所有脉冲都传到引脚，也无法推断 L9110S 的方向、锁舌行程或实际电平。双定时器自检不能叠加外部镜像、人工输入或其他模型。见[构建与运行](../../Source/README.md#f401-内部通道)。

### 查看单次复用时间轴

在浏览器打开本地 [startup.html](startup.html)，点击「复用时间轴」。可直接查看内置示例，也可用「打开复用 CSV」读取下方导出的文件。两个视图独立保留当前数据，刷新页面后清除。文件只在本机解析。

1. 示例中 PB4 在 1 ms 切到 AF5，PB3 在 2 ms 改为输出。把指针移到色带上或点按色带查看该区间的两路配置。括号内依次为 MODER 和 AFRL 字段。
2. 分别点第 4、5 条序号。两次写入均发生在 3 ms，先恢复 PB3，再恢复 PB4。第 4 条持续 0 ns，因此只在明细中列出，不单独占用时间宽度。
3. 点「全程」回到 1000 ms 的完整窗口。用「放大」「缩小」和左右箭头查看局部。「聚焦变化」定位到保留的写入。全程 PB4 匹配 998 ms，PB3 匹配 999 ms，缩放不改变统计。
4. 无变化时两路全程保持 AF0。超过 32 条时，首次保留记录之前的时间段以斜纹标识。汇总包括未知时段，无法用累计时间推算早期配置或各次 PWM 脉冲的位置。

导入只接受不超过 64 KiB 的 17 列复用 CSV。遇到序号中断、时刻倒退、匹配标记错误或末态不符，页面保留当前记录并显示原因。多场景 TSV 仍用「打开对照表」导入。

### 导出单次复用记录

冷启动前启用「只读观测 TIM3、TIM2、PB4/PB3 与 USART2」，或直接载入任一双定时器自检。完成后点 PB4、PB3 末态右侧的「复用 CSV…」，也可打开「详情」选择「导出复用 CSV…」。保存窗口提示本次观测时长和保留范围。默认文件名为 `SmartLock-GPIOB.csv`。

导出使用本次运行的所有观测时段，包括人工输入后的延长窗口。切换「采样」只改变当前显示的采样点。重新载入固件或开始下一次冷启动会清除上一次结果。未观测时没有导出入口。零变化时仍保留表头和一行汇总。

命令行也能生成同一格式。使用未占用的 `.csv` 文件名，仅对本次命令设置变量。固件检查或运行失败时不导出。

```sh
SMARTLOCK_MUX_CSV=switching.csv "$H" --smartlock "$R" --signals switching
SMARTLOCK_MUX_CSV=boot.csv "$H" --smartlock "$R" project.hex --observe-io
```

CSV 使用 UTF-8 和十进制整数。前面的 `change` 行记录写入后的字段，最后一行 `summary` 记录最终状态与整个窗口的统计。文件不含固件路径、串口内容或原始日志。若要在离线页对照多次启动，请另用 [25 列启动摘要](#离线查看场景差异)。

| 字段 | 读法 |
|---|---|
| `record`、`sequence` | 变化行从 1 开始按原始写入顺序编号。相同时间的写入保留各自序号。汇总行序号留空。 |
| `time_ns` | 自冷启动起的虚拟时间，汇总行是观测窗口结束时刻。 |
| `pb4_moder`、`pb4_afrl`、`pb4_matched` | PB4 的模式、AF 编号和匹配标记。模式 2 且 AF2 时标记为 1。PB3 对应字段以 `pb3_` 开头，模式 2 且 AF1 时为 1。 |
| `total_changes`、`retained_changes`、`omitted_changes`、`truncated` | 仅汇总行填写总数、保留数、省略数和截断标记。发生 37 次变化时保留第 6 至 37 条，四列依次为 37、32、5、1。 |
| `pb4_matched_ns`、`tim3_ch1_high_while_matched_ns` | 全程 PB4 复用匹配时间和其中 TIM3 CH1 为高的时间。仅汇总行填写。 |
| `pb3_matched_ns`、`tim2_ch2_high_while_matched_ns` | 全程 PB3 复用匹配时间和其中 TIM2 CH2 为高的时间。仅汇总行填写。 |

例如 switching 的第 4、5 条记录均发生在 3000000 ns，按序号可看到先恢复 PB3，再恢复 PB4。截断时无法从保留行还原早期切换，累计值仍覆盖全程。上述时间仅描述内部配置和通道输出。

### 内部通道隔离实验

在 Source 下执行 `python3 Scripts/check-smartlock-io.py "$H" "$R"`，需要 Arm GCC 和 objcopy。脚本临时构建 [F401 教学镜像](../../Source/Tests/Fixtures/SmartLock/Signals.S)，通过 Studio 校验 ELF 与 HEX 等价，分别在持续输出、首周期后关闭和三种复用配置下对比开关观测前后的冷启动报告。另用测试专用固件等待人工 PC4 输入。在 1000 ms 暂停后拉高 PC4，再推进 50 ms，确认使用最后一次暂停的 MODER 与 AFRL。整个过程只使用虚拟 MCU。

`python3 Scripts/check-smartlock-signals.py /path/to/renode` 单独检查 TIM3 CH1、TIM2 CH2 的数字输出快照、累计时间、观察器复位与 USART2 TX 留存。只使用模拟监视器和本机临时文件，不输入用户镜像。结果见[验收记录](ACCEPTANCE.md)。此实验没有接入 GPIO 复用、J3、无线模块或外部网络。

### LCD 六色条与用户固件

选择「F401 固件 → 载入 LCD 六色条自检」，点击「冷启动」，再切换到正面。独立的 [F401 探针](../../Source/Firmware/smartlock-lcd.S) 向 SPI2 写入 240 × 240 个 RGB565 像素。自上而下应为红、绿、蓝、黄、青、品红，每条 40 行。点击「LCD」可查看当前采样点的原始显存或导出 PNG。显示关闭或休眠时暂停三维贴图，显存仍可查看。切换采样点可对比各时刻的内容。

![仿真器导出显存经三维查看器 CPU 渲染的正面图](LCD-front.png)

命令行使用下方的 H 和 R 路径。运行 `SMARTLOCK_LCD_PNG=frame.png "$H" --smartlock "$R" --lcd` 自检并导出最后一帧。替换 `--lcd` 为用户固件路径可检查自己的画面。请使用新的输出文件名。未写像素时拒绝导出。仅打开 HTML 不会启动固件。

| 输入或命令 | 当前实现 |
|---|---|
| SPI2、PB12、PB14、PB10 | 硬件 SPI 字节流，低片选、命令和数据切换、低复位。不会检查 PB13/PB15 实际复用配置，不接收软件模拟 SPI。 |
| 0x2A、0x2B、0x2C、0x3C | 列和行窗口，写显存、继续写入。越界窗口不参与写入，重新设定窗口后恢复。 |
| 0x3A、0x36 | 0x55 或 0x05，高字节优先 RGB565。支持交换坐标、镜像和 BGR。 |
| 0x01、0x10、0x11、0x28、0x29 | 模拟复位、睡眠、唤醒、关屏和开屏。复位会清空模型显存。 |

按 ST7789 系列命令子集与零偏移建模，未确认实板控制器、玻璃偏移或 PB1 背光极性。未模拟读回、反色、刷新时序和上电延时。每次采样之间最多缓存 4 MiB 事件，溢出会中止本次采样。彩条固件仅用于 Renode。

### MG200 指纹通信

打开[离线合成练习](mg200.html)，依次放置、采集、抬起三次，然后注册编号 7。尝试在注册前切换应答故障。丢弃应答时，练习演示等待 12 ms 后超时。再次放置后搜索，核对模拟库，再试重复注册和删除。断电保留已登记的编号，重置练习清空全部状态。只保留最近 400 条练习记录。时间由页面生成，按放由人控制，不替代下方虚拟 CPU 自检。

选择「打开事件 CSV」可查看[残留应答](MG200-stale.csv)或[中途断电](MG200-power.csv)。每页 40 条，最多 2 MiB、65,536 个原始事件。一次请求合并展示 TX 和 RX，时间为 command 事件的时间。PC0 变化可能插在回包中。断电截断、记录结束和模型主动丢弃分开显示。单看丢弃事件无法断言固件已超时。返回练习会保留原先的模拟库与采集进度。

在仓库根目录运行 `node Source/Tests/Headless/smartlock-mg200.test.js` 检查解码器，或用 Playwright 运行 `python3 -B Source/Scripts/check-smartlock-mg200-browser.py --chromium /path/to/chromium`。页面不接收指纹图像。只选用合成 CSV。

在「F401 固件」中选择「载入 MG200 指纹自检」，再选「MG200 场景」并点「冷启动」。[探针固件](../../Source/Firmware/smartlock-mg200.c) 在 100 ms 仿真窗口内用 USART6 发请求，通过 RXNE 中断接收，用独立的 12 ms 时限判断应答超时。每次更换场景后需重新冷启动。打开自己的固件会默认断开模型。

| 场景 | 内置探针的预期结果 | 如何解读 |
|---|---|---|
| 自动按放 · 正常应答 | 0x200 | 三次采集后注册 ID 7，断电重上电后比对，验证重复注册、删除、空库，再注册 ID 8 并清空 |
| 无手指 | 0xB2 | PC0 保持低，探针主动发一次采集命令检查响应 |
| 注册时返回旧 0x51 | 4 | 发送 0x7F，收到校验正确的 0x51 应答 |
| 注册应答校验错误 | 5 | 命令正确，预期校验字节 0x44，实际 0x45 |
| 注册无应答 | 6 | 前三次采集成功，注册应答被丢弃，探针在等待时限后退出 |

「详情」按虚拟时间列出 PC1 电源、PC0 触摸、请求与回包。「指纹 CSV」导出所有事件。以 MCU 为参照，`tx` 是 USART6 发出的字节，`rx` 是模型交给 UART 的字节。只有内置探针另外记录固件中断实际接收的字节数和 IDLE 次数。用户固件若一直等待 PC0 或接收标志，可能直到采样结束都没有返回值。

命令行沿用下一节的 H、R。省略用户固件时运行自检。导出需使用新文件名。

```bash
SMARTLOCK_MG200_CSV=stale.csv "$H" --smartlock "$R" --mg200 stale
"$H" --smartlock "$R" project.axf --mg200 normal
# 在仓库根目录运行 GPIO、LCD、五种指纹场景和四种读卡场景
Source/Scripts/check-smartlock.sh "$H" "$R"
```

- 协议按课程驱动的 7 字节请求和 8 字节应答实现，支持 0x51、0x7F、0x71、0x73、0x54。假设 PC6/PC7 已接通 USART6，未核验拨动开关、引脚复用和物理波特率。模型按 115200 8N1 近似，首字节延迟 1 ms，之后间隔 87 µs。PC1 上电和采集结束后约 3 ms 自动按下。
- 仅用一个虚拟手指，比对时返回已登记的最小 ID。断电会清空未完成的采集和待发字节，已登记的 ID 保留到本次仿真结束。三种注册通信故障均发生在登记之后。模型中的登记数量与固件是否收到成功应答分开显示。
- 仿真不读取指纹图像，不模拟生物特征算法。故障注入可复现报文现象，不能据此确定实板故障的原因。详情最多展示前 128 条记录，超过 65,536 个原始事件会停止本次采样并报错。

### MFRC522 合成换卡实验

在[换卡与 SPI3](cards.html)点选 A、B、C 或移出，按扫描编号切换寻卡、防冲突、选卡和休眠步骤。练习只推演寄存器顺序，不显示虚构时间。将页面生成的命令用于下面的独立实验，随后选择「导入换卡 CSV」。导入时检查每次片选的地址、方向、时间顺序和整组扫描的寄存器访问。时序表不含响应内容，固件是否实际选中以脚本的 CPU 检查为准。返回练习会保留先前编排。

在 Source 目录运行下列命令。需要 Arm GNU Toolchain 与 Renode。脚本只编译[内置教学程序](../../Source/Tests/Fixtures/SmartLock/CardLesson.c)，不接收外部镜像或自定卡号。

```bash
python3 -B Scripts/check-smartlock-cards.py "$R" --slots=-AA-BCCA- --csv cards.csv
```

`--slots` 指定 1 至 32 次扫描。A、B、C 是三张固定的合成卡，减号移出当前卡。仿真从空场开始，第 1 ms 放入第一项，以后每 5 ms 更新一次，更新时暂停 CPU，每次仅一张卡在场。固件用 REQA 寻卡，核对 ATQA、四字节标识与 BCC，校验选卡应答，再用 HLTA 让卡休眠。同一张卡继续留在场内，下一次 REQA 没有应答。移出再移入或换卡后可再选卡。未模拟两张卡同时在场的射频仲裁。

可省略 `--csv`。指定时必须使用新文件。三列依次为虚拟微秒、事件和十进制参数。place 的 0 至 3 依次表示移出、A、B、C。cs_low、cs_high 标记片选边沿，address、read、write 记录寄存器编号，不保存传输内容。初始化可能包含一对没有字节的片选边沿。保留同一微秒的原始顺序，不据此计算物理 SPI 时钟或传输速率。此表仅供独立换卡实验使用，与下一节应用导出的协议事件表分开。

### MFRC522 读卡与 KEY1 联调

选择「F401 固件 → 载入 MFRC522 读卡自检」，选择「MFRC522 场景」，再点「冷启动」。[探针源码](../../Source/Firmware/smartlock-rc522.c) 用 SPI3 读写寄存器。每次运行都检查片选、硬件与软件复位、64 字节 FIFO 的溢出和清空，再发起寻卡。详情中的溢出事件是自检主动触发的边界测试。

| 场景 | 探针结果 | 详情中可以观察到的差异 |
|---|---|---|
| 虚拟卡 | 0x522 | WUPA、ATQA 04 00、防冲突、选卡、HLTA、休眠后 REQA 无应答、再次 WUPA 成功 |
| 无卡 | 1 | 自动计时已启用，寻卡立即置 TimerIRq，FIFO 无应答数据 |
| BCC 错误 | 2 | 返回 UID 12 34 56 78，校验字节从 08 改为 09，探针停止选卡 |
| 轮询超时 | 0x60 | 不置完成或计时标志，固件执行 600 次轮询后退出 |

**用课程固件读卡**。打开 AXF、ELF 或 HEX 后，读卡器默认断开。选择虚拟卡，关闭普通 PA0 脉冲，勾选「模拟读卡按键」，选择 1000 ms，再冷启动。该选项从启动时起把 PC13 置高以模拟 KEY2 松开，在启动采样和可选 PC4 操作后，把 PA0 拉高 50 ms 再释放 350 ms。是否识别短按取决于固件扫描周期。挂接模型本身不会触发按键或调用读卡函数。可以同时启用 MG200。

查看「详情」中的 SPI3 读写次数、寻卡次数、协议事件和 USART1 输出。天线开启但寻卡为零时，先检查任务、按键和语音等待。显示选卡应答只说明模型已返回数据，是否读到正确卡号应以固件输出为准。「读卡 CSV」导出按发生顺序记录的仿真时间、场景和事件，不采集任意 FIFO 内容。详情最多预览 128 条，超过 8192 条事件会报错。虚拟时间相同的事件保持原顺序。

```bash
"$H" --smartlock "$R" --rc522 card
SMARTLOCK_RC522_CSV=reader.csv "$H" --smartlock "$R" project.axf --rc522 card --key1
```

H、R 见下一节。场景值为 `card`、`absent`、`bcc`、`timeout`。命令行导出请使用新文件名。

[读卡器模型](../../Source/Sources/LabCore/Resources/XYDMFRC522.cs) 参考 [NXP MFRC522 数据手册](https://www.nxp.com/docs/en/data-sheet/MFRC522.pdf) 和课程驱动。PA15 低有效片选，PD2 低复位，PC10/11/12 对应 SCK/MISO/MOSI。仅模拟硬件 SPI3 字节流、课程所用寄存器及单张固定四字节 UID 的 Type A 识别流程。版本寄存器 0x92 是模拟值。计时器仅模拟标志，未模拟实际延时、射频波形、IRQ 引脚、多卡仲裁、认证、扇区数据或门锁动作。模型不验证引脚复用、电气时序或射频距离。

### U10 外置 SPI Flash

选择「F401 固件 → 载入 SPI Flash 自检」，再点「冷启动」。自检默认使用模拟 W25Q64，可从「SPI Flash 场景」切换。打开「详情」查看探针实际读回的 JEDEC ID、页边界校验值和模型计数。载入自己的固件后默认关闭模型，需要重新选择场景。

[元件表](Components.csv) 只确认 U10 的引脚，未确认型号。PA4 为低有效片选，PA5、PA6、PA7 分别为 SCK、MISO、MOSI。模型使用硬件 SPI1 和 PA4 两次跳变之间的事务，未模拟 GPIO 软件 SPI、引脚复用检查或板级电气时序。模型列表沿用 [Studio 容量配置](../../Source/Sources/LabCore/NORFlashModel.swift)。

| 场景参数 | 容量 | 模拟 JEDEC ID | 最后一个字节地址 |
|---|---:|---|---|
| `w25q16` | 2 MiB | EF 40 15 | 0x1FFFFF |
| `w25q32` | 4 MiB | EF 40 16 | 0x3FFFFF |
| `w25q64` | 8 MiB | EF 40 17 | 0x7FFFFF |
| `w25q128` | 16 MiB | EF 40 18 | 0xFFFFFF |
| `absent` | 设备断开 | FF FF FF | 无 |

默认每次冷启动从全 FF 的空白镜像开始，退出后丢弃。片选期间的总字节数包括命令、地址和数据，读取量只统计普通读和快速读的数据。编程和擦除按实际完成次数计数。忙时拒绝和缺少写使能单独统计。若自有固件的总字节数为零，请检查是否执行 SPI1 传输并拉低 PA4。菜单显示的是所选模型，不能据此识别实物。

[独立自检固件](../../Source/Firmware/smartlock-nor.c) 会写入并擦除模拟介质，仅供 Renode 使用，请勿烧录到实板。使用下文的 H 和 R 路径复现。

```bash
"$H" --smartlock "$R" --nor w25q64
"$H" --smartlock "$R" --nor absent
"$H" --smartlock "$R" project.axf project.hex --nor w25q128
```

### W25Q 掉电和写保护练习

从 Source 运行 `python3 -B Scripts/check-smartlock-nor-cuts.py "$R"`，可加 `--case w25q16` 单跑。需要 Arm GNU Toolchain。[独立探针](../../Source/Tests/Fixtures/SmartLock/NORInterrupt.c)在同一台仿真机器中启动五次，每次重新导入会话文件，只使用脚本生成的数据。

1. 从 0x2FE 连续写 8 字节，操作进行到 1 ms 时注入掉电。教学模型按指定比例保留前 4 字节，跨页尾回绕到 0x200。
2. 对 0x1000 开始的 4 KiB 扇区发起擦除，同样在 1 ms 切断，模型只擦前 2048 字节。
3. 读回上两步的边界，尝试写状态寄存器并在完成前掉电。
4. 复位后核对未提交的状态写没有生效，再次写入全阵列保护并等待完成。
5. 仅复位 MCU，确认模拟芯片保持保护标志，页编程和扇区擦除均被拒绝，原数据不变。脚本最后比较整份镜像。

50% 是显式注入的教学参数，和实际经过的时间比例无关。状态寄存器的保留仅限同一模拟芯片实例。外部 .bin 不含寄存器。此实验独立于普通 CLI 的整页提交行为。

### W25Q 镜像和分区查看

使用 `--nor-out` 导出模拟器已完成编程和擦除的原始字节。用 `--nor-in` 加载同容量的普通 .bin。仅导入时源文件不会更新。内置探针只允许从空白开始，导出需指定新文件名。文件内不含状态寄存器、未完成的写操作或型号元数据。镜像只用于本地合成实验，禁止放入真实凭证。下面从 Source 运行。

```sh
"$H" --smartlock "$R" --nor w25q16 --nor-out before.bin
"$H" --smartlock "$R" teaching.elf --nor w25q16 --nor-in before.bin --nor-out after.bin
python3 -B Scripts/inspect-smartlock-nor.py after.bin --before before.bin --region 0:4096 --region 0x1000:0x1000
python3 -B Scripts/check-smartlock-nor.py "$H" "$R"
```

在[离线镜像对照页](nor.html)选择「载入当前镜像」打开 after.bin，再「添加初始镜像」打开同容量的 before.bin。两份文件都留在内存，不上传、不改写。重新载入当前镜像会清除先前对照。初始手工示例不代表实物内容。

可用十进制或带 0x 前缀的十六进制指定起点和字节数，例如起点 0xFFF、长度 2 可观察扇区边界。分布图按扇区分组，点 Δ 定位组内首个变化，点 • 定位非空字节。下方表格按 256 字节一页显示，选中字节后可用方向键移动。变化统计只看选区，含 0 → 1 的字节需要额外擦除才能从初始内容得到，不能推断真实擦除次数。

要复测浏览器入口，在 Source 下用内置探针导出合成文件，再运行以下脚本。可追加 `--chromium` 指定已安装的浏览器路径，需要 Python Playwright。

```sh
out="$(mktemp -d)"
for chip in w25q16 w25q32 w25q64 w25q128; do
    "$H" --smartlock "$R" --nor "$chip" --nor-out "$out/$chip.bin" || break
done
node Tests/Headless/smartlock-nor.test.js "$out"
python3 -B Scripts/check-smartlock-nor-browser.py "$out"
```

[命令行只读查看器](../../Source/Scripts/inspect-smartlock-nor.py)默认统计整片。可重复指定互不重叠的 `起始地址:字节数`。上例为开头两个扇区，不推断课程布局。统计非 FF 字节数、包含非 FF 数据的物理页数、涉及的扇区编号和与初始镜像的差异字节数。只计算区间内的数据，未对齐 4 KiB 时提醒区外共享同一擦除单元。非 FF 字节数不能反映写入次数。

### EEPROM 跨复位与跨冷启动

默认每次重新开始。要延续一次教学实验，在成功结束后显式导出新文件，下次启动时把它作为初始镜像。两个文件参数可单独使用。只采用合成数据，镜像保存在本机，不要提交或分享。以下命令在 Source 下执行。

```sh
# 用内置探针从空白介质写入合成页面和边界数据，导出 256 字节镜像
"$H" --smartlock "$R" --eeprom c02 --eeprom-out first.bin
# 用自己的教学读回程序加载副本，另存本轮结果
"$H" --smartlock "$R" teaching.elf --eeprom c02 --eeprom-in first.bin --eeprom-out second.bin
# 用同一程序验证跳过首次初始化、保留损坏标志和写保护
python3 -B Scripts/check-smartlock-eeprom.py "$R" --helper "$H"
```

- `--eeprom-in` 只接受与容量精确匹配的普通 .bin，c02 与 protected-c02 为 256 B，c04 与 protected 为 512 B。无头、按字节地址排列。内置探针固定从空白开始，导入时请显式指定教学 ELF / HEX。型号不匹配、设备断开、已有输出名均拒绝。
- `--eeprom-out` 仅在命令行校验通过后另存快照。输入文件保持原样。只有输入时，当前会话的更改不会传回源文件。未指定文件参数时，报告仍只含计数。内置探针用于页回绕和跨界实验，与首次开机标志实验相互独立。
- [合成开机探针](../../Source/Tests/Fixtures/SmartLock/EEPROMBoot.c) 在 c02 的 0x020 或 c04 的 0x120 读取两个字节。FF FF 才尝试写 A5 5A，读回成功报告 01，已有标志报告 02，其他内容报告 03 并保留，写保护报告 04。这是独立教学约定，不对应课程地址或凭证。测试将每次启动分为独立进程，并检查整个镜像。省略 `--helper` 仅运行同一 Renode 进程的 machine Reset。

### EEPROM 写周期与掉电

用 `python3 -B Scripts/check-smartlock-eeprom.py "$R"` 对照仅复位 MCU 和模拟介质掉电。STOP 前复位，串行缓存被清除。STOP 后 2 ms 复位且继续给模拟存储器供电，写入仍以原 STOP 为计时起点，4999 µs 仍待提交，5000 µs 已完成。这是该仿真模型的行为。

不启动仿真器时，可以打开[镜像编辑器](eeprom.html)，展开「页写回绕与掉电练习」。定位到 0x00F，选 12 34。C02 的第二个字节会回到 0x008，C04 则回到 0x000。尝试 18 字节序列，有重复地址时以缓存中的最后一次写入为准。选择 STOP 后 2 ms 复位 MCU，再比较 4999 和 5000 µs。保护、未收到 STOP 或写周期未完成时，不会把未提交字节应用到副本。

页面只预估一次独立事务。「将保留结果应用到副本」把已提交的差异合并为一次编辑，支持撤销。页写练习的介质条件、双页记录的保护预估与直接编辑相互独立。页面不能替代下面的 GPIO 和固件验收。

在上述脚本的 GPIO 检查中，暂停 CPU 后从 0x0FF 发送连续 18 字节 0x00 至 0x11，C04 另从 0x1FF 重做。两种容量都应把最后一个字节 0x11 写到本页开头。C02 页尾 8 个字节按地址递增应为 `11 0A 0B 0C 0D 0E 0F 10`，C04 的 16 字节页为 11 后跟 02 至 10。C04 发往上半区时 8 位写地址为 A2，低 8 位字节地址仍是 FF。

在教学固件启动后的指定时刻停止虚拟 CPU，并切断模拟 EEPROM 的供电。单次推进 1–1000 ms，需要连接型号、单独的教学固件和新输出文件，不能同时手动置高 PC4 或注入 KEY1。整个会话到此结束。只保存已提交字节，下一次启动需显式导入。

```sh
"$H" --smartlock "$R" teaching.elf --eeprom c04 --eeprom-cut-ms 1 --eeprom-out cut.bin
python3 -B Scripts/check-smartlock-eeprom.py "$R" --helper "$H" --cut-only
```

- 「STOP 前」表示有尚未锁存的页缓冲。此时丢弃缓冲。
- 「写周期内」表示已经接收 STOP、尚未完成写入。整个待提交页的旧值保留。
- 「无待提交页」可能表示写入已完成，也可能根本没有写入。请核对写入次数和写保护拦截计数。

该规则专用于可重复的教学对照，无法预测实际断电时哪个字节损坏。命令行毫秒数从启动计；独立脚本另以暂停 CPU 的模拟 GPIO 输入，从 STOP 计时复测 4999、5000、5001 µs。

### 合成首次开机与清空

从 Source 运行 `python3 -B Scripts/check-smartlock-records.py "$H" "$R"`，可加 `--case c02` 或 `--case c04`。需要 Arm GNU Toolchain。三个临时 ELF 在独立进程中轮流启动。脚本自己生成测试镜像，不接收外部数据，不调用任何门锁执行机构。

[练习固件](../../Source/Tests/Fixtures/SmartLock/EEPROMRecord.c) 用两页各两个字节演示状态。C02 使用 020 和 028，C04 使用 120 和 130，均为十六进制教学地址。第一处 A5 5A 表示已初始化，第二处 42 BD 表示有示例记录，FF FF 表示空。每次只改一处并等待写周期完成，随后读回。显式清空先擦示例，再擦标志。检查其余字节与原镜像完全一致，包括预置的四处边界数据。

两种容量都做三次写保护对照，分别从空白状态尝试初始化、从已初始化状态尝试保存、从已有记录状态尝试清空。三次都要求写入计数为零，拦截一次，整片镜像与操作前完全一致。脚本随后解除模拟保护，继续正常启动流程。

USART1 单字节结果仅用于这三个探针。10 表示首次初始化，11 为保存示例，12 为已有示例，13 为清空完成，14 为写保护，15 为内容异常且保留原值，16 为已初始化但示例为空。掉电中止不应输出结果。此处 12 与语音模块命令无关。

### 合成双副本恢复

在 Source 运行 `python3 -B Scripts/check-smartlock-mirror.py "$H" "$R"`，可加 `--case c02` 或 `--case c04`。需要 Arm GNU Toolchain。脚本仅创建临时合成镜像，逐次启动三个[配套程序](../../Source/Tests/Fixtures/SmartLock/EEPROMMirror.c)，通过 PA8 / PC9 实际执行模拟页读写。与上面的开机标志实验相互独立。

每页只用开头 8 字节。C02 使用 0x040 与 0x048，C04 使用 0x140 与 0x150。首字节 D1 是标记，接下来 25 80 为固定键盘练习值，随后 07 或 08 为 MG200 练习编号，末四字节对应虚拟牌组 A 或 B。仅识别两份完整的固定样例，不解析其他内容。该实验只展示记录布局与掉电恢复，不能用于存放真实凭证或执行开锁操作。

| 操作与初态 | 预期 USART1 返回值（十六进制） | 写入 |
| --- | --- | --- |
| 两份空白，执行初始化 | 31 | 先写主副本，再写备份。第 7 ms 掉电时应只保留第一份，程序未返回 |
| 两份空白，只读或修复 | 30 | 不写 |
| 两份相同且可识别 | 32 | 不写 |
| 仅主副本或仅备份可识别，只读 | 33 或 34 | 不写 |
| 仅一份可识别，显式修复 | 35 或 36 | 从可识别的一份复制到另一页，写后读回 |
| 两份均损坏，或各自可识别但内容不同 | 37 或 38 | 保留两份，不猜测新旧 |
| 修复写入被保护拦截 | 39 | 不写 |

在[镜像编辑器](eeprom.html)展开「双副本恢复练习」。选择「新建掉电示例」，核对只读 0x33、修复 0x35。勾选上方的写保护预估，修复结果应变为 0x39。另建冲突示例，查看 0x38，再点「主副本」，把首字节 D1 改成 D0。此时只有备份 B 可识别，修复预估为 0x36。点击撤销应回到冲突状态。页面的示例只复现这两份记录，其他字节均为 FF。预估不执行修复。

脚本按容量各执行 9 次独立启动，检查输入不被改写、整片输出与预期一致，包括 C04 两份记录之间未使用的 8 字节。只允许显式初始化空白介质或显式修复单份异常。

### 离线编辑 EEPROM 副本

在浏览器打开[镜像编辑器](eeprom.html)，选择合成 .bin。容量决定页宽。每行是一页，行首和列号均为十六进制。选中单元格后可用方向键移动，也可输入地址并定位。输入两位十六进制数后点「写入副本」。下划线标出改动，支持撤销、重做和还原本页。点击「下载副本」保存，用 `--eeprom-in` 开始下一轮教学启动。此操作直接改动离线字节，不能用来检验模拟写周期或 WP。页面不会连接设备。

「双页记录练习」按 EEPROMRecord.c 分别预估三种操作。从已保存的示例镜像点击「定位记录」，把 42 改成 43。开机和保存均应预估 0x15，并保留异常内容。勾选「按写保护预估」后尝试清空的预估为 0x14，写入 0 次。撤销后，开机预估回到 0x12。勾选只改变预估，重新打开镜像时自动取消。单独的 EEPROMBoot.c 只看标志页，不能套用双页结果。

要核对下载的文件与固件操作，在 Source 下运行以下命令，使用 Python Playwright 和已安装的 Chromium。可加 `--case c02` 或 `--case c04`。此选项单独运行编辑器联测，默认的合成开机脚本仍无需 Playwright。

```sh
python3 -B Scripts/check-smartlock-records.py "$H" "$R" --editor --chromium /path/to/chromium
```

脚本把合成标志 A5 改为 A4，下载副本并检查每一字节，再用虚拟 CPU 依次执行开机、写保护下清空、正常清空。三次对照页面预估与实际返回值，最后把 CLI 输出重新打开。

练习时点「定位合成标志」，把 A5 5A 的任一字节改为 00，检查其他页面保持不变。只在空白副本上重做初始化练习，保留未编辑的镜像以便对照。

### EEPROM 单字节和跨页读写

选择「F401 固件 → 载入 EEPROM 自检」，再点「冷启动」。打开「详情」可看固件的页首、跨界读回值以及模型的读写计数。选择「EEPROM 场景」可切换下面的四组输入。载入自己的固件后默认关闭，需重新选择场景。

| 参数 | 接入内容 | 验证重点 |
|---|---|---|
| `c04` | U4 AT24C04A，512 B，每页 16 B | 地址 0x50 / 0x51，顺序读取从 0xFF 进入 0x100 |
| `c02` | 课程 AT24C02，256 B，每页 8 B | 仅响应 0x50，从 0xFF 回到 0x00 |
| `protected` | AT24C04A，WP 高 | 写入可收到 ACK，0x0F 和回绕到的 0x00 保持原值 |
| `protected-c02` | AT24C02，WP 高 | 写入可收到 ACK，0x0F 和回绕到的 0x08 保持原值 |
| `absent` | 设备断开 | 寻址无应答，不产生读写 |

[板卡元件表](Components.csv) 标注 U4 为 AT24C04A，课程驱动按 AT24C02 分页。[Atmel 数据手册](https://media.digikey.com/pdf/Data%20Sheets/Atmel%20PDFs/AT24C02A%2C04A%2C08A%2C16A.pdf) 给出两种器件的组织方式。模型假设地址脚接低。SCL 接 PA8，SDA 接 PC9，固件要把 PC9 设为开漏输出，释放后读 IDR。这里使用 GPIO 软件 I²C，和 PB6 / PB7 上的键盘分开。

[模型](../../Source/Sources/LabCore/Resources/XYDSmartEEPROM.cs) 在 STOP 时锁存页地址与脏字节，单次写超出页尾会绕回本页开头。写周期固定为 5 ms 虚拟时间，期间寻址返回 NACK。定时结束才提交，报告只数已完成的写入。写忙与地址不匹配分开计数。保护模式不提交也不进入写忙。默认每次冷启动从全 0xFF 的空白存储开始，结束后丢弃。命令行可显式导入和另存镜像，报告仍只统计次数和读取量。仅模拟下述确定性掉电规则。写寿命、部分位损坏、总线争用、时钟拉伸和真实上升沿仍未模拟。

用下文 H 和 R 的路径运行 [F401 探针](../../Source/Firmware/smartlock-eeprom.c) 或自有固件。

```bash
"$H" --smartlock "$R" --eeprom c04
"$H" --smartlock "$R" --eeprom protected
"$H" --smartlock "$R" --eeprom protected-c02
"$H" --smartlock "$R" project.axf project.hex --eeprom c02
```

观察自己的固件时，先确认写入次数，再检查读回来的是不是原值。只收到 ACK 无法证明写入成功。若计数全为零，检查是否进入存储任务、PC9 是否开漏、固件是否使用 PA8 / PC9。内置探针会刻意访问错误地址、轮询写忙，因此正常自检也会出现 NACK。

### 在 Renode 中读取触摸键盘

1. 在「F401 固件」中选「载入 I²C1 键盘自检」。默认按 1 至 9、星号、0、井号的顺序扫描。点击「冷启动」，在「详情」里核对 130 次完整读取和 12 次释放。
2. 在「触摸键盘场景」选择「7 和 9 同按」或「设备断开」，再次冷启动。双键只产生一次释放。探针先在 PA1 拉低时尝试寻址，再探测错误地址，所以正常场景也有两次 NACK。断开时第三次寻址仍无应答，固件返回 0xAF。
3. 打开自己的固件后模型默认关闭，可再选场景。完整读取为 0 仅说明没有完成状态读取。检查固件是否已运行到键盘任务、是否使用硬件 I²C1，以及轮询间隔是否足够短。

[教学模型](../../Source/Sources/LabCore/Resources/XYDKeypad.cs) 仅挂在独立 F401 会话的 0x40005400。支持轮询式指针写入、重复起始、读取 0xAA / 0xAB 和 STOP。读取时锁存两个字节，按低、高顺序返回。首次读状态时开始一次演示，每个按键占 10 ms 虚拟时间，前 5 ms 按下，后 5 ms 释放。PA1 拉低会清除指针并复位序列。该模型不检查 RCC 门控和引脚复用，不模拟开漏电平、GPIO 软件 I²C、DMA、中断、配置写入和实物去抖。

使用下文 H、R 路径运行 `"$H" --smartlock "$R" --keypad sweep`，将 `sweep` 替换成 `combo`、`absent` 或 `lesson` 可切换场景。运行 `"$H" --smartlock "$R" project.axf --keypad sweep` 可观察自有固件。详见[验收记录](ACCEPTANCE.md)。

#### 长按与复位自检

在 Source 目录运行 `"$H" --smartlock "$R" --keypad lesson`。内置探针的采样窗口为 900 ms。模型从首次状态读取开始按住 2 共 520 ms，之后依次输入 5、*、5、8、0、# 和 7+9。各短按和松开均为 20 ms。固件按 SysTick 中断每毫秒读取一次，只在松开后接受新输入，检查退格后得到合成示例 2580，拒绝双键，再拉低并释放 XRES，确认重新读到第一个键。该固定序列只用于自检，不会接收页面输入。

预期结果为 0x3117，顺序校验 0x20427B2F，8 次释放。820 次按时读取加复位后的单次读取共 821 次，NACK 3 次、XRES 拉低 2 次。前三种场景继续用 160 ms 窗口。面板选择同一场景时也会使用较长窗口，Mac 尚待实测。

### 离线触摸键盘实验

在[三维查看器](../../Source/Sources/LabCore/Resources/BoardViewerSmartLock.html)点击「键盘练习」切到正面。依次在板上点 2、5、8、0、#，查看示例结果。* 退格。仅在松开时记入一次，按住至少 500 ms 的操作会再读取同一状态，用来验证长按不重复追加。拖动、缩放、搜索元件或取消触摸不计入。切到「复位中」或「断开」观察 NACK 和输入清空，再选正常继续。关闭练习会清空本次输入。只用示例码，状态留在当前页面，不发送至固件。500 ms 是练习设定，未测量实物。

下载 [SmartLock-Keypad.html](../../Source/Sources/LabCore/Resources/SmartLock-Keypad.html) 后在浏览器打开。主线源码也在「F401 固件」菜单中提供离线入口。页面不启动 Renode，不会向正在运行的固件发送按键。请仅使用示例码，CSV 内的状态值可以还原按键。

1. 点按 2、5、8、0、#，验证练习码。* 退格。长按时反复读取不会追加数字。
2. 勾选锁定，依次按 7 和 9。两键分别对应 TK12 / CS0 和 TK11 / CS11，合并状态 0x0801，低字节 01、高字节 08。全部松开后应归零。
3. 切换到设备断开、保持复位或错误地址，观察 NACK。故障清空练习输入，重连后先松开再输入。导出最近 200 次读取。S、Sr、P 表示起始、重复起始和停止，A、N 表示应答和非应答。

依据 V2.3 图纸第 4 页与板卡元件表，U13 为 CY8CMBR3116，PB6 / PB7 接 SCL / SDA，PA1 接 XRES。模型采用 [数据手册](https://www.infineon.com/assets/row/public/documents/30/49/infineon-cy8cmbr3002-cy8cmbr3102-cy8cmbr3106s-cy8cmbr3108-cy8cmbr3110-cy8cmbr3116-datasheet-en.pdf) 的默认 7 位地址 0x37 和 [寄存器手册](https://www.infineon.com/assets/row/public/documents/30/57/infineon-cy8cmbr3xxx-capsense-express-controllers-registers-trm-additionaltechnicalinformation-en.pdf) 的 BUTTON_STAT。假设 12 路均已启用，复位时简化为无应答。实板地址、启用掩码、去抖和采样延迟待核。页面事务是模型示意，不能作为实测波形。

从仓库根目录执行 `node Source/Model/check_smartlock_keypad.mjs`。Node 24 已通过 4096 种通道掩码、按下和取消、重复读取、故障恢复、示例码与 CSV 检查。该脚本使用模拟 DOM，浏览器渲染与 Mac 菜单需在桌面会话中另测。

### 命令行复现

将以下路径替换为本机应用和固件路径。省略固件参数运行探针。第二份固件可选，提供时会先逐字节比较 Flash 镜像。导出文件必须使用新文件名。

```bash
H="/path/to/STM32F407 Studio.app/Contents/Helpers/stm32-lab-check"
R="/path/to/Renode.app"
"$H" --smartlock "$R"
SMARTLOCK_CAPTURE=start.csv "$H" --smartlock "$R" project.axf project.hex
SMARTLOCK_CAPTURE=manual.stm32cap "$H" --smartlock "$R" project.axf --pc4-high
```

当前 SysTick 按固定 84 MHz 运行，详情中的 HCLK 根据 RCC 寄存器和 25 MHz HSE 推算。变频与休眠时序尚未验证。指纹、读卡与键盘只实现上述协议子集。尚未接入锁体。运行用户固件时，退出码 0 仅说明采样完成且采样点未检测到指定故障异常。

## 图纸与实物的差异

| 项目 | 证据与处理 |
|---|---|
| 版本 | 原理图 XYD_SmartLock_V2.pdf 第 1–6 页为 V2.3（2024-01-22）。DSC04424 背面印字 V2.51，外观和电气映射分别保留。 |
| 串口 | 第 5 页 J2 列出 USART1、CP2102、BT/WIFI 和 USART2，S2 列出 USART6、ZY002 与 CP2102。照片 S2、S3、S4 的触点通断仍须量测。PC6/PC7 是 MCU 侧 TX6/RX6，不保证指纹始终接通。 |
| 指纹与屏幕 | MG200、ST7789VW 来自建模需求。第 4 页使用 ZY002 网络名，第 3 页为 24 针 TFT 排线，均不能凭照片证明实装控制器型号。 |
| 执行器 | J3 空置，建模到 L9110S 与 OA/OB。未虚构电机、锁舌及行程。J6 与录音下载口关系未确认。 |
| 存储 | U4 按第 4 页标 AT24C04A，U10 容量和具体型号未知。可选的 W25Q 模型仅供仿真。 |

## 尺寸核查

以 DSC04421 正面为主，DSC04420、22、23 辅助核对方向和位号。正面左上角为原点，向右、向下为正，Z 向外。中间 U1 本体约 118 像素，以规格中 10 mm 估算约 11.8 px/mm，板框约 1710 × 1120 像素。名义板框 145 × 95 mm，宽高比约 1.53。照片有透视和元件高度差，不能推导制造公差。无带尺侧视图，板厚 1.6 mm 和元件高度均为估值。

| 对象 | 估算值（mm） | 核验方法 |
|---|---|---|
| 安装孔 | 直径 3.04，中心 (3.6,43.4)、(4.6,90.6)、(140.6,4.5)、(140.6,90.6) | 正反面镜像对应，左上角为天线区 |
| LCD 模组 | 26.4 × 29.9 × 3.1 | 下沿排线穿槽至背面 P1 |
| 指纹头 | 直径 21.2，高 6.3 | 下边缘接近板框，背面线束走向简化 |
| 扬声器 | 直径 22.8，高 9 | 孔位为表面细节，未复原内部振膜 |
| U1 | 本体 10 × 10，脚距 0.5 | 每边 16 脚，方向按正面左下圆点推断，须核对实物 Pin 1 |

[元件表](Components.csv) 的尺寸是标称包络，含线束的完整几何包络见 [JSON](SmartLock.json) 的 boundsMeters。部分阻容、背面焊点及外观走线作了简化，只能用于观察。未取得 Gerber、BOM、机械图或各芯片完整数据手册。本模型不用于生产制板。

## 资产和接口

- [总装](SmartLock.glb) 使用米为单位，原点位于板面中心。模型坐标为 ((x−72.5)/1000, (47.5−y)/1000, z/1000)。
- [独立资产](SmartLock-parts.zip) 含 120 个 GLB，共用总装坐标，U1 含 64 根独立引脚。单独打开时可使用查看器的居中功能。
- [引脚表](MCU-pins.csv) 按第 1 页编号。短横线表示未标明目标网络。元件表中前缀 U1. 表示引脚。
- 每次点选发出 smartlock-select 自定义事件，detail 提供 id、type、endpoint。仿真绑定的 connected 均为 false。该事件只表示选择，不驱动 GPIO。F401 暂未注册为固件目标。
- [正面](front.png) · [背面](back.png) · [斜视](three.png) · [等轴](iso.png) · [侧面](side.png)

## 复现

在 Source 目录运行。生成器使用 Python 3、NumPy、Pillow 和 macOS 的 STHeiti、Arial 字体。测试另需 Node.js 18 或更高版本。对照图脚本的两个 JPG 入参均为原始实拍图，不打包原图。

```sh
python3 Model/build_smartlock.py
python3 Model/export_smartlock_parts.py
python3 Model/check_smartlock.py
swift Model/compare_smartlock.swift ~/Desktop/DSC04421.JPG ~/Desktop/DSC04424.JPG ../docs/smartlock
STUDIO_SWIFT_TESTING_ONLY=1 swift test -c release -debug-info-format none --scratch-path .build/regression
```

从仓库根目录运行离线自检，传入 Source/Firmware/board-fixture.elf，保证辅助工具能找到 Modules 文件夹。详细结果见 [验收记录](ACCEPTANCE.md)。

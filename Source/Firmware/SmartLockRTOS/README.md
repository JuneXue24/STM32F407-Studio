# F401 语音反馈与 FreeRTOS 教学实验

这个独立示例用 FreeRTOS 调度三个静态任务。它只对接 SmartLockF401.repl 的模拟 PC4、PC5、USART1 和时钟，不含课程工程或门禁逻辑。不向实物下载。

## 构建与运行

从 Source 目录执行。使用与 F407 示例一致的 [FreeRTOS-Kernel V11.1.0](https://github.com/FreeRTOS/FreeRTOS-Kernel/tree/dbf70559b27d39c1fdb68dfb9a32140b6a6777a0) 源码和 [MIT 许可](../FreeRTOS/LICENSE-FreeRTOS.txt)。编译需要 arm-none-eabi-gcc 和配套 binutils。复用已有内核时可跳过克隆并设置 K。内核源码、生成的 ELF 和 HEX 留在工作树之外。

```sh
K="$(mktemp -d)/kernel"
git clone --branch V11.1.0 --depth 1 https://github.com/FreeRTOS/FreeRTOS-Kernel.git "$K"
test "$(git -C "$K" rev-parse HEAD)" = dbf70559b27d39c1fdb68dfb9a32140b6a6777a0
H="$PWD/.build/debug/stm32-lab-check"
R=/path/to/renode
python3 Scripts/check-smartlock-rtos.py "$H" "$R" "$K"
```

脚本在临时目录编译，比较同一次生成的 ELF 和 HEX，再分别冷启动六种场景。可在末尾加 `--case normal` 单跑。若要在窗口载入同一示例，可自行保留输出，第二个参数为尚不存在的目录。

```sh
out="$(mktemp -d)/voice"
bash Firmware/SmartLockRTOS/build.sh "$K" "$out"
"$H" --smartlock "$R" "$out/teaching.elf" "$out/teaching.hex" --voice normal --observe-tasks
```

如需只打印六组调度器和函数入口摘要，使用同一对文件运行 [启动对照](../../../docs/smartlock/README.md#本地启动对照)。默认推进至 1000 ms 后才手动置高 PC4，该时刻已经超过此程序的等待窗口。

```sh
python3 Scripts/compare-smartlock-startup.py "$H" "$R" "$out/teaching.elf" "$out/teaching.hex" --scheduler > "$out/entries.tsv"
```

从[离线时间轴](../../../docs/smartlock/schedule.html)打开该目录中的 entries.tsv。比较 normal 和 stuck 的 Task1 / Task2，再核对 manual 的两个 PC4 采样。仅在新建的示例目录保存表格，避免覆盖已有输出。

## 预期行为

使用 Cortex-M4 整数模式和 GCC ARM_CM3 端口。HSE 25 MHz 经 PLL 得 84 MHz，与此平台固定的 SysTick 输入一致。5 kHz 的内核节拍提供 200 µs 分辨率。PC5 以 75 个节拍起始，再按位延迟 2 或 6 个节拍。等待期间调用 vTaskDelay，空闲任务执行 WFI。

Start_TaskFunction 上电采样 PC4 的空闲电平后发送 0x12。若 10 ms 内未见电平改变则记录 NoBusy。见忙后最多再等 100 ms，未恢复则记录 Timeout。只有重新空闲时才创建两个后续任务。高优先级 Task1 先运行，发送任务通知。Task2 收取通知后输出名称。以下是该教学策略的预期行为。

| 场景 | 串口行顺序 | CPU 入口检查 |
|---|---|---|
| normal、inverted | Start、Busy、Idle、Task1、Task2 | 两个任务入口均在模拟播放结束后 |
| stuck | Start、Busy、Timeout | 两个后续入口均未命中 |
| off、manual、silent | Start、NoBusy | 两个后续入口均未命中 |

脚本检查 vTaskStartScheduler、xPortStartScheduler 与启动任务的首次到达顺序（允许模拟时钟同刻），以及 PC5 独立解码、模型事件及时间、PC4 最终电平、时钟和异常号。内核把 PendSV 与 SysTick 优先级设置为 0xFF 时，仿真器会提示掩码为 0xF0。检查仅容许这两类已知优先级提示。仿真结果不证明原板的忙闲极性、原课程任务策略或实际音频输出。

## 同时挂接其他模型

```sh
python3 Scripts/check-smartlock-rtos.py "$H" "$R" "$K" --case normal --with-peripherals
# 依次复测 off、manual、normal、inverted、stuck、silent
python3 Scripts/check-smartlock-rtos.py "$H" "$R" "$K" --with-peripherals
```

在相同的语音实验上另挂 W25Q64、AT24C04A、键盘逐键、MG200 正常与 MFRC522 虚拟卡。教学固件没有这些驱动。脚本要求它们的传输、请求及写入计数保持零，USART2 与 USART6 不发送数据，同时执行原有语音与任务检查。启动时自动启用 --observe-io，检查 TIM3 CH1 与 TIM2 CH2 的末态和内部输出活动。两路均应为零边沿、高电平时间为零。两路使能位、PSC 和 CCR 应为零，ARR 分别保持 16 位和 32 位复位值。任何报告缺项或重复均会导致该项检查失败。

这些数据用来检查挂接模型时任务启动有没有变化。内部输出没有翻转仍不能排除中途改写寄存器的可能，多个驱动同时传输仍未验证。

## 独立任务切入跟踪

在 Source 目录使用上文的 K、R。只接受专用教学源码和内核路径。输出文件必须尚不存在，不含 TCB 指针、栈内容或串口原文。

```sh
python3 -B Scripts/check-smartlock-schedule.py "$R" "$K" --csv schedule.csv
```

打开[离线时间轴](../../../docs/smartlock/schedule.html)，选择「导入跟踪或入口表」，定位 First 后点「下一条」观察同一节拍内的切换。切换到持续忙场景再找 First，确认显示未记录。

省略 `--csv` 仅检查并打印摘要。可指定 `--case normal`、`inverted`、`silent` 或 `stuck`。脚本用 `build.sh "$K" "$out" --trace` 复用已有的 [StudioTrace](../FreeRTOS/StudioTrace.c)。普通构建不启用此钩子，仍用前述六组入口对照验时。带跟踪的构建会改变地址、RAM 占用和执行开销，不用于复现原课程的具体时刻。

- 148 ms 窗口内每推进 4 ms 暂停一次，按本次 ELF 符号读取 784 字节 FRT1 区。每次最多保留最近 32 条，检查写入标志、累计计数及相邻快照重叠内容。遗漏、饱和、写入中或顺序冲突均报错，禁止用推测补齐。5 kHz 下同一节拍可能出现多次切入，按序号保序。
- CSV 记录场景、切入序号、节拍、任务名和切入优先级。Start、First、Second、IDLE 的优先级分别为 3、2、1、0。First、Second 分别对应函数 Task1 和 Task2。在正常或反相仿真中另检查发送与接收各一次任务通知。无应答或持续忙时，两项都不能出现。
- 摘要的三个栈数依次来自 Start、First、Second 在各自检查点执行的 uxTaskGetStackHighWaterMark，单位是 32 位字。它们表示截至检查点的最小剩余量，未运行任务用 0 占位。不能据此推断整个执行期间都不会溢出。任务切换记录也不能单独解释所有阻塞原因。

## 队列与同步实验

独立的 `--sync` 构建使用同一时钟和内核。它在 SRAM 中创建两个静态任务、一个单字节队列、一个互斥量、一个二值信号量和一个事件组。仅传递合成值 42，不发送语音命令。从 Source 目录运行下列命令，H、R、K 见上文。

```sh
python3 -B Scripts/check-smartlock-sync.py "$H" "$R" "$K" --csv sync.csv
```

脚本编译 [sync.c](sync.c)，用 CLI 比较同次生成的 ELF 和 HEX 并运行 F401，检查固件发出的 11 个观察点，全部匹配后才写新文件。可省略 CSV。在[离线时间轴](../../../docs/smartlock/schedule.html)选择「导入跟踪或入口表」，页面会自动识别七列格式。点击第 4 和第 6 行，比较生产者持锁和解锁后的优先级。要练习诊断，点击「同步示例」再「定位首个偏差」，示例第 4 行故意保留了原优先级。示例是手工构造的，脚本只导出通过核对的记录。

| 顺序 | 操作与观察 |
|---|---|
| 1–3 | Consume 的优先级为 3，等待空队列。优先级为 1 的 Produce 持有互斥量并发送 42，Consume 收到该字节。 |
| 4–6 | Consume 等待互斥量，Produce 的优先级升到 3。Produce 延迟两个节拍后释放。Consume 取得并归还互斥量，Produce 后续观察到优先级恢复为 1。 |
| 7–8 | Consume 收到事件组的 0x04 位并按等待参数清除，Produce 读回 0。 |
| 9–10 | Consume 获取一个二值信号量后再次等待空队列。Produce 验证信号量计数与队列深度均为 0，然后挂起自身。 |
| 11 | Consume 等待五个节拍后超时，观察到 Produce 已挂起。 |

记录字段依次为序号、5 kHz 节拍、当前任务、当前优先级、对端任务状态、事件名和该事件对应的值。对端状态来自 eTaskGetState。阻塞对象由本实验固定的操作顺序识别，不能用这些数据推断任意其他固件的阻塞原因。任务在观察点进入短临界区写入 USART1，记录开销会影响执行时间。

## 启动异常对照

在 Source 目录沿用上面的三个路径，运行四次隔离冷启动。

```sh
python3 Scripts/check-smartlock-rtos.py "$H" "$R" "$K" --diagnostics
```

四组都选正常语音反馈。脚本只在临时目录创建教学固件，逐一比较同构建 ELF 和 HEX，采样至模拟时间 1000 ms。先看调度器和移植层，再看 Start，最后核对 PC5 和串口。

| 对照 | 两个调度入口 | SysTick LOAD | Start 入口 | 其他证据 |
| --- | --- | --- | --- | --- |
| normal | 均到达 | 16799 | 到达 | 语音应答后运行 Task1 和 Task2 |
| hold | 均未命中 | 0 | 未命中 | 创建任务后停在调度前，串口输出 BeforeScheduler |
| suspended | 均到达 | 16799 | 未命中 | 调用调度器前挂起 Start，串口输出 StartSuspended |
| partial | 均到达 | 16799 | 无符号 | 从 normal 的 ELF 副本只去掉 Start_TaskFunction 符号，Flash 字节不变，串口和后续任务仍与 normal 一致 |

单独构建前两种异常时在 build.sh 末尾加 `--hold` 或 `--suspended`。这些受控原因仅适用于本实验。其他程序出现相似入口记录时，应先检查符号和观测时窗，不能由未命中认定任务被挂起，也不能由调度器函数被调用认定调度成功。

## 任务栈观察

在 Source 下使用前面的 H、R、K，另选不存在的文件名。

```sh
python3 -B Scripts/check-smartlock-sync.py "$H" "$R" "$K" --stack --csv stack.csv
```

脚本用 `--stack` 构建[独立探针](stack.c)。任务 Frames 获得 384 个 32 位字。进入三层固定调用，每层使用并校验 24 字的局部数组。记录深度依次为 0、1、2、3、2、1、0。程序读取任务 PSP，计算它距离栈存储区低地址端的字数，并调用 uxTaskGetStackHighWaterMark 取得截至此处的最小剩余字数。USART1 只输出 8 字节格式头和 7 条各 6 字节的合成记录。该例没有制造实际栈溢出。

打开[任务切换时间轴](../../../docs/smartlock/schedule.html)，导入六列 stack.csv。比较第 1 和第 7 条，两次均在最外层，当前指针距离恢复，而最小剩余量保留历史低点。切换单位可查看字节数。第 4 条相对第 1 条的变化可能超过三个局部数组所占空间，函数调用还需保存寄存器。采样函数和内核检查本身也有开销。此记录不能代表 MSP 使用量或生产程序的安全余量。

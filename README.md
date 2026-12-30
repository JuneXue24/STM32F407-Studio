<p align="center">
  <img src="Source/Assets/AppIcon.png" alt="STM32F407 Studio 应用图标" width="96">
</p>

# STM32F407 Studio

**主线源码 [v1.1.0 · Build 188](docs/releases/v1.1.0.md)** · [更新日志](CHANGELOG.md) · [中文手册](使用说明.md) · [教学实验](docs/teaching/README.md) · [源码构建](#build)

Mac 开发分支 [v1.1.1 · Build 208](docs/releases/v1.1.1.md) 可在「F401 存储 → 首次开机练习」对照两次启动的介质状态和总线计数。源码未编译、未测试。

Build 207 新增启动历史对照、合成输入时间轴编辑和教学跟踪目录预览（源码待验），内置任务切入、同步和栈余量示例。可在「仿真 → F401 分步练习进度…」查看四个模块的完成情况、复习两次采样、对照四种语音反馈和另存统计摘要。

Build 189 提供 [SmartLock 复用时间轴](docs/smartlock/startup.html)。下载该 HTML 并在浏览器打开，选择「复用时间轴」即可查看示例或导入单次启动 CSV。

**在 Mac 上运行 STM32F407 固件，把 C 代码、引脚变化、总线通信和内存结果放在一起检查。**

STM32F407 Studio 是基于 [Renode](https://github.com/renode/renode) 的原生 macOS 仿真工作台。它以信盈达 **XYD-DEVB-STM32F407-V3.2.1** 教学板为原型，面向嵌入式课程、外设驱动开发与固件排错。应用内置 26 个实验，也支持直接载入自己编译的 Keil AXF 或 ARM ELF。主工作台各窗口共享固件、接线和仿真时间。多板实验在主工作台停止后单独运行。

**Mac 下载**　[已发布的 v1.0.0 · Build 187](https://github.com/JuneXue24/STM32F407-Studio/releases/tag/v1.0.0) 适用于 Apple Silicon、macOS 27.0 及以上，采用 Ad-Hoc 临时签名，未公证。该包不含本次 SmartLock 更新。使用新功能请从 main 构建，或下载源码后直接打开离线查看器。

## 新增 XYD SmartLock 与 F401 实验

![XYD SmartLock 的正面、立体和背面视图](docs/smartlock/three.png)

| 想做什么 | 从哪里开始 |
| --- | --- |
| 查看板卡和网络 | 下载并打开[离线三维查看器](Source/Sources/LabCore/Resources/BoardViewerSmartLock.html)，搜索 PC6、U1.37 或 MFRC522。离线查看无需 Renode |
| 跑一次语音实验 | 在 Studio 选择「XYD SmartLock V2.3 → F401 固件 → 载入 NV400F 语音自检」，选择反馈条件并点「冷启动」。在「详情」核对 PC5 命令和 PC4 忙闲电平 |
| 调试自己的固件 | 打开 F401 AXF、ELF 或 Intel HEX，勾选只读观测，比较定时器末态与全程输出，查看 USART2 发送量。带符号的镜像还可观测任务入口 |
| 运行外设自检 | 查看 LCD、指纹、读卡、触摸键盘、EEPROM 和 SPI NOR 的[场景说明](docs/smartlock/README.md)与[验收记录](docs/smartlock/ACCEPTANCE.md) |

F401 每次冷启动使用独立的 Renode 会话。语音仿真只返回忙闲信号，指纹和卡片使用合成数据。Linux 可运行[命令行检查](Source/README.md#linux-命令行与-smartlock)。实板时序、外接执行器和无线选路仍待核对。

## FreeRTOS 与多板实验

FreeRTOS 窗口内置三套教学固件。载入后先推进 25 ms，再暂停查看状态。

| 实验 | 操作 | 可观察的结果 |
| --- | --- | --- |
| [抢占与中断](docs/releases/v0.31.3.md) | K1 递归、K2 切换负载、K3 和 K4 联合实验 | 栈水位、任务与中断时间占比、FromISR 唤醒到任务恢复的时间戳 |
| [同步与通知](docs/releases/v0.30.5.md) | K1 争锁，依次按 K3、K4 | 优先级继承、信号量计数、事件组返回值与退出清位、索引通知 |
| [诊断与恢复](docs/releases/v0.31.0.md) | K3 建立或解除等待环，K4 交错分配与回收 | 等待链、历史快照、[heap_4 分配失败原因](docs/releases/v0.31.1.md) |

在「实验工程」中可运行 F103 最小系统、双 MCU 串口联调、六类工业故障与 IndustrialEdge-F407-Pro 机架。综合实验使用 Studio 示例固件。详见[多板实验记录](docs/releases/v0.22.0.md)。

导入单核 AXF 或 ELF 后，先[检查固件](使用说明.md#rtos-check)，再从「视图 → FreeRTOS 任务调度」查看任务、等待关系和切换时间轴。没有安装 Renode 时，可在「视图 → FreeRTOS 诊断历史 → 内置示例」离线查看[八次暂停记录](使用说明.md#rtos-sample)。

使用 Keil 标准外设库时，可按[串口 DMA 排错说明](使用说明.md#spl-dma)核对通道、优先级和 USART 寄存器访问宽度。

![随软件提供的 XYD 开发板模型，依次为正面、立体和背面](docs/board-views.png)

*图为 [三维查看器](Source/Sources/LabCore/Resources/BoardViewer.html) 中的板卡模型。完整包内可离线旋转、缩放和查看元件。[查看原理图](Source/Sources/LabCore/Resources/Schematic.png)*

[安装与入门](#start) · [FreeRTOS](#rtos) · [实验导航](#experiments) · [板卡与接线](#board) · [虚拟仪器](#instruments) · [串口与 DMA](#dma) · [源码调试](#debug) · [工程与数据](#projects) · [排错](#faq) · [构建](#build)

<a id="start"></a>

## 安装与入门

> **串口 DMA 排错**　发送卡住时，先看[发送检查](使用说明.md#tx-check)和[发送历史](使用说明.md#tx-history)。接收结果与内存不一致时，从 IDLE 帧打开[单帧事件](使用说明.md#idle-timeline)和[字节去向](使用说明.md#idle-writes)。也可以用[双串口实验](使用说明.md#idle-rates)对比不同波特率下的接收时间。

| 使用方式 | 所需环境 |
| --- | --- |
| 运行应用 | Apple Silicon Mac，macOS 27.0 或更高版本。应用使用本地签名 |
| 执行固件 | 另装 [Renode 1.17.1 · macOS ARM64](https://github.com/renode/renode/releases/tag/v1.17.1)，将 Renode.app 放入「应用程序」 |
| 只看板卡 | 用浏览器打开解压后的 `studio/BoardModel/BoardViewer.html`。查看器自带模型，无需启动 Renode |
| 自行构建 | Xcode 27 或更高版本、macOS 27 SDK 和 Python 3 |

1. 在 [Releases](https://github.com/JuneXue24/STM32F407-Studio/releases) 下载同一版本的 **Mac.zip** 和 **Mac.sha256**，放在同一目录。GitHub 自动生成的 Source code 压缩包不含本版编译好的应用。
2. 在下载目录运行下方命令，确认输出为 `OK`，再解压并打开 `studio/STM32F407 Studio.app`。
3. 若顶部显示「选择 Renode…」，点它并选择已安装的 `Renode.app`。也可以在「设置」中更换路径。

```sh
shasum -a 256 -c STM32F407-Studio-1.0.0-Mac.sha256
```

### 第一次运行，先验证按键和串口

在主窗口选择「文件 → 示例实验 → GPIO · LED 与按键」，点击「运行」。按 **⌘1** 打开开发板，点击 K1，观察 LED1 翻转。再次点击应恢复原状态。这个实验用 PA0 触发中断，在处理函数中翻转 PC4，LED1 为低电平点亮。

展开「底部双串口」，在 USART1 发送文本 `A`，选择「无换行」。[示例固件](Source/Firmware/board-fixture.S) 会原样回显 `A`。按 **⌘4** 可放大串口区。准备换实验时先点「停止」。

### 排查 DMA 为什么没有发出数据

选择「文件 → 示例实验 → DMA · K1 排查串口发送」。载入固件后推进 2 ms。USART1 的 NDTR 保持 4，USART2 已经发出 BBBB。切到 USART1 的「发送检查」，依次按三次 K1。第一轮输出 DMAT，第二轮故意配置错误，第三轮输出 OK。打开「发送历史」，比较三次启动时的通道、首字节等待和写入内容。[查看实验步骤](使用说明.md#tx-gate)

### 为什么帧预览和 SRAM 不一样

在[连续回绕实验](使用说明.md#dma-overflow)中，USART1 收到 2048 B。IDLE 帧保存最先收到的 256 B，16 B 循环缓冲区内留下最后 16 B，事件窗口只保留最近 256 条事件。打开「字节去向」查看帧内覆盖次数和最后一轮的偏移范围。

### 用三帧数据检查 IDLE 和 CRC

选择「视图 → 串口 DMA 与 IDLE → 打开循环接收实验」。载入固件并推进 2 ms，保持 USART1，在「接收缓冲区」选择「Modbus RTU」。依次使用「填入示例」，每次点击「发送并推进」，等推进完成再发下一帧。前两帧各推进 10 ms，255 字节示例自动改为 30 ms。

| 按顺序发送 | 预期结果 | 说明 |
| --- | --- | --- |
| 8 字节 · Modbus RTU | CRC 正确，NDTR = 8 | 16 B 缓冲区只写到一半，固件已经读到 IDLE |
| 8 字节 · CRC 错误 | 收到 `0x0AC4`，计算值为 `0x0BC4`，NDTR = 16 | 这次写满后 DMA 循环重装，错误示例只改动最后一个字节 |
| 255 字节 · 读寄存器响应 | CRC 正确，校验值为 `0x8AA4`，NDTR = 1 | SRAM 已多次回绕，右侧帧记录仍保留 255 个字节的接收顺序 |

选择「CRC 错误 → 导出帧 CSV…」，文件应只有一条数据，保留原帧号 2。切回「全部帧」可复制 HEX。**IDLE** 表示接收线空闲，**DMA TC** 表示一轮搬运完成。CRC 只检查所记录的字节，不能确认 Modbus RTU 的帧间静默时间。[分帧规则与 CSV 字段](使用说明.md#idle-export)

<a id="rtos"></a>

## FreeRTOS 任务调度与诊断

从「文件 → 示例实验 → FreeRTOS · 任务抢占与延时」开始。载入固件，推进 25 ms，在「切换时间轴」中找到 Logger → Sensor → Logger。按 K1 唤醒 Beacon，再看「任务管理器」和「任务栈」如何变化。

| 你想确认什么 | 查看位置 |
| --- | --- |
| 普通 AXF 能读出哪些数据 | [固件检查](使用说明.md#rtos-check)列出符号与调试类型。缺少任务目录时，可[按地址查看](使用说明.md#rtos-address) |
| 哪两个任务在同一 Tick 内切换 | 在[切换追踪](使用说明.md#rtos-watch)开始记录，推进 25 ms，选择一条事件查看前后 TCB、PC 和时间。保留最近 128 条地址变化 |
| 按键操作后哪些任务更活跃 | 连续使用同一档[定时采样](使用说明.md#rtos-windows)对照样本占比。已接入运行计数的固件可用[区间统计](使用说明.md#rtos-cpu) |
| 队列为什么一直满、哪个任务在等锁 | 查看[消息队列](使用说明.md#rtos-queues)和[同步与通知](使用说明.md#rtos-sync)，核对等待者、持有者和优先级继承 |
| 堆还有空间，为什么分配失败 | 在[任务诊断](使用说明.md#rtos-diagnosis)核对最大连续空闲块，按[条件暂停](使用说明.md#rtos-scan)，保存[历史对照](使用说明.md#rtos-history)并[离线回看](使用说明.md#rtos-replay) |

普通固件需要保留 `pxCurrentTCB`。可用[随包 AXF](Source/Firmware/PlainRTOS/plain.axf)体验无需修改内核的追踪。开启追踪会降低仿真速度。采样可能漏掉短任务。任务名称、栈、队列与精确度更高的内核统计取决于[固件提供的信息](使用说明.md#rtos-auto)。

<a id="experiments"></a>

## 实验导航

「文件 → 示例实验」会新建带固件、接线和探针预设的独立工程。不同实验可以复用同一份固件。下表按要解决的问题列出入口，完整步骤见[使用手册](使用说明.md)。

| 想验证什么 | 选择哪个实验 | 从哪里看结果 |
| --- | --- | --- |
| 任务为什么一直在等待 | [FreeRTOS · 反转、死锁与堆](使用说明.md#rtos-diagnosis) | 对比两种锁的等待时间，检查循环依赖和堆块合并 |
| 低优先级任务为何临时升到 4 | [FreeRTOS · 同步与优先级继承](使用说明.md#rtos-sync) | 按 K1 让 High 等待 Low 持有的锁，按 K2 观察释放与优先级恢复 |
| 哪个任务抢占了 CPU | [FreeRTOS · 任务抢占与延时](使用说明.md#freertos) | 推进 25 ms，观察抢占，按 K1 查看 [Beacon 的挂起、恢复与阻塞](使用说明.md#rtos-tasks) |
| 按键或传感器是否触发了中断 | GPIO · LED 与按键、EXTI · 传感器与编码器、NVIC · 嵌套中断 | 板卡状态、EXTI 挂起位和中断进入、抢占、返回记录 |
| 占空比和脉宽如何影响输出 | PWM · 双 RGB 与舵机、超声波测距 | 两盏 RGB 的极性、PB10 脉宽、TRIG/ECHO 时间差 |
| 两次采样分别写到哪里 | 光敏与 MQ-2（ADC1 扫描）、ADC1 + DMA2 · 双通道采集、ADC1 + DMA2 · Stream4 | 改变 PC0、PC1 输入，对照 USART1、SRAM 和 DMA 完成次数 |
| 写入发送缓冲后一直没有输出 | [DMA · K1 排查串口发送](使用说明.md#tx-gate) | 发送检查中的 DMAT、EN、NDTR 和 DR 写入记录 |
| 同样的 20 B 为什么需要不同接收时间 | 双串口 · 9600 与 115200 对照 | 分频、字符格式、发送前估算和接收完成时间 |
| 一帧是否一定填满缓冲区 | USART · 双串口、双串口 · DMA 循环接收与 IDLE、DMA · 发送、双缓冲与内存复制 | 两个终端、NDTR、M0/M1、HT/TC 与 IDLE 时间轴 |
| 一行 C 改了哪些数据 | C 固件 · 单步与断点 | [示例源码](Source/Firmware/debug-demo.c)、Thumb 指令、数组和 RAM 差异 |
| 为什么 EEPROM 没有应答 | I²C · EEPROM、AT24C02 · 应答与随机读、存储器 · 两种写保护对照 | 地址、重复起始、第九个时钟的应答方、写忙和 WP |
| 数据在哪一页被覆盖 | W25Q64 · 整页读写与回绕、跨页连续读写、30,000 B 写入与 RAM 读回 | 页矩阵、写入历史、Flash／RAM／USART1 首个差异 |
| 擦除和写保护是否生效 | W25Q64 · 软件 SPI 与扇区擦除、写忙与写保护、SPI · 屏幕、总线与存储 | 片选区间、BUSY、保护范围、事务记录与当前镜像 |

### 实例，定位 W25Q64 跨页写入错误

「视图 → W25Q64 页面与 SPI 事务」可对照 MOSI、MISO、页编程前后内容和实际镜像。以「整页读写与回绕」为例，从 `0x0001FE` 发一条页编程指令，连续写入 `AA BB CC DD`。页尾只能容纳两个字节，后两个会回绕至 `0x000100` 和 `0x000101`。要让它们落在下一页，驱动需要拆分指令。

换到 [30,000 B 实验](Source/Firmware/bulk-demo.S)，从 `0x0000FE` 写入，预期为 **2 B + 117 × 256 B + 46 B，共 119 次页编程**。推进 500 ms 后对比 Flash、RAM 和串口原始数据。首轮三组差异均应为 0，USART1 的 CRC-32 为 `BB944127`。如有差异，可以跳转至首处不同字节或导出差异 CSV。

<a id="board"></a>

## 板卡与接线

在「我的模块」添加模块并启用接线。点击板卡顶部的 **杜邦线** 并选择模块，悬停信号名突出线路，点击信号名定位 GPIO 位段。P1、P2 悬停卡显示引脚状态。信号线按当前模块绘制，电源、地和专用插座请对照原理图。停止仿真后可修改接线，运行中可直接调整输入。

| 资源 | 模型接线与功能 |
| --- | --- |
| 按键、LED、蜂鸣器 | K1 为 PA0 高有效，K2–K4 为 PE2–PE4 低有效，K5 复位。LED1–4 为 PC4–PC7 低有效，蜂鸣器为 PE0 高有效 |
| 模拟输入 | 光敏电阻 PC0 / ADC1_IN10，MQ-2 PC1 / ADC1_IN11，可选数字阈值输出。相对强度决定 AO 模型电压 |
| 非易失存储 | AT24C02 连接 PB6/PB7，默认 7 位地址 0x50。W25Q64 连接 PA5/PA6/PA7，PB14 片选。支持页面浏览、读回、离线编辑及备份 |
| 其他板载接口 | TF 卡镜像与 SDIO、FSMC 显示与触摸、USB FS 虚拟主机、RTC 与备份寄存器 |
| 扩展接口 | J11 为 I²C2，J12 为 SPI2，每条扩展总线可启用一个模板从机。被动探针可共用同一引脚 |

[18 份 JSON 模板](Modules/) 覆盖 **13 类模块**，包括火焰、红外避障、旋转编码器、超声波、光敏电阻、MQ-2、RGB、舵机、数字输入、数字输出探头、I²C 和 SPI 寄存器从机、UART 终端。可从 [模拟量组合](Modules/analog-demo.json) 或 [测距、双 RGB 和舵机组合](Modules/lesson-demo.json) 起步。导入会追加实例，保存前请检查引脚占用与复用提示。

<a id="instruments"></a>

## 虚拟仪器与协议分析

示波器和逻辑分析仪共享一次采集，各自保留通道和显示设置。先选探针并开始采集，再运行固件。需要保留单次事件时选 Single。可用「联动」同时看板卡与模块，或用「仪器专注」放大波形。

| 工具 | 主要能力 |
| --- | --- |
| 4 通道示波器 | GPIO 和 AO、A/B 游标、频率、占空比、有效值、脉宽列表、2048 点 FFT、同步 X-Y、五帧余辉与历史叠加 |
| 16 路逻辑分析仪 | UART、I²C、SPI 解码，搜索帧、定位字节和检查采样边沿。GPIO SPI 解码支持模式 0–3 |
| 信号发生器 | 直流、正弦、方波、三角波、锯齿波和数字脉冲，可用于 ADC 扫描和 EXTI 输入实验 |
| 触发与导出 | Auto / Normal / Single，数字边沿、电压阈值、脉宽和事务触发。CSV 保存数据，VCD 保存数字时序，PNG 保存视图 |

**怎么看波形来源**　Captured 表示 Renode 捕获的 GPIO 边沿或总线事务，Modeled 表示模型电压，Reconstructed 表示从寄存器推算的参数。硬件 SPI1、I²C1 的事务只提供字节信息。需要逐位分析时，选择有 GPIO 边沿的实验并接齐探针。板载 W25Q64 软件 SPI 模型支持模式 0 和 3。

<a id="dma"></a>

## 双串口与 DMA

USART1 和 USART2 可独立选择 UTF-8、GBK 或 HEX，支持日志搜索、定时发送、原始字节校验和文件对比。每路保留最近 128 KiB 的原始 RX。串口助手里的 RX 是固件发给电脑的数据，DMA 接收窗口观察的是电脑发给固件的数据。

| 数据路径 | DMA 映射 | 范围 |
| --- | --- | --- |
| USART1 | DMA2 CH4，RX Stream2 或 5，TX Stream7 | RX 支持普通、循环和双缓冲，TX 支持普通模式 |
| USART2 | DMA1 CH4，RX Stream5，TX Stream6 | 接收与发送模式同 USART1 |
| ADC1 | DMA2 CH0，Stream0 或 4 | 示例使用双通道扫描，由固件中断重装 NDTR |
| SRAM 复制 | DMA2 | 128 KiB SRAM 内，源和目标等宽、对齐，支持 8、16、32 位 |

「寄存器调试」可检查两组 DMA 的 16 条流。「串口 DMA 与 IDLE」支持按端口、数据流或单帧导出。**帧 CSV** 按串口保留最近 32 帧，每帧最多 256 B。**时间轴 CSV** 按流筛选最近 256 个事件，记录 HT、TC、缓冲区切换和固件观察到 IDLE 的时刻。开启中断记录后可核对 CPU 的进入与返回。时间差包含固件响应时间。

<a id="debug"></a>

## 导入和调试自己的固件

1. 在 Keil 或其他 ARM 工具链中完成编译。点「文件 → 打开工程或固件…」选择 AXF 或 ELF。载入器检查 32 位小端 ARM 可执行格式、程序段、初始栈指针和复位向量，文件上限为 32 MB。
2. 核对链接地址和板卡接线。模型提供 1 MiB Flash（`0x08000000`）、128 KiB SRAM（`0x20000000`）和 64 KiB CCM（`0x10000000`）。串口 DMA 缓冲区需要放在 SRAM。
3. 打开「视图 → 独立源码调试窗口」，载入固件并暂停。可以查看 PC、SP、LR、R0–R12、部分 Thumb 指令、调用跟踪和数组，设置地址、行号或 RAM 条件断点。确认后可修改仿真 RAM。
4. 使用调试面板的 **运行到断点**，或按 F5。F10 跳过、F11 进入、⇧F11 跳出。需要同时看波形时，先开始采集，选中「命中时冻结正在采集的波形」。

源码行定位需要可解析的 DWARF 2–4 行号表和对应的 UTF-8 源文件。暂不支持 DWARF 5。优化会改变源码与指令的对应关系。调用跟踪只覆盖调试器观察到的调用。寄存器批量刷新会避开可能清除标志或消费数据的读取。

<a id="projects"></a>

## 保存与分享实验

| 需要带走的内容 | 保存方法 |
| --- | --- |
| 固件、接线、时钟、跳帽、布局、仪器配置、串口快捷指令和备注 | ⌘S 保存 `.stm32lab`。默认嵌入固件。使用外部引用时，重新定位的文件要与原始 SHA-256 一致 |
| EEPROM、NOR、TF 和备份寄存器 | 一起复制工程旁同名的 `.media` 文件夹。⇧⌘S 另存为新工程会使用该目标自己的介质 |
| 波形、串口日志、帧、事件和差异 | 通过相应窗口单独导出。切换工程或结束会话前保存需要复查的数据 |

打开工程后要手动运行固件。CPU、RAM 和外设运行现场不会随工程恢复。

<a id="faq"></a>

## 常见问题与仿真边界

| 现象 | 优先检查 |
| --- | --- |
| 能看到板卡，无法运行固件 | 确认 Renode 路径、主电源 J3、启动方式与固件向量地址 |
| USART1 没有回显或中文乱码 | 检查 J8 两个方向的跳帽，核对固件是否提供回显。尝试切换 GBK 或用 HEX 查看原始字节 |
| IDLE 帧列表为空 | 先让固件完成初始化，检查 DMAR、数据流和 SRAM。程序须读取 SR 观察 IDLE，随后读取 DR 清标志。界面不主动读取这两个寄存器 |
| 地址断点没有停下 | 顶部普通「运行」不检查调试断点。请使用调试窗口的「运行到断点」 |
| 重跑实验后 Flash 变化数为零 | 复位会保留镜像。检查写入内容是否与原数据相同，必要时新建独立示例工程 |

模型用于验证固件逻辑和已实现的外设行为。板卡外形按照片近似建模。数字电平显示为 0 / 3.3 V，传感器输出和舵机动作由模型计算。串口 DMA 发送按 8N1 估算，SRAM 复制按每单元 2 µs 演示。ADC 转换、Flash 忙时间、总线仲裁、模拟噪声和电气负载存在建模限制。涉及极限时序或电气指标时，请在实物上复核。[查看完整覆盖范围](使用说明.md#原理图与模型范围)

<a id="build"></a>

## 从源码构建

```sh
git clone --branch main https://github.com/JuneXue24/STM32F407-Studio.git
cd STM32F407-Studio/Source
swift test -c release
STUDIO_DIAG_RENODE=/Applications/Renode.app bash Scripts/package-app.sh
bash Scripts/smoke-ui.sh "Build/STM32F407 Studio.app"
```

上面的命令使用 Renode 采集内置诊断示例。未安装 Renode 时，省略 `STUDIO_DIAG_RENODE` 可构建不含该示例的应用。打包脚本会编译示例固件、复制模板和模型、生成图标并本地签名。产物在 `Source/Build/`，请保留仓库目录结构。更多固件验收命令见 [Source/README.md](Source/README.md)。

| 代码入口 | 职责 |
| --- | --- |
| [VirtualLab](Source/Sources/VirtualLab/) | SwiftUI 工作台、WebKit 三维板卡、玻璃控件、仪器与调试窗口 |
| [LabCore](Source/Sources/LabCore/) · [Renode 模型](Source/Sources/LabCore/Resources/) | 固件解析、工程持久化、会话调度、板级外设和信号采集 |
| [Firmware](Source/Firmware/) · [LabCheck](Source/Sources/LabCheck/) · [Tests](Source/Tests/) | 实验源码、Renode 固件回归、单元测试 |
| [GitHub Actions](https://github.com/JuneXue24/STM32F407-Studio/actions/workflows/instruments.yml) | Apple Silicon 构建、双外观窗口检查、固件回归、解压签名和发布包校验 |

[提交问题](https://github.com/JuneXue24/STM32F407-Studio/issues) 时请提供构建号、macOS 与 Renode 版本、实验名称或最小固件、接线、复现步骤和预期结果。公开附件前请移除私有固件、源码及个人路径。

[逐次更新](CHANGELOG.md) · [开发记录](agent.md) · [维护说明](AGENTS.md)

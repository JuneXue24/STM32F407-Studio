# STM32F407 Studio 能力矩阵与固件真实性基线（v0.22.2 · Build 101）

**基线提交**：`7572606`（`v0.22.1 Build 100`）　｜　**适用分支**：`develop`　｜　**仿真基线**：Renode 1.17.1

本文件对照五份清单——**模块注册（`ModuleKind`，43 类）**、**模板 JSON（`Modules/*.json`，52 份）**、**交互卡片（`VirtualLab`）**、**可复现固件（`Source/Firmware/`，28 份汇编 + RTOS ELF）** 与 **验收路由（`LabCheck` & `Scripts/check-industrial.py`）**——逐项区分「真实 MCU 固件驱动」「固件 + 模型混合」与「面板/Studio API 驱动」，避免将模型自主或面板代跑结果标为「固件验证通过」。

## 1. 五份清单总览统计

| 清单维度 | 数量 | 核对结果 | 说明 |
|---|---:|---|---|
| 注册模块种类（`ModuleKind.allCases`） | 43 | 全部 43 类均已覆盖 | 由 `StudioNativeTests.moduleTemplates()` 自动核对与模板集合一致 |
| 模块/组合机架模板（`Modules/*.json`） | 52 | 52/52 JSON 往返通过 | 区分单模块模板与多模块组合机架，不与功能数混计 |
| 可复现汇编固件（`Source/Firmware/*.S`） | 28 | 28/28 编译与 ELF 校验通过 | 由 `test_firmware.py` 交叉构建并验证向量表与重定位 |
| 工业回归组（`industrial-cases.json`） | 34 组 / 162 项 | 100% 纳入清单计数与防漏测 | 其中 4 组 `firmware`、3 组 `mixed`、27 组 `panel_model` |
| 扩展试点回归组（`extended_cases`） | 4 组 / 36 项 | 100% 完成结构化 ID 与来源标注 | 覆盖 `tx-gate`、`flow`、`edge`、`faults` |

## 2. 试点链路（传感器、串口 DMA、综合台）详细核对

| 模块与动作 | 验收入口 | 驱动来源 | 独立观察点 | 故意制造的错误 | 预期 ID 覆盖 | 当前状态 |
|---|---|---|---|---|---|---|
| 四传感器 I²C2 连读与阈值回写 | `--sensor-burst`（`sensor-burst.elf`） | `firmware`（7 项）+ `derived`（1 项） | SRAM `0x20000000–0x20000037`、TMP102 `0x1980`/`0x2380`、ADXL345 FIFO `8→7` | 仅取高字节后 STOP 重读恢复、重复寄存器去重 | 8/8 已标注 | 清单与防漏测已就绪；Renode 实机待 CI 复测 |
| 串口 DMA 发送门控与通道恢复 | `--tx-gate`（`tx-gate-demo.elf`） | `firmware`（7 项）+ `derived`（3 项） | USART1/2 线路字节、NDTR、TCIF/TEIF、32 次发送历史 | 关闭 DMAT 阻塞发送、切换错误通道 CH3 触发 TEIF | 10/10 已标注 | 清单与防漏测已就绪；Renode 实机待 CI 复测 |
| 串口 DMA 双缓冲与 SRAM 复制 | `--flow`（`flow-demo.elf`） | `firmware`（13 项）+ `derived`（2 项） | M0/M1 物理布局、边界哨兵、HT/TC/IDLE 中断计数 | 查看记录不消耗串口输出、跨控制器中断隔离 | 15/15 已标注 | 清单与防漏测已就绪；Renode 实机待 CI 复测 |
| Keil 双串口中断接收（本机/私有） | `--keil-uart`（课堂 AXF） | `firmware`（3 项） | `usart1_info` / `usart2_info` 首字段缓冲隔离 | 分别注入 `ABC` / `XYZ` 核对另一端缓冲不变 | 3/3 已标注 | 私有固件仅本机运行；不入库 |
| IndustrialEdge 综合台（教学示例） | `--edge`（`board-fixture.elf` + `industrialedge-f407-pro.json`） | `edge.f407.usart2_echo`=`firmware`；其余 4 项=`panel` | USART2 `0x45` 回显（固件）；CAN `0x321`/PLC `HR16–19`/MQTT 3 条补传（Studio 驱动） | MQTT 异常断线禁止转发；重连逐条对账 | 5/5 已标注 | 明确标注 4 项为 `panel` 示例，不冒充项目固件通过 |

## 3. 工业回归 34 组固件真实性矩阵

> 来源分类：`firmware` = 真实 Cortex-M4 固件驱动寄存器与总线；`mixed` = 固件参与基础通信 + 宿主机/模型参与对端或注入；`panel_model` = 当前回归使用 `board-fixture.elf` 仅起环境，业务由面板/模型 API 触发（后续第十一阶段逐项补齐真实驱动固件）。

| 阶段 | 回归用例 | 固件 | 驱动来源 | 断言数 | 对应模块模板 | 待补齐重点 |
|---|---|---|---|---:|---|---|
| 一 · 工业通信 | `rs485` | `rs485-demo.elf` | `firmware` | 8 | `max3485.json` / `sp3485.json` | 补结构化 ID 与更细时序 |
| 一 · 工业通信 | `modbus-slave` | `modbus-rtu-demo.elf` | `firmware` | 5 | `rs485-th-sensor.json` | 补广播写与异常恢复（v0.32.0） |
| 一 · 工业通信 | `usb-rs485` | `modbus-rtu-demo.elf` | `mixed` | 4 | `usb-rs485-network.json` | 补多从站固件轮询 |
| 一 · 工业通信 | `can` | `can-demo.elf` | `firmware` | 5 | `can-tja1050.json` / `can-dual-bus.json` | 补 FIFO 溢出与过滤器边界（v0.32.1） |
| 一 · 工业通信 | `usb-can` | `can-demo.elf` | `mixed` | 4 | `usb-can-monitor.json` | 补独立线级监听对照 |
| 一 · 工业通信 | `can-node` | `can-demo.elf` | `mixed` | 4 | `can-multi-node-network.json` | 补同步仲裁顺序无关性（v0.32.2） |
| 二 · 工业传感器 | `tmp102` | `board-fixture.elf` | `panel_model` | 6 | `tmp102-sensor.json` | 真实连读已由 `sensor-burst` 覆盖，补 ALERT 固件中断（v0.33.0） |
| 二 · 工业传感器 | `ina180` | `board-fixture.elf` | `panel_model` | 5 | `ina180-current-sensor.json` | 补 ADC1 固件采样对照（v0.33.0） |
| 二 · 工业传感器 | `ina219` | `board-fixture.elf` | `panel_model` | 4 | `ina219-power-monitor.json` | 真实连读已由 `sensor-burst` 覆盖，补固件写校准 |
| 二 · 工业传感器 | `adxl345` | `board-fixture.elf` | `panel_model` | 5 | `adxl345-accel.json` | 真实连读已由 `sensor-burst` 覆盖，补 INT1 中断 |
| 二 · 工业传感器 | `mpu6050` | `board-fixture.elf` | `panel_model` | 5 | `mpu6050-imu.json` | 真实连读已由 `sensor-burst` 覆盖，补运动中断 |
| 二 · 工业传感器 | `voltage-divider` | `board-fixture.elf` | `panel_model` | 4 | `voltage-divider.json` | 补 ADC1 固件采样对照（v0.33.0） |
| 三 · 电机控制 | `tb6612` | `board-fixture.elf` | `panel_model` | 5 | `tb6612fng-driver.json` | 补 TIM PWM 固件驱动对照（v0.33.1） |
| 三 · 电机控制 | `dc-motor` | `board-fixture.elf` | `panel_model` | 6 | `dc-geared-motor.json` | 补固件阶跃调速（v0.33.1） |
| 三 · 电机控制 | `motor-encoder` | `board-fixture.elf` | `panel_model` | 5 | `motor-encoder-feedback.json` | 补 TIM 编码器接口固件计数（v0.24.1/v0.33.1） |
| 三 · 电机控制 | `dc-psu` | `board-fixture.elf` | `panel_model` | 5 | `dc-power-supply.json` | 补供电域欠压日志（v0.40.4） |
| 三 · 电机控制 | `motor-bench` | `board-fixture.elf` | `panel_model` | 5 | `motor-comprehensive-bench.json` | 补固件 PID 接管并禁用面板 PID（v0.33.1） |
| 四 · 存储文件系统 | `w25q128` | `board-fixture.elf` | `panel_model` | 3 | 板载 NOR 配置 | 补高位跨页真实固件驱动（v0.34.1） |
| 四 · 存储文件系统 | `ext-sram` | `board-fixture.elf` | `panel_model` | 5 | `is62wv51216-sram.json` | 补 FSMC 固件直读写测试 |
| 四 · 存储文件系统 | `microsd` | `board-fixture.elf` | `panel_model` | 3 | 板载 SDIO 配置 | 补 FatFs 固件跨块读写（v0.34.0） |
| 四 · 存储文件系统 | `usb-msc` | `board-fixture.elf` | `panel_model` | 6 | `usb-flash-drive-msc.json` | 补 USB Host 固件枚举 |
| 四 · 存储文件系统 | `power-cut` | `board-fixture.elf` | `panel_model` | 5 | `power-cut-recovery-bench.json` | 补跨会话断电与真实文件系统恢复（v0.34.1） |
| 五 · 以太网物联网 | `w5500` | `board-fixture.elf` | `panel_model` | 5 | `w5500-ethernet.json` | 补 SPI2 固件驱动 |
| 五 · 以太网物联网 | `eth-phy` | `board-fixture.elf` | `panel_model` | 4 | `lan8720-rmii-eth.json` | 补 ETH MAC 描述符环固件验证（v0.35.0） |
| 五 · 以太网物联网 | `eth-switch` | `board-fixture.elf` | `panel_model` | 4 | `virtual-ethernet-switch.json` | 补 LwIP 隔离网络联调（v0.35.1） |
| 五 · 以太网物联网 | `net-assistant` | `board-fixture.elf` | `panel_model` | 4 | `network-debug-assistant.json` | 补真实 TCP/UDP 流对接（v0.35.1） |
| 五 · 以太网物联网 | `mqtt` | `board-fixture.elf` | `panel_model` | 4 | `mqtt-iot-lab.json` | 补固件 MQTT 客户端（v0.35.2） |
| 五 · 以太网物联网 | `modbus-tcp` | `board-fixture.elf` | `panel_model` | 5 | `modbus-tcp-industrial.json` | 补固件 Modbus TCP 客户端（v0.35.2） |
| 六 · 音频信号 | `i2s` | `board-fixture.elf` | `panel_model` | 4 | `i2s-audio-dma.json` | 补固件 I²S DMA 半/全满处理（v0.36.0） |
| 六 · 音频信号 | `inmp441` | `board-fixture.elf` | `panel_model` | 4 | `inmp441-digital-mic.json` | 补固件 I²S RX 采集（v0.36.0） |
| 六 · 音频信号 | `wm8978` | `board-fixture.elf` | `panel_model` | 5 | `wm8978-audio-codec.json` | 补固件 I²C2 配置 + I²S 录放（v0.36.0） |
| 六 · 音频信号 | `spectrum` | `board-fixture.elf` | `panel_model` | 4 | `spectrum-analyzer-fft.json` | 补固件 512 点 FFT 对照（v0.36.0） |
| 七 · 综合联调 | `joint` | `board-fixture.elf` | `panel_model` | 4 | `joint-motor-telemetry.json` | 保留为示例机架对照 |
| 八 · 固件试点 | `sensor-burst` | `sensor-burst.elf` | `firmware` | 8 | `tmp102`/`ina219`/`adxl345`/`mpu6050` | 已完成 8/8 预期 ID 与来源标注 |

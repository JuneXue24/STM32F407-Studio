# STM32F407 Studio 中文教学实验手册（v0.80.0 · Build 183）

本手册与 **STM32F407 Studio v0.80.0 · Build 183** 固件及示例绑定，所有样例均支持**完全离线**使用。每门课程统一包含：实验目标、原理图定位、接线清单、源代码与离线固件路径、编译方法、操作步骤、观察点、独立故障练习（含判断依据与恢复步骤）以及答辩问题。

## 课程总览（9 大分类）

| 课次 | 分类 | 课程类型 | 课程名称 | 离线固件 / 示例 | 故障练习主题 |
| --- | --- | --- | --- | --- | --- |
| 第 1 课 | GPIO | 基础课 | GPIO 输出与按键输入消抖 | `Source/Firmware/board-fixture.elf` | GPIO 时钟未使能导致 LED 恒灭 |
| 第 2 课 | 串口 | 多板课 | USART 双板串口通信与时序校验 | `Source/Examples/F103-F407-USART1.stm32lab` | 双板波特率失配引发乱码与帧错误 |
| 第 3 课 | 定时器 | 基础课 | 高级与通用定时器 PWM、输入捕获与编码器 | `Source/Firmware/timer-pwm-ic-enc-demo.elf` | 高级定时器未置位 BDTR.MOE 导致 PWM 无输出 |
| 第 4 课 | ADC | 基础课 | ADC 多通道扫描与循环采样 | `Source/Firmware/adc-circular-demo.elf` | 规则组序列长度未配置导致漏采第二通道 |
| 第 5 课 | DMA | 基础课 | DMA2 通用数据流与双缓冲搬运 | `Source/Firmware/dma-general-demo.elf` | 目标地址指向 CCM RAM 触发 DMA 传输错误 |
| 第 6 课 | 存储 | 基础课 | W25Q64 / AT24C02 非易失存储与掉电恢复 | `Source/Firmware/flash-powercut.elf` | 跨页写入未分段导致页内地址回绕覆盖 |
| 第 7 课 | FreeRTOS | RTOS 课 | FreeRTOS 任务抢占、同步与堆栈诊断 | `Source/Firmware/freertos-demo.elf` | 任务递归耗尽栈空间引发低水位告警与溢出 |
| 第 8 课 | 工业总线 | 多板课 | CAN 仲裁过滤与 RS485 Modbus 多机总线 | `Source/Firmware/multi-can-f407.elf` | RS485 方向引脚提前拉低导致尾字节截断 |
| 第 9 课 | 综合项目 | 综合课 | IndustrialEdge-F407-Pro 工业边缘综合台 | `Source/Firmware/industrialedge-project-min.elf` | 电机堵转故障锁存与安全人工复位 |

## 干净配置快速演练路径

1. **基础课（第 1 课 · GPIO）**：新建空白工程 -> 导入 `Source/Firmware/board-fixture.elf` -> 按 ⌘R 运行 -> 按 KEY1/KEY2 验证 LED1/LED2 翻转与 `GPIOD_ODR` 变化 -> 完成「清零 `RCC_AHB1ENR.GPIODEN`」故障排查与恢复。
2. **RTOS 课（第 7 课 · FreeRTOS）**：新建空白工程 -> 导入 `Source/Firmware/freertos-demo.elf` -> 打开 FreeRTOS 调度窗口 -> 推进 25 ms 后暂停核对四态任务表与栈水位 -> 按 KEY1 演练栈低水位告警与恢复。
3. **多板课（第 2 课 · 串口双板）**：打开离线工程 `Source/Examples/F103-F407-USART1.stm32lab` -> 打开底部双串口与 UART 解码器 -> 启动双板同步仿真 -> 演练 9600/115200 波特率失配故障定位与恢复。

> 完整结构化课程元数据（含每课原理图定位、接线、编译命令、观察点、故障判断依据、恢复步骤与答辩题）由 `Source/Sources/LabCore/TeachingCurriculum.swift` 统一维护，并由离线自检 `stm32-lab-check --self-test` 第 70 项自动核对全部离线路径。

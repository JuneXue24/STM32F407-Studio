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
python3 Scripts/compare-smartlock-startup.py "$H" "$R" "$out/teaching.elf" "$out/teaching.hex" --scheduler
```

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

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

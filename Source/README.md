# STM32F407 电路工作台 0.6.1

Apple Silicon / macOS 14+ / SwiftUI、WKWebView 和 Renode 1.17.1。随包的《使用说明》列出仿真范围、操作步骤与引脚，Modules 目录内提供 JSON 接线模板。

## 源码入口

- Sources/VirtualLab 负责双窗口工作区、模块配置、总线面板与 3D 交互桥。
- Sources/LabCore 提供固件解析、Renode 会话、原理图和平台模型。
- Model 生成 GLB 和单文件离线查看器。已生成的 HTML 随源码提供，构建应用无需重新生成。
- Firmware 包含按键与串口示例、显示与存储示例、超声波和双 RGB 与舵机示例，ADC1 光敏与 MQ-2 示例，以及各自的 Thumb 汇编源文件。

- Assets/AppIcon.png 是应用图标原稿。打包脚本用 macOS 的 sips 和 Python 3 生成多尺寸 AppIcon.icns。

## 构建及验收

在 Source 目录执行以下命令。最后一个脚本将已签名的应用放在 Build 目录。仿真测试使用临时介质。

```sh
swift build -c release
swift run stm32-lab-check --self-test Firmware/board-fixture.elf
swift run stm32-lab-check /Applications/Renode.app Firmware/board-fixture.elf --fixture
swift run stm32-lab-check /Applications/Renode.app Firmware/peripheral-demo.elf --peripherals
swift run stm32-lab-check /Applications/Renode.app Firmware/lesson-demo.elf --lessons
swift run stm32-lab-check /Applications/Renode.app Firmware/analog-demo.elf --analog
bash Scripts/package-app.sh
```

更新示例时可运行 python3 Scripts/build-fixture.py 或 python3 Scripts/build-fixture.py Firmware/peripheral-demo.elf Firmware/peripheral-demo.S。生成三维资产的 Python 脚本需要 Pillow 和 NumPy。


## 虚拟仪器检查

```bash
swift build --product stm32-lab-check
.build/debug/stm32-lab-check /Applications/Renode.app Firmware/board-fixture.elf --instruments
.build/debug/stm32-lab-check /Applications/Renode.app Firmware/trace-bench.elf --instrument-benchmark
```

同一命令也可在 Linux Swift 6 和 Renode 1.17.1 上运行，将 Renode 路径换为 Linux 的 `renode` 可执行文件。测试自动使用同目录的课程、模拟量和外设示例。macOS 的应用构建执行 `bash Scripts/package-app.sh`。

压力固件在 PD12 产生 50 kHz PWM。检查确认每虚拟秒的事件数，并报告关闭／开启采集的主机耗时与预览延迟。

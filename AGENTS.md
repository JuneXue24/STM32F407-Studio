# STM32F407 Studio 维护交接

本目录维护 XYD-DEVB-STM32F407-V3.2.1 教学开发板的 macOS 仿真工作台。面板和使用文档使用中文。板卡接线依据 M4 核心板 V3.2 原理图，外形按实物近似建模。版本 0.5.0 以 Renode 1.17.1 在 Apple Silicon Mac 上验证。

## 接续位置

| 工作内容 | 文件 |
|---|---|
| 主窗左右布局、三维独立窗口、板载电路、固件控制 | `Source/Sources/VirtualLab/VirtualLabApp.swift`、`Studio.swift`、`LabModel.swift`、`BoardCircuits.swift` |
| 建模、自包含离线查看器、拾取与缩放 | `Source/Model/`、`Source/Sources/VirtualLab/BoardSceneView.swift` |
| 自定义模块选择、接线编辑、状态卡片、JSON | `Source/Sources/VirtualLab/ModuleRack.swift`、`LessonViews.swift`、`ModuleModel.swift`，公开模板在 `Modules/` |
| Renode、各板载外设与接线 | `Source/Sources/LabCore/` 和 `Resources/`。同一会话驱动两个窗口。 |
| 测距、RGB、舵机 | `LessonModules.swift` 管理分配、校验与采样，`Resources/XYDLesson.cs` 处理虚拟时间回波、GPIO 边沿及定时器 PWM |
| 示例固件与验收 | `Source/Firmware/`、`Source/Sources/LabCheck/`、`Source/Scripts/` |

## 版本与接线

0.1 建立 Mac 固件仿真控制台；0.2 和 0.3 完成可翻转的三维板卡、离线 HTML 和 GLB；0.4 完成左半屏板卡、可分离窗口、原理图电路页与五类外接模块。0.5 加入超声波、共阴/共阳多 RGB 和两类舵机。选择器支持分类、搜索和 RGB 批量添加；模板可设名称、备注、信号引脚与各模块参数。导入会追加实例，旧版模块 JSON 仍使用版本号 1。

课程联调使用 PD6/PD3 的 TRIG/ECHO、PD12/13/14 的 TIM4 RGB、PE9/11/13 的共阳 RGB，以及 PB10 AF1 的 TIM2_CH3 舵机。K1 操作 CCR3。时钟档位决定定时器输入，课程档为 APB1 84 MHz、APB2 168 MHz，HSI 档均为 16 MHz。PE11 与课程编码器复用，PB10 与 J11 的 I²C2 复用。完整板载电路的接线和各仿真边界见《使用说明.md》。

## 验证与发布

1. 在 `Source/` 运行 `swift build -c release`。核心、板卡、外设和课程固件测试命令见该目录的 README。用 `python3 Scripts/build-fixture.py Firmware/lesson-demo.elf Firmware/lesson-demo.S` 重新生成课程 ELF。
2. 用课程组合验证 100 cm / 50 cm 回波及无目标超时、两灯独立、1500 / 2500 µs 位置映射和连续模式中位停止。批量分配需要三根不同的空闲脚。较大的新模板组合需检查和已有接线的冲突。
3. 使用 `bash Scripts/package-app.sh` 构建本地签名的 Mac 应用。完整压缩包包含应用、源码、示例、接线 JSON、中文说明、离线查看器和 GLB。用 `codesign --verify --deep --strict` 验证解压后的应用。
4. 公开仓库为 `JuneXue24/Codex`，项目发布在 `STM32F407-Studio/`。提交代码、模板、说明和版本压缩包时，检查其他根目录文件并核对远端归档大小及 Git 对象哈希。

## 0.5.0 本次验证记录

在 Apple Silicon Mac 使用发布应用内的验收程序和 Renode 1.17.1，通过核心 11 项、板卡 22 项、板载外设 25 项、原 Keil 固件 3 项和新课程固件 8 项。另使用应用的模块解码器及接线校验完成 15 项模板检查，覆盖 11 个 JSON 的往返读写、部分参数、引脚冲突和多灯实例。发布包已通过压缩完整性和解压后本地签名校验。

GitHub 下载包由 Apple Silicon 构建节点从公开源码重新生成。`Board.swift` 把寄存器列表拆成多条追加语句，兼容节点上的 Swift 编译器。已在解压后的应用中以 Renode 1.17.1 复验 66 项核心、板卡、板载外设和课程固件检查。当前分发文件为 `dist/STM32F407-Studio-0.5.0-Mac.zip`，大小 4740173 字节，SHA-256 为 `41140fb4e06fb30dbda0afee45a3f44895c9ea1bd1ce8e6ad4a93d1ec31c44ea`。[构建记录](https://github.com/JuneXue24/Codex/actions/runs/47063152431)

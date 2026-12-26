# SmartLock 模型验收记录

## 第三阶段 · SPI2 屏幕

2026-12-26 · Renode 1.17.1 · Apple Silicon

- 两次独立编译得到的两份探针 ELF 分别逐字节一致。六色条探针在 16 MHz HSI 下运行，1000 ms 内完成 7 条有效指令和 57,600 次像素写入。片选无效时发送的睡眠命令未被接收。
- RGB565 解码结果逐像素符合预期。[显存 PNG](LCD-probe.png) 作为回归输入，CPU 查看器验证六条色带的顺序、朝向和撤销贴图后的恢复。用 `python3 Model/check_smartlock.py` 从 Source 复现。
- Release 下 55 项 Swift Testing 通过，覆盖跨采样的半个像素、窗口回绕、BGR、方向、复位、PNG 解码、异常记录及越界恢复。解压包签名核验和 245 项离线自检通过。
- 当前本地课程固件与第二阶段的构建不同。AXF 与 HEX 均为 16,836 字节 Flash 数据，默认 USART1 输出 Start，PC5 解码为 0x12。手动拉高 PC4 后追加 Task1 与 Task2。SPI3 缺少从设备，PC9 输出类型寄存器写入仍有告警。两次启动均无 LCD 指令。
- 此次使用独立探针验证 LCD。课程工程未包含该屏幕驱动。未验证图形桌面的 WebGL、弹窗与实板显示。

## 第二阶段 · F401 固件与语音信号

2026-12-26 · 合入 main a643b25 · Renode 1.17.1 · Apple Silicon

- Release 下 Swift Testing 8 个套件共 52 项通过。PC5 测试遍历 256 种命令值，覆盖混合引脚、连续帧、截断和错误脉宽。Command Line Tools 缺少 XCTest，未运行该部分。
- 本地临时签名的应用解压后通过严格签名检查。三维页面、平台描述和探针与源码资源逐字节相同。应用内辅助工具离线自检通过 245 项。桌面预检返回 77，仍需在图形会话验证窗口交互。
- 用解压后的辅助工具回归 F407 基础板 32 项、F103 最小板 2 项、虚拟仪器 26 项、双机联调 5 项，均通过。
- 内置探针在 35、45、55 ms 读取的节拍为 34、44、54，EXTI0 计数为 0、1、1。HCLK 为 84 MHz，SysTick LOAD 为 83999。PA0 上升后 PB8 变高、PB9 变低，红灭绿亮。[探针输出波形](PA0-probe.vcd) 只含输出线，PA0 为人工输入。
- 同一次 Keil 构建的 AXF 与 HEX 互换加载顺序后 Flash 内容一致，共 19,124 字节，MSP 为 0x20001EA8，复位向量为 0x080002FD。此固件仅在本地验证，不随仓库分发。

| 课程固件条件 | 实际观测 |
|---|---|
| 默认冷启动 1000 ms | USART1 发出 Start 和换行，PC 为 0x080016B2，PC4 为低。对应本次构建 NV400_SendCMD 内的等待。 |
| 同一启动流程，随后手动拉高 PC4 再推进 50 ms | USART1 追加 Task1 和换行，合计 14 字节，PC 为 0x08000D28。SPI3 未挂接设备、CRCPOLY 写入和 NVIC 优先级掩码出现告警。 |
| 波形复核 | [默认启动 CSV](NV400F-start.csv) 中 PC5 在 602.467 ms 开始，起始低电平 15.052 ms，解码为 0x12。人工输入组的 .stm32cap 经 CaptureBundleReader 重开后读出 19 个事件，保留人工输入标记，同样解出 0x12。 |

PC4 的对照实验可用于定位等待条件。未验证语音播放、读卡成功、指纹识别或开锁流程。时序来自仿真，尚未与实板同步采样比对。

## 第一阶段 · 离线模型（历史记录）

2026-12-26 · 基线 1e0228e · 分支 feature/smartlock-model

**结论**　离线模型、程序构建、打包和无界面回归通过。桌面窗口与 GPU 画面待验收。硬件尺寸和电气差异待实测。本阶段未启用 F401 仿真。

| 检查 | 结果 | 范围 |
|---|---|---|
| 资源一致性 | 通过 | HTML 内嵌 GLB 与独立文件逐字节一致。解压后的应用内 HTML 与源码一致。 |
| 几何 | 通过有限检查 | 184 个节点、42,298 个三角形，索引合法、顶点有限、ID 唯一。独立包 120 个 GLB 覆盖全部节点。 |
| 碰撞 | 初筛通过 | 修正 Y1/C9、KEY1/R25。检查 0.05 mm 以上包围盒重叠，扬声器另按圆形检查。豁免 U1 与自身引脚、屏幕与背面排线、指纹线束与指纹头和 Q5。未做装配公差或逐三角形碰撞认证。 |
| 渲染与操作 | 通过 | Node 内存画布加载离线脚本，读取实际纹理，执行 CPU 渲染。保存五视角。30 个器件及 64 脚中心命中，检查高亮、旋转、平移、滚轮、复位、空白取消及搜索。 |
| 照片对照 | 已检查 | DSC04421 与 DSC04424 对照正反面正交视图。透视、布线、焊点、线束弯曲、芯片表面和反射均有差异。 |
| Swift Testing | 43/43 | Release，5 个套件，含三板资源和 INA180 初值测试。工具链为 Command Line Tools，单独检查 import XCTest 报模块缺失，未运行 XCTest。 |
| 打包自检 | 245/245 | 从仓库根目录运行解压后应用内 stm32-lab-check --self-test Source/Firmware/board-fixture.elf，退出码 0。 |
| 分发验证 | 通过 | Apple Silicon、macOS 27，本地 ad hoc 签名，ditto 压缩与解压后 codesign --verify --deep --strict 成功。未公证，未发布。 |
| UI | 待验收 | smoke-ui.sh 在桌面会话预检返回 77。无法证明 SwiftUI 菜单切换、独立窗口和 WKWebView/WebGL 实机效果。 |
| Renode | 未执行 | 未发现可用 Renode。无 F401 目标、固件启动或外设协议通过的结论。 |

## 构建排障

默认缓存目录不可写，改用临时模块缓存。首次 Release 在生成 dSYM 时被阻止，使用 -debug-info-format none。native 后端不能导入 Testing，最终使用默认 Swift Build 后端与 STUDIO_SWIFT_TESTING_ONLY=1。初次从 Source 运行离线自检时无法找到 Modules，改到仓库根目录后完整通过。

Build 187 原有电源模块列表、采集包属性、INA180 快照构造、RTOS 状态包装器和波形主题引用编译失败。修复独立提交 a43584b。未修改发布工作流、原标签和版本文件。

预览包 SmartLock-Preview-Mac.zip 的 SHA-256 为 cb5137f3621956a9d4558d9bafca1f5ebe6734b72f7c58fc369db42859a95e3b。

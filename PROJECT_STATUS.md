# STM32F407 Studio 项目状态

2026-12-30　v1.1.1 Build 211，基线 d3aa386。存储工程另存或恢复成功后，为 C02、C04A 和四种 W25Q 建立独立基线。分别显示每种型号首次取得采样时的启动输入与工程的差异，以及手动核对时的当前工作副本差异。工程格式仍为 SL01。[验证记录](docs/development/smartlock-20261230.md#build-211)

2026-12-30　v1.1.1 Build 210，基线 2891ab4。首次开机历史新增「掉电后复查」和「跨启动有差异」筛选，可定位前一次同容量启动编号、差异字节数和首地址。Mac 原生联测同步核对启动报告、教学预期、实际状态、掉电反馈与工作副本。[验证记录](docs/development/smartlock-20261230.md#build-210)

2026-12-30　v1.1.1 Build 209，基线 f209490。首次开机练习按启动前的合成记录和写保护预判结果，历史中对照实际状态码和字段。C02、C04A 各自对比上次输出与本次输入。FreeRTOS 入口可定位同一次启动的 PC5 和 NV400F 邻近事件。[验证记录](docs/development/smartlock-20261230.md#build-209)

2026-12-30　v1.1.1 Build 208，Mac 原生源码已加入首次开机练习 A/B 对照。基线 6178598。未运行编译、测试或发布。待验收跨筛选选取、介质差异、缺失值和历史清空。

2026-12-30　Build 205–207 仅 Mac 源码开发，未运行构建和测试。[本轮记录](docs/development/smartlock-20261230.md)。此前 589 项通过的数据只适用于相应历史提交。
Build 207 后续源码增加时间轴有限次重播、片段编辑、单步报告失配定位与双报告对照。FreeRTOS 书签随本次会话内的记录保留。均未运行验收。

Build 207 的练习进度与模块窗口共享七项通过状态，支持按时刻复习两次采样。启动报告链接绑定固件会话。待验收项目包括跨窗口刷新、切换固件后重号报告隔离及窄窗口菜单。


2026-12-29　v1.1.1 Build 204，Mac 原生开发分支 86515d6。FreeRTOS 三类跟踪具有独立示例、区间和深度对照，切换和重开保留查看位置。Xcode 双配置各 589 项通过。[限制与复验](docs/development/smartlock-20261229.md#build-204--原生教学跟踪示例)。

2026-12-29　v1.1.1 Build 203，Mac 开发分支 ba5c583。四模块分步练习、独立 EEPROM 副本、虚拟 CPU 摘要、六场景入口差值和任务切入定位已接入原生窗口。[验收记录](docs/development/smartlock-20261229.md#build-203--分步采样与任务切入定位)。

2026-12-29　v1.1.1 Build 196，Mac 原生开发分支，源码 79c72a6。支持恢复六型号存储工程、EEPROM 批量编辑和撤销、异常实验、BUSY 区间与函数入口对照。Xcode Debug、Release 各 582 项通过。参见[验收与单文件边界](docs/development/smartlock-20261229.md#单文件跟进)。

2026-12-29　Mac 原生应用接续至 271dc20。F401 启动对照加入存储请求、实际读写与复用时长。FreeRTOS 观察窗口可直接加载同节拍示例，跨场景查看原序号。最终 Xcode Debug 与 Release 各 582 项通过。自 229002e 起各批次共 80 次合成虚拟 CPU 启动。详见[分批验收](docs/development/smartlock-20261229.md#存储与探针联测)。保留 v1.1.1 Build 189，未发布。

2026-12-28　8f1e8ab 将本地启动摘要接入 Mac 语音窗口，支持六场景函数首次入口对照。Xcode Debug 582 项、签名应用双外观示例网格通过。原始课程同构建仍缺。

2026-12-28　原生 NV400F 观察已接入仿真菜单。1b59d64 的 Xcode Debug 通过 579 项和两种外观共 8 次反馈自检。05058dd 完成 16 次 W25Q 启动。2a0c67f 的 Debug、Release 测试各通过 579 项，分别验证 C04A 18 次、C02 14 次。见 [Mac 复验入口](docs/smartlock/ACCEPTANCE.md#mac-原生复验入口)。

2026-12-28　cd50ba6 的原生字节对照通过 Xcode 578 项，签名 Debug 应用两种外观共完成 14 次首次开机练习冷启动。b9e4d2a 通过系统面板取消、浅色打开与另存交互、菜单复用和缩放重开。

2026-12-28　[Mac 原生 F401 存储窗口](docs/smartlock/ACCEPTANCE.md#mac-原生存储窗口)已接入 SwiftUI 工作台。997653a 已在 Apple Silicon、macOS 27.3 和 Xcode 27.3 上通过 481 项 XCTest、94 项 Swift Testing。Debug 与 Release 签名应用均通过双外观。1ee9ee5 的 Debug 版另通过两种外观各 7 次原生存储冷启动。

2026-12-28　独立开发分支 `codex/smartlock-nightly-20261228` 延续 Build 189，未发布新构建。[离线实验室](docs/smartlock/lessons.html)汇集八个入口，可生成含六份合成样例的离线 ZIP。新增[EEPROM 持久化与掉电实验](docs/smartlock/README.md#eeprom-跨复位与跨冷启动)、[离线编辑副本](docs/smartlock/eeprom.html)、[MG200 练习](docs/smartlock/mg200.html)、[换卡实验](docs/smartlock/cards.html)、[三维触摸键](docs/smartlock/README.md#离线触摸键盘实验)和[调度与同步时间轴](docs/smartlock/schedule.html)。[开发记录](docs/development/smartlock-20261228.md)列出 Linux 验证结果。原发 0x12 的同构建 AXF/HEX 和 Safari 仍待验。

2026-12-27　主线源码已更新至 [v1.1.0 · Build 188](docs/releases/v1.1.0.md)。已发布的 Mac 安装包仍为 v1.0.0 · Build 187。

开发分支 [v1.1.1 · Build 189](docs/releases/v1.1.1.md) 支持[单次复用时间轴](docs/smartlock/README.md#查看单次复用时间轴)。可在本机导入 17 列 CSV，按序号定位同刻写入，区分匹配、未匹配和未知区间。详见[本轮验收](docs/smartlock/ACCEPTANCE.md#第十阶段--单次复用时间轴)。

开发分支新增[双定时器与串口自检](docs/smartlock/README.md#内置双定时器与串口自检)及[离线启动对照页](docs/smartlock/startup.html)。Mac 已验证六种内置双定时器探针。面板与命令行支持[导出 PB4、PB3 复用变化 CSV](docs/smartlock/README.md#导出单次复用记录)，含最近 32 次变化和全程汇总。离线页支持 18、20、25 列启动表，25 列表可按同名场景对比两次运行。未验证保存窗口、浏览器布局与实板，见[导出验收](docs/smartlock/ACCEPTANCE.md#第十阶段--单次复用记录导出)。

三维查看器已接入 XYD SmartLock V2.3，实物丝印 V2.51。支持独立查看器、元件搜索、64 引脚选择及引脚网络查看。F407 和 F103 保留原有固件路径。SmartLock 可在独立 Renode 进程冷启动 F401 固件，采样 GPIO、串口和语音命令。模型点选不会向固件注入输入。

支持 SPI2 三维屏幕、PNG、USART6 指纹与 SPI3 单卡识别，支持 CY8CMBR3116 离线键盘与 I²C1 轮询模型。PA8 / PC9 软件 I²C 支持 AT24C04A 和 AT24C02。SPI1 新增四种 W25Q 容量和设备断开场景，U10 实物型号待核。默认不跨冷启动保留数据，命令行可用[W25Q 镜像及分区统计](docs/smartlock/README.md#w25q-镜像和分区查看)与[EEPROM 镜像](docs/smartlock/README.md#eeprom-跨复位与跨冷启动)在两次教学启动之间传递副本。

NV400F 支持两种忙闲极性、持续忙和无应答。支持 TIM3 CH1、TIM2 CH2 和 USART2 只读观测。Linux Debug、Release 各通过 481 项 XCTest 和 81 项 Swift Testing，另通过 45 项无界面检查、245 项离线自检和 19 项参数检查。

此前测试的课程样本经模拟 KEY1 触发后可输出虚拟卡号 0x12345678，登记输出仍为四个零。单独链接的课程 EEPROM 驱动成功读回 20 字节。完整课程固件在本次采样中未发起 SPI Flash、EEPROM、键盘或指纹请求。仍缺原来发出 0x12 的同构建 AXF 和 HEX。独立 FreeRTOS 实验已验证，原课程完整启动、Mac 桌面、Xcode 测试与实板时序待验收。

[模型与尺寸说明](docs/smartlock/README.md) · [验收记录](docs/smartlock/ACCEPTANCE.md) · [下一阶段](next.md)

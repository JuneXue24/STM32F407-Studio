# STM32F407 Studio 项目状态

2026-12-26　基于 v1.0.0 Build 187 的 SmartLock 开发分支。正式版本号、标签和发布附件保持原样。

三维查看器已接入 XYD SmartLock V2.3，实物丝印 V2.51。支持独立查看器、元件搜索、64 引脚选择及引脚网络查看。F407 和 F103 保留原有固件路径。SmartLock 可在独立 Renode 进程冷启动 F401 固件，采样 GPIO、串口和语音命令。模型点选不会向固件注入输入。

支持 SPI2 三维屏幕、PNG 和可选的 USART6 MG200 课程模型。61 项 Swift Testing、245 项打包自检、CPU 模型检查及五种指纹场景通过。当前课程固件手动拉高 PC4 后输出 Task1、Task2，尚未发出指纹请求。注册、比对、删除和异常应答由独立 F401 探针验证。图形桌面、XCTest、实物测量与整锁功能待验收。

[模型与尺寸说明](docs/smartlock/README.md) · [验收记录](docs/smartlock/ACCEPTANCE.md) · [下一阶段](next.md)

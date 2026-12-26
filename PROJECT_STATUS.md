# STM32F407 Studio 项目状态

2026-12-26　基于 v1.0.0 Build 187 的 SmartLock 开发分支。正式版本号、标签和发布附件保持原样。

三维查看器已接入 XYD SmartLock V2.3，实物丝印 V2.51。支持独立查看器、元件搜索、64 引脚选择及引脚网络查看。F407 和 F103 保留原有固件路径。SmartLock 可在独立 Renode 进程冷启动 F401 固件，采样 GPIO、串口和语音命令。模型点选不会向固件注入输入。

支持 SPI2 三维屏幕、PNG、USART6 指纹与 SPI3 单卡识别，支持 CY8CMBR3116 离线键盘与 I²C1 轮询模型。PA8 / PC9 软件 I²C 支持 AT24C04A 和 AT24C02。SPI1 新增四种 W25Q 容量和设备断开场景，U10 实物型号待核。两类外置存储都不跨冷启动保留数据。73 项 Swift Testing、245 项打包自检及 23 个 F401 探针场景通过。

当前课程固件经模拟 KEY1 触发后可输出虚拟卡号 0x12345678，登记输出仍为四个零。单独链接的课程 EEPROM 驱动成功读回 20 字节。完整课程固件在本次采样中未发起 SPI Flash、EEPROM、键盘或指纹请求。桌面、XCTest、实板与整锁流程待验收。

[模型与尺寸说明](docs/smartlock/README.md) · [验收记录](docs/smartlock/ACCEPTANCE.md) · [下一阶段](next.md)

# STM32F407 Studio 更新日志

按构建号倒序排列，同一构建中的修复合并说明。点击构建号可查阅对应源码提交。标有「正式发布」的版本提供 GitHub Release，其他条目记录开发迭代或早期分发包。

**从 v0.9.6 升级**　v0.10.3 收录 Build 21–37。新增存储器检查、频谱与 X-Y、源码调试、双串口 DMA 和 IDLE 时间对照。仍需 Apple Silicon、macOS 27 或更高版本及 Renode 1.17.1。迁移实验时请保留工程旁的同名 `.media` 目录。

[返回项目首页](README.md) · [查看实验步骤](使用说明.md) · [查看 v0.9.6 至 v0.10.3 的源码差异](https://github.com/JuneXue24/STM32F407-Studio/compare/v0.9.6...v0.10.3)

## v0.10.3 · [正式发布](https://github.com/JuneXue24/STM32F407-Studio/releases/tag/v0.10.3)

- [Build 37](https://github.com/JuneXue24/STM32F407-Studio/commit/a243b93817aae134a1adcfb18b9e62578c8baf78)　对照最后一次 DMA 接收和固件读到 IDLE 的时刻。新增按数据流导出 CSV，恢复嵌入固件的双缓冲实验时按固件内容识别示例。
- [Build 36](https://github.com/JuneXue24/STM32F407-Studio/commit/7f995440f941ed15c2e22b938c43d2dbe63e5c6b)　增加 USART1/2 DMA 发送、M0/M1 双缓冲接收、DMA2 SRAM 复制。时间轴区分 HT、TC、缓冲区切换和 CPU 中断进出。
- [Build 35](https://github.com/JuneXue24/STM32F407-Studio/commit/5cc740d3e2282382b7153ea6e84caa01d25ccf44)　支持串口 DMA 普通与循环接收、NDTR 和 SRAM 预览。按固件读取 IDLE 的顺序保留帧，提供 Modbus RTU 功能码和 CRC 检查。
- [Build 34](https://github.com/JuneXue24/STM32F407-Studio/commit/5baeb303ac5087330aeef0a15c9481fbc75fd66a)　两个串口可分别选择 UTF-8 或 GBK。可校验原始 RX、比对 Flash / RAM / 串口数据，停机后编辑 HEX 或 ASCII 镜像并备份。
- [Build 33](https://github.com/JuneXue24/STM32F407-Studio/commit/4a91cc401b8a39477e0fe9cfb2473c799033dc78)　新增 30,000 字节、119 次页编程的跨页实验。可与 RAM 对照、查看写入历史、导出差异 CSV，并跳转到总线异常处。
- [Build 32](https://github.com/JuneXue24/STM32F407-Studio/commit/be7859e75d2a3b31cb2ce71972f12e3dd3660c29)　增加 AT24C02 随机读、逐位 ACK/NACK 和页查看器。修正 PB7 开漏输入读回。W25Q64 可逐字节对比外部文件。
- [Build 31](https://github.com/JuneXue24/STM32F407-Studio/commit/f60824d88829db5425bf3ee47296ba5cb6a20184)　支持 SPI 采样边沿和协议诊断，预览跨页分段并验证 300 字节读写。修正多个片选边沿时间相同时的事务匹配。
- [Build 30](https://github.com/JuneXue24/STM32F407-Studio/commit/e5864cdff0e936139e7c474a4a3ec44f551aa614)　增加 GPIO 软件 SPI、W25Q64 擦除范围和忙状态观察，支持扇区擦除与读回核验。
- [Build 29](https://github.com/JuneXue24/STM32F407-Studio/commit/f053346e9afd5ab5cfd3af6d26d41bcf7decebe6)　增加 W25Q64 页面与 SPI 事务窗口，对比页编程前后内容，演示 256 字节整页写入和页尾回绕。
- [Build 28](https://github.com/JuneXue24/STM32F407-Studio/commit/8f114b5d9c95714130aea4fe6b817a08cbb20593)　增加独立源码调试窗口、RAM 条件断点、数组监视、悬停提示和命中断点时冻结波形。
- [Build 27](https://github.com/JuneXue24/STM32F407-Studio/commit/0d9a07da6c1f90f06ce3c5ef2cffe285737d08f1)　支持源码行断点、进入、跳过、跳出、调用跟踪和全局变量监视。允许确认后修改仿真 RAM。
- [Build 26](https://github.com/JuneXue24/STM32F407-Studio/commit/5f84b63c563610ec10b529f4a172ba60619cf4e1)　提供 Cortex-M 指令单步、地址断点、寄存器差异和内存窗口。增加 C 示例、DWARF 行号映射及部分 Thumb 指令解码。

## v0.10.2

- [Build 25](https://github.com/JuneXue24/STM32F407-Studio/commit/7bc3c06ce1150c7cbda5845163d9115661fa3489)　增加 2048 点 FFT、同步 X-Y、五帧余辉和历史波形叠加，便于比较不同输入条件下的输出。
- [Build 24](https://github.com/JuneXue24/STM32F407-Studio/commit/f2ae19a441c60044d72d022ead3f4d3ae1803714)　独立信号发生器支持锯齿波与方波占空比调节。新增模拟周期估计、脉宽列表和游标定位。

## v0.10.1

- [Build 23](https://github.com/JuneXue24/STM32F407-Studio/commit/c9b3181905054735e28619be877ea5ee54164357)　增加 W25Q64 状态寄存器写保护、虚拟 WP 引脚，以及 NOR 和 EEPROM 两种写保护机制的对照实验。
- [Build 22](https://github.com/JuneXue24/STM32F407-Studio/commit/7a46e1df9ce73b26b3c6f993a2ce8c5374ba3b25)　模拟 W25Q64 页写入耗时和区域保护，支持观察固件轮询 BUSY 及写入被拒的原因。
- [Build 21](https://github.com/JuneXue24/STM32F407-Studio/commit/cffb746fca8583155075571ae4a000795c6c974f)　新增 AT24C02、W25Q64 镜像查看、搜索、对比、导入备份和总线记录。修正同路径 BIN 替换校验及同一时刻的 SPI 事务定位。

## v0.9.6 · [正式发布](https://github.com/JuneXue24/STM32F407-Studio/releases/tag/v0.9.6)

- [Build 20](https://github.com/JuneXue24/STM32F407-Studio/commit/062e806d6fbbf186954008c5cf9921c7a394bfa0)　逻辑分析仪支持帧搜索、定位字节和逐位检查 SPI、I²C 采样边沿。修复转动视角后杜邦线投影刷新及启动检查等待问题。

## v0.9.5

- [Build 19](https://github.com/JuneXue24/STM32F407-Studio/commit/04da0b852b50fc9311566804db68f8d86eb398b9)　杜邦线入口常驻板卡顶部，信号名可定位 GPIO 位段。增加寄存器跟踪与历史对比，状态栏显示版本号。

## v0.9.4

- [Build 18](https://github.com/JuneXue24/STM32F407-Studio/commit/ba3a6f239e2cbb89ac0d5121b6b2c90de99b9a59)　三维板卡新增可切换的虚拟杜邦线，可按模块查看排针位置并悬停突出单路信号。

## v0.9.3

- [Build 17](https://github.com/JuneXue24/STM32F407-Studio/commit/833d725446b53662fcca0c3672125a065be0757a)　补充 ADC1 经 DMA2 Stream4 采集，增加两组 DMA 共 16 条流的监控和 SRAM 变化标记。

## v0.9.2

- [Build 16](https://github.com/JuneXue24/STM32F407-Studio/commit/872bfc9757293035599ab149d16facd4e1ba78cc)　增加可开关的中断时间轴，用 EXTI 嵌套实验观察抢占、返回和处理时间。

## v0.9.1

- [Build 15](https://github.com/JuneXue24/STM32F407-Studio/commit/88b18894d6b0287506cc6f431114d8d2e07eca9c)　P1、P2 排针悬停卡显示 GPIO、模块接线、PWM 和模拟源参数。

## v0.9.0

- [Build 14](https://github.com/JuneXue24/STM32F407-Studio/commit/b9b809ee9fc7a74098ffc52dbb63d0b650263525)　ADC 模拟源和波形使用同一虚拟时钟。加入微秒脉冲序列、模拟波形选择和自动冻结采集。
- [Build 13](https://github.com/JuneXue24/STM32F407-Studio/commit/043143340eacac14c3d2705a8b4437c5d05c8e31)　接通 ADC1 到 DMA2 Stream0，增加双通道实验、SRAM 历史、NVIC 诊断与数字脉冲。补充方向检查和固件中断计数。
- [Build 12](https://github.com/JuneXue24/STM32F407-Studio/commit/2b6c2adccd9d71e885e7d373661e925dc7a3f26e)　最低系统与 SDK 升到 macOS 27，恢复原生 Liquid Glass 控件，校验应用和验收程序的部署目标。
- [Build 11](https://github.com/JuneXue24/STM32F407-Studio/commit/769d058574692559df91d8302b6f69b0fcdd1cd6)　调整工作台导航。示波器和逻辑分析仪可选择白底黑线等高对比主题，并验证波形的实际绘制颜色。
- [Build 10](https://github.com/JuneXue24/STM32F407-Studio/commit/de2ff5b1b4181379f78ac3daf1bbeb88299010e9)　双串口常驻底部，支持放大与返回工作区。简化常用操作，恢复仪器专注布局，验证两路终端可同时显示。

## v0.8.0 · [正式发布](https://github.com/JuneXue24/STM32F407-Studio/releases/tag/v0.8.0)

- [Build 9](https://github.com/JuneXue24/STM32F407-Studio/commit/0bdde858c2b520d4c08188e0cbf067235f818389)　将课程配件整合到「我的模块」，共 13 类。新增实验工程、联动布局、引脚资源、寄存器检查和离线波形。修复窗口启动、未保存工程与固件引用保护。

## v0.7.0 · [正式发布](https://github.com/JuneXue24/STM32F407-Studio/releases/tag/v0.7.0)

- [Build 8](https://github.com/JuneXue24/STM32F407-Studio/commit/fbbaf7cb2c7d1b3a797de524ad01b78e947e34c5)　引入四通道示波器和 16 路逻辑分析仪、触发与导出。改进事件传输、环形缓冲覆盖提示及会话隔离，随包分发三维模型。

## v0.6.1 · [历史分发包](https://github.com/JuneXue24/STM32F407-Studio/raw/c431375b682cc41dc289d75670cd77e9ede89c84/dist/STM32F407-Studio-0.6.1-Mac.zip)

- [Build 7](https://github.com/JuneXue24/STM32F407-Studio/commit/c431375b682cc41dc289d75670cd77e9ede89c84)　采用深蓝底双层玻璃电路板应用图标。随后从原 Codex 项目迁移至独立仓库，保留已有版本源码与分发包。

## v0.6.0 · [历史分发包](https://github.com/JuneXue24/STM32F407-Studio/raw/2807c526971ecbdcfb3765e8ea3bfe0ea6676e6b/dist/STM32F407-Studio-0.6.0-Mac.zip)

- [Build 6](https://github.com/JuneXue24/STM32F407-Studio/commit/2807c526971ecbdcfb3765e8ea3bfe0ea6676e6b)　增加光敏电阻、MQ-2 可调模拟量及阈值输出，提供 ADC1 双通道扫描、EOC 中断和串口读数示例，加入应用图标。

## v0.5.0 · [历史分发包](https://github.com/JuneXue24/STM32F407-Studio/raw/61036c82c7caeaa5b994a83e5b961ba1291e0b3f/dist/STM32F407-Studio-0.5.0-Mac.zip)

- [Build 5](https://github.com/JuneXue24/STM32F407-Studio/commit/61036c82c7caeaa5b994a83e5b961ba1291e0b3f)　新增超声波测距、多实例共阳与共阴 RGB、位置与连续旋转舵机。支持分类搜索、批量添加、参数设置和 JSON 模板。

## 早期原型

以下里程碑依据[项目维护记录](AGENTS.md#版本与接线)整理。独立仓库的逐次构建记录始于 v0.5.0，早期三维能力按原记录合并列出。

- **v0.4**　增加左侧板卡与独立窗口、原理图电路页和首批五类外接模块。
- **v0.2–v0.3**　实现可翻转的三维板卡，提供离线 HTML 查看器和 GLB 模型。
- **v0.1**　建立 Mac 固件仿真控制台。

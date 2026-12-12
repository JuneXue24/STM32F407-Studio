# STM32F407 Studio v0.8.0 开发记录

2026-12-12，基于独立仓库 main 的 fbbaf7cb2c7d1b3a797de524ad01b78e947e34c5 开发。开发分支为 feature/v0.8.0-liquid-glass。

## 迁移与工作区

1. 核对旧数据。火焰、红外与旋转编码器原来只在内存中记录接线。将配置与校验提取至 LabCore，保留已有十类模板、LessonModules、XYDLesson 和 XYDTrace。
2. 备份 module-rack-v1 后验证并写入 module-rack-v2。三个新实例默认断开。新键存在即视为已迁移，包括用户主动删除全部模块的情形。损坏配置可从模块页导出修复。
3. 统一接线、运行时输入、虚拟时间和被动探针。引脚表展示占用者和常用复用关系。
4. 引入原生工具栏、三种布局、可隐藏导航及检查器，macOS 26 使用 SwiftUI 玻璃，旧系统使用 Material。
5. 工程包保存固件哈希、接线、布局、备注和仪器参数。分离两种仪器的显示设置，停止前归档原始波形。
6. 用 Source/VERSION 统一脚本与工作流版本，应用显示名改为 STM32F407 Studio，Bundle Identifier 保持不变。

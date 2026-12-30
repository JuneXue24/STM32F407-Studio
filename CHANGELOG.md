# STM32F407 Studio 更新日志

[下载最新版](https://github.com/JuneXue24/STM32F407-Studio/releases/latest) · [项目首页](README.md) · [中文手册](使用说明.md) · [比较 v1.0.0 与 main](https://github.com/JuneXue24/STM32F407-Studio/compare/v1.0.0...main)

按版本和构建号倒序排列。每个构建先概括用户可见的变化，缩进条目按开发顺序列出同一构建的实现、修复和发布记录。只有标为「正式发布」的版本有独立的 GitHub Release。早期压缩包保留在历史提交中。

## v1.1.1 · Build 211 · 2026-12-30 · Mac 开发分支，未发布

存储工程另存或恢复成功后，为 C02、C04A 和四种 W25Q 建立独立基线。分别显示每种型号首次取得采样时的启动输入与工程的差异，以及手动核对时的当前工作副本差异。工程格式仍为 SL01。

## v1.1.1 · Build 210 · 2026-12-30 · Mac 开发分支，未发布

首次开机历史新增「掉电后复查」和「跨启动有差异」筛选，可定位前一次同容量启动编号、差异字节数和首地址。Mac 原生联测同步核对启动报告、教学预期、实际状态、掉电反馈与工作副本。

## v1.1.1 · Build 209 · 2026-12-30 · Mac 开发分支，未发布

首次开机练习按启动前的合成记录和写保护预判结果，历史中对照实际状态码和字段。C02、C04A 各自对比上次输出与本次输入。FreeRTOS 入口可定位同一次启动的 PC5 和 NV400F 邻近事件。

## v1.1.1 · Build 208 · 2026-12-30 · Mac 开发分支，源码待验，未发布

- 首次开机练习可跨筛选选择 A/B，交换两列或只看差异，比较操作、介质、状态、掉电及总线读写等 15 项摘要。
- 分别列出忙时 NACK、地址 NACK 和写保护拦截。缺失值用横线显示，容量或启动条件不一致时提示判读限制。

## v1.1.1 · Build 207 · 2026-12-30 · Mac 开发分支，源码待验，未发布

- 启动历史保留 12 份采样摘要和固定基准，可选择任意两份、交换和按观测组对照。
- 启动历史可按告警、字段与相同参数筛选，按时间或序号对照两次暂停采样。已有 LCD 帧支持局部取色与变化统计。
- 时间轴单步自检与分步练习可回到同会话报告。七项指引按虚拟时刻列出最近通过时的读数，并区分操作前采样与额外记录。

### 分步练习

- 分步指引和两次通过对照增加模块读数。
- 读卡练习区分操作前暂停点与扫描后观察点。
- 观察指引可展开操作前后两次暂停读数。
- 练习指引切换两次通过记录与关联报告。
- 练习指引增加单项教学预期和时刻覆盖统计。
- 固定指引采样来源并隔离跨会话报告。
- 进度页推荐下一项分步练习与复习对照。
- 四个原生模块接入练习指引与采样对照菜单。
- 两次练习对照支持预期筛选和差异跳转。
- 按完整教学安排回查两次采样覆盖。
- 练习进度支持预览和另存合成复习摘要。
- 统一采样对照与复习摘要的同刻判定。
- 语音练习四种反馈按虚拟时刻对照。
- 区分语音反馈电平、逻辑忙闲与合成任务标记。
- 从语音分步对照打开同会话双报告。

### 输入时间轴

- 修复时间轴暂停后续播越过片段终点。
- 时间轴增加剩余预览时长换算。
- 时间轴片段支持有限次数重播。
- 预览并一次撤销时间轴片段复制与删除。
- 片段移动支持回查原步骤与衔接间隔。
- 编辑时间轴前提示单步报告匹配变化。
- 单步报告失配原因与同预设候选定位。
- 跨筛选选择两份单步报告对照。

### FreeRTOS 教学跟踪

- FreeRTOS 三类跟踪可分别保存查看位置。
- 跨类别浏览 FreeRTOS 书签与筛选摘要。
- 替换或移除教学跟踪时提示书签影响。
- FreeRTOS 历史可预览撤销与重做影响。
- 跟踪逐条对照按字段和场景筛选定位。
- 跟踪差量标明方向与时间和栈单位。
- 按数值变化方向筛选并循环定位最大差量。
- 跟踪预览对照互斥量与队列的双端节拍。
- 栈余量预览按深度与调用阶段对照。
- 任务切入预览区分缺失场景与首次切入差量。
- 导入前按同一场景对照两份任务切入跟踪。
- 同步跟踪可选任意观察点并记入书签。
- 同步教学跟踪支持跨筛选的 A/B 观察点对照。
- 同步 A/B 区间按任务汇总观察点与偏差。
- 分开预览与保存完整跟踪和 A/B 摘要。

- 统一同步观察点统计与摘要口径。

- 书签显示恢复前的查看设置差异。

- 书签跳转支持后退前进与来源失效处理。

- 载入跟踪前可查看书签明细并跳过对应类别。

### 独立 EEPROM 副本

- 从进度页选择已通过类别准备独立 EEPROM 副本。

- 练习副本区分核对来源并保留最近两次成功结果。

- 独立练习副本只读预览两种容量的完整布局。

- 在存储和进度窗口回查已核对副本的同类练习。

- 独立副本布局可按共同地址逐字节对照。

- 独立副本可先离线检查格式再选择冷启动回读。

- 分组显示副本输入与核对结果并标明另存来源。

- 最近两次成功副本可分别另存并提示即将移出。

- 首次开机练习保留跨操作的工作副本状态历史。

- 开机练习按介质、掉电反馈和内容变化筛选。

## v1.1.1 · Build 206 · 2026-12-30 · Mac 开发分支，源码待验，未发布

- 输入时间轴支持插入、复制、删除、固定时刻移动及间隔编辑。

- 合成练习支持片段播放、另存、预览合并、撤销重做和完整快照还原。
- 跟踪批选、目录与内置组合提供逐条预览、来源与单步恢复。可在本地另存统计摘要。

## v1.1.1 · Build 205 · 2026-12-30 · Mac 开发分支，源码待验，未发布

- 新增 FreeRTOS 教学目录预览。仅读取三份指定 CSV，确认后一起载入。缺文件或格式不符时保留原有跟踪。

- 支持选取至少两个场景对照，从首次切入节拍跳到原始序号，按节拍查找后续差异。

- 同一节拍的多条切入可并排展开、只看不同并跳回对应任务的原始记录。

- Mac 任务切入支持任务与节拍区间组合筛选，统一列表、定位、步进和同节拍计数。

- 任务切入窗口支持 A/B 标记、交换、节拍差和原序号回跳。

## v1.1.1 · Build 204 · 2026-12-29 · Mac 开发分支，未发布

- 切换教学跟踪或关闭重开面板时保留每类的查看状态。新记录成功载入后仅重置对应类别。
- 同步页可聚焦互斥量和队列区间，返回后恢复过滤。栈页支持同一深度的 PSP 与历史最小余量对照。
- FreeRTOS 教学跟踪新增正常同步、三处偏差和栈余量示例。同类示例不会覆盖已载入的 CSV。任务切入支持首末差异导航，从原始记录返回时保留差异位置。

## v1.1.1 · Build 203 · 2026-12-29 · Mac 开发分支，未发布

- 展开通过项可查看最近一次虚拟 CPU 采样。FreeRTOS 和语音入口表可按任一场景比较首次到达时间。任务切入对照可跳至同节拍内首个不同的序号。
- 新增「F401 分步练习进度」窗口，显示四个模块、七项自检和最近通过项。可直接进入对应练习或存储窗口。
- 练习回读与存储导入共用单个 .bin 文件选择设置。练习回读仍独立检查格式与虚拟 CPU 结果。

## v1.1.1 · Build 202 · 2026-12-29 · Mac 开发分支，未发布

- 已核对副本与本次最近通过的练习自动对照，区分不同模块和不同语音反馈模式。系统选取面板的确认按钮改为「回读」。
- F401 存储窗口可将四种分步练习的结果类别写入独立 EEPROM 副本，冷启动核对后另存。支持从文件或本地绝对路径回读。取消保留上一份已核对副本，当前存储工程不受影响。

## v1.1.1 · Build 201 · 2026-12-29 · Mac 开发分支，未发布

- 语音观察窗口新增「分步观察 BUSY」，可对照四种反馈模式下的 PC4 电平、模型事件、合成任务标记与超时结果。启动对照保留各暂停点数据。

## v1.1.1 · Build 200 · 2026-12-29 · Mac 开发分支，未发布

- F401 触摸键盘新增分步练习。可选 12 个单键或「7 + 9」，在一次启动内按下、保持、松开。报告和启动对照显示非零读取次数。

## v1.1.1 · Build 199 · 2026-12-29 · Mac 开发分支，未发布

- MFRC522 窗口新增放卡、移卡、再放卡练习。一次启动完成三次扫描，列出结果和 SPI3 事件。练习使用独立合成固件。

## v1.1.1 · Build 198 · 2026-12-29 · Mac 开发分支，未发布

- MG200 窗口新增三次手动按放练习，展示 PC0 检测时间和 USART6 应答。

## v1.1.1 · Build 197 · 2026-12-29 · Mac 开发分支，未发布

- 新增 F401 输入时间轴。可用六步示例预览四类合成输入，逐步检查最近预设，并将选中项单独交给匹配的内置自检冷启动。

## v1.1.1 · Build 196 · 2026-12-29 · Mac 开发分支，未发布

- 存储工程支持跨应用重启恢复，EEPROM 支持批量修改、撤销、异常预设与恢复默认练习。
- 分离 FreeRTOS 单文件和批量导入。语音窗口新增 BUSY 时长及首次入口对照。

## 2026-12-29 · Mac 原生 SmartLock 开发分支，未发布

- 「F401 启动对照…」区分 EEPROM、掉电和 W25Q 的提交参数与实际读写。存储、指纹、读卡和键盘窗口共用基准。PB4、PB3 各自显示复用匹配时间和匹配期间内部通道为高的时间。
- 「F401 FreeRTOS 观察…」包含同节拍切入示例，可在同一教学 CSV 中比较多种场景的切入节拍，逐处定位差异并跳回原序号。多选导入失败或取消时保留已有记录。
- 见 [Mac 原生复验入口](docs/smartlock/ACCEPTANCE.md#mac-原生复验入口)。版本号与构建号不变。

## 2026-12-28 · SmartLock 开发分支，未发布

- 「仿真 → F401 语音观察…」可核对 PC5 命令起点、PC4 模型反馈、末次采样和首次函数入口。可从「入口表…」导入本地六场景摘要。W25Q 可按扇区跳转并查看片尾。
- Mac 原生「F401 存储」窗口与主面板共用工作副本，支持两种 EEPROM、四种 W25Q 的连续冷启动、导入、另存和一次性 EEPROM 掉电。新增 64 字节网格、标志和示例记录定位、单字节编辑和内存对照。当前练习字节与上次冷启动结果分开显示。Xcode 27.3 通过 575 项测试，macOS 27.3 的 Debug 应用双外观冒烟检查已通过。
- [离线实验室](docs/smartlock/lessons.html)收录八项练习。可[生成教学包](docs/smartlock/README.md)，包含六份固定样例。
- AT24C02、AT24C04A 与四种容量 W25Q 支持显式保存和再次载入。可在[EEPROM 编辑器](docs/smartlock/eeprom.html)预览页写回绕和掉电，检查双副本冲突，在[W25Q 对照页](docs/smartlock/nor.html)检查分区和字节差异。
- 新增 MG200 错帧诊断、虚拟卡切换和触摸键盘练习，以及[任务切换、同步和栈观察](docs/smartlock/schedule.html)。独立示例使用合成数据。课程原始故障和 Mac 窗口见[待验收记录](next.md)。

## [v1.1.1 · Build 189](docs/releases/v1.1.1.md) · 2026-12-27 · 开发分支，未发布

- [离线时间轴](docs/smartlock/startup.html)可导入单次复用 CSV。支持按序号定位、缩放、平移和查看配置变化，截断的前段标为未知。与启动对照表分开保存本页状态。

- F401 面板和「详情」支持[导出复用 CSV](docs/smartlock/README.md#导出单次复用记录)。文件保留 PB4、PB3 最近 32 次变化的原始序号和时刻，另附全程汇总。命令行通过 `SMARTLOCK_MUX_CSV` 导出同一格式。
- 离线启动对照页支持比较两次运行的 PB4、PB3 复用时长。使用 `--mux-time` 导出 25 列摘要，原有 18 列和 20 列表格仍可读取。
- 新增 PB4、PB3 复用变化记录和「暂时切换 PB4 与 PB3 后恢复」实验。面板和命令行可查看切换时刻、全程匹配时长和匹配期间的定时器高电平时间。
- 新增 PB4、PB3 末态复用检查和三种合成固件。面板与命令行可区分复用匹配、GPIO 模式及 AF 选错。启动对照脚本支持 `--pins`，离线页兼容原有 18 列表格。
- 新增 F401 双定时器与串口自检。可直接对比持续输出和首次更新后关闭的状态，查看 TIM3、TIM2 边沿和 USART2 字节数。
- 支持在[离线对照页](docs/smartlock/startup.html)导入启动摘要，切换参照场景，比较首次进入函数的时间。

## [v1.1.0 · Build 188](docs/releases/v1.1.0.md) · 2026-12-27 · 主线源码

新增 XYD SmartLock 独立教学仿真。原有 Mac 下载包仍为 v1.0.0。下列功能可从 main 构建使用。

### 固件启动与观测

- 接入 NV400F 忙闲反馈，提供高忙、低忙、持续忙和无应答四组场景。支持 PC5 命令解码、手动 PC4 对照和波形导出，不输出音频。
- 支持观测带符号 AXF / ELF 的函数入口。新增同一对镜像的六场景启动对照和独立 FreeRTOS 调度实验。
- 新增 TIM3 CH1、TIM2 CH2 全程统计，记录边沿数、高电平时间与两路同时为高时间。USART2 只统计发送字节数。两项观测默认关闭。
- 在 Linux 上支持 SwiftPM 命令行工具与测试，修复非空工程目录替换、Renode 超时清理和监视器采样丢行问题。

### 板卡与外设

- SmartLock 新增 SPI1 外置 Flash 仿真。可选 W25Q16、W25Q32、W25Q64、W25Q128 或设备断开，查看 JEDEC 自检、页编程、扇区擦除和命令拒绝计数。U10 实物型号仍待核对。
- 支持 PA8 / PC9 软件 I²C 的 EEPROM 仿真。新增 AT24C04A、AT24C02、写保护和断开四种自检场景。可查看固件读取量、写入次数、写忙与地址无应答计数。
- 新增 CY8CMBR3116 键盘实验。可离线练习键码，也可让 F401 固件在 Renode 中轮询 I²C1，验证 12 键、双键同按和无应答。
- 新增 SPI3 的 MFRC522 单卡识别、读卡按键、事件 CSV 和四种固件自检场景。可与 MG200 同时挂接。
- 新增可选的 USART6 指纹模型、MG200 五种自检场景和逐字节 CSV 导出。支持对照命令不匹配、校验错误与超时。
- 新增 SPI2 屏幕采样、三维贴图和 PNG 导出。内置六色条自检逐点验证 57,600 个像素。
- 新增 V2.51 实板三维模型与 V2.3 图纸引脚查询，支持元件与 64 根 MCU 引脚选择。
- 独立加载 F401 AXF、ELF、Intel HEX，回读启动向量并采样 PB8/PB9、PA0、PC4、USART1/6。

### 验证范围

Linux Debug 与 Release 各通过 481 项 XCTest 和 81 项 Swift Testing。45 项无界面检查通过。原语音等待构建、macOS 原生界面与实板时序仍待验证。[操作说明](docs/smartlock/README.md) · [验收记录](docs/smartlock/ACCEPTANCE.md)

## [v1.0.0 · Build 187](docs/releases/v1.0.0.md) · 正式发布（Ad-Hoc 临时签名，未公证）

修正工业工程测试的固件定位，堵转触发时同步采集电源轨电压。修复工作台波形、回放、电源和万用表接口，统一离线自检路径。锁定已复核工作流，校验发布提交、制品摘要、签名和公证条件，补充发布记录反例测试。

推进 Phase 15「产品化与正式版」的 **v1.0.0 正式发布治理**：新增 `Source/Sources/LabCore/OfficialReleaseGovernance.swift`，实现 `.github/workflows/instruments.yml` 触发与不可变附件审计器（`WorkflowTriggerAuditor`，核查 `needs: mac`、`sha256sum --check`、`if ! gh release view` 防覆盖保护及发布后重新下载校验）、同提交同摘要守卫、发布页复测清单（`PostDownloadSmokeAudit`：摘要/签名/版本/启动/基本板卡/双板/综合台）及阻断应急策略（`BlockingIncidentPolicy`：标明受影响版本、提供前一稳定版与工程备份恢复方式、新版本修复且不覆盖旧附件）；新增 `OfficialReleaseGovernanceTests.swift` 与 `OfficialReleaseChecks.swift` 离线自检第 74 项（74 项 / 245 `PASS`）。

## [v0.99.0 · Build 186](docs/releases/v0.99.0.md) · Release Candidate（未公开发布）

推进 Phase 15「产品化与正式版」，进入 **Release Candidate 阶段（源码/依赖/打包脚本锁定、签名与公证真实性守卫、字节变更强制重验及零关键阻断门禁）**：新增 `Source/Sources/LabCore/ReleaseCandidateGovernance.swift`，实现 `ReleaseCandidateLockfile`（锁定提交、`Package.swift` 与 `Source/Scripts/package-app.sh` SHA-256、版本号、签名方式与候选包唯一摘要）、`CleanUnpackAudit`（全新目录解压校验签名/资源/样例固件/帮助文档/实际启动）及 `ReleaseCandidateGate`（严禁把本地签名写成已公证、零未关闭崩溃/数据损坏/关键仿真假通过、候选包字节变化自动使旧报告失效并要求生成新候选重验）；新增 `ReleaseCandidateGovernanceTests.swift` 与 `ReleaseCandidateChecks.swift` 离线自检第 73 项（73 项 / 244 `PASS`）。

## [v0.95.0 · Build 185](docs/releases/v0.95.0.md) · Beta（未公开发布）

推进 Phase 15「产品化与正式版」，进入 **Beta 阶段（功能冻结、独立候选包 SHA-256 清单治理、四类反馈隐私脱敏与安装/升级/回退/重开旧工程闭环验收）**：新增 `Source/Sources/LabCore/ReleaseBetaGovernance.swift`，实现 `CandidatePackageManifest`（SHA-256 清单与未授权/误标正式版阻断门禁）、`BetaFeedbackSanitizer`（按崩溃/数据损坏/仿真错误/界面问题分类，默认排除用户固件、源码、完整内存与绝对路径）、`BetaBlockerIssue`（阻断问题复现用例与复测证据强校验）及 `BetaUpgradeLifecycleVerifier`（全新安装、升级、撤回升级与重开旧工程闭环验证）；新增 `docs/releases/beta-feedback-template.md`、`ReleaseBetaGovernanceTests.swift` 与 `ReleaseBetaGovernanceChecks.swift` 离线自检第 72 项（72 项 / 243 `PASS`）。

## [v0.90.0 · Build 184](docs/releases/v0.90.0.md) · 开发中

推进 Phase 15「产品化与正式版」，完成 **全功能兼容测试（六维四层兼容矩阵、缺环境/失败防自动降通过门禁及七项专项复查）**：新增 `Source/Sources/LabCore/FullCompatibilityMatrix.swift`，按系统版本、架构、Renode、固件工具链、板型和工程版本建立核心全测与风险覆盖矩阵，严格区分 Linux 可移植检查、macOS 无界面测试、完整应用打包及有图形会话窗口验收四类层级；确保失败与缺环境绝不自动降为通过，并对旧工程迁移、上下电恢复、断点、副作用寄存器、丢包、跨板重放与长稳数据执行七项专项复查；新增 `FullCompatibilityMatrixTests.swift` 与 `FullCompatibilityMatrixChecks.swift` 离线自检第 71 项（71 项 / 242 `PASS`）。

## [v0.80.0 · Build 183](docs/releases/v0.80.0.md) · 开发中

推进 Phase 15「产品化与正式版」，完成 **教学实验与中文手册（9 大分类离线课程目录、独立故障判断与恢复练习、版本绑定及三类干净配置演练校验）**：新增 `Source/Sources/LabCore/TeachingCurriculum.swift`，按 GPIO、串口、定时器、ADC、DMA、存储、FreeRTOS、工业总线与综合项目组织 9 门课程，每课均完整包含目标、原理图定位、接线、源码与离线固件路径、编译方法、操作步骤、观察点、独立故障练习（含独立判断依据与恢复步骤）及答辩问题并绑定 `v0.80.0 · Build 183`；新增 `docs/teaching/README.md` 并在 `使用说明.md` 顶部补充入口；新增 `TeachingCurriculumTests.swift` 与 `TeachingCurriculumChecks.swift` 离线自检第 70 项（70 项 / 241 `PASS`）。

## [v0.70.0 · Build 182](docs/releases/v0.70.0.md) · 开发中

推进 Phase 15「产品化与正式版」，完成 **工程管理与实验模板中心（统一工程元数据、只读内置模板复制、原子版本迁移及异常完整恢复）**：扩展 `Source/Sources/LabCore/Projects/ProjectDocument.swift`，统一板型、固件引用、拓扑、同名介质隔离引用（`ProjectMediaRef`）、仪器预设、模板依赖（`TemplateDependency`）与新版本未知 JSON 字段保留（`ProjectUnknownJSONValue`）；新增 `Source/Sources/LabCore/Projects/ProjectTemplateCenter.swift`，实现 `ExperimentTemplateCenter`（5 套内置只读模板，完整性校验后复制到用户工程）与 `ProjectMigrationEngine`（同级临时目录、结构校验、原子替换，保留未知附加文件并在取消迁移、磁盘空间不足或模板损坏时保证原工程及介质字节级可恢复）；在 `ProjectStore.swift` 接入模板中心创建入口；新增 `ProjectTemplateCenterTests.swift` 与 `ProjectTemplateCenterChecks.swift` 离线自检第 69 项（69 项 / 240 `PASS`）。

## [v0.60.0 · Build 181](docs/releases/v0.60.0.md) · 开发中

推进 Phase 15「产品化与正式版」，完成 **性能与资源（五类工作负载基准协议、10% 退化与负载排查策略、采样一致性守卫及三项核心优化原语）**：新增 `Source/Sources/LabCore/PerformanceBenchmark.swift`，固化 `BenchmarkEnvironment`（Mac 型号/系统/架构/构建选项/负载）、五类标准工作负载（空载、单板、四板、16 路采集、综合台）与预热后至少 5 轮的中位数/P95 统计；实现 `BenchmarkRegressionPolicy`（退化超过 10% 触发调查并优先提示排查机器负载）、`BenchmarkFidelityGuard`（固件结果、协议序列与原始采样 SHA-256 一致性校验，严禁漏采提速），以及 `BoundedHistoryBuffer`（有界历史）、`SerializationCache`（版本号序列化缓存）和 `DirtyRegionTracker`（增量脏区重绘）三项优化原语；新增 `PerformanceBenchmarkTests.swift` 与 `PerformanceBenchmarkChecks.swift` 离线自检第 68 项（68 项 / 239 `PASS`）。

## [v0.50.0 · Build 180](docs/releases/v0.50.0.md) · 开发中

启动 Phase 15「产品化与正式版」，完成 **Liquid Glass 工作台（统一导航/告警/空状态、玻璃控制区与高对比数据实底策略、多窗口共享仿真采集不中断与偏好隔离）**：新增 `Source/Sources/LabCore/WorkbenchUIContract.swift`，建立 `WorkbenchMaterialPolicy`（导航/工具栏/检查器启用 Liquid Glass 并支持降低透明度、增强对比度实底回退与减少动态效果停用过渡；波形、寄存器、串口日志始终保持高对比实底）、`WorkbenchAlert` / `WorkbenchEmptyStateSpec` 统一模型、`WorkbenchKeyboardNavigation`、`WorkbenchResponsiveLayout`、`WorkbenchWindowCoordinator`（主窗口与独立仪器窗口复用同一仿真会话，开关重连不中断采集）及 `WorkbenchPreferenceGuard`（校验测试脚本不改写用户主题与快捷键）；升级 `DesignSystem/StudioTheme.swift`（新增 `.studioDataSurface()`、`StudioAlertBanner`、`StudioEmptyState`）、`VirtualLabApp.swift`、`WorkspaceView.swift` 与 `WorkspaceCheck.swift`；新增 `WorkbenchUIContractTests.swift` 与 `WorkbenchUIChecks.swift` 离线自检第 67 项（67 项 / 238 `PASS`）。

## [v0.43.3 · Build 179](docs/releases/v0.43.3.md) · 开发中

完成 Phase 14「IndustrialEdge-F407-Pro 完整项目仿真」收官，实现 **长稳测试（30 分钟基线冻结阈值、8 小时/24 小时虚拟耐久与宿主窗口稳定性、固定随机种子分段轮转日志及失败复现包）**：新增 `Source/Sources/LabCore/Projects/IndustrialEdgeEndurance.swift`，支持 30 分钟虚拟检查、8 小时与 24 小时虚拟耐久及宿主真实时间内存与窗口稳定性测试；采用 SplitMix64 固定随机种子（`IndustrialEdgeSeededRNG`）与 `ENDURANCE_XXXX.LOG` 分段轮转日志，周期采集内存、句柄、队列深度、控制超期与断线恢复次数；由 30 分钟短测基线自动冻结内存与时延阈值（`IndustrialEdgeEnduranceThresholds.freeze(from:)`），分别记录虚拟时长、墙钟耗时与加速比并验收无崩溃、无无法解释数据缺口与无非预期复位；失败复现包 `IndustrialEdgeEnduranceFailureBundle` 完整保留输入种子、首个差异、前后事件与固件 SHA-256 摘要；新增 `IndustrialEdgeEnduranceTests.swift` 与 `IndustrialEdgeEnduranceChecks.swift` 离线自检第 66 项（66 项 / 237 `PASS`）。

## [v0.43.2 · Build 178](docs/releases/v0.43.2.md) · 开发中

推进 Phase 14「IndustrialEdge-F407-Pro 完整项目仿真」，完成 **故障注入与自动恢复（复用六类故障、可保存方案与双故障按序叠加、独立临时机架六步生命周期与锁存故障防自清守卫）**：新增 `Source/Sources/LabCore/Projects/IndustrialEdgeFaultRecovery.swift`，复用 `IndustrialTrial.swift` 的机械偏心、电机堵转、MQTT 异常断线、PLC 忙、PLC 丢包和 PLC 响应协议 ID 错误六类故障；支持可保存 JSON 的注入时刻、持续时间、恢复条件与预期反应（`IndustrialEdgeFaultRecoveryPlan`）及指定顺序叠加两种故障；每次从独立临时机架（`IndustrialEdgeTemporaryRack`）开始并完整经历基线、注入、检测、处置、撤销和恢复六步，逐项核对告警、重试间隔、控制状态与数据完整性，严格拦截需要人工复位的锁存故障在撤销注入时自动清除；新增 `IndustrialEdgeFaultRecoveryTests.swift` 与 `IndustrialEdgeFaultRecoveryChecks.swift` 离线自检第 65 项（65 项 / 236 `PASS`）。

## [v0.43.1 · Build 177](docs/releases/v0.43.1.md) · 开发中

推进 Phase 14「IndustrialEdge-F407-Pro 完整项目仿真」，完成 **断网、重连和掉电补传（持久队列、先落盘后入待发、提交游标、重启扫描有效尾部、跨重启唯一业务键与 T0–T4 固定输入验收）**：新增 `Source/Sources/LabCore/Projects/IndustrialEdgeBackfillQueue.swift`，升级断网缓存为带 CRC-32 校验的持久队列（`IndustrialEdgeBackfillMedia`），严格遵守先落盘后纳入待发、收到确认后推进提交游标、重启扫描有效尾部恢复未确认队列且绝不复用序号，消费端账本 `IndustrialEdgeBackfillReceiverLedger` 按跨重启唯一业务键去重；`IndustrialEdgeBackfillScenarioRunner.runCanonicalT0ToT4()` 逐步骤保存介质快照、固件日志与接收端账本并覆盖重复重启，完整验证 T0–T4（A 确认、断网落盘 B/C/D、重载恢复不复用序号、B 丢失确认重传去重、补传及产生 E 后 A–E 全量对账待发归零）；新增 `IndustrialEdgeBackfillTests.swift` 与 `IndustrialEdgeBackfillChecks.swift` 离线自检第 64 项（64 项 / 235 `PASS`）。

## [v0.43.0 · Build 176](docs/releases/v0.43.0.md) · 开发中

推进 Phase 14「IndustrialEdge-F407-Pro 完整项目仿真」，完成 **MQTT 数据上报（固件连接/发布/确认/重试关联、项目主题与兼容主题、独立对端到达账本及“已发送不等于已接收”守卫）**：新增 `Source/Sources/LabCore/Projects/IndustrialEdgeMQTTReporting.swift`，完整记录设备 ID、业务序号、会话 ID 与消息 ID 对应关系，默认按项目配置主题上报并保留 `stm32/telemetry/motor` 兼容测试；严格区分本地入队、传输层 `PUBACK` 确认与独立对端账本 `IndustrialEdgeMQTTPeerLedger` 的业务处理，验证首次连接与持续上报、断线重连新会话续传、确认延后触发 `DUP=1` 重复投递与业务键去重，以及面板显示“已发送”但缺少对端到达证据时强制拦截（`.panelSentWithoutPeerEvidence`）；新增 `IndustrialEdgeMQTTReportingTests.swift` 与 `IndustrialEdgeMQTTReportingChecks.swift` 离线自检第 63 项（63 项 / 234 `PASS`）。

## [v0.42.5 · Build 175](docs/releases/v0.42.5.md) · 开发中

推进 Phase 14「IndustrialEdge-F407-Pro 完整项目仿真」，完成 **CAN 与 RS485 并行通信（统一信号缩放/字节序/版本表、Modbus RTU 与 TCP 帧封装区分、序号与受控单样本窗对齐及单路断连隔离）**：新增 `Source/Sources/LabCore/Projects/IndustrialEdgeParallelComms.swift`，为转速、电流、温度、振动和故障位建立统一单位、符号、缩放、字节序及版本表（`IndustrialEdgeSignalSchema` v1）；保留示例 CAN `0x321` 与 PLC `HR16–19` 对照并定义实际固件 CAN `0x322` 与 RS485 `HR0–HR5` 寄存器表，严格区分 Modbus RTU（无 MBAP + 尾部 CRC-16）与 Modbus TCP（7B MBAP + 无尾部 CRC-16）帧封装；支持按采样序号及受控单样本窗口跨通道比对（含负值），断开 CAN 或 RS485 任意一路时另一路保持正常并报告故障来源；新增 `IndustrialEdgeParallelCommsTests.swift` 与 `IndustrialEdgeParallelCommsChecks.swift` 离线自检第 62 项（62 项 / 233 `PASS`）。

## [v0.42.4 · Build 174](docs/releases/v0.42.4.md) · 开发中

推进 Phase 14「IndustrialEdge-F407-Pro 完整项目仿真」，完成 **SD 卡数据记录（含版本/设备/启动代次/序号/时间/载荷/CRC-32 的分段提交记录、四类独立丢失统计、跨扇区/跨文件/写满/拔卡重挂载逐条对账与控制任务零阻塞）**：新增 `Source/Sources/LabCore/Projects/IndustrialEdgeSDLogging.swift`，支持分段非阻塞写盘并追踪 `lastCommittedPosition`（文件/偏移/扇区/序号/启动代次），独立统计 `bufferFull`、`writeFailure`、`outOfSpace` 与 `uncommittedTailDiscarded` 四类丢失及逐条原因；通过 `IndustrialEdgeSDLogReconciler` 与 `IndustrialEdgeSDLoggingScenarioRunner` 验收跨 512 B 扇区与多文件轮转、写满与背压、拔卡丢弃未提交尾部并重挂载后已确认记录 100% 完好、且记录失败不阻塞控制任务；新增 `IndustrialEdgeSDLoggingTests.swift` 与 `IndustrialEdgeSDLoggingChecks.swift` 离线自检第 61 项（61 项 / 232 `PASS`）。

## [v0.42.3 · Build 173](docs/releases/v0.42.3.md) · 开发中

推进 Phase 14「IndustrialEdge-F407-Pro 完整项目仿真」，完成 **电机闭环控制（复用 v0.33.1 编码器路由与固定负载曲线、共享时间基准三任务联动、堵转锁存/释放保锁/人工复位重启次序与固件暂停零 PID 更新）**：新增 `Source/Sources/LabCore/Projects/IndustrialEdgeMotorControl.swift`，将控制/采集/报警周期、PID 参数、堵转保护阈值、复位策略与 `50 -> 150 mN·m` 固定负载曲线统一纳入测试配置 `IndustrialEdgeMotorControlConfig` 并复用 `MotorEncoderTimerRoute`/`MotorPIDSample`/`MotorPIDAnalyzer`；保证采集、控制与报警任务共享同一单调虚拟时间基准，验证正常启动（150 RPM）与阶跃（200 RPM）收敛、堵转过流立即锁存切输出（`duty=0`）、未解除堵转拒收复位、释放堵转不自动消警、人工复位按序重启，以及固件暂停后软件 PID 更新次数严格冻结；新增 `IndustrialEdgeMotorControlTests.swift` 与 `IndustrialEdgeMotorControlChecks.swift` 离线自检第 60 项（60 项 / 231 `PASS`）。

## [v0.42.2 · Build 172](docs/releases/v0.42.2.md) · 开发中

推进 Phase 14「IndustrialEdge-F407-Pro 完整项目仿真」，完成 **多传感器周期采集（固定虚拟时刻输入、样本/总线/队列关联、多速率时间窗对齐与防伪零值故障保护）**：新增 `Source/Sources/LabCore/Projects/IndustrialEdgeMultiSensor.swift`，支持 `TMP102`（50 ms）、`ADXL345`（20 ms）、`INA219`（40 ms）与分压采样通道（100 ms）四路多速率传感器按固定虚拟时刻注入输入变化，记录样本序号、时间、原始值、换算值、有效/离线标志并一对一关联总线事件与业务队列消息；采用 `20 ms` 时间窗对齐多速率数据并保留未更新通道的原始采集时间，超期自动标记 `isStale`；实现 `IndustrialEdgeMultiSensorMonitor` 核对周期、缺样、过期、离线及拦截伪零值泄露（离线/故障严格保持 `rawValue/convertedValue == nil`），并在单设备离线与恢复场景下保证其余传感器按计划运行；新增 `IndustrialEdgeMultiSensorTests.swift` 与 `IndustrialEdgeMultiSensorChecks.swift` 离线自检第 59 项（59 项 / 230 `PASS`）。

## [v0.42.1 · Build 171](docs/releases/v0.42.1.md) · 开发中

推进 Phase 14「IndustrialEdge-F407-Pro 完整项目仿真」，完成 **FreeRTOS 多任务（职责映射、队列绑定、稳态/慢消费者/超时场景与防空转拦截）**：新增 `Source/Sources/LabCore/Projects/IndustrialEdgeRTOS.swift`，映射采集、控制、存储、通信和监控五类任务职责（`IndustrialEdgeRTOSTopology` 5 任务 / 3 队列）并记录创建、执行、心跳、等待、唤醒、超期与队列峰值事件；实现 `IndustrialEdgeRTOSMonitor` 严格拦截任务存在但从未运行（`.taskNeverRan`），检测沉默超时（`.taskTimeout`）、截止时间超期（`.deadlineMissed`）、队列积压（`.queueBacklog`）、关键任务受阻（`.criticalTaskBlocked`）与缺失队列绑定（`.missingQueueBinding`）；内置确定性场景运行器 `IndustrialEdgeRTOSScenarioRunner` 覆盖稳定负载、冻结慢消费者与任务超时三类场景，并平衡 `Task_Comm`/`Task_Storage` 至 `20 ms` 周期消除稳态积压；新增 `IndustrialEdgeRTOSTests.swift` 与 `IndustrialEdgeRTOSChecks.swift` 离线自检第 58 项（58 项 / 229 `PASS`）。

## [v0.42.0 · Build 170](docs/releases/v0.42.0.md) · 开发中

开启 Phase 14「IndustrialEdge-F407-Pro 完整项目仿真」，完成 **真实项目固件接入（模式分离、引脚与外设映射差异表、装载前门禁、最小可验证子工程与初始化里程碑身份核验）**：保留原有 `IndustrialEdge.swift` 示例回显与工作台模型联动为教学模式（`IndustrialEdgeRunMode.teachingDemo`），新增 `Source/Sources/LabCore/Projects/IndustrialEdgeProject.swift` 建立项目固件模式（`projectFirmware`）、完整构建记录（`IndustrialEdgeBuildRecord`：项目版本、芯片、启动文件、链接布局、时钟、驱动库、编译命令与上游完整固件阻塞原因）、IndustrialEdge-F407-Pro 对照信盈达 F407 的引脚/外设映射差异表与 15 项必需设备清单（`IndustrialEdgeBoardAdaptationManifest`）；实现 `IndustrialEdgeProjectPreflight` 装载前全检（严格拦截缺固件、禁止 `board-fixture.elf` 冒充替代、错板型 F103、向量/内存越界与缺设备）与 `IndustrialEdgeIdentityVerifier`（核验 SRAM `0x20000000` 身份遥测与 USART2 项目横幅）；新增并编译真实 Cortex-M4 最小可验证子工程 `Source/Firmware/industrialedge-project-min.c/.elf`；扩展 `IndustrialEdge.swift`（`IndustrialEdgeProjectRunner.runProjectFirmwareEntry`）与 `IndustrialPane.swift` 独立项目固件入口及板级差异表弹窗；新增 `IndustrialEdgeProjectTests.swift` 单元测试与 `IndustrialEdgeProjectChecks.swift` 离线自检第 57 项（57 项 / 228 `PASS`）。

## [v0.41.3 · Build 169](docs/releases/v0.41.3.md) · 开发中

完成 Phase 13「高级仪器、测量与数据流」收官，实现 **自动测量和实验报告（只读导出、确定性一致、四类异常分呈与本机私有路径脱敏）**：新增 `Source/Sources/LabCore/ExperimentReport.swift`，涵盖 10 项带显式公式与单位的自动测量指标（`MeasurementMetricKind`）、固件摘要、接线、输入、触发条件、期望区间与实测值表、按四类状态独立呈现的异常汇总（`missingChannel` 缺少通道、`signalTruncated` 信号截断、`outOfTolerance` 超出容差、`notComputable` 无法计算）及带 SHA-256 摘要的 CSV/VCD/PNG 证据链接；通过分离 `ExperimentReportMetadata`（生成时间等元数据）与 `ExperimentReportBody` 确保同一捕获连续导出除元数据外逐字节一致；`ReportPathSanitizer` 默认去除 macOS/Linux/Windows 本机私有路径；`TraceExport.swift` 新增只读 `TraceArchive.exportFrame(_:format:sources:to:)` 供实验报告与离线回放复用 CSV/VCD 导出，绝不推进 MCU 或修改原捕获；`InstrumentModel.swift` 与 `InstrumentsView.swift` 在「导出」菜单接入「实验报告 (.md + .json)」；新增 `ExperimentReportTests.swift` 单元测试与 `ExperimentReportChecks.swift` 离线自检第 56 项（56 项 / 227 `PASS`）。

## [v0.41.2 · Build 168](docs/releases/v0.41.2.md) · 开发中

推进 Phase 13「高级仪器、测量与数据流」，完成 **录制与离线回放（v2 分块捕获包原子写盘、尾部截断恢复、旧格式 v1 兼容与只读离线回放）**：新增 `Source/Sources/LabCore/CaptureBundle.swift`，设计带格式版本的 `.stm32cap`（v2）分块捕获包，包含通道表（`CaptureChannelEntry`）、时间单位（`CaptureTimeUnit`）、分块索引（`CaptureChunkIndexEntry`）、数据来源（`CaptureDataOrigin`）、事件、缺口（`CaptureGapRecord`）与双层校验（逐块 CRC-32 + 整包事件流 SHA-256）；`CaptureBundleWriter` 流式分块写入隐藏临时文件后原子提交，`TraceArchive.saveCaptureBundle` 衔接既有采集归档；`CaptureBundleReader` 自动识别 v2 捕获包与旧版 v1 `trace.bin`（100% 保留旧格式读取能力），并在文件尾部截断或末块损坏时仅恢复校验通过的完整块、追加 `.tailTruncated` 缺口与明确告警提示；新增 `OfflineReplaySession` 与 `ReplayExecutionMode` 严格区分「离线波形回放（只读 · 不执行固件 / 无需 Renode）」与「实时固件执行」，支持时间/触发点/分块跳转、倍速推进与只读示波器测量和协议解码；更新 `InstrumentModel.swift` 与 `InstrumentsView.swift` 接入捕获包保存、打开离线录制与顶部离线只读回放控制条；新增 `CaptureBundleTests.swift` 4 项单元测试及 `CaptureBundleChecks.swift` 离线自检第 55 项（55 项 / 226 `PASS`）。

## [v0.41.1 · Build 167](docs/releases/v0.41.1.md) · 开发中

推进 Phase 13「高级仪器、测量与数据流」，完成 **多仪器同步触发（统一时间窗冻结、主触发事件 ID、采样偏移与跨源分辨率预算守卫）**：新增 `Source/Sources/LabCore/SyncTriggerCoordinator.swift`，基于 v0.39 `RenodeSyncConfiguration` 统一虚拟时间定义触发源（`SyncTriggerSource`：模拟阈值/数字边沿/协议帧/电源事件/总线事件）、触发条件（`SyncTriggerCondition`）、预触发长度、抑止时间、超时与结束策略（`SyncTriggerEndPolicy`：单次冻结/自动重装/手动停止）；通过单一采集协调对象 `SyncCaptureCoordinator` 维护带偏移补偿的跨仪器统一时间线缓冲，原子冻结示波器、逻辑分析仪、协议解码、虚拟电源与总线事件流的相同时间窗（`SyncTriggerFrozenCapture`），持久化保存 `masterTriggerEventID`、各路 `channelOffsets`、报告时间分辨率预算 `timeResolutionBudgetNS` 与实测最大对齐误差，并提供 `sliceTraceFrame` 同窗裁剪；支持未触发超时、自动重装重复触发（含 `holdoffNS` 抑止）与手动取消后的清洁恢复；内置端到端电机堵转验收场景 `SyncMotorStallScenario`（真实复用 `VirtualPowerSupplyEngine`、`DCMotorPreset.ga25_370`、`TraceProtocolSampleGenerator`、`TraceDecoder.canFromLine` 与 `MultiMCUSyncTimeEngine`），验证「堵转电流变化 < TB6612 控制动作 < CAN 0x180 报警」多视图相对顺序且跨采样源对齐误差不超过分辨率预算；向后兼容扩展 `ProjectDocument.swift`（`syncTriggerEnabled`/`syncPreTriggerPercent`/`syncEndPolicy`）及 `InstrumentModel.swift`/`InstrumentsView.swift`（「同步触发」弹窗）；新增 `SyncTriggerTests.swift` 6 项单元测试及 `SyncTriggerChecks.swift` 离线自检第 54 项（54 项 / 225 `PASS`）。

## [v0.41.0 · Build 166](docs/releases/v0.41.0.md) · 开发中

推进 Phase 13「高级仪器、测量与数据流」，完成 **CAN、Modbus（RTU / TCP）与 I²S 协议解码（来源区分、证据不足守卫与原始区间定位）**：扩展 `Source/Sources/LabCore/TraceDecode.swift` 新增 `TraceDecodeProvenance`（线级信号 / 模型事务）、`TraceEvidenceStatus`、`TraceVerificationSummary`（显式拆解 CRC、填充位与物理层时序核验状态）以及 `TraceAnnotation` 向后兼容扩展字段；实现 `canFromLine`/`canFromTransactions`（标准/扩展 ID、RTR/IDE、DLC、载荷、真实去填充与 CRC-15 校验）、`modbusRTUFromUART`/`modbusRTUFromBus`/`modbusRTUFromBytes`（站号、功能码、数据、异常响应与 CRC-16 校验，含截断帧与长度守卫）、`modbusTCPFromBus`/`modbusTCPFromData`/`modbusTCPFromStream`（7 字节 MBAP 事务头与 PDU/异常响应）及 `i2sFromLine`/`i2sFromTransactions`（依据 BCK/WS 声道边界还原左右声道样本，支持 Philips 延迟与左右声道互换），并新增独立线级样本生成器 `TraceProtocolSampleGenerator`；在模型事务或缺少物理层依据时明确标为「证据不足」，绝不宣称验证 CRC、填充位或物理层时序；扩展 `ProjectDocument.swift`（向后兼容新增 `canBitrate`/`i2sWordBits`/`i2sPhilipsDelay`/`i2sSwapChannels`）与 `InstrumentModel.swift`/`FrameBrowser.swift`/`InstrumentsView.swift` 接入四类协议、来源徽章、校验详情搜索与点击报文定位原始区间；新增 `ProtocolDecodeTests.swift` 单元测试及 `ProtocolDecodeChecks.swift` 离线自检第 53 项（53 项 / 224 `PASS`）。

## [v0.40.4 · Build 165](docs/releases/v0.40.4.md) · 开发中

推进 Phase 13「高级仪器、测量与数据流」，完成 **虚拟可调电源（设定电压斜坡、限流/欠压/过流日志、上电恢复策略、网络供电域与支路隔离）**：扩展 `Source/Sources/LabCore/Modules/DCPowerSupplyConfiguration.swift` 新增 `PowerSupplyRecoveryPolicy`（`immediate` / `softRamp` / `manualResetRequired`）及向后兼容的 `rampRateMVPerMS`、`underVoltageThresholdMV`、`recoveryPolicy`、`boundNetName` 配置与校验，100% 保留原有 `DCPowerSupplyModel` 与 14 字段 `DCPowerSupplySnapshot`；新增 `Source/Sources/LabCore/VirtualPowerSupply.swift`（`PowerDomainDeviceKind`、`PowerDomainMCUResetClaim`、`PowerDomainBranch`、`PowerDomainBranchRuntime`、`PowerSupplyEventKind`、`PowerSupplyLogEntry`、`VirtualPowerSupplyState` 与 `VirtualPowerSupplyEngine`），复用 `DCPowerSupplyModel` 与 `DCMotorModel` 实现逐步加载联动电机降速/滑行、斜坡/欠压/CC/OCP 虚拟时间戳日志、三种上电恢复策略、按网络绑定的供电域与支路断开不清空其他设备持久状态，并明确未接入供电模型的 MCU 绝不自动声称发生欠压复位（BOR）；复用并升级 `Source/Sources/VirtualLab/DCPowerSupplyCard.swift` 接入斜坡/欠压/网络/恢复策略配置、状态徽章、手动确认上电横幅及供电域支路与电源日志面板；新增 `VirtualPowerSupplyTests.swift` 5 项单元测试及离线自检第 52 项（52 项 / 223 `PASS`）。

## [v0.40.3 · Build 164](docs/releases/v0.40.3.md) · 开发中

推进 Phase 13「高级仪器、测量与数据流」，完成 **虚拟数字万用表（直流电压、明确支路直流电流、已知采样窗口 RMS、无源网络等效电阻与独立诊断状态）**：新增 `Source/Sources/LabCore/DigitalMultimeter.swift`，提供 `DMMMeasurementMode`/`DMMRMSCoupling`/`DMMRange`/`DMMProbePair`（支持探头交换与符号翻转）、`DMMReadingStatus`（明确区分 `valid`、`floating` 悬空、`overRange` 超量程、`missingReference` 缺参考点、`unsupported` 不支持与 `noSolvableCircuit` 无解电路，非合法状态恒不输出 `0 Ω` 或 `0 A`）、`DMMPassiveNetwork`（连通分量高斯消元节点电导求解并拦截带电网络）、`DMMCircuitContext`（适配电源、分压、INA219/INA180 快照与节点）、`DigitalMultimeter`（复用 `TraceFrame.measureScope` 计算采样窗口总 RMS 与交流 RMS）与 `DMMFormatter`/`DMMVerificationComparison`；新增独立窗口 `Source/Sources/VirtualLab/MultimeterWindow.swift`，并在 `VirtualLabApp.swift` 与 `InstrumentsView.swift` 接入窗口注册与「万用表」入口；新增 `DigitalMultimeterTests.swift` 5 项单元测试及离线自检第 51 项（51 项 / 222 `PASS`）。

## [v0.40.2 · Build 163](docs/releases/v0.40.2.md) · 开发中

推进 Phase 13「高级仪器、测量与数据流」，完成 **信号发生器 2.0（扫频、相位、偏置、突发序列、CSV 导入、双域电气约束与停止恢复）**：扩展 `Source/Sources/LabCore/SignalGenerator.swift`，在 100% 保留 `WaveSettings`、`LabSession.configureWave` 与 `LabSession.captureBurst` 兼容的基础上新增 `GeneratorAnalogSpec`、`GeneratorSweepSpec`（线性/对数连续相位积分）、`GeneratorAnalogBurstSpec`/`GeneratorDigitalBurstSpec`、`GeneratorCSVParser`/`GeneratorCSVWaveform`、`VirtualSignalGeneratorEngine`（虚拟时间推进、0–3300 mV 模拟范围与推挽/开漏争用拦截、停止或取消原子恢复接入前状态且零遗留事件）、`GeneratorVerificationComparison`（ADC 12-bit 与 TIM 捕获周期对照）及 `LabSession.configureExtendedAnalogGenerator`/`runDigitalGeneratorBurst`；升级 `XYDTrace.cs` 中 `XYDWave` 新增 `ConfigureExtended`/`ConfigureSweep`/`LoadCustomSamples` 并保持旧 `Configure` 兼容；升级 `WaveControls.swift` 与 `GeneratorWindow.swift` 接入相位、偏置/峰峰值、扫频、突发、CSV 导入与扩展波形预览；新增 `SignalGeneratorTests.swift` 5 项单元测试及离线自检第 50 项（50 项 / 221 `PASS`）。

## [v0.40.1 · Build 162](docs/releases/v0.40.1.md) · 开发中

推进 Phase 13「高级仪器、测量与数据流」，完成 **逻辑分析仪 2.0（16 路时间戳+变化位掩码存储、时间块索引加速、通道分组与总线数值、边沿搜索、脉宽筛选、多条件触发与防跨缺口合成脉冲）**：新增 `Source/Sources/LabCore/LogicAnalyzer.swift`（`LogicMaskTransition`、`LogicTimeBlock`、`LogicLostRange`、`LogicChannelGroup`/`LogicBusSegment`、`LogicEdgeHit`、`LogicPulseFilter`/`LogicFilteredPulse`、`LogicMultiTriggerCondition`/`LogicTriggerMatch` 及缺口感知 IEEE 1364 `exportVCD(groups:)`），同一时间戳多路翻转自动合并、时间块预聚合加速长时定位并显式报告缓冲溢出与采集丢失区间（严禁跨缺口合成脉冲）；`ProjectDocument` 新增向后兼容的 `InstrumentSettings.logicGroups`（最多 8 组）；`InstrumentModel` 接入 `logicStore` 与 `jumpToTime`，`PulseBrowser` 升级支持脉宽范围/极性筛选、丢失区间告警与跨块标识，新增 `LogicAnalysisPopover.swift` 并接入 `InstrumentsView` 逻辑导航栏；新增 `LogicAnalyzerTests.swift` 5 项单元测试及离线自检第 49 项（49 项 / 220 `PASS`）。

## [v0.40.0 · Build 161](docs/releases/v0.40.0.md) · 开发中

开启 Phase 13「高级仪器、测量与数据流」，完成 **示波器 2.0（固定采集批次与同批次全量重算、显式缺口/覆盖诊断、按像素包络降采样与统一时间区间加权测量）**：`TraceArchive`/`LabSession` 新增 `fullFrame()`/`fullTraceFrame()`，`InstrumentModel` 引入 `captureBatchID`、锁定测量窗口与过期异步结果丢弃机制；`ScopeAnalysis.swift` 新增 `ScopeDataGapReason`/`ScopeWindowIntegrity`（严禁对缺失区间补零或桥接）、`ScopeDisplayDecimator`（按像素时间桶保留 `first`/`min`/`max`/`last` 与窄脉冲标注，确保 1 s 窗口内 2 µs 脉冲在 `320/960/1920` px 下可见）、`ScopeSignalOriginKind`（区分模拟电压与 GPIO 逻辑位）及 `ScopeMeasurement`（统一时间区间加权，区分总 RMS AC+DC 与交流 RMS，支持 `probeAttenuation` 且平移仅影响绘图，单脉冲/直流禁用周期类测量而不显示伪造 `0 Hz`）；`ProjectDocument` 新增向后兼容的 `probeAttenuation` 与 `scopeEnvelopeDecimation`，`TracePlot`/`InstrumentsView` 接入包络降采样、缺口阴影、旧折线切换、衰减倍率选择与覆盖起点提示；新增 `ScopeAnalysisTests` 5 项测试、`--instrument-benchmark` 全量重算与多宽度降采样校验及离线自检第 48 项（48 项 / 219 `PASS`）。

## [v0.39.0 · Build 160](docs/releases/v0.39.0.md) · 开发中

统一多 MCU 虚拟时间、单节点步进与冷启动重放。[复验记录](docs/releases/v0.39.0.md) 列出实际验证范围与复现边界。

- 修复 F103 平台装载、单步时对端误运行、复位后停在 WFI 及 CAN 邮箱未广播。同步步进遵循所设量子，重放逐轮检查真实双板握手和终态。
- 四节点模型检查板型与角色、引脚、CRC 和重放条件。单轮输入不再判定为重放成功。
- 修复 SPI、ADC、SDIO/FAT16、Flash 断电验证、网络扩展加载及 I²S 双缓冲与双音验证。
- 修正 F103 排针、调试器寄存器和指令检查。按当前 TIM4 时钟重建 50 kHz 仪器压力测试固件。

## [v0.38.4 · Build 159](docs/releases/v0.38.4.md) · 开发中

推进 Phase 12「多板型深化与扩展」，完成 **多 MCU I²C 和 SPI（双板型从机能力矩阵与启动前门禁、独立 I²C/SPI 跨机网络、单主 MMIO 剥离与全异常验收）**：新增 `Source/Sources/LabCore/Projects/MultiMCUI2CSPI.swift`，优先明确 `STM32F407` 与 `STM32F103` 的从机支持边界（`MultiMCUSlaveCapabilityMatrix`），对未支持的 I²C（10-bit 地址、OAR2 双地址、General Call、SMBus Alert）与 SPI（16-bit 帧、TI 同步帧、NSS 脉冲、硬件 CRC、单线双向半双工）从机模式在启动前通过 `MultiMCUSlaveCapabilityError` 显式拦截告知、绝不静默降级；分别建立独立的多 MCU I²C 仿真器（`MultiMCUI2CNetworkSimulator`，覆盖单主多从、开漏双线 `MultiMCUI2COpenDrainLine`、7-bit 地址应答/NACK、Repeated START、可选时钟拉伸、重复地址冲突与主从递增数据缓冲区/抓包三方核对）与独立的多 MCU SPI 仿真器（`MultiMCUSPINetworkSimulator`，显式绑定 SCK/MOSI/MISO/各自 CS 与 CPOL/CPHA Mode 0–3，覆盖递增数据核对、错误片选 `0xFF`、模式不匹配确定性错采与双从机同时选中 MISO 竞争）；在 `Source/Sources/LabCore/Resources/XYDMultiBus.cs` 新增 `XYDMultiI2CHub`/`XYDMultiI2CEndpoint`（`0x40005400`，`MULTII2C_`）与 `XYDMultiSPIHub`/`XYDMultiSPIEndpoint`（`0x40013000`，`MULTISPI_`），并通过 `BoardNetwork.preparePlatformRepl` 在 F103 挂载多 MCU I²C1/SPI1 时剥离基础平台同名外设块以遵守单主 MMIO 归属；扩展 `BoardNetwork.swift`（新增 `.i2c1`/`.spi1` 与向后兼容节点字段）、`VisualWiringTopology.swift`（SPI1 端口与迁移）、`BoardTrial.swift`（`runMultiI2CTrial`/`runMultiSPITrial`）、`MultiMCUDebug.swift` 与 `BoardNetworkPane.swift`；新增 `MultiMCUI2CSPIChecks.swift`（`stm32-lab-check --multi-i2c-spi`，5 项 `checkCase`）、`MultiMCUI2CSPITests.swift`（4 项单元测试）、`CoreChecks.swift` 离线自检第 46 项及 `.github/workflows/freertos-check.yml` 回归步骤，100% 保留既有全部多板模式兼容。

## [v0.38.3 · Build 158](docs/releases/v0.38.3.md) · 开发中

推进 Phase 12「多板型深化与扩展」，完成 **多 MCU CAN（共享仲裁与错误状态机、独立邮箱/过滤器/接收队列、被动监听无 ACK 分离与逐帧来源追踪）**：新增 `Source/Sources/LabCore/Projects/MultiMCUCAN.swift`，复用 `v0.32.2` 的 `CANArbitration.compare`、`CANErrorState` 与 `CANErrorType` 实现与节点注册顺序无关的逐位非破坏性仲裁（低 ID、数据帧、标准帧优先），仲裁失败方绝不递增 TEC 且在关闭 NART 时保留于原邮箱自动重试（开启 NART 时丢弃）；各节点独立拥有 3 发送邮箱、14 组 32 位掩码/列表过滤器与 2×3 接收 FIFO，保留逐帧来源节点 ID 与名称；严格区分普通节点（`.normal`，可发送并提供 ACK）与被动监听器（`.listenOnly`，仅监听总线、拒绝发送且绝不提供 ACK），去掉全部有效应答节点后触发 ACK 错误并按 ISO 11898-1 递增 TEC 停在被动错误（`TEC >= 128`，不误判 Bus-Off），恢复有效应答节点后自动重传恢复通信，独立非 ACK 错误序列触发 Bus-Off 并支持显式恢复；在 `Source/Sources/LabCore/Resources/XYDMultiBus.cs` 100% 保留原有 `Snapshot()`（`MULTIBUS_CAN1`）与默认 `BroadcastCAN` 兼容的基础上，新增 `SetCANStrictAckCheck`/`SetCANListenOnly`/`InjectCANArbitrationContest`/`CANDetailedSnapshot()`（`MULTICAN_`）及过滤命中/拒绝统计；扩展 `BoardNetwork.swift`（新增向后兼容的可选 `canListenOnly`）、`BoardTrial.swift`（新增 `runMultiCANDetailedTrial`）与 `BoardNetworkPane.swift`（补充 CAN1 共享总线语义说明）；新增 `MultiMCUCANChecks.swift` 与 `stm32-lab-check --multi-can`（5 项结构化 `checkCase` 用例）、`MultiMCUCANTests.swift`（5 项单元测试）、`CoreChecks.swift` 离线自检第 45 项及 `.github/workflows/freertos-check.yml` 回归步骤。

## [v0.38.2 · Build 157](docs/releases/v0.38.2.md) · 开发中

推进 Phase 12「多板型深化与扩展」，完成 **多 MCU RS485（共享半双工总线语义、DE/RE 独立方向与站号、总线指标、接线收发端追踪与显式冲突检测）**：新增 `Source/Sources/LabCore/Projects/MultiMCURS485.swift`，使多个 MCU 节点共享与 `v0.32.0` 一致的半双工 RS485 总线语义，每个节点独立维护 `DE`/`/RE` 方向与站号（`stationAddress`），实时记录总线占用时长、空闲时长、冲突次数与主从响应延迟，并通过 `RS485WiringTrace` 明确追踪每次发送端、可达接收端与冲突涉事节点；严格禁止将两路同时驱动静默串行化，覆盖一主两从轮询、未寻址从机静默、广播（地址 `0x00`）无从机应答、重复地址并发回复冲突、发送重叠冲突与释放后重新轮询恢复，以及单从机断连隔离与重连恢复；在 `Source/Sources/LabCore/Resources/XYDMultiBus.cs` 100% 保留原有 `Snapshot()`（`MULTIBUS_RS485`）与 `BroadcastCAN` 兼容的基础上，新增活跃驱动掩码冲突检测（`NotifyRS485TxStart`/`NotifyRS485TxAbort`/`InjectRS485OverlapCollision`）、广播注入（`InjectRS485Broadcast`）、占用/空闲/响应延迟累计、逐帧目的掩码记录与 `RS485DetailedSnapshot()`（`MULTIRS485_`）；扩展 `BoardNetwork.swift`（新增向后兼容的可选 `rs485StationAddress`）、`BoardTrial.swift`（新增 `runMultiRS485DetailedTrial`）与 `BoardNetworkPane.swift`（接入 RS485 半双工与冲突检测说明）；新增 `MultiMCURS485Checks.swift` 与 `stm32-lab-check --multi-rs485`（5 项结构化 `checkCase` 用例）、`MultiMCURS485Tests.swift`（5 项单元测试）、`CoreChecks.swift` 离线自检第 44 项及 `.github/workflows/freertos-check.yml` 回归步骤。

## [v0.38.1 · Build 156](docs/releases/v0.38.1.md) · 开发中

推进 Phase 12「多板型深化与扩展」，完成 **多 MCU UART 时序（可选帧时序模式、线级采样不匹配检测、错接隔离与中途复位清理）**：新增 `Source/Sources/LabCore/Projects/MultiMCUUartTiming.swift`，在保留既有 `.byteStream` 按字节直传模式 100% 向后兼容的前提下新增可选 `.timedFrame` 帧时序模式并显式标注模式精度边界（`accuracyNote`）；实现按节点时钟频率、`BRR` 与 `OVER8`（区分 F407 8×/16× 与 F103 固定 16× 过采样）、数据位（8/9 bit）、奇偶校验（None/Even/Odd）及停止位（1/0.5/2/1.5 bit）计算真实位宽与帧时长的 `UARTFrameFormat`；实现线级逐位中心采样分析器 `UARTFrameTimingModel.analyzeFrame(...)`，准确检出明显波特率偏差（超 `4.5%` 容差触发帧错误/乱码）、校验不匹配、字长不一致与错接；实现 `UARTTimedLinkSimulator` 支持背靠背连续多帧按虚拟时间排队无丢失、发收任意一端中途复位即原子清零在途帧且不污染对端，以及仅变更接线端口隔离而不改动固件所选外设；在 `Source/Sources/LabCore/Resources/XYDMultiBus.cs` 新增 `XYDUARTFrameSpec`、`XYDMultiUARTTimingHub` 与 `XYDMultiUARTTimingEndpoint`（基于 `LimitTimer` 帧时长调度、`BRR`/`CR1`/`CR2` 寄存器采样、错接阻断与 `MULTIUART_TIMED` 快照）；扩展 `BoardNetwork.swift`（新增向后兼容的 `uartTimingMode`）、`BoardTrial.swift`（保留 `.byteStream` 原路径并新增 `.timedFrame` 路由与 `runMultiUartTimingTrial`）与 `BoardNetworkPane.swift`（接入 UART 时序模式选择器与精度说明）；新增 `MultiMCUUartTimingChecks.swift` 与 `stm32-lab-check --multi-uart-timing`（保留 `F103-F407-USART1.stm32lab` 与 `F103-F407-USART2.stm32lab` 双向通信验收）、`MultiMCUUartTimingTests.swift`（5 项单元测试）、`CoreChecks.swift` 离线自检第 43 项及 `.github/workflows/freertos-check.yml` 回归步骤。

## [v0.38.0 · Build 155](docs/releases/v0.38.0.md) · 开发中

推进 Phase 12「多板型深化与扩展」，完成 **可视化接线（节点/端口/网络拓扑模型、实时电气校验、旧点对点显式迁移与撤销/重做）**：新增 `Source/Sources/LabCore/Wiring/VisualWiringTopology.swift`，将多板工程接线扩展为节点（`WiringNode`）、端口（`WiringPort`）、网络（`WiringNet`）与端点集合（`WiringEndpoint`），所有节点、端口与网络均具备稳定 ID（MCU 节点直接继承 `BoardNode.id`）并支持独立修改显示名称；实现完整实时接线校验器 `WiringTopology.validate()`，严格核查方向匹配、电平类别（3.3V CMOS / 5V TTL / RS485 差分 / CAN 差分 / 模拟 / GND）、板型引脚复用（对接 `PinAlternateFunctions`）、总线类型、供电参考一致性与重复端点占用，明确拒绝非法自连（`.selfConnection`）、两路推挽输出硬连（`.pushPullContention`）与丢失节点/端口引用（`.missingNode`/`.missingPort`），同时允许合法的被动探针共享观测而不产生误报；建立旧版点对点 `BoardLink`（`.isolated`/`.uart1`/`.uart2`/`.rs485`/`.can1`）到 `WiringTopology` 的显式迁移器 `WiringTopologyMigrator`（`ruleVersion = "legacy-link-v1-to-topology-v1"`）及兼容推导 `inferredLegacyLink()`；实现带原子回滚的 `WiringTopologyEditor`（支持连线、追加端点、删网、节点/网络独立改名、添加被动探针与撤销/重做，失败校验不污染撤销栈）；扩展 `BoardNetwork.swift` 增加可选 `topology: WiringTopology?` 字段、向后兼容解码与缺失 MCU 节点校验，100% 兼容既有 v2 `.stm32lab` 工程格式；新建交互式画布面板 `Source/Sources/VirtualLab/Workspace/VisualWiringCanvas.swift` 并接入 `BoardNetworkPane.swift`；新增 `Source/Tests/LabCoreTests/VisualWiringTests.swift`（覆盖加载 `F103-F407-USART1.stm32lab` 与 `F103-F407-USART2.stm32lab` 迁移、探针共享、撤销/重做、保存重开保真及全部非法连线拦截）与 `CoreChecks.swift` 离线自检第 42 项。

## [v0.37.3 · Build 154](docs/releases/v0.37.3.md) · 开发中

推进 Phase 12「多板型深化与扩展」，完成 **多 MCU 装载与调试（独立节点上下文、统一虚拟时间协调接口与单节点复位/步进）**：新增 `Source/Sources/LabCore/Projects/MultiMCUDebug.swift`，为同一 Renode 进程内的每个节点维护彼此隔离的 `MultiMCUDebugNodeContext`（固件 SHA-256 摘要、按板型 RAM 段过滤的独立符号表、独立 `DebugBreakpointTable`、内存快照、外设状态、运行态与单调递增 `resetGeneration`）；建立面向 `v0.39.0` 跨板确定性回放的统一虚拟时间协调接口（`VirtualTimeCoordinator`、`MultiMCUTimeCoordinator`）与带 `runID`/`boardID`/`source`/`virtualTimeNS`/`sequence`/`payload`/`quality` 的多板观测记录 `BoardObservationRecord`；默认启动为全局暂停态（`MultiMCUGlobalPauseState.globallyPaused`），显式提供单节点步进规则（默认 `.freezePeersAndHoldInFlight` 冻结其余节点并暂存在途总线报文，或 `.advancePeersAtSyncQuantum` 按同步时间片协同推进其余节点）；实现 `MultiMCULoadValidator` 与 `MultiMCUSessionLifecycleGuard`，精确区分并定位固件缺失（`.missingFirmwareFile`）、ELF 非法（`.invalidFirmwareFormat`）、F103↔F407 固件交换错配（`.boardProfileMismatch`）、多板工程错误与次节点启动失败（`.nodeStartupFailed`），并在启动失败或退出时原子销毁临时会话目录与 Renode 进程；新增 live 会话 `MultiMCUDebugSession`（支持 `advanceAll`、`stepNode`、`resetNode`、`setBreakpoint`/`removeBreakpoint`、`readNodeWord`/`writeNodeWord`、`snapshotAll`、`stop` 及测试故障钩子 `failNodeIndexForTest`）；新增 `Source/Sources/LabCheck/MultiMCUDebugChecks.swift` 与 `stm32-lab-check --multi-debug`（5 项结构化 `checkCase` 用例）、离线自检第 41 项、`Source/Tests/LabCoreTests/MultiMCUDebugTests.swift` 单元测试、CI 工作流 `.github/workflows/freertos-check.yml` 回归步骤，并在 `BoardNetworkPane.swift` 接入节点 SHA-256/隔离调试状态展示与「单节点步进规则」选择器，100% 保持既有单板与多板回归兼容。

## [v0.37.2 · Build 153](docs/releases/v0.37.2.md) · 开发中

推进 Phase 12「多板型深化与扩展」，完成 **STM32F103C8T6（Blue Pill）独立三维模型与多板型视图切换**：参数化 `Source/Model/mesh.py`（支持自定义板卡长宽厚、圆角/安装孔与 `rotate_poly`/`Model.rotated_box` 45° 旋转封装，100% 保持既有 F407 `90 × 116 × 1.65 mm` 字节一致）；新建 `Source/Model/build_f103.py` 生成独立 `STM32F103C8T6-BluePill.glb`（`22.86 × 53.34 × 1.60 mm`、11 节点、8,134 三角形）与离线查看器 `Source/Sources/LabCore/Resources/BoardViewerF103.html`（含 45° 旋转 LQFP48 主控、600-mil `J1`/`J2` 双 1×20 排针、`SWD` 4 针调试口、Micro-USB、BOOT0/BOOT1 跳线、`K1 · RESET`、`PC13 · LED` 与 `L6 · Power`，并在模型元数据与界面显式标注非关键阻容/丝印布局为近似建模）；新增 `Source/Sources/LabCore/Projects/Board3DDescriptor.swift`（`Board3DDimensions`/`Board3DHeader`/`Board3DComponent`/`Board3DDescriptor` 与 `Board3DViewerState`），将板型几何、排针映射、点击拾取与引脚搜索统一至单一真源并在 `switchProfile(to:)` 时彻底清零相机、选中器件、焦点引脚、LED、蜂鸣器、UART 与杜邦线残留；升级 `LabModel.swift`、`BoardOverlay.swift`（`studioBoardConfig`/`studioFocusPin`/`studioResetBoardState`）、`BoardSceneView.swift` 与 `Studio.swift`（`BoardDock` 新增 `F407`/`F103` 板型切换、引脚搜索框与 F103 专属状态栏）；扩展 `Source/Tests/Headless/test_model.py` 新增 `F103ModelTests`（4 项建模与几何校验，随现有 CI `headless.yml` 自动运行）、新增 `Source/Tests/LabCoreTests/Board3DDescriptorTests.swift` 与 `CoreChecks.swift` 离线自检第 40 项，100% 保持既有 F407 模型与全部旧回归兼容。

## [v0.37.1 · Build 152](docs/releases/v0.37.1.md) · 开发中

推进 Phase 12「多板型深化与扩展」，完成 **多 MCU 共享虚拟总线联调（RS485 / CAN1 跨板拓扑、帧级追踪与故障注入）**：新建 `Source/Sources/LabCore/Resources/XYDMultiBus.cs`，实现进程级跨 `IMachine` 总线集线器 `XYDMultiBusHub` 及两类共享总线端点——`XYDMultiRS485Endpoint`（挂载于各节点 `USART1`，基于 `600 µs` 空闲定界收集完整帧并在 2–4 节点间广播）与 `XYDMultiCANEndpoint`（完整 bxCAN `0x40006400` 寄存器、`TxIRQ/Rx0IRQ/Rx1IRQ/SceIRQ -> nvic@19..22` 与 14 组过滤器，跨 `STM32F407` 与 `STM32F103` 广播帧），两者均支持确定性故障注入（`SetNodeConnected` 断连/重连、`SetDropNextFrames` 丢帧、`SetCorruptNextCrc` 篡改校验并触发 CAN `SCE` 中断、`ClearFaults`）与统一帧级快照 `Snapshot()`（`MULTIBUS_RS485` / `MULTIBUS_CAN1`）；扩展 `BoardNetwork.swift` 新增 `BoardLink.rs485` 与 `BoardLink.can1`（`isSharedMultiNodeBus`），允许 2–4 节点接入共享总线同时保持 `.uart1`/`.uart2` 双节点约束；新增 `Source/Sources/LabCore/Projects/MultiMCUBus.swift`（`MultiMCUBusKind`、`MultiMCUBusFaultAction`、`MultiMCUFrameEvent`、`MultiMCUBusSnapshot`、16 字 SRAM 遥测 `MultiMCUNodeTelemetry` `magic = 0x4D435542` 与 `MultiMCUBusAudit`）；升级 `BoardTrial.swift` 为共享总线自动生成每节点 `bus<i>.repl` 并新增 `BoardNetwork.runMultiBusTrial(install:phases:)` 分阶段注入/采样子程序；升级 `BoardNetworkPane.swift` 支持 2–4 节点选择 RS485/CAN1 共享总线；扩展 `build-f103-demo.py`（额外宏透传及 `CAN1_RX0`/`CAN1_SCE` 向量）与 `build-lwip-demo.py`（可选 `CAN1_RX0`/`CAN1_SCE` 向量），新增 4 份真实 C 固件源码与 5 份编译产物（`multi-rs485-master-f407.elf`、`multi-rs485-slave1-f103.elf`、`multi-rs485-slave2-f103.elf`、`multi-can-f407.elf`、`multi-can-f103.elf`）；新增 `MultiBusChecks.swift` 与 `stm32-lab-check --multi-bus`（8 项结构化 `checkCase` 用例）、离线自检第 39 项、`MultiMCUBusTests.swift` 单元测试及 CI 工作流步骤，100% 保持既有 `--mini103`、`--multi-mcu` 与 `--f103-peripherals` 兼容。

## [v0.37.0 · Build 151](docs/releases/v0.37.0.md) · 开发中

开启 Phase 12「多板型深化与扩展」，完成 STM32F103C8T6 外设深化：新建 `Source/Sources/LabCore/Resources/XYDF103.cs`，实现 6 个 STM32F103（RM0008）专属 Renode 外设模型——`XYDF103RCC`（`0x40021000`，8 MHz HSE ×9 PLL 至 72 MHz SYSCLK、AHB/APB1/APB2/ADC 分频、APB1/APB2/AHB 外设时钟门控与运行时定时器改频）、`XYDF103AFIO`（`0x40010000`，`MAPR` 复用重映射与 `EXTICR1..4` 引脚线选择，支持 `SetLine` 与软触发）、`XYDF103DMA`（`0x40020000`，DMA1 7 通道 `CCR`/`CNDTR`/`CPAR`/`CMAR` 与 `ISR`/`IFCR`，支持 `MEM2MEM`、8/16/32 位宽度与 `IRQ 11..17`）、`XYDF103ADC`（`0x40012400`，12 位校准 `ADCAL`/`RSTCAL`、多通道注入、软件触发转换与 `EOC` `IRQ 18`）、`XYDF103SPI`（`0x40013000`，SPI1 主机收发、回环模式与 `RXNE`/`TXE`）以及 `XYDF103I2C`（`0x40005400`，I²C1 `START`/`ADDR`/`TXE`/`RXNE`/`STOP` 状态机、内置 `0x50` EEPROM 仿真与未知地址 `AF` NACK 检测）；升级 `MinimumF103.repl` 完整接入 `rcc`、`afio`、`exti`、`gpioPortA..D`、`usart1..3`、`timer1..4`（基于 `XYDTimer`）、`adc1`、`spi1`、`i2c1` 与 `dma1`，同时 100% 保留原有 `--mini103` 与 `--multi-mcu` 兼容；新增 `Source/Sources/LabCore/Projects/F103Peripherals.swift`（`F103ClockTree`、`F103AFIOConfig`、6 类快照解析器、`F103PeripheralTelemetry` 与 `F103PeripheralAudit` 端到端审计器）；更新 `BoardTrial.swift` 为 `.mini103` 节点加载 `XYDTrace.cs`/`XYDTimer.cs`/`XYDF103.cs` 并新增 `BoardNetwork.runF103PeripheralAudit(...)`；新建零依赖 Cortex-M3 构建脚本 `Source/Scripts/build-f103-demo.py` 与真实 C 固件 `Source/Firmware/f103-peripherals.c/.elf`（`1384 bytes`，在固件内依次验证 72 MHz PLL、AFIO+EXTI0 中断、TIM2 PWM+更新中断、ADC1 校准采样+IRQ 18、SPI1 回环、I²C1 EEPROM 读写与未知地址 NACK、USART1–3 多串口输出及 DMA1 Ch1 内存搬运+IRQ 11）；新增 `Source/Sources/LabCheck/F103Checks.swift` 与 `stm32-lab-check --f103-peripherals`（9 项结构化 `checkCase` 用例）、离线自检第 38 项、`F103PeripheralsTests.swift` 单元测试及 CI 工作流步骤。

## [v0.36.0 · Build 150](docs/releases/v0.36.0.md) · 开发中

完成 I²S、DMA 与 FFT 真实固件联动与 Phase 11「工业外设与真实固件联动」收官：升级 `XYDI2S.cs`（`XYDI2SController`）为真实 `IDoubleWordPeripheral, IKnownSize`（`0x400` 空间，挂载于 `SPI3/I2S3 @ 0x40003C00` 并接入 `IRQ -> nvic@51`），实现 STM32F407 `SPI3/I2S3` MMIO（`CR1`/`CR2`/`SR`/`DR`/`I2SCFGR`/`I2SPR`）及硬件定时 `LimitTimer`（仅在固件启用 `I2SCFGR.I2SE`、`CR2.RXDMAEN/TXDMAEN` 与 `DMA1_S0CR.EN` 时运行）；直接解析固件配置的 `DMA1 Stream0` 寄存器（`0x40026010..0x40026020`），支持双缓冲（`DBM=1`、`M0AR`/`M1AR` 交替切换）与循环模式（`CIRC=1`），从注册的 `XYDINMP441` 声源实时拉取立体声帧写入固件 SRAM、触发 `SPI3_IRQn`（`IRQ 51`）并同步写入 `spectrumTap` 使 `XYDSpectrumAnalyzer` 观测到完全一致的 DMA 音频流，同时新增 19 字段 `FirmwareDiagnostics()`（`I2SFW_`）并 100% 保留原有 25 字段 `Snapshot()`；扩展 `XYDINMP441.cs` 新增 `RegisterMicSource` 绑定与 `GenerateStreamFrames(frames, sampleRateHz)` 实时帧合成；更新 `BoardPeripherals.swift` 将首台 `I²S3` 控制器挂载至 `@ sysbus 0x40003C00`（`IRQ -> nvic@51`）并新增 `i2sFirmwareDiagnostics(_:)`；新增 `I2SDMAFFTTelemetry.swift`（`I2SFirmwareDiagnostics`、`I2SFFTClientTelemetry` 32 字 SRAM 解码、`I2SDMAFFTAudit` 端到端频谱/声道分离审计及停流零自行更新守卫）；扩展 `build-lwip-demo.py` 支持可选 `SPI3_IRQHandler`（向量 67），新建真实 Cortex-M4 固件 `Source/Firmware/i2s-dma-fft.c/.elf`（经 `I²C2` 配置 `WM8978 @ 0x1A`、经 MMIO 配置 `I²S3` 与 `DMA1 Stream0` 双缓冲、在 `SPI3_IRQHandler` 维护 HT/TC 计数并执行纯整型 Q15 256 点 Hann 窗 Radix-2 片上 FFT）；新增 `stm32-lab-check --i2s-dma-fft`（7 项结构化用例）、离线自检第 37 项、`I2STests.swift` 单元测试及 CI 工作流步骤，并完整保留既有 `--i2s`/`--inmp441`/`--wm8978`/`--spectrum`。

## [v0.35.2 · Build 149](docs/releases/v0.35.2.md) · 开发中

完成 MQTT 与 Modbus TCP 真实 TCP 字节流服务端适配与固件客户端端到端联调：为 `XYDMQTT.cs`（`XYDMQTTBroker`）新增 `TcpStreamSession` 与 TCP 字节流适配器 `HandleTcpStream(clientEndpoint, chunk)`，实现标准 MQTT 3.1.1 二进制线协议编解码（`CONNECT`/`CONNACK`、`SUBSCRIBE`/`SUBACK` + 保留消息回推、`UNSUBSCRIBE`/`UNSUBACK`、`PUBLISH` QoS 0/1/2 + `DUP` 去重 + 订阅匹配回环派发、`PUBREL`/`PUBCOMP`、`PINGREQ`/`PINGRESP`、`DISCONNECT`）、分段拆包重组与粘包连续解码、`OnTcpClosed` 异常断连触发 LWT 遗嘱消息、确定性 `PUBACK` 丢弃注入 `SetDropNextPubAck(count)` 及 12 字段 `StreamDiagnostics()`（`MQTTSTREAM_`）；为 `XYDModbusTCP.cs`（`XYDModbusTCPServer`）新增 `StreamSession` 与 `HandleTcpStream(clientEndpoint, chunk)`，支持 7 字节 MBAP 长度定界、拆包重组与粘包批量解码、`OnTcpClosed` 及 9 字段 `StreamDiagnostics()`（`MBTCPSTREAM_`，含 `busyExceptions` 与 `badProtocolResponses`），并保持 `ExecuteMBAPHex` 100% 向后兼容；扩展 `XYDVirtualSwitch.cs` 支持 `AttachMqttBroker`/`AttachModbusTcpServer` 端口路由（有应答返回 `PSH|ACK`，等待拆包或注入丢弃确认返回纯 `ACK`，`RST`/`FIN`/断链触发 `OnTcpClosed`），在 `BoardPeripherals.swift` 自动将 MQTT（`192.168.1.50:1883`）与 Modbus TCP（`192.168.1.60:502`）挂载到虚拟交换机并暴露诊断接口；新增 `IndustrialNetTelemetry.swift`（`MQTTStreamDiagnostics`、`ModbusTCPStreamDiagnostics`、`MQTTModbusClientTelemetry` 32 字 SRAM 解码与 `MQTTModbusSessionAudit` 端到端交叉审计及关闭 MCU 网络任务后零自行更新守卫）；新建真实 Cortex-M4 客户端固件 `Source/Firmware/mqtt-modbus-client.c/.elf`（驱动 `XYDSTM32EthMAC` 完成订阅发布、QoS 1 `PUBACK` 丢失与 `DUP=1` 重传、TCP RST 异常断线触发 LWT 与持久会话重连保活、Modbus FC 0x03/0x06 读写、事务号匹配、拆包/粘包、PLC 忙 `0x06` 异常、错误协议 ID 拒收及关闭 MCU 网络任务）；新增 `stm32-lab-check --mqtt-modbus`（8 项结构化用例）、离线自检第 36 项、`MQTTTests.swift`/`ModbusTCPTests.swift` 单元测试及 CI 工作流步骤。

## [v0.35.1 · Build 148](docs/releases/v0.35.1.md) · 开发中

完成隔离虚拟网络下的 LwIP 协议栈固件工程、传输层虚拟节点与故障恢复验收：新建零依赖 Cortex-M4 最小 LwIP 固件 `Source/Firmware/lwip-stack.c` 及构建脚本 `Source/Scripts/build-lwip-demo.py`（编译生成 `lwip-stack.elf`），建立静态 IP `netif`（`192.168.1.101/24`、`GW 192.168.1.1`、`MAC 02:00:40:7E:01:01`），直接对接 `XYDSTM32EthMAC` 4 槽 DMA 收发环与 `NVIC@61`、`SysTick` 1 ms 虚拟时间定时器（`72 MHz` 基准）、8 槽 `pbuf` 池分配/释放平衡计数、PHY MDIO 双读 `BMSR` 链路回调以及 FreeRTOS 风格 `tcpip_thread` + `sys_mbox` 无锁队列与 `sys_check_timeouts`，严格在隔离虚拟网络内发包（绝不借用宿主物理网络）；扩展 `XYDVirtualSwitch.cs` 支持虚拟节点 IPv4 UDP 回显与 TCP 完整状态机（`SYN -> SYN|ACK`、`ACK` 建连、`PSH|ACK` 回显、重传处理、`FIN -> FIN|ACK` 与 `RST` 清理，含 IPv4 与伪首部校验和），新增确定性单次入向丢包注入 `DropNextIngress(port, count)`（`BoardPeripherals.swift` 暴露 `virtualSwitchDropNextIngress`）；新增 `LwIPStackConfiguration.swift`（`LwIPNetifConfig` 隔离校验、`LwIPTCPState`、`LwIPStackTelemetry` 32 字 SRAM 遥测解码、`LwIPSessionAudit` 交换机数据包序列与固件端计数交叉核对）；新增 `stm32-lab-check --lwip-stack`（8 项结构化用例覆盖静态 IP netif/SysTick/tcpip_thread 启动、ARP 解析、ICMP Ping、UDP 回显、TCP 建连收发与关闭、注入丢包触发 TCP RTO 重传、断链触发链路回调与 TCP 超时及 pbuf 回收、重连恢复与会话一致性审计）、离线自检第 35 项、`EthernetPHYTests.swift` 单元测试及 CI 工作流步骤。

## [v0.35.0 · Build 147](docs/releases/v0.35.0.md) · 开发中

完成 Ethernet MAC、PHY 与 DMA 固件级联动及虚拟交换机隔离验收：对比 Renode 原生 `SynopsysEthernetMAC` 与 `XYDSTM32EthMAC`（`XYDEthernet.cs`），明确选定 `XYDSTM32EthMAC` 作为唯一数据搬运主体（加载时卸载 `stm32f4-offline.repl` 内建 `ethernet`），直接映射 `0x40028000`、NVIC IRQ 61、LAN8720A/DP83848/KSZ8081 Clause 22 MDIO 及 SRAM 收发描述符环，将全部二层报文桥接至 `XYDVirtualSwitch.cs`（完全不经过宿主物理网络）；`XYDEthernet.cs` 新增 `SwitchLinkCallback`（PHY 断链/重连自动同步 `XYDVirtualSwitch` Port 0 状态并清除/重学 MAC 表）、`DescriptorStatus()`（14 字段 `ETHDIAG_` 诊断快照，完整保留旧 27 字段 `ETHPHY_` 兼容 `--eth-phy`/`--eth-switch`）、断链发送时置位 RM0090 `TDES0` `ES|NC`（bit 15/10）且不向交换机转发帧、收发环回绕（`TER`/`RER`）计数、RX 描述符耗尽 `RBUS` 与 `DMARPDR` 恢复追踪；`EthernetPHYConfiguration.swift` 新增 `EthernetMACBackend`/`EthernetMACBackendComparison`、`EthernetDMADiagnostics` 与 `EthernetDescriptorWord`（`TDES0`/`RDES0` 解码），`BoardPeripherals.swift` 新增 `ethernetPHYDescriptorStatus`；新增 `eth-mac-dma.S/.elf` 零重定位最小验收固件、`stm32-lab-check --eth-mac-dma`（覆盖 MDIO、IRQ 61、单帧 ARP 收发、6 帧 ICMP 突发穿越 4 槽环回绕、RX 描述符不足 `RBUS` 与 `DMARPDR` 恢复、断链 `ES|NC` 与清表、重连 2×BMSR 锁存低位→实时连通与恢复收发，均核对 SRAM、描述符与交换机抓包）、离线自检第 34 项、`EthernetPHYTests.swift` 单元测试及 CI 工作流步骤。

## [v0.34.1 · Build 146](docs/releases/v0.34.1.md) · 开发中

完成 Flash 掉电与文件恢复（衔接 `NORFlashModel.swift`、`XYDStorage.cs`、`XYDPowerCut.cs` 与工程介质，分开验证裸介质行为与应用层日志提交策略）：`XYDNor`（`XYDStorage.cs`）新增在途操作阶段追踪（`page_program`/`sector_erase`/`block_erase`/`chip_erase`/`status_write`）、`PowerCutState()`（`NORPWRCUT_` 8 字段快照）与 `InjectPowerCut(cutPercent, corruptionMode)`，严格区分空闲已提交数据（不受影响）与忙态在途操作（页编程按位与部分落盘、擦除按前半段 `0xFF` 部分落盘并立即刷入介质镜像）；`XYDPowerCutController`（`XYDPowerCut.cs`）新增 `AttachNor`/`AttachSdio`、`CutAtStage(stage, percent, corruption)` 与 `StageReport()`（`PWRCUT_STAGE_`），并完整保留旧 18 字段 `Snapshot()` 兼容 `--power-cut`；`BoardPeripherals.swift` 在 `mountPowerCutControllers()` 自动关联 `sysbus.spi1.nor`/`sysbus.sdio` 与当前工程介质并新增 `norPowerCutStatus`/`powerCutCutAtStage`/`powerCutStageReport`；`NORFlashModel.swift` 新增 `NORInFlightOperation`、`NORPowerCutStatus` 与裸介质受影响范围模型 `NORRawMediaCutOutcome`；`PowerCutConfiguration.swift` 新增 `PowerCutStage`/`PowerCutStageSnapshot`、与裸介质解耦的应用层 WAL 恢复模型（`FlashWALRecord`/`FlashLogRecoveryAnalyzer`）及严格只读 FatFs 诊断器 `FatFsPowerCutVerifier`（配合 `FatFsValidator.swift` 新增的根目录簇链越界/悬空/循环/长度超限校验，损坏文件系统明确报错且绝不自动格式化或伪造恢复成功）；新增 `flash-powercut.S/.elf` 真实 SPI1 NOR 固件、`stm32-lab-check --flash-powercut`（覆盖空闲/跨页写/4 KiB 扇区擦除/FatFs 数据同步与目录更新断电后销毁并重建会话验收）、`FlashPowerCutTests.swift` 及 CI 工作流步骤。

## [v0.34.0 · Build 145](docs/releases/v0.34.0.md) · 开发中

完成 SDIO、microSD 卡与 FatFs 固件磁盘接口联调和隔离校验：`XYDSdio.cs` 补齐 `SetReadOnly`（`CMD24`/`CMD25` 返回 R1 `WP_VIOLATION` bit 26 并阻断写入）、`SetInjectDataTimeout`（触发 `DTIMEOUT` bit 3 与 `NVIC@49` 中断）、`DetachCard`、`FifoRead`/`FifoWrite` 空句柄与只读守卫，以及向后兼容的 20 字段 `SDIO_` 快照（`SDIOSnapshot` 同时兼容旧 18 字段与新 20 字段）；`BoardPeripherals.swift` 新增 `BoardOptions.sdReadOnly` 及 `sdioSetReadOnly`/`sdioSetInjectDataTimeout`/`sdioDetachCard`/`sdioImageURL`；`FatFsValidator.swift` 新增流式 SHA-256 摘要（`fileSHA256`）、临时镜像副本隔离（`makeIsolatedCopy` / `FatFsIsolatedImage.verifyOriginalUnchanged()`）与只读文件比对（`verifyFile`），确保测试仅在临时副本上执行且仅在固件同步停机后由宿主独立只读检查；新增 `sdio-fatfs.S` 真实固件（4-bit SDIO 初始化、`DMA2 Stream3/6 CH4`、`NVIC@49` `SDIO_IRQHandler`、FAT16 BPB 解析、写入 `F511.BIN` 511 B / `F512.BIN` 512 B / `F513.BIN` 513 B 跨块 / `MULTI.BIN` 2560 B 跨块跨簇、双 FAT 同步、关闭重挂载逐字节核验，以及无卡 `CTIMEOUT`、只读 `WP_VIOLATION`、容量不足越界与传输超时注入）与 `stm32-lab-check --sdio-fatfs`（保留既有 `--microsd` 不变）。

## [v0.33.1 · Build 144](docs/releases/v0.33.1.md) · 开发中

打通 PWM、TB6612FNG、直流减速电机、编码器 A/B 相与 STM32 硬件定时器编码器计数及真实固件 PID 闭环：`XYDMotorEncoder` 新增 `encoderTimer`/`encoderChannelA`/`encoderChannelB` 硬件定时器直连，将全部格雷码正交相变无丢脉冲地送入 `XYDTimer` 编码器模式（同时保持 GPIO 追踪边沿安全上限），`BoardPeripherals.mountMotors()` 按 `MotorEncoderTimerRoute` 自动生成 `motors.repl` 路由；新增 `MotorPIDTelemetry.swift`（硬件定时器引脚路由表与阶跃/扰动误差、超调、稳定时间、方向、占空比分析器）与 `LabSession.readRAMBytes`；新增 `motor-pid.S` 真实固件（`TIM4_CH1` 21 kHz PWM、`PD3/PD6/PA8` TB6612 控向与使能、`TIM3` 编码器模式 3、`TIM6` 10 ms 周期中断计算抗饱和 PID 与限幅）及 `stm32-lab-check --motor-pid` 六项检查（禁用面板自带 PID、150/180/200 RPM 同负载阶跃、50→150 mN·m 负载突变恢复与停用固件控制后停止跟踪），同时完整保留既有 `--tb6612`/`--dc-motor`/`--motor-encoder`/`--dc-psu`/`--motor-bench` 五项检查。

## [v0.33.0 · Build 143](docs/releases/v0.33.0.md) · 开发中

补齐六类工业传感器（TMP102、INA219、ADXL345、MPU6050、INA180、电压分压模块）的固件级驱动回归与统一换算规格表（`SensorConversionSpec.swift`）：`XYDMPU6050` 新增 `PWR_MGMT_1.DEVICE_RESET`（bit 7）寄存器软复位进入 `SLEEP`（`0x40`）并重置配置寄存器、`LabSession` 补充 `mpu6050SetTemperature`；新增 `sensor-driver.S` 邮箱驱动固件与 `stm32-lab-check --sensor-driver` 七项检查（负温度、12/13 位量程饱和、FIFO 空满溢出、错误 I²C 地址 `0x76` 恢复、软复位重配、1B/2B/6B/14B 不同读取长度、TMP102/ADXL345/MPU6050 就绪与告警中断及 ADC1 模拟采集），并将固件换算值与预置物理输入按量化步长容差独立比较，同时完整保留 Build 100 `--sensor-burst` 八项检查。

## [v0.32.2 · Build 142](docs/releases/v0.32.2.md) · 开发中

bxCAN 与虚拟 CAN 总线新增定时空闲窗口仲裁与真实错误状态机：交换控制器创建/注册与请求顺序后仍严格保持低 ID、数据帧及标准帧优先；区分仲裁失败（不增加 TEC，支持 NART 开关）与无 ACK 错误（只听 USB-CAN 不提供 ACK，自动重传停在 Error Passive 不误判 Bus-Off）；支持接收节点重新接入恢复及独立非 ACK 错误序列触发 Bus-Off 与手动恢复，新增双顺序 `can-arbitration.S` 与 `--can-arbitration` 回归并保持 Build 141 全部 5 项检查兼容。

## [v0.32.1 · Build 141](docs/releases/v0.32.1.md) · 开发中

bxCAN 修正 16 位扩展 ID 过滤、多组命中优先级、远程帧载荷和发送完成标志。接收 FIFO 支持锁定与非锁定溢出策略，新增双控制器中断和轮询回归。

## [v0.32.0 · Build 140](docs/releases/v0.32.0.md) · 开发中

RS485 按字符发送完成时间交付总线字节。新增 MCU 主动发送的八帧 Modbus RTU 回归，核对 SRAM 接收缓冲、从站计数及总线状态。

## [v0.31.3 · Build 139](docs/releases/v0.31.3.md) · 开发中

Build 139 更新内置抢占和诊断固件，添加固件符号检查。Build 138 新增 SysTick 中断唤醒实验。对照两轮 FromISR 唤醒，展示就绪到切入延迟及中断入口到任务恢复的时间，支持原始时间戳 CSV。

## [v0.31.2 · Build 137](docs/releases/v0.31.2.md) · 开发中

CPU 页新增最近事件窗口与逐段 CSV。按虚拟周期显示任务、空闲、已记录中断和未归属时间，保留内核累计模式。

## [v0.31.1 · Build 136](docs/releases/v0.31.1.md) · 开发中

heap_4 支持按净载荷试算，K4 展示两次真实分配失败。栈页和 CSV 标记执行证据、填充值与 SP 的一致性。

## [v0.31.0 · Build 135](docs/releases/v0.31.0.md) · 开发中

诊断页区分首次观察、可超时、证据不完整和跨 Tick 持续等待。新增双锁循环等待的解除和重复实验。

## [v0.30.5 · Build 134](docs/releases/v0.30.5.md) · 开发中

同步实验新增事件组和索引通知历史。按时间顺序记录置位请求、等待返回快照、退出清位后的读数、通知覆盖失败和超时。

## [v0.30.4 · Build 132](docs/releases/v0.30.4.md) · 开发中

同步实验增加单锁、二值信号量和两把锁的调度对照，记录实际持有者、竞争顺序、Low 的基础与有效优先级，以及每次释放返回时的观测结果。

## [v0.30.3 · Build 131](docs/releases/v0.30.3.md) · 开发中

Build 131 更新内置抢占和同步固件，可直接使用任务事件、扩展队列和信号量实验。Build 130 的同步视图增加二值与计数信号量实验，分别记录初值、操作结果、计数、高优先级唤醒及实际切入，并可复制独立事件 CSV。

## [v0.30.2 · Build 129](docs/releases/v0.30.2.md) · 开发中

队列视图新增字符和指针类型、窥视操作、FromISR 事件及异常来源。重编的教学固件支持一键运行扩展队列实验。

## [v0.30.1 · Build 128](docs/releases/v0.30.1.md) · 开发中

Build 128 为重编的教学固件增加任务就绪上下文、内核行号和源码预览。Build 127 的 FreeRTOS 时间轴新增按任务筛选与最近 32 次暂停的状态记录。切入序号、暂停状态和定时采样分开显示，保留同一 Tick 内的真实先后顺序。

## [v0.30.0 · Build 126](docs/releases/v0.30.0.md) · 开发中

FreeRTOS 窗口新增「内核对象」清单。暂停后查看任务、消息队列、同步对象的地址、存储依据与创建代次，单独标出未验证的地址。

## [v0.29.4 · Build 125](docs/releases/v0.29.4.md) · 开发中

发送检查复用同一次暂停快照，采集失败显示原因。DMA 的原始缓冲区缺少唯一对象边界时显示无法判断，避免跨入相邻对象后显示合法。

## [v0.29.3 · Build 124](docs/releases/v0.29.3.md) · 开发中

内存监测接入模型已确认的 DMA 写入和读回验证成功的调试器写入。报告保留每次写入的来源、地址、宽度、虚拟时间和覆盖计数。

## [v0.29.2 · Build 123](docs/releases/v0.29.2.md) · 开发中

串口 DMA 的「发送检查」新增 USART1/2 暂停诊断。逐项检查时钟、引脚、串口和 DMA 配置，显示首个未满足的条件、原始值、虚拟时间及复验动作。

## [v0.29.1 · Build 122](docs/releases/v0.29.1.md) · 开发中

新增「内存越界与栈溢出」调试诊断模块：由 ELF 段、链接符号、任务栈和用户设定区间生成内存地图，对已知边界启用只读写观察与预留测试区哨兵，区分 CPU、DMA 与调试器写入并报告写入位置、触发来源与首次可见时刻，同时对未知堆对象边界明确标记「无法判断」。
  - 核心引擎（`Source/Sources/LabCore/MemoryGuard.swift`）：新增 `MemoryMapRegion`、`MemoryGuardEngine`、`MemoryGuardReport`、`MemoryWriteSource`（CPU / DMA / Debugger）、`MemoryBoundaryVerdict` 与 `MemoryGuardFirmwareRecord`；严格守卫观察模式只读（不篡改用户内存）及哨兵仅用于明确预留测试区，覆盖最后一个合法字节、跨边界写、DMA 越界、任务栈接近上限/溢出及未知堆对象边界。
  - 固件样例与 UI（`Source/Firmware/debug-memguard-demo.elf`、`Source/Sources/VirtualLab/MemoryGuardPanel.swift`）：新增受控内存守卫固件与调试器「内存守卫」独立面板，展示内存地图、任务栈水位、哨兵/越界告警（含写入位置、触发来源与首次可见时刻）、场景触发与 Markdown 报告导出。
  - 复核修正了诊断记录定位、栈顶误报、跨界字节计数和首次观察时间。恢复定时器输出连接，补齐包内自检资源，校准构建号。DMA 与调试器来源按输入事件验证，范围见版本记录。
  - 验证与回归：`stm32-lab-check --mem-guard` 与 `--self-test` 离线自检、`StudioNativeTests` 单元测试、`industrial-cases.json` 工业用例登记及 `test_firmware.py` 符号回归。

## [v0.29.0 · Build 121](docs/releases/v0.29.0.md) · 开发中

推进第九阶段「专业调试系统」，实现 HardFault 现场分析、故障地址有效守卫与固件处理函数记录交叉核对：新增 `HardFaultAnalysis.swift`（`HardFaultSCBRegisters`、`HardFaultEscalation`、`HardFaultFrameLayout`、`HardFaultAddressStatus`、`HardFaultFrameValidity`、`HardFaultStackedFrame`、`HardFaultSourceMapping`、`HardFaultEvidenceReason`、`HardFaultFirmwareRecord`、`HardFaultCrossCheck`、`HardFaultReport`、`HardFaultAnalyzer` 与只读 `LabSession.analyzeHardFault`），在异常入口采集 `CFSR`/`HFSR`/`DFSR`/`MMFAR`/`BFAR`/`SHCSR`/`ICSR` 与 `EXC_RETURN`，准确判定 `MSP`/`PSP` 活动栈与基本 8 字 / 扩展浮点 26 字帧布局并映射入栈 `PC`/`LR` 到函数与源码行；区分原始可配置故障与 `HFSR.FORCED` 升级异常并按置位证据列出可检查原因，在 `MMARVALID`/`BFARVALID` 无效、`IMPRECISERR` 不精确访问或平台未产生该异常时严禁报告确定故障地址，遇到 `STKERR`/越界/未对齐栈指针时立即拦截并标记损坏栈帧；支持读取并交叉核对固件故障处理函数留下的 22 字 `g_fault_record`（`magic = 0x48465243`）与 Markdown/JSON 报告导出；新增可控演示固件 `debug-hardfault-demo.c/.elf` 与 `build-debug-hardfault-demo.py`（覆盖未定义指令、保留地址访问错误与损坏 PSP 栈帧三场景）；新增 `HardFaultPanel.swift` 并接入 `LabModel.swift` 与 `FirmwareDebugPane.swift` 支持点击入栈 `PC`/`LR` 跳转源码与反汇编；新增 `stm32-lab-check --hardfault`（6 项结构化用例 ID）、`industrial-cases.json` 登记及 `test_firmware.py` / `CoreChecks.swift` / `StudioNativeTests.swift` 离线测试。

## [v0.28.3 · Build 120](docs/releases/v0.28.3.md) · 开发中

推进第九阶段「专业调试系统」，实现统一事件关联的 DMA 数据流区段聚合、HT/TC 缓冲区定位与外设线路状态分离：升级 `DMAFlow.swift` 复用 `DMAFlow` 与 v0.25 统一事件（`DMAStreamRecord`、`BusDMAJournalSnapshot` 与 `ADCCircularSnapshot`），新增 `DMAFlowTransferKind`、`DMAFlowBufferMoment`、`DMABufferRegion`、`DMAFlowSampleSlice`、`DMAFlowSegment`、`DMAFlowCorrelationSnapshot`、`DMAFlowAggregator` 与严格只读的 `LabSession.dmaFlowCorrelation`，将请求源、Stream、实际读写地址、初值/当前 `NDTR` 与中断进出统一关联；对大块传输按区段折叠并保留展开采样片段与省略计数，支持按半传输（`HT`）与传输完成（`TC`）精确计算目标缓冲区区间；将 DMA 传输完成（`TC`）与外设线路发送完成（`LINE_TC`）/线路空闲（`IDLE`）分开记录，对错误通道配置强制零搬运且绝不生成虚构读写地址、缓冲区或采样片段；升级 `DMAFlowPanel.swift` 与 `SerialDMAWindow.swift` 提供「区段聚合 / 原始事件」切换、分离徽章、可点击 HT/TC 缓冲区定位横幅、可展开采样片段与双模式 CSV 导出；新增 `stm32-lab-check --dma-flow`（6 项结构化用例 ID）、`industrial-cases.json` 登记及 `CoreChecks.swift` / `StudioNativeTests.swift` 离线测试。

## [v0.28.2 · Build 119](docs/releases/v0.28.2.md) · 开发中

推进第九阶段「专业调试系统」，实现寄存器变化高亮、总线追踪区分、复位分段与历史导出：升级 `RegisterHistory.swift` 新增 `RegisterChangeSource`（严格区分 `.snapshotDiff` 快照差分与 `.busTrace` 总线实际写入，快照模式显式标明 `mayMissTransient == true` 可能漏变，总线追踪模式完整保留两次刷新间同一位置位再清零的两条事件）、`RegisterHistorySegment`、`RegisterBusWriteEvent`、`RegisterHistoryFilter` 与 `RegisterHistoryExportPayload`，按会话 ID、分段号、地址与虚拟时间（`µs`）记录前值、后值与变化掩码；保证重复刷新不增加变化条目并清空当次变化高亮，芯片复位时通过 `beginResetSegment` 开启新段清空基线且不与上一轮做无意义差分；支持按位（`0..31`）/掩码/来源/复位分段组合筛选并导出 CSV 与 JSON；升级 `LabModel.swift`（复位重载保留分段隔离并新增 CSV/JSON 导出）与 `RegisterPane.swift`（32 位位条逐位变化高亮、当前分段与来源徽章、历史弹窗快照漏变提示条、按位/来源/分段筛选器及一键导出 CSV/JSON）；新增 `stm32-lab-check --register-history`（6 项结构化用例 ID）、`industrial-cases.json` 登记及 `CoreChecks.swift` / `StudioNativeTests.swift` 离线测试。

## [v0.28.1 · Build 118](docs/releases/v0.28.1.md) · 开发中

推进第九阶段「专业调试系统」，实现寄存器中文位域说明词典与实时时钟树联动：新增 `RegisterBitfields.swift`（`BitfieldAccessRule`、`BitfieldChipScope`、`BitfieldEnumValue`、`BitfieldVerificationStatus`、`BitfieldDescriptor`、`BitfieldDecodedState`、`DecodedBitfield`、`RegisterClockLinkage`、`RegisterBitfieldReport` 与 `RegisterBitfieldCatalog`），按 RM0090（STM32F407）与 RM0008（STM32F103）分别维护每个位域的名称、位段、枚举值、复位值、访问规则（`rw`/`r`/`w`/`rc_w0`/`rc_w1`/`rc_r`/`rs`，含只写与写一清零防误清说明）、芯片适用范围及手册依据，覆盖 `RCC`、`GPIO`、`EXTI_PR`、`USART`、`TIM`、`ADC1`/`ADC_COMMON`、`DMA1/2` 与 `CAN1_MSR`；精准支持跨字节/跨半字节位段提取与零值/最大合法值/保留编码边界核验，并将 USART 波特率（`BRR`+`OVER8`）、TIM 分频与更新周期（`PSC`/`ARR`/`CR1`）、ADC 常规序列与 `ADCCLK`（`SQR1..3`/`ADCPRE`）以及 DMA 请求映射（RM0090 Table 42/43 与 RM0008 Table 78）与当前时钟树实时联动；全程保留原始十六进制值，对未确认寄存器及未覆盖非零位段严格标为「未核实」仅展示原始值、绝不猜测含义；升级 `LabModel.swift`（新增 `currentClockTree`）与 `RegisterPane.swift` 接入中文位域详情、时钟树联动摘要及访问规则/保留编码/未核实告警展示；新增 `stm32-lab-check --register-bitfields`（6 项结构化用例 ID）、`industrial-cases.json` 登记及 `CoreChecks.swift` / `StudioNativeTests.swift` 离线测试。

## [v0.28.0 · Build 117](docs/releases/v0.28.0.md) · 开发中

推进第九阶段「专业调试系统」，实现按芯片、外设、寄存器分层的寄存器浏览与无副作用批量刷新机制：新增 `RegisterCatalog.swift`（`RegisterWidth`、`RegisterAccess`、`RegisterReadSideEffect`、`RegisterDescriptor`、`PeripheralGroup`、`ChipRegisterCatalog`、`RegisterCatalogIndex`、`RegisterRefreshRequest`、`RegisterRefreshPlan`、`RegisterRefreshResult`、`RegisterRefreshCoordinator` 与 `LabSession.readRegisterBatch`）；生成彼此完全独立的 STM32F407（RM0090，完整吸纳既有 `Register.all` 并补齐 `USART1/2_SR/DR`、`ADC1_DR`、`SPI1/2_DR`、`I2C1/2_SR1/SR2/DR`、`SDIO_FIFO`、`SysTick_CTRL`、`GPIOx_BSRR`、`TIM1..8_CCR1..4`、`DMA1/2` 与 `CAN1`）与 STM32F103C8T6（RM0008，含 `GPIOA..D` `CRL`/`CRH`/`BRR`、`AFIO` `0x40010000`、`RCC` `0x40021000`、`EXTI` `0x40010400`、`USART1..3`、`ADC1`、`TIM1..4`、`SPI1`、`I2C1`、`DMA1` 与 `SysTick`）分层目录，显式记录地址、宽度（8/16/32 位）、访问属性（`RW`/`RO`/`WO`/`RC_W0`/`RC_W1`/`RS`）和读副作用（`.clearsFlags` / `.consumesData` / `.writeOnly`）；`RegisterRefreshCoordinator` 在单次刷新前执行跨多窗口地址去重，确保重复地址最多发起 1 次总线读取，将含读副作用/只写危险项严格路由至历史镜像（绝不触发实时总线读取以免清除 `RXNE`/`EOC` 或消费 FIFO），并对当前芯片未映射区域直接跳过（0 次总线访问）；升级 `Session.swift` 将 `LabSession.read(_ registers:)` 统一接入 `readRegisterBatch`；升级 `LabModel.swift` 与 `RegisterPane.swift` 支持 F407/F103 芯片目录切换、单批刷新去重/镜像/拦截统计条、访问属性与读副作用徽章、危险项历史镜像展示及跨窗口刷新协调；新增 `stm32-lab-check --register-browser`（6 项结构化用例 ID）、`industrial-cases.json` 登记及 `CoreChecks.swift` / `StudioNativeTests.swift` 离线测试。

## [v0.27.3 · Build 116](docs/releases/v0.27.3.md) · 开发中

推进第九阶段「专业调试系统」，实现 Cortex-M4 调用栈展开与已验证边界反汇编双向定位：新增 `DebugCallStack.swift`（`DebugCodeRange`、`DebugPrologueUnwindInfo`、`DebugFunctionSymbol`、`DebugFunctionIndex`、`DebugStackKind`、`DebugFrameConfidence`、`DebugUnwindStopReason`、`DebugUnwindLimits`、`DebugStackFrame`、`DebugCallStack`、`DebugCallStackUnwinder`、`DebugDisassemblyRow`、`DebugDisassemblyWindow` 与 `LabSession.unwindCallStack` / `LabSession.disassembleVerifiedWindow`）；`DebugFunctionIndex` 解析 ELF 可执行代码区间（自动排除 `0x08000000` 向量表前缀防止向量字被当代码）、`.symtab` `STT_FUNC`、`.ARM.exidx`/`.debug_frame` 与 Thumb/Thumb-2 函数入口序言（`push`/`push.w`/`sub sp`/`add r7, sp`），并通过 `isValidReturnSite` 校验 Thumb 位、可执行代码区间与紧邻 `BL`/`BLX` 调用点，严禁将 SRAM 数据区或向量表当作调用链；`DebugCallStackUnwinder` 结合 `MSP`/`PSP`/`LR`/`CONTROL`/`XPSR` 与 Cortex-M4 8 字硬件异常栈帧（`EXC_RETURN` 位 2 区分 MSP/PSP 与扩展浮点/对齐填充），优先使用展开元数据与函数序言恢复多级调用、递归、普通中断及 PendSV/PSP 任务切换现场，遇到零值/未对齐/越界等损坏栈指针或非单调回退时立即停止展开并给出诊断，缺少元数据时严格限制推测深度并将扫描结果单独标注为「候选推测」（`.candidate`）；`DebugDisassemblyWindow` 从已验证的指令边界（函数入口 / DWARF 行表边界 / 当前 PC 回退）解码混合 16/32 位 Thumb-2 指令并支持「源行 ↔ 反汇编 ↔ 当前 PC」双向定位，同步扩展 `FirmwareDebug.swift` 的 Thumb/Thumb-2 指令解码覆盖与 `MSP`/`PSP`/`CONTROL`/`XPSR` 寄存器读取；升级 `LabModel.swift` 与 `FirmwareDebugPane.swift` 展示当前活动栈（MSP/PSP）、帧可信度标签、停止原因、已验证边界反汇编以及点击栈帧/反汇编/源码行三向联动；新增 `debug-stack-demo.c/.elf` 与 `build-debug-stack-demo.py`（覆盖三级调用链、`recurse_sum(3)` 递归、`IRQ0` 普通中断、PSP+PendSV 任务切换、20 字节混合宽度无源码 stub `mixed_nosource_entry` 与 `.bss` 数据诱饵 `g_data_decoy`）、`stm32-lab-check --callstack`（6 项结构化用例 ID）、`industrial-cases.json` 登记及 `test_firmware.py` / `CoreChecks.swift` / `StudioNativeTests.swift` 离线测试。

## [v0.27.2 · Build 115](docs/releases/v0.27.2.md) · 开发中

推进第九阶段「专业调试系统」，实现基于 DWARF 2–4 的变量、结构体与指针求值系统：新增 `DebugTypes.swift`（`DebugTypeIndex`、`DebugTypeDescriptor`、`DebugStructField`、`DebugVariableDescriptor`、`DebugEvaluationLimits`、`DebugValueState`、`DebugEvaluatedVariable`、`DebugVariableEvaluationResult`、`DebugVariableEvaluator`），解析 `.debug_info`/`.debug_abbrev`/`.debug_str` 构建有符号/无符号标量、布尔、浮点、数组、结构体/联合体成员偏移、指针、子程序 `DW_AT_frame_base` 与 `DW_TAG_lexical_block` 词法块作用域索引；按当前 PC 与栈帧计算变量位置（支持 `DW_OP_addr`、`DW_OP_reg`、`DW_OP_fbreg`、`DW_OP_breg` 与已优化变量识别），在嵌套词法块内自动区分同名局部变量并将被遮蔽的外层变量标为 `isShadowed`；内置严格的单次读取字节预算（默认 512 B）、最大递归深度（默认 3 层）、数组元素上限（默认 16 项）与指针展开跳数/环路检测（`visitedPointers`），空指针不解引用、自引用链表检出循环即安全停止、数组越界（`evaluateArrayElement`）与已优化/不可恢复变量显式返回 `.unavailable(reason:)` 且严禁以零值填充，默认只读且严格拒绝读取外设 MMIO/PPB 空间；扩展 `LabSession.debugReadSafeBytes`（非对齐 1/2 字节成员自动字对齐切片读取）与 `LabSession.evaluateDebugVariables`，并为 `LabSession.editDebugWord` 增加 `expectedPauseSequence` 暂停序号校验（与旧值双校验，过期即拒绝）；升级 `LabModel.swift`、`FirmwareDebugPane.swift` 与 `DebugWatchPane.swift` 接入 DWARF 类型索引与可折叠变量/结构体/指针树展示（展示有符号值、地址/寄存器、外层同名标识、读取字节预算与暂停序号保护的 32 位 RAM 写入）；新增 `debug-vars-demo.c/.elf` 与 `build-debug-vars-demo.py`（含固件自算成员地址表 `g_addr_table[8]`、有符号结构体 `SensorPacket`、自引用链表 `ListNode`、空指针及同名局部变量 `shadow_val`）、`stm32-lab-check --vars-types`（6 项结构化用例 ID）、`industrial-cases.json` 登记及 `test_firmware.py` / `CoreChecks.swift` / `StudioNativeTests.swift` 离线测试。

## [v0.27.1 · Build 114](docs/releases/v0.27.1.md) · 开发中

推进第九阶段「专业调试系统」，完成源码行断点、无副作用条件求值与单步（含递归与中断插入）升级：在 `DebugInspection.swift` 为 `DebugCondition` 新增无副作用安全内存读取校验（`isSafeReadableAddress` 仅允许 4 字节对齐的 Flash / SRAM / CCM，严格拒绝外设 MMIO `0x40000000–0x5FFFFFFF` 与内核 PPB/SCS `>= 0xE0000000`）、`ConditionEvaluation`（`.matched` / `.notMatched` / `.unreadable`）及 `LabSession.evaluateBreakpointCondition`；在 `DebugRun.swift` 与 `Session.swift` 新增 `DebugBreakpointKind`（`.user` / `.temporary`）、`DebugBreakpointTable`（`toggleSourceLine` 将源码行解析为可执行地址集合，`clearTemporaryBreakpoints` 仅清理临时项绝不丢失已有用户断点与条件）、线程安全取消令牌 `DebugCancellationToken` 及 `DebugFrameKind`（`.call` / `.interrupt`，基于 `SCB_ICSR.VECTACTIVE` 与 `EXC_RETURN` 追踪中断进出）；升级 `LabSession.debugRun(...)` 支持最高 `4096` 步执行预算与 `cancellation` 取消令牌，通过 `defer` 保证异常退出也清理跨函数单步临时断点，条件不成立自动继续，条件无法安全读取时立即以 `.conditionError` 暂停并提示，且在达到预算、取消或条件错误后均可继续操作且不丢失已有用户断点；升级 `LabModel.swift`、`FirmwareDebugPane.swift` 与 `DebugInspectionViews.swift` 接入执行预算选择（`64/128/512/1024`）、运行中可随时点击的「取消执行」按钮、条件错误提示条、调用栈 `[中断 #N]` 标识与无副作用条件说明；新增 `debug-step-demo.c/.elf` 与 `build-debug-step-demo.py`（覆盖循环计数、函数调用、递归 `factorial(3)` 与 `NVIC_STIR` 软中断 `IRQ0`）、`stm32-lab-check --step-bp`（6 项结构化用例 ID）、`industrial-cases.json` 登记及 `test_firmware.py` / `CoreChecks.swift` / `StudioNativeTests.swift` 离线测试。

## [v0.27.0 · Build 113](docs/releases/v0.27.0.md) · 开发中

开启第九阶段「专业调试系统」，落地以暂停点为边界的 C 源码定位体系：升级 `SourceLines.swift` 完整解析 DWARF 2–4 `.debug_line` 的 `include_directories` 与每文件目录索引（含 `DW_LNE_define_file`），建立编译单元（`SourceCompilationUnit`）、地址区间（`SourceAddressRange`）及按完整归一化路径唯一标识的源文件描述（`SourceFileDescriptor`，同名文件自动展示区分路径如 `模块A/utils.c` 与 `模块B/utils.c`）；新增工程根目录重映射器 `SourcePathRemapper`（规范化 Windows 盘符 `C:\`/`D:/`、反斜杠、`.`/`..` 与 UTF-8 中文路径，按最长后缀匹配消除同名冲突且绝不自动读取 ELF 原始绝对路径）、优化后行号跳跃检测（`OptimizedLineJump`）、统一源码定位诊断状态（`SourceResolutionStatus`：已定位 / 优化跳跃 / 源文件丢失 / 行表无覆盖，且恒保留地址视图 `preservesAddressView == true`）以及严格按固件 `SHA-256` 隔离的线程安全索引与重映射缓存（`SourceIndexCache`）；升级 `Session.swift`、`FirmwareDebug.swift` 与 `DebugRun.swift`，为每次暂停/单步/步进分配单调递增暂停序号（`pauseSequence`），快照（`DebugSnapshot`）纳入暂停序号、固件摘要、源码解析诊断、可读内存区间（Flash/SRAM/CCM）、读取失败原因及只读状态（恢复执行后自动将旧快照标为只读，防止跨时间点变量混拼）；升级 `LabModel.swift`、`FirmwareDebugPane.swift` 与 `DebugInspectionViews.swift` 接入按 `SHA-256` 隔离的源码索引、暂停序号/只读标识、「重映射工程目录…」选择器、同名文件区分展示、按 `fileID` 绑定的断点与源码定位诊断提示条（丢失/无覆盖/优化跳跃时仍保留反汇编地址视图）；生成 `Source/Firmware/debug-demo.elf`，新增 `stm32-lab-check --source-loc`（6 项结构化用例 ID）、`industrial-cases.json` 登记及 `CoreChecks.swift` / `StudioNativeTests.swift` 离线测试。

## [v0.26.1 · Build 112](docs/releases/v0.26.1.md) · 开发中

完成第八阶段「仿真真实性与固件兼容性」收官，落地 Keil 课堂工程回归体系：新增 `KeilClassroomRegression.swift`（`ClassroomCaseGroup`、`ClassroomOutcomeBucket`、`FirmwareSymbolEntry`、`FirmwareStructLayoutExpectation`、`FirmwarePreflightReport`、`FirmwarePreflightInspector`、`ClassroomManifest`、`ClassroomCaseResult` 与 `ClassroomRegressionReport`），在启动前静态核对 ELF/AXF 的 CPU 型号、启动向量、SRAM 布局、`.symtab`/`.strtab` 符号表与结构体地址防重叠约束，提供去符号剥离工具（`stripSymbols`）与本机相对别名清单（拒绝绝对路径与 `..` 越界，私有 AXF 仅本地运行，公开 CI 自动回退至等价探针），并将结果严格分为「已通过 / 固件配置错误 / 模拟器缺口 / 证据不足」四类；扩展 `FirmwarePathChecks.swift` 与 `main.swift`，增强 `--keil-uart` 支持去符号黑盒回落，新增 `--keil-classroom` 复用 `--spl-tx` 与 `--keil-uart` 验收 DMA 7 字节输出（含 NUL 终止符 `48 65 6C 6C 6F 21 00`）、双串口分别注入 `ABC`/`XYZ` 缓冲隔离、去符号固件黑盒复检以及新增的定时器、ADC、存储与 RTOS 四个案例分组；新增公开等价探针 `keil-classroom-demo.S/.elf`、相对别名清单 `Source/Tests/Headless/keil-classroom-manifest.json`、`industrial-cases.json` 登记及 `CoreChecks.swift` / `StudioNativeTests.swift` / `test_industrial_manifest.py` 离线测试。

## [v0.26.0 · Build 111](docs/releases/v0.26.0.md) · 开发中

推进第八阶段「仿真真实性与固件兼容性」，建立 SPL、HAL、LL 与寄存器版 4×4 驱动库兼容矩阵：新增 `LibraryCompatibilityMatrix.swift`（`FirmwareLibraryFlavor`、`CompatibilityFeature`、`CompatibilityProbeStage`、`LinkerLayoutSummary`、`FirmwareBuildMetadata`、`StageProbeRecord`、`ObservableBehaviorSnapshot`、`StallDiagnostics`、`CompatibilityMatrixCell`、`CompatibilityMatrixEvaluator` 与 `CompatibilityMatrixReport`），记录编译器、库版本、优化级别、链接布局及初始化顺序标签，按启动、时钟切换、外设初始化、中断和业务输出五段探针追踪执行，先按外部硬件可观察行为交叉比对并明确保留各库不同初始化顺序；缺工程单元单列「未执行」（`NOT_EXECUTED`），任意版本卡住时强制输出最后 `PC`、等待标志、超时时间与首个差异，并建立反作弊守卫拒绝凭库名或固件自报位注入成功标志；新增同一接线与输入下的四套零重定位最小探针工程 `compat-reg-demo.S/.elf`、`compat-spl-demo.S/.elf`、`compat-hal-demo.S/.elf`、`compat-ll-demo.S/.elf`（覆盖 PC4–PC7 LED、USART1 115200 启动帧与 RXNE 中断回显、ADC1+DMA2 两通道循环采集、TIM4 CH1 1 kHz 50% PWM 与受控卡死钩子）；新增 `CompatibilityMatrixChecks.swift` 与 `stm32-lab-check --compat-matrix`（6 项结构化用例 ID）、`industrial-cases.json` 登记及 `CoreChecks.swift`/`StudioNativeTests.swift` 离线测试。

## [v0.25.2 · Build 110](docs/releases/v0.25.2.md) · 开发中

推进第九阶段「定时器与 DMA」收官，完成 STM32F407 UART、SPI、I²C 联动 DMA 与同序号事务关联：升级 `XYDSyscfg.cs` 中的 `XYDSerialDMA` 为全部外设总线建立单调递增关联日志 `BusDMAJournal()`（`BUSDMA_<controller>`），分离 UART 发送请求（`TX_ARM`/`TX_TC`）、接收请求（`RX_REQ`/`RX_TC`）、IDLE 分帧（`IDLE_FRAME`）及线路发送完成（`LINE_TC`）；新增 `managed_spi` 引擎对齐 SPI1 全双工收发（`DMA2 S3/S5 CH3 TX` 与 `S0/S2 CH3 RX` 同拍锁步并记录 `PB14` 片选边界 `cs_low`/`cs_high`）；新增 `managed_i2c` 引擎支持 I²C1（`DMA1 S6/S7 CH1 TX`、`S0/S5 CH1 RX`）与 I²C2（`DMA1 S7 CH7 TX`、`S2/S3 CH7 RX`），显式区分寄存器指针（`REG_PTR`）、重复 START、尾字节 `CR2.LAST` 清 `ACK`（`TAIL_NACK`）、`AF` NACK 故障映射与 STOP；完善错误通道映射拒绝（`TEIF` + `invalid_channel`）与传输中途撤销 `ABORT`（`tcFiredForArm` 守卫杜绝重复完成中断）；新增 `PeripheralDMA.swift`（`PeripheralDMABus`、`BusDMATransaction`、`BusDMAJournalSnapshot`、`BusDMACorrelator` 与 `LabSession.busDMAJournal`），同步扩展 `DMAController.swift` 路径归属与 SPI1/I2C1/I2C2 校验；新增 `bus-dma-demo.S/.elf` 探针固件、`stm32-lab-check --bus-dma`（6 项结构化用例 ID）、`industrial-cases.json` 登记及 `CoreChecks.swift`/`StudioNativeTests.swift` 离线测试。

## [v0.25.1 · Build 109](docs/releases/v0.25.1.md) · 开发中

推进第九阶段「定时器与 DMA」，完成 STM32F407 ADC1 多通道循环采集与非侵入转存观察：升级 `XYDSyscfg.cs` 中的 `XYDADCRequest`（并在 `STM32F407_XYD_V32.repl` 注入 `adc: adc1` 与 `dmaRoute: rx1`），将扫描序列（`SQR1..3`/`CR1.SCAN`）、通道采样时间（`SMPR1/2`）、触发源（`CR2.EXTEN/EXTSEL/CONT`）与 `ADC1_CR2.DMA` 请求严格关联，支持 `ConfigureRamp`/`ClearRamps` 在每次转换采样时刻为 `PC0/IN10`、`PC1/IN11` 锁存不同斜率输入；补齐原生 DMA 循环缓冲的偏移修正与 `NDTR` 自动重装，联动 `XYDSerialDMA` 的 `NotifyNativeFlag` / `RegisterFlagClearObserver` 追踪半传输（`HTIF`）、全传输（`TCIF`）、环绕次数、未消费半区计数与慢消费覆盖/溢出报告（`unconsumedHalves > 2` 时累加 `overrunCount`），关闭 `ADC1_CR2.DMA` 后停止搬运并统计 `dmaBlockedCount`；维护 64 条非侵入转存记录（仅从目标 SRAM 读取，`CircularSnapshot()` 返回 `ADCCIRC_` 且 `drReadsByInspector` 恒为 `0`，绝不读取 `ADC1_DR`）；新增 `ADCCircular.swift`（`ADCResolution`、`ADCSampleTime`、`ADCTriggerSource`、`ADCRampSpec`、`ADCTransferRecord`、`ADCCircularSnapshot`、`ADCCircularAnalyzer` 与 `LabSession` 接口）；在 `Diagnostics.swift` 显式声明排除 `ADC1_DR (0x4001204C)` 的 `inspectedADCRegisters` 白名单，并在 `DiagnosticsPane.swift` 展示非侵入转存状态、慢消费溢出告警与最近转存记录；新增 12 位两通道 16 半字探针固件 `adc-circular-demo.S/.elf`、`stm32-lab-check --adc-circular`（6 项结构化用例 ID）、`industrial-cases.json` 登记及 `CoreChecks.swift`/`StudioNativeTests.swift` 离线测试。

## [v0.25.0 · Build 108](docs/releases/v0.25.0.md) · 开发中

推进第九阶段「定时器与 DMA」，完成 STM32F407 DMA1、DMA2 通用传输与全量流状态盘点：盘点 `XYDSyscfg.cs` 的 `XYDSerialDMA`、`XYDADCRequest`（新增 `CHSEL == 0` 严格校验，防止非法通道静默触发 ADC1 搬运）与 `XYDSdio.cs` 直连路径，建立清晰的路径归属边界（原生处理的 ADC1/UART RX 与 SDIO 直连仅观察，缺失路径由通用引擎接管，杜绝双重搬运）；升级 `XYDSerialDMA` 为全部 16 条数据流（DMA1/DMA2 Stream 0–7）记录请求源、通道、优先级、方向、地址（开放全 8 路 `M1AR` 读回）、数据宽度、递增、NDTR、工作模式（普通/循环/双缓冲）、路径归属与 HT/TC/TE/SWITCH/ABORT 计数及最近错误码，并暴露 `StreamInventory()`（`DMAINV_`）；通用引擎补齐普通、循环与双缓冲（`DBM=1`、`M0AR`/`M1AR` 与 `CT` 翻转）内存到内存传输、Flash 只读源支持、传输中清 `EN` 中止统计与严格错误拒绝（DMA1 禁止 M2M、CCM `0x10000000` 及越界地址、未对齐、零 NDTR、非法方向、非法通道均置 `TEIF` 停流且绝不静默修正通道），完整支持 `LIFCR`/`HIFCR` 标志清除；新增 `DMAController.swift`（`DMAControllerSnapshot`、`DMATransferValidator` 与 `LabSession.dmaControllerSnapshot` / `allDMAStreams`）；新增 `dma-general-demo.S/.elf` 探针固件、`stm32-lab-check --dma-general`（6 项结构化用例 ID）、`industrial-cases.json` 登记及 `StudioNativeTests` 单元测试。

## [v0.24.2 · Build 107](docs/releases/v0.24.2.md) · 开发中

推进第九阶段「定时器与 DMA」，完成 TIM1/TIM8 高级定时器互补输出、死区编码与刹车保护仿真（仅数字波形仿真范围）：升级 `XYDTimer.cs` 针对高级定时器（`hasRcr == true`）新增 `Channel1N..Channel3N` 互补输出与 `ch1NTracePin..ch3NTracePin` 波形追踪绑定；实现 RM0090 17.4.18 四分段 `BDTR.DTG[7:0]` 死区编码（`0x00..0x7F` / `0x80..0xBF` / `0xC0..0xDF` / `0xE0..0xFF`）与 `CR1.CKD[1:0]` 缩放；采用独立单次 `LimitTimer`（1 GHz 虚拟时间）排队尚未生效的延迟导通边沿（`OCxREF` 翻转时立即关断对向通道，经配置死区后再导通目标通道）；完整实现硬件刹车（`OnGPIO(4, ...)` / `InjectBreak`）与软件刹车（`EGR.BG`）、`BDTR.MOE/AOE/BKE/BKP/OSSI`、`SR.BIF` 与 `DIER.BIE`，刹车触发时立即清 `MOE`、置 `BIF`、驱动安全空闲电平并取消所有尚未生效的死区排队边沿（统计 `cancelledEdges`），刹车有效期间阻止写入 `MOE=1`，解除后支持软件恢复或 `AOE=1` 在下次更新事件自动恢复；实时按有效极性统计直通重叠（`overlapCount`）与实测死区（`lastMeasuredDeadTimeNS`），新增 `BreakDeadTimeSnapshot()`（`TIMBDTR_`）；在 `STM32F407_XYD_V32.repl` 与 `Renode.swift` 绑定 `timer1`（`PA8/PB13`）并独占接入 `timer8`（`0x40010400`，IRQ 44，`PC6/PA7`）；在 `TimerRegisters.swift` 扩展 `_BDTR` 位域解析并新增 `TimerDeadTimeModel`、`TimerComplementaryAnalyzer`、`TimerBreakDeadTimeSnapshot` 与 `LabSession` 刹车/快照接口；在 `AnalysisPreset.swift` 与 `InstrumentsView.swift` 新增 TIM1/TIM8 互补输出并排逻辑分析仪预设与实测死区/极性重叠/数字波形仿真范围声明；新增 `timer-deadtime-break-demo.S/.elf` 探针固件、`stm32-lab-check --timer-deadtime-break`（6 项结构化用例 ID）、`industrial-cases.json` 登记及 `StudioNativeTests` 单元测试。

## [v0.24.1 · Build 106](docs/releases/v0.24.1.md) · 开发中

推进第九阶段「定时器与 DMA」，完成定时器 PWM 比较输出、输入捕获与正交编码器仿真：升级 `XYDTimer.cs` 实现 `IGPIOReceiver` 与 4 路 GPIO 输出（`Channel1`–`Channel4`）及 `XYDTrace.cs` 实时边沿上报（`ch1TracePin..ch4TracePin`），采用单次 `LimitTimer` 在周期边界与有效 `CCRx` 比较点之间事件驱动跳转（零逐 tick 轮询），支持 PWM1/PWM2/Toggle/Force、0%/50%/满占空比无毛刺输出、极性与 `BDTR.MOE` 门控；输入捕获支持直连（`CCxS=1`）与交叉映射（`CCxS=2`）、上升/下降/双边沿触发（`CCxP`/`CCxNP`）、`ICxF` 数字滤波窄脉冲抑制、`ICxPSC` 预分频（`/1,/2,/4,/8`）、`SR.CCxIF` 与过捕获 `SR.CCxOF`（读 `CCRx` 自动清 `CCxIF`）、`DIER.CCxIE` 中断门控及可控外部信号注入（`InjectCaptureEdge`/`InjectCapturePulseUS`）；编码器模式（`SMCR.SMS = 1/2/3`）停止内部时钟并按 A/B 合法四相位格雷码解码方向与计数，拦截非法双边沿同时跳变、同步 `CR1.DIR` 并处理 `0 ↔ ARR` 回绕更新事件，新增 `ChannelSnapshot()`（`TIMCH_`）并保持 25 字段 `Snapshot()` 不变；在 `TimerRegisters.swift` 新增 `TimerPWMModel`（占空比/脉宽/舵机角度）、`TimerCaptureErrorBudget`（计数分辨率 + 注入量化总误差预算与超声波测距换算）、`TimerEncoderDecoder`、`TimerChannelSnapshot` 与 `LabSession` 通道注入/快照接口；在 `STM32F407_XYD_V32.repl` 与 `Renode.swift` 接入 `timer2`（32 位，舵机 `ch3TracePin: 2`）、`timer3`（16 位编码器）、`timer4`（16 位 RGB `ch1..3TracePin: 60..62`）并为 `timer1..timer5` 绑定 `trace: trace`；新增 `timer-pwm-ic-enc-demo.S/.elf` 探针固件、`stm32-lab-check --timer-pwm-ic-enc`（6 项结构化用例 ID）、`industrial-cases.json` 登记及 `StudioNativeTests` 单元测试。

## [v0.24.0 · Build 105](docs/releases/v0.24.0.md) · 开发中

开启第九阶段「定时器与 DMA」，完成 STM32F407 定时器时基仿真：在 `TimerRegisters.swift` 建立覆盖全部 14 个实例（`TIM1–TIM14`）的逐实例能力表 `TimerInstanceCapability`（区分基本、16 位/32 位通用与高级定时器的总线、位宽、计数方向、中心对齐、重复计数器 `RCR`、通道数与更新中断号），新增边沿向上/向下计数公式 `(PSC+1) × (ARR+1) × (RCR+1) / fTIM` 与中心对齐上下边界/半周期预测模型 `TimerTimebaseModel`、`TimerBaseSnapshot` 解析器及 `LabSession.timerSnapshot(_:)` / `resetTimer(_:)`；新增事件驱动 Renode 定时器模型 `XYDTimer.cs`（`Lab.XYDTimer`，使用单次 `LimitTimer` 按下一次边界事件调度，避免逐 tick 轮询），支持 16/32 位位宽、`Frequency` 动态改频（自动接入 v0.23.0 `XYDRCC.cs` 且切频前同步 `CNT` 不产生误更新）、`PSC`/`ARR`/`RCR` 影子装载与 `ARPE`、`EGR.UG`（遵守 `URS`/`UDIS` 门控）、中心对齐（`CMS = 1..3`）上下边界命中计数、`OPM`、`SR.UIF` 写零清除与 `DIER.UIE` 中断门控；在 `STM32F407_XYD_V32.repl`、`Renode.swift` 与 `Session.swift` 接入 `timer1`（高级 16 位）、`timer5`（通用 32 位）与 `timer6`（基本 16 位）并自动替换官方平台旧块；新增 `timer-timebase-demo.S/.elf` 探针固件、`stm32-lab-check --timer-timebase`（6 项结构化用例 ID）、`industrial-cases.json` 登记及 `StudioNativeTests` 单元测试。

## [v0.23.2 · Build 104](docs/releases/v0.23.2.md) · 开发中

推进第八阶段「内核与总线」，完成 NVIC 优先级分组、嵌套观测与防误判校验：在 `Diagnostics.swift` 新增 `NVICPriorityGrouping`（按 STM32F407 高 4 位有效规则拆解 `SCB_AIRCR.PRIGROUP` 抢占/子优先级与抢占判据）、`NVICMaskState` 与 `NVICContextSnapshot`（读取 `SCB_AIRCR`/`SCB_ICSR` 与外部 IRQ 状态）；扩展 `IRQTimeline.swift` 记录 `REQ`、`PEND`、`ENTER`、`EXIT` 四类事件并保存 `PRIGROUP`、屏蔽状态与活动/挂起异常，新增固件 SRAM 带序号环形表解析器 `IRQFirmwareRingLog` 与 `IRQNestingAnalyzer` 对照分析器（在观察器 `dropped > 0` 或固件环形表覆盖/跳号时明确拒绝推断完整嵌套）；在 `XYDTrace.cs` 仅补充最小只读 `ISPR0–2`/`STIR` 写入观测钩子与扩展快照头，完全复用 Renode 原生 NVIC 调度；升级 `IRQTimelineView.swift` 与 `DiagnosticsPane.swift` 展示优先级分组、抢占/子级拆解、屏蔽与活动异常及丢事件告警；新增 `nvic-nesting-demo.S/.elf` 三场景探针固件（高优先级抢占嵌套、同抢占级不抢占、`PRIMASK` 屏蔽后解除处理挂起）、`stm32-lab-check --nvic-nesting`（5 项结构化用例 ID）、`industrial-cases.json` 登记及 `StudioNativeTests` 单元测试。

## [v0.23.1 · Build 103](docs/releases/v0.23.1.md) · 开发中

推进第八阶段「内核与总线」，完成 GPIO 复用、上下拉与开漏电气建模：在 `Wiring/PinRegistry.swift` 新增按板型（`STM32F407VET6` DS8626 Table 9 / `STM32F103C8T6` AFIO 约束）校验的完整 `PinAlternateFunctions` 复用表与 `AlternateFunctionValidation`；升级 `PinInspection.swift` 引入 `PinMode`、`PinOutputType`、`PinPull`、`PinDriveState`、`PinLineState`、`PinElectricalResolution` 与 `PinWireSnapshot`，严格区分引脚模式、ODR 输出锁存、外设驱动、内部/外部上下拉与实际线电平，单独标记开漏无上拉浮空态与推挽总线冲突；重构 `XYDWire.cs` 中的 `XYDPortB` 实现推挽/开漏、内部/外部上下拉（支持 `SetExternalPull`/`SetExternalDrive` 故障注入）、从机开漏拉低不回灌及 `PinWireSnapshot` 权威快照输出；升级 `PinCard.swift` 与 `PinBrowser.swift` 只读展示权威总线解析、完整板型复用与冲突告警（禁止界面覆写总线结果）；新增 `gpio-wire-demo.S/.elf` 探针固件、`stm32-lab-check --gpio-wire`（6 项结构化用例 ID）、`industrial-cases.json` 登记及 `StudioNativeTests` 单元测试。

## [v0.23.0 · Build 102](docs/releases/v0.23.0.md) · 开发中

推进第八阶段「内核与总线」，重构 STM32F407 RCC 时钟树与 PLL 仿真：新增独立 `ClockTree.swift` 统一解析 `RCC_CR` / `RCC_PLLCFGR` / `RCC_CFGR` 的振荡器起振/锁定状态、请求源（`SW`）与生效源（`SWS`）、AHB/APB1/APB2 分频、定时器倍频输入（`TIM2–7` / `TIM1,8–11`）、`PLL48CLK` 及 RM0090 参数边界校验，并提供定时器周期与 UART 字节间隔理论推算；新增 Renode 单主外设 `XYDRCC.cs`（`0x40023800`，挂载前自动移除内建 `stm32f4-offline.repl` 中的旧 `rcc` 块以保证单一所有权），以虚拟时间事件模拟 HSI/HSE/PLL 起振锁定与 `SW→SWS` 切换完成，支持运行时动态改频 `USART1/2` 与 `TIM1–TIM14` 并监测 `SR.UIF` 防止切频误触发更新事件，对底层不可动态改频的 `SysTick` 显式上报 `static_only` 限制，同时提供外部晶振失效注入（`SetHseAvailable(false)`）与 `Reset` 恢复默认 HSI 16 MHz；向后兼容旧版固件（`BoardOptions.dynamicClockTree` 默认 `false` 保持 84/42 MHz 引导时钟，开启或显式写 `RCC_CFGR` 后切换至真实时钟树）；升级观察面板 `clocks` 视图与 `TimerRegisters.summary` 接入实时时钟树；新增 HSI 16 MHz（`rcc-hsi-demo.S/.elf`）与 PLL 168 MHz + HSE 超时回退（`rcc-pll-demo.S/.elf`）双探针固件、`stm32-lab-check --rcc-clock`（5 项结构化用例 ID）、`industrial-cases.json` 登记及 `StudioNativeTests` 单元测试。

## [v0.22.2 · Build 101](docs/releases/v0.22.2.md) · 开发中

开启第八阶段「仿真真实性与固件兼容性」，建立全系统能力矩阵与防漏测基线：新增 `docs/development/capabilities.md`（交叉核对 43 类注册模块、52 份模板 JSON、28 份汇编固件、34 组工业回归与扩展试点链路，明确区分 `firmware` / `mixed` / `panel_model` 驱动来源）与机器可读清单 `Source/Tests/Headless/industrial-cases.json`；为传感器连读（`--sensor-burst`）、串口 DMA（`--tx-gate` / `--flow` / `--keil-uart` / `--spl-tx`）与综合台示例（`--edge` / `--faults`）补充向后兼容的结构化用例 ID 与证据来源输出；升级 `Source/Scripts/check-industrial.py` 按预期清单严格拦截漏跑 ID、重复 ID、来源错配（模型代跑）、超时与空结果，子集运行明确列出未跑范围并输出 `summary.json`；新增 `test_industrial_manifest.py` 与 `StudioNativeTests` 工程读写/固件缺失定位/非法接线原子保护测试。

## [v0.22.1 · Build 100](docs/releases/v0.22.1.md) · 开发中

修复 TMP102、INA219、ADXL345、MPU6050 连读及重复寄存器观察。加入四传感器固件、Keil 双串口缓冲验证、命令行原生测试和窗口环境预检。统一使用 develop 进行开发，正式版仍由 main 维护。

## 第七阶段 · 开发中

- [v0.22.0 · Build 99](docs/releases/v0.22.0.md) 加入 IndustrialEdge-F407-Pro 15 模块实验台和记录导出，接收模式 FFT 改为观测 I²S RX，验证断网缓存与三路补传。
- [v0.21.0 · Build 98](docs/releases/v0.21.0.md) 支持六类工业故障的单项与连续注入、观测和恢复，修正 PLC 丢包响应解析。
- [v0.20.2 · Build 97](docs/releases/v0.20.2.md) 多 MCU 共享虚拟时间，支持双板串口直连与四节点独立运行。
- [v0.20.1 · Build 96](docs/releases/v0.20.1.md) 支持 STM32F103C8T6 最小系统、PC13 和示例固件。
- [v0.20.0 · Build 95](docs/releases/v0.20.0.md) 引入板型、节点和多板工程格式 v2，继续支持单板工程 v1。

## v0.20.0 · Build 94 · 开发中

新增单板多设备联调模板，修复 CAN 发送、外设挂载、PID 启动与控制卡片编译问题。详见 [验证范围与复现步骤](docs/releases/v0.20.0.md)。

## v0.19.3 · 开发中 · [发布说明](docs/releases/v0.19.3.md)

- **Build 93**　新增 **频谱分析仪（FFT、声音及振动频谱分析）**，完成第六阶段「音频与信号采集」（`v0.19.0`–`v0.19.3`）及全部六阶段工业/嵌入式外设路线图收官：支持 `音频频谱（I²S / INMP441 / WM8978）` 与 `振动频谱（ADXL345 / MPU6050）` 双域分析、5 档基-2 FFT 点数（`128 / 256 / 512 / 1024 / 2048`）、4 种窗函数（`Hann` / `Hamming` / `Blackman` / `Rectangular`）、6 种内置测试激励（`正弦波` / `双音` / `基波+二次+三次谐波` / `多谐波方波近似` / `粉红/白噪声` / `低频+高频复合振动`）以及自定义 PCM16 样本直传分析；Renode 端新增 `XYDSpectrum.cs`（`Lab.XYDSpectrumAnalyzer : IPeripheral`），通过 `AttachI2S` 实时拉取同总线 `XYDI2SController` 样本或合成测试信号，原生执行基-2 Cooley-Tukey FFT，实时输出 64 段归一化幅度谱与峰值保持（Peak Hold）、Top-5 峰值频率与幅值、主频、RMS/峰值 dBFS、总谐波失真（THD %）、信噪比（SNR dB）、频谱质心、低/中/高频三频段能量占比及 64 条环形事件日志（`SPEC_` 19 字段头部快照）；零额外 GPIO 占用，单实验台最多启用 1 台频谱分析仪并与全部音频/传感器/通信模块零冲突共存；新增纯 Swift `SpectrumFFTEngine`（基-2 FFT、窗函数、THD/SNR/质心与三频段能量计算）、`SpectrumAnalyzerSnapshot` 解析器、`SpectrumAnalyzerCard` 64 柱实时频谱图与峰值保持交互卡片、`Modules/spectrum-analyzer-fft.json`、`SpectrumAnalyzerTests` 与 `stm32-lab-check --spectrum`。

## v0.19.2 · 开发中 · [发布说明](docs/releases/v0.19.2.md)

- **Build 92**　新增 **WM8978（音频编解码、I²C 控制 + I²S 全双工录放、功放、5 段 EQ 与 3D 音效）**：挂载于板载 `I²C2`（`PB10/SCL`、`PB11/SDA`，固定 7 位地址 `0x1A` / 写地址 `0x34`，可与 TMP102/INA219/ADXL345/MPU6050 共享总线）与已启用的 `I²S2`/`I²S3` 音频控制器（单总线唯一）；Renode 端新增 `XYDWM8978.cs`（`Lab.XYDWM8978 : II2CPeripheral`），完整实现 58 个 9 位控制寄存器（`R0–R57`，标准 2 字节 I²C 写入 `(reg << 1) | ((val >> 8) & 1), val & 0xFF`）、DAC 放音（从 `XYDI2SController` 拉取 TX 样本经 5 段 EQ、3D 环绕与耳机/扬声器功放音量处理）与 ADC 录音（MIC PGA 增益 + 可选 DAC→ADC 数字环回，经 `FeedExternalRxSamples` 推送到 I²S RX 缓冲）、耳机/扬声器独立音量（`0–63` = `-57..+6 dB`）、静音、64 条环形事件日志及 `WM8978_` 24 字段状态快照；新增纯 Swift `WM8978CodecModel`、`WM8978Snapshot` 解析器、`WM8978Card` 交互卡片、`Modules/wm8978-audio-codec.json`、`WM8978Tests` 与 `stm32-lab-check --wm8978`。

## v0.19.1 · 开发中 · [发布说明](docs/releases/v0.19.1.md)

- **Build 91**　新增 **INMP441（数字麦克风、音频输入）**：挂载于已启用的 `I²S2`/`I²S3` 音频控制器，零额外 GPIO 占用，支持 `L/R = GND`（左声道）与 `L/R = VDD`（右声道）双麦立体声同总线共存（按 `(bus, channel)` 唯一性校验）；Renode 端新增 `XYDINMP441.cs`（`Lab.XYDINMP441 : IPeripheral`），真实建模 `-26 dBFS @ 94 dB SPL` 灵敏度、`120 dB SPL` AOP 削波上限、`-87 dBFS` 本底噪声、24-bit MSB 左对齐 I²S 帧格式与一阶高通直流阻断滤波器，支持 7 种输入声源（正弦 / 双音 / 扫频 / 人声共振峰 / 白噪声 / 脉冲 / 静音）、声压级与数字增益实时调节、静音、瞬态拍手注入、64 条环形事件日志与 `INMP441_` 20 字段快照，并通过 `FeedExternalRxSamples` 实时向 `XYDI2SController` 推送音频流；新增纯 Swift `INMP441AcousticModel`、`INMP441Snapshot` 解析器、`INMP441Card` 交互卡片、`Modules/inmp441-digital-mic.json`、`INMP441Tests` 与 `stm32-lab-check --inmp441`。

## v0.19.0 · 开发中 · [发布说明](docs/releases/v0.19.0.md)

- **Build 90**　开启第六阶段「音频与信号采集」，新增 **I²S 音频控制器（音频数据传输、DMA）**：支持 STM32F407 `I²S2`（SPI2 / AF5，`0x40003800`）与 `I²S3`（SPI3 / AF6，`0x40003C00`，默认）双总线及 `Master/Slave TX/RX` 四种工作模式、5 种音频帧协议（Philips / MSB / LSB / PCM Short / PCM Long）、16/16Ext/24/32-bit 位宽与 `8–96 kHz` 7 档采样率；默认引脚 `PA15/WS`、`PC10/CK`、`PC12/SD`（可选 `PC9/MCK`，避开板载 LED 预留引脚并与 W5500/SPI2 零冲突共存，每条 I²S 总线最多启用 1 个控制器）；Renode 端新增 `XYDI2S.cs`（`Lab.XYDI2SController : IPeripheral`），直接对接 `SystemBus` SRAM 读写实现 DMA `Circular` 双半缓冲与 `Normal` 单次传输、自动更新 `HT`/`TC` 中断计数与左右声道 RMS/峰值 dBFS、测试正弦波发送、RX 样本注入、`Underrun`/`Overrun` 故障注入、64 条环形事件日志及 `I2S_` 状态快照，并预留跨外设音频流接口供后续 INMP441/WM8978 挂载；新增纯 Swift `I2SClockModel`（`I2SDIV`/`ODD` 分频与 `SPI_I2SCFGR`/`SPI_I2SPR` 编解码）、`I2SSnapshot` 解析器、`I2SCard` 交互卡片、`Modules/i2s-audio-dma.json`、`I2STests` 与 `stm32-lab-check --i2s`。

## v0.18.2 · 开发中 · [发布说明](docs/releases/v0.18.2.md)

- **Build 89**　新增 **Modbus TCP（工业网络设备联调）**，完成第五阶段「以太网与物联网」（`v0.17.0`–`v0.18.2`）全部里程碑：在实验台内提供完整的 Modbus TCP 工业从站/PLC 服务器联调环境（默认 `PLC-ModbusTCP-0`、`192.168.1.60:502`、`Unit ID = 1`，内置 `HR[0]=5000` / `HR[1]=250` / `HR[2]=1000` 与 `Coil[0]=ON` 预设）；Renode 端新增 `XYDModbusTCP.cs`（`Lab.XYDModbusTCPServer : IPeripheral`），完整实现 7 字节 MBAP 帧头（Transaction ID / Protocol ID `0x0000` / Length / Unit ID）+ PDU 与 8 种工业功能码（`FC 0x01/0x02/0x03/0x04/0x05/0x06/0x0F/0x10`）、四类 32 点位寄存器映射区（Coils / Discrete Inputs / Holding Registers / Input Registers）、标准异常码（`0x01/0x02/0x03/0x06`）、4 种故障注入模式（`none` / `busy` / `drop` / `bad_protocol`）、64 条环形 MBAP 事务日志及 `MBTCP_` 快照/`MBTCPACT_`/`MBTCP_RES_` 回执；零额外 GPIO 占用，单实验台最多启用 1 台且可与 W5500、原生 ETH PHY、虚拟交换机、网络调试助手及 MQTT 实验环境零冲突共存；新增纯 Swift `ModbusTCPCodec`（MBAP 帧编解码、功能码构造、寄存器解析与日志过滤）、`ModbusTCPSnapshot` 解析器、`ModbusTCPCard` 交互面板、`Modules/modbus-tcp-industrial.json`、`ModbusTCPTests` 与 `stm32-lab-check --modbus-tcp`。

## v0.18.1 · 开发中 · [发布说明](docs/releases/v0.18.1.md)

- **Build 88**　新增 **MQTT 实验环境（发布、订阅、断线重连）**：在实验台内提供完整的本地 MQTT 3.1.1 Broker 与 STM32 客户端会话仿真（默认 `MQTT-Lab-0`、`192.168.1.50:1883`、`stm32f407-node-01`，内置 `stm32/cmd/#` 与 `stm32/telemetry/+` 默认订阅）；Renode 端新增 `XYDMQTT.cs`（`Lab.XYDMQTTBroker : IPeripheral`），完整实现连接状态机（`disconnected` / `connecting` / `connected` / `reconnecting`）、最多 16 条通配符订阅（MQTT 3.1.1 Section 4.7 `+` 单级与 `#` 多级匹配）、QoS 0/1/2 降级派发、最多 16 条 Retained 保留消息缓存（新订阅及重连后自动派发）、遗嘱消息 LWT（模拟异常断线时自动触发发布并按策略进入断线重连）、KeepAlive 心跳（`PINGREQ` / `PINGRESP`）、64 条环形事件日志与 `MQTT_` 快照/`MQTTACT_` 回执；零额外 GPIO 占用，单实验台最多启用 1 台且可与 W5500、原生 ETH PHY、虚拟交换机、网络调试助手零冲突共存；新增纯 Swift `MQTTTopicMatcher`（通配符验证/匹配、变长 Remaining Length 编解码、标准 `CONNECT`/`PUBLISH` 报文构造与日志过滤）、`MQTTSnapshot` 解析器、`MQTTCard` 交互面板、`Modules/mqtt-iot-lab.json`、`MQTTTests` 与 `stm32-lab-check --mqtt`。

## v0.18.0 · 开发中 · [发布说明](docs/releases/v0.18.0.md)

- **Build 87**　新增 **网络调试助手（TCP、UDP、连接管理）**：支持在实验台内同时管理最多 8 路并发网络会话（`TCP Server`、`TCP Client` 与 `UDP`），默认配置主机 IP `192.168.1.50` 与 3 路常用会话（`TCP-Server :5000`、`TCP-Client -> 192.168.1.100:8080`、`UDP-Peer :6000 -> 192.168.1.100:6001`）；Renode 端新增 `XYDNetDebug.cs`（`Lab.XYDNetworkAssistant : IPeripheral`），完整实现会话状态机（`closed`/`listen`/`established`/`bound`）、服务端监听与模拟远端建连/断连、客户端连接管理、HEX/ASCII 双向报文收发与接收注入、自动回显（`AutoEcho`）闭环验证、64 条环形收发日志与分方向字节统计（`NETDBG_` 快照与 `NETDBGACT_` 动作回执）；零额外 GPIO 占用，单实验台最多启用 1 台网络调试助手且可与 W5500、原生 ETH PHY 及虚拟交换机零冲突共存；新增纯 Swift `NetworkAssistantCodec`（HEX/UTF-8 编解码与日志筛选）、`NetworkAssistantSnapshot` 解析器、`NetworkAssistantCard` 会话连接管理与收发调试卡片、`Modules/network-debug-assistant.json`、`NetworkAssistantTests` 与 `stm32-lab-check --net-assistant`。

## v0.17.2 · 开发中 · [发布说明](docs/releases/v0.17.2.md)

- **Build 86**　新增 **虚拟交换机（多节点网络、数据包监控）**：构建 8 端口二层（L2）自学习虚拟以太网交换机（默认 `LAN-SW0`，Port 0 自动桥接已启用的原生 `LAN8720/DP83848/KSZ8081` ETH MAC，Port 1–7 支持配置多台虚拟网络节点，默认内置 `Gateway (192.168.1.1)`、`PLC-Node (192.168.1.20)` 与 `HMI-Node (192.168.1.30)`）；Renode 端新增 `XYDVirtualSwitch.cs`（`Lab.XYDVirtualSwitch : IPeripheral`）并扩展 `XYDEthernet.cs` 双向桥接回调（`SwitchTxCallback` / `ReceiveFromSwitch`），完整实现 MAC 地址表动态自学习与端口断链清表、单播直转（`FWD`）/未知单播及广播泛洪（`FLOOD`）/同口过滤（`FILTER`）/丢包注入（`DROP`）、虚拟节点 ARP 请求与 ICMP Echo 自动应答、可配置丢包率（`0–100%`）与转发延迟（`0–500 ms`）以及 64 帧实时数据包监控（记录序号、入端口、出端口掩码、动作、协议、长度、源/目的 MAC 与摘要）；零额外 GPIO 占用，单实验台最多启用 1 台虚拟交换机且与原生 PHY 共存；新增纯 Swift `VirtualSwitchEngine` 转发与抓包过滤引擎、`VirtualSwitchSnapshot` 解析器、`VirtualSwitchCard` 多节点网络与数据包监控卡片、`Modules/virtual-ethernet-switch.json`、`VirtualSwitchTests` 与 `stm32-lab-check --eth-switch`。

## v0.17.1 · 开发中 · [发布说明](docs/releases/v0.17.1.md)

- **Build 85**　新增 **LAN8720 等 PHY（RMII、原生 ETH）**：面向 STM32F407 原生以太网 MAC + DMA（基址 `0x40028000`，大小 `0x1400`，`ETH_IRQn -> NVIC@61`），支持 `LAN8720A`（`0x0007`/`0xC0F1`、`SCSR 0x1F`，默认）、`DP83848`（`0x2000`/`0x5C90`、`PHYSTS 0x10`）与 `KSZ8081`（`0x0022`/`0x1560`、`PHYCR1 0x1E`）三款 RMII 以太网 PHY 芯片，可选 PHY 地址（`0–31`）与可选硬件复位 `nRST` 引脚（低有效）；Renode 端新增 `XYDEthernet.cs`（`Lab.XYDSTM32EthMAC : IDoubleWordPeripheral, IKnownSize, IGPIOReceiver`），完整实现 IEEE 802.3 Clause 22 SMI/MDIO 32 寄存器组与 `ETH_MACMIIAR`/`ETH_MACMIIDR` 读写、MAC 寄存器（`MACCR`/`MACFFR`/`MACA0HR`/`MACA0LR`）及 DMA 描述符环引擎（`DMABMR`/`DMATPDR`/`DMARPDR`/`DMARDLAR`/`DMATDLAR`/`DMASR`/`DMAOMR`/`DMAIER`），支持链路通断与 10/100 Mbps 半/全双工切换、软件环回回显、ARP 请求（42B）与 IPv4/ICMP Ping 帧注入、MDIO 寄存器读写及 27 字段状态快照；单实验台最多启用 1 颗原生 PHY 且可与 W5500 共存；新增纯 Swift `EthernetFrameCodec`、`EthernetPHYSnapshot` 解析器、`EthernetPHYCard` 实时监视卡片、`Modules/lan8720-rmii-eth.json`、`EthernetPHYTests` 与 `stm32-lab-check --eth-phy`。

## v0.17.0 · 开发中 · [发布说明](docs/releases/v0.17.0.md)

- **Build 84**　开启第五阶段「以太网与物联网」，新增 **W5500（SPI、Socket、网络寄存器）**：挂载于板载 `SPI2`（`PB13/SCK`、`PC2/MISO`、`PC3/MOSI`，默认 `CSn=PB12`、`INTn=PB14`、`RSTn=PB15`，同一实验台最多启用 1 颗 W5500，并与通用 SPI 从机互斥防冲突）；Renode 端新增 `XYDW5500.cs`（`Lab.XYDW5500 : ISPIPeripheral, IGPIOReceiver`），完整实现 W5500 3 字节 SPI 帧头（16 位偏移 + 5 位 BSB + RWB + VDM/FDM 控制字节）、通用寄存器块（`0x0000–0x0039`，含 `VERSIONR=0x04`、`PHYCFGR`、`GAR`/`SUBR`/`SHAR`/`SIPR`、`IR`/`IMR`/`SIR`/`SIMR`）与 8 路硬件 Socket（每路 2 KiB TX + 2 KiB RX 环形缓冲，总计 32 KiB），支持 `Sn_CR` 状态机（`OPEN`/`LISTEN`/`CONNECT`/`DISCON`/`CLOSE`/`SEND`/`RECV`）、TCP/UDP/MACRAW 协议、低有效 `CSn`/`RSTn`/`INTn` 硬件联动、环回回显、模拟远端建连、UDP 8 字节接收头自动封装注入及 SPI 帧直接调试；新增纯 Swift `W5500SPICodec`、`W5500Snapshot` 解析器、`W5500Card` 实时控制与 8 路 Socket 监视卡片、`Modules/w5500-ethernet.json`、`W5500Tests` 与 `stm32-lab-check --w5500`。

## v0.16.4 · 开发中 · [发布说明](docs/releases/v0.16.4.md)

- **Build 83**　新增 **可控断电装置（写入中断电、数据恢复测试）**，完成第四阶段「存储与文件系统」全部里程碑：支持针对 `SPI NOR Flash (W25Qxx)`、`I²C EEPROM (AT24C02)`、`SDIO microSD 卡` 与 `USB U 盘 (MSC)` 四类存储介质开展掉电可靠性与数据恢复测试；Renode 端新增 `XYDPowerCut.cs`（`Lab.XYDPowerCutController`），内置 4 KiB 影子扇区与可选底层镜像绑定，提供立即断电/上电、写入中断电（按 1%–99% 进度触发）、第 N 次写入后断电与延时自动断电（`StepMS`）四种触发模式，支持撕裂写入（`torn_write`）、擦除态残留（`erased_tail` 后半段 `0xFF`）、掉电亚稳态位翻转（`bit_flip`）与 FAT1/FAT2 副本不一致（`fat_table_mismatch`）四类损坏模型、可选 PVD 掉电预警 GPIO 输出、CRC-32 完整性比对、一键基线快照回滚恢复及 18 字段状态快照；新增纯 Swift `PowerCutRecoveryAnalyzer` 支持 FatFs 双表同步断电注入与基于 FAT1 权威副本的自动修复闭环；零默认引脚占用（可选 PVD 引脚，单实验台最多启用 1 台）；配套 `PowerCutCard` 实时控制卡片、`Modules/power-cut-recovery-bench.json`、`PowerCutTests` 与 `stm32-lab-check --power-cut`。

## v0.16.3 · 开发中 · [发布说明](docs/releases/v0.16.3.md)

- **Build 82**　新增 **USB U 盘（USB Host、MSC）**：挂载于板载 `J7` OTG_FS 接口（`PA11/DM`、`PA12/DP`，同一实验台最多接入 1 枚启用 U 盘）；Renode 端新增 `XYDUSBMSC.cs`（`Lab.XYDUSBFlashDrive`），完整模拟 USB Host 枚举状态机（`detached → attached → powered → addressed → configured → ready`）、USB Mass Storage Class Bulk-Only Transport（BOT，31 字节 CBW `0x43425355` 与 13 字节 CSW `0x53425355`）及 SCSI 透明指令集（`TEST UNIT READY 0x00`、`REQUEST SENSE 0x03`、`INQUIRY 0x12`、`MODE SENSE(6) 0x1A`、`PREVENT ALLOW MEDIUM REMOVAL 0x1E`、`READ CAPACITY(10) 0x25`、`READ(10) 0x28`、`WRITE(10) 0x2A` 与 `SYNCHRONIZE CACHE 0x35`），支持 32 MiB–4 GiB 五档稀疏 FAT16/FAT32 镜像、热插拔、硬件写保护、扇区读写测试、SCSI 感测键反馈与 18 字段状态快照；配套 `USBFlashDriveCard` 实时控制卡片、`Modules/usb-flash-drive-msc.json`、`USBFlashDriveTests` 与 `stm32-lab-check --usb-msc`。

## v0.16.2 · 开发中 · [发布说明](docs/releases/v0.16.2.md)

- **Build 81**　新增 **microSD（SDIO DMA、大容量镜像、FatFs 验证）**：Renode 端 `XYDSdio` 升级支持 `DMA2 Stream3 / Stream6`（Channel 4）双向突发传输与 `DMATransmit` 信号线（`STM32F407_XYD_V32.repl` 连线 `dma2@3` / `dma2@6`）、`ACMD6` 1/4 位总线切换、`CMD18`/`CMD25`/`CMD23`/`CMD12` 多块读写、SDHC/SDXC（`>2 GiB`）CSD v2.0 与块寻址，以及 18 字段 `SDIO` 状态快照（含 DMA 收发块数/字节数、最后 LBA、总线位宽与错误计数）；支持 `32 MiB (FAT16)`、`128 MiB`、`512 MiB`、`2 GiB`、`4 GiB (SDHC)` 与 `16 GiB (SDHC)` 六档容量及稀疏镜像按容量隔离（`tf.img` 保持 32 MiB 默认兼容，自定义镜像上限扩至 32 GiB），`ProjectManifest.sdCapacity` 向后兼容持久化；新增纯 Swift `FatFsImageBuilder` 与 `FatFsValidator`，支持 FAT16/FAT32 格式化、MBR/PBR 识别、FSInfo 与 FAT1/FAT2 副本一致性检验、根目录文件浏览及离线测试文件写入/簇链读回；板载存储面板接入容量选择、SDIO DMA 实时状态与 FatFs 一键验证；配套 `MicroSDTests` 与 `stm32-lab-check --microsd`。

## v0.16.1 · 开发中 · [发布说明](docs/releases/v0.16.1.md)

- **Build 80**　新增 **IS62WV51216（FSMC 外部 SRAM）**：支持挂载于 STM32F407 FSMC Bank1 空闲子区间（**NE2** `0x64000000` / `PG9`、**NE3** `0x68000000` / `PG10` 默认、**NE4** `0x6C000000` / `PG12`，避开板载 LCD 占用的 NE1 `0x60000000`），提供 `IS62WV25616`（512 KiB）、`IS62WV51216`（1 MiB 默认）与 `IS62WV102416`（2 MiB）三款 16 位异步 SRAM 型号选择，允许 NE2/NE3/NE4 多芯片共存；Renode 端新增 `XYDExternalSRAM` 外设，原生支持 8/16/32 位小端直读直写、实时解析 STM32 `FSMC_BCRx`/`FSMC_BTRx` 寄存器（`MBKEN`/`MWID`/`WREN`/`ADDSET`/`DATAST`）并换算 168 MHz HCLK 下的访问周期（ns），提供严格 FSMC 门控模式（校验 `MBKEN`/`WREN`）、硬件写保护、内存 HEX 预览/改写、测试图样填充（全 `00`/全 `FF`/`AA55`/递增序列）与位宽读写统计；配套 `Modules/is62wv51216-sram.json`、`ExternalSRAMTests` 与 `stm32-lab-check --ext-sram`。

## v0.16.0 · 开发中 · [发布说明](docs/releases/v0.16.0.md)

- **Build 79**　开启第四阶段「存储与文件系统」，新增 **W25Q128（16 MiB Flash、容量及型号选择）**：板载 SPI1 NOR Flash 扩展支持 `W25Q16`（2 MiB，JEDEC `EF 40 15` / Device ID `0x14`）、`W25Q32`（4 MiB，`EF 40 16` / `0x15`）、`W25Q64`（8 MiB 默认，`EF 40 17` / `0x16`）与 `W25Q128`（16 MiB，`EF 40 18` / `0x17`，256 块 / 4,096 扇区 / 65,536 页，`0x000000–0xFFFFFF`）四档型号切换；Renode 端 `XYDNor` 参数化容量、JEDEC/Device ID 应答（`0x9F`/`0xAB`/`0x90`）及 Winbond 全系列 BP2/BP1/BP0/TB/SEC 块保护范围计算，并提供 `ChipInfo()` 状态查询；镜像按型号自动隔离（默认 `w25q64` 保持 `nor.bin` 兼容，其余型号独立保存为 `nor-<model>.bin`），实验工程清单 `ProjectManifest.norModel` 持久化当前型号并向后兼容旧工程；存储检查器、NOR 独立窗口、跨页计划、擦除范围与离线镜像编辑全部按当前型号动态适配地址与块/扇区/页边界；配套 `NORFlashModelTests` 与 `stm32-lab-check --w25q128`。

## v0.15.4 · 开发中 · [发布说明](docs/releases/v0.15.4.md)

- **Build 78**　新增电机综合实验台（PID 闭环、过流、温升、振动联动），完成第三阶段「电机与运动控制」及全部三阶段工业外设路线图收官：零额外 GPIO 占用（每电机通道最多 1 台，需关联已启用的直流减速电机），在 Renode 端（`XYDMotorBench`）构建 10 ms 闭环与多物理场联动引擎，支持内置抗饱和位置式 PID 闭环调速（或切换观测联动模式由 STM32 固件接管）、一阶焦耳热壳温模型、转速平方与机械偏心故障（`2.5×`）振动估算及过流/过温故障锁存自动切断（切入 TB6612FNG 短接制动）；自动跨阶段推送实时壳温至 `TMP102`、负载电流/总线电压至 `INA180`/`INA219` 及振动幅频至 `ADXL345`，与电源、双电机、双编码器、TB6612FNG 及全部工业传感器共 13 个模块零冲突共存；配套 8 模块一键综合模板 `Modules/motor-comprehensive-bench.json` 与 `stm32-lab-check --motor-bench`。

## v0.15.3 · 开发中 · [发布说明](docs/releases/v0.15.3.md)

- **Build 77**　新增可调直流电源（电压调节、限流、功耗观察）：支持 `0–30.0 V` 电压调节、`50–5,000 mA` 限流阈值与 `5V/7.4V/12V/24V` 快捷预设，零额外 GPIO 占用（单实验台最多接入 1 台主电源），可独立运行或自动向已接入的 TB6612FNG 实时供电并汇总双路直流减速电机电流；完整实现恒压（`CV`）、恒流限流降压（`CC` 联动电机降速）与过流保护锁存关断（`OCP`）三态切换，实时监测瞬时功率、峰值电流/功率与累计电能（`mWh`），支持附加台面虚拟负载与单步推进；配套 `Modules/dc-power-supply.json` 与 `stm32-lab-check --dc-psu`。

## v0.15.2 · 开发中 · [发布说明](docs/releases/v0.15.2.md)

- **Build 76**　新增 AB 相编码器与霍尔测速传感器（自动反馈、测速、方向识别）：挂载至已启用的直流减速电机通道 A 或通道 B（每通道最多 1 颗，支持双轮独立反馈）；默认 `A=PB8 / B=PB9`（可选 Z 相零位索引，通道 B 可选 `PC0/PC1`），与 TB6612FNG、双电机及第二阶段全部工业传感器零冲突共存；Renode 端实时耦合 `XYDDCGearedMotor` 输出轴转数与转速，自动生成 4 相格雷码正交边沿（`00→10→11→01`，支持 4 倍频有符号计数与 CW/CCW 方向识别）或单路霍尔脉冲，实时输出等效 PPR（转子端安装自动乘以减速比）、脉冲频率、M 法测速 RPM、Z 相整圈计数，并支持宿主机手动正反向步进测试与清零；配套 `Modules/motor-encoder-feedback.json` 与 `stm32-lab-check --motor-encoder`。

## v0.15.1 · 开发中 · [发布说明](docs/releases/v0.15.1.md)

- **Build 75**　新增直流减速电机（转速、惯性、负载、启动过程）：挂载至已启用的 TB6612FNG 通道 A 或通道 B（同一驱动器支持双轮差速各挂 1 台，零额外 GPIO 占用，与全部工业传感器零冲突共存）；内置 `GA25-370 (12V · 30:1)`、`N20 (6V · 50:1)` 与 `JGB37-520 (12V · 高扭矩)` 预设，完整建模一阶转动惯性时间常数 $\tau_m$、启动大冲击电流（$I_{\text{inrush}} = V/R_a$）及峰值锁存、反电动势随转速建立后的稳态电流回落、外部负载扭矩导致的转速下降、短接能耗制动与自由惯性滑行差异、机械堵转故障以及累计输出轴圈数（为后续编码器反馈奠定物理基础）；配套 `Modules/dc-geared-motor.json` 与 `stm32-lab-check --dc-motor`。

## v0.15.0 · 开发中 · [发布说明](docs/releases/v0.15.0.md)

- **Build 74**　开启第三阶段「电机与运动控制」，新增 TB6612FNG 双路 H 桥直流电机驱动器（双路电机驱动、正反转、制动）：支持独立双通道 A/B 控制引脚（`PWMA/AIN1/AIN2`、`PWMB/BIN1/BIN2`）与可选 `STBY` 待机引脚（留空默认硬件上拉常使能），默认 `PD12/PD3/PD6` + `PD13/PC2/PC3` + `PA8`（`VM=12 V`、`1.2 A` 限流），与第二阶段全部六颗工业传感器零冲突共存；Renode 端实时解码 STM32 硬件定时器 AF PWM（`TIM1–TIM8`）及 GPIO 边沿/直流 PWM，严格按东芝 TB6612FNG 真值表计算正转（CW）、反转（CCW）、短路制动（Short Brake）、滑行停止（Stop）与待机（Standby）状态及等效输出电压，并支持宿主机在线调压、强制待机与单路覆盖调试；配套 `Modules/tb6612fng-driver.json` 与 `stm32-lab-check --tb6612`。

## v0.14.5 · 开发中 · [发布说明](docs/releases/v0.14.5.md)

- **Build 73**　新增电压分压模块（电阻参数、模拟电压输出），完成第二阶段「工业传感器」全部里程碑：支持可配置上/下分压电阻 `R1`、`R2`（`100 Ω–10 MΩ`，内置 `2:1` / `5:1` / `10:1` / `16:1` 常用工业预设）、输入电压 `0–100 V` 与 ADC 参考电压 `1.8–3.3 V`；实时计算分压比、模拟输出电压、12 位 ADC 原始值、过压钳位状态、分压支路电流（`µA`）、总功耗（`mW`）及戴维南等效输出阻抗 `R_th`（辅助计算 STM32 ADC 采样时间），默认接 `PA1 (ADC1_IN1)` 并直接驱动 STM32F407 `ADC1` 与虚拟示波器，与 INA180（`PA4`）及全部 I²C2 传感器零冲突共存；配套 `Modules/voltage-divider.json` 与 `stm32-lab-check --voltage-divider`。

## v0.14.4 · 开发中 · [发布说明](docs/releases/v0.14.4.md)

- **Build 72**　新增 MPU6050 六轴运动传感器（六轴运动、姿态变化、中断）：挂载于板载 J11 I²C2（`PB10/SCL`、`PB11/SDA`，地址 `0x68`/`0x69`，支持与 TMP102、INA219、ADXL345 四传感器共总线）；完整实现 `WHO_AM_I (0x75=0x68)`、`PWR_MGMT_1`、`GYRO_CONFIG`（`±250/500/1000/2000 °/s`）、`ACCEL_CONFIG`（`±2/4/8/16g`）、`MOT_THR`、`INT_PIN_CFG/INT_ENABLE/INT_STATUS` 与 14 字节大端突发读取（`0x3B–0x48` 三轴加速度 + 芯片温度 + 三轴陀螺仪）；支持欧拉角（Pitch/Roll/Yaw）重力投影、陀螺仪角速度积分、运动冲击中断及硬件 `INT` 引脚联动（默认 `PB4`）；配套 `Modules/mpu6050-imu.json` 与 `stm32-lab-check --mpu6050`。

## v0.14.3 · 开发中 · [发布说明](docs/releases/v0.14.3.md)

- **Build 71**　新增 ADXL345 三轴加速度计（三轴加速度、FIFO、振动模拟）：挂载于板载 J11 I²C2（`PB10/SCL`、`PB11/SDA`，地址 `0x53`/`0x1D`，可与 TMP102、INA219 等共享总线）；完整实现 `DEVID (0xE5)`、`OFSX/Y/Z`、`BW_RATE`、`POWER_CTL`、`INT_ENABLE/MAP/SOURCE`、`DATA_FORMAT`（`±2/4/8/16g` 与 `FULL_RES`）、`DATAX0–DATAZ1` 6 字节连续读、32 槽位硬件 FIFO（Bypass / FIFO / Stream / Trigger 及 Watermark / Overrun 状态）、正弦振动模拟与 `INT1` GPIO 中断联动（默认 `PB5`）；配套 `Modules/adxl345-accel.json` 与 `stm32-lab-check --adxl345`。

## v0.14.2 · 开发中 · [发布说明](docs/releases/v0.14.2.md)

- **Build 70**　新增 INA219 I²C 功率检测传感器（电压、电流、功率检测）：挂载于板载 J11 I²C2（`PB10/SCL`、`PB11/SDA`，`0x40`–`0x4F`，支持与 TMP102 等不同地址器件共总线）；完整实现 `0x00` 配置、`0x01` 采样电压（`10 µV/LSB`）、`0x02` 总线电压（`4 mV/LSB` + `CNVR`/`OVF`）、`0x03` 功率、`0x04` 双向电流与 `0x05` 校准寄存器（支持固件实时写校准与 `RST` 软复位）；配套 `Modules/ina219-power-monitor.json` 与 `stm32-lab-check --ina219`。

## v0.14.1 · 开发中 · [发布说明](docs/releases/v0.14.1.md)

- **Build 69**　新增 INA180 电流检测放大器（电流采集、增益、ADC 联动）：支持 A1/A2/A3/A4 四档固定增益（`20 / 50 / 100 / 200 V/V`）、可配置采样电阻（`1–10,000 mΩ`）与负载电流（`0–50 A`）；实时计算采样压降、输出电压、满量程饱和钳位、电阻功耗及 12 位 ADC 读数，并直接联动 STM32F407 `ADC1`（支持轮询/中断/DMA）与虚拟示波器；配套 `Modules/ina180-current-sensor.json` 与 `stm32-lab-check --ina180`。

## v0.14.0 · 开发中 · [发布说明](docs/releases/v0.14.0.md)

- **Build 68**　开启第二阶段「工业传感器」，新增 TMP102 I²C 数字温度传感器（温度采集、阈值告警）：挂载于板载 J11 I²C2（`PB10/SCL`、`PB11/SDA`），支持 `0x48`–`0x4B` 7 位地址及多颗不同地址传感器共总线；实现 12 位标准与 13 位扩展温度寄存器编解码（`-55.0 °C` 至 `150.0 °C`、`0.0625 °C/LSB`）、`T_LOW`/`T_HIGH` 迟滞比较器与中断告警模式、可配置 `ALERT` 极性及硬件 GPIO 引脚联动（默认 `PE1`）；配套 `Modules/tmp102-sensor.json` 与 `stm32-lab-check --tmp102`。

## v0.13.2 · 开发中 · [发布说明](docs/releases/v0.13.2.md)

- **Build 67**　新增虚拟 CAN 节点（多节点通信、仲裁及错误诊断），完成第一阶段「工业通信」全部里程碑：支持在同一虚拟 CAN 总线上挂载多台独立命名的虚拟节点（周期广播、ID 匹配自动应答、在线/离线切换）；实现 ISO 11898-1 逐位非破坏性仲裁竞争模拟（低 ID / 数据帧 / 标准帧优先）与错误帧注入（Stuff / Form / ACK / Bit / CRC），联动 STM32 `CAN_ESR`（`LEC`/`REC`/`EWGF`/`EPVF`/`BOFF` 与 `SceIRQ`）及节点 `Error Active → Error Passive → Bus-Off` 状态机和一键 Bus-Off 恢复；配套 `Modules/can-multi-node-network.json` 与 `stm32-lab-check --can-node`。

## v0.13.1 · 开发中 · [发布说明](docs/releases/v0.13.1.md)

- **Build 66**　新增 USB-CAN 总线分析仪（报文收发、验收过滤器、总线监控）：支持挂载至与 CAN1/CAN2 同名的虚拟 CAN 总线，在宿主机端构造并单发/批量发送标准（11 位）与扩展（29 位）数据帧或远程帧（RTR）；内置最多 8 条 ID/掩码验收过滤规则（全部帧 / 仅标准帧 / 仅扩展帧）与只听监控模式，实时统计总线负载率、各 ID 帧频次与带发送源标识的 64 帧总线监控日志；配套 `Modules/usb-can-monitor.json` 与 `stm32-lab-check --usb-can`。

## v0.13.0 · 开发中 · [发布说明](docs/releases/v0.13.0.md)

- **Build 65**　新增 CAN 收发器（TJA1050 / SN65HVD230 / MCP2551）、STM32F407 bxCAN（CAN1 `0x40006400` / CAN2 `0x40006800`）与虚拟 CAN 总线：支持 3 发送邮箱、双 3 级接收 FIFO、28 组共享过滤器（32/16 位掩码与列表模式）、回环/静默模式、收发器正常/静默/待机模式切换、CAN1 ↔ CAN2 同总线互通及外部报文注入；配套 `Modules/can-tja1050.json`、`Modules/can-dual-bus.json`、`can-demo.S/.elf` 与 `stm32-lab-check --can`。

## v0.12.2 · 开发中 · [发布说明](docs/releases/v0.12.2.md)

- **Build 64**　新增 USB-RS485 虚拟主站、多设备组网与总线异常注入：支持从宿主机主动构造并发送标准 Modbus RTU（`0x03/0x04/0x06/0x10`）或原始 HEX 帧至 A/B 差分总线，与 MCU 及多台不同地址的 RS485 从站同总线组网通信，自动发现在线节点并记录带 CRC 校验的总线帧日志；内置 5 类异常注入（CRC 篡改、静默超时、总线噪声、总线冲突、额外延迟，支持单次触发或持续模式）；配套 `Modules/usb-rs485-network.json` 与 `stm32-lab-check --usb-rs485`。

## v0.12.1 · 开发中 · [发布说明](docs/releases/v0.12.1.md)

- **Build 63**　新增 RS485 温湿度变送器（Modbus RTU 虚拟从站）与寄存器配置：支持 `0x03/0x04/0x06/0x10` 功能码、CRC-16/Modbus 校验、`t3.5` 帧界定、异常码响应及 16 槽位寄存器表（湿度/温度/从站地址/波特率/校准偏移/用户区），实时温湿度滑块与手动写寄存器；配套 `Modules/rs485-th-sensor.json`、`modbus-rtu-demo.S/.elf` 与 `stm32-lab-check --modbus-slave`。

## v0.12.0 · 开发中 · [发布说明](docs/releases/v0.12.0.md)

- **Build 62**　新增 MAX3485 / SP3485 RS485 半双工收发器模型与模块卡片，支持 USART1/USART2 挂接、DE 与 `/RE` 短接或独立控制、无 DE 丢包、DE 提前拉低截断告警、本地回显、总线冲突与外部总线字节注入；配套 `Modules/max3485.json`、`Modules/sp3485.json`、`rs485-demo.S/.elf` 与 `stm32-lab-check --rs485`。

## v0.11.0 · [正式发布](https://github.com/JuneXue24/STM32F407-Studio/releases/tag/v0.11.0) · [发布说明](docs/releases/v0.11.0.md)

- [Build 61](https://github.com/JuneXue24/STM32F407-Studio/commit/20e1d174e2eda86492f4558e2f17c5a5d300b4c2)　[切换追踪](使用说明.md#rtos-watch)监听普通 FreeRTOS 固件在 PendSV 内写入的任务地址，支持同 Tick 多次切换、时间轴与独立 CSV，保留四档采样。
  - [中断区间验收](https://github.com/JuneXue24/STM32F407-Studio/commit/cd7e5971531fc54f48760afb2ee085352a2b4f11)　回归用返回时间减去中断耗时复原入口，再逐条比对独立入口记录和指针写入时间。
  - [正式版打包](https://github.com/JuneXue24/STM32F407-Studio/commits/v0.11.0/)　更新下载入口和中文手册，校验内置诊断、应用签名和下载文件。
- [Build 60](https://github.com/JuneXue24/STM32F407-Studio/commit/d5bec630890a8c89288656ff5e93cb0f6f77d7e0)　普通固件支持四档采样。长时档错开采样时刻，CPU 与时间轴可对照最近两次同档结果，支持独立 CSV。
- [Build 59](https://github.com/JuneXue24/STM32F407-Studio/commit/ec73551673753d559d76646a050d7f4dfd9eac88)　修复标准库初始化顺序、CHSEL 与 PL 读回及 USART 半字访问。区分未配置的收发方向和仿真模型限制。
- [Build 58](https://github.com/JuneXue24/STM32F407-Studio/commit/02a01b7011686be52fc8856fc6b580b727b7207a)　普通固件缺少任务目录时显示当前任务地址，支持手动采样、查看时间轴和导出地址汇总。
  - [地址导出兼容性](https://github.com/JuneXue24/STM32F407-Studio/commit/7b80624d92c5538d9422cf11d4a613fb6a3f5795)　拆分可选字段的字符串转换，保持九列 CSV 格式。
- [Build 57](https://github.com/JuneXue24/STM32F407-Studio/commit/8091a009ccf14960b3b2b09cf5a626509d1d3d6b)　预览应用内置八步离线示例，逐条解释二值信号量与互斥锁、循环等待和堆回收。
- [Build 56](https://github.com/JuneXue24/STM32F407-Studio/commit/cbb4fe2401c246ddfc0b2f424b6023a3e34b1d2b)　载入前检查 AXF / ELF 的内核对象、调试类型、采样与监测能力。支持复制检查报告。
- [Build 55](https://github.com/JuneXue24/STM32F407-Studio/commit/83cbad94c23ca24d091b52e736b3b23a7e60c451)　新增[有界条件暂停](使用说明.md#rtos-scan)，支持锁争用出现与解除、无限期等待环、低空闲量和连续空间不足。
  - [阈值输入修正](https://github.com/JuneXue24/STM32F407-Studio/commit/f8639ad158c61142a8363665a3c1ef76218c3d19)　统一窗口绑定类型，输入无效时禁用堆检查。
- [Build 54](https://github.com/JuneXue24/STM32F407-Studio/commit/91e83a42685dd06ad48226e3be593506830ae325)　独立窗口离线打开诊断 JSON，校验记录后逐条查看、对照并导出选中快照。
- [Build 53](https://github.com/JuneXue24/STM32F407-Studio/commit/abbe8f6b506820e000b3effb9ea2165e673c730d)　新增[诊断历史](使用说明.md#rtos-history)，可比较暂停快照、浏览堆块并导出 JSON。
  - [历史对照窗口](https://github.com/JuneXue24/STM32F407-Studio/commit/2b627fd43c94713e6739b3a8e07d4dbfc4ab1dd4)　选择快照起点和终点，查看空闲趋势和堆块地址范围。
- [Build 52](https://github.com/JuneXue24/STM32F407-Studio/commit/aa7ba2ed569117d9a8415353c0f5c0e0fea5ff94)　新增[任务诊断实验](使用说明.md#rtos-diagnosis)，比较优先级反转、双锁等待和堆碎片。
  - [依赖分析与堆校验](https://github.com/JuneXue24/STM32F407-Studio/commit/16f4ad803b94bcd9a4eb64b9796530ba59ea0d81)　区分带超时的等待环与无限期等待，按地址检查 heap_4 空闲块。
  - [诊断页与实验控制](https://github.com/JuneXue24/STM32F407-Studio/commit/a85b7edcfc306e1159cd37846e106654757ced05)　查看等待任务和锁持有者、两种等待时长与堆分布，导出诊断 CSV。
- [Build 51](https://github.com/JuneXue24/STM32F407-Studio/commit/cdd66641dd7ab91a5b41e17718a2fbd517ef70bd)　新增[同步与优先级继承](使用说明.md#rtos-sync)实验，用 K1 至 K4 对照锁持有者、等待任务、信号量计数、事件位和通知槽。支持同步快照 CSV。
  - [同步对象解析与按键回归](https://github.com/JuneXue24/STM32F407-Studio/commit/c3b39fb32abfc238f39e46edf6d96d117c2e1d00)　通过 DWARF 和暂停内存核对持锁者、事件条件和通知状态。
  - [同步窗口和通知数组修复](https://github.com/JuneXue24/STM32F407-Studio/commit/5d108b3933b13238e6ca5f9560c531e726508075)　识别 volatile 修饰的通知数组，展示事件位与优先级继承。
- [Build 50.1](https://github.com/JuneXue24/STM32F407-Studio/commit/8a4d306e217a8e85289b8d118851330343c2966d)　支持[直接导入普通 FreeRTOS 固件](使用说明.md#rtos-auto)，读取任务、保存的栈指针和全局消息队列，手动采样 CPU 与调度时间轴。
  - [自动解析与回归](https://github.com/JuneXue24/STM32F407-Studio/commit/8473451830f975dd7ad4fc53389203776bfd0756)　从调试信息取得字段偏移，以无钩子的 V10.5.1 固件核对暂停快照和离散采样。
  - [普通固件窗口和导出](https://github.com/JuneXue24/STM32F407-Studio/commit/bd65889d9bbffd25b88bf64bece3b4f7e886a995)　区分保存的栈指针和高水位，分开显示离散采样与真实切入。
- [Build 50](https://github.com/JuneXue24/STM32F407-Studio/commit/eaf2a719898eb26aef0363674a3aaea642d014c5)　新增 [FreeRTOS 消息队列](使用说明.md#rtos-queues)。按 K3、K4 观察生产者和消费者、FIFO 内容、环形槽位、阻塞与超时，导出独立 CSV。
  - [队列窗口与验收](https://github.com/JuneXue24/STM32F407-Studio/commit/4094936299daf9168725725e6f51d0b445a15284)　按接收顺序读取环形消息区，关联事件等待列表，增加 K3、K4 收发及异常输入回归。
  - [验收修复](https://github.com/JuneXue24/STM32F407-Studio/commit/611b2c28567bcde1247f98573d5640cfa052e7a5)　区分队列恢复与调度器恢复，校正收发测试。
- [Build 49](https://github.com/JuneXue24/STM32F407-Studio/commit/ffc726827db363ffcbbb00fd7ac1f9656688d39d)　新增 [FreeRTOS CPU 统计](使用说明.md#rtos-cpu)，按启动累计或自选区间查看 CPU 占用率、空闲占比和各任务用时。按 K2 切换 Logger 负载，导出统计 CSV。
  - [CPU 统计窗口和回归](https://github.com/JuneXue24/STM32F407-Studio/commit/e8aa5e1e93942b667c7d338e9b45abbb16e8b31e)　以空闲任务句柄识别空闲时间，在 K2 实验中验证负载下降与恢复，以及区间计数和内核总计数一致。
  - [实测记录](https://github.com/JuneXue24/STM32F407-Studio/commit/ca8e7400616df7b87bd2b3b1d72d6168413e8d2a)　补充三轮各 200 ms 的 CPU 占用率与栈余量对照数据。
- [Build 48](https://github.com/JuneXue24/STM32F407-Studio/commit/5ee69a4f1ae268a1ecdbe2f500ca1852c10689f9)　新增 [FreeRTOS 任务栈](使用说明.md#rtos-stacks)。对照分配量、SP 与历史最小余量，按阈值提醒并导出 CSV。按 K1 逐轮观察 1、3、5、7 层递归。
  - [栈窗口与实测](https://github.com/JuneXue24/STM32F407-Studio/commit/ee771e723de048f3fbe55c4593ee7a1fb54ef405)　对照内核高水位，7 层递归后余量为 31.6%。随后增加 35% 提醒选项，复测第五轮回到 1 层时的历史峰值。
  - [余量提醒与第五轮验证](https://github.com/JuneXue24/STM32F407-Studio/commit/4029aa77d559f60a29f7479396ea9d8a3918b8e0)　确认 30% 和 35% 两档行为，验证递归返回后的历史峰值。
- [Build 47](https://github.com/JuneXue24/STM32F407-Studio/commit/cd0ae3c7a57dd9f4cf42762e1fba1339e7c35ed5)　新增 [FreeRTOS 任务管理器](使用说明.md#rtos-tasks)。按状态筛选、按名称或 TCB 搜索，查看到期 Tick，跳转至最近一次切入，导出任务快照。按 K1 可恢复 Beacon 并观察 LED3。
  - [任务窗口与回归](https://github.com/JuneXue24/STM32F407-Studio/commit/152a5ed02238816f29a22670c83f2bbd369b50d2)　连接暂停快照、任务管理器与时间轴，验证按键、状态与历史记录回绕。
- [Build 46](https://github.com/JuneXue24/STM32F407-Studio/commit/b666ddd7eb554277b20cd24fa2663dd8f8fbdc6a)　增加 [FreeRTOS 调度窗口](使用说明.md#freertos)、暂停快照、按任务分行的 Tick 时间轴与 CSV。普通单核固件按符号提供基本字段。
  - [实验固件](https://github.com/JuneXue24/STM32F407-Studio/commit/c787c1b21121c84a3468d2f323495fe2b7640a96)　固定 FreeRTOS-Kernel V11.1.0，新增两个 LED 任务和 32 条切入记录。
  - [编译修复](https://github.com/JuneXue24/STM32F407-Studio/commit/02679255a95e4a2c6bb380785e5177329255a0bf)　补上内核静态内存提供函数需要的栈深度定义。
  - [使用说明与独立验证](https://github.com/JuneXue24/STM32F407-Studio/commit/0dcd3fefc5943bf302efa514b647ff04b76a0cbe)　补充内核接入和窗口操作。
  - [兼容性修复](https://github.com/JuneXue24/STM32F407-Studio/commit/c140131c652d29be1ec265d84f18ace828af03b2)　拆分 IDLE 帧导出表达式，保留原有列顺序和空值。
  - [切换中的快照](https://github.com/JuneXue24/STM32F407-Studio/commit/7d53260d0ef24742b98cbae7869be5529545ccf7)　暂停落在切换中间时标出上次完整快照并禁用导出。验收程序复核低优先级任务恢复执行。
  - [状态栏编译检查](https://github.com/JuneXue24/STM32F407-Studio/commit/40d8117f814328acefb84153140b8376328cae48) · [独立 SwiftPM 验证](https://github.com/JuneXue24/STM32F407-Studio/commit/e861275bab268117cd1580594652b1d6355964ae)　拆分版本文字，保留包内测试资源的访问权限。
  - [预览打包](https://github.com/JuneXue24/STM32F407-Studio/commit/ecb3608ddb823a0b39b8b3519ad8bdcaf040798d)　提前检查预览说明文件。

## v0.10.5 · [正式发布](https://github.com/JuneXue24/STM32F407-Studio/releases/tag/v0.10.5) · [发布说明](docs/releases/v0.10.5.md)

- [Build 45](https://github.com/JuneXue24/STM32F407-Studio/commit/6969d653f74d8bc9f1dddb1fc7788a31823cb612)　增加[2048 B 连续回绕实验](使用说明.md#dma-overflow)、按帧覆盖统计与手动模式下的发送后刷新。
  - [正式版打包](https://github.com/JuneXue24/STM32F407-Studio/commit/39b157b4f226e16cf5eba2ec5ae5fc9fe96534ca)　更新下载入口，核对应用版本号和解压后的手册、发布说明与源码版本。
- [Build 44](https://github.com/JuneXue24/STM32F407-Studio/commit/7d0ad0581539b3d296b7d288e2c14bca1d8e1f80)　[发送历史与 CSV](使用说明.md#tx-history)保留每路最近 32 次启动，记录首字节等待、通道、传输结果和原始字节。
- [Build 43](https://github.com/JuneXue24/STM32F407-Studio/commit/cf57fdf4a6fad733d10cd48c95b96046bb07e0e6)　新增[K1 排查串口发送实验](使用说明.md#tx-gate)，复现 DMAT 关闭、通道配置错误、恢复和重新装载。固件哈希只在解析时计算一次。
- [Build 42](https://github.com/JuneXue24/STM32F407-Studio/commit/02161228a8de2a71f93c0eb5fe471853ca30d9c2)　[发送检查](使用说明.md#tx-check)显示双串口发送配置、阻塞原因和实际写入 DR 的前 256 B。修正引脚页的本地化提示。
- [Build 41](https://github.com/JuneXue24/STM32F407-Studio/commit/1f1be32446494f340f8a7e58458dc5ae8f55734a)　[双串口波特率对照](使用说明.md#idle-rates)，暂停发送时按固件实际配置和编码长度计算推进时间。
- [Build 40](https://github.com/JuneXue24/STM32F407-Studio/commit/15a3cd34ae68c9cba8fae6d21f6b6ce2d23a62fe)　新增[逐字节地址与覆盖检查](使用说明.md#idle-writes)，按接收顺序或 SRAM 地址查看，支持单独导出。
- [Build 39](https://github.com/JuneXue24/STM32F407-Studio/commit/037af8679e64b08ca5be6679d963e561cf771e50)　[按 IDLE 帧查看 DMA 事件](使用说明.md#idle-timeline)，统计 HT、TC、缓冲切换、DMA 中断和异常。单帧导出保留原事件序号，明确提示覆盖。

## v0.10.4 · [正式发布](https://github.com/JuneXue24/STM32F407-Studio/releases/tag/v0.10.4)

- [Build 38](https://github.com/JuneXue24/STM32F407-Studio/commit/517dd366cee077aef7f0078ef027809136022314)　两路串口的 IDLE 帧各保留最近 32 条，每帧上限从 128 B 提升到 256 B。新增 255 B 响应和错误 CRC 示例，支持按校验结果筛选、复制 HEX、按串口导出帧 CSV。数据截断、DMA 拒收和长度不足均列为「未校验」。旧快照维持原有精度。
  - [文档与预览](https://github.com/JuneXue24/STM32F407-Studio/commit/acf81a9034ef8aa3e81a5f247e0dd1806d18496b)　重写首页，增加三维板卡正反面及立体预览，补齐构建内各次提交。
  - [发布提交](https://github.com/JuneXue24/STM32F407-Studio/commit/45f53a97fb94aaeb3aba5d8b94aaf70036b88921) · [实验与 CSV 字段](使用说明.md#idle-export) · [升级说明](docs/releases/v0.10.4.md)。修正 10 ms 固定推进量不足以收完长帧的问题。保留短帧步长，255 B 示例改为 30 ms，补测接收中途和完成时的状态。

## v0.10.3 · [正式发布](https://github.com/JuneXue24/STM32F407-Studio/releases/tag/v0.10.3)

本版汇入 v0.10.1、v0.10.2 及 v0.10.3 的 Build 21–37。[与 v0.9.6 比较](https://github.com/JuneXue24/STM32F407-Studio/compare/v0.9.6...v0.10.3) · [发布说明](docs/releases/v0.10.3.md)

- [Build 37](https://github.com/JuneXue24/STM32F407-Studio/commit/a243b93817aae134a1adcfb18b9e62578c8baf78)　对照最后一次 DMA 接收和固件读到 IDLE 的时刻。新增按数据流导出 CSV，恢复嵌入固件的双缓冲实验时按固件内容识别示例。
  - [正式打包](https://github.com/JuneXue24/STM32F407-Studio/commit/998cd46a1c13a74680f22d3fb8202ea4de1973fc)　重写项目首页，完整包带上更新日志，并从版本专页读取发布说明。
- [Build 36](https://github.com/JuneXue24/STM32F407-Studio/commit/7f995440f941ed15c2e22b938c43d2dbe63e5c6b)　增加 USART1/2 DMA 发送、M0/M1 双缓冲接收、DMA2 SRAM 复制。时间轴区分 HT、TC、缓冲区切换和 CPU 中断进出。
- [Build 35](https://github.com/JuneXue24/STM32F407-Studio/commit/5cc740d3e2282382b7153ea6e84caa01d25ccf44)　支持串口 DMA 普通与循环接收、NDTR 和 SRAM 预览。按固件读取 IDLE 的顺序保留帧，提供 Modbus RTU 功能码和 CRC 检查。
- [Build 34](https://github.com/JuneXue24/STM32F407-Studio/commit/5baeb303ac5087330aeef0a15c9481fbc75fd66a)　两个串口可分别选择 UTF-8 或 GBK。可校验原始 RX、比对 Flash / RAM / 串口数据，停机后编辑 HEX 或 ASCII 镜像并备份。
- [Build 33](https://github.com/JuneXue24/STM32F407-Studio/commit/4a91cc401b8a39477e0fe9cfb2473c799033dc78)　新增 30,000 字节、119 次页编程的跨页实验。可与 RAM 对照、查看写入历史、导出差异 CSV，并跳转到总线异常处。
- [Build 32](https://github.com/JuneXue24/STM32F407-Studio/commit/be7859e75d2a3b31cb2ce71972f12e3dd3660c29)　增加 AT24C02 随机读、逐位 ACK/NACK 和页查看器。修正 PB7 开漏输入读回。W25Q64 可逐字节对比外部文件。
  - [应答与文件核对](https://github.com/JuneXue24/STM32F407-Studio/commit/e9120ea73cd9517efe325bb30b77a2a65eaf919b)　加入 AT24C02 独立窗口和逐字节 ACK 记录，支持 W25Q64 与外部文件对照。
- [Build 31](https://github.com/JuneXue24/STM32F407-Studio/commit/f60824d88829db5425bf3ee47296ba5cb6a20184)　支持 SPI 采样边沿和协议诊断，预览跨页分段并验证 300 字节读写。修正多个片选边沿时间相同时的事务匹配。
  - [逐位时序](https://github.com/JuneXue24/STM32F407-Studio/commit/41efbb0e465e4c7cb0d6fa7f90dc868872e97ffc)　增加采样边沿、跨页编程预览和 300 B 实验，随后修正同一时间的片选匹配。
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
  - [镜像与通信记录](https://github.com/JuneXue24/STM32F407-Studio/commit/0259f82a07f730b95d1a8ab669767f5aff63b072)　接入两种存储器的镜像浏览、备份和操作历史。
  - [关联片选](https://github.com/JuneXue24/STM32F407-Studio/commit/346206da58786c5c45c5a19502d2f1be1d34e973)　把 W25Q64 记录定位至 SPI 片选有效区间。
  - [导入保护](https://github.com/JuneXue24/STM32F407-Studio/commit/1b0838d679c09e9ae75fddae505d5a7e42d7ed6d)　限制实际读取长度，重新校验同一路径下被替换的 BIN 文件。
  - [重置范围](https://github.com/JuneXue24/STM32F407-Studio/commit/e3efb74908cf764035ff1d349fe2b500cb558918)　仅在 EEPROM 和 NOR 模型中重置相关历史。

## v0.9.6 · [正式发布](https://github.com/JuneXue24/STM32F407-Studio/releases/tag/v0.9.6)

- [Build 20](https://github.com/JuneXue24/STM32F407-Studio/commit/062e806d6fbbf186954008c5cf9921c7a394bfa0)　逻辑分析仪支持帧搜索、定位字节和逐位检查 SPI、I²C 采样边沿。修复转动视角后杜邦线投影刷新及启动检查等待问题。
  - [协议帧](https://github.com/JuneXue24/STM32F407-Studio/commit/58ffb4f2ae3c226ac41c337d61a2959585589b27)　实现帧检索、定位和采样边沿浏览。
  - [窗口检查](https://github.com/JuneXue24/STM32F407-Studio/commit/109564fe37d58d5de029e80d92f810da892904f8)　延长慢启动等待时间，读取最后一条界面检查结果。
  - [杜邦线](https://github.com/JuneXue24/STM32F407-Studio/commit/6b52a218b1252cb4b268a0706f26889ce44035fb)　视角改变时刷新排针投影，单独验证移除模块后的选择。
  - [发布复核](https://github.com/JuneXue24/STM32F407-Studio/commit/454419fb0c4d241b14bffd99cbd43fc34bd88656)　记录测试结果、下载包体积和 SHA-256。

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
  - [同步采样](https://github.com/JuneXue24/STM32F407-Studio/commit/33b74830d4a471fa52a6cedcef67182f267d6878)　让 ADC 和波形探针共用仿真时钟，验证微秒级脉冲序列。
- [Build 13](https://github.com/JuneXue24/STM32F407-Studio/commit/043143340eacac14c3d2705a8b4437c5d05c8e31)　接通 ADC1 到 DMA2 Stream0，增加双通道实验、SRAM 历史、NVIC 诊断与数字脉冲。补充方向检查和固件中断计数。
  - [ADC 数据路径](https://github.com/JuneXue24/STM32F407-Studio/commit/3132d71bbe58808aa8e13c30a7ed1e1b94c6914d)　接入 DMA2 Stream0，验证 SRAM、NVIC 和数字脉冲。
  - [诊断界面](https://github.com/JuneXue24/STM32F407-Studio/commit/314852e39eb39e6daf637bd1237c20cb8a0c23ac)　加入 ADC、NVIC 面板和可操作的 DMA 示例。
- [Build 12](https://github.com/JuneXue24/STM32F407-Studio/commit/2b6c2adccd9d71e885e7d373661e925dc7a3f26e)　最低系统与 SDK 升到 macOS 27，恢复原生 Liquid Glass 控件，校验应用和验收程序的部署目标。
- [Build 11](https://github.com/JuneXue24/STM32F407-Studio/commit/769d058574692559df91d8302b6f69b0fcdd1cd6)　调整工作台导航。示波器和逻辑分析仪可选择白底黑线等高对比主题，并验证波形的实际绘制颜色。
- [Build 10](https://github.com/JuneXue24/STM32F407-Studio/commit/de2ff5b1b4181379f78ac3daf1bbeb88299010e9)　双串口常驻底部，支持放大与返回工作区。简化常用操作，恢复仪器专注布局，验证两路终端可同时显示。
  - [双串口工作台](https://github.com/JuneXue24/STM32F407-Studio/commit/7c26e81ced3865517d8ca2ddafd42b1d3c981029)　加入常驻双路终端与快捷操作，后续调整仪器布局和控件密度。

## v0.8.0 · [正式发布](https://github.com/JuneXue24/STM32F407-Studio/releases/tag/v0.8.0)

- [Build 9](https://github.com/JuneXue24/STM32F407-Studio/commit/0bdde858c2b520d4c08188e0cbf067235f818389)　将课程配件整合到「我的模块」，共 13 类。新增实验工程、联动布局、引脚资源、寄存器检查和离线波形。修复窗口启动、未保存工程与固件引用保护。
  - [模块和工程](https://github.com/JuneXue24/STM32F407-Studio/commit/7926f394b31e6a2d01cc282c307141fe422a19cc)　迁移旧模块，加入自适应布局、工程保存与离线采集。
  - [调试联动](https://github.com/JuneXue24/STM32F407-Studio/commit/0bed627241b8d9d65956a96a936531a1d9966d44)　接入板卡控制、定时器只读检查、收发日志及窗口回归。
  - [启动与保存](https://github.com/JuneXue24/STM32F407-Studio/commit/c01369f9f3485fad583386739efec4977350bff5)　修正窗口激活和启动日志，切换实验时保护尚未保存的内容。
  - [发布复核](https://github.com/JuneXue24/STM32F407-Studio/commit/43c92400d32fdb240b72a3bffd8666505c696900)　记录 macOS 26 和 15 的窗口验证及分发包校验值。

## v0.7.0 · [正式发布](https://github.com/JuneXue24/STM32F407-Studio/releases/tag/v0.7.0)

- [Build 8](https://github.com/JuneXue24/STM32F407-Studio/commit/fbbaf7cb2c7d1b3a797de524ad01b78e947e34c5)　引入四通道示波器和 16 路逻辑分析仪、触发与导出。改进事件传输、环形缓冲覆盖提示及会话隔离，随包分发三维模型。
  - [仪器初版](https://github.com/JuneXue24/STM32F407-Studio/commit/036797f1d309a1780f9e0d049d5acb60c484f003)　接入虚拟示波器和逻辑分析仪。
  - [吞吐验证](https://github.com/JuneXue24/STM32F407-Studio/commit/5528e47963f42af36d4f76fa625d9a23514d1209)　增加压力固件及 macOS 打包任务。
  - [缓冲与隔离](https://github.com/JuneXue24/STM32F407-Studio/commit/80aa3691eae54218f11b941362b27a16301b9f6d)　验证覆盖计数，隔离多个 Renode 进程的会话文件。
  - [正式分发](https://github.com/JuneXue24/STM32F407-Studio/commit/39b3c06754a017e4513172a68c579b3183dafd01)　由发布分支上传通过验收的 Apple Silicon 包。

## v0.6.1 · [历史分发包](https://github.com/JuneXue24/STM32F407-Studio/raw/c431375b682cc41dc289d75670cd77e9ede89c84/dist/STM32F407-Studio-0.6.1-Mac.zip)

- [Build 7](https://github.com/JuneXue24/STM32F407-Studio/commit/c431375b682cc41dc289d75670cd77e9ede89c84)　采用深蓝底双层玻璃电路板应用图标。随后从原 Codex 项目迁移至独立仓库，保留已有版本源码与分发包。
  - [独立仓库](https://github.com/JuneXue24/STM32F407-Studio/commit/6f8e1f5907ce6a2b6acfc91f2d42a0f39cfa262d)　建立独立项目入口。
  - [迁移工具](https://github.com/JuneXue24/STM32F407-Studio/commit/11d0a249f013a01258925ebca4de9c5e240bc3bc)　添加一次性迁移与文件核验流程。
  - [导入历史](https://github.com/JuneXue24/STM32F407-Studio/commit/0e0cce37e731b65d05183e56cd0f4e4de7feaabf)　提取原项目提交，让工程直接位于仓库根目录。
  - [一致性核验](https://github.com/JuneXue24/STM32F407-Studio/commit/e6ad047ab46ee1552b2c4dd6e4296660f853840f)　记录迁移前后 Git 文件树摘要及 69 份文件的核验结果。

## v0.6.0 · [历史分发包](https://github.com/JuneXue24/STM32F407-Studio/raw/2807c526971ecbdcfb3765e8ea3bfe0ea6676e6b/dist/STM32F407-Studio-0.6.0-Mac.zip)

- [Build 6](https://github.com/JuneXue24/STM32F407-Studio/commit/2807c526971ecbdcfb3765e8ea3bfe0ea6676e6b)　增加光敏电阻、MQ-2 可调模拟量及阈值输出，提供 ADC1 双通道扫描、EOC 中断和串口读数示例，加入应用图标。

## v0.5.0 · [历史分发包](https://github.com/JuneXue24/STM32F407-Studio/raw/61036c82c7caeaa5b994a83e5b961ba1291e0b3f/dist/STM32F407-Studio-0.5.0-Mac.zip)

- [Build 5](https://github.com/JuneXue24/STM32F407-Studio/commit/61036c82c7caeaa5b994a83e5b961ba1291e0b3f)　新增超声波测距、多实例共阳与共阴 RGB、位置与连续旋转舵机。支持分类搜索、批量添加、参数设置和 JSON 模板。
  - [首批可追溯源码](https://github.com/JuneXue24/STM32F407-Studio/commit/3f45d1edc41541a62c86498fbc5b5301047f34cd)　加入超声波、多 RGB 和舵机仿真，后续提交分发包与验证记录。

## 早期原型

以下里程碑依据[项目维护记录](AGENTS.md#版本与接线)整理。独立仓库的逐次构建记录始于 v0.5.0，早期三维能力按原记录合并列出。

- **v0.4**　增加左侧板卡与独立窗口、原理图电路页和首批五类外接模块。
- **v0.2–v0.3**　实现可翻转的三维板卡，提供离线 HTML 查看器和 GLB 模型。
- **v0.1**　建立 Mac 固件仿真控制台。

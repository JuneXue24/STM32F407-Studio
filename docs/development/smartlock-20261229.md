# SmartLock Mac 原生工作台 · 2026-12-29

## 第一轮 · 00:30

北京时间 00:30 开始。云端 Debian 13 x86_64，Swift 6.2.3。请求 GPT-6.3 Astra high，平台目录列出该选项，未返回本次执行的模型细分版本、推理档位和环境模板名。仅写 Mac 原生应用、应用自检源码和交接。沿用 v1.1.1 Build 189。**代码已推送，Mac 未验收。**

从 `codex/smartlock-nightly-20261228` 的 `69474fdcc927d129523f212e2573356985a963e2` 分出 `codex/smartlock-native-20261229`。开始时远端尚无同名目标分支，上一轮未推送的本地候选在本工作区不可见。依照远端公开接口实现，不依赖未同步代码。第一轮最后的源码提交为 `03448a83752188ed71052b1c475a4a8cc77ab0aa`。后续从独立分支最新远端头接续，包含交接提交。未合并 main，未修改旧开发分支、标签或正式版本。

## 入口与数据边界

「仿真」与「F401 固件」菜单均提供以下窗口。共用 `model.smartLock`，沿用工作台的固件切换确认、忙状态和冷启动。加载自检会重置预设，单独更改预设不会改写上一次结果。开始新一轮运行时，现有控制器清空旧结果。仅用隔离合成数据，不接入门锁、真实凭证或外接设备。

| 提交 | 窗口或功能 | 可接续行为 |
| --- | --- | --- |
| 3630838 | GPIO 复用 | 可选六种双定时器自检。按原写入顺序显示最近 32 条，同刻不去重。区分总数、保留数、截断数、末态和全程匹配及重合高电平时间。复用 `saveMux` 和 `io.muxCSV`。不推算引脚波形。 |
| 74bc824 | MG200 指纹 | 自动按放、无手指、旧应答、错误校验和无应答。用上次报告显示 PC1、PC0、USART6 和登记计数。只有内置自检可导出事件 CSV。 |
| 57bd2d8 | MFRC522 读卡 | 单张固定合成卡、无卡、BCC 异常、轮询超时。教学固件可配置读卡按键，与 PA0 脉冲互斥。显示上次 SPI3 事件和实际按键注入状态，内置自检可导出元数据。 |
| d3aa7bf | 触摸键盘 | CY8CMBR3116 逐键、组合、断开及长按恢复预设。键帽定位、步进、相对时序和 BUTTON_STAT 仅作预览。实际记录为读取、NACK 和 XRES 计数。 |
| 8953b7b | FreeRTOS 观察 | 对带可识别符号的 F401 ELF / AXF 启用首次入口观测。显示六个函数的地址与首次时间，区分无符号、未观测和未命中。可另看已有十列 TSV。 |
| b792af0 | 任务切入 | 从「查看教学跟踪 CSV」导入独立实验的 schedule.csv。按场景、任务与序号定位，5 kHz 同节拍保序。 |
| 7f29d85 | 同步观察点 | 导入 sync.csv，核对 11 个观察点的任务、优先级、对端状态、事件值及等待节拍，可定位首个偏差。 |
| 6f056c1 | 任务栈 | 导入 stack.csv，检查七条记录的深度、PSP 回退与历史最小余量，按字或字节对照。 |
| 03448a8 | 原生自检 | 覆盖预设重置、窗口复用与缩放、错误文件保留及重新载入。 |

CSV 仅接受 256 KiB 以内的本地普通文件，按现有独立教学脚本固定列解析，拒绝符号链接。无法证明文件来源、未被修改或未丢失恰好以 IDLE 结尾的尾段。导入与当前固件采样相互独立。运行接口只报告首次函数入口，不能从中重建调度、同步或栈记录。寄存器、协议和固件返回值仅解释各自公开字段。

## 云端实际检查

- 分阶段先列暂存文件，执行 `git diff --cached --check`、Swift 语法解析及两个菜单到窗口 ID 的静态核对。每个阶段提交后推送独立分支并用 `git ls-remote` 核对。对基线至 03448a8 的 15 个 Swift 文件合并运行 `swiftc -frontend -parse -target arm64-apple-macosx27.0` 和 `git diff --check`，退出 0。
- 在工作树外用 Linux Swift 前端解释执行源码片段。GPIO 使用已有 PinMode、定时器快照、SmartLockIO、SmartLockMuxTrace 及合成测试行，检查 0、32、37 和 UInt64.max 总数的同刻写入顺序、17 列 CSV 序号、截断和累计值，通过。
- 另将现有 LabFailure、KeypadMode 和新增的 SmartLockKeyPreview、SmartLockRTOSImport、Workspace/SmartLockNativeCheck 合并为临时 Swift 源，移除模块导入后调用 `checkSmartLockNativeModels()`，退出 0。覆盖五个键盘模式、时序及校验值、同节拍顺序、CSV 越界及错误输入、同步偏差、栈回退、读取临时合成 CSV、拒绝符号链接、失败保留及成功重载。
- 未做 macOS SDK 类型检查、Xcode、签名、打包、CI、原生窗口或面板实测、Renode 联测、实板或完整回归。本轮未执行 WorkspaceCheck 中的应用自检流程，语法解析不保证 SwiftUI 构建通过。上一轮验收数字不沿用。

## 第一轮结束时的接续建议

先核对远端分支头、本文件及 [上一轮记录](smartlock-20261228.md)。继续限制在云端 Linux 的 Mac 应用源码。可优先补充三类输入的跨冷启动报告对照和预设变更提示，并覆盖多窗口共享状态及错误恢复。保留未验收标记。实时指纹按放、任意 UID、多卡热切换、逐键运行中注入、逐触摸采样及实时调度流均缺少相应公开接口，本轮未扩展底层。缺少原课程同构建 AXF / HEX，不能把独立实验套用到该程序。

## 第二轮 · 06:40 北京时间（本次最后一轮）

核实 `codex/smartlock-native-20261229` 起点为第一轮交接 `048b1a1762a2af90a665a352e51bc1f64804d250`。最后一笔源码提交 `b098183fb68919e5dca294612f5908f60c956e4d`，后续由同一分支最新远端头接续，包含本文。仅改 VirtualLab 的 Mac 源码、应用自检与交接，仍为 v1.1.1 Build 189。云端 Debian 13 x86_64，Swift 6.2.3。请求 GPT-6.3 Astra high，目录列有此选项，实际模型细分版本及推理档位未返回。云端环境状态为 running，未返回模板名。未启动额外轮次。

### 入口与状态

| 提交 | 操作及边界 |
| --- | --- |
| 131a834、e4922b7 | MG200、MFRC522 和 CY8CMBR3116 窗口可恢复上次相应预设，读卡按键恢复受 PA0 脉冲与掉电设置约束。修改只影响下次冷启动。用同一固件采样两次，对照各自模型字段，可固定其中一次，再切换场景。 |
| 7252852、d9df643、b098183 | 从「仿真」或「F401 固件」打开「F401 启动对照…」。分列提交的启动参数、采样、三类输入、内部输出、语音反馈及函数首次入口。只看变化时保留新增与缺失字段。点击采样点可与主面板同步，也可跳到首个异常号 3–6 的采样点。内部输出统计不表示实际引脚通断。 |
| 4406ad8、6182f07 | FreeRTOS 窗口的「查看教学跟踪 CSV…」可同时选切入、同步、栈各一份。按表头分组，整批校验后一次替换对应类别。支持各场景首次切入节拍对照、到指定节拍或之后首条定位、同刻计数、同步偏差巡查与等待时间、栈下移量。语音与任务窗口共享同一份独立入口 TSV。可关闭错误提示或移除记录，保留源文件。 |
| 972d1d9 | 语音窗口的「按命令对照事件与本地候选…」按纳秒显示 PC5 解码起点、NV400F 模型事件与 CPU 首次入口。波形缺失或覆盖时跳过解码。同刻只保留各自来源内部顺序。命令值仅为筛选条件。可为记录中出现的命令备注本地合成 WAV / AIFF 候选，只查文件属性并在内存记文件名和大小，不解析、不播放、不推定真实语音内容。 |

**本轮替代第一轮的结果清理行为。** SmartLockBench 在调度前保存参数。启动未返回新报告时保留旧报告、当前采样点和基准，并标记最近一次失败。若收到新报告后校验失败，该次仍可查看，另标异常。只在新报告到达时推进序号，新的有效采样清除启动错误。对照仅留最近两次和一个可选的固定摘要，不另存完整串口流或存储镜像。参数对照不包括存储副本、型号与掉电设置。成功载入固件时清空采样、基准和语音候选，关闭工具窗口不清空。独立 CSV 和 TSV 不随固件切换而清空，不能当作本次固件采样。

### 云端实际检查及未验收项目

- 每次提交前列出暂存文件，运行 `git diff --cached --check`、从本轮起点的 `git diff --check`、Swift 语法解析与合成模型自检。按阶段快进推送同一独立分支并以 `git ls-remote` 对照。到 b098183 的第二轮改动仅涉及 24 个 VirtualLab Swift 文件。另对两轮所有变更 Swift 文件合并执行 `swiftc -frontend -parse -target arm64-apple-macosx27.0`，及八个窗口的双菜单、窗口 ID 和应用自检入口静态核对，均通过。
- 工作树外用 Swift 前端解释执行 `checkSmartLockNativeModels()`，合并所需 LabCore 源片段与应用纯逻辑。覆盖固定、解除、启动失败保留、回退和缺失字段、键盘预览、节拍同刻顺序、批量文件拒绝与恢复、移除不改原件、同步异常、栈回退、合成 PC5 与同刻模型事件、候选文件属性及拒绝符号链接。候选测试仅用单字节占位文件。无音频数据。
- 使用裁剪的 LabCore 声明和 Probe 类型在 Linux 单独类型检查 SmartLockBootHistory、SmartLockObservations、SmartLockVoiceReview、SmartLockKeyPreview、SmartLockRTOSImport 与 Workspace/SmartLockNativeCheck，退出 0。另用合成采样检查注入标记、故障、非输出 LED、波形缺失、首次入口零时刻与未命中、键盘自检字段隔离。用移除面板依赖的入口表状态代码核对临时 TSV 成功、失败保留、关闭提示、移除和切回示例，均通过。这些检查不包含 AppKit、SwiftUI 或完整 LabCore。
- 新增的双窗口共用基准、窄窗口渲染、关闭及切换固件后独立导入保留等应用自检只写了源码。未连接 Mac，未做 Xcode、Mac CI、窗口及系统面板实测、Renode 联测、实板、打包或发布。未改 main、旧分支、标签、工作流、固件、LabCore、仿真模型、网页或其他平台。

### 后续接手

先检查分支远端 SHA 与工作树。若另获 Mac 验收授权，优先核对原生构建、双外观及窄窗口，连续两次同固件采样和固定后第三次采样、无新采样失败及校验失败的区别、三类文件批量选择及取消、表格在两个窗口间共享、切换固件后备注清理。实时指纹、逐键运行中输入、多卡热切换、任意 UID、连续任务调度与真实语音映射均保留接口缺口。未验证原课程对应 AXF / HEX。

## 09:27 · 用户手动接续原生验收

北京时间 2026-12-29。原云端检出在 d47052c，保留已有 stash。抓取后确认 229002e6f3da7b15fc4bc511a60e5713cc1fd034 从 69474fd 快进 19 个提交，以此为开发基线。未用上一夜独立候选 e24c998 覆盖当前窗口。补查历史记录，d47052c 的 Linux evening-d470-release 退出 0（485 XCTest、94 Swift Testing），e24c998 的 Mac 双外观复用检查退出 0，均仅属旧代码。请求的模型和实际服务配置无法独立核对。

在用户授权的独立临时目录，用 Apple Silicon macOS 27.3 (26C62) 与 Xcode 27.3 (27C47) 运行 229002e。Source 下使用 xcodebuild -scheme STM32VirtualLab-Package -destination 'platform=macOS,arch=arm64' -configuration Debug -disableAutomaticPackageResolution -jobs 4 CODE_SIGN_IDENTITY=- test，独立 DerivedData 和 xcresult。09:30:10 退出 0，582 项通过，无失败或跳过。package-app.sh、codesign --verify --deep --strict 通过。STUDIO_CHECK_STORAGE_PANELS=1 与 STUDIO_SMARTLOCK_VOICE_RENODE 指向临时 Renode，运行 smoke-ui.sh，09:31:33 退出 0。两种外观均验证八个菜单窗口的复用、520 × 460 pt、基准共享、导入失败保留、文件面板取消和四种合成 NV400F 场景，共八次虚拟 CPU 启动。

启动对照新增 EEPROM、W25Q 和一次性掉电参数，独立显示实际读写与拦截计数。不保留存储字节或路径，一次掉电被消费后不提示用户修改。新增与 CPU 报告核对，结果后记。

### 存储与探针联测

24bc0d2 在 Apple Silicon 临时副本上以 Xcode 27.3 执行 Debug test，退出 0，582 项通过。package-app.sh 退出 0，codesign 深度验证通过。使用 STUDIO_SMARTLOCK_RENODE、STUDIO_SMARTLOCK_EEPROM=c04 执行 smoke-ui.sh，09:34:56 退出 0，浅色和深色各 9 次虚拟 CPU 冷启动，含 1 ms 与 7 ms 掉电。启动历史区分提交的掉电请求与后续实际结果。

新增「内部输出」PB4、PB3 匹配时长与匹配期间通道为高的时长。单位为 ns，限内部通道与复用配置重叠。可在 Source 下用 bash Scripts/check-smartlock-mac.sh Debug mux /路径/Renode.app 验证六类复用实验。将 mux 换为 finger、reader、keys 分别检查同一固件下切换合成输入、首份固定基准、差异渲染与解除固定。nor 另查启动对照内的擦写计数。

### 复用与 FreeRTOS 跟踪

8c515e9602161adcdef65ea5f20693cd557c6608 的 Xcode Debug test 退出 0，582 项通过，无失败或跳过。打包和签名校验通过。签名应用以 STUDIO_SMARTLOCK_PROBE=mux 运行 smoke-ui.sh，09:38:28 退出 0。两种外观各运行 continuous、stopped、matched、gpio、mismatch、switching，12 次确认窗口渲染、复用报告及 CSV，包含 3 ms 两次写入的先后顺序。

FreeRTOS 跟踪对照增加各场景不同节拍的切入顺序与原序号跳转。仅对比同一文件的教学记录。应用自检增加真实多选面板取消和保留三组记录的验证。STUDIO_CHECK_TRACE_PANELS=interactive 仅供单独交互验收，要求选择本次临时目录中的三份合成文件。

### 三类输入与多选交互

8c515e9 签名 Debug 应用，STUDIO_CHECK_STORAGE_PANELS=1、STUDIO_SMARTLOCK_PROBE_RENODE 指向临时 Renode。按下表分别设置 STUDIO_SMARTLOCK_PROBE 并调用 bash Scripts/smoke-ui.sh，全部为内置合成探针。每种外观使用同一份自检固件连续启动，固定首份，比较参数和对应观测组，最后解除固定并核对前次报告。切换固件清空启动历史。

| 选项 | 每种外观输入 | 共计启动 | 北京时间结束 | 退出码 |
| --- | --- | ---: | --- | ---: |
| finger | normal、absent、stale、checksum、timeout | 10 | 09:39:48 | 0 |
| reader | card、absent、bcc、timeout | 8 | 09:41:04 | 0 |
| keys | sweep、combo、absent、lesson | 8 | 09:42:25 | 0 |

b0a9ae710608c2879de2cf172c49bf82a03f583d 在相同 Mac 环境的 Xcode Debug test 于 09:40:12 退出 0，481 XCTest 和 101 Swift Testing，共 582 项，无失败或跳过。package-app.sh 退出 0，codesign 校验通过。09:43:36 浅色签名应用 STUDIO_CHECK_TRACE_PANELS=interactive、STUDIO_UI_CHECK=浅色 退出 0，在系统面板实际选中三份临时合成 CSV 并点击打开，校验路径集合及三组数据在同一修订载入。09:44:31 smoke-ui.sh 双外观退出 0，验证多选面板取消、保留原有三类记录与当前选择。同节拍顺序、首条原序号、空缺项与相同输入以合成数据及 SwiftUI 渲染自检核对。

### Mac Release 验收

09:40:21 从 b0a9ae7 另建独立临时副本，执行 bash Scripts/check-smartlock-mac.sh Release nor "$R"。Xcode 27.3、macOS 27.3 (26C62)、arm64，ENABLE_TESTABILITY=YES，仅供测试。xcresult 汇总 582 项通过，失败与跳过均为 0。XCTest 481 项，Swift Testing 101 项。签名为本机临时签名，codesign --verify --deep --strict 通过。打包与测试均使用本地合成资源。

另在相同 SHA 的 Mac 临时副本使用 Apple Swift 6.4.4，执行 swift test -c release -j 2 --scratch-path 指定独立目录。09:45:17 退出 0。XCTest 481 项通过，Swift Testing 18 个套件 101 项通过，另有空套件运行 0 项，未重复计入。macOS 无外部 Swift 依赖，SwiftPM 在这个副本移除了 Source/Package.resolved。验后已按 b0a9ae7 恢复并确认该临时工作树干净。

09:46:49 完整 Release nor 脚本退出 0，两种外观各 8 次虚拟启动，四容量编程、擦除、摘要与另存，第二次冷启动时并接 EEPROM，未发生 SPI 事务，整片数据保留。至此本次从 229002e 起各批次共计 80 次虚拟 CPU 启动。

09:46:54 另外直接运行 Debug 签名应用，经菜单选择一份合成 schedule.csv。点击打开后桌面辅助功能读取超时。应用采样显示主线程以等待系统事件为主，未证实为解析阻塞。09:49:59 结束该临时测试进程（SIGTERM，143），该次交互不计通过。新增仅在没有任务切入记录时可用的内置合成示例。将场景、行号与查询框合并更新，并用同一跳转逻辑回归节拍 4 和 740。

### 原生跳转与窗口交互

078c6d0 的 Xcode Debug、Release 各 582 项通过，测试与打包退出 0。Debug 签名双外观自检 09:52:00 退出 0。正常启动应用，打开 FreeRTOS 观察窗口的「查看教学跟踪 CSV…」，载入内置示例。确认 4 tick 同节拍 First → Second，查看 normal 第 2 条后显示 First、4 tick、同节拍 2 条。依次点下一处显示 5 tick、740 tick，末尾按钮禁用。查看 silent 第 2 条后显示 IDLE、740 tick，移除后回到空状态。再次进入单文件选择时「打开」未启用，取消后窗口读取仍超时，09:54:26 结束该临时进程（SIGTERM，143）。未据此认定解析失败或通过。

跟踪窗口改用 beginSheetModal 异步附着文件面板，签名应用自检增加 SwiftUI 跟踪表单与选择器两层联测，验证返回时上层表单仍在。

### 最终应用验收与交接

源码 271dc2009e5926fc059ee04afcb6e478406b950b，延续 v1.1.1 Build 189。Apple Silicon、macOS 27.3、Xcode 27.3。使用独立工作树、结果包和本机临时签名，未改用户本地工程。北京时间如下。

| 检查 | 结果 | 退出码 |
| --- | --- | ---: |
| Xcode Debug，09:55:26 | 481 XCTest、101 Swift Testing，0 失败、0 跳过 | 0 |
| Xcode Release，09:57:01 | 同上，ENABLE_TESTABILITY=YES | 0 |
| 两次 package-app.sh 与 codesign --verify --deep --strict | 通过 | 0 |
| Debug smoke-ui.sh，09:56:17 | 浅色、深色返回上层表单，多选取消保留三类跟踪 | 0 |
| Debug 签名应用交互，09:57:08 | STUDIO_CHECK_TRACE_PANELS=interactive，浅色实际选择三份临时合成 CSV，点击打开并返回，校验路径集合及三类内容 | 0 |
| Release smoke-ui.sh，09:57:59 | 浅色与深色菜单、八窗口、520 × 460 pt、板型切换、跟踪表单与面板取消 | 0 |

正常启动 Release 临时应用，从「仿真 → F401 FreeRTOS 观察… → 查看教学跟踪 CSV…」进入。选中单份合成 schedule.csv 后，「打开」有时禁用。临时工程和系统临时目录下的同一 155 B 文件都未能完成此次单文件确认。取消后能立即回到表单，关闭表单后显示 0 / 3 类，10:02:10 从菜单正常退出 0。此退出码仅表示进程正常结束。**单选确认待验**，不能从三份选择成功或单文件解析自检推断通过，也未认定原因是辅助功能或 AppKit。

自本次 09:27 手动接续起，各提交合计 80 次虚拟 CPU 冷启动。最终界面改动复跑 Debug 和 Release 套件与桌面检查，未在最终提交重复全部 CPU 场景。保留原始 0x12 同构建 AXF / HEX、真实接线及实板待验。未扩展网页，未发布或改动主线、旧分支与标签。请求配置与运行时细分模型、推理档位、服务层不能等同，后者未独立读取。

## 第一阶段 · v1.1.1 Build 196

北京时间 2026-12-29。云端 /workspace/studio 快进至 8894476，保留原工作树。分支 codex/smartlock-native-20261229。规划中的 190–195 按功能合并开发，统一使用 196 验收，没有逐个版本发布。未改网页或用户工程。

- 5c4f544 分开单文件和批量导入，保留跟踪表单的异步面板。新增高忙和低忙区间统计。只合计匹配的开始与结束，首次入口按左闭右开归属。未闭合区间、无应答、拒绝不能充当完整播放。
- 31c06a19e085039c3440bb5618699511d0af787c 加入 SL01 存储工程、批量编辑和 16 步撤销、异常实验与重新初始化引导。仅显式另存，不自动写入磁盘。绑定载入后的 Flash 内容，内置首次开机三种练习共享标识。临时文件与目标使用同目录硬链接发布，拒绝覆盖。完整性摘要不提供身份认证。恢复只接受受限长度的普通本地文件，先校验后替换所有型号。编辑器仅编辑可写 EEPROM 副本，W25Q 擦写由虚拟 CPU 产生。

### 本轮验证

- 云端 swiftc -parse 覆盖 SmartLock 和 Workspace 检查源码，bash -n Source/Scripts/check-smartlock-mac.sh 及 git diff --check 退出 0。云端未进行 macOS 类型检查。
- Apple Silicon Mac 临时工作树，macOS 27.3 (26C62)、Xcode 27.3。Source 下 xcodebuild -scheme STM32VirtualLab-Package -destination 'platform=macOS,arch=arm64' -configuration Debug 或 Release，指定各自 DerivedData、xcresult、-disableAutomaticPackageResolution -jobs 4 CODE_SIGN_IDENTITY=- ENABLE_TESTABILITY=YES test。Debug 14:21:25、Release 14:22:27 各 582 项通过，0 失败，0 跳过。两次测试、bash Scripts/package-app.sh 与 codesign --verify --deep --strict 均退出 0。应用 Info.plist 核对 Build 196，仅为本机测试签名。
- 14:22:18 签名 Debug 应用，STUDIO_UI_CHECK=浅色、STUDIO_CHECK_STORAGE_PANELS=1、STUDIO_CHECK_TRACE_PANELS=single。在真实单选面板点选临时 schedule.csv，点击「打开」，验证替换后同步和栈仍在，退出 0。
- 14:23:46 Debug 签名应用执行 bash Scripts/smoke-ui.sh，启用 STUDIO_CHECK_STORAGE_PANELS=1、STUDIO_CHECK_PROJECT_DIR 指向新的空目录、STUDIO_SMARTLOCK_VOICE_RENODE 指向临时 Renode.app，退出 0。浅色和深色进程分别保存与读取同一工程，六种容量共 31,458,119 字节（含头和摘要），逐字节一致。拒绝错误固件、覆盖已有工程和损坏副本，验证批量越界与非法字节、连续撤销及异常预设。normal、inverted、stuck、silent 各两次，8 次 BUSY 区间核对。
- 14:25:58 Release 签名应用使用相同脚本和隔离目录，另设置 STUDIO_SMARTLOCK_RENODE、STUDIO_SMARTLOCK_EEPROM=c04，退出 0。两种外观每次依次检查 0x10、1 ms 掉电、0x16、0x11、0x12、0x14、7 ms 掉电、0x16、0x13。共计 18 次启动。这里的 0x12 是合成练习结果。
- 14:28:03 独立临时副本 swift test -c release -j 2 --scratch-path 指定临时目录，退出 0。481 XCTest，101 Swift Testing。SwiftPM 移除的 Package.resolved 已在临时副本按 HEAD 恢复。

### 单文件跟进

31c06a1 直接启动 Release，在普通跟踪窗口选中临时 schedule.csv 后「打开」仍间歇不可用，取消返回，菜单退出 0。79c72a6 在请求面板时激活应用并增加独立本地路径入口，复用同一 CSV 解析和失败保留规则。修订版 Debug 普通窗口读取遇到 ScreenCaptureKit -3811，14:29:08 结束本次临时进程，退出 143，未计入通过。

最终源码 79c72a64eb64506eefb6153da7b3aa7424afc809。Xcode Debug 14:28:23、Release 14:29:32 分别退出 0，均 582 项通过、0 失败、0 跳过，打包与签名验证通过。相同环境运行 smoke-ui.sh，Debug 14:29:59、Release 14:30:54 各退出 0，含两种外观、八个窗口、520 × 460 pt、板型切换、跨进程工程与撤销。最终只改跟踪窗口，26 次虚拟 CPU 启动与 SwiftPM Release 的证据来自 31c06a1。

普通 Release 从仿真菜单进入 FreeRTOS 跟踪表单，在「从本地路径导入单份 CSV」中输入 155 B 合成 schedule.csv 的绝对路径并读取成功，显示 Start，0 tick，优先级 3。普通单选面板「打开」仍出现启用后变灰，取消后保留该记录，关闭表单显示 1 / 3 类。首次开机窗口实点写入 AA 01 FF，核对地址 0–2 后撤销，恢复 FF FF FF。14:32:52 正常退出 0。另试按扩展名筛选的候选版本仍复现，未合入。下轮优先复查前台实体鼠标操作与辅助功能选择的差异，不能把单文件面板标作稳定通过。存储工程已验证序列化和跨进程读写，未逐个手点工程保存及恢复对话框。

Mac 本机临时测试包 Studio-B196-Mac.zip，unzip -tq 通过，SHA-256 a1bf75e29966b37c53d772370dcc14080458936019d111d448c74ab18eee3028。非分发签名。无网页改动，无实板操作，原课程同构建 0x12 AXF / HEX 仍缺。实际运行模型细分、推理力度与服务档位未独立读取。

## 第二阶段起步 · Build 197

北京时间 2026-12-29，分支 codex/smartlock-native-20261229，基线 b80145f，源码 18d4dacf4fc64759d1bf52df074f2739f4af425c。云端 Linux 完成 SwiftUI 开发，swiftc -parse、bash -n Source/Scripts/check-smartlock-mac.sh、git diff --cached --check 均退出 0。未改网页、固件、主分支或正式标签。实际模型细分、推理和服务档位不可独立核验。

「仿真 → F401 输入时间轴…」管理最多 64 步的内存预设。六步示例可暂停、回退、撤销和按顺序预览。选择匹配的内置自检后只提交当前预设，切换自检会重置启动对照。播放只按预览间隔更新状态，尚无运行中输入注入、跨模块认证或与 EEPROM 联动的完整流程。

### Mac 检验

- 14:44 起，在 macOS 27.3 (26C62) arm64、Xcode 27.3 (27C47) 临时工作树执行 `xcodebuild -scheme STM32VirtualLab-Package -destination 'platform=macOS,arch=arm64' -configuration Debug -disableAutomaticPackageResolution -jobs 4 CODE_SIGN_IDENTITY=- ENABLE_TESTABILITY=YES test` 及 Release，独立 DerivedData 和 xcresult。14:45:04 和 14:46:03 两批分别退出 0，各通过 582 项，0 失败、0 跳过。Scripts/package-app.sh 及 codesign --verify --deep --strict 全部退出 0。临时 Release 包 Studio-B197-Mac.zip 通过 unzip -tq，SHA-256 34b737fbc87bfad4fbaeb4ca723d96be82fafa6c2948f3ef6a72e54d02c97d3d。仅本机测试签名。
- 分批直接运行签名包 Contents/MacOS/STM32VirtualLab，STUDIO_UI_CHECK 指定外观，STUDIO_CHECK_STORAGE_PANELS=1，STUDIO_SMARTLOCK_PROBE_RENODE 指向临时 Renode.app，STUDIO_SMARTLOCK_PROBE 分别为 finger、keys、reader。reader 同时设置 STUDIO_SMARTLOCK_VOICE_RENODE。14:45:58 Debug 浅色 finger 五种退出 0。14:46:57 Release 深色 reader 和语音各四种完成，但此批单独指定了空的 STUDIO_CHECK_PROJECT_DIR，未提供浅色生成的 pair.slstore，跨进程恢复检查失败，整批退出 1。14:47:41 Release 浅色 keys 四种退出 0，并生成了配对工程。
- 14:48:40 Release 深色 reader + 语音共享前一批工程目录，重新逐字节复核六型号工程，UI_CHECK_OK，退出 0。共覆盖 17 种不同合成场景。应用内检查涵盖菜单打开与复用、520 × 460 内容区、关闭后模型保留、同刻排序、回退、取消、上限、错配拒绝和单步 CPU 提交。窗口通过菜单实际打开，预设及播放由应用内检查调用，未逐个手点按钮或验证关闭重开后的画面。无真实门锁、凭证或实板操作，不推断原课程 0x12。

## Build 198 · MG200 分步练习

源码 1a31bbaf1240fefc33671c3497e002dad44d31ef，云端 swiftc -parse 与 git diff --cached --check 均退出 0。Mac 临时目录 Xcode 27.3 按 Build 197 命令运行 Debug、Release，各 582 项通过、无失败和跳过，打包与签名检查均退出 0。Debug 浅色 finger 联测退出 0，原五种预设、错序、重复、取消后恢复通过。普通 Debug 实际点击三组按放和移开，PC0 在 1、5、7、11、13、17 ms 变化，USART6 接收 136 B，IDLE 17 次，固件结果 0x200。输入时暂停虚拟时钟，后三次采集自动完成。此前未跑 Release 应用联测。实点发现共用提示仍写运行中不可输入，本次修正说明。

## Build 199 · MFRC522 分步练习

2026-12-29，codex/smartlock-native-20261229，基线 1a31bba，提示修正 d039dfe，源码 97dbd6ea438cffe921cf620820580bb3b37f672f。云端 Linux 从仓库 Tests/Fixtures/SmartLock/CardLesson.c 生成独立合成教学 ELF，使用 Clang 17 和 LLD。两次 bash Source/Scripts/build-smartlock-card-lesson.sh 产物经 sha256sum -c 一致。swiftc -parse 与 git diff --cached --check 均退出 0。没有改动普通自检固件。

Mac 临时目录 21:07 起，macOS 27.3 (26C62)，Xcode 27.3 (27C47)，按 Build 197 的 xcodebuild test、package-app.sh 和 codesign 命令验证。
- 21:07:57 Debug 582 项通过，0 失败和跳过，构建测试与签名退出 0。
- 21:08:54 Debug 签名应用 STUDIO_UI_CHECK=浅色，STUDIO_SMARTLOCK_PROBE=reader，退出 0。四种预设、取消保留、拒绝乱序与重复、单次启动三次扫描、返回原自检均通过。读卡器事件时间 1000、6000、11000 µs，确认序号 1、2、3，轮询次数 4、1、4，选卡成功、无卡、选卡成功。
- 21:09:55 Debug STUDIO_UI_CHECK=深色，STUDIO_SMARTLOCK_PROBE=finger，退出 0。两批均设置 STUDIO_CHECK_STORAGE_PANELS=1 和 STUDIO_SMARTLOCK_PROBE_RENODE，使用相同 STUDIO_CHECK_PROJECT_DIR。五种预设、取消和六次手动输入回归通过，PC0 为 1、5、7、11、13、17 ms，RXNE 累计 136 B。
- 21:10:50 Release 582 项通过，0 失败和跳过，构建测试与签名退出 0。普通 Release 通过系统辅助功能操作「仿真 → F401 MFRC522 读卡 → 载入自检 → 开始放卡与移卡练习」。依次点击放入、移开、放入。应用显示 6、11、16 ms 三次结果，轮询 4、1、4 次，最终 0x522。输入时间轴载入示例后播放、暂停、下一步，关闭再开，仍为 6 / 64 和第 2 步无手指。临时测试包 Studio-B199-Mac.zip 的 unzip -tq 退出 0，SHA-256 f348e5ea258004f275dbec5e520b9fa19ddb83080c38f07840c4791a547c9e37。本机签名，未分发。
- 仅合成教学输入，未做实板验证，未使用真实卡或凭证。未逐项实测超时 45 秒和关闭练习时的取消，普通 Release 读卡实点范围不含异常预设。实际模型细分、推理和服务档位未独立核验。

## Build 200 · 键盘分步练习

2026-12-29，分支 codex/smartlock-native-20261229，自 aa92532 接续，源码 72754c64bacca2648ffb81199cc4b9cd9e9219fe。Linux 云端 swiftc -parse、git diff --cached --check 均退出 0。未改原内置键盘 ELF，模型仅在分步模式追加非零读取计数。预设仍使用旧版 16 字节快照。

- 21:17 起，在 macOS 27.3 (26C62) arm64 临时目录用 Xcode 27.3 (27C47) 执行 Build 197 所列 xcodebuild test、打包和签名检查。Debug 21:17:57、Release 21:20:43 各退出 0，各 584 项通过，无失败和跳过。新增两项 Swift Testing 检查，覆盖 12 个单键与一组组合键的映射、重复释放及快照异常。
- 21:19:06 Debug 签名应用 STUDIO_UI_CHECK=浅色，STUDIO_SMARTLOCK_PROBE=keys，退出 0。四个预设、取消保留、拒绝错序和重复、分步组合键、恢复逐键扫描通过。10、40、80、160 ms 顺序值为 0、2049、2049、2049，释放次数为 0、0、0、1。130 次读取，70 次非零。21:20:06 深色 finger 回归退出 0，两批共用 STUDIO_CHECK_PROJECT_DIR，设置 STUDIO_CHECK_STORAGE_PANELS=1 和 STUDIO_SMARTLOCK_PROBE_RENODE。
- 普通 Release 通过 macOS 辅助功能实点默认键 5，按下、继续保持、松开后返回 0x3116，顺序值 0x20，130 次读取、70 次非零、1 次释放。另一次在 40 ms 关闭窗口，重开提示取消并保留上一份报告。
- 21:22，等待首步超时后，普通 Release 显示「等待分步练习超过 45 秒」，保留上一份报告，开始按钮恢复可用。再次实点键 5 完整通过。只在模型测试覆盖所有选择，分步虚拟 CPU 联测覆盖键 5 和 7 + 9。非连续任意时刻输入，未做实板验证。
- 本机签名临时包 Studio-B200-Mac.zip 的 unzip -tq 退出 0，SHA-256 7a67634c73488b92091c15e4a2215c556ab92624d99451a1fe9f05abd06e08dc。未发布。实际模型细分、推理与服务档位未独立读取。

## Build 201 · NV400F 分步观察

2026-12-29，codex/smartlock-native-20261229，基线 11e967d，源码 66730196baec56e4a817f486d73831ac2448f0a2。Linux 云端 swiftc -parse 和 git diff --cached --check 均退出 0。未修改自检固件与语音模型。仅在采样点暂停虚拟 CPU 并读取同一时刻的模型快照及固件状态。

- 21:30 起，macOS 27.3 (26C62) arm64 临时目录，Xcode 27.3 (27C47)，沿用 Build 197 的 xcodebuild test、package-app.sh、codesign 命令。21:31:11 Debug 586 项通过，零失败与跳过，退出 0。
- 21:32:20 Debug 签名应用 STUDIO_UI_CHECK=浅色，STUDIO_SMARTLOCK_VOICE_RENODE 指向临时 Renode.app，退出 0。四种模式分别比较普通与分步启动的事件顺序、串口和固件结果，另验证取消保留、错序拒绝。正常与反相各四次暂停。持续忙在 165 ms 读到 0xE2，无应答在 75 ms 读到 0xE1。均为观察时刻。21:33:19 深色 STUDIO_SMARTLOCK_PROBE=keys 回归退出 0，两批共用 STUDIO_CHECK_PROJECT_DIR，启用 STUDIO_CHECK_STORAGE_PANELS=1。
- 21:33:59 Release 586 项通过，零失败和跳过，退出 0。两种配置打包和签名检查通过。普通 Release 从仿真菜单实点正常模式，40、75、125、165 ms 的 PC4 为 1、1、0、1，合成任务标记为 0、0、1、1。0x12 于 28.801 ms 开始，0x80 于 57.602 ms 被拒绝，0x12 于 108.801 ms 结束。0x34 自 137.405 ms 至 217.405 ms。完成采样后显示四个观察点和五个模型事件。
- 临时本机签名包 Studio-B201-Mac.zip，unzip -tq 退出 0，SHA-256 03e120707b885865008d28747c22a9da436bcb0823832be603017b1dccb49e74。未发布。普通 Release 实点仅正常模式。仅合成教学自检，无实际音频、实板和原课程同构建 0x12 AXF / HEX 证据。运行模型细分、推理和服务档位未独立核验。

## Build 202 · 分步练习独立 EEPROM 副本

2026-12-29，codex/smartlock-native-20261229，基线 770d66d。源码 e0e03838073d27cd36a8f1565c80aa540cbce8cc。云端 Linux 从 Tests/Fixtures/SmartLock/PracticeEEPROM.c 生成教学固件，重复 bash Source/Scripts/build-smartlock-practice-eeprom.sh 的产物 sha256sum -c 一致，swiftc -parse、git diff --cached --check 退出 0。

- 北京时间 21:49 起，macOS 27.3 (26C62) arm64，Xcode 27.3 (27C47)，按 Build 197 所列 xcodebuild test、package-app.sh、codesign 命令，在独立临时工作树检查。Debug 21:49:50、Release 21:52:30 均 588 项通过，零失败与跳过，退出 0。新增测试覆盖两种容量、七类记录、文件截断、异常字节与拒绝覆盖。
- Debug 签名应用 STUDIO_UI_CHECK=浅色，STUDIO_SMARTLOCK_PROBE_RENODE、STUDIO_SMARTLOCK_PROBE=keys、STUDIO_CHECK_PRACTICE_COPY=1，21:51:21 退出 0。两种芯片分别执行独立写入、冷启动无写回读、另存、文件回读、取消恢复。核对 0x5A 测试副本、启动报告编号和文件内容。深色 STUDIO_SMARTLOCK_VOICE_RENODE 四模式联测 21:52:29 退出 0，两批共用 STUDIO_CHECK_PROJECT_DIR 和 STUDIO_CHECK_STORAGE_PANELS=1。
- 普通 Release 实点语音正常分步练习，存储窗口写入 C02 并冷启动核对，系统另存面板成功。逐字节检查 256 B 文件，只有 0x040 起 D1 04，其余均 FF。新进程通过辅助功能选中文件，系统「打开」仍灰显，系统路径定位同样未能确认。取消未导入。未验证物理鼠标操作。
- 修订 139e0f768194c9e5b1bc146023a60118919a6a21 增加本地绝对路径入口，复用同一格式检查与回读。Xcode Debug 21:56:11、Release 21:57:21 各 588 项通过，零失败与跳过。打包、签名检查、unzip -tq 和 21:57:39 浅色 Debug 键盘及两容量联测均退出 0。临时 Studio-B202b-Mac.zip 的 SHA-256 为 11e4f1084f1de8f492796da298b3f6af02620404b143cb439d840fd84670fede，未发布。
- 22:01 前在独立进程普通 Release 展开路径栏，relative.bin 提示请输入本地文件的绝对路径。输入前一进程另存的文件路径后，窗口显示「冷启动回读通过，未执行写入。已核对 · AT24C02 · 语音 · 正常反馈 0x040 · D1 04 · 256 B」。随后 Python 逐字节断言退出 0。系统打开面板确认操作仍待验。仅合成教学仿真，未接入实物。实际模型、推理档位与服务层级不可核验。

### Build 202 · 最近练习与已核对副本对照

2026-12-29 北京时间 23:02，基线 bd4b7f6，源码 b53fc80628b7579c2f6fec828786e24f2078f64e。Linux x86_64 Swift 6.2.3，swiftc -parse 三个 Mac 界面文件、git diff --check 均退出 0。新增两容量各 7 × 8 组类别组合，含无本次结果，以及签名应用跨模块回读与取消后对照保留检查。swift test -c release -j 6 已启动，结果另记。系统面板明确允许单文件并使用「回读」提示，需独立验证确认操作。未变更副本格式。

- 3e0a4b8 在 macOS 27.3、Xcode 27.3，23:07:10 Debug xcodebuild test、打包、签名核验退出 0，xcresult 汇总 589 通过、无失败跳过。23:08:52 浅色签名应用 keys + STUDIO_CHECK_PRACTICE_COPY=1 联测退出 0。C02 和 C04A 均验证同模块、跨模块、取消后保留和工程隔离。

## Build 203 · 四模块分步进度

北京时间 23:10 从 3e0a4b8 继续。7bf04f2 进度窗口，Linux Swift 6.2.3 对新增和修改的界面执行 swiftc -parse，提取 PracticeOutcome 枚举声明与 PracticeProgress 状态代码执行 5040 种排列及各 7 次重复记录断言，退出 0。系统面板复用 .bin 选择配置，STUDIO_CHECK_PRACTICE_PANEL=1 检查取消，interactive 要求系统面板确认唯一合成文件。后续以 Mac 签名应用实测为准。

- 补录 3e0a4b8 Release 23:09:56，Xcode 589 通过、0 失败跳过，测试、打包和签名验证退出 0。
- f4851858995bbcad5ff47d983a5fbcb9958c2dbf，macOS 27.3 arm64，Xcode 27.3。沿用 Build 197 的 xcodebuild test 命令并加 ENABLE_TESTABILITY=YES。23:14:02 Debug、23:15:06 Release 各 589 通过、0 失败跳过。两套测试、package-app.sh、codesign --verify --deep --strict 均退出 0。临时 Studio-B203-Mac.zip 的 unzip -tq 退出 0，SHA-256 0cae1e935c1e1b1f689bbf4db4e48fa2c31882eca8bbc3103eedece9efe06f82。未发布。
- Debug 签名应用两次 UI_CHECK_OK，均启用 STUDIO_CHECK_STORAGE_PANELS=1。23:15:45 浅色 keys 联测同时设置 STUDIO_CHECK_PRACTICE_COPY=1 和 STUDIO_CHECK_PRACTICE_PANEL=1，进度窗口菜单、复用、520 × 460 缩放、关闭、系统面板取消与两容量读写对照、取消恢复及进度隔离通过。23:16:51 深色 STUDIO_SMARTLOCK_VOICE_RENODE 四种语音分别计入通过。两次退出 0。
- 23:18 前普通 Release 从进度窗口进入存储，系统面板定位到上轮临时目录后选中合成 .bin 文件，「回读」按钮可用。点击完成冷启动，显示未执行写入、AT24C02、语音正常反馈、0x040、D1 04、256 B 和本次尚无练习。返回进度仍为 0/4、0/7。此次未复现灰显，未推断先前根因。仅限教学仿真。

### Build 203 · 分步采样与任务切入定位

- 4f422c7 冷启动完成且检查无误后保存分步采样摘要。23:20:19 Debug、23:21:29 Release。签名 Debug 浅色 keys、深色 voice、浅色 reader、浅色 finger 依次于 23:21:59、23:23:03、23:23:57、23:24:52 UI_CHECK_OK，退出 0。逐项核对键盘 4 点、语音四种模式各自的采样、读卡 5 点、指纹 7 点。取消保持原摘要，副本读写不改变进度。
- 87d5caf 入口表六场景。23:22:54 Debug、23:24:01 Release。23:25:25 浅色 UI_CHECK_OK，退出 0。逐列切换基准进行渲染检查，验证 ±1 µs、0、1050 ms、缺测和错误文件导入保留。
- ba5c58369ceb8fda92b657ead393e2d21c9f2a00 节拍内首差异。23:25:20 Debug、23:26:33 Release。23:25:55 浅色、23:26:37 深色 STUDIO_UI_CHECK，STUDIO_CHECK_STORAGE_PANELS=1，均 UI_CHECK_OK、退出 0。验证同节拍第八次切入分歧、短序列缺项、无记录与索引越界。以上三次源码均沿用 f485185 的 Xcode 命令，两种配置各 589 通过、0 失败跳过，测试、打包、签名检查退出 0。临时 Studio-B203e-Mac.zip 解压检查退出 0，SHA-256 2520355028806351f6d4dee6479ad69a7bfde8df6875a148ae62ca086cec9f95。
- 普通 Release 通过 FreeRTOS 窗口选择入口表示例，以 normal 为基准，xPortStartScheduler 的 off 和 inverted 显示 −0.001 与 +0.001 ms，manual 缺少 Start_TaskFunction 符号。切入示例从 4 tick 的差异跳回 normal #2 First，优先级 2、800 µs。两种示例独立，均为手工合成，不证明原课程同构建固件或实板行为。

## Build 204 · 原生教学跟踪示例

- 前置 c9dc16f（Build 203），23:30:15 Debug、23:31:24 Release。23:30:55 签名浅色验收退出 0，普通 Release 由末处 740 tick 进入 silent 第 2 条 IDLE，再勾选对照回到第 3/3 处 740 tick。新跟踪从第 1 处开始。一份重复 fetch 长时间未完成，另一临时工作树已取回同一 SHA 并检查差异，结束卡住的 fetch。
- 5c64134713e2197c6074e6efeaec62162348d79a，23:32:58 Debug、23:34:08 Release。两次源码均用 macOS 27.3 arm64、Xcode 27.3，沿用 Build 203 命令。Debug 与 Release 各 589 通过，0 失败跳过，测试、打包和签名检查退出 0。Xcode Debug 日志含 IDELaunchSession 诊断启动等待警告。临时 Studio-B204-Mac.zip 解压检查退出 0，SHA-256 4d7a0db1b27d06c056283cd9a3b2b95d0d6ce389ef495867e49191d713bc80a2。
- STUDIO_CHECK_PROJECT_DIR 取临时目录、STUDIO_CHECK_STORAGE_PANELS=1、STUDIO_UI_CHECK 浅色 23:33:32、深色 23:33:59，签名 Debug 退出 0。检查三类示例共存、重复载入、同步异常、正常值和移除保留。普通 Release 菜单载入三处偏差，过滤显示 #4、#7、#11，两个同步选项均禁用。再载入栈示例，切换字节后容量 1536 B，每层数组 96 B，PSP 最多下移 360 B，返回后历史最小余量 968 B。示例仅为合成教学输入。

- d55db0fcd94b148a21104642740b1fc410559d4b，同环境。23:36:53 Debug、23:38:04 Release 各 589 通过，无失败跳过。测试、签名、打包及 unzip -tq 退出 0。Studio-B204b-Mac.zip 的 SHA-256 为 542135983174976dec2561f977749b5ec34b07147884f019e95a586bca58e40b。23:37:27 浅色、23:37:54 深色签名应用 UI_CHECK_OK，退出 0。普通 Release 勾选仅偏差后，队列区间显示 #9–11 和 4 tick / 800 µs，互斥量显示 #4–5 和 2 tick / 400 µs。返回后仍选中仅偏差。切换栈同深度对照与字节单位，#1→#7、#2→#6、#3→#5 分别恢复到 1400、1280、1160 B，历史最小余量均为 968 B。均为合成示例。

- 86515d6225f16a944eae6c55e8a1b000e24f2c0d，23:40:32 Debug、23:41:42 Release 均 589 通过，无失败跳过。沿用本节环境和命令，测试、打包、签名和 unzip -tq 退出 0。临时 Studio-B204c-Mac.zip 的 SHA-256 为 71498ad06e2c172277e20761fde65a1a39c135093c9bc3b43a9019820c122702。23:41:03 浅色、23:41:29 深色 UI_CHECK_OK，退出 0。三类独立状态覆盖单份替换、批量失败、移除与重载。23:42 普通 Release 选择同步偏差例，勾选仅偏差、聚焦队列，再打开栈示例并选字节和同深度对照。返回同步后关闭并重开面板，仍显示 4 tick、800 µs 和仅偏差，切回栈仍为字节及同深度对照。进程退出不保留。

### Mac 独立教学实验导出至原生窗口

2026-12-29 23:44–23:47，macOS 27.3 arm64，Python 3.9.6，Arm GNU Toolchain 16.2.Rel1，FreeRTOS-Kernel V11.1.0 dbf70559b27d39c1fdb68dfb9a32140b6a6777a0，Renode 1.17.1。由 Source 运行以下命令。H 为 Debug stm32-lab-check，R 为 Renode，K 为临时内核目录，out 为新建空目录。固件、跟踪文件和日志均留在临时目录。

```sh
python3 -B Scripts/check-smartlock-sync.py "$H" "$R" "$K" --csv "$out/sync.csv"
python3 -B Scripts/check-smartlock-sync.py "$H" "$R" "$K" --stack --csv "$out/stack.csv"
python3 -B Scripts/check-smartlock-schedule.py "$R" "$K" --csv "$out/schedule.csv"
```

- 前两条均退出 0。第三条原退出 1，Renode 提示主机翻译缓存从 536870912 限制到 134217728。2afb76f87e433381c708ce9b4e31dfb1933ba717 仅在 Darwin 保留并识别每次进程首条精确匹配的提示。单独执行诊断断言退出 0，重复、不同上限、附加错误、其他警告、CPU 错误、非法命令和 Linux 相同提示均继续拒绝。复跑第三条退出 0。
- 普通 Release 86515d6 在原有同步偏差、栈字节对照示例上使用「批量导入…」同时选择三个文件。normal、inverted、silent、stuck 分别显示 202、202、58、238 次，共 700 次。同步 11 条、零偏差。栈 7 点，PSP 最多下移 78 字，历史最小余量 296 字。切换后三类均显示对应文件名，旧示例筛选、单位和配对开关已重置。导入前后文件 SHA-256 相同。数据来自三个独立实验，不构成原课程 AXF / HEX 或实板证据。
- 原 Linux 工作区在切换后未列为可附加实例，先前 swift test -c release -j 6 的退出码未知。仅记录已取得的 Mac 结果。请求的模型、推理和服务档位无可核验运行字段。

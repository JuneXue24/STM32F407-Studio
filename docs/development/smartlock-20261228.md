# SmartLock 云端开发记录 · 2026-12-28

## 01:45–01:47 北京时间 · CI 输入与归档

新工作区 fetch 后确认 main 为 42d637d，前一开发分支为 82d47a12b492473852db305aee19597cb08dd21a（领先 8、落后 0）。从后者创建独立分支 codex/smartlock-nightly-20261228。保留 v1.1.1 Build 189，未看到本地 Build 190。仅隔离教学仿真，不上传用户固件或日志。实际模型细分版本、推理档位和服务 tier 不可读，均未知。

Debian 13 x86_64、Git 2.56.1、Python 3.12.14、Node 24.22.3。工作树外安装 Swift 6.2.3（Clang 17）、xPack Arm GCC 15.2.1、Renode 1.17.1 portable（.NET 10.0.15）。Renode 首次查询版本因默认配置目录只读退出 134，改用工作树外可写 HOME、XDG_CONFIG_HOME、XDG_CACHE_HOME 后退出 0。FreeRTOS-Kernel V11.1.0 固定 dbf70559b27d39c1fdb68dfb9a32140b6a6777a0。

- 临时克隆执行原 freertos-check 隔离复制，检查上级 docs/smartlock/NV400F-start.csv 退出 1。现按 Swift 测试相对位置复制该文件，并将其纳入路径过滤。工作流复制片段与 cmp 退出 0。
- 在副本移走 Source/Package.resolved 模拟 Mac 构建后缺失，原 tar 退出 2。改为 git archive HEAD -- Source，解压包再与 HEAD 锁文件比较。执行两份工作流 YAML 解析、各运行块 bash -n、新归档及 cmp 片段，再逐字节核对 759 个文件，合并退出 0。没有运行 GitHub macOS 作业、签名或发布。
- 仓库根目录执行 `python3 -B -m unittest discover -s Source/Tests/Headless -v`，52 项退出 0，含 Arm 探针重建。执行 `node Source/Tests/Headless/smartlock-startup.test.js`，192 项退出 0。Swift 测试另记。

## 01:51 · Build 190 离线报告检查

上一检查点 82b6d5a 已核对远端。首次 Chromium 直接打开 file:// 页面被管理员策略拒绝（ERR_BLOCKED_BY_ADMINISTRATOR，退出 1），未重试该访问。增加[独立浏览器回归](../../Source/Scripts/check-smartlock-browser.py)，断网环境以内存中的 HTML 和合成 File 测试，不请求外部资源。运行 `python3 -B Source/Scripts/check-smartlock-browser.py --chromium /usr/bin/chromium`，Chromium 156.0.8078.79 浅深色均通过，退出 0。屏宽 320、390、760、1280 CSS px，打印媒体宽度 600 px。确认双表参照、同刻两条记录定位、37 留 32、错误文件不替换和返回后的双表内容。只检查溢出和交互，尚未验收实际打印分页、Safari、系统文件选择、Mac 应用、Liquid Glass 和板型切换。

将现有 Node 回归加入 headless 工作流，解析 YAML 与执行 Node 192 项均退出 0。未为测试触发 main 或发布任务。

## 01:54 · Build 191 启动入口与离线负例

前一检查点 cbc71db 已核对远端。增加 vTaskStartScheduler、xPortStartScheduler 两个只读函数入口，Renode 上限同步为六个。新增 `compare-smartlock-startup.py --scheduler`，单独输出 10 列，不移动旧表字段。独立教学检查新增 off、manual，区分后加的 PC4 电平和模型应答。启动函数命中不代表启动成功。

- `python3 -B -m unittest discover -s Tests/Headless -v` 54 项和 `node Tests/Headless/smartlock-startup.test.js` 192 项均退出 0。此前单跑 SmartLock 23 项和 Node 后，查看多个日志时误用 tail 参数，外层命令退出 1。已用完整命令链重新验证。
- 从 Source 运行 `python3 -B Scripts/check-smartlock-timing.py "$R"` 和 `python3 -B Scripts/check-smartlock-signals.py "$R"` 均退出 0。341 个 PC5 边沿、37 个 PC4 采样、9 个接受和 9 个拒绝帧，BUSY 边界 ±1 µs 和同刻顺序通过。另验证内部通道 14 次统计、20 次定时器快照、GPIOB 截断与复位和串口隔离。这两项为独立监视器检查，不含调度器。
- Arm GCC 成功构建独立实验，nm 核对六个符号。此检查点尚未完成新 Swift 和六组 CPU 实跑，勿据此判定课程问题已复现。

## 02:00 · 调度器实跑、同一机器复位

核对远端 f6a733f。Linux Debug 首轮 `swift test -j 2` 为 481 项 XCTest、88 项 Swift Testing，退出 0。首轮编译期间已开始开发，以下列重新构建、重新测试为准。以 `swift build --product stm32-lab-check -j 2` 重建后，`swift test -j 2` 通过 482 项 XCTest 和 88 项 Swift Testing（含新增入口测试），命令均退出 0。命令行参数 28 项退出 0。Linux 使用 STUDIO_RENODE_TIMEOUT_SCALE=6，H 指向 Debug 工具，R 为 Renode，K 为上述内核。

```sh
python3 -B Scripts/check-smartlock-rtos.py "$H" "$R" "$K" --with-peripherals
bash Firmware/SmartLockRTOS/build.sh "$K" "$out"
python3 -B Scripts/compare-smartlock-startup.py "$H" "$R" "$out/teaching.elf" "$out/teaching.hex" --scheduler
```

两轮独立合成实验各六组，均退出 0。第二条构建命令实际先于第一轮进行。分别同挂其余五模型、只做启动对照，首次入口相同。见[六组验收](../smartlock/ACCEPTANCE.md#调度器与任务入口对照)。缺原发 0x12 课程同构建 AXF / HEX。

EEPROM 首次开机探针首次链接时 --gc-sections 丢弃向量表，改为 KEEP。第二次 machine Reset 未定义重置宏触发警告，补上同一 ELF 与 VTOR 重载。随后两次 C04 读数不全，日志确认 INFO 插在 0x00000002 中间。以上四次各退出 1。按既有信号脚本设 logLevel 2 保留告警及错误，最终 `python3 -B Scripts/check-smartlock-eeprom.py "$R"` 退出 0。C02 与 C04 均从 FF FF 写入，machine Reset 后经同一软件 I²C 读回 A5 5A，分别检查地址 0x020、0x120 和异常号。此项只验同一进程复位。跨进程镜像另记。

## 02:01 · EEPROM 显式跨冷启动

远端 a91c1cb 已确认。内置探针默认空白，只有显式请求才在隔离会话装载或导出合成镜像。新文件参数为 `--eeprom-in` 和 `--eeprom-out`。输出不覆写，保留源文件。模型的 Snapshot 仍只返回计数，另设专用方法处理临时介质。尚未模拟忙中断电，写入时点仍为 STOP。

- 从 Source 运行 `swift test -j 2`，482 项 XCTest、89 项 Swift Testing 均通过，退出 0。`python3 -B Scripts/check-smartlock-arguments.py "$H"` 通过 36 组，退出 0。
- `python3 -B Scripts/check-smartlock-eeprom.py "$R" --helper "$H" --cold-only` 退出 0。七次独立 CLI 冷启动。两种容量分别验证空白首次写入、另起进程导入并跳过写入、损坏标志保留三组，另测 C04 写保护一组。逐字节比对 256 / 512 B 镜像、原文件不变、教学固件单字节结果及读写计数。没有用户数据、课程固件或真实器件参与。

## 02:02 · EEPROM 离线编辑

前一提交 bbad327 远端一致。单文件[镜像编辑器](../smartlock/eeprom.html)按 32 个物理页显示合成数据。支持单字节修改、还原本页、最多 128 步撤销与重做、合成标志定位、下载副本。只用内存，不写回源文件。

执行 `python3 -B Source/Scripts/check-smartlock-editor.py --chromium /usr/bin/chromium`，Chromium 156.0.8078.79 两种外观均退出 0。复核后增加过长输入拒绝，再跑退出 0。覆盖 320–1440 px 五档宽度、C02 / C04A 末地址、越界与非法值、切换取消、坏文件保留、按键、撤销与三次下载逐字节比对。断网内存页，未测试原生 Mac 面板、Safari 或直接 file:// 访问。

## 02:05 · 补齐工作流审核摘要、时间轴实跑

前一检查点 347e1eb 已核对远端。单元测试通过后，首次执行 `--self-test` 退出 1，发现归档修复改变了 OfficialReleaseGovernance 中锁定工作流的 SHA-256。逐项复核 main / v* / 手动触发、Mac 编译与签名测试、归档和解压验证、release 的 needs: mac、同提交与摘要检查、不可覆盖已有发布以及重新下载核对。与 82d47a1 相比仅两处变更，分别是按 HEAD 归档以及复核解压锁文件。登记新摘要 17fda3c67e1da6c5ebae73a2a5c57e0b8120b03bf18ce7c96991ccc8b1ec501d，不放宽门禁。增加仓库级摘要一致性检查。未执行标签或发布动作。

工作树包含进行中的 W25Q 支持。重建后 Linux Debug `swift test -j 2` 482 项 XCTest、89 项 Swift Testing，仓库根目录 `"$H" --self-test Source/Firmware/board-fixture.elf` 245 条，Python Headless 55 项均退出 0。单独运行 test_workflow.py 和 headless.yml YAML 解析也退出 0。此前一次查看尚未生成的 gate-self 日志时 tail 退出 1，与测试结果分开。

用 EEPROM 阶段的独立 Debug 工具副本运行 `python3 -B Scripts/check-smartlock-io.py "$H" "$R" --timeline` 退出 0，九组 F401 合成场景逐一对比观测开关，GPIOB 时间轴和 Node 共 216 项检查，含基础 192 项。未使用实物或用户固件。

## 02:07 · SPI1 NOR 四容量及分区统计

远端 0ec286c 已核对。新增 `--nor-in` 和 `--nor-out`，复用 XYDNor 对隔离会话副本的完成提交。W25Q16/32/64/128 仅为教学选项。真实 U10 未确认。不从非 FF 数据猜测分区。

- Linux Debug `swift test -j 2` 482 项 XCTest、89 项 Swift Testing，`check-smartlock-arguments.py` 41 组，均退出 0。
- `python3 -B Scripts/check-smartlock-nor.py "$H" "$R"` 首轮退出 1，W25Q16 通过，W25Q32 第二次启动恰遇并行构建重链 CLI，系统在执行时返回 PermissionError 13。重链完成后确认文件可执行且自检通过，单独复制工具和资源并 cmp 比对，用这份固定副本完整复跑退出 0。四种容量各两次启动。第一轮逐字节检查内置探针编程、回绕及擦除后的文件；在测试副本另写扇区边界与末地址标志，第二轮合成读回程序读四处，检查串口容量码、零编程和擦除、源与结果均保持预期。
- 新增分区只读脚本。首次直接执行测试文件没有运行用例，改用 unittest discover 发现两处 FF 字节转义错误（3 项中 2 项失败，退出 1）。改用整数 255 后三项通过，完整 Headless 58 项退出 0。命令行以相邻两扇区各 1 字节的变更验证差异统计，退出 0。

## 02:12 · EEPROM 虚拟写周期

核对 1fd4aa8。用 Renode LimitTimer 在 STOP 后 5 ms 提交独立页缓存，ACK 轮询不覆盖待提交地址。新增 `--eeprom-cut-ms` 仅在显式指定教学固件和输出镜像时工作，区分 STOP 前、写周期内与无待写页。掉电丢弃未完成页是可重复的教学规则，不模拟真实介质的部分位损坏。机内复位与供电结束分开处理。

- 独立 `python3 -B Scripts/check-smartlock-eeprom.py "$R"` 先复验两种容量的正常写入和 machine Reset，随后加入三档边界再跑，两次均退出 0。固件部分运行虚拟 CPU，边界部分暂停 CPU，用仿真 GPIO 驱动模型。分别在 STOP 后 4999 / 5000 / 5001 µs 切断，观察到 pending / idle / idle。逐字节核对首笔不提交、后两笔分别按 8 B 或 16 B 页回绕，并保留先前的启动标志。
- Linux Debug `swift test -j 2` 通过 482 项 XCTest 和 90 项 Swift Testing，命令行 47 组参数检查通过，均退出 0。Release 在编译，命令行冷启动与掉电仍在进行，待单记完整退出码。

## 02:16 · 合成首次开机实验

已核对远端 9a1f80b。新版 CLI 冷启动七组复测退出 0。掉电六组日志逐项 PASS，首次会话结束后未能复取退出码，已安排独立复跑。Release 和 F401 全量探针仍在运行。

增加独立开机、保存示例和清空三个程序，使用不同页的两对合成字节。Arm GCC 三个目标启用警告即错误。Linux 下 unittest discover 指定 test_firmware.py 的 record 用例通过，检查 ARM ELF 可载入段、初始 SP、Thumb 入口与三份代码互异。未安装交叉编译器时该项显式跳过。27 次虚拟 CPU 重启验收进行中，尚未计为通过。

## 02:19 · MG200 独立练习和 CSV 诊断

远端 1856638 已核对。增加单指编号 7 的内存练习和事件查看器，不涉及应用窗口或图像。对照 XYDMG200 接收逻辑核对按放、三次采集、登记、搜索、删除、供电、异常应答与截断帧的重同步。一次操作只解析当次事件，练习保留最近 400 条。模型丢弃与实际固件超时分开解释。

- Node 解码器首跑退出 1，预留字节非零样例同时带有校验错误。将样例校验从 16 改为 17 后通过，退出 0。覆盖现有两份合成 CSV、错误帧、残帧重同步、模块忙、乱序、截断与长度上限。接入 headless.yml 的 Node 步骤。YAML 解析、启动报告 192 项、归档工作流摘要回归均退出 0。
- Linux Chromium 156.0.8078.79 离线内存页浅深色两轮退出 0，覆盖四种注册应答、掉电与重置、异常 CSV 保留、返回练习、410 次搜索及翻页、320 至 1280 px 页面宽度。未观察到网络请求或页面异常。该项不运行 CPU，五种新导出的探针 CSV 另验。

## 07:02–07:03 北京时间 · 第二轮接续

07:02:36 首次读取工作区时间。核对远端与本地均为 47f7371691a8f8ecdfb746ab798801d77a3f3205，main 42d637d、旧开发分支 82d47a1。保留上轮未提交的 XYDMFRC522.cs 和 CardLesson.c。复核 Debian 13 x86_64，2 个 CPU 配额，8 GiB 内存，Swift 6.2.3、Arm GNU 15.2.1、Renode 1.17.1、Python 3.12.14、Node 24.22.3、Git 2.56.1 和原 FreeRTOS 内核提交。请求配置为 GPT-6.3 Astra High，执行环境不能独立核实实际模型细分版本、推理或服务档位。

第一轮结束后保留下来的日志中，Linux Release 显示 482 项 XCTest 与 90 项 Swift Testing 通过，F401 有 33 条 PASS，CLI 掉电 6 条，合成首次开机 27 条，MG200 有五份合成 CSV。旧进程会话已结束，无法恢复退出码。下述第二轮验收另在工作树外保存每条命令的退出码和起止时间，不提交原始输出。

- 仓库根目录执行 `node Source/Tests/Headless/smartlock-mg200.test.js <五个样例所在目录>` 退出 0。旧探针导出的五种事件均通过，正常匹配编号 7、无手指 B2、残留应答 51、预期校验 44、主动丢弃 0/8。新一轮虚拟 CPU 退出码另外核对。
- 从 Source 执行 `swift test -c release -j 1 -Xswiftc -no-whole-module-optimization -Xswiftc -num-threads -Xswiftc 1`，07:03:13 结束，退出 0。Linux 482 项 XCTest 和 90 项 Swift Testing 均通过。本次增量编译复制了进行中的多卡模型，已逐字节核对资源，Swift 测试本身不执行 C#。已用固定 Release 工具副本开始 33 组探针复跑，MG200 五种场景同时导出事件。另用上轮固定 Debug 副本复跑 CLI 掉电和合成首次开机。

## 07:04 · CLI 掉电验收

核对远端 095936a。07:03:09–07:04:32 从 Source 执行 `python3 -B Scripts/check-smartlock-eeprom.py "$R" --helper "$H" --cut-only`，六组全部通过，复跑退出 0。H 为 9a1f80b 阶段保留的 Debug 工具与资源副本。对 C02 的 256 字节和 C04 的 512 字节分别检查 STOP 前（1 ms）、已 STOP 写忙中（1 ms）、写入完成（10 ms）。以两种固件控制第一个毫秒处的阶段，核对写入计数 0 / 0 / 1、完整输出镜像、输入不变及断电说明。

## 07:07 · 三张合成卡与 SPI3 元数据

核对 2f3bbd7。接续上轮未提交的模型和专用固件。只在独立 lesson 场景允许切换固定槽位，默认探针与应用仍用原四种场景。传输由测试观察器转交原模型一次，逐项核对仿真时间、片选、寄存器号、方向、协议标签、读写总数、CPU 完成序号、轮询次数、返回值和异常号。CSV 不含数据字节。

- 首轮指令退出 1，9 次 CPU 扫描通过，但检查器将 0 µs 初始化阶段无字节的片选脉冲判为缺失传输。单独复取合成轨迹退出 0，确认开头为低、高，随后才进入三笔配置。保留该脉冲，只允许在记录起点出现一次，同时增加按扫描检查完整寄存器访问顺序。
- Source 下 `python3 -B Scripts/check-smartlock-cards.py "$R" --csv cards.csv` 退出 0。默认 -AA-BCCA- 共 9 次扫描、183 读、274 写、1839 条事件。`--slots=CB-C-B-AAA` 退出 0，共 10 次扫描、225 读、333 写、2244 条事件。无卡、休眠后再次寻卡均无应答，移入、切换、移出重放按预期完成。格式非法、超过 32 项、输出已存在均得到预期退出码 2，原文件摘要不变。
- 三项离线校验测试退出 0。工作流 YAML 解析及 `python3 -B -m unittest discover -s Source/Tests/Headless -p 'test_smartlock_*.py' -v` 共 29 项退出 0，已将便携检查接入 headless.yml。尚未在 GitHub Actions 运行。未更改 GUI 和构建号。

## 07:10 · 换卡序列推演与回放

已核对 61eeef7。新增离线 cards.html。练习与导入保持分离，按实际访问顺序定位协议阶段，空片选单独标记。出现不匹配时保留上一次结果。仅从寄存器访问推断步骤，无法据此验证卡片应答内容。

- 仓库根目录 `node Source/Tests/Headless/smartlock-cards.test.js` 分别不带参数及带默认导出路径运行，均退出 0。回放 1839 个事件，校验 457 次寄存器访问，包含同刻顺序。headless.yml 增加 Node 步骤，YAML 解析退出 0。
- `python3 -B Source/Scripts/check-smartlock-cards-browser.py <默认导出的合成 CSV> --chromium /usr/bin/chromium` 退出 0。Chromium 156.0.8078.79 断网内存页浅深色，320、390、720、768、1280 px。验证换卡、移出、休眠、撤销、32 次上限、查看防冲突、错误文件保留与返回练习，未观察到网络请求或页面报错。
- 用第二轮 F401 的五份新 MG200 事件执行 `node Source/Tests/Headless/smartlock-mg200.test.js <导出目录>` 退出 0。完整探针命令退出码另记。

## 07:13 · 上轮五项待验收已补齐退出码

核对 55eb062。以下命令从 Source 执行，Debian 13，Renode 1.17.1。第二轮 Linux Release 和掉电六组分别见 07:03、07:04 段。以下三项也均退出 0。

- 07:04:32–07:12:33，`python3 -B Scripts/check-smartlock-records.py "$H" "$R"` 用固定 Debug 工具运行 27 次虚拟 CPU 独立启动，C02 13 次、C04 14 次。首启、登记中断、空槽、重启与重复登记、损坏保护、清空中断恢复、再次首启与完整清空，以及 C04 写保护，逐次核对整个输出、源未变化、提交数和 USART1 结果。首次开机和登记均为合成状态机。
- 07:03:13–07:13:05，`bash Scripts/check-smartlock.sh "$H" "$R"` 用固定 Release 副本通过 33 组，检查完整输出未发现 WARNING 或 ERROR。基础 1、LCD 1、定时器 6、NV400F 4、MG200 5、MFRC522 4、键盘 3、EEPROM 4、W25Q 5。含 61eeef7 的新读卡模型，仍用旧三维页面。未传外部固件。H 经测试包装器为五次 MG200 调用分别指定 SMARTLOCK_MG200_CSV，随后 exec 同一工具，保留 CLI 退出码。
- 07:13:05，`node Tests/Headless/smartlock-mg200.test.js <五个新导出所在目录>`。静态样例和正常、无手指、残留、校验错、丢弃应答五组虚拟 CPU 导出再验通过。回归结束前曾查看尚未落盘的退出码文件，查看命令退出 1。之后已核对退出码文件和两个外层命令会话的实际退出码。

上轮缺失的进程退出码未推断或补写。这里以第二轮实跑结果验收。仍缺原始课程同构建、Mac 桌面与硬件证据，未变更发布状态。

## 07:14 · 三维触摸键练习

核对 193994b。复用现有离线键盘的通道映射和示例输入逻辑，三维查看器新增默认关闭的键盘练习。直接点击 TK 电极才送入本页练习，定位、平移、拖动和取消操作不追加。500 ms 为练习长按阈值，仅在释放时模拟两次相同读数，未接入实时固件。分离 HTML 打包步骤，在添加练习前用原 GLB 重新生成页面，git diff --exit-code 验证与原页面逐字节相同。未重新建模或更新文档图片。

- `python3 -B Source/Model/smartlock_html.py --check` 与 `python3 -B Source/Model/check_smartlock.py --no-write` 退出 0。软件渲染 184 节点、42298 三角形、五个视角、LCD、元件拾取及引脚测试，并验证 499 和 500 ms、取消、退格、示例输入、故障清空。此前还在临时目录跑过带图片输出的检查，退出 0。
- `python3 -B Source/Scripts/check-smartlock-touch-browser.py --chromium /usr/bin/chromium` 退出 0。Chromium 156.0.8078.79 断网内存页 WebGL2，真实指针事件验证长按、拖动、搜索、退格、连续输入和恢复，320–1120 px。没有访问实体设备或验证 WKWebView。原 `node Source/Model/check_smartlock_keypad.mjs` 的 4096 种掩码、12 键和 CSV 也通过，退出 0。
- Python Headless 全部 62 项、复制新页面后的 Linux Release 482 项 XCTest 和 90 项 Swift Testing，均退出 0。headless.yml 增加生成一致性和软件渲染检查。YAML 解析及工作流摘要单测退出 0。Mac 打包、Safari 仍待验。

## 07:18 · EEPROM 写入中复位

已核对 4954503。在 Source 执行 `python3 -B Scripts/check-smartlock-eeprom.py "$R"` 退出 0。两种型号在 STOP 后 2 ms 执行 machine Reset 并保持供电，随后分别再推进 2999 和 3000 µs。前者仍有待写页且断电丢弃，后者已经提交并发生预期页内回绕。另在未送 STOP 时复位，等待 6 ms 后未发现写入。均检查完整镜像。复位时序段暂停 CPU 并驱动模型引脚，早先启动标志段运行 F401 固件。与真实掉电损坏分布无关。

## 07:21 · CY8CMBR3116 虚拟 CPU 长按与复位

已核对 1310b89。新入口 `"$H" --smartlock "$R" --keypad lesson`，使用固定合成输入。CLI 与面板共用自检时长，原三种场景 160 ms，练习 900 ms。Mac 面板只改时长选择，未在本机运行。真实电气和去抖仍待核。

- 从 Source 执行 `swift build --product stm32-lab-check -j 2` 和 `swift test -j 2` 退出 0，482 项 XCTest、91 项 Swift Testing。新增测试拒绝结果码、计数、顺序、释放、异常和告警不匹配。命令行参数回归 47 组退出 0。首版用忙轮询等待的探针，独立 lesson 退出 0，云端该次耗时约 80 秒。已启动的 34 组全量回归与 Release 编译复制的也是这一版，另记结果。
- 为减少对计数寄存器的重复访问，改为 SysTick 中断和 WFI 唤醒，并逐次核对节拍。工作树外使用 `bash Scripts/build-smartlock.sh` 构建合成探针，复制到固定 Debug 工具资源副本，依次执行 `--keypad lesson`、`sweep`、`combo`、`absent`，四次均退出 0。lesson 运行得到 0x3117、0x20427B2F、释放 8 次、读取 821 次、NACK 3 次、复位 2 次。其余三种的结果码依次为 0x3116、0x3116、0xAF。将通过的源码和同一 ELF 纳入仓库，入口 0x0800013F。两项固件链接与结构检查退出 0。
- 最终资源的 SwiftPM 重打包等待当前 Release 完成。上述四场景使用已编译工具配独立资源副本，未宣称本机桌面或最终发布包通过。

## 07:23 · NOR 部分写入和全阵列保护

核对 129b844。新增独立 F401 固件和四容量自动验收，复用 XYDNor 的 InjectPowerCut，未修改共用存储实现。首轮 W25Q16 退出 1。Renode 报告缺少 reset 宏，原检查还只预期 BUSY 位。核对 Begin / Complete 逻辑，写使能在完成或模拟掉电时才清除。注册宏让每次复位加载同一临时 ELF 并重读会话镜像，检查操作期间 SR1 为 3 而非 1，另核对全部 SPI 字节计数。未忽略复位警告。

`python3 -B Scripts/check-smartlock-nor-cuts.py "$R"` 在 Source 复跑，07:22:54 退出 0。W25Q16/32/64/128 共 20 次独立固件启动，四份镜像全字节核对。明确注入 50% 的部分编程和擦除，中断的状态写不生效，完整设置全阵列保护后，复位 MCU 并尝试编程和擦除，介质保持原值。检查 CPU 的 JEDEC、状态和异常、每次动作后的模型计数，不从计数猜测读回结果。两项 Python 日志验证用例退出 0，覆盖截断、错误 JEDEC、计数、状态和警告负例。

## 07:27 · FreeRTOS 任务切入记录

已核对 da1f5ae。独立 F401 语音实验增加可选 --trace，复用现有 StudioTrace 和 32 条 FRT1 环形记录。Arm GCC 普通和带跟踪构建均退出 0，普通版 HEX 对比上轮留存文件 cmp 退出 0。只对带跟踪的教学 ELF 读取两个经过符号、大小和 SRAM 范围核对的缓冲区。以空白模拟内存验证 Renode ReadBytes 的返回格式，退出 0。

首次实跑退出 1，遇到 FreeRTOS V11.1.0 GCC ARM_CM3 端口设置 0xFF、模拟 NVIC 实现 0xF0 所产生的 PendSV 与 SysTick 既有警告。复核 port.c 与六组入口测试，仅允许两条精确提示各一次。四项 Python 回归退出 0，含重复警告、环形覆盖、记录缺失、写入中、任务身份和通知失败等负例。

从 Source 执行 `python3 -B Scripts/check-smartlock-schedule.py "$R" "$K" --csv schedule.csv` 复跑退出 0。每场景取 37 份暂停快照，累计 700 次切入。normal 和 inverted 各 202 次，First 和 Second 都在第 549 节拍，序号分别为 200 和 201。三个任务检查点的最小剩余栈均分别为 222、244、234 个 32 位字。silent 58 次，stuck 238 次，仅 Start 和 IDLE，Start 为 222 字。未运行的两个任务以 0 占位。仅合成实验，未获取原发 0x12 的同构建，也未推算实板时序。

## 07:28 · 任务切换离线时间轴

核对 8f3974b。默认八条手工示例用于说明同一节拍内的排序。导入独立跟踪 CSV 后可选场景、时间或序号、首次及下次切入。末行不补时长。文件不离开页面。

在仓库根目录执行 `node Source/Tests/Headless/smartlock-schedule.test.js`，不带参数及带第二轮跟踪 CSV 分别退出 0。四组共 700 次切入通过。新增 headless.yml 回放步骤，YAML 解析退出 0。运行 `python3 -B Source/Scripts/check-smartlock-schedule-browser.py <四组合成 CSV> --chromium /usr/bin/chromium`，Chromium 156.0.8078.79 断网内存页浅深色均退出 0。验证同刻切换、滑块、无目标场景、切换数据源、损坏文件保留、320 至 1280 px。未验证 Safari 和 WKWebView。

## 07:31 · 同步原语与扩展探针

核对 8b13e23、main 42d637d、旧开发分支 82d47a1。07:16:14–07:30:30 运行 `bash Scripts/check-smartlock.sh "$H" "$R"`，34 组通过，退出 0，日志未发现 WARNING 或 ERROR。该固定 Debug 副本使用键盘首版轮询 ELF，最终 WFI 键盘探针的四组结果见 07:21。Release 重编译及 SwiftPM 正式复制 WFI 资源待完成。

另增加 FreeRTOS 独立 --sync 构建。首次直接运行内置 CLI 比较 ELF / HEX 并冷启动，退出 0。检查记录时发现第 10 项读的是信号量计数，调整为同时断言信号量为零并记录实际队列深度。随后在 Source 执行 `python3 -B Scripts/check-smartlock-sync.py "$H" "$R" "$K" --csv sync.csv` 退出 0，使用已测 WFI 工具副本。11 个观察点、77 字节。队列传 42，互斥量持有人从优先级 1 继承到 3 后恢复 1，事件位 4 清为 0，二值信号量取走，第二次接收从节拍 2 等到 7 后超时。仅出现上述两条已知 NVIC 提示。三项 Python 负例及正常样例测试退出 0。重编普通和 --trace 目标并分别与引入同步功能前的 HEX 逐字节比对，均退出 0。

## 07:35 · 时间轴同步诊断

核对 a7ade9e。离线时间轴按表头切换五列切入记录和七列同步记录。完整性或顺序错误保留当前视图，演示数据故意让第 4 条优先级偏低。逐项说明持锁、对端等待、事件位和超时，不能据此推断其他程序的阻塞原因。

仓库根目录运行 `node Source/Tests/Headless/smartlock-schedule.test.js`，无参数及附加两个合成导出路径均退出 0。运行 `python3 -B Source/Scripts/check-smartlock-schedule-browser.py schedule.csv --sync sync.csv --chromium /usr/bin/chromium` 退出 0。收紧输入上限后再次用这两份导出执行 Node 和浏览器脚本，均退出 0。Chromium 156 断网内存页浅深两色，700 条切入、11 条同步观察，覆盖导入替换、手工偏差定位、损坏文件保留及窄屏。Safari 待验。

## 07:38 · 入口缺失的三种对照

核对 c38ebd4。用 WFI 资源的 Debug 副本直接执行 `--smartlock "$R" <elf> <hex> --voice normal --observe-tasks`，hold、suspended、partial 三次分别退出 0。随后在 Source 运行 `python3 -B Scripts/check-smartlock-rtos.py "$H" "$R" "$K" --diagnostics` 退出 0。四组含正常启动。停在调度器之前时 SysTick LOAD 为 0，预挂起时两个调度入口在 0.368 和 0.373 ms 到达，LOAD 为 16799。两者的 Start 均有符号但未命中。只移除 Start 符号后，同一 Flash 内容仍在 110.178 和 110.180 ms 进入 Task1 和 Task2。已知 NVIC 两类提示按原规则核对。不能用这三种人为设置推断课程固件原因。

在仓库根运行 `python3 -B -m unittest discover -s Source/Tests/Headless -v` 73 项退出 0。限定 test_smartlock_rtos.py 时原 4 项与扩展后 6 项各退出 0。核对编译产物时有两次无效比较，首次引用不存在的 trace 路径退出 1，另一次使用 07:29 的旧 sync（第 10 项修正之前）与新产物比较退出 1。改从 c38ebd4 的 git archive 现场构建，普通、--trace、--sync 三份 HEX 与修改后分别 cmp，三次均退出 0。未上传生成物和日志。

## 09:26 · 手动接续并核对已结束的后台任务

用户要求继续开发。09:26:04 查看原工作区，fetch 后 HEAD 与远端同为 ccd6c2be44b97a7ac89d7bb60c11ee7009e3ed0c，main 42d637d、旧开发分支 82d47a1 未变。保留未完成的 nor.html。下列早先启动的批次从各自的开始、结束、退出码文件和日志核实，不重新计为新执行。平台未提供实际模型细分版本、推理档位和服务层级。

- 07:38:16–07:40:40，Source 下 `python3 -B Scripts/check-smartlock-rtos.py "$H" "$R" "$K" --with-peripherals` 六场景退出 0。检查调度顺序、空闲的五个外设、定时器和串口。
- 07:39:14–07:41:04，Debug 副本 `--smartlock "$R" --nor <型号> --nor-out <新文件>` 四种容量各退出 0，合成镜像留在工作树外。
- 07:17:00–07:48:21，`swift test -c release -j 1 -Xswiftc -no-whole-module-optimization -Xswiftc -num-threads -Xswiftc 1` 退出 0。等待同一构建目录的 `swift test -j 2` 于 07:48:32 退出 0。Debug 正式资源执行 `--smartlock "$R" --keypad lesson` 于 07:48:47 退出 0。
- 07:48:47–07:48:55，再用上述参数执行 Release，退出 0。三次 Swift 测试均为 482 项 XCTest、91 项 Swift Testing 通过。Release 资源与源码目录的 SmartLockKeypadProbe.elf 用 cmp 比较退出 0，09:26 复核 Debug 资源也退出 0。
- 07:48:55–07:56:02，`bash Scripts/check-smartlock.sh "$PWD/.build/release/stm32-lab-check" "$R"` 退出 0，34 条 PASS，未发现 WARNING、ERROR 或 FAIL。WFI 长按场景记录 821 次读取、3 次 NACK、2 次 XRES。09:26 在 Source 运行 `.build/release/stm32-lab-check --self-test Firmware/board-fixture.elf` 退出 0，245 条 PASS。无 Mac 桌面或实板结论。

## 09:30 · W25Q 离线镜像对照

核对 7e32679，接续保留的页面草稿。在[镜像对照页](../smartlock/nor.html)读取本地合成 .bin，按选区统计非 FF、非空页、覆盖扇区、变化和含 0 → 1 的字节。点击分组定位变化，十六进制按页查看。按文件长度推算教学容量，不解析凭证、分区用途或擦写历史。

在仓库根目录运行 `node Source/Tests/Headless/smartlock-nor.test.js`，无参数及附加上面四种容量 CLI 导出目录各退出 0。运行 `python3 -B Source/Scripts/check-smartlock-nor-browser.py <合成导出目录> --chromium /usr/bin/chromium` 退出 0。Chromium 156.0.8078.79 离线内存页浅深色，2/4/8/16 MiB 均验证选区、比较、末地址与键盘跨页。另验错容量和损坏输入保留原视图，320、390、768、1280 px 页面无水平溢出。已将 Node 检查加入 headless.yml，PyYAML 解析与步骤断言退出 0。未运行远端 CI 或 Safari。

## 09:32 · C02 写保护与内置探针

核对 22afb5b。新增 `--eeprom protected-c02`，C04 保留 `protected`。按容量分别在 0x0F 和页首 0x08 / 0x00 检查写入被拦截后仍保持原值。导入时两种保护模式均要求保存结果与初始镜像逐字节一致。仅提交仓库内教学源码重建的配套 ELF。

在工作树外副本执行 `bash Scripts/build-smartlock.sh` 退出 0。Source 下 `swift test -j 2` 退出 0，482 项 XCTest、92 项 Swift Testing。使用 Debug 工具及资源副本运行 `--smartlock "$R" --eeprom protected-c02` 和 `--eeprom protected` 分别退出 0。两者均读 6 字节、写 0 次、忙时 NACK 0、拦截 1 次。C02 地址 NACK 2、结果 0x52，C04 地址 NACK 1、结果 0x57。窗口选择器从枚举取值，Mac 待验。

`python3 -B Scripts/check-smartlock-arguments.py "$H"` 退出 0，49 项，含错容量保留输入。根目录 `python3 -B -m unittest discover -s Source/Tests/Headless -p test_firmware.py` 分别加 `-k smartlock` 和 `-k eeprom`，2 项与 1 项均退出 0。`bash -n Scripts/check-smartlock.sh` 退出 0。扩展后的合成记录、冷启动和 Release 尚在运行，暂不宣称整批通过。

## 09:35 · 双页开机预估与五种 EEPROM 探针

核对 110c25a。用相同的 Debug 资源副本补测 `--smartlock "$R" --eeprom <场景>`。c02、c04、absent 分别退出 0，结果 0x2402、0x2404、0xAF。连同前两组保护，五种内置探针均通过。

编辑器中区分单标志开机与 EEPROMRecord.c 双页规则，标志和记录均可定位。独立预估开机、保存、清空，不修改数据。根目录 `node Source/Tests/Headless/smartlock-eeprom.test.js` 退出 0，8 种组合 × 2 种保护状态 × 3 种操作。新增 headless.yml 步骤，PyYAML 解析与步骤断言退出 0。`python3 -B Source/Scripts/check-smartlock-editor.py --chromium /usr/bin/chromium` 退出 0，Chromium 156 断网内存页浅深色，覆盖两种容量、打开新文件时清除预估保护、异常记录、撤销、逐字节下载与 320 至 1440 px。48 个预估是逻辑测试，虚拟 CPU 验收另记。

## 09:42 · 栈指针距离与最小剩余量

核对 649ee82。Source 下 `bash Firmware/SmartLockRTOS/build.sh "$K" <新目录> --stack`、Debug 副本 `--smartlock "$R" <同构建 ELF> <HEX>` 均退出 0。用 `python3 -B Scripts/check-smartlock-sync.py "$H" "$R" "$K" --stack --csv stack.csv` 再编译执行，退出 0。7 个观察点，容量 384 字，每层局部数组 24 字。PSP 距低地址端 376、350、324、298、324、350、376 字，高水位统计的最小剩余量为 374、342、324、298、296、296、296 字。50 字节串口记录，正常的 PendSV 与 SysTick 两类 NVIC 提示。只代表此独立任务和工具链，不代表 MSP 或课程程序。

根目录 `python3 -B -m unittest discover -s Source/Tests/Headless -p test_smartlock_sync.py -v` 5 项通过，退出 0。使用相同内核重建普通、--trace、--sync、--hold、--suspended，分别与此前保留的 HEX 比较，5 次构建和 5 次 cmp 均退出 0。`node Source/Tests/Headless/smartlock-schedule.test.js` 无参数及附加 schedule.csv、sync.csv、stack.csv 两次均退出 0。

根目录 `python3 -B Source/Scripts/check-smartlock-schedule-browser.py schedule.csv --sync sync.csv --stack stack.csv --chromium /usr/bin/chromium` 退出 0。Chromium 156 离线内存页浅深色，四个场景的切入数据、同步记录和栈数据可切换，支持按字与字节显示，错误记录保留当前选择，320 px 通过。

## 09:45 · 下载副本与虚拟 CPU 联合检查

核对 9848a62。在 Source 运行 `python3 -B Scripts/check-smartlock-records.py "$H" "$R" --editor --chromium /usr/bin/chromium`。初次错用 Source/docs 路径退出 1，改为相对脚本的仓库根 docs 后重跑退出 0。Debug 资源副本，Chromium 156 离线内存页。C02 与 C04 分别从浏览器下载合成镜像，除标志 A5 改为 A4 外其余各字节必须与输入一致。三次 CLI 冷启动分别检查 0x15 保留异常、0x14 保护拦截和 0x13 单页清空。最后载入输出，预估 0x10。两种容量共 6 次冷启动，均通过。独立于默认 32 次合成启动，不叠加为原有用例。

补验 `python3 -B Scripts/check-smartlock-sync.py "$H" "$R" "$K" --csv <新文件>` 退出 0，11 条同步观察点均通过。与增加栈功能前的同步 CSV 执行 cmp 退出 0。

## 09:46 · 双副本练习首个掉电窗口

核对 7fac197。使用固定 8 字节教学记录，将键盘示例、MG200 模拟编号和虚拟牌组 A/B 的四字节示例放在两页。只读、初始化和修复使用三个独立 ELF。仅在明确执行修复且有一份可识别时复制。两份冲突、同时损坏均保留，不提供身份判定或执行机构输出。

仓库根目录 `python3 -B -m unittest discover -s Source/Tests/Headless -p test_smartlock_mirror.py -v` 3 项退出 0。改用 `-p test_firmware.py -k eeprom` 2 项退出 0，涵盖六个练习程序的编译、ELF 向量与组内差异。Source 下启动 `python3 -B Scripts/check-smartlock-mirror.py "$H" "$R"`，使用同一 Debug 副本。第一组 C02 在 7 ms 模拟掉电，已完成 1 次写入，第二页未提交，256 字节全量比对通过。其余场景仍在运行，尚无整批退出码。

## 09:49 · 离线双副本状态检查

核对 47cf5f5。根目录 `node Source/Tests/Headless/smartlock-eeprom.test.js` 退出 0，在原 48 项双页预估之外增加 64 种双副本组合。两种容量各检查 4 × 4 种记录对、保护开关，预估过程不得改变任何字节。运行 `python3 -B Source/Scripts/check-smartlock-editor.py --chromium /usr/bin/chromium` 退出 0，断网内存页浅深色均验证新建掉电与冲突示例、定位、改动后取消替换、撤销及下载全量比对。

另核对运行中的独立仿真，C02 掉电后只读识别单份有效记录，执行修复时提交 1 页并通过整片比对。原双页开机练习已通过 C02 的 16 个场景。整批退出码另记。

## 09:52 · 离线调度器入口对照

核对 df954a5、main 42d637d、旧开发分支 82d47a1。任务时间轴新增十列制表符文本，保留脚本的说明行或只保留表头与数据均可。区分无符号与未命中，单独标注 manual 输入时机。未改动启动复用页的 18、20、25 列导入。验证使用首轮独立教学程序留存的六场景表，不使用原始用户固件。

在仓库根目录运行 `node Source/Tests/Headless/smartlock-schedule.test.js`，无参数及附加 schedule.csv、sync.csv、stack.csv、入口表路径分别退出 0。`python3 -B Source/Scripts/check-smartlock-schedule-browser.py schedule.csv --sync sync.csv --stack stack.csv --entries entries.tsv --chromium /usr/bin/chromium` 退出 0，Chromium 156 离线浅深色均覆盖四种数据源、场景切换、未命中、无符号、计数破坏保留视图和 320 px 窄屏。未推断调度器返回、函数阻塞或课程故障原因。

## 09:56 · 单次页写与掉电预估

核对 ddde5f2。仓库 Source 目录 `python3 -B -m unittest discover -s Tests/Headless -v` 完成 79 项退出 0。对 Tests/Headless 下 smartlock-startup、cards、mg200、schedule、nor、eeprom 六份 .test.js 用 Node 运行，六次均退出 0，含启动页 192 项检查。七份 GitHub 工作流在本地用 PyYAML 解析并检查 jobs 退出 0。该批在新增页写逻辑和两项总线测试之前启动，未触发远端运行。

随后在根目录 `node Source/Tests/Headless/smartlock-eeprom.test.js` 退出 0。C02 和 C04 的 768 个起始地址 × 5 个掉电时刻 × 3 种条件共 11,520 种页写预估，用连续 18 字节检查重复覆盖、保护与相邻页不变。`python3 -B Source/Scripts/check-smartlock-editor.py --chromium /usr/bin/chromium` 退出 0。断网内存页两种外观分别验证页尾、应用与整体撤销、下载逐字节对照。之后仅澄清选项的十六进制前缀及页脚说明。

`python3 -B -m unittest discover -s Source/Tests/Headless -p test_smartlock_eeprom_bus.py -v` 两项退出 0，检查低地址与高地址的写地址字节、ACK 时钟释放、越界拒绝。独立 Renode 复位与 18 字节页写脚本正在运行，另记整批退出码。

## 10:00 · 离线教学包与 GPIO 页写结果

核对 144ad299ed29bf9ad8fad11be90e631fa134ea8b。Source 下 `python3 -B Scripts/check-smartlock-eeprom.py "$R"` 已整批退出 0。C02、C04 用虚拟 CPU 复位启动，另暂停 CPU 发送模拟 GPIO 序列。C02 从 0xFF，C04 从 0xFF 与 0x1FF 各写 18 字节，5000 µs 后逐字节核对全片。含原复位、页写与 4999、5000、5001 µs 边界检查。

在根目录 `python3 -B Source/Scripts/pack-smartlock-lessons.py <新文件.zip>` 退出 0。仅打包八个指定页面、入口和六份合成示例，未包含用户输入、原始日志、ELF 或 HEX。生成大小 742271 B，SHA-256 为 `b99a0deb10611390c75e603f1eb585162df5d6506de49e74919a2bf7c3aeed85`。未把 ZIP 提交入库或创建 Release。运行 `python3 -B -m unittest discover -s Source/Tests/Headless -p test_smartlock_bundle.py -v` 三项退出 0，涵盖精确文件清单、链接、CRC、重复构建、合成数据及防覆盖。七份工作流 YAML 本地解析退出 0。

本地 Playwright 内存页初次复用入口页环境加载编辑器时未初始化，检查退出 1。已改用各自独立的断网页面复查。后续接手时需核对长批次的 .exit、.end 与日志，不能仅据末行 PASS 判断成功。工作区测试名为 wp-records32、wp-cold8、mirror-18、eeprom-wp-release、release-wp-elf、release-wp-model、release-wp-selftest 和 release-wp-35。最后四项依赖新版 Release 成功。未新增定时任务。

## 14:17–14:18 · 手动接续，核对上次完整批次

从 0bcbc6d19139f0648a96df774a092174c8b91cf1 继续，fetch 后远端一致。Linux x86_64、Swift 6.2.3，无 xcodebuild。请求配置沿用 GPT-6.3 Astra High，实际模型、推理与服务档位不可独立核验。用户指定后续以 Mac 原生集成为主，独立网页停止扩展。以下为本次开始前已运行完的测试，按 .exit、.end 与日志复核，均退出 0。

- 在 Source 下运行的 check-smartlock-mirror.py 在 10:09:48 结束，18 次通过。check-smartlock-records.py 在 10:10:01 结束，32 次通过。check-smartlock-eeprom.py 的 --cold-only 在 10:14:25 结束，8 次通过。
- 10:36:45 完成 swift test -c release -j 1 -Xswiftc -no-whole-module-optimization -Xswiftc -num-threads -Xswiftc 1，482 项 XCTest 和 92 项 Swift Testing。Release EEPROM 固件与模型均通过 cmp。10:37:01 工具 --self-test Firmware/board-fixture.elf 通过 245 项。10:48:08 执行完 bash Scripts/check-smartlock.sh "$PWD/.build/release/stm32-lab-check" "$R" 共 35 组。
- 旧批次 python3 -B -m unittest discover -s Tests/Headless -v 通过 84 项，六个 smartlock-*.test.js 分别退出 0。上次留下的辅助脚本 check-smartlock-lessons-browser.py --chromium /usr/bin/chromium 于 10:04:42 结束，Chromium 156 两种外观下 8 个链接及 6 份内存样例通过。仅保留现有检查。以上均不作为 Mac 最终验收。

## 14:24 · Mac 原生窗口接入 F401 冷启动

已核对 b948b19734a2ff00cb6e4bf057d53ddb82d0b971。SwiftUI 新窗口从仿真菜单和面板进入，共用 SmartLockBench。按型号分隔工作副本，写保护沿用同型号镜像，断开不抹除。校验失败不切走当前固件。文件读写和 Renode 在后台执行。新增一次性 EEPROM 掉电、启动时长选项和原生工作台冒烟检查。

Source 下 Linux 的 swift build --target LabCore -j 2 退出 0。随后将 Flash 名称改用内置 title 并补 hasCopies。首次 Debug 编译已链接的 .build/debug/STM32VirtualLabPackageTests.xctest LabCoreTests.SmartLockStorageTests 三项退出 0，覆盖副本隔离、成对快照失败回滚、文件长度、符号链接及禁止覆盖。最终全量 Debug 另计。swiftc -frontend -parse -target arm64-apple-macosx27.0 对本次五个 VirtualLab 文件退出 0。Linux 没有 Apple SDK，尚未类型检查 SwiftUI、运行 Xcode 或打开真实窗口。下一步参见原生验收清单。

## 14:28 · Mac 首次开机练习与独立资源

已核对 57e49b5ea7e1018935e42a2972a35b37a5a42bd4。沿用 Tests/Fixtures/SmartLock/EEPROMRecord.c 的三种动作，切换练习动作时保留工作副本。状态码说明仅用于明确载入的内置练习，不按外部固件名推断。Mac 冒烟测试补充合成副本读写和切换动作。原生文件选择、窗口和虚拟 CPU 的联合流程待 Mac 验收。

- Source 下 bash Scripts/build-smartlock-records.sh 退出 0。比较原测试构建和应用资源的 Flash 载荷通过。python3 -B -m unittest discover -s Tests/Headless -p test_firmware.py -k eeprom_record_lessons -v 两项退出 0，独立检查提交的三份合成 ELF，以及同一编译器两条构建路径。三份 Debug 资源与源文件分别 cmp 均退出 0。
- swift test -j 2 --filter SmartLockStorageTests 退出 0，XCTest 三项。swift test -j 2 在 14:28 完成，485 项 XCTest、92 项 Swift Testing，退出 0。swiftc -typecheck 单独检查 SmartLockRecordLesson.swift 退出 0。六份 VirtualLab 文件使用 macOS 目标语法解析退出 0，未链接 Apple SDK。
- python3 -B Scripts/check-smartlock-records.py "$H" "$R" --bundled 使用已固定的 Linux Debug 工具和三份新增的内置示例，独立批次 native-bundled-records32 正在运行。

## 14:30–14:35 · Apple Silicon 实际应用验证

用户授权在 Mac 临时目录独立检出 86165cc2b3726cd97c426f54acd3801f7a268f46。工作目录与原有工程隔离，只用合成数据。操作系统 macOS 27.3 (26C62)，Apple Swift 6.4.4，SDK 27.3。桌面预检通过。未修改系统开发者目录。Mac 临时检出已核对干净。以下命令在 Source 下执行，变量代表本次专用临时目录。

- swift build -j 4 --product STM32VirtualLab 和 swift build -j 4 --product stm32-lab-check 分别退出 0，arm64 Debug。链接器提示 Command Line Tools 下两个搜索路径不存在，链接成功。LAB_BIN_DIR 指向 swift build --show-bin-path，bash Scripts/package-app.sh "$d/debug" 退出 0。codesign --verify --deep --strict 本地签名验证退出 0。三份 SmartLockRecord*.elf 与应用资源 cmp 均退出 0。未公证、未发布。
- CFFIXED_USER_HOME 指向临时测试目录，bash Scripts/smoke-ui.sh "$d/debug/STM32F407 Studio.app" 在真实桌面退出 0。14:33:23 两轮完成，浅色和深色各自输出 UI_CHECK_OK。各有十项新增 F401 检查。文件导入和另存通过应用控制层执行，未操作原生文件选择器。自检固件在窗口中载入，未由该脚本启动 Renode。
- xcodebuild -version、swift 导入 XCTest、包含 LabCoreTests 的 swift test --filter SmartLockStorageTests 均退出 1。系统选用 Command Line Tools，缺少完整 Xcode 和 XCTest。首次仅运行 Swift Testing 也退出 1，默认路径未找到 Testing。以下命令用已有框架与宏插件通过 16 套共 92 项，退出 0。SwiftPM 提示 native 构建系统已弃用。

```sh
frameworks=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
macros=/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
STUDIO_SWIFT_TESTING_ONLY=1 swift test --build-system native --scratch-path "$d/testing" --disable-xctest -j 4 \
    -Xswiftc "-F$frameworks" -Xswiftc -plugin-path -Xswiftc "$macros" \
    -Xlinker -rpath -Xlinker "$frameworks" -Xlinker "-F$frameworks"
```

14:35 回到云端时环境列表只有另一台云机，独立临时检出仍为 86165cc。原云机 native-hex-debug、native-hex-release、native-bundled-records32 批次未在这里收集完整结果。Mac 上使用临时 Renode 1.17.1 副本与已签名应用工具运行 --bundled，另行核对整批退出码。

## 14:38 · 原生十六进制编辑候选

已核对远端 4f29d5d32017b2cf117c6f77077f9eb04d7cc159。切回的云机没有旧工作树，使用新检出继续。Git HTTPS 缺少登录信息，使用已连接 GitHub 服务核对每个文件的对象哈希与整棵目录树，只快进同一分支。原云机两份未提交的十六进制编辑代码和 XCTest 保留，当前检出恢复编辑功能，并用 Apple 命令行工具可执行的 Swift Testing 覆盖地址和编辑边界。

本次变更加入 64 B 原生网格、开机标志和示例记录定位、可写 EEPROM 副本单字节编辑、只读 W25Q，增加窄窗口渲染与导出内容检查。git diff --check 通过。构建和实跑结果另记，不能套用 86165cc 的通过记录。

## 14:43 · 997653afc0b649f73b75b61f02fcacd5a50195e8 完整 Xcode 和桌面

14:39 检出候选后，Mac 已切换至完整 Xcode，首次构建和 Swift Testing 因许可未接受均退出 69。用户完成首次启动，许可与启动状态检查均退出 0。Xcode 27.3 (27C47)，macOS 27.3 arm64，SDK 27.3。未更改本地原工程。以下各项独立核对退出 0。

- 14:42:21 在 Source 下 swift test --build-system native -j 4 --scratch-path "$d/xcode-tests" 完成，481 项 XCTest、94 项 Swift Testing。
- 14:42:33 执行 xcodebuild -scheme STM32VirtualLab-Package -destination 'platform=macOS,arch=arm64' -configuration Debug -derivedDataPath "$d/DerivedData" -resultBundlePath "$d/xcode-hex.xcresult" -disableAutomaticPackageResolution -jobs 4 CODE_SIGN_IDENTITY=- test。xcrun xcresulttool get test-results summary 确认 575 项通过，0 失败，0 跳过。同一套测试通过两次，不合计。
- 14:43:05 使用上面 Xcode 生成的 Debug 目录作为 LAB_BIN_DIR，bash Scripts/package-app.sh 输出临时签名应用，bash Scripts/smoke-ui.sh 在两种实际桌面外观均出现 UI_CHECK_OK，含各 12 项 F401 记录。窄幅检查针对 472 × 380 pt 网格渲染，不代表手动缩放或点击文件选择器。Release 测试单独记录。
- 较早的 86165cc 签名 Debug 工具与临时 Renode 1.17.1 副本，在 14:36:21 完成 check-smartlock-records.py --bundled 的 32 次冷启动，在 14:42:50 完成 check-smartlock.sh 的 35 组内置检查。均无外部课程文件。

## 14:45 · 原生应用与 F401 虚拟 CPU 联测候选

远端 efd6ee2ad1b0b87eb8daded7992b77841ec83814 已记录完整 Xcode 结果。可选 STUDIO_SMARTLOCK_RENODE 只在工作台冒烟模式中启用。沿用同一 SmartLockBench 和窗口的异步运行入口，逐次检查状态字节、异常、写入次数、全片副本和一次性掉电状态。未传变量时不启动虚拟 CPU。候选通过 git diff --check，运行结果后记。

## 14:49 · Mac Release 构建和签名应用运行结果

- 997653afc0b649f73b75b61f02fcacd5a50195e8 在 Mac 完整 Xcode 环境执行 swift test -c release -j 3 --scratch-path "$d/release-tests"，14:47:08 退出 0。481 项 XCTest 和 94 项 Swift Testing 通过。LAB_BIN_DIR 指向 Release 输出目录，bash Scripts/package-app.sh 与 codesign --verify --deep --strict 分别退出 0。14:48:38 bash Scripts/smoke-ui.sh "$app" 退出 0，浅色和深色每轮通过 12 项 F401 检查及整体 UI_CHECK_OK。仅本地临时签名，未发布。
- 1ee9ee5eac88065c5ba00c06e60aaaf821db3de1 已快进并复核远端。另一个独立目录用上节 Xcode Debug 命令构建，14:46:45 退出 0，xcresult 仍为 575 项通过，0 失败、0 跳过。打包退出 0。设置 STUDIO_SMARTLOCK_RENODE 为临时 Renode 1.17.1 副本，bash Scripts/smoke-ui.sh "$app" 在 14:48:12 退出 0。每种外观分别由原生 SmartLockBench 运行 7 次，观察 0x10、1 ms 掉电、0x16、0x11、0x12、0x14、0x13。逐次比对模拟 EEPROM 和应用副本的全部 256 字节，检查代码只在冒烟模式启用。
- 下一步专测 F407 → F401 → F103 → F401 → F407 三维切换和失效回调。已有工程可能有本地 Build 190 改动，继续只在独立开发分支工作。缺少原始同构建课程镜像，未验证 0x12 原问题或任何实板接线。此处 0x12 仅为合成存储记录有效的状态字节，与 NV400F 命令无关。

## 14:50 · 原生板型切换候选

核对 ebec9adfc10b0ae6b86b628853f078aa057e21fe。F401 入口原来只改 inspectingSmartLock，可能留下上一板型的就绪标志。将板型选择统一到 switchViewerBoard，离开或进入 F401 时清掉旧标志和投影。主板按型号重建视图，销毁时解除 WebKit 引用，异步结果在更新模型前复核活动板型。新增真实窗口的 F407 → F401 → F103 → F401 → F407 路径检查。仅改原生 Swift 代码，不改网页资源。git diff --check 通过，Mac 结果后记。

## 14:51 · 原生板型往返

94b69417f332d1332d33f11751156415227a70da 已在独立目录核对源码树，并在测试后快进开发分支。完整 Xcode 27.3 运行上述 Debug 方案，14:50:38 退出 0，xcresult 报告 575 通过、0 失败、0 跳过。package-app.sh 打包退出 0。14:51:08 smoke-ui.sh 退出 0。真实桌面浅色与深色分别完成 F407 → F401 → F103 → F401 → F407。进入 F401 核对旧就绪标记和接线投影已清空，确认窗口显示随包的 F401 视图。返回时等待对应板型就绪，核对主固件 URL、F401 固件名与 256 字节副本未变。检查通过板型选择的控制方法驱动，没有模拟点击系统菜单。此次没有重跑可选的七次 CPU 联测。

原生验收尚余菜单实际选择、系统文件对话框、缩放及完整导入导出交互。其他开发者可能有本地 Build 190，合并前请比较 LabModel.swift、Studio.swift、BoardSceneView.swift。未改 main、标签及旧开发分支。

## 21:18–21:23 · 手动接续原生验收（北京时间）

本次由用户再次发出继续开发指令。按要求云端开发，Mac 仅在独立临时目录进行 Xcode 和应用验收。请求配置 GPT-6.3 Astra High，实际模型、推理强度与服务档位无可核查字段。未启动新定时任务。云端原工作树为 86165cc 加两处编辑器改动，已用本地 stash 保存。先核对远端的同类实现和测试，再快进到 d47052ca9c854b890552cd756411aa2cacb0d154。

- 旧工作树的 native-hex-debug、native-hex-release 各 487 项 XCTest 和 92 项 Swift Testing，分别于 14:40、15:39 结束。native-bundled-records32 于 14:58 完成 32 次启动。三个退出码文件均为 0。这些数量仅归属于旧工作树。
- 在 d47052c 的 Source 用 Linux Swift 6.2.3 执行 `swift test -j 2`，21:20:11 退出 0，485 项 XCTest 与 94 项 Swift Testing。Release 单线程增量重建已启动，尚无结束码。Linux 不构建 AppKit。
- 此次把系统文件面板配置提到应用和验收共用的工厂。增加实际菜单触发、重复打开、520 × 460 pt 窗口、关闭重开、短文件与拒绝覆盖检查。可选 `STUDIO_CHECK_STORAGE_PANELS=1` 只在应用自检中对系统面板取消打开、确认临时新文件，校验目录、名称和不存在性后才保存。正常应用仍由用户操作。三份改动的 Swift 源码在云端 `swiftc -frontend -parse -target arm64-apple-macosx27.0` 退出 0。Xcode 与 macOS 结果另记。

## 21:24–21:30 · Mac 菜单、文件面板和副本保护

在 macOS 27.3 (26C62) Apple Silicon、Xcode 27.3 (27C47) 的独立临时目录复用上述 Xcode 方案。四个候选各自执行 Debug test、package-app.sh，均退出 0，xcresult 均为 575 项通过，无失败和跳过。开发分支只快进到验证通过的 b9e4d2a7ea5d0e8665bd0afcb7214971f18edaa3，Git 源码树 91e4504c691f63f887c60c082829b179a708571f。

- 4d05c57 的窗口测试退出 1。测量含标题栏的矩形得到 520 × 492 pt，改用 contentLayoutRect 校验实际可布局区域。294d16f 的 sheet 测试在取消导入后退出 139，未确定段错误根因。f64f838 改为和应用一致的 runModal，主动调用 ok 后没有得到确认，定时取消并退出 1。最终移除主动 ok 和 sheet 路径，保留仅针对本面板的取消计时器。
- b9e4d2a 的 `STUDIO_CHECK_STORAGE_PANELS=1 bash Scripts/smoke-ui.sh "$APP"` 于 21:29:05 退出 0。两种外观都由 NSMenu 触发「仿真 → F401 存储…」，核对重复选择只显示同一窗口、520 × 460 pt 可用尺寸、关闭重开保留编辑。两个真实面板均测试取消。随后控制器另存 256 B、拒绝 255 B 和拒绝覆盖原件。签名通过 codesign --verify --deep --strict。
- 21:30:03 浅色交互检查退出 0。用系统文件选择器选中临时目录的 synthetic.bin（256 B），点击「打开」，取消第二个导入面板，然后在原临时目录点击「保存」确认 copy.bin。控制器实际使用选定的两个 URL，另存结果逐字节等于仅改 0x020 的预期副本，源文件未变。未访问用户工程或其他镜像。交互模式由自检调出同一工厂的面板，不覆盖工具栏按钮点击或替换已有副本弹窗。

## 21:31 · 原生字节对照

从 96e1136d68ade20d1b028602efabdab2eeb5d30a 接续。仅修改 Mac 原生网格和共用存储模型。对照按型号保留在内存，未写入的空白不分配整片缓冲。渲染仅比较当前 64 B。新增地址边界、跨页、冷启动、失败回滚和四种 NOR 末字节测试。签名应用检查窗口重开、网格渲染及七次启动后的差异地址。验收结果另记。

## 21:34 · 双外观原生字节对照通过

cd50ba6e236b9ceedc09814822accfc236249abf 在上述 Mac 临时目录以 Xcode 27.3 Debug 运行 STM32VirtualLab-Package，21:32:27 退出 0，xcresult 共 578 项通过（481 XCTest、97 Swift Testing），无失败和跳过。package-app.sh 和 codesign --verify --deep --strict 均退出 0。启用 STUDIO_CHECK_STORAGE_PANELS=1 与 STUDIO_SMARTLOCK_RENODE 运行 smoke-ui.sh，21:34:03 退出 0。两种外观各通过七次 AT24C02 虚拟 CPU 启动，逐次核对 256 B 全片和相对于空白的首屏变化地址，并检查窗口重开后参照仍在。原 Linux 环境切换到 Mac 后无法查询 evening-d470-release，不能计作通过。

## 21:34 · 当前副本与历史运行分开

首次开机练习显示两组原始字节与当前内存状态，历史返回值标记当时的模式。仅在内置合成练习中解释这些地址，外部程序不套用此判定。可选 STUDIO_SMARTLOCK_EEPROM=c04 通过原生控制器校验 512 B 高区，额外覆盖清除时 7 ms 掉电与恢复。结果另记。

## 21:35–21:39 · AT24C04A 原生 9 步联测

- 候选 1795eea 的 Xcode 27.3 Debug、打包和双外观联测退出 0，579 项通过，但检查输出时发现对照变化计数及两条自检消息显示了插值源码。修正后对摘要做精确字符串断言。该候选的默认 Xcode Release test 21:38:01 退出 65，LabCore 未开启 enable-testing，无法供 @testable import 使用，未执行测试。
- 2a0c67f5a60f5d73cb2bc4f3873189a9718b3ba8 的 Xcode Debug 于 21:36:57 退出 0。xcresult 579 项通过，无失败或跳过，package-app.sh、codesign 严格校验均退出 0。STUDIO_SMARTLOCK_EEPROM=c04 加上述两项自检开关调用 smoke-ui.sh，21:39:15 退出 0，浅色与深色各 9 次。核验 1 ms 中断登记、保护清除、7 ms 中断清除、重新启动、最后清空，逐次比较 512 字节、写入次数、两组标记、差异地址、掉电状态和串口结果。低块 0x20、两组记录旁及末地址的哨兵未改写。修正版已启动独立 Release test，仅测试命令加入 ENABLE_TESTABILITY=YES，结果另记。

## 21:39 · W25Q 原生扇区导航和并接保持

增加片首、片尾、上下扇区定位和当前页、页内偏移显示。可选 STUDIO_SMARTLOCK_NOR_RENODE 运行四种容量的 SPI1 自检，另存后用带扇区及末地址标记的副本并接首次开机练习。第二次固件只使用 EEPROM，预期 SPI 无事务，仅证明整片内容在启动时正确保留。SPI 主动读回仍以此前独立的 NORReadback 探针记录为准。

## 21:42 · W25Q 实测及 Xcode Release

05058dddea2561288cca7ef1e814242f228a721e 在 Xcode 27.3 Debug 21:40:16 退出 0，579 项通过，失败和跳过均为 0，打包和严格签名校验退出 0。STUDIO_SMARTLOCK_NOR_RENODE 指向临时 Renode 1.17.1，同时开启面板检查的 smoke-ui.sh 21:42:15 退出 0。浅色与深色均以 2、4、8、16 MiB 分别编程、擦除、另存，再用标记过的合成副本并接 EEPROM 启动。共计 16 次，逐字节检查全片、原始文件不变及第二次 SPI 事务数为 0。

2a0c67f 在单独工作树加 ENABLE_TESTABILITY=YES 重跑 Xcode 27.3 Release test，21:42:05 退出 0。xcresult 为 579 通过、无失败或跳过。打包和本地签名校验通过。产物只用于验收，不发布。

## 21:42 · 原生 NV400F 观察窗口

增加仿真菜单和 F401 固件菜单入口。真实窗口复用现有 SmartLockBench，PC5 命令起点、PC4 教学事件、末次采样与函数首次入口分栏显示。波形缺失时不解码。自检使用仓库内独立合成 ELF，任务标记不是调度切换，课程原发 0x12 的同构建 AXF/HEX 仍缺。

## 21:43–21:46 · NV400F 原生反馈与 Release 复验

- 2a0c67f 的 Xcode Release 测试构建在 21:43:55 通过 smoke-ui.sh，两种外观各 7 次 AT24C02 冷启动，共 14 次，退出 0。此构建早于 W25Q 导航和语音观察。
- 1b59d649a1d2c404348308ff0612234002c522d6 由 Xcode 27.3 Debug 于 21:43:23 完成，退出 0，579 项通过、无失败或跳过。打包及严格签名校验退出 0。STUDIO_SMARTLOCK_VOICE_RENODE 指向临时 Renode，STUDIO_CHECK_STORAGE_PANELS=1，真实桌面测试于 21:45:01 退出 0。Mac 连接曾中断，恢复后读取同一批次的完整日志和退出码。两种外观各通过 4 次自检，覆盖高忙、低忙、持续忙和无应答，比较仿真 PC5 命令、PC4 模型事件与采样、串口结果和合成程序标记。切换配置不改写上次结果。窗口复用、520 × 460 pt 和面板取消通过。
- 新增独立 Mac 复验脚本。云端 GNU Bash 5.2.37 的语法检查退出 0，七组错误参数都返回预期的 64。下一步单独验证脚本从构建到双外观的完整调用。

## 21:50 · 原生启动入口表

复用现有 compare-smartlock-startup.py --scheduler 十列格式，按场景并排展示 PC4、PC5、模型计数及六个首次函数入口。仅允许普通本地 .tsv，最多 16 KiB，限制重复、截断、计数、时限和符号缺失。内置三组合成示例不等于课程原程序。测试结果另记。

## 21:47–21:51 · 全新工作树复验脚本

db5ba1b 试跑以 TMPDIR 指定产物父目录。Xcode 已通过 579 项，但应用在 NSOpenPanel 初始化等待服务，21:49:18 报另存文件名错误，脚本退出 1。该次未确认系统服务异常的具体原因。新版改用独立的 STUDIO_CHECK_OUTPUT，保留系统临时目录，并隔离 LLVM_PROFILE_FILE，避免在源码目录留下 default.profraw。此前的文件只留在临时测试工作树。

5b3ac517686303e8214c7996b75b368da29eaea5 在 Mac 新建检出和 DerivedData，`bash Scripts/check-smartlock-mac.sh Debug voice "$R"` 于 21:51:36 退出 0。Xcode 27.3 整套 579 项无失败或跳过，打包、严格签名验证、浅色和深色各四组 NV400F 与面板取消、日志计数断言都通过，检出目录干净。该次只覆盖脚本的 Debug voice 入口，其他场景此前以独立命令验收。

## 21:52 · 原生入口对照表验收

8f1e8ab4f99197f7ee346d71a27983e8bb1f6de0 的 Xcode 27.3 Debug 在 21:51:21 退出 0。xcresult 为 582 项通过、0 失败、0 跳过，481 项 XCTest 与 101 项 Swift Testing。新增三项测试覆盖六场景输入、UTF-8 BOM、CRLF、manual 1050 ms、截断提示、无符号及未命中、重复行、文件长度、符号链接和原件保护。打包、严格签名检查通过。`STUDIO_CHECK_STORAGE_PANELS=1 bash Scripts/smoke-ui.sh "$APP"` 21:52:15 退出 0，浅色与深色均验证三列示例网格渲染。没有点击入口表导入按钮，没有推断课程程序实际时序。

已复核开发分支各次快进。原云机 Linux evening-d470-release 进程显示结束，但当前执行环境不能读取旧进程退出码。回到原云机先核对 /workspace/second/evening-d470-release.exit 与日志。原始同构建 AXF/HEX、用户本地潜在 Build 190、Safari 及实板仍未核实。不改 main、旧分支、标签和正式发布。

## 21:54 · TSV 导入保留与系统面板

把原生入口表的选择器工厂和载入状态提取出来，让应用与自检共用。常规运行以本地合成数据检查成功载入、拒绝被截断的摘要、保留原表和切回示例。交互检查需显式 STUDIO_CHECK_STARTUP_TABLE=interactive，且只接收指定临时文件。自动验收脚本清除此开关。

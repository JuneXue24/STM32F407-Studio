# XYD SmartLock 三维检查与 F401 冷启动

在开发板上方的板型菜单选择「XYD SmartLock V2.3」。左键拖动旋转，Shift 拖动平移，滚轮或双指缩放。点击元件查看位号、型号、网络和估计尺寸。右上角可输入 PC6、U1.37、MG200、MFRC522 或 P1。正面与背面均采用正交投影。按 0 恢复视角。

离线使用可直接打开 [BoardViewerSmartLock.html](../../Source/Sources/LabCore/Resources/BoardViewerSmartLock.html)。它内嵌了与 Studio 相同的 GLB。屏幕与指示灯保持静态，未产生固件数据。选择器只更换观察对象，运行中的原设备、串口和仪器仍属于原会话。

![实板与渲染对照](comparison.jpg)

## 在 Studio 运行 F401 固件

1. 选择「XYD SmartLock V2.3」，从「F401 固件」菜单选择 Renode.app。每次冷启动都会创建独立的 Renode 进程，完成采样后退出。原 F407/F103 会话保持独立。
2. 先「载入内置自检」并点「冷启动」。依次查看 35、45、55 ms 的采样。PA0 从低到高再回低，红灯熄灭，绿灯保持点亮。可用 [汇编源文件](../../Source/Firmware/smartlock-f401.S) 和 [构建脚本](../../Source/Scripts/build-smartlock.sh) 重建探针。
3. 在「打开 AXF / ELF / HEX…」中选择 F401RET6 固件。目标为 512 KiB Flash、96 KiB SRAM，向量表位于 0x08000000。选择 10、100、500 或 1000 ms，再点「冷启动」。勾选 PA0 会在所选时长后附加 10 ms 高、10 ms 低。
4. 在「详情」查看程序计数器、时钟、异常号、GPIO、USART1/6 和告警。若课程固件停在 NV400_BUSY 等待处，可先保存默认结果，再勾选「启动后手动拉高 PC4（+50 ms）」重新冷启动。该选项在重新加载固件时复位。只在最后 50 ms 输入高电平，不能据此判断语音播放成功。
5. 用「波形」导出 PB8、PB9、PC5 的边沿。选 .stm32cap 可保留人工输入说明，也可写 CSV 或 VCD。PA0 与 PC4 只在采样中读取。PC5 解码采用课程驱动的低位先发顺序，起始低电平 4–25 ms，短脉冲 300–500 µs，长脉冲 900–1500 µs。捕获丢失事件时停用解码。

### LCD 六色条与用户固件

选择「F401 固件 → 载入 LCD 六色条自检」，点击「冷启动」，再切换到正面。独立的 [F401 探针](../../Source/Firmware/smartlock-lcd.S) 向 SPI2 写入 240 × 240 个 RGB565 像素。自上而下应为红、绿、蓝、黄、青、品红，每条 40 行。点击「LCD」可查看当前采样点的原始显存或导出 PNG。显示关闭或休眠时暂停三维贴图，显存仍可查看。切换采样点可对比各时刻的内容。

![仿真器导出显存经三维查看器 CPU 渲染的正面图](LCD-front.png)

命令行使用下方的 H 和 R 路径。运行 `SMARTLOCK_LCD_PNG=frame.png "$H" --smartlock "$R" --lcd` 自检并导出最后一帧。替换 `--lcd` 为用户固件路径可检查自己的画面。请使用新的输出文件名。未写像素时拒绝导出。仅打开 HTML 不会启动固件。

| 输入或命令 | 当前实现 |
|---|---|
| SPI2、PB12、PB14、PB10 | 硬件 SPI 字节流，低片选、命令和数据切换、低复位。不会检查 PB13/PB15 实际复用配置，不接收软件模拟 SPI。 |
| 0x2A、0x2B、0x2C、0x3C | 列和行窗口，写显存、继续写入。越界窗口不参与写入，重新设定窗口后恢复。 |
| 0x3A、0x36 | 0x55 或 0x05，高字节优先 RGB565。支持交换坐标、镜像和 BGR。 |
| 0x01、0x10、0x11、0x28、0x29 | 模拟复位、睡眠、唤醒、关屏和开屏。复位会清空模型显存。 |

按 ST7789 系列命令子集与零偏移建模，未确认实板控制器、玻璃偏移或 PB1 背光极性。未模拟读回、反色、刷新时序和上电延时。每次采样之间最多缓存 4 MiB 事件，溢出会中止本次采样。彩条固件仅用于 Renode。

### 命令行复现

将以下路径替换为本机应用和固件路径。省略固件参数运行探针。第二份固件可选，提供时会先逐字节比较 Flash 镜像。导出文件必须使用新文件名。

```bash
H="/path/to/SmartLock-F401.app/Contents/Helpers/stm32-lab-check"
R="/path/to/Renode.app"
"$H" --smartlock "$R"
SMARTLOCK_CAPTURE=start.csv "$H" --smartlock "$R" project.axf project.hex
SMARTLOCK_CAPTURE=manual.stm32cap "$H" --smartlock "$R" project.axf --pc4-high
```

当前 SysTick 按固定 84 MHz 运行，详情中的 HCLK 根据 RCC 寄存器和 25 MHz HSE 推算。变频与休眠时序尚未验证。指纹、RFID、键盘和锁体尚未接入完整协议。运行用户固件时，退出码 0 仅说明采样完成且采样点未检测到指定故障异常。

## 图纸与实物的差异

| 项目 | 证据与处理 |
|---|---|
| 版本 | 原理图 XYD_SmartLock_V2.pdf 第 1–6 页为 V2.3（2024-01-22）。DSC04424 背面印字 V2.51，外观和电气映射分别保留。 |
| 串口 | 第 5 页 J2 列出 USART1、CP2102、BT/WIFI 和 USART2，S2 列出 USART6、ZY002 与 CP2102。照片 S2、S3、S4 的触点通断仍须量测。PC6/PC7 是 MCU 侧 TX6/RX6，不保证指纹始终接通。 |
| 指纹与屏幕 | MG200、ST7789VW 来自建模需求。第 4 页使用 ZY002 网络名，第 3 页为 24 针 TFT 排线，均不能凭照片证明实装控制器型号。 |
| 执行器 | J3 空置，建模到 L9110S 与 OA/OB。未虚构电机、锁舌及行程。J6 与录音下载口关系未确认。 |
| 存储 | U4 按第 4 页标 AT24C04A，U10 容量和具体型号未知。没有按常见开发板默认填入 W25Q64。 |

## 尺寸核查

以 DSC04421 正面为主，DSC04420、22、23 辅助核对方向和位号。正面左上角为原点，向右、向下为正，Z 向外。中间 U1 本体约 118 像素，以规格中 10 mm 估算约 11.8 px/mm，板框约 1710 × 1120 像素。名义板框 145 × 95 mm，宽高比约 1.53。照片有透视和元件高度差，不能推导制造公差。无带尺侧视图，板厚 1.6 mm 和元件高度均为估值。

| 对象 | 估算值（mm） | 核验方法 |
|---|---|---|
| 安装孔 | 直径 3.04，中心 (3.6,43.4)、(4.6,90.6)、(140.6,4.5)、(140.6,90.6) | 正反面镜像对应，左上角为天线区 |
| LCD 模组 | 26.4 × 29.9 × 3.1 | 下沿排线穿槽至背面 P1 |
| 指纹头 | 直径 21.2，高 6.3 | 下边缘接近板框，背面线束走向简化 |
| 扬声器 | 直径 22.8，高 9 | 孔位为表面细节，未复原内部振膜 |
| U1 | 本体 10 × 10，脚距 0.5 | 每边 16 脚，方向按正面左下圆点推断，须核对实物 Pin 1 |

[元件表](Components.csv) 的尺寸是标称包络，含线束的完整几何包络见 [JSON](SmartLock.json) 的 boundsMeters。部分阻容、背面焊点及外观走线作了简化，只能用于观察。未取得 Gerber、BOM、机械图或各芯片完整数据手册。本模型不用于生产制板。

## 资产和接口

- [总装](SmartLock.glb) 使用米为单位，原点位于板面中心。模型坐标为 ((x−72.5)/1000, (47.5−y)/1000, z/1000)。
- [独立资产](SmartLock-parts.zip) 含 120 个 GLB，共用总装坐标，U1 含 64 根独立引脚。单独打开时可使用查看器的居中功能。
- [引脚表](MCU-pins.csv) 按第 1 页编号。短横线表示未标明目标网络。元件表中前缀 U1. 表示引脚。
- 每次点选发出 smartlock-select 自定义事件，detail 提供 id、type、endpoint。仿真绑定的 connected 均为 false。该事件只表示选择，不驱动 GPIO。F401 暂未注册为固件目标。
- [正面](front.png) · [背面](back.png) · [斜视](three.png) · [等轴](iso.png) · [侧面](side.png)

## 复现

在 Source 目录运行。生成器使用 Python 3、NumPy、Pillow 和 macOS 的 STHeiti、Arial 字体。测试另需 Node.js 18 或更高版本。对照图脚本的两个 JPG 入参均为原始实拍图，不打包原图。

```sh
python3 Model/build_smartlock.py
python3 Model/export_smartlock_parts.py
python3 Model/check_smartlock.py
swift Model/compare_smartlock.swift ~/Desktop/DSC04421.JPG ~/Desktop/DSC04424.JPG ../docs/smartlock
STUDIO_SWIFT_TESTING_ONLY=1 swift test -c release -debug-info-format none --scratch-path .build/regression
```

从仓库根目录运行离线自检，传入 Source/Firmware/board-fixture.elf，保证辅助工具能找到 Modules 文件夹。详细结果见 [验收记录](ACCEPTANCE.md)。

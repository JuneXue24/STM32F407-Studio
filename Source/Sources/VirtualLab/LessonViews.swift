import SwiftUI
import LabCore

extension LabModel {
    func suggestedModule(_ kind:ModuleKind)->ModuleSpec {
        var item=ModuleSpec.template(kind)
        if kind == .rgb,let pins=availableRGB(excluding:[]).first {item.lesson?.pins=pins}
        return item
    }
    func availableRGB(excluding extra:Set<String>)->[[String]] {
        let groups=[["PD12","PD13","PD14"],["PE9","PE11","PE13"],["PC8","PC9","PC10"],["PB0","PB1","PB5"],["PA4","PA5","PA6"],["PE7","PE8","PE14"]]
        let registry = PinRegistry(modules)
        return groups.filter {group in group.allSatisfy{name in
            guard let p=Pin(name) else{return false}
            return !extra.contains(name) && !registry.occupied(p)
        }}
    }
    func applyRange(_ m:ModuleSpec,distance:Int,present:Bool){
        boardAction({try $0.rangeTarget(m.id,distance:distance,present:present)}){self.rangeOverrides[m.id]=(distance,present)}
    }
}

struct TemplateBrowser:View {
    @ObservedObject var model:LabModel
    let select:(ModuleKind)->Void
    @StudioState private var search=""
    @StudioState private var category=0
    static func group(_ kind: ModuleKind) -> Int {
        switch kind {
        case .flameSensor, .infraredSensor, .ultrasonic, .photoresistor, .mq2, .tmp102, .ina180, .ina219, .adxl345, .mpu6050, .voltageDivider, .motorEncoder, .inmp441: return 1
        case .rotaryEncoder, .digitalInput, .digitalOutput: return 2
        case .rgb, .servo, .tb6612fng, .dcGearedMotor, .dcPowerSupply, .motorBench: return 3
        default: return 4
        }
    }
    static func detail(_ k:ModuleKind)->String {
        switch k {
        case .flameSensor: return "DO · PD4 · 火焰检测"
        case .infraredSensor: return "DO · PD2 · 双边沿遮挡"
        case .rotaryEncoder: return "CLK / DT / SW · PE10–12"
        case .photoresistor: return "AO · 光照强度"
        case .mq2: return "AO / DO · 烟雾与可燃气体"
        case .ultrasonic:return "TRIG / ECHO · 可调距离"
        case .rgb:return "R / G / B · 支持多灯"
        case .servo:return "PWM · 位置或连续旋转"
        case .digitalInput:return "开关 · 高低电平"
        case .digitalOutput:return "GPIO · 逻辑探头"
        case .i2c:return "J11 · 可设地址"
        case .spi:return "J12 · 寄存器从机"
        case .uart:return "USART1 或 USART2"
        case .rs485:return "MAX3485 / SP3485 · 半双工 DE/RE"
        case .modbusTempHumidity:return "Modbus RTU 从站 · 温湿度与寄存器"
        case .usbRS485:return "虚拟主站 · 多设备组网与异常注入"
        case .canTransceiver:return "TJA1050 / SN65HVD230 · CAN1/CAN2 虚拟总线"
        case .usbCAN:return "上位机报文收发 · 验收过滤器 · 总线监控"
        case .virtualCANNode:return "多节点通信 · ID 仲裁竞争 · 错误帧与 Bus-Off 诊断"
        case .tmp102:return "I²C2 数字温度传感器 · 12/13 位采集与 ALERT 阈值告警"
        case .ina180:return "电流检测放大器 · 20/50/100/200 V/V 增益与 ADC1 联动"
        case .ina219:return "I²C2 双向电流 · 总线电压与功率监控 (0x40–0x4F)"
        case .adxl345:return "I²C2 三轴加速度计 · 32 槽 FIFO 与振动模拟 (0x53/0x1D)"
        case .mpu6050:return "I²C2 六轴 IMU · 姿态角变化、陀螺仪与运动中断 (0x68/0x69)"
        case .voltageDivider:return "电阻分压网络 · 可调 R1/R2 参数与 ADC1 模拟电压输出"
        case .tb6612fng:return "双路 H 桥电机驱动 · PWM 调速、正反转、短接制动与 STBY"
        case .dcGearedMotor:return "机电惯性模型 · 转速、启动冲击电流、负载降速与堵转"
        case .motorEncoder:return "电机自动反馈 · AB 相 4 倍频测速、方向识别与单路霍尔脉冲"
        case .dcPowerSupply:return "0–30V 可调稳压 · CV/CC 限流降压、OCP 保护与功耗累计"
        case .motorBench:return "PID 闭环调速 · 过流/过温联锁保护 · 温升/电流/振动传感器联动"
        case .externalSRAM:return "FSMC Bank1 外部 SRAM · 1 MiB (NE3 0x68000000) · 8/16/32 位读写与 BCR 时序监控"
        case .usbFlashDrive:return "USB Host MSC U 盘 · J7 OTG_FS (PA11/PA12) · BOT/SCSI 透明命令与 FAT16/FAT32 镜像"
        case .powerCutController:return "可控断电装置 · 写入中断电注入（撕裂写/擦除残留/位翻转/FAT 不同步）与数据恢复测试"
        case .w5500:return "W5500 SPI 以太网控制器 · 8 路硬件 TCP/UDP Socket、通用与 Socket 寄存器、32 KiB 独立收发缓存"
        case .ethernetPHY:return "LAN8720A / DP83848 / KSZ8081 以太网 PHY · RMII 接口、STM32F407 原生 ETH MAC/DMA 与 MDIO 寄存器"
        case .virtualSwitch:return "多端口 L2 虚拟以太网交换机 · 多节点局域网组网、MAC 自学习表、ARP/ICMP 自动应答与实时抓包监控"
        case .networkAssistant:return "TCP Server / TCP Client / UDP 网络调试助手 · 最多 8 路会话、连接管理、HEX/UTF-8 收发与 64 条流量日志"
        case .mqttLab:return "MQTT 3.1.1 实验环境 · 发布/订阅（+/ # 通配符）、QoS 0/1/2、Retain、遗嘱 LWT 与断线重连"
        case .modbusTCP:return "Modbus TCP 工业联调 · 标准 MBAP (端口 502)、FC01–06/0F/10、32 路线圈与寄存器及故障注入"
        case .i2sController:return "STM32F407 I²S2/I²S3 音频控制器 · Philips/MSB/LSB/PCM、8–96 kHz、16–32 位与 DMA 循环双缓冲"
        case .inmp441:return "全向 MEMS I²S 数字麦克风 · 24 位输出、-26 dBFS @ 94 dB SPL、L/R 立体声双麦与 7 种声源激励"
        case .wm8978:return "WM8978 音频编解码器 · I²C2 (0x1A) 58 组 9 位寄存器 + I²S 全双工录放、耳机/扬声器功放、5 段 EQ 与 3D 环绕"
        case .spectrumAnalyzer:return "FFT 频谱分析仪 · 256–2048 点 FFT、Hann/Hamming/Blackman/矩形窗、音频/振动频谱、THD/SNR 与峰值保持"
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            HStack{Text("选择模块").font(.headline);Spacer();TextField("搜索名称或信号",text:$search).frame(maxWidth:155)}
            Picker("类别",selection:$category){Text("全部").tag(0);Text("传感器").tag(1);Text("输入与控制").tag(2);Text("执行器").tag(3);Text("通信").tag(4)}.pickerStyle(.segmented).labelsHidden()
            let choices=ModuleKind.allCases.filter{(category==0 || Self.group($0)==category) && (search.isEmpty || ($0.title+Self.detail($0)).localizedCaseInsensitiveContains(search))}
            LazyVGrid(columns:[GridItem(.adaptive(minimum:150),spacing:8)],spacing:8){
                ForEach(choices){kind in
                    Button{ select(kind) }label:{
                        HStack{Image(systemName:kind.icon).foregroundStyle(Studio.accent);VStack(alignment:.leading,spacing:3){Text(kind.title).font(.subheadline.bold());Text(Self.detail(kind)).font(.caption2).foregroundStyle(.secondary)};Spacer()}
                        .padding(8).background(Studio.accent.opacity(0.07),in:RoundedRectangle(cornerRadius:7)).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            if choices.isEmpty {Text("没有匹配的模板").foregroundStyle(.secondary)}
        }.panelCard()
    }
}

struct LessonFields:View {
    let kind:LessonKind
    @Binding var config:LessonConfiguration
    var body:some View{
        VStack(alignment:.leading,spacing:11){
            if !kind.isAnalog {
                let labels = kind == .rgb ? ["红 R", "绿 G", "蓝 B"] : kind == .servo ? ["信号 PWM"] : ["触发 TRIG", "回波 ECHO"]
                HStack { ForEach(labels.indices, id: \.self) { index in
                    VStack(alignment: .leading) {
                        Text(labels[index]).font(.caption)
                        TextField("GPIO", text: $config.pins[index])
                    }
                } }
            }
            Divider()
            switch kind{
            case .photoresistor, .mq2:
                TextField("AO 引脚（例 PC0）", text: $config.pins[0])
                HStack {
                    number("AO 最低（mV）", $config.minimumMV)
                    number("AO 最高（mV）", $config.maximumMV)
                }
                number(kind == .photoresistor ? "初始光照（%）" : "初始气体相对强度（%）", $config.analogLevel)
                Toggle("强度增加时电压下降", isOn: $config.fallingVoltage)
                if kind == .mq2 {
                    TextField("DO 引脚（选填，例 PE1）", text: $config.digitalPin)
                    if !config.digitalPin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        number("DO 触发阈值（%）", $config.threshold)
                        Toggle("DO 高电平有效", isOn: $config.digitalActiveHigh)
                    }
                }
            case .ultrasonic:
                number("初始距离（cm）",$config.distance)
                HStack{number("最小距离（cm）",$config.minimumDistance);number("最大距离（cm）",$config.maximumDistance)}
                number("声速（m/s）",$config.speed)
                HStack{number("触发门限（µs）",$config.triggerUS);number("响应延迟（µs）",$config.delayUS)}
                Toggle("初始有目标",isOn:$config.target)
            case .rgb:
                Picker("接法",selection:$config.commonAnode){Text("共阴 · 高有效").tag(false);Text("共阳 · 低有效").tag(true)}.pickerStyle(.segmented)
                Stepper("亮度上限  \(config.brightness)%",value:$config.brightness,in:0...100,step:5)
            case .servo:
                Picker("类型",selection:$config.continuous){Text("位置舵机").tag(false);Text("连续旋转").tag(true)}.pickerStyle(.segmented)
                HStack{number("最小脉宽（µs）",$config.minUS);number("中位（µs）",$config.centerUS);number("最大（µs）",$config.maxUS)}
                HStack{number("周期（ms）",$config.periodMS);if !config.continuous{number("行程（°）",$config.travel)}}
                Toggle("反向安装",isOn:$config.reverse)
            }
        }
    }
    func number(_ label:String,_ binding:Binding<Int>)->some View{VStack(alignment:.leading,spacing:3){Text(label).font(.caption);TextField(label,value:binding,format:.number.grouping(.never))}}
}

struct LessonCard:View {
    @ObservedObject var model:LabModel
    let module:ModuleSpec
    let config:LessonConfiguration
    @StudioState private var distance:Double
    init(model:LabModel,module:ModuleSpec,config:LessonConfiguration){
        self.model=model;self.module=module;self.config=config
        _distance=StudioState(initialValue:Double(model.rangeOverrides[module.id]?.0 ?? config.distance))
    }
    var body:some View {
        let reading=model.available ? model.lessonReadings[module.id] : nil
        VStack(alignment:.leading,spacing:8){
            switch module.kind {
            case .photoresistor, .mq2:
                AnalogInputCard(model: model, module: module, config: config)
            case .ultrasonic:
                let present=model.rangeOverrides[module.id]?.1 ?? config.target
                HStack{Text("目标距离").font(.caption);Spacer();Text("\(Int(distance)) cm").font(.headline.monospacedDigit())}
                Slider(value:$distance,in:Double(config.minimumDistance)...Double(config.maximumDistance),step:1,onEditingChanged:{editing in if !editing{model.applyRange(module,distance:Int(distance),present:present)}}).disabled(!model.available || model.busy)
                Toggle("有反射目标",isOn:Binding(get:{present},set:{model.applyRange(module,distance:Int(distance),present:$0)})).disabled(!model.available || model.busy)
                Text("有效触发 \(reading?.triggers ?? 0) 次   ·   最近回波 \(reading?.echoUS ?? 0) µs").font(.caption.monospacedDigit())
            case .rgb:
                let samples = reading?.signals ?? []
                let channels = samples.count == 3 ? samples.map(config.rgbValue) : [0, 0, 0]
                let r=channels[0],g=channels[1],b=channels[2]
                HStack(spacing:12){Circle().fill(Color(red:r,green:g,blue:b)).frame(width:36,height:36).overlay(Circle().strokeBorder(.gray.opacity(0.35)))
                    VStack(alignment:.leading){Text(String(format:"R %d%%    G %d%%    B %d%%",Int((r*100).rounded()),Int((g*100).rounded()),Int((b*100).rounded()))).monospacedDigit()
                        Text(reading == nil ? "等待读取" : (config.commonAnode ? "共阳":"共阴")).font(.caption).foregroundStyle(.secondary)}}
            case .servo:
                let signal=reading?.signals.first,value=signal.flatMap(config.servoValue)
                HStack{Image(systemName:"dial.medium").foregroundStyle(Studio.accent);Text(value.map{config.continuous ? String(format:"%+.0f%% 转速指令",$0):String(format:"%.1f°",$0)} ?? "等待有效 PWM").font(.title3.bold().monospacedDigit());Spacer()}
                if let value {ProgressView(value:config.continuous ? (value+100)/200 : value/Double(config.travel))}
                if let s=signal,s.period>0{Text(String(format:"脉宽 %.0f µs   ·   周期 %.2f ms",s.pulse,s.period/1000)).font(.caption.monospacedDigit())}
            default:EmptyView()
            }
        }.onChange(of: model.available) { _, on in if !on { distance = Double(config.distance) } }
        .onChange(of: config.distance) { _, value in distance = Double(value) }
    }
}



struct AnalogInputCard: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec
    let config: LessonConfiguration
    @StudioState private var draftLevel: Double
    @StudioState private var editing = false

    init(model: LabModel, module: ModuleSpec, config: LessonConfiguration) {
        self.model = model
        self.module = module
        self.config = config
        _draftLevel = StudioState(initialValue: Double(model.analogLevels[module.id] ?? config.analogLevel))
    }

    var body: some View {
        let actual = model.analogLevels[module.id] ?? config.analogLevel
        let level = editing ? Int(draftLevel) : actual
        let label = module.kind == .photoresistor ? "光照强度" : "气体相对强度"
        let voltage = config.millivolts(at: level)
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(label).font(.caption)
                Spacer()
                Text("\(level)%").font(.headline.monospacedDigit())
            }
            if model.waves[module.id] == nil {
                Slider(value: $draftLevel, in: 0...100, step: 1, onEditingChanged: { isEditing in
                    editing = isEditing
                    if !isEditing {
                        let value = Int(draftLevel)
                        model.boardAction({ try $0.setAnalogLevel(module.id, level: value) }) {
                            model.analogLevels[module.id] = value
                        }
                    }
                }) { Text(label) }
                .labelsHidden()
                .disabled(!model.available || model.busy)
                HStack {
                    Text("AO \(voltage) mV")
                    if !config.digitalPin.isEmpty {
                        Text(config.digitalHigh(at: level) ? "DO 高电平" : "DO 低电平")
                        Spacer()
                        Text(level >= config.threshold ? "已达阈值" : "低于阈值")
                    }
                }.font(.caption.monospacedDigit())
            } else if !config.digitalPin.isEmpty {
                Text(config.digitalHigh(at: actual) ? "DO 高电平" : "DO 低电平").font(.caption)
            }
            WaveControls(model: model, instrument: model.instruments, module: module, level: actual)
        }
        .onChange(of: actual) { _, value in draftLevel = Double(value) }
    }
}

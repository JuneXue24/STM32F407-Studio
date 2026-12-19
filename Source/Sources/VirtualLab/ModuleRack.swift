import LabCore
import SwiftUI

struct ModuleRack: View {
    @ObservedObject var model: LabModel
    @StudioState private var draft: ModuleSpec?
    @StudioState private var choosing=false
    @StudioState private var search = ""
    @StudioState private var category = 0
    private var filtered: [ModuleSpec] {
        model.modules.filter {
            (category == 0 || TemplateBrowser.group($0.kind) == category)
                && (search.isEmpty || ($0.name + $0.wiring + $0.notes + $0.kind.title).localizedCaseInsensitiveContains(search))
        }
    }
    var body: some View {
        if let message = model.recoveryError {
            VStack {
                Text(message)
                Button("导出原始配置…") { model.repairModules(export: true) }
                Button("使用修复后的 JSON…") { model.repairModules(export: false) }
            }.panelCard().padding()
        } else {
            ScrollViewReader { proxy in
                contents.task(id: model.moduleFocus) {
                    guard let id = model.selectedModule else { return }
                    search = ""
                    category = 0
                    await Task.yield()
                    proxy.scrollTo(id, anchor: .center)
                }
            }
        }
    }
    private var contents: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                HStack {
                    VStack(alignment:.leading,spacing:3){Text("我的模块").font(.title2.bold());Text("\(model.modules.filter(\.enabled).count) 个已接线").foregroundStyle(.secondary).font(.callout)}
                    Spacer()
                    Button {choosing.toggle()} label:{Label(choosing ? "收起模板":"添加模块",systemImage:choosing ? "chevron.up":"plus")}.disabled(model.available || model.busy)
                }
                if model.available {
                    HStack {
                        Text("可直接操作已接入的模块。修改接线前请先停止仿真。")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("停止仿真", action: model.stop).disabled(model.busy)
                    }
                }
                if choosing || model.modules.isEmpty {
                    TemplateBrowser(model:model){k in draft=model.suggestedModule(k)}.disabled(model.available || model.busy)
                }
                if model.modules.contains(where:{$0.enabled && ($0.kind.lesson?.isAnalog == false || $0.kind == .tb6612fng)}){
                    Picker("仿真时钟预设",selection:$model.lessonClock){ForEach(LessonClock.allCases,id:\.self){Text($0.rawValue).tag($0)}}.disabled(model.available || model.busy)
                    Text("定时器输入 APB1  \(model.lessonClock.lowMHz) MHz  ·  APB2  \(model.lessonClock.highMHz) MHz").font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                if !model.modules.isEmpty {
                    HStack {
                        TextField("搜索模块、备注或引脚", text: $search)
                        Picker("类别", selection: $category) {
                            Text("全部").tag(0)
                            Text("传感器").tag(1)
                            Text("输入与控制").tag(2)
                            Text("执行器").tag(3)
                            Text("通信").tag(4)
                        }.labelsHidden().fixedSize()
                    }
                    ForEach(filtered) { m in
                        ModuleRow(model: model, module: m, edit: { draft = m }).id(m.id)
                            .overlay {
                                if model.selectedModule == m.id {
                                    RoundedRectangle(cornerRadius: 14).stroke(Studio.accent, lineWidth: 2)
                                        .allowsHitTesting(false)
                                }
                            }
                    }
                    if filtered.isEmpty { Text("没有匹配的模块").foregroundStyle(.secondary) }
                }
                HStack{
                    Button("导入 JSON…"){model.moduleFile(export:false)}.disabled(model.available || model.busy)
                    Button("导出模块组合…"){model.moduleFile(export:true)}.disabled(model.modules.isEmpty)
                }
                Text("停止仿真后可编辑、断开或删除接线。本机模块自动保存，实验工程请按 ⌘S 保存。").font(.caption).foregroundStyle(.secondary)
            }.padding(18)
        }.sheet(item:$draft){m in ModuleEditor(model:model,spec:m)}
    }
}
private struct ModuleRow: View {
    @ObservedObject var model:LabModel
    let module:ModuleSpec
    let edit:()->Void
    @StudioState private var address="00"
    @StudioState private var value="2A"
    @StudioState private var reading="—"
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack{
                Image(systemName:module.kind.icon).foregroundStyle(Studio.accent)
                Text(module.name).font(.headline)
                Spacer()
                Button(module.enabled ? "断开" : "接入") {
                    var item = module
                    item.enabled.toggle()
                    model.setModules(model.modules.map { $0.id == item.id ? item : $0 })
                }.controlSize(.small).disabled(model.available || model.busy)

                Menu {
                    Button("编辑模块",action:edit)
                    Button(module.enabled ? "断开接线":"接入模块"){
                        var m=module;m.enabled.toggle();_=model.setModules(model.modules.map{$0.id==m.id ? m:$0})
                    }
                    Button("复制为未接线副本") {
                        var copy = module
                        copy.id = UUID()
                        copy.enabled = false
                        copy.name = String(copy.name.prefix(76)) + " 副本"
                        model.setModules(model.modules + [copy])
                    }
                    Button("上移") { move(-1) }.disabled(model.modules.first?.id == module.id)
                    Button("下移") { move(1) }.disabled(model.modules.last?.id == module.id)
                    Button("删除模块",role:.destructive){_=model.setModules(model.modules.filter{$0.id != module.id})}
                } label:{Image(systemName:"ellipsis.circle")}.menuStyle(.borderlessButton).fixedSize().disabled(model.available || model.busy)
            }
            if !module.notes.isEmpty {Text(module.notes).font(.caption).foregroundStyle(.secondary)}
            Text(module.wiring).font(.caption.monospaced()).foregroundStyle(.secondary)
            if module.enabled {
                ForEach(module.assignments, id: \.pin) { item in
                    if let shared = PinRegistry.shared(item.pin) {
                        Text("\(item.pin.description) 与 \(shared) 复用").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Button("添加到逻辑分析仪") { model.probeModule(module) }
                    .buttonStyle(.borderless).controlSize(.small)
                switch module.kind {
                case .ultrasonic,.rgb,.servo,.photoresistor,.mq2:
                    if let config=module.lesson{LessonCard(model:model,module:module,config:config)}
                case .digitalInput, .flameSensor, .infraredSensor, .rotaryEncoder:
                    InputControls(model: model, module: module)
                case .digitalOutput:
                    HStack{Button("采样引脚"){if let p=Pin(module.pin) {model.boardAction({try $0.pins([p])}){v in if let high=v[p.description]{reading=(high ? "高电平":"低电平")+(high==module.activeHigh ? " · 有效":" · 空闲")}}}};Text(model.available ? reading:"—").font(.callout.monospaced())}.disabled(!model.available || model.busy)
                case .i2c,.spi:
                    HStack{
                        TextField("地址",text:$address).frame(width:48);TextField("数值",text:$value).frame(width:48)
                        Button("读"){reg(false)};Button("写"){reg(true)};Text(reading).monospaced()
                    }.disabled(!model.available || model.busy)
                    Text(module.kind == .spi ? "HEX · 命令 bit7=1 读，bit7=0 写，低 7 位为地址。":"HEX · 首个写入字节指定寄存器地址，连续读写自动递增。").font(.caption).foregroundStyle(.secondary)
                case .uart: SerialPane(model:model,uart:module.uart,fields:model.terminals[module.uart - 1]).frame(height:160)
                case .rs485: RS485Card(model: model, module: module)
                case .modbusTempHumidity: ModbusSlaveCard(model: model, module: module)
                case .usbRS485: USBRS485Card(model: model, module: module)
                case .canTransceiver: CANCard(model: model, module: module)
                case .usbCAN: USBCANCard(model: model, module: module)
                case .virtualCANNode: VirtualCANNodeCard(model: model, module: module)
                case .tmp102: TMP102Card(model: model, module: module)
                case .ina180: INA180Card(model: model, module: module)
                case .ina219: INA219Card(model: model, module: module)
                case .adxl345: ADXL345Card(model: model, module: module)
                case .mpu6050: MPU6050Card(model: model, module: module)
                case .voltageDivider: VoltageDividerCard(model: model, module: module)
                case .tb6612fng: TB6612Card(model: model, module: module)
                case .dcGearedMotor: DCMotorCard(model: model, module: module)
                case .motorEncoder: MotorEncoderCard(model: model, module: module)
                case .dcPowerSupply: DCPowerSupplyCard(model: model, module: module)
                case .motorBench: MotorBenchCard(model: model, module: module)
                case .externalSRAM: ExternalSRAMCard(model: model, module: module)
                case .usbFlashDrive: USBFlashDriveCard(model: model, module: module)
                case .powerCutController: PowerCutCard(model: model, module: module)
                case .w5500: W5500Card(model: model, module: module)
                case .ethernetPHY: EthernetPHYCard(model: model, module: module)
                case .virtualSwitch: VirtualSwitchCard(model: model, module: module)
                case .networkAssistant: NetworkAssistantCard(model: model, module: module)
                case .mqttLab: MQTTCard(model: model, module: module)
                case .modbusTCP: ModbusTCPCard(model: model, module: module)
                case .i2sController: I2SCard(model: model, module: module)
                case .inmp441: INMP441Card(model: model, module: module)
                case .wm8978: WM8978Card(model: model, module: module)
                case .spectrumAnalyzer: SpectrumAnalyzerCard(model: model, module: module)
                }
            }
        }.panelCard()
    }
    private func move(_ step: Int) {
        var items = model.modules
        guard let i = items.firstIndex(where: { $0.id == module.id }), items.indices.contains(i + step) else { return }
        items.swapAt(i, i + step)
        model.setModules(items)
    }
    func reg(_ write:Bool){
        guard let a=Int(address,radix:16), (!write || UInt8(value,radix:16) != nil) else{model.report(LabFailure("请输入十六进制地址和值。"));return}
        let data=write ? UInt8(value,radix:16):nil
        model.boardAction({try $0.busRegister(spi:module.kind == .spi,address:a,write:data)}){reading=String(format:"0x%02X",$0)}
    }
}
private struct ModuleEditor:View {
    @ObservedObject var model:LabModel
    @Environment(\.dismiss) var dismiss
    @StudioState private var draft:ModuleSpec
    @StudioState private var copies=1
    @StudioState private var address:String
    init(model:LabModel,spec:ModuleSpec){self.model=model;_draft=StudioState(initialValue:spec);_address=StudioState(initialValue:String(format:"%02X",spec.address))}
    var body: some View {
        VStack(alignment:.leading,spacing:17) {
            Label(draft.kind.title,systemImage:draft.kind.icon).font(.title2.bold())
            TextField("模块名称",text:$draft.name)
            TextField("备注（可选）",text:$draft.notes)
            if let kind=draft.kind.lesson {
                LessonFields(kind:kind,config:Binding(get:{draft.lesson ?? LessonConfiguration(kind)},set:{draft.lesson=$0}))
                if kind == .rgb && !model.modules.contains(where:{$0.id==draft.id}){
                    Stepper("同时添加  \(copies)  盏",value:$copies,in:1...6)
                    if copies>1{Text("第一盏使用上方接线，其余自动分配空闲引脚，保存后可逐盏编辑。").font(.caption).foregroundStyle(.secondary)}
                }
            } else if draft.kind == .rotaryEncoder {
                EncoderFields(config: Binding(get: { draft.encoder ?? EncoderConfiguration() }, set: { draft.encoder = $0 }))
            }else if draft.kind.isGPIO {
                if draft.kind.drivesInput { Toggle("加载时激活输入", isOn: $draft.initialActive) }
                TextField("引脚，例如 PA4",text:$draft.pin)
                Picker("有效电平",selection:$draft.activeHigh){Text("高电平").tag(true);Text("低电平").tag(false)}.pickerStyle(.segmented)
            }else if draft.kind == .i2c {
                TextField("7 位地址（十六进制）",text:$address)
                Text("J11   PB10 / SCL   PB11 / SDA").font(.caption.monospaced())
            }else if draft.kind == .uart{
                Picker("收发通道",selection:$draft.uart){Text("USART1").tag(1);Text("USART2").tag(2)}
            }else if draft.kind == .rs485{
                RS485Fields(config: Binding(get: { draft.rs485 ?? RS485Configuration() }, set: { draft.rs485 = $0; draft.uart = $0.uart }))
            }else if draft.kind == .modbusTempHumidity{
                ModbusSlaveFields(config: Binding(get: { draft.modbusSlave ?? ModbusSlaveConfiguration() }, set: { draft.modbusSlave = $0; draft.uart = $0.uart; draft.address = $0.slaveAddress }))
            }else if draft.kind == .usbRS485{
                USBRS485Fields(config: Binding(get: { draft.usbRS485 ?? USBRS485Configuration() }, set: { draft.usbRS485 = $0; draft.uart = $0.uart }))
            }else if draft.kind == .canTransceiver{
                CANFields(config: Binding(get: { draft.can ?? CANConfiguration() }, set: { draft.can = $0 }))
            }else if draft.kind == .usbCAN{
                USBCANFields(config: Binding(get: { draft.usbCAN ?? USBCANConfiguration() }, set: { draft.usbCAN = $0 }))
            }else if draft.kind == .virtualCANNode{
                VirtualCANNodeFields(config: Binding(get: { draft.canNode ?? VirtualCANNodeConfiguration() }, set: { draft.canNode = $0 }))
            }else if draft.kind == .tmp102{
                TMP102Fields(config: Binding(get: { draft.tmp102 ?? TMP102Configuration() }, set: { draft.tmp102 = $0; draft.address = $0.address }))
            }else if draft.kind == .ina180{
                INA180Fields(config: Binding(get: { draft.ina180 ?? INA180Configuration() }, set: { draft.ina180 = $0; draft.pin = $0.outputPin }))
            }else if draft.kind == .ina219{
                INA219Fields(config: Binding(get: { draft.ina219 ?? INA219Configuration() }, set: { draft.ina219 = $0; draft.address = $0.address }))
            }else if draft.kind == .adxl345{
                ADXL345Fields(config: Binding(get: { draft.adxl345 ?? ADXL345Configuration() }, set: { draft.adxl345 = $0; draft.address = $0.address }))
            }else if draft.kind == .mpu6050{
                MPU6050Fields(config: Binding(get: { draft.mpu6050 ?? MPU6050Configuration() }, set: { draft.mpu6050 = $0; draft.address = $0.address }))
            }else if draft.kind == .voltageDivider{
                VoltageDividerFields(config: Binding(get: { draft.voltageDivider ?? VoltageDividerConfiguration() }, set: { draft.voltageDivider = $0; draft.pin = $0.outputPin }))
            }else if draft.kind == .tb6612fng{
                TB6612Fields(config: Binding(get: { draft.tb6612 ?? TB6612Configuration() }, set: { draft.tb6612 = $0 }))
            }else if draft.kind == .dcGearedMotor{
                DCMotorFields(config: Binding(get: { draft.dcMotor ?? DCMotorConfiguration() }, set: { draft.dcMotor = $0 }))
            }else if draft.kind == .motorEncoder{
                MotorEncoderFields(config: Binding(get: { draft.motorEncoder ?? MotorEncoderConfiguration() }, set: { draft.motorEncoder = $0; draft.pin = $0.pinA }))
            }else if draft.kind == .dcPowerSupply{
                DCPowerSupplyFields(config: Binding(get: { draft.dcPowerSupply ?? DCPowerSupplyConfiguration() }, set: { draft.dcPowerSupply = $0 }))
            }else if draft.kind == .motorBench{
                MotorBenchFields(config: Binding(get: { draft.motorBench ?? MotorBenchConfiguration() }, set: { draft.motorBench = $0 }))
            }else if draft.kind == .externalSRAM{
                ExternalSRAMFields(config: Binding(get: { draft.externalSRAM ?? ExternalSRAMConfiguration() }, set: { draft.externalSRAM = $0 }))
            }else if draft.kind == .usbFlashDrive{
                USBFlashDriveFields(config: Binding(get: { draft.usbFlashDrive ?? USBFlashDriveConfiguration() }, set: { draft.usbFlashDrive = $0 }))
            }else if draft.kind == .powerCutController{
                PowerCutFields(config: Binding(get: { draft.powerCut ?? PowerCutConfiguration() }, set: { draft.powerCut = $0 }))
            }else if draft.kind == .w5500{
                W5500Fields(config: Binding(get: { draft.w5500 ?? W5500Configuration() }, set: { draft.w5500 = $0; draft.pin = $0.csPin }))
            }else if draft.kind == .ethernetPHY{
                EthernetPHYFields(config: Binding(get: { draft.ethernetPHY ?? EthernetPHYConfiguration() }, set: { draft.ethernetPHY = $0; if !$0.resetPin.isEmpty { draft.pin = $0.resetPin } }))
            }else if draft.kind == .virtualSwitch{
                VirtualSwitchFields(config: Binding(get: { draft.virtualSwitch ?? VirtualSwitchConfiguration() }, set: { draft.virtualSwitch = $0 }))
            }else if draft.kind == .networkAssistant{
                NetworkAssistantFields(config: Binding(get: { draft.networkAssistant ?? NetworkAssistantConfiguration() }, set: { draft.networkAssistant = $0 }))
            }else if draft.kind == .mqttLab{
                MQTTFields(config: Binding(get: { draft.mqttLab ?? MQTTConfiguration() }, set: { draft.mqttLab = $0 }))
            }else if draft.kind == .modbusTCP{
                ModbusTCPFields(config: Binding(get: { draft.modbusTCP ?? ModbusTCPConfiguration() }, set: { draft.modbusTCP = $0 }))
            }else if draft.kind == .i2sController{
                I2SFields(config: Binding(get: { draft.i2sController ?? I2SConfiguration() }, set: { draft.i2sController = $0; draft.pin = $0.wsPin }))
            }else if draft.kind == .inmp441{
                INMP441Fields(config: Binding(get: { draft.inmp441 ?? INMP441Configuration() }, set: { draft.inmp441 = $0 }))
            }else if draft.kind == .wm8978{
                WM8978Fields(config: Binding(get: { draft.wm8978 ?? WM8978Configuration() }, set: { draft.wm8978 = $0; draft.address = $0.i2cAddress }))
            }else if draft.kind == .spectrumAnalyzer{
                SpectrumAnalyzerFields(config: Binding(get: { draft.spectrumAnalyzer ?? SpectrumAnalyzerConfiguration() }, set: { draft.spectrumAnalyzer = $0 }))
            }else{Text("J12   PB12 / CS   PB13 / CLK   PC2 / MISO   PC3 / MOSI").font(.caption.monospaced())}
            if draft.kind.isGPIO || draft.kind == .rotaryEncoder || draft.kind == .rs485 || draft.kind == .tmp102 || draft.kind == .ina180 || draft.kind == .adxl345 || draft.kind == .mpu6050 || draft.kind == .voltageDivider || draft.kind == .tb6612fng || draft.kind == .motorEncoder {
                let registry = PinRegistry(model.modules.filter { $0.id != draft.id })
                let free = TraceSource.pins.compactMap { Pin($0.name) }.filter { !registry.occupied($0) && PinRegistry.shared($0) == nil }
                Text("可用引脚  " + free.prefix(6).map(\.description).joined(separator: "  ")).font(.caption.monospaced())
            }
            Toggle("接入开发板",isOn:$draft.enabled)
            if let error=model.errorText {Text(error).font(.caption).foregroundStyle(.red)}
            HStack{Spacer();Button("取消"){dismiss()};Button("保存模块"){
                if draft.kind == .i2c {guard let a=Int(address,radix:16) else{model.report(LabFailure("请输入十六进制地址。"));return};draft.address=a}
                if copies>1,let cfg=draft.lesson{
                    let free=model.availableRGB(excluding:Set(cfg.pins.map{$0.uppercased()}))
                    guard free.count>=copies-1 else{model.report(LabFailure("空闲 RGB 接线组不足，请减少数量或分次指定引脚。"));return}
                    let group=(0..<copies).map{i -> ModuleSpec in var m=draft;m.id=UUID();m.name += " "+String(i+1);if i>0{m.lesson?.pins=free[i-1]};return m}
                    if model.setModules(model.modules+group){dismiss()};return
                }
                let rows=model.modules.contains(where:{$0.id==draft.id}) ? model.modules.map{$0.id==draft.id ? draft:$0} : model.modules+[draft]
                if model.setModules(rows){dismiss()}
            }.keyboardShortcut(.defaultAction)}
        }.textFieldStyle(.roundedBorder).padding(24).frame(width:450).background(Studio.paper).onAppear{model.dismissError()}
    }
}


private struct EncoderFields: View {
    @Binding var config: EncoderConfiguration

    var body: some View {
        HStack {
            Text("CLK")
            TextField("PE10", text: $config.clockPin)
            Text("DT")
            TextField("PE11", text: $config.dataPin)
            Text("SW")
            TextField("PE12", text: $config.switchPin)
        }
        Stepper("相邻边沿间隔 \(config.dwellMS) ms", value: $config.dwellMS, in: 1...100)
        Toggle("反向旋转", isOn: $config.reversed)
        Toggle("SW 高电平有效", isOn: $config.switchActiveHigh)
    }
}

struct InputControls: View {
    @StudioState private var showBurst = false
    @ObservedObject var model: LabModel
    let module: ModuleSpec
    @StudioState private var count = 1
    @StudioState private var duration = 100
    var standalone = false
    @StudioState private var microseconds = false
    @StudioState private var width = 3
    @StudioState private var gap = 7
    @StudioState private var pulses = 3

    private var title: String {
        switch module.kind {
        case .flameSensor: return "检测到火焰"
        case .infraredSensor: return "障碍物遮挡"
        case .rotaryEncoder: return "按住 SW"
        default: return "激活输入"
        }
    }

    var body: some View {
        let active = model.runtime.active[module.id] ?? false
        let high = active == (module.encoder?.switchActiveHigh ?? module.activeHigh)
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Toggle(title, isOn: Binding(get: { active }, set: { model.setInput(module, active: $0) }))
                Spacer()
                Text(model.available ? (high ? "高电平" : "低电平") : "未加载").font(.caption.monospaced())
            }
            if module.kind == .digitalInput, let pin = Pin(module.pin) {
                DisclosureGroup("脉冲发生器", isExpanded: $showBurst) {
                    VStack(alignment: .leading, spacing: 6) {
                        let unit = microseconds ? "µs" : "ms"
                        let factor = microseconds ? 1 : 1000
                        let period = (width + gap) * factor
                        Picker("时间单位", selection: $microseconds) {
                            Text("毫秒 ms").tag(false)
                            Text("微秒 µs").tag(true)
                        }.pickerStyle(.segmented)
                        HStack {
                            Stepper("有效时长 \(width) \(unit)", value: $width, in: 1...1000)
                            Spacer()
                            Menu("预设") {
                                Button("10 µs · 10 kHz") { microseconds = true; width = 10; gap = 90 }
                                Button("500 µs · 1 kHz") { microseconds = true; width = 500; gap = 500 }
                                Button("3 ms · 100 Hz") { microseconds = false; width = 3; gap = 7 }
                            }.fixedSize()
                        }
                        Stepper("间隔 \(gap) \(unit)", value: $gap, in: 1...1000)
                        Stepper("脉冲数 \(pulses)", value: $pulses, in: 1...20)
                        Text(String(format: "%.2f Hz · 高电平 %.1f%%", 1_000_000.0 / Double(period),
                                    100.0 * Double(module.activeHigh ? width : gap) / Double(width + gap))
                             + " · 共 \((width + gap) * pulses) \(unit)").font(.caption.monospaced())
                        HStack {
                            Button("发送并查看波形") {
                                model.instruments.captureBurst(model, pin: pin, idleHigh: !module.activeHigh,
                                    width: width * factor, gap: gap * factor, count: pulses)
                            }.buttonStyle(.glassProminent)
                                .disabled(model.instruments.busy || model.instruments.collecting)
                                .help("单独采集并冻结这组脉冲。已有采集时请选择仅发送。")
                            Button("仅发送") {
                                let w = width * factor, g = gap * factor, n = pulses, idle = !module.activeHigh
                                model.boardAction({ try $0.generatePulseTrain(pin: pin, idleHigh: idle, widthUS: w, gapUS: g, count: n) }) {}
                            }
                        }.disabled(active || period * pulses > 10_000_000)
                        Text(active ? "请先关闭激活输入。" : "暂停时也会推进虚拟时间，最长 10 秒。结束后返回空闲电平。")
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(.top, 6)
                }
            }
            if module.kind == .infraredSensor {
                HStack {
                    Stepper("\(duration) ms", value: $duration, in: 10...2000, step: 10)
                    Button("模拟一次遮挡") { model.obstruct(module, milliseconds: duration) }.disabled(active)
                }
            }
            if module.kind == .rotaryEncoder {
                HStack {
                    Button("逆时针") { model.turn(module, clockwise: false, count: count) }
                    Button("顺时针") { model.turn(module, clockwise: true, count: count) }
                    Stepper("\(count) 格", value: $count, in: 1...20)
                }
                HStack {
                    Text("累计 \(model.runtime.turns[module.id] ?? 0) 格").monospacedDigit()
                    if model.available && !model.busy { Text("CLK 1 · DT 1").font(.caption.monospaced()) }
                    Spacer()
                    Button("计数清零") { model.runtime.turns[module.id] = 0 }.controlSize(.small)
                }
            }
        }.disabled(!model.available || model.busy)
        .onAppear { if standalone { showBurst = true } }
    }
}

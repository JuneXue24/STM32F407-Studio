import LabCore
import SwiftUI

struct ModuleRack: View {
    @ObservedObject var model: LabModel
    @StudioState private var draft: ModuleSpec?
    @StudioState private var choosing=false
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                HStack {
                    VStack(alignment:.leading,spacing:3){Text("我的模块").font(.title2.bold());Text("\(model.modules.filter(\.enabled).count) 个已接线").foregroundStyle(.secondary).font(.callout)}
                    Spacer()
                    Button {choosing.toggle()} label:{Label(choosing ? "收起模板":"添加模块",systemImage:choosing ? "chevron.up":"plus")}.disabled(model.available || model.busy)
                }
                if choosing || model.modules.isEmpty {
                    TemplateBrowser(model:model){k in draft=model.suggestedModule(k)}.disabled(model.available || model.busy)
                }
                if model.modules.contains(where:{$0.enabled && $0.kind.lesson?.isAnalog == false}){
                    Picker("仿真时钟预设",selection:$model.lessonClock){ForEach(LessonClock.allCases,id:\.self){Text($0.rawValue).tag($0)}}.disabled(model.available || model.busy)
                    Text("定时器输入 APB1  \(model.lessonClock.lowMHz) MHz  ·  APB2  \(model.lessonClock.highMHz) MHz").font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                if !model.modules.isEmpty {
                    ForEach(model.modules) {m in ModuleRow(model:model,module:m,edit:{draft=m})}
                }
                HStack{
                    Button("导入 JSON…"){model.moduleFile(export:false)}.disabled(model.available || model.busy)
                    Button("导出模块组合…"){model.moduleFile(export:true)}.disabled(model.modules.isEmpty)
                }
                Text("停止仿真后可编辑、断开或删除接线。模块组合会自动保存在此 Mac 上。").font(.caption).foregroundStyle(.secondary)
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
                Text(module.enabled ? "已接线":"已断开").font(.caption).foregroundStyle(.secondary)
                Menu {
                    Button("编辑模块",action:edit)
                    Button(module.enabled ? "断开接线":"接入模块"){
                        var m=module;m.enabled.toggle();_=model.setModules(model.modules.map{$0.id==m.id ? m:$0})
                    }
                    Button("删除模块",role:.destructive){_=model.setModules(model.modules.filter{$0.id != module.id})}
                } label:{Image(systemName:"ellipsis.circle")}.menuStyle(.borderlessButton).fixedSize().disabled(model.available || model.busy)
            }
            if !module.notes.isEmpty {Text(module.notes).font(.caption).foregroundStyle(.secondary)}
            Text(module.wiring).font(.caption.monospaced()).foregroundStyle(.secondary)
            if module.enabled {
                switch module.kind {
                case .ultrasonic,.rgb,.servo,.photoresistor,.mq2:
                    if let config=module.lesson{LessonCard(model:model,module:module,config:config)}
                case .digitalInput:
                    Button(model.levels[module.id] == true ? "恢复空闲":"激活输入"){model.toggleModule(module)}.disabled(!model.available || model.busy)
                case .digitalOutput:
                    HStack{Button("采样引脚"){if let p=Pin(module.pin) {model.boardAction({try $0.pins([p])}){v in if let high=v[p.description]{reading=(high ? "高电平":"低电平")+(high==module.activeHigh ? " · 有效":" · 空闲")}}}};Text(model.available ? reading:"—").font(.callout.monospaced())}.disabled(!model.available || model.busy)
                case .i2c,.spi:
                    HStack{
                        TextField("地址",text:$address).frame(width:48);TextField("数值",text:$value).frame(width:48)
                        Button("读"){reg(false)};Button("写"){reg(true)};Text(reading).monospaced()
                    }.disabled(!model.available || model.busy)
                    Text(module.kind == .spi ? "HEX · 命令 bit7=1 读，bit7=0 写，低 7 位为地址。":"HEX · 首个写入字节指定寄存器地址，连续读写自动递增。").font(.caption).foregroundStyle(.secondary)
                case .uart: SerialPane(model:model,uart:module.uart).frame(height:160)
                }
            }
        }.panelCard()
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
            }else if draft.kind.isGPIO {
                TextField("引脚，例如 PA4",text:$draft.pin)
                Picker("有效电平",selection:$draft.activeHigh){Text("高电平").tag(true);Text("低电平").tag(false)}.pickerStyle(.segmented)
            }else if draft.kind == .i2c {
                TextField("7 位地址（十六进制）",text:$address)
                Text("J11   PB10 / SCL   PB11 / SDA").font(.caption.monospaced())
            }else if draft.kind == .uart{
                Picker("收发通道",selection:$draft.uart){Text("USART1").tag(1);Text("USART2").tag(2)}
            }else{Text("J12   PB12 / CS   PB13 / CLK   PC2 / MISO   PC3 / MOSI").font(.caption.monospaced())}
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
        }.textFieldStyle(.roundedBorder).padding(24).frame(width:450).onAppear{model.dismissError()}
    }
}


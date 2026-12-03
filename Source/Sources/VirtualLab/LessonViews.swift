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
        return groups.filter {group in group.allSatisfy{name in
            guard let p=Pin(name) else{return false}
            return !extra.contains(name) && !moduleUses(p) && !sensors.contains(where:{$0.connected && $0.pin==p}) && !(encoderConnected && Board.encoder.contains(p))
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
    static func group(_ k:ModuleKind)->Int {
        switch k{case .ultrasonic,.digitalInput:return 1;case .rgb,.servo,.digitalOutput:return 2;default:return 3}
    }
    static func detail(_ k:ModuleKind)->String {
        switch k {
        case .ultrasonic:return "TRIG / ECHO · 可调距离"
        case .rgb:return "R / G / B · 支持多灯"
        case .servo:return "PWM · 位置或连续旋转"
        case .digitalInput:return "开关 · 高低电平"
        case .digitalOutput:return "GPIO · 逻辑探头"
        case .i2c:return "J11 · 可设地址"
        case .spi:return "J12 · 寄存器从机"
        case .uart:return "USART1 或 USART2"
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            HStack{Text("选择模块").font(.headline);Spacer();TextField("搜索名称或信号",text:$search).frame(maxWidth:155)}
            Picker("类别",selection:$category){Text("全部").tag(0);Text("输入").tag(1);Text("输出").tag(2);Text("通信").tag(3)}.pickerStyle(.segmented).labelsHidden()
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
            let labels=kind == .rgb ? ["红 R","绿 G","蓝 B"]:kind == .servo ? ["信号 PWM"]:["触发 TRIG","回波 ECHO"]
            HStack{ForEach(labels.indices,id:\.self){i in VStack(alignment:.leading){Text(labels[i]).font(.caption);TextField("GPIO",text:$config.pins[i])}}}
            Divider()
            switch kind{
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


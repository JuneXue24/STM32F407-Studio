import AppKit
import LabCore
import SwiftUI
import UniformTypeIdentifiers

enum ModuleKind: String, Codable, CaseIterable, Identifiable {
    case ultrasonic, rgb, servo, photoresistor, mq2, digitalInput, digitalOutput, i2c, spi, uart
    var lesson: LessonKind? {LessonKind(rawValue:rawValue)}
    var id: Self { self }
    var title: String {
        switch self { case .photoresistor: return "光敏电阻"; case .mq2: return "MQ-2 烟雾与可燃气体"; case .ultrasonic:return "超声波测距";case .rgb:return "RGB 灯";case .servo:return "舵机"; case .digitalInput: return "数字输入"; case .digitalOutput: return "数字输出探头"; case .i2c: return "I²C 寄存器从机"; case .spi: return "SPI 寄存器从机"; case .uart: return "UART 终端" }
    }
    var icon: String {
        switch self {case .photoresistor: return "sun.max"; case .mq2: return "smoke"; case .ultrasonic:return "wave.3.right";case .rgb:return "lightbulb.led";case .servo:return "gauge.with.dots.needle.50percent"; case .digitalInput: return "switch.2"; case .digitalOutput: return "lightbulb"; case .i2c: return "memorychip"; case .spi: return "cpu"; case .uart: return "terminal" }
    }
    var isGPIO: Bool { self == .digitalInput || self == .digitalOutput }
}
struct ModuleSpec: Codable, Identifiable {
    var id = UUID()
    var name: String
    var kind: ModuleKind
    var pin = "PA4"
    var activeHigh = true
    var address = 72
    var uart = 2
    var enabled = true
    var notes = ""
    var lesson: LessonConfiguration?
    enum CodingKeys: String, CodingKey { case name,kind,pin,activeHigh,address,uart,enabled,id,notes,lesson }
    static func template(_ kind: ModuleKind) -> Self {
        let names: [ModuleKind:String] = [.photoresistor: "光敏电阻", .mq2: "MQ-2 烟雾与可燃气体", .ultrasonic:"超声波测距",.rgb:"RGB 灯",.servo:"SG90 舵机",.digitalInput:"门磁开关",.digitalOutput:"外接指示灯",.i2c:"I²C 传感器",.spi:"SPI 从机",.uart:"Wi-Fi 串口终端"]
        return Self(name:names[kind]!,kind:kind,pin:kind == .digitalOutput ? "PC4":"PA4",lesson:kind.lesson.map(LessonConfiguration.init))
    }
    var wiring: String {
        switch kind {
        case .photoresistor, .mq2:
            guard let config = lesson, let pin = config.pins.first.flatMap(Pin.init),
                  let channel = LessonConfiguration.adc1Channel(for: pin) else { return "ADC1" }
            let analog = "AO \(pin) · ADC1_IN\(channel)"
            return config.digitalPin.isEmpty ? analog : analog + " · DO \(config.digitalPin)"
        case .ultrasonic,.rgb,.servo:
            let labels=kind == .ultrasonic ? ["TRIG","ECHO"] : kind == .rgb ? ["R","G","B"]:["PWM"]
            return zip(labels,lesson?.pins ?? []).map{ $0+" "+$1 }.joined(separator:" · ")
        case .digitalInput,.digitalOutput: return "\(pin) · \(activeHigh ? "高":"低")电平有效"
        case .i2c: return String(format:"J11 · I²C2 · 0x%02X",address)
        case .spi: return "J12 · SPI2 · PB12 /CS"
        case .uart: return uart == 1 ? "J8 · USART1 · PA9 / PA10":"J10 / J9 · USART2 · PA2 / PA3"
        }
    }
}
extension ModuleSpec {
    init(from decoder:Decoder)throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        let kind=try c.decode(ModuleKind.self,forKey:.kind)
        self = .template(kind)
        notes=try c.decodeIfPresent(String.self,forKey:.notes) ?? ""
        if let lessonKind = kind.lesson, c.contains(.lesson), try !c.decodeNil(forKey: .lesson) {
            lesson = try LessonConfiguration(from: c.superDecoder(forKey: .lesson), defaults: lessonKind)
        }
        id=try c.decodeIfPresent(UUID.self,forKey:.id) ?? UUID()
        name=try c.decode(String.self,forKey:.name)
        pin=try c.decodeIfPresent(String.self,forKey:.pin) ?? pin
        address=try c.decodeIfPresent(Int.self,forKey:.address) ?? address
        activeHigh=try c.decodeIfPresent(Bool.self,forKey:.activeHigh) ?? activeHigh
        uart=try c.decodeIfPresent(Int.self,forKey:.uart) ?? uart
        enabled=try c.decodeIfPresent(Bool.self,forKey:.enabled) ?? enabled
    }
}
struct ModuleFile: Codable {
    var version = 1
    var modules: [ModuleSpec]
}
extension LabModel {
    static let mediaFolder = FileManager.default.urls(for: .applicationSupportDirectory,in: .userDomainMask)[0]
        .appendingPathComponent("lab.xyd.stm32virtuallab/Media",isDirectory:true)
    var options: BoardOptions {
        var v = BoardOptions()
        v.storage = Self.mediaFolder; v.boot = boot; v.battery = battery; v.inserted = cardInserted; v.rom = romURL; v.cardSPI=cardSPI
        v.i2cAddress = modules.first(where:{$0.kind == .i2c && $0.enabled})?.address
        v.spiModule = modules.contains(where:{$0.kind == .spi && $0.enabled})
        v.lessonClock=lessonClock
        v.lessons=modules.compactMap{m in guard m.enabled,let kind=m.kind.lesson,let config=m.lesson else{return nil};return LessonAttachment(id:m.id,kind:kind,config:config)}
        return v
    }
    // Fixed EEPROM, NOR and touch/display control lines should not be driven by a sensor.
    private static let storageAndDisplayPins: Set<String> = [
        "PA5", "PA6", "PA7", "PB0", "PB1", "PB6", "PB7", "PB14", "PB15", "PC13",
        "PD4", "PD5", "PD7", "PD11", "PE5", "PE6"
    ]

    func validated(_ group: [ModuleSpec]) throws -> [ModuleSpec] {
        var result=group, driven=Set<String>()
        var buses=Set<ModuleKind>()
        for i in result.indices {
            result[i].name=result[i].name.trimmingCharacters(in:.whitespacesAndNewlines)
            let m=result[i]
            guard !m.name.isEmpty, m.name.count<=80 else { throw LabFailure("模块名称需要 1–80 个字符。") }
            if let kind=m.kind.lesson {
                let cfg=try (m.lesson ?? LessonConfiguration(kind)).checked(for:kind)
                result[i].lesson=cfg
                if m.enabled {
                    for name in cfg.wiringPins {
                        let pin=Pin(name)!
                        if kind.isAnalog, Self.storageAndDisplayPins.contains(name) {
                            throw LabFailure("\(pin) 已连接板载存储或显示电路。")
                        }
                        guard !Board.reserved.contains(pin),driven.insert(name).inserted,
                              !(encoderConnected && Board.encoder.contains(pin)),!sensors.contains(where:{$0.connected && $0.pin==pin})
                        else{throw LabFailure("\(name) 已接线，请更换引脚。")}
                    }
                }
            }
            if m.kind.isGPIO {
                guard let p=Pin(m.pin.trimmingCharacters(in:.whitespacesAndNewlines).uppercased()) else {throw LabFailure("请输入有效引脚，例如 PA4。")}
                result[i].pin=p.description
                if m.enabled, m.kind == .digitalInput {
                    guard !Board.reserved.contains(p), !(encoderConnected && Board.encoder.contains(p)),
                          !sensors.contains(where:{$0.connected && $0.pin==p}), driven.insert(p.description).inserted
                    else {throw LabFailure("\(p) 已被另一输入或板载功能占用。")}
                }
            }
            if m.kind == .i2c && !(8...119).contains(m.address) {throw LabFailure("I²C 地址须在 0x08–0x77 之间。")}
            if m.kind == .uart && !(1...2).contains(m.uart) {throw LabFailure("仅支持 USART1 和 USART2。")}
            if m.enabled && (m.kind == .spi || m.kind == .i2c), !buses.insert(m.kind).inserted {throw LabFailure("该总线的模板从机已接入，请先断开原模块。")}
        }
        let busPins = (buses.contains(.spi) ? ["PB12","PB13","PC2","PC3"] : []) + (buses.contains(.i2c) ? ["PB10","PB11"] : [])
        guard driven.isDisjoint(with:busPins),!sensors.contains(where:{$0.connected && busPins.contains($0.pin?.description ?? "")}) else {throw LabFailure("输入引脚与已接入的总线模块冲突。")}
        return result
    }
    @discardableResult func setModules(_ candidate:[ModuleSpec])->Bool {
        guard !available,!busy else { report(LabFailure("请先停止仿真，再修改模块接线。")); return false }
        do {let checked=try validated(candidate); let data=try JSONEncoder().encode(ModuleFile(modules:checked))
            UserDefaults.standard.set(data,forKey:"module-rack-v1");modules=checked;levels=[:];dismissError();return true
        } catch {report(error);return false}
    }
    func moduleFile(export: Bool) {
        do {
            if export {
                let panel=NSSavePanel();panel.nameFieldStringValue="modules.json";panel.allowedContentTypes=[.json]
                guard panel.runModal() == .OK,let url=panel.url else{return}
                let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
                try encoder.encode(ModuleFile(modules:modules)).write(to:url,options:.atomic)
            } else {
                let panel=NSOpenPanel();panel.allowedContentTypes=[.json]
                guard panel.runModal() == .OK,let url=panel.url else{return}
                let file=try JSONDecoder().decode(ModuleFile.self,from:Data(contentsOf:url))
                guard file.version==1,!file.modules.isEmpty else {throw LabFailure("需要版本为 1 的非空模块模板。")}
                _=setModules(modules+file.modules.map{var m=$0;m.id=UUID();return m})
            }
        } catch {report(error)}
    }
    func boardAction<T>(_ operation:@escaping(LabSession)throws->T, done:@escaping(T)->Void) {
        guard available,!busy else{return}
        busy=true
        Task {
            defer{busy=false}
            do{let result=try await worker.run {s in guard let s else{throw LabFailure("当前没有已加载的固件。")};return try operation(s)}
                done(result)
            }catch{report(error)}
        }
    }
    func toggleModule(_ m:ModuleSpec) {
        guard let p=Pin(m.pin) else{return}
        let active = !(levels[m.id] ?? false)
        boardAction({try $0.drive(p,high:active == m.activeHigh)}){self.levels[m.id]=active}
    }
    func chooseROM() {
        let panel=NSOpenPanel();panel.title="选择 STM32F407 系统引导 ROM 原始镜像"
        if panel.runModal() == .OK {romURL=panel.url}
    }
    func cardFile(export:Bool) {
        guard !available,!busy else{return}
        let image=Self.mediaFolder.appendingPathComponent("tf.img")
        do {
            if export {
                let save=NSSavePanel();save.nameFieldStringValue="tf.img"
                guard save.runModal() == .OK,let url=save.url else{return}
                try Data(contentsOf:image,options:.mappedIfSafe).write(to:url,options:.atomic)
            }else {
                let open=NSOpenPanel();open.title="选择 TF 卡镜像，复制为当前虚拟卡";guard open.runModal() == .OK,let url=open.url else{return}
                let n=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
                guard n>=512*1024,n<=2_147_483_648,n%512==0 else{throw LabFailure("镜像须以 512 字节对齐，容量 512 KiB–2 GiB。")}
                try FileManager.default.createDirectory(at:Self.mediaFolder,withIntermediateDirectories:true)
                try Data(contentsOf:url,options:.mappedIfSafe).write(to:image,options:.atomic)
            }
        }catch{report(error)}
    }
    func refreshDisplay() async {
        guard available,!busy else{return}
        let previous=frameRevision
        do {let result=try await worker.run {s in try s?.panel(previous:previous)}
            guard available,let (revision,data)=result,let data,data.count == 240*320*2 else{return}
            var rgba=[UInt8](repeating:255,count:240*320*4)
            for i in 0..<(240*320) {
                let word=Int(data[i*2]) | Int(data[i*2+1])<<8
                rgba[i*4]=UInt8(((word>>11)&31)*255/31)
                rgba[i*4+1]=UInt8(((word>>5)&63)*255/63)
                rgba[i*4+2]=UInt8((word&31)*255/31)
            }
            if let provider=CGDataProvider(data:Data(rgba) as CFData),let cg=CGImage(width:240,height:320,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:960,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipLast.rawValue),provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent){
                panelImage=NSImage(cgImage:cg,size:NSSize(width:240,height:320));frameRevision=revision
            }
        }catch{if available{report(error)}}
    }
    func touchPanel(x:Int,y:Int,down:Bool) {
        guard available else{return}
        Task{do{try await worker.run{s in try s?.touch(x:x,y:y,down:down)}}catch{report(error)}}
    }
}


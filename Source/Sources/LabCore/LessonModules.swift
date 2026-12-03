import Foundation

public enum LessonClock:String, CaseIterable, Sendable {
    case course = "课程 168 MHz", hsi = "HSI 16 MHz"
    public var lowMHz:Int {self == .course ? 84 : 16}
    public var highMHz:Int {self == .course ? 168 : 16}
}
public enum LessonKind: String, Codable, Sendable { case ultrasonic, rgb, servo }

public struct LessonConfiguration: Codable, Sendable {
    public var pins: [String]
    public var distance = 100, minimumDistance = 2, maximumDistance = 400
    public var speed = 343, triggerUS = 10, delayUS = 200
    public var target = true, commonAnode = false, brightness = 100
    public var minUS = 500, centerUS = 1500, maxUS = 2500, travel = 180, periodMS = 20
    public var continuous = false, reverse = false
    public init(_ kind: LessonKind) {
        switch kind {
        case .ultrasonic: pins = ["PD6","PD3"]
        case .rgb: pins = ["PD12","PD13","PD14"]
        case .servo: pins = ["PB10"]
        }
    }
    private enum CodingKeys: String, CodingKey { case pins, distance, minimumDistance, maximumDistance, speed, triggerUS, delayUS, target, commonAnode, brightness, minUS, centerUS, maxUS, travel, periodMS, continuous, reverse }

    public init(from decoder: Decoder, defaults kind: LessonKind) throws {
        self.init(kind)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        pins = try values.decodeIfPresent([String].self, forKey: .pins) ?? pins
        distance = try values.decodeIfPresent(Int.self, forKey: .distance) ?? distance
        minimumDistance = try values.decodeIfPresent(Int.self, forKey: .minimumDistance) ?? minimumDistance
        maximumDistance = try values.decodeIfPresent(Int.self, forKey: .maximumDistance) ?? maximumDistance
        speed = try values.decodeIfPresent(Int.self, forKey: .speed) ?? speed
        triggerUS = try values.decodeIfPresent(Int.self, forKey: .triggerUS) ?? triggerUS
        delayUS = try values.decodeIfPresent(Int.self, forKey: .delayUS) ?? delayUS
        target = try values.decodeIfPresent(Bool.self, forKey: .target) ?? target
        commonAnode = try values.decodeIfPresent(Bool.self, forKey: .commonAnode) ?? commonAnode
        brightness = try values.decodeIfPresent(Int.self, forKey: .brightness) ?? brightness
        minUS = try values.decodeIfPresent(Int.self, forKey: .minUS) ?? minUS
        centerUS = try values.decodeIfPresent(Int.self, forKey: .centerUS) ?? centerUS
        maxUS = try values.decodeIfPresent(Int.self, forKey: .maxUS) ?? maxUS
        travel = try values.decodeIfPresent(Int.self, forKey: .travel) ?? travel
        periodMS = try values.decodeIfPresent(Int.self, forKey: .periodMS) ?? periodMS
        continuous = try values.decodeIfPresent(Bool.self, forKey: .continuous) ?? continuous
        reverse = try values.decodeIfPresent(Bool.self, forKey: .reverse) ?? reverse
    }

    public func checked(for kind:LessonKind)throws -> Self {
        var result=self
        let expected = kind == .rgb ? 3 : kind == .ultrasonic ? 2 : 1
        let pins=self.pins.compactMap(Pin.init)
        guard pins.count==expected, Set(pins).count==expected else{throw LabFailure("请为每条信号选择不同的有效 GPIO。")}
        result.pins=pins.map(\.description)
        switch kind {
        case .ultrasonic:
            guard minimumDistance>=1, maximumDistance<=1000, minimumDistance<maximumDistance,
                  (minimumDistance...maximumDistance).contains(distance), (250...450).contains(speed),
                  (1...1000).contains(triggerUS), (1...10000).contains(delayUS)
            else {throw LabFailure("量程需在 1–1000 cm 内且包括初始距离。声速 250–450 m/s，触发 1–1000 µs，响应延迟 1–10000 µs。")}
        case .servo:
            guard minUS>=100, minUS<centerUS, centerUS<maxUS, maxUS<=5000, (5...50).contains(periodMS),
                  maxUS<periodMS*1000, (1...360).contains(travel)
            else {throw LabFailure("脉宽需按最小 < 中位 < 最大排列，范围 100–5000 µs，行程 1–360°，周期 5–50 ms。")}
        case .rgb:
            guard (0...100).contains(brightness) else {throw LabFailure("灯的亮度上限须在 0–100%。")}
        }
        return result
    }
    public func servoValue(_ signal:LessonSignal)->Double? {
        guard signal.period>0,abs(signal.period-Double(periodMS*1000))<=Double(periodMS*1000)*0.25,
              signal.pulse>=Double(minUS)*0.85,signal.pulse<=Double(maxUS)*1.15 else{return nil}
        let u=signal.pulse
        let signed=u<Double(centerUS) ? (u-Double(centerUS))/Double(centerUS-minUS):(u-Double(centerUS))/Double(maxUS-centerUS)
        let p=max(-1,min(1,reverse ? -signed:signed))
        return continuous ? p*100 : (p+1)*Double(travel)/2
    }
    public func rgbValue(_ signal:LessonSignal)->Double {
        guard signal.mode != "OFF" else{return 0}
        return min(1,max(0,commonAnode ? 1-signal.duty:signal.duty))*Double(brightness)/100
    }
}

public struct LessonAttachment: Sendable {
    public let id:UUID,kind:LessonKind
    public let config:LessonConfiguration
    public init(id:UUID,kind:LessonKind,config:LessonConfiguration){self.id=id;self.kind=kind;self.config=config}
    var device:String{"mod"+id.uuidString.replacingOccurrences(of:"-",with:"")}
}

public struct LessonSignal:Sendable {
    public let mode:String
    public let duty:Double,pulse:Double,period:Double
}
public struct LessonReading:Sendable {
    public var signals:[LessonSignal]=[]
    public var triggers=0,echoUS=0
    public init(){}
}

extension LabSession {
    func mountLessons()throws {
        guard !settings.lessons.isEmpty else{return}
        var definitions=[String](), wires=[String:[String]]()
        for mod in settings.lessons {
            let c=try mod.config.checked(for:mod.kind)
            func connect(_ name:String,_ target:String){
                guard let p=Pin(name) else{return}
                wires["gpioPort"+p.port,default:[]].append("    \(p.number) -> \(target)@0")
            }
            if mod.kind == .ultrasonic {
                let echo=Pin(c.pins[1])!
                definitions += ["\(mod.device): Lab.XYDRange @ sysbus",
                    "    minTrigger: \(c.triggerUS)","    responseDelay: \(c.delayUS)","    speed: \(c.speed)",
                    "    distance: \(c.distance)","    target: \(c.target)","    Echo -> gpioPort\(echo.port)@\(echo.number)"]
                connect(c.pins[0],mod.device)
            }else{
                for (index,name) in c.pins.enumerated(){
                    let pin=Pin(name)!, device="\(mod.device)c\(index)"
                    definitions += ["\(device): Lab.XYDSignal @ sysbus","    port: \((pin.gpioBase-0x40020000)/0x400)","    pin: \(pin.number)","    apb1MHz: \(settings.lessonClock.lowMHz)","    apb2MHz: \(settings.lessonClock.highMHz)"]
                    connect(name,device)
                }
            }
        }
        for port in wires.keys.sorted(){definitions += ["\(port):"] + wires[port]!}
        try definitions.joined(separator:"\n").write(to:directory.appendingPathComponent("lesson.repl"),atomically:true,encoding:.utf8)
        try command("machine LoadPlatformDescription @lesson.repl")
    }
    public func rangeTarget(_ id:UUID,distance:Int,present:Bool)throws {
        guard let mod=settings.lessons.first(where:{$0.id==id && $0.kind == .ultrasonic}),
              (mod.config.minimumDistance...mod.config.maximumDistance).contains(distance) else{throw LabFailure("当前距离超出模块量程。")}
        try command("sysbus.\(mod.device) Distance \(distance); sysbus.\(mod.device) Target \(present)")
    }
    public func lessonReadings()throws->[UUID:LessonReading] {
        var values=[UUID:LessonReading]()
        for mod in settings.lessons {
            var result=LessonReading()
            if mod.kind == .ultrasonic {
                let v=try tagged("sysbus.\(mod.device) Sample","RANGE_").split(separator:",").compactMap{Int($0)}
                guard v.count==2 else{throw LabFailure("超声波模型数据无效。")}
                result.triggers=v[0];result.echoUS=v[1]
            }else{
                let queries=mod.config.pins.indices.map{"sysbus.\(mod.device)c\($0) Sample"}
                let lines=try command(queries.joined(separator:"; ")).components(separatedBy:.newlines).filter{$0.hasPrefix("SIGNAL_")}
                result.signals=try lines.map{line in
                    let f=line.dropFirst(7).split(separator:",")
                    guard f.count==4,let duty=Double(f[1]),let pulse=Double(f[2]),let period=Double(f[3]) else{throw LabFailure("PWM 模型数据无效。")}
                    return LessonSignal(mode:String(f[0]),duty:duty,pulse:pulse,period:period)
                }
                guard result.signals.count==queries.count else {throw LabFailure("模块采样数量不符。")}
            }
            values[mod.id]=result
        }
        return values
    }
}


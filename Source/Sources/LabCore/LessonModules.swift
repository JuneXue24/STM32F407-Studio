import Foundation

public enum LessonClock:String, CaseIterable, Sendable {
    case course = "课程 168 MHz", hsi = "HSI 16 MHz"
    public var lowMHz:Int {self == .course ? 84 : 16}
    public var highMHz:Int {self == .course ? 168 : 16}
}
public enum LessonKind: String, Codable, Sendable { case ultrasonic, rgb, servo, photoresistor, mq2
    public var isAnalog: Bool { self == .photoresistor || self == .mq2 }
}

public struct LessonConfiguration: Codable, Sendable {
    public var pins: [String]
    public var distance = 100, minimumDistance = 2, maximumDistance = 400
    public var speed = 343, triggerUS = 10, delayUS = 200
    public var target = true, commonAnode = false, brightness = 100
    public var minUS = 500, centerUS = 1500, maxUS = 2500, travel = 180, periodMS = 20
    public var continuous = false, reverse = false
    public var analogLevel = 30, minimumMV = 0, maximumMV = 3300, threshold = 60
    public var fallingVoltage = false, digitalActiveHigh = false
    public var digitalPin = ""
    public var wiringPins: [String] { digitalPin.isEmpty ? pins : pins + [digitalPin] }

    public func millivolts(at level: Int) -> Int {
        minimumMV + ((maximumMV - minimumMV) * (fallingVoltage ? 100 - level : level) + 50) / 100
    }

    public func digitalHigh(at level: Int) -> Bool { (level >= threshold) == digitalActiveHigh }

    public static func adc1Channel(for pin: Pin) -> Int? {
        switch pin.port {
        case "A" where pin.number <= 7: return pin.number
        case "B" where pin.number <= 1: return 8 + pin.number
        case "C" where pin.number <= 5: return 10 + pin.number
        default: return nil
        }
    }
    public init(_ kind: LessonKind) {
        switch kind {
        case .ultrasonic: pins = ["PD6","PD3"]
        case .rgb: pins = ["PD12","PD13","PD14"]
        case .servo: pins = ["PB10"]
        case .photoresistor:
            pins = ["PC0"]
            analogLevel = 50
            fallingVoltage = true
        case .mq2: pins = ["PC1"]
        }
    }
    private enum CodingKeys: String, CodingKey { case pins, distance, minimumDistance, maximumDistance, speed, triggerUS, delayUS, target, commonAnode, brightness, minUS, centerUS, maxUS, travel, periodMS, continuous, reverse, analogLevel, minimumMV, maximumMV, threshold, fallingVoltage, digitalActiveHigh, digitalPin }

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
        analogLevel = try values.decodeIfPresent(Int.self, forKey: .analogLevel) ?? analogLevel
        minimumMV = try values.decodeIfPresent(Int.self, forKey: .minimumMV) ?? minimumMV
        maximumMV = try values.decodeIfPresent(Int.self, forKey: .maximumMV) ?? maximumMV
        threshold = try values.decodeIfPresent(Int.self, forKey: .threshold) ?? threshold
        fallingVoltage = try values.decodeIfPresent(Bool.self, forKey: .fallingVoltage) ?? fallingVoltage
        digitalActiveHigh = try values.decodeIfPresent(Bool.self, forKey: .digitalActiveHigh) ?? digitalActiveHigh
        digitalPin = try values.decodeIfPresent(String.self, forKey: .digitalPin) ?? digitalPin
    }

    public func checked(for kind:LessonKind)throws -> Self {
        var result=self
        let expected = kind == .rgb ? 3 : kind == .ultrasonic ? 2 : 1
        let pins=self.pins.compactMap(Pin.init)
        guard pins.count==expected, Set(pins).count==expected else{throw LabFailure("请为每条信号选择不同的有效 GPIO。")}
        result.pins=pins.map(\.description)
        result.digitalPin = ""
        switch kind {
        case .photoresistor, .mq2:
            guard Self.adc1Channel(for: pins[0]) != nil else {
                throw LabFailure("AO 必须接 ADC1 支持的引脚。")
            }
            guard (0...3300).contains(minimumMV), (0...3300).contains(maximumMV), minimumMV < maximumMV,
                  (0...100).contains(analogLevel), (0...100).contains(threshold) else {
                throw LabFailure("AO 电压须在 0–3300 mV 且最小值小于最大值。强度和阈值为 0–100%。")
            }
            if kind == .mq2, !digitalPin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard let pin = Pin(digitalPin), !pins.contains(pin) else {
                    throw LabFailure("DO 须使用与 AO 不同的有效 GPIO。")
                }
                result.digitalPin = pin.description
            }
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
        for mod in settings.lessons where !mod.kind.isAnalog {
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
        for mod in settings.lessons where mod.kind.isAnalog {
            let config = try mod.config.checked(for: mod.kind)
            guard let pin = config.pins.first.flatMap(Pin.init),
                  let channel = LessonConfiguration.adc1Channel(for: pin) else { throw LabFailure("无效的 ADC1 引脚。") }
            definitions += ["\(mod.device)wave: Lab.XYDWave @ sysbus", "    adc: adc1", "    trace: trace",
                            "    channel: \(channel)", "    pin: \(TraceSource.gpio(pin).id)"]
            try updateAnalog(config, level: config.analogLevel)
        }
        guard !definitions.isEmpty else { return }
        for port in wires.keys.sorted(){definitions += ["\(port):"] + wires[port]!}
        try definitions.joined(separator:"\n").write(to:directory.appendingPathComponent("lesson.repl"),atomically:true,encoding:.utf8)
        try command("machine LoadPlatformDescription @lesson.repl")
    }
    public func setAnalogLevel(_ id: UUID, level: Int) throws {
        guard let mod = settings.lessons.first(where: { $0.id == id && $0.kind.isAnalog }),
              (0...100).contains(level) else { throw LabFailure("模拟输入强度必须为 0–100%。") }
        try updateAnalog(mod.config.checked(for: mod.kind), level: level)
    }

    private func updateAnalog(_ config: LessonConfiguration, level: Int) throws {
        guard let pin = config.pins.first.flatMap(Pin.init), let channel = LessonConfiguration.adc1Channel(for: pin) else {
            throw LabFailure("AO 引脚无法连接到 ADC1。")
        }
        let sample = (config.millivolts(at: level) * 4095 + 1650) / 3300
        try command("sysbus.adc1 FeedSample \(sample) \(channel) -1")
        let tracePin = Int((pin.gpioBase - 0x40020000) / 0x400) * 16 + pin.number
        try command("sysbus.trace Analog \(tracePin) \(config.millivolts(at: level))")
        if let digital = Pin(config.digitalPin) { try drive(digital, high: config.digitalHigh(at: level)) }
    }

    public func rangeTarget(_ id:UUID,distance:Int,present:Bool)throws {
        guard let mod=settings.lessons.first(where:{$0.id==id && $0.kind == .ultrasonic}),
              (mod.config.minimumDistance...mod.config.maximumDistance).contains(distance) else{throw LabFailure("当前距离超出模块量程。")}
        try command("sysbus.\(mod.device) Distance \(distance); sysbus.\(mod.device) Target \(present)")
    }
    public func lessonReadings(only id: UUID? = nil)throws->[UUID:LessonReading] {
        var values=[UUID:LessonReading]()
        for mod in settings.lessons where !mod.kind.isAnalog && (id == nil || mod.id == id) {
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


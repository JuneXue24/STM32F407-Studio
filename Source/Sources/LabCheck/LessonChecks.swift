import Foundation
import LabCore

func checkLessons(install:RenodeInstallation,firmware:Firmware)throws{
    let range=LessonAttachment(id:UUID(),kind:.ultrasonic,config:.init(.ultrasonic))
    let first=LessonAttachment(id:UUID(),kind:.rgb,config:.init(.rgb))
    var secondConfig=LessonConfiguration(.rgb)
    secondConfig.pins=["PE9","PE11","PE13"];secondConfig.commonAnode=true
    let second=LessonAttachment(id:UUID(),kind:.rgb,config:secondConfig)
    let servo=LessonAttachment(id:UUID(),kind:.servo,config:.init(.servo))
    var opts=BoardOptions();opts.inserted=false;opts.lessons=[range,first,second,servo]
    func expect(_ condition:Bool,_ name:String)throws{guard condition else{throw LabFailure("FAIL "+name)};print("PASS "+name)}
    let s=try LabSession(install:install,firmware:firmware,options:opts)
    try s.advance(milliseconds:95)
    let data=try s.lessonReadings()
    let pwm = try s.inspectPin(Pin("PB10")!)
    try expect(pwm.mode == 2 && pwm.alternate == 1 && pwm.signal?.pulse == 1500, "排针 PB10 复用 AF1 与舵机脉宽一致")
    let width=try s.readRAMWord(0x20000000)
    let triggers=data[range.id]?.triggers ?? 0, generated=data[range.id]?.echoUS ?? 0
    print("TRIG \(triggers) · ECHO \(generated) µs · MCU TIM6 \(width) µs")
    try expect(triggers>0 && generated==5831 && abs(Int(width)-5831)<35,"固件发送 TRIG 并使用 TIM6 测得 100 cm 回波")
    let colors=data[first.id]?.signals.map(first.config.rgbValue) ?? []
    try expect(colors.count==3 && zip(colors,[0.1,0.5,0.9]).allSatisfy{abs($0-$1)<0.01},"第一盏 RGB 灯从 TIM4 三路 PWM 读取 10/50/90%")
    try expect(data[second.id]?.signals.map(second.config.rgbValue)==[0,1,0],"第二盏共阳 RGB 灯独立显示绿色")
    guard let sig=data[servo.id]?.signals.first else{throw LabFailure("缺少舵机采样")}
    try expect(sig.mode=="TIM" && sig.pulse==1500 && sig.period==20000 && servo.config.servoValue(sig)==90,"PB10 TIM2_CH3 1500 µs / 20 ms 指向 90°")
    try s.rangeTarget(range.id,distance:50,present:true)
    try s.drive(Pin("PA0")!,high:true)
    try s.advance(milliseconds:90)
    let half=try s.readRAMWord(0x20000000)
    try expect(abs(Int(half)-2915)<35,"目标改为 50 cm 后，运行中的固件测得约 2915 µs")
    guard let turned=try s.lessonReadings()[servo.id]?.signals.first else{throw LabFailure("缺少舵机信号")}
    try expect(servo.config.servoValue(turned)==180,"固件改变 CCR3 后舵机到达 180°")
    var continuous=servo.config;continuous.continuous=true;continuous.reverse=true
    try expect(continuous.servoValue(sig)==0 && continuous.servoValue(turned) == -100,"连续舵机中位停止、反向满速指令")
    try s.rangeTarget(range.id,distance:50,present:false)
    try s.advance(milliseconds:110)
    try expect(try s.readRAMWord(0x20000008)>0 && s.lessonReadings()[range.id]?.echoUS==0,"关闭目标时固件进入超时分支")
}


import Foundation

struct BackupClock: Codable {
    var registers: [UInt32]
    var domain: UInt32
    var calendarAtStop: Date?
    var stopped: Date
    static var calendar:Calendar {var c=Calendar(identifier:.gregorian);c.timeZone=TimeZone(secondsFromGMT:0)!;return c}
    static func decode(_ tr:UInt32,_ dr:UInt32,format12:Bool)->Date?{
        func dec(_ w:UInt32,_ shift:Int,_ mask:UInt32)->Int{let n=Int((w>>shift)&mask);return (n>>4)*10+(n&15)}
        var hour=dec(tr,16,63)
        if format12{hour=hour%12+((tr&(1<<22))==0 ? 0:12)}
        let components=DateComponents(year:2000+dec(dr,16,255),month:dec(dr,8,31),day:dec(dr,0,63),hour:hour,minute:dec(tr,8,127),second:dec(tr,0,127))
        guard let date=calendar.date(from:components), calendar.component(.day,from:date)==components.day else{return nil}
        return date
    }
    func now()->(UInt32,UInt32)?{
        guard let date=calendarAtStop,domain & 0x8000 != 0 else{return nil}
        let current=date.addingTimeInterval(max(0,Date().timeIntervalSince(stopped)))
        let c=Self.calendar.dateComponents([.year,.month,.day,.weekday,.hour,.minute,.second],from:current)
        func bcd(_ n:Int)->UInt32{UInt32((n/10)*16+n%10)}
        let weekday=((c.weekday!+5)%7)+1
        return (bcd(c.hour!)<<16 | bcd(c.minute!)<<8 | bcd(c.second!),
                bcd(c.year!%100)<<16 | UInt32(weekday)<<13 | bcd(c.month!)<<8 | bcd(c.day!))
    }
}
public extension LabSession {
    func rtcStatus() throws -> String {
        let v=try readWords([0x40002800,0x40002804,0x40002808,0x40002850])
        let date=BackupClock.decode(v[0],v[1],format12:v[2] & 0x40 != 0)
        let fmt=DateFormatter();fmt.timeZone=TimeZone(secondsFromGMT:0);fmt.dateFormat="yyyy-MM-dd HH:mm:ss"
        return (date.map{fmt.string(from:$0)} ?? "日历未设置")+"  ·  BKP0R "+hex(v[3])
    }
}


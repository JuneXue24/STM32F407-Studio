import Foundation
import LabCore

func checkPeripherals(install:RenodeInstallation,firmware:Firmware)throws {
    let media=FileManager.default.temporaryDirectory.appendingPathComponent("xyd-test-"+UUID().uuidString)
    defer{try? FileManager.default.removeItem(at:media)}
    var options=BoardOptions();options.storage=media;options.i2cAddress=0x48;options.spiModule=true
    func expect(_ ok:Bool,_ label:String)throws{guard ok else{throw LabFailure("FAIL "+label)};print("PASS "+label)}
    do {
        let lab=try LabSession(install:install,firmware:firmware,options:options)
        try lab.advance(milliseconds:400)
        try expect(try lab.readRAMWord(0x20000008)==0x407e,"外设示例在 Cortex-M4 上完成")
        try expect(try lab.readRAMWord(0x20000000)==0x1740ef,"固件经 SPI1 读取 JEDEC EF 40 17")
        try expect(try lab.inspectMedia(.eeprom,offset:16,count:1)==Data([0x5a]),"固件经 I²C1 向 AT24C02 的 0x10 写入 5A")
        try expect(try lab.inspectMedia(.nor,offset:48,count:1)==Data([0xa5]),"固件经 PB14 片选完成 NOR 编程")
        try expect(try lab.busRegister(spi:false,address:0x20,write:nil)==0x3c,"固件经 I²C2 写入自定义模块")
        try expect(try lab.busRegister(spi:true,address:0x21,write:nil)==0x66,"固件经 SPI2 写入自定义模块")
        try expect(try lab.busRegister(spi:false,address:31,write:42)==42 && lab.busRegister(spi:true,address:32,write:99)==99,"两个模块的面板读写")
        let nor = try lab.storageSnapshot(.nor)
        let ee = try lab.storageSnapshot(.eeprom)
        try expect(nor.bytes.count == 8388608 && nor.bytes[48] == 0xa5 && nor.events.contains { $0.contains("EF4017") }, "NOR 快照和 JEDEC 收发记录")
        try expect(ee.bytes.count == 256 && ee.bytes[16] == 0x5a && ee.events.contains { $0.contains("WRITE 105A") }, "EEPROM 快照和写入记录")
        try expect(try lab.storageSnapshot(.nor).events == nor.events, "读取快照不会产生 SPI 事务")
        let frame=try lab.panel(previous:-1)
        if let data=frame.1 {print("TFT frame \(data.count) B  first \(Array(data.prefix(2)))  last \(Array(data.suffix(2)))")}
        try expect(frame.1?.count==240*320*2 && frame.1?.prefix(2)==Data([0x6f,0x07]) && frame.1?.suffix(2)==Data([0xdd,0xff]),"FSMC 固件渲染 RGB565 彩条，经背光输出屏幕")
        try expect(try lab.panel(previous:frame.0).1 == nil,"未变化帧不重复读取")
        let pen=Pin("PB1")!
        try lab.touch(x:3000,y:800,down:true)
        try expect(try lab.pins([pen])["PB1"]==false,"触摸拉低 PENIRQ")
        try lab.touch(x:0,y:0,down:false)
        try expect(try lab.pins([pen])["PB1"]==true,"释放触点拉高 PENIRQ")
        try expect(try lab.inspectMedia(.card,offset:510,count:2)==Data([0x55,0xaa]),"TF 卡含 FAT16 引导扇区")
        try expect(try lab.readRAMWord(0x20000004) == 0x1aa,"固件经 SDIO 收到卡的 CMD8 响应")
        try expect(try lab.readRAMWord(0x2000000c) == 0x58903ceb,"固件经 SDIO FIFO 读出 FAT 引导扇区")
        try expect(try lab.usb(.attach).contains("端点 0"),"USB FS 虚拟主机连接 EP0")
        try expect(try lab.usb(.deviceDescriptor).contains("等待"),"主机送出 GET_DESCRIPTOR 请求")
        try lab.advance(milliseconds:30)
        try expect(try lab.usb(.status).contains("120100020000004034127856"),"固件经 EP0 返回 18 字节设备描述符")
        _=try lab.usb(.configurationDescriptor);try lab.advance(milliseconds:30)
        _=try lab.usb(.status);try lab.advance(milliseconds:30)
        try expect(try lab.usb(.status).contains("090220000101008032"),"固件经 EP0 返回含双向端点的配置描述符")
        _=try lab.usb(.address);try lab.advance(milliseconds:30)
        _=try lab.usb(.configuration);try lab.advance(milliseconds:30)
        _=try lab.usb(.write(1,Data([65,66])));try lab.advance(milliseconds:30)
        _=try lab.usb(.read(1));try lab.advance(milliseconds:30)
        try expect(try lab.usb(.status)=="HEX_4142","USB 双向 EP1 回显 41 42")
        let regs=try lab.debugRegisters()
        try expect(regs["PC"] != nil && regs["SP"]==0x20020000,"内核调试 PC/SP/LR/R0–R3")
    }
    options.cardSPI=true
    options.eepromAddress=0x53
    options.eepromDelay=true
    do{
        let lab=try LabSession(install:install,firmware:firmware,options:options)
        try expect(try lab.inspectMedia(.eeprom,offset:16,count:1)==Data([0x5a]) && lab.inspectMedia(.nor,offset:48,count:1)==Data([0xa5]),"重开会话保留 EEPROM 与 NOR 内容")
        try expect(try lab.rtcStatus().contains("40703200"),"备用电池在重新上电后保留 BKP0R")
        try expect(try lab.inspectMedia(.card,offset:510,count:2)==Data([0x55,0xaa]),"同一 TF 镜像以 GPIO SPI 模式挂载")
    }
    try checkBootModes(install:install,firmware:firmware,folder:media)
}

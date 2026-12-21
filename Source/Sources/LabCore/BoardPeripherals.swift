import Foundation

public enum BoardBoot: String, CaseIterable, Sendable, Codable, Identifiable {
    case flash = "Flash", sram = "SRAM", rom = "系统 ROM"
    public var id: Self { self }
    public var straps: String { self == .flash ? "BOOT0 = 0" : self == .sram ? "BOOT0 = 1 · BOOT1 = 1" : "BOOT0 = 1 · BOOT1 = 0" }
}
public struct BoardOptions: Sendable {
    public var boot: BoardBoot = .flash
    public var rom: URL?
    public var storage: URL?
    public var inserted = true
    public var cardSPI = false
    public var sdCapacity: MicroSDCapacity = .mb32
    public var sdReadOnly = false
    public var battery = true
    public var eepromAddress = 0x50
    public var eepromDelay = false
    public var eepromWPHigh = false
    public var norWPLow = false
    public var norModel: NORFlashModel = .w25q64
    public var i2cAddress: Int?
    public var lessonClock:LessonClock = .course
    public var dynamicClockTree = false
    public var lessons: [LessonAttachment] = []
    public var rs485: [RS485Attachment] = []
    public var modbusSlaves: [ModbusSlaveAttachment] = []
    public var usbRS485Masters: [USBRS485Attachment] = []
    public var canTransceivers: [CANAttachment] = []
    public var usbCANAdapters: [USBCANAttachment] = []
    public var virtualCANNodes: [VirtualCANNodeAttachment] = []
    public var canTimedArbitration = false
    public var canArbitrationWindowUS = 20
    public var canReverseControllerOrder = false
    public var tmp102Sensors: [TMP102Attachment] = []
    public var ina180Sensors: [INA180Attachment] = []
    public var ina219Sensors: [INA219Attachment] = []
    public var adxl345Sensors: [ADXL345Attachment] = []
    public var mpu6050Sensors: [MPU6050Attachment] = []
    public var voltageDividers: [VoltageDividerAttachment] = []
    public var tb6612Drivers: [TB6612Attachment] = []
    public var dcMotors: [DCMotorAttachment] = []
    public var motorEncoders: [MotorEncoderAttachment] = []
    public var dcPowerSupplies: [DCPowerSupplyAttachment] = []
    public var motorBenches: [MotorBenchAttachment] = []
    public var externalSRAMs: [ExternalSRAMAttachment] = []
    public var usbFlashDrives: [USBFlashDriveAttachment] = []
    public var powerCutControllers: [PowerCutAttachment] = []
    public var w5500Modules: [W5500Attachment] = []
    public var ethernetPHYs: [EthernetPHYAttachment] = []
    public var virtualSwitches: [VirtualSwitchAttachment] = []
    public var networkAssistants: [NetworkAssistantAttachment] = []
    public var mqttLabs: [MQTTAttachment] = []
    public var modbusTCPServers: [ModbusTCPAttachment] = []
    public var i2sControllers: [I2SAttachment] = []
    public var inmp441Mics: [INMP441Attachment] = []
    public var wm8978Codecs: [WM8978Attachment] = []
    public var spectrumAnalyzers: [SpectrumAnalyzerAttachment] = []
    public var spiModule = false
    public init() {}
    public static func makeCard(_ url: URL, capacity: MicroSDCapacity = .mb32) throws {
        try FatFsImageBuilder.createImage(at: url, capacity: capacity)
    }
    func prepare(in session: URL) throws {
        guard (0x50...0x57).contains(eepromAddress) else { throw LabFailure("AT24C02 地址应为 0x50–0x57。") }
        let platform = session.appendingPathComponent("STM32F407_XYD_V32.repl")
        if eepromAddress != 0x50 || eepromDelay || eepromWPHigh || norWPLow || norModel != .w25q64 {
            let source = try String(contentsOf: platform, encoding: .utf8)
            let entry = "eeprom: Lab.XYDEeprom @ i2c1 0x50"
            guard source.contains(entry) else { throw LabFailure("缺少 EEPROM 接口。") }
            let config = "eeprom: Lab.XYDEeprom @ i2c1 \(eepromAddress)\n    DeviceAddress: \(eepromAddress)\n    WriteDelay: \(eepromDelay)"
            let nor = "nor: Lab.XYDNor @ spi1"
            guard source.contains(nor) else { throw LabFailure("缺少 NOR 接口。") }
            let norConfig = """
            nor: Lab.XYDNor @ spi1
                capacityBytes: \(norModel.capacityBytes)
                jedecCapacityId: \(norModel.jedecCapacityID)
                deviceId: \(norModel.deviceID)
                WPLow: \(norWPLow)
            """
            let configured = source.replacingOccurrences(of: entry, with: config + "\n    WPHigh: \(eepromWPHigh)")
                .replacingOccurrences(of: nor, with: norConfig)
            try configured.write(to: platform, atomically: true, encoding: .utf8)
        }
        let fm=FileManager.default, media=storage ?? session
        try fm.createDirectory(at: media, withIntermediateDirectories: true)
        for (name,count) in [("eeprom.bin",256),(norModel.imageFilename,norModel.capacityBytes),(sdCapacity.imageFilename,0)] where count != 0 || inserted {
            let file=media.appendingPathComponent(name)
            if !fm.fileExists(atPath:file.path) {
                if count == 0 { try Self.makeCard(file, capacity: sdCapacity) }
                else { try Data(repeating:255,count:count).write(to:file,options:.atomic) }
            }
            let rawSize = try file.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
            let size = UInt64(max(0, rawSize))
            guard count==0 ? (size>=MicroSDCapacity.minCustomImageBytes && size<=MicroSDCapacity.maxCustomImageBytes && size%512==0) : rawSize==count else { throw LabFailure("介质 \(name) 的大小不符合要求。") }
            if storage != nil { try fm.createSymbolicLink(at:session.appendingPathComponent(name),withDestinationURL:file) }
        }
        for drive in usbFlashDrives {
            let cfg = try drive.config.checked()
            let name = cfg.capacity.imageFilename
            let file = media.appendingPathComponent(name)
            if !fm.fileExists(atPath: file.path) {
                try FatFsImageBuilder.createImage(at: file, capacity: cfg.capacity.microSDCapacity, volumeLabel: cfg.volumeLabel)
            }
            if storage != nil {
                let link = session.appendingPathComponent(name)
                if !fm.fileExists(atPath: link.path) {
                    try fm.createSymbolicLink(at: link, withDestinationURL: file)
                }
            }
        }
        if boot == .rom {
            guard let rom else { throw LabFailure("系统 ROM 启动需要导入本型号的启动 ROM 镜像。") }
            let data=try Data(contentsOf:rom)
            guard (8...0xc000).contains(data.count) else { throw LabFailure("系统 ROM 镜像大小错误。") }
            func word(_ off:Int)->UInt32 { (0..<4).reduce(UInt32(0)){$0 | UInt32(data[off+$1]) << ($1*8)} }
            let sp=word(0), pc=word(4)
            guard sp>Board.sram.lowerBound, sp<=Board.sram.upperBound, sp%4==0, pc&1==1,
                (0x1fff0000..<(0x1fff0000+UInt32(data.count))).contains(pc & ~UInt32(1)) else { throw LabFailure("系统 ROM 的启动向量无效。") }
            try data.write(to:session.appendingPathComponent("boot.bin"),options:.atomic)
        }
    }
}

public enum MediaChip: String, CaseIterable, Identifiable {
    case eeprom="AT24C02", nor="W25Q64", card="TF 卡"
    public var id: Self {self}
    var peripheral: String { self == .eeprom ? "sysbus.i2c1.eeprom" : "sysbus.spi1.nor" }
}
public enum USBAction {
    case attach, deviceDescriptor, configurationDescriptor, address, configuration, read(Int), write(Int,Data), status
}
public extension LabSession {
    func inspectMedia(_ chip: MediaChip, offset: Int, count: Int = 32) throws -> Data {
        guard offset>=0,(1...256).contains(count) else {throw LabFailure("地址或读取长度无效。")}
        if chip == .card {
            guard settings.inserted else {throw LabFailure("TF 卡未插入。")}
            let f=try FileHandle(forReadingFrom:directory.appendingPathComponent(settings.sdCapacity.imageFilename));defer{try? f.close()}
            try f.seek(toOffset:UInt64(offset));let data=try f.read(upToCount:count) ?? Data()
            guard data.count==count else { throw LabFailure("地址超过 TF 卡容量。") };return data
        }
        let limit=chip == .eeprom ? 256 : settings.norModel.capacityBytes
        let label=chip == .nor ? settings.norModel.title : chip.rawValue
        guard offset<=limit-count else {throw LabFailure("地址超过 \(label) 容量。")}
        let result=try tagged("\(chip.peripheral) Inspect \(offset) \(count)", "HEX_")
        return try LineEnding.none.decodeHex(result,maximum:count)
    }
    func norChipInfo() throws -> NORChipInfo {
        let raw = try tagged("sysbus.spi1.nor ChipInfo", "NORINFO_")
        return try NORChipInfo.parse(raw)
    }
    func sdioSnapshot() throws -> SDIOSnapshot {
        let raw = try tagged("sysbus.sdio Snapshot", "SDIO_")
        return try SDIOSnapshot.parse(raw)
    }
    func sdioClearStats() throws {
        try command("sysbus.sdio ClearStats")
    }
    func sdioSetReadOnly(_ enabled: Bool) throws {
        try command("sysbus.sdio SetReadOnly \(enabled ? "true" : "false")")
    }
    func sdioSetInjectDataTimeout(_ enabled: Bool) throws {
        try command("sysbus.sdio SetInjectDataTimeout \(enabled ? "true" : "false")")
    }
    func sdioDetachCard() throws {
        try command("sysbus.sdio DetachCard")
    }
    var sdioImageURL: URL {
        directory.appendingPathComponent(settings.sdCapacity.imageFilename).resolvingSymlinksInPath()
    }
    func inspectFatFs() throws -> FatFsReport {
        guard settings.inserted else { throw LabFailure("microSD 卡未插入。") }
        let url = directory.appendingPathComponent(settings.sdCapacity.imageFilename).resolvingSymlinksInPath()
        return try FatFsValidator.inspect(url: url)
    }
    func panel(previous: Int) throws -> (Int, Data?) {
        let value=try tagged("sysbus.lcd Capture \(previous)","FRAME_")
        guard let rev=Int(value) else {throw LabFailure("屏幕帧序号错误。")}
        return (rev,rev==previous ? nil : try Data(contentsOf:directory.appendingPathComponent("panel.rgb")))
    }
    func touch(x:Int,y:Int,down:Bool) throws {
        try command("sysbus.lcd Touch \(max(0,min(4095,x))) \(max(0,min(4095,y))) \(down ? "true":"false")")
    }
    func usb(_ action:USBAction)throws->String {
        let base="sysbus.usbBench "
        switch action {
        case .attach:try command(base+"Attach")
        case .deviceDescriptor:try command(base+"Descriptor 1 0 18")
        case .configurationDescriptor:try command(base+"Descriptor 2 0 9")
        case .address:try command(base+"Address 1")
        case .configuration:try command(base+"Configuration 1")
        case .read(let ep):
            guard (1...15).contains(ep) else {throw LabFailure("端点范围为 1–15。")};try command(base+"ReadEndpoint \(ep)")
        case .write(let ep,let bytes):
            guard (1...15).contains(ep),bytes.count<=64 else {throw LabFailure("FS 实验端点每次最多 64 字节。")}
            try command(base+"WriteEndpoint \(ep) \"\(bytes.map{String(format:"%02X",$0)}.joined())\"")
        case .status:break
        }
        return try tagged(base+"Status","USB_")
    }
    func busRegister(spi:Bool, address:Int, write:UInt8?)throws->UInt8 {
        guard (spi ? settings.spiModule : settings.i2cAddress != nil), (0..<(spi ? 128:256)).contains(address) else {throw LabFailure("未接入寄存器模块或地址超界。")}
        let dev=spi ? "sysbus.spi2.expSPI" : "sysbus.i2c2.expI2C"
        if let write { try command("\(dev) SetRegister \(address) \(write)") }
        let dump=try command("\(dev) GetRegister \(address)")
        for line in dump.split(whereSeparator:\.isNewline){
            let v=line.trimmingCharacters(in:.whitespaces)
            if v.hasPrefix("0x"),let n=UInt8(v.dropFirst(2),radix:16){return n}
            if let n=UInt8(v){return n}
        }
        throw LabFailure("无法读取模块寄存器。")
    }
    func debugRegisters()throws->[String:UInt32]{
        var result=[String:UInt32]()
        for (name,index) in [("PC",15),("SP",13),("LR",14),("R0",0),("R1",1),("R2",2),("R3",3)] {result[name]=try valuesFor("sysbus.cpu GetRegister \(index)",count:1)[0]}
        return result
    }
    func pins(_ pins:[Pin])throws->[String:Bool]{
        let groups=Dictionary(grouping:pins,by:\.gpioBase)
        var levels=[String:Bool]()
        for (base,group) in groups {
            let words=try readWords([base,base+16,base+20])
            for p in group {
                let value=((words[0]>>(2*p.number))&3)==1 ? words[2]:words[1]
                levels[p.description]=(value & (1<<p.number)) != 0
            }
        }
        return levels
    }
    internal func tagged(_ cmd:String,_ prefix:String)throws->String{
        let output=try command(cmd)
        guard let line=output.components(separatedBy:.newlines).first(where:{$0.hasPrefix(prefix)}) else {throw LabFailure("外设没有返回预期的数据。")}
        return String(line.dropFirst(prefix.count))
    }
    internal func mountDevices()throws{
        try mountLessons()
        try mountRS485()
        try mountCAN()
        try mountSensors()
        try mountMotors()
        try mountExternalSRAM()
        try mountUSBFlashDrives()
        try mountPowerCutControllers()
        try mountW5500()
        try mountEthernetPHYs()
        try mountVirtualSwitches()
        try mountNetworkAssistants()
        try mountMQTTLabs()
        try mountModbusTCPServers()
        try mountI2SControllers()
        try mountINMP441Mics()
        try mountWM8978Codecs()
        try mountSpectrumAnalyzers()
        try Data().write(to:directory.appendingPathComponent("panel.rgb"))
        try command("sysbus.lcd SetFrameFile @panel.rgb")
        try command("sysbus.i2c1.eeprom UseFile @eeprom.bin")
        try command("sysbus.spi1.nor UseFile @\(settings.norModel.imageFilename)")
        if settings.inserted {
            let imgName = settings.sdCapacity.imageFilename
            let size=try directory.appendingPathComponent(imgName).resolvingSymlinksInPath().resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
            if settings.cardSPI {
                let config = """
                sdSPI: Lab.XYDSdSpi @ sysbus
                    Miso -> gpioPortC@8
                gpioPortC:
                    11 -> sdSPI@0
                    12 -> sdSPI@2
                gpioPortD:
                    2 -> sdSPI@1
                """
                try config.write(to:directory.appendingPathComponent("sd-spi.repl"),atomically:true,encoding:.utf8)
                try command("machine LoadPlatformDescription @sd-spi.repl")
                try command("sysbus.sdSPI UseFile @\(imgName) \(size)")
            } else {
                let highCap = settings.sdCapacity.isHighCapacity || UInt64(max(0, size)) > 2_147_483_648
                try command("sysbus.sdio UseFile @\(imgName) \(size) \(highCap ? "true" : "false")")
                if settings.sdReadOnly {
                    try command("sysbus.sdio SetReadOnly true")
                }
            }
        }
        if let addr=settings.i2cAddress {
            guard (8...119).contains(addr) else {throw LabFailure("I²C 从机地址超界。")}
            try command("machine LoadPlatformDescriptionFromString \"expI2C: Lab.XYDI2CRegisters @ i2c2 \(addr)\"")
        }
        if settings.spiModule {
            try "expSPI: Lab.XYDSpiRegisters @ spi2\ngpioPortB:\n    12 -> expSPI@0\n".write(to:directory.appendingPathComponent("spi-module.repl"),atomically:true,encoding:.utf8)
            try command("machine LoadPlatformDescription @spi-module.repl")
        }
    }
    internal func mountRS485() throws {
        guard !settings.rs485.isEmpty else { return }
        var definitions = [String](), wires = [String: [String]]()
        for mod in settings.rs485 {
            let cfg = try mod.config.checked()
            let uartName = cfg.uart == 1 ? "usart1" : "usart2"
            definitions += [
                "\(mod.device): Lab.XYDRS485Transceiver @ sysbus",
                "    uart: \(uartName)",
                "    trace: trace",
                "    port: \(cfg.uart)",
                "    sharedRe: \(cfg.sharedRe ? "true" : "false")",
                "    turnaroundUS: \(cfg.turnaroundUS)",
                "    chip: \"\(cfg.chip.rawValue)\""
            ]
            if let de = Pin(cfg.dePin) {
                wires["gpioPort" + de.port, default: []].append("    \(de.number) -> \(mod.device)@0")
            }
            if !cfg.sharedRe, let re = Pin(cfg.rePin) {
                wires["gpioPort" + re.port, default: []].append("    \(re.number) -> \(mod.device)@1")
            }
        }
        var portDevices = [Int: String]()
        for mod in settings.rs485 { portDevices[mod.config.uart] = mod.device }
        for slave in settings.modbusSlaves {
            let cfg = try slave.config.checked()
            guard let busDevice = portDevices[cfg.uart] else {
                throw LabFailure("USART\(cfg.uart) 未挂载 RS485 收发器，无法接入 Modbus 从站。")
            }
            definitions += [
                "\(slave.device): Lab.XYDModbusSlave @ sysbus",
                "    bus: \(busDevice)",
                "    slaveAddress: \(cfg.slaveAddress)",
                "    temperatureDeciC: \(cfg.temperatureDeciC)",
                "    humidityDeciRH: \(cfg.humidityDeciRH)",
                "    responseDelayUS: \(cfg.responseDelayUS)"
            ]
        }
        for master in settings.usbRS485Masters {
            let cfg = try master.config.checked()
            guard let busDevice = portDevices[cfg.uart] else {
                throw LabFailure("USART\(cfg.uart) 未挂载 RS485 收发器，无法接入 USB-RS485 虚拟主站。")
            }
            definitions += [
                "\(master.device): Lab.XYDUSBRS485Master @ sysbus",
                "    bus: \(busDevice)",
                "    responseTimeoutUS: \(cfg.responseTimeoutUS)"
            ]
        }
        for port in wires.keys.sorted() { definitions += ["\(port):"] + wires[port]! }
        try definitions.joined(separator: "\n").write(to: directory.appendingPathComponent("rs485.repl"), atomically: true, encoding: .utf8)
        try command("machine LoadPlatformDescription @rs485.repl")
        for slave in settings.modbusSlaves {
            for (reg, value) in slave.config.registers.sorted(by: { $0.key < $1.key }) {
                try command("sysbus.\(slave.device) SetRegister \(reg) \(value)")
            }
        }
        for master in settings.usbRS485Masters {
            let cfg = master.config
            if cfg.faultMode != .none {
                try command("sysbus.\(master.device) SetFault \"\(cfg.faultMode.rawValue)\" \(cfg.faultOneShot ? "true" : "false") \(cfg.faultDelayUS) \(cfg.faultNoiseByte)")
            }
        }
    }
    func usbRS485Snapshot(_ id: UUID) throws -> USBRS485Snapshot {
        guard let mod = settings.usbRS485Masters.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 USB-RS485 虚拟主站。")
        }
        let raw = try tagged("sysbus.\(mod.device) Snapshot", "USBRS485_")
        return try USBRS485Snapshot.parse(raw)
    }
    func usbRS485Send(_ id: UUID, data: Data) throws {
        guard let mod = settings.usbRS485Masters.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 USB-RS485 虚拟主站。")
        }
        guard !data.isEmpty, data.count <= 256 else {
            throw LabFailure("USB-RS485 单帧发送长度须在 1–256 字节之间。")
        }
        let hexText = data.map { String(format: "%02X", $0) }.joined()
        try command("sysbus.\(mod.device) SendFrame \"\(hexText)\"")
    }
    func usbRS485SetFault(_ id: UUID, mode: RS485FaultMode, oneShot: Bool, delayUS: Int = 5000, noiseByte: Int = 0xFF) throws {
        guard let mod = settings.usbRS485Masters.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 USB-RS485 虚拟主站。")
        }
        guard (100...500000).contains(delayUS) else { throw LabFailure("异常延迟须在 100–500,000 µs 之间。") }
        guard (0...255).contains(noiseByte) else { throw LabFailure("噪声字节须在 0x00–0xFF 之间。") }
        try command("sysbus.\(mod.device) SetFault \"\(mode.rawValue)\" \(oneShot ? "true" : "false") \(delayUS) \(noiseByte)")
    }
    func usbRS485InjectNoise(_ id: UUID, data: Data) throws {
        guard let mod = settings.usbRS485Masters.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 USB-RS485 虚拟主站。")
        }
        guard !data.isEmpty, data.count <= 64 else { throw LabFailure("噪声注入长度须在 1–64 字节之间。") }
        let hexText = data.map { String(format: "%02X", $0) }.joined()
        try command("sysbus.\(mod.device) InjectNoise \"\(hexText)\"")
    }
    func usbRS485Reset(_ id: UUID) throws {
        guard let mod = settings.usbRS485Masters.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 USB-RS485 虚拟主站。")
        }
        try command("sysbus.\(mod.device) Reset")
    }
    internal func mountCAN() throws {
        guard !settings.canTransceivers.isEmpty || !settings.usbCANAdapters.isEmpty || !settings.virtualCANNodes.isEmpty else { return }
        var definitions = [String]()
        var busDeclared = Set<String>()
        let sorted = settings.canTransceivers.sorted { $0.config.controller < $1.config.controller }
        let hasCan1 = sorted.contains { $0.config.controller == 1 }
        for mod in sorted {
            let cfg = try mod.config.checked()
            if busDeclared.insert(mod.busDevice).inserted {
                definitions += [
                    "\(mod.busDevice): Lab.XYDCANBus @ sysbus",
                    "    busName: \"\(cfg.busName)\""
                ]
            }
            let base = cfg.controller == 1 ? "0x40006400" : "0x40006800"
            let irqs = cfg.controller == 1 ? (19, 20, 21, 22) : (63, 64, 65, 66)
            definitions += [
                "\(mod.controllerDevice): Lab.XYDBxCAN @ sysbus \(base)",
                "    bus: \(mod.busDevice)",
                "    controllerIndex: \(cfg.controller)",
                "    chip: \"\(cfg.chip.rawValue)\"",
                "    transceiverMode: \"\(cfg.mode.rawValue)\""
            ]
            if cfg.controller == 2 && hasCan1 {
                definitions.append("    masterController: can1")
            }
            definitions += [
                "    TxIRQ -> nvic@\(irqs.0)",
                "    Rx0IRQ -> nvic@\(irqs.1)",
                "    Rx1IRQ -> nvic@\(irqs.2)",
                "    SceIRQ -> nvic@\(irqs.3)"
            ]
        }
        for adapter in settings.usbCANAdapters {
            let cfg = try adapter.config.checked()
            guard busDeclared.contains(adapter.busDevice) else {
                throw LabFailure("虚拟 CAN 总线「\(cfg.busName)」未挂载 CAN 收发器，无法接入 USB-CAN 分析仪。")
            }
            definitions += [
                "\(adapter.device): Lab.XYDUSBCAN @ sysbus",
                "    bus: \(adapter.busDevice)",
                "    bitrateKbps: \(cfg.bitrateKbps)",
                "    listenOnly: \(cfg.listenOnly ? "true" : "false")"
            ]
        }
        for node in settings.virtualCANNodes {
            let cfg = try node.config.checked()
            guard busDeclared.contains(node.busDevice) else {
                throw LabFailure("虚拟 CAN 总线「\(cfg.busName)」未挂载 CAN 收发器，无法接入虚拟 CAN 节点。")
            }
            let txHex = cfg.payloadHex.replacingOccurrences(of: " ", with: "")
            let rxHex = cfg.responseHex.replacingOccurrences(of: " ", with: "")
            definitions += [
                "\(node.device): Lab.XYDVirtualCANNode @ sysbus",
                "    bus: \(node.busDevice)",
                "    nodeName: \"\(cfg.nodeName)\"",
                "    txId: \(cfg.txId)",
                "    extended: \(cfg.extended ? "true" : "false")",
                "    periodMS: \(cfg.periodMS)",
                "    payloadHex: \"\(txHex.isEmpty ? "-" : txHex)\"",
                "    autoRespond: \(cfg.autoRespond ? "true" : "false")",
                "    respondToId: \(cfg.respondToId)",
                "    responseId: \(cfg.responseId)",
                "    responseHex: \"\(rxHex.isEmpty ? "-" : rxHex)\""
            ]
        }
        try definitions.joined(separator: "\n").write(to: directory.appendingPathComponent("can.repl"), atomically: true, encoding: .utf8)
        try command("machine LoadPlatformDescription @can.repl")
        if settings.canTimedArbitration || settings.canReverseControllerOrder {
            for busDev in busDeclared.sorted() {
                if settings.canTimedArbitration {
                    try command("sysbus.\(busDev) SetTimedArbitration true \(max(1, min(5000, settings.canArbitrationWindowUS)))")
                }
                if settings.canReverseControllerOrder {
                    try command("sysbus.\(busDev) ReverseControllerOrder")
                }
            }
        }
        for adapter in settings.usbCANAdapters {
            let cfg = try adapter.config.checked()
            if cfg.filterEnabled || !cfg.filters.isEmpty {
                try usbCANApplyFilters(adapter.id, enabled: cfg.filterEnabled, rules: cfg.filters)
            }
        }
    }
    func usbCANSnapshot(_ id: UUID) throws -> USBCANSnapshot {
        guard let adapter = settings.usbCANAdapters.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 USB-CAN 分析仪。")
        }
        let raw = try tagged("sysbus.\(adapter.device) Snapshot", "USBCAN_")
        return try USBCANSnapshot.parse(raw)
    }
    func usbCANSend(_ id: UUID, identifier: UInt32, extended: Bool, remote: Bool = false, data: Data) throws {
        try usbCANSendBurst(id, identifier: identifier, extended: extended, remote: remote, data: data, count: 1, idStep: 0)
    }
    func usbCANSendBurst(_ id: UUID, identifier: UInt32, extended: Bool, remote: Bool = false, data: Data, count: Int, idStep: UInt32 = 0) throws {
        guard let adapter = settings.usbCANAdapters.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 USB-CAN 分析仪。")
        }
        guard data.count <= 8 else { throw LabFailure("经典 CAN 2.0 报文数据长度最多 8 字节。") }
        guard (1...16).contains(count) else { throw LabFailure("单次批量发送帧数须在 1–16 之间。") }
        let maskedId = extended ? (identifier & 0x1FFFFFFF) : (identifier & 0x7FF)
        let hexText = data.isEmpty ? "-" : data.map { String(format: "%02X", $0) }.joined()
        try command("sysbus.\(adapter.device) SendBurst \(maskedId) \(extended ? "true" : "false") \(remote ? "true" : "false") \"\(hexText)\" \(count) \(idStep)")
    }
    func usbCANSetListenOnly(_ id: UUID, listenOnly: Bool) throws {
        guard let adapter = settings.usbCANAdapters.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 USB-CAN 分析仪。")
        }
        try command("sysbus.\(adapter.device) SetListenOnly \(listenOnly ? "true" : "false")")
    }
    func usbCANApplyFilters(_ id: UUID, enabled: Bool, rules: [USBCANFilterRule]) throws {
        guard let adapter = settings.usbCANAdapters.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 USB-CAN 分析仪。")
        }
        guard rules.count <= 8 else { throw LabFailure("USB-CAN 最多支持配置 8 条验收过滤规则。") }
        let checked = try rules.map { try $0.checked() }
        try command("sysbus.\(adapter.device) ClearFilters")
        for (idx, rule) in checked.enumerated() {
            try command("sysbus.\(adapter.device) SetFilterRule \(idx) \(rule.enabled ? "true" : "false") \(rule.filterId) \(rule.mask) \(rule.idType.rawInt)")
        }
        try command("sysbus.\(adapter.device) SetFilterEnabled \(enabled ? "true" : "false")")
    }
    func usbCANReset(_ id: UUID) throws {
        guard let adapter = settings.usbCANAdapters.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 USB-CAN 分析仪。")
        }
        try command("sysbus.\(adapter.device) Reset")
    }
    func virtualCANNodeSnapshot(_ id: UUID) throws -> VirtualCANNodeSnapshot {
        guard let node = settings.virtualCANNodes.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的虚拟 CAN 节点。")
        }
        let raw = try tagged("sysbus.\(node.device) Snapshot", "CANNODE_")
        return try VirtualCANNodeSnapshot.parse(raw)
    }
    func virtualCANNodeSend(_ id: UUID, identifier: UInt32, extended: Bool, remote: Bool = false, data: Data) throws {
        guard let node = settings.virtualCANNodes.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的虚拟 CAN 节点。")
        }
        guard data.count <= 8 else { throw LabFailure("经典 CAN 2.0 报文数据长度最多 8 字节。") }
        let maskedId = extended ? (identifier & 0x1FFFFFFF) : (identifier & 0x7FF)
        let hexText = data.isEmpty ? "-" : data.map { String(format: "%02X", $0) }.joined()
        try command("sysbus.\(node.device) SendNow \(maskedId) \(extended ? "true" : "false") \(remote ? "true" : "false") \"\(hexText)\"")
    }
    func virtualCANNodeContend(_ id: UUID, peerId: UInt32, peerData: Data) throws {
        guard let node = settings.virtualCANNodes.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的虚拟 CAN 节点。")
        }
        guard peerData.count <= 8 else { throw LabFailure("竞争对端报文数据长度最多 8 字节。") }
        let hexText = peerData.isEmpty ? "-" : peerData.map { String(format: "%02X", $0) }.joined()
        try command("sysbus.\(node.device) TriggerContention \(peerId & 0x1FFFFFFF) \"\(hexText)\"")
    }
    func virtualCANNodeInjectError(_ id: UUID, errorType: CANErrorType, repeatCount: Int = 1) throws {
        guard let node = settings.virtualCANNodes.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的虚拟 CAN 节点。")
        }
        guard errorType != .none else { throw LabFailure("请选择要注入的 CAN 总线错误类型。") }
        guard (1...40).contains(repeatCount) else { throw LabFailure("单次错误注入次数须在 1–40 之间。") }
        try command("sysbus.\(node.device) InjectError \"\(errorType.rawValue)\" \(repeatCount)")
    }
    func virtualCANNodeRecoverBusOff(_ id: UUID) throws {
        guard let node = settings.virtualCANNodes.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的虚拟 CAN 节点。")
        }
        try command("sysbus.\(node.device) RecoverBusOff")
    }
    func virtualCANNodeSetOnline(_ id: UUID, online: Bool) throws {
        guard let node = settings.virtualCANNodes.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的虚拟 CAN 节点。")
        }
        try command("sysbus.\(node.device) SetOnline \(online ? "true" : "false")")
    }
    func virtualCANNodeReset(_ id: UUID) throws {
        guard let node = settings.virtualCANNodes.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的虚拟 CAN 节点。")
        }
        try command("sysbus.\(node.device) Reset")
    }
    internal func mountSensors() throws {
        guard !settings.tmp102Sensors.isEmpty || !settings.ina180Sensors.isEmpty || !settings.ina219Sensors.isEmpty || !settings.adxl345Sensors.isEmpty || !settings.mpu6050Sensors.isEmpty || !settings.voltageDividers.isEmpty else { return }
        var definitions = [String]()
        let devices = settings.tmp102Sensors.map(\.device) + settings.ina219Sensors.map(\.device)
            + settings.adxl345Sensors.map(\.device) + settings.mpu6050Sensors.map(\.device)
        if !devices.isEmpty {
            definitions += ["sensorTransactions: Lab.XYDSensorTransactions @ sysbus", "    controller: i2c2"]
        }
        for sensor in settings.tmp102Sensors {
            let cfg = try sensor.config.checked()
            definitions += [
                "\(sensor.device): Lab.XYDTMP102 @ i2c2 \(cfg.address)",
                "    temperatureDeciC: \(cfg.temperatureDeciC)",
                "    lowThresholdDeciC: \(cfg.lowThresholdDeciC)",
                "    highThresholdDeciC: \(cfg.highThresholdDeciC)",
                "    extendedMode: \(cfg.extendedMode ? "true" : "false")",
                "    alertActiveHigh: \(cfg.alertActiveHigh ? "true" : "false")"
            ]
            if let alertPin = Pin(cfg.alertPin) {
                definitions.append("    Alert -> gpioPort\(alertPin.port)@\(alertPin.number)")
            }
        }
        for sensor in settings.ina180Sensors {
            let cfg = try sensor.config.checked()
            guard let pin = Pin(cfg.outputPin), let channel = LessonConfiguration.adc1Channel(for: pin) else {
                throw LabFailure("INA180 的 OUT 引脚无法映射到 ADC1。")
            }
            let tracePin = Int((pin.gpioBase - 0x40020000) / 0x400) * 16 + pin.number
            definitions += [
                "\(sensor.device): Lab.XYDINA180 @ sysbus",
                "    adc: adc1",
                "    trace: trace",
                "    channel: \(channel)",
                "    tracePin: \(tracePin)",
                "    gain: \(cfg.gain.rawValue)",
                "    shuntMilliOhm: \(cfg.shuntMilliOhm)",
                "    currentMA: \(cfg.currentMA)",
                "    vrefMV: \(cfg.vrefMV)"
            ]
        }
        for sensor in settings.ina219Sensors {
            let cfg = try sensor.config.checked()
            definitions += [
                "\(sensor.device): Lab.XYDINA219 @ i2c2 \(cfg.address)",
                "    busVoltageMV: \(cfg.busVoltageMV)",
                "    currentMA: \(cfg.currentMA)",
                "    shuntMilliOhm: \(cfg.shuntMilliOhm)",
                "    calibration: \(cfg.calibration)"
            ]
        }
        for sensor in settings.adxl345Sensors {
            let cfg = try sensor.config.checked()
            definitions += [
                "\(sensor.device): Lab.XYDADXL345 @ i2c2 \(cfg.address)",
                "    rangeG: \(cfg.range.rawValue)",
                "    fullResolution: \(cfg.fullResolution ? "true" : "false")",
                "    fifoMode: \(cfg.fifoMode.rawValue)",
                "    watermark: \(cfg.watermark)",
                "    axMG: \(cfg.axMG)",
                "    ayMG: \(cfg.ayMG)",
                "    azMG: \(cfg.azMG)",
                "    vibrationAmplitudeMG: \(cfg.vibrationAmplitudeMG)",
                "    vibrationFreqHz: \(cfg.vibrationFreqHz)",
                "    vibrationAxis: \(cfg.vibrationAxis.rawValue)"
            ]
            if let intPin = Pin(cfg.int1Pin) {
                definitions.append("    Int1 -> gpioPort\(intPin.port)@\(intPin.number)")
            }
        }
        for sensor in settings.mpu6050Sensors {
            let cfg = try sensor.config.checked()
            definitions += [
                "\(sensor.device): Lab.XYDMPU6050 @ i2c2 \(cfg.address)",
                "    accelRangeG: \(cfg.accelRange.rawValue)",
                "    gyroRangeDPS: \(cfg.gyroRange.rawValue)",
                "    pitchDeg: \(cfg.pitchDeg)",
                "    rollDeg: \(cfg.rollDeg)",
                "    yawDeg: \(cfg.yawDeg)",
                "    gxDeciDPS: \(cfg.gxDeciDPS)",
                "    gyDeciDPS: \(cfg.gyDeciDPS)",
                "    gzDeciDPS: \(cfg.gzDeciDPS)",
                "    temperatureDeciC: \(cfg.temperatureDeciC)",
                "    motionThresholdMG: \(cfg.motionThresholdMG)"
            ]
            if let intPin = Pin(cfg.intPin) {
                definitions.append("    Int -> gpioPort\(intPin.port)@\(intPin.number)")
            }
        }
        for divider in settings.voltageDividers {
            let cfg = try divider.config.checked()
            guard let pin = Pin(cfg.outputPin), let channel = LessonConfiguration.adc1Channel(for: pin) else {
                throw LabFailure("电压分压模块的 VOUT 引脚无法映射到 ADC1。")
            }
            let tracePin = Int((pin.gpioBase - 0x40020000) / 0x400) * 16 + pin.number
            definitions += [
                "\(divider.device): Lab.XYDVoltageDivider @ sysbus",
                "    adc: adc1",
                "    trace: trace",
                "    channel: \(channel)",
                "    tracePin: \(tracePin)",
                "    r1Ohm: \(cfg.r1Ohm)",
                "    r2Ohm: \(cfg.r2Ohm)",
                "    inputVoltageMV: \(cfg.inputVoltageMV)",
                "    vrefMV: \(cfg.vrefMV)"
            ]
        }
        try definitions.joined(separator: "\n").write(to: directory.appendingPathComponent("sensors.repl"), atomically: true, encoding: .utf8)
        try command("machine LoadPlatformDescription @sensors.repl")
        if !devices.isEmpty {
            for device in devices { try command("sysbus.sensorTransactions Track sysbus.i2c2.\(device)") }
            try command("sysbus.sensorTransactions Attach")
        }
    }
    func tmp102Snapshot(_ id: UUID) throws -> TMP102Snapshot {
        guard let sensor = settings.tmp102Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 TMP102 温度传感器。")
        }
        let raw = try tagged("sysbus.i2c2.\(sensor.device) Snapshot", "TMP102_")
        return try TMP102Snapshot.parse(raw)
    }
    func tmp102SetTemperature(_ id: UUID, deciC: Int) throws {
        guard let sensor = settings.tmp102Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 TMP102 温度传感器。")
        }
        guard (-550...1500).contains(deciC) else {
            throw LabFailure("TMP102 温度须在 -55.0 °C 至 150.0 °C 之间。")
        }
        try command("sysbus.i2c2.\(sensor.device) SetTemperatureDeciC \(deciC)")
    }
    func tmp102SetThresholds(_ id: UUID, lowDeciC: Int, highDeciC: Int) throws {
        guard let sensor = settings.tmp102Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 TMP102 温度传感器。")
        }
        guard (-550...1500).contains(lowDeciC), (-550...1500).contains(highDeciC), lowDeciC < highDeciC else {
            throw LabFailure("TMP102 阈值须满足 -55.0 °C ≤ T_LOW < T_HIGH ≤ 150.0 °C。")
        }
        try command("sysbus.i2c2.\(sensor.device) SetThresholdsDeciC \(lowDeciC) \(highDeciC)")
    }
    func tmp102Reset(_ id: UUID) throws {
        guard let sensor = settings.tmp102Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 TMP102 温度传感器。")
        }
        try command("sysbus.i2c2.\(sensor.device) Reset")
    }
    func ina180Snapshot(_ id: UUID) throws -> INA180Snapshot {
        guard let sensor = settings.ina180Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 INA180 电流检测放大器。")
        }
        let raw = try tagged("sysbus.\(sensor.device) Snapshot", "INA180_")
        return try INA180Snapshot.parse(raw)
    }
    func ina180SetCurrent(_ id: UUID, currentMA: Int) throws {
        guard let sensor = settings.ina180Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 INA180 电流检测放大器。")
        }
        guard (0...50_000).contains(currentMA) else {
            throw LabFailure("负载电流须在 0–50,000 mA 之间。")
        }
        try command("sysbus.\(sensor.device) SetCurrentMA \(currentMA)")
    }
    func ina180SetGain(_ id: UUID, gain: INA180Gain) throws {
        guard let sensor = settings.ina180Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 INA180 电流检测放大器。")
        }
        try command("sysbus.\(sensor.device) SetGain \(gain.rawValue)")
    }
    func ina180SetShunt(_ id: UUID, milliOhm: Int) throws {
        guard let sensor = settings.ina180Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 INA180 电流检测放大器。")
        }
        guard (1...10_000).contains(milliOhm) else {
            throw LabFailure("采样电阻须在 1–10,000 mΩ 之间。")
        }
        try command("sysbus.\(sensor.device) SetShuntMilliOhm \(milliOhm)")
    }
    func ina180Reset(_ id: UUID) throws {
        guard let sensor = settings.ina180Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 INA180 电流检测放大器。")
        }
        try command("sysbus.\(sensor.device) Reset")
    }
    func ina219Snapshot(_ id: UUID) throws -> INA219Snapshot {
        guard let sensor = settings.ina219Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 INA219 功率检测传感器。")
        }
        let raw = try tagged("sysbus.i2c2.\(sensor.device) Snapshot", "INA219_")
        return try INA219Snapshot.parse(raw)
    }
    func ina219SetBusVoltage(_ id: UUID, millivolts: Int) throws {
        guard let sensor = settings.ina219Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 INA219 功率检测传感器。")
        }
        guard (0...32_000).contains(millivolts) else {
            throw LabFailure("总线电压须在 0–32,000 mV 之间。")
        }
        try command("sysbus.i2c2.\(sensor.device) SetBusVoltageMV \(millivolts)")
    }
    func ina219SetCurrent(_ id: UUID, currentMA: Int) throws {
        guard let sensor = settings.ina219Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 INA219 功率检测传感器。")
        }
        guard (-32_000...32_000).contains(currentMA) else {
            throw LabFailure("双向电流须在 -32,000–32,000 mA 之间。")
        }
        try command("sysbus.i2c2.\(sensor.device) SetCurrentMA \(currentMA)")
    }
    func ina219SetShunt(_ id: UUID, milliOhm: Int) throws {
        guard let sensor = settings.ina219Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 INA219 功率检测传感器。")
        }
        guard (1...10_000).contains(milliOhm) else {
            throw LabFailure("采样电阻须在 1–10,000 mΩ 之间。")
        }
        try command("sysbus.i2c2.\(sensor.device) SetShuntMilliOhm \(milliOhm)")
    }
    func ina219SetCalibration(_ id: UUID, calibration: Int) throws {
        guard let sensor = settings.ina219Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 INA219 功率检测传感器。")
        }
        guard (0...0xFFFE).contains(calibration) else {
            throw LabFailure("校准寄存器值须在 0x0000–0xFFFE 之间。")
        }
        try command("sysbus.i2c2.\(sensor.device) SetCalibration \(calibration & 0xFFFE)")
    }
    func ina219Reset(_ id: UUID) throws {
        guard let sensor = settings.ina219Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 INA219 功率检测传感器。")
        }
        try command("sysbus.i2c2.\(sensor.device) Reset")
    }
    func adxl345Snapshot(_ id: UUID) throws -> ADXL345Snapshot {
        guard let sensor = settings.adxl345Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 ADXL345 三轴加速度计。")
        }
        let raw = try tagged("sysbus.i2c2.\(sensor.device) Snapshot", "ADXL345_")
        return try ADXL345Snapshot.parse(raw)
    }
    func adxl345SetAcceleration(_ id: UUID, axMG: Int, ayMG: Int, azMG: Int) throws {
        guard let sensor = settings.adxl345Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 ADXL345 三轴加速度计。")
        }
        guard (-16_000...16_000).contains(axMG), (-16_000...16_000).contains(ayMG), (-16_000...16_000).contains(azMG) else {
            throw LabFailure("ADXL345 三轴加速度须在 -16,000–16,000 mg 之间。")
        }
        try command("sysbus.i2c2.\(sensor.device) SetAccelerationMG \(axMG) \(ayMG) \(azMG)")
    }
    func adxl345SetVibration(_ id: UUID, amplitudeMG: Int, freqHz: Int, axis: ADXL345VibAxis) throws {
        guard let sensor = settings.adxl345Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 ADXL345 三轴加速度计。")
        }
        guard (0...16_000).contains(amplitudeMG), (1...400).contains(freqHz) else {
            throw LabFailure("ADXL345 振动参数超出范围（幅值 0–16,000 mg，频率 1–400 Hz）。")
        }
        try command("sysbus.i2c2.\(sensor.device) SetVibration \(amplitudeMG) \(freqHz) \(axis.rawValue)")
    }
    func adxl345StepSamples(_ id: UUID, count: Int = 16) throws {
        guard let sensor = settings.adxl345Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 ADXL345 三轴加速度计。")
        }
        guard (1...64).contains(count) else {
            throw LabFailure("单次采样步进数须在 1–64 之间。")
        }
        try command("sysbus.i2c2.\(sensor.device) StepSamples \(count)")
    }
    func adxl345Reset(_ id: UUID) throws {
        guard let sensor = settings.adxl345Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 ADXL345 三轴加速度计。")
        }
        try command("sysbus.i2c2.\(sensor.device) Reset")
    }
    func mpu6050Snapshot(_ id: UUID) throws -> MPU6050Snapshot {
        guard let sensor = settings.mpu6050Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 MPU6050 六轴运动传感器。")
        }
        let raw = try tagged("sysbus.i2c2.\(sensor.device) Snapshot", "MPU6050_")
        return try MPU6050Snapshot.parse(raw)
    }
    func mpu6050SetAttitude(_ id: UUID, pitchDeg: Int, rollDeg: Int, yawDeg: Int) throws {
        guard let sensor = settings.mpu6050Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 MPU6050 六轴运动传感器。")
        }
        guard (-90...90).contains(pitchDeg), (-180...180).contains(rollDeg), (-180...180).contains(yawDeg) else {
            throw LabFailure("MPU6050 姿态角超出范围（Pitch ±90°，Roll/Yaw ±180°）。")
        }
        try command("sysbus.i2c2.\(sensor.device) SetAttitudeDeg \(pitchDeg) \(rollDeg) \(yawDeg)")
    }
    func mpu6050SetGyro(_ id: UUID, gxDeciDPS: Int, gyDeciDPS: Int, gzDeciDPS: Int) throws {
        guard let sensor = settings.mpu6050Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 MPU6050 六轴运动传感器。")
        }
        guard (-20_000...20_000).contains(gxDeciDPS), (-20_000...20_000).contains(gyDeciDPS), (-20_000...20_000).contains(gzDeciDPS) else {
            throw LabFailure("MPU6050 陀螺仪角速度须在 ±2000.0 °/s 之间。")
        }
        try command("sysbus.i2c2.\(sensor.device) SetGyroDeciDPS \(gxDeciDPS) \(gyDeciDPS) \(gzDeciDPS)")
    }
    func mpu6050SetTemperature(_ id: UUID, deciC: Int) throws {
        guard let sensor = settings.mpu6050Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 MPU6050 六轴运动传感器。")
        }
        guard (-400...850).contains(deciC) else {
            throw LabFailure("MPU6050 芯片温度须在 -40.0 °C 至 85.0 °C 之间。")
        }
        try command("sysbus.i2c2.\(sensor.device) SetTemperatureDeciC \(deciC)")
    }
    func mpu6050TriggerShock(_ id: UUID, impulseMG: Int = 1500) throws {
        guard let sensor = settings.mpu6050Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 MPU6050 六轴运动传感器。")
        }
        guard (-16_000...16_000).contains(impulseMG) else {
            throw LabFailure("冲击加速度须在 ±16,000 mg 之间。")
        }
        try command("sysbus.i2c2.\(sensor.device) TriggerMotionShock \(impulseMG)")
    }
    func mpu6050ClearInterrupt(_ id: UUID) throws {
        guard let sensor = settings.mpu6050Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 MPU6050 六轴运动传感器。")
        }
        try command("sysbus.i2c2.\(sensor.device) ClearInterrupt")
    }
    func mpu6050Reset(_ id: UUID) throws {
        guard let sensor = settings.mpu6050Sensors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 MPU6050 六轴运动传感器。")
        }
        try command("sysbus.i2c2.\(sensor.device) Reset")
    }
    func voltageDividerSnapshot(_ id: UUID) throws -> VoltageDividerSnapshot {
        guard let divider = settings.voltageDividers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的电压分压模块。")
        }
        let raw = try tagged("sysbus.\(divider.device) Snapshot", "VDIV_")
        return try VoltageDividerSnapshot.parse(raw)
    }
    func voltageDividerSetInputVoltage(_ id: UUID, millivolts: Int) throws {
        guard let divider = settings.voltageDividers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的电压分压模块。")
        }
        guard (0...100_000).contains(millivolts) else {
            throw LabFailure("被测输入电压须在 0–100,000 mV 之间。")
        }
        try command("sysbus.\(divider.device) SetInputVoltageMV \(millivolts)")
    }
    func voltageDividerSetResistors(_ id: UUID, r1Ohm: Int, r2Ohm: Int) throws {
        guard let divider = settings.voltageDividers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的电压分压模块。")
        }
        guard (100...10_000_000).contains(r1Ohm), (100...10_000_000).contains(r2Ohm) else {
            throw LabFailure("分压电阻 R1、R2 均须在 100 Ω–10 MΩ 之间。")
        }
        try command("sysbus.\(divider.device) SetResistorsOhm \(r1Ohm) \(r2Ohm)")
    }
    func voltageDividerReset(_ id: UUID) throws {
        guard let divider = settings.voltageDividers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的电压分压模块。")
        }
        try command("sysbus.\(divider.device) Reset")
    }
    internal func mountMotors() throws {
        guard !settings.tb6612Drivers.isEmpty || !settings.dcMotors.isEmpty || !settings.motorEncoders.isEmpty || !settings.dcPowerSupplies.isEmpty || !settings.motorBenches.isEmpty else { return }
        var definitions = [String](), wires = [String: [String]]()
        func portIndex(_ pin: Pin) -> Int { Int((pin.gpioBase - 0x40020000) / 0x400) }
        for driver in settings.tb6612Drivers {
            let cfg = try driver.config.checked()
            guard let pwma = Pin(cfg.pwmaPin), let ain1 = Pin(cfg.ain1Pin), let ain2 = Pin(cfg.ain2Pin),
                  let pwmb = Pin(cfg.pwmbPin), let bin1 = Pin(cfg.bin1Pin), let bin2 = Pin(cfg.bin2Pin) else {
                throw LabFailure("TB6612FNG 引脚配置无效。")
            }
            let stby = cfg.stbyPin.isEmpty ? nil : Pin(cfg.stbyPin)
            definitions += [
                "\(driver.device): Lab.XYDTB6612FNG @ sysbus",
                "    pwmaPort: \(portIndex(pwma))",
                "    pwmaPin: \(pwma.number)",
                "    ain1Port: \(portIndex(ain1))",
                "    ain1Pin: \(ain1.number)",
                "    ain2Port: \(portIndex(ain2))",
                "    ain2Pin: \(ain2.number)",
                "    pwmbPort: \(portIndex(pwmb))",
                "    pwmbPin: \(pwmb.number)",
                "    bin1Port: \(portIndex(bin1))",
                "    bin1Pin: \(bin1.number)",
                "    bin2Port: \(portIndex(bin2))",
                "    bin2Pin: \(bin2.number)",
                "    stbyPort: \(stby.map(portIndex) ?? -1)",
                "    stbyPin: \(stby?.number ?? -1)",
                "    supplyMV: \(cfg.supplyMV)",
                "    apb1MHz: \(settings.lessonClock.lowMHz)",
                "    apb2MHz: \(settings.lessonClock.highMHz)"
            ]
            wires["gpioPort" + pwma.port, default: []].append("    \(pwma.number) -> \(driver.device)@0")
            wires["gpioPort" + pwmb.port, default: []].append("    \(pwmb.number) -> \(driver.device)@3")
        }
        for motor in settings.dcMotors {
            let cfg = try motor.config.checked()
            guard let driver = settings.tb6612Drivers.first else {
                throw LabFailure("直流减速电机需先挂载已启用的 TB6612FNG 驱动器。")
            }
            definitions += [
                "\(motor.device): Lab.XYDDCGearedMotor @ sysbus",
                "    driver: \(driver.device)",
                "    channel: \(cfg.channel.rawValue)",
                "    ratedVoltageMV: \(cfg.ratedVoltageMV)",
                "    noLoadRPM: \(cfg.noLoadRPM)",
                "    gearRatio: \(cfg.gearRatio)",
                "    armatureResistanceMilliOhm: \(cfg.armatureResistanceMilliOhm)",
                "    noLoadCurrentMA: \(cfg.noLoadCurrentMA)",
                "    stallTorqueMilliNm: \(cfg.stallTorqueMilliNm)",
                "    timeConstantMS: \(cfg.timeConstantMS)",
                "    loadTorqueMilliNm: \(cfg.loadTorqueMilliNm)",
                "    stalled: \(cfg.stalled ? "true" : "false")"
            ]
        }
        for encoder in settings.motorEncoders {
            let cfg = try encoder.config.checked()
            guard let motor = settings.dcMotors.first(where: { $0.config.channel == cfg.channel }) else {
                throw LabFailure("电机编码器/霍尔传感器需先在 \(cfg.channel.shortLabel) 挂载直流减速电机。")
            }
            guard let pA = Pin(cfg.pinA) else {
                throw LabFailure("编码器 A 相 / 霍尔引脚配置无效。")
            }
            definitions += [
                "\(encoder.device): Lab.XYDMotorEncoder @ sysbus",
                "    motor: \(motor.device)",
                "    channel: \(cfg.channel.rawValue)",
                "    sensorKind: \"\(cfg.sensorKind.rawValue)\"",
                "    pulsesPerRev: \(cfg.pulsesPerRev)",
                "    mountedOnRotor: \(cfg.mountedOnRotor ? "true" : "false")",
                "    invertDirection: \(cfg.invertDirection ? "true" : "false")",
                "    PinA -> gpioPort\(pA.port)@\(pA.number)"
            ]
            if cfg.sensorKind == .abQuadrature, let pB = Pin(cfg.pinB) {
                definitions.append("    PinB -> gpioPort\(pB.port)@\(pB.number)")
                if let route = MotorEncoderTimerRoute.resolve(pinA: pA.description, pinB: pB.description) {
                    definitions += [
                        "    encoderTimer: \(route.timerDevice)",
                        "    encoderChannelA: \(route.channelA)",
                        "    encoderChannelB: \(route.channelB)"
                    ]
                }
            }
            if !cfg.pinZ.isEmpty, let pZ = Pin(cfg.pinZ) {
                definitions.append("    PinZ -> gpioPort\(pZ.port)@\(pZ.number)")
            }
        }
        for psu in settings.dcPowerSupplies {
            let cfg = try psu.config.checked()
            definitions += [
                "\(psu.device): Lab.XYDDCPowerSupply @ sysbus",
                "    setVoltageMV: \(cfg.setVoltageMV)",
                "    currentLimitMA: \(cfg.currentLimitMA)",
                "    outputEnabled: \(cfg.outputEnabled ? "true" : "false")",
                "    ocpEnabled: \(cfg.ocpEnabled ? "true" : "false")",
                "    benchLoadMA: \(cfg.benchLoadMA)"
            ]
            if let driver = settings.tb6612Drivers.first {
                definitions.append("    driver: \(driver.device)")
            }
            if let motorA = settings.dcMotors.first(where: { $0.config.channel == .channelA }) {
                definitions.append("    motorA: \(motorA.device)")
            }
            if let motorB = settings.dcMotors.first(where: { $0.config.channel == .channelB }) {
                definitions.append("    motorB: \(motorB.device)")
            }
        }
        for bench in settings.motorBenches {
            let cfg = try bench.config.checked()
            guard let driver = settings.tb6612Drivers.first else {
                throw LabFailure("电机综合实验台需先挂载已启用的 TB6612FNG 驱动器。")
            }
            guard let motor = settings.dcMotors.first(where: { $0.config.channel == cfg.channel }) else {
                throw LabFailure("电机综合实验台需先在 \(cfg.channel.shortLabel) 挂载直流减速电机。")
            }
            definitions += [
                "\(bench.device): Lab.XYDMotorBench @ sysbus",
                "    driver: \(driver.device)",
                "    motor: \(motor.device)",
                "    channel: \(cfg.channel.rawValue)",
                "    pidEnabled: \(cfg.pidEnabled ? "true" : "false")",
                "    targetRPM: \(cfg.targetRPM)",
                "    kpMilli: \(cfg.kpMilli)",
                "    kiMilli: \(cfg.kiMilli)",
                "    kdMilli: \(cfg.kdMilli)",
                "    overcurrentThresholdMA: \(cfg.overcurrentThresholdMA)",
                "    overtempThresholdDeciC: \(cfg.overtempThresholdDeciC)",
                "    ambientDeciC: \(cfg.ambientDeciC)",
                "    thermalResistanceDeciCPerW: \(cfg.thermalResistanceDeciCPerW)",
                "    thermalTauSec: \(cfg.thermalTauSec)",
                "    vibrationGainMG: \(cfg.vibrationGainMG)",
                "    vibrationThresholdMG: \(cfg.vibrationThresholdMG)",
                "    autoCutoffOnFault: \(cfg.autoCutoffOnFault ? "true" : "false")"
            ]
            if let psu = settings.dcPowerSupplies.first {
                definitions.append("    psu: \(psu.device)")
            }
            if let tmp = settings.tmp102Sensors.first {
                definitions.append("    tmp102: \(tmp.device)")
            }
            if let ina180 = settings.ina180Sensors.first {
                definitions.append("    ina180: \(ina180.device)")
            }
            if let ina219 = settings.ina219Sensors.first {
                definitions.append("    ina219: \(ina219.device)")
            }
            if let adxl = settings.adxl345Sensors.first {
                definitions.append("    adxl345: \(adxl.device)")
            }
        }
        for port in wires.keys.sorted() { definitions += ["\(port):"] + wires[port]! }
        try definitions.joined(separator: "\n").write(to: directory.appendingPathComponent("motors.repl"), atomically: true, encoding: .utf8)
        try command("machine LoadPlatformDescription @motors.repl")
    }
    func motorBenchSnapshot(_ id: UUID) throws -> MotorBenchSnapshot {
        guard let bench = settings.motorBenches.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的电机综合实验台。")
        }
        let raw = try tagged("sysbus.\(bench.device) Snapshot", "MBENCH_")
        return try MotorBenchSnapshot.parse(raw)
    }
    func motorBenchSetTargetRPM(_ id: UUID, rpm: Int) throws {
        guard let bench = settings.motorBenches.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的电机综合实验台。")
        }
        guard (-500...500).contains(rpm) else {
            throw LabFailure("综合实验台目标转速须在 -500–500 RPM 之间。")
        }
        try command("sysbus.\(bench.device) SetTargetRPM \(rpm)")
    }
    func motorBenchSetPIDEnabled(_ id: UUID, enabled: Bool) throws {
        guard let bench = settings.motorBenches.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的电机综合实验台。")
        }
        try command("sysbus.\(bench.device) SetPIDEnabled \(enabled ? "true" : "false")")
    }
    func motorBenchSetImbalance(_ id: UUID, enabled: Bool) throws {
        guard let bench = settings.motorBenches.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的电机综合实验台。")
        }
        try command("sysbus.\(bench.device) SetImbalanceFault \(enabled ? "true" : "false")")
    }
    func motorBenchClearFault(_ id: UUID) throws {
        guard let bench = settings.motorBenches.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的电机综合实验台。")
        }
        try command("sysbus.\(bench.device) ClearFault")
    }
    func motorBenchStep(_ id: UUID, milliseconds: Int) throws {
        guard let bench = settings.motorBenches.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的电机综合实验台。")
        }
        guard (1...10_000).contains(milliseconds) else {
            throw LabFailure("综合实验台步进时间须在 1–10,000 ms 之间。")
        }
        try command("sysbus.\(bench.device) StepMS \(milliseconds)")
    }
    func motorBenchReset(_ id: UUID) throws {
        guard let bench = settings.motorBenches.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的电机综合实验台。")
        }
        try command("sysbus.\(bench.device) Reset")
    }
    internal func mountExternalSRAM() throws {
        guard !settings.externalSRAMs.isEmpty else { return }
        var definitions = [String]()
        for sram in settings.externalSRAMs {
            let cfg = try sram.config.checked()
            definitions += [
                "\(sram.device): Lab.XYDExternalSRAM @ sysbus \(cfg.subbank.baseAddressHex)",
                "    bank: \(cfg.subbank.bankNumber)",
                "    sizeBytes: \(cfg.model.sizeBytes)",
                "    strictFsmc: \(cfg.strictFSMC ? "true" : "false")",
                "    writeProtect: \(cfg.writeProtect ? "true" : "false")",
                "    initPattern: \"\(cfg.initPattern.rawValue)\""
            ]
        }
        try definitions.joined(separator: "\n").write(to: directory.appendingPathComponent("ext-sram.repl"), atomically: true, encoding: .utf8)
        try command("machine LoadPlatformDescription @ext-sram.repl")
    }
    func externalSRAMSnapshot(_ id: UUID) throws -> ExternalSRAMSnapshot {
        guard let sram = settings.externalSRAMs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 FSMC 外部 SRAM。")
        }
        let raw = try tagged("sysbus.\(sram.device) Snapshot", "EXSRAM_")
        return try ExternalSRAMSnapshot.parse(raw)
    }
    func externalSRAMInspect(_ id: UUID, offset: Int, count: Int = 64) throws -> Data {
        guard let sram = settings.externalSRAMs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 FSMC 外部 SRAM。")
        }
        guard offset >= 0, (1...256).contains(count), offset + count <= sram.config.model.sizeBytes else {
            throw LabFailure("读取地址或长度超出外部 SRAM 容量范围。")
        }
        let raw = try tagged("sysbus.\(sram.device) Inspect \(offset) \(count)", "HEX_")
        return try LineEnding.none.decodeHex(raw, maximum: count)
    }
    func externalSRAMPoke(_ id: UUID, offset: Int, data: Data) throws {
        guard let sram = settings.externalSRAMs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 FSMC 外部 SRAM。")
        }
        guard !data.isEmpty, data.count <= 256, offset >= 0, offset + data.count <= sram.config.model.sizeBytes else {
            throw LabFailure("写入地址或长度超出外部 SRAM 范围（单次最多 256 字节）。")
        }
        let hexText = data.map { String(format: "%02X", $0) }.joined()
        try command("sysbus.\(sram.device) Poke \(offset) \"\(hexText)\"")
    }
    func externalSRAMFill(_ id: UUID, pattern: ExternalSRAMInitPattern) throws {
        guard let sram = settings.externalSRAMs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 FSMC 外部 SRAM。")
        }
        try command("sysbus.\(sram.device) FillPattern \"\(pattern.rawValue)\"")
    }
    func externalSRAMSetWriteProtect(_ id: UUID, enabled: Bool) throws {
        guard let sram = settings.externalSRAMs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 FSMC 外部 SRAM。")
        }
        try command("sysbus.\(sram.device) SetWriteProtect \(enabled ? "true" : "false")")
    }
    func externalSRAMSetStrictFSMC(_ id: UUID, enabled: Bool) throws {
        guard let sram = settings.externalSRAMs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 FSMC 外部 SRAM。")
        }
        try command("sysbus.\(sram.device) SetStrictFSMC \(enabled ? "true" : "false")")
    }
    func externalSRAMReset(_ id: UUID) throws {
        guard let sram = settings.externalSRAMs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 FSMC 外部 SRAM。")
        }
        try command("sysbus.\(sram.device) Reset")
    }
    internal func mountUSBFlashDrives() throws {
        guard !settings.usbFlashDrives.isEmpty else { return }
        var definitions = [String]()
        for drive in settings.usbFlashDrives {
            let cfg = try drive.config.checked()
            definitions += [
                "\(drive.device): Lab.XYDUSBFlashDrive @ sysbus",
                "    vendor: \"\(cfg.vendor)\"",
                "    product: \"\(cfg.product)\"",
                "    serial: \"\(cfg.serialNumber)\"",
                "    vid: \(cfg.vid)",
                "    pid: \(cfg.pid)",
                "    initialAttached: \(cfg.initialAttached ? "true" : "false")",
                "    writeProtect: \(cfg.writeProtect ? "true" : "false")"
            ]
        }
        try definitions.joined(separator: "\n").write(to: directory.appendingPathComponent("usb-msc.repl"), atomically: true, encoding: .utf8)
        try command("machine LoadPlatformDescription @usb-msc.repl")
        for drive in settings.usbFlashDrives {
            let cfg = try drive.config.checked()
            let imgName = cfg.capacity.imageFilename
            let imgPath = directory.appendingPathComponent(imgName).resolvingSymlinksInPath().path
            try command("sysbus.\(drive.device) UseFile \"\(imgPath)\" \(cfg.capacity.capacityBytes)")
            if cfg.initialAttached && cfg.autoEnumerate {
                try command("sysbus.\(drive.device) Enumerate")
            }
        }
    }
    func usbFlashDriveSnapshot(_ id: UUID) throws -> USBFlashDriveSnapshot {
        guard let drive = settings.usbFlashDrives.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 USB U 盘 (MSC)。")
        }
        let raw = try tagged("sysbus.\(drive.device) Snapshot", "USBMSC_")
        return try USBFlashDriveSnapshot.parse(raw)
    }
    func usbFlashDriveSetAttached(_ id: UUID, attached: Bool) throws {
        guard let drive = settings.usbFlashDrives.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 USB U 盘 (MSC)。")
        }
        try command("sysbus.\(drive.device) SetAttached \(attached ? "true" : "false")")
    }
    func usbFlashDriveSetWriteProtect(_ id: UUID, enabled: Bool) throws {
        guard let drive = settings.usbFlashDrives.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 USB U 盘 (MSC)。")
        }
        try command("sysbus.\(drive.device) SetWriteProtect \(enabled ? "true" : "false")")
    }
    func usbFlashDriveEnumerate(_ id: UUID) throws -> USBFlashDriveSnapshot {
        guard let drive = settings.usbFlashDrives.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 USB U 盘 (MSC)。")
        }
        let raw = try tagged("sysbus.\(drive.device) Enumerate", "USBMSC_")
        return try USBFlashDriveSnapshot.parse(raw)
    }
    func usbFlashDriveSubmitCBW(_ id: UUID, cbw: Data, dataOut: Data = Data()) throws -> USBMSCTransferResult {
        guard let drive = settings.usbFlashDrives.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 USB U 盘 (MSC)。")
        }
        guard cbw.count == 31 else { throw LabFailure("USB MSC CBW 长度须为 31 字节。") }
        let cbwHex = cbw.map { String(format: "%02X", $0) }.joined()
        let outHex = dataOut.isEmpty ? "-" : dataOut.map { String(format: "%02X", $0) }.joined()
        let raw = try tagged("sysbus.\(drive.device) SubmitCBW \"\(cbwHex)\" \"\(outHex)\"", "USBMSC_RES_")
        return try USBMSCTransferResult.parse(raw)
    }
    func usbFlashDriveInspectFatFs(_ id: UUID) throws -> FatFsReport {
        guard let drive = settings.usbFlashDrives.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 USB U 盘 (MSC)。")
        }
        let url = directory.appendingPathComponent(drive.config.capacity.imageFilename).resolvingSymlinksInPath()
        return try FatFsValidator.inspect(url: url)
    }
    func usbFlashDriveWriteTestFile(_ id: UUID, name: String, content: Data) throws -> FatFsReport {
        guard let drive = settings.usbFlashDrives.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 USB U 盘 (MSC)。")
        }
        let url = directory.appendingPathComponent(drive.config.capacity.imageFilename).resolvingSymlinksInPath()
        try FatFsValidator.writeTestFile(url: url, name: name, content: content)
        return try FatFsValidator.inspect(url: url)
    }
    func usbFlashDriveReset(_ id: UUID) throws {
        guard let drive = settings.usbFlashDrives.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 USB U 盘 (MSC)。")
        }
        try command("sysbus.\(drive.device) Reset")
    }
    internal func mountPowerCutControllers() throws {
        guard !settings.powerCutControllers.isEmpty else { return }
        var definitions = [String]()
        for ctrl in settings.powerCutControllers {
            let cfg = try ctrl.config.checked()
            definitions += [
                "\(ctrl.device): Lab.XYDPowerCutController @ sysbus",
                "    target: \"\(cfg.target.rawValue)\"",
                "    triggerMode: \"\(cfg.triggerMode.rawValue)\"",
                "    corruptionMode: \"\(cfg.corruptionMode.rawValue)\"",
                "    cutPercent: \(cfg.cutAtPercent)",
                "    triggerAfterWrites: \(cfg.triggerAfterWrites)",
                "    delayMS: \(cfg.delayMS)",
                "    nominalVoltageMV: \(cfg.nominalVoltageMV)",
                "    brownoutThresholdMV: \(cfg.brownoutThresholdMV)",
                "    autoResetMcu: \(cfg.autoResetMCU ? "true" : "false")"
            ]
            if let pvd = Pin(cfg.pvdPin) {
                definitions.append("    PvdAlert -> gpioPort\(pvd.port)@\(pvd.number)")
            }
        }
        try definitions.joined(separator: "\n").write(to: directory.appendingPathComponent("power-cut.repl"), atomically: true, encoding: .utf8)
        try command("machine LoadPlatformDescription @power-cut.repl")
        for ctrl in settings.powerCutControllers {
            let cfg = try ctrl.config.checked()
            switch cfg.target {
            case .norFlash:
                try command("sysbus.\(ctrl.device) AttachNor sysbus.spi1.nor")
                let norPath = directory.appendingPathComponent(settings.norModel.imageFilename).resolvingSymlinksInPath().path
                try command("sysbus.\(ctrl.device) BindImage \"\(norPath)\"")
            case .microSD:
                if settings.inserted {
                    if !settings.cardSPI {
                        try command("sysbus.\(ctrl.device) AttachSdio sysbus.sdio")
                    }
                    let sdPath = directory.appendingPathComponent(settings.sdCapacity.imageFilename).resolvingSymlinksInPath().path
                    try command("sysbus.\(ctrl.device) BindImage \"\(sdPath)\"")
                }
            case .eeprom:
                let eePath = directory.appendingPathComponent("eeprom.bin").resolvingSymlinksInPath().path
                try command("sysbus.\(ctrl.device) BindImage \"\(eePath)\"")
            case .usbFlashDrive:
                if let drive = settings.usbFlashDrives.first {
                    let usbPath = directory.appendingPathComponent(drive.config.capacity.imageFilename).resolvingSymlinksInPath().path
                    try command("sysbus.\(ctrl.device) BindImage \"\(usbPath)\"")
                }
            }
        }
    }
    var norImageURL: URL {
        directory.appendingPathComponent(settings.norModel.imageFilename).resolvingSymlinksInPath()
    }
    func norPowerCutStatus() throws -> NORPowerCutStatus {
        let raw = try tagged("sysbus.spi1.nor PowerCutState", "NORPWRCUT_")
        return try NORPowerCutStatus.parse(raw)
    }
    func powerCutSnapshot(_ id: UUID) throws -> PowerCutSnapshot {
        guard let ctrl = settings.powerCutControllers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的可控断电装置。")
        }
        let raw = try tagged("sysbus.\(ctrl.device) Snapshot", "PWRCUT_")
        return try PowerCutSnapshot.parse(raw)
    }
    func powerCutCutAtStage(_ id: UUID, stage: PowerCutStage, cutPercent: Int = 50, corruption: PowerCutCorruptionMode = .tornWrite) throws -> PowerCutStageSnapshot {
        guard let ctrl = settings.powerCutControllers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的可控断电装置。")
        }
        guard (1...99).contains(cutPercent) else {
            throw LabFailure("写入中断电进度须在 1%–99% 之间。")
        }
        let raw = try tagged("sysbus.\(ctrl.device) CutAtStage \"\(stage.rawValue)\" \(cutPercent) \"\(corruption.rawValue)\"", "PWRCUT_STAGE_")
        return try PowerCutStageSnapshot.parse(raw)
    }
    func powerCutStageReport(_ id: UUID) throws -> PowerCutStageSnapshot {
        guard let ctrl = settings.powerCutControllers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的可控断电装置。")
        }
        let raw = try tagged("sysbus.\(ctrl.device) StageReport", "PWRCUT_STAGE_")
        return try PowerCutStageSnapshot.parse(raw)
    }
    func powerCutSetPower(_ id: UUID, on: Bool) throws -> PowerCutSnapshot {
        guard let ctrl = settings.powerCutControllers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的可控断电装置。")
        }
        let raw = try tagged("sysbus.\(ctrl.device) \(on ? "PowerOn" : "PowerOff")", "PWRCUT_")
        return try PowerCutSnapshot.parse(raw)
    }
    func powerCutArm(_ id: UUID, mode: PowerCutTriggerMode, cutPercent: Int, corruption: PowerCutCorruptionMode) throws -> PowerCutSnapshot {
        guard let ctrl = settings.powerCutControllers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的可控断电装置。")
        }
        guard (1...99).contains(cutPercent) else {
            throw LabFailure("写入中断电进度须在 1%–99% 之间。")
        }
        let raw = try tagged("sysbus.\(ctrl.device) Arm \"\(mode.rawValue)\" \(cutPercent) \"\(corruption.rawValue)\"", "PWRCUT_")
        return try PowerCutSnapshot.parse(raw)
    }
    func powerCutDisarm(_ id: UUID) throws -> PowerCutSnapshot {
        guard let ctrl = settings.powerCutControllers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的可控断电装置。")
        }
        let raw = try tagged("sysbus.\(ctrl.device) Disarm", "PWRCUT_")
        return try PowerCutSnapshot.parse(raw)
    }
    func powerCutStep(_ id: UUID, milliseconds: Int) throws -> PowerCutSnapshot {
        guard let ctrl = settings.powerCutControllers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的可控断电装置。")
        }
        guard (1...60_000).contains(milliseconds) else {
            throw LabFailure("步进时间须在 1–60,000 ms 之间。")
        }
        let raw = try tagged("sysbus.\(ctrl.device) StepMS \(milliseconds)", "PWRCUT_")
        return try PowerCutSnapshot.parse(raw)
    }
    func powerCutSimulateMidWrite(_ id: UUID, offset: Int = 0, totalBytes: Int = 256, payloadHex: String = "") throws -> PowerCutTestResult {
        guard let ctrl = settings.powerCutControllers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的可控断电装置。")
        }
        guard offset >= 0, (2...4096).contains(totalBytes), offset + totalBytes <= 4096 else {
            throw LabFailure("模拟写入范围须落在 0–4096 字节内且长度不少于 2 字节。")
        }
        let hexArg = payloadHex.isEmpty ? "-" : payloadHex
        let raw = try tagged("sysbus.\(ctrl.device) SimulateMidWriteCut \(offset) \(totalBytes) \"\(hexArg)\"", "PWRCUT_TEST_")
        return try PowerCutTestResult.parse(raw)
    }
    func powerCutRestoreBaseline(_ id: UUID) throws -> PowerCutSnapshot {
        guard let ctrl = settings.powerCutControllers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的可控断电装置。")
        }
        _ = try tagged("sysbus.\(ctrl.device) RestoreBaseline", "PWRCUT_RECOVER_")
        return try powerCutSnapshot(id)
    }
    func powerCutRunFatFsRecovery(_ id: UUID) throws -> FatFsPowerCutRecoveryReport {
        guard let ctrl = settings.powerCutControllers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的可控断电装置。")
        }
        let imageURL: URL
        if ctrl.config.target == .usbFlashDrive, let drive = settings.usbFlashDrives.first {
            imageURL = directory.appendingPathComponent(drive.config.capacity.imageFilename).resolvingSymlinksInPath()
        } else {
            guard settings.inserted else { throw LabFailure("microSD 卡未插入，无法执行 FatFs 掉电恢复测试。") }
            imageURL = directory.appendingPathComponent(settings.sdCapacity.imageFilename).resolvingSymlinksInPath()
        }
        return try PowerCutRecoveryAnalyzer.runFatFsSyncCutAndRepair(imageURL: imageURL)
    }
    func powerCutReset(_ id: UUID) throws {
        guard let ctrl = settings.powerCutControllers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的可控断电装置。")
        }
        try command("sysbus.\(ctrl.device) Reset")
    }
    internal func mountW5500() throws {
        guard !settings.w5500Modules.isEmpty else { return }
        var definitions = [String](), wires = [String: [String]]()
        for mod in settings.w5500Modules {
            let cfg = try mod.config.checked()
            definitions.append("\(mod.device): Lab.XYDW5500 @ spi2")
            if let intPin = Pin(cfg.intPin) {
                definitions.append("    Int -> gpioPort\(intPin.port)@\(intPin.number)")
            }
            if let csPin = Pin(cfg.csPin) {
                wires["gpioPort" + csPin.port, default: []].append("    \(csPin.number) -> \(mod.device)@0")
            }
            if let rstPin = Pin(cfg.rstPin) {
                wires["gpioPort" + rstPin.port, default: []].append("    \(rstPin.number) -> \(mod.device)@1")
            }
        }
        for port in wires.keys.sorted() { definitions += ["\(port):"] + wires[port]! }
        try definitions.joined(separator: "\n").write(to: directory.appendingPathComponent("w5500.repl"), atomically: true, encoding: .utf8)
        try command("machine LoadPlatformDescription @w5500.repl")
        for mod in settings.w5500Modules {
            let cfg = try mod.config.checked()
            try command("sysbus.spi2.\(mod.device) ConfigureDefaults \"\(cfg.ipAddress)\" \"\(cfg.subnetMask)\" \"\(cfg.gateway)\" \"\(cfg.macAddress)\" \(cfg.linkUp ? "true" : "false") \(cfg.loopbackEcho ? "true" : "false")")
        }
    }
    func w5500Snapshot(_ id: UUID) throws -> W5500Snapshot {
        guard let mod = settings.w5500Modules.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 W5500 以太网控制器。")
        }
        let raw = try tagged("sysbus.spi2.\(mod.device) Snapshot", "W5500_")
        return try W5500Snapshot.parse(raw)
    }
    func w5500SetLink(_ id: UUID, up: Bool) throws {
        guard let mod = settings.w5500Modules.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 W5500 以太网控制器。")
        }
        try command("sysbus.spi2.\(mod.device) SetLinkUp \(up ? "true" : "false")")
    }
    func w5500SetLoopback(_ id: UUID, enabled: Bool) throws {
        guard let mod = settings.w5500Modules.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 W5500 以太网控制器。")
        }
        try command("sysbus.spi2.\(mod.device) SetLoopbackEcho \(enabled ? "true" : "false")")
    }
    func w5500ConfigureNetwork(_ id: UUID, ip: String, subnet: String, gateway: String, mac: String) throws {
        guard let mod = settings.w5500Modules.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 W5500 以太网控制器。")
        }
        guard W5500SPICodec.parseIPv4(ip) != nil, W5500SPICodec.parseIPv4(subnet) != nil,
              W5500SPICodec.parseIPv4(gateway) != nil, W5500SPICodec.parseMAC(mac) != nil else {
            throw LabFailure("W5500 网络参数格式无效（IPv4 或 MAC）。")
        }
        try command("sysbus.spi2.\(mod.device) ConfigureNetwork \"\(ip)\" \"\(subnet)\" \"\(gateway)\" \"\(mac)\"")
    }
    func w5500SimulatePeerConnect(_ id: UUID, socket: Int, peerIP: String, peerPort: Int) throws {
        guard let mod = settings.w5500Modules.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 W5500 以太网控制器。")
        }
        guard (0..<8).contains(socket), (1...65535).contains(peerPort), W5500SPICodec.parseIPv4(peerIP) != nil else {
            throw LabFailure("Socket 编号、对端 IP 或端口无效。")
        }
        let res = try tagged("sysbus.spi2.\(mod.device) SimulatePeerConnect \(socket) \"\(peerIP)\" \(peerPort)", "W5500ACT_")
        guard res == "OK" else { throw LabFailure("无法模拟对端连入（Socket \(socket) 未处于 LISTEN 状态：\(res)）。") }
    }
    func w5500InjectReceive(_ id: UUID, socket: Int, payload: Data, peerIP: String = "192.168.1.10", peerPort: Int = 5000) throws {
        guard let mod = settings.w5500Modules.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 W5500 以太网控制器。")
        }
        guard (0..<8).contains(socket), !payload.isEmpty, payload.count <= 1024 else {
            throw LabFailure("接收注入长度须在 1–1024 字节之间。")
        }
        let hex = payload.map { String(format: "%02X", $0) }.joined()
        let res = try tagged("sysbus.spi2.\(mod.device) InjectReceive \(socket) \"\(hex)\" \"\(peerIP)\" \(peerPort)", "W5500ACT_")
        guard res == "OK" else { throw LabFailure("接收数据注入失败（Socket \(socket) 未就绪：\(res)）。") }
    }
    func w5500ExecuteSPI(_ id: UUID, frame: Data) throws -> Data {
        guard let mod = settings.w5500Modules.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 W5500 以太网控制器。")
        }
        guard frame.count >= 3 else { throw LabFailure("W5500 SPI 帧至少需要 3 字节帧头。") }
        let hex = frame.map { String(format: "%02X", $0) }.joined()
        let raw = try tagged("sysbus.spi2.\(mod.device) ExecuteSPIFrame \"\(hex)\"", "W5500SPI_")
        guard raw != "ERR" else { throw LabFailure("W5500 SPI 帧执行失败。") }
        return try LineEnding.none.decodeHex(raw, maximum: frame.count)
    }
    func w5500Reset(_ id: UUID) throws {
        guard let mod = settings.w5500Modules.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 W5500 以太网控制器。")
        }
        try command("sysbus.spi2.\(mod.device) Reset")
    }
    internal func mountEthernetPHYs() throws {
        guard !settings.ethernetPHYs.isEmpty else { return }
        var definitions = [String](), wires = [String: [String]]()
        for phy in settings.ethernetPHYs {
            let cfg = try phy.config.checked()
            definitions += [
                "\(phy.device): Lab.XYDSTM32EthMAC @ sysbus 0x40028000",
                "    IRQ -> nvic@61"
            ]
            if let rst = Pin(cfg.resetPin) {
                wires["gpioPort" + rst.port, default: []].append("    \(rst.number) -> \(phy.device)@0")
            }
        }
        for port in wires.keys.sorted() { definitions += ["\(port):"] + wires[port]! }
        try definitions.joined(separator: "\n").write(to: directory.appendingPathComponent("eth-phy.repl"), atomically: true, encoding: .utf8)
        try command("machine LoadPlatformDescription @eth-phy.repl")
        for phy in settings.ethernetPHYs {
            let cfg = try phy.config.checked()
            try command("sysbus.\(phy.device) ConfigureDefaults \"\(cfg.chip.rawValue)\" \(cfg.phyAddress) \"\(cfg.macAddress)\" \"\(cfg.ipAddress)\" \(cfg.speed.rawValue) \(cfg.fullDuplex ? "true" : "false") \(cfg.linkUp ? "true" : "false") \(cfg.autoNegotiation ? "true" : "false") \(cfg.loopbackEcho ? "true" : "false")")
        }
    }
    func ethernetPHYSnapshot(_ id: UUID) throws -> EthernetPHYSnapshot {
        guard let phy = settings.ethernetPHYs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的原生以太网 PHY 模块。")
        }
        let raw = try tagged("sysbus.\(phy.device) Snapshot", "ETHPHY_")
        return try EthernetPHYSnapshot.parse(raw)
    }
    func ethernetPHYDescriptorStatus(_ id: UUID) throws -> EthernetDMADiagnostics {
        guard let phy = settings.ethernetPHYs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的原生以太网 PHY 模块。")
        }
        let raw = try tagged("sysbus.\(phy.device) DescriptorStatus", "ETHDIAG_")
        return try EthernetDMADiagnostics.parse(raw)
    }
    func ethernetPHYSetLink(_ id: UUID, up: Bool, speed: EthernetLinkSpeed, fullDuplex: Bool) throws {
        guard let phy = settings.ethernetPHYs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的原生以太网 PHY 模块。")
        }
        try command("sysbus.\(phy.device) SetLinkState \(up ? "true" : "false") \(speed.rawValue) \(fullDuplex ? "true" : "false")")
    }
    func ethernetPHYSetLoopback(_ id: UUID, enabled: Bool) throws {
        guard let phy = settings.ethernetPHYs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的原生以太网 PHY 模块。")
        }
        try command("sysbus.\(phy.device) SetLoopbackEcho \(enabled ? "true" : "false")")
    }
    func ethernetPHYMdioRead(_ id: UUID, phyAddress: Int, register: Int) throws -> UInt16 {
        guard let phy = settings.ethernetPHYs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的原生以太网 PHY 模块。")
        }
        guard (0...31).contains(phyAddress), (0...31).contains(register) else {
            throw LabFailure("MDIO 地址和寄存器号须在 0–31 之间。")
        }
        let raw = try tagged("sysbus.\(phy.device) MdioRead \(phyAddress) \(register)", "ETHMDIO_")
        guard let value = UInt16(raw, radix: 16) else { throw LabFailure("MDIO 读回格式无效。") }
        return value
    }
    func ethernetPHYMdioWrite(_ id: UUID, phyAddress: Int, register: Int, value: UInt16) throws {
        guard let phy = settings.ethernetPHYs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的原生以太网 PHY 模块。")
        }
        guard (0...31).contains(phyAddress), (0...31).contains(register) else {
            throw LabFailure("MDIO 地址和寄存器号须在 0–31 之间。")
        }
        _ = try tagged("sysbus.\(phy.device) MdioWrite \(phyAddress) \(register) \(value)", "ETHMDIO_")
    }
    func ethernetPHYInjectFrame(_ id: UUID, frame: Data) throws {
        guard let phy = settings.ethernetPHYs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的原生以太网 PHY 模块。")
        }
        guard (14...1518).contains(frame.count) else {
            throw LabFailure("以太网 II 帧长度须在 14–1518 字节之间。")
        }
        let hex = frame.map { String(format: "%02X", $0) }.joined()
        let res = try tagged("sysbus.\(phy.device) InjectFrame \"\(hex)\"", "ETHACT_")
        guard res == "OK" else { throw LabFailure("以太网帧注入失败（\(res)）。") }
    }
    func ethernetPHYInjectARP(_ id: UUID, senderIP: String = "192.168.1.10", targetIP: String? = nil, senderMAC: String = "02:00:5E:00:00:10") throws {
        guard let phy = settings.ethernetPHYs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的原生以太网 PHY 模块。")
        }
        let target = targetIP ?? phy.config.ipAddress
        let res = try tagged("sysbus.\(phy.device) InjectARPRequest \"\(senderIP)\" \"\(target)\" \"\(senderMAC)\"", "ETHACT_")
        guard res == "OK" else { throw LabFailure("ARP 请求注入失败（\(res)）。") }
    }
    func ethernetPHYInjectPing(_ id: UUID, srcIP: String = "192.168.1.10", dstIP: String? = nil, srcMAC: String = "02:00:5E:00:00:10", sequence: Int = 1) throws {
        guard let phy = settings.ethernetPHYs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的原生以太网 PHY 模块。")
        }
        let target = dstIP ?? phy.config.ipAddress
        let res = try tagged("sysbus.\(phy.device) InjectICMPPing \"\(srcIP)\" \"\(target)\" \"\(srcMAC)\" \(sequence)", "ETHACT_")
        guard res == "OK" else { throw LabFailure("ICMP Ping 注入失败（\(res)）。") }
    }
    func ethernetPHYReset(_ id: UUID) throws {
        guard let phy = settings.ethernetPHYs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的原生以太网 PHY 模块。")
        }
        try command("sysbus.\(phy.device) Reset")
    }
    internal func mountVirtualSwitches() throws {
        guard !settings.virtualSwitches.isEmpty else { return }
        var definitions = [String]()
        for sw in settings.virtualSwitches {
            _ = try sw.config.checked()
            definitions.append("\(sw.device): Lab.XYDVirtualSwitch @ sysbus")
        }
        try definitions.joined(separator: "\n").write(to: directory.appendingPathComponent("vswitch.repl"), atomically: true, encoding: .utf8)
        try command("machine LoadPlatformDescription @vswitch.repl")
        for sw in settings.virtualSwitches {
            let cfg = try sw.config.checked()
            try command("sysbus.\(sw.device) ConfigureDefaults \"\(cfg.switchName)\" \(cfg.agingSeconds) \(cfg.lossPercent) \(cfg.latencyUS) \(cfg.captureEnabled ? "true" : "false")")
            if let phy = settings.ethernetPHYs.first {
                try command("sysbus.\(sw.device) AttachEthMac sysbus.\(phy.device) 0 \"STM32-ETH\" \"\(phy.config.macAddress)\" \"\(phy.config.ipAddress)\"")
            } else {
                try command("sysbus.\(sw.device) ConfigurePort 0 \"STM32-MCU\" \"eth_mac\" \"02:00:40:7E:01:01\" \"192.168.1.101\" true false")
            }
            for node in cfg.nodes {
                try command("sysbus.\(sw.device) ConfigurePort \(node.portIndex) \"\(node.name)\" \"virtual_node\" \"\(node.macAddress)\" \"\(node.ipAddress)\" \(node.linkUp ? "true" : "false") \(node.autoReply ? "true" : "false")")
            }
        }
    }
    func virtualSwitchSnapshot(_ id: UUID) throws -> VirtualSwitchSnapshot {
        guard let sw = settings.virtualSwitches.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的虚拟以太网交换机。")
        }
        let raw = try tagged("sysbus.\(sw.device) Snapshot", "VSWITCH_")
        return try VirtualSwitchSnapshot.parse(raw)
    }
    func virtualSwitchSetPortLink(_ id: UUID, port: Int, up: Bool) throws {
        guard let sw = settings.virtualSwitches.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的虚拟以太网交换机。")
        }
        guard (0..<8).contains(port) else { throw LabFailure("交换机端口号须在 0–7 之间。") }
        try command("sysbus.\(sw.device) SetPortLink \(port) \(up ? "true" : "false")")
    }
    func virtualSwitchSetFaults(_ id: UUID, lossPercent: Int, latencyUS: Int) throws {
        guard let sw = settings.virtualSwitches.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的虚拟以太网交换机。")
        }
        guard (0...100).contains(lossPercent), (0...500_000).contains(latencyUS) else {
            throw LabFailure("虚拟交换机丢包率须在 0–100%，转发延迟须在 0–500,000 µs。")
        }
        try command("sysbus.\(sw.device) SetFaults \(lossPercent) \(latencyUS)")
    }
    func virtualSwitchDropNextIngress(_ id: UUID, port: Int, count: Int = 1) throws {
        guard let sw = settings.virtualSwitches.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的虚拟以太网交换机。")
        }
        guard (0..<8).contains(port), (0...64).contains(count) else {
            throw LabFailure("交换机端口号须在 0–7，丢包帧数须在 0–64。")
        }
        try command("sysbus.\(sw.device) DropNextIngress \(port) \(count)")
    }
    func virtualSwitchSetCapture(_ id: UUID, enabled: Bool) throws {
        guard let sw = settings.virtualSwitches.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的虚拟以太网交换机。")
        }
        try command("sysbus.\(sw.device) SetCaptureEnabled \(enabled ? "true" : "false")")
    }
    func virtualSwitchClearMacTable(_ id: UUID) throws {
        guard let sw = settings.virtualSwitches.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的虚拟以太网交换机。")
        }
        try command("sysbus.\(sw.device) ClearMacTable")
    }
    func virtualSwitchClearCapture(_ id: UUID) throws {
        guard let sw = settings.virtualSwitches.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的虚拟以太网交换机。")
        }
        try command("sysbus.\(sw.device) ClearCapture")
    }
    func virtualSwitchSendARP(_ id: UUID, ingressPort: Int, targetIP: String) throws {
        guard let sw = settings.virtualSwitches.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的虚拟以太网交换机。")
        }
        guard (0..<8).contains(ingressPort), W5500SPICodec.parseIPv4(targetIP) != nil else {
            throw LabFailure("源端口号或目标 IPv4 地址无效。")
        }
        let res = try tagged("sysbus.\(sw.device) SendARP \(ingressPort) \"\(targetIP)\"", "VSWACT_")
        guard res == "OK" else { throw LabFailure("交换机 ARP 广播发送失败（\(res)）。") }
    }
    func virtualSwitchSendPing(_ id: UUID, ingressPort: Int, dstIP: String, sequence: Int = 1) throws {
        guard let sw = settings.virtualSwitches.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的虚拟以太网交换机。")
        }
        guard (0..<8).contains(ingressPort), W5500SPICodec.parseIPv4(dstIP) != nil else {
            throw LabFailure("源端口号或目标 IPv4 地址无效。")
        }
        let res = try tagged("sysbus.\(sw.device) SendPing \(ingressPort) \"\(dstIP)\" \(sequence)", "VSWACT_")
        guard res == "OK" else { throw LabFailure("交换机 ICMP Ping 发送失败（\(res)）。") }
    }
    func virtualSwitchInjectRawFrame(_ id: UUID, ingressPort: Int, frame: Data) throws {
        guard let sw = settings.virtualSwitches.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的虚拟以太网交换机。")
        }
        guard (0..<8).contains(ingressPort), (14...1518).contains(frame.count) else {
            throw LabFailure("端口号或以太网帧长度无效（14–1518 字节）。")
        }
        let hex = frame.map { String(format: "%02X", $0) }.joined()
        let res = try tagged("sysbus.\(sw.device) InjectRawFrame \(ingressPort) \"\(hex)\"", "VSWACT_")
        guard res == "OK" else { throw LabFailure("交换机原始帧注入失败（\(res)）。") }
    }
    func virtualSwitchReset(_ id: UUID) throws {
        guard let sw = settings.virtualSwitches.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的虚拟以太网交换机。")
        }
        try command("sysbus.\(sw.device) Reset")
    }
    internal func mountNetworkAssistants() throws {
        guard !settings.networkAssistants.isEmpty else { return }
        var definitions = [String]()
        for na in settings.networkAssistants {
            _ = try na.config.checked()
            definitions.append("\(na.device): Lab.XYDNetworkAssistant @ sysbus")
        }
        try definitions.joined(separator: "\n").write(to: directory.appendingPathComponent("net-debug.repl"), atomically: true, encoding: .utf8)
        try command("machine LoadPlatformDescription @net-debug.repl")
        for na in settings.networkAssistants {
            let cfg = try na.config.checked()
            try command("sysbus.\(na.device) ConfigureDefaults \"\(cfg.assistantName)\" \"\(cfg.localIP)\" \(cfg.autoEcho ? "true" : "false") \(cfg.captureLog ? "true" : "false")")
            for s in cfg.sessions {
                try command("sysbus.\(na.device) ConfigureSession \(s.sessionId) \"\(s.name)\" \"\(s.proto.rawValue)\" \(s.localPort) \"\(s.remoteIP)\" \(s.remotePort) \(s.autoStart ? "true" : "false")")
            }
        }
    }
    func networkAssistantSnapshot(_ id: UUID) throws -> NetworkAssistantSnapshot {
        guard let na = settings.networkAssistants.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的网络调试助手。")
        }
        let raw = try tagged("sysbus.\(na.device) Snapshot", "NETDBG_")
        return try NetworkAssistantSnapshot.parse(raw)
    }
    func networkAssistantOpenSession(_ id: UUID, sessionId: Int) throws {
        guard let na = settings.networkAssistants.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的网络调试助手。")
        }
        guard (0..<8).contains(sessionId) else { throw LabFailure("会话编号须在 0–7 之间。") }
        let res = try tagged("sysbus.\(na.device) OpenSession \(sessionId)", "NETDBGACT_")
        guard res == "OK" else { throw LabFailure("启动会话 #\(sessionId) 失败（\(res)）。") }
    }
    func networkAssistantCloseSession(_ id: UUID, sessionId: Int) throws {
        guard let na = settings.networkAssistants.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的网络调试助手。")
        }
        guard (0..<8).contains(sessionId) else { throw LabFailure("会话编号须在 0–7 之间。") }
        let res = try tagged("sysbus.\(na.device) CloseSession \(sessionId)", "NETDBGACT_")
        guard res == "OK" else { throw LabFailure("关闭会话 #\(sessionId) 失败（\(res)）。") }
    }
    func networkAssistantSimulatePeerConnect(_ id: UUID, sessionId: Int, peerIP: String, peerPort: Int) throws {
        guard let na = settings.networkAssistants.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的网络调试助手。")
        }
        guard (0..<8).contains(sessionId), (1...65535).contains(peerPort), W5500SPICodec.parseIPv4(peerIP) != nil else {
            throw LabFailure("会话编号、对端 IP 或端口无效。")
        }
        let res = try tagged("sysbus.\(na.device) SimulatePeerConnect \(sessionId) \"\(peerIP)\" \(peerPort)", "NETDBGACT_")
        guard res == "OK" else { throw LabFailure("模拟客户端连入失败（\(res)）。") }
    }
    func networkAssistantSimulatePeerDisconnect(_ id: UUID, sessionId: Int) throws {
        guard let na = settings.networkAssistants.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的网络调试助手。")
        }
        guard (0..<8).contains(sessionId) else { throw LabFailure("会话编号须在 0–7 之间。") }
        let res = try tagged("sysbus.\(na.device) SimulatePeerDisconnect \(sessionId)", "NETDBGACT_")
        guard res == "OK" else { throw LabFailure("断开连接失败（\(res)）。") }
    }
    func networkAssistantSend(_ id: UUID, sessionId: Int, payload: Data, dstIP: String = "", dstPort: Int = 0) throws {
        guard let na = settings.networkAssistants.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的网络调试助手。")
        }
        guard (0..<8).contains(sessionId), !payload.isEmpty, payload.count <= 1460 else {
            throw LabFailure("发送数据长度须在 1–1460 字节之间。")
        }
        let hex = payload.map { String(format: "%02X", $0) }.joined()
        let ipArg = dstIP.isEmpty ? "-" : dstIP
        let res = try tagged("sysbus.\(na.device) SendHex \(sessionId) \"\(hex)\" \"\(ipArg)\" \(dstPort)", "NETDBGACT_")
        guard res == "OK" else { throw LabFailure("发送网络数据失败（会话未就绪：\(res)）。") }
    }
    func networkAssistantInjectReceive(_ id: UUID, sessionId: Int, payload: Data, srcIP: String = "", srcPort: Int = 0) throws {
        guard let na = settings.networkAssistants.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的网络调试助手。")
        }
        guard (0..<8).contains(sessionId), !payload.isEmpty, payload.count <= 1460 else {
            throw LabFailure("注入接收数据长度须在 1–1460 字节之间。")
        }
        let hex = payload.map { String(format: "%02X", $0) }.joined()
        let ipArg = srcIP.isEmpty ? "-" : srcIP
        let res = try tagged("sysbus.\(na.device) InjectReceiveHex \(sessionId) \"\(hex)\" \"\(ipArg)\" \(srcPort)", "NETDBGACT_")
        guard res == "OK" else { throw LabFailure("注入接收数据失败（\(res)）。") }
    }
    func networkAssistantSetAutoEcho(_ id: UUID, enabled: Bool) throws {
        guard let na = settings.networkAssistants.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的网络调试助手。")
        }
        try command("sysbus.\(na.device) SetAutoEcho \(enabled ? "true" : "false")")
    }
    func networkAssistantClearLog(_ id: UUID) throws {
        guard let na = settings.networkAssistants.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的网络调试助手。")
        }
        try command("sysbus.\(na.device) ClearLog")
    }
    func networkAssistantReset(_ id: UUID) throws {
        guard let na = settings.networkAssistants.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的网络调试助手。")
        }
        try command("sysbus.\(na.device) Reset")
    }
    internal func mountMQTTLabs() throws {
        guard !settings.mqttLabs.isEmpty else { return }
        var definitions = [String]()
        for lab in settings.mqttLabs {
            _ = try lab.config.checked()
            definitions.append("\(lab.device): Lab.XYDMQTTBroker @ sysbus")
        }
        try definitions.joined(separator: "\n").write(to: directory.appendingPathComponent("mqtt-lab.repl"), atomically: true, encoding: .utf8)
        try command("machine LoadPlatformDescription @mqtt-lab.repl")
        for (idx, lab) in settings.mqttLabs.enumerated() {
            let cfg = try lab.config.checked()
            try command("sysbus.\(lab.device) ConfigureDefaults \"\(cfg.brokerName)\" \"\(cfg.brokerIP)\" \(cfg.brokerPort) \"\(cfg.clientId)\" \(cfg.cleanSession ? "true" : "false") \(cfg.keepAliveSeconds) \(cfg.autoReconnect ? "true" : "false") \(cfg.reconnectIntervalMS) \(cfg.autoConnect ? "true" : "false")")
            let lwtHex = cfg.lwtPayload.isEmpty ? "-" : Data(cfg.lwtPayload.utf8).map { String(format: "%02X", $0) }.joined()
            try command("sysbus.\(lab.device) ConfigureLWT \"\(cfg.lwtTopic)\" \"\(lwtHex)\" \(cfg.lwtQos.rawValue) \(cfg.lwtRetain ? "true" : "false")")
            for sub in cfg.subscriptions {
                try command("sysbus.\(lab.device) ConfigureSubscription \"\(sub.topicFilter)\" \(sub.qos.rawValue)")
            }
            if let sw = settings.virtualSwitches.first {
                let macTail = String(format: "%02X", 0x50 + (idx & 0x0F))
                try command("sysbus.\(sw.device) AttachMqttBroker sysbus.\(lab.device) \(4 + idx) \"\(cfg.brokerName)\" \"02:00:5E:00:00:\(macTail)\" \"\(cfg.brokerIP)\"")
            }
        }
    }
    func mqttSnapshot(_ id: UUID) throws -> MQTTSnapshot {
        guard let lab = settings.mqttLabs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 MQTT 实验环境。")
        }
        let raw = try tagged("sysbus.\(lab.device) Snapshot", "MQTT_")
        return try MQTTSnapshot.parse(raw)
    }
    func mqttStreamDiagnostics(_ id: UUID) throws -> MQTTStreamDiagnostics {
        guard let lab = settings.mqttLabs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 MQTT 实验环境。")
        }
        let raw = try tagged("sysbus.\(lab.device) StreamDiagnostics", "MQTTSTREAM_")
        return try MQTTStreamDiagnostics.parse(raw)
    }
    func mqttSetDropNextPubAck(_ id: UUID, count: Int) throws {
        guard let lab = settings.mqttLabs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 MQTT 实验环境。")
        }
        guard (0...16).contains(count) else {
            throw LabFailure("PUBACK 丢弃计数须在 0–16 之间。")
        }
        try command("sysbus.\(lab.device) SetDropNextPubAck \(count)")
    }
    func mqttConnect(_ id: UUID) throws {
        guard let lab = settings.mqttLabs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 MQTT 实验环境。")
        }
        let res = try tagged("sysbus.\(lab.device) Connect", "MQTTACT_")
        guard res == "OK" else { throw LabFailure("MQTT 连接失败（\(res)）。") }
    }
    func mqttDisconnect(_ id: UUID, unexpected: Bool = false) throws {
        guard let lab = settings.mqttLabs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 MQTT 实验环境。")
        }
        let res = try tagged("sysbus.\(lab.device) Disconnect \(unexpected ? "true" : "false")", "MQTTACT_")
        guard res == "OK" else { throw LabFailure("MQTT 断开失败（\(res)）。") }
    }
    func mqttTriggerReconnect(_ id: UUID) throws {
        guard let lab = settings.mqttLabs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 MQTT 实验环境。")
        }
        let res = try tagged("sysbus.\(lab.device) TriggerReconnect", "MQTTACT_")
        guard res == "OK" else { throw LabFailure("MQTT 断线重连失败（\(res)）。") }
    }
    func mqttPublish(_ id: UUID, topic: String, payload: Data, qos: MQTTQoS = .qos0, retain: Bool = false, fromBroker: Bool = false) throws {
        guard let lab = settings.mqttLabs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 MQTT 实验环境。")
        }
        guard MQTTTopicMatcher.isValidPublishTopic(topic) else {
            throw LabFailure("MQTT 发布主题无效（不能包含通配符 + 或 #）。")
        }
        guard payload.count <= 1024 else {
            throw LabFailure("MQTT 单条发布载荷最长 1024 字节。")
        }
        let hex = payload.isEmpty ? "-" : payload.map { String(format: "%02X", $0) }.joined()
        let src = fromBroker ? "BROKER" : "CLIENT"
        let res = try tagged("sysbus.\(lab.device) Publish \"\(topic)\" \"\(hex)\" \(qos.rawValue) \(retain ? "true" : "false") \"\(src)\"", "MQTTACT_")
        guard res == "OK" else { throw LabFailure("MQTT 发布失败（\(res)）。") }
    }
    func mqttSubscribe(_ id: UUID, topicFilter: String, qos: MQTTQoS = .qos1) throws {
        guard let lab = settings.mqttLabs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 MQTT 实验环境。")
        }
        guard MQTTTopicMatcher.isValidFilter(topicFilter) else {
            throw LabFailure("MQTT 订阅主题过滤器无效。")
        }
        let res = try tagged("sysbus.\(lab.device) Subscribe \"\(topicFilter)\" \(qos.rawValue)", "MQTTACT_")
        guard res == "OK" else { throw LabFailure("MQTT 订阅失败（\(res)）。") }
    }
    func mqttUnsubscribe(_ id: UUID, topicFilter: String) throws {
        guard let lab = settings.mqttLabs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 MQTT 实验环境。")
        }
        let res = try tagged("sysbus.\(lab.device) Unsubscribe \"\(topicFilter)\"", "MQTTACT_")
        guard res == "OK" else { throw LabFailure("MQTT 退订失败（\(res)）。") }
    }
    func mqttPing(_ id: UUID) throws {
        guard let lab = settings.mqttLabs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 MQTT 实验环境。")
        }
        let res = try tagged("sysbus.\(lab.device) SendPing", "MQTTACT_")
        guard res == "OK" else { throw LabFailure("MQTT 心跳 PING 失败（\(res)）。") }
    }
    func mqttSetAutoReconnect(_ id: UUID, enabled: Bool) throws {
        guard let lab = settings.mqttLabs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 MQTT 实验环境。")
        }
        try command("sysbus.\(lab.device) SetAutoReconnect \(enabled ? "true" : "false")")
    }
    func mqttClearRetained(_ id: UUID, topic: String = "") throws {
        guard let lab = settings.mqttLabs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 MQTT 实验环境。")
        }
        let arg = topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "-" : topic
        try command("sysbus.\(lab.device) ClearRetained \"\(arg)\"")
    }
    func mqttClearLog(_ id: UUID) throws {
        guard let lab = settings.mqttLabs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 MQTT 实验环境。")
        }
        try command("sysbus.\(lab.device) ClearLog")
    }
    func mqttReset(_ id: UUID) throws {
        guard let lab = settings.mqttLabs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 MQTT 实验环境。")
        }
        try command("sysbus.\(lab.device) Reset")
    }
    internal func mountModbusTCPServers() throws {
        guard !settings.modbusTCPServers.isEmpty else { return }
        var definitions = [String]()
        for srv in settings.modbusTCPServers {
            _ = try srv.config.checked()
            definitions.append("\(srv.device): Lab.XYDModbusTCPServer @ sysbus")
        }
        try definitions.joined(separator: "\n").write(to: directory.appendingPathComponent("modbus-tcp.repl"), atomically: true, encoding: .utf8)
        try command("machine LoadPlatformDescription @modbus-tcp.repl")
        for (idx, srv) in settings.modbusTCPServers.enumerated() {
            let cfg = try srv.config.checked()
            try command("sysbus.\(srv.device) ConfigureDefaults \"\(cfg.serverName)\" \"\(cfg.listenIP)\" \(cfg.listenPort) \(cfg.unitId) \(cfg.autoStart ? "true" : "false") \"\(cfg.faultMode.rawValue)\"")
            for (addr, val) in cfg.initialCoils.sorted(by: { $0.key < $1.key }) {
                try command("sysbus.\(srv.device) ConfigureInitialCoil \(addr) \(val ? "true" : "false")")
            }
            for (addr, val) in cfg.initialHoldingRegisters.sorted(by: { $0.key < $1.key }) {
                try command("sysbus.\(srv.device) ConfigureInitialHoldingRegister \(addr) \(val)")
            }
            if let sw = settings.virtualSwitches.first {
                let macTail = String(format: "%02X", 0x60 + (idx & 0x0F))
                try command("sysbus.\(sw.device) AttachModbusTcpServer sysbus.\(srv.device) \(5 + idx) \"\(cfg.serverName)\" \"02:00:5E:00:00:\(macTail)\" \"\(cfg.listenIP)\"")
            }
        }
    }
    func modbusTCPSnapshot(_ id: UUID) throws -> ModbusTCPSnapshot {
        guard let srv = settings.modbusTCPServers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 Modbus TCP 工业联调服务器。")
        }
        let raw = try tagged("sysbus.\(srv.device) Snapshot", "MBTCP_")
        return try ModbusTCPSnapshot.parse(raw)
    }
    func modbusTCPStreamDiagnostics(_ id: UUID) throws -> ModbusTCPStreamDiagnostics {
        guard let srv = settings.modbusTCPServers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 Modbus TCP 工业联调服务器。")
        }
        let raw = try tagged("sysbus.\(srv.device) StreamDiagnostics", "MBTCPSTREAM_")
        return try ModbusTCPStreamDiagnostics.parse(raw)
    }
    func modbusTCPStart(_ id: UUID) throws {
        guard let srv = settings.modbusTCPServers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 Modbus TCP 工业联调服务器。")
        }
        let res = try tagged("sysbus.\(srv.device) StartServer", "MBTCPACT_")
        guard res == "OK" else { throw LabFailure("启动 Modbus TCP 服务失败（\(res)）。") }
    }
    func modbusTCPStop(_ id: UUID) throws {
        guard let srv = settings.modbusTCPServers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 Modbus TCP 工业联调服务器。")
        }
        let res = try tagged("sysbus.\(srv.device) StopServer", "MBTCPACT_")
        guard res == "OK" else { throw LabFailure("停止 Modbus TCP 服务失败（\(res)）。") }
    }
    func modbusTCPExecuteFrame(_ id: UUID, request: Data, clientEndpoint: String = "192.168.1.100:50200") throws -> Data {
        guard let srv = settings.modbusTCPServers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 Modbus TCP 工业联调服务器。")
        }
        guard request.count >= 7, request.count <= 260 else {
            throw LabFailure("Modbus TCP MBAP 帧长度须在 7–260 字节之间。")
        }
        let hex = request.map { String(format: "%02X", $0) }.joined()
        let raw = try tagged("sysbus.\(srv.device) ExecuteMBAPHex \"\(hex)\" \"\(clientEndpoint)\"", "MBTCP_RES_")
        if raw == "DROP" || raw == "DROPPED" || raw == "-" { return Data() }
        return try LineEnding.none.decodeHex(raw, maximum: 260)
    }
    func modbusTCPSetCoil(_ id: UUID, address: Int, value: Bool) throws {
        guard let srv = settings.modbusTCPServers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 Modbus TCP 工业联调服务器。")
        }
        guard (0..<32).contains(address) else { throw LabFailure("线圈地址须在 0–31 之间。") }
        let res = try tagged("sysbus.\(srv.device) SetCoil \(address) \(value ? "true" : "false")", "MBTCPACT_")
        guard res == "OK" else { throw LabFailure("设置线圈失败（\(res)）。") }
    }
    func modbusTCPSetDiscreteInput(_ id: UUID, address: Int, value: Bool) throws {
        guard let srv = settings.modbusTCPServers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 Modbus TCP 工业联调服务器。")
        }
        guard (0..<32).contains(address) else { throw LabFailure("离散输入地址须在 0–31 之间。") }
        let res = try tagged("sysbus.\(srv.device) SetDiscreteInput \(address) \(value ? "true" : "false")", "MBTCPACT_")
        guard res == "OK" else { throw LabFailure("设置离散输入失败（\(res)）。") }
    }
    func modbusTCPSetHoldingRegister(_ id: UUID, address: Int, value: UInt16) throws {
        guard let srv = settings.modbusTCPServers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 Modbus TCP 工业联调服务器。")
        }
        guard (0..<32).contains(address) else { throw LabFailure("保持寄存器地址须在 0–31 之间。") }
        let res = try tagged("sysbus.\(srv.device) SetHoldingRegister \(address) \(value)", "MBTCPACT_")
        guard res == "OK" else { throw LabFailure("设置保持寄存器失败（\(res)）。") }
    }
    func modbusTCPSetInputRegister(_ id: UUID, address: Int, value: UInt16) throws {
        guard let srv = settings.modbusTCPServers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 Modbus TCP 工业联调服务器。")
        }
        guard (0..<32).contains(address) else { throw LabFailure("输入寄存器地址须在 0–31 之间。") }
        let res = try tagged("sysbus.\(srv.device) SetInputRegister \(address) \(value)", "MBTCPACT_")
        guard res == "OK" else { throw LabFailure("设置输入寄存器失败（\(res)）。") }
    }
    func modbusTCPSetFaultMode(_ id: UUID, mode: ModbusTCPFaultMode) throws {
        guard let srv = settings.modbusTCPServers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 Modbus TCP 工业联调服务器。")
        }
        let res = try tagged("sysbus.\(srv.device) SetFaultMode \"\(mode.rawValue)\"", "MBTCPACT_")
        guard res == "OK" else { throw LabFailure("设置故障模式失败（\(res)）。") }
    }
    func modbusTCPClearLog(_ id: UUID) throws {
        guard let srv = settings.modbusTCPServers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 Modbus TCP 工业联调服务器。")
        }
        try command("sysbus.\(srv.device) ClearLog")
    }
    func modbusTCPReset(_ id: UUID) throws {
        guard let srv = settings.modbusTCPServers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 Modbus TCP 工业联调服务器。")
        }
        try command("sysbus.\(srv.device) Reset")
    }
    internal func mountI2SControllers() throws {
        guard !settings.i2sControllers.isEmpty else { return }
        var definitions = [String]()
        var mappedI2S3 = false
        for ctrl in settings.i2sControllers {
            let cfg = try ctrl.config.checked()
            if cfg.bus == .i2s3 && !mappedI2S3 {
                mappedI2S3 = true
                definitions += [
                    "\(ctrl.device): Lab.XYDI2SController @ sysbus 0x40003C00",
                    "    IRQ -> nvic@51"
                ]
            } else {
                definitions.append("\(ctrl.device): Lab.XYDI2SController @ sysbus")
            }
        }
        try definitions.joined(separator: "\n").write(to: directory.appendingPathComponent("i2s.repl"), atomically: true, encoding: .utf8)
        try command("machine LoadPlatformDescription @i2s.repl")
        for ctrl in settings.i2sControllers {
            let cfg = try ctrl.config.checked()
            try command("sysbus.\(ctrl.device) ConfigureDefaults \"\(cfg.controllerName)\" \(cfg.bus.rawValue) \"\(cfg.mode.rawValue)\" \"\(cfg.standard.rawValue)\" \(cfg.dataFormat.rawValue) \(cfg.sampleRate.rawValue) \(cfg.mckEnabled ? "true" : "false") \(cfg.dmaEnabled ? "true" : "false") \"\(cfg.dmaMode.rawValue)\" \(cfg.dmaBufferAddress) \(cfg.dmaBufferFrames) \(cfg.autoStart ? "true" : "false")")
        }
    }
    func i2sSnapshot(_ id: UUID) throws -> I2SSnapshot {
        guard let ctrl = settings.i2sControllers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 I²S 音频控制器。")
        }
        let raw = try tagged("sysbus.\(ctrl.device) Snapshot", "I2S_")
        return try I2SSnapshot.parse(raw)
    }
    func i2sFirmwareDiagnostics(_ id: UUID) throws -> I2SFirmwareDiagnostics {
        guard let ctrl = settings.i2sControllers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 I²S 音频控制器。")
        }
        let raw = try tagged("sysbus.\(ctrl.device) FirmwareDiagnostics", "I2SFW_")
        return try I2SFirmwareDiagnostics.parse(raw)
    }
    func i2sStart(_ id: UUID) throws {
        guard let ctrl = settings.i2sControllers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 I²S 音频控制器。")
        }
        let res = try tagged("sysbus.\(ctrl.device) StartStream", "I2SACT_")
        guard res == "OK" else { throw LabFailure("启动 I²S 音频流失败（\(res)）。") }
    }
    func i2sStop(_ id: UUID) throws {
        guard let ctrl = settings.i2sControllers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 I²S 音频控制器。")
        }
        let res = try tagged("sysbus.\(ctrl.device) StopStream", "I2SACT_")
        guard res == "OK" else { throw LabFailure("停止 I²S 音频流失败（\(res)）。") }
    }
    func i2sSetSampleRate(_ id: UUID, sampleRate: I2SSampleRate) throws {
        guard let ctrl = settings.i2sControllers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 I²S 音频控制器。")
        }
        let res = try tagged("sysbus.\(ctrl.device) SetSampleRate \(sampleRate.rawValue)", "I2SACT_")
        guard res == "OK" else { throw LabFailure("设置 I²S 采样率失败（\(res)）。") }
    }
    func i2sSetDMA(_ id: UUID, enabled: Bool, mode: I2SDMAMode) throws {
        guard let ctrl = settings.i2sControllers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 I²S 音频控制器。")
        }
        let res = try tagged("sysbus.\(ctrl.device) SetDMAEnabled \(enabled ? "true" : "false") \"\(mode.rawValue)\"", "I2SACT_")
        guard res == "OK" else { throw LabFailure("配置 I²S DMA 模式失败（\(res)）。") }
    }
    func i2sTransferDMAHalf(_ id: UUID, isRx: Bool, tone: I2STestTone = .sine, freqHz: Int = 1000, amplitudePermille: Int = 800) throws {
        guard let ctrl = settings.i2sControllers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 I²S 音频控制器。")
        }
        guard (1...48000).contains(freqHz), (0...1000).contains(amplitudePermille) else {
            throw LabFailure("音频频率或幅值超出范围。")
        }
        let res = try tagged("sysbus.\(ctrl.device) TransferDMAHalf \(isRx ? "true" : "false") \"\(tone.rawValue)\" \(freqHz) \(amplitudePermille)", "I2SACT_")
        guard res == "OK" else { throw LabFailure("执行 I²S DMA 半缓冲传输失败（\(res)）。") }
    }
    func i2sPushTone(_ id: UUID, tone: I2STestTone = .sine, freqHz: Int = 1000, frames: Int = 128, amplitudePermille: Int = 800) throws {
        guard let ctrl = settings.i2sControllers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 I²S 音频控制器。")
        }
        guard (1...4096).contains(frames) else { throw LabFailure("推入音频帧数须在 1–4096 之间。") }
        let res = try tagged("sysbus.\(ctrl.device) PushTxTone \"\(tone.rawValue)\" \(freqHz) \(frames) \(amplitudePermille)", "I2SACT_")
        guard res == "OK" else { throw LabFailure("推入 I²S TX 音频帧失败（\(res)）。") }
    }
    func i2sInjectRxSamples(_ id: UUID, data: Data) throws {
        guard let ctrl = settings.i2sControllers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 I²S 音频控制器。")
        }
        guard data.count >= 4, data.count <= 4096, data.count.isMultiple(of: 4) else {
            throw LabFailure("注入的 PCM16 立体声数据长度须为 4 字节整数倍（4–4096 字节）。")
        }
        let hex = data.map { String(format: "%02X", $0) }.joined()
        let res = try tagged("sysbus.\(ctrl.device) InjectRxSamples \"\(hex)\"", "I2SACT_")
        guard res == "OK" else { throw LabFailure("注入 I²S RX 音频样本失败（\(res)）。") }
    }
    func i2sInjectFault(_ id: UUID, fault: I2SFaultType) throws {
        guard let ctrl = settings.i2sControllers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 I²S 音频控制器。")
        }
        let res = try tagged("sysbus.\(ctrl.device) InjectFault \"\(fault.rawValue)\"", "I2SACT_")
        guard res == "OK" else { throw LabFailure("注入 I²S 故障失败（\(res)）。") }
    }
    func i2sClearLog(_ id: UUID) throws {
        guard let ctrl = settings.i2sControllers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 I²S 音频控制器。")
        }
        try command("sysbus.\(ctrl.device) ClearLog")
    }
    func i2sReset(_ id: UUID) throws {
        guard let ctrl = settings.i2sControllers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 I²S 音频控制器。")
        }
        try command("sysbus.\(ctrl.device) Reset")
    }
    internal func mountINMP441Mics() throws {
        guard !settings.inmp441Mics.isEmpty else { return }
        var definitions = [String]()
        for mic in settings.inmp441Mics {
            _ = try mic.config.checked()
            definitions.append("\(mic.device): Lab.XYDINMP441 @ sysbus")
        }
        try definitions.joined(separator: "\n").write(to: directory.appendingPathComponent("inmp441.repl"), atomically: true, encoding: .utf8)
        try command("machine LoadPlatformDescription @inmp441.repl")
        for mic in settings.inmp441Mics {
            let cfg = try mic.config.checked()
            if let parentI2S = settings.i2sControllers.first(where: { $0.config.bus == cfg.bus }) {
                try command("sysbus.\(mic.device) AttachI2S sysbus.\(parentI2S.device)")
            }
            let splDeci = Int((cfg.splDb * 10.0).rounded())
            let gainDeci = Int((cfg.digitalGainDb * 10.0).rounded())
            try command("sysbus.\(mic.device) ConfigureDefaults \"\(cfg.micName)\" \(cfg.bus.rawValue) \"\(cfg.channel.rawValue)\" \"\(cfg.source.rawValue)\" \(splDeci) \(cfg.frequencyHz) \(cfg.secondaryFrequencyHz) \(gainDeci) \(cfg.noiseFloorEnabled ? "true" : "false") \(cfg.highPassEnabled ? "true" : "false") \(cfg.muted ? "true" : "false")")
        }
    }
    func inmp441Snapshot(_ id: UUID) throws -> INMP441Snapshot {
        guard let mic = settings.inmp441Mics.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 INMP441 数字麦克风。")
        }
        let raw = try tagged("sysbus.\(mic.device) Snapshot", "INMP441_")
        return try INMP441Snapshot.parse(raw)
    }
    func inmp441SetSource(_ id: UUID, source: INMP441SignalSource) throws {
        guard let mic = settings.inmp441Mics.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 INMP441 数字麦克风。")
        }
        let res = try tagged("sysbus.\(mic.device) SetSource \"\(source.rawValue)\"", "INMP441ACT_")
        guard res == "OK" else { throw LabFailure("切换 INMP441 声源失败（\(res)）。") }
    }
    func inmp441SetAcousticParams(_ id: UUID, splDb: Double, frequencyHz: Int, secondaryFrequencyHz: Int, digitalGainDb: Double) throws {
        guard let mic = settings.inmp441Mics.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 INMP441 数字麦克风。")
        }
        guard (30.0...125.0).contains(splDb), (60...15000).contains(frequencyHz), (60...15000).contains(secondaryFrequencyHz), (-12.0...24.0).contains(digitalGainDb) else {
            throw LabFailure("INMP441 声学参数超出允许范围。")
        }
        let splDeci = Int((splDb * 10.0).rounded())
        let gainDeci = Int((digitalGainDb * 10.0).rounded())
        let res = try tagged("sysbus.\(mic.device) SetAcousticParams \(splDeci) \(frequencyHz) \(secondaryFrequencyHz) \(gainDeci)", "INMP441ACT_")
        guard res == "OK" else { throw LabFailure("更新 INMP441 声学参数失败（\(res)）。") }
    }
    func inmp441SetMuted(_ id: UUID, muted: Bool) throws {
        guard let mic = settings.inmp441Mics.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 INMP441 数字麦克风。")
        }
        let res = try tagged("sysbus.\(mic.device) SetMuted \(muted ? "true" : "false")", "INMP441ACT_")
        guard res == "OK" else { throw LabFailure("切换 INMP441 静音状态失败（\(res)）。") }
    }
    func inmp441SetNoiseFloor(_ id: UUID, enabled: Bool, highPass: Bool) throws {
        guard let mic = settings.inmp441Mics.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 INMP441 数字麦克风。")
        }
        let res = try tagged("sysbus.\(mic.device) SetNoiseFloor \(enabled ? "true" : "false") \(highPass ? "true" : "false")", "INMP441ACT_")
        guard res == "OK" else { throw LabFailure("设置 INMP441 本底噪声与高通滤波失败（\(res)）。") }
    }
    func inmp441CaptureFrames(_ id: UUID, frames: Int = 256) throws {
        guard let mic = settings.inmp441Mics.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 INMP441 数字麦克风。")
        }
        guard (1...4096).contains(frames) else { throw LabFailure("采集帧数须在 1–4096 之间。") }
        let res = try tagged("sysbus.\(mic.device) CaptureFrames \(frames)", "INMP441ACT_")
        guard res == "OK" else { throw LabFailure("INMP441 采集推送音频帧失败（\(res)）。") }
    }
    func inmp441InjectClap(_ id: UUID, frames: Int = 128) throws {
        guard let mic = settings.inmp441Mics.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 INMP441 数字麦克风。")
        }
        guard (1...2048).contains(frames) else { throw LabFailure("拍手瞬态脉冲帧数须在 1–2048 之间。") }
        let res = try tagged("sysbus.\(mic.device) InjectClap \(frames)", "INMP441ACT_")
        guard res == "OK" else { throw LabFailure("INMP441 拍手脉冲注入失败（\(res)）。") }
    }
    func inmp441ClearLog(_ id: UUID) throws {
        guard let mic = settings.inmp441Mics.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 INMP441 数字麦克风。")
        }
        try command("sysbus.\(mic.device) ClearLog")
    }
    func inmp441Reset(_ id: UUID) throws {
        guard let mic = settings.inmp441Mics.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 INMP441 数字麦克风。")
        }
        try command("sysbus.\(mic.device) Reset")
    }
    internal func mountWM8978Codecs() throws {
        guard !settings.wm8978Codecs.isEmpty else { return }
        var definitions = [String]()
        for codec in settings.wm8978Codecs {
            let cfg = try codec.config.checked()
            definitions.append("\(codec.device): Lab.XYDWM8978 @ i2c2 \(cfg.i2cAddress)")
        }
        try definitions.joined(separator: "\n").write(to: directory.appendingPathComponent("wm8978.repl"), atomically: true, encoding: .utf8)
        try command("machine LoadPlatformDescription @wm8978.repl")
        for codec in settings.wm8978Codecs {
            let cfg = try codec.config.checked()
            if let parentI2S = settings.i2sControllers.first(where: { $0.config.bus == cfg.bus }) {
                try command("sysbus.i2c2.\(codec.device) AttachI2S sysbus.\(parentI2S.device)")
            }
            // Renode 1.17.1 的动态调用无法承载 20 个参数，音效分开设置。
            try command("sysbus.i2c2.\(codec.device) ConfigureDefaults \"\(cfg.codecName)\" \(cfg.bus.rawValue) \"\(cfg.audioFormat.rawValue)\" \(cfg.wordLength.rawValue) \(cfg.dacEnabled ? "true" : "false") \(cfg.adcEnabled ? "true" : "false") \(cfg.headphoneEnabled ? "true" : "false") \(cfg.speakerEnabled ? "true" : "false") \(cfg.headphoneVolume) \(cfg.speakerVolume) \(cfg.micGain) \"\(cfg.inputSource.rawValue)\" \(cfg.loopbackEnabled ? "true" : "false") \(cfg.muted ? "true" : "false")")
            try wm8978SetEffects(codec.id, eqBandDb: cfg.eqBandDb, threeDDepth: cfg.threeDDepth)
        }
    }
    func wm8978Snapshot(_ id: UUID) throws -> WM8978Snapshot {
        guard let codec = settings.wm8978Codecs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 WM8978 音频编解码器。")
        }
        let raw = try tagged("sysbus.i2c2.\(codec.device) Snapshot", "WM8978_")
        return try WM8978Snapshot.parse(raw)
    }
    func wm8978WriteRegister(_ id: UUID, register: Int, value: UInt16) throws {
        guard let codec = settings.wm8978Codecs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 WM8978 音频编解码器。")
        }
        guard (0..<58).contains(register) else {
            throw LabFailure("WM8978 寄存器地址须在 R0–R57 之间。")
        }
        let res = try tagged("sysbus.i2c2.\(codec.device) WriteRegister \(register) \(value & 0x1FF)", "WM8978ACT_")
        guard res == "OK" else { throw LabFailure("写入 WM8978 寄存器 R\(register) 失败（\(res)）。") }
    }
    func wm8978ReadRegister(_ id: UUID, register: Int) throws -> UInt16 {
        guard let codec = settings.wm8978Codecs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 WM8978 音频编解码器。")
        }
        guard (0..<58).contains(register) else {
            throw LabFailure("WM8978 寄存器地址须在 R0–R57 之间。")
        }
        let raw = try tagged("sysbus.i2c2.\(codec.device) ReadRegister \(register)", "WM8978REG_")
        guard let val = UInt16(raw, radix: 16) else {
            throw LabFailure("读取 WM8978 寄存器 R\(register) 格式无效（\(raw)）。")
        }
        return val & 0x1FF
    }
    func wm8978SetVolumes(_ id: UUID, headphoneVolume: Int, speakerVolume: Int, micGain: Int, muted: Bool) throws {
        guard let codec = settings.wm8978Codecs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 WM8978 音频编解码器。")
        }
        guard (0...63).contains(headphoneVolume), (0...63).contains(speakerVolume), (0...63).contains(micGain) else {
            throw LabFailure("WM8978 音量与增益步进须在 0–63 之间。")
        }
        let res = try tagged("sysbus.i2c2.\(codec.device) SetVolumes \(headphoneVolume) \(speakerVolume) \(micGain) \(muted ? "true" : "false")", "WM8978ACT_")
        guard res == "OK" else { throw LabFailure("更新 WM8978 音量与静音状态失败（\(res)）。") }
    }
    func wm8978SetPaths(_ id: UUID, dacEnabled: Bool, adcEnabled: Bool, headphoneEnabled: Bool, speakerEnabled: Bool, inputSource: WM8978InputSource, loopback: Bool) throws {
        guard let codec = settings.wm8978Codecs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 WM8978 音频编解码器。")
        }
        let res = try tagged("sysbus.i2c2.\(codec.device) SetPaths \(dacEnabled ? "true" : "false") \(adcEnabled ? "true" : "false") \(headphoneEnabled ? "true" : "false") \(speakerEnabled ? "true" : "false") \"\(inputSource.rawValue)\" \(loopback ? "true" : "false")", "WM8978ACT_")
        guard res == "OK" else { throw LabFailure("更新 WM8978 音频通路失败（\(res)）。") }
    }
    func wm8978SetEffects(_ id: UUID, eqBandDb: [Int], threeDDepth: Int) throws {
        guard let codec = settings.wm8978Codecs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 WM8978 音频编解码器。")
        }
        guard eqBandDb.count == 5, eqBandDb.allSatisfy({ (-12...12).contains($0) }), (0...15).contains(threeDDepth) else {
            throw LabFailure("WM8978 5 段 EQ (-12..12 dB) 或 3D 深度 (0..15) 超出范围。")
        }
        let res = try tagged("sysbus.i2c2.\(codec.device) SetEffects \(eqBandDb[0]) \(eqBandDb[1]) \(eqBandDb[2]) \(eqBandDb[3]) \(eqBandDb[4]) \(threeDDepth)", "WM8978ACT_")
        guard res == "OK" else { throw LabFailure("更新 WM8978 EQ/3D 音效失败（\(res)）。") }
    }
    func wm8978ProcessPlayback(_ id: UUID, frames: Int = 256, fallbackFreqHz: Int = 1000) throws {
        guard let codec = settings.wm8978Codecs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 WM8978 音频编解码器。")
        }
        guard (1...4096).contains(frames) else { throw LabFailure("播放帧数须在 1–4096 之间。") }
        let res = try tagged("sysbus.i2c2.\(codec.device) ProcessPlayback \(frames) \(fallbackFreqHz)", "WM8978ACT_")
        guard res == "OK" else { throw LabFailure("WM8978 DAC 播放处理失败（\(res)）。") }
    }
    func wm8978CaptureAdc(_ id: UUID, frames: Int = 256, freqHz: Int = 1000) throws {
        guard let codec = settings.wm8978Codecs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 WM8978 音频编解码器。")
        }
        guard (1...4096).contains(frames) else { throw LabFailure("录音帧数须在 1–4096 之间。") }
        let res = try tagged("sysbus.i2c2.\(codec.device) CaptureAdcFrames \(frames) \(freqHz)", "WM8978ACT_")
        guard res == "OK" else { throw LabFailure("WM8978 ADC 录音采集失败（\(res)）。") }
    }
    func wm8978ClearLog(_ id: UUID) throws {
        guard let codec = settings.wm8978Codecs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 WM8978 音频编解码器。")
        }
        try command("sysbus.i2c2.\(codec.device) ClearLog")
    }
    func wm8978Reset(_ id: UUID) throws {
        guard let codec = settings.wm8978Codecs.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 WM8978 音频编解码器。")
        }
        try command("sysbus.i2c2.\(codec.device) Reset")
    }
    internal func mountSpectrumAnalyzers() throws {
        guard !settings.spectrumAnalyzers.isEmpty else { return }
        var definitions = [String]()
        for spec in settings.spectrumAnalyzers {
            _ = try spec.config.checked()
            definitions.append("\(spec.device): Lab.XYDSpectrumAnalyzer @ sysbus")
        }
        try definitions.joined(separator: "\n").write(to: directory.appendingPathComponent("spectrum.repl"), atomically: true, encoding: .utf8)
        try command("machine LoadPlatformDescription @spectrum.repl")
        for spec in settings.spectrumAnalyzers {
            let cfg = try spec.config.checked()
            if let parentI2S = settings.i2sControllers.first(where: { $0.config.bus == cfg.i2sBus }) {
                try command("sysbus.\(spec.device) AttachI2S sysbus.\(parentI2S.device)")
            }
            let primDeci = Int((cfg.primaryFreqHz * 10.0).rounded())
            let secDeci = Int((cfg.secondaryFreqHz * 10.0).rounded())
            let noiseDb = Int(cfg.noiseFloorDb.rounded())
            try command("sysbus.\(spec.device) ConfigureDefaults \"\(cfg.analyzerName)\" \"\(cfg.source.rawValue)\" \(cfg.i2sBus.rawValue) \(cfg.fftSize.rawValue) \"\(cfg.windowFunction.rawValue)\" \(cfg.sampleRateHz) \(primDeci) \(secDeci) \(cfg.harmonicRatioPermille) \(noiseDb) \(cfg.peakHoldEnabled ? "true" : "false")")
        }
    }
    func spectrumSnapshot(_ id: UUID) throws -> SpectrumAnalyzerSnapshot {
        guard let spec = settings.spectrumAnalyzers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的频谱分析仪。")
        }
        let raw = try tagged("sysbus.\(spec.device) Snapshot", "SPEC_")
        return try SpectrumAnalyzerSnapshot.parse(raw)
    }
    func spectrumSetSource(_ id: UUID, source: SpectrumSignalSource, sampleRateHz: Int) throws {
        guard let spec = settings.spectrumAnalyzers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的频谱分析仪。")
        }
        guard (100...96_000).contains(sampleRateHz) else {
            throw LabFailure("频谱分析仪采样率须在 100–96,000 Hz 之间。")
        }
        let res = try tagged("sysbus.\(spec.device) SetSource \"\(source.rawValue)\" \(sampleRateHz)", "SPECACT_")
        guard res == "OK" else { throw LabFailure("切换频谱分析仪信号源失败（\(res)）。") }
    }
    func spectrumSetFFTConfig(_ id: UUID, fftSize: SpectrumFFTSize, window: SpectrumWindowFunction, peakHold: Bool) throws {
        guard let spec = settings.spectrumAnalyzers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的频谱分析仪。")
        }
        let res = try tagged("sysbus.\(spec.device) SetFFTConfig \(fftSize.rawValue) \"\(window.rawValue)\" \(peakHold ? "true" : "false")", "SPECACT_")
        guard res == "OK" else { throw LabFailure("更新频谱分析仪 FFT 配置失败（\(res)）。") }
    }
    func spectrumSetTestSignal(_ id: UUID, primaryFreqHz: Double, secondaryFreqHz: Double, harmonicRatioPermille: Int, noiseFloorDb: Double) throws {
        guard let spec = settings.spectrumAnalyzers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的频谱分析仪。")
        }
        guard (0...1000).contains(harmonicRatioPermille), (-120.0 ... -20.0).contains(noiseFloorDb) else {
            throw LabFailure("频谱分析仪测试信号参数超出范围。")
        }
        let primDeci = Int((primaryFreqHz * 10.0).rounded())
        let secDeci = Int((secondaryFreqHz * 10.0).rounded())
        let noiseDb = Int(noiseFloorDb.rounded())
        let res = try tagged("sysbus.\(spec.device) SetTestSignal \(primDeci) \(secDeci) \(harmonicRatioPermille) \(noiseDb)", "SPECACT_")
        guard res == "OK" else { throw LabFailure("更新频谱分析仪测试信号失败（\(res)）。") }
    }
    func spectrumAnalyzeFrame(_ id: UUID) throws {
        guard let spec = settings.spectrumAnalyzers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的频谱分析仪。")
        }
        let res = try tagged("sysbus.\(spec.device) AnalyzeFrame", "SPECACT_")
        guard res == "OK" else { throw LabFailure("执行单帧 FFT 分析失败（\(res)）。") }
    }
    func spectrumAnalyzeCustomPCM16(_ id: UUID, samples: [Int16]) throws {
        guard let spec = settings.spectrumAnalyzers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的频谱分析仪。")
        }
        guard !samples.isEmpty, samples.count <= 2048 else {
            throw LabFailure("自定义 PCM16 样本长度须在 1–2048 之间。")
        }
        var bytes = Data(capacity: samples.count * 2)
        for s in samples {
            let u = UInt16(bitPattern: s)
            bytes.append(UInt8(u & 0xFF))
            bytes.append(UInt8((u >> 8) & 0xFF))
        }
        let hex = bytes.map { String(format: "%02X", $0) }.joined()
        let res = try tagged("sysbus.\(spec.device) AnalyzeCustomHex \"\(hex)\"", "SPECACT_")
        guard res == "OK" else { throw LabFailure("自定义样本 FFT 分析失败（\(res)）。") }
    }
    func spectrumClearPeakHold(_ id: UUID) throws {
        guard let spec = settings.spectrumAnalyzers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的频谱分析仪。")
        }
        try command("sysbus.\(spec.device) ClearPeakHold")
    }
    func spectrumClearLog(_ id: UUID) throws {
        guard let spec = settings.spectrumAnalyzers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的频谱分析仪。")
        }
        try command("sysbus.\(spec.device) ClearLog")
    }
    func spectrumReset(_ id: UUID) throws {
        guard let spec = settings.spectrumAnalyzers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的频谱分析仪。")
        }
        try command("sysbus.\(spec.device) Reset")
    }
    func dcPowerSupplySnapshot(_ id: UUID) throws -> DCPowerSupplySnapshot {
        guard let psu = settings.dcPowerSupplies.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的可调直流电源。")
        }
        let raw = try tagged("sysbus.\(psu.device) Snapshot", "PSU_")
        return try DCPowerSupplySnapshot.parse(raw)
    }
    func dcPowerSupplySetVoltage(_ id: UUID, millivolts: Int) throws {
        guard let psu = settings.dcPowerSupplies.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的可调直流电源。")
        }
        guard (0...30_000).contains(millivolts) else {
            throw LabFailure("设定电压须在 0–30.0 V (0–30000 mV) 之间。")
        }
        try command("sysbus.\(psu.device) SetVoltageMV \(millivolts)")
    }
    func dcPowerSupplySetCurrentLimit(_ id: UUID, milliamps: Int) throws {
        guard let psu = settings.dcPowerSupplies.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的可调直流电源。")
        }
        guard (50...5_000).contains(milliamps) else {
            throw LabFailure("限流阈值须在 50–5,000 mA 之间。")
        }
        try command("sysbus.\(psu.device) SetCurrentLimitMA \(milliamps)")
    }
    func dcPowerSupplySetOutput(_ id: UUID, enabled: Bool) throws {
        guard let psu = settings.dcPowerSupplies.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的可调直流电源。")
        }
        try command("sysbus.\(psu.device) SetOutputEnabled \(enabled ? "true" : "false")")
    }
    func dcPowerSupplySetOCP(_ id: UUID, enabled: Bool) throws {
        guard let psu = settings.dcPowerSupplies.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的可调直流电源。")
        }
        try command("sysbus.\(psu.device) SetOCPEnabled \(enabled ? "true" : "false")")
    }
    func dcPowerSupplyClearOCP(_ id: UUID) throws {
        guard let psu = settings.dcPowerSupplies.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的可调直流电源。")
        }
        try command("sysbus.\(psu.device) ClearOCP")
    }
    func dcPowerSupplySetBenchLoad(_ id: UUID, milliamps: Int) throws {
        guard let psu = settings.dcPowerSupplies.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的可调直流电源。")
        }
        guard (0...10_000).contains(milliamps) else {
            throw LabFailure("虚拟负载电流须在 0–10,000 mA 之间。")
        }
        try command("sysbus.\(psu.device) SetBenchLoadMA \(milliamps)")
    }
    func dcPowerSupplyStep(_ id: UUID, milliseconds: Int) throws {
        guard let psu = settings.dcPowerSupplies.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的可调直流电源。")
        }
        guard (1...10_000).contains(milliseconds) else {
            throw LabFailure("电源步进时间须在 1–10,000 ms 之间。")
        }
        try command("sysbus.\(psu.device) StepMS \(milliseconds)")
    }
    func dcPowerSupplyReset(_ id: UUID) throws {
        guard let psu = settings.dcPowerSupplies.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的可调直流电源。")
        }
        try command("sysbus.\(psu.device) Reset")
    }
    func motorEncoderSnapshot(_ id: UUID) throws -> MotorEncoderSnapshot {
        guard let enc = settings.motorEncoders.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的电机编码器/霍尔传感器。")
        }
        let raw = try tagged("sysbus.\(enc.device) Snapshot", "MENC_")
        return try MotorEncoderSnapshot.parse(raw)
    }
    func motorEncoderPulseSteps(_ id: UUID, steps: Int) throws {
        guard let enc = settings.motorEncoders.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的电机编码器/霍尔传感器。")
        }
        guard (-200...200).contains(steps), steps != 0 else {
            throw LabFailure("手动步进脉冲数须在 ±1–200 之间。")
        }
        try command("sysbus.\(enc.device) PulseSteps \(steps)")
    }
    func motorEncoderReset(_ id: UUID) throws {
        guard let enc = settings.motorEncoders.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的电机编码器/霍尔传感器。")
        }
        try command("sysbus.\(enc.device) Reset")
    }
    func dcMotorSnapshot(_ id: UUID) throws -> DCMotorSnapshot {
        guard let motor = settings.dcMotors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的直流减速电机。")
        }
        let raw = try tagged("sysbus.\(motor.device) Snapshot", "DCMOTOR_")
        return try DCMotorSnapshot.parse(raw)
    }
    func dcMotorSetLoad(_ id: UUID, loadTorqueMilliNm: Int) throws {
        guard let motor = settings.dcMotors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的直流减速电机。")
        }
        guard (0...10_000).contains(loadTorqueMilliNm) else {
            throw LabFailure("外部负载扭矩须在 0–10,000 mN·m 之间。")
        }
        try command("sysbus.\(motor.device) SetLoadTorqueMilliNm \(loadTorqueMilliNm)")
    }
    func dcMotorSetStalled(_ id: UUID, stalled: Bool) throws {
        guard let motor = settings.dcMotors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的直流减速电机。")
        }
        try command("sysbus.\(motor.device) SetStalled \(stalled ? "true" : "false")")
    }
    func dcMotorStep(_ id: UUID, milliseconds: Int) throws {
        guard let motor = settings.dcMotors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的直流减速电机。")
        }
        guard (1...10_000).contains(milliseconds) else {
            throw LabFailure("电机步进时间须在 1–10,000 ms 之间。")
        }
        try command("sysbus.\(motor.device) StepMS \(milliseconds)")
    }
    func dcMotorReset(_ id: UUID) throws {
        guard let motor = settings.dcMotors.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的直流减速电机。")
        }
        try command("sysbus.\(motor.device) Reset")
    }
    func tb6612Snapshot(_ id: UUID) throws -> TB6612Snapshot {
        guard let driver = settings.tb6612Drivers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 TB6612FNG 电机驱动器。")
        }
        let raw = try tagged("sysbus.\(driver.device) Snapshot", "TB6612_")
        return try TB6612Snapshot.parse(raw)
    }
    func tb6612SetSupply(_ id: UUID, millivolts: Int) throws {
        guard let driver = settings.tb6612Drivers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 TB6612FNG 电机驱动器。")
        }
        guard (2_500...15_000).contains(millivolts) else {
            throw LabFailure("TB6612FNG 电机供电电压须在 2.5–15.0 V (2500–15000 mV) 之间。")
        }
        try command("sysbus.\(driver.device) SetSupplyMV \(millivolts)")
    }
    func tb6612SetStandbyOverride(_ id: UUID, state: Int) throws {
        guard let driver = settings.tb6612Drivers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 TB6612FNG 电机驱动器。")
        }
        try command("sysbus.\(driver.device) SetStandbyOverride \(state)")
    }
    func tb6612SetChannelOverride(_ id: UUID, channel: Int, mode: String, dutyPermille: Int) throws {
        guard let driver = settings.tb6612Drivers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 TB6612FNG 电机驱动器。")
        }
        guard channel == 0 || channel == 1 else {
            throw LabFailure("TB6612FNG 仅支持通道 A (0) 与通道 B (1)。")
        }
        guard (0...1000).contains(dutyPermille) else {
            throw LabFailure("PWM 占空比须在 0–1000‰ 之间。")
        }
        try command("sysbus.\(driver.device) SetChannelOverride \(channel) \"\(mode)\" \(dutyPermille)")
    }
    func tb6612Reset(_ id: UUID) throws {
        guard let driver = settings.tb6612Drivers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 TB6612FNG 电机驱动器。")
        }
        try command("sysbus.\(driver.device) Reset")
    }
    func canSnapshot(_ id: UUID) throws -> CANControllerSnapshot {
        guard let mod = settings.canTransceivers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 CAN 收发器。")
        }
        let raw = try tagged("sysbus.\(mod.controllerDevice) Snapshot", "CAN_")
        return try CANControllerSnapshot.parse(raw)
    }
    func canInjectFrame(_ id: UUID, identifier: UInt32, extended: Bool, remote: Bool = false, data: Data) throws {
        guard let mod = settings.canTransceivers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 CAN 收发器。")
        }
        guard data.count <= 8 else { throw LabFailure("经典 CAN 2.0 报文数据长度最多 8 字节。") }
        let maskedId = extended ? (identifier & 0x1FFFFFFF) : (identifier & 0x7FF)
        let hexText = data.isEmpty ? "-" : data.map { String(format: "%02X", $0) }.joined()
        try command("sysbus.\(mod.busDevice) InjectFrame \(maskedId) \(extended ? "true" : "false") \(remote ? "true" : "false") \"\(hexText)\"")
    }
    func canSetMode(_ id: UUID, mode: CANTransceiverMode) throws {
        guard let mod = settings.canTransceivers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 CAN 收发器。")
        }
        try command("sysbus.\(mod.controllerDevice) SetTransceiverMode \"\(mode.rawValue)\"")
    }
    func canReset(_ id: UUID) throws {
        guard let mod = settings.canTransceivers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 CAN 收发器。")
        }
        try command("sysbus.\(mod.controllerDevice) Reset")
    }
    func canBusSnapshot(_ id: UUID) throws -> CANBusSnapshot {
        guard let mod = settings.canTransceivers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 CAN 收发器。")
        }
        let raw = try tagged("sysbus.\(mod.busDevice) Snapshot", "CANBUS_")
        return try CANBusSnapshot.parse(raw)
    }
    func canBusSetTimedArbitration(_ id: UUID, enabled: Bool, windowUS: Int = 20) throws {
        guard let mod = settings.canTransceivers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 CAN 收发器。")
        }
        guard (1...5000).contains(windowUS) else { throw LabFailure("CAN 仲裁收集窗口须在 1–5000 µs 之间。") }
        try command("sysbus.\(mod.busDevice) SetTimedArbitration \(enabled ? "true" : "false") \(windowUS)")
    }
    func canBusReverseControllerOrder(_ id: UUID) throws {
        guard let mod = settings.canTransceivers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 CAN 收发器。")
        }
        try command("sysbus.\(mod.busDevice) ReverseControllerOrder")
    }
    func canBusInjectFault(_ id: UUID, errorType: CANErrorType, repeatCount: Int = 1, targetController: Int = 0) throws {
        guard let mod = settings.canTransceivers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 CAN 收发器。")
        }
        guard errorType != .none && errorType != .ack else {
            throw LabFailure("总线错误注入须指定非 ACK 帧错误（stuff/form/bitRecessive/bitDominant/crc）。")
        }
        guard (0...100).contains(repeatCount), (0...2).contains(targetController) else {
            throw LabFailure("总线错误注入次数须在 0–100（0 表示持续），目标控制器须为 0/1/2。")
        }
        try command("sysbus.\(mod.busDevice) InjectBusFault \"\(errorType.rawValue)\" \(repeatCount) \(targetController)")
    }
    func canBusClearFault(_ id: UUID) throws {
        guard let mod = settings.canTransceivers.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 CAN 收发器。")
        }
        try command("sysbus.\(mod.busDevice) ClearBusFault")
    }
    func modbusSlaveSnapshot(_ id: UUID) throws -> ModbusSlaveSnapshot {
        guard let mod = settings.modbusSlaves.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 Modbus RTU 从站。")
        }
        let raw = try tagged("sysbus.\(mod.device) Snapshot", "MODBUS_")
        return try ModbusSlaveSnapshot.parse(raw)
    }
    func setModbusEnvironment(_ id: UUID, temperatureDeciC: Int, humidityDeciRH: Int) throws {
        guard let mod = settings.modbusSlaves.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 Modbus RTU 从站。")
        }
        guard (-400...1250).contains(temperatureDeciC), (0...1000).contains(humidityDeciRH) else {
            throw LabFailure("温湿度超出变送器量程（-40.0–125.0 °C / 0.0–100.0%RH）。")
        }
        try command("sysbus.\(mod.device) SetEnvironment \(temperatureDeciC) \(humidityDeciRH)")
    }
    func setModbusRegister(_ id: UUID, address: Int, value: UInt16) throws {
        guard let mod = settings.modbusSlaves.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 Modbus RTU 从站。")
        }
        guard (0..<16).contains(address) else { throw LabFailure("寄存器地址须在 0x0000–0x000F 之间。") }
        if address == 2 { guard (1...247).contains(Int(value)) else { throw LabFailure("从站地址须在 1–247 之间。") } }
        try command("sysbus.\(mod.device) SetRegister \(address) \(value)")
    }
    func rs485Snapshot(_ id: UUID) throws -> RS485Snapshot {
        guard let mod = settings.rs485.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 RS485 收发器。")
        }
        let raw = try tagged("sysbus.\(mod.device) Snapshot", "RS485_")
        return try RS485Snapshot.parse(raw)
    }
    func rs485Inject(_ id: UUID, data: Data) throws {
        guard let mod = settings.rs485.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 RS485 收发器。")
        }
        guard !data.isEmpty, data.count <= 4096 else {
            throw LabFailure("RS485 注入数据长度须在 1–4,096 字节之间。")
        }
        let hexText = data.map { String(format: "%02X", $0) }.joined()
        try command("sysbus.\(mod.device) InjectBus \"\(hexText)\"")
    }
    func rs485Reset(_ id: UUID) throws {
        guard let mod = settings.rs485.first(where: { $0.id == id }) else {
            throw LabFailure("未找到已接入的 RS485 收发器。")
        }
        try command("sysbus.\(mod.device) Reset")
    }
    private var backupFile:URL? { settings.storage?.appendingPathComponent("backup.json") }
    internal func saveBackup()throws{
        guard let file=backupFile,settings.battery else{return}
        if running {try pause()}
        let words=try readWords((0..<20).map{0x40002850+UInt32($0*4)})
        let r=try readWords([0x40002800,0x40002804,0x40002808,0x40023870])
        let clock=BackupClock(registers:words,domain:r[3],calendarAtStop:BackupClock.decode(r[0],r[1],format12:r[2]&64 != 0),stopped:Date())
        try JSONEncoder().encode(clock).write(to:file,options:.atomic)
    }
    internal func restoreBackup()throws{
        guard let file=backupFile,settings.battery,let bytes=try? Data(contentsOf:file) else{return}
        let clock=try? JSONDecoder().decode(BackupClock.self,from:bytes)
        let words=clock?.registers ?? ((try? JSONDecoder().decode([UInt32].self,from:bytes)) ?? [])
        guard words.count==20 else{return}
        if let clock,let (tr,dr)=clock.now(){
            try command("sysbus WriteDoubleWord 0x40023870 \(hex(clock.domain & 0x8305))")
            try command("sysbus WriteDoubleWord 0x40002824 0xCA; sysbus WriteDoubleWord 0x40002824 0x53; sysbus WriteDoubleWord 0x4000280C 0x80")
            try command("sysbus WriteDoubleWord 0x40002800 \(hex(tr)); sysbus WriteDoubleWord 0x40002804 \(hex(dr))")
            try command("sysbus WriteDoubleWord 0x4000280C 0; sysbus WriteDoubleWord 0x40002824 0xFF")
        }
        for (i,w) in words.enumerated() where w != 0 { try command("sysbus WriteDoubleWord \(hex(0x40002850+UInt32(i*4))) \(hex(w))") }
    }
}

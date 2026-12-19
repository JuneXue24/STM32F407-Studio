import AppKit
import LabCore
import SwiftUI
import UniformTypeIdentifiers

extension LabModel {
    static let localMedia = FileManager.default.urls(for: .applicationSupportDirectory,in: .userDomainMask)[0]
        .appendingPathComponent("lab.xyd.stm32virtuallab/Media",isDirectory:true)
    var mediaFolder: URL {
        guard let url = projectURL else { return Self.localMedia }
        return url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + ".media", isDirectory: true)
    }
    var options: BoardOptions {
        var v = BoardOptions()
        v.eepromAddress = eepromAddress
        v.eepromDelay = eepromDelay
        v.eepromWPHigh = eepromWPHigh
        v.norWPLow = norWPLow
        v.norModel = norModel
        v.sdCapacity = sdCapacity
        v.storage = mediaFolder; v.boot = boot; v.battery = battery; v.inserted = cardInserted; v.rom = romURL; v.cardSPI=cardSPI
        v.i2cAddress = modules.first(where:{$0.kind == .i2c && $0.enabled})?.address
        v.spiModule = modules.contains(where:{$0.kind == .spi && $0.enabled})
        v.lessonClock=lessonClock
        v.lessons=modules.compactMap{m in guard m.enabled,let kind=m.kind.lesson,let config=m.lesson else{return nil};return LessonAttachment(id:m.id,kind:kind,config:config)}
        v.rs485=modules.compactMap{m in guard m.enabled,m.kind == .rs485 else{return nil};return RS485Attachment(id:m.id,config:m.rs485 ?? RS485Configuration())}
        v.modbusSlaves=modules.compactMap{m in guard m.enabled,m.kind == .modbusTempHumidity else{return nil};return ModbusSlaveAttachment(id:m.id,config:m.modbusSlave ?? ModbusSlaveConfiguration())}
        v.usbRS485Masters=modules.compactMap{m in guard m.enabled,m.kind == .usbRS485 else{return nil};return USBRS485Attachment(id:m.id,config:m.usbRS485 ?? USBRS485Configuration())}
        v.canTransceivers=modules.compactMap{m in guard m.enabled,m.kind == .canTransceiver else{return nil};return CANAttachment(id:m.id,config:m.can ?? CANConfiguration())}
        v.usbCANAdapters=modules.compactMap{m in guard m.enabled,m.kind == .usbCAN else{return nil};return USBCANAttachment(id:m.id,config:m.usbCAN ?? USBCANConfiguration())}
        v.virtualCANNodes=modules.compactMap{m in guard m.enabled,m.kind == .virtualCANNode else{return nil};return VirtualCANNodeAttachment(id:m.id,config:m.canNode ?? VirtualCANNodeConfiguration())}
        v.tmp102Sensors=modules.compactMap{m in guard m.enabled,m.kind == .tmp102 else{return nil};return TMP102Attachment(id:m.id,config:m.tmp102 ?? TMP102Configuration())}
        v.ina180Sensors=modules.compactMap{m in guard m.enabled,m.kind == .ina180 else{return nil};return INA180Attachment(id:m.id,config:m.ina180 ?? INA180Configuration())}
        v.ina219Sensors=modules.compactMap{m in guard m.enabled,m.kind == .ina219 else{return nil};return INA219Attachment(id:m.id,config:m.ina219 ?? INA219Configuration())}
        v.adxl345Sensors=modules.compactMap{m in guard m.enabled,m.kind == .adxl345 else{return nil};return ADXL345Attachment(id:m.id,config:m.adxl345 ?? ADXL345Configuration())}
        v.mpu6050Sensors=modules.compactMap{m in guard m.enabled,m.kind == .mpu6050 else{return nil};return MPU6050Attachment(id:m.id,config:m.mpu6050 ?? MPU6050Configuration())}
        v.voltageDividers=modules.compactMap{m in guard m.enabled,m.kind == .voltageDivider else{return nil};return VoltageDividerAttachment(id:m.id,config:m.voltageDivider ?? VoltageDividerConfiguration())}
        v.tb6612Drivers=modules.compactMap{m in guard m.enabled,m.kind == .tb6612fng else{return nil};return TB6612Attachment(id:m.id,config:m.tb6612 ?? TB6612Configuration())}
        v.dcMotors=modules.compactMap{m in guard m.enabled,m.kind == .dcGearedMotor else{return nil};return DCMotorAttachment(id:m.id,config:m.dcMotor ?? DCMotorConfiguration())}
        v.motorEncoders=modules.compactMap{m in guard m.enabled,m.kind == .motorEncoder else{return nil};return MotorEncoderAttachment(id:m.id,config:m.motorEncoder ?? MotorEncoderConfiguration())}
        v.dcPowerSupplies=modules.compactMap{m in guard m.enabled,m.kind == .dcPowerSupply else{return nil};return DCPowerSupplyAttachment(id:m.id,config:m.dcPowerSupply ?? DCPowerSupplyConfiguration())}
        v.motorBenches=modules.compactMap{m in guard m.enabled,m.kind == .motorBench else{return nil};return MotorBenchAttachment(id:m.id,config:m.motorBench ?? MotorBenchConfiguration())}
        v.externalSRAMs=modules.compactMap{m in guard m.enabled,m.kind == .externalSRAM else{return nil};return ExternalSRAMAttachment(id:m.id,config:m.externalSRAM ?? ExternalSRAMConfiguration())}
        v.usbFlashDrives=modules.compactMap{m in guard m.enabled,m.kind == .usbFlashDrive else{return nil};return USBFlashDriveAttachment(id:m.id,config:m.usbFlashDrive ?? USBFlashDriveConfiguration())}
        v.powerCutControllers=modules.compactMap{m in guard m.enabled,m.kind == .powerCutController else{return nil};return PowerCutAttachment(id:m.id,config:m.powerCut ?? PowerCutConfiguration())}
        v.w5500Modules=modules.compactMap{m in guard m.enabled,m.kind == .w5500 else{return nil};return W5500Attachment(id:m.id,config:m.w5500 ?? W5500Configuration())}
        v.ethernetPHYs=modules.compactMap{m in guard m.enabled,m.kind == .ethernetPHY else{return nil};return EthernetPHYAttachment(id:m.id,name:m.name,config:m.ethernetPHY ?? EthernetPHYConfiguration())}
        v.virtualSwitches=modules.compactMap{m in guard m.enabled,m.kind == .virtualSwitch else{return nil};return VirtualSwitchAttachment(id:m.id,name:m.name,config:m.virtualSwitch ?? VirtualSwitchConfiguration())}
        v.networkAssistants=modules.compactMap{m in guard m.enabled,m.kind == .networkAssistant else{return nil};return NetworkAssistantAttachment(id:m.id,name:m.name,config:m.networkAssistant ?? NetworkAssistantConfiguration())}
        v.mqttLabs=modules.compactMap{m in guard m.enabled,m.kind == .mqttLab else{return nil};return MQTTAttachment(id:m.id,name:m.name,config:m.mqttLab ?? MQTTConfiguration())}
        v.modbusTCPServers=modules.compactMap{m in guard m.enabled,m.kind == .modbusTCP else{return nil};return ModbusTCPAttachment(id:m.id,name:m.name,config:m.modbusTCP ?? ModbusTCPConfiguration())}
        v.i2sControllers=modules.compactMap{m in guard m.enabled,m.kind == .i2sController else{return nil};return I2SAttachment(id:m.id,name:m.name,config:m.i2sController ?? I2SConfiguration())}
        v.inmp441Mics=modules.compactMap{m in guard m.enabled,m.kind == .inmp441 else{return nil};return INMP441Attachment(id:m.id,name:m.name,config:m.inmp441 ?? INMP441Configuration())}
        v.wm8978Codecs=modules.compactMap{m in guard m.enabled,m.kind == .wm8978 else{return nil};return WM8978Attachment(id:m.id,name:m.name,config:m.wm8978 ?? WM8978Configuration())}
        v.spectrumAnalyzers=modules.compactMap{m in guard m.enabled,m.kind == .spectrumAnalyzer else{return nil};return SpectrumAnalyzerAttachment(id:m.id,name:m.name,config:m.spectrumAnalyzer ?? SpectrumAnalyzerConfiguration())}
        return v
    }
    @discardableResult func setModules(_ candidate:[ModuleSpec])->Bool {
        guard !available,!busy else { report(LabFailure("请先停止仿真，再修改模块接线。")); return false }
        guard recoveryError == nil else { return false }
        do {let checked = try WiringValidator.validate(candidate)
            if projectURL == nil { try ModuleMigration.save(checked, defaults: .standard) }
            modules = checked
            runtime = ModuleRuntimeState()
            dismissError()
            return true
        } catch {report(error);return false}
    }
    func repairModules(export: Bool) {
        let defaults = UserDefaults.standard
        let key = defaults.object(forKey: ModuleMigration.current) == nil ? ModuleMigration.legacy : ModuleMigration.current
        do {
            if export {
                let save = NSSavePanel()
                save.nameFieldStringValue = "modules-original.json"
                if save.runModal() == .OK, let url = save.url, let data = defaults.data(forKey: key) {
                    try data.write(to: url, options: .atomic)
                }
            } else {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.json]
                guard panel.runModal() == .OK, let url = panel.url else { return }
                modules = try ModuleMigration.repair(Data(contentsOf: url), defaults: defaults)
                runtime = ModuleRuntimeState()
                recoveryError = nil
                dismissError()
            }
        } catch { report(error) }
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
    func chooseROM() {
        let panel=NSOpenPanel();panel.title="选择 STM32F407 系统引导 ROM 原始镜像"
        if panel.runModal() == .OK {romURL=panel.url}
    }
    func cardFile(export:Bool) {
        guard !available,!busy else{return}
        let fm = FileManager.default
        let image = mediaFolder.appendingPathComponent(sdCapacity.imageFilename)
        do {
            if export {
                if !fm.fileExists(atPath: image.path) {
                    try FatFsImageBuilder.createImage(at: image, capacity: sdCapacity)
                }
                let save=NSSavePanel();save.nameFieldStringValue=sdCapacity.imageFilename
                guard save.runModal() == .OK,let url=save.url else{return}
                if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
                try fm.copyItem(at: image, to: url)
            } else {
                let open=NSOpenPanel();open.title="选择 microSD 卡镜像，复制为当前虚拟卡";guard open.runModal() == .OK,let url=open.url else{return}
                let rawSize = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
                let n = UInt64(max(0, rawSize))
                guard n>=MicroSDCapacity.minCustomImageBytes,n<=MicroSDCapacity.maxCustomImageBytes,n%512==0 else{
                    throw LabFailure("镜像须以 512 字节对齐，容量 512 KiB–32 GiB。")
                }
                try fm.createDirectory(at:mediaFolder,withIntermediateDirectories:true)
                if fm.fileExists(atPath: image.path) { try fm.removeItem(at: image) }
                try fm.copyItem(at: url, to: image)
                mediaRevision += 1
            }
        }catch{report(error)}
    }
    func reformatSDCard() {
        guard !available, !busy else { return }
        let image = mediaFolder.appendingPathComponent(sdCapacity.imageFilename)
        do {
            try FatFsImageBuilder.createImage(at: image, capacity: sdCapacity)
            mediaRevision += 1
            dismissError()
        } catch { report(error) }
    }
    func inspectLocalFatFs() throws -> FatFsReport {
        let fm = FileManager.default
        let image = mediaFolder.appendingPathComponent(sdCapacity.imageFilename)
        if !fm.fileExists(atPath: image.path) {
            try FatFsImageBuilder.createImage(at: image, capacity: sdCapacity)
        }
        return try FatFsValidator.inspect(url: image)
    }
    func writeSDTestFile(name: String, content: Data) throws -> FatFsReport {
        guard !available, !busy else { throw LabFailure("请先停止仿真再离线写入测试文件。") }
        let fm = FileManager.default
        let image = mediaFolder.appendingPathComponent(sdCapacity.imageFilename)
        if !fm.fileExists(atPath: image.path) {
            try FatFsImageBuilder.createImage(at: image, capacity: sdCapacity)
        }
        try FatFsValidator.writeTestFile(url: image, name: name, content: content)
        mediaRevision += 1
        return try FatFsValidator.inspect(url: image)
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


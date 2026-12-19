import Foundation

extension BoardOptions {
    /// 工作台和联合回归共用映射。传入已经 WiringValidator 校验的机架，保留设备 UUID。
    package mutating func attachModules(_ modules: [ModuleSpec]) {
        self.i2cAddress = modules.first(where:{$0.kind == .i2c && $0.enabled})?.address
        self.spiModule = modules.contains(where:{$0.kind == .spi && $0.enabled})
        self.lessons=modules.compactMap{m in guard m.enabled,let kind=m.kind.lesson,let config=m.lesson else{return nil};return LessonAttachment(id:m.id,kind:kind,config:config)}
        self.rs485=modules.compactMap{m in guard m.enabled,m.kind == .rs485 else{return nil};return RS485Attachment(id:m.id,config:m.rs485 ?? RS485Configuration())}
        self.modbusSlaves=modules.compactMap{m in guard m.enabled,m.kind == .modbusTempHumidity else{return nil};return ModbusSlaveAttachment(id:m.id,config:m.modbusSlave ?? ModbusSlaveConfiguration())}
        self.usbRS485Masters=modules.compactMap{m in guard m.enabled,m.kind == .usbRS485 else{return nil};return USBRS485Attachment(id:m.id,config:m.usbRS485 ?? USBRS485Configuration())}
        self.canTransceivers=modules.compactMap{m in guard m.enabled,m.kind == .canTransceiver else{return nil};return CANAttachment(id:m.id,config:m.can ?? CANConfiguration())}
        self.usbCANAdapters=modules.compactMap{m in guard m.enabled,m.kind == .usbCAN else{return nil};return USBCANAttachment(id:m.id,config:m.usbCAN ?? USBCANConfiguration())}
        self.virtualCANNodes=modules.compactMap{m in guard m.enabled,m.kind == .virtualCANNode else{return nil};return VirtualCANNodeAttachment(id:m.id,config:m.canNode ?? VirtualCANNodeConfiguration())}
        self.tmp102Sensors=modules.compactMap{m in guard m.enabled,m.kind == .tmp102 else{return nil};return TMP102Attachment(id:m.id,config:m.tmp102 ?? TMP102Configuration())}
        self.ina180Sensors=modules.compactMap{m in guard m.enabled,m.kind == .ina180 else{return nil};return INA180Attachment(id:m.id,config:m.ina180 ?? INA180Configuration())}
        self.ina219Sensors=modules.compactMap{m in guard m.enabled,m.kind == .ina219 else{return nil};return INA219Attachment(id:m.id,config:m.ina219 ?? INA219Configuration())}
        self.adxl345Sensors=modules.compactMap{m in guard m.enabled,m.kind == .adxl345 else{return nil};return ADXL345Attachment(id:m.id,config:m.adxl345 ?? ADXL345Configuration())}
        self.mpu6050Sensors=modules.compactMap{m in guard m.enabled,m.kind == .mpu6050 else{return nil};return MPU6050Attachment(id:m.id,config:m.mpu6050 ?? MPU6050Configuration())}
        self.voltageDividers=modules.compactMap{m in guard m.enabled,m.kind == .voltageDivider else{return nil};return VoltageDividerAttachment(id:m.id,config:m.voltageDivider ?? VoltageDividerConfiguration())}
        self.tb6612Drivers=modules.compactMap{m in guard m.enabled,m.kind == .tb6612fng else{return nil};return TB6612Attachment(id:m.id,config:m.tb6612 ?? TB6612Configuration())}
        self.dcMotors=modules.compactMap{m in guard m.enabled,m.kind == .dcGearedMotor else{return nil};return DCMotorAttachment(id:m.id,config:m.dcMotor ?? DCMotorConfiguration())}
        self.motorEncoders=modules.compactMap{m in guard m.enabled,m.kind == .motorEncoder else{return nil};return MotorEncoderAttachment(id:m.id,config:m.motorEncoder ?? MotorEncoderConfiguration())}
        self.dcPowerSupplies=modules.compactMap{m in guard m.enabled,m.kind == .dcPowerSupply else{return nil};return DCPowerSupplyAttachment(id:m.id,config:m.dcPowerSupply ?? DCPowerSupplyConfiguration())}
        self.motorBenches=modules.compactMap{m in guard m.enabled,m.kind == .motorBench else{return nil};return MotorBenchAttachment(id:m.id,config:m.motorBench ?? MotorBenchConfiguration())}
        self.externalSRAMs=modules.compactMap{m in guard m.enabled,m.kind == .externalSRAM else{return nil};return ExternalSRAMAttachment(id:m.id,config:m.externalSRAM ?? ExternalSRAMConfiguration())}
        self.usbFlashDrives=modules.compactMap{m in guard m.enabled,m.kind == .usbFlashDrive else{return nil};return USBFlashDriveAttachment(id:m.id,config:m.usbFlashDrive ?? USBFlashDriveConfiguration())}
        self.powerCutControllers=modules.compactMap{m in guard m.enabled,m.kind == .powerCutController else{return nil};return PowerCutAttachment(id:m.id,config:m.powerCut ?? PowerCutConfiguration())}
        self.w5500Modules=modules.compactMap{m in guard m.enabled,m.kind == .w5500 else{return nil};return W5500Attachment(id:m.id,config:m.w5500 ?? W5500Configuration())}
        self.ethernetPHYs=modules.compactMap{m in guard m.enabled,m.kind == .ethernetPHY else{return nil};return EthernetPHYAttachment(id:m.id,name:m.name,config:m.ethernetPHY ?? EthernetPHYConfiguration())}
        self.virtualSwitches=modules.compactMap{m in guard m.enabled,m.kind == .virtualSwitch else{return nil};return VirtualSwitchAttachment(id:m.id,name:m.name,config:m.virtualSwitch ?? VirtualSwitchConfiguration())}
        self.networkAssistants=modules.compactMap{m in guard m.enabled,m.kind == .networkAssistant else{return nil};return NetworkAssistantAttachment(id:m.id,name:m.name,config:m.networkAssistant ?? NetworkAssistantConfiguration())}
        self.mqttLabs=modules.compactMap{m in guard m.enabled,m.kind == .mqttLab else{return nil};return MQTTAttachment(id:m.id,name:m.name,config:m.mqttLab ?? MQTTConfiguration())}
        self.modbusTCPServers=modules.compactMap{m in guard m.enabled,m.kind == .modbusTCP else{return nil};return ModbusTCPAttachment(id:m.id,name:m.name,config:m.modbusTCP ?? ModbusTCPConfiguration())}
        self.i2sControllers=modules.compactMap{m in guard m.enabled,m.kind == .i2sController else{return nil};return I2SAttachment(id:m.id,name:m.name,config:m.i2sController ?? I2SConfiguration())}
        self.inmp441Mics=modules.compactMap{m in guard m.enabled,m.kind == .inmp441 else{return nil};return INMP441Attachment(id:m.id,name:m.name,config:m.inmp441 ?? INMP441Configuration())}
        self.wm8978Codecs=modules.compactMap{m in guard m.enabled,m.kind == .wm8978 else{return nil};return WM8978Attachment(id:m.id,name:m.name,config:m.wm8978 ?? WM8978Configuration())}
        self.spectrumAnalyzers=modules.compactMap{m in guard m.enabled,m.kind == .spectrumAnalyzer else{return nil};return SpectrumAnalyzerAttachment(id:m.id,name:m.name,config:m.spectrumAnalyzer ?? SpectrumAnalyzerConfiguration())}
    }
}

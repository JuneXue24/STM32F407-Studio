import Foundation

/// 传感器寄存器/采样字节序。
public enum SensorByteOrder: String, Codable, Sendable, CaseIterable {
    case bigEndian = "big_endian"
    case littleEndian = "little_endian"
    case adc12BitUnsigned = "adc_12bit_unsigned"
}

/// 传感器数值符号与位宽编码。
public enum SensorSignFormat: String, Codable, Sendable, CaseIterable {
    case twoComplement12 = "int12_twos_complement"
    case twoComplement13 = "int13_twos_complement"
    case twoComplement16 = "int16_twos_complement"
    case unsigned12 = "uint12"
    case unsigned16 = "uint16"
}

/// 单个传感器通道的量程、符号、饱和、字节序与量化步长换算规格。
public struct SensorConversionEntry: Codable, Sendable, Equatable {
    public let id: String
    public let sensor: String
    public let channel: String
    public let unit: String
    public let rangeMin: Double
    public let rangeMax: Double
    public let signFormat: SensorSignFormat
    public let saturationMinRaw: Int
    public let saturationMaxRaw: Int
    public let byteOrder: SensorByteOrder
    public let quantizationStep: Double
    public let registerSummary: String

    public init(
        id: String,
        sensor: String,
        channel: String,
        unit: String,
        rangeMin: Double,
        rangeMax: Double,
        signFormat: SensorSignFormat,
        saturationMinRaw: Int,
        saturationMaxRaw: Int,
        byteOrder: SensorByteOrder,
        quantizationStep: Double,
        registerSummary: String
    ) {
        self.id = id
        self.sensor = sensor
        self.channel = channel
        self.unit = unit
        self.rangeMin = rangeMin
        self.rangeMax = rangeMax
        self.signFormat = signFormat
        self.saturationMinRaw = saturationMinRaw
        self.saturationMaxRaw = saturationMaxRaw
        self.byteOrder = byteOrder
        self.quantizationStep = quantizationStep
        self.registerSummary = registerSummary
    }
}

/// 独立物理量与固件换算值的比对结果（容差按量化步长确定）。
public struct SensorMeasurementComparison: Sendable, Equatable {
    public let measured: Double
    public let expected: Double
    public let delta: Double
    public let tolerance: Double
    public let quantizationStep: Double
    public let passed: Bool

    public init(measured: Double, expected: Double, quantizationStep: Double, stepMultiplier: Double = 1.0) {
        self.measured = measured
        self.expected = expected
        self.delta = abs(measured - expected)
        self.quantizationStep = max(0.0, quantizationStep)
        self.tolerance = self.quantizationStep * max(0.5, stepMultiplier) + 1e-9
        self.passed = self.delta <= self.tolerance
    }
}

/// v0.33.0 (Build 143) 六类工业传感器统一换算规格表与独立量化误差校验器。
public enum SensorConversionTable {
    public static let entries: [SensorConversionEntry] = [
        // TMP102 (I2C2 0x48–0x4B)
        SensorConversionEntry(
            id: "tmp102.temp12",
            sensor: "TMP102",
            channel: "Temperature (12-bit normal)",
            unit: "°C",
            rangeMin: -55.0,
            rangeMax: 127.9375,
            signFormat: .twoComplement12,
            saturationMinRaw: -2048,
            saturationMaxRaw: 2047,
            byteOrder: .bigEndian,
            quantizationStep: 0.0625,
            registerSummary: "Reg 0x00 bits[15:4], MSB first, EM=0"
        ),
        SensorConversionEntry(
            id: "tmp102.temp13",
            sensor: "TMP102",
            channel: "Temperature (13-bit extended)",
            unit: "°C",
            rangeMin: -55.0,
            rangeMax: 150.0,
            signFormat: .twoComplement13,
            saturationMinRaw: -4096,
            saturationMaxRaw: 4095,
            byteOrder: .bigEndian,
            quantizationStep: 0.0625,
            registerSummary: "Reg 0x00 bits[15:3] | bit0=1, MSB first, EM=1"
        ),

        // INA219 (I2C2 0x40–0x4F)
        SensorConversionEntry(
            id: "ina219.shunt_pg0",
            sensor: "INA219",
            channel: "Shunt Voltage (PGA /1, ±40 mV)",
            unit: "mV",
            rangeMin: -40.0,
            rangeMax: 40.0,
            signFormat: .twoComplement16,
            saturationMinRaw: -4000,
            saturationMaxRaw: 4000,
            byteOrder: .bigEndian,
            quantizationStep: 0.01,
            registerSummary: "Reg 0x01 signed 16-bit, 10 µV/LSB, PG=00"
        ),
        SensorConversionEntry(
            id: "ina219.shunt_pg3",
            sensor: "INA219",
            channel: "Shunt Voltage (PGA /8, ±320 mV)",
            unit: "mV",
            rangeMin: -320.0,
            rangeMax: 320.0,
            signFormat: .twoComplement16,
            saturationMinRaw: -32000,
            saturationMaxRaw: 32000,
            byteOrder: .bigEndian,
            quantizationStep: 0.01,
            registerSummary: "Reg 0x01 signed 16-bit, 10 µV/LSB, PG=11"
        ),
        SensorConversionEntry(
            id: "ina219.bus_16v",
            sensor: "INA219",
            channel: "Bus Voltage (BRNG=0, 16 V)",
            unit: "mV",
            rangeMin: 0.0,
            rangeMax: 16000.0,
            signFormat: .unsigned16,
            saturationMinRaw: 0,
            saturationMaxRaw: 4000,
            byteOrder: .bigEndian,
            quantizationStep: 4.0,
            registerSummary: "Reg 0x02 bits[15:3], 4 mV/LSB, bit1=CNVR, bit0=OVF"
        ),
        SensorConversionEntry(
            id: "ina219.bus_32v",
            sensor: "INA219",
            channel: "Bus Voltage (BRNG=1, 32 V)",
            unit: "mV",
            rangeMin: 0.0,
            rangeMax: 32000.0,
            signFormat: .unsigned16,
            saturationMinRaw: 0,
            saturationMaxRaw: 8000,
            byteOrder: .bigEndian,
            quantizationStep: 4.0,
            registerSummary: "Reg 0x02 bits[15:3], 4 mV/LSB, bit1=CNVR, bit0=OVF"
        ),
        SensorConversionEntry(
            id: "ina219.current_cal4096",
            sensor: "INA219",
            channel: "Current (Cal=4096, Rshunt=100 mΩ)",
            unit: "mA",
            rangeMin: -3200.0,
            rangeMax: 3200.0,
            signFormat: .twoComplement16,
            saturationMinRaw: -32768,
            saturationMaxRaw: 32767,
            byteOrder: .bigEndian,
            quantizationStep: 0.1,
            registerSummary: "Reg 0x04 signed 16-bit, 0.1 mA/LSB at Cal=4096"
        ),
        SensorConversionEntry(
            id: "ina219.power_cal4096",
            sensor: "INA219",
            channel: "Power (Cal=4096, Rshunt=100 mΩ)",
            unit: "mW",
            rangeMin: 0.0,
            rangeMax: 131070.0,
            signFormat: .unsigned16,
            saturationMinRaw: 0,
            saturationMaxRaw: 65535,
            byteOrder: .bigEndian,
            quantizationStep: 2.0,
            registerSummary: "Reg 0x03 unsigned 16-bit, 2 mW/LSB at Cal=4096"
        ),

        // ADXL345 (I2C2 0x53 / 0x1D)
        SensorConversionEntry(
            id: "adxl345.accel_2g_full",
            sensor: "ADXL345",
            channel: "3-Axis Accel (±2g, FULL_RES)",
            unit: "mg",
            rangeMin: -2000.0,
            rangeMax: 1996.09375,
            signFormat: .twoComplement16,
            saturationMinRaw: -512,
            saturationMaxRaw: 511,
            byteOrder: .littleEndian,
            quantizationStep: 3.90625,
            registerSummary: "Reg 0x32..0x37 LSB first, 256 LSB/g (3.90625 mg/LSB)"
        ),
        SensorConversionEntry(
            id: "adxl345.accel_4g_full",
            sensor: "ADXL345",
            channel: "3-Axis Accel (±4g, FULL_RES)",
            unit: "mg",
            rangeMin: -4000.0,
            rangeMax: 3996.09375,
            signFormat: .twoComplement16,
            saturationMinRaw: -1024,
            saturationMaxRaw: 1023,
            byteOrder: .littleEndian,
            quantizationStep: 3.90625,
            registerSummary: "Reg 0x32..0x37 LSB first, 256 LSB/g (3.90625 mg/LSB)"
        ),
        SensorConversionEntry(
            id: "adxl345.accel_16g_10bit",
            sensor: "ADXL345",
            channel: "3-Axis Accel (±16g, 10-bit)",
            unit: "mg",
            rangeMin: -16000.0,
            rangeMax: 15968.75,
            signFormat: .twoComplement16,
            saturationMinRaw: -512,
            saturationMaxRaw: 511,
            byteOrder: .littleEndian,
            quantizationStep: 31.25,
            registerSummary: "Reg 0x32..0x37 LSB first, 32 LSB/g (31.25 mg/LSB)"
        ),

        // MPU6050 (I2C2 0x68 / 0x69)
        SensorConversionEntry(
            id: "mpu6050.accel_2g",
            sensor: "MPU6050",
            channel: "3-Axis Accel (±2g)",
            unit: "mg",
            rangeMin: -2000.0,
            rangeMax: 1999.93896484375,
            signFormat: .twoComplement16,
            saturationMinRaw: -32768,
            saturationMaxRaw: 32767,
            byteOrder: .bigEndian,
            quantizationStep: 1000.0 / 16384.0,
            registerSummary: "Reg 0x3B..0x40 MSB first, 16384 LSB/g"
        ),
        SensorConversionEntry(
            id: "mpu6050.accel_4g",
            sensor: "MPU6050",
            channel: "3-Axis Accel (±4g)",
            unit: "mg",
            rangeMin: -4000.0,
            rangeMax: 3999.8779296875,
            signFormat: .twoComplement16,
            saturationMinRaw: -32768,
            saturationMaxRaw: 32767,
            byteOrder: .bigEndian,
            quantizationStep: 1000.0 / 8192.0,
            registerSummary: "Reg 0x3B..0x40 MSB first, 8192 LSB/g"
        ),
        SensorConversionEntry(
            id: "mpu6050.temp",
            sensor: "MPU6050",
            channel: "Die Temperature",
            unit: "°C",
            rangeMin: -40.0,
            rangeMax: 85.0,
            signFormat: .twoComplement16,
            saturationMinRaw: -32768,
            saturationMaxRaw: 32767,
            byteOrder: .bigEndian,
            quantizationStep: 1.0 / 340.0,
            registerSummary: "Reg 0x41..0x42 MSB first, T = raw/340 + 36.53 °C"
        ),
        SensorConversionEntry(
            id: "mpu6050.gyro_500dps",
            sensor: "MPU6050",
            channel: "3-Axis Gyro (±500 °/s)",
            unit: "°/s",
            rangeMin: -500.0,
            rangeMax: 500.0,
            signFormat: .twoComplement16,
            saturationMinRaw: -32768,
            saturationMaxRaw: 32767,
            byteOrder: .bigEndian,
            quantizationStep: 1.0 / 65.5,
            registerSummary: "Reg 0x43..0x48 MSB first, 65.5 LSB/(°/s)"
        ),

        // INA180 (Analog -> ADC1)
        SensorConversionEntry(
            id: "ina180.current_a1_100mohm",
            sensor: "INA180",
            channel: "Current Sense (Gain=20 V/V, Rshunt=100 mΩ, Vref=3.3 V)",
            unit: "mA",
            rangeMin: 0.0,
            rangeMax: 1650.0,
            signFormat: .unsigned12,
            saturationMinRaw: 0,
            saturationMaxRaw: 4095,
            byteOrder: .adc12BitUnsigned,
            quantizationStep: 3300.0 / 4095.0 / (20.0 * 0.1),
            registerSummary: "ADC1_DR 12-bit unsigned, Vout = clamp(I*Rshunt*Gain, 0, 3300 mV)"
        ),

        // Voltage Divider (Analog -> ADC1)
        SensorConversionEntry(
            id: "vdiv.voltage_30k_7k5",
            sensor: "VoltageDivider",
            channel: "Input Voltage (R1=30 kΩ, R2=7.5 kΩ, ratio 1/5, Vref=3.3 V)",
            unit: "mV",
            rangeMin: 0.0,
            rangeMax: 16500.0,
            signFormat: .unsigned12,
            saturationMinRaw: 0,
            saturationMaxRaw: 4095,
            byteOrder: .adc12BitUnsigned,
            quantizationStep: (3300.0 / 4095.0) * 5.0,
            registerSummary: "ADC1_DR 12-bit unsigned, Vout = clamp(Vin*R2/(R1+R2), 0, 3300 mV)"
        ),
    ]

    public static func entry(id: String) -> SensorConversionEntry? {
        entries.first { $0.id == id }
    }

    /// 独立验证固件换算值与预置物理输入是否在量化步长容差内。
    public static func verify(
        entryID: String,
        measured: Double,
        expected: Double,
        stepMultiplier: Double = 1.0
    ) -> SensorMeasurementComparison {
        let step = entry(id: entryID)?.quantizationStep ?? 1.0
        return SensorMeasurementComparison(
            measured: measured,
            expected: expected,
            quantizationStep: step,
            stepMultiplier: stepMultiplier
        )
    }

    /// 根据 INA180 参数计算 ADC1 12-bit 电流通道量化步长（mA/LSB）。
    public static func ina180CurrentStepMA(gain: Int, shuntMilliOhm: Int, vrefMV: Int = 3300) -> Double {
        let mvPerLSB = Double(vrefMV) / 4095.0
        let mvPerMA = Double(gain * shuntMilliOhm) / 1000.0
        return mvPerMA > 0 ? mvPerLSB / mvPerMA : mvPerLSB
    }

    /// 根据分压电阻参数计算 ADC1 12-bit 输入电压量化步长（mV/LSB）。
    public static func voltageDividerInputStepMV(r1Ohm: Int, r2Ohm: Int, vrefMV: Int = 3300) -> Double {
        let mvPerLSB = Double(vrefMV) / 4095.0
        guard r2Ohm > 0 else { return mvPerLSB }
        return mvPerLSB * Double(r1Ohm + r2Ohm) / Double(r2Ohm)
    }
}

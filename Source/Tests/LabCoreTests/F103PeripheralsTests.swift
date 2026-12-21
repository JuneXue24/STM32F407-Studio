import XCTest
@testable import LabCore

final class F103PeripheralsTests: XCTestCase {
    func testClockTreeResetAnd72MHzPLL() {
        let reset = F103ClockTree()
        XCTAssertEqual(reset.effectiveSource, .hsi)
        XCTAssertEqual(reset.sysclkHz, 8_000_000)
        XCTAssertEqual(reset.pclk1Hz, 8_000_000)
        XCTAssertEqual(reset.pclk2Hz, 8_000_000)
        XCTAssertTrue(reset.validationIssues().isEmpty)

        // HSE 8 MHz * 9 = 72 MHz, APB1 /2 = 36 MHz, APB2 /1 = 72 MHz, ADC /6 = 12 MHz
        let cfgr: UInt32 = (7 << 18) | (1 << 16) | (2 << 14) | (4 << 8) | (2 << 2) | 2
        let pll = F103ClockTree(cr: 0x0303_0083, cfgr: cfgr)
        XCTAssertEqual(pll.effectiveSource, .pll)
        XCTAssertEqual(pll.pllMultiplier, 9)
        XCTAssertEqual(pll.sysclkHz, 72_000_000)
        XCTAssertEqual(pll.hclkHz, 72_000_000)
        XCTAssertEqual(pll.pclk1Hz, 36_000_000)
        XCTAssertEqual(pll.pclk2Hz, 72_000_000)
        XCTAssertEqual(pll.adcClkHz, 12_000_000)
        XCTAssertEqual(pll.timApb1Hz, 72_000_000)
        XCTAssertEqual(pll.timApb2Hz, 72_000_000)
        XCTAssertTrue(pll.validationIssues().isEmpty)

        // Out-of-spec overclock: HSE 8 MHz * 12 = 96 MHz, APB1 /1 = 96 MHz, ADC /2 = 48 MHz
        let badCfgr: UInt32 = (10 << 18) | (1 << 16) | (2 << 2) | 2
        let bad = F103ClockTree(cr: 0x0303_0083, cfgr: badCfgr)
        let issues = bad.validationIssues()
        XCTAssertGreaterThanOrEqual(issues.count, 3)
    }

    func testAFIOConfigAndSnapshots() throws {
        let rcc = try F103RCCSnapshot.parse(
            "F103RCC_03030083 001D840A 00000001 0000523D 00240001 8000000 72000000 72000000 36000000 72000000 12000000 72000000 72000000 1 1 1"
        )
        XCTAssertEqual(rcc.sysclkHz, 72_000_000)
        XCTAssertEqual(rcc.pclk1Hz, 36_000_000)
        XCTAssertEqual(rcc.adcClkHz, 12_000_000)
        XCTAssertEqual(rcc.switchCount, 1)

        let afio = try F103AFIOSnapshot.parse(
            "F103AFIO_00000000 00000005 00000210 00000000 00000000 00000000 00000000"
        )
        XCTAssertTrue(afio.config.spi1Remapped)
        XCTAssertTrue(afio.config.usart1Remapped)
        XCTAssertEqual(afio.config.extiPortName(forLine: 0), "PA")
        XCTAssertEqual(afio.config.extiPortName(forLine: 1), "PB")
        XCTAssertEqual(afio.config.extiPortName(forLine: 2), "PC")

        let dma = try F103DMASnapshot.parse(
            "F103DMA1_00000007 4 1 0|1,1,1,0,0,20000100,20000120,4;2,0,0,0,0,00000000,00000000,0;3,0,0,0,0,00000000,00000000,0;4,0,0,0,0,00000000,00000000,0;5,0,0,0,0,00000000,00000000,0;6,0,0,0,0,00000000,00000000,0;7,0,0,0,0,00000000,00000000,0"
        )
        XCTAssertEqual(dma.channels.count, 7)
        XCTAssertEqual(dma.channel(1)?.transfers, 4)
        XCTAssertEqual(dma.channel(1)?.mem2mem, true)

        let adc = try F103ADCSnapshot.parse("F103ADC1_00000010 00000020 001E0001 00000000 00000005 09A4 1 1 5")
        XCTAssertEqual(adc.dr, 2468)
        XCTAssertTrue(adc.calibrated)
        XCTAssertEqual(adc.lastChannel, 5)

        let spi = try F103SPISnapshot.parse("F103SPI1_0344 0040 0002 2 2 C3 C3 1")
        XCTAssertEqual(spi.txCount, 2)
        XCTAssertEqual(spi.lastRx, 0xC3)
        XCTAssertTrue(spi.loopback)

        let i2c = try F103I2CSnapshot.parse("F103I2C1_0001 0024 0000 0000 00B4 4 2 1 52")
        XCTAssertEqual(i2c.txBytes, 4)
        XCTAssertEqual(i2c.rxBytes, 2)
        XCTAssertEqual(i2c.nackCount, 1)
        XCTAssertEqual(i2c.lastAddress, 0x52)

        XCTAssertThrowsError(try F103RCCSnapshot.parse("INVALID"))
        XCTAssertThrowsError(try F103AFIOSnapshot.parse("INVALID"))
        XCTAssertThrowsError(try F103DMASnapshot.parse("INVALID"))
        XCTAssertThrowsError(try F103ADCSnapshot.parse("INVALID"))
        XCTAssertThrowsError(try F103SPISnapshot.parse("INVALID"))
        XCTAssertThrowsError(try F103I2CSnapshot.parse("INVALID"))
    }

    func testTelemetryAndPeripheralAudit() throws {
        let cfgr: UInt32 = (7 << 18) | (1 << 16) | (2 << 14) | (4 << 8) | (2 << 2) | 2
        let rcc = try F103RCCSnapshot.parse(
            "F103RCC_03030083 001D840A 00000001 0000523D 00240001 8000000 72000000 72000000 36000000 72000000 12000000 72000000 72000000 1 1 1"
        )
        let afio = try F103AFIOSnapshot.parse("F103AFIO_00000000 00000001 00000010 00000000 00000000 00000000 00000000")
        let dma = try F103DMASnapshot.parse(
            "F103DMA1_00000007 4 1 0|1,1,1,0,0,20000100,20000120,4;2,0,0,0,0,00000000,00000000,0;3,0,0,0,0,00000000,00000000,0;4,0,0,0,0,00000000,00000000,0;5,0,0,0,0,00000000,00000000,0;6,0,0,0,0,00000000,00000000,0;7,0,0,0,0,00000000,00000000,0"
        )
        let adc = try F103ADCSnapshot.parse("F103ADC1_00000010 00000020 001E0001 00000000 00000005 09A4 1 1 5")
        let spi = try F103SPISnapshot.parse("F103SPI1_0344 0040 0002 2 2 C3 C3 1")
        let i2c = try F103I2CSnapshot.parse("F103I2C1_0001 0024 0000 0000 00B4 4 2 1 52")

        let words: [UInt32] = [
            F103PeripheralTelemetry.expectedMagic, 0x3FF, 0x0303_0083, cfgr,
            0x0000_0001, 0x0000_0010, 1,
            3, 500,
            1, 2468, 1,
            1, 0xC3, 2,
            1, 0xA5, 0x5A, 1,
            0x7, 4, 1,
            1, 0
        ]
        let tel = try F103PeripheralTelemetry.decode(words: words)
        let pass = F103PeripheralAudit.evaluate(
            telemetry: tel, rcc: rcc, afio: afio, dma: dma, adc: adc, spi: spi, i2c: i2c,
            expectedAdcRaw: 2468
        )
        XCTAssertTrue(pass.passed, pass.issues.joined(separator: "; "))

        let mismatch = F103PeripheralAudit.evaluate(
            telemetry: tel, rcc: rcc, afio: afio, dma: dma, adc: adc, spi: spi, i2c: i2c,
            expectedAdcRaw: 1000
        )
        XCTAssertFalse(mismatch.passed)
        XCTAssertFalse(mismatch.issues.isEmpty)
    }
}

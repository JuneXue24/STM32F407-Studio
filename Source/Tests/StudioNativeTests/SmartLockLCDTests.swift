import Foundation
#if canImport(ImageIO)
import ImageIO
#endif
import LabCore
import Testing

struct SmartLockLCDTests {
    private func send(_ op: UInt8, _ bytes: UInt8...) -> Data {
        Data([0, op] + bytes.flatMap { [1, $0] })
    }

    @Test func windowAndPartialPixelAcrossSamples() throws {
        var lcd = SmartLockLCD()
        try lcd.consume(send(0x11) + send(0x29) + send(0x3a,0x55))
        try lcd.consume(send(0x2a,0,2,0,3) + send(0x2b,0,1,0,1))
        try lcd.consume(send(0x2c,0xf8))
        let old = lcd
        try lcd.consume(Data([1,0]))
        try lcd.consume(send(0x3c,0x07,0xe0))
        #expect(lcd.writes == 2 && old.writes == 0)
        #expect(Array(lcd.rgb[726..<732]) == [255,0,0,0,255,0])
        #expect(old.rgb[726] == 0)
        try lcd.consume(Data([1,0,1,31]))
        #expect(Array(lcd.rgb[726..<729]) == [0,0,255])
        try lcd.consume(send(0x28))
        #expect(!lcd.enabled && lcd.awake && lcd.rgb[728] == 255)
        try lcd.consume(Data([2,0]))
        #expect(!lcd.awake && lcd.writes == 0 && lcd.rgb[728] == 0)
    }

    @Test func rotationColorAndPNG() throws {
        var lcd = SmartLockLCD()
        try lcd.consume(send(0x3a,5) + send(0x36,0xe8) + send(0x2c,0,0,0xf8,0))
        let offset = (238*240 + 239)*3
        #expect(Array(lcd.rgb[offset..<(offset+3)]) == [0,0,255])
        #if canImport(ImageIO)
        let png = try lcd.png()
        let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 240 && image.height == 240)
        #else
        #expect(throws: LabFailure.self) { try lcd.png() }
        #endif
    }

    @Test func rejectBadWireAndWindows() throws {
        var lcd = SmartLockLCD()
        #expect(throws: LabFailure.self) { try lcd.consume(Data([1])) }
        #expect(throws: LabFailure.self) { try lcd.consume(Data([5,0])) }
        try lcd.consume(send(0x3a,0x66) + send(0x2c,255,255))
        try lcd.consume(send(0x3a,0x55))
        for bad in [send(0x2a,0,4,0,2),send(0x2a,0,0,0,240),send(0x2a,0,1)] {
            try lcd.consume(bad + send(0x2c,255,255))
        }
        #expect(lcd.writes == 0 && lcd.rgb[0] == 0)
        try lcd.consume(send(0x2a,0,0,0,0) + send(0x2c,255,255))
        #expect(lcd.writes == 1 && lcd.rgb[0] == 255)
        #expect(throws: LabFailure.self) { try lcd.validateBars() }
    }
}

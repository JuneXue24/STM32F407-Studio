import Foundation

public struct EncoderConfiguration: Codable, Sendable {
    public var clockPin = "PE10"
    public var dataPin = "PE11"
    public var switchPin = "PE12"
    public var dwellMS = 5
    public var reversed = false
    public var switchActiveHigh = false
    public var pins: [String] { [clockPin, dataPin, switchPin] }
    public init() {}

    enum CodingKeys: CodingKey { case clockPin, dataPin, switchPin, dwellMS, reversed, switchActiveHigh }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        clockPin = try c.decodeIfPresent(String.self, forKey: .clockPin) ?? clockPin
        dataPin = try c.decodeIfPresent(String.self, forKey: .dataPin) ?? dataPin
        switchPin = try c.decodeIfPresent(String.self, forKey: .switchPin) ?? switchPin
        dwellMS = try c.decodeIfPresent(Int.self, forKey: .dwellMS) ?? dwellMS
        reversed = try c.decodeIfPresent(Bool.self, forKey: .reversed) ?? reversed
        switchActiveHigh = try c.decodeIfPresent(Bool.self, forKey: .switchActiveHigh) ?? switchActiveHigh
    }

    func checked() throws -> Self {
        let parsed = pins.compactMap(Pin.init)
        guard Set(parsed).count == 3, (1...100).contains(dwellMS) else {
            throw LabFailure("编码器需要三个不同的有效 GPIO，边沿间隔须为 1–100 ms。")
        }
        var result = self
        (result.clockPin, result.dataPin, result.switchPin) = (parsed[0].description, parsed[1].description, parsed[2].description)
        return result
    }

    func transitions(clockwise: Bool) throws -> [(Pin, Bool)] {
        let config = try checked()
        let a = Pin(config.clockPin)!, b = Pin(config.dataPin)!
        let (first, second) = clockwise != reversed ? (a, b) : (b, a)
        return [(first, false), (second, false), (first, true), (second, true)]
    }
}

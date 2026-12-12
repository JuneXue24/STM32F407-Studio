import Foundation

public struct PinInspection: Sendable {
    public let mode: Int
    public let inputHigh, outputHigh: Bool
    public let alternate: Int
    public let signal: LessonSignal?

    public var summary: String {
        let input = "IDR " + (inputHigh ? "1 高" : "0 低")
        switch mode {
        case 0: return "输入 · " + input
        case 1: return "输出 · ODR " + (outputHigh ? "1 高" : "0 低") + " · " + input
        case 2: return "复用 AF\(alternate) · " + input
        default: return "模拟模式"
        }
    }
}

extension LabSession {
    public func inspectPin(_ pin: Pin) throws -> PinInspection {
        let base = pin.gpioBase, n = pin.number
        let words = try readWords([base, base + 16, base + 20, base + (n < 8 ? 32 : 36)])
        let mode = Int((words[0] >> (2 * n)) & 3)
        var signal: LessonSignal?
        // Use the existing module decoder, which checks output mode before reading CCR.
        if mode == 1 || mode == 2,
           let module = settings.lessons.first(where: {
               ($0.kind == .rgb || $0.kind == .servo) && $0.config.pins.contains(pin.description)
           }), let index = module.config.pins.firstIndex(of: pin.description),
           let samples = try lessonReadings(only: module.id)[module.id]?.signals,
           samples.indices.contains(index) {
            signal = samples[index]
        }
        return PinInspection(mode: mode, inputHigh: words[1] & (1 << n) != 0,
                             outputHigh: words[2] & (1 << n) != 0,
                             alternate: Int((words[3] >> (4 * (n % 8))) & 15), signal: signal)
    }
}

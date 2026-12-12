import Foundation
import LabCore

extension LabModel {
    func pinCard(_ pin: Pin) async -> String {
        var lines = (PinRegistry(modules).owners[pin] ?? []).map { "\($0.owner) · \($0.signal)" }
        if let shared = PinRegistry.shared(pin) { lines.append("板载复用 · " + shared) }
        if let channel = LessonConfiguration.adc1Channel(for: pin) {
            lines.append("可接 ADC1_IN\(channel)")
        }
        guard available, !busy else {
            return ([busy ? "仿真切换中" : "未加载固件"] + lines).joined(separator: "\n")
        }
        do {
            let value = try await worker.run(priority: .low) { session in
                try session?.inspectPin(pin)
            }
            guard let value, available, !busy else { return "仿真切换中" }
            lines.insert(value.summary, at: 0)
            if let signal = value.signal, signal.period > 0 {
                let source = signal.mode == "TIM" ? "定时器推算" : "GPIO 边沿"
                lines.append(String(format: "PWM · %.5g Hz · %.1f%%\n高电平 %.5g µs · ",
                                    1e6 / signal.period, signal.duty * 100, signal.pulse) + source)
            }
            for module in modules where module.enabled {
                guard let config = module.lesson,
                      module.assignments.contains(where: { $0.pin == pin && $0.role == .analogInput }) else { continue }
                let mv = config.millivolts(at: analogLevels[module.id] ?? config.analogLevel)
                lines.append("AO 模型 · " + (waves[module.id]?.description ?? "\(mv) mV"))
            }
        } catch { lines.insert("暂时无法读取引脚", at: 0) }
        return lines.joined(separator: "\n")
    }
}

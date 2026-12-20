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
            // 只读展示权威总线解析结果，禁止界面覆写线电平。
            lines.insert(value.summary, at: 0)
            let res = value.resolution
            if res.externalDrive != .highZ || res.externalPull != .none {
                var busParts: [String] = ["MCU \(res.mcuDrive.label)"]
                if res.externalDrive != .highZ { busParts.append("外设 \(res.externalDrive.label)") }
                if res.externalPull != .none { busParts.append("外部\(res.externalPull.label)") }
                busParts.append("线电平 \(res.lineState.label)")
                lines.insert("总线 · " + busParts.joined(separator: " / "), at: 1)
            }
            for warning in value.warnings {
                lines.insert("⚠︎ " + warning, at: 1)
            }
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

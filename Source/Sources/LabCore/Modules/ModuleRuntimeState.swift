import Foundation

public struct ModuleRuntimeState: Sendable {
    public var active = [UUID: Bool]()
    public var turns = [UUID: Int]()
    public init() {}
}

extension LabSession {
    public func initializeInputs(_ modules: [ModuleSpec]) throws -> ModuleRuntimeState {
        var state = ModuleRuntimeState()
        for m in modules where m.enabled {
            if m.kind.drivesInput, let pin = Pin(m.pin) {
                try drive(pin, high: m.initialActive == m.activeHigh)
                state.active[m.id] = m.initialActive
            } else if let encoder = m.encoder {
                let config = try encoder.checked()
                try drive(Pin(config.clockPin)!, high: true)
                try drive(Pin(config.dataPin)!, high: true)
                try drive(Pin(config.switchPin)!, high: !config.switchActiveHigh)
            }
        }
        return state
    }
}

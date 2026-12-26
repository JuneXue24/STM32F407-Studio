import Foundation

/// Timing windows follow the course driver's PC5 signal. Decoding does not imply playback.
public struct SmartLockVoice: Sendable, Equatable {
    public let startNS: Int64
    public let leadNS: Int64
    public let command: UInt8

    public static func decode(_ events: [TraceEvent]) -> [Self] {
        let edges = events.filter { $0.source == 37 }
        var commands: [Self] = []
        var i = 0
        while i+17 < edges.count {
            defer { i += 1 }
            let start = edges[i]
            guard start.value == 0, start.time >= 0, edges[i+1].time > start.time else { continue }
            let lead = edges[i+1].time-start.time
            guard (4_000_000...25_000_000).contains(lead) else { continue }
            var byte: UInt8 = 0
            var valid = true
            for bit in 0..<8 {
                let j = i+1+2*bit
                let a = edges[j], b = edges[j+1], c = edges[j+2]
                guard a.value == 1, b.value == 0, c.value == 1,
                      a.time < b.time, b.time < c.time else { valid = false; break }
                let high = b.time-a.time, low = c.time-b.time
                let short: ClosedRange<Int64> = 300_000...500_000
                let long: ClosedRange<Int64> = 900_000...1_500_000
                if long.contains(high) && short.contains(low) { byte |= 1 << bit }
                else if !short.contains(high) || !long.contains(low) { valid = false; break }
            }
            if valid {
                commands.append(Self(startNS: start.time, leadNS: lead, command: byte))
                i += 16
            }
        }
        return commands
    }

    public var summary: String {
        String(format: "PC5 · %.3f ms · 起始低 %.3f ms · 命令 0x%02X",
               Double(startNS)/1e6, Double(leadNS)/1e6, command)
    }
}

extension SmartLockRun {
    public static var traceSources: [TraceSource] {
        TraceSource.pins.filter { [24,25,37].contains($0.id) }
    }

    public var voiceCommands: [SmartLockVoice] {
        guard trace.overwritten == 0, trace.omitted == 0 else { return [] }
        return SmartLockVoice.decode(trace.events)
    }

    public func saveTrace(to url: URL) throws {
        let note = "Renode GPIO PB8/PB9/PC5，PC4 手动拉高：\(pc4Injected)，NV400F 教学反馈：\(voice?.mode.title ?? "未接入")，PA0 脉冲：\(pa0Injected)，读卡按键（PC13 高、PA0 50 ms）：\(key1Injected)，MFRC522：\(rfid?.mode.title ?? "未连接")，MG200：\(mg200?.mode.title ?? "未连接")"
        switch url.pathExtension.lowercased() {
        case "stm32cap":
            let origin = CaptureDataOrigin(boardName: "XYD SmartLock F401RET6", provenanceNote: note)
            try CaptureBundleWriter.write(frame: trace, sources: Self.traceSources, origin: origin, to: url)
        case "vcd","csv":
            let format: TraceExportFormat = url.pathExtension.lowercased() == "vcd" ? .vcd : .csv
            try TraceArchive.exportFrame(trace, format: format, sources: Self.traceSources, to: url)
        default: throw LabFailure("请选择 .stm32cap、.vcd 或 .csv 文件名。")
        }
    }
}

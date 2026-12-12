import Foundation

public struct DMAStream: Hashable, Sendable {
    public let controller, index: Int
    public init?(_ controller: Int, _ index: Int) {
        guard (1...2).contains(controller), (0...7).contains(index) else { return nil }
        self.controller = controller
        self.index = index
    }
    public var name: String { "DMA\(controller) Stream\(index)" }
    public var irq: Int {
        controller == 1 ? (index == 7 ? 47 : 11 + index) : (index < 5 ? 56 : 63) + index
    }
    var base: UInt32 { controller == 1 ? 0x40026000 : 0x40026400 }
    var controlAddress: UInt32 { base + 16 + UInt32(index * 24) }
    var statusAddress: UInt32 { base + (index < 4 ? 0 : 4) }
    func status(_ word: UInt32) -> UInt32 { (word >> [0,6,16,22][index % 4]) & 0x3d }
    public static let all = [1,2].flatMap { c in (0...7).compactMap { DMAStream(c, $0) } }
}

public struct ADCSnapshot: Sendable {
    public let stream: DMAStream
    public var isADC: Bool {
        stream.controller == 2 && [0,4].contains(stream.index) && peripheral == 0x4001204c && control & 0xc0 == 0
    }
    public var direction: String { ["外设 → 内存","内存 → 外设","内存 → 内存","保留"][Int(control >> 6 & 3)] }
    public let sequence: [Int]
    public let scan, dma, dds: Bool
    public let control, remaining, peripheral, memory, flags: UInt32
    public let samples: [UInt32]
    public var enabled: Bool { control & 1 != 0 }
    public var circular: Bool { control & 0x100 != 0 }
    public var channel: UInt32 { control >> 25 & 7 }
    public var memoryBits: Int { 8 << ((control >> 13) & 3) }
    public var peripheralBits: Int { 8 << ((control >> 11) & 3) }

    static func ranks(_ sqr1: UInt32, _ sqr2: UInt32, _ sqr3: UInt32) -> [Int] {
        let words = [sqr3, sqr2, sqr1]
        let count = Int(sqr1 >> 20 & 15) + 1
        return (0..<count).map { i in Int((words[i / 6] >> ((i % 6) * 5)) & 31) }
    }

    // Only preview SRAM, never follow arbitrary firmware pointers into MMIO.
    static func previewAddresses(memory: UInt32, control: UInt32, count: Int) -> [UInt32] {
        let code = Int(control >> 13 & 3)
        let direction = (control >> 6) & 3
        let doubleBuffer = control & (1 << 18) != 0
        guard code < 3, count > 0, Board.sram.contains(memory), direction == 0, !doubleBuffer else { return [] }
        let stride = UInt32(1 << code)
        guard memory.isMultiple(of: stride) else { return [] }
        let n = control & 0x400 == 0 ? 1 : min(count, 16)
        return (0..<n).map { memory + UInt32($0) * stride }.filter(Board.sram.contains)
    }
}

public struct IRQState: Identifiable, Sendable {
    public let id: Int
    public let enabled, pending, active: Bool
    public let priority: UInt32
    public var name: String {
        switch id {
        case 6...10: return "EXTI\(id-6)"
        case 11...17: return "DMA1 Stream\(id-11)"
        case 47: return "DMA1 Stream7"
        case 18: return "ADC"
        case 23: return "EXTI9_5"
        case 28...30: return "TIM\(id-26)"
        case 37, 38: return "USART\(id-36)"
        case 40: return "EXTI15_10"
        case 50: return "TIM5"
        case 54: return "TIM6_DAC"
        case 55: return "TIM7"
        case 56...60: return "DMA2 Stream\(id-56)"
        case 68...70: return "DMA2 Stream\(id-63)"
        default: return "IRQ \(id)"
        }
    }
}

extension LabSession {
    public func adcDiagnostics(stream selected: DMAStream? = nil) throws -> ADCSnapshot {
        let stream: DMAStream
        if let selected { stream = selected }
        else {
            let candidates = try readWords([0x40026410, 0x40026418, 0x40026470, 0x40026478])
            let zero = candidates[1] == 0x4001204c && candidates[0] & 0xc0 == 0
            let four = candidates[3] == 0x4001204c && candidates[2] & 0xc0 == 0
            let preferFour = four && (!zero || (candidates[0] & 1 == 0 && candidates[2] & 1 != 0))
            stream = DMAStream(2, preferFour ? 4 : 0)!
        }
        let base = stream.controlAddress
        let r = try readWords([0x40012004, 0x40012008, 0x4001202c, 0x40012030, 0x40012034,
                               base, base + 4, base + 8, base + 12, stream.statusAddress])
        let ranks = ADCSnapshot.ranks(r[2], r[3], r[4])
        let scan = r[0] & 256 != 0
        let sequence = scan ? ranks : Array(ranks.prefix(1))
        let adc = stream.controller == 2 && [0,4].contains(stream.index) && r[7] == 0x4001204c
        // For a generic stream show a fixed memory window, not a claim of bytes transferred.
        let addresses = ADCSnapshot.previewAddresses(memory: r[8], control: r[5], count: adc ? sequence.count : 8)
        let aligned = Array(Set(addresses.map { $0 & ~UInt32(3) })).sorted()
        let values = aligned.isEmpty ? [] : try readWords(aligned)
        let words = Dictionary(uniqueKeysWithValues: zip(aligned, values))
        let mask: UInt32 = [0xff, 0xffff, 0xffffffff, 0][Int(r[5] >> 13 & 3)]
        let samples = addresses.map { address -> UInt32 in
            let value = words[address & ~UInt32(3)] ?? 0
            return (value >> ((address & 3) * 8)) & mask
        }
        return ADCSnapshot(stream: stream, sequence: sequence, scan: scan, dma: r[1] & 256 != 0, dds: r[1] & 512 != 0,
                           control: r[5], remaining: r[6] & 65535, peripheral: r[7], memory: r[8], flags: stream.status(r[9]), samples: samples)
    }

    public func irqDiagnostics() throws -> [IRQState] {
        let status = try readWords([0xe000e100,0xe000e104,0xe000e108,0xe000e200,0xe000e204,0xe000e208,
                                    0xe000e300,0xe000e304,0xe000e308])
        let ids = (0...81).filter { i in
            let bank = i / 32
            return (status[bank] | status[bank+3] | status[bank+6]) & (1 << (i % 32)) != 0
        }
        guard !ids.isEmpty else { return [] }
        let offsets = Array(Set(ids.map { $0 / 4 })).sorted()
        let priorities = try readWords(offsets.map { 0xe000e400 + UInt32($0 * 4) })
        let byOffset = Dictionary(uniqueKeysWithValues: zip(offsets, priorities))
        return ids.map { i in
            func bit(_ offset: Int) -> Bool { status[offset+i/32] & (1 << (i % 32)) != 0 }
            let priority = ((byOffset[i/4] ?? 0) >> ((i%4)*8)) & 255
            return IRQState(id: i, enabled: bit(0), pending: bit(3), active: bit(6), priority: priority)
        }
    }

    public func generatePulseTrain(pin: Pin, idleHigh: Bool, widthMS: Int, gapMS: Int, count: Int) throws {
        guard (1...1000).contains(widthMS), (1...1000).contains(gapMS), (1...20).contains(count),
              (widthMS + gapMS) * count <= 10000 else { throw LabFailure("脉冲总时长不能超过 10 秒。") }
        try generatePulseTrain(pin: pin, idleHigh: idleHigh, widthUS: widthMS * 1000, gapUS: gapMS * 1000, count: count)
    }

    public func generatePulseTrain(pin: Pin, idleHigh: Bool, widthUS: Int, gapUS: Int, count: Int) throws {
        guard (1...1_000_000).contains(widthUS), (1...1_000_000).contains(gapUS), (1...20).contains(count),
              (widthUS + gapUS) * count <= 10_000_000 else { throw LabFailure("请检查脉宽和周期，总时长上限 10 秒。") }
        let resume = running
        try pause()
        do {
            for _ in 0..<count {
                try drive(pin, high: !idleHigh)
                try advanceUS(widthUS)
                try drive(pin, high: idleHigh)
                try advanceUS(gapUS)
            }
        } catch {
            try? drive(pin, high: idleHigh)
            if resume { try? start() }
            throw error
        }
        if resume { try start() }
    }
}

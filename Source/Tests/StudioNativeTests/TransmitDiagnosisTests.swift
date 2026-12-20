import LabCore
import Testing

struct TransmitDiagnosisTests {
    private let normal = TransmitRoute(ahb: 0x00600001, apb: 0x20010, modeA: 0x80020,
                                       afA: 0x770, modeAlt: 0, afAlt: 0)

    private func check(_ port: Int = 1, route: TransmitRoute? = nil, divider: UInt16 = 729,
                       cr: UInt32 = 0x08000441, cr1: UInt32 = 0x2008, dmat: Int = 128,
                       par: UInt32? = nil, memory: UInt32 = 0x20000100, remaining: Int = 4,
                       phase: String = "active", moved: Int = 0) throws -> TransmitDiagnosis {
        let dr: UInt32 = par ?? (port == 1 ? 0x40011004 : 0x40004404)
        let data = moved == 0 ? "-" : String(repeating: "42", count: moved)
        let total = phase == "none" ? 0 : 4
        let row = "\(cr) \(remaining) \(dr) \(memory) \(cr1) \(dmat) 0 \(phase) \(total) \(moved) \(memory) \(cr) \(data)"
        let tx = try SerialTransmit(uart: port, report: row)
        return .evaluate(tx, route: route ?? normal, divider: divider, timeUS: 3000)
    }

    @Test func dmatRecoveryAndFreshEvidence() throws {
        let blocked = try check(dmat: 0)
        #expect(blocked.rule == "CR3.DMAT")
        #expect(blocked.status == .waiting)
        #expect(blocked.timeUS == 3000 && blocked.evidence.contains("DMAT=0"))
        #expect(try check().status == .uncertain)
        #expect(try check(remaining: 3, moved: 1).status == .moving)
        let done = try check(cr: 0x08000440, cr1: 0, dmat: 0, remaining: 0, phase: "done", moved: 4)
        #expect(done.status == .completed && !done.warning)
        #expect(try check(cr: 0x08000440, phase: "done", moved: 4).rule == "SxCR.EN")
        #expect(try check(cr: 0, cr1: 0, dmat: 0, par: 0, memory: 0, remaining: 0, phase: "none").status == .unconfigured)
    }

    @Test func clocksAndAlternatePins() throws {
        let off = TransmitRoute(ahb: 0, apb: 0, modeA: 0, afA: 0, modeAlt: 0, afAlt: 0)
        #expect(try check(route: off, cr1: 0, dmat: 0).rule == "RCC.DMA")
        let wrong = TransmitRoute(ahb: 0x400001, apb: 0x10, modeA: 0x80000, afA: 0, modeAlt: 0, afAlt: 0)
        #expect(try check(route: wrong).rule == "GPIO.AF")
        let pb6 = TransmitRoute(ahb: 0x400002, apb: 0x10, modeA: 0, afA: 0, modeAlt: 0x2000, afAlt: 0x7000000)
        let pd5 = TransmitRoute(ahb: 0x200008, apb: 0x20000, modeA: 0, afA: 0, modeAlt: 0x800, afAlt: 0x700000)
        #expect(try check(route: pb6).rule == "REQUEST")
        #expect(try check(2, route: pd5).rule == "REQUEST")
        #expect(try check(2).rule == "REQUEST")
    }

    @Test func registerDependenciesAndBounds() throws {
        #expect(try check(cr1: 0, dmat: 0).rule == "CR1.UE")
        #expect(try check(cr1: 0x2000).rule == "CR1.TE")
        #expect(try check(divider: 0).rule == "BRR")
        #expect(try check(cr: 0x06000440, phase: "error").rule == "SxCR.CHSEL")
        #expect(try check(cr: 0x08000401).rule == "SxCR.DIR")
        #expect(try check(cr: 0x08000541).status == .unsupported)
        #expect(try check(par: 0x40004404).rule == "PAR")
        #expect(try check(memory: .max).rule == "M0AR")
        #expect(try check(memory: 0x2001ffff).rule == "M0AR")
        #expect(try check(cr: 0x08000041, memory: 0x2001ffff).rule == "REQUEST")
        #expect(try check(remaining: 0).rule == "NDTR")
    }
}

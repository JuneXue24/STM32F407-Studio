import LabCore
import Testing

struct MemoryWriteJournalTests {
    private let map = MemoryMap(profileName: "F407", flashRange: 0x08000000...0x080fffff,
        sramRanges: [0x20000000...0x2001ffff], regions: [
            MemoryRegion(name: "bytes", kind: .sramObject, source: .linkerSymbol, base: 0x20000000, byteLength: 2),
            MemoryRegion(name: "next", kind: .sramObject, source: .linkerSymbol, base: 0x20000002, byteLength: 8)
        ])

    @Test func repeatWritesKeepTheirSequence() throws {
        let rows = """
        0
        1700,2,1,536870912,536870913,1
        1750,2,1,536870912,536870914,1
        1800,2,1,536870912,536870914,1
        """
        let journal = try MemoryWriteJournal(rows, map: map)
        let report = MemoryGuardAnalyzer.analyze(memoryMap: map, virtualTimeUS: 2,
                                                 writeEvents: journal.events, readWord: { _ in 0 })
        #expect(report.writeObservations.map(\.verdict) == [.legalLastByte, .dmaOutOfBounds, .dmaOutOfBounds])
        #expect(Set(report.writeObservations.map(\.id)).count == 3)
        #expect(Set(report.violations.map(\.id)).count == 2)
        #expect(report.firstViolationTimeUS == 1)
        #expect(journal.events.last?.expectedRegionName == "bytes")
    }

    @Test func missingOriginCannotBorrowNeighborBounds() throws {
        let next = MemoryRegion(name: "neighbor", kind: .sramObject, source: .linkerSymbol,
                                base: 0x20000002, byteLength: 8)
        let section = MemoryRegion(name: ".bss", kind: .sramBss, source: .elfSection,
                                   base: 0x20000000, byteLength: 64)
        let partial = MemoryMap(profileName: map.profileName, flashRange: map.flashRange,
                                sramRanges: map.sramRanges, regions: [section, next])
        let journal = try MemoryWriteJournal("0\n1100,2,1,536870912,536870914,1", map: partial)
        let event = try #require(journal.events.first)
        let observation = MemoryGuardAnalyzer.evaluateWrite(event, in: partial)
        #expect(event.dmaOrigin == 0x20000000)
        #expect(!observation.canDetermineBounds && !observation.verdict.isViolation)
    }

    @Test func emptyAndMalformedSnapshots() throws {
        let empty = try MemoryWriteJournal("0\n", map: map)
        #expect(empty.events.isEmpty && empty.dropped == 0)
        for row in ["", "-1", "1", "0\n1,1,2", "0\n100,3,0,1,1,1", "0\n10,1,8,0,0,1",
                    "0\n100,2,0,4,2,2", "0\n100,2,0,0,0,3", "0\n100,2,0,4,5,2"] {
            #expect(throws: LabFailure.self) { try MemoryWriteJournal(row, map: map) }
        }
    }
}

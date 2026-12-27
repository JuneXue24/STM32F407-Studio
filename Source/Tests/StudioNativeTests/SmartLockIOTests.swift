import Foundation
@testable import LabCore
import Testing

struct SmartLockIOTests {
    private func rows(_ timer: Int, _ bits: Int) -> [String] {
        let channels = (1...4).map { "\($0),0,6,1,0,0000000\($0),00000000,0,0,0,0" }
        return ["TIM_\(timer) \(bits) 84000000 1 0 0 0 0 0 0 0 0 53 0 3E7 0 0 0 0 0 1 0 0 0 1",
                "TIMCH_\(timer) 0 0 0 0 0|" + channels.joined(separator: ";")]
    }

    @Test func selectOnlyTwoChannels() throws {
        let response = (rows(3, 16) + rows(2, 32) + ["TXCOUNT_4294967296", "IOACT_1050000000 350000 6 350000 0 8 1600000 0", "MUX_1050000000 0 0 0 0 0"]).joined(separator: "\r\n")
        let io = try SmartLockIO(response: response, milliseconds: 1050, pbMode: 0x280, pbAFRL: 0)
        #expect(io.usart2Bytes == 4_294_967_296)
        #expect(io.tim3ch1.edges == 6)
        #expect(io.tim2ch2.edges == 8)
        #expect(io.tim3ch1.highNS == 350_000)
        #expect(io.tim2ch2.highNS == 1_600_000)
        #expect(io.bothHighNS == 350_000)
        #expect(io.lines[6] == "两路同时为高 · 累计 350000 ns")
        #expect(io.tim3ch1.state.ccr == 1)
        #expect(io.tim2ch2.state.ccr == 2)
        #expect(io.tim3ch1.timer.arr == 999)
        #expect(io.lines.first?.contains("1050 ms") == true)
        #expect(io.lines[2].contains("PWM1"))
    }

    @Test func rejectImpossibleActivity() throws {
        let prefix = (rows(3, 16) + rows(2, 32) + ["TXCOUNT_0"]).joined(separator: "\n") + "\nIOACT_"
        let suffix = "\nMUX_1000000000 0 0 0 0 0"
        let quiet = "1000000000 0 0 0 0 0 0 0"
        let io = try SmartLockIO(response: prefix + quiet + suffix, milliseconds: 1000, pbMode: 0x280, pbAFRL: 0)
        #expect(io.tim3ch1.edges == 0)
        for invalid in ["", quiet + "\nIOACT_" + quiet, "999999999 0 0 0 0 0 0 0",
                        "1000000000 0 2 800000000 0 2 300000000 0",
                        "1000000000 100 2 50 0 2 200 0",
                        "1000000000 0 2 18446744073709551615 0 0 0 0",
                        "1000000000 0 0 1 0 0 0 0", "1000000000 0 1 1 0 0 0 0",
                        "1000000000 0 1 1 1 0 0 0", "1000000000 0 0 0 0 2 3 1"] {
            #expect(throws: LabFailure.self) { try SmartLockIO(response: prefix + invalid + suffix, milliseconds: 1000, pbMode: 0x280, pbAFRL: 0) }
        }
    }

    @Test func acceptOpenHighInterval() throws {
        let third = rows(3, 16).map { $0.replacingOccurrences(of: "|1,0,6,1,0,", with: "|1,0,6,1,1,") }
        let response = (third + rows(2, 32) + ["TXCOUNT_0", "IOACT_1000000 100 1 1000000 1 2 100 0", "MUX_1000000 0 0 0 0 0"])
            .joined(separator: "\n")
        let io = try SmartLockIO(response: response, milliseconds: 1, pbMode: 0x280, pbAFRL: 0)
        #expect(io.tim3ch1.highNS == 1_000_000)
        #expect(io.tim3ch1.state.outputLevel)
        #expect(io.bothHighNS == 100)
    }

    @Test func muxIntervalsAndMalformedHistory() throws {
        let response = (rows(3, 16) + rows(2, 32) + ["TXCOUNT_0", "IOACT_1000000 100 2 200 0 2 100 0"])
            .joined(separator: "\n")
        func parse(_ records: String) throws -> SmartLockIO {
            try SmartLockIO(response: response + "\n" + records, milliseconds: 1, pbMode: 0x280, pbAFRL: 0)
        }
        let valid = "MUX_1000000 2 100 80 100 10;10,10,33;110,10,0"
        let io = try parse(valid)
        #expect(io.mux.events.map(\.timeNS) == [10, 110])
        #expect(io.mux.pb4HighNS == 80)
        #expect(io.mux.pb3MatchedNS == 100)
        for bad in ["", "MUX_", valid + "\n" + valid, valid + ";", "MUX_1000000 1 0 0 0 0;0,10,0",
                    "MUX_1000000 2 100 80 100 10;110,10,33;10,10,0",
                    "MUX_1000000 2 100 80 100 10;10,10,33;110,10,33",
                    "MUX_1000000 2 100 80 100 10;10,10,33;110,10,1",
                    "MUX_1000000 2 100 80 100 10;10,10,33;1000001,10,0",
                    "MUX_1000000 2 100 80 100 10;10,10,256;110,10,0",
                    "MUX_1000000 2 100 80 100 10;10,16,33;110,10,0",
                    "MUX_1000000 2 100 101 100 10;10,10,33;110,10,0",
                    "MUX_1000000 2 100 80 101 10;10,10,33;110,10,0",
                    "MUX_1000000 2 1000000 80 1000000 10;0,10,33;1000000,10,0",
                    "MUX_1000000 18446744073709551615 0 0 0 0"] {
            #expect(throws: LabFailure.self) { try parse(bad) }
        }
        let tail = String(repeating: ";100,10,33;100,10,0", count: 16)
        let truncated = try parse("MUX_1000000 34 80 50 80 10" + tail)
        #expect(truncated.mux.events.count == 32)
        #expect(truncated.mux.count == 34)
        #expect(truncated.lines.contains { $0.contains("仅列最近 32 次") })
        #expect(throws: LabFailure.self) { try parse("MUX_1000000 34 101 50 80 10" + tail) }
    }

    @Test func rejectAmbiguousSnapshots() {
        let timers = (rows(3, 16) + rows(2, 32)).joined(separator: "\n")
        let complete = timers + "\nTXCOUNT_4\nIOACT_1000000000 0 0 0 0 0 0 0\nMUX_1000000000 0 0 0 0 0"
        for bad in [timers, complete + "\nTXCOUNT_4", complete.replacingOccurrences(of: "TXCOUNT_4", with: "TXCOUNT_-1"),
                    complete.replacingOccurrences(of: "TIMCH_2", with: "TIMCH_3"),
                    complete.replacingOccurrences(of: ";2,", with: ";1,"),
                    complete.replacingOccurrences(of: "TIM_3", with: "TIM_2")] {
            #expect(throws: LabFailure.self) { try SmartLockIO(response: bad, milliseconds: 1000, pbMode: 0x280, pbAFRL: 0) }
        }
    }
}

extension SmartLockIOTests {
    @Test func signalProbeRequiresActivityEvenWhenBothOutputsAreOff() throws {
        let timers = (rows(3, 16) + rows(2, 32)).joined(separator: "\n")
            .replacingOccurrences(of: "84000000 1", with: "84000000 0")
            .replacingOccurrences(of: ",0,6,1,0,0000000[1-4],", with: ",0,6,0,0,00000000,", options: .regularExpression)
        let response = timers + "\nTXCOUNT_4\nIOACT_1000000000 250000 4 250000 0 4 750000 0\nMUX_1000000000 0 0 0 0 0"
        let io = try SmartLockIO(response: response, milliseconds: 1000, pbMode: 0x280, pbAFRL: 0)
        try SmartLockSignalProbe.stopped.validate(io)
        #expect(throws: LabFailure.self) { try SmartLockSignalProbe.continuous.validate(io) }
        for bad in [response.replacingOccurrences(of: "TXCOUNT_4", with: "TXCOUNT_0"),
                    response.replacingOccurrences(of: "4 750000", with: "2 750000"),
                    response.replacingOccurrences(of: "250000 4 250000 0 4 750000", with: "0 0 0 0 0 0")] {
            let changed = try SmartLockIO(response: bad, milliseconds: 1000, pbMode: 0x280, pbAFRL: 0)
            #expect(throws: LabFailure.self) { try SmartLockSignalProbe.stopped.validate(changed) }
        }
    }

    @Test func signalProbesAreLoadableAndDistinct() throws {
        let images = try SmartLockSignalProbe.allCases.map { mode in
            let url = try #require(Board.asset(mode.asset, "elf"))
            return try SmartLockImage(url: url).bytes
        }
        #expect(images.count == 6)
        #expect(Set(images).count == images.count)
    }

    @Test func muxRequiresAlternateModeAndCorrectAFOnEachPin() throws {
        let response = (rows(3, 16) + rows(2, 32) + ["TXCOUNT_0", "IOACT_1000000 0 0 0 0 0 0 0"])
            .joined(separator: "\n")
        func snapshot(_ mode: UInt32, _ af: UInt32) throws -> SmartLockIO {
            let fields = ((mode >> 6) & 15, (af >> 12) & 255)
            let changes = fields == (10, 0) ? "0 0 0 0 0" : "1 0 0 0 0;1000000,\(fields.0),\(fields.1)"
            return try SmartLockIO(response: response + "\nMUX_1000000 " + changes,
                                   milliseconds: 1, pbMode: mode, pbAFRL: af)
        }
        let reset = try snapshot(0x280, 0)
        #expect(reset.pb4.status == .differentAF)
        #expect(reset.pb3.status == .differentAF)
        // Fill all adjacent fields to catch wrong mask widths or offsets.
        let matched = try snapshot(0xFFFF_FEBF, 0xFFF2_1FFF)
        #expect(matched.pb4.status == .matched)
        #expect(matched.pb3.status == .matched)
        #expect(matched.pb4.af == 2)
        #expect(matched.pb3.af == 1)
        let mixed = try snapshot(0x280, 0x51000)
        #expect(mixed.pb4.status == .differentAF)
        #expect(mixed.pb3.status == .matched)
        let other = try snapshot(0x280, 0x2F000)
        #expect(other.pb4.status == .matched)
        #expect(other.pb3.status == .differentAF)
        for mode: UInt32 in [0, 1, 3] {
            let pb4Only = try snapshot(0x200 | (mode << 6), 0x21000)
            #expect(pb4Only.pb4.status == .matched)
            #expect(pb4Only.pb3.status == .notAlternate)
            let pb3Only = try snapshot(0x80 | (mode << 8), 0x21000)
            #expect(pb3Only.pb3.status == .matched)
            #expect(pb3Only.pb4.status == .notAlternate)
        }
    }
}

extension SmartLockIOTests {
    private func csv(_ trace: String, mode: UInt32 = 0x280, af: UInt32 = 0) throws -> [[String]] {
        let response = (rows(3, 16) + rows(2, 32) + ["TXCOUNT_12345678",
            "IOACT_1000000 100 2 200 0 2 100 0", trace, "[WARNING] private.elf AB CD EF"]).joined(separator: "\n")
        let io = try SmartLockIO(response: response, milliseconds: 1, pbMode: mode, pbAFRL: af)
        let text = try #require(String(data: io.muxCSV, encoding: .utf8))
        #expect(text.hasSuffix("\n"))
        #expect(!text.contains("private") && !text.contains("12345678"))
        let table = text.split(separator: "\n").map { line in
            line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        }
        #expect(table.allSatisfy { $0.count == 17 })
        return table
    }

    @Test func muxCSVWithoutChangesStillReportsWindow() throws {
        let table = try csv("MUX_1000000 0 0 0 0 0")
        #expect(table.count == 2)
        #expect(table[1] == ["summary", "", "1000000", "2", "0", "0", "2", "0", "0",
                             "0", "0", "0", "0", "0", "0", "0", "0"])
    }

    @Test func muxCSVPreservesWriteOrderAndChecksBothFields() throws {
        let table = try csv("MUX_1000000 2 0 0 1000000 100;0,10,33;0,6,33", mode: 0x180, af: 0x21000)
        #expect(table.count == 4)
        #expect(Array(table[1].prefix(9)) == ["change", "1", "0", "2", "2", "1", "2", "1", "1"])
        #expect(Array(table[2].prefix(9)) == ["change", "2", "0", "1", "2", "0", "2", "1", "1"])
        #expect(table[2].dropFirst(9).allSatisfy { $0.isEmpty })
        #expect(Array(table[3].suffix(8)) == ["2", "2", "0", "0", "0", "0", "1000000", "100"])
    }

    @Test func muxCSVRetainsOriginalSequenceAndFullTotals() throws {
        let tail = String(repeating: ";100,10,33;100,10,0", count: 16)
        let full = try csv("MUX_1000000 32 0 0 0 0" + tail)
        #expect(full[1][1] == "1" && full[33][12] == "0")
        let truncated = try csv("MUX_1000000 37 80 50 80 10" + tail)
        #expect(truncated.count == 34)
        #expect(truncated[1][1] == "6" && truncated[32][1] == "37")
        #expect(Array(truncated[33].suffix(8)) == ["37", "32", "5", "1", "80", "50", "80", "10"])
    }
}

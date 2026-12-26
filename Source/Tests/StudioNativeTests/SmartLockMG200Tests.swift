import Foundation
import LabCore
import Testing

struct SmartLockMG200Tests {
    private let header = Data([2,1,1,0,0,0,0,0,0])
    private func event(_ time: UInt32, _ kind: UInt8, _ value: UInt8) -> Data {
        var bytes = time.littleEndian
        return withUnsafeBytes(of: &bytes) { Data($0) } + Data([kind,value])
    }

    private func trace(_ response: [UInt8]) -> Data {
        var data = header + event(0,2,1) + event(3000,3,1)
        for b: UInt8 in [0x6c,0x63,0x62,0x7f,7,0,0x4b] { data += event(3010,6,b) }
        data += event(3010,0,0x7f)
        for (i,b) in response.enumerated() { data += event(UInt32(4010+i*87),1,b) }
        return data
    }

    @Test func registrationTraceAndCSV() throws {
        let reply: [UInt8] = [0x6c,0x62,0x63,0x7f,0,0,0,0x44]
        let report = try MG200Report(mode: .normal, snapshot: trace(reply))
        #expect(report.powered && report.detected && report.requests == 1)
        #expect(report.transmitted.count == 7 && report.received == Data(reply))
        #expect(report.transitions.last?.contains("状态 0x00") == true)
        let csv = String(decoding: report.csv, as: UTF8.self)
        #expect(csv.hasPrefix("time_us,event,value_hex\n0,power,0x01\n"))
        #expect(csv.hasSuffix("4619,rx,0x44\n"))
    }

    @Test func distinguishProtocolFaults() throws {
        let stale = try MG200Report(mode: .stale, snapshot: trace([0x6c,0x62,0x63,0x51,0,0,0,0x16]))
        let corrupt = try MG200Report(mode: .checksum, snapshot: trace([0x6c,0x62,0x63,0x7f,0,0,0,0x45]))
        let timeout = try MG200Report(mode: .timeout, snapshot: trace([]) + event(3010,4,0))
        #expect(stale.transitions.last?.contains("期望 0x7F，收到 0x51") == true)
        #expect(corrupt.transitions.last?.contains("期望 0x44，收到 0x45") == true)
        #expect(timeout.received.isEmpty && timeout.transitions.last?.contains("丢弃") == true)
    }

    @Test func incompleteReplyAndPowerCycle() throws {
        let data = trace([0x6c,0x62]) + event(4120,2,0) + event(5010,2,1)
        let report = try MG200Report(mode: .normal, snapshot: data)
        #expect(report.transitions.contains { $0.contains("不完整 · 2/8") })
        #expect(report.received.count == 2)
    }

    @Test func distinguishInvalidAddressAndReservedByte() throws {
        let address = try MG200Report(mode: .normal, snapshot: trace([0x6c,0x63,0x62,0x7f,0,0,0,0x44]))
        let reserved = try MG200Report(mode: .normal, snapshot: trace([0x6c,0x62,0x63,0x7f,0,0,1,0x44]))
        #expect(address.transitions.last?.contains("地址错误") == true)
        #expect(reserved.transitions.last?.contains("预留字节非零") == true)
    }

    @Test func rejectInvalidSnapshots() {
        var overflow = header
        overflow[6] = 1
        for data in [Data(),header + Data([0]),overflow,header + event(0,7,0), header + event(1,2,2), header + event(1,3,255),
                     header + event(2,0,0) + event(1,0,0)] {
            #expect(throws: LabFailure.self) { try MG200Report(mode: .normal, snapshot: data) }
        }
        #expect(throws: LabFailure.self) { try MG200Report(mode: .off, snapshot: header) }
    }

    @Test func fingerprintAssetsAreBundled() throws {
        let elf = try #require(Board.asset("SmartLockMG200Probe", "elf"))
        let image = try SmartLockImage(url: elf)
        #expect(image.initialSP == 0x20018000)
        #expect(Board.asset("XYDMG200", "cs") != nil)
    }
}

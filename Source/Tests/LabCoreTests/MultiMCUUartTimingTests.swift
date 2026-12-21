import Foundation
import XCTest
@testable import LabCore

final class MultiMCUUartTimingTests: XCTestCase {
    private func examplesDirectory() -> URL {
        let testFile = URL(fileURLWithPath: #filePath)
        let sourceDir = testFile
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return sourceDir.appendingPathComponent("Examples", isDirectory: true)
    }

    func testLegacyExamplesDecodeAsByteStreamAndRoundTripTimedFrame() throws {
        let exDir = examplesDirectory()
        let doc1 = try ProjectDocument.read(exDir.appendingPathComponent("F103-F407-USART1.stm32lab"))
        let doc2 = try ProjectDocument.read(exDir.appendingPathComponent("F103-F407-USART2.stm32lab"))
        XCTAssertEqual(doc1.network.uartTimingMode, .byteStream)
        XCTAssertEqual(doc2.network.uartTimingMode, .byteStream)
        XCTAssertTrue(UARTTimingMode.byteStream.accuracyNote.contains("按字节"))
        XCTAssertTrue(UARTTimingMode.timedFrame.accuracyNote.contains("BRR/CR1/CR2"))

        var timed = doc1
        timed.network.uartTimingMode = .timedFrame
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("uart-timing-rt-\(UUID().uuidString).stm32lab")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try timed.write(to: tmp, embed: true)
        let reopened = try ProjectDocument.read(tmp)
        XCTAssertEqual(reopened.network.uartTimingMode, .timedFrame)
        XCTAssertEqual(reopened.network.nodes.map(\.digest), doc1.network.nodes.map(\.digest))
    }

    func testRegisterDecodingAndOver8AndStopBits() {
        // F407 16 MHz, OVER8=0, BRR=0x008B (139) -> 115107.9 bps, 8E2 (M=1, PCE=1, PS=0, STOP=2)
        let cr1F407: UInt32 = (1 << 13) | (1 << 12) | (1 << 10) | (1 << 3) | (1 << 2)
        let cr2F407: UInt32 = (2 << 12)
        let fmt407 = UARTFrameFormat.fromRegisters(profile: .xyd407, clockHz: 16_000_000, brr: 0x008B, cr1: cr1F407, cr2: cr2F407)
        XCTAssertFalse(fmt407.over8)
        XCTAssertEqual(fmt407.wordBits, 9)
        XCTAssertEqual(fmt407.dataPayloadBits, 8)
        XCTAssertEqual(fmt407.parity, .even)
        XCTAssertEqual(fmt407.stopBits, .two)
        XCTAssertEqual(fmt407.totalBitTimes, 12.0, accuracy: 1e-6)
        XCTAssertEqual(fmt407.actualBaudRate, 16_000_000.0 / 139.0, accuracy: 0.1)

        // F103 ignores OVER8 bit even if set in CR1
        let cr1F103: UInt32 = (1 << 15) | (1 << 13) | (1 << 10) | (1 << 9) | (1 << 3) | (1 << 2)
        let cr2F103: UInt32 = (3 << 12) // 1.5 stop bits
        let fmt103 = UARTFrameFormat.fromRegisters(profile: .mini103, clockHz: 8_000_000, brr: 0x0045, cr1: cr1F103, cr2: cr2F103)
        XCTAssertFalse(fmt103.over8)
        XCTAssertEqual(fmt103.parity, .odd)
        XCTAssertEqual(fmt103.stopBits, .oneAndHalf)
        XCTAssertEqual(fmt103.dataPayloadBits, 7)

        // F407 OVER8=1: 16 MHz, mantissa=17, frac=3 -> 17*8+3=139 -> 115107.9 bps
        let fmtOver8 = UARTFrameFormat.fromRegisters(
            profile: .xyd407, clockHz: 16_000_000,
            brr: (17 << 4) | 3, cr1: (1 << 15) | (1 << 13) | (1 << 3) | (1 << 2), cr2: 0
        )
        XCTAssertTrue(fmtOver8.over8)
        XCTAssertEqual(fmtOver8.actualBaudRate, 16_000_000.0 / 139.0, accuracy: 0.1)
    }

    func testLineSamplingMatchesToleranceAndDetectsBaudParityAndWordErrors() {
        let tx115k = UARTFrameFormat.nominal(profile: .mini103, clockHz: 8_000_000, baudRate: 115_200)
        let rx115k = UARTFrameFormat.nominal(profile: .xyd407, clockHz: 16_000_000, baudRate: 115_200)
        let ok = UARTFrameTimingModel.analyzeFrame(txValue: 0xA5, txFormat: tx115k, rxFormat: rx115k)
        XCTAssertTrue(ok.delivered)
        XCTAssertEqual(ok.mismatch, .none)
        XCTAssertEqual(ok.sampledValue, 0xA5)

        // Small tolerance (1.5%): still passes
        let rxSmallDrift = UARTFrameFormat.nominal(profile: .xyd407, clockHz: 16_000_000, baudRate: 117_000)
        let okDrift = UARTFrameTimingModel.analyzeFrame(txValue: 0x5A, txFormat: tx115k, rxFormat: rxSmallDrift)
        XCTAssertTrue(okDrift.delivered)

        // Large baud-rate deviation (115200 vs 9600 & 115200 vs 125000)
        let rx9600 = UARTFrameFormat.nominal(profile: .xyd407, clockHz: 16_000_000, baudRate: 9_600)
        let badBaud1 = UARTFrameTimingModel.analyzeFrame(txValue: 0xA5, txFormat: tx115k, rxFormat: rx9600)
        XCTAssertFalse(badBaud1.delivered)
        XCTAssertEqual(badBaud1.mismatch, .baudRateDeviation)
        XCTAssertTrue(badBaud1.framingError)

        let rx125k = UARTFrameFormat.nominal(profile: .xyd407, clockHz: 16_000_000, baudRate: 125_000)
        let badBaud2 = UARTFrameTimingModel.analyzeFrame(txValue: 0x55, txFormat: tx115k, rxFormat: rx125k)
        XCTAssertFalse(badBaud2.delivered)
        XCTAssertEqual(badBaud2.mismatch, .baudRateDeviation)

        // Parity mismatch (8E1 vs 8O1)
        let txEven = UARTFrameFormat.nominal(profile: .mini103, clockHz: 8_000_000, baudRate: 115_200, wordLength9Bit: true, parity: .even)
        let rxOdd = UARTFrameFormat.nominal(profile: .xyd407, clockHz: 16_000_000, baudRate: 115_200, wordLength9Bit: true, parity: .odd)
        let badParity = UARTFrameTimingModel.analyzeFrame(txValue: 0xA5, txFormat: txEven, rxFormat: rxOdd)
        XCTAssertFalse(badParity.delivered)
        XCTAssertEqual(badParity.mismatch, .parityError)
        XCTAssertTrue(badParity.parityError)

        // Word length mismatch (8N1 vs 9N1)
        let rx9N1 = UARTFrameFormat.nominal(profile: .xyd407, clockHz: 16_000_000, baudRate: 115_200, wordLength9Bit: true, parity: .none)
        let badWord = UARTFrameTimingModel.analyzeFrame(txValue: 0xA5, txFormat: tx115k, rxFormat: rx9N1)
        XCTAssertFalse(badWord.delivered)
        XCTAssertEqual(badWord.mismatch, .wordLengthMismatch)
    }

    func testBackToBackFramesMidFrameResetAndMiswiring() {
        let fmtA = UARTFrameFormat.nominal(profile: .mini103, clockHz: 8_000_000, baudRate: 115_200)
        let fmtB = UARTFrameFormat.nominal(profile: .xyd407, clockHz: 16_000_000, baudRate: 115_200)

        // Continuous back-to-back multi-byte burst: no overlap, no loss
        var sim = UARTTimedLinkSimulator(wiringConnected: true)
        let burst: [UInt16] = [0x41, 0x42, 0x43, 0x44]
        var prevEnd: Int64 = 0
        for b in burst {
            let f = sim.enqueueTx(fromNode: 0, value: b, atNS: 1_000, txFormat: fmtA, rxFormat: fmtB)
            if prevEnd > 0 { XCTAssertEqual(f.startNS, prevEnd) }
            prevEnd = f.endNS
        }
        let settled = sim.advance(toNS: prevEnd)
        XCTAssertEqual(settled.count, 4)
        XCTAssertEqual(sim.receivedByNode[1], burst)

        // Mid-frame TX reset: in-flight frame aborted cleanly, peer receives nothing, post-reset frame succeeds
        let fMid = sim.enqueueTx(fromNode: 0, value: 0xEE, atNS: prevEnd + 10_000, txFormat: fmtA, rxFormat: fmtB)
        let midTime = (fMid.startNS + fMid.endNS) / 2
        let aborts = sim.resetNode(0, atNS: midTime)
        XCTAssertEqual(aborts.count, 1)
        XCTAssertEqual(aborts[0].mismatch, .transmitterResetMidFrame)
        _ = sim.advance(toNS: fMid.endNS + 100_000)
        XCTAssertEqual(sim.receivedByNode[1], burst) // peer unpolluted
        let fAfter = sim.enqueueTx(fromNode: 0, value: 0x7F, atNS: fMid.endNS + 100_000, txFormat: fmtA, rxFormat: fmtB)
        _ = sim.advance(toNS: fAfter.endNS)
        XCTAssertEqual(sim.receivedByNode[1], burst + [0x7F])

        // Miswiring (wired to usart2 while firmware uses usart1): firmware peripheral unchanged, zero delivery
        var misSim = UARTTimedLinkSimulator(
            wiringConnected: true,
            firmwarePortA: "usart1", firmwarePortB: "usart1",
            wiredPortA: "usart2", wiredPortB: "usart2"
        )
        XCTAssertEqual(misSim.firmwarePortA, "usart1")
        XCTAssertFalse(misSim.isEffectivelyConnected)
        let fMis = misSim.enqueueTx(fromNode: 0, value: 0xA5, atNS: 0, txFormat: fmtA, rxFormat: fmtB)
        let evMis = misSim.advance(toNS: fMis.endNS)
        XCTAssertEqual(evMis.first?.mismatch, .miswired)
        XCTAssertTrue(misSim.receivedByNode[1]?.isEmpty == true)
    }

    func testWiringResolverAndSnapshotParser() throws {
        let idA = UUID(), idB = UUID()
        let nodeA = WiringNode(id: idA, kind: .mcuF103, displayName: "F103", ports: WiringPortCatalog.standardPorts(for: .mini103))
        let nodeB = WiringNode(id: idB, kind: .mcuF407, displayName: "F407", ports: WiringPortCatalog.standardPorts(for: .xyd407))
        let txToTxTopo = WiringTopology(
            nodes: [nodeA, nodeB],
            nets: [WiringNet(displayName: "BAD", busType: .uartTx, voltageDomain: .logic3V3, endpoints: [
                .init(nodeID: idA, portID: "PA9", role: .driver),
                .init(nodeID: idB, portID: "PA9", role: .driver)
            ])]
        )
        let res = UARTWiringResolver.evaluate(networkLink: .uart1, topology: txToTxTopo, firmwarePeripheral: "usart1")
        XCTAssertTrue(res.isMiswired)
        XCTAssertEqual(res.firmwarePeripheral, "usart1")

        let snap = try MultiMCUUartTimingSnapshot.parse(
            "MULTIUART_TIMED 2 4 1 1 0 1 1 0|1 87000 F103 F407 A5 A5 115942 115108 86250 OK|2 174000 F407 F103 5A 5A 115108 115942 86875 OK"
        )
        XCTAssertEqual(snap.nodeCount, 2)
        XCTAssertEqual(snap.deliveredFrames, 4)
        XCTAssertEqual(snap.baudErrors, 1)
        XCTAssertEqual(snap.parityErrors, 1)
        XCTAssertEqual(snap.miswiredDrops, 1)
        XCTAssertEqual(snap.resetAborts, 1)
        XCTAssertEqual(snap.events.count, 2)
        XCTAssertEqual(snap.events[0].status, "OK")
        XCTAssertThrowsError(try MultiMCUUartTimingSnapshot.parse("INVALID"))
    }
}

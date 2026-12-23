import Foundation
import XCTest
@testable import LabCore

final class DigitalMultimeterTests: XCTestCase {
    func testDCPowerSupplyAndVoltageDividerWithProbeSwap() throws {
        var ctx = DMMCircuitContext()
        let psuSnap = try DCPowerSupplySnapshot.parse("12000 12000 2000 650 0 650 7800 650 7800 0 cv 1 0 1")
        ctx.addDCPowerSupply(snapshot: psuSnap)
        let vdivSnap = try VoltageDividerSnapshot.parse("12000 30000 7500 3300 2400 2978 320 6000 0 1")
        ctx.addVoltageDivider(snapshot: vdivSnap, powered: true)

        let psuProbes = DMMProbePair(redNodeID: "PSU:VOUT", blackNodeID: "PSU:GND")
        let psuFwd = DigitalMultimeter.measureDCVoltage(in: ctx, probes: psuProbes)
        let psuRev = DigitalMultimeter.measureDCVoltage(in: ctx, probes: psuProbes.swapped())
        XCTAssertTrue(DMMVerificationComparison.compare(label: "PSU", reading: psuFwd, expected: 12.0, tolerance: 1e-6).passed)
        XCTAssertTrue(DMMVerificationComparison.compare(label: "PSU swap", reading: psuRev, expected: -12.0, tolerance: 1e-6).passed)

        let divProbes = DMMProbePair(redNodeID: "VDIV:VOUT", blackNodeID: "VDIV:GND")
        let divFwd = DigitalMultimeter.measureDCVoltage(in: ctx, probes: divProbes)
        let divRev = DigitalMultimeter.measureDCVoltage(in: ctx, probes: divProbes.swapped())
        let expectedVout = 12.0 * 7500.0 / (30000.0 + 7500.0)
        XCTAssertTrue(DMMVerificationComparison.compare(label: "VDIV", reading: divFwd, expected: expectedVout, tolerance: 1e-6).passed)
        XCTAssertTrue(DMMVerificationComparison.compare(label: "VDIV swap", reading: divRev, expected: -expectedVout, tolerance: 1e-6).passed)

        // 跨 R1 压降：V_IN - V_OUT = 9.6 V，交换表笔为 -9.6 V
        let r1Probes = DMMProbePair(redNodeID: "VDIV:VIN", blackNodeID: "VDIV:VOUT")
        let r1Fwd = DigitalMultimeter.measureDCVoltage(in: ctx, probes: r1Probes)
        let r1Rev = DigitalMultimeter.measureDCVoltage(in: ctx, probes: r1Probes.swapped())
        XCTAssertTrue(DMMVerificationComparison.compare(label: "R1 drop", reading: r1Fwd, expected: 9.6, tolerance: 1e-6).passed)
        XCTAssertTrue(DMMVerificationComparison.compare(label: "R1 drop swap", reading: r1Rev, expected: -9.6, tolerance: 1e-6).passed)
    }

    func testINA219BidirectionalCurrentBranchAndNoFakeZeroA() throws {
        var ctx = DMMCircuitContext()
        let inaFwdSnap = try INA219Snapshot.parse("12000 500 100 399F 1000 5000 5DC2 5000 3000 0 1 0")
        ctx.addINA219(snapshot: inaFwdSnap, powered: true)

        let branchProbes = DMMProbePair(redNodeID: "INA219:IN+", blackNodeID: "INA219:IN-")
        let curFwd = DigitalMultimeter.measureDCCurrent(in: ctx, probes: branchProbes)
        let curSwap = DigitalMultimeter.measureDCCurrent(in: ctx, probes: branchProbes.swapped())
        XCTAssertTrue(DMMVerificationComparison.compare(label: "INA219 +500mA", reading: curFwd, expected: 0.5, tolerance: 1e-6).passed)
        XCTAssertTrue(DMMVerificationComparison.compare(label: "INA219 swap", reading: curSwap, expected: -0.5, tolerance: 1e-6).passed)

        // 双向负电流（-800 mA），交换探头后应变为 +800 mA
        let inaNegSnap = try INA219Snapshot.parse("12000 -800 100 399F 1000 -8000 5DC2 -8000 4800 0 2 0")
        ctx.addINA219(prefix: "INA_NEG", snapshot: inaNegSnap, powered: true)
        let negProbes = DMMProbePair(redNodeID: "INA_NEG:IN+", blackNodeID: "INA_NEG:IN-")
        XCTAssertTrue(DMMVerificationComparison.compare(label: "INA219 -800mA", reading: DigitalMultimeter.measureDCCurrent(in: ctx, probes: negProbes), expected: -0.8, tolerance: 1e-6).passed)
        XCTAssertTrue(DMMVerificationComparison.compare(label: "INA219 -800mA swap", reading: DigitalMultimeter.measureDCCurrent(in: ctx, probes: negProbes.swapped()), expected: 0.8, tolerance: 1e-6).passed)

        // 无明确电流支路时绝不默认显示 0 A
        let noBranch = DigitalMultimeter.measureDCCurrent(in: ctx, probes: DMMProbePair(redNodeID: "INA219:IN+", blackNodeID: "INA219:GND"))
        if case .noSolvableCircuit = noBranch.status {
            XCTAssertNil(noBranch.value)
            XCTAssertFalse(noBranch.formattedValue.contains("0.000 A"))
        } else {
            XCTFail("缺少明确电流支路时应返回 noSolvableCircuit，实际为 \(noBranch.status)")
        }
    }

    func testPassiveResistanceNetworkPoweredRejectionAndNoFakeZeroOhm() throws {
        var poweredCtx = DMMCircuitContext()
        let vdivSnap = try VoltageDividerSnapshot.parse("12000 30000 7500 3300 2400 2978 320 6000 0 1")
        poweredCtx.addVoltageDivider(snapshot: vdivSnap, powered: true)
        let poweredRes = DigitalMultimeter.measureResistance(in: poweredCtx, probes: DMMProbePair(redNodeID: "VDIV:VIN", blackNodeID: "VDIV:GND"))
        if case .unsupported = poweredRes.status {
            XCTAssertNil(poweredRes.value)
        } else {
            XCTFail("带电分压网络电阻测量应返回 unsupported，实际为 \(poweredRes.status)")
        }

        // 断电无源分压网络：R1 = 30k, R2 = 7.5k, R1+R2 = 37.5k，交换探头保持正阻值
        var passiveCtx = DMMCircuitContext()
        passiveCtx.addVoltageDivider(snapshot: vdivSnap, powered: false)
        let rTotalProbes = DMMProbePair(redNodeID: "VDIV:VIN", blackNodeID: "VDIV:GND")
        let rTotal = DigitalMultimeter.measureResistance(in: passiveCtx, probes: rTotalProbes)
        let rTotalSwap = DigitalMultimeter.measureResistance(in: passiveCtx, probes: rTotalProbes.swapped())
        let r2Read = DigitalMultimeter.measureResistance(in: passiveCtx, probes: DMMProbePair(redNodeID: "VDIV:VOUT", blackNodeID: "VDIV:GND"))
        XCTAssertTrue(DMMVerificationComparison.compare(label: "R1+R2", reading: rTotal, expected: 37_500.0, tolerance: 1e-3).passed)
        XCTAssertTrue(DMMVerificationComparison.compare(label: "R1+R2 swap", reading: rTotalSwap, expected: 37_500.0, tolerance: 1e-3).passed)
        XCTAssertTrue(DMMVerificationComparison.compare(label: "R2", reading: r2Read, expected: 7_500.0, tolerance: 1e-3).passed)

        // 并联无源网络：30k || 7.5k = 6k
        passiveCtx.addPassiveNetwork(DMMPassiveNetwork(
            id: "PAR",
            label: "并联测试网络",
            resistors: [
                DMMPassiveResistor(id: "RA", label: "RA", nodeA: "N1", nodeB: "N2", resistanceOhm: 30_000),
                DMMPassiveResistor(id: "RB", label: "RB", nodeA: "N1", nodeB: "N2", resistanceOhm: 7_500)
            ],
            isPowered: false
        ))
        let rPar = DigitalMultimeter.measureResistance(in: passiveCtx, probes: DMMProbePair(redNodeID: "N1", blackNodeID: "N2"))
        XCTAssertTrue(DMMVerificationComparison.compare(label: "Parallel 6k", reading: rPar, expected: 6_000.0, tolerance: 1e-3).passed)

        // 空电路时绝不默认显示 0 Ω
        let emptyCtx = DMMCircuitContext()
        let noCircuit = DigitalMultimeter.measureResistance(in: emptyCtx, probes: DMMProbePair(redNodeID: "A", blackNodeID: "B"))
        if case .noSolvableCircuit = noCircuit.status {
            XCTAssertNil(noCircuit.value)
            XCTAssertFalse(noCircuit.formattedValue.contains("0"))
        } else {
            XCTFail("无可解无源电路时应返回 noSolvableCircuit，实际为 \(noCircuit.status)")
        }
    }

    func testSampleWindowRMSAndProbePolarity() {
        let analogSrc = TraceSource.analog(Pin("PC0")!)
        var initLevels = Array(repeating: Int32(0), count: 262)
        initLevels[analogSrc.id] = 1650
        var sineEvents: [TraceEvent] = []
        for i in 0..<4000 {
            let phase = 2.0 * Double.pi * Double(i) / 1000.0
            let mv = Int32((1650.0 + 1000.0 * sin(phase)).rounded())
            sineEvents.append(TraceEvent(time: Int64(i) * 1_000, source: analogSrc.id, value: mv))
        }
        let frame = TraceFrame(
            state: .complete, start: 0, end: 4_000_000, trigger: nil,
            overwritten: 0, availableFrom: 0, omitted: 0, initial: initLevels, events: sineEvents
        )

        let expectedTotalRMS = sqrt(1.65 * 1.65 + 0.5)
        let expectedACRMS = 1.0 / sqrt(2.0)

        let totalRead = DigitalMultimeter.measureRMSVoltage(source: analogSrc, frame: frame, window: 0...4_000_000, coupling: .totalACDC)
        let acRead = DigitalMultimeter.measureRMSVoltage(source: analogSrc, frame: frame, window: 0...4_000_000, coupling: .acOnly)
        let swapRead = DigitalMultimeter.measureRMSVoltage(source: analogSrc, frame: frame, window: 0...4_000_000, coupling: .totalACDC, invertedPolarity: true)

        XCTAssertTrue(DMMVerificationComparison.compare(label: "Total RMS", reading: totalRead, expected: expectedTotalRMS, tolerance: 0.005).passed)
        XCTAssertTrue(DMMVerificationComparison.compare(label: "AC RMS", reading: acRead, expected: expectedACRMS, tolerance: 0.005).passed)
        XCTAssertEqual(totalRead.signedMeanVolts ?? 0, 1.65, accuracy: 0.005)
        XCTAssertEqual(swapRead.signedMeanVolts ?? 0, -1.65, accuracy: 0.005)
        XCTAssertEqual(swapRead.value ?? 0, expectedTotalRMS, accuracy: 0.005)
    }

    func testDistinctDiagnosticStatesFloatingOverRangeMissingReferenceUnsupported() {
        var ctx = DMMCircuitContext()
        ctx.addReferenceNode(id: "GND", label: "GND", voltageVolts: 0.0, referenceDomain: "GND")
        ctx.addReferenceNode(id: "V12", label: "12V", voltageVolts: 12.0, referenceDomain: "GND")
        ctx.addReferenceNode(id: "ISO_5V", label: "ISO 5V", voltageVolts: 5.0, referenceDomain: "ISO_GND")
        ctx.addFloatingNode(id: "FLOAT", label: "悬空点")

        // 1) 悬空
        let floatingRead = DigitalMultimeter.measureDCVoltage(in: ctx, probes: DMMProbePair(redNodeID: "FLOAT", blackNodeID: "GND"))
        if case .floating = floatingRead.status {
            XCTAssertNil(floatingRead.value)
        } else {
            XCTFail("应返回 floating，实际为 \(floatingRead.status)")
        }

        // 2) 超量程
        let overRangeRead = DigitalMultimeter.measureDCVoltage(in: ctx, probes: DMMProbePair(redNodeID: "V12", blackNodeID: "GND"), range: .manual(maxMagnitude: 2.0))
        if case .overRange(let limit, let unit, _) = overRangeRead.status {
            XCTAssertEqual(limit, 2.0, accuracy: 1e-9)
            XCTAssertEqual(unit, "V")
            XCTAssertNil(overRangeRead.value)
        } else {
            XCTFail("应返回 overRange，实际为 \(overRangeRead.status)")
        }

        // 3) 参考点缺失（隔离域 + 未接黑表笔）
        let isoRead = DigitalMultimeter.measureDCVoltage(in: ctx, probes: DMMProbePair(redNodeID: "ISO_5V", blackNodeID: "GND"))
        let noBlackRead = DigitalMultimeter.measureDCVoltage(in: ctx, probes: DMMProbePair(redNodeID: "V12", blackNodeID: nil))
        if case .missingReference = isoRead.status, case .missingReference = noBlackRead.status {
            XCTAssertNil(isoRead.value)
            XCTAssertNil(noBlackRead.value)
        } else {
            XCTFail("隔离域和未接黑表笔应返回 missingReference")
        }

        // 4) 不支持（总线通道测 RMS）
        let busRMS = DigitalMultimeter.measureRMSVoltage(source: TraceSource.buses[0], frame: nil)
        if case .unsupported = busRMS.status {
            XCTAssertNil(busRMS.value)
        } else {
            XCTFail("总线通道测 RMS 应返回 unsupported，实际为 \(busRMS.status)")
        }
    }
}

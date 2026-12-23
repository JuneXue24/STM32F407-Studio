import Foundation
import XCTest
@testable import LabCore

final class ProtocolDecodeTests: XCTestCase {
    // MARK: - CAN 线级与模型事务解码

    func testCANStandardExtendedRemoteAndLineVerification() {
        let rxPin = TraceSource.gpio(Pin("PA11")!)
        let stdSeries = TraceProtocolSampleGenerator.canLineSeries(
            source: rxPin, id: 0x123, isExtended: false, isRemote: false,
            payload: [0xDE, 0xAD, 0xBE, 0xEF], bitrate: 500_000, startNS: 10_000
        )
        let stdFrames = TraceDecoder.canFromLine(stdSeries, bitrate: 500_000)
        XCTAssertEqual(stdFrames.count, 1)
        let std = stdFrames[0]
        XCTAssertEqual(std.identifier, 0x123)
        XCTAssertEqual(std.format, .standardData)
        XCTAssertEqual(std.dlc, 4)
        XCTAssertEqual(std.payload, [0xDE, 0xAD, 0xBE, 0xEF])
        XCTAssertFalse(std.isTruncated)
        XCTAssertEqual(std.provenance, .lineSignal)
        XCTAssertTrue(std.verification.crc.isVerified)
        XCTAssertTrue(std.verification.bitStuffing.isVerified)
        // 数字单线不宣称验证差分物理层时序
        XCTAssertTrue(std.verification.physicalTiming.isInsufficientEvidence)
        XCTAssertEqual(std.annotation.time, 10_000)
        XCTAssertGreaterThan(std.annotation.end, std.annotation.time)

        let extSeries = TraceProtocolSampleGenerator.canLineSeries(
            source: rxPin, id: 0x18FF50E5, isExtended: true, isRemote: false,
            payload: [0xAA, 0xBB], bitrate: 500_000, startNS: 20_000
        )
        let ext = TraceDecoder.canFromLine(extSeries, bitrate: 500_000).first
        XCTAssertEqual(ext?.identifier, 0x18FF50E5)
        XCTAssertEqual(ext?.format, .extendedData)
        XCTAssertEqual(ext?.payload, [0xAA, 0xBB])
        XCTAssertTrue(ext?.verification.crc.isVerified == true)

        let rtrSeries = TraceProtocolSampleGenerator.canLineSeries(
            source: rxPin, id: 0x201, isExtended: false, isRemote: true,
            payload: [], dlc: 6, bitrate: 500_000, startNS: 30_000
        )
        let rtr = TraceDecoder.canFromLine(rtrSeries, bitrate: 500_000).first
        XCTAssertEqual(rtr?.format, .standardRemote)
        XCTAssertEqual(rtr?.dlc, 6)
        XCTAssertTrue(rtr?.payload.isEmpty == true)
        XCTAssertTrue(rtr?.verification.crc.isVerified == true)
    }

    func testCANBadCRCStuffErrorTruncatedAndModelTransactionGuard() {
        let rxPin = TraceSource.gpio(Pin("PA11")!)

        // 错误 CRC
        let badCRCSeries = TraceProtocolSampleGenerator.canLineSeries(
            source: rxPin, id: 0x123, payload: [0x11, 0x22], bitrate: 500_000, corruptCRC: true
        )
        let badCRC = TraceDecoder.canFromLine(badCRCSeries, bitrate: 500_000).first
        XCTAssertTrue(badCRC?.verification.crc.isFailed == true)
        XCTAssertFalse(badCRC?.verification.crc.isVerified == true)

        // 位填充错误
        let badStuffSeries = TraceProtocolSampleGenerator.canLineSeries(
            source: rxPin, id: 0x123, payload: [0x00, 0x00], bitrate: 500_000, corruptStuffBitAt: 10
        )
        let badStuff = TraceDecoder.canFromLine(badStuffSeries, bitrate: 500_000).first
        XCTAssertTrue(badStuff?.verification.bitStuffing.isFailed == true)
        XCTAssertFalse(badStuff?.verification.crc.isVerified == true)

        // 截断帧：证据不足时不宣称验证 CRC / 填充位 / 物理层时序
        let truncSeries = TraceProtocolSampleGenerator.canLineSeries(
            source: rxPin, id: 0x321, payload: [0x10, 0x20, 0x30, 0x40],
            bitrate: 500_000, truncateAfterWireBits: 32
        )
        let trunc = TraceDecoder.canFromLine(truncSeries, bitrate: 500_000).first
        XCTAssertEqual(trunc?.isTruncated, true)
        XCTAssertTrue(trunc?.verification.crc.isInsufficientEvidence == true)
        XCTAssertTrue(trunc?.verification.physicalTiming.isInsufficientEvidence == true)

        // 模型事务：明确标识 modelTransaction，且三项验证均为 insufficientEvidence
        let txFrames = TraceDecoder.canFromTransactions([
            CANTransactionInput(startNS: 100_000, endNS: 150_000, identifier: 0x181,
                                isExtended: false, isRemote: false, dlc: 4, payload: [1, 2, 3, 4])
        ])
        XCTAssertEqual(txFrames.count, 1)
        XCTAssertEqual(txFrames[0].provenance, .modelTransaction)
        XCTAssertTrue(txFrames[0].verification.crc.isInsufficientEvidence)
        XCTAssertTrue(txFrames[0].verification.bitStuffing.isInsufficientEvidence)
        XCTAssertTrue(txFrames[0].verification.physicalTiming.isInsufficientEvidence)
        XCTAssertEqual(txFrames[0].annotation.time, 100_000)
        XCTAssertEqual(txFrames[0].annotation.end, 150_000)
    }

    // MARK: - Modbus RTU 解码

    func testModbusRTUNormalTruncatedBadCRCExceptionAndProvenance() {
        let rxPin = TraceSource.gpio(Pin("PA3")!)
        let normalReq = Array(ModbusCRC16.append(to: Data([0x01, 0x03, 0x00, 0x00, 0x00, 0x02])))
        var badCRCReq = normalReq
        badCRCReq[badCRCReq.count - 1] ^= 0xFF
        let excResp = Array(ModbusCRC16.append(to: Data([0x01, 0x83, 0x02])))
        let truncReq: [UInt8] = [0x01, 0x03, 0x00, 0x00, 0x00]

        let series = TraceProtocolSampleGenerator.uartLineSeries(
            source: rxPin,
            frames: [normalReq, badCRCReq, excResp, truncReq],
            baud: 115_200, startNS: 10_000
        )
        let decoded = TraceDecoder.modbusRTUFromUART(series, baud: 115_200)
        XCTAssertEqual(decoded.count, 4)

        // 1) 正常帧
        XCTAssertEqual(decoded[0].stationAddress, 1)
        XCTAssertEqual(decoded[0].functionCode, 0x03)
        XCTAssertEqual(decoded[0].data, [0x00, 0x00, 0x00, 0x02])
        XCTAssertEqual(decoded[0].provenance, .lineSignal)
        XCTAssertTrue(decoded[0].verification.crc.isVerified)
        XCTAssertTrue(decoded[0].verification.physicalTiming.isInsufficientEvidence)
        XCTAssertEqual(decoded[0].annotation.time, 10_000)
        XCTAssertGreaterThan(decoded[0].annotation.end, decoded[0].annotation.time)

        // 2) 错误校验帧
        XCTAssertTrue(decoded[1].verification.crc.isFailed)
        XCTAssertFalse(decoded[1].isTruncated)

        // 3) 异常响应帧
        XCTAssertTrue(decoded[2].isException)
        XCTAssertEqual(decoded[2].baseFunctionCode, 0x03)
        XCTAssertEqual(decoded[2].exceptionCode, 0x02)
        XCTAssertEqual(decoded[2].exceptionDescription, "非法数据地址")
        XCTAssertTrue(decoded[2].verification.crc.isVerified)

        // 4) 截断帧（不得宣称 CRC 已验证）
        XCTAssertTrue(decoded[3].isTruncated)
        XCTAssertTrue(decoded[3].verification.crc.isInsufficientEvidence)

        // 无 CRC 字节的模型事务：不得宣称验证 CRC
        let noCRCRaw: [UInt8] = [0x01, 0x03, 0x00, 0x00, 0x00, 0x02]
        let noCRCBytes: [TimedTraceByte] = noCRCRaw.enumerated().map { idx, byte in
            TimedTraceByte(startNS: Int64(1000 + idx * 100), endNS: Int64(1090 + idx * 100), value: byte)
        }
        let noCRCModel = TraceDecoder.modbusRTUFromBytes(
            noCRCBytes,
            provenance: .modelTransaction,
            includesCRCBytes: false
        )
        XCTAssertEqual(noCRCModel.first?.provenance, .modelTransaction)
        XCTAssertTrue(noCRCModel.first?.verification.crc.isInsufficientEvidence == true)
    }

    // MARK: - Modbus TCP 解码

    func testModbusTCPNormalExceptionTruncatedAndBadProtocolID() {
        let req03 = ModbusTCPCodec.buildReadHoldingRegisters(transactionId: 0x001A, unitId: 1, start: 0, count: 4)
        let exc06 = ModbusTCPCodec.buildMBAPFrame(transactionId: 0x001B, unitId: 2, pdu: Data([0x83, 0x06]))
        var combined = Data()
        combined.append(req03)
        combined.append(exc06)

        let decoded = TraceDecoder.modbusTCPFromData(combined, startNS: 50_000, endNS: 90_000)
        XCTAssertEqual(decoded.count, 2)
        XCTAssertEqual(decoded[0].transactionID, 0x001A)
        XCTAssertEqual(decoded[0].protocolID, 0)
        XCTAssertEqual(decoded[0].declaredLength, 6)
        XCTAssertEqual(decoded[0].unitID, 1)
        XCTAssertEqual(decoded[0].functionCode, 0x03)
        XCTAssertEqual(decoded[0].provenance, .modelTransaction)
        XCTAssertTrue(decoded[0].verification.crc.isInsufficientEvidence)
        XCTAssertTrue(decoded[0].verification.physicalTiming.isInsufficientEvidence)

        XCTAssertTrue(decoded[1].isException)
        XCTAssertEqual(decoded[1].transactionID, 0x001B)
        XCTAssertEqual(decoded[1].exceptionCode, 0x06)
        XCTAssertEqual(decoded[1].exceptionDescription, "从站忙")

        // 截断 MBAP/PDU
        let trunc = TraceDecoder.modbusTCPFromData(req03.prefix(9), startNS: 1000, endNS: 2000).first
        XCTAssertEqual(trunc?.isTruncated, true)

        // 非法 Protocol ID
        let badProto = Data([0x00, 0x01, 0x00, 0x07, 0x00, 0x06, 0x01, 0x03, 0x00, 0x00, 0x00, 0x01])
        let badParsed = TraceDecoder.modbusTCPFromData(badProto).first
        XCTAssertNotNil(badParsed?.headerError)
    }

    // MARK: - I²S 解码（正常、截断、左右声道互换与模型事务）

    func testI2SLineDecodeChannelSwapTruncatedAndModelTransactions() {
        let bck = TraceSource.gpio(Pin("PB10")!)
        let ws = TraceSource.gpio(Pin("PB12")!)
        let sd = TraceSource.gpio(Pin("PC3")!)

        // 1) 标准 Philips 16-bit 正负样本
        let stdFrame = TraceProtocolSampleGenerator.i2sLineFrame(
            bck: bck, ws: ws, sd: sd,
            samples: [(.left, 16384), (.right, -8192), (.left, -1), (.right, 32767)],
            wordBits: 16, philipsDelay: true, swapWSPolarity: false
        )
        let stdDecoded = TraceDecoder.i2sFromLine(stdFrame, bck: bck, ws: ws, sd: sd, config: I2SDecodeConfig(wordBits: 16, philipsDelay: true, leftChannelWhenWSLow: true))
        XCTAssertEqual(stdDecoded.count, 4)
        XCTAssertEqual(stdDecoded.map(\.channel), [.left, .right, .left, .right])
        XCTAssertEqual(stdDecoded.map(\.signedValue), [16384, -8192, -1, 32767])
        XCTAssertTrue(stdDecoded.allSatisfy { !$0.isTruncated && $0.provenance == .lineSignal })
        XCTAssertTrue(stdDecoded.allSatisfy { $0.verification.physicalTiming.isInsufficientEvidence })

        // 2) 左右声道互换样本（WS 极性反相）：默认解码检出声道互换，切换 leftChannelWhenWSLow=false 后恢复
        let swappedFrame = TraceProtocolSampleGenerator.i2sLineFrame(
            bck: bck, ws: ws, sd: sd,
            samples: [(.left, 12000), (.right, -4000)],
            wordBits: 16, philipsDelay: true, swapWSPolarity: true
        )
        let observedSwapped = TraceDecoder.i2sFromLine(swappedFrame, bck: bck, ws: ws, sd: sd, config: I2SDecodeConfig(wordBits: 16, philipsDelay: true, leftChannelWhenWSLow: true))
        XCTAssertEqual(observedSwapped.map(\.channel), [.right, .left])
        XCTAssertEqual(observedSwapped.map(\.signedValue), [12000, -4000])

        let correctedSwapped = TraceDecoder.i2sFromLine(swappedFrame, bck: bck, ws: ws, sd: sd, config: I2SDecodeConfig(wordBits: 16, philipsDelay: true, leftChannelWhenWSLow: false))
        XCTAssertEqual(correctedSwapped.map(\.channel), [.left, .right])
        XCTAssertEqual(correctedSwapped.map(\.signedValue), [12000, -4000])

        // 3) 截断样本
        let truncFrame = TraceProtocolSampleGenerator.i2sLineFrame(
            bck: bck, ws: ws, sd: sd,
            samples: [(.left, 0x1234), (.right, 0x5678)],
            wordBits: 16, philipsDelay: true, truncateLastWordToBits: 10
        )
        let truncDecoded = TraceDecoder.i2sFromLine(truncFrame, bck: bck, ws: ws, sd: sd)
        XCTAssertEqual(truncDecoded.count, 2)
        XCTAssertFalse(truncDecoded[0].isTruncated)
        XCTAssertTrue(truncDecoded[1].isTruncated)
        XCTAssertEqual(truncDecoded[1].capturedBits, 10)

        // 4) 模型事务 I²S 样本
        let modelSamples = TraceDecoder.i2sFromTransactions([
            I2STransactionInput(startNS: 1000, endNS: 2000, channel: .left, signedValue: -12345, wordBits: 16)
        ])
        XCTAssertEqual(modelSamples.first?.provenance, .modelTransaction)
        XCTAssertEqual(modelSamples.first?.signedValue, -12345)
        XCTAssertTrue(modelSamples.first?.verification.physicalTiming.isInsufficientEvidence == true)
    }
}

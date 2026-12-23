import Foundation
import LabCore

/// 53. v0.41.0 CAN、Modbus、I²S 解码离线自测
func checkProtocolDecode() throws {
    // 1) CAN：线级标准/扩展/远程帧（CRC-15 与位填充已验证，单线数字波形物理层时序标为证据不足）、错误 CRC、位填充错误、截断帧与模型事务
    let canPin = TraceSource.gpio(Pin("PA11")!)
    let canStd = TraceDecoder.canFromLine(
        TraceProtocolSampleGenerator.canLineSeries(
            source: canPin, id: 0x123, isExtended: false, isRemote: false,
            payload: [0xDE, 0xAD, 0xBE, 0xEF], bitrate: 500_000, startNS: 10_000
        ),
        bitrate: 500_000
    ).first
    let canExt = TraceDecoder.canFromLine(
        TraceProtocolSampleGenerator.canLineSeries(
            source: canPin, id: 0x18FF50E5, isExtended: true, isRemote: false,
            payload: [0xAA, 0xBB], bitrate: 500_000, startNS: 20_000
        ),
        bitrate: 500_000
    ).first
    let canRtr = TraceDecoder.canFromLine(
        TraceProtocolSampleGenerator.canLineSeries(
            source: canPin, id: 0x201, isExtended: false, isRemote: true,
            payload: [], dlc: 6, bitrate: 500_000, startNS: 30_000
        ),
        bitrate: 500_000
    ).first
    let canBadCRC = TraceDecoder.canFromLine(
        TraceProtocolSampleGenerator.canLineSeries(
            source: canPin, id: 0x123, payload: [0x11, 0x22], bitrate: 500_000, corruptCRC: true
        ),
        bitrate: 500_000
    ).first
    let canBadStuff = TraceDecoder.canFromLine(
        TraceProtocolSampleGenerator.canLineSeries(
            source: canPin, id: 0x123, payload: [0x00, 0x00], bitrate: 500_000, corruptStuffBitAt: 10
        ),
        bitrate: 500_000
    ).first
    let canTrunc = TraceDecoder.canFromLine(
        TraceProtocolSampleGenerator.canLineSeries(
            source: canPin, id: 0x321, payload: [0x10, 0x20, 0x30, 0x40],
            bitrate: 500_000, truncateAfterWireBits: 32
        ),
        bitrate: 500_000
    ).first
    let canModel = TraceDecoder.canFromTransactions([
        CANTransactionInput(startNS: 100_000, endNS: 150_000, identifier: 0x181,
                            isExtended: false, isRemote: false, dlc: 4, payload: [1, 2, 3, 4])
    ]).first
    let canOk = canStd?.identifier == 0x123 && canStd?.format == .standardData && canStd?.dlc == 4
        && canStd?.payload == [0xDE, 0xAD, 0xBE, 0xEF] && canStd?.provenance == .lineSignal
        && canStd?.verification.crc.isVerified == true && canStd?.verification.bitStuffing.isVerified == true
        && canStd?.verification.physicalTiming.isInsufficientEvidence == true
        && (canStd?.annotation.time ?? 0) == 10_000 && (canStd?.annotation.end ?? 0) > 10_000
        && canExt?.identifier == 0x18FF50E5 && canExt?.format == .extendedData && canExt?.verification.crc.isVerified == true
        && canRtr?.format == .standardRemote && canRtr?.dlc == 6 && canRtr?.payload.isEmpty == true
        && canBadCRC?.verification.crc.isFailed == true && canBadStuff?.verification.bitStuffing.isFailed == true
        && canTrunc?.isTruncated == true && canTrunc?.verification.crc.isInsufficientEvidence == true
        && canModel?.provenance == .modelTransaction
        && canModel?.verification.crc.isInsufficientEvidence == true
        && canModel?.verification.bitStuffing.isInsufficientEvidence == true
        && canModel?.verification.physicalTiming.isInsufficientEvidence == true
        && canModel?.annotation.time == 100_000 && canModel?.annotation.end == 150_000

    // 2) Modbus RTU：线级 UART 正常帧、错误 CRC、异常响应（0x83/0x02）、截断帧与无 CRC 模型事务
    let uartPin = TraceSource.gpio(Pin("PA3")!)
    let rtuNorm = Array(ModbusCRC16.append(to: Data([0x01, 0x03, 0x00, 0x00, 0x00, 0x02])))
    var rtuBad = rtuNorm; rtuBad[rtuBad.count - 1] ^= 0xFF
    let rtuExc = Array(ModbusCRC16.append(to: Data([0x01, 0x83, 0x02])))
    let rtuTrunc: [UInt8] = [0x01, 0x03, 0x00, 0x00, 0x00]
    let rtuDecoded = TraceDecoder.modbusRTUFromUART(
        TraceProtocolSampleGenerator.uartLineSeries(
            source: uartPin, frames: [rtuNorm, rtuBad, rtuExc, rtuTrunc], baud: 115_200, startNS: 10_000
        ),
        baud: 115_200
    )
    let rtuModelRaw: [UInt8] = [0x01, 0x03, 0x00, 0x00, 0x00, 0x02]
    let rtuModelBytes: [TimedTraceByte] = rtuModelRaw.enumerated().map { idx, byte in
        TimedTraceByte(startNS: Int64(1000 + idx * 100), endNS: Int64(1090 + idx * 100), value: byte)
    }
    let rtuModelNoCRC = TraceDecoder.modbusRTUFromBytes(
        rtuModelBytes,
        provenance: .modelTransaction, includesCRCBytes: false
    ).first
    let rtuOk = rtuDecoded.count == 4
        && rtuDecoded[0].stationAddress == 1 && rtuDecoded[0].functionCode == 0x03
        && rtuDecoded[0].data == [0x00, 0x00, 0x00, 0x02] && rtuDecoded[0].provenance == .lineSignal
        && rtuDecoded[0].verification.crc.isVerified && rtuDecoded[0].verification.physicalTiming.isInsufficientEvidence
        && rtuDecoded[0].annotation.time == 10_000 && rtuDecoded[0].annotation.end > 10_000
        && rtuDecoded[1].verification.crc.isFailed && !rtuDecoded[1].isTruncated
        && rtuDecoded[2].isException && rtuDecoded[2].exceptionCode == 0x02 && rtuDecoded[2].exceptionDescription == "非法数据地址"
        && rtuDecoded[3].isTruncated && rtuDecoded[3].verification.crc.isInsufficientEvidence
        && rtuModelNoCRC?.provenance == .modelTransaction && rtuModelNoCRC?.verification.crc.isInsufficientEvidence == true

    // 3) Modbus TCP：粘包正常帧 + 异常响应（0x83/0x06）、截断 MBAP 与非法协议 ID
    let tcpReq = ModbusTCPCodec.buildReadHoldingRegisters(transactionId: 0x001A, unitId: 1, start: 0, count: 4)
    let tcpExc = ModbusTCPCodec.buildMBAPFrame(transactionId: 0x001B, unitId: 2, pdu: Data([0x83, 0x06]))
    var tcpBuf = Data(); tcpBuf.append(tcpReq); tcpBuf.append(tcpExc)
    let tcpDecoded = TraceDecoder.modbusTCPFromData(tcpBuf, startNS: 50_000, endNS: 90_000)
    let tcpTrunc = TraceDecoder.modbusTCPFromData(tcpReq.prefix(9), startNS: 1000, endNS: 2000).first
    let tcpBadProto = TraceDecoder.modbusTCPFromData(Data([0x00, 0x01, 0x00, 0x07, 0x00, 0x06, 0x01, 0x03, 0x00, 0x00, 0x00, 0x01])).first
    let tcpOk = tcpDecoded.count == 2
        && tcpDecoded[0].transactionID == 0x001A && tcpDecoded[0].unitID == 1 && tcpDecoded[0].functionCode == 0x03
        && tcpDecoded[0].provenance == .modelTransaction
        && tcpDecoded[0].verification.crc.isInsufficientEvidence && tcpDecoded[0].verification.physicalTiming.isInsufficientEvidence
        && tcpDecoded[1].isException && tcpDecoded[1].exceptionCode == 0x06 && tcpDecoded[1].exceptionDescription == "从站忙"
        && tcpTrunc?.isTruncated == true && tcpBadProto?.headerError != nil

    // 4) I²S：Philips 16-bit 正常立体声样本、左右声道互换检出与极性翻转恢复、截断样本与模型事务
    let bck = TraceSource.gpio(Pin("PB10")!)
    let ws = TraceSource.gpio(Pin("PB12")!)
    let sd = TraceSource.gpio(Pin("PC3")!)
    let i2sStd = TraceDecoder.i2sFromLine(
        TraceProtocolSampleGenerator.i2sLineFrame(
            bck: bck, ws: ws, sd: sd,
            samples: [(.left, 16384), (.right, -8192), (.left, -1), (.right, 32767)],
            wordBits: 16, philipsDelay: true, swapWSPolarity: false
        ),
        bck: bck, ws: ws, sd: sd,
        config: I2SDecodeConfig(wordBits: 16, philipsDelay: true, leftChannelWhenWSLow: true)
    )
    let i2sSwapFrame = TraceProtocolSampleGenerator.i2sLineFrame(
        bck: bck, ws: ws, sd: sd,
        samples: [(.left, 12000), (.right, -4000)],
        wordBits: 16, philipsDelay: true, swapWSPolarity: true
    )
    let i2sSwapObs = TraceDecoder.i2sFromLine(
        i2sSwapFrame, bck: bck, ws: ws, sd: sd,
        config: I2SDecodeConfig(wordBits: 16, philipsDelay: true, leftChannelWhenWSLow: true)
    )
    let i2sSwapFix = TraceDecoder.i2sFromLine(
        i2sSwapFrame, bck: bck, ws: ws, sd: sd,
        config: I2SDecodeConfig(wordBits: 16, philipsDelay: true, leftChannelWhenWSLow: false)
    )
    let i2sTrunc = TraceDecoder.i2sFromLine(
        TraceProtocolSampleGenerator.i2sLineFrame(
            bck: bck, ws: ws, sd: sd,
            samples: [(.left, 0x1234), (.right, 0x5678)],
            wordBits: 16, philipsDelay: true, truncateLastWordToBits: 10
        ),
        bck: bck, ws: ws, sd: sd
    )
    let i2sModel = TraceDecoder.i2sFromTransactions([
        I2STransactionInput(startNS: 1000, endNS: 2000, channel: .left, signedValue: -12345, wordBits: 16)
    ]).first
    let i2sOk = i2sStd.count == 4 && i2sStd.map(\.channel) == [.left, .right, .left, .right]
        && i2sStd.map(\.signedValue) == [16384, -8192, -1, 32767]
        && i2sStd.allSatisfy { !$0.isTruncated && $0.provenance == .lineSignal && $0.verification.physicalTiming.isInsufficientEvidence }
        && i2sSwapObs.map(\.channel) == [.right, .left] && i2sSwapObs.map(\.signedValue) == [12000, -4000]
        && i2sSwapFix.map(\.channel) == [.left, .right] && i2sSwapFix.map(\.signedValue) == [12000, -4000]
        && i2sTrunc.count == 2 && !i2sTrunc[0].isTruncated && i2sTrunc[1].isTruncated && i2sTrunc[1].capturedBits == 10
        && i2sModel?.provenance == .modelTransaction && i2sModel?.signedValue == -12345
        && i2sModel?.verification.physicalTiming.isInsufficientEvidence == true

    // 5) InstrumentSettings 旧工程向后兼容与新增解码器校验
    let legacyJSON = """
    {"logic":false,"decoder":"UART","decoderPins":[null,null,null,null],"baud":115200,"bits":8,"stops":1,"spiMode":0,"parity":"无","msb":true,"csHigh":false,"scopeConfig":{"sources":[36,0],"mode":0,"trigger":0,"level":1650,"windowNS":100000000,"pretrigger":50,"bufferMiB":32},"logicConfig":{"sources":[0,36],"mode":0,"trigger":0,"level":1650,"windowNS":100000000,"pretrigger":50,"bufferMiB":32},"styles":{"0":{"name":"CH1","volts":1.0,"shift":0.5}},"scopeCursors":[0.3,0.7],"logicCursors":[0.3,0.7],"scopeZoom":0,"logicZoom":0}
    """
    let legacy = try JSONDecoder().decode(InstrumentSettings.self, from: Data(legacyJSON.utf8))
    var settingsOk = legacy.canBitrate == 500_000 && legacy.i2sWordBits == 16
        && legacy.i2sPhilipsDelay && !legacy.i2sSwapChannels
    for name in ["CAN", "Modbus RTU", "Modbus TCP", "I²S"] {
        var st = legacy
        st.decoder = name
        let rt = try JSONDecoder().decode(InstrumentSettings.self, from: try JSONEncoder().encode(st))
        if rt.decoder != name { settingsOk = false }
    }

    try check(canOk && rtuOk && tcpOk && i2sOk && settingsOk,
              "CAN/Modbus/I²S 协议解码：正常/截断/错误校验/异常响应/左右声道互换样本、线级与模型事务来源区分、证据不足守卫与原始区间定位")
}

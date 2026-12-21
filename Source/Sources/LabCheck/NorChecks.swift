import Foundation
import LabCore

func checkNOR(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    try lab.advance(milliseconds: 100)
    let snap = try lab.storageSnapshot(.nor)
    print("NOR", snap.state, snap.events)
    try check(try lab.readRAMWord(0x20000018) == 0x407e, "W25Q64 状态轮询正常退出")
    try check(try lab.readRAMWord(0x20000000) == 2, "06h 设置 WEL")
    try check(try lab.readRAMWord(0x20000004) == 0x24 && lab.readRAMWord(0x20000008) == 0x40, "01h 与 31h 配置底部保护和 CMP")
    try check(try lab.readRAMWord(0x2000000c) & 1 == 1 && lab.readRAMWord(0x20000010) == 0x24, "页编程 BUSY 置位、完成后 BUSY 和 WEL 清零")
    try check(try lab.readRAMWord(0x20000014) == 0xa5 && snap.bytes[0x30] == 0xa5, "NOR SPI 读回与落盘内容一致")
    try check(snap.state == "24 40 READY 020000-7FFFFF", "CMP 反转后的保护范围")
    for reason in ["NO_WEL", "PROTECTED", "BUSY"] {
        try check(snap.events.contains { $0.hasSuffix(" " + reason) }, "拒绝非法页编程 " + reason)
    }
}

func checkProtection(install: RenodeInstallation, firmware: Firmware) throws {
    for locked in [false, true] {
        var options = BoardOptions()
        options.norWPLow = locked
        options.eepromWPHigh = locked
        let lab = try LabSession(install: install, firmware: firmware, options: options)
        try lab.advance(milliseconds: 100)
        let nor = try lab.storageSnapshot(.nor)
        let ee = try lab.storageSnapshot(.eeprom)
        let wire = try lab.eepromEvents()
        try check(wire.contains { !$0.gpio && $0.phase == .write && $0.reply == (locked ? .protected : .wrap) && $0.ninth == nil },
                  "硬件 I²C1 记录写保护或回绕，不推断第九拍")
        print("WP", locked, nor.state, nor.events, ee.events)
        try check(try lab.readRAMWord(0x20000014) == 0x407e, "写保护对照实验完成")
        try check(try lab.readRAMWord(0x20000000) == 2 && lab.readRAMWord(0x20000004) == 0, "QE 置位时 /WP 不锁定 SR")
        let expected: UInt32 = locked ? 0 : 1
        try check(try lab.readRAMWord(0x20000008) == (locked ? 0x80 : 0) &&
                  lab.readRAMWord(0x2000000c) == expected && lab.readRAMWord(0x20000010) == expected,
                  "状态锁拦截 31h，SR2 读回未改变")
        let reason = locked ? "SRP_LOCK" : "SRL_LOCK"
        try check(nor.events.contains { $0.hasSuffix(reason) } && nor.bytes[0x30] == 0xa5,
                  reason + " 不影响未保护区域的页编程")
        if locked {
            try check(ee.events.contains { $0.hasSuffix("WP_HIGH") } && ee.bytes.allSatisfy { $0 == 255 },
                      "AT24C02 WP 高电平拒绝整页写入")
        } else {
            try check(ee.events.contains { $0.hasSuffix("WRAP") } && ee.bytes[7] == 0x5a &&
                      ee.bytes[0] == 0xc3 && ee.bytes[8] == 255, "AT24C02 从 07 回绕至 00")
        }
    }
}

func checkPages(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    let initial = try lab.storageSnapshot(.nor)
    try check(try lab.lastNORProgram() == nil, "运行前没有已完成的页编程")
    try lab.advance(milliseconds: 100)
    let snap = try lab.storageSnapshot(.nor)
    let records = snap.events.compactMap(NORTransaction.init)
    print("SPI1", snap.state, snap.events.count, records.map { "\($0.title) \($0.payloadCount) B \($0.result)" })
    let expected = Data((0..<256).map { UInt8($0) })
    try check(snap.bytes.prefix(256) == expected && lab.debugMemory(0x20000000, count: 256) == expected,
              "W25Q64 整页 256 B 读回与 RAM 一致")
    try check(records.contains { $0.opcode == 2 && $0.length == 260 && !$0.wraps && $0.payload == expected },
              "SPI 页编程保留完整 256 B MOSI")
    try check(records.contains { $0.opcode == 3 && $0.payload == expected }, "SPI 整页读保留完整 MISO")
    try check(records.contains { $0.opcode == 11 && $0.payload == Data([0xcc]) } &&
              lab.readRAMWord(0x20000100) == 0xcc, "快速读取排除 dummy 字节")
    try check(records.contains { $0.wraps && $0.destination(2) == 0x100 && $0.destination(3) == 0x101 },
              "SPI 事务识别页内回绕")
    guard let program = try lab.lastNORProgram() else { throw LabFailure("FAIL missing completed program") }
    try check(program.address == 0x1fe && program.count == 4 && program.wraps &&
              program.before.allSatisfy { $0 == 255 } && program.changed == [0,1,254,255],
              "页编程完成前后只改变 4 B")
    try check(program.after == snap.bytes.subdata(in: 256..<512) && program.after[0] == 0xcc &&
              program.after[1] == 0xdd && program.after[254] == 0xaa && program.after[255] == 0xbb &&
              snap.bytes[512] == 255, "历史页与介质一致，回绕未触及下一页")
    let diff = NORPageDiff(baseline: initial.bytes, current: snap.bytes)
    try check(diff?.pages == [0,1] && diff?.byteCount == 259, "整片对比 2 页 259 B，排除未改变的 FF")
}

func checkErase(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    try check(try lab.norErase() == nil, "新会话尚未执行擦除")
    try lab.armTrace(SPICapture.config)
    try lab.advance(milliseconds: 15)
    try lab.stopTrace()
    let early = try lab.storageSnapshot(.nor)
    let id = try lab.readRAMWord(0x20000000)
    let events = early.events.compactMap(NORTransaction.init)
    print("GPIO SPI", hex(id), early.state, early.events, try lab.debugRegisters())
    try check(id & 0xffffff == 0x1740ef && events.contains { $0.opcode == 0x9f && $0.gpioMode == 0 },
              "软件 SPI 模式 0 读回 EF 40 17")
    guard let frame = try lab.traceFrame(), let jedec = events.first(where: { $0.opcode == 0x9f }) else {
        throw LabFailure("FAIL SPI frame or ID missing")
    }
    let bits = SPICapture(jedec, frame: frame, config: SPICapture.config)
    if bits == nil {
        print("SPI frame:", frame.start, frame.availableFrom, frame.omitted, frame.events.count,
              frame.events.prefix(115).map { "\($0.time)/\($0.source)=\($0.value)" })
    }
    try check(bits?.samples.count == 32 && bits?.window(byte: 3) != nil, "模式 0 逐位匹配 32 个实采上升沿")
    let mode3 = events.filter { $0.opcode == 3 && $0.gpioMode == 3 }
    try check(mode3.count == 2 && mode3.allSatisfy {
        SPICapture($0, frame: frame, config: SPICapture.config)?.samples.count == 40
    }, "模式 3 逐位核对地址及读回")
    let first = try lab.readRAMWord(0x20000004)
    try check(first & 0xffff == 0x3412 && first & 0x10000 != 0, "软件 SPI 模式 3 读回页数据及 BUSY")
    try check(try lab.norChanges().allSatisfy { !$0.erase }, "正在执行的擦除不进入完成历史")
    guard let busy = try lab.norErase() else { throw LabFailure("FAIL 缺少扇区擦除记录") }
    try check(busy.busy && busy.address == 0x1234 && busy.range == 0x1000..<0x2000 &&
              busy.durationUS == 20_000 && busy.verify(early.bytes) == nil, "20h 非对齐请求定位 4 KiB 扇区")
    try check(early.bytes[0x1000] == 0x12 && early.bytes[0x1fff] == 0x34 &&
              events.contains { $0.gpioMode == 3 && $0.opcode == 6 && $0.result == "BUSY" },
              "擦除中保留旧镜像并拒绝写使能")
    try lab.advance(milliseconds: 20)
    let history = try lab.norChanges()
    try check(history.first?.erase == true && history.first?.address == 4096 && history.first?.changed == 2,
              "历史记录扇区实际擦除地址和变化字节数")
    let snap = try lab.storageSnapshot(.nor)
    guard let done = try lab.norErase(), let result = done.verify(snap.bytes) else {
        throw LabFailure("FAIL 擦除未完成")
    }
    let words = try lab.readRAMWord(0x20000008)
    try check(try lab.readRAMWord(0x2000000c) == 0x407e && words == 0xa5ffff5a,
              "软件 SPI 读回相邻扇区边界 5A FF FF A5")
    try check(done.changed == 2 && result.checked == 4096 && result.failures == 0 &&
              snap.bytes[0xfff] == 0x5a && snap.bytes[0x2000] == 0xa5, "整扇区校验通过，相邻数据完整")
    try check(try lab.lastNORProgram()?.verification?.failures == 0, "历史页编程按提交时数据校验")
    let reads = snap.events.compactMap(NORTransaction.init).compactMap { $0.verifyRead(snap.bytes) }
    try check(reads.count == 6 && reads.prefix(4).allSatisfy { $0.failures == 0 } &&
              reads.suffix(2).allSatisfy { $0.failures == 1 }, "区分擦除前后的读回与当前镜像差异")
}

func checkCrossPage(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    try lab.advance(milliseconds: 15)
    let snap = try lab.storageSnapshot(.nor)
    let log = snap.events.reversed().compactMap(NORTransaction.init)
    let writes = log.filter { $0.opcode == 2 && !$0.rejected }
    let expected = Data((0..<300).map { UInt8(truncatingIfNeeded: $0) })
    print("Cross-page", log.map { "\($0.title) \($0.payloadCount) B \($0.result)" })
    try check(writes.map(\.payloadCount) == [2,256,42] && writes.compactMap(\.address) == [254,256,512] &&
              writes.allSatisfy { !$0.wraps && $0.result == "ACCEPT" }, "300 B 跨页写分为 2、256、42 B")
    try check(log.filter { $0.opcode == 6 }.count == 3 && log.filter { $0.opcode == 5 }.count == 3,
              "跨页每段独立写使能和轮询")
    try check(log.filter { $0.diagnosis != nil }.count == 2 && log.first?.result == "NO_WEL",
              "诊断缺少写使能与 24 位地址不完整")
    try check(snap.bytes.subdata(in: 254..<554) == expected && snap.bytes[253] == 255 && snap.bytes[554] == 255 &&
              snap.bytes[0] == 255, "三页镜像逐字节一致，相邻地址保持 FF")
    guard let read = log.last else { throw LabFailure("FAIL 连续读取未发生") }
    try check(read.opcode == 3 && read.length == 304 && read.payload == expected &&
              read.verifyRead(snap.bytes)?.failures == 0 && read.destination(299) == 553,
              "单次片选连续读回 300 B 并核对末地址 0x000229")
    try check(try lab.readRAMWord(0x2000012c) == 0 && lab.readRAMWord(0x20000130) == 0x407e,
              "固件端 300 B 连续读回校验零差异")
}

func checkW25Q128(install: RenodeInstallation, firmware: Firmware) throws {
    var options = BoardOptions()
    options.norModel = .w25q128
    let lab = try LabSession(install: install, firmware: firmware, options: options)
    let info = try lab.norChipInfo()
    try check(info.capacityBytes == 16 * 1024 * 1024 && info.jedecCapacityID == 0x18 && info.deviceID == 0x17 && info.model == .w25q128,
              "W25Q128 芯片参数（16 MiB · JEDEC EF 40 18 · Device ID 0x17）生效")
    let highBytes = try lab.inspectMedia(.nor, offset: 0xFFFFE0, count: 32)
    try check(highBytes.count == 32 && highBytes.allSatisfy { $0 == 0xFF },
              "W25Q128 高位地址 0xFFFFE0–0xFFFFFF 可正常读取")
    let snap = try lab.storageSnapshot(.nor)
    try check(snap.bytes.count == 16 * 1024 * 1024, "W25Q128 存储快照完整返回 16 MiB 镜像")
}

func checkExternalSRAM(install: RenodeInstallation, firmware: Firmware) throws {
    let sramId = UUID()
    var options = BoardOptions()
    options.externalSRAMs = [
        ExternalSRAMAttachment(
            id: sramId,
            config: ExternalSRAMConfiguration(model: .is62wv51216, subbank: .ne3, strictFSMC: false, writeProtect: false, initPattern: .zero)
        )
    ]
    let lab = try LabSession(install: install, firmware: firmware, options: options)
    let initSnap = try lab.externalSRAMSnapshot(sramId)
    try check(initSnap.bank == 3 && initSnap.sizeBytes == 1024 * 1024 && initSnap.nonZeroBytes == 0,
              "IS62WV51216 默认挂载 FSMC NE3 (0x68000000)，1 MiB 清零就绪")
    let payload = Data([0xDE, 0xAD, 0xBE, 0xEF, 0x11, 0x22, 0x33, 0x44])
    try lab.externalSRAMPoke(sramId, offset: 0x080000, data: payload)
    let readBack = try lab.externalSRAMInspect(sramId, offset: 0x080000, count: 8)
    try check(readBack == payload, "IS62WV51216 高位偏移 0x080000 读写一致")
    try lab.externalSRAMFill(sramId, pattern: .aa55)
    let patBytes = try lab.externalSRAMInspect(sramId, offset: 0x0FFFFC, count: 4)
    try check(patBytes == Data([0x55, 0xAA, 0x55, 0xAA]), "IS62WV51216 0xAA55 填充覆盖至末地址 0x0FFFFF")
    try lab.externalSRAMSetWriteProtect(sramId, enabled: true)
    try lab.externalSRAMSetStrictFSMC(sramId, enabled: true)
    let wpSnap = try lab.externalSRAMSnapshot(sramId)
    try check(wpSnap.writeProtect && wpSnap.strictFSMC, "IS62WV51216 在线写保护与严格 BCR 门控开关生效")
    try lab.externalSRAMReset(sramId)
    let resetSnap = try lab.externalSRAMSnapshot(sramId)
    try check(resetSnap.nonZeroBytes == 0 && !resetSnap.writeProtect, "IS62WV51216 复位恢复初始状态")
}

func checkMicroSD(install: RenodeInstallation, firmware: Firmware) throws {
    var options = BoardOptions()
    options.inserted = true
    options.cardSPI = false
    options.sdCapacity = .gb4
    let lab = try LabSession(install: install, firmware: firmware, options: options)
    let sdSnap = try lab.sdioSnapshot()
    try check(sdSnap.inserted && sdSnap.capacityBytes == 4 * 1024 * 1024 * 1024 && sdSnap.highCapacity,
              "4 GiB SDHC 稀疏镜像成功挂载至 SDIO 控制器")
    let bootBytes = try lab.inspectMedia(.card, offset: 0, count: 16)
    try check(bootBytes[0] == 0xEB && bootBytes[1] == 0x58 && bootBytes[2] == 0x90,
              "4 GiB SDHC 镜像 FAT32 引导扇区签名就绪")
    let report = try lab.inspectFatFs()
    try check(report.isValid && report.fsType == .fat32 && report.fatCopiesConsistent && report.fsInfoValid && report.totalClusters > 65525,
              "4 GiB SDHC 镜像通过 FatFs FAT32 完整性校验")
}

func checkUSBMSC(install: RenodeInstallation, firmware: Firmware) throws {
    let driveId = UUID()
    var options = BoardOptions()
    options.usbFlashDrives = [
        USBFlashDriveAttachment(
            id: driveId,
            config: USBFlashDriveConfiguration(capacity: .mb128, volumeLabel: "STM32USB", initialAttached: true, writeProtect: false, autoEnumerate: true)
        )
    ]
    let lab = try LabSession(install: install, firmware: firmware, options: options)
    let snap = try lab.usbFlashDriveSnapshot(driveId)
    try check(snap.attached && snap.hostState == .mscReady && snap.usbAddress == 1 && snap.capacityBytes == 128 * 1024 * 1024,
              "USB U 盘 (128 MiB FAT32) 自动枚举进入 MSC 就绪状态")
    let inqRes = try lab.usbFlashDriveSubmitCBW(driveId, cbw: try USBMSCBOT.inquiryCBW(tag: 1))
    let inq = try USBMSCBOT.parseInquiry(inqRes.dataIn)
    try check(inqRes.csw.status == .passed && inq.vendor == "XYDLAB" && inq.product == "STM32F4-MSC" && inq.removable,
              "SCSI INQUIRY (0x12) 返回可移动块设备与厂商/产品标识")
    let capRes = try lab.usbFlashDriveSubmitCBW(driveId, cbw: try USBMSCBOT.readCapacity10CBW(tag: 2))
    let cap = try USBMSCBOT.parseReadCapacity10(capRes.dataIn)
    try check(capRes.csw.status == .passed && cap.blockSize == 512 && cap.totalBytes == 128 * 1024 * 1024,
              "SCSI READ CAPACITY(10) (0x25) 返回 128 MiB 扇区几何")
    let rdRes = try lab.usbFlashDriveSubmitCBW(driveId, cbw: try USBMSCBOT.read10CBW(tag: 3, lba: 0, blocks: 1))
    try check(rdRes.csw.status == .passed && rdRes.dataIn.count == 512 && rdRes.dataIn[510] == 0x55 && rdRes.dataIn[511] == 0xAA,
              "SCSI READ(10) (0x28) 成功读取 LBA 0 FAT32 引导扇区")
    try lab.usbFlashDriveSetWriteProtect(driveId, enabled: true)
    let wpRes = try lab.usbFlashDriveSubmitCBW(driveId, cbw: try USBMSCBOT.write10CBW(tag: 4, lba: 200, blocks: 1), dataOut: Data(repeating: 0xAA, count: 512))
    let wpSnap = try lab.usbFlashDriveSnapshot(driveId)
    try check(wpRes.csw.status == .failed && wpSnap.senseKey == 0x07 && wpSnap.asc == 0x27,
              "写保护模式下 SCSI WRITE(10) (0x2A) 返回 CSW 失败与 Sense 07/27")
    let fatReport = try lab.usbFlashDriveInspectFatFs(driveId)
    try check(fatReport.isValid && fatReport.fsType == .fat32 && fatReport.fatCopiesConsistent,
              "USB U 盘底层镜像通过 FatFs FAT32 完整性校验")
}

func checkPowerCut(install: RenodeInstallation, firmware: Firmware) throws {
    let ctrlId = UUID()
    var options = BoardOptions()
    options.inserted = true
    options.sdCapacity = .mb32
    options.powerCutControllers = [
        PowerCutAttachment(
            id: ctrlId,
            config: PowerCutConfiguration(
                target: .microSD,
                triggerMode: .midWrite,
                corruptionMode: .tornWrite,
                cutAtPercent: 50,
                nominalVoltageMV: 3300,
                brownoutThresholdMV: 2700
            )
        )
    ]
    let lab = try LabSession(install: install, firmware: firmware, options: options)
    let initSnap = try lab.powerCutSnapshot(ctrlId)
    try check(initSnap.powerOn && initSnap.railVoltageMV == 3300 && initSnap.integrityState == .clean,
              "可控断电装置初始上电正常，供电轨 3300 mV 且基线校验一致")
    let testRes = try lab.powerCutSimulateMidWrite(ctrlId, offset: 0, totalBytes: 256, payloadHex: "55")
    try check(testRes.bytesWritten == 128 && testRes.bytesExpected == 256 && testRes.integrityState == .tornWrite
              && testRes.actualCRC != testRes.baselineCRC && testRes.actualCRC != testRes.expectedCRC,
              "写入至 50% 进度断电产生撕裂写入 (128/256 B) 且 CRC-32 检出不一致")
    let afterCutSnap = try lab.powerCutSnapshot(ctrlId)
    try check(!afterCutSnap.powerOn && afterCutSnap.cutEvents == 1 && afterCutSnap.tornWrites == 1,
              "断电后供电轨归零并累计 1 次断电与 1 次撕裂写入事件")
    let restored = try lab.powerCutRestoreBaseline(ctrlId)
    try check(restored.powerOn && restored.integrityState == .recovered && restored.currentCRC == restored.baselineCRC && restored.recoveriesSucceeded == 1,
              "从基线快照回滚并重新上电后 CRC-32 恢复一致")
    let fatRecovery = try lab.powerCutRunFatFsRecovery(ctrlId)
    try check(fatRecovery.beforeValid && !fatRecovery.afterCutValid && fatRecovery.afterRecoveryValid,
              "FatFs 双表同步断电损坏被成功检出，并通过 FAT1 副本修复恢复一致")
}

private func sdioTestPattern(length: Int, seed: UInt8) -> Data {
    var data = Data(count: length)
    let base = Int(seed) * 29
    for i in 0..<length {
        data[i] = UInt8((base + i * 7 + (i >> 8)) & 0xFF)
    }
    return data
}

func checkSDIOFatFs(install: RenodeInstallation, firmware: Firmware) throws {
    let fm = FileManager.default
    let baseDir = fm.temporaryDirectory.appendingPathComponent("stm32-sdio-orig-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: baseDir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: baseDir) }

    let originalImage = baseDir.appendingPathComponent(MicroSDCapacity.mb32.imageFilename)
    try FatFsImageBuilder.createImage(at: originalImage, capacity: .mb32)
    let baselineHash = try FatFsValidator.fileSHA256(url: originalImage)

    // 1. 正常挂载、511/512/513/2560 B 跨块写入、同步、关闭、重挂载校验 + 容量不足 + 传输超时注入
    let isoNormal = try FatFsValidator.makeIsolatedCopy(from: originalImage, filename: MicroSDCapacity.mb32.imageFilename)
    defer { isoNormal.cleanup() }
    do {
        var opts = BoardOptions()
        opts.storage = isoNormal.tempDirectory
        opts.inserted = true
        opts.sdCapacity = .mb32
        opts.sdReadOnly = false
        let session = try LabSession(install: install, firmware: firmware, options: opts) { print($0) }
        try session.advance(milliseconds: 50)

        let magic = try session.readRAMWord(0x2000_0000)
        let doneFlag = try session.readRAMWord(0x2000_0004)
        let remountMask = try session.readRAMWord(0x2000_000C)
        let irqDataEnd = try session.readRAMWord(0x2000_0010)
        let irqDTimeout = try session.readRAMWord(0x2000_0014)
        let oobOk = try session.readRAMWord(0x2000_001C)

        try check(magic == 0x5344_4653 && doneFlag == 0xCAFE_0001,
                  "SDIO 固件完成初始化、FAT16 挂载、四文件写入与重挂载校验 (done=0x\(String(doneFlag, radix: 16)))")
        try check(remountMask == 0x0F,
                  "固件重挂载后逐字节核验 F511/F512/F513/MULTI 全部通过 (mask=0x\(String(remountMask, radix: 16)))")
        try check(irqDataEnd >= 10,
                  "SDIO NVIC@49 中断路径已触发 DATAEND 完成中断 (irq_dataend=\(irqDataEnd))")
        try check(oobOk == 1 && irqDTimeout >= 1,
                  "超出 32 MiB 容量的越界写入触发 DTIMEOUT 与中断告警 (oob=\(oobOk), dtimeout=\(irqDTimeout))")

        let snap = try session.sdioSnapshot()
        try check(snap.inserted && snap.busWidth.rawValue == 4 && !snap.readOnly && snap.dmaRxBlocks > 0 && snap.dmaTxBlocks > 0
                  && snap.dmaRxBytes >= 4096 && snap.dmaTxBytes >= 4096,
                  "SDIO 4-bit 总线与 DMA2 Stream3/6 通道 4 读写路径统计正确 (rx=\(snap.dmaRxBytes) B, tx=\(snap.dmaTxBytes) B)")

        // 固件已暂停并同步完毕：FatFsValidator 仅做独立只读检查，避免并发写同一镜像
        let report = try FatFsValidator.inspect(url: isoNormal.copyURL)
        try check(report.isValid && report.fsType == .fat16 && report.fatCopiesConsistent && report.rootEntries.count == 4,
                  "FatFsValidator 独立只读校验通过（FAT16、FAT1/FAT2 一致、4 个根目录文件）")
        let cases: [(String, Int, UInt8)] = [
            ("F511.BIN", 511, 1),
            ("F512.BIN", 512, 2),
            ("F513.BIN", 513, 3),
            ("MULTI.BIN", 2560, 4)
        ]
        for (name, len, seed) in cases {
            let res = try FatFsValidator.verifyFile(url: isoNormal.copyURL, name: name, expected: sdioTestPattern(length: len, seed: seed))
            try check(res.passed, "独立只读比对 \(name) 长度(\(res.actualLength)/\(len) B)与逐字节内容一致")
        }

        // 注入传输超时并通知固件邮箱触发读块探针
        try session.sdioSetInjectDataTimeout(true)
        let toSnap = try session.sdioSnapshot()
        try check(toSnap.timeoutInjected, "SDIO 数据传输超时注入开关已生效")
        try session.writeRAMWord(0x2000_0040, value: 1)
        try session.advance(milliseconds: 20)
        let mbDone = try session.readRAMWord(0x2000_0040)
        let timeoutOk = try session.readRAMWord(0x2000_0044)
        let irqDTimeoutAfter = try session.readRAMWord(0x2000_0014)
        try check(mbDone == 2 && timeoutOk == 1 && irqDTimeoutAfter > irqDTimeout,
                  "注入传输超时后固件捕获 DTIMEOUT 并触发 SDIO 中断 (dtimeout \(irqDTimeout)->\(irqDTimeoutAfter))")
    }
    try check(try isoNormal.verifyOriginalUnchanged(), "正常与超时测试仅使用临时副本，用户原镜像 SHA-256 未变")

    // 2. 只读卡保护场景：CMD24 写入返回 WP_VIOLATION，镜像字节未被修改
    let isoRO = try FatFsValidator.makeIsolatedCopy(from: originalImage, filename: MicroSDCapacity.mb32.imageFilename)
    defer { isoRO.cleanup() }
    let roBeforeHash = try FatFsValidator.fileSHA256(url: isoRO.copyURL)
    do {
        var opts = BoardOptions()
        opts.storage = isoRO.tempDirectory
        opts.inserted = true
        opts.sdCapacity = .mb32
        opts.sdReadOnly = true
        let session = try LabSession(install: install, firmware: firmware, options: opts) { print($0) }
        try session.advance(milliseconds: 50)
        let roDone = try session.readRAMWord(0x2000_0004)
        let roOk = try session.readRAMWord(0x2000_0020)
        let snap = try session.sdioSnapshot()
        try check(roDone == 0xDEAD_0002 && roOk == 1 && snap.readOnly && snap.errorCount > 0,
                  "只读 microSD 卡拒绝写入并返回 R1 WP_VIOLATION (err=\(snap.errorCount))")
    }
    let roAfterHash = try FatFsValidator.fileSHA256(url: isoRO.copyURL)
    try check(roAfterHash == roBeforeHash && (try isoRO.verifyOriginalUnchanged()),
              "只读场景下卡镜像副本与原镜像摘要均保持不变")

    // 3. 无卡场景：CMD8 触发 CTIMEOUT 与 SDIO 中断
    do {
        var opts = BoardOptions()
        opts.inserted = false
        let session = try LabSession(install: install, firmware: firmware, options: opts) { print($0) }
        try session.advance(milliseconds: 50)
        let ncDone = try session.readRAMWord(0x2000_0004)
        let ncOk = try session.readRAMWord(0x2000_0024)
        let irqCTimeout = try session.readRAMWord(0x2000_0018)
        let snap = try session.sdioSnapshot()
        try check(ncDone == 0xDEAD_0001 && ncOk == 1 && irqCTimeout >= 1 && !snap.inserted && snap.errorCount > 0,
                  "无卡启动时 CMD8 触发 CTIMEOUT 与 SDIO 中断 (ctimeout=\(irqCTimeout))")
    }

    let finalHash = try FatFsValidator.fileSHA256(url: originalImage)
    try check(finalHash == baselineHash, "全部 SDIO/FatFs 验收结束后原镜像 SHA-256 摘要完全一致")
}

func checkFlashPowerCut(install: RenodeInstallation, firmware: Firmware) throws {
    let fm = FileManager.default
    let workDir = fm.temporaryDirectory.appendingPathComponent("stm32-flash-pwrcut-\(UUID().uuidString)", isDirectory: true)
    let norDir = workDir.appendingPathComponent("nor-media", isDirectory: true)
    let sdBaseDir = workDir.appendingPathComponent("sd-orig", isDirectory: true)
    try fm.createDirectory(at: norDir, withIntermediateDirectories: true)
    try fm.createDirectory(at: sdBaseDir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: workDir) }

    let ctrlId = UUID()
    func makeNorOptions() -> BoardOptions {
        var opts = BoardOptions()
        opts.storage = norDir
        opts.inserted = false
        opts.powerCutControllers = [
            PowerCutAttachment(
                id: ctrlId,
                config: PowerCutConfiguration(
                    target: .norFlash,
                    triggerMode: .midWrite,
                    corruptionMode: .tornWrite,
                    cutAtPercent: 50,
                    nominalVoltageMV: 3300,
                    brownoutThresholdMV: 2700
                )
            )
        ]
        return opts
    }

    let walSlots: [(offset: Int, maxLength: Int)] = [
        (0x000000, 32),
        (0x000100, 32),
        (0x0001F0, 48)
    ]

    // 1. 会话 1：写入已提交记录 Rec1/Rec2 与 Sector 1 基线数据，验证空闲断电不破坏已提交数据；
    //    随后发起跨页写 Rec3 (0x0001F0..0x00021F)，在第二页 BUSY 期间切断模拟电源。
    do {
        let session = try LabSession(install: install, firmware: firmware, options: makeNorOptions()) { print($0) }
        try session.advance(milliseconds: 5)
        try check(try session.readRAMWord(0x2000_0000) == 0x5057_5243
                  && session.readRAMWord(0x2000_0004) == 1
                  && session.readRAMWord(0x2000_000C) == 0
                  && session.readRAMWord(0x2000_0010) == 0,
                  "Flash 掉电固件首次启动扫描空片，已提交与未完成记录数均为 0")

        // cmd 1: 写入 Rec1、Rec2 并预置 Sector 1 数据 (0x001000 & 0x001F00)
        try session.writeRAMWord(0x2000_0008, value: 1)
        try session.advance(milliseconds: 20)
        let stCommitted = try session.readRAMWord(0x2000_0004)
        let norIdle = try session.norPowerCutStatus()
        try check(stCommitted == 2 && !norIdle.busy && norIdle.inflightOperation == .idle,
                  "已提交记录 Rec1/Rec2 写盘完成且 NOR Flash 回到空闲态")

        // 空闲态断电测试：不得破坏已提交数据
        let idleCut = try session.powerCutCutAtStage(ctrlId, stage: .idle, cutPercent: 50, corruption: .tornWrite)
        try check(idleCut.stage == .idle && idleCut.writtenBytes == 0 && idleCut.affectedLength == 0,
                  "空闲阶段断电不产生受影响范围，已提交数据保持完整")
        _ = try session.powerCutSetPower(ctrlId, on: true)

        // cmd 2: 发起跨页写 Rec3@0x0001F0 (前 16 B 提交到 Page 1，后 32 B 在 Page 2 处于 BUSY)
        try session.writeRAMWord(0x2000_0008, value: 2)
        var reachedCrossBusy = false
        for _ in 0..<10 {
            try session.advance(milliseconds: 1)
            if try session.readRAMWord(0x2000_0004) == 3 {
                reachedCrossBusy = true
                break
            }
        }
        let crossSR1 = try session.readRAMWord(0x2000_0014)
        let norBusyCross = try session.norPowerCutStatus()
        try check(reachedCrossBusy && (crossSR1 & 1) == 1 && norBusyCross.busy
                  && norBusyCross.inflightOperation == .pageProgram && norBusyCross.inflightStart == 0x000200,
                  "跨页写第二页进入 NOR BUSY 状态 (SR1=0x\(String(crossSR1, radix: 16)), page=0x\(String(norBusyCross.inflightStart, radix: 16)))")

        // 在跨页写第二页 BUSY 期间切断模拟电源
        let crossCut = try session.powerCutCutAtStage(ctrlId, stage: .crossPageProgram, cutPercent: 50, corruption: .tornWrite)
        let afterCrossNor = try session.norPowerCutStatus()
        try check(crossCut.stage == .crossPageProgram && crossCut.affectedStart == 0x000200
                  && crossCut.affectedLength == 256 && crossCut.writtenBytes == 16
                  && !afterCrossNor.busy && afterCrossNor.lastCutOperation == .pageProgram,
                  "跨页写断电精准记录阶段、受影响页范围 (0x000200+256 B) 与部分落盘字节数 (16 B)")
    }

    // 2. 销毁并重建会话 2：固件重新上电扫描 NOR Flash，并独立对比应用层日志恢复与裸介质范围
    do {
        let norBytes = try Data(contentsOf: norDir.appendingPathComponent(NORFlashModel.w25q64.imageFilename))
        let walReport = FlashLogRecoveryAnalyzer.analyzeSlots(image: norBytes, slots: walSlots)
        let rawOutcome = NORRawMediaCutOutcome.evaluate(model: .w25q64, operation: .pageProgram, address: 0x000200, requestedLength: 32, cutPercent: 50)
        try check(walReport.committedRecords.map(\.sequence) == [1, 2]
                  && walReport.incompleteTails.count == 1
                  && walReport.incompleteTails[0].offset == 0x0001F0
                  && walReport.affectedRange == 0x0001F0..<0x000220
                  && rawOutcome.alignedRange == 0x000200..<0x000300 && rawOutcome.completedBytes == 16,
                  "跨页写断电后：裸介质仅影响 Page 2 (0x000200..0x000300)，应用层 WAL 确认 Rec1/Rec2 并检出 Rec3 未完成尾部")

        let session = try LabSession(install: install, firmware: firmware, options: makeNorOptions()) { print($0) }
        try session.advance(milliseconds: 5)
        let bootCommitted = try session.readRAMWord(0x2000_000C)
        let bootIncomplete = try session.readRAMWord(0x2000_0010)
        let sec1Before = try session.readRAMWord(0x2000_0018)
        try check(bootCommitted == 2 && bootIncomplete == 1 && sec1Before == 0x1122_3344,
                  "销毁并重建会话后固件独立检出 2 条已提交记录、1 条未完成尾部，且 Sector 1 基线字 0x11223344 完好")

        // cmd 3: 发起 Sector 1 (0x001000) 4 KiB 擦除，在 20 ms 擦除 BUSY 窗口内切断模拟电源
        try session.writeRAMWord(0x2000_0008, value: 3)
        try session.advance(milliseconds: 2)
        let eraseSt = try session.readRAMWord(0x2000_0004)
        let eraseSR1 = try session.readRAMWord(0x2000_0014)
        let norBusyErase = try session.norPowerCutStatus()
        try check(eraseSt == 4 && (eraseSR1 & 1) == 1 && norBusyErase.busy
                  && norBusyErase.inflightOperation == .sectorErase && norBusyErase.inflightStart == 0x001000,
                  "4 KiB 扇区擦除进入 NOR BUSY 状态 (sector=0x001000, len=4096)")

        let eraseCut = try session.powerCutCutAtStage(ctrlId, stage: .eraseInProgress, cutPercent: 50, corruption: .erasedTail)
        try check(eraseCut.stage == .eraseInProgress && eraseCut.affectedStart == 0x001000
                  && eraseCut.affectedLength == 4096 && eraseCut.writtenBytes == 2048,
                  "擦除中断电精准记录阶段、4 KiB 受影响扇区 (0x001000..0x002000) 与已擦除前半段 (2048 B)")
    }

    // 3. 销毁并重建会话 3：核验扇区擦除断电后的部分擦除态，且相邻 Sector 0 的已提交日志不受影响
    do {
        let norBytes = try Data(contentsOf: norDir.appendingPathComponent(NORFlashModel.w25q64.imageFilename))
        let walAfterErase = FlashLogRecoveryAnalyzer.analyzeSlots(image: norBytes, slots: walSlots)
        try check(norBytes[0x001000] == 0xFF && norBytes[0x0017FF] == 0xFF && norBytes[0x001F00..<0x001F10].elementsEqual([
                    0x44, 0x33, 0x22, 0x11, 0xAA, 0x55, 0xAA, 0x55, 0x12, 0x34, 0x56, 0x78, 0x9A, 0xBC, 0xDE, 0xF0
                  ])
                  && walAfterErase.committedRecords.map(\.sequence) == [1, 2],
                  "擦除断电后 Sector 1 前半段为 0xFF、后半段保留固件写入的完整 16 字节种子，且 Sector 0 已提交记录 Rec1/Rec2 完好")

        let session = try LabSession(install: install, firmware: firmware, options: makeNorOptions()) { print($0) }
        try session.advance(milliseconds: 5)
        let bootCommitted = try session.readRAMWord(0x2000_000C)
        let bootIncomplete = try session.readRAMWord(0x2000_0010)
        let sec1After = try session.readRAMWord(0x2000_0018)
        try check(bootCommitted == 2 && bootIncomplete == 1 && sec1After == 0xFFFF_FFFF,
                  "擦除断电后重建会话：固件确认 Sector 1 首字已变为 0xFFFFFFFF 且 Sector 0 记录计数一致")
    }

    // 4. FatFs 数据同步 (data_sync) 与目录更新 (dir_update) 断电后销毁重建会话：
    //    损坏的文件系统必须明确报错，绝不自动格式化或伪造恢复成功，且原镜像保持不变。
    let origSD = sdBaseDir.appendingPathComponent(MicroSDCapacity.mb32.imageFilename)
    try FatFsImageBuilder.createImage(at: origSD, capacity: .mb32, volumeLabel: "PWRCUTSD")
    let origSDHash = try FatFsValidator.fileSHA256(url: origSD)

    // 4a. data_sync 断电（FAT1/FAT2 不一致）
    let isoSync = try FatFsValidator.makeIsolatedCopy(from: origSD, filename: MicroSDCapacity.mb32.imageFilename)
    defer { isoSync.cleanup() }
    try FatFsPowerCutVerifier.injectDataSyncCut(imageURL: isoSync.copyURL)
    let syncDiag = try FatFsPowerCutVerifier.diagnose(imageURL: isoSync.copyURL)
    try check(!syncDiag.isHealthy && !syncDiag.errors.isEmpty
              && !syncDiag.autoFormatted && !syncDiag.fabricatedRecovery && syncDiag.imageUntouched
              && (try isoSync.verifyOriginalUnchanged()),
              "FatFs 数据同步断电后明确报错（FAT1/FAT2 不一致），未自动格式化或伪造恢复成功")

    // 4b. dir_update 断电（目录项指向未分配簇）并挂载重建会话检查
    let isoDir = try FatFsValidator.makeIsolatedCopy(from: origSD, filename: MicroSDCapacity.mb32.imageFilename)
    defer { isoDir.cleanup() }
    try FatFsPowerCutVerifier.injectDirUpdateCut(imageURL: isoDir.copyURL, fileName: "TORNDIR.BIN", declaredSize: 4096)
    do {
        var sdOpts = BoardOptions()
        sdOpts.storage = isoDir.tempDirectory
        sdOpts.inserted = true
        sdOpts.sdCapacity = .mb32
        let sdSession = try LabSession(install: install, firmware: firmware, options: sdOpts) { print($0) }
        let report = try sdSession.inspectFatFs()
        try check(!report.isValid && report.issues.contains { $0.contains("TORNDIR.BIN") },
                  "目录更新断电后重建会话通过 inspectFatFs() 明确检出 TORNDIR.BIN 悬空簇链错误")
    }
    let dirDiag = try FatFsPowerCutVerifier.diagnose(imageURL: isoDir.copyURL)
    try check(!dirDiag.isHealthy && !dirDiag.autoFormatted && !dirDiag.fabricatedRecovery && dirDiag.imageUntouched
              && (try isoDir.verifyOriginalUnchanged())
              && (try FatFsValidator.fileSHA256(url: origSD)) == origSDHash,
              "目录更新断电验收结束后未自动格式化、未伪造恢复，且原始 SD 镜像 SHA-256 保持不变")
}

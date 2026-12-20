import Foundation
import Testing
import LabCore

private let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()

struct StudioNativeTests {
    @Test
    func memoryGuardPhysicalAndObjectEdges() {
        let object = MemoryRegion(name: "rx", kind: .userWatched, source: .userDefined,
                                  base: 0x2000_0010, byteLength: 16)
        let map = MemoryMap(profileName: "test", flashRange: 0x0800_0000...0x0800_FFFF,
                            sramRanges: [0x2000_0000...0x2001_FFFF], regions: [object])
        let dma = MemoryWriteEvent(address: 0x2001_FFFE, byteLength: 4,
                                   source: .dma(controller: 2, stream: 0), virtualTimeUS: 7)
        let edge = MemoryGuardAnalyzer.evaluateWrite(dma, in: map)
        #expect(edge.firstOverflowAddress == 0x2002_0000)
        #expect(edge.overflowBytes == 2 && edge.verdict == .dmaOutOfBounds)
        let both = MemoryWriteEvent(address: 0x2000_000E, byteLength: 21,
                                    source: .cpu, virtualTimeUS: 9, expectedRegionName: "rx")
        let obs = MemoryGuardAnalyzer.evaluateWrite(both, in: map)
        #expect(obs.firstOverflowAddress == both.address && obs.overflowBytes == 5)
        let missing = MemoryWriteEvent(address: object.base, byteLength: 1,
                                       source: .debugger, virtualTimeUS: 2, expectedRegionName: "missing")
        #expect(!MemoryGuardAnalyzer.evaluateWrite(missing, in: map).canDetermineBounds)
    }

    @Test
    func memoryGuardStackBoundaries() {
        let map = MemoryMap(profileName: "test", flashRange: 0x0800_0000...0x0800_FFFF,
                            sramRanges: [0x2000_0000...0x2001_FFFF], regions: [])
        func state(_ sp: UInt32, top: UInt32 = 0x2002_0000) -> StackHealthState {
            let stack = TaskStackDescriptor(name: "MSP", base: top - 256, initialTop: top,
                                            capacityBytes: 256, currentSP: sp)
            return MemoryGuardAnalyzer.evaluateStack(stack, memoryMap: map, virtualTimeUS: 1).state
        }
        #expect(state(0x2002_0000) == .healthy)
        #expect(state(0x2001_FF00) == .nearLimit)
        #expect(state(0x2001_FEFC) == .overflowed)
        #expect(state(0x2001_FF04, top: 0x2001_FF00) == .corruptedSP)
    }

    @Test
    func memoryGuardFirstObservationAndEvidence() {
        let map = MemoryMap(profileName: "test", flashRange: 0x0800_0000...0x0800_FFFF,
                            sramRanges: [0x2000_0000...0x2001_FFFF], regions: [])
        let events = [UInt64(8), 4].map {
            MemoryWriteEvent(address: 0x2002_0000, byteLength: 4, source: .cpu, virtualTimeUS: $0)
        }
        let zone = MemorySentinelZone(name: "tail", base: 0x2000_0010, wordCount: 1,
                                      expectedPattern: 1, isReservedSentinelZone: true)
        let report = MemoryGuardAnalyzer.analyze(memoryMap: map, virtualTimeUS: 10,
            writeEvents: events, sentinelZones: [zone], readWord: { _ in 0 })
        #expect(report.writeObservations.map(\.firstSeenVirtualTimeUS) == [4, 4])
        #expect(report.violations.last?.source == .unknown)
    }

    @Test func temperatureByteOrder() {
        #expect(TMP102Codec.encodeTemperature(deciC: 255, extended: false) == 0x1980)
        #expect(TMP102Codec.encodeTemperature(deciC: -55, extended: false) == 0xFA80)
    }

    @Test func moduleTemplates() throws {
        let folder = source.deletingLastPathComponent().appendingPathComponent("Modules")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        #expect(!files.isEmpty)
        var seenKinds = Set<ModuleKind>()
        for url in files {
            do {
                let modules = try ModuleMigration.decode(Data(contentsOf: url))
                for m in modules { seenKinds.insert(m.kind) }
                let data = try JSONEncoder().encode(ModuleFile(modules: modules))
                let copy = try ModuleMigration.decode(data)
                #expect(copy.map(\.id) == modules.map(\.id))
                #expect(copy.map(\.kind) == modules.map(\.kind))
                #expect(copy.map(\.enabled) == modules.map(\.enabled))
            } catch {
                Issue.record("机架 \(url.lastPathComponent) 无法完成读写往返 · \(error.localizedDescription)")
            }
        }
        // 核对全部 43 类注册模块均在模板目录中有覆盖
        #expect(seenKinds == Set(ModuleKind.allCases))
    }

    @Test(arguments: [1, 2])
    func embeddedBoards(port: Int) throws {
        let doc = try ProjectDocument.read(source.appendingPathComponent("Examples/F103-F407-USART\(port).stm32lab"))
        #expect(doc.network.link == (port == 1 ? BoardLink.uart1 : BoardLink.uart2))
        #expect(doc.network.nodes.map(\.profile) == [BoardProfile.mini103, .xyd407])
        try doc.network.validate()
        for node in doc.network.nodes {
            let fw = try node.firmware()
            #expect(fw.stackPointer == node.profile.sram.upperBound)
        }
    }

    @Test func rejectInvalidTopology() throws {
        let file = source.appendingPathComponent("Firmware/mini103.elf")
        let node = try BoardNode(profile: .mini103, name: "F103", url: file)
        #expect(throws: LabFailure.self) { try BoardNetwork(nodes: [node], link: .uart1).validate() }
        #expect(throws: LabFailure.self) { try BoardNetwork(nodes: [node, node]).validate() }
    }

    @Test func sensorFirmware() throws {
        let fw = try Firmware(url: source.appendingPathComponent("Firmware/sensor-burst.elf"))
        #expect(fw.stackPointer == 0x20020000)
        #expect(fw.vectorAddress == 0x08000000)
        #expect(fw.resetVector & 1 == 1)
    }

    /// Build 101 工程核查：空机架、自定义参数、同类型双板另存与重开，验证实例 UUID、线序、介质配置保持一致。
    @Test func projectRoundTripEmptyCustomAndSameProfileBoards() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("studio-b101-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        // 1. 空机架工程读写往返
        let emptyURL = tmp.appendingPathComponent("empty.stm32lab")
        var emptyDoc = ProjectDocument()
        emptyDoc.notes = "空机架基准"
        try emptyDoc.write(to: emptyURL, embed: true)
        let reopenedEmpty = try ProjectDocument.read(emptyURL)
        #expect(reopenedEmpty.modules.isEmpty)
        #expect(reopenedEmpty.manifest.version == 1)
        #expect(reopenedEmpty.notes == "空机架基准")

        // 2. 自定义参数 + 嵌入固件，修改后另存并对比实例 UUID、线序和存储型号
        let customURL = tmp.appendingPathComponent("custom.stm32lab")
        let saveAsURL = tmp.appendingPathComponent("custom-saveas.stm32lab")
        let fw = try Firmware(url: source.appendingPathComponent("Firmware/sensor-burst.elf"))
        let sensorA = ModuleSpec.template(.tmp102)
        let sensorB = ModuleSpec.template(.ina219)
        var customDoc = ProjectDocument()
        customDoc.firmware = fw
        customDoc.modules = [sensorA, sensorB]
        customDoc.manifest.norModel = .w25q128
        customDoc.manifest.sdCapacity = .gb4
        customDoc.notes = "自定义参数 v1"
        try customDoc.write(to: customURL, embed: true)

        var modified = try ProjectDocument.read(customURL)
        modified.notes = "自定义参数 v2"
        try modified.write(to: saveAsURL, embed: true)

        let reopenedCustom = try ProjectDocument.read(saveAsURL)
        #expect(reopenedCustom.modules.map(\.id) == [sensorA.id, sensorB.id])
        #expect(reopenedCustom.modules.map(\.kind) == [.tmp102, .ina219])
        #expect(reopenedCustom.manifest.norModel == .w25q128)
        #expect(reopenedCustom.manifest.sdCapacity == .gb4)
        #expect(reopenedCustom.firmware?.sha256 == fw.sha256)
        #expect(reopenedCustom.notes == "自定义参数 v2")

        // 3. 两块同类型板（双 STM32F103C8T6）独立 UUID 隔离与 v2 多板工程重开
        let f103URL = source.appendingPathComponent("Firmware/mini103.elf")
        let boardA = try BoardNode(profile: .mini103, name: "F103-NodeA", url: f103URL)
        let boardB = try BoardNode(profile: .mini103, name: "F103-NodeB", url: f103URL)
        var dualDoc = ProjectDocument()
        dualDoc.network = BoardNetwork(nodes: [boardA, boardB], link: .isolated)
        let dualURL = tmp.appendingPathComponent("dual-f103.stm32lab")
        try dualDoc.write(to: dualURL, embed: false)

        let reopenedDual = try ProjectDocument.read(dualURL)
        #expect(reopenedDual.manifest.version == 2)
        #expect(reopenedDual.network.nodes.map(\.id) == [boardA.id, boardB.id])
        #expect(reopenedDual.network.nodes.map(\.name) == ["F103-NodeA", "F103-NodeB"])
    }

    /// Build 101 工程保护：缺失外部固件给出定位错误；非法接线在保存/启动前拦截且不破坏原工程文件。
    @Test func projectMissingFirmwareAndAtomicSaveProtection() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("studio-b101-guard-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        // 1. 外部固件被移动或删除后重开，必须抛出 locateFirmware 定位提示
        let externalFW = tmp.appendingPathComponent("temp-fw.elf")
        try Data(contentsOf: source.appendingPathComponent("Firmware/board-fixture.elf")).write(to: externalFW)
        let fw = try Firmware(url: externalFW)
        let refProject = tmp.appendingPathComponent("external-ref.stm32lab")
        var doc = ProjectDocument()
        doc.firmware = fw
        doc.notes = "原始完好工程"
        try doc.write(to: refProject, embed: false)

        try fm.removeItem(at: externalFW)
        #expect(throws: ProjectError.locateFirmware) {
            _ = try ProjectDocument.read(refProject)
        }
        // 使用 replacement 参数重新定位原固件后可恢复打开
        let recovered = try ProjectDocument.read(
            refProject,
            replacement: source.appendingPathComponent("Firmware/board-fixture.elf")
        )
        #expect(recovered.firmware?.sha256 == fw.sha256)

        // 2. 写入失败（如外部固件已失效或非法参数）时原子保护原工程不被破坏
        var broken = recovered
        broken.workspace.ratio = 0.5
        broken.instruments.baud = 999_999_999 // 越界波特率触发 instruments.check() 失败
        #expect(throws: LabFailure.self) {
            try broken.write(to: refProject, embed: true)
        }
        let stillIntact = try ProjectDocument.read(
            refProject,
            replacement: source.appendingPathComponent("Firmware/board-fixture.elf")
        )
        #expect(stillIntact.notes == "原始完好工程")

        // 3. 非法接线（同 I²C2 地址冲突）在启动与保存前由 WiringValidator 拦截，且不破坏原工程
        let dupA = ModuleSpec.template(.tmp102)
        let dupB = ModuleSpec.template(.tmp102)
        #expect(throws: LabFailure.self) {
            _ = try WiringValidator.validate([dupA, dupB])
        }
        var illegalWiringDoc = stillIntact
        illegalWiringDoc.modules = [dupA, dupB]
        #expect(throws: LabFailure.self) {
            try illegalWiringDoc.write(to: refProject, embed: true)
        }
    }

    /// v0.23.0 RCC 时钟树、PLL 参数边界、定时器/UART 周期推算及双探针 ELF 校验。
    @Test func rccClockTreeAndProbeFirmwares() throws {
        // 1. 上电复位默认 HSI 16 MHz
        let resetTree = ClockTree()
        #expect(resetTree.hsiState == .ready)
        #expect(resetTree.hseState == .off)
        #expect(resetTree.pllState == .off)
        #expect(resetTree.effectiveSource == .hsi)
        #expect(!resetTree.isSwitching)
        #expect(resetTree.system == 16_000_000)
        #expect(resetTree.timAPB1 == 16_000_000)
        #expect(resetTree.timAPB2 == 16_000_000)

        // 2. 标准 25 MHz HSE -> 168 MHz PLL (PLLM=25, PLLN=336, PLLP=2, PLLQ=7, APB1=/4, APB2=/2)
        let pllTree = ClockTree(
            cr: 0x0303_0083,
            pllcfgr: 0x0740_5419,
            cfgr: 0x0000_940A,
            hseHz: 25_000_000
        )
        #expect(pllTree.effectiveSource == .pll)
        #expect(pllTree.system == 168_000_000)
        #expect(pllTree.ahb == 168_000_000)
        #expect(pllTree.apb1 == 42_000_000)
        #expect(pllTree.apb2 == 84_000_000)
        #expect(pllTree.timAPB1 == 84_000_000)
        #expect(pllTree.timAPB2 == 168_000_000)
        #expect(pllTree.pll48 == 48_000_000)
        #expect(pllTree.pll.validationIssues().isEmpty)

        // 3. 越界 PLL 配置检出（VCO 超限 / SYSCLK > 168 MHz）
        let badPLL = PLLConfig(pllcfgr: (1 << 22) | (400 << 6) | 10)
        #expect(!badPLL.validationIssues().isEmpty)

        // 4. 定时器周期与 UART 字节间隔推算
        let periodUS = ClockTree.expectedTimerPeriodUS(timerClockHz: 84_000_000, psc: 83, arr: 999)
        let byteUS = ClockTree.expectedUARTByteIntervalUS(pclkHz: 84_000_000, brr: 729)
        #expect(periodUS != nil && abs(periodUS! - 1000.0) < 0.01)
        #expect(byteUS != nil && abs(byteUS! - 86.786) < 0.5)

        // 5. HSI 与 PLL 双探针固件 ELF 向量校验
        for name in ["rcc-hsi-demo.elf", "rcc-pll-demo.elf"] {
            let fw = try Firmware(url: source.appendingPathComponent("Firmware/\(name)"))
            #expect(fw.stackPointer == 0x20020000)
            #expect(fw.vectorAddress == 0x08000000)
            #expect(fw.resetVector & 1 == 1)
        }
    }

    /// v0.23.1 GPIO 复用按板型校验、开漏/上下拉/浮空/推挽冲突解析及探针 ELF 校验。
    @Test func gpioAlternateFunctionsOpenDrainAndProbeFirmware() throws {
        // 1. 按板型校验复用号
        let pb6I2C = PinAlternateFunctions.validate(pin: Pin("PB6")!, af: 4, profile: .xyd407)
        let pb6Invalid = PinAlternateFunctions.validate(pin: Pin("PB6")!, af: 5, profile: .xyd407)
        let f103Invalid = PinAlternateFunctions.validate(pin: Pin("PA9")!, af: 7, profile: .mini103)
        #expect(pb6I2C.isValid)
        #expect(!pb6Invalid.isValid && pb6Invalid.warning != nil)
        #expect(!f103Invalid.isValid && f103Invalid.warning != nil)

        // 2. 开漏双端释放 + 上拉、单端拉低、撤掉上拉浮空、推挽冲突
        let released = PinElectricalResolution.resolve(
            mode: .output, outputType: .openDrain, internalPull: .none,
            outputHigh: true, externalDrive: .highZ, externalPull: .pullUp
        )
        #expect(released.lineState == .high && released.effectiveHigh && !released.isFloating)

        let extLow = PinElectricalResolution.resolve(
            mode: .output, outputType: .openDrain, internalPull: .none,
            outputHigh: true, externalDrive: .driveLow, externalPull: .pullUp
        )
        #expect(extLow.lineState == .low && !extLow.effectiveHigh && extLow.mcuDrive == .highZ)

        let floating = PinElectricalResolution.resolve(
            mode: .output, outputType: .openDrain, internalPull: .none,
            outputHigh: true, externalDrive: .highZ, externalPull: .none
        )
        #expect(floating.lineState == .floating && floating.isFloating && !floating.effectiveHigh)

        let conflict = PinElectricalResolution.resolve(
            mode: .output, outputType: .pushPull, internalPull: .none,
            outputHigh: true, externalDrive: .driveLow, externalPull: .pullUp
        )
        #expect(conflict.lineState == .conflict && conflict.isPushPullConflict)

        // 3. I²C 复用误配推挽告警
        let i2cPushPull = PinInspection(
            mode: 2, outputType: .pushPull, pull: .none,
            inputHigh: true, outputHigh: true, alternate: 4,
            afValidation: pb6I2C
        )
        #expect(i2cPushPull.warnings.contains { $0.contains("开漏") })

        // 4. gpio-wire-demo.elf 启动向量校验
        let fw = try Firmware(url: source.appendingPathComponent("Firmware/gpio-wire-demo.elf"))
        #expect(fw.stackPointer == 0x20020000)
        #expect(fw.vectorAddress == 0x08000000)
        #expect(fw.resetVector & 1 == 1)
    }

    /// v0.23.2 NVIC 优先级分组、嵌套/同级不抢占/屏蔽解除、SRAM 环形表对照及丢事件防误判测试。
    @Test func nvicPriorityGroupingNestingAndDropGuard() throws {
        // 1. 优先级分组拆解与抢占判据（Group 2: PRIGROUP=5）
        let g2 = NVICPriorityGrouping(prigroup: 5)
        #expect(g2.groupNumber == 2 && g2.preemptBits == 2 && g2.subPriorityBits == 2)
        #expect(g2.split(priorityByte: 0x40) == (1, 0))
        #expect(g2.split(priorityByte: 0x80) == (2, 0))
        #expect(g2.split(priorityByte: 0x90) == (2, 1))
        #expect(g2.canPreempt(incoming: 0x40, active: 0x80))
        #expect(!g2.canPreempt(incoming: 0x80, active: 0x90)) // 同抢占级，子级更高也不抢占

        // 2. 兼容旧 2 字段头 + 4 字段事件格式
        let legacy = try IRQTimeline("1,0\n100,22,1,-1\n200,23,2,-1\n300,23,2,100\n400,22,1,300")
        #expect(legacy.recording && !legacy.hasDroppedEvents && legacy.events.count == 4)
        #expect(IRQNestingAnalyzer.verifyPreemption(in: legacy, outerVector: 22, innerVector: 23))

        // 3. 新 8 字段头 + 5 字段事件格式 + SRAM 环形表对照
        let raw = """
        1,0,5,0,0,0,0,0
        100,22,0,-1,REQ
        100,22,0,-1,PEND
        110,22,1,-1,ENTER
        120,23,1,-1,REQ
        120,23,1,-1,PEND
        130,23,2,-1,ENTER
        150,23,2,20,EXIT
        170,22,1,60,EXIT
        200,24,0,-1,REQ
        200,24,0,-1,PEND
        210,24,1,-1,ENTER
        220,25,1,-1,REQ
        220,25,1,-1,PEND
        240,24,1,30,EXIT
        250,25,1,-1,ENTER
        270,25,1,20,EXIT
        300,26,0,-1,REQ
        300,26,0,-1,PEND
        350,26,1,-1,ENTER
        370,26,1,20,EXIT
        """
        let timeline = try IRQTimeline(raw)
        let fwWords: [UInt32] = [
            IRQFirmwareRingLog.magic, 64, 11, 0x0001_0507,
            1, 0x80001216, 2, 0x40001217, 3, 0x40001417, 4, 0x80001416,
            5, 0x90002218, 6, 0x90002418, 7, 0x80002219, 8, 0x80002419,
            9, 0x4001381A, 10, 0x4000321A, 11, 0x4000341A
        ]
        let fwLog = try IRQFirmwareRingLog.parse(words: fwWords)
        let cross = IRQNestingAnalyzer.crossCheck(firmwareLog: fwLog, timeline: timeline)
        #expect(cross.canInferCompleteNesting && cross.matchedExecutionEvents == 10)
        #expect(IRQNestingAnalyzer.verifyPreemption(in: timeline, outerVector: 22, innerVector: 23))
        #expect(IRQNestingAnalyzer.verifySameGroupNonPreemption(in: timeline, firstVector: 24, secondVector: 25))
        #expect(IRQNestingAnalyzer.verifyMaskedPendingThenHandled(in: timeline, vector: 26))

        // 4. 丢事件防误判（dropped > 0 或固件序号跳号时绝不推断完整嵌套）
        let dropped = try IRQTimeline(raw.replacingOccurrences(of: "1,0,5,0,0,0,0,0", with: "1,4,5,0,0,0,0,0"))
        let droppedRep = IRQNestingAnalyzer.analyze(timeline: dropped)
        #expect(droppedRep.evidenceStatus == .incompleteDueToDrops(dropped: 4))
        #expect(!droppedRep.canInferCompleteNesting && droppedRep.nestedPairs.isEmpty)
        #expect(!IRQNestingAnalyzer.verifyPreemption(in: dropped, outerVector: 22, innerVector: 23))
        #expect(!IRQNestingAnalyzer.crossCheck(firmwareLog: fwLog, timeline: dropped).canInferCompleteNesting)

        // 5. nvic-nesting-demo.elf 启动向量校验
        let fw = try Firmware(url: source.appendingPathComponent("Firmware/nvic-nesting-demo.elf"))
        #expect(fw.stackPointer == 0x20020000)
        #expect(fw.vectorAddress == 0x08000000)
        #expect(fw.resetVector & 1 == 1)
    }

    /// v0.24.0 定时器逐实例能力表、边沿/中心对齐周期预测、快照解析及探针 ELF 校验。
    @Test func timerCapabilitiesTimebaseModelAndProbeFirmware() throws {
        // 1. 14 实例能力表完整区分基本 / 通用 16 位 / 通用 32 位 / 高级定时器
        #expect(TimerRegisters.capabilities.count == 14)
        let tim1 = try #require(TimerRegisters.capability(forTimer: 1))
        let tim5 = try #require(TimerRegisters.capability(forTimer: 5))
        let tim6 = try #require(TimerRegisters.capability(forTimer: 6))
        #expect(tim1.category == .advanced && tim1.bus == .apb2 && tim1.supportsRepetitionCounter && tim1.supportsCenterAligned)
        #expect(tim5.category == .general32 && tim5.bus == .apb1 && tim5.counterBits == 32 && !tim5.supportsRepetitionCounter)
        #expect(tim6.category == .basic && tim6.bus == .apb1 && tim6.counterBits == 16 && !tim6.supportsDownCount && !tim6.supportsCenterAligned)

        // 2. 边沿模式公式 (PSC+1)*(ARR+1)/fTIM（含 32 位大 ARR）
        let t6Init = try #require(TimerTimebaseModel.edgeUpdatePeriodUS(timerClockHz: 16_000_000, psc: 15, arr: 499, counterBits: 16))
        let t6Reload = try #require(TimerTimebaseModel.edgeUpdatePeriodUS(timerClockHz: 16_000_000, psc: 15, arr: 999, counterBits: 16))
        let t5Big = try #require(TimerTimebaseModel.edgeUpdatePeriodUS(timerClockHz: 16_000_000, psc: 0, arr: 0x0001_387F, counterBits: 32))
        #expect(abs(t6Init - 500.0) < 0.01)
        #expect(abs(t6Reload - 1000.0) < 0.01)
        #expect(abs(t5Big - 5000.0) < 0.01)

        // 3. 中心对齐上下边界与 RCR 预测
        let center = try #require(TimerTimebaseModel.centerAlignedPrediction(timerClockHz: 16_000_000, psc: 15, arr: 200, rcr: 1, counterBits: 16))
        #expect(center.topBoundary == 200 && center.bottomBoundary == 0)
        #expect(center.halfPeriodTicks == 200 && center.fullCycleTicks == 400)
        #expect(abs(center.halfPeriodUS - 200.0) < 0.01)
        #expect(abs(center.updateEventPeriodUS - 400.0) < 0.01)
        #expect(abs(center.fullCycleUS - 400.0) < 0.01)

        // 4. TimerBaseSnapshot 解析与非法输入拒绝
        let snap = try TimerBaseSnapshot.parse("TIM_6 16 16000000 0 1 0 0 0 0 0 0 00000000 0000000F 0000000F 000003E7 000003E7 00000000 00000000 00000001 00000000 5 4 0 0 1")
        #expect(snap.instance == 6 && !snap.enabled && snap.arpe && snap.arrShadow == 999 && snap.uif && !snap.uie && snap.updateEvents == 5 && snap.irqRaised == 4)
        #expect(throws: LabFailure.self) { _ = try TimerBaseSnapshot.parse("BAD") }

        // 5. timer-timebase-demo.elf 启动向量校验
        let fw = try Firmware(url: source.appendingPathComponent("Firmware/timer-timebase-demo.elf"))
        #expect(fw.stackPointer == 0x20020000)
        #expect(fw.vectorAddress == 0x08000000)
        #expect(fw.resetVector & 1 == 1)
    }

    /// v0.24.1 PWM 0%/50%/100%、舵机脉宽、跨回绕输入捕获误差预算、编码器正交相位与探针 ELF 校验。
    @Test func timerPWMCaptureEncoderAndProbeFirmware() throws {
        // 1. RGB PWM 0% / 50% / 100% 占空比与极性反转
        #expect(abs(TimerPWMModel.dutyCycle(ccr: 0, arr: 999) - 0.0) < 1e-6)
        #expect(abs(TimerPWMModel.dutyCycle(ccr: 500, arr: 999) - 0.5) < 1e-6)
        #expect(abs(TimerPWMModel.dutyCycle(ccr: 1000, arr: 999) - 1.0) < 1e-6)
        #expect(abs(TimerPWMModel.dutyCycle(ccr: 250, arr: 999, invertedPolarity: true) - 0.75) < 1e-6)

        // 2. 舵机 50 Hz / 0.5–2.5 ms 脉宽与角度映射
        let servoUS = try #require(TimerPWMModel.pulseWidthUS(timerClockHz: 16_000_000, psc: 15, arr: 19999, ccr: 1500))
        #expect(abs(servoUS - 1500.0) < 0.01)
        #expect(abs(TimerPWMModel.servoAngleDegrees(pulseWidthUS: 500.0) - 0.0) < 0.01)
        #expect(abs(TimerPWMModel.servoAngleDegrees(pulseWidthUS: 1500.0) - 90.0) < 0.01)
        #expect(abs(TimerPWMModel.servoAngleDegrees(pulseWidthUS: 2500.0) - 180.0) < 0.01)

        // 3. 输入捕获误差预算、跨回绕脉宽与超声波回波距离
        let budget = TimerCaptureErrorBudget(timerClockHz: 16_000_000, psc: 15, injectionQuantizationUS: 2.0)
        #expect(abs(budget.tickResolutionUS - 1.0) < 1e-6)
        #expect(abs(budget.totalBudgetUS - 3.0) < 1e-6)
        #expect(budget.withinBudget(measuredUS: 2352.0, expectedUS: 2350.0))
        #expect(!budget.withinBudget(measuredUS: 2355.0, expectedUS: 2350.0))
        #expect(TimerCaptureErrorBudget.elapsedTicks(start: 850, end: 200, arr: 999, wrapCount: 2, counterBits: 32) == 1350)
        #expect(abs(TimerCaptureErrorBudget.ultrasonicDistanceCM(echoPulseUS: 1176.47) - 20.0) < 0.05)

        // 4. 正交编码器合法格雷码步进与非法双跳拒绝
        #expect(TimerEncoderDecoder.step(from: false, false, to: true, false) == 1)
        #expect(TimerEncoderDecoder.step(from: true, false, to: true, true) == 1)
        #expect(TimerEncoderDecoder.step(from: false, false, to: false, true) == -1)
        #expect(TimerEncoderDecoder.step(from: false, false, to: true, true) == 0)

        // 5. TimerChannelSnapshot 解析与非法输入拒绝
        let chSnap = try TimerChannelSnapshot.parse("TIMCH_3 3 1 23 2 1|1,1,0,0,0,00000000,00000000,0,0,0,0;2,1,0,0,0,00000000,00000000,0,0,0,0;3,0,0,0,0,00000000,00000000,0,0,0,0;4,0,0,0,0,00000000,00000000,0,0,0,0")
        #expect(chSnap.instance == 3 && chSnap.isEncoderMode && chSnap.encoderDirDown && chSnap.encoderSteps == 23 && chSnap.encoderWraps == 2 && chSnap.encoderIllegalTransitions == 1)
        #expect(throws: LabFailure.self) { _ = try TimerChannelSnapshot.parse("BAD") }

        // 6. timer-pwm-ic-enc-demo.elf 启动向量校验
        let fw = try Firmware(url: source.appendingPathComponent("Firmware/timer-pwm-ic-enc-demo.elf"))
        #expect(fw.stackPointer == 0x20020000)
        #expect(fw.vectorAddress == 0x08000000)
        #expect(fw.resetVector & 1 == 1)
    }

    /// v0.24.2 TIM1/TIM8 死区四分段边界、CKD 缩放、有效极性重叠检测、BDTR 快照与探针 ELF 校验。
    @Test func timerDeadTimeBreakAndProbeFirmware() throws {
        // 1. DTG 四分段边界精确核对 (RM0090 17.4.18)
        let boundaries: [(UInt8, Int, UInt64)] = [
            (0x00, 0, 0),
            (0x7F, 0, 127),
            (0x80, 1, 128),
            (0xBF, 1, 254),
            (0xC0, 2, 256),
            (0xDF, 2, 504),
            (0xE0, 3, 512),
            (0xFF, 3, 1008)
        ]
        for (dtg, seg, expectedTicks) in boundaries {
            #expect(TimerDeadTimeModel.segmentIndex(dtg: dtg) == seg)
            #expect(TimerDeadTimeModel.dtsTicks(dtg: dtg) == expectedTicks)
        }
        #expect(TimerDeadTimeModel.coreTicks(dtg: 0x80, ckd: 0) == 128)
        #expect(TimerDeadTimeModel.coreTicks(dtg: 0x80, ckd: 1) == 256)
        #expect(TimerDeadTimeModel.coreTicks(dtg: 0x80, ckd: 2) == 512)
        #expect(abs(TimerDeadTimeModel.deadTimeNS(timerClockHz: 16_000_000, dtg: 0x80, ckd: 0) - 8_000.0) < 0.01)
        #expect(TimerDeadTimeModel.digitalSimulationScopeNote.contains("数字波形"))

        // 2. 按有效极性判断主输出与互补输出是否重叠并核对实测死区
        let mainHigh = TraceSeries(
            start: 0, end: 100_000, initial: 0,
            events: [TraceEvent(time: 10_000, source: 8, value: 1), TraceEvent(time: 50_000, source: 8, value: 0)]
        )
        let compHigh = TraceSeries(
            start: 0, end: 100_000, initial: 1,
            events: [TraceEvent(time: 2_000, source: 29, value: 0), TraceEvent(time: 58_000, source: 29, value: 1)]
        )
        let noOverlap = TimerComplementaryAnalyzer.analyze(mainSeries: mainHigh, compSeries: compHigh)
        #expect(noOverlap.overlapCount == 0 && noOverlap.transitionCount == 2 && noOverlap.minDeadTimeNS == 8_000 && noOverlap.maxDeadTimeNS == 8_000)

        // 互补通道低有效 (CC1NP=1)：主高=1、互补低=0 同时出现视为有效极性重叠
        let compActiveLowSafe = TraceSeries(
            start: 0, end: 100_000, initial: 0,
            events: [TraceEvent(time: 2_000, source: 7, value: 1), TraceEvent(time: 58_000, source: 7, value: 0)]
        )
        let activeLowReport = TimerComplementaryAnalyzer.analyze(
            mainSeries: mainHigh, compSeries: compActiveLowSafe,
            mainActiveLow: false, compActiveLow: true
        )
        #expect(activeLowReport.overlapCount == 0 && activeLowReport.minDeadTimeNS == 8_000)

        let overlapReport = TimerComplementaryAnalyzer.analyze(
            mainSeries: mainHigh, compSeries: compHigh,
            mainActiveLow: false, compActiveLow: true
        )
        #expect(overlapReport.overlapCount > 0)

        // 3. TimerBreakDeadTimeSnapshot 解析与 BDTR 位域
        let snap = try TimerBreakDeadTimeSnapshot.parse("TIMBDTR_1 00003080 0 0 1 1 1 1 128 0 8000 1 2 0 8000 0|1,1,0,1,0,0,0,0,0;2,0,0,0,0,0,0,0,0;3,0,0,0,0,0,0,0,0")
        #expect(snap.instance == 1 && !snap.moe && snap.breakActive && snap.bif && snap.cancelledEdges == 2 && snap.overlapCount == 0)
        #expect(throws: LabFailure.self) { _ = try TimerBreakDeadTimeSnapshot.parse("BAD") }
        let bdtrReg = try #require(Register.all.first { $0.name == "TIM1_BDTR" })
        let bdtrFields = TimerRegisters.fields(bdtrReg, value: 0xB080)
        #expect(bdtrFields.count == 8)

        // 4. timer-deadtime-break-demo.elf 启动向量校验
        let fw = try Firmware(url: source.appendingPathComponent("Firmware/timer-deadtime-break-demo.elf"))
        #expect(fw.stackPointer == 0x20020000)
        #expect(fw.vectorAddress == 0x08000000)
        #expect(fw.resetVector & 1 == 1)
    }

    @Test("DMA1/DMA2 通用传输：流盘点解析、合法性校验与验收固件")
    func dmaGeneralController() throws {
        // 1. DMAControllerSnapshot 8 路流解析
        let raw = "DMAINV_2|" + (0..<8).map { i in
            switch i {
            case 0:
                return "0,managed_copy,MEM2MEM,0,0,2,normal,0,32,32,1,1,20000104,20000204,00000000,4,0,30,1,1,0,0,0,none"
            case 1:
                return "1,managed_copy,MEM2MEM,1,2,2,circular,0,32,32,1,1,20000104,20000304,00000000,2,1,30,3,3,0,0,1,mid_transfer_disable"
            case 2:
                return "2,managed_copy,MEM2MEM,0,0,2,double_buffer,0,32,32,1,1,20000104,20000404,20000424,2,2,20,2,2,0,2,0,none"
            case 7:
                return "7,managed_tx,USART1_TX(CH3!),3,0,1,normal,0,8,8,0,1,40011004,20000104,00000000,4,4,08,0,0,1,0,0,invalid_channel"
            default:
                return "\(i),idle,CH0,0,0,0,normal,0,8,8,0,0,00000000,00000000,00000000,0,0,00,0,0,0,0,0,none"
            }
        }.joined(separator: ";")
        let snap = try DMAControllerSnapshot.parse(raw)
        #expect(snap.controller == 2 && snap.streams.count == 8)
        let s0 = try #require(snap.stream(0))
        #expect(s0.channel == 0 && s0.priority == 0 && s0.htif && s0.tcif && !s0.teif && s0.pathOwnership == .managedCopy)
        let s1 = try #require(snap.stream(1))
        #expect(s1.workMode == .circular && s1.abortCount == 1 && s1.lastError == .midTransferDisable)
        let s2 = try #require(snap.stream(2))
        #expect(s2.workMode == .doubleBuffer && s2.memory1Address == 0x2000_0424 && s2.switchCount == 2)
        let s7 = try #require(snap.stream(7))
        #expect(s7.channel == 3 && s7.teif && s7.lastError == .invalidChannel && s7.requestSource == "USART1_TX(CH3!)")
        #expect(throws: LabFailure.self) { _ = try DMAControllerSnapshot.parse("BAD") }

        // 2. DMATransferValidator 规则（禁止静默修正通道、DMA1 禁止 M2M、CCM 越界与对齐检查）
        #expect(DMATransferValidator.validate(controller: 1, stream: 0, cr: 0x0000_5681, ndtr: 4, par: 0x2000_0104, m0ar: 0x2000_0204) == .dma1M2MUnsupported)
        #expect(DMATransferValidator.validate(controller: 2, stream: 3, cr: 0x0000_5681, ndtr: 4, par: 0x2000_0104, m0ar: 0x1000_0000) == .outOfBounds)
        #expect(DMATransferValidator.validate(controller: 2, stream: 0, cr: 0x0000_5681, ndtr: 4, par: 0x2000_0102, m0ar: 0x2000_0204) == .misaligned)
        #expect(DMATransferValidator.validate(controller: 2, stream: 0, cr: 0x0000_5681, ndtr: 0, par: 0x2000_0104, m0ar: 0x2000_0204) == .zeroNDTR)
        #expect(DMATransferValidator.validate(controller: 2, stream: 7, cr: 0x0600_0441, ndtr: 4, par: 0x4001_1004, m0ar: 0x2000_0104) == .invalidChannel)
        #expect(DMATransferValidator.validate(controller: 2, stream: 0, cr: (1 << 25) | 0x0000_0401, ndtr: 4, par: 0x4001_204C, m0ar: 0x2000_0204) == .invalidChannel)
        #expect(DMATransferValidator.validate(controller: 2, stream: 0, cr: 0x0000_0401, ndtr: 4, par: 0x4001_204C, m0ar: 0x2000_0204) == .none)
        #expect(DMATransferValidator.validate(controller: 2, stream: 2, cr: 0x0004_5681, ndtr: 2, par: 0x0800_0000, m0ar: 0x2000_0404, m1ar: 0x2000_0424) == .none)
        #expect(DMATransferValidator.validate(controller: 2, stream: 2, cr: 0x0004_5681, ndtr: 2, par: 0x2000_0104, m0ar: 0x2000_0404, m1ar: 0x1000_0000) == .outOfBounds)

        // 3. dma-general-demo.elf 启动向量校验
        let fw = try Firmware(url: source.appendingPathComponent("Firmware/dma-general-demo.elf"))
        #expect(fw.stackPointer == 0x20020000)
        #expect(fw.vectorAddress == 0x08000000)
        #expect(fw.resetVector & 1 == 1)
    }

    @Test("ADC1 多通道循环采集：快照解析、斜率与二轮覆盖、禁读 DR 守卫及探针固件")
    func adcCircularCapture() throws {
        // 1. 快照解析与半区整组对齐
        let raw = "ADCCIRC_0 12 1 1 1 1 0 0 16 8 32 2 2 2 0 1 0 0 0|10,11|3,4|1,10,400,0,0,0;2,11,3600,1,0,0;8,11,3420,7,0,0;9,10,560,8,1,0;16,11,3180,15,1,0"
        let snap = try ADCCircularSnapshot.parse(raw)
        #expect(snap.streamIndex == 0 && snap.resolution == .bits12 && snap.scan && snap.continuous && snap.dmaEnabled && snap.dds)
        #expect(snap.sequence == [10, 11] && snap.sampleCycles == [56, 84])
        #expect(snap.bufferLength == 16 && snap.halfLength == 8 && snap.wholeGroupsPerHalf)
        #expect(snap.totalTransfers == 32 && snap.halfTransferCount == 2 && snap.fullTransferCount == 2 && snap.wrapCount == 2)
        #expect(!snap.hasOverrun && snap.drReadsByInspector == 0)
        #expect(snap.trigger.label == "SWSTART（连续）")
        #expect(ADCCircularAnalyzer.verifyChannelOrder(snap.recentTransfers, sequence: [10, 11], bufferLength: 16))
        #expect(throws: LabFailure.self) { _ = try ADCCircularSnapshot.parse("BAD") }

        // 2. 慢消费溢出报告与面板绝不读取 ADC1_DR (0x4001204C)
        let slowRaw = "ADCCIRC_0 12 1 1 0 1 1 8 16 8 48 3 3 3 12 4 2 0 0|10,11|3,4|-"
        let slow = try ADCCircularSnapshot.parse(slowRaw)
        #expect(slow.hasOverrun && slow.overrunCount == 2 && slow.unconsumedHalves == 4 && slow.dmaBlockedCount == 12)
        #expect(slow.trigger.label == "TIM3_TRGO · 上升沿")
        #expect(!ADCSnapshot.inspectedADCRegisters.contains(ADCSnapshot.adcDataRegisterAddress))

        // 3. 双通道不同斜率与第二轮覆盖校验
        let ramp10 = ADCRampSpec(channel: 10, startCode: 400, stepCode: 40, minCode: 200, maxCode: 3800)
        let ramp11 = ADCRampSpec(channel: 11, startCode: 3600, stepCode: -60, minCode: 200, maxCode: 3800)
        var r1: [UInt16] = []
        var r2: [UInt16] = []
        for g in 0..<8 {
            r1.append(UInt16(ramp10.expectedCode(at: g)))
            r1.append(UInt16(ramp11.expectedCode(at: g)))
            r2.append(UInt16(ramp10.expectedCode(at: g + 8)))
            r2.append(UInt16(ramp11.expectedCode(at: g + 8)))
        }
        #expect(ADCCircularAnalyzer.verifyDualSlopes(r1, ch0Increasing: true, ch1Increasing: false))
        #expect(ADCCircularAnalyzer.verifyDualSlopes(r2, ch0Increasing: true, ch1Increasing: false))
        #expect(ADCCircularAnalyzer.verifyRound2Overwrite(round1: r1, round2: r2))
        #expect(!ADCCircularAnalyzer.verifyRound2Overwrite(round1: r1, round2: r1))

        // 4. adc-circular-demo.elf 启动向量校验
        let fw = try Firmware(url: source.appendingPathComponent("Firmware/adc-circular-demo.elf"))
        #expect(fw.stackPointer == 0x20020000)
        #expect(fw.vectorAddress == 0x08000000)
        #expect(fw.resetVector & 1 == 1)
    }

    @Test("UART/SPI/I2C 联动 DMA：同序号关联日志、通道校验、撤销防重复中断与探针固件")
    func peripheralBusDMACoordination() throws {
        // 1. 解析 DMA2（USART1 TX/LINE_TC + SPI1 全双工 + 中途撤销）与 DMA1（I2C1 REG_PTR/TAIL_NACK + I2C2）
        let j2 = try BusDMAJournalSnapshot.parse("BUSDMA_2|1,USART1,5,IDLE_FRAME,7,57,49,idle_frame;2,USART1,7,TX_TC,6,0,33,dma_tx_done;3,USART1,7,LINE_TC,6,0,33,uart_line_tc;4,SPI1,0,SPI_RX_TC,12,0,168,cs_low;5,USART1,7,ABORT,8,24,-1,mid_transfer_disable")
        let j1 = try BusDMAJournalSnapshot.parse("BUSDMA_1|1,I2C1,6,REG_PTR,1,4,4,reg_ptr;2,I2C1,6,I2C_TX_TC,5,0,180,tx_done;3,I2C1,0,TAIL_NACK,8,1,-1,last_nack;4,I2C1,0,I2C_RX_TC,8,0,184,last_nack;5,I2C2,2,I2C_RX_TC,2,0,128,last_nack")
        #expect(BusDMACorrelator.verifyMonotonicSequences(j2.entries))
        #expect(BusDMACorrelator.verifyMonotonicSequences(j1.entries))
        #expect(BusDMACorrelator.verifyBufferAndLastByte(j2.entries, bus: .usart1, phase: "IDLE_FRAME", expectedLength: 7, expectedLastByte: 0x31))
        #expect(BusDMACorrelator.verifyBufferAndLastByte(j2.entries, bus: .usart1, phase: "LINE_TC", expectedLength: 6, expectedLastByte: 0x21))
        #expect(BusDMACorrelator.verifyBufferAndLastByte(j2.entries, bus: .spi1, phase: "SPI_RX_TC", expectedLength: 12, expectedLastByte: 0xA8))
        #expect(BusDMACorrelator.verifyBufferAndLastByte(j1.entries, bus: .i2c1, phase: "I2C_RX_TC", expectedLength: 8, expectedLastByte: 0xB8))
        #expect(BusDMACorrelator.verifyExactCompletions(j2.entries, bus: .usart1, stream: 7, tcPhase: "TX_TC", expectedCount: 1))
        #expect(BusDMACorrelator.verifyMidTransferRevoke(j2.entries, bus: .usart1, stream: 7, tcPhase: "TX_TC"))
        #expect(throws: LabFailure.self) { _ = try BusDMAJournalSnapshot.parse("BAD") }

        // 2. 撤销后若出现虚假 TC 中断必须被检出
        let dupTC = try BusDMAJournalSnapshot.parse("BUSDMA_2|1,USART1,7,ABORT,8,24,-1,mid_transfer_disable;2,USART1,7,TX_TC,32,0,0,dma_tx_done")
        #expect(!BusDMACorrelator.verifyMidTransferRevoke(dupTC.entries, bus: .usart1, stream: 7, tcPhase: "TX_TC"))

        // 3. SPI1 / I2C1 / I2C2 通道映射与错误映射校验
        #expect(DMATransferValidator.requestSourceLabel(controller: 2, stream: 3, channel: 3, direction: .m2p, par: 0x4001_300C) == "SPI1_TX")
        #expect(DMATransferValidator.requestSourceLabel(controller: 2, stream: 3, channel: 0, direction: .m2p, par: 0x4001_300C) == "SPI1_TX(CH0!)")
        #expect(DMATransferValidator.requestSourceLabel(controller: 1, stream: 6, channel: 1, direction: .m2p, par: 0x4000_5410) == "I2C1_TX")
        #expect(DMATransferValidator.requestSourceLabel(controller: 1, stream: 2, channel: 7, direction: .p2m, par: 0x4000_5810) == "I2C2_RX")
        #expect(DMATransferValidator.validate(controller: 2, stream: 3, cr: 0x0600_0441, ndtr: 8, par: 0x4001_300C, m0ar: 0x2000_0240) == .none)
        #expect(DMATransferValidator.validate(controller: 2, stream: 3, cr: 0x0000_0441, ndtr: 8, par: 0x4001_300C, m0ar: 0x2000_0240) == .invalidChannel)
        #expect(DMATransferValidator.validate(controller: 1, stream: 6, cr: 0x0200_0441, ndtr: 5, par: 0x4000_5410, m0ar: 0x2000_02C0) == .none)
        #expect(DMATransferValidator.validate(controller: 1, stream: 6, cr: 0x0800_0441, ndtr: 5, par: 0x4000_5410, m0ar: 0x2000_02C0) == .invalidChannel)
        #expect(DMATransferValidator.validate(controller: 1, stream: 2, cr: 0x0E00_0401, ndtr: 2, par: 0x4000_5810, m0ar: 0x2000_02E0) == .none)

        // 4. bus-dma-demo.elf 启动向量校验
        let fw = try Firmware(url: source.appendingPathComponent("Firmware/bus-dma-demo.elf"))
        #expect(fw.stackPointer == 0x20020000)
        #expect(fw.vectorAddress == 0x08000000)
        #expect(fw.resetVector & 1 == 1)
    }

    @Test("v0.26.0 SPL/HAL/LL 兼容矩阵：4×4 交叉表、保留初始化顺序、缺工程未执行、卡死诊断与反作弊")
    func libraryCompatibilityMatrix() throws {
        let specs: [(FirmwareLibraryFlavor, String, String)] = [
            (.register, "compat-reg-demo.elf", "REG_ORDER"),
            (.spl, "compat-spl-demo.elf", "SPL_ORDER"),
            (.hal, "compat-hal-demo.elf", "HAL_ORDER"),
            (.ll, "compat-ll-demo.elf", "LL_ORDER")
        ]
        let ref = ObservableBehaviorSnapshot(
            ledStates: [true, false, true, false],
            uartBootBytes: Array("SYNC-OK\n".utf8),
            uartEchoBytes: Array("PING".utf8),
            adcSamples: [600, 3200, 630, 3160, 660, 3120, 690, 3080, 720, 3040, 750, 3000, 780, 2960, 810, 2920],
            adcHalfTransfers: 2,
            adcFullTransfers: 2,
            pwmPeriodUS: 1000.0,
            pwmDutyPercent: 50.0,
            pwmEnabled: true,
            irqCount: 8,
            selfReportedPass: true
        )
        let candidate = ObservableBehaviorSnapshot(
            ledStates: [true, false, true, false],
            uartBootBytes: Array("SYNC-OK\n".utf8),
            uartEchoBytes: Array("PING".utf8),
            adcSamples: ref.adcSamples.map { $0 + 8 },
            adcHalfTransfers: 2,
            adcFullTransfers: 2,
            pwmPeriodUS: 1004.0,
            pwmDutyPercent: 50.4,
            pwmEnabled: true,
            irqCount: 8,
            selfReportedPass: true
        )

        var cells: [CompatibilityMatrixCell] = []
        var firstMeta: FirmwareBuildMetadata?
        for (flavor, file, initTag) in specs {
            let fw = try Firmware(url: source.appendingPathComponent("Firmware/\(file)"))
            #expect(fw.stackPointer == 0x20020000 && fw.vectorAddress == 0x08000000 && (fw.resetVector & 1) == 1)
            let meta = FirmwareBuildMetadata(
                compiler: "clang arm-none-eabi",
                libraryFlavor: flavor,
                libraryVersion: flavor.displayName,
                optimizationLevel: "-O0",
                initSequenceTag: initTag,
                firmwareName: file,
                linkerLayout: LinkerLayoutSummary.from(firmware: fw)
            )
            if firstMeta == nil { firstMeta = meta }
            for feature in CompatibilityFeature.allCases {
                cells.append(CompatibilityMatrixEvaluator.evaluateCell(
                    feature: feature,
                    flavor: flavor,
                    metadata: meta,
                    stageMask: CompatibilityProbeStage.allMask,
                    virtualTimeUS: 60_000,
                    lastPC: 0x0800_01C0,
                    timeoutMS: 45,
                    timedOut: false,
                    waitingFlag: nil,
                    behavior: flavor == .register ? ref : candidate,
                    referenceBehavior: flavor == .register ? nil : ref
                ))
            }
        }

        let report = CompatibilityMatrixReport(cells: cells)
        #expect(report.passedCount == 16 && report.failedCount == 0 && report.stalledCount == 0 && report.notExecutedCount == 0)
        #expect(Set(cells.compactMap { $0.metadata?.initSequenceTag }).count == 4)
        let md = report.markdownTable()
        #expect(md.contains("| LED |") && md.contains("| 串口 |") && md.contains("| ADC DMA |") && md.contains("| PWM |"))

        // 缺工程单列未执行
        let missing = CompatibilityMatrixEvaluator.evaluateCell(
            feature: .adcDMA, flavor: .ll, metadata: nil, stageMask: 0,
            virtualTimeUS: 0, lastPC: 0, timeoutMS: 0, timedOut: false,
            waitingFlag: nil, behavior: nil
        )
        #expect(missing.status == .notExecuted && missing.missingReason != nil)

        // 卡死诊断：必须输出最后 PC、等待标志、超时时间与首个差异
        let waitFlag = CompatibilityMatrixEvaluator.identifyWaitingFlag(waitFlagCode: 1, rccCR: 0x0001_0083)
        let stalled = CompatibilityMatrixEvaluator.evaluateCell(
            feature: .uart, flavor: .spl, metadata: firstMeta, stageMask: 0x01,
            virtualTimeUS: 45_000, lastPC: 0x0800_0112, timeoutMS: 45,
            timedOut: true, waitingFlag: waitFlag, behavior: ref
        )
        #expect(stalled.status == .stalled)
        #expect(stalled.stall?.lastPC == 0x0800_0112)
        #expect(stalled.stall?.waitingFlag.contains("HSERDY") == true)
        #expect(stalled.stall?.timeoutMS == 45)
        #expect(stalled.stall?.stuckStage == .clockSwitch)
        #expect(stalled.firstDifference != nil)

        // 反作弊：固件自报成功但硬件观察不匹配，必须判失败
        let spoof = ObservableBehaviorSnapshot(
            ledStates: [false, false, false, false], uartBootBytes: Array("WRONG".utf8), uartEchoBytes: [],
            adcSamples: Array(repeating: 0, count: 16), adcHalfTransfers: 0, adcFullTransfers: 0,
            pwmPeriodUS: 0, pwmDutyPercent: 0, pwmEnabled: false, irqCount: 0, selfReportedPass: true
        )
        for feature in CompatibilityFeature.allCases {
            let spoofRes = CompatibilityMatrixEvaluator.evaluateCell(
                feature: feature, flavor: .hal, metadata: firstMeta,
                stageMask: CompatibilityProbeStage.allMask, virtualTimeUS: 20_000,
                lastPC: 0x0800_0180, timeoutMS: 45, timedOut: false, waitingFlag: nil,
                behavior: spoof
            )
            #expect(spoofRes.status == .failed)
            #expect(spoofRes.firstDifference?.summary.contains("拒绝固件自报成功标志") == true)
        }
    }

    @Test("v0.26.1 Keil 课堂工程回归：相对别名清单、ELF/符号/结构布局静态核对、去符号黑盒、6 分组与四分类报告")
    func keilClassroomRegressionModelsAndPreflight() throws {
        // 1. 清单加载与相对别名路径安全校验（拒绝绝对路径与 .. 越界）
        let manifestURL = source.appendingPathComponent("Tests/Headless/keil-classroom-manifest.json")
        let manifest = try JSONDecoder().decode(ClassroomManifest.self, from: Data(contentsOf: manifestURL))
        try manifest.validate()
        #expect(Set(manifest.entries.map(\.group)) == Set(ClassroomCaseGroup.allCases))
        #expect(manifest.entries.count == 6)

        let absManifest = ClassroomManifest(
            description: "invalid-abs",
            entries: [ClassroomManifestEntry(alias: "bad-abs", group: .dma, title: "abs", relativePath: "/Users/me/demo.axf", isPrivate: true)]
        )
        #expect(throws: LabFailure.self) { try absManifest.validate() }

        let travManifest = ClassroomManifest(
            description: "invalid-trav",
            entries: [ClassroomManifestEntry(alias: "bad-trav", group: .uart, title: "trav", relativePath: "../outside/demo.axf", isPrivate: true)]
        )
        #expect(throws: LabFailure.self) { try travManifest.validate() }

        // 2. 私有 AXF 在公开 CI 缺失时自动回退至等价公开探针
        let fwDir = source.appendingPathComponent("Firmware")
        for entry in manifest.entries {
            let resolved = manifest.resolveFirmwareURL(for: entry, privateRoot: nil, publicFirmwareRoot: fwDir)
            #expect(resolved.url != nil && resolved.usedPublicFallback && resolved.missingReason == nil)
        }

        // 3. 探针 ELF 启动向量、带符号结构布局校验（正常 & 重叠拦截）与去符号黑盒切换
        let probeURL = fwDir.appendingPathComponent("keil-classroom-demo.elf")
        let probeFW = try Firmware(url: probeURL)
        #expect(probeFW.vectorAddress == 0x0800_0000 && probeFW.stackPointer == 0x2002_0000 && (probeFW.resetVector & 1) == 1)
        let rawBytes = try Data(contentsOf: probeURL)

        let withSymbols = try #require(FirmwarePreflightInspector.appendSyntheticSymtab(to: rawBytes, symbols: [
            (name: "usart1_info", address: 0x2000_0300, size: 20, type: 1),
            (name: "usart2_info", address: 0x2000_0320, size: 20, type: 1)
        ]))
        let badOverlap = try #require(FirmwarePreflightInspector.appendSyntheticSymtab(to: rawBytes, symbols: [
            (name: "usart1_info", address: 0x2000_0300, size: 32, type: 1),
            (name: "usart2_info", address: 0x2000_0310, size: 32, type: 1)
        ]))
        let stripped = try #require(FirmwarePreflightInspector.stripSymbols(from: withSymbols))

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("keil-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let symURL = tmpDir.appendingPathComponent("sym.axf")
        let overlapURL = tmpDir.appendingPathComponent("overlap.axf")
        let strippedURL = tmpDir.appendingPathComponent("stripped.elf")
        try withSymbols.write(to: symURL)
        try badOverlap.write(to: overlapURL)
        try stripped.write(to: strippedURL)

        let layoutRules = [
            FirmwareStructLayoutExpectation(symbolName: "usart1_info", minimumSize: 3, requireInSRAM: true, mustNotOverlapWith: ["usart2_info"]),
            FirmwareStructLayoutExpectation(symbolName: "usart2_info", minimumSize: 3, requireInSRAM: true, mustNotOverlapWith: ["usart1_info"])
        ]
        let symPre = FirmwarePreflightInspector.inspect(try Firmware(url: symURL), expectedLayouts: layoutRules)
        #expect(symPre.hasSymbols && !symPre.blackBoxModeRequired && symPre.structLayoutValid && symPre.bucket == .passed)
        #expect(symPre.resolvedSymbols["usart1_info"] == 0x2000_0300 && symPre.resolvedSymbols["usart2_info"] == 0x2000_0320)

        let overlapPre = FirmwarePreflightInspector.inspect(try Firmware(url: overlapURL), expectedLayouts: layoutRules)
        #expect(overlapPre.hasSymbols && !overlapPre.structLayoutValid && overlapPre.bucket == .firmwareConfigError)

        let strippedPre = FirmwarePreflightInspector.inspect(try Firmware(url: strippedURL), expectedLayouts: layoutRules)
        #expect(!strippedPre.hasSymbols && strippedPre.blackBoxModeRequired && strippedPre.isRunnable && strippedPre.bucket == .passed)

        // 4. 四分类回归报告（已通过 / 固件配置错误 / 模拟器缺口 / 证据不足）
        let report = ClassroomRegressionReport(results: [
            ClassroomCaseResult(alias: "keil-dma-7byte-tx", group: .dma, title: "DMA 7B", bucket: .passed, usedPublicProbeFallback: true, blackBoxMode: true, summary: "7 字节含 NUL 通过", detail: "48656C6C6F2100"),
            ClassroomCaseResult(alias: "keil-bad-cfg", group: .uart, title: "UART 错配", bucket: .firmwareConfigError, usedPublicProbeFallback: false, blackBoxMode: false, summary: "缓冲重叠", detail: "usart1_info 与 usart2_info 重叠"),
            ClassroomCaseResult(alias: "keil-sim-gap", group: .timer, title: "TIM 缺口", bucket: .simulatorGap, usedPublicProbeFallback: true, blackBoxMode: true, summary: "未建模特性", detail: "模拟缺口"),
            ClassroomCaseResult(alias: "keil-missing", group: .rtos, title: "RTOS 缺失", bucket: .insufficientEvidence, usedPublicProbeFallback: false, blackBoxMode: true, summary: "私有 AXF 缺失", detail: "仅本地运行")
        ])
        let md = report.markdownReport()
        #expect(report.passed.count == 1 && report.firmwareConfigErrors.count == 1 && report.simulatorGaps.count == 1 && report.insufficientEvidence.count == 1)
        #expect(md.contains("## 已通过") && md.contains("## 固件配置错误") && md.contains("## 模拟器缺口") && md.contains("## 证据不足"))
    }

    @Test("v0.27.0 C 源码定位：编译单元索引、同名 C 文件消歧、Windows/中文路径重映射、异常诊断与摘要缓存隔离")
    func cSourceLocationIndexRemapAndCache() throws {
        // 1. 对照 Scripts/build-debug-demo.py 生成样例的符号与 DWARF 行表
        let demoFW = try Firmware(url: source.appendingPathComponent("Firmware/debug-demo.elf"))
        let cache = SourceIndexCache()
        let demoLines = cache.index(for: demoFW)
        let demoSymbols = Set(DebugWatch.symbols(demoFW).map(\.name))
        let entry = demoFW.resetVector & ~1
        #expect(!demoLines.compilationUnits.isEmpty)
        #expect(!demoLines.addressRanges.isEmpty)
        #expect(demoLines.lookup(entry)?.basename == "debug-demo.c")
        #expect(demoSymbols.isSuperset(of: ["input_value", "sum", "doubled"]))

        // 2. 构建双编译单元 DWARF v4 ELF：含两个同名 utils.c、Windows 盘符、中文路径、丢失文件、未覆盖间隙与优化行号跳跃
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("studio-sourceloc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp.appendingPathComponent("工程/模块A"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tmp.appendingPathComponent("工程/模块B"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tmp.appendingPathComponent("工程/传感器"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let fileA = tmp.appendingPathComponent("工程/模块A/utils.c")
        let fileB = tmp.appendingPathComponent("工程/模块B/utils.c")
        let fileCN = tmp.appendingPathComponent("工程/传感器/采样.c")
        try "int a(void) { return 1; }\n".write(to: fileA, atomically: true, encoding: .utf8)
        try "int b(void) { return 2; }\n".write(to: fileB, atomically: true, encoding: .utf8)
        try "int sample(void) { return 3; }\n".write(to: fileCN, atomically: true, encoding: .utf8)

        let synData = try #require(SourceLines.buildSyntheticDebugLineELF(baseFirmware: demoFW, units: [
            SyntheticDWARFUnit(
                includeDirectories: ["C:\\Work\\工程\\模块A"],
                files: [.init(name: "utils.c", directoryIndex: 1)],
                rows: [
                    .init(address: 0x0800_0200, fileIndex: 1, line: 10),
                    .init(address: 0x0800_0204, fileIndex: 1, line: 24),
                    .init(address: 0x0800_0208, fileIndex: 1, line: 12)
                ],
                endAddress: 0x0800_020C
            ),
            SyntheticDWARFUnit(
                includeDirectories: ["D:\\Repo\\工程\\模块B", "C:\\Work\\工程\\传感器"],
                files: [
                    .init(name: "utils.c", directoryIndex: 1),
                    .init(name: "采样.c", directoryIndex: 2),
                    .init(name: "missing.c", directoryIndex: 2)
                ],
                rows: [
                    .init(address: 0x0800_0220, fileIndex: 1, line: 10),
                    .init(address: 0x0800_0224, fileIndex: 2, line: 15),
                    .init(address: 0x0800_0228, fileIndex: 3, line: 30)
                ],
                endAddress: 0x0800_022C
            )
        ]))
        let synURL = tmp.appendingPathComponent("multi-cu.elf")
        try synData.write(to: synURL)
        let synFW = try Firmware(url: synURL)
        let synLines = cache.index(for: synFW)
        let remapper = SourcePathRemapper(projectRoot: tmp)

        // 两个同名 C 文件独立定位且断点互不串扰
        let locA = try #require(synLines.lookup(0x0800_0200))
        let locB = try #require(synLines.lookup(0x0800_0220))
        #expect(locA.fileID != locB.fileID)
        let resA = synLines.resolve(0x0800_0200, remapper: remapper)
        let resB = synLines.resolve(0x0800_0220, remapper: remapper)
        #expect(resA.fileDescriptor?.hasSameNameCollision == true)
        #expect(resB.fileDescriptor?.hasSameNameCollision == true)
        #expect(resA.fileDescriptor?.displayName == "模块A/utils.c")
        #expect(resB.fileDescriptor?.displayName == "模块B/utils.c")
        #expect(resA.localURL?.standardizedFileURL == fileA.standardizedFileURL)
        #expect(resB.localURL?.standardizedFileURL == fileB.standardizedFileURL)
        #expect(synLines.breakpoints(fileID: locA.fileID)[10] == [0x0800_0200])
        #expect(synLines.breakpoints(fileID: locB.fileID)[10] == [0x0800_0220])

        // Windows 盘符 + 中文路径重映射
        let resCN = synLines.resolve(0x0800_0224, remapper: remapper)
        #expect(resCN.fileDescriptor?.windowsDrive == "C:")
        #expect(resCN.localURL?.standardizedFileURL == fileCN.standardizedFileURL)
        #expect(resCN.reason == nil)

        // 源文件丢失、行表无覆盖、优化后行号跳跃：均给出原因并保留地址视图
        let resMissing = synLines.resolve(0x0800_0228, remapper: remapper)
        if case .sourceFileMissing = resMissing.status {
            #expect(resMissing.preservesAddressView && resMissing.reason != nil)
        } else {
            Issue.record("预期 sourceFileMissing 状态")
        }
        let resUncovered = synLines.resolve(0x0800_0214, remapper: remapper)
        if case .noLineCoverage = resUncovered.status {
            #expect(resUncovered.preservesAddressView && resUncovered.reason != nil)
        } else {
            Issue.record("预期 noLineCoverage 状态")
        }
        let resJump = synLines.resolve(0x0800_0208, remapper: remapper, previous: synLines.lookup(0x0800_0204), previousPC: 0x0800_0204)
        #expect(resJump.isOptimizedJump && resJump.preservesAddressView && resJump.reason != nil)
        #expect(synLines.detectOptimizedLineJumps().contains { $0.fromLine == 24 && $0.toLine == 12 })

        // 按固件 SHA-256 隔离缓存 & 恢复执行后旧快照只读
        cache.setRemapper(remapper, for: synFW.sha256)
        #expect(demoFW.sha256 != synFW.sha256)
        #expect(cache.remapper(for: demoFW.sha256).projectRoot == nil)
        #expect(cache.remapper(for: synFW.sha256).projectRoot == tmp)
        let liveSnap = DebugSnapshot(pc: 0x0800_0200, array: nil, elements: [], watched: [:], frames: [],
                                     registers: ["PC": 0x0800_0200], instructions: [], memory: Data(),
                                     base: 0x2000_0000, pauseSequence: 5, firmwareSHA256: synFW.sha256,
                                     sourceResolution: resA)
        let roSnap = liveSnap.markedReadOnly()
        #expect(!liveSnap.isReadOnly && roSnap.isReadOnly && roSnap.pauseSequence == 5 && roSnap.readableRanges.count == 3)
    }

    @Test("v0.27.1 断点、条件和单步：源码行断点解析、无副作用安全条件求值、用户/临时断点隔离、取消令牌与验收固件")
    func breakpointsConditionsSteppingAndProbeFirmware() throws {
        // 1. debug-step-demo.elf 向量、全局符号与 DWARF 行表校验
        let fw = try Firmware(url: source.appendingPathComponent("Firmware/debug-step-demo.elf"))
        #expect(fw.stackPointer == 0x2002_0000 && fw.vectorAddress == 0x0800_0000 && (fw.resetVector & 1) == 1)
        let lines = SourceLines(firmware: fw)
        let entry = fw.resetVector & ~1
        let entryLoc = try #require(lines.lookup(entry))
        #expect(entryLoc.basename == "debug-step-demo.c")
        let symbolNames = Set(DebugWatch.symbols(fw).map(\.name))
        #expect(symbolNames.isSuperset(of: ["loop_counter", "accum_sum", "fact_result", "irq_count"]))

        // 2. 源码行解析为可执行地址集合 + 用户断点/临时断点严格隔离
        var table = DebugBreakpointTable()
        let line23Addrs = table.toggleSourceLine(fileID: entryLoc.fileID, line: 23, lines: lines)
        #expect(!line23Addrs.isEmpty)
        let condAt5 = DebugCondition(watch: DebugWatch(name: "loop_counter", address: 0x2000_0000), comparison: .equal, threshold: 5)
        for addr in line23Addrs { table.setCondition(condAt5, at: addr) }
        let addedTemp = table.addTemporaryBreakpoint(at: entry)
        #expect(addedTemp)
        #expect(table.temporaryAddresses == [entry])
        table.clearTemporaryBreakpoints()
        #expect(table.temporaryAddresses.isEmpty)
        #expect(table.userAddresses == line23Addrs)
        #expect(table.userConditions.count == line23Addrs.count)
        // 再次切换同一源码行可准确移除用户断点
        _ = table.toggleSourceLine(fileID: entryLoc.fileID, line: 23, lines: lines)
        #expect(table.userAddresses.isEmpty)

        // 3. 无副作用安全内存读取与条件求值
        #expect(DebugCondition.isSafeReadableAddress(0x2000_0000))
        #expect(DebugCondition.isSafeReadableAddress(0x0800_0200))
        #expect(DebugCondition.isSafeReadableAddress(0x1000_0000))
        #expect(!DebugCondition.isSafeReadableAddress(0x2000_0001))
        #expect(!DebugCondition.isSafeReadableAddress(0x4001_1004))
        #expect(!DebugCondition.isSafeReadableAddress(0xE000_ED04))

        let hitEval = condAt5.evaluate { _ in 5 }
        let missEval = condAt5.evaluate { _ in 4 }
        let mmioCond = DebugCondition(watch: DebugWatch(name: "USART1_DR", address: 0x4001_1004), comparison: .equal, threshold: 0)
        var readCalledForMMIO = false
        let mmioEval = mmioCond.evaluate { _ in
            readCalledForMMIO = true
            return 0
        }
        let failReadEval = condAt5.evaluate { _ in throw LabFailure("读取失败") }
        #expect(!readCalledForMMIO)
        if case .matched(5) = hitEval {} else { Issue.record("预期 .matched(5)") }
        if case .notMatched(4) = missEval {} else { Issue.record("预期 .notMatched(4)") }
        if case .unreadable(let msg) = mmioEval { #expect(msg.contains("外设/内核寄存器") && msg.contains("读副作用")) } else { Issue.record("预期 MMIO 拒绝") }
        if case .unreadable = failReadEval {} else { Issue.record("预期读取异常返回 .unreadable") }

        // 4. 取消令牌与中断帧类型区分
        let token = DebugCancellationToken()
        #expect(!token.isCancelled)
        token.cancel()
        #expect(token.isCancelled)
        token.reset()
        #expect(!token.isCancelled)

        let callFrame = DebugFrame(call: entry, destination: entry + 8, resume: entry + 4, stackPointer: 0x2001_FFF0)
        let irqFrame = DebugFrame(call: entry + 4, destination: entry + 16, resume: entry + 4,
                                  stackPointer: 0x2001_FFD0, kind: .interrupt, exceptionNumber: 16)
        #expect(callFrame.kind == .call && callFrame.exceptionNumber == 0)
        #expect(irqFrame.kind == .interrupt && irqFrame.exceptionNumber == 16)
    }

    @Test("v0.27.2 变量、结构体和指针：DWARF 类型索引、有符号成员、同名局部变量、空指针、自引用链表、数组越界、已优化变量与预算守卫")
    func debugVariablesStructsPointersAndLimits() throws {
        let fw = try Firmware(url: source.appendingPathComponent("Firmware/debug-vars-demo.elf"))
        #expect(fw.stackPointer == 0x2002_0000 && fw.vectorAddress == 0x0800_0000 && (fw.resetVector & 1) == 1)

        let typeIndex = DebugTypeIndex(firmware: fw)
        let lines = SourceLines(firmware: fw)
        #expect(typeIndex.hasDWARFInfo)

        // 1. 验证结构体与数组成员地址偏移计算
        let pktBase = try #require(typeIndex.memberAddress(globalName: "g_packet", memberPath: []))
        let nodeABase = try #require(typeIndex.memberAddress(globalName: "g_node_a", memberPath: []))
        let nodeBBase = try #require(typeIndex.memberAddress(globalName: "g_node_b", memberPath: []))
        let nullPtrBase = try #require(typeIndex.memberAddress(globalName: "g_null_ptr", memberPath: []))
        #expect(typeIndex.memberAddress(globalName: "g_packet", memberPath: ["temp_c"]) == pktBase)
        #expect(typeIndex.memberAddress(globalName: "g_packet", memberPath: ["flags"]) == pktBase &+ 2)
        #expect(typeIndex.memberAddress(globalName: "g_packet", memberPath: ["delta"]) == pktBase &+ 4)
        #expect(typeIndex.memberAddress(globalName: "g_packet", memberPath: ["samples[2]"]) == pktBase &+ 16)
        #expect(typeIndex.memberAddress(globalName: "g_node_a", memberPath: ["next"]) == nodeABase &+ 4)

        // 2. 构造与固件运行状态一致的模拟内存和栈帧
        var ram = [UInt32: UInt8]()
        func putU16(_ addr: UInt32, _ v: UInt16) {
            ram[addr] = UInt8(v & 0xFF); ram[addr &+ 1] = UInt8((v >> 8) & 0xFF)
        }
        func putU32(_ addr: UInt32, _ v: UInt32) {
            for i in 0..<4 { ram[addr &+ UInt32(i)] = UInt8((v >> (8 * i)) & 0xFF) }
        }
        putU16(pktBase, UInt16(bitPattern: -25))
        putU16(pktBase &+ 2, 0xA501)
        putU32(pktBase &+ 4, UInt32(bitPattern: -123456))
        for i in 0..<4 { putU32(pktBase &+ 8 &+ UInt32(i * 4), UInt32((i + 1) * 10)) }
        putU32(nodeABase, 101); putU32(nodeABase &+ 4, nodeBBase)
        putU32(nodeBBase, 202); putU32(nodeBBase &+ 4, nodeABase)
        putU32(nullPtrBase, 0)
        let sp: UInt32 = 0x2001_FF00
        putU32(sp &+ 0, 77)
        putU32(sp &+ 4, UInt32(bitPattern: -15))
        putU32(sp &+ 8, UInt32(bitPattern: -15))
        putU32(sp &+ 12, UInt32(bitPattern: -10))

        let reader: DebugVariableEvaluator.MemoryReader = { addr, count in
            var data = Data(capacity: count)
            for i in 0..<count { data.append(ram[addr &+ UInt32(i)] ?? 0) }
            return data
        }

        let entryLoc = try #require(lines.lookup(fw.resetVector & ~1))
        let innerPC = try #require(lines.breakpoints(fileID: entryLoc.fileID)[65]?.first)
        let optDesc = DebugVariableDescriptor(
            id: "local:inspect_locals:opt:v",
            name: "opt_var",
            typeID: -1,
            typeName: "int32_t",
            isGlobal: false,
            location: .optimizedOut(reason: "已被编译器优化")
        )
        let eval = DebugVariableEvaluator.evaluateAll(
            index: typeIndex, pc: innerPC, registers: ["SP": sp, "PC": innerPC],
            pauseSequence: 9, extraVariables: [optDesc], readBytes: reader
        )
        #expect(eval.pauseSequence == 9 && !eval.budgetTruncated)

        // 3. 有符号结构体字段与默认只读
        let pkt = try #require(eval.globals.first { $0.name == "g_packet" })
        #expect(pkt.isReadOnly)
        let temp = try #require(pkt.children.first { $0.name == "temp_c" })
        let delta = try #require(pkt.children.first { $0.name == "delta" })
        if case .scalarSigned(-25, _, 16) = temp.state {} else { Issue.record("temp_c 应为 -25") }
        if case .scalarSigned(-123456, _, 32) = delta.state {} else { Issue.record("delta 应为 -123456") }

        // 4. 同名局部变量（内层 77、外层 -15 标为遮蔽）与已优化变量不可用
        let shadows = eval.locals.filter { $0.name == "shadow_val" }
        #expect(shadows.count == 2 && !shadows[0].isShadowed && shadows[1].isShadowed)
        if case .scalarSigned(77, _, 32) = shadows[0].state {} else { Issue.record("内层 shadow_val 应为 77") }
        if case .scalarSigned(-15, _, 32) = shadows[1].state {} else { Issue.record("外层 shadow_val 应为 -15") }
        let optVar = try #require(eval.locals.first { $0.name == "opt_var" })
        #expect(optVar.state.isUnavailable && optVar.state.editableUInt32 == nil && optVar.state.displayText.contains("不可用"))

        // 5. 空指针与自引用链表循环截断
        let nullPtr = try #require(eval.globals.first { $0.name == "g_null_ptr" })
        if case .pointer(0, true, false, false) = nullPtr.state {
            #expect(nullPtr.children.isEmpty)
        } else {
            Issue.record("g_null_ptr 应为 NULL")
        }
        let nodeA = try #require(eval.globals.first { $0.name == "g_node_a" })
        let derefB = try #require(nodeA.children.first { $0.name == "next" }?.children.first)
        let backPtr = try #require(derefB.children.first { $0.name == "next" })
        if case .pointer(let backAddr, false, true, false) = backPtr.state {
            #expect(backAddr == nodeABase && backPtr.children.isEmpty)
        } else {
            Issue.record("g_node_b.next 应检出循环引用并停止展开")
        }

        // 6. 数组越界返回不可用（绝不用零值填充）、字节预算上限与外设 MMIO 拒绝
        let u32ID = try #require(typeIndex.types.first(where: {
            if case .unsignedInt(32) = $0.value.kind { return true }
            return false
        })?.key)
        let oob = DebugVariableEvaluator.evaluateArrayElement(
            name: "g_packet.samples", baseAddress: pktBase &+ 8, elementTypeID: u32ID,
            declaredCount: 4, index: 4, typeIndex: typeIndex, readBytes: reader
        )
        #expect(oob.state.isUnavailable && oob.state.editableUInt32 == nil && oob.state.displayText.contains("越界"))

        let tight = DebugVariableEvaluator.evaluateAll(
            index: typeIndex, pc: innerPC, registers: ["SP": sp, "PC": innerPC],
            limits: DebugEvaluationLimits(maxTotalBytes: 24, maxDepth: 1), readBytes: reader
        )
        #expect(tight.bytesRead <= 24 && tight.budgetTruncated)
        #expect(!DebugVariableEvaluator.isSafeByteRange(0x4001_1004, count: 4))
        #expect(!DebugVariableEvaluator.isSafeByteRange(0xE000_ED04, count: 4))
    }

    @Test("v0.27.3 调用栈与反汇编：三级调用、递归、IRQ/PendSV 异常栈帧、损坏 SP 停止、推测上限防数据区误判与混合宽度双向定位")
    func debugCallStackUnwindAndVerifiedDisassembly() throws {
        let fw = try Firmware(url: source.appendingPathComponent("Firmware/debug-stack-demo.elf"))
        #expect(fw.stackPointer == 0x2002_0000 && fw.vectorAddress == 0x0800_0000 && (fw.resetVector & 1) == 1)

        let fnIdx = DebugFunctionIndex(firmware: fw)
        let lines = SourceLines(firmware: fw)
        let fnReset = try #require(fnIdx.functions.first { $0.name == "reset" })
        let fnL1 = try #require(fnIdx.functions.first { $0.name == "level1_top" })
        let fnL2 = try #require(fnIdx.functions.first { $0.name == "level2_mid" })
        let fnL3 = try #require(fnIdx.functions.first { $0.name == "level3_leaf" })
        let fnRec = try #require(fnIdx.functions.first { $0.name == "recurse_sum" })
        let fnIrq0 = try #require(fnIdx.functions.first { $0.name == "irq0_handler" })
        let fnIrqW = try #require(fnIdx.functions.first { $0.name == "irq_worker" })
        let fnPendSV = try #require(fnIdx.functions.first { $0.name == "pendsv_handler" })
        let fnTaskW = try #require(fnIdx.functions.first { $0.name == "task_worker" })
        let fnTaskE = try #require(fnIdx.functions.first { $0.name == "task_entry" })
        let fnNoSrc = try #require(fnIdx.functions.first { $0.name == "mixed_nosource_entry" })

        func firstReturnSite(in fn: DebugFunctionSymbol) -> UInt32 {
            var addr = fn.startAddress
            while addr + 4 < fn.endAddress {
                if fnIdx.isValidReturnSite((addr &+ 4) | 1) { return (addr &+ 4) | 1 }
                addr &+= 2
            }
            return (fn.startAddress &+ 4) | 1
        }
        let retInReset = firstReturnSite(in: fnReset)
        let retInL1 = firstReturnSite(in: fnL1)
        let retInL2 = firstReturnSite(in: fnL2)
        let retInRec = firstReturnSite(in: fnRec)
        let retInIrq0 = firstReturnSite(in: fnIrq0)
        let retInTaskE = firstReturnSite(in: fnTaskE)

        var stackMem = [UInt32: UInt32]()
        let wordReader: DebugCallStackUnwinder.WordReader = { addr, count in
            (0..<count).map { stackMem[addr &+ UInt32($0 * 4)] ?? 0 }
        }

        // 1. 三级函数调用 (reset -> level1_top -> level2_mid -> level3_leaf)
        let spL3: UInt32 = 0x2001_FE00
        let spL2 = spL3 &+ UInt32(try #require(fnL3.prologue).frameSize)
        let spL1 = spL2 &+ UInt32(try #require(fnL2.prologue).frameSize)
        let spReset = spL1 &+ UInt32(try #require(fnL1.prologue).frameSize)
        if let off = fnL3.prologue?.lrOffsetFromSP { stackMem[spL3 &+ UInt32(off)] = retInL2 }
        if let off = fnL2.prologue?.lrOffsetFromSP { stackMem[spL2 &+ UInt32(off)] = retInL1 }
        if let off = fnL1.prologue?.lrOffsetFromSP { stackMem[spL1 &+ UInt32(off)] = retInReset }
        if let off = fnReset.prologue?.lrOffsetFromSP { stackMem[spReset &+ UInt32(off)] = 0xFFFF_FFFF }
        let cs3 = DebugCallStackUnwinder.unwind(
            registers: ["PC": fnL3.startAddress &+ UInt32(fnL3.prologue!.prologueBytes), "SP": spL3, "MSP": spL3, "LR": retInL2, "XPSR": 0],
            functionIndex: fnIdx, lines: lines, readWords: wordReader
        )
        #expect(cs3.frames.compactMap(\.functionName) == ["level3_leaf", "level2_mid", "level1_top", "reset"])
        #expect(cs3.frames.dropFirst().allSatisfy { $0.confidence == .verified })

        // 2. 递归调用 (recurse_sum 三层递归 -> reset)
        let recSize = UInt32(try #require(fnRec.prologue).frameSize)
        let recLrOff = UInt32(try #require(fnRec.prologue?.lrOffsetFromSP))
        let spR1: UInt32 = 0x2001_FC00
        let spR2 = spR1 &+ recSize
        let spR3 = spR2 &+ recSize
        let spRReset = spR3 &+ recSize
        stackMem[spR1 &+ recLrOff] = retInRec
        stackMem[spR2 &+ recLrOff] = retInRec
        stackMem[spR3 &+ recLrOff] = retInReset
        if let off = fnReset.prologue?.lrOffsetFromSP { stackMem[spRReset &+ UInt32(off)] = 0xFFFF_FFFF }
        let csRec = DebugCallStackUnwinder.unwind(
            registers: ["PC": fnRec.startAddress &+ UInt32(fnRec.prologue!.prologueBytes), "SP": spR1, "MSP": spR1, "LR": retInRec, "XPSR": 0],
            functionIndex: fnIdx, lines: lines, readWords: wordReader
        )
        #expect(csRec.frames.filter { $0.functionName == "recurse_sum" }.count == 3)
        #expect(csRec.frames.last?.functionName == "reset")

        // 3. 普通中断现场 (irq_worker -> irq0_handler -> [MSP 异常栈帧] -> reset)
        let mspIrqW: UInt32 = 0x2001_FA00
        let mspIrq0 = mspIrqW &+ UInt32(fnIrqW.prologue?.frameSize ?? 0)
        let mspExc = mspIrq0 &+ UInt32(fnIrq0.prologue?.frameSize ?? 0)
        if let off = fnIrqW.prologue?.lrOffsetFromSP { stackMem[mspIrqW &+ UInt32(off)] = retInIrq0 }
        if let off = fnIrq0.prologue?.lrOffsetFromSP { stackMem[mspIrq0 &+ UInt32(off)] = 0xFFFF_FFF9 }
        stackMem[mspExc &+ 20] = 0xFFFF_FFFF
        stackMem[mspExc &+ 24] = fnReset.startAddress &+ UInt32(fnReset.prologue?.prologueBytes ?? 0)
        stackMem[mspExc &+ 28] = 0x0100_0000
        let csIrq = DebugCallStackUnwinder.unwind(
            registers: ["PC": fnIrqW.startAddress &+ UInt32(fnIrqW.prologue?.prologueBytes ?? 0),
                        "SP": mspIrqW, "MSP": mspIrqW, "LR": retInIrq0, "XPSR": 16],
            functionIndex: fnIdx, lines: lines, readWords: wordReader
        )
        #expect(csIrq.activeStack == .msp)
        #expect(csIrq.frames.compactMap(\.functionName) == ["irq_worker", "irq0_handler", "reset"])
        #expect(csIrq.frames.contains { $0.confidence == .exceptionFrame && $0.stackKind == .msp })

        // 4. PSP 任务切换现场 (pendsv_handler on MSP -> EXC_RETURN=0xFFFFFFFD -> PSP task_worker -> task_entry)
        let mspPend: UInt32 = 0x2001_F800
        let pspExc: UInt32 = 0x2000_00E0
        let pspTaskW = pspExc &+ 32
        let pspTaskE = pspTaskW &+ UInt32(fnTaskW.prologue?.frameSize ?? 0)
        if let off = fnPendSV.prologue?.lrOffsetFromSP { stackMem[mspPend &+ UInt32(off)] = 0xFFFF_FFFD }
        stackMem[pspExc &+ 20] = retInTaskE
        stackMem[pspExc &+ 24] = fnTaskW.startAddress &+ UInt32(fnTaskW.prologue?.prologueBytes ?? 0)
        stackMem[pspExc &+ 28] = 0x0100_0000
        if let off = fnTaskW.prologue?.lrOffsetFromSP { stackMem[pspTaskW &+ UInt32(off)] = retInTaskE }
        if let off = fnTaskE.prologue?.lrOffsetFromSP { stackMem[pspTaskE &+ UInt32(off)] = 0xFFFF_FFFF }
        let csPend = DebugCallStackUnwinder.unwind(
            registers: ["PC": fnPendSV.startAddress &+ UInt32(fnPendSV.prologue?.prologueBytes ?? 0),
                        "SP": mspPend, "MSP": mspPend, "PSP": pspExc, "LR": 0xFFFF_FFFD, "CONTROL": 2, "XPSR": 14],
            functionIndex: fnIdx, lines: lines, readWords: wordReader
        )
        #expect(csPend.activeStack == .msp)
        #expect(csPend.frames.compactMap(\.functionName) == ["pendsv_handler", "task_worker", "task_entry"])
        #expect(csPend.frames.contains { $0.confidence == .exceptionFrame && $0.stackKind == .psp })

        // 5. 损坏栈指针立即停止展开（0、未对齐、外设 MMIO）
        for badSP: UInt32 in [0, 0x2001_FFF1, 0x4001_1004] {
            let csBad = DebugCallStackUnwinder.unwind(
                registers: ["PC": fnL3.startAddress, "SP": badSP, "MSP": badSP, "LR": retInL2, "XPSR": 0],
                functionIndex: fnIdx, lines: lines, readWords: wordReader
            )
            if case .corruptedStackPointer(let addr, _) = csBad.stopReason {
                #expect(addr == badSP && csBad.frames.count == 1)
            } else {
                Issue.record("损坏 SP \(hex(badSP)) 应停止展开")
            }
        }

        // 6. 缺元数据推测深度上限 + 候选标注 + 拒绝把数据区和向量表当调用链
        #expect(!fnIdx.isValidReturnSite(0x2000_0101))
        #expect(!fnIdx.isValidReturnSite(0x2000_0201))
        #expect(!fnIdx.isValidReturnSite(0x0800_0005))
        #expect(!fnIdx.isValidReturnSite(0xDEAD_BEEF))
        let noMetaIdx = fnIdx.strippingFunctionMetadata()
        let mockSpecWords: [UInt32] = [0x2000_0101, 0x0800_0005, retInL2, 0xDEAD_BEEF, retInL1, retInRec, retInReset]
        let csSpec = DebugCallStackUnwinder.unwind(
            registers: ["PC": fnNoSrc.startAddress, "SP": 0x2001_FF00, "MSP": 0x2001_FF00, "LR": 0, "XPSR": 0],
            functionIndex: noMetaIdx, lines: nil,
            limits: DebugUnwindLimits(maxFrames: 16, maxSpeculativeDepth: 2, maxStackScanBytes: 64)
        ) { _, count in Array(mockSpecWords.prefix(count)) }
        let candidates = csSpec.frames.filter { $0.confidence == .candidate }
        #expect(candidates.count == 2 && csSpec.speculativeCount == 2)
        if case .speculativeLimitReached(2) = csSpec.stopReason {} else { Issue.record("应触发推测深度上限 2") }

        // 7. 混合宽度无源码区域已验证边界反汇编与源码区双向定位
        let flashReader: (UInt32, Int) throws -> Data = { addr, count in
            var out = Data(capacity: count)
            var p = addr
            while out.count < count {
                let hw = fnIdx.readFlashHalfword(at: p) ?? 0
                out.append(UInt8(hw & 0xFF))
                if out.count < count { out.append(UInt8((hw >> 8) & 0xFF)) }
                p &+= 2
            }
            return out
        }
        let disNoSrc = DebugDisassemblyWindow.build(pc: fnNoSrc.startAddress, functionIndex: fnIdx, lines: lines, readBytes: flashReader)
        #expect(!disNoSrc.hasSourceCoverage)
        #expect(disNoSrc.currentRow?.instruction.address == fnNoSrc.startAddress)
        #expect(disNoSrc.rows.contains { $0.width == 2 })
        #expect(disNoSrc.rows.contains { $0.width == 4 })
        #expect(disNoSrc.rows.allSatisfy { $0.isVerifiedBoundary })

        let disL1 = DebugDisassemblyWindow.build(pc: fnL1.startAddress, functionIndex: fnIdx, lines: lines, readBytes: flashReader)
        let firstSrcRow = try #require(disL1.rows.first { $0.sourceLocation != nil })
        let firstLoc = try #require(firstSrcRow.sourceLocation)
        #expect(disL1.rows(forFileID: firstLoc.fileID, line: firstLoc.line).contains { $0.instruction.address == firstSrcRow.instruction.address })
        #expect(disL1.sourceLocation(forAddress: firstSrcRow.instruction.address) == firstLoc)
    }

    @Test("v0.28.0 寄存器浏览：F407/F103 独立分层索引、多窗口去重只采一次、危险项仅历史镜像与未映射零总线访问")
    func registerCatalogHierarchyDedupAndSideEffectGuards() throws {
        let f407 = RegisterCatalogIndex.f407
        let f103 = RegisterCatalogIndex.f103

        // 1. 现有 Register.all 全部被 F407 目录继承，且 F407 与 F103 使用独立描述
        for legacy in Register.all {
            let desc = try #require(f407.register(at: legacy.address))
            #expect(desc.name == legacy.name && !desc.isHazardousRead)
        }
        #expect(f407.chip == .xyd407 && f103.chip == .mini103)
        #expect(f407.register(named: "GPIOA_MODER")?.address == 0x4002_0000)
        #expect(f103.register(named: "GPIOA_CRL")?.address == 0x4001_0800)
        #expect(f103.register(named: "GPIOA_MODER") == nil)
        #expect(f407.register(named: "AFIO_MAPR") == nil)
        #expect(f103.register(named: "AFIO_MAPR")?.address == 0x4001_0004)
        #expect(f407.register(named: "RCC_CR")?.address == 0x4002_3800)
        #expect(f103.register(named: "RCC_CR")?.address == 0x4002_1000)
        #expect(f407.register(named: "USART1_DR")?.address == 0x4001_1004)
        #expect(f103.register(named: "USART1_DR")?.address == 0x4001_3804)
        #expect(f407.register(named: "ADC1_DR")?.address == 0x4001_204C)
        #expect(f103.register(named: "ADC1_DR")?.address == 0x4001_244C)
        // 同地址 0x40020000 在 F407 是 GPIOA_MODER，在 F103 是 DMA1_ISR
        #expect(f407.register(at: 0x4002_0000)?.name == "GPIOA_MODER")
        #expect(f103.register(at: 0x4002_0000)?.name == "DMA1_ISR")

        // 2. 危险读与只写属性标注准确
        #expect(f407.register(named: "USART1_DR")?.isHazardousRead == true)
        #expect(f407.register(named: "USART1_SR")?.isHazardousRead == true)
        #expect(f407.register(named: "ADC1_DR")?.isHazardousRead == true)
        #expect(f407.register(named: "SDIO_FIFO")?.isHazardousRead == true)
        #expect(f407.register(named: "SysTick_CTRL")?.isHazardousRead == true)
        #expect(f407.register(named: "GPIOC_BSRR")?.access == .writeOnly)
        #expect(f407.register(named: "GPIOC_BSRR")?.isHazardousRead == true)

        // 3. 多窗口去重批量刷新：重复地址只采一次，危险项只走历史镜像，未映射区域不发起总线访问
        let unmappedA: UInt32 = 0x4002_F000
        let unmappedB: UInt32 = 0x5006_0000
        var busReads: [UInt32] = []
        let mirror: [UInt32: UInt32] = [
            0x4001_1004: 0x0041,
            0x4001_204C: 0x0A55,
            0x4001_2C80: 0x1122_3344
        ]
        let requests = [
            RegisterRefreshRequest(windowID: "win-1", addresses: [0x4002_0800, 0x4002_0814, 0x4001_1004, unmappedA]),
            RegisterRefreshRequest(windowID: "win-2", addresses: [0x4002_0800, 0x4001_1008, 0x4001_204C, 0x4001_2C80, unmappedB]),
            RegisterRefreshRequest(windowID: "win-3", addresses: [0x4002_0814, 0x4001_1008, 0x4001_1004, unmappedA])
        ]
        let result = try RegisterRefreshCoordinator.execute(
            requests: requests, catalog: f407, mirror: mirror
        ) { addrs in
            busReads.append(contentsOf: addrs)
            return addrs.map { $0 & 0xFFFF }
        }
        #expect(result.plan.windowCount == 3)
        #expect(busReads == [0x4002_0800, 0x4002_0814, 0x4001_1008])
        #expect(result.busReadCount == 3)
        #expect(result.plan.deduplicatedCount == 5)
        #expect(Set(result.plan.hazardousMirrorAddresses) == Set([0x4001_1004, 0x4001_204C, 0x4001_2C80]))
        #expect(Set(result.plan.unmappedSkippedAddresses) == Set([unmappedA, unmappedB]))
        #expect(result.mirrorValues[0x4001_1004] == 0x0041)
        #expect(result.mirrorValues[0x4001_204C] == 0x0A55)
        #expect(result.mirrorValues[0x4001_2C80] == 0x1122_3344)
        #expect(!busReads.contains(0x4001_1004) && !busReads.contains(0x4001_204C) && !busReads.contains(0x4001_2C80))
        #expect(!busReads.contains(unmappedA) && !busReads.contains(unmappedB))

        // 4. F103 目录下 F407 专有未映射地址不发起总线访问
        var f103BusReads: [UInt32] = []
        let f103Result = try RegisterRefreshCoordinator.execute(
            requests: [
                RegisterRefreshRequest(windowID: "f103-1", addresses: [0x4001_0800, 0x4001_3804, 0x4002_3830, 0x4001_3C00]),
                RegisterRefreshRequest(windowID: "f103-2", addresses: [0x4001_0800])
            ],
            catalog: f103,
            mirror: [0x4001_3804: 0x005A]
        ) { addrs in
            f103BusReads.append(contentsOf: addrs)
            return addrs.map { $0 & 0xFFFF }
        }
        #expect(f103BusReads == [0x4001_0800])
        #expect(f103Result.plan.deduplicatedCount == 1)
        #expect(f103Result.plan.hazardousMirrorAddresses == [0x4001_3804])
        #expect(Set(f103Result.plan.unmappedSkippedAddresses) == Set([0x4002_3830, 0x4001_3C00]))
        #expect(f103Result.mirrorValues[0x4001_3804] == 0x005A)
    }

    @Test("v0.28.1 中文位域说明：零值/最大合法值/保留编码、跨位提取、只写与写一清零、时钟树联动与未核实守卫")
    func registerBitfieldsChineseDescriptionsAndClockLinkage() throws {
        let f407 = RegisterCatalogIndex.f407
        let f103 = RegisterCatalogIndex.f103
        let clk407 = RegisterBitfieldCatalog.defaultClockTree(for: .xyd407)
        let clk103 = RegisterBitfieldCatalog.defaultClockTree(for: .mini103)

        // 1. 零值、最大合法值与保留编码（同时验证始终保留原始十六进制值）
        let pllDesc = try #require(f407.register(named: "RCC_PLLCFGR"))
        let pllZero = RegisterBitfieldCatalog.decode(descriptor: pllDesc, value: 0x0000_0000, clockTree: clk407)
        let pllMaxLegal = RegisterBitfieldCatalog.decode(descriptor: pllDesc, value: (15 << 24) | (1 << 22) | (3 << 16) | (432 << 6) | 63, clockTree: clk407)
        let pllReserved = RegisterBitfieldCatalog.decode(descriptor: pllDesc, value: (1 << 24) | (500 << 6) | 1, clockTree: clk407)
        #expect(pllZero.rawHex == "0x00000000")
        #expect(pllZero.field(named: "PLLM")?.isReserved == true)
        #expect(pllZero.field(named: "PLLN")?.isReserved == true)
        #expect(pllZero.field(named: "PLLQ")?.isReserved == true)
        #expect(pllMaxLegal.field(named: "PLLM")?.state == .valid)
        #expect(pllMaxLegal.field(named: "PLLN")?.state == .valid)
        #expect(pllMaxLegal.field(named: "PLLQ")?.state == .valid)
        #expect(pllReserved.field(named: "PLLM")?.isReserved == true)
        #expect(pllReserved.field(named: "PLLN")?.isReserved == true)
        #expect(pllReserved.field(named: "PLLQ")?.isReserved == true)

        let cfgrDesc = try #require(f407.register(named: "RCC_CFGR"))
        #expect(RegisterBitfieldCatalog.decode(descriptor: cfgrDesc, value: 0x0, clockTree: clk407).field(named: "SW")?.state == .valid)
        #expect(RegisterBitfieldCatalog.decode(descriptor: cfgrDesc, value: 0x2, clockTree: clk407).field(named: "SW")?.state == .valid)
        #expect(RegisterBitfieldCatalog.decode(descriptor: cfgrDesc, value: 0x3, clockTree: clk407).field(named: "SW")?.isReserved == true)

        let tim1Cr1 = try #require(f407.register(named: "TIM1_CR1"))
        #expect(RegisterBitfieldCatalog.decode(descriptor: tim1Cr1, value: 0x0300, clockTree: clk407).field(named: "CKD")?.isReserved == true)

        let dma2S0Cr = try #require(f407.register(named: "DMA2_S0CR"))
        let dmaRes = RegisterBitfieldCatalog.decode(descriptor: dma2S0Cr, value: (3 << 13) | (3 << 6), clockTree: clk407)
        #expect(dmaRes.field(named: "MSIZE")?.isReserved == true && dmaRes.field(named: "DIR")?.isReserved == true)

        let sqr1 = try #require(f407.register(named: "ADC1_SQR1"))
        #expect(RegisterBitfieldCatalog.decode(descriptor: sqr1, value: 0, clockTree: clk407).field(named: "SQ13")?.state == .valid)
        #expect(RegisterBitfieldCatalog.decode(descriptor: sqr1, value: 18, clockTree: clk407).field(named: "SQ13")?.state == .valid)
        #expect(RegisterBitfieldCatalog.decode(descriptor: sqr1, value: 19, clockTree: clk407).field(named: "SQ13")?.isReserved == true)

        // 2. 跨字节/跨半字节位段精准提取
        let brr = try #require(f407.register(named: "USART1_BRR"))
        let brrRep = RegisterBitfieldCatalog.decode(descriptor: brr, value: (0x2D9 << 4) | 0xA, clockTree: clk407)
        #expect(brrRep.rawHex == "0x2D9A")
        #expect(brrRep.field(named: "DIV_Mantissa")?.rawValue == 0x2D9)
        #expect(brrRep.field(named: "DIV_Fraction")?.rawValue == 0xA)
        let sqr3 = try #require(f407.register(named: "ADC1_SQR3"))
        let sqr3Rep = RegisterBitfieldCatalog.decode(descriptor: sqr3, value: 10 | (11 << 5) | (18 << 10) | (5 << 15), clockTree: clk407)
        #expect(sqr3Rep.field(named: "SQ1")?.rawValue == 10 && sqr3Rep.field(named: "SQ2")?.rawValue == 11)
        #expect(sqr3Rep.field(named: "SQ3")?.rawValue == 18 && sqr3Rep.field(named: "SQ4")?.rawValue == 5)

        // 3. 只写 (w) 与写一清零 (rc_w1) 访问规则与说明
        let bsrrRep = RegisterBitfieldCatalog.decode(descriptor: try #require(f407.register(named: "GPIOC_BSRR")), value: 0x0010_0000, clockTree: clk407)
        let lifcrRep = RegisterBitfieldCatalog.decode(descriptor: try #require(f407.register(named: "DMA2_LIFCR")), value: 0x0000_0030, clockTree: clk407)
        let extiRep = RegisterBitfieldCatalog.decode(descriptor: try #require(f407.register(named: "EXTI_PR")), value: 0x0000_0005, clockTree: clk407)
        let canRep = RegisterBitfieldCatalog.decode(descriptor: try #require(f407.register(named: "CAN1_MSR")), value: 0x0000_0004, clockTree: clk407)
        #expect(bsrrRep.field(named: "BR")?.descriptor.access == .w && bsrrRep.field(named: "BS")?.descriptor.access == .w)
        #expect(lifcrRep.field(named: "CTCIF0")?.descriptor.access == .w)
        #expect(extiRep.field(named: "PR0")?.descriptor.access == .rc_w1 && canRep.field(named: "ERRI")?.descriptor.access == .rc_w1)
        #expect(BitfieldAccessRule.w.ruleNote.contains("只写"))
        #expect(BitfieldAccessRule.rc_w1.ruleNote.contains("写一清零"))

        // 4. USART 波特率、TIM 分频、ADC 序列、DMA 请求映射与当前时钟树联动
        let uartLink = RegisterBitfieldCatalog.decode(
            descriptor: brr,
            value: 0x02D9,
            allValues: [try #require(f407.register(named: "USART1_CR1")).address: 0x200C],
            clockTree: clk407
        )
        #expect(uartLink.linkage?.category == "USART 波特率")
        #expect(uartLink.linkage?.summary.contains("115226") == true)

        let timLink = RegisterBitfieldCatalog.decode(
            descriptor: try #require(f407.register(named: "TIM2_PSC")),
            value: 83,
            allValues: [try #require(f407.register(named: "TIM2_ARR")).address: 999],
            clockTree: clk407
        )
        #expect(timLink.linkage?.category == "TIM 分频与周期")
        #expect(timLink.linkage?.summary.contains("1000.00 µs") == true)

        let adcLink = RegisterBitfieldCatalog.decode(
            descriptor: sqr3,
            value: 10 | (11 << 5),
            allValues: [
                sqr1.address: 1 << 20,
                try #require(f407.register(named: "ADC_COMMON_CCR")).address: 1 << 16
            ],
            clockTree: clk407
        )
        #expect(adcLink.linkage?.category == "ADC 转换序列")
        #expect(adcLink.linkage?.summary.contains("21.00 MHz") == true)
        #expect(adcLink.linkage?.summary.contains("IN10 → IN11") == true)

        let dmaLink = RegisterBitfieldCatalog.decode(
            descriptor: try #require(f407.register(named: "DMA2_S7CR")),
            value: (4 << 25) | (1 << 6) | 1,
            clockTree: clk407
        )
        #expect(dmaLink.linkage?.category == "DMA 请求映射")
        #expect(dmaLink.linkage?.summary.contains("USART1_TX") == true)

        // 5. 未核实寄存器与未核实非零位段仅展示原始十六进制值与「未核实」标记，严禁猜测
        let unvReg = RegisterBitfieldCatalog.decode(descriptor: try #require(f407.register(named: "SDIO_STA")), value: 0x0010_0040, clockTree: clk407)
        #expect(!unvReg.isFullyVerified && unvReg.fields.isEmpty && unvReg.rawHex == "0x00100040")
        #expect(unvReg.unverifiedRegions.count == 1 && unvReg.unverifiedRegions[0].isUnverified)
        #expect(unvReg.unverifiedRegions[0].decodedText.contains("未核实") && unvReg.unverifiedRegions[0].decodedText.contains("0x00100040"))

        let unvBits = RegisterBitfieldCatalog.decode(descriptor: try #require(f407.register(named: "RCC_CR")), value: 0x8000_0083, clockTree: clk407)
        #expect(!unvBits.isFullyVerified && unvBits.unverifiedRegions.count == 1 && unvBits.unverifiedRegions[0].rawValue == 0x8000_0000)

        // 6. F407 与 F103 芯片适用范围与手册依据独立
        let f407Cr1 = RegisterBitfieldCatalog.decode(descriptor: try #require(f407.register(named: "USART1_CR1")), value: 0xA00C, clockTree: clk407)
        let f103Cr1 = RegisterBitfieldCatalog.decode(descriptor: try #require(f103.register(named: "USART1_CR1")), value: 0x200C, clockTree: clk103)
        let f103Crl = RegisterBitfieldCatalog.decode(descriptor: try #require(f103.register(named: "GPIOA_CRL")), value: 0x4444_4443, clockTree: clk103)
        #expect(f407Cr1.field(named: "OVER8")?.rawValue == 1 && f103Cr1.field(named: "OVER8") == nil)
        #expect(f103Crl.reference?.contains("RM0008") == true && f103Crl.field(named: "MODE0")?.rawValue == 3)
    }

    @Test("v0.28.2 变化高亮与历史：快照漏变标注 vs 总线追踪双事件、重复刷新幂等、复位新段无跨轮差分、按位筛选与 CSV/JSON 导出")
    func registerHistoryHighlightingBusTraceResetSegmentsAndExport() throws {
        let f407 = RegisterCatalogIndex.f407
        let odr: UInt32 = 0x4002_0814 // GPIOC_ODR

        // 1. 同一位在两次刷新中间置位再清零：快照模式标明可能漏变，总线追踪模式保留两条事件
        var snapHist = RegisterHistory(sessionID: "test-snap")
        snapHist.record([odr: 0x0000_00F0], virtualTimeUS: 1_000)
        snapHist.record([odr: 0x0000_00F0], virtualTimeUS: 2_000) // 期间 bit 8 置位再清零，快照看不到
        snapHist.record([odr: 0x0000_00E0], virtualTimeUS: 3_000) // bit 4 清零可见
        let snapList = snapHist.filteredChanges(for: odr)
        #expect(snapHist.hasSnapshotCaveat(for: odr))
        #expect(snapList.count == 1)
        #expect(snapList[0].source == .snapshotDiff && snapList[0].mayMissTransient)
        #expect(snapList[0].mask == 0x0000_0010 && snapHist.lastChangedMask[odr] == 0x0000_0010)

        var busHist = RegisterHistory(sessionID: "test-bus")
        busHist.record([odr: 0x0000_00F0], virtualTimeUS: 1_000)
        busHist.recordBusWrites([
            RegisterBusWriteEvent(address: odr, before: 0x0000_00F0, after: 0x0000_01F0, virtualTimeUS: 1_200, note: "bit8 置位"),
            RegisterBusWriteEvent(address: odr, before: 0x0000_01F0, after: 0x0000_00F0, virtualTimeUS: 1_600, note: "bit8 清零")
        ])
        // 后续重复刷新不增加变化条目
        busHist.record([odr: 0x0000_00F0], virtualTimeUS: 2_000)
        busHist.record([odr: 0x0000_00F0], virtualTimeUS: 2_500)
        let busList = busHist.filteredChanges(for: odr)
        #expect(busList.count == 2)
        #expect(busList.allSatisfy { $0.source == .busTrace && !$0.mayMissTransient })
        #expect(busList[0].clearedBits == [8] && busList[1].setBits == [8])
        #expect(!busHist.changed.contains(odr) && busHist.lastChangedMask[odr] == nil)

        // 2. 复位时开启新段，复位后首次采样仅建基线，不与上一轮做无意义差分
        busHist.beginResetSegment(virtualTimeUS: 3_000, reason: "芯片复位")
        busHist.record([odr: 0x0000_0000], virtualTimeUS: 3_010)
        #expect(busHist.currentSegmentIndex == 1 && busHist.segments.count == 2)
        #expect(busHist.filteredChanges(for: odr, filter: RegisterHistoryFilter(segmentIndex: 1)).isEmpty)
        #expect(busHist.filteredChanges(for: odr).count == 2)
        busHist.record([odr: 0x0000_0040], virtualTimeUS: 3_500) // 段 1 真实变化 bit 6
        let seg1 = busHist.filteredChanges(for: odr, filter: RegisterHistoryFilter(segmentIndex: 1))
        #expect(seg1.count == 1 && seg1[0].before == 0x0000_0000 && seg1[0].after == 0x0000_0040 && seg1[0].changedBits == [6])

        // 3. 按位筛选与按来源筛选
        #expect(busHist.filteredChanges(for: odr, filter: RegisterHistoryFilter(bitIndex: 8)).count == 2)
        #expect(busHist.filteredChanges(for: odr, filter: RegisterHistoryFilter(bitIndex: 6)).count == 1)
        #expect(busHist.filteredChanges(for: odr, filter: RegisterHistoryFilter(source: .busTrace)).count == 2)
        #expect(busHist.filteredChanges(for: odr, filter: RegisterHistoryFilter(source: .snapshotDiff)).count == 1)

        // 4. CSV 与 JSON 导出往返校验
        let csv = busHist.exportCSV(catalog: f407, filter: RegisterHistoryFilter(address: odr))
        #expect(csv.split(separator: "\n").count == 4) // 1 header + 3 entries
        #expect(csv.contains("GPIOC_ODR") && csv.contains("bus_trace,false") && csv.contains("snapshot_diff,true"))
        let jsonData = try busHist.exportJSON(catalog: f407, filter: RegisterHistoryFilter(address: odr))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload = try decoder.decode(RegisterHistoryExportPayload.self, from: jsonData)
        #expect(payload.sessionID == "test-bus" && payload.currentSegmentIndex == 1 && payload.entries.count == 3)
        #expect(payload.snapshotModeCaveat.contains("可能漏变"))
    }

    @Test("v0.28.3 DMA 数据流：区段聚合、展开采样、HT/TC 缓冲区定位、外设线路状态分离与错误通道零搬运")
    func dmaFlowSegmentAggregationBufferLocatorAndErrorGuard() throws {
        let dma2S7 = try #require(DMAStream(2, 7))
        let dma2S0 = try #require(DMAStream(2, 0))
        let dma2S5 = try #require(DMAStream(2, 5))
        let dma1S6 = try #require(DMAStream(1, 6))

        // 1. UART TX：DMA TC 与外设线路发送完成 (LINE_TC) 分开记录
        let dma2Snap = try DMAControllerSnapshot.parse("DMAINV_2|" + (0..<8).map { i in
            switch i {
            case 0: return "0,observe_native,ADC1,0,2,0,circular,1,16,16,0,1,4001204C,20000100,00000000,16,8,30,2,1,0,0,0,none"
            case 7: return "7,managed_tx,USART1_TX,4,1,1,normal,0,8,8,0,1,40011004,20000200,00000000,12,0,30,1,1,0,0,0,none"
            default: return "\(i),idle,CH0,0,0,0,normal,0,8,8,0,0,00000000,00000000,00000000,0,0,00,0,0,0,0,0,none"
            }
        }.joined(separator: ";"))
        let dma1Snap = try DMAControllerSnapshot.parse("DMAINV_1|" + (0..<8).map { i in
            i == 6
                ? "6,managed_tx,USART2_TX(CH7!),7,0,1,normal,0,8,8,0,1,40004404,20000300,00000000,8,8,08,0,0,1,0,0,invalid_channel"
                : "\(i),idle,CH0,0,0,0,normal,0,8,8,0,0,00000000,00000000,00000000,0,0,00,0,0,0,0,0,none"
        }.joined(separator: ";"))
        let txRec = try #require(dma2Snap.stream(7))
        let adcRec = try #require(dma2Snap.stream(0))
        let badRec = try #require(dma1Snap.stream(6))
        let txEvents = [
            DMAFlowEvent(id: 0, time: 1_000, stream: dma2S7, mode: "TX", action: "ARM", remaining: 12, bank: 0, source: 0x2000_0200, target: 0x4001_1004),
            DMAFlowEvent(id: 1, time: 2_000, stream: dma2S7, mode: "TX", action: "HT", remaining: 6, bank: 0, source: 0x2000_0206, target: 0x4001_1004),
            DMAFlowEvent(id: 2, time: 3_000, stream: dma2S7, mode: "TX", action: "TC", remaining: 0, bank: 0, source: 0x2000_020C, target: 0x4001_1004),
            DMAFlowEvent(id: 3, time: 3_100, stream: dma2S7, mode: "IRQ", action: "ENTER", remaining: 0, bank: 0, source: 0, target: 0),
            DMAFlowEvent(id: 4, time: 3_300, stream: dma2S7, mode: "IRQ", action: "EXIT", remaining: 0, bank: 0, source: 0, target: 0)
        ]
        let jNoLine = try BusDMAJournalSnapshot.parse("BUSDMA_2|1,USART1,7,TX_TC,12,0,33,dma_tx_done")
        let jLineTC = try BusDMAJournalSnapshot.parse("BUSDMA_2|1,USART1,7,TX_TC,12,0,33,dma_tx_done;2,USART1,7,LINE_TC,12,0,33,uart_line_tc")

        let midSnap = DMAFlowAggregator.build(flow: DMAFlow(recording: true, dropped: 0, events: txEvents), streams: [txRec], journals: [jNoLine])
        let doneSnap = DMAFlowAggregator.build(flow: DMAFlow(recording: true, dropped: 0, events: txEvents), streams: [txRec], journals: [jLineTC])
        let midTx = try #require(midSnap.segment(controller: 2, stream: 7))
        let doneTx = try #require(doneSnap.segment(controller: 2, stream: 7))
        #expect(midTx.kind == .uartTX && midTx.requestSource == "USART1_TX")
        #expect(midTx.readAddress == 0x2000_0200 && midTx.writeAddress == 0x4001_1004)
        #expect(midTx.initialNDTR == 12 && midTx.finalNDTR == 0 && midTx.irqEnterCount == 1 && midTx.irqExitCount == 1)
        #expect(midTx.tcReached && !midTx.peripheralLineCompleted)
        #expect(doneTx.tcReached && doneTx.peripheralLineCompleted)

        // 2. ADC 环形 RX：大块传输按区段聚合与展开采样片段，点击 HT/TC 定位到正确半区缓冲
        let adcRows = (0..<20).map { i in
            "\(i + 1),\(i % 2 == 0 ? 10 : 11),\(400 + i * 25),\(i % 16),\((i % 16) < 8 ? 0 : 1),\(i / 16)"
        }.joined(separator: ";")
        let adcSnap = try ADCCircularSnapshot.parse("ADCCIRC_0 12 1 1 1 1 0 0 16 8 32 2 1 1 0 0 0 0 0|10,11|3,4|\(adcRows)")
        let adcCorr = DMAFlowAggregator.build(flow: DMAFlow(), streams: [adcRec], adcCircular: adcSnap, samplePreviewLimit: 6)
        let adcSeg = try #require(adcCorr.segment(controller: 2, stream: 0))
        #expect(adcSeg.stream == dma2S0 && adcSeg.kind == .adcCircularRX && adcSeg.transferredUnits == 32)
        #expect(adcSeg.sampleSlices.count == 6 && adcSeg.truncatedSampleCount == 14)
        let htRegion = try #require(adcCorr.bufferLocation(forSegmentID: adcSeg.id, moment: .halfTransfer))
        let tcRegion = try #require(adcCorr.bufferLocation(forSegmentID: adcSeg.id, moment: .transferComplete))
        #expect(htRegion.halfIndex == 0 && htRegion.startAddress == 0x2000_0100 && htRegion.inclusiveEndAddress == 0x2000_010F && htRegion.byteLength == 16)
        #expect(tcRegion.halfIndex == 1 && tcRegion.startAddress == 0x2000_0110 && tcRegion.inclusiveEndAddress == 0x2000_011F && tcRegion.byteLength == 16)

        // 3. 错误通道配置：严格 0 搬运、无虚构读写地址、无 HT/TC 缓冲区与无采样片段
        let badEvents = [
            DMAFlowEvent(id: 0, time: 500, stream: dma1S6, mode: "TX", action: "ERROR", remaining: 8, bank: 0, source: 0x2000_0300, target: 0x4000_4404)
        ]
        let badCorr = DMAFlowAggregator.build(flow: DMAFlow(recording: true, dropped: 0, events: badEvents), streams: [badRec])
        let badSeg = try #require(badCorr.segment(controller: 1, stream: 6))
        #expect(badCorr.rejectedStreamCount == 1 && badCorr.activeStreamCount == 0 && badCorr.totalTransferredUnits == 0)
        #expect(badSeg.isErrorRejected && badSeg.kind == .invalidChannel && badSeg.transferredUnits == 0)
        #expect(badSeg.readAddress == 0 && badSeg.writeAddress == 0 && !badSeg.htReached && !badSeg.tcReached)
        #expect(badSeg.htBuffer == nil && badSeg.tcBuffer == nil && badSeg.sampleSlices.isEmpty)
        #expect(badCorr.bufferLocation(forSegmentID: badSeg.id, moment: .halfTransfer) == nil)
        #expect(badCorr.bufferLocation(forSegmentID: badSeg.id, moment: .transferComplete) == nil)

        // 4. UART RX 线路空闲 (IDLE) 与 CSV 导出
        let rxEvents = [
            DMAFlowEvent(id: 0, time: 1_000, stream: dma2S5, mode: "RX", action: "REQUEST", remaining: 60, bank: 0, source: 0x4001_1004, target: 0x2000_0400),
            DMAFlowEvent(id: 1, time: 2_000, stream: dma2S5, mode: "RX", action: "IDLE", remaining: 57, bank: 0, source: 0x4001_1004, target: 0x2000_0400)
        ]
        let rxCorr = DMAFlowAggregator.build(flow: DMAFlow(recording: true, dropped: 3, events: rxEvents + badEvents), streams: [badRec])
        let rxSeg = try #require(rxCorr.segment(controller: 2, stream: 5))
        #expect(rxSeg.kind == .uartRX && !rxSeg.tcReached && rxSeg.peripheralLineIdle && rxCorr.hasDroppedEvents)
        let csv = rxCorr.exportCSV()
        #expect(csv.contains("dma_tc_reached,peripheral_line_complete,peripheral_line_idle") && csv.contains("invalid_channel"))
    }

    @Test("v0.29.0 HardFault 现场分析：原始故障与升级区分、栈与浮点帧布局、地址有效守卫、损坏栈帧拦截、源码映射与固件记录交叉核对")
    func hardFaultCrashAnalysisAndFirmwareCrossCheck() throws {
        let fw = try Firmware(url: source.appendingPathComponent("Firmware/debug-hardfault-demo.elf"))
        #expect(fw.stackPointer == 0x2002_0000 && fw.vectorAddress == 0x0800_0000 && (fw.resetVector & 1) == 1)

        let fnIdx = DebugFunctionIndex(firmware: fw)
        let lines = SourceLines(firmware: fw)
        let fnUndef = try #require(fnIdx.functions.first { $0.name == "trigger_undef_instr" })
        let fnAccess = try #require(fnIdx.functions.first { $0.name == "trigger_access_fault" })
        let fnDisp = try #require(fnIdx.functions.first { $0.name == "dispatch_fault_scenario" })
        let retLR = (fnDisp.startAddress &+ 8) | 1

        // 1. 未定义指令升级 HardFault + 22 字固件记录交叉核对 + Markdown/JSON 导出
        let undefFrame: [UInt32] = [0x11, 0x22, 0x33, 0x44, 0x55, retLR, fnUndef.startAddress &+ 2, 0x0100_0000]
        let undefSCB = HardFaultSCBRegisters(icsr: 3, shcsr: 0, cfsr: 1 << 16, hfsr: 1 << 30, bfar: 0xDEAD_BEEF)
        let fwRec = try HardFaultFirmwareRecord.parse(words: [
            HardFaultFirmwareRecord.magicValue, 1, 0xFFFF_FFF9, 0x2001_FE00, 0x2001_FE00, 0,
            undefSCB.cfsr, undefSCB.hfsr, 0, undefSCB.bfar, 0, 3, 1,
            undefFrame[0], undefFrame[1], undefFrame[2], undefFrame[3],
            undefFrame[4], undefFrame[5], undefFrame[6], undefFrame[7], 1
        ])
        let undefRep = HardFaultAnalyzer.analyze(
            registers: ["PC": 0x0800_0200, "SP": 0x2001_FE00, "MSP": 0x2001_FE00, "LR": 0xFFFF_FFF9],
            scb: undefSCB, functionIndex: fnIdx, lines: lines, firmwareRecord: fwRec, pauseSequence: 1
        ) { _, _ in undefFrame }
        #expect(undefRep.escalation.isEscalated)
        #expect(undefRep.selectedStack == DebugStackKind.msp.rawValue && undefRep.frameLayout == .basic32)
        #expect(undefRep.frameValidity.isValid && undefRep.confirmedFaultAddress == nil)
        #expect(undefRep.faultPCMapping?.functionName == "trigger_undef_instr")
        #expect(undefRep.faultPCMapping?.sourceFile?.hasSuffix("debug-hardfault-demo.c") == true)
        #expect(undefRep.callerLRMapping?.functionName == "dispatch_fault_scenario")
        #expect(undefRep.reasons.contains { $0.id == "ufsr.undefinstr" })
        #expect(undefRep.reasons.contains { $0.id == "hfsr.forced" })
        #expect(undefRep.crossCheck?.isConsistent == true)
        let roundTrip = try JSONDecoder().decode(HardFaultReport.self, from: try undefRep.exportJSON())
        #expect(roundTrip == undefRep && undefRep.exportMarkdown().contains("HardFault 现场分析报告"))

        // 2. 精确 BusFault (BFARVALID=1) 报告确定地址；非精确 (IMPRECISERR=1) 严禁报告确定地址
        let preciseRep = HardFaultAnalyzer.analyze(
            registers: ["PC": 0x0800_0200, "SP": 0x2001_FE00, "MSP": 0x2001_FE00, "LR": 0xFFFF_FFF9],
            scb: HardFaultSCBRegisters(icsr: 3, cfsr: (1 << 9) | (1 << 15), hfsr: 1 << 30, bfar: 0xE00F_FFFC),
            functionIndex: fnIdx, lines: lines, pauseSequence: 2
        ) { _, _ in [0, 0, 0, 0, 0, retLR, fnAccess.startAddress &+ 4, 0x0100_0000] }
        #expect(preciseRep.confirmedFaultAddress == 0xE00F_FFFC && preciseRep.bfarStatus == .valid(0xE00F_FFFC))
        #expect(preciseRep.mmfarStatus.confirmedAddress == nil && preciseRep.faultPCMapping?.functionName == "trigger_access_fault")

        let impreciseRep = HardFaultAnalyzer.analyze(
            registers: ["PC": 0x0800_0200, "SP": 0x2001_FE00, "MSP": 0x2001_FE00, "LR": 0xFFFF_FFF9],
            scb: HardFaultSCBRegisters(icsr: 3, cfsr: 1 << 10, hfsr: 1 << 30, bfar: 0xE00F_FFFC),
            functionIndex: fnIdx, lines: lines, pauseSequence: 3
        ) { _, _ in undefFrame }
        #expect(impreciseRep.confirmedFaultAddress == nil && impreciseRep.bfarStatus.confirmedAddress == nil)

        // 3. 损坏栈帧（STKERR / 越界 PSP / 未对齐 SP）绝不伪造源码定位与故障地址
        let stkerrRep = HardFaultAnalyzer.analyze(
            registers: ["PC": 0x0800_0200, "SP": 0x2001_FFC0, "MSP": 0x2001_FFC0, "PSP": 0x2002_0004, "LR": 0xFFFF_FFFD],
            scb: HardFaultSCBRegisters(icsr: 3, cfsr: 1 << 12, hfsr: 1 << 30, bfar: 0x2002_0004),
            functionIndex: fnIdx, lines: lines, pauseSequence: 4
        ) { _, _ in [] }
        #expect(!stkerrRep.frameValidity.isValid && stkerrRep.stackedFrame == nil && stkerrRep.faultPCMapping == nil && stkerrRep.confirmedFaultAddress == nil)
        #expect(stkerrRep.selectedStack == DebugStackKind.psp.rawValue && stkerrRep.reasons.contains { $0.id == "stack.corrupted" })

        // 4. PSP 浮点扩展栈帧 (EXC_RETURN=0xFFFFFFED, xPSR bit 9=+4B) 与未升级独立 UsageFault
        let fpuRep = HardFaultAnalyzer.analyze(
            registers: ["PC": 0x0800_0200, "SP": 0x2001_FF00, "MSP": 0x2001_FF00, "PSP": 0x2000_0100, "LR": 0xFFFF_FFED],
            scb: HardFaultSCBRegisters(icsr: 6, shcsr: 1 << 18, cfsr: 1 << 19, hfsr: 0),
            functionIndex: fnIdx, lines: lines, pauseSequence: 5
        ) { _, _ in [0, 0, 0, 0, 0, retLR, fnUndef.startAddress &+ 2, 0x0100_0200] }
        #expect(fpuRep.selectedStack == DebugStackKind.psp.rawValue && fpuRep.frameLayout == .extendedFPU104)
        #expect(fpuRep.stackedFrame?.hasAlignmentPadding == true && fpuRep.stackedFrame?.totalFrameBytes == 108)
        #expect(!fpuRep.escalation.isEscalated)
        if case .directConfigurableFault(.usageFault, _) = fpuRep.escalation {} else {
            Issue.record("预期独立未升级 UsageFault")
        }

        // 5. 平台不产生异常 (CFSR=HFSR=0) 时严禁报告确定故障地址（即使 MMFAR/BFAR 残留非零）
        let silentRep = HardFaultAnalyzer.analyze(
            registers: ["PC": fnAccess.startAddress, "SP": 0x2001_FF80, "MSP": 0x2001_FF80, "LR": retLR],
            scb: HardFaultSCBRegisters(icsr: 0, cfsr: 0, hfsr: 0, mmfar: 0xDEAD_BEEF, bfar: 0xCAFE_BABE),
            functionIndex: fnIdx, lines: lines, pauseSequence: 6
        ) { _, _ in undefFrame }
        #expect(silentRep.confirmedFaultAddress == nil)
        if case .unobservedOrPlatformUnsupported = silentRep.escalation,
           case .unsupportedByPlatform = silentRep.bfarStatus,
           case .unsupportedByPlatform = silentRep.mmfarStatus {} else {
            Issue.record("平台未产生异常时必须标为 unsupportedByPlatform")
        }
    }

    @Test("v0.29.1 内存越界与栈溢出：内存地图、最后一个合法字节、跨边界写、DMA 越界、任务栈接近上限与未知堆对象边界守卫")
    func memoryGuardBoundsAndStackOverflow() throws {
        let elfURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Firmware/debug-memguard-demo.elf")
        let fw = try Firmware(url: elfURL)

        let userRx = UserMemoryRegionSpec(
            name: "user_dma_rx",
            base: 0x2000_0400,
            byteLength: 32,
            writable: true,
            isReservedSentinelZone: false
        )
        let taskStack = TaskStackDescriptor(
            name: "sensor_task",
            base: 0x2000_0040,
            initialTop: 0x2000_0140,
            capacityBytes: 256,
            currentSP: 0x2000_0060,
            scannedFreeBytes: 32,
            warningRemainingPercent: 20,
            guardSentinelBase: 0x2000_0030,
            guardSentinelWords: 4
        )
        let map = MemoryMapBuilder.build(firmware: fw, taskStacks: [taskStack], userRegions: [userRx])
        #expect(map.region(named: "g_guarded_buf")?.byteLength == 16)
        #expect(map.region(named: "user_dma_rx")?.byteLength == 32)
        #expect(map.regions.contains(where: { $0.source == .elfSection }))
        #expect(map.regions.contains(where: { $0.kind == .mainStack }))
        #expect(map.regions.contains(where: { $0.kind == .taskStack && $0.name == "sensor_task" }))

        // 1. 最后一个合法字节写入不误报
        let lastLegal = MemoryGuardAnalyzer.evaluateWrite(
            MemoryWriteEvent(address: 0x2000_001F, byteLength: 1, source: .cpu, virtualTimeUS: 100, expectedRegionName: "g_guarded_buf"),
            in: map
        )
        #expect(lastLegal.verdict == .legalLastByte)
        #expect(!lastLegal.verdict.isViolation)
        #expect(lastLegal.canDetermineBounds)

        // 2. CPU 跨边界写：报告越界首地址、来源与首次可见时刻
        let cross = MemoryGuardAnalyzer.evaluateWrite(
            MemoryWriteEvent(address: 0x2000_001E, byteLength: 4, source: .cpu, virtualTimeUS: 250, expectedRegionName: "g_guarded_buf"),
            in: map
        )
        #expect(cross.verdict == .crossBoundaryWrite)
        #expect(cross.firstOverflowAddress == 0x2000_0020)
        #expect(cross.overflowBytes == 2)
        #expect(cross.event.source == .cpu)
        #expect(cross.firstSeenVirtualTimeUS == 250)

        // 3. DMA 越界写与调试器写入来源区分
        let dmaOOB = MemoryGuardAnalyzer.evaluateWrite(
            MemoryWriteEvent(address: 0x2000_041C, byteLength: 8, source: .dma(controller: 2, stream: 0), virtualTimeUS: 400, expectedRegionName: "user_dma_rx"),
            in: map
        )
        let dbgWrite = MemoryGuardAnalyzer.evaluateWrite(
            MemoryWriteEvent(address: 0x2000_0400, byteLength: 4, source: .debugger, virtualTimeUS: 410, expectedRegionName: "user_dma_rx"),
            in: map
        )
        #expect(dmaOOB.verdict == .dmaOutOfBounds)
        #expect(dmaOOB.firstOverflowAddress == 0x2000_0420)
        #expect(dmaOOB.overflowBytes == 4)
        #expect(dmaOOB.event.source == .dma(controller: 2, stream: 0))
        #expect(dbgWrite.verdict == .withinBounds)
        #expect(dbgWrite.event.source == .debugger)

        // 4. 未知堆对象边界必须显示「无法判断」
        let heapObs = MemoryGuardAnalyzer.evaluateWrite(
            MemoryWriteEvent(address: 0x2000_0160, byteLength: 8, source: .cpu, virtualTimeUS: 500),
            in: map
        )
        #expect(heapObs.verdict == .unknownHeapBoundary)
        #expect(!heapObs.canDetermineBounds)
        #expect(!heapObs.verdict.isViolation)
        #expect(heapObs.explanation.contains("无法判断"))

        // 5. 观察模式不修改用户内存、非预留区拒绝部署哨兵、任务栈接近上限与溢出检测
        let report = MemoryGuardAnalyzer.analyze(
            memoryMap: map,
            observationMode: .observeOnly,
            virtualTimeUS: 600,
            writeEvents: [lastLegal.event, cross.event, dmaOOB.event, dbgWrite.event, heapObs.event],
            sentinelZones: [
                MemorySentinelZone(name: "g_guarded_buf", base: 0x2000_0010, wordCount: 4, expectedPattern: 0xA5A5_5A5A, isReservedSentinelZone: false),
                MemorySentinelZone(name: "g_task_stack_guard", base: 0x2000_0030, wordCount: 4, expectedPattern: 0xCAFE_BABE, isReservedSentinelZone: true)
            ],
            taskStacks: [taskStack],
            readWord: { _ in 0xCAFE_BABE }
        )
        #expect(!report.mutatesUserMemory)
        #expect(report.sentinelReports.first?.status.isRejected == true)
        #expect(report.stackReports.first?.state == .nearLimit)
        #expect(report.violations.contains(where: { $0.kind == .crossBoundaryWrite && $0.firstSeenVirtualTimeUS == 250 }))
        #expect(report.violations.contains(where: { $0.kind == .dmaOutOfBounds && $0.firstSeenVirtualTimeUS == 400 }))
        #expect(report.violations.contains(where: { $0.kind == .stackNearLimit }))
        #expect(report.markdownReport().contains("内存越界与栈溢出诊断报告"))

        // 6. 栈底预留哨兵被破坏时升级为栈溢出
        let overflowRep = MemoryGuardAnalyzer.analyze(
            memoryMap: map,
            observationMode: .reservedSentinel,
            virtualTimeUS: 900,
            sentinelZones: [
                MemorySentinelZone(name: "g_task_stack_guard", base: 0x2000_0030, wordCount: 4, expectedPattern: 0xCAFE_BABE, isReservedSentinelZone: true)
            ],
            taskStacks: [taskStack],
            readWord: { addr in addr == 0x2000_0030 ? 0xBAD0_0001 : 0xCAFE_BABE }
        )
        #expect(overflowRep.stackReports.first?.state == .overflowed)
        #expect(overflowRep.violations.contains(where: { $0.kind == .stackOverflow && $0.firstSeenVirtualTimeUS == 900 }))
    }
}

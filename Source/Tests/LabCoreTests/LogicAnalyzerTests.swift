import XCTest
@testable import LabCore

final class LogicAnalyzerTests: XCTestCase {
    private func makeSources(_ count: Int) -> [TraceSource] {
        Array(TraceSource.pins.prefix(count))
    }

    private func blankInitial(_ value: Int32 = 0) -> [Int32] {
        Array(repeating: value, count: 262)
    }

    /// 验收 1：16 路输入同时翻转聚合为单一时间戳+变化位掩码记录，VCD 导出保持同时翻转时间戳。
    func testSimultaneousFlipsBitmaskCoalescingAndVCD() {
        let sources = makeSources(16)
        var events: [TraceEvent] = []
        // t = 1_000 ns: 全部 16 路同时翻转为 1
        for src in sources {
            events.append(TraceEvent(time: 1_000, source: src.id, value: 1))
        }
        // t = 2_500 ns: 偶数路翻转为 0，奇数路保持 1
        for (idx, src) in sources.enumerated() where idx % 2 == 0 {
            events.append(TraceEvent(time: 2_500, source: src.id, value: 0))
        }
        let frame = TraceFrame(
            state: .complete, start: 0, end: 10_000, trigger: 1_000,
            overwritten: 0, availableFrom: 0, omitted: 0,
            initial: blankInitial(0), events: events
        )
        let store = LogicCaptureStore(frame: frame, sources: sources, blockDurationNS: 2_000)

        XCTAssertEqual(store.channels.count, 16)
        XCTAssertEqual(store.transitions.count, 2)
        XCTAssertEqual(store.transitions[0].timeNS, 1_000)
        XCTAssertEqual(store.transitions[0].changedMask, 0xFFFF)
        XCTAssertEqual(store.transitions[0].valueMask, 0xFFFF)
        XCTAssertEqual(store.transitions[1].timeNS, 2_500)
        XCTAssertEqual(store.transitions[1].changedMask, 0x5555)
        XCTAssertEqual(store.transitions[1].valueMask, 0xAAAA)

        // 校验时间块索引随机点查
        XCTAssertEqual(store.state(at: 500)?.valueMask, 0x0000)
        XCTAssertEqual(store.state(at: 1_000)?.valueMask, 0xFFFF)
        XCTAssertEqual(store.state(at: 2_499)?.valueMask, 0xFFFF)
        XCTAssertEqual(store.state(at: 2_500)?.valueMask, 0xAAAA)

        // 核对边沿数量
        XCTAssertEqual(store.edgeCount(channelIndex: 0, direction: .either), 2)
        XCTAssertEqual(store.edgeCount(channelIndex: 1, direction: .rising), 1)
        XCTAssertEqual(store.edgeCount(channelIndex: 1, direction: .falling), 0)

        // 核对 VCD 输出包含 16 路定义、精确时间戳及同时翻转后的值
        let vcd = store.exportVCD()
        XCTAssertTrue(vcd.contains("$var wire 1 c15 \(sources[15].name) $end"))
        XCTAssertTrue(vcd.contains("#1000\n1c0\n"))
        XCTAssertTrue(vcd.contains("#2500\n0c0\n"))
        XCTAssertTrue(vcd.contains("lost_ranges=none"))
    }

    /// 验收 2：连续短脉冲与跨采集块事件，精确核对边沿数量、持续时间与脉宽筛选。
    func testConsecutiveShortPulsesAndCrossBlockEvents() {
        let sources = makeSources(2)
        let ch0 = sources[0]
        var events: [TraceEvent] = []
        // 构造 20 个连续短脉冲（高 50 ns，低 50 ns，周期 100 ns），起始于 900 ns，跨越 1_000 ns 和 2_000 ns 块边界
        var t: Int64 = 900
        for _ in 0..<20 {
            events.append(TraceEvent(time: t, source: ch0.id, value: 1))
            events.append(TraceEvent(time: t + 50, source: ch0.id, value: 0))
            t += 100
        }
        // 再加一个跨多个时间块的长高脉冲：[4_500, 7_500) = 3_000 ns
        events.append(TraceEvent(time: 4_500, source: ch0.id, value: 1))
        events.append(TraceEvent(time: 7_500, source: ch0.id, value: 0))

        let frame = TraceFrame(
            state: .complete, start: 0, end: 10_000, trigger: nil,
            overwritten: 0, availableFrom: 0, omitted: 0,
            initial: blankInitial(0), events: events
        )
        let store = LogicCaptureStore(frame: frame, sources: sources, blockDurationNS: 1_000)

        XCTAssertEqual(store.blocks.count, 10)
        // 20 个短脉冲 = 40 条边沿 + 1 个长脉冲 = 2 条边沿 -> 共 42 条边沿（21 上升 + 21 下降）
        XCTAssertEqual(store.edgeCount(channelIndex: 0, direction: .either), 42)
        XCTAssertEqual(store.edgeCount(channelIndex: 0, direction: .rising), 21)
        XCTAssertEqual(store.edgeCount(channelIndex: 0, direction: .falling), 21)

        // 筛选短脉冲 (40...60 ns)：应精确命中 20 个高脉冲
        let shortHigh = store.filterPulses(channelIndex: 0, filter: LogicPulseFilter(high: true, minWidthNS: 40, maxWidthNS: 60))
        XCTAssertEqual(shortHigh.count, 20)
        XCTAssertTrue(shortHigh.allSatisfy { $0.widthNS == 50 })

        // 筛选跨块长脉冲 (>= 2_000 ns)
        let longHigh = store.filterPulses(channelIndex: 0, filter: LogicPulseFilter(high: true, minWidthNS: 2_000))
        XCTAssertEqual(longHigh.count, 1)
        XCTAssertEqual(longHigh[0].widthNS, 3_000)
        XCTAssertTrue(longHigh[0].crossesBlockBoundary)
        XCTAssertEqual(longHigh[0].startBlockIndex, 4)
        XCTAssertEqual(longHigh[0].endBlockIndex, 7)

        // 跨块前后边沿跳转
        let firstCross = store.nextEdge(channelIndex: 0, after: 4_000, direction: .rising)
        XCTAssertEqual(firstCross?.timeNS, 4_500)
        let prevBeforeEnd = store.previousEdge(channelIndex: 0, before: 8_000, direction: .falling)
        XCTAssertEqual(prevBeforeEnd?.timeNS, 7_500)
    }

    /// 验收 3：通道分组总线数值（LSB/MSB + 四种进制）与多条件触发（AND/OR + minHoldNS）。
    func testChannelGroupsBusValuesAndMultiConditionTrigger() {
        let sources = makeSources(4)
        let events: [TraceEvent] = [
            // t = 1_000: b0=1, b1=0, b2=1, b3=0 -> LSB=0x5 (5)
            TraceEvent(time: 1_000, source: sources[0].id, value: 1),
            TraceEvent(time: 1_000, source: sources[2].id, value: 1),
            // t = 2_000: b0=1, b1=1, b2=1, b3=1 -> 0xF (unsigned 15, signed -1)
            TraceEvent(time: 2_000, source: sources[1].id, value: 1),
            TraceEvent(time: 2_000, source: sources[3].id, value: 1),
            // t = 2_200: 短暂翻转（仅保持 200 ns）
            TraceEvent(time: 2_200, source: sources[3].id, value: 0),
            // t = 4_000: 再次置 1 并保持到 8_000（4_000 ns）
            TraceEvent(time: 4_000, source: sources[3].id, value: 1)
        ]
        let frame = TraceFrame(
            state: .complete, start: 0, end: 8_000, trigger: nil,
            overwritten: 0, availableFrom: 0, omitted: 0,
            initial: blankInitial(0), events: events
        )
        let store = LogicCaptureStore(frame: frame, sources: sources, blockDurationNS: 1_500)

        let groupHex = LogicChannelGroup(name: "DATA4", sourceIDs: sources.map(\.id), msbFirst: false, radix: .hex)
        let segsHex = store.busSegments(for: groupHex)
        XCTAssertEqual(segsHex.map(\.formattedValue), ["0x0", "0x5", "0xF", "0x7", "0xF"])
        XCTAssertEqual(segsHex[1].durationNS, 1_000)

        let groupSigned = LogicChannelGroup(name: "S4", sourceIDs: sources.map(\.id), msbFirst: false, radix: .signedDecimal)
        XCTAssertEqual(store.busSegments(for: groupSigned)[2].formattedValue, "-1")

        let groupMSB = LogicChannelGroup(name: "MSB4", sourceIDs: sources.map(\.id), msbFirst: true, radix: .binary)
        XCTAssertEqual(store.busSegments(for: groupMSB)[1].formattedValue, "0b1010")

        // 多条件触发 AND：ch0=1 且 ch2=1 且 ch3 上升沿，要求至少保持 1_000 ns -> 仅命中 t=4_000（跳过仅保持 200 ns 的 t=2_000）
        let condHold = LogicMultiTriggerCondition(
            channelConditions: [0: .high, 2: .high, 3: .rising],
            requireAll: true,
            minHoldNS: 1_000
        )
        let matchesHold = store.evaluateTrigger(condHold)
        XCTAssertEqual(matchesHold.count, 1)
        XCTAssertEqual(matchesHold[0].timeNS, 4_000)

        // OR 模式：ch0 上升沿 或 ch3 下降沿 -> 命中 t=1_000 和 t=2_200
        let condOr = LogicMultiTriggerCondition(
            channelConditions: [0: .rising, 3: .falling],
            requireAll: false
        )
        XCTAssertEqual(store.evaluateTrigger(condOr).map(\.timeNS), [1_000, 2_200])
    }

    /// 验收 4：超出缓冲区（overwritten > 0）与中途未知缺口明确报告丢失范围，绝不跨缺口合成脉冲，VCD 明确输出 x 与 lost_ranges。
    func testBufferOverflowAndGapNeverSynthesizePulses() {
        let sources = makeSources(2)
        let ch0 = sources[0]
        // 采集窗口 [0, 10_000]，前段 [0, 2_000) 被环形缓冲覆盖；
        // 可用段内：
        // - [2_500, 3_000) 为完整 500 ns 高脉冲
        // - 4_000 上升沿 -> 4_500 进入未知缺口 (Int32.min) -> 6_000 恢复为 0（严禁合成 [4_000, 6_000) 假脉冲！）
        // - [7_000, 7_400) 为完整 400 ns 高脉冲
        let events: [TraceEvent] = [
            TraceEvent(time: 2_500, source: ch0.id, value: 1),
            TraceEvent(time: 3_000, source: ch0.id, value: 0),
            TraceEvent(time: 4_000, source: ch0.id, value: 1),
            TraceEvent(time: 4_500, source: ch0.id, value: Int32.min),
            TraceEvent(time: 6_000, source: ch0.id, value: 0),
            TraceEvent(time: 7_000, source: ch0.id, value: 1),
            TraceEvent(time: 7_400, source: ch0.id, value: 0)
        ]
        let frame = TraceFrame(
            state: .complete, start: 0, end: 10_000, trigger: nil,
            overwritten: 128, availableFrom: 2_000, omitted: 0,
            initial: blankInitial(0), events: events
        )
        let store = LogicCaptureStore(frame: frame, sources: sources, blockDurationNS: 2_000)

        XCTAssertTrue(store.hasLostData)
        XCTAssertEqual(store.lostRanges.count, 2)
        XCTAssertEqual(store.lostRanges[0].reason, .bufferOverwritten)
        XCTAssertEqual(store.lostRanges[0].startNS, 0)
        XCTAssertEqual(store.lostRanges[0].endNS, 2_000)
        XCTAssertEqual(store.lostRanges[1].reason, .unknownSignalGap)
        XCTAssertEqual(store.lostRanges[1].startNS, 4_500)
        XCTAssertEqual(store.lostRanges[1].endNS, 6_000)

        // 覆盖区间内 state(at:) 返回 nil
        XCTAssertNil(store.state(at: 1_000))
        // 缺口区间内 knownMask bit0 为 0
        XCTAssertEqual((store.state(at: 5_000)?.knownMask ?? 1) & 1, 0)

        // 脉宽筛选只能产出两个真正完整的高脉冲（500 ns 与 400 ns），绝不能跨 [4_500, 6_000) 合成 2000 ns 假脉冲
        let highPulses = store.filterPulses(channelIndex: 0, filter: LogicPulseFilter(high: true))
        XCTAssertEqual(highPulses.map(\.widthNS), [500, 400])

        // 边沿计数：2_500(↑), 3_000(↓), 4_000(↑), 7_000(↑), 7_400(↓) = 5 条（4_500 和 6_000 进出缺口不计为边沿）
        XCTAssertEqual(store.edgeCount(channelIndex: 0, direction: .either), 5)

        // VCD 输出必须含前段覆盖 x、availableFrom 恢复、缺口 x 以及 lost_ranges 注释
        let vcd = store.exportVCD()
        XCTAssertTrue(vcd.contains("overwritten=128 available_from_ns=2000"))
        XCTAssertTrue(vcd.contains("lost_ranges=环形缓冲前段覆盖:0-2000;信号状态未知/缺口:4500-6000"))
        XCTAssertTrue(vcd.contains("#0\n$dumpvars\nxc0\nxc1\n$end"))
        XCTAssertTrue(vcd.contains("#2000\n0c0\n0c1"))
        XCTAssertTrue(vcd.contains("#4500\nxc0"))
    }

    /// 验收 5：旧工程 InstrumentSettings JSON 缺省 logicGroups 字段向后兼容，且非法分组被拦截。
    func testLegacyInstrumentSettingsBackwardCompatibility() throws {
        let legacyJSON = """
        {"logic":true,"decoder":"UART","decoderPins":[null,null,null,null],"baud":115200,"bits":8,"stops":1,"spiMode":0,"parity":"无","msb":true,"csHigh":false,"scopeConfig":{"sources":[36,0],"mode":0,"trigger":0,"level":1650,"windowNS":100000000,"pretrigger":50,"bufferMiB":32},"logicConfig":{"sources":[0,36],"mode":0,"trigger":0,"level":1650,"windowNS":100000000,"pretrigger":50,"bufferMiB":32},"styles":{},"scopeCursors":[0.3,0.7],"logicCursors":[0.3,0.7],"scopeZoom":0,"logicZoom":0}
        """
        let decoded = try JSONDecoder().decode(InstrumentSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertTrue(decoded.logicGroups.isEmpty)
        XCTAssertNoThrow(try decoded.check())

        var invalid = decoded
        invalid.logicGroups = [LogicChannelGroup(name: "   ", sourceIDs: [0])]
        XCTAssertThrowsError(try invalid.check())
    }
}

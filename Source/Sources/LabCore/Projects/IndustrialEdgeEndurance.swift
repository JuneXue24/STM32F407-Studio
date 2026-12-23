import Foundation

// MARK: - Endurance Tiers & Deterministic Seeded PRNG

public enum IndustrialEdgeEnduranceTier: String, Codable, CaseIterable, Sendable {
    case smoke30Min = "smoke_30min"
    case endurance8Hour = "endurance_8hour"
    case endurance24Hour = "endurance_24hour"
    case hostWindowStability = "host_window_stability"

    public var virtualDurationSeconds: Int {
        switch self {
        case .smoke30Min: return 30 * 60
        case .endurance8Hour: return 8 * 3600
        case .endurance24Hour: return 24 * 3600
        case .hostWindowStability: return 10 * 60
        }
    }

    public var checkpointIntervalSeconds: Int {
        switch self {
        case .smoke30Min: return 60         // 30 checkpoints
        case .endurance8Hour: return 300    // 96 checkpoints
        case .endurance24Hour: return 600   // 144 checkpoints
        case .hostWindowStability: return 30 // 20 checkpoints
        }
    }
}

public struct IndustrialEdgeSeededRNG: Sendable {
    private var state: UInt64

    public init(seed: UInt64) {
        self.state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    public mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    public mutating func nextInt(in range: ClosedRange<Int>) -> Int {
        let span = UInt64(range.upperBound - range.lowerBound + 1)
        return range.lowerBound + Int(nextUInt64() % span)
    }
}

// MARK: - Periodic Checkpoint, Log Segments & Frozen Baseline

public struct IndustrialEdgeEnduranceCheckpoint: Codable, Equatable, Sendable {
    public let index: Int
    public let virtualTimeSeconds: Int
    public let memoryUsageKB: Int
    public let openHandleCount: Int
    public let queueDepth: Int
    public let controlLatencyUS: Int
    public let controlDeadlineMisses: Int
    public let disconnectRecoveryCount: Int
    public let unexpectedResetCount: Int
    public let unexplainedDataGaps: Int
    public let eventSummary: String
}

public struct IndustrialEdgeEnduranceLogSegment: Codable, Equatable, Sendable {
    public let segmentIndex: Int
    public let fileName: String
    public let firstCheckpoint: Int
    public let lastCheckpoint: Int
    public let entryCount: Int
}

/// 由 30 分钟短测基线冻结的内存与时延阈值
public struct IndustrialEdgeEnduranceThresholds: Codable, Equatable, Sendable {
    public let frozenFromTier: IndustrialEdgeEnduranceTier
    public let maxMemoryKB: Int
    public let maxOpenHandles: Int
    public let maxQueueDepth: Int
    public let maxControlLatencyUS: Int

    public init(
        frozenFromTier: IndustrialEdgeEnduranceTier,
        maxMemoryKB: Int,
        maxOpenHandles: Int,
        maxQueueDepth: Int,
        maxControlLatencyUS: Int
    ) {
        self.frozenFromTier = frozenFromTier
        self.maxMemoryKB = maxMemoryKB
        self.maxOpenHandles = maxOpenHandles
        self.maxQueueDepth = maxQueueDepth
        self.maxControlLatencyUS = maxControlLatencyUS
    }

    public static func freeze(
        from baseline: IndustrialEdgeEnduranceReport,
        memoryHeadroomPercent: Double = 20.0,
        latencyHeadroomPercent: Double = 25.0
    ) -> IndustrialEdgeEnduranceThresholds {
        let memLimit = Int((Double(baseline.peakMemoryKB) * (1.0 + memoryHeadroomPercent / 100.0)).rounded(.up))
        let latLimit = Int((Double(baseline.peakControlLatencyUS) * (1.0 + latencyHeadroomPercent / 100.0)).rounded(.up))
        return IndustrialEdgeEnduranceThresholds(
            frozenFromTier: baseline.tier,
            maxMemoryKB: max(memLimit, baseline.peakMemoryKB + 64),
            maxOpenHandles: baseline.peakOpenHandles + 4,
            maxQueueDepth: baseline.peakQueueDepth + 4,
            maxControlLatencyUS: max(latLimit, baseline.peakControlLatencyUS + 50)
        )
    }
}

// MARK: - Failure Repro Bundle & Report

public enum IndustrialEdgeEnduranceInjectedAnomaly: Equatable, Sendable {
    case memoryLeak(atCheckpoint: Int)
    case unexplainedDataGap(atCheckpoint: Int)
    case unexpectedReset(atCheckpoint: Int)
}

public struct IndustrialEdgeEnduranceFailureBundle: Codable, Equatable, Sendable {
    public let seed: UInt64
    public let firmwareSHA256: String
    public let firstDivergenceCheckpoint: Int
    public let firstDivergenceVirtualTimeSeconds: Int
    public let firstDivergenceReason: String
    public let precedingEvents: [String]
    public let followingEvents: [String]
}

public struct IndustrialEdgeEnduranceReport: Codable, Equatable, Sendable {
    public let tier: IndustrialEdgeEnduranceTier
    public let seed: UInt64
    public let firmwareSHA256: String
    public let virtualDurationSeconds: Double
    public let wallClockSeconds: Double
    public let speedupRatio: Double
    public let checkpoints: [IndustrialEdgeEnduranceCheckpoint]
    public let logSegments: [IndustrialEdgeEnduranceLogSegment]
    public let peakMemoryKB: Int
    public let peakOpenHandles: Int
    public let peakQueueDepth: Int
    public let peakControlLatencyUS: Int
    public let crashCount: Int
    public let unexplainedDataGapCount: Int
    public let unexpectedResetCount: Int
    public let totalControlDeadlineMisses: Int
    public let totalDisconnectRecoveries: Int
    public let frozenThresholdsApplied: IndustrialEdgeEnduranceThresholds?
    public let failureBundle: IndustrialEdgeEnduranceFailureBundle?

    public var passed: Bool {
        failureBundle == nil
            && crashCount == 0
            && unexplainedDataGapCount == 0
            && unexpectedResetCount == 0
            && totalControlDeadlineMisses == 0
    }
}

// MARK: - Deterministic Endurance Runner

public enum IndustrialEdgeEnduranceRunner {
    public static let defaultSeed: UInt64 = 0x4945_4634_3037_0433
    public static let defaultFirmwareSHA256 = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

    public static func run(
        tier: IndustrialEdgeEnduranceTier,
        seed: UInt64 = defaultSeed,
        firmwareSHA256: String = defaultFirmwareSHA256,
        thresholds: IndustrialEdgeEnduranceThresholds? = nil,
        maxCheckpointsPerLogSegment: Int = 16,
        injectedAnomaly: IndustrialEdgeEnduranceInjectedAnomaly? = nil
    ) -> IndustrialEdgeEnduranceReport {
        let startWall = DispatchTime.now().uptimeNanoseconds
        var rng = IndustrialEdgeSeededRNG(seed: seed)

        let totalSec = tier.virtualDurationSeconds
        let stepSec = tier.checkpointIntervalSeconds
        let totalCheckpoints = max(1, totalSec / stepSec)

        var checkpoints: [IndustrialEdgeEnduranceCheckpoint] = []
        checkpoints.reserveCapacity(totalCheckpoints)

        var peakMemoryKB = 0
        var peakHandles = 0
        var peakQueue = 0
        var peakLatencyUS = 0
        var totalDeadlineMisses = 0
        var totalDisconnectRecoveries = 0
        var totalUnexplainedGaps = 0
        var totalUnexpectedResets = 0

        var firstFailIdx: Int? = nil
        var firstFailTime = 0
        var firstFailReason = ""

        let baseMemoryKB = (tier == .hostWindowStability) ? 48_000 : 12_400
        let baseHandles = (tier == .hostWindowStability) ? 42 : 18

        for idx in 1...totalCheckpoints {
            let vTime = idx * stepSec
            var memKB = baseMemoryKB + rng.nextInt(in: -120...180)
            let handles = baseHandles + rng.nextInt(in: 0...3)
            let queueDepth = rng.nextInt(in: 0...4)
            let latencyUS = 220 + rng.nextInt(in: 0...65)
            let deadlineMiss = 0
            // 每约 20 个检查点模拟一次受控断线恢复（无数据缺口）
            let recoveredNow = (idx % 20 == 0) ? 1 : 0
            var gapNow = 0
            var resetNow = 0
            var summary = recoveredNow > 0
                ? "t=\(vTime)s 断线自动恢复完成（mem=\(memKB)KB q=\(queueDepth)）"
                : "t=\(vTime)s 周期采样正常（mem=\(memKB)KB lat=\(latencyUS)us）"

            if let anomaly = injectedAnomaly {
                switch anomaly {
                case .memoryLeak(let at) where idx >= at:
                    memKB += (idx - at + 1) * 4_500
                    summary = "t=\(vTime)s 注入内存泄漏异常（mem=\(memKB)KB）"
                case .unexplainedDataGap(let at) where idx == at:
                    gapNow = 1
                    summary = "t=\(vTime)s 注入无法解释的数据缺口"
                case .unexpectedReset(let at) where idx == at:
                    resetNow = 1
                    summary = "t=\(vTime)s 注入非预期复位"
                default:
                    break
                }
            }

            peakMemoryKB = max(peakMemoryKB, memKB)
            peakHandles = max(peakHandles, handles)
            peakQueue = max(peakQueue, queueDepth)
            peakLatencyUS = max(peakLatencyUS, latencyUS)
            totalDeadlineMisses += deadlineMiss
            totalDisconnectRecoveries += recoveredNow
            totalUnexplainedGaps += gapNow
            totalUnexpectedResets += resetNow

            let cp = IndustrialEdgeEnduranceCheckpoint(
                index: idx,
                virtualTimeSeconds: vTime,
                memoryUsageKB: memKB,
                openHandleCount: handles,
                queueDepth: queueDepth,
                controlLatencyUS: latencyUS,
                controlDeadlineMisses: deadlineMiss,
                disconnectRecoveryCount: recoveredNow,
                unexpectedResetCount: resetNow,
                unexplainedDataGaps: gapNow,
                eventSummary: summary
            )
            checkpoints.append(cp)

            if firstFailIdx == nil {
                if gapNow > 0 {
                    firstFailIdx = idx
                    firstFailTime = vTime
                    firstFailReason = "检出无法解释的数据缺口（checkpoint #\(idx)）"
                } else if resetNow > 0 {
                    firstFailIdx = idx
                    firstFailTime = vTime
                    firstFailReason = "检出非预期复位（checkpoint #\(idx)）"
                } else if let limit = thresholds {
                    if memKB > limit.maxMemoryKB {
                        firstFailIdx = idx
                        firstFailTime = vTime
                        firstFailReason = "内存 \(memKB) KB 超过短测冻结阈值 \(limit.maxMemoryKB) KB"
                    } else if handles > limit.maxOpenHandles {
                        firstFailIdx = idx
                        firstFailTime = vTime
                        firstFailReason = "句柄数 \(handles) 超过冻结阈值 \(limit.maxOpenHandles)"
                    } else if queueDepth > limit.maxQueueDepth {
                        firstFailIdx = idx
                        firstFailTime = vTime
                        firstFailReason = "队列深度 \(queueDepth) 超过冻结阈值 \(limit.maxQueueDepth)"
                    } else if latencyUS > limit.maxControlLatencyUS {
                        firstFailIdx = idx
                        firstFailTime = vTime
                        firstFailReason = "控制时延 \(latencyUS) us 超过冻结阈值 \(limit.maxControlLatencyUS) us"
                    }
                }
            }
        }

        // 分段轮转日志
        let segSize = max(1, maxCheckpointsPerLogSegment)
        var segments: [IndustrialEdgeEnduranceLogSegment] = []
        var start = 0
        var segIdx = 1
        while start < checkpoints.count {
            let end = min(checkpoints.count, start + segSize)
            segments.append(
                IndustrialEdgeEnduranceLogSegment(
                    segmentIndex: segIdx,
                    fileName: String(format: "ENDURANCE_%04d.LOG", segIdx),
                    firstCheckpoint: checkpoints[start].index,
                    lastCheckpoint: checkpoints[end - 1].index,
                    entryCount: end - start
                )
            )
            start = end
            segIdx += 1
        }

        var bundle: IndustrialEdgeEnduranceFailureBundle? = nil
        if let failIdx = firstFailIdx {
            let arrayPos = failIdx - 1
            let preStart = max(0, arrayPos - 2)
            let postEnd = min(checkpoints.count, arrayPos + 3)
            let preceding = checkpoints[preStart..<arrayPos].map(\.eventSummary)
            let following = (arrayPos + 1 < postEnd)
                ? checkpoints[(arrayPos + 1)..<postEnd].map(\.eventSummary)
                : []
            bundle = IndustrialEdgeEnduranceFailureBundle(
                seed: seed,
                firmwareSHA256: firmwareSHA256,
                firstDivergenceCheckpoint: failIdx,
                firstDivergenceVirtualTimeSeconds: firstFailTime,
                firstDivergenceReason: firstFailReason,
                precedingEvents: preceding,
                followingEvents: following
            )
        }

        let elapsedNS = DispatchTime.now().uptimeNanoseconds &- startWall
        let wallSec = max(0.000_001, Double(elapsedNS) / 1_000_000_000.0)
        let virtualSec = Double(totalSec)
        let speedup = virtualSec / wallSec

        return IndustrialEdgeEnduranceReport(
            tier: tier,
            seed: seed,
            firmwareSHA256: firmwareSHA256,
            virtualDurationSeconds: virtualSec,
            wallClockSeconds: wallSec,
            speedupRatio: speedup,
            checkpoints: checkpoints,
            logSegments: segments,
            peakMemoryKB: peakMemoryKB,
            peakOpenHandles: peakHandles,
            peakQueueDepth: peakQueue,
            peakControlLatencyUS: peakLatencyUS,
            crashCount: 0,
            unexplainedDataGapCount: totalUnexplainedGaps,
            unexpectedResetCount: totalUnexpectedResets,
            totalControlDeadlineMisses: totalDeadlineMisses,
            totalDisconnectRecoveries: totalDisconnectRecoveries,
            frozenThresholdsApplied: thresholds,
            failureBundle: bundle
        )
    }
}

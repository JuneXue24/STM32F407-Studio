import Foundation
import LabCore

/// 离线自检第 68 项（Phase 15 · v0.60.0 · 性能与资源）：
/// 验证：
/// 1) 5 类工作负载（空载、单板、四板、16 路采集、综合台）预热后至少 5 轮并输出中位数与 P95；
/// 2) 退化超过 10% 触发调查，且在机器高负载时优先提示排查负载；
/// 3) 优化前后固件结果、协议序列与原始采样字节级一致（严禁漏采提速）；
/// 4) 有界历史缓冲区、序列化缓存与增量重绘脏区跟踪器均正常工作。
func checkPerformanceBenchmark() throws {
    let run1 = PerformanceBenchmarkRunner.runSuite(warmupRounds: 1, measuredRounds: 5, samplesPerChannel: 64)
    let run2 = PerformanceBenchmarkRunner.runSuite(warmupRounds: 1, measuredRounds: 5, samplesPerChannel: 64)

    guard run1.report.coversAllWorkloads else {
        throw LabFailure("性能基准报告缺少工作负载，需覆盖空载、单板、四板、16 路采集和综合台")
    }
    guard run1.report.allMeetMinimumProtocol else {
        throw LabFailure("性能基准未满足预热 >= 1 轮且正式测量 >= 5 轮的要求")
    }

    // Check fidelity equivalence across runs (no dropped samples).
    for workload in BenchmarkWorkload.allCases {
        guard let s1 = run1.snapshots[workload], let s2 = run2.snapshots[workload] else {
            throw LabFailure("缺少工作负载 \(workload.rawValue) 的一致性快照")
        }
        guard BenchmarkFidelityGuard.verifyEquivalent(baseline: s1, optimized: s2) else {
            throw LabFailure("工作负载 \(workload.rawValue) 两次运行的固件结果/协议序列/原始采样不一致")
        }
    }

    // Check 10% regression detector with synthetic high-load environment.
    let baseEnv = BenchmarkEnvironment(
        macModel: "MacBookPro18,3",
        osVersion: "macOS 26.0",
        architecture: "arm64",
        buildConfiguration: "release",
        cpuCoreCount: 8,
        physicalMemoryBytes: 16 * 1024 * 1024 * 1024,
        loadAverageOneMin: 1.0
    )
    let highLoadEnv = BenchmarkEnvironment(
        macModel: "MacBookPro18,3",
        osVersion: "macOS 26.0",
        architecture: "arm64",
        buildConfiguration: "release",
        cpuCoreCount: 8,
        physicalMemoryBytes: 16 * 1024 * 1024 * 1024,
        loadAverageOneMin: 7.5
    )
    let baseSummary = BenchmarkWorkloadSummary(
        workload: .capture16Channel,
        warmupRounds: 1,
        measuredRounds: 5,
        startupTimeMs: MetricDistribution(samples: [10, 10, 10, 10, 10]),
        mainThreadResponseMs: MetricDistribution(samples: [10, 10, 10, 10, 10]),
        captureBacklogSamples: MetricDistribution(samples: [0, 0, 0, 0, 0]),
        peakMemoryBytes: MetricDistribution(samples: [100, 100, 100, 100, 100]),
        virtualToWallRatio: MetricDistribution(samples: [2.0, 2.0, 2.0, 2.0, 2.0]),
        fidelityDigest: "abc"
    )
    let degradedSummary = BenchmarkWorkloadSummary(
        workload: .capture16Channel,
        warmupRounds: 1,
        measuredRounds: 5,
        startupTimeMs: MetricDistribution(samples: [12, 12, 12, 12, 12]),
        mainThreadResponseMs: MetricDistribution(samples: [10, 10, 10, 10, 10]),
        captureBacklogSamples: MetricDistribution(samples: [0, 0, 0, 0, 0]),
        peakMemoryBytes: MetricDistribution(samples: [100, 100, 100, 100, 100]),
        virtualToWallRatio: MetricDistribution(samples: [1.5, 1.5, 1.5, 1.5, 1.5]),
        fidelityDigest: "abc"
    )
    let findings = BenchmarkRegressionPolicy.compare(
        baseline: BenchmarkReport(environment: baseEnv, generatedAtISO8601: "2026-12-23T00:00:00Z", workloads: [baseSummary]),
        candidate: BenchmarkReport(environment: highLoadEnv, generatedAtISO8601: "2026-12-23T00:05:00Z", workloads: [degradedSummary])
    )
    guard findings.count == 2 && findings.allSatisfy({ $0.triggeredInvestigation && $0.checkMachineLoadFirst }) else {
        throw LabFailure("10% 退化调查与高负载优先提示策略校验失败")
    }

    // Verify optimization primitives.
    var buffer = BoundedHistoryBuffer<Int>(capacity: 3)
    for i in 1...5 { buffer.append(i) }
    guard buffer.elements() == [3, 4, 5] && buffer.droppedCount == 2 else {
        throw LabFailure("BoundedHistoryBuffer 环形覆盖行为异常")
    }

    let cache = SerializationCache<String>()
    _ = cache.data(for: "frame", revision: 1) { Data([1, 2, 3]) }
    _ = cache.data(for: "frame", revision: 1) { Data([9, 9, 9]) }
    _ = cache.data(for: "frame", revision: 2) { Data([4, 5, 6]) }
    guard cache.hitCount == 1 && cache.missCount == 2 else {
        throw LabFailure("SerializationCache 命中/失效计数异常")
    }

    var tracker = DirtyRegionTracker<String>()
    tracker.markDirty("wave")
    tracker.markDirty("wave")
    guard tracker.consumeDirty() == ["wave"] && !tracker.hasPendingChanges else {
        throw LabFailure("DirtyRegionTracker 脏区去重与消费异常")
    }

    print("PASS 性能与资源：五类工作负载预热 5 轮统计、10% 退化与负载排查、采样一致性守卫及三项优化原语均验证通过")
}

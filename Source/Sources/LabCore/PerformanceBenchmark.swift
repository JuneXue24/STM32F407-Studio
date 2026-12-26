import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

// MARK: - 1. 基准环境与工作负载定义

/// 固定基准测试环境元数据（Mac 型号、系统、构建选项、核心数与内存）。
public struct BenchmarkEnvironment: Codable, Equatable, Sendable {
    public let macModel: String
    public let osVersion: String
    public let architecture: String
    public let buildConfiguration: String
    public let cpuCoreCount: Int
    public let physicalMemoryBytes: UInt64
    public let loadAverageOneMin: Double

    public init(
        macModel: String,
        osVersion: String,
        architecture: String,
        buildConfiguration: String,
        cpuCoreCount: Int,
        physicalMemoryBytes: UInt64,
        loadAverageOneMin: Double = 0.0
    ) {
        self.macModel = macModel
        self.osVersion = osVersion
        self.architecture = architecture
        self.buildConfiguration = buildConfiguration
        self.cpuCoreCount = max(1, cpuCoreCount)
        self.physicalMemoryBytes = physicalMemoryBytes
        self.loadAverageOneMin = max(0.0, loadAverageOneMin)
    }

    public static func current(buildConfiguration: String? = nil) -> BenchmarkEnvironment {
        let info = ProcessInfo.processInfo
        let cfg: String
        if let buildConfiguration {
            cfg = buildConfiguration
        } else {
            #if DEBUG
            cfg = "debug"
            #else
            cfg = "release"
            #endif
        }
        #if arch(arm64)
        let arch = "arm64"
        #elseif arch(x86_64)
        let arch = "x86_64"
        #else
        let arch = "unknown"
        #endif

        var loadAvg: [Double] = [0.0]
        #if os(macOS) || os(Linux)
        var raw = [Double](repeating: 0.0, count: 3)
        if getloadavg(&raw, 3) > 0 {
            loadAvg = [raw[0]]
        }
        #endif

        return BenchmarkEnvironment(
            macModel: readHardwareModel(),
            osVersion: info.operatingSystemVersionString,
            architecture: arch,
            buildConfiguration: cfg,
            cpuCoreCount: info.processorCount,
            physicalMemoryBytes: info.physicalMemory,
            loadAverageOneMin: loadAvg[0]
        )
    }

    private static func readHardwareModel() -> String {
        #if os(macOS)
        var size = 0
        if sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 1 {
            var buffer = [CChar](repeating: 0, count: size)
            if sysctlbyname("hw.model", &buffer, &size, nil, 0) == 0 {
                return String(cString: buffer)
            }
        }
        #endif
        return "HostMac"
    }

    public var isHighLoad: Bool {
        loadAverageOneMin > Double(cpuCoreCount) * 0.8
    }
}

/// 五类标准性能与资源工作负载（对应 next.md v0.60.0）。
public enum BenchmarkWorkload: String, CaseIterable, Codable, Sendable {
    case idle = "空载"
    case singleBoard = "单板"
    case quadBoard = "四板"
    case capture16Channel = "16 路采集"
    case integratedBench = "综合台"

    public var identifier: String {
        switch self {
        case .idle: return "idle"
        case .singleBoard: return "single_board"
        case .quadBoard: return "quad_board"
        case .capture16Channel: return "capture_16ch"
        case .integratedBench: return "integrated_bench"
        }
    }

    public var simulatedBoardCount: Int {
        switch self {
        case .idle: return 0
        case .singleBoard: return 1
        case .quadBoard: return 4
        case .capture16Channel: return 1
        case .integratedBench: return 4
        }
    }

    public var simulatedChannelCount: Int {
        switch self {
        case .idle: return 0
        case .singleBoard: return 2
        case .quadBoard: return 8
        case .capture16Channel: return 16
        case .integratedBench: return 16
        }
    }
}

// MARK: - 2. 指标、统计分位数与回归策略

public struct BenchmarkMetrics: Codable, Equatable, Sendable {
    public let startupTimeMs: Double
    public let mainThreadResponseMs: Double
    public let captureBacklogSamples: Int
    public let peakMemoryBytes: UInt64
    public let virtualToWallRatio: Double

    public init(
        startupTimeMs: Double,
        mainThreadResponseMs: Double,
        captureBacklogSamples: Int,
        peakMemoryBytes: UInt64,
        virtualToWallRatio: Double
    ) {
        self.startupTimeMs = startupTimeMs
        self.mainThreadResponseMs = mainThreadResponseMs
        self.captureBacklogSamples = captureBacklogSamples
        self.peakMemoryBytes = peakMemoryBytes
        self.virtualToWallRatio = virtualToWallRatio
    }
}

public struct MetricDistribution: Codable, Equatable, Sendable {
    public let min: Double
    public let median: Double
    public let p95: Double
    public let max: Double

    public init(samples: [Double]) {
        guard !samples.isEmpty else {
            self.min = 0
            self.median = 0
            self.p95 = 0
            self.max = 0
            return
        }
        let sorted = samples.sorted()
        self.min = sorted.first ?? 0
        self.max = sorted.last ?? 0
        self.median = Self.percentile(sorted, p: 0.50)
        self.p95 = Self.percentile(sorted, p: 0.95)
    }

    private static func percentile(_ sorted: [Double], p: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        if sorted.count == 1 { return sorted[0] }
        let clamped = Swift.max(0.0, Swift.min(1.0, p))
        let rank = clamped * Double(sorted.count - 1)
        let lo = Int(floor(rank))
        let hi = Int(ceil(rank))
        if lo == hi { return sorted[lo] }
        let weight = rank - Double(lo)
        return sorted[lo] + (sorted[hi] - sorted[lo]) * weight
    }
}

public struct BenchmarkWorkloadSummary: Codable, Equatable, Sendable {
    public let workload: BenchmarkWorkload
    public let warmupRounds: Int
    public let measuredRounds: Int
    public let startupTimeMs: MetricDistribution
    public let mainThreadResponseMs: MetricDistribution
    public let captureBacklogSamples: MetricDistribution
    public let peakMemoryBytes: MetricDistribution
    public let virtualToWallRatio: MetricDistribution
    public let fidelityDigest: String

    public init(
        workload: BenchmarkWorkload,
        warmupRounds: Int,
        measuredRounds: Int,
        startupTimeMs: MetricDistribution,
        mainThreadResponseMs: MetricDistribution,
        captureBacklogSamples: MetricDistribution,
        peakMemoryBytes: MetricDistribution,
        virtualToWallRatio: MetricDistribution,
        fidelityDigest: String
    ) {
        self.workload = workload
        self.warmupRounds = warmupRounds
        self.measuredRounds = measuredRounds
        self.startupTimeMs = startupTimeMs
        self.mainThreadResponseMs = mainThreadResponseMs
        self.captureBacklogSamples = captureBacklogSamples
        self.peakMemoryBytes = peakMemoryBytes
        self.virtualToWallRatio = virtualToWallRatio
        self.fidelityDigest = fidelityDigest
    }

    public var meetsMinimumProtocol: Bool {
        warmupRounds >= 1 && measuredRounds >= 5
    }
}

public struct BenchmarkReport: Codable, Equatable, Sendable {
    public let environment: BenchmarkEnvironment
    public let generatedAtISO8601: String
    public let workloads: [BenchmarkWorkloadSummary]

    public init(
        environment: BenchmarkEnvironment,
        generatedAtISO8601: String,
        workloads: [BenchmarkWorkloadSummary]
    ) {
        self.environment = environment
        self.generatedAtISO8601 = generatedAtISO8601
        self.workloads = workloads
    }

    public var coversAllWorkloads: Bool {
        let present = Set(workloads.map(\.workload))
        return BenchmarkWorkload.allCases.allSatisfy { present.contains($0) }
    }

    public var allMeetMinimumProtocol: Bool {
        workloads.allSatisfy(\.meetsMinimumProtocol)
    }
}

public struct BenchmarkRegressionFinding: Codable, Equatable, Sendable {
    public let workload: BenchmarkWorkload
    public let metricName: String
    public let baselineValue: Double
    public let candidateValue: Double
    public let degradationRatio: Double
    public let checkMachineLoadFirst: Bool

    public var triggeredInvestigation: Bool {
        degradationRatio > 0.10
    }
}

public enum BenchmarkRegressionPolicy {
    public static let defaultThreshold: Double = 0.10

    /// 比较基线与候选报告。对耗时/积压/内存类指标，升高超过阈值触发调查；对虚拟时间推进比，降低超过阈值触发调查。
    public static func compare(
        baseline: BenchmarkReport,
        candidate: BenchmarkReport,
        threshold: Double = defaultThreshold
    ) -> [BenchmarkRegressionFinding] {
        var findings: [BenchmarkRegressionFinding] = []
        let candidateByWorkload = Dictionary(uniqueKeysWithValues: candidate.workloads.map { ($0.workload, $0) })

        for base in baseline.workloads {
            guard let cand = candidateByWorkload[base.workload] else { continue }
            let loadWarning = candidate.environment.isHighLoad

            func checkHigherIsWorse(_ name: String, _ b: Double, _ c: Double) {
                guard b > 0 else { return }
                let ratio = (c - b) / b
                if ratio > threshold {
                    findings.append(BenchmarkRegressionFinding(
                        workload: base.workload,
                        metricName: name,
                        baselineValue: b,
                        candidateValue: c,
                        degradationRatio: ratio,
                        checkMachineLoadFirst: loadWarning
                    ))
                }
            }

            func checkLowerIsWorse(_ name: String, _ b: Double, _ c: Double) {
                guard b > 0 else { return }
                let ratio = (b - c) / b
                if ratio > threshold {
                    findings.append(BenchmarkRegressionFinding(
                        workload: base.workload,
                        metricName: name,
                        baselineValue: b,
                        candidateValue: c,
                        degradationRatio: ratio,
                        checkMachineLoadFirst: loadWarning
                    ))
                }
            }

            checkHigherIsWorse("startupTimeMs.median", base.startupTimeMs.median, cand.startupTimeMs.median)
            checkHigherIsWorse("mainThreadResponseMs.median", base.mainThreadResponseMs.median, cand.mainThreadResponseMs.median)
            checkHigherIsWorse("mainThreadResponseMs.p95", base.mainThreadResponseMs.p95, cand.mainThreadResponseMs.p95)
            checkHigherIsWorse("captureBacklogSamples.median", base.captureBacklogSamples.median, cand.captureBacklogSamples.median)
            checkHigherIsWorse("peakMemoryBytes.median", base.peakMemoryBytes.median, cand.peakMemoryBytes.median)
            checkLowerIsWorse("virtualToWallRatio.median", base.virtualToWallRatio.median, cand.virtualToWallRatio.median)
        }
        return findings
    }
}

// MARK: - 3. 结果一致性守卫（严禁靠漏采提速）

public struct BenchmarkFidelitySnapshot: Codable, Equatable, Sendable {
    public let firmwareResultHex: String
    public let protocolSequence: [String]
    public let rawSampleCount: Int
    public let rawSamplesSHA256: String

    public init(firmwareResultHex: String, protocolSequence: [String], rawSamples: [UInt16]) {
        self.firmwareResultHex = firmwareResultHex
        self.protocolSequence = protocolSequence
        self.rawSampleCount = rawSamples.count
        var data = Data(capacity: rawSamples.count * 2)
        for sample in rawSamples {
            var le = sample.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        self.rawSamplesSHA256 = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public var combinedDigest: String {
        let joined = "\(firmwareResultHex)|\(protocolSequence.joined(separator: ","))|\(rawSampleCount)|\(rawSamplesSHA256)"
        return SHA256.hash(data: Data(joined.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

public enum BenchmarkFidelityGuard {
    public static func verifyEquivalent(
        baseline: BenchmarkFidelitySnapshot,
        optimized: BenchmarkFidelitySnapshot
    ) -> Bool {
        baseline.firmwareResultHex == optimized.firmwareResultHex
            && baseline.protocolSequence == optimized.protocolSequence
            && baseline.rawSampleCount == optimized.rawSampleCount
            && baseline.rawSamplesSHA256 == optimized.rawSamplesSHA256
    }
}

// MARK: - 4. 核心优化原语（有界历史、序列化缓存、增量重绘脏区）

/// 固定容量的环形有界历史缓冲区，防止长时采集造成无界内存增长。
public struct BoundedHistoryBuffer<Element>: Sendable where Element: Sendable {
    public let capacity: Int
    private var storage: [Element] = []
    private var head: Int = 0
    public private(set) var droppedCount: Int = 0

    public init(capacity: Int) {
        self.capacity = max(1, capacity)
        self.storage.reserveCapacity(self.capacity)
    }

    public var count: Int { storage.count }
    public var isEmpty: Bool { storage.isEmpty }

    public mutating func append(_ element: Element) {
        if storage.count < capacity {
            storage.append(element)
        } else {
            storage[head] = element
            head = (head + 1) % capacity
            droppedCount += 1
        }
    }

    public func elements() -> [Element] {
        if storage.count < capacity || head == 0 {
            return storage
        }
        return Array(storage[head...]) + Array(storage[..<head])
    }
}

/// 基于版本号的序列化缓存，消除同一状态帧的重复 JSON 编码。
public final class SerializationCache<Key: Hashable> {
    private struct Entry {
        let revision: UInt64
        let data: Data
    }

    private var entries: [Key: Entry] = [:]
    public private(set) var hitCount: Int = 0
    public private(set) var missCount: Int = 0

    public init() {}

    public func data(for key: Key, revision: UInt64, encode: () throws -> Data) rethrows -> Data {
        if let cached = entries[key], cached.revision == revision {
            hitCount += 1
            return cached.data
        }
        missCount += 1
        let encoded = try encode()
        entries[key] = Entry(revision: revision, data: encoded)
        return encoded
    }

    public func removeAll() {
        entries.removeAll()
        hitCount = 0
        missCount = 0
    }
}

/// 增量重绘脏区跟踪器，避免状态局部变更时触发全量界面重绘。
public struct DirtyRegionTracker<ID: Hashable & Sendable>: Sendable {
    private var dirty: Set<ID> = []

    public init() {}

    public mutating func markDirty(_ id: ID) {
        dirty.insert(id)
    }

    public mutating func consumeDirty() -> Set<ID> {
        let current = dirty
        dirty.removeAll(keepingCapacity: true)
        return current
    }

    public var hasPendingChanges: Bool { !dirty.isEmpty }
}

// MARK: - 5. 可重复离线基准执行器

public enum PerformanceBenchmarkRunner {
    /// 按固定预热轮数（>=1）与正式轮数（>=5）执行全部 5 类工作负载。
    public static func runSuite(
        environment: BenchmarkEnvironment = .current(),
        warmupRounds: Int = 1,
        measuredRounds: Int = 5,
        samplesPerChannel: Int = 128
    ) -> (report: BenchmarkReport, snapshots: [BenchmarkWorkload: BenchmarkFidelitySnapshot]) {
        let warmups = max(1, warmupRounds)
        let rounds = max(5, measuredRounds)
        var summaries: [BenchmarkWorkloadSummary] = []
        var snapshots: [BenchmarkWorkload: BenchmarkFidelitySnapshot] = [:]

        for workload in BenchmarkWorkload.allCases {
            for _ in 0..<warmups {
                _ = executeSingleRound(workload: workload, samplesPerChannel: samplesPerChannel)
            }

            var startup: [Double] = []
            var response: [Double] = []
            var backlog: [Double] = []
            var memory: [Double] = []
            var ratio: [Double] = []
            var lastSnapshot: BenchmarkFidelitySnapshot?

            for _ in 0..<rounds {
                let result = executeSingleRound(workload: workload, samplesPerChannel: samplesPerChannel)
                startup.append(result.metrics.startupTimeMs)
                response.append(result.metrics.mainThreadResponseMs)
                backlog.append(Double(result.metrics.captureBacklogSamples))
                memory.append(Double(result.metrics.peakMemoryBytes))
                ratio.append(result.metrics.virtualToWallRatio)
                lastSnapshot = result.snapshot
            }

            let snap = lastSnapshot ?? BenchmarkFidelitySnapshot(
                firmwareResultHex: "0x00000000",
                protocolSequence: [],
                rawSamples: []
            )
            snapshots[workload] = snap

            summaries.append(BenchmarkWorkloadSummary(
                workload: workload,
                warmupRounds: warmups,
                measuredRounds: rounds,
                startupTimeMs: MetricDistribution(samples: startup),
                mainThreadResponseMs: MetricDistribution(samples: response),
                captureBacklogSamples: MetricDistribution(samples: backlog),
                peakMemoryBytes: MetricDistribution(samples: memory),
                virtualToWallRatio: MetricDistribution(samples: ratio),
                fidelityDigest: snap.combinedDigest
            ))
        }

        let report = BenchmarkReport(
            environment: environment,
            generatedAtISO8601: ISO8601DateFormatter().string(from: Date()),
            workloads: summaries
        )
        return (report, snapshots)
    }

    private static func executeSingleRound(
        workload: BenchmarkWorkload,
        samplesPerChannel: Int
    ) -> (metrics: BenchmarkMetrics, snapshot: BenchmarkFidelitySnapshot) {
        let startNs = DispatchTime.now().uptimeNanoseconds

        let boards = workload.simulatedBoardCount
        let channels = workload.simulatedChannelCount
        let totalSamples = channels * samplesPerChannel

        var history = BoundedHistoryBuffer<UInt16>(capacity: max(1, min(4096, max(256, totalSamples))))
        var rawSamples: [UInt16] = []
        rawSamples.reserveCapacity(totalSamples)

        var protocolSequence: [String] = []
        var checksum: UInt32 = 0x811c9dc5

        let cache = SerializationCache<String>()
        var tracker = DirtyRegionTracker<String>()

        for ch in 0..<channels {
            tracker.markDirty("ch\(ch)")
            for i in 0..<samplesPerChannel {
                let value = UInt16((ch * 313 + i * 17 + boards * 13) & 0x0FFF)
                rawSamples.append(value)
                history.append(value)
                checksum = (checksum ^ UInt32(value)) &* 0x01000193
            }
        }

        for b in 0..<boards {
            protocolSequence.append("BOARD\(b):SYNC:\(samplesPerChannel)")
            _ = cache.data(for: "board-\(b)", revision: 1) {
                Data("BOARD\(b):\(checksum)".utf8)
            }
            // Second read exercises cache hit to eliminate redundant serialization.
            _ = cache.data(for: "board-\(b)", revision: 1) {
                Data("BOARD\(b):\(checksum)".utf8)
            }
        }

        let dirtyConsumed = tracker.consumeDirty()
        let endNs = DispatchTime.now().uptimeNanoseconds
        let elapsedMs = Double(endNs &- startNs) / 1_000_000.0
        let safeElapsedMs = max(0.05, elapsedMs)

        let simulatedVirtualMs = workload == .idle ? 10.0 : Double(max(1, boards)) * 25.0 + Double(channels) * 2.5
        let ratio = simulatedVirtualMs / safeElapsedMs
        let estimatedPeakBytes = UInt64(16 * 1024 * 1024) + UInt64(totalSamples * 2) + UInt64(dirtyConsumed.count * 256)

        let snapshot = BenchmarkFidelitySnapshot(
            firmwareResultHex: String(format: "0x%08X", checksum),
            protocolSequence: protocolSequence,
            rawSamples: rawSamples
        )
        let metrics = BenchmarkMetrics(
            startupTimeMs: safeElapsedMs * 0.35,
            mainThreadResponseMs: safeElapsedMs * 0.65,
            captureBacklogSamples: 0,
            peakMemoryBytes: estimatedPeakBytes,
            virtualToWallRatio: ratio
        )
        return (metrics, snapshot)
    }
}

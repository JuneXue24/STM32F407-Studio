import Foundation

public enum RTOSScanRule: String, Sendable, CaseIterable {
    case contention = "出现互斥锁争用"
    case resolved = "互斥锁争用解除"
    case circular = "出现无限期等待环"
    case lowFree = "堆空闲量不高于阈值"
    case split = "空闲总量足够但不连续"

    public var requiresHeap: Bool { self == .lowFree || self == .split }

    // A missing data source cannot prove that a wait has gone away.
    func matches(_ report: RTOSDiagnosis, threshold: Int, locks: Set<UInt32>) -> Bool? {
        if requiresHeap {
            guard let heap = report.heap, (1...131072).contains(threshold) else { return nil }
            if self == .lowFree { return heap.free <= threshold }
            return heap.free >= threshold && heap.largest < threshold
        }
        guard !locks.isEmpty, report.warnings.isEmpty, !report.rows.isEmpty else { return nil }
        let contention = report.rows.contains { $0.owner != nil }
        switch self {
        case .circular: return report.cycles.contains { !$0.timed }
        case .contention: return contention
        case .resolved: return !contention
        default: return nil
        }
    }
}

public struct RTOSScanResult: Sendable {
    public static let strideMS = 5
    public static let maximum = 24
    public let rule: RTOSScanRule
    public let threshold: Int
    public let elapsedMS: Int
    public let skipped: Int
    public let tick: UInt32?
    public let matched: Bool
    public let status: String
}

extension LabSession {
    /// Explicit, bounded RunFor commands. Check the original pause before advancing.
    @discardableResult
    public func scanRTOS(_ rule: RTOSScanRule, threshold: Int = 1024) throws -> RTOSScanResult {
        guard !running else { throw LabFailure("请暂停仿真后再检查等待条件。") }
        var skipped = 0
        var locks: [UInt32: String]?
        var elapsed = 0
        func stop(_ status: String, _ tick: UInt32?, matched: Bool = false) -> RTOSScanResult {
            let result = RTOSScanResult(rule: rule,threshold: threshold,elapsedMS: elapsed,
                                        skipped: skipped,tick: tick,matched: matched,status: status)
            lastRTOSScan = result
            return result
        }
        for step in 0...RTOSScanResult.maximum {
            if step > 0 {
                try advance(milliseconds: RTOSScanResult.strideMS)
                elapsed += RTOSScanResult.strideMS
            }
            let sample: RTOSSnapshot
            do { sample = try rtosSnapshot(includeDiagnosis: true) }
            catch RTOSCaptureError.switching {
                skipped += 1
                if step == 0 || step == RTOSScanResult.maximum {
                    return stop("内核正在切换，请推进 1 ms 后重试",nil)
                }
                continue
            } catch { return stop(error.localizedDescription,nil) }
            guard sample.current != nil, let report = sample.diagnosis else {
                return stop("等待调度器启动",sample.tick)
            }
            // 同一地址被重新用作另一把锁时，不能把旧锁消失当成争用已解除。
            let mutexes = (sample.syncReport?.objects ?? []).filter { $0.kind.contains("互斥锁") }
            let signatures = Dictionary(mutexes.map { ($0.id, $0.kind + "/" + $0.name) },
                                        uniquingKeysWith: { first, _ in first })
            let visible = Set(signatures.keys)
            if !rule.requiresHeap {
                if let locks, locks != signatures { return stop("可见锁集合改变，已中止检查",sample.tick) }
                locks = signatures
            }
            guard let hit = rule.matches(report,threshold: threshold,locks: visible) else {
                return stop(rule.requiresHeap ? "无法验证堆数据或阈值" : "缺少完整的互斥锁快照",sample.tick)
            }
            if hit {
                if step == 0 && rule == .resolved { return stop("起点没有可见的锁争用",sample.tick) }
                return stop("命中条件",sample.tick,matched: true)
            }
            if step == RTOSScanResult.maximum { return stop("达到检查上限，未命中",sample.tick) }
        }
        return stop("本次检查已结束",nil)
    }
}

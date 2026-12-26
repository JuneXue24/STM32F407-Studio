#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

// MARK: - v0.41.3 自动测量与实验报告（只读导出、去私有路径、四类异常分呈与确定性一致）

/// 支持自动测量与期望区间比对的指标类型，自带明确计算公式与单位。
public enum MeasurementMetricKind: String, CaseIterable, Codable, Equatable, Sendable {
    case minVolts = "min_volts"
    case maxVolts = "max_volts"
    case peakToPeakVolts = "peak_to_peak_volts"
    case meanVolts = "mean_volts"
    case totalRMSVolts = "total_rms_volts"
    case acRMSVolts = "ac_rms_volts"
    case frequencyHz = "frequency_hz"
    case periodNS = "period_ns"
    case dutyCyclePercent = "duty_cycle_percent"
    case highPulseNS = "high_pulse_ns"

    public var title: String {
        switch self {
        case .minVolts: return "最小值"
        case .maxVolts: return "最大值"
        case .peakToPeakVolts: return "峰峰值"
        case .meanVolts: return "均值"
        case .totalRMSVolts: return "总 RMS (AC+DC)"
        case .acRMSVolts: return "交流 RMS (AC)"
        case .frequencyHz: return "频率"
        case .periodNS: return "周期"
        case .dutyCyclePercent: return "占空比"
        case .highPulseNS: return "高电平脉宽"
        }
    }

    public var unit: String {
        switch self {
        case .minVolts, .maxVolts, .peakToPeakVolts, .meanVolts, .totalRMSVolts, .acRMSVolts:
            return "V"
        case .frequencyHz: return "Hz"
        case .periodNS, .highPulseNS: return "ns"
        case .dutyCyclePercent: return "%"
        }
    }

    public var formula: String {
        switch self {
        case .minVolts: return "V_min = min_{t in W} v(t)"
        case .maxVolts: return "V_max = max_{t in W} v(t)"
        case .peakToPeakVolts: return "V_pp = V_max - V_min"
        case .meanVolts: return "V_mean = (1/T) * integral_W v(t) dt"
        case .totalRMSVolts: return "V_rms = sqrt((1/T) * integral_W v(t)^2 dt)"
        case .acRMSVolts: return "V_ac_rms = sqrt(max(0, V_rms^2 - V_mean^2))"
        case .frequencyHz: return "f = 1e9 / T_period_ns"
        case .periodNS: return "T_period_ns = t_rise[k+1] - t_rise[k]"
        case .dutyCyclePercent: return "Duty = (t_high_ns / T_period_ns) * 100%"
        case .highPulseNS: return "t_high_ns = t_fall - t_rise"
        }
    }
}

/// 单项自动测量结果的显式判定状态：明确分别呈现缺少通道、信号截断、超出容差与无法计算。
public enum MeasurementEvaluationStatus: String, CaseIterable, Codable, Equatable, Sendable {
    case pass = "pass"
    case missingChannel = "missing_channel"
    case signalTruncated = "signal_truncated"
    case outOfTolerance = "out_of_tolerance"
    case notComputable = "not_computable"

    public var title: String {
        switch self {
        case .pass: return "通过"
        case .missingChannel: return "缺少通道"
        case .signalTruncated: return "信号截断"
        case .outOfTolerance: return "超出容差"
        case .notComputable: return "无法计算"
        }
    }
}

/// 单项期望测量规则。
public struct MeasurementExpectation: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let sourceID: Int
    public let sourceName: String
    public let metric: MeasurementMetricKind
    public let minExpected: Double?
    public let maxExpected: Double?
    public let probeAttenuation: Double

    public init(
        id: String,
        label: String,
        sourceID: Int,
        sourceName: String,
        metric: MeasurementMetricKind,
        minExpected: Double? = nil,
        maxExpected: Double? = nil,
        probeAttenuation: Double = 1.0
    ) {
        self.id = id
        self.label = label
        self.sourceID = sourceID
        self.sourceName = sourceName
        self.metric = metric
        self.minExpected = minExpected
        self.maxExpected = maxExpected
        self.probeAttenuation = (probeAttenuation.isFinite && probeAttenuation > 0) ? probeAttenuation : 1.0
    }

    public var expectedRangeText: String {
        let u = metric.unit
        switch (minExpected, maxExpected) {
        case let (lo?, hi?):
            return String(format: "[%.4g, %.4g] %@", lo, hi, u)
        case let (lo?, nil):
            return String(format: ">= %.4g %@", lo, u)
        case let (nil, hi?):
            return String(format: "<= %.4g %@", hi, u)
        case (nil, nil):
            return "仅观测（无容差上下限）"
        }
    }
}

/// 报告中的单条自动测量行。
public struct ExperimentMeasurementRow: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let sourceID: Int
    public let sourceName: String
    public let metric: MeasurementMetricKind
    public let formula: String
    public let unit: String
    public let expectedRangeText: String
    public let minExpected: Double?
    public let maxExpected: Double?
    public let measuredValue: Double?
    public let measuredText: String
    public let status: MeasurementEvaluationStatus
    public let detail: String
}

/// 固件摘要（默认自动去除本机私有路径）。
public struct ExperimentFirmwareSummary: Codable, Equatable, Sendable {
    public let firmwareName: String
    public let sha256: String
    public let boardName: String
    public let buildNote: String

    public init(
        firmwareName: String,
        sha256: String,
        boardName: String = "STM32F407VET6",
        buildNote: String = ""
    ) {
        self.firmwareName = firmwareName
        self.sha256 = sha256
        self.boardName = boardName
        self.buildNote = buildNote
    }
}

/// 报告中的接线说明项。
public struct ExperimentWiringItem: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let netName: String
    public let endpoints: [String]
    public let note: String

    public init(id: String, netName: String, endpoints: [String], note: String = "") {
        self.id = id
        self.netName = netName
        self.endpoints = endpoints
        self.note = note
    }
}

/// 报告中的外部输入/激励说明项。
public struct ExperimentInputItem: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let valueText: String
    public let unit: String
    public let note: String

    public init(id: String, name: String, valueText: String, unit: String = "", note: String = "") {
        self.id = id
        self.name = name
        self.valueText = valueText
        self.unit = unit
        self.note = note
    }
}

/// 报告中的触发条件摘要。
public struct ExperimentTriggerSummary: Codable, Equatable, Sendable {
    public let mode: String
    public let source: String
    public let condition: String
    public let preTriggerText: String
    public let triggerTimeNS: Int64?
    public let masterTriggerEventID: UInt64?

    public init(
        mode: String,
        source: String,
        condition: String,
        preTriggerText: String,
        triggerTimeNS: Int64? = nil,
        masterTriggerEventID: UInt64? = nil
    ) {
        self.mode = mode
        self.source = source
        self.condition = condition
        self.preTriggerText = preTriggerText
        self.triggerTimeNS = triggerTimeNS
        self.masterTriggerEventID = masterTriggerEventID
    }
}

/// 报告中的异常项（显式按四类测量异常归类呈现）。
public struct ExperimentAnomalyItem: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let category: MeasurementEvaluationStatus
    public let sourceName: String
    public let summary: String
    public let detail: String
}

/// 证据文件链接（默认去本机私有路径，仅保留相对路径或文件名 + SHA-256）。
public struct ExperimentEvidenceLink: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let kind: String
    public let label: String
    public let path: String
    public let sha256: String?

    public init(id: String, kind: String, label: String, path: String, sha256: String? = nil) {
        self.id = id
        self.kind = kind
        self.label = label
        self.path = path
        self.sha256 = sha256
    }
}

/// 报告可变元数据（仅生成时间等非确定性字段放在此处，与核心内容严格分离）。
public struct ExperimentReportMetadata: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public let generatedAtISO8601: String
    public let privatePathsStripped: Bool
    public let readOnlyExportNote: String

    public init(
        schemaVersion: String = "1.0",
        generatedAtISO8601: String = ISO8601DateFormatter().string(from: Date()),
        privatePathsStripped: Bool = true,
        readOnlyExportNote: String = "只读导出：未推进 MCU，未修改原始捕获数据"
    ) {
        self.schemaVersion = schemaVersion
        self.generatedAtISO8601 = generatedAtISO8601
        self.privatePathsStripped = privatePathsStripped
        self.readOnlyExportNote = readOnlyExportNote
    }
}

/// 报告确定性主体：同一捕获在相同配置下连续导出，本结构及其规范化序列化结果必须逐字节一致。
public struct ExperimentReportBody: Codable, Equatable, Sendable {
    public let title: String
    public let captureDigestSHA256: String
    public let captureStartNS: Int64
    public let captureEndNS: Int64
    public let captureEventCount: Int
    public let firmware: ExperimentFirmwareSummary
    public let wiring: [ExperimentWiringItem]
    public let inputs: [ExperimentInputItem]
    public let trigger: ExperimentTriggerSummary
    public let measurements: [ExperimentMeasurementRow]
    public let anomalies: [ExperimentAnomalyItem]
    public let evidenceLinks: [ExperimentEvidenceLink]
    public let statusCounts: [String: Int]
}

/// 完整实验报告对象（可渲染可读 Markdown 与机器可读 JSON）。
public struct ExperimentReport: Codable, Equatable, Sendable {
    public let metadata: ExperimentReportMetadata
    public let body: ExperimentReportBody

    public init(metadata: ExperimentReportMetadata, body: ExperimentReportBody) {
        self.metadata = metadata
        self.body = body
    }

    /// 导出机器可读 JSON（键排序，便于机器解析与回归比对）。
    public func renderJSON(includeMetadata: Bool = true) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if includeMetadata {
            return try encoder.encode(self)
        }
        return try encoder.encode(body)
    }

    /// 导出不含生成时间的规范化 JSON（同一捕获连续导出应逐字节一致）。
    public func canonicalJSONData() throws -> Data {
        try renderJSON(includeMetadata: false)
    }

    /// 导出可读 Markdown 实验报告。
    public func renderMarkdown(includeGeneratedTimestamp: Bool = true) -> String {
        var lines: [String] = []
        lines.append("# \(body.title)")
        lines.append("")
        if includeGeneratedTimestamp {
            lines.append("- 生成时间：\(metadata.generatedAtISO8601)")
        }
        lines.append("- 报告格式版本：v\(metadata.schemaVersion)")
        lines.append("- 导出性质：\(metadata.readOnlyExportNote)")
        lines.append("- 私有路径脱敏：\(metadata.privatePathsStripped ? "已启用（已去除本机绝对路径）" : "未启用")")
        lines.append("- 捕获事件摘要 (SHA-256)：`\(body.captureDigestSHA256)`（共 \(body.captureEventCount) 条，区间 `\(body.captureStartNS)` – `\(body.captureEndNS)` ns）")
        lines.append("")

        // 1. 固件摘要
        lines.append("## 1. 固件摘要")
        lines.append("")
        lines.append("| 项目 | 内容 |")
        lines.append("| --- | --- |")
        lines.append("| 固件文件 | `\(body.firmware.firmwareName)` |")
        lines.append("| 目标板型 | \(body.firmware.boardName) |")
        lines.append("| SHA-256 | `\(body.firmware.sha256.isEmpty ? "未提供" : body.firmware.sha256)` |")
        if !body.firmware.buildNote.isEmpty {
            lines.append("| 构建说明 | \(body.firmware.buildNote) |")
        }
        lines.append("")

        // 2. 接线
        lines.append("## 2. 接线")
        lines.append("")
        if body.wiring.isEmpty {
            lines.append("（无显式接线记录）")
        } else {
            lines.append("| 网络 | 端点 | 说明 |")
            lines.append("| --- | --- | --- |")
            for w in body.wiring {
                lines.append("| \(w.netName) | \(w.endpoints.joined(separator: " ↔ ")) | \(w.note.isEmpty ? "-" : w.note) |")
            }
        }
        lines.append("")

        // 3. 输入与激励
        lines.append("## 3. 输入")
        lines.append("")
        if body.inputs.isEmpty {
            lines.append("（无外部输入记录）")
        } else {
            lines.append("| 输入项 | 设定值 | 说明 |")
            lines.append("| --- | --- | --- |")
            for item in body.inputs {
                let val = item.unit.isEmpty ? item.valueText : "\(item.valueText) \(item.unit)"
                lines.append("| \(item.name) | \(val) | \(item.note.isEmpty ? "-" : item.note) |")
            }
        }
        lines.append("")

        // 4. 触发条件
        lines.append("## 4. 触发条件")
        lines.append("")
        lines.append("- 模式：\(body.trigger.mode)")
        lines.append("- 触发源：\(body.trigger.source)")
        lines.append("- 条件：\(body.trigger.condition)")
        lines.append("- 预触发：\(body.trigger.preTriggerText)")
        if let t = body.trigger.triggerTimeNS {
            lines.append("- 触发时刻：`\(t) ns`")
        }
        if let eid = body.trigger.masterTriggerEventID {
            lines.append("- 主触发事件 ID：`#\(eid)`")
        }
        lines.append("")

        // 5. 自动测量、公式与期望区间
        lines.append("## 5. 自动测量与期望区间")
        lines.append("")
        if body.measurements.isEmpty {
            lines.append("（未配置自动测量项）")
        } else {
            lines.append("| 测量项 | 通道 | 公式 | 期望区间 | 实测值 | 状态 | 说明 |")
            lines.append("| --- | --- | --- | --- | --- | --- | --- |")
            for row in body.measurements {
                lines.append("| \(row.label) | \(row.sourceName) | `\(row.formula)` | \(row.expectedRangeText) | \(row.measuredText) | \(row.status.title) | \(row.detail) |")
            }
        }
        lines.append("")

        // 6. 异常分类呈现（严格区分缺少通道、信号截断、超出容差、无法计算）
        lines.append("## 6. 异常汇总")
        lines.append("")
        let anomalyCategories: [MeasurementEvaluationStatus] = [
            .missingChannel, .signalTruncated, .outOfTolerance, .notComputable
        ]
        if body.anomalies.isEmpty {
            lines.append("无异常：全部测量项均满足期望区间且信号完整。")
        } else {
            for cat in anomalyCategories {
                let matched = body.anomalies.filter { $0.category == cat }
                guard !matched.isEmpty else { continue }
                lines.append("### \(cat.title)（\(matched.count) 项）")
                lines.append("")
                for item in matched {
                    lines.append("- **\(item.sourceName)**：\(item.summary) — \(item.detail)")
                }
                lines.append("")
            }
        }

        // 7. 证据链接
        lines.append("## 7. 证据链接")
        lines.append("")
        if body.evidenceLinks.isEmpty {
            lines.append("（未附带外部证据文件）")
        } else {
            lines.append("| 类型 | 证据项 | 链接 | SHA-256 |")
            lines.append("| --- | --- | --- | --- |")
            for ev in body.evidenceLinks {
                let digestText = ev.sha256.map { "`\(String($0.prefix(16)))…`" } ?? "-"
                lines.append("| \(ev.kind.uppercased()) | \(ev.label) | [\(ev.path)](\(ev.path)) | \(digestText) |")
            }
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }
}

// MARK: - 本机私有路径脱敏工具

public enum ReportPathSanitizer {
    /// 去除字符串中的本机私有绝对路径（macOS `/Users/...`、`/private/var/...`、Linux `/home/...`、Windows `C:\Users\...`），
    /// 仅保留末尾文件名，避免导出报告泄露开发者本机目录结构。
    public static func sanitize(_ text: String, stripPrivatePaths: Bool = true) -> String {
        guard stripPrivatePaths, !text.isEmpty else { return text }
        let patterns = [
            #"(/Users/[^\s`"'<>|)\]]+)"#,
            #"(/home/[^\s`"'<>|)\]]+)"#,
            #"(/private/(?:var|tmp)/[^\s`"'<>|)\]]+)"#,
            #"(/var/folders/[^\s`"'<>|)\]]+)"#,
            #"([A-Za-z]:\\Users\\[^\s`"'<>|)\]]+)"#
        ]
        var result = text
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let ns = result as NSString
            let matches = regex.matches(in: result, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() {
                let rawPath = ns.substring(with: match.range)
                let normalized = rawPath.replacingOccurrences(of: "\\", with: "/")
                let leaf = normalized.split(separator: "/").last.map(String.init) ?? "redacted-file"
                result = (result as NSString).replacingCharacters(in: match.range, with: leaf)
            }
        }
        return result
    }

    /// 将证据文件 URL 转为安全的相对路径（优先相对报告目录）或纯文件名。
    public static func sanitizeURL(_ url: URL, relativeTo reportDir: URL? = nil, stripPrivatePaths: Bool = true) -> String {
        let resolved = url.standardizedFileURL.path
        if let reportDir {
            let base = reportDir.standardizedFileURL.path
            let prefix = base.hasSuffix("/") ? base : (base + "/")
            if resolved.hasPrefix(prefix) {
                return String(resolved.dropFirst(prefix.count))
            }
        }
        if stripPrivatePaths {
            return url.lastPathComponent
        }
        return resolved
    }
}

// MARK: - 自动测量与实验报告构建器（严格只读，绝不推进 MCU 或修改原捕获）

public enum ExperimentReportBuilder {
    public static func build(
        title: String,
        frame: TraceFrame,
        sources: [TraceSource],
        expectations: [MeasurementExpectation],
        firmware: ExperimentFirmwareSummary,
        wiring: [ExperimentWiringItem] = [],
        inputs: [ExperimentInputItem] = [],
        trigger: ExperimentTriggerSummary,
        evidenceLinks: [ExperimentEvidenceLink] = [],
        bundleTruncated: Bool = false,
        stripPrivatePaths: Bool = true,
        generatedAt: Date = Date()
    ) -> ExperimentReport {
        let digest = CaptureBundleWriter.eventDigestSHA256(events: frame.events)
        let sourceByID = Dictionary(uniqueKeysWithValues: sources.map { ($0.id, $0) })

        var rows: [ExperimentMeasurementRow] = []
        var anomalies: [ExperimentAnomalyItem] = []
        var counts: [MeasurementEvaluationStatus: Int] = [:]
        for st in MeasurementEvaluationStatus.allCases { counts[st] = 0 }

        for exp in expectations {
            // 1. 检查通道是否存在
            guard let source = sourceByID[exp.sourceID] else {
                let row = ExperimentMeasurementRow(
                    id: exp.id,
                    label: exp.label,
                    sourceID: exp.sourceID,
                    sourceName: exp.sourceName,
                    metric: exp.metric,
                    formula: exp.metric.formula,
                    unit: exp.metric.unit,
                    expectedRangeText: exp.expectedRangeText,
                    minExpected: exp.minExpected,
                    maxExpected: exp.maxExpected,
                    measuredValue: nil,
                    measuredText: "缺失",
                    status: .missingChannel,
                    detail: "当前捕获未包含通道 \(exp.sourceName) (ID=\(exp.sourceID))"
                )
                rows.append(row)
                counts[.missingChannel, default: 0] += 1
                anomalies.append(ExperimentAnomalyItem(
                    id: "anom-\(exp.id)",
                    category: .missingChannel,
                    sourceName: exp.sourceName,
                    summary: "\(exp.label) 缺少目标通道",
                    detail: row.detail
                ))
                continue
            }

            // 2. 只读执行示波器 2.0 统一区间加权测量
            let meas = frame.measureScope(source, probeAttenuation: exp.probeAttenuation)
            let value = extractMetric(exp.metric, from: meas)
            let measuredText = value.map { String(format: "%.4g %@", $0, exp.metric.unit) } ?? "不可用"

            // 3. 信号截断检查（文件尾部截断、前段覆盖或预览省略）
            if bundleTruncated || !meas.integrity.isComplete {
                let reasonText = bundleTruncated
                    ? "捕获文件尾部截断，仅含部分完整块，测量结果不可作为完整窗口依据"
                    : meas.integrity.summary
                let row = ExperimentMeasurementRow(
                    id: exp.id,
                    label: exp.label,
                    sourceID: exp.sourceID,
                    sourceName: exp.sourceName,
                    metric: exp.metric,
                    formula: exp.metric.formula,
                    unit: exp.metric.unit,
                    expectedRangeText: exp.expectedRangeText,
                    minExpected: exp.minExpected,
                    maxExpected: exp.maxExpected,
                    measuredValue: value,
                    measuredText: measuredText,
                    status: .signalTruncated,
                    detail: reasonText
                )
                rows.append(row)
                counts[.signalTruncated, default: 0] += 1
                anomalies.append(ExperimentAnomalyItem(
                    id: "anom-\(exp.id)",
                    category: .signalTruncated,
                    sourceName: exp.sourceName,
                    summary: "\(exp.label) 信号截断或不完整",
                    detail: reasonText
                ))
                continue
            }

            // 4. 无法计算检查（例如直流/单脉冲求周期或频率，或通道无有效样本）
            guard let v = value, v.isFinite else {
                let reason = meas.periodUnavailableReason ?? "通道样本不足或波形形态不支持计算「\(exp.metric.title)」"
                let row = ExperimentMeasurementRow(
                    id: exp.id,
                    label: exp.label,
                    sourceID: exp.sourceID,
                    sourceName: exp.sourceName,
                    metric: exp.metric,
                    formula: exp.metric.formula,
                    unit: exp.metric.unit,
                    expectedRangeText: exp.expectedRangeText,
                    minExpected: exp.minExpected,
                    maxExpected: exp.maxExpected,
                    measuredValue: nil,
                    measuredText: "无法计算",
                    status: .notComputable,
                    detail: reason
                )
                rows.append(row)
                counts[.notComputable, default: 0] += 1
                anomalies.append(ExperimentAnomalyItem(
                    id: "anom-\(exp.id)",
                    category: .notComputable,
                    sourceName: exp.sourceName,
                    summary: "\(exp.label) 无法计算",
                    detail: reason
                ))
                continue
            }

            // 5. 期望区间容差判定
            let belowMin = exp.minExpected.map { v < $0 } ?? false
            let aboveMax = exp.maxExpected.map { v > $0 } ?? false
            if belowMin || aboveMax {
                let detail = "实测 \(measuredText) 超出期望区间 \(exp.expectedRangeText)"
                let row = ExperimentMeasurementRow(
                    id: exp.id,
                    label: exp.label,
                    sourceID: exp.sourceID,
                    sourceName: exp.sourceName,
                    metric: exp.metric,
                    formula: exp.metric.formula,
                    unit: exp.metric.unit,
                    expectedRangeText: exp.expectedRangeText,
                    minExpected: exp.minExpected,
                    maxExpected: exp.maxExpected,
                    measuredValue: v,
                    measuredText: measuredText,
                    status: .outOfTolerance,
                    detail: detail
                )
                rows.append(row)
                counts[.outOfTolerance, default: 0] += 1
                anomalies.append(ExperimentAnomalyItem(
                    id: "anom-\(exp.id)",
                    category: .outOfTolerance,
                    sourceName: exp.sourceName,
                    summary: "\(exp.label) 超出容差",
                    detail: detail
                ))
            } else {
                let row = ExperimentMeasurementRow(
                    id: exp.id,
                    label: exp.label,
                    sourceID: exp.sourceID,
                    sourceName: exp.sourceName,
                    metric: exp.metric,
                    formula: exp.metric.formula,
                    unit: exp.metric.unit,
                    expectedRangeText: exp.expectedRangeText,
                    minExpected: exp.minExpected,
                    maxExpected: exp.maxExpected,
                    measuredValue: v,
                    measuredText: measuredText,
                    status: .pass,
                    detail: "满足期望区间"
                )
                rows.append(row)
                counts[.pass, default: 0] += 1
            }
        }

        // 脱敏固件、接线、输入、触发与证据链接中的本机私有路径
        let cleanFirmware = ExperimentFirmwareSummary(
            firmwareName: ReportPathSanitizer.sanitize(firmware.firmwareName, stripPrivatePaths: stripPrivatePaths),
            sha256: firmware.sha256,
            boardName: firmware.boardName,
            buildNote: ReportPathSanitizer.sanitize(firmware.buildNote, stripPrivatePaths: stripPrivatePaths)
        )
        let cleanWiring = wiring.map {
            ExperimentWiringItem(
                id: $0.id,
                netName: $0.netName,
                endpoints: $0.endpoints,
                note: ReportPathSanitizer.sanitize($0.note, stripPrivatePaths: stripPrivatePaths)
            )
        }
        let cleanInputs = inputs.map {
            ExperimentInputItem(
                id: $0.id,
                name: $0.name,
                valueText: ReportPathSanitizer.sanitize($0.valueText, stripPrivatePaths: stripPrivatePaths),
                unit: $0.unit,
                note: ReportPathSanitizer.sanitize($0.note, stripPrivatePaths: stripPrivatePaths)
            )
        }
        let cleanEvidence = evidenceLinks.map {
            ExperimentEvidenceLink(
                id: $0.id,
                kind: $0.kind,
                label: $0.label,
                path: ReportPathSanitizer.sanitize($0.path, stripPrivatePaths: stripPrivatePaths),
                sha256: $0.sha256
            )
        }

        var statusCountsMap: [String: Int] = [:]
        for st in MeasurementEvaluationStatus.allCases {
            statusCountsMap[st.rawValue] = counts[st] ?? 0
        }

        let body = ExperimentReportBody(
            title: title,
            captureDigestSHA256: digest,
            captureStartNS: frame.start,
            captureEndNS: frame.end,
            captureEventCount: frame.events.count,
            firmware: cleanFirmware,
            wiring: cleanWiring,
            inputs: cleanInputs,
            trigger: trigger,
            measurements: rows,
            anomalies: anomalies,
            evidenceLinks: cleanEvidence,
            statusCounts: statusCountsMap
        )
        let metadata = ExperimentReportMetadata(
            generatedAtISO8601: ISO8601DateFormatter().string(from: generatedAt),
            privatePathsStripped: stripPrivatePaths
        )
        return ExperimentReport(metadata: metadata, body: body)
    }

    private static func extractMetric(_ kind: MeasurementMetricKind, from m: ScopeMeasurement) -> Double? {
        switch kind {
        case .minVolts: return m.minVolts
        case .maxVolts: return m.maxVolts
        case .peakToPeakVolts: return m.peakToPeakVolts
        case .meanVolts: return m.meanVolts
        case .totalRMSVolts: return m.totalRMSVolts
        case .acRMSVolts: return m.acRMSVolts
        case .frequencyHz: return m.frequencyHz
        case .periodNS: return m.periodNS.map(Double.init)
        case .dutyCyclePercent: return m.dutyCycle.map { $0 * 100.0 }
        case .highPulseNS: return m.highPulseNS.map(Double.init)
        }
    }
}

// MARK: - 报告与证据套件原子落盘器（复用 CSV / VCD / PNG / 捕获包，绝不修改原捕获）

public struct ExportedExperimentReportFiles: Equatable, Sendable {
    public let markdownURL: URL
    public let jsonURL: URL
    public let csvURL: URL?
    public let vcdURL: URL?
    public let pngURL: URL?
    public let report: ExperimentReport
}

public enum ExperimentReportExporter {
    /// 导出完整实验报告套件（Markdown + JSON + 可选 CSV/VCD/PNG 证据），全部原子写盘且只读不推进 MCU。
    @discardableResult
    public static func exportSuite(
        title: String,
        frame: TraceFrame,
        sources: [TraceSource],
        expectations: [MeasurementExpectation],
        firmware: ExperimentFirmwareSummary,
        wiring: [ExperimentWiringItem] = [],
        inputs: [ExperimentInputItem] = [],
        trigger: ExperimentTriggerSummary,
        bundleTruncated: Bool = false,
        stripPrivatePaths: Bool = true,
        includeCSV: Bool = true,
        includeVCD: Bool = true,
        pngData: Data? = nil,
        extraEvidenceLinks: [ExperimentEvidenceLink] = [],
        toDirectory dir: URL,
        baseName: String = "experiment-report",
        generatedAt: Date = Date()
    ) throws -> ExportedExperimentReportFiles {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var evidence = extraEvidenceLinks
        var csvURL: URL?
        var vcdURL: URL?
        var pngURL: URL?

        if includeCSV {
            let url = dir.appendingPathComponent("\(baseName).csv")
            try TraceArchive.exportFrame(frame, format: .csv, sources: sources, to: url)
            let hash = try FatFsValidator.fileSHA256(url: url)
            csvURL = url
            evidence.append(ExperimentEvidenceLink(
                id: "ev-csv",
                kind: "csv",
                label: "波形原始数据 (CSV)",
                path: ReportPathSanitizer.sanitizeURL(url, relativeTo: dir, stripPrivatePaths: stripPrivatePaths),
                sha256: hash
            ))
        }

        if includeVCD && sources.contains(where: \.isDigital) {
            let url = dir.appendingPathComponent("\(baseName).vcd")
            try TraceArchive.exportFrame(frame, format: .vcd, sources: sources, to: url)
            let hash = try FatFsValidator.fileSHA256(url: url)
            vcdURL = url
            evidence.append(ExperimentEvidenceLink(
                id: "ev-vcd",
                kind: "vcd",
                label: "数字时序波形 (VCD)",
                path: ReportPathSanitizer.sanitizeURL(url, relativeTo: dir, stripPrivatePaths: stripPrivatePaths),
                sha256: hash
            ))
        }

        if let pngData, !pngData.isEmpty {
            let url = dir.appendingPathComponent("\(baseName).png")
            try atomicWrite(pngData, to: url)
            let hash = try FatFsValidator.fileSHA256(url: url)
            pngURL = url
            evidence.append(ExperimentEvidenceLink(
                id: "ev-png",
                kind: "png",
                label: "仪器视图截图 (PNG)",
                path: ReportPathSanitizer.sanitizeURL(url, relativeTo: dir, stripPrivatePaths: stripPrivatePaths),
                sha256: hash
            ))
        }

        let report = ExperimentReportBuilder.build(
            title: title,
            frame: frame,
            sources: sources,
            expectations: expectations,
            firmware: firmware,
            wiring: wiring,
            inputs: inputs,
            trigger: trigger,
            evidenceLinks: evidence,
            bundleTruncated: bundleTruncated,
            stripPrivatePaths: stripPrivatePaths,
            generatedAt: generatedAt
        )

        let mdURL = dir.appendingPathComponent("\(baseName).md")
        let jsonURL = dir.appendingPathComponent("\(baseName).json")
        try atomicWrite(Data(report.renderMarkdown().utf8), to: mdURL)
        try atomicWrite(try report.renderJSON(), to: jsonURL)

        return ExportedExperimentReportFiles(
            markdownURL: mdURL,
            jsonURL: jsonURL,
            csvURL: csvURL,
            vcdURL: vcdURL,
            pngURL: pngURL,
            report: report
        )
    }

    private static func atomicWrite(_ data: Data, to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        let temp = dir.appendingPathComponent(".\(url.lastPathComponent)-\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: temp) }
        try data.write(to: temp, options: .atomic)
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            try fm.replaceStagedItem(at: url, with: temp)
        } else {
            try fm.moveItem(at: temp, to: url)
        }
    }
}

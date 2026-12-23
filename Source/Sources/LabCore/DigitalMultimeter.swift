import Foundation

// MARK: - 虚拟数字万用表（Phase 13 · v0.40.3）

/// 虚拟数字万用表测量模式。
public enum DMMMeasurementMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case dcVoltage = "dc_voltage"
    case dcCurrent = "dc_current"
    case rmsVoltage = "rms_voltage"
    case resistance = "resistance"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .dcVoltage: return "直流电压 (DC V)"
        case .dcCurrent: return "直流电流 (DC A)"
        case .rmsVoltage: return "窗口有效值 (RMS V)"
        case .resistance: return "电阻 (Ω)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .dcVoltage: return "DC V"
        case .dcCurrent: return "DC A"
        case .rmsVoltage: return "RMS V"
        case .resistance: return "Ω"
        }
    }

    public var baseUnit: String {
        switch self {
        case .dcVoltage, .rmsVoltage: return "V"
        case .dcCurrent: return "A"
        case .resistance: return "Ω"
        }
    }
}

/// 采样窗口 RMS 耦合方式。
public enum DMMRMSCoupling: String, CaseIterable, Codable, Identifiable, Sendable {
    /// 总有效值（AC + DC，按真实采样时间加权）。
    case totalACDC = "total_ac_dc"
    /// 交流有效值（去直流分量，按真实采样时间加权）。
    case acOnly = "ac_only"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .totalACDC: return "AC+DC 总 RMS"
        case .acOnly: return "AC 交流 RMS"
        }
    }
}

/// 万用表量程配置（支持自动量程与固定量程，便于明确检出超量程 OL）。
public enum DMMRange: Equatable, Codable, Sendable {
    case auto
    /// 固定量程上限（使用对应模式的基准单位：V、A 或 Ω）。
    case manual(maxMagnitude: Double)

    public func effectiveLimit(for mode: DMMMeasurementMode) -> Double {
        switch self {
        case .auto:
            switch mode {
            case .dcVoltage, .rmsVoltage: return 60.0
            case .dcCurrent: return 32.0
            case .resistance: return 100_000_000.0
            }
        case .manual(let maxMagnitude):
            return max(1e-9, maxMagnitude)
        }
    }

    public func label(for mode: DMMMeasurementMode) -> String {
        switch self {
        case .auto:
            return "自动"
        case .manual(let limit):
            return DMMFormatter.formatMagnitude(limit, unit: mode.baseUnit)
        }
    }
}

/// 万用表读数状态：严格区分有效读数、悬空、超量程、参考点缺失、不支持与无可解电路。
/// 除 `.valid` 外，读数数值严格为 `nil`，绝不默认显示 `0 Ω` 或 `0 A`。
public enum DMMReadingStatus: Equatable, Sendable {
    case valid
    case floating(reason: String)
    case overRange(limit: Double, unit: String, actualMagnitude: Double)
    case missingReference(reason: String)
    case unsupported(reason: String)
    case noSolvableCircuit(reason: String)

    public var isValid: Bool {
        if case .valid = self { return true }
        return false
    }

    public var badge: String {
        switch self {
        case .valid: return "OK"
        case .floating: return "悬空 (OPEN)"
        case .overRange: return "超量程 (OL)"
        case .missingReference: return "参考点缺失 (NO REF)"
        case .unsupported: return "不支持 (UNSUP)"
        case .noSolvableCircuit: return "无可解电路"
        }
    }

    public var shortDisplay: String {
        switch self {
        case .valid: return "OK"
        case .floating: return "OPEN"
        case .overRange: return "OL"
        case .missingReference: return "NO REF"
        case .unsupported: return "UNSUP"
        case .noSolvableCircuit: return "NO CIRCUIT"
        }
    }

    public var detail: String {
        switch self {
        case .valid:
            return "测量有效"
        case .floating(let reason):
            return reason
        case .overRange(let limit, let unit, let actual):
            return "测得幅值 \(DMMFormatter.formatMagnitude(actual, unit: unit)) 超出当前量程上限 \(DMMFormatter.formatMagnitude(limit, unit: unit))"
        case .missingReference(let reason):
            return reason
        case .unsupported(let reason):
            return reason
        case .noSolvableCircuit(let reason):
            return reason
        }
    }
}

/// 红/黑表笔探头连接对。红表笔为正极（+），黑表笔为公共端（COM / -）。
public struct DMMProbePair: Equatable, Codable, Sendable {
    public var redNodeID: String?
    public var blackNodeID: String?

    public init(redNodeID: String?, blackNodeID: String?) {
        self.redNodeID = redNodeID
        self.blackNodeID = blackNodeID
    }

    /// 交换红黑表笔；电压与电流读数符号随之反向，无源电阻幅值不变。
    public func swapped() -> DMMProbePair {
        DMMProbePair(redNodeID: blackNodeID, blackNodeID: redNodeID)
    }
}

/// 虚拟电路中的可测节点（仅记录模型实际提供的电位与参考域）。
public struct DMMNode: Equatable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let referenceDomain: String
    /// 相对本参考域基准的直流电位（V）；nil 表示节点悬空或未上电开路。
    public let dcVoltageVolts: Double?
    public let isFloating: Bool
    public let sourceDescription: String

    public init(
        id: String,
        label: String,
        referenceDomain: String = "GND",
        dcVoltageVolts: Double?,
        isFloating: Bool = false,
        sourceDescription: String = ""
    ) {
        self.id = id
        self.label = label
        self.referenceDomain = referenceDomain
        self.dcVoltageVolts = isFloating ? nil : dcVoltageVolts
        self.isFloating = isFloating || dcVoltageVolts == nil
        self.sourceDescription = sourceDescription
    }
}

/// 明确的电流测量支路：电流表须串联接入指定支路（正端 → 负端为正方向）。
public struct DMMCurrentBranch: Equatable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let positiveNodeID: String
    public let negativeNodeID: String
    /// 支路正向电流（A）：由 positiveNodeID 流向 negativeNodeID 为正，反向为负。
    public let currentAmps: Double
    public let referenceDomain: String
    public let isOpenCircuit: Bool
    public let sourceDescription: String

    public init(
        id: String,
        label: String,
        positiveNodeID: String,
        negativeNodeID: String,
        currentAmps: Double,
        referenceDomain: String = "GND",
        isOpenCircuit: Bool = false,
        sourceDescription: String = ""
    ) {
        self.id = id
        self.label = label
        self.positiveNodeID = positiveNodeID
        self.negativeNodeID = negativeNodeID
        self.currentAmps = currentAmps
        self.referenceDomain = referenceDomain
        self.isOpenCircuit = isOpenCircuit
        self.sourceDescription = sourceDescription
    }
}

/// 无源电阻网络中的单个电阻支路。
public struct DMMPassiveResistor: Equatable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let nodeA: String
    public let nodeB: String
    public let resistanceOhm: Double

    public init(id: String, label: String, nodeA: String, nodeB: String, resistanceOhm: Double) {
        self.id = id
        self.label = label
        self.nodeA = nodeA
        self.nodeB = nodeB
        self.resistanceOhm = resistanceOhm
    }
}

/// 模型支持的无源电阻网络（例如分压电阻网络、INA219/INA180 采样电阻或显式电阻网络）。
public struct DMMPassiveNetwork: Equatable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let resistors: [DMMPassiveResistor]
    /// 电阻挡仅允许在断电无源网络中测量；若电路处于带电状态将明确返回 `.unsupported`。
    public let isPowered: Bool

    public init(id: String, label: String, resistors: [DMMPassiveResistor], isPowered: Bool = false) {
        self.id = id
        self.label = label
        self.resistors = resistors
        self.isPowered = isPowered
    }

    public var nodeIDs: Set<String> {
        var ids = Set<String>()
        for r in resistors {
            ids.insert(r.nodeA)
            ids.insert(r.nodeB)
        }
        return ids
    }

    /// 通过节点电导矩阵（高斯消元）求解无源电阻网络任意两节点间的等效电阻（Ω）。
    /// - Returns: 若两节点连通且阻值有限正数，返回等效电阻（Ω）；若不连通返回 `nil`（开路/悬空）。
    public func equivalentResistance(between nodeA: String, and nodeB: String) -> Double? {
        if nodeA == nodeB { return 0.0 }
        let nodes = Array(nodeIDs).sorted()
        guard let idxA = nodes.firstIndex(of: nodeA),
              let idxB = nodes.firstIndex(of: nodeB) else {
            return nil
        }

        // 先检查两节点是否在同一连通分量内，防止对不连通图误解为 0 Ω 或奇异值。
        var adjacency = [Int: [(Int, Double)]]()
        for r in resistors where r.resistanceOhm.isFinite && r.resistanceOhm > 0 {
            guard let u = nodes.firstIndex(of: r.nodeA),
                  let v = nodes.firstIndex(of: r.nodeB),
                  u != v else { continue }
            let g = 1.0 / r.resistanceOhm
            adjacency[u, default: []].append((v, g))
            adjacency[v, default: []].append((u, g))
        }

        var visited = Set<Int>()
        var queue = [idxA]
        visited.insert(idxA)
        var head = 0
        while head < queue.count {
            let cur = queue[head]
            head += 1
            for (nxt, _) in adjacency[cur] ?? [] where !visited.contains(nxt) {
                visited.insert(nxt)
                queue.append(nxt)
            }
        }
        guard visited.contains(idxB) else { return nil }

        // 仅对包含 idxA 与 idxB 的连通分量建立降阶节点电导矩阵（令 V(idxB) = 0，向 idxA 注入 1 A）。
        let component = Array(visited).sorted().filter { $0 != idxB }
        let n = component.count
        guard n > 0, let rowA = component.firstIndex(of: idxA) else { return nil }
        var indexMap = [Int: Int]()
        for (i, original) in component.enumerated() { indexMap[original] = i }

        var matrix = Array(repeating: Array(repeating: 0.0, count: n), count: n)
        var rhs = Array(repeating: 0.0, count: n)
        rhs[rowA] = 1.0

        for original in component {
            guard let row = indexMap[original] else { continue }
            for (neighbor, g) in adjacency[original] ?? [] {
                matrix[row][row] += g
                if let col = indexMap[neighbor] {
                    matrix[row][col] -= g
                }
            }
        }

        // 列主元高斯消元。
        for col in 0..<n {
            var pivot = col
            var maxVal = abs(matrix[col][col])
            for r in (col + 1)..<n {
                let candidate = abs(matrix[r][col])
                if candidate > maxVal {
                    maxVal = candidate
                    pivot = r
                }
            }
            guard maxVal > 1e-18 else { return nil }
            if pivot != col {
                matrix.swapAt(col, pivot)
                rhs.swapAt(col, pivot)
            }
            let diag = matrix[col][col]
            for c in col..<n { matrix[col][c] /= diag }
            rhs[col] /= diag
            for r in 0..<n where r != col {
                let factor = matrix[r][col]
                if factor == 0 { continue }
                for c in col..<n { matrix[r][c] -= factor * matrix[col][c] }
                rhs[r] -= factor * rhs[col]
            }
        }

        let rEq = rhs[rowA]
        guard rEq.isFinite, rEq >= 0 else { return nil }
        return rEq
    }
}

/// 万用表测量读数。
public struct DMMReading: Equatable, Sendable {
    public let mode: DMMMeasurementMode
    public let status: DMMReadingStatus
    public let probes: DMMProbePair
    public let range: DMMRange
    /// 基准单位（V / A / Ω）下的数值；非 `.valid` 状态严格为 `nil`。
    public let value: Double?
    public let unit: String
    /// 读数来源说明（节点、支路、无源网络或采样窗口）。
    public let sourceSummary: String
    /// 采样窗口 RMS 模式下的附加诊断信息。
    public let rmsCoupling: DMMRMSCoupling?
    public let signedMeanVolts: Double?
    public let peakToPeakVolts: Double?
    public let validDurationNS: Int64?

    public init(
        mode: DMMMeasurementMode,
        status: DMMReadingStatus,
        probes: DMMProbePair,
        range: DMMRange,
        value: Double?,
        unit: String? = nil,
        sourceSummary: String = "",
        rmsCoupling: DMMRMSCoupling? = nil,
        signedMeanVolts: Double? = nil,
        peakToPeakVolts: Double? = nil,
        validDurationNS: Int64? = nil
    ) {
        self.mode = mode
        self.status = status
        self.probes = probes
        self.range = range
        self.value = status.isValid ? value : nil
        self.unit = unit ?? mode.baseUnit
        self.sourceSummary = sourceSummary
        self.rmsCoupling = rmsCoupling
        self.signedMeanVolts = status.isValid ? signedMeanVolts : nil
        self.peakToPeakVolts = status.isValid ? peakToPeakVolts : nil
        self.validDurationNS = status.isValid ? validDurationNS : nil
    }

    public var formattedValue: String {
        guard status.isValid, let value else {
            return status.shortDisplay
        }
        return DMMFormatter.formatSigned(value, unit: unit, includePositiveSign: mode == .dcVoltage || mode == .dcCurrent)
    }
}

/// 万用表工程单位格式化工具。
public enum DMMFormatter {
    public static func formatSigned(_ value: Double, unit: String, includePositiveSign: Bool = false) -> String {
        let sign: String
        if value < -1e-12 {
            sign = "-"
        } else if includePositiveSign && value > 1e-12 {
            sign = "+"
        } else {
            sign = ""
        }
        return sign + formatMagnitude(abs(value), unit: unit)
    }

    public static func formatMagnitude(_ magnitude: Double, unit: String) -> String {
        let v = max(0, magnitude)
        if unit == "Ω" {
            if v >= 1_000_000 { return String(format: "%.3f MΩ", v / 1_000_000.0) }
            if v >= 1_000 { return String(format: "%.3f kΩ", v / 1_000.0) }
            if v < 1.0 && v > 0 { return String(format: "%.1f mΩ", v * 1_000.0) }
            return String(format: "%.2f Ω", v)
        }
        if v >= 1.0 || v == 0 {
            return String(format: "%.3f %@", v, unit)
        }
        if v >= 1e-3 {
            return String(format: "%.2f m%@", v * 1e3, unit)
        }
        return String(format: "%.1f µ%@", v * 1e6, unit)
    }
}

/// 万用表可测电路上下文：汇总模型提供的已知节点、明确电流支路、无源电阻网络与已知采样窗口。
public struct DMMCircuitContext: Equatable, Sendable {
    public var nodes: [DMMNode]
    public var currentBranches: [DMMCurrentBranch]
    public var passiveNetworks: [DMMPassiveNetwork]

    public init(
        nodes: [DMMNode] = [],
        currentBranches: [DMMCurrentBranch] = [],
        passiveNetworks: [DMMPassiveNetwork] = []
    ) {
        self.nodes = nodes
        self.currentBranches = currentBranches
        self.passiveNetworks = passiveNetworks
    }

    public func node(id: String) -> DMMNode? {
        nodes.first { $0.id == id }
    }

    public mutating func addNode(_ node: DMMNode) {
        nodes.removeAll { $0.id == node.id }
        nodes.append(node)
    }

    public mutating func addCurrentBranch(_ branch: DMMCurrentBranch) {
        currentBranches.removeAll { $0.id == branch.id }
        currentBranches.append(branch)
    }

    public mutating func addPassiveNetwork(_ network: DMMPassiveNetwork) {
        passiveNetworks.removeAll { $0.id == network.id }
        passiveNetworks.append(network)
    }

    /// 添加板载参考节点（如 GND、3V3、5V 或隔离参考域节点）。
    public mutating func addReferenceNode(
        id: String,
        label: String,
        voltageVolts: Double,
        referenceDomain: String = "GND",
        sourceDescription: String = "板载参考轨"
    ) {
        addNode(DMMNode(
            id: id,
            label: label,
            referenceDomain: referenceDomain,
            dcVoltageVolts: voltageVolts,
            isFloating: false,
            sourceDescription: sourceDescription
        ))
    }

    /// 添加显式悬空节点（用于验证 OPEN / 悬空提示）。
    public mutating func addFloatingNode(
        id: String,
        label: String,
        referenceDomain: String = "GND",
        sourceDescription: String = "悬空引脚/未接入节点"
    ) {
        addNode(DMMNode(
            id: id,
            label: label,
            referenceDomain: referenceDomain,
            dcVoltageVolts: nil,
            isFloating: true,
            sourceDescription: sourceDescription
        ))
    }

    /// 从可调直流电源快照导入电压节点与明确输出电流支路。
    public mutating func addDCPowerSupply(
        prefix: String = "PSU",
        label: String = "可调直流电源",
        snapshot: DCPowerSupplySnapshot,
        referenceDomain: String = "GND"
    ) {
        let isOffOrTripped = !snapshot.outputEnabled || snapshot.mode == .off || snapshot.mode == .ocp
        addNode(DMMNode(
            id: "\(prefix):VOUT",
            label: "\(label) VOUT+",
            referenceDomain: referenceDomain,
            dcVoltageVolts: isOffOrTripped ? 0.0 : Double(snapshot.actualVoltageMV) / 1000.0,
            isFloating: false,
            sourceDescription: "\(label) · \(snapshot.mode.shortBadge)"
        ))
        addNode(DMMNode(
            id: "\(prefix):GND",
            label: "\(label) GND",
            referenceDomain: referenceDomain,
            dcVoltageVolts: 0.0,
            isFloating: false,
            sourceDescription: "\(label) 公共参考地"
        ))
        addCurrentBranch(DMMCurrentBranch(
            id: "\(prefix):I_OUT",
            label: "\(label) 输出电流支路",
            positiveNodeID: "\(prefix):OUT+",
            negativeNodeID: "\(prefix):LOAD",
            currentAmps: isOffOrTripped ? 0.0 : Double(snapshot.actualCurrentMA) / 1000.0,
            referenceDomain: referenceDomain,
            isOpenCircuit: false,
            sourceDescription: "\(label) · \(snapshot.mode.shortBadge)"
        ))
    }

    /// 从可调直流电源静态配置导入电压与电流模型（尚未采集实时快照时使用）。
    public mutating func addDCPowerSupply(
        prefix: String = "PSU",
        label: String = "可调直流电源",
        config: DCPowerSupplyConfiguration,
        referenceDomain: String = "GND"
    ) {
        let eval = DCPowerSupplyModel.evaluate(
            setVoltageMV: config.setVoltageMV,
            currentLimitMA: config.currentLimitMA,
            demandCurrentMA: config.benchLoadMA,
            outputEnabled: config.outputEnabled,
            ocpEnabled: config.ocpEnabled,
            ocpTripped: false
        )
        let snap = DCPowerSupplySnapshot(
            setVoltageMV: config.setVoltageMV,
            actualVoltageMV: eval.actualVoltageMV,
            currentLimitMA: config.currentLimitMA,
            actualCurrentMA: eval.actualCurrentMA,
            motorCurrentMA: 0,
            benchLoadMA: config.benchLoadMA,
            powerMW: eval.powerMW,
            peakCurrentMA: eval.actualCurrentMA,
            peakPowerMW: eval.powerMW,
            energyDeciMWh: 0,
            mode: eval.mode,
            outputEnabled: config.outputEnabled,
            ocpEnabled: config.ocpEnabled,
            updates: 0
        )
        addDCPowerSupply(prefix: prefix, label: label, snapshot: snap, referenceDomain: referenceDomain)
    }

    /// 从电压分压模块快照导入 VIN / VOUT / GND 节点、分压支路电流与 R1/R2 无源网络。
    /// - Parameter powered: 指示电阻挡测量时该分压网络是否处于带电状态（默认 `inputVoltageMV > 0`）。
    public mutating func addVoltageDivider(
        prefix: String = "VDIV",
        label: String = "电压分压模块",
        snapshot: VoltageDividerSnapshot,
        powered: Bool? = nil,
        referenceDomain: String = "GND"
    ) {
        let vIn = Double(snapshot.inputVoltageMV) / 1000.0
        let vOut = VoltageDividerModel.idealOutputMV(
            inputVoltageMV: snapshot.inputVoltageMV,
            r1Ohm: snapshot.r1Ohm,
            r2Ohm: snapshot.r2Ohm
        ) / 1000.0
        addNode(DMMNode(
            id: "\(prefix):VIN",
            label: "\(label) VIN",
            referenceDomain: referenceDomain,
            dcVoltageVolts: vIn,
            sourceDescription: "\(label) 输入端"
        ))
        addNode(DMMNode(
            id: "\(prefix):VOUT",
            label: "\(label) VOUT",
            referenceDomain: referenceDomain,
            dcVoltageVolts: vOut,
            sourceDescription: "\(label) 分压节点 (R1=\(snapshot.r1Ohm) Ω, R2=\(snapshot.r2Ohm) Ω)"
        ))
        addNode(DMMNode(
            id: "\(prefix):GND",
            label: "\(label) GND",
            referenceDomain: referenceDomain,
            dcVoltageVolts: 0.0,
            sourceDescription: "\(label) 参考地"
        ))
        let iAmps = vIn / Double(max(1, snapshot.r1Ohm + snapshot.r2Ohm))
        addCurrentBranch(DMMCurrentBranch(
            id: "\(prefix):I_DIV",
            label: "\(label) 分压支路电流",
            positiveNodeID: "\(prefix):VIN",
            negativeNodeID: "\(prefix):GND",
            currentAmps: iAmps,
            referenceDomain: referenceDomain,
            sourceDescription: "\(label) R1+R2 串联支路"
        ))
        addPassiveNetwork(DMMPassiveNetwork(
            id: "\(prefix):NET",
            label: "\(label) 无源分压网络",
            resistors: [
                DMMPassiveResistor(id: "\(prefix):R1", label: "R1", nodeA: "\(prefix):VIN", nodeB: "\(prefix):VOUT", resistanceOhm: Double(snapshot.r1Ohm)),
                DMMPassiveResistor(id: "\(prefix):R2", label: "R2", nodeA: "\(prefix):VOUT", nodeB: "\(prefix):GND", resistanceOhm: Double(snapshot.r2Ohm))
            ],
            isPowered: powered ?? (snapshot.inputVoltageMV > 0)
        ))
    }

    /// 从电压分压模块配置导入节点与无源网络。
    public mutating func addVoltageDivider(
        prefix: String = "VDIV",
        label: String = "电压分压模块",
        config: VoltageDividerConfiguration,
        powered: Bool? = nil,
        referenceDomain: String = "GND"
    ) {
        let outMV = VoltageDividerModel.outputMV(
            inputVoltageMV: config.inputVoltageMV,
            r1Ohm: config.r1Ohm,
            r2Ohm: config.r2Ohm,
            vrefMV: config.vrefMV
        )
        let snap = VoltageDividerSnapshot(
            inputVoltageMV: config.inputVoltageMV,
            r1Ohm: config.r1Ohm,
            r2Ohm: config.r2Ohm,
            vrefMV: config.vrefMV,
            outputMV: outMV,
            adcRaw: VoltageDividerModel.adcRaw12Bit(outputMV: outMV, vrefMV: config.vrefMV),
            dividerCurrentUA: VoltageDividerModel.dividerCurrentUA(inputVoltageMV: config.inputVoltageMV, r1Ohm: config.r1Ohm, r2Ohm: config.r2Ohm),
            theveninOhm: VoltageDividerModel.theveninImpedanceOhm(r1Ohm: config.r1Ohm, r2Ohm: config.r2Ohm),
            overVoltage: VoltageDividerModel.isOverVoltage(inputVoltageMV: config.inputVoltageMV, r1Ohm: config.r1Ohm, r2Ohm: config.r2Ohm, vrefMV: config.vrefMV),
            updates: 0
        )
        addVoltageDivider(prefix: prefix, label: label, snapshot: snap, powered: powered, referenceDomain: referenceDomain)
    }

    /// 从 INA219 快照导入总线电压节点、双向电流支路（IN+ → IN-）与采样电阻无源网络。
    public mutating func addINA219(
        prefix: String = "INA219",
        label: String = "INA219 功率检测",
        snapshot: INA219Snapshot,
        powered: Bool? = nil,
        referenceDomain: String = "GND"
    ) {
        let vBus = Double(snapshot.busVoltageMV) / 1000.0
        let vShunt = INA219Model.shuntVoltageMV(currentMA: snapshot.currentMA, shuntMilliOhm: snapshot.shuntMilliOhm) / 1000.0
        addNode(DMMNode(
            id: "\(prefix):IN+",
            label: "\(label) IN+",
            referenceDomain: referenceDomain,
            dcVoltageVolts: vBus + vShunt,
            sourceDescription: "\(label) 采样电阻高端"
        ))
        addNode(DMMNode(
            id: "\(prefix):IN-",
            label: "\(label) IN- (VBUS)",
            referenceDomain: referenceDomain,
            dcVoltageVolts: vBus,
            sourceDescription: "\(label) 总线电压端"
        ))
        addNode(DMMNode(
            id: "\(prefix):GND",
            label: "\(label) GND",
            referenceDomain: referenceDomain,
            dcVoltageVolts: 0.0,
            sourceDescription: "\(label) 参考地"
        ))
        addCurrentBranch(DMMCurrentBranch(
            id: "\(prefix):I_SHUNT",
            label: "\(label) 采样支路 (IN+ → IN-)",
            positiveNodeID: "\(prefix):IN+",
            negativeNodeID: "\(prefix):IN-",
            currentAmps: Double(snapshot.currentMA) / 1000.0,
            referenceDomain: referenceDomain,
            sourceDescription: "\(label) 双向电流支路 (R_shunt=\(snapshot.shuntMilliOhm) mΩ)"
        ))
        addPassiveNetwork(DMMPassiveNetwork(
            id: "\(prefix):SHUNT_NET",
            label: "\(label) 采样电阻",
            resistors: [
                DMMPassiveResistor(
                    id: "\(prefix):R_SHUNT",
                    label: "R_shunt",
                    nodeA: "\(prefix):IN+",
                    nodeB: "\(prefix):IN-",
                    resistanceOhm: Double(snapshot.shuntMilliOhm) / 1000.0
                )
            ],
            isPowered: powered ?? (snapshot.busVoltageMV > 0 || snapshot.currentMA != 0)
        ))
    }

    /// 从 INA219 静态配置导入节点、双向电流支路与采样电阻。
    public mutating func addINA219(
        prefix: String = "INA219",
        label: String = "INA219 功率检测",
        config: INA219Configuration,
        powered: Bool? = nil,
        referenceDomain: String = "GND"
    ) {
        let shuntReg = INA219Model.shuntVoltageReg(currentMA: config.currentMA, shuntMilliOhm: config.shuntMilliOhm)
        let busCnt = INA219Model.busVoltageCounts(busVoltageMV: config.busVoltageMV)
        let curReg = INA219Model.currentReg(shuntReg: shuntReg, calibration: UInt16(config.calibration & 0xFFFE))
        let pwrReg = INA219Model.powerReg(currentReg: curReg.value, busCounts: busCnt)
        let snap = INA219Snapshot(
            busVoltageMV: config.busVoltageMV,
            currentMA: config.currentMA,
            shuntMilliOhm: config.shuntMilliOhm,
            configRegister: 0x399F,
            calibrationRegister: UInt16(config.calibration & 0xFFFE),
            shuntRegister: shuntReg,
            busRegister: UInt16(busCnt << 3),
            currentRegister: curReg.value,
            powerRegister: pwrReg.value,
            mathOverflow: curReg.overflow || pwrReg.overflow,
            readCount: 0,
            writeCount: 0
        )
        addINA219(prefix: prefix, label: label, snapshot: snap, powered: powered, referenceDomain: referenceDomain)
    }

    /// 从 INA180 快照导入放大器输出节点、采样支路电流与采样电阻。
    public mutating func addINA180(
        prefix: String = "INA180",
        label: String = "INA180 电流放大",
        snapshot: INA180Snapshot,
        powered: Bool? = nil,
        referenceDomain: String = "GND"
    ) {
        addNode(DMMNode(
            id: "\(prefix):VOUT",
            label: "\(label) VOUT",
            referenceDomain: referenceDomain,
            dcVoltageVolts: Double(snapshot.outputMV) / 1000.0,
            sourceDescription: "\(label) 放大输出"
        ))
        addNode(DMMNode(
            id: "\(prefix):GND",
            label: "\(label) GND",
            referenceDomain: referenceDomain,
            dcVoltageVolts: 0.0,
            sourceDescription: "\(label) 参考地"
        ))
        addCurrentBranch(DMMCurrentBranch(
            id: "\(prefix):I_SHUNT",
            label: "\(label) 采样支路 (IN+ → IN-)",
            positiveNodeID: "\(prefix):IN+",
            negativeNodeID: "\(prefix):IN-",
            currentAmps: Double(snapshot.currentMA) / 1000.0,
            referenceDomain: referenceDomain,
            sourceDescription: "\(label) 采样支路"
        ))
        addPassiveNetwork(DMMPassiveNetwork(
            id: "\(prefix):SHUNT_NET",
            label: "\(label) 采样电阻",
            resistors: [
                DMMPassiveResistor(
                    id: "\(prefix):R_SHUNT",
                    label: "R_shunt",
                    nodeA: "\(prefix):IN+",
                    nodeB: "\(prefix):IN-",
                    resistanceOhm: Double(snapshot.shuntMilliOhm) / 1000.0
                )
            ],
            isPowered: powered ?? (snapshot.currentMA != 0)
        ))
    }
}

/// 虚拟数字万用表测量引擎。
public enum DigitalMultimeter {
    /// 测量直流电压（V_red - V_black）。交换红黑表笔时符号严格反向。
    public static func measureDCVoltage(
        in context: DMMCircuitContext,
        probes: DMMProbePair,
        range: DMMRange = .auto
    ) -> DMMReading {
        guard let blackID = probes.blackNodeID, !blackID.isEmpty else {
            return DMMReading(
                mode: .dcVoltage,
                status: .missingReference(reason: "黑表笔 (COM) 未接入参考节点"),
                probes: probes,
                range: range,
                value: nil
            )
        }
        guard let redID = probes.redNodeID, !redID.isEmpty else {
            return DMMReading(
                mode: .dcVoltage,
                status: .floating(reason: "红表笔 (+) 未接入任何被测节点"),
                probes: probes,
                range: range,
                value: nil
            )
        }
        guard let blackNode = context.node(id: blackID) else {
            return DMMReading(
                mode: .dcVoltage,
                status: .missingReference(reason: "未找到黑表笔参考节点 \(blackID)"),
                probes: probes,
                range: range,
                value: nil
            )
        }
        guard let redNode = context.node(id: redID) else {
            return DMMReading(
                mode: .dcVoltage,
                status: .noSolvableCircuit(reason: "未找到红表笔节点 \(redID)，无可解电路"),
                probes: probes,
                range: range,
                value: nil
            )
        }
        if blackNode.isFloating || blackNode.dcVoltageVolts == nil {
            return DMMReading(
                mode: .dcVoltage,
                status: .missingReference(reason: "黑表笔所接节点「\(blackNode.label)」处于悬空状态，参考点缺失"),
                probes: probes,
                range: range,
                value: nil
            )
        }
        if redNode.isFloating || redNode.dcVoltageVolts == nil {
            return DMMReading(
                mode: .dcVoltage,
                status: .floating(reason: "红表笔所接节点「\(redNode.label)」处于悬空状态"),
                probes: probes,
                range: range,
                value: nil
            )
        }
        if redNode.referenceDomain != blackNode.referenceDomain {
            return DMMReading(
                mode: .dcVoltage,
                status: .missingReference(reason: "两探头分属不同参考域（\(redNode.referenceDomain) 与 \(blackNode.referenceDomain)），缺少公共参考点"),
                probes: probes,
                range: range,
                value: nil
            )
        }

        let deltaV = redNode.dcVoltageVolts! - blackNode.dcVoltageVolts!
        let limit = range.effectiveLimit(for: .dcVoltage)
        if abs(deltaV) > limit + 1e-12 {
            return DMMReading(
                mode: .dcVoltage,
                status: .overRange(limit: limit, unit: "V", actualMagnitude: abs(deltaV)),
                probes: probes,
                range: range,
                value: nil,
                sourceSummary: "\(redNode.label) → \(blackNode.label)"
            )
        }
        return DMMReading(
            mode: .dcVoltage,
            status: .valid,
            probes: probes,
            range: range,
            value: deltaV,
            sourceSummary: "\(redNode.label) 相对 \(blackNode.label)"
        )
    }

    /// 测量直流电流：必须接入明确的电流测量支路；没有可解支路时绝不默认显示 0 A。
    /// 红表笔接支路正端、黑表笔接支路负端时为正向电流；交换表笔后符号严格反向。
    public static func measureDCCurrent(
        in context: DMMCircuitContext,
        probes: DMMProbePair,
        range: DMMRange = .auto
    ) -> DMMReading {
        guard let blackID = probes.blackNodeID, !blackID.isEmpty else {
            return DMMReading(
                mode: .dcCurrent,
                status: .missingReference(reason: "黑表笔 (COM) 未接入电流支路"),
                probes: probes,
                range: range,
                value: nil
            )
        }
        guard let redID = probes.redNodeID, !redID.isEmpty else {
            return DMMReading(
                mode: .dcCurrent,
                status: .floating(reason: "红表笔 (mA/A) 未接入电流支路"),
                probes: probes,
                range: range,
                value: nil
            )
        }
        guard redID != blackID else {
            return DMMReading(
                mode: .dcCurrent,
                status: .noSolvableCircuit(reason: "红黑表笔接在同一节点，未串联进有效电流支路"),
                probes: probes,
                range: range,
                value: nil
            )
        }

        if let forward = context.currentBranches.first(where: { $0.positiveNodeID == redID && $0.negativeNodeID == blackID }) {
            return evaluateCurrentBranch(forward, sign: 1.0, probes: probes, range: range)
        }
        if let reverse = context.currentBranches.first(where: { $0.positiveNodeID == blackID && $0.negativeNodeID == redID }) {
            return evaluateCurrentBranch(reverse, sign: -1.0, probes: probes, range: range)
        }

        if let redNode = context.node(id: redID), redNode.isFloating {
            return DMMReading(
                mode: .dcCurrent,
                status: .floating(reason: "节点「\(redNode.label)」悬空，无闭合电流支路"),
                probes: probes,
                range: range,
                value: nil
            )
        }
        if let blackNode = context.node(id: blackID), blackNode.isFloating {
            return DMMReading(
                mode: .dcCurrent,
                status: .floating(reason: "节点「\(blackNode.label)」悬空，无闭合电流支路"),
                probes: probes,
                range: range,
                value: nil
            )
        }

        return DMMReading(
            mode: .dcCurrent,
            status: .noSolvableCircuit(reason: "节点 \(redID) 与 \(blackID) 之间没有模型定义的电流测量支路（拒绝默认显示 0 A）"),
            probes: probes,
            range: range,
            value: nil
        )
    }

    private static func evaluateCurrentBranch(
        _ branch: DMMCurrentBranch,
        sign: Double,
        probes: DMMProbePair,
        range: DMMRange
    ) -> DMMReading {
        if branch.isOpenCircuit {
            return DMMReading(
                mode: .dcCurrent,
                status: .floating(reason: "支路「\(branch.label)」处于断开/悬空状态"),
                probes: probes,
                range: range,
                value: nil,
                sourceSummary: branch.label
            )
        }
        let signedCurrent = branch.currentAmps * sign
        let limit = range.effectiveLimit(for: .dcCurrent)
        if abs(signedCurrent) > limit + 1e-12 {
            return DMMReading(
                mode: .dcCurrent,
                status: .overRange(limit: limit, unit: "A", actualMagnitude: abs(signedCurrent)),
                probes: probes,
                range: range,
                value: nil,
                sourceSummary: branch.label
            )
        }
        let dirNote = sign > 0 ? "正向串联" : "反向串联"
        return DMMReading(
            mode: .dcCurrent,
            status: .valid,
            probes: probes,
            range: range,
            value: signedCurrent,
            sourceSummary: "\(branch.label)（\(dirNote)）"
        )
    }

    /// 测量无源网络等效电阻：仅在模型支持的断电无源电阻网络中计算；无可解电路时绝不默认显示 0 Ω。
    public static func measureResistance(
        in context: DMMCircuitContext,
        probes: DMMProbePair,
        range: DMMRange = .auto
    ) -> DMMReading {
        guard let blackID = probes.blackNodeID, !blackID.isEmpty else {
            return DMMReading(
                mode: .resistance,
                status: .missingReference(reason: "黑表笔 (COM) 未接入无源网络"),
                probes: probes,
                range: range,
                value: nil
            )
        }
        guard let redID = probes.redNodeID, !redID.isEmpty else {
            return DMMReading(
                mode: .resistance,
                status: .floating(reason: "红表笔 (Ω) 未接入无源网络"),
                probes: probes,
                range: range,
                value: nil
            )
        }
        guard !context.passiveNetworks.isEmpty else {
            return DMMReading(
                mode: .resistance,
                status: .noSolvableCircuit(reason: "当前没有模型支持的无源电阻网络（拒绝默认显示 0 Ω）"),
                probes: probes,
                range: range,
                value: nil
            )
        }

        // 查找包含目标节点的无源网络。
        let matchingNetworks = context.passiveNetworks.filter { net in
            let ids = net.nodeIDs
            return ids.contains(redID) && ids.contains(blackID)
        }
        guard let network = matchingNetworks.first else {
            let redInAny = context.passiveNetworks.contains { $0.nodeIDs.contains(redID) }
            let blackInAny = context.passiveNetworks.contains { $0.nodeIDs.contains(blackID) }
            if redInAny || blackInAny {
                return DMMReading(
                    mode: .resistance,
                    status: .floating(reason: "节点 \(redID) 与 \(blackID) 不在同一连通无源网络内（开路/悬空）"),
                    probes: probes,
                    range: range,
                    value: nil
                )
            }
            return DMMReading(
                mode: .resistance,
                status: .noSolvableCircuit(reason: "节点 \(redID) 与 \(blackID) 无可解无源电阻模型（拒绝默认显示 0 Ω）"),
                probes: probes,
                range: range,
                value: nil
            )
        }

        if network.isPowered {
            return DMMReading(
                mode: .resistance,
                status: .unsupported(reason: "无源网络「\(network.label)」处于带电状态，电阻挡不支持在线带电测量"),
                probes: probes,
                range: range,
                value: nil,
                sourceSummary: network.label
            )
        }

        guard let rEq = network.equivalentResistance(between: redID, and: blackID) else {
            return DMMReading(
                mode: .resistance,
                status: .floating(reason: "节点 \(redID) 与 \(blackID) 之间在「\(network.label)」中开路/悬空"),
                probes: probes,
                range: range,
                value: nil,
                sourceSummary: network.label
            )
        }

        let limit = range.effectiveLimit(for: .resistance)
        if rEq > limit + 1e-9 {
            return DMMReading(
                mode: .resistance,
                status: .overRange(limit: limit, unit: "Ω", actualMagnitude: rEq),
                probes: probes,
                range: range,
                value: nil,
                sourceSummary: network.label
            )
        }

        return DMMReading(
            mode: .resistance,
            status: .valid,
            probes: probes,
            range: range,
            value: rEq,
            sourceSummary: "\(network.label) (\(redID) ↔ \(blackID))"
        )
    }

    /// 测量已知采样窗口的电压 RMS（复用示波器 2.0 按真实时间加权的 `measureScope`）。
    /// - Parameters:
    ///   - source: 波形通道（须为电压/GPIO 通道，总线通道返回 `.unsupported`）。
    ///   - frame: 已知采样帧；缺失时返回 `.noSolvableCircuit`。
    ///   - window: 已知采样窗口；为 nil 时默认使用帧的完整区间。
    ///   - blackReferenceConnected: 黑表笔是否接入有效参考地；为 false 时返回 `.missingReference`。
    ///   - invertedPolarity: 交换红黑表笔时，直流分量均值符号反向，RMS 幅值保持非负。
    public static func measureRMSVoltage(
        source: TraceSource,
        frame: TraceFrame?,
        window: ClosedRange<Int64>? = nil,
        coupling: DMMRMSCoupling = .totalACDC,
        range: DMMRange = .auto,
        probeAttenuation: Double = 1.0,
        blackReferenceConnected: Bool = true,
        invertedPolarity: Bool = false
    ) -> DMMReading {
        let probes = invertedPolarity
            ? DMMProbePair(redNodeID: "GND", blackNodeID: source.name)
            : DMMProbePair(redNodeID: source.name, blackNodeID: blackReferenceConnected ? "GND" : nil)

        if !blackReferenceConnected {
            return DMMReading(
                mode: .rmsVoltage,
                status: .missingReference(reason: "黑表笔 (COM) 未接入参考地，无法计算通道 \(source.name) 的窗口 RMS"),
                probes: probes,
                range: range,
                value: nil,
                rmsCoupling: coupling
            )
        }
        if source.isBus {
            return DMMReading(
                mode: .rmsVoltage,
                status: .unsupported(reason: "总线事务通道 \(source.name) 不支持有效值电压测量"),
                probes: probes,
                range: range,
                value: nil,
                rmsCoupling: coupling
            )
        }
        guard let frame else {
            return DMMReading(
                mode: .rmsVoltage,
                status: .noSolvableCircuit(reason: "未提供已知采样窗口的波形记录"),
                probes: probes,
                range: range,
                value: nil,
                rmsCoupling: coupling
            )
        }

        let measurement = frame.measureScope(source, window: window, probeAttenuation: probeAttenuation)
        guard measurement.integrity.isComplete else {
            let status: DMMReadingStatus
            switch measurement.integrity.reason {
            case .unknownInitialOrGap:
                status = .floating(reason: "采样窗口内信号存在缺口或未知电平（悬空）")
            default:
                status = .noSolvableCircuit(reason: "采样窗口数据不完整：\(measurement.integrity.summary)")
            }
            return DMMReading(
                mode: .rmsVoltage,
                status: status,
                probes: probes,
                range: range,
                value: nil,
                sourceSummary: source.name,
                rmsCoupling: coupling
            )
        }

        let rawRMS: Double?
        switch coupling {
        case .totalACDC: rawRMS = measurement.totalRMSVolts
        case .acOnly: rawRMS = measurement.acRMSVolts
        }
        guard let rms = rawRMS else {
            return DMMReading(
                mode: .rmsVoltage,
                status: .noSolvableCircuit(reason: "采样窗口内无有效电压样本"),
                probes: probes,
                range: range,
                value: nil,
                sourceSummary: source.name,
                rmsCoupling: coupling
            )
        }

        let limit = range.effectiveLimit(for: .rmsVoltage)
        if rms > limit + 1e-12 {
            return DMMReading(
                mode: .rmsVoltage,
                status: .overRange(limit: limit, unit: "V", actualMagnitude: rms),
                probes: probes,
                range: range,
                value: nil,
                sourceSummary: "\(source.name) · \(coupling.title)",
                rmsCoupling: coupling
            )
        }

        let signedMean = measurement.meanVolts.map { invertedPolarity ? -$0 : $0 }
        return DMMReading(
            mode: .rmsVoltage,
            status: .valid,
            probes: probes,
            range: range,
            value: rms,
            sourceSummary: "\(source.name) · \(coupling.title) · \(measurement.signalOrigin.rawValue)",
            rmsCoupling: coupling,
            signedMeanVolts: signedMean,
            peakToPeakVolts: measurement.peakToPeakVolts,
            validDurationNS: measurement.validDurationNS
        )
    }
}

/// 万用表读数与独立理论计算值的比对结果（用于自动化验收与离线自检）。
public struct DMMVerificationComparison: Equatable, Sendable {
    public let label: String
    public let measured: Double?
    public let expected: Double
    public let tolerance: Double
    public let absoluteError: Double?
    public let passed: Bool

    public static func compare(
        label: String,
        reading: DMMReading,
        expected: Double,
        tolerance: Double
    ) -> DMMVerificationComparison {
        guard reading.status.isValid, let value = reading.value else {
            return DMMVerificationComparison(
                label: label,
                measured: nil,
                expected: expected,
                tolerance: tolerance,
                absoluteError: nil,
                passed: false
            )
        }
        let err = abs(value - expected)
        return DMMVerificationComparison(
            label: label,
            measured: value,
            expected: expected,
            tolerance: tolerance,
            absoluteError: err,
            passed: err <= tolerance
        )
    }
}

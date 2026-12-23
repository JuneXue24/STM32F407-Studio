import Foundation
import LabCore

/// 离线自检第 67 项（Phase 15 · v0.50.0 · Liquid Glass 工作台）：
/// 验证浅色/深色/降低透明度/增强对比度/减少动态效果/键盘导航/窄窗口、
/// 波形/寄存器/串口日志高对比实底、多窗口共享仿真会话且采集不中断、以及测试脚本偏好隔离。
func checkWorkbenchUIContract() throws {
    let report = WorkbenchAcceptanceEvaluator.runFullMatrix()
    guard report.items.count == 9 else {
        throw LabFailure("工作台验收矩阵应覆盖 9 项（7 项显示/交互 + 共享采集 + 偏好隔离），实际 \(report.items.count) 项")
    }
    for item in report.items {
        guard item.passed else {
            throw LabFailure("工作台验收项 \(item.id)（\(item.title)）失败：\(item.detail)")
        }
    }

    // Verify all data surfaces strictly forbid Liquid Glass even in normal light/dark modes.
    for scheme in WorkbenchColorScheme.allCases {
        let env = WorkbenchDisplayEnvironment(colorScheme: scheme)
        for role in WorkbenchSurfaceRole.allCases where !role.isGlassEligible {
            let res = WorkbenchMaterialPolicy.resolve(role: role, in: env)
            guard res.material == .opaqueHighContrast && res.usesOpaqueBacking else {
                throw LabFailure("数据区 \(role.rawValue) 在 \(scheme.rawValue) 模式下必须保持高对比实底")
            }
        }
    }

    // Verify unified alert & empty state models round-trip cleanly via Codable.
    let alert = WorkbenchAlert(severity: .warning, title: "仿真告警", message: "未选择 Renode", actionTitle: "选择 Renode…")
    let alertData = try JSONEncoder().encode(alert)
    let alertDecoded = try JSONDecoder().decode(WorkbenchAlert.self, from: alertData)
    guard alertDecoded == alert else {
        throw LabFailure("统一告警模型 JSON 往返一致校验失败")
    }

    let empty = WorkbenchEmptyStateSpec(icon: "cpu", title: "未导入固件", message: "选择 ELF 或 AXF 开始仿真", primaryActionTitle: "打开固件…")
    let emptyData = try JSONEncoder().encode(empty)
    let emptyDecoded = try JSONDecoder().decode(WorkbenchEmptyStateSpec.self, from: emptyData)
    guard emptyDecoded == empty else {
        throw LabFailure("统一空状态模型 JSON 往返一致校验失败")
    }

    print("PASS Liquid Glass 工作台：浅色/深色/降低透明度/增强对比度/减少动态效果/键盘导航/窄窗口、多窗口共享采集不中断与偏好隔离均验证通过")
}

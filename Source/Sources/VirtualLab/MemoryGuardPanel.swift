import AppKit
import SwiftUI
import LabCore

/// v0.29.1 内存越界与栈溢出只读诊断面板
struct MemoryGuardPanel: View {
    @ObservedObject var model: LabModel
    @StudioState private var showMemoryMap = false
    @StudioState private var copiedNotice = false

    var body: some View {
        if let report = model.debugMemoryGuard {
            VStack(alignment: .leading, spacing: 8) {
                header(report)
                modeBar(report)
                Text(report.writeCoverage).font(.caption).foregroundStyle(.secondary)
                if report.writeObservations.isEmpty {
                    Text("本次暂停没有写事件记录，仅凭内存快照无法排除越界。")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    DisclosureGroup("近期写入 · \(report.writeObservations.count) 条") {
                        ForEach(report.writeObservations.reversed()) { obs in
                            Text("\(obs.event.virtualTimeUS) µs · \(obs.event.source.label) · \(hex(obs.event.address)) · \(obs.event.byteLength) B · \(obs.verdict.label)")
                                .font(.caption.monospaced()).textSelection(.enabled)
                        }
                    }
                }
                if !report.violations.isEmpty {
                    violationsSection(report)
                }
                if !report.unknownHeapObservations.isEmpty {
                    unknownHeapSection(report)
                }
                if !report.stackReports.isEmpty {
                    stacksSection(report)
                }
                if !report.sentinelReports.isEmpty {
                    sentinelsSection(report)
                }
                DisclosureGroup(isExpanded: $showMemoryMap) {
                    memoryMapRows(report.memoryMap)
                } label: {
                    Text("内存地图 · \(report.memoryMap.regions.count) 项（ELF 段 / 链接符号 / 栈 / 预留区）")
                        .font(.caption.bold())
                }
            }
            .panelCard()
        }
    }

    private func header(_ report: MemoryGuardReport) -> some View {
        HStack(spacing: 6) {
            Image(systemName: report.violations.isEmpty ? "shield.checkered" : "exclamationmark.shield.fill")
                .foregroundStyle(report.violations.isEmpty ? (report.writeObservations.isEmpty || !report.unknownHeapObservations.isEmpty ? Color.gray : Color.green) : Color.red)
            Text("内存越界与栈溢出")
                .font(.headline)
            Spacer()
            if copiedNotice {
                Text("已复制").font(.caption2).foregroundStyle(.green)
            }
            Button("复制报告") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(report.markdownReport(), forType: .string)
                copiedNotice = true
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
    }

    private func modeBar(_ report: MemoryGuardReport) -> some View {
        HStack(spacing: 6) {
            badge(report.observationMode.label, color: .blue)
            badge(report.mutatesUserMemory ? "已写入" : "不修改用户内存", color: report.mutatesUserMemory ? .orange : .green)
            if let first = report.firstViolationTimeUS {
                badge("首次可见 \(first) µs", color: .red)
            }
            Spacer(minLength: 0)
        }
    }

    private func violationsSection(_ report: MemoryGuardReport) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("越界与栈异常（\(report.violations.count)）")
                .font(.caption.bold())
                .foregroundStyle(.red)
            ForEach(report.violations) { v in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        badge(v.kind.label, color: v.severity == .critical ? .red : .orange)
                        badge("来源 \(v.source.label)", color: .purple)
                        Text(hex(v.writeAddress)).font(.caption.monospaced()).bold()
                        Spacer(minLength: 0)
                        Text("\(v.firstSeenVirtualTimeUS) µs").font(.caption2.monospaced()).foregroundStyle(.secondary)
                    }
                    Text(v.detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .padding(6)
                .background((v.severity == .critical ? Color.red : Color.orange).opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    private func unknownHeapSection(_ report: MemoryGuardReport) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("对象边界未知 · 共 \(report.unknownHeapObservations.count) 条，显示最近 4 条")
                .font(.caption.bold())
                .foregroundStyle(.orange)
            ForEach(report.unknownHeapObservations.suffix(4)) { obs in
                HStack(spacing: 6) {
                    badge("无法判断", color: .orange)
                    Text("\(hex(obs.event.address)) · \(obs.event.source.label)")
                        .font(.caption2.monospaced())
                    Spacer(minLength: 0)
                }
                Text(obs.explanation)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private func stacksSection(_ report: MemoryGuardReport) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("栈水位与边界")
                .font(.caption.bold())
            ForEach(report.stackReports) { st in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(st.name).font(.caption.monospaced()).bold()
                        badge(st.state.label, color: stackColor(st.state))
                        Spacer(minLength: 0)
                        if let rem = st.remainingBytes, let pct = st.remainingPercent {
                            Text(String(format: "剩余 %d/%d B (%.1f%%)", rem, st.capacityBytes, pct))
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(st.detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func sentinelsSection(_ report: MemoryGuardReport) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("预留哨兵测试区")
                .font(.caption.bold())
            ForEach(report.sentinelReports) { item in
                HStack(spacing: 6) {
                    Text(item.zone.name).font(.caption2.monospaced())
                    Text(hex(item.zone.base)).font(.caption2.monospaced()).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    switch item.status {
                    case .intact:
                        badge("完整", color: .green)
                    case .corrupted(let addr, _, _, let actual):
                        badge("破坏 \(hex(addr))=\(hex(actual))", color: .red)
                    case .rejectedNonReservedRegion:
                        badge("非预留区已拒绝", color: .orange)
                    case .unreadable:
                        badge("不可读", color: .secondary)
                    }
                }
            }
        }
    }

    private func memoryMapRows(_ map: MemoryMap) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(map.regions.filter { $0.kind != .chipBank }.prefix(18)) { region in
                HStack(spacing: 6) {
                    Text(region.name)
                        .font(.caption2.monospaced())
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(hex(region.base))–\(hex(region.lastByte))")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    Text("[\(region.source.label)]")
                        .font(.caption2)
                        .foregroundStyle(region.isReservedSentinelZone ? .purple : .secondary)
                }
            }
        }
        .padding(.top, 4)
    }

    private func stackColor(_ state: StackHealthState) -> Color {
        switch state {
        case .healthy: return .green
        case .nearLimit: return .orange
        case .overflowed, .corruptedSP: return .red
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.14))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }
}

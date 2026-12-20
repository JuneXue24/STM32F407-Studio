import AppKit
import LabCore
import SwiftUI

/// v0.29.0 HardFault 现场分析面板：展示原始故障 vs 升级异常、EXC_RETURN、栈与帧布局、严格有效的故障地址、压栈上下文与源码映射、按证据列出的可检查原因及固件记录交叉核对。
struct HardFaultPanel: View {
    @ObservedObject var model: LabModel
    @StudioState private var expanded = false

    var body: some View {
        if let report = model.debugHardFault {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 8) {
                    summaryHeader(report)
                    scbSection(report)
                    addressSection(report)
                    frameSection(report)
                    if !report.activeFlags.isEmpty {
                        flagsSection(report.activeFlags)
                    }
                    if !report.reasons.isEmpty {
                        reasonsSection(report.reasons)
                    }
                    if let cross = report.crossCheck {
                        crossCheckSection(cross, record: report.firmwareRecord)
                    }
                    HStack(spacing: 8) {
                        Button("复制 Markdown 报告") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(report.exportMarkdown(), forType: .string)
                        }
                        Spacer()
                        Text("只读采集，不清除 CFSR/HFSR").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: report.isFaultDetected ? "exclamationmark.octagon.fill" : "checkmark.shield")
                        .foregroundStyle(report.isFaultDetected ? Color.red : Color.secondary)
                    Text("HardFault 现场分析")
                        .font(.headline)
                    if report.isFaultDetected {
                        Text(report.escalation.isEscalated ? "已升级 HardFault" : "检测到故障异常")
                            .font(.caption2.bold())
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Color.red.opacity(0.16), in: Capsule())
                            .foregroundStyle(.red)
                    } else {
                        Text("无活跃故障")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
            .panelCard()
            .onAppear {
                if report.isFaultDetected { expanded = true }
            }
            .onChange(of: report.pauseSequence) { _, _ in
                if report.isFaultDetected { expanded = true }
            }
        }
    }

    private func summaryHeader(_ report: HardFaultReport) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(report.escalation.summary)
                .font(.caption.bold())
                .foregroundStyle(report.isFaultDetected ? Color.red : Color.secondary)
                .textSelection(.enabled)
            HStack(spacing: 10) {
                Text("栈：\(report.selectedStack)")
                Text("帧：\(report.frameLayout.rawValue)")
                Text("SP：\(hex(report.frameAddress))")
                if let exc = report.excReturn {
                    Text("EXC_RETURN：\(hex(exc))")
                }
            }
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
        }
    }

    private func scbSection(_ report: HardFaultReport) -> some View {
        let s = report.scb
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 3) {
            Text("CFSR  " + hex(s.cfsr)).foregroundStyle(s.cfsr != 0 ? .red : .primary)
            Text("HFSR  " + hex(s.hfsr)).foregroundStyle(s.hfsr != 0 ? .red : .primary)
            Text("SHCSR " + hex(s.shcsr))
            Text("ICSR  " + hex(s.icsr) + " (#\(s.activeExceptionNumber))")
            Text("MMFAR " + hex(s.mmfar)).foregroundStyle(s.mmarvalid ? .orange : .secondary)
            Text("BFAR  " + hex(s.bfar)).foregroundStyle(s.bfarvalid ? .orange : .secondary)
        }
        .font(.caption.monospaced())
        .textSelection(.enabled)
    }

    private func addressSection(_ report: HardFaultReport) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let addr = report.confirmedFaultAddress {
                Text("确定故障地址：\(hex(addr))")
                    .font(.caption.monospaced().bold())
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
            } else {
                Text("确定故障地址：无（地址有效标志未置位或平台未产生该异常，不报告推测地址）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text("BFAR：\(report.bfarStatus.displayText)")
                .font(.caption2.monospaced()).foregroundStyle(.secondary)
            Text("MMFAR：\(report.mmfarStatus.displayText)")
                .font(.caption2.monospaced()).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func frameSection(_ report: HardFaultReport) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(report.frameValidity.summary)
                .font(.caption.bold())
                .foregroundStyle(report.frameValidity.isValid ? Color.primary : Color.orange)
            if let pcMap = report.faultPCMapping {
                mappingRow(pcMap, highlight: true)
            }
            if let lrMap = report.callerLRMapping {
                mappingRow(lrMap, highlight: false)
            }
            if let frame = report.stackedFrame {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), alignment: .leading)], alignment: .leading, spacing: 2) {
                    Text("R0  " + hex(frame.r0))
                    Text("R1  " + hex(frame.r1))
                    Text("R2  " + hex(frame.r2))
                    Text("R3  " + hex(frame.r3))
                    Text("R12 " + hex(frame.r12))
                    Text("LR  " + hex(frame.lr))
                    Text("PC  " + hex(frame.pc)).foregroundStyle(Studio.accent)
                    Text("xPSR " + hex(frame.xpsr) + (frame.hasAlignmentPadding ? " (+4B对齐)" : ""))
                }
                .font(.caption2.monospaced())
                .textSelection(.enabled)
            }
        }
    }

    private func mappingRow(_ mapping: HardFaultSourceMapping, highlight: Bool) -> some View {
        Button {
            model.selectedDisasmAddress = mapping.address
            if let line = mapping.sourceLine { model.selectedSourceLine = line }
        } label: {
            HStack(spacing: 6) {
                Text(mapping.label + "：").bold()
                Text(mapping.displayLocation)
                if let inst = mapping.instruction {
                    Text("[\(inst)]").foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .font(.caption.monospaced())
            .foregroundStyle(highlight ? Studio.accent : Color.primary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func flagsSection(_ flags: [HardFaultFlagItem]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("置位故障标志（\(flags.count)）").font(.caption.bold())
            ForEach(flags) { flag in
                HStack(alignment: .top, spacing: 6) {
                    Text("\(flag.register).\(flag.name)")
                        .font(.caption2.monospaced().bold())
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(Color.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                        .foregroundStyle(.red)
                    Text(flag.meaning).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func reasonsSection(_ reasons: [HardFaultEvidenceReason]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("按证据列出的可检查原因").font(.caption.bold())
            ForEach(reasons) { item in
                VStack(alignment: .leading, spacing: 1) {
                    Text("• " + item.title).font(.caption.bold())
                    Text("  证据：" + item.evidence).font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                    Text("  核查：" + item.checkAction).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func crossCheckSection(_ cross: HardFaultCrossCheck, record: HardFaultFirmwareRecord?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: cross.isConsistent ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(cross.isConsistent ? Color.green : Color.orange)
                Text(cross.isConsistent ? "与固件故障处理记录核对一致" : "与固件故障处理记录存在差异")
                    .font(.caption.bold())
                if let rec = record {
                    Text("（场景 #\(rec.scenario) · 命中 \(rec.handlerHits) 次）")
                        .font(.caption2.monospaced()).foregroundStyle(.secondary)
                }
            }
            ForEach(cross.discrepancies, id: \.self) { diff in
                Text("• " + diff).font(.caption2).foregroundStyle(.orange)
            }
        }
    }
}

import LabCore
import SwiftUI

/// v0.38.0 多开发板可视化接线面板：支持节点/端口连线、实时电气与复用校验、被动探针共享及撤销/重做。
struct VisualWiringCanvas: View {
    @Binding var network: BoardNetwork
    @StudioState private var editor = WiringTopologyEditor(topology: WiringTopology())
    @StudioState private var initializedForSignature = ""
    @StudioState private var selectedSource: (nodeID: UUID, portID: String)?
    @StudioState private var statusBanner = ""
    @StudioState private var isErrorBanner = false

    private var networkSignature: String {
        network.nodes.map { $0.id.uuidString }.joined(separator: ",") + "|" + network.link.rawValue
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button("撤销") {
                    if let action = editor.undo() {
                        syncBack()
                        setBanner("已撤销：\(action)", isError: false)
                    }
                }
                .disabled(!editor.canUndo)

                Button("重做") {
                    if let action = editor.redo() {
                        syncBack()
                        setBanner("已重做：\(action)", isError: false)
                    }
                }
                .disabled(!editor.canRedo)

                Button("添加被动探针") {
                    let count = editor.current.nodes.filter { $0.kind == .passiveProbe }.count + 1
                    do {
                        _ = try editor.addPassiveProbe(name: "逻辑探针 #\(count)")
                        syncBack()
                        setBanner("已添加被动探针（可合法共享信号网络）", isError: false)
                    } catch {
                        setBanner(error.localizedDescription, isError: true)
                    }
                }

                Spacer()
                Text("节点 \(editor.current.nodes.count) · 网络 \(editor.current.nets.count)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            if !statusBanner.isEmpty {
                Text(statusBanner)
                    .font(.caption)
                    .foregroundStyle(isErrorBanner ? .red : .secondary)
            }

            // 节点与端口选择/连线区
            ForEach(editor.current.nodes) { node in
                GroupBox {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 6)], alignment: .leading, spacing: 6) {
                        ForEach(node.ports) { port in
                            let isPicked = selectedSource?.nodeID == node.id && selectedSource?.portID == port.id
                            Button {
                                handlePortTap(nodeID: node.id, portID: port.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(port.displayName).font(.caption2.weight(.semibold))
                                    Text("\(port.direction.title) · \(port.voltageDomain.title)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(4)
                                .background(isPicked ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } label: {
                    HStack {
                        Text("\(node.displayName) (\(node.kind.title))").font(.caption.weight(.semibold))
                        Spacer()
                        Text("ID \(String(node.id.uuidString.prefix(8)))").font(.caption2.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }

            // 已建立网络列表
            if !editor.current.nets.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("已连接网络").font(.caption.weight(.semibold))
                    ForEach(editor.current.nets) { net in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(net.displayName) [\(net.busType.title) · \(net.voltageDomain.title)]")
                                    .font(.caption.weight(.medium))
                                Text(endpointSummary(for: net))
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("断开") {
                                do {
                                    try editor.removeNet(id: net.id)
                                    syncBack()
                                    setBanner("已断开网络「\(net.displayName)」", isError: false)
                                } catch {
                                    setBanner(error.localizedDescription, isError: true)
                                }
                            }
                            .font(.caption)
                        }
                        .padding(4)
                        .background(Color.secondary.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        }
        .onAppear { reloadIfNeeded() }
        .onChange(of: networkSignature) { _, _ in reloadIfNeeded() }
    }

    private func reloadIfNeeded() {
        let sig = networkSignature
        guard sig != initializedForSignature else { return }
        initializedForSignature = sig
        let report = network.resolvedTopology()
        editor = WiringTopologyEditor(topology: report.topology)
        selectedSource = nil
        if let firstRule = report.appliedRules.last {
            setBanner(firstRule, isError: false)
        }
    }

    private func handlePortTap(nodeID: UUID, portID: String) {
        guard let source = selectedSource else {
            selectedSource = (nodeID, portID)
            setBanner("已选起点，请点击目标节点端口完成连线", isError: false)
            return
        }
        selectedSource = nil
        do {
            _ = try editor.connect(
                fromNodeID: source.nodeID,
                fromPortID: source.portID,
                toNodeID: nodeID,
                toPortID: portID
            )
            syncBack()
            setBanner("连线成功并已通过电气/复用校验", isError: false)
        } catch {
            setBanner(error.localizedDescription, isError: true)
        }
    }

    private func syncBack() {
        network.topology = editor.current
        network.link = editor.current.inferredLegacyLink()
        initializedForSignature = networkSignature
    }

    private func setBanner(_ text: String, isError: Bool) {
        statusBanner = text
        isErrorBanner = isError
    }

    private func endpointSummary(for net: WiringNet) -> String {
        net.endpoints.map { ep in
            let nodeName = editor.current.node(id: ep.nodeID)?.displayName ?? String(ep.nodeID.uuidString.prefix(8))
            return "\(nodeName).\(ep.portID)"
        }.joined(separator: " ↔ ")
    }
}

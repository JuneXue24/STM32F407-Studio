import AppKit
import LabCore
import SwiftUI

struct BoardNetworkPane: View {
    @ObservedObject var model: LabModel
    @StudioState private var profile = BoardProfile.xyd407

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Picker("开发板", selection: $profile) {
                    ForEach(BoardProfile.allCases) { Text($0.name).tag($0) }
                }
                Text(profile.summary).font(.caption).foregroundStyle(.secondary)
                Button("添加开发板并选择 AXF / ELF…") { addNode() }
                    .disabled(model.boardNetwork.nodes.count >= 4)
                ForEach(model.boardNetwork.nodes) { node in
                    Divider()
                    HStack {
                        VStack(alignment: .leading) {
                            Text(node.name).font(.headline)
                            Text(node.profile.name + " · " + node.filename).font(.caption)
                        }
                        Spacer()
                        Button("移除") {
                            model.boardNetwork.nodes.removeAll { $0.id == node.id }
                            model.boardNetwork.link = .isolated
                            model.networkReport = ""
                        }
                    }
                }
                if model.boardNetwork.nodes.count == 2 {
                    Picker("板间连线", selection: $model.boardNetwork.link) {
                        ForEach(BoardLink.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
                Text("节点固件随工程保存。打开工程时不自动运行。").font(.caption).foregroundStyle(.secondary)
                if !model.networkReport.isEmpty { Text(model.networkReport).font(.caption.monospaced()).textSelection(.enabled) }
            }.padding(6)
        } label: {
            Label("多开发板实验 · \(model.boardNetwork.nodes.count)/4", systemImage: "cpu")
        }.disabled(model.busy || model.available)
    }

    private func addNode() {
        let panel = NSOpenPanel()
        panel.title = profile.name + " · 选择 Flash 固件"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            var draft = model.boardNetwork
            let name = (1...4).map { "节点 \($0)" }.first { name in !draft.nodes.contains { $0.name == name } }
            guard let name else { return }
            draft.nodes.append(try BoardNode(profile: profile, name: name, url: url))
            if draft.nodes.count != 2 { draft.link = .isolated }
            try draft.validate()
            model.boardNetwork = draft
            model.networkReport = ""
        } catch { model.report(error) }
    }
}

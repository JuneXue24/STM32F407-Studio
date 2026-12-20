import LabCore
import SwiftUI

struct RTOSObjectSheet: View {
    @ObservedObject var model: LabModel
    @Environment(\.dismiss) private var dismiss
    @StudioState private var catalog: RTOSObjectCatalog?
    @StudioState private var errorText = ""
    @StudioState private var refresh = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("FreeRTOS 内核对象").font(.headline)
                Spacer()
                Button("刷新") { refresh += 1 }.disabled(model.busy || model.isRunning)
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            if let catalog {
                Text("固件 \(catalog.firmware.prefix(12)) · Tick \(catalog.tick.map { String($0) } ?? "未知") · \(catalog.entries.count) 项")
                    .font(.callout.monospaced()).textSelection(.enabled)
                Text("代次未知的对象只在本次快照中有效。仅有地址的候选项不能证明对象仍存活。")
                    .foregroundStyle(.secondary)
                List {
                    ForEach(catalog.entries) { item in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(item.kind).bold()
                                Text(item.name)
                                Spacer()
                                Text(hex(item.address)).monospaced()
                                Text(item.storage.rawValue)
                            }
                            Text(item.evidence + " · " + (item.lifetime.map { "创建代次 \($0.generation)" } ?? "代次未知"))
                                .foregroundStyle(item.candidate ? Color.orange : Color.secondary)
                        }.padding(.vertical, 4).textSelection(.enabled)
                    }
                    if catalog.entries.isEmpty { Text("尚未确认内核对象。请检查任务是否创建以及符号是否保留。") }
                    ForEach(catalog.warnings.indices, id: \.self) { index in
                        Label(catalog.warnings[index], systemImage: "info.circle").foregroundStyle(.secondary)
                    }
                }
            } else if !errorText.isEmpty {
                Text(errorText).foregroundStyle(.orange)
            } else {
                ProgressView("正在读取暂停快照…")
            }
            Spacer(minLength: 0)
        }
        .padding(20).frame(width: 760, height: 520)
        .task(id: "\(model.firmware?.sha256 ?? "")/\(model.state.rawValue)/\(model.busy)/\(refresh)") {
            catalog = nil
            errorText = ""
            guard model.available, !model.isRunning else {
                errorText = "请载入固件并暂停后查看。"
                return
            }
            guard !model.busy else { return }
            do {
                let next = try await model.worker.run(priority: .normal) { session in
                    try session?.rtosObjects()
                }
                guard !Task.isCancelled else { return }
                catalog = next
                if next == nil { errorText = "仿真会话已结束。" }
            } catch {
                guard !Task.isCancelled else { return }
                errorText = error.localizedDescription
            }
        }
    }
}

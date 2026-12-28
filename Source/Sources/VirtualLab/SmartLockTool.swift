import LabCore
import SwiftUI

/// One F401 controller owns the firmware, launch options and last sample across all tools.
struct SmartLockTool<Actions: View, Content: View>: View {
    @ObservedObject var model: LabModel
    @ObservedObject var bench: SmartLockBench
    let title: String
    let canRun: Bool
    @ViewBuilder let actions: Actions
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.title2.bold())
                Spacer()
                actions
                if let install = model.install {
                    Button("冷启动") { bench.run(install) }.disabled(!canRun)
                } else {
                    Button("选择 Renode") { model.chooseEngine() }
                }
            }
            Text(bench.image?.name ?? "未载入固件").lineLimit(1).truncationMode(.middle)
                .foregroundStyle(.secondary)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    SmartLockBootNotice(bench: bench)
                    content
                    if let run = bench.result,
                       !run.warnings.isEmpty || run.samples.contains(where: { (3...6).contains($0.exception) }) {
                        Text("本次有仿真告警或处理器故障，请检查启动详情。").foregroundStyle(.orange)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 8)
            }
            Divider()
            HStack {
                if bench.busy { ProgressView().controlSize(.small) }
                Text(bench.message).lineLimit(3).help(bench.message).textSelection(.enabled)
            }
        }
        .padding(18)
        .disabled(bench.busy)
    }
}

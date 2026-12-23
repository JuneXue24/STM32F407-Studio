import LabCore
import SwiftUI

struct BoardSplit<Content: View>: View {
    @ObservedObject var model: LabModel
    @ViewBuilder var content: () -> Content
    @StudioState private var start: CGFloat?

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width - 9
            let left = max(340, min(width - 440, width * model.workspace.ratio))
            HStack(spacing: 0) {
                BoardDock(model: model).frame(width: left)
                ZStack {
                    Divider()
                    Capsule().fill(.secondary).frame(width: 3, height: 28)
                }.frame(width: 9).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { event in
                            if start == nil { start = left }
                            model.workspace.ratio = max(340, min(width - 440, (start ?? left) + event.translation.width)) / width
                        }.onEnded { _ in start = nil })
                    .onTapGesture(count: 2) { model.workspace.ratio = 0.5 }
                    .accessibilityLabel("调整开发板宽度")
                    .accessibilityAdjustableAction { direction in
                        model.workspace.ratio = min(0.8, max(0.2, model.workspace.ratio + (direction == .increment ? 0.05 : -0.05)))
                    }
                content().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

struct StudioSidebar: View {
    @ObservedObject var model: LabModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                group("实验", [.project, .board, .modules, .circuits, .pins])
                group("调试", [.instruments, .serial, .debug])
                Divider().padding(.vertical, 8)
                Button { model.searching = true } label: {
                    Label("搜索   ⌘K", systemImage: "magnifyingglass")
                }.buttonStyle(.plain).foregroundStyle(.secondary).padding(8)
            }.padding(10)
        }.studioGlass(radius: 22).padding(.leading, 10).padding(.trailing, 4).padding(.bottom, 10)
    }

    private func group(_ title: String, _ tabs: [WorkspaceTab]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(8)
            ForEach(tabs) { tab in
                Button { model.select(tab) } label: {
                    Label(tab.rawValue, systemImage: tab.icon)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                        .foregroundStyle(model.page == tab ? Studio.accent : Color.primary)
                        .background(model.page == tab ? Studio.accent.opacity(0.18) : .clear,
                                    in: Capsule())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.rawValue)
                .accessibilityAddTraits(model.page == tab ? .isSelected : [])
            }
        }
    }
}

struct StudioInspector: View {
    @ObservedObject var model: LabModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("检查器").font(.title3.bold())
                Text(model.firmware?.url.lastPathComponent ?? Board.name).textSelection(.enabled)
                LabeledContent("状态", value: model.state.rawValue)
                LabeledContent("PC", value: model.snapshot.map { hex($0.pc) } ?? "—")
                if let cfgr = model.registers[0x40023808], let pll = model.registers[0x40023804],
                   let clock = ClockTree(configuration: cfgr, pll: pll).system {
                    LabeledContent("SYSCLK", value: "\(clock / 1_000_000) MHz")
                }
                LabeledContent("TIM · APB1 / 2", value: "\(model.lessonClock.lowMHz) / \(model.lessonClock.highMHz) MHz")
                Divider()
                Text("已接入模块").font(.headline)
                let activeModules = model.modules.filter(\.enabled)
                if activeModules.isEmpty {
                    StudioEmptyState(
                        icon: "puzzlepiece.extension",
                        title: "暂无已接入模块",
                        subtitle: "可在“模块”页按模板添加外设。"
                    )
                } else {
                    ForEach(activeModules) { item in
                        Button { model.selectedModule = item.id; model.moduleFocus += 1 } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Label(item.name, systemImage: item.kind.icon)
                                Text(item.wiring).font(.caption.monospaced()).foregroundStyle(.secondary)
                            }
                        }.buttonStyle(.plain)
                    }
                }
                Button("查看引脚资源") { model.select(.pins) }
                Divider()
                Text("实验备注").font(.headline)
                TextEditor(text: $model.notes).frame(minHeight: 110)
            }.font(.callout).padding(16)
        }
    }
}

struct StudioStatus: View {
    @ObservedObject var model: LabModel
    @ObservedObject var instrument: InstrumentModel
    private var versionLabel: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"
        return "v\(version) (\(build))"
    }

    var body: some View {
        HStack {
            Circle().fill(model.isRunning ? Color.green : model.state == .failed ? .red : model.state == .paused ? .orange : .secondary)
                .frame(width: 7, height: 7)
            Text(model.install == nil ? "未选择 Renode" : "Renode")
            Text(model.state.rawValue)
            if model.busy { ProgressView().controlSize(.mini) }
            Spacer()
            Text(versionLabel)
                .foregroundStyle(.secondary)
            Text(model.lessonClock.rawValue)
            Divider().frame(height: 12)
            Label(instrument.collecting ? "采集中" : instrument.frame == nil ? "未采集" : "波形已保留", systemImage: "waveform")
        }.font(.caption.monospacedDigit()).padding(.horizontal, 14).frame(height: 26).background(Studio.surface)
    }
}

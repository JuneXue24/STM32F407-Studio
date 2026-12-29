import LabCore
import SwiftUI

struct SmartLockSequenceWindow: View {
    @ObservedObject var model: LabModel
    @ObservedObject var bench: SmartLockBench
    @StudioState private var gap = 500
    @StudioState private var inserting = false
    @StudioState private var playing = false
    @StudioState private var confirmClear = false
    private var script: SmartLockInputSequence { bench.sequence }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("输入时间轴").font(.title2.bold())
                Spacer()
                Text("\(script.steps.count) / \(SmartLockInputSequence.limit)").monospacedDigit()
                HStack(spacing: 5) {
                    Button { bench.undoScript() } label: { Image(systemName: "arrow.uturn.backward") }
                        .help("撤销编辑").accessibilityLabel("撤销编辑")
                        .disabled(!bench.canUndoScript)
                    Button { bench.redoScript() } label: { Image(systemName: "arrow.uturn.forward") }
                        .help("重做编辑").accessibilityLabel("重做编辑")
                        .disabled(!bench.canRedoScript)
                }.disabled(playing)
                if script.steps.isEmpty {
                    Button("载入示例") { bench.sequence = .example }
                } else {
                    Button("删除末步") { bench.sequence.undo() }.disabled(playing)
                    Button("清空…") { confirmClear = true }.disabled(playing)
                }
            }
            Text("合成练习 · 仅在内存中保留。预览时间独立于 CPU，播放不会启动固件。")
                .font(.callout).foregroundStyle(.secondary)
            controls.disabled(playing || script.full)
            HStack {
                Button(playing ? "暂停" : "播放") {
                    if !playing && script.cursor == script.steps.count - 1 { bench.sequence.seek(0) }
                    playing.toggle()
                }.disabled(script.steps.count < 2)
                Button("上一步") { bench.sequence.seek(script.cursor - 1) }
                    .disabled(playing || script.cursor == 0)
                Button("下一步") { bench.sequence.seek(script.cursor + 1) }
                    .disabled(playing || script.cursor + 1 >= script.steps.count)
                if let step = script.current {
                    editMenu(step).disabled(playing)
                }
                Spacer()
                Text("\(script.current?.ms ?? 0) ms").monospacedDigit()
            }
            ScrollViewReader { proxy in
                List(script.steps) { step in
                    Button {
                        playing = false
                        bench.sequence.seek(step.id)
                    } label: {
                        HStack {
                            Image(systemName: step.id == script.cursor ? "play.fill" : "circle")
                            Text("#\(step.id + 1) · \(step.ms) ms").monospacedDigit()
                            Text(step.action.label)
                            Spacer()
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .listRowBackground(step.id == script.cursor ? Color.accentColor.opacity(0.16) : Color.clear)
                }
                .overlay { if script.steps.isEmpty { Text("添加合成输入，或载入六步示例。").foregroundStyle(.secondary) } }
                .onChange(of: script.cursor) { _, i in proxy.scrollTo(i, anchor: .center) }
                .onAppear { proxy.scrollTo(script.cursor, anchor: .center) }
            }
            if let step = script.current {
                detail(step).disabled(playing || bench.busy)
            }
        }
        .padding(16)
        .confirmationDialog("清空全部合成步骤？", isPresented: $confirmClear) {
            Button("清空", role: .destructive) { bench.sequence = SmartLockInputSequence() }
        }
        .task(id: playing) {
            guard playing else { return }
            await bench.previewInputs()
            if !Task.isCancelled { playing = false }
        }
        .onDisappear { playing = false }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("新增间隔", selection: $gap) {
                    ForEach(SmartLockInputSequence.delays, id: \.self) { Text("\($0) ms").tag($0) }
                }.frame(width: 174)
                Button("按放指纹") { add(.finger(.normal)) }
                Button("移开手指") { add(.finger(.absent)) }
            }
            HStack {
                Button("放卡") { add(.card(.card)) }
                Button("移卡") { add(.card(.absent)) }
                Menu("更多预设") {
                    ForEach(MG200Mode.allCases.filter { $0 != .off }, id: \.self) { item in
                        Button("指纹 · " + item.title) { add(.finger(item)) }
                    }
                    Divider()
                    ForEach(RC522Mode.allCases.filter { $0 != .off }, id: \.self) { item in
                        Button("读卡 · " + item.title) { add(.card(item)) }
                    }
                    Divider()
                    ForEach(KeypadMode.allCases.filter { $0 != .off }, id: \.self) { item in
                        Button("键盘 · " + item.title) { add(.keys(item)) }
                    }
                    Divider()
                    ForEach(NV400Mode.allCases.filter { $0 != .off }, id: \.self) { item in
                        Button("语音 · " + item.title) { add(.voice(item)) }
                    }
                }.fixedSize()
                Toggle("插在选中步后", isOn: $inserting).toggleStyle(.checkbox)
            }
        }
    }

    private func add(_ action: SmartLockInputSequence.Action) {
        if inserting {
            bench.sequence.insertAfterCurrent(action, delay: gap)
        } else {
            bench.sequence.append(action, delay: gap)
        }
    }

    private func editMenu(_ step: SmartLockInputSequence.Step) -> some View {
        Menu("编辑 #\(step.id + 1)") {
            Menu("与前一步间隔 · \(script.currentDelay) ms") {
                ForEach(SmartLockInputSequence.delays, id: \.self) { value in
                    Button("\(value) ms") { bench.sequence.setInterval(value) }
                        .disabled(value == script.currentDelay)
                }
            }.disabled(step.id == 0)
            Button("上移预设，保留时刻") { bench.sequence.moveCurrent(by: -1) }
                .disabled(step.id == 0)
            Button("下移预设，保留时刻") { bench.sequence.moveCurrent(by: 1) }
                .disabled(step.id + 1 == script.steps.count)
            Button("在其后复制一步（+\(gap) ms）") {
                bench.sequence.insertAfterCurrent(step.action, delay: gap)
            }.disabled(script.full)
            Divider()
            Button("删除此步及其前置间隔", role: .destructive) { bench.sequence.removeCurrent() }
        }.fixedSize()
    }

    private func detail(_ step: SmartLockInputSequence.Step) -> some View {
        let state = script.state
        return VStack(alignment: .leading, spacing: 6) {
            Text("截至 #\(step.id + 1) 的最近预设").font(.headline)
            Text("指纹 " + (state.finger?.title ?? "—") + "   ·   读卡 " + (state.card?.title ?? "—"))
            Text("键盘 " + (state.keys?.title ?? "—") + "   ·   语音 " + (state.voice?.title ?? "—"))
            HStack {
                if bench.probe != step.action.probe {
                    Button("载入对应自检") { bench.open(step.action.probe) }
                } else if let install = model.install {
                    Button("用第 \(step.id + 1) 步冷启动") {
                        if bench.prepareInputStep() { bench.run(install) }
                    }
                } else {
                    Button("选择 Renode") { model.chooseEngine() }
                }
                Text(bench.message).lineLimit(1).help(bench.message)
            }
            Text("仅将当前一项交给对应自检。载入不同固件会重置启动对照。")
                .font(.caption).foregroundStyle(.secondary)
        }.font(.callout)
    }
}

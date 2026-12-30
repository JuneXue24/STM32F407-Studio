import SwiftUI

/// Compare only observed switch events. A missing row says nothing about who was running.
struct SmartLockTickDifference: Identifiable {
    struct Sequence {
        let first: Int
        var tasks: [String]
    }

    let id: Int
    let sequences: [Sequence?]

    /// Preserve source offsets even when a common prefix extends past the six-row preview.
    var firstDifference: Int {
        offsets.first(where: { differs(at: $0) }) ?? 0
    }

    func sourceIndex(group: Int, offset: Int) -> Int? {
        guard sequences.indices.contains(group), let sequence = sequences[group],
              sequence.tasks.indices.contains(offset) else { return nil }
        return sequence.first + offset
    }

    var offsets: Range<Int> {
        0..<(sequences.compactMap { $0?.tasks.count }.max() ?? 0)
    }

    func differs(at offset: Int) -> Bool {
        func task(_ sequence: Sequence?) -> String? {
            guard let sequence, sequence.tasks.indices.contains(offset) else { return nil }
            return sequence.tasks[offset]
        }
        guard let first = sequences.first else { return false }
        let baseline = task(first)
        return sequences.dropFirst().contains { task($0) != baseline }
    }

    static func compare(_ groups: [SmartLockRTOSImport.Scenario]) -> [Self] {
        guard groups.count > 1 else { return [] }
        var ticks = Set<Int>()
        let byGroup = groups.map { group in
            var events: [Int: Sequence] = [:]
            for (index, row) in group.rows.enumerated() {
                ticks.insert(row.tick)
                events[row.tick, default: Sequence(first: index, tasks: [])].tasks.append(row.task)
            }
            return events
        }
        return ticks.sorted().compactMap { tick in
            let sequences = byGroup.map { $0[tick] }
            let baseline = sequences[0]?.tasks
            guard sequences.dropFirst().contains(where: { $0?.tasks != baseline }) else { return nil }
            return Self(id: tick, sequences: sequences)
        }
    }
}

struct SmartLockTickReview: View {
    let groups: [SmartLockRTOSImport.Scenario]
    @Binding var position: Int
    @Binding var query: String
    @StudioState private var showingDetails = false
    let navigate: (Int, Int) -> Void

    init(groups: [SmartLockRTOSImport.Scenario], position: Binding<Int>,
         query: Binding<String> = .constant(""), navigate: @escaping (Int, Int) -> Void) {
        self.groups = groups
        _position = position
        _query = query
        self.navigate = navigate
    }

    var body: some View {
        let ticks = SmartLockTickDifference.compare(groups)
        if ticks.isEmpty {
            Text("所选记录的切入节拍与同节拍顺序一致。")
        } else {
            let index = max(0, min(position, ticks.count - 1))
            let difference = ticks[index]
            HStack {
                Text("不同节拍 \(index + 1) / \(ticks.count)").bold()
                Text("\(difference.id) tick · \(difference.id * 200) µs").monospacedDigit()
                Spacer()
                Button("首处") { position = 0 }.disabled(index == 0)
                Button("上一处") { position = index - 1 }.disabled(index == 0)
                Button("下一处") { position = index + 1 }.disabled(index + 1 == ticks.count)
                Button("末处") { position = ticks.count - 1 }.disabled(index + 1 == ticks.count)
            }
            let target = Int(query).flatMap { tick -> Int? in
                guard (0...740).contains(tick), String(tick) == query else { return nil }
                return ticks.firstIndex { $0.id >= tick }
            }
            HStack {
                TextField("节拍 0–740", text: $query).frame(width: 110)
                Button("定位到该节拍或之后的差异") {
                    if let target { position = target }
                }.disabled(target == nil)
                if let target {
                    Text("目标 \(ticks[target].id) tick").monospacedDigit()
                } else if !query.isEmpty {
                    Text("无后续差异或输入有误").foregroundStyle(.orange)
                }
                Spacer()
            }
            let offset = difference.firstDifference
            HStack {
                Text("该节拍的第 \(offset + 1) 次切入开始不同").font(.callout.bold())
                Spacer()
                Button("逐条对照…") { showingDetails = true }
            }
            .sheet(isPresented: $showingDetails) {
                SmartLockTickDetails(difference: difference, modes: groups.map(\.mode)) { group, row in
                    showingDetails = false
                    navigate(group, row)
                }
            }
            ForEach(groups.indices, id: \.self) { i in
                HStack {
                    Text(groups[i].mode).frame(width: 72, alignment: .leading)
                    if let sequence = difference.sequences[i] {
                        let names = sequence.tasks.prefix(6).joined(separator: " → ")
                        let suffix = sequence.tasks.count > 6 ? "…（共 \(sequence.tasks.count) 条）" : ""
                        Text(names + suffix)
                        Spacer()
                        if let row = difference.sourceIndex(group: i, offset: offset) {
                            Text("差异 · " + sequence.tasks[offset]).bold().monospaced()
                            Button("查看 #\(row + 1)") { navigate(i, row) }
                                .accessibilityLabel("查看 \(groups[i].mode) 第 \(row + 1) 条")
                        } else {
                            Text("该节拍已无后续记录").foregroundStyle(.secondary)
                            Button("查看末条") { navigate(i, sequence.first + sequence.tasks.count - 1) }
                        }
                    } else {
                        Text("该节拍无切入记录").foregroundStyle(.secondary)
                    }
                }
            }
            Text("按文件原序比较同一节拍的切入记录。没有切入记录时，无法由此判断正在运行的任务。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Offsets are local to one tick. Buttons retain the owning scenario's absolute row number.
private struct SmartLockTickDetails: View {
    let difference: SmartLockTickDifference
    let modes: [String]
    let navigate: (Int, Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @StudioState private var onlyChanges = false

    var body: some View {
        let changes = difference.offsets.filter { difference.differs(at: $0) }
        let visible = onlyChanges ? changes : Array(difference.offsets)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("第 \(difference.id) 节拍 · 切入顺序").font(.title2.bold())
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            ScrollViewReader { proxy in
                HStack {
                    Text("\(difference.offsets.count) 个位置 · \(changes.count) 处不同")
                    Spacer()
                    Toggle("只看不同", isOn: $onlyChanges)
                    Button("回到首处差异") { proxy.scrollTo(difference.firstDifference, anchor: .center) }
                }
                HStack(spacing: 6) {
                    Text("次序").frame(width: 66)
                    ForEach(modes, id: \.self) { mode in
                        Text(mode).frame(maxWidth: .infinity)
                    }
                }.font(.headline).padding(.trailing, 12)
                Divider()
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(visible, id: \.self) { offset in
                            let changed = difference.differs(at: offset)
                            HStack(spacing: 6) {
                                Text((changed ? "≠ " : "") + String(offset + 1))
                                    .frame(width: 66)
                                    .accessibilityLabel("第 \(offset + 1) 次，" + (changed ? "不同" : "一致"))
                                ForEach(modes.indices, id: \.self) { i in
                                    cell(i, offset: offset).frame(maxWidth: .infinity)
                                }
                            }
                            .padding(.vertical, 5)
                            .background(changed ? Color.accentColor.opacity(0.12) : Color.clear)
                            .id(offset)
                        }
                    }.monospacedDigit().padding(.trailing, 12)
                }
                .onAppear { proxy.scrollTo(difference.firstDifference, anchor: .center) }
                .onChange(of: onlyChanges) { _, _ in
                    proxy.scrollTo(difference.firstDifference, anchor: .center)
                }
            }
            Text("每行是该节拍内同一次序的切入。点任务名和原序号可查看对应记录。缺项仅表示该位置没有记录。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 600, height: 430)
    }

    @ViewBuilder
    private func cell(_ group: Int, offset: Int) -> some View {
        if let row = difference.sourceIndex(group: group, offset: offset),
           let sequence = difference.sequences[group] {
            let task = sequence.tasks[offset]
            Button("\(task) #\(row + 1)") { navigate(group, row) }
                .buttonStyle(.link)
                .accessibilityLabel("\(modes[group])，\(task)，原序号 \(row + 1)")
        } else {
            Text("缺项").foregroundStyle(.secondary)
                .accessibilityLabel(modes[group] + " 此处无记录")
        }
    }
}

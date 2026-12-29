import SwiftUI

/// Compare only observed switch events. A missing row says nothing about who was running.
struct SmartLockTickDifference: Identifiable {
    struct Sequence {
        let first: Int
        var tasks: [String]
    }

    let id: Int
    let sequences: [Sequence?]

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
    let navigate: (Int, Int) -> Void
    @StudioState private var position = 0

    var body: some View {
        let ticks = SmartLockTickDifference.compare(groups)
        if ticks.isEmpty {
            Text("各场景的切入节拍与同节拍顺序一致。")
        } else {
            let difference = ticks[min(position, ticks.count - 1)]
            HStack {
                Text("不同节拍 \(position + 1) / \(ticks.count)").bold()
                Text("\(difference.id) tick · \(difference.id * 200) µs").monospacedDigit()
                Spacer()
                Button("上一处") { position -= 1 }.disabled(position == 0)
                Button("下一处") { position += 1 }.disabled(position + 1 == ticks.count)
            }
            ForEach(groups.indices, id: \.self) { i in
                HStack {
                    Text(groups[i].mode).frame(width: 72, alignment: .leading)
                    if let sequence = difference.sequences[i] {
                        let names = sequence.tasks.prefix(6).joined(separator: " → ")
                        let suffix = sequence.tasks.count > 6 ? "…（共 \(sequence.tasks.count) 条）" : ""
                        Text(names + suffix)
                        Spacer()
                        Button("查看 #\(sequence.first + 1)") { navigate(i, sequence.first) }
                            .accessibilityLabel("查看 \(groups[i].mode) 第 \(sequence.first + 1) 条")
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

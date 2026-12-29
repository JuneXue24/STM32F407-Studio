import SwiftUI

extension SmartLockBootHistory {
    struct FieldTimeline {
        struct Point: Identifiable {
            let id: Int
            let value: String?
            let measurement: Measurement?
            let delta: String?
            let hasIssue: Bool
            let previous: Int?
            let note: String
            let changed: Bool
        }

        let fields: [Difference]
        private let indexed: [(Record, [Difference.Key: Difference])]

        init(records: [Record], section: Section) {
            var unique = Set<Difference.Key>()
            var fields: [Difference] = []
            var indexed: [(Record, [Difference.Key: Difference])] = []
            for record in records.sorted(by: { $0.number < $1.number }) {
                let rows = SmartLockBootHistory.differences(section, from: nil, to: record)
                fields += rows.filter { unique.insert($0.id).inserted }
                indexed.append((record, Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })))
            }
            self.fields = fields
            self.indexed = indexed
        }

        func points(for key: Difference.Key) -> [Point] {
            indexed.indices.map { index in
                let (record, values) = indexed[index]
                let value = values[key]?.after
                let measurement = values[key]?.newMeasurement
                let previous = index > 0 ? indexed[index - 1] : nil
                let prior = previous?.1[key]?.after
                let delta = previous?.1[key]?.newMeasurement.flatMap { measurement?.delta(from: $0) }
                let note: String
                if previous == nil { note = "起点" }
                else if value == nil && prior == nil { note = "均缺失" }
                else if value == nil { note = "缺失" }
                else if prior == nil { note = "新增" }
                else { note = prior == value ? "相同" : "改值" }
                return Point(id: record.number, value: value, measurement: measurement, delta: delta,
                             hasIssue: record.hasIssue,
                             previous: previous?.0.number, note: note, changed: previous != nil && prior != value)
            }
        }
    }
}

struct SmartLockBootTimeline: View {
    typealias History = SmartLockBootHistory
    let records: [History.Record]
    let pinned: Int?
    let compare: (History.Section, Int, Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @StudioState private var group: History.Section
    @StudioState private var key: History.Difference.Key?
    @StudioState private var changesOnly = false

    init(records: [History.Record], initial: History.Section, pinned: Int?,
         compare: @escaping (History.Section, Int, Int) -> Void) {
        self.records = records
        self.pinned = pinned
        self.compare = compare
        _group = StudioState(wrappedValue: initial)
    }

    var body: some View {
        let timeline = History.FieldTimeline(records: records, section: group)
        let selected = timeline.fields.first { $0.id == key } ?? timeline.fields.first
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("字段历史").font(.title2.bold())
                Spacer()
                Toggle("仅起点、断档和变化", isOn: $changesOnly)
                Button("返回") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                Picker("观测组", selection: $group) {
                    ForEach(History.Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.frame(width: 210)
                if let selected {
                    Picker("字段", selection: Binding(get: { selected.id }, set: { key = $0 })) {
                        ForEach(timeline.fields) { Text($0.label).tag($0.id) }
                    }
                }
            }
            if let selected {
                let points = timeline.points(for: selected.id)
                let visible = points.filter { point in
                    !changesOnly || point.changed || point.previous.map { point.id - $0 > 1 } != false
                }
                let measurements = points.compactMap(\.measurement)
                if let unit = measurements.first?.unit, measurements.allSatisfy({ $0.unit == unit }),
                   let low = measurements.map(\.value).min(), let high = measurements.map(\.value).max() {
                    Text("全部报告中的数值范围 \(low)–\(high) \(unit.rawValue) · 有效 \(measurements.count) / \(points.count)")
                        .monospacedDigit()
                }
                List(visible) { point in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("#\(point.id)").bold()
                            if pinned == point.id { Text("固定") }
                            if point.hasIssue { Text("异常或告警").foregroundStyle(.orange) }
                            Text(point.note)
                            if let delta = point.delta {
                                Text("Δ " + delta).monospacedDigit()
                            }
                            Spacer()
                            if let previous = point.previous {
                                Button("对照 #\(previous) → #\(point.id)") { compare(group, previous, point.id) }
                            }
                        }
                        if let previous = point.previous, point.id - previous > 1 {
                            Text("两份报告之间有 \(point.id - previous - 1) 份未保留。")
                                .foregroundStyle(.secondary)
                        }
                        Text(point.value ?? "无记录").monospacedDigit().textSelection(.enabled)
                    }.padding(.vertical, 3)
                }
            } else {
                ContentUnavailableView("当前观测组没有字段", systemImage: "list.bullet")
            }
            Text("按报告编号排列。每行与上一份保留的报告比较，筛选不改变参照。未保留的报告不参与推断。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 570, height: 450)
        .onChange(of: group) { _, _ in key = nil }
    }
}

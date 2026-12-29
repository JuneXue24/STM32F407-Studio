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
    let reference: Int
    let pinned: Int?
    let compare: (History.Section, History.Difference.Key, Int, Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @StudioState private var query = ""
    @StudioState private var group: History.Section
    @StudioState private var key: History.Difference.Key?
    @StudioState private var selectedNumber: Int?
    @StudioState private var changesOnly = false
    @StudioState private var issuesOnly = false
    @StudioState private var samePlan = false

    init(records: [History.Record], reference: Int, initial: History.Section,
         initialKey: History.Difference.Key?, pinned: Int?,
         compare: @escaping (History.Section, History.Difference.Key, Int, Int) -> Void) {
        self.records = records
        self.reference = reference
        self.pinned = pinned
        self.compare = compare
        _group = StudioState(wrappedValue: initial)
        _key = StudioState(wrappedValue: initialKey)
    }

    private typealias Point = History.FieldTimeline.Point

    private func clearFilters() {
        changesOnly = false
        samePlan = false
        issuesOnly = false
    }

    private func reveal(_ point: Point, visible: [Point]) {
        if !visible.contains(where: { $0.id == point.id }) { clearFilters() }
        selectedNumber = point.id
    }

    private func extrema(_ title: String, value: UInt64, points: [Point], visible: [Point]) -> some View {
        Menu(title) {
            ForEach(points.filter { $0.measurement?.value == value }) { point in
                Button("#\(point.id) · \(point.value ?? "")") { reveal(point, visible: visible) }
            }
        }
    }

    var body: some View {
        let timeline = History.FieldTimeline(records: records, section: group)
        let baseline = records.first { $0.number == reference }
        let matches = timeline.fields.filter { query.isEmpty || $0.label.localizedCaseInsensitiveContains(query) }
        let selected = matches.first { $0.id == key } ?? matches.first
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("字段历史").font(.title2.bold())
                TextField("在本组查找字段", text: $query).frame(width: 168)
                Text("\(matches.count) / \(timeline.fields.count)").monospacedDigit()
                if !query.isEmpty { Button("清除") { query = "" } }
                Spacer()
                Button("返回") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                Picker("观测组", selection: $group) {
                    ForEach(History.Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.frame(width: 210)
                if let selected {
                    Picker("字段", selection: Binding(get: { selected.id }, set: { key = $0 })) {
                        ForEach(matches) { Text($0.label).tag($0.id) }
                    }
                }
            }
            if let selected {
                let points = timeline.points(for: selected.id)
                let visible = points.filter { point in
                    if issuesOnly && !point.hasIssue { return false }
                    if samePlan {
                        guard let baseline,
                              records.first(where: { $0.number == point.id })?.plan == baseline.plan else { return false }
                    }
                    return !changesOnly || point.changed || point.previous.map { point.id - $0 > 1 } != false
                }
                HStack {
                    Toggle("起点、断档和变化", isOn: $changesOnly)
                    Toggle("异常或告警", isOn: $issuesOnly)
                    Toggle("同 A #\(reference) 参数", isOn: $samePlan).disabled(baseline == nil && !samePlan)
                    Spacer()
                    Text("\(visible.count) / \(points.count)").monospacedDigit()
                }
                let measurements = points.compactMap(\.measurement)
                if let unit = measurements.first?.unit, measurements.allSatisfy({ $0.unit == unit }),
                   let low = measurements.map(\.value).min(), let high = measurements.map(\.value).max() {
                    HStack {
                        Text("全体范围 \(low)–\(high) \(unit.rawValue) · 有效 \(measurements.count) / \(points.count)")
                            .monospacedDigit()
                        Spacer()
                        Menu("定位极值") {
                            extrema("最小值", value: low, points: points, visible: visible)
                            if low != high {
                                extrema("最大值", value: high, points: points, visible: visible)
                            }
                        }.fixedSize()
                    }
                    SmartLockBootTrend(points: points, selected: selectedNumber) { point in
                        reveal(point, visible: visible)
                    }
                }
                ScrollViewReader { proxy in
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
                                    Button("对照 #\(previous) → #\(point.id)") { compare(group, selected.id, previous, point.id) }
                                }
                            }
                            if let previous = point.previous, point.id - previous > 1 {
                                Text("两份报告之间有 \(point.id - previous - 1) 份未保留。")
                                    .foregroundStyle(.secondary)
                            }
                            Text(point.value ?? "无记录").monospacedDigit().textSelection(.enabled)
                        }.padding(.vertical, 3)
                        .listRowBackground(point.id == selectedNumber ? Color.accentColor.opacity(0.15) : Color.clear)
                        .id(point.id)
                    }
                    .overlay {
                        if visible.isEmpty {
                            Button("没有匹配项，清除列表筛选") { clearFilters() }
                        }
                    }
                    .onChange(of: selectedNumber) { _, number in
                        if let number { proxy.scrollTo(number, anchor: .center) }
                    }
                }
            } else {
                ContentUnavailableView(query.isEmpty ? "当前观测组没有字段" : "未找到匹配字段", systemImage: "list.bullet")
            }
            Text("按报告编号排列。每行与上一份保留的报告比较，筛选不改变参照。未保留的报告不参与推断。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 600, height: 540)
        .onChange(of: group) { _, _ in key = nil; selectedNumber = nil }
        .onChange(of: query) { _, _ in selectedNumber = nil }
        .onChange(of: key) { _, _ in selectedNumber = nil }
        .onChange(of: changesOnly) { _, enabled in if enabled { selectedNumber = nil } }
        .onChange(of: issuesOnly) { _, enabled in if enabled { selectedNumber = nil } }
        .onChange(of: samePlan) { _, enabled in if enabled { selectedNumber = nil } }
    }
}

private struct SmartLockBootTrend: View {
    typealias Point = SmartLockBootHistory.FieldTimeline.Point
    let points: [Point]
    let selected: Int?
    let reveal: (Point) -> Void

    var body: some View {
        let values = points.compactMap { $0.measurement?.value }
        if let low = values.min(), let high = values.max() {
            VStack(alignment: .leading, spacing: 4) {
                GeometryReader { geometry in
                    let width = geometry.size.width / CGFloat(max(1, points.count))
                    let positions = self.positions(width: width, low: low, high: high)
                    ZStack(alignment: .topLeading) {
                        Path { path in
                            for i in points.indices.dropFirst() {
                                guard points[i].id == points[i - 1].id + 1,
                                      let a = positions[i - 1], let b = positions[i] else { continue }
                                path.move(to: a)
                                path.addLine(to: b)
                            }
                        }.stroke(Color.accentColor.opacity(0.65), lineWidth: 1.5)
                        ForEach(points.indices, id: \.self) { i in
                            let point = points[i]
                            let x = (CGFloat(i) + 0.5) * width
                            if let position = positions[i] {
                                Button {
                                    reveal(point)
                                } label: {
                                    Image(systemName: point.hasIssue ? "exclamationmark.triangle.fill" : "circle.fill")
                                        .foregroundStyle(point.hasIssue ? Color.orange : Color.accentColor)
                                        .frame(width: 24, height: 24)
                                        .background(selected == point.id ? Color.accentColor.opacity(0.18) : Color.clear,
                                                    in: Circle())
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("报告 #\(point.id) · \(point.value ?? "")\(point.hasIssue ? " · 有告警" : "")")
                                .help("#\(point.id) · \(point.value ?? "")")
                                .position(position)
                            } else {
                                Text("—").foregroundStyle(.secondary).position(x: x, y: 36)
                            }
                            Text("#\(point.id)").font(.caption2).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.65).frame(width: width)
                                .position(x: x, y: 80)
                        }
                    }
                }.frame(height: 90)
                Text("全部保留报告按顺序等距排列。缺数与断档不连线，三角表示该报告有告警。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func positions(width: CGFloat, low: UInt64, high: UInt64) -> [CGPoint?] {
        points.indices.map { i in
            guard let value = points[i].measurement?.value else { return nil }
            let fraction = high == low ? 0.5 : Double(value - low) / Double(high - low)
            return CGPoint(x: (CGFloat(i) + 0.5) * width, y: 60 - 48 * CGFloat(fraction))
        }
    }
}

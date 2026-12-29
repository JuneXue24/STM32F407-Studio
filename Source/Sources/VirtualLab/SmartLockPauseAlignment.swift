/// Input arrays follow virtual execution order. Each index occurs once; ties pair in source order.
struct SmartLockPauseAlignment<Value>: Identifiable {
    let id: Int
    let before: Value?
    let after: Value?
    let aIndex: Int?
    let bIndex: Int?

    static func rows(_ a: [Value], _ b: [Value], time: KeyPath<Value, Int>, byTime: Bool) -> [Self] {
        var rows: [Self] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            let x = i < a.count ? a[i] : nil
            let y = j < b.count ? b[j] : nil
            var takeA = i < a.count
            var takeB = j < b.count
            if byTime, let x, let y {
                takeA = x[keyPath: time] <= y[keyPath: time]
                takeB = y[keyPath: time] <= x[keyPath: time]
            }
            rows.append(Self(id: rows.count, before: takeA ? x : nil, after: takeB ? y : nil,
                             aIndex: takeA ? i : nil, bIndex: takeB ? j : nil))
            if takeA { i += 1 }
            if takeB { j += 1 }
        }
        return rows
    }
}

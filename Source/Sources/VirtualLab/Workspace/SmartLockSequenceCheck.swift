import LabCore

@MainActor
func checkSmartLockSequence(_ bench: SmartLockBench) async throws {
    let saved = bench.sequence
    defer { bench.sequence = saved }
    var trial = SmartLockInputSequence()
    trial.undo()
    trial.append(.finger(.off), delay: 0)
    trial.append(.card(.card), delay: -1)
    guard trial.current == nil else { throw LabFailure("时间轴接受了非法输入") }
    trial.append(.finger(.normal), delay: 500)
    trial.append(.card(.card), delay: 0)
    trial.append(.finger(.absent), delay: 100)
    guard trial.steps.map(\.ms) == [0, 0, 100], trial.state.finger == .absent,
          trial.state.card == .card else { throw LabFailure("时间轴同刻输入排序错误") }
    trial.seek(0)
    trial.seek(3)
    guard trial.state.card == nil, trial.state.finger == .normal else { throw LabFailure("回退泄漏后续状态") }
    bench.sequence = trial
    await bench.previewInputs()
    guard bench.sequence.cursor == 2, bench.sequence.state.finger == .absent else {
        throw LabFailure("时间轴播放未到终点")
    }
    bench.sequence.undo()
    guard bench.sequence.cursor == 1, bench.sequence.state.finger == .normal else {
        throw LabFailure("撤销未恢复输入状态")
    }
    for _ in 0...SmartLockInputSequence.limit { trial.append(.keys(.combo), delay: 2000) }
    guard trial.full, trial.steps.count == SmartLockInputSequence.limit else { throw LabFailure("输入上限失效") }
    bench.sequence = .example
    let task = Task { await bench.previewInputs() }
    task.cancel()
    await task.value
    guard bench.sequence.cursor == 0 else { throw LabFailure("取消后仍在回放") }
}

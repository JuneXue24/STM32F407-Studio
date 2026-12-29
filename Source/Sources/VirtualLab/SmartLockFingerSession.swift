import Foundation
import LabCore

/// Only the detached Renode worker waits. Closing the window wakes it even between prompts.
final class SmartLockFingerSession: @unchecked Sendable {
    private let lock = NSCondition()
    private var stopped = false
    private var pending: Int?

    func wait(_ step: Int, notify: @Sendable () -> Void) throws {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { throw LabFailure("已取消手动按放。") }
        pending = step
        notify()
        let deadline = Date().addingTimeInterval(45)
        while pending != nil && !stopped {
            if !lock.wait(until: deadline), pending != nil {
                stopped = true
                throw LabFailure("等待手动按放超过 45 秒。")
            }
        }
        if stopped { throw LabFailure("已取消手动按放。") }
    }

    func submit(_ step: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped, pending == step else { return false }
        pending = nil
        lock.signal()
        return true
    }

    func cancel() {
        lock.lock()
        stopped = true
        lock.signal()
        lock.unlock()
    }
}

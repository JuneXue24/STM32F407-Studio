import Foundation

/// Renode 保留最近 64 次已确认写入。快照不清空队列，刷新不会追加旧样本。
package struct MemoryWriteJournal {
    package let events: [MemoryWriteEvent]
    package let dropped: Int

    package init(_ report: String, map: MemoryMap) throws {
        let rows = report.split(whereSeparator: \.isNewline)
        guard let header = rows.first, let lost = Int(header), lost >= 0, lost <= Int.max - 64,
              rows.count <= 65, lost == 0 || rows.count == 65 else {
            throw LabFailure("DMA 内存写记录长度无效。")
        }
        dropped = lost
        var writes: [MemoryWriteEvent] = []
        // 同一缓冲区的连续写入只查一次 ELF 对象集合。重名或同范围别名不猜测。
        var resolved: [UInt32: String] = [:]
        var unknown = Set<UInt32>()
        for (offset, row) in rows.dropFirst().enumerated() {
            let f = row.split(separator: ",", omittingEmptySubsequences: false)
            guard f.count == 6, let ns = UInt64(f[0]), let controller = Int(f[1]),
                  let stream = Int(f[2]), DMAStream(controller, stream) != nil,
                  let origin = UInt32(f[3]), let address = UInt32(f[4]),
                  let width = Int(f[5]), [1, 2, 4].contains(width), origin <= address,
                  (address - origin).isMultiple(of: UInt32(width)) else {
                throw LabFailure("DMA 内存写事件格式无效。")
            }
            // 每个字节都沿用本轮缓冲区起点，不能在越界后自动改认下一个全局对象。
            if resolved[origin] == nil && !unknown.contains(origin) {
                let objects = map.regions.filter { region in
                    [.sramObject, .userWatched, .reservedSentinel].contains(region.kind)
                        && region.contains(address: origin)
                }
                if let region = objects.min(by: { $0.byteLength < $1.byteLength }),
                   objects.filter({ $0.byteLength == region.byteLength }).count == 1,
                   map.regions.filter({ $0.name == region.name }).count == 1 {
                    resolved[origin] = region.name
                } else {
                    unknown.insert(origin)
                }
            }
            writes.append(MemoryWriteEvent(address: address, byteLength: width,
                source: .dma(controller: controller, stream: stream), virtualTimeUS: ns / 1000,
                expectedRegionName: resolved[origin], sequence: lost + offset, dmaOrigin: origin))
        }
        events = writes
    }
}

extension LabSession {
    func memoryWrites(in map: MemoryMap) throws -> MemoryWriteJournal {
        _ = try tagged("sysbus.trace RAMWriteSnapshot", "WRITES_")
        let file = directory.appendingPathComponent("trace.writes")
        return try MemoryWriteJournal(String(contentsOf: file, encoding: .utf8), map: map)
    }

    func recordDebugWrite(at address: UInt32, timeUS: UInt64) {
        if debugWrites.count == 32 {
            debugWrites.removeFirst()
            debugWritesLost += 1
        }
        debugWrites.append(MemoryWriteEvent(address: address, byteLength: 4, source: .debugger,
                                           virtualTimeUS: timeUS, sequence: debugWritesLost + debugWrites.count))
    }
}

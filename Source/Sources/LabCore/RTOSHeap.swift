import Foundation

/// Single contiguous Cortex-M heap_4. Never dereference a link supplied by the target.
public struct RTOSHeap: Sendable, Equatable, Codable {
    public struct Block: Identifiable, Sendable, Equatable, Codable {
        public let id: UInt32
        public let size: Int
        public let free: Bool
    }
    public let blocks: [Block]
    public let capacity: Int
    public let free: Int
    public let minimumFree: Int
    public var used: Int { capacity-free }
    public var largest: Int { blocks.filter(\.free).map(\.size).max() ?? 0 }
    public var freeCount: Int { blocks.filter(\.free).count }

    public enum Allocation: String, Sendable {
        case fits = "存在可用连续块"
        case fragmented = "总量足够，连续块不足"
        case insufficient = "空闲总量不足"
    }

    /// 适用于此处已验证的 32 位 heap_4 布局。空闲块统计含 8 B 块头。
    public var maximumPayload: Int { max(0, largest - 8) }

    public static func requiredBytes(for payload: Int) -> Int? {
        // 最高位标记已分配，向上取整后不能侵入该位。
        guard (1...0x7fff_fff0).contains(payload) else { return nil }
        return (payload + 8 + 7) & ~7
    }

    public func allocation(for payload: Int) -> Allocation? {
        guard let required = Self.requiredBytes(for: payload) else { return nil }
        if required > free { return .insufficient }
        return required > largest ? .fragmented : .fits
    }

    static func decode(base: UInt32, data: Data, end: UInt32, first: UInt32,
                       available: UInt32, minimum: UInt32) throws -> Self {
        let invalid = LabFailure("堆块与内核计数不一致。请确认使用 heap_4，或推进 1 ms 避开分配与释放过程。")
        guard FlashComparison.validBuffer(base,count: data.count), data.count >= 24,
              end == ((base + UInt32(data.count) - 8) & ~UInt32(7)),
              minimum <= available else { throw invalid }
        let start = (base + 7) & ~UInt32(7)
        let bytes = Array(data)
        func word(_ address: UInt32) -> UInt32 {
            let i = Int(address-base)
            var result: UInt32 = 0
            for k in 0..<4 { result |= UInt32(bytes[i+k]) << (8*k) }
            return result
        }
        guard end > start, word(end) == 0, word(end+4) == 0 else { throw invalid }
        var cursor = start, nextFree = first, sum = 0
        var blocks: [Block] = []
        while cursor < end {
            let next = word(cursor), raw = word(cursor+4), length = raw & 0x7fff_ffff
            let free = raw == length
            guard length >= 16, length % 8 == 0, length <= end-cursor else { throw invalid }
            if free {
                guard nextFree == cursor, next > cursor, next <= end, blocks.last?.free != true else { throw invalid }
                nextFree = next
                sum += Int(length)
            } else if next != 0 { throw invalid }
            blocks.append(Block(id: cursor,size: Int(length),free: free))
            cursor += length
        }
        guard nextFree == end, sum == Int(available) else { throw invalid }
        return Self(blocks: blocks, capacity: Int(end-start), free: sum, minimumFree: Int(minimum))
    }
}

extension RTOSDebugInfo {
    func heap(read: ([UInt32]) throws -> [UInt32], bytes: (UInt32,Int) throws -> Data) throws -> RTOSHeap {
        let missing = LabFailure("需要带 heap_4 调试信息的 32 位固件，保留 ucHeap、xStart、pxEnd 和空闲字节计数。")
        guard let area = object("ucHeap"), let head = object("xStart"), head.size == 8,
              let link = try? record("A_BLOCK_LINK"), link.size == 8,
              link.offsets["pxNextFreeBlock"] == 0, link.offsets["xBlockSize"] == 4 else { throw missing }
        let fields = try ["pxEnd","xFreeBytesRemaining","xMinimumEverFreeBytesRemaining"].map { name -> UInt32 in
            guard let symbol = object(name), symbol.size == 4 else { throw missing }
            return symbol.address
        }
        let values = try read(fields + [head.address])
        guard values.count == 4, values[0] != 0 else { throw missing }
        return try RTOSHeap.decode(base: area.address,data: bytes(area.address,area.size),end: values[0],
                                   first: values[3],available: values[1],minimum: values[2])
    }
}

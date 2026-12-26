import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

public struct LabFailure: LocalizedError, Equatable {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

public struct Firmware: Sendable {
    public let profile: BoardProfile
    public let url: URL
    public let entry: UInt32
    public let stackPointer: UInt32
    public let resetVector: UInt32
    public let vectorAddress: UInt32
    public let loadBytes: Int
    public let hasSymbols: Bool
    let data: Data
    #if canImport(CryptoKit) || canImport(Crypto)
    public let sha256: String
    #endif

    public init(url: URL, profile: BoardProfile = .xyd407) throws {
        let fileInfo = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard fileInfo.isRegularFile == true, let size = fileInfo.fileSize, (52...32_000_000).contains(size) else {
            throw LabFailure("请选择有效的 AXF 或 ELF 文件，最大 32 MB。")
        }
        try self.init(data: Data(contentsOf: url), url: url, profile: profile)
    }

    init(data: Data, url: URL, profile: BoardProfile = .xyd407) throws {
        self.profile = profile
        self.url = url
        self.data = data
        let bytes = [UInt8](data)
        func half(_ offset: Int) -> UInt32 { UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8) }
        func word(_ offset: Int) -> UInt32 { half(offset) | (half(offset + 2) << 16) }
        guard bytes.count >= 52, Array(bytes[0..<7]) == [0x7F, 69, 76, 70, 1, 1, 1],
              half(16) == 2, half(18) == 40, word(20) == 1 else {
            throw LabFailure("固件必须是 32 位小端 ARM ELF 可执行文件。")
        }
        entry = word(24)
        let programOffset = Int(word(28))
        let programSize = Int(half(42))
        let programCount = Int(half(44))
        guard programSize >= 32, programCount > 0, programOffset >= 52,
              programOffset + programSize * programCount <= bytes.count else {
            throw LabFailure("ELF 程序段表损坏。")
        }
        func inMemory(_ address: UInt32, _ count: Int, _ allowed: Range<UInt32>) -> Bool {
            allowed.contains(address) && UInt64(address) + UInt64(count) <= UInt64(allowed.upperBound)
        }
        var vector: (UInt32, UInt32, UInt32)?
        var loadBytes = 0
        for index in 0..<programCount {
            let header = programOffset + index * programSize
            guard word(header) == 1 else { continue }
            let offset = Int(word(header + 4))
            let virtual = word(header + 8)
            let address = word(header + 12) == 0 ? virtual : word(header + 12)
            let fileSize = Int(word(header + 16))
            let memorySize = Int(word(header + 20))
            guard memorySize > 0 else { continue }
            guard fileSize <= memorySize, offset + fileSize <= bytes.count,
                  ([profile.flash] + profile.ramBanks).contains(where: { inMemory(address, fileSize, $0) }),
                  ([profile.flash] + profile.ramBanks).contains(where: { inMemory(virtual, memorySize, $0) }) else {
                throw LabFailure(String(format: "加载段 0x%08X 超出 \(profile.name) 的内存范围或文件已截断。", address))
            }
            loadBytes += fileSize
            if fileSize >= 8, (profile.flash.contains(address) || profile.sram.contains(address)), address & 0x1ff == 0 {
                let stack = word(offset)
                let reset = word(offset + 4)
                let stackValid = profile.ramBanks.contains { stack > $0.lowerBound && stack <= $0.upperBound }
                if stackValid, stack & 7 == 0, reset & 1 == 1, (profile.flash.contains(reset & ~1) || profile.sram.contains(reset & ~1)),
                   vector.map({ address < $0.0 }) ?? true {
                    vector = (address, stack, reset)
                }
            }
        }
        guard let vector, loadBytes > 0 else {
            throw LabFailure("Flash 或 SRAM 中没有可识别的 Cortex-M 启动向量。请检查初始 MSP、复位向量及链接地址。")
        }
        let sectionOffset = Int(word(32))
        let sectionSize = Int(half(46))
        let sectionCount = Int(half(48))
        hasSymbols = sectionOffset >= 52 && sectionSize >= 40 && sectionCount > 0
            && sectionOffset + sectionSize * sectionCount <= bytes.count
            && (0..<sectionCount).contains { word(sectionOffset + $0 * sectionSize + 4) == 2 }
        (vectorAddress, stackPointer, resetVector) = vector
        self.loadBytes = loadBytes
        #if canImport(CryptoKit) || canImport(Crypto)
        // Firmware bytes are immutable. Avoid rehashing the ELF on each UI refresh.
        sha256 = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #endif
    }
}

public func hex(_ value: UInt32) -> String { String(format: "0x%08X", value) }

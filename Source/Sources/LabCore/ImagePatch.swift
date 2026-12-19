import Foundation

public struct ImagePatch: Sendable {
    public let address: Int
    public let bytes: Data

    public init(address: Int, input: String, ascii: Bool, chip: MediaChip, norModel: NORFlashModel = .w25q64) throws {
        let size = chip.imageSize(norModel: norModel)
        guard size > 0, (0..<size).contains(address) else {
            throw LabFailure("起始地址超出镜像。")
        }
        if ascii {
            guard input.utf8.allSatisfy({ (32...126).contains($0) }) else {
                throw LabFailure("请输入可打印 ASCII 字符。其他字节请使用 HEX。")
            }
            bytes = Data(input.utf8)
        } else {
            bytes = try LineEnding.none.decodeHex(input, maximum: 256)
        }
        guard (1...256).contains(bytes.count), bytes.count <= size - address else {
            throw LabFailure("每次可覆盖 1 至 256 字节，请勿超出镜像末尾。")
        }
        self.address = address
    }

    public static func ascii(_ bytes: Data) -> String {
        String(decoding: bytes.map { (32...126).contains($0) ? $0 : 46 }, as: UTF8.self)
    }

    public func save(chip: MediaChip, folder: URL, original: Data, norModel: NORFlashModel = .w25q64) throws -> URL {
        let url = chip.imageURL(in: folder, norModel: norModel)
        let size = chip.imageSize(norModel: norModel)
        guard original.count == size, address < original.count,
              bytes.count <= original.count - address, try chip.readImage(url, norModel: norModel) == original else {
            throw LabFailure("镜像已变化，请刷新后重新编辑。")
        }
        var edited = original
        edited.replaceSubrange(address..<(address+bytes.count), with: bytes)
        guard edited != original else { throw LabFailure("所选字节没有变化。") }
        let backup = url.appendingPathExtension(UUID().uuidString + ".bak")
        try FileManager.default.copyItem(at: url, to: backup)
        try edited.write(to: url, options: .atomic)
        return backup
    }
}

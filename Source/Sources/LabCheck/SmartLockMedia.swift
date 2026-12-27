import Foundation
import LabCore

/// Optional local teaching images. Never pass a user path to a Renode command.
struct SmartLockMedia {
    private let source: URL?
    private let destination: URL?

    init(device: String, arguments: inout [String]) throws {
        func take(_ flag: String) throws -> URL? {
            guard let i = arguments.firstIndex(of: flag) else { return nil }
            guard i > 0, arguments.lastIndex(of: flag) == i,
                  arguments.indices.contains(i + 1), !arguments[i + 1].hasPrefix("--"),
                  (arguments[i + 1] as NSString).pathExtension.lowercased() == "bin" else {
                throw LabFailure("\(flag) 仅限指定一次，需提供 .bin 文件名。")
            }
            let url = URL(fileURLWithPath: arguments[i + 1])
            arguments.removeSubrange(i...i+1)
            return url
        }
        source = try take("--\(device)-in")
        destination = try take("--\(device)-out")
        if let destination, FileManager.default.fileExists(atPath: destination.path) {
            throw LabFailure("请使用未占用的 .bin 文件名，原镜像不会被覆盖。")
        }
    }

    func seed(capacity: Int?, bundled: Bool) throws -> Data? {
        guard source != nil || destination != nil else { return nil }
        guard let capacity else { throw LabFailure("存储镜像需要接入对应型号。") }
        guard let source else { return Data(repeating: 0xff, count: capacity) }
        guard !bundled else { throw LabFailure("内置存储自检要求空白介质，导入镜像需要指定教学固件。") }
        let info = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, info.fileSize == capacity else {
            throw LabFailure("请选择与所选型号容量一致的普通 .bin 文件（\(capacity) B）。")
        }
        let handle = try FileHandle(forReadingFrom: source)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: capacity + 1), data.count == capacity else {
            throw LabFailure("存储镜像长度不符。")
        }
        return data
    }

    func export(_ data: Data?) throws {
        guard let destination else { return }
        guard let data else { throw LabFailure("缺少存储快照。") }
        try data.write(to: destination, options: .withoutOverwriting)
        print("已保存教学镜像 · \(data.count) B")
    }
}

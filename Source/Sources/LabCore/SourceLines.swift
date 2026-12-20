import Foundation

public struct SourceLocation: Equatable, Sendable {
    public let file: String
    public let line: Int
    public let directory: String
    public let compilationUnit: Int
    public let fileIndex: Int
    public let fileID: String

    public init(file: String, line: Int, directory: String = "", compilationUnit: Int = 0,
                fileIndex: Int = 0, fileID: String? = nil) {
        self.file = file
        self.line = line
        self.directory = directory
        self.compilationUnit = compilationUnit
        self.fileIndex = fileIndex
        if let fileID {
            self.fileID = fileID
        } else {
            let joined = SourcePathRemapper.joinPath(directory: directory, file: file)
            let normalized = SourcePathRemapper.normalizePath(joined).path
            self.fileID = "cu\(compilationUnit):\(normalized)"
        }
    }

    public var normalizedPath: String {
        let joined = SourcePathRemapper.joinPath(directory: directory, file: file)
        return SourcePathRemapper.normalizePath(joined).path
    }

    public var basename: String {
        let norm = normalizedPath
        return norm.split(separator: "/").last.map(String.init) ?? norm
    }
}

public struct SourceAddressRange: Equatable, Sendable {
    public let start: UInt32
    public let end: UInt32

    public init(start: UInt32, end: UInt32) {
        self.start = start
        self.end = end
    }

    public func contains(_ address: UInt32) -> Bool {
        address >= start && address < end
    }
}

public struct SourceFileDescriptor: Equatable, Identifiable, Sendable {
    public let id: String
    public let compilationUnit: Int
    public let fileIndex: Int
    public let rawFile: String
    public let directory: String
    public let normalizedPath: String
    public let windowsDrive: String?
    public let basename: String
    public let displayName: String
    public let hasSameNameCollision: Bool
    public let addressRanges: [SourceAddressRange]
    public let executableLines: [Int]
}

public struct SourceCompilationUnit: Equatable, Identifiable, Sendable {
    public let id: Int
    public let dwarfVersion: Int
    public let includeDirectories: [String]
    public let files: [SourceFileDescriptor]
    public let addressRanges: [SourceAddressRange]
    public let rowCount: Int
}

public struct OptimizedLineJump: Equatable, Sendable {
    public let address: UInt32
    public let previousAddress: UInt32
    public let fileID: String
    public let fromLine: Int
    public let toLine: Int
    public let reason: String
}

public enum SourceResolutionStatus: Equatable, Sendable {
    case resolved(fileID: String, localURL: URL?, line: Int)
    case optimizedLineJump(fileID: String, localURL: URL?, previousLine: Int, currentLine: Int, reason: String)
    case sourceFileMissing(fileID: String, expectedPath: String, line: Int, reason: String)
    case noLineCoverage(address: UInt32, reason: String)
}

public struct SourceResolution: Equatable, Sendable {
    public let address: UInt32
    public let location: SourceLocation?
    public let fileDescriptor: SourceFileDescriptor?
    public let localURL: URL?
    public let status: SourceResolutionStatus
    public let preservesAddressView: Bool

    public init(address: UInt32, location: SourceLocation?, fileDescriptor: SourceFileDescriptor?,
                localURL: URL?, status: SourceResolutionStatus, preservesAddressView: Bool = true) {
        self.address = address
        self.location = location
        self.fileDescriptor = fileDescriptor
        self.localURL = localURL
        self.status = status
        self.preservesAddressView = preservesAddressView
    }

    public var reason: String? {
        switch status {
        case .resolved: return nil
        case .optimizedLineJump(_, _, _, _, let reason): return reason
        case .sourceFileMissing(_, _, _, let reason): return reason
        case .noLineCoverage(_, let reason): return reason
        }
    }

    public var isOptimizedJump: Bool {
        if case .optimizedLineJump = status { return true }
        return false
    }
}

/// 工程根目录重映射：处理 Windows 盘符、反斜杠、同名文件目录消歧与中文 UTF-8 路径。
/// 永不自动读取 ELF 内嵌的绝对主机路径，仅在显式设置的工程根目录或手动映射下解析本地文件。
public struct SourcePathRemapper: Equatable, Sendable {
    public var projectRoot: URL?
    public var manualMappings: [String: URL]

    public init(projectRoot: URL? = nil, manualMappings: [String: URL] = [:]) {
        self.projectRoot = projectRoot
        self.manualMappings = manualMappings
    }

    public static func normalizePath(_ raw: String) -> (path: String, windowsDrive: String?) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\", with: "/")
        var drive: String?
        if text.count >= 2 {
            let chars = Array(text)
            if chars[1] == ":" && chars[0].isASCII && chars[0].isLetter {
                drive = String(chars[0]).uppercased() + ":"
                text = String(chars.dropFirst(2))
            }
        }
        let isAbsolute = text.hasPrefix("/")
        var parts: [String] = []
        for component in text.split(separator: "/", omittingEmptySubsequences: true) {
            let token = String(component)
            if token == "." { continue }
            if token == ".." {
                if let last = parts.last, last != ".." {
                    parts.removeLast()
                } else if !isAbsolute {
                    parts.append("..")
                }
            } else {
                parts.append(token)
            }
        }
        let joined = (isAbsolute ? "/" : "") + parts.joined(separator: "/")
        return (joined, drive)
    }

    public static func joinPath(directory: String, file: String) -> String {
        let trimmedFile = file.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDir = directory.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedDir.isEmpty { return trimmedFile }
        if trimmedFile.hasPrefix("/") || trimmedFile.hasPrefix("\\") { return trimmedFile }
        let fileChars = Array(trimmedFile)
        if fileChars.count >= 2 && fileChars[1] == ":" && fileChars[0].isASCII && fileChars[0].isLetter {
            return trimmedFile
        }
        let dirNorm = trimmedDir.replacingOccurrences(of: "\\", with: "/")
        let sep = dirNorm.hasSuffix("/") ? "" : "/"
        return dirNorm + sep + trimmedFile
    }

    public func resolveLocalURL(for descriptor: SourceFileDescriptor) -> URL? {
        let fm = FileManager.default
        if let mapped = manualMappings[descriptor.id], fm.fileExists(atPath: mapped.path) {
            return mapped
        }
        guard let root = projectRoot else { return nil }
        let components = descriptor.normalizedPath
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
            .filter { $0 != ".." && $0 != "." }
        guard !components.isEmpty else { return nil }

        // 从最长相对后缀向最短后缀匹配，优先保留目录层级，避免两个同名 C 文件互相覆盖。
        let minComponents = descriptor.hasSameNameCollision && components.count >= 2 ? 2 : 1
        for startIndex in 0...(components.count - minComponents) {
            let suffix = components[startIndex...]
            var candidate = root
            for part in suffix {
                candidate.appendPathComponent(part)
            }
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: candidate.path, isDirectory: &isDir), !isDir.boolValue {
                return candidate
            }
        }
        return nil
    }
}

/// 合成 DWARF v4 `.debug_line` 编译单元描述（用于离线自检与单元测试）。
public struct SyntheticDWARFUnit: Sendable {
    public struct FileEntry: Sendable {
        public let name: String
        public let directoryIndex: Int
        public init(name: String, directoryIndex: Int = 0) {
            self.name = name
            self.directoryIndex = directoryIndex
        }
    }
    public struct LineRow: Sendable {
        public let address: UInt32
        public let fileIndex: Int
        public let line: Int
        public init(address: UInt32, fileIndex: Int, line: Int) {
            self.address = address
            self.fileIndex = fileIndex
            self.line = line
        }
    }
    public let includeDirectories: [String]
    public let files: [FileEntry]
    public let rows: [LineRow]
    public let endAddress: UInt32

    public init(includeDirectories: [String], files: [FileEntry], rows: [LineRow], endAddress: UInt32) {
        self.includeDirectories = includeDirectories
        self.files = files
        self.rows = rows
        self.endAddress = endAddress
    }
}

// Only decode 32-bit DWARF 2–4 line tables. Never open filenames from an ELF automatically.
public struct SourceLines: Sendable {
    private struct Row: Sendable {
        let start: UInt32
        let end: UInt32
        let source: SourceLocation
    }

    public let firmwareSHA256: String
    public let compilationUnits: [SourceCompilationUnit]
    public let files: [SourceFileDescriptor]
    public let addressRanges: [SourceAddressRange]

    private var rows: [Row] = []
    private var descriptorsByID: [String: SourceFileDescriptor] = [:]

    public var isEmpty: Bool { rows.isEmpty }

    public init(firmware: Firmware) {
        self.firmwareSHA256 = firmware.sha256
        var decodedRows: [Row] = []
        var rawUnits: [(id: Int, version: Int, dirs: [String], files: [(index: Int, rawFile: String, dir: String, fileID: String, normPath: String, drive: String?, base: String)], ranges: [SourceAddressRange], rowCount: Int)] = []

        let bytes = Array(firmware.data)
        func u16(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i+1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i+2) << 16 }
        if bytes.count >= 52 {
            let offset = u32(32), size = u16(46), count = u16(48), names = u16(50)
            if size >= 40, names < count, offset + count * size <= bytes.count {
                let table = offset + names * size
                let strings = u32(table+16), length = u32(table+20)
                if strings + length <= bytes.count {
                    let target = Array(".debug_line".utf8) + [0]
                    for index in 0..<count {
                        let section = offset + index * size
                        let name = strings + u32(section)
                        guard name + target.count <= strings + length,
                              bytes[name..<name+target.count].elementsEqual(target) else { continue }
                        let start = u32(section+16), end = start + u32(section+20)
                        guard end <= bytes.count else { break }
                        var pos = start
                        var cuIndex = 0
                        while pos + 4 <= end && decodedRows.count < 250_000 {
                            let unitLen = u32(pos)
                            let next = pos + 4 + unitLen
                            guard unitLen > 0, next <= end else { break }
                            var reader = LineReader(bytes: bytes, i: pos + 4, end: next)
                            if let unit = try? Self.decodeUnit(&reader, cuIndex: cuIndex, rows: &decodedRows) {
                                rawUnits.append(unit)
                                cuIndex += 1
                            }
                            pos = next
                        }
                        decodedRows.sort { $0.start < $1.start }
                        break
                    }
                }
            }
        }

        // 统计每个 fileID 覆盖的地址区间与可执行行号
        var fileRanges: [String: [SourceAddressRange]] = [:]
        var fileLines: [String: Set<Int>] = [:]
        for row in decodedRows {
            fileRanges[row.source.fileID, default: []].append(SourceAddressRange(start: row.start, end: row.end))
            if DebugAddress.code(row.start) {
                fileLines[row.source.fileID, default: []].insert(row.source.line)
            }
        }

        // 统计同名文件碰撞（按小写 basename 判断，兼容 Windows 大小写不敏感路径）
        var basenameCounts: [String: Int] = [:]
        var seenFileIDs = Set<String>()
        for unit in rawUnits {
            for f in unit.files where seenFileIDs.insert(f.fileID).inserted {
                basenameCounts[f.base.lowercased(), default: 0] += 1
            }
        }

        var builtUnits: [SourceCompilationUnit] = []
        var allDescriptors: [SourceFileDescriptor] = []
        var byID: [String: SourceFileDescriptor] = [:]
        var allRanges: [SourceAddressRange] = []

        for unit in rawUnits {
            var unitDescriptors: [SourceFileDescriptor] = []
            for f in unit.files {
                let merged = Self.mergeRanges(fileRanges[f.fileID] ?? [])
                let hasCollision = (basenameCounts[f.base.lowercased()] ?? 0) > 1
                let display = Self.disambiguatedName(normalizedPath: f.normPath, basename: f.base,
                                                     compilationUnit: unit.id, hasCollision: hasCollision)
                let desc = SourceFileDescriptor(
                    id: f.fileID,
                    compilationUnit: unit.id,
                    fileIndex: f.index,
                    rawFile: f.rawFile,
                    directory: f.dir,
                    normalizedPath: f.normPath,
                    windowsDrive: f.drive,
                    basename: f.base,
                    displayName: display,
                    hasSameNameCollision: hasCollision,
                    addressRanges: merged,
                    executableLines: (fileLines[f.fileID] ?? []).sorted()
                )
                unitDescriptors.append(desc)
                if byID[desc.id] == nil {
                    byID[desc.id] = desc
                    allDescriptors.append(desc)
                }
            }
            let unitMergedRanges = Self.mergeRanges(unit.ranges)
            allRanges.append(contentsOf: unitMergedRanges)
            builtUnits.append(SourceCompilationUnit(
                id: unit.id,
                dwarfVersion: unit.version,
                includeDirectories: unit.dirs,
                files: unitDescriptors,
                addressRanges: unitMergedRanges,
                rowCount: unit.rowCount
            ))
        }

        self.rows = decodedRows
        self.compilationUnits = builtUnits
        self.files = allDescriptors
        self.descriptorsByID = byID
        self.addressRanges = Self.mergeRanges(allRanges)
    }

    // First instruction of each distinct run of a source line, including inlined copies.
    public func breakpoints(file: String) -> [Int: Set<UInt32>] {
        var result: [Int: Set<UInt32>] = [:]
        var last: Row?
        for row in rows {
            defer { last = row }
            let matched = row.source.file == file || row.source.fileID == file || row.source.normalizedPath == file
            guard matched, DebugAddress.code(row.start) else { continue }
            if last?.end == row.start && last?.source == row.source { continue }
            result[row.source.line, default: []].insert(row.start)
        }
        return result
    }

    /// 按唯一 `fileID` 获取行断点，确保不同目录下的两个同名 C 文件绝不串扰。
    public func breakpoints(fileID: String) -> [Int: Set<UInt32>] {
        var result: [Int: Set<UInt32>] = [:]
        var last: Row?
        for row in rows {
            defer { last = row }
            guard row.source.fileID == fileID, DebugAddress.code(row.start) else { continue }
            if last?.end == row.start && last?.source == row.source { continue }
            result[row.source.line, default: []].insert(row.start)
        }
        return result
    }

    public func lookup(_ address: UInt32) -> SourceLocation? {
        var lo = 0, hi = rows.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if rows[mid].start <= address { lo = mid + 1 } else { hi = mid }
        }
        guard lo > 0, address < rows[lo-1].end else { return nil }
        return rows[lo-1].source
    }

    public func descriptor(for fileID: String) -> SourceFileDescriptor? {
        descriptorsByID[fileID]
    }

    public func descriptor(for location: SourceLocation) -> SourceFileDescriptor? {
        descriptorsByID[location.fileID]
    }

    /// 扫描行表中的编译优化非单调行号跳跃（如 `-O1`/`-O2` 指令重排导致相邻地址行号倒退）。
    public func detectOptimizedLineJumps(in fileID: String? = nil) -> [OptimizedLineJump] {
        var jumps: [OptimizedLineJump] = []
        var previous: Row?
        for row in rows {
            if let filter = fileID, row.source.fileID != filter { continue }
            defer { previous = row }
            guard let prev = previous, prev.source.fileID == row.source.fileID else { continue }
            // 仅在紧邻指令流（间隔 <= 16 字节）内出现行号倒退时视为优化导致的非单调跳跃
            if row.start >= prev.end && (row.start - prev.end) <= 16 && row.source.line < prev.source.line {
                jumps.append(OptimizedLineJump(
                    address: row.start,
                    previousAddress: prev.start,
                    fileID: row.source.fileID,
                    fromLine: prev.source.line,
                    toLine: row.source.line,
                    reason: "编译器优化导致行号从第 \(prev.source.line) 行跳回第 \(row.source.line) 行（\(hex(prev.start)) → \(hex(row.start))），已保留地址与反汇编视图。"
                ))
            }
        }
        return jumps
    }

    /// 综合解析指定 PC 地址的源码状态：区分正常定位、优化行号跳跃、源文件丢失与无行号表覆盖，并始终保留地址视图。
    public func resolve(_ address: UInt32, remapper: SourcePathRemapper = .init(),
                        previous: SourceLocation? = nil, previousPC: UInt32? = nil,
                        requireLocalFile: Bool = true) -> SourceResolution {
        guard let location = lookup(address) else {
            let reason = isEmpty
                ? "固件未包含可解析的 DWARF 2–4 行号表，已保留地址与反汇编视图。"
                : "地址 \(hex(address)) 不在 DWARF 行号表覆盖区间内，已保留地址与反汇编视图。"
            return SourceResolution(
                address: address,
                location: nil,
                fileDescriptor: nil,
                localURL: nil,
                status: .noLineCoverage(address: address, reason: reason),
                preservesAddressView: true
            )
        }
        let desc = descriptorsByID[location.fileID]
        let localURL = desc.flatMap { remapper.resolveLocalURL(for: $0) }

        if let prev = previous, let prevPC = previousPC,
           prev.fileID == location.fileID,
           address > prevPC, (address - prevPC) <= 32,
           location.line < prev.line {
            let reason = "优化后行号非单调跳跃（第 \(prev.line) 行 → 第 \(location.line) 行，\(hex(prevPC)) → \(hex(address))），已保留地址与反汇编视图。"
            return SourceResolution(
                address: address,
                location: location,
                fileDescriptor: desc,
                localURL: localURL,
                status: .optimizedLineJump(fileID: location.fileID, localURL: localURL,
                                           previousLine: prev.line, currentLine: location.line, reason: reason),
                preservesAddressView: true
            )
        }

        if requireLocalFile && localURL == nil {
            let display = desc?.displayName ?? location.basename
            let expected = desc?.normalizedPath ?? location.normalizedPath
            let collisionHint = desc?.hasSameNameCollision == true
                ? "（检测到同名 C 文件，请通过工程根目录重映射或按目录分别指定）"
                : ""
            let reason = "源文件丢失或尚未映射：\(display)（DWARF 路径：\(expected)）\(collisionHint)，已保留地址与反汇编视图。"
            return SourceResolution(
                address: address,
                location: location,
                fileDescriptor: desc,
                localURL: nil,
                status: .sourceFileMissing(fileID: location.fileID, expectedPath: expected,
                                           line: location.line, reason: reason),
                preservesAddressView: true
            )
        }

        return SourceResolution(
            address: address,
            location: location,
            fileDescriptor: desc,
            localURL: localURL,
            status: .resolved(fileID: location.fileID, localURL: localURL, line: location.line),
            preservesAddressView: true
        )
    }

    private static func disambiguatedName(normalizedPath: String, basename: String,
                                          compilationUnit: Int, hasCollision: Bool) -> String {
        guard hasCollision else { return basename }
        let parts = normalizedPath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        if parts.count >= 2 {
            return parts.suffix(2).joined(separator: "/")
        }
        return "CU\(compilationUnit)/\(basename)"
    }

    private static func mergeRanges(_ input: [SourceAddressRange]) -> [SourceAddressRange] {
        let sorted = input.filter { $0.start < $0.end }.sorted { $0.start < $1.start }
        var merged: [SourceAddressRange] = []
        for r in sorted {
            if let last = merged.last, r.start <= last.end {
                merged[merged.count - 1] = SourceAddressRange(start: last.start, end: max(last.end, r.end))
            } else {
                merged.append(r)
            }
        }
        return merged
    }

    private static func decodeUnit(_ r: inout LineReader, cuIndex: Int, rows: inout [Row]) throws -> (
        id: Int, version: Int, dirs: [String],
        files: [(index: Int, rawFile: String, dir: String, fileID: String, normPath: String, drive: String?, base: String)],
        ranges: [SourceAddressRange], rowCount: Int
    )? {
        let version = try r.uint(2)
        guard (2...4).contains(version) else { return nil }
        let header = try r.uint(4)
        let program = r.i + header
        let step = try r.uint(1)
        if version == 4 { guard try r.uint(1) == 1 else { return nil } }
        _ = try r.uint(1)
        let base = Int(Int8(truncatingIfNeeded: try r.uint(1)))
        let range = try r.uint(1), first = try r.uint(1)
        guard step > 0, range > 0, first > 0, program <= r.end else { return nil }
        var lengths = [0]
        for _ in 1..<first { lengths.append(try r.uint(1)) }

        // DWARF include_directories 表：索引 0 为编译目录（空），1..N 为表项
        var includeDirs = [""]
        while r.i < program && includeDirs.count < 4096 {
            let dir = try r.string()
            if dir.isEmpty { break }
            includeDirs.append(dir)
        }

        struct FileMeta {
            let index: Int
            let rawFile: String
            let dir: String
            let fileID: String
            let normPath: String
            let drive: String?
            let base: String
        }
        func makeFileMeta(index: Int, name: String, dirIndex: Int) -> FileMeta {
            let dir = includeDirs.indices.contains(dirIndex) ? includeDirs[dirIndex] : ""
            let joined = SourcePathRemapper.joinPath(directory: dir, file: name)
            let normalized = SourcePathRemapper.normalizePath(joined)
            let fileID = "cu\(cuIndex):\(normalized.path)"
            let baseName = normalized.path.split(separator: "/").last.map(String.init) ?? normalized.path
            return FileMeta(index: index, rawFile: name, dir: dir, fileID: fileID,
                            normPath: normalized.path, drive: normalized.windowsDrive, base: baseName)
        }

        var files: [FileMeta] = [FileMeta(index: 0, rawFile: "", dir: "", fileID: "", normPath: "", drive: nil, base: "")]
        while r.i < program && files.count < 65536 {
            let name = try r.string()
            if name.isEmpty { break }
            let dirIndex = try r.leb()
            _ = try r.leb() // mtime
            _ = try r.leb() // size
            files.append(makeFileMeta(index: files.count, name: name, dirIndex: dirIndex))
        }
        guard r.i <= program else { return nil }
        r.i = program

        var pc = 0, line = 1, file = 1
        var last: (UInt32, SourceLocation)?
        var unitRanges: [SourceAddressRange] = []
        var unitRowCount = 0

        while r.i < r.end && rows.count < 250_000 {
            let op = try r.uint(1)
            var stop = false
            switch op {
            case 0:
                let length = try r.leb()
                let next = r.i + length
                guard length > 0, next <= r.end else { return nil }
                let code = try r.uint(1)
                if code == 2 && length == 5 { pc = try r.uint(4) }
                if code == 3 {
                    let name = try r.string()
                    let dirIndex = (try? r.leb()) ?? 0
                    _ = try? r.leb()
                    _ = try? r.leb()
                    guard files.count < 65536, r.i <= next else { return nil }
                    files.append(makeFileMeta(index: files.count, name: name, dirIndex: dirIndex))
                }
                r.i = next
                if code != 1 { continue }
                stop = true
            case 1: break
            case 2: pc += try r.leb() * step; guard pc <= Int(UInt32.max) else { return nil }; continue
            case 3: line += try r.leb(signed: true); continue
            case 4: file = try r.leb(); continue
            case 8: pc += ((255-first)/range)*step; continue
            case 9: pc += try r.uint(2); continue
            default:
                if op < first {
                    for _ in 0..<lengths[op] { _ = try r.leb() }
                    continue
                }
                pc += (op-first)/range*step
                line += base + (op-first)%range
            }
            guard let address = UInt32(exactly: pc) else { return nil }
            if let (start, source) = last, start < address {
                rows.append(Row(start: start, end: address, source: source))
                unitRanges.append(SourceAddressRange(start: start, end: address))
                unitRowCount += 1
            }
            last = nil
            if stop { pc = 0; line = 1; file = 1 }
            else if files.indices.contains(file), file != 0, line > 0 {
                let meta = files[file]
                let loc = SourceLocation(
                    file: meta.rawFile,
                    line: line,
                    directory: meta.dir,
                    compilationUnit: cuIndex,
                    fileIndex: file,
                    fileID: meta.fileID
                )
                last = (address, loc)
            }
        }

        let exposedFiles = files.dropFirst().map {
            (index: $0.index, rawFile: $0.rawFile, dir: $0.dir, fileID: $0.fileID,
             normPath: $0.normPath, drive: $0.drive, base: $0.base)
        }
        return (cuIndex, version, Array(includeDirs.dropFirst()), exposedFiles, unitRanges, unitRowCount)
    }

    /// 在合法 ELF32 镜像末尾附加自定义 `.debug_line` 节（供离线测试验证多 CU、同名文件、Windows/中文路径与优化跳跃）。
    public static func buildSyntheticDebugLineELF(baseFirmware: Firmware, units: [SyntheticDWARFUnit]) -> Data? {
        buildSyntheticDebugLineELF(baseELF: baseFirmware.data, units: units)
    }

    public static func buildSyntheticDebugLineELF(baseELF: Data, units: [SyntheticDWARFUnit]) -> Data? {
        guard baseELF.count >= 52 else { return nil }
        func encodeULEB(_ value: Int) -> [UInt8] {
            var v = max(0, value)
            var out: [UInt8] = []
            repeat {
                var byte = UInt8(v & 0x7F)
                v >>= 7
                if v != 0 { byte |= 0x80 }
                out.append(byte)
            } while v != 0
            return out
        }
        func encodeSLEB(_ value: Int) -> [UInt8] {
            var v = value
            var out: [UInt8] = []
            var more = true
            while more {
                var byte = UInt8(v & 0x7F)
                v >>= 7
                if (v == 0 && (byte & 0x40) == 0) || (v == -1 && (byte & 0x40) != 0) {
                    more = false
                } else {
                    byte |= 0x80
                }
                out.append(byte)
            }
            return out
        }
        func appendU16(_ buf: inout [UInt8], _ val: UInt16) {
            buf.append(UInt8(val & 0xFF)); buf.append(UInt8((val >> 8) & 0xFF))
        }
        func appendU32(_ buf: inout [UInt8], _ val: UInt32) {
            buf.append(UInt8(val & 0xFF)); buf.append(UInt8((val >> 8) & 0xFF))
            buf.append(UInt8((val >> 16) & 0xFF)); buf.append(UInt8((val >> 24) & 0xFF))
        }

        var debugLine: [UInt8] = []
        for unit in units {
            var headerBody: [UInt8] = []
            headerBody.append(2) // min_insn_length = 2
            headerBody.append(1) // max_ops_per_insn = 1 (DWARF v4)
            headerBody.append(1) // default_is_stmt
            headerBody.append(UInt8(bitPattern: Int8(-5))) // line_base
            headerBody.append(14) // line_range
            headerBody.append(13) // opcode_base
            headerBody.append(contentsOf: [0, 1, 1, 1, 1, 0, 0, 0, 1, 0, 0, 1]) // std opcode lengths
            for dir in unit.includeDirectories {
                headerBody.append(contentsOf: dir.utf8)
                headerBody.append(0)
            }
            headerBody.append(0) // end include_directories
            for file in unit.files {
                headerBody.append(contentsOf: file.name.utf8)
                headerBody.append(0)
                headerBody.append(contentsOf: encodeULEB(file.directoryIndex))
                headerBody.append(0) // mtime
                headerBody.append(0) // size
            }
            headerBody.append(0) // end file_names

            var program: [UInt8] = []
            var curLine = 1
            var curFile = 1
            for row in unit.rows {
                if row.fileIndex != curFile {
                    program.append(4) // DW_LNS_set_file
                    program.append(contentsOf: encodeULEB(row.fileIndex))
                    curFile = row.fileIndex
                }
                if row.line != curLine {
                    program.append(3) // DW_LNS_advance_line
                    program.append(contentsOf: encodeSLEB(row.line - curLine))
                    curLine = row.line
                }
                // DW_LNE_set_address
                program.append(0); program.append(5); program.append(2)
                appendU32(&program, row.address)
                program.append(1) // DW_LNS_copy
            }
            // DW_LNE_set_address(endAddress) + DW_LNE_end_sequence
            program.append(0); program.append(5); program.append(2)
            appendU32(&program, unit.endAddress)
            program.append(0); program.append(1); program.append(1)

            var unitPayload: [UInt8] = []
            appendU16(&unitPayload, 4) // DWARF v4
            appendU32(&unitPayload, UInt32(headerBody.count))
            unitPayload.append(contentsOf: headerBody)
            unitPayload.append(contentsOf: program)

            appendU32(&debugLine, UInt32(unitPayload.count))
            debugLine.append(contentsOf: unitPayload)
        }

        // 在 baseELF 末尾追加 .debug_line 节与最小 .shstrtab + 3 个 section headers
        var out = Array(baseELF)
        while out.count % 4 != 0 { out.append(0) }
        let debugLineOffset = UInt32(out.count)
        out.append(contentsOf: debugLine)

        let shstrtab: [UInt8] = [0] + Array(".shstrtab".utf8) + [0] + Array(".debug_line".utf8) + [0]
        while out.count % 4 != 0 { out.append(0) }
        let shstrtabOffset = UInt32(out.count)
        out.append(contentsOf: shstrtab)

        while out.count % 4 != 0 { out.append(0) }
        let shoff = UInt32(out.count)

        func sectionHeader(name: UInt32, type: UInt32, offset: UInt32, size: UInt32) -> [UInt8] {
            var h: [UInt8] = []
            appendU32(&h, name)
            appendU32(&h, type)
            appendU32(&h, 0) // flags
            appendU32(&h, 0) // addr
            appendU32(&h, offset)
            appendU32(&h, size)
            appendU32(&h, 0) // link
            appendU32(&h, 0) // info
            appendU32(&h, 1) // addralign
            appendU32(&h, 0) // entsize
            return h
        }
        // Section 0: NULL, Section 1: .shstrtab (offset 1), Section 2: .debug_line (offset 11)
        out.append(contentsOf: sectionHeader(name: 0, type: 0, offset: 0, size: 0))
        out.append(contentsOf: sectionHeader(name: 1, type: 3, offset: shstrtabOffset, size: UInt32(shstrtab.count)))
        out.append(contentsOf: sectionHeader(name: 11, type: 1, offset: debugLineOffset, size: UInt32(debugLine.count)))

        func patchU16(_ offset: Int, _ val: UInt16) {
            out[offset] = UInt8(val & 0xFF); out[offset + 1] = UInt8((val >> 8) & 0xFF)
        }
        func patchU32(_ offset: Int, _ val: UInt32) {
            out[offset] = UInt8(val & 0xFF); out[offset + 1] = UInt8((val >> 8) & 0xFF)
            out[offset + 2] = UInt8((val >> 16) & 0xFF); out[offset + 3] = UInt8((val >> 24) & 0xFF)
        }
        patchU32(32, shoff)   // e_shoff
        patchU16(46, 40)      // e_shentsize
        patchU16(48, 3)       // e_shnum
        patchU16(50, 1)       // e_shstrndx
        return Data(out)
    }
}

/// 按固件 SHA-256 摘要严格隔离的源码索引与根目录重映射缓存，避免切换固件后串用旧行表或旧路径。
public final class SourceIndexCache: @unchecked Sendable {
    public static let shared = SourceIndexCache()

    private let lock = NSLock()
    private var indexes: [String: SourceLines] = [:]
    private var remappers: [String: SourcePathRemapper] = [:]
    private var order: [String] = []
    private let capacity = 16

    public init() {}

    public func index(for firmware: Firmware) -> SourceLines {
        let digest = firmware.sha256
        lock.lock()
        if let hit = indexes[digest] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        let built = SourceLines(firmware: firmware)
        lock.lock()
        indexes[digest] = built
        order.removeAll { $0 == digest }
        order.append(digest)
        while order.count > capacity {
            let evicted = order.removeFirst()
            indexes.removeValue(forKey: evicted)
            remappers.removeValue(forKey: evicted)
        }
        lock.unlock()
        return built
    }

    public func cached(sha256: String) -> SourceLines? {
        lock.lock()
        defer { lock.unlock() }
        return indexes[sha256]
    }

    public func remapper(for sha256: String) -> SourcePathRemapper {
        lock.lock()
        defer { lock.unlock() }
        return remappers[sha256] ?? SourcePathRemapper()
    }

    public func setRemapper(_ remapper: SourcePathRemapper, for sha256: String) {
        lock.lock()
        defer { lock.unlock() }
        remappers[sha256] = remapper
    }

    public func clear(sha256: String? = nil) {
        lock.lock()
        defer { lock.unlock() }
        if let sha256 {
            indexes.removeValue(forKey: sha256)
            remappers.removeValue(forKey: sha256)
            order.removeAll { $0 == sha256 }
        } else {
            indexes.removeAll()
            remappers.removeAll()
            order.removeAll()
        }
    }

    public var cachedDigests: [String] {
        lock.lock()
        defer { lock.unlock() }
        return order
    }
}

private struct LineReader {
    let bytes: [UInt8]
    var i: Int
    let end: Int
    func invalid() -> LabFailure { LabFailure("无法解析 DWARF 行号表。") }
    mutating func uint(_ width: Int) throws -> Int {
        guard i + width <= end else { throw invalid() }
        var result = 0
        for shift in 0..<width { result |= Int(bytes[i]) << (8*shift); i += 1 }
        return result
    }
    mutating func leb(signed: Bool = false) throws -> Int {
        var value = 0
        for shift in stride(from: 0, through: 28, by: 7) {
            let byte = try uint(1)
            value |= (byte & 127) << shift
            if byte < 128 {
                if signed && byte & 64 != 0 { value -= 1 << (shift + 7) }
                guard value <= Int(UInt32.max), value >= Int(Int32.min) else { throw invalid() }
                return value
            }
        }
        throw invalid()
    }
    mutating func string() throws -> String {
        let start = i
        while i < end && bytes[i] != 0 { i += 1 }
        guard i < end, i-start <= 4096 else { throw invalid() }
        defer { i += 1 }
        return String(decoding: bytes[start..<i], as: UTF8.self)
    }
}

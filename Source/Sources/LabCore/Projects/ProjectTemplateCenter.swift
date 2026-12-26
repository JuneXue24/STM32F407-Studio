import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

// MARK: - 1. 工程与模板中心错误

public enum ProjectCenterError: Error, LocalizedError, Equatable {
    case migrationCancelled
    case insufficientDiskSpace(requiredBytes: UInt64, availableBytes: UInt64)
    case corruptedTemplate(id: String)
    case invalidProjectPackage(reason: String)
    case duplicateMediaResolutionFailed(name: String)

    public var errorDescription: String? {
        switch self {
        case .migrationCancelled:
            return "已取消工程版本迁移，原工程及介质保持不变。"
        case .insufficientDiskSpace(let req, let avail):
            return "磁盘空间不足（需要 \(req) B，可用 \(avail) B），原工程及介质保持不变。"
        case .corruptedTemplate(let id):
            return "内置实验模板 \(id) 校验失败或已损坏，已中止复制并保留原工程。"
        case .invalidProjectPackage(let reason):
            return "工程包结构校验失败：\(reason)"
        case .duplicateMediaResolutionFailed(let name):
            return "同名介质 \(name) 分配独立存储路径失败。"
        }
    }
}

// MARK: - 2. 只读内置实验模板中心

public struct TemplateMediaFixture: Codable, Equatable, Sendable {
    public let id: String
    public let kind: ProjectMediaKind
    public let displayName: String
    public let payload: Data

    public init(id: String, kind: ProjectMediaKind, displayName: String, payload: Data) {
        self.id = id
        self.kind = kind
        self.displayName = displayName
        self.payload = payload
    }

    public var sha256: String {
        SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
    }
}

/// 内置只读实验模板定义（实验时始终复制到用户工程，永不直接改写模板本体）。
public struct ExperimentTemplate: Equatable, Sendable {
    public let id: String
    public let title: String
    public let category: String
    public let version: String
    public let boardFamily: String
    public let instrumentPresetID: String
    public let notes: String
    public let isEmptyRack: Bool
    public let mediaFixtures: [TemplateMediaFixture]
    public let contentSHA256: String
    public let isReadOnly: Bool = true

    public init(
        id: String,
        title: String,
        category: String,
        version: String,
        boardFamily: String,
        instrumentPresetID: String,
        notes: String,
        isEmptyRack: Bool = false,
        mediaFixtures: [TemplateMediaFixture] = [],
        contentSHA256: String? = nil
    ) {
        self.id = id
        self.title = title
        self.category = category
        self.version = version
        self.boardFamily = boardFamily
        self.instrumentPresetID = instrumentPresetID
        self.notes = notes
        self.isEmptyRack = isEmptyRack
        self.mediaFixtures = mediaFixtures
        self.contentSHA256 = contentSHA256 ?? Self.computeDigest(
            id: id, title: title, category: category, version: version,
            boardFamily: boardFamily, instrumentPresetID: instrumentPresetID,
            notes: notes, isEmptyRack: isEmptyRack, mediaFixtures: mediaFixtures
        )
    }

    public static func computeDigest(
        id: String,
        title: String,
        category: String,
        version: String,
        boardFamily: String,
        instrumentPresetID: String,
        notes: String,
        isEmptyRack: Bool,
        mediaFixtures: [TemplateMediaFixture]
    ) -> String {
        let mediaSig = mediaFixtures.map { "\($0.id):\($0.kind.rawValue):\($0.displayName):\($0.sha256)" }.joined(separator: ";")
        let raw = "\(id)|\(title)|\(category)|\(version)|\(boardFamily)|\(instrumentPresetID)|\(notes)|\(isEmptyRack)|\(mediaSig)"
        return SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public var isIntegrityValid: Bool {
        contentSHA256 == Self.computeDigest(
            id: id, title: title, category: category, version: version,
            boardFamily: boardFamily, instrumentPresetID: instrumentPresetID,
            notes: notes, isEmptyRack: isEmptyRack, mediaFixtures: mediaFixtures
        )
    }
}

public enum ExperimentTemplateCenter {
    /// 内置只读模板目录。
    public static let builtInTemplates: [ExperimentTemplate] = [
        ExperimentTemplate(
            id: "tpl-gpio-basic",
            title: "GPIO · LED 与按键基础实验",
            category: "基础外设",
            version: "1.0.0",
            boardFamily: BoardProfile.xyd407.rawValue,
            instrumentPresetID: "preset-gpio-logic",
            notes: "# GPIO 基础实验\n演示 LED 翻转与按键中断消抖。"
        ),
        ExperimentTemplate(
            id: "tpl-rtos-preempt",
            title: "FreeRTOS · 多任务抢占与同步",
            category: "RTOS",
            version: "1.0.0",
            boardFamily: BoardProfile.xyd407.rawValue,
            instrumentPresetID: "preset-rtos-trace",
            notes: "# FreeRTOS 实验\n观察任务切换、栈水位与优先级继承。"
        ),
        ExperimentTemplate(
            id: "tpl-dual-board-comm",
            title: "双板通信 · F103 与 F407 联调",
            category: "多板联调",
            version: "1.0.0",
            boardFamily: "multi-board",
            instrumentPresetID: "preset-uart-can",
            notes: "# 双板通信实验\nF103 与 F407 通过串口/CAN 协同收发。"
        ),
        ExperimentTemplate(
            id: "tpl-industrial-edge",
            title: "IndustrialEdge · 工业边缘综合台",
            category: "综合项目",
            version: "1.0.0",
            boardFamily: BoardProfile.xyd407.rawValue,
            instrumentPresetID: "preset-industrial-16ch",
            notes: "# 工业边缘综合台\n集成多传感器采集、电机闭环、SD 记录与 MQTT 上报。",
            mediaFixtures: [
                TemplateMediaFixture(id: "eeprom-0", kind: .eeprom, displayName: "storage.bin", payload: Data(repeating: 0xA5, count: 256)),
                TemplateMediaFixture(id: "sd-0", kind: .microSD, displayName: "storage.bin", payload: Data(repeating: 0x5A, count: 512))
            ]
        ),
        ExperimentTemplate(
            id: "tpl-empty-rack",
            title: "空白机架 · 自定义拓扑",
            category: "自定义",
            version: "1.0.0",
            boardFamily: "empty-rack",
            instrumentPresetID: "preset-default",
            notes: "# 空白机架\n从零搭建单板或多板实验拓扑。",
            isEmptyRack: true
        )
    ]

    public static func template(id: String) -> ExperimentTemplate? {
        builtInTemplates.first { $0.id == id }
    }

    /// 将只读模板复制到用户工程目录（临时目录 + 结构校验 + 原子替换）。
    public static func instantiate(
        template: ExperimentTemplate,
        to destinationURL: URL,
        availableDiskBytes: UInt64? = nil
    ) throws -> ProjectDocument {
        guard template.isIntegrityValid else {
            throw ProjectCenterError.corruptedTemplate(id: template.id)
        }

        let estimatedRequired: UInt64 = 64 * 1024 + template.mediaFixtures.reduce(0) { $0 + UInt64($1.payload.count) }
        if let available = availableDiskBytes, available < estimatedRequired {
            throw ProjectCenterError.insufficientDiskSpace(requiredBytes: estimatedRequired, availableBytes: available)
        }

        let fm = FileManager.default
        let parent = destinationURL.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)

        let staging = parent.appendingPathComponent(".template-stage-" + UUID().uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }

        var doc = ProjectDocument()
        doc.manifest.version = 3
        doc.manifest.boardFamily = template.boardFamily
        doc.manifest.instrumentPresetID = template.instrumentPresetID
        doc.manifest.templateDependency = TemplateDependency(
            templateID: template.id,
            templateVersion: template.version,
            templateSHA256: template.contentSHA256,
            copiedAtISO8601: ISO8601DateFormatter().string(from: Date())
        )
        doc.notes = template.notes

        // Write media fixtures with unique per-ID subdirectories so duplicate filenames never collide.
        var refs: [ProjectMediaRef] = []
        if !template.mediaFixtures.isEmpty {
            for fixture in template.mediaFixtures {
                let relPath = "Media/\(fixture.id)/\(fixture.displayName)"
                let fileURL = staging.appendingPathComponent(relPath)
                try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fixture.payload.write(to: fileURL)
                refs.append(ProjectMediaRef(
                    id: fixture.id,
                    kind: fixture.kind,
                    displayName: fixture.displayName,
                    relativePath: relPath,
                    sha256: fixture.sha256,
                    byteCount: fixture.payload.count
                ))
            }
        }
        doc.manifest.mediaRefs = refs

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(doc.manifest).write(to: staging.appendingPathComponent("manifest.json"))
        try encoder.encode(ModuleFile(modules: doc.modules)).write(to: staging.appendingPathComponent("modules.json"))
        try encoder.encode(doc.instruments).write(to: staging.appendingPathComponent("instruments.json"))
        try encoder.encode(doc.workspace).write(to: staging.appendingPathComponent("workspace.json"))
        try Data(doc.notes.utf8).write(to: staging.appendingPathComponent("notes.md"))
        if template.isEmptyRack {
            try encoder.encode(BoardNetwork()).write(to: staging.appendingPathComponent("boards.json"))
        }

        // Structural validation on staging before touching destination.
        _ = try ProjectDocument.read(staging)

        if fm.fileExists(atPath: destinationURL.path) {
            try fm.replaceStagedItem(at: destinationURL, with: staging)
        } else {
            try fm.moveItem(at: staging, to: destinationURL)
        }
        return doc
    }
}

// MARK: - 3. 工程版本迁移引擎（临时文件 + 结构校验 + 原子替换 + 保留未知文件与字段）

public struct ProjectMigrationResult: Equatable, Sendable {
    public let sourceVersion: Int
    public let targetVersion: Int
    public let preservedExtraFiles: [String]
    public let preservedUnknownFieldKeys: [String]
    public let migratedMediaCount: Int
}

public enum ProjectMigrationEngine {
    public static let currentSchemaVersion = 3

    private static let coreFileNames: Set<String> = [
        "manifest.json", "modules.json", "instruments.json", "workspace.json",
        "notes.md", "boards.json", "Firmware", "Media", ".DS_Store"
    ]

    /// 将工程目录迁移至统一 v3 结构：
    /// - 采用同级临时目录 + 结构校验 + 原子替换；
    /// - 保留未知附加文件/目录与新版本未知 JSON 字段；
    /// - 取消迁移、磁盘空间不足或结构校验失败时，原工程与介质保持字节级完整。
    public static func migrate(
        at projectURL: URL,
        duplicateMediaInputs: [(id: String, kind: ProjectMediaKind, displayName: String, data: Data)] = [],
        availableDiskBytes: UInt64? = nil,
        shouldCancel: () -> Bool = { false }
    ) throws -> ProjectMigrationResult {
        let fm = FileManager.default
        let manifestURL = projectURL.appendingPathComponent("manifest.json")
        guard fm.fileExists(atPath: manifestURL.path) else {
            throw ProjectCenterError.invalidProjectPackage(reason: "缺少 manifest.json")
        }

        let originalManifestData = try Data(contentsOf: manifestURL)
        var manifest = try JSONDecoder().decode(ProjectManifest.self, from: originalManifestData)
        let sourceVersion = manifest.version

        let existingItems = try fm.contentsOfDirectory(atPath: projectURL.path)
        let requiredBytes: UInt64 = 128 * 1024 + duplicateMediaInputs.reduce(0) { $0 + UInt64($1.data.count) }
        if let available = availableDiskBytes, available < requiredBytes {
            throw ProjectCenterError.insufficientDiskSpace(requiredBytes: requiredBytes, availableBytes: available)
        }

        if shouldCancel() {
            throw ProjectCenterError.migrationCancelled
        }

        let parent = projectURL.deletingLastPathComponent()
        let staging = parent.appendingPathComponent(".migrate-" + UUID().uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }

        // Copy all existing files (including unknown additional files/directories and Firmware/Media).
        var preservedExtras: [String] = []
        for item in existingItems where item != ".DS_Store" {
            let src = projectURL.appendingPathComponent(item)
            let dst = staging.appendingPathComponent(item)
            if item != "manifest.json" {
                try fm.copyItem(at: src, to: dst)
            }
            if !coreFileNames.contains(item) {
                preservedExtras.append(item)
            }
        }

        // Write any duplicate-name media inputs into isolated Media/<id>/<displayName> slots.
        var refs = manifest.mediaRefs
        for input in duplicateMediaInputs {
            let relPath = "Media/\(input.id)/\(input.displayName)"
            let target = staging.appendingPathComponent(relPath)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try input.data.write(to: target)
            let digest = SHA256.hash(data: input.data).map { String(format: "%02x", $0) }.joined()
            refs.removeAll { $0.id == input.id }
            refs.append(ProjectMediaRef(
                id: input.id,
                kind: input.kind,
                displayName: input.displayName,
                relativePath: relPath,
                sha256: digest,
                byteCount: input.data.count
            ))
        }
        manifest.mediaRefs = refs

        // Preserve newer schema version if > currentSchemaVersion; otherwise upgrade to currentSchemaVersion.
        if manifest.version < currentSchemaVersion {
            manifest.version = currentSchemaVersion
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(manifest).write(to: staging.appendingPathComponent("manifest.json"))

        if shouldCancel() {
            throw ProjectCenterError.migrationCancelled
        }

        // Structural validation on staging package (supports v1/v2/v3; for future >v3, verify JSON & media integrity).
        if manifest.version <= currentSchemaVersion {
            _ = try ProjectDocument.read(staging)
        } else {
            _ = try JSONDecoder().decode(ProjectManifest.self, from: Data(contentsOf: staging.appendingPathComponent("manifest.json")))
        }
        for ref in manifest.mediaRefs {
            let mediaURL = staging.appendingPathComponent(ref.relativePath)
            guard fm.fileExists(atPath: mediaURL.path) else {
                throw ProjectCenterError.invalidProjectPackage(reason: "缺失介质文件 \(ref.relativePath)")
            }
            let actual = try Data(contentsOf: mediaURL)
            let digest = SHA256.hash(data: actual).map { String(format: "%02x", $0) }.joined()
            guard digest == ref.sha256 else {
                throw ProjectCenterError.invalidProjectPackage(reason: "介质校验失败 \(ref.relativePath)")
            }
        }

        // Atomic replacement of original project package.
        try fm.replaceStagedItem(at: projectURL, with: staging)

        return ProjectMigrationResult(
            sourceVersion: sourceVersion,
            targetVersion: manifest.version,
            preservedExtraFiles: preservedExtras.sorted(),
            preservedUnknownFieldKeys: manifest.unknownFields.keys.sorted(),
            migratedMediaCount: manifest.mediaRefs.count
        )
    }
}

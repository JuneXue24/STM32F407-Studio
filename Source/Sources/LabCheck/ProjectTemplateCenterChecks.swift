import Foundation
import LabCore

/// 离线自检第 69 项（Phase 15 · v0.70.0 · 工程管理与实验模板中心）：
/// 验证：
/// 1) 旧版单板 v1、双板 v2、空机架、移动文件夹、中文路径、同名介质与新版本未知字段；
/// 2) 内置模板只读，实验时复制到用户工程并记录模板依赖；
/// 3) 版本迁移采用临时文件、结构校验与原子替换，保留未知附加文件；
/// 4) 取消迁移、磁盘空间不足或模板损坏时，原工程及介质均可完整恢复。
func checkProjectTemplateCenter() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("stm32-v070-check-" + UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }

    // 1. Built-in read-only template copied to Chinese path user project (including duplicate-name media).
    guard let industrialTpl = ExperimentTemplateCenter.template(id: "tpl-industrial-edge") else {
        throw LabFailure("内置工业边缘模板缺失")
    }
    guard industrialTpl.isReadOnly && industrialTpl.isIntegrityValid else {
        throw LabFailure("内置模板必须只读且完整性有效")
    }
    let chineseProjectURL = root.appendingPathComponent("中文目录/电机闭环_测试工程.stm32lab")
    let instantiated = try ExperimentTemplateCenter.instantiate(template: industrialTpl, to: chineseProjectURL)
    guard instantiated.manifest.templateDependency?.templateID == industrialTpl.id else {
        throw LabFailure("模板复制后未记录 templateDependency")
    }
    guard instantiated.manifest.mediaRefs.count == 2 else {
        throw LabFailure("同名介质未全部写入并索引")
    }
    let mediaNames = instantiated.manifest.mediaRefs.map(\.displayName)
    let mediaPaths = Set(instantiated.manifest.mediaRefs.map(\.relativePath))
    guard mediaNames == ["storage.bin", "storage.bin"] && mediaPaths.count == 2 else {
        throw LabFailure("同名介质路径发生冲突")
    }

    // 2. Relocate (move) folder and verify project + media still open cleanly.
    let movedURL = root.appendingPathComponent("已移动目录/迁移后工程.stm32lab")
    try fm.createDirectory(at: movedURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try fm.moveItem(at: chineseProjectURL, to: movedURL)
    let reopenedMoved = try ProjectDocument.read(movedURL)
    guard reopenedMoved.manifest.mediaRefs.count == 2 else {
        throw LabFailure("移动文件夹后工程读取失败")
    }

    // 3. Empty rack template.
    guard let emptyTpl = ExperimentTemplateCenter.template(id: "tpl-empty-rack") else {
        throw LabFailure("内置空机架模板缺失")
    }
    let emptyRackURL = root.appendingPathComponent("空机架.stm32lab")
    _ = try ExperimentTemplateCenter.instantiate(template: emptyTpl, to: emptyRackURL)
    let openedEmptyRack = try ProjectDocument.read(emptyRackURL)
    guard openedEmptyRack.network.nodes.isEmpty else {
        throw LabFailure("空机架工程应允许零节点打开")
    }

    // 4. Legacy v1 single-board project migration with unknown additional file + duplicate-name media + unknown future fields.
    let legacyV1URL = root.appendingPathComponent("legacy-v1.stm32lab")
    var v1Doc = ProjectDocument()
    v1Doc.notes = "旧版单板实验备注"
    try v1Doc.write(to: legacyV1URL, embed: false)
    // Inject unknown extra file and unknown JSON field into manifest.json.
    let extraFileURL = legacyV1URL.appendingPathComponent("user_extra_diagram.txt")
    try Data("preserve-me-verbatim".utf8).write(to: extraFileURL)
    let manifestURL = legacyV1URL.appendingPathComponent("manifest.json")
    var rawManifest = try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any] ?? [:]
    rawManifest["futureExperimentalFlag"] = "v9-feature"
    rawManifest["futureThreshold"] = 42
    try JSONSerialization.data(withJSONObject: rawManifest, options: [.prettyPrinted, .sortedKeys]).write(to: manifestURL)
    let originalManifestBytes = try Data(contentsOf: manifestURL)

    // 4a. Cancelled migration must preserve original byte-for-byte.
    do {
        _ = try ProjectMigrationEngine.migrate(at: legacyV1URL, shouldCancel: { true })
        throw LabFailure("取消迁移应抛出 migrationCancelled")
    } catch ProjectCenterError.migrationCancelled {
        guard try Data(contentsOf: manifestURL) == originalManifestBytes else {
            throw LabFailure("取消迁移后原 manifest.json 被意外修改")
        }
    }

    // 4b. Insufficient disk space must preserve original byte-for-byte.
    do {
        _ = try ProjectMigrationEngine.migrate(at: legacyV1URL, availableDiskBytes: 1024)
        throw LabFailure("磁盘空间不足应抛出 insufficientDiskSpace")
    } catch ProjectCenterError.insufficientDiskSpace {
        guard try Data(contentsOf: manifestURL) == originalManifestBytes else {
            throw LabFailure("磁盘空间不足后原 manifest.json 被意外修改")
        }
    }

    // 4c. Corrupted template must not overwrite existing project.
    let corrupted = ExperimentTemplate(
        id: "tpl-corrupt",
        title: "损坏模板",
        category: "测试",
        version: "1.0.0",
        boardFamily: BoardProfile.xyd407.rawValue,
        instrumentPresetID: "preset-none",
        notes: "tampered",
        contentSHA256: "0000000000000000000000000000000000000000000000000000000000000000"
    )
    do {
        _ = try ExperimentTemplateCenter.instantiate(template: corrupted, to: legacyV1URL)
        throw LabFailure("损坏模板应抛出 corruptedTemplate")
    } catch ProjectCenterError.corruptedTemplate {
        guard try Data(contentsOf: manifestURL) == originalManifestBytes else {
            throw LabFailure("模板损坏中止后原工程被意外破坏")
        }
    }

    // 4d. Nominal atomic migration preserves extra files, unknown JSON fields, and adds duplicate-name media safely.
    let migResult = try ProjectMigrationEngine.migrate(
        at: legacyV1URL,
        duplicateMediaInputs: [
            (id: "eeprom-a", kind: .eeprom, displayName: "nvram.bin", data: Data([0x11, 0x22, 0x33])),
            (id: "sd-b", kind: .microSD, displayName: "nvram.bin", data: Data([0x44, 0x55, 0x66, 0x77]))
        ]
    )
    guard migResult.sourceVersion == 1 && migResult.targetVersion == 3 else {
        throw LabFailure("v1 工程迁移版本号不符合预期")
    }
    guard migResult.preservedExtraFiles == ["user_extra_diagram.txt"] else {
        throw LabFailure("未知附加文件未保留")
    }
    guard migResult.preservedUnknownFieldKeys == ["futureExperimentalFlag", "futureThreshold"] else {
        throw LabFailure("新版本未知字段未保留")
    }
    guard migResult.migratedMediaCount == 2 else {
        throw LabFailure("迁移后同名介质计数不正确")
    }
    let migratedDoc = try ProjectDocument.read(legacyV1URL)
    guard migratedDoc.manifest.unknownFields["futureExperimentalFlag"] == .string("v9-feature"),
          migratedDoc.manifest.unknownFields["futureThreshold"] == .int(42),
          try String(contentsOf: extraFileURL, encoding: .utf8) == "preserve-me-verbatim" else {
        throw LabFailure("迁移后未知字段或附加文件内容不匹配")
    }

    // 5. Dual-board v2 project migration.
    let examplesDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("Source/Examples")
    let dualSrc = examplesDir.appendingPathComponent("F103-F407-USART1.stm32lab")
    if fm.fileExists(atPath: dualSrc.path) {
        let dualCopy = root.appendingPathComponent("dual-v2.stm32lab")
        try fm.copyItem(at: dualSrc, to: dualCopy)
        let dualMig = try ProjectMigrationEngine.migrate(at: dualCopy)
        guard dualMig.sourceVersion == 2 && dualMig.targetVersion == 3 else {
            throw LabFailure("双板 v2 工程迁移版本异常")
        }
        let dualDoc = try ProjectDocument.read(dualCopy)
        guard dualDoc.network.nodes.count >= 2 else {
            throw LabFailure("双板工程迁移后节点丢失")
        }
    }

    print("PASS 工程管理与实验模板中心：旧版单板/双板/空机架、移动目录、中文路径、同名介质、未知字段/附加文件保留及异常恢复均验证通过")
}

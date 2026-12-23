import XCTest
@testable import LabCore

final class ProjectTemplateCenterTests: XCTestCase {
    func testBuiltInTemplatesAreReadOnlyAndValid() {
        XCTAssertGreaterThanOrEqual(ExperimentTemplateCenter.builtInTemplates.count, 5)
        for tpl in ExperimentTemplateCenter.builtInTemplates {
            XCTAssertTrue(tpl.isReadOnly)
            XCTAssertTrue(tpl.isIntegrityValid)
        }
    }

    func testInstantiateToChinesePathAndPreserveDuplicateMedia() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("tpl-test-" + UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let dst = root.appendingPathComponent("中文实验/工业边缘.stm32lab")
        let tpl = try XCTUnwrap(ExperimentTemplateCenter.template(id: "tpl-industrial-edge"))
        let doc = try ExperimentTemplateCenter.instantiate(template: tpl, to: dst)
        XCTAssertEqual(doc.manifest.templateDependency?.templateID, tpl.id)
        XCTAssertEqual(doc.manifest.mediaRefs.count, 2)
        XCTAssertEqual(Set(doc.manifest.mediaRefs.map(\.relativePath)).count, 2)
        let reopened = try ProjectDocument.read(dst)
        XCTAssertEqual(reopened.manifest.mediaRefs.count, 2)
    }

    func testMigrationPreservesUnknownFieldsAndExtraFiles() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("mig-test-" + UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let pkg = root.appendingPathComponent("v1.stm32lab")
        try ProjectDocument().write(to: pkg, embed: false)
        try Data("extra".utf8).write(to: pkg.appendingPathComponent("extra.txt"))
        let manifestURL = pkg.appendingPathComponent("manifest.json")
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        raw["futureKey"] = "keep"
        try JSONSerialization.data(withJSONObject: raw).write(to: manifestURL)

        let res = try ProjectMigrationEngine.migrate(at: pkg)
        XCTAssertEqual(res.sourceVersion, 1)
        XCTAssertEqual(res.targetVersion, 3)
        XCTAssertEqual(res.preservedExtraFiles, ["extra.txt"])
        XCTAssertEqual(res.preservedUnknownFieldKeys, ["futureKey"])
        let reopened = try ProjectDocument.read(pkg)
        XCTAssertEqual(reopened.manifest.unknownFields["futureKey"], .string("keep"))
    }

    func testFailureModesPreserveOriginalProject() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("fail-test-" + UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let pkg = root.appendingPathComponent("orig.stm32lab")
        try ProjectDocument().write(to: pkg, embed: false)
        let manifestURL = pkg.appendingPathComponent("manifest.json")
        let before = try Data(contentsOf: manifestURL)

        XCTAssertThrowsError(try ProjectMigrationEngine.migrate(at: pkg, shouldCancel: { true }))
        XCTAssertEqual(try Data(contentsOf: manifestURL), before)

        XCTAssertThrowsError(try ProjectMigrationEngine.migrate(at: pkg, availableDiskBytes: 64))
        XCTAssertEqual(try Data(contentsOf: manifestURL), before)

        let corrupt = ExperimentTemplate(
            id: "bad", title: "Bad", category: "Test", version: "1",
            boardFamily: "xyd407", instrumentPresetID: "p", notes: "", contentSHA256: "deadbeef"
        )
        XCTAssertThrowsError(try ExperimentTemplateCenter.instantiate(template: corrupt, to: pkg))
        XCTAssertEqual(try Data(contentsOf: manifestURL), before)
    }
}

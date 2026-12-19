import XCTest
@testable import LabCore

final class ModuleMigrationTests: XCTestCase {
    func testUpgradeOnceAndDelete() throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var item = ModuleSpec.template(.servo)
        item.notes = "原配置"
        item.lesson?.centerUS = 1450
        let old = try JSONEncoder().encode(ModuleFile(modules: [item]))
        defaults.set(old, forKey: ModuleMigration.legacy)
        let result = try ModuleMigration.load(defaults: defaults)
        XCTAssertEqual(defaults.data(forKey: ModuleMigration.backup), old)
        XCTAssertEqual(result.count, 4)
        XCTAssertEqual(result[0].id, item.id)
        XCTAssertEqual(result[0].name, item.name)
        XCTAssertEqual(result[0].lesson?.centerUS, 1450)
        XCTAssertEqual(result[0].notes, item.notes)
        XCTAssertTrue(result.dropFirst().allSatisfy { !$0.enabled })
        XCTAssertEqual(try ModuleMigration.load(defaults: defaults).map(\.id), result.map(\.id))
        try ModuleMigration.save([], defaults: defaults)
        XCTAssertTrue(try ModuleMigration.load(defaults: defaults).isEmpty)
    }

    func testMalformedAndConflictStayRecoverable() throws {
        let conflict = try JSONEncoder().encode(ModuleFile(modules: [.template(.servo), .template(.i2c)]))
        for bytes in [Data("bad".utf8), conflict] {
            let suite = UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(bytes, forKey: ModuleMigration.legacy)
            XCTAssertThrowsError(try ModuleMigration.load(defaults: defaults))
            XCTAssertEqual(defaults.data(forKey: ModuleMigration.backup), bytes)
            XCTAssertEqual(defaults.data(forKey: ModuleMigration.legacy), bytes)
            XCTAssertNil(defaults.object(forKey: ModuleMigration.current))
        }
    }

    func testRepairCompletesOnlyPendingMigration() throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let corrupt = Data("broken".utf8)
        let item = ModuleSpec.template(.digitalInput)
        let data = try JSONEncoder().encode(ModuleFile(modules: [item]))
        defaults.set(corrupt, forKey: ModuleMigration.legacy)
        XCTAssertThrowsError(try ModuleMigration.load(defaults: defaults))
        let fixed = try ModuleMigration.repair(data, defaults: defaults)
        XCTAssertEqual(fixed.count, 4)
        XCTAssertTrue(fixed.dropFirst().allSatisfy { !$0.enabled })
        XCTAssertEqual(defaults.data(forKey: ModuleMigration.backup), corrupt)
        defaults.set(corrupt, forKey: ModuleMigration.current)
        let repaired = try ModuleMigration.repair(data, defaults: defaults)
        XCTAssertEqual(repaired.map(\.id), [item.id])
        XCTAssertEqual(try ModuleMigration.load(defaults: defaults).count, 1)
    }

    func testTemplates() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Modules")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }
        XCTAssertGreaterThanOrEqual(files.count, 18)
        var kinds = Set<ModuleKind>()
        for file in files {
            let specs = try ModuleMigration.decode(Data(contentsOf: file))
            let roundTrip = try ModuleMigration.decode(JSONEncoder().encode(ModuleFile(modules: specs)))
            XCTAssertEqual(specs.map(\.id), roundTrip.map(\.id))
            kinds.formUnion(specs.map(\.kind))
        }
        XCTAssertEqual(kinds, Set(ModuleKind.allCases))
    }
}

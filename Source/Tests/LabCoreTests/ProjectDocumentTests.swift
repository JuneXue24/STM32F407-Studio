import XCTest
@testable import LabCore

final class ProjectDocumentTests: XCTestCase {
    func testPackageAndRelocation() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let url = folder.appendingPathComponent("test.stm32lab")
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Firmware/board-fixture.elf")
        let external = folder.appendingPathComponent("demo.axf")
        try fm.copyItem(at: fixture, to: external)
        var doc = ProjectDocument()
        doc.modules = [.template(.rotaryEncoder)]
        doc.workspace.ratio = 0.42
        doc.notes = "实验一"
        doc.instruments.logicConfig.sources = TraceSource.buses
        doc.firmware = try Firmware(url: external)
        try doc.write(to: url, embed: true)
        let loaded = try ProjectDocument.read(url)
        XCTAssertEqual(loaded.notes, doc.notes)
        XCTAssertEqual(loaded.workspace.ratio, 0.42)
        XCTAssertEqual(loaded.modules[0].id, doc.modules[0].id)
        XCTAssertEqual(loaded.instruments.logicConfig.sources, TraceSource.buses)
        XCTAssertEqual(loaded.firmware?.sha256, doc.firmware?.sha256)
        try doc.write(to: url, embed: false)
        try fm.removeItem(at: external)
        XCTAssertThrowsError(try ProjectDocument.read(url))
        doc.notes = "不能覆盖旧工程"
        XCTAssertThrowsError(try doc.write(to: url, embed: false))
        XCTAssertEqual(try ProjectDocument.read(url, replacement: fixture).notes, "实验一")
        doc.notes = "实验一"
        XCTAssertEqual(try ProjectDocument.read(url, replacement: fixture).firmware?.sha256, doc.firmware?.sha256)
        doc.modules = [.template(.i2c), .template(.servo)]
        XCTAssertThrowsError(try doc.write(to: url, embed: true))
        XCTAssertEqual(try ProjectDocument.read(url, replacement: fixture).notes, doc.notes)
    }
}

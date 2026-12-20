import Foundation
import Testing
import LabCore

private let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()

struct StudioNativeTests {
    @Test func temperatureByteOrder() {
        #expect(TMP102Codec.encodeTemperature(deciC: 255, extended: false) == 0x1980)
        #expect(TMP102Codec.encodeTemperature(deciC: -55, extended: false) == 0xFA80)
    }

    @Test func moduleTemplates() throws {
        let folder = source.deletingLastPathComponent().appendingPathComponent("Modules")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        #expect(!files.isEmpty)
        for url in files {
            do {
                let modules = try ModuleMigration.decode(Data(contentsOf: url))
                let data = try JSONEncoder().encode(ModuleFile(modules: modules))
                let copy = try ModuleMigration.decode(data)
                #expect(copy.map(\.id) == modules.map(\.id))
                #expect(copy.map(\.kind) == modules.map(\.kind))
                #expect(copy.map(\.enabled) == modules.map(\.enabled))
            } catch {
                Issue.record("机架 \(url.lastPathComponent) 无法完成读写往返 · \(error.localizedDescription)")
            }
        }
    }

    @Test(arguments: [1, 2])
    func embeddedBoards(port: Int) throws {
        let doc = try ProjectDocument.read(source.appendingPathComponent("Examples/F103-F407-USART\(port).stm32lab"))
        #expect(doc.network.link == (port == 1 ? BoardLink.uart1 : BoardLink.uart2))
        #expect(doc.network.nodes.map(\.profile) == [BoardProfile.mini103, .xyd407])
        try doc.network.validate()
        for node in doc.network.nodes {
            let fw = try node.firmware()
            #expect(fw.stackPointer == node.profile.sram.upperBound)
        }
    }

    @Test func rejectInvalidTopology() throws {
        let file = source.appendingPathComponent("Firmware/mini103.elf")
        let node = try BoardNode(profile: .mini103, name: "F103", url: file)
        #expect(throws: LabFailure.self) { try BoardNetwork(nodes: [node], link: .uart1).validate() }
        #expect(throws: LabFailure.self) { try BoardNetwork(nodes: [node, node]).validate() }
    }

    @Test func sensorFirmware() throws {
        let fw = try Firmware(url: source.appendingPathComponent("Firmware/sensor-burst.elf"))
        #expect(fw.stackPointer == 0x20020000)
        #expect(fw.vectorAddress == 0x08000000)
        #expect(fw.resetVector & 1 == 1)
    }
}

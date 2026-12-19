import XCTest
@testable import LabCore

final class USBFlashDriveTests: XCTestCase {
    func testCapacityGeometryAndImageFilenames() {
        XCTAssertEqual(USBFlashDriveCapacity.mb32.capacityBytes, 32 * 1024 * 1024)
        XCTAssertEqual(USBFlashDriveCapacity.mb32.fileSystemLabel, "FAT16")
        XCTAssertEqual(USBFlashDriveCapacity.mb32.imageFilename, "usb-32m.img")

        XCTAssertEqual(USBFlashDriveCapacity.mb128.capacityBytes, 128 * 1024 * 1024)
        XCTAssertEqual(USBFlashDriveCapacity.mb128.sectorCount, 262_144)
        XCTAssertEqual(USBFlashDriveCapacity.mb128.fileSystemLabel, "FAT32")

        XCTAssertEqual(USBFlashDriveCapacity.gb4.capacityBytes, 4 * 1024 * 1024 * 1024)
        XCTAssertEqual(USBFlashDriveCapacity.gb4.sectorCount, 8_388_608)
        XCTAssertEqual(USBFlashDriveCapacity.gb4.imageFilename, "usb-4g.img")
    }

    func testBOTCBWBuilderAndCSWParser() throws {
        let inq = try USBMSCBOT.inquiryCBW(tag: 0x0102_0304)
        XCTAssertEqual(inq.count, 31)
        XCTAssertEqual(inq[0], 0x55) // 'U'
        XCTAssertEqual(inq[1], 0x53) // 'S'
        XCTAssertEqual(inq[2], 0x42) // 'B'
        XCTAssertEqual(inq[3], 0x43) // 'C'
        XCTAssertEqual(inq[12], 0x80) // Direction IN
        XCTAssertEqual(inq[15], 0x12) // INQUIRY

        let wr = try USBMSCBOT.write10CBW(tag: 0x0A0B_0C0D, lba: 0x0000_0100, blocks: 2)
        XCTAssertEqual(wr.count, 31)
        XCTAssertEqual(wr[12], 0x00) // Direction OUT
        XCTAssertEqual(wr[15], 0x2A) // WRITE(10)
        XCTAssertEqual(wr[19], 0x01)
        XCTAssertEqual(wr[20], 0x00)
        XCTAssertEqual(wr[23], 0x02)

        let rawCSW = Data([0x55, 0x53, 0x42, 0x53, 0x04, 0x03, 0x02, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00])
        let csw = try USBMSCBOT.parseCSW(rawCSW)
        XCTAssertEqual(csw.tag, 0x0102_0304)
        XCTAssertEqual(csw.dataResidue, 0)
        XCTAssertEqual(csw.status, .passed)

        let cap = try USBMSCBOT.parseReadCapacity10(Data([0x00, 0x03, 0xFF, 0xFF, 0x00, 0x00, 0x02, 0x00]))
        XCTAssertEqual(cap.lastLBA, 262_143)
        XCTAssertEqual(cap.blockSize, 512)
        XCTAssertEqual(cap.totalBytes, 128 * 1024 * 1024)
    }

    func testSnapshotAndTransferResultParsing() throws {
        let snap = try USBFlashDriveSnapshot.parse("1 mscReady 1 1 0483 5720 134217728 262144 1 10 2 15 1 2A 64 07 27 2")
        XCTAssertTrue(snap.attached)
        XCTAssertEqual(snap.hostState, .mscReady)
        XCTAssertEqual(snap.vidPidText, "0483:5720")
        XCTAssertTrue(snap.writeProtect)
        XCTAssertEqual(snap.readSectors, 10)
        XCTAssertEqual(snap.writeSectors, 2)
        XCTAssertEqual(snap.cswFailed, 1)
        XCTAssertEqual(snap.lastLBA, 64)
        XCTAssertEqual(snap.senseText, "写保护拒绝 (07/27)")

        let res = try USBMSCTransferResult.parse("55534253050000000000000000|0003FFFF00000200")
        XCTAssertEqual(res.csw.tag, 5)
        XCTAssertEqual(res.csw.status, .passed)
        XCTAssertEqual(res.dataIn.count, 8)
    }

    func testConfigurationValidationAndWiringUniqueness() throws {
        XCTAssertThrowsError(try USBFlashDriveConfiguration(vid: 0).checked())
        XCTAssertThrowsError(try USBFlashDriveConfiguration(vendor: "ABCDEFGHI").checked())
        XCTAssertThrowsError(try USBFlashDriveConfiguration(volumeLabel: "LONGER_THAN_11").checked())

        let drive1 = ModuleSpec.template(.usbFlashDrive)
        var drive2 = ModuleSpec.template(.usbFlashDrive)
        drive2.name = "USB U 盘 #2"

        XCTAssertEqual(try WiringValidator.validate([drive1]).count, 1)
        XCTAssertThrowsError(try WiringValidator.validate([drive1, drive2]))

        let encoded = try JSONEncoder().encode(drive1)
        let decoded = try JSONDecoder().decode(ModuleSpec.self, from: encoded)
        XCTAssertEqual(decoded.kind, .usbFlashDrive)
        XCTAssertEqual(decoded.usbFlashDrive, drive1.usbFlashDrive)
    }
}

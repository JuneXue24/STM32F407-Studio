#if os(Linux)
import XCTest
import Glibc
@testable import LabCore

final class RenodeMonitorLinuxTests: XCTestCase {
    func testHostTimeoutBoundedAndOptIn() {
        for invalid in [nil, "", "-1", "0", "nan", "9999999999999999999999999999", "2.5"] {
            XCTAssertEqual(RenodeMonitor.timeoutScale(invalid), 1)
        }
        XCTAssertEqual(RenodeMonitor.timeoutScale("2"), 2)
        XCTAssertEqual(RenodeMonitor.timeoutScale("7"), 6)
    }

    func testStartupDisconnectReapsUncooperativeChild() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let platform = root.appendingPathComponent("platforms/cpus/stm32f4.repl")
        try fm.createDirectory(at: platform.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: platform)
        let fake = root.appendingPathComponent("renode")
        // Close the greeting pipe and ignore TERM, with a safety limit for test failures.
        let script = """
        #!/bin/sh
        trap '' TERM
        echo $$ > child.pid
        exec 1>&- 2>&-
        exec /bin/sleep 10
        """
        try script.write(to: fake, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fake.path)
        let installation = try RenodeInstallation(url: fake)
        XCTAssertThrowsError(try RenodeMonitor(install: installation, directory: root))
        let raw = try String(contentsOf: root.appendingPathComponent("child.pid"), encoding: .utf8)
        let pid = try XCTUnwrap(Int32(raw.trimmingCharacters(in: .whitespacesAndNewlines)))
        XCTAssertGreaterThan(pid, 0)
        XCTAssertEqual(kill(pid, 0), -1)
        XCTAssertEqual(errno, ESRCH)
    }
}
#endif

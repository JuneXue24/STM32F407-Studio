import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public struct RenodeInstallation: Sendable {
    public let executable: URL
    public let platform: URL

    public init(url: URL) throws {
        let fm = FileManager.default
        let selected = url.pathExtension.lowercased() == "app"
            ? url.appendingPathComponent("Contents/MacOS/renode")
            : url
        executable = selected.resolvingSymlinksInPath()
        guard fm.isExecutableFile(atPath: executable.path) else {
            throw LabFailure("找不到可执行的 Renode。请选择 Renode.app 或 renode 文件。")
        }
        let directories = [selected.deletingLastPathComponent(), executable.deletingLastPathComponent()]
        let options = directories.flatMap { base in
            [base.appendingPathComponent("platforms/cpus/stm32f4.repl"),
             base.appendingPathComponent("../share/renode/platforms/cpus/stm32f4.repl")]
        }
        guard let platform = options.first(where: { fm.isReadableFile(atPath: $0.path) }) else {
            throw LabFailure("此安装缺少 Renode 自带的 STM32F4 平台。请选择完整的 ARM64 Renode 安装。")
        }
        self.platform = platform
    }

    public static func discover() -> RenodeInstallation? {
        let fm = FileManager.default
        let path = ProcessInfo.processInfo.environment["PATH", default: ""].split(separator: ":")
            .map { String($0) + "/renode" }
        let mounted = ((try? fm.contentsOfDirectory(atPath: "/Volumes")) ?? [])
            .filter { $0.hasPrefix("Renode") }.sorted().reversed().map { "/Volumes/\($0)/Renode.app" }
        let candidates = ["/Applications/Renode.app",
                          fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Renode.app").path,
                          "/opt/homebrew/bin/renode", "/usr/local/bin/renode"] + path + mounted
        return candidates.lazy.compactMap { try? RenodeInstallation(url: URL(fileURLWithPath: $0)) }.first
    }

    func prepare(directory: URL, boot: BoardBoot = .flash, lessonClock: LessonClock? = nil,
                 canControllers: Set<Int> = [], replaceEthernet: Bool = false, replaceSPI3: Bool = false,
                 dynamicClockTree: Bool = false) throws {
        var source = try String(contentsOf: platform, encoding: .utf8)
        // 仅改写会话副本。原生 CAN2 引用了原生 CAN1，替换 CAN1 时需一起卸下。
        // 同步移除官方平台中的 rcc，由 STM32F407_XYD_V32.repl 中的 Lab.XYDRCC 单独拥有 0x40023800。
        var replacements = [String]()
        if canControllers.contains(1) { replacements.append("can1: CAN.STMCAN") }
        if !canControllers.isEmpty { replacements.append("can2: CAN.STMCAN") }
        if replaceEthernet { replacements.append("ethernet: Network.SynopsysEthernetMAC") }
        // I²S3 与 SPI3 共用同一寄存器区，只有挂载 I²S3 的会话需要替换。
        if replaceSPI3 { replacements.append("spi3: SPI.STM32SPI") }
        for declaration in replacements {
            let prefix = NSRegularExpression.escapedPattern(for: declaration)
            let pattern = #"(?m)^"# + prefix + #" @ sysbus [^\n]*\n(?:[ \t]+[^\n]*\n)*"#
            if let block = source.range(of: pattern, options: .regularExpression) {
                source.removeSubrange(block)
            }
        }
        for replacedName in ["rcc", "timer1", "timer2", "timer3", "timer4", "timer5", "timer6", "timer8"] {
            let pattern = #"(?m)^"# + replacedName + #":[^\n]*\n(?:[ \t]+[^\n]*\n)*"#
            if let block = source.range(of: pattern, options: .regularExpression) {
                source.removeSubrange(block)
            }
        }
        // Replace the generic, 256 MiB FSMC placeholder with the real NE1/A16 panel.
        guard let fsmc = source.range(of: #"(?ms)^fsmcBank1:[^\n]*\n(?:[ \t]+[^\n]*\n)+"#, options: .regularExpression) else {
            throw LabFailure("平台中的 FSMC 定义与当前板卡模型不匹配。")
        }
        source.removeSubrange(fsmc)
        let mapping = boot == .flash ? ("flash", "0x08000000") : boot == .sram ? ("sram", "0x20000000") : ("rom1", "0x1FFF0000")
        let original = "\(mapping.0): Memory.MappedMemory @ sysbus \(mapping.1)"
        guard source.contains(original) else { throw LabFailure("缺少 BOOT 启动存储区。") }
        source = source.replacingOccurrences(of: original, with: "\(mapping.0): Memory.MappedMemory @ { sysbus \(mapping.1); sysbus 0x0 }")
        guard !source.contains("https://") || source.split(separator: "\n").filter({ $0.contains("https://") })
            .allSatisfy({ $0.contains("ApplySVD") || $0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }) else {
            throw LabFailure("此 Renode STM32F4 平台新增了远程依赖，请使用已验证版本。")
        }
        if dynamicClockTree {
            var inTimer = false
            source = source.components(separatedBy: .newlines).map { line in
                if line.first.map({ !$0.isWhitespace }) == true {
                    inTimer = line.hasPrefix("timer") && line.contains(": Timers.STM32_Timer ")
                }
                if inTimer, line.trimmingCharacters(in: .whitespaces).hasPrefix("frequency:") {
                    return "    frequency: 16000000"
                }
                return line
            }.joined(separator: "\n")
            source = source.replacingOccurrences(of: "systickFrequency: 72000000", with: "systickFrequency: 16000000")
        } else if let clock=lessonClock {
            var timerMHz:Int?
            source=source.components(separatedBy:.newlines).map { line in
                if line.first.map({!$0.isWhitespace}) == true {
                    timerMHz=nil
                    if line.hasPrefix("timer"),line.contains(": Timers.STM32_Timer "),let index=Int(line.dropFirst(5).prefix(while:{$0.isNumber})){
                        timerMHz=[1,8,9,10,11].contains(index) ? clock.highMHz:clock.lowMHz
                    }
                }
                if let timerMHz,line.trimmingCharacters(in:.whitespaces).hasPrefix("frequency:"){return "    frequency: "+String(timerMHz*1000000)}
                return line
            }.joined(separator:"\n")
            source=source.replacingOccurrences(of:"systickFrequency: 72000000",with:"systickFrequency: "+String(clock.highMHz*1000000))
        }
        // Route native and supplemental DMA flags through a single IRQ line per stream.
        for (target, receiver) in [("11-17,47","rx2"), ("56-60,68-70","rx1")] {
            let link = "[0-7] -> nvic@[\(target)]"
            guard source.contains(link) else { throw LabFailure("当前 Renode 平台的 DMA 中断接线有变化。") }
            source = source.replacingOccurrences(of: link, with: "[0-7] -> \(receiver)@[0-7]")
        }
        var port: Int?
        var adjustedPorts = Set<Int>()
        var lines: [String] = []
        for line in source.components(separatedBy: .newlines) {
            if line.hasPrefix("gpioPort"), line.contains("GPIOPort.STM32_GPIOPort") {
                port = line.utf8.dropFirst("gpioPort".count).first.map { Int($0) - 65 }
            } else if line.first.map({ !$0.isWhitespace }) == true {
                port = nil
            }
            if (line.contains("ApplySVD") && line.contains("http")) || line.contains("USB:RESET") { continue }
            if let port, (0..<11).contains(port), line.trimmingCharacters(in: .whitespaces) == "[0-15] -> exti@[0-15]" {
                let start = port * 16
                lines.append("    [0-15] -> syscfg@[\(start)-\(start + 15)]")
                adjustedPorts.insert(port)
            } else {
                lines.append(line.replacingOccurrences(of: "gpioPortB: GPIOPort.STM32_GPIOPort",
                                                      with: "gpioPortB: Lab.XYDPortB"))
            }
        }
        guard [0, 1, 2, 3, 4, 7].allSatisfy(adjustedPorts.contains) else {
            throw LabFailure("当前官方平台的 GPIO → EXTI 连接格式已变化。请使用 Renode 1.17.1。")
        }
        try lines.joined(separator: "\n").write(to: directory.appendingPathComponent("stm32f4-offline.repl"),
                                                  atomically: true, encoding: .utf8)
        for (name, ext) in [("STM32F407_XYD_V32", "repl"), ("XYDSyscfg", "cs"), ("XYDRCC", "cs"), ("XYDTimer", "cs"), ("XYDStorage", "cs"), ("XYDDisplay", "cs"), ("XYDUSB", "cs"), ("XYDWire", "cs"), ("XYDSdio", "cs"), ("XYDLesson", "cs"), ("XYDTrace", "cs"), ("XYDRS485", "cs"), ("XYDCAN", "cs"), ("XYDSensors", "cs"), ("XYDMotor", "cs"), ("XYDExternalSRAM", "cs"), ("XYDUSBMSC", "cs"), ("XYDPowerCut", "cs"), ("XYDW5500", "cs"), ("XYDEthernet", "cs"), ("XYDVirtualSwitch", "cs"), ("XYDNetDebug", "cs"), ("XYDMQTT", "cs"), ("XYDModbusTCP", "cs"), ("XYDI2S", "cs"), ("XYDINMP441", "cs"), ("XYDWM8978", "cs"), ("XYDSpectrum", "cs")] {
            guard let url = Board.asset(name, ext) else { throw LabFailure("应用缺少平台资源 \(name)。") }
            try FileManager.default.copyItem(at: url, to: directory.appendingPathComponent("\(name).\(ext)"))
        }
        if dynamicClockTree || lessonClock != nil {
            let boardRepl = directory.appendingPathComponent("STM32F407_XYD_V32.repl")
            var boardSource = try String(contentsOf: boardRepl, encoding: .utf8)
            if dynamicClockTree {
                boardSource = boardSource
                    .replacingOccurrences(of: "    dynamicClock: false", with: "    dynamicClock: true")
                    .replacingOccurrences(of: "usart1:\n    frequency: 84000000", with: "usart1:\n    frequency: 16000000")
                    .replacingOccurrences(of: "usart2:\n    frequency: 42000000", with: "usart2:\n    frequency: 16000000")
                    .replacingOccurrences(of: "    initialFrequency: 168000000", with: "    initialFrequency: 16000000")
                    .replacingOccurrences(of: "    initialFrequency: 84000000", with: "    initialFrequency: 16000000")
            } else if let clock = lessonClock {
                boardSource = boardSource
                    .replacingOccurrences(of: "    initialFrequency: 168000000", with: "    initialFrequency: \(clock.highMHz * 1_000_000)")
                    .replacingOccurrences(of: "    initialFrequency: 84000000", with: "    initialFrequency: \(clock.lowMHz * 1_000_000)")
            }
            try boardSource.write(to: boardRepl, atomically: true, encoding: .utf8)
        }
    }
}

final class RenodeMonitor {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var pending = Data()
    private var sequence = 0
    private(set) var transcript = ""
    let version: String

    init(install: RenodeInstallation, directory: URL) throws {
        process.executableURL = install.executable
        process.arguments = ["--disable-gui", "--console", "--plain", "-P", "-1"]
        process.currentDirectoryURL = directory
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output
        var environment = ProcessInfo.processInfo.environment
        environment["CFFIXED_USER_HOME"] = directory.path
        environment["XYD_SESSION_ROOT"] = directory.path
        // Renode compiles the peripheral sources into temporary DLLs.
        // Isolate them across app instances and CLI checks.
        environment["TMPDIR"] = directory.path
        environment["TMP"] = directory.path
        environment["TEMP"] = directory.path
        environment["TERM"] = "dumb"
        process.environment = environment

        do {
            try process.run()
            let greeting = try Self.readUntil(file: output.fileHandleForReading, pending: &pending,
                                              marker: Data("(monitor) ".utf8), timeout: 10)
            transcript = greeting
            version = greeting.components(separatedBy: .newlines).first(where: { $0.hasPrefix("Renode, version") })
                ?? "Renode • 版本行未返回"
        } catch {
            // Do not let a late startup recreate the deleted session directory.
            Self.terminate(process)
            throw error
        }
    }

    deinit { stop() }

    private static func terminate(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        let deadline = ProcessInfo.processInfo.systemUptime + 0.4
        while process.isRunning && ProcessInfo.processInfo.systemUptime < deadline { usleep(10_000) }
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
            let limit = ProcessInfo.processInfo.systemUptime + 0.4
            while process.isRunning && ProcessInfo.processInfo.systemUptime < limit { usleep(10_000) }
        }
    }

    func stop() {
        if process.isRunning {
            try? input.fileHandleForWriting.write(contentsOf: Data("quit\n".utf8))
            Self.terminate(process)
        }
        try? input.fileHandleForWriting.close()
        try? output.fileHandleForReading.close()
    }

    func command(_ command: String, timeout: Double = 10) throws -> String {
        guard process.isRunning else { throw LabFailure("Renode 进程已退出。") }
        sequence += 1
        let marker = "__XYD_DONE_\(sequence)__"
        let line = "\(command); console_log \"\(marker)\"\n"
        try input.fileHandleForWriting.write(contentsOf: Data(line.utf8))
        // Separate the marker printed by Renode from the command echoed at its prompt.
        let response = try Self.readUntil(file: output.fileHandleForReading, pending: &pending,
                                          marker: Data("\n\(marker)\n".utf8), timeout: timeout)
        let cleaned = response.replacingOccurrences(of: "\r", with: "\n")
        let diagnostics = cleaned.components(separatedBy: .newlines).filter {
            $0.contains("[ERROR]") || $0.contains("[WARNING]") || $0.contains("Error E")
                || $0.contains("There was an error executing")
        }
        if !diagnostics.isEmpty {
            transcript += "\n" + diagnostics.joined(separator: "\n")
            transcript = String(transcript.suffix(18_000))
        }
        if let error = diagnostics.first(where: { !$0.contains("[WARNING]") })
            ?? cleaned.components(separatedBy: .newlines).first(where: {
                $0.contains("No such command") || $0.contains("Bad parameters") || $0.contains("could not be found")
            }) {
            throw LabFailure(error.trimmingCharacters(in: .whitespaces))
        }
        return cleaned
    }

    #if os(Linux)
    static func timeoutScale(_ value: String?) -> Int {
        min(6, max(1, Int(value ?? "") ?? 1))
    }
    #endif

    private static func readUntil(file: FileHandle, pending: inout Data, marker: Data,
                                  timeout: Double) throws -> String {
        // Wall-clock allowance only. Never scale RunFor or device deadlines.
        #if os(Linux)
        let scale = timeoutScale(ProcessInfo.processInfo.environment["STUDIO_RENODE_TIMEOUT_SCALE"])
        #else
        let scale = 1
        #endif
        let deadline = ProcessInfo.processInfo.systemUptime + timeout * Double(scale)
        var bytes = [UInt8](repeating: 0, count: 8192)
        while let remaining = deadline.remainingTime {
            if let range = pending.range(of: marker) {
                let result = String(decoding: pending[..<range.lowerBound], as: UTF8.self)
                pending = Data(pending[range.upperBound...])
                return result
            }
            var watched = pollfd(fd: file.fileDescriptor, events: Int16(POLLIN), revents: 0)
            let pollResult = poll(&watched, 1, Int32(min(remaining * 1000, 200)))
            if pollResult == 0 || (pollResult < 0 && errno == EINTR) { continue }
            if pollResult < 0 { break }
            let count = read(file.fileDescriptor, &bytes, bytes.count)
            if count <= 0 {
                throw LabFailure("Renode 连接中断。\n" + String(decoding: pending.suffix(3500), as: UTF8.self))
            }
            pending.append(contentsOf: bytes.prefix(count).map { $0 == 13 ? 10 : $0 })
            if pending.count > 256_000 { pending = Data(pending.suffix(64_000)) }
        }
        throw LabFailure("Renode 响应超时。\n" + String(decoding: pending.suffix(2300), as: UTF8.self))
    }
}

private extension Double {
    var remainingTime: Double? {
        let remaining = self - ProcessInfo.processInfo.systemUptime
        return remaining > 0 ? remaining : nil
    }
}


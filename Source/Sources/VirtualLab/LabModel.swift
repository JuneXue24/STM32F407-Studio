import AppKit
import AVFoundation
import Foundation
import LabCore
import SwiftUI
import UniformTypeIdentifiers

final class LabWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "lab.stm32.renode", qos: .userInitiated)
    private var session: LabSession?

    func run<T>(_ operation: @escaping (inout LabSession?) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try operation(&self.session) })
            }
        }
    }
}

struct Sensor: Identifiable {
    let id: String
    let label: String
    let activeLabel: String
    var pinText: String
    var activeHigh = false
    var connected = false
    var active = false

    var pin: Pin? { Pin(pinText) }
    var high: Bool { active == activeHigh }

    static let examples = [
        Sensor(id: "fire", label: "火焰传感器", activeLabel: "检测到火焰", pinText: "PD4"),
        Sensor(id: "ir", label: "红外传感器", activeLabel: "遮挡", pinText: "PD2"),
    ]
}

@MainActor
final class LabModel: ObservableObject {
    enum State: String {
        case empty = "等待导入 AXF / ELF"
        case chosen = "固件已导入"
        case loading = "正在加载平台"
        case ready = "已加载 · 等待运行"
        case running = "运行中"
        case paused = "已暂停"
        case failed = "引擎或固件异常"
    }

    @Published private(set) var state = State.empty
    @Published private(set) var firmware: Firmware?
    @Published private(set) var snapshot: BoardSnapshot?
    @Published private(set) var registers: [UInt32: UInt32] = [:]
    @Published private(set) var serial = [Data(), Data()]
    @Published private(set) var sent = [0, 0]
    @Published private(set) var received = [0, 0]
    @Published private(set) var outputLog: [String] = []
    @Published private(set) var errorText: String?
    @Published var busy = false
    @Published private(set) var engineVersion: String?
    @Published private(set) var install: RenodeInstallation?
    @Published var sensors = Sensor.examples
    @Published private(set) var encoderConnected = false
    @Published private(set) var encoderSwitch = false
    @Published var mute = true { didSet { syncSound() } }

    @Published var lessonClock=LessonClock(rawValue:UserDefaults.standard.string(forKey:"lesson-clock") ?? "") ?? .course {
        didSet{UserDefaults.standard.set(lessonClock.rawValue,forKey:"lesson-clock")}
    }
    @Published var lessonReadings:[UUID:LessonReading] = [:]
    @Published var analogLevels: [UUID: Int] = [:]
    @Published var rangeOverrides:[UUID:(Int,Bool)] = [:]
    @Published var modules: [ModuleSpec] = []
    @Published var levels: [UUID:Bool] = [:]
    @Published var boot: BoardBoot = .flash
    @Published var romURL: URL?
    @Published var battery = true
    @Published var cardInserted = true
    @Published var cardSPI = false
    @Published var moduleFocus=0
    @Published var circuitFocus=0
    @Published var instrumentFocus = 0
    @Published var boardProbeMode = false
    let instruments = InstrumentModel()
    @Published var circuit: Circuit?
    @Published var powered = true
    @Published var bridgeTX = true
    @Published var bridgeRX = true
    @Published var detached = false
    @Published var duration = 60
    @Published var panelImage: NSImage?
    var lastRX=Date.distantPast, lastTX=Date.distantPast
    var savedCamera: String?
    var frameRevision = -1
    let worker = LabWorker()
    private let buzzer = BuzzerAudio()
    private var timer: Task<Void, Never>?
    private var polling = false
    private var count = 0
    private var diagnostic = ""

    init() {
        if let data=UserDefaults.standard.data(forKey:"module-rack-v1"),let file=try? JSONDecoder().decode(ModuleFile.self,from:data),file.version==1{ modules=(try? validated(file.modules)) ?? [] }
        if let saved = UserDefaults.standard.string(forKey: "renodePath") {
            install = try? RenodeInstallation(url: URL(fileURLWithPath: saved))
        }
        if install == nil { install = RenodeInstallation.discover() }
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(160))
                guard let self, !Task.isCancelled else { return }
                self.poll()
            }
        }
    }

    var available: Bool { [.ready, .running, .paused].contains(state) }
    var isRunning: Bool { state == .running }

    func probe(_ pin: Pin) {
        guard !instruments.collecting, !instruments.busy else { return }
        let source = TraceSource.gpio(pin)
        instruments.add(source)
        if !instruments.config.sources.prefix(4).contains(source) { instruments.face = .logic }
        instrumentFocus += 1
    }

    func chooseEngine() {
        let panel = NSOpenPanel()
        panel.title = "选择 Renode.app 或 renode 可执行文件"
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            install = try RenodeInstallation(url: url)
            UserDefaults.standard.set(url.path, forKey: "renodePath")
            errorText = nil
            record("已选择 Renode。")
        } catch { report(error) }
    }

    func chooseFirmware() {
        let panel = NSOpenPanel()
        panel.title = "导入 Keil5 AXF 或 ARM ELF"
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importFirmware(url)
    }

    func importFirmware(_ url: URL) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let image = try await Task.detached { try Firmware(url: url) }.value
                _ = try await worker.run { $0 = nil }
                firmware = image
                clearSnapshots()
                errorText = nil
                state = .chosen
                record("已导入 \(url.lastPathComponent)，向量表 \(hex(image.vectorAddress))。")
            } catch { report(error) }
        }
    }

    func load(start: Bool = false, fresh: Bool = false) {
        guard !busy, let firmware else { return }
        guard powered else { report(LabFailure("请在供电面板接通 J3。")); return }
        guard let install else { report(LabFailure("请先安装或选择 Apple Silicon 版 Renode。")); return }
        if available && !fresh {
            if start { run() }
            return
        }
        busy = true
        state = .loading
        clearSnapshots()
        errorText = nil
        let inputs = sensors.filter(\.connected)
        let encoder = encoderConnected
        let boardOptions = options
        let digital = modules.filter { $0.enabled && $0.kind == .digitalInput }
        Task {
            defer { busy = false }
            do {
                let result = try await worker.run { session -> (String, BoardSnapshot) in
                    session = nil
                    let initialized = try LabSession(install: install, firmware: firmware, options: boardOptions)
                    for m in digital { if let pin=Pin(m.pin){try initialized.drive(pin,high:!m.activeHigh)} }
                    for sensor in inputs {
                        if let pin = sensor.pin { try initialized.drive(pin, high: !sensor.activeHigh) }
                    }
                    if encoder {
                        for pin in Board.encoder { try initialized.drive(pin, high: true) }
                    }
                    if start { try initialized.start() }
                    let view = try initialized.snapshot()
                    session = initialized
                    return (initialized.version, view)
                }
                for i in sensors.indices { sensors[i].active = false }
                encoderSwitch = false
                engineVersion = result.0
                accept(result.1)
                state = start ? .running : .ready
                record("\(start ? "启动" : "已加载") \(firmware.url.lastPathComponent) · \(result.0)")
                syncSound()
            } catch {
                state = .failed
                report(error)
            }
        }
    }

    func run() {
        if !available { load(start: true) }
        else { perform { try $0.start(); return .running } }
    }

    func pause() { perform { try $0.pause(); return .paused } }
    func step() { perform { try $0.step(); return .paused } }

    func stop() {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            _ = try? await worker.run { $0 = nil }
            instruments.clear()
            state = firmware == nil ? .empty : .chosen
            analogLevels = [:]
            snapshot = nil
            registers = [:]
            syncSound()
            record("已停止。")
        }
    }

    func stopForQuit() async { _ = try? await worker.run { $0 = nil } }

    func pulse(_ device: Device, milliseconds: Int) {
        perform { session in try session.pulse(device, milliseconds: milliseconds); return nil }
    }

    func configureSensor(_ index: Int) {
        guard !busy else { return }
        let current = sensors[index]
        guard let pin = current.pin else { report(LabFailure("请输入本板支持的 GPIO，例如 PD4。")); return }
        let otherPins = sensors.enumerated().compactMap { i, sensor in i != index && sensor.connected ? sensor.pin : nil }
        guard !Board.reserved.contains(pin), !otherPins.contains(pin), !(encoderConnected && Board.encoder.contains(pin)) else {
            report(LabFailure("\(pin) 已由板载器件、调试接口或其他虚拟接线占用。")); return
        }
        if !current.connected && moduleUses(pin) { report(LabFailure("该引脚已接入自定义模块。")); return }
        let attaching = !current.connected
        if available {
            perform(onSuccess: { self.sensors[index].connected = attaching; self.sensors[index].active = false }) { session in
                // Digital idle represents the disconnected module's configured idle level.
                try session.drive(pin, high: !current.activeHigh)
                return nil
            }
        } else {
            sensors[index].connected = attaching
            sensors[index].active = false
        }
    }

    func toggleSensor(_ index: Int) {
        let sensor = sensors[index]
        guard sensor.connected, let pin = sensor.pin else { return }
        perform(onSuccess: { self.sensors[index].active = !sensor.active }) {
            try $0.drive(pin, high: !sensor.high)
            return nil
        }
    }

    func connectEncoder() {
        guard !busy else { return }
        let attached = sensors.filter(\.connected).compactMap(\.pin)
        guard encoderConnected || Set(attached).isDisjoint(with: Board.encoder) else {
            report(LabFailure("PE10、PE11 或 PE12 已被其他虚拟输入占用。")); return
        }
        if !encoderConnected && Board.encoder.contains(where:moduleUses) { report(LabFailure("编码器引脚已接入自定义模块。")); return }
        let connecting = !encoderConnected
        if available {
            perform(onSuccess: { self.encoderConnected = connecting; self.encoderSwitch = false }) { session in
                for pin in Board.encoder { try session.drive(pin, high: true) }
                return nil
            }
        } else { encoderConnected = connecting }
    }

    func turn(_ clockwise: Bool) {
        guard encoderConnected else { return }
        perform { try $0.rotate(clockwise: clockwise); return nil }
    }

    func pressEncoder() {
        guard encoderConnected else { return }
        let pressed = !encoderSwitch
        perform(onSuccess: { self.encoderSwitch = pressed }) {
            try $0.drive(Board.encoder[2], high: !pressed)
            return nil
        }
    }

    func moduleUses(_ p: Pin) -> Bool {
        modules.contains { m in m.enabled && ((m.lesson?.wiringPins.contains(p.description) == true) || (m.kind == .digitalInput && m.pin == p.description) || (m.kind == .i2c && ["PB10","PB11"].contains(p.description)) || (m.kind == .spi && ["PB12","PB13","PC2","PC3"].contains(p.description))) }
    }
    func send(_ text: String, uart: Int, hexMode: Bool, ending: LineEnding) {
        do {
            guard uart != 1 || bridgeTX else { throw LabFailure("J8 的 CH340 TX 跳帽已断开。") }
            let bytes = try ending.encode(text, hexMode: hexMode)
            guard !bytes.isEmpty else { return }
            perform(onSuccess: { self.sent[uart - 1] += bytes.count; if uart == 1 { self.lastTX=Date() } }) { session in
                try session.send(bytes, uart: uart)
                return nil
            }
        } catch { report(error) }
    }

    func clearSerial(_ uart: Int) {
        serial[uart - 1].removeAll()
        sent[uart - 1] = 0
        received[uart - 1] = 0
    }

    func exportSerial(_ uart: Int) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "USART\(uart).bin"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try serial[uart - 1].write(to: url, options: .atomic) }
        catch { report(error) }
    }

    func inspect(_ group: [Register]) {
        guard available, !busy else { return }
        perform(onSuccess: nil, capture: group) { _ in nil }
    }

    func dismissError() { errorText = nil }

    private func perform(onSuccess: (() -> Void)? = nil, capture: [Register] = [],
                         _ operation: @escaping (LabSession) throws -> State?) {
        guard available, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let result = try await worker.run { session -> (State?, BoardSnapshot, [UInt32: UInt32]) in
                    guard let session else { throw LabFailure("当前没有有效的 Renode 会话。") }
                    let next = try operation(session)
                    return (next, try session.snapshot(), try session.read(capture))
                }
                if let next = result.0 { state = next }
                accept(result.1)
                registers.merge(result.2) { _, updated in updated }
                onSuccess?()
                errorText = nil
            } catch {
                state = .failed
                syncSound()
                report(error)
            }
        }
    }

    private func poll() {
        guard available, !busy, !polling else { return }
        polling = true
        count += 1
        let refreshClocks = count % 8 == 1
        Task {
            defer { polling = false }
            do {
                let result = try await worker.run { session -> (BoardSnapshot, [UInt32: UInt32], String,[UUID:LessonReading])? in
                    guard let session else { return nil }
                    let registers = refreshClocks ? Register.all.filter { [0x40023804, 0x40023808].contains($0.address) } : []
                    return (try session.snapshot(), try session.read(registers), session.log, try session.lessonReadings())
                }
                guard let result, available, !busy else {
                    // UART drains shouldn't occur while loading or stopping.
                    if let result, state == .paused || state == .running { accept(result.0) }
                    return
                }
                accept(result.0)
                if !result.3.isEmpty {lessonReadings=result.3}
                registers.merge(result.1) { _, updated in updated }
                if result.2 != diagnostic {
                    let new = result.2.hasPrefix(diagnostic) ? result.2.dropFirst(diagnostic.count) : Substring(result.2)
                    for line in new.split(whereSeparator: \.isNewline).suffix(12) { record(String(line)) }
                    diagnostic = result.2
                }
            } catch {
                if available && !busy {
                    state = .failed
                    syncSound()
                    report(error)
                }
            }
        }
    }

    private func syncSound() {
        buzzer.update(playing: !mute && isRunning && snapshot?.buzzer == true)
    }

    private func accept(_ value: BoardSnapshot) {
        snapshot = value
        for (index, data) in value.uart.enumerated() where !data.isEmpty && (index != 0 || bridgeRX) {
            if index == 0 { lastRX=Date() }
            received[index] += data.count
            serial[index].append(data)
            if serial[index].count > 96_000 { serial[index] = Data(serial[index].suffix(96_000)) }
        }
        syncSound()
    }

    private func clearSnapshots() {
        instruments.clear()
        snapshot = nil
        registers = [:]
        lessonReadings=[:];rangeOverrides=[:];analogLevels=[:]
        frameRevision = -1; panelImage = nil; levels = [:]
        diagnostic = ""
        serial = [Data(), Data()]
        received = [0, 0]
        sent = [0, 0]
        syncSound()
    }

    private func record(_ message: String) {
        outputLog.append(message)
        if outputLog.count > 120 { outputLog.removeFirst(outputLog.count - 120) }
    }

    func report(_ error: Error) {
        errorText = error.localizedDescription
        record(error.localizedDescription)
    }
}

private final class BuzzerAudio {
    private var player: AVAudioPlayer?

    func update(playing: Bool) {
        guard playing else { player?.stop(); return }
        if player == nil {
            player = try? AVAudioPlayer(data: Self.wave())
            player?.numberOfLoops = -1
            player?.volume = 0.12
        }
        if player?.isPlaying == false { player?.play() }
    }

    private static func wave() -> Data {
        let rate: UInt32 = 24_000
        let samples: UInt32 = 2_400
        var data = Data()
        func tag(_ word: String) { data.append(contentsOf: word.utf8) }
        func append<T: FixedWidthInteger>(_ number: T) {
            var value = number.littleEndian
            withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
        }
        tag("RIFF"); append(36 + samples * 2); tag("WAVE"); tag("fmt ")
        append(UInt32(16)); append(UInt16(1)); append(UInt16(1)); append(rate)
        append(rate * 2); append(UInt16(2)); append(UInt16(16)); tag("data"); append(samples * 2)
        for i in 0..<samples { append(Int16(6_300 * sin(2 * .pi * 2_000 * Double(i) / Double(rate)))) }
        return data
    }
}

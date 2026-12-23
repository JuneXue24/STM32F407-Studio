import Foundation

public struct ProjectManifest: Codable {
    public var version = 1
    public var firmwareHash: String?
    public var externalPath: String?
    public var clock = LessonClock.course.rawValue
    public var boot = BoardBoot.flash
    public var battery = true, cardInserted = true, cardSPI = false
    public var norModel: NORFlashModel = .w25q64
    public var sdCapacity: MicroSDCapacity = .mb32
    public var bridgeTX = true, bridgeRX = true, powered = true
    public var shortcuts = ["LED1 ON", "LED1 OFF", "BEEP OFF"]
    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        firmwareHash = try c.decodeIfPresent(String.self, forKey: .firmwareHash)
        externalPath = try c.decodeIfPresent(String.self, forKey: .externalPath)
        clock = try c.decodeIfPresent(String.self, forKey: .clock) ?? LessonClock.course.rawValue
        boot = try c.decodeIfPresent(BoardBoot.self, forKey: .boot) ?? .flash
        battery = try c.decodeIfPresent(Bool.self, forKey: .battery) ?? true
        cardInserted = try c.decodeIfPresent(Bool.self, forKey: .cardInserted) ?? true
        cardSPI = try c.decodeIfPresent(Bool.self, forKey: .cardSPI) ?? false
        norModel = try c.decodeIfPresent(NORFlashModel.self, forKey: .norModel) ?? .w25q64
        sdCapacity = try c.decodeIfPresent(MicroSDCapacity.self, forKey: .sdCapacity) ?? .mb32
        bridgeTX = try c.decodeIfPresent(Bool.self, forKey: .bridgeTX) ?? true
        bridgeRX = try c.decodeIfPresent(Bool.self, forKey: .bridgeRX) ?? true
        powered = try c.decodeIfPresent(Bool.self, forKey: .powered) ?? true
        shortcuts = try c.decodeIfPresent([String].self, forKey: .shortcuts) ?? ["LED1 ON", "LED1 OFF", "BEEP OFF"]
    }
}

public struct ChannelStyle: Codable, Equatable, Sendable {
    public var name = ""
    public var color: Int?
    public var volts = 1.0
    public var shift = 0.0
    /// 探头衰减倍率（例如 0.1 / 1 / 10 / 100），用于换算真实物理电压量纲；垂直偏移 shift 仅影响显示。
    public var probeAttenuation = 1.0
    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        color = try c.decodeIfPresent(Int.self, forKey: .color)
        volts = try c.decodeIfPresent(Double.self, forKey: .volts) ?? 1.0
        shift = try c.decodeIfPresent(Double.self, forKey: .shift) ?? 0.0
        probeAttenuation = try c.decodeIfPresent(Double.self, forKey: .probeAttenuation) ?? 1.0
    }
}

public struct InstrumentSettings: Codable {
    public var logic = false
    public var decoder = "UART"
    public var decoderPins: [TraceSource?] = [nil,nil,nil,nil]
    public var baud = 115200, bits = 8, stops = 1, spiMode = 0
    public var parity = TraceParity.none
    public var msb = true, csHigh = false
    public var scopeConfig = TraceConfig(sources: [.gpio(Board.leds[0].pin), .gpio(Board.keys[0].pin)])
    public var logicConfig = TraceConfig(sources: [.gpio(Board.keys[0].pin), .gpio(Board.leds[0].pin)])
    public var styles: [Int: ChannelStyle] = [:]
    public var scopeCursors = [0.3, 0.7], logicCursors = [0.3, 0.7]
    public var scopeZoom = 0, logicZoom = 0
    /// 示波器 2.0 按像素分桶极值包络降采样开关（默认开启，可回退到旧逐点折线绘制）。
    public var scopeEnvelopeDecimation = true
    /// 逻辑分析仪 2.0 通道分组配置（并行总线显示与导出，向后兼容旧工程默认为空）。
    public var logicGroups: [LogicChannelGroup] = []
    /// v0.41.0 协议解码扩展参数（CAN 比特率与 I²S 字长/Philips 延迟/声道极性，向后兼容旧工程）。
    public var canBitrate = 500_000
    public var i2sWordBits = 16
    public var i2sPhilipsDelay = true
    public var i2sSwapChannels = false
    /// v0.41.1 多仪器同步触发设置（向后兼容旧工程，默认关闭单次冻结）。
    public var syncTriggerEnabled = false
    public var syncPreTriggerPercent = 25
    public var syncEndPolicy: SyncTriggerEndPolicy = .freezeSingle
    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        logic = try c.decodeIfPresent(Bool.self, forKey: .logic) ?? false
        self.decoder = try c.decodeIfPresent(String.self, forKey: .decoder) ?? "UART"
        decoderPins = try c.decodeIfPresent([TraceSource?].self, forKey: .decoderPins) ?? [nil, nil, nil, nil]
        baud = try c.decodeIfPresent(Int.self, forKey: .baud) ?? 115200
        bits = try c.decodeIfPresent(Int.self, forKey: .bits) ?? 8
        stops = try c.decodeIfPresent(Int.self, forKey: .stops) ?? 1
        spiMode = try c.decodeIfPresent(Int.self, forKey: .spiMode) ?? 0
        parity = try c.decodeIfPresent(TraceParity.self, forKey: .parity) ?? .none
        msb = try c.decodeIfPresent(Bool.self, forKey: .msb) ?? true
        csHigh = try c.decodeIfPresent(Bool.self, forKey: .csHigh) ?? false
        scopeConfig = try c.decodeIfPresent(TraceConfig.self, forKey: .scopeConfig)
            ?? TraceConfig(sources: [.gpio(Board.leds[0].pin), .gpio(Board.keys[0].pin)])
        logicConfig = try c.decodeIfPresent(TraceConfig.self, forKey: .logicConfig)
            ?? TraceConfig(sources: [.gpio(Board.keys[0].pin), .gpio(Board.leds[0].pin)])
        styles = try c.decodeIfPresent([Int: ChannelStyle].self, forKey: .styles) ?? [:]
        scopeCursors = try c.decodeIfPresent([Double].self, forKey: .scopeCursors) ?? [0.3, 0.7]
        logicCursors = try c.decodeIfPresent([Double].self, forKey: .logicCursors) ?? [0.3, 0.7]
        scopeZoom = try c.decodeIfPresent(Int.self, forKey: .scopeZoom) ?? 0
        logicZoom = try c.decodeIfPresent(Int.self, forKey: .logicZoom) ?? 0
        scopeEnvelopeDecimation = try c.decodeIfPresent(Bool.self, forKey: .scopeEnvelopeDecimation) ?? true
        logicGroups = try c.decodeIfPresent([LogicChannelGroup].self, forKey: .logicGroups) ?? []
        canBitrate = try c.decodeIfPresent(Int.self, forKey: .canBitrate) ?? 500_000
        i2sWordBits = try c.decodeIfPresent(Int.self, forKey: .i2sWordBits) ?? 16
        i2sPhilipsDelay = try c.decodeIfPresent(Bool.self, forKey: .i2sPhilipsDelay) ?? true
        i2sSwapChannels = try c.decodeIfPresent(Bool.self, forKey: .i2sSwapChannels) ?? false
        syncTriggerEnabled = try c.decodeIfPresent(Bool.self, forKey: .syncTriggerEnabled) ?? false
        syncPreTriggerPercent = try c.decodeIfPresent(Int.self, forKey: .syncPreTriggerPercent) ?? 25
        syncEndPolicy = try c.decodeIfPresent(SyncTriggerEndPolicy.self, forKey: .syncEndPolicy) ?? .freezeSingle
    }

    func check() throws {
        for config in [scopeConfig, logicConfig] {
            guard config.sources.count <= 16, Set(config.sources).count == config.sources.count,
                  (10_000...50_000_000_000).contains(config.windowNS), [32, 64, 128].contains(config.bufferMiB),
                  (10...90).contains(config.pretrigger) else { throw LabFailure("仪器配置无效。") }
        }
        guard ["UART", "I²C", "SPI", "CAN", "Modbus RTU", "Modbus TCP", "I²S"].contains(decoder),
              (300...2_000_000).contains(baud),
              (10_000...1_000_000).contains(canBitrate), [16, 24, 32].contains(i2sWordBits),
              (10...90).contains(syncPreTriggerPercent),
              (5...8).contains(bits), (1...2).contains(stops), (0...3).contains(spiMode),
              decoderPins.count == 4, scopeConfig.sources.count <= 4, !scopeConfig.sources.contains(where: \.isBus),
              !logicConfig.sources.contains(where: \.isAnalog),
              [scopeZoom, logicZoom].allSatisfy({ (0...12).contains($0) }),
              [scopeCursors, logicCursors].allSatisfy({ $0.count == 2 && $0.allSatisfy { (0...1).contains($0) } }),
              logicGroups.count <= 8, logicGroups.allSatisfy({ $0.isValid() }),
              styles.values.allSatisfy({
                  (0.1...10).contains($0.volts) && (-8...8).contains($0.shift) && (0...7).contains($0.color ?? 0) &&
                  $0.probeAttenuation.isFinite && (0.01...1000).contains($0.probeAttenuation)
              })
        else { throw LabFailure("仪器显示参数无效。") }
    }
}

public enum WorkspaceLayout: String, CaseIterable, Codable { case standard = "标准", linked = "联动", focus = "仪器专注" }
public struct WorkspaceSettings: Codable {
    public var sidebar = true, inspector = false
    public var layout = WorkspaceLayout.linked
    public var ratio = 0.5
    public var page = "我的模块"
    public var camera: String?
    public init() {}
}

#if canImport(CryptoKit)
public struct ProjectDocument {
    public var network = BoardNetwork()
    public var manifest = ProjectManifest()
    public var modules: [ModuleSpec] = []
    public var instruments = InstrumentSettings()
    public var workspace = WorkspaceSettings()
    public var notes = ""
    public var firmware: Firmware?
    public init() {}

    // Build a complete sibling package before replacing any existing project.
    public func write(to url: URL, embed: Bool) throws {
        let fm = FileManager.default
        let staging = url.deletingLastPathComponent().appendingPathComponent(".studio-" + UUID().uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var info = manifest
        guard firmware == nil || firmware?.profile == .xyd407 else { throw LabFailure("主固件必须匹配 F407。") }
        try network.validate()
        info.version = network.nodes.isEmpty ? 1 : 2
        if info.version == 2 {
            try encoder.encode(network).write(to: staging.appendingPathComponent("boards.json"))
        }
        info.firmwareHash = firmware?.sha256
        info.externalPath = embed ? nil : firmware?.url.path
        if !embed, let firmware {
            guard let image = try? Firmware(url: firmware.url), image.sha256 == info.firmwareHash else {
                throw LabFailure("外部固件已移动或更改。请嵌入当前固件或重新导入后保存。")
            }
        }
        if embed, let firmware {
            try fm.createDirectory(at: staging.appendingPathComponent("Firmware"), withIntermediateDirectories: false)
            try firmware.data.write(to: staging.appendingPathComponent("Firmware/firmware.axf"))
        }
        try instruments.check()
        try encoder.encode(info).write(to: staging.appendingPathComponent("manifest.json"))
        try encoder.encode(ModuleFile(modules: WiringValidator.validate(modules))).write(to: staging.appendingPathComponent("modules.json"))
        try encoder.encode(instruments).write(to: staging.appendingPathComponent("instruments.json"))
        try encoder.encode(workspace).write(to: staging.appendingPathComponent("workspace.json"))
        try Data(notes.utf8).write(to: staging.appendingPathComponent("notes.md"))
        if fm.fileExists(atPath: url.path) {
            var known: Set<String> = ["manifest.json", "modules.json", "instruments.json", "workspace.json", "notes.md", "Firmware", ".DS_Store"]
            let existing = try fm.contentsOfDirectory(atPath: url.path)
            let old = try Self.readInfo(url)
            if old.version == 2 { known.insert("boards.json") }
            guard Set(existing).isSubset(of: known), existing.contains("manifest.json"),
                  (1...2).contains(old.version) else { throw LabFailure("目标包含其他数据，请另存新工程。") }
            if existing.contains("Firmware") {
                let files = try fm.contentsOfDirectory(atPath: url.appendingPathComponent("Firmware").path)
                guard Set(files).isSubset(of: ["firmware.axf", ".DS_Store"]) else { throw LabFailure("固件目录含额外文件，请另存。") }
            }
            if let path = info.externalPath, path.hasPrefix(url.path + "/") { throw LabFailure("工程内的固件须选择嵌入保存。") }
            _ = try fm.replaceItemAt(url, withItemAt: staging)
        } else { try fm.moveItem(at: staging, to: url) }
    }

    private static func readInfo(_ url: URL) throws -> ProjectManifest {
        try JSONDecoder().decode(ProjectManifest.self, from: Data(contentsOf: url.appendingPathComponent("manifest.json")))
    }

    public static func read(_ url: URL, replacement: URL? = nil) throws -> Self {
        let decoder = JSONDecoder()
        var result = Self()
        let info = try readInfo(url)
        guard (1...2).contains(info.version), LessonClock(rawValue: info.clock) != nil else { throw LabFailure("不支持该实验工程版本或时钟。") }
        if info.version == 2 {
            let file = url.appendingPathComponent("boards.json")
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = values.fileSize, size <= 190_000_000 else { throw LabFailure("多板配置文件无效。") }
            result.network = try decoder.decode(BoardNetwork.self, from: Data(contentsOf: file))
            guard !result.network.nodes.isEmpty else { throw LabFailure("多板工程没有节点。") }
            try result.network.validate()
        }
        result.manifest = info
        result.modules = try ModuleMigration.decode(Data(contentsOf: url.appendingPathComponent("modules.json")))
        result.instruments = try decoder.decode(InstrumentSettings.self, from: Data(contentsOf: url.appendingPathComponent("instruments.json")))
        try result.instruments.check()
        result.workspace = try decoder.decode(WorkspaceSettings.self, from: Data(contentsOf: url.appendingPathComponent("workspace.json")))
        guard (0.1...0.9).contains(result.workspace.ratio) else { throw LabFailure("分栏比例无效。") }
        result.notes = try String(contentsOf: url.appendingPathComponent("notes.md"), encoding: .utf8)
        if let hash = info.firmwareHash {
            let path = replacement ?? info.externalPath.map { URL(fileURLWithPath: $0) } ?? url.appendingPathComponent("Firmware/firmware.axf")
            guard let image = try? Firmware(url: path), image.sha256 == hash else { throw ProjectError.locateFirmware }
            result.firmware = image
        }
        return result
    }
}

public enum ProjectError: Error, LocalizedError {
    case locateFirmware
    public var errorDescription: String? { "固件缺失或 SHA-256 不一致，请重新定位原固件。" }
}

#endif

import Foundation

/// 板型三维几何尺寸与实物依据说明（缺实物测绘处显式标注为近似）。
public struct Board3DDimensions: Codable, Equatable, Sendable {
    public let widthMM: Double
    public let heightMM: Double
    public let thicknessMM: Double
    public let approximate: Bool
    public let referenceNote: String

    public init(widthMM: Double, heightMM: Double, thicknessMM: Double, approximate: Bool, referenceNote: String) {
        self.widthMM = widthMM
        self.heightMM = heightMM
        self.thicknessMM = thicknessMM
        self.approximate = approximate
        self.referenceNote = referenceNote
    }
}

/// 排针单个引脚的电气类别。
public enum Board3DPinKind: String, Codable, Equatable, Sendable {
    case gpio
    case power
    case ground
    case reset
    case vbat
    case swd
    case nc
}

/// 排针上的单个引脚定义。
public struct Board3DPinEntry: Codable, Equatable, Sendable, Identifiable {
    public var id: String { "\(index)-\(label)" }
    public let index: Int
    public let label: String
    public let gpioName: String?
    public let kind: Board3DPinKind

    public var gpio: Pin? { gpioName.flatMap(Pin.init) }

    public init(index: Int, label: String, gpioName: String? = nil, kind: Board3DPinKind) {
        self.index = index
        self.label = label
        self.gpioName = gpioName
        self.kind = kind
    }

    public static func make(index: Int, label: String) -> Board3DPinEntry {
        let upper = label.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if let pin = Pin(upper) {
            return Board3DPinEntry(index: index, label: upper, gpioName: pin.description, kind: .gpio)
        }
        switch upper {
        case "3V3", "3.3V", "5V", "VCC", "VDD":
            return Board3DPinEntry(index: index, label: upper, kind: .power)
        case "GND":
            return Board3DPinEntry(index: index, label: upper, kind: .ground)
        case "NRST", "RST", "RESET":
            return Board3DPinEntry(index: index, label: upper, kind: .reset)
        case "VBAT":
            return Board3DPinEntry(index: index, label: upper, kind: .vbat)
        case "SWDIO":
            return Board3DPinEntry(index: index, label: "PA13", gpioName: "PA13", kind: .swd)
        case "SWCLK":
            return Board3DPinEntry(index: index, label: "PA14", gpioName: "PA14", kind: .swd)
        default:
            return Board3DPinEntry(index: index, label: upper, kind: .nc)
        }
    }
}

/// 板卡上的一组排针（1×N 或 2×N），记录与 glTF 模型一致的板面毫米坐标。
public struct Board3DHeader: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let originX: Double
    public let originY: Double
    public let columns: Int
    public let rows: Int
    public let pitchMM: Double
    public let frontZ: Double
    public let backZ: Double
    public let pins: [Board3DPinEntry]

    public init(
        id: String, title: String,
        originX: Double, originY: Double,
        columns: Int, rows: Int, pitchMM: Double = 2.54,
        frontZ: Double = 6.65, backZ: Double = -2.5,
        pins: [Board3DPinEntry]
    ) {
        self.id = id
        self.title = title
        self.originX = originX
        self.originY = originY
        self.columns = columns
        self.rows = rows
        self.pitchMM = pitchMM
        self.frontZ = frontZ
        self.backZ = backZ
        self.pins = pins
    }
}

/// 板载主要器件类别。
public enum Board3DComponentKind: String, Codable, Equatable, Sendable {
    case mcu
    case usb
    case resetKey
    case userKey
    case bootJumper
    case userLED
    case powerLED
    case buzzer
    case crystal
    case debugHeader
}

/// 板卡三维模型中的关键器件描述（与 glTF 节点名一一对应）。
public struct Board3DComponent: Codable, Equatable, Sendable, Identifiable {
    public var id: String { nodeName }
    public let nodeName: String
    public let displayName: String
    public let kind: Board3DComponentKind
    public let gpioName: String?
    public let ledIndex: Int?
    public let keyIndex: Int?
    public let note: String

    public var gpio: Pin? { gpioName.flatMap(Pin.init) }

    public init(
        nodeName: String, displayName: String, kind: Board3DComponentKind,
        gpioName: String? = nil, ledIndex: Int? = nil, keyIndex: Int? = nil, note: String = ""
    ) {
        self.nodeName = nodeName
        self.displayName = displayName
        self.kind = kind
        self.gpioName = gpioName
        self.ledIndex = ledIndex
        self.keyIndex = keyIndex
        self.note = note
    }
}

/// 单个引脚在板面坐标系与 glTF 居中坐标系下的精确位置。
public struct Board3DPinPlacement: Equatable, Sendable, Identifiable {
    public var id: String { "\(boardProfile.rawValue):\(headerId):\(pinIndex)" }
    public let boardProfile: BoardProfile
    public let headerId: String
    public let pinIndex: Int
    public let label: String
    public let gpio: Pin?
    public let kind: Board3DPinKind
    /// 板面左上角为原点的毫米坐标（与 build.py / build_f103.py 一致）。
    public let boardX: Double
    public let boardY: Double
    /// glTF 居中坐标系毫米坐标（与 BoardOverlay.swift 投影公式一致）。
    public let glTFX: Double
    public let glTFY: Double
    public let frontZ: Double
    public let backZ: Double

    public var connectorDescription: String { "\(headerId) · \(pinIndex) 脚" }
}

/// 板型独立三维资源描述：统一尺寸、排针、器件、引脚拾取/搜索与覆盖层投影参数。
public struct Board3DDescriptor: Codable, Equatable, Sendable {
    public let profile: BoardProfile
    public let boardId: String
    public let displayName: String
    public let viewerResource: String
    public let glbFilename: String
    public let dimensions: Board3DDimensions
    public let headers: [Board3DHeader]
    public let components: [Board3DComponent]

    public var ledCount: Int {
        components.filter { $0.kind == .userLED }.count
    }

    public var hasBuzzer: Bool {
        components.contains { $0.kind == .buzzer }
    }

    public func allPinPlacements() -> [Board3DPinPlacement] {
        var result: [Board3DPinPlacement] = []
        let halfW = dimensions.widthMM / 2.0
        let halfH = dimensions.heightMM / 2.0
        for header in headers {
            let cols = max(1, header.columns)
            for (offset, pin) in header.pins.enumerated() {
                let col = offset % cols
                let row = offset / cols
                let bx = header.originX + Double(col) * header.pitchMM
                let by = header.originY + Double(row) * header.pitchMM
                result.append(Board3DPinPlacement(
                    boardProfile: profile,
                    headerId: header.id,
                    pinIndex: pin.index,
                    label: pin.label,
                    gpio: pin.gpio,
                    kind: pin.kind,
                    boardX: bx,
                    boardY: by,
                    glTFX: bx - halfW,
                    glTFY: halfH - by,
                    frontZ: header.frontZ,
                    backZ: header.backZ
                ))
            }
        }
        return result
    }

    /// 按引脚名称或 GPIO 名称定位三维坐标（供点击拾取与引脚搜索共享同一真源）。
    public func placement(forPin name: String) -> Board3DPinPlacement? {
        let query = name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !query.isEmpty else { return nil }
        let all = allPinPlacements()
        if let exactGPIO = Pin(query), let hit = all.first(where: { $0.gpio == exactGPIO }) {
            return hit
        }
        return all.first(where: { $0.label.uppercased() == query })
    }

    /// 按引脚名、GPIO 名或排针编号搜索匹配引脚。
    public func searchPins(_ query: String) -> [Board3DPinPlacement] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let all = allPinPlacements()
        guard !q.isEmpty else { return all }
        return all.filter { p in
            p.label.uppercased().contains(q)
                || (p.gpio?.description.contains(q) == true)
                || p.headerId.uppercased().contains(q)
        }
    }

    /// 导出供 BoardOverlay.swift 使用的板型几何配置 JSON，消除 F407 坐标硬编码。
    public func overlayConfigJSON() -> String {
        struct OverlayHeader: Encodable {
            let id: String
            let originX: Double
            let originY: Double
            let columns: Int
            let pitch: Double
            let frontZ: Double
            let backZ: Double
            let pins: [String]
        }
        struct OverlayPayload: Encodable {
            let boardId: String
            let profile: String
            let width: Double
            let height: Double
            let headers: [OverlayHeader]
        }
        let payload = OverlayPayload(
            boardId: boardId,
            profile: profile.rawValue,
            width: dimensions.widthMM,
            height: dimensions.heightMM,
            headers: headers.map { h in
                OverlayHeader(
                    id: h.id,
                    originX: h.originX,
                    originY: h.originY,
                    columns: h.columns,
                    pitch: h.pitchMM,
                    frontZ: h.frontZ,
                    backZ: h.backZ,
                    pins: h.pins.map(\.label)
                )
            }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(payload), let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    /// 自检资源描述的完整性：唯一排针 ID、行列数匹配、坐标在板框内、GPIO 无重复冲突。
    public func validate() -> [String] {
        var issues: [String] = []
        if dimensions.widthMM <= 0 || dimensions.heightMM <= 0 || dimensions.thicknessMM <= 0 {
            issues.append("\(boardId): 非法三维尺寸")
        }
        var headerIds = Set<String>()
        var seenGPIOs = Set<Pin>()
        for header in headers {
            if !headerIds.insert(header.id).inserted {
                issues.append("\(boardId): 重复排针 ID \(header.id)")
            }
            if header.pins.count != header.columns * header.rows {
                issues.append("\(boardId): 排针 \(header.id) 引脚数 \(header.pins.count) 与 \(header.columns)×\(header.rows) 不一致")
            }
            for pin in header.pins {
                if let gpio = pin.gpio, !seenGPIOs.insert(gpio).inserted {
                    issues.append("\(boardId): 排针存在重复 GPIO 绑定 \(gpio.description)")
                }
            }
        }
        for placement in allPinPlacements() {
            if placement.boardX < 0 || placement.boardX > dimensions.widthMM
                || placement.boardY < 0 || placement.boardY > dimensions.heightMM {
                issues.append("\(boardId): 引脚 \(placement.headerId).\(placement.pinIndex) (\(placement.label)) 坐标超出板框")
            }
        }
        if !components.contains(where: { $0.kind == .mcu }) {
            issues.append("\(boardId): 缺少主控 MCU 器件描述")
        }
        if !components.contains(where: { $0.kind == .resetKey }) {
            issues.append("\(boardId): 缺少复位按键描述")
        }
        return issues
    }

    // MARK: - 内置板型三维描述

    public static func forProfile(_ profile: BoardProfile) -> Board3DDescriptor {
        switch profile {
        case .xyd407: return xyd407
        case .mini103: return mini103
        }
    }

    /// 信盈达 XYD-DEVB-STM32F407-V3.2.1 主板（90 × 116 × 1.65 mm，双 2×22 扩展排针）。
    public static let xyd407: Board3DDescriptor = {
        let p1Names = "PE1 PE0 PB9 PB8 PB7 PB6 PB5 PB4 PB3 PD7 PD6 PD5 PD4 PD3 PD2 PD1 PD0 PC12 PC11 PC10 PA15 PA14 PA13 PA12 PA11 PA10 PA9 PA8 PC9 PC8 PC7 PC6 PD15 PD14 PD13 PD12 PD11 PD10 PD9 PD8 PB15 PB14 PB13 PB12"
            .split(separator: " ").map(String.init)
        let p2Names = "PE3 PE2 PE5 PE4 PC13 PE6 GND GND 3V3 3V3 PC1 PC0 PC3 PC2 PA1 PA0 PA3 PA2 PA5 PA4 PA7 PA6 PC5 PC4 PB1 PB0 PE7 PB2 PE9 PE8 PE11 PE10 PE13 PE12 PE15 PE14 PB11 PB10 5V 5V GND GND 3V3 3V3"
            .split(separator: " ").map(String.init)
        return Board3DDescriptor(
            profile: .xyd407,
            boardId: "XYD-DEVB-STM32F407-V3.2.1",
            displayName: "信盈达 STM32F407 V3.2.1",
            viewerResource: "BoardViewer",
            glbFilename: "STM32F407-V3.2.1.glb",
            dimensions: Board3DDimensions(
                widthMM: 90.0, heightMM: 116.0, thicknessMM: 1.65,
                approximate: true,
                referenceNote: "依据信盈达 M4 核心板 V3.2 原理图与实物照片近似建模"
            ),
            headers: [
                Board3DHeader(
                    id: "P1", title: "P1 · 左侧 2×22 扩展排针",
                    originX: 6.05, originY: 22.6, columns: 2, rows: 22, pitchMM: 2.54,
                    frontZ: 6.65, backZ: -2.5,
                    pins: p1Names.enumerated().map { Board3DPinEntry.make(index: $0.offset + 1, label: $0.element) }
                ),
                Board3DHeader(
                    id: "P2", title: "P2 · 右侧 2×22 扩展排针",
                    originX: 80.1, originY: 20.6, columns: 2, rows: 22, pitchMM: 2.54,
                    frontZ: 6.65, backZ: -2.5,
                    pins: p2Names.enumerated().map { Board3DPinEntry.make(index: $0.offset + 1, label: $0.element) }
                ),
            ],
            components: [
                Board3DComponent(nodeName: "U4 · STM32F407VGT6", displayName: "U4 · STM32F407VGT6", kind: .mcu, note: "LQFP100 主控"),
                Board3DComponent(nodeName: "USB device · Type-C", displayName: "USB Device Type-C", kind: .usb, note: "PA11/PA12"),
                Board3DComponent(nodeName: "USB UART · Type-C", displayName: "USB UART Type-C", kind: .usb, note: "CH340C PA9/PA10"),
                Board3DComponent(nodeName: "BOOT jumpers", displayName: "BOOT 跳线", kind: .bootJumper),
                Board3DComponent(nodeName: "K1", displayName: "K1 · PA0", kind: .userKey, gpioName: "PA0", keyIndex: 1),
                Board3DComponent(nodeName: "K2", displayName: "K2 · PE2", kind: .userKey, gpioName: "PE2", keyIndex: 2),
                Board3DComponent(nodeName: "K3", displayName: "K3 · PE3", kind: .userKey, gpioName: "PE3", keyIndex: 3),
                Board3DComponent(nodeName: "K4", displayName: "K4 · PE4", kind: .userKey, gpioName: "PE4", keyIndex: 4),
                Board3DComponent(nodeName: "K5", displayName: "K5 · NRST", kind: .resetKey, keyIndex: 5),
                Board3DComponent(nodeName: "L1", displayName: "L1 · PC4", kind: .userLED, gpioName: "PC4", ledIndex: 0),
                Board3DComponent(nodeName: "L2", displayName: "L2 · PC5", kind: .userLED, gpioName: "PC5", ledIndex: 1),
                Board3DComponent(nodeName: "L3", displayName: "L3 · PC6", kind: .userLED, gpioName: "PC6", ledIndex: 2),
                Board3DComponent(nodeName: "L4", displayName: "L4 · PC7", kind: .userLED, gpioName: "PC7", ledIndex: 3),
                Board3DComponent(nodeName: "L6 · Power", displayName: "L6 · 电源指示灯", kind: .powerLED),
                Board3DComponent(nodeName: "B1 · buzzer", displayName: "B1 · 蜂鸣器", kind: .buzzer, gpioName: "PE0"),
                Board3DComponent(nodeName: "JTAG · SWD", displayName: "J6 · JTAG / SWD", kind: .debugHeader),
            ]
        )
    }()

    /// STM32F103C8T6 最小系统板（Blue Pill，22.86 × 53.34 × 1.60 mm，双 1×20 600-mil 排针 + 4 针 SWD）。
    public static let mini103: Board3DDescriptor = {
        let j1Names = [
            "VBAT", "PC13", "PC14", "PC15", "PA0", "PA1", "PA2", "PA3", "PA4", "PA5",
            "PA6", "PA7", "PB0", "PB1", "PB10", "PB11", "NRST", "3V3", "GND", "GND",
        ]
        let j2Names = [
            "PB12", "PB13", "PB14", "PB15", "PA8", "PA9", "PA10", "PA11", "PA12", "PA15",
            "PB3", "PB4", "PB5", "PB6", "PB7", "PB8", "PB9", "5V", "GND", "3V3",
        ]
        let swdNames = ["3V3", "PA13", "PA14", "GND"]
        return Board3DDescriptor(
            profile: .mini103,
            boardId: "STM32F103C8T6-BluePill",
            displayName: "STM32F103C8T6 最小系统板 (Blue Pill)",
            viewerResource: "BoardViewerF103",
            glbFilename: "STM32F103C8T6-BluePill.glb",
            dimensions: Board3DDimensions(
                widthMM: 22.86, heightMM: 53.34, thicknessMM: 1.60,
                approximate: true,
                referenceNote: "依据 Blue Pill (STM32F103C8T6) 原理图与 600-mil 双排针标准近似建模，阻容与丝印布局为近似"
            ),
            headers: [
                Board3DHeader(
                    id: "J1", title: "J1 · 左侧 1×20 排针 (VBAT–GND)",
                    originX: 3.81, originY: 2.54, columns: 1, rows: 20, pitchMM: 2.54,
                    frontZ: 6.20, backZ: -2.48,
                    pins: j1Names.enumerated().map { Board3DPinEntry.make(index: $0.offset + 1, label: $0.element) }
                ),
                Board3DHeader(
                    id: "J2", title: "J2 · 右侧 1×20 排针 (PB12–3V3)",
                    originX: 19.05, originY: 2.54, columns: 1, rows: 20, pitchMM: 2.54,
                    frontZ: 6.20, backZ: -2.48,
                    pins: j2Names.enumerated().map { Board3DPinEntry.make(index: $0.offset + 1, label: $0.element) }
                ),
                Board3DHeader(
                    id: "SWD", title: "SWD · 底部 4 针调试口",
                    originX: 7.62, originY: 51.40, columns: 4, rows: 1, pitchMM: 2.54,
                    frontZ: 5.20, backZ: -2.48,
                    pins: swdNames.enumerated().map { Board3DPinEntry.make(index: $0.offset + 1, label: $0.element) }
                ),
            ],
            components: [
                Board3DComponent(nodeName: "U1 · STM32F103C8T6", displayName: "U1 · STM32F103C8T6", kind: .mcu, note: "45° 旋转 LQFP48 主控"),
                Board3DComponent(nodeName: "USB · Micro-USB", displayName: "USB · Micro-USB", kind: .usb, note: "PA11/PA12 USB FS"),
                Board3DComponent(nodeName: "BOOT jumpers", displayName: "BOOT0 / BOOT1 跳线", kind: .bootJumper, note: "双 3 针黄色跳线帽"),
                Board3DComponent(nodeName: "K1 · RESET", displayName: "RESET · NRST", kind: .resetKey, keyIndex: 5, note: "低有效复位按键"),
                Board3DComponent(nodeName: "PC13 · LED", displayName: "PC13 · 用户指示灯", kind: .userLED, gpioName: "PC13", ledIndex: 0, note: "低有效板载 LED"),
                Board3DComponent(nodeName: "L6 · Power", displayName: "PWR · 电源指示灯", kind: .powerLED),
                Board3DComponent(nodeName: "SWD · Debug", displayName: "SWD · 4 针调试口", kind: .debugHeader, note: "3V3 / PA13 / PA14 / GND"),
                Board3DComponent(nodeName: "Crystals and passives", displayName: "8MHz / 32.768kHz 晶振与 LDO", kind: .crystal),
            ]
        )
    }()
}

/// 三维查看器板型切换状态机：切换板型时彻底清零上一板型的相机、选点、引脚与器件状态，防止 F407 坐标或指示灯残留。
public struct Board3DViewerState: Equatable, Sendable {
    public private(set) var activeProfile: BoardProfile
    public var savedCamera: String?
    public var selectedPart: String?
    public var focusedPin: String?
    public var ledStates: [Bool]
    public var buzzerActive: Bool
    public var uartRxActive: Bool
    public var uartTxActive: Bool
    public var checkedWires: String

    public init(profile: BoardProfile = .xyd407) {
        self.activeProfile = profile
        let desc = Board3DDescriptor.forProfile(profile)
        self.savedCamera = nil
        self.selectedPart = nil
        self.focusedPin = nil
        self.ledStates = Array(repeating: false, count: desc.ledCount)
        self.buzzerActive = false
        self.uartRxActive = false
        self.uartTxActive = false
        self.checkedWires = ""
    }

    public var descriptor: Board3DDescriptor {
        Board3DDescriptor.forProfile(activeProfile)
    }

    /// 切换板型并重置全部依赖坐标与设备状态的字段；切换至同一板型时不做破坏性清空。
    public mutating func switchProfile(to newProfile: BoardProfile) {
        guard newProfile != activeProfile else { return }
        let desc = Board3DDescriptor.forProfile(newProfile)
        activeProfile = newProfile
        savedCamera = nil
        selectedPart = nil
        focusedPin = nil
        ledStates = Array(repeating: false, count: desc.ledCount)
        buzzerActive = false
        uartRxActive = false
        uartTxActive = false
        checkedWires = ""
    }
}

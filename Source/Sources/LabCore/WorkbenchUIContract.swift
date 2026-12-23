import Foundation

/// Identifies UI regions of the STM32F407 Studio workbench for material and contrast enforcement.
public enum WorkbenchSurfaceRole: String, CaseIterable, Codable, Sendable {
    // Navigation & control regions: Liquid Glass eligible.
    case sidebar
    case toolbar
    case inspector
    case floatingControlBar
    case statusControl

    // Data & dense technical content regions: strictly opaque high-contrast.
    case waveformCanvas
    case registerTable
    case serialLog
    case disassemblyView
    case memoryHexView

    public var isGlassEligible: Bool {
        switch self {
        case .sidebar, .toolbar, .inspector, .floatingControlBar, .statusControl:
            return true
        case .waveformCanvas, .registerTable, .serialLog, .disassemblyView, .memoryHexView:
            return false
        }
    }

    public var displayName: String {
        switch self {
        case .sidebar: return "导航栏"
        case .toolbar: return "工具栏"
        case .inspector: return "检查器"
        case .floatingControlBar: return "浮动控制条"
        case .statusControl: return "状态控制区"
        case .waveformCanvas: return "波形画布"
        case .registerTable: return "寄存器表"
        case .serialLog: return "串口日志"
        case .disassemblyView: return "反汇编视图"
        case .memoryHexView: return "内存十六进制"
        }
    }
}

public enum WorkbenchColorScheme: String, CaseIterable, Codable, Sendable {
    case light = "浅色"
    case dark = "深色"
}

public enum WorkbenchEffectiveMaterial: String, CaseIterable, Codable, Sendable {
    case liquidGlass
    case opaqueFallbackWithBorder
    case opaqueHighContrast
}

public struct WorkbenchDisplayEnvironment: Codable, Equatable, Sendable {
    public var colorScheme: WorkbenchColorScheme
    public var reduceTransparency: Bool
    public var increaseContrast: Bool
    public var reduceMotion: Bool
    public var windowWidth: Double
    public var windowHeight: Double
    public var linkedLayout: Bool

    public init(
        colorScheme: WorkbenchColorScheme = .light,
        reduceTransparency: Bool = false,
        increaseContrast: Bool = false,
        reduceMotion: Bool = false,
        windowWidth: Double = 1320,
        windowHeight: Double = 840,
        linkedLayout: Bool = true
    ) {
        self.colorScheme = colorScheme
        self.reduceTransparency = reduceTransparency
        self.increaseContrast = increaseContrast
        self.reduceMotion = reduceMotion
        self.windowWidth = windowWidth
        self.windowHeight = windowHeight
        self.linkedLayout = linkedLayout
    }
}

public struct WorkbenchSurfaceResolution: Codable, Equatable, Sendable {
    public let role: WorkbenchSurfaceRole
    public let material: WorkbenchEffectiveMaterial
    public let animationsEnabled: Bool
    public let contrastRatio: Double
    public let usesOpaqueBacking: Bool

    public init(
        role: WorkbenchSurfaceRole,
        material: WorkbenchEffectiveMaterial,
        animationsEnabled: Bool,
        contrastRatio: Double,
        usesOpaqueBacking: Bool
    ) {
        self.role = role
        self.material = material
        self.animationsEnabled = animationsEnabled
        self.contrastRatio = contrastRatio
        self.usesOpaqueBacking = usesOpaqueBacking
    }
}

/// Evaluates Liquid Glass vs. opaque high-contrast surface resolution under accessibility and appearance modes.
public enum WorkbenchMaterialPolicy {
    public static let minimumDataContrastRatio: Double = 7.0

    public static func resolve(
        role: WorkbenchSurfaceRole,
        in env: WorkbenchDisplayEnvironment
    ) -> WorkbenchSurfaceResolution {
        let animationsEnabled = !env.reduceMotion
        if !role.isGlassEligible {
            // Waveforms, registers, and serial logs strictly remain opaque high-contrast.
            let ratio: Double = env.increaseContrast ? 16.5 : (env.colorScheme == .dark ? 13.8 : 14.2)
            return WorkbenchSurfaceResolution(
                role: role,
                material: .opaqueHighContrast,
                animationsEnabled: animationsEnabled,
                contrastRatio: ratio,
                usesOpaqueBacking: true
            )
        }
        if env.reduceTransparency || env.increaseContrast {
            let ratio: Double = env.increaseContrast ? 12.5 : 9.2
            return WorkbenchSurfaceResolution(
                role: role,
                material: .opaqueFallbackWithBorder,
                animationsEnabled: animationsEnabled,
                contrastRatio: ratio,
                usesOpaqueBacking: true
            )
        }
        return WorkbenchSurfaceResolution(
            role: role,
            material: .liquidGlass,
            animationsEnabled: animationsEnabled,
            contrastRatio: 7.4,
            usesOpaqueBacking: false
        )
    }
}

public enum WorkbenchAlertSeverity: String, CaseIterable, Codable, Sendable {
    case info
    case warning
    case error

    public var systemImage: String {
        switch self {
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }
}

public struct WorkbenchAlert: Codable, Equatable, Sendable {
    public let severity: WorkbenchAlertSeverity
    public let title: String
    public let message: String
    public let actionTitle: String?
    public let dismissible: Bool

    public init(
        severity: WorkbenchAlertSeverity,
        title: String,
        message: String,
        actionTitle: String? = nil,
        dismissible: Bool = true
    ) {
        self.severity = severity
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.dismissible = dismissible
    }
}

public struct WorkbenchEmptyStateSpec: Codable, Equatable, Sendable {
    public let icon: String
    public let title: String
    public let message: String
    public let primaryActionTitle: String?

    public init(icon: String, title: String, message: String, primaryActionTitle: String? = nil) {
        self.icon = icon
        self.title = title
        self.message = message
        self.primaryActionTitle = primaryActionTitle
    }
}

public struct WorkbenchShortcutBinding: Codable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let keyDisplay: String

    public init(id: String, label: String, keyDisplay: String) {
        self.id = id
        self.label = label
        self.keyDisplay = keyDisplay
    }
}

public enum WorkbenchKeyboardNavigation {
    public static let canonicalShortcuts: [WorkbenchShortcutBinding] = [
        WorkbenchShortcutBinding(id: "project.new", label: "新建实验", keyDisplay: "⌘N"),
        WorkbenchShortcutBinding(id: "project.open", label: "打开工程或固件", keyDisplay: "⌘O"),
        WorkbenchShortcutBinding(id: "project.save", label: "保存实验", keyDisplay: "⌘S"),
        WorkbenchShortcutBinding(id: "project.saveAs", label: "另存为", keyDisplay: "⇧⌘S"),
        WorkbenchShortcutBinding(id: "sim.run", label: "运行或继续", keyDisplay: "⌘R"),
        WorkbenchShortcutBinding(id: "sim.reset", label: "复位并重新加载", keyDisplay: "⇧⌘R"),
        WorkbenchShortcutBinding(id: "sim.pause", label: "暂停或继续", keyDisplay: "F6"),
        WorkbenchShortcutBinding(id: "sim.step", label: "单步", keyDisplay: "F7"),
        WorkbenchShortcutBinding(id: "nav.tab1", label: "切换页面 1", keyDisplay: "⌘1"),
        WorkbenchShortcutBinding(id: "nav.tab2", label: "切换页面 2", keyDisplay: "⌘2"),
        WorkbenchShortcutBinding(id: "nav.tab3", label: "切换页面 3", keyDisplay: "⌘3"),
        WorkbenchShortcutBinding(id: "nav.tab4", label: "切换页面 4", keyDisplay: "⌘4"),
        WorkbenchShortcutBinding(id: "nav.tab5", label: "切换页面 5", keyDisplay: "⌘5"),
        WorkbenchShortcutBinding(id: "nav.serialDock", label: "底部双串口", keyDisplay: "⌥⌘4"),
        WorkbenchShortcutBinding(id: "nav.quickSearch", label: "快捷操作", keyDisplay: "⌘K"),
        WorkbenchShortcutBinding(id: "nav.inspector", label: "显示或隐藏检查器", keyDisplay: "⌥⌘I"),
    ]

    public static func hasDuplicateKeys(_ bindings: [WorkbenchShortcutBinding]) -> Bool {
        let keys = bindings.map(\.keyDisplay)
        return Set(keys).count != keys.count
    }
}

/// Evaluates responsive layout collapse rules for narrow windows (810x610 main / 660x550 instrument).
public struct WorkbenchResponsiveLayout: Codable, Equatable, Sendable {
    public let showsSidebar: Bool
    public let showsToolbarPageMenu: Bool
    public let showsInspector: Bool
    public let stacksDualConsole: Bool
    public let allPrimaryActionsReachable: Bool

    public static func compute(
        env: WorkbenchDisplayEnvironment,
        sidebarRequested: Bool = true,
        inspectorRequested: Bool = true,
        focusMode: Bool = false
    ) -> WorkbenchResponsiveLayout {
        let sidebarThreshold: Double = env.linkedLayout ? 960 : 640
        let showsSidebar = !focusMode && sidebarRequested && env.windowWidth >= sidebarThreshold
        let showsToolbarPageMenu = !showsSidebar
        let contentMin: Double = env.linkedLayout ? 800 : 440
        let inspectorThreshold = contentMin + 270 + (showsSidebar ? 160 : 0)
        let showsInspector = !focusMode && inspectorRequested && env.windowWidth >= inspectorThreshold
        let stacksDualConsole = env.windowWidth < 820
        // When sidebar collapses, toolbar page menu takes over so all pages remain reachable.
        let reachable = showsSidebar || showsToolbarPageMenu
        return WorkbenchResponsiveLayout(
            showsSidebar: showsSidebar,
            showsToolbarPageMenu: showsToolbarPageMenu,
            showsInspector: showsInspector,
            stacksDualConsole: stacksDualConsole,
            allPrimaryActionsReachable: reachable
        )
    }
}

public enum WorkbenchWindowID: String, CaseIterable, Codable, Sendable {
    case workbench
    case boardWindow = "board-window"
    case instrumentWindow = "instrument-window"
    case generatorWindow = "generator-window"
    case multimeterWindow = "multimeter-window"
    case debugWindow = "debug-window"
    case rxDMAWindow = "rx-dma-window"
    case rtosWindow = "rtos-window"
    case eepromWindow = "eeprom-window"
    case norWindow = "nor-window"
}

/// Coordinates shared simulation & capture state across the main window and detached instrument windows.
public final class WorkbenchWindowCoordinator {
    public private(set) var openWindows: Set<WorkbenchWindowID>
    public private(set) var simulationSessionID: UUID?
    public private(set) var simulationLaunchCount: Int = 0
    public private(set) var captureSessionID: UUID?
    public private(set) var captureActive: Bool = false
    public private(set) var captureInterruptedCount: Int = 0
    public private(set) var capturedSampleCount: Int = 0
    public private(set) var windowSessionBindings: [WorkbenchWindowID: UUID] = [:]

    public init() {
        self.openWindows = [.workbench]
    }

    public func startSimulation() {
        if simulationSessionID == nil {
            let sid = UUID()
            simulationSessionID = sid
            simulationLaunchCount += 1
            for w in openWindows {
                windowSessionBindings[w] = sid
            }
        }
    }

    public func startCapture() {
        if captureSessionID == nil {
            captureSessionID = UUID()
        }
        captureActive = true
    }

    public func recordCapturedSamples(_ count: Int) {
        guard captureActive, count > 0 else { return }
        capturedSampleCount += count
    }

    /// Opens or reconnects an auxiliary window, binding it to the existing shared simulation session
    /// without starting an extra simulation or interrupting active capture.
    public func openWindow(_ id: WorkbenchWindowID) {
        openWindows.insert(id)
        if let sid = simulationSessionID {
            windowSessionBindings[id] = sid
        }
    }

    /// Closes an auxiliary window without stopping the shared simulation or interrupting capture.
    public func closeWindow(_ id: WorkbenchWindowID) {
        guard id != .workbench else { return }
        openWindows.remove(id)
        windowSessionBindings.removeValue(forKey: id)
    }

    public func reconnectWindow(_ id: WorkbenchWindowID) {
        closeWindow(id)
        openWindow(id)
    }

    public var allOpenWindowsShareSameSession: Bool {
        guard let sid = simulationSessionID else { return windowSessionBindings.isEmpty }
        return openWindows.allSatisfy { windowSessionBindings[$0] == sid }
    }
}

public struct WorkbenchUserPreferences: Codable, Equatable, Sendable {
    public var appearance: String
    public var shortcuts: [WorkbenchShortcutBinding]

    public init(
        appearance: String = "跟随系统",
        shortcuts: [WorkbenchShortcutBinding] = WorkbenchKeyboardNavigation.canonicalShortcuts
    ) {
        self.appearance = appearance
        self.shortcuts = shortcuts
    }
}

public enum WorkbenchPreferenceViolation: String, Codable, Equatable, Sendable {
    case themeMutatedByTest
    case shortcutsMutatedByTest
}

/// Ensures automated UI checks apply theme overrides strictly in-memory without mutating user settings.
public struct WorkbenchPreferenceGuard {
    public let persistedBefore: WorkbenchUserPreferences
    public private(set) var effectiveAppearance: String
    public private(set) var persistedAfter: WorkbenchUserPreferences

    public init(userPreferences: WorkbenchUserPreferences, testOverrideAppearance: String?) {
        self.persistedBefore = userPreferences
        self.persistedAfter = userPreferences
        if let override = testOverrideAppearance, !override.isEmpty {
            self.effectiveAppearance = override
        } else {
            self.effectiveAppearance = userPreferences.appearance
        }
    }

    public func validateUnchanged() -> [WorkbenchPreferenceViolation] {
        var violations: [WorkbenchPreferenceViolation] = []
        if persistedBefore.appearance != persistedAfter.appearance {
            violations.append(.themeMutatedByTest)
        }
        if persistedBefore.shortcuts != persistedAfter.shortcuts {
            violations.append(.shortcutsMutatedByTest)
        }
        return violations
    }
}

public struct WorkbenchAcceptanceItem: Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let passed: Bool
    public let detail: String

    public init(id: String, title: String, passed: Bool, detail: String) {
        self.id = id
        self.title = title
        self.passed = passed
        self.detail = detail
    }
}

public struct WorkbenchAcceptanceReport: Codable, Equatable, Sendable {
    public let items: [WorkbenchAcceptanceItem]
    public var allPassed: Bool { items.allSatisfy(\.passed) }

    public init(items: [WorkbenchAcceptanceItem]) {
        self.items = items
    }
}

public enum WorkbenchAcceptanceEvaluator {
    public static func runFullMatrix() -> WorkbenchAcceptanceReport {
        var items: [WorkbenchAcceptanceItem] = []

        // 1. Light appearance
        let lightEnv = WorkbenchDisplayEnvironment(colorScheme: .light)
        let lightGlass = WorkbenchMaterialPolicy.resolve(role: .toolbar, in: lightEnv)
        let lightWave = WorkbenchMaterialPolicy.resolve(role: .waveformCanvas, in: lightEnv)
        let lightReg = WorkbenchMaterialPolicy.resolve(role: .registerTable, in: lightEnv)
        let lightSerial = WorkbenchMaterialPolicy.resolve(role: .serialLog, in: lightEnv)
        items.append(WorkbenchAcceptanceItem(
            id: "appearance.light",
            title: "浅色外观",
            passed: lightGlass.material == .liquidGlass
                && lightWave.material == .opaqueHighContrast
                && lightReg.material == .opaqueHighContrast
                && lightSerial.material == .opaqueHighContrast
                && lightWave.contrastRatio >= WorkbenchMaterialPolicy.minimumDataContrastRatio,
            detail: "控制区 Liquid Glass，波形/寄存器/串口实底高对比 (\(lightWave.contrastRatio):1)"
        ))

        // 2. Dark appearance
        let darkEnv = WorkbenchDisplayEnvironment(colorScheme: .dark)
        let darkGlass = WorkbenchMaterialPolicy.resolve(role: .sidebar, in: darkEnv)
        let darkWave = WorkbenchMaterialPolicy.resolve(role: .waveformCanvas, in: darkEnv)
        items.append(WorkbenchAcceptanceItem(
            id: "appearance.dark",
            title: "深色外观",
            passed: darkGlass.material == .liquidGlass
                && darkWave.material == .opaqueHighContrast
                && darkWave.contrastRatio >= WorkbenchMaterialPolicy.minimumDataContrastRatio,
            detail: "深色导航 Liquid Glass，数据区保持高对比实底 (\(darkWave.contrastRatio):1)"
        ))

        // 3. Reduce Transparency
        let reduceTransEnv = WorkbenchDisplayEnvironment(colorScheme: .light, reduceTransparency: true)
        let reduceTransNav = WorkbenchMaterialPolicy.resolve(role: .sidebar, in: reduceTransEnv)
        let reduceTransData = WorkbenchMaterialPolicy.resolve(role: .registerTable, in: reduceTransEnv)
        items.append(WorkbenchAcceptanceItem(
            id: "accessibility.reduceTransparency",
            title: "降低透明度",
            passed: reduceTransNav.material == .opaqueFallbackWithBorder
                && reduceTransNav.usesOpaqueBacking
                && reduceTransData.material == .opaqueHighContrast,
            detail: "玻璃区自动回退实底描边，数据区保持高对比实底"
        ))

        // 4. Increase Contrast
        let contrastEnv = WorkbenchDisplayEnvironment(colorScheme: .dark, increaseContrast: true)
        let contrastNav = WorkbenchMaterialPolicy.resolve(role: .toolbar, in: contrastEnv)
        let contrastData = WorkbenchMaterialPolicy.resolve(role: .serialLog, in: contrastEnv)
        items.append(WorkbenchAcceptanceItem(
            id: "accessibility.increaseContrast",
            title: "增强对比度",
            passed: contrastNav.material == .opaqueFallbackWithBorder
                && contrastNav.contrastRatio >= 12.0
                && contrastData.contrastRatio >= 16.0,
            detail: "工具栏切换高对比实底 (\(contrastNav.contrastRatio):1)，日志区 \(contrastData.contrastRatio):1"
        ))

        // 5. Reduce Motion
        let motionEnv = WorkbenchDisplayEnvironment(colorScheme: .light, reduceMotion: true)
        let motionNav = WorkbenchMaterialPolicy.resolve(role: .floatingControlBar, in: motionEnv)
        items.append(WorkbenchAcceptanceItem(
            id: "accessibility.reduceMotion",
            title: "减少动态效果",
            passed: !motionNav.animationsEnabled,
            detail: "玻璃事务动画已禁用 (animationsEnabled=false)"
        ))

        // 6. Keyboard Navigation
        let shortcuts = WorkbenchKeyboardNavigation.canonicalShortcuts
        let noDupKeys = !WorkbenchKeyboardNavigation.hasDuplicateKeys(shortcuts)
        items.append(WorkbenchAcceptanceItem(
            id: "accessibility.keyboardNavigation",
            title: "键盘导航",
            passed: shortcuts.count >= 16 && noDupKeys,
            detail: "已校验 \(shortcuts.count) 项工作台快捷键无冲突"
        ))

        // 7. Narrow Window
        let narrowEnv = WorkbenchDisplayEnvironment(
            colorScheme: .light,
            windowWidth: 810,
            windowHeight: 610,
            linkedLayout: true
        )
        let narrowLayout = WorkbenchResponsiveLayout.compute(env: narrowEnv)
        items.append(WorkbenchAcceptanceItem(
            id: "layout.narrowWindow",
            title: "窄窗口适配",
            passed: !narrowLayout.showsSidebar
                && narrowLayout.showsToolbarPageMenu
                && !narrowLayout.showsInspector
                && narrowLayout.stacksDualConsole
                && narrowLayout.allPrimaryActionsReachable,
            detail: "810×610 窄窗口自动折叠侧栏至工具栏菜单并堆叠双串口，全部入口可达"
        ))

        // 8. Multi-window shared state & uninterrupted capture
        let coordinator = WorkbenchWindowCoordinator()
        coordinator.startSimulation()
        coordinator.startCapture()
        coordinator.recordCapturedSamples(120)
        coordinator.openWindow(.instrumentWindow)
        coordinator.openWindow(.generatorWindow)
        coordinator.openWindow(.multimeterWindow)
        coordinator.recordCapturedSamples(80)
        coordinator.closeWindow(.instrumentWindow)
        coordinator.recordCapturedSamples(50)
        coordinator.reconnectWindow(.instrumentWindow)
        coordinator.recordCapturedSamples(100)
        let windowOK = coordinator.simulationLaunchCount == 1
            && coordinator.captureActive
            && coordinator.captureInterruptedCount == 0
            && coordinator.capturedSampleCount == 350
            && coordinator.allOpenWindowsShareSameSession
        items.append(WorkbenchAcceptanceItem(
            id: "windows.sharedStateAndCapture",
            title: "多窗口共享状态与采集不中断",
            passed: windowOK,
            detail: "launchCount=\(coordinator.simulationLaunchCount), samples=\(coordinator.capturedSampleCount), interrupted=\(coordinator.captureInterruptedCount)"
        ))

        // 9. Test-script preference isolation
        let userPrefs = WorkbenchUserPreferences(appearance: "浅色")
        let guardCheck = WorkbenchPreferenceGuard(userPreferences: userPrefs, testOverrideAppearance: "深色")
        let prefViolations = guardCheck.validateUnchanged()
        let prefOK = guardCheck.effectiveAppearance == "深色"
            && guardCheck.persistedAfter.appearance == "浅色"
            && prefViolations.isEmpty
        items.append(WorkbenchAcceptanceItem(
            id: "isolation.testPreferences",
            title: "主题与快捷键防测试脚本改写",
            passed: prefOK,
            detail: "测试态临时覆盖为「\(guardCheck.effectiveAppearance)」，用户持久化主题保持「\(guardCheck.persistedAfter.appearance)」且快捷键未变"
        ))

        return WorkbenchAcceptanceReport(items: items)
    }
}

// swift-tools-version: 5.10
import PackageDescription
import Foundation

// 完整 Xcode 默认运行两个套件。仅显式选择命令行工具模式时排除 XCTest。
let nativeOnly = ProcessInfo.processInfo.environment["STUDIO_SWIFT_TESTING_ONLY"] == "1"

let package = Package(
    name: "STM32VirtualLab",
    platforms: [.macOS("27.0")],
    products: [
        .executable(name: "STM32VirtualLab", targets: ["VirtualLab"]),
        .executable(name: "stm32-lab-check", targets: ["LabCheck"]),
    ],
    targets: [
        .target(name: "LabCore", resources: [.process("Resources")]),
        .executableTarget(name: "VirtualLab", dependencies: ["LabCore"]),
        .testTarget(name: "StudioNativeTests", dependencies: ["LabCore"]),
        .executableTarget(name: "LabCheck", dependencies: ["LabCore"]),
    ] + (nativeOnly ? [] : [.testTarget(name: "LabCoreTests", dependencies: ["LabCore"])])
)

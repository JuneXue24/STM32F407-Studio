// swift-tools-version: 5.10
import PackageDescription
import Foundation

// 完整 Xcode 默认运行两个套件。仅显式选择命令行工具模式时排除 XCTest。
let nativeOnly = ProcessInfo.processInfo.environment["STUDIO_SWIFT_TESTING_ONLY"] == "1"

var dependencies: [Package.Dependency] = []
var coreDependencies: [Target.Dependency] = []
var products: [Product] = [.executable(name: "stm32-lab-check", targets: ["LabCheck"])]
var platformTargets: [Target] = []
#if os(Linux)
// Linux builds only the CLI and tests. Keep macOS builds offline with system CryptoKit.
dependencies.append(.package(url: "https://github.com/apple/swift-crypto.git", exact: "3.12.3"))
coreDependencies.append(.product(name: "Crypto", package: "swift-crypto"))
platformTargets.append(.target(name: "LinuxFileOps"))
coreDependencies.append("LinuxFileOps")
#else
products.insert(.executable(name: "STM32VirtualLab", targets: ["VirtualLab"]), at: 0)
platformTargets.append(.executableTarget(name: "VirtualLab", dependencies: ["LabCore"]))
#endif

let package = Package(
    name: "STM32VirtualLab",
    platforms: [.macOS("27.0")],
    products: products,
    dependencies: dependencies,
    targets: platformTargets + [
        .target(name: "LabCore", dependencies: coreDependencies, resources: [.process("Resources")]),
        .testTarget(name: "StudioNativeTests", dependencies: ["LabCore"]),
        .executableTarget(name: "LabCheck", dependencies: ["LabCore"]),
    ] + (nativeOnly ? [] : [.testTarget(name: "LabCoreTests", dependencies: ["LabCore"])])
)

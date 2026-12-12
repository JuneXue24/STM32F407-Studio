// swift-tools-version: 5.10
import PackageDescription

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
        .testTarget(name: "LabCoreTests", dependencies: ["LabCore"]),
        .executableTarget(name: "LabCheck", dependencies: ["LabCore"]),
    ]
)

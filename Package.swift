// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CuePivot",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "CueCore"),
        .target(name: "ATEMBridge"),
        .executableTarget(name: "CuePivot", dependencies: ["CueCore", "ATEMBridge"]),
        .testTarget(name: "CueCoreTests", dependencies: ["CueCore", "CuePivot"])
    ],
    cxxLanguageStandard: .cxx17
)

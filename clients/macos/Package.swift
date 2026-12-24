// swift-tools-version: 5.10
import PackageDescription

let package = Package(
  name: "Hyprbeam",
  platforms: [.macOS("26.0")],
  targets: [
    .target(name: "HyprbeamCore"),
    .executableTarget(name: "Hyprbeam", dependencies: ["HyprbeamCore"]),
    .testTarget(name: "HyprbeamCoreTests", dependencies: ["HyprbeamCore"]),
  ]
)

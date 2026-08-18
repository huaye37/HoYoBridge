// swift-tools-version: 6.2

import PackageDescription

let package = Package(
  name: "MacGameBridge",
  platforms: [
    .macOS(.v15)
  ],
  products: [
    .library(name: "BridgeCore", targets: ["BridgeCore"]),
    .executable(name: "bridge-probe", targets: ["BridgeProbe"]),
    .executable(name: "bridge-catalog", targets: ["BridgeCatalog"]),
  ],
  targets: [
    .target(name: "BridgeCore"),
    .executableTarget(name: "BridgeProbe", dependencies: ["BridgeCore"]),
    .executableTarget(name: "BridgeCatalog", dependencies: ["BridgeCore"]),
    .testTarget(name: "BridgeCoreTests", dependencies: ["BridgeCore"]),
  ]
)

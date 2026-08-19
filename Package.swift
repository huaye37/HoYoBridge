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
  dependencies: [
    .package(
      url: "https://github.com/apple/swift-protobuf.git",
      exact: "1.38.1"
    )
  ],
  targets: [
    .target(
      name: "BridgeCore",
      dependencies: [
        .product(name: "SwiftProtobuf", package: "swift-protobuf")
      ],
      plugins: [
        .plugin(name: "SwiftProtobufPlugin", package: "swift-protobuf")
      ]
    ),
    .executableTarget(name: "BridgeProbe", dependencies: ["BridgeCore"]),
    .executableTarget(name: "BridgeCatalog", dependencies: ["BridgeCore"]),
    .testTarget(
      name: "BridgeCoreTests",
      dependencies: [
        "BridgeCore",
        .product(name: "SwiftProtobuf", package: "swift-protobuf"),
      ]
    ),
  ]
)

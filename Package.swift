// swift-tools-version: 5.10
import PackageDescription

let package = Package(
  name: "efbr",
  platforms: [.macOS(.v14)],
  products: [
    .executable(name: "efbr", targets: ["efbr"]),
    .library(name: "EcoFlowKit", targets: ["EcoFlowKit"]),
  ],
  targets: [
    .target(name: "EcoFlowKit"),
    .executableTarget(name: "efbr", dependencies: ["EcoFlowKit"]),
    .testTarget(
      name: "EcoFlowKitTests",
      dependencies: ["EcoFlowKit"],
      resources: [.copy("Fixtures")]
    ),
    .testTarget(name: "efbrTests", dependencies: ["efbr", "EcoFlowKit"]),
  ]
)

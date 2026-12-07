// swift-tools-version: 6.2
import PackageDescription

/// Every Tote target builds in the Swift 6 language mode (strict concurrency)
/// and treats warnings as errors, so a slice cannot land with a data-race or
/// deprecation warning that a later slice then has to clean up. The setting
/// is per target, so dependencies (GRDB, snapshot testing) are not affected.
let strictSettings: [SwiftSetting] = [
  .treatAllWarnings(as: .error)
]

let package = Package(
  name: "Tote",
  platforms: [.macOS(.v14)],
  products: [
    .executable(name: "ToteHelper", targets: ["ToteHelper"])
  ],
  dependencies: [
    // MIT. Snapshot tests for ToteUI (AGENTS.md allowed list). Test-only.
    .package(url: "https://github.com/pointfreeco/swift-snapshot-testing", from: "1.19.7")
  ],
  targets: [
    .target(
      name: "ToteCore",
      swiftSettings: strictSettings
    ),
    .target(
      name: "ToteUI",
      dependencies: ["ToteCore"],
      swiftSettings: strictSettings
    ),
    .executableTarget(
      name: "ToteHelper",
      dependencies: ["ToteCore", "ToteUI"],
      // Copied into ToteHelper.app by scripts/build-helper-app.sh.
      exclude: ["Info.plist"],
      swiftSettings: strictSettings
    ),
    .testTarget(
      name: "ToteCoreTests",
      dependencies: ["ToteCore"],
      swiftSettings: strictSettings
    ),
    .testTarget(
      name: "ToteUITests",
      dependencies: [
        "ToteUI",
        .product(name: "SnapshotTesting", package: "swift-snapshot-testing"),
      ],
      exclude: ["__Snapshots__"],
      swiftSettings: strictSettings
    ),
  ],
  swiftLanguageModes: [.v6]
)

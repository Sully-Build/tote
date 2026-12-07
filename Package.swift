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
    // MIT. SQLite store with FTS5 for ToteCore (AGENTS.md allowed list).
    .package(url: "https://github.com/groue/GRDB.swift", from: "7.12.1"),
    // MIT. Snapshot tests for ToteUI (AGENTS.md allowed list). Test-only.
    .package(url: "https://github.com/pointfreeco/swift-snapshot-testing", from: "1.19.7"),
  ],
  targets: [
    .target(
      name: "ToteCore",
      dependencies: [.product(name: "GRDB", package: "GRDB.swift")],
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
    // R14: the memory benchmark (scripts/memory-benchmark.sh). A tool for
    // people, not part of the helper and not run by the gate; the gate
    // only builds it, so it cannot rot.
    .executableTarget(
      name: "ToteMemoryBenchmark",
      dependencies: ["ToteCore", "ToteUI", "ToteBenchmarkSupport"],
      swiftSettings: strictSettings
    ),
    // The benchmark folder's safety rules (which folder the tool may write
    // into or delete), in a library so a test can check them.
    .target(
      name: "ToteBenchmarkSupport",
      swiftSettings: strictSettings
    ),
    .testTarget(
      name: "ToteBenchmarkSupportTests",
      dependencies: ["ToteBenchmarkSupport"],
      swiftSettings: strictSettings
    ),
    .testTarget(
      name: "ToteCoreTests",
      dependencies: ["ToteCore", .product(name: "GRDB", package: "GRDB.swift")],
      // Fixture images for the OCR tests (scripts/make-ocr-fixtures.swift).
      resources: [.copy("Fixtures")],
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

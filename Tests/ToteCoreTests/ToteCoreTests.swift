import Foundation
import Testing

@testable import ToteCore

/// One release has one version. The helper sends `Tote.version` in `hello`,
/// the bundle gets its version from `npm/package.json`
/// (`scripts/build-helper-app.sh`), and the npm tarball carries the same
/// file. If one of them is bumped alone, a release ships a helper whose
/// `hello` and Info.plist name a different version than the client it was
/// released with, and a host cannot tell which pair it has.
@Suite struct ToteVersionTests {
  static let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()

  static func json(_ path: String) throws -> [String: Any] {
    let data = try Data(contentsOf: root.appendingPathComponent(path))
    return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
  }

  @Test func versionIsPlainMajorMinorPatch() {
    #expect(Tote.version.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+/) != nil)
  }

  @Test func npmPackageHasToteVersion() throws {
    let package = try Self.json("npm/package.json")
    #expect(package["version"] as? String == Tote.version)
  }

  /// `npm ci` in the gate fails when the lockfile disagrees with
  /// package.json on dependencies, but not on the package's own version.
  @Test func npmLockfileHasToteVersion() throws {
    let lock = try Self.json("npm/package-lock.json")
    let packages = try #require(lock["packages"] as? [String: Any])
    let rootPackage = try #require(packages[""] as? [String: Any])
    #expect(lock["version"] as? String == Tote.version)
    #expect(rootPackage["version"] as? String == Tote.version)
  }

  /// The example app links the client with `file:../npm`; its lockfile
  /// records that client's version.
  @Test func exampleLockfileRecordsToteVersion() throws {
    let lock = try Self.json("example/package-lock.json")
    let packages = try #require(lock["packages"] as? [String: Any])
    let client = try #require(packages["../npm"] as? [String: Any])
    #expect(client["version"] as? String == Tote.version)
  }

  /// npm only packs a LICENSE that sits in the package folder, so `npm/`
  /// holds a copy of the root LICENSE. A copy can drift; this keeps it equal.
  @Test func npmLicenseIsTheRootLicense() throws {
    let rootLicense = try Data(contentsOf: Self.root.appendingPathComponent("LICENSE"))
    let npmLicense = try Data(contentsOf: Self.root.appendingPathComponent("npm/LICENSE"))
    #expect(npmLicense == rootLicense)
  }
}

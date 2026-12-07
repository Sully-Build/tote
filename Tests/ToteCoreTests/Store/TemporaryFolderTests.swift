import Foundation
import Testing

@testable import ToteCore

/// Proves test temp folders are deleted after use. Without this, each
/// `swift test` run left folders behind (one held a 50 MB screenshot), and
/// overnight runs in several worktrees filled the disk.
@Suite struct TemporaryFolderTests {
  static func exists(_ url: URL) -> Bool {
    FileManager.default.fileExists(atPath: url.path)
  }

  @Test func theFolderIsGoneAfterTheBody() throws {
    let folder = try StoreFixtures.withTemporaryFolder { folder in
      try Data([1, 2, 3]).write(to: folder.appendingPathComponent("file"))
      #expect(Self.exists(folder))
      return folder
    }
    #expect(!Self.exists(folder))
  }

  @Test func theFolderIsGoneWhenTheBodyThrows() {
    struct Boom: Error {}
    var seen: URL?
    #expect(throws: Boom.self) {
      try StoreFixtures.withTemporaryFolder { folder in
        seen = folder
        throw Boom()
      }
    }
    #expect(seen.map(Self.exists) == false)
  }

  @Test func theFolderIsGoneAfterAnAsyncBody() async throws {
    let folder = try await StoreFixtures.withTemporaryFolder { folder in
      await Task.yield()
      #expect(Self.exists(folder))
      return folder
    }
    #expect(!Self.exists(folder))
  }

  /// The adapter suite makes its folder in `init`, so it deletes it when the
  /// suite instance goes away after each test.
  @MainActor @Test func theScreenshotAdapterSuiteDeletesItsFolder() throws {
    var suite: SystemScreenshotAdapterTests? = try SystemScreenshotAdapterTests()
    let folder = try #require(suite?.folder)
    #expect(Self.exists(folder))
    suite = nil
    #expect(!Self.exists(folder))
  }
}

import Foundation
import Testing

@testable import ToteCore

@Suite struct ClipStoreSettingsTests {
  struct Sample: Codable, Equatable {
    var retention: Retention
    var paused: Bool
  }

  @Test func aMissingSettingReadsAsNil() throws {
    let store = try StoreFixtures.inMemoryStore()

    #expect(try store.setting(Sample.self, forKey: "rules") == nil)
  }

  @Test func aSettingReadsBackAsWritten() throws {
    let store = try StoreFixtures.inMemoryStore()

    try store.setSetting(Sample(retention: .days90, paused: true), forKey: "rules")

    #expect(
      try store.setting(Sample.self, forKey: "rules") == Sample(retention: .days90, paused: true))
  }

  @Test func writingASettingAgainReplacesIt() throws {
    let store = try StoreFixtures.inMemoryStore()
    try store.setSetting(Sample(retention: .days7, paused: false), forKey: "rules")

    try store.setSetting(Sample(retention: .forever, paused: false), forKey: "rules")

    #expect(try store.setting(Sample.self, forKey: "rules")?.retention == .forever)
  }

  @Test func settingsSurviveAReopen() throws {
    let folder = try StoreFixtures.temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    try ClipStore(dataDir: folder).setSetting(
      Sample(retention: .days15, paused: true), forKey: "rules")

    #expect(
      try ClipStore(dataDir: folder).setting(Sample.self, forKey: "rules")?.retention == .days15)
  }
}

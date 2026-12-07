import Foundation
import Testing

@testable import ToteCore

/// What the helper does with each `settings.set` before capture sees it.
@Suite struct HelperSessionSettingsTests {
  typealias P = ToteProtocol

  func makeSession() -> HelperSession {
    HelperSession(status: {
      P.Status(
        clipCount: 0,
        permissions: P.Permissions(accessibility: .notGranted, screenRecording: .notGranted))
    })
  }

  func set(_ settings: P.Settings, id: String) throws -> LineBuffer.Item {
    let message = P.HostMessage.settingsSet(P.SettingsSetMessage(id: id, settings: settings))
    return .line(try JSONEncoder().encode(message))
  }

  /// The schema states the size range in words only, so the decoder takes
  /// 0; the session must refuse it whole (S4 SettingsCheck), or a size of 0
  /// would skip every copy.
  @Test(arguments: [0, -1, 251, Int.max])
  func aSizeOutsideTheRangeIsRefusedAndNothingChanges(size: Int) throws {
    let session = makeSession()
    var changes = 0
    var received = 0
    session.onSettingsChange = { _ in changes += 1 }
    session.onSettingsReceived = { _ in received += 1 }
    var bad = P.Settings.defaults
    bad.maxItemSizeMB = size

    let reply = session.receive(try set(bad, id: "r1"))

    #expect(
      reply == [
        .eventError(
          P.ErrorEventMessage(
            code: .badSettings,
            message: "$.settings.maxItemSizeMB: must be from 1 to 250, or absent",
            replyTo: "r1"))
      ])
    #expect(session.settings == .defaults)
    #expect(changes == 0)
    #expect(received == 0)
  }

  @Test(arguments: [1, 250])
  func aSizeAtTheEdgeOfTheRangeIsKept(size: Int) throws {
    let session = makeSession()
    var settings = P.Settings.defaults
    settings.maxItemSizeMB = size

    let reply = session.receive(try set(settings, id: "r1"))

    #expect(reply == [.settings(P.SettingsMessage(replyTo: "r1", settings: settings))])
    #expect(session.settings == settings)
  }

  /// Capture waits for the host's first settings (a host may have saved
  /// `paused: true`). A host whose settings equal the defaults must still be
  /// heard, so this hook fires on every accepted `settings.set`, not only on
  /// a change.
  @Test func everyAcceptedSetIsReportedEvenWhenNothingChanged() throws {
    let session = makeSession()
    var received: [P.Settings] = []
    var changes = 0
    session.onSettingsReceived = { received.append($0) }
    session.onSettingsChange = { _ in changes += 1 }

    _ = session.receive(try set(.defaults, id: "r1"))
    _ = session.receive(try set(.defaults, id: "r2"))

    #expect(received == [.defaults, .defaults])
    #expect(changes == 0)
  }

  @Test func aGetIsNotReportedAsReceivedSettings() {
    let session = makeSession()
    var received = 0
    session.onSettingsReceived = { _ in received += 1 }

    _ = session.receive(.line(Data(#"{"type":"settings.get","id":"r1"}"#.utf8)))

    #expect(received == 0)
  }
}

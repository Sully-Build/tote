import Foundation
import Testing

@testable import ToteCore

@Suite struct HelperSessionTests {
  typealias P = ToteProtocol

  static let noPermissions = P.Permissions(accessibility: .notGranted, screenRecording: .notGranted)

  /// A status source the test controls.
  final class FakeStatus {
    var status = P.Status(clipCount: 0, permissions: HelperSessionTests.noPermissions)
  }

  func makeSession(_ fake: FakeStatus = FakeStatus()) -> HelperSession {
    HelperSession(status: { fake.status })
  }

  func line(_ json: String) -> LineBuffer.Item { .line(Data(json.utf8)) }

  static let custom = P.Settings(
    paused: true, retention: .days7, maxItemSizeMB: 20, ignoredApps: ["com.example.vault"],
    skippedTypes: ["public.png"], clickAction: .copy,
    screens: [P.ScreenSetting(screenId: "UUID-1", mode: .pill)])

  static let customJSON =
    #"{"paused":true,"retention":"days7","maxItemSizeMB":20,"ignoredApps":["com.example.vault"],"skippedTypes":["public.png"],"clickAction":"copy","screens":[{"screenId":"UUID-1","mode":"pill"}]}"#

  @Test func defaultsFollowTheDesign() {
    // DESIGN.md decision 16 (30 days), section 0 item 24 (paste on click),
    // on by default (decision 15), no lists, every screen on its default,
    // the default shortcuts (decision 13; ShortcutSettingsTests), screenshot
    // history off (questions.md Q10: the folder is often the Desktop, and
    // reading it shows a macOS prompt, so it waits for the user).
    #expect(
      P.Settings.defaults
        == P.Settings(
          paused: false, retention: .days30, maxItemSizeMB: nil, ignoredApps: [], skippedTypes: [],
          clickAction: .paste, screens: [], shortcuts: .defaults, screenshotHistory: false))
  }

  /// Settings that decode but break a rule the decoders cannot check
  /// (`SettingsCheck`) are refused whole: the helper never runs with a
  /// shortcut that takes a plain key, or with a size limit of 0.
  @Test(arguments: [
    (
      #""shortcuts":{"openNotch":{"key":"v","modifiers":["shift"]}}"#,
      "$.settings.shortcuts.openNotch.modifiers: must hold command, control or option"
    ),
    (
      #""shortcuts":{"pasteRecent":{"modifiers":[]}}"#,
      "$.settings.shortcuts.pasteRecent.modifiers: must hold command, control or option"
    ),
    (#""maxItemSizeMB":0"#, "$.settings.maxItemSizeMB: must be from 1 to 250, or absent"),
  ])
  func settingsThatFailTheCheckAreRefused(field: String, message: String) {
    let session = makeSession()
    var changes = 0
    session.onSettingsChange = { _ in changes += 1 }
    let settings =
      #"{"paused":false,"retention":"days30","ignoredApps":[],"skippedTypes":[],"clickAction":"paste","screens":[],"#
      + field + "}"
    let reply = session.receive(
      line(#"{"type":"settings.set","id":"r4","settings":\#(settings)}"#))
    #expect(
      reply == [
        .eventError(P.ErrorEventMessage(code: .badSettings, message: message, replyTo: "r4"))
      ])
    #expect(session.settings == .defaults)
    #expect(changes == 0)
  }

  @Test func startSendsHelloThenStatus() {
    let fake = FakeStatus()
    fake.status.clipCount = 3
    #expect(
      makeSession(fake).start() == [
        .hello(P.HelloMessage(protocolVersion: 2, toteVersion: Tote.version)),
        .status(P.StatusMessage(status: fake.status)),
      ])
  }

  @Test func getAnswersWithTheSettingsInForce() {
    let session = makeSession()
    #expect(
      session.receive(line(#"{"type":"settings.get","id":"r1"}"#)) == [
        .settings(P.SettingsMessage(replyTo: "r1", settings: .defaults))
      ])
  }

  @Test func setReplacesTheSettingsAndAnswers() {
    let session = makeSession()
    var changes: [P.Settings] = []
    session.onSettingsChange = { changes.append($0) }
    let reply = session.receive(
      line(#"{"type":"settings.set","id":"r2","settings":\#(Self.customJSON)}"#))
    #expect(reply == [.settings(P.SettingsMessage(replyTo: "r2", settings: Self.custom))])
    #expect(session.settings == Self.custom)
    #expect(changes == [Self.custom])
    #expect(
      session.receive(line(#"{"type":"settings.get","id":"r3"}"#)) == [
        .settings(P.SettingsMessage(replyTo: "r3", settings: Self.custom))
      ])
  }

  /// The client re-sends the settings after every restart; that must not
  /// rebuild the notch or restart capture when nothing changed.
  @Test func setWithTheSameSettingsDoesNotReportAChange() {
    let session = makeSession()
    var changes = 0
    session.onSettingsChange = { _ in changes += 1 }
    let set = #"{"type":"settings.set","id":"r1","settings":\#(Self.customJSON)}"#
    _ = session.receive(line(set))
    _ = session.receive(line(set.replacingOccurrences(of: "\"r1\"", with: "\"r2\"")))
    #expect(changes == 1)
  }

  @Test func badSettingsAreRefusedWithTheRequestId() {
    let session = makeSession()
    var changes = 0
    session.onSettingsChange = { _ in changes += 1 }
    let bad = Self.customJSON.replacingOccurrences(of: "\"days7\"", with: "\"SECRET-CLIP\"")
    let reply = session.receive(line(#"{"type":"settings.set","id":"r9","settings":\#(bad)}"#))
    #expect(
      reply == [
        .eventError(
          P.ErrorEventMessage(
            code: .badSettings, message: "$.settings.retention: invalid value", replyTo: "r9"))
      ])
    #expect(session.settings == .defaults)
    #expect(changes == 0)
  }

  @Test func unknownMessageTypeIsABadMessageWithTheRequestId() {
    #expect(
      makeSession().receive(line(#"{"type":"clips.dump","id":"r4"}"#)) == [
        .eventError(
          P.ErrorEventMessage(code: .badMessage, message: "$.type: invalid value", replyTo: "r4"))
      ])
  }

  @Test func aSettingsSetWithABadIdIsABadMessage() {
    #expect(
      makeSession().receive(
        line(#"{"type":"settings.set","id":5,"settings":\#(Self.customJSON)}"#))
        == [.eventError(P.ErrorEventMessage(code: .badMessage, message: "$.id: wrong type"))])
  }

  @Test func notJSONIsABadMessageWithoutReplyTo() {
    #expect(
      makeSession().receive(line("SECRET-CLIP not json")) == [
        .eventError(P.ErrorEventMessage(code: .badMessage, message: "$: not valid JSON"))
      ])
  }

  @Test func aLineOverTheLimitIsABadMessage() {
    #expect(
      makeSession().receive(.tooLong) == [
        .eventError(
          P.ErrorEventMessage(
            code: .badMessage, message: "$: line longer than \(HelperSession.maxLineBytes) bytes"))
      ])
  }

  @Test func statusIsSentAgainOnlyWhenItChanged() {
    let fake = FakeStatus()
    let session = makeSession(fake)
    _ = session.start()
    #expect(session.refreshStatus() == [])
    fake.status.clipCount = 1
    #expect(session.refreshStatus() == [.status(P.StatusMessage(status: fake.status))])
    #expect(session.refreshStatus() == [])
  }
}

@Suite struct HelperOutputTests {
  typealias P = ToteProtocol

  @Test func eachMessageIsOneLine() throws {
    let clip = P.Clip.forHost(id: "c1", kind: .text, text: "two\nlines", paths: [])
    let data = HelperOutput.line(for: .eventAction(P.ActionEventMessage(actionId: "a", clip: clip)))
    #expect(data.last == 0x0A)
    #expect(data.dropLast().contains(0x0A) == false)
    let back = try JSONDecoder().decode(P.HelperMessage.self, from: data.dropLast())
    #expect(back == .eventAction(P.ActionEventMessage(actionId: "a", clip: clip)))
  }

  /// A message the encoder refuses (text over the limit, built without
  /// `Clip.forHost`) becomes an internal error that names only the message
  /// type, so the host hears about the bug and the text is not sent.
  @Test func aMessageThatCannotBeEncodedBecomesAnInternalError() throws {
    let secret = "SECRET-" + String(repeating: "x", count: 20000)
    let clip = P.Clip(id: "c1", kind: .text, text: secret, paths: [])
    let data = HelperOutput.line(for: .eventAction(P.ActionEventMessage(actionId: "a", clip: clip)))
    let back = try JSONDecoder().decode(P.HelperMessage.self, from: data.dropLast())
    #expect(
      back
        == .eventError(
          P.ErrorEventMessage(
            code: .internal, message: "could not encode a message of type event.action")))
    #expect(String(decoding: data, as: UTF8.self).contains("SECRET") == false)
  }
}

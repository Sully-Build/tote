import Foundation
import Testing

@testable import ToteCore

/// `pasteboard.requestAccess` in the session (BUILD_PLAN.md S17). The read
/// itself is `ClipboardWatcher.answer(_:)`, tested with the fake pasteboard;
/// the session only routes the request to it.
@Suite struct HelperSessionPasteboardTests {
  typealias P = ToteProtocol

  func makeSession() -> HelperSession {
    HelperSession(status: {
      P.Status(
        clipCount: 0,
        permissions: P.Permissions(accessibility: .notGranted, screenRecording: .notGranted))
    })
  }

  func line(_ json: String) -> LineBuffer.Item { .line(Data(json.utf8)) }

  @Test func aRequestForPasteboardAccessGoesToTheCaptureHandler() {
    let session = makeSession()
    var requests: [String] = []
    let answer = P.HelperMessage.pasteboardAccess(
      P.PasteboardAccessMessage(
        replyTo: "r7", result: .asked,
        pasteboardAccess: P.PasteboardAccess(state: .needsAccess, copiesNotSaved: 2)))
    session.onPasteboardRequestAccess = { request in
      requests.append(request.id)
      return answer
    }

    #expect(session.receive(line(#"{"type":"pasteboard.requestAccess","id":"r7"}"#)) == [answer])
    #expect(requests == ["r7"])
  }

  /// Until capture is connected (and always with --headless) nothing can
  /// make the read, so the request fails at once instead of timing out.
  @Test func withoutCaptureARequestForPasteboardAccessIsAnInternalError() {
    let session = makeSession()

    #expect(
      session.receive(line(#"{"type":"pasteboard.requestAccess","id":"r8"}"#)) == [
        .eventError(
          P.ErrorEventMessage(
            code: .internal, message: "clipboard capture is not running", replyTo: "r8"))
      ])
  }

  // MARK: history.clear (audit finding 1)

  /// The answer comes later, from the pipeline's worker, so the session
  /// returns nothing now and the handler sends it.
  @Test func clearHistoryGoesToItsHandlerAndAnswersLater() {
    let session = makeSession()
    var requests: [String] = []
    session.onClearHistory = { requests.append($0.id) }

    #expect(session.receive(line(#"{"type":"history.clear","id":"r3"}"#)) == [])
    #expect(requests == ["r3"])
  }

  @Test func withoutAHistoryClearHistoryIsAnInternalError() {
    let session = makeSession()

    #expect(
      session.receive(line(#"{"type":"history.clear","id":"r4"}"#)) == [
        .eventError(
          P.ErrorEventMessage(code: .internal, message: "no clip history is open", replyTo: "r4"))
      ])
  }

  @Test func thePasteboardAccessAnswerIsOneLine() throws {
    let message = P.HelperMessage.pasteboardAccess(
      P.PasteboardAccessMessage(
        replyTo: "r9", result: .nothingToRead,
        pasteboardAccess: P.PasteboardAccess(state: .denied, copiesNotSaved: 0)))
    let data = HelperOutput.line(for: message)
    #expect(data.last == 0x0A)
    #expect(data.dropLast().contains(0x0A) == false)
    #expect(try JSONDecoder().decode(P.HelperMessage.self, from: data.dropLast()) == message)
    #expect(HelperOutput.type(message) == "pasteboard.access")
  }
}

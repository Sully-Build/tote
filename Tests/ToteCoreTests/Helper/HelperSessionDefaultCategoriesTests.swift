import Foundation
import Testing

@testable import ToteCore

/// R5: `defaultCategories.set` in the protocol session. The session checks
/// the list and hands a good one to the store side (`onDefaultCategories`);
/// it writes nothing itself.
@Suite struct HelperSessionDefaultCategoriesTests {
  typealias P = ToteProtocol

  final class Calls { var requests: [P.DefaultCategoriesSetMessage] = [] }

  func makeSession(_ calls: Calls? = nil) -> HelperSession {
    let session = HelperSession(status: {
      P.Status(
        clipCount: 0,
        permissions: P.Permissions(accessibility: .notGranted, screenRecording: .notGranted))
    })
    if let calls {
      session.onDefaultCategories = { request in
        calls.requests.append(request)
        return .defaultCategories(
          P.DefaultCategoriesMessage(replyTo: request.id, added: request.categories.map(\.id)))
      }
    }
    return session
  }

  func line(_ message: P.HostMessage) throws -> LineBuffer.Item {
    .line(try JSONEncoder().encode(message))
  }

  static let good = [
    P.DefaultCategory(id: "prompts", name: "Prompts", color: .purple),
    P.DefaultCategory(id: "snippets", name: "Snippets", color: .teal),
  ]

  @Test func aGoodListGoesToTheStoreSideAndItsAnswerIsSent() throws {
    let calls = Calls()
    let session = makeSession(calls)
    let request = P.DefaultCategoriesSetMessage(id: "r1", categories: Self.good)

    let reply = session.receive(try line(.defaultCategoriesSet(request)))

    #expect(calls.requests == [request])
    #expect(
      reply == [
        .defaultCategories(
          P.DefaultCategoriesMessage(replyTo: "r1", added: ["prompts", "snippets"]))
      ])
  }

  @Test func aBadListIsRefusedWholeAndNothingIsWritten() throws {
    let calls = Calls()
    let session = makeSession(calls)
    let bad = Self.good + [P.DefaultCategory(id: "prompts", name: "Other", color: .red)]

    let reply = session.receive(
      try line(.defaultCategoriesSet(P.DefaultCategoriesSetMessage(id: "r2", categories: bad))))

    #expect(calls.requests.isEmpty)
    #expect(
      reply == [
        .eventError(
          P.ErrorEventMessage(
            code: .badMessage, message: "$.categories[2].id: used by an earlier default",
            replyTo: "r2"))
      ])
  }

  @Test func withoutAHistoryTheRequestFailsAtOnce() throws {
    let session = makeSession()

    let reply = session.receive(
      try line(
        .defaultCategoriesSet(P.DefaultCategoriesSetMessage(id: "r3", categories: Self.good))))

    #expect(
      reply == [
        .eventError(
          P.ErrorEventMessage(code: .internal, message: "no clip history is open", replyTo: "r3"))
      ])
  }

  @Test func anUnknownColourIsABadMessageWithItsIDThatNeverEchoesTheValue() {
    let calls = Calls()
    let session = makeSession(calls)
    let json =
      ##"{"type":"defaultCategories.set","id":"r4","categories":[{"id":"a","name":"A","color":"#c0ffee"}]}"##

    let reply = session.receive(.line(Data(json.utf8)))

    guard case .eventError(let error) = reply.first else {
      Issue.record("expected an error, got \(reply)")
      return
    }
    #expect(error.code == .badMessage)
    #expect(error.replyTo == "r4")
    #expect(!error.message.contains("c0ffee"))
    #expect(calls.requests.isEmpty)
  }

  @Test func theAnswerEncodesAsOneLine() {
    let data = HelperOutput.line(
      for: .defaultCategories(P.DefaultCategoriesMessage(replyTo: "r1", added: ["a"])))
    let text = String(decoding: data, as: UTF8.self)
    #expect(text == #"{"added":["a"],"replyTo":"r1","type":"defaultCategories"}"# + "\n")
  }
}

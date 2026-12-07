import Foundation
import Testing

@testable import ToteCore

/// What the live helper does with each shelf action (S16 wires the shelf
/// into the helper): paste and copy through S8's paster, host actions to
/// the host, tools left to their slices. Fakes for the pasteboard, keys and
/// export folder; an in-memory store.
@MainActor @Suite struct ShelfActionHandlerTests {
  typealias P = ToteProtocol

  let rig: PasteRig
  let store: ClipStore
  let folder = HostClipExporterTests.FakeExportFolder()
  var sent: [[P.HelperMessage]] { recorder.sent }
  var finished: [PasteResult] { recorder.finished }
  var closes: Int { recorder.closes }
  let recorder = Recorder()
  let handler: ShelfActionHandler

  final class Recorder {
    var sent: [[P.HelperMessage]] = []
    var finished: [PasteResult] = []
    var closes = 0
    var tools: [ShelfTool] = []
  }

  init() throws {
    rig = PasteRig(trusted: true)
    store = try StoreFixtures.inMemoryStore()
    handler = ShelfActionHandler(
      store: store, paster: rig.paster,
      exporter: HostClipExporter(store: store, folder: folder),
      send: { [recorder] in recorder.sent.append($0) },
      finishPaste: { [recorder] in recorder.finished.append($0) },
      closeNotch: { [recorder] in recorder.closes += 1 },
      useTool: { [recorder] in recorder.tools.append($0) })
  }

  func insert(_ text: String) throws -> Clip.ID {
    try store.insert(StoreFixtures.text(text)).clip.id
  }

  @Test func pasteWritesTheClipAndFinishesThePaste() throws {
    let id = try insert("hello")
    handler.handle(.paste(id))
    #expect(rig.log.writes == [PasteRecentTests.written("hello")])
    #expect(finished == [.pasted])
    #expect(sent.isEmpty)
  }

  @Test func copyWritesTheClipWithoutPasting() throws {
    let id = try insert("hello")
    handler.handle(.copy(id))
    #expect(rig.log.writes == [PasteRecentTests.written("hello")])
    #expect(finished == [.copied])
  }

  /// Audit finding 2: the variant picked in the menu reaches the paster;
  /// only plain text is written, so no rich type pastes the old case back.
  @Test(arguments: [
    (PasteVariant.plainText, "hello World"), (.uppercase, "HELLO WORLD"),
    (.lowercase, "hello world"), (.capitalised, "Hello World"),
  ])
  func aPasteVariantWritesThatTextAndPastes(variant: PasteVariant, written: String) throws {
    let id = try store.insert(
      NewClip(
        items: [
          [
            .init(type: PasteboardType("public.rtf"), data: Data("{\\rtf1 x}".utf8)),
            .init(type: PasteboardType("public.utf8-plain-text"), data: Data("hello World".utf8)),
          ]
        ], kind: .text, text: "hello World", sourceApp: nil)
    ).clip.id
    handler.handle(.paste(id, as: variant))
    #expect(rig.log.writes == [PasteRecentTests.written(written)])
    #expect(finished == [.pasted])
  }

  @Test func aClipThatIsGoneIsAReadFailureAndNothingIsWritten() {
    handler.handle(.paste(404))
    #expect(rig.log.entries.isEmpty)
    #expect(finished == [.readFailed])
  }

  @Test func aHostActionSendsTheClipAndClosesTheNotch() throws {
    let id = try insert("hello")
    handler.handle(.host(actionID: "send-to-chat", clipID: id))
    #expect(
      sent == [
        [
          .eventAction(
            P.ActionEventMessage(
              actionId: "send-to-chat",
              clip: P.Clip(
                id: String(id), kind: .text, text: "hello", paths: [],
                sourceApp: "com.example.editor", tags: [])))
        ]
      ])
    #expect(closes == 1)
    #expect(rig.log.entries.isEmpty)
  }

  /// The host hears that the pick failed, in words that hold no content,
  /// and the notch stays open so the user can try again.
  @Test func aHostActionOnAClipThatIsGoneSendsAnErrorWithoutContent() {
    handler.handle(.host(actionID: "send-to-chat", clipID: 404))
    #expect(
      sent == [
        [
          .eventError(
            P.ErrorEventMessage(
              code: .internal, message: "host action: could not read the clip from the store"))
        ]
      ])
    #expect(closes == 0)
  }

  /// S15: text capture and the colour picker go to the shelf tools, and
  /// nothing else happens here (the tools close the shelf themselves).
  @Test(arguments: [ShelfTool.textCapture, .colorPicker])
  func textCaptureAndTheColourPickerGoToTheTools(tool: ShelfTool) {
    handler.handle(.tool(tool))
    #expect(recorder.tools == [tool])
    #expect(sent.isEmpty)
    #expect(finished.isEmpty)
    #expect(closes == 0)
    #expect(rig.log.entries.isEmpty)
  }

  /// Expand stays in the shelf (S12) and quick note arrives as `.host`.
  @Test(arguments: [ShelfTool.expand, .quickNote])
  func otherToolsDoNothingHere(tool: ShelfTool) {
    handler.handle(.tool(tool))
    #expect(recorder.tools.isEmpty)
    #expect(sent.isEmpty)
    #expect(finished.isEmpty)
    #expect(closes == 0)
    #expect(rig.log.entries.isEmpty)
  }
}

/// S16 review 1, item 4: without an exports folder (it could not be made),
/// paste and copy keep working; only sending to the host degrades.
@MainActor @Suite struct ShelfActionHandlerWithoutExportsTests {
  typealias P = ToteProtocol

  let rig = PasteRig(trusted: true)
  let store: ClipStore
  let recorder = ShelfActionHandlerTests.Recorder()
  let handler: ShelfActionHandler

  init() throws {
    store = try StoreFixtures.inMemoryStore()
    handler = ShelfActionHandler(
      store: store, paster: rig.paster, exporter: nil,
      send: { [recorder] in recorder.sent.append($0) },
      finishPaste: { [recorder] in recorder.finished.append($0) },
      closeNotch: { [recorder] in recorder.closes += 1 })
  }

  @Test func pasteAndCopyStillWork() throws {
    let id = try store.insert(StoreFixtures.text("hello")).clip.id
    handler.handle(.paste(id))
    handler.handle(.copy(id))
    #expect(recorder.finished == [.pasted, .copied])
    #expect(rig.log.writes.count == 2)
  }

  @Test func aHostActionSendsAnErrorAndKeepsTheShelfOpen() throws {
    let id = try store.insert(StoreFixtures.text("hello")).clip.id
    handler.handle(.host(actionID: "send-to-chat", clipID: id))
    #expect(
      recorder.sent == [
        [
          .eventError(
            P.ErrorEventMessage(
              code: .internal, message: "host action: the exports folder could not be made"))
        ]
      ])
    #expect(recorder.closes == 0)
  }
}

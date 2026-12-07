import Foundation

/// What the live helper does with each `ShelfAction`. The shelf only asks;
/// this decides who answers: S8's paster for paste and copy, the host for a
/// host action (S16). The helper passes closures for the parts that touch
/// stdout and the notch window, so every route is tested here.
@MainActor public final class ShelfActionHandler {
  private let store: ClipStore
  private let paster: Paster
  private let exporter: HostClipExporter?
  private let send: ([ToteProtocol.HelperMessage]) -> Void
  private let finishPaste: (PasteResult) -> Void
  private let closeNotch: () -> Void
  private let useTool: (ShelfTool) -> Void

  /// - `send` writes messages to the host.
  /// - `finishPaste` is the helper's end of every paste or copy (close the
  ///   notch after a paste, report a failure, refresh status).
  /// - `closeNotch` closes the open shelf.
  /// - `useTool` runs text capture or the colour picker (S15's
  ///   `ShelfTools`, which closes and reopens the shelf itself).
  /// - `exporter` is `nil` when the exports folder could not be made: paste
  ///   and copy still work, a host action reports an error.
  public init(
    store: ClipStore, paster: Paster, exporter: HostClipExporter?,
    send: @escaping ([ToteProtocol.HelperMessage]) -> Void,
    finishPaste: @escaping (PasteResult) -> Void,
    closeNotch: @escaping () -> Void,
    useTool: @escaping (ShelfTool) -> Void = { _ in }
  ) {
    self.store = store
    self.paster = paster
    self.exporter = exporter
    self.send = send
    self.finishPaste = finishPaste
    self.closeNotch = closeNotch
    self.useTool = useTool
  }

  public func handle(_ action: ShelfAction) {
    switch action {
    case .paste(let id, let variant):
      paste(.paste, id, as: variant)
    case .copy(let id):
      paste(.copy, id, as: .original)
    case .host(let actionID, let clipID):
      guard let exporter else {
        send([
          .eventError(
            ToteProtocol.ErrorEventMessage(
              code: .internal, message: "host action: the exports folder could not be made"))
        ])
        return
      }
      do {
        send([try exporter.event(actionID: actionID, clipID: clipID)])
        // The host takes over (a chat, a note); the open shelf would cover
        // it, as it would cover the app a paste goes to.
        closeNotch()
      } catch {
        // Names the step, never the clip (AGENTS.md rule 7). The shelf
        // stays open so the user can try again.
        send([
          .eventError(
            ToteProtocol.ErrorEventMessage(
              code: .internal, message: "host action: could not read the clip from the store"))
        ])
      }
    case .tool(let tool):
      switch tool {
      case .textCapture, .colorPicker:
        useTool(tool)
      case .expand, .quickNote:
        // Expand and "+" stay inside the shelf (S12); quick note arrives
        // as `.host`.
        break
      }
    }
  }

  private func paste(_ request: PasteRequest, _ id: Clip.ID, as variant: PasteVariant) {
    let content: ClipContent
    do {
      content = try store.content(of: id)
    } catch {
      return finishPaste(.readFailed)
    }
    finishPaste(paster.perform(request, content: content, variant: variant))
  }
}

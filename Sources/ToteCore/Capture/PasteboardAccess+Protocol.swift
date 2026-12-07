import Foundation

// The bridge from capture's pasteboard access to the wire types, so the
// helper only routes: `status.pasteboardAccess` comes from
// `ClipboardWatcher.accessStatus()`, and `pasteboard.requestAccess` is
// answered by `ClipboardWatcher.answer(_:)`.

extension ToteProtocol.PasteboardAccess {
  public init(_ status: PasteboardAccessStatus) {
    let state: ToteProtocol.PasteboardAccessState =
      switch status.access {
      case .allowed: .allowed
      case .needsAccess: .needsAccess
      case .denied: .denied
      }
    self.init(state: state, copiesNotSaved: status.copiesNotSaved)
  }
}

extension ToteProtocol.PasteboardRequestResult {
  public init(_ result: PasteboardAccessRequestResult) {
    switch result {
    case .asked: self = .asked
    case .alreadyListed: self = .alreadyListed
    case .nothingToRead: self = .nothingToRead
    }
  }
}

extension ClipboardWatcher {
  /// Answers the host's `pasteboard.requestAccess`: runs `requestAccess()`
  /// and replies with what it did and the access state after it, read again
  /// so the host sees the state the user's answer to the alert left.
  ///
  /// Can block the main thread for up to about 60 s while the macOS alert
  /// is open; see `requestAccess()`.
  public func answer(
    _ request: ToteProtocol.PasteboardRequestAccessMessage
  ) -> ToteProtocol.HelperMessage {
    let result = requestAccess()
    return .pasteboardAccess(
      ToteProtocol.PasteboardAccessMessage(
        replyTo: request.id, result: ToteProtocol.PasteboardRequestResult(result),
        pasteboardAccess: ToteProtocol.PasteboardAccess(accessStatus())))
  }
}

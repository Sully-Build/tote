import Foundation

extension ToteProtocol.Settings {
  /// The settings a helper uses until the host sends its own. The host owns
  /// the settings and sends them complete after every start, so these only
  /// matter for a host that has none saved yet. DESIGN.md: 30 days
  /// (decision 16), on by default (decision 15), click pastes, every screen
  /// on its default (notch if it has one, else the pill), the default
  /// shortcuts (decision 13). No size limit until the host sets one.
  /// Screenshot history on (questions.md Q10, R11): the screenshot folder
  /// is often the Desktop, so the helper reads it at the first settings and
  /// the macOS prompt shows at start; status `screenshotAccess` tells the
  /// host the answer.
  public static let defaults = Self(
    paused: false, retention: .days30, maxItemSizeMB: nil, ignoredApps: [], skippedTypes: [],
    clickAction: .paste, screens: [], shortcuts: .defaults, screenshotHistory: true)
}

/// The helper's side of the stdio protocol: host lines in, helper messages
/// out. Holds the settings in force and the last status sent.
///
/// It does no I/O, so every answer the host can get is tested without a
/// process or a pipe. `ToteHelper/main.swift` feeds it lines from stdin
/// and writes what it returns to stdout with `HelperOutput`.
///
/// Settings live in memory only: the host owns them and sends them after
/// every start (DESIGN.md section 5), so the helper needs no copy on disk.
public final class HelperSession {
  /// The longest host line the helper reads. The biggest host message is
  /// `settings.set`, a few KB even with long ignore lists; 1 MiB leaves room
  /// and still stops a runaway line from eating memory.
  public static let maxLineBytes = 1 << 20

  public private(set) var settings: ToteProtocol.Settings
  /// The host actions in force (S16). Empty until the host sends its own;
  /// like the settings, the client sends them after every start.
  public private(set) var actions: [ToteProtocol.HostAction] = []
  /// Called after `actions.set` changes the actions, before the answer is
  /// returned. Not called when the new list equals the old one.
  public var onActionsChange: (([ToteProtocol.HostAction]) -> Void)?
  /// Called after `settings.set` changes the settings, before the answer is
  /// returned. Not called when the new settings equal the old ones.
  public var onSettingsChange: ((ToteProtocol.Settings) -> Void)?
  /// Called after every accepted `settings.set`, also when the settings equal
  /// the ones in force. Capture waits for the host's first settings (it may
  /// have saved `paused: true`), and a host whose settings equal the defaults
  /// would never fire `onSettingsChange`.
  public var onSettingsReceived: ((ToteProtocol.Settings) -> Void)?
  /// Answers `pasteboard.requestAccess` (S17). The helper sets it to
  /// `ClipboardWatcher.answer(_:)` once capture runs. While it is `nil`
  /// (`--headless`, or before capture is connected) the request fails at
  /// once with an `internal` error, so the host does not wait out its
  /// timeout. The answer can take up to about 60 s while the macOS alert is
  /// open; the helper's main thread waits with it.
  public var onPasteboardRequestAccess:
    ((ToteProtocol.PasteboardRequestAccessMessage) -> ToteProtocol.HelperMessage)?

  /// Runs `history.clear` (audit finding 1). The delete runs on the
  /// pipeline's worker, so the handler sends the answer itself
  /// (`history.cleared` or `event.error` with the request's id) when it is
  /// done. While it is `nil` (`--headless`, or no store) the request fails at
  /// once with an `internal` error.
  public var onClearHistory: ((ToteProtocol.HistoryClearMessage) -> Void)?

  /// Adds the host's default categories to the history (R5) and returns
  /// the answer. Called only with a list `DefaultCategoryCheck` accepts.
  /// While it is `nil` (`--headless`, or no store) the request fails at
  /// once with an `internal` error.
  public var onDefaultCategories:
    ((ToteProtocol.DefaultCategoriesSetMessage) -> ToteProtocol.HelperMessage)?

  private let currentStatus: () -> ToteProtocol.Status
  private var lastStatus: ToteProtocol.Status?

  /// `status` reads the live status (clip count, permissions) each time it
  /// is called.
  public init(
    settings: ToteProtocol.Settings = .defaults, status: @escaping () -> ToteProtocol.Status
  ) {
    self.settings = settings
    self.currentStatus = status
  }

  /// The first messages after start: `hello`, then the status.
  public func start() -> [ToteProtocol.HelperMessage] {
    let status = currentStatus()
    lastStatus = status
    return [
      .hello(
        ToteProtocol.HelloMessage(protocolVersion: ToteProtocol.version, toteVersion: Tote.version)),
      .status(ToteProtocol.StatusMessage(status: status)),
    ]
  }

  /// A `status` message if the status changed since the last one sent.
  public func refreshStatus() -> [ToteProtocol.HelperMessage] {
    let status = currentStatus()
    guard status != lastStatus else { return [] }
    lastStatus = status
    return [.status(ToteProtocol.StatusMessage(status: status))]
  }

  public func receive(_ item: LineBuffer.Item) -> [ToteProtocol.HelperMessage] {
    switch item {
    case .tooLong:
      return [error(.badMessage, "$: line longer than \(Self.maxLineBytes) bytes")]
    case .line(let data):
      let message: ToteProtocol.HostMessage
      do {
        message = try JSONDecoder().decode(ToteProtocol.HostMessage.self, from: data)
      } catch {
        return [refusal(of: data, error)]
      }
      return handle(message).map { [$0] } ?? []
    }
  }

  /// The answer to send now, or `nil` when the handler answers later.
  private func handle(_ message: ToteProtocol.HostMessage) -> ToteProtocol.HelperMessage? {
    switch message {
    case .settingsGet(let request):
      return .settings(ToteProtocol.SettingsMessage(replyTo: request.id, settings: settings))
    case .settingsSet(let request):
      // Refused whole, settings unchanged: the helper must never run with a
      // rule the host did not mean (S4: a size of 0 skips every copy; S8: a
      // shortcut with no modifier takes a key the user types).
      if let refusal = SettingsCheck.refusal(of: request.settings, replyTo: request.id) {
        return .eventError(refusal)
      }
      if request.settings != settings {
        settings = request.settings
        onSettingsChange?(settings)
      }
      onSettingsReceived?(settings)
      return .settings(ToteProtocol.SettingsMessage(replyTo: request.id, settings: settings))
    case .pasteboardRequestAccess(let request):
      guard let onPasteboardRequestAccess else {
        return error(.internal, "clipboard capture is not running", replyTo: request.id)
      }
      return onPasteboardRequestAccess(request)
    case .actionsSet(let request):
      // Refused whole, the old list stays: the same rule as settings.
      if let problem = HostActionCheck.problem(in: request.actions) {
        return error(.badMessage, problem, replyTo: request.id)
      }
      if request.actions != actions {
        actions = request.actions
        onActionsChange?(actions)
      }
      return .actions(ToteProtocol.ActionsMessage(replyTo: request.id, actions: actions))
    case .historyClear(let request):
      guard let onClearHistory else {
        return error(.internal, "no clip history is open", replyTo: request.id)
      }
      onClearHistory(request)
      return nil
    case .defaultCategoriesSet(let request):
      // Refused whole, nothing added or recorded: the same rule as actions.
      if let problem = DefaultCategoryCheck.problem(in: request.categories) {
        return error(.badMessage, problem, replyTo: request.id)
      }
      guard let onDefaultCategories else {
        return error(.internal, "no clip history is open", replyTo: request.id)
      }
      return onDefaultCategories(request)
    }
  }

  /// The answer to a line that does not decode. The request id is read on
  /// its own so the host can fail the right request; a `settings.set` that
  /// fails inside `settings` is `badSettings`, anything else `badMessage`.
  /// The text is `ProtocolErrorText`, never the line (AGENTS.md rule 7).
  private func refusal(of data: Data, _ decodeError: any Error) -> ToteProtocol.HelperMessage {
    let text = ProtocolErrorText.describe(decodeError)
    let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    let id = object?["id"] as? String
    let isSet = object?["type"] as? String == ToteProtocol.SettingsSetMessage.messageType
    let inSettings = text.hasPrefix("$.settings.") || text.hasPrefix("$.settings:")
    return error(isSet && inSettings ? .badSettings : .badMessage, text, replyTo: id)
  }

  private func error(
    _ code: ToteProtocol.ErrorCode, _ message: String, replyTo: String? = nil
  ) -> ToteProtocol.HelperMessage {
    .eventError(ToteProtocol.ErrorEventMessage(code: code, message: message, replyTo: replyTo))
  }
}

/// Encodes helper messages as protocol lines for stdout.
public enum HelperOutput {
  /// One line of JSON ending in "\n". JSONEncoder escapes newlines inside
  /// strings, so a message never spans two lines. A message the encoder
  /// refuses (clip text over the limit) becomes an `internal` error that
  /// names only the message type: the host hears about the bug, and the
  /// text is neither sent nor logged.
  public static func line(for message: ToteProtocol.HelperMessage) -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let data: Data
    do {
      data = try encoder.encode(message)
    } catch {
      let fallback = ToteProtocol.HelperMessage.eventError(
        ToteProtocol.ErrorEventMessage(
          code: .internal, message: "could not encode a message of type \(type(message))"))
      // An error message holds no clip, so this cannot fail.
      data = (try? encoder.encode(fallback)) ?? Data()
    }
    return data + Data([0x0A])
  }

  static func type(_ message: ToteProtocol.HelperMessage) -> String {
    switch message {
    case .hello: ToteProtocol.HelloMessage.messageType
    case .status: ToteProtocol.StatusMessage.messageType
    case .settings: ToteProtocol.SettingsMessage.messageType
    case .eventAction: ToteProtocol.ActionEventMessage.messageType
    case .eventError: ToteProtocol.ErrorEventMessage.messageType
    case .pasteboardAccess: ToteProtocol.PasteboardAccessMessage.messageType
    case .actions: ToteProtocol.ActionsMessage.messageType
    case .historyCleared: ToteProtocol.HistoryClearedMessage.messageType
    case .defaultCategories: ToteProtocol.DefaultCategoriesMessage.messageType
    }
  }

}

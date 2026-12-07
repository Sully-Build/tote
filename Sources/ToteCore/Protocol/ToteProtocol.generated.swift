// Generated from protocol/tote.schema.json by protocol/codegen. Do not edit:
// change the schema and run `npm run protocol:generate`.
//
// Tote stdio protocol. Every message between the host (the npm client) and the
// Tote helper. Each message is one line of UTF-8 JSON: the host writes
// HostMessage lines to the helper's stdin, the helper writes HelperMessage
// lines to its stdout. Large data (images, files) never crosses stdio;
// messages carry ids, short text and file paths. Swift and TypeScript types
// are generated from this file by protocol/codegen; it uses only the JSON
// Schema subset that generator accepts. Both sides refuse a message type, an
// enum value or a required field they do not know, so adding any of them bumps
// x-protocol-version. An optional field that an older peer can ignore does
// not.

/// The stdio protocol: its version and every message type, as generated
/// from the schema.
public enum ToteProtocol {
  /// The protocol version (`x-protocol-version` in the schema). The helper
  /// sends it in `hello`; the host stops a helper whose version differs. Adding
  /// a message type, an enum value or a required field is a breaking change and
  /// bumps it, because both decoders refuse what they do not know.
  public static let version = 1
}

extension ToteProtocol {
  /// A message the host sends to the helper.
  public enum HostMessage: Codable, Equatable, Sendable {
    case settingsGet(SettingsGetMessage)
    case settingsSet(SettingsSetMessage)
    case pasteboardRequestAccess(PasteboardRequestAccessMessage)
    case actionsSet(ActionsSetMessage)
    case historyClear(HistoryClearMessage)
    case defaultCategoriesSet(DefaultCategoriesSetMessage)

    private enum CodingKeys: String, CodingKey {
      case type
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      switch try container.decode(String.self, forKey: .type) {
      case SettingsGetMessage.messageType:
        self = .settingsGet(try SettingsGetMessage(from: decoder))
      case SettingsSetMessage.messageType:
        self = .settingsSet(try SettingsSetMessage(from: decoder))
      case PasteboardRequestAccessMessage.messageType:
        self = .pasteboardRequestAccess(try PasteboardRequestAccessMessage(from: decoder))
      case ActionsSetMessage.messageType:
        self = .actionsSet(try ActionsSetMessage(from: decoder))
      case HistoryClearMessage.messageType:
        self = .historyClear(try HistoryClearMessage(from: decoder))
      case DefaultCategoriesSetMessage.messageType:
        self = .defaultCategoriesSet(try DefaultCategoriesSetMessage(from: decoder))
      default:
        throw DecodingError.dataCorruptedError(
          forKey: .type, in: container, debugDescription: "unknown HostMessage type")
      }
    }

    public func encode(to encoder: any Encoder) throws {
      switch self {
      case .settingsGet(let message):
        try message.encode(to: encoder)
      case .settingsSet(let message):
        try message.encode(to: encoder)
      case .pasteboardRequestAccess(let message):
        try message.encode(to: encoder)
      case .actionsSet(let message):
        try message.encode(to: encoder)
      case .historyClear(let message):
        try message.encode(to: encoder)
      case .defaultCategoriesSet(let message):
        try message.encode(to: encoder)
      }
    }
  }

  /// A message the helper sends to the host.
  public enum HelperMessage: Codable, Equatable, Sendable {
    case hello(HelloMessage)
    case status(StatusMessage)
    case settings(SettingsMessage)
    case eventAction(ActionEventMessage)
    case eventError(ErrorEventMessage)
    case pasteboardAccess(PasteboardAccessMessage)
    case actions(ActionsMessage)
    case historyCleared(HistoryClearedMessage)
    case defaultCategories(DefaultCategoriesMessage)

    private enum CodingKeys: String, CodingKey {
      case type
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      switch try container.decode(String.self, forKey: .type) {
      case HelloMessage.messageType:
        self = .hello(try HelloMessage(from: decoder))
      case StatusMessage.messageType:
        self = .status(try StatusMessage(from: decoder))
      case SettingsMessage.messageType:
        self = .settings(try SettingsMessage(from: decoder))
      case ActionEventMessage.messageType:
        self = .eventAction(try ActionEventMessage(from: decoder))
      case ErrorEventMessage.messageType:
        self = .eventError(try ErrorEventMessage(from: decoder))
      case PasteboardAccessMessage.messageType:
        self = .pasteboardAccess(try PasteboardAccessMessage(from: decoder))
      case ActionsMessage.messageType:
        self = .actions(try ActionsMessage(from: decoder))
      case HistoryClearedMessage.messageType:
        self = .historyCleared(try HistoryClearedMessage(from: decoder))
      case DefaultCategoriesMessage.messageType:
        self = .defaultCategories(try DefaultCategoriesMessage(from: decoder))
      default:
        throw DecodingError.dataCorruptedError(
          forKey: .type, in: container, debugDescription: "unknown HelperMessage type")
      }
    }

    public func encode(to encoder: any Encoder) throws {
      switch self {
      case .hello(let message):
        try message.encode(to: encoder)
      case .status(let message):
        try message.encode(to: encoder)
      case .settings(let message):
        try message.encode(to: encoder)
      case .eventAction(let message):
        try message.encode(to: encoder)
      case .eventError(let message):
        try message.encode(to: encoder)
      case .pasteboardAccess(let message):
        try message.encode(to: encoder)
      case .actions(let message):
        try message.encode(to: encoder)
      case .historyCleared(let message):
        try message.encode(to: encoder)
      case .defaultCategories(let message):
        try message.encode(to: encoder)
      }
    }
  }

  /// The first line the helper writes after it starts. The host compares
  /// protocolVersion with its own and stops a helper it cannot talk to.
  public struct HelloMessage: Codable, Equatable, Sendable {
    /// The value of this message's `type` key on the wire.
    public static let messageType = "hello"

    /// The protocol version the helper speaks (x-protocol-version of this
    /// schema).
    public var protocolVersion: Int

    /// The helper's release version, for logs.
    public var toteVersion: String

    /// Creates a `HelloMessage` from its fields.
    public init(protocolVersion: Int, toteVersion: String) {
      self.protocolVersion = protocolVersion
      self.toteVersion = toteVersion
    }

    private enum CodingKeys: String, CodingKey {
      case type
      case protocolVersion
      case toteVersion
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      let type = try container.decode(String.self, forKey: .type)
      guard type == Self.messageType else {
        throw DecodingError.dataCorruptedError(
          forKey: .type, in: container, debugDescription: "expected type hello")
      }
      self.protocolVersion = try container.decode(Int.self, forKey: .protocolVersion)
      self.toteVersion = try container.decode(String.self, forKey: .toteVersion)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(Self.messageType, forKey: .type)
      try container.encode(protocolVersion, forKey: .protocolVersion)
      try container.encode(toteVersion, forKey: .toteVersion)
    }
  }

  /// The helper's current status. Sent after hello and again each time the status
  /// changes, so the host always holds the latest one.
  public struct StatusMessage: Codable, Equatable, Sendable {
    /// The value of this message's `type` key on the wire.
    public static let messageType = "status"

    /// The current status.
    public var status: Status

    /// Creates a `StatusMessage` from its fields.
    public init(status: Status) {
      self.status = status
    }

    private enum CodingKeys: String, CodingKey {
      case type
      case status
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      let type = try container.decode(String.self, forKey: .type)
      guard type == Self.messageType else {
        throw DecodingError.dataCorruptedError(
          forKey: .type, in: container, debugDescription: "expected type status")
      }
      self.status = try container.decode(Status.self, forKey: .status)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(Self.messageType, forKey: .type)
      try container.encode(status, forKey: .status)
    }
  }

  /// The host's default categories (R5): categories that fit the host, offered to
  /// the user. The client sends the host's list after every start, after the
  /// actions and before the settings. The helper keeps a record of the default
  /// ids it has seen, in the history. A default it has not seen is added as a
  /// normal category after the user's own, in list order, and its id is recorded;
  /// one whose name (case does not count) a category already has is recorded and
  /// not added again. A default it has seen is never added again, even if the
  /// user renamed or deleted it, or the host changed its name or colour. A
  /// default the host no longer sends stays, with its clips. Once added, the user
  /// can rename, recolour and delete it like any category. The helper answers
  /// with a defaultCategories message whose replyTo is this id; with event.error
  /// code badMessage and that replyTo for a bad list (nothing is added or
  /// recorded); or with event.error code internal and that replyTo when no
  /// history is open or the write failed.
  public struct DefaultCategoriesSetMessage: Codable, Equatable, Sendable {
    /// The value of this message's `type` key on the wire.
    public static let messageType = "defaultCategories.set"

    /// Request id chosen by the host, unique while the request is open.
    public var id: String

    /// Every default the host has now, in the order new ones are added. Empty:
    /// none. At most 12. Ids must be unique and not empty, and names must have
    /// text and differ from each other, case aside (limits in DefaultCategory).
    public var categories: [DefaultCategory]

    /// Creates a `DefaultCategoriesSetMessage` from its fields.
    public init(id: String, categories: [DefaultCategory]) {
      self.id = id
      self.categories = categories
    }

    private enum CodingKeys: String, CodingKey {
      case type
      case id
      case categories
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      let type = try container.decode(String.self, forKey: .type)
      guard type == Self.messageType else {
        throw DecodingError.dataCorruptedError(
          forKey: .type, in: container, debugDescription: "expected type defaultCategories.set")
      }
      self.id = try container.decode(String.self, forKey: .id)
      self.categories = try container.decode([DefaultCategory].self, forKey: .categories)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(Self.messageType, forKey: .type)
      try container.encode(id, forKey: .id)
      try container.encode(categories, forKey: .categories)
    }
  }

  /// The answer to defaultCategories.set.
  public struct DefaultCategoriesMessage: Codable, Equatable, Sendable {
    /// The value of this message's `type` key on the wire.
    public static let messageType = "defaultCategories"

    /// The id of the request this answers.
    public var replyTo: String

    /// The ids of the defaults added as categories by this request, in list
    /// order. Empty when every default was seen before (the usual answer after
    /// the first start).
    public var added: [String]

    /// Creates a `DefaultCategoriesMessage` from its fields.
    public init(replyTo: String, added: [String]) {
      self.replyTo = replyTo
      self.added = added
    }

    private enum CodingKeys: String, CodingKey {
      case type
      case replyTo
      case added
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      let type = try container.decode(String.self, forKey: .type)
      guard type == Self.messageType else {
        throw DecodingError.dataCorruptedError(
          forKey: .type, in: container, debugDescription: "expected type defaultCategories")
      }
      self.replyTo = try container.decode(String.self, forKey: .replyTo)
      self.added = try container.decode([String].self, forKey: .added)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(Self.messageType, forKey: .type)
      try container.encode(replyTo, forKey: .replyTo)
      try container.encode(added, forKey: .added)
    }
  }

  /// A category the host offers as a default (R5), for example Prompts for a host
  /// that works with AI chats. Clips go in only when the user puts them there.
  public struct DefaultCategory: Codable, Equatable, Sendable {
    /// Stable id chosen by the host; keep it the same in every release, or the
    /// default is added again. Not empty, at most 100 characters, unique in the
    /// list.
    public var id: String

    /// The chip's text. Runs of white space become one space and the ends are
    /// trimmed, as for a name the user types; the result must have text and at
    /// most 32 characters.
    public var name: String

    /// The dot on the chip.
    public var color: CategoryColor

    /// Creates a `DefaultCategory` from its fields.
    public init(id: String, name: String, color: CategoryColor) {
      self.id = id
      self.name = name
      self.color = color
    }

    private enum CodingKeys: String, CodingKey {
      case id
      case name
      case color
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      self.id = try container.decode(String.self, forKey: .id)
      self.name = try container.decode(String.self, forKey: .name)
      self.color = try container.decode(CategoryColor.self, forKey: .color)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(id, forKey: .id)
      try container.encode(name, forKey: .name)
      try container.encode(color, forKey: .color)
    }
  }

  /// The colours a category can have: the same fixed set the user picks from in
  /// the category editor.
  public enum CategoryColor: String, CaseIterable, Codable, Equatable, Sendable {
    case red
    case orange
    case yellow
    case green
    case teal
    case blue
    case purple
    case pink
  }

  /// Asks the helper for its current settings. The helper answers with a settings
  /// message whose replyTo is this id, or an event.error with that replyTo.
  public struct SettingsGetMessage: Codable, Equatable, Sendable {
    /// The value of this message's `type` key on the wire.
    public static let messageType = "settings.get"

    /// Request id chosen by the host, unique while the request is open.
    public var id: String

    /// Creates a `SettingsGetMessage` from its fields.
    public init(id: String) {
      self.id = id
    }

    private enum CodingKeys: String, CodingKey {
      case type
      case id
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      let type = try container.decode(String.self, forKey: .type)
      guard type == Self.messageType else {
        throw DecodingError.dataCorruptedError(
          forKey: .type, in: container, debugDescription: "expected type settings.get")
      }
      self.id = try container.decode(String.self, forKey: .id)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(Self.messageType, forKey: .type)
      try container.encode(id, forKey: .id)
    }
  }

  /// Replaces all of the helper's settings. The helper answers with a settings
  /// message (the settings now in force) whose replyTo is this id, or an
  /// event.error with code badSettings and that replyTo.
  public struct SettingsSetMessage: Codable, Equatable, Sendable {
    /// The value of this message's `type` key on the wire.
    public static let messageType = "settings.set"

    /// Request id chosen by the host, unique while the request is open.
    public var id: String

    /// The new settings, complete.
    public var settings: Settings

    /// Creates a `SettingsSetMessage` from its fields.
    public init(id: String, settings: Settings) {
      self.id = id
      self.settings = settings
    }

    private enum CodingKeys: String, CodingKey {
      case type
      case id
      case settings
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      let type = try container.decode(String.self, forKey: .type)
      guard type == Self.messageType else {
        throw DecodingError.dataCorruptedError(
          forKey: .type, in: container, debugDescription: "expected type settings.set")
      }
      self.id = try container.decode(String.self, forKey: .id)
      self.settings = try container.decode(Settings.self, forKey: .settings)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(Self.messageType, forKey: .type)
      try container.encode(id, forKey: .id)
      try container.encode(settings, forKey: .settings)
    }
  }

  /// The settings now in force, in answer to settings.get or settings.set.
  public struct SettingsMessage: Codable, Equatable, Sendable {
    /// The value of this message's `type` key on the wire.
    public static let messageType = "settings"

    /// The id of the request this answers.
    public var replyTo: String

    /// The settings now in force.
    public var settings: Settings

    /// Creates a `SettingsMessage` from its fields.
    public init(replyTo: String, settings: Settings) {
      self.replyTo = replyTo
      self.settings = settings
    }

    private enum CodingKeys: String, CodingKey {
      case type
      case replyTo
      case settings
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      let type = try container.decode(String.self, forKey: .type)
      guard type == Self.messageType else {
        throw DecodingError.dataCorruptedError(
          forKey: .type, in: container, debugDescription: "expected type settings")
      }
      self.replyTo = try container.decode(String.self, forKey: .replyTo)
      self.settings = try container.decode(Settings.self, forKey: .settings)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(Self.messageType, forKey: .type)
      try container.encode(replyTo, forKey: .replyTo)
      try container.encode(settings, forKey: .settings)
    }
  }

  /// Replaces the host actions the notch offers on clips (DESIGN.md section 5).
  /// The client sends the host's actions after every start, before its settings,
  /// so a restarted helper has them again. The helper answers with an actions
  /// message whose replyTo is this id, or an event.error with code badMessage and
  /// that replyTo (then the actions it had stay).
  public struct ActionsSetMessage: Codable, Equatable, Sendable {
    /// The value of this message's `type` key on the wire.
    public static let messageType = "actions.set"

    /// Request id chosen by the host, unique while the request is open.
    public var id: String

    /// Every host action, in the order the notch lists them. Empty: none. At most
    /// 12. Ids must be unique and not empty, every label must have text, and a
    /// symbol is at most 100 characters (limits in HostAction).
    public var actions: [HostAction]

    /// Creates a `ActionsSetMessage` from its fields.
    public init(id: String, actions: [HostAction]) {
      self.id = id
      self.actions = actions
    }

    private enum CodingKeys: String, CodingKey {
      case type
      case id
      case actions
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      let type = try container.decode(String.self, forKey: .type)
      guard type == Self.messageType else {
        throw DecodingError.dataCorruptedError(
          forKey: .type, in: container, debugDescription: "expected type actions.set")
      }
      self.id = try container.decode(String.self, forKey: .id)
      self.actions = try container.decode([HostAction].self, forKey: .actions)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(Self.messageType, forKey: .type)
      try container.encode(id, forKey: .id)
      try container.encode(actions, forKey: .actions)
    }
  }

  /// The host actions now in force, in answer to actions.set.
  public struct ActionsMessage: Codable, Equatable, Sendable {
    /// The value of this message's `type` key on the wire.
    public static let messageType = "actions"

    /// The id of the request this answers.
    public var replyTo: String

    /// The host actions now in force.
    public var actions: [HostAction]

    /// Creates a `ActionsMessage` from its fields.
    public init(replyTo: String, actions: [HostAction]) {
      self.replyTo = replyTo
      self.actions = actions
    }

    private enum CodingKeys: String, CodingKey {
      case type
      case replyTo
      case actions
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      let type = try container.decode(String.self, forKey: .type)
      guard type == Self.messageType else {
        throw DecodingError.dataCorruptedError(
          forKey: .type, in: container, debugDescription: "expected type actions")
      }
      self.replyTo = try container.decode(String.self, forKey: .replyTo)
      self.actions = try container.decode([HostAction].self, forKey: .actions)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(Self.messageType, forKey: .type)
      try container.encode(replyTo, forKey: .replyTo)
      try container.encode(actions, forKey: .actions)
    }
  }

  /// The user clicked Clear history in the host's settings (DESIGN.md decision
  /// 24). The helper deletes every clip that is not pinned or favourite, with its
  /// stored data, and empties <dataDir>/exports/ and <dataDir>/damaged/. Pinned
  /// and favourite clips and the categories stay. The helper answers with
  /// history.cleared whose replyTo is this id, or an event.error with code
  /// internal and that replyTo (no history is open, or the delete failed).
  public struct HistoryClearMessage: Codable, Equatable, Sendable {
    /// The value of this message's `type` key on the wire.
    public static let messageType = "history.clear"

    /// Request id chosen by the host, unique while the request is open.
    public var id: String

    /// Creates a `HistoryClearMessage` from its fields.
    public init(id: String) {
      self.id = id
    }

    private enum CodingKeys: String, CodingKey {
      case type
      case id
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      let type = try container.decode(String.self, forKey: .type)
      guard type == Self.messageType else {
        throw DecodingError.dataCorruptedError(
          forKey: .type, in: container, debugDescription: "expected type history.clear")
      }
      self.id = try container.decode(String.self, forKey: .id)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(Self.messageType, forKey: .type)
      try container.encode(id, forKey: .id)
    }
  }

  /// The answer to history.clear: the history is cleared. A status with the new
  /// clipCount follows.
  public struct HistoryClearedMessage: Codable, Equatable, Sendable {
    /// The value of this message's `type` key on the wire.
    public static let messageType = "history.cleared"

    /// The id of the request this answers.
    public var replyTo: String

    /// How many clips were deleted. Pinned and favourite clips are kept and not
    /// counted.
    public var deleted: Int

    /// Creates a `HistoryClearedMessage` from its fields.
    public init(replyTo: String, deleted: Int) {
      self.replyTo = replyTo
      self.deleted = deleted
    }

    private enum CodingKeys: String, CodingKey {
      case type
      case replyTo
      case deleted
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      let type = try container.decode(String.self, forKey: .type)
      guard type == Self.messageType else {
        throw DecodingError.dataCorruptedError(
          forKey: .type, in: container, debugDescription: "expected type history.cleared")
      }
      self.replyTo = try container.decode(String.self, forKey: .replyTo)
      self.deleted = try container.decode(Int.self, forKey: .deleted)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(Self.messageType, forKey: .type)
      try container.encode(replyTo, forKey: .replyTo)
      try container.encode(deleted, forKey: .deleted)
    }
  }

  /// A command the host adds to clips in the notch, for example Send to chat.
  /// When the user picks it, the helper sends event.action with the clip. The
  /// action with id quick-note also runs from the quick note button in the
  /// shelf's top row (DESIGN.md decision 17); without one, that button is hidden.
  public struct HostAction: Codable, Equatable, Sendable {
    /// Comes back as actionId in event.action. Not empty, at most 100 characters,
    /// unique among the host's actions.
    public var id: String

    /// The text the notch shows, for example Send to chat. Not empty, at most 40
    /// characters.
    public var label: String

    /// The clip kinds the action shows on; any shows it on every clip. Empty: on
    /// no clip.
    public var types: [HostActionType]

    /// The SF Symbol name drawn on the action's card button, for example
    /// bubble.left. At most 100 characters. The label is the button's tooltip and
    /// accessibility label. Absent, or a name this Mac's SF Symbols do not have:
    /// no card button (the action stays in the card menu).
    public var symbol: String?

    /// Show the action as a button on each card it applies to, before the preview
    /// and favourite buttons, while the card is hovered. Needs symbol. A card
    /// shows at most 2 such buttons: the first actions in this list that have
    /// cardButton true, a symbol this Mac can draw, and the card's kind. A click
    /// does the same as picking the action in the card menu (event.action, then
    /// the notch closes). Absent or false: no button. Every action stays in the
    /// card menu either way.
    public var cardButton: Bool?

    /// Creates a `HostAction` from its fields.
    public init(
      id: String, label: String, types: [HostActionType], symbol: String? = nil,
      cardButton: Bool? = nil
    ) {
      self.id = id
      self.label = label
      self.types = types
      self.symbol = symbol
      self.cardButton = cardButton
    }

    private enum CodingKeys: String, CodingKey {
      case id
      case label
      case types
      case symbol
      case cardButton
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      self.id = try container.decode(String.self, forKey: .id)
      self.label = try container.decode(String.self, forKey: .label)
      self.types = try container.decode([HostActionType].self, forKey: .types)
      self.symbol = try container.decodeIfPresent(String.self, forKey: .symbol)
      self.cardButton = try container.decodeIfPresent(Bool.self, forKey: .cardButton)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(id, forKey: .id)
      try container.encode(label, forKey: .label)
      try container.encode(types, forKey: .types)
      try container.encodeIfPresent(symbol, forKey: .symbol)
      try container.encodeIfPresent(cardButton, forKey: .cardButton)
    }
  }

  /// A clip kind a host action applies to (see ClipKind), or any for every kind.
  public enum HostActionType: String, CaseIterable, Codable, Equatable, Sendable {
    case any
    case text
    case link
    case image
    case file
    case color
    case code
    case json
  }

  /// The user picked a host action (for example Send to chat) on a clip in the
  /// notch. Sent only on that pick (DESIGN.md decision 5). Images and files go by
  /// path, never as bytes.
  public struct ActionEventMessage: Codable, Equatable, Sendable {
    /// The value of this message's `type` key on the wire.
    public static let messageType = "event.action"

    /// The id of the host action the user picked.
    public var actionId: String

    /// The clip the action applies to.
    public var clip: Clip

    /// Creates a `ActionEventMessage` from its fields.
    public init(actionId: String, clip: Clip) {
      self.actionId = actionId
      self.clip = clip
    }

    private enum CodingKeys: String, CodingKey {
      case type
      case actionId
      case clip
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      let type = try container.decode(String.self, forKey: .type)
      guard type == Self.messageType else {
        throw DecodingError.dataCorruptedError(
          forKey: .type, in: container, debugDescription: "expected type event.action")
      }
      self.actionId = try container.decode(String.self, forKey: .actionId)
      self.clip = try container.decode(Clip.self, forKey: .clip)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(Self.messageType, forKey: .type)
      try container.encode(actionId, forKey: .actionId)
      try container.encode(clip, forKey: .clip)
    }
  }

  /// Something went wrong in the helper, or a host request failed. The message
  /// never holds clipboard content.
  public struct ErrorEventMessage: Codable, Equatable, Sendable {
    /// The value of this message's `type` key on the wire.
    public static let messageType = "event.error"

    /// What kind of error this is.
    public var code: ErrorCode

    /// A short description for logs. Never holds clipboard content.
    public var message: String

    /// The id of the failed request. Absent when the error is not the answer to a
    /// request.
    public var replyTo: String?

    /// Creates a `ErrorEventMessage` from its fields.
    public init(code: ErrorCode, message: String, replyTo: String? = nil) {
      self.code = code
      self.message = message
      self.replyTo = replyTo
    }

    private enum CodingKeys: String, CodingKey {
      case type
      case code
      case message
      case replyTo
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      let type = try container.decode(String.self, forKey: .type)
      guard type == Self.messageType else {
        throw DecodingError.dataCorruptedError(
          forKey: .type, in: container, debugDescription: "expected type event.error")
      }
      self.code = try container.decode(ErrorCode.self, forKey: .code)
      self.message = try container.decode(String.self, forKey: .message)
      self.replyTo = try container.decodeIfPresent(String.self, forKey: .replyTo)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(Self.messageType, forKey: .type)
      try container.encode(code, forKey: .code)
      try container.encode(message, forKey: .message)
      try container.encodeIfPresent(replyTo, forKey: .replyTo)
    }
  }

  /// The user clicked the host's button to give Tote clipboard access (the
  /// onboarding screen shown when status.pasteboardAccess.state is needsAccess).
  /// Send it only on that click, never on a timer. If Tote is not yet listed in
  /// System Settings > Privacy & Security > Paste from Other Apps, the helper
  /// reads the clipboard once so macOS shows its alert and lists Tote there; the
  /// read is thrown away. The helper answers with pasteboard.access whose replyTo
  /// is this id. The answer can take up to about a minute while the macOS alert
  /// is open.
  public struct PasteboardRequestAccessMessage: Codable, Equatable, Sendable {
    /// The value of this message's `type` key on the wire.
    public static let messageType = "pasteboard.requestAccess"

    /// Request id chosen by the host, unique while the request is open.
    public var id: String

    /// Creates a `PasteboardRequestAccessMessage` from its fields.
    public init(id: String) {
      self.id = id
    }

    private enum CodingKeys: String, CodingKey {
      case type
      case id
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      let type = try container.decode(String.self, forKey: .type)
      guard type == Self.messageType else {
        throw DecodingError.dataCorruptedError(
          forKey: .type, in: container, debugDescription: "expected type pasteboard.requestAccess")
      }
      self.id = try container.decode(String.self, forKey: .id)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(Self.messageType, forKey: .type)
      try container.encode(id, forKey: .id)
    }
  }

  /// The answer to pasteboard.requestAccess: what the helper did, and the access
  /// state after it.
  public struct PasteboardAccessMessage: Codable, Equatable, Sendable {
    /// The value of this message's `type` key on the wire.
    public static let messageType = "pasteboard.access"

    /// The id of the request this answers.
    public var replyTo: String

    /// What the helper did.
    public var result: PasteboardRequestResult

    /// The access state after the request. If it is not allowed, the host sends
    /// the user to System Settings > Privacy & Security > Paste from Other Apps
    /// to pick Always Allow.
    public var pasteboardAccess: PasteboardAccess

    /// Creates a `PasteboardAccessMessage` from its fields.
    public init(
      replyTo: String, result: PasteboardRequestResult, pasteboardAccess: PasteboardAccess
    ) {
      self.replyTo = replyTo
      self.result = result
      self.pasteboardAccess = pasteboardAccess
    }

    private enum CodingKeys: String, CodingKey {
      case type
      case replyTo
      case result
      case pasteboardAccess
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      let type = try container.decode(String.self, forKey: .type)
      guard type == Self.messageType else {
        throw DecodingError.dataCorruptedError(
          forKey: .type, in: container, debugDescription: "expected type pasteboard.access")
      }
      self.replyTo = try container.decode(String.self, forKey: .replyTo)
      self.result = try container.decode(PasteboardRequestResult.self, forKey: .result)
      self.pasteboardAccess = try container.decode(PasteboardAccess.self, forKey: .pasteboardAccess)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(Self.messageType, forKey: .type)
      try container.encode(replyTo, forKey: .replyTo)
      try container.encode(result, forKey: .result)
      try container.encode(pasteboardAccess, forKey: .pasteboardAccess)
    }
  }

  /// What pasteboard.requestAccess did. asked: Tote was not listed in System
  /// Settings, so the helper read the clipboard once (macOS showed its alert and
  /// now lists Tote). alreadyListed: Tote is already listed, nothing was read;
  /// the user changes the choice in System Settings. nothingToRead: the clipboard
  /// is empty or holds only content Tote never reads (for example a password), so
  /// nothing was read; the host asks the user to copy some plain text and try
  /// again.
  public enum PasteboardRequestResult: String, CaseIterable, Codable, Equatable, Sendable {
    case asked
    case alreadyListed
    case nothingToRead
  }

  /// Whether macOS lets Tote read copies in the background (clipboard privacy),
  /// and what not reading has cost. No macOS enforces clipboard privacy yet, so
  /// today the state is always allowed.
  public struct PasteboardAccess: Codable, Equatable, Sendable {
    /// The access state now.
    public var state: PasteboardAccessState

    /// Copies the helper saw but did not read because access was not allowed,
    /// since it started. Not reset when access comes back, so the host can say
    /// how many copies were lost.
    public var copiesNotSaved: Int

    /// Creates a `PasteboardAccess` from its fields.
    public init(state: PasteboardAccessState, copiesNotSaved: Int) {
      self.state = state
      self.copiesNotSaved = copiesNotSaved
    }

    private enum CodingKeys: String, CodingKey {
      case state
      case copiesNotSaved
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      self.state = try container.decode(PasteboardAccessState.self, forKey: .state)
      self.copiesNotSaved = try container.decode(Int.self, forKey: .copiesNotSaved)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(state, forKey: .state)
      try container.encode(copiesNotSaved, forKey: .copiesNotSaved)
    }
  }

  /// allowed: copies are read and stored (Always Allow, or a macOS that does not
  /// enforce clipboard privacy). needsAccess: copies are not read; macOS would
  /// ask on every copy, so the user must pick Always Allow in System Settings >
  /// Privacy & Security > Paste from Other Apps. denied: the user picked Always
  /// Deny there; copies are not read.
  public enum PasteboardAccessState: String, CaseIterable, Codable, Equatable, Sendable {
    case allowed
    case needsAccess
    case denied
  }

  /// The kind of an error event.
  public enum ErrorCode: String, CaseIterable, Codable, Equatable, Sendable {
    case badMessage
    case badSettings
    case `internal`
  }

  /// Everything the host can configure. The host stores these and sends them
  /// complete with settings.set.
  public struct Settings: Codable, Equatable, Sendable {
    /// Capture is paused: copies made while paused are not stored.
    public var paused: Bool

    /// How long clips are kept. Pinned and favourite clips are kept forever.
    public var retention: Retention

    /// The largest copy that is stored, in MB, from 1 to 250. Absent: no limit.
    public var maxItemSizeMB: Int?

    /// Bundle ids of apps whose copies are never stored.
    public var ignoredApps: [String]

    /// Pasteboard types (UTIs) that are never stored, on top of the built-in
    /// list.
    public var skippedTypes: [String]

    /// Tote's own secret checks: copies, drops and text capture whose text looks
    /// like a card number, a private key, an API key or token, or a .env password
    /// are not stored. Absent or true: on. False: off. Copies an app marks
    /// private (concealed, transient or auto-generated types) and password
    /// manager copies are never stored, whatever this says.
    public var skipSecrets: Bool?

    /// What a click on a card does.
    public var clickAction: ClickAction

    /// Per-screen choice of notch, pill or off. A screen that is not listed shows
    /// the notch if it has one, else the pill.
    public var screens: [ScreenSetting]

    /// Tote's global shortcuts. Absent: the defaults (Cmd+Shift+V opens the
    /// notch, Ctrl+Cmd+1 to 0 paste the last 10 clips).
    public var shortcuts: Shortcuts?

    /// Save each screenshot macOS writes to its screenshot folder as a clip.
    /// Absent or true: on (the default). The helper then reads that folder once
    /// at its first settings, so the macOS prompt for it (often the Desktop)
    /// shows at start; status.screenshotAccess tells the host the answer. False:
    /// off, and the helper never reads that folder. Screenshots copied to the
    /// clipboard are captured either way.
    public var screenshotHistory: Bool?

    /// The host's look for the notch (DESIGN.md decision 25). Absent: Tote's own
    /// look.
    public var theme: Theme?

    /// Creates a `Settings` from its fields.
    public init(
      paused: Bool, retention: Retention, maxItemSizeMB: Int? = nil, ignoredApps: [String],
      skippedTypes: [String], skipSecrets: Bool? = nil, clickAction: ClickAction,
      screens: [ScreenSetting], shortcuts: Shortcuts? = nil, screenshotHistory: Bool? = nil,
      theme: Theme? = nil
    ) {
      self.paused = paused
      self.retention = retention
      self.maxItemSizeMB = maxItemSizeMB
      self.ignoredApps = ignoredApps
      self.skippedTypes = skippedTypes
      self.skipSecrets = skipSecrets
      self.clickAction = clickAction
      self.screens = screens
      self.shortcuts = shortcuts
      self.screenshotHistory = screenshotHistory
      self.theme = theme
    }

    private enum CodingKeys: String, CodingKey {
      case paused
      case retention
      case maxItemSizeMB
      case ignoredApps
      case skippedTypes
      case skipSecrets
      case clickAction
      case screens
      case shortcuts
      case screenshotHistory
      case theme
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      self.paused = try container.decode(Bool.self, forKey: .paused)
      self.retention = try container.decode(Retention.self, forKey: .retention)
      self.maxItemSizeMB = try container.decodeIfPresent(Int.self, forKey: .maxItemSizeMB)
      self.ignoredApps = try container.decode([String].self, forKey: .ignoredApps)
      self.skippedTypes = try container.decode([String].self, forKey: .skippedTypes)
      self.skipSecrets = try container.decodeIfPresent(Bool.self, forKey: .skipSecrets)
      self.clickAction = try container.decode(ClickAction.self, forKey: .clickAction)
      self.screens = try container.decode([ScreenSetting].self, forKey: .screens)
      self.shortcuts = try container.decodeIfPresent(Shortcuts.self, forKey: .shortcuts)
      self.screenshotHistory = try container.decodeIfPresent(Bool.self, forKey: .screenshotHistory)
      self.theme = try container.decodeIfPresent(Theme.self, forKey: .theme)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(paused, forKey: .paused)
      try container.encode(retention, forKey: .retention)
      try container.encodeIfPresent(maxItemSizeMB, forKey: .maxItemSizeMB)
      try container.encode(ignoredApps, forKey: .ignoredApps)
      try container.encode(skippedTypes, forKey: .skippedTypes)
      try container.encodeIfPresent(skipSecrets, forKey: .skipSecrets)
      try container.encode(clickAction, forKey: .clickAction)
      try container.encode(screens, forKey: .screens)
      try container.encodeIfPresent(shortcuts, forKey: .shortcuts)
      try container.encodeIfPresent(screenshotHistory, forKey: .screenshotHistory)
      try container.encodeIfPresent(theme, forKey: .theme)
    }
  }

  /// Tote's global shortcuts. They need no macOS permission. A shortcut that is
  /// absent here is off, so {} turns both off. Each one must hold command,
  /// control or option; the helper refuses other settings with badSettings.
  public struct Shortcuts: Codable, Equatable, Sendable {
    /// Opens the notch from any app. Absent: off.
    public var openNotch: Hotkey?

    /// Pastes one of the last 10 clips with no window: the modifiers with 1 paste
    /// the newest clip, 2 the one before, up to 9, and 0 the tenth. Absent: off.
    public var pasteRecent: DigitHotkeys?

    /// Creates a `Shortcuts` from its fields.
    public init(openNotch: Hotkey? = nil, pasteRecent: DigitHotkeys? = nil) {
      self.openNotch = openNotch
      self.pasteRecent = pasteRecent
    }

    private enum CodingKeys: String, CodingKey {
      case openNotch
      case pasteRecent
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      self.openNotch = try container.decodeIfPresent(Hotkey.self, forKey: .openNotch)
      self.pasteRecent = try container.decodeIfPresent(DigitHotkeys.self, forKey: .pasteRecent)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encodeIfPresent(openNotch, forKey: .openNotch)
      try container.encodeIfPresent(pasteRecent, forKey: .pasteRecent)
    }
  }

  /// The host's look, so the notch fits the host app. Each field that is absent
  /// keeps Tote's own value. The helper refuses a theme that breaks a rule below
  /// with badSettings.
  public struct Theme: Codable, Equatable, Sendable {
    /// The accent colour (the selected card's outline, buttons), as #rrggbb in
    /// sRGB, for example #3b82f6.
    public var accent: String?

    /// The family name of a font installed on the Mac, for example Avenir Next.
    /// Code stays in the system monospaced font. A font that is not installed
    /// falls back to the system font. Not empty, at most 100 characters.
    public var fontFamily: String?

    /// The corner radius of cards, in points, from 0 to 32.
    public var cornerRadius: Int?

    /// Creates a `Theme` from its fields.
    public init(accent: String? = nil, fontFamily: String? = nil, cornerRadius: Int? = nil) {
      self.accent = accent
      self.fontFamily = fontFamily
      self.cornerRadius = cornerRadius
    }

    private enum CodingKeys: String, CodingKey {
      case accent
      case fontFamily
      case cornerRadius
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      self.accent = try container.decodeIfPresent(String.self, forKey: .accent)
      self.fontFamily = try container.decodeIfPresent(String.self, forKey: .fontFamily)
      self.cornerRadius = try container.decodeIfPresent(Int.self, forKey: .cornerRadius)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encodeIfPresent(accent, forKey: .accent)
      try container.encodeIfPresent(fontFamily, forKey: .fontFamily)
      try container.encodeIfPresent(cornerRadius, forKey: .cornerRadius)
    }
  }

  /// A key with modifier keys, for example Ctrl+Cmd+V. Keys are named by their
  /// place on a US keyboard.
  public struct Hotkey: Codable, Equatable, Sendable {
    /// The key.
    public var key: HotkeyKey

    /// The modifier keys held with it. Order and repeats do not matter.
    public var modifiers: [HotkeyModifier]

    /// Creates a `Hotkey` from its fields.
    public init(key: HotkeyKey, modifiers: [HotkeyModifier]) {
      self.key = key
      self.modifiers = modifiers
    }

    private enum CodingKeys: String, CodingKey {
      case key
      case modifiers
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      self.key = try container.decode(HotkeyKey.self, forKey: .key)
      self.modifiers = try container.decode([HotkeyModifier].self, forKey: .modifiers)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(key, forKey: .key)
      try container.encode(modifiers, forKey: .modifiers)
    }
  }

  /// The digit keys 1 to 9 and 0, each with the same modifier keys.
  public struct DigitHotkeys: Codable, Equatable, Sendable {
    /// The modifier keys held with a digit. Order and repeats do not matter.
    public var modifiers: [HotkeyModifier]

    /// Creates a `DigitHotkeys` from its fields.
    public init(modifiers: [HotkeyModifier]) {
      self.modifiers = modifiers
    }

    private enum CodingKeys: String, CodingKey {
      case modifiers
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      self.modifiers = try container.decode([HotkeyModifier].self, forKey: .modifiers)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(modifiers, forKey: .modifiers)
    }
  }

  /// A key that a shortcut can use: a letter, by its place on a US keyboard.
  /// Digits are left out: they belong to pasteRecent.
  public enum HotkeyKey: String, CaseIterable, Codable, Equatable, Sendable {
    case a
    case b
    case c
    case d
    case e
    case f
    case g
    case h
    case i
    case j
    case k
    case l
    case m
    case n
    case o
    case p
    case q
    case r
    case s
    case t
    case u
    case v
    case w
    case x
    case y
    case z
  }

  /// A modifier key.
  public enum HotkeyModifier: String, CaseIterable, Codable, Equatable, Sendable {
    case command
    case control
    case option
    case shift
  }

  /// How Tote shows on one screen.
  public struct ScreenSetting: Codable, Equatable, Sendable {
    /// The screen's display UUID (CGDisplayCreateUUIDFromDisplayID), which stays
    /// the same across restarts and reconnects.
    public var screenId: String

    /// How Tote shows on this screen.
    public var mode: NotchMode

    /// Creates a `ScreenSetting` from its fields.
    public init(screenId: String, mode: NotchMode) {
      self.screenId = screenId
      self.mode = mode
    }

    private enum CodingKeys: String, CodingKey {
      case screenId
      case mode
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      self.screenId = try container.decode(String.self, forKey: .screenId)
      self.mode = try container.decode(NotchMode.self, forKey: .mode)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(screenId, forKey: .screenId)
      try container.encode(mode, forKey: .mode)
    }
  }

  /// How Tote shows on a screen: grown out of the notch, as a floating pill at
  /// the top middle, or not at all.
  public enum NotchMode: String, CaseIterable, Codable, Equatable, Sendable {
    case notch
    case pill
    case off
  }

  /// How long clips are kept: 7, 15, 30 or 90 days, or forever.
  public enum Retention: String, CaseIterable, Codable, Equatable, Sendable {
    case days7
    case days15
    case days30
    case days90
    case forever
  }

  /// What a click on a card does: paste it into the app in front, or copy it to
  /// the clipboard.
  public enum ClickAction: String, CaseIterable, Codable, Equatable, Sendable {
    case paste
    case copy
  }

  /// What the host shows about the helper: permissions and counts.
  public struct Status: Codable, Equatable, Sendable {
    /// True once the user asked Tote to paste and it could only copy, because
    /// Accessibility is not granted; false again once it is granted. The host can
    /// then point the user to the Grant button. Absent when the helper does not
    /// paste (for example --headless).
    public var needsAccessibility: Bool?

    /// Whether each global shortcut works. Absent when the helper registers none
    /// (for example --headless).
    public var shortcuts: ShortcutsStatus?

    /// Number of clips in the history.
    public var clipCount: Int

    /// The macOS permissions Tote can use.
    public var permissions: Permissions

    /// Clipboard privacy: whether the helper may read copies, and how many it
    /// could not. Absent when the helper does not watch the clipboard (for
    /// example --headless).
    public var pasteboardAccess: PasteboardAccess?

    /// Screenshot history: whether macOS lets the helper read the screenshot
    /// folder. Absent when the helper has no screenshot history (for example
    /// --headless).
    public var screenshotAccess: ScreenshotAccess?

    /// Creates a `Status` from its fields.
    public init(
      needsAccessibility: Bool? = nil, shortcuts: ShortcutsStatus? = nil, clipCount: Int,
      permissions: Permissions, pasteboardAccess: PasteboardAccess? = nil,
      screenshotAccess: ScreenshotAccess? = nil
    ) {
      self.needsAccessibility = needsAccessibility
      self.shortcuts = shortcuts
      self.clipCount = clipCount
      self.permissions = permissions
      self.pasteboardAccess = pasteboardAccess
      self.screenshotAccess = screenshotAccess
    }

    private enum CodingKeys: String, CodingKey {
      case needsAccessibility
      case shortcuts
      case clipCount
      case permissions
      case pasteboardAccess
      case screenshotAccess
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      self.needsAccessibility = try container.decodeIfPresent(
        Bool.self, forKey: .needsAccessibility)
      self.shortcuts = try container.decodeIfPresent(ShortcutsStatus.self, forKey: .shortcuts)
      self.clipCount = try container.decode(Int.self, forKey: .clipCount)
      self.permissions = try container.decode(Permissions.self, forKey: .permissions)
      self.pasteboardAccess = try container.decodeIfPresent(
        PasteboardAccess.self, forKey: .pasteboardAccess)
      self.screenshotAccess = try container.decodeIfPresent(
        ScreenshotAccess.self, forKey: .screenshotAccess)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encodeIfPresent(needsAccessibility, forKey: .needsAccessibility)
      try container.encodeIfPresent(shortcuts, forKey: .shortcuts)
      try container.encode(clipCount, forKey: .clipCount)
      try container.encode(permissions, forKey: .permissions)
      try container.encodeIfPresent(pasteboardAccess, forKey: .pasteboardAccess)
      try container.encodeIfPresent(screenshotAccess, forKey: .screenshotAccess)
    }
  }

  /// Whether macOS lets Tote read the folder macOS saves screenshots to (often
  /// the Desktop, which macOS guards). When the state is denied, the host can
  /// show for example "Screenshot history needs access to Desktop" and send the
  /// user to System Settings > Privacy & Security > Files and Folders. A later
  /// grant clears the denied state the next time the helper reads the folder:
  /// when screenshot history is turned off and on, when the helper starts again,
  /// or when the host sends settings again (while denied, at most once every 10
  /// minutes).
  public struct ScreenshotAccess: Codable, Equatable, Sendable {
    /// The access state now.
    public var state: ScreenshotAccessState

    /// The screenshot folder, as an absolute path (for example
    /// /Users/me/Desktop). It holds the user's account name: show it, but never
    /// send it in telemetry or crash reports. Absent when the state is notNeeded,
    /// or while the helper is still finding the folder.
    public var folder: String?

    /// Creates a `ScreenshotAccess` from its fields.
    public init(state: ScreenshotAccessState, folder: String? = nil) {
      self.state = state
      self.folder = folder
    }

    private enum CodingKeys: String, CodingKey {
      case state
      case folder
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      self.state = try container.decode(ScreenshotAccessState.self, forKey: .state)
      self.folder = try container.decodeIfPresent(String.self, forKey: .folder)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(state, forKey: .state)
      try container.encodeIfPresent(folder, forKey: .folder)
    }
  }

  /// notNeeded: screenshot history is off, or the host's first settings have not
  /// come yet; the helper does not read the folder. notAsked: history is on and
  /// the helper has no answer yet (the macOS prompt may be open, or the folder
  /// could not be read for a reason that is not a denial). granted: the helper
  /// can read the folder and stores new screenshots. denied: macOS refused; no
  /// screenshots are stored and the helper does not ask again on its own.
  public enum ScreenshotAccessState: String, CaseIterable, Codable, Equatable, Sendable {
    case notNeeded
    case notAsked
    case granted
    case denied
  }

  /// The state of each macOS permission Tote can use.
  public struct Permissions: Codable, Equatable, Sendable {
    /// Needed to paste into another app. Without it, Enter copies instead.
    public var accessibility: PermissionState

    /// Needed for text capture.
    public var screenRecording: PermissionState

    /// Creates a `Permissions` from its fields.
    public init(accessibility: PermissionState, screenRecording: PermissionState) {
      self.accessibility = accessibility
      self.screenRecording = screenRecording
    }

    private enum CodingKeys: String, CodingKey {
      case accessibility
      case screenRecording
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      self.accessibility = try container.decode(PermissionState.self, forKey: .accessibility)
      self.screenRecording = try container.decode(PermissionState.self, forKey: .screenRecording)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(accessibility, forKey: .accessibility)
      try container.encode(screenRecording, forKey: .screenRecording)
    }
  }

  /// Whether each of Tote's global shortcuts works.
  public struct ShortcutsStatus: Codable, Equatable, Sendable {
    /// The shortcut that opens the notch.
    public var openNotch: ShortcutState

    /// The digit shortcuts that paste the last 10 clips. clash when at least one
    /// digit is taken; the others still work.
    public var pasteRecent: ShortcutState

    /// Creates a `ShortcutsStatus` from its fields.
    public init(openNotch: ShortcutState, pasteRecent: ShortcutState) {
      self.openNotch = openNotch
      self.pasteRecent = pasteRecent
    }

    private enum CodingKeys: String, CodingKey {
      case openNotch
      case pasteRecent
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      self.openNotch = try container.decode(ShortcutState.self, forKey: .openNotch)
      self.pasteRecent = try container.decode(ShortcutState.self, forKey: .pasteRecent)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(openNotch, forKey: .openNotch)
      try container.encode(pasteRecent, forKey: .pasteRecent)
    }
  }

  /// on: the shortcut works. off: the settings turn it off. clash: another app
  /// already uses this key combination, so Tote's shortcut does nothing; the host
  /// asks the user to pick another one.
  public enum ShortcutState: String, CaseIterable, Codable, Equatable, Sendable {
    case on
    case off
    case clash
  }

  /// Whether a macOS permission is granted.
  public enum PermissionState: String, CaseIterable, Codable, Equatable, Sendable {
    case granted
    case notGranted
  }

  /// A clip as the host sees it. Images and files go by path; text may be cut
  /// short.
  public struct Clip: Codable, Equatable, Sendable {
    /// The clip's id in the helper's store.
    public var id: String

    /// What the clip holds.
    public var kind: ClipKind

    /// The clip's plain text, if it has any, at most 16384 UTF-16 code units
    /// (AGENTS.md rule 4). The helper cuts longer text before it sends the clip.
    public var text: String?

    /// Absolute paths of the clip's image or files. An image is one file the
    /// helper writes under <dataDir>/exports/ with the extension of its type
    /// (kept about a day); files are the paths that were copied. Empty for
    /// text-only clips.
    public var paths: [String]

    /// Bundle id of the app the clip was copied from, if known.
    public var sourceApp: String?

    /// The auto-tags Tote found in the clip's content, in ClipTag order. Empty:
    /// none. Absent from a helper older than this field.
    public var tags: [ClipTag]?

    /// Creates a `Clip` from its fields.
    public init(
      id: String, kind: ClipKind, text: String? = nil, paths: [String], sourceApp: String? = nil,
      tags: [ClipTag]? = nil
    ) {
      self.id = id
      self.kind = kind
      self.text = text
      self.paths = paths
      self.sourceApp = sourceApp
      self.tags = tags
    }

    private enum CodingKeys: String, CodingKey {
      case id
      case kind
      case text
      case paths
      case sourceApp
      case tags
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      self.id = try container.decode(String.self, forKey: .id)
      self.kind = try container.decode(ClipKind.self, forKey: .kind)
      self.text = try container.decodeIfPresent(String.self, forKey: .text)
      self.paths = try container.decode([String].self, forKey: .paths)
      self.sourceApp = try container.decodeIfPresent(String.self, forKey: .sourceApp)
      self.tags = try container.decodeIfPresent([ClipTag].self, forKey: .tags)
      guard (self.text?.utf16.count ?? 0) <= 16_384 else {
        throw DecodingError.dataCorruptedError(
          forKey: .text, in: container, debugDescription: "longer than 16384 UTF-16 code units")
      }
    }

    public func encode(to encoder: any Encoder) throws {
      guard (text?.utf16.count ?? 0) <= 16_384 else {
        throw EncodingError.invalidValue(
          (text?.utf16.count ?? 0),
          EncodingError.Context(
            codingPath: encoder.codingPath + [CodingKeys.text],
            debugDescription: "longer than 16384 UTF-16 code units"))
      }
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(id, forKey: .id)
      try container.encode(kind, forKey: .kind)
      try container.encodeIfPresent(text, forKey: .text)
      try container.encode(paths, forKey: .paths)
      try container.encodeIfPresent(sourceApp, forKey: .sourceApp)
      try container.encodeIfPresent(tags, forKey: .tags)
    }
  }

  /// An auto-tag, computed from a clip's content when it is copied (DESIGN.md
  /// decisions 4 and 7): error (an error message), stackTrace, terminalOutput (a
  /// shell prompt or command output), json, url, color, code. A clip can have
  /// several, for example a stack trace has error and stackTrace.
  public enum ClipTag: String, CaseIterable, Codable, Equatable, Sendable {
    case error
    case stackTrace
    case terminalOutput
    case json
    case url
    case color
    case code
  }

  /// What a clip holds.
  public enum ClipKind: String, CaseIterable, Codable, Equatable, Sendable {
    case text
    case link
    case image
    case file
    case color
    case code
    case json
  }
}

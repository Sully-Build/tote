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

/**
 * The protocol version (`x-protocol-version` in the schema). The helper
 * sends it in `hello`; the host stops a helper whose version differs.
 * Adding a message type, an enum value or a required field is a breaking
 * change and bumps it, because both decoders refuse what they do not know.
 */
export const PROTOCOL_VERSION = 1;

/** A message the host sends to the helper. */
export type HostMessage =
  | SettingsGetMessage
  | SettingsSetMessage
  | PasteboardRequestAccessMessage
  | ActionsSetMessage
  | HistoryClearMessage
  | DefaultCategoriesSetMessage;

/**
 * Checks that `value` is a valid HostMessage and returns a copy with only
 * its known fields.
 */
export function decodeHostMessage(value: unknown, path = "$"): HostMessage {
  const object = readObject(value, path);
  switch (object["type"]) {
    case "settings.get":
      return decodeSettingsGetMessage(object, path);
    case "settings.set":
      return decodeSettingsSetMessage(object, path);
    case "pasteboard.requestAccess":
      return decodePasteboardRequestAccessMessage(object, path);
    case "actions.set":
      return decodeActionsSetMessage(object, path);
    case "history.clear":
      return decodeHistoryClearMessage(object, path);
    case "defaultCategories.set":
      return decodeDefaultCategoriesSetMessage(object, path);
    default:
      return fail(`${path}.type`, "a HostMessage type", object["type"]);
  }
}

/** A message the helper sends to the host. */
export type HelperMessage =
  | HelloMessage
  | StatusMessage
  | SettingsMessage
  | ActionEventMessage
  | ErrorEventMessage
  | PasteboardAccessMessage
  | ActionsMessage
  | HistoryClearedMessage
  | DefaultCategoriesMessage;

/**
 * Checks that `value` is a valid HelperMessage and returns a copy with only
 * its known fields.
 */
export function decodeHelperMessage(value: unknown, path = "$"): HelperMessage {
  const object = readObject(value, path);
  switch (object["type"]) {
    case "hello":
      return decodeHelloMessage(object, path);
    case "status":
      return decodeStatusMessage(object, path);
    case "settings":
      return decodeSettingsMessage(object, path);
    case "event.action":
      return decodeActionEventMessage(object, path);
    case "event.error":
      return decodeErrorEventMessage(object, path);
    case "pasteboard.access":
      return decodePasteboardAccessMessage(object, path);
    case "actions":
      return decodeActionsMessage(object, path);
    case "history.cleared":
      return decodeHistoryClearedMessage(object, path);
    case "defaultCategories":
      return decodeDefaultCategoriesMessage(object, path);
    default:
      return fail(`${path}.type`, "a HelperMessage type", object["type"]);
  }
}

/**
 * The first line the helper writes after it starts. The host compares
 * protocolVersion with its own and stops a helper it cannot talk to.
 */
export interface HelloMessage {
  /** Message type. */
  type: "hello";
  /**
   * The protocol version the helper speaks (x-protocol-version of this
   * schema).
   */
  protocolVersion: number;
  /** The helper's release version, for logs. */
  toteVersion: string;
}

/**
 * Checks that `value` is a valid HelloMessage and returns a copy with only
 * its known fields.
 */
export function decodeHelloMessage(value: unknown, path = "$"): HelloMessage {
  const object = readObject(value, path);
  return {
    type: readLiteral(object["type"], `${path}.type`, "hello"),
    protocolVersion: readInteger(object["protocolVersion"], `${path}.protocolVersion`),
    toteVersion: readString(object["toteVersion"], `${path}.toteVersion`),
  };
}

/**
 * The helper's current status. Sent after hello and again each time the
 * status changes, so the host always holds the latest one.
 */
export interface StatusMessage {
  /** Message type. */
  type: "status";
  /** The current status. */
  status: Status;
}

/**
 * Checks that `value` is a valid StatusMessage and returns a copy with only
 * its known fields.
 */
export function decodeStatusMessage(value: unknown, path = "$"): StatusMessage {
  const object = readObject(value, path);
  return {
    type: readLiteral(object["type"], `${path}.type`, "status"),
    status: decodeStatus(object["status"], `${path}.status`),
  };
}

/**
 * The host's default categories (R5): categories that fit the host, offered
 * to the user. The client sends the host's list after every start, after
 * the actions and before the settings. The helper keeps a record of the
 * default ids it has seen, in the history. A default it has not seen is
 * added as a normal category after the user's own, in list order, and its
 * id is recorded; one whose name (case does not count) a category already
 * has is recorded and not added again. A default it has seen is never added
 * again, even if the user renamed or deleted it, or the host changed its
 * name or colour. A default the host no longer sends stays, with its clips.
 * Once added, the user can rename, recolour and delete it like any
 * category. The helper answers with a defaultCategories message whose
 * replyTo is this id; with event.error code badMessage and that replyTo for
 * a bad list (nothing is added or recorded); or with event.error code
 * internal and that replyTo when no history is open or the write failed.
 */
export interface DefaultCategoriesSetMessage {
  /** Message type. */
  type: "defaultCategories.set";
  /** Request id chosen by the host, unique while the request is open. */
  id: string;
  /**
   * Every default the host has now, in the order new ones are added. Empty:
   * none. At most 12. Ids must be unique and not empty, and names must have
   * text and differ from each other, case aside (limits in
   * DefaultCategory).
   */
  categories: DefaultCategory[];
}

/**
 * Checks that `value` is a valid DefaultCategoriesSetMessage and returns a
 * copy with only its known fields.
 */
export function decodeDefaultCategoriesSetMessage(value: unknown, path = "$"): DefaultCategoriesSetMessage {
  const object = readObject(value, path);
  return {
    type: readLiteral(object["type"], `${path}.type`, "defaultCategories.set"),
    id: readString(object["id"], `${path}.id`),
    categories: readArray(object["categories"], `${path}.categories`, decodeDefaultCategory),
  };
}

/** The answer to defaultCategories.set. */
export interface DefaultCategoriesMessage {
  /** Message type. */
  type: "defaultCategories";
  /** The id of the request this answers. */
  replyTo: string;
  /**
   * The ids of the defaults added as categories by this request, in list
   * order. Empty when every default was seen before (the usual answer after
   * the first start).
   */
  added: string[];
}

/**
 * Checks that `value` is a valid DefaultCategoriesMessage and returns a
 * copy with only its known fields.
 */
export function decodeDefaultCategoriesMessage(value: unknown, path = "$"): DefaultCategoriesMessage {
  const object = readObject(value, path);
  return {
    type: readLiteral(object["type"], `${path}.type`, "defaultCategories"),
    replyTo: readString(object["replyTo"], `${path}.replyTo`),
    added: readArray(object["added"], `${path}.added`, readString),
  };
}

/**
 * A category the host offers as a default (R5), for example Prompts for a
 * host that works with AI chats. Clips go in only when the user puts them
 * there.
 */
export interface DefaultCategory {
  /**
   * Stable id chosen by the host; keep it the same in every release, or the
   * default is added again. Not empty, at most 100 characters, unique in
   * the list.
   */
  id: string;
  /**
   * The chip's text. Runs of white space become one space and the ends are
   * trimmed, as for a name the user types; the result must have text and at
   * most 32 characters.
   */
  name: string;
  /** The dot on the chip. */
  color: CategoryColor;
}

/**
 * Checks that `value` is a valid DefaultCategory and returns a copy with
 * only its known fields.
 */
export function decodeDefaultCategory(value: unknown, path = "$"): DefaultCategory {
  const object = readObject(value, path);
  return {
    id: readString(object["id"], `${path}.id`),
    name: readString(object["name"], `${path}.name`),
    color: decodeCategoryColor(object["color"], `${path}.color`),
  };
}

/**
 * The colours a category can have: the same fixed set the user picks from
 * in the category editor.
 */
export type CategoryColor =
  | "red"
  | "orange"
  | "yellow"
  | "green"
  | "teal"
  | "blue"
  | "purple"
  | "pink";

/** Every CategoryColor, in schema order. */
export const categoryColorValues: readonly CategoryColor[] = ["red", "orange", "yellow", "green", "teal", "blue", "purple", "pink"];

/** Checks that `value` is a valid CategoryColor. */
export function decodeCategoryColor(value: unknown, path = "$"): CategoryColor {
  return readEnum(value, path, categoryColorValues);
}

/**
 * Asks the helper for its current settings. The helper answers with a
 * settings message whose replyTo is this id, or an event.error with that
 * replyTo.
 */
export interface SettingsGetMessage {
  /** Message type. */
  type: "settings.get";
  /** Request id chosen by the host, unique while the request is open. */
  id: string;
}

/**
 * Checks that `value` is a valid SettingsGetMessage and returns a copy with
 * only its known fields.
 */
export function decodeSettingsGetMessage(value: unknown, path = "$"): SettingsGetMessage {
  const object = readObject(value, path);
  return {
    type: readLiteral(object["type"], `${path}.type`, "settings.get"),
    id: readString(object["id"], `${path}.id`),
  };
}

/**
 * Replaces all of the helper's settings. The helper answers with a settings
 * message (the settings now in force) whose replyTo is this id, or an
 * event.error with code badSettings and that replyTo.
 */
export interface SettingsSetMessage {
  /** Message type. */
  type: "settings.set";
  /** Request id chosen by the host, unique while the request is open. */
  id: string;
  /** The new settings, complete. */
  settings: Settings;
}

/**
 * Checks that `value` is a valid SettingsSetMessage and returns a copy with
 * only its known fields.
 */
export function decodeSettingsSetMessage(value: unknown, path = "$"): SettingsSetMessage {
  const object = readObject(value, path);
  return {
    type: readLiteral(object["type"], `${path}.type`, "settings.set"),
    id: readString(object["id"], `${path}.id`),
    settings: decodeSettings(object["settings"], `${path}.settings`),
  };
}

/** The settings now in force, in answer to settings.get or settings.set. */
export interface SettingsMessage {
  /** Message type. */
  type: "settings";
  /** The id of the request this answers. */
  replyTo: string;
  /** The settings now in force. */
  settings: Settings;
}

/**
 * Checks that `value` is a valid SettingsMessage and returns a copy with
 * only its known fields.
 */
export function decodeSettingsMessage(value: unknown, path = "$"): SettingsMessage {
  const object = readObject(value, path);
  return {
    type: readLiteral(object["type"], `${path}.type`, "settings"),
    replyTo: readString(object["replyTo"], `${path}.replyTo`),
    settings: decodeSettings(object["settings"], `${path}.settings`),
  };
}

/**
 * Replaces the host actions the notch offers on clips (DESIGN.md section
 * 5). The client sends the host's actions after every start, before its
 * settings, so a restarted helper has them again. The helper answers with
 * an actions message whose replyTo is this id, or an event.error with code
 * badMessage and that replyTo (then the actions it had stay).
 */
export interface ActionsSetMessage {
  /** Message type. */
  type: "actions.set";
  /** Request id chosen by the host, unique while the request is open. */
  id: string;
  /**
   * Every host action, in the order the notch lists them. Empty: none. At
   * most 12. Ids must be unique and not empty, every label must have text,
   * and a symbol is at most 100 characters (limits in HostAction).
   */
  actions: HostAction[];
}

/**
 * Checks that `value` is a valid ActionsSetMessage and returns a copy with
 * only its known fields.
 */
export function decodeActionsSetMessage(value: unknown, path = "$"): ActionsSetMessage {
  const object = readObject(value, path);
  return {
    type: readLiteral(object["type"], `${path}.type`, "actions.set"),
    id: readString(object["id"], `${path}.id`),
    actions: readArray(object["actions"], `${path}.actions`, decodeHostAction),
  };
}

/** The host actions now in force, in answer to actions.set. */
export interface ActionsMessage {
  /** Message type. */
  type: "actions";
  /** The id of the request this answers. */
  replyTo: string;
  /** The host actions now in force. */
  actions: HostAction[];
}

/**
 * Checks that `value` is a valid ActionsMessage and returns a copy with
 * only its known fields.
 */
export function decodeActionsMessage(value: unknown, path = "$"): ActionsMessage {
  const object = readObject(value, path);
  return {
    type: readLiteral(object["type"], `${path}.type`, "actions"),
    replyTo: readString(object["replyTo"], `${path}.replyTo`),
    actions: readArray(object["actions"], `${path}.actions`, decodeHostAction),
  };
}

/**
 * The user clicked Clear history in the host's settings (DESIGN.md decision
 * 24). The helper deletes every clip that is not pinned or favourite, with
 * its stored data, and empties <dataDir>/exports/ and <dataDir>/damaged/.
 * Pinned and favourite clips and the categories stay. The helper answers
 * with history.cleared whose replyTo is this id, or an event.error with
 * code internal and that replyTo (no history is open, or the delete
 * failed).
 */
export interface HistoryClearMessage {
  /** Message type. */
  type: "history.clear";
  /** Request id chosen by the host, unique while the request is open. */
  id: string;
}

/**
 * Checks that `value` is a valid HistoryClearMessage and returns a copy
 * with only its known fields.
 */
export function decodeHistoryClearMessage(value: unknown, path = "$"): HistoryClearMessage {
  const object = readObject(value, path);
  return {
    type: readLiteral(object["type"], `${path}.type`, "history.clear"),
    id: readString(object["id"], `${path}.id`),
  };
}

/**
 * The answer to history.clear: the history is cleared. A status with the
 * new clipCount follows.
 */
export interface HistoryClearedMessage {
  /** Message type. */
  type: "history.cleared";
  /** The id of the request this answers. */
  replyTo: string;
  /**
   * How many clips were deleted. Pinned and favourite clips are kept and
   * not counted.
   */
  deleted: number;
}

/**
 * Checks that `value` is a valid HistoryClearedMessage and returns a copy
 * with only its known fields.
 */
export function decodeHistoryClearedMessage(value: unknown, path = "$"): HistoryClearedMessage {
  const object = readObject(value, path);
  return {
    type: readLiteral(object["type"], `${path}.type`, "history.cleared"),
    replyTo: readString(object["replyTo"], `${path}.replyTo`),
    deleted: readInteger(object["deleted"], `${path}.deleted`),
  };
}

/**
 * A command the host adds to clips in the notch, for example Send to chat.
 * When the user picks it, the helper sends event.action with the clip. The
 * action with id quick-note also runs from the quick note button in the
 * shelf's top row (DESIGN.md decision 17); without one, that button is
 * hidden.
 */
export interface HostAction {
  /**
   * Comes back as actionId in event.action. Not empty, at most 100
   * characters, unique among the host's actions.
   */
  id: string;
  /**
   * The text the notch shows, for example Send to chat. Not empty, at most
   * 40 characters.
   */
  label: string;
  /**
   * The clip kinds the action shows on; any shows it on every clip. Empty:
   * on no clip.
   */
  types: HostActionType[];
  /**
   * The SF Symbol name drawn on the action's card button, for example
   * bubble.left. At most 100 characters. The label is the button's tooltip
   * and accessibility label. Absent, or a name this Mac's SF Symbols do not
   * have: no card button (the action stays in the card menu).
   */
  symbol?: string;
  /**
   * Show the action as a button on each card it applies to, before the
   * preview and favourite buttons, while the card is hovered. Needs symbol.
   * A card shows at most 2 such buttons: the first actions in this list
   * that have cardButton true, a symbol this Mac can draw, and the card's
   * kind. A click does the same as picking the action in the card menu
   * (event.action, then the notch closes). Absent or false: no button.
   * Every action stays in the card menu either way.
   */
  cardButton?: boolean;
}

/**
 * Checks that `value` is a valid HostAction and returns a copy with only
 * its known fields.
 */
export function decodeHostAction(value: unknown, path = "$"): HostAction {
  const object = readObject(value, path);
  return {
    id: readString(object["id"], `${path}.id`),
    label: readString(object["label"], `${path}.label`),
    types: readArray(object["types"], `${path}.types`, decodeHostActionType),
    ...(object["symbol"] == null
      ? {}
      : { symbol: readString(object["symbol"], `${path}.symbol`) }),
    ...(object["cardButton"] == null
      ? {}
      : { cardButton: readBoolean(object["cardButton"], `${path}.cardButton`) }),
  };
}

/**
 * A clip kind a host action applies to (see ClipKind), or any for every
 * kind.
 */
export type HostActionType =
  | "any"
  | "text"
  | "link"
  | "image"
  | "file"
  | "color"
  | "code"
  | "json";

/** Every HostActionType, in schema order. */
export const hostActionTypeValues: readonly HostActionType[] = ["any", "text", "link", "image", "file", "color", "code", "json"];

/** Checks that `value` is a valid HostActionType. */
export function decodeHostActionType(value: unknown, path = "$"): HostActionType {
  return readEnum(value, path, hostActionTypeValues);
}

/**
 * The user picked a host action (for example Send to chat) on a clip in the
 * notch. Sent only on that pick (DESIGN.md decision 5). Images and files go
 * by path, never as bytes.
 */
export interface ActionEventMessage {
  /** Message type. */
  type: "event.action";
  /** The id of the host action the user picked. */
  actionId: string;
  /** The clip the action applies to. */
  clip: Clip;
}

/**
 * Checks that `value` is a valid ActionEventMessage and returns a copy with
 * only its known fields.
 */
export function decodeActionEventMessage(value: unknown, path = "$"): ActionEventMessage {
  const object = readObject(value, path);
  return {
    type: readLiteral(object["type"], `${path}.type`, "event.action"),
    actionId: readString(object["actionId"], `${path}.actionId`),
    clip: decodeClip(object["clip"], `${path}.clip`),
  };
}

/**
 * Something went wrong in the helper, or a host request failed. The message
 * never holds clipboard content.
 */
export interface ErrorEventMessage {
  /** Message type. */
  type: "event.error";
  /** What kind of error this is. */
  code: ErrorCode;
  /** A short description for logs. Never holds clipboard content. */
  message: string;
  /**
   * The id of the failed request. Absent when the error is not the answer
   * to a request.
   */
  replyTo?: string;
}

/**
 * Checks that `value` is a valid ErrorEventMessage and returns a copy with
 * only its known fields.
 */
export function decodeErrorEventMessage(value: unknown, path = "$"): ErrorEventMessage {
  const object = readObject(value, path);
  return {
    type: readLiteral(object["type"], `${path}.type`, "event.error"),
    code: decodeErrorCode(object["code"], `${path}.code`),
    message: readString(object["message"], `${path}.message`),
    ...(object["replyTo"] == null
      ? {}
      : { replyTo: readString(object["replyTo"], `${path}.replyTo`) }),
  };
}

/**
 * The user clicked the host's button to give Tote clipboard access (the
 * onboarding screen shown when status.pasteboardAccess.state is
 * needsAccess). Send it only on that click, never on a timer. If Tote is
 * not yet listed in System Settings > Privacy & Security > Paste from Other
 * Apps, the helper reads the clipboard once so macOS shows its alert and
 * lists Tote there; the read is thrown away. The helper answers with
 * pasteboard.access whose replyTo is this id. The answer can take up to
 * about a minute while the macOS alert is open.
 */
export interface PasteboardRequestAccessMessage {
  /** Message type. */
  type: "pasteboard.requestAccess";
  /** Request id chosen by the host, unique while the request is open. */
  id: string;
}

/**
 * Checks that `value` is a valid PasteboardRequestAccessMessage and returns
 * a copy with only its known fields.
 */
export function decodePasteboardRequestAccessMessage(value: unknown, path = "$"): PasteboardRequestAccessMessage {
  const object = readObject(value, path);
  return {
    type: readLiteral(object["type"], `${path}.type`, "pasteboard.requestAccess"),
    id: readString(object["id"], `${path}.id`),
  };
}

/**
 * The answer to pasteboard.requestAccess: what the helper did, and the
 * access state after it.
 */
export interface PasteboardAccessMessage {
  /** Message type. */
  type: "pasteboard.access";
  /** The id of the request this answers. */
  replyTo: string;
  /** What the helper did. */
  result: PasteboardRequestResult;
  /**
   * The access state after the request. If it is not allowed, the host
   * sends the user to System Settings > Privacy & Security > Paste from
   * Other Apps to pick Always Allow.
   */
  pasteboardAccess: PasteboardAccess;
}

/**
 * Checks that `value` is a valid PasteboardAccessMessage and returns a copy
 * with only its known fields.
 */
export function decodePasteboardAccessMessage(value: unknown, path = "$"): PasteboardAccessMessage {
  const object = readObject(value, path);
  return {
    type: readLiteral(object["type"], `${path}.type`, "pasteboard.access"),
    replyTo: readString(object["replyTo"], `${path}.replyTo`),
    result: decodePasteboardRequestResult(object["result"], `${path}.result`),
    pasteboardAccess: decodePasteboardAccess(object["pasteboardAccess"], `${path}.pasteboardAccess`),
  };
}

/**
 * What pasteboard.requestAccess did. asked: Tote was not listed in System
 * Settings, so the helper read the clipboard once (macOS showed its alert
 * and now lists Tote). alreadyListed: Tote is already listed, nothing was
 * read; the user changes the choice in System Settings. nothingToRead: the
 * clipboard is empty or holds only content Tote never reads (for example a
 * password), so nothing was read; the host asks the user to copy some plain
 * text and try again.
 */
export type PasteboardRequestResult =
  | "asked"
  | "alreadyListed"
  | "nothingToRead";

/** Every PasteboardRequestResult, in schema order. */
export const pasteboardRequestResultValues: readonly PasteboardRequestResult[] = ["asked", "alreadyListed", "nothingToRead"];

/** Checks that `value` is a valid PasteboardRequestResult. */
export function decodePasteboardRequestResult(value: unknown, path = "$"): PasteboardRequestResult {
  return readEnum(value, path, pasteboardRequestResultValues);
}

/**
 * Whether macOS lets Tote read copies in the background (clipboard
 * privacy), and what not reading has cost. No macOS enforces clipboard
 * privacy yet, so today the state is always allowed.
 */
export interface PasteboardAccess {
  /** The access state now. */
  state: PasteboardAccessState;
  /**
   * Copies the helper saw but did not read because access was not allowed,
   * since it started. Not reset when access comes back, so the host can say
   * how many copies were lost.
   */
  copiesNotSaved: number;
}

/**
 * Checks that `value` is a valid PasteboardAccess and returns a copy with
 * only its known fields.
 */
export function decodePasteboardAccess(value: unknown, path = "$"): PasteboardAccess {
  const object = readObject(value, path);
  return {
    state: decodePasteboardAccessState(object["state"], `${path}.state`),
    copiesNotSaved: readInteger(object["copiesNotSaved"], `${path}.copiesNotSaved`),
  };
}

/**
 * allowed: copies are read and stored (Always Allow, or a macOS that does
 * not enforce clipboard privacy). needsAccess: copies are not read; macOS
 * would ask on every copy, so the user must pick Always Allow in System
 * Settings > Privacy & Security > Paste from Other Apps. denied: the user
 * picked Always Deny there; copies are not read.
 */
export type PasteboardAccessState = "allowed" | "needsAccess" | "denied";

/** Every PasteboardAccessState, in schema order. */
export const pasteboardAccessStateValues: readonly PasteboardAccessState[] = ["allowed", "needsAccess", "denied"];

/** Checks that `value` is a valid PasteboardAccessState. */
export function decodePasteboardAccessState(value: unknown, path = "$"): PasteboardAccessState {
  return readEnum(value, path, pasteboardAccessStateValues);
}

/** The kind of an error event. */
export type ErrorCode = "badMessage" | "badSettings" | "internal";

/** Every ErrorCode, in schema order. */
export const errorCodeValues: readonly ErrorCode[] = ["badMessage", "badSettings", "internal"];

/** Checks that `value` is a valid ErrorCode. */
export function decodeErrorCode(value: unknown, path = "$"): ErrorCode {
  return readEnum(value, path, errorCodeValues);
}

/**
 * Everything the host can configure. The host stores these and sends them
 * complete with settings.set.
 */
export interface Settings {
  /** Capture is paused: copies made while paused are not stored. */
  paused: boolean;
  /** How long clips are kept. Pinned and favourite clips are kept forever. */
  retention: Retention;
  /**
   * The largest copy that is stored, in MB, from 1 to 250. Absent: no
   * limit.
   */
  maxItemSizeMB?: number;
  /** Bundle ids of apps whose copies are never stored. */
  ignoredApps: string[];
  /**
   * Pasteboard types (UTIs) that are never stored, on top of the built-in
   * list.
   */
  skippedTypes: string[];
  /**
   * Tote's own secret checks: copies, drops and text capture whose text
   * looks like a card number, a private key, an API key or token, or a .env
   * password are not stored. Absent or true: on. False: off. Copies an app
   * marks private (concealed, transient or auto-generated types) and
   * password manager copies are never stored, whatever this says.
   */
  skipSecrets?: boolean;
  /** What a click on a card does. */
  clickAction: ClickAction;
  /**
   * Per-screen choice of notch, pill or off. A screen that is not listed
   * shows the notch if it has one, else the pill.
   */
  screens: ScreenSetting[];
  /**
   * Tote's global shortcuts. Absent: the defaults (Cmd+Shift+V opens the
   * notch, Ctrl+Cmd+1 to 0 paste the last 10 clips).
   */
  shortcuts?: Shortcuts;
  /**
   * Save each screenshot macOS writes to its screenshot folder as a clip.
   * Absent or true: on (the default). The helper then reads that folder
   * once at its first settings, so the macOS prompt for it (often the
   * Desktop) shows at start; status.screenshotAccess tells the host the
   * answer. False: off, and the helper never reads that folder. Screenshots
   * copied to the clipboard are captured either way.
   */
  screenshotHistory?: boolean;
  /**
   * The host's look for the notch (DESIGN.md decision 25). Absent: Tote's
   * own look.
   */
  theme?: Theme;
}

/**
 * Checks that `value` is a valid Settings and returns a copy with only its
 * known fields.
 */
export function decodeSettings(value: unknown, path = "$"): Settings {
  const object = readObject(value, path);
  return {
    paused: readBoolean(object["paused"], `${path}.paused`),
    retention: decodeRetention(object["retention"], `${path}.retention`),
    ...(object["maxItemSizeMB"] == null
      ? {}
      : { maxItemSizeMB: readInteger(object["maxItemSizeMB"], `${path}.maxItemSizeMB`) }),
    ignoredApps: readArray(object["ignoredApps"], `${path}.ignoredApps`, readString),
    skippedTypes: readArray(object["skippedTypes"], `${path}.skippedTypes`, readString),
    ...(object["skipSecrets"] == null
      ? {}
      : { skipSecrets: readBoolean(object["skipSecrets"], `${path}.skipSecrets`) }),
    clickAction: decodeClickAction(object["clickAction"], `${path}.clickAction`),
    screens: readArray(object["screens"], `${path}.screens`, decodeScreenSetting),
    ...(object["shortcuts"] == null
      ? {}
      : { shortcuts: decodeShortcuts(object["shortcuts"], `${path}.shortcuts`) }),
    ...(object["screenshotHistory"] == null
      ? {}
      : { screenshotHistory: readBoolean(object["screenshotHistory"], `${path}.screenshotHistory`) }),
    ...(object["theme"] == null
      ? {}
      : { theme: decodeTheme(object["theme"], `${path}.theme`) }),
  };
}

/**
 * Tote's global shortcuts. They need no macOS permission. A shortcut that
 * is absent here is off, so {} turns both off. Each one must hold command,
 * control or option; the helper refuses other settings with badSettings.
 */
export interface Shortcuts {
  /** Opens the notch from any app. Absent: off. */
  openNotch?: Hotkey;
  /**
   * Pastes one of the last 10 clips with no window: the modifiers with 1
   * paste the newest clip, 2 the one before, up to 9, and 0 the tenth.
   * Absent: off.
   */
  pasteRecent?: DigitHotkeys;
}

/**
 * Checks that `value` is a valid Shortcuts and returns a copy with only its
 * known fields.
 */
export function decodeShortcuts(value: unknown, path = "$"): Shortcuts {
  const object = readObject(value, path);
  return {
    ...(object["openNotch"] == null
      ? {}
      : { openNotch: decodeHotkey(object["openNotch"], `${path}.openNotch`) }),
    ...(object["pasteRecent"] == null
      ? {}
      : { pasteRecent: decodeDigitHotkeys(object["pasteRecent"], `${path}.pasteRecent`) }),
  };
}

/**
 * The host's look, so the notch fits the host app. Each field that is
 * absent keeps Tote's own value. The helper refuses a theme that breaks a
 * rule below with badSettings.
 */
export interface Theme {
  /**
   * The accent colour (the selected card's outline, buttons), as #rrggbb in
   * sRGB, for example #3b82f6.
   */
  accent?: string;
  /**
   * The family name of a font installed on the Mac, for example Avenir
   * Next. Code stays in the system monospaced font. A font that is not
   * installed falls back to the system font. Not empty, at most 100
   * characters.
   */
  fontFamily?: string;
  /** The corner radius of cards, in points, from 0 to 32. */
  cornerRadius?: number;
}

/**
 * Checks that `value` is a valid Theme and returns a copy with only its
 * known fields.
 */
export function decodeTheme(value: unknown, path = "$"): Theme {
  const object = readObject(value, path);
  return {
    ...(object["accent"] == null
      ? {}
      : { accent: readString(object["accent"], `${path}.accent`) }),
    ...(object["fontFamily"] == null
      ? {}
      : { fontFamily: readString(object["fontFamily"], `${path}.fontFamily`) }),
    ...(object["cornerRadius"] == null
      ? {}
      : { cornerRadius: readInteger(object["cornerRadius"], `${path}.cornerRadius`) }),
  };
}

/**
 * A key with modifier keys, for example Ctrl+Cmd+V. Keys are named by their
 * place on a US keyboard.
 */
export interface Hotkey {
  /** The key. */
  key: HotkeyKey;
  /** The modifier keys held with it. Order and repeats do not matter. */
  modifiers: HotkeyModifier[];
}

/**
 * Checks that `value` is a valid Hotkey and returns a copy with only its
 * known fields.
 */
export function decodeHotkey(value: unknown, path = "$"): Hotkey {
  const object = readObject(value, path);
  return {
    key: decodeHotkeyKey(object["key"], `${path}.key`),
    modifiers: readArray(object["modifiers"], `${path}.modifiers`, decodeHotkeyModifier),
  };
}

/** The digit keys 1 to 9 and 0, each with the same modifier keys. */
export interface DigitHotkeys {
  /** The modifier keys held with a digit. Order and repeats do not matter. */
  modifiers: HotkeyModifier[];
}

/**
 * Checks that `value` is a valid DigitHotkeys and returns a copy with only
 * its known fields.
 */
export function decodeDigitHotkeys(value: unknown, path = "$"): DigitHotkeys {
  const object = readObject(value, path);
  return {
    modifiers: readArray(object["modifiers"], `${path}.modifiers`, decodeHotkeyModifier),
  };
}

/**
 * A key that a shortcut can use: a letter, by its place on a US keyboard.
 * Digits are left out: they belong to pasteRecent.
 */
export type HotkeyKey =
  | "a"
  | "b"
  | "c"
  | "d"
  | "e"
  | "f"
  | "g"
  | "h"
  | "i"
  | "j"
  | "k"
  | "l"
  | "m"
  | "n"
  | "o"
  | "p"
  | "q"
  | "r"
  | "s"
  | "t"
  | "u"
  | "v"
  | "w"
  | "x"
  | "y"
  | "z";

/** Every HotkeyKey, in schema order. */
export const hotkeyKeyValues: readonly HotkeyKey[] = ["a", "b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "l", "m", "n", "o", "p", "q", "r", "s", "t", "u", "v", "w", "x", "y", "z"];

/** Checks that `value` is a valid HotkeyKey. */
export function decodeHotkeyKey(value: unknown, path = "$"): HotkeyKey {
  return readEnum(value, path, hotkeyKeyValues);
}

/** A modifier key. */
export type HotkeyModifier = "command" | "control" | "option" | "shift";

/** Every HotkeyModifier, in schema order. */
export const hotkeyModifierValues: readonly HotkeyModifier[] = ["command", "control", "option", "shift"];

/** Checks that `value` is a valid HotkeyModifier. */
export function decodeHotkeyModifier(value: unknown, path = "$"): HotkeyModifier {
  return readEnum(value, path, hotkeyModifierValues);
}

/** How Tote shows on one screen. */
export interface ScreenSetting {
  /**
   * The screen's display UUID (CGDisplayCreateUUIDFromDisplayID), which
   * stays the same across restarts and reconnects.
   */
  screenId: string;
  /** How Tote shows on this screen. */
  mode: NotchMode;
}

/**
 * Checks that `value` is a valid ScreenSetting and returns a copy with only
 * its known fields.
 */
export function decodeScreenSetting(value: unknown, path = "$"): ScreenSetting {
  const object = readObject(value, path);
  return {
    screenId: readString(object["screenId"], `${path}.screenId`),
    mode: decodeNotchMode(object["mode"], `${path}.mode`),
  };
}

/**
 * How Tote shows on a screen: grown out of the notch, as a floating pill at
 * the top middle, or not at all.
 */
export type NotchMode = "notch" | "pill" | "off";

/** Every NotchMode, in schema order. */
export const notchModeValues: readonly NotchMode[] = ["notch", "pill", "off"];

/** Checks that `value` is a valid NotchMode. */
export function decodeNotchMode(value: unknown, path = "$"): NotchMode {
  return readEnum(value, path, notchModeValues);
}

/** How long clips are kept: 7, 15, 30 or 90 days, or forever. */
export type Retention = "days7" | "days15" | "days30" | "days90" | "forever";

/** Every Retention, in schema order. */
export const retentionValues: readonly Retention[] = ["days7", "days15", "days30", "days90", "forever"];

/** Checks that `value` is a valid Retention. */
export function decodeRetention(value: unknown, path = "$"): Retention {
  return readEnum(value, path, retentionValues);
}

/**
 * What a click on a card does: paste it into the app in front, or copy it
 * to the clipboard.
 */
export type ClickAction = "paste" | "copy";

/** Every ClickAction, in schema order. */
export const clickActionValues: readonly ClickAction[] = ["paste", "copy"];

/** Checks that `value` is a valid ClickAction. */
export function decodeClickAction(value: unknown, path = "$"): ClickAction {
  return readEnum(value, path, clickActionValues);
}

/** What the host shows about the helper: permissions and counts. */
export interface Status {
  /**
   * True once the user asked Tote to paste and it could only copy, because
   * Accessibility is not granted; false again once it is granted. The host
   * can then point the user to the Grant button. Absent when the helper
   * does not paste (for example --headless).
   */
  needsAccessibility?: boolean;
  /**
   * Whether each global shortcut works. Absent when the helper registers
   * none (for example --headless).
   */
  shortcuts?: ShortcutsStatus;
  /** Number of clips in the history. */
  clipCount: number;
  /** The macOS permissions Tote can use. */
  permissions: Permissions;
  /**
   * Clipboard privacy: whether the helper may read copies, and how many it
   * could not. Absent when the helper does not watch the clipboard (for
   * example --headless).
   */
  pasteboardAccess?: PasteboardAccess;
  /**
   * Screenshot history: whether macOS lets the helper read the screenshot
   * folder. Absent when the helper has no screenshot history (for example
   * --headless).
   */
  screenshotAccess?: ScreenshotAccess;
}

/**
 * Checks that `value` is a valid Status and returns a copy with only its
 * known fields.
 */
export function decodeStatus(value: unknown, path = "$"): Status {
  const object = readObject(value, path);
  return {
    ...(object["needsAccessibility"] == null
      ? {}
      : { needsAccessibility: readBoolean(object["needsAccessibility"], `${path}.needsAccessibility`) }),
    ...(object["shortcuts"] == null
      ? {}
      : { shortcuts: decodeShortcutsStatus(object["shortcuts"], `${path}.shortcuts`) }),
    clipCount: readInteger(object["clipCount"], `${path}.clipCount`),
    permissions: decodePermissions(object["permissions"], `${path}.permissions`),
    ...(object["pasteboardAccess"] == null
      ? {}
      : { pasteboardAccess: decodePasteboardAccess(object["pasteboardAccess"], `${path}.pasteboardAccess`) }),
    ...(object["screenshotAccess"] == null
      ? {}
      : { screenshotAccess: decodeScreenshotAccess(object["screenshotAccess"], `${path}.screenshotAccess`) }),
  };
}

/**
 * Whether macOS lets Tote read the folder macOS saves screenshots to (often
 * the Desktop, which macOS guards). When the state is denied, the host can
 * show for example "Screenshot history needs access to Desktop" and send
 * the user to System Settings > Privacy & Security > Files and Folders. A
 * later grant clears the denied state the next time the helper reads the
 * folder: when screenshot history is turned off and on, when the helper
 * starts again, or when the host sends settings again (while denied, at
 * most once every 10 minutes).
 */
export interface ScreenshotAccess {
  /** The access state now. */
  state: ScreenshotAccessState;
  /**
   * The screenshot folder, as an absolute path (for example
   * /Users/me/Desktop). It holds the user's account name: show it, but
   * never send it in telemetry or crash reports. Absent when the state is
   * notNeeded, or while the helper is still finding the folder.
   */
  folder?: string;
}

/**
 * Checks that `value` is a valid ScreenshotAccess and returns a copy with
 * only its known fields.
 */
export function decodeScreenshotAccess(value: unknown, path = "$"): ScreenshotAccess {
  const object = readObject(value, path);
  return {
    state: decodeScreenshotAccessState(object["state"], `${path}.state`),
    ...(object["folder"] == null
      ? {}
      : { folder: readString(object["folder"], `${path}.folder`) }),
  };
}

/**
 * notNeeded: screenshot history is off, or the host's first settings have
 * not come yet; the helper does not read the folder. notAsked: history is
 * on and the helper has no answer yet (the macOS prompt may be open, or the
 * folder could not be read for a reason that is not a denial). granted: the
 * helper can read the folder and stores new screenshots. denied: macOS
 * refused; no screenshots are stored and the helper does not ask again on
 * its own.
 */
export type ScreenshotAccessState =
  | "notNeeded"
  | "notAsked"
  | "granted"
  | "denied";

/** Every ScreenshotAccessState, in schema order. */
export const screenshotAccessStateValues: readonly ScreenshotAccessState[] = ["notNeeded", "notAsked", "granted", "denied"];

/** Checks that `value` is a valid ScreenshotAccessState. */
export function decodeScreenshotAccessState(value: unknown, path = "$"): ScreenshotAccessState {
  return readEnum(value, path, screenshotAccessStateValues);
}

/** The state of each macOS permission Tote can use. */
export interface Permissions {
  /** Needed to paste into another app. Without it, Enter copies instead. */
  accessibility: PermissionState;
  /** Needed for text capture. */
  screenRecording: PermissionState;
}

/**
 * Checks that `value` is a valid Permissions and returns a copy with only
 * its known fields.
 */
export function decodePermissions(value: unknown, path = "$"): Permissions {
  const object = readObject(value, path);
  return {
    accessibility: decodePermissionState(object["accessibility"], `${path}.accessibility`),
    screenRecording: decodePermissionState(object["screenRecording"], `${path}.screenRecording`),
  };
}

/** Whether each of Tote's global shortcuts works. */
export interface ShortcutsStatus {
  /** The shortcut that opens the notch. */
  openNotch: ShortcutState;
  /**
   * The digit shortcuts that paste the last 10 clips. clash when at least
   * one digit is taken; the others still work.
   */
  pasteRecent: ShortcutState;
}

/**
 * Checks that `value` is a valid ShortcutsStatus and returns a copy with
 * only its known fields.
 */
export function decodeShortcutsStatus(value: unknown, path = "$"): ShortcutsStatus {
  const object = readObject(value, path);
  return {
    openNotch: decodeShortcutState(object["openNotch"], `${path}.openNotch`),
    pasteRecent: decodeShortcutState(object["pasteRecent"], `${path}.pasteRecent`),
  };
}

/**
 * on: the shortcut works. off: the settings turn it off. clash: another app
 * already uses this key combination, so Tote's shortcut does nothing; the
 * host asks the user to pick another one.
 */
export type ShortcutState = "on" | "off" | "clash";

/** Every ShortcutState, in schema order. */
export const shortcutStateValues: readonly ShortcutState[] = ["on", "off", "clash"];

/** Checks that `value` is a valid ShortcutState. */
export function decodeShortcutState(value: unknown, path = "$"): ShortcutState {
  return readEnum(value, path, shortcutStateValues);
}

/** Whether a macOS permission is granted. */
export type PermissionState = "granted" | "notGranted";

/** Every PermissionState, in schema order. */
export const permissionStateValues: readonly PermissionState[] = ["granted", "notGranted"];

/** Checks that `value` is a valid PermissionState. */
export function decodePermissionState(value: unknown, path = "$"): PermissionState {
  return readEnum(value, path, permissionStateValues);
}

/**
 * A clip as the host sees it. Images and files go by path; text may be cut
 * short.
 */
export interface Clip {
  /** The clip's id in the helper's store. */
  id: string;
  /** What the clip holds. */
  kind: ClipKind;
  /**
   * The clip's plain text, if it has any, at most 16384 UTF-16 code units
   * (AGENTS.md rule 4). The helper cuts longer text before it sends the
   * clip.
   */
  text?: string;
  /**
   * Absolute paths of the clip's image or files. An image is one file the
   * helper writes under <dataDir>/exports/ with the extension of its type
   * (kept about a day); files are the paths that were copied. Empty for
   * text-only clips.
   */
  paths: string[];
  /** Bundle id of the app the clip was copied from, if known. */
  sourceApp?: string;
  /**
   * The auto-tags Tote found in the clip's content, in ClipTag order.
   * Empty: none. Absent from a helper older than this field.
   */
  tags?: ClipTag[];
}

/**
 * Checks that `value` is a valid Clip and returns a copy with only its
 * known fields.
 */
export function decodeClip(value: unknown, path = "$"): Clip {
  const object = readObject(value, path);
  return {
    id: readString(object["id"], `${path}.id`),
    kind: decodeClipKind(object["kind"], `${path}.kind`),
    ...(object["text"] == null
      ? {}
      : { text: readString(object["text"], `${path}.text`, 16384) }),
    paths: readArray(object["paths"], `${path}.paths`, readString),
    ...(object["sourceApp"] == null
      ? {}
      : { sourceApp: readString(object["sourceApp"], `${path}.sourceApp`) }),
    ...(object["tags"] == null
      ? {}
      : { tags: readArray(object["tags"], `${path}.tags`, decodeClipTag) }),
  };
}

/**
 * An auto-tag, computed from a clip's content when it is copied (DESIGN.md
 * decisions 4 and 7): error (an error message), stackTrace, terminalOutput
 * (a shell prompt or command output), json, url, color, code. A clip can
 * have several, for example a stack trace has error and stackTrace.
 */
export type ClipTag =
  | "error"
  | "stackTrace"
  | "terminalOutput"
  | "json"
  | "url"
  | "color"
  | "code";

/** Every ClipTag, in schema order. */
export const clipTagValues: readonly ClipTag[] = ["error", "stackTrace", "terminalOutput", "json", "url", "color", "code"];

/** Checks that `value` is a valid ClipTag. */
export function decodeClipTag(value: unknown, path = "$"): ClipTag {
  return readEnum(value, path, clipTagValues);
}

/** What a clip holds. */
export type ClipKind =
  | "text"
  | "link"
  | "image"
  | "file"
  | "color"
  | "code"
  | "json";

/** Every ClipKind, in schema order. */
export const clipKindValues: readonly ClipKind[] = ["text", "link", "image", "file", "color", "code", "json"];

/** Checks that `value` is a valid ClipKind. */
export function decodeClipKind(value: unknown, path = "$"): ClipKind {
  return readEnum(value, path, clipKindValues);
}

/**
 * Thrown by the decode functions when a value does not match the schema.
 * The message names the path of the bad field and the kind of value found,
 * never the value itself: values can be clipboard content, and errors end
 * up in logs (AGENTS.md, rule 7).
 */
export class ProtocolDecodeError extends Error {
  override name = "ProtocolDecodeError";
  /** Where the bad field is, for example "$.status.clipCount". */
  readonly path: string;

  /** `found` describes the kind of value found, never the value itself. */
  constructor(path: string, expected: string, found: string) {
    super(`${path}: expected ${expected}, found ${found}`);
    this.path = path;
  }
}

function kindOf(value: unknown): string {
  if (value === undefined) return "nothing";
  if (value === null) return "null";
  if (Array.isArray(value)) return "an array";
  if (typeof value === "number" && !Number.isSafeInteger(value)) return "a non-integer number";
  return `a ${typeof value}`;
}

function fail(path: string, expected: string, found: unknown): never {
  throw new ProtocolDecodeError(path, expected, kindOf(found));
}

function readObject(value: unknown, path: string): Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    return fail(path, "an object", value);
  }
  return value as Record<string, unknown>;
}

/** maxLength counts UTF-16 code units (`length`), the same unit Swift's `utf16.count` checks. */
function readString(value: unknown, path: string, maxLength?: number): string {
  if (typeof value !== "string") return fail(path, "a string", value);
  if (maxLength !== undefined && value.length > maxLength) {
    throw new ProtocolDecodeError(path, `at most ${maxLength} UTF-16 code units`, "a longer string");
  }
  return value;
}

/** Integers beyond 2^53 cannot cross JSON into JavaScript exactly, so they are refused. */
function readInteger(value: unknown, path: string): number {
  return typeof value === "number" && Number.isSafeInteger(value) ? value : fail(path, "an integer", value);
}

function readBoolean(value: unknown, path: string): boolean {
  return typeof value === "boolean" ? value : fail(path, "a boolean", value);
}

function readArray<T>(value: unknown, path: string, item: (value: unknown, path: string) => T): T[] {
  if (!Array.isArray(value)) return fail(path, "an array", value);
  return value.map((element: unknown, index) => item(element, `${path}[${index}]`));
}

function readLiteral<T extends string>(value: unknown, path: string, literal: T): T {
  return value === literal ? literal : fail(path, JSON.stringify(literal), value);
}

function readEnum<T extends string>(value: unknown, path: string, values: readonly T[]): T {
  const found = values.find((candidate) => candidate === value);
  return found ?? fail(path, `one of ${values.join(", ")}`, value);
}

// The client behind startTote. It starts, stops and restarts the helper,
// sends settings, reads status and relays events (AGENTS.md rule 8). It holds
// no clipboard logic: every decision about clips lives in the helper.
import { spawn, type ChildProcess } from "node:child_process";
import path from "node:path";

import {
  DefaultCategoriesError,
  checkDefaultCategories,
} from "./default-categories.ts";
import { LineReader, type LineItem } from "./lines.ts";
import {
  PROTOCOL_VERSION,
  ProtocolDecodeError,
  decodeHelperMessage,
  decodeHostAction,
  decodeSettings,
  type Clip,
  type DefaultCategory,
  type ErrorCode,
  type HelperMessage,
  type HostAction,
  type HostMessage,
  type PasteboardAccess,
  type PasteboardRequestResult,
  type Settings,
  type Status,
} from "./protocol.generated.ts";

export interface StartToteOptions {
  /**
   * Absolute path to `ToteHelper.app` (its `Contents/MacOS/ToteHelper` is
   * run) or to the helper executable itself.
   */
  helperPath: string;
  /** Absolute path of the folder where the helper keeps its data. */
  dataDir: string;
  /**
   * The host's saved settings. Sent after every start, so a restarted
   * helper keeps them. The helper captures nothing until the first settings
   * arrive (a host may have saved `paused: true`). Absent: no capture until
   * the first `setSettings`.
   */
  settings?: Settings;
  /**
   * Commands the notch offers on clips, for example
   * `{ id: "send-to-chat", label: "Send to chat", types: ["any"] }`. When the
   * user picks one, the "action" event carries the clip. The action with id
   * "quick-note" also runs from the notch's quick note button; without one,
   * that button is hidden. Sent after every start, before the settings.
   * The helper refuses a list with an empty or repeated id, an id over 100
   * characters, a blank label, a label over 40 characters, a symbol over 100
   * characters or more than 12 actions; that is reported through
   * `on("error")` with code "badMessage", and the notch keeps the actions it
   * had (none after a start).
   *
   * `cardButton: true` with an SF Symbol name in `symbol` also shows the
   * action as a button on each card it applies to, while the card is
   * hovered. A card shows at most 2: the first marked actions for its kind
   * whose symbol the Mac has. A click sends the same "action" event as the
   * menu, and the notch closes. Every action stays in the card's menu.
   */
  actions?: readonly HostAction[];
  /**
   * Categories that fit the host, for example
   * `{ id: "prompts", name: "Prompts", color: "purple" }`. Sent after every
   * start, after the actions and before the settings. Tote adds a default
   * the first time it sees its id, after the user's own categories, and
   * records the id in its history; from then on it is the user's: a
   * rename, recolour or delete is never undone, and a later change to the
   * default's name or colour here changes nothing. A default whose name a
   * category already has (case aside) is recorded and not added twice. A
   * default left out of a later list stays, with its clips. Keep each id
   * the same in every release, or the default is added again.
   *
   * `startTote` throws a `ToteError` with code "badOptions" for more than
   * 12 defaults, an empty or repeated id, an id over 100 characters, a
   * name with no text, a name over 32 characters (runs of white space
   * count as one space, blank ends not at all), two names that differ only
   * in case, or a colour that is not one of `CategoryColor`.
   */
  defaultCategories?: readonly DefaultCategory[];
}

/**
 * - starting: the helper is starting for the first time.
 * - running: the helper said hello and speaks our protocol version.
 * - restarting: the helper exited or failed to start; it is started again
 *   after a back-off delay.
 * - stopped: `stop()` was called, or the helper speaks another protocol
 *   version. Nothing restarts it.
 */
export type ToteState = "starting" | "running" | "restarting" | "stopped";

export interface ToteStatus {
  state: ToteState;
  /** The helper's last reported status; null while it is not running. */
  helper: Status | null;
}

/**
 * The user picked a host action on a clip. This is the only way a clip
 * reaches the host. Files and images arrive as paths (an image as a file the
 * helper writes under `<dataDir>/exports/`, kept about a day); text is cut to
 * 16384 UTF-16 units.
 */
export interface ActionEvent {
  id: string;
  clip: Clip;
}

/**
 * Error codes: the helper's own (`ErrorCode` in the protocol), plus the
 * client's:
 * - helperExited: the helper exited without `stop()`; it is restarted.
 * - helperFailedToStart: the helper could not be started; it is retried.
 * - helperTimedOut: the helper sent no hello in time; it is killed and
 *   restarted.
 * - protocolMismatch: the helper speaks another protocol version; it is
 *   stopped. Ship a helper and client from the same release.
 * - badHelperOutput: the helper wrote a line that is not a protocol message.
 * - timedOut: a request got no answer in time.
 * - stopped: the request was made after, or cut short by, `stop()`.
 * - badOptions: `startTote` was called with options it cannot use (for
 *   example actions that do not match the schema).
 */
export type ToteErrorCode =
  | ErrorCode
  | "helperExited"
  | "helperFailedToStart"
  | "helperTimedOut"
  | "protocolMismatch"
  | "badHelperOutput"
  | "timedOut"
  | "stopped"
  | "badOptions";

/** An error event. `message` is for logs and never holds clipboard content. */
export interface ToteErrorEvent {
  code: ToteErrorCode;
  message: string;
}

/** What `requestPasteboardAccess` resolves with. */
export interface PasteboardAccessAnswer {
  /** What the helper did (see `PasteboardRequestResult`). */
  result: PasteboardRequestResult;
  /** The access state after the request. */
  pasteboardAccess: PasteboardAccess;
}

export interface ToteEvents {
  action: ActionEvent;
  error: ToteErrorEvent;
  status: ToteStatus;
}

export interface Tote {
  /** The latest status, without asking the helper. */
  status(): ToteStatus;
  /** The settings in force in the helper. */
  getSettings(): Promise<Settings>;
  /**
   * Replaces all settings. Resolves with the settings now in force. The
   * client keeps them and sends them again after every restart.
   *
   * Rejects at once with `badSettings` when the settings do not match the
   * schema. Settings that match it can still be refused by the helper with
   * `badSettings` (for example `maxItemSizeMB` outside 1 to 250, or a
   * shortcut with no command, control or option key). Then the helper
   * keeps the settings it had, and so does the client.
   */
  setSettings(settings: Settings): Promise<Settings>;
  /**
   * Call only when the user clicks the host's "give clipboard access"
   * button, shown while `status().helper?.pasteboardAccess?.state` is
   * "needsAccess". If macOS does not list Tote yet under System Settings >
   * Privacy & Security > Paste from Other Apps, the helper reads the
   * clipboard once so macOS shows its alert and lists it there; then the
   * user picks Always Allow. Can take up to about a minute while the alert
   * is open. Rejects with code "internal" when the helper does not watch the
   * clipboard.
   */
  requestPasteboardAccess(): Promise<PasteboardAccessAnswer>;
  /**
   * Call when the user clicks Clear history in the host's settings. The
   * helper deletes every clip that is not pinned or favourite, and the
   * copies of sent images under `<dataDir>/exports/` and any damaged
   * history file kept in `<dataDir>/damaged/`. Resolves with the
   * number of clips deleted; a status with the new `clipCount` follows.
   * Rejects with code "internal" when the helper has no history open or the
   * delete failed.
   */
  clearHistory(): Promise<number>;
  /**
   * Adds a listener; returns a function that removes it. "error" is a plain
   * event here: with no listener, errors are dropped, never thrown.
   */
  on<E extends keyof ToteEvents>(
    event: E,
    listener: (value: ToteEvents[E]) => void,
  ): () => void;
  /**
   * Stops the helper: closes its stdin (it exits on its own), then SIGTERM,
   * then SIGKILL. Resolves once it has exited. Calling it again returns the
   * same promise.
   */
  stop(): Promise<void>;
}

/** A rejected request, or an error thrown by `startTote`. */
export class ToteError extends Error {
  override name = "ToteError";
  readonly code: ToteErrorCode;

  constructor(code: ToteErrorCode, message: string) {
    super(message);
    this.code = code;
  }
}

/** Time limits. Internal: tests shorten them; hosts get the defaults. */
export interface Timing {
  /** Wait before each restart in a row; the last value repeats. */
  backoffMs: readonly number[];
  /** A helper that ran this long before it exited restarts with the first delay. */
  stableMs: number;
  helloTimeoutMs: number;
  /** Counted from the call, including any wait for a restart. */
  requestTimeoutMs: number;
  /**
   * The same for `requestPasteboardAccess`, whose answer waits for the user
   * to answer the macOS alert (which gives up after about 60 s).
   */
  pasteboardRequestTimeoutMs: number;
  /** Wait after closing stdin before SIGTERM, and after SIGTERM before SIGKILL. */
  stopGraceMs: number;
}

export const defaultTiming: Timing = {
  backoffMs: [500, 1000, 2000, 4000, 8000, 16000, 30000],
  stableMs: 30000,
  helloTimeoutMs: 10000,
  requestTimeoutMs: 10000,
  pasteboardRequestTimeoutMs: 90000,
  stopGraceMs: 2000,
};

/**
 * Helper lines are small (clip text is capped at 16384 UTF-16 units, about
 * 48 KB in UTF-8); 1 MiB stops a runaway line without cutting a real one.
 */
const maxLineBytes = 1 << 20;

/** The value each helper answer type carries to the awaiting request. */
interface AnswerValues {
  settings: Settings;
  actions: HostAction[];
  defaultCategories: string[];
  "pasteboard.access": PasteboardAccessAnswer;
  "history.cleared": number;
}

/** A helper answer to a host request, by the message type it came in. */
type Answer = {
  [K in keyof AnswerValues]: { type: K; value: AnswerValues[K] };
}[keyof AnswerValues];

interface Pending {
  message: HostMessage;
  /** The answer type this request takes; any other one is a helper bug. */
  expects: Answer["type"];
  sent: boolean;
  /** A settings.set the client sends after a restart; nobody awaits it. */
  internal: boolean;
  // Method syntax: each request's resolve takes only its own answer's value,
  // which `expects` guarantees before it is called.
  resolve(value: Answer["value"]): void;
  reject: (error: ToteError) => void;
  timer: NodeJS.Timeout | undefined;
}

/** One helper process, from spawn to exit. */
interface Run {
  child: ChildProcess;
  lines: LineReader;
  helloSeen: boolean;
  helloAt: number | undefined;
  helloTimer: NodeJS.Timeout | undefined;
  exited: Promise<void>;
  done: boolean;
}

export function startToteWith(options: StartToteOptions, timing: Timing): Tote {
  if (!path.isAbsolute(options.dataDir))
    throw new ToteError("badOptions", "dataDir must be an absolute path");
  if (!path.isAbsolute(options.helperPath))
    throw new ToteError("badOptions", "helperPath must be an absolute path");
  const settings =
    options.settings === undefined
      ? undefined
      : checkedSettings(options.settings);
  const actions =
    options.actions === undefined
      ? undefined
      : checkedActions(options.actions);
  const defaultCategories =
    options.defaultCategories === undefined
      ? undefined
      : checkedDefaultCategories(options.defaultCategories);
  return new ToteClient(options, settings, actions, defaultCategories, timing);
}

/** The host's default categories, checked at start (`checkDefaultCategories`). */
function checkedDefaultCategories(
  categories: readonly DefaultCategory[],
): DefaultCategory[] {
  try {
    return checkDefaultCategories(categories);
  } catch (error) {
    if (error instanceof DefaultCategoriesError)
      throw new ToteError("badOptions", error.message);
    throw error;
  }
}

/** Checks the host actions against the schema at start, so a JS caller gets the path of a bad field at once. */
function checkedActions(actions: readonly HostAction[]): HostAction[] {
  if (!Array.isArray(actions))
    throw new ToteError("badOptions", "$.actions: expected an array");
  return actions.map((action, index) => {
    try {
      return decodeHostAction(action, `$.actions[${index}]`);
    } catch (error) {
      if (error instanceof ProtocolDecodeError)
        throw new ToteError("badOptions", error.message);
      throw error;
    }
  });
}

/** Checks settings against the schema before they cross stdio, so a JS caller gets the path of a bad field at once. */
function checkedSettings(settings: Settings): Settings {
  try {
    return decodeSettings(settings);
  } catch (error) {
    if (error instanceof ProtocolDecodeError)
      throw new ToteError("badSettings", error.message);
    throw error;
  }
}

function executable(helperPath: string): string {
  return helperPath.endsWith(".app")
    ? path.join(helperPath, "Contents", "MacOS", "ToteHelper")
    : helperPath;
}

class ToteClient implements Tote {
  readonly #executable: string;
  readonly #dataDir: string;
  readonly #timing: Timing;
  #settings: Settings | undefined;
  readonly #actions: HostAction[] | undefined;
  readonly #defaultCategories: DefaultCategory[] | undefined;
  #state: ToteState = "starting";
  #helper: Status | null = null;
  #run: Run | undefined;
  #failures = 0;
  #restartTimer: NodeJS.Timeout | undefined;
  #stopping: Promise<void> | undefined;
  #nextId = 0;
  readonly #pending = new Map<string, Pending>();
  readonly #listeners: {
    [E in keyof ToteEvents]: Set<(value: ToteEvents[E]) => void>;
  } = {
    action: new Set(),
    error: new Set(),
    status: new Set(),
  };

  constructor(
    options: StartToteOptions,
    settings: Settings | undefined,
    actions: HostAction[] | undefined,
    defaultCategories: DefaultCategory[] | undefined,
    timing: Timing,
  ) {
    this.#executable = executable(options.helperPath);
    this.#dataDir = options.dataDir;
    this.#settings = settings;
    this.#actions = actions;
    this.#defaultCategories = defaultCategories;
    this.#timing = timing;
    this.#spawn();
  }

  status(): ToteStatus {
    return { state: this.#state, helper: this.#helper };
  }

  getSettings(): Promise<Settings> {
    return this.#request("settings", (id) => ({ type: "settings.get", id }));
  }

  requestPasteboardAccess(): Promise<PasteboardAccessAnswer> {
    return this.#request(
      "pasteboard.access",
      (id) => ({ type: "pasteboard.requestAccess", id }),
      this.#timing.pasteboardRequestTimeoutMs,
    );
  }

  clearHistory(): Promise<number> {
    return this.#request("history.cleared", (id) => ({ type: "history.clear", id }));
  }

  setSettings(settings: Settings): Promise<Settings> {
    let checked: Settings;
    try {
      checked = checkedSettings(settings);
    } catch (error) {
      return Promise.reject(error);
    }
    // Kept for restarts only once the helper takes them. Settings it
    // refuses (SettingsCheck: a size of 0, a shortcut with no modifier)
    // would be refused again after a restart, and the new helper would run
    // on its defaults: capture on for a host that had paused it. The
    // callback runs as a microtask right after the answer, long before a
    // restarted helper (spawned after a back-off timer) can say hello.
    return this.#request("settings", (id) => ({
      type: "settings.set",
      id,
      settings: checked,
    })).then((accepted) => {
      this.#settings = accepted;
      return accepted;
    });
  }

  on<E extends keyof ToteEvents>(
    event: E,
    listener: (value: ToteEvents[E]) => void,
  ): () => void {
    const listeners = this.#listeners[event];
    listeners.add(listener);
    return () => {
      listeners.delete(listener);
    };
  }

  stop(): Promise<void> {
    this.#stopping ??= this.#stop();
    return this.#stopping;
  }

  async #stop(): Promise<void> {
    clearTimeout(this.#restartTimer);
    this.#setState("stopped", null);
    this.#rejectAll(new ToteError("stopped", "Tote was stopped"));
    const run = this.#run;
    if (run === undefined || run.done) return;
    const { child } = run;
    const waitExit = (ms: number): Promise<boolean> =>
      Promise.race([
        run.exited.then(() => true),
        new Promise<boolean>((resolve) => setTimeout(resolve, ms, false)),
      ]);
    // The helper exits when its stdin closes (it also does so when a host
    // crashes). Signals are the fallback for a helper that hangs.
    child.stdin?.end();
    if (await waitExit(this.#timing.stopGraceMs)) return;
    child.kill("SIGTERM");
    if (await waitExit(this.#timing.stopGraceMs)) return;
    child.kill("SIGKILL");
    await run.exited;
  }

  #spawn(): void {
    let child: ChildProcess;
    let markExited: () => void = () => {};
    const exited = new Promise<void>((resolve) => (markExited = resolve));
    // stderr is inherited: the helper logs ids and types there, never
    // clipboard content (AGENTS.md rule 7), and the host sees them in its own log.
    child = spawn(this.#executable, ["--data-dir", this.#dataDir], {
      stdio: ["pipe", "pipe", "inherit"],
    });
    const run: Run = {
      child,
      lines: new LineReader(maxLineBytes),
      helloSeen: false,
      helloAt: undefined,
      helloTimer: undefined,
      exited,
      done: false,
    };
    this.#run = run;
    run.helloTimer = setTimeout(() => {
      this.#emit("error", {
        code: "helperTimedOut",
        message: `the helper sent no hello within ${this.#timing.helloTimeoutMs} ms`,
      });
      child.kill("SIGKILL");
    }, this.#timing.helloTimeoutMs);

    // A write to a helper that just died fails with EPIPE; without a
    // listener that error would crash the host process.
    child.stdin?.on("error", () => {});
    child.stdout?.on("data", (chunk: Buffer) => {
      for (const item of run.lines.push(chunk)) this.#receive(run, item);
    });
    child.on("error", (error: NodeJS.ErrnoException) => {
      // Spawn failed (missing file, no exec permission); "exit" may never come.
      this.#emit("error", {
        code: "helperFailedToStart",
        message: `could not start the helper: ${error.code ?? error.message}`,
      });
      this.#ended(run);
      markExited();
    });
    child.on("exit", (code, signal) => {
      if (!run.done && this.#state !== "stopped") {
        this.#emit("error", {
          code: "helperExited",
          message: `the helper exited (${signal ?? `code ${code}`})`,
        });
      }
      this.#ended(run);
      markExited();
    });
  }

  /** Cleans up after a run and plans the next one. Runs once per run. */
  #ended(run: Run): void {
    if (run.done) return;
    run.done = true;
    clearTimeout(run.helloTimer);
    for (const [id, pending] of this.#pending) {
      if (pending.sent) {
        this.#settle(
          id,
          new ToteError("helperExited", "the helper exited before it answered"),
        );
      }
    }
    if (this.#state === "stopped" || run !== this.#run) return;
    if (
      run.helloAt !== undefined &&
      Date.now() - run.helloAt >= this.#timing.stableMs
    ) {
      this.#failures = 0;
    }
    const delays = this.#timing.backoffMs;
    const delay = delays[Math.min(this.#failures, delays.length - 1)] ?? 0;
    this.#failures += 1;
    this.#setState("restarting", null);
    this.#restartTimer = setTimeout(() => this.#spawn(), delay);
  }

  #receive(run: Run, item: LineItem): void {
    if (run !== this.#run || this.#state === "stopped") return;
    if ("tooLong" in item) {
      this.#emit("error", {
        code: "badHelperOutput",
        message: `the helper wrote a line over ${maxLineBytes} bytes`,
      });
      return;
    }
    let message: HelperMessage;
    try {
      message = decodeHelperMessage(JSON.parse(item.line));
    } catch (error) {
      // JSON.parse's own message quotes the line, which can hold clipboard
      // text; the decoder's names only the path and the kind found.
      const detail =
        error instanceof ProtocolDecodeError ? error.message : "not JSON";
      this.#emit("error", {
        code: "badHelperOutput",
        message: `the helper wrote a bad line: ${detail}`,
      });
      return;
    }
    if (!run.helloSeen && message.type !== "hello") {
      this.#emit("error", {
        code: "badHelperOutput",
        message: `the helper wrote ${message.type} before hello`,
      });
      return;
    }
    switch (message.type) {
      case "hello":
        this.#hello(run, message.protocolVersion);
        break;
      case "status":
        this.#setState(this.#state, message.status);
        break;
      case "settings":
        this.#answer(message.replyTo, {
          type: "settings",
          value: message.settings,
        });
        break;
      case "actions":
        this.#answer(message.replyTo, {
          type: "actions",
          value: message.actions,
        });
        break;
      case "pasteboard.access":
        this.#answer(message.replyTo, {
          type: "pasteboard.access",
          value: {
            result: message.result,
            pasteboardAccess: message.pasteboardAccess,
          },
        });
        break;
      case "defaultCategories":
        this.#answer(message.replyTo, {
          type: "defaultCategories",
          value: message.added,
        });
        break;
      case "history.cleared":
        this.#answer(message.replyTo, {
          type: "history.cleared",
          value: message.deleted,
        });
        break;
      case "event.action":
        this.#emit("action", { id: message.actionId, clip: message.clip });
        break;
      case "event.error": {
        // An answer to a host request rejects it; anything else, and a
        // failed settings.set the client sent itself, goes to "error".
        const pending =
          message.replyTo === undefined
            ? undefined
            : this.#pending.get(message.replyTo);
        if (pending !== undefined && message.replyTo !== undefined) {
          this.#settle(
            message.replyTo,
            new ToteError(message.code, message.message),
          );
        }
        if (pending === undefined || pending.internal) {
          this.#emit("error", { code: message.code, message: message.message });
        }
        break;
      }
    }
  }

  #hello(run: Run, protocolVersion: number): void {
    if (run.helloSeen) return;
    run.helloSeen = true;
    run.helloAt = Date.now();
    clearTimeout(run.helloTimer);
    if (protocolVersion !== PROTOCOL_VERSION) {
      this.#emit("error", {
        code: "protocolMismatch",
        message: `the helper speaks protocol ${protocolVersion}, this client speaks ${PROTOCOL_VERSION}`,
      });
      void this.stop();
      return;
    }
    this.#setState("running", this.#helper);
    // A restarted helper starts from its defaults: give it the host's
    // actions and settings before any request that was waiting for it.
    if (this.#actions !== undefined) {
      const actions = this.#actions;
      this.#queue(
        "actions",
        (id) => ({ type: "actions.set", id, actions }),
        this.#timing.requestTimeoutMs,
        true,
        () => {},
        () => {},
      );
    }
    // R5: the helper adds only defaults its history has not seen, so the
    // same list after every start is safe.
    if (this.#defaultCategories !== undefined) {
      const categories = this.#defaultCategories;
      this.#queue(
        "defaultCategories",
        (id) => ({ type: "defaultCategories.set", id, categories }),
        this.#timing.requestTimeoutMs,
        true,
        () => {},
        () => {},
      );
    }
    if (this.#settings !== undefined) {
      const settings = this.#settings;
      this.#queue(
        "settings",
        (id) => ({ type: "settings.set", id, settings }),
        this.#timing.requestTimeoutMs,
        true,
        () => {},
        () => {},
      );
    }
    for (const [, pending] of this.#pending) {
      if (!pending.sent) this.#send(pending);
    }
  }

  #request<T extends keyof AnswerValues>(
    expects: T,
    make: (id: string) => HostMessage,
    timeoutMs: number = this.#timing.requestTimeoutMs,
  ): Promise<AnswerValues[T]> {
    if (this.#state === "stopped")
      return Promise.reject(new ToteError("stopped", "Tote was stopped"));
    return new Promise<AnswerValues[T]>((resolve, reject) =>
      this.#queue(expects, make, timeoutMs, false, resolve, reject),
    );
  }

  #queue<T extends keyof AnswerValues>(
    expects: T,
    make: (id: string) => HostMessage,
    timeoutMs: number,
    internal: boolean,
    resolve: (value: AnswerValues[T]) => void,
    reject: (error: ToteError) => void,
  ): void {
    const id = `r${++this.#nextId}`;
    const pending: Pending = {
      message: make(id),
      expects,
      sent: false,
      internal,
      resolve,
      reject,
      timer: undefined,
    };
    pending.timer = setTimeout(() => {
      this.#settle(
        id,
        new ToteError(
          "timedOut",
          `no answer from the helper within ${timeoutMs} ms`,
        ),
      );
    }, timeoutMs);
    this.#pending.set(id, pending);
    if (this.#state === "running") this.#send(pending);
  }

  #send(pending: Pending): void {
    pending.sent = true;
    this.#run?.child.stdin?.write(JSON.stringify(pending.message) + "\n");
  }

  /**
   * Settles a request with the helper's answer, if the answer is of the
   * type the request takes. A settings answer to a pasteboard request (or
   * the other way round) is a helper bug: the request is rejected and the
   * bug reported, so a caller never gets a value of the wrong shape.
   */
  #answer(id: string, answer: Answer): void {
    const pending = this.#pending.get(id);
    if (pending === undefined) return;
    if (pending.expects === answer.type) {
      this.#settle(id, answer.value);
      return;
    }
    const message = `the helper answered ${pending.message.type} with ${answer.type}`;
    this.#settle(id, new ToteError("badHelperOutput", message));
    this.#emit("error", { code: "badHelperOutput", message });
  }

  #settle(id: string, result: Answer["value"] | ToteError): void {
    const pending = this.#pending.get(id);
    if (pending === undefined) return;
    this.#pending.delete(id);
    clearTimeout(pending.timer);
    if (result instanceof ToteError) pending.reject(result);
    else pending.resolve(result);
  }

  #rejectAll(error: ToteError): void {
    for (const id of [...this.#pending.keys()]) this.#settle(id, error);
  }

  #setState(state: ToteState, helper: Status | null): void {
    if (state === this.#state && helper === this.#helper) return;
    this.#state = state;
    this.#helper = helper;
    this.#emit("status", this.status());
  }

  /**
   * Calls every listener even if one throws; a throw is re-raised on its own
   * tick, as an EventEmitter listener's would be, so the client's state stays
   * whole and the host still sees the bug.
   */
  #emit<E extends keyof ToteEvents>(event: E, value: ToteEvents[E]): void {
    for (const listener of [...this.#listeners[event]]) {
      try {
        listener(value);
      } catch (error) {
        queueMicrotask(() => {
          throw error;
        });
      }
    }
  }
}

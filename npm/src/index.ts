// @sully-build/tote: a thin client that starts, stops and restarts the Tote
// helper, sends settings, reads status and relays events. It holds no
// clipboard logic and has no native dependencies (AGENTS.md, rule 8).
import {
  defaultTiming,
  startToteWith,
  type StartToteOptions,
  type Tote,
} from "./client.ts";

export { ToteError } from "./client.ts";
export type {
  ActionEvent,
  PasteboardAccessAnswer,
  StartToteOptions,
  Tote,
  ToteErrorCode,
  ToteErrorEvent,
  ToteEvents,
  ToteState,
  ToteStatus,
} from "./client.ts";
export { PROTOCOL_VERSION } from "./protocol.generated.ts";
export type {
  CategoryColor,
  ClickAction,
  Clip,
  ClipKind,
  DefaultCategory,
  ErrorCode,
  HostAction,
  HostActionType,
  NotchMode,
  PasteboardAccess,
  PasteboardAccessState,
  PasteboardRequestResult,
  PermissionState,
  Permissions,
  Retention,
  ScreenSetting,
  ScreenshotAccess,
  ScreenshotAccessState,
  Settings,
  Status,
  Theme,
} from "./protocol.generated.ts";

/**
 * Starts the Tote helper as a child process and returns a handle to it.
 * The helper runs until `stop()` or until the host process exits (the
 * helper exits when its stdin closes). If it dies, it is restarted with
 * back-off and given the settings again.
 *
 * Throws a `ToteError` (code "badOptions" or "badSettings") for options it
 * cannot use; everything after start is reported through `on("error")`.
 */
export function startTote(options: StartToteOptions): Tote {
  return startToteWith(options, defaultTiming);
}

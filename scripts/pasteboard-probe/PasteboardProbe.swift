// The app inside the S17 probe (scripts/pasteboard-probe.sh). It reports the
// general pasteboard's access behavior and exits. It never reads clipboard
// content: no types, no data, so it can never trigger the privacy alert.
//
// Usage (the script does this): PasteboardProbe <output file>
import AppKit

let output = CommandLine.arguments.dropFirst().first
let result: String
if #available(macOS 15.4, *) {
  let behavior = NSPasteboard.general.accessBehavior
  switch behavior {
  case .default: result = "default"
  case .ask: result = "ask"
  case .alwaysAllow: result = "alwaysAllow"
  case .alwaysDeny: result = "alwaysDeny"
  @unknown default: result = "unknown(\(behavior.rawValue))"
  }
} else {
  result = "unavailable"  // accessBehavior needs macOS 15.4.
}
let line = Data((result + "\n").utf8)
if let output {
  FileManager.default.createFile(atPath: output, contents: line)
} else {
  FileHandle.standardOutput.write(line)
}

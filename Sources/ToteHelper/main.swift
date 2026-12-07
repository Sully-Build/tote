// The helper executable. S7 turns it into an accessory app (no Dock icon)
// that speaks the stdio protocol and wires ToteCore together. Until then it
// exits at once, so nothing that starts it by mistake hangs.
import AppKit
import ToteCore
import ToteUI

// `--notch-demo` shows the notch on every screen with no clips, so a person
// can run the S9 manual checklist on real hardware:
//   swift run ToteHelper --notch-demo
// It never activates the app and never takes focus until the shelf opens.
// Quit with Ctrl+C in the terminal. The host never passes this flag.
if CommandLine.arguments.contains("--notch-demo") {
  let app = NSApplication.shared
  app.setActivationPolicy(.accessory)
  let controller = NotchWindowController()
  controller.start()
  app.run()
}

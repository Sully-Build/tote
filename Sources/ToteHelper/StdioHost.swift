import Foundation
import ToteCore

/// Connects a `HelperSession` to the process's stdin and stdout.
///
/// Only I/O lives here; every answer comes from `HelperSession` (tested in
/// ToteCoreTests). The gate's helper smoke test (`scripts/helper-smoke.mts`)
/// runs this file for real, in `--headless` mode.
@MainActor final class StdioHost {
  private let session: HelperSession
  /// Runs just before the helper exits because the host is gone, so work
  /// with a footprint outside this process ends with it (S15: a
  /// `screencapture` crosshair still on screen).
  var onExit: (@MainActor () -> Void)?

  init(session: HelperSession) {
    self.session = session
  }

  /// Sends `hello` and the status, then reads stdin on a background thread
  /// until it closes. Lines are handled on the main queue, in order.
  ///
  /// End of stdin means the host is gone or called `stop()` (the client
  /// closes the pipe first), and also covers a host that crashed or was
  /// killed: the kernel closes its end of the pipe. So the helper exits
  /// then, and never outlives its host (DESIGN.md decision 14).
  func start() {
    // A write to a pipe whose reader is gone must not kill the process with
    // SIGPIPE before it can exit cleanly; `send` sees the error instead.
    signal(SIGPIPE, SIG_IGN)
    stopOnTerminationSignals()
    send(session.start())
    let thread = Thread { Self.readStdin() }
    thread.name = "tote.stdin"
    thread.start()
  }

  func send(_ messages: [ToteProtocol.HelperMessage]) {
    for message in messages {
      do {
        try FileHandle.standardOutput.write(contentsOf: HelperOutput.line(for: message))
      } catch {
        // The host closed stdout: nobody is listening, so stop.
        exitHelper()
      }
    }
  }

  /// Sends the status if it changed since the last one sent.
  func refreshStatus() {
    send(session.refreshStatus())
  }

  private func handle(_ items: [LineBuffer.Item]) {
    for item in items {
      send(session.receive(item))
    }
  }

  /// Blocking reads, off the main thread so the notch stays smooth.
  nonisolated private static func readStdin() {
    var buffer = LineBuffer(maxLineBytes: HelperSession.maxLineBytes)
    while true {
      let data = FileHandle.standardInput.availableData
      let atEnd = data.isEmpty
      let items = atEnd ? buffer.finish() : buffer.append(data)
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          current?.handle(items)
          if atEnd {
            current?.exitHelper()
            exit(0)
          }
        }
      }
      if atEnd { return }
    }
  }

  /// SIGTERM (the client's fallback in `stop()` when the helper did not exit
  /// after its stdin closed) and SIGINT (Ctrl+C in a terminal) take the same
  /// clean exit as a closed stdin. Without this the default action kills
  /// the process at once and `onExit` never runs, so a `screencapture`
  /// crosshair started by text capture would stay on screen with no owner
  /// (S15). The handlers run on the main queue, never in signal context.
  private func stopOnTerminationSignals() {
    for number in [SIGTERM, SIGINT] {
      signal(number, SIG_IGN)
      let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
      source.setEventHandler { [weak self] in
        MainActor.assumeIsolated {
          guard let self else { exit(0) }
          self.exitHelper()
        }
      }
      source.resume()
      signalSources.append(source)
    }
  }

  /// Kept for the life of the process; a released source stops.
  private var signalSources: [any DispatchSourceSignal] = []

  private func exitHelper() -> Never {
    onExit?()
    exit(0)
  }

  /// The one host of this process, for the reader thread to reach.
  static var current: StdioHost?
}

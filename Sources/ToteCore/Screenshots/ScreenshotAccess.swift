import Darwin
import Foundation

/// Whether Tote may read the screenshot folder (R11, questions.md Q10 and
/// Q11). The folder is often the Desktop, which macOS guards: the first read
/// shows "… would like to access files in your Desktop folder". The host
/// shows this state in its settings, for example "Screenshot history needs
/// access to Desktop".
public enum ScreenshotFolderAccess: Equatable, Sendable {
  /// Screenshot history is off (or the host's first settings have not come
  /// yet): Tote does not read the folder.
  case notNeeded
  /// History is on and Tote has no answer yet: the first read has not ended
  /// (the macOS prompt may be open), or it failed for a reason that is not
  /// a denial.
  case notAsked
  case granted
  /// macOS refused the read: the user said no to the prompt, or turned the
  /// folder off in System Settings > Privacy & Security > Files and Folders.
  case denied
}

/// What one read of the folder found.
public enum FolderReadResult: Equatable, Sendable {
  case readable
  /// macOS refused (`EPERM`, `EACCES`).
  case denied
  /// Any other failure (the folder vanished, an I/O error). Not a denial, so
  /// the host is not told to grant anything.
  case failed
}

/// Reads the screenshot folder once, to learn whether macOS lets Tote in
/// (AGENTS.md rule 2). Production uses `SystemScreenshotFolderProbe`; tests
/// use a fake, so no test shows a real prompt.
///
/// Runs off the main actor and off the capture worker: while the macOS
/// prompt is open the read can wait for the user's answer, and copies must
/// still be stored meanwhile.
public protocol ScreenshotFolderProbe: Sendable {
  func read(_ folder: URL) -> FolderReadResult
  /// Whether the path is an existing folder (links followed), to find the
  /// screenshot folder (`ScreenshotLocation.resolve`). On the same queue as
  /// `read`, never the main actor: a `stat` on a hung network volume can
  /// wait a long time, and the shelf and the protocol must not (review
  /// round 1).
  func isDirectory(_ url: URL) -> Bool
}

/// Lists the first entry of the folder with `opendir`/`readdir`: this is the
/// read macOS guards, and it costs the same for a Desktop with 20,000 files
/// as for an empty one. Reads no file and keeps no name.
public struct SystemScreenshotFolderProbe: ScreenshotFolderProbe {
  public init() {}

  public func read(_ folder: URL) -> FolderReadResult {
    guard let dir = opendir(folder.path) else { return Self.result(errno: errno) }
    defer { closedir(dir) }
    errno = 0
    if readdir(dir) == nil, errno != 0 { return Self.result(errno: errno) }
    return .readable
  }

  public func isDirectory(_ url: URL) -> Bool {
    var status = stat()
    guard stat(url.path, &status) == 0 else { return false }
    return status.st_mode & S_IFMT == S_IFDIR
  }

  static func result(errno code: Int32) -> FolderReadResult {
    code == EPERM || code == EACCES ? .denied : .failed
  }
}

/// When Tote reads the screenshot folder to ask macOS for access, and when
/// the watcher runs. A pure decision, table-tested
/// (`ScreenshotAccessGateTests`); `CapturePipeline` performs the actions.
///
/// The rule (R11):
/// - History turns on (the host's first settings after every start count):
///   read the folder at once, so the macOS prompt shows at start and not at
///   the first screenshot.
/// - One read at a time: while one waits (the prompt is open), nothing else
///   asks.
/// - Readable: the watcher runs. Denied: the watcher stops and Tote waits.
///   It reads again only when something changes: history is turned off and
///   on, the screenshot folder moves, or the helper starts again (each at
///   once), or the host sends settings again (at most once every
///   `deniedRetryInterval` after the last denial). Never on a timer while
///   denied, so a denial can never turn into a prompt every minute. After a
///   denial macOS keeps the answer and a read is silent, so these reads
///   show no prompt; they only notice a later grant, which clears the
///   denied state. The 10-minute limit is the guard for when macOS does not
///   keep it (a dev build whose signature changes, an attribution case):
///   then a host that sends settings often would show the prompt again and
///   again.
/// - A read that failed for another reason is tried at the next folder
///   check (no prompt is involved).
/// - A screenshot file that cannot be read while access is granted: read
///   the folder again, so a grant taken back in System Settings shows as
///   denied.
struct ScreenshotAccessGate: Equatable {
  enum Event: Equatable {
    /// The host's settings have history on. While already on, this is the
    /// same as `settingsAgain`.
    case turnedOn(URL)
    case turnedOff
    /// The host sent settings again with history still on.
    case settingsAgain(URL)
    /// The pipeline's folder check (every minute while on).
    case folderCheck(URL)
    /// A screenshot file could not be read.
    case readFailed
    /// The answer to the probe with this token.
    case probed(token: Int, FolderReadResult)
  }

  enum Action: Equatable {
    /// Read the folder (`ScreenshotFolderProbe`) and send back `probed`
    /// with this token.
    case probe(URL, token: Int)
    /// Make sure the watcher runs on this folder (start it, or start it
    /// again when it could not start before).
    case watch(URL)
    case stopWatch
  }

  /// While denied, "settings again" reads at most this often (review round
  /// 1, lead).
  static let deniedRetryInterval: Duration = .seconds(600)

  private(set) var access: ScreenshotFolderAccess = .notNeeded
  /// The folder the access is about. `nil` while off.
  private(set) var folder: URL?
  /// The token of the probe in flight.
  private(set) var pendingToken: Int?
  private var nextToken = 0
  /// When the last read came back denied (monotonic clock).
  private var deniedAt: Duration?

  var isOn: Bool { folder != nil }

  /// `now`: a monotonic clock (`CaptureClock.uptime()`), so a change of the
  /// system clock cannot open or close the 10-minute window.
  mutating func handle(_ event: Event, now: Duration) -> [Action] {
    switch event {
    case .turnedOff:
      guard isOn else { return [] }
      access = .notNeeded
      folder = nil
      pendingToken = nil
      deniedAt = nil
      return [.stopWatch]
    case .turnedOn(let target):
      guard isOn else {
        folder = target
        access = .notAsked
        return [probe(target)]
      }
      return handle(.settingsAgain(target), now: now)
    case .settingsAgain(let target):
      if target != folder { return moved(to: target) }
      guard pendingToken == nil, access != .granted, let folder else { return [] }
      if access == .denied, let deniedAt, now - deniedAt < Self.deniedRetryInterval {
        return []
      }
      return [probe(folder)]
    case .folderCheck(let target):
      if target != folder { return moved(to: target) }
      guard pendingToken == nil, let folder else { return [] }
      switch access {
      case .granted: return [.watch(folder)]
      case .notAsked: return [probe(folder)]
      case .denied, .notNeeded: return []
      }
    case .readFailed:
      guard access == .granted, pendingToken == nil, let folder else { return [] }
      return [probe(folder)]
    case .probed(let token, let result):
      guard token == pendingToken, let folder else { return [] }
      pendingToken = nil
      switch result {
      case .readable:
        access = .granted
        deniedAt = nil
        return [.watch(folder)]
      case .denied:
        access = .denied
        deniedAt = now
        return [.stopWatch]
      case .failed:
        if access != .granted { access = .notAsked }
        return []
      }
    }
  }

  /// A new folder needs its own answer: an older probe's answer is dropped
  /// (its token no longer matches).
  private mutating func moved(to target: URL) -> [Action] {
    guard isOn else { return [] }
    folder = target
    access = .notAsked
    deniedAt = nil
    return [.stopWatch, probe(target)]
  }

  private mutating func probe(_ target: URL) -> Action {
    nextToken += 1
    pendingToken = nextToken
    return .probe(target, token: nextToken)
  }
}

extension ToteProtocol.ScreenshotAccess {
  /// The wire form of the gate's state (status `screenshotAccess`).
  init(_ gate: ScreenshotAccessGate) {
    let state: ToteProtocol.ScreenshotAccessState =
      switch gate.access {
      case .notNeeded: .notNeeded
      case .notAsked: .notAsked
      case .granted: .granted
      case .denied: .denied
      }
    self.init(state: state, folder: gate.folder?.path)
  }
}

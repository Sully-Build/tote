/// How `ToteHelper` was asked to run, from its command line.
public enum HelperLaunch: Equatable, Sendable {
  /// Started by the host: speak the protocol on stdio, keep data in
  /// `dataDir`. `headless` runs the protocol with no windows and no system
  /// access (no pasteboard, screen or permission reads), for the gate's
  /// smoke test of the real binary; hosts never pass it.
  case run(dataDir: String, headless: Bool)
  /// `--notch-demo`: the S9 manual checklist (notch with no clips).
  case notchDemo

  public enum ArgumentError: Error, Equatable, Sendable, CustomStringConvertible {
    case missingDataDir
    case missingValue(String)
    case relativeDataDir
    case unknownArgument(String)

    public var description: String {
      switch self {
      case .missingDataDir:
        "missing --data-dir <absolute path>; ToteHelper is started by its host app"
      case .missingValue(let flag): "\(flag) needs a value"
      case .relativeDataDir: "--data-dir must be an absolute path"
      case .unknownArgument(let argument): "unknown argument \(argument)"
      }
    }
  }

  /// Parses the arguments after the program name. Refuses anything it does
  /// not know, so a typo in a host's launch code fails loudly at start
  /// instead of running with a default the host did not mean.
  public static func parse(_ arguments: [String]) throws(ArgumentError) -> HelperLaunch {
    if arguments.contains("--notch-demo") { return .notchDemo }
    var dataDir: String?
    var headless = false
    var rest = arguments[...]
    while let argument = rest.popFirst() {
      switch argument {
      case "--data-dir":
        guard let value = rest.popFirst() else { throw .missingValue(argument) }
        guard value.hasPrefix("/") else { throw .relativeDataDir }
        dataDir = value
      case "--headless":
        headless = true
      default:
        throw .unknownArgument(argument)
      }
    }
    guard let dataDir else { throw .missingDataDir }
    return .run(dataDir: dataDir, headless: headless)
  }
}

extension NotchScreenSettings {
  /// The per-screen modes from the host's `Settings.screens`, keyed by
  /// display UUID. A screen not listed keeps its default.
  public init(screens: [ToteProtocol.ScreenSetting]) {
    var modes: [String: ScreenMode] = [:]
    for screen in screens {
      modes[screen.screenId] = ScreenMode(screen.mode)
    }
    self.init(modes: modes)
  }
}

extension ScreenMode {
  public init(_ mode: ToteProtocol.NotchMode) {
    switch mode {
    case .notch: self = .notch
    case .pill: self = .pill
    case .off: self = .off
    }
  }
}

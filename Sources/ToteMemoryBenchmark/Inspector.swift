import Foundation

/// Runs Apple's memory tools on this process only (never on another pid:
/// the user's own helper must not be touched) and keeps their output in a
/// folder. The tools list regions and class names with counts and sizes,
/// never the content of the memory.
enum Inspector {
  static func capture(_ state: String, into folder: URL) {
    let pid = "\(ProcessInfo.processInfo.processIdentifier)"
    let tools: [(name: String, path: String, arguments: [String])] = [
      ("footprint", "/usr/bin/footprint", ["-p", pid]),
      ("vmmap", "/usr/bin/vmmap", ["--summary", pid]),
      ("heap", "/usr/bin/heap", ["-s", "-H", "-q", pid]),
    ]
    for tool in tools {
      let output = folder.appendingPathComponent("\(state).\(tool.name).txt")
      FileManager.default.createFile(atPath: output.path, contents: nil)
      guard let handle = try? FileHandle(forWritingTo: output) else { continue }
      let process = Process()
      process.executableURL = URL(fileURLWithPath: tool.path)
      process.arguments = tool.arguments
      process.standardOutput = handle
      process.standardError = handle
      do {
        try process.run()
        process.waitUntilExit()
      } catch {
        FileHandle.standardError.write(Data("inspect: \(tool.name) did not start\n".utf8))
      }
      try? handle.close()
    }
  }
}

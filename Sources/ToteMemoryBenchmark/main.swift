// R14 memory benchmark. Not part of the gate and never shipped: run it
// with `scripts/memory-benchmark.sh`, which builds it in release mode,
// seeds a temp folder once and measures three fresh processes.
//
//   ToteMemoryBenchmark seed <folder>      fill <folder> with 10,000 clips
//   ToteMemoryBenchmark measure <folder> [--inspect <dir>] [--no-view]
//   ToteMemoryBenchmark ocr <folder> [--gap <ms>]   OCR memory alone (20 text
//                                          screenshots, the helper's OCR worker)
//   ToteMemoryBenchmark measure ... --ocr-open   adds p3o: the same OCR while
//                                          the expanded view is open
//   ToteMemoryBenchmark clean <folder>     remove a folder `seed` or `ocr` made
//
// `measure` changes the store (it adds 1,000 copies): give each run its
// own copy of the seeded folder. It never reads or writes the real
// clipboard, sends no keys, registers no hotkeys and shows no window.
import AppKit
import Foundation
import ToteBenchmarkSupport

var arguments = Array(CommandLine.arguments.dropFirst())

func fail(_ error: any Error) -> Never {
  FileHandle.standardError.write(Data("ToteMemoryBenchmark: \(error)\n".utf8))
  exit(1)
}

guard arguments.count >= 2 else { fail(BenchError.usage) }
let mode = arguments.removeFirst()
let folder = BenchFolder(root: URL(fileURLWithPath: arguments.removeFirst(), isDirectory: true))

switch mode {
case "seed":
  do {
    try Seeder.run(folder)
  } catch {
    fail(error)
  }
  print("seeded \(Seeder.clipCount) clips")

case "ocr":
  // `ocr <folder> [--gap <ms>]`: OCR memory alone (a new or empty folder).
  var gap: Duration?
  if arguments.first == "--gap", arguments.count == 2, let ms = Int(arguments[1]), ms >= 0 {
    gap = .milliseconds(ms)
  } else if !arguments.isEmpty {
    fail(BenchError.usage)
  }
  Task { [gap] in
    do {
      try await OCRRun.run(folder, gap: gap)
      exit(0)
    } catch {
      fail(error)
    }
  }
  dispatchMain()

case "clean":
  do {
    try folder.remove()
  } catch {
    fail(error)
  }

case "measure":
  var options = MemoryRun.Options()
  while let flag = arguments.first {
    arguments.removeFirst()
    switch flag {
    case "--inspect" where !arguments.isEmpty:
      options.inspect = URL(fileURLWithPath: arguments.removeFirst(), isDirectory: true)
    case "--no-view":
      options.hostView = false
    case "--ocr-open":
      options.ocrWhileOpen = true
    case "--text-open":
      options.ocrWhileOpen = true
      options.textInsteadOfScreenshots = true
    default:
      fail(BenchError.usage)
    }
  }
  // Only a folder `seed` made: measure writes 1,000 copies into it.
  do {
    try folder.requireMarker()
  } catch {
    fail(error)
  }
  // As the helper: an accessory app (no Dock icon) on the main run loop.
  let app = NSApplication.shared
  app.setActivationPolicy(.accessory)
  Task { @MainActor in
    do {
      try await MemoryRun(folder: folder, options: options).run()
      exit(0)
    } catch {
      fail(error)
    }
  }
  app.run()

default:
  fail(BenchError.usage)
}

import Foundation
import ToteCore
import os

// Stand-ins for every system part the benchmark must not touch: the
// clipboard, the keyboard, global hotkeys and the Accessibility
// permission (AGENTS.md rule 2, BRIEF-RULES). Only the memory of the
// helper's own logic and views is measured.

/// A pasteboard the benchmark writes to by hand.
@MainActor final class BenchPasteboard: PasteboardSource {
  private(set) var changeCount = 0
  let accessBehavior = PasteboardAccessBehavior.alwaysAllow
  private var items: [[PasteboardRepresentation]] = []

  func put(_ items: [[PasteboardRepresentation]]) {
    self.items = items
    changeCount += 1
  }

  func itemTypes() -> [[PasteboardType]]? { items.map { $0.map(\.type) } }

  func data(forType type: PasteboardType, itemAt index: Int) -> Data? {
    guard items.indices.contains(index) else { return nil }
    return items[index].first { $0.type == type }?.data
  }
}

@MainActor final class BenchFrontmost: FrontmostAppSource {
  let frontmostApp: SourceApp? = SourceApp(bundleID: "com.example.editor", name: "Editor")
}

/// The watcher's poll timer, fired by hand after each copy, so 1,000
/// copies do not take 1,000 polls of 250 ms.
@MainActor final class ManualTicker: CaptureTicker {
  private final class Handle: CaptureCancellable {
    var tick: (@MainActor () -> Void)?
    func cancel() { tick = nil }
  }

  private var handles: [Handle] = []

  func every(_ interval: Duration, _ tick: @escaping @MainActor () -> Void)
    -> any CaptureCancellable
  {
    let handle = Handle()
    handle.tick = tick
    handles.append(handle)
    return handle
  }

  func fire() {
    for handle in handles { handle.tick?() }
  }
}

@MainActor final class NoPasteboardWriter: PasteboardWriter {
  func writeOwn(_ items: [CapturedCopy.Item]) -> Bool { true }
}

@MainActor final class NoKeystroke: PasteKeystroke {
  func post() {}
}

@MainActor final class NoAccessibility: AccessibilityAccess {
  let isTrusted = false
  func requestAccess() {}
}

@MainActor final class NoHotkeys: HotkeyRegistrar {
  var onPress: (@MainActor (UInt32) -> Void)?
  func register(_ combo: HotkeyCombo, id: UInt32) -> HotkeyRegistration { .registered }
  func unregister(id: UInt32) {}
}

/// `BackgroundOCR`, plus a wait for the end of every drain (its own wait
/// is internal to ToteCore). Same priority and the same real Vision
/// reader, so the Vision models load as in the helper.
final class TrackedOCR: OCRQueue {
  private let worker: OCRWorker
  private let tasks = OSAllocatedUnfairLock(initialState: [Task<Void, Never>]())

  init(worker: OCRWorker) { self.worker = worker }

  func scheduleDrain() {
    let worker = worker
    let task = Task.detached(priority: .utility) { _ = await worker.drain() }
    tasks.withLock { $0.append(task) }
  }

  func waitUntilIdle() async {
    let running = tasks.withLock { tasks in
      defer { tasks.removeAll() }
      return tasks
    }
    for task in running { await task.value }
    // A drain started by a copy made meanwhile.
    if !tasks.withLock(\.isEmpty) { await waitUntilIdle() }
  }
}

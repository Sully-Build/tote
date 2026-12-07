import Foundation

@testable import ToteCore

/// A pasteboard in memory. Counts every call, so tests can prove what was
/// and was not read.
@MainActor final class FakePasteboard: PasteboardSource {
  /// One item: its types in order, each with data or `nil` (a read that
  /// fails for that type).
  typealias Item = [(PasteboardType, Data?)]

  private(set) var changeCount = 0
  private var items: [Item] = []

  /// When true, `itemTypes()` returns `nil` (denied or not answered).
  var denyTypes = false
  /// What macOS reports for pasteboard privacy. `.alwaysAllow` is what every
  /// macOS through 27.2 reports (RESEARCH.md section 6).
  var behavior: PasteboardAccessBehavior = .alwaysAllow
  private(set) var accessBehaviorReads = 0
  /// Called before the type list returns, for example to move a fake clock.
  var onTypesRead: (@MainActor () -> Void)?
  /// Called before each data read returns, for example to move a fake clock.
  var onDataRead: (@MainActor (PasteboardType) -> Void)?

  private(set) var typeReads = 0
  private(set) var dataReads: [PasteboardType] = []

  /// Another app copies something.
  func copy(_ items: [Item]) {
    self.items = items
    changeCount += 1
  }

  func copy(_ item: Item) { copy([item]) }

  var accessBehavior: PasteboardAccessBehavior {
    accessBehaviorReads += 1
    return behavior
  }

  func itemTypes() -> [[PasteboardType]]? {
    typeReads += 1
    onTypesRead?()
    if denyTypes { return nil }
    return items.map { $0.map(\.0) }
  }

  func data(forType type: PasteboardType, itemAt index: Int) -> Data? {
    dataReads.append(type)
    onDataRead?(type)
    guard items.indices.contains(index) else { return nil }
    return items[index].first { $0.0 == type }?.1 ?? nil
  }

  /// Calls into the pasteboard other than `changeCount`.
  var contentCalls: Int { typeReads + dataReads.count }
}

@MainActor final class FakeFrontmostApp: FrontmostAppSource {
  var frontmostApp: SourceApp?
  init(_ app: SourceApp? = nil) { frontmostApp = app }
}

/// A clock that only moves when a test moves it.
final class FakeCaptureClock: CaptureClock, @unchecked Sendable {
  // Only touched from the main actor in tests.
  var date = Date(timeIntervalSince1970: 1_800_000_000)
  var elapsed: Duration = .zero

  func now() -> Date { date }
  func uptime() -> Duration { elapsed }
}

@MainActor final class FakeTicker: CaptureTicker {
  private final class Handle: CaptureCancellable {
    var cancelled = false
    func cancel() { cancelled = true }
  }

  private var timers: [(interval: Duration, tick: @MainActor () -> Void, handle: Handle)] = []

  var activeIntervals: [Duration] { timers.filter { !$0.handle.cancelled }.map(\.interval) }

  func every(_ interval: Duration, _ tick: @escaping @MainActor () -> Void)
    -> any CaptureCancellable
  {
    let handle = Handle()
    timers.append((interval, tick, handle))
    return handle
  }

  /// Fires every active timer once.
  func fire() {
    for timer in timers where !timer.handle.cancelled { timer.tick() }
  }
}

@MainActor final class RecordingSink: CaptureSink {
  private(set) var captured: [CapturedCopy] = []
  private(set) var skipped: [(reason: CaptureSkipReason, changeCount: Int)] = []

  func didCapture(_ copy: CapturedCopy) { captured.append(copy) }
  func didSkip(_ reason: CaptureSkipReason, changeCount: Int) {
    skipped.append((reason, changeCount))
  }
}

extension PasteboardType {
  static let plainText = PasteboardType("public.utf8-plain-text")
  static let rtf = PasteboardType("public.rtf")
  static let html = PasteboardType("public.html")
  static let png = PasteboardType("public.png")
  static let fileURL = PasteboardType("public.file-url")
}

extension Data {
  init(utf8 string: String) { self = Data(string.utf8) }
}

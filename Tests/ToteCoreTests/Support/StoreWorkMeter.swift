import GRDB
import SQLite3
import os

@testable import ToteCore

/// Counts the SQLite virtual machine steps a store read takes, so a test
/// can say "this read does not grow with the data" without a clock.
///
/// ENV-3 set a 250 ms floor on time budgets, so a read that wrongly walks
/// every row of a 2,000-file copy (10 ms becomes 100 ms) is no longer
/// caught by time. Steps do not depend on machine load: the same read of
/// the same data takes the same steps on every run. A test compares two
/// stores that differ only in size; a bounded read takes about the same
/// steps on both, a read that walks every row takes twice as many on the
/// bigger one.
///
/// Works on a store whose reads share one connection (`ClipStore.inMemory`,
/// a `DatabaseQueue`).
final class StoreWorkMeter: Sendable {
  /// SQLite calls the counter after every `stepsPerCall` steps.
  static let stepsPerCall: Int32 = 10

  private let calls = OSAllocatedUnfairLock(initialState: 0)
  private let store: ClipStore

  /// Starts counting on the store's connection, until the meter goes.
  init(_ store: ClipStore) {
    self.store = store
    let context = Unmanaged.passUnretained(self).toOpaque()
    store.database.writeWithoutTransaction { db in
      sqlite3_progress_handler(
        db.sqliteConnection, Self.stepsPerCall,
        { context in
          guard let context else { return 0 }
          Unmanaged<StoreWorkMeter>.fromOpaque(context).takeUnretainedValue().count()
          return 0  // 0: carry on
        }, context)
    }
  }

  deinit {
    store.database.writeWithoutTransaction { db in
      sqlite3_progress_handler(db.sqliteConnection, 0, nil, nil)
    }
  }

  private func count() {
    calls.withLock { $0 += 1 }
  }

  /// About how many steps `body` took, in units of `stepsPerCall`.
  func work<T>(_ body: () throws -> T) rethrows -> (value: T, steps: Int) {
    let before = calls.withLock { $0 }
    let value = try body()
    let after = calls.withLock { $0 }
    return (value, (after - before) * Int(Self.stepsPerCall))
  }
}

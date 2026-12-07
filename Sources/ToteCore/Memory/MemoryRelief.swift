import Darwin

/// Asks the memory allocator to give freed pages back to macOS (AGENTS.md
/// rule 2: a system call behind a protocol; tests count the calls).
///
/// Freed memory is not given back at once: in the R14 benchmark the
/// helper used 18 MB but its footprint ("Memory" in Activity Monitor)
/// stayed at about 100 MB after the notch closed, and Vision's reads left
/// 28 to 46 MB more. Asking after those moments lowers the number the user
/// sees.
public protocol MemoryRelief: Sendable {
  func relieve()
}

/// `malloc_zone_pressure_relief` on every zone. Cheap when nothing is free.
public struct MallocMemoryRelief: MemoryRelief {
  public init() {}

  public func relieve() {
    _ = malloc_zone_pressure_relief(nil, 0)
  }
}

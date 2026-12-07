import Darwin

/// One reading of this process's memory (R14).
struct MemoryReading: Sendable {
  /// `task_vm_info.phys_footprint`: the number Activity Monitor shows as
  /// "Memory", and the one the 250 MB cap is about.
  var footprint: Int
  /// Bytes in live malloc blocks, all zones. The part of the footprint that
  /// Swift, Foundation, SQLite and the views allocate; picture bitmaps
  /// mostly live outside it (ImageIO maps them).
  var mallocInUse: Int

  static func now() -> MemoryReading {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(
      MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
      pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    var stats = malloc_statistics_t()
    malloc_zone_statistics(nil, &stats)
    return MemoryReading(
      footprint: result == KERN_SUCCESS ? Int(info.phys_footprint) : 0,
      mallocInUse: Int(stats.size_in_use))
  }
}

/// Megabytes with one decimal, for the report.
func megabytes(_ bytes: Int) -> String {
  let tenths = (bytes * 10 + 524_288) / 1_048_576
  return "\(tenths / 10).\(abs(tenths % 10))"
}

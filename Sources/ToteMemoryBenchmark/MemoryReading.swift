import Darwin

/// One reading of this process's memory (R14).
struct MemoryReading: Sendable {
  /// `task_vm_info.phys_footprint`: the number Activity Monitor shows as
  /// "Memory", and the one the 250 MB cap is about.
  var footprint: Int
  /// Bytes in live malloc blocks, every zone but the purgeable one: what
  /// Swift, Foundation, SQLite, the views and the pictures allocate.
  var mallocInUse: Int
  /// Bytes in the purgeable malloc zone (R14b): ImageIO keeps recently
  /// decoded images there, up to about 300 MB. macOS drops it under memory
  /// pressure and it is not in the footprint, so it is shown on its own.
  var purgeableInUse: Int

  static func now() -> MemoryReading {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(
      MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
      pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    var inUse = 0
    var purgeable = 0
    var zones: UnsafeMutablePointer<vm_address_t>?
    var zoneCount: UInt32 = 0
    if malloc_get_all_zones(mach_task_self_, nil, &zones, &zoneCount) == KERN_SUCCESS, let zones {
      for index in 0..<Int(zoneCount) {
        guard let zone = UnsafeMutablePointer<malloc_zone_t>(bitPattern: UInt(zones[index]))
        else { continue }
        var stats = malloc_statistics_t()
        malloc_zone_statistics(zone, &stats)
        let name = malloc_get_zone_name(zone).map { String(cString: $0) } ?? ""
        if name.contains("Purgeable") {
          purgeable += Int(stats.size_in_use)
        } else {
          inUse += Int(stats.size_in_use)
        }
      }
    }
    return MemoryReading(
      footprint: result == KERN_SUCCESS ? Int(info.phys_footprint) : 0,
      mallocInUse: inUse, purgeableInUse: purgeable)
  }
}

extension MemoryReading {
  /// The highest footprint of this process so far.
  static func peakFootprint() -> Int {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(
      MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
      pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    return result == KERN_SUCCESS ? Int(info.ledger_phys_footprint_peak) : 0
  }
}

/// Megabytes with one decimal, for the report.
func megabytes(_ bytes: Int) -> String {
  let tenths = (bytes * 10 + 524_288) / 1_048_576
  return "\(tenths / 10).\(abs(tenths % 10))"
}

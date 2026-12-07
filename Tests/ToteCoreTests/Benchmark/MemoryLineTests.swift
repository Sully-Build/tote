import Testing

/// AUDIT nice-to-have 12: in a full `swift test` run other tests free
/// memory while the benchmark runs, so its footprint growth came out as
/// "-607 MB", which a reader of the gate log takes for a bug. The number
/// is printed only when the benchmark runs alone; real memory numbers come
/// from `scripts/memory-benchmark.sh` (R14), which measures a process of
/// its own.
struct MemoryLineTests {
  @Test(arguments: [
    // (growth in bytes, run alone, line)
    (
      -636_485_632, false,
      "benchmark: memory growth: n/a in a full run (scripts/memory-benchmark.sh)"
    ),
    (
      52_428_800, false, "benchmark: memory growth: n/a in a full run (scripts/memory-benchmark.sh)"
    ),
    (52_428_800, true, "benchmark: memory growth: 50 MB"),
    (0, true, "benchmark: memory growth: 0 MB"),
    // Alone, memory can still go down (SQLite and malloc give pages
    // back): it reads as a fall, never as a negative growth.
    (-3_145_728, true, "benchmark: memory growth: none (fell by 3 MB)"),
  ])
  func theGrowthLineIsNeverANegativeNumber(growth: Int, alone: Bool, line: String) {
    #expect(Benchmark.memoryGrowthLine(growth, measuredAlone: alone) == line)
  }
}

import Foundation
import Testing

@testable import ToteCore

/// The card's "1 min ago" text and the day sections of the shelf row
/// (BUILD_PLAN S10). The calendar and the time are fixed, so the tests never
/// read the real clock or the Mac's time zone.
@Suite struct ShelfTimeTests {
  static var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
  }

  /// 2027-01-15 12:00:00 UTC.
  static let now = calendar.date(
    from: DateComponents(year: 2027, month: 1, day: 15, hour: 12))!

  static let relativeCases: [(TimeInterval, String)] = [
    (0, "just now"),
    (59, "just now"),
    // A clip from the future (the clock moved back) is still "just now".
    (-30, "just now"),
    (60, "1 min ago"),
    (119, "1 min ago"),
    (59 * 60 + 59, "59 min ago"),
    (3_600, "1 h ago"),
    (23 * 3_600 + 3_599, "23 h ago"),
    (86_400, "1 day ago"),
    (2 * 86_400, "2 days ago"),
    (29 * 86_400, "29 days ago"),
    (30 * 86_400, "1 mo ago"),
    (364 * 86_400, "12 mo ago"),
    (365 * 86_400, "1 yr ago"),
    (3 * 365 * 86_400, "3 yr ago"),
  ]

  @Test(arguments: relativeCases)
  func relativeTime(age: TimeInterval, expected: String) {
    let copied = Self.now.addingTimeInterval(-age)
    #expect(RelativeTime.text(for: copied, now: Self.now) == expected)
  }

  static let sectionCases: [(TimeInterval, ShelfSectionDay)] = [
    (0, .today),
    // 12:00 now, so 11 h 59 min ago is still today; 12 h 1 min is yesterday.
    (11 * 3_600 + 59 * 60, .today),
    (12 * 3_600 + 60, .yesterday),
    (36 * 3_600 - 1, .yesterday),
    (36 * 3_600 + 1, .previous7Days),
    // Day 7 back (the same weekday last week) is still in the 7 days.
    (7 * 86_400, .previous7Days),
    (8 * 86_400, .previous30Days),
    (30 * 86_400, .previous30Days),
    (31 * 86_400, .older),
    (400 * 86_400, .older),
    // From the future: today.
    (-3_600, .today),
  ]

  @Test(arguments: sectionCases)
  func sectionDay(age: TimeInterval, expected: ShelfSectionDay) {
    let copied = Self.now.addingTimeInterval(-age)
    #expect(ShelfSectionDay(for: copied, now: Self.now, calendar: Self.calendar) == expected)
  }

  @Test func sectionTitles() {
    #expect(
      ShelfSectionDay.allCases.map(\.title) == [
        "Today", "Yesterday", "Previous 7 Days", "Previous 30 Days", "Older",
      ])
  }

  @Test func theDayBoundaryFollowsTheCalendarsTimeZone() {
    // Now is 12:00 UTC, 21:00 in Tokyo. 13:30 UTC the day before is 22:30
    // the day before in Tokyo too; 16:00 UTC the day before is already
    // 01:00 today in Tokyo.
    var tokyo = Self.calendar
    tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    let lateYesterday = Self.now.addingTimeInterval(-(22 * 3_600 + 30 * 60))
    #expect(
      ShelfSectionDay(for: lateYesterday, now: Self.now, calendar: Self.calendar) == .yesterday)
    #expect(ShelfSectionDay(for: lateYesterday, now: Self.now, calendar: tokyo) == .yesterday)
    let earlyToday = Self.now.addingTimeInterval(-(20 * 3_600))
    #expect(ShelfSectionDay(for: earlyToday, now: Self.now, calendar: Self.calendar) == .yesterday)
    #expect(ShelfSectionDay(for: earlyToday, now: Self.now, calendar: tokyo) == .today)
  }

  // MARK: quick-paste badges

  @Test func theNewestTenClipsGetTheirShortcutNewestFirstWithZeroLast() {
    let ids: [Clip.ID] = Array(101...112)
    let slots = QuickPasteSlot.slots(newestFirst: ids)
    #expect(slots[101] == QuickPasteSlot(digit: 1))
    #expect(slots[109] == QuickPasteSlot(digit: 9))
    #expect(slots[110] == QuickPasteSlot(digit: 0))
    #expect(slots[111] == nil)
    #expect(slots[112] == nil)
    #expect(slots.count == 10)
    #expect(QuickPasteSlot(digit: 1).label == "^⌘1")
    #expect(QuickPasteSlot(digit: 0).label == "^⌘0")
  }

  /// The badge and S8's hotkeys agree on every digit: the clip a badge
  /// sits on is the clip that digit's hotkey pastes.
  @Test func everyBadgeMatchesTheHotkeyThatPastesIt() throws {
    let ids: [Clip.ID] = Array(1...10)
    let slots = QuickPasteSlot.slots(newestFirst: ids)
    for (index, id) in ids.enumerated() {
      let digit = try #require(slots[id]).digit
      #expect(HotkeyPlan.recentIndex(forDigit: digit) == index)
    }
  }

  @Test func fewerThanTenClipsGetOnlyTheirOwnSlots() {
    #expect(QuickPasteSlot.slots(newestFirst: []) == [:])
    #expect(QuickPasteSlot.slots(newestFirst: [7, 3]) == [7: .init(digit: 1), 3: .init(digit: 2)])
  }

  @Test func theDigitPicksTheClipBackForTheHotkey() {
    let ids: [Clip.ID] = Array(1...10)
    #expect(QuickPasteSlot(digit: 1).clip(in: ids) == 1)
    #expect(QuickPasteSlot(digit: 0).clip(in: ids) == 10)
    #expect(QuickPasteSlot(digit: 3).clip(in: [5, 6]) == nil)
  }
}

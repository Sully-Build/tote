import Foundation

/// The short age on a card ("1 min ago", DESIGN.md section 3).
///
/// Built by hand, not with `RelativeDateTimeFormatter`: that one changes
/// with the Mac's language and region, so snapshot tests would differ from
/// one machine to the next, and its long forms ("1 minute ago") do not fit
/// a card footer.
public enum RelativeTime {
  public static func text(for date: Date, now: Date) -> String {
    let seconds = Int(now.timeIntervalSince(date).rounded(.down))
    // A clip from the future (the clock moved back) reads as new.
    guard seconds >= 60 else { return "just now" }
    let minutes = seconds / 60
    if minutes < 60 { return "\(minutes) min ago" }
    let hours = minutes / 60
    if hours < 24 { return "\(hours) h ago" }
    let days = hours / 24
    if days < 30 { return days == 1 ? "1 day ago" : "\(days) days ago" }
    if days < 365 { return "\(days / 30) mo ago" }
    return "\(days / 365) yr ago"
  }
}

/// The day section a clip sits in on the shelf row ("Today", "Yesterday",
/// ...). Counted in calendar days of the user's calendar, not in 24-hour
/// steps, so a clip from 23:50 last night is "Yesterday" at 00:10.
public enum ShelfSectionDay: Int, Sendable, CaseIterable, Comparable {
  case today, yesterday, previous7Days, previous30Days, older

  public init(for date: Date, now: Date, calendar: Calendar) {
    let days =
      calendar.dateComponents(
        [.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)
      ).day ?? 0
    switch days {
    case ..<1: self = .today
    case 1: self = .yesterday
    case 2...7: self = .previous7Days
    case 8...30: self = .previous30Days
    default: self = .older
    }
  }

  public var title: String {
    switch self {
    case .today: "Today"
    case .yesterday: "Yesterday"
    case .previous7Days: "Previous 7 Days"
    case .previous30Days: "Previous 30 Days"
    case .older: "Older"
    }
  }

  public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// The `^⌘N` badge: Ctrl+Cmd+1 ... 9 paste the 9 newest clips and
/// Ctrl+Cmd+0 the 10th (DESIGN.md decision 13). The badge takes its digit
/// order from S8's `HotkeyPlan.recentIndex(forDigit:)`. The hotkeys register
/// their keys from a second table, `HotkeyPlan.digitCodesByIndex`;
/// `HotkeyPlanTests.digitsPasteFromTheNewest` pins both tables to the real
/// key codes, so a change to either fails a test and a badge never promises
/// a clip the key does not paste.
public struct QuickPasteSlot: Sendable, Hashable {
  /// 1 to 9, then 0 for the tenth clip.
  public let digit: Int

  public init(digit: Int) {
    precondition((0...9).contains(digit), "a quick-paste slot is a digit key")
    self.digit = digit
  }

  public static let count = 10

  public var label: String { "^⌘\(digit)" }

  /// Position in the newest-first list, from 0.
  var index: Int { HotkeyPlan.recentIndex(forDigit: digit) }

  /// The slot of each of the `count` newest clips. `newestFirst` is the
  /// whole history in copy order, never a search result: the hotkeys paste
  /// the newest clips whatever the shelf shows.
  public static func slots(newestFirst ids: [Clip.ID]) -> [Clip.ID: QuickPasteSlot] {
    var slots: [Clip.ID: QuickPasteSlot] = [:]
    for digit in 0...9 {
      let slot = QuickPasteSlot(digit: digit)
      if ids.indices.contains(slot.index) { slots[ids[slot.index]] = slot }
    }
    return slots
  }

  /// The clip this slot's hotkey pastes, if the history is long enough.
  public func clip(in newestFirst: [Clip.ID]) -> Clip.ID? {
    newestFirst.indices.contains(index) ? newestFirst[index] : nil
  }
}

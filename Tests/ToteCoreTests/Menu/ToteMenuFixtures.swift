import CoreGraphics

@testable import ToteCore

/// One menu with every kind of row: items, separators, a disabled item, a
/// destructive item and two submenus (one with ticks).
enum ToteMenuFixtures {
  static let menu = ToteMenu<String>([
    .action("Send to chat", "send"),  // 0
    .separator,  // 1
    .submenu(  // 2
      "Paste As",
      [.action("Plain Text", "plain"), .action("Uppercase", "upper")]),
    .separator,  // 3
    .action("Pin", "pin"),  // 4
    .action("Disabled", "off", isEnabled: false),  // 5
    .action("Favorite", "fav"),  // 6
    .separator,  // 7
    .submenu(  // 8
      "Categories",
      [
        .action("Brand", "c1", isChecked: true),  // 0
        .action("Replies", "c2"),  // 1
        .separator,  // 2
        .action("New Category…", "new"),  // 3
      ]),
    .separator,  // 9
    .action("Delete", "delete", role: .destructive),  // 10
  ])

  /// A screen in AppKit coordinates (origin bottom left, y up).
  static let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)

  /// The root menu at a fixed place, 200 pt wide.
  static var rootFrame: CGRect {
    let height = ToteMenuMetrics.height(of: menu.items.map(\.rowKind))
    return CGRect(x: 100, y: 900 - height, width: 200, height: height)
  }

  /// The centre of row `row` in a level shown at `frame`.
  static func center(
    of row: Int, in frame: CGRect, items: [ToteMenuItem<String>] = menu.items, x: CGFloat? = nil
  ) -> CGPoint {
    let rect = ToteMenuLayout.rowFrames(items.map(\.rowKind), in: frame)[row]
    return CGPoint(x: x ?? rect.midX, y: rect.midY)
  }

  static var pasteAs: [ToteMenuItem<String>] { menu.items[2].submenu!.items }
  static var categories: [ToteMenuItem<String>] { menu.items[8].submenu!.items }
}

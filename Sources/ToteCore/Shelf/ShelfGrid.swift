import CoreGraphics

/// How many cards fit across the expanded view, and how big each one is
/// (BUILD_PLAN S12). The cards stretch to fill the row, so there is no
/// ragged gap at the right edge, and keep the shelf card's shape.
public struct ShelfGridMetrics: Sendable, Equatable {
  /// A card narrower than this cannot show its footer (title, app icon,
  /// age and `^⌘N` badge) on one line.
  public static let minimumCardWidth: CGFloat = 200
  /// Between cards, across and down.
  public static let spacing: CGFloat = 12

  public let columns: Int
  public let cardSize: CGSize

  /// `width` is the width the grid has; `cardShape` is the shelf card,
  /// whose height-to-width ratio the grid cards keep.
  public init(width: CGFloat, cardShape: CGSize) {
    let width = max(width, 0)
    let fit = Int((width + Self.spacing) / (Self.minimumCardWidth + Self.spacing))
    columns = max(fit, 1)
    let cardWidth = max(
      ((width - CGFloat(columns - 1) * Self.spacing) / CGFloat(columns)).rounded(.down), 0)
    let ratio = cardShape.width > 0 ? cardShape.height / cardShape.width : 0
    cardSize = CGSize(width: cardWidth, height: (cardWidth * ratio).rounded())
  }
}

/// Where the arrow keys go in the expanded view's grid.
///
/// Cards are in day sections (Today, Yesterday, ...), and each section
/// starts a new row, so rows can be short. Up and Down keep the column and
/// cross into the section above or below; when the row there is shorter,
/// they land on its last card. Left and Right read across rows and
/// sections, like the shelf.
public struct ShelfGrid: Sendable, Equatable {
  public let columns: Int
  public let count: Int
  /// Index of the first card of each section, ascending, starting at 0.
  private let sectionStarts: [Int]

  public init(sectionStarts: [Int], count: Int, columns: Int) {
    self.sectionStarts = sectionStarts
    self.count = count
    self.columns = max(columns, 1)
  }

  /// The section starts of cards with these day headers: a header starts a
  /// section, and so does the first card.
  public static func sectionStarts(_ titles: [String?]) -> [Int] {
    titles.indices.filter { $0 == 0 || titles[$0] != nil }
  }

  /// The card a key moves to from `index`. `nil` when there is no card at
  /// all, or for Up on the top row: focus then goes to the search field.
  /// Down on the bottom row stays where it is.
  ///
  /// Costs a binary search over the sections, never a walk over the cards,
  /// so it stays quick however much history is loaded.
  public func index(moving move: ShelfMove, from index: Int) -> Int? {
    guard count > 0, !sectionStarts.isEmpty else { return nil }
    let index = min(max(index, 0), count - 1)
    switch move {
    case .previous: return max(index - 1, 0)
    case .next: return min(index + 1, count - 1)
    case .first: return 0
    case .last: return count - 1
    case .up: return up(from: index)
    case .down: return down(from: index)
    }
  }

  private func up(from index: Int) -> Int? {
    let section = self.section(of: index)
    let start = sectionStarts[section]
    let row = (index - start) / columns
    let column = (index - start) % columns
    if row > 0 {
      return start + (row - 1) * columns + column
    }
    guard section > 0 else { return nil }
    let above = sectionStarts[section - 1]
    let lastRowStart = above + (start - 1 - above) / columns * columns
    return min(lastRowStart + column, start - 1)
  }

  private func down(from index: Int) -> Int {
    let section = self.section(of: index)
    let start = sectionStarts[section]
    let end = section + 1 < sectionStarts.count ? sectionStarts[section + 1] : count
    let row = (index - start) / columns
    let column = (index - start) % columns
    let nextRowStart = start + (row + 1) * columns
    if nextRowStart < end {
      return min(nextRowStart + column, end - 1)
    }
    guard end < count else { return index }
    let belowEnd = section + 2 < sectionStarts.count ? sectionStarts[section + 2] : count
    return min(end + column, belowEnd - 1)
  }

  /// The section holding `index`: the last start at or before it.
  private func section(of index: Int) -> Int {
    var low = 0
    var high = sectionStarts.count - 1
    while low < high {
      let middle = (low + high + 1) / 2
      if sectionStarts[middle] <= index {
        low = middle
      } else {
        high = middle - 1
      }
    }
    return low
  }
}

/// One day of cards in the expanded grid: a header, then rows of cards.
public struct ShelfSection: Sendable, Equatable, Identifiable {
  public let title: String
  public let entries: [ShelfEntry]
  /// The first card's id, so a section keeps its identity in SwiftUI when
  /// other sections change.
  public var id: Clip.ID { entries[0].id }

  /// The entries split at their day headers. The first entry always has
  /// one (`ShelfModel.entries`).
  public static func group(_ entries: [ShelfEntry]) -> [ShelfSection] {
    let starts = ShelfGrid.sectionStarts(entries.map(\.sectionTitle))
    return starts.indices.map { index in
      let start = starts[index]
      let end = index + 1 < starts.count ? starts[index + 1] : entries.count
      return ShelfSection(
        title: entries[start].sectionTitle ?? "", entries: Array(entries[start..<end]))
    }
  }
}

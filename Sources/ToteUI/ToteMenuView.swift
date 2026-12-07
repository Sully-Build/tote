import AppKit
import SwiftUI
import ToteCore

/// One level of Tote's own menu (item R4a): black like the notch, the lit
/// row in the host's accent with the host's text colour on it, the host's
/// font, and corners from the host's radius (DESIGN.md decision 25). Draws
/// a `ToteMenuLevel`; which rows show, which is lit and what a pick does
/// are all decided in ToteCore. Row heights come from `ToteMenuMetrics`, so
/// the layout there knows where every row is.
struct ToteMenuLevelView: View {
  let level: ToteMenuLevel
  let theme: ShelfTheme
  let cornerRadius: CGFloat
  /// The panel's width; `nil` lays the menu out at its own width, for
  /// measuring.
  var width: CGFloat? = nil

  /// Red text on the black menu for a destructive row (R6's Delete). The
  /// lit row keeps the host's colours, so the highlight always reads the
  /// same.
  static let destructive = Color(.sRGB, red: 1, green: 0.42, blue: 0.4, opacity: 1)
  static let separator = Color.white.opacity(0.14)
  static let border = Color.white.opacity(0.16)

  private var shape: RoundedRectangle {
    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
  }

  var body: some View {
    let stack = VStack(alignment: .leading, spacing: 0) {
      ForEach(level.rows) { row in
        if row.kind == .separator {
          Self.separator
            .frame(height: 1)
            .padding(.horizontal, 10)
            .frame(height: ToteMenuMetrics.separatorHeight)
        } else {
          rowView(row)
        }
      }
    }
    .padding(.vertical, ToteMenuMetrics.padding)
    .background(Color.black, in: shape)
    .overlay { shape.strokeBorder(Self.border, lineWidth: 1) }
    if let width {
      stack.frame(width: width, alignment: .topLeading)
    } else {
      stack.fixedSize()
    }
  }

  private func rowView(_ row: ToteMenuRow) -> some View {
    HStack(spacing: 6) {
      Image(systemName: "checkmark")
        .font(.system(size: 11, weight: .semibold))
        .frame(width: 14)
        .opacity(row.isChecked ? 1 : 0)
      Text(row.title)
        .font(theme.font(size: 13))
        .lineLimit(1)
        .truncationMode(.tail)
      Spacer(minLength: 20)
      if row.kind == .submenu {
        // Lighter than the title, as macOS draws it (UI review round 1).
        Image(systemName: "chevron.right")
          .font(.system(size: 10, weight: .semibold))
          .opacity(row.isLit ? 1 : 0.6)
      }
    }
    .padding(.horizontal, 8)
    .frame(height: ToteMenuMetrics.rowHeight)
    .foregroundStyle(color(of: row))
    .background {
      if row.isLit {
        RoundedRectangle(
          // Never quite square, also inside a square host's menu (UI
          // review round 1).
          cornerRadius: max(2, cornerRadius - ToteMenuMetrics.padding), style: .continuous
        )
        .fill(theme.accent)
      }
    }
    .padding(.horizontal, ToteMenuMetrics.padding)
  }

  private func color(of row: ToteMenuRow) -> Color {
    if row.isLit { return theme.onAccent }
    if !row.isEnabled { return .white.opacity(0.35) }
    if row.isDestructive { return Self.destructive }
    return .white.opacity(0.92)
  }
}

/// A menu level's content in its panel: the SwiftUI drawing, and the
/// accessibility tree VoiceOver reads. The SwiftUI rows are drawings only;
/// this view gives VoiceOver a real menu (role menu) with one menu item per
/// row: its title, ticked or not, enabled or not, lit or not, and a press
/// that works like a click. Row frames come from `ToteMenuLayout`, the
/// same rows the drawing has.
final class ToteMenuContentView: NSView {
  private let hosting: NSHostingView<ToteMenuLevelView>
  private(set) var level: ToteMenuLevel
  private var rowElements: [ToteMenuRowElement] = []
  /// A row was pressed with VoiceOver: (row).
  var onPress: (Int) -> Void = { _ in }

  init(level: ToteMenuLevelView) {
    self.level = level.level
    hosting = NSHostingView(rootView: level)
    hosting.sizingOptions = []
    super.init(frame: .zero)
    hosting.autoresizingMask = [.width, .height]
    hosting.frame = bounds
    addSubview(hosting)
    rebuildElements()
  }

  required init?(coder: NSCoder) { fatalError("not used") }

  func update(_ view: ToteMenuLevelView) {
    hosting.rootView = view
    if view.level != level {
      level = view.level
      rebuildElements()
    }
  }

  override func layout() {
    super.layout()
    hosting.frame = bounds
    placeElements()
  }

  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    placeElements()
  }

  /// Each row's frame for VoiceOver's cursor, from the same layout as the
  /// drawing.
  private func placeElements() {
    for element in rowElements {
      element.setAccessibilityFrameInParentSpace(frame(ofRow: element.row.id))
    }
  }

  private func rebuildElements() {
    rowElements = level.rows.compactMap { row in
      guard row.kind != .separator else { return nil }
      return ToteMenuRowElement(row: row, parent: self) { [weak self] in self?.onPress(row.id) }
    }
    placeElements()
  }

  /// Each row's frame in this view (not flipped: y up, as the layout).
  func frame(ofRow id: Int) -> CGRect {
    let rows = ToteMenuLayout.rowFrames(level.rows.map(\.kind), in: bounds)
    return id < rows.count ? rows[id] : .zero
  }

  override func isAccessibilityElement() -> Bool { true }
  override func accessibilityRole() -> NSAccessibility.Role? { .menu }
  override func accessibilityLabel() -> String? { "Menu" }
  override func accessibilityChildren() -> [Any]? { rowElements }
}

/// One menu row for VoiceOver.
final class ToteMenuRowElement: NSAccessibilityElement {
  let row: ToteMenuRow
  private let press: @MainActor () -> Void

  init(row: ToteMenuRow, parent: ToteMenuContentView, press: @escaping @MainActor () -> Void) {
    self.row = row
    self.press = press
    super.init()
    setAccessibilityParent(parent)
  }

  override func accessibilityRole() -> NSAccessibility.Role? { .menuItem }
  override func accessibilityLabel() -> String? { row.title }
  /// The tick of a category, read as "checked".
  override func accessibilityValue() -> Any? { row.isChecked ? "checked" : nil }
  override func isAccessibilityEnabled() -> Bool { row.isEnabled }
  override func isAccessibilitySelected() -> Bool { row.isLit }
  override func accessibilityHelp() -> String? { row.kind == .submenu ? "Submenu" : nil }

  override func accessibilityPerformPress() -> Bool {
    guard row.isEnabled else { return false }
    // AppKit asks on the main thread.
    let press = self.press
    MainActor.assumeIsolated { press() }
    return true
  }
}

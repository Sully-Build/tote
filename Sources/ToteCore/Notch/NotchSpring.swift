/// Spring values for the notch shape, from DESIGN.md section 3. ToteUI
/// turns them into SwiftUI animations; they live here so a test pins them.
public struct NotchSpring: Equatable, Sendable {
  public let response: Double
  public let dampingFraction: Double
  /// SwiftUI's interactive spring, which blends smoothly when a new change
  /// starts before the last one settles (hover in, hover out, hover in).
  public let interactive: Bool

  public init(response: Double, dampingFraction: Double, interactive: Bool) {
    self.response = response
    self.dampingFraction = dampingFraction
    self.interactive = interactive
  }

  public static let open = NotchSpring(response: 0.42, dampingFraction: 0.8, interactive: false)
  /// Critically damped, so closing never overshoots past the notch outline.
  public static let close = NotchSpring(response: 0.45, dampingFraction: 1.0, interactive: false)
  public static let resize = NotchSpring(response: 0.38, dampingFraction: 0.8, interactive: true)

  /// The spring for a change that ends in `phase`. Only the end matters:
  /// peek to open and closed to open feel the same.
  public static func toward(_ phase: NotchPhase) -> NotchSpring {
    switch phase {
    case .open: .open
    case .closed: .close
    case .peek: .resize
    }
  }

  /// Switching between the shelf and the expanded view is a resize
  /// (DESIGN.md section 3), so it blends if the button is clicked again
  /// before the shape settles.
  public static let betweenSizes = resize
}

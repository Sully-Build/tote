import SwiftUI
import ToteCore

/// Draws the notch shape for one screen in one phase and size. It lays out
/// in the canvas of its size (`geometry.canvas(for:)`), anchored at the
/// window's top left; everything outside the shape stays transparent.
///
/// It decides nothing: phase and size come from `NotchModel`. `content` is
/// the shelf (S10) or the expanded view (S12); it shows only when open and
/// is clipped to the shape.
public struct NotchView<Content: View>: View {
  let geometry: NotchGeometry
  let phase: NotchPhase
  let size: NotchSize
  let content: Content

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  public init(
    geometry: NotchGeometry, phase: NotchPhase, size: NotchSize = .shelf,
    @ViewBuilder content: () -> Content
  ) {
    self.geometry = geometry
    self.phase = phase
    self.size = size
    self.content = content()
  }

  public var body: some View {
    let outline = geometry.outline(for: phase, size: size)
    let canvas = geometry.canvas(for: size)
    let bounds = geometry.localRect(outline.bounds)
    let shape = NotchShape(outline)

    ZStack(alignment: .topLeading) {
      Color.clear
      ZStack {
        shape.fill(Color.black)
        if phase == .open {
          content
            .padding(.horizontal, outline.flare)
            .transition(.opacity)
        }
      }
      .clipShape(shape)
      .frame(width: bounds.width, height: bounds.height)
      .offset(x: bounds.minX, y: bounds.minY)
    }
    // The canvas shrinks at once when the size goes back to the shelf; the
    // shape still springs up from the expanded height, drawn past the
    // canvas (frames do not clip) inside the window, which holds both.
    .frame(width: canvas.width, height: canvas.height, alignment: .topLeading)
    .animation(
      reduceMotion ? NotchSpring.reducedMotion : NotchSpring.toward(phase).animation, value: phase
    )
    .animation(
      reduceMotion ? NotchSpring.reducedMotion : NotchSpring.betweenSizes.animation, value: size)
  }
}

extension NotchView where Content == EmptyView {
  public init(geometry: NotchGeometry, phase: NotchPhase, size: NotchSize = .shelf) {
    self.init(geometry: geometry, phase: phase, size: size) { EmptyView() }
  }
}

extension NotchSpring {
  /// With "Reduce motion" on, the shape changes with a short ease instead of
  /// a spring that moves and overshoots. The spring values stay as they are.
  static let reducedMotion = Animation.easeInOut(duration: 0.15)

  /// The SwiftUI animation for these spring values.
  var animation: Animation {
    interactive
      ? .interactiveSpring(response: response, dampingFraction: dampingFraction)
      : .spring(response: response, dampingFraction: dampingFraction)
  }
}

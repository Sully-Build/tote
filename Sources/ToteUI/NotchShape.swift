// The notch path is adapted from DynamicNotchKit's `NotchShape`
// (https://github.com/MrKai77/DynamicNotchKit), MIT License,
// Copyright (c) 2024 Kai Azim. Changes: one shape for both the notch and the
// pill, corner radii clamped to the rect, and all three values animatable.
import SwiftUI
import ToteCore

/// The black outline of the notch window.
///
/// With a flare, the top corners curve outward into the menu bar, so the
/// shape reads as one piece with the camera housing (DESIGN.md section 3).
/// Without one, it is a pill: all four corners round inward. Draw it in
/// `NotchOutline.bounds` (the body plus both flares).
struct NotchShape: Shape {
  var flare: CGFloat
  var topCornerRadius: CGFloat
  var bottomCornerRadius: CGFloat

  init(_ outline: NotchOutline) {
    flare = outline.flare
    topCornerRadius = outline.topCornerRadius
    bottomCornerRadius = outline.bottomCornerRadius
  }

  var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
    get { AnimatablePair(flare, AnimatablePair(topCornerRadius, bottomCornerRadius)) }
    set {
      flare = newValue.first
      topCornerRadius = newValue.second.first
      bottomCornerRadius = newValue.second.second
    }
  }

  func path(in rect: CGRect) -> Path {
    let flare = max(0, min(flare, rect.width / 2, rect.height))
    let body = rect.insetBy(dx: flare, dy: 0)
    // A radius bigger than half the body would cross itself mid-spring.
    let limit = max(0, min(body.width / 2, body.height / 2))
    let bottom = max(0, min(bottomCornerRadius, limit))

    guard flare > 0 else {
      let top = max(0, min(topCornerRadius, limit))
      return UnevenRoundedRectangle(
        topLeadingRadius: top, bottomLeadingRadius: bottom,
        bottomTrailingRadius: bottom, topTrailingRadius: top, style: .continuous
      ).path(in: body)
    }

    var path = Path()
    path.move(to: CGPoint(x: rect.minX, y: rect.minY))
    path.addQuadCurve(
      to: CGPoint(x: body.minX, y: rect.minY + flare),
      control: CGPoint(x: body.minX, y: rect.minY))
    path.addLine(to: CGPoint(x: body.minX, y: rect.maxY - bottom))
    path.addQuadCurve(
      to: CGPoint(x: body.minX + bottom, y: rect.maxY),
      control: CGPoint(x: body.minX, y: rect.maxY))
    path.addLine(to: CGPoint(x: body.maxX - bottom, y: rect.maxY))
    path.addQuadCurve(
      to: CGPoint(x: body.maxX, y: rect.maxY - bottom),
      control: CGPoint(x: body.maxX, y: rect.maxY))
    path.addLine(to: CGPoint(x: body.maxX, y: rect.minY + flare))
    path.addQuadCurve(
      to: CGPoint(x: rect.maxX, y: rect.minY),
      control: CGPoint(x: body.maxX, y: rect.minY))
    path.closeSubpath()
    return path
  }
}

import AppKit
import SnapshotTesting
import SwiftUI
import Testing
import ToteCore

@testable import ToteUI

/// Renders `NotchView` offscreen with `ImageRenderer`: no window, no real
/// screen. The grey backdrop stands in for the menu bar and desktop so the
/// black shape and its outward top curves are visible in the image.
///
/// References live in `__Snapshots__/NotchViewSnapshotTests/`. A missing
/// reference is recorded and the test fails; a changed one fails. Record on
/// purpose only (AGENTS.md, testing rules).
@MainActor @Suite struct NotchViewSnapshotTests {
  nonisolated static let notchScreen = ScreenInfo(
    id: ScreenID(1), key: "BUILTIN-14",
    frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
    safeAreaTop: 32, auxiliaryTopLeftWidth: 664, auxiliaryTopRightWidth: 664)

  /// A small external screen keeps the pill images small.
  nonisolated static let pillScreen = ScreenInfo(
    id: ScreenID(2), key: "EXTERNAL",
    frame: CGRect(x: 0, y: 0, width: 1280, height: 800),
    safeAreaTop: 0, auxiliaryTopLeftWidth: nil, auxiliaryTopRightWidth: nil)

  static let cases: [(String, ScreenInfo, NotchStyle, NotchPhase)] = [
    ("notch-closed", notchScreen, .notch, .closed),
    ("notch-hover", notchScreen, .notch, .peek),
    ("notch-open", notchScreen, .notch, .open),
    ("pill-closed", pillScreen, .pill, .closed),
    ("pill-hover", pillScreen, .pill, .peek),
    ("pill-open", pillScreen, .pill, .open),
  ]

  /// One test, one reference per state, so the files read
  /// `states.notch-closed.png` and so on.
  @Test func states() throws {
    for (name, screen, style, phase) in Self.cases {
      let geometry = NotchGeometry.make(for: screen, style: style)
      let image = try #require(render(NotchView(geometry: geometry, phase: phase)))
      assertSnapshot(
        of: image, as: .image(precision: 1, perceptualPrecision: 0.98), named: name)
    }
  }

  /// S12: the open shape in the expanded size, on both kinds of screen.
  @Test func expanded() throws {
    for (name, screen, style) in [
      ("notch-expanded", Self.notchScreen, NotchStyle.notch),
      ("pill-expanded", Self.pillScreen, .pill),
    ] {
      let geometry = NotchGeometry.make(for: screen, style: style)
      let image = try #require(
        render(NotchView(geometry: geometry, phase: .open, size: .expanded)))
      assertSnapshot(
        of: image, as: .image(precision: 1, perceptualPrecision: 0.98), named: name)
    }
  }

  private func render(_ view: some View) -> NSImage? {
    let renderer = ImageRenderer(content: view.background(Color(white: 0.82)))
    renderer.scale = 2
    return renderer.nsImage
  }
}

import AppKit
import Testing
import ToteCore

@testable import ToteUI

/// B1: the controller gives each screen's shelf and preview panels the key
/// ability the model decides. Panels are created but never shown, and the
/// model runs on no real screen or mouse.
@MainActor @Suite struct NotchKeyAbilityTests {
  static let laptop = ScreenInfo(
    id: ScreenID(1), key: "BUILTIN-14",
    frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
    safeAreaTop: 32, auxiliaryTopLeftWidth: 664, auxiliaryTopRightWidth: 664)
  static let external = ScreenInfo(
    id: ScreenID(2), key: "EXTERNAL-27",
    frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440),
    safeAreaTop: 0, auxiliaryTopLeftWidth: nil, auxiliaryTopRightWidth: nil)

  /// One screen's shelf and preview panels.
  @MainActor struct Pair {
    let shelf = NotchPanel(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
    let preview = NotchPanel(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
  }

  @Test func onlyTheOpenScreensPanelsMayBecomeKey() {
    let model = NotchModel(scheduler: TaskNotchScheduler())
    model.update(screens: [Self.laptop, Self.external], settings: NotchScreenSettings())
    let laptop = Pair()
    let external = Pair()
    // As if left over from before: the pass must take it away.
    external.shelf.allowsKey = true
    external.preview.allowsKey = true

    func apply() {
      NotchWindowController.applyKeyAbility(
        of: model, on: Self.laptop.id, to: laptop.shelf, preview: laptop.preview)
      NotchWindowController.applyKeyAbility(
        of: model, on: Self.external.id, to: external.shelf, preview: external.preview)
    }

    model.openFromShortcut(pointerAt: CGPoint(x: 700, y: 500))
    apply()
    #expect(laptop.shelf.canBecomeKey && laptop.preview.canBecomeKey)
    #expect(!external.shelf.canBecomeKey && !external.preview.canBecomeKey)

    model.didPaste()
    apply()
    #expect(!laptop.shelf.canBecomeKey && !laptop.preview.canBecomeKey)
    #expect(!external.shelf.canBecomeKey && !external.preview.canBecomeKey)
  }

  /// A screen whose notch is off has no panels; a preview may be missing.
  @Test func aMissingPreviewIsFine() {
    let model = NotchModel(scheduler: TaskNotchScheduler())
    model.update(screens: [Self.laptop], settings: NotchScreenSettings())
    let shelf = NotchPanel(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
    model.openFromShortcut(pointerAt: CGPoint(x: 700, y: 500))
    NotchWindowController.applyKeyAbility(of: model, on: Self.laptop.id, to: shelf, preview: nil)
    #expect(shelf.canBecomeKey)
  }
}

import Foundation
import Testing

@testable import ToteCore

/// Category management and clip actions in the shelf model (BUILD_PLAN
/// S12): create, rename, recolour and delete categories; put clips in and
/// take them out; pin and favourite. Driven by `FakeShelfSource`.
@MainActor @Suite struct ShelfCategoryModelTests {
  typealias Fixture = ShelfModelTests

  static let brand = ClipCategory(id: 1, name: "Brand", position: 0, color: .teal)
  static let replies = ClipCategory(id: 2, name: "Replies", position: 1)

  let source: FakeShelfSource
  let model: ShelfModel
  let recorder = ShelfModelTests.ActionRecorder()

  init() {
    source = FakeShelfSource(Fixture.clips(4), categories: [Self.brand, Self.replies])
    model = ShelfModel(source: source, now: { Fixture.now }, calendar: Fixture.calendar)
    model.onAction = { [recorder] in recorder.actions.append($0) }
  }

  private func open() async {
    model.opened()
    await model.settle()
  }

  private func key(_ key: ShelfKey) -> Bool {
    model.handle(ShelfKeyPress(key))
  }

  // MARK: create

  @Test func thePlusChipOpensAnEmptyEditorInsteadOfCallingTheHost() async {
    await open()
    model.tap(.newCategory)
    #expect(model.editor == CategoryEditor(mode: .create(adding: nil)))
    #expect(model.editor?.title == "New category")
    #expect(recorder.actions.isEmpty)
  }

  @Test func savingANewCategoryMakesItAndAddsItsChipAtTheEnd() async {
    await open()
    model.newCategory()
    model.setEditorName("  Snippets ")
    model.setEditorColor(.pink)
    model.saveEditor()
    #expect(model.editor?.isSaving == true)
    await model.settle()

    #expect(source.writes == [.create("Snippets", .pink)])
    #expect(model.editor == nil)
    #expect(model.chips.suffix(2) == [.category(id: 3, name: "Snippets"), .newCategory])
    #expect(model.categories.last?.color == .pink)
    // Making a category does not change what the shelf shows.
    #expect(model.filter == .all)
  }

  @Test func aNewCategoryFromACardTakesThatCard() async {
    await open()
    model.newCategory(adding: 3)
    model.setEditorName("Keep")
    model.saveEditor()
    await model.settle()

    #expect(source.writes == [.create("Keep", nil), .member(3, 3, true)])
    #expect(model.cards.first { $0.id == 3 }?.categoryIDs == [3])
  }

  /// Review round 1: the category was made, but putting the card in it
  /// failed. Saving again must not make a second category (it would be
  /// "taken"); it only puts the card in.
  @Test func whenOnlyAddingTheCardFailsSavingAgainOnlyAddsTheCard() async {
    await open()
    source.set(failingMembers: true)
    model.newCategory(adding: 3)
    model.setEditorName("Keep")
    model.saveEditor()
    await model.settle()
    #expect(model.editor?.problem == .saveFailed)
    #expect(model.editor?.mode == .edit(3))
    #expect(model.editor?.name == "Keep")
    #expect(model.categories.map(\.name).contains("Keep"))

    source.set(failingMembers: false)
    model.saveEditor()
    await model.settle()
    #expect(model.editor == nil)
    #expect(source.writes == [.create("Keep", nil), .member(3, 3, true), .member(3, 3, true)])
    #expect(model.cards.first { $0.id == 3 }?.categoryIDs == [3])
  }

  @Test(arguments: [
    ("", CategoryNameProblem.empty),
    ("brand", .taken),
    (String(repeating: "x", count: 40), .tooLong),
  ])
  func aBadNameKeepsTheEditorOpenWithAReason(name: String, problem: CategoryNameProblem) async {
    await open()
    model.newCategory()
    model.setEditorName(name)
    model.saveEditor()
    await model.settle()

    #expect(model.editor?.problem == .name(problem))
    #expect(model.editor?.name == name)
    #expect(source.writes.isEmpty)
  }

  @Test func typingClearsTheReason() async {
    await open()
    model.newCategory()
    model.saveEditor()
    #expect(model.editor?.problem == .name(.empty))
    model.setEditorName("S")
    #expect(model.editor?.problem == nil)
  }

  @Test func aFailedSaveKeepsWhatWasTyped() async {
    await open()
    source.set(failingWrites: true)
    model.newCategory()
    model.setEditorName("Snippets")
    model.saveEditor()
    await model.settle()

    #expect(model.editor?.problem == .saveFailed)
    #expect(model.editor?.name == "Snippets")
    #expect(model.editor?.isSaving == false)
  }

  // MARK: edit

  @Test func editingStartsFromTheCategoryAsItIs() async {
    await open()
    model.editCategory(1)
    #expect(model.editor == CategoryEditor(mode: .edit(1), name: "Brand", color: .teal))
    #expect(model.editor?.title == "Edit category")
  }

  @Test func renameAndRecolourWriteOnlyWhatChanged() async {
    await open()
    model.editCategory(1)
    model.setEditorName("Brand kit")
    model.saveEditor()
    await model.settle()
    #expect(source.writes == [.rename(1, "Brand kit")])
    #expect(model.chips.contains(.category(id: 1, name: "Brand kit")))

    model.editCategory(1)
    model.setEditorColor(nil)
    model.saveEditor()
    await model.settle()
    #expect(source.writes.last == .recolour(1, nil))
    #expect(model.categories.first?.color == nil)
  }

  @Test func savingWithNoChangeWritesNothing() async {
    await open()
    model.editCategory(1)
    model.saveEditor()
    await model.settle()
    #expect(source.writes.isEmpty)
    #expect(model.editor == nil)
  }

  @Test func aCategoryKeepsItsOwnNameInAnotherCase() async {
    await open()
    model.editCategory(1)
    model.setEditorName("BRAND")
    model.saveEditor()
    await model.settle()
    #expect(source.writes == [.rename(1, "BRAND")])
  }

  @Test func editingACategoryThatIsGoneDoesNothing() async {
    await open()
    model.editCategory(99)
    #expect(model.editor == nil)
  }

  // MARK: delete

  @Test func deleteAsksOnceThenDeletes() async {
    await open()
    model.editCategory(2)
    model.askToDelete()
    #expect(model.editor?.isConfirmingDelete == true)
    #expect(source.writes.isEmpty)
    model.confirmDelete()
    await model.settle()

    #expect(source.writes == [.delete(2)])
    #expect(model.editor == nil)
    #expect(!model.chips.contains(.category(id: 2, name: "Replies")))
  }

  @Test func theChipMenuCanGoStraightToTheDeleteQuestion() async {
    await open()
    model.deleteCategory(1)
    #expect(model.editor?.mode == .edit(1))
    #expect(model.editor?.isConfirmingDelete == true)
  }

  @Test func deletingTheShownCategoryGoesBackToAll() async {
    source.add(1, to: 2)
    await open()
    model.tap(.category(id: 2, name: "Replies"))
    await model.settle()
    #expect(model.cards.map(\.id) == [1])

    model.deleteCategory(2)
    model.confirmDelete()
    await model.settle()
    #expect(model.filter == .all)
    #expect(model.cards.count == 4)
  }

  @Test func aNewCategoryCannotBeDeleted() async {
    await open()
    model.newCategory()
    #expect(model.editor?.canDelete == false)
    model.askToDelete()
    #expect(model.editor?.isConfirmingDelete == false)
  }

  @Test func aFailedDeleteSaysSoAndKeepsTheCategory() async {
    await open()
    source.set(failingWrites: true)
    model.deleteCategory(1)
    model.confirmDelete()
    await model.settle()
    #expect(model.editor?.problem == .deleteFailed)
    #expect(model.categories.contains { $0.id == 1 })
  }

  // MARK: Esc and keys while editing

  @Test func escClosesTheDeleteQuestionThenTheEditorThenLetsTheNotchClose() async {
    await open()
    model.deleteCategory(1)
    #expect(model.escape())
    #expect(model.editor?.isConfirmingDelete == false)
    #expect(model.editor != nil)
    #expect(model.escape())
    #expect(model.editor == nil)
    #expect(!model.escape())
  }

  @Test func whileEditingTheShelfLeavesKeysToTheEditor() async {
    await open()
    model.newCategory()
    #expect(!key(.right))
    #expect(!key(.enter))
    #expect(!key(.character("a")))
    #expect(model.selection == 1)
    #expect(model.searchText.isEmpty)
    #expect(recorder.actions.isEmpty)
  }

  @Test func openingTheNotchAgainDropsAnUnsavedEditor() async {
    await open()
    model.newCategory()
    model.setEditorName("half")
    model.opened()
    #expect(model.editor == nil)
  }

  // MARK: clips in categories

  @Test func theCardMenuTicksTheCategoriesTheClipIsIn() async {
    source.add(2, to: 2)
    await open()
    let menu = model.menu(for: 2)
    #expect(
      menu?.categories == [
        ShelfCardMenu.Category(id: 1, name: "Brand", color: .teal, isMember: false),
        ShelfCardMenu.Category(id: 2, name: "Replies", color: nil, isMember: true),
      ])
    #expect(menu?.pinTitle == "Pin")
    #expect(menu?.favouriteTitle == "Add to Favorites")
    #expect(model.menu(for: 99) == nil)
  }

  @Test func pickingACategoryInTheMenuPutsTheClipInOrTakesItOut() async {
    await open()
    model.toggle(category: 1, for: 3)
    await model.settle()
    #expect(source.members(of: 1) == [3])
    #expect(model.menu(for: 3)?.categories.first?.isMember == true)

    model.toggle(category: 1, for: 3)
    await model.settle()
    #expect(source.members(of: 1) == [])
    #expect(source.writes == [.member(3, 1, true), .member(3, 1, false)])
  }

  @Test func takingAClipOutOfTheShownCategoryRemovesItsCard() async {
    source.add(1, to: 1)
    source.add(2, to: 1)
    await open()
    model.tap(.category(id: 1, name: "Brand"))
    await model.settle()
    #expect(model.cards.map(\.id) == [1, 2])

    model.toggle(category: 1, for: 1)
    await model.settle()
    #expect(model.cards.map(\.id) == [2])
    #expect(model.selection == 2)
  }

  // MARK: pin and favourite

  @Test func pinToggles() async {
    await open()
    model.togglePin(2)
    await model.settle()
    #expect(source.clip(2)?.isPinned == true)
    #expect(model.cards.first { $0.id == 2 }?.isPinned == true)
    #expect(model.menu(for: 2)?.pinTitle == "Unpin")

    model.togglePin(2)
    await model.settle()
    #expect(source.clip(2)?.isPinned == false)
  }

  @Test func theMenuFavouriteTitleFollowsTheStar() async {
    await open()
    model.toggleFavourite(1)
    await model.settle()
    #expect(model.menu(for: 1)?.favouriteTitle == "Remove from Favorites")
  }
}

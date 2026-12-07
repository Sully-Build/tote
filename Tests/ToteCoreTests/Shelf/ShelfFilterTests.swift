import Testing

@testable import ToteCore

/// The chip row (DESIGN.md section 3, row 2) and how a chip and the search
/// text combine into one store query.
@Suite struct ShelfFilterTests {
  static let colors = ClipCategory(id: 4, name: "Colors", position: 1)
  static let email = ClipCategory(id: 2, name: "Email templates", position: 0)

  @Test func theChipsComeInTheirFixedOrderWithCategoriesByPosition() {
    #expect(
      ShelfChip.row(categories: [Self.colors, Self.email]) == [
        .favourites, .types, .screenshots, .all,
        .category(id: 2, name: "Email templates"), .category(id: 4, name: "Colors"),
        .newCategory,
      ])
    #expect(
      ShelfChip.row(categories: []) == [
        .favourites, .types, .screenshots, .all, .newCategory,
      ])
  }

  static let selectedCases: [(ShelfFilter, [ShelfChip])] = [
    (.all, [.all]),
    (.favourites, [.favourites]),
    (.screenshots, [.screenshots]),
    (.kind(.link), [.types]),
    (.category(4), [.category(id: 4, name: "Colors")]),
  ]

  @Test(arguments: selectedCases)
  func exactlyOneChipIsSelected(filter: ShelfFilter, selected: [ShelfChip]) {
    let row = ShelfChip.row(categories: [Self.colors, Self.email])
    #expect(row.filter { $0.isSelected(by: filter) } == selected)
  }

  static let tapCases: [(ShelfChip, ShelfFilter, ShelfFilter?)] = [
    // A chip picks its filter...
    (.favourites, .all, .favourites),
    (.screenshots, .all, .screenshots),
    (.category(id: 4, name: "Colors"), .all, .category(4)),
    (.all, .favourites, .all),
    // ...and a second tap on a selected chip goes back to All.
    (.favourites, .favourites, .all),
    (.category(id: 4, name: "Colors"), .category(4), .all),
    (.all, .all, .all),
    // The types chip opens its menu and "+" asks for a new category; neither
    // changes the filter by itself.
    (.types, .all, nil),
    (.newCategory, .all, nil),
  ]

  @Test(arguments: tapCases)
  func tappingAChip(chip: ShelfChip, current: ShelfFilter, expected: ShelfFilter?) {
    #expect(chip.filter(afterTapWhen: current) == expected)
  }

  @Test func theTypesMenuListsEveryKindWithItsName() {
    #expect(
      ClipKind.allCases.map(\.menuTitle) == [
        "Text", "Links", "Images", "Files", "Colors", "Code", "JSON",
      ])
  }

  // MARK: chip + search text

  static let queryCases: [(ShelfFilter, String, SearchQuery?)] = [
    (.all, "", SearchQuery()),
    (.all, "invoice @image", SearchQuery(terms: ["invoice"], kinds: [.image])),
    (.favourites, "invoice", SearchQuery(terms: ["invoice"], favouritesOnly: true)),
    (.screenshots, "", SearchQuery(screenshotsOnly: true)),
    (.screenshots, "@image", SearchQuery(kinds: [.image], screenshotsOnly: true)),
    (.category(4), "a", SearchQuery(terms: ["a"], category: 4)),
    // The types chip and typed `@type` words must both hold.
    (.kind(.link), "", SearchQuery(kinds: [.link])),
    (.kind(.link), "@link", SearchQuery(kinds: [.link])),
    (.kind(.link), "@link @image", SearchQuery(kinds: [.link])),
    // When they cannot both hold, nothing matches and the store is not asked.
    (.kind(.link), "@image", nil),
    (.screenshots, "@text", nil),
  ]

  @Test(arguments: queryCases)
  func chipAndSearchText(filter: ShelfFilter, text: String, expected: SearchQuery?) {
    #expect(filter.query(searchText: text) == expected)
  }
}

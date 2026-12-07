import SwiftUI
import ToteCore

/// The expanded view's cards (BUILD_PLAN S12, DESIGN.md decision 19): a
/// grid under a header per day, scrolling down, faded at the top and
/// bottom edges. Column count and card size come from `ShelfGridMetrics`;
/// the model hears the column count so Up and Down move a whole row.
struct ShelfGridView: View {
  let model: ShelfModel
  let resources: ShelfResources

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  static let edgeFade: CGFloat = 14

  var body: some View {
    GeometryReader { geometry in
      let metrics = ShelfGridMetrics(
        width: geometry.size.width, cardShape: resources.theme.cardSize)
      grid(metrics)
        .onChange(of: metrics.columns, initial: true) { _, columns in
          model.gridColumns = columns
        }
    }
  }

  private func grid(_ metrics: ShelfGridMetrics) -> some View {
    var cardResources = resources
    cardResources.theme.cardSize = metrics.cardSize
    let columns = Array(
      repeating: GridItem(.fixed(metrics.cardSize.width), spacing: ShelfGridMetrics.spacing),
      count: metrics.columns)
    return ScrollViewReader { proxy in
      ScrollView(.vertical, showsIndicators: false) {
        LazyVStack(alignment: .leading, spacing: 14) {
          ForEach(ShelfSection.group(model.entries)) { section in
            VStack(alignment: .leading, spacing: 6) {
              Text(section.title)
                .font(resources.theme.font(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
                .frame(height: ShelfView.Layout.header)
              LazyVGrid(
                columns: columns, alignment: .leading, spacing: ShelfGridMetrics.spacing
              ) {
                ForEach(section.entries) { entry in
                  ShelfCardCell(model: model, card: entry.card, resources: cardResources)
                    .id(entry.id)
                }
              }
            }
          }
        }
        .padding(.vertical, Self.edgeFade)
      }
      .mask(VerticalFade(height: Self.edgeFade))
      .padding(.vertical, -Self.edgeFade)
      .onChange(of: model.selection) { _, selection in
        guard let selection else { return }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
          // No anchor: scroll only as far as it takes to show the card.
          proxy.scrollTo(selection)
        }
      }
    }
  }
}

/// Grey card shapes while the first page loads, in the grid's layout.
struct LoadingGrid: View {
  let theme: ShelfTheme

  var body: some View {
    GeometryReader { geometry in
      let metrics = ShelfGridMetrics(width: geometry.size.width, cardShape: theme.cardSize)
      VStack(alignment: .leading, spacing: 6) {
        Capsule()
          .fill(Color.white.opacity(0.1))
          .frame(width: 48, height: 10)
          .frame(height: ShelfView.Layout.header)
        VStack(alignment: .leading, spacing: ShelfGridMetrics.spacing) {
          ForEach(0..<2, id: \.self) { _ in
            HStack(spacing: ShelfGridMetrics.spacing) {
              ForEach(0..<metrics.columns, id: \.self) { _ in
                RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous)
                  .fill(Color.white.opacity(0.07))
                  .frame(width: metrics.cardSize.width, height: metrics.cardSize.height)
              }
            }
          }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .clipped()
    }
    .accessibilityLabel("Loading clips")
  }
}

/// Opaque in the middle, clear at the top and bottom edges.
private struct VerticalFade: View {
  let height: CGFloat

  var body: some View {
    VStack(spacing: 0) {
      LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
        .frame(height: height)
      Color.black
      LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
        .frame(height: height)
    }
  }
}

/// One card with everything the pointer can do to it: click, hover, the
/// host's buttons, the eye and star buttons, and the card menu (right click
/// and three dots). Shared by the shelf's row and the expanded grid.
struct ShelfCardCell: View {
  let model: ShelfModel
  let card: ShelfCard
  let resources: ShelfResources

  /// The card with each button sent to its model intent. Its own property
  /// so a test can press each button and check the intent it reaches (R1
  /// review 1: a host button sent to the preview went unnoticed).
  var cardView: ShelfCardView {
    ShelfCardView(
      card: card, isSelected: model.isSelected(card.id),
      showsButtons: model.showsButtons(on: card.id), resources: resources,
      hostButtons: model.cardButtons(for: card.id),
      showsMore: model.showsMoreButton(on: card.id),
      moreMenu: cardMenu,
      onPreview: { model.togglePreview(of: card.id) },
      onFavourite: { model.toggleFavourite(card.id) },
      onHostButton: { model.pressCardButton($0, on: card.id) }
    )
  }

  /// The card's one menu: the right click and the three dots (R3) both
  /// open this.
  var cardMenu: CardMenuContent { CardMenuContent(model: model, id: card.id) }

  var body: some View {
    cardView
      .onTapGesture { model.click(card.id) }
      // Drag-out (S13), from the shelf row and the expanded grid alike.
      .shelfCardDrag(card, resources: resources)
      .onHover { inside in model.hover(card.id, inside: inside) }
      .onAppear { model.cardAppeared(card.id) }
      .contextMenu { cardMenu }
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(model.isSelected(card.id) ? [.isButton, .isSelected] : .isButton)
  }
}

/// A card's right-click menu (S12, S16, audit 2): draws `ShelfCardMenu.items` in
/// order and sends each pick to `ShelfModel.choose`. Which entries show,
/// their order and every title are decided in ToteCore.
struct CardMenuContent: View {
  let model: ShelfModel
  let id: Clip.ID

  var body: some View {
    if let menu = model.menu(for: id) {
      ForEach(Array(menu.items.enumerated()), id: \.offset) { _, item in
        switch item {
        case .host(let action):
          Button(action.label) { model.choose(item, on: id) }
        case .pin(let title), .favourite(let title):
          Button(title) { model.choose(item, on: id) }
        case .divider:
          Divider()
        case .pasteAs:
          Menu("Paste As") {
            ForEach(menu.pasteOptions, id: \.title) { option in
              Button(option.title) { model.paste(id, as: option.variant) }
            }
          }
        case .categories:
          Menu("Categories") {
            ForEach(menu.categories) { category in
              Toggle(
                category.name,
                isOn: Binding(
                  get: { category.isMember },
                  set: { _ in model.toggle(category: category.id, for: id) }))
            }
            if !menu.categories.isEmpty { Divider() }
            Button("New Category…") { model.newCategory(adding: id) }
          }
        case .delete(let title):
          Button(title, role: .destructive) { model.choose(item, on: id) }
        }
      }
    }
  }
}

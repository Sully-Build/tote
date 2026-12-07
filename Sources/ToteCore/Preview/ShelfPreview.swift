import CoreGraphics
import Foundation

/// One row of the preview details ("HEX  #E07A5F").
public struct PreviewDetailRow: Sendable, Equatable {
  public var label: String
  public var value: String
  /// Colour values are drawn in monospace so their digits line up.
  public var monospaced: Bool

  public init(label: String, value: String, monospaced: Bool = false) {
    self.label = label
    self.value = value
    self.monospaced = monospaced
  }
}

/// One entry of the "move to category" menu.
public struct PreviewCategory: Sendable, Equatable, Identifiable {
  public var id: ClipCategory.ID
  public var name: String
  /// The clip is in this category (a check mark in the menu).
  public var isMember: Bool

  public init(id: ClipCategory.ID, name: String, isMember: Bool) {
    self.id = id
    self.name = name
    self.isMember = isMember
  }
}

/// The large preview, per kind.
public enum PreviewBody: Sendable, Equatable {
  /// The details have not arrived yet.
  case loading
  /// The details could not be read (the clip was deleted, the store failed).
  case failed
  case text(String)
  /// Code or JSON, monospace, indentation kept.
  case code(String)
  case link(address: String, domain: String?)
  /// `nil` when the text is not a colour Tote can read.
  case color(ShelfColor?)
  /// The picture (`nil` when there is none to show) and the text OCR found.
  case image(CGImage?, text: String?)
  /// The listed names, and "and 12 more" when the copy holds more. Above
  /// them, the picture of the first file (item R8) once Quick Look made
  /// one; `nil` while it loads and when there is none (a missing file).
  case files(names: [String], more: String?, picture: FilePicture? = nil)
}

/// Everything the preview panel draws (BUILD_PLAN S11, DESIGN.md section
/// 3): the "move to category" menu, the type chip, the large preview and
/// the details for the kind. Built from the card (known at once) and the
/// details (loaded when the panel opens on the clip).
public struct ShelfPreview: Sendable, Equatable, Identifiable {
  public let id: Clip.ID
  public let kind: ClipKind
  /// The type chip: "Text", "Link", "Files", ...
  public let typeTitle: String
  public let body: PreviewBody
  public let details: [PreviewDetailRow]
  /// Says when the preview shows only part of the text.
  public let note: String?
  /// Every category in shelf order, the clip's own marked.
  public let categories: [PreviewCategory]
  /// The menu works only once the clip's own categories are known, so a
  /// pick never acts on a guess.
  public let canMoveToCategory: Bool

  /// `filePicture` is the answer for a file clip's first file (item R8).
  public init(
    card: ShelfCard, detail: ClipPreviewDetail?, failed: Bool, categories: [ClipCategory],
    filePicture: FilePictureOutcome? = nil
  ) {
    id = card.id
    kind = card.kind
    typeTitle = Self.typeTitle(card)
    let members = detail?.categoryIDs ?? []
    self.categories =
      categories
      .sorted { ($0.position, $0.id) < ($1.position, $1.id) }
      .map { PreviewCategory(id: $0.id, name: $0.name, isMember: members.contains($0.id)) }
    canMoveToCategory = detail != nil && !categories.isEmpty

    guard let detail else {
      body = failed ? .failed : .loading
      details = []
      note = nil
      return
    }
    let text = detail.text ?? ""
    switch card.kind {
    case .text:
      body = .text(text.trimmingCharacters(in: .whitespacesAndNewlines))
      details = [Self.characters(detail.textLength)]
      note = Self.cutNote(shown: text, of: detail.textLength, suffix: "")
    case .code, .json:
      body = .code(ShelfCard.trimmingBlankLines(text))
      details = [Self.characters(detail.textLength)]
      note = Self.cutNote(shown: text, of: detail.textLength, suffix: "")
    case .link:
      let address = text.trimmingCharacters(in: .whitespacesAndNewlines)
      let domain = ShelfCard.host(of: address)
      body = .link(address: address, domain: domain)
      details =
        [
          detail.linkTitle.map { PreviewDetailRow(label: "Title", value: ShelfCard.cut($0)) },
          domain.map { PreviewDetailRow(label: "Domain", value: $0) },
        ].compactMap { $0 }
      note = nil
    case .color:
      let copied = text.trimmingCharacters(in: .whitespacesAndNewlines)
      let color = ShelfColor(previewText: copied)
      body = .color(color)
      var rows = [PreviewDetailRow(label: "Copied", value: ShelfCard.cut(copied), monospaced: true)]
      if let color {
        let formats = ColorFormats(color)
        rows += [
          PreviewDetailRow(label: "HEX", value: formats.hex, monospaced: true),
          PreviewDetailRow(label: "RGB", value: formats.rgb, monospaced: true),
          PreviewDetailRow(label: "CMYK", value: formats.cmyk, monospaced: true),
          PreviewDetailRow(label: "HSL", value: formats.hsl, monospaced: true),
        ]
      }
      details = rows
      note = nil
    case .image:
      let found = detail.ocrText.flatMap { text -> String? in
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
      }
      body = .image(detail.picture?.image, text: found)
      var rows: [PreviewDetailRow] = []
      if let picture = detail.picture {
        if let width = picture.pixelWidth, let height = picture.pixelHeight {
          rows.append(PreviewDetailRow(label: "Resolution", value: "\(width) × \(height) px"))
        }
        rows.append(PreviewDetailRow(label: "Size", value: Self.bytes(picture.byteCount)))
      }
      switch detail.ocrState {
      case .pending:
        rows.append(PreviewDetailRow(label: "Text found", value: "Reading…"))
      case .failed:
        rows.append(PreviewDetailRow(label: "Text found", value: "Could not read"))
      case .done where found != nil:
        rows.append(
          PreviewDetailRow(
            label: "Text found", value: "\(Self.number(detail.ocrLength)) characters"))
      default:
        break
      }
      details = rows
      note =
        found == nil
        ? nil
        : Self.cutNote(
          shown: detail.ocrText ?? "", of: detail.ocrLength, suffix: " of the text found")
    case .file:
      let capped = detail.fileCount > PreviewLimits.fileCountCap
      let count = capped ? PreviewLimits.fileCountCap : detail.fileCount
      let rest = count - detail.fileNames.count
      var picture: FilePicture?
      if case .picture(let made) = filePicture { picture = made }
      body = .files(
        names: detail.fileNames,
        more: rest > 0 ? "and \(Self.number(rest))\(capped ? "+" : "") more" : nil,
        picture: picture)
      details =
        [
          PreviewDetailRow(label: "Files", value: Self.number(count) + (capped ? "+" : "")),
          detail.folder.map { PreviewDetailRow(label: "Folder", value: $0) },
        ].compactMap { $0 }
      note = nil
    }
  }

  static func typeTitle(_ card: ShelfCard) -> String {
    switch card.kind {
    case .text: "Text"
    case .code: "Code"
    case .json: "JSON"
    case .link: "Link"
    case .image: "Image"
    case .color: "Color"
    case .file:
      if case .files(let count) = card.content, count > 1 { "Files" } else { "File" }
    }
  }

  private static func characters(_ count: Int) -> PreviewDetailRow {
    PreviewDetailRow(label: "Characters", value: number(count))
  }

  /// "Showing the first 10,000 of 25,000 characters." when the shown text
  /// is a cut of a longer one.
  private static func cutNote(shown: String, of length: Int, suffix: String) -> String? {
    let shownCount = shown.unicodeScalars.count
    guard length > shownCount else { return nil }
    return "Showing the first \(number(shownCount)) of \(number(length)) characters\(suffix)."
  }

  /// Fixed US grouping, like the card's file count, so the text does not
  /// change with the Mac's region.
  static func number(_ value: Int) -> String {
    value.formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US")))
  }

  static func bytes(_ count: Int) -> String {
    Int64(count).formatted(.byteCount(style: .file).locale(Locale(identifier: "en_US")))
  }
}

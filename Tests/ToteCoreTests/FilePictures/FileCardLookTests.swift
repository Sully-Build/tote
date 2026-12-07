import CoreGraphics
import Foundation
import Testing

@testable import ToteCore

/// What a file card draws (item R8), as a table: the first file's answer
/// and the file count in, the face and the stack sign out.
@Suite struct FileCardLookTests {
  typealias F = FilePictureFixtures

  struct Row: CustomTestStringConvertible, Sendable {
    let name: String
    let fileCount: Int
    let outcome: FilePictureOutcome?
    let face: FileCardLook.Face
    let stack: Bool
    var testDescription: String { name }
  }

  static let rows: [Row] = [
    // A picture of the content fills the card.
    Row(
      name: "one file, picture", fileCount: 1, outcome: .picture(F.photo),
      face: .picture(F.photo.image), stack: false),
    // A folder (or a type Quick Look cannot draw) gets its icon, centred.
    Row(
      name: "one folder, icon", fileCount: 1, outcome: .picture(F.icon),
      face: .icon(F.icon.image), stack: false),
    // Today's plain icon whenever there is no picture: never a blank card.
    Row(name: "loading", fileCount: 1, outcome: nil, face: .symbol("doc"), stack: false),
    Row(name: "missing", fileCount: 1, outcome: .missing, face: .symbol("doc"), stack: false),
    Row(name: "unreadable", fileCount: 1, outcome: .failed, face: .symbol("doc"), stack: false),
    Row(name: "timed out", fileCount: 1, outcome: .timedOut, face: .symbol("doc"), stack: false),
    // 2 or more files: the first file's picture and the stack sign.
    Row(
      name: "two files, picture", fileCount: 2, outcome: .picture(F.photo),
      face: .picture(F.photo.image), stack: true),
    Row(
      name: "three, folder first", fileCount: 3, outcome: .picture(F.icon),
      face: .icon(F.icon.image), stack: true),
    Row(
      name: "two, missing", fileCount: 2, outcome: .missing, face: .symbol("doc.on.doc"),
      stack: true),
    Row(
      name: "two, timed out", fileCount: 2, outcome: .timedOut, face: .symbol("doc.on.doc"),
      stack: true),
    // Very many files: still only the first file's picture.
    Row(
      name: "10,001 files", fileCount: PreviewLimits.fileCountCap + 1,
      outcome: .picture(F.photo), face: .picture(F.photo.image), stack: true),
    // A clip whose names could not be read counts 0: no stack.
    Row(name: "no files", fileCount: 0, outcome: nil, face: .symbol("doc"), stack: false),
  ]

  @Test(arguments: rows)
  func theFaceAndTheStackSign(row: Row) {
    let look = FileCardLook(fileCount: row.fileCount, outcome: row.outcome)
    #expect(look.face == row.face)
    #expect(look.showsStack == row.stack)
    #expect(look.isFullBleed == (row.face == .picture(F.photo.image)))
  }

  @Test(arguments: [(0, false), (1, false), (2, true), (3, true), (10_000, true)])
  func theStackSignIsForTwoOrMoreFiles(count: Int, stack: Bool) {
    #expect(FilePictureRules.showsStack(fileCount: count) == stack)
  }

  @Test func aFolderAsksForItsIconOnly() {
    #expect(FilePictureRules.iconOnly(FileStamp(modified: nil, byteCount: nil, isFolder: true)))
    #expect(!FilePictureRules.iconOnly(FileStamp(modified: nil, byteCount: 9, isFolder: false)))
  }

  @Test func eachSizeHasItsCap() {
    #expect(FilePictureSize.card.maxPixelSize == 520)
    #expect(FilePictureSize.preview.maxPixelSize == PreviewLimits.pictureMaxPixelSize)
  }

  @Test func aPictureCostsItsDecodedBytes() {
    let image = F.image(width: 30, height: 20)
    #expect(FilePicture(image: image, kind: .content).cost == image.bytesPerRow * 20)
  }
}

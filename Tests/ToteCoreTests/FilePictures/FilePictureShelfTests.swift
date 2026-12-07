import Foundation
import Testing

@testable import ToteCore

/// Item R8 through the shelf: the store gives a file card its first file,
/// the preview panel shows the first file's larger picture and cancels its
/// request when it moves on, and a delete drops the clip's pictures.
@MainActor @Suite(.timeLimit(.minutes(1))) struct FilePictureShelfTests {
  typealias F = FilePictureFixtures

  let maker = FakeFilePictureMaker()

  static func fileCard(
    _ id: Clip.ID, url: URL?, count: Int = 1, names: [String] = ["Report.pdf"]
  ) -> ShelfCard {
    ShelfCard(
      ShelfItem(
        clip: ShelfModelTests.clip(id, kind: .file), fileNames: names, fileCount: count,
        firstFileURL: url),
      now: ShelfModelTests.now, slot: nil)
  }

  // MARK: the card

  @Test func aFileCardKeepsItsFirstFileAndOtherKindsHaveNone() {
    #expect(Self.fileCard(1, url: F.report).firstFileURL == F.report)
    let text = ShelfCard(
      ShelfItem(clip: ShelfModelTests.clip(2), firstFileURL: F.report),
      now: ShelfModelTests.now, slot: nil)
    #expect(text.firstFileURL == nil)
  }

  @Test func theStoreGivesTheFirstFileOfACopy() throws {
    let store = try StoreFixtures.inMemoryStore(clock: ManualClock(), blobs: FakeBlobStore())
    let names = (1...5_000).map { "File \($0).txt" }
    let clip = try store.insert(
      NewClip(
        items: [[.init(type: PasteboardType("public.file-url"), data: Data("not a url".utf8))]]
          + names.map { name in
            [
              .init(
                type: PasteboardType("public.file-url"),
                data: Data(URL(fileURLWithPath: "/Users/ana/\(name)").absoluteString.utf8))
            ]
          },
        kind: .file, text: nil, sourceApp: "com.apple.finder")
    ).clip
    let item = try #require(try store.shelfItems(for: [clip], fileNameLimit: 3).first)
    // The first file the store can read as a file URL; one only.
    #expect(item.firstFileURL == URL(fileURLWithPath: "/Users/ana/File 1.txt"))
    #expect(ClipStore.fileURL(fromURLData: Data("https://example.com/a.png".utf8)) == nil)
  }

  // MARK: the preview

  private func previewModel(_ pictures: FilePictures) -> ShelfPreviewModel {
    let detail = ClipPreviewDetail(fileNames: ["Report.pdf"], fileCount: 1, folder: "/Users/ana")
    let model = ShelfPreviewModel(source: FakePreviewSource([1: detail, 2: detail]))
    model.filePictures = pictures
    return model
  }

  @Test func thePreviewShowsTheLargerPictureOfTheFirstFile() async {
    maker.set(F.report, F.stamp(), picture: F.photo)
    let model = previewModel(FilePictures(maker: maker))
    model.show(Self.fileCard(1, url: F.report), categories: [])
    await model.settle()

    #expect(
      model.state?.body == .files(names: ["Report.pdf"], more: nil, picture: F.photo))
    #expect(maker.pictureCalls.map(\.maxPixelSize) == [PreviewLimits.pictureMaxPixelSize])
    // The rows are as before.
    #expect(
      model.state?.details == [
        PreviewDetailRow(label: "Files", value: "1"),
        PreviewDetailRow(label: "Folder", value: "/Users/ana"),
      ])
  }

  @Test func aMissingFileShowsTheNamesOnly() async {
    maker.set(F.report, .missing)
    let model = previewModel(FilePictures(maker: maker))
    model.show(Self.fileCard(1, url: F.report), categories: [])
    await model.settle()
    #expect(model.state?.body == .files(names: ["Report.pdf"], more: nil, picture: nil))
  }

  /// Arrowing on: the old clip's request is cancelled, its late answer is
  /// never shown.
  @Test func movingOnCancelsThePictureRequest() async {
    maker.set(F.report, F.stamp(), picture: F.photo)
    maker.holdPictures(.untilCancelled)
    let model = previewModel(
      FilePictures(maker: maker, sleep: { _ in try await Task.sleep(for: .seconds(86_400)) }))
    model.show(Self.fileCard(1, url: F.report), categories: [])
    #expect(await eventually { maker.pictureCalls.count == 1 })

    model.show(Self.fileCard(2, url: nil), categories: [])
    let cancelled = await eventually { maker.cancels == 1 }
    #expect(cancelled)
    if !cancelled { maker.releaseAll() }
    await model.settle()
    #expect(model.state?.id == 2)
    #expect(model.state?.body == .files(names: ["Report.pdf"], more: nil, picture: nil))
  }

  @Test func closingThePanelCancelsThePictureRequest() async {
    maker.set(F.report, F.stamp(), picture: F.photo)
    maker.holdPictures(.untilCancelled)
    let model = previewModel(
      FilePictures(maker: maker, sleep: { _ in try await Task.sleep(for: .seconds(86_400)) }))
    model.show(Self.fileCard(1, url: F.report), categories: [])
    #expect(await eventually { maker.pictureCalls.count == 1 })

    model.show(nil, categories: [])
    let cancelled = await eventually { maker.cancels == 1 }
    #expect(cancelled)
    if !cancelled { maker.releaseAll() }
    await model.settle()
    #expect(model.state == nil)
  }

  @Test func aPreviewWithoutFilePicturesListsTheNames() async {
    let model = ShelfPreviewModel(
      source: FakePreviewSource([1: ClipPreviewDetail(fileNames: ["a.txt"], fileCount: 1)]))
    model.show(Self.fileCard(1, url: F.report), categories: [])
    await model.settle()
    #expect(model.state?.body == .files(names: ["a.txt"], more: nil))
    #expect(maker.lookupCalls.isEmpty)
  }

  // MARK: delete (R6)

  @Test func deletingAFileCardDropsItsPicturesFromTheCache() async {
    maker.set(F.report, F.stamp(), picture: F.photo)
    let other = URL(fileURLWithPath: "/Users/ana/Other.pdf")
    maker.set(other, F.stamp(), picture: F.other)
    let pictures = FilePictures(maker: maker)
    let source = FakeShelfSource(ShelfModelTests.clips(3))
    let model = ShelfModel(
      source: source, scheduler: FakeScheduler(), now: { ShelfModelTests.now },
      calendar: ShelfModelTests.calendar)
    model.filePictures = pictures
    #expect(model.preview.filePictures === pictures)
    model.opened()
    await model.settle()
    _ = await pictures.load(F.report, size: .card, clipID: 2)
    _ = await pictures.load(other, size: .card, clipID: 3)

    model.delete(2)
    #expect(pictures.current(F.report, size: .card) == nil)
    #expect(pictures.current(other, size: .card) == .picture(F.other))
    await model.settle()
  }
}

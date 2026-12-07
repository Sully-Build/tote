import Foundation
import Testing

@testable import ToteCore

/// R14b: after a drain that read images, the OCR worker asks malloc to give
/// the freed pages back. Vision's reads left 28 to 46 MB of freed but held
/// memory in the R14 benchmark. A drain that read nothing asks nothing.
@Suite(.timeLimit(.minutes(1))) struct OCRMemoryReliefTests {
  let clock = ManualClock()
  let blobs = FakeBlobStore()

  private func image(_ byte: UInt8) -> NewClip {
    NewClip(
      items: [[.init(type: .init("public.png"), data: Data([byte, 1, 2]))]], kind: .image,
      text: nil, sourceApp: nil)
  }

  @Test(arguments: [0, 1, 3])
  func aDrainThatReadImagesGivesMemoryBackOnce(images: Int) async throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    for index in 0..<images { try store.insert(image(UInt8(index))) }
    let relief = FakeMemoryRelief()
    let worker = OCRWorker(
      store: store, recognizer: FakeRecognizer(text: "x"), relief: relief, sleep: neverTimesOut)

    let read = await worker.drain()

    #expect(read == images)
    #expect(relief.calls == (images > 0 ? 1 : 0))
  }
}

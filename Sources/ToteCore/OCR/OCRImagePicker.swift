import Foundation

/// Picks which stored representation of an image clip OCR reads.
public enum OCRImagePicker {
  /// Image types Vision reads, best first. PNG first: a screenshot on the
  /// clipboard carries both PNG and a much larger TIFF of the same pixels,
  /// and reading the smaller one is faster. PDF is left out: Vision does not
  /// read it as an image.
  public static let imageTypes: [String] = [
    "public.png",
    "public.jpeg",
    "public.heic",
    "public.heif",
    "public.tiff",
    "com.compuserve.gif",
    "org.webmproject.webp",
    "com.microsoft.bmp",
  ]

  /// The representation to read: in the first item that has an image type,
  /// the best image type. `nil` when no item has one.
  public static func pick(_ representations: [StoredRepresentation]) -> StoredRepresentation? {
    let images = representations.filter { imageTypes.contains($0.type.rawValue) }
    guard let firstItem = images.map(\.item).min() else { return nil }
    return images.filter { $0.item == firstItem }.min { a, b in
      rank(a) < rank(b)
    }
  }

  private static func rank(_ representation: StoredRepresentation) -> Int {
    imageTypes.firstIndex(of: representation.type.rawValue) ?? .max
  }
}

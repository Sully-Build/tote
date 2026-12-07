import Foundation
import QuickLookThumbnailing

/// The real `FilePictureMaker` (item R8): file metadata from the file
/// system, pictures from Quick Look's thumbnail service, the one Finder
/// uses. Tote's own code never opens a file: Quick Look reads it in its
/// own process, and the picture comes back in memory. Nothing is written
/// to disk and nothing is logged (AGENTS.md rule 7: a path is clip content).
public struct QuickLookFilePictures: FilePictureMaker {
  /// Metadata reads at once. A read on a dead network disk can block its
  /// thread for minutes; this caps the threads such reads can hold, and the
  /// reads behind them wait in the queue, not on a thread.
  static let lookupWidth = 4

  private static let lookups: OperationQueue = {
    let queue = OperationQueue()
    queue.name = "Tote file picture lookups"
    queue.maxConcurrentOperationCount = lookupWidth
    queue.qualityOfService = .utility
    return queue
  }()

  public init() {}

  public func lookup(_ url: URL) async -> FileLookup {
    let once = OnceAnswer<FileLookup>()
    let operation = BlockOperation { once.finish(Self.stamp(atPath: url.path)) }
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        once.install(continuation) { operation.cancel() }
        Self.lookups.addOperation(operation)
      }
    } onCancel: {
      // The caller has stopped waiting; a read not started yet never runs.
      operation.cancel()
      once.finish(.missing)
    }
  }

  /// The metadata of the file at `path` (a symbolic link is followed).
  /// Reads no content.
  static func stamp(atPath path: String) -> FileLookup {
    let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    do {
      let attributes = try FileManager.default.attributesOfItem(atPath: resolved)
      return .found(
        FileStamp(
          modified: attributes[.modificationDate] as? Date,
          byteCount: (attributes[.size] as? NSNumber)?.int64Value,
          isFolder: attributes[.type] as? FileAttributeType == .typeDirectory))
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return .missing
    } catch {
      return .unreadable
    }
  }

  public func picture(of url: URL, maxPixelSize: Int, iconOnly: Bool) async -> FilePicture? {
    let side = CGFloat(maxPixelSize) / 2
    let request = Unchecked(
      QLThumbnailGenerator.Request(
        fileAt: url, size: CGSize(width: side, height: side), scale: 2,
        representationTypes: iconOnly ? .icon : .all))
    let once = OnceAnswer<FilePicture?>()
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        once.install(continuation)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request.value) {
          representation, _ in
          once.finish(
            representation.map {
              FilePicture(image: $0.cgImage, kind: $0.type == .icon ? .icon : .content)
            })
        }
      }
    } onCancel: {
      QLThumbnailGenerator.shared.cancel(request.value)
      once.finish(nil)
    }
  }
}

/// A request object Quick Look made, passed to its own cancel call from
/// the cancellation handler. Quick Look's generator is thread-safe.
private struct Unchecked<Value>: @unchecked Sendable {
  let value: Value
  init(_ value: Value) { self.value = value }
}

import Foundation
import QuickLookThumbnailing

/// The real `FilePictureMaker` (item R8): file metadata from the file
/// system, pictures from Quick Look's thumbnail service, the one Finder
/// uses. Tote's own code never opens a file: Quick Look reads it in its
/// own process, and the picture comes back in memory. Tote writes nothing
/// to disk; macOS's Quick Look service may keep the thumbnail in its own
/// protected system cache, as it does for Finder. Nothing is logged
/// (AGENTS.md rule 7: a path is clip content).
public struct QuickLookFilePictures: FilePictureMaker {
  /// Metadata reads at once. A read on a dead network disk can block its
  /// thread for minutes; this caps the threads such reads can hold, and the
  /// reads behind them wait in the queue, not on a thread.
  static let lookupWidth = 4
  static let lookupQueueName = "Tote file picture lookups"

  static func makeLookupQueue() -> OperationQueue {
    configure(OperationQueue())
  }

  /// Name, cap and priority of a lookup queue. Tests set up their own
  /// counting queue with it, so they check the same cap.
  @discardableResult
  static func configure(_ queue: OperationQueue) -> OperationQueue {
    queue.name = lookupQueueName
    queue.maxConcurrentOperationCount = lookupWidth
    queue.qualityOfService = .utility
    return queue
  }

  /// One queue for the whole helper, so the cap holds across every card.
  static let sharedLookups = makeLookupQueue()

  private let stamp: @Sendable (String) -> FileLookup
  /// Readable so a test can check the live maker uses the capped queue.
  let lookups: OperationQueue

  public init() {
    self.init(stamp: Self.stamp(atPath:), queue: Self.sharedLookups)
  }

  /// Tests pass a read that blocks (a dead disk) and their own queue.
  init(stamp: @escaping @Sendable (String) -> FileLookup, queue: OperationQueue) {
    self.stamp = stamp
    self.lookups = queue
  }

  public func lookup(_ url: URL) async -> FileLookup {
    let once = OnceAnswer<FileLookup>()
    let stamp = stamp
    let operation = BlockOperation { once.finish(stamp(url.path)) }
    let lookups = lookups
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        once.install(continuation) { operation.cancel() }
        lookups.addOperation(operation)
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

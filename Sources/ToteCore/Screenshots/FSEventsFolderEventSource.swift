import CoreServices
import Foundation

/// Folder events from FSEvents, delivered on the main queue. `watch` is
/// called on the access worker (B2): `realpath` touches the volume.
public struct FSEventsFolderEventSource: FolderEventSource {
  /// How long FSEvents gathers events before it calls back. Short, so a
  /// screenshot shows up in the shelf about as fast as the macOS thumbnail.
  public static let latency: CFTimeInterval = 0.2

  public init() {}

  public func watch(
    _ folder: URL, onEvents: @escaping @MainActor @Sendable ([FolderEvent]) -> Void
  ) -> (any FolderWatch)? {
    // FSEvents reports real paths (`/private/var/...` for `/var/...`); events
    // are mapped back to the folder as the caller named it.
    guard let realPath = realpath(folder.path, nil) else { return nil }
    let realFolder = String(cString: realPath)
    free(realPath)
    let box = EventBox(
      folder: folder.standardizedFileURL, realFolder: realFolder, handler: onEvents)

    var context = FSEventStreamContext(
      version: 0, info: Unmanaged.passUnretained(box).toOpaque(),
      retain: { info in
        guard let info else { return nil }
        _ = Unmanaged<EventBox>.fromOpaque(info).retain()
        return info
      },
      release: { info in
        guard let info else { return }
        Unmanaged<EventBox>.fromOpaque(info).release()
      },
      copyDescription: nil)

    let flags = FSEventStreamCreateFlags(
      kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
        | kFSEventStreamCreateFlagNoDefer)
    guard
      let stream = FSEventStreamCreate(
        kCFAllocatorDefault, fsEventsCallback, &context, [realFolder] as CFArray,
        FSEventStreamEventId(kFSEventStreamEventIdSinceNow), Self.latency, flags)
    else { return nil }
    FSEventStreamSetDispatchQueue(stream, DispatchQueue.main)
    guard FSEventStreamStart(stream) else {
      FSEventStreamInvalidate(stream)
      FSEventStreamRelease(stream)
      return nil
    }
    return StreamHandle(stream)
  }
}

/// Owned by the stream (retain and release in the context), so a late
/// callback never sees a freed box. Every field is a constant, and the
/// handler is only called on the main queue.
private final class EventBox: Sendable {
  let folder: URL
  let realFolder: String
  let handler: @MainActor @Sendable ([FolderEvent]) -> Void

  init(
    folder: URL, realFolder: String,
    handler: @escaping @MainActor @Sendable ([FolderEvent]) -> Void
  ) {
    self.folder = folder
    self.realFolder = realFolder
    self.handler = handler
  }

  func events(paths: [String], flags: [FSEventStreamEventFlags]) -> [FolderEvent] {
    let lost = FSEventStreamEventFlags(
      kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
        | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged)
    var events: [FolderEvent] = []
    for (path, flag) in zip(paths, flags) {
      if flag & lost != 0 {
        if events.last != .rescan { events.append(.rescan) }
      } else if path.hasPrefix(realFolder + "/") {
        let rest = path.dropFirst(realFolder.count + 1)
        events.append(.changed(folder.appendingPathComponent(String(rest))))
      }
    }
    return events
  }
}

private func fsEventsCallback(
  _ stream: ConstFSEventStreamRef, _ info: UnsafeMutableRawPointer?, _ count: Int,
  _ paths: UnsafeMutableRawPointer, _ flags: UnsafePointer<FSEventStreamEventFlags>,
  _ ids: UnsafePointer<FSEventStreamEventId>
) {
  guard let info else { return }
  let box = Unmanaged<EventBox>.fromOpaque(info).takeUnretainedValue()
  let pathList = (Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String]) ?? []
  let events = box.events(
    paths: pathList, flags: Array(UnsafeBufferPointer(start: flags, count: count)))
  guard !events.isEmpty else { return }
  // The stream's queue is the main queue.
  MainActor.assumeIsolated { box.handler(events) }
}

/// Made on the access worker, cancelled on the main actor. The lock makes
/// a second cancel a no-op. `@unchecked Sendable`: the stream reference is
/// only touched under the lock.
private final class StreamHandle: FolderWatch, @unchecked Sendable {
  private let lock = NSLock()
  private var stream: FSEventStreamRef?

  init(_ stream: FSEventStreamRef) { self.stream = stream }

  func cancel() {
    lock.lock()
    let stream = self.stream
    self.stream = nil
    lock.unlock()
    guard let stream else { return }
    FSEventStreamStop(stream)
    FSEventStreamInvalidate(stream)
    FSEventStreamRelease(stream)
  }
}

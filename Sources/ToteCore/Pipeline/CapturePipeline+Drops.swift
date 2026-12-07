import Foundation

/// Drops into the notch (item R2a). A drop takes a copy's path from the
/// rules on (S4 → S5 → S2, on the worker), so pause, the never-stored and
/// skipped types, the ignore list, the size limit and the pattern checks
/// hold for it too, a new image waits for OCR (W2), and the shelf and
/// status hear about the clip the same way (`onEvent`, `onChange`). A drop
/// never writes the clipboard (R2 decision 4).
extension CapturePipeline {
  /// `.notReady` or `.skipped(_)` when a drag with these types, from
  /// `sourceApp`, would be refused now; `nil` when it may be dropped. Reads
  /// nothing from the drag but the type list the caller passes, so the drop
  /// target can call it on every drag enter or move.
  ///
  /// A `nil` here is not a promise: the size limit and the pattern checks
  /// need content, and run only in `takeDrop`.
  public func dropRefusal(types: [[PasteboardType]], sourceApp: SourceApp?) -> DropOutcome? {
    guard let rules else { return .notReady }
    return DropIntake.refusal(types: types, sourceApp: sourceApp, rules: rules).map {
      .skipped($0)
    }
  }

  /// Takes one drop: reads it now, on the main actor, then stores it on the
  /// worker. Call it from the drop target's `performDragOperation`, while
  /// the drag still holds its data; a read after that method returns may
  /// find the data gone (file promises in particular).
  ///
  /// `done` runs exactly once, on the main actor, with the final outcome:
  /// before this method returns when the drop is refused while reading,
  /// after the store otherwise.
  ///
  /// - Parameters:
  ///   - sourceApp: the app the drag came from, when known. Used for the
  ///     ignore list and shown on the card. A drag's own
  ///     `org.nspasteboard.source` marker wins.
  ///   - files: resolves Finder's file reference URLs to paths.
  /// - Returns: `true` when the drop was read and handed to the store (the
  ///   drag may be accepted); `false` when it was refused now.
  @discardableResult
  public func takeDrop(
    _ drop: any DropSource, sourceApp: SourceApp?,
    files: any FileReferenceResolver = SystemFileReferenceResolver(),
    then done: @escaping @MainActor (DropOutcome) -> Void
  ) -> Bool {
    // The rules of the moment the drop is read, as for a copy.
    guard let rules else {
      done(.notReady)
      return false
    }
    let read = DropIntake.read(
      drop, rules: rules, sourceApp: sourceApp, files: files, at: captureClock.now())
    switch read {
    case .skipped(let reason):
      if case .rule(let rule) = reason { report(.skippedByRules(rule)) }
      done(.skipped(reason))
      return false
    case .copy(let copy):
      let store = self.store
      worker.run(
        { Self.process(copy, rules: rules, store: store) },
        then: { [weak self] outcome in
          self?.finish(outcome)
          done(DropOutcome(outcome.event))
        })
      return true
    }
  }
}

extension DropOutcome {
  /// A drop's pipeline event, as the drop target hears it.
  init(_ event: PipelineEvent) {
    switch event {
    case .stored(let id, _): self = .stored(id)
    case .skippedByRules(let reason): self = .skipped(.rule(reason))
    // A drop never meets the watcher, and a sweep or a clear is not a clip;
    // any other event means the clip was not stored.
    case .skippedByCapture, .swept, .cleared, .failed: self = .failed
    }
  }
}

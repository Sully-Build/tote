import Foundation

/// Clips made by the shelf's tools (S15): a picked colour, captured text.
/// They take a copy's path from the rules on (S4 → S5 → S2, on the worker),
/// so pause, skipped types, the ignore list, the size limit and the pattern
/// checks hold for them too, and the shelf and status hear about the new
/// clip the same way (`onEvent`, `onChange`).
extension CapturePipeline: ToolClipSink {
  public func refusal(forToolTextFrom sourceApp: SourceApp?) -> ToolOutcome? {
    guard let rules else { return .notReady }
    let candidate = CopyCandidate(
      types: [ToolClip.textType.rawValue], sourceAppBundleID: sourceApp?.bundleID)
    if case .skip(let reason) = CaptureFilter.decide(candidate, rules: rules) {
      return .skipped(reason)
    }
    return nil
  }

  public func storeToolClip(_ copy: CapturedCopy) async -> ToolOutcome {
    // The rules of the moment the clip is stored, as for a copy.
    guard let rules else { return .notReady }
    let store = self.store
    return await withCheckedContinuation { continuation in
      worker.run(
        { Self.process(copy, rules: rules, store: store) },
        then: { [weak self] outcome in
          self?.finish(outcome)
          continuation.resume(returning: ToolOutcome(outcome.event))
        })
    }
  }
}

extension ToolOutcome {
  /// A tool clip's pipeline event, as the tool reports it.
  init(_ event: PipelineEvent) {
    switch event {
    case .stored(let id, _): self = .stored(id)
    case .skippedByRules(let reason): self = .skipped(reason)
    // A tool clip never meets the watcher, and a sweep or a clear is not a clip; any
    // other event means the clip was not stored.
    case .skippedByCapture, .swept, .cleared, .failed: self = .failed(.store)
    }
  }
}

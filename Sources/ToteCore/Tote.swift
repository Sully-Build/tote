/// Library-wide constants. The helper reports `version` to the host in the
/// `hello` message (S1), so a host can refuse a helper it was not built for.
public enum Tote {
  /// Bumped on release. Kept in step with `npm/package.json`.
  public static let version = "0.1.0"
}

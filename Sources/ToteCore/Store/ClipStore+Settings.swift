import Foundation
import GRDB

extension ClipStore {
  /// Reads a stored setting, or `nil` if none was written under `key`.
  /// Values are JSON, so a later field with a default can be added to a
  /// settings type without a migration.
  public func setting<Value: Decodable>(_ type: Value.Type, forKey key: String) throws -> Value? {
    let data = try database.read { db in
      try Data.fetchOne(db, sql: "SELECT value FROM settings WHERE key = ?", arguments: [key])
    }
    return try data.map { try JSONDecoder().decode(type, from: $0) }
  }

  /// Writes a setting, replacing any value under `key`.
  public func setSetting<Value: Encodable>(_ value: Value, forKey key: String) throws {
    let data = try JSONEncoder().encode(value)
    try database.write { db in
      try db.execute(
        sql:
          "INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
        arguments: [key, data])
    }
  }
}

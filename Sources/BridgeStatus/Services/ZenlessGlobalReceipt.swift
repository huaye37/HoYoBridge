import CryptoKit
import Foundation
import SQLite3

/// The 3.4.0 full list also contains depots not selected by the global launcher.
/// Only the observed, exact difference may be omitted. Missing evidence falls
/// back to the complete list, never to trusting an engine status by itself.
enum ZenlessGlobalReceipt {
  private struct Category: Decodable { let fileName: String; let category: String }

  static func exclusions(root: URL, prefix: URL, files: [OfficialPackageReceipt.Entry],
    manifest: Data, categories: Data) -> Set<String> {
    guard SHA256.hash(data: manifest).map({ String(format: "%02x", $0) }).joined()
      == "7467d4db742bcdf61464b0995d4eed6060dd1ce86d88b54a28f67a6075fa06b3",
      SHA256.hash(data: categories).map({ String(format: "%02x", $0) }).joined()
      == "a47c79d1e2861f74a1f1e2b0b4007013efae501be03888e3e9192e4b3732b4e5",
      let selected = selectedFiles(root: root, prefix: prefix) else { return [] }
    var optional = Set<String>()
    let decoder = JSONDecoder()
    for line in categories.split(separator: 10) {
      guard let item = try? decoder.decode(Category.self, from: line) else { return [] }
      if ["300002", "300003", "300004"].contains(item.category) { optional.insert(item.fileName) }
    }
    guard optional.count == 252, Set(files.map(\.remoteName)).subtracting(selected) == optional else { return [] }
    return optional
  }

  static func selectedFiles(root: URL, prefix: URL) -> Set<String>? {
    guard OfficialGameVersion.installed(at: root, for: .zenlessZoneZeroGlobal) == "3.4.0" else { return nil }
    let database = prefix.appending(path:
      "drive_c/users/crossover/AppData/Roaming/Cognosphere/HYP/1_0/modules/sophon/sophon_db/chunk.db")
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK else { return nil }
    var statement: OpaquePointer?
    defer { sqlite3_finalize(statement) }
    let sql = """
      SELECT file_id, file_status FROM depot_file_data
      WHERE package_id = 'qsoIbfMm4x' AND build_id = 'pMwNdJWhCPVE'
      AND file_ver = '3.4.0' AND install_dir = ? LIMIT 50001
      """
    let path = "Z:" + root.path.replacingOccurrences(of: "/", with: "\\")
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
      sqlite3_bind_text(statement, 1, path, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK
    else { return nil }
    var selected = Set<String>()
    while true {
      switch sqlite3_step(statement) {
      case SQLITE_ROW:
        guard selected.count < 50_000, sqlite3_column_int(statement, 1) == 1,
          let value = sqlite3_column_text(statement, 0), selected.insert(String(cString: value)).inserted else { return nil }
      case SQLITE_DONE: return selected
      default: return nil
      }
    }
  }
}

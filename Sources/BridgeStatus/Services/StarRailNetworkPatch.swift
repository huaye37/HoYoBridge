import BridgeCore
import CryptoKit
import Darwin
import Foundation
import SQLite3

/// Read the manifests selected by the installed CN launcher. Older launchers,
/// other languages and ambiguous builds stay on the normal update path.
struct StarRailNetworkPatch: Sendable {
  struct Selection: Equatable, Sendable {
    let source: String
    let target: String
    let gameBytes: UInt64
    let voiceBytes: UInt64
    var total: UInt64 { gameBytes + voiceBytes }

    init?(info: [String: Any], source: String, target: String, directory: URL) {
      guard OfficialDownloadPolicy.matches(info, client: .starRail),
        info["status"] as? String == "need_update", info["result"] as? String == "success",
        info["installPath"] as? String == "Z:" + directory.path.replacingOccurrences(of: "/", with: "\\"),
        info["version"] as? String == source,
        OfficialGameVersion.compare(local: source, latest: target) == .orderedAscending,
        let game = info["gamePackage"] as? [String: Any],
        let voices = info["voicePackages"] as? [[String: Any]], voices.count == 1,
        voices[0]["lang"] as? String == "zh-cn", GamePreDownload.flag(voices[0]["required"]) == true,
        let g = OfficialDownloadPolicy.bytes(game["size"]), let v = OfficialDownloadPolicy.bytes(voices[0]["size"]),
        g > 0, v > 0, g <= 64_000_000_000, v <= 16_000_000_000,
        g + v == OfficialDownloadPolicy.bytes(info["packageSize"]) else { return nil }
      self.source = source
      self.target = target
      gameBytes = g
      voiceBytes = v
    }
  }

  struct Object: Sendable, Equatable {
    let name: String
    let size: UInt64
    let url: URL
  }
  let objects: [Object]
  let total: UInt64

  static func resolve(prefix: URL, selection: Selection) throws -> Self? {
    let module = prefix.appending(path: "drive_c/users/crossover/AppData/Roaming/miHoYo/HYP/1_1/modules/sophon")
    let dbURL = module.appending(path: "sophon_db/chunk_manifest.db")
    guard !RuntimeComponentPreflight.entry(at: dbURL, under: prefix, directory: false).blocksUse else { return nil }
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK else { return nil }
    let query = """
      SELECT build_id, depot_id, depot_manifest_id, depot_manifest_uncompressed_size,
        depot_manifest_url_prefix, depot_manifest_md5, depot_manifest_compressed_size
      FROM depot_manifest WHERE package_id = 'Je5DM3y6Q2' AND version = ?
        AND depot_id IN ('10054', '10055') AND depot_manifest_encryption = 0
        AND depot_manifest_compression = 1 LIMIT 17
      """
    var statement: OpaquePointer?
    defer { sqlite3_finalize(statement) }
    guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK,
      sqlite3_bind_text(statement, 1, selection.target, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK
    else { return nil }
    var objects = [Object]()
    var depots = Set<String>()
    var build: String?
    var index: String?
    var count = 0
    while true {
      let result = sqlite3_step(statement)
      if result == SQLITE_DONE { break }
      count += 1
      guard count <= 16, result == SQLITE_ROW else { return nil }
      func field(_ i: Int32) -> String {
        guard sqlite3_column_bytes(statement, i) <= 512, let text = sqlite3_column_text(statement, i) else { return "" }
        return String(cString: text)
      }
      let depot = field(1), name = field(2), url = field(4), checksum = field(5)
      let decoded = sqlite3_column_int64(statement, 3), bytes = sqlite3_column_int64(statement, 6)
      // The same table also contains full-install chunk manifests. Only accept
      // a diff set whose distinct object sizes match both official depots exactly.
      guard name.wholeMatch(of: /manifest_[0-9a-f]{16}_[0-9a-f]{32}/) != nil, name.suffix(32) == checksum,
        let match = url.wholeMatch(of: /https:\/\/autopatchcn\.bhsr\.com\/client\/sophon\/manifests\/[a-zA-Z0-9]+\/[0-9]{8}\/([0-9.]+)\/[a-zA-Z0-9]+/),
        match.1 == selection.target, (1...4_194_304).contains(bytes), (1...8_388_608).contains(decoded)
      else { continue }
      let file = module.appending(path: "manifest/" + name)
      guard !RuntimeComponentPreflight.entry(at: file, under: prefix, directory: false, size: UInt64(bytes)).blocksUse,
        let data = try? Data(contentsOf: file), data.count == bytes,
        let selected = try? UpdatePatchObjects.read(data, decodedBytes: Int(decoded), checksum: checksum,
          source: selection.source, expectedBytes: depot == "10054" ? selection.gameBytes : selection.voiceBytes)
      else { continue }
      guard !field(0).isEmpty, build == nil || build == field(0), index == nil || index == url,
        depots.insert(depot).inserted else { return nil }
      build = field(0)
      index = url
      let base = url.replacingOccurrences(of: "/manifests/", with: "/diffs/") + "/" + depot + "/"
      for (id, size) in selected {
        guard let endpoint = URL(string: base + id) else { return nil }
        objects.append(Object(name: id, size: size, url: endpoint))
      }
    }
    try Task.checkCancellation()
    guard depots == ["10054", "10055"], Set(objects.map(\.name)).count == objects.count else { return nil }
    return Self(objects: objects.sorted { $0.name < $1.name }, total: selection.total)
  }
}

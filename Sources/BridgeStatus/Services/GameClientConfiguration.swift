import Darwin
import Foundation

/// Local identity hints, never a replacement for an official download/repair result.
struct GameClientConfiguration {
  var biz: String?
  var package: String?
  var version: String?

  enum Read { case absent, invalid, value(GameClientConfiguration) }
  enum SmallText { case absent, invalid, value(String) }

  /// Never follow a config/marker link or block on a FIFO. Bound the actual bytes read,
  /// not just the size observed before a concurrent writer could change the file.
  static func smallText(at url: URL) -> SmallText {
    let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
    guard fd >= 0 else { return errno == ENOENT ? .absent : .invalid }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? handle.close() }
    let limit = 65_536
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
      (0...Int64(limit)).contains(info.st_size) else { return .invalid }
    var data = Data()
    do {
      while let chunk = try handle.read(upToCount: limit + 1 - data.count), !chunk.isEmpty {
        data.append(chunk)
        guard data.count <= limit else { return .invalid }
      }
    } catch { return .invalid }
    let encoding: String.Encoding
    if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) {
      guard data.count.isMultiple(of: 2) else { return .invalid }
      encoding = .utf16
    } else { encoding = .utf8 }
    guard var text = String(data: data, encoding: encoding), !text.utf8.contains(0) else { return .invalid }
    if text.first == "\u{feff}" { text.removeFirst() }
    return .value(text)
  }

  static func read(at directory: URL) -> Read {
    let text: String
    switch smallText(at: directory.appending(path: "config.ini")) {
    case .absent: return .absent
    case .invalid: return .invalid
    case .value(let value): text = value
    }
    var result = Self()
    var seen = Set<String>()
    var officialHint: String?
    var channel: String?, subchannel: String?, cps: String?
    for raw in text.split(whereSeparator: \.isNewline) {
      let line = raw.trimmingCharacters(in: .whitespaces)
      guard !line.isEmpty, !line.hasPrefix(";"), !line.hasPrefix("#") else { continue }
      let pair = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
      let key = pair[0].trimmingCharacters(in: .whitespaces).lowercased()
      // Accept spelling variants for an explicitly declared package; conflicting claims
      // (even using two spellings) cannot identify a regional package.
      let field = ["game_package", "package_name", "package"].contains(key) ? "package" : key
      guard ["game_biz", "game_version", "package", "uapc", "channel", "sub_channel", "cps"].contains(field) else { continue }
      guard pair.count == 2, seen.insert(field).inserted else { return .invalid }
      let value = pair[1].trimmingCharacters(in: .whitespaces)
      switch field {
      case "channel": channel = value
      case "sub_channel": subchannel = value
      case "cps": cps = value
      case "uapc":
        // Some official installs omit game_biz. Only accept the observed single-game layout,
        // not a substring, unknown channel, or a dictionary claiming multiple games.
        if let entries = try? JSONDecoder().decode([String: [String: String]].self, from: Data(value.utf8)),
          let key = entries.keys.first(where: { $0 != "hyp" }),
          ["hyg_cn","hk4e_cn","bh3_cn","nap_cn","hyg_global","bh3_global"].contains(key),
          Set(entries.keys) == [key, "hyp"], entries[key]?["uapc"] != nil { officialHint = key }
      case "game_biz":
        guard !value.isEmpty else { return .invalid }
        result.biz = value
      case "game_version": result.version = value.isEmpty ? nil : value
      default: result.package = value
      }
    }
    if let officialHint, channel == "1",
      officialHint.hasSuffix("_global") ? (subchannel == "0" && cps == "hyp_hoyoverse") : (subchannel == "1" && cps == "hyp_mihoyo") {
      guard result.biz == nil || result.biz == officialHint else { return .invalid }
      result.biz = officialHint
    }
    if result.biz == "bh3_global" {
      switch smallText(at: directory.appending(path: "pkg_area_name")) {
      case .absent: break
      case .invalid: return .invalid
      case .value(let text):
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, result.package == nil || result.package == name else { return .invalid }
        result.package = name
      }
    }
    return .value(result)
  }
}

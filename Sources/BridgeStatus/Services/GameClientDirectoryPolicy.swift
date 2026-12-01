import Darwin
import Foundation

struct GameClientLocation: Sendable {
  let client: MiHoYoGame
  let directory: URL
}

enum GameClientDirectoryPolicy {
  /// A relative UserDefaults string is resolved against the current working directory by
  /// URL(fileURLWithPath:). Reject it *before* creating the URL. A backslash or colon
  /// also changes meaning when this path is converted to a Windows Z: path.
  static func recordedDirectory(_ path: String?) -> URL? {
    guard let path, path.hasPrefix("/"), !path.hasPrefix("//"), !path.contains("\\"),
      !path.contains(":"), path.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
    let components = path.split(separator: "/")
    guard components.count >= 3, components.allSatisfy({
      $0 != "." && $0 != ".." && !$0.hasSuffix(".") && !$0.hasSuffix(" ")
    }) else { return nil }
    return URL(fileURLWithPath: path, isDirectory: true)
  }

  static func locations(defaults: UserDefaults = .standard) -> [GameClientLocation] {
    MiHoYoGame.allCases.flatMap { game in
      let keys = ["pendingInstall", "pendingUninstall", "migrationCopy", "migrationSource",
        "migrationDestination", "migrationPartial", "migrationPartialSource"]
      var dirs = Set(keys.compactMap { recordedDirectory(defaults.string(forKey: "games.\(game.rawValue).\($0)")) })
      dirs.insert(game.defaultDirectory)
      if let configured = game.configuredDirectory(defaults: defaults) { dirs.insert(configured) }
      if game == .genshin {
        let legacy = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Games/MacGameBridge/Genshin Impact")
        dirs.insert(legacy)
      }
      return dirs.map { GameClientLocation(client: game, directory: $0) }
    }
  }

  private struct Node: Hashable {
    let device: dev_t
    let number: ino_t
  }

  /// Keep both the physical ancestor and the not-yet-created suffix. Two different
  /// mount paths (or a stale saved symlink) can refer to the same directory. Wine also
  /// treats case variants as identical even when a destination volume is case sensitive.
  private struct Footprint {
    let components: [String]
    let suffixes: [Node: ArraySlice<String>]

    init(_ url: URL) {
      var path = url.standardizedFileURL.path
      var missing: [String] = []
      while path != "/" {
        if let resolved = realpath(path, nil) {
          path = String(cString: resolved)
          free(resolved)
          break
        }
        missing.append((path as NSString).lastPathComponent)
        let parent = (path as NSString).deletingLastPathComponent
        guard !parent.isEmpty, parent != path else { break }
        path = parent
      }
      let existing = (path as NSString).pathComponents
      let parts = (existing + missing.reversed()).map {
        $0.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
          .precomposedStringWithCanonicalMapping
      }
      components = parts
      var nodes: [Node: ArraySlice<String>] = [:]
      for index in existing.indices.reversed() {
        var info = stat()
        if stat(path, &info) == 0 {
          nodes[Node(device: info.st_dev, number: info.st_ino)] = parts.suffix(from: index + 1)
        }
        path = (path as NSString).deletingLastPathComponent
      }
      suffixes = nodes
    }

    func contains(_ other: Self) -> Bool {
      if other.components.starts(with: components) { return true }
      return suffixes.contains { node, suffix in
        other.suffixes[node]?.starts(with: suffix) == true
      }
    }

    func overlaps(_ other: Self) -> Bool { contains(other) || other.contains(self) }
  }

  /// Foundation's standardizedFileURL may erase ".." and sometimes resolves symlinks.
  /// Inspect original components (including broken or intermediate links) first.
  static func isDirectDirectoryPath(_ url: URL) -> Bool {
    guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost",
      recordedDirectory(url.path) != nil else { return false }
    var current = ""
    for component in url.path.split(separator: "/") {
      current += "/" + component
      var info = stat()
      if lstat(current, &info) != 0 { return errno == ENOENT }
      if info.st_mode & S_IFMT == S_IFDIR { continue }
      // macOS FileManager.temporaryDirectory may start at /var; only accept these
      // system aliases at the filesystem root and only with their known destination.
      if ["/var", "/tmp"].contains(current), info.st_mode & S_IFMT == S_IFLNK,
        let link = try? FileManager.default.destinationOfSymbolicLink(atPath: current),
        link == "private" + current || link == "/private" + current { continue }
      return false
    }
    return true
  }

  static func sameDirectory(_ lhs: URL, _ rhs: URL) -> Bool {
    let left = Footprint(lhs), right = Footprint(rhs)
    return left.contains(right) && right.contains(left)
  }

  static func overlaps(_ lhs: URL, _ rhs: URL) -> Bool { Footprint(lhs).overlaps(Footprint(rhs)) }

  static func issue(for directory: URL, client: MiHoYoGame,
    locations: [GameClientLocation] = locations()) -> String? {
    guard isDirectDirectoryPath(directory) else {
      return "目录无法安全识别，请选择独立的游戏文件夹。"
    }
    if directory.path.hasPrefix("/Volumes/"),
      MiHoYoGame.isInstallationDiskOffline(directory,
        mountedVolumes: FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil) ?? []) {
      return "原安装磁盘没有挂载，请连接磁盘后重试；不会在本机创建同名目录。"
    }
    let candidate = Footprint(directory)
    let home = FileManager.default.homeDirectoryForCurrentUser
    let protected = [home] + ["Desktop", "Documents", "Downloads", "Library", "Games", "Games/HoYoBridge"].map { home.appending(path: $0) }
    guard !protected.contains(where: { candidate.contains(Footprint($0)) }),
      !candidate.overlaps(Footprint(GameRuntimePaths.userStorageRoot)) else {
      return "不能把用户主目录或公共文件夹作为单个游戏目录。"
    }
    for other in locations where other.client != client {
      if candidate.overlaps(Footprint(other.directory)) {
        return "该位置与\(other.client.clientTitle)重叠，请为两个客户端分别选择独立目录。"
      }
    }
    if let issue = identityIssue(at: directory, client: client) { return issue }
    for name in client.executableNames {
      let dataName = String(name.dropLast(4)) + "_Data"
      var program = stat(), data = stat()
      if lstat(directory.appending(path: name).path, &program) == 0,
        program.st_mode & S_IFMT != S_IFREG || program.st_nlink != 1 {
        return "主程序不是独立的普通文件，请选择真实安装目录，不要使用链接。"
      }
      if lstat(directory.appending(path: dataName).path, &data) == 0, data.st_mode & S_IFMT != S_IFDIR {
        return "游戏数据目录无效或指向了链接，请选择真实安装目录。"
      }
    }
    // Also recognize an unmanaged installation whose executable is unique to a
    // different family/region, before an install or cleanup can touch its files.
    let own = Set(client.executableNames.map { $0.lowercased() })
    let foreign = Set(MiHoYoGame.allCases.flatMap(\.executableNames)).filter { !own.contains($0.lowercased()) }
    for name in foreign {
      var info = stat()
      if lstat(directory.appending(path: name).path, &info) == 0 {
        return "该位置已有其他游戏客户端的主程序，请选择独立文件夹。"
      }
    }
    return nil
  }

  static func identityIssue(at directory: URL, client: MiHoYoGame) -> String? {
    switch GameClientConfiguration.read(at: directory) {
    case .absent: return nil
    case .invalid: return "无法安全读取 config.ini 或区服记录不唯一；请检查目录权限并用官方启动器校验文件。"
    case .value(let config):
      if let biz = config.biz, biz != client.officialBiz {
        return "目录中的客户端与\(client.clientTitle)不符，请切换区服或重新选择。"
      }
      if let package = config.package, package != client.officialPackage {
        return "目录中的游戏包与\(client.clientTitle)不符，请重新选择对应官服安装。"
      }
      return nil
    }
  }

  static func cleanupTarget(client: MiHoYoGame, defaults: UserDefaults = .standard,
    locations: [GameClientLocation]? = nil) -> URL? {
    let operation = defaults.object(forKey: "games.\(client.rawValue).pendingOperation")
    guard operation == nil || operation as? String == "install",
      let url = recordedDirectory(defaults.string(forKey: "games.\(client.rawValue).pendingInstall")) else { return nil }
    guard issue(for: url, client: client, locations: locations ?? self.locations(defaults: defaults)) == nil else { return nil }
    return url
  }
}

import Darwin
import Foundation

/// Copy only game payload. Never clone a player prefix, SDK/browser cache or photo album.
enum SecondaryClientCopy {
  struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
  }
  static let folder = "SecondClient-PetitPlanet"

  static func supports(_ game: MiHoYoGame) -> Bool {
    [.petitPlanet, .genshin, .honkaiImpact3, .zenlessZoneZero].contains(game)
  }

  static func prepare(source: URL, game: MiHoYoGame = .petitPlanet, storage: URL = GameRuntimePaths.userStorageRoot,
    progress: @Sendable (Int) -> Void = { _ in }) throws -> URL {
    let fm = FileManager.default
    let source = source.standardizedFileURL
    guard supports(game), case .value(let config) = GameClientConfiguration.read(at: source), config.biz == game.officialBiz,
      game.officialPackage.isEmpty || config.package == game.officialPackage,
      let version = config.version, version.range(of: #"^[0-9]{1,6}(\.[0-9]{1,6}){2,3}$"#, options: .regularExpression) != nil
    else { throw Failure("无法确认\(game.clientTitle)的版本，请先校验主客户端。") }
    let parent = storage.appending(path: game == .petitPlanet ? folder : "SecondClient-" + game.rawValue, directoryHint: .isDirectory)
    guard !source.path.hasPrefix(parent.path + "/"), !parent.path.hasPrefix(source.path + "/"), parent.path != source.path else {
      throw Failure("主游戏不能放在第二客户端目录中。")
    }
    let status = RuntimeComponentPreflight.entry(at: parent, under: storage, directory: true, writable: true)
    guard status == .missing || !status.blocksUse else { throw Failure("第二客户端目录不可用。") }
    try fm.createDirectory(at: parent, withIntermediateDirectories: true)
    let target = parent.appending(path: version, directoryHint: .isDirectory)
    func installed() throws -> URL {
      guard !RuntimeComponentPreflight.entry(at: target, under: storage, directory: true).blocksUse,
        case .value(let found) = GameClientConfiguration.read(at: target), found.biz == config.biz, found.version == version,
        game.officialPackage.isEmpty || found.package == game.officialPackage,
        let exe = GameStorageManager.gameExecutable(at: target, game: game)
      else { throw Failure("第二客户端副本不完整，请退出第二客户端后移走其版本目录，再重新打开。") }
      return exe
    }
    if RuntimeComponentPreflight.entry(at: target, under: storage, directory: true) != .missing { return try installed() }
    let stage = parent.appending(path: ".prepare-" + UUID().uuidString)
    try fm.createDirectory(at: stage, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: stage) }
    func copy(_ from: URL, _ to: URL) throws {
      try Task.checkCancellation()
      var st = stat()
      guard lstat(from.path, &st) == 0 else { throw Failure("无法读取主游戏文件，请先校验游戏。") }
      switch st.st_mode & S_IFMT {
      case S_IFDIR:
        try fm.createDirectory(at: to, withIntermediateDirectories: false)
        for f in try fm.contentsOfDirectory(at: from, includingPropertiesForKeys: nil) {
          try copy(f, to.appending(path: f.lastPathComponent))
        }
      case S_IFREG:
        if clonefile(from.path, to.path, 0) != 0 { try fm.copyItem(at: from, to: to) }
      default: throw Failure("游戏目录包含非普通文件，未创建第二客户端。")
      }
    }
    if game.baseGame != .petitPlanet {
      try copyManifestFiles(source: source, stage: stage, game: game, progress: progress)
    } else {
      for f in try fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) {
        if ["dll","exe","sys"].contains(f.pathExtension.lowercased()) || f.lastPathComponent == "config.ini" {
          try copy(f, stage.appending(path: f.lastPathComponent))
        }
      }
      let data = source.appending(path: "PetitPlanet_Data"), dest = stage.appending(path: "PetitPlanet_Data")
      guard !RuntimeComponentPreflight.entry(at: data, under: source, directory: true).blocksUse else { throw Failure("游戏数据目录无效。") }
      try fm.createDirectory(at: dest, withIntermediateDirectories: false)
      for f in try fm.contentsOfDirectory(at: data, includingPropertiesForKeys: nil)
        where !["Persistent","SDKCaches","webCaches"].contains(f.lastPathComponent) {
        try copy(f, dest.appending(path: f.lastPathComponent))
      }
      let assets = data.appending(path: "Persistent"), output = dest.appending(path: "Persistent")
      try fm.createDirectory(at: output, withIntermediateDirectories: false)
      if !RuntimeComponentPreflight.entry(at: assets, under: source, directory: true).blocksUse {
        for name in ["AssetBundle","AudioAssets","GenerateAssets","iFix","versions"] {
          let file = assets.appending(path: name)
          if fm.fileExists(atPath: file.path) { try copy(file, output.appending(path: name)) }
        }
      }
    }
    guard case .value(let now) = GameClientConfiguration.read(at: source), now.version == version,
      now.biz == config.biz, now.package == config.package, GameStorageManager.gameExecutable(at: stage, game: game) != nil
    else { throw Failure("复制期间游戏发生变化，请在更新完成后重试。") }
    guard renamex_np(stage.path, target.path, UInt32(RENAME_EXCL)) == 0 || errno == EEXIST else {
      throw Failure("无法保存第二客户端，请检查应用支持目录的剩余空间。")
    }
    return try installed()
  }

  private struct Entry: Decodable { let remoteName: String; let fileSize: Int64 }

  /// Use the publisher's installed file inventory, not a recursive copy of a player's writable directory.
  private static func copyManifestFiles(source: URL, stage: URL, game: MiHoYoGame,
    progress: @Sendable (Int) -> Void) throws {
    let fm = FileManager.default
    var dirs = Set<String>(), files = Set<String>()
    func file(_ name: String, size: Int64? = nil) throws {
      let parts = name.components(separatedBy: "/")
      guard !parts.contains(where: { $0.isEmpty || $0.hasPrefix(".") || $0.contains(":") || $0.contains("\\") }),
        !(parts.count > 1 && parts[0].hasSuffix("_Data") &&
          ["persistent","sdkcaches","webcaches","photoalbum"].contains(parts[1].lowercased()))
      else { throw Failure("资源清单包含不适合复制的路径，未创建副本。") }
      if size != nil {
        let first = parts[0]
        let publicData = game.executableNames.map { String($0.dropLast(4)) + "_Data" }
        let allowed = parts.count == 1
          ? (["exe","sys","dll"].contains(URL(fileURLWithPath: first).pathExtension.lowercased())
             || ["file_category_launcher","version_info","pkg_area_name"].contains(first))
          : (publicData.contains(first) || (game.baseGame == .genshin && first == "BeyondAssets")
             || (game.baseGame == .zenlessZoneZero && first == "APMCrashReporter"))
        guard allowed else { throw Failure("资源清单中有未识别的游戏文件，未创建副本。") }
      }
      var relative = ""
      for part in parts.dropLast() {
        relative += (relative.isEmpty ? "" : "/") + part
        if dirs.insert(relative).inserted {
          var st = stat()
          guard lstat(source.appending(path: relative).path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR
          else { throw Failure("主游戏资源目录缺失或是链接，请先校验主游戏。") }
          try fm.createDirectory(at: stage.appending(path: relative), withIntermediateDirectories: false)
        }
      }
      let from = source.appending(path: name), to = stage.appending(path: name)
      var st = stat()
      guard lstat(from.path, &st) == 0, st.st_mode & S_IFMT == S_IFREG, size == nil || size == st.st_size
      else { throw Failure("主游戏有缺失或不完整的文件，请先校验主客户端后重试。") }
      if files.insert(name).inserted, clonefile(from.path, to.path, 0) != 0 { try fm.copyItem(at: from, to: to) }
    }
    try file("config.ini")
    if !game.officialPackage.isEmpty { try file("pkg_area_name") }
    let extra = try fm.contentsOfDirectory(atPath: source.path).filter {
      $0 == "beyond_pkg_version" || $0.range(of: #"^Audio_[A-Za-z0-9_()-]+_pkg_version$"#, options: .regularExpression) != nil
    }
    let decoder = JSONDecoder()
    var inventory = [Entry](), required: Int64 = 0
    for manifest in ["pkg_version"] + extra.sorted() {
      var st = stat()
      guard lstat(source.appending(path: manifest).path, &st) == 0, st.st_mode & S_IFMT == S_IFREG,
        st.st_size > 0, st.st_size <= 32 * 1024 * 1024 else { throw Failure("游戏资源清单缺失或格式无效。") }
      try file(manifest)
      let copy = stage.appending(path: manifest)
      guard (try copy.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 32 * 1024 * 1024
      else { throw Failure("游戏资源清单过大。") }
      for line in try String(contentsOf: copy, encoding: .utf8).split(whereSeparator: \.isNewline) {
        try Task.checkCancellation()
        let entry = try decoder.decode(Entry.self, from: Data(line.utf8))
        let (sum, overflow) = required.addingReportingOverflow(entry.fileSize)
        guard !overflow, entry.fileSize >= 0 else { throw Failure("无效的游戏清单大小。") }
        required = sum
        inventory.append(entry)
      }
    }
    // A NAS or external disk cannot APFS-clone its payload onto the Mac. Fail
    // before copying 100+ GB, not after filling the startup disk.
    var src = stat(), dst = stat()
    if stat(source.path, &src) == 0, stat(stage.path, &dst) == 0, src.st_dev != dst.st_dev {
      let available = try OfficialDownloadPolicy.availableSpace(at: stage)
      guard available >= UInt64(required) + 1_073_741_824 else {
        let size = ByteCountFormatter.string(fromByteCount: required, countStyle: .file)
        throw Failure("第二客户端需要在本机复制约\(size)，请释放空间后重试。主安装未改动。")
      }
    }
    var completed: Int64 = 0, lastPercent = -1
    for entry in inventory {
      try Task.checkCancellation()
      try file(entry.remoteName, size: entry.fileSize)
      completed += entry.fileSize
      let percent = Int(Double(completed) / Double(max(1, required)) * 100)
      if percent != lastPercent { lastPercent = percent; progress(percent) }
    }
    guard game.executableNames.contains(where: { files.contains($0) }) else { throw Failure("游戏清单缺少可执行文件。") }
  }
}

import Darwin
import Foundation

/// Copy only game payload. Never clone a player prefix, SDK/browser cache or photo album.
enum PlanetSecondCopy {
  struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
  }
  static let folder = "SecondClient-PetitPlanet"

  static func prepare(source: URL, storage: URL = GameRuntimePaths.userStorageRoot) throws -> URL {
    let fm = FileManager.default
    let source = source.standardizedFileURL
    guard case .value(let config) = GameClientConfiguration.read(at: source), config.biz == "hyg_cn",
      let version = config.version, version.range(of: #"^[0-9]{1,6}(\.[0-9]{1,6}){2,3}$"#, options: .regularExpression) != nil
    else { throw Failure("无法确认星布谷地国服版本，请先校验主客户端。") }
    let parent = storage.appending(path: folder, directoryHint: .isDirectory)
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
        let exe = GameStorageManager.gameExecutable(at: target, game: .petitPlanet)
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
    guard case .value(let now) = GameClientConfiguration.read(at: source), now.version == version,
      now.biz == config.biz, GameStorageManager.gameExecutable(at: stage, game: .petitPlanet) != nil
    else { throw Failure("复制期间游戏发生变化，请在更新完成后重试。") }
    guard renamex_np(stage.path, target.path, UInt32(RENAME_EXCL)) == 0 || errno == EEXIST else {
      throw Failure("无法保存第二客户端，请检查应用支持目录的剩余空间。")
    }
    return try installed()
  }
}

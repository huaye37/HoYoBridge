import Foundation

enum MiHoYoGame: String, CaseIterable, Identifiable, Sendable {
  case genshin
  case starRail
  case zenlessZoneZero
  case honkaiImpact3
  case genshinGlobal = "genshin-global"
  case starRailGlobal = "starRail-global"
  case zenlessZoneZeroGlobal = "zenlessZoneZero-global"
  case honkaiImpact3Global = "honkaiImpact3-global"
  case petitPlanet
  case petitPlanetGlobal = "petitPlanet-global"

  var id: String { rawValue }

  var title: String {
    switch self {
    case .genshin, .genshinGlobal: "原神"
    case .starRail, .starRailGlobal: "崩坏：星穹铁道"
    case .zenlessZoneZero, .zenlessZoneZeroGlobal: "绝区零"
    case .honkaiImpact3, .honkaiImpact3Global: "崩坏 3"
    case .petitPlanet, .petitPlanetGlobal: "星布谷地"
    }
  }

  var shortTitle: String {
    switch self {
    case .genshin, .genshinGlobal: "原"
    case .starRail, .starRailGlobal: "星"
    case .zenlessZoneZero, .zenlessZoneZeroGlobal: "绝"
    case .honkaiImpact3, .honkaiImpact3Global: "崩"
    case .petitPlanet, .petitPlanetGlobal: "谷"
    }
  }

  var sidebarTitle: String {
    switch self {
    case .genshin, .genshinGlobal: "原神"
    case .starRail, .starRailGlobal: "星穹铁道"
    case .zenlessZoneZero, .zenlessZoneZeroGlobal: "绝区零"
    case .honkaiImpact3, .honkaiImpact3Global: "崩坏 3"
    case .petitPlanet, .petitPlanetGlobal: "星布谷地"
    }
  }

  var artworkResourceName: String? {
    switch self {
    case .genshin, .genshinGlobal: "LauncherLandscape"
    case .starRail, .starRailGlobal: "StarRailLandscape"
    case .zenlessZoneZero, .zenlessZoneZeroGlobal: "ZenlessLandscape"
    case .honkaiImpact3, .honkaiImpact3Global: "Honkai3Landscape"
    case .petitPlanet, .petitPlanetGlobal: nil
    }
  }

  var tagline: String {
    switch self {
    case .genshin, .genshinGlobal: "在 Mac 上，继续你的旅途。"
    case .starRail, .starRailGlobal: "登上星穹列车，穿越银河。"
    case .zenlessZoneZero, .zenlessZoneZeroGlobal: "欢迎来到新艾利都。"
    case .honkaiImpact3, .honkaiImpact3Global: "为世界上所有的美好而战。"
    case .petitPlanet, .petitPlanetGlobal: "在星海之间，照料自己的小小星球。"
    }
  }

  var symbol: String {
    switch self {
    case .genshin, .genshinGlobal: "wind"
    case .starRail, .starRailGlobal: "sparkles"
    case .zenlessZoneZero, .zenlessZoneZeroGlobal: "bolt.fill"
    case .honkaiImpact3, .honkaiImpact3Global: "flame.fill"
    case .petitPlanet, .petitPlanetGlobal: "globe"
    }
  }

  var storageRecommendation: String? {
    guard baseGame == .zenlessZoneZero else { return nil }
    return "推荐安装在本机磁盘。网络盘不推荐用于游玩；外置 SSD 请确认接口、线材及实际读写稳定。"
  }

  var defaultDirectory: URL {
    if region == .global {
      return baseGame.defaultDirectory.deletingLastPathComponent()
        .appending(path: baseGame.defaultDirectory.lastPathComponent + " Global", directoryHint: .isDirectory)
    }
    let games = FileManager.default.homeDirectoryForCurrentUser
      .appending(path: "Games/HoYoBridge", directoryHint: .isDirectory)
    switch self {
    case .genshin, .genshinGlobal: return games.appending(path: "Genshin Impact", directoryHint: .isDirectory)
    case .starRail, .starRailGlobal: return games.appending(path: "StarRail", directoryHint: .isDirectory)
    case .zenlessZoneZero, .zenlessZoneZeroGlobal:
      return games.appending(path: "ZenlessZoneZero", directoryHint: .isDirectory)
    case .honkaiImpact3, .honkaiImpact3Global:
      return games.appending(path: "HonkaiImpact3", directoryHint: .isDirectory)
    case .petitPlanet, .petitPlanetGlobal:
      return games.appending(path: "PetitPlanet", directoryHint: .isDirectory)
    }
  }

  var executableNames: [String] {
    if self == .genshinGlobal { return ["GenshinImpact.exe"] }
    return switch self {
    case .genshin, .genshinGlobal: ["YuanShen.exe"]
    case .starRail, .starRailGlobal: ["StarRail.exe"]
    case .zenlessZoneZero, .zenlessZoneZeroGlobal: ["ZenlessZoneZero.exe"]
    case .honkaiImpact3, .honkaiImpact3Global: ["BH3.exe", "bh3.exe"]
    case .petitPlanet, .petitPlanetGlobal: ["PetitPlanet.exe"]
    }
  }

  var executableURL: URL? { try? launchExecutable() }

  /// Presentation only. Avoid probing every client's mounted disk during SwiftUI
  /// redraws. Call executableURL (full ownership/transaction check) for any action.
  var displayExecutableURL: URL? {
    guard let root = localGameRoot(defaults: .standard) else { return nil }
    return GameStorageManager.gameExecutable(at: root, game: self)
  }

  private func localGameRoot(defaults: UserDefaults) -> URL? {
    guard defaults.object(forKey: "games.\(rawValue).pendingInstall") == nil,
      defaults.object(forKey: "games.\(rawValue).pendingUninstall") == nil else { return nil }
    if let configured = configuredDirectory(defaults: defaults) { return configured }
    return defaults.object(forKey: installationDirectoryKey) == nil ? defaultDirectory : nil
  }

  func launchExecutable(defaults: UserDefaults = .standard) throws -> URL {
    guard defaults.object(forKey: "games.\(rawValue).pendingInstall") == nil,
      defaults.object(forKey: "games.\(rawValue).pendingUninstall") == nil else {
      throw GameStorageError.directoryConflict("该客户端有未完成的安装或维护任务；请先完成或清理任务再启动。")
    }
    let recognized: URL
    if let configured = configuredDirectory(defaults: defaults) {
      recognized = try GameStorageManager.recognize(configured, game: self,
        locations: GameClientDirectoryPolicy.locations(defaults: defaults))
    } else {
      guard defaults.object(forKey: installationDirectoryKey) == nil else {
        throw GameStorageError.directoryConflict("保存的安装位置无效，未改用其他目录。请重新定位当前客户端。")
      }
      recognized = try GameStorageManager.recognizeForImport(defaultDirectory, game: self, defaults: defaults)
    }
    if self == .genshin, !GameInstallationRecord.isInstalled(at: recognized) {
      throw GameStorageError.directoryConflict("原神国服的安装记录未完成或已损坏，请先校验修复后再启动。")
    }
    guard let executable = GameStorageManager.gameExecutable(at: recognized, game: self)
    else { throw GameStorageError.invalidGame }
    return executable
  }

  var installationDiskOffline: Bool {
    Self.isInstallationDiskOffline(configuredDirectory,
      mountedVolumes: FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil) ?? [])
  }

  static func isInstallationDiskOffline(_ directory: URL?, mountedVolumes: [URL]) -> Bool {
    guard let directory else { return false }
    let parts = directory.standardizedFileURL.pathComponents
    guard parts.count > 2, parts[1] == "Volumes" else { return false }
    let volume = "/Volumes/" + parts[2]
    return !mountedVolumes.contains { $0.standardizedFileURL.path == volume }
  }

  var configuredDirectory: URL? { configuredDirectory(defaults: .standard) }

  var installationDirectoryKey: String {
    self == .genshin ? GameInstallLocationPreference.key : "games.\(rawValue).installationRoot"
  }

  var legacyTrialDirectory: URL? {
    guard [.starRail, .zenlessZoneZero, .honkaiImpact3].contains(self) else { return nil }
    return FileManager.default.homeDirectoryForCurrentUser
      .appending(path: "Games/MacGameBridge/Trials")
      .appending(path: defaultDirectory.lastPathComponent)
  }

  func configuredDirectory(defaults: UserDefaults) -> URL? {
    if defaults.object(forKey: installationDirectoryKey) != nil {
      return GameClientDirectoryPolicy.recordedDirectory(defaults.string(forKey: installationDirectoryKey))
    }
    // Only the original CN installations had a legacy Trials lookup. Shared exe
    // names are not sufficient evidence to adopt an unregistered global trial.
    guard let legacy = legacyTrialDirectory, GameClientDirectoryPolicy.isDirectDirectoryPath(legacy),
      GameStorageManager.gameExecutable(at: legacy, game: self) != nil else { return nil }
    return legacy
  }

  @discardableResult
  func saveDirectory(_ url: URL, defaults: UserDefaults = .standard) -> Bool {
    guard GameClientDirectoryPolicy.issue(for: url, client: self,
      locations: GameClientDirectoryPolicy.locations(defaults: defaults)) == nil else { return false }
    defaults.set(url.standardizedFileURL.path, forKey: installationDirectoryKey)
    return true
  }
}

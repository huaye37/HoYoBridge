import AppKit
import Foundation
import CryptoKit

@MainActor
struct OfficialEngineCommands {
  var query: @MainActor (String, [String: Any]) async throws -> Any?
  var stop: @MainActor () async throws -> Void
  var latest: @MainActor (MiHoYoGame) async throws -> [String: Any]? = { _ in nil }
  var clear: @MainActor (MiHoYoGame) async throws -> Void = { _ in }
  var availableSpace: @MainActor (URL) throws -> UInt64 = OfficialDownloadPolicy.availableSpace
  var wait: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  var engineWasStopped: @MainActor () -> Bool = { false }
  var fetchReceipt: PetitPlanetReceipt.Fetch = { _ in throw PetitPlanetReceipt.Failure.unavailable }
  var latestVersion: @Sendable (MiHoYoGame) async throws -> String = { _ in throw OfficialGameVersion.Failure.unavailable }
  var release: (@Sendable (MiHoYoGame) async throws -> OfficialGameVersion.Release)?
}

/// Bridges the official install engine; each request is scoped to one game client and region.
@MainActor
final class OfficialGameInstaller: ObservableObject {
  static let shared = OfficialGameInstaller()
  static let international = OfficialGameInstaller(region: .global)
  static func service(for game: MiHoYoGame) -> OfficialGameInstaller {
    game.region == .china ? shared : international
  }
  private static var occupiedGames: Set<MiHoYoGame> {
    shared.busy.union(shared.checking).union(shared.cleaningDownloads)
      .union(international.busy).union(international.checking).union(international.cleaningDownloads)
      .union(outstandingGames())
  }
  let region: GameClientRegion
  private let engineStorageRoot: URL
  private let enginePort: UInt16
  private let engineArchiveOverride: URL?
  private let defaults: UserDefaults
  private let commands: OfficialEngineCommands?
  private var taskGames: Set<MiHoYoGame> {
    if engineStorageRoot.standardizedFileURL != GameRuntimePaths.userStorageRoot.standardizedFileURL {
      return busy.union(checking).union(cleaningDownloads).union(Self.outstandingGames(defaults: defaults))
    }
    return Self.occupiedGames.union(busy).union(checking).union(cleaningDownloads)
      .union(Self.outstandingGames(defaults: defaults))
  }
  private var downloadTasks: [MiHoYoGame: Task<Void, Never>] = [:]
  private var enginePrefix: URL { engineStorageRoot.appending(path: region.engineDirectory + "/prefix") }
  @Published private(set) var messages: [MiHoYoGame: String] = [:]
  @Published private(set) var busy: Set<MiHoYoGame> = []
  @Published private(set) var paused: Set<MiHoYoGame> = []
  @Published private(set) var changingDownloadState = false
  @Published private(set) var checking: Set<MiHoYoGame> = []
  @Published private(set) var updates: Set<MiHoYoGame> = []
  @Published private(set) var versionChecks: Set<MiHoYoGame> = []
  @Published private(set) var versionNotices: [MiHoYoGame: String] = [:]
  @Published private(set) var progress: [MiHoYoGame: OfficialTaskProgress] = [:]
  @Published private(set) var preDownloads: [MiHoYoGame: GamePreDownload] = [:]
  @Published private(set) var preDownloadOwner: MiHoYoGame?
  private var pausePreDownloadRequested = false
  private var reviews: [MiHoYoGame: (id: UUID, tracker: OfficialProgressTracker)] = [:]
  private var attemptedSelectionReview = Set<MiHoYoGame>()
  private var refreshIDs: [MiHoYoGame: UUID] = [:]
  private var versionCache: [MiHoYoGame: (path: String, version: String, latest: String, time: ContinuousClock.Instant)] = [:]
  @Published private(set) var uninstalling: Set<MiHoYoGame> = []
  @Published private(set) var cleaningDownloads: Set<MiHoYoGame> = []
  @Published private(set) var controllableDownloads: Set<MiHoYoGame> = []
  @Published private(set) var activeOperations: [MiHoYoGame: Operation] = [:]
  @Published private(set) var migrationProgress: [MiHoYoGame: GameMigrationProgress] = [:]
  @Published private(set) var retainedMigrationSources: [MiHoYoGame: URL] = [:]
  private var migrationTasks: [MiHoYoGame: Task<Void, Never>] = [:]
  private let diagnostics: OfficialEngineDiagnostics

  func openDiagnostics() { diagnostics.record("diagnostics_opened"); NSWorkspace.shared.open(diagnostics.url) }

  static func outstandingGames(defaults: UserDefaults = .standard) -> Set<MiHoYoGame> {
    Set(MiHoYoGame.allCases.filter {
      !defaults.bool(forKey: "games.\($0.rawValue).taskDetached") && (
      defaults.string(forKey: "games.\($0.rawValue).pendingInstall") != nil
        || defaults.string(forKey: "games.\($0.rawValue).pendingUninstall") != nil
      )
    })
  }

  func canEndTask(_ game: MiHoYoGame) -> Bool {
    if stagingPatch { return game == .starRail && paused.contains(game) && checking.isEmpty }
    return !preDownloadActive && game.region == region && taskGames.isSubset(of: [game])
      && (busy.isEmpty || paused.contains(game)) && checking.isEmpty && cleaningDownloads.isEmpty
      && !defaults.bool(forKey: "games.\(game.rawValue).taskDetached") && (
      defaults.string(forKey: "games.\(game.rawValue).pendingInstall") != nil || hasPendingUninstall(game))
  }

  func endTaskKeepingFiles(_ game: MiHoYoGame) {
    guard canEndTask(game) else { return }
    checking.insert(game)
    messages[game] = "正在停止后台任务，保留游戏文件…"
    Task {
      defer { checking.remove(game) }
      do {
        try await detachDownloadKeepingFiles(game)
        messages[game] = "任务已结束，文件与续传记录保留；其他游戏可继续使用。"
        diagnostics.record("task_detached_" + game.rawValue)
      } catch { messages[game] = error.localizedDescription; diagnostics.record("task_stop_failed") }
    }
  }

  func incompleteDownloadDirectory(_ game: MiHoYoGame) -> URL? {
    guard game.region == region else { return nil }
    return GameClientDirectoryPolicy.cleanupTarget(client: game, defaults: defaults)
  }

  static func preparePausedDownloadsForLauncherUpdate() async throws -> Bool {
    guard try await shared.preparePausedDownloadsForUpdate() else { return false }
    guard try await international.preparePausedDownloadsForUpdate() else { return false }
    return !shared.isOccupied
  }

  /// Invoked only after the user accepts installation of a launcher update.
  func preparePausedDownloadsForUpdate() async throws -> Bool {
    guard preDownloadOwner == nil, checking.isEmpty, cleaningDownloads.isEmpty, uninstalling.isEmpty,
      !changingDownloadState, busy.isSubset(of: paused) else { return false }
    let unconfirmed = Self.outstandingGames(defaults: defaults)
      .filter { $0.region == region && !paused.contains($0) }
    guard unconfirmed.isEmpty else { return false }
    for game in paused.sorted(by: { $0.rawValue < $1.rawValue }) {
      checking.insert(game)
      defer { checking.remove(game) }
      messages[game] = "正在保留下载进度，准备更新启动器…"
      try await detachDownloadKeepingFiles(game)
      messages[game] = "下载文件和续传记录已保留，启动器更新后可继续。"
      diagnostics.record("paused_download_detached_for_launcher_update_" + game.rawValue)
    }
    return true
  }

  private func detachDownloadKeepingFiles(_ game: MiHoYoGame) async throws {
    let monitor = downloadTasks[game]
    let beforeSubmission = stagingPatch && game == .starRail
    monitor?.cancel()
    resetConnection()
    await monitor?.value
    try await stopDownloadEngine()
    if !beforeSubmission { defaults.set(true, forKey: "games.\(game.rawValue).taskDetached") }
    busy.remove(game)
    paused.remove(game)
    controllableDownloads.remove(game)
    activeOperations.removeValue(forKey: game)
  }

  func canDiscardDownload(_ game: MiHoYoGame) -> Bool {
    !preDownloadActive && game.region == region && incompleteDownloadDirectory(game) != nil
      && taskGames.isSubset(of: [game]) && !checking.contains(game)
      && !cleaningDownloads.contains(game) && !uninstalling.contains(game)
  }

  /// Only a confirmed incomplete FIRST install may enter this path; updates/repairs never do.
  func discardIncompleteDownload(_ game: MiHoYoGame, expectedDirectory: URL) async -> Bool {
    guard canDiscardDownload(game),
      incompleteDownloadDirectory(game)?.standardizedFileURL.path == expectedDirectory.standardizedFileURL.path else { return false }
    cleaningDownloads.insert(game)
    defer { cleaningDownloads.remove(game); checking.remove(game) }
    messages[game] = "正在取消\(game.clientTitle)下载…"
    let monitor = downloadTasks[game]
    monitor?.cancel()
    resetConnection()
    await monitor?.value
    checking.insert(game)
    do {
      guard incompleteDownloadDirectory(game)?.standardizedFileURL.path == expectedDirectory.standardizedFileURL.path,
        !MiHoYoGame.isInstallationDiskOffline(expectedDirectory,
          mountedVolumes: FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil) ?? []) else {
        throw Failure("原下载目录已变化或磁盘未连接，未删除文件。")
      }
      let identityBefore = Self.directoryIdentity(expectedDirectory)
      func confirmLocation() throws {
        try checkTarget(expectedDirectory, game: game)
        guard incompleteDownloadDirectory(game)?.standardizedFileURL.path == expectedDirectory.standardizedFileURL.path else {
          throw Failure("待清理的目录已经变化，文件和记录均已保留。请重新确认位置。")
        }
        if FileManager.default.fileExists(atPath: expectedDirectory.path) {
          guard let identityBefore, Self.directoryIdentity(expectedDirectory) == identityBefore,
            let saved = defaults.dictionary(forKey: "games.\(game.rawValue).downloadDirectoryIdentity"),
            saved["path"] as? String == expectedDirectory.path, saved["id"] as? String == identityBefore else {
            throw Failure("没有本次任务的目录凭据，或原下载目录已被替换。未删除文件；可结束任务并自行检查残留目录。")
          }
        }
      }
      try confirmLocation()
      // An HYP path (even an exact match) is not ownership of the *current* disk directory.
      // Stop only this region's dedicated installer prefix, never a game prefix.
      try await stopDownloadEngine()
      try await connect()
      var record: [String: Any]?
      for attempt in 0..<10 {
        record = try await localRecord(game)
        if let state = record?["status"] as? String, !state.isEmpty { break }
        if attempt < 9 { try await wait(.milliseconds(500)) }
      }
      let windowsPath = "Z:" + expectedDirectory.path.replacingOccurrences(of: "/", with: "\\")
      guard Self.permitsIncompleteCleanup(record, game: game, windowsPath: windowsPath),
        let path = record?["installPath"] as? String else {
        throw Failure("后台记录与未完成下载不一致，或游戏已安装完成，未执行清理。请重新检查游戏状态。")
      }
      try confirmLocation()
      if !path.isEmpty {
        let result = try await query("uninstallGame", ["gameBiz": biz(game), "package": game.officialPackage,
          "path": windowsPath, "killProcess": false]) as? [String: Any]
        guard result?["result"] as? String == "success" else {
          throw Failure("官方服务未确认取消下载，文件与记录已保留，请重试。")
        }
        let after = try await localRecord(game)
        guard after?["status"] as? String == "need_get_game", after?["installPath"] as? String == "" else {
          throw Failure("后台任务尚未完全退出，未继续删除残留文件。请稍后重试。")
        }
      }
      try await stopDownloadEngine()
      defaults.set(true, forKey: "games.\(game.rawValue).taskDetached")
      try confirmLocation()
      var movedToTrash = false
      if FileManager.default.fileExists(atPath: expectedDirectory.path) {
        do {
          try FileManager.default.trashItem(at: expectedDirectory, resultingItemURL: nil)
          movedToTrash = true
        } catch {
          let choice = NSAlert()
          choice.messageText = "此磁盘无法将下载文件移到废纸篓"
          choice.informativeText = "可以永久删除以下未完成下载目录以释放空间，也可以保留文件。不会清理其他客户端。\n\(expectedDirectory.path)"
          choice.addButton(withTitle: "保留文件")
          choice.addButton(withTitle: "永久删除").hasDestructiveAction = true
          guard choice.runModal() == .alertSecondButtonReturn else {
            messages[game] = "下载任务已取消，文件保留；可再次选择清理。"
            return false
          }
          try confirmLocation()
          try FileManager.default.removeItem(at: expectedDirectory)
        }
      }
      guard !FileManager.default.fileExists(atPath: expectedDirectory.path) else { throw Failure("清理未完成，下载记录已保留。") }
      for key in ["pendingInstall", "pendingOperation", "pendingUninstall", "taskDetached", "downloadDirectoryIdentity", "retryableTask", "updateVersion"] {
        defaults.removeObject(forKey: "games.\(game.rawValue).\(key)")
      }
      let directoryKey = game == .genshin ? "games.genshinCN.installationRoot" : "games.\(game.rawValue).installationRoot"
      if defaults.string(forKey: directoryKey) == expectedDirectory.path { defaults.removeObject(forKey: directoryKey) }
      invalidateVersion(game)
      messages[game] = movedToTrash ? "下载已取消，文件已移到废纸篓；清空废纸篓可释放空间。" : "下载已取消，已下载文件已清理。"
      diagnostics.record("incomplete_download_cleaned_" + game.rawValue)
      return true
    } catch {
      messages[game] = error.localizedDescription
      diagnostics.record("incomplete_cleanup_failed_" + game.rawValue)
      return false
    }
  }

  static func directoryIdentity(_ directory: URL) -> String? {
    var info = stat()
    guard lstat(directory.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
    return "\(info.st_dev):\(info.st_ino)"
  }

  private func stopDownloadEngine() async throws {
    if let commands { try await commands.stop(); return }
    resetConnection()
    let server = try await IsolatedWine.shared.prepare(.installer(region)).appending(path: "wine/bin/wineserver")
    for argument in ["-k", "-w"] {
      let process = Process()
      process.executableURL = server
      process.arguments = [argument]
      process.environment = ["PATH": "/usr/bin:/bin", "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
        "WINEPREFIX": enginePrefix.path]
      process.standardOutput = FileHandle.nullDevice
      process.standardError = FileHandle.nullDevice
      try process.run()
      for _ in 0..<100 {
        if !process.isRunning { break }
        try await Task.sleep(for: .milliseconds(100))
      }
      guard !process.isRunning else {
        if process.isRunning { process.terminate() }
        diagnostics.record("engine_stop_timeout")
        throw Failure("下载服务尚未确认停止，未删除文件；请稍后重试。")
      }
      let status = process.terminationStatus
      diagnostics.record(argument == "-k" ? "engine_stop_request" : "engine_stop_wait", code: status)
      // Wine returns 1 for -k when this prefix has no server. Always run -w
      // afterwards: only its successful exit confirms no server is still running.
      guard status == 0 || (argument == "-k" && status == 1) else {
        throw Failure("下载服务停止确认失败（\(status)），文件已保留，请重试。")
      }
    }
    guard !OfficialEngineDiagnostics.portIsOccupied(enginePort) else {
      diagnostics.record("engine_listener_remains_after_stop", code: Int32(enginePort))
      throw Failure("下载服务端口仍被占用，未继续清理文件；请稍后重试。")
    }
    engine = nil
  }

  static func permitsIncompleteCleanup(_ record: [String: Any]?, game: MiHoYoGame, windowsPath: String) -> Bool {
    guard let record, Self.matchesClient(record, game: game),
      let path = record["installPath"] as? String,
      let status = record["status"] as? String else { return false }
    return (status == "need_install" && path == windowsPath)
      || (status == "need_get_game" && path.isEmpty)
  }

  // Exclude pre-download from taskGames and blocksLaunch. It occupies the
  // downloader and must not overlap another writer, but never owns the game.
  private var preDownloadActive: Bool {
    if preDownloadOwner != nil { return true }
    guard engineStorageRoot.standardizedFileURL == GameRuntimePaths.userStorageRoot.standardizedFileURL else { return false }
    return Self.shared.preDownloadOwner != nil || Self.international.preDownloadOwner != nil
  }
  var isOccupied: Bool { preDownloadActive || !busy.isEmpty || !checking.isEmpty || !taskGames.isEmpty }

  /// Playing uses a separate prefix from the download engine. Only this
  /// client's maintenance (including detached unfinished work) blocks launch.
  func blocksLaunch(for game: MiHoYoGame) -> Bool {
    taskGames.contains(game) || busy.contains(game) || checking.contains(game)
      || cleaningDownloads.contains(game) || uninstalling.contains(game)
      || defaults.string(forKey: "games.\(game.rawValue).pendingInstall") != nil
      || defaults.string(forKey: "games.\(game.rawValue).pendingUninstall") != nil
  }

  func blockingMessage(for game: MiHoYoGame) -> String? {
    let tasks = taskGames
    guard let other = MiHoYoGame.allCases.first(where: { $0 != game && tasks.contains($0) }) else { return nil }
    if updates.contains(game) {
      return "请先处理\(other.clientTitle)的任务，再更新当前游戏。"
    }
    if game.displayExecutableURL != nil && !blocksLaunch(for: game) {
      return "\(other.clientTitle)有下载或维护任务，仍可启动当前游戏。"
    }
    return "\(other.clientTitle)有进行中或待确认的任务，请先切换到该游戏处理。"
  }

  func canResume(_ game: MiHoYoGame) -> Bool {
    !preDownloadActive && game.region == region && taskGames.isSubset(of: [game]) && busy.isEmpty && checking.isEmpty
      && cleaningDownloads.isEmpty
      && defaults.string(forKey: "games.\(game.rawValue).pendingUninstall") == nil
  }

  func hasPendingUninstall(_ game: MiHoYoGame) -> Bool {
    defaults.string(forKey: "games.\(game.rawValue).pendingUninstall") != nil
  }

  func reconcileUninstall(_ game: MiHoYoGame) {
    guard game.region == region, busy.isEmpty, checking.isEmpty, cleaningDownloads.isEmpty,
      taskGames.isSubset(of: [game]),
      let path = defaults.string(forKey: "games.\(game.rawValue).pendingUninstall") else { return }
    checking.insert(game)
    Task {
      defer { checking.remove(game) }
      do {
        try await connect()
        guard let directory = GameClientDirectoryPolicy.recordedDirectory(path) else { throw Failure("卸载记录中的路径无效，未改动文件。") }
        try checkTarget(directory, game: game)
        let record = try await localRecord(game)
        if defaults.bool(forKey: "games.\(game.rawValue).taskDetached"),
          Self.uninstallCanBeRestored(record, gameBiz: biz(game), path: path),
          (try? GameStorageManager.recognize(directory, game: game, locations: GameClientDirectoryPolicy.locations(defaults: defaults))) != nil {
          defaults.removeObject(forKey: "games.\(game.rawValue).pendingUninstall")
          defaults.removeObject(forKey: "games.\(game.rawValue).taskDetached")
          messages[game] = "卸载未完成，已恢复管理入口；建议先校验并修复游戏。"
          return
        }
        guard record?["status"] as? String == "need_get_game",
          record?["installPath"] as? String == "",
          !game.executableNames.contains(where: { FileManager.default.fileExists(atPath: URL(fileURLWithPath: path).appending(path: $0).path) }) else {
          throw Failure("后台卸载状态尚未确认，安装记录与任务保护已保留，请稍后再检查。")
        }
        for key in ["pendingUninstall", "pendingInstall", "pendingOperation", "installationRoot", "taskDetached", "retryableTask", "downloadDirectoryIdentity", "updateVersion"] {
          defaults.removeObject(forKey: "games.\(game.rawValue).\(key)")
        }
        if game == .genshin { defaults.removeObject(forKey: "games.genshinCN.installationRoot") }
        messages[game] = "已确认卸载完成"
      } catch { resetConnection(); messages[game] = error.localizedDescription }
    }
  }
  private var toggleRequested = false
  private var stagingPatch = false
  private var patchDownload: Task<Void, Error>?

  static func uninstallCanBeRestored(_ record: [String: Any]?, gameBiz: String, path: String) -> Bool {
    record?["gameBiz"] as? String == gameBiz
      && record?["status"] as? String == "ready"
      && record?["installPath"] as? String == "Z:" + path.replacingOccurrences(of: "/", with: "\\")
  }
  private var engine: Process?
  private var socket: URLSessionWebSocketTask?
  private var requestID = 0
  private let queryGate = OfficialEngineQueryGate()
  private var connecting = false
  private let windowSupport: NativeGameWindowSupport?

  init(resourceURL: URL? = Bundle.main.resourceURL, region: GameClientRegion = .china,
    storageRoot: URL = GameRuntimePaths.userStorageRoot, port: UInt16? = nil, engineArchive: URL? = nil,
    defaults: UserDefaults = .standard, commands: OfficialEngineCommands? = nil) {
    self.region = region
    self.engineStorageRoot = storageRoot
    self.enginePort = port ?? region.enginePort
    self.engineArchiveOverride = engineArchive
    self.defaults = defaults
    self.commands = commands
    self.diagnostics = OfficialEngineDiagnostics(storageRoot: storageRoot)
    windowSupport = NativeGameWindowSupport.resolve(resourceURL: resourceURL)
  }

  func togglePause() {
    guard !changingDownloadState, !controllableDownloads.isEmpty else { return }
    if stagingPatch {
      if paused.remove(.starRail) == nil {
        paused.insert(.starRail)
        progress[.starRail] = progress[.starRail]?.paused()
        patchDownload?.cancel()
      }
      return
    }
    changingDownloadState = true
    toggleRequested = true
  }

  /// The confirmed directory must still match the official engine's record.
  func uninstall(_ game: MiHoYoGame, expectedDirectory: URL) async -> Bool {
    guard game.region == region, !isOccupied else { return false }
    if let issue = GameClientDirectoryPolicy.issue(for: expectedDirectory, client: game, locations: GameClientDirectoryPolicy.locations(defaults: defaults)) {
      messages[game] = issue
      return false
    }
    defaults.removeObject(forKey: "games.\(game.rawValue).taskDetached")
    busy.insert(game)
    uninstalling.insert(game)
    defer { busy.remove(game); uninstalling.remove(game) }
    do {
      guard expectedDirectory.pathComponents.count > 3,
        expectedDirectory.standardizedFileURL == expectedDirectory.resolvingSymlinksInPath().standardizedFileURL,
        game.executableNames.contains(where: {
          FileManager.default.isReadableFile(atPath: expectedDirectory.appending(path: $0).path)
        }) else { throw Failure("目录无法安全识别，未执行卸载。") }
      try await connect()
      try await requireLinkedDirectory(game, target: expectedDirectory)
      try checkTarget(expectedDirectory, game: game)
      messages[game] = "正在卸载游戏…"
      defaults.set(expectedDirectory.path, forKey: "games.\(game.rawValue).pendingUninstall")
      let reply = try await query("uninstallGame", ["gameBiz": biz(game), "package": game.officialPackage,
        "path": "Z:" + expectedDirectory.path.replacingOccurrences(of: "/", with: "\\"), "killProcess": false])
      guard (reply as? [String: Any])?["result"] as? String == "success" else {
        if (reply as? [String: Any])?["result"] as? String == "fail" {
          defaults.removeObject(forKey: "games.\(game.rawValue).pendingUninstall")
        }
        throw Failure("官方服务未完成卸载，原目录记录已保留，请检查游戏是否仍在运行。")
      }
      guard !game.executableNames.contains(where: {
        FileManager.default.fileExists(atPath: expectedDirectory.appending(path: $0).path)
      }) else { throw Failure("卸载后仍检测到游戏文件，未清除安装记录。") }
      for key in ["installationRoot", "pendingInstall", "pendingOperation", "retryableTask", "downloadDirectoryIdentity", "updateVersion"] {
        defaults.removeObject(forKey: "games.\(game.rawValue).\(key)")
      }
      if game == .genshin { defaults.removeObject(forKey: "games.genshinCN.installationRoot") }
      invalidateVersion(game)
      defaults.removeObject(forKey: "games.\(game.rawValue).pendingUninstall")
      messages[game] = "游戏已卸载，兼容环境与其他游戏保留。"
      return true
    } catch {
      messages[game] = error.localizedDescription
      resetConnection()
      return false
    }
  }

  private func biz(_ game: MiHoYoGame) -> String { game.officialBiz }

  static func matchesClient(_ record: [String: Any], game: MiHoYoGame) -> Bool {
    OfficialDownloadPolicy.matches(record, client: game)
  }

  private func localRecord(_ game: MiHoYoGame) async throws -> [String: Any]? {
    let reply = try await query("getLocalGameInfo", ["gameBiz": biz(game), "package": game.officialPackage])
    return OfficialDownloadPolicy.record(in: reply, client: game)
  }

  private func checkTarget(_ target: URL, game: MiHoYoGame) throws {
    if let issue = GameClientDirectoryPolicy.issue(for: target, client: game,
      locations: GameClientDirectoryPolicy.locations(defaults: defaults)) { throw Failure(issue) }
    if MiHoYoGame.isInstallationDiskOffline(target, mountedVolumes: FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil) ?? []) {
      throw Failure("原安装磁盘未连接，未写入文件。请重新连接原磁盘后继续。")
    }
  }

  private func wait(_ duration: Duration) async throws {
    if let commands { try await commands.wait(duration) } else { try await Task.sleep(for: duration) }
    try Task.checkCancellation()
  }

  private func checkFreeSpace(_ directory: URL, required: UInt64) throws {
    let available: UInt64
    if let commands { available = try commands.availableSpace(directory) }
    else { available = try OfficialDownloadPolicy.availableSpace(at: directory) }
    guard available >= required else {
      throw Failure("游戏磁盘空间不足：至少需要 \(StatusFormatting.bytes(required))，当前可用 \(StatusFormatting.bytes(available))。请释放空间后重试。")
    }
  }

  /// Read-only diagnostic used to validate the pinned regional engine without downloading a game.
  func inspectInstallMetadata(_ game: MiHoYoGame, directory: URL) async throws -> [String: Any] {
    guard game.region == region else { throw Failure("客户端版本与下载服务不匹配。") }
    try await connect()
    return try await query("getGameInstallInfo", ["gameBiz": biz(game), "package": game.officialPackage,
      "dir": "Z:" + directory.path.replacingOccurrences(of: "/", with: "\\")]) as? [String: Any] ?? [:]
  }

  func stopIsolatedDiagnosticEngine() async throws {
    guard engineStorageRoot.standardizedFileURL != GameRuntimePaths.userStorageRoot.standardizedFileURL,
      enginePort != GameClientRegion.china.enginePort, enginePort != GameClientRegion.global.enginePort else {
      throw Failure("仅可停止独立诊断目录的下载服务。")
    }
    if engine == nil && !OfficialEngineDiagnostics.portIsOccupied(enginePort) { return }
    try await stopDownloadEngine()
  }

  #if DEBUG
  func previewPreDownload(_ game: MiHoYoGame, running: Bool) {
    guard commands != nil, engineStorageRoot != GameRuntimePaths.userStorageRoot else { return }
    versionNotices[game] = "版本 4.7.0"
    var offer = GamePreDownload(path: game.defaultDirectory.path, current: "4.7.0", target: "4.8.0")
    if running {
      preDownloadOwner = game
      offer.phase = .downloading
      offer.progress = OfficialTaskProgress(event: ["status":"progressing", "type":"pre_download",
        "percent":5.91, "processedBytes":268_300_000, "totalBytes":4_533_391_635,
        "downloadSpeed":45_000_000], operation:.install)
    }
    preDownloads[game] = offer
  }

  /// Probe a copy of an already-linked prefix without associating a game or submitting a download.
  func inspectIsolatedGlobalUpdate(_ game: MiHoYoGame, at target: URL) async throws -> [String: Any] {
    guard region == .global, game.region == region, !isOccupied,
      engineStorageRoot.resolvingSymlinksInPath().path != GameRuntimePaths.userStorageRoot.resolvingSymlinksInPath().path,
      enginePort != GameClientRegion.china.enginePort, enginePort != GameClientRegion.global.enginePort else {
      throw Failure("只能在独立的国际服下载环境中查询更新。")
    }
    busy.insert(game)
    defer { busy.remove(game); progress[game] = nil }
    try await prepareGlobalEngineForNewTask(game)
    try await connect()
    try await requireLinkedDirectory(game, target: target, automaticallyAssociate: false)
    return try await checkedUpdate(game)
  }

  // Offscreen previews use an isolated installer with mock commands only.
  func previewUpdate(_ game: MiHoYoGame, current: String, latest: String, transfer: OfficialTaskProgress?) {
    guard commands != nil, engineStorageRoot != GameRuntimePaths.userStorageRoot else { return }
    updates.insert(game)
    versionNotices[game] = "\(current) → \(latest)"
    if let transfer {
      busy.insert(game)
      activeOperations[game] = .update
      controllableDownloads.insert(game)
      progress[game] = transfer
    }
  }

  /// Integration-test entry point restricted to a disposable prefix and its child directory.
  func startIsolatedDiagnosticDownload(_ game: MiHoYoGame, directory: URL) async throws {
    guard engineStorageRoot.standardizedFileURL != GameRuntimePaths.userStorageRoot.standardizedFileURL,
      enginePort != GameClientRegion.china.enginePort, enginePort != GameClientRegion.global.enginePort,
      directory.resolvingSymlinksInPath().path.hasPrefix(engineStorageRoot.resolvingSymlinksInPath().path + "/"),
      !FileManager.default.fileExists(atPath: directory.path), game.region == region else {
      throw Failure("诊断下载仅允许写入独立目录的新子文件夹。")
    }
    _ = try await inspectInstallMetadata(game, directory: directory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    guard let id = Self.directoryIdentity(directory) else { throw Failure("无法确认独立诊断目录。") }
    defaults.set(["path": directory.path, "id": id], forKey: "games.\(game.rawValue).downloadDirectoryIdentity")
    try await clearEvent(game)
    defaults.set(directory.path, forKey: "games.\(game.rawValue).pendingInstall")
    defaults.set("install", forKey: "games.\(game.rawValue).pendingOperation")
    let response = try await query("startDownload", ["gameBiz": game.officialBiz,
      "package": game.officialPackage, "path": "Z:" + directory.path.replacingOccurrences(of: "/", with: "\\"),
      "voiceLangList": [], "packageType": "FULL", "createShortcut": false, "createShortcutInStartMenu": false]) as? [String: Any]
    if let outcome = response?["result"] as? String, outcome != "success" {
      throw Failure("诊断下载未创建成功：result=\(outcome), errorCode=\(response?["errorCode"] ?? "missing")")
    }
    // The frontend may reload during initialization. Reattach the listener and
    // repeat pause until an actual stopped-download event arrives.
    var lastStatus: String?
    for attempt in 0..<80 {
      try await Task.sleep(for: .milliseconds(500))
      let status = try await latestEvent(game)?["status"] as? String
      if status != lastStatus { print("DIAGNOSTIC_DOWNLOAD_STATUS \(status ?? "pending")"); lastStatus = status }
      if status == "cancelled" {
        busy.insert(game)
        paused.insert(game)
        activeOperations[game] = .install
        return
      }
      if attempt % 4 == 0 {
        _ = try await query("pauseDownload", ["gameBiz": game.officialBiz, "package": game.officialPackage])
      }
    }
    throw Failure("诊断下载未确认暂停。")
  }
  #endif

  func invalidateVersion(_ game: MiHoYoGame) {
    if preDownloadOwner != game { preDownloads[game] = nil }
    engineUpdates.remove(game)
    refreshIDs.removeValue(forKey: game)
    versionChecks.remove(game)
    versionCache.removeValue(forKey: game)
    versionNotices.removeValue(forKey: game)
    updates.remove(game)
  }

  // Once begun, checks belong to this client, not the transient SwiftUI view.
  // A foreground transition or game switch cannot cancel an ongoing receipt scan.
  func refreshHome(_ game: MiHoYoGame) {
    guard game.region == region else { return }
    Task {
      if Self.pendingOperation(for: game, defaults: defaults) == .update || game == .zenlessZoneZeroGlobal {
        await reviewPendingUpdateIfReady(game)
      }
      await refreshVersion(game)
    }
  }

  private func latestVersion(_ game: MiHoYoGame) async throws -> String {
    if let commands { return try await commands.latestVersion(game) }
    return try await OfficialGameVersion.latest(for: game)
  }

  private func release(_ game: MiHoYoGame) async throws -> OfficialGameVersion.Release {
    if let commands {
      if let release = commands.release { return try await release(game) }
      return .init(main: try await commands.latestVersion(game), preDownload: nil)
    }
    return try await OfficialGameVersion.release(for: game)
  }

  private func updateDirectory(_ game: MiHoYoGame) -> URL? {
    if let configured = game.configuredDirectory(defaults: defaults) { return configured }
    guard defaults.object(forKey: game.installationDirectoryKey) == nil,
      OfficialGameVersion.installed(at: game.defaultDirectory, for: game) != nil else { return nil }
    return game.defaultDirectory
  }

  // Homepage probes never boot Wine, associate a folder, or submit a job.
  func refreshVersion(_ game: MiHoYoGame, force: Bool = false) async {
    guard game.region == region, !blocksLaunch(for: game), !versionChecks.contains(game),
      !MiHoYoGame.isInstallationDiskOffline(game.configuredDirectory(defaults: defaults),
        mountedVolumes: FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil) ?? []) else { return }
    let target = game.configuredDirectory(defaults: defaults) ?? game.defaultDirectory
    guard let version = OfficialGameVersion.installed(at: target, for: game) else {
      if versionCache[game] != nil { invalidateVersion(game) }
      return
    }
    if let cached = versionCache[game], cached.path == target.path, cached.version == version {
      if !force && cached.time.duration(to: .now) < .seconds(120) { return }
    } else if versionCache[game] != nil { invalidateVersion(game) }
    let id = UUID()
    refreshIDs[game] = id
    versionChecks.insert(game)
    defer {
      if refreshIDs[game] == id {
        refreshIDs.removeValue(forKey: game)
        versionChecks.remove(game)
      }
    }
    func valid() -> Bool {
      !Task.isCancelled && refreshIDs[game] == id && !blocksLaunch(for: game)
        && (game.configuredDirectory(defaults: defaults) ?? game.defaultDirectory).path == target.path
        && OfficialGameVersion.installed(at: target, for: game) == version
    }
    do {
      let versions = try await release(game)
      let latest = versions.main
      guard valid(), let order = OfficialGameVersion.compare(local: version, latest: latest) else { return }
      updatePreDownloadOffer(game, root: target, installed: version, versions: versions)
      versionCache[game] = (target.path, version, latest, .now)
      switch order {
      case .orderedAscending:
        if messages[game] == Self.currentVersionMessage || messages[game] == "更新完成" {
          messages.removeValue(forKey: game)
        }
        updates.insert(game)
        versionNotices[game] = "\(version) → \(latest)"
      case .orderedSame:
        // A separate need_update reported by HYP may be a same-version patch.
        if !engineUpdates.contains(game) { updates.remove(game) }
        versionNotices[game] = "版本 \(version)"
      case .orderedDescending:
        versionNotices[game] = "本地版本 \(version) 高于官方版本，暂不处理。"
      }
    } catch {
      guard valid(), !updates.contains(game) else { return }
      versionNotices[game] = error as? OfficialGameVersion.Failure == .untrustedPeer
        ? "未能验证版本服务证书，可在「…」中重新检查更新"
        : "暂时无法获取最新版本，可在「…」中重新检查更新"
    }
  }

  private var engineUpdates: Set<MiHoYoGame> = []
  private static let currentVersionMessage = "当前已是最新版本"

  private func knownTarget(_ game: MiHoYoGame, at root: URL) -> String? {
    if let receipt = defaults.dictionary(forKey: "games.\(game.rawValue).updateVersion"),
      receipt["path"] as? String == root.path, let target = receipt["target"] as? String, !target.isEmpty {
      return target
    }
    guard let cached = versionCache[game], cached.path == root.path,
      OfficialGameVersion.compare(local: cached.version, latest: cached.latest) == .orderedAscending else { return nil }
    return cached.latest
  }

  private func checkRequiredVersion(_ game: MiHoYoGame, at root: URL) throws {
    guard let target = knownTarget(game, at: root) else { return }
    guard let local = OfficialGameVersion.installed(at: root, for: game),
      let comparison = OfficialGameVersion.compare(local: local, latest: target),
      comparison != .orderedAscending else {
      throw Failure("官方已发布 \(target)，下载服务尚未同步。请稍后重试更新。")
    }
  }

  // The public main branch can answer a version question even when the download
  // service has no installation path. Never use it to finalize existing work.
  private func resolveManualVersion(_ game: MiHoYoGame, at target: URL, checkOnly: Bool) async throws -> Bool {
    guard !engineUpdates.contains(game),
      defaults.string(forKey: "games.\(game.rawValue).pendingInstall") == nil,
      let local = OfficialGameVersion.installed(at: target, for: game) else { return false }
    func revalidate() throws {
      try Task.checkCancellation()
      guard updateDirectory(game)?.path == target.path,
        OfficialGameVersion.installed(at: target, for: game) == local else {
        throw Failure("游戏目录或版本已变化，请重新检查更新。")
      }
    }
    let versions = try? await release(game)
    try revalidate()
    guard let versions, let order = OfficialGameVersion.compare(local: local, latest: versions.main) else { return false }
    updatePreDownloadOffer(game, root: target, installed: local, versions: versions)
    let latest = versions.main
    if order == .orderedAscending {
      versionCache[game] = (target.path, local, latest, .now)
      versionNotices[game] = "\(local) → \(latest)"
      updates.insert(game)
      if checkOnly { messages[game] = "发现新版本，点击「更新游戏」即可更新。" }
      return checkOnly
    }
    guard order == .orderedSame else { return false }
    try checkRequiredVersion(game, at: target)
    if preDownloads[game] != nil, checkOnly {
      updates.remove(game)
      versionCache[game] = (target.path, local, latest, .now)
      versionNotices[game] = "版本 \(local)"
      messages[game] = nil
      return true
    }

    // A linked engine may still know about a same-version patch. An empty
    // waiting/unregistered record has no such evidence and needs no association.
    if commands != nil || socket != nil || OfficialEngineDiagnostics.portIsOccupied(enginePort) {
      try await connect()
      guard let record = try await localRecord(game), record["installPath"] as? String == "",
        let status = record["status"] as? String, ["waiting", "need_get_game"].contains(status) else { return false }
    }
    try revalidate()
    updates.remove(game)
    versionCache[game] = (target.path, local, latest, .now)
    versionNotices[game] = "版本 \(local)"
    messages[game] = Self.currentVersionMessage
    return true
  }

  func checkForUpdates(_ game: MiHoYoGame) {
    guard game.region == region, !isOccupied else { return }
    refreshIDs.removeValue(forKey: game)
    versionChecks.remove(game)
    checking.insert(game)
    messages[game] = "正在检查更新…"
    Task {
      defer { checking.remove(game) }
      do {
        guard let target = updateDirectory(game) else { throw Failure("请先定位游戏目录。") }
        try checkTarget(target, game: game)
        if try await resolveManualVersion(game, at: target, checkOnly: true) { return }
        try await connect()
        try await requireLinkedDirectory(game, target: target)
        let info = try await checkedUpdate(game)
        if Self.updateStatus(info) == .available {
          engineUpdates.insert(game)
          updates.insert(game)
          messages[game] = "发现新版本，点击「更新游戏」即可更新。"
        } else if Self.updateStatus(info) == .current {
          try checkRequiredVersion(game, at: target)
          invalidateVersion(game)
          messages[game] = Self.currentVersionMessage
        } else {
          messages[game] = "当前状态需要校验修复，未确认已是最新版本"
        }
      } catch UpdateQueryError.unavailable {
        resetConnection()
        checking.remove(game)
        await refreshVersion(game, force: true)
        messages[game] = updates.contains(game)
          ? "发现新版本。下载服务暂时无法查询更新，请稍后重试。"
          : "下载服务暂时无法确认更新，请稍后重试。"
      } catch {
        resetConnection()
        messages[game] = error.localizedDescription
      }
    }
  }

  enum UpdateStatus: Equatable { case available, current, unknown }

  static func updateStatus(_ info: [String: Any]) -> UpdateStatus {
    guard info["result"] as? String == "success" else { return .unknown }
    switch info["status"] as? String {
    case "need_update": return .available
    case "ready": return .current
    default: return .unknown
    }
  }

  private enum UpdateQueryError: LocalizedError {
    case unavailable, mismatch, engineUpgrade
    var errorDescription: String? {
      switch self {
      case .unavailable: "官方服务暂时无法查询更新。请检查网络后重试，已保留游戏文件。"
      case .mismatch: "官方更新记录与所选区服或安装包不符。请核对区服和游戏目录。"
      case .engineUpgrade: "官方要求升级下载组件。请先在设置中检查星桥更新，再重试游戏更新。"
      }
    }
  }

  private func checkedUpdate(_ game: MiHoYoGame) async throws -> [String: Any] {
    let response: Any?
    do { response = try await query("checkGameUpdate", ["gameBiz": biz(game), "package": game.officialPackage]) }
    catch {
      try Task.checkCancellation()
      throw UpdateQueryError.unavailable
    }
    guard let info = response as? [String: Any]
      else { throw UpdateQueryError.unavailable }
    guard OfficialDownloadPolicy.metadataMatches(info, client: game) else { throw UpdateQueryError.mismatch }
    if info["result"] as? String == "need_self_update" { throw UpdateQueryError.engineUpgrade }
    guard info["result"] as? String == "success" else { throw UpdateQueryError.unavailable }
    return info
  }

  func migrationCopy(_ game: MiHoYoGame) -> URL? {
    GameClientDirectoryPolicy.recordedDirectory(defaults.string(forKey: "games.\(game.rawValue).migrationCopy"))
  }

  func migrationPartial(_ game: MiHoYoGame) -> URL? {
    guard let path = defaults.string(forKey: "games.\(game.rawValue).migrationPartial"),
      defaults.string(forKey: "games.\(game.rawValue).migrationPartialSource") == game.configuredDirectory(defaults: defaults)?.path else { return nil }
    return GameClientDirectoryPolicy.recordedDirectory(path)
  }

  func migrateGame(_ game: MiHoYoGame, from source: URL, to container: URL) {
    guard game.region == region, !isOccupied, !blocksLaunch(for: game),
      game.configuredDirectory(defaults: defaults)?.standardizedFileURL.path == source.standardizedFileURL.path,
      migrationCopy(game) == nil else { return }
    busy.insert(game)
    migrationProgress[game] = .init(completedBytes: 0, totalBytes: 0, phase: "正在准备迁移")
    messages[game] = "正在准备迁移，原文件保留"
    diagnostics.record("migration_started_" + game.rawValue)
    migrationTasks[game] = Task {
      defer {
        busy.remove(game); migrationProgress.removeValue(forKey: game)
        migrationTasks.removeValue(forKey: game)
      }
      do {
        let destination = container.appending(path: source.lastPathComponent, directoryHint: .isDirectory)
        for directory in [source, destination] {
          if let issue = GameClientDirectoryPolicy.issue(for: directory, client: game,
            locations: GameClientDirectoryPolicy.locations(defaults: defaults)) { throw Failure(issue) }
        }
        try await connect()
        try await requireLinkedDirectory(game, target: source)
        guard let record = try await localRecord(game),
          record["installPath"] as? String == "Z:" + source.path.replacingOccurrences(of: "/", with: "\\"),
          ["ready", "need_update"].contains(record["status"] as? String ?? "") else {
          throw Failure("后台客户端尚未空闲，请完成下载、校验或更新后再迁移。")
        }
        let partial = migrationPartial(game)
        let seed = partial?.deletingLastPathComponent().standardizedFileURL.path == container.standardizedFileURL.path ? partial : nil
        let copier = Task.detached(priority: .utility) {
          try await GameStorageManager.migrate(source: source, to: container, game: game, resuming: seed) { value in
            await MainActor.run { self.migrationProgress[game] = value }
          }
        }
        let copied = try await withTaskCancellationHandler { try await copier.value } onCancel: { copier.cancel() }
        // Keep a recovery pointer before touching the official installation record.
        defaults.set(copied.path, forKey: "games.\(game.rawValue).migrationCopy")
        defaults.set(source.path, forKey: "games.\(game.rawValue).migrationSource")
        if seed != nil {
          defaults.removeObject(forKey: "games.\(game.rawValue).migrationPartial")
          defaults.removeObject(forKey: "games.\(game.rawValue).migrationPartialSource")
        }
        try Task.checkCancellation()
        try await completeMigrationAssociation(game, source: source, target: copied)
      } catch let error as GameMigrationPublicationFailure {
        defaults.set(error.copy.path, forKey: "games.\(game.rawValue).migrationCopy")
        defaults.set(error.destination.path, forKey: "games.\(game.rawValue).migrationDestination")
        defaults.set(source.path, forKey: "games.\(game.rawValue).migrationSource")
        messages[game] = error.localizedDescription + "。可从菜单完成迁移关联，无需重新复制。"
        diagnostics.record("migration_publish_failed_" + game.rawValue, code: Int32((error.underlying as NSError).code))
      } catch is CancellationError {
        messages[game] = migrationCopy(game) == nil ? "迁移已取消，原文件和启动路径未改变。" : "复制已完成，尚未切换位置；可从菜单完成迁移关联。"
        diagnostics.record("migration_cancelled_" + game.rawValue)
      } catch {
        messages[game] = "迁移未完成：\(error.localizedDescription) 原文件保留。" + (migrationCopy(game) == nil ? "" : " 新副本已校验，可从菜单重试迁移关联。")
        diagnostics.record("migration_failed_" + game.rawValue, code: Int32((error as NSError).code))
      }
    }
  }

  func cancelMigration(_ game: MiHoYoGame) { migrationTasks[game]?.cancel() }

  func retryMigrationAssociation(_ game: MiHoYoGame) {
    guard game.region == region, !isOccupied, !blocksLaunch(for: game), let target = migrationCopy(game),
      let path = defaults.string(forKey: "games.\(game.rawValue).migrationSource") else { return }
    busy.insert(game)
    migrationTasks[game] = Task {
      defer { busy.remove(game); migrationProgress.removeValue(forKey: game); migrationTasks.removeValue(forKey: game) }
      do { try await completeMigrationAssociation(game, source: URL(fileURLWithPath: path), target: target) }
      catch { messages[game] = "迁移关联未完成：\(error.localizedDescription) 两份文件均已保留。" }
    }
  }

  private func completeMigrationAssociation(_ game: MiHoYoGame, source: URL, target originalTarget: URL) async throws {
    var target = originalTarget
    guard game.configuredDirectory(defaults: defaults)?.standardizedFileURL.path == source.standardizedFileURL.path else {
      throw Failure("原安装路径已经改变，未自动切换。")
    }
    _ = try GameStorageManager.recognize(target, game: game, locations: GameClientDirectoryPolicy.locations(defaults: defaults))
    if let value = defaults.object(forKey: "games.\(game.rawValue).migrationDestination") {
      guard let destination = GameClientDirectoryPolicy.recordedDirectory(value as? String) else {
        throw Failure("保存的迁移目标路径无效，原目录与副本均已保留。")
      }
      if let issue = GameClientDirectoryPolicy.issue(for: destination, client: game,
        locations: GameClientDirectoryPolicy.locations(defaults: defaults)) { throw Failure(issue) }
      try GameStorageManager.publishVerifiedCopy(target, to: destination)
      target = destination
      defaults.set(destination.path, forKey: "games.\(game.rawValue).migrationCopy")
      defaults.removeObject(forKey: "games.\(game.rawValue).migrationDestination")
    }
    if let issue = GameClientDirectoryPolicy.issue(for: target, client: game,
      locations: GameClientDirectoryPolicy.locations(defaults: defaults)) { throw Failure(issue) }
    migrationProgress[game] = .init(completedBytes: 0, totalBytes: 0, phase: "正在切换启动和更新路径")
    messages[game] = "文件校验完成，正在关联新位置…"
    try await connect()
    try await linkExistingGame(game, target: target)
    try await requireLinkedDirectory(game, target: target, automaticallyAssociate: false)
    // Once the official engine has accepted the new path, commit even if cancellation arrived.
    guard game.saveDirectory(target, defaults: defaults) else {
      throw Failure("迁移关联后目录已变化，未切换本地记录。请保留副本并重新确认位置。")
    }
    retainedMigrationSources[game] = source
    defaults.removeObject(forKey: "games.\(game.rawValue).migrationCopy")
    defaults.removeObject(forKey: "games.\(game.rawValue).migrationSource")
    invalidateVersion(game)
    messages[game] = "迁移完成，启动和更新已切换到新位置；原副本保留，可在确认游戏正常后自行清理。"
    diagnostics.record("migration_succeeded_" + game.rawValue)
  }

  enum DirectoryStatus: Equatable { case linked, unregistered, conflict, unavailable }

  /// Import must not bootstrap Wine/HYP, download components or change the official binding.
  func recognizeExistingForImport(_ directory: URL, game: MiHoYoGame) async throws -> URL {
    guard game.region == region else { throw Failure("所选客户端与当前区服不匹配。") }
    let locations = GameClientDirectoryPolicy.locations(defaults: defaults)
    do { return try GameStorageManager.recognizeForImport(directory, game: game, defaults: defaults) }
    catch GameStorageError.unconfirmedClient { /* Ambiguous local layout: require an existing registration. */ }
    guard !isOccupied else { throw Failure("后台正有下载或维护任务，请在任务结束后重新定位。") }
    checking.insert(game)
    defer { checking.remove(game) }
    let root = try GameStorageManager.recognize(directory, game: game, locations: locations)
    try checkTarget(root, game: game)
    if commands == nil && socket == nil {
      guard OfficialEngineDiagnostics.portIsOccupied(enginePort), try await attachEngine(hideWindow: false) else {
        throw Failure("目录本身无法确认客户端区服，当前没有可读取的已运行官方下载服务。请先在对应官服启动器确认该安装。")
      }
    }
    let expected = "Z:" + root.path.replacingOccurrences(of: "/", with: "\\")
    guard let record = try await localRecord(game), record["status"] as? String == "ready",
      record["installPath"] as? String == expected else {
      throw Failure("官方服务没有此区服、发行包与目录的就绪记录，未导入。请选择对应官服安装目录。")
    }
    return try GameStorageManager.recognize(root, game: game, locations: GameClientDirectoryPolicy.locations(defaults: defaults))
  }

  static func matchingInstallation(_ found: [[String: Any]], biz: String, path: String, package: String = "") -> [String: Any]? {
    found.first {
      $0["gameBiz"] as? String == biz && $0["path"] as? String == path
        && $0["isFindDir"] as? Bool == true && $0["pathAvailable"] as? Bool == true
        && $0["package"] as? String == package && $0["errorCode"] as? Int == 0
    }
  }

  private func linkExistingGame(_ game: MiHoYoGame, target: URL, previous: [String: Any]? = nil) async throws {
    try checkTarget(target, game: game)
    guard let identity = Self.directoryIdentity(target) else { throw Failure("游戏目录不可用，请检查安装磁盘。") }
    let path = "Z:" + target.path.replacingOccurrences(of: "/", with: "\\")
    let found = try await query("findGame", ["gameBiz": biz(game), "package": game.officialPackage, "dir": path]) as? [[String: Any]] ?? []
    guard let candidate = Self.matchingInstallation(found, biz: biz(game), path: path, package: game.officialPackage) else {
      throw Failure("官方服务未能识别此游戏目录，请确认客户端完整后重试。")
    }
    if let previous {
      guard let latest = try await localRecord(game),
        latest["installPath"] as? String == previous["installPath"] as? String,
        latest["status"] as? String == previous["status"] as? String,
        updateDirectory(game)?.path == target.path else {
        throw Failure("游戏位置或任务已变化，请稍后重试。")
      }
    }
    _ = try await query("updateGameSettings", ["gameBiz": biz(game), "package": game.officialPackage, "data": ["autoUpdateWpf": false]])
    try Task.checkCancellation()
    try checkTarget(target, game: game)
    guard Self.directoryIdentity(target) == identity, previous == nil || updateDirectory(game)?.path == target.path else {
      throw Failure("游戏目录已改变，请重新定位游戏目录。")
    }
    let linked = try await query("linkGame", ["games": [candidate]]) as? [[String: Any]] ?? []
    guard linked.contains(where: { Self.matchesClient($0, game: game) && $0["isLinked"] as? Bool == true }) else {
      throw Failure("官方服务未完成目录关联，游戏文件保留，请稍后重试。")
    }
  }

  static func directoryStatus(_ info: [String: Any]?, biz: String, expected: String) -> DirectoryStatus {
    guard let info, info["gameBiz"] as? String == biz,
      let path = info["installPath"] as? String else { return .unavailable }
    if path == expected { return .linked }
    if !path.isEmpty { return .conflict }
    return info["status"] as? String == "need_get_game" ? .unregistered : .unavailable
  }

  private func requireLinkedDirectory(_ game: MiHoYoGame, target: URL, automaticallyAssociate: Bool = true) async throws {
    try checkTarget(target, game: game)
    let expected = "Z:" + target.path.replacingOccurrences(of: "/", with: "\\")
    var info: [String: Any]?
    for attempt in 0..<10 {
      info = try await localRecord(game)
      if Self.directoryStatus(info, biz: biz(game), expected: expected) != .unavailable { break }
      if attempt == 0, automaticallyAssociate, info?["status"] as? String == "waiting",
        info?["installPath"] as? String == "" { _ = try await checkedUpdate(game) }
      if attempt < 9 { try await wait(.milliseconds(500)) }
    }
    let binding = Self.directoryStatus(info, biz: biz(game), expected: expected)
    if binding == .linked { return }
    guard let info, binding != .unavailable else {
      throw Failure("暂时无法确认安装位置，请稍后重试。")
    }
    guard automaticallyAssociate, Self.pendingOperation(for: game, defaults: defaults) == nil,
      !hasPendingUninstall(game), updateDirectory(game)?.path == target.path,
      binding == .unregistered || (preDownloadOwner == nil &&
        ["ready", "need_update"].contains(info["status"] as? String ?? "")) else {
      throw Failure("更新服务正在使用其他目录。请先确认原任务已结束，再重新定位游戏目录。")
    }
    guard GameClientDirectoryPolicy.isDirectDirectoryPath(target), let identity = Self.directoryIdentity(target),
      let version = OfficialGameVersion.installed(at: target, for: game) else {
      throw Failure("无法确认当前游戏和区服，请重新定位游戏目录。")
    }
    try await linkExistingGame(game, target: target, previous: info)
    try await requireLinkedDirectory(game, target: target, automaticallyAssociate: false)
    guard Self.directoryIdentity(target) == identity, updateDirectory(game)?.path == target.path,
      OfficialGameVersion.installed(at: target, for: game) == version else {
      throw Failure("游戏位置或版本已改变，请重新检查更新。")
    }
  }

  enum Operation: String {
    case install, update, repair
    var label: String {
      switch self { case .install: "下载"; case .update: "更新"; case .repair: "修复" }
    }
  }

  static func pendingOperation(for game: MiHoYoGame, defaults: UserDefaults = .standard) -> Operation? {
    guard defaults.string(forKey: "games.\(game.rawValue).pendingInstall") != nil else { return nil }
    return Operation(rawValue: defaults.string(forKey: "games.\(game.rawValue).pendingOperation") ?? "install")
  }

  /// A definite rejection or failure can be retried. A timeout/disconnection is not a
  /// failure receipt: the engine may still be writing, so never resubmit it blindly.
  private func markRetryable(_ game: MiHoYoGame, target: URL, operation: Operation) {
    defaults.set(["path": target.path, "operation": operation.rawValue], forKey: "games.\(game.rawValue).retryableTask")
  }

  private func isRetryable(_ game: MiHoYoGame, path: String, operation: Operation) -> Bool {
    let record = defaults.dictionary(forKey: "games.\(game.rawValue).retryableTask")
    return record?["path"] as? String == path && record?["operation"] as? String == operation.rawValue
  }

  // A second source can confirm completion after an exact ready binding. It
  // must never authorize a download or override an explicit client mismatch.
  private func completionVersion(_ game: MiHoYoGame, target: URL) async throws
    -> (info: [String: Any], tag: String?) {
    do { return (try await checkedUpdate(game), nil) }
    catch UpdateQueryError.unavailable {
      guard let local = OfficialGameVersion.installed(at: target, for: game) else {
        throw Failure("无法确认本地区服或版本。请检查安装目录后重试，更新记录已保留。")
      }
      if let context = defaults.dictionary(forKey: "games.\(game.rawValue).updateVersion") {
        guard context["path"] as? String == target.path,
          context["confirmed"] as? Bool == true || (context["source"] as? String).map({
            OfficialGameVersion.compare(local: $0, latest: local) == .orderedAscending
          }) == true else {
          throw Failure("下载服务尚未确认本次补丁已完成。请稍后继续更新，已保留文件。")
        }
      }
      let latest: String
      do { latest = try await latestVersion(game) }
      catch is CancellationError { throw CancellationError() }
      catch OfficialGameVersion.Failure.untrustedPeer {
        throw Failure("无法验证官方版本服务的证书。请检查网络和系统时间后继续更新，游戏文件已保留。")
      } catch { throw UpdateQueryError.unavailable }
      guard OfficialGameVersion.compare(local: local, latest: latest) == .orderedSame else {
        throw Failure("本地版本 \(local) 与官方正式版本 \(latest) 不一致。请稍后继续更新。")
      }
      return (["result": "success", "status": "ready"], latest)
    }
  }

  private func finish(_ game: MiHoYoGame, target: URL, operation: Operation,
    receivedSuccess: Bool = false,
    confirmation: (info: [String: Any], tag: String?)? = nil) async throws {
    let reviewID = UUID()
    reviews[game] = (reviewID, OfficialProgressTracker())
    progress[game] = .confirming(operation: operation)
    defer {
      if reviews[game]?.id == reviewID {
        reviews.removeValue(forKey: game)
        progress.removeValue(forKey: game)
      }
    }
    try checkTarget(target, game: game)
    guard let verifiedDirectoryID = Self.directoryIdentity(target) else {
      throw Failure("游戏目录已消失或不可访问，未确认安装完成。请连接原磁盘后重试。")
    }
    try checkDownloadWitness(game, target: target)
    let windows = "Z:" + target.path.replacingOccurrences(of: "/", with: "\\")
    guard let local = try await localRecord(game), local["installPath"] as? String == windows,
      local["status"] as? String == "ready" else {
      throw Failure("尚未收到此客户端和目录的就绪记录，未标记完成。请稍后重新连接任务。")
    }
    var confirmedTag: String?
    var updateInfo: [String: Any]?
    if operation == .update {
      let check: (info: [String: Any], tag: String?)
      if let confirmation { check = confirmation }
      else { check = try await completionVersion(game, target: target) }
      guard Self.updateStatus(check.info) == .current else {
        throw Failure("官方服务尚未确认更新至当前版本，文件与更新记录已保留。请稍后重试。")
      }
      confirmedTag = check.tag
      updateInfo = check.info
      try checkRequiredVersion(game, at: target)
    }
    // A scoped success is emitted after HYP's own verification. A restart
    // can also preserve this receipt for the exact pending update.
    let receipt = defaults.dictionary(forKey: "games.\(game.rawValue).updateVersion")
    let confirmedUpdate = operation == .update && receipt?["path"] as? String == target.path
      && receipt?["confirmed"] as? Bool == true
    let officialSuccess = operation != .repair && (receivedSuccess || confirmedUpdate)
    let installed = officialSuccess ? OfficialGameVersion.installed(at: target, for: game) : nil
    if officialSuccess {
      if operation == .update, installed == nil {
        throw Failure("无法确认更新后的游戏版本和区服，请检查安装目录后继续更新。")
      }
      for record in [local, updateInfo].compactMap({ $0 }) {
        if let path = record["installPath"] as? String, path != windows {
          throw Failure("官方记录中的游戏目录已变化，请确认原安装目录后重试。")
        }
        if let version = record["version"] as? String, !version.isEmpty, version != installed {
          throw Failure("官方记录与安装目录中的游戏版本不一致，请重新检查更新。")
        }
      }
    }
    do {
      _ = try GameStorageManager.recognize(target, game: game, locations: GameClientDirectoryPolicy.locations(defaults: defaults))
      if !officialSuccess || installed == nil {
        try await reviewFiles(game, at: target, operation: operation, reviewID: reviewID)
      }
    } catch is CancellationError {
      throw CancellationError()
    } catch let error as PetitPlanetReceipt.Failure {
      // No evidence of damaged files. Keep the pending operation and allow a receipt-only retry.
      try Task.checkCancellation()
      guard Self.directoryIdentity(target) == verifiedDirectoryID,
        defaults.string(forKey: "games.\(game.rawValue).pendingInstall") == target.path,
        Self.pendingOperation(for: game, defaults: defaults) == operation else {
        throw Failure("任务或目录已变化，请检查原安装目录。")
      }
      defaults.set(["path": target.path, "operation": operation.rawValue, "receiptOnlyID": verifiedDirectoryID],
        forKey: "games.\(game.rawValue).retryableTask")
      throw error
    } catch {
      // Only offer an explicit repair, not an automatic destructive restart/full download.
      try Task.checkCancellation()
      try checkTarget(target, game: game)
      guard Self.directoryIdentity(target) == verifiedDirectoryID,
        defaults.string(forKey: "games.\(game.rawValue).pendingInstall") == target.path else {
        throw Failure("任务目录已经改变，未确认完成。")
      }
      defaults.set(Operation.repair.rawValue, forKey: "games.\(game.rawValue).pendingOperation")
      markRetryable(game, target: target, operation: .repair)
      throw Failure("本地文件复核未通过，未标记完成。请点击「继续修复」由官方服务检查缺失或损坏文件。")
    }
    try Task.checkCancellation()
    try checkTarget(target, game: game)
    guard Self.directoryIdentity(target) == verifiedDirectoryID,
      defaults.string(forKey: "games.\(game.rawValue).pendingInstall") == target.path,
      Self.pendingOperation(for: game, defaults: defaults) == operation else { throw Failure("任务记录已经改变，未标记完成。") }
    if let confirmedTag {
      if commands == nil, socket == nil || socket?.state != .running {
        resetConnection()
        guard try await attachEngine(hideWindow: false) else { throw UpdateQueryError.unavailable }
      }
      guard let fresh = try await localRecord(game), fresh["installPath"] as? String == windows,
        fresh["status"] as? String == "ready", Self.directoryIdentity(target) == verifiedDirectoryID,
        OfficialGameVersion.installed(at: target, for: game) == confirmedTag,
        defaults.string(forKey: "games.\(game.rawValue).pendingInstall") == target.path,
        Self.pendingOperation(for: game, defaults: defaults) == operation else {
        throw Failure("确认期间安装状态发生变化，已保留更新记录，请重试。")
      }
      try Task.checkCancellation()
    }
    if operation == .update { try checkRequiredVersion(game, at: target) }
    guard game.saveDirectory(target, defaults: defaults) else {
      throw Failure("校验后目录归属发生变化，未改动安装记录。请检查安装位置。")
    }
    for field in ["pendingInstall", "pendingOperation", "taskDetached", "retryableTask", "downloadDirectoryIdentity", "updateVersion"] {
      defaults.removeObject(forKey: "games.\(game.rawValue).\(field)")
    }
    invalidateVersion(game)
    messages[game] = operation == .repair ? "校验修复完成" : operation == .update ? "更新完成" : "安装完成"
  }

  private func checkDownloadWitness(_ game: MiHoYoGame, target: URL) throws {
    if let witness = defaults.dictionary(forKey: "games.\(game.rawValue).downloadDirectoryIdentity") {
      guard witness["path"] as? String == target.path, let id = witness["id"] as? String,
        Self.directoryIdentity(target) == id else {
        throw Failure("下载目录已被替换，未在新目录写入。请确认原安装磁盘和目录。")
      }
    }
  }

  /// Keep the full check for explicit repairs and incomplete recovery evidence.
  private func reviewFiles(_ game: MiHoYoGame, at target: URL, operation: Operation, reviewID: UUID) async throws {
    messages[game] = "正在核对游戏文件清单…"
    let prefix = enginePrefix
    let fetch = commands?.fetchReceipt ?? PetitPlanetReceipt.fetch
    progress[game] = .reviewing(operation: operation)
    let report: OfficialPackageReceipt.Progress = { [weak self] processed, total in
      guard total > 0 else { return }
      Task { @MainActor in
        guard let self, self.reviews[game]?.id == reviewID else { return }
        let fraction = Double(processed) / Double(total)
        guard fraction >= (self.progress[game]?.fraction ?? 0) else { return }
        self.progress[game] = self.reviews[game]?.tracker.review(processed: processed, total: total)
      }
    }
    let work = Task.detached(priority: .utility) {
      try await OfficialPackageReceipt.verifyInstalled(at: target, client: game, enginePrefix: prefix,
        fetch: fetch, progress: report)
    }
    try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
  }

  // A previous launcher can leave an already installed update pending if
  // checkGameUpdate failed. Reconcile only an idle, already-running engine.
  // Never start, pause or resubmit an operation from the homepage.
  func reviewPendingUpdateIfReady(_ game: MiHoYoGame) async {
    let operation = Self.pendingOperation(for: game, defaults: defaults)
    let isSelectionReview = operation == .repair && game == .zenlessZoneZeroGlobal
      && !attemptedSelectionReview.contains(game)
    guard canResume(game), operation == .update || isSelectionReview,
      !defaults.bool(forKey: "games.\(game.rawValue).taskDetached"),
      isSelectionReview || defaults.object(forKey: "games.\(game.rawValue).retryableTask") == nil,
      let path = defaults.string(forKey: "games.\(game.rawValue).pendingInstall"),
      let target = GameClientDirectoryPolicy.recordedDirectory(path),
      game.configuredDirectory(defaults: defaults)?.path == path,
      commands != nil || socket != nil || OfficialEngineDiagnostics.portIsOccupied(enginePort) else { return }
    checking.insert(game)
    defer { checking.remove(game) }
    do {
      try checkTarget(target, game: game)
      try checkDownloadWitness(game, target: target)
      if commands == nil, socket == nil {
        guard try await attachEngine(hideWindow: false) else { return }
      }
      let event = try await latestEvent(game)
      if let event, event["status"] as? String != "success" { return }
      if isSelectionReview {
        // Older versions classified a failed full-list review as a repair.
        // Recheck the actual selected files once, without submitting a new job.
        guard isRetryable(game, path: path, operation: .repair),
          let receipt = defaults.dictionary(forKey: "games.\(game.rawValue).updateVersion"),
          receipt["path"] as? String == path, receipt["target"] as? String == "3.4.0",
          OfficialGameVersion.installed(at: target, for: game) == "3.4.0",
          let record = try await localRecord(game), record["status"] as? String == "ready",
          record["version"] as? String == "3.4.0",
          record["installPath"] as? String == "Z:" + path.replacingOccurrences(of: "/", with: "\\")
        else { return }
        attemptedSelectionReview.insert(game)
        try await finish(game, target: target, operation: .repair)
        return
      }
      if let context = defaults.dictionary(forKey: "games.\(game.rawValue).updateVersion"),
        context["confirmed"] as? Bool != true {
        guard context["path"] as? String == path, let old = context["source"] as? String, !old.isEmpty,
          let local = OfficialGameVersion.installed(at: target, for: game),
          OfficialGameVersion.compare(local: old, latest: local) == .orderedAscending else { return }
      }
      guard let record = try await localRecord(game), record["status"] as? String == "ready",
        record["installPath"] as? String == "Z:" + path.replacingOccurrences(of: "/", with: "\\"),
        OfficialGameVersion.installed(at: target, for: game) != nil else { return }
      try Task.checkCancellation()
      try await finish(game, target: target, operation: .update, receivedSuccess: event?["status"] as? String == "success")
    } catch is CancellationError {
      messages[game] = "已保留更新进度，可继续更新。"
    } catch {
      messages[game] = error.localizedDescription
      resetConnection()
    }
  }

  func resume(_ game: MiHoYoGame) {
    guard canResume(game) else { return }
    guard let path = defaults.string(forKey: "games.\(game.rawValue).pendingInstall"),
      let target = GameClientDirectoryPolicy.recordedDirectory(path),
      let operation = Self.pendingOperation(for: game, defaults: defaults) else {
      messages[game] = "未完成任务的类型或目录无法识别，未重新下载或删除文件。请检查原安装目录。"
      return
    }
    do {
      try checkTarget(target, game: game)
      try checkDownloadWitness(game, target: target)
    } catch { messages[game] = error.localizedDescription; return }
    if defaults.bool(forKey: "games.\(game.rawValue).taskDetached") || isRetryable(game, path: path, operation: operation) {
      begin(game, operation: operation, approvedResume: true)
      return
    }
    let cold = commands?.engineWasStopped() ?? (socket == nil && engine?.isRunning != true
      && !OfficialEngineDiagnostics.portIsOccupied(enginePort))
    checking.insert(game)
    messages[game] = "正在确认后台任务状态…"
    Task {
      defer { checking.remove(game) }
      do {
        try await connect()
        let windows = "Z:" + path.replacingOccurrences(of: "/", with: "\\")
        for attempt in 0..<30 {
          let event = try await latestEvent(game)
          if Self.permitsResubmission(after: event?["status"] as? String) {
            markRetryable(game, target: target, operation: operation)
            checking.remove(game)
            begin(game, operation: operation, approvedResume: true)
            return
          }
          if event?["status"] as? String == "success" {
            try await finish(game, target: target, operation: operation, receivedSuccess: true)
            return
          }
          // Missing success events require a saved receipt or full recovery verification.
          if event == nil, let local = try await localRecord(game), local["installPath"] as? String == windows {
            let status = local["status"] as? String
            if operation != .repair && status == "ready" {
              try await finish(game, target: target, operation: operation)
              return
            }
            if cold, (operation == .install && status == "need_install")
              || (operation == .update && status == "need_update")
              || (operation == .repair && status == "ready") {
              // The launcher had to start this engine itself. Fence that session too
              // before reconstructing a disk-backed job, exactly as in an explicit detach.
              try await stopDownloadEngine()
              defaults.set(true, forKey: "games.\(game.rawValue).taskDetached")
              checking.remove(game)
              begin(game, operation: operation, approvedResume: true)
              return
            }
          }
          if attempt == 0 {
            // Fence old progress before asking the existing engine to pause. Do not send
            // another start on a nil callback or while its termination remains uncertain.
            try await clearEvent(game)
            _ = try await query("pauseDownload", ["gameBiz": biz(game), "package": game.officialPackage])
          }
          try await wait(.seconds(1))
        }
        throw Failure("尚未确认后台任务停止，未重复提交。可稍后重新连接，或选择「结束任务，保留文件」再继续。")
      } catch {
        resetConnection()
        messages[game] = error.localizedDescription
      }
    }
  }

  private func resetConnection() {
    socket?.cancel(with: .goingAway, reason: nil)
    socket = nil
  }

  static func permitsResubmission(after status: String?) -> Bool {
    status == "cancelled" || status == "failed"
  }

  /// HYP can reload its frontend during a transfer. Key events by *both* identifiers
  /// (several regional HI3 distributions share a gameBiz), and clear only this generation.
  private static let scopedListener = """
    if (!window.HYPClient) return null;
    if (!window.__mgbScopedEventsV3) {
      const events = Object.create(null);
      window.HYPClient.addEventListener('updateDownloadStatus', raw => {
        let d; try { d = typeof raw === 'string' ? JSON.parse(raw) : raw; } catch { return; }
        if (!d || typeof d.gameBiz !== 'string' || ('package' in d && typeof d.package !== 'string')) return;
        events[JSON.stringify([d.gameBiz, d.package ?? '', d.type === 'pre_download'])] = d;
      });
      window.__mgbScopedEventsV3 = events;
    }
    """

  private func eventKey(_ game: MiHoYoGame, preDownload: Bool) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: [biz(game), game.officialPackage, preDownload] as [Any]), as: UTF8.self)
  }

  private func clearEvent(_ game: MiHoYoGame, preDownload: Bool = false) async throws {
    if let commands { try await commands.clear(game); return }
    let cleared = try await evaluate("(()=>{\(Self.scopedListener) delete window.__mgbScopedEventsV3[JSON.stringify(\(try eventKey(game, preDownload: preDownload)))];return true})()")
    guard cleared as? Bool == true else { throw Failure("下载进度监听尚未就绪，未重复提交任务。请稍后重试。") }
  }

  private func latestEvent(_ game: MiHoYoGame, preDownload: Bool = false) async throws -> [String: Any]? {
    let event: [String: Any]?
    if let commands { event = try await commands.latest(game) } else {
      event = try await evaluate("(()=>{\(Self.scopedListener) return window.__mgbScopedEventsV3[JSON.stringify(\(try eventKey(game, preDownload: preDownload)))] ?? null})()") as? [String: Any]
    }
    guard let event, Self.matchesClient(event, game: game),
      (event["type"] as? String == "pre_download") == preDownload else { return nil }
    return event
  }

  // MARK: - Official pre-download. No pendingInstall, version change or finish().

  private func updatePreDownloadOffer(_ game: MiHoYoGame, root: URL, installed: String,
    versions: OfficialGameVersion.Release) {
    guard preDownloadOwner != game else { return }
    let key = "games.\(game.rawValue).preDownload"
    guard installed == versions.main, let next = versions.preDownload,
      !engineUpdates.contains(game) else {
      preDownloads[game] = nil
      if installed != versions.main || versions.preDownload == nil { defaults.removeObject(forKey: key) }
      return
    }
    var offer = GamePreDownload(path: root.path, current: installed, target: next)
    if preDownloads[game]?.keyFields == offer.keyFields { return }
    if let saved = defaults.dictionary(forKey: key) as? [String: String],
      offer.keyFields.allSatisfy({ saved[$0.key] == $0.value }),
      let state = saved["phase"].flatMap(GamePreDownload.Phase.init(rawValue:)) {
      offer.phase = state == .ready || state == .paused ? state : .interrupted
    }
    preDownloads[game] = offer
  }

  private func savePreDownload(_ game: MiHoYoGame, phase: GamePreDownload.Phase) {
    guard var offer = preDownloads[game] else { return }
    var item = offer.keyFields
    item["phase"] = phase.rawValue
    defaults.set(item, forKey: "games.\(game.rawValue).preDownload")
    offer.phase = phase
    if phase == .ready { offer.progress = nil; offer.notice = nil }
    preDownloads[game] = offer
  }

  func pausePreDownload(_ game: MiHoYoGame) {
    guard preDownloadOwner == game, preDownloads[game]?.phase == .downloading else { return }
    preDownloads[game]?.phase = .pausing
    pausePreDownloadRequested = true
  }

  func startPreDownload(_ game: MiHoYoGame) {
    guard game.region == region, !isOccupied, !blocksLaunch(for: game), !updates.contains(game),
      let offer = preDownloads[game], [.available, .paused, .interrupted].contains(offer.phase),
      let root = updateDirectory(game), root.path == offer.path else { return }
    refreshIDs[game] = nil
    versionChecks.remove(game)
    preDownloadOwner = game
    pausePreDownloadRequested = false
    preDownloads[game]?.phase = .preparing
    preDownloads[game]?.notice = nil
    messages[game] = nil
    Task {
      defer {
        preDownloadOwner = nil
        pausePreDownloadRequested = false
        if let cached = versionCache[game], cached.latest != offer.current { preDownloads[game] = nil }
      }
      do {
        try await runPreDownload(game, offer: offer, root: root)
      } catch {
        if preDownloads[game]?.phase == .preparing {
          preDownloads[game]?.phase = offer.phase
        } else if preDownloads[game] != nil {
          savePreDownload(game, phase: .interrupted)
        }
        preDownloads[game]?.progress = nil
        let message = error is OfficialGameVersion.Failure ? "暂时无法确认预下载版本，请稍后重试。" : error.localizedDescription
        if preDownloads[game] != nil { preDownloads[game]?.notice = message }
        else { messages[game] = message }
      }
    }
  }

  private func runPreDownload(_ game: MiHoYoGame, offer: GamePreDownload, root: URL) async throws {
    let identity = Self.directoryIdentity(root)
    func validate() throws {
      try Task.checkCancellation()
      try checkTarget(root, game: game)
      guard let identity, Self.directoryIdentity(root) == identity,
        updateDirectory(game)?.path == offer.path,
        OfficialGameVersion.installed(at: root, for: game) == offer.current,
        !blocksLaunch(for: game), !updates.contains(game) else {
        throw Failure("游戏目录或版本已变化，请重新检查更新。")
      }
    }
    try validate()
    let versions = try await release(game)
    guard versions.main == offer.current, versions.preDownload == offer.target else {
      invalidateVersion(game)
      preDownloads[game] = nil
      refreshHome(game)
      throw Failure("预下载版本已变更，正在重新检查更新。")
    }
    try validate()
    let warm = commands.map { !$0.engineWasStopped() } ?? OfficialEngineDiagnostics.portIsOccupied(enginePort)
    if region == .global && commands == nil && offer.phase == .available {
      defer { progress[game] = nil }
      try await prepareGlobalEngineForNewTask(game)
    }
    try await connect()
    // A newly started launcher can report "waiting" until the first explicit
    // check. Link only an unregistered, exact client after a user click.
    if let record = try await localRecord(game), record["status"] as? String == "waiting",
      record["installPath"] as? String == "" { _ = try await checkedUpdate(game) }
    try await requireLinkedDirectory(game, target: root)
    let state = try await checkedUpdate(game)
    if Self.updateStatus(state) == .available {
      engineUpdates.insert(game)
      updates.insert(game)
      preDownloads[game] = nil
      throw Failure("请先完成当前游戏更新。")
    }
    guard offer.matches(state, game: game), let info = state["preDownloadInfo"] as? [String: Any],
      info["version"] as? String == offer.target else {
      throw Failure("下载服务尚未确认这个预下载版本，请重新检查更新。")
    }
    if offer.confirmed(state, game: game) { savePreDownload(game, phase: .ready); return }
    guard GamePreDownload.flag(info["needPreDownload"]) == true else {
      throw Failure("官方暂未开放此客户端的预下载。")
    }
    let pair: [String: Any] = ["gameBiz": biz(game), "package": game.officialPackage]
    var control = pair
    control["isPreDownload"] = true
    guard let plan = try await query("checkGamePredownloadInfo", pair) as? [String: Any],
      Self.matchesClient(plan, game: game) else { throw UpdateQueryError.mismatch }
    if plan["result"] as? String == "need_self_update" { throw UpdateQueryError.engineUpgrade }
    guard plan["result"] as? String == "success", GamePreDownload.flag(plan["needPreDownload"]) == true,
      plan["version"] == nil || plan["version"] as? String == offer.target else {
      throw Failure("预下载计划暂不可用，当前游戏仍可启动。")
    }
    let required = try OfficialDownloadPolicy.requiredSpace(unzip: [plan["unzipSpace"]], staging: plan["extraStagingSize"])
    try checkFreeSpace(root, required: required)
    guard let fresh = try await localRecord(game), offer.matches(fresh, game: game),
      let pre = fresh["preDownloadInfo"] as? [String: Any], pre["version"] as? String == offer.target else {
      throw Failure("预下载计划或目录已变化，请重新检查更新。")
    }
    if offer.confirmed(fresh, game: game) { savePreDownload(game, phase: .ready); return }
    guard GamePreDownload.flag(pre["needPreDownload"]) == true else { throw Failure("当前预下载已关闭。") }
    let previous = try await latestEvent(game, preDownload: true)?["status"] as? String
    let reconnect = offer.phase == .interrupted && warm && previous != "failed" && previous != "cancelled"
    if !reconnect {
      try await clearEvent(game, preDownload: true)
      try validate()
      let resume = warm && offer.phase != .available && (offer.phase == .paused || previous == "cancelled")
      var args = control
      if !resume { args["isInterrupted"] = offer.phase != .available }
      savePreDownload(game, phase: .downloading)
      if let result = try await query(resume ? "resumeDownload" : "startDownload", args) as? [String: Any],
        let outcome = result["result"] as? String, outcome != "success" {
        if outcome == "need_self_update" { throw UpdateQueryError.engineUpgrade }
        throw Failure("官方服务未接受预下载，请稍后再试。")
      }
    }

    savePreDownload(game, phase: .downloading)
    preDownloads[game]?.progress = .init(title: "正在预下载 \(offer.target)", lastAdvance: .now)
    var tracker = OfficialProgressTracker()
    var silent = 0, failures = 0, pausePolls = 0
    while true {
      try await wait(.seconds(1))
      if pausePreDownloadRequested {
        pausePreDownloadRequested = false
        try await clearEvent(game, preDownload: true)
        _ = try await query("pauseDownload", control)
      }
      if preDownloads[game]?.phase == .pausing {
        pausePolls += 1
        if pausePolls >= 90 { throw Failure("尚未确认暂停，请重新连接预下载。") }
      }
      let event: [String: Any]?
      do {
        event = try await latestEvent(game, preDownload: true)
        failures = 0
      } catch {
        failures += 1
        guard failures < 3 else { throw Failure("预下载连接中断，请重新连接。") }
        resetConnection()
        try await connect()
        continue
      }
      guard let event else {
        silent += 1
        if silent.isMultiple(of: 15), let record = try await localRecord(game),
          offer.confirmed(record, game: game) {
          savePreDownload(game, phase: .ready)
          return
        }
        guard silent < 120 else { throw Failure("暂未收到预下载进度。可重新连接，游戏仍可启动。") }
        continue
      }
      silent = 0
      let snapshot = tracker.update(event, operation: .install)
      switch event["status"] as? String {
      case "success":
        for attempt in 0..<10 {
          if attempt > 0 { try await wait(.seconds(1)) }
          if let record = try await localRecord(game), offer.confirmed(record, game: game) {
            savePreDownload(game, phase: .ready)
            return
          }
        }
        throw Failure("正在等待官方确认缓存，请稍后重新连接。")
      case "cancelled":
        preDownloads[game]?.progress = snapshot.paused()
        savePreDownload(game, phase: .paused)
        return
      case "failed":
        throw Failure("预下载失败，缓存已保留，可继续预下载。")
      default:
        preDownloads[game]?.progress = snapshot
      }
    }
  }

  /// Ask for sizes only. No cache edits, new install or pre-download request.
  private func recheckUpdateSpace(_ game: MiHoYoGame, target: URL, windows: String,
    unzip: Any?, staging: Any?, resuming: Bool) async throws -> UInt64 {
    progress[game] = .init(title: "正在重新核对更新所需空间", detail: "正在读取官方安装信息")
    let identity = Self.directoryIdentity(target)
    let version = OfficialGameVersion.installed(at: target, for: game)
    let local = try await localRecord(game)
    guard let identity, let local, local["installPath"] as? String == windows else {
      throw Failure("更新目录发生变化，已保留游戏文件。请重新检查更新。")
    }
    let budget: UInt64
    // A local patch estimate must describe this exact version and directory.
    // Never substitute a cached download length or a different game's record.
    if !resuming, let version, local["version"] as? String == version,
      local["status"] as? String == "need_update",
      let localSize = OfficialDownloadPolicy.bytes(local["unzipSpace"]), localSize > 0,
      let stagingSize = OfficialDownloadPolicy.bytes(staging) {
      diagnostics.record("update_space_local")
      budget = try OfficialDownloadPolicy.requiredSpace(unzip: [localSize], staging: stagingSize)
    } else {
      diagnostics.record("update_space_full_plan")
      let plan = try await installPlan(game, windows: windows, forUpdate: true)
      guard let size = try OfficialDownloadPolicy.updateSpace(unzip: unzip, staging: staging,
        resuming: resuming, fullPlan: (plan.required, plan.resumeMinimum)) else {
        throw Failure("无法确认更新所需的磁盘空间，请稍后重试。")
      }
      try await requireLinkedDirectory(game, target: target, automaticallyAssociate: false)
      budget = size
    }
    try Task.checkCancellation()
    guard Self.directoryIdentity(target) == identity, OfficialGameVersion.installed(at: target, for: game) == version else {
      throw Failure("核对空间时游戏目录或版本发生变化，未提交更新。请重新检查更新。")
    }
    return budget
  }

  private func installPlan(_ game: MiHoYoGame, windows: String, forUpdate: Bool = false) async throws -> (required: UInt64, resumeMinimum: UInt64, voices: [String]) {
    let reply = try await query("getGameInstallInfo", ["gameBiz": biz(game), "package": game.officialPackage, "dir": windows])
    guard let info = reply as? [String: Any], OfficialDownloadPolicy.metadataMatches(info, client: game),
      !forUpdate || info["installPath"] == nil || info["installPath"] as? String == "" || info["installPath"] as? String == windows else {
      throw Failure("官方服务未返回此客户端的有效安装信息，请稍后再试。")
    }
    if info["result"] as? String == "need_self_update" { throw UpdateQueryError.engineUpgrade }
    guard info["result"] as? String == "success",
      let package = info["gamePackage"] as? [String: Any],
      info["voicePackages"] == nil || info["voicePackages"] is [[String: Any]] else {
      throw Failure("官方服务未返回此客户端的有效安装信息，请稍后再试。")
    }
    let voices = (info["voicePackages"] as? [[String: Any]] ?? []).filter { $0["lang"] as? String == "zh-cn" }
    return (try OfficialDownloadPolicy.requiredSpace(unzip: [package["unzipSpace"]] + voices.map { $0["unzipSpace"] },
      staging: info["extraStagingSize"]), try OfficialDownloadPolicy.requiredSpace(unzip: [], staging: info["extraStagingSize"]),
      voices.compactMap { $0["lang"] as? String })
  }

  func install(_ game: MiHoYoGame, operation: Operation = .install, direct: Bool = false) {
    if defaults.string(forKey: "games.\(game.rawValue).pendingInstall") != nil {
      guard Self.pendingOperation(for: game, defaults: defaults) == operation else {
        messages[game] = "当前已有其他类型或无法识别的未完成任务，未覆盖任务记录。"
        return
      }
      resume(game)
      return
    }
    begin(game, operation: operation, approvedResume: false, direct: direct)
  }

  /// Noninteractive first installation at an explicitly selected, dedicated client directory.
  func install(_ game: MiHoYoGame, at selectedTarget: URL) {
    begin(game, operation: .install, approvedResume: false, selectedTarget: selectedTarget)
  }

  private func begin(_ game: MiHoYoGame, operation: Operation, approvedResume: Bool,
    selectedTarget: URL? = nil, direct: Bool = false) {
    guard canResume(game) else { return }
    let pendingPath = defaults.string(forKey: "games.\(game.rawValue).pendingInstall")
    guard pendingPath == nil || (approvedResume && Self.pendingOperation(for: game, defaults: defaults) == operation) else { return }
    let resumingMaintenance = operation != .install && Self.pendingOperation(for: game, defaults: defaults) == operation
    let target: URL
    if operation != .install {
      guard let directory = resumingMaintenance ? GameClientDirectoryPolicy.recordedDirectory(pendingPath)
          : (operation == .update ? updateDirectory(game) : game.configuredDirectory(defaults: defaults)),
        FileManager.default.fileExists(atPath: directory.path) else {
        messages[game] = "游戏目录不可访问，请检查磁盘连接。"
        return
      }
      target = directory
    } else if let pendingPath {
      guard let recorded = GameClientDirectoryPolicy.recordedDirectory(pendingPath) else {
        messages[game] = "原下载路径无效，未转到其他目录。"
        return
      }
      target = recorded
      guard FileManager.default.fileExists(atPath: target.deletingLastPathComponent().path) else {
        messages[game] = "原安装磁盘不可访问，请连接磁盘后继续；不会改到本机重新下载。"
        return
      }
    } else if let selectedTarget {
      target = selectedTarget
    } else {
    let choice = NSAlert()
    choice.messageText = "安装\(game.clientTitle)"
    choice.informativeText = "推荐位置：\(game.defaultDirectory.path)\n只安装当前游戏，也可以选择外置硬盘。"
    if let advice = game.storageRecommendation { choice.informativeText += "\n\n" + advice }
    choice.addButton(withTitle: "使用推荐位置")
    choice.addButton(withTitle: "更改位置…")
    choice.addButton(withTitle: "取消")
    let response = choice.runModal()
    if response == .alertFirstButtonReturn {
      target = game.defaultDirectory
    } else if response == .alertSecondButtonReturn {
    let panel = NSOpenPanel()
    panel.title = "选择\(game.title)安装位置"
    panel.message = "只安装当前游戏，文件将存放在所选位置的独立子文件夹。"
    if let advice = game.storageRecommendation { panel.message += "\n" + advice }
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Games")
    guard let parent = InstallFolderPicker.runWithStorageNotice(panel) else { return }
    target = parent.appending(path: game.defaultDirectory.lastPathComponent)
    } else { return }
    }
    guard canResume(game) else { return }
    do { try checkTarget(target, game: game) } catch { messages[game] = error.localizedDescription; return }
    busy.insert(game)
    activeOperations[game] = operation
    let checkVersion = operation == .update && !approvedResume
    let initialTitle = checkVersion ? "正在检查更新" : "正在连接官方下载服务"
    progress[game] = OfficialTaskProgress(title: initialTitle)
    messages[game] = initialTitle + "…"
    downloadTasks[game] = Task {
      defer {
        downloadTasks.removeValue(forKey: game)
        busy.remove(game)
        paused.remove(game)
        controllableDownloads.remove(game)
        activeOperations.removeValue(forKey: game)
        progress.removeValue(forKey: game)
        toggleRequested = false
        changingDownloadState = false
      }
      do {
        if checkVersion {
          if try await resolveManualVersion(game, at: target, checkOnly: false) { return }
          progress[game] = OfficialTaskProgress(title: "正在连接官方下载服务")
        }
        if operation == .install && pendingPath == nil && target == game.defaultDirectory {
          try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        if !approvedResume && region == .global && commands == nil {
          try await prepareGlobalEngineForNewTask(game)
        }
        try await connect()
        let identity = biz(game)
        progress[game] = OfficialTaskProgress(title: "正在准备\(operation.label)")
        let windows = "Z:" + target.path.replacingOccurrences(of: "/", with: "\\")
        if approvedResume, game == .petitPlanet,
          let id = defaults.dictionary(forKey: "games.\(game.rawValue).retryableTask")?["receiptOnlyID"] as? String {
          guard isRetryable(game, path: target.path, operation: operation), id == Self.directoryIdentity(target) else {
            throw Failure("待复核的任务或目录已变化，请检查原安装目录。")
          }
          try await finish(game, target: target, operation: operation)
          return
        }
        let arguments: [String: Any]
        let action: String
        var knownLocal: [String: Any]?
        var knownUpdate: [String: Any]?
        var patchStaged = false
        var newInstallWitness: String?
        var createdEmptyTarget = false
        var submitted = false
        defer {
          if createdEmptyTarget && !submitted, let newInstallWitness, Self.directoryIdentity(target) == newInstallWitness {
            // rmdir only succeeds if the exact directory we created is still empty.
            _ = rmdir(target.path)
          }
        }
        if approvedResume, operation != .repair {
          knownLocal = try await localRecord(game)
          if knownLocal?["installPath"] as? String == windows, knownLocal?["status"] as? String == "ready" {
            let confirmation = operation == .update ? try await completionVersion(game, target: target) : nil
            knownUpdate = confirmation?.info
            if operation == .install || knownUpdate.map(Self.updateStatus) == .current {
              try await finish(game, target: target, operation: operation, confirmation: confirmation)
              return
            }
          }
        }
        if operation != .install {
          try await requireLinkedDirectory(game, target: target)
          var required = OfficialDownloadPolicy.reserve
          if operation == .update {
            if region == .global {
              progress[game] = .init(title: "正在核对国际服更新文件", detail: "正在计算补丁大小和磁盘空间", lastAdvance: .now)
            }
            let info: [String: Any]
            if let knownUpdate { info = knownUpdate } else { info = try await checkedUpdate(game) }
            knownUpdate = info
            guard Self.updateStatus(info) == .available else {
              if Self.updateStatus(info) == .current, !resumingMaintenance {
                try checkRequiredVersion(game, at: target)
                invalidateVersion(game)
                messages[game] = Self.currentVersionMessage
              } else {
                messages[game] = "官方服务尚未就绪，请检查游戏目录或稍后重试。"
              }
              return
            }
            let diskBackedResume = resumingMaintenance && knownLocal?["installPath"] as? String == windows
              && knownLocal?["status"] as? String == "need_update"
            let unzip = info["unzipSpace"], staging = info["extraStagingSize"]
            if let budget = try OfficialDownloadPolicy.updateSpace(unzip: unzip, staging: staging, resuming: diskBackedResume) {
              required = budget
            } else {
              required = try await recheckUpdateSpace(game, target: target, windows: windows,
                unzip: unzip, staging: staging, resuming: diskBackedResume)
            }
          }
          try checkFreeSpace(target, required: required)
          if game == .starRail, operation == .update, !approvedResume, !direct, let knownUpdate {
            patchStaged = try await stageNetworkPatchIfAvailable(at: target, info: knownUpdate, required: required)
          }
          action = operation == .repair ? "repairGame" : "startDownload"
          var values: [String: Any] = ["gameBiz": identity, "package": game.officialPackage]
          if resumingMaintenance && operation == .update { values["isInterrupted"] = true }
          arguments = values
        } else {
          var linked = knownLocal
          for attempt in 0..<10 {
            if attempt > 0 || linked == nil { linked = try await localRecord(game) }
            if linked?["installPath"] is String, let state = linked?["status"] as? String, !state.isEmpty { break }
            if attempt < 9 { try await wait(.seconds(1)) }
          }
          guard let recordedPath = linked?["installPath"] as? String, let status = linked?["status"] as? String else {
            throw Failure("后台尚未返回此客户端的准确记录，未开始下载。请稍后重试。")
          }
          let interrupted = approvedResume && recordedPath == windows && status == "need_install"
          guard interrupted || (recordedPath.isEmpty && status == "need_get_game") else {
            throw Failure("官方下载记录与此目录或任务阶段不一致，未覆盖文件。请先确认原任务。")
          }
          let plan = try await installPlan(game, windows: windows)
          try checkTarget(target, game: game)
          let manager = FileManager.default
          let exists = manager.fileExists(atPath: target.path)
          guard !interrupted || exists else {
            throw Failure("原下载目录不存在，未将失去断点的任务当成续传。请重新连接原磁盘或重新安装。")
          }
          // unzipSpace is a *total*, and processed/downloaded bytes are not verified,
          // reusable disk bytes. HYP 1.18 supplies no trustworthy remaining allocation
          // here: verify staging + reserve and let its interrupted mode check each chunk.
          try checkFreeSpace(exists ? target : target.deletingLastPathComponent(),
            required: interrupted ? plan.resumeMinimum : plan.required)
          if !interrupted {
            if exists {
              guard try manager.contentsOfDirectory(atPath: target.path).isEmpty else {
                throw Failure("目标游戏文件夹非空，未覆盖文件。请选择空目录或定位已有游戏。")
              }
            } else {
              try manager.createDirectory(at: target, withIntermediateDirectories: false)
              createdEmptyTarget = true
            }
            guard let fileID = Self.directoryIdentity(target) else {
              throw Failure("无法确认下载目录归属，未提交官方任务。请重新选择专用文件夹。")
            }
            newInstallWitness = fileID
          }
          action = "startDownload"
          arguments = interrupted ? ["gameBiz": identity, "package": game.officialPackage, "isInterrupted": true] : [
            "gameBiz": identity, "package": game.officialPackage, "path": windows,
            "voiceLangList": plan.voices, "packageType": "FULL", "createShortcut": false, "createShortcutInStartMenu": false,
          ]
        }
        // All operations fence stale frontend events, including fresh installs and retries.
        try await clearEvent(game)
        try Task.checkCancellation()
        try checkTarget(target, game: game)
        if approvedResume { try checkDownloadWitness(game, target: target) }
        if let newInstallWitness {
          guard Self.directoryIdentity(target) == newInstallWitness, try FileManager.default.contentsOfDirectory(atPath: target.path).isEmpty else {
            throw Failure("提交之前游戏目录已被替换或写入其他文件，未开始下载。请重新确认目录。")
          }
          defaults.set(["path": target.path, "id": newInstallWitness], forKey: "games.\(game.rawValue).downloadDirectoryIdentity")
        }
        else if !approvedResume { defaults.removeObject(forKey: "games.\(game.rawValue).downloadDirectoryIdentity") }
        messages[game] = "正在向官方服务提交任务…"
        if operation == .update {
          let key = "games.\(game.rawValue).updateVersion"
          if !resumingMaintenance || defaults.dictionary(forKey: key)?["path"] as? String != target.path {
            defaults.set(["path": target.path, "source": OfficialGameVersion.installed(at: target, for: game) ?? "",
              "target": knownTarget(game, at: target) ?? ""], forKey: key)
          }
        } else if operation == .install {
          defaults.removeObject(forKey: "games.\(game.rawValue).updateVersion")
        }
        defaults.set(target.path, forKey: "games.\(game.rawValue).pendingInstall")
        defaults.set(operation.rawValue, forKey: "games.\(game.rawValue).pendingOperation")
        defaults.removeObject(forKey: "games.\(game.rawValue).taskDetached")
        defaults.removeObject(forKey: "games.\(game.rawValue).retryableTask")
        submitted = true
        let result = try await query(action, arguments) as? [String: Any]
        if let result, let outcome = result["result"] as? String, outcome != "success" {
          if ["fail", "failed"].contains(outcome), OfficialDownloadPolicy.metadataMatches(result, client: game) {
            markRetryable(game, target: target, operation: operation)
          }
          throw Failure("官方服务未确认\(operation.label)任务，已保留文件。请检查原目录并重新连接。")
        }
        messages[game] = "官方下载任务已提交，等待进度…"
        progress[game] = OfficialTaskProgress(title: "等待官方服务返回\(operation.label)进度", lastAdvance: .now)
        controllableDownloads.insert(game)
        var connectionFailures = 0
        var silentPolls = 0
        var tracker = OfficialProgressTracker()
        var controlPolls = 0
        // One-second sampling, retaining the 24 h observation limit, 90 s control
        // acknowledgement and 6 min progress timeout of the old three-second loop.
        for _ in 0..<86_400 {
          try await wait(.seconds(1))
          if toggleRequested {
            toggleRequested = false
            let wasPaused = paused.contains(game)
            controlPolls = 0
            tracker = OfficialProgressTracker()
            progress[game] = .init(title: wasPaused ? "正在恢复\(operation.label)" : "正在暂停\(operation.label)",
              fraction: progress[game]?.fraction, detail: progress[game]?.detail, lastAdvance: .now)
            try await clearEvent(game)
            _ = try await query(wasPaused ? "resumeDownload" : "pauseDownload", ["gameBiz": identity, "package": game.officialPackage])
          }
          // The official frontend can reload after startup. Reinstall the listener
          // in the new document instead of treating navigation as download failure.
          let snapshot: [String: Any]?
          do {
            snapshot = try await latestEvent(game)
            connectionFailures = 0
          } catch {
            connectionFailures += 1
            guard connectionFailures < 3 else { throw Failure("进度连接中断，已保留游戏文件。请在当前区服继续\(operation.label)。") }
            progress[game] = OfficialTaskProgress(title: "正在重新连接\(operation.label)任务", fraction: progress[game]?.fraction)
            socket?.cancel(with: .goingAway, reason: nil)
            socket = nil
            try await connect()
            continue
          }
          if changingDownloadState {
            controlPolls += 1
            guard controlPolls < 90 else { throw Failure("后台未确认暂停或恢复，文件保留。请重新连接原任务。") }
          }
          guard let snapshot else {
            silentPolls += 1
            if operation == .update, !changingDownloadState, !paused.contains(game),
              silentPolls.isMultiple(of: 15),
              let context = defaults.dictionary(forKey: "games.\(game.rawValue).updateVersion"),
              context["path"] as? String == target.path, let old = context["source"] as? String,
              let installed = OfficialGameVersion.installed(at: target, for: game),
              OfficialGameVersion.compare(local: old, latest: installed) == .orderedAscending,
              let local = try await localRecord(game), local["status"] as? String == "ready",
              local["installPath"] as? String == windows {
              controllableDownloads.remove(game)
              try await finish(game, target: target, operation: operation)
              return
            }
            guard silentPolls < 360 else { throw Failure("后台未返回此客户端的进度，尚未确认完成。请重新连接原任务。") }
            continue
          }
          silentPolls = 0
          let status = snapshot["status"] as? String ?? ""
          if status == "cancelled" {
            paused.insert(game)
            changingDownloadState = false
          } else if ["progressing", "verifying", "success", "unzipping", "decompressing", "extracting"].contains(status), !changingDownloadState || paused.contains(game) {
            paused.remove(game)
            changingDownloadState = false
          }
          let next = tracker.update(snapshot, operation: operation, patchStaged: patchStaged)
          if !changingDownloadState, !paused.contains(game), let last = tracker.lastAdvance,
            ContinuousClock.now - last >= .seconds(360) {
            throw Failure("后台长时间未返回新进度。请继续原任务，已保留文件。")
          }
          if paused.contains(game), !changingDownloadState {
            progress[game] = next.fraction == nil ? (progress[game]?.paused() ?? next) : next.paused()
          } else if !changingDownloadState, next != progress[game] { progress[game] = next }
          if messages[game] != progress[game]?.title { messages[game] = progress[game]?.title }
          if status == "success" {
            controllableDownloads.remove(game)
            let key = "games.\(game.rawValue).updateVersion"
            if operation == .update, var context = defaults.dictionary(forKey: key),
              context["path"] as? String == target.path {
              context["confirmed"] = true
              defaults.set(context, forKey: key)
            }
            try await finish(game, target: target, operation: operation, receivedSuccess: true)
            return
          }
          if status == "failed" {
            markRetryable(game, target: target, operation: operation)
            let code = OfficialDownloadPolicy.bytes(snapshot["errorCode"]).map(String.init) ?? "未知"
            throw Failure("官方\(operation.label)失败（错误码：\(code)），已下载文件保留。可点击继续重试。")
          }
        }
        throw Failure("未收到下载完成状态，游戏文件已保留。")
      } catch {
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        messages[game] = "\(error.localizedDescription)"
      }
    }
  }

  private func waitForPatchResume() async throws {
    while paused.contains(.starRail) { try await Task.sleep(for: .milliseconds(150)) }
    try Task.checkCancellation()
  }

  private func stageNetworkPatchIfAvailable(at target: URL, info: [String: Any], required: UInt64) async throws -> Bool {
    let game = MiHoYoGame.starRail
    let cache = engineStorageRoot.appending(path: "PatchCache/hkrpg_cn", directoryHint: .isDirectory)
    var st = stat()
    guard commands == nil, region == .china,
      let volume = try? InstallVolumeProbe.inspect(target, isDefaultPreview: false), volume.isNetwork,
      lstat(target.appending(path: "ldiff").path, &st) != 0, errno == ENOENT,
      let identity = Self.directoryIdentity(target), let current = OfficialGameVersion.installed(at: target, for: game),
      let next = try? await latestVersion(game),
      let selection = StarRailNetworkPatch.Selection(info: info, source: current, target: next, directory: target),
      volume.freeDiskBytes >= required, volume.freeDiskBytes - required >= selection.total,
      let local = try? InstallVolumeProbe.inspect(engineStorageRoot, isDefaultPreview: false), !local.isNetwork,
      local.isWritable, local.freeDiskBytes >= selection.total + OfficialDownloadPolicy.reserve else { return false }
    let prefix = enginePrefix
    progress[game] = .init(title: "正在核对网络盘更新方案", lastAdvance: .now)
    let lookup = Task.detached(priority: .utility) { try StarRailNetworkPatch.resolve(prefix: prefix, selection: selection) }
    guard let plan = try await withTaskCancellationHandler(operation: { try await lookup.value },
      onCancel: { lookup.cancel() }) else { return false }

    func validate() throws {
      try Task.checkCancellation()
      try checkTarget(target, game: game)
      guard updateDirectory(game)?.path == target.path, Self.directoryIdentity(target) == identity,
        OfficialGameVersion.installed(at: target, for: game) == current,
        knownTarget(game, at: target).map({ $0 == next }) ?? true else { throw StarRailNetworkPatch.Failure.directory }
    }
    try validate()
    stagingPatch = true
    controllableDownloads.insert(game)
    defer {
      stagingPatch = false
      patchDownload = nil
      controllableDownloads.remove(game)
    }
    func reporter(_ meter: StarRailNetworkPatch.Meter, copying: Bool) -> StarRailNetworkPatch.Report {
      return { @MainActor [weak self] name, bytes in
        guard let self else { throw CancellationError() }
        try await self.waitForPatchResume()
        if let next = meter.sample(name: name, bytes: bytes, total: plan.total, copying: copying) {
          self.progress[game] = next
        }
      }
    }
    while true {
      try await waitForPatchResume()
      let meter = StarRailNetworkPatch.Meter()
      let report = reporter(meter, copying: false)
      progress[game] = .init(title: "正在检查本机补丁缓存", lastAdvance: .now)
      let reused: @Sendable (UInt64) async throws -> Void = { @MainActor [weak self] bytes in
        guard let self else { throw CancellationError() }
        try await self.waitForPatchResume()
        self.progress[game] = meter.reuse(bytes, total: plan.total)
      }
      let task = Task.detached(priority: .userInitiated) {
        try await plan.download(to: cache, reuse: reused, report: report)
      }
      patchDownload = task
      do {
        try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
        break
      } catch {
        try Task.checkCancellation()
        if !task.isCancelled { throw error }
      }
    }
    patchDownload = nil
    try await waitForPatchResume()
    controllableDownloads.remove(game)
    try validate()
    try await requireLinkedDirectory(game, target: target, automaticallyAssociate: false)
    guard try await latestVersion(game) == next else { throw StarRailNetworkPatch.Failure.directory }
    try validate()
    try checkFreeSpace(target, required: required + selection.total)
    controllableDownloads.insert(game)
    progress[game] = .init(title: "正在将补丁传到网络盘", lastAdvance: .now)
    let report = reporter(.init(), copying: true)
    let copy = Task.detached(priority: .userInitiated) {
      try await plan.publish(from: cache, to: target, identity: identity, report: report)
    }
    try await withTaskCancellationHandler(operation: { try await copy.value }, onCancel: { copy.cancel() })
    try await waitForPatchResume()
    controllableDownloads.remove(game)
    try validate()
    progress[game] = .init(title: "正在确认网络盘补丁", lastAdvance: .now)
    let fresh = try await checkedUpdate(game)
    guard StarRailNetworkPatch.Selection(info: fresh, source: current, target: next, directory: target) == selection
    else { throw StarRailNetworkPatch.Failure.directory }
    try validate()
    try checkFreeSpace(target, required: required)
    await Task.detached(priority: .utility) { plan.clearLocalCache(cache) }.value
    try validate()
    diagnostics.record("starrail_network_patch_published")
    return true
  }

  // Never switch engines when polling, resuming or reconciling a previous job.
  // An older HoYoPlay can outlive a launcher update and still own the same port.
  private func prepareGlobalEngineForNewTask(_ game: MiHoYoGame) async throws {
    let prefix = enginePrefix
    let occupied = OfficialEngineDiagnostics.portIsOccupied(enginePort)
    if occupied {
      guard await OfficialEngineOwnership.legacyGlobalIsRunning(port: enginePort, prefix: prefix.path) else { return }
      try await connect()
    }
    progress[game] = .init(title: "正在准备国际服下载组件", detail: "HoYoPlay \(region.engineVersion)", lastAdvance: .now)
    _ = try await prepareEngine(prefix: prefix)
    try Task.checkCancellation()
    if occupied {
      guard busy == [game] || preDownloadOwner == game, taskGames.isSubset(of: [game]),
        Self.outstandingGames(defaults: defaults).isEmpty,
        await OfficialEngineOwnership.legacyGlobalIsRunning(port: enginePort, prefix: prefix.path),
        try await evaluate("""
          (()=>{\(Self.scopedListener) return Object.values(window.__mgbScopedEventsV3).every(
            e=>['success','failed'].includes(e.status))})()
          """) as? Bool == true else {
        throw Failure("国际服下载服务还有任务或连接已变化。请先处理原任务，再重试。")
      }
      try await stopDownloadEngine()
    }
    progress[game] = .init(title: "正在连接国际服下载服务")
  }

  private func connect() async throws {
    if commands != nil { return }
    if socket != nil { return }
    guard !connecting else { throw Failure("官方下载服务正在启动，请稍后重试。") }
    connecting = true
    defer { connecting = false }
    let prefix = enginePrefix
    if OfficialEngineDiagnostics.portIsOccupied(enginePort) {
      if (try? await attachEngine()) == true { diagnostics.record("engine_reconnected"); return }
      diagnostics.record("debug_port_conflict", code: Int32(enginePort))
      throw Failure("本机端口 \(enginePort) 已被占用，无法连接下载服务。请关闭独立运行的米哈游启动器后重试；可在菜单查看后台诊断。")
    }
    let executable: URL
    do { executable = try await prepareEngine(prefix: prefix) }
    catch { diagnostics.record("engine_prepare_failed"); throw error }
    guard let window = windowSupport else { throw Failure("后台下载组件缺失，请重新下载完整应用包。") }
    let process = Process()
    process.executableURL = try WineOwner.installer(region).checkedRoot().appending(path: "wine/bin/wine")
    process.arguments = [executable.path, "--remote-debugging-port=\(enginePort)", "--remote-debugging-address=127.0.0.1"]
    process.environment = ["PATH": "/usr/bin:/bin", "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
      "TMPDIR": NSTemporaryDirectory(), "LANG": "zh_CN.UTF-8", "WINEPREFIX": prefix.path, "WINEDEBUG": "-all",
      "MGB_BACKGROUND_ENGINE": "1", "DYLD_INSERT_LIBRARIES": window.adapter.path]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    diagnostics.record("engine_started", code: process.processIdentifier)
    process.terminationHandler = { [weak self] process in
      let status = process.terminationStatus
      Task { @MainActor [weak self] in self?.diagnostics.record("engine_exited", code: status) }
    }
    engine = process
    for _ in 0..<30 {
      do {
        if try await attachEngine() { diagnostics.record("engine_connected"); return }
      } catch { socket?.cancel(with: .goingAway, reason: nil); socket = nil }
      try await Task.sleep(for: .seconds(1))
    }
    diagnostics.record("engine_connect_timeout")
    throw Failure("官方下载服务启动超时，未开始下载。请在菜单查看后台诊断后重试。")
  }

  private func attachEngine(hideWindow: Bool = true) async throws -> Bool {
    do {
        guard await OfficialEngineOwnership.ownsListener(port: enginePort,
          prefix: enginePrefix.path) else { return false }
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(enginePort)/json/list")!)
        request.timeoutInterval = 2
        let (data, _) = try await URLSession.shared.data(for: request)
        let pages = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] ?? []
        if let page = pages.first(where: { ($0["url"] as? String ?? "").hasPrefix("https://" + region.frontendHost + "/hypfe/") }),
          let address = page["webSocketDebuggerUrl"] as? String, let url = URL(string: address),
          url.scheme == "ws", url.host == "127.0.0.1", url.port == Int(enginePort),
          url.user == nil, url.password == nil {
          let connection = URLSession.shared.webSocketTask(with: url)
          connection.resume()
          socket = connection
          if hideWindow {
            _ = try await evaluate("(()=>{\(Self.scopedListener) return true})()")
            _ = try await evaluate("(()=>{CefViewQuery({request:JSON.stringify({action:'hideWindow',data:{}}),onSuccess:()=>{},onFailure:()=>{}});return true})()")
          }
          return true
        }
      return false
    } catch {
      socket?.cancel(with: .goingAway, reason: nil); socket = nil
      throw error
    }
  }

  private func prepareEngine(prefix: URL) async throws -> URL {
    let engineRuntime = try await IsolatedWine.shared.prepare(.installer(region))
    let destination = prefix.appending(path: region.engineInstallPath)
    let version = region.engineVersion
    let executable = prefix.appending(path: region.engineExecutablePath)
    if FileManager.default.isReadableFile(atPath: executable.path) { return executable }
    let bundledExtractor = Bundle.main.resourceURL?.appending(path: "RuntimeAssets/7zz")
    let extractor: URL
    if let bundledExtractor, FileManager.default.isExecutableFile(atPath: bundledExtractor.path) {
      extractor = bundledExtractor
    } else {
      extractor = try await RuntimeAssetDownload.shared.obtain(RuntimeDownloadCatalog.extractor)
    }
    try FileManager.default.createDirectory(at: prefix, withIntermediateDirectories: true)
    let url = region.engineDownloadURL
    let temporary: URL
    let cached = region == .global && engineArchiveOverride == nil
    if let engineArchiveOverride {
      temporary = engineArchiveOverride
    } else if cached {
      temporary = try await RuntimeAssetDownload.shared.obtain(DownloadableRuntimeAsset(
        name: "HoYoPlay-\(version)-global.exe", url: url, size: UInt64(region.engineByteSize),
        sha256: region.engineSHA256))
    } else {
      let (download, response) = try await URLSession.shared.download(from: url)
      guard (response as? HTTPURLResponse)?.statusCode == 200 else {
        try? FileManager.default.removeItem(at: download)
        throw Failure("官方下载组件暂时无法获取，请稍后重试。")
      }
      temporary = download
    }
    defer { if engineArchiveOverride == nil && !cached { try? FileManager.default.removeItem(at: temporary) } }
    let wine = engineRuntime.appending(path: "wine/bin/wine")
    try await Task.detached { [region] in
      let data = try Data(contentsOf: temporary, options: .mappedIfSafe)
      guard data.count == region.engineByteSize,
        SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == region.engineSHA256 else {
        throw Failure("官方下载组件校验不匹配，已停止安装。请更新星桥后重试。")
      }
      func run(_ program: URL, _ arguments: [String], warningAllowed: Bool = false) throws {
        let process = Process()
        process.executableURL = program
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin", "HOME": FileManager.default.homeDirectoryForCurrentUser.path, "WINEPREFIX": prefix.path, "WINEDEBUG": "-all", "WINEDLLOVERRIDES": "mscoree,mshtml="]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 || (warningAllowed && process.terminationStatus == 1) else { throw Failure("下载组件准备失败（\(process.terminationStatus)），请重试。") }
      }
      let manager = FileManager.default
      let old = prefix.appending(path: GameClientRegion.legacyEngineExecutablePath)
      if !manager.isReadableFile(atPath: old.path) { try run(wine, ["wineboot", "-u"]) }
      if region == .global {
        // Publish only the verified version directory. Preserve the previous
        // version, shared launcher config and installation records in place.
        try manager.createDirectory(at: destination, withIntermediateDirectories: true)
        let staging = destination.appending(path: ".prepare-\(UUID().uuidString)")
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: staging) }
        try run(extractor, ["x", temporary.path, "-o" + staging.path, "-y"], warningAllowed: true)
        let folder = staging.appending(path: version)
        guard manager.isReadableFile(atPath: folder.appending(path: "HYP.exe").path) else {
          throw Failure("国际服下载组件解压不完整，原组件已保留。")
        }
        try manager.moveItem(at: folder, to: destination.appending(path: version))
      } else {
        try run(extractor, ["x", temporary.path, "-o" + destination.path, "-y"], warningAllowed: true)
      }
    }.value
    guard FileManager.default.isReadableFile(atPath: executable.path) else { throw Failure("下载组件解压不完整，请重试。") }
    return executable
  }

  private func query(_ action: String, _ arguments: [String: Any]) async throws -> Any? {
    if let commands { return try await commands.query(action, arguments) }
    let json = String(data: try JSONSerialization.data(withJSONObject: ["action": action, "data": arguments]), encoding: .utf8)!
    let literal = String(data: try JSONSerialization.data(withJSONObject: [json]), encoding: .utf8)!
    // Global HoYoPlay may rebuild several manifests before returning a patch
    // estimate. On a network volume one successful size check took 88 seconds.
    let timeout = action == "checkGameUpdate" ? (region == .global ? 150 : 25) : 180
    return try await evaluate("Promise.race([new Promise((resolve,reject)=>window.CefViewQuery({request:\(literal)[0],onSuccess:r=>resolve(r?JSON.parse(r):null),onFailure:c=>reject(Error(String(c)))})),new Promise((_,reject)=>setTimeout(()=>reject(Error('official-query-timeout')),\(timeout * 1000)))])", timeoutSeconds: timeout + 10)
  }

  private func evaluate(_ expression: String, timeoutSeconds: Int = 20) async throws -> Any? {
    guard let socket else { throw Failure("官方下载连接已断开。") }
    return try await queryGate.run {
      guard self.socket === socket else { throw Failure("官方下载连接已切换，未发送旧请求，请重新检查任务状态。") }
      return try await evaluateSerial(expression, socket: socket, timeoutSeconds: timeoutSeconds)
    }
  }

  private func evaluateSerial(_ expression: String, socket: URLSessionWebSocketTask, timeoutSeconds: Int) async throws -> Any? {
    let timeout = Task { @MainActor in
      do { try await Task.sleep(for: .seconds(timeoutSeconds)); socket.cancel(with: .goingAway, reason: nil) }
      catch {}
    }
    defer { timeout.cancel() }
    requestID += 1
    let id = requestID
    let data = try JSONSerialization.data(withJSONObject: ["id": id, "method": "Runtime.evaluate", "params": ["expression": expression, "awaitPromise": true, "returnByValue": true]])
    try await socket.send(.string(String(decoding: data, as: UTF8.self)))
    while true {
      let message = try await socket.receive()
      let bytes: Data
      switch message { case .data(let data): bytes = data; case .string(let text): bytes = Data(text.utf8); @unknown default: continue }
      guard let response = try JSONSerialization.jsonObject(with: bytes) as? [String: Any], response["id"] as? Int == id else { continue }
      guard response["error"] == nil, let result = response["result"] as? [String: Any], result["exceptionDetails"] == nil else { throw Failure("官方接口调用失败，请重新打开应用后重试。") }
      return (result["result"] as? [String: Any])?["value"]
    }
  }

  private struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
  }
}

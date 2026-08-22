import AppKit
import Foundation

enum GameInstallationState: Equatable {
  case checking
  case installed(version: String?)
  case notInstalled
  case resumable
  case installing(GameInstallationProgress)
  case cancelling
  case unavailable(String)
  case failed(String)
}

enum GameUpdateState: Equatable {
  case idle
  case checking
  case current(version: String)
  case available(installed: String, target: String)
  case failed(String)
}

enum GameBackupState: Equatable {
  case none
  case creating
  case available(GameBackupSnapshot)
  case restoring
  case failed(String)
}

struct GameInstallationProgress: Equatable, Sendable {
  let fraction: Double
  let downloadedBytes: UInt64
  let totalBytes: UInt64
  let bytesPerSecond: UInt64
  let etaSeconds: Int?
}

enum GameInstallerOutputParser {
  static func progress(from line: String) -> GameInstallationProgress? {
    guard line.hasPrefix("PROGRESS ") else { return nil }
    let fields = keyValues(in: line)
    guard let percent = fields["percent"].flatMap(Double.init),
      let downloadedBytes = fields["downloaded"].flatMap(UInt64.init),
      let totalBytes = fields["total"].flatMap(UInt64.init),
      totalBytes > 0,
      downloadedBytes <= totalBytes,
      let bytesPerSecond = fields["bytes_per_second"].flatMap(UInt64.init),
      let rawETA = fields["eta_seconds"].flatMap(Int.init)
    else {
      return nil
    }
    return GameInstallationProgress(
      fraction: min(max(percent / 100, 0), 1),
      downloadedBytes: downloadedBytes,
      totalBytes: totalBytes,
      bytesPerSecond: bytesPerSecond,
      etaSeconds: rawETA >= 0 ? rawETA : nil
    )
  }

  static func completedVersion(from line: String) -> String? {
    guard line.hasPrefix("COMPLETE ") else { return nil }
    return keyValues(in: line)["version"]
  }

  static func availableVersion(from line: String) -> String? {
    guard line.hasPrefix("AVAILABLE ") else { return nil }
    return keyValues(in: line)["version"]
  }

  private static func keyValues(in line: String) -> [String: String] {
    var result: [String: String] = [:]
    for component in line.split(separator: " ").dropFirst() {
      guard let separator = component.firstIndex(of: "=") else { continue }
      let key = String(component[..<separator])
      let value = String(component[component.index(after: separator)...])
      guard !key.isEmpty, !value.isEmpty, result[key] == nil else { continue }
      result[key] = value
    }
    return result
  }
}

@MainActor
final class GameInstallationService: ObservableObject {
  @Published private(set) var state: GameInstallationState = .checking
  @Published private(set) var updateState: GameUpdateState = .idle
  @Published private(set) var backupState: GameBackupState = .none
  @Published private(set) var targetURL: URL
  @Published private(set) var latestLogURL: URL?

  private var installationTask: Task<Void, Never>?
  private var updateCheckTask: Task<Void, Never>?
  private var backupOperationTask: Task<Void, Never>?
  private var backupWorker: Task<GameBackupSnapshot, Error>?
  private var process: Process?
  private var checkedInstallationIdentity: String?

  init() {
    targetURL = GameInstallLocationPreference.load() ?? Self.defaultTargetURL
    refresh()
  }

  func refresh(selectedLocation: InstallVolumeSelection? = nil) {
    guard installationTask == nil else { return }
    targetURL = Self.targetURL(for: selectedLocation)
    let executable = targetURL.appending(path: "YuanShen.exe")
    let marker = targetURL.appending(path: ".mgb-managed-cn-download")

    if FileManager.default.fileExists(atPath: executable.path) {
      GameInstallLocationPreference.save(targetURL)
      let version = Self.installedVersion(at: marker) ?? Self.configuredVersion(at: targetURL)
      state = .installed(version: version)
      if backupOperationTask == nil, backupWorker == nil {
        backupState =
          GameAPFSBackupManager.loadBackup(for: targetURL)
          .map(GameBackupState.available) ?? .none
      }
      if let version {
        checkForUpdates(installedVersion: version)
      }
      return
    }
    updateCheckTask?.cancel()
    updateCheckTask = nil
    checkedInstallationIdentity = nil
    updateState = .idle
    backupState = .none
    if Self.markerState(at: marker) == "downloading" {
      state = .resumable
      return
    }
    do {
      _ = try Self.resolveToolchain()
      state = .notInstalled
    } catch {
      state = .unavailable("此构建尚未包含可独立分发的下载组件")
    }
  }

  func startOrResume(selectedLocation: InstallVolumeSelection?) {
    guard installationTask == nil, backupOperationTask == nil else { return }
    updateCheckTask?.cancel()
    updateCheckTask = nil
    checkedInstallationIdentity = nil
    targetURL = Self.targetURL(for: selectedLocation)
    let previouslyInstalledVersion =
      Self.installedVersion(
        at: targetURL.appending(path: ".mgb-managed-cn-download")
      ) ?? Self.configuredVersion(at: targetURL)
    let hadInstalledGame = FileManager.default.fileExists(
      atPath: targetURL.appending(path: "YuanShen.exe").path)
    let markerState = Self.markerState(
      at: targetURL.appending(path: ".mgb-managed-cn-download"))
    if !hadInstalledGame, markerState != "downloading" {
      do {
        let container = selectedLocation?.url ?? targetURL.deletingLastPathComponent()
        switch try Self.liveInitialInstallReadiness(at: container) {
        case .ready:
          break
        case .insufficient(let missingBytes):
          state = .failed(
            "安装空间不足，还需要 \(StatusFormatting.bytes(missingBytes))；请选择其他位置")
          return
        case .unknown:
          state = .failed("无法确认安装位置的剩余空间")
          return
        }
      } catch {
        state = .failed("无法重新检查安装位置的剩余空间")
        return
      }
    }
    GameInstallLocationPreference.save(targetURL)
    state = .installing(
      GameInstallationProgress(
        fraction: 0,
        downloadedBytes: 0,
        totalBytes: DownloadSpacePlan.genshinOfficialCNInitialInstall.resourceCacheBytes,
        bytesPerSecond: 0,
        etaSeconds: nil
      ))

    installationTask = Task { [weak self] in
      guard let self else { return }
      do {
        if hadInstalledGame {
          backupState = .creating
          let gameURL = targetURL
          let worker = Task.detached(priority: .utility) {
            try GameAPFSBackupManager.createBackup(for: gameURL)
          }
          backupWorker = worker
          do {
            backupState = .available(try await worker.value)
            backupWorker = nil
          } catch is CancellationError {
            backupWorker = nil
            backupState =
              GameAPFSBackupManager.loadBackup(for: gameURL)
              .map(GameBackupState.available) ?? .none
            throw CancellationError()
          } catch {
            backupWorker = nil
            backupState = .failed("无法创建更新前安全备份")
            throw GameInstallationServiceError.backupFailed
          }
        }

        let toolchain = try Self.resolveToolchain()
        let logURL = try Self.makeLogURL()
        latestLogURL = logURL
        let logHandle = try FileHandle(forWritingTo: logURL)
        defer { try? logHandle.close() }

        let pipe = Pipe()
        let child = Process()
        child.executableURL = toolchain.python
        child.arguments = [
          toolchain.script.path,
          "--target", targetURL.path,
          "--workers", "4",
        ]
        child.environment = Self.toolchainEnvironment(toolchain)
        child.standardOutput = pipe
        child.standardError = pipe
        try child.run()
        process = child

        var completedVersion: String?
        for try await line in pipe.fileHandleForReading.bytes.lines {
          try Task.checkCancellation()
          if let bytes = "\(line)\n".data(using: .utf8) {
            try logHandle.write(contentsOf: bytes)
          }
          if let progress = GameInstallerOutputParser.progress(from: line) {
            state = .installing(progress)
          }
          if let version = GameInstallerOutputParser.completedVersion(from: line) {
            completedVersion = version
          }
        }
        child.waitUntilExit()
        process = nil
        try Task.checkCancellation()

        guard child.terminationStatus == 0,
          FileManager.default.fileExists(
            atPath: targetURL.appending(path: "YuanShen.exe").path)
        else {
          throw GameInstallationServiceError.installerFailed
        }
        state = .installed(version: completedVersion)
        if let completedVersion {
          updateState = .current(version: completedVersion)
          checkedInstallationIdentity = Self.installationIdentity(
            targetURL: targetURL,
            version: completedVersion
          )
        }
      } catch is CancellationError {
        process?.interrupt()
        process = nil
        state = hadInstalledGame ? .installed(version: previouslyInstalledVersion) : .resumable
      } catch {
        process?.interrupt()
        process = nil
        if hadInstalledGame {
          state = .installed(version: previouslyInstalledVersion)
          if case .failed = backupState {
            updateState = .failed("安全备份创建失败，更新尚未开始")
          } else {
            updateState = .failed("更新或校验没有完成，现有版本仍可启动")
          }
        } else {
          state = .failed("安装没有完成，可以稍后继续")
        }
      }
      installationTask = nil
    }
  }

  func checkForUpdates(force: Bool = true) {
    guard case .installed(let version) = state, let version else { return }
    if force {
      checkedInstallationIdentity = nil
    }
    checkForUpdates(installedVersion: version)
  }

  func cancel() {
    guard installationTask != nil || backupOperationTask != nil || backupWorker != nil else {
      return
    }
    if installationTask != nil {
      state = .cancelling
    }
    process?.interrupt()
    backupWorker?.cancel()
    backupOperationTask?.cancel()
    installationTask?.cancel()
  }

  func createSafetyBackup() {
    guard installationTask == nil, backupOperationTask == nil,
      case .installed = state
    else { return }
    let gameURL = targetURL
    backupState = .creating
    backupOperationTask = Task { [weak self] in
      guard let self else { return }
      let worker = Task.detached(priority: .utility) {
        try GameAPFSBackupManager.createBackup(for: gameURL)
      }
      backupWorker = worker
      do {
        backupState = .available(try await worker.value)
      } catch is CancellationError {
        backupState =
          GameAPFSBackupManager.loadBackup(for: gameURL)
          .map(GameBackupState.available) ?? .none
      } catch {
        backupState = .failed("无法创建 APFS 安全备份")
      }
      backupWorker = nil
      backupOperationTask = nil
    }
  }

  func rollbackToBackup() {
    guard installationTask == nil, backupOperationTask == nil,
      case .installed = state,
      case .available = backupState
    else { return }
    let gameURL = targetURL
    backupState = .restoring
    backupOperationTask = Task { [weak self] in
      guard let self else { return }
      let worker = Task.detached(priority: .userInitiated) {
        try GameAPFSBackupManager.rollback(gameURL: gameURL)
      }
      backupWorker = worker
      do {
        let snapshot = try await worker.value
        let version =
          Self.installedVersion(at: gameURL.appending(path: ".mgb-managed-cn-download"))
          ?? Self.configuredVersion(at: gameURL)
        state = .installed(version: version)
        updateState = .idle
        checkedInstallationIdentity = nil
        backupState = .available(snapshot)
      } catch is CancellationError {
        refresh()
      } catch {
        backupState = .failed("回滚没有完成，当前游戏目录未切换")
      }
      backupWorker = nil
      backupOperationTask = nil
    }
  }

  func revealGameFolder() {
    NSWorkspace.shared.activateFileViewerSelecting([targetURL])
  }

  func openLatestLog() {
    guard let latestLogURL else { return }
    NSWorkspace.shared.open(latestLogURL)
  }

  private static let defaultTargetURL = FileManager.default.homeDirectoryForCurrentUser
    .appending(path: "Games/MacGameBridge/Genshin Impact", directoryHint: .isDirectory)

  private static func targetURL(for selection: InstallVolumeSelection?) -> URL {
    guard let selection else {
      return GameInstallLocationPreference.load() ?? defaultTargetURL
    }
    guard !selection.isDefaultPreview else { return defaultTargetURL }
    return selection.url.appending(path: "Genshin Impact", directoryHint: .isDirectory)
  }

  private static func markerState(at url: URL) -> String? {
    guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
    return text.split(separator: "\n").first(where: { $0.hasPrefix("state=") })
      .map { String($0.dropFirst("state=".count)) }
  }

  private static func installedVersion(at url: URL) -> String? {
    guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
    return text.split(separator: "\n").first(where: { $0.hasPrefix("version=") })
      .map { String($0.dropFirst("version=".count)) }
  }

  private static func configuredVersion(at targetURL: URL) -> String? {
    let config = targetURL.appending(path: "config.ini")
    guard let text = try? String(contentsOf: config, encoding: .utf8) else { return nil }
    return text.split(separator: "\n")
      .first(where: { $0.hasPrefix("game_version=") })
      .map { String($0.dropFirst("game_version=".count)) }
  }

  private func checkForUpdates(installedVersion: String) {
    let identity = Self.installationIdentity(targetURL: targetURL, version: installedVersion)
    guard updateCheckTask == nil, checkedInstallationIdentity != identity else { return }
    checkedInstallationIdentity = identity
    updateState = .checking
    let checkedTarget = targetURL
    updateCheckTask = Task { [weak self] in
      guard let self else { return }
      defer { updateCheckTask = nil }
      do {
        let toolchain = try Self.resolveToolchain()
        let availableVersion = try await Task.detached(priority: .utility) {
          try Self.fetchAvailableVersion(toolchain: toolchain, targetURL: checkedTarget)
        }.value
        try Task.checkCancellation()
        guard targetURL == checkedTarget else { return }
        if availableVersion == installedVersion {
          updateState = .current(version: installedVersion)
        } else {
          updateState = .available(installed: installedVersion, target: availableVersion)
        }
      } catch is CancellationError {
        if targetURL == checkedTarget {
          updateState = .idle
        }
      } catch {
        if targetURL == checkedTarget {
          updateState = .failed("暂时无法检查新版本，现有游戏不受影响")
        }
      }
    }
  }

  private nonisolated static func fetchAvailableVersion(
    toolchain: GameInstallerToolchain,
    targetURL: URL
  ) throws -> String {
    try Task.checkCancellation()
    let output = Pipe()
    let child = Process()
    child.executableURL = toolchain.python
    child.arguments = [
      toolchain.script.path,
      "--target", targetURL.path,
      "--check-version-only",
    ]
    child.environment = toolchainEnvironment(toolchain)
    child.standardOutput = output
    child.standardError = FileHandle.nullDevice
    try child.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    child.waitUntilExit()
    try Task.checkCancellation()
    guard child.terminationStatus == 0,
      let text = String(data: data, encoding: .utf8),
      let version = text.split(separator: "\n")
        .compactMap({ GameInstallerOutputParser.availableVersion(from: String($0)) })
        .last
    else {
      throw GameInstallationServiceError.updateCheckFailed
    }
    return version
  }

  private nonisolated static func toolchainEnvironment(
    _ toolchain: GameInstallerToolchain
  ) -> [String: String] {
    var environment = ProcessInfo.processInfo.environment
    environment["MGB_YAAGL_ROOT"] = toolchain.upstream.path
    environment["PYTHONUNBUFFERED"] = "1"
    environment["PYTHONDONTWRITEBYTECODE"] = "1"
    if let pythonPackages = toolchain.pythonPackages {
      environment["PYTHONPATH"] = pythonPackages.path
      environment["PYTHONNOUSERSITE"] = "1"
    }
    return environment
  }

  private static func installationIdentity(targetURL: URL, version: String) -> String {
    "\(targetURL.standardizedFileURL.path)|\(version)"
  }

  nonisolated static func liveInitialInstallReadiness(
    at containerURL: URL,
    plan: DownloadSpacePlan = .genshinOfficialCNInitialInstall
  ) throws -> DownloadSpaceReadiness {
    var existingDirectory = containerURL.standardizedFileURL
    while !FileManager.default.fileExists(atPath: existingDirectory.path) {
      let parent = existingDirectory.deletingLastPathComponent()
      guard parent.path != existingDirectory.path else {
        throw InstallVolumeProbeError.unavailable
      }
      existingDirectory = parent
    }
    let selection = try InstallVolumeProbe.inspect(
      existingDirectory,
      isDefaultPreview: false
    )
    return plan.readiness(freeDiskBytes: selection.freeDiskBytes)
  }

  static func resolveToolchain(
    bundleResourceURL: URL? = Bundle.main.resourceURL,
    environment: [String: String] = ProcessInfo.processInfo.environment,
    currentDirectoryURL: URL = URL(
      fileURLWithPath: FileManager.default.currentDirectoryPath,
      isDirectory: true
    )
  ) throws -> GameInstallerToolchain {
    if let bundleResourceURL {
      let root = bundleResourceURL.appending(
        path: "GameDownloader",
        directoryHint: .isDirectory
      )
      let python = root.appending(path: "python/bin/python3.11")
      let script = root.appending(path: "download_genshin_cn_full.py")
      let upstream = root.appending(path: "upstream", directoryHint: .isDirectory)
      let pythonPackages = root.appending(path: "python-packages", directoryHint: .isDirectory)
      let marker = upstream.appending(path: ".mgb-pinned-upstream")
      if FileManager.default.isExecutableFile(atPath: python.path),
        FileManager.default.fileExists(atPath: script.path),
        FileManager.default.fileExists(atPath: pythonPackages.path),
        (try? String(contentsOf: marker, encoding: .utf8))
          == "revision=ca78abc29c2fc236261d088c6907d28cab6e9476\n"
      {
        return GameInstallerToolchain(
          python: python,
          pythonPackages: pythonPackages,
          script: script,
          upstream: upstream,
          isBundled: true
        )
      }
    }

    var candidates: [URL] = []
    if let override = environment["MGB_PROJECT_ROOT"], !override.isEmpty {
      candidates.append(URL(fileURLWithPath: override, isDirectory: true))
    }
    candidates.append(currentDirectoryURL)

    for candidate in candidates {
      var cursor = candidate.hasDirectoryPath ? candidate : candidate.deletingLastPathComponent()
      for _ in 0..<8 {
        let script = cursor.appending(path: "script/download_genshin_cn_full.py")
        let upstream = cursor.appending(
          path: "LocalRuntimes/Tools/YAAGL-ca78abc",
          directoryHint: .isDirectory
        )
        let python = upstream.appending(path: ".venv/bin/python")
        if FileManager.default.isExecutableFile(atPath: python.path),
          FileManager.default.fileExists(atPath: script.path),
          FileManager.default.fileExists(atPath: upstream.appending(path: ".git").path)
        {
          return GameInstallerToolchain(
            python: python,
            pythonPackages: nil,
            script: script,
            upstream: upstream,
            isBundled: false
          )
        }
        let parent = cursor.deletingLastPathComponent()
        guard parent.path != cursor.path else { break }
        cursor = parent
      }
    }
    throw GameInstallationServiceError.toolchainUnavailable
  }

  private static func makeLogURL() throws -> URL {
    let directory = FileManager.default.homeDirectoryForCurrentUser.appending(
      path: "Library/Logs/MacGameBridge",
      directoryHint: .isDirectory
    )
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyyMMdd-HHmmss"
    let url = directory.appending(
      path: "installer-\(formatter.string(from: Date())).log"
    )
    guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
      throw GameInstallationServiceError.logUnavailable
    }
    return url
  }
}

struct GameInstallerToolchain: Sendable {
  let python: URL
  let pythonPackages: URL?
  let script: URL
  let upstream: URL
  let isBundled: Bool
}

enum GameInstallationServiceError: Error {
  case toolchainUnavailable
  case logUnavailable
  case installerFailed
  case updateCheckFailed
  case backupFailed
}

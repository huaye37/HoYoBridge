import AppKit
import BridgeCore
import Foundation

enum GameLaunchState: Equatable {
  case checking
  case ready
  case preparing
  case running
  case stopping
  case unavailable(String)
  case failed(String)

  var isBusy: Bool {
    switch self {
    case .preparing, .stopping: true
    default: false
    }
  }
}

@MainActor
final class GameLaunchService: ObservableObject {
  @Published private(set) var state: GameLaunchState = .checking
  @Published private(set) var paths: GameRuntimePaths?
  @Published private(set) var latestLogURL: URL?
  @Published private(set) var performance: GamePerformanceSnapshot?
  @Published private(set) var latestPerformanceReport: GamePerformanceReport?
  @Published private(set) var latestLaunchNotice: String?

  private var gameProcess: Process?
  private var activeRunPaths: GameRuntimePaths?
  private var logHandle: FileHandle?
  private var launchTask: Task<Void, Never>?
  private var monitorTask: Task<Void, Never>?
  private var peakMemoryBytes: UInt64 = 0
  private var runStartedAt: Date?
  private var attemptedAutomaticFallback = false

  init() {
    refreshReadiness()
  }

  func refreshReadiness() {
    guard gameProcess?.isRunning != true else {
      state = .running
      return
    }
    do {
      let resolved = try GameRuntimePaths.resolve()
      paths = resolved
      latestPerformanceReport = GamePerformanceReportLoader.latest(paths: resolved)
      state = .ready
    } catch GameRuntimePathError.gameNotFound {
      paths = nil
      state = .unavailable("未找到国服游戏文件")
    } catch GameRuntimePathError.runtimeNotFound {
      paths = nil
      state = .unavailable("兼容运行时尚未准备完成")
    } catch {
      paths = nil
      state = .unavailable("无法定位 MacGameBridge 运行目录")
    }
  }

  func launchGenshin(preferences: GameLaunchPreferences) {
    guard launchTask == nil, gameProcess?.isRunning != true else { return }
    guard let paths else {
      refreshReadiness()
      return
    }

    latestLaunchNotice = nil
    attemptedAutomaticFallback = false
    state = .preparing
    launchTask = Task { [weak self] in
      guard let self else { return }
      do {
        let launchPaths = try await Task.detached(priority: .userInitiated) {
          let resolved: GameRuntimePaths
          switch preferences.graphicsBackend {
          case .dxmt:
            resolved = paths
          case .gptk4:
            let imported = try GPTKRuntimeStore.current()
            resolved = try GPTKRuntimePreparer.prepare(base: paths, imported: imported)
          }
          try GenshinPrefixConfigurator().prepare(paths: resolved, preferences: preferences)
          return resolved
        }.value
        try Task.checkCancellation()
        try self.startGame(
          paths: launchPaths,
          preferences: preferences,
          backend: preferences.graphicsBackend
        )
      } catch is CancellationError {
        self.state = .ready
      } catch {
        self.state = .failed("启动准备失败，请打开诊断日志查看")
      }
      self.launchTask = nil
    }
  }

  func stopGame() {
    launchTask?.cancel()
    launchTask = nil
    guard let stopPaths = activeRunPaths ?? paths else {
      state = .ready
      return
    }

    state = .stopping
    Task { [weak self] in
      do {
        try await Task.detached(priority: .userInitiated) {
          try GenshinPrefixConfigurator().stop(paths: stopPaths)
        }.value
        self?.finishRun()
      } catch {
        self?.state = .failed("停止游戏失败")
      }
    }
  }

  func openGameFolder() {
    guard let paths else { return }
    NSWorkspace.shared.activateFileViewerSelecting([paths.gameExecutable])
  }

  func openLatestLog() {
    guard let latestLogURL else { return }
    NSWorkspace.shared.open(latestLogURL)
  }

  private func startGame(
    paths: GameRuntimePaths,
    preferences: GameLaunchPreferences,
    backend: GameGraphicsBackend
  ) throws {
    try FileManager.default.createDirectory(
      at: paths.diagnosticsDirectory,
      withIntermediateDirectories: true
    )
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyyMMdd-HHmmss"
    let logURL = paths.diagnosticsDirectory.appending(
      path: "launcher-\(formatter.string(from: Date())).log"
    )
    guard FileManager.default.createFile(atPath: logURL.path, contents: nil) else {
      throw GenshinPrefixConfigurationError.commandFailed
    }
    let handle = try FileHandle(forWritingTo: logURL)
    let launchRecord =
      "MGB_CONFIG backend=\(backend.rawValue) graphics=\(preferences.graphicsProfile.rawValue) resolution="
      + "\(preferences.resolution.rawValue) window=\(preferences.windowMode.rawValue)\n"
    try handle.write(contentsOf: Data(launchRecord.utf8))

    let process = Process()
    process.executableURL = paths.wine
    process.arguments = launchArguments(paths: paths, preferences: preferences)
    process.environment = launchEnvironment(paths: paths, backend: backend)
    process.standardOutput = handle
    process.standardError = handle
    try process.run()

    gameProcess = process
    activeRunPaths = paths
    logHandle = handle
    latestLogURL = logURL
    peakMemoryBytes = 0
    performance = nil
    runStartedAt = Date()
    state = .running

    monitorTask?.cancel()
    let startedAt = runStartedAt ?? Date()
    monitorTask = Task { [weak self] in
      while !Task.isCancelled {
        if backend == .gptk4 {
          let crashedDuringStartup = await Task.detached(priority: .utility) {
            GPTKEarlyCrashDetector.detect(paths: paths, runStartedAt: startedAt)
          }.value
          if crashedDuringStartup {
            await self?.recoverWithDXMT(
              failedProcess: process,
              failedPaths: paths,
              preferences: preferences
            )
            return
          }
        }
        guard process.isRunning else { break }
        if let sample = try? await Task.detached(
          priority: .utility,
          operation: { try GamePerformanceSampler.sample(paths: paths) }
        ).value {
          self?.record(sample)
        }
        try? await Task.sleep(for: .seconds(2))
      }
      guard !Task.isCancelled else { return }
      self?.finishRun()
    }

    if preferences.hideAfterLaunch {
      NSApp.hide(nil)
    }
  }

  private func recoverWithDXMT(
    failedProcess: Process,
    failedPaths: GameRuntimePaths,
    preferences: GameLaunchPreferences
  ) async {
    guard gameProcess === failedProcess, !attemptedAutomaticFallback else { return }
    attemptedAutomaticFallback = true
    state = .preparing
    let record = "MGB_FALLBACK reason=gptk_early_d3d11_crash target=dxmt\n"
    try? logHandle?.write(contentsOf: Data(record.utf8))

    do {
      try await Task.detached(priority: .userInitiated) {
        try GenshinPrefixConfigurator().stop(paths: failedPaths)
      }.value
      try Task.checkCancellation()

      try? logHandle?.close()
      logHandle = nil
      gameProcess = nil
      activeRunPaths = nil
      performance = nil
      peakMemoryBytes = 0
      runStartedAt = nil

      guard let fallbackPaths = paths else {
        throw GameRuntimePathError.runtimeNotFound
      }
      let fallbackPreferences = preferences.usingGraphicsBackend(.dxmt)
      try await Task.detached(priority: .userInitiated) {
        try GenshinPrefixConfigurator().prepare(
          paths: fallbackPaths,
          preferences: fallbackPreferences
        )
      }.value
      try Task.checkCancellation()

      UserDefaults.standard.set(
        GameGraphicsBackend.dxmt.rawValue,
        forKey: LauncherPreferenceKeys.graphicsBackend
      )
      latestLaunchNotice = "GPTK 4 在图形初始化阶段崩溃，已自动切换到 DXMT。"
      try startGame(
        paths: fallbackPaths,
        preferences: fallbackPreferences,
        backend: .dxmt
      )
    } catch is CancellationError {
      return
    } catch {
      finishRun()
      state = .failed("GPTK 4 启动失败，自动切换 DXMT 也未完成")
    }
  }

  private func record(_ sample: GamePerformanceSample) {
    guard sample.processCount > 0 else { return }
    peakMemoryBytes = max(peakMemoryBytes, sample.memoryBytes)
    performance = GamePerformanceSnapshot(
      memoryBytes: sample.memoryBytes,
      peakMemoryBytes: peakMemoryBytes,
      cpuPercent: sample.cpuPercent,
      processCount: sample.processCount
    )
    let record = String(
      format:
        "MGB_PERF elapsed_seconds=%d rss_bytes=%llu peak_rss_bytes=%llu cpu_percent=%.1f processes=%d\n",
      Int(Date().timeIntervalSince(runStartedAt ?? Date())),
      sample.memoryBytes,
      peakMemoryBytes,
      sample.cpuPercent,
      sample.processCount
    )
    try? logHandle?.write(contentsOf: Data(record.utf8))
  }

  private func launchArguments(
    paths: GameRuntimePaths,
    preferences: GameLaunchPreferences
  ) -> [String] {
    let fullScreen = preferences.windowMode == .fullScreen ? "1" : "0"
    return [
      "C:\\windows\\system32\\steam.exe",
      paths.windowsGamePath,
      "-screen-fullscreen", fullScreen,
      "-screen-width", String(preferences.resolution.width),
      "-screen-height", String(preferences.resolution.height),
    ]
  }

  private func launchEnvironment(
    paths: GameRuntimePaths,
    backend: GameGraphicsBackend
  ) -> [String: String] {
    var environment = ProcessInfo.processInfo.environment
    environment["WINEPREFIX"] = paths.prefix.path
    environment["WINEESYNC"] = "1"
    environment["WINE_ENABLE_TIMEOUT_FIX"] = "0"
    switch backend {
    case .dxmt:
      environment["WINEDLLOVERRIDES"] = ""
      environment["DXMT_CONFIG"] = "d3d11.preferredMaxFrameRate=60;"
    case .gptk4:
      environment.removeValue(forKey: "DXMT_CONFIG")
      for (key, value) in GPTKRuntimePreparer.launchEnvironmentEntries(paths: paths) {
        environment[key] = value
      }
    }
    environment["GST_PLUGIN_FEATURE_RANK"] = "atdec:MAX,avdec_h264:MAX"
    environment["WINEDEBUG"] = "fixme-all,err-unwind,+timestamp"
    environment["LANG"] = "zh_CN.UTF-8"
    environment["LC_ALL"] = "zh_CN.UTF-8"
    return environment
  }

  private func finishRun() {
    monitorTask?.cancel()
    monitorTask = nil
    gameProcess = nil
    try? logHandle?.close()
    logHandle = nil
    if let reportPaths = activeRunPaths ?? paths {
      latestPerformanceReport = GamePerformanceReportLoader.latest(paths: reportPaths)
    }
    activeRunPaths = nil
    runStartedAt = nil
    state = paths == nil ? .checking : .ready
  }
}

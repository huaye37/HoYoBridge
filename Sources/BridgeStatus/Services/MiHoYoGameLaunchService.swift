import AppKit
import Foundation
import Combine

@MainActor
final class MiHoYoGameLaunchService: ObservableObject {
  static let secondaryInstance = MiHoYoGameLaunchService(isSecondary: true)
  private let isSecondary: Bool
  private let resourceURL: URL?
  private let clientDefaults: UserDefaults
  private let clientStorage: URL
#if DEBUG
  // Steam's child process doesn't inherit stdout. Opt-in integration tests use a
  // new log inside their temporary prefix to distinguish login from a live wrapper.
  var capturePlanetTestLog = false
  var planetTestPlan: ((URL, PlanetWineAttempt) -> MiHoYoLaunchPlan)?

  func presentPlanetExitForTesting(_ exit: PetitPlanetExit) {
    guard !occupied, !isSecondary else { return }
    stateGame = .petitPlanet
    petitPlanetExit = exit
    state = .failed(exit.message)
  }
#endif
  private var runningPlan: MiHoYoLaunchPlan?
  var occupied: Bool { state == .running || state.isBusy }
  @Published private(set) var state: GameLaunchState = .ready
  @Published private(set) var activeGame: MiHoYoGame?
  @Published private(set) var stateGame: MiHoYoGame?
  @Published private(set) var latestLogURL: URL?
  @Published private(set) var copyPercent: Int?
  @Published private(set) var petitPlanetExit: PetitPlanetExit?
  @Published private(set) var defaultPlanetEnvironment: PetitPlanetEnvironment
  @Published private(set) var currentPlanetEnvironment: PetitPlanetEnvironment?
  @Published private(set) var runningPlanetWine118 = false
  @Published private(set) var winePreparationDetail: String?
  @Published private(set) var retryingPlanet = false
  @Published private(set) var rememberedPlanetWine: String?
  private var launchID = UUID()

  private var gameProcess: Process?
  private var helperProcess: Process?
  private let deferredWindowHelper = DeferredWindowHelper()
  private var logHandle: FileHandle?
  private var launchTask: Task<Void, Never>?
  private let genshin = GameLaunchService()
  private var subscriptions = Set<AnyCancellable>()

  init(isSecondary: Bool = false, resourceURL: URL? = Bundle.main.resourceURL,
    defaults: UserDefaults = .standard, clientStorage: URL = GameRuntimePaths.userStorageRoot) {
    self.isSecondary = isSecondary
    self.resourceURL = resourceURL
    self.clientDefaults = defaults
    self.clientStorage = clientStorage
    self.defaultPlanetEnvironment = .preferred(in: defaults)
    self.rememberedPlanetWine = isSecondary ? nil : defaults.string(forKey: PlanetWineSelection.preferenceKey)
    genshin.$state.sink { [weak self] state in
      guard let self, !self.isSecondary, self.stateGame == .genshin else { return }
      self.state = state
      self.activeGame = state == .running ? .genshin : nil
    }.store(in: &subscriptions)
    genshin.$latestLogURL.sink { [weak self] url in
      guard let self, !self.isSecondary, self.stateGame == .genshin else { return }
      self.latestLogURL = url
    }.store(in: &subscriptions)
  }

  func launch(_ game: MiHoYoGame) {
    let preferred = game == .petitPlanet && !isSecondary ? defaultPlanetEnvironment : .original
    launch(game, environment: preferred, makeDefault: false, expectedExecutable: nil,
      wineChoice: game == .petitPlanet && !isSecondary ? .automatic : .crossover)
  }

  private enum WineChoice { case automatic, crossover, retry(PlanetWineAttempt) }


  func restorePlanetCrossOver() {
    guard !isSecondary else { return }
    clientDefaults.removeObject(forKey: PlanetWineSelection.preferenceKey)
    rememberedPlanetWine = nil
  }

  var canRetryGenshinAt60: Bool {
    guard !isSecondary, stateGame == .genshin, case .failed = state,
      let previous = genshin.retryAt60Executable else { return false }
    return (try? MiHoYoGame.genshin.launchExecutable(defaults: clientDefaults)) == previous
  }

  func retryGenshinAt60() {
    guard canRetryGenshinAt60, let previous = genshin.retryAt60Executable else { return }
    launch(.genshin, environment: .original, makeDefault: false,
      expectedExecutable: previous, standardFPS: true)
  }

  func launchPetitPlanet(in environment: PetitPlanetEnvironment, makeDefault: Bool, expectedExecutable: URL) {
    guard !isSecondary else { return }
    launch(.petitPlanet, environment: environment, makeDefault: makeDefault, expectedExecutable: expectedExecutable)
  }

  func retryPetitPlanetInSeparateEnvironment() {
    guard !isSecondary, stateGame == .petitPlanet, case .failed = state,
      let petitPlanetExit else { return }
    launchPetitPlanet(in: petitPlanetExit.environment.other, makeDefault: false,
      expectedExecutable: petitPlanetExit.executable)
  }

  func retryPetitPlanetInBasicWindow() {
    guard !isSecondary, stateGame == .petitPlanet, case .failed = state, let petitPlanetExit else { return }
    launch(.petitPlanet, environment: petitPlanetExit.environment, makeDefault: false,
      expectedExecutable: petitPlanetExit.executable, basicPlanetWindow: true)
  }

  private func launch(_ game: MiHoYoGame, environment: PetitPlanetEnvironment,
    makeDefault: Bool, expectedExecutable: URL?, standardFPS: Bool = false, basicPlanetWindow: Bool = false,
    wineChoice: WineChoice = .crossover) {
    guard !isSecondary || SecondaryClientCopy.supports(game) else { return }
    guard launchTask == nil, gameProcess?.isRunning != true, !state.isBusy, state != .running else { return }
    petitPlanetExit = nil
    runningPlanetWine118 = false
    winePreparationDetail = nil
    retryingPlanet = false
    currentPlanetEnvironment = nil
    stateGame = game
    let generation = UUID()
    launchID = generation
    copyPercent = nil
    guard !OfficialGameInstaller.service(for: game).blocksLaunch(for: game) else {
      state = .unavailable("当前客户端有未完成的下载或维护任务，请完成后再启动。")
      return
    }
    let executable: URL
    do { executable = try game.launchExecutable(defaults: clientDefaults) }
    catch {
      state = .unavailable(error.localizedDescription)
      return
    }
    if let expectedExecutable, expectedExecutable != executable {
      state = .unavailable("游戏位置已改变，请核对安装目录后重新启动。")
      return
    }
    let attempt: PlanetWineAttempt?
    switch wineChoice {
    case .crossover:
      attempt = nil
    case .automatic:
      let key = PlanetWineSelection.fingerprint(executable)
      if let key, rememberedPlanetWine != nil, rememberedPlanetWine != key { restorePlanetCrossOver() }
      attempt = key.map { PlanetWineAttempt(fingerprint: $0, wine118: $0 == rememberedPlanetWine, isRetry: false) }
    case .retry(let next):
      guard game == .petitPlanet, !isSecondary, next.isRetry,
        next.fingerprint == PlanetWineSelection.fingerprint(executable),
        !OfficialGameInstaller.service(for: game).updates.contains(game) else {
        state = .unavailable("游戏版本或安装位置已改变，请检查更新后重新启动。")
        return
      }
      retryingPlanet = true
      attempt = next
    }
    let wine118 = attempt?.wine118 == true
    let isolatedRetry = !wine118 && environment == .backup
    if game == .petitPlanet && !isSecondary {
      runningPlanetWine118 = wine118
      currentPlanetEnvironment = wine118 ? nil : environment
    }
    state = .preparing
    launchTask = Task { [weak self] in
      guard let self else { return }
      defer { launchTask = nil }
      do {
#if DEBUG
        if let attempt, let planetTestPlan, game == .petitPlanet, !isSecondary,
          executable.path.hasPrefix(FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path + "/") {
          try Task.checkCancellation()
          try start(planetTestPlan(executable, attempt), isolatedRetry: isolatedRetry, attempt: attempt)
          return
        }
#endif
        if game == .genshin && !isSecondary {
          do { try await SharedRuntimePreparation.ensureReady() }
          catch let error as RuntimePreflightFailure where error.check == .init(component: .dxmt, status: .mismatch) {
            _ = try await IsolatedWine.shared.prepare(.client(.genshin))
            // Recheck the original installation. Any other damage still blocks launch.
            _ = try GameRuntimePaths.resolveRuntime(allowIsolatedGenshinRuntime: true)
          }
        }
        else if wine118 {
          _ = try await IsolatedWine.shared.prepare(.planetWine118, under: clientStorage) { [weak self] count, speed in
            Task { @MainActor in
              guard let self, self.launchID == generation, self.state == .preparing else { return }
              let total = Double(RuntimeDownloadCatalog.planetWine.size)
              self.winePreparationDetail = Double(count) >= total ? "正在校验并解压组件…" :
                String(format: "%.1f%% · %.1f / %.1f MB · %.2f MB/s",
                  Double(count) * 100 / total, Double(count) / 1e6, total / 1e6, speed / 1e6)
            }
          }
          winePreparationDetail = "正在准备独立环境…"
        }
        else { _ = try await IsolatedWine.shared.prepare(.client(game)) }
        try Task.checkCancellation()
        guard !OfficialGameInstaller.service(for: game).blocksLaunch(for: game),
          try game.launchExecutable(defaults: clientDefaults) == executable else {
          throw GameLaunchLocationError(reason: "准备期间安装目录或维护状态发生变化，未启动游戏。请重新检查后再启动。")
        }
        if game == .genshin && !isSecondary {
          let preferences = GameLaunchPreferences.load(defaults: clientDefaults)
          genshin.launchGenshin(preferences: standardFPS ? preferences.usingFPSUnlockMode(.disabled) : preferences,
            gameDirectory: executable.deletingLastPathComponent())
          return
        }
        let second = isSecondary
        let resources = resourceURL
        let storage = clientStorage
        let report: @Sendable (Int) -> Void = { [weak self] percent in
          Task { @MainActor in
            guard let self, self.launchID == generation, self.state == .preparing else { return }
            self.copyPercent = max(self.copyPercent ?? 0, percent)
          }
        }
        let preparation = Task.detached(priority: .userInitiated) {
          let path = second ? try SecondaryClientCopy.prepare(source: executable.deletingLastPathComponent(), game: game, storage: storage, progress: report) : executable
          let plan = try MiHoYoLaunchPlan.resolve(game: game, executable: path, resourceURL: resources,
            secondaryInstance: second, storage: storage, isolatedRetry: isolatedRetry,
            basicPlanetWindow: basicPlanetWindow, wine118: wine118)
          try await plan.prepareIfNeeded()
          return plan
        }
        let plan = try await withTaskCancellationHandler { try await preparation.value } onCancel: { preparation.cancel() }
        try Task.checkCancellation()
        guard !OfficialGameInstaller.service(for: game).blocksLaunch(for: game), try game.launchExecutable(defaults: clientDefaults) == executable
        else { throw GameLaunchLocationError(reason: "客户端或维护状态已变化，请稍后重试。") }
        if game == .starRail {
          try await StarRailStartupHelper.activate()
        }
        try Task.checkCancellation()
        if let attempt, attempt.fingerprint != PlanetWineSelection.fingerprint(executable) {
          throw GameLaunchLocationError(reason: "游戏版本或安装位置已改变，请重新启动。")
        }
        try start(plan, isolatedRetry: isolatedRetry, attempt: attempt)
        if makeDefault, game == .petitPlanet, !isSecondary {
          restorePlanetCrossOver()
          clientDefaults.set(environment.rawValue, forKey: PetitPlanetEnvironment.preferenceKey)
          defaultPlanetEnvironment = environment
        }
      } catch is CancellationError {
        retryingPlanet = false
        runningPlanetWine118 = false
        currentPlanetEnvironment = nil
        state = .ready
        stateGame = nil
      } catch {
        retryingPlanet = false
        if wine118 { restorePlanetCrossOver() }
        runningPlanetWine118 = false
        currentPlanetEnvironment = nil
        state = .failed(wine118 ? "Wine 11.8 准备失败。\(error.localizedDescription) 下次启动将使用 CrossOver。" : error.localizedDescription)
      }
    }
  }

  func stop() {
    if let launchTask {
      // Do not allow a second launch to race the first one's asynchronous preparation and cleanup.
      launchTask.cancel()
      state = .stopping
      return
    }
    if stateGame == .genshin && !isSecondary {
      genshin.stopGame()
      return
    }
    deferredWindowHelper.cancel()
    helperProcess?.terminate()
    gameProcess?.terminate()
    state = .stopping
    guard let plan = runningPlan
    else {
      finish()
      return
    }
    Task { [weak self] in
      let server = plan.wine.deletingLastPathComponent().appending(path: "wineserver")
      let process = Process()
      process.executableURL = server
      process.arguments = ["-k"]
      process.environment = plan.environment
      process.standardOutput = FileHandle.nullDevice
      process.standardError = FileHandle.nullDevice
      do {
        try process.run()
        for _ in 0..<100 {
          if !process.isRunning { break }
          try await Task.sleep(for: .milliseconds(100))
        }
        guard !process.isRunning else {
          process.terminate()
          self?.state = .failed("停止游戏超时，请确认游戏窗口已关闭后重试。")
          return
        }
        guard process.terminationStatus == 0 else {
          self?.state = .failed("停止游戏失败，请关闭游戏窗口后重试。")
          return
        }
        self?.finish()
      } catch { self?.state = .failed("无法停止游戏：\(error.localizedDescription)") }
    }
  }

  static func runtimePreparationIssue(_ state: RuntimePreparationState) -> String {
    switch state {
    case .failed(let reason), .unavailable(let reason): return "运行环境准备失败：\(reason)"
    default: return "运行环境尚未准备完成，请重试。"
    }
  }

  func openLatestLog() {
    guard let latestLogURL else { return }
    NSWorkspace.shared.open(latestLogURL)
  }

  private func start(_ plan: MiHoYoLaunchPlan, isolatedRetry: Bool, attempt: PlanetWineAttempt?) throws {
    try FileManager.default.createDirectory(
      at: plan.diagnosticsDirectory, withIntermediateDirectories: true)
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyyMMdd-HHmmss"
    let logURL = plan.diagnosticsDirectory.appending(
      path: "\(plan.game.rawValue)-\(formatter.string(from: Date()))-\(launchID.uuidString.prefix(8)).log")
    guard FileManager.default.createFile(atPath: logURL.path, contents: nil) else {
      throw MiHoYoLaunchError.cannotCreateLog
    }
    let handle = try FileHandle(forWritingTo: logURL)
    var started = false
    defer {
      if !started {
        helperProcess?.terminate()
        helperProcess = nil
        try? handle.close()
      }
    }
    try handle.write(contentsOf: Data("MGB_GAME id=\(plan.game.rawValue) profile=\(plan.profileName)\n".utf8))
    if plan.game == .petitPlanet && !isSecondary {
      let mode = plan.isWine118 ? "wine118" : isolatedRetry ? "retry" : "original"
      try handle.write(contentsOf: Data("MGB_PREFIX mode=\(mode)\n".utf8))
    }

    let launched = Process()
    launched.executableURL = plan.wine
    launched.currentDirectoryURL = plan.executable.deletingLastPathComponent()
    var environment = plan.environment
    let preferences = GameLaunchPreferences.load(defaults: clientDefaults)
    let basic = plan.isBasicPlanetWindow
    let windowMode: GameWindowMode = basic ? .windowed : preferences.windowMode
    let frameRate: GameFPSUnlockMode = basic ? .disabled : preferences.fpsUnlockMode
    launched.arguments = NativeGameWindowSupport.applyingResolution(preferences.resolution, to: plan.arguments)
    var trace = basic || attempt != nil ? PlanetStartupTrace() : nil
#if DEBUG
    if capturePlanetTestLog, !basic, plan.game == .petitPlanet,
      plan.prefix.resolvingSymlinksInPath().path.hasPrefix(FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path + "/") {
      trace = nil
      launched.arguments?.append(contentsOf: ["-logFile", "C:\\planet-test.log"])
    }
#endif
    if let path = trace?.windowsPath { launched.arguments?.append(contentsOf: ["-logFile", path]) }
    environment["MTL_HUD_ENABLED"] = !basic && preferences.metalHUDEnabled ? "1" : "0"
    if !basic { NativeGameWindowSupport.applyDisplayMode(windowMode, to: &environment, resolution: preferences.resolution) }
    NativeGameWindowSupport.applyFrameRate(frameRate, to: &environment)
    try handle.write(contentsOf: Data(
      "MGB_CONFIG window=\(windowMode.rawValue) resolution=\(preferences.resolution.rawValue) fps_target=\(frameRate.targetFPS ?? 60) graphics=game-managed\n".utf8
    ))
    try handle.write(contentsOf: Data("MGB_COMPAT timeout_fix=\(environment["WINE_ENABLE_TIMEOUT_FIX"] == "1" ? "1" : "0")\n".utf8))
    if basic {
      try handle.write(contentsOf: Data("MGB_COMPAT fresh_session=1 native_window=0 window_helper=0\n".utf8))
    } else if GameStartupReadiness.requiresFreshServer(for: plan.game) {
      try handle.write(contentsOf: Data("MGB_COMPAT fresh_session=1 window_helper_delay=32\n".utf8))
    }
    launched.environment = environment
    launched.standardInput = FileHandle.nullDevice
    launched.standardOutput = handle
    launched.standardError = handle
    let helperDelay = NativeGameWindowSupport.helperDelay(for: plan.game)
    var preparedHelper: Process?
    if let helperArguments = plan.windowHelperArguments {
      let helper = Process()
      helper.executableURL = plan.wine
      helper.arguments = helperArguments
      helper.environment = environment
      helper.standardInput = FileHandle.nullDevice
      helper.standardOutput = handle
      helper.standardError = handle
      if helperDelay == .zero {
        try helper.run()
        helperProcess = helper
      } else {
        preparedHelper = helper
      }
    }

    let startedAt = ContinuousClock.now
    try launched.run()
    started = true
    gameProcess = launched
    runningPlan = plan
    if attempt?.isRetry == true {
      try? handle.write(contentsOf: Data("MGB_WINE automatic_retry=1\n".utf8))
    }
    logHandle = handle
    latestLogURL = logURL
    activeGame = plan.game
    stateGame = plan.game
    state = .running
    if let helper = preparedHelper {
      try? handle.write(contentsOf: Data("MGB_WINDOW helper_deferred_seconds=32\n".utf8))
      deferredWindowHelper.schedule(delay: helperDelay, isCurrent: { [weak self, weak launched] in
        guard let self, let launched else { return false }
        return self.gameProcess === launched && launched.isRunning && self.state == .running
      }, start: { [weak self] in
        guard let self else { return }
        do {
          try helper.run()
          self.helperProcess = helper
          try? handle.write(contentsOf: Data("MGB_WINDOW helper_started_after_initialization\n".utf8))
        } catch {
          // A window enhancement must not turn a successfully launched game into a failure.
          try? handle.write(contentsOf: Data("MGB_WINDOW helper_start_failed code=\((error as NSError).code)\n".utf8))
        }
      })
    }
    if preferences.hideAfterLaunch { NSApp?.hide(nil) }

    Task { [weak self, weak launched] in
      guard let launched else { return }
      while launched.isRunning {
        try? await Task.sleep(for: .seconds(1))
        if trace != nil {
          let elapsed = startedAt.duration(to: .now)
          let final = elapsed >= (attempt?.isRetry == true ? .seconds(1_200) : .seconds(60))
          if let line = trace?.sample(final: final) { try? handle.write(contentsOf: Data(line.utf8)) }
          if let attempt, attempt.isRetry, let self, self.gameProcess === launched, self.state == .running,
            launched.isRunning, trace?.trialResult(at: elapsed) == .playing,
            PlanetWineSelection.fingerprint(plan.executable) == attempt.fingerprint {
            if attempt.wine118 {
              self.clientDefaults.set(attempt.fingerprint, forKey: PlanetWineSelection.preferenceKey)
              self.rememberedPlanetWine = attempt.fingerprint
            } else {
              self.restorePlanetCrossOver()
            }
            try? handle.write(contentsOf: Data("MGB_WINE saved=\(attempt.wine118 ? "11.8" : "crossover") evidence=play_scene\n".utf8))
            trace = nil
          }
          if final { trace = nil }
        }
      }
      if let line = trace?.sample(final: true) { try? handle.write(contentsOf: Data(line.utf8)) }
      guard let self, self.state != .stopping, self.gameProcess === launched else { return }
      let elapsed = startedAt.duration(to: .now)
      if self.state == .running, let attempt, let trace,
        let next = attempt.next(status: launched.terminationStatus, reason: launched.terminationReason,
          elapsed: elapsed, reachedLogin: trace.reachedLogin, log: logURL) {
        try? handle.write(contentsOf: Data("MGB_WINE retry_reason=unimplemented_function\n".utf8))
        if preferences.hideAfterLaunch { NSApp?.unhideWithoutActivation() }
        self.finish()
        self.launch(.petitPlanet, environment: self.defaultPlanetEnvironment, makeDefault: false,
          expectedExecutable: plan.executable, wineChoice: .retry(next))
        return
      }
      trace = nil
      // A stop that timed out may already have transitioned from .stopping to .failed.
      if let failure = PetitPlanetExit(
        game: plan.game, secondaryInstance: self.isSecondary, state: self.state, reason: launched.terminationReason,
        status: launched.terminationStatus, executable: plan.executable, isolatedRetry: isolatedRetry,
        elapsed: startedAt.duration(to: ContinuousClock.now), basicWindow: basic, wine118: plan.isWine118) {
        self.petitPlanetExit = failure
        try? handle.write(contentsOf: Data(failure.logLine.utf8))
        if preferences.hideAfterLaunch { NSApp?.unhideWithoutActivation() }
      }
      self.finish(exitStatus: launched.terminationStatus, reason: launched.terminationReason)
    }
  }

  private func finish(exitStatus: Int32? = nil, reason: Process.TerminationReason = .exit) {
    let finishedGame = activeGame ?? stateGame
    deferredWindowHelper.cancel()
    helperProcess?.terminate()
    helperProcess = nil
    gameProcess = nil
    runningPlan = nil
    try? logHandle?.close()
    logHandle = nil
    activeGame = nil
    retryingPlanet = false
    runningPlanetWine118 = false
    currentPlanetEnvironment = nil
    if let exitStatus, exitStatus != 0 {
      stateGame = finishedGame
      if let petitPlanetExit {
        state = .failed(petitPlanetExit.message)
      } else if reason == .uncaughtSignal {
        state = .failed("游戏兼容进程被系统信号 \(exitStatus) 终止，请查看启动日志。")
      } else {
        state = .failed("游戏兼容进程异常退出（退出码 \(exitStatus)），请查看启动日志。")
      }
    } else {
      stateGame = nil
      state = .ready
    }
  }
}

struct MiHoYoLaunchPlan {
  let game: MiHoYoGame
  let wine: URL
  let prefix: URL
  let executable: URL
  let arguments: [String]
  let environment: [String: String]
  let diagnosticsDirectory: URL
  let dispatchScript: URL?
  let windowHelperArguments: [String]?
  let profileName: String
  static let basicPlanetProfile = "petitplanet-cn-steam-basic-window-r1"
  static let wine118Profile = "petitplanet-cn-wine118-dxmt080-basic-r1"
  var isWine118: Bool { game == .petitPlanet && profileName == Self.wine118Profile }
  var isBasicPlanetWindow: Bool { game == .petitPlanet && (profileName == Self.basicPlanetProfile || isWine118) }

  static func applyStartupCompatibility(for game: MiHoYoGame, to environment: inout [String: String]) {
    // The pinned Wine includes the upstream GI/ZZZ curl-timeout compatibility patch.
    // Scope this correction to ZZZ; do not change the already-validated other clients.
    if game.baseGame == .zenlessZoneZero { environment["WINE_ENABLE_TIMEOUT_FIX"] = "1" }
  }

  func prepareIfNeeded() async throws {
    if game.baseGame == .starRail {
      guard profileName == "hkrpg-managed-native-window-r1" else { return }
      try prepareManagedStarRailPrefix()
      try GameWindowPreferences.apply(game: game, wine: wine, environment: environment, resolution: GameLaunchPreferences.load().resolution)
      return
    }
    let custom = CustomGameLaunchPlan(
      wine: wine,
      wineboot: wine.deletingLastPathComponent().appending(path: "wineboot"),
      prefix: prefix,
      executable: executable,
      diagnosticsDirectory: diagnosticsDirectory
    )
    try CustomGamePrefixPreparer.prepare(custom)
    if game == .petitPlanetGlobal { return }
    let stubs = try await SteamStubAssets.resolveOrDownload()
    try RuntimeAssetInstaller.installSteamStubs(stubs: stubs, prefix: prefix)
    try GameWindowPreferences.apply(game: game, wine: wine, environment: environment, resolution: GameLaunchPreferences.load().resolution)
    if GameStartupReadiness.requiresFreshServer(for: game) {
      // wineboot or display preparation may still own the Wine session.
      // Wait for a clean start without terminating another process.
      try await GameStartupReadiness.waitForPrefixIdle(
        wineserver: wine.deletingLastPathComponent().appending(path: "wineserver"),
        environment: environment, gameName: game.title)
    }
  }

  private func prepareManagedStarRailPrefix() throws {
    let plan = CustomGameLaunchPlan(
      wine: wine,
      wineboot: wine.deletingLastPathComponent().appending(path: "wineboot"),
      prefix: prefix,
      executable: executable,
      diagnosticsDirectory: diagnosticsDirectory
    )
    try CustomGamePrefixPreparer.prepare(plan)
    guard let assets = StarRailRuntimeAssets.resolve() else {
      throw MiHoYoLaunchError.starRailProfileMissing
    }
    let jadeiteTarget = prefix.appending(path: "drive_c/mgb-jadeite", directoryHint: .isDirectory)
    if !FileManager.default.fileExists(atPath: jadeiteTarget.appending(path: "jadeite.exe").path) {
      try FileManager.default.createDirectory(
        at: jadeiteTarget.deletingLastPathComponent(), withIntermediateDirectories: true)
      try FileManager.default.copyItem(at: assets.jadeiteDirectory, to: jadeiteTarget)
    }
    try runWine([
      "reg", "add", "HKLM\\SOFTWARE\\NVIDIA Corporation\\Global", "/v",
      "{41FCC608-8496-4DEF-B43E-7D9BD675A6FF}", "/t", "REG_BINARY", "/d", "1", "/f",
    ])
    try runWine([
      "reg", "add", "HKLM\\SYSTEM\\ControlSet001\\Services\\nvlddmkm", "/v",
      "{41FCC608-8496-4DEF-B43E-7D9BD675A6FF}", "/t", "REG_BINARY", "/d", "1", "/f",
    ])
    try runWine([
      "reg", "add", "HKLM\\SOFTWARE\\NVIDIA Corporation\\Global\\NGXCore", "/v",
      "FullPath", "/t", "REG_SZ", "/d", "C:\\Windows\\System32", "/f",
    ])
    try runWine([
      "reg", "add", "HKCU\\Software\\Wine\\Mac Driver", "/v", "RetinaMode", "/t",
      "REG_SZ", "/d", "y", "/f",
    ])
  }

  private func runWine(_ arguments: [String]) throws {
    let process = Process()
    process.executableURL = wine
    process.arguments = arguments
    process.environment = environment.merging(["WINEDEBUG": "-all"]) { _, new in new }
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw MiHoYoLaunchError.prefixPreparationFailed }
  }

  static func instanceID(for game: MiHoYoGame, secondaryInstance: Bool, isolatedRetry: Bool) throws -> String {
    guard (game != .genshin || secondaryInstance),
      !secondaryInstance || SecondaryClientCopy.supports(game),
      !isolatedRetry || (game == .petitPlanet && !secondaryInstance)
    else { throw MiHoYoLaunchError.unsupportedProfile }
    if isolatedRetry { return game.rawValue + "-retry" }
    return game.rawValue + (secondaryInstance ? "-slot2" : "")
  }

  static func resolve(game: MiHoYoGame, executable: URL, resourceURL: URL? = Bundle.main.resourceURL,
    secondaryInstance: Bool = false, storage: URL = GameRuntimePaths.userStorageRoot,
    isolatedRetry: Bool = false, basicPlanetWindow: Bool = false, wine118: Bool = false) throws -> Self {
    guard !wine118 || (game == .petitPlanet && !secondaryInstance && !isolatedRetry && !basicPlanetWindow) else {
      throw MiHoYoLaunchError.unsupportedProfile
    }
    guard !basicPlanetWindow || (game == .petitPlanet && !secondaryInstance) else {
      throw MiHoYoLaunchError.unsupportedProfile
    }
    let instanceID = try Self.instanceID(for: game, secondaryInstance: secondaryInstance, isolatedRetry: isolatedRetry)
    if game == .starRail,
      let project = locateProjectRoot(),
      let plan = starRailDevelopmentPlan(project: project, executable: executable)
    {
      return plan
    }
    if game.baseGame == .starRail, let plan = try starRailManagedPlan(executable: executable, game: game) {
      return plan
    }

    let generic = try CustomGameLaunchPlan.make(
      gameID: wine118 ? "petitPlanet-wine118" : instanceID, executablePath: executable.path, storageRoot: storage,
      isolatedRoot: try wine118 ? WineOwner.planetWine118.checkedRoot(under: storage) : WineOwner.client(game).checkedRoot())
    guard let window = NativeGameWindowSupport.resolve(resourceURL: resourceURL) else { throw MiHoYoLaunchError.runtimeAssetsMissing }
    if game.baseGame == .petitPlanet {
      var environment = ProcessInfo.processInfo.environment
      environment["WINEPREFIX"] = generic.prefix.path
      environment["WINEDEBUG"] = "-all"
      if game.region == .china {
        environment["LANG"] = "zh_CN.UTF-8"
        environment["LC_ALL"] = "zh_CN.UTF-8"
      }
      if basicPlanetWindow || wine118 {
        // Both basic profiles use the Steam entry, without the native adapter.
        for name in ["DYLD_INSERT_LIBRARIES", "MGB_NATIVE_WINDOW", "MGB_NATIVE_WINDOW_TITLE",
          "MGB_NATIVE_FULLSCREEN", "MGB_TARGET_DISPLAY_UUID", "MGB_STARTUP_PIXEL_WIDTH", "MGB_STARTUP_PIXEL_HEIGHT"] {
          environment.removeValue(forKey: name)
        }
        return Self(game: game, wine: generic.wine, prefix: generic.prefix, executable: executable,
          arguments: ["C:\\windows\\system32\\steam.exe", generic.windowsExecutablePath,
            "-screen-fullscreen", "0"], environment: environment,
          diagnosticsDirectory: generic.diagnosticsDirectory, dispatchScript: nil, windowHelperArguments: nil,
          profileName: wine118 ? Self.wine118Profile : Self.basicPlanetProfile)
      }
      window.apply(to: &environment, game: game)
      let entry = game == .petitPlanet
        ? ["C:\\windows\\system32\\steam.exe", generic.windowsExecutablePath] : [executable.path]
      return Self(game: game, wine: generic.wine, prefix: generic.prefix, executable: executable,
        arguments: entry + ["-screen-fullscreen", "0"], environment: environment,
        diagnosticsDirectory: generic.diagnosticsDirectory, dispatchScript: nil, windowHelperArguments: window.arguments(for: game),
        profileName: game == .petitPlanet ? "petitplanet-cn-steam-native-window-r3" : "petitplanet-direct-native-window-r2")
    }
    let steam = "C:\\windows\\system32\\steam.exe"
    var environment = generic.environment
    Self.applyStartupCompatibility(for: game, to: &environment)
    window.apply(to: &environment, game: game)
    return Self(
      game: game,
      wine: generic.wine,
      prefix: generic.prefix,
      executable: executable,
      arguments: [steam, generic.windowsExecutablePath, "-screen-fullscreen", "0"],
      environment: environment,
      diagnosticsDirectory: generic.diagnosticsDirectory,
      dispatchScript: nil,
      windowHelperArguments: window.arguments(for: game),
      profileName: "crossover11-dxmt-steam-r1"
    )
  }

  private static func starRailManagedPlan(executable: URL, game: MiHoYoGame = .starRail) throws -> Self? {
    guard let assets = StarRailRuntimeAssets.resolve() else { return nil }
    let wine = try WineOwner.client(game).checkedRoot().appending(path: "wine/bin/wine")
    let prefix = GameRuntimePaths.userStorageRoot.appending(
      path: "Prefixes/starrail-\(game.region == .china ? "cn" : "global")-crossover11-dxmt-r1", directoryHint: .isDirectory)
    var environment: [String: String] = [:]
    let inherited = ProcessInfo.processInfo.environment
    for key in ["HOME", "LOGNAME", "PATH", "TMPDIR", "USER"] {
      environment[key] = inherited[key]
    }
    environment["WINEPREFIX"] = prefix.path
    environment["WINEMSYNC"] = "1"
    environment["DXMT_ENABLE_NVEXT"] = "1"
    environment["DXMT_CONFIG"] = "d3d11.preferredMaxFrameRate=60;"
    environment["GST_PLUGIN_FEATURE_RANK"] = "atdec:MAX,avdec_h264:MAX"
    environment["WINEDEBUG"] = "-all"
    environment["LANG"] = "zh_CN.UTF-8"
    environment["LC_ALL"] = "zh_CN.UTF-8"
    environment["MGB_NATIVE_WINDOW"] = "1"
    environment["MGB_NATIVE_WINDOW_TITLE"] = "Honkai: Star Rail"
    environment["DYLD_INSERT_LIBRARIES"] = assets.windowAdapter.path
    return Self(
      game: game,
      wine: wine,
      prefix: prefix,
      executable: executable,
      arguments: [
        "C:\\mgb-jadeite\\jadeite.exe", windowsPath(executable), "--",
        "-disable-gpu-skinning", "-screen-fullscreen", "0",
      ],
      environment: environment,
      diagnosticsDirectory: GameRuntimePaths.userStorageRoot.appending(
        path: "Diagnostics/\(game.region == .china ? "StarRail" : "StarRail-Global")", directoryHint: .isDirectory),
      dispatchScript: game.region == .china ? assets.dispatchScript : nil,
      windowHelperArguments: [windowsPath(assets.windowFlags), "Honkai: Star Rail", "--watch"],
      profileName: "hkrpg-managed-native-window-r1"
    )
  }

  private static func starRailDevelopmentPlan(project: URL, executable: URL) -> Self? {
    let experiment = project.appending(
      path: "LocalRuntimes/Experiments/hkrpg-dxmt-nv-20260905",
      directoryHint: .isDirectory)
    let adapter = project.appending(
      path: "LocalRuntimes/Experiments/native-window-adapter",
      directoryHint: .isDirectory)
    let wine = experiment.appending(path: "wine/bin/wine")
    let prefix = adapter.appending(path: "starrail-prefix", directoryHint: .isDirectory)
    let jadeite = prefix.appending(path: "drive_c/mgb-jadeite/jadeite.exe")
    let dylib = adapter.appending(path: "libMGBWindowAdapter.dylib")
    let helper = prefix.appending(path: "drive_c/window-flags.exe")
    let dispatch = experiment.appending(path: "temporary-dispatch-block.rb")
    guard [wine, jadeite, dylib, helper, dispatch].allSatisfy({
      FileManager.default.fileExists(atPath: $0.path)
    }) else { return nil }

    var environment: [String: String] = [:]
    let inherited = ProcessInfo.processInfo.environment
    for key in ["HOME", "LOGNAME", "PATH", "TMPDIR", "USER"] {
      environment[key] = inherited[key]
    }
    environment["WINEPREFIX"] = prefix.path
    environment["WINEMSYNC"] = "1"
    environment["DXMT_ENABLE_NVEXT"] = "1"
    environment["DXMT_CONFIG"] = "d3d11.preferredMaxFrameRate=60;"
    environment["GST_PLUGIN_FEATURE_RANK"] = "atdec:MAX,avdec_h264:MAX"
    environment["WINEDEBUG"] = "-all"
    environment["LANG"] = "zh_CN.UTF-8"
    environment["LC_ALL"] = "zh_CN.UTF-8"
    environment["MGB_NATIVE_WINDOW"] = "1"
    environment["MGB_NATIVE_WINDOW_TITLE"] = "Honkai: Star Rail"
    environment["DYLD_INSERT_LIBRARIES"] = dylib.path

    let windowsGame = windowsPath(executable)
    return Self(
      game: .starRail,
      wine: wine,
      prefix: prefix,
      executable: executable,
      arguments: [
        "C:\\mgb-jadeite\\jadeite.exe", windowsGame, "--", "-disable-gpu-skinning",
        "-screen-fullscreen", "0", "-screen-width", "3840", "-screen-height", "2160",
      ],
      environment: environment,
      diagnosticsDirectory: GameRuntimePaths.userStorageRoot.appending(
        path: "Diagnostics/StarRail", directoryHint: .isDirectory),
      dispatchScript: dispatch,
      windowHelperArguments: ["C:\\window-flags.exe", "Honkai: Star Rail", "--watch"],
      profileName: "hkrpg-dxmt-nv-jadeite-native-window-r1"
    )
  }

  private static func windowsPath(_ url: URL) -> String {
    "Z:" + url.path.replacingOccurrences(of: "/", with: "\\")
  }

  private static func locateProjectRoot() -> URL? {
    let candidates = [
      Bundle.main.bundleURL,
      URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true),
    ]
    for candidate in candidates {
      var cursor = candidate
      for _ in 0..<8 {
        if FileManager.default.fileExists(atPath: cursor.appending(path: "Package.swift").path) {
          return cursor
        }
        let parent = cursor.deletingLastPathComponent()
        guard parent.path != cursor.path else { break }
        cursor = parent
      }
    }
    return nil
  }
}

enum GameStartupReadiness {
  static func requiresFreshServer(for game: MiHoYoGame) -> Bool {
    game.baseGame == .zenlessZoneZero || game == .petitPlanet
  }

  static func waitForPrefixIdle(wineserver: URL, environment: [String: String], gameName: String = "游戏",
    timeout: Duration = .seconds(20)) async throws {
    try Task.checkCancellation()
    let waiter = Process()
    waiter.executableURL = wineserver
    waiter.arguments = ["-w"]
    waiter.environment = environment
    waiter.standardInput = FileHandle.nullDevice
    waiter.standardOutput = FileHandle.nullDevice
    waiter.standardError = FileHandle.nullDevice
    try waiter.run()
    // This is only the waiting client, never `wineserver -k` or another game's server.
    defer { if waiter.isRunning { waiter.terminate() } }
    let deadline = ContinuousClock.now.advanced(by: timeout)
    while waiter.isRunning {
      try Task.checkCancellation()
      guard ContinuousClock.now < deadline else {
        throw NSError(domain: "HoYoBridge.Startup", code: 1,
          userInfo: [NSLocalizedDescriptionKey: "\(gameName)运行环境仍被占用，请关闭残留的\(gameName)窗口后重试。其他游戏和下载不受影响。"])
      }
      try await Task.sleep(for: .milliseconds(100))
    }
    guard waiter.terminationStatus == 0 else {
      throw NSError(domain: "HoYoBridge.Startup", code: Int(waiter.terminationStatus),
        userInfo: [NSLocalizedDescriptionKey: "等待\(gameName)准备环境退出失败，请查看启动日志后重试。"])
    }
  }
}

struct StarRailRuntimeAssets {
  let jadeiteDirectory: URL
  let windowAdapter: URL
  let windowFlags: URL
  let dispatchScript: URL

  static func resolve(resourceURL: URL? = Bundle.main.resourceURL) -> Self? {
    guard let resourceURL else { return nil }
    let root = resourceURL.appending(path: "RuntimeAssets", directoryHint: .isDirectory)
    let assets = Self(
      jadeiteDirectory: root.appending(path: "Jadeite", directoryHint: .isDirectory),
      windowAdapter: root.appending(path: "libMGBWindowAdapter.dylib"),
      windowFlags: root.appending(path: "window-flags.exe"),
      dispatchScript: root.appending(path: "temporary-starrail-dispatch.rb")
    )
    let required = [
      assets.jadeiteDirectory.appending(path: "jadeite.exe"), assets.windowAdapter,
      assets.windowFlags, assets.dispatchScript,
    ]
    return required.allSatisfy { FileManager.default.fileExists(atPath: $0.path) } ? assets : nil
  }
}


enum MiHoYoLaunchError: LocalizedError {
  case unsupportedProfile
  case starRailProfileMissing
  case administratorAuthorizationCancelled
  case dispatchWindowUnavailable
  case cannotCreateLog
  case runtimeAssetsMissing
  case prefixPreparationFailed

  var errorDescription: String? {
    switch self {
    case .unsupportedProfile: "该游戏的启动配置不可用。"
    case .starRailProfileMissing: "星铁兼容组件不完整，请重新安装启动器。"
    case .administratorAuthorizationCancelled: "未完成星铁启动所需的系统验证。"
    case .dispatchWindowUnavailable: "星铁启动窗口未能安全建立，未修改游戏文件。"
    case .cannotCreateLog: "无法创建启动日志，请检查本地磁盘权限。"
    case .runtimeAssetsMissing: "启动器缺少已验证的 CrossOver / DXMT / Steam 运行组件。"
    case .prefixPreparationFailed: "星铁独立兼容环境准备失败，原游戏文件未修改。"
    }
  }
}

import Foundation
import Testing
@testable import BridgeStatus

struct PetitPlanetRetryTests {
#if DEBUG
  @Test(arguments: ["play", "both-fail", "login", "exit-five", "fixed"])
  @MainActor func oneClickRetriesAndRemembersOnlyPlayback(_ scenario: String) async throws {
    let fm = FileManager.default
    let suite = "PlanetAuto.\(UUID())"
    let prefs = try #require(UserDefaults(suiteName: suite))
    let root = fm.temporaryDirectory.resolvingSymlinksInPath().appending(path: suite)
    let game = root.appending(path: "Game")
    defer { prefs.removePersistentDomain(forName: suite); try? fm.removeItem(at: root) }
    try fm.createDirectory(at: game.appending(path: "PetitPlanet_Data"), withIntermediateDirectories: true)
    let exe = game.appending(path: "PetitPlanet.exe")
    try Data("test".utf8).write(to: exe)
    try Data("game_biz=hyg_cn\ngame_version=1.0.0".utf8).write(to: game.appending(path: "config.ini"))
    try #require(MiHoYoGame.petitPlanet.saveDirectory(game, defaults: prefs))
    prefs.set(false, forKey: LauncherPreferenceKeys.hideAfterLaunch)
    let previous = root.appending(path: "Prefixes/custom-petitPlanet-generic-dxmt-r1")
    try fm.createDirectory(at: previous, withIntermediateDirectories: true)
    try Data().write(to: previous.appending(path: "system.reg"))
    if scenario == "fixed" { prefs.set(WineRuntime.wine118.rawValue, forKey: WineRuntime.key(.petitPlanet)) }
    var attempts = [WineRuntime]()
    let available = WineRuntime.available(for: .petitPlanet)
    let alternate: WineRuntime = available.contains(.wine12) ? .wine12 : .wine118
    let makePlan: (URL, WineAttempt) -> MiHoYoLaunchPlan = { executable, attempt in
      attempts.append(attempt.runtime)
      let script: String
      if scenario == "exit-five" || scenario == "fixed" || attempts.count > available.count { script = "exit 5" }
      else if scenario == "play" && attempts.count > 2 { script = "exit 0" }
      else if attempt.runtime == .crossover || scenario == "both-fail" {
        script = "echo 'wine: Call from 0000 to unimplemented function test.dll.Func, aborting' >&2; exit 1"
      } else {
        let scene = scenario == "play" ? "游戏场景" : "登录场景"
        script = """
          for arg; do last="$arg"; done
          file=$(printf '%s' "$last" | /usr/bin/tr '\\\\' '/' | /usr/bin/cut -c3-)
          printf 'Initialize engine version:\\nGfxDevice: creating device\\nFPS reportting :\(scene)\\n' > "$file"
          /bin/sleep 13
          """
      }
      return MiHoYoLaunchPlan(game: .petitPlanet, wine: URL(fileURLWithPath: "/bin/sh"), prefix: root,
        executable: executable, arguments: ["-c", script, "fixture"], environment: [:],
        diagnosticsDirectory: root, dispatchScript: nil, windowHelperArguments: nil,
        profileName: attempt.runtime == .crossover ? "test" : "test-basic-r1")
    }
    let service = MiHoYoGameLaunchService(resourceURL: nil, defaults: prefs, clientStorage: root)
    service.testLaunchPlan = makePlan
    service.launch(.petitPlanet)
    let deadline = ContinuousClock.now + .seconds(25)
    while service.occupied && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(100)) }
    #expect(!service.occupied)
    let identity = WineHistory.identity(game: .petitPlanet, executable: exe)
    let record = WineHistory.load(.petitPlanet, identity: identity, defaults: prefs)
    if scenario == "both-fail" || scenario == "exit-five" {
      #expect(attempts.count == available.count && Set(attempts) == Set(available))
      #expect(record.order(.petitPlanet, baseline: .crossover).isEmpty)
    } else if scenario == "fixed" { #expect(attempts == [.wine118]) }
    else { #expect(attempts == [.crossover, alternate]) }
    let next = MiHoYoGameLaunchService(resourceURL: nil, defaults: prefs, clientStorage: root)
    #expect(record.preferred == (scenario == "play" ? alternate.rawValue : nil))
    if scenario == "login" { #expect(record.results[alternate.rawValue] == .login) }
    if scenario == "play" {
      next.testLaunchPlan = makePlan
      next.launch(.petitPlanet)
      for _ in 0..<50 where next.occupied { try await Task.sleep(for: .milliseconds(100)) }
      #expect(attempts == [.crossover, alternate, alternate])
    }
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_PLANET_WINE118"] != nil))
  @MainActor func isolatedWineRespectsExistingChoiceAndCanRestoreCrossOver() async throws {
    let env = ProcessInfo.processInfo.environment
    let fm = FileManager.default
    let temp = fm.temporaryDirectory.resolvingSymlinksInPath()
    let copy = URL(fileURLWithPath: try #require(env["MGB_TEST_PLANET_RETRY_COPY"])).resolvingSymlinksInPath()
    try #require(copy.path.hasPrefix(temp.path + "/"))
    try PetitPlanetReceipt.requireSupportedGame(at: copy)
    let resources = URL(fileURLWithPath: try #require(env["MGB_TEST_PLANET_APP_RESOURCES"]))
    let archive = URL(fileURLWithPath: try #require(env["MGB_TEST_PLANET_WINE118"]))
    let dxmt = URL(fileURLWithPath: try #require(env["MGB_TEST_PLANET_DXMT"]))
    let suite = "PlanetWine.\(UUID())"
    let prefs = try #require(UserDefaults(suiteName: suite))
    let storage = temp.appending(path: suite)
    try fm.createDirectory(at: storage, withIntermediateDirectories: false)
    var launcher = MiHoYoGameLaunchService(resourceURL: resources, defaults: prefs, clientStorage: storage)
    defer {
      prefs.removePersistentDomain(forName: suite)
      if !launcher.occupied { try? fm.removeItem(at: storage) }
    }
    try #require(MiHoYoGame.petitPlanet.saveDirectory(copy, defaults: prefs))
    prefs.set("1024x576", forKey: LauncherPreferenceKeys.resolution)
    prefs.set(false, forKey: LauncherPreferenceKeys.hideAfterLaunch)
    let installed = try RuntimeAssetInstaller.installBinaries(for: .planetWine118, wine: archive, dxmt: dxmt, under: storage)
    try #require(installed == WineOwner.planetWine118.directory(under: storage))
    let exe = copy.appending(path: "PetitPlanet.exe")
    prefs.set(try #require(PlanetWineSelection.fingerprint(exe)), forKey: PlanetWineSelection.preferenceKey)
    for pass in 1...3 {
      launcher = MiHoYoGameLaunchService(resourceURL: resources, defaults: prefs, clientStorage: storage)
      if pass == 3 { launcher.restorePlanetCrossOver() }
      launcher.capturePlanetTestLog = pass == 3
      launcher.launch(.petitPlanet)
      for _ in 0..<90 where launcher.state == .preparing { try await Task.sleep(for: .seconds(1)) }
      #expect(launcher.runningPlanetWine118 == (pass != 3))
      for _ in 0..<62 where launcher.state == .running { try await Task.sleep(for: .seconds(1)) }
      let log = launcher.latestLogURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
      let saved = prefs.string(forKey: PlanetWineSelection.preferenceKey)
      let unity = storage.appending(path: "Prefixes/custom-petitPlanet-generic-dxmt-r1/drive_c/planet-test.log")
      let trace = pass == 3 ? (try? String(contentsOf: unity, encoding: .utf8)) ?? "" : log
      let login = trace.contains(pass == 3 ? "登录场景" : "graphics,dispatch,http,login")
      print("WINE_TRIAL pass=\(pass) running=\(launcher.state == .running) saved=\(saved != nil) login=\(login)")
      #expect(launcher.state == .running && login && !trace.contains("Crash!!!") && !log.contains(",crash"))
      #expect(log.contains(pass == 3 ? "MGB_PREFIX mode=original" : "MGB_PREFIX mode=wine118"))
      #expect(saved == (pass == 3 ? nil : PlanetWineSelection.fingerprint(exe)))
      if launcher.occupied { launcher.stop() }
      for _ in 0..<60 where launcher.occupied { try await Task.sleep(for: .milliseconds(250)) }
      try #require(launcher.state == .ready)
    }
  }

  // Only an explicitly prepared, disposable game copy is eligible for this test.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_PLANET_RETRY_COPY"] != nil))
  @MainActor func normalLaunchAndRelaunchFromTestCopy() async throws {
    let env = ProcessInfo.processInfo.environment
    let fm = FileManager.default
    let copy = URL(fileURLWithPath: try #require(env["MGB_TEST_PLANET_RETRY_COPY"])).resolvingSymlinksInPath()
    let temp = fm.temporaryDirectory.resolvingSymlinksInPath()
    try #require(copy.path.hasPrefix(temp.path + "/"))
    let resources = URL(fileURLWithPath: try #require(env["MGB_TEST_PLANET_APP_RESOURCES"]))
    try PetitPlanetReceipt.requireSupportedGame(at: copy)
    let storage = temp.appending(path: "hoyobridge-retry-\(UUID())")
    let suite = "HoYoBridge.PlanetLaunch.\(UUID())"
    let prefs = try #require(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    try fm.createDirectory(at: storage, withIntermediateDirectories: false)
    var launcher = MiHoYoGameLaunchService(resourceURL: resources, defaults: prefs, clientStorage: storage)
    launcher.capturePlanetTestLog = true
    try #require(MiHoYoGame.petitPlanet.saveDirectory(copy, defaults: prefs))
    let manual = env["MGB_TEST_PLANET_MANUAL"] == "1"
    let basic = env["MGB_TEST_PLANET_BASIC"] == "1"
    try #require(!manual || !basic)
    prefs.set(manual || basic ? "1024x576" : "2304x1296", forKey: LauncherPreferenceKeys.resolution)
    prefs.set("windowed", forKey: LauncherPreferenceKeys.windowMode)
    prefs.set("disabled", forKey: LauncherPreferenceKeys.fpsUnlockMode)
    prefs.set(false, forKey: LauncherPreferenceKeys.hideAfterLaunch)
    func read(_ url: URL) -> String { String(decoding: (try? Data(contentsOf: url)) ?? Data(), as: UTF8.self) }
    func stop() async {
      if launcher.occupied { launcher.stop() }
      for _ in 0..<60 where launcher.occupied { try? await Task.sleep(for: .milliseconds(250)) }
    }
    defer { if !launcher.occupied { try? fm.removeItem(at: storage) } }
    let executable = copy.appending(path: "PetitPlanet.exe")
    for attempt in 1...(manual ? 4 : 3) {
      let useBasic = basic && attempt <= 2
      let retry = basic ? attempt == 2 : manual ? attempt != 4 : attempt == 3
      let prefix = storage.appending(path: "Prefixes/custom-petitPlanet\(retry ? "-retry" : "")-generic-dxmt-r1")
      let unity = prefix.appending(path: "drive_c/planet-test.log")
      if fm.fileExists(atPath: unity.path) { try fm.removeItem(at: unity) }
      if useBasic {
        let exit = try #require(PetitPlanetExit(game: .petitPlanet, secondaryInstance: false, state: .running,
          reason: .exit, status: 5, executable: executable, isolatedRetry: retry, elapsed: .seconds(17)))
        launcher.presentPlanetExitForTesting(exit)
        launcher.retryPetitPlanetInBasicWindow()
      } else if manual {
        switch attempt {
        case 1, 2:
          launcher.launchPetitPlanet(in: .backup, makeDefault: attempt == 2, expectedExecutable: executable)
        case 3:
          launcher = MiHoYoGameLaunchService(resourceURL: resources, defaults: prefs, clientStorage: storage)
          launcher.capturePlanetTestLog = true
          launcher.launch(.petitPlanet)
        default:
          launcher.launchPetitPlanet(in: .original, makeDefault: true, expectedExecutable: executable)
        }
      } else if retry {
        let exit = try #require(PetitPlanetExit(game: .petitPlanet, secondaryInstance: false, state: .running,
          reason: .exit, status: 5, executable: copy.appending(path: "PetitPlanet.exe"),
          isolatedRetry: false, elapsed: .seconds(17)))
        launcher.presentPlanetExitForTesting(exit)
        launcher.retryPetitPlanetInSeparateEnvironment()
      } else {
        launcher.launch(.petitPlanet)
      }
      for _ in 0..<90 where launcher.state == .preparing { try await Task.sleep(for: .seconds(1)) }
      let launchedAt = ContinuousClock.now
      let current: PetitPlanetEnvironment = retry ? .backup : .original
      #expect(launcher.currentPlanetEnvironment == current)
      for _ in 0..<70 where launcher.state == .running { try await Task.sleep(for: .seconds(1)) }
      let log = launcher.latestLogURL.map(read) ?? ""
      #expect(log.contains("MGB_PREFIX mode=" + (retry ? "retry" : "original")))
      let gameLog = read(unity)
      let bound = log.contains("MGB_WINDOW attached")
      let helper = log.contains("MGB_WINDOW helper_started_after_initialization")
      let stages = log.split(separator: "\n").filter { $0.hasPrefix("MGB_PLANET_STAGE observed=") }
      let login = useBasic ? stages.contains { $0.contains("login") } : gameLog.contains("登录场景")
      let crash = useBasic ? stages.contains { $0.contains("crash") } : gameLog.contains("Crash!!!")
      if useBasic { print("BASIC_RETRY \(stages.last ?? "no stages")") }
      print("PLANET_RETRY attempt=\(attempt) elapsed=\(launchedAt.duration(to: .now).components.seconds) running=\(launcher.state == .running) ready=\(launcher.state == .ready) exit5=\(launcher.petitPlanetExit != nil) window=\(bound) helper=\(helper) loginScene=\(login) crash=\(crash)")
      let running = launcher.state == .running
      let preferred: PetitPlanetEnvironment = manual && [2, 3].contains(attempt) ? .backup : .original
      #expect(launcher.defaultPlanetEnvironment == preferred)
      #expect(PetitPlanetEnvironment.preferred(in: prefs) == preferred)
      await stop()
      #expect(launcher.currentPlanetEnvironment == nil)
      if useBasic {
        #expect(log.contains(MiHoYoLaunchPlan.basicPlanetProfile) && log.contains("native_window=0 window_helper=0"))
        #expect(running && !bound && !helper && !crash)
      } else {
        #expect(running && bound && helper && !crash)
      }
      #expect(login)
      #expect(launcher.state == .ready)
      if launcher.state != .ready { break }
    }
  }
#endif

  @Test func stageSummaryOnlyContainsFixedMarkersAndDetectsSplitLines() throws {
    let trace = try #require(PlanetStartupTrace())
    let path = String(trace.windowsPath.dropFirst(2)).replacingOccurrences(of: "\\", with: "/")
    let url = URL(fileURLWithPath: path)
    try Data("private-data: GetFirstDis".utf8).write(to: url)
    let writer = try FileHandle(forWritingTo: url)
    defer { try? writer.close() }
    try writer.seekToEnd()
    #expect(trace.sample(final: false) == nil)
    #expect(!FileManager.default.fileExists(atPath: path))
    try writer.write(contentsOf: Data("patch\nHTTP interceptors initialized\n登录场景\n".utf8))
    #expect(trace.sample(final: true) == "MGB_PLANET_STAGE observed=dispatch,http,login\n")
    #expect(trace.sample(final: true) == nil)
    #expect(trace.trialResult(at: .seconds(55)) == .pending)
  }

  @Test func trialNeedsFreshSceneEvidenceAndCrashOverridesLogin() throws {
    let trace = try #require(PlanetStartupTrace())
    let path = String(trace.windowsPath.dropFirst(2)).replacingOccurrences(of: "\\", with: "/")
    let url = URL(fileURLWithPath: path)
    try Data("Initialize engine version:\nGfxDevice: creating device\nHTTP interceptors initialized\n登录场景\n".utf8).write(to: url)
    let writer = try FileHandle(forWritingTo: url)
    defer { try? writer.close() }
    try writer.seekToEnd()
    _ = trace.sample(final: false)
    #expect(trace.trialResult(at: .seconds(15)) == .pending)
    try writer.write(contentsOf: Data("FPS reportting :登录".utf8))
    _ = trace.sample(final: false)
    try writer.write(contentsOf: Data("场景\n".utf8))
    _ = trace.sample(final: false)
    #expect(trace.trialResult(at: .seconds(30)) == .pending)
    #expect(trace.trialResult(at: .seconds(39)) == .pending)
    #expect(trace.trialResult(at: .seconds(40)) == .pending)
    #expect(trace.reachedLogin)
    try writer.write(contentsOf: Data("FPS reportting :游戏场景\n".utf8))
    _ = trace.sample(final: false)
    #expect(trace.trialResult(at: .seconds(80)) == .pending)
    #expect(trace.trialResult(at: .seconds(89)) == .pending)
    #expect(trace.trialResult(at: .seconds(90)) == .playing)
    try writer.write(contentsOf: Data("Crash!!!".utf8))
    _ = trace.sample(final: true)
    #expect(trace.trialResult(at: .seconds(91)) == .crash)
  }

  @Test(arguments: WineRuntime.allCases)
  func automaticRetryHandlesEarlyFailureAndDoesNotRepeat(runtime: WineRuntime) throws {
    let first = WineAttempt(fingerprint: "test", runtime: runtime, remaining: WineRuntime.available(for: .petitPlanet))
    let log = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: log) }
    func next(_ attempt: WineAttempt, code: Int32 = 5, login: Bool = false,
      seconds: Int = 20, reason: Process.TerminationReason = .exit) -> WineAttempt? {
      WineAttempt.isEarlyFailure(status: code, reason: reason, elapsed: .seconds(seconds),
        reachedLogin: login, log: log) ? attempt.next() : nil
    }
    for line in ["HTTP timeout", "wine: version mismatch", "no space left on device"] {
      try Data(line.utf8).write(to: log)
      #expect(next(first) == nil)
    }
    try Data("MGB_PLANET_STAGE observed=unity,graphics,dispatch,http,crash".utf8).write(to: log)
    #expect(next(first) != nil)
    let error = "wine: Call from 0000 to unimplemented function test.dll.Func, aborting"
    try Data(error.utf8).write(to: log)
    #expect(next(first, code: 0) == nil)
    #expect(next(first, login: true) == nil)
    #expect(next(first, seconds: 90) == nil)
    #expect(next(first, code: SIGTERM, reason: .uncaughtSignal) == nil)
    let second = try #require(next(first))
    #expect(second.runtime != first.runtime && second.fingerprint == first.fingerprint)
    var last = second
    for _ in 0..<WineRuntime.allCases.count {
      guard let candidate = next(last) else { break }
      #expect(!last.previous.contains(candidate.runtime))
      last = candidate
    }
    #expect(next(last) == nil)
    try Data((error + "\nerr:module:import_dll missing").utf8).write(to: log)
    #expect(next(first) == nil)
  }

  @Test func rememberedWineIsBoundToClientVersionLocationAndSystem() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    func identity(_ folder: String, _ version: String, _ biz: String = "hyg_cn", _ os: Int = 26) throws -> String? {
      let dir = root.appending(path: folder)
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      try Data("game_biz=\(biz)\ngame_version=\(version)".utf8).write(to: dir.appending(path: "config.ini"))
      return PlanetWineSelection.fingerprint(dir.appending(path: "PetitPlanet.exe"),
        system: .init(majorVersion: os, minorVersion: 6, patchVersion: 2))
    }
    let key = try #require(try identity("one", "1.0.0"))
    #expect(try identity("one", "1.0.0") == key)
    #expect(try identity("two", "1.0.0") != key)
    #expect(try identity("one", "1.1.0") != key)
    #expect(try identity("one", "1.0.0", "hyg_cn", 27) != key)
    #expect(try identity("one", "1.0.0", "hyg_global") == nil)
    #expect(try identity("one", "unknown") == nil)
    #expect(WineOwner.planetWine118.directory(under: root) != WineOwner.client(.petitPlanet).directory(under: root))
    #expect(WineOwner.planetWine118.archive.sha256 != WineOwner.client(.petitPlanet).archive.sha256)
  }

  @Test @MainActor func failedWinePreparationRestoresPreviousChoiceWithoutRetrying() async throws {
    let fm = FileManager.default
    let suite = "PlanetRejected.\(UUID())"
    let prefs = try #require(UserDefaults(suiteName: suite))
    let root = fm.temporaryDirectory.resolvingSymlinksInPath().appending(path: suite)
    defer { prefs.removePersistentDomain(forName: suite); try? fm.removeItem(at: root) }
    let dir = root.appending(path: "Game")
    try fm.createDirectory(at: dir.appending(path: "PetitPlanet_Data"), withIntermediateDirectories: true)
    let exe = dir.appending(path: "PetitPlanet.exe")
    try Data("test".utf8).write(to: exe)
    try Data("game_biz=hyg_cn\ngame_version=1.0.0".utf8).write(to: dir.appending(path: "config.ini"))
    try #require(MiHoYoGame.petitPlanet.saveDirectory(dir, defaults: prefs))
    let key = try #require(PlanetWineSelection.fingerprint(exe))
    prefs.set(key, forKey: PlanetWineSelection.preferenceKey)
    prefs.set("backup", forKey: PetitPlanetEnvironment.preferenceKey)
    let target = WineOwner.planetWine118.directory(under: root)
    try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: target, withDestinationURL: dir)
    let service = MiHoYoGameLaunchService(resourceURL: nil, defaults: prefs, clientStorage: root)
    service.launch(.petitPlanet)
    for _ in 0..<150 where service.occupied { try await Task.sleep(for: .milliseconds(20)) }
    guard case .failed(let message) = service.state else { Issue.record("Unsafe profile accepted"); return }
    #expect(message.contains("运行环境") && message.contains("Wine 11.8"))
    #expect(service.rememberedPlanetWine == nil && prefs.object(forKey: PlanetWineSelection.preferenceKey) == nil)
    #expect(PetitPlanetEnvironment.preferred(in: prefs) == .backup)
    #expect(!fm.fileExists(atPath: root.appending(path: "Prefixes").path))
    #expect(try Data(contentsOf: exe) == Data("test".utf8))
  }

  @Test func basicWindowIsOptInAndOnlyForTheMainChinesePlanetClient() throws {
    let exe = URL(fileURLWithPath: "/unavailable/PetitPlanet.exe")
    for game in MiHoYoGame.allCases {
      for secondary in [true, false] where secondary || game != .petitPlanet {
        #expect(throws: MiHoYoLaunchError.unsupportedProfile) {
          try MiHoYoLaunchPlan.resolve(game: game, executable: exe, secondaryInstance: secondary, isolatedRetry: true, runtime: .wine118)
        }
        #expect(throws: MiHoYoLaunchError.unsupportedProfile) {
          try MiHoYoLaunchPlan.resolve(game: game, executable: exe, secondaryInstance: secondary, basicPlanetWindow: true)
        }
      }
    }
  }

  @Test func offersRetryOnlyAfterPrimaryChineseProcessReturnsFive() throws {
    let exe = URL(fileURLWithPath: "/example/private/PetitPlanet.exe")
    func exit(_ game: MiHoYoGame = .petitPlanet, secondary: Bool = false, state: GameLaunchState = .running,
      reason: Process.TerminationReason = .exit, status: Int32 = 5, retry: Bool = false) -> PetitPlanetExit? {
      PetitPlanetExit(game: game, secondaryInstance: secondary, state: state, reason: reason, status: status,
        executable: exe, isolatedRetry: retry, elapsed: .milliseconds(12_500))
    }
    for game in MiHoYoGame.allCases where game != .petitPlanet { #expect(exit(game) == nil) }
    #expect(exit(secondary: true) == nil)
    #expect(exit(state: .stopping) == nil)
    #expect(exit(state: .failed("停止超时")) == nil)
    #expect(exit(reason: .uncaughtSignal) == nil)
    #expect(exit(status: 0) == nil)
    #expect(exit(status: 1) == nil)
    let original = try #require(exit())
    let retry = try #require(exit(retry: true))
    #expect(original.executable == exe)
    #expect(original.message.contains("原环境"))
    #expect(retry.message.contains("备用环境"))
    #expect(original.environment.other == .backup)
    #expect(retry.environment.other == .original)
    for event in [original, retry] {
      #expect(event.message.contains("退出码 5"))
      #expect(event.message.contains("约 12 秒"))
      #expect(event.logLine.contains("status=5 elapsed_seconds=12"))
      #expect(!event.logLine.contains(exe.path))
    }
    #expect(original.logLine.contains("prefix=original"))
    #expect(retry.logLine.contains("prefix=retry"))
  }

  @Test @MainActor func manualSelectionRejectsStaleLocationAndNeverTouchesSecondaryDefaults() throws {
    let suite = "PlanetEnvironment.\(UUID())"
    let prefs = try #require(UserDefaults(suiteName: suite))
    let fm = FileManager.default
    let root = fm.temporaryDirectory.resolvingSymlinksInPath().appending(path: suite)
    defer { prefs.removePersistentDomain(forName: suite); try? fm.removeItem(at: root) }
    let dir = root.appending(path: "Game")
    try fm.createDirectory(at: dir.appending(path: "PetitPlanet_Data"), withIntermediateDirectories: true)
    try Data("test".utf8).write(to: dir.appending(path: "PetitPlanet.exe"))
    try Data("game_biz=hyg_cn\ngame_version=1.0.0".utf8).write(to: dir.appending(path: "config.ini"))
    try #require(MiHoYoGame.petitPlanet.saveDirectory(dir, defaults: prefs))
    let primary = MiHoYoGameLaunchService(resourceURL: nil, defaults: prefs, clientStorage: root)
    #expect(primary.defaultPlanetEnvironment == .original)
    primary.launchPetitPlanet(in: .backup, makeDefault: true, expectedExecutable: root.appending(path: "Old.exe"))
    guard case .unavailable(let message) = primary.state else { Issue.record("Stale path accepted"); return }
    #expect(message.contains("位置已改变"))
    #expect(prefs.object(forKey: PetitPlanetEnvironment.preferenceKey) == nil)
    prefs.set("backup", forKey: PetitPlanetEnvironment.preferenceKey)
    let fresh = MiHoYoGameLaunchService(resourceURL: nil, defaults: prefs, clientStorage: root)
    #expect(fresh.defaultPlanetEnvironment == .backup)
    let secondary = MiHoYoGameLaunchService(isSecondary: true, resourceURL: nil, defaults: prefs, clientStorage: root)
    secondary.launchPetitPlanet(in: .original, makeDefault: true, expectedExecutable: dir.appending(path: "PetitPlanet.exe"))
    #expect(secondary.state == .ready && secondary.currentPlanetEnvironment == nil)
    #expect(PetitPlanetEnvironment.preferred(in: prefs) == .backup)
    prefs.set("unknown", forKey: PetitPlanetEnvironment.preferenceKey)
    #expect(PetitPlanetEnvironment.preferred(in: prefs) == .original)
    #expect(!fm.fileExists(atPath: root.appending(path: "Prefixes").path))
  }

  @Test func retryReusesOnlyTheGameAndWineAndKeepsBothExistingPrefixesIntact() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let fm = FileManager.default
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let exe = root.appending(path: "PetitPlanet.exe")
    try Data().write(to: exe)
    func plan(secondary: Bool = false, retry: Bool = false) throws -> CustomGameLaunchPlan {
      let id = try MiHoYoLaunchPlan.instanceID(for: .petitPlanet, secondaryInstance: secondary, isolatedRetry: retry)
      return try CustomGameLaunchPlan.make(gameID: id, executablePath: exe.path, storageRoot: root,
        isolatedRoot: WineOwner.client(.petitPlanet).directory(under: root))
    }
    let primary = try plan()
    let secondary = try plan(secondary: true)
    let retry = try plan(retry: true)
    #expect(primary.prefix.lastPathComponent == "custom-petitPlanet-generic-dxmt-r1")
    #expect(secondary.prefix.lastPathComponent == "custom-petitPlanet-slot2-generic-dxmt-r1")
    #expect(Set([primary.prefix, secondary.prefix, retry.prefix]).count == 3)
    #expect(Set([primary.diagnosticsDirectory, secondary.diagnosticsDirectory, retry.diagnosticsDirectory]).count == 3)
    #expect(primary.wine == retry.wine)
    #expect(primary.executable == retry.executable)
    #expect(retry.environment["WINEPREFIX"] == retry.prefix.path)
    #expect(try plan(retry: true) == retry)
    #expect(try plan() == primary)

    // An existing alias into the player's environment must never be prepared or used as a retry.
    try fm.createDirectory(at: primary.prefix, withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: retry.prefix, withDestinationURL: primary.prefix)
    #expect(throws: RuntimePreflightFailure.self) { try CustomGamePrefixPreparer.prepare(retry) }
  }

  @Test func rejectsRetryOutsideTheChinesePrimarySlot() {
    for game in MiHoYoGame.allCases {
      for secondary in [true, false] where secondary || game != .petitPlanet {
        #expect(throws: MiHoYoLaunchError.self) {
          try MiHoYoLaunchPlan.instanceID(for: game, secondaryInstance: secondary, isolatedRetry: true)
        }
      }
    }
  }
}

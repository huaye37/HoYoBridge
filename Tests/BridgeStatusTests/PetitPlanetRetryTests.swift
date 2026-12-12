import Foundation
import Testing
@testable import BridgeStatus

struct PetitPlanetRetryTests {
#if DEBUG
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
    let launcher = MiHoYoGameLaunchService(resourceURL: resources, defaults: prefs, clientStorage: storage)
    launcher.capturePlanetTestLog = true
    try #require(MiHoYoGame.petitPlanet.saveDirectory(copy, defaults: prefs))
    prefs.set("2304x1296", forKey: LauncherPreferenceKeys.resolution)
    prefs.set(false, forKey: LauncherPreferenceKeys.hideAfterLaunch)
    func read(_ url: URL) -> String { String(decoding: (try? Data(contentsOf: url)) ?? Data(), as: UTF8.self) }
    func stop() async {
      if launcher.occupied { launcher.stop() }
      for _ in 0..<60 where launcher.occupied { try? await Task.sleep(for: .milliseconds(250)) }
    }
    defer { if !launcher.occupied { try? fm.removeItem(at: storage) } }
    for attempt in 1...3 {
      let retry = attempt == 3
      let prefix = storage.appending(path: "Prefixes/custom-petitPlanet\(retry ? "-retry" : "")-generic-dxmt-r1")
      let unity = prefix.appending(path: "drive_c/planet-test.log")
      if fm.fileExists(atPath: unity.path) { try fm.removeItem(at: unity) }
      if retry {
        let exit = try #require(PetitPlanetExit(game: .petitPlanet, secondaryInstance: false, state: .running,
          reason: .exit, status: 5, executable: copy.appending(path: "PetitPlanet.exe"),
          isolatedRetry: false, elapsed: .seconds(17)))
        launcher.presentPlanetExitForTesting(exit)
        launcher.retryPetitPlanetInSeparateEnvironment()
      } else {
        launcher.launch(.petitPlanet)
      }
      for _ in 0..<90 where launcher.state == .preparing { try await Task.sleep(for: .seconds(1)) }
      for _ in 0..<70 where launcher.state == .running { try await Task.sleep(for: .seconds(1)) }
      let log = launcher.latestLogURL.map(read) ?? ""
      #expect(log.contains("MGB_PREFIX mode=" + (retry ? "retry" : "original")))
      let gameLog = read(unity)
      let bound = log.contains("MGB_WINDOW attached")
      let helper = log.contains("MGB_WINDOW helper_started_after_initialization")
      let login = gameLog.contains("登录场景")
      let crash = gameLog.contains("Crash!!!")
      print("PLANET_RETRY attempt=\(attempt) running=\(launcher.state == .running) window=\(bound) helper=\(helper) loginScene=\(login) crash=\(crash)")
      let running = launcher.state == .running
      await stop()
      #expect(running && bound && helper && !crash)
      #expect(login)
      #expect(launcher.state == .ready)
      if !running || launcher.state != .ready { break }
    }
  }
#endif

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
    #expect(retry.message.contains("独立环境"))
    for event in [original, retry] {
      #expect(event.message.contains("退出码 5"))
      #expect(event.message.contains("约 12 秒"))
      #expect(event.logLine.contains("status=5 elapsed_seconds=12"))
      #expect(!event.logLine.contains(exe.path))
    }
    #expect(original.logLine.contains("prefix=original"))
    #expect(retry.logLine.contains("prefix=retry"))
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

import Foundation
import Testing
@testable import BridgeStatus

struct WineRuntimeTests {
  @Test(arguments: MiHoYoGame.allCases)
  func recommendationUsesOnlyThisClientAndItsAvailableBuilds(_ game: MiHoYoGame) throws {
    let suite = "Recommend.\(UUID())"
    let prefs = try #require(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    let available = WineRuntime.available(for: game)
    var record = WineHistory(identity: "A")
    let first = record.order(game, baseline: .crossover)
    #expect(first.first == .crossover && Set(first) == Set(available))
    record.record(.failed, runtime: .crossover)
    #expect(!record.order(game, baseline: .crossover).contains(.crossover))
    record.record(.playing, runtime: .wine118)
    record.record(.login, runtime: .wine118)
    record.save(game, defaults: prefs)
    let saved = WineHistory.load(game, identity: "A", defaults: prefs)
    #expect(saved.order(game, baseline: .crossover).first == .wine118)
    #expect(saved.results["wine118"] == .playing)
    #expect(WineHistory.load(game, identity: "B", defaults: prefs).results.isEmpty)
    for other in MiHoYoGame.allCases where other != game {
      #expect(WineHistory.load(other, identity: "A", defaults: prefs).results.isEmpty)
    }
    for runtime in available { record.record(.failed, runtime: runtime) }
    #expect(record.order(game, baseline: .crossover).isEmpty)
    #expect(WineAttempt(fingerprint: "A", runtime: .crossover, remaining: [.wine118], automatic: false).next() == nil)
  }

  @Test func rememberedPlanAndExplicitChoiceAreIndependent() throws {
    let suite = "RuntimeChoice.\(UUID())"
    let prefs = try #require(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    let game = MiHoYoGame.petitPlanet
    let choice = WineRuntime.wine12.supports(game) ? WineRuntime.wine12 : .wine118
    PlanetWineSelection.save(.init(fingerprint: "fixture", runtime: choice), in: prefs)
    prefs.set(WineRuntime.crossover.rawValue, forKey: WineRuntime.key(game))
    #expect(WineRuntime.fixed(for: game, defaults: prefs) == .crossover)
    #expect(PlanetWineSelection.remembered(in: prefs) == choice)
    prefs.set("", forKey: WineRuntime.key(game))
    #expect(WineRuntime.fixed(for: game, defaults: prefs) == nil)
    #expect(PlanetWineSelection.remembered(in: prefs) == choice)
    prefs.set(WineRuntime.wine12.rawValue, forKey: WineRuntime.key(.starRailGlobal))
    #expect(WineRuntime.fixed(for: .starRailGlobal, defaults: prefs) == nil)
    prefs.set("other", forKey: PlanetWineSelection.preferenceKey)
    #expect(PlanetWineSelection.remembered(in: prefs) == nil)
  }

  @Test func independentChoicesAndHosts() throws {
    let suite = "WineRuntime.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var folders = Set<String>(), instances = Set<String>()
    for game in MiHoYoGame.allCases {
      #expect(WineRuntime.fixed(for: game, defaults: defaults) == nil)
      let key = WineRuntime.key(game)
      defaults.set(WineRuntime.wine118.rawValue, forKey: key)
      for other in MiHoYoGame.allCases {
        #expect(WineRuntime.fixed(for: other, defaults: defaults) == (game == other ? .wine118 : nil))
      }
      defaults.set("", forKey: key)
      #expect(WineRuntime.fixed(for: game, defaults: defaults) == nil)
      for profile in WineRuntime.allCases {
        let root = WineOwner.client(game, profile).directory(under: URL(fileURLWithPath: "/example"))
        #expect(folders.insert(root.path).inserted)
        #expect(instances.insert(profile.instance(game.rawValue)).inserted)
        if SecondaryClientCopy.supports(game) {
          #expect(instances.insert(profile.instance(game.rawValue + "-slot2")).inserted)
        }
        for minor in [3,4] {
          let os = OperatingSystemVersion(majorVersion: 26, minorVersion: minor, patchVersion: 0)
          #expect(profile.supports(game, os: os) == (!profile.isARM || (minor == 4 && game.baseGame != .starRail)))
        }
      }
    }
    #expect(WineOwner.client(.petitPlanet, .wine118) == .planetWine118)
    #expect(WineRuntime.wine118.instance("petitPlanet") == "petitPlanet-wine118")
    #expect(WineOwner.installer(.china).runtime == .crossover)
    #expect(WineOwner.installer(.global).runtime == .crossover)
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_ARM_RUNTIME_ROOT"] != nil))
  @MainActor func isolatedARMRuntimeLaunch() async throws {
    let fm = FileManager.default
    let path = try #require(ProcessInfo.processInfo.environment["MGB_TEST_ARM_RUNTIME_ROOT"])
    let root = URL(fileURLWithPath: path).resolvingSymlinksInPath()
    try #require(root.deletingLastPathComponent().path == fm.temporaryDirectory.resolvingSymlinksInPath().path &&
      root.lastPathComponent.hasPrefix("hb-wines."))
    let copy = root.appending(path: "Planet")
    try PetitPlanetReceipt.requireSupportedGame(at: copy)
    let suite = "WineLaunch.\(UUID())"
    let prefs = try #require(UserDefaults(suiteName: suite))
    let storage = root.appending(path: suite)
    let resources = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MGB_TEST_PLANET_APP_RESOURCES"]))
    try fm.createDirectory(at: storage, withIntermediateDirectories: false)
    defer { prefs.removePersistentDomain(forName: suite) }
    let game = MiHoYoGame.petitPlanet
    try #require(game.saveDirectory(copy, defaults: prefs))
    prefs.set(false, forKey: LauncherPreferenceKeys.hideAfterLaunch)
    prefs.set("1024x576", forKey: LauncherPreferenceKeys.resolution)
    for runtime in [WineRuntime.wine12, .wine1122] {
      let owner = WineOwner.client(game, runtime)
      _ = try RuntimeAssetInstaller.installBinaries(for: owner, wine: root.appending(path: runtime.archive.name),
        dxmt: root.appending(path: runtime.dxmt.name), under: storage)
      let launcher = MiHoYoGameLaunchService(resourceURL: resources, defaults: prefs, clientStorage: storage)
      if runtime == .wine12 {
        let old = storage.appending(path: "Prefixes/custom-petitPlanet-generic-dxmt-r1")
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        try Data().write(to: old.appending(path: "system.reg"))
        launcher.testLaunchPlan = { exe, attempt in
          guard attempt.runtime == .crossover else { return nil }
          return MiHoYoLaunchPlan(game: game, wine: URL(fileURLWithPath: "/bin/sh"), prefix: old,
            executable: exe, arguments: ["-c", "exit 5"], environment: [:], diagnosticsDirectory: storage,
            dispatchScript: nil, windowHelperArguments: nil, profileName: "simulated-early-exit")
        }
      } else { prefs.set(runtime.rawValue, forKey: WineRuntime.key(game)) }
      launcher.launch(game)
      for _ in 0..<120 where launcher.occupied && (launcher.selectedRuntime != runtime || launcher.state == .preparing) {
        try await Task.sleep(for: .seconds(1))
      }
      #expect(launcher.selectedRuntime == runtime)
      for _ in 0..<55 where launcher.state == .running { try await Task.sleep(for: .seconds(1)) }
      let log = launcher.latestLogURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
      let login = log.contains("http,login")
      print("ARM_LIVE \(runtime.rawValue) state=\(launcher.state) login=\(login)")
      #expect(launcher.state == .running && login && !log.contains(",crash"))
      #expect(log.contains("wine=\(runtime.rawValue) dxmt=0.81"))
      #expect(log.contains("automatic_retry=1") == (runtime == .wine12))
      let key = WineHistory.identity(game: game, executable: copy.appending(path: "PetitPlanet.exe"))
      let result = WineHistory.load(game, identity: key, defaults: prefs)
      #expect(result.results[runtime.rawValue] == .login)
      #expect(result.results[WineRuntime.crossover.rawValue] == .failed)
      #expect(result.preferred == nil)
      #expect(launcher.rememberedPlanetWine == nil)
      if launcher.occupied { launcher.stop() }
      for _ in 0..<80 where launcher.occupied { try await Task.sleep(for: .milliseconds(250)) }
      try #require(launcher.state == .ready)
      let bin = owner.directory(under: storage).appending(path: "wine/bin/wine")
      try fm.removeItem(at: bin)
      try fm.createSymbolicLink(at: bin, withDestinationURL: URL(fileURLWithPath: "/usr/bin/true"))
      #expect(throws: RuntimePreflightFailure.self) { try owner.checkedRoot(under: storage) }
    }
  }
}

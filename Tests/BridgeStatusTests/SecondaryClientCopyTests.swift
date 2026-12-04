import Foundation
import Testing
@testable import BridgeStatus

struct SecondaryClientCopyTests {
  @Test func alternateRuntimeOnlyHandlesAnIsolatedDXMTMismatch() {
    #expect(GameRuntimePaths.onlyDXMTMismatch([.init(component: .wine, status: .digestVerified),
      .init(component: .dxmt, status: .mismatch)]))
    for issue in [RuntimeComponentCheck(component: .receipt, status: .mismatch), .init(component: .steam, status: .missing),
      .init(component: .prefix, status: .invalidPath), .init(component: .wine, status: .wrongArchitecture)] {
      #expect(!GameRuntimePaths.onlyDXMTMismatch([.init(component: .dxmt, status: .mismatch), issue]))
    }
    #expect(!GameRuntimePaths.onlyDXMTMismatch([.init(component: .dxmt, status: .invalidPath)]))
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_GENSHIN_EXISTING_PREFIX"] != nil))
  func confirmsExistingPlayerPrefixWithVerifiedSeparateBinaries() async throws {
    let safe = try await IsolatedWine.shared.prepare(.client(.genshin))
    let source = try #require(ProcessInfo.processInfo.environment["MGB_TEST_GENSHIN_EXISTING_PREFIX"])
    let plan = try GameRuntimePaths.resolve(configuredGameRoot: URL(fileURLWithPath: source))
    #expect(plan.runtimeRoot == safe && plan.prefix == GameRuntimePaths.userPrefix)
    #expect(plan.gameExecutable.lastPathComponent == "YuanShen.exe")
  }
  // End-to-end entry uses temporary preferences and prefixes, never the player's registration.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_SLOT_PAIR_SOURCE"] != nil))
  @MainActor func launchesManagedPairAndStopsTheIntendedSlot() async throws {
    let env = ProcessInfo.processInfo.environment
    let game = try #require(MiHoYoGame(rawValue: env["MGB_TEST_SLOT_PAIR_GAME"] ?? ""))
    guard game != .genshin, SecondaryClientCopy.supports(game) else { throw SecondaryClientCopy.Failure("此独立测试不接管原神专用主实例。") }
    let dir = URL(fileURLWithPath: try #require(env["MGB_TEST_SLOT_PAIR_SOURCE"])).resolvingSymlinksInPath()
    let resources = URL(fileURLWithPath: try #require(env["MGB_TEST_SLOT_PAIR_RESOURCES"]))
    let store = FileManager.default.temporaryDirectory.appending(path: "hoyobridge-managed-pair-\(UUID())").resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at: store, withIntermediateDirectories: false)
    let suite = "HoYoBridge.PairTest.\(UUID())", prefs = try #require(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    let primary = MiHoYoGameLaunchService(resourceURL: resources, defaults: prefs, clientStorage: store)
    let second = MiHoYoGameLaunchService(isSecondary: true, resourceURL: resources, defaults: prefs, clientStorage: store)
    #expect(game.saveDirectory(dir, defaults: prefs))
    func attached(_ service: MiHoYoGameLaunchService) -> Bool {
      guard service.state == .running, let log = service.latestLogURL else { return false }
      return (try? String(contentsOf: log, encoding: .utf8))?.contains("MGB_WINDOW attached;") == true
    }
    for service in [primary, second] {
      service.launch(game)
      for _ in 0..<180 {
        if attached(service) || !service.occupied { break }
        try await Task.sleep(for: .seconds(1))
      }
      #expect(attached(service), Comment(rawValue: "\(game.rawValue): \(service.state)"))
      if !attached(service) { break }
    }
    #expect(attached(primary) && attached(second))
    if second.occupied { second.stop() }
    for _ in 0..<50 where second.occupied { try await Task.sleep(for: .milliseconds(300)) }
    #expect(second.state == .ready && attached(primary))
    if primary.occupied { primary.stop() }
    for _ in 0..<50 where primary.occupied { try await Task.sleep(for: .milliseconds(300)) }
    #expect(primary.state == .ready)
    if !primary.occupied && !second.occupied { try FileManager.default.removeItem(at: store) }
  }
  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_SECOND_COPY_SOURCE"] != nil))
  func copiesRealOfficialInventoryWhenExplicitlyRequested() throws {
    let env = ProcessInfo.processInfo.environment
    let source = URL(fileURLWithPath: try #require(env["MGB_TEST_SECOND_COPY_SOURCE"]))
    let game = try #require(MiHoYoGame(rawValue: env["MGB_TEST_SECOND_COPY_GAME"] ?? ""))
    let storage = URL(fileURLWithPath: try #require(env["MGB_TEST_SECOND_COPY_STORAGE"]))
    let exe = try SecondaryClientCopy.prepare(source: source, game: game, storage: storage)
    #expect(game.executableNames.contains(exe.lastPathComponent))
    #expect(exe.path.hasPrefix(storage.path + "/"))
  }

  @Test func manifestCopyIsClientSpecificAndRejectsMissingFilesAndLinks() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let fm = FileManager.default
    defer { try? fm.removeItem(at: root) }
    let source = root.appending(path: "main"), storage = root.appending(path: "app")
    try fm.createDirectory(at: source.appending(path: "BH3_Data"), withIntermediateDirectories: true)
    func write(_ name: String, _ text: String) throws { try Data(text.utf8).write(to: source.appending(path: name)) }
    let config = "game_version=9.2.0\nchannel=1\nsub_channel=1\ncps=hyp_mihoyo\nuapc={\"bh3_cn\":{\"uapc\":\"\"},\"hyp\":{\"uapc\":\"\"}}"
    try write("config.ini", config)
    try write("BH3.exe", "exe")
    try write("BH3_Data/assets", "x")
    try write("BH3_Data/private", "private")
    let ok = "{\"remoteName\":\"BH3.exe\",\"fileSize\":3}\n{\"remoteName\":\"BH3_Data/assets\",\"fileSize\":1}"
    for bad in ["../outside","BH3_Data/missing","BH3_Data/link"] {
      if bad.hasSuffix("/link") { try fm.createSymbolicLink(at: source.appending(path: bad), withDestinationURL: source.appending(path: "BH3_Data/assets")) }
      try write("pkg_version", ok + "\n{\"remoteName\":\"\(bad)\",\"fileSize\":1}")
      #expect(throws: SecondaryClientCopy.Failure.self) { try SecondaryClientCopy.prepare(source: source, game: .honkaiImpact3, storage: storage) }
    }
    try write("pkg_version", ok)
    #expect(throws: SecondaryClientCopy.Failure.self) { try SecondaryClientCopy.prepare(source: source, game: .genshin, storage: storage) }
    let copy = try SecondaryClientCopy.prepare(source: source, game: .honkaiImpact3, storage: storage)
    #expect(copy.lastPathComponent == "BH3.exe")
    #expect(!fm.fileExists(atPath: copy.deletingLastPathComponent().appending(path: "BH3_Data/private").path))
  }

  @Test func honkaiPackageMarkerMustAgreeWithExplicitRegion() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appending(path: UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: dir) }
    let config = "game_version=9.1.0\nchannel=1\nsub_channel=0\ncps=hyp_hoyoverse\nuapc={\"hyp\":{},\"bh3_global\":{\"uapc\":\"\"}}"
    try Data(config.utf8).write(to: dir.appending(path: "config.ini"))
    let marker = dir.appending(path: "pkg_area_name")
    try Data("glb_official".utf8).write(to: marker)
    guard case .value(let parsed) = GameClientConfiguration.read(at: dir) else { Issue.record("Missing official package"); return }
    #expect(parsed.biz == "bh3_global" && parsed.package == "glb_official")
    try Data((config + "\npackage=another_package").utf8).write(to: dir.appending(path: "config.ini"))
    guard case .invalid = GameClientConfiguration.read(at: dir) else { Issue.record("Conflicting packages accepted"); return }
  }
  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_SECOND_PLANET_RESOURCES"] != nil))
  @MainActor func startsAndStopsOnlyTheSecondClient() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["MGB_TEST_SECOND_PLANET_RESOURCES"])
    let launcher = MiHoYoGameLaunchService(isSecondary: true, resourceURL: URL(fileURLWithPath: path))
    launcher.launch(.petitPlanet)
    var attached = false
    for _ in 0..<120 {
      if case .failed = launcher.state { break }
      if case .unavailable = launcher.state { break }
      if launcher.state == .running, let log = launcher.latestLogURL,
        (try? String(contentsOf: log, encoding: .utf8))?.contains("MGB_WINDOW attached;") == true {
        attached = true; break
      }
      try await Task.sleep(for: .seconds(1))
    }
    #expect(attached, Comment(rawValue: "Second window state: \(launcher.state)"))
    if launcher.occupied { launcher.stop() }
    for _ in 0..<40 where launcher.occupied { try await Task.sleep(for: .milliseconds(500)) }
    #expect(launcher.state == .ready)
  }

  @Test func createsIndependentPayloadWithoutPrivateStateAndRefreshesOnVersionChange() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let source = root.appending(path: "main"), data = source.appending(path: "PetitPlanet_Data")
    for name in ["SDKCaches", "webCaches", "Persistent/PhotoTempAlbum", "Persistent/AudioAssets"] {
      let dir = data.appending(path: name)
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      try Data([1]).write(to: dir.appending(path: "sample"))
    }
    let original = source.appending(path: "PetitPlanet.exe"), storage = root.appending(path: "storage")
    try Data([1,2]).write(to: original)
    func config(_ v: String) throws { try Data("game_biz=hyg_cn\ngame_version=\(v)".utf8).write(to: source.appending(path: "config.ini")) }
    try config("1.0.0")
    let copy = try SecondaryClientCopy.prepare(source: source, storage: storage)
    let copiedData = copy.deletingLastPathComponent().appending(path: "PetitPlanet_Data")
    for name in ["SDKCaches", "webCaches", "Persistent/PhotoTempAlbum"] {
      #expect(!fm.fileExists(atPath: copiedData.appending(path: name).path))
    }
    #expect(fm.fileExists(atPath: copiedData.appending(path: "Persistent/AudioAssets/sample").path))
    try Data([3]).write(to: copy)
    #expect(try Data(contentsOf: original) == Data([1,2]))
    #expect(try SecondaryClientCopy.prepare(source: source, storage: storage) == copy)
    try config("1.0.1")
    #expect(try SecondaryClientCopy.prepare(source: source, storage: storage) != copy)
    try config("../bad")
    #expect(throws: SecondaryClientCopy.Failure.self) { try SecondaryClientCopy.prepare(source: source, storage: storage) }
  }
}

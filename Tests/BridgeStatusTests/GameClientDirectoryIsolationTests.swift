import Darwin
import Foundation
import Testing
@testable import BridgeStatus

@Suite("客户端目录与身份隔离（离线）")
struct GameClientDirectoryIsolationTests {
  private struct Fixture {
    let suite = "DirectoryIsolation.\(UUID())"
    let root = FileManager.default.temporaryDirectory.appending(path: "mgb-isolation-\(UUID())", directoryHint: .isDirectory)
    let defaults: UserDefaults

    init() throws {
      defaults = try #require(UserDefaults(suiteName: suite))
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }
    func close() {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: root)
    }
    func makeGame(_ game: MiHoYoGame, title: String = "Installation", config: Data? = nil) throws -> URL {
      let directory = root.appending(path: title, directoryHint: .isDirectory)
      let exe = game.executableNames[0]
      try FileManager.default.createDirectory(at: directory.appending(path: String(exe.dropLast(4)) + "_Data"), withIntermediateDirectories: true)
      try Data("exe".utf8).write(to: directory.appending(path: exe))
      if let config { try config.write(to: directory.appending(path: "config.ini")) }
      return directory
    }
  }

  @Test func planetOfficialDirectoryIsRecognizedWithoutARunningInstaller() throws {
    let f = try Fixture(); defer { f.close() }
    let config = "[General]\r\ngame_version=1.0.0\r\nchannel=1\r\nsub_channel=1\r\ncps=hyp_mihoyo\r\nuapc={\"hyg_cn\":{\"uapc\":\"\"},\"hyp\":{\"uapc\":\"\"}}\r\n"
    let dir = try f.makeGame(.petitPlanet, config: Data(config.utf8))
    #expect(try GameStorageManager.recognizeForImport(dir, game: .petitPlanet, defaults: f.defaults).path == dir.path)
    #expect(throws: GameStorageError.self) { try GameStorageManager.recognizeForImport(dir, game: .petitPlanetGlobal, defaults: f.defaults) }
    for bad in [config.replacingOccurrences(of: "channel=1", with: "channel=14"),
      config + "game_biz=hyg_global\n", config.replacingOccurrences(of: "\"hyp\":", with: "\"hyg_global\":{},\"hyp\":")] {
      try Data(bad.utf8).write(to: dir.appending(path: "config.ini"))
      #expect(throws: GameStorageError.self) { try GameStorageManager.recognizeForImport(dir, game: .petitPlanet, defaults: f.defaults) }
    }
  }

  @Test func catalogContainsAllClientIdentitiesButNoUnverifiedProfiles() throws {
    let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: project.appending(path: "Catalogs/development-catalog.json"))) as? [String: Any])
    let advertised = try #require(json["games"] as? [[String: String]])
    let contracts: [(MiHoYoGame, String, String, String, String)] = [
      (.genshin, "genshin-cn", "CN", "hk4e_cn", ""), (.genshinGlobal, "genshin-global", "GLOBAL", "hk4e_global", ""),
      (.starRail, "starrail-cn", "CN", "hkrpg_cn", ""), (.starRailGlobal, "starrail-global", "GLOBAL", "hkrpg_global", ""),
      (.zenlessZoneZero, "zzz-cn", "CN", "nap_cn", ""), (.zenlessZoneZeroGlobal, "zzz-global", "GLOBAL", "nap_global", ""),
      (.honkaiImpact3, "honkai3-cn", "CN", "bh3_cn", ""),
      (.honkaiImpact3Global, "honkai3-global", "GLOBAL-EU-US", "bh3_global", "glb_official"),
      (.petitPlanet, "petitplanet-cn", "CN", "hyg_cn", ""),
      (.petitPlanetGlobal, "petitplanet-global", "GLOBAL", "hyg_global", ""),
    ]
    #expect(advertised.count == contracts.count)
    #expect(Set(contracts.map { $0.0 }) == Set(MiHoYoGame.allCases))
    for (client, id, region, biz, package) in contracts {
      #expect(advertised.filter { $0["id"] == id && $0["region"] == region }.count == 1)
      #expect(client.officialBiz == biz)
      #expect(client.officialPackage == package)
    }
    #expect((json["profiles"] as? [Any])?.isEmpty == true)
  }

  @Test(arguments: MiHoYoGame.allCases)
  func configAndInstallationPairIdentifyOnlyTheIntendedClient(_ game: MiHoYoGame) throws {
    let f = try Fixture(); defer { f.close() }
    let config = "\u{feff}[General]\r\n GAME_BIZ = \(game.officialBiz) \r\n game_version = 1.2.3 \r\npackage = \(game.officialPackage)\r\n"
    let dir = try f.makeGame(game, config: Data(config.utf8))
    #expect(try GameStorageManager.recognizeForImport(dir, game: game, defaults: f.defaults).path == dir.path)
    #expect(game.saveDirectory(dir, defaults: f.defaults))
    #expect(try game.launchExecutable(defaults: f.defaults).lastPathComponent == game.executableNames[0])
    let other = game.client(in: game.region == .china ? .global : .china)
    #expect(throws: GameStorageError.self) { try GameStorageManager.recognizeForImport(dir, game: other, defaults: f.defaults) }
    #expect(!other.saveDirectory(dir, defaults: f.defaults))
    f.defaults.set(dir.path, forKey: other.installationDirectoryKey) // corrupt pre-existing record
    #expect(throws: GameStorageError.self) { try other.launchExecutable(defaults: f.defaults) }
    #expect(throws: GameStorageError.self) { try game.launchExecutable(defaults: f.defaults) }
    #expect(try Data(contentsOf: dir.appending(path: "config.ini")) == Data(config.utf8))
  }

  @Test(arguments: MiHoYoGame.allCases)
  func firstImportCannotGuessASharedExecutableOrHI3Distribution(_ game: MiHoYoGame) throws {
    let f = try Fixture(); defer { f.close() }
    let dir = try f.makeGame(game)
    if game.baseGame == .genshin {
      #expect(try GameStorageManager.recognizeForImport(dir, game: game, defaults: f.defaults).path == dir.path)
    } else {
      #expect(throws: GameStorageError.self) { try GameStorageManager.recognizeForImport(dir, game: game, defaults: f.defaults) }
    }
    if game == .honkaiImpact3Global {
      let config = dir.appending(path: "config.ini")
      try Data("game_biz=bh3_global\n".utf8).write(to: config)
      #expect(throws: GameStorageError.self) { try GameStorageManager.recognizeForImport(dir, game: game, defaults: f.defaults) }
      try Data("game_biz=bh3_global\npackage=sea_official\n".utf8).write(to: config)
      #expect(throws: GameStorageError.self) { try GameStorageManager.recognize(dir, game: game, locations: []) }
    }
  }

  @Test(arguments: ["game_biz=hkrpg_cn\ngame_biz=hkrpg_global", "game_biz=",
    " GAME_BIZ = hkrpg_global ", "game_biz=hkrpg_cn\ngame_package=\npackage=other",
    "game_biz=hkrpg_cn\0", "game_biz"])
  func malformedOrForeignConfigRefusesRatherThanOverriding(_ text: String) throws {
    let f = try Fixture(); defer { f.close() }
    let dir = try f.makeGame(.starRail, config: Data(text.utf8))
    #expect(GameClientDirectoryPolicy.issue(for: dir, client: .starRail, locations: []) != nil)
  }

  @Test func unreadableConfigTypesAreNeverFollowedOrParsedAsEmpty() throws {
    let f = try Fixture(); defer { f.close() }
    let target = try f.makeGame(.starRail)
    let config = target.appending(path: "config.ini")
    let external = f.root.appending(path: "foreign")
    try Data("game_biz=hkrpg_cn\n".utf8).write(to: external)
    for bytes in [Data([0xff, 0xfe, 0x81]), Data(repeating: 0x20, count: 65_537)] {
      try bytes.write(to: config)
      #expect(GameClientDirectoryPolicy.issue(for: target, client: .starRail, locations: []) != nil)
    }
    try FileManager.default.removeItem(at: config)
    for dest in [external, f.root.appending(path: "missing")] {
      try FileManager.default.createSymbolicLink(at: config, withDestinationURL: dest)
      #expect(GameClientDirectoryPolicy.issue(for: target, client: .starRail, locations: []) != nil)
      try FileManager.default.removeItem(at: config)
    }
    #expect(mkfifo(config.path, 0o600) == 0)
    #expect(GameClientDirectoryPolicy.issue(for: target, client: .starRail, locations: []) != nil)
  }

  @Test(arguments: ["relative/path", "", "/Users/test/Games/CN/../Global", "/Users/test/Games/CN\\alt",
    "/Users/test/Games/A:B", "/Users/test/Games/CN.", "/Users/test/Games/CN ", "//remote/folder/Game", "/Users/test/Games/CN\0suffix"])
  func invalidDefaultsDoNotResolveAgainstWorkingDirectory(_ path: String) throws {
    let f = try Fixture(); defer { f.close() }
    let game = MiHoYoGame.genshinGlobal
    #expect(GameClientDirectoryPolicy.recordedDirectory(path) == nil)
    f.defaults.set(path, forKey: game.installationDirectoryKey)
    #expect(game.configuredDirectory(defaults: f.defaults) == nil)
    #expect(throws: GameStorageError.self) { try game.launchExecutable(defaults: f.defaults) }
    f.defaults.set(path, forKey: "games.\(game.rawValue).pendingInstall")
    #expect(GameClientDirectoryPolicy.cleanupTarget(client: game, defaults: f.defaults) == nil)
  }

  @Test func dirnameAliasesAndPhysicalAncestorsAreProtectedInBothDirections() throws {
    let f = try Fixture(); defer { f.close() }
    let physical = f.root.appending(path: "Owned")
    let child = physical.appending(path: "existing")
    try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
    let link = f.root.appending(path: "link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: child)
    let dangling = f.root.appending(path: "dangling")
    try FileManager.default.createSymbolicLink(at: dangling, withDestinationURL: f.root.appending(path: "never-created"))
    let other = [GameClientLocation(client: .starRail, directory: link.appending(path: "absent"))]
    func issue(_ dir: URL) -> String? { GameClientDirectoryPolicy.issue(for: dir, client: .starRailGlobal, locations: other) }
    for dir in [physical, child, child.appending(path: "ABSENT"), child.appending(path: "absent/extra"),
      link.appending(path: "unused"), dangling.appending(path: "new/deep")] { #expect(issue(dir) != nil) }
    #expect(issue(child.appending(path: "absent-but-different")) == nil)
    #expect(issue(f.root.appending(path: "Owned-2")) == nil)
    #expect(issue(f.root.appending(path: "Owned/../elsewhere")) != nil)
  }

  @Test(arguments: ["pendingInstall", "pendingUninstall", "migrationSource", "migrationCopy",
    "migrationDestination", "migrationPartial", "migrationPartialSource"])
  func unfinishedWorkStillReservesItsEntireDirectory(_ key: String) throws {
    let f = try Fixture(); defer { f.close() }
    let other = f.root.appending(path: "Reserved")
    f.defaults.set(other.path, forKey: "games.starRail.\(key)")
    let known = GameClientDirectoryPolicy.locations(defaults: f.defaults)
    for path in [other, f.root, other.appending(path: "subfolder")] {
      #expect(GameClientDirectoryPolicy.issue(for: path, client: .starRailGlobal, locations: known) != nil)
    }
    #expect(GameClientDirectoryPolicy.issue(for: MiHoYoGame.starRail.defaultDirectory, client: .starRailGlobal, locations: known) != nil)
  }

  @Test func linkedExecutableOrDataDirectoryIsNotAnInstallation() throws {
    let f = try Fixture(); defer { f.close() }
    let game = MiHoYoGame.genshin
    let target = try f.makeGame(game)
    let other = try f.makeGame(.genshin, title: "Other")
    for name in ["YuanShen_Data", "YuanShen.exe"] {
      let file = target.appending(path: name), real = other.appending(path: name)
      try FileManager.default.removeItem(at: file)
      try FileManager.default.createSymbolicLink(at: file, withDestinationURL: real)
      #expect(throws: GameStorageError.self) { try GameStorageManager.recognize(target, game: game, locations: []) }
      if name == "YuanShen.exe" { #expect(GameInstallationRecord.state(at: target) == .recoveryRequired) }
      try FileManager.default.removeItem(at: file)
      try FileManager.default.copyItem(at: real, to: file)
    }
  }

  @Test func acceptsBoundedUTF16ConfigButNotItsLinkedCopy() throws {
    let f = try Fixture(); defer { f.close() }
    let text = "GAME_BIZ = nap_global\r\ngame_version = 3.3.0\r\n"
    let target = try f.makeGame(.zenlessZoneZeroGlobal, config: try #require(text.data(using: .utf16)))
    #expect(try GameStorageManager.recognizeForImport(target, game: .zenlessZoneZeroGlobal, defaults: f.defaults).path == target.path)
    #expect(throws: GameStorageError.self) { try GameStorageManager.recognize(target, game: .zenlessZoneZero, locations: []) }
    #expect(link(target.appending(path: "config.ini").path, f.root.appending(path: "other-client-config").path) == 0)
    #expect(throws: GameStorageError.self) { try GameStorageManager.recognize(target, game: .zenlessZoneZeroGlobal, locations: []) }
  }

  @Test func cleanupDoesNotTreatNonTextOperationAsALegacyInstall() throws {
    let f = try Fixture(); defer { f.close() }
    f.defaults.set(f.root.appending(path: "Incomplete").path, forKey: "games.starRail.pendingInstall")
    f.defaults.set(["repair": true], forKey: "games.starRail.pendingOperation")
    #expect(GameClientDirectoryPolicy.cleanupTarget(client: .starRail, defaults: f.defaults, locations: []) == nil)
  }

  @Test(arguments: [true, false])
  func retainedHardLinksNeverPublishOrTruncateAnotherClientsFile(_ identical: Bool) async throws {
    let f = try Fixture(); defer { f.close() }
    let game = MiHoYoGame.starRailGlobal
    let original = try f.makeGame(game, config: Data("game_biz=hkrpg_global\n".utf8))
    let container = f.root.appending(path: "Volume")
    let partial = container.appending(path: ".mgb-migration-retained")
    try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: true)
    let foreign = f.root.appending(path: "keep")
    let bytes = Data((identical ? "exe" : "do not overwrite").utf8)
    try bytes.write(to: foreign)
    #expect(link(foreign.path, partial.appending(path: "StarRail.exe").path) == 0)
    let result = try await GameStorageManager.migrate(source: original, to: container, game: game, resuming: partial, locations: [])
    let migrated = result.appending(path: "StarRail.exe")
    #expect(try Data(contentsOf: migrated) == Data("exe".utf8))
    let writable = try FileHandle(forWritingTo: migrated)
    try writable.write(contentsOf: Data("replacement".utf8)); try writable.close()
    #expect(try Data(contentsOf: foreign) == bytes)
  }
}

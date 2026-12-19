import Foundation
import Testing
@testable import BridgeStatus

@MainActor
struct InternationalEngineLiveTests {
  private var resources: URL {
    URL(fileURLWithPath: ProcessInfo.processInfo.environment["MGB_TEST_GLOBAL_RESOURCES"]
      ?? "/Applications/HoYoBridge.app/Contents/Resources")
  }

  private var archive: URL? {
    ProcessInfo.processInfo.environment["MGB_TEST_GLOBAL_ARCHIVE"].map { URL(fileURLWithPath: $0) }
  }

  #if DEBUG
  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_GLOBAL_UPGRADE_ROOT"] != nil))
  func upgradesOnlyAnIsolatedLegacyServiceAndReadsTheExistingUpdatePlan() async throws {
    let env = ProcessInfo.processInfo.environment
    let root = URL(fileURLWithPath: try #require(env["MGB_TEST_GLOBAL_UPGRADE_ROOT"]))
    let target = URL(fileURLWithPath: try #require(env["MGB_TEST_GLOBAL_GAME_DIR"]))
    let prefix = root.appending(path: "Installer-Global/prefix")
    let folder = prefix.appending(path: "drive_c/MacGameBridge/miHoYo Launcher")
    let old = folder.appending(path: GameClientRegion.legacyEngineVersion + "/HYP.exe")
    let current = prefix.appending(path: GameClientRegion.global.engineExecutablePath)
    let port: UInt16 = 19274
    try #require(root.resolvingSymlinksInPath().path.hasPrefix(FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path + "/"))
    try #require(await OfficialEngineOwnership.legacyGlobalIsRunning(port: port, prefix: prefix.path))
    let suite = "GlobalUpgrade.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let service = OfficialGameInstaller(resourceURL: resources, region: .global, storageRoot: root,
      port: port, engineArchive: archive, defaults: defaults)
    do {
      let reply = try await service.inspectIsolatedGlobalUpdate(.zenlessZoneZeroGlobal, at: target)
      #expect(reply["gameBiz"] as? String == "nap_global")
      #expect(reply["installPath"] as? String == "Z:" + target.path.replacingOccurrences(of: "/", with: "\\"))
      #expect(OfficialGameInstaller.updateStatus(reply) == .available)
      #expect(FileManager.default.isReadableFile(atPath: old.path))
      #expect(FileManager.default.isReadableFile(atPath: current.path))
      #expect(OfficialGameInstaller.outstandingGames(defaults: defaults).isEmpty)
      #expect(await OfficialEngineOwnership.ownsListener(port: port, prefix: prefix.path))
      #expect(!(await OfficialEngineOwnership.legacyGlobalIsRunning(port: port, prefix: prefix.path)))
      try await service.stopIsolatedDiagnosticEngine()
    } catch {
      try? await service.stopIsolatedDiagnosticEngine()
      throw error
    }
  }
  #endif

  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_GLOBAL_CLEANUP"] == "1"))
  func cancelsAndCleansIsolatedRealPartialDownload() async throws {
    let project = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let root = project.appending(path: "LocalRuntimes/Experiments/global-cleanup-validation-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let name = "GlobalCleanupLive.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let target = root.appending(path: "HonkaiGlobal-\(UUID().uuidString)", directoryHint: .isDirectory)
    let engine = OfficialGameInstaller(resourceURL: resources,
      region: .global, storageRoot: root, port: 19235,
      engineArchive: archive, defaults: defaults)
    do {
      try await engine.startIsolatedDiagnosticDownload(.honkaiImpact3Global, directory: target)
      print("GLOBAL_PARTIAL_CREATED \(FileManager.default.fileExists(atPath: target.path))")
      // The launcher updater must release a paused engine without clearing its files or resume state.
      #expect(engine.paused.contains(.honkaiImpact3Global))
      let before = try FileManager.default.contentsOfDirectory(atPath: target.path).sorted()
      #expect(try await engine.preparePausedDownloadsForUpdate())
      #expect(!engine.isOccupied)
      #expect(defaults.string(forKey: "games.honkaiImpact3-global.pendingInstall") == target.path)
      #expect(defaults.bool(forKey: "games.honkaiImpact3-global.taskDetached"))
      #expect(try FileManager.default.contentsOfDirectory(atPath: target.path).sorted() == before)
      print("GLOBAL_PAUSED_UPDATE_HANDOFF files-and-resume-record-preserved")
      print("GLOBAL_ENGINE_ALREADY_STOPPED true")
      let cleaned = await engine.discardIncompleteDownload(.honkaiImpact3Global, expectedDirectory: target)
      #expect(cleaned, Comment(rawValue: engine.messages[.honkaiImpact3Global] ?? "No cleanup result"))
      #expect(!FileManager.default.fileExists(atPath: target.path))
      print("GLOBAL_PARTIAL_CLEANUP \(cleaned)")
      try await engine.stopIsolatedDiagnosticEngine()
    } catch {
      try? await engine.stopIsolatedDiagnosticEngine()
      throw error
    }
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_GLOBAL_ENGINE"] == "1"))
  func readsAllGlobalPackagesUsingIsolatedOfficialEngine() async throws {
    let project = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let root = project.appending(path: "LocalRuntimes/Experiments/global-engine-validation")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let engine = OfficialGameInstaller(resourceURL: resources,
      region: .global, storageRoot: root, port: 19234,
      engineArchive: archive)
    do {
      for base in MiHoYoGame.navigationGames {
        let game = base.client(in: .global)
        let result = try await engine.inspectInstallMetadata(game, directory: root.appending(path: game.rawValue))
        #expect(result["result"] as? String == "success", Comment(rawValue: game.rawValue + ": " + String(describing: result["result"])))
        #expect(result["gamePackage"] is [String: Any], Comment(rawValue: game.rawValue))
        print("GLOBAL_METADATA \(game.officialBiz) package=\(game.officialPackage) result=\(result["result"] ?? "nil")")
      }
      try await engine.stopIsolatedDiagnosticEngine()
    } catch {
      try? await engine.stopIsolatedDiagnosticEngine()
      throw error
    }
  }
}

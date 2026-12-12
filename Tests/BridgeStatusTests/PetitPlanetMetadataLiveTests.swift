import Foundation
import Testing
@testable import BridgeStatus

/// Read-only game metadata; never starts a download or attaches to a player's engine.
@MainActor
struct PetitPlanetMetadataLiveTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_PLANET_INSTALLED_DIR"] != nil))
  func importAndPrepareActualOfficialGameWithoutStartingAnotherCopy() async throws {
    let dir = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MGB_TEST_PLANET_INSTALLED_DIR"]))
    let root = try await OfficialGameInstaller.shared.recognizeExistingForImport(dir, game: .petitPlanet)
    _ = try await IsolatedWine.shared.prepare(.client(.petitPlanet))
    let resources = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MGB_TEST_PLANET_APP_RESOURCES"]))
    let plan = try MiHoYoLaunchPlan.resolve(game: .petitPlanet, executable: root.appending(path: "PetitPlanet.exe"), resourceURL: resources)
    #expect(plan.environment["LC_ALL"] == "zh_CN.UTF-8")
    let window = try #require(NativeGameWindowSupport.resolve(resourceURL: resources))
    #expect(plan.environment["MGB_NATIVE_WINDOW_TITLE"] == NativeGameWindowSupport.titles(for: .petitPlanet))
    #expect(plan.environment["DYLD_INSERT_LIBRARIES"] == window.adapter.path)
    #expect(plan.windowHelperArguments == window.arguments(for: .petitPlanet))
    #expect(plan.arguments.prefix(2) == ["C:\\windows\\system32\\steam.exe",
      "Z:" + root.appending(path: "PetitPlanet.exe").path.replacingOccurrences(of: "/", with: "\\")])
    #expect(plan.wine == WineOwner.client(.petitPlanet).directory(under: GameRuntimePaths.userStorageRoot).appending(path: "wine/bin/wine"))
  }
  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_PETIT_PLANET_METADATA"] != nil))
  func officialEngineReturnsInstallSizeForEachClient() async throws {
    let resources = try #require(ProcessInfo.processInfo.environment["MGB_TEST_PETIT_PLANET_METADATA"])
    for (game, port) in [(MiHoYoGame.petitPlanet, UInt16(19341)), (.petitPlanetGlobal, UInt16(19342))] {
      let root = FileManager.default.temporaryDirectory.appending(path: "hoyobridge-metadata-\(UUID())")
      let suite = "PetitPlanetMetadata.\(UUID())"
      let defaults = try #require(UserDefaults(suiteName: suite))
      defer { defaults.removePersistentDomain(forName: suite) }
      let engine = OfficialGameInstaller(resourceURL: URL(fileURLWithPath: resources),
        region: game.region, storageRoot: root, port: port, defaults: defaults)
      do {
        let info = try await engine.inspectInstallMetadata(game, directory: root.appending(path: game.rawValue))
        #expect(info["result"] as? String == "success")
        #expect(OfficialDownloadPolicy.metadataMatches(info, client: game))
        let package = try #require(info["gamePackage"] as? [String: Any])
        let size = try #require(OfficialDownloadPolicy.bytes(package["unzipSpace"]))
        #expect(size > 0)
        print("PETIT_PLANET_METADATA \(game.officialBiz) unzipBytes=\(size)")
      } catch {
        try await engine.stopIsolatedDiagnosticEngine()
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
        throw error
      }
      try await engine.stopIsolatedDiagnosticEngine()
      try FileManager.default.removeItem(at: root)
    }
  }
}

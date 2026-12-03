import Foundation
import Testing
@testable import BridgeStatus

/// Read-only game metadata; never starts a download or attaches to a player's engine.
@MainActor
struct PetitPlanetMetadataLiveTests {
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

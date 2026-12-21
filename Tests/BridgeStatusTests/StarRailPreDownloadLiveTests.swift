import Foundation
import Testing
@testable import BridgeStatus

@MainActor
struct StarRailPreDownloadLiveTests {
  /// Only a disposable client in an already prepared, isolated launcher.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_STAR_RAIL_PRE_CACHE"] != nil))
  func resumeAndPauseDisposablePreDownload() async throws {
    let root = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MGB_TEST_STAR_RAIL_PRE_CACHE"]))
    let target = root.appending(path: "TestGame/StarRail")
    let serviceRoot = root.appending(path: "StarRailCheck")
    let real = root.resolvingSymlinksInPath()
    try #require(real.deletingLastPathComponent().path == FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path)
    try #require(GameClientDirectoryPolicy.isDirectDirectoryPath(target))
    try #require(GameClientDirectoryPolicy.isDirectDirectoryPath(serviceRoot))
    try #require(await OfficialEngineOwnership.ownsListener(port: 19275, prefix: serviceRoot.appending(path: "Installer/prefix").path))
    let game = MiHoYoGame.starRail
    let current = try #require(OfficialGameVersion.installed(at: target, for: game))
    let suite = "StarRailPreDownload.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    try #require(game.saveDirectory(target, defaults: defaults))
    let installer = OfficialGameInstaller(region: .china, storageRoot: serviceRoot, port: 19275, defaults: defaults)
    let versions = try await OfficialGameVersion.release(for: game)
    let next = try #require(versions.preDownload)
    defaults.set(["path":target.path, "source":current, "target":next, "phase":"paused"],
      forKey:"games.starRail.preDownload")
    await installer.refreshVersion(game)
    try #require(installer.preDownloads[game]?.phase == .paused)
    installer.startPreDownload(game)
    let deadline = ContinuousClock.now + .seconds(35)
    var reached = 0.0
    while installer.preDownloadOwner == game, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(100))
      #expect(!installer.blocksLaunch(for: game))
      if let p = installer.preDownloads[game]?.progress?.fraction, p > 0 {
        reached = max(reached, p)
        installer.pausePreDownload(game)
      }
    }
    let state = try #require(installer.preDownloads[game])
    print("PRE_CACHE \(state.phase) fraction=\(reached) \(state.notice ?? "")")
    try await installer.stopIsolatedDiagnosticEngine()
    #expect(reached > 0 && state.phase == .paused)
    #expect(OfficialGameVersion.installed(at: target, for: game) == current)
    #expect(OfficialGameInstaller.outstandingGames(defaults: defaults).isEmpty)
  }
}

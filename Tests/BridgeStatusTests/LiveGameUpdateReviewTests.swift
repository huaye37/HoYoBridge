import Foundation
import Testing
@testable import BridgeStatus

/// An opt-in check of the existing engine's read-only finalization path.
/// The real task and player preferences must never be committed by this test.
@MainActor
struct LiveGameUpdateReviewTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_LIVE_GAME_UPDATE_REVIEW"] == "1"))
  func reviewGenshinUpdateUsingPrivatePreferences() async throws {
    let game = MiHoYoGame.genshin
    let suite = "HoYoBridge.Review.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let root = game.defaultDirectory
    let installed = try #require(OfficialGameVersion.installed(at: root, for: game))
    try #require(game.saveDirectory(root, defaults: defaults))
    defaults.set(root.path, forKey: "games.genshin.pendingInstall")
    defaults.set("update", forKey: "games.genshin.pendingOperation")
    let engine = OfficialGameInstaller(defaults: defaults)
    await engine.reviewPendingUpdateIfReady(game)
    print("GAME_UPDATE_REVIEW version=\(installed) finished=\(engine.messages[game] == "更新完成")")
    let result = engine.messages[game] ?? "未取得后台就绪状态"
    let blocked = engine.blocksLaunch(for: game)
    let finished = engine.progress[game] == nil
    #expect(result == "更新完成")
    #expect(!blocked)
    #expect(finished)
  }
}

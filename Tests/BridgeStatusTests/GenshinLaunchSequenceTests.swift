import Foundation
import Testing
@testable import BridgeStatus

@MainActor
struct GenshinLaunchSequenceTests {
  @Test func dedicatedSequenceIsBoundToTheTestedVersion() {
    #expect(GameLaunchService.needsCleanStart(version: "7.3.0"))
    for version in ["7.2.0", "7.3.1", "7.3.0-beta", "", nil] {
      #expect(!GameLaunchService.needsCleanStart(version: version))
    }
  }

  @Test func aNormalStopOrSignalDoesNotOfferAnFPSRetry() {
    #expect(GameLaunchService.shouldOfferStandardFPS(experimental: true, exit: 5, reason: .exit, stopping: false))
    #expect(!GameLaunchService.shouldOfferStandardFPS(experimental: false, exit: 5, reason: .exit, stopping: false))
    #expect(!GameLaunchService.shouldOfferStandardFPS(experimental: true, exit: 5, reason: .exit, stopping: true))
    #expect(!GameLaunchService.shouldOfferStandardFPS(experimental: true, exit: 5, reason: .uncaughtSignal, stopping: false))
    #expect(!GameLaunchService.shouldOfferStandardFPS(experimental: true, exit: 1, reason: .exit, stopping: false))
  }

#if DEBUG
  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_GENSHIN_730_COPY"] != nil))
  func startFromIsolatedCopy() async throws {
    let env = ProcessInfo.processInfo.environment
    let copy = URL(fileURLWithPath: try #require(env["MGB_TEST_GENSHIN_730_COPY"])).resolvingSymlinksInPath()
    let root = copy.deletingLastPathComponent()
    let suite = "GenshinTrial.\(UUID())"
    let prefs = try #require(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    prefs.set("2560x1440", forKey: LauncherPreferenceKeys.resolution)
    prefs.set(false, forKey: LauncherPreferenceKeys.hideAfterLaunch)
    let fps = env["MGB_TEST_GENSHIN_730_FPS"] == "120"
    let service = GameLaunchService()
    let options = GameLaunchPreferences.load(defaults: prefs).usingFPSUnlockMode(fps ? .fps120 : .disabled)
    try await service.startIsolatedGenshinTrial(copy: copy,
      resources: URL(fileURLWithPath: try #require(env["MGB_TEST_GENSHIN_RESOURCES"])), preferences: options)
    for _ in 0..<75 where service.state == .running { try await Task.sleep(for: .seconds(1)) }
    let running = service.state == .running
    let log = try #require(service.latestLogURL)
    let launcher = try String(contentsOf: log, encoding: .utf8)
    let unity = String(decoding: (try? Data(contentsOf: root.appending(path: "trial-prefix/drive_c/trial.log"))) ?? Data(), as: UTF8.self)
    let bound = launcher.contains("MGB_WINDOW attached")
    let delayed = launcher.contains("MGB_WINDOW helper_started_after_initialization")
    let reached = unity.contains("Login") || unity.contains("Agreement")
    let crash = unity.contains("Crash!!!")
    let fallback = service.retryAt60Executable != nil
    print("GENSHIN_TRIAL fps120=\(fps) running=\(running) window=\(bound) delayed=\(delayed) loginOrAgreement=\(reached) crash=\(crash) retry=\(fallback)")
    if running {
      service.stopGame()
      for _ in 0..<60 where service.state.isBusy { try await Task.sleep(for: .milliseconds(250)) }
    }
    #expect(running && bound && delayed && reached && !crash)
    #expect(!fallback)
  }
#endif
}

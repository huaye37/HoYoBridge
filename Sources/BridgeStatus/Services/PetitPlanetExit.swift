import Foundation

/// Both profiles are private to the CN primary client. The backup keeps the
/// existing 0.1.24 retry prefix so returning players do not lose its settings.
enum PetitPlanetEnvironment: String, Sendable {
  case original, backup

  static let preferenceKey = "games.petitPlanet.defaultEnvironment"
  var title: String { self == .backup ? "备用环境" : "原环境" }
  var other: Self { self == .backup ? .original : .backup }

  static func preferred(in defaults: UserDefaults) -> Self {
    Self(rawValue: defaults.string(forKey: preferenceKey) ?? "") ?? .original
  }
}

/// A Wine process exit code alone cannot identify the cause or the in-game stage.
struct PetitPlanetExit {
  let executable: URL
  let isolatedRetry: Bool
  let elapsedSeconds: Int64
  let basicWindow: Bool

  init?(game: MiHoYoGame, secondaryInstance: Bool, state: GameLaunchState, reason: Process.TerminationReason, status: Int32,
    executable: URL, isolatedRetry: Bool, elapsed: Duration, basicWindow: Bool = false) {
    guard game == .petitPlanet, !secondaryInstance, state == .running, reason == .exit, status == 5 else { return nil }
    self.executable = executable
    self.isolatedRetry = isolatedRetry
    self.elapsedSeconds = elapsed.components.seconds
    self.basicWindow = basicWindow
  }

  var environment: PetitPlanetEnvironment { isolatedRetry ? .backup : .original }

  var message: String {
    let duration = elapsedSeconds == 0 ? "不足 1 秒" : "约 \(elapsedSeconds) 秒"
    if basicWindow {
      return "星布谷地使用简化窗口运行\(duration)后仍退出（退出码 5）。请查看启动日志中的 MGB_PLANET_STAGE 和 MGB_EXIT。"
    }
    return "星布谷地在\(environment.title)运行\(duration)后退出（退出码 5）。可用简化窗口或切换环境重试。"
  }

  var logLine: String {
    "MGB_EXIT reason=exit status=5 elapsed_seconds=\(elapsedSeconds) prefix=\(isolatedRetry ? "retry" : "original")\n"
  }
}

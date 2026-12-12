import Foundation

/// A Wine process exit code alone cannot identify the cause or the in-game stage.
struct PetitPlanetExit {
  let executable: URL
  let isolatedRetry: Bool
  let elapsedSeconds: Int64

  init?(game: MiHoYoGame, secondaryInstance: Bool, state: GameLaunchState, reason: Process.TerminationReason, status: Int32,
    executable: URL, isolatedRetry: Bool, elapsed: Duration) {
    guard game == .petitPlanet, !secondaryInstance, state == .running, reason == .exit, status == 5 else { return nil }
    self.executable = executable
    self.isolatedRetry = isolatedRetry
    self.elapsedSeconds = elapsed.components.seconds
  }

  var message: String {
    let environment = isolatedRetry ? "独立环境" : "原环境"
    let duration = elapsedSeconds == 0 ? "不足 1 秒" : "约 \(elapsedSeconds) 秒"
    let action = isolatedRetry ? "请对照两次启动日志，检查退出前的记录。" : "可用独立环境排查原 Wine 配置的影响。"
    return "星布谷地在\(environment)运行\(duration)后退出（退出码 5）。\(action)"
  }

  var logLine: String {
    "MGB_EXIT reason=exit status=5 elapsed_seconds=\(elapsedSeconds) prefix=\(isolatedRetry ? "retry" : "original")\n"
  }
}

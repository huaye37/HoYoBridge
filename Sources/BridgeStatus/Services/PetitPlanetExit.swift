import CryptoKit
import Foundation

/// An automatically selected runtime belongs to one installation, version and OS.
/// Keep the previous CrossOver choice separately, so forgetting a trial is reversible.
enum PlanetWineSelection {
  static let preferenceKey = "games.petitPlanet.wine118Login"
  static func fingerprint(_ executable: URL, system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> String? {
    guard case .value(let config) = GameClientConfiguration.read(at: executable.deletingLastPathComponent()),
      config.biz == MiHoYoGame.petitPlanet.officialBiz, let version = config.version,
      version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil else { return nil }
    let identity = [MiHoYoLaunchPlan.wine118Profile, RuntimeDownloadCatalog.planetWine.sha256,
      RuntimeDownloadCatalog.dxmt.sha256, "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)",
      version, executable.resolvingSymlinksInPath().path].joined(separator: "\0")
    return Data(SHA256.hash(data: Data(identity.utf8))).base64EncodedString()
  }
}

/// One click can try each installed profile at most once. A client access
/// violation (including exit 5) is not a diagnosis of missing Wine support.
struct PlanetWineAttempt: Sendable, Equatable {
  let fingerprint: String
  let wine118: Bool
  let isRetry: Bool

  func next(status: Int32, reason: Process.TerminationReason, elapsed: Duration,
    reachedLogin: Bool, log: URL) -> Self? {
    guard !isRetry, reason == .exit, status != 0, elapsed < .seconds(60), !reachedLogin,
      let handle = try? FileHandle(forReadingFrom: log) else { return nil }
    defer { try? handle.close() }
    guard let size = try? handle.seekToEnd() else { return nil }
    let limit: UInt64 = 128 * 1024
    do { try handle.seek(toOffset: size > limit ? size - limit : 0) } catch { return nil }
    guard let data = try? handle.read(upToCount: Int(limit)) else { return nil }
    let lines = String(decoding: data, as: UTF8.self).lowercased().split(whereSeparator: \.isNewline)
    guard lines.contains(where: { line in
      (line.contains("wine: call from ") && line.contains(" to unimplemented function ") && line.contains("aborting"))
        || (line.contains("wine: unimplemented function ") && line.contains(" called at address "))
    }), !lines.contains(where: { line in
      line.contains("err:module:import_dll") || line.contains("bad exe format") ||
        line.contains("no space left on device") || line.contains("cannot allocate memory")
    }) else { return nil }
    return Self(fingerprint: fingerprint, wine118: !wine118, isRetry: true)
  }
}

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
  let wine118: Bool

  init?(game: MiHoYoGame, secondaryInstance: Bool, state: GameLaunchState, reason: Process.TerminationReason, status: Int32,
    executable: URL, isolatedRetry: Bool, elapsed: Duration, basicWindow: Bool = false, wine118: Bool = false) {
    guard game == .petitPlanet, !secondaryInstance, state == .running, reason == .exit, status == 5 else { return nil }
    self.executable = executable
    self.isolatedRetry = isolatedRetry
    self.elapsedSeconds = elapsed.components.seconds
    self.basicWindow = basicWindow
    self.wine118 = wine118
  }

  var environment: PetitPlanetEnvironment { isolatedRetry ? .backup : .original }

  var message: String {
    let duration = elapsedSeconds == 0 ? "不足 1 秒" : "约 \(elapsedSeconds) 秒"
    if wine118 {
      return "星布谷地运行\(duration)后退出（退出码 5）。请查看启动日志。"
    }
    if basicWindow {
      return "星布谷地使用简化窗口运行\(duration)后仍退出（退出码 5）。请查看启动日志中的 MGB_PLANET_STAGE 和 MGB_EXIT。"
    }
    return "星布谷地在\(environment.title)运行\(duration)后退出（退出码 5）。请查看启动日志。"
  }

  var logLine: String {
    "MGB_EXIT reason=exit status=5 elapsed_seconds=\(elapsedSeconds) prefix=\(wine118 ? "wine118" : isolatedRetry ? "retry" : "original")\n"
  }
}

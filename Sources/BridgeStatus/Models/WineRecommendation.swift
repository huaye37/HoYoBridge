import CryptoKit
import Foundation

/// Results are local to this exact client. A failed attempt is not a global verdict.
struct WineHistory: Codable, Equatable, Sendable {
  enum Result: String, Codable, Sendable {
    case failed = "启动失败"
    case login = "已到登录页"
    case playing = "本机已游玩"
  }
  let identity: String
  var results: [String: Result] = [:]
  var preferred: String?

  static func key(_ game: MiHoYoGame) -> String { "games.\(game.rawValue).wineHistory" }

  struct Context: Sendable {
    let identity: String
    let baseline: WineRuntime
    let legacy: WineRuntime?
    static func current(_ game: MiHoYoGame) async -> Self {
      await Task.detached(priority: .utility) {
        let base = WineHistory.baseline(game)
        guard let exe = game.displayExecutableURL?.resolvingSymlinksInPath() else {
          return Self(identity: "", baseline: base, legacy: nil)
        }
        var legacy: WineRuntime?
        if game == .petitPlanet, let saved = UserDefaults.standard.string(forKey: PlanetWineSelection.preferenceKey),
          saved == PlanetWineSelection.fingerprint(exe) { legacy = PlanetWineSelection.remembered(in: .standard) }
        return Self(identity: WineHistory.identity(game: game, executable: exe), baseline: base, legacy: legacy)
      }.value
    }
  }

  static func identity(game: MiHoYoGame, executable: URL) -> String {
    let root = executable.deletingLastPathComponent()
    let version = GameInstallationRecord.configuredVersion(at: root) ?? ""
    let os = ProcessInfo.processInfo.operatingSystemVersion
    var st = stat()
    let file = lstat(executable.path, &st) == 0 ? "\(st.st_size):\(st.st_mtimespec.tv_sec)" : ""
    let labels = [game.rawValue, game.officialPackage, executable.resolvingSymlinksInPath().path,
      version, file, "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"] +
      WineRuntime.allCases.flatMap { [$0.archive.sha256, $0.dxmt.sha256] }
    return Data(SHA256.hash(data: Data(labels.joined(separator: "\0").utf8))).base64EncodedString()
  }

  static func decode(_ data: Data?, identity: String) -> Self {
    guard let data, let record = try? JSONDecoder().decode(Self.self, from: data),
      record.identity == identity else { return Self(identity: identity) }
    return record
  }

  static func load(_ game: MiHoYoGame, identity: String, defaults: UserDefaults) -> Self {
    decode(defaults.data(forKey: key(game)), identity: identity)
  }

  mutating func record(_ result: Result, runtime: WineRuntime) {
    let key = runtime.rawValue
    if result == .login && results[key] == .playing { return }
    results[key] = result
    if result == .playing { preferred = key }
    if result == .failed && preferred == key { preferred = nil }
  }

  func save(_ game: MiHoYoGame, defaults: UserDefaults) {
    if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key(game)) }
  }

  /// Preserve working installations. New CN Planet clients can start directly
  /// on the ARM configuration tested with DXMT 0.81.
  static func baseline(_ game: MiHoYoGame, storage: URL = GameRuntimePaths.userStorageRoot,
    defaults: UserDefaults = .standard) -> WineRuntime {
    guard game == .petitPlanet, WineRuntime.wine12.supports(game) else { return .crossover }
    let id = PetitPlanetEnvironment.preferred(in: defaults) == .backup ? "petitPlanet-retry" : "petitPlanet"
    let prefix = storage.appending(path: "Prefixes/custom-\(id)-generic-dxmt-r1/system.reg")
    return FileManager.default.fileExists(atPath: prefix.path) ? .crossover : .wine12
  }

  func order(_ game: MiHoYoGame, baseline: WineRuntime, legacy: WineRuntime? = nil) -> [WineRuntime] {
    let available = WineRuntime.available(for: game)
    var order = [WineRuntime]()
    func add(_ value: WineRuntime?) {
      guard let value, available.contains(value), !order.contains(value) else { return }
      order.append(value)
    }
    add(preferred.flatMap(WineRuntime.init(rawValue:)))
    add(legacy)
    add(baseline)
    // Change CPU architecture first when possible, then try the other builds.
    if order.first?.isARM == true { add(.crossover) } else { add(.wine12) }
    add(.wine1122)
    add(.wine118)
    for runtime in available { add(runtime) }
    return order.filter { results[$0.rawValue] != .failed }
  }
}

struct WineAttempt: Sendable, Equatable {
  let fingerprint: String
  let runtime: WineRuntime
  var remaining: [WineRuntime] = []
  var previous: Set<WineRuntime> = []
  var automatic = true
  var isRetry: Bool { !previous.isEmpty }

  func next() -> Self? {
    guard automatic else { return nil }
    let visited = previous.union([runtime])
    let choices = remaining.filter { !visited.contains($0) }
    guard let first = choices.first else { return nil }
    return Self(fingerprint: fingerprint, runtime: first, remaining: Array(choices.dropFirst()), previous: visited)
  }

  static func isEarlyFailure(status: Int32, reason: Process.TerminationReason, elapsed: Duration,
    reachedLogin: Bool, log: URL) -> Bool {
    guard status != 0, elapsed < .seconds(90), !reachedLogin,
      reason == .exit || [SIGILL, SIGABRT, SIGBUS, SIGSEGV].contains(status),
      ![130, 137, 143].contains(status),
      let handle = try? FileHandle(forReadingFrom: log) else { return false }
    defer { try? handle.close() }
    guard let size = try? handle.seekToEnd() else { return false }
    let limit: UInt64 = 128 * 1024
    do { try handle.seek(toOffset: size > limit ? size - limit : 0) } catch { return false }
    guard let data = try? handle.read(upToCount: Int(limit)) else { return false }
    let text = String(decoding: data, as: UTF8.self).lowercased()
    let unrelated = ["err:module:import_dll", "bad exe format", "no space left on device",
      "cannot allocate memory", "out of memory", "network is unreachable", "network error",
      "http timeout", "connection timed out", "connection refused", "no route to host",
      "failed to resolve host", "authentication failed", "user cancelled", "user canceled",
      "wine: version mismatch"]
    return !unrelated.contains(where: text.contains)
  }
}

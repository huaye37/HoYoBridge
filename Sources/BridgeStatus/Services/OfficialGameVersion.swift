import CoreFoundation
import Foundation

/// Read-only version evidence. A matching tag never replaces the installer's
/// directory, task and file checks, and a newer tag never starts a download.
enum OfficialGameVersion {
  enum Failure: Error { case unavailable, invalidResponse, untrustedPeer }

  private static let responseLimit = 256 * 1024

  // HoYoPlay getGames.game_server_configs maps each HI3 region to a different
  // game_id, even though all five packages are returned as bh3_global.
  private static func gameID(for game: MiHoYoGame) -> String {
    switch game {
    case .genshin: "1Z8W5NHUQb"
    case .genshinGlobal: "gopR6Cufr3"
    case .starRail: "64kMb5iAWu"
    case .starRailGlobal: "4ziysqXOQ8"
    case .zenlessZoneZero: "x6znKlJ0xK"
    case .zenlessZoneZeroGlobal: "U5hbdsT9W7"
    case .honkaiImpact3: "osvnlOc0S8"
    case .honkaiImpact3Global: "5TIVvvcwtM" // glb_official (Europe / Americas)
    case .petitPlanet: "ERYDdvf0w8"
    case .petitPlanetGlobal: "viiywh5G2H"
    }
  }

  struct Release: Sendable, Equatable {
    let main: String
    let preDownload: String?
  }

  static func latest(for game: MiHoYoGame) async throws -> String {
    try await release(for: game).main
  }

  static func release(for game: MiHoYoGame) async throws -> Release {
    try Task.checkCancellation()
    let data = try await Requests.shared.response(for: game.region)
    try Task.checkCancellation()
    return try release(from: data, for: game)
  }

  // Each response already describes all games in a region. Share concurrent
  // requests, but never cache a raw response or reuse one across regions.
  private actor Requests {
    static let shared = Requests()
    private var inFlight: [GameClientRegion: Task<Data, Error>] = [:]

    func response(for region: GameClientRegion) async throws -> Data {
      if let current = inFlight[region] { return try await current.value }
      let task = Task { try await OfficialGameVersion.download(region: region) }
      inFlight[region] = task
      defer { inFlight.removeValue(forKey: region) }
      return try await task.value
    }
  }

  private static func download(region: GameClientRegion) async throws -> Data {
    // A CN lookup can encounter an untrusted peer on one connection and a
    // valid official chain on the next. Never consume data from a failed TLS
    // handshake. Each new request uses the same host and verification policy.
    let retryDeadline = ContinuousClock.now + .seconds(9)
    for attempt in 0..<3 {
      try Task.checkCancellation()
      let request = BranchRequest(region: region)
      do {
        let data: Data = try await withTaskCancellationHandler {
          try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
              continuation.resume(with: Result { try request.read() })
            }
          }
        } onCancel: { request.cancel() }
        try Task.checkCancellation()
        return data
      } catch Failure.untrustedPeer where attempt < 2 && ContinuousClock.now < retryDeadline {
        try await Task.sleep(for: .milliseconds(250 * (attempt + 1)))
      } catch Failure.unavailable where attempt == 0 && ContinuousClock.now < retryDeadline {
        try await Task.sleep(for: .milliseconds(350))
      } catch {
        try Task.checkCancellation()
        // Do not propagate a response body, branch credentials, or decoding details.
        throw error as? Failure ?? Failure.unavailable
      }
    }
    throw Failure.unavailable
  }

  private static let successTrailer = Data("\n200:0:0".utf8)

  static func checkedPayload(_ output: Data, exitCode: Int32) throws -> Data {
    if exitCode == 60 { throw Failure.untrustedPeer }
    guard exitCode == 0, output.count > successTrailer.count,
      output.count <= responseLimit + successTrailer.count,
      output.suffix(successTrailer.count) == successTrailer else { throw Failure.unavailable }
    return output.dropLast(successTrailer.count)
  }

  // The system curl can validate the official CN chain on machines where
  // Foundation returns -1202. Use one strict transport for both regions. Its
  // stdout stays in memory. No shell, inherited proxy/CA overrides, or curlrc.
  private final class BranchRequest: @unchecked Sendable {
    private let process = Process()
    private let pipe = Pipe()
    private let lock = NSLock()
    private var cancelled = false

    init(region: GameClientRegion) {
      let launcher = region == .china ? "jGHBHlcOq1" : "VYTpXlbWo8"
      let endpoint = "https://\(region.frontendHost)/hyp/hyp-connect/api/getGameBranches?launcher_id=\(launcher)"
      process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
      process.arguments = [
        "--disable", "--silent", "--fail", "--proto", "=https", "--no-insecure",
        "--no-location", "--max-redirs", "0", "--connect-timeout", "7", "--max-time", "12",
        "--max-filesize", String(responseLimit),
        "--write-out", "\n%{http_code}:%{ssl_verify_result}:%{num_redirects}", "--url", endpoint,
      ]
      process.environment = ["LC_ALL": "C", "PATH": "/usr/bin:/bin"]
      process.standardInput = FileHandle.nullDevice
      process.standardError = FileHandle.nullDevice
      process.standardOutput = pipe
    }

    // Only one background worker reads the pipe. Serialize start and cancellation
    // so a cancellation that wins the race cannot leave a new child running.
    func cancel() {
      lock.withLock {
        cancelled = true
        if process.isRunning { process.terminate() }
      }
    }

    func read() throws -> Data {
      try lock.withLock {
        guard !cancelled else { throw CancellationError() }
        try process.run()
      }
      let handle = pipe.fileHandleForReading
      defer { try? handle.close() }
      var output = Data()
      do {
        while let chunk = try handle.read(upToCount: 16_384), !chunk.isEmpty {
          guard output.count + chunk.count <= responseLimit + successTrailer.count else { throw Failure.invalidResponse }
          output.append(chunk)
        }
      } catch {
        cancel()
        process.waitUntilExit()
        throw error
      }
      process.waitUntilExit()
      guard process.terminationReason == .exit else { throw Failure.unavailable }
      return try checkedPayload(output, exitCode: process.terminationStatus)
    }
  }

  static func version(from data: Data, for game: MiHoYoGame) throws -> String {
    try release(from: data, for: game).main
  }

  static func release(from data: Data, for game: MiHoYoGame) throws -> Release {
    guard data.count <= responseLimit,
      let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      let code = reply["retcode"] as? NSNumber, CFGetTypeID(code) != CFBooleanGetTypeID(), code == 0,
      let payload = reply["data"] as? [String: Any],
      let branches = payload["game_branches"] as? [[String: Any]] else { throw Failure.invalidResponse }
    let id = gameID(for: game)
    var result: Release?
    for branch in branches {
      guard let identity = branch["game"] as? [String: Any],
        let candidateID = identity["id"] as? String, let biz = identity["biz"] as? String
      else { throw Failure.invalidResponse }
      if candidateID != id {
        if biz == game.officialBiz && game != .honkaiImpact3Global { throw Failure.invalidResponse }
        continue
      }
      guard result == nil, biz == game.officialBiz,
        let main = branch["main"] as? [String: Any], let tag = main["tag"] as? String,
        components(tag) != nil else { throw Failure.invalidResponse }
      // Current branch responses only identify the package via game.id. Reject
      // contradictory explicit package names if the API supplies them as well.
      for record in [identity, branch, main] {
        for field in ["package", "package_name", "pkg_area_name"] where record[field] != nil {
          guard record[field] as? String == game.officialPackage else { throw Failure.invalidResponse }
        }
      }
      // Pre-download data is optional. Never promote it to a main release or
      // let a bad preview invalidate a valid regular update.
      var upcoming: String?
      if let pre = branch["pre_download"] as? [String: Any],
        main["branch"] as? String == "main", pre["branch"] as? String == "predownload",
        let packageID = main["package_id"] as? String, !packageID.isEmpty,
        pre["package_id"] as? String == packageID,
        let next = pre["tag"] as? String, compare(local: tag, latest: next) == .orderedAscending,
        (pre["diff_tags"] as? [String])?.contains(tag) == true
          || GamePreDownload.flag(branch["enable_base_pkg_predownload"]) == true,
        ["package", "package_name", "pkg_area_name"].allSatisfy({
          pre[$0] == nil || pre[$0] as? String == game.officialPackage
        }) {
        upcoming = next
      }
      result = Release(main: tag, preDownload: upcoming)
    }
    guard let result else { throw Failure.invalidResponse }
    return result
  }

  static func installed(at root: URL, for game: MiHoYoGame) -> String? {
    guard GameClientDirectoryPolicy.isDirectDirectoryPath(root),
      case .value(let config) = GameClientConfiguration.read(at: root),
      (config.package ?? "") == game.officialPackage,
      let version = config.version, components(version) != nil else { return nil }
    if game == .genshin {
      // Older CN installs can omit game_biz. The CN executable is unique, and
      // the managed install marker must not contradict the config or be pending.
      guard config.biz == game.officialBiz || (config.biz == nil && isLegacyChinaConfig(at: root)),
        !FileManager.default.fileExists(atPath: root.appending(path: "GenshinImpact.exe").path),
        case .installed(let recorded) = GameInstallationRecord.state(at: root), recorded == version
      else { return nil }
    } else {
      guard config.biz == game.officialBiz, GameStorageManager.gameExecutable(at: root, game: game) != nil else { return nil }
    }
    return version
  }

  // GameClientConfiguration has already rejected duplicate fields. When no
  // game_biz or recognized uapc is present, require the official CN channel
  // tuple and never infer the region from an unrecognized uapc payload.
  private static func isLegacyChinaConfig(at root: URL) -> Bool {
    guard case .value(let text) = GameClientConfiguration.smallText(at: root.appending(path: "config.ini"))
    else { return false }
    var expected = ["channel": "1", "sub_channel": "1", "cps": "hyp_mihoyo"]
    for line in text.split(whereSeparator: \.isNewline) {
      let fields = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
      let key = fields[0].trimmingCharacters(in: .whitespaces).lowercased()
      if key == "uapc" || key == "game_biz" { return false }
      if let value = expected.removeValue(forKey: key) {
        guard fields.count == 2, fields[1].trimmingCharacters(in: .whitespaces) == value else { return false }
      }
    }
    return expected.isEmpty
  }

  static func compare(local: String, latest: String) -> ComparisonResult? {
    guard let left = components(local), let right = components(latest) else { return nil }
    if left == right { return .orderedSame }
    return left.lexicographicallyPrecedes(right) ? .orderedAscending : .orderedDescending
  }

  private static func components(_ version: String) -> [UInt32]? {
    guard version.utf8.count <= 32 else { return nil }
    let fields = version.split(separator: ".", omittingEmptySubsequences: false)
    guard fields.count == 3 else { return nil }
    var result: [UInt32] = []
    for field in fields {
      guard !field.isEmpty, field == "0" || field.first != "0",
        field.utf8.allSatisfy({ (48...57).contains($0) }), let number = UInt32(field) else { return nil }
      result.append(number)
    }
    return result
  }
}

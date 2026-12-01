import Darwin
import Foundation

/// The managed marker is committed only after the downloader finishes verification.
/// Executable/config existence alone must never override an interrupted transaction.
enum GameInstallationRecord {
  static let markerName = ".mgb-managed-cn-download"

  static func state(at game: URL) -> GameInstallationState {
    guard GameClientDirectoryPolicy.isDirectDirectoryPath(game),
      GameClientDirectoryPolicy.identityIssue(at: game, client: .genshin) == nil else { return .recoveryRequired }
    let program = game.appending(path: "YuanShen.exe")
    var info = stat()
    let executableExists = lstat(program.path, &info) == 0
    if executableExists, info.st_mode & S_IFMT != S_IFREG || info.st_nlink != 1
      || !FileManager.default.isReadableFile(atPath: program.path) {
      return .recoveryRequired
    }
    let marker = game.appending(path: markerName)
    switch GameClientConfiguration.smallText(at: marker) {
    case .invalid: return .recoveryRequired
    case .absent: return executableExists ? .installed(version: configuredVersion(at: game)) : .notInstalled
    case .value(let text):
      guard let fields = fields(text), fields["schema"] == "1" else { return .recoveryRequired }
      switch fields["state"] {
      case "complete":
        guard executableExists, let version = fields["version"],
          version == configuredVersion(at: game)
        else { return .recoveryRequired }
        return .installed(version: version)
      case "imported":
        return executableExists
          ? .installed(version: configuredVersion(at: game)) : .recoveryRequired
      case "downloading":
        return executableExists || configuredVersion(at: game) != nil
          ? .recoveryRequired : .resumable
      default:
        return .recoveryRequired
      }
    }
  }

  static func isInstalled(at game: URL) -> Bool {
    if case .installed = state(at: game) { return true }
    return false
  }

  static func begin(at game: URL) throws {
    if let issue = GameClientDirectoryPolicy.issue(for: game, client: .genshin) {
      throw GameStorageError.directoryConflict(issue)
    }
    try FileManager.default.createDirectory(at: game, withIntermediateDirectories: true)
    try Data("schema=1\nstate=downloading\n".utf8).write(
      to: game.appending(path: markerName), options: [.atomic])
  }

  static func completedVersion(at game: URL) -> String? {
    guard case .value(let text) = GameClientConfiguration.smallText(at: game.appending(path: markerName)),
      fields(text)?["state"] == "complete",
      case .installed(let version) = state(at: game)
    else { return nil }
    return version
  }

  static func configuredVersion(at game: URL) -> String? {
    guard case .value(let config) = GameClientConfiguration.read(at: game) else { return nil }
    return config.version
  }

  private static func fields(_ text: String) -> [String: String]? {
    var fields: [String: String] = [:]
    for line in text.split(whereSeparator: \.isNewline) {
      guard let separator = line.firstIndex(of: "=") else { continue }
      let key = line[..<separator].trimmingCharacters(in: .whitespaces)
      let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
      guard fields[key] == nil, !value.isEmpty else { return nil }
      fields[key] = value
    }
    return fields
  }
}

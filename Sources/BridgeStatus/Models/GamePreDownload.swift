import CoreFoundation
import Foundation

/// A cache for a future release is independent of the installed client's lifecycle.
struct GamePreDownload: Equatable, Sendable {
  enum Phase: String, Sendable {
    case available, preparing, downloading, pausing, paused, interrupted, ready
  }

  let path: String
  let current: String
  let target: String
  var phase: Phase = .available
  var progress: OfficialTaskProgress?
  var notice: String?

  var keyFields: [String: String] { ["path": path, "source": current, "target": target] }

  static func flag(_ value: Any?) -> Bool? {
    guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
    return number.boolValue
  }

  func matches(_ record: [String: Any], game: MiHoYoGame) -> Bool {
    OfficialDownloadPolicy.matches(record, client: game)
      && record["installPath"] as? String == "Z:" + path.replacingOccurrences(of: "/", with: "\\")
      && record["status"] as? String == "ready" && record["version"] as? String == current
  }

  func confirmed(_ record: [String: Any], game: MiHoYoGame) -> Bool {
    guard matches(record, game: game), let info = record["preDownloadInfo"] as? [String: Any],
      info["version"] as? String == target else { return false }
    return Self.flag(info["preDownloadReady"]) == true
  }
}

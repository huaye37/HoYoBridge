import Darwin
import Foundation

/// The game launched through Steam may not inherit the launcher's stdout.
/// Keep only known startup milestones from this launch.
/// Do not copy any free-form Unity text, URLs, paths or player data to diagnostics.
final class PlanetStartupTrace {
  private let directory: URL
  private let url: URL
  private var reader: FileHandle?
  private var remaining = 16 * 1_024 * 1_024
  private var suffix = Data()
  private var seen = Set<String>()
  private var reported: String?
  private var playingAt: Duration?
  var sawCrash: Bool { seen.contains("crash") }
  private(set) var hasLoginReport = false
  var reachedLogin: Bool { seen.contains("login") || seen.contains("playing") }

  enum TrialResult { case pending, playing, crash }

  /// Only accept the game's own scene report in this launch's private stream.
  /// A window, HTTP setup, or a surviving Steam wrapper alone are inconclusive.
  func trialResult(at elapsed: Duration) -> TrialResult {
    if sawCrash { return .crash }
    guard seen.isSuperset(of: ["unity", "graphics", "playing"]) else { return .pending }
    if playingAt == nil { playingAt = elapsed }
    guard let playingAt, elapsed - playingAt >= .seconds(10) else { return .pending }
    return .playing
  }

  init?() {
    directory = FileManager.default.temporaryDirectory.appending(path: "hb-planet-\(UUID())")
    url = directory.appending(path: "startup.log")
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
        attributes: [.posixPermissions: 0o700])
    } catch { return nil }
  }

  var windowsPath: String { "Z:" + url.path.replacingOccurrences(of: "/", with: "\\") }

  private static let markers = [
    ("unity", "Initialize engine version:"), ("graphics", "GfxDevice: creating device"),
    ("dispatch", "GetFirstDispatch"),
    ("http", "HTTP interceptors initialized"), ("login", "登录场景"),
    ("playing", "FPS reportting :游戏场景"), ("crash", "Crash!!!"),
  ]

  func sample(final: Bool) -> String? {
    if reader == nil {
      let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
      if fd >= 0 {
        var info = stat()
        if fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_size > 0 {
          reader = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
          // Unity can continue writing through its existing descriptor.
          unlink(url.path)
        } else { close(fd) }
      }
    }
    while remaining > 0, let chunk = try? reader?.read(upToCount: min(remaining, 65_536)), !chunk.isEmpty {
      remaining -= chunk.count
      suffix.append(chunk)
      if suffix.range(of: Data("FPS reportting :登录场景".utf8)) != nil { hasLoginReport = true }
      // Require an explicit in-world frame report, not a login FPS report,
      // a dispatch request or just the absence of an early exit.
      if suffix.range(of: Data("FPS reportting :大世界场景".utf8)) != nil ||
        suffix.range(of: Data("FPS reportting :星球场景".utf8)) != nil { seen.insert("playing") }
      for (label, marker) in Self.markers where !seen.contains(label) {
        if suffix.range(of: Data(marker.utf8)) != nil { seen.insert(label) }
      }
      suffix = Data(suffix.suffix(64))
    }
    let flags = Self.markers.compactMap { seen.contains($0.0) ? $0.0 : nil }.joined(separator: ",")
    guard flags != reported, !flags.isEmpty || final else { return nil }
    reported = flags
    return "MGB_PLANET_STAGE observed=" + (flags.isEmpty ? "unknown" : flags) + "\n"
  }

  deinit {
    try? reader?.close()
    unlink(url.path)
    rmdir(directory.path)
  }
}

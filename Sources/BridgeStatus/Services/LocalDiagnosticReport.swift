import Darwin
import Foundation

/// Encodable deliberately has no field for arbitrary log text, paths, identifiers,
/// fingerprints, URLs, device names or environment variables. Adding a field is a format change.
struct LocalDiagnosticReport: Encodable, Equatable, Sendable {
  let schemaVersion = 1
  let appVersion: String
  let macOSVersion: String
  let directories: [DirectoryCheck]
  let components: [RuntimeComponentCheck]
  let engineLog: DiagnosticLogAvailability
  let recentEngineEvents: [DiagnosticEngineEvent]

  struct DirectoryCheck: Encodable, Equatable, Sendable {
    enum Target: Encodable, Equatable, Sendable {
      case applicationSupport, game(MiHoYoGame)
      func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .applicationSupport: try value.encode("applicationSupport")
        case .game(let game): try value.encode(game.rawValue)
        }
      }
    }
    enum Access: String, Encodable, Sendable {
      case writable, notWritable, missing, invalidPath, unavailable, offlineVolume, nonLocalVolume
    }
    let target: Target
    let access: Access
  }

  static func current() -> Self {
    let root = GameRuntimePaths.userStorageRoot
    let volumes = DiagnosticVolumes.current()
    return collect(version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
      os: ProcessInfo.processInfo.operatingSystemVersion, storageRoot: root,
      installations: installationTargets(defaults: .standard, volumes: volumes),
      components: RuntimeComponentPreflight.currentChecks(), volumes: volumes)
  }

  static func installationTargets(defaults: UserDefaults, volumes: DiagnosticVolumes,
    legacy: (MiHoYoGame) -> URL? = { $0.legacyTrialDirectory }) -> [(MiHoYoGame, URL?)] {
    MiHoYoGame.allCases.map { game in
      // Reporting a valid default would hide a damaged saved target. Do not normalize,
      // resolve or touch a recorded path before deciding whether its volume is local.
      for key in ["games.\(game.rawValue).pendingInstall", "games.\(game.rawValue).pendingUninstall",
        game.installationDirectoryKey] {
        if let stored = defaults.object(forKey: key) {
          return (game, GameClientDirectoryPolicy.recordedDirectory(stored as? String))
        }
      }
      if let trial = legacy(game), volumes.volumeIssue(for: trial) != nil ||
        volumes.containsLocalMarker(in: trial, names: game.executableNames) { return (game, trial) }
      return (game, game.defaultDirectory)
    }
  }

  static func collect(version: String?, os: OperatingSystemVersion, storageRoot: URL,
    installations: [(MiHoYoGame, URL?)], components: [RuntimeComponentCheck], volumes: DiagnosticVolumes) -> Self {
    let support = DirectoryCheck(target: .applicationSupport, access: volumes.access(at: storageRoot))
    let gameDirs = installations.map { game, url in
      DirectoryCheck(target: .game(game), access: url.map(volumes.access(at:)) ?? .invalidPath)
    }
    let log = volumes.volumeIssue(for: storageRoot) == nil
      ? DiagnosticEngineLog(storageRoot: storageRoot).recentEvents() : (.unavailable, [])
    return Self(appVersion: numericVersion(version) ?? "development",
      macOSVersion: numericVersion("\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)") ?? "unknown",
      directories: [support] + gameDirs, components: components, engineLog: log.0, recentEngineEvents: log.1)
  }

  private static func numericVersion(_ string: String?) -> String? {
    guard let string, string.utf8.count <= 14 else { return nil }
    let parts = string.split(separator: ".", omittingEmptySubsequences: false)
    guard (2...3).contains(parts.count), parts.allSatisfy({
      (1...4).contains($0.utf8.count) && $0.utf8.allSatisfy { (48...57).contains($0) }
    }) else { return nil }
    return string
  }

  func json() throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return try encoder.encode(self)
  }

  enum SaveError: LocalizedError {
    case invalidDestination, writeFailed
    var errorDescription: String? {
      switch self {
      case .invalidDestination: "请选择本机已存在、可写文件夹中的 .json 文件，不要选择网络位置、目录或链接。"
      case .writeFailed: "未能保存诊断文件。请确认目标文件夹可写、磁盘空间充足，或换一个本机文件夹重试。"
      }
    }
  }

  /// Cancel is a no-op, including avoiding any probes. The sole final output is the selected JSON;
  /// staging is in the same directory, permission 0600, and removed on failure.
  @discardableResult static func export(to destination: URL?, capture: () -> Self = current) throws -> Bool {
    guard let destination else { return false }
    let parent = destination.deletingLastPathComponent()
    let name = destination.lastPathComponent
    guard DiagnosticEngineLog.localPath(destination) != nil, destination.pathExtension.lowercased() == "json",
      DiagnosticVolumes.current().volumeIssue(for: parent) == nil,
      let parentPath = DiagnosticEngineLog.localPath(parent)
    else { throw SaveError.invalidDestination }
    let dir = open(parentPath, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY)
    guard dir >= 0 else { throw SaveError.writeFailed }
    defer { close(dir) }
    var old = stat()
    let exists = fstatat(dir, name, &old, AT_SYMLINK_NOFOLLOW) == 0
    if exists {
      guard old.st_mode & S_IFMT == S_IFREG, old.st_nlink == 1 else { throw SaveError.invalidDestination }
    } else if errno != ENOENT { throw SaveError.writeFailed }
    let data = try capture().json()
    let temp = ".HoYoBridge-" + UUID().uuidString
    let fd = openat(dir, temp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { throw SaveError.writeFailed }
    defer { _ = unlinkat(dir, temp, 0) }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    do { try file.write(contentsOf: data); try file.close() } catch { throw SaveError.writeFailed }
    if exists {
      var current = stat()
      guard fstatat(dir, name, &current, AT_SYMLINK_NOFOLLOW) == 0,
        current.st_dev == old.st_dev, current.st_ino == old.st_ino,
        renameat(dir, temp, dir, name) == 0 else { throw SaveError.writeFailed }
    } else {
      guard renameatx_np(dir, temp, dir, name, UInt32(RENAME_EXCL)) == 0 else { throw SaveError.writeFailed }
    }
    return true
  }
}

/// The kernel mount table (without waiting on a disconnected NAS) and access metadata
/// suffice; do not write a probe file, walk a game directory or poll a remote share.
struct DiagnosticVolumes {
  let mounts: [(path: String, local: Bool)]

  static func current() -> Self {
    var pointer: UnsafeMutablePointer<statfs>?
    let count = getmntinfo_r_np(&pointer, MNT_NOWAIT)
    guard count > 0, let pointer else { return Self(mounts: []) }
    defer { free(pointer) }
    return Self(mounts: UnsafeBufferPointer(start: pointer, count: Int(count)).map { mount in
      let path = withUnsafeBytes(of: mount.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
      return (path, mount.f_flags & UInt32(MNT_LOCAL) != 0)
    })
  }

  func volumeIssue(for url: URL) -> LocalDiagnosticReport.DirectoryCheck.Access? {
    guard let path = DiagnosticEngineLog.localPath(url) else { return .invalidPath }
    let mounted = mounts.filter { $0.path == "/" || path == $0.path || path.hasPrefix($0.path + "/") }
      .max { $0.path.count < $1.path.count }
    guard let mounted else { return .unavailable }
    if path.hasPrefix("/Volumes/"), !mounted.path.hasPrefix("/Volumes/") { return .offlineVolume }
    return mounted.local ? nil : .nonLocalVolume
  }

  func access(at url: URL) -> LocalDiagnosticReport.DirectoryCheck.Access {
    if let issue = volumeIssue(for: url) { return issue }
    guard let path = DiagnosticEngineLog.localPath(url) else { return .invalidPath }
    let fd = open(path, O_SEARCH | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY)
    guard fd >= 0 else {
      switch errno {
      case ENOENT: return .missing
      case ENOTDIR, ELOOP: return .invalidPath
      case EACCES, EPERM, EROFS: return .notWritable
      default: return .unavailable
      }
    }
    defer { close(fd) }
    return faccessat(fd, ".", W_OK | X_OK, AT_EACCESS) == 0 ? .writable : .notWritable
  }

  /// Older CN clients also had a known, unregistered Trials folder. Consult only file-type
  /// metadata for the fixed executable names; neither a path nor a marker can redirect the probe.
  func containsLocalMarker(in directory: URL, names: [String]) -> Bool {
    guard volumeIssue(for: directory) == nil, let path = DiagnosticEngineLog.localPath(directory) else { return false }
    let fd = open(path, O_SEARCH | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY)
    guard fd >= 0 else { return false }
    defer { close(fd) }
    return names.contains { name in
      guard !name.contains("/"), volumeIssue(for: directory.appending(path: name)) == nil else { return false }
      var st = stat()
      return fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 && st.st_mode & S_IFMT == S_IFREG
        && faccessat(fd, name, R_OK, AT_EACCESS | AT_SYMLINK_NOFOLLOW) == 0
    }
  }
}

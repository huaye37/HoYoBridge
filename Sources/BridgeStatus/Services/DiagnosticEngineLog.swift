import Darwin
import Foundation

/// Public event vocabulary. The export never contains the timestamp, code (which can
/// be a PID/port), client suffix, or any other substring copied from the engine log.
enum DiagnosticEngineEvent: String, Encodable, CaseIterable, Sendable {
  case localUpdateSpace = "update_space_local", fullPlanUpdateSpace = "update_space_full_plan"
  case reconnected = "engine_reconnected", portConflict = "debug_port_conflict"
  case prepareFailed = "engine_prepare_failed", started = "engine_started", exited = "engine_exited"
  case connected = "engine_connected", connectionTimedOut = "engine_connect_timeout"
  case stopTimedOut = "engine_stop_timeout", stopRequested = "engine_stop_request", stopWait = "engine_stop_wait"
  case listenerRemains = "engine_listener_remains_after_stop", stopFailed = "task_stop_failed"
  case diagnosticsOpened = "diagnostics_opened"
  case detached = "task_detached", detachedForUpdate = "paused_download_detached_for_launcher_update"
  case cleaned = "incomplete_download_cleaned", cleanupFailed = "incomplete_cleanup_failed"
  case migrating = "migration_started", migrated = "migration_succeeded", migrationFailed = "migration_failed"
  case publishingFailed = "migration_publish_failed", migrationCancelled = "migration_cancelled"

  private static let wireNames: [String: Self] = {
    let perClient: Set<Self> = [.detached, .detachedForUpdate, .cleaned, .cleanupFailed,
      .migrating, .migrated, .migrationFailed, .publishingFailed, .migrationCancelled]
    var names: [String: Self] = [:]
    for event in allCases {
      if perClient.contains(event) {
        for game in MiHoYoGame.allCases { names[event.rawValue + "_" + game.rawValue] = event }
      } else { names[event.rawValue] = event }
    }
    return names
  }()

  static func known(_ identifier: String) -> Self? { wireNames[identifier] }

  static func parse(_ line: Substring) -> Self? {
    // Exact format emitted by OfficialEngineDiagnostics. Ignore malformed or future records.
    let fields = line.split(separator: " ", omittingEmptySubsequences: false)
    guard fields.count == 3, fields[2].hasPrefix("code="), Int32(fields[2].dropFirst(5)) != nil
    else { return nil }
    let bytes = Array(fields[0].utf8)
    guard bytes.count == 20 else { return nil }
    for (b, pattern) in zip(bytes, "0000-00-00T00:00:00Z".utf8) {
      guard pattern == 48 ? (48...57).contains(b) : b == pattern else { return nil }
    }
    return known(String(fields[1]))
  }
}

enum DiagnosticLogAvailability: String, Error, Encodable, Sendable { case available, missing, unavailable }

struct DiagnosticEngineLog {
  static let byteLimit = 32 * 1024
  static let eventLimit = 30
  static let fileName = "official-engine.log"
  let storageRoot: URL
  var url: URL { storageRoot.appending(path: "Diagnostics").appending(path: Self.fileName) }

  func recentEvents() -> (DiagnosticLogAvailability, [DiagnosticEngineEvent]) {
    switch readTail() {
    case .success(let lines):
      return (.available, Array(lines.compactMap(DiagnosticEngineEvent.parse).suffix(Self.eventLimit)))
    case .failure(let reason): return (reason, [])
    }
  }

  /// One fixed file, no enumeration or follow-through to Wine, game or account logs.
  /// Open and validate the same inode; FIFO, links (including hard links) and devices aren't inputs.
  private func readTail() -> Result<[Substring], DiagnosticLogAvailability> {
    guard let dir = directory(create: false) else { return .failure(Self.readFailure()) }
    defer { close(dir) }
    var st = stat()
    guard fstatat(dir, Self.fileName, &st, AT_SYMLINK_NOFOLLOW) == 0 else { return .failure(Self.readFailure()) }
    guard Self.isPrivateRegularFile(st) else { return .failure(.unavailable) }
    let fd = openat(dir, Self.fileName, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { return .failure(Self.readFailure()) }
    defer { close(fd) }
    var actual = stat()
    guard fstat(fd, &actual) == 0, Self.isPrivateRegularFile(actual), actual.st_size >= 0,
      actual.st_dev == st.st_dev, actual.st_ino == st.st_ino else { return .failure(.unavailable) }
    let length = Int(min(Int64(Self.byteLimit), actual.st_size))
    guard length > 0 else { return .success([]) }
    let offset = actual.st_size - Int64(length)
    var data = Data(count: length)
    let count = data.withUnsafeMutableBytes { pread(fd, $0.baseAddress!, length, offset) }
    guard count == length else { return .failure(.unavailable) }
    if offset > 0 {
      guard let newline = data.firstIndex(of: 10) else { return .success([]) }
      data = Data(data.suffix(from: newline + 1))
    }
    return .success(String(decoding: data, as: UTF8.self).split(separator: "\n"))
  }

  /// Only the engine recorder calls this method, never the read-only collector. Both region
  /// recorders run on the main actor and refresh from disk, rather than replacing a sibling's history.
  @MainActor func append(_ identifier: String, code: Int32) -> Bool {
    guard DiagnosticEngineEvent.known(identifier) != nil else { return false }
    let prior: [Substring]
    switch readTail() {
    case .success(let lines): prior = lines.filter { DiagnosticEngineEvent.parse($0) != nil }
    case .failure(.missing): prior = []
    case .failure: return false
    }
    let entry = "\(ISO8601DateFormatter().string(from: Date())) \(identifier) code=\(code)"
    let data = Data((prior.suffix(127).map(String.init) + [entry]).joined(separator: "\n").utf8)
    guard let dir = directory(create: true) else { return false }
    defer { close(dir) }
    let temp = ".engine-" + UUID().uuidString
    let fd = openat(dir, temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard fd >= 0 else { return false }
    defer { _ = unlinkat(dir, temp, 0) }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    do { try file.write(contentsOf: data); try file.close() } catch { return false }
    return renameat(dir, temp, dir, Self.fileName) == 0
  }

  private static func isPrivateRegularFile(_ st: stat) -> Bool {
    (st.st_mode & S_IFMT) == S_IFREG && st.st_nlink == 1 && st.st_uid == geteuid()
  }

  private static func readFailure() -> DiagnosticLogAvailability { errno == ENOENT ? .missing : .unavailable }

  private func directory(create: Bool) -> Int32? {
    guard let path = Self.localPath(storageRoot), !storageRoot.lastPathComponent.isEmpty else {
      errno = EINVAL; return nil
    }
    let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY
    var root = open(path, flags)
    if root < 0, errno == ENOENT, create,
      let parentPath = Self.localPath(storageRoot.deletingLastPathComponent()) {
      let parent = open(parentPath, flags)
      guard parent >= 0 else { return nil }
      defer { close(parent) }
      let name = storageRoot.lastPathComponent
      guard mkdirat(parent, name, 0o700) == 0 || errno == EEXIST else { return nil }
      root = openat(parent, name, flags)
    }
    guard root >= 0 else { return nil }
    defer { close(root) }
    if create {
      guard mkdirat(root, "Diagnostics", 0o700) == 0 || errno == EEXIST else { return nil }
    }
    let result = openat(root, "Diagnostics", flags)
    return result >= 0 ? result : nil
  }

  /// Darwin exposes these system-owned aliases for temporary files. Do not resolve any
  /// user-controlled symlink to make it pass O_NOFOLLOW_ANY.
  static func localPath(_ url: URL) -> String? {
    let path = url.path
    guard url.isFileURL, url.host(percentEncoded: false).map({ $0.isEmpty || $0 == "localhost" }) ?? true,
      path.hasPrefix("/"), !path.utf8.contains(0), !url.pathComponents.contains(".."),
      !url.pathComponents.contains(".") else { return nil }
    if path == "/tmp" || path.hasPrefix("/tmp/") || path == "/var" || path.hasPrefix("/var/") {
      return "/private" + path
    }
    return path
  }
}

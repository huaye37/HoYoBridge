import CryptoKit
import Darwin
import Foundation

extension StarRailNetworkPatch {
  enum Failure: LocalizedError {
    case download, cache, directory, publish
    var errorDescription: String? {
      switch self {
      case .download: "补丁下载或校验失败。可重试，也可在「…」中选择直接更新。"
      case .cache: "本机缓存不可用，请检查空间和权限，或在「…」中选择直接更新。"
      case .directory: "游戏目录或更新计划已变化，请重新连接原磁盘并检查更新。"
      case .publish: "网络盘未能接收完整补丁。本机缓存已保留，可重试或在「…」中选择直接更新。"
      }
    }
  }

  typealias Report = @Sendable (String, UInt64) async throws -> Void

  @MainActor
  final class Meter {
    private let start = ContinuousClock.now
    private var advance = ContinuousClock.now
    private var lastReport: ContinuousClock.Instant?
    private var counters = [String: UInt64]()
    private var transferred: UInt64 = 0
    private var restored: UInt64 = 0
    private var rate = OfficialProgressTracker.ByteRate()

    func reuse(_ bytes: UInt64, total: UInt64) -> OfficialTaskProgress {
      restored = bytes
      advance = .now
      return .init(title: "正在复用本机补丁", fraction: Double(bytes) / Double(total),
        detail: "已校验 \(OfficialProgressTracker.bytes(bytes)) / \(OfficialProgressTracker.bytes(total))",
        phaseStart: start, lastAdvance: advance)
    }

    func sample(name: String, bytes: UInt64, total: UInt64, copying: Bool) -> OfficialTaskProgress? {
      let now = ContinuousClock.now
      let old = counters[name] ?? 0
      guard bytes >= old else { return nil }
      counters[name] = bytes
      transferred += bytes - old
      if bytes > old { advance = now }
      let completed = restored + transferred
      if let lastReport, now - lastReport < .milliseconds(250), completed < total { return nil }
      lastReport = now
      let speed = rate.update(transferred, at: now)
      let formatted = OfficialProgressTracker.bytes
      return .init(title: copying ? "正在将补丁传到网络盘" : "正在下载补丁到本机",
        fraction: Double(completed) / Double(total),
        detail: "\(formatted(completed)) / \(formatted(total))",
        rates: speed.map { (copying ? "传输 " : "下载 ") + formatted($0) + "/s" },
        phaseStart: start, lastAdvance: advance)
    }
  }

  // Every file is checked again on a resumed run. Unfinished objects never
  // share a filename with verified objects or HYP's live cache.
  func download(to cache: URL, reuse: @Sendable (UInt64) async throws -> Void = { _ in },
    report: @escaping Report) async throws {
    guard GameClientDirectoryPolicy.isDirectDirectoryPath(cache) else { throw Failure.cache }
    try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    guard GameClientDirectoryPolicy.isDirectDirectoryPath(cache),
      let volume = try? InstallVolumeProbe.inspect(cache, isDefaultPreview: false),
      !volume.isNetwork, volume.isWritable else { throw Failure.cache }
    var pending = [Object]()
    var cached: UInt64 = 0
    for item in objects {
      try Task.checkCancellation()
      if try item.valid(at: cache.appending(path: item.name)) {
        cached += item.size
        try await reuse(cached)
      } else { pending.append(item) }
    }
    guard volume.freeDiskBytes >= pending.reduce(OfficialDownloadPolicy.reserve, { $0 + $1.size })
    else { throw Failure.cache }
    try await withThrowingTaskGroup(of: Void.self) { group in
      for (i, item) in pending.enumerated() {
        if i >= 3 { try await group.next() }
        try Task.checkCancellation()
        group.addTask { try await item.fetch(to: cache, report: report) }
      }
      try await group.waitForAll()
    }
  }

  // Keep an open descriptor for the original mount throughout the copy.
  // Only publish a whole directory, and never replace an existing pre-download.
  func publish(from cache: URL, to root: URL, identity: String, report: Report) async throws {
    guard GameClientDirectoryPolicy.isDirectDirectoryPath(root),
      GameClientDirectoryPolicy.isDirectDirectoryPath(cache) else { throw Failure.directory }
    let dir = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard dir >= 0 else { throw Failure.directory }
    defer { close(dir) }
    var metadata = stat()
    guard fstat(dir, &metadata) == 0, "\(metadata.st_dev):\(metadata.st_ino)" == identity,
      fstatat(dir, "ldiff", &metadata, AT_SYMLINK_NOFOLLOW) != 0, errno == ENOENT else { throw Failure.directory }
    let name = ".hoyobridge-patch-\(UUID())"
    guard mkdirat(dir, name, 0o700) == 0 else { throw Failure.publish }
    let folder = openat(dir, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard folder >= 0 else { unlinkat(dir, name, AT_REMOVEDIR); throw Failure.publish }
    var created = [String]()
    var published = false
    defer {
      if !published {
        for file in created { unlinkat(folder, file, 0) }
        unlinkat(dir, name, AT_REMOVEDIR)
      }
      close(folder)
    }
    for item in objects {
      try Task.checkCancellation()
      let output = openat(folder, item.name, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
      guard output >= 0 else { throw Failure.publish }
      created.append(item.name)
      let handle = FileHandle(fileDescriptor: output, closeOnDealloc: true)
      do {
        try await item.copyVerified(from: cache.appending(path: item.name), to: handle, report: report)
        try handle.synchronize()
        try handle.close()
      } catch {
        try? handle.close()
        try Task.checkCancellation()
        throw Failure.publish
      }
    }
    try Task.checkCancellation()
    var opened = stat()
    guard lstat(root.path, &metadata) == 0, "\(metadata.st_dev):\(metadata.st_ino)" == identity,
      fstat(folder, &opened) == 0, fstatat(dir, name, &metadata, AT_SYMLINK_NOFOLLOW) == 0,
      opened.st_dev == metadata.st_dev, opened.st_ino == metadata.st_ino else { throw Failure.publish }
    if renameatx_np(dir, name, dir, "ldiff", UInt32(RENAME_EXCL)) != 0 {
      // macOS smbfs returns ENOTSUP for RENAME_EXCL. Reserve the name
      // exclusively first. A nonempty directory cannot be replaced by rename.
      guard errno == ENOTSUP, mkdirat(dir, "ldiff", 0o700) == 0 else { throw Failure.publish }
      var reserved = stat()
      guard fstatat(dir, "ldiff", &reserved, AT_SYMLINK_NOFOLLOW) == 0,
        reserved.st_mode & S_IFMT == S_IFDIR else { throw Failure.publish }
      if renameat(dir, name, dir, "ldiff") != 0 {
        if fstatat(dir, "ldiff", &metadata, AT_SYMLINK_NOFOLLOW) == 0,
          metadata.st_dev == reserved.st_dev, metadata.st_ino == reserved.st_ino {
          unlinkat(dir, "ldiff", AT_REMOVEDIR)
        }
        throw Failure.publish
      }
    }
    published = true
  }

  func clearLocalCache(_ cache: URL) {
    guard GameClientDirectoryPolicy.isDirectDirectoryPath(cache) else { return }
    let fd = open(cache.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { return }
    defer { close(fd) }
    for item in objects { unlinkat(fd, item.name, 0) }
    rmdir(cache.path)
  }
}

extension StarRailNetworkPatch.Object {
  typealias Failure = StarRailNetworkPatch.Failure

  func reader(_ url: URL) throws -> FileHandle? {
    let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    if fd < 0 && errno == ENOENT { return nil }
    var st = stat()
    guard fd >= 0, fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_nlink == 1 else {
      if fd >= 0 { close(fd) }
      throw Failure.cache
    }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    guard st.st_size == size else { try handle.close(); return nil }
    return handle
  }

  func valid(at url: URL) throws -> Bool {
    guard let input = try reader(url) else { return false }
    defer { try? input.close() }
    var hash = Insecure.MD5()
    var count: UInt64 = 0
    while let chunk = try input.read(upToCount: 2_097_152), !chunk.isEmpty {
      try Task.checkCancellation()
      count += UInt64(chunk.count)
      guard count <= size else { return false }
      hash.update(data: chunk)
    }
    return count == size && matches(hash)
  }

  func matches(_ hash: Insecure.MD5) -> Bool {
    hash.finalize().map { String(format: "%02x", $0) }.joined() == name.suffix(32)
  }

  func copyVerified(from url: URL, to output: FileHandle, report: StarRailNetworkPatch.Report) async throws {
    guard let input = try reader(url) else { throw Failure.cache }
    defer { try? input.close() }
    var hash = Insecure.MD5()
    var count: UInt64 = 0
    while let chunk = try input.read(upToCount: 2_097_152), !chunk.isEmpty {
      try Task.checkCancellation()
      count += UInt64(chunk.count)
      guard count <= size else { throw Failure.cache }
      hash.update(data: chunk)
      try output.write(contentsOf: chunk)
      try await report(name, count)
    }
    guard count == size, matches(hash) else { throw Failure.cache }
  }

  func fetch(to cache: URL, report: StarRailNetworkPatch.Report) async throws {
    let part = cache.appending(path: ".\(UUID()).part")
    let dest = cache.appending(path: name)
    let fd = open(part.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { throw Failure.cache }
    let stream = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? stream.close(); unlink(part.path) }
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
    task.arguments = ["--disable", "--silent", "--fail", "--proto", "=https", "--no-insecure", "--no-location",
      "--connect-timeout", "10", "--speed-limit", "1024", "--speed-time", "45", "--max-time", "900",
      "--max-filesize", String(size), "--url", url.absoluteString]
    task.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "C"]
    task.standardOutput = stream
    task.standardInput = FileHandle.nullDevice
    task.standardError = FileHandle.nullDevice
    try Task.checkCancellation()
    try task.run()
    defer { if task.isRunning { task.terminate(); task.waitUntilExit() } }
    while task.isRunning {
      try await Task.sleep(for: .milliseconds(250))
      var st = stat()
      guard fstat(fd, &st) == 0, st.st_size >= 0, st.st_size <= size else { throw Failure.download }
      try await report(name, min(UInt64(st.st_size), size - 1))
    }
    try stream.close()
    guard task.terminationStatus == 0, try valid(at: part) else { throw Failure.download }
    try Task.checkCancellation()
    guard rename(part.path, dest.path) == 0 else { throw Failure.cache }
    try await report(name, size)
  }
}

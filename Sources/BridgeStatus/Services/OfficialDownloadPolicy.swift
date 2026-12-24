import BridgeCore
import CoreFoundation
import CryptoKit
import Darwin
import Foundation

/// The official engine owns network retries and chunks; never promote local file lengths to
/// verified progress. Only an exact regional record may authorize a write or completion.
enum OfficialDownloadPolicy {
  struct Failure: LocalizedError {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
  }

  static let reserve: UInt64 = 10_000_000_000

  static func bytes(_ value: Any?) -> UInt64? {
    let text: String
    if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { text = number.stringValue }
    else if let string = value as? String { text = string }
    else { return nil }
    guard !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
    return UInt64(text)
  }

  static func matches(_ record: [String: Any], client: MiHoYoGame) -> Bool {
    guard record["gameBiz"] as? String == client.officialBiz else { return false }
    if let package = record["package"] { return package as? String == client.officialPackage }
    // Older single-package clients omit the empty package. HI3 Global is NOT single-package.
    return client.officialPackage.isEmpty
  }

  static func record(in reply: Any?, client: MiHoYoGame) -> [String: Any]? {
    let records = reply as? [[String: Any]] ?? (reply as? [String: Any]).map { [$0] } ?? []
    let matching = records.filter { matches($0, client: client) }
    return matching.count == 1 ? matching[0] : nil
  }

  /// Metadata is returned by a scoped query; some HYP versions omit echoed request fields.
  static func metadataMatches(_ info: [String: Any], client: MiHoYoGame) -> Bool {
    (info["gameBiz"] == nil || info["gameBiz"] as? String == client.officialBiz)
      && (info["package"] == nil || info["package"] as? String == client.officialPackage)
  }

  static func requiredSpace(unzip: [Any?], staging: Any?) throws -> UInt64 {
    var total = reserve
    for (index, value) in (unzip + [staging ?? 0]).enumerated() {
      guard let amount = bytes(value), index == unzip.count || amount > 0 else {
        throw Failure("官方服务返回的安装空间无效，未开始写入。请重新检查安装信息。")
      }
      let (sum, overflow) = total.addingReportingOverflow(amount)
      guard !overflow else { throw Failure("官方安装空间数值超出范围，未开始写入。请重新检查安装信息。") }
      total = sum
    }
    return total
  }

  /// A cached patch can have no remaining download. That does not tell us
  /// how much space the installer will need to apply it. Only a missing
  /// estimate can be replaced; malformed or overflowing sizes stay errors.
  static func updateSpace(unzip: Any?, staging: Any?, resuming: Bool,
    fullPlan: (required: UInt64, resumeMinimum: UInt64)? = nil) throws -> UInt64? {
    func estimate(_ value: Any?) throws -> UInt64? {
      guard let value, !(value is NSNull), (value as? String) != "" else { return nil }
      guard let result = bytes(value) else {
        throw Failure("官方服务返回的更新空间无效，未开始写入。请重新检查更新。")
      }
      return result
    }
    // Absent staging is optional in the original schema. Explicit blanks
    // need a second source instead of silently turning into zero.
    let stagingBytes = try staging == nil ? 0 : estimate(staging)
    let unpack = try resuming ? nil : estimate(unzip)
    if let stagingBytes, resuming || (unpack ?? 0) > 0 {
      return try requiredSpace(unzip: unpack.map { [$0] } ?? [], staging: stagingBytes)
    }
    guard let fullPlan else { return nil }
    guard fullPlan.resumeMinimum >= reserve, fullPlan.required > fullPlan.resumeMinimum else {
      throw Failure("无法确认更新所需的磁盘空间，请稍后重试。")
    }
    let fallbackStaging = fullPlan.resumeMinimum - reserve
    let temporary = max(stagingBytes ?? 0, fallbackStaging)
    if resuming { return try requiredSpace(unzip: [], staging: temporary) }
    let payload = unpack.flatMap { $0 > 0 ? $0 : nil } ?? (fullPlan.required - fullPlan.resumeMinimum)
    return try requiredSpace(unzip: [payload], staging: temporary)
  }

  static func availableSpace(at url: URL) throws -> UInt64 {
    let volume: InstallVolumeSelection
    do { volume = try InstallVolumeProbe.inspect(url, isDefaultPreview: false) }
    catch { throw Failure("无法读取游戏磁盘容量，请确认安装磁盘已挂载、目录可访问后重试。") }
    guard volume.isWritable else { throw Failure("游戏目录不可写，请检查磁盘权限或更换安装位置。") }
    return volume.freeDiskBytes
  }
}

/// Both receipt formats use the same descriptor-relative, no-follow file checks.
enum OfficialPackageReceipt {
  enum Failure: LocalizedError { case manifest, content
    var errorDescription: String? {
      switch self {
      case .manifest: "本地官方文件清单缺失、不完整或格式无效，未确认安装完成。请校验并修复。"
      case .content: "本地游戏文件缺失、大小或摘要不符，未确认安装完成。请校验并修复。"
      }
    }
  }
  typealias Entry = PinnedPackageManifest.File
  typealias Progress = @Sendable (_ processed: UInt64, _ total: UInt64) -> Void

  static func verifyInstalled(at root: URL, client: MiHoYoGame, enginePrefix: URL,
    fetch: PetitPlanetReceipt.Fetch = PetitPlanetReceipt.fetch, progress: Progress? = nil) async throws {
    try Task.checkCancellation()
    guard client == .petitPlanet, PetitPlanetReceipt.needsManifest(at: root) else {
      return try verify(at: root, client: client, progress: progress, enginePrefix: enginePrefix)
    }
    try PetitPlanetReceipt.requireSupportedGame(at: root)
    let files = try await PetitPlanetReceipt.load(prefix: enginePrefix, fetch: fetch)
    try PetitPlanetReceipt.requireSupportedGame(at: root)
    let dir = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard dir >= 0 else { throw Failure.content }
    defer { close(dir) }
    try verify(files, directory: dir, executables: ["petitplanet.exe"], progress: progress) {
      try PetitPlanetReceipt.requireSupportedGame(at: root)
    }
  }

  static func verify(at root: URL, client: MiHoYoGame, progress: Progress? = nil, enginePrefix: URL? = nil) throws {
    try Task.checkCancellation()
    let dir = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard dir >= 0 else { throw Failure.content }
    defer { close(dir) }
    let manifest = try readList("pkg_version", directory: dir)
    let files = try readManifest(manifest)
    let executables = Set(client.executableNames.map { $0.lowercased() })
    if client == .zenlessZoneZeroGlobal, let enginePrefix,
      let categories = try? readList("file_category_launcher", directory: dir) {
      let excluded = ZenlessGlobalReceipt.exclusions(root: root, prefix: enginePrefix, files: files,
        manifest: manifest, categories: categories)
      if !excluded.isEmpty {
        return try verify(files.filter { !excluded.contains($0.remoteName) }, directory: dir,
          executables: executables, progress: progress) {
            guard let selected = ZenlessGlobalReceipt.selectedFiles(root: root, prefix: enginePrefix),
              Set(files.map(\.remoteName)).subtracting(selected) == excluded else { throw Failure.manifest }
          }
      }
    }
    try verify(files, directory: dir, executables: executables, progress: progress)
  }

  private static func readList(_ name: String, directory dir: Int32) throws -> Data {
    let manifest = try regularFile(at: [name], root: dir, failure: .manifest)
    defer { try? manifest.close() }
    let limit = 32 * 1_024 * 1_024
    var contents = Data()
    while let block = try manifest.read(upToCount: 256 * 1024), !block.isEmpty {
      try Task.checkCancellation()
      guard contents.count + block.count <= limit else { throw Failure.manifest }
      contents.append(block)
    }
    return contents
  }

  private static func readManifest(_ data: Data) throws -> [Entry] {
    var contents = data
    if contents.starts(with: [0xef, 0xbb, 0xbf]) { contents.removeFirst(3) }
    // Decode once without allocating a second collection of all line slices.
    // Release the bounded manifest buffer before hashing the game files.
    var files: [Entry] = []
    let decoder = JSONDecoder()
    var start = contents.startIndex
    while start < contents.endIndex {
      try Task.checkCancellation()
      let end = contents[start...].firstIndex(of: 10) ?? contents.endIndex
      let line = contents[start..<end]
      start = end + 1
      if line.allSatisfy({ $0 == 13 || $0 == 32 || $0 == 9 }) { continue }
      guard line.count <= 1_048_576, let entry = try? decoder.decode(Entry.self, from: line) else { throw Failure.manifest }
      files.append(entry)
    }
    return files
  }

  private static func verify(_ files: [Entry], directory dir: Int32, executables: Set<String>,
    progress: Progress?, confirmClient: () throws -> Void = {}) throws {
    var total: UInt64 = 0
    for entry in files {
      try Task.checkCancellation()
      let (sum, overflow) = total.addingReportingOverflow(entry.fileSize)
      guard !overflow else { throw Failure.manifest }
      total = sum
    }
    if total > 0 { progress?(0, total) }
    var processed: UInt64 = 0
    var nextUpdate = ContinuousClock.now
    var seen = Set<String>()
    // Reuse a fixed buffer across every file, including multi-GB data packs.
    let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 4 * 1_024 * 1_024, alignment: 64)
    defer { buffer.deallocate() }
    for entry in files {
      try verify(entry, directory: dir, seen: &seen, buffer: buffer) { count in
        processed += count
        guard let progress, processed < total, ContinuousClock.now >= nextUpdate else { return }
        nextUpdate = ContinuousClock.now.advanced(by: .milliseconds(200))
        progress(processed, total)
      }
    }
    // Reading the last block precedes its digest check and any trailing empty files.
    guard !executables.isDisjoint(with: seen) else { throw Failure.manifest }
    try confirmClient()
    try Task.checkCancellation()
    if total > 0 { progress?(total, total) }
  }

  private static func verify(_ entry: Entry, directory dir: Int32, seen: inout Set<String>,
    buffer: UnsafeMutableRawBufferPointer, didRead: (UInt64) -> Void) throws {
    try Task.checkCancellation()
    guard entry.md5.utf8.count == 32, entry.md5.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else { throw Failure.manifest }
    let path = entry.remoteName.replacingOccurrences(of: "\\", with: "/")
    let parts = path.components(separatedBy: "/")
    guard path.utf8.count <= 4096, !path.contains(":"), !path.contains("\0"),
      !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }),
      seen.insert(path.precomposedStringWithCanonicalMapping.lowercased()).inserted else { throw Failure.manifest }
    let file = try regularFile(at: parts, root: dir, failure: .content)
    defer { try? file.close() }
    var metadata = stat()
    guard fstat(file.fileDescriptor, &metadata) == 0, metadata.st_size >= 0,
      UInt64(metadata.st_size) == entry.fileSize else { throw Failure.content }
    var digest = Insecure.MD5()
    var remaining = entry.fileSize
    while remaining > 0 {
      try Task.checkCancellation()
      let count = Darwin.read(file.fileDescriptor, buffer.baseAddress, Int(min(UInt64(buffer.count), remaining)))
      if count < 0 && errno == EINTR { continue }
      guard count > 0 else { throw Failure.content }
      digest.update(bufferPointer: UnsafeRawBufferPointer(rebasing: buffer[..<count]))
      remaining -= UInt64(count)
      didRead(UInt64(count))
    }
    guard (try file.read(upToCount: 1) ?? Data()).isEmpty,
      digest.finalize().map({ String(format: "%02x", $0) }).joined() == entry.md5.lowercased() else { throw Failure.content }
  }

  private static func regularFile(at parts: [String], root: Int32, failure: Failure) throws -> FileHandle {
    var parent = root
    defer { if parent != root { close(parent) } }
    for name in parts.dropLast() {
      let next = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
      guard next >= 0 else { throw failure }
      if parent != root { close(parent) }
      parent = next
    }
    let fd = openat(parent, parts.last!, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { throw failure }
    var metadata = stat()
    guard fstat(fd, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG else {
      close(fd); throw failure
    }
    return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
  }
}

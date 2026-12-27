import CryptoKit
import Darwin
import Foundation

enum RuntimeAssetDownloadError: Error, LocalizedError {
  case unavailable, integrity, unsafeCache, storage
  var errorDescription: String? {
    switch self {
    case .unavailable: "无法下载运行组件，请检查网络后重试。"
    case .integrity: "运行组件校验失败，请稍后重试。"
    case .unsafeCache: "组件缓存不是可写的独立目录或包含异常文件；未覆盖原内容。请检查应用支持目录权限或恢复备份。"
    case .storage: "无法为组件和临时副本预留空间。请检查本机磁盘可用空间后重试。"
    }
  }
}

struct DownloadableRuntimeAsset: Sendable {
  let name: String
  let url: URL
  let size: UInt64
  let sha256: String
  var executable = false
}

/// Sample the current transfer, including intervals with no incoming data.
/// URLSession retains ownership of the temporary file and handles cancellation.
private final class RuntimeTransferMonitor: NSObject, URLSessionTaskDelegate {
  let report: @Sendable (Int64, Double) -> Void
  init(_ report: @escaping @Sendable (Int64, Double) -> Void) { self.report = report }

  func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
    Task { [weak task, report] in
      var previous: Int64 = 0
      var last = ProcessInfo.processInfo.systemUptime
      while let current = task, current.state != .completed && current.state != .canceling {
        try? await Task.sleep(for: .milliseconds(500))
        guard current.state == .running else { continue }
        let now = ProcessInfo.processInfo.systemUptime
        let bytes = max(0, current.countOfBytesReceived)
        report(bytes, Double(max(0, bytes - previous)) / max(0.001, now - last))
        (previous, last) = (bytes, now)
      }
    }
  }
}

actor RuntimeAssetDownload {
  static let shared = RuntimeAssetDownload()
  private let cache: URL
  private let cacheRoot: URL
  private let session: URLSession

  init(cache: URL? = nil,
       session: URLSession = .shared) {
    self.cacheRoot = cache ?? GameRuntimePaths.userStorageRoot
    self.cache = cache ?? GameRuntimePaths.userStorageRoot.appending(path: "RuntimeDownloads/v1", directoryHint: .isDirectory)
    self.session = session
  }

  func obtain(_ asset: DownloadableRuntimeAsset, progress: (@Sendable (Int64, Double) -> Void)? = nil) async throws -> URL {
    let manager = FileManager.default
    try Task.checkCancellation()
    guard !asset.name.isEmpty, asset.name != ".", asset.name != "..",
      !asset.name.contains("/"), !asset.name.utf8.contains(0) else { throw RuntimeAssetDownloadError.unsafeCache }
    let folder = RuntimeComponentPreflight.entry(at: cache, under: cacheRoot, directory: true, writable: true)
    guard folder == .missing || !folder.blocksUse else { throw RuntimeAssetDownloadError.unsafeCache }
    try manager.createDirectory(at: cache, withIntermediateDirectories: true)
    let destination = cache.appending(path: asset.name)
    func validCachedCopy() throws -> Bool {
      let entry = RuntimeComponentPreflight.entry(at: destination, under: cacheRoot, directory: false)
      if entry == .missing { return false }
      guard !entry.blocksUse else { throw RuntimeAssetDownloadError.unsafeCache }
      return try Self.matches(destination, asset: asset)
    }
    if try validCachedCopy() {
      if asset.executable { try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path) }
      return destination
    }
    let (required, overflow) = asset.size.multipliedReportingOverflow(by: 2)
    guard !overflow, let volume = try? InstallVolumeProbe.inspect(cache, isDefaultPreview: false),
      volume.isWritable, volume.freeDiskBytes >= required else { throw RuntimeAssetDownloadError.storage }
    let temporary = try await download(asset.url, monitor: progress.map(RuntimeTransferMonitor.init))
    defer { try? manager.removeItem(at: temporary) }
    guard try Self.matches(temporary, asset: asset) else { throw RuntimeAssetDownloadError.integrity }
    progress?(Int64(clamping: asset.size), 0)
    try Task.checkCancellation()
    let staging = cache.appending(path: ".\(asset.name).\(UUID().uuidString)")
    defer { try? manager.removeItem(at: staging) }
    try manager.copyItem(at: temporary, to: staging)
    if asset.executable { try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staging.path) }
    // Concurrent callers may have already published the same verified asset.
    try Task.checkCancellation()
    if try validCachedCopy() { return destination }
    guard rename(staging.path, destination.path) == 0 else {
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
    return destination
  }

  private func download(_ url: URL, monitor: RuntimeTransferMonitor?) async throws -> URL {
    for attempt in 0...1 {
      try Task.checkCancellation()
      do {
        let (file, response) = try await session.download(from: url, delegate: monitor)
        let status = (response as? HTTPURLResponse)?.statusCode
        if status == 200 { return file }
        try? FileManager.default.removeItem(at: file)
        guard attempt == 0, let status, [502, 503, 504].contains(status) else {
          throw RuntimeAssetDownloadError.unavailable
        }
      } catch let error as URLError {
        if error.code == .cancelled || Task.isCancelled { throw CancellationError() }
        guard attempt == 0, [.timedOut, .networkConnectionLost].contains(error.code) else {
          throw RuntimeAssetDownloadError.unavailable
        }
      } catch is CancellationError { throw CancellationError() }
      catch { throw RuntimeAssetDownloadError.unavailable }
      try await Task.sleep(for: .milliseconds(350))
    }
    throw RuntimeAssetDownloadError.unavailable
  }

  private static func matches(_ url: URL, asset: DownloadableRuntimeAsset) throws -> Bool {
    let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
    guard values.isRegularFile == true, let size = values.fileSize, UInt64(size) == asset.size else { return false }
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hash = SHA256()
    while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty {
      try Task.checkCancellation()
      hash.update(data: data)
    }
    return hash.finalize().map { String(format: "%02x", $0) }.joined() == asset.sha256
  }
}

enum RuntimeDownloadCatalog {
  private static let upstream = "https://raw.githubusercontent.com/yaagl/yet-another-anime-game-launcher/ca78abc29c2fc236261d088c6907d28cab6e9476/sidecar/"
  private static func asset(_ name: String, _ url: String, _ expectation: RuntimeAssetExpectation, executable: Bool = false) -> DownloadableRuntimeAsset {
    DownloadableRuntimeAsset(name: name, url: URL(string: url)!, size: expectation.byteSize, sha256: expectation.sha256, executable: executable)
  }
  static let wine = asset("wine-crossover-11.0-1-osx64-signed.tar.xz", "https://github.com/yaagl/anime-game-wine/releases/download/wine-crossover-11.0-1-signed/wine-crossover-11.0-1-osx64-signed.tar.xz", RuntimeAssetExpectations.pinned.wine)
  static let planetWine = asset("wine-devel-11.8-osx64-signed.tar.xz",
    "https://github.com/yaagl/anime-game-wine/releases/download/wine-11.8-signed/wine-devel-11.8-osx64-signed.tar.xz",
    .init(byteSize: 417_187_260, sha256: "42430b7e8398642d7121e7cbac0aa03ce7312b4500e4ddf7eb75a7c8f2407a9c"))
  static let dxmt = asset("dxmt-v0.80-builtin.tar.gz", "https://github.com/3Shain/dxmt/releases/download/v0.80/dxmt-v0.80-builtin.tar.gz", RuntimeAssetExpectations.pinned.dxmt)
  static let armDXMT = asset("dxmt-v0.81.tar.gz", "https://github.com/3Shain/dxmt/releases/download/v0.81/dxmt-v0.81.tar.gz",
    .init(byteSize: 35_092_578, sha256: "476e59eccd974c3dc74510ea8a9d8d923684414ff1a67c3c76d919cc05eccbe3"))
  static let arm1122 = asset("wine-11.22-alpha-1-arm64.tar.xz",
    "https://github.com/yaagl/anime-game-wine/releases/download/wine-11-22-alpha1/wine-11.22-alpha-1-arm64.tar.xz",
    .init(byteSize: 106_382_964, sha256: "45480533a1b4bb7cbf6d1dc2ae05dee4546b2e655dd064b661621c3efd506ba1"))
  static let arm12 = asset("wine-12-0-rc3-arm64-v0-8-0-alpha-1.tar.xz",
    "https://github.com/yaagl/anime-game-wine/releases/download/wine-12-0-rc3-alpha1/wine-12-0-rc3-arm64-v0-8-0-alpha-1.tar.xz",
    .init(byteSize: 118_246_984, sha256: "81a013eb2bac72c5057af0f88727d2680c01c577a91b50a86701875de65b0413"))
  static let steam64 = asset("steam64.exe", upstream + "protonextras/steam64.exe", RuntimeAssetExpectations.pinned.steam64)
  static let steam32 = asset("steam32.exe", upstream + "protonextras/steam32.exe", RuntimeAssetExpectations.pinned.steam32)
  static let client64 = asset("lsteamclient64.dll", upstream + "protonextras/lsteamclient64.dll", RuntimeAssetExpectations.pinned.lsteamclient64)
  static let client32 = asset("lsteamclient32.dll", upstream + "protonextras/lsteamclient32.dll", RuntimeAssetExpectations.pinned.lsteamclient32)
  static let extractor = asset("7zz", upstream + "7z/7zz", RuntimeAssetExpectation(byteSize: 5_229_328, sha256: "10bba361f87be5882e362df8f283646fb5fff1a7f63246149a5809be286897f5"), executable: true)
}

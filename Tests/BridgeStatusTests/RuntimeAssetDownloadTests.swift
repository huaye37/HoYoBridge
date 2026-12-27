import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import BridgeStatus

private final class RuntimeDownloadProtocol: URLProtocol, @unchecked Sendable {
  static let bytes = Data("verified runtime asset".utf8)
  static let requestCounts = Mutex<[String: Int]>([:])
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    let url = request.url!
    let count = Self.requestCounts.withLock { counts in
      counts[url.path, default: 0] += 1
      return counts[url.path]!
    }
    let transient = url.path.hasPrefix("/retry/") && count == 1
    let response = HTTPURLResponse(url: url, statusCode: transient ? 503 : 200, httpVersion: nil, headerFields: nil)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Self.bytes)
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}

struct RuntimeAssetDownloadTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_LIVE_WINE118"] == "1"))
  func downloadsPinnedPlanetWineWithProgress() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let downloader = RuntimeAssetDownload(cache: root)
    let samples = Mutex<[(Int64, Double)]>([])
    let asset = RuntimeDownloadCatalog.planetWine
    _ = try await downloader.obtain(asset) { bytes, rate in samples.withLock { $0.append((bytes, rate)) } }
    let values = samples.withLock { $0 }
    print("WINE_DOWNLOAD samples=\(values.count) bytes=\(values.last?.0 ?? 0)")
    #expect(values.contains { $0.0 > 0 && $0.0 < asset.size && $0.1 > 0 })
    #expect(values.last?.0 == Int64(asset.size))
  }

  @Test func transientStatusRetriesOnceWithoutLeavingPartialFiles() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = URL(string: "https://fixture.invalid/retry/\(UUID())")!
    defer { _ = RuntimeDownloadProtocol.requestCounts.withLock { $0.removeValue(forKey: url.path) } }
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [RuntimeDownloadProtocol.self]
    let data = RuntimeDownloadProtocol.bytes
    let asset = DownloadableRuntimeAsset(name: "component", url: url, size: UInt64(data.count),
      sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
    let downloaded = try await RuntimeAssetDownload(cache: root, session: URLSession(configuration: config)).obtain(asset)
    #expect(try Data(contentsOf: downloaded) == data)
    #expect(RuntimeDownloadProtocol.requestCounts.withLock { $0[url.path] } == 2)
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["component"])
  }

  @Test func insufficientSpaceAndUnexpectedCacheEntriesDoNotStartDownload() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let sentinel = root.appending(path: "component/keep")
    try FileManager.default.createDirectory(at: sentinel.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data([1]).write(to: sentinel)
    let url = URL(string: "https://fixture.invalid/blocked/\(UUID())")!
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [RuntimeDownloadProtocol.self]
    let downloader = RuntimeAssetDownload(cache: root, session: URLSession(configuration: config))
    for (name, expected) in [("component", RuntimeAssetDownloadError.unsafeCache), ("../file", .unsafeCache), ("huge", .storage)] {
      let asset = DownloadableRuntimeAsset(name: name, url: url, size: .max, sha256: "")
      await #expect(throws: expected) { try await downloader.obtain(asset) }
    }
    #expect(try Data(contentsOf: sentinel) == Data([1]))
    #expect(RuntimeDownloadProtocol.requestCounts.withLock { $0[url.path] } == nil)
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_LIVE_RUNTIME"] == "1"))
  func downloadsRealExtractorWhenRequested() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let downloader = RuntimeAssetDownload(cache: root)
    let file = try await downloader.obtain(RuntimeDownloadCatalog.extractor)
    #expect(FileManager.default.isExecutableFile(atPath: file.path))
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_FULL_RUNTIME"] == "1"))
  func downloadsRealRuntimeAssetsWhenRequested() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let downloader = RuntimeAssetDownload(cache: root)
    for asset in [RuntimeDownloadCatalog.wine, RuntimeDownloadCatalog.dxmt,
      RuntimeDownloadCatalog.steam64, RuntimeDownloadCatalog.steam32,
      RuntimeDownloadCatalog.client64, RuntimeDownloadCatalog.client32] {
      _ = try await downloader.obtain(asset)
    }
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_RUNTIME_INSTALL"] == "1"))
  func preparesRuntimeInIsolatedDirectoryWhenRequested() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let assets = try #require(RuntimePreparationAssets.resolve())
    try RuntimeAssetInstaller.install(assets: assets, storageRoot: root)
    #expect(FileManager.default.isExecutableFile(atPath:
      root.appending(path: "Runtimes/genshin-cn-crossover11-steam/wine/bin/wine").path))
    #expect(FileManager.default.fileExists(atPath:
      root.appending(path: "Prefixes/genshin-cn-crossover11-steam/.mgb-managed-runtime").path))
  }

  @Test func validatesBeforeCachingAndReusesVerifiedFiles() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [RuntimeDownloadProtocol.self]
    let downloader = RuntimeAssetDownload(cache: root, session: URLSession(configuration: configuration))
    let data = RuntimeDownloadProtocol.bytes
    let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    let asset = DownloadableRuntimeAsset(name: "asset", url: URL(string: "https://example.com/asset")!,
      size: UInt64(data.count), sha256: digest, executable: true)
    let path = try await downloader.obtain(asset)
    #expect(try Data(contentsOf: path) == data)
    #expect(try FileManager.default.attributesOfItem(atPath: path.path)[.posixPermissions] as? Int == 0o755)
    #expect(try await downloader.obtain(asset) == path)
    try Data("corrupted".utf8).write(to: path)
    #expect(try Data(contentsOf: await downloader.obtain(asset)) == data)
  }

  @Test func rejectsWrongHashWithoutCaching() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [RuntimeDownloadProtocol.self]
    let downloader = RuntimeAssetDownload(cache: root, session: URLSession(configuration: configuration))
    let asset = DownloadableRuntimeAsset(name: "asset", url: URL(string: "https://example.com/asset")!,
      size: UInt64(RuntimeDownloadProtocol.bytes.count), sha256: String(repeating: "0", count: 64))
    await #expect(throws: RuntimeAssetDownloadError.self) { try await downloader.obtain(asset) }
    #expect(!FileManager.default.fileExists(atPath: root.appending(path: "asset").path))
  }
}

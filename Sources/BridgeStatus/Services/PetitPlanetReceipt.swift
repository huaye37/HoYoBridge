import BridgeCore
import Darwin
import Foundation

/// HYP's hyg_cn 1.0.0 build MGbZdCUERe2N has no pkg_version. These are the two
/// receipts for the game and zh-cn selected by installPlan, never the game payload.
enum PetitPlanetReceipt {
  typealias Fetch = @Sendable (DownloadableRuntimeAsset) async throws -> URL

  enum Failure: LocalizedError {
    case unsupported, unavailable
    var errorDescription: String? {
      switch self {
      case .unsupported: "无法匹配星布谷地国服 1.0.0 的清单。请确认区服和游戏版本。需要更新星桥时，先选「结束任务，保留文件」。"
      case .unavailable: "未能取得或验证星布谷地官方清单。已保留游戏文件，请检查网络后重新连接任务。"
      }
    }
  }

  struct Depot: Sendable {
    let asset: DownloadableRuntimeAsset
    let decodedBytes: Int
    let fileCount: Int

    init(_ id: String, bytes: UInt64, sha256: String, decodedBytes: Int, fileCount: Int) {
      let base = "https://autopatchcn.hygxbgd.com/download/update/manifests/cxia5aiodips/20261119/1.0.0/MGbZdCUERe2N/"
      self.asset = DownloadableRuntimeAsset(name: id, url: URL(string: base + id)!, size: bytes, sha256: sha256)
      self.decodedBytes = decodedBytes
      self.fileCount = fileCount
    }

    func read(_ url: URL) throws -> [OfficialPackageReceipt.Entry] {
      let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
      guard fd >= 0 else { throw Failure.unavailable }
      let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
      defer { try? handle.close() }
      var metadata = stat()
      guard fstat(fd, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG,
        metadata.st_size == Int64(asset.size) else { throw Failure.unavailable }
      var data = Data()
      while let chunk = try handle.read(upToCount: Int(asset.size) + 1 - data.count), !chunk.isEmpty {
        try Task.checkCancellation()
        data.append(chunk)
        guard data.count <= asset.size else { throw Failure.unavailable }
      }
      guard data.count == asset.size else { throw Failure.unavailable }
      return try PinnedPackageManifest.files(in: data, sha256: asset.sha256,
        decodedBytes: decodedBytes, count: fileCount)
    }
  }

  static let depots = [
    Depot("manifest_9ce7b532db1595be_fbfee859631ee96e79e2a9cb00668561", bytes: 1_088_838,
      sha256: "1ebf9ec5664dc8adf7ecc2c81e3eb4e7746313f9e5deb06973e1281d63f7faf1", decodedBytes: 2_144_975, fileCount: 2_244),
    Depot("manifest_368cdead86526c42_726c3bd3c442530dcd8bed8797d90d25", bytes: 58_921,
      sha256: "25b10a45b8526631cc4af354b4fc250ff96dba2820260699bac5382441b6933c", decodedBytes: 109_134, fileCount: 14)
  ]

  static func needsManifest(at root: URL) -> Bool {
    var info = stat()
    // A malformed receipt, symlink or permission error must not enable the fallback.
    return lstat(root.appending(path: "pkg_version").path, &info) != 0 && errno == ENOENT
  }

  static func requireSupportedGame(at root: URL) throws {
    guard needsManifest(at: root), case .value(let config) = GameClientConfiguration.read(at: root),
      config.biz == MiHoYoGame.petitPlanet.officialBiz, (config.package ?? "").isEmpty,
      config.version == "1.0.0" else { throw Failure.unsupported }
  }

  static func fetch(_ asset: DownloadableRuntimeAsset) async throws -> URL {
    try await RuntimeAssetDownload.shared.obtain(asset)
  }

  static let cachePath = "drive_c/users/crossover/AppData/Roaming/miHoYo/HYP/1_1/modules/sophon/manifest"

  static func load(prefix: URL, fetch: Fetch) async throws -> [OfficialPackageReceipt.Entry] {
    var files = [OfficialPackageReceipt.Entry]()
    for depot in depots {
      try Task.checkCancellation()
      let cached = prefix.appending(path: cachePath).appending(path: depot.asset.name)
      if !RuntimeComponentPreflight.entry(at: cached, under: prefix, directory: false, size: depot.asset.size).blocksUse,
        let entries = try? depot.read(cached) {
        files += entries
      } else {
        try Task.checkCancellation()
        do {
          files += try depot.read(await fetch(depot.asset))
        } catch is CancellationError { throw CancellationError() }
        catch { try Task.checkCancellation(); throw Failure.unavailable }
      }
    }
    return files
  }
}

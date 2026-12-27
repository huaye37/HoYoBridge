import Darwin
import Foundation

/// A game or installer owns its extracted binaries. Only verified download archives are reusable.
enum WineOwner: Hashable, Sendable {
  case client(MiHoYoGame)
  case installer(GameClientRegion)
  case planetWine118

  var archive: DownloadableRuntimeAsset {
    self == .planetWine118 ? RuntimeDownloadCatalog.planetWine : RuntimeDownloadCatalog.wine
  }

  private static let wine118Assets: [RuntimeComponentPreflight.Asset] = [
    .init(component: .wine, path: "wine/bin/wine", expected: .init(byteSize: 31_920,
      sha256: "d0d11785d15d5ae2f2d974179fdacbe1d2fd58e81e7ebf7d8b825d06a58c0560")),
    .init(component: .wineserver, path: "wine/bin/wineserver", expected: .init(byteSize: 706_448,
      sha256: "2b2248754cf85a62311cee6d703c48dadd3c8628e927d2e2d5348af8129acf13")),
    .init(component: .wineboot, path: "wine/bin/wineboot", expected: .init(byteSize: 31_936,
      sha256: "afb984773da642117a981de1ca5a9d74c8901f119683566f3c0001bc108c82cd")),
  ] + RuntimeComponentPreflight.assets.filter { $0.component == .dxmt }

  func directory(under storage: URL) -> URL {
    let path = switch self {
    case .client(let game): "isolated-cx11-dxmt080-v1/game-" + game.rawValue
    case .installer(let region): "isolated-cx11-dxmt080-v1/installer-" + region.rawValue
    case .planetWine118: "isolated-wine118-dxmt080-v1/game-petitPlanet"
    }
    return storage.appending(path: "Runtimes/" + path, directoryHint: .isDirectory)
  }

  func checkedRoot(under storage: URL = GameRuntimePaths.userStorageRoot, verifyDigests: Bool = false) throws -> URL {
    let root = directory(under: storage)
    let state = RuntimeComponentPreflight.entry(at: root, under: storage, directory: true)
    if state == .missing { throw GameRuntimePathError.runtimeNotFound }
    guard !state.blocksUse else { throw RuntimePreflightFailure(check: .init(component: .wine, status: state)) }
    try validate(root: root, digests: verifyDigests || self == .planetWine118)
    return root
  }

  func validate(root: URL, digests: Bool) throws {
    let assets = self == .planetWine118 ? Self.wine118Assets : RuntimeComponentPreflight.assets
    for asset in assets where !asset.inPrefix {
      let status = RuntimeComponentPreflight.checkAsset(root.appending(path: asset.path), under: root,
        asset: asset, verifyDigest: digests)
      guard !status.blocksUse else { throw RuntimePreflightFailure(check: .init(component: asset.component, status: status)) }
    }
  }
}

actor IsolatedWine {
  static let shared = IsolatedWine()
  private var pending: [URL: Task<URL, Error>] = [:]

  func prepare(_ owner: WineOwner, under storage: URL = GameRuntimePaths.userStorageRoot,
    progress: (@Sendable (Int64, Double) -> Void)? = nil) async throws -> URL {
    let key = owner.directory(under: storage)
    if let pending = pending[key] { return try await pending.value }
    let task = Task.detached(priority: .userInitiated) {
      if let issue = LauncherPrerequisites.issue() { throw SharedRuntimePreparation.HostIssue(message: issue) }
      do { return try owner.checkedRoot(under: storage) }
      catch GameRuntimePathError.runtimeNotFound { }
      let local = RuntimePreparationAssets.resolve()
      let wine: URL, dxmt: URL
      if owner != .planetWine118, let local { wine = local.wineArchive }
      else { wine = try await RuntimeAssetDownload.shared.obtain(owner.archive, progress: progress) }
      if let local { dxmt = local.dxmtArchive }
      else { dxmt = try await RuntimeAssetDownload.shared.obtain(RuntimeDownloadCatalog.dxmt) }
      return try RuntimeAssetInstaller.installBinaries(for: owner, wine: wine, dxmt: dxmt, under: storage)
    }
    pending[key] = task
    defer { pending[key] = nil }
    // The optional Wine download is exclusive to the CN foreground trial.
    // Default client runtimes can be shared with secondary windows.
    if owner == .planetWine118 {
      return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }
    return try await task.value
  }
}

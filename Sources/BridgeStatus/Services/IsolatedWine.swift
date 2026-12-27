import Darwin
import Foundation

/// A game or installer owns its extracted binaries. Only verified download archives are reusable.
enum WineOwner: Hashable, Sendable {
  case client(MiHoYoGame, WineRuntime = .crossover)
  case installer(GameClientRegion)
  static let planetWine118 = Self.client(.petitPlanet, .wine118)

  var runtime: WineRuntime {
    if case .client(_, let runtime) = self { return runtime }
    return .crossover
  }
  var archive: DownloadableRuntimeAsset { runtime.archive }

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
    case .client(let game, let version): version.folder + "/game-" + game.rawValue
    case .installer(let region): "isolated-cx11-dxmt080-v1/installer-" + region.rawValue
    }
    return storage.appending(path: "Runtimes/" + path, directoryHint: .isDirectory)
  }

  func checkedRoot(under storage: URL = GameRuntimePaths.userStorageRoot, verifyDigests: Bool = false) throws -> URL {
    let root = directory(under: storage)
    let state = RuntimeComponentPreflight.entry(at: root, under: storage, directory: true)
    if state == .missing { throw GameRuntimePathError.runtimeNotFound }
    guard !state.blocksUse else { throw RuntimePreflightFailure(check: .init(component: .wine, status: state)) }
    try validate(root: root, digests: verifyDigests || runtime != .crossover)
    return root
  }

  func validate(root: URL, digests: Bool) throws {
    let assets: [RuntimeComponentPreflight.Asset]
    switch runtime {
    case .crossover: assets = RuntimeComponentPreflight.assets
    case .wine118: assets = Self.wine118Assets
    case .wine1122, .wine12:
      let bin = root.appending(path: "wine/bin")
      let fm = FileManager.default
      guard !RuntimeComponentPreflight.entry(at: bin, under: root, directory: true).blocksUse,
        (try? fm.destinationOfSymbolicLink(atPath: bin.appending(path: "wine").path)) == ARMRuntimeAssets.loader,
        (try? fm.destinationOfSymbolicLink(atPath: bin.appending(path: "wineboot").path)) == "wine"
      else { throw RuntimePreflightFailure(check: .init(component: .wine, status: .invalidPath)) }
      assets = (runtime == .wine12 ? ARMRuntimeAssets.wine12 : ARMRuntimeAssets.wine1122) + ARMRuntimeAssets.dxmt
    }
    for asset in assets where !asset.inPrefix {
      let status = RuntimeComponentPreflight.checkAsset(root.appending(path: asset.path), under: root,
        asset: asset, verifyDigest: digests, arm64: runtime.isARM)
      guard !status.blocksUse else { throw RuntimePreflightFailure(check: .init(component: asset.component, status: status)) }
    }
  }
}

actor IsolatedWine {
  static let shared = IsolatedWine()
  private var pending: [URL: Task<URL, Error>] = [:]
  private var waiters: [URL: Set<UUID>] = [:]

  private func leave(_ id: UUID, key: URL) {
    guard waiters[key]?.remove(id) != nil, waiters[key]?.isEmpty == true else { return }
    waiters[key] = nil
    pending[key]?.cancel()
  }

  func prepare(_ owner: WineOwner, under storage: URL = GameRuntimePaths.userStorageRoot,
    progress: (@Sendable (DownloadableRuntimeAsset, Int64, Double) -> Void)? = nil) async throws -> URL {
    let key = owner.directory(under: storage)
    try Task.checkCancellation()
    let id = UUID()
    waiters[key, default: []].insert(id)
    defer { leave(id, key: key) }
    let task = pending[key] ?? Task.detached(priority: .userInitiated) {
      if let issue = LauncherPrerequisites.issue() { throw SharedRuntimePreparation.HostIssue(message: issue) }
      do { return try owner.checkedRoot(under: storage) }
      catch GameRuntimePathError.runtimeNotFound { }
      let local = RuntimePreparationAssets.resolve()
      let wine: URL, dxmt: URL
      if owner.runtime == .crossover, let local { wine = local.wineArchive }
      else {
        wine = try await RuntimeAssetDownload.shared.obtain(owner.archive) { count, speed in
          progress?(owner.archive, count, speed)
        }
      }
      if !owner.runtime.isARM, let local { dxmt = local.dxmtArchive }
      else {
        dxmt = try await RuntimeAssetDownload.shared.obtain(owner.runtime.dxmt) { count, speed in
          progress?(owner.runtime.dxmt, count, speed)
        }
      }
      try Task.checkCancellation()
      return try RuntimeAssetInstaller.installBinaries(for: owner, wine: wine, dxmt: dxmt, under: storage)
    }
    pending[key] = task
    defer { if pending[key] == task { pending[key] = nil } }
    return try await withTaskCancellationHandler {
      let url = try await task.value
      try Task.checkCancellation()
      return url
    } onCancel: {
      Task { await self.leave(id, key: key) }
    }
  }
}

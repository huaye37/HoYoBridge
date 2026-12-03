import Darwin
import Foundation

/// A game or installer owns its extracted binaries. Only verified download archives are reusable.
enum WineOwner: Hashable, Sendable {
  case client(MiHoYoGame)
  case installer(GameClientRegion)

  func directory(under storage: URL) -> URL {
    let name = switch self {
    case .client(let game): "game-" + game.rawValue
    case .installer(let region): "installer-" + region.rawValue
    }
    return storage.appending(path: "Runtimes/isolated-cx11-dxmt080-v1/" + name, directoryHint: .isDirectory)
  }

  func checkedRoot(under storage: URL = GameRuntimePaths.userStorageRoot, verifyDigests: Bool = false) throws -> URL {
    let root = directory(under: storage)
    let state = RuntimeComponentPreflight.entry(at: root, under: storage, directory: true)
    if state == .missing { throw GameRuntimePathError.runtimeNotFound }
    guard !state.blocksUse else { throw RuntimePreflightFailure(check: .init(component: .wine, status: state)) }
    try Self.validate(root: root, digests: verifyDigests)
    return root
  }

  static func validate(root: URL, digests: Bool) throws {
    for asset in RuntimeComponentPreflight.assets where !asset.inPrefix {
      let status = RuntimeComponentPreflight.checkAsset(root.appending(path: asset.path), under: root,
        asset: asset, verifyDigest: digests)
      guard !status.blocksUse else { throw RuntimePreflightFailure(check: .init(component: asset.component, status: status)) }
    }
  }
}

actor IsolatedWine {
  static let shared = IsolatedWine()
  private var pending: [WineOwner: Task<URL, Error>] = [:]

  func prepare(_ owner: WineOwner) async throws -> URL {
    if let pending = pending[owner] { return try await pending.value }
    let task = Task.detached(priority: .userInitiated) {
      if let issue = LauncherPrerequisites.issue() { throw SharedRuntimePreparation.HostIssue(message: issue) }
      do { return try owner.checkedRoot() }
      catch GameRuntimePathError.runtimeNotFound { }
      let wine: URL, dxmt: URL
      if let local = RuntimePreparationAssets.resolve() {
        (wine, dxmt) = (local.wineArchive, local.dxmtArchive)
      } else {
        wine = try await RuntimeAssetDownload.shared.obtain(RuntimeDownloadCatalog.wine)
        dxmt = try await RuntimeAssetDownload.shared.obtain(RuntimeDownloadCatalog.dxmt)
      }
      return try RuntimeAssetInstaller.installBinaries(for: owner, wine: wine, dxmt: dxmt)
    }
    pending[owner] = task
    defer { pending[owner] = nil }
    return try await task.value
  }
}

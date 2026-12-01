import Foundation

/// CN/global official engines and the play button share one base runtime, not one prefix per caller.
actor SharedRuntimePreparation {
  static let shared = SharedRuntimePreparation(check: {
    if let issue = LauncherPrerequisites.issue() { throw HostIssue(message: issue) }
    _ = try GameRuntimePaths.resolveRuntime()
  }, install: {
    let assets = try await RuntimePreparationAssets.resolveOrDownload()
    try await Task.detached(priority: .userInitiated) { try RuntimeAssetInstaller.install(assets: assets) }.value
  })

  struct HostIssue: LocalizedError {
    let message: String
    var errorDescription: String? { message }
  }

  private let check: @Sendable () throws -> Void
  private let install: @Sendable () async throws -> Void
  private var preparation: Task<Void, Error>?

  init(check: @escaping @Sendable () throws -> Void, install: @escaping @Sendable () async throws -> Void) {
    self.check = check
    self.install = install
  }

  static func ensureReady() async throws { try await shared.prepareIfAbsent() }

  func prepareIfAbsent() async throws {
    try Task.checkCancellation()
    if let preparation {
      try await preparation.value
    } else {
      do { try check(); return }
      catch GameRuntimePathError.runtimeNotFound { /* Only a genuinely absent pair may be installed. */ }
      let work = Task { [install, check] in
        try await install()
        try check()
      }
      preparation = work
      defer { preparation = nil }
      try await work.value
    }
    // A caller that stopped waiting must not proceed to launch; another caller may still need the preparation.
    try Task.checkCancellation()
  }
}

import CryptoKit
import Darwin
import Foundation
import Synchronization
import Testing
@testable import BridgeStatus

/// Sparse fixture with a thin x86_64 Mach-O header. No game, Wine, or downloaded executable is run.
enum RuntimeLayoutFixture {
  static func populate(runtime: URL, prefix: URL) throws {
    let manager = FileManager.default
    let header = Data([0xcf,0xfa,0xed,0xfe, 7,0,0,1, 3,0,0,0, 2,0,0,0] + Array(repeating: 0, count: 16))
    for asset in RuntimeComponentPreflight.assets {
      let path = (asset.inPrefix ? prefix : runtime).appending(path: asset.path)
      try manager.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
      try (asset.checkArchitecture ? header : Data([0])).write(to: path)
      let handle = try FileHandle(forWritingTo: path)
      defer { try? handle.close() }
      try handle.truncate(atOffset: asset.expected.byteSize)
      if asset.executable { try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path.path) }
    }
  }
}

struct RuntimeComponentPreflightTests {
  @Test func unsupportedHostDoesNotAttemptTranslationAndMissingRosettaHasAnAction() {
    for (silicon, version) in [(false, 27), (true, 25)] {
      let issue = LauncherPrerequisites.issue(appleSilicon: silicon, systemMajor: version) {
        Issue.record("An unsupported host must not start any executable"); return .available
      }
      #expect(issue != nil)
    }
    #expect(LauncherPrerequisites.issue(appleSilicon: true, systemMajor: 26) { .unavailable }?.contains("Rosetta") == true)
    #expect(LauncherPrerequisites.issue(appleSilicon: true, systemMajor: 27) { .probeFailed }?.contains("无法执行") == true)
    #expect(LauncherPrerequisites.issue(appleSilicon: true, systemMajor: 27) { .available } == nil)
  }
  private func tempRoot() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    return root
  }

  @Test func ordinaryFilePermissionQuarantineAndWrongArchitecture() throws {
    let root = try tempRoot(); defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appending(path: "component")
    let bytes = Data("broken binary".utf8)
    try bytes.write(to: file)
    #expect(RuntimeComponentPreflight.entry(at: file, under: root, directory: false, executable: true) == .accessDenied)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
    #expect(RuntimeComponentPreflight.checkAsset(file, under: root,
      asset: try #require(RuntimeComponentPreflight.assets.first), verifyDigest: false) == .wrongArchitecture)
    let quarantine = "0081;0;TestFixture;"
    try #require(setxattr(file.path, "com.apple.quarantine", quarantine, quarantine.utf8.count, 0, 0) == 0)
    #expect(RuntimeComponentPreflight.entry(at: file, under: root, directory: false) == .quarantinePresent)
    #expect(!RuntimeComponentCheck.Status.quarantinePresent.blocksUse)
    #expect(getxattr(file.path, "com.apple.quarantine", nil, 0, 0, 0) >= 0)
  }

  @Test func damagedBytesOfTheSameLengthAppearOnlyOnDigestVerification() throws {
    let root = try tempRoot(); defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appending(path: "stub")
    let expected = Data("good".utf8)
    let digest = SHA256.hash(data: expected).map { String(format: "%02x", $0) }.joined()
    let asset = RuntimeComponentPreflight.Asset(component: .steam, path: "stub",
      expected: .init(byteSize: UInt64(expected.count), sha256: digest))
    try expected.write(to: file)
    #expect(RuntimeComponentPreflight.checkAsset(file, under: root, asset: asset, verifyDigest: true) == .digestVerified)
    let flag = "0081;0;Fixture;"
    try #require(setxattr(file.path, "com.apple.quarantine", flag, flag.utf8.count, 0, 0) == 0)
    #expect(RuntimeComponentPreflight.checkAsset(file, under: root, asset: asset, verifyDigest: true) == .digestVerifiedWithQuarantine)
    try #require(removexattr(file.path, "com.apple.quarantine", 0) == 0)
    try Data("oops".utf8).write(to: file)
    #expect(RuntimeComponentPreflight.checkAsset(file, under: root, asset: asset, verifyDigest: false) == .checked)
    #expect(RuntimeComponentPreflight.checkAsset(file, under: root, asset: asset, verifyDigest: true) == .mismatch)
  }

  @Test func missingDanglingAndRedirectedComponentsAreDistinct() throws {
    let root = try tempRoot(); defer { try? FileManager.default.removeItem(at: root) }
    let path = root.appending(path: "wine")
    #expect(RuntimeComponentPreflight.entry(at: path, under: root, directory: true) == .missing)
    try FileManager.default.createSymbolicLink(at: path, withDestinationURL: root.appending(path: "unrelated"))
    #expect(RuntimeComponentPreflight.entry(at: path.appending(path: "bin/wine"), under: root, directory: false) == .invalidPath)
    #expect(RuntimeComponentPreflight.entry(at: root.deletingLastPathComponent(), under: root, directory: true) == .invalidPath)
  }

  @Test func reportDoesNotWalkNonlocalOrAbsentRuntimeMounts() {
    let root = URL(fileURLWithPath: "/Volumes/RuntimeFixture/Support")
    for volumes in [DiagnosticVolumes(mounts: [("/", true), ("/Volumes/RuntimeFixture", false)]),
      DiagnosticVolumes(mounts: [("/", true)])] {
      let checks = RuntimeComponentPreflight.managedChecks(under: root, volumes: volumes)
      #expect(checks.count == RuntimeComponentCheck.Component.allCases.count)
      #expect(checks.allSatisfy { $0.status == .notInspected })
    }
  }

  @Test func secondPublicationCannotRemoveEitherExistingDirectory() throws {
    let root = try tempRoot(); defer { try? FileManager.default.removeItem(at: root) }
    let manager = FileManager.default
    let runtime = root.appending(path: "staged-r"), prefix = root.appending(path: "staged-p")
    let destR = root.appending(path: "target/runtime"), destP = root.appending(path: "target/prefix")
    for dir in [runtime, prefix, destP] { try manager.createDirectory(at: dir, withIntermediateDirectories: true) }
    let sentinel = destP.appending(path: "keep")
    try Data([42]).write(to: sentinel)
    #expect(throws: RuntimeAssetInstallerError.self) {
      try RuntimeAssetInstaller.publishNewEnvironment(runtime: runtime, prefix: prefix, toRuntime: destR, toPrefix: destP, under: root)
    }
    #expect(!manager.fileExists(atPath: destR.path))
    #expect(manager.fileExists(atPath: runtime.path))
    #expect(try Data(contentsOf: sentinel) == Data([42]))
  }

  @Test func concurrentEnginesShareFirstInstallAndCallerRechecks() async throws {
    let calls = Mutex((ready: false, installs: 0))
    let shared = SharedRuntimePreparation(check: {
      if !calls.withLock({ $0.ready }) { throw GameRuntimePathError.runtimeNotFound }
    }, install: {
      await Task.yield()
      calls.withLock { $0.installs += 1; $0.ready = true }
    })
    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0..<8 { group.addTask { try await shared.prepareIfAbsent() } }
      try await group.waitForAll()
    }
    #expect(calls.withLock { $0.installs } == 1)
  }

  @Test func invalidExistingRuntimeNeverInvokesInstallerAndFailedInstallIsRetryable() async throws {
    let calls = Mutex(0)
    let issue = RuntimePreflightFailure(check: .init(component: .receipt, status: .mismatch))
    let blocked = SharedRuntimePreparation(check: { throw issue }, install: { calls.withLock { $0 += 1 } })
    await #expect(throws: issue) { try await blocked.prepareIfAbsent() }
    #expect(calls.withLock { $0 } == 0)
    let retry = SharedRuntimePreparation(check: {
      if calls.withLock({ $0 }) < 2 { throw GameRuntimePathError.runtimeNotFound }
    }, install: {
      let first = calls.withLock { $0 += 1; return $0 == 1 }
      if first { throw RuntimeAssetDownloadError.integrity }
    })
    await #expect(throws: RuntimeAssetDownloadError.integrity) { try await retry.prepareIfAbsent() }
    try await retry.prepareIfAbsent()
    #expect(calls.withLock { $0 } == 2)
  }
}

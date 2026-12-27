import Foundation
import Testing
@testable import BridgeStatus

struct NetworkPatchTests {
  private func selection(_ root: URL, voice: String = "zh-cn", total: String = "4533391635",
    biz: String = "hkrpg_cn") -> StarRailNetworkPatch.Selection? {
    .init(info: ["gameBiz": biz, "package": "", "status": "need_update", "result": "success",
      "installPath": "Z:" + root.path.replacingOccurrences(of: "/", with: "\\"), "version": "4.7.0",
      "gamePackage": ["size": "4306250502"], "packageSize": total,
      "voicePackages": [["lang": voice, "size":"227141133", "required":true]]],
      source: "4.7.0", target: "4.8.0", directory: root)
  }

  @Test func selectionMustMatchRegionVoiceAndExactEngineBudget() {
    let root = FileManager.default.temporaryDirectory
    #expect(selection(root)?.total == 4_533_391_635)
    #expect(selection(root, voice: "ja-jp") == nil)
    #expect(selection(root, total: "4533391634") == nil)
    #expect(selection(root, biz: "hkrpg_global") == nil)
  }

  @Test func publicationChecksContentAndNeverReplacesAnExistingCache() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
    let cache = root.appending(path: "local")
    try fm.createDirectory(at: cache, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let id = try #require(await OfficialGameInstaller.directoryIdentity(root))
    let item = StarRailNetworkPatch.Object(name: "0123456789abcdef_900150983cd24fb0d6963f7d28e17f72",
      size: 3, url: URL(string: "https://example.invalid")!)
    let plan = StarRailNetworkPatch(objects: [item], total: 3)
    let source = cache.appending(path: item.name)
    let published = root.appending(path: "ldiff/" + item.name)
    try Data("bad".utf8).write(to: source)
    await #expect(throws: StarRailNetworkPatch.Failure.self) {
      try await plan.publish(from: cache, to: root, identity: id) { _, _ in }
    }
    try Data("abc".utf8).write(to: source)
    await #expect(throws: StarRailNetworkPatch.Failure.self) {
      try await plan.publish(from: cache, to: root, identity: "stale") { _, _ in }
    }
    let interrupted = Task {
      try await plan.publish(from: cache, to: root, identity: id) { _, _ in
        withUnsafeCurrentTask { $0?.cancel() }
      }
    }
    await #expect(throws: CancellationError.self) { try await interrupted.value }
    #expect(try fm.contentsOfDirectory(atPath: root.path) == ["local"])
    try await plan.publish(from: cache, to: root, identity: id) { _, _ in }
    #expect(try Data(contentsOf: published) == Data("abc".utf8))
    try Data("old".utf8).write(to: published)
    await #expect(throws: StarRailNetworkPatch.Failure.self) {
      try await plan.publish(from: cache, to: root, identity: id) { _, _ in }
    }
    #expect(try Data(contentsOf: published) == Data("old".utf8))
    #expect(try Data(contentsOf: source) == Data("abc".utf8))
  }

  @Test func symlinkCacheCannotRedirectPublication() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
    let cache = root.appending(path: "local")
    try fm.createDirectory(at: cache, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try fm.createSymbolicLink(at: root.appending(path: "ldiff"), withDestinationURL: cache)
    let id = try #require(await OfficialGameInstaller.directoryIdentity(root))
    let plan = StarRailNetworkPatch(objects: [], total: 0)
    await #expect(throws: StarRailNetworkPatch.Failure.self) {
      try await plan.publish(from: cache, to: root, identity: id) { _, _ in }
    }
    #expect(try fm.contentsOfDirectory(atPath: cache.path).isEmpty)
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_RAIL_CACHE"] != nil))
  func disposableCacheRoundTrip() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["MGB_TEST_RAIL_CACHE"])
    // SQLite OPEN_NOFOLLOW also rejects macOS's /var -> private/var alias.
    let root = URL(fileURLWithPath: path.hasPrefix("/var/") ? "/private" + path : path)
    let fm = FileManager.default
    try #require(root.resolvingSymlinksInPath().deletingLastPathComponent().path ==
      fm.temporaryDirectory.resolvingSymlinksInPath().path && root.lastPathComponent.hasPrefix("hb-nas-stage."))
    let cache = root.appending(path: "cache")
    let output: URL
    if let path = ProcessInfo.processInfo.environment["MGB_TEST_RAIL_SMB_PARENT"] {
      let parent = URL(fileURLWithPath: path, isDirectory: true)
      try #require(GameClientDirectoryPolicy.isDirectDirectoryPath(parent))
      try #require(parent.lastPathComponent.hasPrefix(".hb-nas-stage-"))
      try #require(try InstallVolumeProbe.inspect(parent, isDefaultPreview: false).isNetwork)
      output = parent.appending(path: "output")
    } else { output = root.appending(path: "output") }
    let selection = try #require(selection(output))
    let plan = try #require(try StarRailNetworkPatch.resolve(prefix: root.appending(path: "prefix"), selection: selection))
    try #require(plan.objects.count == 71 && plan.total == 4_533_391_635)
    try #require(try plan.objects.allSatisfy { try $0.valid(at: cache.appending(path: $0.name)) })
    try fm.createDirectory(at: output, withIntermediateDirectories: false)
    let identity = try #require(await OfficialGameInstaller.directoryIdentity(output))
    try await plan.download(to: cache, report: { _, _ in Issue.record("Unexpected second download") })
    try await plan.publish(from: cache, to: output, identity: identity) { _, _ in }
    #expect(try fm.contentsOfDirectory(atPath: output.appending(path: "ldiff").path).count == 71)
  }
}

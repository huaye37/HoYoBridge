import Foundation
import Testing
@testable import BridgeStatus

struct PlanetSecondCopyTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_SECOND_PLANET_RESOURCES"] != nil))
  @MainActor func startsAndStopsOnlyTheSecondClient() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["MGB_TEST_SECOND_PLANET_RESOURCES"])
    let launcher = MiHoYoGameLaunchService(isSecondPlanet: true, resourceURL: URL(fileURLWithPath: path))
    launcher.launch(.petitPlanet)
    var attached = false
    for _ in 0..<120 {
      if case .failed = launcher.state { break }
      if case .unavailable = launcher.state { break }
      if launcher.state == .running, let log = launcher.latestLogURL,
        (try? String(contentsOf: log, encoding: .utf8))?.contains("MGB_WINDOW attached;") == true {
        attached = true; break
      }
      try await Task.sleep(for: .seconds(1))
    }
    #expect(attached, Comment(rawValue: "Second window state: \(launcher.state)"))
    if launcher.occupied { launcher.stop() }
    for _ in 0..<40 where launcher.occupied { try await Task.sleep(for: .milliseconds(500)) }
    #expect(launcher.state == .ready)
  }

  @Test func createsIndependentPayloadWithoutPrivateStateAndRefreshesOnVersionChange() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let source = root.appending(path: "main"), data = source.appending(path: "PetitPlanet_Data")
    for name in ["SDKCaches", "webCaches", "Persistent/PhotoTempAlbum", "Persistent/AudioAssets"] {
      let dir = data.appending(path: name)
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      try Data([1]).write(to: dir.appending(path: "sample"))
    }
    let original = source.appending(path: "PetitPlanet.exe"), storage = root.appending(path: "storage")
    try Data([1,2]).write(to: original)
    func config(_ v: String) throws { try Data("game_biz=hyg_cn\ngame_version=\(v)".utf8).write(to: source.appending(path: "config.ini")) }
    try config("1.0.0")
    let copy = try PlanetSecondCopy.prepare(source: source, storage: storage)
    let copiedData = copy.deletingLastPathComponent().appending(path: "PetitPlanet_Data")
    for name in ["SDKCaches", "webCaches", "Persistent/PhotoTempAlbum"] {
      #expect(!fm.fileExists(atPath: copiedData.appending(path: name).path))
    }
    #expect(fm.fileExists(atPath: copiedData.appending(path: "Persistent/AudioAssets/sample").path))
    try Data([3]).write(to: copy)
    #expect(try Data(contentsOf: original) == Data([1,2]))
    #expect(try PlanetSecondCopy.prepare(source: source, storage: storage) == copy)
    try config("1.0.1")
    #expect(try PlanetSecondCopy.prepare(source: source, storage: storage) != copy)
    try config("../bad")
    #expect(throws: PlanetSecondCopy.Failure.self) { try PlanetSecondCopy.prepare(source: source, storage: storage) }
  }
}

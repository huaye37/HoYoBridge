import Foundation
import Testing
@testable import BridgeStatus

struct PetitPlanetReceiptTests {
  private func fixture(_ config: String = "game_biz=hyg_cn\ngame_version=1.0.0") throws -> URL {
    let root = FileManager.default.temporaryDirectory.appending(path: "星布谷地 测试 \(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    try Data(config.utf8).write(to: root.appending(path: "config.ini"))
    return root
  }

  @Test(arguments: ["game_biz=hyg_global\ngame_version=1.0.0", "game_biz=hyg_cn\ngame_version=1.0.1",
                    "game_version=1.0.0", "game_biz=hyg_cn\ngame_version=1.0.0\npackage=other"])
  func unknownOrWrongClientDoesNotFetch(config: String) async throws {
    let root = try fixture(config)
    defer { try? FileManager.default.removeItem(at: root) }
    await #expect(throws: PetitPlanetReceipt.Failure.unsupported) {
      try await OfficialPackageReceipt.verifyInstalled(at: root, client: .petitPlanet, enginePrefix: root) { _ in
        Issue.record("Unsupported client requested a receipt")
        throw CancellationError()
      }
    }
  }

  @Test(arguments: ["link", "malformed", "global", "another-game"])
  func fallbackCannotMaskInvalidReceiptOrChangeOtherClients(mode: String) async throws {
    let root = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let receipt = root.appending(path: "pkg_version")
    if mode == "link" { try FileManager.default.createSymbolicLink(at: receipt, withDestinationURL: root.appending(path: "missing")) }
    if mode == "malformed" { try Data("{}".utf8).write(to: receipt) }
    let game: MiHoYoGame = mode == "global" ? .petitPlanetGlobal : mode == "another-game" ? .starRail : .petitPlanet
    await #expect(throws: OfficialPackageReceipt.Failure.manifest) {
      try await OfficialPackageReceipt.verifyInstalled(at: root, client: game, enginePrefix: root) { _ in
        Issue.record("Unexpected receipt fallback")
        throw CancellationError()
      }
    }
  }

  @Test func rejectsChangedReceiptAndPropagatesCancellation() async throws {
    let root = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let cache = root.appending(path: PetitPlanetReceipt.cachePath)
    try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
    let asset = try #require(PetitPlanetReceipt.depots.first?.asset)
    let bad = cache.appending(path: asset.name)
    try Data(repeating: 0, count: Int(asset.size)).write(to: bad)
    await #expect(throws: PetitPlanetReceipt.Failure.unavailable) {
      try await OfficialPackageReceipt.verifyInstalled(at: root, client: .petitPlanet, enginePrefix: root) { _ in bad }
    }
    await #expect(throws: CancellationError.self) {
      try await OfficialPackageReceipt.verifyInstalled(at: root, client: .petitPlanet, enginePrefix: root) { _ in
        throw CancellationError()
      }
    }
  }

  // A local copy of the published manifests is sufficient. No network or engine is started.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_PLANET_RECEIPTS"] != nil))
  func verifyOfficialInstallationReadOnly() async throws {
    let env = ProcessInfo.processInfo.environment
    let receipts = URL(fileURLWithPath: try #require(env["MGB_TEST_PLANET_RECEIPTS"]))
    let game = URL(fileURLWithPath: try #require(env["MGB_TEST_PLANET_RECEIPT_SOURCE"]))
    let prefix = try fixture()
    defer { try? FileManager.default.removeItem(at: prefix) }
    let cache = prefix.appending(path: PetitPlanetReceipt.cachePath)
    try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
    let main = try #require(PetitPlanetReceipt.depots.first?.asset)
    try FileManager.default.copyItem(at: receipts.appending(path: main.name), to: cache.appending(path: main.name))
    let fetch: PetitPlanetReceipt.Fetch = { asset in
      #expect(asset.name == PetitPlanetReceipt.depots.last?.asset.name)
      return receipts.appending(path: asset.name)
    }
    let files = try await PetitPlanetReceipt.load(prefix: prefix, fetch: fetch)
    #expect(files.count == 2_258)
    #expect(files.reduce(UInt64(0)) { $0 + $1.fileSize } == 15_031_539_590)
    try await OfficialPackageReceipt.verifyInstalled(at: game, client: .petitPlanet, enginePrefix: prefix, fetch: fetch)
  }
}

import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import BridgeStatus

struct OfficialReceiptProgressTests {
  private final class Samples: Sendable {
    private let storage = Mutex<[(processed: UInt64, total: UInt64)]>([])
    func record(_ processed: UInt64, _ total: UInt64) {
      storage.withLock { $0.append((processed, total)) }
    }
    var values: [(processed: UInt64, total: UInt64)] { storage.withLock { $0 } }
  }

  private func fixture(_ files: [(String, Data)]) throws -> URL {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    do {
      var manifest = Data([0xef, 0xbb, 0xbf])
      for (name, data) in files {
        try data.write(to: root.appending(path: name))
        let md5 = Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if manifest.count > 3 { manifest.append(Data("\r\n \t\r\n".utf8)) }
        manifest.append(try JSONSerialization.data(withJSONObject: [
          "remoteName": name, "fileSize": data.count, "md5": md5
        ]))
      }
      try manifest.write(to: root.appending(path: "pkg_version"))
      return root
    } catch {
      try? FileManager.default.removeItem(at: root)
      throw error
    }
  }

  @Test func reportsBytesDuringLargeFilesAndOnlyOneFinalSample() async throws {
    let game = MiHoYoGame.petitPlanet
    let large = Data(repeating: 7, count: 4 * 1_024 * 1_024 + 17)
    let root = try fixture([(game.executableNames[0], large), ("other", Data([1, 2, 3])), ("empty", Data())])
    defer { try? FileManager.default.removeItem(at: root) }
    let samples = Samples()
    try await OfficialPackageReceipt.verifyInstalled(at: root, client: game, enginePrefix: root,
      fetch: { _ in Issue.record("Unexpected manifest fetch"); throw CancellationError() }, progress: samples.record)
    let total = UInt64(large.count + 3)
    let values = samples.values
    #expect(values.allSatisfy { $0.total == total })
    #expect(values.first?.processed == 0)
    #expect(values.contains { $0.processed > 0 && $0.processed < UInt64(large.count) })
    #expect(zip(values, values.dropFirst()).allSatisfy { $0.0.processed < $0.1.processed })
    #expect(values.last?.processed == total)
  }

  @Test(arguments: ["digest", "trailing-empty", "missing-executable"])
  func failedChecksNeverReportCompletion(_ problem: String) throws {
    let game = MiHoYoGame.starRail
    let name = problem == "missing-executable" ? "other" : game.executableNames[0]
    let root = try fixture([(name, Data([1])), ("last", Data([2, 3])), ("empty", Data())])
    defer { try? FileManager.default.removeItem(at: root) }
    if problem == "digest" { try Data([3, 2]).write(to: root.appending(path: "last")) }
    if problem == "trailing-empty" { try FileManager.default.removeItem(at: root.appending(path: "empty")) }
    let samples = Samples()
    let failure: OfficialPackageReceipt.Failure = problem == "missing-executable" ? .manifest : .content
    #expect(throws: failure) {
      try OfficialPackageReceipt.verify(at: root, client: game, progress: samples.record)
    }
    #expect(samples.values.first?.total == 3)
    #expect(samples.values.allSatisfy { $0.processed < $0.total })
  }

  @Test func cancellationDuringReadNeverReportsCompletion() async throws {
    let game = MiHoYoGame.starRail
    let root = try fixture([(game.executableNames[0], Data([1])), ("other", Data([2]))])
    defer { try? FileManager.default.removeItem(at: root) }
    let samples = Samples()
    let task = Task.detached {
      try OfficialPackageReceipt.verify(at: root, client: game) { processed, total in
        samples.record(processed, total)
        if processed > 0 { withUnsafeCurrentTask { $0?.cancel() } }
      }
    }
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(samples.values.map(\.processed) == [0, 1])
  }

  @Test func overflowingManifestIsRejectedBeforeReporting() throws {
    let root = try fixture([])
    defer { try? FileManager.default.removeItem(at: root) }
    let manifest = """
      {"remoteName":"a","fileSize":18446744073709551615,"md5":"d41d8cd98f00b204e9800998ecf8427e"}
      {"remoteName":"b","fileSize":1,"md5":"d41d8cd98f00b204e9800998ecf8427e"}
      """
    try Data(manifest.utf8).write(to: root.appending(path: "pkg_version"))
    let samples = Samples()
    #expect(throws: OfficialPackageReceipt.Failure.manifest) {
      try OfficialPackageReceipt.verify(at: root, client: .starRail, progress: samples.record)
    }
    #expect(samples.values.isEmpty)
  }
}

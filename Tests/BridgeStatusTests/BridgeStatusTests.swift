import Foundation
import Testing

@testable import BridgeStatus

@Suite("Bridge status demo")
struct BridgeStatusTests {
  @Test("observed snapshot keeps the reviewed aggregate values")
  func observedSnapshot() {
    let snapshot = ObservedManifestSnapshot.genshinOfficialCN

    #expect(snapshot.fileCount == 2_673)
    #expect(snapshot.chunkReferenceCount == 107_480)
    #expect(snapshot.uniqueChunkObjectCount == 107_325)
    #expect(snapshot.targetInstalledBytes == 124_827_264_431)
    #expect(snapshot.compressedManifestBytes == 8_521_303)
    #expect(snapshot.decompressedManifestBytes == 15_913_977)
  }

  @Test("demo states do not imply download or launch completion")
  func honestDeliveryStates() {
    let states = Dictionary(
      uniqueKeysWithValues: StatusDemoData.milestones.map { ($0.id, $0.state) })

    #expect(states["manifest"] == .verified)
    #expect(states["runtime"] == .foundation)
    #expect(states["download"] == .notStarted)
    #expect(states["launch"] == .notStarted)
  }
}

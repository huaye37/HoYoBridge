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
    #expect(snapshot.uniqueChunkObjectBytes == 121_185_381_917)
    #expect(snapshot.targetInstalledBytes == 124_827_264_431)
    #expect(snapshot.compressedManifestBytes == 8_521_303)
    #expect(snapshot.decompressedManifestBytes == 15_913_977)
  }

  @Test("download plan uses checked conservative peak space")
  func downloadPlanSpace() {
    let plan = DownloadSpacePlan.genshinOfficialCNInitialInstall

    #expect(plan.requiredPeakBytes == 266_012_646_348)
    #expect(
      plan.readiness(freeDiskBytes: 300_000_000_000)
        == .ready(remainingBytes: 33_987_353_652))
    #expect(
      plan.readiness(freeDiskBytes: 200_000_000_000)
        == .insufficient(missingBytes: 66_012_646_348))
    #expect(plan.readiness(freeDiskBytes: nil) == .unknown)
  }

  @Test("download plan fails closed on aggregate overflow")
  func downloadPlanOverflow() {
    let plan = DownloadSpacePlan(
      resourceCacheBytes: .max,
      installedGameBytes: 1,
      safetyReserveBytes: 0
    )

    #expect(plan.requiredPeakBytes == nil)
    #expect(plan.readiness(freeDiskBytes: .max) == .unknown)
  }

  @Test("install volume selection remains a read-only preview")
  func installVolumeSelection() throws {
    let selection = try InstallVolumeProbe.inspect(
      FileManager.default.homeDirectoryForCurrentUser,
      isDefaultPreview: true
    )

    #expect(selection.isDefaultPreview)
    #expect(selection.freeDiskBytes > 0)
    #expect(!selection.directoryName.isEmpty)
    #expect(
      DownloadSpacePlan.genshinOfficialCNInitialInstall.readiness(
        freeDiskBytes: selection.freeDiskBytes
      ) != .unknown)
  }

  @Test("install volume probe rejects non-file locations")
  func rejectsRemoteInstallLocation() {
    #expect(throws: InstallVolumeProbeError.invalidLocation) {
      try InstallVolumeProbe.inspect(
        #require(URL(string: "https://example.com/install")),
        isDefaultPreview: false
      )
    }
  }

  @Test("demo states distinguish download completion from launch completion")
  func honestDeliveryStates() {
    let states = Dictionary(
      uniqueKeysWithValues: StatusDemoData.milestones.map { ($0.id, $0.state) })

    #expect(states["manifest"] == .verified)
    #expect(states["runtime"] == .foundation)
    #expect(states["download"] == .verified)
    #expect(states["launch"] == .blocked)
  }

  @Test("runtime snapshot records the safe launch boundary")
  func runtimeExperimentSnapshot() {
    let runtime = RuntimeExperimentSnapshot.genshinOfficialCN

    #expect(runtime.wineVersion == "11.0 / 11.4 / 11.8")
    #expect(runtime.dxmtVersion == "0.80")
    #expect(runtime.windowsVersion == "10.0.19045")
    #expect(runtime.launchAttemptCount == 5)
    #expect(runtime.blockerCode == "WDFLDR.SYS missing")
    #expect(!runtime.gameFilesModified)
    #expect(!runtime.systemSettingsModified)
  }

  @Test("downloaded game snapshot records the independently checked result")
  func downloadedGameSnapshot() {
    let download = DownloadedGameSnapshot.genshinOfficialCN

    #expect(download.version == "7.0.0")
    #expect(download.manifestFileCount == 2_673)
    #expect(download.installedBytes == 124_827_264_431)
    #expect(download.executableVerified)
    #expect(download.dataDirectoryVerified)
  }

  @Test("verified chunk probe snapshot records only safe aggregate evidence")
  func verifiedChunkProbeSnapshot() {
    let probe = VerifiedChunkProbeSnapshot.genshinOfficialCN

    #expect(probe.compressedBytes == 21)
    #expect(
      probe.sha256
        == "8a1c5ac944823490b4879b551f5862fe3718e96738f7f4e29490c280391b5391")
    #expect(probe.requestCount == 4)
    #expect(probe.compressedMD5Verified)
    #expect(probe.uncompressedMD5Verified)
    #expect(!probe.cacheRelativePath.contains("chunk_id"))
  }
}

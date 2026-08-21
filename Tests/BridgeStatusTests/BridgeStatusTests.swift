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

  @Test("demo states record the verified launch and remaining acceptance")
  func honestDeliveryStates() {
    let states = Dictionary(
      uniqueKeysWithValues: StatusDemoData.milestones.map { ($0.id, $0.state) })

    #expect(states["manifest"] == .verified)
    #expect(states["runtime"] == .verified)
    #expect(states["download"] == .verified)
    #expect(states["launch"] == .verified)
    #expect(states["acceptance"] == .notStarted)
  }

  @Test("runtime snapshot records the safe launch boundary")
  func runtimeExperimentSnapshot() {
    let runtime = RuntimeExperimentSnapshot.genshinOfficialCN

    #expect(runtime.wineVersion == "11.0-1 CrossOver")
    #expect(runtime.dxmtVersion == "0.80")
    #expect(runtime.windowsVersion == "10.0.19045")
    #expect(runtime.launchAttemptCount == 1)
    #expect(runtime.blockerCode == "游戏窗口已成功打开")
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

  @Test("recommended launch preferences are windowed and Chinese")
  func recommendedLaunchPreferences() {
    let preferences = GameLaunchPreferences.recommended

    #expect(preferences.windowMode == .windowed)
    #expect(preferences.resolution == .balanced)
    #expect(preferences.resolution.width == 1600)
    #expect(preferences.resolution.height == 900)
    #expect(preferences.textLanguage == .simplifiedChinese)
    #expect(preferences.textLanguage.gameValue == 2)
    #expect(preferences.voiceLanguage == .simplifiedChinese)
    #expect(preferences.voiceLanguage.gameValue == 0)
  }

  @Test("general data editor preserves fields while changing text and voice")
  func generalDataEditor() throws {
    let source: [String: Any] = [
      "deviceLanguageType": 1,
      "deviceVoiceLanguageType": 1,
      "preserved": "value",
    ]
    var data = try JSONSerialization.data(withJSONObject: source, options: [.sortedKeys])
    data.append(0)
    let registryBytes = data.map { String(format: "%02x", $0) }.joined(separator: ",")
    let registry = "\"GENERAL_DATA_h2389025596\"=hex:\(registryBytes)\n\"next\"=dword:00000001"

    let updatedHex = try #require(
      try GenshinGeneralDataEditor.updatedBinaryHex(
        userRegistryText: registry,
        textLanguage: .simplifiedChinese,
        voiceLanguage: .simplifiedChinese
      ))
    var updatedData = Data(
      stride(from: 0, to: updatedHex.count, by: 2).compactMap { offset -> UInt8? in
        let start = updatedHex.index(updatedHex.startIndex, offsetBy: offset)
        let end = updatedHex.index(start, offsetBy: 2)
        return UInt8(updatedHex[start..<end], radix: 16)
      })
    #expect(updatedData.removeLast() == 0)
    let updated = try #require(
      JSONSerialization.jsonObject(with: updatedData) as? [String: Any])

    #expect(updated["deviceLanguageType"] as? Int == 2)
    #expect(updated["deviceVoiceLanguageType"] as? Int == 0)
    #expect(updated["preserved"] as? String == "value")
  }

  @Test("game library starts with the configured CN game")
  @MainActor
  func gameLibraryStartsWithGenshin() throws {
    let suite = "BridgeStatusTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let library = GameLibraryStore(defaults: defaults)

    #expect(library.games == [.genshinCN])
    #expect(library.games[0].isConfigured)
  }

  @Test("installer parses bounded progress without exposing file names")
  func installerProgressParser() throws {
    let progress = try #require(
      GameInstallerOutputParser.progress(
        from:
          "PROGRESS percent=25.500 downloaded=255 total=1000 bytes_per_second=50 eta_seconds=15"
      ))

    #expect(progress.fraction == 0.255)
    #expect(progress.downloadedBytes == 255)
    #expect(progress.totalBytes == 1_000)
    #expect(progress.bytesPerSecond == 50)
    #expect(progress.etaSeconds == 15)
    #expect(
      GameInstallerOutputParser.progress(
        from:
          "PROGRESS percent=50 downloaded=1001 total=1000 bytes_per_second=50 eta_seconds=1"
      ) == nil)
  }

  @Test("installer recognizes only explicit completion records")
  func installerCompletionParser() {
    #expect(
      GameInstallerOutputParser.completedVersion(
        from: "COMPLETE target=/redacted version=7.0.0") == "7.0.0")
    #expect(GameInstallerOutputParser.completedVersion(from: "FAILED version=7.0.0") == nil)
  }
}

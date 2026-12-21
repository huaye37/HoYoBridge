import Foundation
import Testing
@testable import BridgeStatus

@MainActor
struct GamePreDownloadTests {
  @MainActor private final class Fixture {
    let root: URL
    let suite = "PreDownloadTests.\(UUID())"
    let game: MiHoYoGame
    let defaults: UserDefaults
    var commands: [String] = []
    var cacheReady = false
    var scenario = ""
    var events: [[String:Any]] = []
    var cold = false
    var versions = OfficialGameVersion.Release(main: "4.7.0", preDownload: "4.8.0")
    var requestedPauses = 0
    lazy var service = makeService()

    init(_ game: MiHoYoGame = .starRail) throws {
      self.game = game
      defaults = try #require(UserDefaults(suiteName: suite))
      root = FileManager.default.temporaryDirectory.appending(path: suite).resolvingSymlinksInPath()
      let exe = game.executableNames[0]
      try FileManager.default.createDirectory(at: root.appending(path: String(exe.dropLast(4)) + "_Data"),
        withIntermediateDirectories: true)
      try Data("exe".utf8).write(to: root.appending(path: exe))
      try Data("game_biz=\(game.officialBiz)\ngame_version=4.7.0".utf8).write(to: root.appending(path: "config.ini"))
      if !game.officialPackage.isEmpty {
        try Data(game.officialPackage.utf8).write(to: root.appending(path: "pkg_area_name"))
      }
      try #require(game.saveDirectory(root, defaults: defaults))
    }

    func clean() {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: root)
    }
    func makeService() -> OfficialGameInstaller {
      OfficialGameInstaller(region: game.region, storageRoot: root, defaults: defaults,
        commands: .init(query: { [unowned self] action, args in
          commands.append(action)
          #expect(args["gameBiz"] as? String == game.officialBiz && args["package"] as? String == game.officialPackage)
          var record: [String:Any] = ["gameBiz":game.officialBiz, "package":game.officialPackage,
            "version":"4.7.0", "status":"ready", "result":"success",
            "installPath":"Z:" + root.path.replacingOccurrences(of: "/", with: "\\"),
            "preDownloadInfo":["version":scenario == "wrong-version" ? "4.9.0" : "4.8.0",
              "needPreDownload":!cacheReady, "preDownloadReady":cacheReady] as [String:Any]]
          switch action {
          case "getLocalGameInfo", "checkGameUpdate":
            if scenario == "wrong-dir" { record["installPath"] = "Z:\\Other" }
            if scenario == "patch" { record["status"] = "need_update" }
          case "checkGamePredownloadInfo":
            record.removeValue(forKey: "version")
            record["needPreDownload"] = scenario != "closed"
            record["unzipSpace"] = "1000"
            record["extraStagingSize"] = "200"
            if scenario == "wrong-region" { record["gameBiz"] = "nap_global" }
            if scenario == "upgrade" { record["result"] = "need_self_update" }
          case "startDownload", "resumeDownload", "pauseDownload":
            #expect(args["isPreDownload"] as? Bool == true)
            #expect(args["dir"] == nil && args["isUpdate"] == nil)
            if action == "startDownload" { #expect(args["isInterrupted"] as? Bool == cold) }
            if action == "pauseDownload" { events = [event("cancelled")]; return nil }
            if scenario == "pause" { events = [event("progressing")] }
            else {
              var wrong = event("success")
              wrong["type"] = "update"
              events = [wrong, event("progressing"), event("success")]
            }
            return nil
          default: Issue.record("Unexpected action \(action)")
          }
          return record
        }, stop: { Issue.record("Stopped engine") }, latest: { [unowned self] _ in
          guard !events.isEmpty else { return nil }
          let next = events.removeFirst()
          if next["type"] as? String == "pre_download", next["status"] as? String == "success",
            scenario != "unconfirmed" { cacheReady = true }
          return next
        }, clear: { [unowned self] _ in events.removeAll() },
        availableSpace: { [unowned self] _ in scenario == "space" ? 1 : .max },
        wait: { [unowned self] _ in
          #expect(!service.blocksLaunch(for: game) && service.isOccupied && !service.canResume(game))
          #expect(OfficialGameInstaller.pendingOperation(for: game, defaults: defaults) == nil)
          if scenario == "pause", service.preDownloads[game]?.progress?.fraction != nil {
            requestedPauses += 1
            service.pausePreDownload(game)
          }
          await Task.yield()
        }, engineWasStopped: { [unowned self] in cold },
        release: { [unowned self] _ in await self.versions }))
    }
    func event(_ status: String) -> [String:Any] {
      ["status":status, "gameBiz":game.officialBiz, "package":game.officialPackage,
        "type":"pre_download", "percent":20, "processedBytes":"20", "totalBytes":"100"]
    }
    func idle() async throws {
      let deadline = ContinuousClock.now + .seconds(5)
      while service.preDownloadOwner != nil {
        try #require(ContinuousClock.now < deadline)
        try await Task.sleep(for:.milliseconds(2))
      }
    }
  }

  @Test(arguments: MiHoYoGame.allCases)
  func cacheNeverBlocksLaunchOrFinishesAnInstall(_ game: MiHoYoGame) async throws {
    let f = try Fixture(game); defer { f.clean() }
    await f.service.refreshVersion(game)
    #expect(f.service.preDownloads[game]?.phase == .available && f.commands.isEmpty && f.service.updates.isEmpty)
    f.service.startPreDownload(game)
    f.service.startPreDownload(game)
    #expect(!f.service.blocksLaunch(for: game) && f.service.isOccupied)
    try await f.idle()
    #expect(f.commands.filter { $0 == "startDownload" }.count == 1)
    #expect(f.service.preDownloads[game]?.phase == .ready)
    #expect(OfficialGameInstaller.outstandingGames(defaults: f.defaults).isEmpty)
    #expect(OfficialGameVersion.installed(at: f.root, for: game) == "4.7.0")
    f.versions = .init(main:"4.8.0", preDownload:nil)
    await f.service.refreshVersion(game, force:true)
    #expect(f.service.preDownloads[game] == nil && f.service.updates.contains(game))
  }

  @Test(arguments: [true, false])
  func pauseAndResumeOnlyTheCache(_ cold: Bool) async throws {
    let f = try Fixture(); defer { f.clean() }
    f.scenario = "pause"
    await f.service.refreshVersion(f.game)
    f.service.startPreDownload(f.game)
    try await f.idle()
    #expect(f.service.preDownloads[f.game]?.phase == .paused && f.requestedPauses == 1)
    #expect(!f.service.isOccupied && !f.service.blocksLaunch(for: f.game))
    f.cold = cold
    f.scenario = ""
    f.service = f.makeService()
    await f.service.refreshVersion(f.game)
    #expect(f.service.preDownloads[f.game]?.phase == .paused)
    f.service.startPreDownload(f.game)
    try await f.idle()
    #expect(f.commands.contains("resumeDownload") == !cold)
    #expect(f.service.preDownloads[f.game]?.phase == .ready)
  }

  @Test(arguments: ["closed","withdrawn","wrong-dir","wrong-version","wrong-region","space","upgrade","patch","unconfirmed"])
  func requiresBothMatchingOffersAndAConfirmedCache(_ scenario: String) async throws {
    let f = try Fixture(); defer { f.clean() }
    await f.service.refreshVersion(f.game)
    f.scenario = scenario
    if scenario == "withdrawn" { f.versions = .init(main:"4.7.0", preDownload:nil) }
    f.service.startPreDownload(f.game)
    try await f.idle()
    #expect(f.commands.contains("startDownload") == (scenario == "unconfirmed"))
    #expect(f.service.preDownloads[f.game]?.phase != .ready)
    #expect(!f.service.blocksLaunch(for: f.game) && !f.service.isOccupied)
  }
}

import CryptoKit
import Foundation
import Testing
@testable import BridgeStatus

@MainActor
struct OfficialDownloadStateTests {
  // No subprocesses, sockets, standard defaults or real game directories.
  @MainActor private final class Fixture {
    let client: MiHoYoGame, root: URL, directory: URL, suite: String, defaults: UserDefaults
    var status = "need_get_game", registered = false, stopped = false
    var free: UInt64 = .max, info: [String: Any] = ["result": "success",
      "gamePackage": ["unzipSpace": "100"], "extraStagingSize": 20,
      "voicePackages": [["lang": "zh-cn", "unzipSpace": "30"], ["lang": "en-us", "unzipSpace": 999]]]
    var update: [String: Any] = ["result": "success", "status": "need_update"]
    var calls: [String] = [], writes: [[String: Any]] = [], events: [[String: Any]] = []
    var stopCount = 0, clearCount = 0
    var overrideRecord: [String: Any]?
    var association: ((String) -> Any?)?
    var onWrite: (() throws -> [String: Any]?)?
    var onControl: ((String) -> Void)?
    var onStop: (() throws -> Void)?
    var onClear: (() throws -> Void)?
    var onWait: (() -> Void)?
    var latestVersion: @Sendable (MiHoYoGame) async throws -> String = { _ in "7.3.0" }
    lazy var service: OfficialGameInstaller = makeService()
    func restart() { events.removeAll(); service = makeService() }
    private func makeService() -> OfficialGameInstaller {
      OfficialGameInstaller(resourceURL: nil, region: client.region, storageRoot: root, defaults: defaults,
      commands: OfficialEngineCommands(query: { [unowned self] action, args in
        let scope = action == "linkGame" ? (args["games"] as? [[String: Any]])?.first : args
        #expect(scope?["gameBiz"] as? String == client.officialBiz)
        #expect(scope?["package"] as? String == client.officialPackage)
        if action == "linkGame" { #expect(scope?["path"] as? String == windows) }
        calls.append(action)
        switch action {
        case "getLocalGameInfo": return overrideRecord ?? record
        case "getGameInstallInfo": return info
        case "findGame", "linkGame", "updateGameSettings":
          guard let association else { Issue.record("Unexpected directory change"); return nil }
          return association(action)
        case "checkGameUpdate": return update
        case "startDownload", "repairGame":
          writes.append(args)
          return try onWrite?()
        case "pauseDownload", "resumeDownload": onControl?(action); return nil
        default: Issue.record("Unexpected command: \(action)"); return nil
        }
      }, stop: { [unowned self] in stopCount += 1; try onStop?() }, latest: { [unowned self] _ in
        events.isEmpty ? nil : events.removeFirst()
      }, clear: { [unowned self] _ in clearCount += 1; events.removeAll(); try onClear?() },
      availableSpace: { [unowned self] _ in free }, wait: { [unowned self] _ in onWait?(); await Task.yield() },
      engineWasStopped: { [unowned self] in stopped }, latestVersion: latestVersion))
    }

    init(_ client: MiHoYoGame = .starRailGlobal) throws {
      self.client = client
      suite = "OfficialDownloadFixture.\(UUID().uuidString)"
      defaults = try #require(UserDefaults(suiteName: suite))
      root = FileManager.default.temporaryDirectory.appending(path: suite).resolvingSymlinksInPath()
      directory = root.appending(path: "Game", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }
    func clean() {
      onWrite = nil; onControl = nil; onWait = nil; onStop = nil; onClear = nil; association = nil
      defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root)
    }
    var windows: String { "Z:" + directory.path.replacingOccurrences(of: "/", with: "\\") }
    var key: String { "games.\(client.rawValue)." }
    var record: [String: Any] { ["gameBiz": client.officialBiz, "package": client.officialPackage,
      "installPath": registered ? windows : "", "status": status] }
    func event(_ status: String) -> [String: Any] { ["gameBiz": client.officialBiz, "package": client.officialPackage,
      "status": status, "percent": 99.01] }
    func remember(_ operation: String = "install") {
      defaults.set(directory.path, forKey: key + "pendingInstall")
      defaults.set(operation, forKey: key + "pendingOperation")
    }
    func writePackage(damaged: Bool = false) throws {
      let exe = client.executableNames[0], dataDir = String(exe.dropLast(4)) + "_Data"
      try FileManager.default.createDirectory(at: directory.appending(path: dataDir), withIntermediateDirectories: true)
      var entries = Data([0xef, 0xbb, 0xbf])
      for (path, good, actual) in [(exe, "exe", "exe"), (dataDir + "/resource", "abcd", damaged ? "ABCD" : "abcd")] {
        let reference = Data(good.utf8)
        let hash = Insecure.MD5.hash(data: reference).map { String(format: "%02x", $0) }.joined()
        entries.append(try JSONSerialization.data(withJSONObject: ["remoteName":path, "fileSize": reference.count, "md5":hash]))
        entries.append(Data("\r\n".utf8))
        try Data(actual.utf8).write(to: directory.appending(path: path))
      }
      try entries.write(to: directory.appending(path: "pkg_version"))
    }
    func succeeded(damaged: Bool = false) throws -> [String: Any]? {
      try writePackage(damaged: damaged)
      registered = true; status = "ready"; events = [event("verifying"), event("success")]
      return nil // HYP may start a job with an empty callback.
    }
    func installed(_ version: String, damaged: Bool = false) throws {
      try writePackage(damaged: damaged)
      try Data("game_biz=\(client.officialBiz)\ngame_version=\(version)".utf8)
        .write(to: directory.appending(path: "config.ini"))
      if !client.officialPackage.isEmpty {
        try Data(client.officialPackage.utf8).write(to: directory.appending(path: "pkg_area_name"))
      }
      try #require(client.saveDirectory(directory, defaults: defaults))
      registered = true
      status = "ready"
    }
    func idle() async throws {
      let end = ContinuousClock.now + .seconds(10)
      while !service.busy.isEmpty || !service.checking.isEmpty {
        guard ContinuousClock.now < end else { throw CancellationError() }
        try await Task.sleep(for: .milliseconds(2))
      }
    }
  }

  @Test(arguments: MiHoYoGame.allCases)
  func allOfficialClientsFenceStaleEventsAndVerifyListedFiles(client: MiHoYoGame) async throws {
    let f = try Fixture(client); defer { f.clean() }
    f.events = [f.event("success")]
    f.onWrite = { try f.succeeded() }
    f.service.install(client, at: f.directory)
    try await f.idle()
    #expect(f.service.messages[client] == "安装完成")
    #expect(f.clearCount == 1 && f.writes.count == 1)
    #expect(f.writes.first?["voiceLangList"] as? [String] == ["zh-cn"])
    #expect(f.defaults.string(forKey: f.key + "pendingInstall") == nil)
    #expect(client.configuredDirectory(defaults: f.defaults)?.path == f.directory.path)
  }

  @Test func homepageShowsOnlyNewerVersionsWithoutLaunchingAnEngine() async throws {
    let f = try Fixture(.genshin)
    defer { f.clean() }
    try f.installed("7.2.0")
    await f.service.refreshVersion(.genshin)
    #expect(f.service.updates == [.genshin])
    #expect(f.service.versionNotices[.genshin] == "7.2.0 → 7.3.0")
    #expect(!f.service.isOccupied && f.service.versionChecks.isEmpty)
    await f.service.refreshVersion(.genshinGlobal)
    #expect(f.service.updates == [.genshin])
    try f.installed("7.3.0")
    await f.service.refreshVersion(.genshin)
    #expect(f.service.updates.isEmpty && f.calls.isEmpty)
    #expect(f.writes.isEmpty && f.clearCount == 0)
  }

  @Test func sameVersionEnginePatchSurvivesBackgroundVersionComparison() async throws {
    let f = try Fixture(.genshin)
    defer { f.clean() }
    try f.installed("7.3.0")
    f.service.checkForUpdates(.genshin)
    try await f.idle()
    await f.service.refreshVersion(.genshin, force: true)
    #expect(f.service.updates.contains(.genshin))
    #expect(f.writes.isEmpty)
  }

  @Test(arguments: ["check", "update", "stale-button"])
  func currentPlanetDoesNotWaitForAnEmptyEnginePath(_ entry: String) async throws {
    let f = try Fixture(.petitPlanet)
    defer { f.clean() }
    f.latestVersion = { client in
      #expect(client == .petitPlanet)
      return "1.0.0"
    }
    if entry == "stale-button" {
      try f.installed("0.9.0")
      await f.service.refreshVersion(f.client)
      #expect(f.service.updates.contains(f.client))
    }
    try f.installed("1.0.0")
    f.registered = false
    f.status = "waiting"
    f.onWait = { Issue.record("Version-only check must not poll installation readiness") }
    if entry == "check" { f.service.checkForUpdates(f.client) }
    else { f.service.install(f.client, operation: .update) }
    try await f.idle()
    #expect(f.service.messages[f.client] == "当前已是最新版本")
    #expect(f.service.versionNotices[f.client] == "版本 1.0.0")
    #expect(f.calls == ["getLocalGameInfo"] && f.writes.isEmpty && f.clearCount == 0)
    #expect(!f.service.blocksLaunch(for: f.client) && f.service.progress.isEmpty && f.service.updates.isEmpty)
    #expect(f.client.configuredDirectory(defaults: f.defaults)?.path == f.directory.path)
  }

  @Test(arguments: ["newer", "offline", "other-client", "known-patch", "known-target"])
  func waitingDoesNotProveThatPlanetIsCurrent(_ scenario: String) async throws {
    let f = try Fixture(.petitPlanet)
    defer { f.clean() }
    try f.installed("1.0.0")
    f.latestVersion = { _ in
      if scenario == "offline" { throw OfficialGameVersion.Failure.unavailable }
      return scenario == "newer" ? "1.1.0" : "1.0.0"
    }
    if scenario == "known-patch" {
      f.service.checkForUpdates(f.client)
      try await f.idle()
      #expect(f.calls.contains("checkGameUpdate") && f.service.updates.contains(f.client))
    }
    if scenario == "known-target" {
      f.defaults.set(["path":f.directory.path, "target":"1.1.0"], forKey: f.key + "updateVersion")
    }
    f.registered = false
    f.status = "waiting"
    if scenario == "other-client" {
      f.overrideRecord = f.record
      f.overrideRecord?["gameBiz"] = "hyg_global"
    }
    f.service.checkForUpdates(f.client)
    try await f.idle()
    #expect(f.service.messages[f.client] != "当前已是最新版本")
    #expect(f.writes.isEmpty && f.clearCount == 0)
    if scenario == "newer" || scenario == "known-patch" {
      #expect(f.service.updates.contains(f.client))
    }
    if scenario == "newer" { #expect(f.calls.isEmpty) }
  }

  @Test(arguments: ["update", "install", "mismatch", "review"])
  func engineSelfUpdateIsNotNetworkFailureOrPermissionToDownload(_ scenario: String) async throws {
    let f = try Fixture(.zenlessZoneZeroGlobal)
    defer { f.clean() }
    f.latestVersion = { _ in "3.4.0" }
    f.update = ["result":"need_self_update", "status":"need_update", "gameBiz":f.client.officialBiz,
      "package":"", "installPath":f.windows, "unzipSpace":"7337024608"]
    if scenario == "install" {
      f.info = f.update
      f.service.install(f.client, at: f.directory)
    } else if scenario == "review" {
      try f.installed("3.4.0")
      f.remember("update")
      f.update["status"] = "ready"
      await f.service.reviewPendingUpdateIfReady(f.client)
      #expect(f.service.blocksLaunch(for: f.client))
    } else {
      try f.installed("3.3.0")
      f.status = "need_update"
      if scenario == "mismatch" { f.update["gameBiz"] = "nap_cn" }
      f.service.install(f.client, operation: .update)
    }
    try await f.idle()
    let message = try #require(f.service.messages[f.client])
    #expect(message.contains(scenario == "mismatch" ? "区服" : "升级下载组件"))
    #expect(!message.contains("检查网络") && f.writes.isEmpty && f.clearCount == 0)
    #expect((f.defaults.string(forKey: f.key + "pendingInstall") != nil) == (scenario == "review"))
  }

  @Test func staleReadyReplyCannotHideOrCompleteKnownUpdate() async throws {
    let f = try Fixture(.genshin)
    defer { f.clean() }
    try f.installed("7.2.0")
    await f.service.refreshVersion(f.client)
    f.update = ["result": "success", "status":"ready"]
    f.service.checkForUpdates(f.client)
    try await f.idle()
    #expect(f.service.updates.contains(f.client))
    f.service.install(f.client, operation: .update)
    try await f.idle()
    #expect(f.service.updates.contains(f.client))
    f.remember("update")
    await f.service.reviewPendingUpdateIfReady(f.client)
    #expect(f.service.blocksLaunch(for: f.client) && f.writes.isEmpty)
    #expect(f.service.messages[f.client]?.contains("7.3.0") == true)
  }

  @Test(arguments: ["unregistered", "old-path", "busy", "wrong-client", "stale", "already-linked"])
  func associatesOnlyTheSelectedIdleClientBeforeMaintenance(_ scenario: String) async throws {
    let f = try Fixture(.starRail)
    defer { f.clean() }
    try f.installed("4.7.0")
    f.latestVersion = { _ in throw OfficialGameVersion.Failure.unavailable }
    f.update = ["result":"success", "status":"ready"]
    if scenario == "unregistered" {
      f.status = "need_get_game"
      f.registered = false
    } else if scenario != "already-linked" {
      f.overrideRecord = f.record
      f.overrideRecord?["installPath"] = "Z:\\Old"
      if scenario == "busy" { f.overrideRecord?["status"] = "updating" }
    }
    f.association = { action in
      switch action {
      case "findGame":
        return [["gameBiz": scenario == "wrong-client" ? "hkrpg_global" : f.client.officialBiz,
          "package":"", "path":f.windows, "isFindDir":true, "pathAvailable":true, "errorCode":0]]
      case "linkGame":
        if scenario != "stale" { f.overrideRecord = nil; f.registered = true; f.status = "ready" }
        return [["gameBiz":f.client.officialBiz, "package":"", "isLinked":true]]
      default: return nil
      }
    }
    f.service.checkForUpdates(f.client)
    try await f.idle()
    let linked = ["unregistered", "old-path", "stale"].contains(scenario)
    #expect(f.calls.filter { $0 == "linkGame" }.count == (linked ? 1 : 0))
    #expect(f.calls.contains("checkGameUpdate") == ["unregistered", "old-path", "already-linked"].contains(scenario))
    #expect(f.writes.isEmpty)
  }

  @Test(arguments: ["rejected", "paused", "running", "same-version"])
  func automaticReviewLeavesUnconfirmedTasksAlone(scenario: String) async throws {
    let f = try Fixture(.genshin)
    defer { f.clean() }
    try f.installed("7.3.0")
    f.remember("update")
    f.update = ["result": "fail"]
    switch scenario {
    case "rejected": f.defaults.set(["path": f.directory.path, "operation":"update"], forKey: f.key + "retryableTask")
    case "paused": f.events = [f.event("cancelled")]
    case "running": f.events = [f.event("progressing")]
    default: f.defaults.set(["path": f.directory.path, "source":"7.3.0"], forKey: f.key + "updateVersion")
    }
    await f.service.reviewPendingUpdateIfReady(f.client)
    #expect(f.service.blocksLaunch(for: f.client) && f.writes.isEmpty)
    #expect(!f.calls.contains("checkGameUpdate") && !f.calls.contains("pauseDownload"))
  }

  @Test func missingSuccessEventRecoversOnlyAfterNewVersionAndReady() async throws {
    let f = try Fixture(.genshin)
    defer { f.clean() }
    try f.installed("7.2.0")
    f.status = "need_update"
    f.onWrite = {
      try f.installed("7.3.0")
      f.update = ["result":"fail"]
      return nil
    }
    await f.service.refreshVersion(f.client)
    f.service.install(f.client, operation: .update)
    try await f.idle()
    #expect(f.service.messages[f.client] == "更新完成")
    #expect(f.writes.count == 1 && !f.service.blocksLaunch(for: f.client))
    #expect(f.defaults.object(forKey: f.key + "updateVersion") == nil)
  }

  @Test(arguments: ["success", "detached", "older", "corrupt", "wrong-client", "wrong-status", "wrong-path", "untrusted", "unavailable"])
  func updateReviewRequiresExactBindingAndEvidence(_ scenario: String) async throws {
    let f = try Fixture(.genshin)
    defer { f.clean() }
    try f.installed(scenario == "older" ? "7.2.0" : "7.3.0", damaged: scenario == "corrupt")
    f.remember("update")
    f.update = ["result":"failed"]
    if scenario == "wrong-client" { f.update["gameBiz"] = "hk4e_global" }
    if scenario == "wrong-status" { f.status = "need_update" }
    if scenario == "wrong-path" { f.overrideRecord = f.record; f.overrideRecord?["installPath"] = f.windows + "-other" }
    if scenario == "untrusted" { f.latestVersion = { _ in throw OfficialGameVersion.Failure.untrustedPeer } }
    if scenario == "unavailable" { f.latestVersion = { _ in throw OfficialGameVersion.Failure.unavailable } }
    if scenario == "detached" {
      f.defaults.set(true, forKey: f.key + "taskDetached")
      await f.service.reviewPendingUpdateIfReady(f.client)
      #expect(f.calls.isEmpty)
      f.service.resume(f.client)
      try await f.idle()
    } else {
      await f.service.reviewPendingUpdateIfReady(f.client)
    }
    let finished = ["success", "detached"].contains(scenario)
    #expect((f.defaults.string(forKey: f.key + "pendingInstall") == nil) == finished)
    #expect(f.service.blocksLaunch(for: f.client) == !finished)
    if finished { #expect(f.calls.filter { $0 == "checkGameUpdate" }.count == 1) }
    if scenario == "corrupt" { #expect(f.defaults.string(forKey: f.key + "pendingOperation") == "repair") }
    if scenario == "wrong-client" { #expect(f.service.messages[f.client]?.contains("区服") == true) }
    if scenario == "untrusted" { #expect(f.service.messages[f.client]?.contains("证书") == true) }
    #expect(f.writes.isEmpty && !f.calls.contains("pauseDownload") && f.service.progress.isEmpty)
  }

  @Test(arguments: MiHoYoGame.allCases)
  func updatingHasTransferAndVerificationProgressAndNoStaleState(client: MiHoYoGame) async throws {
    let f = try Fixture(client)
    defer { f.clean() }
    try f.installed("7.2.0")
    f.status = "need_update"
    f.onWrite = {
      try f.installed("7.3.0")
      // A normal update must not even open the package list after official verification.
      try FileManager.default.removeItem(at: f.directory.appending(path: "pkg_version"))
      f.update = ["result": "success", "status":"ready"]
      var transfer = f.event("progressing")
      transfer["percent"] = 30
      transfer["downloadSpeed"] = 3_000_000
      var check = f.event("verifying")
      check["percent"] = 4
      f.events = [transfer, check, f.event("success")]
      return nil
    }
    var states: [OfficialTaskProgress] = []
    f.onWait = { if let current = f.service.progress[f.client] { states.append(current) } }
    await f.service.refreshVersion(f.client)
    #expect(f.service.updates == [client])
    #expect(f.service.versionNotices[client] == "7.2.0 → 7.3.0")
    f.service.install(f.client, operation: .update)
    try await f.idle()
    #expect(states.contains { $0.title == "正在下载更新" && $0.fraction == 0.3 && $0.rates == "下载 3.00 MB/s" })
    #expect(states.contains { $0.title == "官方正在校验文件" && $0.fraction == 0.04 })
    #expect(f.service.updates.isEmpty && f.service.progress.isEmpty && f.service.activeOperations.isEmpty)
    #expect(f.service.messages[f.client] == "更新完成" && f.writes.count == 1)
    #expect(f.writes.first?["gameBiz"] as? String == client.officialBiz)
    #expect(f.writes.first?["package"] as? String == client.officialPackage)
  }

  @Test(arguments: ["install", "repair", "reopen", "lost", "wrong-version", "wrong-directory", "wrong-client",
    "no-executable", "no-data", "not-ready"])
  func officialConfirmationAndRecoveryHaveSeparateChecks(_ scenario: String) async throws {
    let f = try Fixture(.starRail)
    defer { f.clean() }
    f.latestVersion = { _ in "4.8.0" }
    if scenario != "install" { try f.installed("4.7.0") }
    func completedFiles() throws {
      try f.installed("4.8.0")
      try FileManager.default.removeItem(at: f.directory.appending(path: "pkg_version"))
      f.update = ["result":"success", "status":"ready", "version":"4.8.0", "installPath":f.windows]
      f.overrideRecord = f.record
      f.overrideRecord?["version"] = "4.8.0"
    }
    if scenario == "reopen" || scenario == "lost" {
      try completedFiles()
      f.remember("update")
      f.defaults.set(["path":f.directory.path, "source":"4.7.0", "target":"4.8.0",
        "confirmed":scenario == "reopen"] as [String:Any], forKey:f.key + "updateVersion")
      await f.service.reviewPendingUpdateIfReady(f.client)
      #expect(f.writes.isEmpty)
    } else {
      f.onWrite = {
        try completedFiles()
        switch scenario {
        case "wrong-version": f.overrideRecord?["version"] = "4.7.0"
        case "wrong-directory": f.update["installPath"] = f.windows + "-other"
        case "wrong-client": f.update["gameBiz"] = "hkrpg_global"
        case "not-ready": f.overrideRecord?["status"] = "need_update"
        case "no-executable": try FileManager.default.removeItem(at: f.directory.appending(path: "StarRail.exe"))
        case "no-data": try FileManager.default.removeItem(at: f.directory.appending(path: "StarRail_Data"))
        default: break
        }
        f.events = [f.event("verifying"), f.event("success")]
        return nil
      }
      if scenario == "install" { f.service.install(f.client, at:f.directory) }
      else { f.service.install(f.client, operation: scenario == "repair" ? .repair : .update) }
      try await f.idle()
      #expect(f.writes.count == 1)
    }
    let done = scenario == "install" || scenario == "reopen"
    #expect(f.service.blocksLaunch(for: f.client) == !done)
    #expect((OfficialGameInstaller.pendingOperation(for: f.client, defaults: f.defaults) == nil) == done)
    if scenario == "repair" || scenario == "lost" {
      #expect(f.service.messages[f.client]?.contains("复核未通过") == true)
    }
  }

  @Test func failedDownloadRetainsChunksAndRebuildsOnlyItsExactTask() async throws {
    let f = try Fixture(); defer { f.clean() }
    let piece = f.directory.appending(path: "partial.bin")
    f.onWrite = {
      try Data("partial".utf8).write(to: piece)
      f.registered = true; f.status = "need_install"; f.events = [f.event("failed")]; return nil
    }
    f.service.install(f.client, at: f.directory); try await f.idle()
    #expect(OfficialGameInstaller.pendingOperation(for: f.client, defaults: f.defaults) == .install)
    f.onWrite = {
      #expect(try String(contentsOf: piece, encoding: .utf8) == "partial")
      return try f.succeeded()
    }
    f.service.resume(f.client); try await f.idle()
    #expect(f.writes.count == 2)
    #expect(f.writes.last?["isInterrupted"] as? Bool == true)
    #expect(f.writes.last?["path"] == nil)
    #expect(!f.calls.contains("pauseDownload"))
    #expect(f.service.messages[f.client] == "安装完成")
  }

  @Test func ambiguousSubmitNeverQueuesASecondWriter() async throws {
    let f = try Fixture(); defer { f.clean() }
    f.onWrite = { f.registered = true; f.status = "need_install"; throw URLError(.timedOut) }
    f.service.install(f.client, at: f.directory); try await f.idle()
    f.service.resume(f.client); try await f.idle()
    #expect(f.calls.filter { $0 == "pauseDownload" }.count == 1)
    #expect(f.writes.count == 1 && f.defaults.string(forKey: f.key + "pendingInstall") == f.directory.path)
    #expect(f.service.messages[f.client]?.contains("未重复提交") == true)
  }

  @Test func coldExactInterruptedRecordCanResumeWithoutAnInMemoryPauseEvent() async throws {
    let f = try Fixture(); defer { f.clean() }
    try FileManager.default.createDirectory(at: f.directory, withIntermediateDirectories: false)
    f.remember(); f.stopped = true; f.registered = true; f.status = "need_install"
    f.info["gamePackage"] = ["unzipSpace": "120000000000"]
    f.free = OfficialDownloadPolicy.reserve + 20 // Not enough for the full download, but enough for official staging.
    f.onWrite = { try f.succeeded() }
    f.service.resume(f.client); try await f.idle()
    #expect(f.stopCount == 1 && f.writes.count == 1)
    #expect(f.writes.last?["isInterrupted"] as? Bool == true)
    #expect(f.service.messages[f.client] == "安装完成")
  }

  @Test func interruptedTaskStillRequiresWritableStagingAndReserve() async throws {
    let f = try Fixture(); defer { f.clean() }
    try FileManager.default.createDirectory(at: f.directory, withIntermediateDirectories: false)
    f.remember(); f.defaults.set(true, forKey: f.key + "taskDetached"); f.registered = true; f.status = "need_install"
    f.free = OfficialDownloadPolicy.reserve + 19
    f.service.resume(f.client); try await f.idle()
    #expect(f.writes.isEmpty)
    #expect(f.service.messages[f.client]?.contains("空间不足") == true)
    #expect(f.defaults.bool(forKey: f.key + "taskDetached"))
  }

  @Test(arguments: ["detached-install","retryable-install","detached-update","retryable-update"])
  func lateReadyVerifiesBeforeRetryWithoutSendingAnotherWrite(scenario: String) async throws {
    let f = try Fixture(); defer { f.clean() }
    let op = scenario.hasSuffix("install") ? "install" : "update"
    f.remember(op); try f.writePackage()
    f.registered = true; f.status = "ready"; f.update = ["result":"success", "status":"ready"]
    if scenario.hasPrefix("detached") { f.defaults.set(true, forKey: f.key + "taskDetached") }
    else { f.defaults.set(["path":f.directory.path,"operation":op], forKey: f.key + "retryableTask") }
    f.service.resume(f.client); try await f.idle()
    #expect(f.writes.isEmpty && !f.calls.contains("pauseDownload"))
    #expect(f.calls.contains("checkGameUpdate") == (op == "update"))
    #expect(f.defaults.string(forKey: f.key + "pendingInstall") == nil)
    #expect(f.client.configuredDirectory(defaults: f.defaults)?.path == f.directory.path)
  }

  @Test func mismatchedDigestEvenAtCorrectSizeRequiresExplicitRepair() async throws {
    let f = try Fixture(); defer { f.clean() }
    f.onWrite = { try f.succeeded(damaged: true) }
    f.service.install(f.client, at: f.directory); try await f.idle()
    #expect(f.writes.count == 1 && !f.calls.contains("repairGame"))
    #expect(f.client.configuredDirectory(defaults: f.defaults) == nil)
    #expect(f.defaults.string(forKey: f.key + "pendingOperation") == "repair")
    #expect(f.service.messages[f.client]?.contains("复核未通过") == true)
    f.onWrite = { try f.succeeded() }
    f.service.resume(f.client); try await f.idle()
    #expect(f.calls.contains("repairGame"))
    #expect(f.service.messages[f.client] == "校验修复完成")
  }

  @Test func missingPlanetReceiptDoesNotResubmitSuccessfulRepairOrAdoptReplacedDirectory() async throws {
    let f = try Fixture(.petitPlanet)
    defer { f.clean() }
    try f.writePackage()
    try Data("game_biz=hyg_cn\ngame_version=1.0.0".utf8).write(to: f.directory.appending(path: "config.ini"))
    try FileManager.default.removeItem(at: f.directory.appending(path: "pkg_version"))
    f.registered = true
    f.status = "ready"
    try #require(f.client.saveDirectory(f.directory, defaults: f.defaults))
    f.onWrite = { f.events = [f.event("verifying"), f.event("success")]; return nil }
    f.service.install(f.client, operation: .repair)
    try await f.idle()
    #expect(f.service.messages[f.client]?.contains("官方清单") == true)
    #expect(f.writes.count == 1)
    f.restart()
    f.service.resume(f.client)
    try await f.idle()
    #expect(f.writes.count == 1)
    #expect(f.service.messages[f.client]?.contains("官方清单") == true)
    try FileManager.default.moveItem(at: f.directory, to: f.root.appending(path: "previous"))
    try f.writePackage()
    f.service.resume(f.client)
    try await f.idle()
    #expect(f.writes.count == 1)
    #expect(f.service.messages[f.client]?.contains("目录已变化") == true)
    #expect(OfficialGameInstaller.pendingOperation(for: f.client, defaults: f.defaults) == .repair)
  }

  @Test func lowSpaceDoesNotCreateTaskOrDirectory() async throws {
    let f = try Fixture(); defer { f.clean() }
    f.free = OfficialDownloadPolicy.reserve + 149
    f.service.install(f.client, at: f.directory); try await f.idle()
    #expect(f.writes.isEmpty && !FileManager.default.fileExists(atPath: f.directory.path))
    #expect(f.defaults.string(forKey: f.key + "pendingInstall") == nil)
    #expect(f.service.messages[f.client]?.contains("空间不足") == true)
  }

  @Test func invalidMetadataOrSizeCannotBecomeAZeroSpaceDownload() throws {
    let invalid: [Any] = [true, -1, 1.25, "1e4", " 20", "18446744073709551616", NSNull()]
    for raw in invalid {
      #expect(OfficialDownloadPolicy.bytes(raw) == nil)
      #expect(throws: OfficialDownloadPolicy.Failure.self) { try OfficialDownloadPolicy.requiredSpace(unzip: [100, raw], staging: 0) }
    }
    for raw: Any in ["0", UInt64.max] {
      #expect(throws: OfficialDownloadPolicy.Failure.self) { try OfficialDownloadPolicy.requiredSpace(unzip: [raw], staging: nil) }
    }
    #expect(try OfficialDownloadPolicy.requiredSpace(unzip: ["10", 20], staging: "3") == OfficialDownloadPolicy.reserve + 33)
  }

  @Test func wrongPackageOrAmbiguousRecordCannotAuthorizeWrites() async throws {
    let f = try Fixture(.honkaiImpact3Global); defer { f.clean() }
    var other = f.record; other["package"] = "jp_official"; f.overrideRecord = other
    #expect(OfficialDownloadPolicy.record(in: [f.record, f.record], client: f.client) == nil)
    #expect(OfficialDownloadPolicy.record(in: [other, f.record], client: f.client)?["package"] as? String == "glb_official")
    f.service.install(f.client, at: f.directory); try await f.idle()
    #expect(f.writes.isEmpty && f.defaults.string(forKey: f.key + "pendingInstall") == nil)
    f.overrideRecord = nil; f.info["package"] = "jp_official"
    f.service.install(f.client, at: f.directory); try await f.idle()
    #expect(f.writes.isEmpty)
  }

  @Test func crossPackageSuccessAndReadyWithoutCorrectPathCannotComplete() async throws {
    let f = try Fixture(.honkaiImpact3Global); defer { f.clean() }
    f.onWrite = {
      try f.writePackage()
      var event = f.event("success"); event["package"] = "sea_official"
      f.events = [event]; return nil
    }
    f.service.install(f.client, at: f.directory); try await f.idle()
    #expect(f.defaults.string(forKey: f.key + "pendingInstall") == f.directory.path)
    #expect(f.client.configuredDirectory(defaults: f.defaults) == nil)
    var ready = f.record; ready["status"] = "ready"; ready["installPath"] = f.windows + "-other"
    f.overrideRecord = ready; f.events = [f.event("success")]
    f.service.resume(f.client); try await f.idle()
    #expect(f.defaults.string(forKey: f.key + "pendingInstall") == f.directory.path)
    #expect(f.client.configuredDirectory(defaults: f.defaults) == nil)
  }

  @Test(arguments: [false,true])
  func existingDirectoryWithoutTaskWitnessIsNeverRemoved(evenWhenRegistered: Bool) async throws {
    let f = try Fixture(); defer { f.clean() }
    f.remember()
    f.registered = evenWhenRegistered; f.status = evenWhenRegistered ? "need_install" : "need_get_game"
    try FileManager.default.createDirectory(at: f.directory, withIntermediateDirectories: false)
    let personal = f.directory.appending(path: "keep.txt")
    try Data("keep".utf8).write(to: personal)
    #expect(await !f.service.discardIncompleteDownload(f.client, expectedDirectory: f.directory))
    #expect(!f.calls.contains("uninstallGame"))
    #expect(try String(contentsOf: personal, encoding: .utf8) == "keep")
  }

  @Test func replacementAfterCleanupConfirmationIsNotUninstalled() async throws {
    let f = try Fixture(); defer { f.clean() }
    f.remember(); f.registered = true; f.status = "need_install"
    try FileManager.default.createDirectory(at: f.directory, withIntermediateDirectories: false)
    let oldID = try #require(OfficialGameInstaller.directoryIdentity(f.directory))
    f.defaults.set(["path":f.directory.path,"id":oldID], forKey: f.key + "downloadDirectoryIdentity")
    let personal = f.directory.appending(path: "personal.txt")
    f.onStop = {
      try FileManager.default.moveItem(at: f.directory, to: f.root.appending(path:"old-download"))
      try FileManager.default.createDirectory(at: f.directory, withIntermediateDirectories: false)
      try Data("keep".utf8).write(to: personal)
    }
    #expect(await !f.service.discardIncompleteDownload(f.client, expectedDirectory: f.directory))
    #expect(!f.calls.contains("uninstallGame"))
    #expect(try String(contentsOf: personal, encoding: .utf8) == "keep")
  }

  @Test func filesAddedBeforeFirstSubmissionRemainUntouched() async throws {
    let f = try Fixture(); defer { f.clean() }
    let keep = f.directory.appending(path: "new-user-file")
    f.onClear = { try Data("keep".utf8).write(to: keep) }
    f.service.install(f.client, at: f.directory); try await f.idle()
    #expect(f.writes.isEmpty && f.defaults.string(forKey:f.key+"pendingInstall") == nil)
    #expect(try String(contentsOf: keep, encoding:.utf8) == "keep")
  }

  @Test func onlyVerifiedRegistrationCanResolveAmbiguousManualImport() async throws {
    let f = try Fixture(.honkaiImpact3Global); defer { f.clean() }
    try f.writePackage()
    f.registered = true; f.status = "ready"
    var foreign = f.record; foreign["package"] = "jp_official"; f.overrideRecord = foreign
    await #expect(throws: (any Error).self) { try await f.service.recognizeExistingForImport(f.directory, game: f.client) }
    f.overrideRecord = nil
    #expect(try await f.service.recognizeExistingForImport(f.directory, game: f.client).path == f.directory.path)
    #expect(f.calls == ["getLocalGameInfo", "getLocalGameInfo"])
    #expect(f.client.configuredDirectory(defaults: f.defaults) == nil)
  }

  @Test func unknownOperationDoesNotBecomeAFirstInstallOrEnableDelete() async throws {
    let f = try Fixture(); defer { f.clean() }
    f.remember("corrupt-record")
    f.service.install(f.client, at: f.directory); f.service.resume(f.client); try await f.idle()
    #expect(OfficialGameInstaller.pendingOperation(for: f.client, defaults: f.defaults) == nil)
    #expect(!f.service.canDiscardDownload(f.client) && f.calls.isEmpty)
  }

  @Test func pauseAndResumeOnlyChangeStateOnMatchingEngineEvents() async throws {
    let f = try Fixture(); defer { f.clean() }
    var stage = 0
    f.onWrite = { f.registered = true; f.status = "need_install"; return nil }
    f.onWait = {
      if stage == 0 && f.service.controllableDownloads.contains(f.client) {
        stage = 1; f.service.togglePause()
        #expect(!f.service.paused.contains(f.client))
      } else if stage == 1 && f.service.paused.contains(f.client) {
        stage = 2; f.service.togglePause()
        #expect(f.service.paused.contains(f.client))
      }
    }
    f.onControl = { action in
      if action == "pauseDownload" {
        f.events = [f.event("cancelled")]
      } else {
        do { _ = try f.succeeded() } catch { Issue.record(error) }
        f.events.insert(f.event("progressing"), at: 0)
      }
    }
    f.service.install(f.client, at: f.directory); try await f.idle()
    #expect(stage == 2 && f.writes.count == 1)
    #expect(f.service.messages[f.client] == "安装完成")
    #expect(!f.service.changingDownloadState && f.service.paused.isEmpty)
  }

  @Test func updateWithoutPatchBudgetUsesFullPlanInsteadOfOnlyReserve() async throws {
    let f = try Fixture(); defer { f.clean() }
    try f.writePackage(); f.client.saveDirectory(f.directory, defaults: f.defaults)
    f.registered = true; f.status = "need_update"; f.free = OfficialDownloadPolicy.reserve + 50
    f.service.install(f.client, operation: .update); try await f.idle()
    #expect(f.calls.contains("getGameInstallInfo") && f.writes.isEmpty)
    #expect(f.defaults.string(forKey: f.key + "pendingInstall") == nil)
    #expect(f.service.messages[f.client]?.contains("空间不足") == true)
  }

  @Test(arguments: ["zero", "numeric-zero", "blank", "null", "missing", "blank-staging", "null-staging"])
  func cachedStarRailUpdateRechecksSpaceWithoutReplacingCache(_ scenario: String) async throws {
    let f = try Fixture(.starRail); defer { f.clean() }
    f.latestVersion = { _ in "4.8.0" }
    try f.installed("4.7.0")
    f.status = "need_update"
    let cache = f.directory.appending(path: "ldiff")
    try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: false)
    let chunk = cache.appending(path: "preloaded")
    try Data("cached".utf8).write(to: chunk)
    let ini = f.directory.appending(path: "config.ini")
    let config = Data("game_biz=hkrpg_cn\ngame_version=4.7.0\ndownloading_mode=ldiff\n".utf8)
    try config.write(to: ini)
    switch scenario {
    case "zero": f.update["unzipSpace"] = "0"
    case "numeric-zero": f.update["unzipSpace"] = 0
    case "blank": f.update["unzipSpace"] = ""
    case "null": f.update["unzipSpace"] = NSNull()
    case "blank-staging", "null-staging":
      f.update["unzipSpace"] = "30"
      f.update["extraStagingSize"] = scenario == "blank-staging" ? "" as Any : NSNull()
    default: break
    }
    f.free = OfficialDownloadPolicy.reserve + (scenario.hasSuffix("staging") ? 50 : 150)
    f.onWrite = {
      #expect(try Data(contentsOf: chunk) == Data("cached".utf8))
      #expect(try Data(contentsOf: ini) == config)
      try f.installed("4.8.0")
      f.update = ["result":"success", "status":"ready"]
      f.events = [f.event("success")]
      return nil
    }
    f.service.install(f.client, operation: .update)
    try await f.idle()
    #expect(f.service.messages[f.client] == "更新完成")
    #expect(f.calls.filter { $0 == "getGameInstallInfo" }.count == 1)
    #expect(f.writes.count == 1)
    #expect(f.writes.first?["gameBiz"] as? String == "hkrpg_cn")
    #expect(f.writes.first?["packageType"] == nil && f.writes.first?["isPreDownload"] == nil)
    #expect(f.writes.first?["isInterrupted"] == nil && f.writes.first?["path"] == nil)
    #expect(f.defaults.object(forKey:f.key + "pendingInstall") == nil)
  }

  @Test(arguments: ["low-space", "invalid-plan", "wrong-client", "wrong-path", "overflow", "negative", "malformed", "boolean"])
  func cachedUpdateStillRequiresAValidBudget(_ scenario: String) async throws {
    let f = try Fixture(.starRail); defer { f.clean() }
    f.latestVersion = { _ in "4.8.0" }
    try f.installed("4.7.0")
    f.status = "need_update"
    f.update["unzipSpace"] = "0"
    switch scenario {
    case "low-space":
      f.update["extraStagingSize"] = 80
      f.free = OfficialDownloadPolicy.reserve + 209 // 100 main + 30 voice + max(80, 20) staging
    case "invalid-plan": f.info["gamePackage"] = ["unzipSpace": 0]
    case "wrong-client": f.info["gameBiz"] = "hkrpg_global"
    case "wrong-path": f.info["installPath"] = f.windows + "-other"
    case "overflow": f.update["extraStagingSize"] = UInt64.max
    case "negative": f.update["unzipSpace"] = "-1"
    case "malformed": f.update["unzipSpace"] = "5 GB"
    default: f.update["unzipSpace"] = false
    }
    f.service.install(f.client, operation: .update)
    try await f.idle()
    #expect(f.writes.isEmpty && f.clearCount == 0)
    #expect(f.defaults.object(forKey:f.key + "pendingInstall") == nil)
    if scenario == "low-space" { #expect(f.service.messages[f.client]?.contains("空间不足") == true) }
  }

  @Test(arguments: ["4.7.0", "4.6.0"])
  func onlyExactPatchEstimateCanReplaceAZeroSize(_ recorded: String) async throws {
    let f = try Fixture(.starRail); defer { f.clean() }
    f.latestVersion = { _ in "4.8.0" }
    try f.installed("4.7.0")
    f.status = "need_update"
    f.update["unzipSpace"] = "0"
    f.update["extraStagingSize"] = "20"
    f.overrideRecord = f.record
    f.overrideRecord?["version"] = recorded
    f.overrideRecord?["unzipSpace"] = "60"
    f.free = OfficialDownloadPolicy.reserve + 80
    f.onWrite = { f.events = [f.event("failed")]; return nil }
    f.service.install(f.client, operation: .update)
    try await f.idle()
    #expect(f.calls.contains("getGameInstallInfo") == (recorded != "4.7.0"))
    #expect(f.writes.count == (recorded == "4.7.0" ? 1 : 0))
  }

  @Test(arguments: ["wrong-size", "missing", "duplicate", "escape", "linked-file", "linked-dir", "linked-manifest", "no-exe", "invalid-md5"])
  func malformedAndUnsafeLocalReceiptsAreNotInstallProof(scenario: String) throws {
    let f = try Fixture(); defer { f.clean() }
    try f.writePackage()
    let manager = FileManager.default, receipt = f.directory.appending(path: "pkg_version")
    let resource = f.directory.appending(path: "StarRail_Data/resource")
    switch scenario {
    case "wrong-size": try Data("shorter?".utf8).write(to: resource)
    case "missing": try manager.removeItem(at: resource)
    case "linked-file", "linked-dir", "linked-manifest":
      let source = scenario == "linked-file" ? resource : scenario == "linked-dir" ? resource.deletingLastPathComponent() : receipt
      let external = f.root.appending(path: "outside")
      try manager.moveItem(at: source, to: external); try manager.createSymbolicLink(at: source, withDestinationURL: external)
    default:
      let text = try String(contentsOf: receipt, encoding: .utf8)
      switch scenario {
      case "duplicate": try (text + text.replacingOccurrences(of: "\u{feff}", with: "")).write(to: receipt, atomically: true, encoding: .utf8)
      case "no-exe": try ((text.components(separatedBy: "\r\n").dropFirst().joined(separator: "\n"))).write(to: receipt, atomically: true, encoding: .utf8)
      case "escape": try text.replacingOccurrences(of: "StarRail.exe", with: "../other").write(to: receipt, atomically: true, encoding: .utf8)
      default: try text.replacingOccurrences(of: #""md5"\s*:\s*"[A-Fa-f0-9]+""#, with: #""md5":"not-a-digest""#, options: .regularExpression).write(to: receipt, atomically: true, encoding: .utf8)
      }
    }
    #expect(throws: (any Error).self) { try OfficialPackageReceipt.verify(at: f.directory, client: f.client) }
  }
}

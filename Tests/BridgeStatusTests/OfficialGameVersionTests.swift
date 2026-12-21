import Foundation
import Testing
@testable import BridgeStatus

struct OfficialGameVersionTests {
  private typealias Record = [String: Any]

  private func branch(_ id: String = "1Z8W5NHUQb", _ biz: String = "hk4e_cn", tag: String = "7.3.0") -> Record {
    ["game": ["id": id, "biz": biz], "main": ["tag": tag], "pre_download": ["tag": "99.0.0"]]
  }

  private func reply(_ rows: [Record], code: Any = 0) throws -> Data {
    try JSONSerialization.data(withJSONObject: ["retcode": code, "data": ["game_branches": rows]])
  }

  @Test func selectsOnlyTheOfficialMainBranchOfEachClient() throws {
    let cases: [(MiHoYoGame, String)] = [
      (.genshin, "1Z8W5NHUQb"), (.genshinGlobal, "gopR6Cufr3"),
      (.starRail, "64kMb5iAWu"), (.starRailGlobal, "4ziysqXOQ8"),
      (.zenlessZoneZero, "x6znKlJ0xK"), (.zenlessZoneZeroGlobal, "U5hbdsT9W7"),
      (.honkaiImpact3, "osvnlOc0S8"), (.honkaiImpact3Global, "5TIVvvcwtM"),
      (.petitPlanet, "ERYDdvf0w8"), (.petitPlanetGlobal, "viiywh5G2H"),
    ]
    #expect(Set(cases.map { $0.0 }) == Set(MiHoYoGame.allCases))
    var rows = ["g0mMIvshDb", "uxB4MC7nzC", "bxPTXSET5t", "wkE5P5WsIf"].map {
      branch($0, "bh3_global", tag: "9.9.0")
    }
    let otherPackages = try reply(rows)
    #expect(throws: OfficialGameVersion.Failure.self) {
      try OfficialGameVersion.version(from: otherPackages, for: .honkaiImpact3Global)
    }
    for (index, item) in cases.enumerated() {
      rows.append(branch(item.1, item.0.officialBiz, tag: "1.\(index).0"))
    }
    let data = try reply(rows)
    for (index, item) in cases.enumerated() {
      #expect(try OfficialGameVersion.version(from: data, for: item.0) == "1.\(index).0")
    }
    var wrongPackage = branch("5TIVvvcwtM", "bh3_global")
    wrongPackage["package_name"] = "jp_official"
    #expect(throws: OfficialGameVersion.Failure.self) {
      try OfficialGameVersion.version(from: reply([wrongPackage]), for: .honkaiImpact3Global)
    }
  }

  @Test func invalidOrAmbiguousResponsesCannotConfirmAnUpdate() throws {
    var onlyPreload = branch()
    onlyPreload["main"] = NSNull()
    var wrongPackage = branch()
    wrongPackage["main"] = ["tag": "7.3.0", "package": "channel"]
    let invalid = try [
      reply([]), reply([branch()], code: 1), reply([branch()], code: false), reply([branch()], code: "0"),
      reply([branch(), branch()]), reply([branch(), branch("other")]), reply([branch("other")]),
      reply([branch("1Z8W5NHUQb", "hk4e_global")]), reply([branch("gopR6Cufr3", "hk4e_global")]),
      reply([onlyPreload]), reply([wrongPackage]), reply([branch(tag: "7.3.0-beta")]),
      Data("{}".utf8), Data("not JSON".utf8), reply([branch()]) + Data(repeating: 32, count: 262_144),
    ]
    for data in invalid {
      #expect(throws: OfficialGameVersion.Failure.self) {
        try OfficialGameVersion.version(from: data, for: .genshin)
      }
    }
  }

  @Test(arguments: [MiHoYoGame.starRail, .starRailGlobal])
  func previewRequiresOfficialBranchAndMatchingBase(_ game: MiHoYoGame) throws {
    let id = game == .starRail ? "64kMb5iAWu" : "4ziysqXOQ8"
    var row = branch(id, game.officialBiz)
    row["main"] = ["tag":"4.7.0", "branch":"main", "package_id":"one"]
    let pre: Record = ["tag":"4.8.0", "branch":"predownload", "package_id":"one", "diff_tags":["4.7.0"]]
    row["pre_download"] = pre
    let versions = try OfficialGameVersion.release(from: reply([row]), for: game)
    #expect(versions.main == "4.7.0" && versions.preDownload == "4.8.0")
    let invalid: [Record] = [["tag":"4.7.0"], ["tag":"4.6.0"], ["tag":"4.8.0-beta"], ["branch":"main"],
      ["diff_tags":["4.6.0"]], ["package_id":"two"], ["package_name":"wrong"]]
    for change in invalid {
      row["pre_download"] = pre.merging(change, uniquingKeysWith: { _, new in new })
      let result = try OfficialGameVersion.release(from: reply([row]), for: game)
      #expect(result.main == "4.7.0" && result.preDownload == nil)
    }
  }

  @Test func onlySuccessfulVerifiedHTTP200WithoutRedirectsCanSupplyABranch() throws {
    let body = try reply([branch()])
    let success = body + Data("\n200:0:0".utf8)
    #expect(try OfficialGameVersion.checkedPayload(success, exitCode: 0) == body)
    for code: Int32 in [6, 28, 60, 63] {
      #expect(throws: OfficialGameVersion.Failure.self) {
        try OfficialGameVersion.checkedPayload(success, exitCode: code)
      }
    }
    for trailer in ["", "\n301:0:0", "\n503:0:0", "\n206:0:0", "\n200:21:0", "\n200:0:1", "\n200:0:0\n"] {
      #expect(throws: OfficialGameVersion.Failure.self) {
        try OfficialGameVersion.checkedPayload(body + Data(trailer.utf8), exitCode: 0)
      }
    }
    #expect(throws: OfficialGameVersion.Failure.self) {
      try OfficialGameVersion.checkedPayload(Data(repeating: 32, count: 262_144) + success, exitCode: 0)
    }
  }

  @Test func versionsAreThreeCanonicalNumbersComparedNumerically() {
    #expect(OfficialGameVersion.compare(local: "7.9.1", latest: "7.10.0") == .orderedAscending)
    #expect(OfficialGameVersion.compare(local: "7.3.1", latest: "7.3.0") == .orderedDescending)
    #expect(OfficialGameVersion.compare(local: "7.3.0", latest: "7.3.0") == .orderedSame)
    for invalid in ["", "1", "1.2", "1..3", "1.2.", ".2.3", "1.2.3.4", "01.2.3", " 1.2.3", "1.2.3\n",
      "1.2.-1", "1.+2.3", "v1.2.3", "1.2.3-beta", "１.2.3", "4294967296.0.0"] {
      #expect(OfficialGameVersion.compare(local: invalid, latest: "1.2.3") == nil)
      #expect(OfficialGameVersion.compare(local: "1.2.3", latest: invalid) == nil)
    }
  }

  @Test(arguments: MiHoYoGame.allCases)
  func installedVersionRequiresTheRightClientAndPackage(game: MiHoYoGame) throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "Version-\(UUID())", directoryHint: .isDirectory)
    let executable = game.executableNames[0]
    try FileManager.default.createDirectory(at: root.appending(path: String(executable.dropLast(4)) + "_Data"),
      withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let config = root.appending(path: "config.ini")
    let text = "game_version=1.2.3\ngame_biz=\(game.officialBiz)\n"
    try Data(text.utf8).write(to: config)
    #expect(OfficialGameVersion.installed(at: root, for: game) == nil)
    try Data("EXE".utf8).write(to: root.appending(path: executable))
    if game == .honkaiImpact3Global {
      #expect(OfficialGameVersion.installed(at: root, for: game) == nil)
      try Data("glb_official".utf8).write(to: root.appending(path: "pkg_area_name"))
    }
    #expect(OfficialGameVersion.installed(at: root, for: game) == "1.2.3")
    let global = game.region == .global
    let official = "game_version=1.2.3\nchannel=1\nsub_channel=\(global ? 0 : 1)\n"
      + "cps=\(global ? "hyp_hoyoverse" : "hyp_mihoyo")\nuapc={\"\(game.officialBiz)\":{\"uapc\":\"\"},\"hyp\":{}}\n"
    try Data(official.utf8).write(to: config)
    #expect(OfficialGameVersion.installed(at: root, for: game) == "1.2.3")
    let other = game.client(in: game.region == .china ? .global : .china)
    #expect(OfficialGameVersion.installed(at: root, for: other) == nil)
    for bad in [text + "package=jp_official", text + "game_version=1.2.3",
      text.replacingOccurrences(of: game.officialBiz, with: other.officialBiz),
      text.replacingOccurrences(of: "1.2.3", with: "1.2.x")] {
      try Data(bad.utf8).write(to: config)
      #expect(OfficialGameVersion.installed(at: root, for: game) == nil)
    }
  }

  @Test func legacyGenshinRequiresAnUnambiguousOfficialCNInstall() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "CN-\(UUID())", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appending(path: "config.ini")
    let official = "game_version=7.3.0\nchannel=1\nsub_channel=1\ncps=hyp_mihoyo\n"
    try Data("EXE".utf8).write(to: root.appending(path: "YuanShen.exe"))
    for config in [official, official + "uapc={\"hk4e_cn\":{\"uapc\":\"\"},\"hyp\":{}}\n"] {
      try Data(config.utf8).write(to: file)
      #expect(OfficialGameVersion.installed(at: root, for: .genshin) == "7.3.0")
    }
    for bad in [official + "game_biz=hk4e_global", official.replacingOccurrences(of: "channel=1", with: "channel=14"),
      official + "uapc={\"hk4e_global\":{\"uapc\":\"\"},\"hyp\":{}}"] {
      try Data(bad.utf8).write(to: file)
      #expect(OfficialGameVersion.installed(at: root, for: .genshin) == nil)
    }
    try Data(official.utf8).write(to: file)
    try Data("schema=1\nstate=downloading\n".utf8).write(to: root.appending(path: GameInstallationRecord.markerName))
    #expect(OfficialGameVersion.installed(at: root, for: .genshin) == nil)
  }

  @Test func cancellationBeforeLookupDoesNotStartARequest() async {
    let task = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try await OfficialGameVersion.latest(for: .genshin)
    }
    await #expect(throws: CancellationError.self) { try await task.value }
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_OFFICIAL_GAME_VERSIONS"] == "1"),
    arguments: MiHoYoGame.allCases)
  func liveOfficialVersions(game: MiHoYoGame) async throws {
    let tag = try await OfficialGameVersion.latest(for: game)
    #expect(OfficialGameVersion.compare(local: tag, latest: tag) == .orderedSame)
    print("OFFICIAL_GAME_VERSION \(game.rawValue) \(tag)")
  }
}

import Darwin
import Foundation
import Testing
@testable import BridgeStatus

struct LocalDiagnosticReportTests {
  private let timestamp = "2026-11-01T10:30:15Z"
  private let os = OperatingSystemVersion(majorVersion: 27, minorVersion: 1, patchVersion: 2)
  private let local = DiagnosticVolumes(mounts: [("/", true)])

  private func fixture(_ body: (URL) throws -> Void) throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: "hoyobridge-diag-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try body(dir)
  }

  private func log(_ dir: URL, _ text: String) throws -> DiagnosticEngineLog {
    let log = DiagnosticEngineLog(storageRoot: dir)
    try FileManager.default.createDirectory(at: log.url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: log.url)
    return log
  }

  private func report(_ root: URL, version: String? = "0.1.17") -> LocalDiagnosticReport {
    LocalDiagnosticReport.collect(version: version, os: os, storageRoot: root,
      installations: MiHoYoGame.allCases.map { ($0, root.appending(path: "私人目录-\($0.rawValue)")) },
      components: [.init(component: .wine, status: .wrongArchitecture), .init(component: .dxmt, status: .digestVerified)],
      volumes: local)
  }

  @Test("JSON is a closed schema: no raw log, code, PID, host, identities or location")
  func privacyBoundary() throws {
    try fixture { dir in
      _ = try log(dir, """
        \(timestamp) engine_started code=123456789
        account=用户甲 token=canary-token Cookie: canary-cookie
        \(timestamp) engine_exited code=-77
        \(timestamp) migration_failed_zenlessZoneZero-global code=-15
        \(timestamp) migration_failed_SENSITIVE-ID code=0
        \(timestamp) debug_port_conflict code=19224
        \(timestamp) engine_connected code=0 extra=email@example.invalid
        \(timestamp) unknown code=0
        """)
      let instance = report(dir)
      #expect(instance.engineLog == .available)
      #expect(instance.recentEngineEvents == [.started, .exited, .migrationFailed, .portConflict])
      let data = try instance.json()
      let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
      #expect(Set(object.keys) == ["schemaVersion", "appVersion", "macOSVersion", "directories",
        "components", "engineLog", "recentEngineEvents"])
      let dirs = try #require(object["directories"] as? [[String: String]])
      #expect(dirs.count == 1 + MiHoYoGame.allCases.count)
      #expect(dirs.allSatisfy { Set($0.keys) == ["target", "access"] })
      #expect(Set(dirs.compactMap { $0["target"] }) == Set(["applicationSupport"] + MiHoYoGame.allCases.map(\.rawValue)))
      let checks = try #require(object["components"] as? [[String: String]])
      #expect(checks == [["component": "wine", "status": "wrongArchitecture"], ["component": "dxmt", "status": "digestVerified"]])
      let encoded = String(decoding: data, as: UTF8.self)
      for canary in [dir.lastPathComponent, "私人目录", "/Users", timestamp, "123456789", "19224", "-77",
        "用户甲", "canary-", "@", "SENSITIVE", "code=", "migration_failed_"] {
        #expect(!encoded.contains(canary))
      }
    }
  }

  @Test("Only the producer's exact record format and known public client suffixes are recognized")
  func eventGrammar() {
    for client in MiHoYoGame.allCases {
      let line = "\(timestamp) incomplete_download_cleaned_\(client.rawValue) code=0"
      #expect(DiagnosticEngineEvent.parse(line[...]) == .cleaned)
    }
    for line in ["secret engine_started code=7", "\(timestamp)  engine_started code=7",
      "\(timestamp) engine_started uid=7", "\(timestamp) engine_started code=7 token=secret",
      "\(timestamp) engine_started code=code=7", "\(timestamp) engine_exited code=999999999999999",
      "\(timestamp) incomplete_download_cleaned_../private code=0", "\(timestamp) engine_connected",
      "\(timestamp) engine_started\u{0000} code=1"] {
      #expect(DiagnosticEngineEvent.parse(line[...]) == nil)
    }
  }

  @Test("Only the bounded tail, chronological latest 30 recognized events, never a partial first record")
  func boundedTail() throws {
    try fixture { dir in
      let forgedSuffix = "\(timestamp) engine_prepare_failed code=0\n"
      let events = (0..<36).map { i in "\(timestamp) \(i < 6 ? "engine_connect_timeout" : (i == 35 ? "engine_exited" : "engine_connected")) code=12345" }.joined(separator: "\n")
      let padding = String(repeating: "x", count: DiagnosticEngineLog.byteLimit - forgedSuffix.utf8.count - events.utf8.count - 1)
      let text = "\(timestamp) engine_reconnected code=0\nprivate-fragment" + forgedSuffix + padding + "\n" + events
      let saved = try log(dir, text).recentEvents()
      #expect(saved.0 == .available)
      #expect(saved.1 == Array(repeating: DiagnosticEngineEvent.connected, count: 29) + [.exited])
      // Leave room for the forged suffix in the 30-event limit: the partial line is still dropped.
      let short = "\n\(timestamp) engine_exited code=0"
      let onlyTwo = forgedSuffix + String(repeating: "x", count: DiagnosticEngineLog.byteLimit - forgedSuffix.utf8.count - short.utf8.count) + short
      #expect(try log(dir, "token=" + onlyTwo).recentEvents().1 == [.exited])
    }
  }

  @Test("Invalid version metadata never becomes an arbitrary string field")
  func versionAllowlist() throws {
    try fixture { dir in
      for version: String? in [nil, "", "1.2-token", "123456789", "1.2.123456", "１.２", "0.2\n", "1..2"] {
        #expect(report(dir, version: version).appVersion == "development")
      }
      #expect(report(dir, version: "0.12.4").appVersion == "0.12.4")
      #expect(report(dir).macOSVersion == "27.1.2")
    }
  }

  @Test("Collection does not write probes, create missing folders or use unrelated/private logs")
  func absentAndUnknownEvents() throws {
    try fixture { dir in
      let missing = dir.appending(path: "absent")
      let empty = report(missing)
      #expect(empty.engineLog == .missing && empty.recentEngineEvents.isEmpty)
      #expect(empty.directories.allSatisfy { $0.access == .missing })
      #expect(!FileManager.default.fileExists(atPath: missing.path))
      let original = try log(dir, "unknown\nCookie: do-not-collect")
      let privateFile = original.url.deletingLastPathComponent().appending(path: "player.log")
      try Data("\(timestamp) engine_connected code=0".utf8).write(to: privateFile)
      let before = try Data(contentsOf: original.url)
      let result = report(dir)
      #expect(result.engineLog == .available && result.recentEngineEvents.isEmpty)
      #expect(result.directories.first?.access == .writable)
      #expect(try Data(contentsOf: original.url) == before)
    }
  }

  @Test("A link in any log path, hard-linked private file or FIFO is not read")
  func rejectsRedirectedFiles() throws {
    try fixture { dir in
      let actual = dir.appending(path: "actual")
      let real = try log(actual, "\(timestamp) engine_connected code=0")
      let linkRoot = dir.appending(path: "link-root")
      try FileManager.default.createSymbolicLink(at: linkRoot, withDestinationURL: actual)
      #expect(DiagnosticEngineLog(storageRoot: linkRoot).recentEvents().0 == .unavailable)
      let fake = dir.appending(path: "fake")
      let fakeLog = DiagnosticEngineLog(storageRoot: fake)
      try FileManager.default.createDirectory(at: fake, withIntermediateDirectories: true)
      try FileManager.default.createSymbolicLink(at: fakeLog.url.deletingLastPathComponent(),
        withDestinationURL: real.url.deletingLastPathComponent())
      #expect(fakeLog.recentEvents().0 == .unavailable)
      try FileManager.default.removeItem(at: fakeLog.url.deletingLastPathComponent())
      try FileManager.default.createDirectory(at: fakeLog.url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try FileManager.default.createSymbolicLink(at: fakeLog.url, withDestinationURL: real.url)
      #expect(fakeLog.recentEvents().0 == .unavailable)
      try FileManager.default.removeItem(at: fakeLog.url)
      #expect(link(real.url.path, fakeLog.url.path) == 0)
      #expect(fakeLog.recentEvents().0 == .unavailable)
      try FileManager.default.removeItem(at: fakeLog.url)
      #expect(mkfifo(fakeLog.url.path, 0o600) == 0)
      #expect(fakeLog.recentEvents().0 == .unavailable)
    }
  }

  @Test("Directory probes distinguish files, absent disks and network shares without creating or enumerating")
  func directoryMetadataOnly() throws {
    try fixture { dir in
      let regular = dir.appending(path: "file")
      try Data().write(to: regular)
      #expect(local.access(at: regular) == .invalidPath)
      #expect(local.access(at: dir.appending(path: "missing")) == .missing)
      let symlink = dir.appending(path: "link")
      try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: dir)
      #expect(local.access(at: symlink) == .invalidPath)
      let vols = DiagnosticVolumes(mounts: [("/", true), ("/Volumes/mock", false)])
      #expect(vols.access(at: URL(fileURLWithPath: "/Volumes/mock/private-name")) == .nonLocalVolume)
      #expect(vols.access(at: URL(fileURLWithPath: "/Volumes/mock2/no-mount")) == .offlineVolume)
      #expect(vols.access(at: URL(string: "https://invalid.example")!) == .invalidPath)
      #expect(DiagnosticVolumes(mounts: []).access(at: dir) == .unavailable)
    }
  }

  @Test("Read-only installation directory is inspected without attempting to write", .enabled(if: geteuid() != 0))
  func missingWriteAccess() throws {
    try fixture { dir in
      let restricted = dir.appending(path: "read-only")
      try FileManager.default.createDirectory(at: restricted, withIntermediateDirectories: false)
      guard chmod(restricted.path, 0o500) == 0 else { throw CocoaError(.fileWriteNoPermission) }
      defer { _ = chmod(restricted.path, 0o700) }
      #expect(local.access(at: restricted) == .notWritable)
      #expect(try FileManager.default.contentsOfDirectory(atPath: restricted.path).isEmpty)
    }
  }

  @Test("Active target takes priority; malformed records never become default directories or other clients")
  func activeAndCorruptTargets() throws {
    try fixture { dir in
      let suite = "LocalDiagnosticReportTests." + UUID().uuidString
      let defaults = try #require(UserDefaults(suiteName: suite))
      defer { defaults.removePersistentDomain(forName: suite) }
      let game = MiHoYoGame.starRailGlobal
      defaults.set(dir.path, forKey: game.installationDirectoryKey)
      defaults.set("/Volumes/MOCK-NAS/PRIVATE-GAME", forKey: "games.\(game.rawValue).pendingInstall")
      defaults.set("../bad", forKey: MiHoYoGame.zenlessZoneZero.installationDirectoryKey)
      defaults.set(12, forKey: MiHoYoGame.genshin.installationDirectoryKey)
      defaults.set("bad", forKey: "games.genshin-global.pendingInstall")
      defaults.set(dir.path, forKey: MiHoYoGame.genshinGlobal.installationDirectoryKey)
      defaults.set("/Volumes/unplugged/game", forKey: MiHoYoGame.honkaiImpact3Global.installationDirectoryKey)
      let volumes = DiagnosticVolumes(mounts: [("/", true), ("/Volumes/MOCK-NAS", false)])
      let result = LocalDiagnosticReport.collect(version: "0.1", os: os, storageRoot: dir,
        installations: LocalDiagnosticReport.installationTargets(defaults: defaults, volumes: volumes, legacy: { _ in nil }),
        components: [], volumes: volumes)
      func access(_ game: MiHoYoGame) -> LocalDiagnosticReport.DirectoryCheck.Access? {
        result.directories.first { $0.target == .game(game) }?.access
      }
      #expect(access(game) == .nonLocalVolume)
      #expect(access(.zenlessZoneZero) == .invalidPath)
      #expect(access(.genshin) == .invalidPath)
      #expect(access(.genshinGlobal) == .invalidPath)
      #expect(access(.honkaiImpact3Global) == .offlineVolume)
      #expect(try !String(decoding: result.json(), as: UTF8.self).contains("PRIVATE-GAME"))
    }
  }

  @Test("Legacy Trials lookup is account-free and never follows an executable or ancestor symlink")
  func legacyMarker() throws {
    try fixture { dir in
      let inner = dir.appending(path: "Trials/StarRail")
      try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
      let marker = inner.appending(path: "StarRail.exe")
      try Data().write(to: marker)
      let names = MiHoYoGame.starRail.executableNames
      #expect(local.containsLocalMarker(in: inner, names: names))
      let linkedDir = dir.appending(path: "redirect")
      try FileManager.default.createSymbolicLink(at: linkedDir, withDestinationURL: inner)
      #expect(!local.containsLocalMarker(in: linkedDir, names: names))
      try FileManager.default.removeItem(at: marker)
      try FileManager.default.createSymbolicLink(at: marker, withDestinationURL: dir)
      #expect(!local.containsLocalMarker(in: inner, names: names))
    }
  }

  @Test("Save cancellation is a no-op; invalid destinations do not perform any capture")
  func cancellationAndEarlyFailure() throws {
    var captured = false
    let capture = { captured = true; return report(URL(fileURLWithPath: "/unused")) }
    #expect(try !LocalDiagnosticReport.export(to: nil, capture: capture))
    try fixture { dir in
      for invalid in [dir.appending(path: "no-extension"), dir.appending(path: "missing/report.json"),
        URL(string: "https://invalid.example/report.json")!] {
        #expect(throws: LocalDiagnosticReport.SaveError.self) { try LocalDiagnosticReport.export(to: invalid, capture: capture) }
      }
      let remaining = try FileManager.default.contentsOfDirectory(atPath: dir.path)
      #expect(remaining.isEmpty)
    }
    #expect(!captured)
  }

  @Test("Atomic save: owner-only JSON, replacement, no leftover artifacts, symlinks are not followed")
  func writesOnlySelectedFile() throws {
    try fixture { dir in
      let output = dir.appending(path: "selected.json")
      try Data(repeating: 42, count: 12000).write(to: output)
      let instance = report(dir)
      #expect(try LocalDiagnosticReport.export(to: output) { instance })
      #expect(try Data(contentsOf: output) == instance.json())
      var st = stat()
      #expect(lstat(output.path, &st) == 0)
      #expect(st.st_mode & 0o777 == 0o600)
      #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["selected.json"])
      let link = dir.appending(path: "link.json")
      try FileManager.default.createSymbolicLink(at: link, withDestinationURL: output)
      #expect(throws: LocalDiagnosticReport.SaveError.self) { try LocalDiagnosticReport.export(to: link) { instance } }
      #expect(try Data(contentsOf: output) == instance.json())
    }
  }

  @Test("A target appearing during collection is preserved")
  func noUnconfirmedOverwrite() throws {
    try fixture { dir in
      let output = dir.appending(path: "collision.json")
      let instance = report(dir)
      // Capture itself is read-only in production. Inject creation at this point to simulate another app.
      let racer = Data("other writer".utf8)
      #expect(throws: LocalDiagnosticReport.SaveError.self) {
        try LocalDiagnosticReport.export(to: output) {
          if FileManager.default.createFile(atPath: output.path, contents: racer) == false { Issue.record("fixture write failed") }
          return instance
        }
      }
      let actual = try Data(contentsOf: output)
      let remaining = try FileManager.default.contentsOfDirectory(atPath: dir.path)
      #expect(actual == racer)
      #expect(remaining == ["collision.json"])
    }
  }

  @MainActor @Test("Both region recorders append to their injected support root, without stale snapshots")
  func scopedRecorder() throws {
    try fixture { dir in
      let root = dir.appending(path: "support")
      let cn = OfficialEngineDiagnostics(storageRoot: root), os = OfficialEngineDiagnostics(storageRoot: root)
      #expect(!FileManager.default.fileExists(atPath: root.path))
      cn.record("engine_started", code: 12345)
      os.record("migration_started_genshin-global")
      cn.record("engine_connected")
      os.record("unknown-secret")
      #expect(report(root).recentEngineEvents == [.started, .migrating, .connected])
      let localLog = try String(contentsOf: cn.url, encoding: .utf8)
      #expect(localLog.split(separator: "\n").count == 3 && !localLog.contains("unknown-secret"))
    }
  }
}

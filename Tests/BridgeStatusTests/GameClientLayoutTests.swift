import AppKit
import SwiftUI
import Testing
@testable import BridgeStatus

@MainActor
struct GameClientLayoutTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_MIGRATION_OUTPUT"] != nil))
  func rendersMigrationOffscreenWhenRequested() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["MGB_TEST_MIGRATION_OUTPUT"])
    let output = URL(fileURLWithPath: path)
    try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
    let view = NSHostingView(rootView: GameMigrationView(game: .zenlessZoneZeroGlobal,
      installer: .international, launcher: MiHoYoGameLaunchService()).frame(width: 648, height: 440))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 648, height: 440),
      styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false; window.contentView = view
    try await Task.sleep(for: .milliseconds(200))
    view.layoutSubtreeIfNeeded()
    let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    try #require(bitmap.representation(using: .png, properties: [:])).write(to: output)
    window.close()
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_SETTINGS_OUTPUT"] != nil))
  func rendersSettingsOffscreenWhenRequested() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["MGB_TEST_SETTINGS_OUTPUT"])
    let output = URL(fileURLWithPath: path, isDirectory: true)
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    for (name, content) in [("game", AnyView(LauncherSettingsView())), ("runtime", AnyView(LauncherSettingsView(initialPage: "运行环境")))] {
      let view = NSHostingView(rootView: content.frame(width: 620, height: 560))
      let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 560),
        styleMask: [.borderless], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = view
      try await Task.sleep(for: .milliseconds(250))
      view.layoutSubtreeIfNeeded()
      let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
      view.cacheDisplay(in: view.bounds, to: bitmap)
      try #require(bitmap.representation(using: .png, properties: [:])).write(to: output.appending(path: name + ".png"))
      window.close()
    }
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["MGB_TEST_LAYOUT_OUTPUT"] != nil))
  func rendersRegionalSelectorOffscreenWhenRequested() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["MGB_TEST_LAYOUT_OUTPUT"])
    let output = URL(fileURLWithPath: path, isDirectory: true)
    let game = MiHoYoGame(rawValue: ProcessInfo.processInfo.environment["MGB_TEST_LAYOUT_GAME"] ?? "") ?? .honkaiImpact3Global
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    for (name, width, height) in [("regular", 960, 640), ("compact", 720, 560)] {
      let service = MiHoYoGameLaunchService()
      var preview: OfficialGameInstaller?
#if DEBUG
      if game == .petitPlanet, ProcessInfo.processInfo.environment["MGB_TEST_LAYOUT_EXIT"] == "5",
        let exe = game.displayExecutableURL?.resolvingSymlinksInPath(),
        let exit = PetitPlanetExit(game: game, secondaryInstance: false, state: .running,
          reason: .exit, status: 5, executable: exe, isolatedRetry: false, elapsed: .seconds(17)) {
        service.presentPlanetExitForTesting(exit)
        let commands = OfficialEngineCommands(query: { _, _ in Issue.record("Preview reached an engine"); return nil }, stop: {})
        preview = OfficialGameInstaller(region: game.region, storageRoot: output, commands: commands)
      }
      if let scenario = ProcessInfo.processInfo.environment["MGB_TEST_LAYOUT_UPDATE"] {
        let commands = OfficialEngineCommands(query: { _, _ in Issue.record("Preview reached an engine"); return nil }, stop: {})
        preview = OfficialGameInstaller(region: game.region, storageRoot: output, commands: commands)
        var meter = OfficialProgressTracker()
        let transfer = OfficialTaskProgress(event: ["status":"progressing", "percent":42.6,
          "processedBytes":5_325_000_000, "totalBytes":12_500_000_000, "downloadSpeed":32_700_000,
          "writeBytes":5_320_000_000, "writeSpeed":108_600_000], operation:.update)
        let writing = meter.update(["status":"progressing", "percent":99.8888,
          "processedBytes":10_993_018_635, "totalBytes":10_993_018_635, "downloadSpeed":0,
          "writeBytes":10_980_800_875, "totalWriteBytes":10_993_018_635, "writeSpeed":5_566_092],
          operation:.update, at: .now - .seconds(scenario == "stalled" ? 10 : 0))
        if scenario.hasPrefix("pre-download") {
          preview?.previewPreDownload(game, running: scenario == "pre-download-active")
        } else {
          preview?.previewUpdate(game, current: "7.2.0", latest: "7.3.0",
            transfer: scenario == "transfer" ? transfer : ["writing", "stalled"].contains(scenario) ? writing : nil)
        }
      }
#endif
      let view = NSHostingView(rootView: ContentView(miHoYoLauncher: service, initialGame: game, previewInstaller: preview)
        .frame(width: CGFloat(width), height: CGFloat(height)))
      let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
        styleMask: [.borderless], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = view
      // Never order the test window onscreen or change the user's active application.
      try await Task.sleep(for: .milliseconds(250))
      view.layoutSubtreeIfNeeded()
      let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
      view.cacheDisplay(in: view.bounds, to: bitmap)
      let data = try #require(bitmap.representation(using: .png, properties: [:]))
      try data.write(to: output.appending(path: "\(name).png"))
      window.close()
    }
  }
}

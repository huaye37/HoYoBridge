import AppKit
import SwiftUI

@main
struct MacGameBridgeApp: App {
  @NSApplicationDelegateAdaptor(LauncherAppDelegate.self) private var appDelegate
  @StateObject private var store = StatusStore()
  @StateObject private var library = GameLibraryStore()
  @StateObject private var launcher = GameLaunchService()
  @StateObject private var installer = GameInstallationService()
  @StateObject private var runtimePreparer = RuntimePreparationService()
  @StateObject private var gptkRuntime = GPTKRuntimeService()
  @StateObject private var customLauncher = CustomGameLaunchService()

  var body: some Scene {
    WindowGroup("MacGameBridge", id: "main") {
      ContentView(
        store: store,
        library: library,
        launcher: launcher,
        installer: installer,
        runtimePreparer: runtimePreparer,
        gptkRuntime: gptkRuntime,
        customLauncher: customLauncher
      )
      .frame(minWidth: 980, minHeight: 660)
    }
    .defaultSize(width: 1180, height: 760)
    .commands {
      CommandGroup(after: .appInfo) {
        Button("添加游戏…") {
          library.addGame()
        }
        .keyboardShortcut("n", modifiers: .command)

        Button("重新检测本机") {
          Task { await store.refresh() }
        }
        .keyboardShortcut("r", modifiers: .command)
      }
    }

    Settings {
      LauncherSettingsView()
        .frame(width: 520)
        .padding(20)
    }
  }
}

final class LauncherAppDelegate: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
  }
}

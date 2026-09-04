import AppKit
import SwiftUI

@main
struct MacGameBridgeApp: App {
  @NSApplicationDelegateAdaptor(LauncherAppDelegate.self) private var appDelegate
  @StateObject private var store = StatusStore()
  @StateObject private var launcher = GameLaunchService()
  @StateObject private var installer = GameInstallationService()
  @StateObject private var runtimePreparer = RuntimePreparationService()
  @StateObject private var gptkRuntime = GPTKRuntimeService()

  var body: some Scene {
    WindowGroup("原神启动器", id: "main") {
      ContentView(
        store: store,
        launcher: launcher,
        installer: installer,
        runtimePreparer: runtimePreparer,
        gptkRuntime: gptkRuntime
      )
      .frame(minWidth: 720, minHeight: 560)
    }
    .defaultSize(width: 840, height: 640)
    .commands {
      CommandGroup(after: .appInfo) {
        Button("刷新游戏状态") {
          Task {
            await store.refresh()
            installer.refresh(selectedLocation: store.installLocation)
            runtimePreparer.refresh()
            launcher.refreshReadiness()
          }
        }
        .keyboardShortcut("r", modifiers: .command)
      }
    }

    Settings {
      LauncherSettingsView(
        gptkRuntime: gptkRuntime, launcher: launcher, runtimePreparer: runtimePreparer
      )
      .frame(width: 620, height: 560)
    }
  }
}

final class LauncherAppDelegate: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
  }
}

import AppKit
import SwiftUI

@main
struct MacGameBridgeStatusApp: App {
  @NSApplicationDelegateAdaptor(StatusAppDelegate.self) private var appDelegate
  @StateObject private var store = StatusStore()

  var body: some Scene {
    WindowGroup("MacGameBridge 状态", id: "main") {
      ContentView(store: store)
        .frame(minWidth: 900, minHeight: 620)
    }
    .defaultSize(width: 1080, height: 720)
    .commands {
      CommandGroup(after: .appInfo) {
        Button("重新检测本机") {
          Task { await store.refresh() }
        }
        .keyboardShortcut("r", modifiers: .command)
      }
    }
  }
}

final class StatusAppDelegate: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
  }
}

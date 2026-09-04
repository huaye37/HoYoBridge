import SwiftUI

struct ContentView: View {
  @ObservedObject var store: StatusStore
  @ObservedObject var launcher: GameLaunchService
  @ObservedObject var installer: GameInstallationService
  @ObservedObject var runtimePreparer: RuntimePreparationService
  @ObservedObject var gptkRuntime: GPTKRuntimeService
  @State private var showInstallCenter = false

  var body: some View {
    GameDetailView(
      launcher: launcher,
      installer: installer,
      runtimePreparer: runtimePreparer,
      gptkRuntime: gptkRuntime,
      installLocation: store.installLocation,
      installLocationError: store.installLocationError,
      showInstallCenter: { showInstallCenter = true }
    )
    .task {
      if store.report == nil { await store.refresh() }
      installer.refresh(selectedLocation: store.installLocation)
      launcher.refreshReadiness()
    }
    .sheet(isPresented: $showInstallCenter) {
      VStack(spacing: 0) {
        HStack {
          Text("安装与更新").font(.headline)
          Spacer()
          Button("完成") { showInstallCenter = false }
            .keyboardShortcut(.cancelAction)
        }
        .padding()
        Divider()
        DownloadPlanView(
          store: store, launcher: launcher, installer: installer,
          runtimePreparer: runtimePreparer
        )
      }
      .frame(width: 760, height: 600)
    }
  }
}

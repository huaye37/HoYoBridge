import SwiftUI

enum GamePrimaryAction: Equatable {
  case disabled
  case install
  case resumeInstall
  case reviewStorage
  case showInstallation
  case prepareAndLaunch
  case launch
}

enum GamePrimaryActionResolver {
  static func resolve(
    installation: GameInstallationState,
    runtime: RuntimePreparationState,
    launcher: GameLaunchState,
    storage: DownloadSpaceReadiness
  ) -> GamePrimaryAction {
    if launcher.isBusy { return .disabled }
    if case .unavailable = runtime { return .showInstallation }
    switch installation {
    case .checking:
      return .disabled
    case .notInstalled:
      switch storage {
      case .ready: return .install
      case .insufficient: return .reviewStorage
      case .unknown: return .disabled
      }
    case .resumable:
      return .resumeInstall
    case .failed:
      if case .insufficient = storage { return .reviewStorage }
      return .resumeInstall
    case .installing, .cancelling, .unavailable:
      return .showInstallation
    case .installed:
      switch runtime {
      case .ready: return .launch
      case .available, .failed: return .prepareAndLaunch
      case .checking, .preparing: return .disabled
      case .unavailable: return .showInstallation
      }
    }
  }
}

struct GameDetailView: View {
  @ObservedObject var launcher: GameLaunchService
  @ObservedObject var installer: GameInstallationService
  @ObservedObject var runtimePreparer: RuntimePreparationService
  @ObservedObject var gptkRuntime: GPTKRuntimeService
  let installLocation: InstallVolumeSelection?
  let installLocationError: String?
  let showInstallCenter: () -> Void
  @State private var launchAfterRuntimePreparation = false
  @AppStorage(LauncherPreferenceKeys.graphicsBackend)
  private var graphicsBackendRaw = GameGraphicsBackend.dxmt.rawValue

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 24) {
        hero
        if let installLocationError {
          Label(
            installLocationError + " 请在“安装位置与更新”中选择可访问的目录。", systemImage: "exclamationmark.triangle"
          )
          .foregroundStyle(.orange)
        }
        LauncherIssueView(
          installation: installer.state, runtime: runtimePreparer.state,
          launch: launcher.state, update: installer.updateState
        )
        if let notice = launcher.latestLaunchNotice {
          Label(notice, systemImage: "info.circle")
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        if !isInstalled || runtimePreparer.state != .ready {
          preparation
        }
        if case .available(_, let version) = installer.updateState {
          HStack {
            Label("新版本 \(version) 可用", systemImage: "arrow.down.circle")
            Spacer()
            Button("更新游戏", action: showInstallCenter)
          }
        }
        HStack {
          VStack(alignment: .leading, spacing: 5) {
            Text("运行环境").font(.headline)
            Text("Wine CrossOver 11.0-1 + \(selectedBackend.title)")
              .font(.callout).foregroundStyle(.secondary)
            Text("Steam 兼容组件随应用提供，自动启用，无需安装 Steam 客户端。")
              .font(.caption).foregroundStyle(.secondary)
          }
          Spacer()
          SettingsLink { Text("设置…") }
        }
        .padding(18)
        .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 16))

        HStack {
          Button("安装位置与更新…", action: showInstallCenter)
          Spacer()
          if installer.latestLogURL != nil {
            Button("安装日志") { installer.openLatestLog() }
          }
          if launcher.latestLogURL != nil {
            Button("启动日志") { launcher.openLatestLog() }
          }
        }
        .buttonStyle(.link)
      }
      .padding(28)
      .frame(maxWidth: 920, alignment: .leading)
    }
    .navigationTitle("原神启动器")
    .onChange(of: runtimePreparer.state) { _, state in
      guard launchAfterRuntimePreparation else { return }
      switch state {
      case .ready:
        launchAfterRuntimePreparation = false
        launcher.refreshReadiness()
        launcher.launchGenshin(preferences: .load())
      case .failed, .unavailable:
        launchAfterRuntimePreparation = false
      default: break
      }
    }
    .onChange(of: installer.state) { _, state in
      if case .installed = state { launcher.refreshReadiness() }
    }
    .toolbar {
      ToolbarItem {
        SettingsLink { Label("设置", systemImage: "gearshape") }
      }
    }
  }

  private var hero: some View {
    VStack(alignment: .leading, spacing: 20) {
      HStack {
        Image(systemName: "sparkles")
          .font(.system(size: 40))
          .foregroundStyle(.blue)
        VStack(alignment: .leading, spacing: 5) {
          Text("原神").font(.system(size: 36, weight: .bold))
          Text(gameVersion).foregroundStyle(.secondary)
        }
        Spacer()
      }
      Text("安装、更新、启动，都在这里。")
        .font(.title3).foregroundStyle(.secondary)
      HStack {
        if launcher.state == .running {
          Button("退出游戏", role: .destructive) { launcher.stopGame() }
            .buttonStyle(.bordered)
        } else if needsGPTKImport {
          SettingsLink { Label("先导入 GPTK", systemImage: "shippingbox") }
            .buttonStyle(.borderedProminent)
        } else {
          Button(action: performPrimaryAction) {
            Label(
              primaryActionTitle,
              systemImage: primaryAction == .launch ? "play.fill" : "arrow.down.circle"
            )
            .frame(minWidth: 150)
          }
          .buttonStyle(.borderedProminent)
          .keyboardShortcut(.return, modifiers: .command)
          .disabled(primaryAction == .disabled || gptkRuntime.state == .importing || backupIsBusy)
        }
        Spacer()
        Text(launcher.state == .running ? "游戏运行中" : "Apple Silicon · 国服")
          .font(.caption).foregroundStyle(.secondary)
      }
      .controlSize(.large)
    }
    .padding(24)
    .background(.regularMaterial, in: .rect(cornerRadius: 22))
  }

  private var preparation: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("安装准备").font(.headline)
      if case .installing(let progress) = installer.state {
        ProgressView(value: progress.fraction)
        Text(
          "\(StatusFormatting.bytes(progress.downloadedBytes)) / \(StatusFormatting.bytes(progress.totalBytes))"
        )
        .font(.caption.monospacedDigit())
        Button("暂停下载") { installer.cancel() }
      } else {
        Text(isInstalled ? "游戏文件已就绪" : "自动下载官方游戏文件，支持断点续传。")
      }
      switch runtimePreparer.state {
      case .preparing: ProgressView("正在准备 Wine、图形转换与 Steam 兼容组件…")
      case .ready: Label("运行环境已就绪", systemImage: "checkmark.circle")
      default: Text("首次安装会自动准备兼容运行环境。").foregroundStyle(.secondary)
      }
      if case .insufficient(let missing) = storageReadiness, !isInstalled {
        Text("安装位置空间不足，还需要 \(StatusFormatting.bytes(missing))。")
          .foregroundStyle(.orange)
      }
      Text("完成后点击“启动游戏”；账号登录在游戏内完成。")
        .font(.caption).foregroundStyle(.secondary)
    }
  }

  private var isInstalled: Bool {
    if case .installed = installer.state { return true }
    return false
  }

  private var gameVersion: String {
    if case .installed(let version) = installer.state {
      return version.map { "国服 · \($0)" } ?? "国服 · 已安装"
    }
    return "国服 · 尚未安装"
  }

  private var selectedBackend: GameGraphicsBackend {
    GameGraphicsBackend(rawValue: graphicsBackendRaw) ?? .dxmt
  }

  private var needsGPTKImport: Bool {
    selectedBackend == .gptk4 && !gptkRuntime.state.isReady
  }

  private var backupIsBusy: Bool {
    switch installer.backupState {
    case .creating, .restoring: true
    default: false
    }
  }

  private var storageReadiness: DownloadSpaceReadiness {
    DownloadSpacePlan.genshinOfficialCNInitialInstall.readiness(
      freeDiskBytes: installLocation?.freeDiskBytes)
  }

  private var primaryAction: GamePrimaryAction {
    GamePrimaryActionResolver.resolve(
      installation: installer.state, runtime: runtimePreparer.state,
      launcher: launcher.state, storage: storageReadiness
    )
  }

  private var primaryActionTitle: String {
    switch primaryAction {
    case .disabled: "正在准备…"
    case .install: "一键安装"
    case .resumeInstall: "继续安装"
    case .reviewStorage: "选择安装位置"
    case .showInstallation: "查看安装状态"
    case .prepareAndLaunch: "准备并启动"
    case .launch: "启动游戏"
    }
  }

  private func performPrimaryAction() {
    switch primaryAction {
    case .launch:
      launcher.refreshReadiness()
      launcher.launchGenshin(preferences: .load())
    case .prepareAndLaunch:
      launchAfterRuntimePreparation = true
      runtimePreparer.prepare()
    case .install, .resumeInstall:
      switch runtimePreparer.state {
      case .available, .failed: runtimePreparer.prepare()
      default: break
      }
      installer.startOrResume(selectedLocation: installLocation)
    case .reviewStorage, .showInstallation: showInstallCenter()
    case .disabled: break
    }
  }
}

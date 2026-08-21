import SwiftUI

enum GamePrimaryAction: Equatable {
  case disabled
  case install
  case resumeInstall
  case showInstallation
  case prepareAndLaunch
  case launch
}

enum GamePrimaryActionResolver {
  static func resolve(
    installation: GameInstallationState,
    runtime: RuntimePreparationState,
    launcher: GameLaunchState
  ) -> GamePrimaryAction {
    if launcher.isBusy { return .disabled }
    switch installation {
    case .checking:
      return .disabled
    case .notInstalled:
      return .install
    case .resumable, .failed:
      return .resumeInstall
    case .installing, .cancelling, .unavailable:
      return .showInstallation
    case .installed:
      switch runtime {
      case .ready:
        return .launch
      case .available, .failed:
        return .prepareAndLaunch
      case .checking, .preparing:
        return .disabled
      case .unavailable:
        return .showInstallation
      }
    }
  }
}

struct GameDetailView: View {
  let game: GameLibraryItem
  @ObservedObject var launcher: GameLaunchService
  @ObservedObject var installer: GameInstallationService
  @ObservedObject var runtimePreparer: RuntimePreparationService
  let installLocation: InstallVolumeSelection?
  let showInstallCenter: () -> Void
  @State private var launchAfterRuntimePreparation = false

  @AppStorage(LauncherPreferenceKeys.windowMode)
  private var windowModeRaw = GameWindowMode.windowed.rawValue
  @AppStorage(LauncherPreferenceKeys.resolution)
  private var resolutionRaw = GameResolution.balanced.rawValue
  @AppStorage(LauncherPreferenceKeys.graphicsProfile)
  private var graphicsProfileRaw = GameGraphicsProfile.balanced.rawValue
  @AppStorage(LauncherPreferenceKeys.textLanguage)
  private var textLanguageRaw = GameTextLanguage.simplifiedChinese.rawValue
  @AppStorage(LauncherPreferenceKeys.voiceLanguage)
  private var voiceLanguageRaw = GameVoiceLanguage.simplifiedChinese.rawValue
  @AppStorage(LauncherPreferenceKeys.hideAfterLaunch)
  private var hideAfterLaunch = true

  private let columns = [GridItem(.adaptive(minimum: 260), spacing: 14)]

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        hero
        launchSettings
        if let report = launcher.latestPerformanceReport {
          performanceReportCard(report)
        }
        readiness
        automationRoadmap
      }
      .padding(28)
      .frame(maxWidth: 1040, alignment: .leading)
    }
    .navigationTitle(game.title)
    .onChange(of: runtimePreparer.state) { _, state in
      guard launchAfterRuntimePreparation else { return }
      switch state {
      case .ready:
        launchAfterRuntimePreparation = false
        launcher.refreshReadiness()
        if launcher.state == .ready {
          launcher.launchGenshin(preferences: preferences)
        }
      case .failed, .unavailable:
        launchAfterRuntimePreparation = false
      case .checking, .available, .preparing:
        break
      }
    }
    .onChange(of: installer.state) { _, state in
      if case .installed = state {
        launcher.refreshReadiness()
      }
    }
    .toolbar {
      ToolbarItemGroup {
        Button {
          launcher.openGameFolder()
        } label: {
          Label("打开游戏目录", systemImage: "folder")
        }

        SettingsLink {
          Label("启动设置", systemImage: "gearshape")
        }
      }
    }
  }

  private var hero: some View {
    HStack(alignment: .center, spacing: 22) {
      RoundedRectangle(cornerRadius: 22)
        .fill(
          LinearGradient(
            colors: [.blue.opacity(0.95), .cyan.opacity(0.72)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
          )
        )
        .frame(width: 112, height: 112)
        .overlay {
          Image(systemName: "sparkles")
            .font(.system(size: 42, weight: .semibold))
            .foregroundStyle(.white)
        }
        .shadow(color: .blue.opacity(0.22), radius: 20, y: 8)

      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 9) {
          Text("原神")
            .font(.system(size: 34, weight: .bold))
          StatusBadge(state: launcher.state)
        }
        Text("国服 7.0.0 · CrossOver 11 + DXMT 0.80")
          .font(.title3)
          .foregroundStyle(.secondary)
        Text("启动前自动应用中文、窗口与兼容参数；无需终端命令。")
          .foregroundStyle(.secondary)
      }

      Spacer(minLength: 12)

      VStack(alignment: .trailing, spacing: 10) {
        if launcher.state == .running {
          Button("停止游戏", role: .destructive) {
            launcher.stopGame()
          }
          .buttonStyle(.borderedProminent)
          .controlSize(.large)
        } else {
          Button {
            performPrimaryAction()
          } label: {
            Label(primaryActionTitle, systemImage: primaryActionIcon)
              .frame(minWidth: 100)
          }
          .buttonStyle(.borderedProminent)
          .controlSize(.large)
          .disabled(!canLaunch)
        }

        if launcher.latestLogURL != nil {
          Button("查看诊断日志") {
            launcher.openLatestLog()
          }
          .buttonStyle(.link)
        }

        if let performance = launcher.performance {
          VStack(alignment: .trailing, spacing: 3) {
            Text("内存 \(performance.memoryText) · 峰值 \(performance.peakMemoryText)")
            Text(
              String(
                format: "CPU %.0f%% · %d 个兼容层进程",
                performance.cpuPercent,
                performance.processCount
              )
            )
          }
          .font(.caption.monospacedDigit())
          .foregroundStyle(.secondary)
        }
      }
    }
    .padding(22)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
  }

  private var launchSettings: some View {
    VStack(alignment: .leading, spacing: 15) {
      Label("启动设置", systemImage: "slider.horizontal.3")
        .font(.title2.bold())

      LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
        SettingPicker(
          title: "显示方式",
          detail: "默认使用可缩放的小窗口",
          selection: $windowModeRaw,
          values: GameWindowMode.allCases.map { ($0.rawValue, $0.title) }
        )
        SettingPicker(
          title: "窗口分辨率",
          detail: "窗口模式推荐 1600 × 900",
          selection: $resolutionRaw,
          values: GameResolution.allCases.map { ($0.rawValue, $0.title) }
        )
        SettingPicker(
          title: "图形档位",
          detail: "平衡档会同步降低内部渲染、阴影和环境负载",
          selection: $graphicsProfileRaw,
          values: GameGraphicsProfile.allCases.map { ($0.rawValue, $0.title) }
        )
        SettingPicker(
          title: "界面语言",
          detail: "同时修正 Wine 的 Windows 区域",
          selection: $textLanguageRaw,
          values: GameTextLanguage.allCases.map { ($0.rawValue, $0.title) }
        )
        SettingPicker(
          title: "语音语言",
          detail: "当前前缀原先明确设成了英语",
          selection: $voiceLanguageRaw,
          values: GameVoiceLanguage.allCases.map { ($0.rawValue, $0.title) }
        )
      }

      Toggle("游戏启动后隐藏 MacGameBridge", isOn: $hideAfterLaunch)
    }
    .padding(20)
    .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 18))
  }

  private var readiness: some View {
    VStack(alignment: .leading, spacing: 13) {
      Text("自动化准备")
        .font(.title2.bold())

      LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
        ReadinessItem(
          title: "游戏文件", detail: "国服 7.0.0 已校验", ready: launcher.paths?.isGameReady == true)
        ReadinessItem(
          title: "兼容运行时", detail: "CrossOver 11 / DXMT",
          ready: launcher.paths?.isRuntimeReady == true)
        ReadinessItem(
          title: "Steam 兼容入口", detail: "启动时自动接管", ready: launcher.paths?.isRuntimeReady == true)
        ReadinessItem(title: "语言与窗口配置", detail: "每次启动前自动应用", ready: true)
      }

      if case .failed(let message) = launcher.state {
        Label(message, systemImage: "exclamationmark.triangle.fill")
          .foregroundStyle(.orange)
      }
    }
  }

  private func performanceReportCard(_ report: GamePerformanceReport) -> some View {
    VStack(alignment: .leading, spacing: 15) {
      HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 4) {
          Label("最近一次运行报告", systemImage: "gauge.with.dots.needle.50percent")
            .font(.title2.bold())
          Text("\(report.graphicsProfile) · \(report.resolution) · \(report.durationText)")
            .foregroundStyle(.secondary)
        }
        Spacer()
        Text(report.assessmentTitle)
          .font(.caption.weight(.semibold))
          .foregroundStyle(.orange)
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
          .background(.orange.opacity(0.11), in: Capsule())
      }

      LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
        PerformanceMetric(
          title: "峰值内存", value: report.peakMemoryText,
          detail: "整套 Wine/游戏进程 RSS")
        PerformanceMetric(
          title: "平均内存", value: report.averageMemoryText,
          detail: "\(report.sampleCount) 个自动采样点")
        PerformanceMetric(
          title: "CPU", value: String(format: "平均 %.0f%%", report.averageCPUPercent),
          detail: String(format: "瞬时最高 %.0f%%", report.maximumCPUPercent))
        PerformanceMetric(
          title: "图形兼容事件", value: "\(report.shaderLoadCount + report.streamOutputWarningCount)",
          detail: "shader load 与 stream-output 警告")
      }

      Text(report.assessmentDetail)
        .font(.callout)
        .foregroundStyle(.secondary)
    }
    .padding(20)
    .background(.orange.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
  }

  private var automationRoadmap: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Label("产品化待办", systemImage: "checklist")
          .font(.title2.bold())
        Spacer()
        Text("下一批")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.blue)
      }

      TodoRow(title: "全新 Mac 验收", detail: "自包含下载与运行时已接通；下一步完成签名和无开发环境实测")
      TodoRow(title: "游戏更新中心", detail: "检测版本、增量下载、校验与回滚")
      TodoRow(title: "GPTK 4 / DXMT 后端切换", detail: "同一游戏做可复现 A/B 性能对比")
      TodoRow(title: "其他游戏兼容配置", detail: "现在可以加入游戏库，后续逐个建立独立运行配置")
    }
    .padding(20)
    .background(.blue.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
  }

  private var preferences: GameLaunchPreferences {
    GameLaunchPreferences(
      windowMode: GameWindowMode(rawValue: windowModeRaw) ?? .windowed,
      resolution: GameResolution(rawValue: resolutionRaw) ?? .balanced,
      graphicsProfile: GameGraphicsProfile(rawValue: graphicsProfileRaw) ?? .balanced,
      textLanguage: GameTextLanguage(rawValue: textLanguageRaw) ?? .simplifiedChinese,
      voiceLanguage: GameVoiceLanguage(rawValue: voiceLanguageRaw) ?? .simplifiedChinese,
      hideAfterLaunch: hideAfterLaunch
    )
  }

  private var canLaunch: Bool {
    primaryAction != .disabled
  }

  private var primaryAction: GamePrimaryAction {
    GamePrimaryActionResolver.resolve(
      installation: installer.state,
      runtime: runtimePreparer.state,
      launcher: launcher.state
    )
  }

  private var primaryActionTitle: String {
    switch primaryAction {
    case .disabled:
      runtimePreparer.state == .preparing ? "正在准备运行环境" : "正在检测"
    case .install: "安装游戏"
    case .resumeInstall: "继续安装"
    case .showInstallation: "查看安装进度"
    case .prepareAndLaunch: "准备并启动"
    case .launch: "启动游戏"
    }
  }

  private var primaryActionIcon: String {
    switch primaryAction {
    case .launch: "play.fill"
    case .prepareAndLaunch: "shippingbox.fill"
    case .showInstallation: "arrow.down.circle"
    case .disabled, .install, .resumeInstall: "arrow.down.circle.fill"
    }
  }

  private func performPrimaryAction() {
    switch primaryAction {
    case .launch:
      launcher.refreshReadiness()
      launcher.launchGenshin(preferences: preferences)
    case .prepareAndLaunch:
      launchAfterRuntimePreparation = true
      runtimePreparer.prepare()
    case .install, .resumeInstall:
      switch runtimePreparer.state {
      case .available, .failed:
        runtimePreparer.prepare()
      case .checking, .ready, .preparing, .unavailable:
        break
      }
      installer.startOrResume(selectedLocation: installLocation)
      showInstallCenter()
    case .showInstallation:
      showInstallCenter()
    case .disabled:
      break
    }
  }
}

private struct StatusBadge: View {
  let state: GameLaunchState

  var body: some View {
    Text(title)
      .font(.caption.weight(.semibold))
      .foregroundStyle(color)
      .padding(.horizontal, 9)
      .padding(.vertical, 5)
      .background(color.opacity(0.12), in: Capsule())
  }

  private var title: String {
    switch state {
    case .checking: "检测中"
    case .ready: "可以启动"
    case .preparing: "正在准备"
    case .running: "运行中"
    case .stopping: "正在停止"
    case .unavailable: "尚未就绪"
    case .failed: "需要检查"
    }
  }

  private var color: Color {
    switch state {
    case .ready, .running: .green
    case .checking, .preparing, .stopping: .blue
    case .unavailable, .failed: .orange
    }
  }
}

private struct SettingPicker: View {
  let title: String
  let detail: String
  @Binding var selection: String
  let values: [(String, String)]

  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      Text(title)
        .font(.headline)
      Picker(title, selection: $selection) {
        ForEach(values, id: \.0) { value, label in
          Text(label).tag(value)
        }
      }
      .labelsHidden()
      Text(detail)
        .font(.caption)
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(14)
    .background(.background.opacity(0.55), in: RoundedRectangle(cornerRadius: 13))
  }
}

private struct ReadinessItem: View {
  let title: String
  let detail: String
  let ready: Bool

  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: ready ? "checkmark.circle.fill" : "circle.dashed")
        .foregroundStyle(ready ? .green : .secondary)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.headline)
        Text(detail).font(.caption).foregroundStyle(.secondary)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(13)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13))
  }
}

private struct PerformanceMetric: View {
  let title: String
  let value: String
  let detail: String

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(title)
        .font(.caption)
        .foregroundStyle(.secondary)
      Text(value)
        .font(.title3.bold().monospacedDigit())
      Text(detail)
        .font(.caption)
        .foregroundStyle(.tertiary)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(13)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13))
  }
}

private struct TodoRow: View {
  let title: String
  let detail: String

  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      Image(systemName: "circle")
        .foregroundStyle(.secondary)
        .padding(.top, 2)
      VStack(alignment: .leading, spacing: 3) {
        Text(title).font(.headline)
        Text(detail).font(.subheadline).foregroundStyle(.secondary)
      }
    }
  }
}

struct CustomGameDetailView: View {
  let game: GameLibraryItem

  var body: some View {
    ContentUnavailableView {
      Label(game.title, systemImage: "gamecontroller")
    } description: {
      Text("游戏已经加入资料库。下一步需要为它建立独立的 Wine、图形后端和启动参数配置。")
    } actions: {
      Button("在 Finder 中显示") {
        guard let path = game.executablePath else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
      }
    }
    .navigationTitle(game.title)
  }
}

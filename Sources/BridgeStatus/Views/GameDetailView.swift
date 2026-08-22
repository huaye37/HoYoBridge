import AppKit
import SwiftUI
import UniformTypeIdentifiers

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
  @ObservedObject var gptkRuntime: GPTKRuntimeService
  let installLocation: InstallVolumeSelection?
  let showInstallCenter: () -> Void
  @State private var launchAfterRuntimePreparation = false
  @State private var resolutionOptions = GameResolutionCatalog.available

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
  @AppStorage(LauncherPreferenceKeys.graphicsBackend)
  private var graphicsBackendRaw = GameGraphicsBackend.dxmt.rawValue
  @AppStorage(LauncherPreferenceKeys.fpsUnlockMode)
  private var fpsUnlockModeRaw = GameFPSUnlockMode.disabled.rawValue
  @AppStorage(LauncherPreferenceKeys.detailedWineLoggingEnabled)
  private var detailedWineLoggingEnabled = false
  @AppStorage(LauncherPreferenceKeys.metalHUDEnabled)
  private var metalHUDEnabled = false
  @AppStorage(LauncherPreferenceKeys.automaticDXMTFallbackEnabled)
  private var automaticDXMTFallbackEnabled = true

  private let columns = [GridItem(.adaptive(minimum: 260), spacing: 14)]

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        hero
        launchSettings
        if let report = launcher.latestPerformanceReport {
          performanceReportCard(report)
        }
        if !launcher.benchmarkReports.isEmpty {
          benchmarkComparisonCard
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
        Text("国服 7.0.0 · CrossOver 11 · \(selectedBackend.title)")
          .font(.title3)
          .foregroundStyle(.secondary)
        Text("启动前自动应用中文、窗口与兼容参数；无需终端命令。")
          .foregroundStyle(.secondary)
      }

      Spacer(minLength: 12)

      VStack(alignment: .trailing, spacing: 10) {
        if launcher.state == .running {
          if launcher.benchmarkState == .waitingForScene {
            Button {
              launcher.beginGameplayBenchmark()
            } label: {
              Label("已进场，开始采样", systemImage: "record.circle")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .help("确认角色已进入大世界固定场景；10 秒稳定后自动采样 60 秒")
          }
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
          .keyboardShortcut(.return, modifiers: .command)
          .disabled(!canLaunch)

          if canBenchmark {
            Button {
              launcher.launchBenchmark(preferences: preferences)
            } label: {
              Label("启动游戏，等待进场", systemImage: "gauge.open.with.lines.needle.33percent")
            }
            .help("进入大世界后手动确认，再稳定 10 秒、采样 60 秒并自动生成报告")
          }
        }

        if let benchmarkStatus = launcher.benchmarkState.statusText {
          Label(benchmarkStatus, systemImage: benchmarkStatusIcon)
            .font(.caption)
            .foregroundStyle(benchmarkStatusColor)
            .frame(maxWidth: 220, alignment: .trailing)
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
          title: "图形后端",
          detail: gptkAvailable
            ? "GPTK 4 已可启动；性能仍以 DXMT 为默认基线"
            : "DXMT 已验证；尚未导入 GPTK 4",
          selection: $graphicsBackendRaw,
          values: GameGraphicsBackend.allCases.map { ($0.rawValue, $0.title) }
        )
        SettingPicker(
          title: "显示方式",
          detail: "默认使用可缩放的小窗口",
          selection: $windowModeRaw,
          values: GameWindowMode.allCases.map { ($0.rawValue, $0.title) }
        )
        SettingPicker(
          title: "窗口分辨率",
          detail: "\(resolutionOptions.count) 个可用模式；已标出当前桌面与原生像素",
          selection: $resolutionRaw,
          values: resolutionOptions.map {
            ($0.resolution.rawValue, $0.title)
          }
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

      DisclosureGroup {
        VStack(alignment: .leading, spacing: 12) {
          SettingPicker(
            title: "解除帧率上限",
            detail: "修改当次游戏进程；更新后不匹配会安全失效",
            selection: $fpsUnlockModeRaw,
            values: GameFPSUnlockMode.allCases.map { ($0.rawValue, $0.title) }
          )
          experimentalToggle(
            "记录详细 Wine 诊断日志",
            detail: "仅排查问题时开启；正常游玩关闭可减少日志开销",
            isOn: $detailedWineLoggingEnabled
          )
          experimentalToggle(
            "显示 Metal 性能 HUD",
            detail: "在游戏画面上显示 Metal 指标，可能轻微影响性能",
            isOn: $metalHUDEnabled
          )
          experimentalToggle(
            "GPTK 失败时自动回退 DXMT",
            detail: "检测到已知的 GPTK 启动崩溃后自动恢复已验证后端",
            isOn: $automaticDXMTFallbackEnabled
          )
          LabeledContent("Steam 兼容入口", value: "已启用（当前必需）")
            .font(.callout)
          Text("所有开关自动保存，并在下次启动时生效。解帧可能增加功耗、掉帧和账号风险。")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.top, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
      } label: {
        Label("实验功能", systemImage: "testtube.2")
          .font(.headline)
      }

      if let notice = launcher.latestLaunchNotice {
        Label(notice, systemImage: "arrow.triangle.2.circlepath.circle.fill")
          .foregroundStyle(.orange)
      }

      if !gptkAvailable {
        Link(destination: URL(string: "https://developer.apple.com/games/game-porting-toolkit/")!) {
          Label("查看 Apple GPTK 4 官方页面", systemImage: "arrow.up.right.square")
        }
      }

      switch gptkRuntime.state {
      case .checking:
        Label("正在检查本地 GPTK", systemImage: "magnifyingglass")
          .foregroundStyle(.secondary)
      case .missing:
        Button {
          chooseGPTKPackage()
        } label: {
          Label("导入 Apple GPTK 4 DMG…", systemImage: "externaldrive.badge.plus")
        }
      case .importing:
        ProgressView("正在校验并导入 GPTK 4…")
      case .ready(let version):
        HStack {
          Label("GPTK \(version) 已导入", systemImage: "checkmark.seal.fill")
            .foregroundStyle(.green)
          Button("更换版本…") {
            chooseGPTKPackage()
          }
          .buttonStyle(.link)
        }
      case .failed(let message):
        HStack {
          Label(message, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
          Button("重新选择…") {
            chooseGPTKPackage()
          }
          .buttonStyle(.link)
        }
      }
    }
    .padding(20)
    .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 18))
  }

  private var readiness: some View {
    VStack(alignment: .leading, spacing: 13) {
      HStack(alignment: .firstTextBaseline) {
        VStack(alignment: .leading, spacing: 3) {
          Text("一键准备进度")
            .font(.title2.bold())
          Text(setupProgressTitle)
            .font(.headline)
        }
        Spacer()
        Text(setupProgress.fraction, format: .percent.precision(.fractionLength(0)))
          .font(.title3.bold().monospacedDigit())
          .foregroundStyle(setupProgressColor)
      }

      ProgressView(value: setupProgress.fraction)
        .tint(setupProgressColor)

      Text(setupProgressDetail)
        .font(.callout)
        .foregroundStyle(.secondary)

      LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
        SetupStepItem(title: "1. 磁盘预检", detail: storageStepDetail, state: setupProgress.storage)
        SetupStepItem(title: "2. 游戏文件", detail: gameStepDetail, state: setupProgress.game)
        SetupStepItem(
          title: "3. 兼容运行环境", detail: runtimeStepDetail, state: setupProgress.runtime)
        SetupStepItem(title: "4. 启动就绪", detail: launchStepDetail, state: setupProgress.launch)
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
          Label(reportTitle(report), systemImage: "gauge.with.dots.needle.50percent")
            .font(.title2.bold())
          Text(
            "\(backendTitle(report.graphicsBackend)) · \(report.graphicsProfile) · \(report.resolution) · \(report.durationText)"
          )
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
        if let frames = report.framePerformance {
          PerformanceMetric(
            title: "平均帧率", value: String(format: "%.1f FPS", frames.averageFPS),
            detail: "\(frames.frameCount) 个逐帧样本")
          PerformanceMetric(
            title: "1% Low", value: String(format: "%.1f FPS", frames.onePercentLowFPS),
            detail: String(format: "P99 %.2f ms", frames.percentile99FrameTimeMilliseconds))
          PerformanceMetric(
            title: "帧时间波动",
            value: String(format: "%.2f ms", frames.frameTimeStandardDeviationMilliseconds),
            detail: String(
              format: "慢帧 %d 个（%.2f%%）", frames.slowFrameCount, frames.slowFramePercent))
          PerformanceMetric(
            title: "GPU 时间", value: String(format: "平均 %.2f ms", frames.averageGPUTimeMilliseconds),
            detail: String(format: "P95 %.2f ms", frames.percentile95GPUTimeMilliseconds))
        }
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
      if report.benchmarkKind == "gameplay" {
        Text("画面正确性需与本轮实际画面人工核对，帧数本身不能证明渲染正确。")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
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
        Text("持续迭代")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.blue)
      }

      TodoRow(title: "全新 Mac 验收", detail: "自包含下载与运行时已接通；下一步完成签名和无开发环境实测")
      TodoRow(title: "游戏更新中心", detail: "已有版本检测、复用正确文件的更新、校验和 APFS 一键回滚")
      TodoRow(
        title: "GPTK 4 / DXMT 后端",
        detail: gptkAvailable
          ? "GPTK 4.0b2 已可启动；启动界面数据倾向 DXMT，游戏内基准待完成"
          : "已接通官方 DMG 导入；导入后自动建立独立 D3DMetal 运行时")
      TodoRow(title: "其他游戏兼容配置", detail: "已能建立独立 Prefix 并通用启动；按游戏继续补专用 profile")
    }
    .padding(20)
    .background(.blue.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
  }

  private var benchmarkComparisonCard: some View {
    VStack(alignment: .leading, spacing: 15) {
      HStack {
        Label("图形后端基准对比", systemImage: "chart.bar.xaxis")
          .font(.title2.bold())
        Spacer()
        Text("仅游戏内有效采样")
          .font(.caption)
          .foregroundStyle(.secondary)
      }

      LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
        ForEach(GameGraphicsBackend.allCases) { backend in
          if let report = launcher.benchmarkReports[backend],
            let frames = report.framePerformance
          {
            VStack(alignment: .leading, spacing: 9) {
              Text(backendTitle(backend.rawValue))
                .font(.headline)
              Text("\(report.graphicsProfile) · \(report.resolution)")
                .font(.caption)
                .foregroundStyle(.secondary)
              HStack(spacing: 18) {
                benchmarkValue("平均", String(format: "%.1f FPS", frames.averageFPS))
                benchmarkValue("1% Low", String(format: "%.1f FPS", frames.onePercentLowFPS))
              }
              HStack(spacing: 18) {
                benchmarkValue("CPU", String(format: "%.0f%%", report.averageCPUPercent))
                benchmarkValue("内存", report.averageMemoryText)
              }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
          }
        }
      }

      Text("只有画质档位、分辨率和测试场景一致时，才应直接比较两组结果。")
        .font(.caption)
        .foregroundStyle(.secondary)
    }
    .padding(20)
    .background(.blue.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
  }

  private func benchmarkValue(_ title: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(title)
        .font(.caption)
        .foregroundStyle(.secondary)
      Text(value)
        .font(.headline.monospacedDigit())
    }
  }

  private var preferences: GameLaunchPreferences {
    GameLaunchPreferences(
      graphicsBackend: GameGraphicsBackend(rawValue: graphicsBackendRaw) ?? .dxmt,
      windowMode: GameWindowMode(rawValue: windowModeRaw) ?? .windowed,
      resolution: GameResolution(rawValue: resolutionRaw) ?? .balanced,
      graphicsProfile: GameGraphicsProfile(rawValue: graphicsProfileRaw) ?? .balanced,
      textLanguage: GameTextLanguage(rawValue: textLanguageRaw) ?? .simplifiedChinese,
      voiceLanguage: GameVoiceLanguage(rawValue: voiceLanguageRaw) ?? .simplifiedChinese,
      hideAfterLaunch: hideAfterLaunch,
      fpsUnlockMode: GameFPSUnlockMode(rawValue: fpsUnlockModeRaw) ?? .disabled,
      detailedWineLoggingEnabled: detailedWineLoggingEnabled,
      metalHUDEnabled: metalHUDEnabled,
      automaticDXMTFallbackEnabled: automaticDXMTFallbackEnabled
    )
  }

  private func experimentalToggle(
    _ title: String,
    detail: String,
    isOn: Binding<Bool>
  ) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Toggle(title, isOn: isOn)
      Text(detail)
        .font(.caption)
        .foregroundStyle(.secondary)
    }
  }

  private var canLaunch: Bool {
    primaryAction != .disabled && gptkRuntime.state != .importing
  }

  private var canBenchmark: Bool {
    primaryAction == .launch && !launcher.benchmarkState.isActive && !needsGPTKImport
  }

  private var selectedBackend: GameGraphicsBackend {
    GameGraphicsBackend(rawValue: graphicsBackendRaw) ?? .dxmt
  }

  private var benchmarkStatusIcon: String {
    switch launcher.benchmarkState {
    case .failed: "exclamationmark.triangle.fill"
    case .completed: "checkmark.circle.fill"
    case .waitingForScene: "figure.walk"
    case .idle, .preparing, .warmingUp, .measuring, .finishing: "timer"
    }
  }

  private var benchmarkStatusColor: Color {
    switch launcher.benchmarkState {
    case .failed: .orange
    case .completed: .green
    case .idle, .preparing, .waitingForScene, .warmingUp, .measuring, .finishing: .secondary
    }
  }

  private func reportTitle(_ report: GamePerformanceReport) -> String {
    switch report.benchmarkKind {
    case "gameplay": "最近一次游戏内基准"
    case "startup": "最近一次启动界面基准"
    default: "最近一次运行报告"
    }
  }

  private func backendTitle(_ rawValue: String) -> String {
    switch GameGraphicsBackend(rawValue: rawValue) {
    case .dxmt: "DXMT 0.80"
    case .gptk4: "GPTK 4"
    case nil: rawValue
    }
  }

  private var gptkAvailable: Bool { gptkRuntime.state.isReady }

  private var needsGPTKImport: Bool {
    preferences.graphicsBackend == .gptk4 && !gptkAvailable
  }

  private var primaryAction: GamePrimaryAction {
    GamePrimaryActionResolver.resolve(
      installation: installer.state,
      runtime: runtimePreparer.state,
      launcher: launcher.state,
      storage: initialInstallStorageReadiness
    )
  }

  private var primaryActionTitle: String {
    if needsGPTKImport { return "导入 GPTK 4" }
    return switch primaryAction {
    case .disabled:
      setupProgress.stage == .checking ? "正在检查空间" : "正在准备"
    case .install: "安装游戏"
    case .resumeInstall: "继续安装"
    case .reviewStorage: "调整安装位置"
    case .showInstallation: "查看安装进度"
    case .prepareAndLaunch: "准备并启动"
    case .launch: "启动游戏"
    }
  }

  private var primaryActionIcon: String {
    if needsGPTKImport { return "externaldrive.badge.plus" }
    return switch primaryAction {
    case .launch: "play.fill"
    case .prepareAndLaunch: "shippingbox.fill"
    case .reviewStorage: "externaldrive.badge.exclamationmark"
    case .showInstallation: "arrow.down.circle"
    case .disabled, .install, .resumeInstall: "arrow.down.circle.fill"
    }
  }

  private func performPrimaryAction() {
    if needsGPTKImport {
      chooseGPTKPackage()
      return
    }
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
    case .reviewStorage, .showInstallation:
      showInstallCenter()
    case .disabled:
      break
    }
  }

  private func chooseGPTKPackage() {
    let panel = NSOpenPanel()
    panel.title = "选择从 Apple Developer 下载的 GPTK 4 DMG"
    panel.prompt = "导入"
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.allowedContentTypes = [.diskImage]
    guard panel.runModal() == .OK, let url = panel.url else { return }
    gptkRuntime.importPackage(from: url)
  }

  private var initialInstallStorageReadiness: DownloadSpaceReadiness {
    DownloadSpacePlan.genshinOfficialCNInitialInstall.readiness(
      freeDiskBytes: installLocation?.freeDiskBytes)
  }

  private var setupProgress: GameSetupProgress {
    GameSetupProgressResolver.resolve(
      installation: installer.state,
      runtime: runtimePreparer.state,
      launcher: launcher.state,
      storage: initialInstallStorageReadiness
    )
  }

  private var setupProgressTitle: String {
    switch setupProgress.stage {
    case .checking: "正在检查本机条件"
    case .storageInsufficient: "需要调整安装位置"
    case .readyToInstall: "可以开始一键准备"
    case .installingGame: "正在准备游戏文件"
    case .installingGameAndRuntime: "游戏与运行环境正在并行准备"
    case .preparingRuntime: "正在准备兼容运行环境"
    case .needsAttention: "当前步骤需要重试"
    case .ready: "全部准备完成"
    }
  }

  private var setupProgressDetail: String {
    switch setupProgress.stage {
    case .checking: "完成磁盘检查后，主按钮会自动进入下一步。"
    case .storageInsufficient(let missingBytes):
      "当前位置还缺少 \(StatusFormatting.bytes(missingBytes))，选择其他磁盘后即可继续。"
    case .readyToInstall: "一次点击会同时开始游戏下载和运行环境准备。"
    case .installingGame: "已验证内容会保留，失败后仍可从当前进度继续。"
    case .installingGameAndRuntime: "两项任务互不阻塞；完成后启动器会自动重新检测。"
    case .preparingRuntime: "正在安装固定 CrossOver、DXMT 与 Steam 兼容入口。"
    case .needsAttention: "主按钮会重试当前步骤；详细错误和日志仍可在安装中心查看。"
    case .ready: "游戏、运行环境和启动配置都已就绪，可以直接启动。"
    }
  }

  private var setupProgressColor: Color {
    switch setupProgress.stage {
    case .ready: .green
    case .storageInsufficient, .needsAttention: .orange
    case .checking, .readyToInstall, .installingGame, .installingGameAndRuntime,
      .preparingRuntime:
      .blue
    }
  }

  private var storageStepDetail: String {
    if case .installed = installer.state { return "已安装游戏，无需首次安装预算" }
    switch initialInstallStorageReadiness {
    case .ready(let remainingBytes):
      return "通过，完成后预计仍余 \(StatusFormatting.bytes(remainingBytes))"
    case .insufficient(let missingBytes):
      return "空间不足，还缺 \(StatusFormatting.bytes(missingBytes))"
    case .unknown: return "正在读取所选磁盘容量"
    }
  }

  private var gameStepDetail: String {
    switch installer.state {
    case .installed(let version):
      return version.map { "国服 \($0) 已安装" } ?? "游戏文件已安装"
    case .installing(let progress):
      return "已完成 \(progress.fraction.formatted(.percent.precision(.fractionLength(0))))"
    case .resumable: return "发现可续传内容"
    case .failed(let message), .unavailable(let message): return message
    case .cancelling: return "正在安全暂停"
    case .checking: return "正在识别游戏目录"
    case .notInstalled: return "尚未开始"
    }
  }

  private var runtimeStepDetail: String {
    switch runtimePreparer.state {
    case .ready: "CrossOver 11、DXMT 与 Steam 已就绪"
    case .preparing: "正在安装到独立用户目录"
    case .available: "固定运行时资产可用"
    case .checking: "正在检测"
    case .failed(let message), .unavailable(let message): message
    }
  }

  private var launchStepDetail: String {
    switch launcher.state {
    case .ready: "启动配置已就绪"
    case .running: "游戏正在运行"
    case .preparing: "正在应用中文、窗口和图形参数"
    case .stopping: "正在停止游戏"
    case .checking: "等待前两步完成"
    case .failed(let message), .unavailable(let message): message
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

private struct SetupStepItem: View {
  let title: String
  let detail: String
  let state: GameSetupStepState

  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: icon)
        .foregroundStyle(color)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.headline)
        Text(detail).font(.caption).foregroundStyle(.secondary)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(13)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13))
  }

  private var icon: String {
    switch state {
    case .pending: "circle.dashed"
    case .active: "arrow.triangle.2.circlepath.circle.fill"
    case .complete: "checkmark.circle.fill"
    case .attention: "exclamationmark.triangle.fill"
    }
  }

  private var color: Color {
    switch state {
    case .pending: .secondary
    case .active: .blue
    case .complete: .green
    case .attention: .orange
    }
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
  @ObservedObject var launcher: CustomGameLaunchService

  var body: some View {
    VStack(alignment: .leading, spacing: 22) {
      HStack(spacing: 18) {
        RoundedRectangle(cornerRadius: 20)
          .fill(Color.indigo.gradient)
          .frame(width: 92, height: 92)
          .overlay {
            Image(systemName: "gamecontroller.fill")
              .font(.system(size: 34))
              .foregroundStyle(.white)
          }
        VStack(alignment: .leading, spacing: 7) {
          Text(game.title).font(.largeTitle.bold())
          Text("通用 CrossOver 11 + DXMT 0.80 · 实验配置 r\(game.profileRevision)")
            .foregroundStyle(.secondary)
          Text("首次启动会自动建立独立 Wine 前缀，不会污染原神环境。")
            .foregroundStyle(.secondary)
        }
        Spacer()
        if launcher.state == .running, launcher.activeGameID == game.id {
          Button("停止", role: .destructive) { launcher.stop() }
            .buttonStyle(.borderedProminent)
        } else {
          Button {
            launcher.launch(game)
          } label: {
            Label("准备并启动", systemImage: "play.fill")
          }
          .buttonStyle(.borderedProminent)
          .disabled(launcher.state.isBusy || launcher.state == .running)
        }
      }

      GroupBox("兼容说明") {
        VStack(alignment: .leading, spacing: 8) {
          Label("自动复用已验证的 CrossOver 11 + DXMT 运行时", systemImage: "checkmark.circle.fill")
          Label("每个游戏使用独立前缀和诊断日志", systemImage: "square.stack.3d.up.fill")
          Label("需要专用启动器、DRM 或特殊补丁的游戏仍可能启动失败", systemImage: "exclamationmark.triangle.fill")
        }
        .padding(.vertical, 6)
      }

      HStack {
        Button("在 Finder 中显示") {
          guard let path = game.executablePath else { return }
          NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        }
        if launcher.latestLogURL != nil {
          Button("查看诊断日志") { launcher.openLatestLog() }
        }
      }

      if case .failed(let message) = launcher.state {
        Label(message, systemImage: "exclamationmark.triangle.fill")
          .foregroundStyle(.orange)
      }
      Spacer()
    }
    .padding(28)
    .navigationTitle(game.title)
  }
}

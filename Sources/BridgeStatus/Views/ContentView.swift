import SwiftUI

struct ContentView: View {
  @Environment(\.scenePhase) private var scenePhase
  @ObservedObject var miHoYoLauncher: MiHoYoGameLaunchService
  @ObservedObject private var chineseInstaller = OfficialGameInstaller.shared
  @ObservedObject private var globalInstaller = OfficialGameInstaller.international
  @State private var selectedGame: MiHoYoGame = MiHoYoGame.starRail.rememberedClient()
  @State private var prerequisiteIssue: String?
  private let previewInstaller: OfficialGameInstaller?

  init(miHoYoLauncher: MiHoYoGameLaunchService, initialGame: MiHoYoGame? = nil,
    previewInstaller: OfficialGameInstaller? = nil) {
    self.previewInstaller = previewInstaller
    self.miHoYoLauncher = miHoYoLauncher
    self._selectedGame = State(initialValue: initialGame ?? MiHoYoGame.starRail.rememberedClient())
  }

  var body: some View {
    ZStack(alignment: .top) {
      Group {
        MiHoYoGameDetailView(game: selectedGame, launcher: miHoYoLauncher, selection: $selectedGame,
          previewInstaller: previewInstaller)
      }
      .id(selectedGame)
      .transition(.opacity)

      HStack {
        MiHoYoGameNavigationBar(selection: $selectedGame)
          .frame(width: CGFloat(MiHoYoGame.navigationGames.count * 104 + 12), height: 52)
        Spacer()
        SettingsLink {
          Label("设置", systemImage: "gearshape")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white.opacity(0.9))
            .frame(height: 42)
        }
        .buttonStyle(.plain)
        .allowsWindowActivationEvents(true)
        .help("启动设置")
      }
      .padding(.horizontal, 32)
      .padding(.vertical, 8)
      .shadow(color: .black.opacity(0.6), radius: 8, y: 2)
    }
    .animation(.easeOut(duration: 0.16), value: selectedGame)
    .onChange(of: selectedGame) { _, value in
      value.rememberRegion()
      Task { await LauncherArtworkStore.shared.refreshIfNeeded(regions: [value.region]) }
    }
    .task {
      prerequisiteIssue = await Task.detached(priority: .utility) {
        LauncherPrerequisites.issue()
      }.value
    }
    .alert("需要准备运行环境", isPresented: Binding(
      get: { prerequisiteIssue != nil },
      set: { if !$0 { prerequisiteIssue = nil } }
    )) {
      Button("Apple 安装指引") {
        NSWorkspace.shared.open(LauncherPrerequisites.rosettaGuide)
      }
      Button("关闭", role: .cancel) {}
    } message: {
      Text(prerequisiteIssue ?? "")
    }
    .task { if previewInstaller == nil { await LauncherArtworkStore.shared.refreshIfNeeded() } }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active && previewInstaller == nil {
        Task { await LauncherArtworkStore.shared.refreshIfNeeded() }
      }
    }

  }
}

private struct MiHoYoGameDetailView: View {
  @Environment(\.scenePhase) private var scenePhase
  @ObservedObject private var officialInstaller: OfficialGameInstaller
  let game: MiHoYoGame
  @ObservedObject var launcher: MiHoYoGameLaunchService
  @ObservedObject private var secondaryInstance = MiHoYoGameLaunchService.secondaryInstance
  @State private var confirmSecond = false
  @State private var environmentRequest: PlanetEnvironmentRequest?
  @State private var wineTrial: URL?
  @Binding var selection: MiHoYoGame
  private let previewing: Bool
  init(game: MiHoYoGame, launcher: MiHoYoGameLaunchService, selection: Binding<MiHoYoGame>,
    previewInstaller: OfficialGameInstaller? = nil) {
    self.game = game
    self.launcher = launcher
    self._selection = selection
    self.officialInstaller = previewInstaller ?? OfficialGameInstaller.service(for: game)
    self.previewing = previewInstaller != nil
  }
  @State private var refreshID = UUID()
  @State private var locationError: String?
  @State private var locating = false
  @State private var storagePerformanceNotice: String?
  @State private var networkInstallation = false
  @State private var showRepairConfirmation = false
  @State private var showAssociationConfirmation = false
  @State private var showMigration = false
  @State private var uninstallDirectory: URL?
  @State private var showUninstallConfirmation = false
  @State private var showDiscardConfirmation = false
  @State private var discardDirectory: URL?
  @State private var diskUsage: GameDiskUsage?
  @State private var measuringDiskUsage = false
  @State private var diskUsageRevision = UUID()

  var body: some View {
    VStack(spacing: 0) {
      Spacer()
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 18) {
          Text(game.title)
            .font(.system(size: 38, weight: .semibold, design: .serif))
            .foregroundStyle(.white)
            .gesture(WindowDragGesture())
          GameClientSwitcher(selection: $selection)
        }
        Text(game.tagline)
          .font(.system(size: 15))
          .foregroundStyle(.white.opacity(0.95))
        if game.baseGame == .petitPlanet {
          Text(game.region == .china
            ? "国服 1.0.0 · 有 M1 玩家在新环境中成功游玩。登录白屏可退出游戏后从「…」切换环境。"
            : "国际服 1.0.0 · 单窗口曾到达登录界面，持续游玩待验证")
            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
        } else if game.region == .global {
          Text(game == .zenlessZoneZeroGlobal
            ? "国际服 3.3.0 已有本机磁盘正常启动反馈，持续游玩仍待验证"
            : "国际服下载管理已接入，游戏启动兼容性尚待实测")
            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
        }
        if let advice = game.storageRecommendation {
          Label(advice, systemImage: "internaldrive")
            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.85))
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 44)
      .allowsWindowActivationEvents(true)
      .padding(.bottom, 36)
      VStack(spacing: 18) {
        if let message = officialInstaller.blockingMessage(for: game) {
          Text(message).font(.callout).foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        if let message = officialInstaller.messages[game], officialInstaller.progress[game] == nil {
          Text(message).font(.callout).foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        launchIssue
        if secondaryInstance.stateGame == game {
          switch secondaryInstance.state {
          case .running: Text("第二客户端运行中").foregroundStyle(.white)
          case .preparing:
            Text(secondaryInstance.copyPercent.map { $0 < 100 ? "正在复制第二客户端：\($0)%" : "正在准备启动第二客户端…" } ?? "正在准备第二客户端…")
              .foregroundStyle(.white)
          case .stopping: Text("正在退出第二客户端…").foregroundStyle(.white)
          case .failed(let reason), .unavailable(let reason): Text("第二客户端：" + reason).foregroundStyle(.orange)
          default: EmptyView()
          }
        }
        if let offer = officialInstaller.preDownloads[game], isInstalled, !game.installationDiskOffline,
          !officialInstaller.blocksLaunch(for: game),
          (!officialInstaller.updates.contains(game) || officialInstaller.preDownloadOwner == game) {
          GamePreDownloadView(game: game, offer: offer, installer: officialInstaller)
        }
        HStack(spacing: 16) {
          if let progress = officialInstaller.progress[game] {
            OfficialTaskProgressView(progress: progress)
              .frame(maxWidth: .infinity, alignment: .leading)
          } else {
            VStack(alignment: .leading, spacing: 7) {
              Text(statusTitle).font(.system(size: 17, weight: .semibold))
              if isInstalled, !launcher.occupied, let notice = officialInstaller.versionNotices[game] {
                Text(notice).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.95))
                  .fixedSize(horizontal: false, vertical: true)
              }
              Text(statusSubtitle).font(.system(size: 13)).foregroundStyle(.white.opacity(0.9))
                .lineLimit(1).truncationMode(.middle)
              if measuringDiskUsage || diskUsage != nil {
                Text(diskUsageText)
                  .font(.system(size: 12)).foregroundStyle(.white.opacity(0.8))
              }
              if isInstalled, let storagePerformanceNotice {
                Text(storagePerformanceNotice)
                  .font(.system(size: 12))
                  .foregroundStyle(.white.opacity(0.8))
                  .frame(maxWidth: 520, alignment: .leading)
                  .fixedSize(horizontal: false, vertical: true)
              }
            }
            Spacer()
          }
          if let migration = officialInstaller.migrationProgress[game] {
            Button(migration.phase + "…") { showMigration = true }.buttonStyle(.bordered)
          } else if officialInstaller.cleaningDownloads.contains(game) {
            ProgressView("正在清理下载…")
          } else if launcher.state == .running, launcher.activeGame == game {
            Button("退出游戏") { launcher.stop() }.buttonStyle(.bordered)
          } else if game == .petitPlanet, launcher.runningPlanetWine118, launcher.state == .preparing {
            ProgressView().controlSize(.small).accessibilityLabel("正在准备 Wine 11.8")
            Button("取消启动") { launcher.stop() }
          } else if officialInstaller.checking.contains(game) {
            ProgressView().controlSize(.small).accessibilityLabel("正在检查游戏状态")
          } else if officialInstaller.busy.contains(game) {
            if officialInstaller.uninstalling.contains(game) {
              ProgressView("正在卸载…")
            } else if officialInstaller.controllableDownloads.contains(game) {
              let paused = officialInstaller.paused.contains(game)
              let action = officialInstaller.changingDownloadState ? (paused ? "正在恢复…" : "正在暂停…")
                : (paused ? "继续" : "暂停") + (officialInstaller.activeOperations[game]?.label ?? "下载")
              Button { officialInstaller.togglePause() } label: {
                Label(action, systemImage: paused ? "play.fill" : "pause.fill")
                  .frame(minWidth: 104, minHeight: 32)
              }
              .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(LauncherTheme.accent)
              .disabled(officialInstaller.changingDownloadState)
            } else {
              ProgressView().controlSize(.small).accessibilityLabel("正在处理任务")
            }
          } else if officialInstaller.hasPendingUninstall(game) {
            Button("检查卸载结果") { officialInstaller.reconcileUninstall(game) }
              .disabled(!officialInstaller.busy.isEmpty || !officialInstaller.checking.isEmpty || launcher.state.isBusy || launcher.state == .running)
          } else if game.installationDiskOffline {
            Button("重新检查磁盘") { refreshID = UUID() }
              .disabled(officialInstaller.busy.contains(game) || launcher.occupied)
          } else if let pending = OfficialGameInstaller.pendingOperation(for: game) {
            Button { officialInstaller.resume(game) } label: {
              Label("继续\(pending.label)", systemImage: "arrow.down.circle.fill")
                .font(.system(size: 17, weight: .semibold)).frame(minWidth: 160, minHeight: 40)
            }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(LauncherTheme.accent)
            .disabled(!officialInstaller.canResume(game) || launcher.occupied || secondBlocksMaintenance || game.installationDiskOffline)
          } else if isInstalled && officialInstaller.updates.contains(game) {
            Button { officialInstaller.install(game, operation: .update) } label: {
              Label("更新游戏", systemImage: "arrow.down.circle.fill")
                .font(.system(size: 17, weight: .semibold)).frame(minWidth: 160, minHeight: 40)
            }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(LauncherTheme.accent)
            .disabled(!canManage || locating)
          } else if isInstalled {
            Button { locationError = nil; launcher.launch(game) } label: {
              Label("开始游戏", systemImage: "play.fill")
                .font(.system(size: 17, weight: .semibold))
                .frame(minWidth: 160, minHeight: 40)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(LauncherTheme.accent)
            .disabled(launcher.state.isBusy || launcher.state == .running || officialInstaller.blocksLaunch(for: game))
          } else {
            Button("一键安装") { officialInstaller.install(game) }
              .buttonStyle(.borderedProminent)
              .tint(LauncherTheme.accent)
              .disabled(officialInstaller.isOccupied || launcher.state.isBusy || launcher.state == .running)
          }
          Menu {
            if game == .petitPlanet, isInstalled {
              if launcher.rememberedPlanetWine != nil {
                Button("恢复 CrossOver · \(launcher.defaultPlanetEnvironment.title)") { launcher.restorePlanetCrossOver() }
                  .disabled(launcher.occupied)
              } else {
                Button("试用 Wine 11.8…") { wineTrial = game.displayExecutableURL?.resolvingSymlinksInPath() }
                  .disabled(!canChoosePlanetEnvironment)
              }
              Button("用\(launcher.defaultPlanetEnvironment.other.title)启动…") {
                guard let executable = game.displayExecutableURL?.resolvingSymlinksInPath() else { return }
                environmentRequest = PlanetEnvironmentRequest(
                  environment: launcher.defaultPlanetEnvironment.other, executable: executable)
              }
              .disabled(!canChoosePlanetEnvironment)
              Divider()
            }
            if SecondaryClientCopy.supports(game), isInstalled {
              if secondaryInstance.occupied && secondaryInstance.stateGame == game {
                Button(secondaryInstance.state == .preparing ? "取消准备第二客户端" : "退出第二客户端") { secondaryInstance.stop() }
                  .disabled(secondaryInstance.state == .stopping)
              } else if secondaryInstance.occupied, let owner = secondaryInstance.stateGame {
                Text("第二客户端由\(owner.clientTitle)使用")
              } else {
                Button("打开第二客户端…") { confirmSecond = true }
                  .disabled(secondaryInstance.occupied || officialInstaller.blocksLaunch(for: game) || officialInstaller.isOccupied
                    || officialInstaller.updates.contains(game) || officialInstaller.versionChecks.contains(game))
              }
              Divider()
            }
            Button("检查更新") { officialInstaller.checkForUpdates(game) }
              .disabled(!canManage)
            Button("更新游戏") { officialInstaller.install(game, operation: .update) }
              .disabled(!canManage || !officialInstaller.updates.contains(game))
            if game == .starRail, networkInstallation, officialInstaller.updates.contains(game) {
              Button("直接更新（跳过本机缓存）") {
                officialInstaller.install(game, operation: .update, direct: true)
              }.disabled(!canManage)
            }
            Button("校验并修复…") { showRepairConfirmation = true }
              .disabled(!canManage)
            Button("关联当前目录到更新服务…") { showAssociationConfirmation = true }
              .disabled(!canManage)
            Button("迁移游戏位置…") { showMigration = true }
              .disabled(!canManage && officialInstaller.migrationProgress[game] == nil)
            Divider()
            if officialInstaller.canEndTask(game) {
              Button("结束任务，保留文件") { officialInstaller.endTaskKeepingFiles(game) }
            }
            if OfficialGameInstaller.pendingOperation(for: game) == .install {
              Button("取消下载并清理文件…", role: .destructive) {
                discardDirectory = officialInstaller.incompleteDownloadDirectory(game)
                showDiscardConfirmation = discardDirectory != nil
              }
              .disabled(!officialInstaller.canDiscardDownload(game) || launcher.state.isBusy
                || (launcher.state == .running && launcher.activeGame == game))
            }
            Button("重新统计占用大小") { diskUsageRevision = UUID() }
              .disabled(installationDirectory == nil)
            Button("查看后台诊断") { officialInstaller.openDiagnostics() }
            Button("卸载游戏…", role: .destructive) {
              uninstallDirectory = game.executableURL?.deletingLastPathComponent()
              showUninstallConfirmation = uninstallDirectory != nil
            }.disabled(!canManage || !isInstalled)
            Button("重新定位游戏目录") { locateGame() }
              .disabled(locating || officialInstaller.isOccupied || launcher.occupied || secondBlocksMaintenance)
            if launcher.latestLogURL != nil {
              Button("查看启动日志") { launcher.openLatestLog() }
            }
          } label: {
            Image(systemName: "ellipsis").frame(width: 32, height: 32)
          }
          .menuStyle(.borderlessButton)
          .fixedSize(horizontal: true, vertical: false)
        }
        .controlSize(.large)
        HStack {
          Text(game.regionDescription + "官服")
          Spacer()
          Text(usingPlanetWine ? "Wine 11.8 + DXMT 0.80" : "CrossOver 11 + DXMT 0.80")
        }
        .font(.system(size: 12))
        .foregroundStyle(.white.opacity(0.85))
      }
      .padding(.horizontal, 32)
      .padding(.vertical, 26)
      .foregroundStyle(.white)
      .shadow(color: .black.opacity(0.7), radius: 8, y: 2)
    }
    .id(refreshID)
    .task(id: versionTaskID) {
      guard !previewing, !locating, !Task.isCancelled else { return }
      officialInstaller.refreshHome(game)
      while scenePhase == .active && !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(300)) } catch { return }
        officialInstaller.refreshHome(game)
      }
    }
    .task(id: game.configuredDirectory?.path ?? game.defaultDirectory.path) {
      let directory = game.configuredDirectory ?? game.defaultDirectory
      let (notice, network) = await Task.detached(priority: .utility) {
        (StoragePerformanceNotice.message(for: directory),
          (try? directory.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == false)
      }.value
      guard !Task.isCancelled else { return }
      storagePerformanceNotice = notice
      networkInstallation = network
    }
    .task(id: diskUsageTaskID) {
      if !previewing, game == .petitPlanet, let saved = launcher.rememberedPlanetWine, !launcher.occupied,
        !officialInstaller.busy.contains(game), let executable = game.displayExecutableURL {
        let identity = await Task.detached(priority: .utility) { PlanetWineSelection.fingerprint(executable) }.value
        guard !Task.isCancelled else { return }
        if let identity, identity != saved, !launcher.occupied, launcher.rememberedPlanetWine == saved {
          launcher.restorePlanetCrossOver()
        }
      }
    }
    .task(id: diskUsageTaskID) {
      diskUsage = nil
      guard !previewing else { return }
      guard let root = installationDirectory else { measuringDiskUsage = false; return }
      measuringDiskUsage = true
      let scan = Task.detached(priority: .utility) { try GameDiskUsage.measure(root) }
      let result = await withTaskCancellationHandler {
        try? await scan.value
      } onCancel: { scan.cancel() }
      guard !Task.isCancelled else { return }
      diskUsage = result
      measuringDiskUsage = false
    }
    .background {
      LauncherArtworkView(game: game)
        .overlay {
          LinearGradient(
            colors: [.black.opacity(0.25), .clear, .black.opacity(0.65)],
            startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }
    .preferredColorScheme(.dark)
    .sheet(isPresented: $showMigration) {
      GameMigrationView(game: game, installer: officialInstaller, launcher: launcher)
    }
    .alert("用 Wine 11.8 启动星布谷地国服？",
      isPresented: Binding(get: { wineTrial != nil }, set: { if !$0 { wineTrial = nil } }),
      presenting: wineTrial) { executable in
      Button("到达登录页后记住") { startWineTrial(executable, remember: true) }
      Button("仅本次启动") { startWineTrial(executable, remember: false) }
      Button("取消", role: .cancel) {}
    } message: { _ in
      Text("首次需下载约 417 MB 的 Wine 组件。使用独立环境和简化窗口，可能需要重新登录。游戏文件和原环境会保留。可在「…」恢复 CrossOver。")
    }
    .alert("用\(environmentRequest?.environment.title ?? "备用环境")启动星布谷地国服？",
      isPresented: Binding(get: { environmentRequest != nil }, set: { if !$0 { environmentRequest = nil } }),
      presenting: environmentRequest) { request in
      Button("仅本次启动") { startPlanet(request, makeDefault: false) }
      Button("设为默认并启动") { startPlanet(request, makeDefault: true) }
      Button("取消", role: .cancel) {}
    } message: { request in
      Text(request.environment == .backup
        ? "首次使用会创建备用 Wine 环境，之后会复用。两套环境共用游戏文件，分别保存配置和登录状态，可能需要重新登录。设为默认后，点「开始游戏」会使用备用环境，可在「…」切回原环境。"
        : "原环境和备用环境都会保留。设为默认后，点「开始游戏」会使用原环境，可在「…」切回备用环境。")
    }
    .alert("打开第二个\(game.clientTitle)客户端？", isPresented: $confirmSecond) {
      Button("取消", role: .cancel) {}
      Button("打开第二客户端") { secondaryInstance.launch(game) }
    } message: {
      Text("首次使用会在本机创建独立副本。\(diskUsage.map { "当前游戏占用约 " + StatusFormatting.bytes($0.bytes) + "。" } ?? "")从 NAS 或其他磁盘复制需预留一套游戏的空间。第二窗口单独登录，退出它不会关闭主窗口。")
    }
    .alert("取消下载并清理\(game.clientTitle)？", isPresented: $showDiscardConfirmation) {
      Button("保留下载", role: .cancel) {}
      Button("取消并清理", role: .destructive) {
        guard let target = discardDirectory else { return }
        Task {
          _ = await officialInstaller.discardIncompleteDownload(game, expectedDirectory: target)
          refreshID = UUID()
          diskUsageRevision = UUID()
        }
      }
    } message: {
      Text("将停止此客户端下载，并由官方服务永久删除未完成的下载文件，无法恢复。其他客户端和兼容环境保留。剩余文件会尽可能移到废纸篓。\n\(discardDirectory?.path ?? "")")
    }
    .alert("卸载\(game.clientTitle)？", isPresented: $showUninstallConfirmation) {
      Button("取消", role: .cancel) {}
      Button("卸载", role: .destructive) {
        guard canManage, let target = uninstallDirectory else { return }
        Task {
          _ = await officialInstaller.uninstall(game, expectedDirectory: target)
          refreshID = UUID()
        }
      }
    } message: {
      Text("将永久删除以下位置的游戏安装内容，无法从废纸篓恢复；游戏目录内的本地文件请先备份。保留兼容环境与其他游戏。\n\(uninstallDirectory?.path ?? "")")
    }
    .alert("校验并修复\(game.clientTitle)？", isPresented: $showRepairConfirmation) {
      Button("取消", role: .cancel) {}
      Button("开始校验") {
        guard canManage else { return }
        officialInstaller.install(game, operation: .repair)
      }
    } message: {
      Text("官方服务会检查当前目录并下载缺失或损坏的文件，可能需要额外磁盘空间。任务完成前不能启动游戏。")
    }
    .alert("关联已有游戏？", isPresented: $showAssociationConfirmation) {
      Button("取消", role: .cancel) {}
      Button("关联当前目录") {
        guard canManage else { return }
        officialInstaller.associateDirectory(game)
      }
    } message: {
      Text("将当前所选目录登记到后台官方服务，不重新下载游戏整包。官方服务可能写入配置或准备配套组件。")
    }
  }

  private var canManage: Bool {
    isInstalled && !game.installationDiskOffline && !officialInstaller.isOccupied
      && !launcher.occupied && !secondBlocksMaintenance
  }

  private var secondBlocksMaintenance: Bool { secondaryInstance.stateGame == game && secondaryInstance.occupied }

  private var installationDirectory: URL? {
    if let path = UserDefaults.standard.string(forKey: "games.\(game.rawValue).pendingInstall") {
      return URL(fileURLWithPath: path, isDirectory: true)
    }
    return game.configuredDirectory ?? (isInstalled ? game.defaultDirectory : nil)
  }

  private var diskUsageTaskID: String {
    "\(game.rawValue):\(installationDirectory?.path ?? ""):\(officialInstaller.busy.contains(game)):\(officialInstaller.paused.contains(game)):\(diskUsageRevision)"
  }

  private var diskUsageText: String {
    let title = OfficialGameInstaller.pendingOperation(for: game) == .install ? "已下载文件占用" : "游戏占用"
    guard let diskUsage else { return "\(title)：统计中…" }
    return "\(title)：\(diskUsage.approximate ? "约 " : "")\(StatusFormatting.bytes(diskUsage.bytes))"
  }

  private var isInstalled: Bool { previewing || game.displayExecutableURL != nil }

  private struct PlanetEnvironmentRequest {
    let environment: PetitPlanetEnvironment
    let executable: URL
  }

  private var canChoosePlanetEnvironment: Bool {
    game == .petitPlanet && isInstalled && !locating && !launcher.occupied
      && !officialInstaller.updates.contains(game) && !officialInstaller.versionChecks.contains(game)
      && !game.installationDiskOffline && !officialInstaller.blocksLaunch(for: game)
  }

  private var versionTaskID: String {
    "\(game.rawValue):\(game.configuredDirectory?.path ?? game.defaultDirectory.path):\(scenePhase == .active):\(launcher.occupied):\(secondBlocksMaintenance):\(locating):\(refreshID)"
  }

  private func startPlanet(_ request: PlanetEnvironmentRequest, makeDefault: Bool) {
    guard canChoosePlanetEnvironment else { return }
    locationError = nil
    launcher.launchPetitPlanet(in: request.environment, makeDefault: makeDefault, expectedExecutable: request.executable)
  }

  private var usingPlanetWine: Bool {
    guard game == .petitPlanet else { return false }
    if launcher.stateGame == game && launcher.occupied { return launcher.runningPlanetWine118 }
    return launcher.rememberedPlanetWine != nil
  }

  private func startWineTrial(_ executable: URL, remember: Bool) {
    guard canChoosePlanetEnvironment else { return }
    locationError = nil
    launcher.tryPlanetWine(expectedExecutable: executable, remember: remember)
  }

  @ViewBuilder private var launchIssue: some View {
    if let message = issueMessage {
      VStack(alignment: .leading, spacing: 8) {
        Label(message, systemImage: "exclamationmark.triangle.fill")
          .font(.callout)
          .foregroundStyle(.orange)
          .fixedSize(horizontal: false, vertical: true)
        if game == .genshin, locationError == nil, launcher.canRetryGenshinAt60 {
          HStack(spacing: 12) {
            Button("本次用 60 FPS 重试") { launcher.retryGenshinAt60() }
              .disabled(locating || game.installationDiskOffline || officialInstaller.blocksLaunch(for: game)
                || officialInstaller.updates.contains(game) || officialInstaller.versionChecks.contains(game))
            Button("查看启动日志") { launcher.openLatestLog() }
          }
        }
        if game == .petitPlanet, locationError == nil, case .failed = launcher.state,
          let exit = launcher.petitPlanetExit {
          HStack(spacing: 12) {
            if !exit.wine118 {
              Button("用 Wine 11.8 重试…") { wineTrial = exit.executable }
                .buttonStyle(.borderedProminent).tint(LauncherTheme.accent)
                .disabled(!canChoosePlanetEnvironment)
            }
            if !exit.basicWindow {
              Button("用简化窗口重试") { launcher.retryPetitPlanetInBasicWindow() }
                .disabled(!canChoosePlanetEnvironment)
            }
            if !exit.wine118 {
              Button("用\(exit.environment.other.title)重试") { launcher.retryPetitPlanetInSeparateEnvironment() }
                .disabled(!canChoosePlanetEnvironment)
            }
            Button("查看启动日志") { launcher.openLatestLog() }
          }
          if !exit.wine118 {
            Text("Wine 11.8 使用独立环境，可能需要重新登录。简化窗口沿用当前环境。")
              .font(.caption).fixedSize(horizontal: false, vertical: true)
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(game == .petitPlanet ? 12 : 0)
      .background {
        if game == .petitPlanet {
          RoundedRectangle(cornerRadius: 12).fill(.black.opacity(0.58))
        }
      }
    }
  }

  private var issueMessage: String? {
    if let locationError { return locationError }
    guard launcher.stateGame == game else { return nil }
    if let failure = launcher.petitPlanetExit,
      failure.executable != game.displayExecutableURL?.resolvingSymlinksInPath() { return nil }
    if case .failed(let message) = launcher.state { return message }
    if case .unavailable(let message) = launcher.state { return message }
    return nil
  }

  private var statusTitle: String {
    if game == .petitPlanet, launcher.runningPlanetWine118 {
      if launcher.state == .running { return "游戏运行中 · Wine 11.8" }
      if launcher.state == .preparing { return "正在准备 Wine 11.8" }
    }
    if game == .petitPlanet, launcher.stateGame == game, let running = launcher.currentPlanetEnvironment {
      if launcher.state == .running { return "游戏运行中 · \(running.title)" }
      if launcher.state == .preparing { return "正在准备启动 · \(running.title)" }
    }
    if launcher.activeGame == game && launcher.state == .running { return "游戏运行中" }
    if launcher.stateGame == game && launcher.state == .preparing { return "正在准备启动" }
    if game.installationDiskOffline { return "安装磁盘未连接" }
    if let pending = OfficialGameInstaller.pendingOperation(for: game) { return "\(pending.label)尚未完成 · 文件已保留" }
    if isInstalled && officialInstaller.updates.contains(game) { return "发现新版本" }
    if usingPlanetWine && isInstalled { return "已安装 · 已记住 Wine 11.8" }
    if game == .petitPlanet, isInstalled, launcher.defaultPlanetEnvironment == .backup {
      return "已安装 · 默认使用备用环境"
    }
    return isInstalled ? "已安装" : "尚未安装"
  }

  private var statusSubtitle: String {
    if previewing { return "~/Games/HoYoBridge/" + game.defaultDirectory.lastPathComponent }
    if game == .petitPlanet, launcher.runningPlanetWine118 {
      if launcher.state == .preparing { return launcher.winePreparationDetail ?? "正在检查组件，首次使用需下载约 417 MB" }
      if launcher.state == .running {
        if let detail = launcher.wineTrialDetail { return detail }
        return launcher.rememberedPlanetWine == nil ? "仅本次使用 · 简化窗口" : "已记住 Wine 11.8，可在「…」恢复 CrossOver"
      }
    }
    if game.installationDiskOffline {
      return "请重新连接磁盘后检查，安装记录已保留：\(game.configuredDirectory?.path ?? "")"
    }
    if launcher.stateGame == game && launcher.state == .preparing {
      return "正在应用独立兼容配置，请稍候"
    }
    if launcher.activeGame == game && launcher.state == .running {
      return "启动器正在跟踪运行状态"
    }
    if let root = installationDirectory { return root.path }
    return isInstalled
      ? game.displayExecutableURL?.deletingLastPathComponent().path ?? ""
      : "可选择本机、外置硬盘或已挂载的网络磁盘"
  }

  private var gameTint: Color {
    switch game {
    case .starRail, .starRailGlobal: Color(red: 0.22, green: 0.17, blue: 0.52)
    case .zenlessZoneZero, .zenlessZoneZeroGlobal: Color(red: 0.03, green: 0.35, blue: 0.32)
    case .honkaiImpact3, .honkaiImpact3Global: Color(red: 0.48, green: 0.18, blue: 0.38)
    case .petitPlanet, .petitPlanetGlobal: Color(red: 0.16, green: 0.39, blue: 0.37)
    case .genshin, .genshinGlobal: LauncherTheme.accent
    }
  }

  private func locateGame() {
    let panel = NSOpenPanel()
    panel.title = "定位\(game.clientTitle)"
    panel.message = "请选择\(game.clientTitle)的完整客户端目录；同名主程序不能作为区服证明。"
    panel.prompt = "使用此目录"
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = false
    panel.directoryURL = game.configuredDirectory ?? game.defaultDirectory.deletingLastPathComponent()
    guard let selected = InstallFolderPicker.runWithStorageNotice(panel) else { return }
    locating = true
    Task { @MainActor in
      defer { locating = false }
      do {
        let directory = try await officialInstaller.recognizeExistingForImport(selected, game: game)
        guard !officialInstaller.isOccupied, !launcher.state.isBusy, launcher.state != .running else {
          locationError = "游戏或维护任务正在运行，原目录未更改。请在任务结束后重试。"
          return
        }
        guard game.saveDirectory(directory) else {
          locationError = "目录在校验后发生变化或与其他客户端冲突，原目录未更改。"
          return
        }
        officialInstaller.invalidateVersion(game)
        locationError = nil
        refreshID = UUID()
      } catch {
        locationError = error.localizedDescription
      }
    }
  }
}

private struct GameManagementView: View {
  @Environment(\.dismiss) private var dismiss
  @ObservedObject var store: StatusStore
  @ObservedObject var launcher: GameLaunchService
  @ObservedObject var installer: GameInstallationService
  @ObservedObject var runtimePreparer: RuntimePreparationService
  @State private var section: GameManagementSection

  init(
    store: StatusStore, launcher: GameLaunchService, installer: GameInstallationService,
    runtimePreparer: RuntimePreparationService, initialSection: GameManagementSection
  ) {
    self.store = store
    self.launcher = launcher
    self.installer = installer
    self.runtimePreparer = runtimePreparer
    _section = State(initialValue: initialSection)
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text("游戏管理").font(.system(size: 22, weight: .semibold))
        Spacer()
        Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
      }
      .padding(24)
      Picker("管理分类", selection: $section) {
        ForEach(GameManagementSection.allCases) { item in
          Text(item.rawValue).tag(item)
        }
      }
      .pickerStyle(.segmented)
      .padding(.horizontal, 24).padding(.bottom, 20)
      Divider()
      DownloadPlanView(
        store: store, launcher: launcher, installer: installer,
        runtimePreparer: runtimePreparer, section: section
      )
    }
    .frame(width: 760, height: 500)
    .background(LauncherTheme.surface)
    .preferredColorScheme(.light)
    .tint(LauncherTheme.accent)
  }
}

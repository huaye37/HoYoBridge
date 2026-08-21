import SwiftUI

struct DownloadPlanView: View {
  @ObservedObject var store: StatusStore
  @ObservedObject var launcher: GameLaunchService
  @ObservedObject var installer: GameInstallationService
  @ObservedObject var runtimePreparer: RuntimePreparationService
  @State private var showRollbackConfirmation = false

  private let snapshot = ObservedManifestSnapshot.genshinOfficialCN
  private let plan = DownloadSpacePlan.genshinOfficialCNInitialInstall

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 22) {
        header
        runtimePreparationCard
        installationCard
        VerifiedChunkProbeCard()
        installLocationCard
        readinessCard
        breakdownCard
        contentCard
        safetyNote
      }
      .padding(28)
      .frame(maxWidth: 900, alignment: .leading)
    }
    .navigationTitle("安装与更新")
    .task {
      installer.refresh(selectedLocation: store.installLocation)
    }
    .onChange(of: store.installLocation) { _, selection in
      installer.refresh(selectedLocation: selection)
    }
    .onChange(of: runtimePreparer.state) { _, state in
      if state == .ready {
        launcher.refreshReadiness()
      }
    }
    .onChange(of: installer.state) { _, state in
      if case .installed = state {
        launcher.refreshReadiness()
      }
    }
    .alert("回滚游戏版本？", isPresented: $showRollbackConfirmation) {
      Button("取消", role: .cancel) {}
      Button("原子回滚", role: .destructive) {
        installer.rollbackToBackup()
      }
    } message: {
      Text("将当前游戏目录与 APFS 安全备份原子交换。当前版本会保留下来，因此仍可再次切换回来。")
    }
  }

  private var runtimePreparationCard: some View {
    HStack(alignment: .center, spacing: 16) {
      Image(systemName: runtimePreparationIcon)
        .font(.system(size: 30))
        .foregroundStyle(runtimePreparationColor)
        .frame(width: 44)
      VStack(alignment: .leading, spacing: 4) {
        Text(runtimePreparationTitle)
          .font(.headline)
        Text(runtimePreparationDetail)
          .font(.callout)
          .foregroundStyle(.secondary)
      }
      Spacer()
      switch runtimePreparer.state {
      case .checking, .preparing:
        ProgressView()
          .controlSize(.small)
      case .available, .failed:
        Button("自动准备运行环境") {
          runtimePreparer.prepare()
        }
        .buttonStyle(.borderedProminent)
      case .unavailable:
        Button("重新检测") {
          runtimePreparer.refresh()
        }
      case .ready:
        Label("已就绪", systemImage: "checkmark")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.green)
      }
    }
    .padding(18)
    .background(runtimePreparationColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
  }

  private var installationCard: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 4) {
          Text(installationTitle)
            .font(.title2.bold())
          Text(installationDetail)
            .foregroundStyle(.secondary)
          if case .installed = installer.state {
            Label(updateDetail, systemImage: updateIcon)
              .font(.callout)
              .foregroundStyle(updateColor)
          }
        }
        Spacer()
        Image(systemName: installationIcon)
          .font(.system(size: 30))
          .foregroundStyle(installationColor)
      }

      if case .installing(let progress) = installer.state {
        ProgressView(value: progress.fraction)
          .tint(.blue)
        HStack {
          Text(
            "\(StatusFormatting.bytes(progress.downloadedBytes)) / \(StatusFormatting.bytes(progress.totalBytes))"
          )
          Spacer()
          Text(progressDetail(progress))
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
      }

      if shouldShowBackupPanel {
        backupPanel
      }

      HStack {
        installationAction
        if installer.latestLogURL != nil {
          Button("查看安装日志") {
            installer.openLatestLog()
          }
          .buttonStyle(.link)
        }
        Spacer()
        Text(installer.targetURL.path(percentEncoded: false))
          .font(.caption)
          .foregroundStyle(.tertiary)
          .lineLimit(1)
          .truncationMode(.middle)
      }
    }
    .padding(18)
    .background(installationColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
    .overlay {
      RoundedRectangle(cornerRadius: 16)
        .stroke(installationColor.opacity(0.2), lineWidth: 1)
    }
  }

  private var runtimePreparationTitle: String {
    switch runtimePreparer.state {
    case .checking: "正在检查兼容运行环境"
    case .ready: "CrossOver 11 + DXMT 0.80 已就绪"
    case .available: "可以自动准备兼容运行环境"
    case .preparing: "正在解包运行时并创建独立 Prefix"
    case .unavailable: "运行环境资产尚未包含在此构建中"
    case .failed: "运行环境准备暂未完成"
    }
  }

  private var runtimePreparationDetail: String {
    switch runtimePreparer.state {
    case .checking: "正在检测应用资源和用户目录。"
    case .ready: "运行时、DXMT 与 Steam 兼容入口均可由启动器使用。"
    case .available: "使用应用内固定并校验的成功配置，不需要 Docker 或终端。"
    case .preparing: "首次准备会解压约 2 GB 内容，请保持应用运行。"
    case .unavailable(let message), .failed(let message): message
    }
  }

  private var runtimePreparationIcon: String {
    switch runtimePreparer.state {
    case .ready: "checkmark.seal.fill"
    case .failed, .unavailable: "exclamationmark.triangle.fill"
    default: "shippingbox.and.arrow.backward"
    }
  }

  private var runtimePreparationColor: Color {
    switch runtimePreparer.state {
    case .ready: .green
    case .failed, .unavailable: .orange
    default: .purple
    }
  }

  private var installLocationCard: some View {
    HStack(spacing: 14) {
      Image(systemName: "externaldrive")
        .font(.title2)
        .foregroundStyle(.blue)
        .frame(width: 30)

      VStack(alignment: .leading, spacing: 4) {
        Text(locationTitle)
          .font(.headline)
        Text(locationDetail)
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }

      Spacer()

      Button {
        if let url = InstallFolderPicker.choose(startingAt: store.installLocation?.url) {
          store.selectInstallLocation(url)
        }
      } label: {
        Label("选择位置…", systemImage: "folder.badge.plus")
      }
    }
    .padding(16)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
  }

  private var header: some View {
    HStack(alignment: .top) {
      VStack(alignment: .leading, spacing: 6) {
        Text("原神安装与更新中心")
          .font(.largeTitle.bold())
        Text("在应用内完成安装位置、空间预检、断点续传和下载进度，不需要终端命令。")
          .foregroundStyle(.secondary)
      }
      Spacer()
      Label("按需执行", systemImage: "arrow.down.circle")
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .foregroundStyle(.blue)
        .background(.blue.opacity(0.11), in: Capsule())
    }
  }

  private var readinessCard: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(alignment: .firstTextBaseline) {
        VStack(alignment: .leading, spacing: 4) {
          Text(readinessTitle)
            .font(.title2.bold())
            .foregroundStyle(readinessColor)
          Text(readinessDetail)
            .foregroundStyle(.secondary)
        }
        Spacer()
        Image(systemName: readinessIcon)
          .font(.system(size: 32))
          .foregroundStyle(readinessColor)
      }

      if let freeDiskBytes = selectedFreeDiskBytes, let required = plan.requiredPeakBytes {
        ProgressView(value: min(Double(freeDiskBytes) / Double(required), 1))
          .tint(readinessColor)
        HStack {
          Text("保守峰值预算 \(StatusFormatting.bytes(required))")
          Spacer()
          Text("当前可用 \(StatusFormatting.bytes(freeDiskBytes))")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
      } else {
        ProgressView()
          .controlSize(.small)
      }
    }
    .padding(18)
    .background(readinessColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
    .overlay {
      RoundedRectangle(cornerRadius: 16)
        .stroke(readinessColor.opacity(0.2), lineWidth: 1)
    }
  }

  private var breakdownCard: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("空间预算明细")
        .font(.title2.bold())

      VStack(spacing: 0) {
        PlanRow(
          title: "唯一压缩资源对象",
          detail: "首次下载缓存基线",
          bytes: plan.resourceCacheBytes,
          systemImage: "shippingbox"
        )
        Divider()
        PlanRow(
          title: "目标安装目录",
          detail: "清单声明的解包后文件总量",
          bytes: plan.installedGameBytes,
          systemImage: "folder"
        )
        Divider()
        PlanRow(
          title: "安全余量",
          detail: "为临时文件、元数据和系统波动预留",
          bytes: plan.safetyReserveBytes,
          systemImage: "shield"
        )
        Divider()
        HStack {
          Text("保守峰值预算")
            .font(.headline)
          Spacer()
          Text(plan.requiredPeakBytes.map(StatusFormatting.bytes) ?? "无法计算")
            .font(.title3.bold().monospacedDigit())
        }
        .padding(.vertical, 15)
      }
      .padding(.horizontal, 16)
      .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
  }

  private var contentCard: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("计划内容")
        .font(.title2.bold())

      HStack(spacing: 12) {
        ContentMetric(
          title: "目标文件",
          value: StatusFormatting.count(snapshot.fileCount),
          systemImage: "doc.on.doc"
        )
        ContentMetric(
          title: "唯一资源对象",
          value: StatusFormatting.count(snapshot.uniqueChunkObjectCount),
          systemImage: "cube.transparent"
        )
        ContentMetric(
          title: "分块引用",
          value: StatusFormatting.count(snapshot.chunkReferenceCount),
          systemImage: "link"
        )
      }

      Text("清单内的对象去重只是资源规划证据；真实网络流量会受缓存、续传、CDN 和未审核字段语义影响。")
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
  }

  private var safetyNote: some View {
    Label(
      "已安装游戏在更新或校验前会先创建 APFS 写时复制安全备份；异常时可一键原子回滚，不需要重新下载整包。",
      systemImage: "lock.shield"
    )
    .font(.callout)
    .padding(16)
    .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
  }

  @ViewBuilder
  private var installationAction: some View {
    switch installer.state {
    case .checking:
      ProgressView()
        .controlSize(.small)
    case .installed:
      HStack {
        switch installer.updateState {
        case .available(_, let target):
          Button("更新到 \(target)") {
            startInstallation()
          }
          .buttonStyle(.borderedProminent)
          .disabled(backupIsBusy || launcher.state == .running)
        case .current:
          Button("校验并修复") {
            startInstallation()
          }
          .disabled(backupIsBusy || launcher.state == .running)
        case .checking:
          ProgressView("正在检查版本…")
            .controlSize(.small)
        case .idle, .failed:
          Button("检查更新") {
            installer.checkForUpdates()
          }
        }
        Button("在 Finder 中显示") {
          installer.revealGameFolder()
        }
        .buttonStyle(.link)
      }
    case .notInstalled:
      Button("开始自动安装") {
        startInstallation()
      }
      .buttonStyle(.borderedProminent)
      .disabled(readinessRemainingBytes == nil)
    case .resumable, .failed:
      Button("继续安装") {
        startInstallation()
      }
      .buttonStyle(.borderedProminent)
    case .installing:
      Button("取消", role: .destructive) {
        installer.cancel()
      }
    case .cancelling:
      ProgressView("正在暂停…")
        .controlSize(.small)
    case .unavailable:
      Button("重新检测") {
        installer.refresh(selectedLocation: store.installLocation)
      }
    }
  }

  private var shouldShowBackupPanel: Bool {
    if case .installed = installer.state { return true }
    if case .none = installer.backupState { return false }
    return true
  }

  private var backupIsBusy: Bool {
    switch installer.backupState {
    case .creating, .restoring: true
    case .none, .available, .failed: false
    }
  }

  private var backupPanel: some View {
    HStack(spacing: 12) {
      Image(systemName: backupIcon)
        .foregroundStyle(backupColor)
        .frame(width: 22)
      VStack(alignment: .leading, spacing: 2) {
        Text(backupTitle)
          .font(.callout.weight(.semibold))
        Text(backupDetail)
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      Spacer()
      switch installer.backupState {
      case .none, .failed:
        Button("创建安全备份") {
          installer.createSafetyBackup()
        }
        .disabled(launcher.state == .running)
      case .available(let snapshot):
        Button(snapshot.version.map { "回滚到 \($0)" } ?? "回滚") {
          showRollbackConfirmation = true
        }
        .disabled(launcher.state == .running)
      case .creating, .restoring:
        ProgressView()
          .controlSize(.small)
      }
    }
    .padding(12)
    .background(backupColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
  }

  private var backupTitle: String {
    switch installer.backupState {
    case .none: "尚未创建回滚点"
    case .creating: "正在创建 APFS 安全备份"
    case .available(let snapshot): snapshot.version.map { "可回滚到 \($0)" } ?? "安全备份可用"
    case .restoring: "正在原子回滚游戏目录"
    case .failed: "安全备份暂不可用"
    }
  }

  private var backupDetail: String {
    switch installer.backupState {
    case .none: "更新前会自动创建；也可以现在手动准备。"
    case .creating: "使用 APFS 写时复制，通常不需要再复制一份完整游戏。"
    case .available(let snapshot):
      "创建于 \(snapshot.createdAt.formatted(date: .abbreviated, time: .shortened))；回滚后当前版本仍会保留。"
    case .restoring: "游戏必须保持关闭；目录交换完成后会重新检测版本。"
    case .failed(let message): message
    }
  }

  private var backupIcon: String {
    switch installer.backupState {
    case .available: "clock.arrow.circlepath"
    case .failed: "exclamationmark.triangle.fill"
    case .creating, .restoring: "externaldrive.badge.timemachine"
    case .none: "externaldrive"
    }
  }

  private var backupColor: Color {
    switch installer.backupState {
    case .available: .green
    case .failed: .orange
    case .creating, .restoring: .blue
    case .none: .secondary
    }
  }

  private var installationTitle: String {
    switch installer.state {
    case .checking: "正在检查安装状态"
    case .installed(let version): version.map { "原神 \($0) 已安装" } ?? "原神已经安装"
    case .notInstalled: "可以开始自动安装"
    case .resumable: "发现未完成的安装"
    case .installing: "正在下载并校验游戏"
    case .cancelling: "正在暂停安装"
    case .unavailable: "自动下载组件尚未就绪"
    case .failed: "安装暂未完成"
    }
  }

  private var updateDetail: String {
    switch installer.updateState {
    case .idle: "尚未检查远端版本"
    case .checking: "正在查询国服主分支版本，不下载游戏内容"
    case .current(let version): "当前 \(version) 已是最新；可按需校验并修复文件"
    case .available(let installed, let target): "发现更新：\(installed) → \(target)，已有正确文件会复用"
    case .failed(let message): message
    }
  }

  private var updateIcon: String {
    switch installer.updateState {
    case .current: "checkmark.circle.fill"
    case .available: "arrow.down.circle.fill"
    case .failed: "exclamationmark.triangle.fill"
    case .idle, .checking: "arrow.triangle.2.circlepath"
    }
  }

  private var updateColor: Color {
    switch installer.updateState {
    case .current: .green
    case .available: .blue
    case .failed: .orange
    case .idle, .checking: .secondary
    }
  }

  private var installationDetail: String {
    switch installer.state {
    case .checking: "正在识别游戏目录和可恢复任务。"
    case .installed: "文件已存在，启动器会继续负责语言、窗口和运行参数。"
    case .notInstalled: "点击后自动容量预检、下载、续传并逐文件校验。"
    case .resumable: "保留已经验证的内容，只补齐剩余文件。"
    case .installing:
      if case .creating = installer.backupState {
        "正在创建更新前安全备份，完成后才会开始下载。"
      } else {
        "可以离开本页，任务会继续运行。"
      }
    case .cancelling: "正在安全停止当前下载，已完成内容会保留。"
    case .unavailable(let message): message
    case .failed(let message): message
    }
  }

  private var installationIcon: String {
    switch installer.state {
    case .installed: "checkmark.circle.fill"
    case .installing: "arrow.down.circle.fill"
    case .failed, .unavailable: "exclamationmark.triangle.fill"
    default: "shippingbox"
    }
  }

  private var installationColor: Color {
    switch installer.state {
    case .installed: .green
    case .failed, .unavailable: .orange
    default: .blue
    }
  }

  private var readinessRemainingBytes: UInt64? {
    guard case .ready(let remainingBytes) = readiness else { return nil }
    return remainingBytes
  }

  private func startInstallation() {
    switch runtimePreparer.state {
    case .available, .failed:
      runtimePreparer.prepare()
    case .checking, .ready, .preparing, .unavailable:
      break
    }
    installer.startOrResume(selectedLocation: store.installLocation)
  }

  private func progressDetail(_ progress: GameInstallationProgress) -> String {
    let speed = "\(StatusFormatting.bytes(progress.bytesPerSecond))/s"
    guard let eta = progress.etaSeconds else { return speed }
    return "\(speed) · 约 \(eta / 60) 分钟"
  }

  private var readiness: DownloadSpaceReadiness {
    plan.readiness(freeDiskBytes: selectedFreeDiskBytes)
  }

  private var selectedFreeDiskBytes: UInt64? {
    store.installLocation?.freeDiskBytes ?? store.report?.freeDiskBytes
  }

  private var locationTitle: String {
    guard let location = store.installLocation else { return "安装位置待检测" }
    return location.isDefaultPreview ? "默认预览位置" : "已选位置"
  }

  private var locationDetail: String {
    if let error = store.installLocationError {
      return error
    }
    guard let location = store.installLocation else {
      return "尚未获取磁盘容量。"
    }
    return
      "\(location.directoryName) · \(location.volumeName) · 可用 \(StatusFormatting.bytes(location.freeDiskBytes))"
  }

  private var readinessTitle: String {
    switch readiness {
    case .ready: "当前空间满足保守预算"
    case .insufficient: "当前空间不足"
    case .unknown: "正在等待本机磁盘检测"
    }
  }

  private var readinessDetail: String {
    switch readiness {
    case .ready(let remainingBytes):
      "按当前可用空间计算，完成保守峰值规划后约剩 \(StatusFormatting.bytes(remainingBytes))。"
    case .insufficient(let missingBytes):
      "按当前可用空间计算，至少还缺 \(StatusFormatting.bytes(missingBytes))。"
    case .unknown:
      "本页不会为了完成检测而创建文件。"
    }
  }

  private var readinessIcon: String {
    switch readiness {
    case .ready: "checkmark.circle.fill"
    case .insufficient: "exclamationmark.triangle.fill"
    case .unknown: "clock"
    }
  }

  private var readinessColor: Color {
    switch readiness {
    case .ready: .green
    case .insufficient: .orange
    case .unknown: .secondary
    }
  }
}

private struct PlanRow: View {
  let title: String
  let detail: String
  let bytes: UInt64
  let systemImage: String

  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: systemImage)
        .foregroundStyle(.secondary)
        .frame(width: 22)
      VStack(alignment: .leading, spacing: 3) {
        Text(title)
          .font(.headline)
        Text(detail)
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      Spacer()
      Text(StatusFormatting.bytes(bytes))
        .font(.headline.monospacedDigit())
    }
    .padding(.vertical, 13)
  }
}

private struct ContentMetric: View {
  let title: String
  let value: String
  let systemImage: String

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Label(title, systemImage: systemImage)
        .font(.caption)
        .foregroundStyle(.secondary)
      Text(value)
        .font(.title2.bold().monospacedDigit())
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(16)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
  }
}

import SwiftUI

struct DownloadPlanView: View {
  @ObservedObject var store: StatusStore
  @ObservedObject var installer: GameInstallationService

  private let snapshot = ObservedManifestSnapshot.genshinOfficialCN
  private let plan = DownloadSpacePlan.genshinOfficialCNInitialInstall

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 22) {
        header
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
  }

  private var installationCard: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 4) {
          Text(installationTitle)
            .font(.title2.bold())
          Text(installationDetail)
            .foregroundStyle(.secondary)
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
      "下载只会在点击开始后执行；再次点击会复用已校验文件并继续未完成部分。游戏与运行时仍是两个独立准备阶段。",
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
      Button("在 Finder 中显示") {
        installer.revealGameFolder()
      }
    case .notInstalled:
      Button("开始自动安装") {
        installer.startOrResume(selectedLocation: store.installLocation)
      }
      .buttonStyle(.borderedProminent)
      .disabled(readinessRemainingBytes == nil)
    case .resumable, .failed:
      Button("继续安装") {
        installer.startOrResume(selectedLocation: store.installLocation)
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

  private var installationDetail: String {
    switch installer.state {
    case .checking: "正在识别游戏目录和可恢复任务。"
    case .installed: "文件已存在，启动器会继续负责语言、窗口和运行参数。"
    case .notInstalled: "点击后自动容量预检、下载、续传并逐文件校验。"
    case .resumable: "保留已经验证的内容，只补齐剩余文件。"
    case .installing: "可以离开本页，任务会继续运行。"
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

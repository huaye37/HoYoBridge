import SwiftUI

struct DownloadPlanView: View {
  @ObservedObject var store: StatusStore

  private let snapshot = ObservedManifestSnapshot.genshinOfficialCN
  private let plan = DownloadSpacePlan.genshinOfficialCNInitialInstall

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 22) {
        header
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
    .navigationTitle("下载计划")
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
        Text("首次安装空间预检")
          .font(.largeTitle.bold())
        Text("使用已验证的国服清单聚合值计算；查看本页不会触发新的网络请求。")
          .foregroundStyle(.secondary)
      }
      Spacer()
      Label("仅预览", systemImage: "eye")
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
      "真正开始下载前，还会对下载目录和内容寻址缓存所在卷分别执行底层容量预检。本页不替代那个失败关闭门。",
      systemImage: "lock.shield"
    )
    .font(.callout)
    .padding(16)
    .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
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

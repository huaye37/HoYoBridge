import SwiftUI

struct RuntimeExperimentCard: View {
  private let runtime = RuntimeExperimentSnapshot.genshinOfficialCN

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .top, spacing: 12) {
        Image(systemName: "exclamationmark.triangle.fill")
          .font(.title2)
          .foregroundStyle(.orange)

        VStack(alignment: .leading, spacing: 4) {
          Text("兼容运行时已安装，首次启动被阻断")
            .font(.headline)
          Text(
            "Wine \(runtime.wineVersion) + DXMT \(runtime.dxmtVersion) 已创建 win64 prefix；三次真实启动（含离线时序实验）均在窗口出现前退出。"
          )
          .foregroundStyle(.secondary)
        }

        Spacer()

        Text("需要实验决策")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.orange)
          .padding(.horizontal, 9)
          .padding(.vertical, 5)
          .background(.orange.opacity(0.12), in: Capsule())
      }

      HStack(spacing: 16) {
        RuntimeCheck(title: "Windows \(runtime.windowsVersion)", passed: true)
        RuntimeCheck(title: "M5 Pro / Metal", passed: true)
        RuntimeCheck(title: runtime.blockerCode, passed: false)
      }

      Text("游戏文件未修改 · hosts / 代理 / Gatekeeper 未修改")
        .font(.caption)
        .foregroundStyle(.secondary)
    }
    .padding(16)
    .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
    .overlay {
      RoundedRectangle(cornerRadius: 16)
        .stroke(.orange.opacity(0.2), lineWidth: 1)
    }
  }
}

private struct RuntimeCheck: View {
  let title: String
  let passed: Bool

  var body: some View {
    Label(
      title,
      systemImage: passed ? "checkmark.circle.fill" : "xmark.circle.fill"
    )
    .font(.caption.weight(.medium))
    .foregroundStyle(passed ? .green : .orange)
  }
}

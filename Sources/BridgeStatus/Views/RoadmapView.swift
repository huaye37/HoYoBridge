import SwiftUI

struct RoadmapView: View {
  private let phases = [
    RoadmapPhase(
      number: "01",
      title: "已完成：安全基础与清单验证",
      detail: "本机探测、签名目录、安全下载/缓存/回滚基础，以及国服主资源清单的受控结构验证。",
      color: .green
    ),
    RoadmapPhase(
      number: "02",
      title: "下一步：变成真正的启动器闭环",
      detail: "将当前的资源证据变成可审核的版本配置，接通受信下载、空间预检和安全安装流程。",
      color: .blue
    ),
    RoadmapPhase(
      number: "03",
      title: "之后：运行时、登录与真机验收",
      detail: "引入合规的 Wine/DXMT/GPTK 组合，完成真实启动、登录、持续运行与帧时间/1% Low/画面正确性验收。",
      color: .secondary
    ),
  ]

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 22) {
        VStack(alignment: .leading, spacing: 6) {
          Text("距离“能玩”还有多远")
            .font(.largeTitle.bold())
          Text("当前的价值是把风险最高的底层路径先做实，不是提前宣称兼容。")
            .foregroundStyle(.secondary)
        }

        ForEach(phases) { phase in
          RoadmapPhaseCard(phase: phase)
        }

        Label(
          "下一个对你有感知的成果，应该是“可见的下载计划和空间预检”，而不是再增加一层隐藏协议代码。",
          systemImage: "scope"
        )
        .font(.callout.weight(.medium))
        .padding(16)
        .background(.blue.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
      }
      .padding(28)
      .frame(maxWidth: 880, alignment: .leading)
    }
    .navigationTitle("路线图")
  }
}

private struct RoadmapPhase: Identifiable {
  let number: String
  let title: String
  let detail: String
  let color: Color

  var id: String { number }
}

private struct RoadmapPhaseCard: View {
  let phase: RoadmapPhase

  var body: some View {
    HStack(alignment: .top, spacing: 18) {
      Text(phase.number)
        .font(.title2.monospacedDigit().bold())
        .foregroundStyle(phase.color)
        .frame(width: 42, alignment: .leading)

      VStack(alignment: .leading, spacing: 7) {
        Text(phase.title)
          .font(.title3.bold())
        Text(phase.detail)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(18)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
  }
}

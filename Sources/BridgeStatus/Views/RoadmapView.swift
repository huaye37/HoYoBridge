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
      title: "当前：可见计划与启动器闭环",
      detail: "空间预算和单分块真实下载已验证；下一步是将证据变成可审核版本配置，再接通可取消/续传的受信批量下载。",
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
          "下载链路已用 1 个真实 chunk 打通。下一个可见成果应该是经用户确认的可取消批量任务，不是无限扩展隐藏协议。",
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

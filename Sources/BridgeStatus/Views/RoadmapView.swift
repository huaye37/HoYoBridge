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
      title: "已完成：国服完整客户端下载",
      detail: "国服 7.0.0 的 2,673 个清单文件已下载并逐文件校验，版本、入口程序和数据目录均已复核。",
      color: .green
    ),
    RoadmapPhase(
      number: "03",
      title: "当前：保护驱动兼容阻塞",
      detail:
        "Wine 11.0 + DXMT 0.80 和 win64 prefix 已实装，YuanShen.exe 已真实启动三次；10 秒离线窗口实验仍因 WDFLDR.SYS 依赖退出。",
      color: .orange
    ),
    RoadmapPhase(
      number: "04",
      title: "之后：登录、持续运行与性能验收",
      detail: "完成登录、持续运行与帧时间、平均帧率、1% Low、内存和画面正确性验收。",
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
          "完整游戏文件和实验运行时已经准备好。断网启动时序实验未改变结果；下一步必须更换或修复 Wine 保护驱动兼容层，不能继续重复网络实验。",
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

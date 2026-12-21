import SwiftUI

struct GamePreDownloadView: View {
  let game: MiHoYoGame
  let offer: GamePreDownload
  @ObservedObject var installer: OfficialGameInstaller

  var body: some View {
    HStack(spacing: 16) {
      if let progress = offer.progress, offer.phase == .downloading || offer.phase == .pausing {
        OfficialTaskProgressView(progress: progress)
      } else {
        Image(systemName: offer.phase == .ready ? "checkmark.circle.fill" : "arrow.down.to.line.circle")
          .font(.system(size: 22, weight: .medium))
          .foregroundStyle(offer.phase == .ready ? Color.mint : Color.white)
        VStack(alignment: .leading, spacing: 4) {
          Text(title).font(.system(size: 15, weight: .semibold))
          Text(subtitle).font(.system(size: 12)).foregroundStyle(.white.opacity(0.86))
            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
      }
      Spacer(minLength: 0)
      switch offer.phase {
      case .ready: EmptyView()
      case .preparing, .pausing:
        ProgressView().controlSize(.small).accessibilityLabel(offer.phase == .pausing ? "正在暂停预下载" : "正在准备预下载")
      case .downloading:
        Button("暂停预下载") { installer.pausePreDownload(game) }
      default:
        Button {
          installer.startPreDownload(game)
        } label: {
          Label(offer.phase == .interrupted ? "重新连接" : offer.phase == .paused ? "继续预下载" : "预下载",
            systemImage: "arrow.down.to.line").frame(minWidth: 86, minHeight: 26)
        }
        .disabled(installer.isOccupied || installer.updates.contains(game))
      }
    }
    .buttonStyle(.bordered).buttonBorderShape(.capsule)
    .foregroundStyle(.white)
    .padding(.horizontal, 16).padding(.vertical, 10)
    .background(Color.black.opacity(0.46), in: RoundedRectangle(cornerRadius: 12))
    .overlay { RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.16), lineWidth: 1) }
  }

  private var title: String {
    switch offer.phase {
    case .ready: "\(offer.target) 资源已预下载"
    case .paused: "\(offer.target) 预下载已暂停"
    case .preparing: "正在准备 \(offer.target) 预下载"
    case .interrupted: "\(offer.target) 预下载尚未完成"
    default: "\(offer.target) 版本预下载已开放"
    }
  }

  private var subtitle: String {
    if let notice = offer.notice { return notice }
    if offer.phase == .ready { return "正式上线后再更新，当前版本仍可游玩。" }
    if offer.phase == .paused, let detail = offer.progress?.detail { return detail }
    if installer.isOccupied && installer.preDownloadOwner != game { return "请先完成其他下载任务，当前游戏仍可启动。" }
    return "可边玩边下载，正式上线后再更新。"
  }
}

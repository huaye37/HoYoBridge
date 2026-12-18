import SwiftUI

struct GameClientSwitcher: View {
  @Binding var selection: MiHoYoGame
  @State private var hovering = false

  var body: some View {
    Menu {
      Picker("客户端版本", selection: $selection) {
        ForEach(GameClientRegion.allCases) { region in
          let client = selection.client(in: region)
          let pending = OfficialGameInstaller.pendingOperation(for: client)
          let installer = OfficialGameInstaller.service(for: client)
          Text(client.regionDescription + (pending.map { " · " + $0.label + (installer.paused.contains(client) ? "已暂停" : "未完成") }
            ?? (installer.updates.contains(client) ? " · 有更新" : client.executableURL != nil ? " · 已安装" : "")))
            .tag(client)
        }
      }
    } label: {
      Text(selection.regionDescription + "  ⌄")
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .font(.system(size: 13, weight: .medium))
    .foregroundStyle(.white.opacity(0.9))
    .fixedSize()
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(.black.opacity(hovering ? 0.32 : 0.20), in: Capsule())
    .overlay(Capsule().strokeBorder(.white.opacity(hovering ? 0.28 : 0.14), lineWidth: 0.5))
    .onHover { hovering = $0 }
    .accessibilityLabel("客户端版本：\(selection.regionDescription)")
    .help("切换国服或国际服，分别管理安装和下载")
  }
}

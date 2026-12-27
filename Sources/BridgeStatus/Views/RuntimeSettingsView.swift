import SwiftUI

struct RuntimeSettingsView: View {
  @State private var region = GameClientRegion.china
  @Environment(\.scenePhase) private var phase
  @State private var translation: LauncherPrerequisites.Translation?
  @State private var refresh = 0
  @State private var openFailed = false
  @State private var copied = false

  var body: some View {
    Form {
      Section("Wine 版本") {
        Picker("区服", selection: $region) {
          ForEach(GameClientRegion.allCases) { server in Text(server.title).tag(server) }
        }.pickerStyle(.segmented).labelsHidden()
        ForEach(MiHoYoGame.navigationGames.map { $0.client(in: region) }) { game in
          WinePickerRow(game: game).id(game)
        }
        Text("推荐模式会在启动失败时自动尝试其他版本，优先沿用本机玩过的版本。也可单独固定版本，下次启动生效。")
          .font(.caption).foregroundStyle(.secondary)
        Text("各游戏、区服和版本独立保存。首次切换会下载组件，可能需要重新登录。")
          .font(.caption).foregroundStyle(.secondary)
      }
      Section("Rosetta 2") {
        LabeledContent("Intel 组件运行检查", value: translation?.title ?? "正在检查…")
        if translation == .unavailable {
          Text("请按 Apple 指引安装 Rosetta。也可以将安装命令粘贴到终端，按系统提示操作。")
            .font(.caption).foregroundStyle(.secondary)
          HStack {
            Link("Apple 安装指引", destination: LauncherPrerequisites.rosettaGuide)
            Button(copied ? "已复制" : "复制安装命令") {
              NSPasteboard.general.clearContents()
              copied = NSPasteboard.general.setString("/usr/sbin/softwareupdate --install-rosetta", forType: .string)
            }
          }
        } else if translation == .probeFailed {
          Text("无法执行系统检查，请确认系统工具可用后重试。").font(.caption).foregroundStyle(.secondary)
        }
        HStack {
          Button("重新检测") { refresh += 1 }.disabled(translation == nil)
          Button("打开系统软件更新…") {
            openFailed = !NSWorkspace.shared.open(LauncherPrerequisites.softwareUpdate)
          }
        }
        Text(openFailed ? "请前往「系统设置 → 通用 → 软件更新」。" : "可用更新由 macOS 提供。星桥只检查能否运行 Intel 组件。")
          .font(.caption).foregroundStyle(.secondary)
      }
      Section("运行组件") {
        LabeledContent("x86_64 · CrossOver 11 / Wine 11.8", value: "DXMT 0.80")
        LabeledContent("ARM64 · Wine 11.22 / 12.0-rc3", value: "DXMT 0.81")
        LabeledContent("Steam 兼容组件", value: "YAAGL ca78abc · 必需")
        Text("Steam 兼容入口自动保留，无需安装或登录 Steam 客户端。")
          .font(.caption).foregroundStyle(.secondary)
      }
    }
    .formStyle(.grouped)
    .scrollContentBackground(.hidden)
    .onChange(of: phase) { _, phase in if phase == .active { refresh += 1 } }
    .task(id: refresh) {
      translation = nil
      let result = await Task.detached(priority: .utility) { LauncherPrerequisites.probeTranslation() }.value
      if !Task.isCancelled { translation = result }
    }
  }
}

private struct WinePickerRow: View {
  let game: MiHoYoGame
  @AppStorage private var raw: String
  @AppStorage private var data: Data
  @State private var context: WineHistory.Context?

  init(game: MiHoYoGame) {
    self.game = game
    _raw = AppStorage(wrappedValue: "", WineRuntime.key(game))
    _data = AppStorage(wrappedValue: Data(), WineHistory.key(game))
  }

  var body: some View {
    let choices = WineRuntime.available(for: game)
    let record = WineHistory.decode(data, identity: context?.identity ?? "")
    let recommended = record.order(game, baseline: context?.baseline ?? WineHistory.baseline(game),
      legacy: context?.legacy).first
    let fixed = choices.first { $0.rawValue == raw }
    LabeledContent(game == .honkaiImpact3Global ? "崩坏 3（欧美）" : game.sidebarTitle) {
      Menu {
        Button { raw = "" } label: {
          Label("推荐（自动重试）", systemImage: fixed == nil ? "checkmark" : "arrow.triangle.2.circlepath")
        }
        Divider()
        ForEach(WineRuntime.allCases, id: \.rawValue) { runtime in
          let supported = choices.contains(runtime)
          let status = supported ? record.results[runtime.rawValue]?.rawValue ??
            (runtime == recommended ? "推荐" : "本机未验证") :
            (game.baseGame == .starRail ? "不支持星穹铁道" : "需要 macOS 26.4 或更高版本")
          Button { raw = runtime.rawValue } label: {
            Label(runtime.name + (runtime.isARM ? " Alpha" : "") + " · " + status,
              systemImage: !supported ? "nosign" : runtime == fixed ? "checkmark" :
                record.results[runtime.rawValue] == .failed ? "exclamationmark.circle" :
                runtime == recommended ? "star" : "shippingbox")
          }.disabled(!supported)
        }
        if !record.results.isEmpty {
          Divider()
          Button("清除这款游戏的尝试记录") { data = Data() }
        }
      } label: {
        let choice = fixed ?? recommended
        let result = choice.flatMap { record.results[$0.rawValue] }
        let value = choice.map { (fixed == nil ? "推荐 · " : "") + $0.name } ?? "所有版本启动失败"
        Text(value + (result.map { " · " + $0.rawValue } ?? ""))
      }
      .menuStyle(.borderlessButton).fixedSize()
    }
    .task(id: game) { context = await WineHistory.Context.current(game) }
  }
}

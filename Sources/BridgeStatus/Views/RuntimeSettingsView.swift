import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct RuntimeSettingsView: View {
  @ObservedObject var gptkRuntime: GPTKRuntimeService
  let isBusy: Bool
  @AppStorage(LauncherPreferenceKeys.graphicsBackend)
  private var graphicsBackendRaw = GameGraphicsBackend.dxmt.rawValue

  var body: some View {
    Form {
      Section("兼容组合") {
        Picker("启动组合", selection: $graphicsBackendRaw) {
          Text("CrossOver 11 + DXMT 0.80（默认）")
            .tag(GameGraphicsBackend.dxmt.rawValue)
          Text("CrossOver 11 + GPTK / D3DMetal")
            .tag(GameGraphicsBackend.gptk4.rawValue)
        }
        .disabled(isBusy || gptkRuntime.state == .importing)
        Text("默认组合有国服 7.0.0 的本机启动记录，不代表所有系统和后续游戏版本均已验证。GPTK 曾可启动，但本机实测不比 DXMT 稳定。")
          .font(.caption).foregroundStyle(.secondary)
      }
      Section("组件版本") {
        LabeledContent("Wine", value: "CrossOver 11.0-1（随应用提供）")
        LabeledContent("DXMT", value: "0.80（随应用提供）")
        LabeledContent("Steam 兼容组件", value: "YAAGL ca78abc · 必需")
        Text("Steam 兼容入口自动保留，无需安装或登录 Steam 客户端。Wine / DXMT 随经过校验的应用包更新；暂不支持任意替换 Wine，以免破坏现有启动链。")
          .font(.caption).foregroundStyle(.secondary)
      }
      Section("Apple GPTK / D3DMetal") {
        switch gptkRuntime.state {
        case .checking:
          ProgressView("正在检查…")
        case .missing:
          Text("尚未导入。默认 DXMT 组合不需要 GPTK。")
        case .importing:
          ProgressView("正在校验并导入…")
        case .ready(let version):
          LabeledContent("已导入版本", value: version)
        case .failed(let message):
          Label(message, systemImage: "exclamationmark.triangle")
            .foregroundStyle(.orange).textSelection(.enabled)
        }
        Button("导入或更换 GPTK…", action: chooseGPTKPackage)
          .disabled(isBusy || gptkRuntime.state == .importing)
        Link(
          "从 Apple 获取 GPTK",
          destination: URL(string: "https://developer.apple.com/games/game-porting-toolkit/")!)
        Text("导入成功仅代表组件就绪，不代表新版本能启动游戏。新版本需要另行实测；默认 DXMT 组合保留不变。")
          .font(.caption).foregroundStyle(.secondary)
      }
    }
    .formStyle(.grouped)
  }

  private func chooseGPTKPackage() {
    let panel = NSOpenPanel()
    panel.title = "选择 Apple 官方 GPTK DMG"
    panel.prompt = "导入"
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.allowedContentTypes = [.diskImage]
    guard panel.runModal() == .OK, let url = panel.url else { return }
    gptkRuntime.importPackage(from: url)
  }
}

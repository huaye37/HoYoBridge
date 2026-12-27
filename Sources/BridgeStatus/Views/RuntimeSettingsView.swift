import SwiftUI

struct RuntimeSettingsView: View {
  @Environment(\.scenePhase) private var phase
  @State private var translation: LauncherPrerequisites.Translation?
  @State private var refresh = 0
  @State private var openFailed = false
  @State private var copied = false

  var body: some View {
    Form {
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
      Section("运行环境") {
        LabeledContent("默认 Wine", value: "CrossOver 11.0-1")
        LabeledContent("星布谷地国服兼容重试", value: "自动 · Wine 11.8")
        LabeledContent("DXMT", value: "0.80（按需下载并校验）")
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

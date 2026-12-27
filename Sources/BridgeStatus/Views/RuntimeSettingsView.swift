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
        LabeledContent("星布谷地国服主窗口", value: "可选 Wine 11.8（简化窗口）")
        LabeledContent("DXMT", value: "0.80（按需下载并校验）")
        LabeledContent("Steam 兼容组件", value: "YAAGL ca78abc · 必需")
        Text("Steam 兼容入口自动保留，无需安装或登录 Steam 客户端。")
          .font(.caption).foregroundStyle(.secondary)
        Text("每款游戏的国服和国际服都有自己的 Wine 环境。下次启动会沿用该区服的配置和登录状态。")
          .font(.caption).foregroundStyle(.secondary)
      }
      Section("已确认可游玩") {
        LabeledContent("原神 · 国服", value: "7.2.0")
        LabeledContent("崩坏：星穹铁道 · 国服", value: "4.7.0")
        Text("本机玩家于 2026年11月15日确认以上版本可正常游玩，使用 CrossOver 11.0-1 + DXMT 0.80。后续游戏版本和国际服分别验证，安装成功不会自动加入此列表。")
          .font(.caption).foregroundStyle(.secondary)
      }
      Section("其他客户端") {
        Text("星布谷地国服 1.0.0 有 M1 玩家在全新 Wine 环境下登录并游玩的反馈。若登录验证白屏，退出游戏后可在「…」中切换启动环境。")
          .font(.caption).foregroundStyle(.secondary)
        Text("绝区零、崩坏 3、星布谷地及各游戏国际服尚未完成长期游玩验证。")
          .font(.caption).foregroundStyle(.secondary)
      }
      Section("启动辅助") {
        Text("星铁国服的专用启动辅助程序仅在首次安装或辅助程序升级时请求管理员授权，之后启动自动使用。它只处理短暂的启动兼容操作，不保存密码。")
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

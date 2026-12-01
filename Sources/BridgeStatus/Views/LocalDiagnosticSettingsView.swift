import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LocalDiagnosticSettingsView: View {
  @State private var exporting = false
  @State private var notice = ""

  var body: some View {
    Form {
      Section("导出本地排障信息") {
        Text("JSON 只记录星桥和 macOS 版本、各客户端目录的可写状态、固定组件检查结果，以及最近最多 30 条已识别的后台事件名称。不会包含文件路径、账号、令牌、进程号或日志原文。")
          .font(.callout)
        Button("导出诊断信息…", systemImage: "square.and.arrow.down") {
          chooseDestination()
        }.disabled(exporting)
        if exporting {
          ProgressView("正在检查本机组件…").controlSize(.small)
        } else if !notice.isEmpty {
          Text(notice).font(.callout).textSelection(.enabled)
        }
        Text("本次检查不启动游戏、不修改游戏或运行环境，也不会上传。请选择本机文件夹；保存后可先用「文本编辑」查看，再自行决定是否分享。")
          .font(.caption).foregroundStyle(.secondary)
      }
      Section("首次打开未公证版本") {
        Text("当前发行包使用 ad-hoc 签名，尚未完成 Apple 公证。首次打开前，请确认来自星桥 GitHub Releases，并按 README 核对对应 ZIP 的 SHA-256。")
        Text("将星桥拖入「应用程序」并尝试打开一次。如果系统提示无法验证开发者，且你已确认来源和校验结果，请到「系统设置 → 隐私与安全性」找到星桥，按系统提示选择「仍要打开」。")
        Text("如果校验不符或 macOS 提示含恶意软件，不要继续打开；重新取得正确发行包。无需关闭系统安全功能或删除隔离属性。")
          .font(.caption).foregroundStyle(.secondary)
      }
    }
    .formStyle(.grouped)
    .scrollContentBackground(.hidden)
  }

  private func chooseDestination() {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.json]
    panel.nameFieldStringValue = "HoYoBridge-diagnostics.json"
    panel.prompt = "导出"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    exporting = true
    notice = ""
    Task {
      do {
        _ = try await Task.detached(priority: .utility) { try LocalDiagnosticReport.export(to: url) }.value
        notice = "已保存诊断 JSON，未上传。"
      } catch let error as LocalDiagnosticReport.SaveError {
        notice = error.localizedDescription
      } catch {
        notice = "无法生成诊断信息，请稍后重试。"
      }
      exporting = false
    }
  }
}

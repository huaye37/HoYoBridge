import AppKit
import Foundation

@MainActor
enum InstallFolderPicker {
  static func choose(startingAt currentURL: URL?) -> URL? {
    let panel = NSOpenPanel()
    panel.title = "选择安装文件存放位置"
    panel.message = "只读检查所在磁盘的可用空间；不会在该目录中创建文件。"
    panel.prompt = "选择此位置"
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = false
    panel.allowsMultipleSelection = false
    panel.resolvesAliases = false
    panel.directoryURL = currentURL

    return panel.runModal() == .OK ? panel.url : nil
  }
}

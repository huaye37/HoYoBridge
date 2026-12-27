import Foundation

enum LauncherPrerequisites {
  enum Translation: Sendable {
    case available, unavailable, probeFailed
    var title: String {
      switch self {
      case .available: "可用"
      case .unavailable: "暂不可用"
      case .probeFailed: "未能完成检查"
      }
    }
  }

  static let rosettaGuide = URL(string: "https://support.apple.com/zh-cn/102527")!
  static let softwareUpdate = URL(string: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension")!

  static func issue() -> String? {
    #if arch(arm64)
    let silicon = true
    #else
    let silicon = false
    #endif
    return issue(appleSilicon: silicon, systemMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
      translation: probeTranslation)
  }

  static func issue(appleSilicon: Bool, systemMajor: Int, translation: () -> Translation) -> String? {
    guard appleSilicon else { return "此版本面向 Apple Silicon Mac，请使用受支持的设备和 arm64 版星桥。" }
    guard systemMajor >= 26 else { return "需要 macOS 26 或更新系统，请先升级 macOS。" }
    switch translation() {
    case .available: return nil
    case .unavailable: return "本机暂不能运行 x86_64 组件。请按 Apple 指引检查或安装 Rosetta，再重新打开星桥。"
    case .probeFailed: return "无法执行 Rosetta 检查，请确认系统工具可用且允许执行，然后重试。"
    }
  }

  static func probeTranslation() -> Translation {
    let probe = Process()
    probe.executableURL = URL(fileURLWithPath: "/usr/bin/arch")
    probe.arguments = ["-x86_64", "/usr/bin/true"]
    probe.standardOutput = FileHandle.nullDevice
    probe.standardError = FileHandle.nullDevice
    do {
      try probe.run()
      probe.waitUntilExit()
      return probe.terminationStatus == 0 ? .available : .unavailable
    } catch { return .probeFailed }
  }
}

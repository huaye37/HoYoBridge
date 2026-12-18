import CoreFoundation
import Foundation

/// Progress for one HYP phase. Verification restarts the counter, and even a
/// success event can carry a stale percent below 100 until local checks finish.
struct OfficialTaskProgress: Equatable, Sendable {
  let title: String
  let fraction: Double?
  let detail: String?

  var percentText: String? {
    guard let fraction else { return nil }
    return fraction == 1 ? "100%" : String(format: "%.1f%%", min(99.9, fraction * 100))
  }

  init(title: String, fraction: Double? = nil, detail: String? = nil) {
    self.title = title
    self.fraction = fraction.flatMap { (0...1).contains($0) ? $0 : nil }
    self.detail = detail
  }

  init(event: [String: Any], operation: OfficialGameInstaller.Operation) {
    let percent = Self.fraction(fromPercent: event["percent"])
    switch event["status"] as? String {
    case "progressing", "cancelled":
      let paused = event["status"] as? String == "cancelled"
      let processed = OfficialDownloadPolicy.bytes(event["processedBytes"])
      let total = OfficialDownloadPolicy.bytes(event["totalBytes"])
      var fraction = percent
      var details: [String] = []
      if let processed, let total, total > 0, processed <= total {
        // HYP's own percentage can differ slightly from the network byte ratio.
        fraction = percent ?? Double(processed) / Double(total)
        details.append("\(Self.bytes(processed)) / \(Self.bytes(total))")
      } else if let processed, total == nil {
        details.append("已下载 \(Self.bytes(processed))")
      }
      if !paused, let speed = OfficialDownloadPolicy.bytes(event["downloadSpeed"]) {
        details.append("\(Self.bytes(speed))/s")
      }
      let title = switch operation {
      case .install: "正在下载游戏"
      case .update: "正在下载更新"
      case .repair: "正在下载修复文件"
      }
      self.init(title: paused ? "已暂停" : title, fraction: fraction,
        detail: details.isEmpty ? nil : details.joined(separator: " · "))
    case "unzipping", "decompressing", "extracting":
      self.init(title: "正在解压文件", fraction: percent)
    case "verifying":
      self.init(title: "正在校验文件", fraction: percent)
    case "success":
      self = .reviewing(operation: operation)
    case "failed":
      self.init(title: "\(operation.label)失败")
    default:
      self.init(title: "正在等待\(operation.label)进度")
    }
  }

  static func reviewing(operation: OfficialGameInstaller.Operation) -> Self {
    Self(title: "正在复核本地文件", detail: "正在确认\(operation.label)结果")
  }

  func paused() -> Self {
    Self(title: "已暂停", fraction: fraction)
  }

  private static func fraction(fromPercent value: Any?) -> Double? {
    let percent: Double
    if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
      percent = number.doubleValue
    } else if let text = value as? String, text.utf8.allSatisfy({ $0 == 46 || (48...57).contains($0) }),
      let number = Double(text) {
      percent = number
    } else {
      return nil
    }
    guard percent.isFinite, (0...100).contains(percent) else { return nil }
    return percent / 100
  }

  // The launcher's general formatter rounds to whole MB, obscuring slow transfers.
  private static func bytes(_ value: UInt64) -> String {
    if value < 1_000 { return "\(value) B" }
    var count = Double(value)
    var unit = "B"
    for next in ["KB", "MB", "GB", "TB"] where count >= 1_000 {
      count /= 1_000
      unit = next
    }
    return String(format: "%.2f", count) + " " + unit
  }
}

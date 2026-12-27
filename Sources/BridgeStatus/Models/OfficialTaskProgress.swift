import CoreFoundation
import Foundation

/// Each phase owns its counters. Even a success event can carry a stale percentage.
struct OfficialTaskProgress: Equatable, Sendable {
  let title: String
  let fraction: Double?
  let detail: String?
  let rates: String?
  let phaseStart: ContinuousClock.Instant?
  let lastAdvance: ContinuousClock.Instant?

  var percentText: String? {
    guard let fraction else { return nil }
    return fraction == 1 ? "100%" : String(format: "%.2f%%", min(99.99, fraction * 100))
  }

  init(title: String, fraction: Double? = nil, detail: String? = nil, rates: String? = nil,
    phaseStart: ContinuousClock.Instant? = nil, lastAdvance: ContinuousClock.Instant? = nil) {
    self.title = title
    self.fraction = fraction.flatMap { (0...1).contains($0) ? $0 : nil }
    self.detail = detail
    self.rates = rates
    self.phaseStart = phaseStart ?? lastAdvance
    self.lastAdvance = lastAdvance
  }

  init(event: [String: Any], operation: OfficialGameInstaller.Operation) {
    var tracker = OfficialProgressTracker()
    self = tracker.update(event, operation: operation)
  }

  // Also expires stale readings while the engine is slow to answer a poll.
  func liveDetail(at now: ContinuousClock.Instant) -> String? {
    if let lastAdvance {
      let seconds = lastAdvance.duration(to: now).components.seconds
      if seconds >= 5 { return "\(seconds) 秒未收到新进度" }
    }
    return rates
  }

  func elapsed(at now: ContinuousClock.Instant) -> String? {
    guard let phaseStart else { return nil }
    let seconds = max(0, (now - phaseStart).components.seconds)
    let clock = String(format: "%02lld:%02lld", seconds / 60 % 60, seconds % 60)
    return seconds >= 3600 ? "\(seconds / 3600):\(clock)" : clock
  }

  static func confirming(operation: OfficialGameInstaller.Operation) -> Self {
    Self(title: "正在确认\(operation.label)结果")
  }

  static func reviewing(operation: OfficialGameInstaller.Operation) -> Self {
    Self(title: "正在复核本地文件", detail: "正在确认\(operation.label)结果")
  }

  func paused() -> Self {
    Self(title: "已暂停", fraction: fraction, detail: detail)
  }
}

/// One instance per task. HYP batches downloads and can repeat the previous speed
/// for many seconds while applying a patch. Measure the two counters independently.
struct OfficialProgressTracker {
  private struct Sample: Equatable {
    let status: String
    let fraction: Double?
    let downloaded: UInt64?
    let written: UInt64?
  }

  struct ByteRate {
    var samples: [(time: ContinuousClock.Instant, bytes: UInt64)] = []

    mutating func update(_ bytes: UInt64?, at now: ContinuousClock.Instant) -> UInt64? {
      guard let bytes else { samples.removeAll(); return nil }
      if let last = samples.last, bytes < last.bytes || now - last.time > .seconds(5) {
        samples.removeAll()
      }
      // Keep one sample spanning the start of the three-second moving window.
      while samples.count >= 2 && now - samples[1].time >= .seconds(3) { samples.removeFirst() }
      let first = samples.first
      samples.append((now, bytes))
      guard let first else { return nil }
      let elapsed = (now - first.time).components
      let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
      guard seconds >= 0.1 else { return nil }
      let speed = Double(bytes - first.bytes) / seconds
      return speed < Double(UInt64.max) ? UInt64(speed) : nil
    }
  }

  private var download = ByteRate()
  private var write = ByteRate()
  private var previous: Sample?
  private var phaseStart: ContinuousClock.Instant?
  private(set) var lastAdvance: ContinuousClock.Instant?

  mutating func update(_ event: [String: Any], operation: OfficialGameInstaller.Operation,
    at now: ContinuousClock.Instant = .now, patchStaged: Bool = false) -> OfficialTaskProgress {
    let status = event["status"] as? String ?? ""
    let transferring = ["progressing", "cancelled", "repair_file_downloading", "repair_package_downloading"].contains(status)
    let preview = event["type"] as? String == "pre_download"
    let verifying = status == "verifying"
    let received = transferring ? OfficialDownloadPolicy.bytes(event["processedBytes"]) : nil
    let total = transferring ? OfficialDownloadPolicy.bytes(event["totalBytes"]) : nil
    let written = preview && transferring ? nil : OfficialDownloadPolicy.bytes(event["writeBytes"])
    let writeTotal = OfficialDownloadPolicy.bytes(event["totalWriteBytes"])
    let amount = transferring ? received : written
    let size = transferring ? total : writeTotal
    var fraction = Self.fraction(fromPercent: event["percent"])
    var detail: String?
    if let amount, let size, size > 0, amount <= size {
      fraction = fraction ?? Double(amount) / Double(size)
      detail = "\(Self.bytes(amount)) / \(Self.bytes(size))"
    } else if let received, total == nil {
      detail = "已下载 \(Self.bytes(received))"
    }

    let sample = Sample(status: status, fraction: fraction, downloaded: received, written: written)
    if previous?.status != status {
      download = ByteRate()
      write = ByteRate()
      phaseStart = now
    }
    if sample != previous { lastAdvance = now }
    previous = sample
    let downloadRate = download.update(received, at: now) ?? OfficialDownloadPolicy.bytes(event["downloadSpeed"])
    let writeRate = preview && transferring ? nil :
      write.update(written, at: now) ?? OfficialDownloadPolicy.bytes(event["writeSpeed"])

    switch status {
    case "cancelled":
      return .init(title: "已暂停", fraction: fraction, detail: detail)
    case "progressing", "repair_file_downloading", "repair_package_downloading":
      let resource = switch operation {
      case .install: "游戏"
      case .update: "更新"
      case .repair: "修复文件"
      }
      // The engine's percentage can track patch application while the
      // independent download counter is already a full batch ahead.
      var title = preview ? "正在预下载" : written == nil ? "正在下载\(resource)" : "正在下载并写入\(resource)"
      let downloadComplete = (total ?? 0) > 0 && total == received
      var displayedDownload = downloadComplete ? 0 : downloadRate
      if !preview, let written, let writeTotal, writeTotal > 0, written <= writeTotal {
        if operation == .update && (downloadComplete || patchStaged) {
          title = "正在合并更新"
          detail = "补丁已下载   合并 \(Self.bytes(written)) / \(Self.bytes(writeTotal))"
          if !downloadComplete { fraction = Self.fraction(fromPercent: event["percent"]) ?? Double(written) / Double(writeTotal) }
          displayedDownload = nil
        } else if downloadComplete {
          title = "正在写入文件"
          detail = "已写入 \(Self.bytes(written)) / \(Self.bytes(writeTotal))"
        } else if operation == .update, let received, let total, total > 0, received <= total {
          detail = "下载 \(Self.bytes(received)) / \(Self.bytes(total))   已处理 \(Self.bytes(written))"
        }
      }
      let rates = [displayedDownload.map { "下载 \(Self.bytes($0))/s" },
        writeRate.map { "写入 \(Self.bytes($0))/s" }].compactMap { $0 }
      return .init(title: title, fraction: fraction, detail: detail,
        rates: rates.isEmpty ? nil : rates.joined(separator: "   "), phaseStart: phaseStart, lastAdvance: lastAdvance)
    case "waiting", "pre_processing":
      return .init(title: "正在准备\(preview ? "预下载" : operation.label)", fraction: fraction,
        detail: "正在获取官方文件清单", phaseStart: phaseStart)
    case "unzipping", "decompressing", "extracting", "verifying", "pre_repair_validation",
      "repair_file_checking", "repair_package_checking", "post_repair_validation", "repair_package_unziping",
      "repair_package_merging", "merging":
      let action = verifying || status.contains("validation") || status.hasSuffix("checking") ? "校验"
        : status.hasSuffix("merging") ? "合并" : "解压"
      if verifying, fraction == 1, writeTotal == nil || writeTotal == written {
        return .init(title: "正在等待官方确认\(operation.label)结果", fraction: fraction, detail: detail,
          phaseStart: phaseStart, lastAdvance: lastAdvance)
      }
      return .init(title: verifying ? "官方正在校验文件" : "正在\(action)文件", fraction: fraction, detail: detail,
        rates: writeRate.map { "\(action) \(Self.bytes($0))/s" }, phaseStart: phaseStart, lastAdvance: lastAdvance)
    case "success":
      return .confirming(operation: operation)
    case "failed":
      return .init(title: "\(operation.label)失败")
    default:
      return .init(title: "正在等待\(preview ? "预下载" : operation.label)进度", lastAdvance: lastAdvance)
    }
  }

  mutating func review(processed: UInt64, total: UInt64, at now: ContinuousClock.Instant = .now) -> OfficialTaskProgress {
    if phaseStart == nil { phaseStart = now }
    let rate = write.update(processed, at: now)
    return .init(title: "正在复核本地文件", fraction: Double(processed) / Double(total),
      detail: "\(Self.bytes(processed)) / \(Self.bytes(total))", rates: rate.map { "复核 \(Self.bytes($0))/s" },
      phaseStart: phaseStart, lastAdvance: now)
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

  static func bytes(_ value: UInt64) -> String {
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
